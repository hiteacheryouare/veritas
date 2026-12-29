use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	AccountId, AccountInterest, BudgetData, CivilDate, CoreError, InterestPeriod, InterestSpan,
	LoanMethod, LoanPart, Money, PeriodStatus, Row, SpanReason, Transaction, TransactionId,
	day_after, day_before, interest_day_from, interest_day_until,
};
use veritas_rules::{InterestBook, LinkedRows, LoanFacts, Overlap};

use super::cut::{Cut, Cuts, cut};
use super::loan::check_loan;
use super::redo::{Redone, Reworked, Setups, Stays, ours};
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
	/// Payments in the days it stops covering that have no interest part though
	/// some was due, so the balance reads low by what the lender charged. Oldest
	/// first.
	pub payments: Vec<RemovedPayment>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct RemovedPayment {
	pub on: CivilDate,
	pub amount: Money,
}

/// The payments interest is due on once these changes are made, in days no
/// stretch covers anymore.
pub(super) fn without_interest(
	data: &BudgetData,
	account: &AccountId,
	changes: &[Row],
	today: CivilDate,
	asked: impl Fn(CivilDate) -> bool,
) -> Result<Vec<RemovedPayment>, CoreError> {
	let before: Vec<InterestSpan> = data.spans_of(account).cloned().collect();
	let after = spans_after(data, account, changes);
	if before == after {
		return Ok(Vec::new());
	}
	let changed = crate::writes::applied(data, changes);
	let facts = LoanFacts::new(&LinkedRows::new(&changed), account, today)?;
	let found =
		facts.missing_interest(|on| asked(on) && inside(&before, on) && !inside(&after, on))?;
	let mut found: Vec<RemovedPayment> = found
		.into_iter()
		.map(|(on, amount)| RemovedPayment { on, amount })
		.collect();
	found.sort_by_key(|paid| paid.on);
	Ok(found)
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
	pub reworked: Vec<Reworked>,
	pub stays: Vec<Stays>,
	/// A payment after it that already has interest for its days.
	pub overlap: Option<Overlap>,
}

impl Removed {
	pub(super) fn join(&mut self, more: Removed) -> Result<(), CoreError> {
		self.rows.extend(more.rows);
		self.dates.extend(more.dates);
		self.dates.sort();
		self.total = self.total.checked_add(more.total)?;
		Ok(())
	}
}

impl SpanChange {
	fn join(&mut self, redone: Redone) -> Result<(), CoreError> {
		self.rows.extend(redone.rows);
		self.removed.join(redone.removed)?;
		self.reworked.extend(redone.reworked);
		self.stays.extend(redone.stays);
		Ok(())
	}
}

/// Whether the payment the loan was set up with covers a period again once its
/// start moves. A row the person deleted that runs past the start keeps its
/// days.
fn covered_again(
	period: &InterestPeriod,
	settings: &AccountInterest,
	moved: &AccountInterest,
) -> bool {
	let covered = match period.status {
		PeriodStatus::Rejected => period.end < moved.accrue_from,
		_ => period.is_settled(moved.accrue_from),
	};
	let paid = settings.set_up_paid.or(settings.last_paid).is_some();
	paid && period.start >= settings.accrue_from && covered
}

/// The last days of the periods whose records these changes take out.
pub(super) fn removed_ends(changes: &[Row]) -> BTreeSet<CivilDate> {
	let removed = changes.iter().filter_map(|row| match row {
		Row::InterestPeriod(change) if change.value.is_none() => Some(change.end),
		_ => None,
	});
	removed.collect()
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
	let until = span.as_ref().and_then(|span| span.until);
	let changes = span.is_none() || span.as_ref() != old;
	if let Some(old) = old.filter(|old| new.is_none_or(|new| new.from != old.from)) {
		change.rows.push(remove_span(old));
	}
	let mut moved = None;
	if changes {
		change.rows.extend(stranded(data, account));
		change.rows.extend(span.clone().map(put_span));
		let spans = spans_after(data, account, &change.rows);
		moved = moved_start(data, settings, &facts, &spans)?;
		change.rows.extend(moved.clone().map(put_settings));
	}
	let start = moved.as_ref().unwrap_or(settings).counts_from()?;
	let took = span
		.as_ref()
		.map(|span| took_before(data, &facts, old, span, start));
	let kept = |period: &InterestPeriod| {
		new.is_some_and(|new| {
			old.is_some_and(|old| new.from <= old.from || period.start >= new.from)
				&& new.until.is_none_or(|until| data.last_day(period) <= until)
		})
	};
	if changes {
		let part = match (old, new) {
			(Some(old), Some(new)) => cut(
				data,
				settings,
				start.min(settings.counts_from()?),
				|period| data.is_added_in(period, old),
				Cuts::Stretch {
					from: Some(new.from).filter(|from| *from > old.from),
					until: new.until,
				},
			)?,
			_ => Cut::default(),
		};
		change.rows.extend(part.rows);
		change.rows.extend(part.removed.rows.clone());
		(change.reworked, change.stays, change.removed) = (part.reworked, part.stays, part.removed);
		let ours = ours(data, account, today, &[])?;
		let charged = Setups::new(data, account, today, &change.rows).still_charges()?;
		let stranded = removed_ends(&change.rows);
		let taken = let_go(data, account, |period| {
			let leaves = old.is_some_and(|old| data.is_added_in(period, old)) && !kept(period);
			let covered = |moved: &AccountInterest| covered_again(period, settings, moved);
			let goes = leaves || moved.as_ref().is_some_and(covered);
			goes && !part.ends.contains(&period.end)
				&& !ours.contains(&period.end)
				&& !charged(period)
				&& !stranded.contains(&period.end)
		})?;
		change.rows.extend(taken.rows.clone());
		change.removed.join(taken)?;
		let gone = removed_ends(&change.rows);
		let redone = Setups::new(data, account, today, &change.rows).redo(
			&gone,
			&ours,
			&took.unwrap_or_default(),
		)?;
		change.join(redone)?;
	}
	change.removed.payments = without_interest(data, account, &change.rows, today, |_| true)?;
	if let Some(until) = until {
		let after = crate::writes::applied(data, &change.rows);
		let linked = LinkedRows::new(&after);
		change.overlap =
			InterestBook::of_account(&linked, today, account)?.overlap(account, until)?;
	}
	Ok(change)
}

/// The first row of a stretch holds what was unpaid when it began. These are
/// the last days of the periods whose figure is the person's own and goes with
/// that: the stretch's first when its start moves earlier, and the next
/// stretch's first when the days before it are added and no payment came
/// between. A row that begins before the loan's `start` once these changes are
/// made is never worked out again.
pub(super) fn took_before(
	data: &BudgetData,
	facts: &LoanFacts,
	old: Option<&InterestSpan>,
	new: &InterestSpan,
	start: CivilDate,
) -> BTreeSet<CivilDate> {
	let recorded = || {
		data.periods_of(&new.account)
			.filter(|period| period.status != PeriodStatus::Rejected)
	};
	let first = old.filter(|old| new.from < old.from).and_then(|old| {
		let first = recorded().find(|period| data.is_added_in(period, old));
		first.filter(|period| !period.is_settled(start))
	});
	let longer =
		|until: &CivilDate| old.is_none_or(|old| old.until.is_some_and(|before| before < *until));
	let next = new.until.filter(longer).and_then(|until| {
		let next = recorded().find(|period| period.start > until)?;
		let before = day_before(next.start).ok()?;
		let paid = facts.paid_by(before).is_some_and(|paid| paid > until);
		(!paid && !next.is_settled(start)).then_some(next)
	});
	let taken = first.into_iter().chain(next).filter(|period| {
		let row = data.interest_row(period);
		row.is_some_and(|row| !row.cleared && !row.reconciled)
	});
	taken.map(|period| period.end).collect()
}

/// A loan's stretches once these changes are made.
pub(super) fn spans_after(
	data: &BudgetData,
	account: &AccountId,
	changes: &[Row],
) -> Vec<InterestSpan> {
	let mut spans: BTreeMap<CivilDate, InterestSpan> = data
		.spans_of(account)
		.map(|span| (span.from, span.clone()))
		.collect();
	for change in changes {
		if let Row::InterestSpan(change) = change {
			match &change.value {
				Some(span) => spans.insert(change.from, span.clone()),
				None => spans.remove(&change.from),
			};
		}
	}
	spans.into_values().collect()
}

pub(super) fn inside(spans: &[InterestSpan], on: CivilDate) -> bool {
	spans.iter().any(|span| span.covers(on))
}

/// The first day of the month that ends on the due date nearest before `due`
/// or on it.
pub(super) fn due_on(due: CivilDate, day: u8) -> Result<CivilDate, CoreError> {
	day_after(interest_day_until(day_before(due)?, day)?)
}

/// Where a loan never paid starts from the day it was lent, which isn't due
/// yet.
fn from_lent(lent: CivilDate, method: LoanMethod, day: u8) -> Result<CivilDate, CoreError> {
	match method {
		LoanMethod::Monthly => day_after(interest_day_until(lent, day)?),
		LoanMethod::Daily365 | LoanMethod::Daily36525 => Ok(lent),
	}
}

/// Where a loan never paid starts by its first due date, in the same calendar
/// month whatever its payment day is now. A new day that puts it on the day it
/// was lent or earlier isn't due.
pub(super) fn from_first_due(
	due: CivilDate,
	lent: CivilDate,
	method: LoanMethod,
	day: u8,
) -> Result<CivilDate, CoreError> {
	let now = interest_day_from(CivilDate::new(due.year(), due.month(), 1)?, day)?;
	if method != LoanMethod::Monthly || due > lent && now <= lent {
		return from_lent(lent, method, day);
	}
	due_on(now, day)
}

/// The first due date kept when the way a loan never paid builds changes. A
/// daily one keeps the day it was lent when it had no other.
pub(super) fn first_due_after(
	settings: &AccountInterest,
	facts: &LoanFacts,
	(method, day): (LoanMethod, u8),
) -> Result<Option<CivilDate>, CoreError> {
	let lent = facts.opened();
	let (Some(due), Some(lent)) = (settings.first_due, lent) else {
		return Ok(settings.first_due);
	};
	let monthly = LoanMethod::Monthly;
	let first = |day: u8| interest_day_from(from_lent(lent, monthly, day)?, day);
	let was_monthly = settings.loan_method() == Some(monthly);
	Ok(Some(match method {
		LoanMethod::Monthly if !was_monthly && due == lent => first(day)?,
		LoanMethod::Daily365 | LoanMethod::Daily36525
			if was_monthly && due == first(settings.interest_day)? =>
		{
			lent
		}
		_ => due,
	}))
}

/// The first day whose interest isn't covered on a loan never paid. One set up
/// as not being paid has no start but its first stretch's, unless payments
/// since the last one cover the days before it.
pub(super) fn never_paid_start(
	settings: &AccountInterest,
	facts: &LoanFacts,
	(method, day): (LoanMethod, u8),
	spans: &[InterestSpan],
) -> Result<CivilDate, CoreError> {
	let start = settings.accrue_from;
	let lent = facts.opened().unwrap_or(start);
	let first = spans.iter().map(|span| span.from).min();
	if let Some(due) = settings.first_due {
		let own = from_first_due(due, lent, method, day)?;
		return Ok(first.map_or(own, |first| first.min(own)));
	}
	match first {
		Some(first) if facts.paid_by(day_before(first)?) >= Some(start) => Ok(start),
		Some(first) => Ok(first),
		// What the person said was unpaid has every day before it.
		None if settings.unpaid_at_start.is_some() => Ok(start),
		None => from_lent(lent, method, day),
	}
}

/// The first day whose interest isn't covered after a payment. One made while
/// the loan isn't being paid covers no month that isn't due yet.
pub(super) fn start_after(
	facts: &LoanFacts,
	paid: CivilDate,
	(method, day): (LoanMethod, u8),
	spans: &[InterestSpan],
) -> Result<CivilDate, CoreError> {
	match method {
		LoanMethod::Daily365 | LoanMethod::Daily36525 => Ok(paid),
		LoanMethod::Monthly if inside(spans, paid) => day_after(interest_day_until(paid, day)?),
		LoanMethod::Monthly => facts.uncovered_from(paid, day),
	}
}

/// Whether a payment covered the due date a stretch begins on, so the stretch's
/// first row is for the next one.
pub(super) fn covers_first_due(
	paid: CivilDate,
	from: CivilDate,
	(method, day): (LoanMethod, u8),
) -> Result<bool, CoreError> {
	let due = interest_day_from(from, day)? == from;
	Ok(method == LoanMethod::Monthly && paid == from && due)
}

/// The settings once these are its stretches, when that moves the day the
/// loan's interest counts from (INT-4.1a).
pub(super) fn moved_start(
	data: &BudgetData,
	settings: &AccountInterest,
	facts: &LoanFacts,
	spans: &[InterestSpan],
) -> Result<Option<AccountInterest>, CoreError> {
	let Some(method) = settings.loan_method() else {
		return Ok(None);
	};
	let builds = (method, settings.interest_day);
	let before: Vec<InterestSpan> = data.spans_of(&settings.account).cloned().collect();
	if let Some(paid) = set_up_before(settings) {
		return put_back(settings, facts, (&before, spans), paid);
	}
	let start = settings.accrue_from;
	let Some(last) = settings.last_paid else {
		let first = |spans: &[InterestSpan]| spans.iter().map(|span| span.from).min();
		if first(&before) == first(spans) {
			return Ok(None);
		}
		let start = never_paid_start(settings, facts, builds, spans)?;
		return Ok(started(settings, (start, None), None));
	};
	let new = spans
		.iter()
		.map(|span| span.from)
		.find(|from| before.iter().all(|span| span.from != *from));
	let recorded = facts.paid_by(last) == Some(last);
	// Days a stretch held already were never taken as paid.
	let new = new.filter(|from| recorded || !inside(&before, *from));
	let earlier = new.filter(|from| *from < start && *from <= last && !in_a_figure(settings, last));
	if let Some(from) = earlier
		&& !covers_first_due(last, from, builds)?
	{
		if !recorded {
			return Err(invalid(words::LAST_PAYMENT_INSIDE));
		}
		let start = start_before(facts, from, builds, spans)?;
		return Ok(started(settings, start, Some(last)));
	}
	if inside(&before, last) == inside(spans, last) {
		return Ok(None);
	}
	let start = start_after(facts, last, builds, spans)?;
	Ok(started(settings, (start, Some(last)), None))
}

fn started(
	settings: &AccountInterest,
	(accrue_from, last_paid): (CivilDate, Option<CivilDate>),
	set_up_paid: Option<CivilDate>,
) -> Option<AccountInterest> {
	let moved = AccountInterest {
		accrue_from,
		periods_from: accrue_from,
		last_paid,
		set_up_paid,
		..settings.clone()
	};
	Some(moved).filter(|moved| moved != settings)
}

/// Whether the payments made on a day are recorded with no interest. One with
/// interest in it may cover the days before it.
pub(super) fn paid_none(facts: &LoanFacts, on: CivilDate) -> bool {
	facts.paid_by(on) == Some(on) && facts.interest_paid_in(on, Some(on)).is_none()
}

/// Whether what the person said was unpaid when a payment was made has every
/// day before it, as a balance that includes it does.
fn in_a_figure(settings: &AccountInterest, paid: CivilDate) -> bool {
	settings.unpaid_at_start.is_some() || settings.included_through >= Some(paid)
}

/// The payment it was set up with, once a stretch moved its start by that one,
/// when the person said nothing since of what was unpaid. It is still
/// `last_paid` when the way its interest builds now leaves the start alone.
fn set_up_before(settings: &AccountInterest) -> Option<CivilDate> {
	let paid = settings.set_up_paid;
	paid.filter(|_| settings.unpaid_at_start.is_none())
}

/// Counts from the payment a loan was set up with again once no stretch starts
/// before it, or from before the first that does.
fn put_back(
	settings: &AccountInterest,
	facts: &LoanFacts,
	(before, spans): (&[InterestSpan], &[InterestSpan]),
	set_up: CivilDate,
) -> Result<Option<AccountInterest>, CoreError> {
	let Some(method) = settings.loan_method() else {
		return Ok(None);
	};
	if before == spans {
		return Ok(None);
	}
	let builds = (method, settings.interest_day);
	let starts = |spans: &[InterestSpan]| -> BTreeSet<CivilDate> {
		let from = spans.iter().map(|span| span.from);
		from.filter(|from| *from <= set_up).collect()
	};
	let (was, now) = (starts(before), starts(spans));
	let since = |from: &CivilDate| since_moved(settings, *from);
	let moved_for = was.iter().copied().find(since);
	let own = start_after(facts, set_up, builds, &[])?;
	let covered = covers_first_due(set_up, set_up, builds)?;
	let moves = |from: &CivilDate| {
		let first = *from < own && !(covered && *from == set_up);
		Some(*from) == moved_for || first && (since(from) || !was.contains(from))
	};
	let from = now.into_iter().find(moves);
	let Some(from) = from else {
		// One another way to build set aside is needed when that changes back.
		let holds = |from: &CivilDate| since(from) || !was.contains(from);
		let waits = settings.last_paid == Some(set_up) && starts(spans).iter().any(holds);
		return set_up_again(settings, facts, (builds, spans), (set_up, waits));
	};
	if moved_for == Some(from) {
		return Ok(None);
	}
	let start = start_before(facts, from, builds, spans)?;
	Ok(started(settings, start, Some(set_up)))
}

/// Whether a stretch isn't one from before the start another moved it to, which
/// was over when the loan was set up.
fn since_moved(settings: &AccountInterest, from: CivilDate) -> bool {
	match settings.last_paid {
		Some(paid) if settings.set_up_paid != Some(paid) => from > paid,
		_ => from >= settings.accrue_from,
	}
}

fn set_up_again(
	settings: &AccountInterest,
	facts: &LoanFacts,
	(builds, spans): ((LoanMethod, u8), &[InterestSpan]),
	(set_up, remembers): (CivilDate, bool),
) -> Result<Option<AccountInterest>, CoreError> {
	let own = start_after(facts, set_up, builds, spans)?;
	let back = started(settings, (own, Some(set_up)), remembers.then_some(set_up));
	Ok(back.map(|back| match back.left_unpaid {
		Some((on, left)) if on == set_up => AccountInterest {
			unpaid_at_start: Some(left).filter(|left| *left > Money::ZERO),
			left_unpaid: None,
			..back
		},
		_ => back,
	}))
}

/// The settings with a start worked out for a new method or payment day, as if
/// the loan had been set up that way. `None` when no stretch moves it, before or
/// now.
pub(super) fn rebuilt(
	settings: &AccountInterest,
	facts: &LoanFacts,
	builds: (LoanMethod, u8),
	spans: &[InterestSpan],
) -> Result<Option<AccountInterest>, CoreError> {
	let with_interest = |paid: &CivilDate| {
		settings.last_paid == Some(*paid) && facts.interest_paid_in(*paid, Some(*paid)).is_some()
	};
	let moved_past = set_up_before(settings).filter(|paid| !with_interest(paid));
	let known = |paid: &CivilDate| paid_none(facts, *paid) && !in_a_figure(settings, *paid);
	let Some(set_up) = moved_past.or(settings.last_paid.filter(known)) else {
		return Ok(None);
	};
	let own = start_after(facts, set_up, builds, &[])?;
	let since = |span: &&InterestSpan| match moved_past {
		Some(_) => since_moved(settings, span.from),
		None => span.from >= settings.accrue_from || span.covers(set_up),
	};
	let from = spans.iter().filter(since).map(|span| span.from);
	let covered = covers_first_due(set_up, set_up, builds)?;
	let from = from.filter(|from| *from < own);
	let from = from.filter(|from| *from < set_up || *from == set_up && !covered);
	let moved = match from.min() {
		Some(from) => {
			let start = start_before(facts, from, builds, spans)?;
			started(settings, start, Some(set_up))
		}
		None if moved_past.is_none() => return Ok(None),
		None => set_up_again(settings, facts, (builds, spans), (set_up, true))?,
	};
	Ok(Some(moved.unwrap_or_else(|| settings.clone())))
}

/// Whether the payments made can move a loan's start: a stretch set it back
/// already, or one would once the payment it was set up with is known to have
/// paid no interest.
pub(super) fn start_can_move(data: &BudgetData, settings: &AccountInterest) -> bool {
	let Some(paid) = settings
		.last_paid
		.filter(|_| settings.set_up_paid.is_none())
	else {
		return settings.set_up_paid.is_some();
	};
	let mut spans = data.spans_of(&settings.account);
	!in_a_figure(settings, paid) && spans.any(|span| span.from <= paid)
}

/// The settings once the payments in `data` are the loan's, when a stretch sets
/// its start back and they move it (INT-4.1a). It stays while interest from
/// before the new start is on the loan or waiting, which only the person can
/// take out.
pub(super) fn start_by_payments(
	data: &BudgetData,
	settings: &AccountInterest,
	today: CivilDate,
) -> Result<Option<AccountInterest>, CoreError> {
	let Some(method) = settings.loan_method() else {
		return Ok(None);
	};
	if settings.set_up_paid.is_some() && set_up_before(settings).is_none() {
		return Ok(None);
	}
	let account = &settings.account;
	let linked = LinkedRows::new(data);
	let facts = LoanFacts::new(&linked, account, today)?;
	let spans: Vec<InterestSpan> = data.spans_of(account).cloned().collect();
	let builds = (method, settings.interest_day);
	let moved = rebuilt(settings, &facts, builds, &spans)?.filter(|moved| moved != settings);
	let Some(moved) = moved else {
		return Ok(None);
	};
	let taken_out = begin_before(data, (settings, &moved), today)?;
	Ok(taken_out.is_empty().then_some(moved))
}

/// The ends of the interest booked or waiting since the old start that charges
/// days before the new one (INT-11.1). A stretch's first period charges what was
/// unpaid before the stretch too.
pub(super) fn begin_before(
	data: &BudgetData,
	(old, new): (&AccountInterest, &AccountInterest),
	today: CivilDate,
) -> Result<BTreeSet<CivilDate>, CoreError> {
	let account = &old.account;
	let from =
		InterestBook::of_account(&LinkedRows::new(data), today, account)?.charged_from(account)?;
	let (was, is) = (first_charged(old)?, first_charged(new)?);
	let periods = data.periods_of(account).filter(|period| {
		let before = match period.holds {
			Some(days) => days.from.max(was) < is,
			None => {
				let first = from.get(&period.end).copied().unwrap_or(period.start);
				first.min(period.start).max(old.accrue_from) < new.accrue_from
			}
		};
		period.status != PeriodStatus::Rejected && period.start >= old.accrue_from && before
	});
	Ok(periods.map(|period| period.end).collect())
}

/// The first day a loan charges. A monthly one charges from the due date
/// before its start.
fn first_charged(settings: &AccountInterest) -> Result<CivilDate, CoreError> {
	let (start, day) = (settings.accrue_from, settings.interest_day);
	match settings.loan_method() {
		Some(LoanMethod::Monthly) => {
			interest_day_until(day_before(interest_day_from(start, day)?)?, day)
		}
		_ => Ok(start),
	}
}

/// Where interest starts when the payment it was counted from is in a stretch
/// from `from`: after the payment before that, or with the stretch.
fn start_before(
	facts: &LoanFacts,
	from: CivilDate,
	builds: (LoanMethod, u8),
	spans: &[InterestSpan],
) -> Result<(CivilDate, Option<CivilDate>), CoreError> {
	let paid = facts.paid_by(day_before(from)?);
	let start = match paid {
		Some(paid) => start_after(facts, paid, builds, spans)?,
		None => from,
	};
	Ok((start, paid))
}

/// The settings once a balance no longer includes the interest of a stretch
/// that has the last payment in it, which kept that stretch from moving the
/// start.
pub(super) fn start_inside(
	settings: &AccountInterest,
	facts: &LoanFacts,
	spans: &[InterestSpan],
) -> Result<Option<AccountInterest>, CoreError> {
	let (Some(method), Some(last)) = (settings.loan_method(), settings.last_paid) else {
		return Ok(None);
	};
	let span = spans.iter().find(|span| span.covers(last));
	let known = paid_none(facts, last) && settings.unpaid_at_start.is_none();
	let builds = (method, settings.interest_day);
	let own = start_after(facts, last, builds, &[])?;
	let Some(span) = span.filter(|span| known && span.from < own) else {
		return Ok(None);
	};
	if covers_first_due(last, span.from, builds)? {
		return Ok(None);
	}
	let start = start_before(facts, span.from, builds, spans)?;
	Ok(started(settings, start, Some(last)))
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
	// The rows of a stretch that has one already leave out what it paid.
	let has_one = |old: &InterestSpan| {
		old.from <= new.from && facts.interest_paid_in(old.from, old.until).is_some()
	};
	if facts.interest_paid_in(new.from, new.until).is_some() && !old.is_some_and(has_one) {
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
