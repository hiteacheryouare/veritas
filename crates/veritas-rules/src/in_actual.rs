//! What Actual does differently with a budget's bills (docs/finance/loans.md
//! LN-6, XL16 to XL18), counted for the export review.

use veritas_domain::{BudgetData, CivilDate, ScheduleId};

use crate::ledger::{Ledger, usual_terms};
use crate::linked::LinkedRows;
use crate::posting::rest_dates;
use crate::split::Loans;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct InActual {
	/// Bills that pay a loan. Actual posts one whole transfer.
	pub loan_bills: usize,
	/// Dates still owed a rest, which Actual reads as paid.
	pub part_paid: usize,
	/// Dates to come with an amount of their own. Actual posts the usual one.
	pub own_amounts: usize,
}

pub fn read_differently(budget: &BudgetData, linked: &LinkedRows, today: CivilDate) -> InActual {
	let mut found = InActual::default();
	let loans = Loans::new(budget, linked, today);
	for schedule in budget.schedules.values().filter(|row| !row.tombstone) {
		found.part_paid += rest_dates(budget, linked, &schedule.id).len();
		if schedule.completed {
			continue;
		}
		if loans.paid_by(&schedule.id) {
			found.loan_bills += 1;
		}
		found.own_amounts += own_amounts(budget, linked, &schedule.id);
	}
	found
}

fn own_amounts(budget: &BudgetData, linked: &LinkedRows, id: &ScheduleId) -> usize {
	let next = budget.schedules.get(id).and_then(|row| row.next_date);
	let usual = usual_terms(budget, id).map(|terms| terms.amount);
	let rests = rest_dates(budget, linked, id);
	let ledger = Ledger::new(budget, linked, id);
	budget
		.bill_occurrences
		.values()
		.filter(|own| own.bill == *id && next.is_none_or(|next| own.date >= next))
		.filter(|own| !rests.contains(&own.date) && ledger.unpaid(own.date))
		.filter(|own| usual.is_none_or(|usual| usual.minor() != own.amount.minor().abs()))
		.count()
}
