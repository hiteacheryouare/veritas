use std::iter::Sum;

use super::SmallestUnit;
use crate::{CoreError, Money};

/// A cent in the unit interest builds in (INT-9.1).
const CENT: i128 = 10_000_000_000;
const RATE: i128 = 100_000_000;

/// Days in the year a loan's lender divides by.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum DaysInYear {
	D365,
	D36525,
}

/// Interest that has built up, in ten-billionths of a cent.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, PartialOrd, Ord)]
pub struct Built(i128);

fn product(units: i128, by: i128) -> Result<i128, CoreError> {
	units.checked_mul(by).ok_or(CoreError::Overflow)
}

fn half_up(numerator: i128, denominator: i128) -> Result<i128, CoreError> {
	Ok(numerator
		.checked_add(denominator / 2)
		.ok_or(CoreError::Overflow)?
		/ denominator)
}

impl Built {
	pub const ZERO: Built = Built(0);

	pub fn of(amount: Money) -> Built {
		Built(i128::from(amount.minor()) * CENT)
	}

	pub fn units(self) -> i128 {
		self.0
	}

	/// One day on `base`, and on the interest already in `on` when it
	/// compounds. A balance of 0 or less earns nothing.
	pub fn day(base: Money, on: Built, rate_e8: i64, year: DaysInYear) -> Result<Built, CoreError> {
		let base = product(i128::from(base.minor()), CENT)?
			.checked_add(on.0)
			.ok_or(CoreError::Overflow)?;
		if base <= 0 || rate_e8 <= 0 {
			return Ok(Built::ZERO);
		}
		let year = match year {
			DaysInYear::D365 => RATE * 365,
			DaysInYear::D36525 => RATE / 100 * 36_525,
		};
		half_up(product(base, i128::from(rate_e8))?, year).map(Built)
	}

	pub fn times(self, days: i64) -> Result<Built, CoreError> {
		product(self.0, i128::from(days)).map(Built)
	}

	pub fn plus(self, other: Built) -> Result<Built, CoreError> {
		self.0
			.checked_add(other.0)
			.map(Built)
			.ok_or(CoreError::Overflow)
	}

	/// Half up to the currency's smallest unit, once (INT-9.2).
	pub fn rounded(self, unit: SmallestUnit) -> Result<Money, CoreError> {
		unit.quotient(self.0, CENT)
	}
}

impl Sum<Built> for Result<Built, CoreError> {
	fn sum<I: Iterator<Item = Built>>(mut all: I) -> Self {
		all.try_fold(Built::ZERO, Built::plus)
	}
}

/// `round_half_up(base x rate_e8 / 1200000000)` (INT-4.2).
pub fn month_interest(base: Money, rate_e8: i64, unit: SmallestUnit) -> Result<Money, CoreError> {
	let product = product(i128::from(base.minor().max(0)), i128::from(rate_e8.max(0)))?;
	unit.quotient(product, 12 * RATE)
}

#[cfg(test)]
mod tests {
	use super::*;

	fn cents(minor: i64) -> Money {
		Money::from_minor(minor)
	}

	fn cent(built: Built) -> Result<Money, CoreError> {
		built.rounded(SmallestUnit::CENT)
	}

	#[test]
	fn int_2_2_a_basis_point_is_not_fine_enough() {
		for (rate_e8, interest) in [
			(4_625_000, 115_625),
			(4_620_000, 115_500),
			(4_630_000, 115_750),
		] {
			assert_eq!(
				month_interest(cents(30_000_000), rate_e8, SmallestUnit::CENT).unwrap(),
				cents(interest)
			);
		}
		assert_eq!(
			month_interest(cents(200_000), 12_990_000, SmallestUnit::CENT).unwrap(),
			cents(2_165)
		);
	}

	#[test]
	fn a_loan_builds_the_same_each_day_its_balance_stands() {
		let build = |base, rate, year, days| {
			Built::day(cents(base), Built::ZERO, rate, year)
				.and_then(|day| day.times(days))
				.and_then(cent)
				.unwrap()
				.minor()
		};
		assert_eq!(build(2_000_000, 7_250_000, DaysInYear::D365, 31), 12_315);
		assert_eq!(build(1_967_315, 7_250_000, DaysInYear::D365, 28), 10_942);
		assert_eq!(build(2_000_000, 7_250_000, DaysInYear::D365, 59), 23_438);
		assert_eq!(build(1_200_000, 6_800_000, DaysInYear::D36525, 31), 6_926);
		assert_eq!(build(1_200_000, 6_800_000, DaysInYear::D36525, 30), 6_702);
		assert_eq!(build(-100, 6_800_000, DaysInYear::D365, 31), 0);
	}

	#[test]
	fn a_loan_at_hundreds_of_percent() {
		let base = cents(1_200_000);
		let days = |rate, year, days| {
			let day = Built::day(base, Built::ZERO, rate, year).unwrap();
			cent(day.times(days).unwrap()).unwrap().minor()
		};
		for (rate, month, thirty, thirty_one) in [
			(400_000_000, 400_000, 394_521, 407_671),
			(1_000_000_000, 1_000_000, 986_301, 1_019_178),
		] {
			let due = month_interest(base, rate, SmallestUnit::CENT).unwrap();
			assert_eq!(due, cents(month));
			assert_eq!(days(rate, DaysInYear::D365, 30), thirty);
			assert_eq!(days(rate, DaysInYear::D365, 31), thirty_one);
		}
	}

	#[test]
	fn the_largest_amount_we_store_holds_a_year_at_the_highest_rate() {
		let largest = cents((1 << 51) - 1);
		let most = crate::MAX_LOAN_RATE_E8;
		assert_eq!(
			month_interest(largest, most, SmallestUnit::CENT).unwrap(),
			cents(1_876_499_844_737_706)
		);
		let day = Built::day(largest, Built::ZERO, most, DaysInYear::D365).unwrap();
		assert_eq!(
			day.times(365).and_then(cent).unwrap(),
			cents(22_517_998_136_852_470)
		);
		assert!(month_interest(cents(i64::MAX), most, SmallestUnit::CENT).is_ok());
		assert!(Built::day(cents(i64::MAX), Built::ZERO, most, DaysInYear::D365).is_ok());
	}

	#[test]
	fn a_figure_too_large_to_hold_is_an_error() {
		let largest = cents(i64::MAX);
		let day = Built::day(largest, Built::ZERO, 100_000_000, DaysInYear::D365).unwrap();
		assert!(day.times(365).and_then(cent).is_ok());
		assert!(day.times(366).and_then(cent).is_err());
		assert!(Built::day(cents(1), Built(i128::MAX), 1, DaysInYear::D365).is_err());
		assert!(Built(i128::MAX / 2).rounded(SmallestUnit::CENT).is_err());
		assert_eq!(
			month_interest(largest, 100_000_000, SmallestUnit::CENT).unwrap(),
			cents(768_614_336_404_564_651)
		);
	}
}
