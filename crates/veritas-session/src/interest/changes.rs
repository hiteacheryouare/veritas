use std::collections::BTreeMap;

use veritas_domain::{
	AccountId, BudgetData, CivilDate, CoreError, Money, PeriodStatus, Row, Transaction,
	TransactionId,
};
use veritas_rules::{InterestBook, LinkedRows};

use super::redo::{Figure, Reworked, Stays, magnitude};
use super::spans::RemovedPayment;
use super::with_due;

/// What a change to a loan's setup does to the interest on it, as its confirm
/// lists it (INT-6.15). Each list is oldest first.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct InterestChanges {
	pub changed: Vec<Reworked>,
	pub added: Vec<Figure>,
	pub removed: Vec<Figure>,
	pub stays: Vec<Stays>,
	/// How much more interest there is than before.
	pub net: Money,
	/// Payments that leave the balance too low, from [`Removed`](super::Removed).
	pub payments: Vec<RemovedPayment>,
}

/// Interest a change adds, in one line.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Adds {
	pub first: CivilDate,
	pub last: CivilDate,
	/// As a magnitude.
	pub total: Money,
}

impl InterestChanges {
	pub fn adds(&self) -> Result<Option<Adds>, CoreError> {
		let (Some(first), Some(last)) = (self.added.first(), self.added.last()) else {
			return Ok(None);
		};
		let total = self
			.added
			.iter()
			.try_fold(Money::ZERO, |total, one| total.checked_add(one.amount))?;
		Ok(Some(Adds {
			first: first.on,
			last: last.on,
			total,
		}))
	}

	/// Whether the person has to see it first. One that only adds interest
	/// needn't be.
	pub fn asks(&self) -> bool {
		!(self.changed.is_empty() && self.removed.is_empty() && self.stays.is_empty())
	}
}

/// `rows` with the interest they make due, and how the account's interest
/// differs once all of it is written.
pub fn with_changes(
	data: &BudgetData,
	account: &AccountId,
	rows: Vec<Row>,
	(stays, payments): (Vec<Stays>, Vec<RemovedPayment>),
	(today, now_ms): (CivilDate, f64),
) -> Result<(Vec<Row>, InterestChanges), CoreError> {
	let rows = with_due(data, account, rows, today, now_ms)?;
	let after = crate::writes::applied(data, &rows);
	// Interest too large to hold is only found by working it out.
	InterestBook::of_account(&LinkedRows::new(&after), today, account)?.entries(account)?;
	let mut now = booked(&after, account);
	let mut changes = InterestChanges {
		stays,
		payments,
		..InterestChanges::default()
	};
	let figure = |row: &Transaction| magnitude(row.date, row.amount);
	for (id, row) in booked(data, account) {
		let was = figure(row)?;
		let Some(kept) = now.remove(id) else {
			changes.net = changes.net.checked_sub(was.amount)?;
			changes.removed.push(was);
			continue;
		};
		let now = figure(kept)?;
		if now != was {
			let more = now.amount.checked_sub(was.amount)?;
			changes.net = changes.net.checked_add(more)?;
			changes.changed.push(Reworked { was, now });
		}
	}
	for row in now.into_values() {
		let new = figure(row)?;
		changes.net = changes.net.checked_add(new.amount)?;
		changes.added.push(new);
	}
	changes.changed.sort_by_key(|one| (one.was.on, one.now.on));
	changes.added.sort_by_key(|one| one.on);
	changes.removed.sort_by_key(|one| one.on);
	changes.stays.sort_by_key(|one| one.row.on);
	Ok((rows, changes))
}

fn booked<'a>(
	data: &'a BudgetData,
	account: &AccountId,
) -> BTreeMap<&'a TransactionId, &'a Transaction> {
	let periods = data.periods_of(account);
	let periods = periods.filter(|period| period.status == PeriodStatus::Booked);
	periods
		.filter_map(|period| data.interest_row(period))
		.map(|row| (&row.id, row))
		.collect()
}
