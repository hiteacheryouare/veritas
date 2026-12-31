use std::collections::BTreeSet;

use veritas_domain::{
	BudgetData, CategoryId, CivilDate, Money, PayeeId, SmallestUnit, Transaction,
};

/// The note Actual's reconcile flow writes on the adjustment it creates.
const RECONCILIATION_NOTE: &str = "Reconciliation balance adjustment";
const DAYS_BEFORE: u64 = 3;
const DAYS_AFTER: u64 = 7;
const CLOSE_UNITS: i64 = 50;

/// How sure a row is to be a period's interest (INT-7.1, INT-7.2).
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Likeness {
	/// Only its amount is close.
	Possible,
	Sure,
}

/// What a row says about itself, from the register or a bank's file.
#[derive(Clone, Copy, Debug)]
pub struct Line<'a> {
	pub date: CivilDate,
	pub amount: Money,
	pub payee: Option<&'a PayeeId>,
	/// Its payee, memo and notes.
	pub texts: [Option<&'a str>; 3],
	pub category: Option<&'a CategoryId>,
	/// The bank's file calls it interest.
	pub typed: bool,
}

/// Whether a row dated `on` can be the interest of a period ending on `end`.
pub fn in_window(on: CivilDate, end: CivilDate) -> bool {
	let (on, end) = (on.naive(), end.naive());
	let first = end.checked_sub_days(chrono::Days::new(DAYS_BEFORE));
	let last = end.checked_add_days(chrono::Days::new(DAYS_AFTER));
	first.is_none_or(|first| on >= first) && last.is_none_or(|last| on <= last)
}

impl Line<'_> {
	/// `ours` is what the period comes to, signed as its row is. `payees` are
	/// those of the account's interest so far.
	pub fn likeness(
		&self,
		end: CivilDate,
		ours: Money,
		payees: &BTreeSet<&PayeeId>,
		category: Option<&CategoryId>,
		unit: SmallestUnit,
	) -> Option<Likeness> {
		let (own, ours) = (i128::from(self.amount.minor()), i128::from(ours.minor()));
		if own.signum() * ours.signum() != 1 || !in_window(self.date, end) {
			return None;
		}
		let named = self
			.texts
			.iter()
			.flatten()
			.any(|text| text.to_lowercase().contains("interest"));
		let known = self.payee.is_some_and(|payee| payees.contains(payee));
		let filed = category.is_some() && self.category == category;
		if self.typed || named || known || filed {
			return Some(Likeness::Sure);
		}
		let apart = (own - ours).abs();
		let close = i128::from(unit.times(CLOSE_UNITS).minor());
		(apart <= close || apart * 10 <= ours.abs()).then_some(Likeness::Possible)
	}
}

/// A reconcile's own adjustment (CLS-5).
pub fn is_adjustment(budget: &BudgetData, row: &Transaction) -> bool {
	budget
		.transaction_meta
		.get(&row.id)
		.is_some_and(|meta| meta.adjustment)
		|| (row.cleared
			&& row.payee.is_none()
			&& row.category.is_none()
			&& row.notes.as_deref() == Some(RECONCILIATION_NOTE))
}
