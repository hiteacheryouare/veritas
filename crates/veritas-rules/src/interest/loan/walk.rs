use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	Built, CivilDate, CoreError, DaysInYear, HeldDays, InterestPeriod, LoanMethod, Money,
	RateHistory, ScheduleId, TransactionId, day_after, day_before, days_between, interest_day_from,
	interest_day_until, month_interest,
};

use super::typed::{Figure, Pending};
use super::{LoanInterest, LoanPayment, StillAdded, Unpaid, ahead_of, day_share, month_rated_on};
use crate::interest::periods::{Stretch, Tile};
use crate::interest::{Adds, Balances, LoanRow};
use crate::split::{less, more};

/// What has been covered so far.
#[derive(Clone, Copy, Debug)]
pub(super) enum Covered {
	Months {
		/// The first due date whose month isn't covered.
		next: CivilDate,
		/// What rows added of that month, for its days through a span's end.
		taken: Money,
		owing: Money,
		/// The day after a span that ended partway through the month.
		after: Option<CivilDate>,
	},
	Days {
		/// The first day not covered.
		from: CivilDate,
		carried: Money,
	},
}

pub(super) struct Walk<'a> {
	pub(super) loan: &'a LoanInterest,
	pub(super) capitalizes: BTreeSet<CivilDate>,
	/// The rows, and those of the periods still to be booked.
	pub(super) rows: Vec<LoanRow>,
	pub(super) balances: Balances,
	pub(super) covered: Covered,
	/// The first day any of what is carried or owing is for, when there is some.
	pub(super) short_since: Option<CivilDate>,
	/// How much of what is carried or owing the person typed, while a payment is
	/// counted. It is for no days.
	pub(super) typed: Option<Money>,
	/// Typed figures whose entry isn't reached yet, oldest first.
	pub(super) pending: Vec<Pending<'a>>,
	/// Periods ended, and stretches begun, by this day count.
	pub(super) closed: CivilDate,
	/// The added rows that stay as they are.
	pub(super) kept: BTreeSet<TransactionId>,
	/// The last day of one of those that is counted as if it weren't there.
	pub(super) ignored: Option<CivilDate>,
	/// What payments paid of the days such a row holds, by its last day.
	pub(super) paid_kept: BTreeMap<CivilDate, Money>,
	/// What each payoff's principal already paid of the rows after it, oldest
	/// first.
	pub(super) back: Vec<Back>,
	/// What of that the rows after a payoff leave for what it settled, by its
	/// day, once every one has had its turn.
	pub(super) rests: BTreeMap<CivilDate, Money>,
	/// What payoffs do to the rows, once every one has been counted.
	pub(super) by_payoffs: ByPayoffs,
	/// The same as counted so far.
	pub(super) so_far: ByPayoffs,
	/// The payoffs that settled something, and how much of it can come back.
	pub(super) settled: Vec<Back>,
	/// Where each payoff left what is covered.
	pub(super) since_payoffs: Vec<SincePayoff>,
	/// What a payoff can give back to the period it was made in, when that isn't
	/// added yet.
	pub(super) put_back: Option<Money>,
	/// The day being counted has interest paid and leaves nothing owed.
	pub(super) settles_all: bool,
	/// One of the payments being counted as one is interest alone.
	pub(super) has_interest_alone: bool,
	/// A payment left nothing owed.
	pub(super) is_paid_off: bool,
	/// What payments made inside a stretch paid of the interest that is in no
	/// row yet (INT-4.1h). The next rows are that much less.
	pub(super) ahead: Money,
	/// What the principal of a payoff paid of it, which its row gets back.
	pub(super) prepaid: Money,
	paid: BTreeMap<ScheduleId, BTreeSet<CivilDate>>,
	pub(super) tiles: Vec<Tile>,
}

/// What payoffs do to rows, by the last day of each (INT-11.1).
#[derive(Clone, Debug, Default)]
pub(super) struct ByPayoffs {
	/// How far they keep a row of ours below what it works out to.
	pub(super) below: BTreeMap<CivilDate, Money>,
	/// How far they keep a row of ours above what it works out to.
	pub(super) above: BTreeMap<CivilDate, Money>,
	/// What their principal paid of a row that stays as it is, and it doesn't
	/// show.
	pub(super) in_place: BTreeMap<CivilDate, Money>,
}

/// Money the payoff made on a day gives back.
#[derive(Clone, Copy, Debug)]
pub(super) struct Back {
	pub(super) on: CivilDate,
	pub(super) left: Money,
	/// The last payoff that left the balance below 0 by it.
	pub(super) since: CivilDate,
}

/// What is covered since a payoff, as if no payment inside a stretch had come
/// after it.
#[derive(Clone, Copy, Debug)]
pub(super) struct SincePayoff {
	pub(super) on: CivilDate,
	pub(super) covered: Covered,
	pub(super) short_since: Option<CivilDate>,
}

/// What happens on a day, in the order it is counted.
enum Event<'a> {
	/// A stretch that adds interest begins.
	Begins(CivilDate),
	/// The person said what was unpaid.
	Says(Vec<&'a Figure>),
	Pays(Vec<&'a LoanPayment>),
	Ends(Stretch),
}

impl LoanInterest {
	/// Everything through `on`: payments, the figures `said` picks, and the
	/// periods that ended before `closed`.
	pub(super) fn steps(
		&self,
		(on, closed): (CivilDate, CivilDate),
		said: impl Fn(&Figure) -> bool,
	) -> Result<Walk<'_>, CoreError> {
		self.steps_until((on, closed), said, None)
	}

	/// The same as it stood just after a day.
	pub(super) fn stand(&self, on: CivilDate, closed: CivilDate) -> Result<Walk<'_>, CoreError> {
		self.steps_until((on, closed), |figure| figure.day <= on, Some(on))
	}

	pub(super) fn steps_until(
		&self,
		(on, closed): (CivilDate, CivilDate),
		said: impl Fn(&Figure) -> bool,
		stops: Option<CivilDate>,
	) -> Result<Walk<'_>, CoreError> {
		let days = (on, closed);
		let (walk, found) = self.steps_with(days, &said, stops, &ByPayoffs::default())?;
		if found.above.is_empty() && found.below.is_empty() && found.in_place.is_empty() {
			return Ok(walk);
		}
		Ok(self.steps_with(days, &said, stops, &found)?.0)
	}

	/// The same with what payoffs do to the rows, and what it finds they do when
	/// a figure is typed.
	fn steps_with(
		&self,
		(on, closed): (CivilDate, CivilDate),
		said: &impl Fn(&Figure) -> bool,
		stops: Option<CivilDate>,
		by_payoffs: &ByPayoffs,
	) -> Result<(Walk<'_>, ByPayoffs), CoreError> {
		let mut rests = BTreeMap::new();
		let last_row = self.periods.iter().map(|period| period.end).max();
		let last_row = last_row.map(day_after).transpose()?;
		let through = last_row.map_or(closed, |last| last.max(closed));
		let last_paid = self.payments.iter().map(|paid| paid.on).max();
		let last_paid = last_paid.map_or(on, |last| last.max(on));
		loop {
			let walk = self.walk_with((on, closed), said, stops, (&rests, by_payoffs))?;
			let is_known = |one: &Back| rests.contains_key(&one.on);
			let any_figure = self.figures.iter().any(Figure::is_live);
			if walk.settled.iter().all(is_known) && !any_figure {
				return Ok((walk, ByPayoffs::default()));
			}
			// Only the rows after a payoff say what they leave of it.
			let all = |_: &Figure| true;
			let whole = self.walk_with((last_paid, through), all, None, (&rests, by_payoffs))?;
			let mut settled = whole.settled.iter();
			let Some(next) = settled.find(|one| !rests.contains_key(&one.on)) else {
				return Ok((walk, whole.so_far));
			};
			let left = whole.back.iter().filter(|back| back.on == next.on);
			let left = left.fold(Money::ZERO, |sum, back| more(sum, back.left));
			rests.insert(next.on, left.min(next.left));
		}
	}

	fn walk_with(
		&self,
		(on, closed): (CivilDate, CivilDate),
		said: impl Fn(&Figure) -> bool,
		stops: Option<CivilDate>,
		(rests, by_payoffs): (&BTreeMap<CivilDate, Money>, &ByPayoffs),
	) -> Result<Walk<'_>, CoreError> {
		let capitalizes: BTreeSet<CivilDate> = self
			.spans
			.iter()
			.filter_map(|span| span.capitalizes_on)
			.collect();
		let mut walk = Walk {
			loan: self,
			balances: Balances::new(self.rows.iter(), self.added, &capitalizes)?,
			rows: self.rows.clone(),
			capitalizes,
			covered: match self.method {
				LoanMethod::Monthly => Covered::Months {
					next: interest_day_from(self.accrue_from, self.day)?,
					taken: Money::ZERO,
					owing: Money::ZERO,
					after: None,
				},
				LoanMethod::Daily365 | LoanMethod::Daily36525 => Covered::Days {
					from: self.accrue_from,
					carried: Money::ZERO,
				},
			},
			short_since: None,
			typed: None,
			pending: Vec::new(),
			closed,
			kept: self.kept_rows(),
			ignored: None,
			paid_kept: BTreeMap::new(),
			back: Vec::new(),
			rests: rests.clone(),
			by_payoffs: by_payoffs.clone(),
			so_far: ByPayoffs::default(),
			settled: Vec::new(),
			settles_all: false,
			has_interest_alone: false,
			is_paid_off: false,
			since_payoffs: Vec::new(),
			put_back: None,
			ahead: Money::ZERO,
			prepaid: Money::ZERO,
			paid: BTreeMap::new(),
			tiles: Vec::new(),
		};
		walk.leave_out_included()?;
		let (said, settled) = self.figures_said(said);
		for (figure, amount) in settled {
			match amount {
				Some(amount) => walk.place(figure, amount)?,
				None => walk.redate(figure)?,
			}
		}
		let begins = self.adding_since(closed);
		let begins = begins.map(|day| (day, 0, Event::Begins(day)));
		let says = said.into_iter().filter_map(|figures| {
			let first = figures.first()?;
			let order = if first.never_paid { 1 } else { 3 };
			Some((first.day, order, Event::Says(figures)))
		});
		let pays = self.payments_through(on).into_iter();
		let pays = pays.filter_map(|paid| Some((paid.first()?.on, 2, Event::Pays(paid))));
		let ends = self.periods_before(closed)?.into_iter();
		let ends = ends.map(|period| (period.1, 4, Event::Ends(period)));
		let mut events: Vec<_> = begins.chain(says).chain(pays).chain(ends).collect();
		events.retain(|(day, order, _)| stops.is_none_or(|stops| (*day, *order) < (stops, 4)));
		events.sort_by_key(|(day, order, _)| (*day, *order));
		for (.., event) in events {
			match event {
				Event::Begins(day) => walk.begin(day)?,
				Event::Says(figures) => walk.say(&figures)?,
				Event::Pays(paid) => walk.pay_day(&paid)?,
				Event::Ends(period) => walk.add(period)?,
			}
		}
		if stops.is_none() {
			walk.place_unreached()?;
		}
		walk.tiles.sort_by_key(|tile| tile.end);
		Ok(walk)
	}
}

impl<'a> Walk<'a> {
	/// The first day whose interest nothing holds, but for what is carried or
	/// owing.
	pub(super) fn counts_from(&self) -> Result<CivilDate, CoreError> {
		match self.covered {
			Covered::Days { from, .. } => Ok(from),
			Covered::Months { next, after, .. } => {
				let before = self.due_before(next)?;
				Ok(after.map_or(before, |after| after.max(before)))
			}
		}
	}

	/// The interest of some days by themselves, when they are in one month of a
	/// monthly loan.
	pub(super) fn charged(
		&self,
		balances: &Balances,
		days: HeldDays,
	) -> Result<Option<Money>, CoreError> {
		let HeldDays { from, through } = days;
		if self.loan.method != LoanMethod::Monthly {
			return Ok(Some(self.built(balances, from, day_after(through)?)?));
		}
		let due = interest_day_from(day_after(through)?, self.loan.day)?;
		if from < self.due_before(due)? {
			return Ok(None);
		}
		let month = self.month(balances, due)?;
		Ok(Some(self.share_from(month, due, (from, through))?))
	}

	/// What a payment left short of what was due before it.
	pub(super) fn left_short(&mut self) -> &mut Money {
		let (Covered::Days { carried: left, .. } | Covered::Months { owing: left, .. }) =
			&mut self.covered;
		left
	}

	/// After a step that began at `from`, with some short since `was`.
	pub(super) fn keep_short_since(&mut self, was: Option<CivilDate>, from: CivilDate) {
		let typed = self.typed.unwrap_or(Money::ZERO);
		let left = *self.left_short();
		self.short_since = (left > typed).then(|| was.map_or(from, |was| was.min(from)));
	}

	/// The days a period through `end` holds once `after` is what is covered.
	fn held_days(&self, after: Covered, end: CivilDate) -> Result<HeldDays, CoreError> {
		let through = match (self.covered, after) {
			(
				Covered::Months { next: was, .. },
				Covered::Months {
					next, after: None, ..
				},
			) if next != was || self.due_before(next)? == end => day_before(self.due_before(next)?)?,
			_ => end,
		};
		let from = self.counts_from()?;
		let from = self.short_since.map_or(from, |since| since.min(from));
		let from = if from > through {
			self.first_of_month(through)?
		} else {
			from
		};
		let through = self.until_held(HeldDays { from, through }, end)?;
		Ok(HeldDays { from, through })
	}

	/// The first day of the month a day is in that no row before it holds. A row
	/// for a month a payment covered already is still for all of it.
	fn first_of_month(&self, day: CivilDate) -> Result<CivilDate, CoreError> {
		if self.loan.method != LoanMethod::Monthly {
			return Ok(day);
		}
		let first = self.due_before(interest_day_from(day_after(day)?, self.loan.day)?)?;
		let held = self.tiles.iter().filter_map(|tile| tile.holds);
		let held = held.map(|days| days.through).filter(|last| *last < day);
		let next = held.max().map(day_after).transpose()?;
		Ok(next.map_or(first, |next| next.max(first)))
	}

	/// The last of some days before those that rows ending after `end` hold to
	/// their end, or their own last day when that leaves none.
	fn until_held(&self, days: HeldDays, end: CivilDate) -> Result<CivilDate, CoreError> {
		let later: Vec<HeldDays> = self.fixed_after(end, |_| true).collect();
		let mut through = days.through;
		while let Some(held) = later
			.iter()
			.find(|held| held.from <= through && through <= held.through)
		{
			if held.from <= days.from {
				return Ok(days.through);
			}
			through = day_before(held.from)?;
		}
		Ok(through)
	}

	/// The interest of the days from `from`, included, to `to`, excluded, each at
	/// its own rate.
	fn built(
		&self,
		balances: &Balances,
		from: CivilDate,
		to: CivilDate,
	) -> Result<Money, CoreError> {
		self.built_with(Money::ZERO, balances, from, to)
	}

	/// The same with `carried`, which may be a figure a person typed, rounded as
	/// one.
	pub(super) fn built_with(
		&self,
		carried: Money,
		balances: &Balances,
		from: CivilDate,
		to: CivilDate,
	) -> Result<Money, CoreError> {
		self.built_at(carried, &self.loan.rates, balances, from, to)
	}

	fn built_at(
		&self,
		carried: Money,
		rates: &RateHistory,
		balances: &Balances,
		from: CivilDate,
		to: CivilDate,
	) -> Result<Money, CoreError> {
		let year = match self.loan.method {
			LoanMethod::Daily36525 => DaysInYear::D36525,
			LoanMethod::Monthly | LoanMethod::Daily365 => DaysInYear::D365,
		};
		let mut built = Built::of(carried);
		let mut day = from;
		while day < to {
			let changes = [balances.next_change(day), rates.next_change(day)];
			let until = changes.into_iter().flatten().fold(to, CivilDate::min);
			if let Some(rate) = rates.on(day) {
				let each = Built::day(balances.base(day), Built::ZERO, rate, year)?;
				built = built.plus(each.times(days_between(day, until))?)?;
			}
			day = until;
		}
		built.rounded(self.loan.unit)
	}

	/// The interest of the month that ends on a due date.
	pub(super) fn month(&self, balances: &Balances, due: CivilDate) -> Result<Money, CoreError> {
		let rate = self.month_rate(due)?.unwrap_or(0);
		let base = balances.base(self.due_before(due)?);
		month_interest(base, rate, self.loan.unit)
	}

	fn month_rate(&self, due: CivilDate) -> Result<Option<i64>, CoreError> {
		let rates = &self.loan.rates;
		let on = month_rated_on(due, self.loan.day, |day| rates.on(day), &self.loan.spans)?;
		Ok(rates.on(on))
	}

	pub(super) fn due_before(&self, due: CivilDate) -> Result<CivilDate, CoreError> {
		interest_day_until(day_before(due)?, self.loan.day)
	}

	pub(super) fn due_after(&self, due: CivilDate) -> Result<CivilDate, CoreError> {
		interest_day_from(day_after(due)?, self.loan.day)
	}

	/// What is left of each month from `next` through `last`.
	pub(super) fn months(
		&self,
		balances: &Balances,
		next: CivilDate,
		taken: Money,
		last: CivilDate,
	) -> Result<Vec<(CivilDate, Money)>, CoreError> {
		let mut found = Vec::new();
		let (mut due, mut taken) = (next, taken);
		while due <= last {
			found.push((due, less(self.month(balances, due)?, taken)));
			taken = Money::ZERO;
			due = self.due_after(due)?;
		}
		Ok(found)
	}

	/// The last due date a payment looks at, when it looks at any (INT-4.2).
	fn looks_to(
		&self,
		payment: &LoanPayment,
		next: CivilDate,
		owing: Money,
	) -> Result<Option<CivilDate>, CoreError> {
		let mut last = None;
		let mut next = next;
		// A payoff takes the month in progress, however far off its due date is
		// and whatever is still owing, and none after it.
		if self.settles_all {
			let through = interest_day_from(payment.on, self.loan.day)?;
			while next <= through {
				last = Some(next);
				next = self.due_after(next)?;
			}
			return Ok(last);
		}
		if payment.dates.is_empty() {
			let first = self.after_empty(next, payment.on)?;
			let looks = owing == Money::ZERO && first < ahead_of(payment.on);
			if first > payment.on && looks {
				return Ok(Some(first));
			}
		}
		for date in &payment.dates {
			let mut reach = Some(day_after(date.date)?);
			let first = self.after_empty(next, date.date)?;
			if first > date.date && (first == next || owing == Money::ZERO) {
				let is_first = payment
					.bill
					.as_ref()
					.and_then(|bill| self.paid.get(bill))
					.is_none_or(|paid| !paid.contains(&date.date));
				let ahead = date.ahead.filter(|_| is_first);
				if first == next || ahead.is_some_and(|ahead| first < ahead) {
					(next, reach) = (first, ahead);
				}
			}
			let Some(reach) = reach else { continue };
			let once = next > date.date;
			while next < reach {
				last = Some(next);
				next = self.due_after(next)?;
				if once {
					break;
				}
			}
		}
		while next <= payment.on {
			last = Some(next);
			next = self.due_after(next)?;
		}
		Ok(last)
	}

	/// The first due date after `through`, or before it with a figure above 0.
	fn after_empty(&self, next: CivilDate, through: CivilDate) -> Result<CivilDate, CoreError> {
		let mut next = next;
		while next <= through && self.month(&self.balances, next)? == Money::ZERO {
			next = self.due_after(next)?;
		}
		Ok(next)
	}

	/// Takes what was paid inside a stretch, and is in no row, off what is
	/// carried or owing and then the month under way.
	fn count_ahead(&mut self) {
		let ahead = self.take_ahead();
		match &mut self.covered {
			Covered::Days { carried, .. } => *carried = less(*carried, ahead),
			Covered::Months { owing, taken, .. } => {
				*taken = more(*taken, less(ahead, *owing));
				*owing = less(*owing, ahead);
			}
		}
	}

	pub(super) fn due(&self, payment: &LoanPayment) -> Result<Money, CoreError> {
		let typed = self.typed_due();
		let due = match self.covered {
			Covered::Days { from, carried } => {
				self.built_with(more(carried, typed), &self.balances, from, payment.on)?
			}
			Covered::Months {
				next, taken, owing, ..
			} => {
				let owing = more(owing, typed);
				let months = match self.looks_to(payment, next, owing)? {
					Some(last) => self.months(&self.balances, next, taken, last)?,
					None => Vec::new(),
				};
				let due = months.iter().fold(owing, |all, (_, left)| more(all, *left));
				self.loan.unit.round(due)
			}
		};
		Ok(less(due, self.paid_ahead()))
	}

	/// The days of a monthly loan's first month that the balance it was added
	/// with already has, as if a row had added them.
	fn leave_out_included(&mut self) -> Result<(), CoreError> {
		let Covered::Months { next, owing, .. } = self.covered else {
			return Ok(());
		};
		let before = self.due_before(next)?;
		let Some(through) = self
			.loan
			.included
			.filter(|day| *day > before && *day < next)
		else {
			return Ok(());
		};
		self.covered = Covered::Months {
			next,
			taken: self.share(self.month(&self.balances, next)?, next, through)?,
			owing,
			after: Some(day_after(through)?),
		};
		Ok(())
	}

	/// What a payment with no interest part takes as covered though it was due.
	pub(super) fn passed_over(&self, payment: &LoanPayment) -> Result<Money, CoreError> {
		let Covered::Months {
			next, taken, owing, ..
		} = self.covered
		else {
			return self.due(payment);
		};
		let owing = more(owing, self.typed_due());
		let months = self.months(&self.balances, next, taken, payment.settles_to())?;
		let due = months.iter().fold(owing, |all, (_, left)| more(all, *left));
		Ok(less(due, self.paid_ahead()))
	}

	/// A date that takes a month still ahead of the payment is paid as a payment
	/// of its own, so part of one counts toward its month.
	pub(super) fn pay(&mut self, payment: &LoanPayment) -> Result<(), CoreError> {
		self.count_ahead();
		self.carry_typed();
		self.pay_parts(payment)?;
		self.leave_typed();
		Ok(())
	}

	fn pay_parts(&mut self, payment: &LoanPayment) -> Result<(), CoreError> {
		let count = payment.dates.len();
		let known = count > 1 && payment.on_each.len() == count;
		let monthly = matches!(self.covered, Covered::Months { .. });
		if !known || !monthly || payment.interest <= Money::ZERO {
			return self.pay_dates(payment, payment, false);
		}
		let (mut interest, mut principal) = (payment.interest, payment.principal);
		let mut from = 0;
		while from < count {
			let through = |to: usize| LoanPayment {
				dates: payment.dates[from..to].to_vec(),
				..payment.clone()
			};
			let mut to = from + 1;
			let mut last = self.reaches(&through(to))?;
			while to < count && !self.starts_ahead(payment, to, last)? {
				to += 1;
				last = last.max(self.reaches(&through(to))?);
			}
			let mut part = through(to);
			if to < count {
				let money = Money::checked_sum(payment.on_each[from..to].iter().copied())?;
				part.interest = interest.min(self.due(&part)?).min(money);
				part.principal = principal.min(less(money, part.interest));
			} else {
				(part.interest, part.principal) = (interest, principal);
			}
			interest = less(interest, part.interest);
			principal = less(principal, part.principal);
			self.pay_dates(payment, &part, from > 0)?;
			from = to;
		}
		Ok(())
	}

	/// Whether the date at `at`, once the months through `last` are covered,
	/// takes one that isn't due yet.
	fn starts_ahead(
		&self,
		payment: &LoanPayment,
		at: usize,
		last: Option<CivilDate>,
	) -> Result<bool, CoreError> {
		let Covered::Months { next, .. } = self.covered else {
			return Ok(false);
		};
		let next = last.map_or(Ok(next), |last| self.due_after(last))?;
		let alone = LoanPayment {
			dates: vec![payment.dates[at]],
			..payment.clone()
		};
		Ok(self.looks_to(&alone, next, Money::ZERO)? > Some(payment.on))
	}

	fn reaches(&self, payment: &LoanPayment) -> Result<Option<CivilDate>, CoreError> {
		match self.covered {
			Covered::Months { next, owing, .. } => self.looks_to(payment, next, owing),
			Covered::Days { .. } => Ok(None),
		}
	}

	/// Whether a payment that day clears what is unpaid, whatever it pays.
	pub(super) fn forgives(&self, on: CivilDate) -> bool {
		matches!(self.covered, Covered::Days { .. }) && self.loan.rates.waives_unpaid(on)
	}

	/// `part` is what of `whole` is on some of its dates, and `further` when
	/// earlier ones came before it.
	fn pay_dates(
		&mut self,
		whole: &LoanPayment,
		part: &LoanPayment,
		further: bool,
	) -> Result<(), CoreError> {
		let payment = part;
		let due = self.due(payment)?;
		let (was, from) = (self.short_since, self.counts_from()?);
		let (interest, principal) = (payment.interest, payment.principal);
		let nothing = interest <= Money::ZERO && principal <= Money::ZERO;
		match &mut self.covered {
			Covered::Days { from, carried } if !nothing => {
				let waived = self.loan.rates.waives_unpaid(payment.on);
				*carried = if principal > Money::ZERO || waived {
					Money::ZERO
				} else {
					less(due, interest)
				};
				*from = payment.on;
				let typed = if principal > Money::ZERO || waived {
					Money::ZERO
				} else {
					less(self.typed.unwrap_or(Money::ZERO), interest)
				};
				self.typed = Some(typed);
			}
			Covered::Months { .. } if !nothing && !(further && interest <= Money::ZERO) => {
				self.settle(whole, payment, due, further)?;
				let typed = if principal > Money::ZERO {
					Money::ZERO
				} else {
					less(self.typed.unwrap_or(Money::ZERO), interest)
				};
				self.typed = Some(typed);
			}
			Covered::Days { .. } | Covered::Months { .. } => {}
		}
		if !nothing {
			self.keep_short_since(was, from);
		}
		if let Some(bill) = &whole.bill {
			let paid = self.paid.entry(bill.clone()).or_default();
			paid.extend(payment.dates.iter().map(|of| of.date));
		}
		Ok(())
	}

	/// Works out which months a payment covers (INT-4.2).
	fn settle(
		&mut self,
		whole: &LoanPayment,
		payment: &LoanPayment,
		due: Money,
		further: bool,
	) -> Result<(), CoreError> {
		let Covered::Months {
			next,
			taken,
			owing,
			after,
		} = self.covered
		else {
			return Ok(());
		};
		let (interest, principal) = (payment.interest, payment.principal);
		let looks_to = self.looks_to(payment, next, owing)?;
		let mut covered = next;
		let mut left = interest;
		if interest <= Money::ZERO {
			while covered <= payment.settles_to() {
				covered = self.due_after(covered)?;
			}
		} else if principal > Money::ZERO {
			left = less(left, owing);
			let mut oldest = owing == Money::ZERO && !further;
			for (due, needs) in match looks_to {
				Some(last) => self.months(&self.balances, next, taken, last)?,
				None => Vec::new(),
			} {
				if !oldest && !self.settles_all && !half_of(left, needs) {
					break;
				}
				oldest = oldest && self.after_empty(due, due)? > due;
				left = less(left, needs);
				covered = self.due_after(due)?;
			}
		} else {
			if let Some(last) = looks_to {
				covered = self.due_after(last)?;
			}
			left = less(left, due);
		}
		let all_covered = looks_to.is_none_or(|last| covered > last);
		let before_the_first =
			covered == next && looks_to.is_none() && self.in_first_month(payment)?;
		let ahead = all_covered && !before_the_first && left > Money::ZERO;
		let prepays = ahead && !self.settles_all && self.loan.prepays(payment)?;
		let starts_next = ahead && self.has_interest_alone && !self.settles_all;
		let starts_next = starts_next && covered < ahead_of(payment.on);
		if (prepays || starts_next) && self.has_added_by(payment.on) {
			let needs = self.needs(covered)?;
			if starts_next || needs > Money::ZERO && half_of(left, needs) {
				let added = self.added_before(whole)?;
				left = less(left, added.counted_twice(left, whole.principal));
			}
		}
		let mut starts = Money::ZERO;
		if starts_next && left > Money::ZERO {
			let needs = self.needs(covered)?;
			starts = less(needs, left);
			left = less(left, needs);
			covered = self.due_after(covered)?;
		}
		while prepays && left > Money::ZERO {
			let needs = self.needs(covered)?;
			if needs == Money::ZERO || !half_of(left, needs) {
				break;
			}
			if principal <= Money::ZERO {
				starts = less(needs, left);
			}
			left = less(left, needs);
			covered = self.due_after(covered)?;
		}
		let same = covered == next;
		self.covered = Covered::Months {
			next: covered,
			taken: if same { taken } else { Money::ZERO },
			owing: if principal > Money::ZERO {
				starts
			} else {
				more(starts, less(due, interest))
			},
			after: after.filter(|_| same),
		};
		Ok(())
	}

	/// What a month from the next one on still needs.
	fn needs(&self, due: CivilDate) -> Result<Money, CoreError> {
		let taken = match self.covered {
			Covered::Months { next, taken, .. } if due == next => taken,
			_ => Money::ZERO,
		};
		Ok(less(self.month(&self.balances, due)?, taken))
	}

	fn has_added_by(&self, on: CivilDate) -> bool {
		let mut rows = self.rows.iter();
		rows.any(|row| row.adds.is_some() && row.date <= on)
	}

	/// The added interest a payment finds that nothing has covered.
	fn added_before(&self, payment: &LoanPayment) -> Result<StillAdded, CoreError> {
		let on = payment.on;
		let its = |row: &LoanRow| row.paid && row.date == on;
		let that_day = self.rows.iter().filter(|row| its(row));
		let paid = Money::checked_sum(that_day.map(|row| row.amount))?;
		let from_it = self.loan.payments.iter();
		let from_it = from_it.filter(|paid| paid.on == on && paid.order >= payment.order);
		let from_it = Money::checked_sum(from_it.map(|paid| paid.principal))?;
		let rows = self.rows.iter().filter(|row| !its(row)).cloned();
		let before = LoanRow {
			id: None,
			date: on,
			amount: less(paid, from_it),
			adds: None,
			paid: true,
			waits: false,
		};
		let loan = LoanInterest {
			rows: rows.chain([before]).collect(),
			..self.loan.before(payment)
		};
		loan.still_added(on, loan.owed(on)?)
	}

	/// A payment in the first month that takes nothing is the one tracking
	/// started from (INT-11.1), so its interest is for the month before.
	fn in_first_month(&self, payment: &LoanPayment) -> Result<bool, CoreError> {
		Ok(payment.on < interest_day_from(self.loan.accrue_from, self.loan.day)?)
	}

	/// The days of a month a row for part of it covers, over all of them.
	pub(super) fn share(
		&self,
		figure: Money,
		due: CivilDate,
		through: CivilDate,
	) -> Result<Money, CoreError> {
		self.share_from(figure, due, (self.due_before(due)?, through))
	}

	pub(super) fn share_from(
		&self,
		figure: Money,
		due: CivilDate,
		(from, through): (CivilDate, CivilDate),
	) -> Result<Money, CoreError> {
		let days = days_between(from, day_after(through)?);
		let of = days_between(self.due_before(due)?, due);
		day_share(figure, days, of, self.loan.unit)
	}

	/// The first day after `from` that a fixed row ending after `end` holds, so
	/// nothing through `end` charges it.
	fn held_later(&self, end: CivilDate) -> Option<CivilDate> {
		self.fixed_after(end, |_| true).map(|days| days.from).min()
	}

	/// The days that the fixed rows `picks` picks of those ending after `end`
	/// hold.
	pub(super) fn fixed_after(
		&self,
		end: CivilDate,
		picks: impl Fn(&InterestPeriod) -> bool,
	) -> impl Iterator<Item = HeldDays> {
		let later = self
			.loan
			.periods
			.iter()
			.filter(move |period| period.end > end);
		let fixed = later.filter(|period| {
			self.loan.fixed.contains(&period.end) && Some(period.end) != self.ignored
		});
		let fixed = fixed.filter(move |period| picks(period));
		fixed.filter_map(|period| period.holds)
	}

	/// Whether a row that holds days from `held` has what an earlier payment left
	/// short.
	pub(super) fn short_is_held(&self, held: Option<CivilDate>) -> bool {
		held.zip(self.short_since)
			.is_some_and(|(held, since)| held <= since)
	}

	/// The interest of a daily loan's days from `from`, included, to `next`,
	/// excluded, or to the first one a row `held`, with what was `carried`.
	pub(super) fn built_until(
		&self,
		balances: &Balances,
		(from, carried): (CivilDate, Money),
		next: CivilDate,
		held: Option<CivilDate>,
	) -> Result<Money, CoreError> {
		let to = held.map_or(next, |held| held.min(next));
		let carried = if self.short_is_held(held) {
			Money::ZERO
		} else {
			carried
		};
		self.built_with(carried, balances, from, to)
	}

	/// What a span's period through `end` comes to, and what is covered then.
	pub(super) fn period(
		&self,
		balances: &Balances,
		end: CivilDate,
	) -> Result<(Money, Covered), CoreError> {
		match self.covered {
			Covered::Days { from, carried } => {
				let next = day_after(end)?;
				let held = self.held_later(end);
				Ok((
					self.built_until(balances, (from, carried), next, held)?,
					Covered::Days {
						from: next.max(from),
						carried: Money::ZERO,
					},
				))
			}
			Covered::Months {
				next, taken, owing, ..
			} => {
				let held = self.held_later(end);
				let without = |due: CivilDate, left: Money| -> Result<Money, CoreError> {
					let last = day_before(due)?.min(end);
					let from = held.map(|held| Ok(held.max(self.due_before(due)?)));
					match from.transpose()?.filter(|from| *from <= last) {
						Some(from) => {
							let month = self.month(balances, due)?;
							Ok(less(left, self.share_from(month, due, (from, last))?))
						}
						None => Ok(left),
					}
				};
				let months = self.months(balances, next, taken, end)?;
				let mut interest = if self.short_is_held(held) {
					Money::ZERO
				} else {
					owing
				};
				for (due, left) in &months {
					interest = more(interest, without(*due, *left)?);
				}
				let (mut due, mut taken, mut after) = (next, taken, None);
				if let Some((last, _)) = months.last() {
					due = self.due_after(*last)?;
					taken = Money::ZERO;
				}
				if end > self.due_before(due)? && self.loan.part_ends_on(end) {
					let share = self.share(self.month(balances, due)?, due, end)?;
					interest = more(interest, without(due, less(share, taken))?);
					taken = taken.max(share);
					after = Some(day_after(end)?);
				}
				Ok((
					self.loan.unit.round(interest),
					Covered::Months {
						next: due,
						taken,
						owing: Money::ZERO,
						after,
					},
				))
			}
		}
	}

	/// What is covered after a row that holds only `holds`. Days before those
	/// that nothing else holds are still owed (INT-4.2).
	pub(super) fn holding(&self, holds: HeldDays) -> Result<Covered, CoreError> {
		let HeldDays {
			from: held,
			through,
		} = holds;
		let stays = self.short_since.is_some_and(|since| since < held);
		match self.covered {
			Covered::Days { from, carried } => {
				let carried = if stays { carried } else { Money::ZERO };
				let gap = self.built(&self.balances, from, held.max(from))?;
				Ok(Covered::Days {
					from: day_after(through)?.max(from),
					carried: more(carried, gap),
				})
			}
			Covered::Months {
				next: mut due,
				mut taken,
				owing,
				mut after,
			} => {
				let mut owing = if stays { owing } else { Money::ZERO };
				loop {
					let first = self.due_before(due)?;
					if first > through {
						break;
					}
					let last = day_before(due)?;
					let begins = after.map_or(first, |after| after.max(first));
					let from_the_start = held <= begins;
					let days = (held.max(begins), through.min(last));
					let figure = self.month(&self.balances, due)?;
					let share = if days.0 > days.1 {
						Money::ZERO
					} else {
						self.share_from(figure, due, days)?
					};
					if through < last || !from_the_start && through == last {
						if from_the_start {
							after = Some(begins.max(day_after(through)?));
						}
						taken = more(taken, share);
						break;
					}
					if !from_the_start {
						owing = more(owing, less(less(figure, taken), share));
					}
					(due, taken, after) = (self.due_after(due)?, Money::ZERO, None);
				}
				Ok(Covered::Months {
					next: due,
					taken,
					owing,
					after,
				})
			}
		}
	}

	/// The days a fixed row that doesn't say holds. A month doesn't charge its
	/// own due date (INT-4.2), so one that ended on a day that isn't due now, and
	/// not with a stretch, charged through the day before.
	fn silently_holds(&self, end: CivilDate) -> Result<Option<HeldDays>, CoreError> {
		let ends = || self.loan.spans.iter().any(|span| span.until == Some(end));
		if ends() || interest_day_until(end, self.loan.day)? == end {
			return Ok(None);
		}
		let (from, through) = (self.counts_from()?, day_before(end)?);
		Ok((from <= through).then_some(HeldDays { from, through }))
	}

	fn add(&mut self, (start, end, state): Stretch) -> Result<(), CoreError> {
		let record = self.loan.periods.iter().find(|period| period.end == end);
		let own: Option<&TransactionId> = record.and_then(|period| period.transaction.as_ref());
		let kept = match record {
			Some(period) if period.is_settled(self.loan.accrue_from) => {
				let kept = self.loan.kept_figure(period)?;
				kept.map(|(figure, _)| figure)
			}
			_ => None,
		};
		let start = match record {
			Some(period) if kept.is_some() => start.min(period.start),
			_ => start,
		};
		let from = match self.covered {
			_ if kept.is_some() || end < self.loan.accrue_from => start,
			Covered::Days { from, .. } => from,
			Covered::Months { next, after, .. } => {
				let since = day_after(self.due_before(next)?)?;
				after.map_or(since, |after| after.max(since))
			}
		};
		let short = match self.covered {
			_ if kept.is_some() || end < self.loan.accrue_from => false,
			Covered::Days { carried: left, .. } | Covered::Months { owing: left, .. } => {
				left > Money::ZERO
			}
		};
		// INT-3.6: a row is never in the balance it is worked out from.
		let others = self.rows.iter();
		let others = others.filter(|row| own.is_none() || row.id.as_ref() != own);
		let (mut interest, covered) = if end < self.loan.accrue_from {
			// Counted before the loan's settings started over.
			(kept.unwrap_or(Money::ZERO), self.covered)
		} else if own.is_some() {
			let without = Balances::new(others, self.loan.added, &self.capitalizes)?;
			self.period(&without, end)?
		} else {
			self.period(&self.balances, end)?
		};
		let charges = less(interest, more(self.paid_ahead(), self.paid_of_kept(end)));
		let says = record.and_then(|period| period.holds);
		let fixed = if !self.loan.fixed.contains(&end) {
			None
		} else if says.is_none() && end >= self.loan.accrue_from {
			self.silently_holds(end)?
		} else {
			says
		};
		let owes = if end < self.loan.accrue_from {
			Vec::new()
		} else {
			let owes = self.owes_from_before(end, charges, own)?;
			let is_new = self.is_for_new_money(end, own, fixed)?;
			let owes = owes.into_iter().zip(is_new);
			owes.map(|(owes, is_new)| (!is_new).then_some(owes))
				.collect()
		};
		let holds = if kept.is_some() || end < self.loan.accrue_from {
			says
		} else {
			fixed.map_or_else(
				|| self.held_days(covered, end).map(Some),
				|days| Ok(Some(days)),
			)?
		};
		let since = self.counts_from()?;
		match fixed.filter(|_| end >= self.loan.accrue_from) {
			Some(days) => {
				self.give_back(self.has_period(end), charges, owes);
				self.covered = self.holding(days)?;
				interest = less(interest, *self.left_short());
				let unpaid = less(interest, self.paid_of_kept(end));
				let paid = self.prepaid.min(unpaid);
				self.prepaid = less(self.prepaid, paid);
				let shown = self.has_period(end).unwrap_or(Money::ZERO);
				if paid > shown {
					self.so_far.in_place.insert(end, less(paid, shown));
				}
				self.put_back = None;
				self.keep_short_since(self.short_since, since);
			}
			None if end >= self.loan.accrue_from => {
				let built = interest;
				interest = less(built, self.paid_ahead());
				self.prepaid = less(self.prepaid, less(built, self.ahead));
				self.ahead = less(self.ahead, built);
				self.covered = covered;
				interest = self.give_period(end, state, interest, owes);
				self.keep_short_since(self.short_since, end);
			}
			None => {}
		}
		let interest = kept.unwrap_or(interest);
		// A row that stays has every one of its days.
		let held = self.held_later(end).is_some_and(|held| held <= from);
		if held && record.is_none() && interest == Money::ZERO {
			return Ok(());
		}
		self.push(Tile {
			from: from.min(start),
			short,
			start,
			end,
			interest,
			state,
			holds,
			paid: Money::ZERO,
			unpaid: None,
		})
	}

	/// Goes on as if an entry that isn't added yet were.
	pub(super) fn push(&mut self, tile: Tile) -> Result<(), CoreError> {
		if tile.state.open() && tile.interest > Money::ZERO {
			self.rows.push(self.row_of(&tile)?);
			self.count_rows()?;
		}
		self.tiles.push(tile);
		if self.is_paid_off {
			self.use_lower(self.tiles.len() - 1)?;
		}
		Ok(())
	}

	pub(super) fn count_rows(&mut self) -> Result<(), CoreError> {
		self.balances = Balances::new(self.rows.iter(), self.loan.added, &self.capitalizes)?;
		Ok(())
	}

	/// The row an entry would be.
	pub(super) fn row_of(&self, tile: &Tile) -> Result<LoanRow, CoreError> {
		let mut figures = self.loan.figures.iter();
		let figure = tile.unpaid.as_ref();
		let figure = figure.and_then(|id| figures.find(|figure| &figure.id == id));
		Ok(LoanRow {
			id: None,
			date: tile.end,
			amount: tile.interest.checked_neg()?,
			adds: Some(
				figure.map_or(Adds::Period(tile.end), |figure| Adds::Unpaid {
					figure: figure.id.clone(),
					after: figure.follows_payments(tile.end),
				}),
			),
			paid: false,
			waits: self.was(tile).is_none(),
		})
	}

	pub(super) fn unpaid(&self, today: CivilDate) -> Result<Unpaid, CoreError> {
		let typed = self.typed_due();
		match self.covered {
			Covered::Days { from, carried } => Ok(Unpaid {
				interest: less(
					self.built_with(more(carried, typed), &self.balances, from, today)?,
					self.paid_ahead(),
				),
				months: 0,
			}),
			Covered::Months {
				next,
				taken,
				owing,
				after,
			} => {
				let owing = more(owing, typed);
				let months = self.months(&self.balances, next, taken, today)?;
				let due = months.iter().fold(owing, |all, (_, left)| more(all, *left));
				let (from, coming) = match months.last() {
					Some((last, _)) => (*last, self.due_after(*last)?),
					None => {
						let before = self.due_before(next)?;
						(after.map_or(before, |after| after.max(before)), next)
					}
				};
				let rate = RateHistory::flat(self.month_rate(coming)?.unwrap_or(0));
				let interest = self.built_at(due, &rate, &self.balances, from, today)?;
				Ok(Unpaid {
					interest: less(interest, self.paid_ahead()),
					months: u32::try_from(months.len()).unwrap_or(u32::MAX),
				})
			}
		}
	}
}

/// Whether `left` is at least half of what a month needs.
fn half_of(left: Money, needs: Money) -> bool {
	i128::from(left.minor()) * 2 >= i128::from(needs.minor())
}
