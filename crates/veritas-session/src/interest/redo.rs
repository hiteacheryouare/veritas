use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	AccountId, BudgetData, CivilDate, CoreError, HeldDays, InterestKind, InterestPeriod,
	LoanMethod, Money, PeriodStatus, Row, SplitRole, Transaction, UnpaidFigure, UnpaidFigureId,
	days_between, interest_day_from,
};
use veritas_rules::{Before, Entry, InterestBook, LinkedRows, TileState, day_share};

use super::spans::Removed;
use super::unpaid::{deleted, put_unpaid, without_entry};
use super::{invalid, put_period, remove_period, words};
use crate::transactions::{children, storable};

/// An interest row's date and amount, as a magnitude.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Figure {
	pub on: CivilDate,
	pub amount: Money,
	/// It is unpaid interest the person typed, not a period's (INT-11.1).
	pub is_unpaid: bool,
}

/// An interest row a change dates or figures again.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Reworked {
	pub was: Figure,
	pub now: Figure,
}

impl Reworked {
	/// Oldest first, and a period's before what the person typed.
	pub(super) fn order(&self) -> (CivilDate, CivilDate, bool) {
		(self.was.on, self.now.on, self.was.is_unpaid)
	}
}

/// Why a row stays as it is.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Fixed {
	Cleared,
	Reconciled,
	OwnFigure,
}

/// A row that stays though the setup would date or figure it another way.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Stays {
	pub row: Figure,
	pub why: Fixed,
}

/// What a change to a loan's setup does to the interest already on it
/// (INT-6.15).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Redone {
	pub rows: Vec<Row>,
	pub reworked: Vec<Reworked>,
	pub removed: Removed,
	pub stays: Vec<Stays>,
}

/// A loan's setup before a change and after it, each as rows on the same
/// budget.
pub(super) struct Setups<'a> {
	pub(super) data: &'a BudgetData,
	pub(super) account: &'a AccountId,
	pub(super) today: CivilDate,
	/// A rate corrected with it, which isn't part of the setup.
	pub(super) was: &'a [Row],
	pub(super) will: &'a [Row],
}

/// Whether we worked a period out and nobody has answered for it since, so a
/// change to the setup can work it out again. One from before the day interest
/// counted from can't be.
pub(super) fn is_ours(data: &BudgetData, period: &InterestPeriod) -> bool {
	let settings = data.account_interest.get(&period.account);
	let start = settings.and_then(|settings| settings.counts_from().ok());
	if start.is_none_or(|start| period.is_settled(start)) {
		return false;
	}
	match period.status {
		PeriodStatus::Booked => data.estimate_row(period).is_some(),
		PeriodStatus::Held => period.computed.is_none(),
		PeriodStatus::Rejected => false,
	}
}

/// The last days of the periods [`is_ours`] is true of, but for a row the setup
/// wouldn't give by itself: one from an earlier setup's start, which `was`,
/// a rate corrected with the change, doesn't alter.
pub(super) fn ours(
	data: &BudgetData,
	account: &AccountId,
	today: CivilDate,
	was: &[Row],
) -> Result<BTreeSet<CivilDate>, CoreError> {
	let setup = Setups {
		was,
		..Setups::new(data, account, today, &[])
	};
	let mut ours = setup.recorded();
	ours.retain(|period| is_ours(data, period));
	// Once one is found it stays on the loan, since the days it holds decide
	// which days the rows after it do.
	loop {
		let entries = setup.entries(was, &ours.as_slice().into())?.periods;
		let strays = |period: &&InterestPeriod| {
			period.status != PeriodStatus::Held && !gives(&entries, period)
		};
		let Some(first) = ours.iter().position(strays) else {
			return Ok(ours.into_iter().map(|period| period.end).collect());
		};
		ours.remove(first);
	}
}

fn gives(entries: &[Entry], period: &InterestPeriod) -> bool {
	let mut same = entries.iter().filter(|entry| entry.end == period.end);
	same.any(|entry| match (period.holds, entry.holds) {
		(Some(was), Some(now)) => now.through == was.through && now.from >= was.from,
		(was, _) => was.is_none(),
	})
}

fn days_of(start: CivilDate, end: CivilDate, holds: Option<HeldDays>) -> (CivilDate, CivilDate) {
	holds.map_or((start, end), |days| (days.from, days.through))
}

fn shared(one: (CivilDate, CivilDate), other: (CivilDate, CivilDate)) -> i64 {
	let (from, through) = (one.0.max(other.0), one.1.min(other.1));
	if through < from {
		return 0;
	}
	days_between(from, through) + 1
}

fn shares(period: &InterestPeriod, entry: &Entry) -> i64 {
	shared(
		days_of(period.start, period.end, period.holds),
		days_of(entry.start, entry.end, entry.holds),
	)
}

fn nearest<'e>(entries: &'e [Entry], period: &InterestPeriod) -> Option<&'e Entry> {
	let with = |entry: &&Entry| shares(period, entry);
	let near = entries.iter().filter(|entry| with(entry) > 0);
	near.max_by_key(|entry| (with(entry), entry.end == period.end))
}

/// What a setup gives in a period's place: its own date's entry, since one
/// around days another row holds can share more with that row's.
fn in_place<'e>(entries: &'e [Entry], period: &InterestPeriod) -> Option<&'e Entry> {
	let same = |entry: &&Entry| entry.end == period.end && shares(period, entry) > 0;
	let same = entries.iter().find(same);
	same.or_else(|| nearest(entries, period))
}

pub(super) fn magnitude(on: CivilDate, amount: Money) -> Result<Figure, CoreError> {
	Ok(Figure {
		on,
		amount: amount.checked_abs()?,
		is_unpaid: false,
	})
}

pub(super) fn unpaid(on: CivilDate, amount: Money) -> Result<Figure, CoreError> {
	Ok(Figure {
		is_unpaid: true,
		..magnitude(on, amount)?
	})
}

/// What a setup asks for, without what is answered already.
struct Owed {
	periods: Vec<Entry>,
	/// The entries of what the person typed as unpaid.
	unpaid: Vec<Entry>,
}

impl Owed {
	/// The date and amount a figure's entry has. `None` when it has none.
	fn unpaid(&self, id: &UnpaidFigureId) -> Option<(CivilDate, Money)> {
		let mut entries = self.unpaid.iter();
		let entry = entries.find(|entry| entry.unpaid.as_ref() == Some(id))?;
		let has_any = entry.amount != Money::ZERO;
		has_any.then_some((entry.end, entry.amount))
	}
}

/// Interest taken off a loan while it is worked out again.
#[derive(Clone, Debug, Default)]
struct Aside<'p> {
	periods: Vec<&'p InterestPeriod>,
	unpaid: BTreeSet<UnpaidFigureId>,
}

impl<'p> From<&[&'p InterestPeriod]> for Aside<'p> {
	fn from(periods: &[&'p InterestPeriod]) -> Self {
		Aside {
			periods: periods.to_vec(),
			unpaid: BTreeSet::new(),
		}
	}
}

/// What the person typed with a change.
#[derive(Clone, Debug, Default)]
pub(super) struct Typed {
	/// The figures they typed as unpaid.
	pub(super) said: BTreeSet<UnpaidFigureId>,
	/// A cleared entry it would change refuses it.
	pub(super) refuses: bool,
}

impl<'a> Setups<'a> {
	pub(super) fn new(
		data: &'a BudgetData,
		account: &'a AccountId,
		today: CivilDate,
		will: &'a [Row],
	) -> Self {
		Setups {
			data,
			account,
			today,
			was: &[],
			will,
		}
	}

	fn after(&self, changes: &[Row], aside: &Aside) -> BudgetData {
		let mut rows = changes.to_vec();
		for period in &aside.periods {
			rows.push(remove_period(period));
			rows.extend(self.data.interest_row(period).map(|row| gone(row.clone())));
		}
		if !aside.unpaid.is_empty() {
			let changed = crate::writes::applied(self.data, changes);
			for figure in changed.unpaid_of(self.account) {
				if aside.unpaid.contains(&figure.id) {
					rows.push(put_unpaid(without_entry(figure)));
				}
			}
			rows.extend(self.typed_rows(aside).map(|(_, row)| gone(row.clone())));
		}
		crate::writes::applied(self.data, &rows)
	}

	/// The rows of the figures in `aside`.
	fn typed_rows<'s>(
		&'s self,
		aside: &'s Aside,
	) -> impl Iterator<Item = (&'a UnpaidFigure, &'a Transaction)> + use<'s, 'a> {
		let figures = self.data.unpaid_of(self.account).into_iter();
		let figures = figures.filter(|figure| aside.unpaid.contains(&figure.id));
		figures.filter_map(|figure| Some((figure, self.data.unpaid_row(figure)?)))
	}

	/// What the rows in `aside` came to.
	fn before(&self, aside: &Aside) -> Result<Before, CoreError> {
		let mut before = Before::default();
		for period in &aside.periods {
			if let Some(row) = self.data.interest_row(period) {
				before.periods.insert(period.end, row.amount.checked_abs()?);
			}
		}
		for (figure, row) in self.typed_rows(aside) {
			let amount = row.amount.checked_abs()?;
			before.unpaid.insert(figure.id.clone(), (row.date, amount));
		}
		Ok(before)
	}

	/// What the loan owes interest for, once `aside` is set aside, through the
	/// month under way.
	fn entries(&self, changes: &[Row], aside: &Aside) -> Result<Owed, CoreError> {
		let after = self.after(changes, aside);
		let Some(settings) = after.tracked_interest(self.account) else {
			return Ok(Owed {
				periods: Vec::new(),
				unpaid: Vec::new(),
			});
		};
		let through = interest_day_from(self.today, settings.interest_day)?;
		let linked = LinkedRows::new(&after);
		let worked_out = |before: Before| -> Result<Owed, CoreError> {
			let book = InterestBook::of_account(&linked, self.today, self.account)?;
			let book = book.as_before(self.account, before);
			let entries = book.entries_through(self.account, through)?.into_iter();
			let open = entries.filter(|entry| entry.state.open());
			let (unpaid, periods) = open.partition(|entry| entry.unpaid.is_some());
			Ok(Owed { periods, unpaid })
		};
		let before = self.before(aside)?;
		let owed = worked_out(before.clone())?;
		let moved = self.moved(&before, aside, (&owed.periods, &after))?;
		if moved == before.periods {
			return Ok(owed);
		}
		worked_out(Before {
			periods: moved,
			..before
		})
	}

	/// What the rows in `aside` came to, by the dates they have now, without the
	/// days nothing adds interest for any more. The first row of a monthly loan's
	/// stretch has its whole month.
	fn moved(
		&self,
		before: &Before,
		aside: &Aside,
		(entries, after): (&[Entry], &BudgetData),
	) -> Result<BTreeMap<CivilDate, Money>, CoreError> {
		let takes = pairs(self.data, &aside.periods, entries);
		let settings = after.tracked_interest(self.account);
		let by_month = settings.is_some_and(|settings| {
			matches!(
				settings.kind,
				InterestKind::Loan {
					method: LoanMethod::Monthly,
					..
				}
			)
		});
		let months = entries.iter().filter(|_| by_month);
		let months: Vec<HeldDays> = months.filter_map(|entry| entry.holds).collect();
		let mut moved = BTreeMap::new();
		for period in &aside.periods {
			let Some(amount) = before.periods.get(&period.end) else {
				continue;
			};
			let days = period.days();
			let outside = |data: &BudgetData, months: &[HeldDays]| {
				let spans = data.spans_of(self.account);
				let spans = spans.map(|span| HeldDays {
					from: span.from,
					through: span.until.unwrap_or(days.through).max(span.from),
				});
				let months = months.iter().copied();
				days.without(&spans.chain(months).collect::<Vec<_>>())
			};
			let whole = days.without(&[])?;
			let lost = outside(after, &months)? - outside(self.data, &[])?;
			let lost = lost.clamp(0, whole);
			let unit = self.data.format.smallest_unit();
			let left = day_share(*amount, whole - lost, whole.max(1), unit)?;
			if left > Money::ZERO {
				let at = takes.get(&period.end).map(|at| entries[*at].end);
				moved.insert(at.unwrap_or(period.end), left);
			}
		}
		Ok(moved)
	}

	/// Whether the new setup still charges every day a row the person answered
	/// for holds on that row's date.
	pub(super) fn still_charges(
		&self,
	) -> Result<impl Fn(&InterestPeriod) -> bool + use<>, CoreError> {
		let all = self.recorded();
		let entries = self.entries(self.will, &all.as_slice().into())?.periods;
		Ok(move |period: &InterestPeriod| {
			let Some(days) = period.holds else {
				return false;
			};
			let whole = days_between(days.from, days.through) + 1;
			let mut same = entries.iter().filter(|entry| entry.end == period.end);
			same.any(|entry| shares(period, entry) == whole)
		})
	}

	fn recorded(&self) -> Vec<&InterestPeriod> {
		let periods = self.data.periods_of(self.account);
		periods
			.filter(|period| period.status != PeriodStatus::Rejected)
			.collect()
	}

	/// Works the rows of `redoes` out again wherever the two setups differ, with
	/// our entries for what the person typed as unpaid. The rows of `gone` are
	/// already taken out by the change.
	pub(super) fn redo(
		&self,
		gone: &BTreeSet<CivilDate>,
		redoes: &BTreeSet<CivilDate>,
		typed: &Typed,
	) -> Result<Redone, CoreError> {
		let recorded = self.recorded();
		let left = || {
			recorded
				.iter()
				.copied()
				.filter(|period| !gone.contains(&period.end))
		};
		let periods: Vec<_> = left()
			.filter(|period| redoes.contains(&period.end))
			.collect();
		let aside = Aside {
			periods,
			unpaid: self.typed_ours(),
		};
		let mut figures = self.data.unpaid_of(self.account).into_iter();
		let has_typed = figures.any(|figure| self.data.unpaid_row(figure).is_some());
		if left().next().is_none() && !has_typed {
			return Ok(Redone::default());
		}
		let was = self.entries(self.was, &aside)?;
		let will = self.entries(self.will, &aside)?;
		let mut redone = Redone {
			stays: self.stays(left().filter(|period| !is_ours(self.data, period)), typed)?,
			..Redone::default()
		};
		let (mut out, mut waiting) = (Vec::new(), Vec::new());
		let changed = aside
			.unpaid
			.iter()
			.filter(|id| typed.said.contains(*id) || was.unpaid(id) != will.unpaid(id));
		let changed: BTreeSet<UnpaidFigureId> = changed.cloned().collect();
		let (was, will) = (was.periods, will.periods);
		for period in aside.periods {
			if period.status == PeriodStatus::Held {
				waiting.push(period);
				continue;
			}
			let (before, after) = (in_place(&was, period), in_place(&will, period));
			let figure = |entry: Option<&Entry>| entry.map(|entry| (entry.end, entry.amount));
			if figure(before) != figure(after) {
				out.push(period);
			} else if let Some(now) = after.filter(|now| {
				now.end == period.end
					&& before.is_some_and(|was| (was.start, was.holds) != (now.start, now.holds))
			}) {
				redone.rows.push(put_period(InterestPeriod {
					start: now.start,
					holds: now.holds,
					..period.clone()
				}));
			}
		}
		self.write(&mut redone, (&out, &waiting), (changed, typed))?;
		redone.reworked.sort_by_key(Reworked::order);
		redone.removed.dates.sort_unstable();
		Ok(redone)
	}

	/// Takes `out` off the loan and writes what is owed in its place.
	fn write(
		&self,
		redone: &mut Redone,
		(out, waiting): (&[&InterestPeriod], &[&InterestPeriod]),
		(unpaid, typed): (BTreeSet<UnpaidFigureId>, &Typed),
	) -> Result<(), CoreError> {
		let aside = Aside {
			periods: out.iter().chain(waiting).copied().collect(),
			unpaid,
		};
		if aside.periods.is_empty() && aside.unpaid.is_empty() {
			return Ok(());
		}
		let with_dates = [self.will, &redone.rows].concat();
		let owed = self.entries(&with_dates, &aside)?;
		self.write_unpaid(redone, (&aside, typed), &owed)?;
		let mut owed = owed.periods;
		let (mut held, mut puts) = (Vec::new(), Vec::new());
		let days_in = |entry: &Entry, periods: &[&InterestPeriod]| -> i64 {
			periods.iter().map(|period| shares(period, entry)).sum()
		};
		let waits = |entry: &Entry| days_in(entry, waiting) > days_in(entry, out);
		for period in waiting {
			let same = |entry: &Entry| {
				(entry.start, entry.end) == (period.start, period.end) && waits(entry)
			};
			if period.computed.is_none() && owed.iter().any(same) {
				held.push(period.end);
			} else {
				redone.rows.push(remove_period(period));
			}
		}
		owed.retain(|entry| {
			let waits = waits(entry);
			if waits && !held.contains(&entry.end) {
				puts.push(put_period(entry.record(PeriodStatus::Held, None, None)));
			}
			!waits
				&& entry.end < self.today
				&& entry.state == TileState::Due
				&& entry.amount != Money::ZERO
		});
		let takes = pairs(self.data, out, &owed);
		for period in out {
			redone.rows.push(remove_period(period));
			let Some(row) = self.data.interest_row(period) else {
				continue;
			};
			let was = magnitude(row.date, row.amount)?;
			let Some(entry) = takes.get(&period.end).map(|at| &owed[*at]) else {
				let lines = children(self.data, &row.id).into_iter();
				let rows = std::iter::once(row).chain(lines);
				redone.rows.extend(rows.map(|row| gone(row.clone())));
				redone.removed.dates.push(was.on);
				redone.removed.total = redone.removed.total.checked_add(was.amount)?;
				continue;
			};
			let now = magnitude(entry.end, entry.amount)?;
			let unit = self.data.format.smallest_unit();
			let ours = period.computed.is_some();
			let whole = if ours {
				unit.round(was.amount)
			} else {
				was.amount
			};
			let same = now.on == was.on && now.amount == whole;
			let figure = if same { row.amount } else { entry.amount };
			if !same {
				redone.reworked.push(Reworked { was, now });
				redone.rows.push(Row::Transaction(Transaction {
					date: entry.end,
					amount: storable(entry.amount)?,
					..row.clone()
				}));
			}
			let id = Some(row.id.clone());
			puts.push(put_period(entry.record(
				PeriodStatus::Booked,
				id,
				Some(figure),
			)));
		}
		redone.rows.extend(puts);
		Ok(())
	}

	/// The figures whose entry is ours once the change is made.
	fn typed_ours(&self) -> BTreeSet<UnpaidFigureId> {
		let changed = crate::writes::applied(self.data, self.will);
		let figures = changed.unpaid_of(self.account).into_iter();
		let ours = figures.filter(|figure| changed.unpaid_estimate(figure).is_some());
		ours.map(|figure| figure.id.clone()).collect()
	}

	/// Dates and figures our entries for what the person typed as unpaid again.
	/// One moved into days that are reconciled waits (INT-6.5).
	fn write_unpaid(
		&self,
		redone: &mut Redone,
		(aside, typed): (&Aside, &Typed),
		owed: &Owed,
	) -> Result<(), CoreError> {
		let changed = crate::writes::applied(self.data, self.will);
		for (old, row) in self.typed_rows(aside) {
			let key = (self.account.clone(), old.id.clone());
			let Some(figure) = changed.unpaid_figures.get(&key) else {
				continue;
			};
			let was = unpaid(row.date, row.amount)?;
			let now = owed.unpaid(&old.id).filter(|(on, _)| *on <= self.today);
			let mut entries = owed.unpaid.iter();
			let is_reconciled = entries.any(|entry| {
				entry.unpaid.as_ref() == Some(&old.id)
					&& entry.reconciled.is_some()
					&& entry.end != row.date
			});
			let Some((on, amount)) = now.filter(|_| !is_reconciled) else {
				redone.rows.extend(deleted(self.data, row));
				redone.removed.dates.push(was.on);
				redone.removed.total = redone.removed.total.checked_add(was.amount)?;
				let (status, computed) = if now.is_some() {
					(PeriodStatus::Held, None)
				} else {
					(PeriodStatus::Booked, Some(Money::ZERO))
				};
				redone.rows.push(put_unpaid(UnpaidFigure {
					status,
					computed,
					..without_entry(figure)
				}));
				continue;
			};
			let now = unpaid(on, amount)?;
			// What a row holds of the days before a payment can be off by that much.
			let unit = self.data.format.smallest_unit();
			let near = unit.times(1).minor().unsigned_abs();
			let apart = now.amount.minor().abs_diff(unit.round(was.amount).minor());
			let is_said = typed.said.contains(&old.id);
			let same = now.on == was.on && (apart == 0 || !is_said && apart <= near);
			if !same {
				redone.reworked.push(Reworked { was, now });
				redone.rows.push(Row::Transaction(Transaction {
					date: on,
					amount: storable(amount)?,
					..row.clone()
				}));
			}
			redone.rows.push(put_unpaid(UnpaidFigure {
				computed: Some(if same { row.amount } else { amount }),
				..figure.clone()
			}));
		}
		Ok(())
	}

	/// The entries for what the person typed as unpaid that are theirs by now,
	/// and would have another date or amount if they were ours. A cleared one
	/// refuses what they typed (INT-11.1).
	fn unpaid_stays(
		&self,
		typed: &Typed,
		was: &Owed,
		will: &Owed,
	) -> Result<Vec<Stays>, CoreError> {
		let ours = self.typed_ours();
		let mut stays = Vec::new();
		for figure in self.data.unpaid_of(self.account) {
			let row = self.data.unpaid_row(figure);
			let Some(row) = row.filter(|_| !ours.contains(&figure.id)) else {
				continue;
			};
			let is_said = typed.said.contains(&figure.id);
			let has = (row.date, row.amount);
			let before = if is_said {
				Some(has)
			} else {
				was.unpaid(&figure.id)
			};
			let after = will.unpaid(&figure.id);
			let near = |one: Money, other: Money| {
				let unit = self.data.format.smallest_unit().times(1).minor();
				is_said && one.minor().abs_diff(other.minor()) <= unit.unsigned_abs()
			};
			let same = match (before, after) {
				(Some((was, one)), Some((now, other))) => {
					was == now && (one == other || near(one, other))
				}
				(Some((_, one)), None) => near(one, Money::ZERO),
				(None, None) => true,
				(None, Some(_)) => false,
			};
			if same {
				continue;
			}
			if typed.refuses && (row.cleared || row.reconciled) {
				let is_moved = before.zip(after).is_some_and(|(was, now)| was.0 != now.0);
				return Err(invalid(if row.reconciled {
					words::unpaid_reconciled(row.date)
				} else if is_moved {
					words::unpaid_stays_put(row.date)
				} else {
					words::unpaid_cleared(row.date)
				}));
			}
			stays.push(Stays {
				row: unpaid(row.date, row.amount)?,
				why: fixed(row),
			});
		}
		Ok(stays)
	}

	/// The rows that would have another date or amount if they were ours.
	fn stays<'p>(
		&self,
		fixed: impl Iterator<Item = &'p InterestPeriod>,
		typed: &Typed,
	) -> Result<Vec<Stays>, CoreError> {
		let start = self.data.account_interest.get(self.account);
		let start = start.map(|settings| settings.counts_from()).transpose()?;
		let fixed: Vec<_> = fixed
			.filter(|period| start.is_some_and(|start| !period.is_settled(start)))
			.filter_map(|period| Some((period, self.data.interest_row(period)?)))
			.collect();
		let figures = self.data.unpaid_of(self.account).into_iter();
		let figures = figures.filter(|figure| self.data.unpaid_row(figure).is_some());
		let unpaid: BTreeSet<_> = figures.map(|figure| figure.id.clone()).collect();
		if fixed.is_empty() && unpaid.is_empty() {
			return Ok(Vec::new());
		}
		let all = Aside {
			periods: self.recorded(),
			unpaid,
		};
		let (was, will) = (
			self.entries(self.was, &all)?,
			self.entries(self.will, &all)?,
		);
		let mut stays = self.unpaid_stays(typed, &was, &will)?;
		let (was, will) = (was.periods, will.periods);
		let differs = |period: &InterestPeriod| {
			let figure = |entry: Option<&Entry>| entry.map(|entry| (entry.end, entry.amount));
			figure(in_place(&was, period)) != figure(in_place(&will, period))
		};
		let fixed = fixed.into_iter().filter(|(period, _)| differs(period));
		for (_, row) in fixed {
			stays.push(Stays {
				row: magnitude(row.date, row.amount)?,
				why: self::fixed(row),
			});
		}
		Ok(stays)
	}
}

fn fixed(row: &Transaction) -> Fixed {
	if row.reconciled {
		Fixed::Reconciled
	} else if row.cleared {
		Fixed::Cleared
	} else {
		Fixed::OwnFigure
	}
}

fn gone(row: Transaction) -> Row {
	Row::Transaction(Transaction {
		tombstone: true,
		..row
	})
}

/// Which of `owed` each row is changed to, by the row's end: the one it shares
/// the most days with. Of several rows for one, the row of that date is, or the
/// one that shares more. One split into lines has figures of its own, so it
/// isn't changed.
fn pairs(data: &BudgetData, out: &[&InterestPeriod], owed: &[Entry]) -> BTreeMap<CivilDate, usize> {
	let whole = |period: &&&InterestPeriod| {
		let row = data.interest_row(period);
		row.is_some_and(|row| row.split == SplitRole::None)
	};
	let mut asking: Vec<&InterestPeriod> = out.iter().filter(whole).copied().collect();
	let mut taken: BTreeMap<usize, &InterestPeriod> = BTreeMap::new();
	while let Some(period) = asking.pop() {
		let claim = |period: &InterestPeriod, at: usize| {
			let entry: &Entry = &owed[at];
			(period.end == entry.end, shares(period, entry))
		};
		let open = (0..owed.len()).filter(|at| {
			let holder = taken.get(at);
			shares(period, &owed[*at]) > 0
				&& holder.is_none_or(|holder| claim(period, *at) > claim(holder, *at))
		});
		let best = open.max_by_key(|at| {
			let (same, days) = claim(period, *at);
			(days, same)
		});
		asking.extend(best.and_then(|at| taken.insert(at, period)));
	}
	taken
		.into_iter()
		.map(|(at, period)| (period.end, at))
		.collect()
}
