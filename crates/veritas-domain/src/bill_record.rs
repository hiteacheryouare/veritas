//! What a payment did to one date of a bill or paycheck
//! (docs/finance/loans.md LN-5).

use crate::{BudgetData, CivilDate, Money, ScheduleId, SplitRole, Transaction, TransactionId};

/// One date's own figures, signed the way the bill's amount is.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BillOccurrence {
	pub bill: ScheduleId,
	pub date: CivilDate,
	/// What Actual would post for the date, or the figure the person gave it.
	pub amount: Money,
	/// The least that pays the date in full. Never past `amount`.
	pub paid_from: Money,
}

impl BillOccurrence {
	pub fn problem(&self) -> Option<&'static str> {
		let (amount, from) = (self.amount.minor(), self.paid_from.minor());
		if amount == 0 {
			Some("its amount is 0")
		} else if from != 0 && from.signum() != amount.signum() {
			Some("its two amounts go different ways")
		} else if from.unsigned_abs() > amount.unsigned_abs() {
			Some("the least that pays it is more than its amount")
		} else {
			None
		}
	}
}

/// Which date of which bill a transaction pays. How much it pays is read from
/// the transaction, so an edited amount needs no change here.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BillPayment {
	pub transaction: TransactionId,
	pub bill: ScheduleId,
	pub date: CivilDate,
	/// The last date it paid when it was made, for one that paid several. A
	/// corrected transaction date takes none of them back.
	pub through: Option<CivilDate>,
	/// It pays a loan and was left whole, though it may hold interest or escrow
	/// (LN-5.10). It says nothing about what the next payment is made of.
	pub undivided: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub struct BillOccurrenceRow {
	pub bill: ScheduleId,
	pub date: CivilDate,
	pub value: Option<BillOccurrence>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct BillPaymentRow {
	pub transaction: TransactionId,
	pub value: Option<BillPayment>,
}

impl From<BillOccurrence> for BillOccurrenceRow {
	fn from(value: BillOccurrence) -> Self {
		BillOccurrenceRow {
			bill: value.bill.clone(),
			date: value.date,
			value: Some(value),
		}
	}
}

impl From<BillPayment> for BillPaymentRow {
	fn from(value: BillPayment) -> Self {
		BillPaymentRow {
			transaction: value.transaction.clone(),
			value: Some(value),
		}
	}
}

impl BudgetData {
	/// Adds the live rows that are recorded as paying a bill but don't carry a
	/// schedule's id to the live rows that do, keeping id order.
	pub fn add_recorded<'a>(&'a self, linked: &mut Vec<&'a Transaction>) {
		let carrying = linked.len();
		linked.extend(
			self.bill_payments
				.keys()
				.filter_map(|id| self.transactions.get(id))
				.filter(|row| !row.tombstone && row.schedule.is_none()),
		);
		if linked.len() > carrying {
			linked.sort_by(|a, b| a.id.cmp(&b.id));
		}
	}

	/// The transaction a payment record names, while it is live.
	pub fn paying_row(&self, payment: &BillPayment) -> Option<&Transaction> {
		let row = self.transactions.get(&payment.transaction)?;
		let parent_lives = match &row.split {
			SplitRole::Child { parent } => self
				.transactions
				.get(parent)
				.is_some_and(|parent| !parent.tombstone),
			_ => true,
		};
		(!row.tombstone && parent_lives).then_some(row)
	}
}
