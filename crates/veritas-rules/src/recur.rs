//! Actual's `RecurConfig` and the occurrences `@rschedule/core` 1.5 gives for
//! it, at day granularity: `recurConfigToRSchedule` builds up to two rrules,
//! and the schedule is their deduplicated union.

use std::collections::BTreeSet;

use chrono::{Datelike, Days, Months, NaiveDate, Weekday};
use serde_json::{Map, Value};

use crate::js;

#[derive(Clone, Debug, PartialEq, Eq, thiserror::Error)]
pub enum RecurError {
	#[error("Actual can't read its repeat settings")]
	Rejected(String),
	#[error("we can't work out its repeat settings")]
	Unsupported(String),
	#[error("its repeat never lands on a date")]
	NoOccurrence,
	#[error("we can't work out its repeat settings")]
	Unbounded,
	#[error("it moves weekend dates without saying whether to the day before or after")]
	WeekendSolveMode,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Frequency {
	Daily,
	Weekly,
	Monthly,
	Yearly,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum WeekendSolveMode {
	Before,
	After,
	Missing,
	Other(String),
}

#[derive(Clone, Debug, PartialEq, Eq)]
enum Pattern {
	EveryPeriod,
	MonthDays(Vec<i64>),
	MonthWeekdays(Vec<(Weekday, i64)>),
	YearDay { month: u32, day: u32 },
}

#[derive(Clone, Debug, PartialEq, Eq)]
struct RRule {
	frequency: Frequency,
	interval: i64,
	start: NaiveDate,
	count: Option<u64>,
	end: Option<NaiveDate>,
	pattern: Pattern,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Recurrence {
	rules: Vec<RRule>,
	pub skip_weekend: bool,
	pub weekend_solve_mode: WeekendSolveMode,
	pub open_ended: bool,
}

/// Periods with no candidate date in a row before a pattern counts as
/// impossible. rschedule gives up sooner; both refuse to answer.
const MAX_EMPTY_PERIODS: u32 = 400;

impl Recurrence {
	/// Parses a date condition's object value the way `parseRecurDate` does.
	pub fn parse(value: &Value) -> Result<Recurrence, RecurError> {
		let config = value
			.as_object()
			.ok_or_else(|| RecurError::Rejected("a recurrence must be an object".into()))?;
		let frequency = match config.get("frequency").and_then(Value::as_str) {
			Some("daily") => Frequency::Daily,
			Some("weekly") => Frequency::Weekly,
			Some("monthly") => Frequency::Monthly,
			Some("yearly") => Frequency::Yearly,
			_ => return Err(RecurError::Rejected("invalid recurring date config".into())),
		};
		let start = js_date_option(config.get("start"), "start")?
			.ok_or_else(|| RecurError::Rejected("\"start\" must be a date".into()))?;

		let interval = match config.get("interval") {
			Some(value) if js::truthy(Some(value)) => {
				js::integer(value).filter(|n| *n >= 1).ok_or_else(|| {
					RecurError::Rejected("\"interval\" expects a whole number".into())
				})?
			}
			_ => 1,
		};

		let (count, end) = match config.get("endMode").and_then(Value::as_str) {
			Some("after_n_occurrences") => match config.get("endOccurrences") {
				None => (None, None),
				Some(value) => {
					let count = js::integer(value)
						.and_then(|n| u64::try_from(n).ok())
						.ok_or_else(|| {
							RecurError::Rejected("\"count\" must be a whole number".into())
						})?;
					(Some(count), None)
				}
			},
			Some("on_date") => (None, js_date_option(config.get("endDate"), "endDate")?),
			_ => (None, None),
		};

		let base = |pattern| RRule {
			frequency,
			interval,
			start,
			count,
			end,
			pattern,
		};
		let rules = match frequency {
			Frequency::Daily | Frequency::Weekly => vec![base(Pattern::EveryPeriod)],
			Frequency::Yearly => vec![base(Pattern::YearDay {
				month: start.month(),
				day: start.day(),
			})],
			Frequency::Monthly => {
				let (days, weekdays) = monthly_patterns(config)?;
				if days.is_empty() && weekdays.is_empty() {
					vec![base(Pattern::MonthDays(vec![i64::from(start.day())]))]
				} else {
					let mut rules = Vec::new();
					if !days.is_empty() {
						rules.push(base(Pattern::MonthDays(days)));
					}
					if !weekdays.is_empty() {
						rules.push(base(Pattern::MonthWeekdays(weekdays)));
					}
					rules
				}
			}
		};

		let weekend_solve_mode = match config.get("weekendSolveMode") {
			None | Some(Value::Null) => WeekendSolveMode::Missing,
			Some(Value::String(mode)) if mode == "before" => WeekendSolveMode::Before,
			Some(Value::String(mode)) if mode == "after" => WeekendSolveMode::After,
			Some(other) => WeekendSolveMode::Other(other.to_string()),
		};
		let open_ended = match config.get("endMode") {
			None | Some(Value::Null) => true,
			Some(mode) => mode == "never",
		};

		Ok(Recurrence {
			rules,
			skip_weekend: js::truthy(config.get("skipWeekend")),
			weekend_solve_mode,
			open_ended,
		})
	}

	/// The first occurrence on or after `from`, before any weekend move.
	pub fn first_on_or_after(&self, from: NaiveDate) -> Result<Option<NaiveDate>, RecurError> {
		let mut first: Option<NaiveDate> = None;
		for rule in &self.rules {
			if let Some(date) = Occurrences::new(rule, Some(from)).next_date()? {
				first = Some(first.map_or(date, |current| current.min(date)));
			}
		}
		Ok(first)
	}

	/// How many occurrences its first year has, or would have if it didn't end.
	pub fn a_year(&self) -> Result<usize, RecurError> {
		let mut dates = BTreeSet::new();
		for rule in &self.rules {
			let endless = RRule {
				count: None,
				end: None,
				..rule.clone()
			};
			let Some(end) = endless.start.checked_add_months(Months::new(12)) else {
				continue;
			};
			let mut occurrences = Occurrences::new(&endless, None);
			while let Some(date) = occurrences.next_date()?
				&& date < end
			{
				dates.insert(date);
			}
		}
		Ok(dates.len())
	}

	/// The last occurrence of a recurrence that ends.
	pub fn last(&self) -> Result<Option<NaiveDate>, RecurError> {
		let mut last: Option<NaiveDate> = None;
		for rule in &self.rules {
			if rule.count.is_none() && rule.end.is_none() {
				return Err(RecurError::Unbounded);
			}
			let found = match (rule.count, rule.end) {
				(None, Some(end)) => rule.last_on_or_before(end),
				(Some(count), _) if rule.pattern == Pattern::EveryPeriod => {
					rule.last_of_every_period(count)
				}
				_ => {
					let mut occurrences = Occurrences::new(rule, None);
					let mut found = None;
					while let Some(date) = occurrences.next_date()? {
						found = Some(date);
					}
					found
				}
			};
			if let Some(date) = found {
				last = Some(last.map_or(date, |current| current.max(date)));
			}
		}
		Ok(last)
	}

	/// The same repeat as if it had run since `from` or earlier, with no end.
	/// `None` when the calendar runs out.
	pub(crate) fn run_back_to(&self, from: NaiveDate) -> Option<Recurrence> {
		let rules = self.rules.iter().map(|rule| rule.run_back_to(from));
		Some(Recurrence {
			rules: rules.collect::<Option<_>>()?,
			open_ended: true,
			..self.clone()
		})
	}

	/// rschedule's `occursBetween`, inclusive at both ends, ignoring weekends.
	pub fn occurs_between(&self, low: NaiveDate, high: NaiveDate) -> Result<bool, RecurError> {
		Ok(self
			.first_on_or_after(low)?
			.is_some_and(|date| date <= high))
	}

	pub fn occurs_on(&self, date: NaiveDate) -> Result<bool, RecurError> {
		self.occurs_between(date, date)
	}
}

/// `start` and `endDate` go through `parseDate`. A missing value is no date,
/// as rschedule sees `undefined`; a number would be an epoch time in JS.
fn js_date_option(value: Option<&Value>, name: &str) -> Result<Option<NaiveDate>, RecurError> {
	match value {
		None | Some(Value::Null) | Some(Value::Bool(false)) => Ok(None),
		Some(Value::String(text)) => js::parse_date(text)
			.map(Some)
			.ok_or_else(|| RecurError::Rejected(format!("\"{name}\" is an invalid date"))),
		Some(Value::Number(_)) => Err(RecurError::Unsupported(format!(
			"\"{name}\" is a timestamp"
		))),
		Some(_) => Err(RecurError::Rejected(format!("\"{name}\" must be a date"))),
	}
}

type MonthlyPatterns = (Vec<i64>, Vec<(Weekday, i64)>);

fn monthly_patterns(config: &Map<String, Value>) -> Result<MonthlyPatterns, RecurError> {
	let patterns = match config.get("patterns") {
		Some(Value::Array(patterns)) => patterns,
		value if !js::truthy(value) => return Ok((Vec::new(), Vec::new())),
		Some(Value::Object(_)) => return Ok((Vec::new(), Vec::new())),
		_ => return Err(RecurError::Unsupported("\"patterns\" isn't a list".into())),
	};
	let mut days = Vec::new();
	let mut weekdays = Vec::new();
	for pattern in patterns {
		let kind = pattern
			.get("type")
			.and_then(Value::as_str)
			.ok_or_else(|| RecurError::Rejected("a pattern needs a type".into()))?;
		let value = pattern.get("value");
		let number = value.and_then(js::integer);
		if kind == "day" {
			let day = number.ok_or_else(|| {
				RecurError::Unsupported("a day pattern needs a whole number".into())
			})?;
			if day == 0 || !(-31..=31).contains(&day) {
				return Err(RecurError::Rejected(
					"\"byDayOfMonth\" values must be `num !== 0 && num <= 31 && num >= -31`".into(),
				));
			}
			days.push(day);
		} else {
			let abbreviation: String = kind.chars().take(2).collect::<String>().to_uppercase();
			let weekday = match abbreviation.as_str() {
				"SU" => Weekday::Sun,
				"MO" => Weekday::Mon,
				"TU" => Weekday::Tue,
				"WE" => Weekday::Wed,
				"TH" => Weekday::Thu,
				"FR" => Weekday::Fri,
				"SA" => Weekday::Sat,
				_ => {
					return Err(RecurError::Rejected(format!(
						"\"byDayOfWeek\" doesn't know the weekday {kind:?}"
					)));
				}
			};
			let nth = number.ok_or_else(|| {
				RecurError::Unsupported("a weekday pattern needs a whole number".into())
			})?;
			if nth == 0 || !(-31..=31).contains(&nth) {
				return Err(RecurError::Rejected(
					"a monthly \"byDayOfWeek\" number must be within ±31 and not 0".into(),
				));
			}
			weekdays.push((weekday, nth));
		}
	}
	Ok((days, weekdays))
}

fn add_months(date: NaiveDate, months: i64) -> Option<NaiveDate> {
	let shift = Months::new(u32::try_from(months.unsigned_abs()).ok()?);
	if months >= 0 {
		date.checked_add_months(shift)
	} else {
		date.checked_sub_months(shift)
	}
}

fn add_days(date: NaiveDate, days: i64) -> Option<NaiveDate> {
	let shift = Days::new(days.unsigned_abs());
	if days >= 0 {
		date.checked_add_days(shift)
	} else {
		date.checked_sub_days(shift)
	}
}

fn days_in_month(first: NaiveDate) -> i64 {
	add_months(first, 1)
		.map(|next| (next - first).num_days())
		.unwrap_or(31)
}

impl RRule {
	/// Moves its start back by whole intervals, so every date keeps its place.
	fn run_back_to(&self, from: NaiveDate) -> Option<RRule> {
		let start = match self.pattern {
			Pattern::EveryPeriod => self.start,
			Pattern::YearDay { .. } => self.start.with_ordinal(1)?,
			Pattern::MonthDays(_) | Pattern::MonthWeekdays(_) => self.start.with_day(1)?,
		};
		let rule = RRule {
			start,
			count: None,
			end: None,
			..self.clone()
		};
		let steps = rule.period_of(from).min(0).checked_mul(self.interval)?;
		let start = match self.frequency {
			Frequency::Daily => add_days(start, steps)?,
			Frequency::Weekly => add_days(start, steps.checked_mul(7)?)?,
			Frequency::Monthly => add_months(start, steps)?,
			Frequency::Yearly => add_months(start, steps.checked_mul(12)?)?,
		};
		Some(RRule { start, ..rule })
	}

	fn months_since_start(&self, date: NaiveDate) -> i64 {
		i64::from(date.year() - self.start.year()) * 12 + i64::from(date.month())
			- i64::from(self.start.month())
	}

	/// Which interval-sized period `date` falls in, counted from the start's.
	fn period_of(&self, date: NaiveDate) -> i64 {
		let elapsed = match self.frequency {
			Frequency::Daily => (date - self.start).num_days(),
			Frequency::Weekly => (date - self.start).num_days().div_euclid(7),
			Frequency::Monthly => self.months_since_start(date),
			Frequency::Yearly => self.months_since_start(date).div_euclid(12),
		};
		elapsed.div_euclid(self.interval)
	}

	/// Every candidate date of period `k` in ascending order, or `None` once
	/// the calendar runs out.
	fn period_dates(&self, k: i64) -> Option<Vec<NaiveDate>> {
		let steps = k.checked_mul(self.interval)?;
		match (&self.pattern, self.frequency) {
			(Pattern::EveryPeriod, Frequency::Weekly) => {
				Some(vec![add_days(self.start, steps.checked_mul(7)?)?])
			}
			(Pattern::EveryPeriod, _) => Some(vec![add_days(self.start, steps)?]),
			(Pattern::YearDay { month, day }, _) => {
				let year = i64::from(self.start.year()).checked_add(steps)?;
				let year = i32::try_from(year).ok()?;
				NaiveDate::from_ymd_opt(year, 1, 1)?;
				Some(
					NaiveDate::from_ymd_opt(year, *month, *day)
						.into_iter()
						.collect(),
				)
			}
			(Pattern::MonthDays(days), _) => {
				let first = add_months(self.start.with_day(1)?, steps)?;
				let length = days_in_month(first);
				let mut dates: Vec<NaiveDate> = days
					.iter()
					.filter(|day| length >= day.abs())
					.map(|day| if *day > 0 { *day } else { length + day + 1 })
					.filter_map(|day| add_days(first, day - 1))
					.collect();
				dates.sort();
				dates.dedup();
				Some(dates)
			}
			(Pattern::MonthWeekdays(weekdays), _) => {
				let first = add_months(self.start.with_day(1)?, steps)?;
				let mut dates: Vec<NaiveDate> = weekdays
					.iter()
					.filter_map(|(weekday, nth)| nth_weekday(first, *weekday, *nth))
					.filter(|date| date.year() == first.year() && date.month() == first.month())
					.collect();
				dates.sort();
				dates.dedup();
				Some(dates)
			}
		}
	}
	/// The rule's first date on or after `cursor`, found the way rschedule's
	/// pipeline finds it when it starts from that point.
	fn step(&self, cursor: NaiveDate) -> Result<Option<NaiveDate>, RecurError> {
		let cursor = cursor.max(self.start);
		if let Pattern::MonthWeekdays(weekdays) = &self.pattern {
			return self.walk_weekdays(weekdays, cursor);
		}
		let mut empty_periods = 0;
		let mut period = self.period_of(cursor).max(0);
		loop {
			let Some(dates) = self.period_dates(period) else {
				return Ok(None);
			};
			if dates.is_empty() {
				empty_periods += 1;
				if empty_periods > MAX_EMPTY_PERIODS {
					return Err(RecurError::NoOccurrence);
				}
			} else if let Some(date) = dates.into_iter().find(|date| *date >= cursor) {
				return Ok(Some(date));
			}
			period += 1;
		}
	}

	/// rschedule's monthly `ByDayOfWeek` pipe followed by its interval check.
	/// An nth weekday the month doesn't have (a fifth Friday in April) spills
	/// into the next month, and rschedule jumps to that spilled date before
	/// looking again, so dates early in the next month are skipped (April's
	/// spilled Friday is May 5, which passes over Tuesday May 2). The pipe
	/// runs before the interval check, so a month outside the interval spills
	/// too. The result depends on where the walk starts, exactly as in Actual.
	fn walk_weekdays(
		&self,
		weekdays: &[(Weekday, i64)],
		mut cursor: NaiveDate,
	) -> Result<Option<NaiveDate>, RecurError> {
		for _ in 0..MAX_EMPTY_PERIODS * 4 {
			let Some(first) = cursor.with_day(1) else {
				return Ok(None);
			};
			let candidate = weekdays
				.iter()
				.filter_map(|(weekday, nth)| nth_weekday(first, *weekday, *nth))
				.filter(|date| *date >= cursor)
				.min();
			let Some(candidate) = candidate else {
				match add_months(first, 1) {
					Some(next) => cursor = next,
					None => return Ok(None),
				}
				continue;
			};
			let offset = self
				.months_since_start(candidate.with_day(1).unwrap_or(candidate))
				.rem_euclid(self.interval);
			if offset == 0 && candidate == cursor {
				return Ok(Some(candidate));
			}
			cursor = if offset == 0 {
				candidate
			} else {
				match candidate
					.with_day(1)
					.and_then(|month| add_months(month, self.interval - offset))
				{
					Some(next) => next,
					None => return Ok(None),
				}
			};
		}
		Err(RecurError::NoOccurrence)
	}

	/// How many dates the walk from the start yields before `date`, without
	/// walking them. `None` for weekday patterns, whose dates depend on where
	/// the walk starts. Every other pattern yields each period's dates in
	/// order, and the walk's 400-empty-period refusal can't trigger on one
	/// that has yielded a date, because which periods are empty repeats
	/// within 400 of them.
	fn occurrences_before(&self, date: NaiveDate) -> Option<u64> {
		if date <= self.start {
			return Some(0);
		}
		match (&self.pattern, self.frequency) {
			(Pattern::MonthWeekdays(_), _) => None,
			(Pattern::EveryPeriod, frequency) => {
				let days_per_step = match frequency {
					Frequency::Weekly => self.interval.checked_mul(7)?,
					_ => self.interval,
				};
				let elapsed = (date - self.start).num_days();
				u64::try_from((elapsed - 1) / days_per_step + 1).ok()
			}
			(Pattern::MonthDays(days), _) => {
				let last = self.period_of(date.pred_opt()?);
				if last == 0 {
					return self.dates_in_period_before(0, date);
				}
				let per_length = [28, 29, 30, 31].map(|length| {
					let mut taken = [false; 32];
					for day in days.iter().filter(|day| length >= day.abs()) {
						let day = if *day > 0 { *day } else { length + day + 1 };
						taken[day as usize] = true;
					}
					taken.iter().filter(|taken| **taken).count() as u64
				});
				let mut before = self.dates_in_period_before(0, date)?
					+ self.dates_in_period_before(last, date)?;
				let mut month = add_months(self.start.with_day(1)?, self.interval)?;
				for _ in 1..last {
					before += per_length[usize::try_from(days_in_month(month) - 28).ok()?];
					month = add_months(month, self.interval)?;
				}
				Some(before)
			}
			(Pattern::YearDay { .. }, _) => (0..=self.period_of(date.pred_opt()?))
				.map(|period| self.dates_in_period_before(period, date))
				.sum(),
		}
	}

	fn dates_in_period_before(&self, period: i64, date: NaiveDate) -> Option<u64> {
		let dates = self.period_dates(period)?;
		Some(
			dates
				.iter()
				.filter(|day| **day >= self.start && **day < date)
				.count() as u64,
		)
	}

	/// The `count`th date of a daily or weekly rule, or its last date before
	/// the calendar runs out, as the walk would find it.
	fn last_of_every_period(&self, count: u64) -> Option<NaiveDate> {
		let days_per_step = match self.frequency {
			Frequency::Weekly => self.interval.checked_mul(7)?,
			_ => self.interval,
		};
		let last_step = i64::try_from(count.checked_sub(1)?).unwrap_or(i64::MAX);
		let calendar_steps = (NaiveDate::MAX - self.start).num_days() / days_per_step;
		add_days(self.start, last_step.min(calendar_steps) * days_per_step)
	}

	/// The last date on or before `end` from the plain set of dates, which is
	/// what rschedule's reverse pipes walk (they never see spilled weekdays).
	fn last_on_or_before(&self, end: NaiveDate) -> Option<NaiveDate> {
		if end < self.start {
			return None;
		}
		(0..=self.period_of(end)).rev().find_map(|period| {
			self.period_dates(period)?
				.into_iter()
				.filter(|date| *date >= self.start && *date <= end)
				.max()
		})
	}
}

/// rschedule's `getNthWeekdayOfMonth`, which doesn't check the date stays in
/// the month.
fn nth_weekday(first: NaiveDate, weekday: Weekday, nth: i64) -> Option<NaiveDate> {
	let base = if nth < 0 {
		add_months(first, 1)?
	} else {
		first
	};
	let ahead = (i64::from(weekday.num_days_from_monday())
		- i64::from(base.weekday().num_days_from_monday()))
	.rem_euclid(7);
	let base = add_days(base, ahead)?;
	let weeks = if nth < 0 { nth } else { nth - 1 };
	add_days(base, weeks.checked_mul(7)?)
}

/// One rrule's occurrences in order. A rule without a count starts at the
/// window; one with a count counts from its own start (rschedule's
/// `iterateWithCount`), so it skips ahead by the dates before the window
/// when the pattern allows and walks from the start when it doesn't.
struct Occurrences<'a> {
	rule: &'a RRule,
	from: Option<NaiveDate>,
	cursor: NaiveDate,
	counted: u64,
	done: bool,
}

impl<'a> Occurrences<'a> {
	fn new(rule: &'a RRule, from: Option<NaiveDate>) -> Self {
		let (cursor, counted) = match (rule.count, from) {
			(None, Some(from)) => (from.max(rule.start), 0),
			(Some(_), Some(from)) => match rule.occurrences_before(from) {
				Some(before) if before > 0 => (from, before),
				_ => (rule.start, 0),
			},
			_ => (rule.start, 0),
		};
		Occurrences {
			rule,
			from,
			cursor,
			counted,
			done: rule.count == Some(0),
		}
	}

	fn next_date(&mut self) -> Result<Option<NaiveDate>, RecurError> {
		while !self.done {
			let Some(date) = self.rule.step(self.cursor)? else {
				break;
			};
			if self.rule.end.is_some_and(|end| date > end) {
				break;
			}
			if let Some(count) = self.rule.count {
				if self.counted >= count {
					break;
				}
				self.counted += 1;
			}
			match date.succ_opt() {
				Some(next) => self.cursor = next,
				None => self.done = true,
			}
			if self.from.is_some_and(|from| date < from) {
				continue;
			}
			return Ok(Some(date));
		}
		self.done = true;
		Ok(None)
	}
}

#[cfg(test)]
mod tests {
	use serde_json::json;

	use super::*;

	/// Every date the repeat already gives, and the ones before them.
	#[test]
	fn a_repeat_run_back_keeps_its_dates_and_its_interval() {
		for (config, from, before) in [
			(
				json!({"start": "2027-01-31", "frequency": "monthly", "endMode": "after_n_occurrences", "endOccurrences": 2}),
				"2026-07-15",
				vec!["2026-07-31", "2026-08-31", "2026-10-31", "2026-12-31"],
			),
			(
				json!({"start": "2027-01-10", "frequency": "monthly", "interval": 3, "endMode": "never"}),
				"2026-05-01",
				vec!["2026-07-10", "2026-10-10"],
			),
			(
				json!({"start": "2027-01-08", "frequency": "weekly", "interval": 2, "endMode": "never"}),
				"2026-11-28",
				vec!["2026-12-11", "2026-12-25"],
			),
			(
				json!({"start": "2027-01-08", "frequency": "daily", "interval": 10, "endMode": "never"}),
				"2026-12-18",
				vec!["2026-12-19", "2026-12-29"],
			),
			(
				json!({"start": "2027-03-05", "frequency": "yearly", "interval": 2, "endMode": "never"}),
				"2022-01-01",
				vec!["2023-03-05", "2025-03-05"],
			),
			(
				json!({"start": "2027-01-15", "frequency": "monthly", "endMode": "never", "patterns": [{"value": 1, "type": "day"}, {"value": -1, "type": "day"}]}),
				"2026-11-15",
				vec!["2026-11-30", "2026-12-01", "2026-12-31", "2027-01-01"],
			),
			(
				json!({"start": "2027-01-15", "frequency": "monthly", "endMode": "never", "patterns": [{"value": 2, "type": "TU"}]}),
				"2026-11-01",
				vec!["2026-11-10", "2026-12-08", "2027-01-12"],
			),
		] {
			let own = Recurrence::parse(&config).unwrap();
			let back = own.run_back_to(date(from)).unwrap();
			let start = own.first_on_or_after(date("1990-01-01")).unwrap().unwrap();
			let mut found = Vec::new();
			let mut next = back.first_on_or_after(date(from)).unwrap();
			while let Some(day) = next.filter(|day| *day < start) {
				found.push(day.to_string());
				next = back.first_on_or_after(day.succ_opt().unwrap()).unwrap();
			}
			assert_eq!(found, before, "{config}");
			assert_eq!(next, Some(start), "{config}");
		}
	}

	fn date(text: &str) -> NaiveDate {
		NaiveDate::parse_from_str(text, "%Y-%m-%d").unwrap()
	}

	fn dates(config: Value, from: &str, n: usize) -> Vec<String> {
		let recurrence = Recurrence::parse(&config).unwrap();
		let mut out = Vec::new();
		let mut cursor = date(from);
		while out.len() < n {
			let Some(next) = recurrence.first_on_or_after(cursor).unwrap() else {
				break;
			};
			out.push(next.to_string());
			cursor = next.succ_opt().unwrap();
		}
		out
	}

	#[test]
	fn monthly_on_the_31st_skips_short_months() {
		// The oracle finding in docs/oracle.md: Jan 31, Mar 31, May 31, Jul 31, Aug 31.
		let config = json!({"frequency": "monthly", "start": "2026-01-31"});
		assert_eq!(
			dates(config, "2026-01-01", 5),
			[
				"2026-01-31",
				"2026-03-31",
				"2026-05-31",
				"2026-07-31",
				"2026-08-31"
			]
		);
	}

	#[test]
	fn last_day_pattern_follows_month_length_through_leap_years() {
		// reference/actual/packages/loot-core/src/server/schedules/occurrences.test.ts:77-87
		let config = json!({"frequency": "monthly", "start": "2024-01-01", "patterns": [{"type": "day", "value": -1}]});
		assert_eq!(
			dates(config, "2024-01-01", 4),
			["2024-01-31", "2024-02-29", "2024-03-31", "2024-04-30"]
		);
	}

	#[test]
	fn weekday_patterns_take_the_nth_and_last_weekday() {
		// occurrences.test.ts:90-103
		let config = json!({"frequency": "monthly", "start": "2024-01-01",
			"patterns": [{"type": "FR", "value": -1}, {"type": "MO", "value": 2}]});
		assert_eq!(
			dates(config, "2024-01-01", 4),
			["2024-01-08", "2024-01-26", "2024-02-12", "2024-02-23"]
		);
	}

	#[test]
	fn a_fifth_weekday_occurs_only_in_months_that_have_one() {
		let config = json!({"frequency": "monthly", "start": "2026-11-01", "patterns": [{"type": "MO", "value": 5}]});
		assert_eq!(
			dates(config, "2026-11-09", 3),
			["2026-11-30", "2027-03-29", "2027-05-31"]
		);
	}

	#[test]
	fn a_spilled_fifth_weekday_skips_early_dates_of_the_next_month() {
		// Found by the oracle test. April 2028 has no fifth Friday; rschedule
		// jumps to the spilled May 5 and never yields Tuesday May 2.
		let config = json!({"frequency": "monthly", "start": "2028-03-29",
			"patterns": [{"type": "FR", "value": 5}, {"type": "TU", "value": 1}]});
		assert_eq!(
			dates(config.clone(), "2028-04-05", 2),
			["2028-06-06", "2028-06-30"]
		);
		// Asked from May 1 instead, the walk never passes through April.
		assert_eq!(dates(config, "2028-05-01", 1), ["2028-05-02"]);
	}

	#[test]
	fn a_month_outside_the_interval_still_spills() {
		// Found by the oracle test. Every other month from March, so December
		// is skipped, but its fifth Friday spills to January 2 and passes over
		// Thursday January 1.
		let config = json!({"frequency": "monthly", "interval": 2, "start": "2024-03-09",
			"patterns": [{"type": "TH", "value": 1}, {"type": "FR", "value": 5}]});
		assert_eq!(dates(config, "2025-12-30", 1), ["2026-01-30"]);
	}

	#[test]
	fn yearly_feb_29_lands_only_in_leap_years() {
		let config = json!({"frequency": "yearly", "start": "2024-02-29"});
		assert_eq!(
			dates(config, "2024-01-01", 3),
			["2024-02-29", "2028-02-29", "2032-02-29"]
		);
	}

	#[test]
	fn mixed_patterns_count_per_rule_and_share_dates_once() {
		// Each rrule carries the count, and the union drops the shared Nov 2.
		let config = json!({"frequency": "monthly", "start": "2026-11-01",
			"patterns": [{"type": "day", "value": 2}, {"type": "MO", "value": 1}],
			"endMode": "after_n_occurrences", "endOccurrences": 3});
		assert_eq!(
			dates(config, "2026-11-01", 10),
			[
				"2026-11-02",
				"2026-12-02",
				"2026-12-07",
				"2027-01-02",
				"2027-01-04"
			]
		);
	}

	#[test]
	fn intervals_count_from_the_start_period() {
		let weekly = json!({"frequency": "weekly", "interval": 2, "start": "2024-01-01"});
		assert_eq!(dates(weekly, "2024-01-02", 2), ["2024-01-15", "2024-01-29"]);
		let daily = json!({"frequency": "daily", "interval": 3, "start": "2024-01-01"});
		assert_eq!(
			dates(daily, "2024-01-01", 4),
			["2024-01-01", "2024-01-04", "2024-01-07", "2024-01-10"]
		);
	}

	#[test]
	fn end_dates_are_inclusive_and_counts_are_exact() {
		// reference/actual/packages/loot-core/src/shared/schedules.test.ts:468-485
		let on_date = json!({"frequency": "monthly", "start": "2024-01-10", "endMode": "on_date", "endDate": "2024-03-10"});
		let recurrence = Recurrence::parse(&on_date).unwrap();
		assert_eq!(recurrence.last().unwrap(), Some(date("2024-03-10")));
		let counted = json!({"frequency": "monthly", "start": "2024-01-10", "endMode": "after_n_occurrences", "endOccurrences": 3});
		let recurrence = Recurrence::parse(&counted).unwrap();
		assert_eq!(recurrence.last().unwrap(), Some(date("2024-03-10")));
		assert_eq!(
			recurrence.first_on_or_after(date("2024-03-11")).unwrap(),
			None
		);
	}

	#[test]
	fn a_counted_rule_skipping_ahead_finds_what_walking_from_the_start_finds() {
		let walked = |rule: &RRule, from: NaiveDate| {
			let mut all = Occurrences::new(rule, None);
			while let Some(date) = all.next_date().unwrap() {
				if date >= from {
					return Some(date);
				}
			}
			None
		};
		let last_walked = |rule: &RRule| {
			let mut all = Occurrences::new(rule, None);
			let mut last = None;
			while let Some(date) = all.next_date().unwrap() {
				last = Some(date);
			}
			last
		};
		for config in [
			json!({"frequency": "daily", "start": "2024-01-01"}),
			json!({"frequency": "daily", "interval": 3, "start": "2024-01-02"}),
			json!({"frequency": "weekly", "interval": 2, "start": "2024-01-03"}),
			json!({"frequency": "monthly", "start": "2024-01-31"}),
			json!({"frequency": "monthly", "interval": 2, "start": "2024-01-15",
				"patterns": [{"type": "day", "value": 1}, {"type": "day", "value": -1}, {"type": "day", "value": 31}]}),
			json!({"frequency": "yearly", "start": "2024-02-29"}),
		] {
			for occurrences in [0, 1, 7, 40] {
				let mut config = config.clone();
				config["endMode"] = json!("after_n_occurrences");
				config["endOccurrences"] = json!(occurrences);
				let recurrence = Recurrence::parse(&config).unwrap();
				for rule in &recurrence.rules {
					if rule.pattern == Pattern::EveryPeriod {
						assert_eq!(
							rule.last_of_every_period(occurrences),
							last_walked(rule),
							"{config}"
						);
					}
					let mut from = date("2023-12-01");
					while from < date("2028-06-01") {
						assert_eq!(
							Occurrences::new(rule, Some(from)).next_date().unwrap(),
							walked(rule, from),
							"{config} from {from}"
						);
						from = from.succ_opt().unwrap();
					}
				}
			}
		}
	}

	#[test]
	fn an_impossible_pattern_is_an_error_not_a_hang() {
		let config = json!({"frequency": "monthly", "interval": 12, "start": "2026-04-30",
			"patterns": [{"type": "day", "value": 31}]});
		let recurrence = Recurrence::parse(&config).unwrap();
		assert_eq!(
			recurrence.first_on_or_after(date("2026-04-01")),
			Err(RecurError::NoOccurrence)
		);
	}

	#[test]
	fn rejects_what_rschedule_rejects() {
		for config in [
			json!({"frequency": "Monthly", "start": "2026-01-01"}),
			json!({"frequency": "monthly", "start": ""}),
			json!({"frequency": "monthly"}),
			json!({"frequency": "monthly", "start": "2026-01-01", "interval": 1.5}),
			json!({"frequency": "monthly", "start": "2026-01-01", "patterns": [{"type": "day", "value": 32}]}),
			json!({"frequency": "monthly", "start": "2026-01-01", "patterns": [{"type": "XX", "value": 1}]}),
			json!({"frequency": "monthly", "start": "2026-01-01", "endMode": "after_n_occurrences", "endOccurrences": null}),
		] {
			assert!(
				matches!(Recurrence::parse(&config), Err(RecurError::Rejected(_))),
				"{config} should be rejected"
			);
		}
	}
}
