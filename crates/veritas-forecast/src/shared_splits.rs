use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{AccountId, BudgetData, CivilDate, CoreError, TransactionId, TransactionKind};
use veritas_reports::{Classification, ClassifiedRow};
use veritas_rules::{LinkedRows, is_loan};

/// FC-2, A payment into a loan: the account a row pays into, if it takes money
/// out of the budget. Its envelope doesn't matter.
pub(crate) fn pays_into(row: &ClassifiedRow) -> Option<&AccountId> {
	let takes_out = row.on_budget && row.amount.is_negative();
	row.transfer_account.as_ref().filter(|_| takes_out)
}

/// The loans, and the cards kept off budget, there are on a day.
pub(crate) fn loans_on<'a>(
	budget: &'a BudgetData,
	linked: &LinkedRows,
	on: CivilDate,
) -> Result<BTreeSet<&'a AccountId>, CoreError> {
	let mut loans = BTreeSet::new();
	for account in budget.accounts.keys() {
		if is_loan(budget, linked, account, on)? {
			loans.insert(account);
		}
	}
	Ok(loans)
}

/// Whether a split's row can be one of its payment's other lines.
pub(crate) fn is_other_line(row: &ClassifiedRow) -> bool {
	row.parent.is_some() && row.transfer_account.is_none() && row.kind() == TransactionKind::Expense
}

/// Which loan each expense line is for, in a payment that pays several at once.
pub(crate) struct SharedSplits(BTreeMap<TransactionId, AccountId>);

impl SharedSplits {
	pub fn new(
		budget: &BudgetData,
		linked: &LinkedRows,
		classification: &Classification,
	) -> Result<Self, CoreError> {
		let Some(last) = classification.rows().last() else {
			return Ok(SharedSplits(BTreeMap::new()));
		};
		let is_loan = loans_on(budget, linked, last.date)?;
		let mut loans: BTreeMap<&TransactionId, BTreeSet<&AccountId>> = BTreeMap::new();
		for row in classification.rows() {
			if let (Some(parent), Some(loan)) = (&row.parent, pays_into(row))
				&& is_loan.contains(loan)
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
			let Some((parent, loans)) = shared.filter(|_| is_other_line(row)) else {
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
		Ok(SharedSplits(lines))
	}

	pub fn is_anothers(&self, line: &TransactionId, loan: &AccountId) -> bool {
		self.0.get(line).is_some_and(|of| of != loan)
	}
}
