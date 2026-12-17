use std::collections::{HashMap, HashSet};

use veritas_actual::{
	StarterCategory, StarterGroup, new_id, plan_new_account, plan_starter_categories,
};
use veritas_domain::{
	AccountId, BudgetCell, BudgetData, Category, CategoryGroup, CategoryId, CategoryKind,
	CivilDate, CoreError, Money, NewAccount, PayeeId, PayeeMapping, Row, SplitRole, Transaction,
	TransactionId,
};

use super::analyze::{Cat, ClearedState, Placement, cleared_state, flag_color};
use super::{Prepared, STARTING_BALANCES, Spec};
use crate::import::apply_rows;
use crate::transactions::{new_payee, transfer_payee};

const SOURCE_SEEDS_MISSING: &str = "A YNAB import needs a new budget with no accounts, rows, budget amounts, rules, bills or tags.";

fn invalid(text: &str) -> CoreError {
	CoreError::Invalid(text.to_owned())
}

fn kept_income_group(data: &BudgetData) -> Option<CategoryGroup> {
	data.category_groups
		.values()
		.find(|group| !group.tombstone && group.is_income)
		.cloned()
}

fn kept_starting_balances(data: &BudgetData, group: Option<&CategoryGroup>) -> Option<CategoryId> {
	let group = group?;
	data.categories
		.values()
		.find(|category| {
			!category.tombstone && category.group == group.id && category.name == STARTING_BALANCES
		})
		.map(|category| category.id.clone())
}

fn starter_groups(
	data: &BudgetData,
	prepared: &Prepared,
	income_group: Option<&CategoryGroup>,
) -> Vec<StarterGroup> {
	let layout = &prepared.layout;
	let sources = &prepared.analysis.sources;
	let income = |name: &str, seed: Option<CategoryId>| StarterCategory {
		seed,
		name: name.to_owned(),
		kind: CategoryKind::Income,
		tax_bucket: None,
	};
	let mut income_categories = vec![income(
		STARTING_BALANCES,
		kept_starting_balances(data, income_group),
	)];
	if let Some(name) = &layout.income_category {
		income_categories.push(income(name, None));
	}
	if let Some(at) = layout.picked {
		income_categories.push(income(&sources[at].source.category, None));
	}
	let mut groups = vec![StarterGroup {
		seed: income_group.map(|group| group.id.clone()),
		name: layout.income_group.clone(),
		is_income: true,
		categories: income_categories,
	}];
	for group in &layout.groups {
		groups.push(StarterGroup {
			seed: None,
			name: group.name.clone(),
			is_income: false,
			categories: group
				.categories
				.iter()
				.map(|at| StarterCategory {
					seed: None,
					name: sources[*at].source.category.clone(),
					kind: CategoryKind::Expense,
					tax_bucket: None,
				})
				.collect(),
		});
	}
	groups
}

/// The ids the created categories got, found by name in the groups just made.
struct Ids {
	starting: CategoryId,
	income: Option<CategoryId>,
	by_source: HashMap<usize, CategoryId>,
}

fn find_ids(work: &BudgetData, prepared: &Prepared) -> Result<Ids, CoreError> {
	let layout = &prepared.layout;
	let sources = &prepared.analysis.sources;
	let missing = || CoreError::Internal("a created category was not found".to_owned());
	let mut groups: HashMap<(bool, &str), &veritas_domain::CategoryGroupId> = HashMap::new();
	for group in work
		.category_groups
		.values()
		.filter(|group| !group.tombstone)
	{
		groups.insert((group.is_income, group.name.as_str()), &group.id);
	}
	let mut categories: HashMap<(&veritas_domain::CategoryGroupId, &str), &CategoryId> =
		HashMap::new();
	for category in work
		.categories
		.values()
		.filter(|category| !category.tombstone)
	{
		categories.insert((&category.group, category.name.as_str()), &category.id);
	}
	let group_named = |name: &str, is_income: bool| {
		groups
			.get(&(is_income, name))
			.map(|id| (*id).clone())
			.ok_or_else(missing)
	};
	let category_in = |group: &veritas_domain::CategoryGroupId, name: &str| {
		categories
			.get(&(group, name))
			.map(|id| (*id).clone())
			.ok_or_else(missing)
	};
	let income_group = group_named(&layout.income_group, true)?;
	let starting = category_in(&income_group, STARTING_BALANCES)?;
	let income = match &layout.income_category {
		Some(name) => Some(category_in(&income_group, name)?),
		None => None,
	};
	let mut by_source = HashMap::new();
	if let Some(at) = layout.picked {
		by_source.insert(
			at,
			category_in(&income_group, &sources[at].source.category)?,
		);
	}
	for group in &layout.groups {
		let id = group_named(&group.name, false)?;
		for at in &group.categories {
			by_source.insert(*at, category_in(&id, &sources[*at].source.category)?);
		}
	}
	Ok(Ids {
		starting,
		income,
		by_source,
	})
}

fn leftovers(data: &BudgetData, planned: &[Row]) -> Vec<Row> {
	let kept_groups: HashSet<_> = planned
		.iter()
		.filter_map(|row| match row {
			Row::CategoryGroup(group) => Some(group.id.clone()),
			_ => None,
		})
		.collect();
	let kept_categories: HashSet<_> = planned
		.iter()
		.filter_map(|row| match row {
			Row::Category(category) => Some(category.id.clone()),
			_ => None,
		})
		.collect();
	let mut rows = Vec::new();
	for category in data.categories.values() {
		if !category.tombstone && !kept_categories.contains(&category.id) {
			rows.push(Row::Category(Category {
				tombstone: true,
				..category.clone()
			}));
		}
	}
	for group in data.category_groups.values() {
		if !group.tombstone && !kept_groups.contains(&group.id) {
			rows.push(Row::CategoryGroup(CategoryGroup {
				tombstone: true,
				..group.clone()
			}));
		}
	}
	rows
}

fn notes_of(memo: &str, flag: &str) -> Option<String> {
	let memo = memo.trim();
	let tag = flag_color(flag).map(|color| format!("#flag-{color}"));
	match (memo.is_empty(), tag) {
		(true, None) => None,
		(true, Some(tag)) => Some(tag),
		(false, None) => Some(memo.to_owned()),
		(false, Some(tag)) => Some(format!("{memo} {tag}")),
	}
}

/// The created (group, category) names of every category the user hid, found by the YNAB group and category it came from.
fn hidden_categories(prepared: &Prepared, spec: &Spec) -> HashSet<(String, String)> {
	let asked: HashSet<&super::Source> = spec.hidden.iter().collect();
	let sources = &prepared.analysis.sources;
	let layout = &prepared.layout;
	let mut hidden = HashSet::new();
	let created = layout
		.groups
		.iter()
		.flat_map(|group| group.categories.iter().map(|at| (group.name.as_str(), *at)))
		.chain(layout.picked.map(|at| (layout.income_group.as_str(), at)));
	for (group, at) in created {
		if asked.contains(&sources[at].source) {
			hidden.insert((group.to_owned(), sources[at].source.category.clone()));
		}
	}
	hidden
}

pub(super) fn rows(
	data: &BudgetData,
	prepared: &Prepared,
	spec: &Spec,
	today: CivilDate,
	now_ms: f64,
) -> Result<Vec<Row>, CoreError> {
	let touched = data.accounts.values().any(|account| !account.tombstone)
		|| data.transactions.values().any(|row| !row.tombstone)
		|| !data.budget_cells.is_empty()
		|| data.rules.values().any(|rule| !rule.tombstone)
		|| data.schedules.values().any(|schedule| !schedule.tombstone)
		|| data.tags.values().any(|tag| !tag.tombstone);
	if touched {
		return Err(invalid(SOURCE_SEEDS_MISSING));
	}
	let analysis = &prepared.analysis;
	let mut work = data.clone();
	let mut out: Vec<Row> = Vec::new();

	let income_group = kept_income_group(&work);
	let groups = starter_groups(&work, prepared, income_group.as_ref());
	let mut category_rows = plan_starter_categories(&work, &groups)?;
	// YNAB-5.6: an expense category carries no stored kind, so the MIG-5 and CLS-4.2 wizard can still offer it.
	category_rows.retain(|row| {
		!matches!(row, Row::CategoryMeta(row)
			if row.meta.kind == Some(CategoryKind::Expense) && row.meta.tax_bucket.is_none() && row.meta.archived_on.is_none())
	});
	let hidden = hidden_categories(prepared, spec);
	let mut group_names: HashMap<veritas_domain::CategoryGroupId, String> = HashMap::new();
	for row in &mut category_rows {
		match row {
			Row::CategoryGroup(group) => {
				group_names.insert(group.id.clone(), group.name.clone());
			}
			Row::Category(category) => {
				let group = group_names
					.get(&category.group)
					.cloned()
					.unwrap_or_default();
				if hidden.contains(&(group, category.name.clone())) {
					category.hidden = true;
				}
			}
			_ => {}
		}
	}
	let tombstones = leftovers(&work, &category_rows);
	apply_rows(&mut work, &tombstones);
	out.extend(tombstones);
	apply_rows(&mut work, &category_rows);
	out.extend(category_rows);
	let ids = find_ids(&work, prepared)?;

	let mut account_ids: Vec<AccountId> = Vec::with_capacity(analysis.accounts.len());
	for (at, account) in analysis.accounts.iter().enumerate() {
		let kind = account
			.kind
			.ok_or_else(|| invalid("Choose a type for every account."))?;
		let new = NewAccount {
			name: account.name.clone(),
			kind,
			starting_balance: Money::ZERO,
			loan: None,
		};
		let mut planned = plan_new_account(&work, &new, today, now_ms + at as f64)?;
		for row in &mut planned {
			if let Row::AccountMeta(meta) = row {
				meta.meta.valuation_cadence = veritas_domain::ValuationCadence::Off;
			}
		}
		let id = planned
			.iter()
			.find_map(|row| match row {
				Row::Account(created) => Some(created.id.clone()),
				_ => None,
			})
			.ok_or_else(|| CoreError::Internal("a new account had no account row".to_owned()))?;
		apply_rows(&mut work, &planned);
		out.extend(planned);
		account_ids.push(id);
	}
	let transfer_payees: Vec<Option<PayeeId>> = account_ids
		.iter()
		.map(|id| transfer_payee(&work, id))
		.collect();

	let records = &analysis.read.records;
	let mut payee_of: HashMap<String, PayeeId> = HashMap::new();
	let mut payee_rows: Vec<Row> = Vec::new();
	let mut ids_of_record: Vec<Option<TransactionId>> = vec![None; records.len()];
	for plan in &analysis.rows {
		ids_of_record[plan.record] = Some(TransactionId::new(new_id()));
	}
	let mut transactions: Vec<Row> = Vec::with_capacity(analysis.rows.len());
	for (n, plan) in analysis.rows.iter().enumerate() {
		let record = &records[plan.record];
		let Some(id) = ids_of_record[plan.record].clone() else {
			continue;
		};
		let partner = plan
			.partner
			.and_then(|other| ids_of_record[other].clone().map(|id| (other, id)));
		let payee = match (&partner, record.payee.as_deref()) {
			(Some((other, _)), _) => transfer_payees[analysis.account_of[*other]].clone(),
			(None, Some(text)) if !text.trim().is_empty() => {
				let key = text.trim().to_lowercase();
				let id = payee_of.entry(key).or_insert_with(|| {
					let id = PayeeId::new(new_id());
					payee_rows.push(Row::Payee(new_payee(&id, text.trim())));
					payee_rows.push(Row::PayeeMapping(PayeeMapping {
						from: id.clone(),
						to: id.clone(),
					}));
					id
				});
				Some(id.clone())
			}
			_ => None,
		};
		let category = match plan.cat {
			Cat::None => None,
			Cat::StartingBalances => Some(ids.starting.clone()),
			Cat::Income => ids.income.clone(),
			Cat::Source(at) => match analysis.sources[at].placement {
				Placement::Expense | Placement::Picked => ids.by_source.get(&at).cloned(),
				Placement::NotImported | Placement::NotCreated => None,
			},
		};
		let state = cleared_state(&record.cleared);
		transactions.push(Row::Transaction(Transaction {
			id,
			account: account_ids[plan.account].clone(),
			date: record.date,
			amount: Money::from_minor(record.amount),
			payee,
			imported_payee: record
				.payee
				.as_deref()
				.map(str::trim)
				.filter(|text| !text.is_empty())
				.map(str::to_owned),
			category,
			notes: notes_of(&record.memo, &record.flag),
			cleared: matches!(state, ClearedState::Cleared | ClearedState::Reconciled),
			reconciled: state == ClearedState::Reconciled,
			split: SplitRole::None,
			transfer: partner.map(|(_, id)| id),
			schedule: None,
			starting_balance: plan.starting,
			sort_order: now_ms + 1.0 + n as f64,
			tombstone: false,
			split_error: None,
		}));
	}
	out.extend(payee_rows);
	out.extend(transactions);

	for cell in &analysis.cells {
		let Some(category) = ids.by_source.get(&cell.source) else {
			continue;
		};
		if analysis.sources[cell.source].placement != Placement::Expense || cell.amount == 0 {
			continue;
		}
		out.push(Row::BudgetCell(BudgetCell {
			month: cell.month,
			category: category.clone(),
			budgeted: Money::from_minor(cell.amount),
			carryover: false,
			goal: None,
			long_goal: false,
		}));
	}
	Ok(out)
}
