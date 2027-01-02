//! The dates a Veritas report card covers and the ones it is compared with
//! (docs/finance/report-cards.md RC-1.2 to RC-1.4).

use chrono::{Datelike, NaiveDate};
use veritas_domain::{CivilDate, CoreError, YearMonth};

use crate::{Classification, Period};

pub const MOST_LAST_MONTHS: u32 = 120;

/// A card's period as it is stored. Years are fiscal years (ST-13), named by
/// the year they end in.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum CardPeriod {
	#[default]
	ThisMonth,
	Month(YearMonth),
	LastMonths(u32),
	ThisYear,
	Year(i32),
}

impl CardPeriod {
	pub fn stored(self) -> String {
		match self {
			CardPeriod::ThisMonth => "this-month".to_owned(),
			CardPeriod::Month(month) => format!("month:{month}"),
			CardPeriod::LastMonths(count) => format!("last-months:{count}"),
			CardPeriod::ThisYear => "this-year".to_owned(),
			CardPeriod::Year(year) => format!("year:{year}"),
		}
	}

	/// `None` for text another version may have written.
	pub fn from_stored(text: &str) -> Option<Self> {
		match text.split_once(':') {
			None => match text {
				"this-month" => Some(CardPeriod::ThisMonth),
				"this-year" => Some(CardPeriod::ThisYear),
				_ => None,
			},
			Some(("month", month)) => YearMonth::parse(month).ok().map(CardPeriod::Month),
			Some(("last-months", count)) => count
				.parse()
				.ok()
				.filter(|count| (1..=MOST_LAST_MONTHS).contains(count))
				.map(CardPeriod::LastMonths),
			Some(("year", year)) => year.parse().ok().map(CardPeriod::Year),
			Some(_) => None,
		}
	}

	/// The dates covered as of `today`, where a year starts in month
	/// `year_start`. A period that hasn't begun is refused.
	pub fn resolve(self, today: CivilDate, year_start: u32) -> Result<CardDates, CoreError> {
		let this_month = today.year_month();
		let shown = match self {
			CardPeriod::ThisMonth => Period::new(this_month.first_day(), today)?,
			CardPeriod::Month(month) if month == this_month => {
				return CardPeriod::ThisMonth.resolve(today, year_start);
			}
			CardPeriod::Month(month) if month > this_month => return Err(not_yet()),
			CardPeriod::Month(month) => Period::month(month),
			CardPeriod::LastMonths(count) => last_months(this_month, count)?,
			CardPeriod::ThisYear => Period::new(year_of(this_month, year_start)?.first(), today)?,
			CardPeriod::Year(year) => {
				let whole = fiscal_year(year, year_start)?;
				if whole.first() > today {
					return Err(not_yet());
				}
				if whole.contains(today) {
					return CardPeriod::ThisYear.resolve(today, year_start);
				}
				whole
			}
		};
		let compared = match self {
			CardPeriod::ThisMonth => {
				let before = Period::month(this_month.offset(-1)?);
				if Period::month(this_month).last() == today {
					before
				} else {
					let day = today.day().min(before.last().day());
					Period::new(
						before.first(),
						CivilDate::new(before.first().year(), before.first().month(), day)?,
					)?
				}
			}
			CardPeriod::Month(month) => Period::month(month.offset(-1)?),
			CardPeriod::LastMonths(count) => last_months(shown.first().year_month(), count)?,
			CardPeriod::ThisYear => {
				Period::new(a_year_before(shown.first())?, a_year_before(today)?)?
			}
			CardPeriod::Year(year) => fiscal_year(year - 1, year_start)?,
		};
		Ok(CardDates { shown, compared })
	}
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct CardDates {
	pub shown: Period,
	/// The dates to compare with, whether or not there is history for them.
	pub compared: Period,
}

impl CardDates {
	/// RC-1.4: `None` when the budget accounts' first transaction comes after
	/// the compared dates begin.
	pub fn comparison(&self, classification: &Classification) -> Option<Period> {
		classification
			.rows()
			.iter()
			.find(|row| row.on_budget)
			.is_some_and(|earliest| earliest.date <= self.compared.first())
			.then_some(self.compared)
	}

	pub fn day_before(&self) -> Result<CivilDate, CoreError> {
		self.shown
			.first()
			.naive()
			.pred_opt()
			.map(CivilDate::from)
			.ok_or(CoreError::Overflow)
	}
}

fn not_yet() -> CoreError {
	CoreError::Invalid("That period hasn't started yet, so choose one that has.".to_owned())
}

/// The `count` complete months before `month`.
fn last_months(month: YearMonth, count: u32) -> Result<Period, CoreError> {
	let count = count.clamp(1, MOST_LAST_MONTHS);
	Period::new(
		month.offset(-(count as i32))?.first_day(),
		Period::month(month.offset(-1)?).last(),
	)
}

fn start_month(year_start: u32) -> u32 {
	if (1..=12).contains(&year_start) {
		year_start
	} else {
		1
	}
}

/// The fiscal year that holds `month`.
fn year_of(month: YearMonth, year_start: u32) -> Result<Period, CoreError> {
	let start = start_month(year_start);
	let year = month.year() - i32::from(month.month() < start);
	twelve_months(YearMonth::new(year, start)?)
}

fn fiscal_year(ends_in: i32, year_start: u32) -> Result<Period, CoreError> {
	let start = start_month(year_start);
	let year = ends_in - i32::from(start != 1);
	twelve_months(YearMonth::new(year, start)?)
}

fn twelve_months(first: YearMonth) -> Result<Period, CoreError> {
	Period::new(first.first_day(), Period::month(first.offset(11)?).last())
}

/// February 29 becomes February 28.
fn a_year_before(date: CivilDate) -> Result<CivilDate, CoreError> {
	let naive = date.naive();
	NaiveDate::from_ymd_opt(naive.year() - 1, naive.month(), naive.day())
		.or_else(|| NaiveDate::from_ymd_opt(naive.year() - 1, naive.month(), 28))
		.map(CivilDate::from)
		.ok_or(CoreError::Overflow)
}

#[cfg(test)]
mod tests {
	#![allow(clippy::unwrap_used, reason = "tests fail by panicking")]

	use super::*;

	fn date(text: &str) -> CivilDate {
		CivilDate::from(text.parse::<NaiveDate>().unwrap())
	}

	fn dates(period: &str, today: &str, year_start: u32) -> [String; 4] {
		let dates = CardPeriod::from_stored(period)
			.unwrap()
			.resolve(date(today), year_start)
			.unwrap();
		[
			dates.shown.first(),
			dates.shown.last(),
			dates.compared.first(),
			dates.compared.last(),
		]
		.map(|date| date.to_string())
	}

	#[test]
	fn rc1_3_each_period_is_compared_with_the_same_stretch_before_it() {
		let cases = [
			(
				"this-month",
				"2026-12-26",
				["2026-12-01", "2026-12-26", "2026-11-01", "2026-11-26"],
			),
			(
				"this-month",
				"2027-03-30",
				["2027-03-01", "2027-03-30", "2027-02-01", "2027-02-28"],
			),
			(
				"this-month",
				"2027-02-28",
				["2027-02-01", "2027-02-28", "2027-01-01", "2027-01-31"],
			),
			(
				"month:2026-10",
				"2026-12-26",
				["2026-10-01", "2026-10-31", "2026-09-01", "2026-09-30"],
			),
			(
				"month:2026-12",
				"2026-12-26",
				["2026-12-01", "2026-12-26", "2026-11-01", "2026-11-26"],
			),
			(
				"last-months:3",
				"2026-12-26",
				["2026-09-01", "2026-11-30", "2026-06-01", "2026-08-31"],
			),
			(
				"this-year",
				"2028-02-29",
				["2028-01-01", "2028-02-29", "2027-01-01", "2027-02-28"],
			),
			(
				"year:2025",
				"2026-12-26",
				["2025-01-01", "2025-12-31", "2024-01-01", "2024-12-31"],
			),
			(
				"year:2026",
				"2026-12-26",
				["2026-01-01", "2026-12-26", "2025-01-01", "2025-12-26"],
			),
		];
		for (period, today, expected) in cases {
			assert_eq!(dates(period, today, 1), expected, "{period} on {today}");
		}
	}

	#[test]
	fn fiscal_years_match_the_cases_every_front_end_reads() {
		let cases: Vec<serde_json::Value> =
			serde_json::from_str(include_str!("../../../contracts/cases/fiscal-years.json"))
				.unwrap();
		assert!(!cases.is_empty());
		for case in &cases {
			let start = u32::try_from(case["startMonth"].as_u64().unwrap()).unwrap();
			let ends_in = i32::try_from(case["endsIn"].as_i64().unwrap()).unwrap();
			let day = date(case["day"].as_str().unwrap()).naive();
			let holding = year_of(YearMonth::new(day.year(), day.month()).unwrap(), start).unwrap();
			assert_eq!(holding, fiscal_year(ends_in, start).unwrap(), "{case}");
			let month = |date: CivilDate| date.naive().format("%Y-%m").to_string();
			assert_eq!(month(holding.first()), case["firstMonth"], "{case}");
			assert_eq!(month(holding.last()), case["lastMonth"], "{case}");
		}
	}

	#[test]
	fn a_fiscal_year_replaces_january_and_december() {
		assert_eq!(
			dates("this-year", "2026-03-10", 7),
			["2025-07-01", "2026-03-10", "2024-07-01", "2025-03-10"]
		);
		assert_eq!(
			dates("year:2026", "2026-12-26", 7),
			["2025-07-01", "2026-06-30", "2024-07-01", "2025-06-30"]
		);
	}

	#[test]
	fn a_period_that_has_not_begun_is_refused() {
		for period in [
			CardPeriod::Month(YearMonth::new(2027, 1).unwrap()),
			CardPeriod::Year(2027),
		] {
			assert!(period.resolve(date("2026-12-26"), 1).is_err());
		}
	}

	#[test]
	fn a_period_reads_back_as_it_was_stored() {
		for period in [
			CardPeriod::ThisMonth,
			CardPeriod::Month(YearMonth::new(2026, 2).unwrap()),
			CardPeriod::LastMonths(6),
			CardPeriod::ThisYear,
			CardPeriod::Year(2025),
		] {
			assert_eq!(CardPeriod::from_stored(&period.stored()), Some(period));
		}
		for text in [
			"",
			"last-months:0",
			"last-months:999",
			"month:2026-13",
			"week:3",
		] {
			assert_eq!(CardPeriod::from_stored(text), None, "{text}");
		}
	}
}
