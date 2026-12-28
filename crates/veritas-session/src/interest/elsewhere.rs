use veritas_domain::{AccountId, BudgetData, CategoryId, LoanPart, Money, PayeeId, TransactionId};
use veritas_rules::can_be_interest;

use crate::transactions::{Draft, off_budget, transfer_account};

/// How interest a person is typing is already counted (INT-4.1b).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CountedElsewhere {
	/// A row in a loan's account whose payments carry its interest.
	InPayments,
	/// An interest part on a payment while we add the loan's interest.
	Added,
}

/// What a line of the draft says about itself.
struct Typed<'a> {
	id: Option<&'a TransactionId>,
	amount: Money,
	payee: Option<&'a PayeeId>,
	category: Option<&'a CategoryId>,
	notes: Option<&'a str>,
}

/// Whether saving the draft counts a loan's interest a second time.
/// `editing` is the transaction it replaces.
pub fn counted_elsewhere(
	data: &BudgetData,
	draft: &Draft,
	editing: Option<&TransactionId>,
) -> Option<CountedElsewhere> {
	let whole = Typed {
		id: editing,
		amount: draft.amount,
		payee: draft.payee.as_ref(),
		category: draft.category.as_ref(),
		notes: draft.notes.as_deref(),
	};
	let lines: Vec<Typed> = draft
		.splits
		.iter()
		.map(|line| Typed {
			id: line.id.as_ref(),
			amount: line.amount,
			payee: line.payee.as_ref(),
			category: line.category.as_ref(),
			notes: line.notes.as_deref(),
		})
		.collect();
	let adds = |loan: &AccountId| data.spans_of(loan).any(|span| span.covers(draft.date));
	let account = &draft.account;
	if loan_with_interest(data, account) {
		let ours = |id: &TransactionId| {
			let row = data.transactions.get(id);
			data.interest_period_of(id).is_some()
				|| row.is_some_and(|row| !can_be_interest(data, row))
		};
		let interest = lines.iter().chain([&whole]).any(|line| {
			line.amount.is_negative()
				&& transfer_account(data, line.payee).is_none()
				&& (named(data, line) || known(data, account, line))
		});
		return (interest && !adds(account) && !editing.is_some_and(ours))
			.then_some(CountedElsewhere::InPayments);
	}
	if off_budget(data, account) {
		return None;
	}
	let interest = lines.iter().any(|line| {
		line.amount.is_negative()
			&& transfer_account(data, line.payee).is_none()
			&& (interest_part(data, line) || named(data, line))
	});
	let added = lines
		.iter()
		.filter_map(|line| transfer_account(data, line.payee))
		.any(|loan| loan_with_interest(data, &loan) && adds(&loan));
	(interest && added).then_some(CountedElsewhere::Added)
}

fn loan_with_interest(data: &BudgetData, account: &AccountId) -> bool {
	data.tracked_interest(account)
		.is_some_and(veritas_domain::AccountInterest::is_loan)
}

/// Whether it is called interest anywhere.
fn named(data: &BudgetData, line: &Typed) -> bool {
	let payee = line.payee.and_then(|id| data.payees.get(id));
	let category = line.category.and_then(|id| data.categories.get(id));
	[
		payee.map(|payee| payee.name.as_str()),
		category.map(|category| category.name.as_str()),
		line.notes,
	]
	.into_iter()
	.flatten()
	.any(|text| text.to_lowercase().contains("interest"))
}

/// Whether interest in this account had its payee before.
fn known(data: &BudgetData, account: &AccountId, line: &Typed) -> bool {
	let interest = |payee: &PayeeId| {
		data.periods_of(account)
			.filter_map(|period| data.interest_row(period))
			.any(|row| row.payee.as_ref() == Some(payee))
	};
	line.payee.is_some_and(interest)
}

/// Whether the line is a payment's interest, or is filed where one was.
fn interest_part(data: &BudgetData, line: &Typed) -> bool {
	let mut parts = data
		.loan_payment_parts
		.values()
		.filter(|part| !part.tombstone && part.part == LoanPart::Interest);
	parts.any(|part| {
		let filed = || {
			data.loan_part_line(part)
				.and_then(|row| row.category.as_ref())
		};
		line.id == Some(&part.line) || line.category.is_some() && line.category == filed()
	})
}
