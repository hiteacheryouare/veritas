use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{AccountId, BudgetData, TransactionId, TransactionKind};
use veritas_reports::Classification;

/// Which loan each expense line is for, in a payment that pays several at once.
pub(crate) struct SharedSplits(BTreeMap<TransactionId, AccountId>);

impl SharedSplits {
	pub fn new(budget: &BudgetData, classification: &Classification) -> Self {
		let mut loans: BTreeMap<&TransactionId, BTreeSet<&AccountId>> = BTreeMap::new();
		for row in classification.rows() {
			if row.is_primary()
				&& row.amount.is_negative()
				&& row.kind() == TransactionKind::DebtPrincipal
				&& let (Some(parent), Some(loan)) = (&row.parent, &row.transfer_account)
			{
				loans.entry(parent).or_default().insert(loan);
			}
		}
		let mut named: BTreeMap<&TransactionId, &AccountId> = BTreeMap::new();
		let mut has_parts: BTreeSet<(&TransactionId, &AccountId)> = BTreeSet::new();
		for part in budget.loan_payment_parts.values() {
			if let Some(loan) = &part.loan
				&& budget.loan_part_line(part).is_some()
			{
				loans.entry(&part.payment).or_default().insert(loan);
				named.entry(&part.line).or_insert(loan);
				has_parts.insert((&part.payment, loan));
			}
		}
		loans.retain(|_, loans| loans.len() > 1);
		let mut lines = BTreeMap::new();
		for row in classification.rows() {
			let shared = row
				.parent
				.as_ref()
				.and_then(|parent| loans.get_key_value(parent));
			let Some((parent, loans)) = shared.filter(|_| row.kind() == TransactionKind::Expense)
			else {
				continue;
			};
			// A line no part names counts for one loan only, and for one with no
			// line of its own before the others.
			let owner = || {
				let loans = loans.iter().copied();
				loans.min_by_key(|loan| has_parts.contains(&(*parent, *loan)))
			};
			if let Some(loan) = named.get(&row.id).copied().or_else(owner) {
				lines.insert(row.id.clone(), loan.clone());
			}
		}
		SharedSplits(lines)
	}

	pub fn is_anothers(&self, line: &TransactionId, loan: &AccountId) -> bool {
		self.0.get(line).is_some_and(|of| of != loan)
	}
}
