use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{AddedInterest, CivilDate, CoreError, Money, TransactionId};

/// One row of a loan's account, split parents left out.
#[derive(Clone, Debug, PartialEq)]
pub(crate) struct LoanRow {
	pub(crate) id: Option<TransactionId>,
	pub(crate) date: CivilDate,
	pub(crate) amount: Money,
	/// Interest added to the balance.
	pub(crate) added: bool,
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
	opened: Option<CivilDate>,
}

fn add(a: i64, b: i64) -> Result<i64, CoreError> {
	a.checked_add(b).ok_or(CoreError::Overflow)
}

impl Balances {
	pub(crate) fn new<'a>(
		rows: impl Iterator<Item = &'a LoanRow>,
		added: AddedInterest,
		capitalizes: &BTreeSet<CivilDate>,
	) -> Result<Balances, CoreError> {
		let mut entries: BTreeMap<CivilDate, (i64, i64, i64)> = capitalizes
			.iter()
			.map(|date| (*date, Default::default()))
			.collect();
		for row in rows {
			let (interest, charged, lowered) = entries.entry(row.date).or_default();
			let size = row.amount.checked_neg()?.minor();
			let side = match (row.added, size > 0) {
				(true, true) => interest,
				(false, true) => charged,
				(_, false) => lowered,
			};
			*side = add(*side, size)?;
		}
		let mut now = Standing::default();
		let mut balances = Balances::default();
		for (date, (interest, charged, lowered)) in entries {
			if capitalizes.contains(&date) {
				now.uncharged = 0;
			}
			now.owed = add(add(add(now.owed, interest)?, charged)?, lowered)?;
			now.uncovered = add(add(now.uncovered, interest)?, lowered)?.max(0);
			if added == AddedInterest::Simple {
				now.uncharged = add(add(now.uncharged, interest)?, lowered)?.max(0);
			}
			if now.owed > 0 && balances.opened.is_none() {
				balances.opened = Some(date);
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
