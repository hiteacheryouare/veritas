use std::collections::BTreeMap;

use veritas_domain::{
	AccountInterest, BudgetData, Built, CategoryId, CivilDate, CoreError, DaysInYear, InterestKind,
	InterestPeriod, Money, PaidEvery, PeriodStatus, Posting, RateHistory, SavingsCompounding,
	SmallestUnit, Transaction, day_after, interest_day_from,
};

use super::periods::{Stretch, Tile, tile};

/// A tracked savings account's settings and the rows its interest is read from
/// (INT-5).
#[derive(Clone, Debug)]
pub(crate) struct SavingsInterest<'a> {
	pub(crate) posting: Posting,
	pub(crate) category: Option<&'a CategoryId>,
	paid_every: PaidEvery,
	compounding: SavingsCompounding,
	day: u8,
	periods_from: CivilDate,
	pub(crate) rates: RateHistory,
	unit: SmallestUnit,
	pub(crate) periods: Vec<InterestPeriod>,
	pub(crate) rows: Vec<&'a Transaction>,
	/// The balance at the end of each day that changes it.
	balances: Vec<(CivilDate, i64)>,
}

impl<'a> SavingsInterest<'a> {
	/// `None` for a loan's settings.
	pub(crate) fn of(
		budget: &'a BudgetData,
		settings: &'a AccountInterest,
		rows: Vec<&'a Transaction>,
	) -> Result<Option<Self>, CoreError> {
		let InterestKind::Savings {
			posting,
			paid_every,
			compounding,
			category,
		} = &settings.kind
		else {
			return Ok(None);
		};
		Ok(Some(SavingsInterest {
			posting: *posting,
			category: category.as_ref(),
			paid_every: *paid_every,
			compounding: *compounding,
			day: settings.interest_day,
			periods_from: settings.periods_from,
			rates: RateHistory::of(budget, &settings.account, compounding.a_year(*paid_every))?,
			unit: budget.format.smallest_unit(),
			periods: budget
				.periods_of(&settings.account)
				.filter(|period| {
					period.status != PeriodStatus::Held || period.end >= settings.accrue_from
				})
				.cloned()
				.collect(),
			balances: balances(&rows)?,
			rows,
		}))
	}

	fn last_day(&self, start: CivilDate) -> Result<CivilDate, CoreError> {
		let mut end = interest_day_from(start, self.day)?;
		for _ in 1..self.paid_every.months() {
			end = interest_day_from(day_after(end)?, self.day)?;
		}
		Ok(end)
	}

	fn stretches(&self, before: CivilDate) -> Result<Vec<Stretch>, CoreError> {
		let mut found: Vec<Stretch> = self
			.periods
			.iter()
			.filter(|period| period.end < self.periods_from && period.end < before)
			.map(|period| (period.start, period.end, period.status.into()))
			.collect();
		let days = (self.periods_from, None);
		let last_day = |start| self.last_day(start);
		let tiles = tile(&self.periods, days, before, last_day, |_, _| false)?;
		// One added before interest was turned on again still has its first days.
		found.extend(tiles.into_iter().map(|(start, end, state)| {
			let added = self.periods.iter().find(|period| period.end == end);
			let added = added.filter(|period| period.status == PeriodStatus::Booked);
			(
				added.map_or(start, |period| period.start.min(start)),
				end,
				state,
			)
		}));
		Ok(found)
	}

	/// Every period that ended before `today`, oldest first. Later ones are
	/// worked out as if the earlier were added (INT-6.2).
	pub(crate) fn tiles(&self, today: CivilDate) -> Result<Vec<Tile>, CoreError> {
		self.worked_out(self.stretches(today)?)
	}

	/// The period under way through `end`, for the last one before an account
	/// closes (INT-6.7).
	pub(crate) fn through(&self, end: CivilDate) -> Result<Option<Tile>, CoreError> {
		let mut stretches = self.stretches(end)?;
		let start = match stretches.last() {
			Some((_, last, _)) => day_after(*last)?.max(self.periods_from),
			None => self.periods_from,
		};
		if start > end || self.periods.iter().any(|period| period.end >= end) {
			return Ok(None);
		}
		stretches.push((start, end, super::TileState::Due));
		Ok(self.worked_out(stretches)?.pop())
	}

	fn worked_out(&self, stretches: Vec<Stretch>) -> Result<Vec<Tile>, CoreError> {
		let mut accepted = 0i64;
		let mut tiles = Vec::with_capacity(stretches.len());
		for (start, end, state) in stretches {
			let interest = self.interest(start, end, accepted)?;
			if state.open() {
				accepted = accepted
					.checked_add(interest.minor())
					.ok_or(CoreError::Overflow)?;
			}
			tiles.push(Tile {
				from: start,
				short: false,
				start,
				end,
				interest,
				state,
				holds: None,
				took: Money::ZERO,
				paid: Money::ZERO,
			});
		}
		Ok(tiles)
	}

	fn balance(&self, day: CivilDate) -> i64 {
		let after = self.balances.partition_point(|(date, _)| *date <= day);
		after
			.checked_sub(1)
			.and_then(|at| self.balances.get(at))
			.map_or(0, |(_, balance)| *balance)
	}

	/// A period's own row is left out, wherever it is dated (INT-3.6).
	fn interest(
		&self,
		start: CivilDate,
		end: CivilDate,
		accepted: i64,
	) -> Result<Money, CoreError> {
		let own = self
			.periods
			.iter()
			.find(|period| period.end == end)
			.and_then(|period| period.transaction.as_ref());
		let own: Vec<_> = self
			.rows
			.iter()
			.filter(|row| row.ids().any(|id| Some(id) == own))
			.map(|row| (row.date, row.amount.minor()))
			.collect();
		let mut built = Built::ZERO;
		let mut day = start;
		while day <= end {
			let own = own.iter().filter(|(date, _)| *date <= day);
			let base = own
				.map(|(_, amount)| *amount)
				.try_fold(self.balance(day), i64::checked_sub)
				.and_then(|base| base.checked_add(accepted))
				.ok_or(CoreError::Overflow)?;
			if let Some(rate) = self.rates.on(day)
				&& base > 0
			{
				let on = match self.compounding {
					SavingsCompounding::Daily => built,
					SavingsCompounding::WhenPaid => Built::ZERO,
				};
				let one = Built::day(Money::from_minor(base), on, rate, DaysInYear::D365)?;
				built = built.plus(one)?;
			}
			day = day_after(day)?;
		}
		built.rounded(self.unit)
	}
}

fn balances(rows: &[&Transaction]) -> Result<Vec<(CivilDate, i64)>, CoreError> {
	let mut days: BTreeMap<CivilDate, i64> = BTreeMap::new();
	for row in rows {
		let day = days.entry(row.date).or_default();
		*day = day
			.checked_add(row.amount.minor())
			.ok_or(CoreError::Overflow)?;
	}
	let mut balance = 0i64;
	days.into_iter()
		.map(|(date, change)| {
			balance = balance.checked_add(change).ok_or(CoreError::Overflow)?;
			Ok((date, balance))
		})
		.collect()
}
