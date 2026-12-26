//! What the Bills page counts (docs/finance/bills.md BL-6): which way a
//! bill's money goes, which of its dates are still unpaid, and what its
//! linked rows paid in a month.

use std::collections::HashSet;

use chrono::Days;
use serde_json::Value;
use veritas_domain::{
	AccountId, BudgetData, CivilDate, CoreError, Money, PayeeId, Schedule, ScheduleId, SplitRole,
	Transaction, YearMonth,
};

use crate::bill::{amount_kind, read_bill, schedule_slots};
use crate::js;
use crate::linked::LinkedRows;
use crate::posting::{bill_dates, facts};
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

/// BL-6 rule 3, decided from the bill's rule. A schedule Veritas can't read is Out.
pub fn direction(budget: &BudgetData, id: &ScheduleId) -> Direction {
	let Some(schedule) = budget.schedules.get(id) else {
		return Direction::Out;
	};
	let Some(facts) = facts(schedule, budget) else {
		return Direction::Out;
	};
	let amount = if has_amount(schedule, budget) {
		facts.amount.ok()
	} else {
		None
	};
	let gives = amount.is_none_or(|amount| amount <= 0);
	let other = facts
		.payee
		.as_ref()
		.and_then(|payee| budget.payees.get(payee))
		.and_then(|payee| payee.transfer_account.clone());
	let Some(other) = other else {
		return if !on_budget(budget, facts.account.as_ref()) {
			Direction::Move
		} else if gives {
			Direction::Out
		} else {
			Direction::In
		};
	};
	let (payer, receiver) = if gives {
		(facts.account.clone(), Some(other))
	} else {
		(Some(other), facts.account.clone())
	};
	if on_budget(budget, payer.as_ref()) {
		Direction::Out
	} else if on_budget(budget, receiver.as_ref()) && income_category(budget, schedule) {
		Direction::In
	} else {
		Direction::Move
	}
}

fn income_category(budget: &BudgetData, schedule: &Schedule) -> bool {
	read_bill(schedule, budget.rules.get(&schedule.rule), budget)
		.ok()
		.and_then(|view| view.bill.category)
		.and_then(|category| budget.categories.get(&category))
		.is_some_and(|category| category.is_income)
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

/// BL-6's auto-posting: Actual's service posts only for a live account that
/// isn't closed (`lc/server/schedules/app.ts:687-695`).
pub fn auto_posting(budget: &BudgetData, id: &ScheduleId) -> bool {
	let Some(schedule) = budget.schedules.get(id) else {
		return false;
	};
	schedule.posts_transaction
		&& facts(schedule, budget)
			.and_then(|facts| facts.account)
			.and_then(|account| budget.accounts.get(&account).cloned())
			.is_some_and(|account| !account.tombstone && !account.closed)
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
	let date_op_is = facts.as_ref().is_none_or(|facts| facts.date_op_is);
	let latest = linked
		.of(id)
		.iter()
		.filter(|t| live(budget, t))
		.map(|t| t.date)
		.max();
	let unpaid = |date: CivilDate| {
		latest.is_none_or(|latest| {
			latest < paid_window_start(date_op_is, schedule.posts_transaction, date)
		})
	};
	let keeps_past = unpaid(next) || auto_posting(budget, id);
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

/// BL-6 rule 6: every linked row's payment or receipt dated in `month`, each
/// split and each transfer pair once, whether its bill is active, paused,
/// ended or deleted.
pub fn month_payments(
	budget: &BudgetData,
	linked: &LinkedRows,
	month: YearMonth,
) -> Vec<MonthPayment> {
	let linked_parent = |row: &Transaction| match &row.split {
		SplitRole::Child { parent } => budget
			.transactions
			.get(parent)
			.is_some_and(|parent| parent.schedule.is_some()),
		_ => false,
	};
	let mut pairs = HashSet::new();
	let mut out = Vec::new();
	for &row in linked
		.all()
		.iter()
		.filter(|row| live(budget, row) && !linked_parent(row))
	{
		let Some(schedule) = &row.schedule else {
			continue;
		};
		let transfer = transfer_account(budget, row);
		if row.transfer.is_none() && transfer.is_none() {
			if row.date.year_month() != month
				|| row.amount.minor() == 0
				|| !on_budget(budget, Some(&row.account))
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
		if outflow.id != row.id && linked_parent(outflow) {
			continue;
		}
		if !pairs.insert(outflow.id.clone()) || outflow.date.year_month() != month {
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
