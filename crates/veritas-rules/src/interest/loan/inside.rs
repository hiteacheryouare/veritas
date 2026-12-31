use veritas_domain::{
	CivilDate, CoreError, HeldDays, InterestPeriod, LoanMethod, Money, PeriodStatus, TransactionId,
	day_after, day_before, interest_day_from,
};

use super::walk::{Back, Covered, SincePayoff, Walk};
use super::{LoanInterest, LoanPayment};
use crate::interest::periods::{Tile, TileState};
use crate::interest::{Adds, Balances, LoanRow};
use crate::split::{less, more};

/// An amount above 0, or nothing.
pub(super) fn magnitude(amount: i128) -> Result<Money, CoreError> {
	let amount = i64::try_from(amount.max(0)).map_err(|_| CoreError::Overflow)?;
	Ok(Money::from_minor(amount))
}

/// Whether a row is money borrowed after a payoff.
fn is_borrowed(row: &LoanRow, payoff: CivilDate) -> bool {
	row.adds.is_none() && row.amount.is_negative() && row.date > payoff
}

/// Payments while a loan's interest is added to its balance, and those that pay
/// a loan off (INT-4.1h).
impl<'a> Walk<'a> {
	/// Counts the payments of one day.
	pub(super) fn pay_day(&mut self, paid: &[&LoanPayment]) -> Result<(), CoreError> {
		let Some(on) = paid.first().map(|paid| paid.on) else {
			return Ok(());
		};
		let inside = self.loan.span_on(on).is_some();
		let is_over = self.owed_before(on)? <= 0;
		let pays_off = self.left_after(on)? - self.lowered_before(on) <= 0;
		let interest = Money::checked_sum(paid.iter().map(|paid| paid.interest))?;
		self.settles_all = pays_off && !is_over && interest > Money::ZERO;
		let mut paid = paid.to_vec();
		let mut as_one = paid.len();
		if !pays_off {
			let all = paid.clone();
			paid.retain(|one| !LoanInterest::only_lowers(one, &all));
			as_one = LoanInterest::before_another_bill(&paid);
		}
		let (as_one, apart) = paid.split_at(as_one);
		let mut paid = self.loan.as_one(as_one)?;
		for alone in apart.chunks(1) {
			paid.extend(self.loan.as_one(alone)?);
		}
		if pays_off {
			self.pay_off(on, &paid[0].0, interest)?;
		}
		for (payment, has_interest_alone) in &paid {
			self.has_interest_alone = *has_interest_alone;
			if inside {
				if !pays_off && self.loan.pays_inside(payment) {
					self.pay_inside(payment)?;
				}
			} else {
				let principal = if is_over {
					Money::ZERO
				} else {
					payment.principal
				};
				let counts = self.loan.counts(payment);
				let forgives = counts && self.forgives(on);
				self.pay_turns(payment.interest, principal, forgives);
				if !counts {
					self.pay_only_typed(payment.interest, principal);
				} else if is_over && payment.interest > Money::ZERO {
					self.settle_unpaid();
					self.cover_to(on)?;
				} else if is_over && !forgives {
					self.pay_over(payment)?;
				} else {
					self.pay(payment)?;
				}
				self.move_since_payoff();
			}
		}
		if self.back.iter().any(|back| back.since == on) {
			self.since_payoffs.push(SincePayoff {
				on,
				covered: self.covered,
				short_since: self.short_since,
			});
		}
		self.settles_all = false;
		Ok(())
	}

	/// What is left of the balance once a day's payments are made, below 0 when
	/// they are more than it. No interest dated from then on counts, whether or
	/// not its row can change, and none that isn't in the balance yet.
	pub(super) fn left_after(&self, on: CivilDate) -> Result<i128, CoreError> {
		let mut left = i128::from(self.balances.balance(on));
		for row in self.rows.iter().filter(|row| row.adds.is_some()) {
			if row.date == on || row.date < on && row.waits {
				left -= i128::from(row.amount.checked_neg()?.minor());
			}
		}
		Ok(left)
	}

	/// What is left of the balance before a day's payments.
	pub(super) fn owed_before(&self, on: CivilDate) -> Result<i128, CoreError> {
		Ok(self.left_after(on)? - self.lowered_before(on) + self.paid_on(on))
	}

	/// How much less our rows from before a day come to now than the balance has
	/// of them.
	fn lowered_before(&self, on: CivilDate) -> i128 {
		let rows = self.rows.iter().filter(|row| row.id.is_some());
		let lowered = rows.filter_map(|row| {
			let mut tiles = self.tiles.iter().filter(|tile| tile.end < on);
			let tile = tiles.find(|tile| self.is_row_of(row, tile))?;
			let has = self.loan.unit.round(row.amount.checked_abs().ok()?);
			Some(i128::from(less(has, tile.interest).minor()))
		});
		lowered.sum()
	}

	/// Whether a row is our own for an entry.
	fn is_row_of(&self, row: &LoanRow, tile: &Tile) -> bool {
		let is_its = match (&row.adds, &tile.unpaid) {
			(Some(Adds::Period(end)), None) => *end == tile.end,
			(Some(Adds::Unpaid { figure, .. }), Some(id)) => figure == id,
			_ => false,
		};
		let is_kept = row.id.as_ref().is_some_and(|id| self.kept.contains(id));
		is_its && !is_kept
	}

	/// Once a loan is paid off, goes on as if the lower figure of our own row
	/// were used, since what is left of the old one isn't owed. What a payoff
	/// gives back to it since is owed again.
	pub(super) fn use_lower(&mut self, at: usize) -> Result<(), CoreError> {
		let tile = &self.tiles[at];
		let Some(was) = self.was(tile) else {
			return Ok(());
		};
		let amount = tile.interest.min(was).checked_neg()?;
		let its = |row: &LoanRow| row.id.is_some() && self.is_row_of(row, tile);
		let Some(row) = self.rows.iter().position(its) else {
			return Ok(());
		};
		if self.rows[row].amount == amount {
			return Ok(());
		}
		self.rows[row].amount = amount;
		self.count_rows()
	}

	/// How much less our own row comes to than it did.
	fn fell(&self, tile: &Tile) -> Money {
		let was = self.was(tile).unwrap_or(Money::ZERO);
		less(self.loan.unit.round(was), tile.interest)
	}

	/// What the payments of a day take off the balance.
	fn paid_on(&self, on: CivilDate) -> i128 {
		let paid = self.rows.iter().filter(|row| row.paid && row.date == on);
		paid.map(|row| i128::from(row.amount.minor())).sum()
	}

	/// Settles the interest a payoff has some of, and gives the rows it would
	/// leave below 0 back what its principal already paid. A row that stays as it
	/// is takes its turn, so whether it does never moves another. One that finds
	/// the balance at 0 can have paid only the interest it settles, and nothing
	/// when nothing is owed.
	fn pay_off(
		&mut self,
		on: CivilDate,
		first: &LoanPayment,
		interest: Money,
	) -> Result<(), CoreError> {
		let inside = self.loan.span_on(on).is_some();
		let settles = interest > Money::ZERO;
		let open = self.open_at(first)?;
		let charges = inside && !settles && self.has_row_across(on)?;
		let apart = self.apart_from_kept(on)?.filter(|_| charges);
		let of_apart = apart.map_or(Money::ZERO, |at| self.tiles[at].interest);
		let charged = if charges {
			more(open, of_apart)
		} else {
			Money::ZERO
		};
		let unpaid = self.tiles.iter().filter(|tile| self.is_open(tile));
		let unpaid = unpaid.map(|tile| less(tile.interest, tile.paid));
		let unpaid = unpaid.fold(open, more);
		if settles {
			self.cap_added()?;
		}
		let left = self.left_after(on)? - self.lowered_before(on);
		let has_paid = self.back.iter();
		let has_paid = has_paid.fold(Money::ZERO, |sum, back| more(sum, back.left));
		let was_off = left + self.paid_on(on) <= 0;
		if was_off && unpaid == Money::ZERO {
			return Ok(());
		}
		let entered = self.tiles.iter().filter(|tile| tile.end == on);
		let entered = entered.map(|tile| less(tile.interest, tile.paid));
		let entered = entered.fold(Money::ZERO, more);
		let below = less(magnitude(-left)?, entered);
		let past = less(below, has_paid);
		if !was_off {
			self.still_below(on, below);
		}
		// With no row after them, what earlier payoffs paid of it is only in theirs.
		let paid = if settles && !self.has_row_in(on, None) {
			let since = less(open, self.open_without_borrowed(first)?);
			less(unpaid, since).min(less(has_paid, self.prepaid))
		} else {
			Money::ZERO
		};
		let settled = if settles {
			less(less(unpaid, paid), interest)
		} else {
			Money::ZERO
		};
		let short = less(past, charged);
		let short = if was_off { short.min(settled) } else { short };
		let short = self.raise_before(on, short)?;
		self.pay_in_place(on, short);
		let settled = short.min(settled);
		let mut rest = Money::ZERO;
		if settled > Money::ZERO {
			let left = settled;
			let since = on;
			self.settled.push(Back { on, left, since });
			rest = self.rests.get(&on).copied().unwrap_or(rest).min(settled);
		}
		let of_days = past.min(charged);
		if let Some(at) = apart {
			self.tiles[at].interest = less(of_apart, of_days);
			self.count_open()?;
		}
		self.prepaid = more(self.prepaid, less(of_days, of_apart));
		let left = more(less(short, rest), of_days);
		let since = on;
		self.back.push(Back { on, left, since });
		if !settles {
			return Ok(());
		}
		self.spend_back(paid);
		let left = self.settle_open(more(rest, paid))?;
		if inside {
			self.put_back = Some(left.min(open));
			self.cover_to(on)?;
		}
		Ok(())
	}

	/// The interest in no row that a payoff finds unpaid.
	fn open_at(&self, payoff: &LoanPayment) -> Result<Money, CoreError> {
		let on = payoff.on;
		if self.loan.span_on(on).is_none() {
			return self.due(payoff);
		}
		let kept = self.loan.kept_period(on)?.map(|period| period.end);
		let paid = kept.map_or(Money::ZERO, |end| self.paid_of_kept(end));
		Ok(less(self.built_before(on, |_| false)?, paid))
	}

	/// The same without what money borrowed since an earlier payoff charges, which
	/// that one can't have paid.
	fn open_without_borrowed(&mut self, payoff: &LoanPayment) -> Result<Money, CoreError> {
		let gives = self.back.iter().filter(|back| back.left > Money::ZERO);
		let Some(first) = gives.map(|back| back.on).min() else {
			return self.open_at(payoff);
		};
		let before = self.balances_of(None, |row| !is_borrowed(row, first))?;
		let all = std::mem::replace(&mut self.balances, before);
		let open = self.open_at(payoff);
		self.balances = all;
		open
	}

	/// The entry for the days before those that a row which stays as it is holds
	/// of the period a day is in, when that isn't in the balance yet.
	fn apart_from_kept(&self, on: CivilDate) -> Result<Option<usize>, CoreError> {
		let kept = self.loan.kept_period(on)?.and_then(|period| period.holds);
		let Some(last) = kept.map(|days| day_before(days.from)).transpose()? else {
			return Ok(None);
		};
		let is_its = |tile: &Tile| tile.unpaid.is_none() && tile.end == last && self.is_open(tile);
		Ok(self.tiles.iter().position(is_its))
	}

	/// Goes on from a payoff with what is left of the ones before it, up to what
	/// the balance is still `below` 0.
	fn still_below(&mut self, on: CivilDate, below: Money) {
		let mut below = below;
		let mut back = Vec::new();
		for one in &self.back {
			let left = one.left.min(below);
			below = less(below, left);
			let rest = less(one.left, left);
			back.push(Back {
				left,
				since: on,
				..*one
			});
			back.push(Back { left: rest, ..*one });
		}
		back.retain(|one| one.left > Money::ZERO);
		self.back = back;
	}

	/// Takes money off what payoffs still give back, the oldest first.
	fn spend_back(&mut self, amount: Money) {
		let mut amount = amount;
		for back in &mut self.back {
			let spent = back.left.min(amount);
			back.left = less(back.left, spent);
			amount = less(amount, spent);
		}
	}

	/// Whether the period a day is in has a row in the balance.
	fn has_row_across(&self, on: CivilDate) -> Result<bool, CoreError> {
		Ok(self.has_row_in(on, Some(interest_day_from(on, self.loan.day)?)))
	}

	/// Whether a period that ends from a day on, and by `last`, has one.
	fn has_row_in(&self, on: CivilDate, last: Option<CivilDate>) -> bool {
		let is_in = |end: &CivilDate| *end >= on && last.is_none_or(|last| *end <= last);
		let booked = |row: &LoanRow| {
			let ends = matches!(&row.adds, Some(Adds::Period(end)) if is_in(end));
			row.id.is_some() && ends
		};
		self.loan.before.periods.keys().any(is_in) || self.loan.rows.iter().any(booked)
	}

	/// Keeps our rows so far from coming to more than they did.
	fn cap_added(&mut self) -> Result<(), CoreError> {
		for at in 0..self.tiles.len() {
			let tile = &self.tiles[at];
			if let Some(was) = self.was(tile) {
				let keeps = tile.interest.min(self.loan.unit.round(was));
				let loses = less(tile.interest, keeps);
				if loses > Money::ZERO && tile.unpaid.is_none() {
					let below = self.so_far.below.entry(tile.end).or_default();
					*below = more(*below, loses);
				}
				self.tiles[at].interest = keeps;
			}
		}
		self.count_open()
	}

	/// Gives the rows from before a payoff that come to less now up to `short`
	/// back, the oldest first. Returns what is left of that.
	fn raise_before(&mut self, on: CivilDate, short: Money) -> Result<Money, CoreError> {
		let mut short = short;
		self.tiles.sort_by_key(|tile| tile.end);
		for at in 0..self.tiles.len() {
			let tile = &self.tiles[at];
			if tile.end < on {
				let back = self.fell(tile).min(short);
				if back > Money::ZERO && tile.unpaid.is_none() {
					let raised = self.so_far.above.entry(tile.end).or_default();
					*raised = more(*raised, back);
				}
				self.tiles[at].interest = more(tile.interest, back);
				short = less(short, back);
				self.use_lower(at)?;
			}
		}
		self.is_paid_off = true;
		self.count_open()?;
		Ok(short)
	}

	/// Finds what a payoff paid, of what it paid `over`, of the rows from before
	/// it that stay as they are below what they work out to.
	fn pay_in_place(&mut self, on: CivilDate, over: Money) {
		let mut over = over;
		let own = &self.loan.workable.own;
		for tile in &self.tiles {
			let is_kept = tile.unpaid.is_none() && self.loan.fixed.contains(&tile.end);
			let mut splits = own.iter().filter(|((end, _), _)| *end == tile.end);
			let Some((_, (comes_to, _))) = splits.next().filter(|_| is_kept && tile.end < on)
			else {
				continue;
			};
			let shows = self.has_period(tile.end).unwrap_or(tile.interest);
			let paid = self.so_far.in_place.entry(tile.end).or_default();
			let lacks = less(*comes_to, more(shows, *paid));
			*paid = more(*paid, lacks.min(over));
			over = less(over, lacks);
		}
		self.so_far.in_place.retain(|_, paid| *paid > Money::ZERO);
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
		if self.loan.fixed.contains(&end) {
			return self.loan.before.periods.get(&end).copied();
		}
		self.has_period(end)
	}

	/// The same for any booked row, also one that stays as it is.
	pub(super) fn has_period(&self, end: CivilDate) -> Option<Money> {
		let booked = |row: &&LoanRow| row.id.is_some() && row.adds == Some(Adds::Period(end));
		let booked = self.loan.rows.iter().find(booked);
		let booked = booked.and_then(|row| row.amount.checked_abs().ok());
		booked.or(self.loan.before.periods.get(&end).copied())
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
		self.count_open()?;
		Ok(back)
	}

	/// Counts the entries that aren't added yet at what they come to now.
	fn count_open(&mut self) -> Result<(), CoreError> {
		self.rows
			.retain(|row| row.id.is_some() || row.adds.is_none());
		let open = self.tiles.iter().filter(|tile| tile.state.open());
		let open = open.filter(|tile| tile.interest > Money::ZERO);
		let open = open.map(|tile| self.row_of(tile));
		let open = open.collect::<Result<Vec<_>, _>>()?;
		self.rows.extend(open);
		self.count_rows()
	}

	/// What a row comes to once the payoffs before it give it back what their
	/// principal paid, up to what it `has`. It takes the whole of its share, what
	/// it has beyond what it `owes` each of them for, also when it is lowered by
	/// less.
	pub(super) fn give_back(
		&mut self,
		has: Option<Money>,
		amount: Money,
		owes: Vec<Option<Money>>,
	) -> Money {
		let Some(has) = has else {
			return amount;
		};
		let mut taken = Money::ZERO;
		for (back, owes) in self.back.iter_mut().zip(owes) {
			let share = owes.map_or(Money::ZERO, |owes| less(has, owes));
			let takes = back.left.min(less(share, taken));
			back.left = less(back.left, takes);
			taken = more(taken, takes);
		}
		more(amount, taken.min(less(has, amount)))
	}

	/// What of a period's `amount` is for money owed before each payoff, without
	/// its `own` row.
	pub(super) fn owes_from_before(
		&self,
		end: CivilDate,
		amount: Money,
		own: Option<&TransactionId>,
	) -> Result<Vec<Money>, CoreError> {
		// The days before a payoff that its principal paid are in its share too.
		let unpaid = self.has_period(end).map(|has| less(has, self.prepaid));
		let amount = unpaid.map_or(amount, |unpaid| amount.min(unpaid));
		let each = self.back.iter().map(|back| {
			if back.left == Money::ZERO || !self.rows.iter().any(|row| is_borrowed(row, back.on)) {
				return Ok(amount);
			}
			let balances = self.balances_of(own, |row| !is_borrowed(row, back.on))?;
			let (charges, _) = self.period(&balances, end)?;
			Ok(less(charges, self.paid_ahead()).min(amount))
		});
		each.collect()
	}

	/// The balances with only the rows `counts` picks, and without `own`.
	fn balances_of(
		&self,
		own: Option<&TransactionId>,
		counts: impl Fn(&LoanRow) -> bool,
	) -> Result<Balances, CoreError> {
		let rows = self.rows.iter();
		let rows = rows.filter(|row| own.is_none() || row.id.as_ref() != own);
		let rows = rows.filter(|row| counts(row));
		Balances::new(rows, self.loan.added, &self.capitalizes)
	}

	/// Whether a row has no more than what money borrowed since each payoff
	/// charges it before any later payment.
	pub(super) fn is_for_new_money(
		&mut self,
		end: CivilDate,
		own: Option<&TransactionId>,
		fixed: Option<HeldDays>,
	) -> Result<Vec<bool>, CoreError> {
		let mut is_new = vec![false; self.back.len()];
		let mut each = std::mem::take(&mut self.since_payoffs);
		let counts = |since: &SincePayoff| {
			let mut back = self.back.iter();
			back.any(|back| back.since == since.on && back.left > Money::ZERO)
		};
		each.retain(counts);
		let now = (self.covered, self.short_since);
		for since in &mut each {
			(self.covered, self.short_since) = (since.covered, since.short_since);
			let is_later = |row: &LoanRow| {
				row.adds.is_none() && row.amount > Money::ZERO && row.date > since.on
			};
			let balances = self.balances_of(own, |row| !is_later(row))?;
			let (charges, covered) = self.period(&balances, end)?;
			for (back, is_new) in self.back.iter().zip(&mut is_new) {
				let borrowed = |row: &LoanRow| is_borrowed(row, back.on);
				let any = back.since == since.on && self.rows.iter().any(borrowed);
				if let Some(has) = self.has_period(end).filter(|_| any) {
					let before = self.balances_of(own, |row| !is_later(row) && !borrowed(row))?;
					let (before, _) = self.period(&before, end)?;
					*is_new = has <= less(charges, before);
				}
			}
			let from = self.counts_from()?;
			self.covered = fixed.map_or(Ok(covered), |days| self.holding(days))?;
			self.keep_short_since(self.short_since, from);
			(since.covered, since.short_since) = (self.covered, self.short_since);
		}
		(self.covered, self.short_since) = now;
		self.since_payoffs = each;
		Ok(is_new)
	}

	/// The days a payment outside a stretch pays, and those a typed figure
	/// says, are in no row after it.
	pub(super) fn move_since_payoff(&mut self) {
		for since in &mut self.since_payoffs {
			(since.covered, since.short_since) = (self.covered, self.short_since);
		}
	}

	/// The same for a period, which can also have what is left of one a payoff
	/// settled before it was added.
	pub(super) fn give_period(
		&mut self,
		end: CivilDate,
		state: TileState,
		amount: Money,
		owes: Vec<Option<Money>>,
	) -> Money {
		let settled = self.put_back.take().unwrap_or(Money::ZERO);
		match self.was_period(end) {
			None if state.open() => more(amount, settled),
			was => self.give_back(was, amount, owes),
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
		self.built_before(on, |_| true)
	}

	/// The same with the days of the rows that stay as they are, but for those
	/// `leaves_out` picks.
	fn built_before(
		&self,
		on: CivilDate,
		leaves_out: impl Fn(&InterestPeriod) -> bool,
	) -> Result<Money, CoreError> {
		let built = match self.covered {
			Covered::Days { from, carried } => {
				let held = self.fixed_after(day_before(on)?, leaves_out);
				let held = held.map(|days| days.from).min();
				self.built_until(&self.balances, (from, carried), on, held)?
			}
			Covered::Months { .. } => {
				let due = interest_day_from(on, self.loan.day)?;
				self.open_months(on, due, leaves_out)?
			}
		};
		Ok(less(built, self.paid_ahead()))
	}

	/// What a monthly loan's months through a due date come to without the days
	/// of rows that stay as they are, dated from `on`, that `leaves_out` picks.
	pub(super) fn open_months(
		&self,
		on: CivilDate,
		last: CivilDate,
		leaves_out: impl Fn(&InterestPeriod) -> bool,
	) -> Result<Money, CoreError> {
		let Covered::Months {
			next, taken, owing, ..
		} = self.covered
		else {
			return Ok(Money::ZERO);
		};
		let kept = self
			.kept_from(on)
			.filter(|period| Some(period.end) != self.ignored && leaves_out(period));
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
	pub(super) fn month_part(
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
			let all = less(
				self.built_before(payment.on, |_| false)?,
				self.paid_of_kept(end),
			);
			left = less(left, out);
			let pays = less(payment.interest.min(all), left.min(open));
			let paid = self.paid_kept.entry(end).or_default();
			*paid = more(*paid, pays);
		}
		self.may_be_paid(payment, less(left, open));
		let monthly = matches!(self.covered, Covered::Months { .. });
		if monthly || kept.is_some() || left < open {
			self.ahead = more(self.ahead, left.min(open));
			return Ok(());
		}
		self.cover_to(payment.on)
	}

	/// What payments paid of the days of a row that stays as it is.
	pub(super) fn paid_of_kept(&self, end: CivilDate) -> Money {
		self.paid_kept.get(&end).copied().unwrap_or(Money::ZERO)
	}

	/// What of the interest in no row yet was paid already.
	pub(super) fn paid_ahead(&self) -> Money {
		more(self.ahead, self.prepaid)
	}

	/// The same, which nothing after it is less by.
	pub(super) fn take_ahead(&mut self) -> Money {
		let ahead = self.paid_ahead();
		(self.ahead, self.prepaid) = (Money::ZERO, Money::ZERO);
		ahead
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
		self.short_since = None;
		self.take_ahead();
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
