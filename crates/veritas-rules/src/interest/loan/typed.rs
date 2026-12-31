use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	AccountId, BudgetData, CivilDate, CoreError, HeldDays, InterestPeriod, InterestSpan, Money,
	PeriodStatus, TransactionId, UnpaidFigureId, day_after, day_before, interest_day_from,
};

use super::inside::magnitude;
use super::walk::{Covered, Walk};
use super::{LoanInterest, LoanPayment, day_share};
use crate::interest::periods::{Tile, TileState};
use crate::interest::{Adds, Balances, LoanRow};
use crate::split::{less, more};

/// What a person typed as unpaid just after a day (INT-11.1), as magnitudes.
#[derive(Clone, Debug)]
pub(crate) struct Figure {
	pub(crate) id: UnpaidFigureId,
	pub(crate) day: CivilDate,
	pub(crate) never_paid: bool,
	pub(crate) all: Money,
	pub(crate) status: PeriodStatus,
	pub(crate) transaction: Option<TransactionId>,
	/// The date and amount of its entry, or the amount one that waits is kept
	/// at.
	pub(crate) entry: Option<(CivilDate, Money)>,
	/// That entry is the person's by now, so we never change it.
	pub(crate) fixed: bool,
}

/// What rows that a save works out again came to before it, as magnitudes
/// (INT-4.1h).
#[derive(Clone, Debug, Default)]
pub struct Before {
	/// By the last day of each period.
	pub periods: BTreeMap<CivilDate, Money>,
	pub unpaid: BTreeMap<UnpaidFigureId, (CivilDate, Money)>,
}

/// A day a person typed a figure for, and whether that is the start of a loan
/// never paid.
pub(crate) type About = (CivilDate, bool);

/// What the rows that stay as they are and run across a typed figure's day come
/// to when worked out again, by their last days (INT-11.1).
#[derive(Clone, Debug, Default)]
pub(crate) struct Workable {
	/// Our figures that still come to what they say, so the days before a
	/// payment inside one are known to the cent.
	ours: BTreeSet<CivilDate>,
	/// For the others, what we would work each out to be and what of that is from
	/// before the day.
	pub(super) own: BTreeMap<(CivilDate, About), (Money, Money)>,
	/// Our typed entries count at what they come to instead of what they hold.
	uses_entries: bool,
	/// How far a payoff keeps one of them above what it works out to.
	pub(super) kept_up: BTreeMap<CivilDate, Money>,
}

/// Interest unpaid just after the latest payment, or when a loan never paid
/// starts.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct LeftUnpaid {
	/// The day it is about.
	pub on: CivilDate,
	pub all: Money,
	/// What rows already in the balance still hold of it.
	pub added: Money,
	/// What the person typed for that day.
	pub typed: Option<Money>,
	/// The date of the entry that keeps it below what they typed.
	pub kept: Option<CivilDate>,
}

/// A figure whose entry isn't reached yet.
pub(super) struct Pending<'a> {
	figure: &'a Figure,
	/// The first day of the next stretch that adds interest.
	date: Option<CivilDate>,
	/// What of it no payment paid. For an entry that is the person's, only what
	/// it leaves out.
	left: Money,
	/// The same for one that is the person's as if it were ours.
	charges: Money,
	/// The same once only the interest parts of payments are taken off it, which
	/// is the most a payoff's principal can give back.
	unpaid: Money,
	/// The next payment is asked for it.
	is_due: bool,
}

impl Figure {
	pub(crate) fn of(budget: &BudgetData, loan: &AccountId) -> Result<Vec<Figure>, CoreError> {
		let figures = budget.unpaid_of(loan).into_iter().map(|figure| {
			let row = budget.unpaid_row(figure);
			let waits = figure.status == PeriodStatus::Held;
			let entry = match (row, figure.computed.filter(|_| waits)) {
				(Some(row), _) => Some((row.date, row.amount.checked_abs()?)),
				(None, Some(kept)) => Some((figure.day, kept.checked_abs()?)),
				(None, None) => None,
			};
			let is_estimate = budget.unpaid_estimate(figure).is_some();
			Ok(Figure {
				id: figure.id.clone(),
				day: figure.day,
				never_paid: figure.never_paid,
				all: figure.figure,
				status: figure.status,
				transaction: row.map(|row| row.id.clone()),
				fixed: entry.is_some() && !is_estimate,
				entry,
			})
		});
		figures.collect()
	}

	pub(crate) fn is_live(&self) -> bool {
		self.status != PeriodStatus::Rejected
	}

	/// The last day whose payoffs were made without it.
	fn last_before(&self) -> Result<CivilDate, CoreError> {
		if self.never_paid {
			day_before(self.day)
		} else {
			Ok(self.day)
		}
	}

	/// Whether its entry is dated its own day, after that day's payments.
	pub(super) fn follows_payments(&self, date: CivilDate) -> bool {
		!self.never_paid && date == self.day
	}
}

/// A figure with what stays of it. `None` is still to be worked out.
type Settled<'a> = (&'a Figure, Option<Money>);

impl LoanInterest {
	/// The last payment the person typed in Loan details.
	fn typed_payment(&self) -> Option<CivilDate> {
		self.set_up_paid.or(self.last_paid)
	}

	fn figure(&self, id: &UnpaidFigureId) -> Option<&Figure> {
		self.figures.iter().find(|figure| &figure.id == id)
	}

	/// Whether a stretch adds interest, which one at no rate doesn't.
	pub(crate) fn adds_interest(&self, span: &InterestSpan) -> bool {
		let mut day = Some(span.from);
		while let Some(on) = day.filter(|on| span.until.is_none_or(|until| *on <= until)) {
			if self.rates.on(on).is_some_and(|rate| rate > 0) {
				return true;
			}
			day = self.rates.next_change(on);
		}
		false
	}

	/// The first days of the stretches that add interest, through `closed`.
	pub(super) fn adding_since(&self, closed: CivilDate) -> impl Iterator<Item = CivilDate> {
		let spans = self.spans.iter().filter(move |span| span.from <= closed);
		spans
			.filter(|span| self.adds_interest(span))
			.map(|span| span.from)
	}

	fn is_adding(&self, on: CivilDate) -> bool {
		self.span_on(on)
			.is_some_and(|span| self.adds_interest(span))
	}

	fn next_adding(&self, after: CivilDate) -> Option<CivilDate> {
		let spans = self.spans.iter().filter(|span| span.from > after);
		spans
			.filter(|span| self.adds_interest(span))
			.map(|span| span.from)
			.min()
	}

	/// The date of a figure's entry: its own day in a stretch that adds
	/// interest, and otherwise the day the next one begins.
	fn entry_date(&self, figure: &Figure) -> Option<CivilDate> {
		if self.is_adding(figure.day) {
			Some(figure.day)
		} else {
			self.next_adding(figure.day)
		}
	}

	/// The figures `wanted` picks that are said on their day, and those that are
	/// from before the start or in the balance it was added with.
	pub(super) fn figures_said(
		&self,
		wanted: impl Fn(&Figure) -> bool,
	) -> (Vec<Vec<&Figure>>, Vec<Settled<'_>>) {
		let mut said: BTreeMap<(CivilDate, bool), Vec<&Figure>> = BTreeMap::new();
		let mut settled = Vec::new();
		for figure in self
			.figures
			.iter()
			.filter(|figure| figure.is_live() && wanted(figure))
		{
			let day = Some(figure.day);
			if self.included >= day {
				settled.push((figure, Some(Money::ZERO)));
			} else if day < self.last_paid {
				settled.push((figure, self.stays_before_start(figure)));
			} else {
				let key = (figure.day, !figure.never_paid);
				said.entry(key).or_default().push(figure);
			}
		}
		(said.into_values().collect(), settled)
	}

	/// What the entry of a figure from before a later last payment comes to. One
	/// dated by that payment stays as it was, and none is dated after it. `None`
	/// when its stretch gives it a date it didn't have.
	fn stays_before_start(&self, figure: &Figure) -> Option<Money> {
		let date = self.entry_date(figure);
		if date.is_none() || date > self.typed_payment() {
			return Some(Money::ZERO);
		}
		let waits = figure.status == PeriodStatus::Held;
		let was = self.before.unpaid.get(&figure.id).copied();
		let was = was.or(figure.entry);
		match was.filter(|(on, _)| waits || Some(*on) == date) {
			Some((_, amount)) => Some(amount),
			None if date == Some(figure.day) => Some(Money::ZERO),
			None => None,
		}
	}

	/// What had built before a day a figure is about and isn't in a row, with the
	/// periods that ended before `closed`.
	fn built_before(&self, (day, never): About, closed: CivilDate) -> Result<Money, CoreError> {
		let counts = |paid: &&LoanPayment| !never || paid.on < day;
		let loan = LoanInterest {
			payments: self.payments.iter().filter(counts).cloned().collect(),
			..self.clone()
		};
		let said = |figure: &Figure| Walk::is_earlier(figure, (day, never), &[]);
		let walk = loan.steps_until((day, closed), said, Some(day))?;
		walk.open_now(day, never, None)
	}

	/// How the rows that stay as they are across one of `days` split there.
	pub(crate) fn workable_across(&self, days: &[About]) -> Result<Workable, CoreError> {
		let mut trial = LoanInterest {
			workable: Workable {
				uses_entries: true,
				..Workable::default()
			},
			..self.clone()
		};
		let last_paid = self.payments.iter().map(|paid| paid.on).max();
		for period in &self.periods {
			let held = period.days();
			let across = |(day, _): &&About| held.from < *day && *day <= period.end;
			if !self.fixed.contains(&period.end)
				|| period.status == PeriodStatus::Rejected
				|| period.is_settled(self.accrue_from)
				|| !days
					.iter()
					.any(|day| across(&day) && self.splits_at(period, *day))
			{
				continue;
			}
			let Some((figure, is_ours)) = self.kept_figure(period)? else {
				continue;
			};
			trial.fixed.remove(&period.end);
			let closed = day_after(period.end)?;
			// A payoff made after the row can keep it up too.
			let through = last_paid.map_or(closed, |last| last.max(closed));
			let walk = trial.walk_through(through, through)?;
			let kept_up = walk.by_payoffs.above.get(&period.end).copied();
			let tiles = walk.tiles;
			let mut same = tiles.iter().filter(|tile| tile.unpaid.is_none());
			let now = same.find(|tile| tile.end == period.end);
			let comes_to_it = is_ours && now.is_some_and(|now| self.is_near(now.interest, figure));
			let mut splits = Vec::new();
			if let Some(now) = now.filter(|_| !comes_to_it) {
				let splits_at = |day: &&About| across(day) && self.splits_at(period, **day);
				for about in days.iter().filter(splits_at) {
					let before = trial.built_before(*about, closed)?;
					splits.push(((period.end, *about), (now.interest, before)));
				}
			}
			trial.fixed.insert(period.end);
			if let Some(kept_up) = kept_up {
				trial.workable.kept_up.insert(period.end, kept_up);
			}
			trial.workable.own.extend(splits);
			if comes_to_it {
				trial.workable.ours.insert(period.end);
			}
		}
		Ok(Workable {
			uses_entries: false,
			..trial.workable
		})
	}

	pub(super) fn is_near(&self, one: Money, other: Money) -> bool {
		more(less(one, other), less(other, one)) <= self.unit.times(1)
	}

	/// What a recorded period came to, and whether that is our figure.
	pub(super) fn kept_figure(
		&self,
		period: &InterestPeriod,
	) -> Result<Option<(Money, bool)>, CoreError> {
		let own = period.transaction.as_ref();
		let mut rows = self.rows.iter();
		let row = own.and_then(|own| rows.find(|row| row.id.as_ref() == Some(own)));
		let waits = period.status == PeriodStatus::Held;
		let Some(figure) = row
			.map(|row| row.amount)
			.or(period.computed.filter(|_| waits))
		else {
			return Ok(None);
		};
		Ok(Some((
			figure.checked_neg()?,
			period.computed == Some(figure),
		)))
	}

	/// What is unpaid just after `last_payment`, or after the latest day the
	/// person typed a figure for (INT-11.1).
	pub(crate) fn stood(
		&self,
		last_payment: Option<CivilDate>,
		today: CivilDate,
	) -> Result<LeftUnpaid, CoreError> {
		let live = self.figures.iter().filter(|figure| figure.is_live());
		let live = live.filter(|figure| Some(figure.day) > self.included);
		let days = live.clone().map(|figure| (figure.day, !figure.never_paid));
		let days = days.chain(last_payment.map(|day| (day, true)));
		let (on, paid) = days.max().unwrap_or((self.accrue_from, false));
		let about = live.filter(|figure| (figure.day, !figure.never_paid) == (on, paid));
		let about = about.max_by_key(|figure| figure.all);
		let said = self.figures.iter();
		let mut said: Vec<About> = said.map(|figure| (figure.day, figure.never_paid)).collect();
		said.push((on, !paid));
		let known = LoanInterest {
			workable: self.workable_across(&said)?,
			..self.clone()
		};
		let closed = today.max(day_after(on)?);
		let (all, added) = known.stand(on, closed)?.stands(on, !paid)?;
		let short = about.filter(|figure| figure.fixed && self.unit.round(figure.all) > all);
		Ok(LeftUnpaid {
			on,
			all,
			added,
			typed: about.map(|figure| figure.all),
			kept: short.and_then(|figure| figure.entry).map(|(date, _)| date),
		})
	}
}

impl<'a> Walk<'a> {
	/// Puts a typed entry on the loan, at what we work out or what is the
	/// person's.
	pub(super) fn place(&mut self, figure: &Figure, amount: Money) -> Result<(), CoreError> {
		let date = self.loan.entry_date(figure);
		let date = date
			.or(figure.entry.map(|(date, _)| date))
			.unwrap_or(figure.day);
		let state = match figure.status {
			PeriodStatus::Booked if figure.transaction.is_none() => TileState::Due,
			status => status.into(),
		};
		let kept = figure
			.entry
			.filter(|_| figure.fixed)
			.map(|(_, amount)| amount);
		let tile = Tile {
			from: date,
			short: false,
			start: date,
			end: date,
			interest: kept.unwrap_or(amount),
			state,
			holds: None,
			paid: Money::ZERO,
			unpaid: Some(figure.id.clone()),
		};
		if self.loan.workable.uses_entries && !figure.fixed {
			let its = |row: &&mut LoanRow| match &row.adds {
				Some(Adds::Unpaid { figure: id, .. }) => row.id.is_some() && *id == figure.id,
				_ => false,
			};
			if let Some(row) = self.rows.iter_mut().find(its) {
				row.amount = tile.interest.checked_neg()?;
				self.count_rows()?;
			}
		}
		self.push(tile)
	}

	/// Counts what the person said was unpaid on a day, once its payments are
	/// (INT-11.1). Of several figures for one day only the largest counts, less
	/// what is entered for the others.
	pub(super) fn say(&mut self, figures: &[&'a Figure]) -> Result<(), CoreError> {
		let largest = figures.iter().copied().max_by(|a, b| {
			let size = |figure: &Figure| (figure.all, figure.transaction.is_some());
			size(a).cmp(&size(b)).then(b.id.cmp(&a.id))
		});
		let Some(largest) = largest else {
			return Ok(());
		};
		let mut all = largest.all;
		for other in figures.iter().filter(|other| other.id != largest.id) {
			if let Some((_, amount)) = other.entry.filter(|_| other.fixed) {
				all = less(all, amount);
			}
			self.place(other, Money::ZERO)?;
		}
		let (day, never) = (largest.day, largest.never_paid);
		let (before, across, running) = self.across(day, never)?;
		let (held, open) = self.open_beside((day, never), running)?;
		let open = less(open, self.kept_down_before((day, never))?);
		// Owed whatever is left of the balance, as when its row isn't there.
		let open = more(more(across, held), open);
		let counts = |figure: &Figure| Self::is_earlier(figure, (day, never), figures);
		let ours = self.in_books((day, never), figures, |_| false)?;
		let all_books = self.in_books((day, never), figures, |figure| figure.fixed)?;
		let (before, open) = self.left_of_own_row((day, never), counts, (before, open))?;
		let owes = self.owes((day, never), counts)?;
		let ours = more(ours, before).min(owes);
		let of_kept = less(more(all_books, before).min(owes), ours);
		let books = more(ours, of_kept.max(self.kept_carry()));
		let ours = self.pending.iter().filter(|pending| !pending.figure.fixed);
		let earlier = ours.fold(Money::ZERO, |sum, pending| more(sum, pending.left));
		let shown = more(more(all_books, before), self.entries_shown()?).min(owes);
		let books = more(books, less(shown, more(books, earlier)));
		let left = less(all, more(more(books, open), earlier));
		if self.loan.is_adding(day) {
			return self.place(largest, self.loan.unit.round(left));
		}
		let next = self.loan.next_adding(day);
		let typed_payment = self.loan.typed_payment();
		let paid_since = typed_payment > Some(day);
		if paid_since && next.is_none_or(|next| Some(next) > typed_payment) {
			return self.place(largest, Money::ZERO);
		}
		let paid_before = |next: CivilDate| {
			let mut paid = self.loan.payments.iter();
			paid.any(|paid| paid.on > day && paid.on < next)
		};
		let has_begun = next.is_some_and(|next| next <= self.closed && !paid_before(next));
		if !has_begun {
			self.restate((day, never), less(all, books), open)?;
		}
		let entered = largest.entry.filter(|_| largest.fixed);
		self.pending.push(Pending {
			figure: largest,
			date: next,
			left: entered.map_or(left, |(_, amount)| less(left, amount)),
			charges: left,
			unpaid: left,
			is_due: !paid_since && largest.transaction.is_none() && !largest.fixed,
		});
		Ok(())
	}

	/// While a loan is being paid, `all` is what is unpaid beyond the balance
	/// just after a day, whatever had built by then.
	fn restate(
		&mut self,
		(day, never): (CivilDate, bool),
		all: Money,
		open: Money,
	) -> Result<(), CoreError> {
		let mut left = all;
		for pending in &mut self.pending {
			if pending.figure.fixed {
				pending.left = Money::ZERO;
			} else {
				pending.left = pending.left.min(left);
				left = less(left, pending.left);
			}
		}
		let open = open.min(left);
		let (was, from) = (self.short_since, self.counts_from()?);
		let last = if never { day_before(day)? } else { day };
		self.covered = match self.covered {
			Covered::Days { from, .. } => Covered::Days {
				from: from.max(day),
				carried: open,
			},
			Covered::Months {
				next, taken, after, ..
			} if next > last => Covered::Months {
				next,
				taken,
				owing: open,
				after,
			},
			Covered::Months { .. } => Covered::Months {
				next: interest_day_from(day_after(last)?, self.loan.day)?,
				taken: Money::ZERO,
				owing: open,
				after: None,
			},
		};
		self.take_ahead();
		self.keep_short_since(was, from);
		self.move_since_payoff();
		Ok(())
	}

	/// Enters the figures whose stretch begins on a day, before its payments.
	pub(super) fn begin(&mut self, on: CivilDate) -> Result<(), CoreError> {
		let pending = std::mem::take(&mut self.pending);
		let (begun, later) = pending.into_iter().partition(|one| one.date == Some(on));
		self.pending = later;
		let begun: Vec<Pending> = begun;
		for one in begun {
			let amount = self.loan.unit.round(one.left);
			let unpaid = self.loan.unit.round(one.unpaid);
			let has = self.has_typed(one.figure).map(|has| {
				// One that is a cent off is left as it is, so the rows after it count it so.
				if self.loan.is_near(has, unpaid) {
					has
				} else {
					has.min(unpaid)
				}
			});
			let charges = if one.figure.fixed {
				self.loan.unit.round(one.charges)
			} else {
				amount
			};
			let since = one.figure.last_before()?;
			let after = self.back.iter().map(|back| back.on > since);
			let owes = after.map(|after| after.then_some(charges)).collect();
			let amount = self.give_back(has, charges, owes);
			self.place(one.figure, amount)?;
		}
		Ok(())
	}

	/// An entry on the loan that nothing asks for now comes to nothing.
	pub(super) fn place_unreached(&mut self) -> Result<(), CoreError> {
		let pending = self.pending.iter().map(|pending| pending.figure);
		let entered: Vec<&Figure> = pending
			.filter(|figure| figure.transaction.is_some())
			.collect();
		for figure in entered {
			self.place(figure, Money::ZERO)?;
		}
		Ok(())
	}

	/// What our own typed entry comes to in the balance now.
	pub(super) fn was_typed(&self, figure: &Figure) -> Option<Money> {
		let entry = figure
			.entry
			.filter(|_| !figure.fixed && figure.transaction.is_some());
		let entry = entry.map(|(_, amount)| amount);
		let before = self.loan.before.unpaid.get(&figure.id);
		entry.or(before.map(|(_, amount)| *amount))
	}

	/// The same for any booked entry, also one that is the person's.
	pub(super) fn has_typed(&self, figure: &Figure) -> Option<Money> {
		let entry = figure.entry.filter(|_| figure.transaction.is_some());
		let before = self.loan.before.unpaid.get(&figure.id);
		entry.or(before.copied()).map(|(_, amount)| amount)
	}

	/// What figures typed for earlier days ask of the next payment.
	pub(super) fn typed_due(&self) -> Money {
		if self.typed.is_some() {
			return Money::ZERO;
		}
		let due = self.pending.iter().filter(|pending| pending.is_due);
		due.fold(Money::ZERO, |sum, pending| more(sum, pending.left))
	}

	/// Carries what a payment can pay of the figures while it is counted.
	pub(super) fn carry_typed(&mut self) {
		let pending = self.pending.iter();
		let all = pending.fold(Money::ZERO, |sum, pending| more(sum, pending.left));
		let left = self.left_short();
		*left = more(*left, all);
		self.typed = Some(all);
	}

	/// Gives the figures back what the payment left of them.
	pub(super) fn leave_typed(&mut self) {
		let left = self.typed.take().unwrap_or(Money::ZERO);
		let carried = self.left_short();
		*carried = less(*carried, left);
		self.pay_typed(left);
	}

	/// Pays what the figures charge, whoever's their entries are: all of it when
	/// the payment has principal, and otherwise the oldest first.
	pub(super) fn pay_turns(&mut self, interest: Money, principal: Money, forgives: bool) {
		let (mut of_charges, mut of_unpaid) = (interest, interest);
		for pending in &mut self.pending {
			let pays = pending.unpaid.min(of_unpaid);
			pending.unpaid = if forgives {
				Money::ZERO
			} else {
				less(pending.unpaid, pays)
			};
			of_unpaid = less(of_unpaid, pays);
			let pays = pending.charges.min(of_charges);
			of_charges = less(of_charges, pays);
			pending.charges = if forgives || principal > Money::ZERO {
				Money::ZERO
			} else {
				less(pending.charges, pays)
			};
		}
	}

	/// Counts a payment made once nothing is owed, which pays no interest with
	/// its principal.
	pub(super) fn pay_over(&mut self, payment: &LoanPayment) -> Result<(), CoreError> {
		let was: Vec<Money> = self.pending.iter().map(|pending| pending.left).collect();
		self.pay(payment)?;
		for (pending, was) in self.pending.iter_mut().zip(was) {
			pending.left = was;
		}
		self.pay_only_typed(payment.interest, Money::ZERO);
		Ok(())
	}

	/// Settles the figures that have no entry in the balance.
	pub(super) fn settle_unpaid(&mut self) {
		let pending = self.pending.iter_mut();
		for one in pending.filter(|one| one.figure.transaction.is_none()) {
			(one.left, one.charges, one.unpaid) = (Money::ZERO, Money::ZERO, Money::ZERO);
		}
	}

	/// Leaves `left` of the figures, the oldest paid first.
	fn pay_typed(&mut self, left: Money) {
		let all = self.pending.iter();
		let all = all.fold(Money::ZERO, |sum, pending| more(sum, pending.left));
		let mut paid = less(all, left);
		for pending in &mut self.pending {
			let pays = pending.left.min(paid);
			pending.left = less(pending.left, pays);
			paid = less(paid, pays);
		}
	}

	/// Counts a payment from before the first day that is charged, which only
	/// pays what the person typed.
	pub(super) fn pay_only_typed(&mut self, interest: Money, principal: Money) {
		let all = self.pending.iter();
		let all = all.fold(Money::ZERO, |sum, pending| more(sum, pending.left));
		let left = if principal > Money::ZERO {
			Money::ZERO
		} else {
			less(all, interest)
		};
		self.pay_typed(left);
	}

	/// What the entries that are the person's and dated later carry of the
	/// figures they are for, also when a payoff's principal paid it.
	fn kept_carry(&self) -> Money {
		let kept = self.pending.iter().filter(|pending| pending.figure.fixed);
		kept.fold(Money::ZERO, |sum, pending| {
			let has = pending.figure.entry.map_or(Money::ZERO, |(_, has)| has);
			more(sum, has.min(pending.charges))
		})
	}

	/// What our own entries dated later stay at, with what a payoff gives back to
	/// them.
	fn entries_shown(&self) -> Result<Money, CoreError> {
		let mut all = Money::ZERO;
		for one in self.pending.iter().filter(|one| !one.figure.fixed) {
			let Some(has) = self.has_typed(one.figure) else {
				continue;
			};
			let since = one.figure.last_before()?;
			let given = self.back.iter().filter(|back| back.on > since);
			let given = given.fold(Money::ZERO, |sum, back| more(sum, back.left));
			all = more(all, more(one.left, less(has, one.left).min(given)));
		}
		Ok(all)
	}

	/// The added interest nothing covers by a day, of periods that ended before
	/// it and of figures from before it, whatever date theirs have. Of those
	/// whose entries are dated later, only what `kept` picks counts.
	fn in_books(
		&self,
		(day, never): (CivilDate, bool),
		without: &[&Figure],
		kept: impl Fn(&Figure) -> bool,
	) -> Result<Money, CoreError> {
		let counts = |figure: &Figure| Self::is_earlier(figure, (day, never), without);
		let waits = |figure: &Figure| {
			let mut pending = self.pending.iter();
			pending.any(|pending| pending.figure.id == figure.id)
		};
		let entered = |figure: &Figure| kept(figure) || !waits(figure);
		self.uncovered_in((day, never), counts, entered, None)
	}

	fn is_earlier(figure: &Figure, (day, never): (CivilDate, bool), without: &[&Figure]) -> bool {
		let earlier = figure.day < day || figure.day == day && figure.never_paid && !never;
		earlier && without.iter().all(|other| other.id != figure.id)
	}

	/// What a day's payments leave of the days before it when the row for them
	/// is dated that day, since they are made after it. `open` is what isn't in
	/// a row that stays, and `before` what is.
	fn left_of_own_row(
		&self,
		(day, never): (CivilDate, bool),
		counts: impl Fn(&Figure) -> bool,
		(before, open): (Money, Money),
	) -> Result<(Money, Money), CoreError> {
		let periods = self.loan.periods_before(day_after(day)?)?;
		if never || periods.iter().all(|(_, end, _)| *end != day) {
			return Ok((before, open));
		}
		let own = LoanRow {
			id: None,
			date: day,
			amount: more(before, open).checked_neg()?,
			adds: Some(Adds::Period(day)),
			paid: false,
			waits: true,
		};
		let none = |_: &Figure| false;
		let without = self.uncovered_in((day, never), &counts, none, None)?;
		let with = self.uncovered_in((day, never), &counts, none, Some(&own))?;
		let paid = less(more(before, open), less(with, without));
		Ok((less(before, less(paid, open)), less(open, paid)))
	}

	/// Has a figure from before the start wait for a day its entry didn't have.
	pub(super) fn redate(&mut self, figure: &'a Figure) -> Result<(), CoreError> {
		let (left, unpaid) = self.redated(figure)?;
		let entered = figure.entry.filter(|_| figure.fixed);
		self.pending.push(Pending {
			figure,
			date: self.loan.entry_date(figure),
			left: entered.map_or(left, |(_, amount)| less(left, amount)),
			charges: left,
			unpaid,
			is_due: false,
		});
		Ok(())
	}

	/// What no row has of it, less what payments before the start paid, and less
	/// only their interest parts.
	fn redated(&self, figure: &Figure) -> Result<(Money, Money), CoreError> {
		let about = (figure.day, figure.never_paid);
		let larger = self.loan.figures.iter().any(|other| {
			(other.day, other.never_paid) == about
				&& other.is_live()
				&& (other.all, &other.id) > (figure.all, &figure.id)
		});
		if larger {
			return Ok((Money::ZERO, Money::ZERO));
		}
		let (before, across, _) = self.across(figure.day, figure.never_paid)?;
		let before = more(before, across);
		let books = more(self.in_books(about, &[figure], |one| one.fixed)?, before);
		let books = books.min(self.owes(about, |other| Self::is_earlier(other, about, &[figure]))?);
		let mut left = less(figure.all, books);
		let mut unpaid = left;
		let since = self.loan.payments.iter();
		let since = since.filter(|paid| paid.on > figure.day);
		for paid in since.filter(|paid| Some(paid.on) < self.loan.last_paid) {
			left = if paid.principal > Money::ZERO && self.owed_before(paid.on)? > 0 {
				Money::ZERO
			} else {
				less(left, paid.interest)
			};
			unpaid = less(unpaid, paid.interest);
		}
		let unit = self.loan.unit;
		Ok((unit.round(left), unit.round(unpaid)))
	}

	/// `later` picks the figures whose entries count from after that day too, and
	/// `own` is counted as the row that ends on it.
	fn uncovered_in(
		&self,
		(day, never): (CivilDate, bool),
		counts: impl Fn(&Figure) -> bool,
		later: impl Fn(&Figure) -> bool,
		own: Option<&LoanRow>,
	) -> Result<Money, CoreError> {
		let on = if never { day_before(day)? } else { day };
		let typed = |id: &UnpaidFigureId, picks: &dyn Fn(&Figure) -> bool| {
			self.loan.figure(id).is_some_and(picks)
		};
		let rows = self.rows.iter().filter(|row| match &row.adds {
			None => true,
			Some(Adds::Period(end)) => *end < day,
			Some(Adds::Unpaid { figure, .. }) => typed(figure, &counts),
		});
		let rows: Vec<&LoanRow> = rows.chain(own).collect();
		let balances = Balances::new(rows.iter().copied(), self.loan.added, &self.capitalizes)?;
		let after = rows.iter().filter(|row| row.date > on);
		let after = after.filter(|row| match &row.adds {
			None => false,
			Some(Adds::Period(_)) => true,
			Some(Adds::Unpaid { figure, .. }) => typed(figure, &later),
		});
		let mut all = balances.uncovered(on);
		for row in after {
			all = more(all, row.amount.checked_abs()?);
		}
		Ok(all)
	}

	/// What is owed on a day with every row that adds interest, whatever its
	/// date, but only the entries of the figures `counts` picks. No more of those
	/// rows than this is unpaid.
	fn owes(
		&self,
		(day, never): About,
		counts: impl Fn(&Figure) -> bool,
	) -> Result<Money, CoreError> {
		let on = if never { day_before(day)? } else { day };
		let is_out = |id: &UnpaidFigureId| !self.loan.figure(id).is_some_and(&counts);
		let leaves_out = |adds: &Adds| match adds {
			Adds::Period(_) => false,
			Adds::Unpaid { figure, .. } => is_out(figure),
		};
		let mut left = i128::from(self.balances.balance(on));
		let (mut periods, mut unpaid) = (BTreeSet::new(), BTreeSet::new());
		for row in &self.rows {
			let Some(adds) = &row.adds else {
				continue;
			};
			match adds {
				Adds::Period(end) => drop(periods.insert(*end)),
				Adds::Unpaid { figure, .. } => drop(unpaid.insert(figure)),
			}
			let size = i128::from(row.amount.checked_abs()?.minor());
			if row.date > on && !leaves_out(adds) {
				left += size;
			} else if row.date <= on && leaves_out(adds) {
				left -= size;
			}
		}
		let before = &self.loan.before;
		let aside = before
			.periods
			.iter()
			.filter(|(end, _)| !periods.contains(end));
		let aside = aside.map(|(_, amount)| *amount);
		let typed = before.unpaid.iter();
		let typed = typed.filter(|(id, _)| !unpaid.contains(id) && !is_out(id));
		for amount in aside.chain(typed.map(|(_, (_, amount))| *amount)) {
			left += i128::from(amount.minor());
		}
		magnitude(left)
	}

	/// The interest from before `day` in the rows that stay as they are and run
	/// across it, by days and by whole months, or the last day of the row when
	/// the running figure has it.
	fn across(
		&self,
		day: CivilDate,
		never: bool,
	) -> Result<(Money, Money, Option<CivilDate>), CoreError> {
		self.across_of((day, never), |_| true)
	}

	fn across_of(
		&self,
		(day, never): (CivilDate, bool),
		picks: impl Fn(&InterestPeriod) -> bool,
	) -> Result<(Money, Money, Option<CivilDate>), CoreError> {
		let (mut before, mut across, mut running) = (Money::ZERO, Money::ZERO, None);
		for period in self.kept_from(day).filter(|period| picks(period)) {
			let kept = self.loan.kept_figure(period)?;
			let Some((figure, _)) = kept.filter(|_| period.status != PeriodStatus::Rejected) else {
				continue;
			};
			let days = self.days_of(period)?;
			if let Some(kept_up) = self.loan.workable.kept_up.get(&period.end)
				&& self.loan.splits_at(period, (day, never))
			{
				let above = (*kept_up).min(self.beyond_charges(period)?);
				let part = self.share_before(day, period, above)?;
				if self.loan.counts_days(period.end, period.holds) {
					before = more(before, part);
				} else {
					across = more(across, part);
				}
			}
			if !self.loan.splits_at(period, (day, never)) {
				if period.end == day && !never {
					let paid = self.back.iter().map(|back| back.left);
					before = more(before, less(figure, paid.fold(Money::ZERO, more)));
				} else if let Covered::Months { owing, .. } = self.covered {
					// `open_months` leaves what an earlier payment left short to the first.
					if across == Money::ZERO && self.short_is_held(Some(days.from)) {
						across = owing.min(figure);
					}
				}
				continue;
			}
			if days.from < day && self.loan.workable.ours.contains(&period.end) {
				running = Some(period.end);
			} else if days.from < day {
				let part = self.part_before((day, never), period, figure)?;
				if self.loan.counts_days(period.end, period.holds) {
					before = more(before, part);
				} else {
					across = more(across, part);
				}
			}
		}
		let ours = self.loan.periods.iter();
		let ours = ours.filter(|period| period.end >= day && picks(period));
		for period in ours.filter(|period| !self.loan.fixed.contains(&period.end)) {
			let Some(above) = self.by_payoffs.above.get(&period.end) else {
				continue;
			};
			let above = (*above).min(self.beyond_charges(period)?);
			let part = if self.loan.splits_at(period, (day, never)) {
				self.share_before(day, period, above)?
			} else if period.end == day && !never {
				above
			} else {
				continue;
			};
			if self.loan.counts_days(period.end, period.holds) {
				before = more(before, part);
			} else {
				across = more(across, part);
			}
		}
		Ok((before, across, running))
	}

	/// What of the days before `day` a payoff keeps out of our rows, since none
	/// before it comes to more than it did.
	fn kept_down_before(&self, (day, never): About) -> Result<Money, CoreError> {
		let mut all = Money::ZERO;
		for period in &self.loan.periods {
			let Some(below) = self.by_payoffs.below.get(&period.end) else {
				continue;
			};
			let part = if self.loan.splits_at(period, (day, never)) {
				self.share_before(day, period, *below)?
			} else if period.end == day && !never {
				*below
			} else {
				continue;
			};
			all = more(all, part);
		}
		Ok(all)
	}

	/// How far a row is above what its days charge before any payment. Interest a
	/// payment paid of them isn't in the row as well when a payoff keeps it up.
	fn beyond_charges(&self, period: &InterestPeriod) -> Result<Money, CoreError> {
		let has = self.has_period(period.end).unwrap_or(Money::ZERO);
		let own = period.transaction.as_ref();
		let others = self.rows.iter();
		let others = others.filter(|row| own.is_none() || row.id.as_ref() != own);
		let balances = Balances::new(others, self.loan.added, &self.capitalizes)?;
		let days = self.days_of(period)?;
		if let Some(charges) = self.charged(&balances, days)? {
			return Ok(less(has, charges));
		}
		let mut charges = Money::ZERO;
		let mut due = interest_day_from(day_after(days.from)?, self.loan.day)?;
		while self.due_before(due)? <= days.through {
			let figure = self.month(&balances, due)?;
			charges = more(charges, self.month_part(figure, due, days)?);
			due = self.due_after(due)?;
		}
		Ok(less(has, charges))
	}

	/// The part of an amount of a row's that is for its days before `day`, when
	/// each has the same.
	fn share_before(
		&self,
		day: CivilDate,
		period: &InterestPeriod,
		amount: Money,
	) -> Result<Money, CoreError> {
		let days = self.days_of(period)?;
		if day <= days.from {
			return Ok(Money::ZERO);
		}
		let earlier = self.loan.periods.iter().filter(|one| one.end < period.end);
		let earlier: Vec<HeldDays> = earlier.map(InterestPeriod::days).collect();
		let until = HeldDays {
			through: day_before(day)?.min(days.through),
			..days
		};
		let (before, whole) = (until.without(&earlier)?, days.without(&earlier)?.max(1));
		day_share(amount, before, whole, self.loan.unit)
	}

	/// What a row holds of the days before `day`: what we count to that day, and
	/// a share by days of what its figure is above or below ours. When we can't
	/// work ours out it is the row less the days since.
	fn part_before(
		&self,
		(day, never): About,
		period: &InterestPeriod,
		figure: Money,
	) -> Result<Money, CoreError> {
		let days = self.days_of(period)?;
		let earlier = self.loan.periods.iter().filter(|one| one.end < period.end);
		let earlier: Vec<HeldDays> = earlier.map(InterestPeriod::days).collect();
		let until = HeldDays {
			through: day_before(day)?,
			..days
		};
		let (before, whole) = (until.without(&earlier)?, days.without(&earlier)?.max(1));
		let share = |amount| day_share(amount, before, whole, self.loan.unit);
		let split = self.loan.workable.own.get(&(period.end, (day, never)));
		if let Some((worked_out, built)) = split {
			let running = less(*built, self.open_now(day, never, None)?);
			let in_place = self.by_payoffs.in_place.get(&period.end).copied();
			let most = more(figure, in_place.unwrap_or(Money::ZERO));
			let has = figure.max(most.min(*worked_out));
			let differs = share(has.checked_sub(*worked_out)?)?;
			let before = running.checked_add(differs)?;
			return Ok(before.max(Money::ZERO).min(most));
		}
		let since = HeldDays { from: day, ..days };
		if since.without(&earlier)? == since.without(&[])? {
			let own = period.transaction.as_ref();
			let others = self.rows.iter();
			let others = others.filter(|row| own.is_none() || row.id.as_ref() != own);
			let balances = Balances::new(others, self.loan.added, &self.capitalizes)?;
			if let Some(since) = self.charged(&balances, since)? {
				return Ok(less(figure, since));
			}
		}
		share(figure)
	}

	/// What is unpaid of the days before `day` in the `running` row across it,
	/// when that is in the balance, and what is in no row that stays.
	fn open_beside(
		&mut self,
		(day, never): About,
		running: Option<CivilDate>,
	) -> Result<(Money, Money), CoreError> {
		let open = self.open_by(day, never, running)?;
		let mut periods = self.loan.periods.iter();
		if !periods.any(|one| Some(one.end) == running && one.status == PeriodStatus::Booked) {
			return Ok((Money::ZERO, open));
		}
		let beside = self.open_now(day, never, None)?.min(open);
		Ok((less(open, beside), beside))
	}

	/// What had built by a day and is in no row before it, less what was paid of
	/// it. `running` is a row across it that is counted as if it weren't there.
	fn open_by(
		&mut self,
		day: CivilDate,
		never: bool,
		running: Option<CivilDate>,
	) -> Result<Money, CoreError> {
		self.ignored = running;
		let open = self.open_now(day, never, running);
		self.ignored = None;
		open
	}

	fn open_now(
		&self,
		day: CivilDate,
		never: bool,
		running: Option<CivilDate>,
	) -> Result<Money, CoreError> {
		let open = match self.covered {
			Covered::Days { .. } => self.period(&self.balances, day_before(day)?)?.0,
			Covered::Months { .. } => {
				let last = if never { day_before(day)? } else { day };
				let open = self.open_months(day, last, |_| true)?;
				if never {
					open
				} else {
					more(open, self.part_ending(day)?)
				}
			}
		};
		let paid = running.and_then(|end| self.paid_kept.get(&end).copied());
		let paid = more(self.paid_ahead(), paid.unwrap_or(Money::ZERO));
		Ok(less(open, paid))
	}

	/// What a stretch adds of a month for its last days when it ends on `day`,
	/// before the month is due, unless a row that stays as it is holds them.
	fn part_ending(&self, day: CivilDate) -> Result<Money, CoreError> {
		let due = interest_day_from(day, self.loan.day)?;
		let Covered::Months { next, taken, .. } = self.covered else {
			return Ok(Money::ZERO);
		};
		let periods = self.loan.periods_before(day_after(day)?)?;
		let ends = periods.iter().any(|(_, end, _)| *end == day);
		if !ends || due == day || due < next || self.loan.fixed.contains(&day) {
			return Ok(Money::ZERO);
		}
		let taken = if due == next { taken } else { Money::ZERO };
		let share = self.share(self.month(&self.balances, due)?, due, day)?;
		Ok(less(share, taken))
	}

	/// What is unpaid just after `on`, and what of it rows in the balance hold.
	fn stands(mut self, on: CivilDate, never: bool) -> Result<(Money, Money), CoreError> {
		let day = (on, never);
		let (before, across, running) = self.across(on, never)?;
		let books = self.uncovered_in(day, |_| true, |_| true, None)?;
		let (held, open) = self.open_beside(day, running)?;
		let open = more(more(across, held), open);
		let (before, left) = self.left_of_own_row(day, |_| true, (before, open))?;
		let owes = self.owes(day, |_| true)?;
		let mut all = more(more(books, before).min(owes), left);
		for pending in &self.pending {
			if pending.figure.transaction.is_none() {
				let kept = pending.figure.entry.filter(|_| pending.figure.fixed);
				all = more(all, kept.map_or(pending.left, |(_, amount)| amount));
			}
		}
		self.rows.clone_from(&self.loan.rows);
		let (before, across, _) = self.across_of(day, |period| period.transaction.is_some())?;
		let before = more(before, more(across, held));
		let books = self.uncovered_in(day, |_| true, |_| true, None)?;
		let has_it = |end: CivilDate| !self.loan.fixed.contains(&end) || running == Some(end);
		let periods = self.loan.periods_before(self.closed)?.into_iter();
		let mut ends = periods.map(|(_, end, _)| end);
		let holds = ends.find(|end| *end >= on && has_it(*end));
		let is_booked = |end| {
			let adds = Some(Adds::Period(end));
			self.rows.iter().any(|row| row.adds == adds)
		};
		let open = if holds.is_some_and(is_booked) {
			open
		} else {
			Money::ZERO
		};
		let (before, open) = self.left_of_own_row(day, |_| true, (before, open))?;
		let unit = self.loan.unit;
		let added = more(more(books, before).min(owes), open);
		Ok((unit.round(all), unit.round(added)))
	}
}
