use chrono::{DateTime, TimeDelta};

use crate::{CivilDate, CoreError};

/// How far a time zone is ahead of UTC from one moment on.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ZoneOffset {
	/// Milliseconds since 1970.
	pub from_ms: i64,
	pub seconds: i32,
}

/// The person's time zone, as the app gives it. Without one, days are UTC's.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct LocalTime(Vec<ZoneOffset>);

impl LocalTime {
	pub fn new(mut offsets: Vec<ZoneOffset>) -> Result<Self, CoreError> {
		const DAY: i32 = 24 * 60 * 60;
		if offsets.iter().any(|offset| offset.seconds.abs() >= DAY) {
			return Err(CoreError::Invalid(
				"a time zone is less than a day from UTC".to_owned(),
			));
		}
		offsets.sort_by_key(|offset| offset.from_ms);
		Ok(LocalTime(offsets))
	}

	/// The day it was there at a moment, by the offset in force then. A moment
	/// before the first offset uses that one.
	pub fn day_of(&self, at_ms: i64) -> Option<CivilDate> {
		let later = self.0.partition_point(|offset| offset.from_ms <= at_ms);
		let offset = self.0.get(later.saturating_sub(1));
		let ahead = TimeDelta::seconds(offset.map_or(0, |offset| offset.seconds).into());
		let there = DateTime::from_timestamp_millis(at_ms)?.checked_add_signed(ahead)?;
		Some(there.date_naive().into())
	}
}

#[cfg(test)]
mod tests {
	use super::*;

	const HOUR: i32 = 60 * 60;

	fn at(text: &str) -> i64 {
		DateTime::parse_from_rfc3339(text)
			.unwrap()
			.timestamp_millis()
	}

	fn day_of(time: &LocalTime, text: &str) -> String {
		time.day_of(at(text)).unwrap().to_string()
	}

	fn eastern() -> LocalTime {
		LocalTime::new(vec![
			ZoneOffset {
				from_ms: at("2026-11-01T06:00:00Z"),
				seconds: -5 * HOUR,
			},
			ZoneOffset {
				from_ms: at("2026-03-08T07:00:00Z"),
				seconds: -4 * HOUR,
			},
		])
		.unwrap()
	}

	#[test]
	fn a_moment_is_on_the_day_it_was_there_and_then() {
		let eastern = eastern();
		assert_eq!(day_of(&eastern, "2026-10-01T03:59:59Z"), "2026-09-30");
		assert_eq!(day_of(&eastern, "2026-10-01T04:00:00Z"), "2026-10-01");
		assert_eq!(day_of(&eastern, "2026-12-01T04:30:00Z"), "2026-11-30");
		assert_eq!(day_of(&eastern, "2026-12-01T05:00:00Z"), "2026-12-01");
		assert_eq!(day_of(&eastern, "2020-01-01T03:59:59Z"), "2019-12-31");
	}

	#[test]
	fn a_zone_ahead_of_utc_is_a_day_on_already() {
		let tokyo = LocalTime::new(vec![ZoneOffset {
			from_ms: 0,
			seconds: 9 * HOUR,
		}])
		.unwrap();
		assert_eq!(day_of(&tokyo, "2026-10-31T15:00:00Z"), "2026-11-01");
	}

	#[test]
	fn without_a_zone_days_are_utcs_and_a_wrong_one_is_refused() {
		let utc = LocalTime::default();
		assert_eq!(day_of(&utc, "2026-10-31T23:59:59Z"), "2026-10-31");
		assert_eq!(utc.day_of(i64::MAX), None);
		let wrong = ZoneOffset {
			from_ms: 0,
			seconds: 24 * HOUR,
		};
		assert!(LocalTime::new(vec![wrong]).is_err());
	}
}
