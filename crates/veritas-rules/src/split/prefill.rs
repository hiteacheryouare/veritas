use veritas_domain::{
	AccountId, CivilDate, CoreError, Money, ScheduleId, SmallestUnit, TransactionId,
};

use super::{LoanBook, less, month_end, more};
use crate::interest::{Adds, LaterInterest, LoanPayment, NoPrefill};
use crate::linked::LinkedRows;

/// The interest a payment to a tracked loan is due to carry (INT-4.2), before
/// anything it doesn't leave room for.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Prefill {
	pub due: Result<Money, NoPrefill>,
	/// How much interest would be new, which can be more than nothing when the
	/// field stays blank.
	new: Money,
	later: Vec<LaterInterest>,
	/// Interest added to the balance that nothing has covered yet.
	added: Money,
	/// The last day the rows dated by then hold.
	added_through: Option<CivilDate>,
	/// How many added rows still hold some of it, or how many payments share the
	/// days it is in when those are more. Each can be off by the smallest unit.
	added_rows: i64,
	/// What is owed on the payment's date without it.
	owed: Money,
	unit: SmallestUnit,
}

/// Interest that was already counted when it was added (INT-4.1e).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CountedTwice {
	pub through: CivilDate,
	/// How much of the payment's interest.
	pub amount: Money,
	/// What to fill in instead: what is new, or more where less would pay the
	/// loan past what is owed.
	pub new: Money,
	/// The later payments that have interest already, oldest first.
	pub later: Vec<LaterInterest>,
}

/// The payment a [`Prefill`] is for.
#[derive(Clone, Copy, Debug)]
pub struct PrefillFor<'a> {
	pub loan: &'a AccountId,
	pub on: CivilDate,
	/// The bill's dates it pays.
	pub bill: Option<(&'a ScheduleId, &'a [CivilDate])>,
	/// The payment as it was, when it is being edited.
	pub edits: Option<&'a TransactionId>,
}

impl Prefill {
	/// `None` when the loan's interest isn't being kept track of.
	pub fn new(
		linked: &LinkedRows,
		payment: PrefillFor,
		today: CivilDate,
	) -> Result<Option<Prefill>, CoreError> {
		let PrefillFor { loan, on, .. } = payment;
		let budget = linked.budget();
		if budget.tracked_interest(loan).is_none() {
			return Ok(None);
		}
		let days = (today, month_end(today));
		let book = LoanBook::new(budget, linked, loan, days, payment.edits)?;
		let Some(tracked) = &book.tracked else {
			return Ok(None);
		};
		let was = book.edited.as_ref();
		let (bill, dates) = match payment.bill {
			Some((bill, dates)) => (Some(bill), dates),
			None => was.map_or((None, &[][..]), |was| (was.bill.as_ref(), &was.dates)),
		};
		let payment = LoanPayment {
			row: None,
			on,
			order: f64::INFINITY,
			bill: bill.cloned(),
			dates: book.bill_dates(bill, dates, tracked.day)?,
			on_each: Vec::new(),
			interest: Money::ZERO,
			principal: Money::ZERO,
			total: Money::ZERO,
		};
		let due = tracked.due_with(&payment)?;
		let (new, mut later) = match due {
			Ok(due) => (due, Vec::new()),
			Err(NoPrefill::LaterPayment(_)) => tracked.new_beside_later(&payment)?,
			Err(NoPrefill::Added) => tracked.new_inside(&payment)?,
		};
		later.sort_by_key(|paid| paid.on);
		let added = tracked.uncovered(on)?;
		let rows = tracked.rows.iter();
		let rows = rows.filter(|row| row.adds.is_some() && row.date <= on);
		let mut rows: Vec<_> = rows.chain(tracked.kept_after(on)).collect();
		rows.sort_by_key(|row| std::cmp::Reverse(row.date));
		let booked = rows.iter().filter_map(|row| row.id.as_ref());
		let booked: Vec<&TransactionId> = booked.collect();
		let held = tracked.periods.iter().filter(|period| {
			let row = period.transaction.as_ref();
			row.is_some_and(|row| booked.contains(&row))
		});
		let typed = rows
			.iter()
			.filter(|row| matches!(row.adds, Some(Adds::Unpaid { .. })));
		let typed = typed.map(|row| row.date);
		let added_through = held.map(|period| period.days().through).chain(typed).max();
		let mut owed = book.owed(on);
		for row in tracked.kept_after(on) {
			owed = more(owed, row.amount.checked_abs()?);
		}
		let (mut added_rows, mut left) = (0, added);
		for row in &rows {
			if left > Money::ZERO {
				added_rows += 1;
				left = less(left, row.amount.checked_abs()?);
			}
		}
		Ok(Some(Prefill {
			due,
			new,
			later,
			added,
			added_through,
			added_rows: added_rows.max(tracked.paid_beside(on)?),
			owed,
			unit: tracked.unit,
		}))
	}

	/// The interest to fill in with `room` left by escrow and fees. `None`
	/// leaves it blank.
	pub fn interest(&self, room: Money) -> Option<Money> {
		let due = self.due.ok()?.min(room);
		(due > Money::ZERO).then_some(due)
	}

	/// A payment that leaves nothing owed counted nothing twice, and one of the
	/// smallest unit for each added row is rounding.
	pub fn counted_twice(&self, interest: Money, principal: Money) -> Option<CountedTwice> {
		let left = less(self.owed, principal);
		let amount = less(interest, self.new).min(self.added).min(left);
		let through = self.added_through?;
		(amount > self.unit.times(self.added_rows)).then_some(CountedTwice {
			through,
			amount,
			new: self.new.max(less(interest, left)),
			later: self.later.clone(),
		})
	}
}
