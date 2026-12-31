use std::collections::BTreeSet;

use crate::{BudgetData, Transaction, TransactionId};

impl BudgetData {
	/// Whether a row is interest we added, still at our own figure (INT-3.3).
	pub fn is_estimated_interest(&self, row: &Transaction) -> bool {
		let period = || {
			let mut periods = self.periods_of(&row.account);
			periods.find(|period| period.transaction.as_ref() == Some(&row.id))
		};
		let computed = match self.unpaid_figure_of(&row.id) {
			Some(figure) => self.unpaid_row(figure).and(figure.computed),
			None => period().and_then(|period| self.interest_row(period).and(period.computed)),
		};
		!row.cleared && computed == Some(row.amount)
	}

	/// The interest rows and lines whose amount is still our own figure, with
	/// nothing from the bank to confirm it (INT-3.3).
	pub fn estimated_interest(&self) -> BTreeSet<&TransactionId> {
		let live = |id: &TransactionId| self.transactions.get(id).filter(|row| !row.tombstone);
		let added = self.added_interest_rows();
		let rows = added.filter_map(|entry| entry.is_ours().then_some(&entry.row.id));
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
