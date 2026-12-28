use std::collections::BTreeSet;

use crate::{BudgetData, InterestPeriod, Transaction, TransactionId};

fn is_ours(period: &InterestPeriod, row: &Transaction) -> bool {
	!row.cleared && period.computed == Some(row.amount)
}

impl BudgetData {
	/// Whether a row is interest we added, still at our own figure (INT-3.3).
	pub fn is_estimated_interest(&self, row: &Transaction) -> bool {
		self.periods_of(&row.account).any(|period| {
			period.transaction.as_ref() == Some(&row.id)
				&& self.interest_row(period).is_some()
				&& is_ours(period, row)
		})
	}

	/// The interest rows and lines whose amount is still our own figure, with
	/// nothing from the bank to confirm it (INT-3.3).
	pub fn estimated_interest(&self) -> BTreeSet<&TransactionId> {
		let live = |id: &TransactionId| self.transactions.get(id).filter(|row| !row.tombstone);
		let rows = self.interest_periods.values().filter_map(|period| {
			let row = self.interest_row(period)?;
			is_ours(period, row).then_some(&row.id)
		});
		let lines = self.loan_payment_parts.values().filter_map(|part| {
			let computed = part.computed.filter(|_| !part.tombstone)?;
			let line = live(&part.line)?;
			let payment = live(&part.payment)?;
			(!payment.cleared && line.amount.checked_neg().ok() == Some(computed))
				.then_some(&line.id)
		});
		rows.chain(lines).collect()
	}
}
