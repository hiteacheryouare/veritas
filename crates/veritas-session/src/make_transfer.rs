//! "Make transfer": links two rows that already exist into one transfer, as
//! Actual's Make transfer does (`useTransactionBatchActions.ts` onSetTransfer,
//! `shared/transfer.ts` validForTransfer). Nothing is added and no amount
//! changes. Each row gets the other account's transfer payee and the other
//! row as its transfer, and loses its category where the pair doesn't need one.

use veritas_domain::{BudgetData, CoreError, Money, Row, SplitRole, Transaction, TransactionId};

use crate::transactions::{alive, transfer_payee};

fn invalid(text: &str) -> CoreError {
	CoreError::Invalid(text.to_owned())
}

fn live_row<'a>(data: &'a BudgetData, id: &TransactionId) -> Result<&'a Transaction, CoreError> {
	data.transactions
		.get(id)
		.filter(|row| alive(data, row))
		.ok_or_else(|| CoreError::NotFound {
			entity: "transaction",
			id: id.to_string(),
		})
}

fn pair<'a>(
	data: &'a BudgetData,
	ids: &[TransactionId],
) -> Result<(&'a Transaction, &'a Transaction), CoreError> {
	let [first, second] = ids else {
		return Err(invalid("Select two transactions to make a transfer."));
	};
	if first == second {
		return Err(invalid("Select two different transactions."));
	}
	Ok((live_row(data, first)?, live_row(data, second)?))
}

/// What stops two rows from becoming a transfer, in the order Actual's rule
/// reads: neither is one already, they are in different accounts, and their
/// amounts cancel. A split's total is refused as well, since a transfer takes
/// the split's lines.
fn refusal(from: &Transaction, to: &Transaction) -> Option<&'static str> {
	if from.transfer.is_some() || to.transfer.is_some() {
		Some("One of these is already a transfer.")
	} else if from.account == to.account {
		Some("A transfer links two different accounts.")
	} else if from.amount.checked_add(to.amount).ok() != Some(Money::ZERO) {
		Some("A transfer's two amounts must cancel out.")
	} else if from.split == SplitRole::Parent || to.split == SplitRole::Parent {
		Some("A split's total can't be a transfer. Link one of its lines.")
	} else {
		None
	}
}

/// `validForTransfer`: exactly two rows that can be linked.
pub fn can_make_transfer(data: &BudgetData, ids: &[TransactionId]) -> bool {
	pair(data, ids).is_ok_and(|(from, to)| refusal(from, to).is_none())
}

fn off_budget(data: &BudgetData, row: &Transaction) -> bool {
	data.accounts
		.get(&row.account)
		.is_some_and(|account| account.off_budget)
}

fn linked(
	data: &BudgetData,
	row: &Transaction,
	other: &Transaction,
	same_side: bool,
) -> Result<Row, CoreError> {
	let payee = transfer_payee(data, &other.account)
		.ok_or_else(|| invalid("The other account has no transfer payee."))?;
	let keeps_category = !same_side && !off_budget(data, row);
	Ok(Row::Transaction(Transaction {
		payee: Some(payee),
		transfer: Some(other.id.clone()),
		category: if keeps_category {
			row.category.clone()
		} else {
			None
		},
		..row.clone()
	}))
}

/// Links the two rows. Between two on-budget accounts or two off-budget ones
/// the category goes, as it does when a transfer is typed. Between an on-budget
/// and an off-budget account the money enters or leaves the budget, so the
/// on-budget row keeps its category; an off-budget row never has one.
pub fn make_transfer(data: &BudgetData, ids: &[TransactionId]) -> Result<Vec<Row>, CoreError> {
	let (from, to) = pair(data, ids)?;
	if let Some(reason) = refusal(from, to) {
		return Err(invalid(reason));
	}
	let same_side = off_budget(data, from) == off_budget(data, to);
	Ok(vec![
		linked(data, from, to, same_side)?,
		linked(data, to, from, same_side)?,
	])
}

/// Links every pair, or none: a pair that is no longer valid, or a row in two
/// pairs, refuses them all (CSV-10.3).
pub fn make_transfers(
	data: &BudgetData,
	pairs: &[[TransactionId; 2]],
) -> Result<Vec<Row>, CoreError> {
	if pairs.is_empty() {
		return Err(invalid("Choose at least one pair to link."));
	}
	let mut work = data.clone();
	let mut out = Vec::new();
	for pair in pairs {
		let rows = make_transfer(&work, pair)?;
		crate::import::apply_rows(&mut work, &rows);
		out.extend(rows);
	}
	Ok(out)
}
