use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{AddedInterest, CivilDate, CoreError, Money, TransactionId, day_before};

/// One row of a loan's account, split parents left out.
#[derive(Clone, Debug, PartialEq)]
pub(crate) struct LoanRow {
	pub(crate) id: Option<TransactionId>,
	pub(crate) date: CivilDate,
	pub(crate) amount: Money,
	/// Interest added to the balance.
	pub(crate) added: bool,
	/// The loan's side of a payment.
	pub(crate) paid: bool,
}

/// What a loan stands at from one day until the next entry.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
struct Standing {
	/// Below 0 when it is overpaid.
	owed: i64,
	/// Added interest that isn't charged interest itself.
	uncharged: i64,
	/// Added interest nothing has covered since (INT-1).
	uncovered: i64,
}

/// A loan's balance at the end of every day (INT-4.2, INT-4.6).
#[derive(Clone, Debug, Default)]
pub(crate) struct Balances {
	days: BTreeMap<CivilDate, Standing>,
	/// The first day in `days` it is owed on.
	opened: Option<CivilDate>,
}

fn add(a: i64, b: i64) -> Result<i64, CoreError> {
	a.checked_add(b).ok_or(CoreError::Overflow)
}

/// The first day a loan was owed on, whatever interest is dated before it.
pub(crate) fn first_owed<'a>(rows: impl Iterator<Item = &'a LoanRow>) -> Option<CivilDate> {
	let mut days: BTreeMap<CivilDate, i64> = BTreeMap::new();
	for row in rows.filter(|row| !row.added) {
		let day = days.entry(row.date).or_default();
		*day = day.saturating_add(row.amount.minor());
	}
	let mut balance = 0i64;
	days.into_iter()
		.find(|(_, amount)| {
			balance = balance.saturating_add(*amount);
			balance < 0
		})
		.map(|(date, _)| date)
}

impl Balances {
	/// What it owed on the first day in its register, before that day's
	/// payments, it owed before then too.
	pub(crate) fn new<'a>(
		rows: impl Iterator<Item = &'a LoanRow> + Clone,
		added: AddedInterest,
		capitalizes: &BTreeSet<CivilDate>,
	) -> Result<Balances, CoreError> {
		let mut entries: BTreeMap<CivilDate, (i64, i64, i64)> = capitalizes
			.iter()
			.map(|date| (*date, Default::default()))
			.collect();
		let opened = first_owed(rows.clone());
		let earliest = rows.clone().map(|row| row.date).min();
		let earliest = earliest.map(|first| day_before(first).unwrap_or(first));
		for row in rows {
			let from_the_start = !row.added && !row.paid && Some(row.date) <= opened;
			let date = earliest.filter(|_| from_the_start).unwrap_or(row.date);
			let (interest, charged, lowered) = entries.entry(date).or_default();
			let size = row.amount.checked_neg()?.minor();
			let side = match (row.added, size > 0) {
				(true, true) => interest,
				(false, true) => charged,
				(_, false) => lowered,
			};
			*side = add(*side, size)?;
		}
		let mut now = Standing::default();
		let mut balances = Balances {
			opened: opened.and(earliest),
			..Balances::default()
		};
		for (date, (interest, charged, lowered)) in entries {
			if capitalizes.contains(&date) {
				now.uncharged = 0;
			}
			now.owed = add(add(add(now.owed, interest)?, charged)?, lowered)?;
			now.uncovered = add(add(now.uncovered, interest)?, lowered)?.max(0);
			if added == AddedInterest::Simple {
				now.uncharged = add(add(now.uncharged, interest)?, lowered)?.max(0);
			}
			balances.days.insert(date, now);
		}
		Ok(balances)
	}

	/// A day before the loan was added stands as the day it was.
	fn at(&self, day: CivilDate) -> Standing {
		let day = self.opened.map_or(day, |opened| opened.max(day));
		self.days
			.range(..=day)
			.next_back()
			.map_or_else(Standing::default, |(_, standing)| *standing)
	}

	pub(crate) fn owed(&self, day: CivilDate) -> Money {
		Money::from_minor(self.at(day).owed.max(0))
	}

	/// What interest is charged on (INT-4.2's `base`).
	pub(crate) fn base(&self, day: CivilDate) -> Money {
		let at = self.at(day);
		Money::from_minor(at.owed.saturating_sub(at.uncharged).max(0))
	}

	pub(crate) fn uncovered(&self, day: CivilDate) -> Money {
		Money::from_minor(self.at(day).uncovered)
	}

	/// The first day after `day` the balance changes.
	pub(crate) fn next_change(&self, day: CivilDate) -> Option<CivilDate> {
		use std::ops::Bound::{Excluded, Unbounded};
		let day = self.opened.map_or(day, |opened| opened.max(day));
		self.days
			.range((Excluded(day), Unbounded))
			.next()
			.map(|(date, _)| *date)
	}
}
