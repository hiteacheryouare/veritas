//! An amount cell of a YNAB file: a currency symbol, a sign and a number
//! under the budget's number format (docs/finance/ynab-import-export.md
//! YNAB-3.1). The marks come from the budget, never from the cell.

use veritas_domain::NumberStyle;

use crate::amount::{AmountError, cents};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Marks {
	pub style: NumberStyle,
	/// The budget's currency symbol, when it has one.
	pub symbol: Option<String>,
	/// The budget's currency code, when it has one.
	pub code: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Cell {
	pub negative: bool,
	pub magnitude: i64,
	pub symbol: Option<String>,
}

impl Cell {
	pub fn signed(&self) -> i64 {
		if self.negative {
			-self.magnitude
		} else {
			self.magnitude
		}
	}
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CellError {
	NotANumber,
	FractionOfACent,
	TooLarge,
	SymbolOnBothSides,
}

impl CellError {
	pub fn reason(self) -> &'static str {
		match self {
			CellError::NotANumber => "its amount isn't a number",
			CellError::FractionOfACent => "its amount has a fraction of a cent",
			CellError::TooLarge => "its amount is too large",
			CellError::SymbolOnBothSides => "its amount has a symbol on both sides",
		}
	}
}

impl From<AmountError> for CellError {
	fn from(error: AmountError) -> Self {
		match error {
			AmountError::FractionOfACent => CellError::FractionOfACent,
			AmountError::TooLarge => CellError::TooLarge,
			AmountError::NotANumber | AmountError::Ambiguous => CellError::NotANumber,
		}
	}
}

pub fn decimal_mark(style: NumberStyle) -> char {
	match style {
		NumberStyle::CommaDot | NumberStyle::ApostropheDot | NumberStyle::CommaDotIn => '.',
		NumberStyle::DotComma | NumberStyle::SpaceComma => ',',
	}
}

fn is_thousands(style: NumberStyle, c: char) -> bool {
	match style {
		NumberStyle::CommaDot | NumberStyle::CommaDotIn => c == ',',
		NumberStyle::DotComma => c == '.',
		NumberStyle::SpaceComma => matches!(c, ' ' | '\u{A0}' | '\u{202F}'),
		NumberStyle::ApostropheDot => matches!(c, '\'' | '\u{2019}'),
	}
}

fn is_sign(c: char) -> bool {
	matches!(c, '+' | '-' | '\u{2212}')
}

fn is_mark(c: char) -> bool {
	matches!(c, '.' | ',' | '\'' | '\u{2019}' | '\u{A0}' | '\u{202F}')
}

fn is_symbol_char(c: char) -> bool {
	!c.is_ascii_digit() && !c.is_whitespace() && !is_mark(c)
}

/// The sign or parentheses set aside, wherever they sit, and what is left.
fn without_sign(text: &str) -> Result<(bool, String), CellError> {
	let text = text.trim();
	let wrapped = text.starts_with('(') && text.ends_with(')') && text.len() >= 2;
	let inner = if wrapped {
		text.get(1..text.len() - 1).unwrap_or_default()
	} else {
		text
	};
	if inner.contains(['(', ')']) {
		return Err(CellError::NotANumber);
	}
	let signs = inner.chars().filter(|c| is_sign(*c)).count();
	if signs > 1 || (signs == 1 && wrapped) {
		return Err(CellError::NotANumber);
	}
	if let Some((at, sign)) = inner.char_indices().find(|(_, c)| is_sign(*c)) {
		let before = inner
			.get(..at)
			.and_then(|head| head.trim_end().chars().next_back());
		let after = inner
			.get(at + sign.len_utf8()..)
			.and_then(|tail| tail.trim_start().chars().next());
		if before.is_some_and(|c| c.is_ascii_digit()) && after.is_some_and(|c| c.is_ascii_digit()) {
			return Err(CellError::NotANumber);
		}
	}
	let negative = wrapped || inner.contains(['-', '\u{2212}']);
	let rest: String = inner.chars().filter(|c| !is_sign(*c)).collect();
	Ok((negative, rest.trim().to_owned()))
}

fn budget_symbol_at<'a>(rest: &'a str, marks: &Marks, start: bool) -> Option<&'a str> {
	let texts = [marks.symbol.as_deref(), marks.code.as_deref()];
	texts
		.into_iter()
		.flatten()
		.filter(|text| !text.is_empty())
		.filter(|text| {
			if start {
				rest.starts_with(text)
			} else {
				rest.ends_with(text)
			}
		})
		.max_by_key(|text| text.len())
		.and_then(|text| {
			if start {
				rest.get(..text.len())
			} else {
				rest.get(rest.len() - text.len()..)
			}
		})
}

fn leading_run(rest: &str) -> &str {
	let end = rest
		.char_indices()
		.find(|(_, c)| !is_symbol_char(*c))
		.map_or(rest.len(), |(at, _)| at);
	rest.get(..end).unwrap_or_default()
}

fn trailing_run(rest: &str) -> &str {
	let start = rest
		.char_indices()
		.rev()
		.find(|(_, c)| !is_symbol_char(*c))
		.map_or(0, |(at, c)| at + c.len_utf8());
	rest.get(start..).unwrap_or_default()
}

fn one_space_trimmed(text: &str, start: bool) -> &str {
	if start {
		text.strip_prefix(' ').unwrap_or(text)
	} else {
		text.strip_suffix(' ').unwrap_or(text)
	}
}

/// The symbol of the cell and the number text that is left (YNAB-3.1).
fn split_symbol(rest: &str, marks: &Marks) -> Result<(Option<String>, String), CellError> {
	if !rest.bytes().any(|b| b.is_ascii_digit()) {
		return Err(CellError::NotANumber);
	}
	let lead = budget_symbol_at(rest, marks, true).unwrap_or_else(|| leading_run(rest));
	let trail = budget_symbol_at(rest, marks, false).unwrap_or_else(|| trailing_run(rest));
	match (lead.is_empty(), trail.is_empty()) {
		(false, false) => Err(CellError::SymbolOnBothSides),
		(false, true) => {
			let body = rest.get(lead.len()..).unwrap_or_default();
			Ok((
				Some(lead.to_owned()),
				one_space_trimmed(body, true).to_owned(),
			))
		}
		(true, false) => {
			let body = rest.get(..rest.len() - trail.len()).unwrap_or_default();
			Ok((
				Some(trail.to_owned()),
				one_space_trimmed(body, false).to_owned(),
			))
		}
		(true, true) => Ok((None, rest.to_owned())),
	}
}

fn grouped(head: &str, style: NumberStyle) -> bool {
	let groups: Vec<&str> = head.split(|c| is_thousands(style, c)).collect();
	let digits = |group: &str| group.bytes().all(|b| b.is_ascii_digit());
	let [first, rest @ ..] = groups.as_slice() else {
		return false;
	};
	if rest.is_empty() || !digits(first) {
		return false;
	}
	match style {
		NumberStyle::CommaDotIn => {
			let Some((last, middle)) = rest.split_last() else {
				return false;
			};
			(1..=2).contains(&first.len())
				&& last.len() == 3
				&& digits(last)
				&& middle.iter().all(|group| group.len() == 2 && digits(group))
		}
		_ => {
			(1..=3).contains(&first.len())
				&& rest.iter().all(|group| group.len() == 3 && digits(group))
		}
	}
}

fn digits_under(body: &str, style: NumberStyle) -> Result<(String, String), CellError> {
	if body.is_empty() {
		return Err(CellError::NotANumber);
	}
	let decimal = decimal_mark(style);
	if body.matches(decimal).count() > 1 {
		return Err(CellError::NotANumber);
	}
	let (head, fraction) = match body.split_once(decimal) {
		Some((head, tail)) => (head, Some(tail)),
		None => (body, None),
	};
	if let Some(fraction) = fraction
		&& (fraction.is_empty() || !fraction.bytes().all(|b| b.is_ascii_digit()))
	{
		return Err(CellError::NotANumber);
	}
	let whole: String = if head.chars().any(|c| is_thousands(style, c)) {
		if !grouped(head, style) {
			return Err(CellError::NotANumber);
		}
		head.chars().filter(|c| !is_thousands(style, *c)).collect()
	} else if head.bytes().all(|b| b.is_ascii_digit()) {
		head.to_owned()
	} else {
		return Err(CellError::NotANumber);
	};
	Ok((whole, fraction.unwrap_or_default().to_owned()))
}

/// One amount cell: its sign, its magnitude in cents and its currency symbol.
pub fn parse_cell(text: &str, marks: &Marks) -> Result<Cell, CellError> {
	let (negative, rest) = without_sign(text)?;
	if rest.is_empty() {
		return Err(CellError::NotANumber);
	}
	let (symbol, body) = split_symbol(&rest, marks)?;
	let (whole, fraction) = digits_under(&body, marks.style)?;
	let magnitude = cents(&whole, &fraction)?;
	Ok(Cell {
		negative,
		magnitude,
		symbol,
	})
}

#[cfg(test)]
mod tests {
	use super::*;

	fn marks(style: NumberStyle, symbol: Option<&str>, code: Option<&str>) -> Marks {
		Marks {
			style,
			symbol: symbol.map(str::to_owned),
			code: code.map(str::to_owned),
		}
	}

	fn euro() -> Marks {
		marks(NumberStyle::DotComma, Some("\u{20AC}"), Some("EUR"))
	}

	fn value(text: &str, marks: &Marks) -> Option<(i64, Option<String>)> {
		parse_cell(text, marks)
			.ok()
			.map(|cell| (cell.signed(), cell.symbol))
	}

	#[test]
	fn ynab_e6_euro_cells_under_dot_comma() {
		let m = euro();
		let eur = Some("\u{20AC}".to_owned());
		assert_eq!(value("\u{20AC}144,36", &m), Some((14436, eur.clone())));
		assert_eq!(value("-\u{20AC}197,44", &m), Some((-19744, eur.clone())));
		assert_eq!(value("\u{20AC}-197,44", &m), Some((-19744, eur.clone())));
		assert_eq!(value("1.234,56", &m), Some((123456, None)));
		assert_eq!(value("\u{2212}\u{20AC}1,00", &m), Some((-100, eur.clone())));
		assert_eq!(value("(\u{20AC}2,50)", &m), Some((-250, eur)));
	}

	#[test]
	fn the_symbol_may_sit_on_either_side_with_one_space() {
		let m = marks(NumberStyle::DotComma, None, None);
		assert_eq!(value("kr 30,00", &m), Some((3000, Some("kr".to_owned()))));
		assert_eq!(value("30,00 kr", &m), Some((3000, Some("kr".to_owned()))));
		assert_eq!(
			value("CHF 1.000,50", &m),
			Some((100050, Some("CHF".to_owned())))
		);
		assert_eq!(
			value("12,50 K\u{10D}", &m),
			Some((1250, Some("K\u{10D}".to_owned())))
		);
		assert_eq!(
			parse_cell("kr 30,00 kr", &m),
			Err(CellError::SymbolOnBothSides)
		);
		assert_eq!(parse_cell("kr  30,00", &m), Err(CellError::NotANumber));
	}

	#[test]
	fn the_budgets_own_symbol_is_found_by_exact_text() {
		let cad = marks(NumberStyle::CommaDot, Some("CA$"), Some("CAD"));
		assert_eq!(
			value("CA$12.50", &cad),
			Some((1250, Some("CA$".to_owned())))
		);
		assert_eq!(
			value("12.50 CAD", &cad),
			Some((1250, Some("CAD".to_owned())))
		);
		let rupee = marks(NumberStyle::CommaDotIn, Some("Rs."), Some("INR"));
		assert_eq!(
			value("Rs. 1,00,000.33", &rupee),
			Some((10000033, Some("Rs.".to_owned())))
		);
		let usd = marks(NumberStyle::CommaDot, Some("$"), Some("USD"));
		assert_eq!(
			value("CA$12.50", &usd),
			Some((1250, Some("CA$".to_owned())))
		);
	}

	#[test]
	fn a_budget_with_no_currency_reads_any_symbol() {
		let none = marks(NumberStyle::CommaDot, None, None);
		assert_eq!(value("$12.50", &none), Some((1250, Some("$".to_owned()))));
		assert_eq!(value("12.50", &none), Some((1250, None)));
	}

	#[test]
	fn yen_cells_are_stored_at_two_implied_decimals() {
		let yen = marks(NumberStyle::CommaDot, Some("\u{A5}"), Some("JPY"));
		assert_eq!(
			value("\u{A5}1500", &yen),
			Some((150000, Some("\u{A5}".to_owned())))
		);
		assert_eq!(value("-1500", &yen), Some((-150000, None)));
	}

	#[test]
	fn each_number_style_accepts_its_grouping_and_refuses_the_others() {
		let accepted =
			|style, text: &str| value(text, &marks(style, None, None)).map(|(amount, _)| amount);
		assert_eq!(accepted(NumberStyle::CommaDot, "1,234.56"), Some(123456));
		assert_eq!(accepted(NumberStyle::CommaDot, "1.234,56"), None);
		assert_eq!(accepted(NumberStyle::CommaDot, "12,34.56"), None);
		assert_eq!(accepted(NumberStyle::DotComma, "1.234,56"), Some(123456));
		assert_eq!(accepted(NumberStyle::DotComma, "1,234.56"), None);
		assert_eq!(accepted(NumberStyle::SpaceComma, "1 234,56"), Some(123456));
		assert_eq!(
			accepted(NumberStyle::SpaceComma, "1\u{A0}234,56"),
			Some(123456)
		);
		assert_eq!(
			accepted(NumberStyle::SpaceComma, "1\u{202F}234,56"),
			Some(123456)
		);
		assert_eq!(accepted(NumberStyle::SpaceComma, "1.234,56"), None);
		assert_eq!(
			accepted(NumberStyle::ApostropheDot, "1'234.56"),
			Some(123456)
		);
		assert_eq!(
			accepted(NumberStyle::ApostropheDot, "1\u{2019}234.56"),
			Some(123456)
		);
		assert_eq!(accepted(NumberStyle::ApostropheDot, "1,234.56"), None);
		assert_eq!(
			accepted(NumberStyle::CommaDotIn, "1,00,000.33"),
			Some(10000033)
		);
		assert_eq!(accepted(NumberStyle::CommaDotIn, "100,000.33"), None);
		assert_eq!(
			accepted(NumberStyle::CommaDotIn, "12,345.00"),
			Some(1234500)
		);
	}

	#[test]
	fn fractions_of_a_cent_and_odd_text_are_refused() {
		let m = marks(NumberStyle::CommaDot, None, None);
		assert_eq!(parse_cell("1.005", &m), Err(CellError::FractionOfACent));
		assert_eq!(value("1.500", &m), Some((150, None)));
		assert_eq!(parse_cell("abc", &m), Err(CellError::NotANumber));
		assert_eq!(parse_cell("", &m), Err(CellError::NotANumber));
		assert_eq!(parse_cell("1.2.3", &m), Err(CellError::NotANumber));
		assert_eq!(parse_cell("--1", &m), Err(CellError::NotANumber));
		assert_eq!(parse_cell("1-2", &m), Err(CellError::NotANumber));
		assert_eq!(parse_cell("12+34", &m), Err(CellError::NotANumber));
		assert_eq!(parse_cell("1 - 2", &m), Err(CellError::NotANumber));
		assert_eq!(value("1,234.50-", &m), Some((-123450, None)));
		assert_eq!(value("-1,234.50", &m), Some((-123450, None)));
		assert_eq!(parse_cell("(1", &m), Err(CellError::NotANumber));
		assert_eq!(parse_cell("1.", &m), Err(CellError::NotANumber));
		assert_eq!(
			parse_cell("99999999999999999999", &m),
			Err(CellError::TooLarge)
		);
	}
}
