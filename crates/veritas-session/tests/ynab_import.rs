//! docs/finance/ynab-import-export.md through a real session: the worked
//! examples YNAB-E1 to E17, the row-count identity (YNAB-8.3), and the
//! rules of YNAB-9.3 and YNAB-12.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod support;

use std::time::Duration;

use support::TempDir;
use veritas_actual::Store;
use veritas_domain::{
	BudgetData, CategoryId, CategoryKind, CivilDate, CoreError, NewAccountKind, NewBudget,
	NumberFormat, NumberStyle, SettingKey, Transaction, YearMonth,
};
use veritas_providers::{ImportOptions, Loss, LossKind, RowStatus};
use veritas_reports::{Period, classify, net_profit};
use veritas_session::import::{Source as OfxSource, preview};
use veritas_session::migration::{self, Confidence, Conversion, Inputs, Suggestion};
use veritas_session::ynab_import::{
	Basics, Blocker, IncomeAnswer, NamedFile, PaymentChoice, Prepared, Source, Spec, YnabImport,
	prepare,
};
use veritas_session::{CancelToken, Session, SessionOptions};

type Live = Session<Store>;

const NOW_MS: f64 = 1_800_000_000_000.0;
const REGISTER_HEAD: &str =
	"Account|Flag|Date|Payee|Category Group|Category|Memo|Outflow|Inflow|Cleared";
const PLAN_HEAD: &str = "Month|Category Group|Category|Assigned|Activity|Available";

fn date(text: &str) -> CivilDate {
	let parts: Vec<u32> = text.split('-').map(|p| p.parse().unwrap()).collect();
	CivilDate::new(i32::try_from(parts[0]).unwrap(), parts[1], parts[2]).unwrap()
}

fn month(text: &str) -> YearMonth {
	YearMonth::parse(text).unwrap()
}

fn today() -> CivilDate {
	date("2026-12-07")
}

fn csv(head: &str, rows: &[&str]) -> Vec<u8> {
	std::iter::once(head)
		.chain(rows.iter().copied())
		.collect::<Vec<_>>()
		.join("\n")
		.replace('|', ",")
		.into_bytes()
}

fn register(rows: &[&str]) -> NamedFile {
	NamedFile {
		name: "My Budget as of 2026-12-01-Register.csv".to_owned(),
		bytes: csv(REGISTER_HEAD, rows),
	}
}

fn plan(rows: &[&str]) -> NamedFile {
	NamedFile {
		name: "My Budget as of 2026-12-01-Plan.csv".to_owned(),
		bytes: csv(PLAN_HEAD, rows),
	}
}

fn types(pairs: &[(&str, NewAccountKind)]) -> Spec {
	Spec {
		account_types: pairs
			.iter()
			.map(|(name, kind)| ((*name).to_owned(), *kind))
			.collect(),
		..Spec::default()
	}
}

fn source(group: &str, category: &str) -> Source {
	Source {
		group: group.to_owned(),
		category: category.to_owned(),
	}
}

use NewAccountKind::{Checking, CreditCard, Investment, Savings};

fn identity(prepared: &Prepared) {
	let summary = &prepared.summary;
	assert_eq!(
		summary.register_records,
		summary.imported + summary.refused,
		"R = I + F"
	);
}

fn message(prepared: &Prepared, kind: LossKind) -> String {
	has(&prepared.losses, kind)
		.unwrap_or_else(|| panic!("no {kind:?} line in {:?}", prepared.losses))
		.message
		.clone()
}

struct World {
	_dir: TempDir,
	session: Live,
}

fn usd() -> NumberFormat {
	NumberFormat {
		currency: Some("USD".to_owned()),
		style: NumberStyle::CommaDot,
		hide_decimals: false,
		symbol_first: true,
		symbol_space: false,
	}
}

fn open_world() -> World {
	let dir = TempDir::new("ynab");
	let path = dir.path().join("Household");
	let budget = NewBudget {
		name: "Household".to_owned(),
		format: usd(),
		retirement_401k: false,
		hsa: false,
		accounts: Vec::new(),
	};
	let session = Live::create_budget(&path, &budget, SessionOptions::default()).unwrap();
	World { _dir: dir, session }
}

fn has(losses: &[Loss], kind: LossKind) -> Option<&Loss> {
	losses.iter().find(|line| line.kind == kind)
}

fn count(losses: &[Loss], kind: LossKind) -> usize {
	has(losses, kind).map_or(0, |line| line.count)
}

impl World {
	fn data(&self) -> &BudgetData {
		self.session.data().unwrap()
	}

	fn prepared(&self, files: &[NamedFile], spec: &Spec) -> Prepared {
		prepare(
			files,
			spec,
			&Basics::from_prefs(&self.data().format),
			today(),
			&CancelToken::default(),
		)
		.unwrap()
	}

	fn import(&mut self, files: &[NamedFile], spec: &Spec) -> Result<(), CoreError> {
		self.session
			.perform(&YnabImport {
				files: files.to_vec(),
				spec: spec.clone(),
				today: today(),
				now_ms: NOW_MS,
				cancel: CancelToken::default(),
			})
			.map(|_| ())
	}

	fn account(&self, name: &str) -> veritas_domain::AccountId {
		self.data()
			.accounts
			.values()
			.find(|account| !account.tombstone && account.name == name)
			.unwrap_or_else(|| panic!("no account {name}"))
			.id
			.clone()
	}

	fn rows(&self, name: &str) -> Vec<Transaction> {
		let id = self.account(name);
		let mut rows: Vec<Transaction> = self
			.data()
			.transactions
			.values()
			.filter(|row| !row.tombstone && row.account == id)
			.cloned()
			.collect();
		rows.sort_by_key(|row| (row.date, row.amount.minor(), row.id.clone()));
		rows
	}

	fn balance(&self, name: &str) -> i64 {
		self.rows(name).iter().map(|row| row.amount.minor()).sum()
	}

	fn category(&self, name: &str) -> Option<CategoryId> {
		self.data()
			.categories
			.values()
			.find(|category| !category.tombstone && category.name == name)
			.map(|category| category.id.clone())
	}

	fn named(&self, name: &str) -> CategoryId {
		self.category(name)
			.unwrap_or_else(|| panic!("no category {name}"))
	}

	fn budget_to_assign(&mut self, at: &str) -> i64 {
		self.session
			.with_sheet(today(), |_, sheet| {
				Ok(sheet.month(month(at)).unwrap().summary.to_budget.minor())
			})
			.unwrap()
	}

	fn available(&mut self, name: &str, at: &str) -> i64 {
		let id = self.named(name);
		self.session
			.with_sheet(today(), |_, sheet| {
				Ok(sheet.category(month(at), &id).unwrap().balance.minor())
			})
			.unwrap()
	}

	fn cells(&self) -> Vec<(YearMonth, String, i64, bool)> {
		self.data()
			.budget_cells
			.values()
			.map(|cell| {
				(
					cell.month,
					self.data().categories[&cell.category].name.clone(),
					cell.budgeted.minor(),
					cell.carryover,
				)
			})
			.collect()
	}
}

const E1_REGISTER: [&str; 8] = [
	"CHK||2026-01-01|Employer|Inflow|Ready to Assign||0.00|3000.00|C",
	"VISA||2026-01-10|Grocer|Usual|Groceries||450.00|0.00|C",
	"VISA||2026-01-15|Diner|Usual|Dining||25.00|0.00|C",
	"CHK||2026-02-01|Employer|Inflow|Ready to Assign||0.00|3000.00|C",
	"CHK||2026-02-03|Grocer|Usual|Groceries||380.00|0.00|C",
	"CHK||2026-02-05|Diner|Usual|Dining||10.00|0.00|C",
	"CHK||2026-02-07|Transfer : VISA|Credit Card Payments|VISA||475.00|0.00|C",
	"VISA||2026-02-07|Transfer : CHK||||0.00|475.00|C",
];

const E1_PLAN: [&str; 6] = [
	"Jan 2026|Usual|Groceries|400.00|-450.00|-50.00",
	"Jan 2026|Usual|Dining|100.00|-25.00|75.00",
	"Feb 2026|Usual|Groceries|400.00|-380.00|20.00",
	"Feb 2026|Usual|Dining|0.00|-10.00|65.00",
	"Jan 2026|Credit Card Payments|VISA|0.00|425.00|425.00",
	"Feb 2026|Credit Card Payments|VISA|50.00|-475.00|0.00",
];

fn e1_files() -> Vec<NamedFile> {
	vec![register(&E1_REGISTER), plan(&E1_PLAN)]
}

fn e1_spec() -> Spec {
	types(&[
		("CHK", NewAccountKind::Checking),
		("VISA", NewAccountKind::CreditCard),
	])
}

fn sorted_cells(world: &World) -> Vec<(YearMonth, String, i64, bool)> {
	let mut cells = world.cells();
	cells.sort();
	cells
}

#[test]
fn ynab_e1_rollover_credit_overspending_and_a_payment_for_two_statements() {
	let mut world = open_world();
	let prepared = world.prepared(&e1_files(), &e1_spec());
	assert!(prepared.blockers.is_empty(), "{:?}", prepared.blockers);
	assert_eq!(count(&prepared.losses, LossKind::YnabPaymentCategories), 1);
	assert!(
		has(&prepared.losses, LossKind::YnabPaymentCategories)
			.unwrap()
			.message
			.starts_with(
				"1 card payment category wasn't imported. $50.00 was assigned to it in 1 month."
			)
	);
	assert_eq!(count(&prepared.losses, LossKind::YnabCategoryCleared), 1);
	assert_eq!(count(&prepared.losses, LossKind::YnabOverspent), 1);
	assert_eq!(prepared.finding_count, 0);
	world.import(&e1_files(), &e1_spec()).unwrap();

	assert!(world.category("VISA").is_none());
	let mut expected = vec![
		(month("2026-01"), "Groceries".to_owned(), 40_000, false),
		(month("2026-01"), "Dining".to_owned(), 10_000, false),
		(month("2026-02"), "Groceries".to_owned(), 40_000, false),
	];
	expected.sort();
	assert_eq!(sorted_cells(&world), expected);

	assert_eq!(world.available("Groceries", "2026-01"), -5_000);
	assert_eq!(world.available("Dining", "2026-01"), 7_500);
	assert_eq!(world.available("Groceries", "2026-02"), 2_000);
	assert_eq!(world.available("Dining", "2026-02"), 6_500);
	assert_eq!(world.budget_to_assign("2026-01"), 250_000);
	assert_eq!(world.budget_to_assign("2026-02"), 505_000);
	assert_eq!(world.balance("CHK"), 513_500);
	assert_eq!(world.balance("VISA"), 0);
	assert_eq!(
		505_000 + 2_000 + 6_500,
		world.balance("CHK") + world.balance("VISA")
	);

	let chk = world.rows("CHK");
	let payment = chk
		.iter()
		.find(|row| row.amount.minor() == -47_500)
		.unwrap();
	assert_eq!(payment.category, None);
	assert!(payment.transfer.is_some());
	assert!(
		world
			.data()
			.transactions
			.values()
			.all(|row| { !world.data().import_sources.contains_key(&row.id) })
	);
}

const RTA: &str = "Inflow|Ready to Assign";

fn start(account: &str, day: &str, group_category: &str, amount: &str) -> String {
	let (out, inflow) = match amount.strip_prefix('-') {
		Some(out) => (out, "0.00"),
		None => ("0.00", amount),
	};
	let (group, category) = group_category.split_once('|').unwrap_or(("", ""));
	format!("{account}||{day}|Starting Balance|{group}|{category}||{out}|{inflow}|C")
}

fn row(account: &str, day: &str, payee: &str, group_category: &str, amount: &str) -> String {
	let (out, inflow) = match amount.strip_prefix('-') {
		Some(out) => (out, "0.00"),
		None => ("0.00", amount),
	};
	let (group, category) = group_category.split_once('|').unwrap_or(("", ""));
	format!("{account}||{day}|{payee}|{group}|{category}||{out}|{inflow}|")
}

fn register_of(rows: &[String]) -> NamedFile {
	let refs: Vec<&str> = rows.iter().map(String::as_str).collect();
	register(&refs)
}

fn totals(world: &mut World, at: &str) -> (i64, i64) {
	let data = world.data().clone();
	let classification = classify(&data);
	let report = net_profit(&data, &classification, Period::month(month(at))).unwrap();
	(report.income.total.minor(), report.expenses.total.minor())
}

#[test]
fn ynab_e2_starting_balances() {
	let mut world = open_world();
	let files = [
		register_of(&[
			start("CHK", "2026-01-01", RTA, "1000.00"),
			start("VISA", "2026-01-01", "", "-200.00"),
			start("SAV", "2026-01-01", "", "5000.00"),
		]),
		plan(&["Jan 2026|Credit Card Payments|VISA|200.00|0.00|200.00"]),
	];
	let mut spec = types(&[("CHK", Checking), ("VISA", CreditCard), ("SAV", Investment)]);
	spec.payment = vec![(
		source("Credit Card Payments", "VISA"),
		PaymentChoice::NotImported,
	)];
	let prepared = world.prepared(&files, &spec);
	assert!(prepared.blockers.is_empty(), "{:?}", prepared.blockers);
	world.import(&files, &spec).unwrap();
	for name in ["CHK", "VISA", "SAV"] {
		assert!(world.rows(name).iter().all(|row| row.starting_balance));
	}
	let starting = world.named("Starting Balances");
	assert_eq!(world.rows("CHK")[0].category, Some(starting.clone()));
	assert_eq!(world.rows("VISA")[0].category, Some(starting));
	assert_eq!(world.rows("SAV")[0].category, None);
	assert_eq!(world.budget_to_assign("2026-01"), 80_000);
	assert_eq!(totals(&mut world, "2026-01").0, 0);
	assert!(world.cells().is_empty());
	assert_eq!(
		world.balance("CHK") + world.balance("VISA") + world.balance("SAV"),
		580_000
	);
}

#[test]
fn ynab_e3_a_transfer_between_on_and_off_budget_keeps_the_on_budget_category() {
	let mut world = open_world();
	let files = [
		register_of(&[
			row(
				"CHK",
				"2026-03-01",
				"Transfer : BRK",
				"Goals|Long-term",
				"-500.00",
			),
			row("BRK", "2026-03-01", "Transfer : CHK", "", "500.00"),
		]),
		plan(&["Mar 2026|Goals|Long-term|500.00|-500.00|0.00"]),
	];
	let spec = types(&[("CHK", Checking), ("BRK", Investment)]);
	let prepared = world.prepared(&files, &spec);
	assert_eq!(count(&prepared.losses, LossKind::YnabSpendingTransfers), 1);
	assert!(
		message(&prepared, LossKind::YnabSpendingTransfers).starts_with(
			"1 transfer between an on-budget and an off-budget account carries a spending category."
		)
	);
	assert_eq!(count(&prepared.losses, LossKind::YnabCategoryCleared), 0);
	assert_eq!(prepared.finding_count, 0);
	world.import(&files, &spec).unwrap();
	let long_term = world.named("Long-term");
	let chk = world.rows("CHK");
	let brk = world.rows("BRK");
	assert_eq!(chk[0].category, Some(long_term));
	assert_eq!(brk[0].category, None);
	assert_eq!(chk[0].transfer.as_ref(), Some(&brk[0].id));
	assert_eq!(brk[0].transfer.as_ref(), Some(&chk[0].id));
	assert_eq!(world.balance("CHK") + world.balance("BRK"), 0);
}

#[test]
fn ynab_e3_two_on_budget_legs_on_different_dates_are_not_paired() {
	let mut world = open_world();
	let files = [register_of(&[
		row("CHK", "2026-03-04", "Transfer : SAV", "", "-100.00"),
		row("SAV", "2026-03-05", "Transfer : CHK", "", "100.00"),
	])];
	let spec = types(&[("CHK", Checking), ("SAV", Savings)]);
	let prepared = world.prepared(&files, &spec);
	assert_eq!(count(&prepared.losses, LossKind::YnabUnpairedTransfers), 2);
	world.import(&files, &spec).unwrap();
	for name in ["CHK", "SAV"] {
		let rows = world.rows(name);
		assert_eq!(rows[0].transfer, None);
		assert_eq!(rows[0].category, None);
	}
	assert_eq!(totals(&mut world, "2026-03").1, 0);
}

#[test]
fn every_transfer_marker_spelling_pairs() {
	for marker in ["Transfer : ", "Transfer: ", "Payment : ", "Payment: "] {
		let mut world = open_world();
		let files = [register_of(&[
			row("CHK", "2026-03-04", &format!("{marker}SAV"), "", "-100.00"),
			row("SAV", "2026-03-04", &format!("{marker}CHK"), "", "100.00"),
		])];
		let spec = types(&[("CHK", Checking), ("SAV", Savings)]);
		world.import(&files, &spec).unwrap();
		let chk = world.rows("CHK");
		let sav = world.rows("SAV");
		assert_eq!(chk[0].transfer.as_ref(), Some(&sav[0].id), "{marker}");
	}
}

#[test]
fn ynab_e4_a_split_comes_over_as_separate_rows() {
	let mut world = open_world();
	let files = [
		register(&[
			"CHK||2026-01-10|Costco|Usual|Groceries|Split (1/2) bulk|70.00|0.00|",
			"CHK||2026-01-10|Costco|Usual|Household|Split (2/2) |30.00|0.00|",
		]),
		plan(&[
			"Jan 2026|Usual|Groceries|100.00|-70.00|30.00",
			"Jan 2026|Usual|Household|50.00|-30.00|20.00",
		]),
	];
	let spec = types(&[("CHK", Checking)]);
	let prepared = world.prepared(&files, &spec);
	assert_eq!(count(&prepared.losses, LossKind::YnabSplitParts), 2);
	assert_eq!(prepared.finding_count, 0);
	world.import(&files, &spec).unwrap();
	let rows = world.rows("CHK");
	let notes: Vec<_> = rows.iter().filter_map(|row| row.notes.as_deref()).collect();
	assert!(notes.contains(&"Split (1/2) bulk") && notes.contains(&"Split (2/2)"));
	assert_eq!(world.balance("CHK"), -10_000);
	assert!(
		rows.iter()
			.all(|row| row.split == veritas_domain::SplitRole::None)
	);
}

#[test]
fn ynab_e5_memo_flag_and_cleared() {
	let mut world = open_world();
	let files = [register(&[
		"CHK|Red|2026-01-10|A|Usual|Dining|Dinner #trip|10.00|0.00|Reconciled",
		"CHK|Pink|2026-01-11|B|Usual|Dining|plain|11.00|0.00|C",
		"CHK||2026-01-12|C|Usual|Dining|odd|12.00|0.00|X",
		"CHK|Blue|2026-01-13|D|Usual|Dining||13.00|0.00|U",
	])];
	let spec = types(&[("CHK", Checking)]);
	let prepared = world.prepared(&files, &spec);
	assert_eq!(count(&prepared.losses, LossKind::YnabReconciled), 1);
	assert_eq!(count(&prepared.losses, LossKind::YnabFlagsUnrecognized), 1);
	assert_eq!(count(&prepared.losses, LossKind::YnabFlagsKept), 2);
	assert_eq!(
		count(&prepared.losses, LossKind::YnabClearedUnrecognized),
		1
	);
	world.import(&files, &spec).unwrap();
	let rows = world.rows("CHK");
	let by_amount = |minor: i64| rows.iter().find(|row| row.amount.minor() == minor).unwrap();
	let first = by_amount(-1_000);
	assert_eq!(first.notes.as_deref(), Some("Dinner #trip #flag-red"));
	assert!(first.cleared && first.reconciled);
	assert_eq!(by_amount(-1_100).notes.as_deref(), Some("plain"));
	assert!(by_amount(-1_100).cleared && !by_amount(-1_100).reconciled);
	assert!(!by_amount(-1_200).cleared);
	assert_eq!(by_amount(-1_300).notes.as_deref(), Some("#flag-blue"));
	assert!(!by_amount(-1_300).cleared);
}

#[test]
fn ynab_e7_a_refund_across_a_month_end() {
	let mut world = open_world();
	let files = [
		register_of(&[
			row("CHK", "2026-01-01", "Employer", RTA, "1000.00"),
			row("CHK", "2026-01-28", "Diner", "Usual|Dining", "-100.00"),
			row("CHK", "2026-02-03", "Diner", "Usual|Dining", "100.00"),
		]),
		plan(&[
			"Jan 2026|Usual|Dining|100.00|-100.00|0.00",
			"Feb 2026|Usual|Dining|0.00|100.00|100.00",
		]),
	];
	let spec = types(&[("CHK", Checking)]);
	let prepared = world.prepared(&files, &spec);
	assert!(prepared.blockers.is_empty());
	assert_eq!(prepared.finding_count, 0);
	world.import(&files, &spec).unwrap();
	assert_eq!(world.available("Dining", "2026-02"), 10_000);
	assert_eq!(totals(&mut world, "2026-02"), (0, -10_000));
}

#[test]
fn ynab_e8_a_category_with_no_history_is_created_and_can_be_hidden() {
	let files = [
		register_of(&[row("CHK", "2026-01-01", "Employer", RTA, "1000.00")]),
		plan(&[
			"Jan 2026|Usual|Old Gym|0.00|0.00|0.00",
			"Feb 2026|Usual|Old Gym|0.00|0.00|0.00",
		]),
	];
	let mut spec = types(&[("CHK", Checking)]);
	let mut world = open_world();
	let prepared = world.prepared(&files, &spec);
	assert_eq!(count(&prepared.losses, LossKind::YnabNoActivity), 1);
	world.import(&files, &spec).unwrap();
	let id = world.named("Old Gym");
	assert!(!world.data().categories[&id].hidden);

	let mut other = open_world();
	spec.hidden = vec![source("Usual", "Old Gym")];
	other.import(&files, &spec).unwrap();
	assert!(other.data().categories[&other.named("Old Gym")].hidden);
}

#[test]
fn ynab_e9_a_later_bank_file_is_matched_against_the_ynab_row() {
	let mut world = open_world();
	let files = e1_files();
	world.import(&files, &e1_spec()).unwrap();
	assert!(world.data().import_sources.is_empty());
	let bank = String::from(
		"OFXHEADER:100\nDATA:OFXSGML\nVERSION:102\nSECURITY:NONE\nENCODING:USASCII\nCHARSET:1252\nCOMPRESSION:NONE\nOLDFILEUID:NONE\nNEWFILEUID:NONE\n\n<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>USD<BANKACCTFROM><BANKID>1<ACCTID>2<ACCTTYPE>CREDITLINE</BANKACCTFROM><BANKTRANLIST>\n<STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20260111<TRNAMT>-450.00<FITID>f1<NAME>Grocer</STMTTRN>\n</BANKTRANLIST></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>\n",
	);
	let shown = preview(
		world.data(),
		OfxSource {
			bytes: bank.as_bytes(),
			file_name: "bank.ofx",
		},
		&world.account("VISA"),
		0,
		&ImportOptions::default(),
		today(),
	)
	.unwrap();
	assert!(
		shown
			.review
			.rows
			.iter()
			.any(|row| matches!(row.status, RowStatus::Matched { .. }))
	);
}

#[test]
fn ynab_e11_name_clashes_block() {
	let world = open_world();
	let two_cases = [register_of(&[
		row("CHK", "2026-01-01", "A", "Bills|Rent", "-10.00"),
		row("CHK", "2026-01-02", "A", "bills|Power", "-10.00"),
	])];
	let spec = types(&[("CHK", Checking)]);
	let blocked = world.prepared(&two_cases, &spec);
	assert!(
		blocked
			.blockers
			.iter()
			.any(|b| matches!(b, Blocker::Names { .. }))
	);

	let clash = [register_of(&[
		row("CHK", "2026-01-01", "Employer", RTA, "100.00"),
		row("CHK", "2026-01-02", "Boss", "income|Salary", "-1.00"),
	])];
	let blocked = world.prepared(&clash, &spec);
	assert!(
		blocked
			.blockers
			.iter()
			.any(|b| matches!(b, Blocker::Names { .. }))
	);

	let edited = Spec {
		income_group_name: Some("Earnings".to_owned()),
		..spec.clone()
	};
	let earnings = [register_of(&[
		row("CHK", "2026-01-01", "Employer", RTA, "100.00"),
		row("CHK", "2026-01-02", "Boss", "earnings|Salary", "-1.00"),
	])];
	assert!(world.prepared(&earnings, &spec).blockers.is_empty());
	assert!(
		world
			.prepared(&earnings, &edited)
			.blockers
			.iter()
			.any(|b| matches!(b, Blocker::Names { .. }))
	);

	let starting = [register_of(&[row(
		"CHK",
		"2026-01-05",
		"Employer",
		"Earnings|Starting Balances",
		"100.00",
	)])];
	let picked = Spec {
		income: IncomeAnswer::Pick(source("Earnings", "Starting Balances")),
		..spec.clone()
	};
	assert!(
		world
			.prepared(&starting, &picked)
			.blockers
			.iter()
			.any(|b| matches!(b, Blocker::Names { .. }))
	);

	let moved = [register_of(&[row(
		"CHK",
		"2026-01-05",
		"Employer",
		"Income|Salary",
		"100.00",
	)])];
	let picked = Spec {
		income: IncomeAnswer::Pick(source("Income", "Salary")),
		..spec
	};
	assert!(world.prepared(&moved, &picked).blockers.is_empty());
}

#[test]
fn ynab_e11_payment_category_evidence() {
	let world = open_world();
	let files = [register_of(&[
		row("CHK", "2026-01-01", "Employer", RTA, "1000.00"),
		row("CHK", "2026-01-02", "Shop", "Bills|VISA", "-10.00"),
		row(
			"CHK",
			"2026-02-07",
			"Transfer : VISA",
			"Credit Card Payments|VISA",
			"-47.50",
		),
		row(
			"VISA",
			"2026-02-07",
			"Transfer : CHK",
			"Credit Card Payments|VISA",
			"47.50",
		),
		row(
			"CHK",
			"2026-02-08",
			"Shop",
			"Credit Card Payments|Platinum",
			"-1.00",
		),
	])];
	let spec = types(&[("CHK", Checking), ("VISA", CreditCard)]);
	let prepared = world.prepared(&files, &spec);
	let evidence = |group: &str, category: &str| {
		prepared
			.analysis
			.sources
			.iter()
			.find(|info| info.source.group == group && info.source.category == category)
			.unwrap()
	};
	let visa = evidence("Credit Card Payments", "VISA");
	assert!(!visa.evidence.structural, "the card's own leg names CHK");
	assert!(visa.evidence.proposal);
	assert_eq!(
		visa.placement,
		veritas_session::ynab_import::Placement::Expense
	);
	let bills_visa = evidence("Bills", "VISA");
	assert!(
		bills_visa.evidence.name_only
			&& bills_visa.evidence.proposal
			&& !bills_visa.evidence.structural,
		"the name matches an account but an ordinary row carries it, so T fails: a proposal, not selected"
	);
	assert_eq!(
		bills_visa.placement,
		veritas_session::ynab_import::Placement::Expense
	);
	let platinum = evidence("Credit Card Payments", "Platinum");
	assert!(platinum.evidence.group_text && platinum.evidence.proposal);
	assert_eq!(
		platinum.placement,
		veritas_session::ynab_import::Placement::Expense
	);
}

#[test]
fn ynab_e12_categorized_rows_in_an_off_budget_account() {
	let mut world = open_world();
	let files = [
		register_of(&[
			row("CHK", "2026-03-02", "Grocer", "Usual|Groceries", "-20.00"),
			row("TRK", "2026-03-09", "Grocer", "Usual|Groceries", "-30.00"),
			start("TRK", "2026-03-01", "Misc|Misc", "1000.00"),
		]),
		plan(&["Mar 2026|Usual|Groceries|60.00|-50.00|10.00"]),
	];
	let spec = types(&[("CHK", Checking), ("TRK", Investment)]);
	let prepared = world.prepared(&files, &spec);
	assert_eq!(count(&prepared.losses, LossKind::CategoriesLeftOff), 1);
	assert!(
		message(&prepared, LossKind::CategoriesLeftOff)
			.starts_with("1 row goes into TRK, which is off budget, so its envelope was left off.")
	);
	assert_eq!(count(&prepared.losses, LossKind::YnabStartingCategory), 1);
	assert_eq!(prepared.finding_count, 2);
	assert!(
		message(&prepared, LossKind::YnabFiguresDiffer)
			.starts_with("2 month figures don't match YNAB's Activity or Available column.")
	);
	let differences: Vec<i64> = prepared
		.findings
		.iter()
		.map(veritas_session::ynab_import::Finding::difference)
		.collect();
	assert_eq!(differences, [3_000, 3_000]);
	world.import(&files, &spec).unwrap();
	assert_eq!(world.balance("TRK"), 97_000);
	assert!(world.rows("TRK").iter().all(|row| row.category.is_none()));
	assert!(world.category("Misc").is_none());

	let typed_on = types(&[("CHK", Checking), ("TRK", Savings)]);
	let closed = world.prepared(&files, &typed_on);
	assert_eq!(closed.finding_count, 0);
}

#[test]
fn ynab_e13_a_chosen_income_category_moves_into_the_income_group() {
	let mut world = open_world();
	let files = [
		register_of(&[row(
			"CHK",
			"2026-01-01",
			"Employer",
			"Earnings|Paycheck",
			"3000.00",
		)]),
		plan(&[
			"Jan 2026|Usual|Groceries|2500.00|0.00|2500.00",
			"Jan 2026|Earnings|Paycheck|50.00|3000.00|0.00",
			"Mar 2026|Earnings|Paycheck|-20.00|0.00|0.00",
		]),
	];
	let mut spec = types(&[("CHK", Checking)]);
	let blocked = world.prepared(&files, &spec);
	assert!(blocked.blockers.contains(&Blocker::Income));
	assert!(world.import(&files, &spec).is_err());
	spec.income = IncomeAnswer::Pick(source("Earnings", "Paycheck"));
	let prepared = world.prepared(&files, &spec);
	assert!(prepared.blockers.is_empty(), "{:?}", prepared.blockers);
	assert_eq!(
		message(&prepared, LossKind::YnabIncomeAssigned),
		"$30.00 was assigned to Paycheck, an income category, in 2 months. Income categories have no budget cells, so it wasn't imported."
	);
	assert_eq!(prepared.finding_count, 0);
	world.import(&files, &spec).unwrap();
	let paycheck = world.named("Paycheck");
	let category = &world.data().categories[&paycheck];
	assert!(category.is_income);
	let group = &world.data().category_groups[&category.group];
	assert!(group.is_income && group.name == "Income");
	assert!(world.category("Income").is_none());
	assert!(
		world
			.data()
			.category_groups
			.values()
			.all(|g| g.tombstone || g.name != "Earnings")
	);
	assert_eq!(world.cells().len(), 1);
	assert_eq!(world.budget_to_assign("2026-01"), 50_000);
}

fn e14_positive(extra: &[String]) -> Vec<NamedFile> {
	let mut rows = vec![
		row(
			"CHK",
			"2026-01-05",
			"Employer",
			"Earnings|Side jobs",
			"300.00",
		),
		row("CHK", "2026-01-06", "Gift", "", "50.00"),
	];
	rows.extend(extra.iter().cloned());
	vec![register_of(&rows)]
}

#[test]
fn ynab_e14_a_file_with_no_income_category() {
	let mut world = open_world();
	let files = e14_positive(&[]);
	let spec = types(&[("CHK", Checking)]);
	let blocked = world.prepared(&files, &spec);
	assert!(blocked.blockers.contains(&Blocker::Income));
	assert_eq!(blocked.analysis.income.candidates.len(), 1);

	let none = Spec {
		income: IncomeAnswer::NoneOfThese,
		..spec.clone()
	};
	let prepared = world.prepared(&files, &none);
	assert!(
		message(&prepared, LossKind::YnabRowsReduceSpending)
			.starts_with("1 row enters an account and will reduce spending in Side jobs.")
	);
	world.import(&files, &none).unwrap();
	assert_eq!(totals(&mut world, "2026-01"), (0, -35_000));
	assert_eq!(world.balance("CHK"), 35_000);

	let mut picked_world = open_world();
	let pick = Spec {
		income: IncomeAnswer::Pick(source("Earnings", "Side jobs")),
		..spec.clone()
	};
	let prepared = picked_world.prepared(&files, &pick);
	assert!(has(&prepared.losses, LossKind::YnabRowsReduceSpending).is_none());
	picked_world.import(&files, &pick).unwrap();
	assert_eq!(totals(&mut picked_world, "2026-01"), (30_000, -5_000));

	let mut gift_world = open_world();
	let gift = [register_of(&[row(
		"CHK",
		"2026-01-06",
		"Gift",
		"",
		"50.00",
	)])];
	assert!(gift_world.prepared(&gift, &spec).blockers.is_empty());
	gift_world.import(&gift, &spec).unwrap();
	assert_eq!(totals(&mut gift_world, "2026-01").1, -5_000);
	assert_eq!(gift_world.balance("CHK"), 5_000);
}

#[test]
fn ynab_e14_two_listed_categories_one_picked() {
	let mut world = open_world();
	let files = [register_of(&[
		row(
			"CHK",
			"2026-01-05",
			"Employer",
			"Earnings|Paycheck",
			"2000.00",
		),
		row(
			"CHK",
			"2026-01-06",
			"Client",
			"Earnings|Side jobs",
			"300.00",
		),
	])];
	let spec = Spec {
		income: IncomeAnswer::Pick(source("Earnings", "Paycheck")),
		..types(&[("CHK", Checking)])
	};
	let prepared = world.prepared(&files, &spec);
	assert!(
		message(&prepared, LossKind::YnabRowsReduceSpending)
			.starts_with("1 row enters an account and will reduce spending in Side jobs.")
	);
	world.import(&files, &spec).unwrap();
	assert_eq!(totals(&mut world, "2026-01"), (200_000, -30_000));
	assert_eq!(world.balance("CHK"), 230_000);
}

#[test]
fn ynab_e14_an_off_budget_row_does_not_ask() {
	let mut world = open_world();
	let files = [register_of(&[
		row("CHK", "2026-01-06", "Gift", "", "50.00"),
		row(
			"TRK",
			"2026-01-07",
			"Client",
			"Earnings|Side jobs",
			"300.00",
		),
	])];
	let spec = types(&[("CHK", Checking), ("TRK", Investment)]);
	let prepared = world.prepared(&files, &spec);
	assert!(prepared.blockers.is_empty(), "{:?}", prepared.blockers);
	assert!(has(&prepared.losses, LossKind::YnabRowsReduceSpending).is_none());
	assert_eq!(count(&prepared.losses, LossKind::CategoriesLeftOff), 1);
	world.import(&files, &spec).unwrap();
	assert!(world.category("Side jobs").is_none());
	assert_eq!(totals(&mut world, "2026-01").1, -5_000);
	assert_eq!(
		(world.balance("CHK"), world.balance("TRK")),
		(5_000, 30_000)
	);

	let on_budget = types(&[("CHK", Checking), ("TRK", Savings)]);
	let asked = world.prepared(&files, &on_budget);
	assert!(asked.blockers.contains(&Blocker::Income));
}

#[test]
fn ynab_e15_refused_records_in_both_files() {
	let mut world = open_world();
	let files = [
		register(&[
			"CHK||2026-01-01|A|Usual|Dining||1.00|0.00|",
			"",
			"CHK||2026-01-02|B|Usual|Dining||2.00|0.00|",
			"CHK||2026-01-03|C|Usual|Dining||3.00|3.00|",
			"CHK||2026-01-04|D|Usual|Dining||4.00|0.00|",
		]),
		plan(&[
			"Jan 2026|Usual|Dining|abc|-10.00|0.00",
			"Jan 2026|Usual|Dining|1.00",
		]),
	];
	let spec = types(&[("CHK", Checking)]);
	let prepared = world.prepared(&files, &spec);
	assert_eq!(prepared.summary.register_records, 4);
	assert_eq!(prepared.summary.imported, 3);
	assert_eq!(prepared.summary.refused, 1);
	identity(&prepared);
	assert_eq!(
		count(&prepared.losses, LossKind::YnabPlanRecordsUnreadable),
		2
	);
	world.import(&files, &spec).unwrap();
	assert_eq!(world.rows("CHK").len(), 3);
}

#[test]
fn ynab_e16_transfer_legs_and_an_unpaired_leg_in_an_off_budget_account() {
	let mut world = open_world();
	let files = [register_of(&[
		row(
			"CHK",
			"2026-03-01",
			"Transfer : SAV",
			"Usual|Groceries",
			"-200.00",
		),
		row(
			"SAV",
			"2026-03-01",
			"Transfer : CHK",
			"Usual|Misc",
			"200.00",
		),
		row("SAV", "2026-03-10", "Transfer : CHK", "Usual|Misc", "50.00"),
	])];
	let spec = types(&[("CHK", Checking), ("SAV", Investment)]);
	let prepared = world.prepared(&files, &spec);
	assert_eq!(count(&prepared.losses, LossKind::YnabCategoryCleared), 1);
	assert_eq!(count(&prepared.losses, LossKind::CategoriesLeftOff), 1);
	assert_eq!(count(&prepared.losses, LossKind::YnabUnpairedTransfers), 1);
	assert_eq!(count(&prepared.losses, LossKind::YnabSpendingTransfers), 1);
	assert_eq!(prepared.summary.imported, 3);
	identity(&prepared);
	world.import(&files, &spec).unwrap();
	assert_eq!(
		(world.balance("CHK"), world.balance("SAV")),
		(-20_000, 25_000)
	);
}

#[test]
fn ynab_e17_a_plan_file_refused_as_a_whole() {
	let mut world = open_world();
	let refused = NamedFile {
		name: "My Budget-Plan.csv".to_owned(),
		bytes: "Month,Category Group,Category,Assigned,Activity
Jan 2026,Usual,Dining,1.00,0.00
"
		.as_bytes()
		.to_vec(),
	};
	let files = [
		register_of(&[start("CHK", "2026-01-01", RTA, "500.00")]),
		refused,
	];
	let spec = types(&[("CHK", Checking)]);
	let prepared = world.prepared(&files, &spec);
	assert_eq!(
		message(&prepared, LossKind::YnabPlanRefused),
		"We couldn't use the plan file because it's missing a column it needs (available), so no assigned amounts were imported."
	);
	assert!(has(&prepared.losses, LossKind::YnabNoPlanFile).is_none());
	assert!(has(&prepared.losses, LossKind::YnabPlanRecordsUnreadable).is_none());
	assert_eq!(prepared.finding_count, 0);
	assert_eq!(
		(
			prepared.summary.register_records,
			prepared.summary.imported,
			prepared.summary.refused
		),
		(1, 1, 0)
	);
	world.import(&files, &spec).unwrap();
	assert!(world.cells().is_empty());
	assert_eq!(world.budget_to_assign("2026-01"), 50_000);
}

#[test]
fn a_register_alone_says_there_is_no_plan_file() {
	let world = open_world();
	let files = [register_of(&[start("CHK", "2026-01-01", RTA, "500.00")])];
	let prepared = world.prepared(&files, &types(&[("CHK", Checking)]));
	assert_eq!(count(&prepared.losses, LossKind::YnabNoPlanFile), 1);
	assert_eq!(prepared.finding_count, 0);
}

#[test]
fn accounts_with_no_type_block_the_import() {
	let mut world = open_world();
	let files = e1_files();
	let blocked = world.prepared(&files, &types(&[("CHK", Checking)]));
	assert!(blocked.blockers.iter().any(|b| matches!(
		b,
		Blocker::AccountTypes { accounts } if accounts == &["VISA".to_owned()]
	)));
	assert!(world.import(&files, &types(&[("CHK", Checking)])).is_err());
	assert!(world.data().accounts.values().all(|a| a.tombstone));
}

#[test]
fn a_ynab_import_needs_a_budget_with_no_accounts() {
	let mut world = open_world();
	let files = e1_files();
	world.import(&files, &e1_spec()).unwrap();
	assert!(world.import(&files, &e1_spec()).is_err());
}

#[test]
fn a_file_symbol_that_differs_from_the_budgets_needs_confirmation() {
	let mut world = open_world();
	let files = [register(&[
		"CHK||2026-01-01|A|Inflow|Ready to Assign||\u{20ac}0.00|\u{20ac}5.00|",
	])];
	let spec = types(&[("CHK", Checking)]);
	let blocked = world.prepared(&files, &spec);
	assert!(
		blocked
			.blockers
			.iter()
			.any(|b| matches!(b, Blocker::Currency { .. }))
	);
	let confirmed = Spec {
		confirm_currency: true,
		..spec
	};
	assert!(world.prepared(&files, &confirmed).blockers.is_empty());
	world.import(&files, &confirmed).unwrap();
	assert_eq!(world.balance("CHK"), 500);
}

#[test]
fn an_ambiguous_date_order_blocks_until_it_is_chosen() {
	let mut world = open_world();
	let files = [register(&[
		"CHK||02/07/2019|A|Inflow|Ready to Assign||0.00|1.00|",
		"CHK||11/03/2020|B|Inflow|Ready to Assign||0.00|2.00|",
	])];
	let spec = types(&[("CHK", Checking)]);
	let blocked = world.prepared(&files, &spec);
	assert!(blocked.blockers.contains(&Blocker::DateOrder));
	let chosen = Spec {
		date_order: Some(veritas_providers::csv_import::DateFormat::DayMonthYear),
		..spec
	};
	world.import(&files, &chosen).unwrap();
	let rows = world.rows("CHK");
	assert_eq!(rows[0].date, date("2019-07-02"));
	assert_eq!(rows[1].date, date("2020-03-11"));
}

#[test]
fn nothing_is_written_with_a_savings_or_debt_kind_a_tag_or_an_import_source() {
	let mut world = open_world();
	world.import(&e1_files(), &e1_spec()).unwrap();
	let data = world.data();
	for (id, meta) in &data.category_meta {
		if data.categories.get(id).is_some_and(|c| !c.tombstone) {
			assert!(
				matches!(
					meta.kind,
					Some(
						veritas_domain::CategoryKind::Income
							| veritas_domain::CategoryKind::Expense
					)
				),
				"{id:?}"
			);
		}
	}
	assert!(data.tags.is_empty());
	assert!(data.import_sources.is_empty());
}

#[test]
fn an_income_category_stores_the_income_kind_and_an_expense_category_stores_none() {
	let mut world = open_world();
	world.import(&e1_files(), &e1_spec()).unwrap();
	let data = world.data();
	let (mut income, mut expense) = (0, 0);
	for category in data.categories.values().filter(|c| !c.tombstone) {
		let in_income_group = data
			.category_groups
			.get(&category.group)
			.is_some_and(|group| group.is_income);
		let stored = data
			.category_meta
			.get(&category.id)
			.and_then(|meta| meta.kind);
		if in_income_group {
			assert_eq!(
				stored,
				Some(veritas_domain::CategoryKind::Income),
				"{category:?}"
			);
			income += 1;
		} else {
			assert_eq!(stored, None, "{category:?}");
			expense += 1;
		}
	}
	assert!(income > 0 && expense > 0);
}

fn big_register(rows: usize) -> Vec<NamedFile> {
	let mut lines = Vec::with_capacity(rows + 1);
	lines.push(row("CHK", "2020-01-01", "Employer", RTA, "100000.00"));
	for n in 0..rows {
		let day = 1 + n % 28;
		let month = 1 + (n / 28) % 12;
		let year = 2020 + (n / 336) % 6;
		let (account, other) = if n % 7 == 0 {
			("CHK", "SAV")
		} else {
			("CHK", "")
		};
		if other.is_empty() {
			lines.push(row(
				account,
				&format!("{year}-{month:02}-{day:02}"),
				&format!("Payee {}", n % 500),
				&format!("Group {}|Category {}", n % 12, n % 60),
				"-1.00",
			));
		} else {
			let date = format!("{year}-{month:02}-{day:02}");
			lines.push(row("CHK", &date, "Transfer : SAV", "", "-2.00"));
			lines.push(row("SAV", &date, "Transfer : CHK", "", "2.00"));
		}
	}
	vec![register_of(&lines)]
}

fn timed(rows: usize) -> (Duration, Duration) {
	let files = big_register(rows);
	let spec = types(&[("CHK", Checking), ("SAV", Savings)]);
	let mut world = open_world();
	let started = std::time::Instant::now();
	let prepared = world.prepared(&files, &spec);
	let prepare_time = started.elapsed();
	assert!(prepared.blockers.is_empty(), "{:?}", prepared.blockers);
	identity(&prepared);
	let started = std::time::Instant::now();
	world.import(&files, &spec).unwrap();
	(prepare_time, started.elapsed())
}

/// The small and large runs take turns and the best of three is kept for each, so a burst of load
/// on a busy machine slows one try rather than deciding the ratio.
#[test]
fn the_import_grows_in_step_with_the_file() {
	let best = |a: (Duration, Duration), b: (Duration, Duration)| (a.0.min(b.0), a.1.min(b.1));
	let (mut small, mut large) = (
		(Duration::MAX, Duration::MAX),
		(Duration::MAX, Duration::MAX),
	);
	for _ in 0..3 {
		small = best(small, timed(2_000));
		large = best(large, timed(8_000));
	}
	let ((prepare_small, import_small), (prepare_large, import_large)) = (small, large);
	let limit = Duration::from_secs(60);
	assert!(prepare_large < limit && import_large < limit);
	let slack = Duration::from_millis(50);
	assert!(
		prepare_large < prepare_small * 12 + slack,
		"4x the rows took {prepare_large:?} against {prepare_small:?}"
	);
	assert!(
		import_large < import_small * 12 + slack,
		"4x the rows took {import_large:?} against {import_small:?}"
	);
}

/// A register with `categories` different categories spread over `groups` groups, and a spec that
/// hides and keeps every one of them, so the request grows with the categories too.
fn many_categories(categories: usize, groups: usize) -> (Vec<NamedFile>, Spec) {
	let lines: Vec<String> = (0..categories)
		.map(|n| {
			row(
				"CHK",
				"2026-03-02",
				"Shop",
				&format!("Group {}|Category {n}", n % groups),
				"-1.00",
			)
		})
		.collect();
	let mut spec = types(&[("CHK", Checking)]);
	for n in 0..categories {
		let named = source(&format!("Group {}", n % groups), &format!("Category {n}"));
		spec.hidden.push(named.clone());
		spec.payment.push((named, PaymentChoice::Keep));
	}
	(vec![register_of(&lines)], spec)
}

fn preview_time(files: &[NamedFile], spec: &Spec) -> Duration {
	let started = std::time::Instant::now();
	let prepared = prepare(
		files,
		spec,
		&Basics::from_format(&usd()),
		today(),
		&CancelToken::default(),
	)
	.unwrap();
	let took = started.elapsed();
	assert!(prepared.blockers.is_empty(), "{:?}", prepared.blockers);
	took
}

/// One preview of `whole` against eight of `whole / 8`, summed. While the work is linear the two
/// cost the same; a loop over every pair, or a lookup that walks a list, makes the single preview
/// slower. Both are timed in turns and the best of five is kept, so a busy machine slows them alike.
fn linear_in(what: &str, make: impl Fn(usize) -> (Vec<NamedFile>, Spec), whole: usize) {
	let big = make(whole);
	let pieces: Vec<_> = (0..8).map(|_| make(whole / 8)).collect();
	let (mut one, mut eight) = (Duration::MAX, Duration::MAX);
	for _ in 0..5 {
		one = one.min(preview_time(&big.0, &big.1));
		eight = eight.min(
			pieces
				.iter()
				.map(|(files, spec)| preview_time(files, spec))
				.sum(),
		);
	}
	let ratio = one.as_secs_f64() / eight.as_secs_f64();
	assert!(
		ratio < 1.5,
		"one preview of {whole} {what} took {ratio:.1}x as long as eight of {} ({one:?} against {eight:?})",
		whole / 8
	);
}

#[test]
fn preview_time_grows_linearly_with_the_categories_and_groups() {
	linear_in("categories in one group", |n| many_categories(n, 1), 8_000);
	linear_in(
		"categories in as many groups",
		|n| many_categories(n, n),
		8_000,
	);
}

/// `pairs` transfers of the same amount on the same day between the same two accounts, so every
/// leg has every other leg as a candidate partner.
fn alike_transfers(pairs: usize) -> (Vec<NamedFile>, Spec) {
	let mut lines = Vec::with_capacity(pairs * 2);
	for _ in 0..pairs {
		lines.push(row("CHK", "2026-03-02", "Transfer : SAV", "", "-1.00"));
	}
	for _ in 0..pairs {
		lines.push(row("SAV", "2026-03-02", "Transfer : CHK", "", "1.00"));
	}
	(
		vec![register_of(&lines)],
		types(&[("CHK", Checking), ("SAV", Savings)]),
	)
}

#[test]
fn preview_time_grows_linearly_with_alike_transfer_legs() {
	linear_in("alike transfer pairs", alike_transfers, 8_000);
}

#[test]
fn a_token_cancelled_before_the_call_makes_prepare_answer_cancelled() {
	let (files, spec) = many_categories(50, 5);
	let cancel = CancelToken::default();
	cancel.cancel();
	let outcome = prepare(
		&files,
		&spec,
		&Basics::from_format(&usd()),
		today(),
		&cancel,
	);
	assert!(matches!(outcome, Err(CoreError::Cancelled)));
}

/// The analysis looks at the token inside its loops, not only between its phases: counting the looks
/// over 5,000 records shows them, and stopping at any one of them cancels the preview.
#[test]
fn a_token_cancelled_in_the_middle_of_the_analysis_stops_it() {
	let (files, spec) = many_categories(5_000, 50);
	let basics = Basics::from_format(&usd());
	let counting = CancelToken::default();
	prepare(&files, &spec, &basics, today(), &counting).unwrap();
	let looks = counting.checks_made();
	assert!(
		looks >= 30,
		"only {looks} looks at the token over 5,000 records"
	);
	for stop in (0..looks).step_by(3).chain([looks - 1]) {
		let token = CancelToken::cancelling_after(stop);
		let outcome = prepare(&files, &spec, &basics, today(), &token);
		assert!(
			matches!(outcome, Err(CoreError::Cancelled)),
			"stopping after {stop} of {looks} looks was not noticed"
		);
	}
}

#[test]
fn totals_across_accounts_are_checked_too() {
	let world = open_world();
	let spec = types(&[("CHK", Checking), ("SAV", Savings)]);
	let largest = "22517998136852.47";
	let mut lines: Vec<String> = Vec::new();
	for _ in 0..4_095 {
		lines.push(row("CHK", "2026-03-02", "Windfall", "|", largest));
		lines.push(row("SAV", "2026-03-02", "Windfall", "|", largest));
	}
	let refused = prepare(
		&[register_of(&lines)],
		&spec,
		&Basics::from_prefs(&world.data().format),
		today(),
		&CancelToken::default(),
	);
	match refused {
		Err(CoreError::Invalid(text)) => {
			assert!(text.contains("more than we can hold"), "{text}")
		}
		other => panic!("{:?}", other.map(|prepared| prepared.summary)),
	}
}

fn command(files: Vec<NamedFile>, spec: Spec) -> YnabImport {
	YnabImport {
		files,
		spec,
		today: today(),
		now_ms: NOW_MS,
		cancel: CancelToken::default(),
	}
}

#[test]
fn a_new_budget_is_made_from_the_export() {
	let dir = TempDir::new("ynab-create");
	let path = dir.path().join("From YNAB");
	let session = Live::create_ynab_budget_until(
		&path,
		"From YNAB",
		&usd(),
		&command(e1_files(), e1_spec()),
		SessionOptions::default(),
		&CancelToken::default(),
	)
	.unwrap();
	let data = session.data().unwrap();
	assert_eq!(data.accounts.values().filter(|a| !a.tombstone).count(), 2);
	assert!(
		data.categories
			.values()
			.any(|c| !c.tombstone && c.name == "Groceries")
	);
	assert!(
		data.categories
			.values()
			.all(|c| c.tombstone || c.name != "Rent")
	);
}

#[test]
fn a_refused_export_leaves_no_budget_behind() {
	let dir = TempDir::new("ynab-refused");
	let path = dir.path().join("From YNAB");
	let blocked = Live::create_ynab_budget_until(
		&path,
		"From YNAB",
		&usd(),
		&command(e1_files(), types(&[("CHK", Checking)])),
		SessionOptions::default(),
		&CancelToken::default(),
	);
	assert!(blocked.is_err());
	assert!(!path.exists());
	assert!(dir.entries().is_empty(), "{:?}", dir.entries());

	let cancel = CancelToken::default();
	cancel.cancel();
	let cancelled = Live::create_ynab_budget_until(
		&path,
		"From YNAB",
		&usd(),
		&command(e1_files(), e1_spec()),
		SessionOptions::default(),
		&cancel,
	);
	assert!(matches!(cancelled, Err(CoreError::Cancelled)));
	assert!(!path.exists());
}

#[test]
fn legs_one_day_apart_are_offered_as_transfers_after_the_import() {
	let mut world = open_world();
	let files = [register_of(&[
		row("CHK", "2026-03-31", "Transfer : SAV", "", "-100.00"),
		row("SAV", "2026-04-01", "Transfer : CHK", "", "100.00"),
		row("CHK", "2026-03-05", "Shop", "", "-5.00"),
	])];
	let spec = types(&[("CHK", Checking), ("SAV", Savings)]);
	world.import(&files, &spec).unwrap();
	let pairs = veritas_session::ynab_import::transfer_pairs(world.data(), today()).unwrap();
	assert_eq!(pairs.len(), 1);
	let chk = world.rows("CHK");
	let out = chk
		.iter()
		.find(|row| row.amount.minor() == -10_000)
		.unwrap();
	assert_eq!(pairs[0].first, out.id);
}

#[test]
fn rows_that_came_from_a_bank_file_are_never_offered_as_transfer_legs() {
	let mut world = open_world();
	let files = [register_of(&[
		row("CHK", "2026-03-31", "Transfer : SAV", "", "-100.00"),
		row("SAV", "2026-04-01", "Transfer : CHK", "", "100.00"),
	])];
	let spec = types(&[("CHK", Checking), ("SAV", Savings)]);
	world.import(&files, &spec).unwrap();
	let mut data = world.data().clone();
	assert_eq!(
		veritas_session::ynab_import::transfer_pairs(&data, today())
			.unwrap()
			.len(),
		1
	);
	let leg = world.rows("CHK")[0].id.clone();
	data.import_sources.insert(
		leg,
		veritas_domain::ImportSource {
			provider: "ofx".to_owned(),
			account: world.account("CHK"),
			external_id: Some("f1".to_owned()),
			fingerprint: None,
			batch: "b1".to_owned(),
		},
	);
	assert!(
		veritas_session::ynab_import::transfer_pairs(&data, today())
			.unwrap()
			.is_empty()
	);
}

#[test]
fn a_hidden_income_pick_is_hidden_by_the_group_it_came_from() {
	let files = [
		register_of(&[row(
			"CHK",
			"2026-01-01",
			"Employer",
			"Earnings|Paycheck",
			"3000.00",
		)]),
		plan(&["Jan 2026|Earnings|Paycheck|0.00|3000.00|0.00"]),
	];
	let mut spec = types(&[("CHK", Checking)]);
	spec.income = IncomeAnswer::Pick(source("Earnings", "Paycheck"));
	spec.hidden = vec![source("Earnings", "Paycheck")];
	let mut world = open_world();
	world.import(&files, &spec).unwrap();
	assert!(world.data().categories[&world.named("Paycheck")].hidden);
}

#[test]
fn ynab_e18_a_category_with_no_group() {
	let mut world = open_world();
	let files = [register_of(&[
		start("CHK", "2026-03-01", "|Rent", "500.00"),
		row("CHK", "2026-03-02", "Landlord", "|Rent", "-1200.00"),
		row("CHK", "2026-03-03", "Employer", RTA, "3000.00"),
		row("CHK", "2026-03-04", "Cafe", "Fun|", "-15.00"),
		row("SAV", "2026-03-05", "Interest", "|Rent", "2.50"),
	])];
	let spec = types(&[("CHK", Checking), ("SAV", Investment)]);
	let prepared = world.prepared(&files, &spec);
	identity(&prepared);
	assert!(prepared.blockers.is_empty(), "{:?}", prepared.blockers);
	assert_eq!(prepared.summary.register_records, 5);
	assert_eq!(prepared.summary.imported, 5);
	assert_eq!(prepared.summary.refused, 0);
	assert_eq!(
		count(&prepared.losses, LossKind::YnabCategoryWithoutGroup),
		1
	);
	assert_eq!(
		message(&prepared, LossKind::YnabCategoryWithoutGroup),
		"1 row had a category but no category group. It's imported with no category."
	);
	assert_eq!(count(&prepared.losses, LossKind::YnabStartingCategory), 1);
	assert_eq!(count(&prepared.losses, LossKind::CategoriesLeftOff), 1);
	assert_eq!(count(&prepared.losses, LossKind::YnabCategoryCleared), 0);
	assert_eq!(prepared.summary.money_in, 350_250);
	assert_eq!(prepared.summary.money_out, 121_500);
	assert!(
		prepared.analysis.sources.is_empty(),
		"no group, no source category"
	);

	world.import(&files, &spec).unwrap();
	assert_eq!(world.balance("CHK"), 228_500);
	assert_eq!(world.balance("SAV"), 250);
	assert!(world.category("Rent").is_none());
	assert!(world.category("Fun").is_none());
	let landlord = world
		.rows("CHK")
		.into_iter()
		.find(|row| row.amount.minor() == -120_000)
		.unwrap();
	assert!(landlord.category.is_none());
	let employer = world
		.rows("CHK")
		.into_iter()
		.find(|row| row.amount.minor() == 300_000)
		.unwrap();
	assert_eq!(employer.category, Some(world.named("Income")));
}

#[test]
fn a_whitespace_group_counts_as_empty_and_a_lone_ready_to_assign_is_not_income() {
	let world = open_world();
	let spec = types(&[("CHK", Checking)]);
	let files = [register_of(&[
		row("CHK", "2026-03-02", "Landlord", "  |Rent", "-12.00"),
		row("CHK", "2026-03-03", "Employer", "|Ready to Assign", "30.00"),
	])];
	let prepared = world.prepared(&files, &spec);
	assert_eq!(
		count(&prepared.losses, LossKind::YnabCategoryWithoutGroup),
		2
	);
	assert!(!prepared.analysis.rta_matched);
	assert!(prepared.analysis.sources.is_empty());
	assert!(prepared.blockers.is_empty(), "{:?}", prepared.blockers);
}

#[test]
fn a_plan_record_with_a_category_and_no_group_is_counted_in_yl20() {
	let world = open_world();
	let spec = types(&[("CHK", Checking)]);
	let files = [
		register_of(&[start("CHK", "2026-03-01", RTA, "100.00")]),
		plan(&[
			"Mar 2026||Rent|10.00|0.00|10.00",
			"Mar 2026|Bills||10.00|0.00|10.00",
			"Mar 2026|Bills|Power|10.00|0.00|10.00",
		]),
	];
	let prepared = world.prepared(&files, &spec);
	assert_eq!(
		count(&prepared.losses, LossKind::YnabPlanRecordsUnreadable),
		2
	);
	assert!(
		prepared
			.analysis
			.sources
			.iter()
			.all(|info| info.source.category == "Power")
	);
}

#[test]
fn amounts_that_add_past_what_an_integer_holds_are_refused() {
	let world = open_world();
	let spec = types(&[("CHK", Checking)]);
	let rows: Vec<String> = (0..4_100)
		.map(|_| row("CHK", "2026-03-02", "Windfall", "|", "22517998136852.47"))
		.collect();
	let files = [register_of(&rows)];
	let refused = prepare(
		&files,
		&spec,
		&Basics::from_prefs(&world.data().format),
		today(),
		&CancelToken::default(),
	);
	match refused {
		Err(CoreError::Invalid(text)) => {
			assert!(text.contains("more than we can hold"), "{text}")
		}
		other => panic!("{:?}", other.map(|prepared| prepared.summary)),
	}
}

#[test]
fn a_budget_with_amounts_rules_bills_or_tags_is_not_overwritten() {
	let mut world = open_world();
	let category = world
		.data()
		.categories
		.values()
		.find(|category| !category.tombstone)
		.unwrap()
		.id
		.clone();
	let cell = veritas_domain::BudgetCell {
		month: month("2026-03"),
		category,
		budgeted: veritas_domain::Money::from_minor(1_000),
		carryover: false,
		goal: None,
		long_goal: false,
	};
	world
		.session
		.perform(&veritas_session::PlannedRows {
			name: veritas_session::UndoName::SetBudget,
			rows: vec![veritas_domain::Row::BudgetCell(cell)],
		})
		.unwrap();
	let files = [register_of(&[start("CHK", "2026-03-01", RTA, "100.00")])];
	let spec = types(&[("CHK", Checking)]);
	let error = world.import(&files, &spec).unwrap_err();
	assert!(matches!(error, CoreError::Invalid(_)), "{error:?}");
	assert!(
		world
			.data()
			.accounts
			.values()
			.all(|account| account.tombstone)
	);
}

#[test]
fn the_created_category_count_is_what_the_budget_holds() {
	let mut world = open_world();
	let files = e1_files();
	let spec = e1_spec();
	let prepared = world.prepared(&files, &spec);
	world.import(&files, &spec).unwrap();
	let live = world
		.data()
		.categories
		.values()
		.filter(|category| !category.tombstone)
		.count();
	assert_eq!(prepared.summary.categories, live);
}

#[test]
fn undo_returns_the_budget_to_before_the_import_and_redo_restores_the_same_rows() {
	let mut world = open_world();
	let live_categories = |world: &World| {
		let mut names: Vec<String> = world
			.data()
			.categories
			.values()
			.filter(|category| !category.tombstone)
			.map(|category| category.name.clone())
			.collect();
		names.sort();
		names
	};
	let live_rows = |world: &World| {
		let mut rows: Vec<(String, i64, Option<String>)> = world
			.data()
			.transactions
			.values()
			.filter(|row| !row.tombstone)
			.map(|row| {
				(
					row.date.to_string(),
					row.amount.minor(),
					row.category
						.as_ref()
						.map(|id| world.data().categories[id].name.clone()),
				)
			})
			.collect();
		rows.sort();
		rows
	};
	let before = (
		live_categories(&world),
		world
			.cells()
			.into_iter()
			.filter(|cell| cell.2 != 0)
			.collect::<Vec<_>>(),
		live_rows(&world),
		world
			.data()
			.accounts
			.values()
			.filter(|a| !a.tombstone)
			.count(),
	);
	world.import(&e1_files(), &e1_spec()).unwrap();
	assert_eq!(
		world.session.undo_name(),
		Some(veritas_session::UndoName::ImportFromYnab)
	);
	let after = (
		live_categories(&world),
		world
			.cells()
			.into_iter()
			.filter(|cell| cell.2 != 0)
			.collect::<Vec<_>>(),
		live_rows(&world),
		world
			.data()
			.accounts
			.values()
			.filter(|a| !a.tombstone)
			.count(),
	);
	assert_ne!(before, after);

	world.session.undo().unwrap();
	let undone = (
		live_categories(&world),
		world
			.cells()
			.into_iter()
			.filter(|cell| cell.2 != 0)
			.collect::<Vec<_>>(),
		live_rows(&world),
		world
			.data()
			.accounts
			.values()
			.filter(|a| !a.tombstone)
			.count(),
	);
	assert_eq!(undone.0, before.0, "categories");
	assert_eq!(undone.1, before.1, "cells");
	assert_eq!(undone.2, before.2, "rows");
	assert_eq!(undone.3, before.3, "accounts");

	world.session.redo().unwrap();
	let redone = (
		live_categories(&world),
		world
			.cells()
			.into_iter()
			.filter(|cell| cell.2 != 0)
			.collect::<Vec<_>>(),
		live_rows(&world),
		world
			.data()
			.accounts
			.values()
			.filter(|a| !a.tombstone)
			.count(),
	);
	assert_eq!(redone.0, after.0, "categories");
	assert_eq!(redone.1, after.1, "cells");
	assert_eq!(redone.2, after.2, "rows");
	assert_eq!(redone.3, after.3, "accounts");
}

#[test]
fn a_write_that_fails_after_the_folder_exists_takes_it_away() {
	use std::sync::atomic::{AtomicUsize, Ordering};
	let mut exercised = false;
	for target in 1..60 {
		let dir = TempDir::new("ynab-cleanup");
		let path = dir.path().join("From YNAB");
		let cancel = CancelToken::default();
		let calls = std::sync::Arc::new(AtomicUsize::new(0));
		let existed = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
		let options = SessionOptions {
			clock: {
				let (calls, cancel, existed, path) =
					(calls.clone(), cancel.clone(), existed.clone(), path.clone());
				std::sync::Arc::new(move || {
					if calls.fetch_add(1, Ordering::SeqCst) + 1 == target {
						existed.store(path.exists(), Ordering::SeqCst);
						cancel.cancel();
					}
					chrono::DateTime::<chrono::Utc>::from(std::time::SystemTime::now())
				})
			},
			..SessionOptions::default()
		};
		let made = Live::create_ynab_budget_until(
			&path,
			"From YNAB",
			&usd(),
			&command(e1_files(), e1_spec()),
			options,
			&cancel,
		);
		if made.is_err() {
			assert!(
				!path.exists(),
				"a failed import left {path:?} behind (target {target})"
			);
			exercised |= existed.load(Ordering::SeqCst);
		}
		if calls.load(Ordering::SeqCst) < target {
			break;
		}
	}
	assert!(exercised, "no cancel landed after the folder was made");
}

const SAVER_REGISTER: [&str; 7] = [
	"CHK||2026-06-01|Employer|Inflow|Ready to Assign||0.00|3000.00|C",
	"CHK||2026-06-05|Grocer|Usual|Groceries||300.00|0.00|C",
	"CHK||2026-07-05|Grocer|Usual|Groceries||300.00|0.00|C",
	"CHK||2026-08-05|Grocer|Usual|Groceries||300.00|0.00|C",
	"CHK||2026-09-05|Grocer|Usual|Groceries||300.00|0.00|C",
	"CHK||2026-10-05|Grocer|Usual|Groceries||300.00|0.00|C",
	"CHK||2026-11-05|Grocer|Usual|Groceries||300.00|0.00|C",
];

const SAVER_PLAN: [&str; 12] = [
	"Jun 2026|Usual|Groceries|300.00|-300.00|0.00",
	"Jul 2026|Usual|Groceries|300.00|-300.00|0.00",
	"Aug 2026|Usual|Groceries|300.00|-300.00|0.00",
	"Sep 2026|Usual|Groceries|300.00|-300.00|0.00",
	"Oct 2026|Usual|Groceries|300.00|-300.00|0.00",
	"Nov 2026|Usual|Groceries|300.00|-300.00|0.00",
	"Jun 2026|Usual|Vacation|100.00|0.00|100.00",
	"Jul 2026|Usual|Vacation|100.00|0.00|200.00",
	"Aug 2026|Usual|Vacation|100.00|0.00|300.00",
	"Sep 2026|Usual|Vacation|100.00|0.00|400.00",
	"Oct 2026|Usual|Vacation|100.00|0.00|500.00",
	"Nov 2026|Usual|Vacation|100.00|0.00|600.00",
];

fn saver_files() -> Vec<NamedFile> {
	vec![register(&SAVER_REGISTER), plan(&SAVER_PLAN)]
}

fn saver_spec() -> Spec {
	types(&[("CHK", Checking)])
}

fn goal_suggestions(session: &mut Live, on: CivilDate) -> (bool, Vec<Suggestion>) {
	let name_key = |name: &str| name.trim().to_lowercase();
	session
		.with_sheet_and_classification(on, |data, sheet, classification| {
			let inputs = Inputs {
				data,
				sheet,
				classification,
				today: on,
				name_key: &name_key,
			};
			let due = migration::offer_due(&inputs)?;
			let goals = migration::suggestions(&inputs)?
				.into_iter()
				.filter(|suggestion| suggestion.conversion == Conversion::Goal)
				.collect();
			Ok((due, goals))
		})
		.unwrap()
}

fn offered(session: &Live) -> Option<String> {
	session
		.data()
		.unwrap()
		.settings
		.get(&SettingKey::MigrationOffered)
		.cloned()
}

/// MIG-1.1 and YNAB-6.6: the import makes the offer due, and a Vacation envelope
/// that budgets 100.00 a month and is never spent from is shown unticked with no target.
#[test]
fn a_ynab_import_makes_the_upgrade_offer_due_with_the_savings_envelope_unticked() {
	let dir = TempDir::new("ynab-offer");
	let mut session = Live::create_ynab_budget_until(
		&dir.path().join("From YNAB"),
		"From YNAB",
		&usd(),
		&command(saver_files(), saver_spec()),
		SessionOptions::default(),
		&CancelToken::default(),
	)
	.unwrap();
	assert_eq!(offered(&session).as_deref(), Some("0"));
	let (due, goals) = goal_suggestions(&mut session, date("2026-12-07"));
	assert!(due, "the offer is due");
	let [vacation] = goals.as_slice() else {
		panic!("only Vacation looks like a goal: {goals:?}");
	};
	assert_eq!(vacation.subject_name, "Vacation");
	assert_eq!(vacation.confidence, Confidence::Shown, "shown, unticked");
	assert_eq!(vacation.proposed.target, None, "the target is left empty");
	assert!(
		vacation
			.signals
			.iter()
			.any(|signal| signal.code == "s2_steady"),
		"{:?}",
		vacation.signals
	);
}

#[test]
fn undoing_the_ynab_import_leaves_the_offer_due() {
	let dir = TempDir::new("ynab-offer-undo");
	let mut session = Live::create_ynab_budget_until(
		&dir.path().join("From YNAB"),
		"From YNAB",
		&usd(),
		&command(saver_files(), saver_spec()),
		SessionOptions::default(),
		&CancelToken::default(),
	)
	.unwrap();
	session.undo().unwrap();
	assert!(
		session
			.data()
			.unwrap()
			.categories
			.values()
			.all(|category| category.tombstone || category.name != "Vacation"),
		"the import is undone"
	);
	assert_eq!(offered(&session).as_deref(), Some("0"));
}

#[test]
fn a_budget_made_in_veritas_is_never_offered_the_upgrade() {
	let mut world = open_world();
	world.import(&saver_files(), &saver_spec()).unwrap();
	assert_eq!(offered(&world.session), None);
	let (due, goals) = goal_suggestions(&mut world.session, date("2026-12-07"));
	assert!(!goals.is_empty(), "the envelope looks like a goal");
	assert!(!due, "a budget made in Veritas has no migration.offered");
}

/// YNAB-5.6 and MIG-5: no kind is written by the import, so a mortgage paid from checking each month
/// is offered as debt principal afterwards, and that alone makes the offer due.
#[test]
fn a_loan_payment_category_is_offered_as_debt_principal_after_a_ynab_import() {
	let mut rows = vec![
		start("CHK", "2026-01-01", RTA, "5000.00"),
		start("MORT", "2026-01-01", "", "-200000.00"),
	];
	for day in ["2026-09-05", "2026-10-05", "2026-11-05"] {
		rows.push(row(
			"CHK",
			day,
			"Transfer : MORT",
			"Usual|Mortgage Payment",
			"-1000.00",
		));
		rows.push(row("MORT", day, "Transfer : CHK", "", "1000.00"));
	}
	let dir = TempDir::new("ynab-offer-debt");
	let mut session = Live::create_ynab_budget_until(
		&dir.path().join("From YNAB"),
		"From YNAB",
		&usd(),
		&command(
			vec![register_of(&rows)],
			types(&[("CHK", Checking), ("MORT", NewAccountKind::Mortgage)]),
		),
		SessionOptions::default(),
		&CancelToken::default(),
	)
	.unwrap();
	let name_key = |name: &str| name.trim().to_lowercase();
	let on = date("2026-12-07");
	let (due, kinds) = session
		.with_sheet_and_classification(on, |data, sheet, classification| {
			let inputs = Inputs {
				data,
				sheet,
				classification,
				today: on,
				name_key: &name_key,
			};
			let due = migration::offer_due(&inputs)?;
			let kinds: Vec<Suggestion> = migration::suggestions(&inputs)?
				.into_iter()
				.filter(|suggestion| suggestion.conversion == Conversion::Kind)
				.collect();
			Ok((due, kinds))
		})
		.unwrap();
	assert!(due, "a debt suggestion alone makes the offer due");
	let [payment] = kinds.as_slice() else {
		panic!("one kind suggestion: {kinds:?}");
	};
	assert_eq!(payment.subject_name, "Mortgage Payment");
	assert_eq!(payment.proposed.kind, Some(CategoryKind::DebtPrincipal));
	assert_eq!(payment.confidence, Confidence::PreTicked);
}
