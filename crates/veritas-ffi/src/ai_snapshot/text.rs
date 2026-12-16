use veritas_domain::{CoreError, Money};

use super::AiSnapshotAmounts;

pub(super) use veritas_bridge::text::{NAME_CHARS, NOTE_CHARS, PAYEE_CHARS, clean};

/// SNAP-7.2: `amount` to the nearest `step` stored units, ties away from
/// zero. A result that doesn't fit is an error, never a clamp.
pub(super) fn round_to(amount: Money, step: i64) -> Result<Money, CoreError> {
	let magnitude = i128::from(amount.minor().unsigned_abs());
	let step = i128::from(step);
	let rounded = (magnitude + step / 2) / step * step;
	let signed = if amount.is_negative() {
		-rounded
	} else {
		rounded
	};
	i64::try_from(signed)
		.map(Money::from_minor)
		.map_err(|_| CoreError::Overflow)
}

/// SNAP-0.3 and SNAP-7.5: an exact amount has 2 decimals, a rounded one is
/// whole units with no decimals, and zero never has a sign. With percentages
/// only no amount is ever written, so that mode writes nothing readable.
pub(super) fn amount(money: Money, amounts: AiSnapshotAmounts) -> String {
	debug_assert!(
		amounts != AiSnapshotAmounts::Percent,
		"an amount was written in a percentages-only snapshot"
	);
	match amounts {
		AiSnapshotAmounts::Percent => "n/a".to_owned(),
		AiSnapshotAmounts::Exact => money.to_string(),
		AiSnapshotAmounts::RoundTo10 | AiSnapshotAmounts::RoundTo100 => {
			debug_assert!(
				money.minor() % 1_000 == 0,
				"{} was not rounded before it was written",
				money.minor()
			);
			(money.minor() / 100).to_string()
		}
	}
}

/// SNAP-7.9: `figure` as tenths of a percent of `base`, ties away from zero,
/// one decimal. A base at or below 0 has no share.
pub(super) fn share(figure: Money, base: Money) -> Result<Option<String>, CoreError> {
	if base.minor() <= 0 {
		return Ok(None);
	}
	let n = i128::from(figure.minor());
	let d = i128::from(base.minor());
	let magnitude = n
		.unsigned_abs()
		.checked_mul(2000)
		.and_then(|scaled| scaled.checked_add(d.unsigned_abs()))
		.ok_or(CoreError::Overflow)?
		/ (2 * d.unsigned_abs());
	let tenths = i64::try_from(magnitude).map_err(|_| CoreError::Overflow)?;
	let sign = if n < 0 && tenths > 0 { "-" } else { "" };
	Ok(Some(format!("{sign}{}.{}", tenths / 10, tenths % 10)))
}

/// How one figure is written: its amount, or with percentages only its share
/// of the section's base under the amount key plus `Share`.
#[derive(Debug, Clone, Copy)]
pub(super) struct Shown(pub AiSnapshotAmounts);

impl Shown {
	pub(super) fn percent(self) -> bool {
		self.0 == AiSnapshotAmounts::Percent
	}

	pub(super) fn amount(self, money: Money) -> String {
		amount(money, self.0)
	}

	pub(super) fn of(self, money: Money, base: Money) -> Result<Option<String>, CoreError> {
		if self.percent() {
			share(money, base)
		} else {
			Ok(Some(self.amount(money)))
		}
	}

	pub(super) fn key(self, key: &str) -> String {
		if self.percent() {
			format!("{key}Share")
		} else {
			key.to_owned()
		}
	}
}

#[cfg(test)]
mod tests {
	use super::*;

	fn rounded(cents: i64, step: i64) -> String {
		let money = round_to(Money::from_minor(cents), step).unwrap();
		amount(money, AiSnapshotAmounts::RoundTo10)
	}

	#[test]
	fn snap_7_table() {
		let rows: [(i64, &str, &str); 10] = [
			(499, "0", "0"),
			(500, "10", "0"),
			(1500, "20", "0"),
			(-499, "0", "0"),
			(-500, "-10", "0"),
			(-7500, "-80", "-100"),
			(4999, "50", "0"),
			(5000, "50", "100"),
			(-5000, "-50", "-100"),
			(388_800, "3890", "3900"),
		];
		for (cents, ten, hundred) in rows {
			assert_eq!(rounded(cents, 1_000), ten, "{cents} to 10");
			assert_eq!(rounded(cents, 10_000), hundred, "{cents} to 100");
		}
	}

	#[test]
	fn a_rounded_result_that_does_not_fit_is_an_error() {
		assert!(round_to(Money::from_minor(i64::MAX), 10_000).is_err());
		assert!(round_to(Money::from_minor(i64::MIN), 10_000).is_err());
	}

	fn tenths(figure: i64, base: i64) -> Option<String> {
		share(Money::from_minor(figure), Money::from_minor(base)).unwrap()
	}

	#[test]
	fn snap_7_9_worked_examples() {
		let rows: [(i64, i64, &str); 11] = [
			(388_800, 2_073_800, "18.7"),
			(520_000, 2_073_800, "25.1"),
			(-7_500, 955_500, "-0.8"),
			(-948_000, 955_500, "-99.2"),
			(955_500, 2_073_800, "46.1"),
			(1_118_300, 2_073_800, "53.9"),
			(65_500, 300_000, "21.8"),
			(234_500, 300_000, "78.2"),
			(32_000, 300_000, "10.7"),
			(20_000, 300_000, "6.7"),
			(182_500, 300_000, "60.8"),
		];
		for (figure, base, text) in rows {
			assert_eq!(
				tenths(figure, base).as_deref(),
				Some(text),
				"{figure}/{base}"
			);
		}
	}

	#[test]
	fn p_2_to_p_7() {
		assert_eq!(tenths(27_000, 500_000).as_deref(), Some("5.4"));
		assert_eq!(tenths(450_000, 500_000).as_deref(), Some("90.0"));
		assert_eq!(tenths(-3_000, 500_000).as_deref(), Some("-0.6"));
		assert_eq!(tenths(0, 500_000).as_deref(), Some("0.0"));
		assert_eq!(tenths(1, 2_000).as_deref(), Some("0.1"));
		assert_eq!(tenths(-1, 2_000).as_deref(), Some("-0.1"));
		assert_eq!(tenths(1, 3_000).as_deref(), Some("0.0"));
		assert_eq!(tenths(-1, 3_000).as_deref(), Some("0.0"));
		assert_eq!(tenths(5, 1_000).as_deref(), Some("0.5"));
		assert_eq!(tenths(5_000, 0), None);
		assert_eq!(tenths(5_000, -10_000), None);
		assert_eq!(tenths(-10_000, 300_000).as_deref(), Some("-3.3"));
		assert_eq!(tenths(600_000, 300_000).as_deref(), Some("200.0"));
	}

	#[test]
	fn a_share_that_does_not_fit_is_an_error() {
		assert!(share(Money::from_minor(i64::MAX), Money::from_minor(1)).is_err());
		assert_eq!(
			share(Money::from_minor(i64::MIN), Money::from_minor(i64::MAX))
				.unwrap()
				.as_deref(),
			Some("-100.0")
		);
	}

	#[test]
	fn exact_amounts_keep_two_places() {
		assert_eq!(
			amount(Money::from_minor(-5), AiSnapshotAmounts::Exact),
			"-0.05"
		);
		assert_eq!(
			amount(Money::from_minor(0), AiSnapshotAmounts::Exact),
			"0.00"
		);
	}
}
