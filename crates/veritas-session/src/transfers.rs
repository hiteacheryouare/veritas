//! Move money's preview (R-XFER-1, R-XFER-4): both balances before and after,
//! and what the move was for whenever one side is outside the budget
//! (docs/finance/loans.md LN-17).

use std::cell::OnceCell;

use veritas_domain::{
	AccountId, AccountLabel, BudgetData, CategoryId, CategoryKind, CivilDate, CoreError, Money,
	Row, Transaction,
};
use veritas_engine::category_kinds::{KindTarget, kind_target};
use veritas_rules::{LinkedRows, is_loan};

use crate::accounts::{balances, live_account};
use crate::loans::in_loans;
use crate::transactions::storable;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BalanceAfter {
	pub account: AccountId,
	/// The account's total, as `accounts()` shows it.
	pub now: Money,
	pub after: Money,
}

/// CLS-4.1's answers.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TransferPurpose {
	Debt,
	Savings,
	Other,
}

/// The envelope the budget side already has.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Filed<'a> {
	pub category: &'a CategoryId,
	/// It was saved as an answer to this question, not on a row that is only
	/// now becoming a transfer.
	pub answered: bool,
}

/// What a move between the budget and `outside` was for.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TransferQuestion {
	pub outside: AccountId,
	/// Into the budget: "Where is this money from?"
	pub incoming: bool,
	/// The answer it opens on, if any.
	pub answer: Option<TransferPurpose>,
	/// The envelope that goes with it: the one already there, or the only one
	/// shown for the answer.
	pub category: Option<CategoryId>,
	/// Borrowed money isn't income, so nothing from a loan is offered one.
	pub income_offered: bool,
	/// The income envelope the row leaves.
	pub leaves: Option<CategoryId>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TransferPreview {
	pub from: BalanceAfter,
	pub to: BalanceAfter,
	/// `None` when both accounts are on the same side of the budget.
	pub question: Option<TransferQuestion>,
	/// On budget into a loan (docs/finance/statements.md ST-9.1): the sheet
	/// offers the loan payment wizard (R-DEBT-2).
	pub to_loan: bool,
}

pub fn transfer_preview(
	data: &BudgetData,
	from: &AccountId,
	to: &AccountId,
	amount: Money,
	today: CivilDate,
) -> Result<TransferPreview, CoreError> {
	if amount <= Money::ZERO {
		return Err(CoreError::Invalid(
			"Enter an amount above 0 to move.".to_owned(),
		));
	}
	storable(amount)?;
	if from == to {
		return Err(CoreError::Invalid(
			"Choose two different accounts.".to_owned(),
		));
	}
	let source = live_account(data, from)?;
	let target = live_account(data, to)?;
	let leaves_budget = !source.off_budget && target.off_budget;
	let from_now = balances(data, from)?.total;
	let to_now = balances(data, to)?.total;
	Ok(TransferPreview {
		from: BalanceAfter {
			account: from.clone(),
			now: from_now,
			after: from_now.checked_sub(amount)?,
		},
		to: BalanceAfter {
			account: to.clone(),
			now: to_now,
			after: to_now.checked_add(amount)?,
		},
		question: transfer_question(data, from, to, None, today)?,
		to_loan: leaves_budget && in_loans(data, to, today)?,
	})
}

fn purpose_of(kind: CategoryKind) -> TransferPurpose {
	match kind {
		CategoryKind::DebtPrincipal => TransferPurpose::Debt,
		CategoryKind::Savings => TransferPurpose::Savings,
		CategoryKind::Income | CategoryKind::Expense => TransferPurpose::Other,
	}
}

pub(crate) fn only_envelope(
	data: &BudgetData,
	purpose: TransferPurpose,
) -> Result<Option<CategoryId>, CoreError> {
	let kind = match purpose {
		TransferPurpose::Debt => CategoryKind::DebtPrincipal,
		TransferPurpose::Savings => CategoryKind::Savings,
		TransferPurpose::Other => return Ok(None),
	};
	Ok(match kind_target(data, kind)? {
		KindTarget::One(only) => Some(only),
		_ => None,
	})
}

fn is_house_or_vehicle(data: &BudgetData, account: &AccountId) -> bool {
	let label = data
		.account_meta
		.get(account)
		.and_then(|meta| meta.label.as_deref())
		.and_then(AccountLabel::from_code);
	matches!(label, Some(AccountLabel::House | AccountLabel::Vehicle))
}

pub(crate) const BORROWED: &str = "Borrowed money isn't income, so choose another envelope.";

/// Keeps money from a loan out of income envelopes (LN-17). One the person
/// `chose` is refused, one only a rule gave is dropped, and a row already saved
/// that way stays as it is.
pub(crate) fn borrowed_not_income(
	data: &BudgetData,
	rows: &mut [Row],
	chose: impl Fn(&CategoryId) -> bool,
) -> Result<(), CoreError> {
	let on_budget = |account: &AccountId| {
		data.accounts
			.get(account)
			.is_some_and(|account| !account.off_budget)
	};
	let linked = OnceCell::new();
	for at in 0..rows.len() {
		let Row::Transaction(row) = &rows[at] else {
			continue;
		};
		let Some((category, other)) = row.category.as_ref().zip(row.transfer.as_ref()) else {
			continue;
		};
		if row.tombstone
			|| row.amount <= Money::ZERO
			|| !on_budget(&row.account)
			|| data.category_kind(category) != CategoryKind::Income
		{
			continue;
		}
		let written = rows.iter().find_map(|row| match row {
			Row::Transaction(row) if row.id == *other => Some(&row.account),
			_ => None,
		});
		let stored = || data.transactions.get(other).map(|row| &row.account);
		let Some(from) = written.or_else(stored) else {
			continue;
		};
		let saved = data.transactions.get(&row.id).is_some_and(|before| {
			before.transfer.as_ref() == Some(other)
				&& before.category.as_ref() == Some(category)
				&& stored() == Some(from)
		});
		if saved
			|| !is_loan(
				data,
				linked.get_or_init(|| LinkedRows::new(data)),
				from,
				row.date,
			)? {
			continue;
		}
		if chose(category) {
			return Err(CoreError::Invalid(BORROWED.to_owned()));
		}
		let dropped = Transaction {
			category: None,
			..row.clone()
		};
		rows[at] = Row::Transaction(dropped);
	}
	Ok(())
}

/// LN-17's question about a move from `from` to `to`, opened on what it knows.
pub fn transfer_question(
	data: &BudgetData,
	from: &AccountId,
	to: &AccountId,
	filed: Option<Filed<'_>>,
	today: CivilDate,
) -> Result<Option<TransferQuestion>, CoreError> {
	question_among(data, &LinkedRows::new(data), from, to, filed, today)
}

/// `transfer_question` for asking about many moves, which reads the budget's
/// rows once for all of them.
pub(crate) fn question_among(
	data: &BudgetData,
	linked: &LinkedRows,
	from: &AccountId,
	to: &AccountId,
	filed: Option<Filed<'_>>,
	today: CivilDate,
) -> Result<Option<TransferQuestion>, CoreError> {
	let incoming = live_account(data, from)?.off_budget;
	if incoming == live_account(data, to)?.off_budget {
		return Ok(None);
	}
	let outside = if incoming { from } else { to };
	let loan = is_loan(data, linked, outside, today)?;
	let sold = incoming && !loan && is_house_or_vehicle(data, outside);
	let filed = filed.and_then(|filed| {
		let category = data.resolve_category(filed.category)?;
		let live = !data.categories.get(category)?.tombstone;
		live.then_some((category, filed.answered))
	});
	let (kept, leaves) = match filed {
		Some((category, answered)) => {
			let refused = incoming
				&& data.category_kind(category) == CategoryKind::Income
				&& (loan || (sold && !answered));
			if refused {
				(None, Some(category.clone()))
			} else {
				(Some(category.clone()), None)
			}
		}
		None => (None, None),
	};
	let answer = match &kept {
		Some(category) => Some(purpose_of(data.category_kind(category))),
		None if loan => Some(TransferPurpose::Debt),
		None if sold => Some(TransferPurpose::Savings),
		None => None,
	};
	let category = match (kept, answer) {
		(None, Some(answer)) => only_envelope(data, answer)?,
		(kept, _) => kept,
	};
	Ok(Some(TransferQuestion {
		outside: outside.clone(),
		incoming,
		answer,
		category,
		income_offered: !(incoming && loan),
		leaves,
	}))
}
