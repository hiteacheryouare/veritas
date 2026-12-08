//! docs/finance/ynab-import-export.md XPR, YEX and OEX: the YNAB-compatible
//! CSV zip and the OFX 2.2 export, with the worked examples of XPR-3 and the
//! test notes of XPR-4.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

use std::collections::BTreeMap;
use std::io::Read;
use std::time::{Duration, Instant};

use veritas_domain::{
	Account, AccountId, AccountMeta, BudgetData, BudgetType, Category, CategoryGroup,
	CategoryGroupId, CategoryId, CategoryKind, CategoryMeta, CivilDate, CoreError, Money, Payee,
	PayeeId, SplitRole, Transaction, TransactionId, TransactionMeta, YearMonth, sha256_hex,
};
use veritas_providers::{
	ExportOptions, ExportProvider, ExportScope, ImportInput, ImportOptions, ImportProvider,
	LossKind, OfxExport, OfxImport, PlanContent, PlanFigure, UtcInstant, YnabCsvExport,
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
	OfxExport { now: clock() }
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
		"Categories, splits, budgets, flags and cleared state can't go into YNAB by file. Only date, payee, memo and amount do."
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
		"1 text cell began with = + - @, a tab or a carriage return and got a leading apostrophe."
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
			..CategoryMeta::default()
		},
	);
	data.category_meta.insert(
		CategoryId::new("loan"),
		CategoryMeta {
			kind: Some(CategoryKind::DebtPrincipal),
			archived_on: Some(day(2, 1)),
			..CategoryMeta::default()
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
		 Jan 2026,Usual/'=HYPERLINK(\"\"x\"\"),Usual,'=HYPERLINK(\"\"x\"\"),1.00,0.00,1.00,false,false\n\
		 Jan 2026,Saving/Rainy Day,Saving,Rainy Day,50.00,0.00,50.00,false,false\n\
		 Jan 2026,Saving/Car Loan,Saving,Car Loan,200.00,-250.00,-50.00,true,true\n"
			.replace("Usual/'=HYPERLINK(\"\"x\"\")", "Usual/=HYPERLINK(\"\"x\"\")")
			.replace("Usual,'=HYPERLINK", "Usual,'=HYPERLINK")
	);
	assert_eq!(
		message(&artifact, LossKind::PlanFileScope),
		"The plan file has the categories of expense groups only, which means every group that isn't an income group. Income and To Budget aren't in it, and YNAB can't import it."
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
		"Categories, splits and budgets can't go into an OFX file. Reconciled and cleared state and transfer links can't either."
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
	let error = OfxExport { now: clock() }
		.export(&data, &ExportScope::default(), &ExportOptions::default())
		.unwrap_err();
	assert!(
		matches!(&error, CoreError::Invalid(m) if m == "Choose the budget's currency before exporting to OFX.")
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
	assert!(body.contains("<BALAMT>-1.00</BALAMT>") || body.contains("<BALAMT>1.50</BALAMT>"));
	assert!(body.contains("<DTEND>20270304120000[0:GMT]</DTEND>"));
	assert!(body.contains("<DTASOF>20270304120000[0:GMT]</DTASOF>"));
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

#[test]
fn an_account_that_does_not_add_up_is_refused_not_plugged() {
	let mut data = example();
	data.transactions
		.get_mut(&TransactionId::new("t4"))
		.unwrap()
		.amount = Money::from_minor(-10_001);
	for result in [
		YnabCsvExport::default().export(&data, &ExportScope::default(), &ExportOptions::default()),
		OfxExport { now: clock() }.export(
			&data,
			&ExportScope::default(),
			&ExportOptions::default(),
		),
	] {
		assert!(matches!(result, Err(CoreError::Invalid(m)) if m.contains("CHK doesn't add up")));
	}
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
	let mut valuation = row("val", "chk", day(1, 29), 75);
	valuation.notes = Some("Veritas value update".to_owned());
	add(&mut data, valuation);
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

const SLOW_LIMIT: Duration = Duration::from_secs(10);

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
fn many_rows_and_many_same_named_accounts_export_in_linear_time() {
	let rows = timed("200k rows", &big_budget(4, 50_000));
	assert!(rows < SLOW_LIMIT, "200k rows took {rows:?}");
	let accounts = timed("3000 accounts", &big_budget(3_000, 20));
	assert!(accounts < SLOW_LIMIT, "3000 accounts took {accounts:?}");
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
