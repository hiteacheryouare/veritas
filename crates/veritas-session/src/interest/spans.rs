use veritas_domain::{
	AccountId, BudgetData, CivilDate, CoreError, InterestPeriod, InterestSpan, LoanPart, Money,
	PeriodStatus, Row, SpanReason, Transaction, TransactionId,
};
use veritas_rules::{InterestBook, LinkedRows, LoanFacts, Overlap};

use super::loan::check_loan;
use super::{invalid, put_span, remove_period, remove_span, settings_of, stranded, words};
use crate::transactions::children;

/// Interest rows a change takes out of a loan.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Removed {
	pub rows: Vec<Row>,
	/// Oldest first.
	pub dates: Vec<CivilDate>,
	/// As a magnitude.
	pub total: Money,
	/// Payments in the days it stops covering that have no interest part, so
	/// the balance reads low by what the lender charged. Oldest first.
	pub payments: Vec<RemovedPayment>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct RemovedPayment {
	pub on: CivilDate,
	pub amount: Money,
}

pub(super) fn without_interest(
	facts: &LoanFacts,
	uncovered: impl Fn(CivilDate) -> bool,
) -> Vec<RemovedPayment> {
	let mut found: Vec<RemovedPayment> = facts
		.payments_without_interest()
		.filter(|(on, _)| uncovered(*on))
		.map(|(on, amount)| RemovedPayment { on, amount })
		.collect();
	found.sort_by_key(|paid| paid.on);
	found
}

/// Days a loan's interest is added to its balance, as the person set them.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SpanEntry {
	pub from: CivilDate,
	pub until: Option<CivilDate>,
	pub capitalizes_on: Option<CivilDate>,
	pub reason: SpanReason,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct SpanChange {
	pub rows: Vec<Row>,
	pub removed: Removed,
	/// A payment after it that already has interest for its days.
	pub overlap: Option<Overlap>,
}

/// Takes out the records `gone` picks, and the rows of those that were booked.
/// A cleared or reconciled row can't go.
pub(super) fn let_go(
	data: &BudgetData,
	account: &AccountId,
	gone: impl Fn(&InterestPeriod) -> bool,
) -> Result<Removed, CoreError> {
	let mut removed = Removed::default();
	for period in data.periods_of(account).filter(|period| gone(period)) {
		removed.rows.push(remove_period(period));
		if period.status != PeriodStatus::Booked {
			continue;
		}
		let Some(row) = data.interest_row(period) else {
			continue;
		};
		if row.cleared || row.reconciled {
			return Err(invalid(words::cleared(row.date)));
		}
		removed.rows.push(Row::Transaction(Transaction {
			tombstone: true,
			..row.clone()
		}));
		removed.dates.push(row.date);
		removed.total = removed.total.checked_add(row.amount.checked_abs()?)?;
	}
	Ok(removed)
}

/// Adds, changes or deletes one stretch of a loan's added interest
/// (INT-4.1a). `old` is the first day of the one to replace.
pub fn set_span(
	data: &BudgetData,
	account: &AccountId,
	old: Option<CivilDate>,
	new: Option<SpanEntry>,
	today: CivilDate,
) -> Result<SpanChange, CoreError> {
	check_loan(data, account)?;
	settings_of(data, account)?;
	let old = old
		.map(|from| {
			data.interest_spans
				.get(&(account.clone(), from))
				.ok_or_else(|| invalid(words::NO_SUCH_STRETCH))
		})
		.transpose()?;
	let mut change = SpanChange::default();
	if let Some(new) = new {
		check_span(data, account, old, &new, today)?;
	}
	if let Some(old) = old {
		let kept = |period: &InterestPeriod| {
			new.is_some_and(|new| {
				(new.from <= old.from || period.start >= new.from)
					&& new.until.is_none_or(|until| period.end <= until)
			})
		};
		change.removed = let_go(data, account, |period| {
			old.covers(period.end) && !kept(period)
		})?;
		let facts = LoanFacts::new(&LinkedRows::new(data), account, today)?;
		change.removed.payments = without_interest(&facts, |on| {
			let still =
				|new: SpanEntry| new.from <= on && new.until.is_none_or(|until| on <= until);
			old.covers(on) && !new.is_some_and(still)
		});
		change.rows.extend(change.removed.rows.clone());
		if new.is_none_or(|new| new.from != old.from) {
			change.rows.push(remove_span(old));
		}
	}
	let Some(new) = new else {
		return Ok(change);
	};
	let span = InterestSpan {
		account: account.clone(),
		from: new.from,
		until: new.until,
		capitalizes_on: new.capitalizes_on,
		reason: new.reason,
		asked_paying: old.is_some_and(|old| old.from == new.from && old.asked_paying),
	};
	if old != Some(&span) {
		change.rows.extend(stranded(data, account));
		change.rows.push(put_span(span));
	}
	if let Some(until) = new.until {
		let after = crate::writes::applied(data, &change.rows);
		let linked = LinkedRows::new(&after);
		change.overlap = InterestBook::new(&linked, today)?.overlap(account, until)?;
	}
	Ok(change)
}

fn check_span(
	data: &BudgetData,
	account: &AccountId,
	old: Option<&InterestSpan>,
	new: &SpanEntry,
	today: CivilDate,
) -> Result<(), CoreError> {
	if new.from > today {
		return Err(invalid(words::DATE_AHEAD));
	}
	if new.until.is_some_and(|until| until < new.from) {
		return Err(invalid(words::STRETCH_BACKWARD));
	}
	if new.capitalizes_on.is_some_and(|date| date <= new.from) {
		return Err(invalid(words::CHARGED_FROM_EARLY));
	}
	let overlaps = |span: &InterestSpan| {
		new.until.is_none_or(|until| span.from <= until)
			&& span.until.is_none_or(|until| new.from <= until)
	};
	if data
		.spans_of(account)
		.any(|span| Some(span) != old && overlaps(span))
	{
		return Err(invalid(words::STRETCH_OVERLAPS));
	}
	let facts = LoanFacts::new(&LinkedRows::new(data), account, today)?;
	if facts.interest_paid_in(new.from, new.until).is_some() {
		return Err(invalid(words::INTEREST_PAID_INSIDE));
	}
	Ok(())
}

/// "Just This Once" (INT-4.1f).
pub fn just_this_once(
	data: &BudgetData,
	account: &AccountId,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let span = data
		.spans_of(account)
		.find(|span| span.reason == SpanReason::NotPaying && span.covers(today))
		.ok_or_else(|| invalid(words::NO_SUCH_STRETCH))?;
	Ok(vec![put_span(InterestSpan {
		asked_paying: true,
		..span.clone()
	})])
}

/// "Yes, Still Paying" (INT-4.1c).
pub fn still_paying(
	data: &BudgetData,
	account: &AccountId,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let settings = settings_of(data, account)?;
	Ok(vec![super::put_settings(veritas_domain::AccountInterest {
		unpaid_asked_on: Some(today),
		..settings.clone()
	})])
}

/// Moves `amount` of a payment's interest to its principal, on both sides of
/// the transfer (INT-4.1a).
pub fn move_to_principal(
	data: &BudgetData,
	loan: &AccountId,
	payment: &TransactionId,
	amount: Money,
) -> Result<Vec<Row>, CoreError> {
	let missing = || invalid(words::NO_PRINCIPAL);
	let lines = children(data, payment);
	let into_loan = |line: &&&Transaction| {
		let other = line.transfer.as_ref();
		let other = other.and_then(|other| data.transactions.get(other));
		other.is_some_and(|other| &other.account == loan)
	};
	let principal = lines.iter().find(into_loan).ok_or_else(missing)?;
	let interest = data
		.loan_payment_parts
		.values()
		.filter(|part| !part.tombstone && part.payment == *payment)
		.filter(|part| part.part == LoanPart::Interest)
		.filter(|part| part.loan.as_ref().is_none_or(|of| of == loan))
		.find_map(|part| lines.iter().find(|line| line.id == part.line))
		.ok_or_else(missing)?;
	let left = interest.amount.checked_add(amount)?;
	if amount <= Money::ZERO || left > Money::ZERO {
		return Err(missing());
	}
	let changed = |row: &Transaction, amount: Money| {
		Row::Transaction(Transaction {
			amount,
			..row.clone()
		})
	};
	let mut rows = vec![changed(principal, principal.amount.checked_sub(amount)?)];
	let other = principal.transfer.as_ref();
	if let Some(other) = other.and_then(|other| data.transactions.get(other)) {
		rows.push(changed(other, other.amount.checked_add(amount)?));
	}
	let mut interest_line = (*interest).clone();
	interest_line.amount = left;
	interest_line.tombstone = left == Money::ZERO;
	rows.push(Row::Transaction(interest_line));
	Ok(rows)
}
