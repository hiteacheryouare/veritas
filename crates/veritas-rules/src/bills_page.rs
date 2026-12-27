//! What the Bills page counts (docs/finance/bills.md BL-6): which way a
//! bill's money goes, which of its dates are still unpaid, and what its
//! linked rows paid in a month.

use std::collections::HashSet;

use chrono::Days;
use serde_json::Value;
use veritas_domain::{
	AccountId, BudgetData, CategoryId, CivilDate, CoreError, Money, PayeeId, Schedule, ScheduleId,
	SplitRole, Transaction, YearMonth,
};

use crate::bill::{Bill, BillDate, amount_kind, read_bill, schedule_slots};
use crate::js;
use crate::linked::LinkedRows;
use crate::posting::{Facts, bill_dates, facts};
use crate::schedule::paid_window_start;

/// BL-6 rule 3. Out is money leaving the budget's accounts, In is money
/// arriving from outside them, and Move is neither.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Direction {
	Out,
	In,
	Move,
}

/// BL-6 rule 5: one occurrence's magnitudes. `low == high` for one amount.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct AmountRange {
	pub low: Money,
	pub high: Money,
	pub about: bool,
}

/// One payment or receipt counted once (BL-6 rule 6), as a magnitude.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MonthPayment {
	pub schedule: ScheduleId,
	pub date: CivilDate,
	pub amount: Money,
	/// Counts in Paid in {month}. False for money received.
	pub out: bool,
	/// The row's payee, to name a bill that was deleted.
	pub payee: Option<PayeeId>,
}

/// CLS-1's live row: not deleted, and not a line of a deleted split.
fn live(budget: &BudgetData, transaction: &Transaction) -> bool {
	!transaction.tombstone
		&& match &transaction.split {
			SplitRole::Child { parent } => budget
				.transactions
				.get(parent)
				.is_some_and(|parent| !parent.tombstone),
			_ => true,
		}
}

/// An account with no row is off-budget (CLS-1). No account at all counts as on-budget.
fn on_budget(budget: &BudgetData, account: Option<&AccountId>) -> bool {
	account.is_none_or(|id| {
		budget
			.accounts
			.get(id)
			.is_some_and(|account| !account.off_budget)
	})
}

fn transfer_account(budget: &BudgetData, transaction: &Transaction) -> Option<AccountId> {
	transaction
		.payee
		.as_ref()
		.and_then(|payee| budget.payees.get(payee))
		.and_then(|payee| payee.transfer_account.clone())
}

fn has_amount(schedule: &Schedule, budget: &BudgetData) -> bool {
	amount_kind(schedule, budget).is_some()
}

/// What decides where a schedule's money goes and where it is filed: BL-6
/// rule 3 and BL-7 rule 1.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Route {
	pub direction: Direction,
	/// The side of a transfer that isn't the payer: `Some(None)` when the
	/// schedule names no account for it, `None` when it isn't a transfer.
	pub receiver: Option<Option<AccountId>>,
	/// A single date. A date Veritas can't read counts as repeating.
	pub one_time: bool,
	/// The money leaves the schedule's own account, or it has no amount.
	pub gives: bool,
}

impl Route {
	/// BL-6 rule 7's word for it is Received: money coming in, or a move whose
	/// own account takes it.
	pub fn receives(&self) -> bool {
		self.direction == Direction::In || (self.direction == Direction::Move && !self.gives)
	}
}

fn route(
	budget: &BudgetData,
	account: Option<AccountId>,
	payee: Option<&PayeeId>,
	gives: bool,
	one_time: bool,
	pays_income: impl FnOnce() -> bool,
) -> Route {
	let other = payee
		.and_then(|payee| budget.payees.get(payee))
		.and_then(|payee| payee.transfer_account.clone());
	let Some(other) = other else {
		return Route {
			direction: if !on_budget(budget, account.as_ref()) {
				Direction::Move
			} else if gives {
				Direction::Out
			} else {
				Direction::In
			},
			receiver: None,
			one_time,
			gives,
		};
	};
	let (payer, receiver) = if gives {
		(account, Some(other))
	} else {
		(Some(other), account)
	};
	let direction = if on_budget(budget, payer.as_ref()) {
		Direction::Out
	} else if on_budget(budget, receiver.as_ref()) && pays_income() {
		Direction::In
	} else {
		Direction::Move
	};
	Route {
		direction,
		receiver: Some(receiver),
		one_time,
		gives,
	}
}

/// The route of a stored schedule, a deleted one included. `None` when its
/// rule can't be read.
pub fn schedule_route(budget: &BudgetData, id: &ScheduleId) -> Option<Route> {
	let schedule = budget.schedules.get(id)?;
	let facts = facts(schedule, budget)?;
	let amount = if has_amount(schedule, budget) {
		facts.amount.ok()
	} else {
		None
	};
	let one_time = facts.date.is_some() && !facts.recurring();
	Some(route(
		budget,
		facts.account.clone(),
		facts.payee.as_ref(),
		amount.is_none_or(|amount| amount <= 0),
		one_time,
		|| {
			read_bill(schedule, budget.rules.get(&schedule.rule), budget)
				.ok()
				.and_then(|view| view.bill.category)
				.is_some_and(|category| income(budget, &category))
		},
	))
}

impl Bill {
	/// The route this bill would have once saved.
	pub fn route(&self, budget: &BudgetData) -> Route {
		let payee = self
			.payee
			.as_ref()
			.map(|payee| budget.payee_mapping.get(payee).unwrap_or(payee));
		route(
			budget,
			self.account.clone(),
			payee,
			self.amount.posted().minor() <= 0,
			matches!(self.date, BillDate::Once(_)),
			|| {
				self.category
					.as_ref()
					.is_some_and(|category| income(budget, category))
			},
		)
	}
}

fn income(budget: &BudgetData, category: &CategoryId) -> bool {
	budget
		.categories
		.get(category)
		.is_some_and(|category| category.is_income)
}

/// BL-6 rule 3, decided from the bill's rule. A schedule Veritas can't read is Out.
pub fn direction(budget: &BudgetData, id: &ScheduleId) -> Direction {
	schedule_route(budget, id).map_or(Direction::Out, |route| route.direction)
}

fn whole_rows<'a>(
	budget: &'a BudgetData,
	linked: &'a LinkedRows,
	id: &ScheduleId,
) -> impl Iterator<Item = &'a Transaction> {
	linked
		.of(id)
		.iter()
		.copied()
		.filter(|row| live(budget, row) && !linked_parent(budget, row))
}

/// Whether any live row is linked to the schedule, whichever way it went.
pub fn has_linked(budget: &BudgetData, linked: &LinkedRows, id: &ScheduleId) -> bool {
	whole_rows(budget, linked, id).next().is_some()
}

/// BL-6 rule 9: the latest linked row that went the schedule's own way, as a
/// magnitude.
pub fn last_linked(
	budget: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
) -> Option<(CivilDate, Money)> {
	let latest = |out: bool| {
		whole_rows(budget, linked, id)
			.filter(|row| {
				let amount = row.amount.minor();
				row.transfer.is_some()
					|| transfer_account(budget, row).is_some()
					|| (if out { amount < 0 } else { amount > 0 })
			})
			.max_by(|a, b| {
				a.date
					.cmp(&b.date)
					.then_with(|| b.amount.cmp(&a.amount))
					.then_with(|| b.id.cmp(&a.id))
			})
			.map(|row| {
				(
					row.date,
					Money::from_minor(row.amount.minor().saturating_abs()),
				)
			})
	};
	match schedule_route(budget, id) {
		Some(route) => latest(route.gives),
		None => latest(true).or_else(|| latest(false)),
	}
}

fn linked_parent(budget: &BudgetData, row: &Transaction) -> bool {
	match &row.split {
		SplitRole::Child { parent } => budget
			.transactions
			.get(parent)
			.is_some_and(|parent| parent.schedule.is_some()),
		_ => false,
	}
}

/// BL-6 rule 5: what one occurrence adds, or `None` for a bill with no
/// amount or one Veritas can't read. A range across zero takes the end on
/// the side of its midpoint, the money that moves on the bill's own account.
pub fn amount_range(budget: &BudgetData, id: &ScheduleId) -> Option<AmountRange> {
	let schedule = budget.schedules.get(id)?;
	let rule = budget.rules.get(&schedule.rule)?;
	let conditions: Vec<Value> = serde_json::from_str(&rule.conditions_json).ok()?;
	let condition = conditions.get(schedule_slots(&conditions).amount?)?;
	let value = condition.get("value")?;
	let magnitude = |minor: i64| minor.checked_abs().map(Money::from_minor);
	match condition["op"].as_str()? {
		"isbetween" => {
			let one = js::integer(value.get("num1")?)?;
			let two = js::integer(value.get("num2")?)?;
			let (low, high) = if one.signum() * two.signum() >= 0 {
				let (a, b) = (magnitude(one)?, magnitude(two)?);
				(a.min(b), a.max(b))
			} else {
				let matching = if one.checked_add(two)? > 0 {
					one.max(two)
				} else {
					one.min(two)
				};
				(Money::from_minor(0), magnitude(matching)?)
			};
			Some(AmountRange {
				low,
				high,
				about: false,
			})
		}
		op @ ("is" | "isapprox") => {
			let amount = magnitude(js::integer(value)?)?;
			Some(AmountRange {
				low: amount,
				high: amount,
				about: op == "isapprox",
			})
		}
		_ => None,
	}
}

/// Why nothing can be posted for a schedule (BL-5 rule 13, BL-6 rule 11).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AccountProblem {
	NotChosen,
	/// Deleted, or missing from the budget.
	Deleted,
	Closed,
	/// The other account of a transfer is deleted, or missing from the budget.
	OtherDeleted,
	/// The other account of a transfer is closed.
	OtherClosed,
}

impl AccountProblem {
	/// What a person who asks for the post is told.
	pub fn refusal(self) -> &'static str {
		match self {
			Self::NotChosen => "Choose an account first, so we know where the transaction goes.",
			Self::Deleted => {
				"Its account was deleted. Choose another one, so we know where the transaction goes."
			}
			Self::Closed => {
				"Its account is closed. Choose an open one, or end it if you're done with it."
			}
			Self::OtherDeleted => {
				"It moves money to or from a deleted account. Choose another one, or end it if \
				 you're done with it."
			}
			Self::OtherClosed => {
				"It moves money to or from a closed account. Choose an open one, or end it if \
				 you're done with it."
			}
		}
	}
}

/// `None` when everything a post for this schedule would touch is live and
/// open, and for a rule that can't be read.
pub fn account_problem(budget: &BudgetData, id: &ScheduleId) -> Option<AccountProblem> {
	let facts = facts(budget.schedules.get(id)?, budget)?;
	own_account_problem(&facts, budget)
		.or_else(|| other_account_problem(facts.payee.as_ref(), budget))
}

pub(crate) fn own_account_problem(facts: &Facts, budget: &BudgetData) -> Option<AccountProblem> {
	let Some(account) = &facts.account else {
		return Some(AccountProblem::NotChosen);
	};
	match budget.accounts.get(account) {
		Some(account) if !account.tombstone => account.closed.then_some(AccountProblem::Closed),
		_ => Some(AccountProblem::Deleted),
	}
}

/// What is wrong with the account a transfer payee stands for. `None` for any
/// other payee.
pub fn other_account_problem(
	payee: Option<&PayeeId>,
	budget: &BudgetData,
) -> Option<AccountProblem> {
	let account = budget.payees.get(payee?)?.transfer_account.as_ref()?;
	match budget.accounts.get(account) {
		Some(account) if !account.tombstone => {
			account.closed.then_some(AccountProblem::OtherClosed)
		}
		_ => Some(AccountProblem::OtherDeleted),
	}
}

/// BL-6's auto-posting. Actual's service posts for any live account that isn't
/// closed (`lc/server/schedules/app.ts:687-695`), whatever the other side of a
/// transfer is; BL-6 rule 11 doesn't.
pub fn auto_posting(budget: &BudgetData, id: &ScheduleId) -> bool {
	steps_by_date(budget, id) && account_problem(budget, id).is_none()
}

/// Why the daily run skips a transfer that Actual will post when its date
/// comes: `OtherClosed` or `OtherDeleted` (BL-6 rule 11).
pub fn posted_only_by_actual(
	budget: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
) -> Option<AccountProblem> {
	let schedule = budget.schedules.get(id)?;
	let is_live = !schedule.tombstone && !schedule.completed;
	let is_paid_once = || {
		facts(schedule, budget).is_some_and(|facts| !facts.recurring())
			&& schedule
				.next_date
				.is_some_and(|next| !unpaid_test(budget, linked, schedule)(next))
	};
	if !is_live || !steps_by_date(budget, id) || is_paid_once() {
		return None;
	}
	account_problem(budget, id)
}

/// Whether the daily run takes this schedule one date at a time, so a past
/// date it hasn't posted stays unpaid.
fn steps_by_date(budget: &BudgetData, id: &ScheduleId) -> bool {
	budget.schedules.get(id).is_some_and(|schedule| {
		schedule.posts_transaction
			&& facts(schedule, budget)
				.is_some_and(|facts| own_account_problem(&facts, budget).is_none())
	})
}

/// BL-6 rule 2: the bill's unpaid dates through `through`, oldest first. When
/// none falls on or before `through`, the first unpaid date after it, however
/// far, so a yearly bill still has a next date to show. Empty for a bill
/// that is paused, ended, deleted or has no next date.
pub fn unpaid_dates(
	budget: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	through: CivilDate,
	today: CivilDate,
) -> Result<Vec<CivilDate>, CoreError> {
	let Some(schedule) = budget
		.schedules
		.get(id)
		.filter(|schedule| !schedule.tombstone && !schedule.completed)
	else {
		return Ok(Vec::new());
	};
	let Some(next) = schedule.next_date else {
		return Ok(Vec::new());
	};
	let facts = facts(schedule, budget);
	let unpaid = unpaid_test(budget, linked, schedule);
	let keeps_past = unpaid(next) || steps_by_date(budget, id);
	let repeats = facts.as_ref().is_some_and(|facts| facts.date.is_some());
	let mut years = 1;
	loop {
		let far = through
			.max(next)
			.naive()
			.checked_add_days(Days::new(366 * years))
			.map(CivilDate::from)
			.ok_or(CoreError::Overflow)?;
		let later = if repeats {
			bill_dates(budget, id, next, far).unwrap_or_default()
		} else {
			Vec::new()
		};
		let mut dates = Vec::new();
		for date in std::iter::once(next).chain(later.into_iter().filter(|date| *date > next)) {
			if date > through && !dates.is_empty() {
				break;
			}
			if unpaid(date) && (date >= today || keeps_past) {
				dates.push(date);
				if date > through {
					break;
				}
			}
		}
		if !dates.is_empty() || !repeats || years >= 64 {
			return Ok(dates);
		}
		years *= 2;
	}
}

/// BL-6 rule 2.1: whether no linked row covers a date of this schedule.
fn unpaid_test(
	budget: &BudgetData,
	linked: &LinkedRows,
	schedule: &Schedule,
) -> impl Fn(CivilDate) -> bool + use<> {
	let date_op_is = facts(schedule, budget).is_none_or(|facts| facts.date_op_is);
	let posts = schedule.posts_transaction;
	let latest = linked
		.of(&schedule.id)
		.iter()
		.filter(|row| live(budget, row))
		.map(|row| row.date)
		.max();
	move |date| latest.is_none_or(|latest| latest < paid_window_start(date_op_is, posts, date))
}

/// BL-8 rule 5: the dates a paused schedule would have had, from the later
/// of `today` and its stored next date through `through`.
pub fn paused_dates(
	budget: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	through: CivilDate,
	today: CivilDate,
) -> Vec<CivilDate> {
	let Some(schedule) = budget.schedules.get(id) else {
		return Vec::new();
	};
	let Some(next) = schedule.next_date else {
		return Vec::new();
	};
	let start = next.max(today);
	if start > through {
		return Vec::new();
	}
	let mut dates: Vec<CivilDate> = bill_dates(budget, id, start, through)
		.unwrap_or_default()
		.into_iter()
		.filter(|date| (start..=through).contains(date))
		.collect();
	if next >= today && !dates.contains(&next) {
		dates.insert(0, next);
	}
	let unpaid = unpaid_test(budget, linked, schedule);
	dates.retain(|date| unpaid(*date));
	dates
}

/// BL-6 rule 6: every linked row's payment or receipt dated in `month`, each
/// split and each transfer pair once, whether its bill is active, paused,
/// ended or deleted.
pub fn month_payments(
	budget: &BudgetData,
	linked: &LinkedRows,
	month: YearMonth,
) -> Vec<MonthPayment> {
	payments(budget, linked.all(), |date| date.year_month() == month)
}

/// BL-7 rule 16: whether the schedule's payments and receipts, over every
/// month, are receipts only.
pub fn only_received(budget: &BudgetData, linked: &LinkedRows, id: &ScheduleId) -> bool {
	let found = payments(budget, linked.of(id), |_| true);
	!found.is_empty() && found.iter().all(|payment| !payment.out)
}

fn payments(
	budget: &BudgetData,
	rows: &[&Transaction],
	dated: impl Fn(CivilDate) -> bool,
) -> Vec<MonthPayment> {
	let mut pairs = HashSet::new();
	let mut out = Vec::new();
	for &row in rows
		.iter()
		.filter(|row| live(budget, row) && !linked_parent(budget, row))
	{
		let Some(schedule) = &row.schedule else {
			continue;
		};
		let transfer = transfer_account(budget, row);
		if row.transfer.is_none() && transfer.is_none() {
			if !dated(row.date) || row.amount.minor() == 0 || !on_budget(budget, Some(&row.account))
			{
				continue;
			}
			out.push(MonthPayment {
				schedule: schedule.clone(),
				date: row.date,
				amount: Money::from_minor(row.amount.minor().saturating_abs()),
				out: row.amount.minor() < 0,
				payee: row.payee.clone(),
			});
			continue;
		}
		let partner = row
			.transfer
			.as_ref()
			.and_then(|id| budget.transactions.get(id))
			.filter(|partner| live(budget, partner));
		let outflow = match partner {
			Some(partner) if row.amount.minor() > 0 => partner,
			_ => row,
		};
		if outflow.id != row.id && linked_parent(budget, outflow) {
			continue;
		}
		if !pairs.insert(outflow.id.clone()) || !dated(outflow.date) {
			continue;
		}
		let (payer, receiver) = if outflow.amount.minor() <= 0 {
			(
				Some(outflow.account.clone()),
				transfer_account(budget, outflow),
			)
		} else {
			(
				transfer_account(budget, outflow),
				Some(outflow.account.clone()),
			)
		};
		if !on_budget(budget, payer.as_ref()) && !on_budget(budget, receiver.as_ref()) {
			continue;
		}
		out.push(MonthPayment {
			schedule: outflow.schedule.clone().unwrap_or_else(|| schedule.clone()),
			date: outflow.date,
			amount: Money::from_minor(outflow.amount.minor().saturating_abs()),
			out: on_budget(budget, payer.as_ref()),
			payee: outflow.payee.clone(),
		});
	}
	out
}
