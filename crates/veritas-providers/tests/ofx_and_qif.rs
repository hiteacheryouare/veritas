//! Real-format files, written by hand from each format's public description
//! (fixtures/synthetic/providers). Each case names the rule in
//! docs/finance/import-export.md that it pins.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod support;

use support::{fixture_bytes, parse_ofx, parse_qif, staged};
use veritas_domain::{CivilDate, Money};
use veritas_providers::{
	DateOrder, ImportError, ImportInput, ImportOptions, ImportProvider, JsonImport, OfxImport,
	OpenDecision, QifImport, Sniff, StagedAccountKind, provider_for,
};

fn date(year: i32, month: u32, day: u32) -> CivilDate {
	CivilDate::new(year, month, day).unwrap()
}

#[test]
fn sgml_1x_in_windows_1252_with_crlf_imp_2() {
	let plan = parse_ofx("providers/ofx/checking-sgml-1252.ofx").unwrap();
	let staged = staged(&plan);
	assert_eq!(staged.accounts.len(), 1);
	let account = &staged.accounts[0];
	assert_eq!(account.label, "Checking …7766");
	assert_eq!(account.kind, StagedAccountKind::Bank);
	assert_eq!(account.currency.as_deref(), Some("USD"));
	assert_eq!(account.unreadable, 2, "February 30th and half a cent");
	assert_eq!(account.pending, 1, "the HOLD row (IMP-5.3)");
	let balance = account.ledger_balance.unwrap();
	assert_eq!(
		balance.amount,
		Money::from_minor(123_456),
		"LEDGERBAL, never AVAILBAL"
	);
	assert_eq!(balance.as_of, Some(date(2026, 1, 31)));

	let rows = &staged.transactions;
	assert_eq!(rows.len(), 5);
	let cafe = &rows[0];
	assert_eq!(cafe.payee.as_deref(), Some("Café du Monde"));
	assert_eq!(cafe.memo.as_deref(), Some("Latte & croissant"));
	assert_eq!(
		cafe.date,
		date(2026, 1, 5),
		"the zone suffix never moves the day"
	);
	assert_eq!(cafe.amount, Money::from_minor(-4599));
	assert_eq!(cafe.external_id.as_deref(), Some("2026010501"));
	assert_eq!(rows[1].amount, Money::from_minor(250_000));
	assert!(rows[1].check_number.is_none(), "an empty CHECKNUM is none");

	let refund = &rows[2];
	assert_eq!(
		refund.amount,
		Money::from_minor(1250),
		"imported as given, never flipped"
	);
	assert!(refund.type_mismatch && refund.extra_fields);
	assert!(!rows[0].type_mismatch && !rows[1].type_mismatch);

	let check = &rows[3];
	assert_eq!(
		check.amount,
		Money::from_minor(-30_000),
		"a comma is a decimal mark"
	);
	assert_eq!(check.check_number.as_deref(), Some("1042"));
	assert_eq!(
		check.payee.as_deref(),
		Some("Landlord"),
		"MEMO stands in for a missing NAME"
	);
	assert!(check.memo.is_none());
	assert!(rows[4].original_currency, "IMP-8.3");
	assert_eq!(plan.rejected.len(), 2);
	assert!(plan.rejected.iter().any(|r| r.reason.contains("date")));
}

#[test]
fn xml_2x_credit_card_keeps_the_card_sign_convention_imp_2_1() {
	let plan = parse_ofx("providers/ofx/card-xml-2.ofx").unwrap();
	let staged = staged(&plan);
	let account = &staged.accounts[0];
	assert_eq!(account.kind, StagedAccountKind::CreditCard);
	assert_eq!(account.label, "Credit card …2222");
	assert_eq!(
		account.ledger_balance.unwrap().amount,
		Money::from_minor(-25_049)
	);
	let amounts: Vec<i64> = staged
		.transactions
		.iter()
		.map(|r| r.amount.minor())
		.collect();
	assert_eq!(amounts, vec![-4599, 10_000, -450]);
	assert!(
		staged.transactions.iter().all(|r| !r.type_mismatch),
		"a PAYMENT of +100.00 on a card raises no mismatch"
	);
	assert_eq!(
		staged.transactions[0].payee.as_deref(),
		Some("Hardware & Garden")
	);
	assert_eq!(staged.transactions[2].payee.as_deref(), Some("Coffee <3"));
}

#[test]
fn qfx_with_a_byte_order_mark_and_intuit_tags_imports_as_ofx() {
	let plan = parse_ofx("providers/ofx/savings-utf8-bom.qfx").unwrap();
	let staged = staged(&plan);
	assert_eq!(staged.accounts[0].label, "Savings …0123");
	assert_eq!(staged.transactions.len(), 2);
	assert_eq!(staged.transactions[1].memo.as_deref(), Some("Señal €"));
	assert_eq!(staged.transactions[0].amount, Money::from_minor(107));
}

#[test]
fn an_investment_statement_is_staged_and_other_encodings_are_refused_by_name() {
	let plan = parse_ofx("providers/ofx/investment.ofx").unwrap();
	let account = &staged(&plan).accounts[0];
	assert_eq!(account.kind, StagedAccountKind::Investment);
	assert_eq!(account.label, "Investment …123");
	assert_eq!(
		account.value.as_ref().map(|value| value.value),
		Some(None),
		"no positions and no balances: the file states no value"
	);
	assert_eq!(
		parse_ofx("providers/ofx/other-encoding.ofx").unwrap_err(),
		ImportError::UnsupportedEncoding("932".to_owned())
	);
}

#[test]
fn hostile_ofx_rows_are_refused_one_by_one_and_text_stays_text() {
	let plan = parse_ofx("providers/ofx/hostile.ofx").unwrap();
	let staged = staged(&plan);
	assert_eq!(
		staged.accounts[0].unreadable, 3,
		"short date, huge amount, NaN"
	);
	let payees: Vec<_> = staged
		.transactions
		.iter()
		.map(|r| r.payee.clone().unwrap())
		.collect();
	assert_eq!(payees[0], "=HYPERLINK(\"http://evil\",\"x\")");
	assert!(
		payees[1].contains("&bogus;"),
		"an unknown entity stays as written"
	);
}

#[test]
fn qif_bank_file_with_every_dialect_imp_3() {
	let plan = parse_qif("providers/qif/checking.qif", ImportOptions::default()).unwrap();
	let staged = staged(&plan);
	assert_eq!(staged.accounts.len(), 1);
	assert_eq!(staged.accounts[0].label, "Checking");
	assert_eq!(
		staged.accounts[0].unreadable, 1,
		"-1.234 has a fraction of a cent"
	);
	assert!(plan.open.is_empty(), "1/15/2026 settles month first");
	let rows = &staged.transactions;
	assert_eq!(rows.len(), 6);
	assert_eq!(rows[0].date, date(2026, 1, 5), "1/ 5'26 is 2026");
	assert_eq!(
		rows[0].category_hint.as_deref(),
		Some("Dining:Coffee"),
		"the class is dropped"
	);
	assert_eq!(rows[0].payee.as_deref(), Some("Café du Monde"));
	assert_eq!(
		rows[1].amount,
		Money::from_minor(250_000),
		"thousands separators in QIF"
	);
	assert_eq!(rows[2].check_number.as_deref(), Some("1042"));
	assert_eq!(rows[2].transfer_hint.as_deref(), Some("Savings"));
	assert!(rows[2].category_hint.is_none());

	let split = &rows[3];
	assert_eq!(
		split.splits.len(),
		2,
		"IMP-3.6: lines that add up make a split"
	);
	assert_eq!(split.splits[0].memo.as_deref(), Some("Weekly"));
	assert!(!split.split_mismatch);
	let broken = &rows[4];
	assert!(
		broken.splits.is_empty() && broken.split_mismatch,
		"never a plug line"
	);
	assert_eq!(rows[5].transfer_hint.as_deref(), Some("Checking"));
	assert!(plan.losses.iter().any(|l| l.message.contains("memorized")));
}

#[test]
fn qif_dates_day_first_when_the_file_proves_it_and_ask_when_it_cannot() {
	let proven = parse_qif("providers/qif/day-first.qif", ImportOptions::default()).unwrap();
	let rows = &staged(&proven).transactions;
	assert_eq!(rows[0].date, date(2026, 12, 25));
	assert_eq!(
		rows[1].date,
		date(2026, 2, 1),
		"01/02 reads day first once 25/12 proved it"
	);
	assert!(proven.open.is_empty());

	let ambiguous = parse_qif("providers/qif/ambiguous.qif", ImportOptions::default()).unwrap();
	assert_eq!(
		ambiguous.open,
		vec![OpenDecision::DateOrder {
			assumed: DateOrder::MonthFirst
		}]
	);
	assert_eq!(staged(&ambiguous).transactions[0].date, date(2026, 3, 4));
	let chosen = parse_qif(
		"providers/qif/ambiguous.qif",
		ImportOptions {
			date_order: Some(DateOrder::DayFirst),
		},
	)
	.unwrap();
	assert_eq!(staged(&chosen).transactions[0].date, date(2026, 4, 3));
	assert_eq!(
		chosen.open,
		vec![OpenDecision::DateOrder {
			assumed: DateOrder::DayFirst
		}]
	);
}

#[test]
fn qif_credit_card_keeps_signs_as_given() {
	let plan = parse_qif("providers/qif/card.qif", ImportOptions::default()).unwrap();
	let staged = staged(&plan);
	assert_eq!(staged.accounts[0].kind, StagedAccountKind::CreditCard);
	assert_eq!(staged.transactions[0].amount.minor(), -4599);
	assert_eq!(staged.transactions[1].amount.minor(), 10_000);
}

#[test]
fn qif_refusals_and_hostile_records() {
	let investment = parse_qif("providers/qif/investment.qif", ImportOptions::default());
	assert!(
		investment
			.unwrap_err()
			.to_string()
			.contains("investment account")
	);
	assert!(matches!(
		parse_qif("providers/qif/no-header.qif", ImportOptions::default()),
		Err(ImportError::Unrecognized { .. })
	));
	assert!(matches!(
		parse_qif("providers/qif/empty.qif", ImportOptions::default()),
		Err(ImportError::Malformed(_))
	));
	let hostile = parse_qif("providers/qif/hostile.qif", ImportOptions::default()).unwrap();
	let staged = staged(&hostile);
	assert_eq!(staged.transactions.len(), 1);
	assert_eq!(staged.accounts[0].unreadable, 6);
	assert_eq!(staged.transactions[0].payee.as_deref(), Some("=SUM(A1)"));

	let both = b"!Type:Bank\nD25/12/2026\nT-1\n^\nD12/25/2026\nT-1\n^\n";
	let conflicting = QifImport.parse(
		&ImportInput {
			bytes: both,
			file_name: "x.qif",
		},
		&ImportOptions::default(),
	);
	assert!(matches!(conflicting, Err(ImportError::Malformed(_))));
}

#[test]
fn sniffing_picks_the_right_provider_and_a_wrong_pick_is_caught() {
	let cases = [
		("providers/ofx/checking-sgml-1252.ofx", "ofx"),
		("providers/ofx/card-xml-2.ofx", "ofx"),
		("providers/ofx/savings-utf8-bom.qfx", "ofx"),
		("providers/qif/checking.qif", "qif"),
	];
	for (name, expected) in cases {
		let bytes = fixture_bytes(name);
		let input = ImportInput {
			bytes: &bytes,
			file_name: name,
		};
		assert_eq!(
			provider_for(&input).unwrap().id().as_str(),
			expected,
			"{name}"
		);
	}
	let qif = fixture_bytes("providers/qif/checking.qif");
	let input = ImportInput {
		bytes: &qif,
		file_name: "statement.ofx",
	};
	assert_eq!(
		OfxImport.sniff(&input),
		Sniff::Maybe("the file name ends in .ofx or .qfx".to_owned())
	);
	assert_eq!(QifImport.sniff(&input), Sniff::Yes);
	assert_eq!(JsonImport.sniff(&input), Sniff::No);
	assert!(matches!(
		OfxImport.parse(&input, &ImportOptions::default()),
		Err(ImportError::Unrecognized { .. })
	));
}
