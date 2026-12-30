use veritas_domain::{
	CivilDate, CoreError, HeldDays, InterestPeriod, Money, PeriodStatus, UnpaidFigureId, day_after,
	day_before,
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TileState {
	/// Ended, and nothing recorded what became of it.
	Due,
	/// Waits for the person (INT-6.5).
	Held,
	Booked,
	Rejected,
}

impl From<PeriodStatus> for TileState {
	fn from(status: PeriodStatus) -> Self {
		match status {
			PeriodStatus::Booked => TileState::Booked,
			PeriodStatus::Rejected => TileState::Rejected,
			PeriodStatus::Held => TileState::Held,
		}
	}
}

impl TileState {
	pub fn open(self) -> bool {
		matches!(self, TileState::Due | TileState::Held)
	}
}

/// A stretch of days whose interest is one row.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Tile {
	/// The first day it charges, which for a loan can be before its start.
	pub from: CivilDate,
	/// It also charges what an earlier payment left short, from days before
	/// `from`.
	pub short: bool,
	pub start: CivilDate,
	pub end: CivilDate,
	/// What it comes to now, as a magnitude.
	pub interest: Money,
	pub state: TileState,
	/// The days whose interest `interest` is. `None` for savings.
	pub holds: Option<HeldDays>,
	/// How much of it later payments may have paid while it waits (INT-4.1h).
	pub paid: Money,
	/// The unpaid interest a person typed that it is, instead of a period's.
	pub unpaid: Option<UnpaidFigureId>,
}

pub(crate) type Stretch = (CivilDate, CivilDate, TileState);

/// The periods from `from` that ended before `before`. One with a record keeps
/// the dates it was recorded with, and takes in the days before it unless it is
/// `apart` from them.
pub(crate) fn tile(
	records: &[InterestPeriod],
	(from, until): (CivilDate, Option<CivilDate>),
	before: CivilDate,
	last_day: impl Fn(CivilDate) -> Result<CivilDate, CoreError>,
	apart: impl Fn(&InterestPeriod, CivilDate) -> bool,
) -> Result<Vec<Stretch>, CoreError> {
	let inside = |date: CivilDate| until.is_none_or(|until| date <= until);
	let mut found = Vec::new();
	let mut start = from;
	while start < before && inside(start) {
		let stored = records
			.iter()
			.find(|period| period.end >= start && inside(period.end));
		let mut end = last_day(start)?;
		let mut state = TileState::Due;
		if let Some(until) = until {
			end = end.min(until);
		}
		if let Some(period) = stored {
			if period.start <= start || period.end <= end && !apart(period, start) {
				end = period.end;
				state = period.status.into();
			} else if period.start <= end {
				end = day_before(period.start)?;
			}
		}
		if end >= before {
			break;
		}
		found.push((start, end, state));
		start = day_after(end)?;
	}
	Ok(found)
}
