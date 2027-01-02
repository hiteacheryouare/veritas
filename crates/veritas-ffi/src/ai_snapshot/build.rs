use std::collections::{BTreeMap, BTreeSet};

use chrono::Days;
use veritas_domain::{
	AccountId, BudgetData, CivilDate, CoreError, Filing, InterestKind, Money, PayeeId, Posting,
	RateBasis, TransactionId, TransactionKind, YearMonth, rate_text,
};
use veritas_reports::{AdjustmentSource, Classification, ClassifiedRow, Decision, Leg};
use veritas_rules::{InterestBook, LinkedRows};
use veritas_session::account_type::{AccountType, effective_label, label_title};
use veritas_session::register::{self, Filter, Scope, Sort};
use veritas_session::{Backend, Session as CoreSession};

use super::AiSnapshotOptions;
use super::text::{NAME_CHARS, NOTE_CHARS, PAYEE_CHARS, clean};
use super::value::{
	Account, Bill, BudgetMonth, Counterpart, Envelope, EnvelopeGroup, Figures, Goal, Interest,
	Line, NetProfitMonth, Redaction, Row, Snapshot, Totals, Transactions,
};
use crate::Month;
use crate::bills::{BillAmountKind, BillStatus, upcoming};
use crate::budget::budget_month;
use crate::goals::{GoalPace, GoalState, goal_list};
use crate::money::CategoryKind;
use crate::reports::{balance_sheet, net_profit_report};

pub(super) const BILL_DAYS: u32 = 60;
pub(super) const NET_PROFIT_MONTHS: i32 = 6;

fn name(text: &str) -> String {
	clean(text, NAME_CHARS)
}

fn some(text: String) -> Option<String> {
	Some(text).filter(|text| !text.is_empty())
}

fn payee_name(text: &Option<String>) -> Option<String> {
	text.as_deref()
		.and_then(|text| some(clean(text, PAYEE_CHARS)))
}

fn minor(amount: i64) -> Money {
	Money::from_minor(amount)
}

fn month_text(month: Month) -> String {
	YearMonth::new(month.year, month.month)
		.map(|month| month.to_string())
		.unwrap_or_default()
}

fn type_code(account_type: AccountType) -> &'static str {
	match account_type {
		AccountType::Cash => "cash",
		AccountType::Credit => "credit",
		AccountType::InvestmentOrOtherAsset => "investmentOrOtherAsset",
		AccountType::Loan => "loan",
	}
}

/// SNAP-0.8: what the user chose to leave out, by id.
pub(super) struct LeftOut {
	accounts: BTreeSet<String>,
	categories: BTreeSet<String>,
}

impl LeftOut {
	fn new(options: &AiSnapshotOptions) -> Self {
		Self {
			accounts: options.left_out_account_ids.iter().cloned().collect(),
			categories: options.left_out_category_ids.iter().cloned().collect(),
		}
	}

	fn is_empty(&self) -> bool {
		self.accounts.is_empty() && self.categories.is_empty()
	}

	fn account(&self, id: &str) -> bool {
		self.accounts.contains(id)
	}

	fn category(&self, id: Option<&str>) -> bool {
		id.is_some_and(|id| self.categories.contains(id))
	}
}

/// SNAP-0.5: what the budget read does not say about a category.
struct CategoryFlags {
	archived: BTreeSet<String>,
	closed_goal: BTreeSet<String>,
}

struct Figs {
	accounts: Vec<Account>,
	totals: Totals,
	types: BTreeMap<String, &'static str>,
	months: Vec<BudgetMonth>,
	goals: Vec<Goal>,
	missed_bills: Vec<Bill>,
	bills: Vec<Bill>,
	net_profit: Vec<NetProfitMonth>,
}

pub(super) fn build<B: Backend>(
	session: &mut CoreSession<B>,
	options: &AiSnapshotOptions,
	today: CivilDate,
	as_of: &str,
	cap: usize,
) -> Result<Snapshot, CoreError> {
	let left_out = LeftOut::new(options);
	let budget_id = session.budget_id()?;
	let budget_name = session.budget_name()?.map(|text| name(&text));
	let currency = session.data()?.format.currency_code.clone();
	let old_scale_notice = veritas_session::amount_scale::old_scale_notice(session.data()?);
	let figs = session.with_sheet_and_classification(today, |data, sheet, classification| {
		let (accounts, totals, types) = account_figures(data, classification, today, &left_out)?;
		let this_month = today.year_month();
		let mut asked = Vec::new();
		for month in [this_month.offset(-1)?, this_month] {
			let read = budget_month(data, sheet, Month::from(month))?;
			if !asked
				.iter()
				.any(|seen: &crate::BudgetMonth| seen.month == read.month)
			{
				asked.push(read);
			}
		}
		let first_month = asked
			.last()
			.map(|read| read.first_month)
			.ok_or_else(|| CoreError::Internal("the snapshot read no budget month".to_owned()))?;
		let first = this_month
			.offset(-NET_PROFIT_MONTHS)?
			.max(YearMonth::new(first_month.year, first_month.month)?);
		let profit = net_profit_report(data, classification, first, this_month, &|| false)?;
		let (missed_bills, bills) = bill_figures(data, today, &types, &left_out)?;
		let goal_reads = goal_list(data, sheet, classification)?;
		let flags = CategoryFlags {
			archived: data
				.category_meta
				.iter()
				.filter(|(_, meta)| meta.archived_on.is_some())
				.map(|(id, _)| id.as_str().to_owned())
				.collect(),
			closed_goal: goal_reads
				.goals
				.iter()
				.filter(|goal| goal.state == GoalState::Closed)
				.map(|goal| goal.category_id.clone())
				.collect(),
		};
		Ok(Figs {
			accounts,
			totals,
			types,
			months: month_figures(&asked, &flags, &left_out)?,
			goals: goal_reads
				.goals
				.iter()
				.filter(|goal| !left_out.category(Some(&goal.category_id)))
				.map(goal_figures)
				.collect(),
			missed_bills,
			bills,
			net_profit: profit
				.months
				.iter()
				.filter_map(|column| net_profit_figures(column, this_month))
				.collect(),
		})
	})?;
	let transactions = match options.transaction_months {
		Some(months) => Some(transactions(
			session,
			months,
			today,
			cap,
			&figs.types,
			&left_out,
		)?),
		None => None,
	};
	Ok(Snapshot {
		budget_id,
		budget_name,
		as_of: as_of.to_owned(),
		as_of_date: today.to_string(),
		currency,
		old_scale_notice,
		redaction: Redaction {
			hide_payees: options.hide_payees,
			hide_notes: options.hide_notes,
			amounts: options.amounts,
			left_out_accounts: left_out.accounts.len(),
			left_out_categories: left_out.categories.len(),
		},
		accounts: figs.accounts,
		totals: figs.totals,
		months: figs.months,
		goals: figs.goals,
		missed_bills: figs.missed_bills,
		bills: figs.bills,
		net_profit: figs.net_profit,
		transactions,
		append_instructions: options.append_instructions,
	})
}

fn interest(
	book: &InterestBook,
	account: &AccountId,
	today: CivilDate,
) -> Result<Option<Interest>, CoreError> {
	let data = book.budget();
	let Some(settings) = data
		.tracked_interest(account)
		.filter(|_| book.tracks(account))
	else {
		return Ok(None);
	};
	let posting = match &settings.kind {
		InterestKind::Savings { posting, .. } => Some(match posting {
			Posting::Ask => "ask",
			Posting::Auto => "auto",
		}),
		InterestKind::Loan { .. } => None,
	};
	Ok(Some(Interest {
		rate: data.rate_entry_on(account, today).map(|entry| {
			let basis = match entry.basis {
				RateBasis::Nominal => "apr",
				RateBasis::Apy => "apy",
			};
			(rate_text(entry.rate_e8, '.'), basis)
		}),
		posting,
		paying: settings.is_loan().then(|| !book.adds_on(account, today)),
		estimated_on: today.to_string(),
		unpaid: book
			.unpaid(account, today)?
			.map(|unpaid| unpaid.interest)
			.filter(|interest| *interest > Money::ZERO),
		waiting: book
			.waiting(account)?
			.into_iter()
			.map(|entry| (entry.end.to_string(), entry.amount))
			.collect(),
	}))
}

type AccountFigures = (Vec<Account>, Totals, BTreeMap<String, &'static str>);

/// SNAP-1: balances come from the balance sheet as of `today`. The sheet
/// gives what a liability owes as a positive number; this is the one place
/// it is negated. The type comes from the one liability test (ST-9.1,
/// ST-11.9), not from the side of the sheet the line landed on.
fn account_figures(
	data: &BudgetData,
	classification: &Classification,
	today: CivilDate,
	left_out: &LeftOut,
) -> Result<AccountFigures, CoreError> {
	let sheet = balance_sheet(data, classification, today, today)?;
	let linked = LinkedRows::new(data);
	let book = InterestBook::new(&linked, today)?;
	let mut accounts = Vec::new();
	let mut types = BTreeMap::new();
	for (sections, liability) in [(&sheet.assets, false), (&sheet.liabilities, true)] {
		for line in sections.iter().flat_map(|section| &section.accounts) {
			let id = AccountId::new(line.account_id.as_str());
			let off_budget = data
				.accounts
				.get(&id)
				.is_some_and(|account| account.off_budget);
			let balance = if liability {
				minor(line.amount).checked_neg()?
			} else {
				minor(line.amount)
			};
			let placed = veritas_reports::placement(data, &id, balance).liability;
			let account_type = AccountType::of(off_budget, placed);
			types.insert(line.account_id.clone(), type_code(account_type));
			if left_out.account(&line.account_id) {
				continue;
			}
			accounts.push(Account {
				id: line.account_id.clone(),
				name: name(&line.name),
				kind: type_code(account_type),
				sentence: format!("{}: {}", account_type.title(), account_type.sentence()),
				label: effective_label(data, &id, account_type).map(label_title),
				balance,
				closed: line.closed,
				deleted: line.deleted,
				value_updated_on: veritas_reports::value_updated_on(data, &id, today)
					.map(|date| date.to_string()),
				card_kind: data.stored_value_card(&id).map(|card| card.kind.stored()),
				interest: interest(&book, &id, today)?,
			});
		}
	}
	let totals = Totals {
		assets: minor(sheet.total_assets),
		liabilities: minor(sheet.total_liabilities),
		net_worth: minor(sheet.net_worth),
	};
	Ok((accounts, totals, types))
}

fn kind_word(kind: CategoryKind) -> &'static str {
	match kind {
		CategoryKind::Income => "income",
		CategoryKind::Expense => "expense",
		CategoryKind::DebtPrincipal => "debt_principal",
		CategoryKind::Savings => "savings",
	}
}

/// SNAP-2: `budgeted` on the month is the sheet's figure negated once, so it
/// reads positive like every envelope's.
fn month_figures(
	reads: &[crate::BudgetMonth],
	flags: &CategoryFlags,
	left_out: &LeftOut,
) -> Result<Vec<BudgetMonth>, CoreError> {
	let busy: BTreeSet<&str> = reads
		.iter()
		.flat_map(|read| &read.groups)
		.flat_map(|group| &group.envelopes)
		.filter(|envelope| envelope.budgeted != 0 || envelope.spent != 0 || envelope.available != 0)
		.map(|envelope| envelope.id.as_str())
		.collect();
	reads
		.iter()
		.map(|read| {
			let mut groups = Vec::new();
			for group in &read.groups {
				let listed: Vec<&crate::EnvelopeRow> = group
					.envelopes
					.iter()
					.filter(|envelope| {
						!(group.hidden || envelope.hidden) || busy.contains(envelope.id.as_str())
					})
					.collect();
				if !listed.is_empty()
					&& listed
						.iter()
						.all(|envelope| left_out.category(Some(&envelope.id)))
				{
					continue;
				}
				let envelopes: Vec<Envelope> = listed
					.into_iter()
					.filter(|envelope| !left_out.category(Some(&envelope.id)))
					.map(|envelope| Envelope {
						id: envelope.id.clone(),
						name: name(&envelope.name),
						hidden: group.hidden || envelope.hidden,
						archived: flags.archived.contains(&envelope.id),
						closed_goal: flags.closed_goal.contains(&envelope.id),
						kind: kind_word(envelope.kind),
						rollover: envelope.carryover,
						figures: if group.is_income {
							Figures::Income {
								received: minor(envelope.spent),
							}
						} else {
							Figures::Expense {
								budgeted: minor(envelope.budgeted),
								activity: minor(envelope.spent),
								available: minor(envelope.available),
							}
						},
					})
					.collect();
				let busy_group = group.budgeted != 0 || group.spent != 0 || group.available != 0;
				if group.hidden && envelopes.is_empty() && !busy_group {
					continue;
				}
				groups.push(EnvelopeGroup {
					id: group.id.clone(),
					name: name(&group.name),
					hidden: group.hidden,
					is_income: group.is_income,
					figures: if group.is_income {
						Figures::Income {
							received: minor(group.spent),
						}
					} else {
						Figures::Expense {
							budgeted: minor(group.budgeted),
							activity: minor(group.spent),
							available: minor(group.available),
						}
					},
					envelopes,
				});
			}
			Ok(BudgetMonth {
				month: month_text(read.month),
				to_budget: minor(read.to_budget),
				budget_income: minor(read.income),
				from_last_month: minor(read.from_last_month),
				overspent_last_month: minor(read.overspent_last_month),
				budgeted: minor(read.budgeted).checked_neg()?,
				for_next_month: minor(read.for_next_month),
				activity: minor(read.spent),
				available: minor(read.available),
				groups,
			})
		})
		.collect()
}

/// SNAP-3: a closed goal is identity only; progressAmount, spent and the
/// ETA month are never carried.
fn goal_figures(goal: &crate::GoalSummary) -> Goal {
	let closed = goal.state == GoalState::Closed;
	let reached = matches!(goal.state, GoalState::Reached | GoalState::ReachedSpent);
	let active_with_date = goal.state == GoalState::Active && goal.target_date.is_some();
	Goal {
		id: goal.id.clone(),
		category_id: goal.category_id.clone(),
		name: name(&goal.name),
		state: match goal.state {
			GoalState::Active => "active",
			GoalState::Reached => "reached",
			GoalState::ReachedSpent => "reachedSpent",
			GoalState::Closed => "closed",
		},
		target: minor(goal.target),
		reached_month: closed
			.then_some(goal.reached_month)
			.flatten()
			.map(month_text),
		closed_month: closed
			.then_some(goal.closed_month)
			.flatten()
			.map(month_text),
		available: (!closed).then_some(minor(goal.available)),
		target_date: (!closed).then(|| goal.target_date.clone()).flatten(),
		progress_percent: (!closed).then_some(goal.progress_percent),
		suggested_monthly: if active_with_date {
			goal.suggested_monthly.map(minor)
		} else {
			None
		},
		months_left: if active_with_date {
			goal.months_left
		} else {
			None
		},
		pace: if active_with_date && !reached {
			goal.pace.map(|pace| match pace {
				GoalPace::OnTrack { .. } => "onTrack",
				GoalPace::Behind { .. } => "behind",
				GoalPace::NoHistory { .. } => "noHistory",
				GoalPace::NotAdding { .. } => "notAdding",
				GoalPace::TooSlow { .. } => "tooSlow",
			})
		} else {
			None
		},
	}
}

fn counterpart(
	data: &BudgetData,
	id: &AccountId,
	types: &BTreeMap<String, &'static str>,
	left_out: &LeftOut,
) -> Counterpart {
	if left_out.account(id.as_str()) {
		return Counterpart {
			id: String::new(),
			name: String::new(),
			kind: types.get(id.as_str()).copied(),
			left_out: true,
		};
	}
	Counterpart {
		id: id.to_string(),
		name: data
			.accounts
			.get(id)
			.map(|account| name(&account.name))
			.unwrap_or_default(),
		kind: types.get(id.as_str()).copied(),
		left_out: false,
	}
}

/// SNAP-0.8.1: the payee of a transfer is the other account's name, so it
/// goes with a left-out counterpart.
fn unless_left_out<T>(value: Option<T>, other: Option<&Counterpart>) -> Option<T> {
	if other.is_some_and(|other| other.left_out) {
		None
	} else {
		value
	}
}

/// SNAP-4: missed occurrences are one line per bill; the rest are the
/// window's dated occurrences.
fn bill_figures(
	data: &BudgetData,
	today: CivilDate,
	types: &BTreeMap<String, &'static str>,
	left_out: &LeftOut,
) -> Result<(Vec<Bill>, Vec<Bill>), CoreError> {
	let mut payees: BTreeMap<String, Option<String>> = BTreeMap::new();
	let mut missed: Vec<Bill> = Vec::new();
	let mut dated = Vec::new();
	for occurrence in upcoming(data, BILL_DAYS, today)? {
		if occurrence
			.account_id
			.as_deref()
			.is_some_and(|id| left_out.account(id))
		{
			continue;
		}
		if !payees.contains_key(&occurrence.bill_id) {
			let id = veritas_domain::ScheduleId::new(occurrence.bill_id.as_str());
			payees.insert(
				occurrence.bill_id.clone(),
				veritas_rules::schedule_parts(data, &id)
					.and_then(|(payee, ..)| payee)
					.map(|payee| payee.to_string()),
			);
		}
		let payee_id = payees.get(&occurrence.bill_id).cloned().flatten();
		let transfers_to = payee_id
			.as_deref()
			.and_then(|id| data.payees.get(&PayeeId::new(id)))
			.and_then(|payee| payee.transfer_account.as_ref())
			.map(|account| counterpart(data, account, types, left_out));
		let is_missed = occurrence.status == BillStatus::Missed;
		let bill = Bill {
			id: occurrence.bill_id.clone(),
			name: occurrence.name.as_deref().and_then(|text| some(name(text))),
			payee_id: unless_left_out(payee_id, transfers_to.as_ref()),
			payee: unless_left_out(payee_name(&occurrence.payee_name), transfers_to.as_ref()),
			date: occurrence.date,
			status: match occurrence.status {
				BillStatus::Missed => "missed",
				BillStatus::Due => "due",
				_ => "upcoming",
			},
			missed_count: is_missed.then_some(1),
			amount: occurrence.scheduled_amount.map(minor),
			amount_kind: occurrence.amount_kind.map(|kind| match kind {
				BillAmountKind::Exact => "exact",
				BillAmountKind::About => "about",
				BillAmountKind::Between => "between",
			}),
			direction: match veritas_rules::direction(
				data,
				&veritas_domain::ScheduleId::new(occurrence.bill_id.as_str()),
			) {
				veritas_rules::Direction::Out => "out",
				veritas_rules::Direction::In => "in",
				veritas_rules::Direction::Move => "move",
			},
			filed_as: Filing::from(occurrence.filing).stored(),
			account_id: occurrence.account_id,
			account: occurrence
				.account_name
				.as_deref()
				.and_then(|text| some(name(text))),
			auto_post: occurrence.auto_post,
			transfers_to,
		};
		if !is_missed {
			dated.push(bill);
		} else if let Some(seen) = missed.iter_mut().find(|seen| seen.id == bill.id) {
			seen.missed_count = seen.missed_count.map(|count| count + 1);
			if bill.date < seen.date {
				seen.date = bill.date;
			}
		} else {
			missed.push(bill);
		}
	}
	Ok((missed, dated))
}

fn net_profit_figures(
	column: &crate::NetProfitColumn,
	current: YearMonth,
) -> Option<NetProfitMonth> {
	let month = column.month?;
	let month = YearMonth::new(month.year, month.month).ok()?;
	Some(NetProfitMonth {
		month: month.to_string(),
		partial: month == current,
		income: minor(column.income.total),
		expenses: minor(column.expenses.total),
		interest_added: minor(column.added_interest.total),
		net_profit: minor(column.net_profit.total),
		debt_paydown: minor(column.debt_paydown.total),
		savings: minor(column.savings.total),
		net_cash_flow: minor(column.net_cash_flow.total),
		unreviewed: minor(column.unreviewed.total),
	})
}

fn kind_text(kind: TransactionKind) -> &'static str {
	match kind {
		TransactionKind::Income => "income",
		TransactionKind::Expense => "expense",
		TransactionKind::InternalTransfer => "internal_transfer",
		TransactionKind::DebtPrincipal => "debt_principal",
		TransactionKind::SavingsContribution => "savings_contribution",
		TransactionKind::StartingBalance => "starting_balance",
		TransactionKind::Adjustment => "adjustment",
	}
}

struct Classed {
	kind: Option<&'static str>,
	leg: Option<&'static str>,
	flags: Vec<&'static str>,
	adjustment: Option<&'static str>,
}

fn classed(row: Option<&ClassifiedRow>) -> Classed {
	let Some(row) = row else {
		return Classed {
			kind: None,
			leg: None,
			flags: Vec::new(),
			adjustment: None,
		};
	};
	let flags = [
		("needs_review", row.flags.needs_review),
		("misfiled", row.flags.misfiled),
		("kind_conflict", row.flags.kind_conflict),
		("unpaired", row.flags.unpaired),
		("no_cash", row.decision == Decision::AddedInterest),
	];
	Classed {
		kind: Some(kind_text(row.kind())),
		leg: Some(match row.leg {
			Leg::Primary => "primary",
			Leg::Mirror => "mirror",
		}),
		flags: flags
			.into_iter()
			.filter_map(|(label, on)| on.then_some(label))
			.collect(),
		adjustment: row.adjustment_source().map(|source| match source {
			AdjustmentSource::Reconciliation => "reconciliation",
			AdjustmentSource::OffBudgetInterest => "offbudget_interest",
			AdjustmentSource::OffBudgetRevaluation => "offbudget_revaluation",
		}),
	}
}

/// SNAP-0.8.1 and SNAP-0.8.2: a row in a left-out account goes, and so does
/// one in a left-out category. A split goes whole when any line is left out.
fn left_out_row(row: &register::RegisterRow, left_out: &LeftOut) -> bool {
	left_out.account(row.account.as_str())
		|| left_out.category(row.category.as_ref().map(|id| id.as_str()))
		|| row
			.lines
			.iter()
			.any(|line| left_out.category(line.category.as_ref().map(|id| id.as_str())))
}

/// SNAP-6.3: the newest `cap` rows win, and a cut never leaves a day half in.
/// Leave-outs come first, so the counts never show how many went (SNAP-0.8.3).
fn transactions<B: Backend>(
	session: &mut CoreSession<B>,
	months: u32,
	today: CivilDate,
	cap: usize,
	types: &BTreeMap<String, &'static str>,
	left_out: &LeftOut,
) -> Result<Transactions, CoreError> {
	let back = i32::try_from(months.saturating_sub(1)).map_err(|_| CoreError::Overflow)?;
	let first = today.year_month().offset(-back)?.first_day();
	let filter = Filter {
		from: Some(first),
		to: Some(today),
		..Filter::default()
	};
	let mut page = session.register_page(&Scope::All, &filter, Sort::DEFAULT, 0, cap + 1)?;
	if !left_out.is_empty() {
		page = session.register_page(&Scope::All, &filter, Sort::DEFAULT, 0, page.total)?;
		page.rows.retain(|row| !left_out_row(row, left_out));
		page.total = page.rows.len();
		page.rows.truncate(cap + 1);
	}
	let total_matching = page.total;
	let (rows, effective_from, partial_day) =
		cut_to_whole_days(page.rows, cap, first, |row| row.date)?;
	let listed = session.with_classification(|data, classification| {
		let estimates = data.estimated_interest();
		Ok(rows
			.iter()
			.map(|row| list_row(data, classification, row, types, left_out, &estimates))
			.collect::<Vec<_>>())
	})?;
	Ok(Transactions {
		requested_from: first.to_string(),
		effective_from: effective_from.to_string(),
		to: today.to_string(),
		total_matching,
		partial_day,
		rows: listed,
	})
}

/// Rows arrive newest first with one extra beyond `cap`. A day that the cap
/// would split is dropped whole, unless it is the only day, which is kept and
/// reported as partial.
fn cut_to_whole_days<T: Clone>(
	mut rows: Vec<T>,
	cap: usize,
	first: CivilDate,
	date: impl Fn(&T) -> CivilDate,
) -> Result<(Vec<T>, CivilDate, Option<String>), CoreError> {
	if rows.len() <= cap || cap == 0 {
		return Ok((rows, first, None));
	}
	let extra = date(&rows[cap]);
	rows.truncate(cap);
	let last = date(&rows[cap - 1]);
	if extra != last {
		return Ok((rows, last, None));
	}
	let kept: Vec<T> = rows
		.iter()
		.filter(|row| date(row) != last)
		.cloned()
		.collect();
	if kept.is_empty() {
		return Ok((rows, last, Some(last.to_string())));
	}
	let next = last
		.naive()
		.checked_add_days(Days::new(1))
		.map(CivilDate::from)
		.ok_or(CoreError::Overflow)?;
	Ok((kept, next, None))
}

fn list_row(
	data: &BudgetData,
	classification: &Classification,
	row: &register::RegisterRow,
	types: &BTreeMap<String, &'static str>,
	left_out: &LeftOut,
	estimates: &BTreeSet<&TransactionId>,
) -> Row {
	let split = !row.lines.is_empty();
	let own = if split {
		classed(None)
	} else {
		classed(classification.get(&row.id))
	};
	let transfer_to = row
		.transfer_account
		.as_ref()
		.map(|account| counterpart(data, account, types, left_out));
	let value_update = row.value_update.is_some();
	Row {
		id: row.id.to_string(),
		date: row.date.to_string(),
		account_id: row.account.to_string(),
		account: name(&row.account_name),
		amount: row.amount,
		payee_id: unless_left_out(
			row.payee.as_ref().map(ToString::to_string),
			transfer_to.as_ref(),
		)
		.filter(|_| !value_update),
		payee: unless_left_out(payee_name(&row.payee_name), transfer_to.as_ref())
			.filter(|_| !value_update),
		category_id: row.category.as_ref().map(ToString::to_string),
		category: row
			.category_name
			.as_deref()
			.and_then(|text| some(name(text))),
		kind: own.kind,
		leg: own.leg,
		flags: own.flags,
		notes: row
			.notes
			.as_deref()
			.filter(|_| !value_update)
			.and_then(|text| some(clean(text, NOTE_CHARS))),
		transfer_to,
		adjustment: own.adjustment,
		split_difference: row.split_difference,
		lines: row
			.lines
			.iter()
			.map(|line| {
				let own = classed(classification.get(&line.id));
				let transfer_to = line
					.transfer_account
					.as_ref()
					.map(|account| counterpart(data, account, types, left_out));
				Line {
					amount: line.amount,
					payee_id: unless_left_out(
						line.payee.as_ref().map(ToString::to_string),
						transfer_to.as_ref(),
					),
					payee: unless_left_out(payee_name(&line.payee_name), transfer_to.as_ref()),
					category_id: line.category.as_ref().map(ToString::to_string),
					category: line
						.category_name
						.as_deref()
						.and_then(|text| some(name(text))),
					kind: own.kind,
					leg: own.leg,
					flags: own.flags,
					notes: line
						.notes
						.as_deref()
						.and_then(|text| some(clean(text, NOTE_CHARS))),
					transfer_to,
					estimate: estimates.contains(&line.id),
				}
			})
			.collect(),
		value_update,
		estimate: estimates.contains(&row.id),
	}
}

#[cfg(test)]
mod cut_tests {
	use super::*;

	fn day(text: &str) -> CivilDate {
		let part = |range: std::ops::Range<usize>| text[range].parse::<u32>().unwrap();
		CivilDate::new(i32::try_from(part(0..4)).unwrap(), part(5..7), part(8..10)).unwrap()
	}

	fn rows(days: &[&str]) -> Vec<(usize, CivilDate)> {
		days.iter()
			.enumerate()
			.map(|(at, text)| (at, day(text)))
			.collect()
	}

	fn cut(days: &[&str], cap: usize) -> (Vec<usize>, String, Option<String>) {
		let (kept, from, partial) =
			cut_to_whole_days(rows(days), cap, day("2026-01-01"), |row| row.1).unwrap();
		(
			kept.iter().map(|row| row.0).collect(),
			from.to_string(),
			partial,
		)
	}

	#[test]
	fn under_the_cap_nothing_is_cut() {
		let (kept, from, partial) = cut(&["2026-03-03", "2026-03-02"], 3);
		assert_eq!(
			(kept, from.as_str(), partial),
			(vec![0, 1], "2026-01-01", None)
		);
	}

	#[test]
	fn a_cut_between_days_starts_at_the_last_kept_day() {
		let (kept, from, partial) = cut(&["2026-03-03", "2026-03-02", "2026-03-01"], 2);
		assert_eq!(
			(kept, from.as_str(), partial),
			(vec![0, 1], "2026-03-02", None)
		);
	}

	#[test]
	fn a_split_day_is_dropped_whole_and_the_start_moves_to_the_next_day() {
		let (kept, from, partial) = cut(
			&[
				"2026-03-03",
				"2026-03-02",
				"2026-03-02",
				"2026-03-02",
				"2026-03-01",
			],
			3,
		);
		assert_eq!(
			(kept, from.as_str(), partial),
			(vec![0], "2026-03-03", None)
		);
	}

	#[test]
	fn one_day_bigger_than_the_cap_is_kept_and_called_partial() {
		let (kept, from, partial) = cut(&["2026-03-02", "2026-03-02", "2026-03-02"], 2);
		assert_eq!(kept, vec![0, 1]);
		assert_eq!(from, "2026-03-02");
		assert_eq!(partial.as_deref(), Some("2026-03-02"));
	}
}

#[cfg(test)]
mod goal_pace_tests {
	use super::*;
	use crate::{GoalPace, GoalSummary, MoneyTone, Month};

	fn active(pace: GoalPace) -> GoalSummary {
		GoalSummary {
			id: "goal".to_owned(),
			category_id: "boat".to_owned(),
			name: "Boat".to_owned(),
			target: 1_000_000,
			target_date: Some("2027-04-30".to_owned()),
			icon: None,
			color: None,
			state: GoalState::Active,
			available: 2_000,
			spent: 0,
			tone: MoneyTone::Low,
			progress_percent: 0,
			progress_amount: 2_000,
			suggested_monthly: Some(199_600),
			months_left: Some(5),
			pace: Some(pace),
			reached_month: None,
			closed_month: None::<Month>,
			later_budget: Vec::new(),
			new_activity: false,
		}
	}

	#[test]
	fn a_pace_past_the_cap_is_not_labeled_not_adding() {
		let slow = goal_figures(&active(GoalPace::TooSlow {
			needed_monthly: 199_600,
		}));
		assert_eq!(slow.pace, Some("tooSlow"));
		let stalled = goal_figures(&active(GoalPace::NotAdding {
			needed_monthly: 199_600,
		}));
		assert_eq!(stalled.pace, Some("notAdding"));
	}
}
