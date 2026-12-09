//! The register and plan records, read under the budget's marks and a date
//! order (docs/finance/ynab-import-export.md YNAB-3, YNAB-5.1, YNAB-2.6).

use std::collections::BTreeSet;

use veritas_domain::{CivilDate, NumberStyle, YearMonth};

use super::cell::{Cell, CellError, Marks, decimal_mark, parse_cell};
use super::files::{Opened, PlanFile, PlanRefusal, Table, extra_columns};
use crate::ImportError;
use crate::csv_import::date::{DateFormat, DateProof, parse_date, prove, readings};
use crate::csv_import::read::{Delimiter, Record, width_reason};

/// The text YNAB gives the category inflows are filed under (YNAB-5.2). It is
/// the name third-party sources use and is not verified against a real file.
pub const RTA_COMBINED: &str = "Inflow: Ready to Assign";

/// Whether a record's category is YNAB's income category (YNAB-5.2).
pub fn is_rta(group: &str, category: &str) -> bool {
	category == RTA_COMBINED || (group == "Inflow" && category == "Ready to Assign")
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RegisterRecord {
	/// The record's number in the file, the header being 1.
	pub number: usize,
	pub account: String,
	pub date: CivilDate,
	/// Inflow minus outflow, at 2 implied decimals.
	pub amount: i64,
	pub payee: Option<String>,
	pub group: String,
	pub category: String,
	pub memo: String,
	pub cleared: String,
	pub flag: String,
}

impl RegisterRecord {
	pub fn has_category(&self) -> bool {
		!self.category.is_empty()
	}

	pub fn is_rta(&self) -> bool {
		is_rta(&self.group, &self.category)
	}
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Refusal {
	pub number: usize,
	pub reason: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PlanRecord {
	pub number: usize,
	pub month: YearMonth,
	pub group: String,
	pub category: String,
	pub assigned: i64,
	pub activity: i64,
	pub available: i64,
}

/// What became of the plan file (YNAB-2.1).
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum PlanOutcome {
	/// No plan file was chosen (YL1).
	NotChosen,
	/// A plan file was chosen and refused as a whole (YL22).
	Refused(PlanRefusal),
	Read,
}

/// Something that stops the import until the user acts, and that the user can
/// act on without choosing other files.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Block {
	/// More than one date order reads every date, or none does (YNAB-3.5).
	DateOrder,
	/// The file's delimiter and the budget's decimal mark disagree (YNAB-3.1).
	DecimalMark(String),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DateSample {
	pub text: String,
	pub readings: Vec<(DateFormat, CivilDate)>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DateChoice {
	pub proof: DateProof,
	/// The order the records were read with, when there is one.
	pub used: Option<DateFormat>,
	pub samples: Vec<DateSample>,
}

#[derive(Clone, Debug)]
pub struct Read {
	/// The records of the register file after the header, blank ones ignored (`R`).
	pub register_records: usize,
	pub records: Vec<RegisterRecord>,
	/// Register records refused (`F`), in file order.
	pub refused: Vec<Refusal>,
	pub plan: PlanOutcome,
	pub plan_records: Vec<PlanRecord>,
	/// Plan records refused in a plan file that was read (YL20).
	pub plan_refused: usize,
	pub extra_columns: Vec<String>,
	/// The one currency symbol the files use, when any cell has one.
	pub symbol: Option<String>,
	pub dates: DateChoice,
	pub blocks: Vec<Block>,
	pub comma_delimited: bool,
}

const SAMPLE_DATES: usize = 3;

fn cell_of(record: &Record, at: usize) -> &str {
	record.cells.get(at).map_or("", String::as_str)
}

fn month_of(text: &str) -> Option<YearMonth> {
	let mut parts = text.split_whitespace();
	let (name, year) = (parts.next()?, parts.next()?);
	if parts.next().is_some() || year.len() != 4 || !year.bytes().all(|b| b.is_ascii_digit()) {
		return None;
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
	let lower = name.to_ascii_lowercase();
	let at = MONTHS
		.iter()
		.position(|month| *month == lower || (lower.len() == 3 && month.starts_with(&lower)))?;
	YearMonth::new(year.parse().ok()?, u32::try_from(at + 1).ok()?).ok()
}

fn delimiter_conflict(table: &Table, style: NumberStyle) -> Option<String> {
	match (table.delimiter, decimal_mark(style)) {
		(Delimiter::Tab, '.') => Some(
			"This file uses a comma as the decimal mark and the budget uses a period.".to_owned(),
		),
		(Delimiter::Comma, ',') => Some(
			"This file uses a period as the decimal mark and the budget uses a comma.".to_owned(),
		),
		_ => None,
	}
}

fn width_checked(table: &Table) -> impl Iterator<Item = &Record> {
	table
		.file
		.records
		.iter()
		.filter(|record| record.wrong_width.is_none())
}

fn date_choice(table: &Table, order: Option<DateFormat>, today: CivilDate) -> DateChoice {
	let cells: Vec<&str> = width_checked(table)
		.map(|record| cell_of(record, table.columns.date))
		.collect();
	let proof = prove(cells.iter().copied(), &DateFormat::ALL, today);
	let used = order.or(match &proof {
		DateProof::Proven(format) => Some(*format),
		_ => None,
	});
	let mut samples = Vec::new();
	if used.is_none() {
		let mut seen = BTreeSet::new();
		for text in cells.iter().copied().filter(|text| !text.is_empty()) {
			let readings = readings(text, &DateFormat::ALL, today);
			let distinct: BTreeSet<CivilDate> = readings.iter().map(|(_, date)| *date).collect();
			if distinct.len() > 1 && seen.insert(text) {
				samples.push(DateSample {
					text: text.to_owned(),
					readings,
				});
				if samples.len() == SAMPLE_DATES {
					break;
				}
			}
		}
	}
	DateChoice {
		proof,
		used,
		samples,
	}
}

struct Symbols(BTreeSet<String>);

impl Symbols {
	fn take(&mut self, cell: &Cell) {
		if let Some(symbol) = &cell.symbol {
			self.0.insert(symbol.clone());
		}
	}
}

fn register_amount(
	record: &Record,
	columns: &super::files::Columns,
	marks: &Marks,
	symbols: &mut Symbols,
) -> Result<i64, String> {
	let outflow = cell_of(record, columns.outflow);
	let inflow = cell_of(record, columns.inflow);
	if outflow.is_empty() && inflow.is_empty() {
		return Err("it has no amount".to_owned());
	}
	let mut sides = [None, None];
	for (slot, text) in sides.iter_mut().zip([outflow, inflow]) {
		if text.is_empty() {
			continue;
		}
		let cell = parse_cell(text, marks).map_err(|error: CellError| error.reason().to_owned())?;
		if cell.negative {
			return Err(
				"it has a minus sign or parentheses in the outflow or inflow column".to_owned(),
			);
		}
		symbols.take(&cell);
		*slot = Some(cell.magnitude);
	}
	match sides {
		[Some(out), Some(inn)] if out != 0 && inn != 0 => {
			Err("it has both an outflow and an inflow".to_owned())
		}
		[out, inn] => Ok(inn.unwrap_or(0) - out.unwrap_or(0)),
	}
}

fn read_register(
	table: &Table,
	marks: &Marks,
	format: DateFormat,
	today: CivilDate,
	symbols: &mut Symbols,
) -> (Vec<RegisterRecord>, Vec<Refusal>) {
	let columns = &table.columns;
	let mut records = Vec::new();
	let mut refused = Vec::new();
	for record in &table.file.records {
		let refuse = |reason: String| Refusal {
			number: record.number,
			reason,
		};
		if let Some(found) = record.wrong_width {
			refused.push(refuse(width_reason(found, table.file.columns)));
			continue;
		}
		let account = cell_of(record, columns.account);
		if account.is_empty() {
			refused.push(refuse("it has no account".to_owned()));
			continue;
		}
		let date_text = cell_of(record, columns.date);
		if date_text.is_empty() {
			refused.push(refuse("it has no date".to_owned()));
			continue;
		}
		let Some(date) = parse_date(date_text, format, today) else {
			refused.push(refuse(format!(
				"its date doesn't match the date order {}",
				format.label()
			)));
			continue;
		};
		let amount = match register_amount(record, columns, marks, symbols) {
			Ok(amount) => amount,
			Err(reason) => {
				refused.push(refuse(reason));
				continue;
			}
		};
		let group = cell_of(record, columns.group).to_owned();
		let category = cell_of(record, columns.category).to_owned();
		let payee = cell_of(record, columns.payee);
		records.push(RegisterRecord {
			number: record.number,
			account: account.to_owned(),
			date,
			amount,
			payee: (!payee.is_empty()).then(|| payee.to_owned()),
			group,
			category,
			memo: cell_of(record, columns.memo).to_owned(),
			cleared: columns
				.cleared
				.map_or("", |at| cell_of(record, at))
				.to_owned(),
			flag: columns.flag.map_or("", |at| cell_of(record, at)).to_owned(),
		});
	}
	(records, refused)
}

fn plan_amount(text: &str, marks: &Marks, symbols: &mut Symbols) -> Result<i64, CellError> {
	let cell = parse_cell(text, marks)?;
	symbols.take(&cell);
	Ok(cell.signed())
}

fn read_plan(
	table: &Table,
	marks: &Marks,
	symbols: &mut Symbols,
) -> (Vec<PlanRecord>, usize, bool) {
	let columns = &table.columns;
	let mut records = Vec::new();
	let mut refused = 0usize;
	let mut any_month = false;
	for record in &table.file.records {
		if record.wrong_width.is_some() {
			refused += 1;
			continue;
		}
		let group = cell_of(record, columns.group);
		let category = cell_of(record, columns.category);
		if is_rta(group, category) {
			continue;
		}
		if group.is_empty() || category.is_empty() {
			refused += 1;
			continue;
		}
		let Some(month) = month_of(cell_of(record, columns.month)) else {
			refused += 1;
			continue;
		};
		any_month = true;
		let amounts = (
			plan_amount(cell_of(record, columns.assigned), marks, symbols),
			plan_amount(cell_of(record, columns.activity), marks, symbols),
			plan_amount(cell_of(record, columns.available), marks, symbols),
		);
		let (Ok(assigned), Ok(activity), Ok(available)) = amounts else {
			refused += 1;
			continue;
		};
		records.push(PlanRecord {
			number: record.number,
			month,
			group: group.to_owned(),
			category: category.to_owned(),
			assigned,
			activity,
			available,
		});
	}
	(records, refused, any_month)
}

/// Reads both files (YNAB-3). With no date order chosen and none proven, or
/// with a delimiter that disagrees with the budget's decimal mark, no record
/// is read and `blocks` says why.
pub fn read_all(
	opened: &Opened,
	marks: &Marks,
	order: Option<DateFormat>,
	today: CivilDate,
) -> Result<Read, ImportError> {
	let register = &opened.register;
	let mut symbols = Symbols(BTreeSet::new());
	let dates = date_choice(register, order, today);
	let mut blocks = Vec::new();
	let mut conflicts: Vec<String> = Vec::new();
	let plan_table = match &opened.plan {
		Some(PlanFile::Read(table)) => Some(table),
		_ => None,
	};
	for table in std::iter::once(register).chain(plan_table) {
		if let Some(message) = delimiter_conflict(table, marks.style)
			&& !conflicts.contains(&message)
		{
			conflicts.push(message);
		}
	}
	blocks.extend(conflicts.into_iter().map(Block::DecimalMark));
	if dates.used.is_none() {
		blocks.push(Block::DateOrder);
	}
	let (records, refused) = match (blocks.is_empty(), dates.used) {
		(true, Some(format)) => read_register(register, marks, format, today, &mut symbols),
		_ => (Vec::new(), Vec::new()),
	};
	let (plan, plan_records, plan_refused) = match (&opened.plan, blocks.is_empty()) {
		(None, _) => (PlanOutcome::NotChosen, Vec::new(), 0),
		(Some(PlanFile::Refused { reason, .. }), _) => {
			(PlanOutcome::Refused(reason.clone()), Vec::new(), 0)
		}
		(Some(PlanFile::Read(_)), false) => (PlanOutcome::Read, Vec::new(), 0),
		(Some(PlanFile::Read(table)), true) => {
			let (records, refused, any_month) = read_plan(table, marks, &mut symbols);
			if any_month {
				(PlanOutcome::Read, records, refused)
			} else {
				(PlanOutcome::Refused(PlanRefusal::NoMonths), Vec::new(), 0)
			}
		}
	};
	if symbols.0.len() > 1 {
		let listed: Vec<&str> = symbols.0.iter().map(String::as_str).collect();
		return Err(ImportError::Malformed(format!(
			"This file uses more than one currency symbol ({}). Veritas doesn't convert between currencies, so it can't import this file.",
			listed.join(", ")
		)));
	}
	Ok(Read {
		register_records: register.file.records.len(),
		records,
		refused,
		plan,
		plan_records,
		plan_refused,
		extra_columns: extra_columns(opened),
		symbol: symbols.0.into_iter().next(),
		dates,
		blocks,
		comma_delimited: register.delimiter == Delimiter::Comma,
	})
}

#[cfg(test)]
mod tests {
	use super::*;
	use crate::ynab::files::{InputFile, open};

	fn today() -> CivilDate {
		CivilDate::new(2026, 12, 7).unwrap()
	}

	fn marks() -> Marks {
		Marks {
			style: NumberStyle::CommaDot,
			symbol: Some("$".to_owned()),
			code: Some("USD".to_owned()),
		}
	}

	fn opened(register: &str, plan: Option<&str>) -> Opened {
		let mut files = vec![InputFile {
			name: "Register.csv",
			bytes: register.as_bytes(),
		}];
		if let Some(plan) = plan {
			files.push(InputFile {
				name: "Plan.csv",
				bytes: plan.as_bytes(),
			});
		}
		open(&files).unwrap()
	}

	const HEAD: &str = "Account,Date,Payee,Category Group,Category,Memo,Outflow,Inflow\n";

	#[test]
	fn the_row_count_identity_holds_with_a_refused_record() {
		let text = format!(
			"{HEAD}CHK,2026-01-05,A,,,,$1.00,$0.00\nCHK,2026-01-06,B,,,,$2.00,$3.00\n\nCHK,2026-01-07,C,,,,,$4.00\nCHK,2026-01-08,D,,,,$0.00,$0.00\n"
		);
		let read = read_all(&opened(&text, None), &marks(), None, today()).unwrap();
		assert_eq!(read.register_records, 4);
		assert_eq!(read.records.len(), 3);
		assert_eq!(read.refused.len(), 1);
		assert_eq!(
			read.refused[0].reason,
			"it has both an outflow and an inflow"
		);
		assert_eq!(
			read.register_records,
			read.records.len() + read.refused.len()
		);
		assert_eq!(read.records[0].amount, -100);
		assert_eq!(read.records[2].amount, 0);
	}

	#[test]
	fn ynab_e15_a_bad_plan_record_is_counted_apart() {
		let register = format!("{HEAD}CHK,2026-01-05,A,G,C,,$1.00,$0.00\n");
		let plan = "Month,Category Group,Category,Assigned,Activity,Available\nJan 2026,G,C,abc,$0.00,$0.00\nJan 2026,G,D,$1.00,$0.00,$1.00\nJan 2026,G\n";
		let read = read_all(&opened(&register, Some(plan)), &marks(), None, today()).unwrap();
		assert_eq!(read.plan, PlanOutcome::Read);
		assert_eq!(read.plan_records.len(), 1);
		assert_eq!(read.plan_refused, 2);
		assert_eq!(read.refused.len(), 0);
	}

	#[test]
	fn the_rta_plan_record_is_skipped_and_never_counted() {
		let register = format!("{HEAD}CHK,2026-01-05,A,G,C,,$1.00,$0.00\n");
		let plan = "Month,Category Group,Category,Assigned,Activity,Available\nJan 2026,Inflow,Ready to Assign,$1.00,$0.00,$1.00\nJan 2026,,Inflow: Ready to Assign,x,x,x\nJan 2026,G,C,$1.00,$0.00,$1.00\n";
		let read = read_all(&opened(&register, Some(plan)), &marks(), None, today()).unwrap();
		assert_eq!(read.plan_records.len(), 1);
		assert_eq!(read.plan_refused, 0);
	}

	#[test]
	fn a_plan_with_no_readable_month_is_refused_as_a_whole() {
		let register = format!("{HEAD}CHK,2026-01-05,A,G,C,,$1.00,$0.00\n");
		let plan = "Month,Category Group,Category,Assigned,Activity,Available\nsoon,G,C,$1.00,$0.00,$1.00\n";
		let read = read_all(&opened(&register, Some(plan)), &marks(), None, today()).unwrap();
		assert_eq!(read.plan, PlanOutcome::Refused(PlanRefusal::NoMonths));
		assert_eq!(read.plan_refused, 0);
		let header_only = "Month,Category Group,Category,Assigned,Activity,Available\n";
		let read = read_with(&register, header_only);
		assert_eq!(read.plan, PlanOutcome::Refused(PlanRefusal::NoMonths));
	}

	fn read_with(register: &str, plan: &str) -> Read {
		read_all(&opened(register, Some(plan)), &marks(), None, today()).unwrap()
	}

	#[test]
	fn month_labels_are_english_with_a_four_digit_year() {
		assert_eq!(month_of("Jun 2019"), YearMonth::new(2019, 6).ok());
		assert_eq!(month_of("June 2019"), YearMonth::new(2019, 6).ok());
		assert_eq!(month_of("jun  2019"), YearMonth::new(2019, 6).ok());
		assert_eq!(month_of("Juin 2019"), None);
		assert_eq!(month_of("Jun 19"), None);
		assert_eq!(month_of("2019-06"), None);
		assert_eq!(month_of("Jun 2019 x"), None);
	}

	#[test]
	fn ynab_e6_dates_are_proven_by_a_day_over_twelve_or_the_import_blocks() {
		let proven = format!(
			"{HEAD}CHK,02.07.2019,A,,,,$1.00,$0.00\nCHK,11.03.2020,A,,,,$1.00,$0.00\nCHK,25.12.2020,A,,,,$1.00,$0.00\n"
		);
		let read = read_all(&opened(&proven, None), &marks(), None, today()).unwrap();
		assert_eq!(read.dates.used, Some(DateFormat::DayMonthYear));
		assert!(read.blocks.is_empty());
		assert_eq!(read.records[0].date.to_string(), "2019-07-02");

		let ambiguous =
			format!("{HEAD}CHK,02.07.2019,A,,,,$1.00,$0.00\nCHK,11.03.2020,A,,,,$1.00,$0.00\n");
		let blocked = read_all(&opened(&ambiguous, None), &marks(), None, today()).unwrap();
		assert_eq!(blocked.blocks, [Block::DateOrder]);
		assert!(blocked.records.is_empty());
		assert_eq!(blocked.register_records, 2);
		assert_eq!(blocked.dates.samples.len(), 2);
		let chosen = read_all(
			&opened(&ambiguous, None),
			&marks(),
			Some(DateFormat::MonthDayYear),
			today(),
		)
		.unwrap();
		assert_eq!(chosen.records[0].date.to_string(), "2019-02-07");
	}

	#[test]
	fn the_delimiter_is_checked_against_the_budgets_decimal_mark() {
		let tsv = HEAD.replace(',', "\t") + "CHK\t2026-01-05\tA\t\t\t\t$1.00\t$0.00\n";
		let blocked = read_all(&opened(&tsv, None), &marks(), None, today()).unwrap();
		assert_eq!(
			blocked.blocks,
			[Block::DecimalMark(
				"This file uses a comma as the decimal mark and the budget uses a period."
					.to_owned()
			)]
		);
		let comma_budget = Marks {
			style: NumberStyle::DotComma,
			..marks()
		};
		let csv = format!("{HEAD}CHK,2026-01-05,A,,,,\"1,00\",\"0,00\"\n");
		let blocked = read_all(&opened(&csv, None), &comma_budget, None, today()).unwrap();
		assert_eq!(
			blocked.blocks,
			[Block::DecimalMark(
				"This file uses a period as the decimal mark and the budget uses a comma."
					.to_owned()
			)]
		);
		let tsv_ok = read_all(&opened(&tsv, None), &comma_budget, None, today());
		assert!(tsv_ok.unwrap().blocks.is_empty());
	}

	#[test]
	fn mixed_symbols_refuse_the_whole_file() {
		let text =
			format!("{HEAD}CHK,2026-01-05,A,,,,$1.00,$0.00\nCHK,2026-01-06,A,,,,kr 1.00,$0.00\n");
		let error = read_all(&opened(&text, None), &marks(), None, today()).unwrap_err();
		assert_eq!(
			error.to_string(),
			"This file uses more than one currency symbol ($, kr). Veritas doesn't convert between currencies, so it can't import this file."
		);
	}

	#[test]
	fn a_row_with_a_category_and_no_group_is_read_and_keeps_both_texts() {
		let text = format!(
			"{HEAD}CHK,2026-01-05,A,,Rent,,$1.00,$0.00\nCHK,2026-01-06,A,,Inflow: Ready to Assign,,$0.00,$1.00\n"
		);
		let read = read_all(&opened(&text, None), &marks(), None, today()).unwrap();
		assert!(read.refused.is_empty());
		assert_eq!(read.records.len(), 2);
		assert!(read.records[0].group.is_empty() && read.records[0].category == "Rent");
		assert!(!read.records[0].is_rta());
		assert!(read.records[1].is_rta());
	}

	#[test]
	fn width_and_amount_refusals_name_their_reason() {
		let text = format!(
			"{HEAD}CHK,2026-01-05,A,,,,$1.00\nCHK,2026-01-05,A,,,,-$1.00,\nCHK,2026-01-05,A,,,,abc,\nCHK,2026-01-05,A,,,,,\n,2026-01-05,A,,,,1,\n"
		);
		let read = read_all(&opened(&text, None), &marks(), None, today()).unwrap();
		let reasons: Vec<&str> = read.refused.iter().map(|r| r.reason.as_str()).collect();
		assert_eq!(reasons[0], "it has 7 columns and the header has 8");
		assert_eq!(
			reasons[1],
			"it has a minus sign or parentheses in the outflow or inflow column"
		);
		assert_eq!(reasons[2], "its amount isn't a number");
		assert_eq!(reasons[3], "it has no amount");
		assert_eq!(reasons[4], "it has no account");
	}
}
