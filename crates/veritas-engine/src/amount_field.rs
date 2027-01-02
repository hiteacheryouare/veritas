//! Editing an amount field the way Actual's `InputValue` works: focus shows
//! the value as edit text, each keystroke goes through the single-operator
//! rule (a lone operator typed over the selection appends to the value), and
//! commit evaluates the text as it stands. Anything that doesn't evaluate to
//! a storable amount keeps the old value (D37) with a reason the UI can show.

use veritas_domain::{FormatPrefs, Money};

use crate::arithmetic::{NumberFormat, eval_expression};

/// The largest magnitude Actual's `safeNumber` accepts, 2^51 − 1.
pub const MAX_SAFE_MINOR: i64 = (1 << 51) - 1;

const OPERATORS: [char; 5] = ['+', '-', '*', '/', '^'];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Rejection {
	Empty,
	NotAnAmount,
	/// Division by zero or an overflow to infinity.
	NotFinite,
	TooLarge,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct AmountEdit {
	pub amount: Money,
	pub rejection: Option<Rejection>,
}

/// Actual's `forEdit` at two places, as the register shows amounts:
/// grouping separators, no currency symbol, two decimals unless the fraction
/// is hidden, and `-0` shown as `0`.
pub fn edit_text(amount: Money, format: NumberFormat, hide_fraction: bool) -> String {
	amount_text(amount, format, if hide_fraction { 0 } else { 2 })
}

/// The register's edit text (`serializeTransaction` with
/// `integerToCurrencyWithDecimal`): when the budget hides fractions, only a
/// whole amount drops them. Cents that aren't zero always show, so opening
/// and committing a field never rounds the stored amount.
pub fn register_edit_text(amount: Money, format: NumberFormat, hide_fraction: bool) -> String {
	edit_text(amount, format, hide_fraction && amount.minor() % 100 == 0)
}

/// Actual's budget `forEdit` (`useFormat.ts:214-232`, CLS-12.17): the stored
/// amount over 100 at the currency's places, a stored fraction always with
/// both decimals, and no decimals at all when the budget hides fractions.
pub fn budget_edit_text(
	amount: Money,
	format: NumberFormat,
	hide_fraction: bool,
	currency_places: u8,
) -> String {
	let places = if hide_fraction {
		0
	} else if amount.minor() % 100 != 0 {
		2
	} else {
		currency_places
	};
	amount_text(amount, format, places)
}

/// A stored amount (2 implied decimals in every currency, CLS-12.15) shown
/// with `places` decimals, rounded half away from zero, with a hyphen for a
/// negative and none on an amount that shows as zero.
pub fn amount_text(amount: Money, format: NumberFormat, places: u8) -> String {
	let digits = magnitude_text(amount.minor().unsigned_abs(), format, places);
	if amount.is_negative() && digits.bytes().any(|b| b.is_ascii_digit() && b != b'0') {
		format!("-{digits}")
	} else {
		digits
	}
}

/// The digits of a stored magnitude shown with `places` decimals, without a
/// sign. Fewer than 2 places round half away from zero, as Intl does; more
/// than 2 pad with zeros that are never stored.
fn magnitude_text(magnitude: u64, format: NumberFormat, places: u8) -> String {
	let (whole, fraction) = match places {
		0 => (magnitude / 100 + u64::from(magnitude % 100 >= 50), None),
		1 => {
			let tenths = magnitude / 10 + u64::from(magnitude % 10 >= 5);
			(tenths / 10, Some(format!("{}", tenths % 10)))
		}
		_ => {
			let padding = "0".repeat(usize::from(places - 2));
			(
				magnitude / 100,
				Some(format!("{:02}{padding}", magnitude % 100)),
			)
		}
	};
	let mut text = group_digits(whole, format);
	if let Some(fraction) = fraction {
		text.push(format.decimal_separator());
		text.push_str(&fraction);
	}
	text
}

/// A stored amount as copy shows it (CLS-12.3): the budget's currency places,
/// or none when the budget hides fractions, rounded half away from zero, its
/// number style, a true minus, and the symbol placed and spaced by the
/// budget's preferences, unset reading as Actual's default (before, no space).
pub fn currency_text(amount: Money, prefs: &FormatPrefs) -> String {
	let places = if prefs.hide_fraction {
		0
	} else {
		prefs.decimal_places()
	};
	currency_text_at(amount, prefs, places)
}

/// A stored amount as copy shows it with exactly `places` decimals, with the
/// budget's number style, a true minus and its symbol (CLS-12.3).
pub fn currency_text_at(amount: Money, prefs: &FormatPrefs, places: u8) -> String {
	let format = NumberFormat::from_preference(prefs.number_format.as_deref().unwrap_or(""));
	let digits = magnitude_text(amount.minor().unsigned_abs(), format, places);
	let shown_zero = digits.chars().all(|c| !c.is_ascii_digit() || c == '0');
	let sign = if amount.is_negative() && !shown_zero {
		"\u{2212}"
	} else {
		""
	};
	let symbol = prefs
		.currency_code
		.as_deref()
		.and_then(veritas_domain::currency)
		.map_or("", |currency| currency.symbol);
	if symbol.is_empty() {
		return format!("{sign}{digits}");
	}
	let space = if prefs.symbol_space.as_deref() == Some("true") {
		"\u{202F}"
	} else {
		""
	};
	if prefs.symbol_position.as_deref() == Some("after") {
		format!("{sign}{digits}{space}{symbol}")
	} else {
		format!("{sign}{symbol}{space}{digits}")
	}
}

fn group_digits(whole: u64, format: NumberFormat) -> String {
	let digits = whole.to_string();
	let separator = format.thousands_separator();
	let len = digits.len();
	let mut grouped = String::with_capacity(len + len / 2);
	for (index, digit) in digits.chars().enumerate() {
		let remaining = len - index;
		let boundary = match format {
			// Indian grouping: the last three digits, then pairs.
			NumberFormat::CommaDotIn => remaining >= 3 && (remaining - 3).is_multiple_of(2),
			_ => remaining.is_multiple_of(3),
		};
		if index > 0 && boundary {
			grouped.push(separator);
		}
		grouped.push(digit);
	}
	grouped
}

/// Actual's single-operator rule, applied on every keystroke: when the field's
/// whole text becomes one operator (the user typed it over the selected
/// value), the text becomes the original value followed by that operator.
pub fn single_operator_rule(original_text: &str, new_text: &str) -> String {
	let mut chars = new_text.chars();
	match (chars.next(), chars.next()) {
		(Some(op), None) if OPERATORS.contains(&op) => format!("{original_text}{op}"),
		_ => new_text.to_owned(),
	}
}

/// Commits the field's text as it stands, as Actual's `InputValue` does on
/// Return, Tab or blur. The single-operator rule has already shaped the text
/// keystroke by keystroke, so it isn't applied again here. Every amount
/// field reads this way, stored at 2 implied decimals in every currency
/// (CLS-12.17): directional marks are dropped, then the text must be a clean
/// number or a formula that evaluates (FIN-7). Unlike Actual 26.12 it never
/// falls back to the digits, so `1/0`, `(5`, `5+` and `12abc` keep the old
/// value (D37).
pub fn commit_amount(current: Money, text: &str, format: NumberFormat) -> AmountEdit {
	let text: String = text.chars().filter(|c| !is_bidi_control(*c)).collect();
	let kept = |rejection| AmountEdit {
		amount: current,
		rejection: Some(rejection),
	};
	if text.trim().is_empty() {
		return kept(Rejection::Empty);
	}
	match eval_expression(&text, format) {
		None => kept(Rejection::NotAnAmount),
		Some(value) => match amount_to_minor(value) {
			Ok(amount) => AmountEdit {
				amount,
				rejection: None,
			},
			Err(rejection) => kept(rejection),
		},
	}
}

/// The marks Actual strips before reading an amount
/// (`[\u200E\u200F\u202A-\u202E\u2066-\u2069]`).
fn is_bidi_control(c: char) -> bool {
	matches!(c, '\u{200E}' | '\u{200F}' | '\u{202A}'..='\u{202E}' | '\u{2066}'..='\u{2069}')
}

/// Why refused text can't be read, when there's more to say than "not an
/// amount": text that reads in another number format, such as `1,500.50`
/// in a dot-comma budget (FIN-7). `None` when the text reads, or reads in
/// no format.
pub fn other_format_hint(text: &str, format: NumberFormat) -> Option<String> {
	let text: String = text.chars().filter(|c| !is_bidi_control(*c)).collect();
	if eval_expression(&text, format).is_some() {
		return None;
	}
	let others = [
		NumberFormat::CommaDot,
		NumberFormat::DotComma,
		NumberFormat::SpaceComma,
		NumberFormat::ApostropheDot,
		NumberFormat::CommaDotIn,
	];
	others
		.into_iter()
		.filter(|other| other.decimal_separator() != format.decimal_separator())
		.any(|other| eval_expression(&text, other).is_some_and(f64::is_finite))
		.then(|| {
			format!(
				"This budget writes amounts like {}.",
				edit_text(Money::from_minor(123_456), format, false)
			)
		})
}

/// Actual's `amountToInteger` with two decimal places: `Math.round(v * 100)`.
pub fn amount_to_minor(value: f64) -> Result<Money, Rejection> {
	if !value.is_finite() {
		return Err(Rejection::NotFinite);
	}
	let minor = js_round(value * 100.0);
	if minor.abs() > MAX_SAFE_MINOR as f64 {
		return Err(Rejection::TooLarge);
	}
	// In range and integral, so the cast is exact; `-0.0` becomes 0.
	Ok(Money::from_minor(minor as i64))
}

/// JavaScript's `Math.round`: halves go toward +∞, so −2.5 rounds to −2.
/// Neither `f64::round` nor `(x + 0.5).floor()` matches it.
pub fn js_round(value: f64) -> f64 {
	let floor = value.floor();
	let rounded = if value - floor >= 0.5 {
		floor + 1.0
	} else {
		floor
	};
	// JavaScript keeps the sign of zero: Math.round(-0.4) is -0.
	if rounded == 0.0 {
		rounded.copysign(value)
	} else {
		rounded
	}
}

#[cfg(test)]
mod tests {
	use super::*;

	#[test]
	fn copy_shows_a_register_amount_in_the_budgets_currency() {
		let prefs =
			|code: Option<&str>, style: &str, hide: bool, after: bool, space: bool| FormatPrefs {
				number_format: Some(style.to_owned()),
				hide_fraction: hide,
				hide_fraction_pref: Some(hide.to_string()),
				currency_code: code.map(str::to_owned),
				symbol_position: Some(if after { "after" } else { "before" }.to_owned()),
				symbol_space: Some(space.to_string()),
			};
		let text = |minor, prefs: &FormatPrefs| currency_text(Money::from_minor(minor), prefs);
		let usd = prefs(Some("USD"), "comma-dot", false, false, false);
		assert_eq!(text(2_000, &usd), "$20.00", "DEBT-2.2's example");
		assert_eq!(text(-123_456, &usd), "\u{2212}$1,234.56");
		let yen = prefs(Some("JPY"), "comma-dot", true, false, false);
		assert_eq!(text(2_000, &yen), "¥20", "CLS-12.3: R / 100 at 0 places");
		assert_eq!(text(50_050, &yen), "¥501", "half away from zero");
		let eur = prefs(Some("EUR"), "dot-comma", false, true, true);
		assert_eq!(text(123_456, &eur), "1.234,56\u{202F}€");
		assert_eq!(
			text(2_000, &FormatPrefs::default()),
			"20.00",
			"no currency, no symbol"
		);
		assert_eq!(text(-40, &yen), "¥0", "no minus on a figure shown as zero");
	}

	#[test]
	fn money_text_matches_the_cases_every_front_end_reads() {
		let cases: Vec<serde_json::Value> =
			serde_json::from_str(include_str!("../../../contracts/cases/money-text.json")).unwrap();
		assert!(!cases.is_empty());
		for case in &cases {
			let text = |key: &str| case[key].as_str().unwrap();
			let flag = |key: &str| case[key].as_bool().unwrap();
			let amount = Money::from_minor(case["minorUnits"].as_i64().unwrap());
			let prefs = FormatPrefs {
				number_format: Some(text("numberStyle").to_owned()),
				hide_fraction: flag("hidesDecimals"),
				hide_fraction_pref: Some(flag("hidesDecimals").to_string()),
				currency_code: Some(text("currency").to_owned()),
				symbol_position: Some(
					if flag("symbolAfter") {
						"after"
					} else {
						"before"
					}
					.to_owned(),
				),
				symbol_space: Some(flag("symbolSpace").to_string()),
			};
			let places = if prefs.hide_fraction {
				0
			} else {
				prefs.decimal_places()
			};
			let format = NumberFormat::from_preference(text("numberStyle"));
			assert_eq!(
				amount_text(amount, format, places).replace('-', "\u{2212}"),
				text("amount"),
				"{case}"
			);
			assert_eq!(
				currency_text(amount, &prefs),
				text("currencyText"),
				"{case}"
			);
			assert_eq!(
				currency_text_at(amount, &prefs, 0),
				text("wholeCurrencyText"),
				"{case}"
			);
		}
	}

	#[test]
	fn copy_shows_the_extreme_amounts_exactly() {
		let text = |minor| currency_text(Money::from_minor(minor), &FormatPrefs::default());
		assert_eq!(text(i64::MIN), "\u{2212}92,233,720,368,547,758.08");
		assert_eq!(text(i64::MAX), "92,233,720,368,547,758.07");
		let edit = |minor| edit_text(Money::from_minor(minor), NumberFormat::CommaDot, false);
		assert_eq!(edit(i64::MIN), "-92,233,720,368,547,758.08");
	}

	#[test]
	fn budget_edit_text_is_actuals_for_edit_on_the_one_scale() {
		let text = |minor, hide, places| {
			budget_edit_text(
				Money::from_minor(minor),
				NumberFormat::CommaDot,
				hide,
				places,
			)
		};
		assert_eq!(
			text(150_000, false, 0),
			"1,500",
			"CLS-12.17: yen at 0 places"
		);
		assert_eq!(
			text(150_050, false, 0),
			"1,500.50",
			"a stored fraction shows"
		);
		assert_eq!(
			text(150_050, true, 0),
			"1,501",
			"hidden fractions show none"
		);
		assert_eq!(text(-150_000, false, 0), "-1,500");
		assert_eq!(text(150_000, false, 2), "1,500.00");
		assert_eq!(
			text(150_000, false, 3),
			"1,500.000",
			"a trailing 0 never stored"
		);
		assert_eq!(text(-20, true, 0), "0", "no minus on a zero");
	}

	#[test]
	fn amounts_show_at_any_places_rounding_half_away_from_zero() {
		let text =
			|minor, places| amount_text(Money::from_minor(minor), NumberFormat::CommaDot, places);
		assert_eq!(text(2_000_000, 0), "20,000", "CLS-12.19");
		assert_eq!(text(50_049, 0), "500");
		assert_eq!(text(50_050, 0), "501");
		assert_eq!(text(-50_050, 0), "-501");
		assert_eq!(text(-20, 0), "0");
		assert_eq!(text(123_456, 2), "1,234.56");
		assert_eq!(text(123_456, 1), "1,234.6");
	}

	#[test]
	fn the_register_hides_only_a_zero_fraction() {
		let text = |minor, hide| {
			register_edit_text(Money::from_minor(minor), NumberFormat::CommaDot, hide)
		};
		assert_eq!(text(10_000, true), "100");
		assert_eq!(text(-123_400, true), "-1,234");
		assert_eq!(text(0, true), "0");
		assert_eq!(
			text(10_040, true),
			"100.40",
			"cents stay, as Actual's register keeps them"
		);
		assert_eq!(text(-5, true), "-0.05");
		assert_eq!(text(10_000, false), "100.00");
	}

	#[test]
	fn fin_7_text_in_the_other_number_format_says_why() {
		assert_eq!(
			other_format_hint("1,500.50", NumberFormat::DotComma).as_deref(),
			Some("This budget writes amounts like 1.234,56.")
		);
		assert_eq!(
			other_format_hint("1.500,50", NumberFormat::CommaDot).as_deref(),
			Some("This budget writes amounts like 1,234.56.")
		);
		assert_eq!(
			other_format_hint("1.500,50", NumberFormat::DotComma),
			None,
			"it reads"
		);
		assert_eq!(other_format_hint("12abc", NumberFormat::DotComma), None);
		assert_eq!(other_format_hint("1/0", NumberFormat::DotComma), None);
	}

	#[test]
	fn the_single_operator_rule_fires_only_on_a_lone_operator() {
		assert_eq!(single_operator_rule("100.00", "+"), "100.00+");
		assert_eq!(single_operator_rule("100.00", "^"), "100.00^");
		assert_eq!(single_operator_rule("100.00", "+1"), "+1");
		assert_eq!(single_operator_rule("100.00", "5"), "5");
		assert_eq!(single_operator_rule("100.00", ""), "");
	}

	#[test]
	fn rounds_like_math_round() {
		assert_eq!(js_round(-2.5), -2.0);
		assert_eq!(js_round(2.5), 3.0);
		assert_eq!(js_round(0.499_999_999_999_999_94), 0.0);
		assert_eq!(js_round(4_503_599_627_370_497.0), 4_503_599_627_370_497.0);
	}

	#[test]
	fn indian_grouping_uses_pairs_above_the_thousands() {
		let text = |minor| edit_text(Money::from_minor(minor), NumberFormat::CommaDotIn, false);
		assert_eq!(text(12_345_678_900), "12,34,56,789.00");
		assert_eq!(text(99_900), "999.00");
		assert_eq!(text(100_000), "1,000.00");
	}
}
