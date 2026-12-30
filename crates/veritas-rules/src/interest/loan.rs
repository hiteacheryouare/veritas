use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	AccountId, AddedInterest, BudgetData, CivilDate, CoreError, HeldDays, InterestKind,
	InterestPeriod, InterestSpan, LoanMethod, Money, PeriodStatus, RateHistory, ScheduleId,
	SmallestUnit, SpanReason, TransactionId, day_after, day_before, interest_day_from,
	interest_day_until,
};

use self::walk::Walk;
use super::periods::{Stretch, Tile, tile};
use super::{Adds, Balances, LoanRow};
use crate::split::{less, more};

#[cfg(test)]
mod day_tests;
mod inside;
mod typed;
mod walk;

pub use typed::{Before, LeftUnpaid};
pub(crate) use typed::{Figure, Workable};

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

/// The other payments of a day that count as one with a payment.
struct Beside<'a> {
	with: Vec<&'a LoanPayment>,
	bill: Option<ScheduleId>,
	dates: Vec<BillDate>,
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
	/// The last payment typed in Loan details, when a stretch moved the start
	/// from it.
	pub(crate) set_up_paid: Option<CivilDate>,
	/// What the person typed as unpaid, oldest day first.
	pub(crate) figures: Vec<Figure>,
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
	/// How those of them that run across a typed figure's day split there.
	pub(crate) workable: Workable,
	/// What the rows a save works out again came to before it.
	pub(crate) before: Before,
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

/// Added interest that nothing had covered before a payment (INT-4.1e).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) struct StillAdded {
	uncovered: Money,
	/// What is owed without the payment.
	owed: Money,
	/// How far off rounding can make it.
	allowance: Money,
}

impl StillAdded {
	/// What the payment leaves owed.
	pub(crate) fn left(&self, principal: Money) -> Money {
		less(self.owed, principal)
	}

	/// How much of the interest `above` what is new was counted when it was
	/// added. A payment that leaves nothing owed counted nothing twice.
	pub(crate) fn counted_twice(&self, above: Money, principal: Money) -> Money {
		let amount = above.min(self.uncovered).min(self.left(principal));
		if amount > self.allowance {
			amount
		} else {
			Money::ZERO
		}
	}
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

/// Whether a loan's stretch adds interest, which one at no rate doesn't
/// (INT-11.1).
pub fn adds_interest(budget: &BudgetData, span: &InterestSpan) -> Result<bool, CoreError> {
	let loan = LoanInterest::of(budget, &span.account)?;
	Ok(loan.is_some_and(|loan| loan.adds_interest(span)))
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
	/// Counts another payment of the same day in this one.
	fn add(&mut self, other: &LoanPayment) -> Result<(), CoreError> {
		self.order = self.order.min(other.order);
		self.interest = self.interest.checked_add(other.interest)?;
		self.principal = self.principal.checked_add(other.principal)?;
		self.total = self.total.checked_add(other.total)?;
		for (each, more) in self.on_each.iter_mut().zip(&other.on_each) {
			*each = each.checked_add(*more)?;
		}
		Ok(())
	}

	/// Whether it is principal alone beside a payment for a different bill. No
	/// bill counts as different from any.
	fn is_extra_to(&self, other: &LoanPayment) -> bool {
		let is_principal = self.interest <= Money::ZERO && self.principal > Money::ZERO;
		is_principal && other.bill.is_some() && other.bill != self.bill
	}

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
			workable: Workable::default(),
			before: Before::default(),
			included: settings.included_through,
			last_paid: settings.last_paid,
			set_up_paid: settings.set_up_paid,
			figures: Figure::of(budget, loan)?,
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

	/// The rows that added interest to the balance, with what each is for.
	pub(crate) fn booked(&self) -> BTreeMap<TransactionId, Adds> {
		let periods = self.periods.iter().filter_map(|period| {
			let row = period.transaction.clone()?;
			Some((row, Adds::Period(period.end)))
		});
		let typed = self.figures.iter().filter_map(|figure| {
			let row = figure.transaction.clone()?;
			let after = figure
				.entry
				.is_some_and(|(date, _)| figure.follows_payments(date));
			let figure = figure.id.clone();
			Some((row, Adds::Unpaid { figure, after }))
		});
		periods.chain(typed).collect()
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

	/// The days with payments from the one it starts from through `on`, with each
	/// day's in the order they were made.
	fn payments_through(&self, on: CivilDate) -> Vec<Vec<&LoanPayment>> {
		let mut found: BTreeMap<CivilDate, Vec<&LoanPayment>> = BTreeMap::new();
		let since = |paid: &&LoanPayment| paid.on <= on && Some(paid.on) >= self.last_paid;
		for paid in self.payments.iter().filter(since) {
			found.entry(paid.on).or_default().push(paid);
		}
		let days = found.into_values().map(|mut day| {
			day.sort_by(|a, b| a.order.total_cmp(&b.order));
			day
		});
		days.collect()
	}

	/// Whether a payment counts as one with another of its day that comes before
	/// it in [`Self::as_one`].
	fn goes_with(&self, paid: &LoanPayment, one: &LoanPayment) -> bool {
		let dates = paid.dates.is_empty() || (&one.bill, &one.dates) == (&paid.bill, &paid.dates);
		dates && self.counts(one) == self.counts(paid)
	}

	/// The other payments of its day that count as one with a payment, and the
	/// bill's dates they are for.
	fn counted_with<'a>(&'a self, payment: &'a LoanPayment) -> Result<Beside<'a>, CoreError> {
		let is_it = |other: &LoanPayment| other.row.is_some() && other.row == payment.row;
		let others = self.payments.iter();
		let others = others.filter(|other| other.on == payment.on && !is_it(other));
		let mut day: Vec<&LoanPayment> = others.chain([payment]).collect();
		day.sort_by(|a, b| a.order.total_cmp(&b.order));
		let is_it = |other: &LoanPayment| std::ptr::eq(other, payment);
		let is_extra = |other: &LoanPayment| {
			!is_it(other) && (other.is_extra_to(payment) || Self::only_lowers(other, &day))
		};
		let (mut extra, rest): (Vec<_>, Vec<_>) = day.iter().partition(|other| is_extra(other));
		let some_apart = !extra.is_empty() || Self::before_another_bill(&day) < day.len();
		if !some_apart || self.pays_off(payment.on)? {
			extra.clear();
		} else {
			day = rest;
			let apart = day.split_off(Self::before_another_bill(&day));
			if apart.iter().any(|one| is_it(one)) {
				day = vec![payment];
			}
		}
		let groups = self.as_one(&day)?;
		let group =
			|paid: &LoanPayment| groups.iter().position(|(one, _)| self.goes_with(paid, one));
		let own = group(payment);
		let with = day
			.iter()
			.copied()
			.filter(|other| !is_it(other) && group(other) == own)
			.chain(extra)
			.collect();
		let as_one = own.map_or(payment, |at| &groups[at].0);
		Ok(Beside {
			with,
			bill: as_one.bill.clone(),
			dates: as_one.dates.clone(),
		})
	}

	/// Whether a payment of a day only lowers the balance, since one for a
	/// different bill has interest (INT-4.2).
	fn only_lowers(paid: &LoanPayment, day: &[&LoanPayment]) -> bool {
		let mut others = day.iter();
		others.any(|other| other.interest > Money::ZERO && paid.is_extra_to(other))
	}

	/// How many of a day's payments, in the order they were made, come before the
	/// first for another bill. Unless the day pays the loan off, that one and each
	/// after it count on their own, so none changes what those before it covered.
	fn before_another_bill(day: &[&LoanPayment]) -> usize {
		let mut bills = day.iter().map(|paid| paid.bill.as_ref());
		let first = bills.clone().flatten().next();
		bills
			.position(|bill| bill.is_some() && bill != first)
			.unwrap_or(day.len())
	}

	/// The payments of a day as one, whichever was made first, and whether one of
	/// them is interest alone. Those for other dates of a bill stay apart, the
	/// oldest date first.
	fn as_one(&self, day: &[&LoanPayment]) -> Result<Vec<(LoanPayment, bool)>, CoreError> {
		let mut day = day.to_vec();
		let first = |paid: &LoanPayment| paid.dates.first().map(|of| of.date);
		day.sort_by(|a, b| {
			let dated = first(a).is_none().cmp(&first(b).is_none());
			let by_date = dated.then(first(a).cmp(&first(b)));
			by_date.then(a.order.total_cmp(&b.order))
		});
		let mut found: Vec<(LoanPayment, bool)> = Vec::new();
		for paid in day {
			let alone = paid.interest > Money::ZERO && paid.principal <= Money::ZERO;
			match found.iter_mut().find(|(one, _)| self.goes_with(paid, one)) {
				Some((one, any)) => {
					one.add(paid)?;
					*any |= alone;
				}
				None => found.push((paid.clone(), alone)),
			}
		}
		Ok(found)
	}

	/// Whether a payment made that day comes after the one it starts from.
	pub(crate) fn after_start(&self, on: CivilDate) -> bool {
		let started = match self.method {
			LoanMethod::Monthly => on >= self.accrue_from,
			LoanMethod::Daily365 | LoanMethod::Daily36525 => on > self.accrue_from,
		};
		started && Some(on) > self.last_paid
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

	/// Whether nothing is owed once the payments of a day are made. Interest we
	/// would work out again after them isn't owed yet.
	pub(crate) fn pays_off(&self, on: CivilDate) -> Result<bool, CoreError> {
		Ok(self.walk(on)?.left_after(on)? <= 0)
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
		// Its day's payments are one payment, so it has what the others leave of it.
		let beside = self.counted_with(payment)?;
		if beside.with.is_empty() {
			return self.walk(payment.on)?.due(payment).map(Ok);
		}
		let others = self.payments.iter();
		let others = others.filter(|other| !beside.with.contains(other));
		let without = LoanInterest {
			payments: others.cloned().collect(),
			..self.clone()
		};
		let as_one = LoanPayment {
			bill: beside.bill,
			dates: beside.dates,
			..payment.clone()
		};
		let due = without.walk(payment.on)?.due(&as_one)?;
		let theirs = Money::checked_sum(beside.with.iter().map(|with| with.interest))?;
		Ok(Ok(less(due, theirs)))
	}

	/// What no payment has covered at the end of the day before `today`.
	pub(crate) fn unpaid(&self, today: CivilDate) -> Result<Unpaid, CoreError> {
		self.walk_through(today, today)?.unpaid(today)
	}

	/// The periods of every span that ended before `today` and what the person
	/// typed as unpaid by then, oldest first. Later ones are worked out as if the
	/// earlier were added.
	pub(crate) fn tiles(&self, today: CivilDate) -> Result<Vec<Tile>, CoreError> {
		Ok(self.walk_through(today, today)?.tiles)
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
			let has_some = |with: &&LoanPayment| with.interest > Money::ZERO;
			let day = self.payments.iter().filter(|other| other.on == paid.on);
			let day: Vec<_> = day.collect();
			if whole
				&& paid.on <= today
				&& asked(paid.on)
				&& self.counts(paid)
				&& !Self::only_lowers(paid, &day)
				&& !self.counted_with(paid)?.with.iter().any(has_some)
			{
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

	/// Added interest nothing has covered yet (INT-4.1e). Inside a stretch a row
	/// that stays as it is counts whatever its date.
	pub(crate) fn uncovered(&self, on: CivilDate) -> Result<Money, CoreError> {
		let after_payments = |row: &LoanRow| {
			row.date == on && matches!(row.adds, Some(Adds::Unpaid { after: true, .. }))
		};
		let rows = self.rows.iter().filter(|row| !after_payments(row));
		let balances = Balances::new(rows, self.added, &BTreeSet::new())?;
		let later = self.kept_after(on).map(|row| row.amount.checked_abs());
		let later = later.collect::<Result<Vec<_>, _>>()?.into_iter();
		Ok(later.fold(balances.uncovered(on), more))
	}

	/// The rows `uncovered` counts, newest first.
	pub(crate) fn added_by(&self, on: CivilDate) -> Vec<&LoanRow> {
		let rows = self.rows.iter();
		let rows = rows.filter(|row| row.adds.is_some() && row.date <= on);
		let mut rows: Vec<_> = rows.chain(self.kept_after(on)).collect();
		rows.sort_by_key(|row| std::cmp::Reverse(row.date));
		rows
	}

	/// What a payment on a day finds of it, with `owed` in the balance then. Each
	/// row that still holds some, or each payment that shares the days it is in
	/// when those are more, can be off by the smallest unit.
	pub(crate) fn still_added(
		&self,
		on: CivilDate,
		mut owed: Money,
	) -> Result<StillAdded, CoreError> {
		for row in self.kept_after(on) {
			owed = more(owed, row.amount.checked_abs()?);
		}
		let uncovered = self.uncovered(on)?;
		let (mut rows, mut left) = (0, uncovered);
		for row in self.added_by(on) {
			if left > Money::ZERO {
				rows += 1;
				left = less(left, row.amount.checked_abs()?);
			}
		}
		Ok(StillAdded {
			uncovered,
			owed,
			allowance: self.unit.times(self.paid_beside(on)?.max(rows)),
		})
	}

	/// The rows that stay as they are, dated after a payment inside a stretch.
	pub(crate) fn kept_after(&self, on: CivilDate) -> impl Iterator<Item = &LoanRow> {
		let kept = self.kept_rows();
		let inside = self.span_on(on).is_some();
		let rows = self.rows.iter().filter(move |row| inside && row.date > on);
		rows.filter(move |row| row.id.as_ref().is_some_and(|id| kept.contains(id)))
	}

	/// The added rows that are the person's now, by their figure or their word.
	fn kept_rows(&self) -> BTreeSet<TransactionId> {
		let periods = self.periods.iter();
		let periods = periods.filter(|period| self.fixed.contains(&period.end));
		let periods = periods.filter_map(|period| period.transaction.clone());
		let typed = self.figures.iter().filter(|figure| figure.fixed);
		let typed = typed.filter_map(|figure| figure.transaction.clone());
		periods.chain(typed).collect()
	}

	/// How many payments with interest the period a payment on `on` is in has,
	/// that one included. Each can be off by the smallest unit.
	pub(crate) fn paid_beside(&self, on: CivilDate) -> Result<i64, CoreError> {
		let Some(period) = self.kept_period(on)? else {
			return Ok(1);
		};
		let inside = |paid: &&LoanPayment| {
			paid.on >= period.start && paid.on <= period.end && paid.interest > Money::ZERO
		};
		let count = self.payments.iter().filter(inside).count();
		Ok(i64::try_from(count).unwrap_or(i64::MAX).saturating_add(1))
	}

	/// The period a day's payments are in, when it stays as it is.
	fn kept_period(&self, on: CivilDate) -> Result<Option<&InterestPeriod>, CoreError> {
		let next = self.periods.iter().find(|period| period.end >= on);
		let Some(period) = next.filter(|period| self.fixed.contains(&period.end)) else {
			return Ok(None);
		};
		let has_it = period.start <= on || interest_day_from(on, self.day)? >= period.end;
		Ok(has_it.then_some(period))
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

	/// Whether a figure about a day can be about some of what a row holds: the
	/// days before it, or on a monthly loan the months due by then too.
	fn splits_at(&self, period: &InterestPeriod, (day, never): (CivilDate, bool)) -> bool {
		if self.counts_days(period.end, period.holds) {
			return true;
		}
		let Some(days) = period.holds.filter(|_| period.end > day) else {
			return false;
		};
		let first = day_after(days.from).and_then(|from| interest_day_from(from, self.day));
		first.is_ok_and(|first| first < day || first == day && !never)
	}

	/// Every period that ended before `on` and every payment through it, in the
	/// order they happened, with nothing the person said about `on` itself.
	fn walk(&self, on: CivilDate) -> Result<Walk<'_>, CoreError> {
		self.steps((on, on), |figure| {
			figure.day < on || figure.never_paid && figure.day == on
		})
	}

	/// The same with what they said about `on`, and the periods that ended
	/// before `closed`.
	fn walk_through(&self, on: CivilDate, closed: CivilDate) -> Result<Walk<'_>, CoreError> {
		self.steps((on, closed), |figure| figure.day <= on)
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
