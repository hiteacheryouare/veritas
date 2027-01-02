//! docs/finance/csv-import.md CSV-2 to CSV-9 and CSV-12 through the mapper,
//! on the hand-written files in fixtures/synthetic/providers/csv.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod support;

use support::fixture_bytes;
use veritas_domain::CivilDate;
use veritas_providers::csv_import::{
	self, Analysis, DateFormat, DateProof, Delimiter, MapperInput, MapperPreview, Mapping, Notice,
	Options, Preset, Role, TagSeparator, analyze,
};
use veritas_providers::{DecimalMark, ImportError, LossKind};

fn today() -> CivilDate {
	CivilDate::new(2026, 12, 7).unwrap()
}

fn options() -> Options {
	Options {
		today: today(),
		tag_excluded: true,
	}
}

fn csv(name: &str) -> Vec<u8> {
	fixture_bytes(&format!("providers/csv/{name}"))
}

fn preview_of(bytes: &[u8], mapping: Option<Mapping>) -> MapperPreview {
	csv_import::preview(MapperInput {
		bytes,
		mapping,
		saved: &[],
		expected: None,
		target_account: None,
		options: options(),
	})
	.unwrap()
}

fn mapping(roles: &[Option<Role>], format: DateFormat) -> Mapping {
	Mapping {
		delimiter: Some(Delimiter::Comma),
		roles: roles.to_vec(),
		date_format: Some(format),
		..Mapping::default()
	}
}

fn analysis(bytes: &[u8], mapping: &Mapping) -> Analysis {
	let file = csv_import::open(bytes, mapping).unwrap();
	analyze(&file, mapping, &options()).unwrap()
}

fn amounts(analysis: &Analysis) -> Vec<i64> {
	analysis.rows().map(|row| row.amount).collect()
}

fn reasons(analysis: &Analysis) -> Vec<String> {
	analysis.refusals().map(|r| r.reason.clone()).collect()
}

#[test]
fn csv_2_1_encodings() {
	for name in ["bank-utf8-bom-crlf.csv", "bank-windows-1252.csv"] {
		let shown = preview_of(&csv(name), None);
		assert_eq!(shown.columns[0], "Date", "{name}");
		assert_eq!(shown.records, if name.contains("bom") { 2 } else { 1 });
	}
	let cafe = preview_of(&csv("bank-windows-1252.csv"), None);
	assert_eq!(cafe.sample_cells[0][1], "Caf\u{e9} du Monde");
	let noir = preview_of(&csv("bank-utf8-bom-crlf.csv"), None);
	assert_eq!(noir.sample_cells[0][1], "Caf\u{e9} Noir");
	assert_eq!(
		noir.columns[0], "Date",
		"the byte order mark is not part of the first cell"
	);
	let refused = csv_import::preview(MapperInput {
		bytes: &csv("utf16.csv"),
		mapping: None,
		saved: &[],
		expected: None,
		target_account: None,
		options: options(),
	})
	.unwrap_err();
	assert_eq!(
		refused.to_string(),
		"This file is UTF-16, so save it as CSV UTF-8 and try again."
	);
}

#[test]
fn a_csv_that_reads_like_an_ofx_header_is_still_a_csv() {
	let shown = preview_of(&csv("ofxheader-is-csv.csv"), None);
	assert_eq!(shown.columns, ["OFXHEADER:100", "Description", "Amount"]);
	let mut declared =
		b"OFXHEADER:100,Description,Amount\nENCODING:USASCII,CHARSET:932,x\n".to_vec();
	declared.extend_from_slice(b"2026-01-02,\xe9,-1.00\n");
	let shown = preview_of(&declared, None);
	assert_eq!(
		shown.sample_cells[1][1], "\u{e9}",
		"a cell never changes the decoding"
	);
}

#[test]
fn an_unclosed_quote_refuses_the_file_and_names_the_record() {
	let error = csv_import::preview(MapperInput {
		bytes: &csv("unclosed-quote.csv"),
		mapping: None,
		saved: &[],
		expected: None,
		target_account: None,
		options: options(),
	})
	.unwrap_err();
	assert!(matches!(error, ImportError::Malformed(_)));
	assert!(error.to_string().contains("row 3"), "{error}");
}

#[test]
fn quoted_newlines_and_wrong_widths() {
	let quoted = preview_of(&csv("quoted-newline.csv"), None);
	assert_eq!(quoted.records, 2);
	assert_eq!(quoted.sample_cells[0][1], "Dinner\nwith, comma \"quoted\"");
	let roles = [Some(Role::Date), Some(Role::Payee), Some(Role::Amount)];
	let found = analysis(
		&csv("wrong-width.csv"),
		&mapping(&roles, DateFormat::YearMonthDay),
	);
	assert_eq!(amounts(&found), [-1200, -300]);
	assert_eq!(
		reasons(&found),
		[
			"it has 2 columns and the header has 3",
			"it has 4 columns and the header has 3"
		]
	);
}

#[test]
fn preamble_and_totals_lines_are_skipped_by_lines_and_records() {
	let roles = [Some(Role::Date), Some(Role::Payee), Some(Role::Amount)];
	let mut set = mapping(&roles, DateFormat::YearMonthDay);
	set.skip_first = 2;
	set.skip_last = 1;
	let found = analysis(&csv("preamble.csv"), &set);
	assert_eq!(amounts(&found), [-1200, -3000]);
	assert!(reasons(&found).is_empty());
}

#[test]
fn csv_2_2_the_delimiter_is_proposed_and_saved_in_the_mapping() {
	let shown = preview_of(&csv("decimal-comma-semicolon.csv"), None);
	assert_eq!(shown.mapping.delimiter, Some(Delimiter::Semicolon));
	let tie = preview_of(b"a,b;c\n1,2;3\n", None);
	assert!(tie.needs_delimiter);
	assert_eq!(tie.raw_lines, ["a,b;c", "1,2;3"]);
}

#[test]
fn csv_e1_date_ambiguity_blocks_until_the_user_chooses() {
	let shown = preview_of(&csv("dates-ambiguous.csv"), None);
	assert_eq!(shown.mapping.date_format, None);
	let mut set = shown.mapping.clone();
	set.roles = vec![Some(Role::Date), Some(Role::Payee), Some(Role::Amount)];
	let shown = preview_of(&csv("dates-ambiguous.csv"), Some(set.clone()));
	assert_eq!(
		shown.date.proof,
		Some(DateProof::Ambiguous(vec![
			DateFormat::MonthDayYear,
			DateFormat::DayMonthYear
		]))
	);
	assert!(
		shown.analysis.is_none(),
		"nothing is analyzed until a format is chosen"
	);
	assert_eq!(shown.date.samples[0].text, "01/02/2026");
	let readings: Vec<String> = shown.date.samples[0]
		.readings
		.iter()
		.map(|(_, date)| date.to_string())
		.collect();
	assert_eq!(readings, ["2026-01-02", "2026-02-01"]);
	set.date_format = Some(DateFormat::MonthDayYear);
	let chosen = preview_of(&csv("dates-ambiguous.csv"), Some(set));
	assert_eq!(chosen.sample[0].date.to_string(), "2026-01-02");

	let mut set = Mapping {
		delimiter: Some(Delimiter::Comma),
		roles: vec![Some(Role::Date), Some(Role::Payee), Some(Role::Amount)],
		..Mapping::default()
	};
	let proven = preview_of(&csv("dates-day-first-proven.csv"), Some(set.clone()));
	assert_eq!(
		proven.date.proof,
		Some(DateProof::Proven(DateFormat::DayMonthYear))
	);
	assert_eq!(proven.mapping.date_format, Some(DateFormat::DayMonthYear));

	set.date_format = Some(DateFormat::MonthDayYear);
	let saved = analysis(&csv("dates-day-first-proven.csv"), &set);
	assert_eq!(saved.refusals().count(), 1);
	let plan_lines = veritas_providers::csv_import::stage::file_losses(
		&saved,
		set.date_format,
		true,
		&|minor| minor.to_string(),
	);
	let texts: Vec<&str> = plan_lines.iter().map(|l| l.message.as_str()).collect();
	assert_eq!(texts[0], "1 row couldn't be read and left out.");
	assert_eq!(
		texts[1],
		"1 row doesn't match the date format M D Y. Change the format if this file uses another."
	);
}

#[test]
fn csv_e2_debit_and_credit_refusals() {
	let set = mapping(
		&[
			Some(Role::Date),
			Some(Role::Payee),
			Some(Role::Debit),
			Some(Role::Credit),
		],
		DateFormat::YearMonthDay,
	);
	let found = analysis(&csv("debit-credit.csv"), &set);
	assert_eq!(amounts(&found), [-4599, 125000]);
	assert_eq!(
		reasons(&found),
		[
			"it has both a debit and a credit",
			"it has no amount",
			"a negative amount in a debit or credit column"
		]
	);
	let zero = b"Date,P,Debit,Credit\n2026-01-02,a,5.00,0.00\n2026-01-03,b,0.00,0.00\n2026-01-04,c,,2.00\n";
	let found = analysis(zero, &set);
	assert_eq!(amounts(&found), [-500, 0, 200]);
}

#[test]
fn csv_e3_decimal_marks_and_the_choose_the_mark_line() {
	let roles = [Some(Role::Date), Some(Role::Payee), Some(Role::Amount)];
	let mut set = mapping(&roles, DateFormat::YearMonthDay);
	set.delimiter = Some(Delimiter::Semicolon);
	let found = analysis(&csv("decimal-comma-semicolon.csv"), &set);
	assert_eq!(amounts(&found), [-123456, -450, 250000]);
	let ambiguous = b"Date,P,Amount\n2026-01-02,a,\"1,234\"\n2026-01-03,b,5.00\n";
	let mut set = mapping(&roles, DateFormat::YearMonthDay);
	let found = analysis(ambiguous, &set);
	assert_eq!(reasons(&found), ["its amount could be read two ways"]);
	let lines = csv_import::stage::file_losses(&found, set.date_format, true, &|m| m.to_string());
	assert!(lines.iter().any(|l| l.kind == LossKind::ChooseDecimalMark
		&& l.message == "Choose the decimal mark to read these."));
	set.decimal_mark = DecimalMark::Point;
	assert_eq!(amounts(&analysis(ambiguous, &set)), [123400, 500]);
}

#[test]
fn csv_e4_the_sign_switch_and_its_notice() {
	let bytes = b"Date,P,Amount\n2026-01-02,a,45.99\n2026-01-03,b,12.00\n2026-01-04,c,-100.00\n";
	let roles = [Some(Role::Date), Some(Role::Payee), Some(Role::Amount)];
	let mut set = mapping(&roles, DateFormat::YearMonthDay);
	let as_given = analysis(bytes, &set);
	assert_eq!(as_given.totals(), (5799, 10000));
	assert!(!as_given.all_one_sign());
	set.reverse_signs = true;
	let reversed = analysis(bytes, &set);
	assert_eq!(amounts(&reversed), [-4599, -1200, 10000]);
	assert_eq!(reversed.totals(), (10000, 5799));
	let positive = b"Date,P,Amount\n2026-01-02,a,45.99\n2026-01-03,b,0.00\n";
	set.reverse_signs = false;
	let shown = preview_of(positive, Some(set.clone()));
	assert_eq!(shown.notices, [Notice::AllOneSign]);
	let zero = b"Date,P,Amount\n2026-01-02,a,-0.00\n";
	assert_eq!(amounts(&analysis(zero, &set)), [0]);
}

fn balance_file(rows: &[(&str, &str, &str)]) -> Vec<u8> {
	let mut text = String::from("Date,P,Amount,Balance\n");
	for (date, amount, balance) in rows {
		text.push_str(&format!("{date},x,{amount},{balance}\n"));
	}
	text.into_bytes()
}

fn balance_mapping(reverse: bool) -> Mapping {
	Mapping {
		reverse_signs: reverse,
		..mapping(
			&[
				Some(Role::Date),
				Some(Role::Payee),
				Some(Role::Amount),
				Some(Role::Balance),
			],
			DateFormat::YearMonthDay,
		)
	}
}

#[test]
fn csv_e5_the_balance_column() {
	let ascending = balance_file(&[
		("2026-01-02", "-25.00", "975.00"),
		("2026-01-05", "-10.00", "965.00"),
		("2026-01-10", "30.00", "995.00"),
	]);
	let found = analysis(&ascending, &balance_mapping(false)).balance();
	assert_eq!((found.checked, found.disagreeing), (2, 0));
	let offered = found.offered.unwrap();
	assert_eq!(offered.amount.minor(), 99500);
	assert_eq!(offered.as_of.unwrap().to_string(), "2026-01-10");

	let off = balance_file(&[
		("2026-01-02", "-25.00", "975.00"),
		("2026-01-05", "-10.00", "965.00"),
		("2026-01-10", "30.00", "990.00"),
	]);
	let found = analysis(&off, &balance_mapping(false)).balance();
	assert_eq!((found.checked, found.disagreeing), (2, 1));
	assert!(found.offered.is_none());
	let lines = csv_import::stage::file_losses(
		&analysis(&off, &balance_mapping(false)),
		Some(DateFormat::YearMonthDay),
		true,
		&|m| m.to_string(),
	);
	assert!(lines.iter().any(|l| l.message
		== "The balance column doesn't agree with the amounts on 1 pair of rows, so we don't offer it as the statement balance."));

	let reversed = balance_file(&[
		("2026-01-02", "25.00", "975.00"),
		("2026-01-05", "10.00", "965.00"),
		("2026-01-10", "-30.00", "995.00"),
	]);
	let shown = preview_of(&reversed, Some(balance_mapping(false)));
	assert_eq!(shown.notices, [Notice::BalanceSuggestsReversed]);
	assert!(shown.balance.unwrap().offered.is_none());
	let shown = preview_of(&reversed, Some(balance_mapping(true)));
	assert!(shown.notices.is_empty(), "no advice once the switch is on");
	assert_eq!(
		shown.balance.unwrap().offered.unwrap().amount.minor(),
		99500
	);
	assert_eq!(
		shown.sample.iter().map(|r| r.amount).collect::<Vec<_>>(),
		[-2500, -1000, 3000]
	);
	assert_eq!(
		shown.sample.iter().map(|r| r.balance).collect::<Vec<_>>(),
		[Some(97500), Some(96500), Some(99500)],
		"the balance cells were never negated"
	);

	let newest_first = balance_file(&[
		("2026-01-10", "30.00", "995.00"),
		("2026-01-05", "-10.00", "965.00"),
		("2026-01-02", "-25.00", "975.00"),
	]);
	let found = analysis(&newest_first, &balance_mapping(false)).balance();
	assert_eq!((found.checked, found.disagreeing), (2, 0));
	let offered = found.offered.unwrap();
	assert_eq!(offered.amount.minor(), 99500);
	assert_eq!(offered.as_of.unwrap().to_string(), "2026-01-10");
}

#[test]
fn zero_checked_pairs_never_fire_the_reversed_signs_notice() {
	let single = balance_file(&[("2026-01-02", "25.00", "975.00")]);
	let shown = preview_of(&single, Some(balance_mapping(false)));
	assert!(!shown.notices.contains(&Notice::BalanceSuggestsReversed));
	let found = shown.balance.unwrap();
	assert_eq!(found.checked, 0);
	assert!(!found.suggests_reversed);
	assert_eq!(found.offered.unwrap().amount.minor(), 97500);

	let mixed_dates = balance_file(&[
		("2026-01-05", "25.00", "100.00"),
		("2026-01-02", "10.00", "200.00"),
		("2026-01-09", "-30.00", "300.00"),
	]);
	let shown = preview_of(&mixed_dates, Some(balance_mapping(false)));
	assert_eq!(shown.balance.as_ref().unwrap().checked, 0);
	assert!(!shown.notices.contains(&Notice::BalanceSuggestsReversed));
	assert!(shown.balance.unwrap().offered.is_none());

	let same_day = balance_file(&[
		("2026-01-05", "25.00", "100.00"),
		("2026-01-05", "10.00", "110.00"),
	]);
	let shown = preview_of(&same_day, Some(balance_mapping(false)));
	assert!(!shown.notices.contains(&Notice::BalanceSuggestsReversed));
	assert!(shown.balance.unwrap().offered.is_none());

	let unreadable_between = b"Date,P,Amount,Balance\n2026-01-02,a,25.00,975.00\n2026-01-03,b,oops,0\n2026-01-05,c,10.00,985.00\n";
	let found = analysis(unreadable_between, &balance_mapping(false)).balance();
	assert_eq!(found.checked, 0, "a refused row breaks the pair");
	assert_eq!(found.offered.unwrap().amount.minor(), 98500);
}

#[test]
fn a_balance_cell_that_isnt_an_amount_is_dropped_without_refusing_its_row() {
	let bytes = b"Date,P,Amount,Balance\n2026-01-02,a,25.00,n/a\n";
	let found = analysis(bytes, &balance_mapping(false));
	assert_eq!(found.rows().count(), 1);
	assert!(found.refusals().next().is_none());
	assert!(found.balance().offered.is_none());
}

#[test]
fn csv_e10_tags_land_in_the_notes() {
	let bytes = b"Date,P,Amount,Memo,Tags\n2026-01-02,Cafe,-1.00,Dinner,\"Trip, Work Lunch, #tax, a#b,\"\n2026-01-03,Cafe,-1.00,,x\n";
	let roles = [
		Some(Role::Date),
		Some(Role::Payee),
		Some(Role::Amount),
		Some(Role::Memo),
		Some(Role::Tags),
	];
	let set = mapping(&roles, DateFormat::YearMonthDay);
	let found = analysis(bytes, &set);
	let notes: Vec<_> = found.rows().map(|r| r.notes.clone()).collect();
	assert_eq!(
		notes,
		[
			Some("Dinner #Trip #Work-Lunch #tax".to_owned()),
			Some("#x".to_owned())
		]
	);
	assert_eq!((found.tag_changed, found.tag_dropped), (1, 1));
	let mut whole = set;
	whole.tag_separator = TagSeparator::Whole;
	let found = analysis(bytes, &whole);
	assert_eq!(
		found.rows().next().unwrap().notes.as_deref(),
		Some("Dinner")
	);
	assert_eq!(found.tag_dropped, 1);
}

#[test]
fn memo_is_the_payee_only_when_nothing_else_names_one() {
	let bytes = b"Date,P,Amount,Memo,Orig\n2026-01-02,,-1.00,Gym fee,\n2026-01-03,,-1.00,Note,ORIG TEXT\n2026-01-04,Shop,-1.00,Note,ORIG\n";
	let roles = [
		Some(Role::Date),
		Some(Role::Payee),
		Some(Role::Amount),
		Some(Role::Memo),
		Some(Role::OriginalPayee),
	];
	let found = analysis(bytes, &mapping(&roles, DateFormat::YearMonthDay));
	let rows: Vec<_> = found.rows().collect();
	assert_eq!(rows[0].payee.as_deref(), Some("Gym fee"));
	assert_eq!(rows[0].notes, None);
	assert_eq!(rows[1].payee.as_deref(), Some("ORIG TEXT"));
	assert_eq!(rows[1].notes.as_deref(), Some("Note"));
	assert_eq!(rows[2].payee.as_deref(), Some("Shop"));
	assert_eq!(rows[2].imported_payee.as_deref(), Some("ORIG"));
}

#[test]
fn text_that_looks_like_a_formula_is_only_text() {
	let roles = [Some(Role::Date), Some(Role::Payee), Some(Role::Amount)];
	let found = analysis(
		&csv("hostile.csv"),
		&mapping(&roles, DateFormat::YearMonthDay),
	);
	assert_eq!(found.rows().count(), 0);
	assert_eq!(found.refusals().count(), 4);
	let text = b"Date,P,Amount\n2026-01-02,=1+1,-2.00\n2026-01-03,@x,-3.00\n";
	let found = analysis(text, &mapping(&roles, DateFormat::YearMonthDay));
	let payees: Vec<_> = found.rows().map(|r| r.payee.clone()).collect();
	assert_eq!(payees, [Some("=1+1".to_owned()), Some("@x".to_owned())]);
}

#[test]
fn csv_9_presets_are_detected_and_prefilled() {
	let mint = preview_of(&csv("mint.csv"), None);
	assert_eq!(mint.preset, Some(Preset::Mint));
	assert_eq!(mint.mapping.date_format, Some(DateFormat::MonthDayYear));
	assert!(mint.problems.is_empty());
	assert!(!mint.mapping.reverse_signs);
	let monarch = preview_of(&csv("monarch.csv"), None);
	assert_eq!(monarch.preset, Some(Preset::Monarch));
	assert_eq!(monarch.mapping.date_format, Some(DateFormat::YearMonthDay));
	let copilot = preview_of(&csv("copilot.csv"), None);
	assert_eq!(copilot.preset, Some(Preset::Copilot));
	assert!(
		copilot.mapping.reverse_signs,
		"Copilot shows spending as positive"
	);
	let wrong = csv_import::preview(MapperInput {
		bytes: &csv("monarch.csv"),
		mapping: None,
		saved: &[],
		expected: Some(Preset::Copilot),
		target_account: None,
		options: options(),
	})
	.unwrap();
	assert_eq!(wrong.expected_mismatch, Some(Some(Preset::Monarch)));
}

const YNAB_HEADER: &str = "\"Account\",\"Flag\",\"Date\",\"Payee\",\"Category Group/Category\",\"Category Group\",\"Category\",\"Memo\",\"Outflow\",\"Inflow\",\"Cleared\"";

fn ynab_register(rows: &[&str]) -> Vec<u8> {
	let mut text = String::from(YNAB_HEADER);
	for row in rows {
		text.push('\n');
		text.push_str(row);
	}
	text.push('\n');
	text.into_bytes()
}

#[test]
fn csv_9_7_a_ynab_register_is_proposed_the_ynab_preset() {
	let file = ynab_register(&[
		"\"Checking\",\"\",\"01/15/2026\",\"Employer\",\"Inflow: Ready to Assign\",\"Inflow\",\"Ready to Assign\",\"January pay\",\"$0.00\",\"$3,200.00\",\"Cleared\"",
		"\"Checking\",\"Red\",\"01/16/2026\",\"Grocer\",\"Everyday: Groceries\",\"Everyday\",\"Groceries\",\"Weekly shop\",\"$84.12\",\"$0.00\",\"Cleared\"",
	]);
	let shown = preview_of(&file, None);
	assert_eq!(shown.preset, Some(Preset::Ynab));
	assert_eq!(shown.proposal, csv_import::Proposal::Preset(Preset::Ynab));
	assert_eq!(
		shown.mapping.roles,
		[
			Some(Role::Account),
			None,
			Some(Role::Date),
			Some(Role::Payee),
			None,
			None,
			Some(Role::Category),
			Some(Role::Memo),
			Some(Role::Debit),
			Some(Role::Credit),
			None,
		]
	);
	assert!(!shown.mapping.reverse_signs);
	assert_eq!(shown.mapping.date_format, Some(DateFormat::MonthDayYear));
	assert!(shown.problems.is_empty());
}

#[test]
fn csv_9_7_a_ynab_register_previews_outflow_as_money_out_and_inflow_as_money_in() {
	let file = ynab_register(&[
		"\"Checking\",\"\",\"01/15/2026\",\"Employer\",\"Inflow: Ready to Assign\",\"Inflow\",\"Ready to Assign\",\"January pay\",\"$0.00\",\"$3,200.00\",\"Cleared\"",
		"\"Checking\",\"Red\",\"01/16/2026\",\"Grocer\",\"Everyday: Groceries\",\"Everyday\",\"Groceries\",\"Weekly shop\",\"$84.12\",\"$0.00\",\"Cleared\"",
	]);
	let found = preview_of(&file, None).analysis.unwrap();
	assert_eq!(amounts(&found), [320000, -8412]);
	assert_eq!(found.totals(), (320000, 8412));
	let rows: Vec<_> = found.rows().collect();
	assert_eq!(rows[0].payee.as_deref(), Some("Employer"));
	assert_eq!(rows[0].notes.as_deref(), Some("January pay"));
	assert_eq!(rows[1].category.as_deref(), Some("Groceries"));
	assert_eq!(found.accounts.len(), 1);
	assert_eq!(found.accounts[0].name, "Checking");
}

#[test]
fn csv_9_7_every_ynab_register_fixture_is_ynab_and_the_ynab_4_one_is_not() {
	let folder = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
		.join("../../fixtures/synthetic/providers/ynab");
	let mut seen = 0;
	for entry in std::fs::read_dir(folder).unwrap() {
		let path = entry.unwrap().path();
		let name = path.file_name().unwrap().to_string_lossy().into_owned();
		if !name.contains("Register") || name.starts_with("hostile") {
			continue;
		}
		let shown = preview_of(&std::fs::read(&path).unwrap(), None);
		let want = (name != "ynab4-Register.csv").then_some(Preset::Ynab);
		assert_eq!(
			shown.preset, want,
			"{name}: YNAB-2.4 and YNAB-2.5 (parse-ynab-export, beancount.io, unverified, read 2026-12-07)"
		);
		seen += 1;
	}
	assert!(seen >= 10, "{seen} register fixtures");
}

#[test]
fn csv_9_7_the_ynab_4_register_gets_the_generic_proposal_and_no_notice() {
	let file = std::fs::read(
		std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
			.join("../../fixtures/synthetic/providers/ynab/ynab4-Register.csv"),
	)
	.unwrap();
	let shown = preview_of(&file, None);
	assert_eq!(shown.preset, None);
	assert_eq!(shown.proposal, csv_import::Proposal::Generic);
	assert!(!shown.notices.contains(&Notice::YnabRegister));
	assert!(shown.mapping.roles.contains(&Some(Role::Debit)));
	assert!(shown.mapping.roles.contains(&Some(Role::Credit)));
}

#[test]
fn csv_9_7_a_transfer_marker_counts_only_when_it_names_another_account_of_the_file() {
	let file = ynab_register(&[
		"\"Checking\",\"\",\"2026-01-20\",\"Transfer : Savings\",\"\",\"\",\"\",\"\",\"$30.00\",\"$0.00\",\"\"",
		"\"Savings\",\"\",\"2026-01-20\",\"Transfer : Checking\",\"\",\"\",\"\",\"\",\"$0.00\",\"$30.00\",\"\"",
		"\"Checking\",\"\",\"2026-01-21\",\"Payment: Rent\",\"\",\"\",\"\",\"\",\"$10.00\",\"$0.00\",\"\"",
		"\"Checking\",\"\",\"2026-01-22\",\"Transfer : Checking\",\"\",\"\",\"\",\"\",\"$5.00\",\"$0.00\",\"\"",
	]);
	let found = preview_of(&file, None).analysis.unwrap();
	let marked: Vec<_> = found.rows().map(|row| row.marked_transfer).collect();
	assert_eq!(
		marked,
		[true, true, false, false],
		"YNAB-7.4: the rest of the payee must be another account of the file; Rent is none and Checking is its own"
	);
}

#[test]
fn csv_9_7_a_bank_files_payment_payee_is_never_a_transfer_marker() {
	let file = b"Date,Payee,Amount\n2026-01-02,Payment: Thank you,-12.00\n2026-01-03,Transfer : Savings,5.00\n";
	let roles = [Some(Role::Date), Some(Role::Payee), Some(Role::Amount)];
	let found = analysis(file, &mapping(&roles, DateFormat::YearMonthDay));
	assert!(found.rows().all(|row| !row.marked_transfer));
	let lines = csv_import::stage::file_losses(&found, None, true, &|minor| minor.to_string());
	assert!(
		lines
			.iter()
			.all(|line| line.kind != veritas_providers::LossKind::MarkedTransfers),
		"no CL11 without the YNAB preset"
	);
}

#[test]
fn csv_9_7_a_ynab_register_says_so_even_before_the_mapper_can_continue() {
	let unresolved = ynab_register(&[
		"\"Checking\",\"\",\"15/15/2026\",\"Grocer\",\"\",\"\",\"\",\"\",\"$1.00\",\"$0.00\",\"\"",
	]);
	let shown = preview_of(&unresolved, None);
	assert!(shown.analysis.is_none());
	assert_eq!(shown.notices, [Notice::YnabRegister]);
	let mint = preview_of(&csv("mint.csv"), None);
	assert!(!mint.notices.contains(&Notice::YnabRegister));
}

#[test]
fn csv_9_7_a_register_without_the_combined_category_column_is_still_ynab() {
	let file = b"Account,Date,Payee,Category Group,Category,Memo,Outflow,Inflow\nChecking,2026-01-15,Grocer,Everyday,Groceries,,12.00,0.00\n";
	let shown = preview_of(file, None);
	assert_eq!(shown.preset, Some(Preset::Ynab));
	assert_eq!(amounts(&shown.analysis.unwrap()), [-1200]);
}

#[test]
fn csv_9_7_a_ynab_file_whose_dates_fit_no_order_waits_for_the_user() {
	let file = ynab_register(&[
		"\"Checking\",\"\",\"15/15/2026\",\"Grocer\",\"\",\"\",\"\",\"\",\"$1.00\",\"$0.00\",\"\"",
	]);
	let shown = preview_of(&file, None);
	assert_eq!(shown.preset, Some(Preset::Ynab));
	assert_eq!(shown.date.proof, Some(DateProof::NoneFit));
	assert_eq!(shown.mapping.date_format, None);
	assert!(shown.analysis.is_none(), "the mapper cannot continue");
}

#[test]
fn csv_9_7_the_register_header_without_an_account_column_is_proposed_by_header() {
	let file = b"Date,Payee,Memo,Outflow,Inflow\n2026-01-15,Grocer,Shop,12.00,0.00\n";
	let shown = preview_of(file, None);
	assert_eq!(shown.preset, None);
	assert_eq!(shown.proposal, csv_import::Proposal::Generic);
	assert_eq!(
		shown.mapping.roles,
		[
			Some(Role::Date),
			Some(Role::Payee),
			Some(Role::Memo),
			Some(Role::Debit),
			Some(Role::Credit),
		]
	);
}

#[test]
fn csv_e13_mint_signs() {
	let shown = preview_of(&csv("mint.csv"), None);
	let found = shown.analysis.unwrap();
	assert_eq!(amounts(&found), [-450, 250000, -10000, 10000]);
	assert_eq!(found.refusals().count(), 1);
	assert_eq!(
		reasons(&found),
		["its type isn't debit or credit"],
		"type refund is refused"
	);
	let spaced = b"Date,Description,Original Description,Amount,Transaction Type,Category,Account Name,Labels,Notes\n8/1/2026,A,A,45.99,Debit ,,X,,\n8/1/2026,A,A,-45.99,debit,,X,,\n";
	let found = preview_of(spaced, None).analysis.unwrap();
	assert_eq!(amounts(&found), [-4599]);
	assert_eq!(
		reasons(&found),
		["a negative amount where the type gives the direction"]
	);
	let tags: Vec<_> = preview_of(&csv("mint.csv"), None)
		.analysis
		.unwrap()
		.rows()
		.map(|r| r.notes.clone())
		.collect();
	assert_eq!(tags[0].as_deref(), Some("Latte #Trip-Work-Lunch"));
}

#[test]
fn monarch_id_and_repeated_ids_and_owner() {
	let found = preview_of(&csv("monarch.csv"), None).analysis.unwrap();
	let ids: Vec<_> = found.rows().map(|r| r.id.clone()).collect();
	assert_eq!(
		ids,
		[
			Some("m-1".to_owned()),
			Some("m-2".to_owned()),
			Some("m-2".to_owned())
		]
	);
	assert_eq!(found.rows().filter(|r| r.owner).count(), 3);
	assert_eq!(found.accounts.len(), 1);
	let notes = found.rows().next().unwrap().notes.clone();
	assert_eq!(notes.as_deref(), Some("Latte #Trip #Work-Lunch"));
}

#[test]
fn csv_e15_copilot_excluded_recurring_pending_and_transfers() {
	let shown = preview_of(&csv("copilot.csv"), None);
	let found = shown.analysis.unwrap();
	assert_eq!(found.pending(), 1);
	assert_eq!(found.accounts.len(), 2);
	assert_eq!(found.accounts[0].label(), "Checking …1111");
	let rows: Vec<_> = found.rows().collect();
	assert_eq!(rows.iter().filter(|r| r.marked_transfer).count(), 2);
	assert_eq!(rows.iter().filter(|r| r.excluded).count(), 3);
	assert_eq!(rows.iter().filter(|r| r.recurring).count(), 2);
	assert_eq!(rows[0].amount, -30000, "spending is positive in the file");
	assert_eq!(rows[1].amount, 30000);
	let excluded_notes: Vec<_> = rows
		.iter()
		.filter(|r| r.excluded)
		.map(|r| r.notes.clone())
		.collect();
	assert!(
		excluded_notes
			.iter()
			.all(|n| n.as_deref() == Some("#excluded"))
	);
	let lines =
		csv_import::stage::file_losses(&found, Some(DateFormat::YearMonthDay), true, &|m| {
			format!("${}.{:02}", m / 100, m % 100)
		});
	let text = |kind| {
		lines
			.iter()
			.find(|l| l.kind == kind)
			.map(|l| l.message.clone())
	};
	assert_eq!(
		text(LossKind::ExcludedMarked).as_deref(),
		Some(
			"3 rows were marked excluded, with $35.00 going out. They're imported with the tag #excluded."
		)
	);
	assert_eq!(
		text(LossKind::RecurringMarked).as_deref(),
		Some("2 rows were marked as recurring. The marker wasn't kept.")
	);
	assert_eq!(
		text(LossKind::PendingLeftOut).as_deref(),
		Some("1 pending transaction was left out.")
	);
	assert_eq!(
		text(LossKind::MarkedTransfers).as_deref(),
		Some(
			"2 rows are marked as transfers in the file. They're imported without links to their other sides. After the import, you can link each pair with Mark as Move Money."
		)
	);
	let untagged =
		csv_import::stage::file_losses(&found, Some(DateFormat::YearMonthDay), false, &|m| {
			format!("${}.{:02}", m / 100, m % 100)
		});
	assert!(untagged.iter().any(|l| l.message
		== "3 rows were marked excluded, with $35.00 going out. They're imported like any other transaction."));
}

#[test]
fn csv_e8_categories_are_lines_with_counts_and_totals() {
	let shown = preview_of(&csv("mint.csv"), None);
	let lines = shown.analysis.unwrap().category_lines();
	let dining = lines.iter().find(|l| l.text == "Dining").unwrap();
	assert_eq!(
		(dining.rows, dining.money_in, dining.money_out),
		(1, 0, 450)
	);
	let transfer = lines.iter().find(|l| l.text == "Transfer").unwrap();
	assert_eq!(
		(transfer.rows, transfer.money_in, transfer.money_out),
		(2, 10000, 10000)
	);
	assert!(
		lines.iter().all(|l| l.text != "Shopping"),
		"a refused row lists nothing"
	);
}

#[test]
fn a_category_column_that_is_not_mapped_is_only_a_hint() {
	let bytes = b"Date,P,Amount,Category\n2026-01-02,a,-1.00,Dining\n2026-01-03,b,-2.00,\n";
	let roles = [
		Some(Role::Date),
		Some(Role::Payee),
		Some(Role::Amount),
		None,
	];
	let found = analysis(bytes, &mapping(&roles, DateFormat::YearMonthDay));
	assert!(found.category_lines().is_empty());
	let plan = csv_import::stage::stage(&found, "bank.csv", &|_| false);
	assert_eq!(
		plan.transactions[0].category_hint.as_deref(),
		Some("Dining")
	);
	assert_eq!(plan.transactions[1].category_hint, None);
}

#[test]
fn a_hundred_thousand_hostile_cells_never_panic() {
	let mut bytes = b"Date,P,Amount\n".to_vec();
	for n in 0..2000 {
		bytes.extend_from_slice(
			format!("2026-01-{:02},\"q{n}\"\"\n,{n}.{n}.{n}\n", n % 28 + 1).as_bytes(),
		);
	}
	let _ = csv_import::preview(MapperInput {
		bytes: &bytes,
		mapping: None,
		saved: &[],
		expected: None,
		target_account: None,
		options: options(),
	});
}

#[test]
fn a_skip_far_past_the_end_is_refused_at_once() {
	let bytes = csv("bank-utf8.csv");
	for (skip_first, skip_last) in [(usize::MAX, 0), (0, usize::MAX), (u32::MAX as usize, 7)] {
		let mapping = Mapping {
			skip_first,
			skip_last,
			..mapping(
				&[Some(Role::Date), Some(Role::Payee), Some(Role::Amount)],
				DateFormat::YearMonthDay,
			)
		};
		assert!(
			csv_import::open(&bytes, &mapping).is_err(),
			"{skip_first} {skip_last}"
		);
	}
}

fn one_account_per_row(rows: usize) -> (Vec<u8>, Mapping) {
	let mut text = "Date,Payee,Amount,Account\n".to_owned();
	for n in 0..rows {
		text.push_str(&format!("2026-01-15,Row {n},-1.00,Account {n}\n"));
	}
	let mapping = mapping(
		&[
			Some(Role::Date),
			Some(Role::Payee),
			Some(Role::Amount),
			Some(Role::Account),
		],
		DateFormat::YearMonthDay,
	);
	(text.into_bytes(), mapping)
}

#[test]
fn marking_ynab_transfers_in_four_times_the_accounts_takes_about_four_times_as_long() {
	let time = |rows| {
		let (bytes, mut mapping) = one_account_per_row_with_transfer_payees(rows);
		mapping.preset = Some(Preset::Ynab);
		(0..3)
			.map(|_| {
				let started = std::time::Instant::now();
				let found = analysis(&bytes, &mapping);
				assert_eq!(
					found.rows().filter(|row| row.marked_transfer).count(),
					rows - 1
				);
				started.elapsed()
			})
			.min()
			.unwrap()
	};
	let small = time(20_000);
	let large = time(80_000);
	assert!(
		large < small * 10 + std::time::Duration::from_millis(100),
		"20k accounts took {small:?}, 80k took {large:?}"
	);
}

fn one_account_per_row_with_transfer_payees(rows: usize) -> (Vec<u8>, Mapping) {
	let (_, mapping) = one_account_per_row(0);
	let mut text = "Date,Payee,Amount,Account\n".to_owned();
	for n in 0..rows {
		text.push_str(&format!(
			"2026-01-15,Transfer : Account {},-1.00,Account {n}\n",
			n + 1
		));
	}
	(text.into_bytes(), mapping)
}

#[test]
fn analyzing_four_times_the_accounts_takes_about_four_times_as_long() {
	let time = |rows| {
		let (bytes, mapping) = one_account_per_row(rows);
		(0..3)
			.map(|_| {
				let started = std::time::Instant::now();
				let found = analysis(&bytes, &mapping);
				assert_eq!(found.accounts.len(), rows);
				started.elapsed()
			})
			.min()
			.unwrap()
	};
	let small = time(20_000);
	let large = time(80_000);
	assert!(
		large < small * 10 + std::time::Duration::from_millis(100),
		"20k accounts took {small:?}, 80k took {large:?}"
	);
}
