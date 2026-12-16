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
/// whole units with no decimals, and zero never has a sign.
pub(super) fn amount(money: Money, amounts: AiSnapshotAmounts) -> String {
	match amounts {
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
