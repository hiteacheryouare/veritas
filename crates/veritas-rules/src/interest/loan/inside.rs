use std::collections::BTreeSet;

use veritas_domain::{
	CivilDate, CoreError, HeldDays, InterestPeriod, LoanMethod, Money, PeriodStatus, day_after,
	day_before, interest_day_from,
};

use super::LoanPayment;
use super::typed::Figure;
use super::walk::{Covered, Walk};
use crate::interest::periods::{Tile, TileState};
use crate::interest::{Adds, Balances, LoanRow};
use crate::split::{less, more};

/// Payments while a loan's interest is added to its balance, and those that pay
/// a loan off (INT-4.1h).
impl<'a> Walk<'a> {
	/// Counts the payments of one day.
	pub(super) fn pay_day(&mut self, paid: &[&'a LoanPayment]) -> Result<(), CoreError> {
		let Some(on) = paid.first().map(|paid| paid.on) else {
			return Ok(());
		};
		let inside = self.loan.span_on(on).is_some();
		let left = self.left_after(on)?;
		let pays_off = left <= 0;
		if pays_off {
			self.pay_off(on, left, paid)?;
		}
		for payment in paid {
			if inside {
				if !pays_off && self.loan.pays_inside(payment) {
					self.pay_inside(payment)?;
				}
			} else if self.loan.counts(payment) {
				self.pay(payment)?;
			} else {
				self.pay_only_typed(payment.interest, payment.principal);
			}
		}
		Ok(())
	}

	/// What is left of the balance once a day's payments are made, below 0 when
	/// they are more than it. Rows of ours dated from then on, and those that
	/// aren't in the balance yet, don't count. A row that stays as it is does,
	/// unless more was borrowed before it.
	pub(super) fn left_after(&self, on: CivilDate) -> Result<i128, CoreError> {
		let mut left = i128::from(self.balances.balance(on));
		let borrowed = self
			.rows
			.iter()
			.filter(|row| row.adds.is_none() && row.amount.is_negative() && row.date > on);
		let borrowed = borrowed.map(|row| row.date).min();
		for row in self.rows.iter().filter(|row| row.adds.is_some()) {
			let size = i128::from(row.amount.checked_neg()?.minor());
			let stays = row.id.as_ref().is_some_and(|id| self.kept.contains(id));
			if row.date > on {
				if stays && borrowed.is_none_or(|borrowed| borrowed > row.date) {
					left += size;
				}
			} else if row.waits || row.date == on && !stays {
				left -= size;
			}
		}
		Ok(left)
	}

	/// What the payments of a day take off the balance.
	fn paid_on(&self, on: CivilDate) -> i128 {
		let paid = self.rows.iter().filter(|row| row.paid && row.date == on);
		paid.map(|row| i128::from(row.amount.minor())).sum()
	}

	/// Settles the interest a payoff has some of, and gives the rows it would
	/// leave below 0 back what its principal already paid. One that finds the
	/// balance at 0 can have paid only the interest it settles.
	fn pay_off(
		&mut self,
		on: CivilDate,
		left: i128,
		paid: &[&'a LoanPayment],
	) -> Result<(), CoreError> {
		let inside = self.loan.span_on(on).is_some();
		let interest = Money::checked_sum(paid.iter().map(|paid| paid.interest))?;
		let settles = interest > Money::ZERO;
		let open = if inside {
			self.open_before(on)?
		} else {
			self.due(paid[0])?
		};
		let charged = if inside && !settles {
			open
		} else {
			Money::ZERO
		};
		let unpaid = self.tiles.iter().filter(|tile| self.is_open(tile));
		let unpaid = unpaid.map(|tile| less(tile.interest, tile.paid));
		let settled = if settles {
			less(unpaid.fold(open, more), interest)
		} else {
			Money::ZERO
		};
		let past = i64::try_from(-left).map_err(|_| CoreError::Overflow)?;
		let mut short = less(Money::from_minor(past), more(charged, self.typed_from(on)));
		let mut before = Money::ZERO;
		if left + self.paid_on(on) <= 0 {
			short = short.min(settled);
			before = self.back;
		}
		let room = self.room_from(on, charged)?;
		self.back = more(before, short).min(room);
		if !settles {
			return Ok(());
		}
		let rest = less(short, less(self.back, before));
		for at in 0..self.tiles.len() {
			let tile = &self.tiles[at];
			if let Some(was) = self.was(tile) {
				self.tiles[at].interest = tile.interest.min(self.loan.unit.round(was));
			}
		}
		let left = self.settle_open(rest.min(settled))?;
		if inside {
			self.put_back = Some(left.min(open));
			self.cover_to(on)?;
		}
		Ok(())
	}

	/// Whether an entry isn't in the balance yet.
	fn is_open(&self, tile: &Tile) -> bool {
		tile.state.open() && self.was(tile).is_none()
	}

	/// What our own row for a period or a figure comes to in the balance now, or
	/// did before a save took it out to work it out again.
	pub(super) fn was(&self, tile: &Tile) -> Option<Money> {
		match &tile.unpaid {
			Some(id) => {
				let mut figures = self.loan.figures.iter();
				self.was_typed(figures.find(|figure| &figure.id == id)?)
			}
			None => self.was_period(tile.end),
		}
	}

	fn was_period(&self, end: CivilDate) -> Option<Money> {
		let booked = |row: &&LoanRow| row.id.is_some() && row.adds == Some(Adds::Period(end));
		let booked = self.rows.iter().find(booked);
		let booked = booked.filter(|_| !self.loan.fixed.contains(&end));
		let booked = booked.and_then(|row| row.amount.checked_abs().ok());
		booked.or(self.loan.before.periods.get(&end).copied())
	}

	/// Our own typed entries dated from a day on that its payments don't change.
	fn typed_from(&self, on: CivilDate) -> Money {
		let entered = self
			.tiles
			.iter()
			.filter(|tile| tile.unpaid.is_some() && tile.end == on && self.was(tile).is_some());
		let entered = entered.map(|tile| tile.interest);
		let later = |figure: &&Figure| {
			figure.day >= on
				&& figure.follows_payments(figure.day)
				&& self.loan.span_on(figure.day).is_some()
		};
		let later = self.loan.figures.iter().filter(later);
		let later = later.filter_map(|figure| self.was_typed(figure));
		entered.chain(later).fold(Money::ZERO, more)
	}

	/// How much our own rows dated from a day on can be given back, up to what
	/// each comes to in the balance now. The first of them still has `charged`.
	fn room_from(&self, on: CivilDate, charged: Money) -> Result<Money, CoreError> {
		let recorded = self.loan.periods.iter().map(|period| period.end);
		let aside = self.loan.before.periods.keys().copied();
		let ends: BTreeSet<CivilDate> = recorded.chain(aside).filter(|end| *end >= on).collect();
		let mut charged = charged;
		let mut room = self.was_pending();
		for end in ends {
			let is_next = interest_day_from(on, self.loan.day)? >= end;
			let charges = std::mem::replace(&mut charged, Money::ZERO);
			if let Some(was) = self.was_period(end) {
				let has = if is_next { charges } else { Money::ZERO };
				room = more(room, less(was, has));
			}
		}
		Ok(room)
	}

	/// Leaves out the entries before a payoff that aren't in the balance yet, but
	/// for `back`, the oldest first. Returns what is left of that.
	fn settle_open(&mut self, back: Money) -> Result<Money, CoreError> {
		let mut back = back;
		for at in 0..self.tiles.len() {
			if self.is_open(&self.tiles[at]) {
				let tile = &mut self.tiles[at];
				(tile.interest, tile.paid) = (tile.interest.min(back), Money::ZERO);
				back = less(back, tile.interest);
			}
		}
		self.rows
			.retain(|row| row.id.is_some() || row.adds.is_none());
		let open = self.tiles.iter().filter(|tile| tile.state.open());
		let open = open.filter(|tile| tile.interest > Money::ZERO);
		let open = open.map(|tile| self.row_of(tile));
		let open = open.collect::<Result<Vec<_>, _>>()?;
		self.rows.extend(open);
		self.count_rows()?;
		Ok(back)
	}

	/// What a row of ours comes to once a payoff before it gives it back what the
	/// principal paid.
	pub(super) fn give_back(&mut self, was: Option<Money>, amount: Money) -> Money {
		let room = was.map_or(Money::ZERO, |was| less(was, amount));
		let back = self.back.min(room);
		self.back = less(self.back, back);
		more(amount, back)
	}

	/// The same for a period, which can also have what is left of one a payoff
	/// settled before it was added.
	pub(super) fn give_period(&mut self, end: CivilDate, state: TileState, amount: Money) -> Money {
		let settled = self.put_back.take().unwrap_or(Money::ZERO);
		match self.was_period(end) {
			None if state.open() => more(amount, settled),
			was => self.give_back(was, amount),
		}
	}

	/// The interest in no row that a payment inside a stretch can pay: every day
	/// before it, or a monthly loan's months due and the one under way, and what
	/// a row that stays as it is leaves out of its days.
	pub(super) fn unpaid_before(&self, on: CivilDate) -> Result<Money, CoreError> {
		Ok(more(self.open_before(on)?, self.left_out_before(on)?.1))
	}

	/// The same without what such a row leaves out.
	fn open_before(&self, on: CivilDate) -> Result<Money, CoreError> {
		let built = match self.covered {
			Covered::Days { .. } => self.period(&self.balances, day_before(on)?)?.0,
			Covered::Months { .. } => {
				self.open_months(on, interest_day_from(on, self.loan.day)?)?
			}
		};
		Ok(less(built, self.ahead))
	}

	/// What a monthly loan's months through a due date come to without the days
	/// of rows that stay as they are, dated from `on`.
	pub(super) fn open_months(&self, on: CivilDate, last: CivilDate) -> Result<Money, CoreError> {
		let Covered::Months {
			next, taken, owing, ..
		} = self.covered
		else {
			return Ok(Money::ZERO);
		};
		let kept = self
			.kept_from(on)
			.filter(|period| Some(period.end) != self.ignored);
		let kept = kept.map(|period| self.days_of(period));
		let kept = kept.collect::<Result<Vec<_>, _>>()?;
		let first = kept.iter().map(|days| days.from).min();
		let mut open = if self.short_is_held(first) {
			Money::ZERO
		} else {
			owing
		};
		for (due, left) in self.months(&self.balances, next, taken, last)? {
			let figure = self.month(&self.balances, due)?;
			let mut left = left;
			for days in &kept {
				left = less(left, self.month_part(figure, due, *days)?);
			}
			open = more(open, left);
		}
		Ok(self.loan.unit.round(open))
	}

	/// The records that stay as they are, dated from a day on.
	pub(super) fn kept_from(&self, on: CivilDate) -> impl Iterator<Item = &'a InterestPeriod> {
		let loan = self.loan;
		let periods = loan.periods.iter();
		periods.filter(move |period| period.end >= on && loan.fixed.contains(&period.end))
	}

	/// The days a record holds. A month's that doesn't say are those from the due
	/// date before it.
	pub(super) fn days_of(&self, period: &InterestPeriod) -> Result<HeldDays, CoreError> {
		if period.holds.is_some() || self.loan.method != LoanMethod::Monthly {
			return Ok(period.days());
		}
		let due = interest_day_from(period.end, self.loan.day)?;
		Ok(HeldDays {
			from: self.due_before(due)?,
			through: if due == period.end {
				day_before(due)?
			} else {
				period.end
			},
		})
	}

	/// What of a month's figure is for some days.
	fn month_part(
		&self,
		figure: Money,
		due: CivilDate,
		days: HeldDays,
	) -> Result<Money, CoreError> {
		let from = days.from.max(self.due_before(due)?);
		let through = days.through.min(day_before(due)?);
		if from > through {
			return Ok(Money::ZERO);
		}
		self.share_from(figure, due, (from, through))
	}

	/// What the row a payment on `on` belongs to is less by than its days come
	/// to, when it stays as it is: a payment can pay that much of them. On a
	/// daily loan no more than had built by then.
	fn left_out_before(&self, on: CivilDate) -> Result<(Option<CivilDate>, Money), CoreError> {
		let Some(period) = self.loan.kept_period(on)? else {
			return Ok((None, Money::ZERO));
		};
		let end = Some(period.end);
		let kept = self.loan.kept_figure(period)?;
		let Some((figure, _)) = kept.filter(|_| period.status != PeriodStatus::Rejected) else {
			return Ok((end, Money::ZERO));
		};
		let days = self.days_of(period)?;
		let mut out = less(self.whole(period, days)?, figure);
		if matches!(self.covered, Covered::Days { .. }) {
			let through = days.through.min(day_before(on)?);
			let built = HeldDays { through, ..days };
			out = if through < days.from {
				Money::ZERO
			} else {
				out.min(self.whole(period, built)?)
			};
		}
		let paid = self.paid_kept.get(&period.end).copied();
		Ok((end, less(out, paid.unwrap_or(Money::ZERO))))
	}

	/// What some of the days a record holds come to with no interest paid of
	/// them.
	fn whole(&self, period: &InterestPeriod, days: HeldDays) -> Result<Money, CoreError> {
		let own = period.transaction.as_ref();
		let others = self.rows.iter();
		let others = others.filter(|row| own.is_none() || row.id.as_ref() != own);
		let balances = Balances::new(others, self.loan.added, &self.capitalizes)?;
		let has_short = self.short_is_held(Some(self.days_of(period)?.from));
		let short = |left: Money| if has_short { left } else { Money::ZERO };
		match self.covered {
			Covered::Days { from, carried } => self.built_with(
				short(carried),
				&balances,
				from.max(days.from),
				day_after(days.through)?,
			),
			Covered::Months { owing, .. } => {
				let mut all = short(owing);
				let mut due = interest_day_from(day_after(days.from)?, self.loan.day)?;
				while self.due_before(due)? <= days.through {
					let figure = self.month(&balances, due)?;
					all = more(all, self.month_part(figure, due, days)?);
					due = self.due_after(due)?;
				}
				Ok(self.loan.unit.round(all))
			}
		}
	}

	/// Counts a payment of interest inside a stretch. What is beyond the interest
	/// built before it pays nothing.
	fn pay_inside(&mut self, payment: &LoanPayment) -> Result<(), CoreError> {
		let open = self.open_before(payment.on)?;
		let (kept, out) = self.left_out_before(payment.on)?;
		let mut left = payment.interest;
		if let Some(end) = kept {
			let pays = left.min(out);
			let paid = self.paid_kept.entry(end).or_default();
			*paid = more(*paid, pays);
			left = less(left, pays);
		}
		self.may_be_paid(payment, less(left, open));
		let monthly = matches!(self.covered, Covered::Months { .. });
		if monthly || kept.is_some() || left < open {
			self.ahead = more(self.ahead, left.min(open));
			return Ok(());
		}
		self.cover_to(payment.on)
	}

	/// Leaves nothing unpaid before a day, or through a monthly loan's month
	/// under way.
	fn cover_to(&mut self, on: CivilDate) -> Result<(), CoreError> {
		self.covered = match self.covered {
			Covered::Days { from, .. } => Covered::Days {
				from: from.max(on),
				carried: Money::ZERO,
			},
			Covered::Months {
				next, taken, after, ..
			} => {
				let due = interest_day_from(on, self.loan.day)?;
				if next <= due {
					Covered::Months {
						next: self.due_after(due)?,
						taken: Money::ZERO,
						owing: Money::ZERO,
						after: None,
					}
				} else {
					Covered::Months {
						next,
						taken,
						owing: Money::ZERO,
						after,
					}
				}
			}
		};
		(self.short_since, self.ahead) = (None, Money::ZERO);
		Ok(())
	}

	/// What a payment has above the interest built before it may be for entries
	/// that wait, the last of them first.
	fn may_be_paid(&mut self, payment: &LoanPayment, above: Money) {
		let mut above = above;
		for tile in self.tiles.iter_mut().rev() {
			let is_before = tile.end < payment.on || tile.unpaid.is_some();
			if tile.state == TileState::Held && is_before {
				let paid = above.min(less(tile.interest, tile.paid));
				tile.paid = more(tile.paid, paid);
				above = less(above, paid);
			}
		}
	}
}
