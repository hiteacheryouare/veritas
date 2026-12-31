use super::SmallestUnit;
use crate::{CoreError, Money};

/// Powers are of numbers near 1, held in units of 10^-18 (INT-9.3).
const ONE: i128 = 1_000_000_000_000_000_000;
const RATE: i128 = 100_000_000;
const TO_RATE: i128 = ONE / RATE;

fn times(a: i128, b: i128) -> Option<i128> {
	Some(a.checked_mul(b)? / ONE)
}

/// `None` when it is too large to hold, which is larger than any limit asked
/// about.
fn power(base: i128, mut exponent: u32) -> Option<i128> {
	let mut square = base;
	let mut product = ONE;
	while exponent > 0 {
		if exponent & 1 == 1 {
			product = times(product, square)?;
		}
		exponent >>= 1;
		if exponent > 0 {
			square = times(square, square)?;
		}
	}
	Some(product)
}

/// The largest `x` in `[from, to]` that `fits`, where everything below a
/// number that fits does too.
fn largest(from: i128, to: i128, fits: impl Fn(i128) -> bool) -> i128 {
	let (mut low, mut high) = (from, to);
	while low < high {
		let middle = low + (high - low + 1) / 2;
		if fits(middle) {
			low = middle;
		} else {
			high = middle - 1;
		}
	}
	low
}

fn rounded(numerator: i128, denominator: i128) -> Result<i64, CoreError> {
	i64::try_from((numerator + denominator / 2) / denominator).map_err(|_| CoreError::Overflow)
}

/// `(1 + rate / n)^n - 1`, for `n` compoundings a year.
pub fn apy_from_rate(rate_e8: i64, a_year: u32) -> Result<i64, CoreError> {
	let each = ONE + i128::from(rate_e8.max(0)) * TO_RATE / i128::from(a_year.max(1));
	let year = power(each, a_year).ok_or(CoreError::Overflow)?;
	rounded(year - ONE, TO_RATE)
}

/// `n x ((1 + APY)^(1/n) - 1)`.
pub fn rate_from_apy(apy_e8: i64, a_year: u32) -> Result<i64, CoreError> {
	let year = ONE + i128::from(apy_e8.max(0)) * TO_RATE;
	let each = largest(ONE, year, |x| {
		power(x, a_year).is_some_and(|total| total <= year)
	});
	rounded(i128::from(a_year) * (each - ONE), TO_RATE)
}

/// Every figure a rate could be and still round to the interest given, and
/// the simplest of them (INT-8.2).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Range {
	low: i64,
	high: i64,
}

impl Range {
	/// The one with the fewest decimals, and of several the nearest the middle.
	fn simplest(self) -> i64 {
		let middle = i128::from(self.low) + i128::from(self.high);
		let mut step = 100_000_000i64;
		while step > 1 {
			let first = self.low.div_euclid(step) + i64::from(self.low.rem_euclid(step) != 0);
			let last = self.high.div_euclid(step);
			let best = (first..=last)
				.min_by_key(|count| (i128::from(*count) * i128::from(step) * 2 - middle).abs());
			if let Some(best) = best {
				return best * step;
			}
			step /= 10;
		}
		i64::try_from(middle / 2).unwrap_or(self.low)
	}
}

/// The APY that turned a daily average balance into this much interest over
/// `days`. `None` when it would be more than 100% a year.
pub fn inferred_apy(
	interest: Money,
	daily_balances: i128,
	days: u32,
	unit: SmallestUnit,
) -> Result<Option<i64>, CoreError> {
	if interest.minor() <= 0 || daily_balances <= 0 || days == 0 {
		return Ok(None);
	}
	let bound = |half_cents: i128| -> Option<i64> {
		let earned = half_cents.checked_mul(i128::from(days))?.checked_mul(ONE)?
			/ (daily_balances.checked_mul(2)?);
		let a_day = largest(ONE, ONE + earned, |x| {
			power(x, days).is_some_and(|total| total <= ONE + earned)
		});
		let year = power(a_day, 365)?;
		(year <= 2 * ONE).then(|| i64::try_from((year - ONE) / TO_RATE).ok())?
	};
	let twice = i128::from(interest.minor()) * 2;
	let half = i128::from(unit.minor());
	let (Some(low), Some(high)) = (bound(twice - half), bound(twice + half)) else {
		return Ok(None);
	};
	Ok(Some(Range { low: low + 1, high }.simplest()))
}

/// `interest x per_year / base`, for the rate a loan charged. `None` when it
/// would be more than a loan can have. `base` is a sum over days, or one balance.
pub fn inferred_rate(
	interest: Money,
	base: i128,
	per_year_hundredths: i128,
	unit: SmallestUnit,
) -> Result<Option<i64>, CoreError> {
	if interest.minor() <= 0 || base <= 0 {
		return Ok(None);
	}
	let bound = |half_cents: i128| -> Result<i128, CoreError> {
		let top = half_cents
			.checked_mul(per_year_hundredths)
			.and_then(|top| top.checked_mul(RATE))
			.ok_or(CoreError::Overflow)?;
		Ok(top / base.checked_mul(200).ok_or(CoreError::Overflow)?)
	};
	let twice = i128::from(interest.minor()) * 2;
	let half = i128::from(unit.minor());
	let (low, high) = (bound(twice - half)? + 1, bound(twice + half)?);
	let (Ok(low), Ok(high)) = (i64::try_from(low), i64::try_from(high)) else {
		return Ok(None);
	};
	if low > super::MAX_LOAN_RATE_E8 {
		return Ok(None);
	}
	Ok(Some(
		Range {
			low,
			high: high.max(low),
		}
		.simplest(),
	))
}

#[cfg(test)]
mod tests {
	use super::*;

	#[test]
	fn int_2_10_both_directions() {
		for (apy, a_year, rate) in [
			(4_400_000, 365, 4_306_203),
			(4_400_000, 12, 4_313_684),
			(4_500_000, 365, 4_401_954),
			(4_500_000, 12, 4_409_771),
			(4_500_000, 4, 4_425_996),
			(4_000_000, 365, 3_922_282),
			(0, 365, 0),
		] {
			assert_eq!(rate_from_apy(apy, a_year).unwrap(), rate, "{apy} {a_year}");
			assert_eq!(apy_from_rate(rate, a_year).unwrap(), apy, "{rate} {a_year}");
		}
		assert_eq!(apy_from_rate(4_400_000, 365).unwrap(), 4_497_958);
		assert_eq!(apy_from_rate(100_000_000, 1).unwrap(), 100_000_000);
		assert_eq!(rate_from_apy(100_000_000, 1).unwrap(), 100_000_000);
	}

	#[test]
	fn int_8_2_a_month_of_interest_is_4_40_percent() {
		let all_month = 1_000_000 * 31;
		let found =
			inferred_apy(Money::from_minor(3_664), all_month, 31, SmallestUnit::CENT).unwrap();
		assert_eq!(found, Some(4_400_000));
		assert_eq!(
			inferred_apy(
				Money::from_minor(900_000),
				all_month,
				31,
				SmallestUnit::CENT
			)
			.unwrap(),
			None
		);
		assert_eq!(
			inferred_apy(Money::ZERO, all_month, 31, SmallestUnit::CENT).unwrap(),
			None
		);
	}

	#[test]
	fn int_8_5_a_high_apy_is_found_up_to_100_percent() {
		for days in [1, 7, 28, 31, 92, 365] {
			for apy in [4_400_000, 18_000_000, 20_400_000, 55_000_000, 99_000_000] {
				let year = ONE + i128::from(apy) * TO_RATE;
				let a_day = largest(ONE, year, |x| {
					power(x, 365).is_some_and(|total| total <= year)
				});
				let balance = 100_000_000_i128;
				let interest = (power(a_day, days).unwrap() - ONE) * balance / ONE;
				let found = inferred_apy(
					Money::from_minor(i64::try_from(interest).unwrap()),
					balance * i128::from(days),
					days,
					SmallestUnit::CENT,
				);
				let found = found.unwrap().unwrap_or_else(|| panic!("{apy} {days}"));
				assert!((found - apy).abs() < 2_000, "{apy} {days}: {found}");
			}
			let doubled = inferred_apy(
				Money::from_minor(110_000_000),
				100_000_000 * i128::from(days),
				days,
				SmallestUnit::CENT,
			);
			assert_eq!(doubled.unwrap(), None, "{days}");
		}
	}

	#[test]
	fn int_8_4_one_payment_fits_two_loan_rates() {
		let interest = Money::from_minor(12_315);
		let daily = inferred_rate(interest, 2_000_000 * 31, 36_500, SmallestUnit::CENT).unwrap();
		assert_eq!(daily, Some(7_250_000));
		let monthly = inferred_rate(interest, 2_000_000, 1_200, SmallestUnit::CENT).unwrap();
		assert_eq!(monthly, Some(7_389_000));
	}

	#[test]
	fn the_simplest_number_in_a_range_is_offered() {
		for (low, high, simplest) in [
			(4_399_600, 4_400_900, 4_400_000),
			(7_249_666, 7_250_254, 7_250_000),
			(1_234_567, 1_234_569, 1_234_568),
			(4_100_000, 4_900_000, 4_500_000),
		] {
			assert_eq!(Range { low, high }.simplest(), simplest);
		}
	}
}
