//! What the records of a YNAB export become, given the user's choices
//! (docs/finance/ynab-import-export.md YNAB-4 to YNAB-8). Nothing here writes.

use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};

use veritas_domain::{CivilDate, CoreError, NewAccountKind, YearMonth};
use veritas_providers::ynab::{PlanOutcome, Read};

use super::{IncomeAnswer, PaymentChoice, Source, Spec};
use crate::CancelToken;

/// How many records or categories go by between looks at the cancel token.
const CANCEL_EVERY: usize = 2048;

const MARKERS: [&str; 4] = ["Transfer : ", "Transfer: ", "Payment : ", "Payment: "];
const PAYMENT_GROUP: &str = "Credit Card Payments";
const STARTING_PAYEE: &str = "Starting Balance";

/// The account a transfer marker names, trimmed (YNAB-7.4).
fn marker_remainder(payee: &str) -> Option<&str> {
	MARKERS
		.iter()
		.find_map(|marker| payee.strip_prefix(marker))
		.map(str::trim)
}

pub(super) fn has_marker(payee: &str) -> bool {
	MARKERS.iter().any(|marker| payee.starts_with(marker))
}

fn mentions_transfer_later(payee: &str) -> bool {
	["Transfer :", "Transfer:"]
		.iter()
		.any(|text| payee.contains(text) && !payee.starts_with(text))
}

/// What a source category's structure says about it being a card payment category (YNAB-5.4).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct PaymentEvidence {
	/// Test T: the structure of all three conditions holds.
	pub structural: bool,
	/// Only the name equals an account's.
	pub name_only: bool,
	/// The group text is exactly `Credit Card Payments`.
	pub group_text: bool,
	/// The line is offered as a proposal, not selected.
	pub proposal: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Placement {
	/// Created as an expense category in its own group.
	Expense,
	/// Created as an income category inside the Income group (YNAB-5.2).
	Picked,
	/// A card payment category the user chose not to import.
	NotImported,
	/// Every row is in an off-budget account and the plan doesn't list it (YNAB-5.1).
	NotCreated,
}

#[derive(Clone, Debug)]
pub struct SourceInfo {
	pub source: Source,
	pub in_plan: bool,
	pub rows: usize,
	pub evidence: PaymentEvidence,
	pub placement: Placement,
	pub assigned_any: bool,
}

/// Where a row's category ends up.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Cat {
	None,
	StartingBalances,
	/// YNAB's income category, filed under the created Income category.
	Income,
	/// By index into `Analysis::sources`.
	Source(usize),
}

#[derive(Clone, Copy, Debug)]
pub struct RowPlan {
	pub record: usize,
	pub account: usize,
	pub cat: Cat,
	pub starting: bool,
	pub partner: Option<usize>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Evidence {
	CreditCard,
	LooksOffBudget,
	PaymentPayee,
}

#[derive(Clone, Debug)]
pub struct AccountInfo {
	pub name: String,
	pub kind: Option<NewAccountKind>,
	pub rows: usize,
	pub money_in: i64,
	pub money_out: i64,
	/// Rows whose category the account would lose if it is typed off budget (YL17's rows).
	pub loses_category: usize,
	pub evidence: Vec<Evidence>,
	pub starting_row: bool,
}

impl AccountInfo {
	pub fn off_budget(&self) -> Option<bool> {
		self.kind.map(NewAccountKind::off_budget)
	}
}

#[derive(Clone, Debug)]
pub struct IncomeQuestion {
	/// Indexes into `sources`, in order of first appearance.
	pub candidates: Vec<usize>,
	/// The answer in force: `Some(Some(i))` a pick, `Some(None)` "None of these".
	pub answered: Option<Option<usize>>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum FindingKind {
	Activity,
	Available,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Finding {
	pub category: String,
	pub month: YearMonth,
	pub kind: FindingKind,
	pub ynab: i64,
	pub veritas: i64,
}

impl Finding {
	pub fn difference(&self) -> i64 {
		self.veritas.saturating_sub(self.ynab)
	}
}

#[derive(Clone, Debug, Default)]
pub struct Counts {
	pub category_cleared: usize,
	pub starting_category: usize,
	pub spending_transfers: usize,
	pub unpaired: usize,
	pub split_parts: usize,
	pub flags_kept: usize,
	pub flags_unrecognized: usize,
	pub cleared_unrecognized: usize,
	pub reconciled: usize,
	pub future: usize,
	/// YL17 per account index.
	pub left_off: BTreeMap<usize, usize>,
	pub no_starting_row: usize,
	pub overspent: usize,
	/// YL23: a category cell with no group, imported with no category.
	pub no_group: usize,
	/// A running total passed what an `i64` holds. The import is refused, so no figure is shown wrong.
	pub overflow: bool,
}

impl Counts {
	fn add(&mut self, total: i64, amount: i64) -> i64 {
		total.checked_add(amount).unwrap_or_else(|| {
			self.overflow = true;
			total.saturating_add(amount)
		})
	}
}

#[derive(Clone, Debug)]
pub struct Cell {
	pub source: usize,
	pub month: YearMonth,
	pub amount: i64,
}

#[derive(Clone, Debug)]
pub struct PaymentReview {
	pub category: String,
	pub months: Vec<(YearMonth, i64)>,
	pub total: i64,
}

#[derive(Clone, Debug)]
pub struct IncomeAssigned {
	pub category: String,
	pub total: i64,
	pub months: usize,
}

pub struct Analysis {
	pub read: Read,
	pub accounts: Vec<AccountInfo>,
	pub account_of: Vec<usize>,
	pub marker: Vec<Option<usize>>,
	pub pair: Vec<Option<usize>>,
	pub starting: Vec<bool>,
	pub sources: Vec<SourceInfo>,
	pub rows: Vec<RowPlan>,
	pub income: IncomeQuestion,
	pub rta_matched: bool,
	pub all_typed: bool,
	pub counts: Counts,
	pub cells: Vec<Cell>,
	pub payment_review: Vec<PaymentReview>,
	/// Money in and out over every imported row, and the payment categories' Assigned, each added with a check.
	pub money_in: i64,
	pub money_out: i64,
	pub payment_total: i64,
	pub income_assigned: Vec<IncomeAssigned>,
	pub rows_reducing_spending: Vec<(usize, usize)>,
	pub findings: Vec<Finding>,
	pub no_activity: Vec<usize>,
	pub not_in_plan: usize,
	pub first_month: Option<YearMonth>,
	pub last_month: Option<YearMonth>,
}

fn source_key(group: &str, category: &str) -> Source {
	Source {
		group: group.to_owned(),
		category: category.to_owned(),
	}
}

fn is_split_part(memo: &str) -> bool {
	let Some(rest) = memo.strip_prefix("Split (") else {
		return false;
	};
	let Some((counts, after)) = rest.split_once(')') else {
		return false;
	};
	let Some((i, n)) = counts.split_once('/') else {
		return false;
	};
	let digits = |text: &str| !text.is_empty() && text.bytes().all(|b| b.is_ascii_digit());
	digits(i) && digits(n) && (after.is_empty() || after.starts_with(' '))
}

pub const FLAG_COLORS: [&str; 6] = ["red", "orange", "yellow", "green", "blue", "purple"];

pub fn flag_color(flag: &str) -> Option<&'static str> {
	FLAG_COLORS
		.iter()
		.copied()
		.find(|color| color.eq_ignore_ascii_case(flag.trim()))
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ClearedState {
	Uncleared,
	Cleared,
	Reconciled,
	Unrecognized,
}

pub fn cleared_state(text: &str) -> ClearedState {
	match text.trim().to_lowercase().as_str() {
		"" | "u" | "uncleared" => ClearedState::Uncleared,
		"c" | "cleared" => ClearedState::Cleared,
		"r" | "reconciled" => ClearedState::Reconciled,
		_ => ClearedState::Unrecognized,
	}
}

fn month_of(date: CivilDate) -> YearMonth {
	date.year_month()
}

pub fn analyze(
	read: Read,
	spec: &Spec,
	today: CivilDate,
	cancel: &CancelToken,
) -> Result<Analysis, CoreError> {
	let tick = |at: usize| {
		if at.is_multiple_of(CANCEL_EVERY) {
			cancel.check()
		} else {
			Ok(())
		}
	};
	let records = &read.records;
	let mut names: Vec<String> = Vec::new();
	let mut account_index: HashMap<&str, usize> = HashMap::new();
	let mut account_of: Vec<usize> = Vec::with_capacity(records.len());
	for record in records {
		let next = names.len();
		let at = *account_index.entry(record.account.as_str()).or_insert(next);
		if at == next {
			names.push(record.account.clone());
		}
		account_of.push(at);
	}
	let typed: HashMap<&str, NewAccountKind> = spec
		.account_types
		.iter()
		.map(|(account, kind)| (account.as_str(), *kind))
		.collect();
	let kinds: Vec<Option<NewAccountKind>> = names
		.iter()
		.map(|name| typed.get(name.as_str()).copied())
		.collect();
	let off: Vec<Option<bool>> = kinds
		.iter()
		.map(|kind| kind.map(NewAccountKind::off_budget))
		.collect();
	let all_typed = off.iter().all(Option::is_some);

	let marker: Vec<Option<usize>> = records
		.iter()
		.enumerate()
		.map(|(at, record)| {
			let remainder = marker_remainder(record.payee.as_deref()?)?;
			let other = *account_index.get(remainder)?;
			(other != account_of[at]).then_some(other)
		})
		.collect();

	let mut pair: Vec<Option<usize>> = vec![None; records.len()];
	type LegKey = (usize, usize, CivilDate, i64);
	let mut by_leg: HashMap<LegKey, Vec<usize>> = HashMap::new();
	for (at, record) in records.iter().enumerate() {
		tick(at)?;
		if let (Some(other), true) = (marker[at], record.amount != 0) {
			by_leg
				.entry((account_of[at], other, record.date, record.amount))
				.or_default()
				.push(at);
		}
	}
	// Legs are taken in record order, so every leg before a group's cursor is already paired.
	let mut cursor: HashMap<LegKey, usize> = HashMap::new();
	for at in 0..records.len() {
		tick(at)?;
		let (Some(other), true) = (marker[at], pair[at].is_none()) else {
			continue;
		};
		let record = &records[at];
		if record.amount == 0 {
			continue;
		}
		let key = (other, account_of[at], record.date, -record.amount);
		let found = by_leg.get(&key).and_then(|legs| {
			let next = cursor.entry(key).or_default();
			while *next < legs.len() && pair[legs[*next]].is_some() {
				*next += 1;
			}
			legs.get(*next).copied()
		});
		if let Some(leg) = found {
			pair[at] = Some(leg);
			pair[leg] = Some(at);
		}
	}

	let mut starting = vec![false; records.len()];
	let mut earliest: HashMap<usize, usize> = HashMap::new();
	for (at, record) in records.iter().enumerate() {
		tick(at)?;
		let is_start = record
			.payee
			.as_deref()
			.is_some_and(|payee| payee.trim().eq_ignore_ascii_case(STARTING_PAYEE));
		if !is_start {
			continue;
		}
		let account = account_of[at];
		match earliest.get(&account) {
			Some(held) if records[*held].date <= record.date => {}
			_ => {
				earliest.insert(account, at);
			}
		}
	}
	for at in earliest.values() {
		starting[*at] = true;
	}

	let mut sources: Vec<SourceInfo> = Vec::new();
	let mut source_at: HashMap<Source, usize> = HashMap::new();
	let mut add_source =
		|group: &str, category: &str, in_plan: bool, sources: &mut Vec<SourceInfo>| {
			let key = source_key(group, category);
			let next = sources.len();
			let at = *source_at.entry(key.clone()).or_insert(next);
			if at == next {
				sources.push(SourceInfo {
					source: key,
					in_plan: false,
					rows: 0,
					evidence: PaymentEvidence::default(),
					placement: Placement::Expense,
					assigned_any: false,
				});
			}
			if in_plan {
				sources[at].in_plan = true;
			}
			at
		};
	let mut plan_source: Vec<Option<usize>> = Vec::with_capacity(read.plan_records.len());
	for plan in &read.plan_records {
		let usable = !plan.category.is_empty() && !plan.group.is_empty();
		plan_source
			.push(usable.then(|| add_source(&plan.group, &plan.category, true, &mut sources)));
	}
	let mut record_source: Vec<Option<usize>> = Vec::with_capacity(records.len());
	for record in records {
		let usable = record.has_category() && !record.group.is_empty() && !record.is_rta();
		record_source
			.push(usable.then(|| add_source(&record.group, &record.category, false, &mut sources)));
	}
	for source in record_source.iter().flatten() {
		{
			sources[*source].rows += 1;
		}
	}
	for (plan, source) in read.plan_records.iter().zip(&plan_source) {
		if let (Some(source), true) = (source, plan.assigned != 0) {
			sources[*source].assigned_any = true;
		}
	}

	let account_names: BTreeSet<&str> = names.iter().map(String::as_str).collect();
	let mut carried: HashMap<usize, Vec<usize>> = HashMap::new();
	for (at, source) in record_source.iter().enumerate() {
		if let Some(source) = source {
			carried.entry(*source).or_default().push(at);
		}
	}
	for (at, info) in sources.iter_mut().enumerate() {
		tick(at)?;
		let name_matches = account_names.contains(info.source.category.as_str());
		let records_of = carried.get(&at).map_or(&[][..], Vec::as_slice);
		let structural = name_matches
			&& !records_of.is_empty()
			&& records_of.iter().all(|record| {
				marker[*record].is_some_and(|other| names[other] == info.source.category)
			});
		let group_text = info.source.group == PAYMENT_GROUP;
		info.evidence = PaymentEvidence {
			structural,
			name_only: name_matches && !structural,
			group_text,
			proposal: (name_matches && !structural) || (group_text && !name_matches),
		};
	}
	let chosen: HashMap<&Source, PaymentChoice> = spec
		.payment
		.iter()
		.map(|(source, choice)| (source, *choice))
		.collect();
	let not_imported: Vec<bool> = sources
		.iter()
		.map(|info| {
			chosen
				.get(&info.source)
				.map_or(info.evidence.structural, |choice| {
					*choice == PaymentChoice::NotImported
				})
		})
		.collect();

	let rta_matched = records
		.iter()
		.enumerate()
		.any(|(at, record)| record.is_rta() && off[account_of[at]] == Some(false));
	let mut candidates: Vec<usize> = Vec::new();
	let mut candidate_set: HashSet<usize> = HashSet::new();
	let mut candidate_rows: HashMap<usize, usize> = HashMap::new();
	if !rta_matched {
		for (at, record) in records.iter().enumerate() {
			tick(at)?;
			let Some(source) = record_source[at] else {
				continue;
			};
			if off[account_of[at]] != Some(false)
				|| record.amount <= 0
				|| starting[at]
				|| marker[at].is_some()
				|| not_imported[source]
			{
				continue;
			}
			if candidate_set.insert(source) {
				candidates.push(source);
			}
			*candidate_rows.entry(source).or_default() += 1;
		}
	}
	let answered = if candidates.is_empty() {
		None
	} else {
		match &spec.income {
			IncomeAnswer::Unanswered => None,
			IncomeAnswer::NoneOfThese => Some(None),
			IncomeAnswer::Pick(pick) => candidates
				.iter()
				.copied()
				.find(|at| sources[*at].source == *pick)
				.map(Some),
		}
	};
	let picked = answered.flatten();

	for (at, info) in sources.iter_mut().enumerate() {
		tick(at)?;
		let every_row_off_budget = info.rows > 0
			&& carried
				.get(&at)
				.is_some_and(|rows| rows.iter().all(|r| off[account_of[*r]] == Some(true)));
		info.placement = if not_imported[at] {
			Placement::NotImported
		} else if picked == Some(at) {
			Placement::Picked
		} else if every_row_off_budget && !info.in_plan {
			Placement::NotCreated
		} else {
			Placement::Expense
		};
	}

	let mut counts = Counts::default();
	let groupless: Vec<bool> = records
		.iter()
		.map(|record| record.has_category() && record.group.is_empty() && !record.is_rta())
		.collect();
	let payment_texts: BTreeSet<&str> = sources
		.iter()
		.enumerate()
		.filter(|(at, _)| not_imported[*at])
		.map(|(_, info)| info.source.category.as_str())
		.collect();
	let file_cat = |at: usize| -> Option<Cat> {
		let record = &records[at];
		if record.is_rta() {
			Some(Cat::Income)
		} else {
			record_source[at].map(Cat::Source)
		}
	};
	let mut rows: Vec<RowPlan> = Vec::with_capacity(records.len());
	let mut loses_category: Vec<usize> = vec![0; names.len()];
	for (at, record) in records.iter().enumerate() {
		tick(at)?;
		let account = account_of[at];
		if record.date > today {
			counts.future += 1;
		}
		if is_split_part(&record.memo) {
			counts.split_parts += 1;
		}
		let carries = file_cat(at);
		let has_file_category = carries.is_some() || groupless[at];
		let payment_dropped = matches!(carries, Some(Cat::Source(s)) if not_imported[s])
			|| (groupless[at] && payment_texts.contains(record.category.as_str()));
		let ordinary_loses =
			!starting[at] && pair[at].is_none() && !payment_dropped && has_file_category;
		if ordinary_loses {
			loses_category[account] += 1;
		}
		let Some(is_off) = off[account] else { continue };
		let partner = pair[at];
		let cat = if starting[at] {
			if matches!(carries, Some(Cat::Source(_))) || groupless[at] {
				counts.starting_category += 1;
			}
			if is_off {
				Cat::None
			} else {
				Cat::StartingBalances
			}
		} else if payment_dropped {
			counts.category_cleared += 1;
			Cat::None
		} else if let Some(other) = partner {
			let other_off = off[account_of[other]].unwrap_or(is_off);
			if !is_off && other_off {
				if groupless[at] {
					counts.no_group += 1;
				}
				carries.unwrap_or(Cat::None)
			} else {
				if has_file_category {
					counts.category_cleared += 1;
				}
				Cat::None
			}
		} else if is_off {
			if has_file_category {
				*counts.left_off.entry(account).or_default() += 1;
			}
			Cat::None
		} else {
			if groupless[at] {
				counts.no_group += 1;
			}
			carries.unwrap_or(Cat::None)
		};
		rows.push(RowPlan {
			record: at,
			account,
			cat,
			starting: starting[at],
			partner,
		});
	}
	let mut row_of: Vec<Option<usize>> = vec![None; records.len()];
	for (at, row) in rows.iter().enumerate() {
		row_of[row.record] = Some(at);
	}
	for (at, row) in rows.iter().enumerate() {
		tick(at)?;
		let Some(other) = row.partner else { continue };
		if row.record > other {
			continue;
		}
		let (a, b) = (off[row.account], off[account_of[other]]);
		let on_leg = match (a, b) {
			(Some(false), Some(true)) => Some(row),
			(Some(true), Some(false)) => row_of[other].map(|at| &rows[at]),
			_ => None,
		};
		if on_leg.is_some_and(
			|leg| matches!(leg.cat, Cat::Source(s) if sources[s].placement != Placement::Picked),
		) {
			counts.spending_transfers += 1;
		}
	}
	for (at, record) in records.iter().enumerate() {
		let unpaired = (marker[at].is_some() && pair[at].is_none())
			|| (marker[at].is_none()
				&& record.payee.as_deref().is_some_and(|payee| {
					marker_remainder(payee).is_some() || mentions_transfer_later(payee)
				}));
		if unpaired {
			counts.unpaired += 1;
		}
		match flag_color(&record.flag) {
			Some(_) => counts.flags_kept += 1,
			None if !record.flag.trim().is_empty() => counts.flags_unrecognized += 1,
			None => {}
		}
		match cleared_state(&record.cleared) {
			ClearedState::Unrecognized => counts.cleared_unrecognized += 1,
			ClearedState::Reconciled => counts.reconciled += 1,
			_ => {}
		}
	}
	counts.no_starting_row = names.len() - earliest.len();

	let mut accounts: Vec<AccountInfo> = names
		.iter()
		.enumerate()
		.map(|(at, name)| AccountInfo {
			name: name.clone(),
			kind: kinds[at],
			rows: 0,
			money_in: 0,
			money_out: 0,
			loses_category: loses_category[at],
			evidence: Vec::new(),
			starting_row: earliest.contains_key(&at),
		})
		.collect();
	let (mut money_in, mut money_out) = (0i64, 0i64);
	for (at, record) in records.iter().enumerate() {
		tick(at)?;
		let info = &mut accounts[account_of[at]];
		info.rows += 1;
		if record.amount >= 0 {
			info.money_in = counts.add(info.money_in, record.amount);
			money_in = counts.add(money_in, record.amount);
		} else {
			info.money_out = counts.add(info.money_out, record.amount.saturating_neg());
			money_out = counts.add(money_out, record.amount.saturating_neg());
		}
	}
	for info in &sources {
		if info.evidence.structural
			&& let Some(card) = account_index.get(info.source.category.as_str())
		{
			let evidence = &mut accounts[*card].evidence;
			if !evidence.contains(&Evidence::CreditCard) {
				evidence.push(Evidence::CreditCard);
			}
		}
	}
	for (at, partner) in pair.iter().enumerate() {
		let Some(partner) = partner else { continue };
		let (a, b) = (at, *partner);
		let one_leg_categorized = file_cat(a).is_some() != file_cat(b).is_some();
		let payment_pair = [a, b].iter().any(|leg| {
			matches!(file_cat(*leg), Some(Cat::Source(s)) if sources[s].evidence.structural || sources[s].evidence.name_only)
		});
		if one_leg_categorized && !payment_pair && file_cat(a).is_none() {
			let evidence = &mut accounts[account_of[a]].evidence;
			if !evidence.contains(&Evidence::LooksOffBudget) {
				evidence.push(Evidence::LooksOffBudget);
			}
		}
	}
	for (at, record) in records.iter().enumerate() {
		tick(at)?;
		let Some(payee) = record.payee.as_deref() else {
			continue;
		};
		let paid_with = payee
			.strip_prefix("Payment : ")
			.or_else(|| payee.strip_prefix("Payment: "))
			.map(str::trim);
		if let Some(other) = paid_with.and_then(|name| account_index.get(name))
			&& *other != account_of[at]
		{
			let evidence = &mut accounts[*other].evidence;
			if !evidence.contains(&Evidence::PaymentPayee) {
				evidence.push(Evidence::PaymentPayee);
			}
		}
	}

	let mut rows_reducing_spending: Vec<(usize, usize)> = Vec::new();
	if !candidates.is_empty() && answered.is_some() {
		for source in &candidates {
			if picked == Some(*source) {
				continue;
			}
			rows_reducing_spending
				.push((*source, candidate_rows.get(source).copied().unwrap_or(0)));
		}
	}

	let plan_read = read.plan == PlanOutcome::Read;
	let mut cells: Vec<Cell> = Vec::new();
	let mut cell_at: HashMap<(usize, YearMonth), usize> = HashMap::new();
	let mut payment: BTreeMap<usize, BTreeMap<YearMonth, i64>> = BTreeMap::new();
	let mut income_assigned: BTreeMap<usize, (i64, BTreeSet<YearMonth>)> = BTreeMap::new();
	if plan_read {
		for (plan, source) in read.plan_records.iter().zip(&plan_source) {
			let Some(source) = *source else { continue };
			match sources[source].placement {
				Placement::NotImported => {
					let slot = payment
						.entry(source)
						.or_default()
						.entry(plan.month)
						.or_default();
					*slot = counts.add(*slot, plan.assigned);
				}
				Placement::Picked => {
					if plan.assigned != 0 {
						let entry = income_assigned.entry(source).or_default();
						entry.0 = counts.add(entry.0, plan.assigned);
						entry.1.insert(plan.month);
					}
				}
				Placement::Expense => {
					if plan.assigned == 0 {
						continue;
					}
					match cell_at.get(&(source, plan.month)) {
						Some(at) => {
							cells[*at].amount = counts.add(cells[*at].amount, plan.assigned)
						}
						None => {
							cell_at.insert((source, plan.month), cells.len());
							cells.push(Cell {
								source,
								month: plan.month,
								amount: plan.assigned,
							});
						}
					}
				}
				Placement::NotCreated => {}
			}
		}
	}
	let payment_review: Vec<PaymentReview> = payment
		.into_iter()
		.map(|(source, months)| PaymentReview {
			category: sources[source].source.category.clone(),
			total: months
				.values()
				.fold(0, |total, amount| counts.add(total, *amount)),
			months: months.into_iter().collect(),
		})
		.collect();
	let income_assigned: Vec<IncomeAssigned> = income_assigned
		.into_iter()
		.map(|(source, (total, months))| IncomeAssigned {
			category: sources[source].source.category.clone(),
			total,
			months: months.len(),
		})
		.collect();

	let mut first_month: Option<YearMonth> = None;
	let mut last_month: Option<YearMonth> = None;
	let months_seen = read
		.plan_records
		.iter()
		.map(|plan| plan.month)
		.chain(records.iter().map(|record| month_of(record.date)));
	for month in months_seen {
		first_month = Some(first_month.map_or(month, |held| held.min(month)));
		last_month = Some(last_month.map_or(month, |held| held.max(month)));
	}

	let mut spent: HashMap<(usize, YearMonth), i64> = HashMap::new();
	for (at, row) in rows.iter().enumerate() {
		tick(at)?;
		if let Cat::Source(source) = row.cat {
			let slot = spent
				.entry((source, month_of(records[row.record].date)))
				.or_default();
			*slot = counts.add(*slot, records[row.record].amount);
		}
	}
	let mut findings: Vec<Finding> = Vec::new();
	if plan_read {
		findings = checks(&read, &plan_source, &sources, &cells, &spent, &mut counts);
	}

	let mut no_activity: Vec<usize> = Vec::new();
	for (at, info) in sources.iter().enumerate() {
		if matches!(info.placement, Placement::Expense | Placement::Picked)
			&& !info.assigned_any
			&& info.rows == 0
		{
			no_activity.push(at);
		}
	}
	let not_in_plan = if plan_read {
		sources
			.iter()
			.filter(|info| matches!(info.placement, Placement::Expense | Placement::Picked))
			.filter(|info| !info.in_plan)
			.count()
	} else {
		0
	};

	let payment_total = payment_review
		.iter()
		.fold(0i64, |sum, review| counts.add(sum, review.total));
	cancel.check()?;
	Ok(Analysis {
		read,
		accounts,
		account_of,
		marker,
		pair,
		starting,
		sources,
		rows,
		income: IncomeQuestion {
			candidates,
			answered,
		},
		rta_matched,
		all_typed,
		counts,
		cells,
		payment_review,
		money_in,
		money_out,
		payment_total,
		income_assigned,
		rows_reducing_spending,
		findings,
		no_activity,
		not_in_plan,
		first_month,
		last_month,
	})
}

/// YNAB-8.1 and YNAB-8.2, over stored integers. Also counts the overspent
/// category months, which come from the same chain.
fn checks(
	read: &Read,
	plan_source: &[Option<usize>],
	sources: &[SourceInfo],
	cells: &[Cell],
	spent: &HashMap<(usize, YearMonth), i64>,
	counts: &mut Counts,
) -> Vec<Finding> {
	let mut findings = Vec::new();
	let mut budgeted: HashMap<usize, BTreeMap<YearMonth, i64>> = HashMap::new();
	for cell in cells {
		budgeted
			.entry(cell.source)
			.or_default()
			.insert(cell.month, cell.amount);
	}
	let mut active: HashMap<usize, BTreeSet<YearMonth>> = HashMap::new();
	for (source, month) in spent.keys() {
		active.entry(*source).or_default().insert(*month);
	}
	for (source, months) in &budgeted {
		active
			.entry(*source)
			.or_default()
			.extend(months.keys().copied());
	}
	for (plan, source) in read.plan_records.iter().zip(plan_source) {
		if let Some(source) = source {
			active.entry(*source).or_default().insert(plan.month);
		}
	}
	let mut leftover: HashMap<(usize, YearMonth), i64> = HashMap::new();
	for (source, months) in &active {
		if sources[*source].placement != Placement::Expense {
			continue;
		}
		let mut previous = 0i64;
		for month in months {
			let plan_budget = budgeted
				.get(source)
				.and_then(|cells| cells.get(month))
				.copied()
				.unwrap_or(0);
			let activity = spent.get(&(*source, *month)).copied().unwrap_or(0);
			let assigned = counts.add(plan_budget, activity);
			let left = counts.add(assigned, previous.max(0));
			if left < 0 {
				counts.overspent += 1;
			}
			leftover.insert((*source, *month), left);
			previous = left;
		}
	}
	for (plan, source) in read.plan_records.iter().zip(plan_source) {
		let Some(source) = *source else { continue };
		let info = &sources[source];
		if !matches!(info.placement, Placement::Expense | Placement::Picked) {
			continue;
		}
		let stored = spent.get(&(source, plan.month)).copied().unwrap_or(0);
		if stored != plan.activity {
			findings.push(Finding {
				category: info.source.category.clone(),
				month: plan.month,
				kind: FindingKind::Activity,
				ynab: plan.activity,
				veritas: stored,
			});
		}
		if info.placement == Placement::Expense {
			let ours = leftover.get(&(source, plan.month)).copied().unwrap_or(0);
			if ours != plan.available {
				findings.push(Finding {
					category: info.source.category.clone(),
					month: plan.month,
					kind: FindingKind::Available,
					ynab: plan.available,
					veritas: ours,
				});
			}
		}
	}
	findings
}
