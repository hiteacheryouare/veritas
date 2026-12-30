use std::collections::BTreeSet;

use veritas_domain::{
	AccountId, AddedInterest, BudgetData, CivilDate, CoreError, HeldDays, InterestKind,
	InterestPeriod, InterestSpan, LoanMethod, Money, PeriodStatus, RateHistory, ScheduleId,
	SmallestUnit, SpanReason, TransactionId, day_after, day_before, interest_day_from,
	interest_day_until,
};

use self::walk::{Covered, Through, Walk};
use super::periods::{Stretch, Tile, tile};
use super::{Balances, LoanRow};
use crate::split::{less, more};

mod walk;

/// How far ahead a payment with no later bill date looks (INT-4.2).
const LOOKS_AHEAD: u64 = 15;

/// One date of a bill a payment is for, before any weekend move.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) struct BillDate {
	pub(crate) date: CivilDate,
	/// The due dates before this day are its to take when none is uncovered.
	/// `None` for a bill that doesn't look ahead.
	pub(crate) ahead: Option<CivilDate>,
}

/// One payment to the loan, as magnitudes.
#[derive(Clone, Debug, PartialEq)]
pub(crate) struct LoanPayment {
	pub(crate) row: Option<TransactionId>,
	pub(crate) on: CivilDate,
	/// Its place among the day's rows.
	pub(crate) order: f64,
	pub(crate) bill: Option<ScheduleId>,
	/// Oldest first. Empty for a payment of no bill's date.
	pub(crate) dates: Vec<BillDate>,
	/// What of its interest and principal is on each of them. Empty when not
	/// known.
	pub(crate) on_each: Vec<Money>,
	pub(crate) interest: Money,
	pub(crate) principal: Money,
	/// Escrow and fees too.
	pub(crate) total: Money,
}

/// The interest on a payment recorded for a later day.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct LaterInterest {
	pub on: CivilDate,
	pub interest: Money,
}

/// A tracked loan's settings and everything its interest is read from.
#[derive(Clone, Debug)]
pub(crate) struct LoanInterest {
	pub(crate) method: LoanMethod,
	pub(crate) added: AddedInterest,
	/// The interest day, which for a monthly loan is its due day.
	pub(crate) day: u8,
	pub(crate) accrue_from: CivilDate,
	/// The last day whose interest the balance it was added with has.
	pub(crate) included: Option<CivilDate>,
	/// The payment the start was worked out from.
	pub(crate) last_paid: Option<CivilDate>,
	/// The first due date of a loan never paid, or the day it was lent. `None`
	/// when it was set up as not being paid.
	pub(crate) first_due: Option<CivilDate>,
	/// What that payment left unpaid.
	pub(crate) unpaid_at_start: Money,
	/// What the payments through a day left unpaid, by the person's count.
	pub(crate) left_unpaid: Option<(CivilDate, Money)>,
	pub(crate) rates: RateHistory,
	pub(crate) unit: SmallestUnit,
	/// The payment stored on the loan.
	pub(crate) stored: Option<Money>,
	/// The least each bill that pays it pays it on a date, the one that pays the
	/// most in a year first.
	pub(crate) bills: Vec<(ScheduleId, Money)>,
	/// Oldest first.
	pub(crate) spans: Vec<InterestSpan>,
	/// The periods with a record, oldest first.
	pub(crate) periods: Vec<InterestPeriod>,
	/// The last days of those that hold the days they say and no others.
	pub(crate) fixed: BTreeSet<CivilDate>,
	/// The booked period being worked out again as if it had taken nothing of a
	/// figure the person typed, with what it took.
	pub(crate) again: Option<(CivilDate, Money)>,
	pub(crate) rows: Vec<LoanRow>,
	pub(crate) payments: Vec<LoanPayment>,
}

/// Why nothing is pre-filled for a payment (INT-4.2).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NoPrefill {
	/// Its interest is added to the balance.
	Added,
	/// A later payment already has interest, which may be for these days.
	LaterPayment(CivilDate),
}

/// Interest no payment has covered and no row has added (INT-4.3).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Unpaid {
	pub interest: Money,
	/// Due dates through that day with a month nothing has covered.
	pub months: u32,
}

/// Interest unpaid just after a payment, or when a loan never paid starts.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct LeftUnpaid {
	pub all: Money,
	/// What of it is interest already added to the balance, or waiting.
	pub added: Money,
}

/// The day whose rate a monthly loan's month has: its first, unless that has no
/// rate or its interest stopped partway because nobody is paying (INT-4.10).
pub fn month_rated_on<'a>(
	due: CivilDate,
	interest_day: u8,
	rate_on: impl Fn(CivilDate) -> Option<i64>,
	spans: impl IntoIterator<Item = &'a InterestSpan>,
) -> Result<CivilDate, CoreError> {
	let first = day_after(interest_day_until(day_before(due)?, interest_day)?)?;
	let stops = |span: &InterestSpan| {
		span.reason == SpanReason::NotPaying
			&& first < span.from
			&& span.from < due
			&& rate_on(span.from) == Some(0)
	};
	let stopped = rate_on(due) == Some(0) && spans.into_iter().any(stops);
	Ok(if stopped || rate_on(first).is_none() {
		due
	} else {
		first
	})
}

/// What a row's figure comes to for some of its days.
pub fn day_share(
	figure: Money,
	days: i64,
	of: i64,
	unit: SmallestUnit,
) -> Result<Money, CoreError> {
	let size = i128::from(figure.checked_abs()?.minor());
	let share = unit.quotient(size * i128::from(days), i128::from(of))?;
	if figure.is_negative() {
		share.checked_neg()
	} else {
		Ok(share)
	}
}

fn plus_days(date: CivilDate, days: u64) -> CivilDate {
	date.naive()
		.checked_add_days(chrono::Days::new(days))
		.map_or(date, CivilDate::from)
}

/// The due dates a payment of no bill's date looks ahead to end before this.
fn ahead_of(on: CivilDate) -> CivilDate {
	plus_days(on, LOOKS_AHEAD + 1)
}

impl LoanPayment {
	/// The last day whose due dates it covers when it has no interest part.
	fn settles_to(&self) -> CivilDate {
		let dates = self.dates.iter().map(|of| of.date);
		dates.fold(self.on, CivilDate::max)
	}
}

impl BillDate {
	/// A date the bill has none after.
	pub(crate) fn last(date: CivilDate) -> BillDate {
		BillDate {
			date,
			ahead: Some(ahead_of(date)),
		}
	}
}

impl LoanInterest {
	/// A loan's settings, without its rows and payments. `None` when its
	/// interest isn't being tracked.
	pub(crate) fn of(budget: &BudgetData, loan: &AccountId) -> Result<Option<Self>, CoreError> {
		let Some(settings) = budget.tracked_interest(loan) else {
			return Ok(None);
		};
		let InterestKind::Loan { method, added } = settings.kind else {
			return Ok(None);
		};
		let accrue_from = settings.counts_from()?;
		let fixed = budget.periods_of(loan).filter(|period| {
			let redone = match period.status {
				PeriodStatus::Booked => budget.estimate_row(period).is_some(),
				PeriodStatus::Held => period.computed.is_none(),
				PeriodStatus::Rejected => false,
			};
			!redone || period.is_settled(accrue_from)
		});
		Ok(Some(LoanInterest {
			method,
			added,
			day: settings.interest_day,
			accrue_from,
			fixed: fixed.map(|period| period.end).collect(),
			again: None,
			included: settings.included_through,
			last_paid: settings.last_paid,
			first_due: settings.first_due,
			unpaid_at_start: settings.unpaid_at_start.unwrap_or(Money::ZERO),
			left_unpaid: settings.left_unpaid,
			rates: RateHistory::of(budget, loan, 12)?,
			unit: budget.format.smallest_unit(),
			stored: budget
				.account_meta
				.get(loan)
				.and_then(|meta| meta.loan_payment),
			bills: Vec::new(),
			spans: budget.spans_of(loan).cloned().collect(),
			periods: budget.periods_of(loan).cloned().collect(),
			rows: Vec::new(),
			payments: Vec::new(),
		}))
	}

	/// The rows that added interest to the balance.
	pub(crate) fn booked(&self) -> BTreeSet<TransactionId> {
		self.periods
			.iter()
			.filter_map(|period| period.transaction.clone())
			.collect()
	}

	/// Whether a payment is large enough to settle a month still ahead of it
	/// with interest beyond what is due (INT-4.2).
	fn prepays(&self, payment: &LoanPayment) -> Result<bool, CoreError> {
		let own = |(bill, _): &&(ScheduleId, Money)| Some(bill) == payment.bill.as_ref();
		let bill = self.bills.iter().find(own).or(self.bills.first());
		let stored = self.stored.filter(|stored| *stored > Money::ZERO);
		let least = bill.map(|(_, least)| *least).into_iter();
		let whole = least.chain(stored).min();
		if whole.is_none_or(|whole| payment.total >= whole) {
			return Ok(true);
		}
		let due_by = |day| interest_day_until(day, self.day);
		let until = due_by(day_before(due_by(payment.on)?)?)?;
		let after = due_by(day_before(until)?)?;
		let paid_then = self.payments.iter();
		let paid_then = paid_then.filter(|paid| paid.on > after && paid.on <= until);
		let received = Money::checked_sum(paid_then.map(|paid| paid.total))?;
		Ok(received > Money::ZERO && payment.total >= received)
	}

	pub(crate) fn not_paying(&self, on: CivilDate) -> bool {
		self.span_on(on)
			.is_some_and(|span| span.reason == SpanReason::NotPaying)
	}

	/// The day of the last payment through `on`.
	pub(crate) fn last_paid(&self, on: CivilDate) -> Option<CivilDate> {
		let paid = self.payments.iter().map(|paid| paid.on);
		paid.filter(|paid| *paid <= on).max()
	}

	pub(crate) fn span_on(&self, date: CivilDate) -> Option<&InterestSpan> {
		self.spans.iter().find(|span| span.covers(date))
	}

	/// The payments that count, in the order they were made. One before the
	/// start is covered by it.
	fn payments_through(&self, on: CivilDate) -> Vec<&LoanPayment> {
		let mut found: Vec<&LoanPayment> = self
			.payments
			.iter()
			.filter(|paid| paid.on <= on && (self.counts(paid) || self.pays_inside(paid)))
			.collect();
		found.sort_by(|a, b| a.on.cmp(&b.on).then(a.order.total_cmp(&b.order)));
		found
	}

	/// Whether a payment made that day comes after the one it starts from.
	pub(crate) fn after_start(&self, on: CivilDate) -> bool {
		let started = match self.method {
			LoanMethod::Monthly => on >= self.accrue_from,
			LoanMethod::Daily365 | LoanMethod::Daily36525 => on > self.accrue_from,
		};
		started && Some(on) > self.last_paid
	}

	/// Whether a payment made that day comes off what the person said was
	/// unpaid. A start they gave has every payment before it in that.
	pub(crate) fn comes_off(&self, on: CivilDate) -> bool {
		let worked_out = self.last_paid.or(self.first_due).is_some();
		Some(on) > self.last_paid.max(self.included) && (worked_out || self.after_start(on))
	}

	/// What of the interest unpaid when its interest starts isn't added yet,
	/// after the payments made since the one it starts from.
	fn owing_at_start(
		&self,
		walk: &Walk,
		left: Option<(CivilDate, Money)>,
	) -> Result<Money, CoreError> {
		let mut between: Vec<&LoanPayment> = self
			.payments
			.iter()
			.filter(|paid| self.comes_off(paid.on) && !self.after_start(paid.on))
			.collect();
		between.sort_by(|a, b| a.on.cmp(&b.on).then(a.order.total_cmp(&b.order)));
		let start = if self.included.is_some() && self.included >= self.last_paid {
			Money::ZERO
		} else {
			less(self.unpaid_at_start, walk.added_by_start()?)
		};
		between.iter().try_fold(start, |owing, paid| {
			Ok(match left.filter(|(day, _)| *day == paid.on) {
				Some((day, left)) => less(left, walk.added_by(day)?),
				None if self.span_on(paid.on).is_some() => less(owing, paid.interest),
				None if paid.principal > Money::ZERO => Money::ZERO,
				None => less(owing, paid.interest),
			})
		})
	}

	fn counts(&self, paid: &LoanPayment) -> bool {
		let started = match self.method {
			LoanMethod::Monthly => {
				paid.dates.is_empty() || paid.dates.iter().any(|of| of.date >= self.accrue_from)
			}
			LoanMethod::Daily365 | LoanMethod::Daily36525 => true,
		};
		started && self.after_start(paid.on) && self.span_on(paid.on).is_none()
	}

	/// Whether a payment pays interest inside a stretch (INT-4.1h). One of
	/// principal alone covers no days there.
	fn pays_inside(&self, paid: &LoanPayment) -> bool {
		let inside = self.span_on(paid.on).is_some() && paid.interest > Money::ZERO;
		inside && self.after_start(paid.on)
	}

	/// Whether nothing is owed once a payment is made. Interest we would work
	/// out again after it isn't owed yet.
	pub(crate) fn pays_off(&self, on: CivilDate) -> Result<bool, CoreError> {
		let later = self.periods.iter().filter(|period| period.end >= on);
		let again: BTreeSet<&TransactionId> = later
			.filter(|period| !self.fixed.contains(&period.end))
			.filter_map(|period| period.transaction.as_ref())
			.collect();
		let rows = self.rows.iter();
		let rows = rows.filter(|row| row.id.as_ref().is_none_or(|id| !again.contains(id)));
		let balances = Balances::new(rows, self.added, &BTreeSet::new())?;
		Ok(balances.owed(on) == Money::ZERO)
	}

	/// How much interest a payment inside a stretch can pay, and the payments
	/// before the stretch's next row that have some of it already (INT-4.1h).
	pub(crate) fn new_inside(
		&self,
		payment: &LoanPayment,
	) -> Result<(Money, Vec<LaterInterest>), CoreError> {
		let later: Vec<&LoanPayment> = self
			.payments
			.iter()
			.filter(|paid| paid.on > payment.on && self.pays_inside(paid))
			.collect();
		let last = later.iter().map(|paid| paid.on).max();
		let next = match last {
			Some(last) => {
				let ends = self.periods_before(last)?.into_iter();
				ends.map(|(_, end, _)| end).find(|end| *end >= payment.on)
			}
			None => None,
		};
		let later: Vec<&LoanPayment> = later
			.into_iter()
			.filter(|paid| next.is_none_or(|end| paid.on <= end))
			.collect();
		let through = |paid: &&LoanPayment| paid.on <= payment.on;
		let without = LoanInterest {
			payments: self.payments.iter().filter(through).cloned().collect(),
			..self.clone()
		};
		let new = without.walk(payment.on)?.unpaid_before(payment.on)?;
		let Some(last) = later.iter().map(|paid| paid.on).max() else {
			return Ok((new, Vec::new()));
		};
		let by_then = without.walk(last)?.unpaid_before(last)?;
		let theirs = Money::checked_sum(later.iter().map(|paid| paid.interest))?;
		Ok((
			self.left_new(new, less(by_then, theirs)),
			later_interest(later),
		))
	}

	/// What is new of `new` when later payments leave `left` of it, which may be
	/// off by rounding.
	fn left_new(&self, new: Money, left: Money) -> Money {
		if less(new, left) <= self.unit.times(1) {
			new
		} else {
			left
		}
	}

	/// The interest a payment is due to carry after the ones already made, or
	/// why none is suggested.
	pub(crate) fn due_with(
		&self,
		payment: &LoanPayment,
	) -> Result<Result<Money, NoPrefill>, CoreError> {
		if self.span_on(payment.on).is_some() {
			return Ok(Err(NoPrefill::Added));
		}
		let later = self
			.payments
			.iter()
			.filter(|paid| paid.on > payment.on && paid.interest > Money::ZERO)
			.map(|paid| paid.on)
			.min();
		if let Some(later) = later {
			return Ok(Err(NoPrefill::LaterPayment(later)));
		}
		self.due_despite_later(payment)
	}

	/// The payments after this one that carry interest its days could be in, and
	/// how much of its own would be new beside them (INT-4.1e).
	pub(crate) fn new_beside_later(
		&self,
		payment: &LoanPayment,
	) -> Result<(Money, Vec<LaterInterest>), CoreError> {
		let new = self.due_despite_later(payment)?.unwrap_or(Money::ZERO);
		let later: Vec<&LoanPayment> = self
			.payments
			.iter()
			.filter(|paid| paid.on > payment.on && paid.interest > Money::ZERO)
			.filter(|paid| self.span_on(paid.on).is_none())
			.collect();
		let Some(last) = later.iter().max_by_key(|paid| paid.on) else {
			return Ok((new, Vec::new()));
		};
		let through = |paid: &&LoanPayment| paid.on <= payment.on;
		let without = LoanInterest {
			payments: self.payments.iter().filter(through).cloned().collect(),
			..self.clone()
		};
		let by_then = without.due_despite_later(&LoanPayment {
			row: None,
			order: f64::INFINITY,
			on_each: Vec::new(),
			interest: Money::ZERO,
			principal: Money::ZERO,
			total: Money::ZERO,
			..(*last).clone()
		})?;
		let theirs = Money::checked_sum(later.iter().map(|paid| paid.interest))?;
		let left = less(by_then.unwrap_or(Money::ZERO), theirs);
		Ok((self.left_new(new, left), later_interest(later)))
	}

	/// [`Self::due_with`] for a forecast, where a payment entered further ahead
	/// covers none of the days before it.
	pub(crate) fn due_despite_later(
		&self,
		payment: &LoanPayment,
	) -> Result<Result<Money, NoPrefill>, CoreError> {
		if self.span_on(payment.on).is_some() {
			return Ok(Err(NoPrefill::Added));
		}
		if !self.counts(payment) {
			return Ok(Ok(Money::ZERO));
		}
		self.walk(payment.on)?.due(payment).map(Ok)
	}

	/// What no payment has covered at the end of the day before `today`.
	pub(crate) fn unpaid(&self, today: CivilDate) -> Result<Unpaid, CoreError> {
		self.walk_through(today, today)?.unpaid(today)
	}

	/// What the payments through `paid`, the day of the last one, left unpaid.
	pub(crate) fn left_unpaid(
		&self,
		paid: CivilDate,
		today: CivilDate,
	) -> Result<LeftUnpaid, CoreError> {
		let left = self.left_unpaid.filter(|(day, _)| *day <= paid);
		let closed = today.max(day_after(paid)?);
		let walk = self.steps(paid, closed, left, Through::Payment)?;
		let owing = match walk.covered {
			Covered::Days { from, carried } => {
				walk.built_with(carried, &walk.balances, from, paid)?
			}
			Covered::Months {
				next, taken, owing, ..
			} => {
				let months = walk.months(&walk.balances, next, taken, paid)?;
				let left = months.iter().fold(owing, |all, (_, left)| more(all, *left));
				self.unit.round(left)
			}
		};
		let owing = less(owing, walk.ahead);
		let added = walk.added_by(paid)?;
		Ok(LeftUnpaid {
			all: more(added, owing),
			added,
		})
	}

	/// What was unpaid when its interest starts.
	pub(crate) fn unpaid_at_start(&self, today: CivilDate) -> Result<LeftUnpaid, CoreError> {
		if self.included.is_some() && self.included >= self.last_paid {
			return Ok(LeftUnpaid::default());
		}
		let walk = self.steps(self.starts_from(), today, None, Through::Payment)?;
		let added = walk.added_by_start()?;
		// A payment that day covers what the row dated it holds.
		let paid = match self.paid_on_start() {
			Some(paid) => self.taken_after(paid, Some(paid))?,
			None => Money::ZERO,
		};
		Ok(LeftUnpaid {
			all: less(self.unpaid_at_start, paid).max(added),
			added,
		})
	}

	/// The day a daily loan's interest starts from, when a payment was made that
	/// day and it has no other last payment.
	fn paid_on_start(&self) -> Option<CivilDate> {
		let daily = self.method != LoanMethod::Monthly && self.last_paid.is_none();
		Some(self.accrue_from).filter(|start| daily && self.paid_on(*start))
	}

	fn paid_on(&self, day: CivilDate) -> bool {
		self.payments.iter().any(|paid| paid.on == day)
	}

	/// The day the person's figure for what was unpaid at the start is about.
	fn starts_from(&self) -> CivilDate {
		self.last_paid.unwrap_or(self.accrue_from)
	}

	/// The periods of every span that ended before `today`, oldest first. Later
	/// ones are worked out as if the earlier were added.
	pub(crate) fn tiles(&self, today: CivilDate) -> Result<Vec<Tile>, CoreError> {
		let mut tiles = self.walk(today)?.tiles;
		for tile in &mut tiles {
			if self.fixed.contains(&tile.end) {
				continue;
			}
			let Some(took) = self.booked_took(tile.end) else {
				continue;
			};
			let again = LoanInterest {
				again: Some((tile.end, took)),
				..self.clone()
			};
			let found = again.walk(today)?.tiles;
			if let Some(found) = found.into_iter().find(|found| found.end == tile.end) {
				*tile = found;
			}
		}
		Ok(tiles)
	}

	/// What a booked period's record says it took of a figure the person typed.
	fn booked_took(&self, end: CivilDate) -> Option<Money> {
		let mut periods = self.periods.iter();
		let period = periods.find(|period| period.end == end)?;
		(period.status == PeriodStatus::Booked)
			.then_some(period.took_unpaid)
			.flatten()
	}

	pub(crate) fn owed(&self, on: CivilDate) -> Result<Money, CoreError> {
		let balances = Balances::new(self.rows.iter(), self.added, &BTreeSet::new())?;
		Ok(balances.owed(on))
	}

	fn before(&self, paid: &LoanPayment) -> LoanInterest {
		let earlier = |other: &&LoanPayment| (other.on, other.order) < (paid.on, paid.order);
		LoanInterest {
			payments: self.payments.iter().filter(earlier).cloned().collect(),
			..self.clone()
		}
	}

	/// The payments through `today` with no interest part that passed over some
	/// that was due.
	pub(crate) fn missing_interest(
		&self,
		today: CivilDate,
		asked: impl Fn(CivilDate) -> bool,
	) -> Result<Vec<&LoanPayment>, CoreError> {
		let mut found = Vec::new();
		for paid in &self.payments {
			let whole = paid.interest == Money::ZERO && paid.principal > Money::ZERO;
			if whole && paid.on <= today && asked(paid.on) && self.counts(paid) {
				let before = self.before(paid);
				if before.walk(paid.on)?.passed_over(paid)? > Money::ZERO {
					found.push(paid);
				}
			}
		}
		Ok(found)
	}

	/// The first payment after a span that has more interest than built since
	/// it ended, with what did (INT-4.1a). A monthly loan's rows take only what
	/// no payment covered.
	pub(crate) fn overlapping(
		&self,
		until: CivilDate,
	) -> Result<Option<(&LoanPayment, Money)>, CoreError> {
		if self.method == LoanMethod::Monthly {
			return Ok(None);
		}
		let after = |paid: &&LoanPayment| paid.on > until && paid.interest > Money::ZERO;
		let paid = self.payments.iter().filter(after);
		let Some(paid) = paid.min_by(|a, b| a.on.cmp(&b.on).then(a.order.total_cmp(&b.order)))
		else {
			return Ok(None);
		};
		let built = self.before(paid).walk(paid.on)?.due(paid)?;
		Ok((paid.interest > built).then_some((paid, built)))
	}

	/// Added interest nothing has covered yet (INT-4.1e).
	pub(crate) fn uncovered(&self, on: CivilDate) -> Result<Money, CoreError> {
		Ok(self.walk(on)?.balances.uncovered(on))
	}

	/// The span periods that ended before `before`, whatever became of them.
	fn periods_before(&self, before: CivilDate) -> Result<Vec<Stretch>, CoreError> {
		let outside = |period: &&InterestPeriod| {
			(period.status != PeriodStatus::Held || period.computed.is_some())
				&& period.end < before
				&& (self.span_on(period.end).is_none() || period.end < self.accrue_from)
		};
		let mut found: Vec<Stretch> = self
			.periods
			.iter()
			.filter(outside)
			.map(|period| (period.start, period.end, period.status.into()))
			.collect();
		let apart = |period: &InterestPeriod, start: CivilDate| {
			self.method != LoanMethod::Monthly
				&& self.fixed.contains(&period.end)
				&& period.holds.is_some_and(|days| days.from > start)
		};
		for span in &self.spans {
			let days = (span.from.max(self.accrue_from), span.until);
			let last_day = |start| interest_day_from(start, self.day);
			found.extend(tile(&self.periods, days, before, last_day, apart)?);
		}
		found.sort_by_key(|(_, end, _)| *end);
		Ok(found)
	}

	/// Whether a period that ends on `end` is for days counted one by one, not
	/// for a whole month due then or what a stretch left of one.
	fn counts_days(&self, end: CivilDate, holds: Option<HeldDays>) -> bool {
		let ends = |span: &InterestSpan| span.until == Some(end);
		match self.method {
			LoanMethod::Daily365 | LoanMethod::Daily36525 => true,
			LoanMethod::Monthly if self.spans.iter().any(ends) => false,
			LoanMethod::Monthly => match holds {
				Some(days) => days.through == end,
				None => interest_day_until(end, self.day).is_ok_and(|due| due != end),
			},
		}
	}

	/// How much of what the person said was unpaid after a payment on `day` is
	/// in the periods after it (INT-11.1), or only in those a walk through a later
	/// payment on `until` has. One still waiting is worked out again.
	fn taken_after(&self, day: CivilDate, until: Option<CivilDate>) -> Result<Money, CoreError> {
		let mut taken = Money::ZERO;
		for period in &self.periods {
			let Some(took) = period.took_unpaid else {
				continue;
			};
			let before = |day| self.is_before(period.end, period.holds, period.days().from, day);
			let stays = self.again.is_none_or(|(again, _)| again != period.end)
				&& (period.status == PeriodStatus::Booked
					|| self.fixed.contains(&period.end)
					|| period.is_settled(self.accrue_from));
			let after = !self.has_days_before(period.end, period.holds, period.days().from, day);
			if stays && after && until.is_none_or(before) {
				taken = taken.checked_add(took)?;
			}
		}
		Ok(taken)
	}

	/// How much of what was unpaid after the last payment the periods between it
	/// and one on `paid` took.
	pub(crate) fn taken_by(
		&self,
		(last, paid): (Option<CivilDate>, CivilDate),
		today: CivilDate,
	) -> Result<Money, CoreError> {
		let last = last.filter(|last| self.comes_off(*last));
		let since = last.unwrap_or(self.starts_from());
		let mut taken = Money::ZERO;
		for tile in self.tiles(today)? {
			let from = tile.holds.map_or(tile.from, |days| days.from);
			let before = |day| self.is_before(tile.end, tile.holds, from, day);
			let after = !self.has_days_before(tile.end, tile.holds, from, since);
			if before(paid) && after {
				let took = self.took_in(&tile);
				taken = taken.checked_add(took)?;
			}
		}
		Ok(taken)
	}

	/// What a period took: its record says for one in the books.
	fn took_in(&self, tile: &Tile) -> Money {
		let booked = |period: &&InterestPeriod| {
			period.end == tile.end && period.status == PeriodStatus::Booked
		};
		let booked = self.periods.iter().find(booked);
		booked.map_or(tile.took, |period| {
			period.took_unpaid.unwrap_or(Money::ZERO)
		})
	}

	/// Whether a period ended by `day` or has days before it.
	fn is_before(
		&self,
		end: CivilDate,
		holds: Option<HeldDays>,
		from: CivilDate,
		day: CivilDate,
	) -> bool {
		end <= day || self.has_days_before(end, holds, from, day)
	}

	/// The same without one for `day` alone on a loan never paid, which has what
	/// was unpaid then.
	fn has_days_before(
		&self,
		end: CivilDate,
		holds: Option<HeldDays>,
		from: CivilDate,
		day: CivilDate,
	) -> bool {
		if self.counts_days(end, holds) {
			from < day
		} else if self.last_paid.is_none() && day == self.accrue_from && !self.paid_on(day) {
			end < day
		} else {
			end <= day
		}
	}

	/// Every period that ended before `on` and every payment through it, in the
	/// order they happened, with nothing the person said about `on` itself.
	fn walk(&self, on: CivilDate) -> Result<Walk<'_>, CoreError> {
		let left = self.left_unpaid.filter(|(day, _)| *day < on);
		self.steps(on, on, left, Through::Today)
	}

	/// The same with what they said about `on`, and the periods that ended
	/// before `closed`.
	fn walk_through(&self, on: CivilDate, closed: CivilDate) -> Result<Walk<'_>, CoreError> {
		let left = self.left_unpaid.filter(|(day, _)| *day <= on);
		self.steps(on, closed, left, Through::Today)
	}

	/// Whether days of the month after `end` are left to its due date: a span
	/// ends there, or did when the row was added, or a row we have goes on from
	/// it.
	fn part_ends_on(&self, end: CivilDate) -> bool {
		let next = |period: &InterestPeriod| day_after(end).is_ok_and(|next| period.start == next);
		self.span_on(end).is_none_or(|span| span.until == Some(end))
			|| self
				.periods
				.iter()
				.any(|period| period.end == end || next(period))
	}
}

fn later_interest(paid: Vec<&LoanPayment>) -> Vec<LaterInterest> {
	let each = paid.into_iter().map(|paid| LaterInterest {
		on: paid.on,
		interest: paid.interest,
	});
	each.collect()
}
