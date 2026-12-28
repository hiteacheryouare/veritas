use std::collections::BTreeSet;

use crate::{BudgetData, TransactionId};

impl BudgetData {
	/// The interest rows and lines whose amount is still our own figure, with
	/// nothing from the bank to confirm it (INT-3.3).
	pub fn estimated_interest(&self) -> BTreeSet<&TransactionId> {
		let live = |id: &TransactionId| self.transactions.get(id).filter(|row| !row.tombstone);
		let rows = self.interest_periods.values().filter_map(|period| {
			let row = self.interest_row(period)?;
			(!row.cleared && period.computed == Some(row.amount)).then_some(&row.id)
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
