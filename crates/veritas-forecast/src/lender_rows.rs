//! FC-1, LR: payments to a loan's lender recorded as spending, for a loan forecast
//! from its payment in Loan Details. Nothing is linked, and only the monthly
//! series and the Not forecast note leave them out.

use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	AccountId, BudgetData, CivilDate, CoreError, Money, SplitRole, Transaction, TransactionId,
	YearMonth,
};

use crate::earlier::{
	Candidate, Envelopes, Lines, Looks, candidates, days, lenders, lines_of, near,
};
use crate::projection::Forecaster;
use crate::schedules::due_in;

/// A loan the rows to its lender may be for.
pub(crate) struct Lent<'a> {
	loan: &'a AccountId,
	looks: Looks<'a>,
	/// `None` for a loan that takes no rows and only competes for them.
	dues: Option<Dues>,
}

/// The day a loan's payment is due, and the months a recorded one is for.
pub(crate) struct Dues {
	day: u8,
	paid: BTreeSet<YearMonth>,
}

/// A payment recorded into a loan.
pub(crate) struct Recorded<'a> {
	/// Its row, or its split's.
	pub row: &'a TransactionId,
	pub date: CivilDate,
	pub from: &'a AccountId,
	pub total: Money,
}

impl<'a> Lent<'a> {
	/// A loan forecast from `payment` on `day`, where `regular` are the months
	/// its regular payments are for.
	pub fn new(
		budget: &'a BudgetData,
		loan: &'a AccountId,
		(payment, day): (Money, u8),
		recorded: &[Recorded<'a>],
		regular: impl Iterator<Item = YearMonth>,
	) -> Result<Self, CoreError> {
		let looks = looks(budget, loan, payment, near, recorded)?;
		let mut paid: BTreeSet<YearMonth> = regular.collect();
		for one in recorded {
			if (looks.near.0..=looks.near.1).contains(&one.total.minor()) {
				paid.insert(nearest_due(one.date, day)?);
			}
		}
		Ok(Lent {
			loan,
			looks,
			dues: Some(Dues { day, paid }),
		})
	}

	/// Any other loan, whose latest recorded payment came to `payment`.
	pub fn rival(
		budget: &'a BudgetData,
		loan: &'a AccountId,
		payment: Money,
		recorded: &[Recorded<'a>],
	) -> Result<Self, CoreError> {
		Ok(Lent {
			loan,
			looks: looks(budget, loan, payment, |_| Ok((0, i64::MAX)), recorded)?,
			dues: None,
		})
	}
}

fn looks<'a>(
	budget: &'a BudgetData,
	loan: &AccountId,
	payment: Money,
	near: impl Fn((i64, i64)) -> Result<(i64, i64), CoreError>,
	recorded: &[Recorded<'a>],
) -> Result<Looks<'a>, CoreError> {
	let usual = (payment.minor(), payment.minor());
	let of_row = |one: &Recorded<'a>| {
		let payee = budget.transactions.get(one.row)?.payee.as_ref()?;
		let payee = budget.payees.get(budget.resolve_payee(payee)?)?;
		payee.transfer_account.is_none().then_some(&payee.id)
	};
	let payees = lenders(budget, &BTreeSet::from([loan]));
	let payees = payees.into_iter().chain(recorded.iter().filter_map(of_row));
	let in_any = || Envelopes {
		any: true,
		..Envelopes::default()
	};
	Ok(Looks {
		accounts: recorded.iter().map(|one| one.from.clone()).collect(),
		payees: payees.map(|id| (id, in_any())).collect(),
		usual,
		near: near(usual)?,
		is_out: true,
	})
}

/// The month of the due date nearest `date`, the earlier of two as near.
fn nearest_due(date: CivilDate, day: u8) -> Result<YearMonth, CoreError> {
	let month = date.year_month();
	let around = [month.offset(-1)?, month, month.offset(1)?];
	let nearest = around
		.into_iter()
		.min_by_key(|month| days(due_in(*month, day), date));
	Ok(nearest.unwrap_or(month))
}

impl Forecaster<'_> {
	/// The rows `booked` loans take, a split's lines one by one. `rivals` is only
	/// asked when there are rows to take.
	pub(crate) fn lender_rows<'a>(
		&'a self,
		booked: Vec<Lent<'a>>,
		rivals: impl FnOnce(&BTreeSet<&AccountId>) -> Result<Vec<Lent<'a>>, CoreError>,
		today: CivilDate,
	) -> Result<Vec<TransactionId>, CoreError> {
		if booked.is_empty() {
			return Ok(Vec::new());
		}
		let (ours, lines) = self.could_be_for(&booked, today);
		if ours.iter().all(Vec::is_empty) {
			return Ok(Vec::new());
		}
		let rivals = rivals(&booked.iter().map(|one| one.loan).collect())?;
		let (theirs, _) = self.could_be_for(&rivals, today);
		// The nearest amount wins, then a loan that takes no rows, then the lower id.
		let mut best: BTreeMap<&TransactionId, (i64, bool, &AccountId)> = BTreeMap::new();
		let all = rivals.iter().zip(&theirs).chain(booked.iter().zip(&ours));
		for (of, rows) in all {
			for one in rows {
				let bid = (one.apart, of.dues.is_some(), of.loan);
				let best = best.entry(&one.row.id).or_insert(bid);
				*best = bid.min(*best);
			}
		}
		let mut found = Vec::new();
		for (of, rows) in booked.iter().zip(&ours) {
			let Some(dues) = &of.dues else { continue };
			let mut taken: BTreeMap<YearMonth, _> = BTreeMap::new();
			for one in rows {
				let row = one.row;
				let month = nearest_due(row.date, dues.day)?;
				let due = due_in(month, dues.day);
				let is_its = best.get(&row.id).is_some_and(|(.., loan)| *loan == of.loan);
				if !is_its || due > today || dues.paid.contains(&month) {
					continue;
				}
				let bid = (one.apart, days(row.date, due), row.date, &row.id);
				let best = taken.entry(month).or_insert(bid);
				*best = bid.min(*best);
			}
			for (.., row) in taken.into_values() {
				match lines.get(row) {
					Some(lines) => found.extend(lines.iter().map(|line| line.id.clone())),
					None => found.push(row.clone()),
				}
			}
		}
		Ok(found)
	}

	/// The rows each loan's lender was paid, whatever their dates are due for.
	fn could_be_for<'a>(
		&'a self,
		loans: &[Lent<'a>],
		today: CivilDate,
	) -> (Vec<Vec<Candidate<'a>>>, Lines<'a>) {
		let looks: Vec<&Looks> = loans.iter().map(|one| &one.looks).collect();
		let mut found = candidates(self.budget, &looks, &self.bill_rows);
		let lines = lines_of(self.budget, found.iter().flatten().map(|one| one.row));
		for (looks, rows) in looks.iter().zip(&mut found) {
			rows.retain(|one| {
				let row = one.row;
				row.date <= today
					&& looks.takes(self.budget, row, &lines, &self.bill_rows)
					&& self.is_only_spending(row, &lines)
			});
		}
		(found, lines)
	}

	/// Whether no bill took a row and none of it went into a loan.
	fn is_only_spending(&self, row: &Transaction, lines: &Lines) -> bool {
		let lines = lines.get(&row.id).map_or(&[][..], Vec::as_slice);
		let is_known = |line: &&Transaction| line.transfer.is_some() || self.earlier.of(&line.id);
		let mut parts = self.budget.loan_payment_parts.values();
		!self.earlier.of(&row.id)
			&& !lines.iter().any(is_known)
			&& (row.split == SplitRole::None
				|| !parts.any(|part| !part.tombstone && part.payment == row.id))
	}
}
