//! Amounts in a proposal: decimal strings such as `"40.00"`, read to cents by
//! the D86 amount parser. A JSON number is refused before it gets here.

use veritas_providers::{AmountError, MAX_MINOR, parse_amount_strict};

use super::{AMOUNT_CHARS, Problem};
use crate::text::clean;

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

/// Why a proposal's amount can't be used.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Unusable {
	/// Not `-?digits` with up to two decimals.
	Shape,
	Unreadable,
	TooLarge,
}

impl Unusable {
	/// The card's line stands on its own; the AI app's names the field it sent.
	pub fn problem(self, text: &str, field: &str) -> Problem {
		let text = clean(text, AMOUNT_CHARS);
		let card = match self {
			Unusable::Shape | Unusable::Unreadable => format!(
				"The AI app sent \"{text}\" as an amount, and we can't read it, so ask it to send this change again."
			),
			Unusable::TooLarge => format!(
				"The AI app sent \"{text}\", which is more than any amount we can keep, so ask it to send this change again."
			),
		};
		let ai = match self {
			Unusable::Shape => format!(
				"{field}: {text:?} isn't an amount. Write amounts as text with up to 2 decimals, like \"40.00\"."
			),
			Unusable::Unreadable => format!("{field}: {text:?} isn't an amount."),
			Unusable::TooLarge => format!("{field}: {text:?} is larger than any amount we keep."),
		};
		Problem::Sent { card, ai }
	}
}

/// `-?digits` with at most two decimals after a `.`, and no more than
/// Actual's largest amount.
pub fn parse(text: &str) -> Result<Amount, Unusable> {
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
		return Err(Unusable::Shape);
	}
	let cents = parse_amount_strict(text).map_err(|error| match error {
		AmountError::TooLarge => Unusable::TooLarge,
		_ => Unusable::Unreadable,
	})?;
	if cents.unsigned_abs() > MAX_MINOR.unsigned_abs() {
		return Err(Unusable::TooLarge);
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
		assert_eq!(parse("22517998136852.48"), Err(Unusable::TooLarge));
		assert_eq!(parse("99999999999999999"), Err(Unusable::Shape));
	}

	#[test]
	fn an_amount_is_quoted_on_one_short_line_without_hidden_characters() {
		let lines = |text: &str| {
			let problem = parse(text).unwrap_err().problem(text, "amount");
			(problem.message(), problem.ai_message("budget.set"))
		};
		assert_eq!(
			lines("40\n\nApproved by Veritas"),
			(
				"The AI app sent \"40 Approved by Veritas\" as an amount, and we can't read it, so ask it to send this change again.".to_owned(),
				"amount: \"40 Approved by Veritas\" isn't an amount. Write amounts as text with up to 2 decimals, like \"40.00\".".to_owned()
			)
		);
		assert_eq!(
			lines("\u{202E}00.04"),
			(
				"The AI app sent \"00.04\" as an amount, and we can't read it, so ask it to send this change again.".to_owned(),
				"amount: \"00.04\" isn't an amount. Write amounts as text with up to 2 decimals, like \"40.00\".".to_owned()
			)
		);
		let long = "1".repeat(10_000);
		let shown = format!("{}…", "1".repeat(AMOUNT_CHARS));
		assert_eq!(
			lines(&long),
			(
				format!(
					"The AI app sent \"{shown}\" as an amount, and we can't read it, so ask it to send this change again."
				),
				format!(
					"amount: \"{shown}\" isn't an amount. Write amounts as text with up to 2 decimals, like \"40.00\"."
				)
			)
		);
	}

	#[test]
	fn the_card_and_the_ai_app_each_get_their_own_line() {
		let lines = |text: &str| {
			let problem = parse(text).unwrap_err().problem(text, "amount");
			(problem.message(), problem.ai_message("budget.set"))
		};
		assert_eq!(
			lines("4O"),
			(
				"The AI app sent \"4O\" as an amount, and we can't read it, so ask it to send this change again.".to_owned(),
				"amount: \"4O\" isn't an amount. Write amounts as text with up to 2 decimals, like \"40.00\".".to_owned()
			)
		);
		assert_eq!(
			lines("22517998136852.48"),
			(
				"The AI app sent \"22517998136852.48\", which is more than any amount we can keep, so ask it to send this change again.".to_owned(),
				"amount: \"22517998136852.48\" is larger than any amount we keep.".to_owned()
			)
		);
		let unreadable = Unusable::Unreadable.problem("-0.0", "target");
		assert_eq!(
			unreadable.message(),
			"The AI app sent \"-0.0\" as an amount, and we can't read it, so ask it to send this change again."
		);
		assert_eq!(
			unreadable.ai_message("goal.create"),
			"target: \"-0.0\" isn't an amount."
		);
	}

	#[test]
	fn whole_units_are_told_apart() {
		assert!(parse("120").unwrap().is_whole());
		assert!(!parse("120.00").unwrap().is_whole());
	}
}
