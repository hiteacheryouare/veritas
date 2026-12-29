use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	AccountId, BudgetData, CivilDate, CoreError, HeldDays, InterestPeriod, Money, PeriodStatus,
	Row, SplitRole, Transaction, days_between, interest_day_from,
};
use veritas_rules::{Entry, InterestBook, LinkedRows, TileState};

use super::spans::Removed;
use super::{put_period, remove_period};
use crate::transactions::{children, storable};

/// An interest row's date and amount, as a magnitude.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Figure {
	pub on: CivilDate,
	pub amount: Money,
}

/// An interest row a change dates or figures again.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Reworked {
	pub was: Figure,
	pub now: Figure,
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
		let entries = setup.entries(was, &ours)?;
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
	})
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

	fn after(&self, changes: &[Row], aside: &[&InterestPeriod]) -> BudgetData {
		let mut rows = changes.to_vec();
		for period in aside {
			rows.push(remove_period(period));
			rows.extend(self.data.interest_row(period).map(|row| gone(row.clone())));
		}
		crate::writes::applied(self.data, &rows)
	}

	/// What the loan owes interest for, once `aside` is set aside, through the
	/// month under way.
	fn entries(&self, changes: &[Row], aside: &[&InterestPeriod]) -> Result<Vec<Entry>, CoreError> {
		let after = self.after(changes, aside);
		let Some(settings) = after.tracked_interest(self.account) else {
			return Ok(Vec::new());
		};
		let through = interest_day_from(self.today, settings.interest_day)?;
		let linked = LinkedRows::new(&after);
		let book = InterestBook::of_account(&linked, self.today, self.account)?;
		let entries = book.entries_through(self.account, through)?.into_iter();
		Ok(entries.filter(|entry| entry.state.open()).collect())
	}

	/// Whether the new setup still charges every day a row the person answered
	/// for holds on that row's date.
	pub(super) fn still_charges(
		&self,
	) -> Result<impl Fn(&InterestPeriod) -> bool + use<>, CoreError> {
		let all = self.recorded();
		let entries = self.entries(self.will, &all)?;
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

	/// Works the rows of `redoes` out again wherever the two setups differ.
	/// `replaces` are those of the person's own figure that go with them. The
	/// rows of `gone` are already taken out by the change.
	pub(super) fn redo(
		&self,
		gone: &BTreeSet<CivilDate>,
		redoes: &BTreeSet<CivilDate>,
		replaces: &BTreeSet<CivilDate>,
	) -> Result<Redone, CoreError> {
		let recorded = self.recorded();
		let left = || {
			recorded
				.iter()
				.copied()
				.filter(|period| !gone.contains(&period.end))
		};
		let redoes = |period: &InterestPeriod| {
			redoes.contains(&period.end) || replaces.contains(&period.end)
		};
		let aside: Vec<_> = left().filter(|period| redoes(period)).collect();
		if left().next().is_none() {
			return Ok(Redone::default());
		}
		let was = self.entries(self.was, &aside)?;
		let will = self.entries(self.will, &aside)?;
		let mut redone = Redone {
			stays: self.stays(left().filter(|period| !is_ours(self.data, period)))?,
			..Redone::default()
		};
		let (mut out, mut waiting) = (Vec::new(), Vec::new());
		for period in aside {
			if period.status == PeriodStatus::Held {
				waiting.push(period);
				continue;
			}
			let (before, after) = (in_place(&was, period), in_place(&will, period));
			let figure = |entry: Option<&Entry>| entry.map(|entry| (entry.end, entry.amount));
			if replaces.contains(&period.end) || figure(before) != figure(after) {
				out.push(period);
			} else if let Some(now) = after.filter(|now| {
				now.end == period.end
					&& before.is_some_and(|was| {
						(was.start, was.holds, was.took_unpaid)
							!= (now.start, now.holds, now.took_unpaid)
					})
			}) {
				redone.rows.push(put_period(InterestPeriod {
					start: now.start,
					holds: now.holds,
					took_unpaid: now.took_unpaid,
					..period.clone()
				}));
			}
		}
		self.write(&mut redone, &out, &waiting)?;
		Ok(redone)
	}

	/// Takes `out` off the loan and writes what is owed in its place.
	fn write(
		&self,
		redone: &mut Redone,
		out: &[&InterestPeriod],
		waiting: &[&InterestPeriod],
	) -> Result<(), CoreError> {
		let aside: Vec<_> = out.iter().chain(waiting).copied().collect();
		if aside.is_empty() {
			return Ok(());
		}
		let with_dates = [self.will, &redone.rows].concat();
		let mut owed = self.entries(&with_dates, &aside)?;
		let (mut held, mut puts) = (Vec::new(), Vec::new());
		let days_in = |entry: &Entry, periods: &[&InterestPeriod]| -> i64 {
			periods.iter().map(|period| shares(period, entry)).sum()
		};
		let waits = |entry: &Entry| days_in(entry, waiting) > days_in(entry, out);
		for period in waiting {
			let same = |entry: &Entry| {
				(entry.start, entry.end) == (period.start, period.end) && waits(entry)
			};
			if owed.iter().any(same) {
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

	/// The rows that would have another date or amount if they were ours.
	fn stays<'p>(
		&self,
		fixed: impl Iterator<Item = &'p InterestPeriod>,
	) -> Result<Vec<Stays>, CoreError> {
		let start = self.data.account_interest.get(self.account);
		let start = start.map(|settings| settings.counts_from()).transpose()?;
		let fixed: Vec<_> = fixed
			.filter(|period| start.is_some_and(|start| !period.is_settled(start)))
			.filter_map(|period| Some((period, self.data.interest_row(period)?)))
			.collect();
		if fixed.is_empty() {
			return Ok(Vec::new());
		}
		let all = self.recorded();
		let (was, will) = (
			self.entries(self.was, &all)?,
			self.entries(self.will, &all)?,
		);
		let differs = |period: &InterestPeriod| {
			let figure = |entry: Option<&Entry>| entry.map(|entry| (entry.end, entry.amount));
			figure(in_place(&was, period)) != figure(in_place(&will, period))
		};
		let fixed = fixed.into_iter().filter(|(period, _)| differs(period));
		fixed
			.map(|(_, row)| {
				Ok(Stays {
					row: magnitude(row.date, row.amount)?,
					why: if row.reconciled {
						Fixed::Reconciled
					} else if row.cleared {
						Fixed::Cleared
					} else {
						Fixed::OwnFigure
					},
				})
			})
			.collect()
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
