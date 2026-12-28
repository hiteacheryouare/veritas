use chrono::Days;

use crate::{CivilDate, CoreError, YearMonth};

/// The interest day of a month that may be too short for it (INT-1).
fn in_month(month: YearMonth, day: u8) -> Result<CivilDate, CoreError> {
	let last = day_before(month.offset(1)?.first_day())?.day();
	CivilDate::new(month.year(), month.month(), u32::from(day.max(1)).min(last))
}

/// The first interest day on or after `date`.
pub fn interest_day_from(date: CivilDate, day: u8) -> Result<CivilDate, CoreError> {
	let this = in_month(date.year_month(), day)?;
	if this >= date {
		return Ok(this);
	}
	in_month(date.year_month().offset(1)?, day)
}

/// The last interest day on or before `date`.
pub fn interest_day_until(date: CivilDate, day: u8) -> Result<CivilDate, CoreError> {
	let this = in_month(date.year_month(), day)?;
	if this <= date {
		return Ok(this);
	}
	in_month(date.year_month().offset(-1)?, day)
}

pub fn day_after(date: CivilDate) -> Result<CivilDate, CoreError> {
	date.naive()
		.checked_add_days(Days::new(1))
		.map(CivilDate::from)
		.ok_or(CoreError::Overflow)
}

pub fn day_before(date: CivilDate) -> Result<CivilDate, CoreError> {
	date.naive()
		.checked_sub_days(Days::new(1))
		.map(CivilDate::from)
		.ok_or(CoreError::Overflow)
}

/// From `from`, included, to `to`, excluded. 0 when `to` isn't later.
pub fn days_between(from: CivilDate, to: CivilDate) -> i64 {
	to.naive()
		.signed_duration_since(from.naive())
		.num_days()
		.max(0)
}

#[cfg(test)]
mod tests {
	use super::*;

	fn day(year: i32, month: u32, day: u32) -> CivilDate {
		CivilDate::new(year, month, day).unwrap()
	}

	#[test]
	fn a_day_the_month_lacks_is_its_last_one() {
		for (from, on, expected) in [
			(day(2027, 1, 1), 31, day(2027, 1, 31)),
			(day(2027, 2, 1), 31, day(2027, 2, 28)),
			(day(2028, 2, 1), 30, day(2028, 2, 29)),
			(day(2027, 4, 30), 31, day(2027, 4, 30)),
			(day(2027, 1, 2), 1, day(2027, 2, 1)),
			(day(2027, 12, 2), 1, day(2028, 1, 1)),
		] {
			assert_eq!(interest_day_from(from, on).unwrap(), expected);
		}
		for (until, on, expected) in [
			(day(2027, 2, 27), 31, day(2027, 1, 31)),
			(day(2027, 2, 28), 31, day(2027, 2, 28)),
			(day(2027, 1, 1), 1, day(2027, 1, 1)),
			(day(2027, 1, 14), 15, day(2026, 12, 15)),
		] {
			assert_eq!(interest_day_until(until, on).unwrap(), expected);
		}
	}
}
