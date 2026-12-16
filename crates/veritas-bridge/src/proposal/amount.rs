//! Amounts in a proposal: decimal strings such as `"40.00"`, read to cents by
//! the D86 amount parser. A JSON number is refused before it gets here.

use veritas_providers::{MAX_MINOR, parse_amount_strict};

/// An amount as the AI wrote it and in cents.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Amount {
	pub cents: i64,
	pub text: String,
}

impl Amount {
	/// Whole units with no decimal point, as a snapshot with rounded amounts
	/// prints them.
	pub fn is_whole(&self) -> bool {
		!self.text.contains('.')
	}
}

/// `-?digits` with at most two decimals after a `.`, and no more than
/// Actual's largest amount.
pub fn parse(text: &str) -> Result<Amount, String> {
	let digits = text.strip_prefix('-').unwrap_or(text);
	let (whole, fraction) = match digits.split_once('.') {
		Some((whole, fraction)) => (whole, Some(fraction)),
		None => (digits, None),
	};
	let shaped = !whole.is_empty()
		&& whole.len() <= 16
		&& whole.bytes().all(|b| b.is_ascii_digit())
		&& fraction
			.is_none_or(|f| (1..=2).contains(&f.len()) && f.bytes().all(|b| b.is_ascii_digit()));
	if !shaped {
		return Err(format!(
			"{text:?} isn't an amount. Write amounts as text with up to 2 decimals, like \"40.00\"."
		));
	}
	let cents = parse_amount_strict(text).map_err(|_| format!("{text:?} isn't an amount."))?;
	if cents.unsigned_abs() > MAX_MINOR.unsigned_abs() {
		return Err(format!("{text:?} is larger than any amount Veritas keeps."));
	}
	Ok(Amount {
		cents,
		text: text.to_owned(),
	})
}

#[cfg(test)]
mod tests {
	use super::*;

	#[test]
	fn decimal_strings_read_to_cents() {
		for (text, cents) in [
			("40.00", 4000),
			("40", 4000),
			("40.5", 4050),
			("-38.20", -3820),
			("0.01", 1),
			("0", 0),
			("2251799813685.24", 225_179_981_368_524),
		] {
			assert_eq!(parse(text).unwrap().cents, cents, "{text}");
		}
	}

	#[test]
	fn anything_else_is_refused() {
		for text in [
			"", "-", ".5", "40.", "40.001", "1,234.00", "1e3", "+40", " 40", "40 ", "4O", "NaN",
			"Infinity", "--1", "1.2.3", "$40",
		] {
			assert!(parse(text).is_err(), "{text:?}");
		}
	}

	#[test]
	fn beyond_the_largest_amount_is_refused() {
		assert!(parse("22517998136852.47").is_ok());
		assert!(parse("22517998136852.48").is_err());
		assert!(parse("99999999999999999").is_err());
	}

	#[test]
	fn whole_units_are_told_apart() {
		assert!(parse("120").unwrap().is_whole());
		assert!(!parse("120.00").unwrap().is_whole());
	}
}
