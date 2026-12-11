//! Reading a delimited file into records (docs/finance/csv-import.md CSV-2).

use crate::ImportError;
use crate::plan::plural;
use crate::text::decode_csv;

pub const MAX_COLUMNS: usize = 1_000;
pub const MAX_RECORDS: usize = 1_000_000;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Delimiter {
	Comma,
	Semicolon,
	Tab,
	Pipe,
}

impl Delimiter {
	pub const ALL: [Delimiter; 4] = [
		Delimiter::Comma,
		Delimiter::Semicolon,
		Delimiter::Tab,
		Delimiter::Pipe,
	];

	pub fn character(self) -> char {
		match self {
			Delimiter::Comma => ',',
			Delimiter::Semicolon => ';',
			Delimiter::Tab => '\t',
			Delimiter::Pipe => '|',
		}
	}

	fn byte(self) -> u8 {
		match self {
			Delimiter::Comma => b',',
			Delimiter::Semicolon => b';',
			Delimiter::Tab => b'\t',
			Delimiter::Pipe => b'|',
		}
	}

	pub fn id(self) -> &'static str {
		match self {
			Delimiter::Comma => "comma",
			Delimiter::Semicolon => "semicolon",
			Delimiter::Tab => "tab",
			Delimiter::Pipe => "pipe",
		}
	}

	pub fn parse(id: &str) -> Option<Delimiter> {
		Delimiter::ALL.into_iter().find(|d| d.id() == id)
	}
}

/// One record that came out of the file's text.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Record {
	/// Counted from 1 over the records after the skipped lines, the header
	/// included and blank records left out.
	pub number: usize,
	pub cells: Vec<String>,
	/// The width the record had when it didn't fit the header (CSV-2.4).
	pub wrong_width: Option<usize>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ReadOptions {
	pub delimiter: Delimiter,
	pub has_header: bool,
	pub skip_first: usize,
	pub skip_last: usize,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CsvFile {
	pub header: Option<Vec<String>>,
	pub columns: usize,
	pub records: Vec<Record>,
}

impl CsvFile {
	/// The names the mapper shows: the header's text, or "Column 3".
	pub fn column_names(&self) -> Vec<String> {
		(0..self.columns)
			.map(|at| {
				self.header
					.as_ref()
					.and_then(|header| header.get(at))
					.filter(|name| !name.is_empty())
					.cloned()
					.unwrap_or_else(|| format!("Column {}", at + 1))
			})
			.collect()
	}

	pub fn signature(&self) -> Option<Vec<String>> {
		self.header.as_deref().map(signature_of)
	}
}

pub fn decode_text(bytes: &[u8]) -> Result<String, ImportError> {
	Ok(decode_csv(bytes)?.text)
}

/// Each cell trimmed, runs of whitespace as one space, lowercased (CSV-1).
pub fn signature_of(cells: &[String]) -> Vec<String> {
	cells.iter().map(|cell| normalize_header(cell)).collect()
}

pub fn normalize_header(cell: &str) -> String {
	cell.split_whitespace()
		.collect::<Vec<_>>()
		.join(" ")
		.to_lowercase()
}

/// The text after the first `count` physical lines (LF, CRLF or CR).
/// Quotes in a preamble mean nothing (CSV-2.5).
pub fn after_lines(text: &str, count: usize) -> &str {
	let bytes = text.as_bytes();
	let mut at = 0;
	for _ in 0..count {
		if at >= bytes.len() {
			break;
		}
		while let Some(&byte) = bytes.get(at) {
			at += 1;
			if byte == b'\n' {
				break;
			}
			if byte == b'\r' {
				if bytes.get(at) == Some(&b'\n') {
					at += 1;
				}
				break;
			}
		}
	}
	text.get(at..).unwrap_or_default()
}

/// The delimiter with the most cells on the header line outside quotes, when
/// it gives 2 or more and no other candidate gives as many (CSV-2.2).
pub fn propose_delimiter(text: &str) -> Option<Delimiter> {
	let mut counts = [0usize; 4];
	let mut quoted = false;
	let mut field_start = true;
	let mut chars = text.chars().peekable();
	while let Some(c) = chars.next() {
		if quoted {
			if c == '"' {
				if chars.peek() == Some(&'"') {
					chars.next();
				} else {
					quoted = false;
				}
			}
			continue;
		}
		match c {
			'\n' | '\r' => break,
			'"' if field_start => quoted = true,
			_ => {}
		}
		field_start = false;
		for (slot, delimiter) in counts.iter_mut().zip(Delimiter::ALL) {
			if c == delimiter.character() {
				*slot += 1;
				field_start = true;
			}
		}
	}
	let most = counts.iter().copied().max().unwrap_or(0);
	let leaders: Vec<usize> = (0..4).filter(|&i| counts[i] == most).collect();
	match (most, leaders.as_slice()) {
		(1.., [only]) => Delimiter::ALL.get(*only).copied(),
		_ => None,
	}
}

/// The record in which a quote opens and never closes, if the text ends
/// inside one. The `csv` crate ends the field there and says nothing.
fn unclosed_quote(text: &str, delimiter: Delimiter) -> Option<usize> {
	#[derive(Clone, Copy, PartialEq)]
	enum State {
		FieldStart,
		Plain,
		Quoted,
		AfterQuote,
	}
	let delimiter = delimiter.character();
	let mut state = State::FieldStart;
	let mut record = 1;
	let mut opened_in = 0;
	let mut blank = true;
	let mut chars = text.chars().peekable();
	while let Some(c) = chars.next() {
		let line_break = c == '\n' || c == '\r';
		match state {
			State::Quoted => {
				if c == '"' {
					state = State::AfterQuote;
				}
				continue;
			}
			State::AfterQuote if c == '"' => {
				state = State::Quoted;
				continue;
			}
			_ => {}
		}
		if line_break {
			if c == '\r' && chars.peek() == Some(&'\n') {
				chars.next();
			}
			if !blank {
				record += 1;
			}
			blank = true;
			state = State::FieldStart;
		} else if c == delimiter {
			blank = false;
			state = State::FieldStart;
		} else if c == '"' && state == State::FieldStart {
			blank = false;
			opened_in = record;
			state = State::Quoted;
		} else {
			if !c.is_whitespace() {
				blank = false;
			}
			state = State::Plain;
		}
	}
	(state == State::Quoted).then_some(opened_in)
}

/// Parses `text`, which starts at the first line after the skipped ones.
pub fn read(text: &str, options: ReadOptions) -> Result<CsvFile, ImportError> {
	if let Some(record) = unclosed_quote(text, options.delimiter) {
		return Err(ImportError::Malformed(format!(
			"A quote opens in record {record} and never closes, so the rest of the file would become one cell. Nothing was read."
		)));
	}
	let mut reader = csv::ReaderBuilder::new()
		.delimiter(options.delimiter.byte())
		.has_headers(false)
		.flexible(true)
		.terminator(csv::Terminator::CRLF)
		.from_reader(text.as_bytes());
	let mut all: Vec<Vec<String>> = Vec::new();
	for result in reader.records() {
		let record = result.map_err(|_| {
			ImportError::Malformed("Veritas couldn't read this file as CSV.".to_owned())
		})?;
		if record.len() > MAX_COLUMNS {
			return Err(ImportError::Malformed(format!(
				"The file has more than {MAX_COLUMNS} columns."
			)));
		}
		let cells: Vec<String> = record.iter().map(|cell| cell.trim().to_owned()).collect();
		if cells.iter().all(String::is_empty) {
			continue;
		}
		if all.len() >= MAX_RECORDS {
			return Err(ImportError::Malformed(format!(
				"The file has more than {MAX_RECORDS} records."
			)));
		}
		all.push(cells);
	}
	if options.skip_last >= all.len() {
		return Err(ImportError::Malformed(
			"Skipping those lines leaves nothing to read.".to_owned(),
		));
	}
	all.truncate(all.len() - options.skip_last);
	let mut records = all.into_iter().enumerate();
	let header = if options.has_header {
		records.next().map(|(_, cells)| cells)
	} else {
		None
	};
	let mut data: Vec<(usize, Vec<String>)> = records.collect();
	let columns = match &header {
		Some(header) => header.len(),
		None => data.first().map_or(0, |(_, cells)| cells.len()),
	};
	let mut out = Vec::with_capacity(data.len());
	for (at, mut cells) in data.drain(..) {
		let wrong_width = if cells.len() == columns {
			None
		} else if cells.len() == columns + 1 && cells.last().is_some_and(String::is_empty) {
			cells.pop();
			None
		} else {
			Some(cells.len())
		};
		out.push(Record {
			number: at + 1,
			cells,
			wrong_width,
		});
	}
	Ok(CsvFile {
		header,
		columns,
		records: out,
	})
}

/// Why a record of the wrong width is refused (L1).
pub fn width_reason(found: usize, header: usize) -> String {
	format!(
		"it has {} and the header has {header}",
		plural(found, "column", "columns")
	)
}

#[cfg(test)]
mod tests {
	use super::*;

	fn options(delimiter: Delimiter) -> ReadOptions {
		ReadOptions {
			delimiter,
			has_header: true,
			skip_first: 0,
			skip_last: 0,
		}
	}

	#[test]
	fn quotes_follow_rfc_4180() {
		let text = "a,b\r\n\"x, \"\"y\"\"\",\"line\nbreak\"\r\n1,2";
		let file = read(text, options(Delimiter::Comma)).unwrap();
		assert_eq!(file.header, Some(vec!["a".to_owned(), "b".to_owned()]));
		assert_eq!(file.records.len(), 2);
		assert_eq!(file.records[0].cells, ["x, \"y\"", "line\nbreak"]);
		assert_eq!(file.records[1].number, 3);
	}

	#[test]
	fn a_quote_inside_an_unquoted_cell_is_text() {
		let file = read("a,b\n5\" nails,x", options(Delimiter::Comma)).unwrap();
		assert_eq!(file.records[0].cells, ["5\" nails", "x"]);
	}

	#[test]
	fn an_unclosed_quote_at_the_end_refuses_the_file_and_names_the_record() {
		let error = read("a,b\n1,2\n3,\"oops\n4,5\n", options(Delimiter::Comma)).unwrap_err();
		assert!(error.to_string().contains("record 3"), "{error}");
		assert!(read("a,b\n\"1", options(Delimiter::Comma)).is_err());
		assert!(read("a,b\n\"1\"\"", options(Delimiter::Comma)).is_err());
		assert!(read("a,b\n\"1\"\"\"", options(Delimiter::Comma)).is_ok());
	}

	#[test]
	fn cr_lf_and_crlf_end_records_and_blank_records_are_not_counted() {
		let file = read("a,b\r1,2\n\n   \n3,4\r\n,\n5,6", options(Delimiter::Comma)).unwrap();
		let numbers: Vec<usize> = file.records.iter().map(|r| r.number).collect();
		assert_eq!(numbers, [2, 3, 4]);
	}

	#[test]
	fn width_is_the_headers_with_one_empty_extra_cell_forgiven() {
		let file = read(
			"a,b,c\n1,2,3\n4,5,6,\n7,8\n9,10,11,12",
			options(Delimiter::Comma),
		)
		.unwrap();
		let wrong: Vec<Option<usize>> = file.records.iter().map(|r| r.wrong_width).collect();
		assert_eq!(wrong, [None, None, Some(2), Some(4)]);
		assert_eq!(file.records[1].cells, ["4", "5", "6"]);
		assert_eq!(width_reason(2, 3), "it has 2 columns and the header has 3");
	}

	#[test]
	fn skipping_counts_lines_at_the_top_and_records_at_the_bottom() {
		let text = "Bank statement\n\"not, a quote\nDate,Amount\n\"1\n2\",5\nTotal,5\n";
		let rest = after_lines(text, 2);
		assert!(rest.starts_with("Date,Amount"));
		let file = read(
			rest,
			ReadOptions {
				skip_last: 1,
				..options(Delimiter::Comma)
			},
		)
		.unwrap();
		assert_eq!(file.records.len(), 1);
		assert_eq!(file.records[0].cells[0], "1\n2");
		assert!(
			read(
				rest,
				ReadOptions {
					skip_last: 3,
					..options(Delimiter::Comma)
				}
			)
			.is_err()
		);
		assert_eq!(after_lines("a\r\nb\rc\nd", 3), "d");
		assert_eq!(after_lines("a", 5), "");
	}

	#[test]
	fn the_delimiter_with_the_most_cells_wins_and_a_tie_leaves_none() {
		assert_eq!(propose_delimiter("a;b;c\n1,2"), Some(Delimiter::Semicolon));
		assert_eq!(propose_delimiter("a\tb\tc"), Some(Delimiter::Tab));
		assert_eq!(propose_delimiter("a,b;c"), None);
		assert_eq!(propose_delimiter("single"), None);
		assert_eq!(propose_delimiter("\"a,b,c\";d"), Some(Delimiter::Semicolon));
		assert_eq!(propose_delimiter("a,b,c,d;e;f"), Some(Delimiter::Comma));
	}

	#[test]
	fn no_header_names_columns_by_number() {
		let file = read(
			"1,2\n3,4",
			ReadOptions {
				has_header: false,
				..options(Delimiter::Comma)
			},
		)
		.unwrap();
		assert_eq!(file.column_names(), ["Column 1", "Column 2"]);
		assert_eq!(file.signature(), None);
		assert_eq!(file.records.len(), 2);
	}

	#[test]
	fn limits_are_refused_not_crashed() {
		let wide = vec!["x"; MAX_COLUMNS + 1].join(",");
		assert!(read(&wide, options(Delimiter::Comma)).is_err());
		assert!(read("", options(Delimiter::Comma)).is_err());
	}

	#[test]
	fn signatures_collapse_whitespace_and_case() {
		assert_eq!(
			signature_of(&[" Post  Date ".to_owned(), "AMOUNT".to_owned()]),
			["post date", "amount"]
		);
	}
}
