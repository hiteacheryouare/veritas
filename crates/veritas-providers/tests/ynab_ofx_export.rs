//! docs/finance/ynab-import-export.md XPR, YEX and OEX: the YNAB-compatible
//! CSV zip and the OFX 2.2 export, with the worked examples of XPR-3 and the
//! test notes of XPR-4.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

use std::collections::BTreeMap;
use std::io::Read;
use std::time::{Duration, Instant};

use veritas_domain::{
	Account, AccountId, AccountMeta, AccountRate, BudgetData, BudgetType, Category, CategoryGroup,
	CategoryGroupId, CategoryId, CategoryKind, CategoryMeta, CivilDate, CoreError, InterestPeriod,
	Money, Payee, PayeeId, PeriodStatus, SplitRole, Transaction, TransactionId, TransactionMeta,
	VALUE_UPDATE_NOTE, ValuationId, YearMonth, sha256_hex,
};
use veritas_providers::{
	CsvExport, ExportOptions, ExportProvider, ExportScope, ImportInput, ImportOptions,
	ImportProvider, LossKind, OfxExport, OfxImport, PlanContent, PlanFigure, UtcInstant,
	YnabCsvExport,
};

/// 2026-02-01 12:00:00 UTC.
const CLOCK: i64 = 1_769_947_200;

fn day(month: u32, d: u32) -> CivilDate {
	CivilDate::new(2026, month, d).unwrap()
}

fn account(id: &str, name: &str, order: f64) -> Account {
	Account {
		id: AccountId::new(id),
		name: name.to_owned(),
		off_budget: false,
		closed: false,
		group: None,
		sort_order: order,
		tombstone: false,
		last_reconciled: None,
	}
}

fn row(id: &str, account: &str, date: CivilDate, minor: i64) -> Transaction {
	Transaction {
		id: TransactionId::new(id),
		account: AccountId::new(account),
		date,
		amount: Money::from_minor(minor),
		payee: None,
		imported_payee: None,
		category: None,
		notes: None,
		cleared: false,
		reconciled: false,
		split: SplitRole::None,
		transfer: None,
		schedule: None,
		starting_balance: false,
		sort_order: 0.0,
		tombstone: false,
		split_error: None,
	}
}

fn add(data: &mut BudgetData, row: Transaction) {
	data.transactions.insert(row.id.clone(), row);
}

fn payee(data: &mut BudgetData, id: &str, name: &str, transfer: Option<&str>) {
	data.payees.insert(
		PayeeId::new(id),
		Payee {
			id: PayeeId::new(id),
			name: name.to_owned(),
			transfer_account: transfer.map(AccountId::new),
			favorite: false,
			learn_categories: false,
			tombstone: false,
		},
	);
}

fn with_payee(mut row: Transaction, id: &str) -> Transaction {
	row.payee = Some(PayeeId::new(id));
	row
}

fn empty_budget() -> BudgetData {
	let mut data = BudgetData::empty(BudgetType::Envelope);
	data.format.currency_code = Some("USD".to_owned());
	data
}

fn group(data: &mut BudgetData, id: &str, name: &str, is_income: bool, order: f64) {
	data.category_groups.insert(
		CategoryGroupId::new(id),
		CategoryGroup {
			id: CategoryGroupId::new(id),
			name: name.to_owned(),
			is_income,
			hidden: false,
			sort_order: order,
			tombstone: false,
		},
	);
}

fn category(data: &mut BudgetData, id: &str, name: &str, group: &str, hidden: bool, order: f64) {
	let is_income = data.category_groups[&CategoryGroupId::new(group)].is_income;
	data.categories.insert(
		CategoryId::new(id),
		Category {
			id: CategoryId::new(id),
			name: name.to_owned(),
			group: CategoryGroupId::new(group),
			is_income,
			hidden,
			sort_order: order,
			tombstone: false,
		},
	);
}

/// XPR-3's CHK and SAV: YEX-E1 and OEX-E1.
fn example() -> BudgetData {
	let mut data = empty_budget();
	data.accounts
		.insert(AccountId::new("chk"), account("chk", "CHK", 0.0));
	data.accounts
		.insert(AccountId::new("sav"), account("sav", "SAV", 1.0));
	group(&mut data, "g", "Usual", false, 0.0);
	category(&mut data, "groceries", "Groceries", "g", false, 0.0);
	category(&mut data, "dining", "Dining", "g", false, 1.0);
	payee(&mut data, "p-start", "Starting Balance", None);
	payee(&mut data, "p-grocer", "Grocer & Sons", None);
	payee(&mut data, "p-employer", "Employer", None);
	payee(&mut data, "p-costco", "Costco", None);
	payee(&mut data, "p-to-sav", "", Some("sav"));
	payee(&mut data, "p-to-chk", "", Some("chk"));
	let mut start = with_payee(row("t1", "chk", day(1, 1), 100_000), "p-start");
	start.starting_balance = true;
	add(&mut data, start);
	let mut grocer = with_payee(row("t2", "chk", day(1, 5), -4_599), "p-grocer");
	grocer.notes = Some("bulk #food".to_owned());
	add(&mut data, grocer);
	add(
		&mut data,
		with_payee(row("t3", "chk", day(1, 15), 300_000), "p-employer"),
	);
	let mut parent = with_payee(row("t4", "chk", day(1, 20), -10_000), "p-costco");
	parent.split = SplitRole::Parent;
	add(&mut data, parent);
	for (id, minor, category) in [("c1", -7_000, "groceries"), ("c2", -3_000, "dining")] {
		let mut child = row(id, "chk", day(1, 20), minor);
		child.split = SplitRole::Child {
			parent: TransactionId::new("t4"),
		};
		child.category = Some(CategoryId::new(category));
		add(&mut data, child);
	}
	let mut out = with_payee(row("t5", "chk", day(1, 25), -20_000), "p-to-sav");
	out.transfer = Some(TransactionId::new("t6"));
	let mut into = with_payee(row("t6", "sav", day(1, 25), 20_000), "p-to-chk");
	into.transfer = Some(TransactionId::new("t5"));
	add(&mut data, out);
	add(&mut data, into);
	data
}

fn only(accounts: &[&str]) -> ExportScope {
	ExportScope {
		accounts: Some(accounts.iter().map(|id| AccountId::new(*id)).collect()),
		..ExportScope::default()
	}
}

fn clock() -> UtcInstant {
	UtcInstant::from_unix_seconds(CLOCK)
}

fn ofx_provider() -> OfxExport {
	OfxExport {
		now: clock(),
		today: CivilDate::new(2026, 2, 1).unwrap(),
	}
}

fn ynab(
	data: &BudgetData,
	scope: &ExportScope,
	plan: Option<Vec<PlanFigure>>,
) -> veritas_providers::ExportArtifact {
	YnabCsvExport { plan }
		.export(data, scope, &ExportOptions::default())
		.unwrap()
}

fn ofx(data: &BudgetData, scope: &ExportScope) -> veritas_providers::ExportArtifact {
	ofx_provider()
		.export(data, scope, &ExportOptions::default())
		.unwrap()
}

fn unzip(bytes: &[u8]) -> BTreeMap<String, Vec<u8>> {
	let mut archive = zip::ZipArchive::new(std::io::Cursor::new(bytes.to_vec())).unwrap();
	let mut files = BTreeMap::new();
	for i in 0..archive.len() {
		let mut file = archive.by_index(i).unwrap();
		let mut contents = Vec::new();
		file.read_to_end(&mut contents).unwrap();
		files.insert(file.name().unwrap().into_owned(), contents);
	}
	files
}

fn text(files: &BTreeMap<String, Vec<u8>>, name: &str) -> String {
	String::from_utf8(files[name].clone()).unwrap()
}

fn account_number(id: &str) -> String {
	format!("VA{}", &sha256_hex(id.as_bytes())[..20])
}

fn has_loss(artifact: &veritas_providers::ExportArtifact, kind: LossKind) -> Option<usize> {
	artifact
		.losses
		.iter()
		.find(|loss| loss.kind == kind)
		.map(|loss| loss.count)
}

fn message(artifact: &veritas_providers::ExportArtifact, kind: LossKind) -> String {
	artifact
		.losses
		.iter()
		.find(|loss| loss.kind == kind)
		.unwrap()
		.message
		.clone()
}

fn minor(text: &str) -> i64 {
	let negative = text.starts_with('-');
	let (whole, cents) = text.trim_start_matches('-').split_once('.').unwrap();
	assert_eq!(cents.len(), 2, "{text}");
	let value = whole.parse::<i64>().unwrap() * 100 + cents.parse::<i64>().unwrap();
	if negative { -value } else { value }
}

#[test]
fn yex_e1_the_csv_for_chk_is_exact_and_closes_against_the_balance() {
	let artifact = ynab(&example(), &only(&["chk"]), None);
	let files = unzip(&artifact.bytes);
	assert_eq!(
		text(&files, "Accounts/CHK.csv"),
		"Date,Payee,Memo,Outflow,Inflow\n\
		 2026-01-01,Starting Balance,,,1000.00\n\
		 2026-01-05,Grocer & Sons,bulk #food,45.99,\n\
		 2026-01-15,Employer,,,3000.00\n\
		 2026-01-20,Costco,,100.00,\n\
		 2026-01-25,Transfer to SAV,,200.00,\n"
	);
	let mut reader = csv::Reader::from_reader(&files["Accounts/CHK.csv"][..]);
	let (mut inflow, mut outflow) = (0, 0);
	for record in reader.records() {
		let record = record.unwrap();
		inflow += if record[4].is_empty() {
			0
		} else {
			minor(&record[4])
		};
		outflow += if record[3].is_empty() {
			0
		} else {
			minor(&record[3])
		};
	}
	assert_eq!((inflow, outflow), (400_000, 34_599));
	assert_eq!(inflow - outflow, 365_401, "the account's balance");
	assert_eq!(has_loss(&artifact, LossKind::SplitsAsTotal), Some(1));
	assert_eq!(has_loss(&artifact, LossKind::TransferLinkLost), Some(1));
	assert_eq!(has_loss(&artifact, LossKind::OpeningRowsOrdinary), Some(1));
	assert_eq!(
		message(&artifact, LossKind::TransferInYnab),
		"YNAB asks for a category on an outflow in a budget account and may file an uncategorized inflow as income. In YNAB, turn each transfer pair into a transfer, or leave the rows out."
	);
	assert_eq!(
		message(&artifact, LossKind::ExportCannotCarry),
		"Only each transaction's date, payee, memo and amount can go into YNAB by file, so envelopes, splits, budgets, flags and cleared marks stay out."
	);
}

#[test]
fn yex_e1_a_formula_payee_gets_an_apostrophe_and_xl5_counts_it() {
	let mut data = example();
	data.payees
		.get_mut(&PayeeId::new("p-employer"))
		.unwrap()
		.name = "=SUM(A1)".to_owned();
	let artifact = ynab(&data, &only(&["chk"]), None);
	let files = unzip(&artifact.bytes);
	assert!(text(&files, "Accounts/CHK.csv").contains("2026-01-15,'=SUM(A1),,,3000.00\n"));
	assert_eq!(has_loss(&artifact, LossKind::GuardedText), Some(1));
	assert_eq!(
		message(&artifact, LossKind::GuardedText),
		"1 name or note started with a character spreadsheets read as a formula, so it starts with an apostrophe in the file."
	);
}

#[test]
fn yex_e2_zero_and_yen_rows() {
	let mut data = example();
	add(&mut data, row("zero", "chk", day(1, 26), 0));
	add(&mut data, row("yen", "chk", day(1, 27), -150_050));
	let artifact = ynab(&data, &only(&["chk"]), None);
	let table = text(&unzip(&artifact.bytes), "Accounts/CHK.csv");
	assert!(table.contains("2026-01-26,,,0.00,\n"));
	assert!(table.contains("2026-01-27,,,1500.50,\n"));
	assert!(!table.contains("-0.00") && !table.contains(",-"));
}

#[test]
fn yex_e3_unlinked_transfer_legs_keep_both_rows_and_say_what_is_lost() {
	let artifact = ynab(&example(), &ExportScope::default(), None);
	let files = unzip(&artifact.bytes);
	assert!(text(&files, "Accounts/CHK.csv").contains("2026-01-25,Transfer to SAV,,200.00,\n"));
	assert_eq!(
		text(&files, "Accounts/SAV.csv"),
		"Date,Payee,Memo,Outflow,Inflow\n2026-01-25,Transfer from CHK,,,200.00\n"
	);
	assert_eq!(has_loss(&artifact, LossKind::TransferLinkLost), Some(2));
	assert_eq!(
		message(&artifact, LossKind::TransferLinkLost),
		"2 transfer rows are written as ordinary rows, with the other account in the payee. The link between them is lost."
	);
	let readme = text(&files, "README.txt");
	assert!(
		readme.contains("In YNAB, turn each transfer pair into a transfer, or leave the rows out.")
	);
}

#[test]
fn the_zip_holds_the_account_files_the_readme_and_no_plan_without_figures() {
	let artifact = ynab(&example(), &ExportScope::default(), None);
	assert_eq!(artifact.file_name, "veritas-ynab.zip");
	let names: Vec<String> = unzip(&artifact.bytes).into_keys().collect();
	assert_eq!(
		names,
		["Accounts/CHK.csv", "Accounts/SAV.csv", "README.txt"]
	);
	assert!(has_loss(&artifact, LossKind::PlanFileScope).is_none());
}

#[test]
fn the_readme_defines_columns_checks_totals_and_claims_nothing_about_spending() {
	let artifact = ynab(&example(), &only(&["chk"]), None);
	let readme = text(&unzip(&artifact.bytes), "README.txt");
	assert!(readme.contains("Amounts are in USD and always have 2 decimals with a period"));
	assert!(readme.contains("CHK.csv: 5 rows, net total 3654.01"));
	assert!(readme.contains(
		"The row dated 2026-01-01 with the payee \"Starting Balance\" is the account's opening balance."
	));
	assert!(readme.contains("matched with rows you entered when the amounts are exactly the same and the dates are within ten days"));
	assert!(readme.contains("the second of two identical purchases on one day may be left out"));
	assert!(readme.contains("A deleted import can't come back."));
	for forbidden in ["deductible", "is spending", "is income"] {
		assert!(!readme.contains(forbidden), "{forbidden}");
	}
}

#[test]
fn a_start_date_reports_the_balance_before_it() {
	let scope = ExportScope {
		accounts: only(&["chk"]).accounts,
		from: Some(day(1, 15)),
		..ExportScope::default()
	};
	let artifact = ynab(&example(), &scope, None);
	let files = unzip(&artifact.bytes);
	assert_eq!(
		text(&files, "Accounts/CHK.csv"),
		"Date,Payee,Memo,Outflow,Inflow\n\
		 2026-01-15,Employer,,,3000.00\n\
		 2026-01-20,Costco,,100.00,\n\
		 2026-01-25,Transfer to SAV,,200.00,\n"
	);
	assert!(text(&files, "README.txt").contains("The account's balance before them is 954.01."));
}

fn plan_budget() -> (BudgetData, Vec<PlanFigure>) {
	let mut data = example();
	group(&mut data, "inc", "Income", true, 5.0);
	group(&mut data, "save", "Saving", false, 1.0);
	category(&mut data, "paycheck", "Paycheck", "inc", false, 0.0);
	category(&mut data, "fund", "Rainy Day", "save", false, 0.0);
	category(&mut data, "loan", "Car Loan", "save", true, 1.0);
	category(&mut data, "=evil", "=HYPERLINK(\"x\")", "g", false, 2.0);
	data.category_meta.insert(
		CategoryId::new("fund"),
		CategoryMeta {
			kind: Some(CategoryKind::Savings),
			tax_bucket: None,
			archived_on: None,
		},
	);
	data.category_meta.insert(
		CategoryId::new("loan"),
		CategoryMeta {
			kind: Some(CategoryKind::DebtPrincipal),
			tax_bucket: None,
			archived_on: Some(day(2, 1)),
		},
	);
	let january = YearMonth::new(2026, 1).unwrap();
	let figure = |category: &str, assigned, activity, available| PlanFigure {
		month: january,
		category: CategoryId::new(category),
		assigned: Money::from_minor(assigned),
		activity: Money::from_minor(activity),
		available: Money::from_minor(available),
	};
	let figures = vec![
		figure("groceries", 40_000, -7_000, 33_000),
		figure("dining", 0, 0, 0),
		figure("fund", 5_000, 0, 5_000),
		figure("loan", 20_000, -25_000, -5_000),
		figure("paycheck", 0, 300_000, 0),
		figure("=evil", 100, 0, 100),
	];
	(data, figures)
}

#[test]
fn the_plan_file_has_expense_groups_only_with_kinds_hidden_and_archived() {
	let (data, figures) = plan_budget();
	let artifact = ynab(&data, &only(&["chk"]), Some(figures));
	let files = unzip(&artifact.bytes);
	assert_eq!(
		text(&files, "Veritas Plan.csv"),
		"Month,Category Group/Category,Category Group,Category,Assigned,Activity,Available,Hidden,Archived\n\
		 Jan 2026,Usual/Groceries,Usual,Groceries,400.00,-70.00,330.00,false,false\n\
		 Jan 2026,\"Usual/=HYPERLINK(\"\"x\"\")\",Usual,\"'=HYPERLINK(\"\"x\"\")\",1.00,0.00,1.00,false,false\n\
		 Jan 2026,Saving/Rainy Day,Saving,Rainy Day,50.00,0.00,50.00,false,false\n\
		 Jan 2026,Saving/Car Loan,Saving,Car Loan,200.00,-250.00,-50.00,true,true\n"
	);
	assert_eq!(
		message(&artifact, LossKind::PlanFileScope),
		"The plan file holds only the envelopes outside your income groups, so income and To Budget aren't in it. YNAB can't import a plan file."
	);
	assert!(text(&files, "README.txt").contains("Veritas Plan.csv"));
}

#[test]
fn the_plan_file_reads_back_as_its_own_columns() {
	let (data, figures) = plan_budget();
	let files = unzip(&ynab(&data, &ExportScope::default(), Some(figures)).bytes);
	let mut reader = csv::Reader::from_reader(&files["Veritas Plan.csv"][..]);
	let header = reader.headers().unwrap().clone();
	assert_eq!(&header[0], "Month");
	assert_eq!(&header[4], "Assigned");
	let rows: Vec<_> = reader.records().map(|r| r.unwrap()).collect();
	assert_eq!(rows.len(), 4);
	let assigned: i64 = rows.iter().map(|r| minor(&r[4])).sum();
	assert_eq!(assigned, 40_000 + 100 + 5_000 + 20_000);
	assert!(
		!rows.iter().any(|r| &r[3] == "Paycheck"),
		"income groups aren't in the plan file"
	);
}

fn names_in(artifact: &veritas_providers::ExportArtifact) -> Vec<String> {
	unzip(&artifact.bytes)
		.into_keys()
		.filter(|name| name.starts_with("Accounts/"))
		.collect()
}

fn named_accounts(names: &[&str]) -> BudgetData {
	let mut data = empty_budget();
	for (index, name) in names.iter().enumerate() {
		let id = format!("a{index:02}");
		data.accounts
			.insert(AccountId::new(&id), account(&id, name, index as f64));
		add(&mut data, row(&format!("r{index:02}"), &id, day(1, 1), 100));
	}
	data
}

#[test]
fn xpr_e1_file_names() {
	let data = named_accounts(&["CHK", "chk", "Chk", "..", "/a\\b\u{7}/", "   .hidden  "]);
	let names = names_in(&ynab(&data, &ExportScope::default(), None));
	for expected in [
		"Accounts/CHK.csv",
		"Accounts/chk 2.csv",
		"Accounts/Chk 3.csv",
		"Accounts/Account.csv",
		"Accounts/ab.csv",
		"Accounts/hidden.csv",
	] {
		assert!(
			names.contains(&expected.to_owned()),
			"{expected} in {names:?}"
		);
	}
	let long = "x".repeat(85);
	let stems: Vec<String> = (0..10).map(|_| long.clone()).collect();
	let refs: Vec<&str> = stems.iter().map(String::as_str).collect();
	let names = names_in(&ynab(&named_accounts(&refs), &ExportScope::default(), None));
	let stem = |name: &String| {
		name.trim_start_matches("Accounts/")
			.trim_end_matches(".csv")
			.to_owned()
	};
	let stems: Vec<String> = names.iter().map(stem).collect();
	assert!(stems.contains(&"x".repeat(80)));
	assert!(stems.contains(&format!("{} 2", "x".repeat(78))));
	assert!(stems.contains(&format!("{} 10", "x".repeat(77))));
	assert!(stems.iter().all(|s| s.chars().count() <= 80));
	assert_eq!(stems.len(), 10);
}

fn oex_header(clock: &str) -> String {
	format!(
		"<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"no\"?>\n\
		 <?OFX OFXHEADER=\"200\" VERSION=\"220\" SECURITY=\"NONE\" OLDFILEUID=\"NONE\" NEWFILEUID=\"NONE\"?>\n\
		 <OFX><SIGNONMSGSRSV1><SONRS><STATUS><CODE>0</CODE><SEVERITY>INFO</SEVERITY></STATUS><DTSERVER>{clock}</DTSERVER><LANGUAGE>ENG</LANGUAGE></SONRS></SIGNONMSGSRSV1>\n"
	)
}

fn through_january() -> ExportScope {
	ExportScope {
		accounts: only(&["chk"]).accounts,
		to: Some(day(1, 31)),
		..ExportScope::default()
	}
}

#[test]
fn oex_e1_ofx_for_chk_is_exact() {
	let artifact = ofx(&example(), &through_january());
	assert_eq!(artifact.file_name, "CHK.ofx");
	let id = account_number("chk");
	let expected = format!(
		"{}<BANKMSGSRSV1><STMTTRNRS><TRNUID>0</TRNUID><STATUS><CODE>0</CODE><SEVERITY>INFO</SEVERITY></STATUS>\n\
		 <STMTRS><CURDEF>USD</CURDEF>\n\
		 <BANKACCTFROM><BANKID>VERITAS</BANKID><ACCTID>{id}</ACCTID><ACCTTYPE>CHECKING</ACCTTYPE></BANKACCTFROM>\n\
		 <BANKTRANLIST><DTSTART>20260101120000[0:GMT]</DTSTART><DTEND>20260131120000[0:GMT]</DTEND>\n\
		 <STMTTRN><TRNTYPE>CREDIT</TRNTYPE><DTPOSTED>20260101120000[0:GMT]</DTPOSTED><TRNAMT>1000.00</TRNAMT><FITID>t1</FITID><NAME>Starting Balance</NAME></STMTTRN>\n\
		 <STMTTRN><TRNTYPE>DEBIT</TRNTYPE><DTPOSTED>20260105120000[0:GMT]</DTPOSTED><TRNAMT>-45.99</TRNAMT><FITID>t2</FITID><NAME>Grocer &amp; Sons</NAME><MEMO>bulk #food</MEMO></STMTTRN>\n\
		 <STMTTRN><TRNTYPE>CREDIT</TRNTYPE><DTPOSTED>20260115120000[0:GMT]</DTPOSTED><TRNAMT>3000.00</TRNAMT><FITID>t3</FITID><NAME>Employer</NAME></STMTTRN>\n\
		 <STMTTRN><TRNTYPE>DEBIT</TRNTYPE><DTPOSTED>20260120120000[0:GMT]</DTPOSTED><TRNAMT>-100.00</TRNAMT><FITID>t4</FITID><NAME>Costco</NAME></STMTTRN>\n\
		 <STMTTRN><TRNTYPE>DEBIT</TRNTYPE><DTPOSTED>20260125120000[0:GMT]</DTPOSTED><TRNAMT>-200.00</TRNAMT><FITID>t5</FITID><NAME>Transfer to SAV</NAME></STMTTRN>\n\
		 </BANKTRANLIST>\n\
		 <LEDGERBAL><BALAMT>3654.01</BALAMT><DTASOF>20260131120000[0:GMT]</DTASOF></LEDGERBAL>\n\
		 </STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>\n",
		oex_header("20260201120000[0:GMT]")
	);
	assert_eq!(String::from_utf8(artifact.bytes.clone()).unwrap(), expected);
	assert_eq!(
		message(&artifact, LossKind::ExportCannotCarry),
		"Envelopes, splits, budgets, cleared and reconciled marks and transfer links can't go into an OFX file."
	);
	let second = ofx(&example(), &through_january());
	assert_eq!(
		second.bytes, artifact.bytes,
		"the same FITIDs and bytes again"
	);
}

#[test]
fn oex_e2_a_start_date_lists_fewer_rows_and_keeps_the_balance() {
	let scope = ExportScope {
		from: Some(day(1, 15)),
		..through_january()
	};
	let body = String::from_utf8(ofx(&example(), &scope).bytes).unwrap();
	assert!(body.contains("<DTSTART>20260115120000[0:GMT]</DTSTART>"));
	assert_eq!(body.matches("<STMTTRN>").count(), 3);
	assert!(!body.contains("<FITID>t1</FITID>") && !body.contains("<FITID>t2</FITID>"));
	assert!(body.contains("<LEDGERBAL><BALAMT>3654.01</BALAMT>"));
	let listed: i64 = body
		.split("<TRNAMT>")
		.skip(1)
		.map(|part| minor(part.split_once("</TRNAMT>").unwrap().0))
		.sum();
	assert_eq!(listed, 270_000, "the rows that are listed");
	assert_eq!(
		365_401 - listed,
		95_401,
		"the balance before them, which no row shows"
	);
}

#[test]
fn oex_e3_a_card_is_a_ccstmtrs_in_the_credit_card_message_set() {
	let mut data = empty_budget();
	data.accounts
		.insert(AccountId::new("visa"), account("visa", "VISA", 0.0));
	data.account_meta.insert(
		AccountId::new("visa"),
		AccountMeta {
			label: Some("credit_card".to_owned()),
			..AccountMeta::default()
		},
	);
	for (id, name) in [("pg", "Grocer"), ("pd", "Diner"), ("pp", "Payment")] {
		payee(&mut data, id, name, None);
	}
	add(
		&mut data,
		with_payee(row("c1", "visa", day(1, 10), -45_000), "pg"),
	);
	add(
		&mut data,
		with_payee(row("c2", "visa", day(1, 15), -2_500), "pd"),
	);
	add(
		&mut data,
		with_payee(row("c3", "visa", day(1, 20), 30_000), "pp"),
	);
	let scope = ExportScope {
		to: Some(day(1, 31)),
		..ExportScope::default()
	};
	let artifact = ofx(&data, &scope);
	let id = account_number("visa");
	assert_eq!(id.len(), 22);
	let expected = format!(
		"{}<CREDITCARDMSGSRSV1><CCSTMTTRNRS><TRNUID>0</TRNUID><STATUS><CODE>0</CODE><SEVERITY>INFO</SEVERITY></STATUS>\n\
		 <CCSTMTRS><CURDEF>USD</CURDEF>\n\
		 <CCACCTFROM><ACCTID>{id}</ACCTID></CCACCTFROM>\n\
		 <BANKTRANLIST><DTSTART>20260110120000[0:GMT]</DTSTART><DTEND>20260131120000[0:GMT]</DTEND>\n\
		 <STMTTRN><TRNTYPE>DEBIT</TRNTYPE><DTPOSTED>20260110120000[0:GMT]</DTPOSTED><TRNAMT>-450.00</TRNAMT><FITID>c1</FITID><NAME>Grocer</NAME></STMTTRN>\n\
		 <STMTTRN><TRNTYPE>DEBIT</TRNTYPE><DTPOSTED>20260115120000[0:GMT]</DTPOSTED><TRNAMT>-25.00</TRNAMT><FITID>c2</FITID><NAME>Diner</NAME></STMTTRN>\n\
		 <STMTTRN><TRNTYPE>CREDIT</TRNTYPE><DTPOSTED>20260120120000[0:GMT]</DTPOSTED><TRNAMT>300.00</TRNAMT><FITID>c3</FITID><NAME>Payment</NAME></STMTTRN>\n\
		 </BANKTRANLIST>\n\
		 <LEDGERBAL><BALAMT>-175.00</BALAMT><DTASOF>20260131120000[0:GMT]</DTASOF></LEDGERBAL>\n\
		 </CCSTMTRS></CCSTMTTRNRS></CREDITCARDMSGSRSV1></OFX>\n",
		oex_header("20260201120000[0:GMT]")
	);
	assert_eq!(String::from_utf8(artifact.bytes).unwrap(), expected);
}

#[test]
fn account_types_follow_the_label() {
	let mut data = named_accounts(&["Save", "Credit line", "Other"]);
	for (id, label) in [
		("a00", "savings"),
		("a01", "line_of_credit"),
		("a02", "mortgage"),
	] {
		data.account_meta.insert(
			AccountId::new(id),
			AccountMeta {
				label: Some(label.to_owned()),
				..AccountMeta::default()
			},
		);
	}
	let files = unzip(&ofx(&data, &ExportScope::default()).bytes);
	assert!(text(&files, "Save.ofx").contains("<ACCTTYPE>SAVINGS</ACCTTYPE>"));
	assert!(text(&files, "Credit line.ofx").contains("<ACCTTYPE>CREDITLINE</ACCTTYPE>"));
	assert!(text(&files, "Other.ofx").contains("<ACCTTYPE>CHECKING</ACCTTYPE>"));
}

fn one_account_with_payee(name: &str, notes: Option<&str>) -> BudgetData {
	let mut data = empty_budget();
	data.accounts
		.insert(AccountId::new("a"), account("a", "A", 0.0));
	payee(&mut data, "p", name, None);
	let mut r = with_payee(row("r", "a", day(1, 15), -100), "p");
	r.notes = notes.map(str::to_owned);
	add(&mut data, r);
	data
}

fn ofx_body(data: &BudgetData) -> (String, veritas_providers::ExportArtifact) {
	let artifact = ofx(data, &ExportScope::default());
	(String::from_utf8(artifact.bytes.clone()).unwrap(), artifact)
}

#[test]
fn oex_e4_text_limits() {
	let forty = "a".repeat(40);
	let (body, artifact) = ofx_body(&one_account_with_payee(&forty, None));
	assert!(body.contains(&format!(
		"<NAME>{}</NAME><EXTDNAME>{forty}</EXTDNAME>",
		"a".repeat(32)
	)));
	assert!(has_loss(&artifact, LossKind::TextShortened).is_none());

	let long = "b".repeat(120);
	let (body, artifact) = ofx_body(&one_account_with_payee(&long, None));
	assert!(body.contains(&format!(
		"<NAME>{}</NAME><EXTDNAME>{}</EXTDNAME>",
		"b".repeat(32),
		"b".repeat(100)
	)));
	assert_eq!(has_loss(&artifact, LossKind::TextShortened), Some(1));
	assert_eq!(
		message(&artifact, LossKind::TextShortened),
		"1 payee name or note was longer than OFX allows. It was shortened."
	);

	let notes = "n".repeat(300);
	let (body, artifact) = ofx_body(&one_account_with_payee("P", Some(&notes)));
	assert!(body.contains(&format!("<MEMO>{}</MEMO>", "n".repeat(255))));
	assert_eq!(has_loss(&artifact, LossKind::TextShortened), Some(1));

	let (body, artifact) = ofx_body(&one_account_with_payee("a\u{c}b", None));
	assert!(body.contains("<NAME>a b</NAME>"));
	assert_eq!(has_loss(&artifact, LossKind::CharactersReplaced), Some(1));
	assert_eq!(
		message(&artifact, LossKind::CharactersReplaced),
		"1 character that XML can't hold was replaced with a space."
	);
}

#[test]
fn oex_e4_a_cut_inside_an_emoji_sequence_is_the_known_limit() {
	let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}";
	let payee_text = format!("{}{family}", "a".repeat(31));
	let (body, artifact) = ofx_body(&one_account_with_payee(&payee_text, None));
	let cut = format!("{}\u{1F468}", "a".repeat(31));
	assert!(
		body.contains(&format!("<NAME>{cut}</NAME>")),
		"NAME stops inside the sequence"
	);
	assert!(
		body.contains(&format!("<EXTDNAME>{payee_text}</EXTDNAME>")),
		"EXTDNAME holds the whole sequence"
	);
	assert!(has_loss(&artifact, LossKind::TextShortened).is_none());
}

#[test]
fn oex_e5_zero_rows_missing_currency_and_date_only_round_trip() {
	let mut data = one_account_with_payee("P", None);
	add(&mut data, row("z", "a", day(1, 16), 0));
	let (body, _) = ofx_body(&data);
	assert!(body.contains(
		"<TRNTYPE>OTHER</TRNTYPE><DTPOSTED>20260116120000[0:GMT]</DTPOSTED><TRNAMT>0.00</TRNAMT>"
	));
	data.format.currency_code = None;
	let error = ofx_provider()
		.export(&data, &ExportScope::default(), &ExportOptions::default())
		.unwrap_err();
	assert!(
		matches!(&error, CoreError::Invalid(m) if m == "Choose the budget's currency in Settings before exporting to OFX.")
	);
}

#[test]
fn an_account_with_no_rows_has_a_balance_and_no_list() {
	let mut data = empty_budget();
	data.accounts
		.insert(AccountId::new("a"), account("a", "Empty", 0.0));
	let (body, _) = ofx_body(&data);
	assert!(!body.contains("BANKTRANLIST"));
	assert!(body.contains(
		"<LEDGERBAL><BALAMT>0.00</BALAMT><DTASOF>20260201120000[0:GMT]</DTASOF></LEDGERBAL>"
	));
}

#[test]
fn without_an_end_date_the_balance_includes_future_rows() {
	let mut data = one_account_with_payee("P", None);
	add(
		&mut data,
		row("future", "a", CivilDate::new(2027, 3, 4).unwrap(), 250),
	);
	let (body, _) = ofx_body(&data);
	assert!(body.contains("<BALAMT>1.50</BALAMT>"));
	assert!(body.contains("<DTEND>20270304120000[0:GMT]</DTEND>"));
	assert!(body.contains("<DTASOF>20270304120000[0:GMT]</DTASOF>"));

	// 8 pm on New Year's Eve in New York, already January in UTC.
	let evening = OfxExport {
		now: UtcInstant::from_unix_seconds(1_798_765_200),
		today: CivilDate::new(2026, 12, 31).unwrap(),
	}
	.export(
		&BudgetData {
			transactions: BTreeMap::new(),
			..data
		},
		&ExportScope::default(),
		&ExportOptions::default(),
	)
	.unwrap();
	let body = String::from_utf8(evening.bytes).unwrap();
	assert!(body.contains("<DTSERVER>20270101010000[0:GMT]</DTSERVER>"));
	assert!(body.contains("<DTASOF>20261231120000[0:GMT]</DTASOF>"));
}

#[test]
fn several_accounts_come_as_a_zip_of_ofx_files() {
	let artifact = ofx(&example(), &ExportScope::default());
	assert_eq!(artifact.file_name, "veritas-ofx.zip");
	let files = unzip(&artifact.bytes);
	assert_eq!(files.keys().collect::<Vec<_>>(), ["CHK.ofx", "SAV.ofx"]);
	assert_eq!(has_loss(&artifact, LossKind::TransferLinkLost), Some(2));
	assert_eq!(has_loss(&artifact, LossKind::SplitsAsTotal), Some(1));
}

fn parse_ofx_bytes(bytes: &[u8]) -> veritas_providers::StagedTransactions {
	let plan = OfxImport
		.parse(
			&ImportInput {
				bytes,
				file_name: "x.ofx",
			},
			&ImportOptions::default(),
		)
		.unwrap();
	match plan.content {
		PlanContent::Transactions(staged) => staged,
		PlanContent::Budget { .. } => panic!("transactions expected"),
	}
}

#[test]
fn the_ofx_importer_reads_back_amounts_dates_and_fitids() {
	let data = example();
	for scope in [through_january(), only(&["chk"])] {
		let artifact = ofx(&data, &scope);
		let staged = parse_ofx_bytes(&artifact.bytes);
		let got: Vec<(String, String, i64)> = staged
			.transactions
			.iter()
			.map(|r| {
				(
					r.external_id.clone().unwrap(),
					r.date.to_string(),
					r.amount.minor(),
				)
			})
			.collect();
		let want: Vec<(String, String, i64)> = [
			("t1", "2026-01-01", 100_000),
			("t2", "2026-01-05", -4_599),
			("t3", "2026-01-15", 300_000),
			("t4", "2026-01-20", -10_000),
			("t5", "2026-01-25", -20_000),
		]
		.iter()
		.map(|(i, d, a)| ((*i).to_owned(), (*d).to_owned(), *a))
		.collect();
		assert_eq!(got, want);
		let balance = staged.accounts[0].ledger_balance.unwrap();
		assert_eq!(balance.amount, Money::from_minor(365_401));
	}
}

#[test]
fn a_card_reads_back_as_a_credit_card_statement() {
	let mut data = empty_budget();
	data.accounts
		.insert(AccountId::new("visa"), account("visa", "VISA", 0.0));
	data.account_meta.insert(
		AccountId::new("visa"),
		AccountMeta {
			label: Some("credit_card".to_owned()),
			..AccountMeta::default()
		},
	);
	add(&mut data, row("c1", "visa", day(1, 10), -45_000));
	let staged = parse_ofx_bytes(&ofx(&data, &ExportScope::default()).bytes);
	assert_eq!(
		staged.accounts[0].kind,
		veritas_providers::StagedAccountKind::CreditCard
	);
	assert_eq!(staged.transactions[0].amount, Money::from_minor(-45_000));
}

#[test]
fn text_fields_with_markup_and_entities_read_back_whole() {
	let (_, artifact) = ofx_body(&one_account_with_payee("A <b> & \"c\" > d", Some("x&y<z>")));
	let staged = parse_ofx_bytes(&artifact.bytes);
	assert_eq!(
		staged.transactions[0].payee.as_deref(),
		Some("A <b> & \"c\" > d")
	);
	assert_eq!(staged.transactions[0].memo.as_deref(), Some("x&y<z>"));
}

#[test]
fn a_second_export_has_the_same_bytes() {
	let data = example();
	let (a, b) = (
		ynab(&data, &ExportScope::default(), None),
		ynab(&data, &ExportScope::default(), None),
	);
	assert_eq!(a.bytes, b.bytes);
	let (a, b) = (
		ofx(&data, &through_january()),
		ofx(&data, &through_january()),
	);
	assert_eq!(a.bytes, b.bytes);
	let later = OfxExport {
		now: UtcInstant::from_unix_seconds(CLOCK + 60),
		..ofx_provider()
	}
	.export(&data, &through_january(), &ExportOptions::default())
	.unwrap();
	let strip = |bytes: &[u8]| {
		String::from_utf8(bytes.to_vec())
			.unwrap()
			.replace("20260201120000", "")
			.replace("20260201120100", "")
	};
	assert_eq!(
		strip(&later.bytes),
		strip(&a.bytes),
		"only DTSERVER differs"
	);
}

fn assert_entries_dated_1980(bytes: &[u8]) {
	let mut archive = zip::ZipArchive::new(std::io::Cursor::new(bytes.to_vec())).unwrap();
	assert!(archive.len() > 1);
	for i in 0..archive.len() {
		let entry = archive.by_index(i).unwrap();
		let stamp = entry.last_modified().unwrap();
		assert_eq!(
			(
				stamp.year(),
				stamp.month(),
				stamp.day(),
				stamp.hour(),
				stamp.minute(),
				stamp.second()
			),
			(1980, 1, 1, 0, 0, 0),
			"{:?}",
			entry.name()
		);
	}
}

#[test]
fn zip_entries_carry_no_clock_time() {
	let data = example();
	assert_entries_dated_1980(&ynab(&data, &ExportScope::default(), None).bytes);
	assert_entries_dated_1980(&ofx(&data, &ExportScope::default()).bytes);
}

#[test]
fn split_parts_too_large_to_add_are_refused_without_a_panic() {
	let mut data = example();
	data.accounts.insert(
		AccountId::new("elsewhere"),
		account("elsewhere", "Elsewhere", 99.0),
	);
	for (id, minor) in [("c1", i64::MAX), ("c2", 1)] {
		let child = data.transactions.get_mut(&TransactionId::new(id)).unwrap();
		child.account = AccountId::new("elsewhere");
		child.amount = Money::from_minor(minor);
	}
	for result in [
		YnabCsvExport::default().export(&data, &ExportScope::default(), &ExportOptions::default()),
		ofx_provider().export(&data, &ExportScope::default(), &ExportOptions::default()),
	] {
		assert!(matches!(
			result,
			Err(CoreError::Invalid(m)) if m.contains("The split on 2026-01-20 with Costco doesn't add up to its parts.")
		));
	}
}

#[test]
fn an_account_that_does_not_add_up_is_refused_not_plugged() {
	let mut data = example();
	data.transactions
		.get_mut(&TransactionId::new("t4"))
		.unwrap()
		.amount = Money::from_minor(-10_001);
	for result in [
		YnabCsvExport::default().export(&data, &ExportScope::default(), &ExportOptions::default()),
		ofx_provider().export(&data, &ExportScope::default(), &ExportOptions::default()),
	] {
		assert!(matches!(
			result,
			Err(CoreError::Invalid(m)) if m.contains("CHK doesn't add up")
				&& m.contains("The split on 2026-01-20 with Costco doesn't add up to its parts.")
				&& m.ends_with("Nothing was exported.")
		));
	}
}

#[test]
fn a_split_child_that_is_a_transfer_still_closes_in_both_accounts() {
	let mut data = example();
	data.transactions
		.get_mut(&TransactionId::new("c2"))
		.unwrap()
		.payee = Some(PayeeId::new("p-to-sav"));
	let mut leg = with_payee(row("c2-leg", "sav", day(1, 20), 3_000), "p-to-chk");
	leg.transfer = Some(TransactionId::new("c2"));
	add(&mut data, leg);
	let artifact = ynab(&data, &ExportScope::default(), None);
	let files = unzip(&artifact.bytes);
	assert_eq!(
		text(&files, "Accounts/CHK.csv")
			.lines()
			.filter(|line| line.contains("Costco"))
			.collect::<Vec<_>>(),
		["2026-01-20,Costco,,100.00,"],
		"the parent is one row with its total, and its children aren't rows"
	);
	assert!(text(&files, "Accounts/SAV.csv").contains("2026-01-20,Transfer from CHK,,,30.00\n"));
	assert_eq!(has_loss(&artifact, LossKind::SplitsAsTotal), Some(1));
	assert_eq!(
		has_loss(&artifact, LossKind::TransferLinkLost),
		Some(3),
		"the child isn't a row, so only the three transfer rows count"
	);
	let files = unzip(&ofx(&data, &ExportScope::default()).bytes);
	assert!(text(&files, "CHK.ofx").contains("<BALAMT>3654.01</BALAMT>"));
	assert!(text(&files, "SAV.ofx").contains("<BALAMT>230.00</BALAMT>"));
}

#[test]
fn a_negative_opening_balance_is_an_outflow_and_closes() {
	let mut data = empty_budget();
	data.accounts
		.insert(AccountId::new("a"), account("a", "Card", 0.0));
	payee(&mut data, "p-start", "Starting Balance", None);
	let mut start = with_payee(row("open", "a", day(1, 1), -50_000), "p-start");
	start.starting_balance = true;
	add(&mut data, start);
	add(&mut data, row("buy", "a", day(1, 3), -1_250));
	let artifact = ynab(&data, &ExportScope::default(), None);
	let table = text(&unzip(&artifact.bytes), "Accounts/Card.csv");
	assert!(table.contains("2026-01-01,Starting Balance,,500.00,\n"));
	assert_eq!(has_loss(&artifact, LossKind::OpeningRowsOrdinary), Some(1));
	let (body, _) = ofx_body(&data);
	assert!(body.contains(
		"<TRNTYPE>DEBIT</TRNTYPE><DTPOSTED>20260101120000[0:GMT]</DTPOSTED><TRNAMT>-500.00</TRNAMT>"
	));
	assert!(body.contains("<BALAMT>-512.50</BALAMT>"));
}

#[test]
fn tombstoned_rows_and_accounts_are_left_out_and_closed_hidden_ones_stay() {
	let mut data = example();
	data.transactions
		.get_mut(&TransactionId::new("t2"))
		.unwrap()
		.tombstone = true;
	data.accounts
		.get_mut(&AccountId::new("sav"))
		.unwrap()
		.tombstone = true;
	data.accounts
		.get_mut(&AccountId::new("chk"))
		.unwrap()
		.closed = true;
	data.categories
		.get_mut(&CategoryId::new("groceries"))
		.unwrap()
		.hidden = true;
	let artifact = ynab(&data, &ExportScope::default(), None);
	let files = unzip(&artifact.bytes);
	assert_eq!(
		files.keys().filter(|k| k.starts_with("Accounts/")).count(),
		1
	);
	assert!(!text(&files, "Accounts/CHK.csv").contains("Grocer"));
	assert!(text(&files, "Accounts/CHK.csv").contains("Costco"));
}

#[test]
fn reconciliation_and_valuation_rows_are_counted() {
	let mut data = example();
	let adjustment = row("adj", "chk", day(1, 28), 50);
	data.transaction_meta.insert(
		adjustment.id.clone(),
		TransactionMeta {
			adjustment: true,
			..TransactionMeta::default()
		},
	);
	add(&mut data, adjustment);
	let valuation = row("val", "chk", day(1, 29), 75);
	data.value_updates
		.insert(valuation.id.clone(), ValuationId::new("v1"));
	add(&mut data, valuation);
	let mut typed = row("typed", "chk", day(1, 30), 5);
	typed.notes = Some(VALUE_UPDATE_NOTE.to_owned());
	add(&mut data, typed);
	let artifact = ofx(&data, &only(&["chk"]));
	assert_eq!(
		message(&artifact, LossKind::ReconciliationRowsOrdinary),
		"1 reconciliation row is written as an ordinary row."
	);
	assert_eq!(
		message(&artifact, LossKind::ValuationRowsOrdinary),
		"1 valuation row is written as an ordinary row."
	);
}

#[test]
fn xpr_1_1_no_network_no_environment_in_any_output() {
	let manifest = std::fs::read_to_string(
		std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("Cargo.toml"),
	)
	.unwrap();
	for client in [
		"reqwest",
		"hyper",
		"ureq",
		"curl",
		"isahc",
		"surf",
		"attohttpc",
		"http",
		"tokio",
		"native-tls",
		"rustls",
	] {
		assert!(
			!manifest
				.lines()
				.any(|line| line.trim_start().starts_with(&format!("{client} "))
					|| line.trim_start().starts_with(&format!("{client}="))),
			"{client}"
		);
	}
	let data = example();
	let mut outputs = vec![
		ynab(&data, &ExportScope::default(), None).bytes,
		ofx(&data, &ExportScope::default()).bytes,
	];
	for (_, bytes) in unzip(&outputs[0]) {
		outputs.push(bytes);
	}
	for (_, bytes) in unzip(&outputs[1]) {
		outputs.push(bytes);
	}
	let mut forbidden = vec!["fixtures/private".to_owned()];
	forbidden.extend(std::env::var("HOME").ok().filter(|h| h.len() > 1));
	if let Ok(output) = std::process::Command::new("hostname").output() {
		let host = String::from_utf8_lossy(&output.stdout).trim().to_owned();
		if host.len() > 2 {
			forbidden.push(host);
		}
	}
	for bytes in outputs {
		let text = String::from_utf8_lossy(&bytes);
		for needle in &forbidden {
			assert!(!text.contains(needle.as_str()), "{needle}");
		}
	}
}

#[test]
fn hostile_text_is_guarded_quoted_and_read_back() {
	let mut data = empty_budget();
	data.accounts
		.insert(AccountId::new("a"), account("a", &"é".repeat(10_000), 0.0));
	let hostile = [
		"=1+1",
		"+cmd",
		"-2",
		"@SUM(A1)",
		"\ttabbed",
		"\rreturn",
		"a,b",
		"say \"hi\"",
		"line\nbreak",
		"\u{1F600} party \u{1F468}\u{200D}\u{1F469}",
		"  spaced  ",
		"",
	];
	for (i, text) in hostile.iter().enumerate() {
		payee(&mut data, &format!("p{i}"), text, None);
		let mut r = with_payee(
			row(&format!("r{i:02}"), "a", day(1, 1 + i as u32), -100),
			&format!("p{i}"),
		);
		r.notes = Some((*text).to_owned());
		add(&mut data, r);
	}
	let artifact = ynab(&data, &ExportScope::default(), None);
	let files = unzip(&artifact.bytes);
	let name = files
		.keys()
		.find(|k| k.starts_with("Accounts/"))
		.unwrap()
		.clone();
	assert!(name.trim_start_matches("Accounts/").chars().count() <= 84);
	let mut reader = csv::Reader::from_reader(&files[&name][..]);
	let records: Vec<_> = reader.records().map(|r| r.unwrap()).collect();
	assert_eq!(records.len(), hostile.len());
	for (record, original) in records.iter().zip(hostile) {
		let expected = if original.starts_with(['=', '+', '-', '@', '\t', '\r']) {
			format!("'{original}")
		} else {
			original.to_owned()
		};
		assert_eq!(&record[1], expected, "payee {original:?}");
		assert_eq!(&record[2], expected, "memo {original:?}");
		assert_eq!(&record[3], "1.00");
	}
	assert_eq!(has_loss(&artifact, LossKind::GuardedText), Some(12));

	let (body, _) = ofx_body(&data);
	assert!(
		!body
			.chars()
			.any(|c| c < ' ' && !matches!(c, '\t' | '\n' | '\r'))
	);
	let staged = parse_ofx_bytes(body.as_bytes());
	assert_eq!(staged.transactions.len(), hostile.len());
	assert!(
		staged
			.transactions
			.iter()
			.all(|r| r.amount == Money::from_minor(-100))
	);
}

#[test]
fn ids_xml_cannot_carry_become_v_and_their_sha256_oex_e6() {
	let mut data = empty_budget();
	data.accounts
		.insert(AccountId::new("a"), account("a", "A", 0.0));
	let long = "x".repeat(256);
	for (n, id) in ["t1", "", long.as_str(), "form\u{c}feed"]
		.iter()
		.enumerate()
	{
		add(&mut data, row(id, "a", day(1, 1 + n as u32), 100));
	}
	let fitids = |data: &BudgetData| -> Vec<String> {
		let (body, _) = ofx_body(data);
		parse_ofx_bytes(body.as_bytes())
			.transactions
			.iter()
			.map(|r| r.external_id.clone().unwrap())
			.collect()
	};
	let ids = fitids(&data);
	assert_eq!(
		ids,
		[
			"t1".to_owned(),
			"Ve3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855".to_owned(),
			format!("V{}", sha256_hex(long.as_bytes())),
			format!("V{}", sha256_hex("form\u{c}feed".as_bytes())),
		]
	);
	assert!(ids[1..].iter().all(|id| id.chars().count() == 65));
	assert_eq!(fitids(&data), ids, "a second export gives the same FITIDs");
}

#[test]
fn awkward_transaction_ids_still_make_unique_valid_fitids() {
	let mut data = empty_budget();
	data.accounts
		.insert(AccountId::new("a"), account("a", "A", 0.0));
	let long = "x".repeat(400);
	for (n, id) in [long.as_str(), "has\u{1}control", "amp&lt<", "plain"]
		.iter()
		.enumerate()
	{
		add(&mut data, row(id, "a", day(1, 1 + n as u32), 100));
	}
	let (body, _) = ofx_body(&data);
	let staged = parse_ofx_bytes(body.as_bytes());
	let ids: Vec<String> = staged
		.transactions
		.iter()
		.map(|r| r.external_id.clone().unwrap())
		.collect();
	assert_eq!(ids.len(), 4);
	assert!(ids.iter().all(|id| id.chars().count() <= 255));
	assert!(ids.contains(&"plain".to_owned()) && ids.contains(&"amp&lt<".to_owned()));
	assert_eq!(
		ids.iter().collect::<std::collections::BTreeSet<_>>().len(),
		4
	);
}

fn big_budget(accounts: usize, rows_each: usize) -> BudgetData {
	let mut data = empty_budget();
	for a in 0..accounts {
		let id = format!("a{a}");
		data.accounts
			.insert(AccountId::new(&id), account(&id, "Same name", a as f64));
		for r in 0..rows_each {
			let mut t = row(
				&format!("t{a}-{r}"),
				&id,
				CivilDate::new(
					2020 + (r % 6) as i32,
					1 + (r % 12) as u32,
					1 + (r % 28) as u32,
				)
				.unwrap(),
				(r as i64 % 997) - 400,
			);
			t.notes = Some(format!("note {r}"));
			add(&mut data, t);
		}
	}
	data
}

fn timed(label: &str, data: &BudgetData) -> Duration {
	let started = Instant::now();
	let a = ynab(data, &ExportScope::default(), None);
	let b = ofx(data, &ExportScope::default());
	assert!(a.bytes.len() > 1_000 && b.bytes.len() > 1_000, "{label}");
	started.elapsed()
}

#[test]
fn one_export_of_many_same_named_accounts_costs_about_the_same_as_eight_small_ones() {
	let (large, small) = (big_budget(3_000, 10), big_budget(375, 10));
	// A busy machine can slow either side of one run, so the fastest are compared.
	let (mut one, mut eight) = (Duration::MAX, Duration::MAX);
	for _ in 0..3 {
		one = one.min(timed("one", &large));
		eight = eight.min((0..8).map(|_| timed("part", &small)).sum());
	}
	assert!(
		one < eight * 2 + Duration::from_millis(50),
		"3000 same-named accounts took {one:?} against {eight:?} for 8 x 375"
	);
}

#[test]
fn doubling_the_rows_does_not_square_the_time() {
	let small = timed("small", &big_budget(2, 20_000));
	let large = timed("large", &big_budget(2, 80_000));
	assert!(
		large < small * 12 + Duration::from_millis(500),
		"4x the rows took {large:?} against {small:?}"
	);
}

/// Two accounts, a transfer payee and n rows of one kind in the first.
fn with_rows(kind: &str, n: usize) -> BudgetData {
	let mut data = empty_budget();
	data.accounts
		.insert(AccountId::new("chk"), account("chk", "CHK", 0.0));
	data.accounts
		.insert(AccountId::new("sav"), account("sav", "SAV", 1.0));
	payee(&mut data, "p-to-sav", "", Some("sav"));
	payee(&mut data, "p-formula", "=SUM(A1)", None);
	payee(&mut data, "p-long", &"b".repeat(120), None);
	payee(&mut data, "p-bad", "a\u{c}b", None);
	for i in 0..n {
		let id = format!("x{i}");
		let mut t = row(&id, "chk", day(1, 1 + i as u32), -200);
		match kind {
			"split" => {
				t.split = SplitRole::Parent;
				let mut child = row(&format!("{id}-c"), "chk", t.date, -200);
				child.split = SplitRole::Child {
					parent: t.id.clone(),
				};
				add(&mut data, child);
			}
			"transfer" => t.payee = Some(PayeeId::new("p-to-sav")),
			"opening" => t.starting_balance = true,
			"reconciliation" => {
				data.transaction_meta.insert(
					t.id.clone(),
					TransactionMeta {
						adjustment: true,
						..TransactionMeta::default()
					},
				);
			}
			"valuation" => {
				data.value_updates
					.insert(t.id.clone(), ValuationId::new(t.id.as_str()));
			}
			"formula" => t.payee = Some(PayeeId::new("p-formula")),
			"long" => t.payee = Some(PayeeId::new("p-long")),
			"bad" => t.payee = Some(PayeeId::new("p-bad")),
			other => panic!("{other}"),
		}
		add(&mut data, t);
	}
	data
}

#[test]
fn every_loss_line_reads_right_for_one_and_for_two() {
	struct Case {
		id: &'static str,
		kind: LossKind,
		rows: &'static str,
		in_ynab: bool,
		in_ofx: bool,
		one: &'static str,
		two: &'static str,
	}
	let cases = [
		Case {
			id: "XL2",
			kind: LossKind::SplitsAsTotal,
			rows: "split",
			in_ynab: true,
			in_ofx: true,
			one: "1 split transaction is written as one row with its total.",
			two: "2 split transactions are written as one row with their total.",
		},
		Case {
			id: "XL3",
			kind: LossKind::TransferLinkLost,
			rows: "transfer",
			in_ynab: true,
			in_ofx: true,
			one: "1 transfer row is written as an ordinary row, with the other account in the payee. The link is lost.",
			two: "2 transfer rows are written as ordinary rows, with the other account in the payee. The link between them is lost.",
		},
		Case {
			id: "XL4",
			kind: LossKind::OpeningRowsOrdinary,
			rows: "opening",
			in_ynab: true,
			in_ofx: true,
			one: "1 opening-balance row is written as an ordinary row.",
			two: "2 opening-balance rows are written as ordinary rows.",
		},
		Case {
			id: "XL5",
			kind: LossKind::GuardedText,
			rows: "formula",
			in_ynab: true,
			in_ofx: false,
			one: "1 name or note started with a character spreadsheets read as a formula, so it starts with an apostrophe in the file.",
			two: "2 names or notes started with a character spreadsheets read as a formula, so they start with an apostrophe in the file.",
		},
		Case {
			id: "XL6",
			kind: LossKind::TextShortened,
			rows: "long",
			in_ynab: false,
			in_ofx: true,
			one: "1 payee name or note was longer than OFX allows. It was shortened.",
			two: "2 payee names or notes were longer than OFX allows. They were shortened.",
		},
		Case {
			id: "XL7",
			kind: LossKind::CharactersReplaced,
			rows: "bad",
			in_ynab: false,
			in_ofx: true,
			one: "1 character that XML can't hold was replaced with a space.",
			two: "2 characters that XML can't hold were replaced with a space.",
		},
		Case {
			id: "XL10",
			kind: LossKind::ReconciliationRowsOrdinary,
			rows: "reconciliation",
			in_ynab: true,
			in_ofx: true,
			one: "1 reconciliation row is written as an ordinary row.",
			two: "2 reconciliation rows are written as ordinary rows.",
		},
		Case {
			id: "XL11",
			kind: LossKind::ValuationRowsOrdinary,
			rows: "valuation",
			in_ynab: true,
			in_ofx: true,
			one: "1 valuation row is written as an ordinary row.",
			two: "2 valuation rows are written as ordinary rows.",
		},
	];
	for case in cases {
		for (n, expected) in [(1, case.one), (2, case.two)] {
			let data = with_rows(case.rows, n);
			let scope = only(&["chk"]);
			if case.in_ynab {
				let artifact = ynab(&data, &scope, None);
				assert_eq!(
					message(&artifact, case.kind),
					expected,
					"{} YNAB {n}",
					case.id
				);
				assert_eq!(
					has_loss(&artifact, case.kind),
					Some(n),
					"{} YNAB {n}",
					case.id
				);
			}
			if case.in_ofx {
				let artifact = ofx(&data, &scope);
				assert_eq!(
					message(&artifact, case.kind),
					expected,
					"{} OFX {n}",
					case.id
				);
				assert_eq!(
					has_loss(&artifact, case.kind),
					Some(n),
					"{} OFX {n}",
					case.id
				);
			}
		}
		let none = with_rows(case.rows, 0);
		if case.in_ynab {
			assert!(has_loss(&ynab(&none, &only(&["chk"]), None), case.kind).is_none());
		}
		if case.in_ofx {
			assert!(has_loss(&ofx(&none, &only(&["chk"])), case.kind).is_none());
		}
	}
}

#[test]
fn xl5_counts_each_guarded_plan_name_once_however_many_months_it_fills() {
	let mut data = empty_budget();
	group(&mut data, "g1", "=Misc", false, 0.0);
	group(&mut data, "g2", "Fun", false, 1.0);
	category(&mut data, "a", "Alpha", "g1", false, 0.0);
	category(&mut data, "b", "Beta", "g1", false, 1.0);
	category(&mut data, "gym", "-Gym", "g2", false, 0.0);
	category(&mut data, "same", "-Gym", "g2", false, 1.0);
	category(&mut data, "unused", "@Quiet", "g2", false, 2.0);
	let figures: Vec<PlanFigure> = (1..=12)
		.flat_map(|month| {
			["a", "b", "gym", "same"].map(|category| PlanFigure {
				month: YearMonth::new(2026, month).unwrap(),
				category: CategoryId::new(category),
				assigned: Money::from_minor(100),
				activity: Money::ZERO,
				available: Money::from_minor(100),
			})
		})
		.collect();
	let artifact = ynab(&data, &ExportScope::default(), Some(figures));
	assert_eq!(
		has_loss(&artifact, LossKind::GuardedText),
		Some(3),
		"=Misc once, and the two categories named -Gym once each; @Quiet has no record"
	);
	assert_eq!(
		message(&artifact, LossKind::GuardedText),
		"3 names or notes started with a character spreadsheets read as a formula, so they start with an apostrophe in the file."
	);
}

#[test]
fn a_category_in_a_hidden_group_is_hidden_in_the_plan_file() {
	let mut data = empty_budget();
	group(&mut data, "g", "Old", false, 0.0);
	data.category_groups
		.get_mut(&CategoryGroupId::new("g"))
		.unwrap()
		.hidden = true;
	category(&mut data, "c", "Gift", "g", false, 0.0);
	let figures = vec![PlanFigure {
		month: YearMonth::new(2026, 1).unwrap(),
		category: CategoryId::new("c"),
		assigned: Money::from_minor(100),
		activity: Money::ZERO,
		available: Money::from_minor(100),
	}];
	let files = unzip(&ynab(&data, &ExportScope::default(), Some(figures)).bytes);
	assert!(text(&files, "Veritas Plan.csv").contains(",1.00,0.00,1.00,true,false\n"));
}

fn plan_of_size(groups: usize) -> (BudgetData, Vec<PlanFigure>) {
	let mut data = empty_budget();
	let mut figures = Vec::new();
	let month = YearMonth::new(2026, 1).unwrap();
	for g in 0..groups {
		group(
			&mut data,
			&format!("g{g}"),
			&format!("Group {g}"),
			false,
			g as f64,
		);
		for c in 0..4 {
			let id = format!("c{g}-{c}");
			category(
				&mut data,
				&id,
				&format!("Category {c}"),
				&format!("g{g}"),
				false,
				c as f64,
			);
			figures.push(PlanFigure {
				month,
				category: CategoryId::new(&id),
				assigned: Money::from_minor(100),
				activity: Money::ZERO,
				available: Money::from_minor(100),
			});
		}
	}
	(data, figures)
}

fn plan_time((data, figures): &(BudgetData, Vec<PlanFigure>), runs: usize) -> Duration {
	let started = Instant::now();
	for _ in 0..runs {
		let artifact = ynab(data, &ExportScope::default(), Some(figures.clone()));
		assert!(artifact.bytes.len() > 100);
	}
	started.elapsed()
}

/// One plan of 4,000 groups against eight of 500. A cost that grows with groups times
/// categories makes the one slower. Both are timed in turns, so a busy machine slows them alike.
#[test]
fn the_plan_file_grows_linearly_with_groups_times_categories() {
	let (whole, piece) = (plan_of_size(4_000), plan_of_size(500));
	let (mut one, mut eight) = (Duration::MAX, Duration::MAX);
	for _ in 0..15 {
		one = one.min(plan_time(&whole, 1));
		eight = eight.min(plan_time(&piece, 8));
	}
	let ratio = one.as_secs_f64() / eight.as_secs_f64();
	assert!(
		ratio < 2.0,
		"one plan of 4,000 groups took {ratio:.1}x as long as eight of 500 ({one:?} against {eight:?})"
	);
}

#[test]
fn the_plan_file_round_trips_through_the_ynab_import() {
	use veritas_domain::NumberStyle;
	use veritas_providers::ynab::{InputFile, Marks, PlanOutcome, open, read_all};

	let (data, figures) = plan_budget();
	let files = unzip(&ynab(&data, &ExportScope::default(), Some(figures)).bytes);
	let plan = files["Veritas Plan.csv"].clone();
	let register = b"\"Account\",\"Flag\",\"Date\",\"Payee\",\"Category Group/Category\",\"Category Group\",\"Category\",\"Memo\",\"Outflow\",\"Inflow\",\"Cleared\"\n\
		\"Checking\",\"\",\"01/16/2026\",\"Grocer\",\"Everyday: Groceries\",\"Everyday\",\"Groceries\",\"\",\"70.00\",\"0.00\",\"Cleared\"\n"
		.to_vec();
	let inputs = [
		InputFile {
			name: "Register.csv",
			bytes: &register,
		},
		InputFile {
			name: "Veritas Plan.csv",
			bytes: &plan,
		},
	];
	let opened = open(&inputs).unwrap();
	let marks = Marks {
		style: NumberStyle::CommaDot,
		symbol: None,
		code: Some("USD".to_owned()),
	};
	let read = read_all(&opened, &marks, None, CivilDate::new(2026, 12, 7).unwrap()).unwrap();

	assert_eq!(read.plan, PlanOutcome::Read);
	assert_eq!(read.plan_refused, 0);
	assert!(read.blocks.is_empty());
	let mut records: Vec<_> = read
		.plan_records
		.iter()
		.map(|r| {
			(
				r.month.to_string(),
				r.group.as_str(),
				r.category.as_str(),
				r.assigned,
				r.activity,
				r.available,
			)
		})
		.collect();
	records.sort();
	let january = "2026-01".to_owned();
	assert_eq!(
		records,
		[
			(
				january.clone(),
				"Saving",
				"Car Loan",
				20_000,
				-25_000,
				-5_000
			),
			(january.clone(), "Saving", "Rainy Day", 5_000, 0, 5_000),
			(january.clone(), "Usual", "'=HYPERLINK(\"x\")", 100, 0, 100),
			(january, "Usual", "Groceries", 40_000, -7_000, 33_000),
		],
		"each figure lands on its own month, group and category, and the guarded name keeps its apostrophe (YEX-1.6)"
	);
}

#[test]
fn the_account_file_round_trips_through_the_bank_csv_mapper() {
	use veritas_providers::csv_import::{MapperInput, Options, Role, preview};

	let files = unzip(&ynab(&example(), &only(&["chk"]), None).bytes);
	let bytes = files["Accounts/CHK.csv"].clone();
	let options = Options {
		today: CivilDate::new(2026, 12, 7).unwrap(),
		tag_excluded: false,
	};
	let proposed = preview(MapperInput {
		bytes: &bytes,
		mapping: None,
		saved: &[],
		expected: None,
		target_account: Some("CHK"),
		options,
	})
	.unwrap();
	let mut mapping = proposed.mapping.clone();
	mapping.roles = vec![
		Some(Role::Date),
		Some(Role::Payee),
		Some(Role::Memo),
		Some(Role::Debit),
		Some(Role::Credit),
	];
	let mapped = preview(MapperInput {
		bytes: &bytes,
		mapping: Some(mapping),
		saved: &[],
		expected: None,
		target_account: Some("CHK"),
		options,
	})
	.unwrap();

	assert!(mapped.problems.is_empty(), "{:?}", mapped.problems);
	assert!(mapped.refusal_samples.is_empty());
	assert_eq!((mapped.money_in, mapped.money_out), (400_000, 34_599));
	let rows: Vec<(CivilDate, i64)> = mapped
		.sample
		.iter()
		.map(|row| (row.date, row.amount))
		.collect();
	assert_eq!(
		rows,
		vec![
			(day(1, 1), 100_000),
			(day(1, 5), -4_599),
			(day(1, 15), 300_000),
			(day(1, 20), -10_000),
			(day(1, 25), -20_000),
		]
	);
}

#[test]
fn a_fitid_of_exactly_255_characters_is_kept_and_256_is_hashed_counting_characters_not_bytes_oex_2_1()
 {
	let mut data = empty_budget();
	data.accounts
		.insert(AccountId::new("a"), account("a", "A", 0.0));
	let kept = "é".repeat(255);
	let hashed = "é".repeat(256);
	add(&mut data, row(&kept, "a", day(1, 1), 100));
	add(&mut data, row(&hashed, "a", day(1, 2), 100));
	let (body, _) = ofx_body(&data);
	let ids: Vec<String> = parse_ofx_bytes(body.as_bytes())
		.transactions
		.iter()
		.map(|r| r.external_id.clone().unwrap())
		.collect();
	assert_eq!(ids, [kept, format!("V{}", sha256_hex(hashed.as_bytes()))]);
}

/// INT-13, XL14 and XL15.
#[test]
fn interest_is_marked_in_ofx_and_its_settings_are_named_as_left_out() {
	let mut data = example();
	let plain = ofx(&data, &only(&["chk"]));
	assert!(
		!plain
			.losses
			.iter()
			.any(|loss| loss.message.contains("nterest"))
	);
	add(&mut data, row("earned", "chk", day(1, 31), 402));
	let account = AccountId::new("chk");
	let period = InterestPeriod {
		account: account.clone(),
		start: day(1, 1),
		end: day(1, 31),
		status: PeriodStatus::Booked,
		transaction: Some(TransactionId::new("earned")),
		computed: None,
		holds: None,
	};
	data.interest_periods
		.insert((period.account.clone(), period.end), period);
	let rate = AccountRate::first(account, 4_400_000);
	data.account_rates.insert(rate.key(), rate);
	let options = ExportOptions {
		waiting_interest: 2,
		..ExportOptions::default()
	};
	let scope = only(&["chk"]);
	let file = ofx_provider().export(&data, &scope, &options).unwrap();
	let words = String::from_utf8(file.bytes.clone()).unwrap();
	assert_eq!(words.matches("<TRNTYPE>INT</TRNTYPE>").count(), 1);
	assert!(words.contains(
		"<TRNTYPE>INT</TRNTYPE><DTPOSTED>20260131120000[0:GMT]</DTPOSTED><TRNAMT>4.02</TRNAMT>"
	));
	let csv = CsvExport.export(&data, &scope, &options).unwrap();
	let ynab = YnabCsvExport::default()
		.export(&data, &scope, &options)
		.unwrap();
	for file in [file, csv, ynab] {
		let said = |text: &str| file.losses.iter().any(|loss| loss.message == text);
		assert!(said(
			"Interest rates and settings aren't in this file, but the interest already recorded is."
		));
		assert!(said(
			"2 interest entries are waiting and aren't in this file."
		));
	}
}
