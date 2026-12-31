use std::collections::BTreeMap;

use crate::{AccountId, AccountRate, BudgetData, CivilDate, CoreError};

use super::{RateBasis, rate_from_apy};

pub const MAX_SAVINGS_RATE_E8: i64 = 100_000_000;
pub const MAX_LOAN_RATE_E8: i64 = 1_000_000_000;
/// Above this a loan's rate is asked about once before it is saved.
const HIGH_LOAN_RATE_E8: i64 = 100_000_000;
/// One percent.
const PERCENT: i64 = 1_000_000;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RateProblem {
	NotANumber,
	/// Below 0, or above the most asked for.
	OutOfRange,
	TooManyDecimals,
}

pub fn is_high_loan_rate(rate_e8: i64) -> bool {
	rate_e8 > HIGH_LOAN_RATE_E8
}

/// A percentage as a person types it, with up to 5 decimals and no more than
/// `most` (INT-2.1).
pub fn parse_rate(text: &str, most: i64) -> Result<i64, RateProblem> {
	let text = text.trim();
	let text = text.strip_suffix('%').map_or(text, str::trim_end);
	if let Some(rest) = text.strip_prefix(['-', '\u{2212}']) {
		return Err(match parse_rate(rest, most) {
			Err(RateProblem::NotANumber) => RateProblem::NotANumber,
			_ => RateProblem::OutOfRange,
		});
	}
	let (whole, decimals) = text.split_once(['.', ',']).unwrap_or((text, ""));
	let digits = |part: &str| part.bytes().all(|byte| byte.is_ascii_digit());
	if (whole.is_empty() && decimals.is_empty()) || !digits(whole) || !digits(decimals) {
		return Err(RateProblem::NotANumber);
	}
	let decimals = decimals.trim_end_matches('0');
	if decimals.len() > 5 {
		return Err(RateProblem::TooManyDecimals);
	}
	let whole = whole.trim_start_matches('0');
	if whole.len() > 4 {
		return Err(RateProblem::OutOfRange);
	}
	let number = |part: &str| part.parse::<i64>().unwrap_or(0);
	let rate = number(whole) * PERCENT + number(&format!("{decimals:0<6}"));
	if rate > most {
		return Err(RateProblem::OutOfRange);
	}
	Ok(rate)
}

/// The percentage without its sign: 4.40, 4.625, 0.
pub fn rate_text(rate_e8: i64, decimal_point: char) -> String {
	if rate_e8 == 0 {
		return "0".to_owned();
	}
	let decimals = format!("{:06}", rate_e8 % PERCENT);
	let decimals = decimals.trim_end_matches('0');
	format!("{}{decimal_point}{decimals:0<2}", rate_e8 / PERCENT)
}

/// An account's rates in the order they take effect, each as the interest
/// rate it means.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct RateHistory {
	undated: Option<Effective>,
	dated: BTreeMap<CivilDate, Effective>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Effective {
	rate_e8: i64,
	waives_unpaid: bool,
}

impl RateHistory {
	/// `a_year` is how often an APY compounds.
	pub fn of(budget: &BudgetData, account: &AccountId, a_year: u32) -> Result<Self, CoreError> {
		Self::from_rates(budget.rates_of(account), a_year)
	}

	/// One rate for every day.
	pub fn flat(rate_e8: i64) -> Self {
		RateHistory {
			undated: Some(Effective {
				rate_e8,
				waives_unpaid: false,
			}),
			..RateHistory::default()
		}
	}

	pub fn from_rates<'a>(
		rates: impl Iterator<Item = &'a AccountRate>,
		a_year: u32,
	) -> Result<Self, CoreError> {
		let mut history = RateHistory::default();
		for rate in rates {
			let effective = Effective {
				rate_e8: match rate.basis {
					RateBasis::Nominal => rate.rate_e8,
					RateBasis::Apy => rate_from_apy(rate.rate_e8, a_year)?,
				},
				waives_unpaid: rate.waives_unpaid,
			};
			match rate.from {
				None => history.undated = Some(effective),
				Some(from) => {
					history.dated.insert(from, effective);
				}
			}
		}
		Ok(history)
	}

	fn effective(&self, day: CivilDate) -> Option<Effective> {
		self.dated
			.range(..=day)
			.next_back()
			.map(|(_, rate)| *rate)
			.or(self.undated)
	}

	/// `None` is no rate, which is not 0% (INT-2.4).
	pub fn on(&self, day: CivilDate) -> Option<i64> {
		self.effective(day).map(|rate| rate.rate_e8)
	}

	pub fn waives_unpaid(&self, day: CivilDate) -> bool {
		self.effective(day).is_some_and(|rate| rate.waives_unpaid)
	}

	/// The first day after `day` the rate changes.
	pub fn next_change(&self, day: CivilDate) -> Option<CivilDate> {
		use std::ops::Bound::{Excluded, Unbounded};
		self.dated
			.range((Excluded(day), Unbounded))
			.next()
			.map(|(from, _)| *from)
	}

	/// The first day it has a rate at all. `None` inside is from the beginning.
	pub fn starts(&self) -> Option<Option<CivilDate>> {
		if self.undated.is_some() {
			return Some(None);
		}
		self.dated.keys().next().map(|from| Some(*from))
	}

	pub fn is_empty(&self) -> bool {
		self.undated.is_none() && self.dated.is_empty()
	}
}

#[cfg(test)]
mod tests {
	use super::*;

	#[test]
	fn a_typed_percentage_is_stored_exactly() {
		for (text, rate) in [
			("4.625", 4_625_000),
			("4,625", 4_625_000),
			(" 4.40 % ", 4_400_000),
			("0", 0),
			("100", 100_000_000),
			(".5", 500_000),
			("7.", 7_000_000),
			("6.12345", 6_123_450),
			("6.123450", 6_123_450),
		] {
			assert_eq!(parse_rate(text, MAX_SAVINGS_RATE_E8), Ok(rate), "{text}");
		}
		for (text, problem) in [
			("", RateProblem::NotANumber),
			(".", RateProblem::NotANumber),
			("four", RateProblem::NotANumber),
			("4.4.4", RateProblem::NotANumber),
			("-1", RateProblem::OutOfRange),
			("100.00001", RateProblem::OutOfRange),
			("400", RateProblem::OutOfRange),
			("99999999999999999999", RateProblem::OutOfRange),
			("4.123456", RateProblem::TooManyDecimals),
		] {
			assert_eq!(
				parse_rate(text, MAX_SAVINGS_RATE_E8),
				Err(problem),
				"{text}"
			);
		}
	}

	#[test]
	fn a_loan_can_charge_up_to_1000_percent() {
		let read = |text| parse_rate(text, MAX_LOAN_RATE_E8);
		assert_eq!(read("400"), Ok(400_000_000));
		assert_eq!(read("0999.99999"), Ok(999_999_990));
		assert_eq!(read("1000"), Ok(1_000_000_000));
		for text in ["1000.00001", "1000.01", "1001", "10000", "-400"] {
			assert_eq!(read(text), Err(RateProblem::OutOfRange), "{text}");
		}
		assert_eq!(read("1,000"), Ok(1_000_000));
		assert_eq!(rate_text(1_000_000_000, '.'), "1000.00");
	}

	#[test]
	fn only_a_loan_rate_above_100_percent_is_asked_about() {
		assert!(!is_high_loan_rate(100_000_000));
		assert!(is_high_loan_rate(100_000_010));
	}

	#[test]
	fn a_rate_reads_with_at_least_two_decimals() {
		for (rate, text) in [
			(4_400_000, "4.40"),
			(4_625_000, "4.625"),
			(7_000_000, "7.00"),
			(0, "0"),
			(5_000, "0.005"),
			(100_000_000, "100.00"),
		] {
			assert_eq!(rate_text(rate, '.'), text);
		}
		assert_eq!(rate_text(4_625_000, ','), "4,625");
	}

	#[test]
	fn the_rate_of_a_day_is_the_latest_one_from_then() {
		let day = |month, day| CivilDate::new(2027, month, day).unwrap();
		let rate = |from, rate_e8| AccountRate {
			account: AccountId::new("a"),
			from,
			rate_e8,
			basis: RateBasis::Nominal,
			waives_unpaid: false,
		};
		let dated = [rate(Some(day(3, 1)), 0), rate(Some(day(5, 1)), 6_000_000)];
		let history = RateHistory::from_rates(dated.iter(), 365).unwrap();
		assert_eq!(history.on(day(2, 28)), None);
		assert_eq!(history.on(day(3, 1)), Some(0));
		assert_eq!(history.on(day(4, 30)), Some(0));
		assert_eq!(history.on(day(5, 1)), Some(6_000_000));
		assert_eq!(history.next_change(day(3, 1)), Some(day(5, 1)));
		assert_eq!(history.starts(), Some(Some(day(3, 1))));
		let first = rate(None, 5_000_000);
		let history = RateHistory::from_rates([&first].into_iter().chain(&dated), 365).unwrap();
		assert_eq!(history.on(day(2, 28)), Some(5_000_000));
		assert_eq!(history.starts(), Some(None));
	}
}
