//! A port of Actual's `evalArithmetic` and `currencyToAmount`
//! (`packages/loot-core/src/shared/arithmetic.ts` and `util.ts`, v26.12.0),
//! including their JavaScript quirks: trailing junk is ignored, a leading `+`
//! fails, `^` is right-associative and unary minus binds to the literal.

use veritas_domain::is_js_whitespace;

/// Actual's `numberFormat` preference. It decides which separator is the
/// thousands separator when an amount is parsed or shown for editing.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash)]
pub enum NumberFormat {
	#[default]
	CommaDot,
	DotComma,
	SpaceComma,
	ApostropheDot,
	CommaDotIn,
}

impl NumberFormat {
	/// Unknown values fall back to comma-dot, as Actual's `parseNumberFormat` does.
	pub fn from_preference(value: &str) -> Self {
		match value {
			"dot-comma" => NumberFormat::DotComma,
			"space-comma" => NumberFormat::SpaceComma,
			"apostrophe-dot" => NumberFormat::ApostropheDot,
			"comma-dot-in" => NumberFormat::CommaDotIn,
			_ => NumberFormat::CommaDot,
		}
	}

	pub fn thousands_separator(self) -> char {
		match self {
			NumberFormat::CommaDot | NumberFormat::CommaDotIn => ',',
			NumberFormat::DotComma => '.',
			NumberFormat::SpaceComma => '\u{202F}',
			NumberFormat::ApostropheDot => '\u{2019}',
		}
	}

	pub fn decimal_separator(self) -> char {
		match self {
			NumberFormat::CommaDot | NumberFormat::CommaDotIn | NumberFormat::ApostropheDot => '.',
			NumberFormat::DotComma | NumberFormat::SpaceComma => ',',
		}
	}
}

/// Evaluates an amount expression in major units, as Actual 26.12 does.
/// `None` is Actual's default value: empty input, a syntax error, or a result
/// that isn't finite (`arithmetic.ts:168`).
pub fn eval_arithmetic(expression: &str, format: NumberFormat) -> Option<f64> {
	parse(expression, format, false).filter(|value| value.is_finite())
}

/// What an amount field reads (FIN-7, Ryan, 2026-12-01): a clean number or
/// a formula of clean numbers that evaluates in full. A number is clean when
/// it is digits grouped by the budget's thousands separator, with at most
/// one decimal separator and a currency symbol only at either end, so
/// `1,500.50` and `¥3000` read and `1.5.5` doesn't. Text left over after the
/// formula, such as `5)`, is refused, and infinity is kept so the field can
/// say a division by zero is why it kept the old value. `None` is empty
/// input, a syntax error or a `NaN` result.
pub fn eval_expression(expression: &str, format: NumberFormat) -> Option<f64> {
	parse(expression, format, true)
}

fn parse(expression: &str, format: NumberFormat, whole: bool) -> Option<f64> {
	if expression.is_empty() {
		return None;
	}
	let mut parser = Parser {
		chars: expression
			.chars()
			.filter(|c| !is_js_whitespace(*c))
			.collect(),
		index: 0,
		depth: 0,
		format,
		strict: whole,
	};
	let result = parser.additive().ok()?;
	if whole && parser.index < parser.chars.len() {
		return None;
	}
	if result.is_nan() { None } else { Some(result) }
}

/// FIN-7's clean number: an optional currency symbol at either end, then
/// either digits grouped by the format's thousands separator (threes, or
/// twos before the last three in Indian grouping) with at most one decimal
/// separator and its digits, or Actual's own reading of a lone `,` or `.`
/// followed by one or two digits as the decimal point (`€12,50` in a
/// comma-dot budget, as `currencyToAmount` reads it).
fn clean_number(token: &str, format: NumberFormat) -> bool {
	let number = token
		.trim_start_matches(is_currency_symbol)
		.trim_end_matches(is_currency_symbol);
	grouped_number(number, format) || lone_decimal(number)
}

fn grouped_number(number: &str, format: NumberFormat) -> bool {
	let decimal = format.decimal_separator();
	let (whole, fraction) = number.split_once(decimal).unwrap_or((number, ""));
	if !fraction.bytes().all(|b| b.is_ascii_digit()) || (whole.is_empty() && fraction.is_empty()) {
		return false;
	}
	let thousands = |c: char| {
		c == format.thousands_separator() || (format == NumberFormat::ApostropheDot && c == '\'')
	};
	let groups: Vec<&str> = whole.split(thousands).collect();
	let Some((last, leading)) = groups.split_last() else {
		return false;
	};
	if !groups
		.iter()
		.all(|group| group.bytes().all(|b| b.is_ascii_digit()))
	{
		return false;
	}
	if leading.is_empty() {
		return true;
	}
	let middle = if format == NumberFormat::CommaDotIn {
		2
	} else {
		3
	};
	last.len() == 3
		&& (1..=middle).contains(&leading[0].len())
		&& leading[1..].iter().all(|group| group.len() == middle)
}

fn lone_decimal(number: &str) -> bool {
	let Some((whole, fraction)) = number.split_once([',', '.']) else {
		return false;
	};
	!whole.is_empty()
		&& whole.bytes().all(|b| b.is_ascii_digit())
		&& (1..=2).contains(&fraction.len())
		&& fraction.bytes().all(|b| b.is_ascii_digit())
}

/// Parses one amount, choosing between thousands and decimal separator by the
/// last `,` or `.`, as Actual's `currencyToAmount` does.
pub fn currency_to_amount(text: &str, format: NumberFormat) -> Option<f64> {
	let text = text.replace('\u{2212}', "-");
	let keep_digits_and_minus = |s: &str| -> String {
		s.chars()
			.filter(|c| c.is_ascii_digit() || *c == '-')
			.collect()
	};
	let (integer, fraction) = match text.rfind([',', '.']) {
		Some(index) => {
			let separator = text[index..].chars().next();
			let after = &text[index + 1..];
			// JavaScript measures the three-digit rule in UTF-16 code units.
			if separator == Some(format.thousands_separator()) && after.encode_utf16().count() >= 3
			{
				(keep_digits_and_minus(&text), None)
			} else {
				(keep_digits_and_minus(&text[..index]), Some(after))
			}
		}
		None => (keep_digits_and_minus(&text), None),
	};
	let joined = format!("{integer}.{}", fraction.unwrap_or("null"));
	js_parse_float(&joined)
}

/// JavaScript's `parseFloat`: the longest numeric prefix after leading
/// whitespace, or `None` where JavaScript gives `NaN`.
fn js_parse_float(text: &str) -> Option<f64> {
	let text = text.trim_start_matches(is_js_whitespace);
	let (negative, rest) = match text.as_bytes().first() {
		Some(b'-') => (true, &text[1..]),
		Some(b'+') => (false, &text[1..]),
		_ => (false, text),
	};
	let sign = if negative { -1.0 } else { 1.0 };
	if rest.starts_with("Infinity") {
		return Some(sign * f64::INFINITY);
	}
	let bytes = rest.as_bytes();
	let digits_from = |start: usize| {
		bytes[start..]
			.iter()
			.take_while(|b| b.is_ascii_digit())
			.count()
	};
	let whole = digits_from(0);
	let mut end = whole;
	let mut fraction = 0;
	if bytes.get(end) == Some(&b'.') {
		fraction = digits_from(end + 1);
		end += 1 + fraction;
	}
	if whole == 0 && fraction == 0 {
		return None;
	}
	let mut exponent = "";
	if matches!(bytes.get(end), Some(b'e' | b'E')) {
		let sign_len = usize::from(matches!(bytes.get(end + 1), Some(b'+' | b'-')));
		let exponent_digits = digits_from(end + 1 + sign_len);
		if exponent_digits > 0 {
			exponent = &rest[end..end + 1 + sign_len + exponent_digits];
		}
	}
	let fraction_digits = &rest[(whole + 1).min(end)..end];
	let whole_digits = &rest[..whole];
	let or_zero = |digits: &str| {
		if digits.is_empty() {
			"0".to_owned()
		} else {
			digits.to_owned()
		}
	};
	format!(
		"{}.{}{exponent}",
		or_zero(whole_digits),
		or_zero(fraction_digits)
	)
	.parse::<f64>()
	.ok()
	.map(|value| sign * value)
}

/// Actual's number-token class, `[0-9,.'’   ]|\p{Sc}`. The
/// parser tests one UTF-16 code unit at a time, so currency signs outside the
/// Basic Multilingual Plane never match.
fn is_number_char(c: char) -> bool {
	c.is_ascii_digit()
		|| matches!(
			c,
			',' | '.' | '\'' | '\u{2019}' | '\u{A0}' | '\u{202F}' | ' '
		) || is_currency_symbol(c)
}

/// Unicode 17 General Category Sc, the set Node 26 (ICU 78) uses.
pub fn is_currency_symbol(c: char) -> bool {
	matches!(
		c,
		'$' | '\u{A2}'..='\u{A5}'
			| '\u{58F}'
			| '\u{60B}'
			| '\u{7FE}'..='\u{7FF}'
			| '\u{9F2}'..='\u{9F3}'
			| '\u{9FB}'
			| '\u{AF1}'
			| '\u{BF9}'
			| '\u{E3F}'
			| '\u{17DB}'
			| '\u{20A0}'..='\u{20C1}'
			| '\u{A838}'
			| '\u{FDFC}'
			| '\u{FE69}'
			| '\u{FF04}'
			| '\u{FFE0}'..='\u{FFE1}'
			| '\u{FFE5}'..='\u{FFE6}'
	)
}

/// JavaScript's `Math.pow` returns NaN where C's `pow` returns 1.
fn js_pow(base: f64, exponent: f64) -> f64 {
	if exponent.is_nan() || (exponent.is_infinite() && base.abs() == 1.0) {
		f64::NAN
	} else {
		base.powf(exponent)
	}
}

struct SyntaxError;

// JavaScript would hit its own stack limit on absurd nesting and return the
// default value too. This keeps hostile input from overflowing our stack.
const MAX_DEPTH: usize = 256;

struct Parser {
	chars: Vec<char>,
	index: usize,
	depth: usize,
	format: NumberFormat,
	/// Every number token must be clean (FIN-7).
	strict: bool,
}

impl Parser {
	fn peek(&self) -> Option<char> {
		self.chars.get(self.index).copied()
	}

	fn eat(&mut self, expected: char) -> bool {
		let matched = self.peek() == Some(expected);
		if matched {
			self.index += 1;
		}
		matched
	}

	fn descend(&mut self) -> Result<(), SyntaxError> {
		self.depth += 1;
		if self.depth > MAX_DEPTH {
			Err(SyntaxError)
		} else {
			Ok(())
		}
	}

	fn additive(&mut self) -> Result<f64, SyntaxError> {
		let mut value = self.multiplicative()?;
		loop {
			if self.eat('+') {
				value += self.multiplicative()?;
			} else if self.eat('-') {
				value -= self.multiplicative()?;
			} else {
				return Ok(value);
			}
		}
	}

	fn multiplicative(&mut self) -> Result<f64, SyntaxError> {
		let mut value = self.exponent()?;
		loop {
			if self.eat('*') {
				value *= self.exponent()?;
			} else if self.eat('/') {
				value /= self.exponent()?;
			} else {
				return Ok(value);
			}
		}
	}

	fn exponent(&mut self) -> Result<f64, SyntaxError> {
		let base = self.parens()?;
		if !self.eat('^') {
			return Ok(base);
		}
		self.descend()?;
		let exponent = self.exponent()?;
		self.depth -= 1;
		Ok(js_pow(base, exponent))
	}

	fn parens(&mut self) -> Result<f64, SyntaxError> {
		if !self.eat('(') {
			return self.primary();
		}
		self.descend()?;
		let value = self.additive()?;
		self.depth -= 1;
		if self.eat(')') {
			Ok(value)
		} else {
			Err(SyntaxError)
		}
	}

	fn primary(&mut self) -> Result<f64, SyntaxError> {
		let negative = self.eat('-');
		let start = self.index;
		while self.peek().is_some_and(is_number_char) {
			self.index += 1;
		}
		if self.index == start {
			return Err(SyntaxError);
		}
		let token: String = self.chars[start..self.index].iter().collect();
		if self.strict && !clean_number(&token, self.format) {
			return Err(SyntaxError);
		}
		let value = currency_to_amount(&token, self.format).ok_or(SyntaxError)?;
		Ok(if negative { -value } else { value })
	}
}

#[cfg(test)]
mod tests {
	use super::*;

	fn eval(expression: &str) -> Option<f64> {
		eval_arithmetic(expression, NumberFormat::CommaDot)
	}

	#[test]
	fn js_parse_float_takes_the_longest_numeric_prefix() {
		assert_eq!(js_parse_float("12.5abc"), Some(12.5));
		assert_eq!(js_parse_float("-.5"), Some(-0.5));
		assert_eq!(js_parse_float("5."), Some(5.0));
		assert_eq!(js_parse_float("1.5e3x"), Some(1500.0));
		assert_eq!(js_parse_float("1.5e"), Some(1.5));
		assert_eq!(js_parse_float("1234.null"), Some(1234.0));
		assert_eq!(js_parse_float(".null"), None);
		assert_eq!(js_parse_float("-"), None);
		assert_eq!(js_parse_float("-Infinity"), Some(f64::NEG_INFINITY));
	}

	#[test]
	fn par_8_every_result_that_is_not_finite_is_the_default() {
		let eval = |text: &str| eval_arithmetic(text, NumberFormat::CommaDot);
		for text in ["1/0", "-1/0", "0/0", "10^400", "10^400/10^400", "(5", "5+"] {
			assert_eq!(eval(text), None, "{text:?}");
		}
		assert_eq!(eval("2*3"), Some(6.0));
		assert_eq!(eval("10^300*10"), Some(1e301), "large but finite");
	}

	#[test]
	fn fin_7_an_amount_field_reads_only_clean_numbers_and_whole_formulas() {
		let read = |text: &str, format| eval_expression(text, format);
		let comma_dot = NumberFormat::CommaDot;
		for (text, value) in [
			("1,500.50", 1500.5),
			("¥ 3000", 3000.0),
			("3000 €", 3000.0),
			("-¥3000", -3000.0),
			("1,234,567", 1_234_567.0),
			(".5", 0.5),
			("3000.", 3000.0),
			("2*3", 6.0),
			("(1,000+500)/2", 750.0),
			("\u{20AC}12,50", 12.5),
			("1,5", 1.5),
		] {
			assert_eq!(read(text, comma_dot), Some(value), "{text:?}");
		}
		assert_eq!(read("1.500,50", NumberFormat::DotComma), Some(1500.5));
		assert_eq!(
			read("1\u{202F}500,50", NumberFormat::SpaceComma),
			Some(1500.5)
		);
		assert_eq!(read("1'500.50", NumberFormat::ApostropheDot), Some(1500.5));
		assert_eq!(
			read("1\u{2019}500.50", NumberFormat::ApostropheDot),
			Some(1500.5),
			"macOS smart punctuation's apostrophe"
		);
		assert_eq!(
			read("1,00,000.33", NumberFormat::CommaDotIn),
			Some(100_000.33)
		);
		assert_eq!(
			read("1/0", comma_dot),
			Some(f64::INFINITY),
			"kept so the field can say why"
		);
		for text in [
			"1.5.5",
			"12abc",
			"5+",
			"(5",
			"5)",
			"1,50,000",
			"12,3456",
			"1.500,50",
			"12.34 USD",
			"5%",
			"1e5",
			"1,2,3",
			"1,5.5",
			"1,,000",
			",500",
			"3¥000",
			"$",
			".",
			"5++5",
		] {
			assert_eq!(read(text, comma_dot), None, "{text:?}");
		}
		assert_eq!(read("1,500.50", NumberFormat::DotComma), None);
		assert_eq!(
			eval_arithmetic("1.5.5", comma_dot),
			Some(15.5),
			"Actual's own evaluator stays as it is"
		);
	}

	#[test]
	fn pow_follows_javascript_not_c_for_one_to_the_infinity() {
		assert!(js_pow(1.0, f64::INFINITY).is_nan());
		assert!(js_pow(-1.0, f64::NEG_INFINITY).is_nan());
		assert!(js_pow(1.0, f64::NAN).is_nan());
		assert_eq!(js_pow(f64::NAN, 0.0), 1.0);
		assert_eq!(eval("1^(1/0)"), None);
	}

	#[test]
	fn hostile_nesting_returns_the_default_instead_of_overflowing_the_stack() {
		let deep = format!("{}1{}", "(".repeat(100_000), ")".repeat(100_000));
		assert_eq!(eval(&deep), None);
		let tower = vec!["1"; 100_000].join("^");
		assert_eq!(eval(&tower), None);
		assert_eq!(
			eval(&format!("{}1{}", "(".repeat(200), ")".repeat(200))),
			Some(1.0)
		);
	}

	#[test]
	fn unknown_preferences_fall_back_to_comma_dot() {
		assert_eq!(
			NumberFormat::from_preference("space-comma"),
			NumberFormat::SpaceComma
		);
		assert_eq!(
			NumberFormat::from_preference("bogus"),
			NumberFormat::CommaDot
		);
	}
}
