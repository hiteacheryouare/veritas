use std::collections::BTreeSet;

use veritas_domain::{
	Built, CivilDate, CoreError, DaysInYear, HeldDays, InterestPeriod, LoanMethod, Money,
	PeriodStatus, RateHistory, ScheduleId, TransactionId, day_after, day_before, days_between,
	interest_day_from, interest_day_until, month_interest,
};

use super::{LoanInterest, LoanPayment, Unpaid, ahead_of, day_share, month_rated_on};
use crate::interest::periods::{Stretch, Tile, TileState};
use crate::interest::{Balances, LoanRow};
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
	loan: &'a LoanInterest,
	capitalizes: BTreeSet<CivilDate>,
	/// The rows, and those of the periods still to be booked.
	rows: Vec<LoanRow>,
	pub(super) balances: Balances,
	pub(super) covered: Covered,
	/// The first day any of what is carried or owing is for, when there is some.
	short_since: Option<CivilDate>,
	/// How much of what is carried or owing the person typed. It is for no days,
	/// so a row that stays has only what its record says it took.
	typed: Money,
	/// What payments made inside a stretch paid of the interest that is in no
	/// row yet (INT-4.1h). The next rows are that much less.
	pub(super) ahead: Money,
	/// What had built by the last payment looked at and is in no row before it.
	/// A daily loan's row across that day has this much from before it.
	running: Option<Money>,
	paid: BTreeSet<(&'a ScheduleId, CivilDate)>,
	pub(super) tiles: Vec<Tile>,
}

impl LoanInterest {
	pub(super) fn steps(
		&self,
		on: CivilDate,
		closed: CivilDate,
		left: Option<(CivilDate, Money)>,
		through: Through,
	) -> Result<Walk<'_>, CoreError> {
		// It goes with the payment it was about.
		let left = left.filter(|(day, _)| self.paid_on(*day));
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
			typed: Money::ZERO,
			ahead: Money::ZERO,
			running: None,
			paid: BTreeSet::new(),
			tiles: Vec::new(),
		};
		walk.leave_out_included()?;
		let mut periods = self.periods_before(closed)?.into_iter().peekable();
		let about = left.filter(|(day, _)| !self.after_start(*day));
		let last = about.map(|(day, _)| day).or(self.last_paid);
		let last = last.or(self.paid_on_start());
		while let Some(period) = periods.next_if(|period| walk.begins_before_start(period, last)) {
			walk.add(period)?;
		}
		let at_start = self.owing_at_start(&walk, left)?;
		let until = (through == Through::Payment).then_some(on);
		let taken = |day| self.taken_after(day, until);
		let taken_at_start = match about {
			Some((day, _)) => taken(day)?,
			None => {
				// What rows took after a later figure's payment was of that one.
				let later = self.left_unpaid.map(|(day, _)| day);
				let later = later.filter(|day| self.after_start(*day) && self.paid_on(*day));
				let until = [until, later].into_iter().flatten().min();
				self.taken_after(self.starts_from(), until)?
			}
		};
		walk.owe(less(at_start, taken_at_start));
		let mut left = left.filter(|(day, _)| self.after_start(*day));
		for payment in self.payments_through(on) {
			if let Some((day, amount)) = left.take_if(|(day, _)| *day < payment.on) {
				while let Some(period) = periods.next_if(|period| walk.begins_by(period, day)) {
					walk.add(period)?;
				}
				walk.leave(day, amount, taken(day)?)?;
			}
			while let Some(period) = periods.next_if(|(_, end, _)| *end < payment.on) {
				walk.add(period)?;
			}
			if self.pays_inside(payment) {
				walk.pay_inside(payment)?;
			} else {
				walk.pay(payment)?;
			}
		}
		if let Some((day, amount)) = left {
			while let Some(period) = periods.next_if(|period| walk.begins_by(period, day)) {
				walk.add(period)?;
			}
			walk.leave(day, amount, taken(day)?)?;
		}
		if through == Through::Payment && self.method != LoanMethod::Monthly {
			while let Some(period) = periods.next_if(|(_, end, _)| *end < on) {
				walk.add(period)?;
			}
			let left = walk.unpaid_before(on)?;
			walk.running = (walk.ahead > Money::ZERO).then_some(left);
		}
		while let Some(period) = periods.next_if(|period| match through {
			Through::Today => true,
			Through::Payment => walk.begins_by(period, on),
		}) {
			walk.add(period)?;
		}
		Ok(walk)
	}
}

/// Which periods a walk goes on to after its last payment.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Through {
	Today,
	/// Only those that began before that payment or ended by it.
	Payment,
}

impl<'a> Walk<'a> {
	/// The first day whose interest nothing holds, but for what is carried or
	/// owing.
	fn counts_from(&self) -> Result<CivilDate, CoreError> {
		match self.covered {
			Covered::Days { from, .. } => Ok(from),
			Covered::Months { next, after, .. } => {
				let before = self.due_before(next)?;
				Ok(after.map_or(before, |after| after.max(before)))
			}
		}
	}

	/// Whether a period has days before `day` or ended by it. A monthly loan's
	/// month is charged whole on its due date, so one due later has none.
	fn begins_by(&self, (start, end, _): &Stretch, day: CivilDate) -> bool {
		let mut records = self.loan.periods.iter();
		let says = records
			.find(|period| period.end == *end)
			.filter(|period| {
				self.loan.fixed.contains(end) || period.is_settled(self.loan.accrue_from)
			})
			.and_then(|period| period.holds);
		if *end <= day || !self.loan.counts_days(*end, says) {
			return *end <= day;
		}
		self.counts_from().is_ok_and(|from| {
			let from = from.min(*start);
			says.map_or(from, |days| days.from.min(from)) < day
		})
	}

	/// Whether a period takes nothing of what was unpaid at the start: it ended
	/// before that, or has days before the payment on `last` or its date.
	fn begins_before_start(&self, period: &Stretch, last: Option<CivilDate>) -> bool {
		let before = self.loan.last_paid.is_none() && period.1 < self.loan.accrue_from;
		before || last.is_some_and(|last| self.begins_by(period, last))
	}

	/// The interest already added at the start. A loan never paid has only what
	/// was added before it.
	pub(super) fn added_by_start(&self) -> Result<Money, CoreError> {
		match self.loan.last_paid {
			Some(paid) => self.added_by(paid),
			None => Ok(self.balances.uncovered(day_before(self.loan.accrue_from)?)),
		}
	}

	/// The interest added or waiting that no payment through `day` covered, with
	/// only the days before `day` of a daily loan's row across it or on it
	/// (INT-11.1).
	pub(super) fn added_by(&self, day: CivilDate) -> Result<Money, CoreError> {
		let added = self.balances.uncovered(day);
		let holds = |tile: &Tile| {
			tile.holds.unwrap_or(HeldDays {
				from: tile.from,
				through: tile.end,
			})
		};
		let across = |tile: &&Tile| {
			self.loan.counts_days(tile.end, tile.holds)
				&& holds(tile).from <= day
				&& holds(tile).through >= day
		};
		let Some(tile) = self.tiles.iter().find(across) else {
			return Ok(added);
		};
		let mut records = self.loan.periods.iter();
		let record = records.find(|period| period.end == tile.end);
		let own = record.and_then(|period| period.transaction.as_ref());
		let mut rows = self.rows.iter().filter(|row| row.added);
		let row = rows.find(|row| match own {
			Some(own) => row.id.as_ref() == Some(own),
			None => row.id.is_none() && row.date == tile.end,
		});
		let Some(row) = row else {
			return Ok(added);
		};
		let figure = row.amount.checked_neg()?;
		let days = holds(tile);
		let running = self
			.running
			.filter(|_| !self.loan.fixed.contains(&tile.end));
		let ours = record.is_none_or(|period| {
			period.transaction.is_none() || period.computed == Some(row.amount)
		});
		let earlier = self.loan.periods.iter().filter(|one| one.end < tile.end);
		let earlier: Vec<HeldDays> = earlier.map(InterestPeriod::days).collect();
		let until = HeldDays {
			through: day_before(day)?,
			..days
		};
		let whole = days.without(&earlier)?.max(1);
		let took = if days.from < day {
			self.loan.took_in(tile).min(figure).max(Money::ZERO)
		} else {
			Money::ZERO
		};
		let built = less(figure, took);
		let share = day_share(built, until.without(&earlier)?, whole, self.loan.unit)?;
		let since = HeldDays { from: day, ..days };
		let alone = since.without(&earlier)? == since.without(&[])?;
		// What a payment left unpaid is for days before it, whatever share of the
		// row's days those are.
		let charged = self.charged(days)?;
		let paid_inside =
			charged.is_some_and(|charged| less(charged, built) > self.loan.unit.times(1));
		let its_own = ours && (tile.short && charged != Some(built) || paid_inside);
		let before = match self.charged(since)?.filter(|_| its_own && alone) {
			_ if running.is_some() => running.unwrap_or_default(),
			Some(after) if days.from < day => less(figure, after),
			_ => more(took, share),
		};
		Ok(if row.date <= day {
			less(added, less(figure, before))
		} else {
			more(added, before)
		})
	}

	/// The interest of some days by themselves, when they are in one month of a
	/// monthly loan.
	fn charged(&self, days: HeldDays) -> Result<Option<Money>, CoreError> {
		let HeldDays { from, through } = days;
		if self.loan.method != LoanMethod::Monthly {
			let built = self.built(&self.balances, from, day_after(through)?)?;
			return Ok(Some(built));
		}
		let due = interest_day_from(day_after(through)?, self.loan.day)?;
		if from < self.due_before(due)? {
			return Ok(None);
		}
		let month = self.month(&self.balances, due)?;
		Ok(Some(self.share_from(month, due, (from, through))?))
	}

	/// After a step that began at `from`, with some short since `was`.
	fn keep_short_since(&mut self, was: Option<CivilDate>, from: CivilDate) {
		let (Covered::Days { carried: left, .. } | Covered::Months { owing: left, .. }) =
			self.covered;
		self.short_since = (left > self.typed).then(|| was.map_or(from, |was| was.min(from)));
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
		Ok(HeldDays {
			from: from.min(through),
			through,
		})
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
	fn month(&self, balances: &Balances, due: CivilDate) -> Result<Money, CoreError> {
		let rate = self.month_rate(due)?.unwrap_or(0);
		let base = balances.base(self.due_before(due)?);
		month_interest(base, rate, self.loan.unit)
	}

	fn month_rate(&self, due: CivilDate) -> Result<Option<i64>, CoreError> {
		let rates = &self.loan.rates;
		let on = month_rated_on(due, self.loan.day, |day| rates.on(day), &self.loan.spans)?;
		Ok(rates.on(on))
	}

	fn due_before(&self, due: CivilDate) -> Result<CivilDate, CoreError> {
		interest_day_until(day_before(due)?, self.loan.day)
	}

	fn due_after(&self, due: CivilDate) -> Result<CivilDate, CoreError> {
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
		if payment.dates.is_empty() {
			let looks = owing == Money::ZERO && next < ahead_of(payment.on);
			if next > payment.on && looks {
				return Ok(Some(next));
			}
		}
		for date in &payment.dates {
			let mut reach = Some(day_after(date.date)?);
			if next > date.date {
				let first = payment
					.bill
					.as_ref()
					.is_none_or(|bill| !self.paid.contains(&(bill, date.date)));
				reach = date.ahead.filter(|_| first);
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

	/// The interest in no row that a payment inside a stretch can pay: every day
	/// before it, or a monthly loan's months due and the one under way.
	pub(super) fn unpaid_before(&self, on: CivilDate) -> Result<Money, CoreError> {
		let built = match self.covered {
			Covered::Days { .. } => self.period(&self.balances, day_before(on)?)?.0,
			Covered::Months { next, owing, .. } => match self.under_way(next, on)? {
				Some(due) => self.period(&self.balances, due)?.0,
				None => owing,
			},
		};
		Ok(less(built, self.ahead))
	}

	/// The due date of the month that has the day before `on` in it. `None` when
	/// `next` is after that.
	fn under_way(&self, next: CivilDate, on: CivilDate) -> Result<Option<CivilDate>, CoreError> {
		let due = interest_day_from(on, self.loan.day)?;
		Ok((next <= due).then_some(due))
	}

	/// Counts a payment of interest inside a stretch (INT-4.1h). What is beyond
	/// the interest built before it pays nothing.
	fn pay_inside(&mut self, payment: &LoanPayment) -> Result<(), CoreError> {
		let settles = self.loan.pays_off(payment.on)?;
		if settles {
			self.drop_waiting(payment.on)?;
		}
		let left = self.unpaid_before(payment.on)?;
		let monthly = matches!(self.covered, Covered::Months { .. });
		if !settles {
			self.may_be_paid(payment, less(payment.interest, left));
		}
		if !settles && (monthly || payment.interest < left) {
			self.ahead = more(self.ahead, payment.interest.min(left));
			return Ok(());
		}
		let covered = match self.covered {
			Covered::Days { from, .. } => Covered::Days {
				from: from.max(payment.on),
				carried: Money::ZERO,
			},
			Covered::Months {
				next, taken, after, ..
			} => match self.under_way(next, payment.on)? {
				Some(due) => Covered::Months {
					next: self.due_after(due)?,
					taken: Money::ZERO,
					owing: Money::ZERO,
					after: None,
				},
				None => Covered::Months {
					next,
					taken,
					owing: Money::ZERO,
					after,
				},
			},
		};
		self.covered = covered;
		(self.short_since, self.typed, self.ahead) = (None, Money::ZERO, Money::ZERO);
		Ok(())
	}

	/// What a payment has above the interest built before it may be for entries
	/// that wait, the last of them first.
	fn may_be_paid(&mut self, payment: &LoanPayment, above: Money) {
		let mut above = above;
		for tile in self.tiles.iter_mut().rev() {
			if tile.state == TileState::Held && tile.end < payment.on {
				let paid = above.min(less(tile.interest, tile.paid));
				tile.paid = more(tile.paid, paid);
				above = less(above, paid);
			}
		}
	}

	/// Leaves out the entries before a payoff that aren't in the balance yet.
	fn drop_waiting(&mut self, before: CivilDate) -> Result<(), CoreError> {
		for tile in &mut self.tiles {
			if tile.state.open() && tile.end < before {
				(tile.interest, tile.paid) = (Money::ZERO, Money::ZERO);
			}
		}
		let waits = |row: &LoanRow| row.added && row.id.is_none() && row.date < before;
		self.rows.retain(|row| !waits(row));
		self.balances = Balances::new(self.rows.iter(), self.loan.added, &self.capitalizes)?;
		Ok(())
	}

	/// Takes what was paid inside a stretch, and is in no row, off what is
	/// carried or owing and then the month under way.
	fn count_ahead(&mut self) {
		let ahead = std::mem::replace(&mut self.ahead, Money::ZERO);
		match &mut self.covered {
			Covered::Days { carried, .. } => *carried = less(*carried, ahead),
			Covered::Months { owing, taken, .. } => {
				*taken = more(*taken, less(ahead, *owing));
				*owing = less(*owing, ahead);
			}
		}
	}

	pub(super) fn due(&self, payment: &LoanPayment) -> Result<Money, CoreError> {
		let due = match self.covered {
			Covered::Days { from, carried } => {
				self.built_with(carried, &self.balances, from, payment.on)?
			}
			Covered::Months {
				next, taken, owing, ..
			} => {
				let months = match self.looks_to(payment, next, owing)? {
					Some(last) => self.months(&self.balances, next, taken, last)?,
					None => Vec::new(),
				};
				let due = months.iter().fold(owing, |all, (_, left)| more(all, *left));
				self.loan.unit.round(due)
			}
		};
		Ok(less(due, self.ahead))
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
		let months = self.months(&self.balances, next, taken, payment.settles_to())?;
		let due = months.iter().fold(owing, |all, (_, left)| more(all, *left));
		Ok(less(due, self.ahead))
	}

	/// Owes a figure the person typed, which gives no days to the row that takes
	/// it (INT-11).
	fn owe(&mut self, amount: Money) {
		let (Covered::Days { carried: left, .. } | Covered::Months { owing: left, .. }) =
			&mut self.covered;
		*left = Money::ZERO;
		(self.short_since, self.typed, self.ahead) = (None, Money::ZERO, Money::ZERO);
		self.carry(amount);
	}

	fn carry(&mut self, amount: Money) {
		let (Covered::Days { carried: left, .. } | Covered::Months { owing: left, .. }) =
			&mut self.covered;
		*left = more(*left, amount);
		self.typed = more(self.typed, amount);
	}

	/// Leaves `all` unpaid at the end of a day, whatever was worked out. What is
	/// in the balance already isn't owed again, and neither is what later rows
	/// have `taken`.
	fn leave(&mut self, day: CivilDate, all: Money, taken: Money) -> Result<(), CoreError> {
		let amount = less(all, self.added_by(day)?);
		self.covered = match self.covered {
			// The period under way charges these days once it ends.
			Covered::Days { from, carried } if from < day && self.loan.span_on(day).is_some() => {
				let built = more(carried, self.built(&self.balances, from, day)?);
				let built = less(built, self.ahead);
				self.carry(less(less(amount, built), taken));
				return Ok(());
			}
			Covered::Days { from, .. } => Covered::Days {
				from: from.max(day),
				carried: Money::ZERO,
			},
			months @ Covered::Months { next, .. } if next > day => months,
			Covered::Months { .. } => Covered::Months {
				next: interest_day_from(day_after(day)?, self.loan.day)?,
				taken: Money::ZERO,
				owing: Money::ZERO,
				after: None,
			},
		};
		self.owe(less(amount, taken));
		Ok(())
	}

	/// A date that takes a month still ahead of the payment is paid as a payment
	/// of its own, so part of one counts toward its month.
	fn pay(&mut self, payment: &'a LoanPayment) -> Result<(), CoreError> {
		self.count_ahead();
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

	/// `part` is what of `whole` is on some of its dates, and `further` when
	/// earlier ones came before it.
	fn pay_dates(
		&mut self,
		whole: &'a LoanPayment,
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
				self.typed = Money::ZERO;
			}
			Covered::Months { .. } if !nothing && !(further && interest <= Money::ZERO) => {
				self.settle(payment, due, further)?;
				self.typed = Money::ZERO;
			}
			Covered::Days { .. } | Covered::Months { .. } => {}
		}
		if !nothing {
			self.keep_short_since(was, from);
		}
		if let Some(bill) = &whole.bill {
			self.paid
				.extend(payment.dates.iter().map(|of| (bill, of.date)));
		}
		Ok(())
	}

	/// Works out which months a payment covers (INT-4.2).
	fn settle(
		&mut self,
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
				if !oldest && !half_of(left, needs) {
					break;
				}
				oldest = false;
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
		let prepays = ahead && self.loan.prepays(payment)?;
		while prepays && left > Money::ZERO {
			let taken = if covered == next { taken } else { Money::ZERO };
			let needs = less(self.month(&self.balances, covered)?, taken);
			if needs == Money::ZERO || !half_of(left, needs) {
				break;
			}
			left = less(left, needs);
			covered = self.due_after(covered)?;
		}
		let same = covered == next;
		self.covered = Covered::Months {
			next: covered,
			taken: if same { taken } else { Money::ZERO },
			owing: if principal > Money::ZERO {
				Money::ZERO
			} else {
				less(due, interest)
			},
			after: after.filter(|_| same),
		};
		Ok(())
	}

	/// A payment in the first month that takes nothing is the one tracking
	/// started from (INT-11.1), so its interest is for the month before.
	fn in_first_month(&self, payment: &LoanPayment) -> Result<bool, CoreError> {
		Ok(payment.on < interest_day_from(self.loan.accrue_from, self.loan.day)?)
	}

	/// The days of a month a row for part of it covers, over all of them.
	fn share(&self, figure: Money, due: CivilDate, through: CivilDate) -> Result<Money, CoreError> {
		self.share_from(figure, due, (self.due_before(due)?, through))
	}

	fn share_from(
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
		let later = self.loan.periods.iter().filter(|period| period.end > end);
		let fixed = later.filter(|period| self.loan.fixed.contains(&period.end));
		fixed.filter_map(|period| Some(period.holds?.from)).min()
	}

	/// Whether a row that holds days from `held` has what an earlier payment left
	/// short. A figure the person typed is for no days, so no row holds it.
	fn short_is_held(&self, held: Option<CivilDate>) -> bool {
		held.zip(self.short_since)
			.is_some_and(|(held, since)| held <= since)
	}

	/// What a span's period through `end` comes to, and what is covered then.
	fn period(&self, balances: &Balances, end: CivilDate) -> Result<(Money, Covered), CoreError> {
		match self.covered {
			Covered::Days { from, carried } => {
				let next = day_after(end)?;
				let held = self.held_later(end);
				let to = held.map_or(next, |held| held.min(next));
				let carried = if self.short_is_held(held) {
					self.typed
				} else {
					carried
				};
				Ok((
					self.built_with(carried, balances, from, to)?,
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
					self.typed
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
	fn holding(&self, holds: HeldDays) -> Result<Covered, CoreError> {
		let HeldDays {
			from: held,
			through,
		} = holds;
		let stays = self.short_since.is_some_and(|since| since < held);
		match self.covered {
			Covered::Days { from, carried } => {
				let carried = if stays { carried } else { self.typed };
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
				let mut owing = if stays { owing } else { self.typed };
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

	/// What a period came to when it was added or left waiting. `None` when
	/// nothing says.
	fn recorded(&self, period: &InterestPeriod) -> Result<Option<Money>, CoreError> {
		let own = period.transaction.as_ref();
		let mut rows = self.loan.rows.iter();
		let row = own.and_then(|own| rows.find(|row| row.id.as_ref() == Some(own)));
		let waiting = period
			.computed
			.filter(|_| period.status == PeriodStatus::Held);
		let figure = row.map(|row| row.amount).or(waiting);
		figure.map(Money::checked_neg).transpose()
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
			Some(period) if period.is_settled(self.loan.accrue_from) => self.recorded(period)?,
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
		let (mut interest, covered) = match own {
			// Counted before the loan's settings started over.
			_ if end < self.loan.accrue_from => (kept.unwrap_or(Money::ZERO), self.covered),
			// INT-3.6: a row is never in the balance it is worked out from.
			Some(own) => {
				let others = self.rows.iter().filter(|row| row.id.as_ref() != Some(own));
				let without = Balances::new(others, self.loan.added, &self.capitalizes)?;
				self.period(&without, end)?
			}
			None => self.period(&self.balances, end)?,
		};
		let says = record.and_then(|period| period.holds);
		let fixed = if !self.loan.fixed.contains(&end) {
			None
		} else if says.is_none() && end >= self.loan.accrue_from {
			self.silently_holds(end)?
		} else {
			says
		};
		let holds = if kept.is_some() || end < self.loan.accrue_from {
			says
		} else {
			fixed.map_or_else(
				|| self.held_days(covered, end).map(Some),
				|days| Ok(Some(days)),
			)?
		};
		let mut took = record
			.and_then(|period| period.took_unpaid)
			.unwrap_or(Money::ZERO);
		let since = self.counts_from()?;
		match fixed.filter(|_| end >= self.loan.accrue_from) {
			Some(days) => {
				self.covered = self.holding(days)?;
				let (Covered::Days { carried: left, .. } | Covered::Months { owing: left, .. }) =
					self.covered;
				interest = more(less(interest, left), took);
				self.keep_short_since(self.short_since, since);
			}
			None if end >= self.loan.accrue_from => {
				let typed = std::mem::replace(&mut self.typed, Money::ZERO);
				let built = interest;
				interest = less(built, self.ahead);
				self.ahead = less(self.ahead, built);
				took = typed.min(interest);
				self.covered = covered;
				// What the row being worked out again took passes the others by.
				let booked = record.is_some_and(|period| period.status == PeriodStatus::Booked);
				if let Some((again, its)) = self.loan.again.filter(|_| booked)
					&& again != end
				{
					self.carry(typed.min(its));
				}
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
		if state.open() && interest > Money::ZERO {
			self.rows.push(LoanRow {
				id: None,
				date: end,
				amount: interest.checked_neg()?,
				added: true,
				paid: false,
			});
			self.balances = Balances::new(self.rows.iter(), self.loan.added, &self.capitalizes)?;
		}
		self.tiles.push(Tile {
			from: from.min(start),
			short,
			start,
			end,
			interest,
			state,
			holds,
			took,
			paid: Money::ZERO,
		});
		Ok(())
	}

	pub(super) fn unpaid(&self, today: CivilDate) -> Result<Unpaid, CoreError> {
		match self.covered {
			Covered::Days { from, carried } => Ok(Unpaid {
				interest: less(
					self.built_with(carried, &self.balances, from, today)?,
					self.ahead,
				),
				months: 0,
			}),
			Covered::Months {
				next,
				taken,
				owing,
				after,
			} => {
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
					interest: less(interest, self.ahead),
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
