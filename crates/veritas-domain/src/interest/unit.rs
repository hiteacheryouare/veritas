use crate::{CoreError, FormatPrefs, Money};

/// The smallest amount a budget's currency has, in stored units: 100 for a
/// yen, 1 for a cent. Every interest figure is rounded to it here (INT-9.2).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SmallestUnit(i64);

fn stored(units: i128) -> Result<Money, CoreError> {
	i64::try_from(units)
		.map(Money::from_minor)
		.map_err(|_| CoreError::Overflow)
}

impl SmallestUnit {
	pub const CENT: SmallestUnit = SmallestUnit(1);

	pub fn of_places(places: u8) -> Self {
		SmallestUnit(10i64.pow(u32::from(2u8.saturating_sub(places))))
	}

	pub fn minor(self) -> i64 {
		self.0
	}

	/// This many of it.
	pub fn times(self, count: i64) -> Money {
		Money::from_minor(self.0.saturating_mul(count))
	}

	/// `numerator / denominator` stored units, neither below 0, half up.
	pub fn quotient(self, numerator: i128, denominator: i128) -> Result<Money, CoreError> {
		let each = denominator
			.checked_mul(i128::from(self.0))
			.ok_or(CoreError::Overflow)?;
		let count = numerator.checked_add(each / 2).ok_or(CoreError::Overflow)? / each;
		stored(count * i128::from(self.0))
	}

	/// The nearest amount in whole units, half away from 0.
	pub fn round(self, amount: Money) -> Money {
		let (amount, unit) = (i128::from(amount.minor()), i128::from(self.0));
		let whole = (amount.abs() + unit / 2) / unit * unit * amount.signum();
		stored(whole).unwrap_or(Money::from_minor(if amount < 0 {
			i64::MIN
		} else {
			i64::MAX
		}))
	}

	/// The share of the one at `at`, of `count` sharing `total`. What doesn't
	/// divide goes to the first of them, one unit each.
	pub fn share(self, total: Money, count: i64, at: i64) -> Money {
		let units = self.round(total).minor() / self.0;
		self.times(units / count + i64::from(at < units % count))
	}
}

impl FormatPrefs {
	/// The currency's own, whether or not fractions are hidden.
	pub fn smallest_unit(&self) -> SmallestUnit {
		SmallestUnit::of_places(self.decimal_places())
	}
}

#[cfg(test)]
mod tests {
	use super::*;

	#[test]
	fn a_figure_is_rounded_once_to_the_smallest_unit() {
		let yen = SmallestUnit::of_places(0);
		assert_eq!(yen.minor(), 100);
		assert_eq!(SmallestUnit::of_places(2), SmallestUnit::CENT);
		assert_eq!(SmallestUnit::of_places(3), SmallestUnit::CENT);
		// 49.996 is under half a yen, though it is 50.00 to the cent.
		assert_eq!(yen.quotient(49_996, 1_000).unwrap(), Money::ZERO);
		assert_eq!(yen.quotient(50_000, 1_000).unwrap(), Money::from_minor(100));
		assert_eq!(
			yen.round(Money::from_minor(-3_664)),
			Money::from_minor(-3_700)
		);
		assert_eq!(
			yen.round(Money::from_minor(-3_649)),
			Money::from_minor(-3_600)
		);
		assert_eq!(
			SmallestUnit::CENT
				.round(Money::from_minor(i64::MIN))
				.minor(),
			i64::MIN
		);
	}

	#[test]
	fn shares_add_up_to_the_whole() {
		for (unit, total) in [
			(SmallestUnit::CENT, 10_001),
			(SmallestUnit::of_places(0), 10_100),
		] {
			let shares = (0..3).map(|at| unit.share(Money::from_minor(total), 3, at).minor());
			let shares: Vec<_> = shares.collect();
			assert_eq!(shares.iter().sum::<i64>(), total);
			assert!(
				shares.iter().all(|share| share % unit.minor() == 0),
				"{shares:?}"
			);
			assert!(shares.is_sorted_by(|a, b| a >= b));
		}
	}
}
