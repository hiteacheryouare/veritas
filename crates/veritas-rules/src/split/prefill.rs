use veritas_domain::{AccountId, CivilDate, CoreError, Money, ScheduleId, TransactionId};

use super::{LoanBook, less, month_end};
use crate::interest::{LaterInterest, LoanPayment, NoPrefill};
use crate::linked::LinkedRows;

/// The interest a payment to a tracked loan is due to carry (INT-4.2), before
/// anything it doesn't leave room for.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Prefill {
	pub due: Result<Money, NoPrefill>,
	/// How much interest would be new, which is more than nothing when a later
	/// payment only keeps the field blank.
	new: Option<Money>,
	later: Vec<LaterInterest>,
	/// Interest added to the balance that nothing has covered yet.
	added: Money,
	added_through: Option<CivilDate>,
}

/// Interest that was already counted when it was added (INT-4.1e).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CountedTwice {
	pub through: CivilDate,
	/// How much of the payment's interest.
	pub amount: Money,
	/// The most of it that is new, 0 when none is.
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
			Ok(due) => (Some(due), Vec::new()),
			Err(NoPrefill::LaterPayment(_)) => {
				let (new, later) = tracked.new_beside_later(&payment)?;
				(Some(new), later)
			}
			Err(_) => (None, Vec::new()),
		};
		later.sort_by_key(|paid| paid.on);
		let rows = tracked.rows.iter();
		Ok(Some(Prefill {
			due,
			new,
			later,
			added: tracked.uncovered(on)?,
			added_through: rows
				.filter(|row| row.added && row.date <= on)
				.map(|row| row.date)
				.max(),
		}))
	}

	/// The interest to fill in with `room` left by escrow and fees. `None`
	/// leaves it blank.
	pub fn interest(&self, room: Money) -> Option<Money> {
		let due = self.due.ok()?.min(room);
		(due > Money::ZERO).then_some(due)
	}

	pub fn counted_twice(&self, interest: Money) -> Option<CountedTwice> {
		let new = self.new?;
		let amount = less(interest, new).min(self.added);
		let through = self.added_through?;
		(amount > Money::ZERO).then_some(CountedTwice {
			through,
			amount,
			new,
			later: self.later.clone(),
		})
	}
}
