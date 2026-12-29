use super::PeriodStatus;
use crate::{
	AccountId, BudgetData, CivilDate, Money, SplitRole, Transaction, TransactionId, UnpaidFigureId,
};

/// All the interest a person says was unpaid on a loan just after a day
/// (INT-11.1). It lasts while its entry comes and goes, and at an amount of 0.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct UnpaidFigure {
	pub id: UnpaidFigureId,
	pub account: AccountId,
	/// The loan had no payment when it was typed, so it is about the start of
	/// `day`.
	pub never_paid: bool,
	pub day: CivilDate,
	pub figure: Money,
	/// Booked without a transaction is worked out at 0.
	pub status: PeriodStatus,
	/// What we worked out for its entry, signed as the row is. `None` once the
	/// amount is the person's own.
	pub computed: Option<Money>,
	pub transaction: Option<TransactionId>,
}

impl UnpaidFigure {
	pub fn problem(&self) -> Option<&'static str> {
		if self.figure.is_negative() {
			Some("its unpaid interest is below 0")
		} else if self.transaction.is_some() && self.status != PeriodStatus::Booked {
			Some("only booked interest has a transaction")
		} else if self.computed.is_some_and(|amount| amount > Money::ZERO) {
			Some("what we worked out for it is above 0")
		} else {
			None
		}
	}
}

/// Interest we added, whichever record booked it.
#[derive(Clone, Copy, Debug)]
pub struct AddedRow<'a> {
	pub row: &'a Transaction,
	/// Our own figure. `None` once it is the person's.
	pub computed: Option<Money>,
}

impl AddedRow<'_> {
	/// Nobody cleared it or changed its amount.
	pub(super) fn is_ours(&self) -> bool {
		!self.row.cleared && self.computed == Some(self.row.amount)
	}
}

impl BudgetData {
	/// What a person typed as unpaid on a loan, oldest day first.
	pub fn unpaid_of(&self, account: &AccountId) -> Vec<&UnpaidFigure> {
		let all = self.unpaid_figures.values();
		let mut figures: Vec<_> = all.filter(|figure| &figure.account == account).collect();
		figures.sort_by_key(|figure| (figure.day, !figure.never_paid));
		figures
	}

	/// The entry of an unpaid figure, while it is live and in the account.
	pub fn unpaid_row(&self, figure: &UnpaidFigure) -> Option<&Transaction> {
		self.transactions
			.get(figure.transaction.as_ref()?)
			.filter(|row| !row.tombstone && row.account == figure.account)
	}

	/// An unpaid figure's entry while it is still our estimate.
	pub fn unpaid_estimate(&self, figure: &UnpaidFigure) -> Option<&Transaction> {
		self.unpaid_row(figure).filter(|row| {
			!row.cleared
				&& !row.reconciled
				&& row.split == SplitRole::None
				&& figure.computed == Some(row.amount)
		})
	}

	/// The unpaid figure a row is the entry of.
	pub fn unpaid_figure_of(&self, row: &TransactionId) -> Option<&UnpaidFigure> {
		let mut all = self.unpaid_figures.values();
		all.find(|figure| figure.transaction.as_ref() == Some(row))
	}

	/// Every live row that holds interest we added.
	pub fn added_interest_rows(&self) -> impl Iterator<Item = AddedRow<'_>> {
		let periods = self.interest_periods.values().filter_map(|period| {
			let row = self.interest_row(period)?;
			Some(AddedRow {
				row,
				computed: period.computed,
			})
		});
		let unpaid = self.unpaid_figures.values().filter_map(|figure| {
			let row = self.unpaid_row(figure)?;
			Some(AddedRow {
				row,
				computed: figure.computed,
			})
		});
		periods.chain(unpaid)
	}

	/// Whether a row is the entry of a period or of an unpaid figure.
	pub fn is_added_interest(&self, row: &TransactionId) -> bool {
		self.interest_period_of(row).is_some() || self.unpaid_figure_of(row).is_some()
	}
}
