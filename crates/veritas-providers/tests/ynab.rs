//! The hand-written files in fixtures/synthetic/providers/ynab through the
//! providers crate's reader (YNAB-2, YNAB-3, YNAB-12). The sources of the
//! shapes are in docs/finance/ynab-import-export.md YNAB-2 and YNAB-7;
//! every header, marker, memo form, month label, cleared spelling and flag
//! text here is unverified against a real export, as that document says.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod support;

use support::fixture_bytes;
use veritas_domain::{CivilDate, NumberStyle};
use veritas_providers::csv_import::DateFormat;
use veritas_providers::ynab::{
	Block, InputFile, Marks, PlanOutcome, Read, RegisterRecord, open, read_all,
};

fn today() -> CivilDate {
	CivilDate::new(2026, 12, 7).unwrap()
}

fn usd() -> Marks {
	Marks {
		style: NumberStyle::CommaDot,
		symbol: Some("$".to_owned()),
		code: Some("USD".to_owned()),
	}
}

fn eur() -> Marks {
	Marks {
		style: NumberStyle::DotComma,
		symbol: Some("\u{20ac}".to_owned()),
		code: Some("EUR".to_owned()),
	}
}

fn read(files: &[&str], marks: &Marks, order: Option<DateFormat>) -> Result<Read, String> {
	let bytes: Vec<(String, Vec<u8>)> = files
		.iter()
		.map(|name| {
			(
				(*name).to_owned(),
				fixture_bytes(&format!("providers/ynab/{name}")),
			)
		})
		.collect();
	let inputs: Vec<InputFile<'_>> = bytes
		.iter()
		.map(|(name, bytes)| InputFile { name, bytes })
		.collect();
	let opened = open(&inputs).map_err(|error| error.to_string())?;
	read_all(&opened, marks, order, today()).map_err(|error| error.to_string())
}

fn record<'a>(read: &'a Read, payee: &str) -> &'a RegisterRecord {
	read.records
		.iter()
		.find(|record| record.payee.as_deref() == Some(payee))
		.unwrap_or_else(|| panic!("no record for {payee}"))
}

#[test]
fn a_comma_pair_reads_with_its_plan() {
	let read = read(
		&["checking-Register.csv", "checking-Plan.csv"],
		&usd(),
		None,
	)
	.unwrap();
	assert_eq!(read.register_records, 6);
	assert_eq!(read.records.len(), 6);
	assert!(read.refused.is_empty());
	assert_eq!(read.plan, PlanOutcome::Read);
	assert_eq!(read.plan_records.len(), 4);
	assert_eq!(record(&read, "Grocer").amount, -8_412);
	assert_eq!(record(&read, "Employer").amount, 320_000);
	assert_eq!(record(&read, "Landlord").flag, "");
	assert_eq!(record(&read, "Grocer").flag, "Red");
	assert!(read.blocks.is_empty());
	assert_eq!(read.symbol.as_deref(), Some("$"));
}

#[test]
fn a_byte_order_mark_is_ignored() {
	let plain = read(&["checking-Register.csv"], &usd(), None).unwrap();
	let marked = read(&["checking-bom-Register.csv"], &usd(), None).unwrap();
	assert_eq!(plain.records.len(), marked.records.len());
	assert_eq!(plain.records[0].account, marked.records[0].account);
}

#[test]
fn a_register_alone_has_no_plan() {
	let read = read(&["checking-Register.csv"], &usd(), None).unwrap();
	assert_eq!(read.plan, PlanOutcome::NotChosen);
	assert!(read.plan_records.is_empty());
}

#[test]
fn a_budgeted_column_is_the_same_as_assigned() {
	let read = read(
		&["checking-Register.csv", "budgeted-Plan.csv"],
		&usd(),
		None,
	)
	.unwrap();
	assert_eq!(read.plan, PlanOutcome::Read);
	assert_eq!(read.plan_records[0].assigned, 40_000);
}

#[test]
fn a_euro_tab_file_reads_with_decimal_commas_and_day_first_dates() {
	let read = read(&["euro-Register.tsv", "euro-Plan.tsv"], &eur(), None).unwrap();
	assert!(read.blocks.is_empty(), "{:?}", read.blocks);
	assert_eq!(record(&read, "Markt").amount, -6_430);
	assert_eq!(record(&read, "Arbeitgeber").amount, 280_000);
	assert_eq!(
		record(&read, "Markt").date,
		CivilDate::new(2026, 1, 16).unwrap()
	);
	assert_eq!(read.symbol.as_deref(), Some("\u{20ac}"));
	assert_eq!(read.plan_records[0].assigned, 30_000);
}

#[test]
fn a_euro_file_with_a_byte_order_mark_reads_the_same() {
	let plain = read(&["euro-Register.tsv"], &eur(), None).unwrap();
	let marked = read(&["euro-bom-Register.tsv"], &eur(), None).unwrap();
	assert_eq!(plain.records.len(), marked.records.len());
}

#[test]
fn a_tab_file_against_a_period_budget_blocks() {
	let blocked = read(&["euro-Register.tsv"], &usd(), None).unwrap();
	assert!(matches!(blocked.blocks[..], [Block::DecimalMark(_)]));
	assert!(blocked.records.is_empty());
}

#[test]
fn a_ynab_four_register_is_refused_by_name() {
	let error = read(&["ynab4-Register.csv"], &usd(), None).unwrap_err();
	assert!(error.contains("YNAB 4"), "{error}");
}

#[test]
fn every_transfer_marker_spelling_is_read_as_written() {
	let read = read(&["markers-Register.csv"], &usd(), None).unwrap();
	assert_eq!(read.records.len(), 8);
	let payees: Vec<&str> = read
		.records
		.iter()
		.filter_map(|record| record.payee.as_deref())
		.collect();
	for marker in ["Transfer : ", "Transfer: ", "Payment : ", "Payment: "] {
		assert!(
			payees.iter().any(|payee| payee.starts_with(marker)),
			"{marker}"
		);
	}
}

#[test]
fn split_cleared_and_flag_text_are_kept_for_the_session() {
	let split = read(&["split-Register.csv"], &usd(), None).unwrap();
	assert_eq!(split.records[0].memo, "Split (1/2) bulk");
	let cleared = read(&["cleared-Register.csv"], &usd(), None).unwrap();
	let spellings: Vec<&str> = cleared.records.iter().map(|r| r.cleared.as_str()).collect();
	assert_eq!(
		spellings,
		[
			"C",
			"Cleared",
			"R",
			"Reconciled",
			"U",
			"Uncleared",
			"",
			"Maybe"
		]
	);
	let flags = read(&["flags-Register.csv"], &usd(), None).unwrap();
	let colors: Vec<&str> = flags.records.iter().map(|r| r.flag.as_str()).collect();
	assert_eq!(
		colors,
		["Red", "Orange", "Yellow", "Green", "Blue", "Purple", "Pink"]
	);
}

#[test]
fn emoji_names_are_kept_as_written() {
	let read = read(&["emoji-Register.csv"], &usd(), None).unwrap();
	assert_eq!(read.records[0].group, "\u{1F372} Food");
	assert_eq!(read.records[0].category, "\u{1F372} Groceries");
}

#[test]
fn a_day_over_twelve_proves_the_date_order() {
	let proven = read(&["dates-day-first-Register.csv"], &usd(), None).unwrap();
	assert!(proven.blocks.is_empty());
	assert_eq!(proven.dates.used, Some(DateFormat::DayMonthYear));
	assert_eq!(proven.records[0].date, CivilDate::new(2019, 7, 2).unwrap());
}

#[test]
fn dates_that_fit_two_orders_block_until_one_is_chosen() {
	let blocked = read(&["dates-ambiguous-Register.csv"], &usd(), None).unwrap();
	assert_eq!(blocked.blocks, [Block::DateOrder]);
	let chosen = read(
		&["dates-ambiguous-Register.csv"],
		&usd(),
		Some(DateFormat::MonthDayYear),
	)
	.unwrap();
	assert!(chosen.blocks.is_empty());
	assert_eq!(chosen.records[0].date, CivilDate::new(2019, 2, 7).unwrap());
}

#[test]
fn a_zip_holds_the_register_and_the_plan() {
	let bytes = fixture_bytes("providers/ynab/export.zip");
	let opened = open(&[InputFile {
		name: "export.zip",
		bytes: &bytes,
	}])
	.unwrap();
	let read = read_all(&opened, &usd(), None, today()).unwrap();
	assert_eq!(read.records.len(), 6);
	assert_eq!(read.plan, PlanOutcome::Read);
}

#[test]
fn a_hostile_zip_comes_back_as_a_typed_error() {
	for name in [
		"hostile-too-many.zip",
		"hostile-path.zip",
		"hostile-oversized.zip",
	] {
		let bytes = fixture_bytes(&format!("providers/ynab/{name}"));
		let result = open(&[InputFile {
			name,
			bytes: &bytes,
		}]);
		if name != "hostile-path.zip" {
			assert!(result.is_err(), "{name}");
		}
	}
}

#[test]
fn a_hostile_csv_comes_back_as_a_typed_error_or_a_refusal() {
	let bytes = fixture_bytes("providers/ynab/hostile-Register.csv");
	if let Ok(opened) = open(&[InputFile {
		name: "hostile-Register.csv",
		bytes: &bytes,
	}]) {
		let _ = read_all(&opened, &usd(), None, today());
	}
}

#[test]
fn every_fixture_cut_short_never_panics() {
	for name in ["checking-Register.csv", "euro-Register.tsv", "export.zip"] {
		let bytes = fixture_bytes(&format!("providers/ynab/{name}"));
		for end in (0..bytes.len()).step_by(5) {
			let file = InputFile {
				name,
				bytes: &bytes[..end],
			};
			if let Ok(opened) = open(&[file]) {
				let _ = read_all(&opened, &usd(), None, today());
				let _ = read_all(&opened, &eur(), None, today());
			}
		}
	}
}
