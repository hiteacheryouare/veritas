use std::collections::BTreeSet;

use veritas_domain::{
	AccountId, AccountInterest, BudgetData, CivilDate, CoreError, InterestPeriod, InterestSpan,
	LoanMethod, LoanPart, Money, PeriodStatus, Row, SpanReason, Transaction, TransactionId,
	day_before,
};
use veritas_rules::{InterestBook, LinkedRows, LoanFacts, Overlap};

use super::loan::check_loan;
use super::{
	invalid, put_settings, put_span, remove_period, remove_span, settings_of, stranded, words,
};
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
		let lines = children(data, &row.id);
		removed
			.rows
			.extend(std::iter::once(row).chain(lines).map(|row| {
				Row::Transaction(Transaction {
					tombstone: true,
					..row.clone()
				})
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
	let settings = settings_of(data, account)?;
	let facts = LoanFacts::new(&LinkedRows::new(data), account, today)?;
	let old = old
		.map(|from| {
			data.interest_spans
				.get(&(account.clone(), from))
				.ok_or_else(|| invalid(words::NO_SUCH_STRETCH))
		})
		.transpose()?;
	let mut change = SpanChange::default();
	let span = new.map(|new| InterestSpan {
		account: account.clone(),
		from: new.from,
		until: new.until,
		capitalizes_on: new.capitalizes_on,
		reason: new.reason,
		asked_paying: old.is_some_and(|old| old.from == new.from && old.asked_paying),
	});
	if let Some(span) = &span {
		check_span(data, &facts, old, span, today)?;
	}
	let took = span
		.as_ref()
		.map(|span| took_before(data, &facts, old, span))
		.unwrap_or_default();
	let kept = |period: &InterestPeriod| {
		new.is_some_and(|new| {
			old.is_some_and(|old| new.from <= old.from || period.start >= new.from)
				&& new.until.is_none_or(|until| period.end <= until)
		})
	};
	change.removed = let_go(data, account, |period| {
		took.contains(&period.end) || old.is_some_and(|old| old.covers(period.end)) && !kept(period)
	})?;
	if let Some(old) = old {
		change.removed.payments = without_interest(&facts, |on| {
			let still =
				|new: SpanEntry| new.from <= on && new.until.is_none_or(|until| on <= until);
			old.covers(on) && !new.is_some_and(still)
		});
		if new.is_none_or(|new| new.from != old.from) {
			change.rows.push(remove_span(old));
		}
	}
	change.rows.extend(change.removed.rows.clone());
	let Some(span) = span else {
		return Ok(change);
	};
	let until = span.until;
	if old != Some(&span) {
		let moved = moved_start(data, settings, &facts, old, span.from)?;
		change.rows.extend(moved.map(put_settings));
		change.rows.extend(stranded(data, account));
		change.rows.push(put_span(span));
	}
	if let Some(until) = until {
		let after = crate::writes::applied(data, &change.rows);
		let linked = LinkedRows::new(&after);
		change.overlap = InterestBook::new(&linked, today)?.overlap(account, until)?;
	}
	Ok(change)
}

/// The first row of a stretch holds what was unpaid when it began. These are
/// the last days of the periods whose rows change with that: the stretch's
/// first when its start moves, and the next stretch's first when the days
/// before it are added and no payment came between. A later start leaves a row
/// that isn't our estimate anymore as it is.
pub(super) fn took_before(
	data: &BudgetData,
	facts: &LoanFacts,
	old: Option<&InterestSpan>,
	new: &InterestSpan,
) -> BTreeSet<CivilDate> {
	let recorded = || {
		data.periods_of(&new.account)
			.filter(|period| period.status != PeriodStatus::Rejected)
	};
	let ours = |period: &InterestPeriod| {
		data.interest_row(period)
			.is_none_or(|row| !row.cleared && period.computed == Some(row.amount))
	};
	let first = old.filter(|old| new.from != old.from).and_then(|old| {
		let earlier = new.from < old.from;
		recorded()
			.find(|period| old.covers(period.end) && (earlier || period.start >= new.from))
			.filter(|period| earlier || ours(period))
	});
	let longer =
		|until: &CivilDate| old.is_none_or(|old| old.until.is_some_and(|before| before < *until));
	let next = new.until.filter(longer).and_then(|until| {
		let next = recorded().find(|period| period.start > until)?;
		let before = day_before(next.start).ok()?;
		let paid = facts.paid_by(before).is_some_and(|paid| paid > until);
		(!paid).then_some(next)
	});
	first
		.into_iter()
		.chain(next)
		.map(|period| period.end)
		.collect()
}

/// The settings once a stretch starts on `from`, when that moves the day the
/// loan's interest counts from (INT-4.1a).
pub(super) fn moved_start(
	data: &BudgetData,
	settings: &AccountInterest,
	facts: &LoanFacts,
	old: Option<&InterestSpan>,
	from: CivilDate,
) -> Result<Option<AccountInterest>, CoreError> {
	let start = settings.accrue_from;
	if old.is_some_and(|old| old.from == from) {
		return Ok(None);
	}
	let after_payment = |paid: Option<CivilDate>, to: CivilDate| {
		let accrue_from = match paid {
			Some(paid) if settings.loan_method() == Some(LoanMethod::Monthly) => {
				facts.uncovered_from(paid, settings.interest_day)?
			}
			Some(paid) => paid,
			None => to,
		};
		Ok(Some(AccountInterest {
			accrue_from,
			periods_from: accrue_from,
			last_paid: paid,
			first_due: None,
			..settings.clone()
		}))
	};
	let Some(last) = settings.last_paid else {
		let to = if old.is_some_and(|old| old.from == start) {
			let others = data.spans_of(&settings.account);
			let others = others.filter(|span| Some(*span) != old);
			others.map(|span| span.from).fold(from, CivilDate::min)
		} else {
			from.min(start)
		};
		if to == start {
			return Ok(None);
		}
		let paid = facts.paid_by(day_before(to)?);
		return after_payment(paid.filter(|paid| *paid >= start), to);
	};
	// What the person said was unpaid then has every day before it.
	if from >= start || last < from || settings.unpaid_at_start.is_some() {
		return Ok(None);
	}
	if facts.paid_by(last) != Some(last) {
		return Err(invalid(words::LAST_PAYMENT_INSIDE));
	}
	after_payment(facts.paid_by(day_before(from)?), from)
}

fn check_span(
	data: &BudgetData,
	facts: &LoanFacts,
	old: Option<&InterestSpan>,
	new: &InterestSpan,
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
		.spans_of(&new.account)
		.any(|span| Some(span) != old && overlaps(span))
	{
		return Err(invalid(words::STRETCH_OVERLAPS));
	}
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
