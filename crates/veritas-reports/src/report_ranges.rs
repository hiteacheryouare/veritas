//! Actual 26.12's custom report editor on a static date range
//! (`desktop-client/src/components/reports/reportRanges.ts`): `validateStart`
//! (`:5-59`) and `validateEnd` (`:61-110`) turn the picked interval key into
//! dates, and `boundedRange` (`:173-205`) holds them to the first transaction
//! and to today. Dates are compared as text, as Actual compares them, so a
//! month key sorts before every day of its month.

use chrono::{Datelike, Days, Months, NaiveDate};
use veritas_domain::CoreError;

use crate::custom_report::Interval;
use crate::report_query::{day, week_start};

/// Which picker the user changed.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PickedEnd {
	Start,
	End,
}

/// What the editor needs besides the picked key: the first and last
/// transaction dates (Actual's `earliestTransaction` and
/// `latestTransaction`) and today.
#[derive(Clone, Copy, Debug)]
pub struct EditorBounds {
	pub earliest: NaiveDate,
	pub latest: NaiveDate,
	pub today: NaiveDate,
	pub first_day_of_week: u32,
}

/// `validateStart` when `picked` is `Start`, `validateEnd` when it is `End`.
/// `key` is the picker's value: a month (`YYYY-MM`) for Monthly and
/// Quarterly, a year (`YYYY`) for Yearly, a week's first day for Weekly and
/// a day for Daily. `other` is the stored opposite end, as Actual passes it.
pub fn validate(
	picked: PickedEnd,
	key: &str,
	other: &str,
	interval: Interval,
	bounds: EditorBounds,
) -> Result<(String, String), CoreError> {
	let week = bounds.first_day_of_week;
	match picked {
		PickedEnd::Start => {
			let (date_start, fallback_end) = match interval {
				Interval::Monthly => {
					let start = format!("{key}-01");
					let end = add_days(&start, 180)?;
					(start, end)
				}
				Interval::Quarterly => {
					let end = quarter_end(&add_months(key, 9)?)?;
					(format!("{key}-01"), month_end(&format!("{end}-01"))?)
				}
				Interval::Yearly => {
					let start = format!("{key}-01-01");
					let end = add_days(&start, 1095)?;
					(start, end)
				}
				Interval::Weekly => (key.to_owned(), week_end(&add_days(key, 180)?, week)?),
				Interval::Daily => (key.to_owned(), add_days(key, 6)?),
			};
			let end = if other < date_start.as_str() {
				fallback_end
			} else {
				other.to_owned()
			};
			bounded_range(date_start, end, interval, bounds)
		}
		PickedEnd::End => {
			let (date_end, fallback_start) = match interval {
				Interval::Monthly => {
					let end = month_end(&format!("{key}-01"))?;
					let start = sub_days(&end, 180)?;
					(end, start)
				}
				Interval::Quarterly => (
					month_end(&format!("{}-01", quarter_end(key)?))?,
					format!("{}-01", quarter_start(&sub_months(key, 9)?)?),
				),
				Interval::Yearly => {
					let end = format!("{key}-12-31");
					let start = sub_days(&end, 1095)?;
					(end, start)
				}
				Interval::Weekly => {
					let end = week_end(key, week)?;
					let start = day(week_start(parse(&sub_days(&end, 180)?)?, week));
					(end, start)
				}
				Interval::Daily => (key.to_owned(), sub_days(key, 6)?),
			};
			let start = if other > date_end.as_str() {
				fallback_start
			} else {
				other.to_owned()
			};
			bounded_range(start, date_end, interval, bounds)
		}
	}
}

/// `boundedRange`: the end no later than today (the end of today's month for
/// Monthly and Quarterly), the start no earlier than the first transaction.
fn bounded_range(
	start: String,
	end: String,
	interval: Interval,
	bounds: EditorBounds,
) -> Result<(String, String), CoreError> {
	let latest = match interval {
		Interval::Monthly | Interval::Quarterly => month_end(&day(bounds.today))?,
		Interval::Daily | Interval::Weekly | Interval::Yearly => day(bounds.today),
	};
	let earliest = day(bounds.earliest);
	let end = if end > latest { latest } else { end };
	let start = if start < earliest { earliest } else { start };
	Ok((start, end))
}

/// The picker key a Veritas month pick stands for: the month or year as
/// Actual's pickers list them, or the week or day that holds the month's
/// first day (a start) or last day (an end).
pub fn picker_key(
	value: &str,
	interval: Interval,
	picked: PickedEnd,
	first_day_of_week: u32,
) -> Result<String, CoreError> {
	let date = || -> Result<NaiveDate, CoreError> {
		if value.len() == 10 {
			return parse(value);
		}
		let first = parse(value)?;
		Ok(match picked {
			PickedEnd::Start => first,
			PickedEnd::End => parse(&month_end(&day(first))?)?,
		})
	};
	Ok(match interval {
		Interval::Monthly | Interval::Quarterly => value.get(..7).unwrap_or(value).to_owned(),
		Interval::Yearly => value.get(..4).unwrap_or(value).to_owned(),
		Interval::Weekly => day(week_start(date()?, first_day_of_week)),
		Interval::Daily => day(date()?),
	})
}

fn invalid(text: &str) -> CoreError {
	CoreError::Invalid(format!("the report date {text:?} isn't a date"))
}

/// Actual's `_parse`: a day, a month (its first day) or a year (1 January).
fn parse(text: &str) -> Result<NaiveDate, CoreError> {
	let parts: Vec<&str> = text.split('-').collect();
	let number = |part: Option<&&str>, default: u32| -> Result<u32, CoreError> {
		part.map_or(Ok(default), |part| part.parse().map_err(|_| invalid(text)))
	};
	let year = parts
		.first()
		.and_then(|year| year.parse::<i32>().ok())
		.ok_or_else(|| invalid(text))?;
	NaiveDate::from_ymd_opt(year, number(parts.get(1), 1)?, number(parts.get(2), 1)?)
		.ok_or_else(|| invalid(text))
}

fn month_key(date: NaiveDate) -> String {
	format!("{:04}-{:02}", date.year(), date.month())
}

fn add_days(text: &str, days: u64) -> Result<String, CoreError> {
	parse(text)?
		.checked_add_days(Days::new(days))
		.map(day)
		.ok_or(CoreError::Overflow)
}

fn sub_days(text: &str, days: u64) -> Result<String, CoreError> {
	parse(text)?
		.checked_sub_days(Days::new(days))
		.map(day)
		.ok_or(CoreError::Overflow)
}

fn add_months(text: &str, months: u32) -> Result<String, CoreError> {
	parse(text)?
		.checked_add_months(Months::new(months))
		.map(month_key)
		.ok_or(CoreError::Overflow)
}

fn sub_months(text: &str, months: u32) -> Result<String, CoreError> {
	parse(text)?
		.checked_sub_months(Months::new(months))
		.map(month_key)
		.ok_or(CoreError::Overflow)
}

/// `getMonthEnd`: the last day of the month `text` falls in.
fn month_end(text: &str) -> Result<String, CoreError> {
	let first = parse(text.get(..7).unwrap_or(text))?;
	first
		.checked_add_months(Months::new(1))
		.and_then(|next| next.pred_opt())
		.map(day)
		.ok_or(CoreError::Overflow)
}

/// `getWeekEnd`: the last day of the week `text` falls in.
fn week_end(text: &str, first_day_of_week: u32) -> Result<String, CoreError> {
	week_start(parse(text)?, first_day_of_week)
		.checked_add_days(Days::new(6))
		.map(day)
		.ok_or(CoreError::Overflow)
}

fn quarter_start(month: &str) -> Result<String, CoreError> {
	let date = parse(month)?;
	Ok(format!(
		"{:04}-{:02}",
		date.year(),
		(date.month0() / 3) * 3 + 1
	))
}

fn quarter_end(month: &str) -> Result<String, CoreError> {
	let date = parse(month)?;
	Ok(format!(
		"{:04}-{:02}",
		date.year(),
		(date.month0() / 3) * 3 + 3
	))
}

#[cfg(test)]
mod tests {
	#![allow(clippy::unwrap_used)]

	use super::*;

	fn bounds() -> EditorBounds {
		EditorBounds {
			earliest: parse("2025-03-14").unwrap(),
			latest: parse("2026-11-10").unwrap(),
			today: parse("2026-11-13").unwrap(),
			first_day_of_week: 0,
		}
	}

	fn pick(picked: PickedEnd, key: &str, other: &str, interval: Interval) -> (String, String) {
		validate(picked, key, other, interval, bounds()).unwrap()
	}

	fn pair(start: &str, end: &str) -> (String, String) {
		(start.to_owned(), end.to_owned())
	}

	#[test]
	fn a_start_pick_becomes_a_date_and_keeps_a_later_end() {
		assert_eq!(
			pick(PickedEnd::Start, "2026-02", "2026-06-30", Interval::Monthly),
			pair("2026-02-01", "2026-06-30")
		);
		assert_eq!(
			pick(PickedEnd::Start, "2026", "2026-06-30", Interval::Yearly),
			pair("2026-01-01", "2026-06-30")
		);
		assert_eq!(
			pick(
				PickedEnd::Start,
				"2026-03-01",
				"2026-03-04",
				Interval::Daily
			),
			pair("2026-03-01", "2026-03-04")
		);
	}

	#[test]
	fn a_start_after_the_end_takes_the_intervals_fallback_end() {
		assert_eq!(
			pick(PickedEnd::Start, "2026-02", "2026-01-31", Interval::Monthly),
			pair("2026-02-01", "2026-07-31"),
			"180 days on"
		);
		assert_eq!(
			pick(PickedEnd::Start, "2026-01", "2025-12", Interval::Quarterly),
			pair("2026-01-01", "2026-11-30"),
			"the quarter and the three after it, held to today's month"
		);
		assert_eq!(
			pick(
				PickedEnd::Start,
				"2026-03-01",
				"2026-02-01",
				Interval::Weekly
			),
			pair("2026-03-01", "2026-08-29"),
			"180 days on, to the end of that week"
		);
		assert_eq!(
			pick(
				PickedEnd::Start,
				"2026-03-01",
				"2026-02-01",
				Interval::Daily
			),
			pair("2026-03-01", "2026-03-07")
		);
	}

	#[test]
	fn an_end_pick_covers_the_whole_interval() {
		assert_eq!(
			pick(PickedEnd::End, "2026-09", "2026-02-01", Interval::Monthly),
			pair("2026-02-01", "2026-09-30")
		);
		assert_eq!(
			pick(PickedEnd::End, "2026-04", "2026-01-01", Interval::Quarterly),
			pair("2026-01-01", "2026-06-30")
		);
		assert_eq!(
			pick(PickedEnd::End, "2025", "2025-04-01", Interval::Yearly),
			pair("2025-04-01", "2025-12-31")
		);
		assert_eq!(
			pick(PickedEnd::End, "2026-09-27", "2026-08-30", Interval::Weekly),
			pair("2026-08-30", "2026-10-03"),
			"the picked week's first day, on to its Saturday"
		);
	}

	#[test]
	fn an_end_before_the_start_takes_the_intervals_fallback_start() {
		assert_eq!(
			pick(PickedEnd::End, "2026-03", "2026-05-01", Interval::Monthly),
			pair("2025-10-02", "2026-03-31")
		);
		assert_eq!(
			pick(PickedEnd::End, "2026-04", "2026-08-01", Interval::Quarterly),
			pair("2025-07-01", "2026-06-30")
		);
		assert_eq!(
			pick(PickedEnd::End, "2026-03-29", "2026-05-01", Interval::Weekly),
			pair("2025-10-05", "2026-04-04")
		);
	}

	#[test]
	fn the_range_is_held_to_the_first_transaction_and_today() {
		assert_eq!(
			pick(PickedEnd::Start, "2024-06", "2026-12-31", Interval::Monthly),
			pair("2025-03-14", "2026-11-30"),
			"Monthly ends with today's month"
		);
		assert_eq!(
			pick(PickedEnd::End, "2026-12-27", "2026-11-01", Interval::Weekly),
			pair("2026-11-01", "2026-11-13"),
			"Weekly, Daily and Yearly end today"
		);
		assert_eq!(
			pick(PickedEnd::End, "2026", "2026-01-01", Interval::Yearly),
			pair("2026-01-01", "2026-11-13")
		);
	}

	#[test]
	fn a_veritas_month_pick_stands_for_actuals_picker_key() {
		let key = |value, interval, picked| picker_key(value, interval, picked, 0).unwrap();
		assert_eq!(
			key("2026-09-01", Interval::Monthly, PickedEnd::Start),
			"2026-09"
		);
		assert_eq!(key("2026-09", Interval::Yearly, PickedEnd::End), "2026");
		assert_eq!(
			key("2026-09-01", Interval::Weekly, PickedEnd::Start),
			"2026-08-30"
		);
		assert_eq!(
			key("2026-09", Interval::Weekly, PickedEnd::End),
			"2026-09-27"
		);
		assert_eq!(
			key("2026-09", Interval::Daily, PickedEnd::End),
			"2026-09-30"
		);
	}
}
