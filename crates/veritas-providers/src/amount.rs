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

/// What the user says the decimal mark of a CSV file is (CSV-4.9).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum DecimalMark {
	/// Each cell is read on its own, as `parse_amount` reads a QIF amount,
	/// and a cell that can be read two ways is refused.
	#[default]
	Automatic,
	Point,
	Comma,
}

const CURRENCY_SYMBOLS: [char; 4] = ['$', '\u{20AC}', '\u{A3}', '\u{A5}'];
const MINUS_SIGN: char = '\u{2212}';

fn is_minus(c: char) -> bool {
	c == '-' || c == MINUS_SIGN
}

fn is_thousands_space(c: char) -> bool {
	matches!(c, ' ' | '\u{A0}' | '\u{202F}')
}

/// An amount from a CSV cell (CSV-4.9). It has its own entry point so that
/// none of the forms it accepts widens what QIF or OFX amounts read.
pub fn parse_csv_amount(text: &str, mark: DecimalMark) -> Result<i64, AmountError> {
	let (negative, magnitude) = parse_csv_parts(text, mark)?;
	Ok(if negative { -magnitude } else { magnitude })
}

/// Whether the text marks the amount negative (a minus sign, a trailing
/// minus or parentheses, even on zero) and its magnitude. A debit or credit
/// column refuses a negative mark (CSV-4.6).
pub fn parse_csv_parts(text: &str, mark: DecimalMark) -> Result<(bool, i64), AmountError> {
	let (negative, body) = csv_sign_and_body(text)?;
	let (whole, fraction) = csv_digits(&body, mark)?;
	Ok((negative, cents(&whole, &fraction)?))
}

fn csv_sign_and_body(text: &str) -> Result<(bool, String), AmountError> {
	let mut rest = text.trim();
	let mut negative = false;
	let mut signed = false;
	if let Some(inner) = rest
		.strip_prefix('(')
		.and_then(|inner| inner.strip_suffix(')'))
	{
		negative = true;
		signed = true;
		rest = inner.trim();
	}
	let mut symbol = false;
	for _ in 0..2 {
		if !signed && let Some(after) = rest.strip_prefix(['+', '-', MINUS_SIGN]) {
			negative = rest.starts_with(is_minus);
			signed = true;
			rest = after.trim_start();
		}
		if !symbol && let Some(after) = rest.strip_prefix(CURRENCY_SYMBOLS) {
			symbol = true;
			rest = after.trim_start();
		}
	}
	for _ in 0..2 {
		if !signed && rest.ends_with(is_minus) {
			negative = true;
			signed = true;
			rest = rest
				.get(..rest.len() - rest.chars().last().map_or(0, char::len_utf8))
				.unwrap_or_default()
				.trim_end();
		}
		if !symbol && let Some(before) = rest.strip_suffix(CURRENCY_SYMBOLS) {
			symbol = true;
			rest = before.trim_end();
		}
	}
	if rest.is_empty()
		|| !rest
			.chars()
			.all(|c| c.is_ascii_digit() || c == '.' || c == ',' || is_thousands_space(c))
	{
		return Err(AmountError::NotANumber);
	}
	Ok((negative, rest.to_owned()))
}

/// The whole digits and the fraction digits of `body`, thousands marks removed.
fn csv_digits(body: &str, mark: DecimalMark) -> Result<(String, String), AmountError> {
	let spaced = body.chars().any(is_thousands_space);
	let points = body.matches('.').count();
	let commas = body.matches(',').count();
	if spaced && (commas > 0 && points > 0) {
		return Err(AmountError::NotANumber);
	}
	let decimal = match mark {
		DecimalMark::Point => Some('.'),
		DecimalMark::Comma => Some(','),
		DecimalMark::Automatic => automatic_decimal(body, spaced, points, commas)?,
	};
	let thousands_char: Option<char> = match (mark, decimal) {
		_ if spaced => None,
		(DecimalMark::Automatic, Some('.')) | (DecimalMark::Point, _) => Some(','),
		(DecimalMark::Automatic, Some(_)) | (DecimalMark::Comma, _) => Some('.'),
		(DecimalMark::Automatic, None) => Some(if points > 0 { '.' } else { ',' }),
	};
	let (head, tail) = match decimal {
		Some(mark_char) => {
			if body.matches(mark_char).count() > 1 {
				return Err(AmountError::NotANumber);
			}
			match body.split_once(mark_char) {
				Some((head, tail)) => (head, Some(tail)),
				None => (body, None),
			}
		}
		None => (body, None),
	};
	if let Some(tail) = tail
		&& (tail.is_empty() || !tail.bytes().all(|b| b.is_ascii_digit()))
	{
		return Err(AmountError::NotANumber);
	}
	let is_mark = |c: char| match thousands_char {
		Some(mark_char) => c == mark_char,
		None => is_thousands_space(c),
	};
	let whole = grouped_digits(head, &is_mark)?;
	Ok((whole, tail.unwrap_or_default().to_owned()))
}

/// Which character is the decimal mark when the user hasn't said, or `None`
/// when the cell has none (a repeated mark, or only a thousands mark).
fn automatic_decimal(
	body: &str,
	spaced: bool,
	points: usize,
	commas: usize,
) -> Result<Option<char>, AmountError> {
	if spaced {
		return Ok(match (points, commas) {
			(0, 0) => None,
			(_, 0) => Some('.'),
			_ => Some(','),
		});
	}
	match (points, commas) {
		(0, 0) => Ok(None),
		(_, 0) | (0, _) => {
			let mark = if points > 0 { '.' } else { ',' };
			let count = points.max(commas);
			if count > 1 {
				return Ok(None);
			}
			let (head, tail) = body.split_once(mark).unwrap_or((body, ""));
			if tail.is_empty() {
				return Err(AmountError::NotANumber);
			}
			if could_be_thousands(head, tail) {
				return Err(AmountError::Ambiguous);
			}
			Ok(Some(mark))
		}
		_ => {
			let last_point = body.rfind('.').unwrap_or(0);
			let last_comma = body.rfind(',').unwrap_or(0);
			Ok(Some(if last_point > last_comma { '.' } else { ',' }))
		}
	}
}

/// Digits with a thousands mark between groups: the first group has 1 to 3
/// digits and every other one exactly 3. No mark is a plain run of digits.
fn grouped_digits(text: &str, is_mark: &dyn Fn(char) -> bool) -> Result<String, AmountError> {
	if !text.chars().any(is_mark) {
		return if text.bytes().all(|b| b.is_ascii_digit()) {
			Ok(text.to_owned())
		} else {
			Err(AmountError::NotANumber)
		};
	}
	let mut groups = text.split(is_mark);
	let first_ok = groups
		.next()
		.is_some_and(|g| (1..=3).contains(&g.len()) && g.bytes().all(|b| b.is_ascii_digit()));
	let rest: Vec<&str> = groups.collect();
	if first_ok
		&& rest
			.iter()
			.all(|g| g.len() == 3 && g.bytes().all(|b| b.is_ascii_digit()))
	{
		Ok(text.chars().filter(|c| !is_mark(*c)).collect())
	} else {
		Err(AmountError::NotANumber)
	}
}

/// Cents from whole and fraction digits. Digits past the second place must be zeros.
pub(crate) fn cents(whole: &str, fraction: &str) -> Result<i64, AmountError> {
	if whole.is_empty() && fraction.is_empty() {
		return Err(AmountError::NotANumber);
	}
	let (first_two, extra) = match fraction.get(..2) {
		Some(first_two) => (first_two.to_owned(), fraction.get(2..).unwrap_or_default()),
		None => (format!("{fraction:0<2}"), ""),
	};
	if extra.bytes().any(|b| b != b'0') {
		return Err(AmountError::FractionOfACent);
	}
	let mut value: i64 = 0;
	for digit in whole.bytes().chain(first_two.bytes()) {
		value = value
			.checked_mul(10)
			.and_then(|v| v.checked_add(i64::from(digit - b'0')))
			.ok_or(AmountError::TooLarge)?;
		if value > MAX_MINOR {
			return Err(AmountError::TooLarge);
		}
	}
	Ok(value)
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

	fn csv(text: &str, mark: DecimalMark) -> Result<i64, AmountError> {
		parse_csv_amount(text, mark)
	}

	#[test]
	fn csv_e2_single_column_forms() {
		for (text, cents) in [
			("-45.99", -4599),
			("1,250.00", 125000),
			("(12.50)", -1250),
			("7", 700),
			("-0.00", 0),
			("\u{2212}5.00", -500),
			("5.00-", -500),
			("$7.00", 700),
			("-$7.00", -700),
			("\u{20AC}12,50", 1250),
			("12,50 \u{20AC}", 1250),
			("\u{A3}1,000.00", 100000),
			("\u{A5}-1500", -150000),
			("1 234,56", 123456),
			("1\u{A0}234.56", 123456),
			("1\u{202F}234,56", 123456),
			("  +3.5  ", 350),
		] {
			assert_eq!(csv(text, DecimalMark::Automatic), Ok(cents), "{text:?}");
		}
	}

	#[test]
	fn csv_e3_automatic() {
		for (text, cents) in [
			("1,234.56", 123456),
			("1.234,56", 123456),
			("12,5", 1250),
			("1,234,567", 123456700),
			("1.234.567", 123456700),
			("1234.500", 123450),
			("12.3400", 1234),
			("12,3400", 1234),
			(".5", 50),
			(",5", 50),
		] {
			assert_eq!(csv(text, DecimalMark::Automatic), Ok(cents), "{text:?}");
		}
		for text in ["1,234", "1.234", "12.340", "12.345", "0,500"] {
			assert_eq!(
				csv(text, DecimalMark::Automatic),
				Err(AmountError::Ambiguous),
				"{text:?}"
			);
		}
		assert_eq!(
			csv("1234.567", DecimalMark::Automatic),
			Err(AmountError::FractionOfACent)
		);
		for text in [
			"12.", "12,", "", "-", "abc", "1,2,3", "1e5", "--5", "(5.00)-", "$$5", "1 2345",
		] {
			assert_eq!(
				csv(text, DecimalMark::Automatic),
				Err(AmountError::NotANumber),
				"{text:?}"
			);
		}
	}

	#[test]
	fn csv_e3_the_user_names_the_decimal_mark() {
		for (text, cents) in [
			("1,234", 123400),
			("12.340", 1234),
			("1,234.56", 123456),
			("1 234.56", 123456),
		] {
			assert_eq!(csv(text, DecimalMark::Point), Ok(cents), "{text:?}");
		}
		assert_eq!(
			csv("12.345", DecimalMark::Point),
			Err(AmountError::FractionOfACent)
		);
		for text in ["12,5", "1.234,56", "1,234,56", "1234,567"] {
			assert_eq!(
				csv(text, DecimalMark::Point),
				Err(AmountError::NotANumber),
				"{text:?}"
			);
		}
		for (text, cents) in [
			("1.234", 123400),
			("1,230", 123),
			("12,5", 1250),
			("1.234,00", 123400),
			("1 234,5", 123450),
		] {
			assert_eq!(csv(text, DecimalMark::Comma), Ok(cents), "{text:?}");
		}
		assert_eq!(
			csv("1,234", DecimalMark::Comma),
			Err(AmountError::FractionOfACent)
		);
		assert_eq!(csv("1.234.567", DecimalMark::Comma), Ok(123456700));
		assert_eq!(
			csv("12.5", DecimalMark::Comma),
			Err(AmountError::NotANumber)
		);
		assert_eq!(csv("-1500", DecimalMark::Automatic), Ok(-150000));
	}

	#[test]
	fn csv_amounts_follow_the_qif_reading_where_the_spec_says_they_do() {
		for text in [
			"12.34",
			"-12.34",
			"+0.05",
			"100",
			"-0.5",
			".99",
			"45.00-",
			"$1,234.56",
			"-$7.00",
			"1,234.56",
			"1.234,56",
			"12,5",
			"12,50",
			"1,234,567",
			"1,234",
			"0,500",
			"12.340",
			"1,2,3",
			"0.0011",
			"12.3456",
			"1.2.3,4",
		] {
			assert_eq!(
				csv(text, DecimalMark::Automatic),
				parse_amount(text),
				"{text:?}"
			);
		}
		assert_eq!(
			csv("22517998136852.47", DecimalMark::Automatic),
			Ok(MAX_MINOR)
		);
		assert_eq!(
			csv("22517998136852.48", DecimalMark::Automatic),
			Err(AmountError::TooLarge)
		);
	}

	#[test]
	fn the_csv_forms_never_widen_the_qif_and_ofx_entry_points() {
		for text in [
			"(12.50)",
			"\u{20AC}5.00",
			"5.00 \u{20AC}",
			"\u{A3}5.00",
			"\u{A5}500",
			"\u{2212}5.00",
			"1 234,56",
			"1\u{A0}234.56",
			"1\u{202F}234.56",
		] {
			assert!(parse_amount(text).is_err(), "QIF read {text:?}");
			assert!(parse_amount_strict(text).is_err(), "OFX read {text:?}");
		}
		for text in ["12,3400", "12,"] {
			assert!(parse_amount(text).is_err(), "QIF read {text:?}");
		}
		assert_eq!(parse_amount("12."), Ok(1200));
		assert!(csv("12.", DecimalMark::Automatic).is_err());
	}
}
