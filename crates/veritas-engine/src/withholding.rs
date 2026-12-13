//! docs/finance/to-budget.md TB-12: what a gross-split paycheck is and what
//! it withheld, read only from the paycheck's own rows.

use std::collections::BTreeMap;

use veritas_domain::{
	BudgetData, BudgetType, CategoryId, CategoryKind, CoreError, Money, SplitRole, TransactionId,
	YearMonth,
};

/// A gross-split paycheck and, per envelope, how much its negative children
/// took out (TB-12 definitions). Envelopes come in id order; the plan puts
/// them in Budget screen order.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Paycheck {
	/// The To Budget month of the transaction's date.
	pub month: YearMonth,
	pub withheld: BTreeMap<CategoryId, Money>,
}

/// `None` unless `transaction` is a live split parent that qualifies: in an
/// on-budget account of an envelope budget, a positive deposit with a
/// positive child in an income-kind category and a negative child in an
/// expense-kind or savings-kind one.
pub fn gross_split_paycheck(
	budget: &BudgetData,
	transaction: &TransactionId,
) -> Result<Option<Paycheck>, CoreError> {
	let Some(parent) = budget
		.transactions
		.get(transaction)
		.filter(|t| !t.tombstone && t.split == SplitRole::Parent && t.amount > Money::ZERO)
	else {
		return Ok(None);
	};
	let on_budget = budget
		.accounts
		.get(&parent.account)
		.is_some_and(|account| !account.off_budget);
	if budget.budget_type != BudgetType::Envelope || !on_budget {
		return Ok(None);
	}
	let mut income = false;
	let mut spends = false;
	let mut withheld = BTreeMap::<CategoryId, Money>::new();
	let children = budget.transactions.values().filter(|child| {
		!child.tombstone
			&& matches!(&child.split, SplitRole::Child { parent: id } if id == transaction)
	});
	for child in children {
		let Some(category) = child
			.category
			.as_ref()
			.and_then(|id| budget.resolve_category(id))
		else {
			continue;
		};
		let kind = budget.category_kind(category);
		if child.amount > Money::ZERO && kind == CategoryKind::Income {
			income = true;
		} else if child.amount < Money::ZERO && kind != CategoryKind::Income {
			spends |= matches!(kind, CategoryKind::Expense | CategoryKind::Savings);
			let total = withheld.entry(category.clone()).or_insert(Money::ZERO);
			*total = total.checked_sub(child.amount)?;
		}
	}
	Ok((income && spends).then(|| Paycheck {
		month: parent.date.year_month(),
		withheld,
	}))
}
