//! CSV dates (CSV-4.1 to CSV-4.4): an order the user chooses or the file
//! proves, civil dates read as written.

use veritas_domain::CivilDate;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum DateFormat {
	YearMonthDay,
	MonthDayYear,
	DayMonthYear,
}

impl DateFormat {
	pub const ALL: [DateFormat; 3] = [
		DateFormat::YearMonthDay,
		DateFormat::MonthDayYear,
		DateFormat::DayMonthYear,
	];

	pub fn label(self) -> &'static str {
		match self {
			DateFormat::YearMonthDay => "Y M D",
			DateFormat::MonthDayYear => "M D Y",
			DateFormat::DayMonthYear => "D M Y",
		}
	}

	pub fn id(self) -> &'static str {
		match self {
			DateFormat::YearMonthDay => "ymd",
			DateFormat::MonthDayYear => "mdy",
			DateFormat::DayMonthYear => "dmy",
		}
	}

	pub fn parse(id: &str) -> Option<DateFormat> {
		DateFormat::ALL.into_iter().find(|format| format.id() == id)
	}
}

#[derive(Debug, PartialEq, Eq)]
enum Token<'a> {
	Number(&'a str),
	Word(&'a str),
}

const MONTHS: [&str; 12] = [
	"january",
	"february",
	"march",
	"april",
	"may",
	"june",
	"july",
	"august",
	"september",
	"october",
	"november",
	"december",
];

fn month_named(word: &str) -> Option<u32> {
	let lower = word.to_ascii_lowercase();
	let at = MONTHS.iter().position(|month| {
		*month == lower
			|| (lower.len() == 3 && month.starts_with(&lower))
			|| lower == "sept" && *month == "september"
	})?;
	u32::try_from(at + 1).ok()
}

/// What comes before a time of day, which is ignored and never converted.
fn without_time(text: &str) -> &str {
	let Some(colon) = text.find(':') else {
		return text;
	};
	let before = text.get(..colon).unwrap_or_default();
	let hour_start = before
		.rfind(|c: char| !c.is_ascii_digit())
		.map_or(0, |at| at + 1);
	before
		.get(..hour_start)
		.unwrap_or_default()
		.trim_end_matches(|c: char| c.is_whitespace() || c == 'T' || c == 't')
}

fn flush<'a>(out: &mut Vec<Token<'a>>, text: &'a str, from: usize, to: usize, digits: bool) {
	let piece = text.get(from..to).unwrap_or_default();
	out.push(if digits {
		Token::Number(piece)
	} else {
		Token::Word(piece)
	});
}

fn tokens(text: &str) -> Option<Vec<Token<'_>>> {
	let mut out = Vec::new();
	let mut start: Option<(usize, bool)> = None;
	for (at, c) in text.char_indices() {
		let class = if c.is_ascii_digit() {
			Some(true)
		} else if c.is_ascii_alphabetic() {
			Some(false)
		} else if matches!(c, '/' | '-' | '.' | ',') || c.is_whitespace() {
			None
		} else {
			return None;
		};
		match (start, class) {
			(Some((_, was)), Some(now)) if was == now => {}
			(Some((from, was)), now) => {
				flush(&mut out, text, from, at, was);
				start = now.map(|digits| (at, digits));
			}
			(None, Some(now)) => start = Some((at, now)),
			(None, None) => {}
		}
	}
	if let Some((from, digits)) = start {
		flush(&mut out, text, from, text.len(), digits);
	}
	if let Some(at) = out
		.iter()
		.position(|token| matches!(token, Token::Word(word) if word.eq_ignore_ascii_case("t")))
		&& at > 0
	{
		out.truncate(at);
	}
	Some(out)
}

fn number(text: &str, width: std::ops::RangeInclusive<usize>) -> Option<u32> {
	(width.contains(&text.len()))
		.then(|| text.parse::<u32>().ok())
		.flatten()
}

fn year_of(text: &str, today: CivilDate) -> Option<i32> {
	let value = i32::try_from(number(text, 2..=4)?).ok()?;
	match text.len() {
		4 => Some(value),
		2 => {
			let recent = 2000 + value;
			Some(if recent <= today.year() + 1 {
				recent
			} else {
				1900 + value
			})
		}
		_ => None,
	}
}

/// `text` as a real calendar date under `format`, or `None`. A time after the
/// date is ignored. `today` fixes the century of a 2-digit year.
pub fn parse_date(text: &str, format: DateFormat, today: CivilDate) -> Option<CivilDate> {
	let text = without_time(text.trim()).trim();
	if text.is_empty() {
		return None;
	}
	let parts = tokens(text)?;
	let (year, month, day) = match parts.as_slice() {
		[Token::Number(compact)] if format == DateFormat::YearMonthDay && compact.len() == 8 => (
			year_of(compact.get(..4)?, today)?,
			compact.get(4..6)?.parse::<u32>().ok()?,
			compact.get(6..)?.parse::<u32>().ok()?,
		),
		[first, second, third] => {
			let (y, m, d) = match format {
				DateFormat::YearMonthDay => (first, second, third),
				DateFormat::MonthDayYear => (third, first, second),
				DateFormat::DayMonthYear => (third, second, first),
			};
			let year = match y {
				Token::Number(text) => year_of(text, today)?,
				Token::Word(_) => return None,
			};
			let month = match m {
				Token::Number(text) => number(text, 1..=2)?,
				Token::Word(word) => month_named(word)?,
			};
			let day = match d {
				Token::Number(text) => number(text, 1..=2)?,
				Token::Word(_) => return None,
			};
			(year, month, day)
		}
		_ => return None,
	};
	CivilDate::new(year, month, day).ok()
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum DateProof {
	/// Every date fits this order and no other candidate.
	Proven(DateFormat),
	/// More than one order fits every date: the user chooses.
	Ambiguous(Vec<DateFormat>),
	/// No candidate fits every date.
	NoneFit,
}

/// CSV-4.2: which of `candidates` parse every non-empty cell.
pub fn prove<'a>(
	cells: impl Iterator<Item = &'a str> + Clone,
	candidates: &[DateFormat],
	today: CivilDate,
) -> DateProof {
	let mut any = false;
	let mut fitting: Vec<DateFormat> = candidates.to_vec();
	for cell in cells.filter(|cell| !cell.trim().is_empty()) {
		any = true;
		fitting.retain(|format| parse_date(cell, *format, today).is_some());
		if fitting.is_empty() {
			return DateProof::NoneFit;
		}
	}
	match (any, fitting.as_slice()) {
		(false, _) => DateProof::NoneFit,
		(true, [only]) => DateProof::Proven(*only),
		(true, _) => DateProof::Ambiguous(fitting),
	}
}

/// How a 2-digit year or a cell that fits several orders reads under each one.
pub fn readings(
	text: &str,
	formats: &[DateFormat],
	today: CivilDate,
) -> Vec<(DateFormat, CivilDate)> {
	formats
		.iter()
		.filter_map(|format| parse_date(text, *format, today).map(|date| (*format, date)))
		.collect()
}

#[cfg(test)]
mod tests {
	use super::*;

	fn today() -> CivilDate {
		CivilDate::new(2026, 12, 7).unwrap()
	}

	fn read(text: &str, format: DateFormat) -> Option<String> {
		parse_date(text, format, today()).map(|d| d.to_string())
	}

	#[test]
	fn csv_e1_dates() {
		use DateFormat::*;
		assert_eq!(
			read("2026-01-05", YearMonthDay).as_deref(),
			Some("2026-01-05")
		);
		assert_eq!(
			read("20260105", YearMonthDay).as_deref(),
			Some("2026-01-05")
		);
		assert_eq!(read("20260105", MonthDayYear), None);
		assert_eq!(
			read("8/1/2026", MonthDayYear).as_deref(),
			Some("2026-08-01")
		);
		assert_eq!(
			read("8/1/2026", DayMonthYear).as_deref(),
			Some("2026-01-08")
		);
		assert_eq!(read("1/8/26", MonthDayYear).as_deref(), Some("2026-01-08"));
		assert_eq!(read("2026-02-30", YearMonthDay), None);
		assert_eq!(
			read("Jan 5, 2026", MonthDayYear).as_deref(),
			Some("2026-01-05")
		);
		assert_eq!(
			read("5 January 2026", DayMonthYear).as_deref(),
			Some("2026-01-05")
		);
		assert_eq!(
			read("5-Sep-26", DayMonthYear).as_deref(),
			Some("2026-09-05")
		);
		assert_eq!(
			read("2026-01-05 13:45:00", YearMonthDay).as_deref(),
			Some("2026-01-05")
		);
		assert_eq!(
			read("2026-01-05T13:45:00Z", YearMonthDay).as_deref(),
			Some("2026-01-05")
		);
		assert_eq!(
			read("01/05/2026 1:45 PM", MonthDayYear).as_deref(),
			Some("2026-01-05")
		);
		assert_eq!(
			read("20260105T120000", YearMonthDay).as_deref(),
			Some("2026-01-05")
		);
		for bad in [
			"",
			"tomorrow",
			"1/2",
			"1/2/3/4",
			"13/1/2026",
			"1/1/20266",
			"2026/1/5x",
		] {
			assert_eq!(read(bad, MonthDayYear), None, "{bad:?}");
		}
	}

	#[test]
	fn a_two_digit_year_is_this_century_unless_that_is_later_than_next_year() {
		use DateFormat::MonthDayYear;
		assert_eq!(read("1/1/27", MonthDayYear).as_deref(), Some("2027-01-01"));
		assert_eq!(read("1/1/28", MonthDayYear).as_deref(), Some("1928-01-01"));
		assert_eq!(read("1/1/99", MonthDayYear).as_deref(), Some("1999-01-01"));
	}

	#[test]
	fn csv_e1_a_proof_over_every_cell() {
		use DateFormat::*;
		let all = DateFormat::ALL;
		let cells = ["01/02/2026", "03/04/2026", "11/12/2026"];
		assert_eq!(
			prove(cells.iter().copied(), &all, today()),
			DateProof::Ambiguous(vec![MonthDayYear, DayMonthYear])
		);
		let with_day = ["01/02/2026", "03/04/2026", "11/12/2026", "25/12/2026"];
		assert_eq!(
			prove(with_day.iter().copied(), &all, today()),
			DateProof::Proven(DayMonthYear)
		);
		let iso = ["2026-01-02", "2026-02-01"];
		assert_eq!(
			prove(iso.iter().copied(), &all, today()),
			DateProof::Proven(YearMonthDay)
		);
		let mixed = ["2026-01-02", "13/13/2026"];
		assert_eq!(
			prove(mixed.iter().copied(), &all, today()),
			DateProof::NoneFit
		);
		assert_eq!(
			prove(["", " "].iter().copied(), &all, today()),
			DateProof::NoneFit
		);
		assert_eq!(
			prove(["01/02/2026"].iter().copied(), &[MonthDayYear], today()),
			DateProof::Proven(MonthDayYear),
			"a preset names its candidates"
		);
	}

	#[test]
	fn readings_list_each_order_that_parses() {
		let both = readings("01/02/2026", &DateFormat::ALL, today());
		let shown: Vec<String> = both.iter().map(|(_, d)| d.to_string()).collect();
		assert_eq!(shown, ["2026-01-02", "2026-02-01"]);
	}
}
