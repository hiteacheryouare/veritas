//! "Make transfer": links two rows that already exist into one transfer, as
//! Actual's Make transfer does (`useTransactionBatchActions.ts` onSetTransfer,
//! `shared/transfer.ts` validForTransfer). Nothing is added and no amount
//! changes. Each row gets the other account's transfer payee and the other
//! row as its transfer, and loses its category where the pair doesn't need one.

use veritas_domain::{
	BudgetData, CategoryId, CategoryKind, CivilDate, CoreError, Money, Row, SplitRole, Transaction,
	TransactionId,
};
use veritas_rules::LinkedRows;

use crate::categories::live_category;
use crate::transactions::{alive, transfer_payee};
use crate::transfers::{BORROWED, Filed, TransferQuestion, question_among};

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
		return Err(invalid(
			"Select one transaction in each account, then choose Mark as Move Money.",
		));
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
		Some("One of these already moves money between accounts.")
	} else if from.account == to.account {
		Some(
			"Both of these are in the same account. Moving money takes one transaction from each of two accounts.",
		)
	} else if from.amount.checked_add(to.amount).ok() != Some(Money::ZERO) {
		Some("The two amounts need to match, one going out and one coming in.")
	} else if from.split == SplitRole::Parent || to.split == SplitRole::Parent {
		Some("A whole split can't move money. Select the split line that moved it instead.")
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
	category: Option<CategoryId>,
) -> Result<Row, CoreError> {
	let payee = transfer_payee(data, &other.account).ok_or_else(|| {
		invalid("We couldn't link these, so nothing was saved. Reopen the budget and try again.")
	})?;
	Ok(Row::Transaction(Transaction {
		payee: Some(payee),
		transfer: Some(other.id.clone()),
		category,
		..row.clone()
	}))
}

fn valid<'a>(
	data: &'a BudgetData,
	ids: &[TransactionId],
) -> Result<(&'a Transaction, &'a Transaction), CoreError> {
	let (first, second) = pair(data, ids)?;
	match refusal(first, second) {
		Some(reason) => Err(invalid(reason)),
		None => Ok((first, second)),
	}
}

/// What to ask before two rows are linked: `None` unless the money comes into
/// the budget (LN-17).
pub fn linking_question(
	data: &BudgetData,
	ids: &[TransactionId],
	today: CivilDate,
) -> Result<Option<TransferQuestion>, CoreError> {
	let (first, second) = valid(data, ids)?;
	question_about(data, &LinkedRows::new(data), first, second, today)
}

/// `linking_question` for two rows that can be linked.
pub(crate) fn question_about(
	data: &BudgetData,
	linked: &LinkedRows,
	first: &Transaction,
	second: &Transaction,
	today: CivilDate,
) -> Result<Option<TransferQuestion>, CoreError> {
	let (inside, outside) = if off_budget(data, first) {
		(second, first)
	} else {
		(first, second)
	};
	if inside.amount < Money::ZERO {
		return Ok(None);
	}
	let filed = inside.category.as_ref().map(|category| Filed {
		category,
		answered: false,
	});
	question_among(
		data,
		linked,
		&outside.account,
		&inside.account,
		filed,
		today,
	)
}

/// Links the two rows. Between two on-budget accounts or two off-budget ones
/// the category goes, as it does when a transfer is typed. Money leaving the
/// budget keeps its envelope. Money coming in takes `envelope`, or without one
/// what LN-17's question opens on. An off-budget row never has a category.
pub fn make_transfer(
	data: &BudgetData,
	ids: &[TransactionId],
	envelope: Option<&CategoryId>,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let (first, second) = valid(data, ids)?;
	let same_side = off_budget(data, first) == off_budget(data, second);
	let question = linking_question(data, ids, today)?;
	let category = |row: &Transaction| -> Result<Option<CategoryId>, CoreError> {
		if same_side || off_budget(data, row) {
			return Ok(None);
		}
		match (&question, envelope) {
			(None, _) => Ok(row.category.clone()),
			(Some(question), None) => Ok(question.category.clone()),
			(Some(question), Some(chosen)) => {
				let chosen = live_category(data, chosen)?;
				if !question.income_offered
					&& data.category_kind(&chosen.id) == CategoryKind::Income
				{
					return Err(invalid(BORROWED));
				}
				Ok(Some(chosen.id.clone()))
			}
		}
	};
	Ok(vec![
		linked(data, first, second, category(first)?)?,
		linked(data, second, first, category(second)?)?,
	])
}

/// Links every pair, or none: a pair that is no longer valid, or a row in two
/// pairs, refuses them all (CSV-10.3).
pub fn make_transfers(
	data: &BudgetData,
	pairs: &[[TransactionId; 2]],
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	if pairs.is_empty() {
		return Err(invalid("Choose at least one pair to link."));
	}
	let mut work = data.clone();
	let mut out = Vec::new();
	for pair in pairs {
		let rows = make_transfer(&work, pair, None, today)?;
		crate::import::apply_rows(&mut work, &rows);
		out.extend(rows);
	}
	Ok(out)
}
