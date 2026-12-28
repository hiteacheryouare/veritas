use std::collections::BTreeSet;

use veritas_domain::{
	AccountId, BudgetData, CategoryId, CoreError, LoanPart, LoanPaymentPart, Money, PayeeId,
	TransactionId,
};
use veritas_rules::{LinkedRows, can_be_interest, is_loan};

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
) -> Result<Option<CountedElsewhere>, CoreError> {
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
		let twice = interest && !adds(account) && !editing.is_some_and(ours);
		return Ok(twice.then_some(CountedElsewhere::InPayments));
	}
	if off_budget(data, account) {
		return Ok(None);
	}
	let recorded: Vec<&LoanPaymentPart> = data
		.loan_payment_parts
		.values()
		.filter(|part| !part.tombstone && Some(&part.payment) == editing)
		.collect();
	let recorded_as = |line: &Typed| {
		let mut parts = recorded.iter();
		parts.find(|part| line.id == Some(&part.line))
	};
	let mut pays: BTreeSet<AccountId> = lines
		.iter()
		.filter_map(|line| transfer_account(data, line.payee))
		.collect();
	let kept = lines.iter().filter_map(recorded_as);
	pays.extend(kept.filter_map(|part| part.loan.clone()));
	let added = |loan: &AccountId| loan_with_interest(data, loan) && adds(loan);
	let mut unsaid = false;
	for line in &lines {
		if !line.amount.is_negative() || transfer_account(data, line.payee).is_some() {
			continue;
		}
		match recorded_as(line).map(|part| (part.part, &part.loan)) {
			Some((LoanPart::Escrow | LoanPart::Fees, _)) => {}
			Some((LoanPart::Interest, Some(loan))) => {
				if added(loan) {
					return Ok(Some(CountedElsewhere::Added));
				}
			}
			Some((LoanPart::Interest, None)) => unsaid = true,
			None => unsaid |= files_interest(data, line) || named(data, line),
		}
	}
	if !unsaid || !pays.iter().any(added) {
		return Ok(None);
	}
	// Interest nobody matched to a loan may be for one that's being paid.
	let mut others = pays.iter().filter(|account| !added(account)).peekable();
	if others.peek().is_some() {
		let linked = LinkedRows::new(data);
		for other in others {
			if is_loan(data, &linked, other, draft.date)? {
				return Ok(None);
			}
		}
	}
	Ok(Some(CountedElsewhere::Added))
}

fn loan_with_interest(data: &BudgetData, account: &AccountId) -> bool {
	data.tracked_interest(account)
		.is_some_and(veritas_domain::AccountInterest::is_loan)
}

/// Whether it is called interest anywhere.
fn named(data: &BudgetData, line: &Typed) -> bool {
	let payee = line.payee.and_then(|id| data.payees.get(id));
	let category = line
		.category
		.and_then(|id| data.categories.get(data.resolve_category(id)?));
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

/// Whether the line's envelope is where loan interest goes, and no escrow or
/// fees.
fn files_interest(data: &BudgetData, line: &Typed) -> bool {
	let Some(envelope) = line.category.and_then(|id| data.resolve_category(id)) else {
		return false;
	};
	let mut interest = false;
	for part in data.loan_payment_parts.values() {
		let filed = data
			.loan_part_line(part)
			.and_then(|row| data.resolve_category(row.category.as_ref()?));
		if filed != Some(envelope) {
			continue;
		}
		if part.part != LoanPart::Interest {
			return false;
		}
		interest = true;
	}
	interest
}
