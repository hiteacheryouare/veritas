//! Amounts as `i64` cents, parsed by hand and never through a float (D86).

/// Actual's largest amount, 2^51 - 1 minor units (loot-core `MAX_SAFE_NUMBER`).
pub const MAX_MINOR: i64 = (1 << 51) - 1;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AmountError {
	NotANumber,
	FractionOfACent,
	TooLarge,
	/// One separator, once, with exactly 3 digits after it: `1,234` is a
	/// thousand or a decimal (IMP-2.3).
	Ambiguous,
}

/// An amount from a bank file: an optional sign, digits, and a decimal
/// separator that may be `.` or `,` with the other kind as thousands
/// separators (`-1,234.56`, `1.234,56`, `12,5`). More than 2 decimals is
/// accepted only when the extra digits are zeros. One separator that appears
/// once with exactly 3 digits after it (`1,234`) can be read two ways and is
/// refused as `Ambiguous`.
pub fn parse_amount(text: &str) -> Result<i64, AmountError> {
	parse(text, false)
}

/// An OFX amount (IMP-2.3): a sign, digits and at most one decimal mark, `.`
/// or `,`. No thousands separators, currency symbols or trailing signs.
pub fn parse_amount_strict(text: &str) -> Result<i64, AmountError> {
	parse(text, true)
}

fn parse(text: &str, strict: bool) -> Result<i64, AmountError> {
	if strict {
		let digits = text.trim().trim_start_matches(['+', '-']);
		let marks = digits.bytes().filter(|b| matches!(b, b'.' | b',')).count();
		let signs = text.trim().len() - digits.len();
		if signs > 1
			|| marks > 1
			|| digits.is_empty()
			|| digits
				.bytes()
				.any(|b| !(b.is_ascii_digit() || b == b'.' || b == b','))
		{
			return Err(AmountError::NotANumber);
		}
		if text.trim().ends_with('-') {
			return Err(AmountError::NotANumber);
		}
		return parse_lenient(&text.trim().replace(',', "."), false);
	}
	parse_lenient(text, true)
}

fn parse_lenient(text: &str, refuse_ambiguous: bool) -> Result<i64, AmountError> {
	let trimmed = text.trim();
	let (negative, rest) = match trimmed.strip_prefix('-') {
		Some(rest) => (true, rest),
		None => (false, trimmed.strip_prefix('+').unwrap_or(trimmed)),
	};
	let rest = rest.trim_start();
	let rest = rest.strip_prefix('$').unwrap_or(rest).trim_start();
	let rest = rest
		.strip_suffix('-')
		.map_or(rest, |without| without.trim_end());
	let negative = negative || trimmed.ends_with('-');
	if rest.is_empty()
		|| !rest
			.bytes()
			.all(|b| b.is_ascii_digit() || b == b'.' || b == b',')
	{
		return Err(AmountError::NotANumber);
	}
	let last_dot = rest.rfind('.');
	let last_comma = rest.rfind(',');
	let (whole, fraction) = match (last_dot, last_comma) {
		(Some(dot), Some(comma)) => {
			let (decimal, thousands) = if dot > comma { ('.', ',') } else { (',', '.') };
			let index = dot.max(comma);
			let (head, tail) = rest.split_at(index);
			if head.contains(decimal) || !grouped(head, thousands) {
				return Err(AmountError::NotANumber);
			}
			(
				strip(head, thousands),
				tail.get(1..).unwrap_or_default().to_owned(),
			)
		}
		(Some(dot), None) => {
			let (head, tail) = rest.split_at(dot);
			if refuse_ambiguous && could_be_thousands(head, tail.get(1..).unwrap_or_default()) {
				return Err(AmountError::Ambiguous);
			}
			if head.contains('.') {
				if !grouped(rest, '.') {
					return Err(AmountError::NotANumber);
				}
				(strip(rest, '.'), String::new())
			} else {
				(
					head.to_owned(),
					tail.get(1..).unwrap_or_default().to_owned(),
				)
			}
		}
		(None, Some(comma)) => {
			let (head, tail) = rest.split_at(comma);
			let after = tail.get(1..).unwrap_or_default();
			let once = !head.contains(',');
			if refuse_ambiguous && once && could_be_thousands(head, after) {
				return Err(AmountError::Ambiguous);
			}
			if once && (1..=2).contains(&after.len()) {
				(head.to_owned(), after.to_owned())
			} else if grouped(rest, ',') {
				(strip(rest, ','), String::new())
			} else {
				return Err(AmountError::NotANumber);
			}
		}
		(None, None) => (rest.to_owned(), String::new()),
	};
	if !fraction.bytes().all(|b| b.is_ascii_digit()) || !whole.bytes().all(|b| b.is_ascii_digit()) {
		return Err(AmountError::NotANumber);
	}
	if whole.is_empty() && fraction.is_empty() {
		return Err(AmountError::NotANumber);
	}
	let (cents_digits, extra) = match fraction.get(..2) {
		Some(first_two) => (first_two.to_owned(), fraction.get(2..).unwrap_or_default()),
		None => (format!("{fraction:0<2}"), ""),
	};
	if extra.bytes().any(|b| b != b'0') {
		return Err(AmountError::FractionOfACent);
	}
	let mut value: i64 = 0;
	for digit in whole.bytes().chain(cents_digits.bytes()) {
		value = value
			.checked_mul(10)
			.and_then(|v| v.checked_add(i64::from(digit - b'0')))
			.ok_or(AmountError::TooLarge)?;
		if value > MAX_MINOR {
			return Err(AmountError::TooLarge);
		}
	}
	Ok(if negative { -value } else { value })
}

/// A separator that appears once, after 1 to 3 digits and before exactly 3.
fn could_be_thousands(head: &str, after: &str) -> bool {
	(1..=3).contains(&head.len())
		&& head.bytes().all(|b| b.is_ascii_digit())
		&& after.len() == 3
		&& after.bytes().all(|b| b.is_ascii_digit())
}

/// `1,234,567` is grouped; `1,23,4` and `,123` aren't. The first group has 1
/// to 3 digits and every other one has exactly 3.
fn grouped(text: &str, separator: char) -> bool {
	let mut groups = text.split(separator);
	let first_ok = groups
		.next()
		.is_some_and(|g| (1..=3).contains(&g.len()) && g.bytes().all(|b| b.is_ascii_digit()));
	first_ok && groups.all(|g| g.len() == 3 && g.bytes().all(|b| b.is_ascii_digit()))
}

fn strip(text: &str, separator: char) -> String {
	text.chars().filter(|c| *c != separator).collect()
}

/// Exactly `-?digits.dd`: the form Veritas writes, read back strictly.
pub fn parse_exact(text: &str) -> Option<i64> {
	let (negative, digits) = match text.strip_prefix('-') {
		Some(rest) => (true, rest),
		None => (false, text),
	};
	let (whole, cents) = digits.split_once('.')?;
	let ok = !whole.is_empty()
		&& cents.len() == 2
		&& whole.bytes().all(|b| b.is_ascii_digit())
		&& cents.bytes().all(|b| b.is_ascii_digit());
	if !ok {
		return None;
	}
	let mut value: i128 = 0;
	for digit in whole.bytes().chain(cents.bytes()) {
		value = value * 10 + i128::from(digit - b'0');
		if value > i128::from(i64::MAX) + 1 {
			return None;
		}
	}
	let signed = if negative { -value } else { value };
	i64::try_from(signed).ok()
}

#[cfg(test)]
mod tests {
	use super::*;

	#[test]
	fn plain_and_signed_amounts() {
		for (text, cents) in [
			("12.34", 1234),
			("-12.34", -1234),
			("+0.05", 5),
			("100", 10000),
			("-0.5", -50),
			(".99", 99),
			("12.", 1200),
			("  -45.00 ", -4500),
			("45.00-", -4500),
			("$1,234.56", 123456),
			("-$7.00", -700),
		] {
			assert_eq!(parse_amount(text), Ok(cents), "{text:?}");
		}
	}

	#[test]
	fn thousands_and_decimal_separators_in_either_style() {
		for (text, cents) in [
			("1,234.56", 123456),
			("1.234,56", 123456),
			("12,5", 1250),
			("12,50", 1250),
			("1,234,567", 123456700),
			("1.234.567", 123456700),
			("1,234,567.89", 123456789),
		] {
			assert_eq!(parse_amount(text), Ok(cents), "{text:?}");
		}
	}

	#[test]
	fn refuses_what_isnt_an_amount_or_isnt_exact() {
		for text in [
			"",
			"-",
			"abc",
			"1.2.3,4",
			"1,2,3",
			"12,345.6,7",
			"1e5",
			"0x10",
			"--5",
			"1,,000",
			",5.",
			"1_000",
			"-1 234",
		] {
			assert!(parse_amount(text).is_err(), "{text:?}");
		}
		for text in ["1,234", "1.234", "0,500", "0.500", "12.340", "-999,999"] {
			assert_eq!(parse_amount(text), Err(AmountError::Ambiguous), "{text:?}");
		}
		assert_eq!(parse_amount("0.0011"), Err(AmountError::FractionOfACent));
		assert_eq!(parse_amount("12.3456"), Err(AmountError::FractionOfACent));
		assert_eq!(
			parse_amount("99999999999999999999"),
			Err(AmountError::TooLarge)
		);
		assert_eq!(
			parse_amount("22517998136852.48"),
			Err(AmountError::TooLarge)
		);
		assert_eq!(parse_amount("22517998136852.47"), Ok(MAX_MINOR));
	}

	#[test]
	fn exact_form_round_trips_money_display() {
		for minor in [0, 5, -5, 1234, -1234, i64::MAX, i64::MIN] {
			let text = veritas_domain::Money::from_minor(minor).to_string();
			assert_eq!(parse_exact(&text), Some(minor), "{text}");
		}
		for text in [
			"1",
			"1.5",
			"1.234",
			"-.50",
			"",
			"-",
			"1,50",
			"+1.00",
			"9223372036854775808.00",
		] {
			assert_eq!(parse_exact(text), None, "{text:?}");
		}
	}
}
