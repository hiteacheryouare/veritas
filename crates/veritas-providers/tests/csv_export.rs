//! docs/finance/import-export.md EXP-1 to EXP-5: the plain CSV export.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod support;

use std::collections::BTreeMap;
use std::io::Read;

use support::load_fixture;
use veritas_domain::{
	Account, AccountId, BudgetCell, BudgetData, BudgetType, Category, CategoryGroup,
	CategoryGroupId, CategoryId, CivilDate, Money, Payee, PayeeId, SplitRole, Transaction,
	TransactionId, TransactionMeta, YearMonth,
};
use veritas_providers::{CsvExport, ExportOptions, ExportProvider, ExportScope};

type Table = Vec<BTreeMap<String, String>>;

struct Files(BTreeMap<String, Vec<u8>>);

impl Files {
	fn text(&self, name: &str) -> String {
		String::from_utf8(self.0[name].clone()).unwrap()
	}

	fn table(&self, name: &str) -> Table {
		let mut reader = csv::Reader::from_reader(&self.0[name][..]);
		let header: Vec<String> = reader
			.headers()
			.unwrap()
			.iter()
			.map(str::to_owned)
			.collect();
		reader
			.records()
			.map(|record| {
				let record = record.unwrap();
				header
					.iter()
					.cloned()
					.zip(record.iter().map(str::to_owned))
					.collect()
			})
			.collect()
	}
}

fn export(data: &BudgetData, scope: &ExportScope) -> Files {
	let artifact = CsvExport
		.export(data, scope, &ExportOptions::default())
		.unwrap();
	let mut archive = zip::ZipArchive::new(std::io::Cursor::new(artifact.bytes)).unwrap();
	let mut files = BTreeMap::new();
	for i in 0..archive.len() {
		let mut file = archive.by_index(i).unwrap();
		let mut bytes = Vec::new();
		file.read_to_end(&mut bytes).unwrap();
		files.insert(file.name().unwrap().into_owned(), bytes);
	}
	Files(files)
}

fn day(month: u32, d: u32) -> CivilDate {
	CivilDate::new(2026, month, d).unwrap()
}

fn account(id: &str, name: &str) -> Account {
	Account {
		id: AccountId::new(id),
		name: name.to_owned(),
		off_budget: false,
		closed: false,
		group: None,
		sort_order: 0.0,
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

fn base() -> BudgetData {
	let mut data = BudgetData::empty(BudgetType::Envelope);
	for (id, name) in [("chk", "CHK"), ("sav", "SAV"), ("brk", "BRK")] {
		data.accounts.insert(AccountId::new(id), account(id, name));
	}
	data.category_groups.insert(
		CategoryGroupId::new("g"),
		CategoryGroup {
			id: CategoryGroupId::new("g"),
			name: "Usual".to_owned(),
			is_income: false,
			hidden: false,
			sort_order: 0.0,
			tombstone: false,
		},
	);
	for (id, name, hidden) in [
		("groceries", "Groceries", false),
		("dining", "Dining", false),
		("old", "Old Gym", true),
	] {
		data.categories.insert(
			CategoryId::new(id),
			Category {
				id: CategoryId::new(id),
				name: name.to_owned(),
				group: CategoryGroupId::new("g"),
				is_income: false,
				hidden,
				sort_order: 0.0,
				tombstone: false,
			},
		);
	}
	for (id, name, to) in [
		("p-sav", "Transfer: SAV", Some("sav")),
		("p-chk", "Transfer: CHK", Some("chk")),
		("p-brk", "Transfer: BRK", Some("brk")),
		("p-shop", "Shop", None),
	] {
		data.payees.insert(
			PayeeId::new(id),
			Payee {
				id: PayeeId::new(id),
				name: name.to_owned(),
				transfer_account: to.map(AccountId::new),
				favorite: false,
				learn_categories: false,
				tombstone: false,
			},
		);
	}
	data
}

/// EXP-E1.
fn example_one() -> BudgetData {
	let mut data = base();
	let mut start = row("start", "chk", day(1, 1), 200_000);
	start.starting_balance = true;
	add(&mut data, start);
	add(&mut data, row("pay", "chk", day(1, 5), 300_000));
	let mut out = row("out", "chk", day(1, 10), -20_000);
	out.payee = Some(PayeeId::new("p-sav"));
	out.transfer = Some(TransactionId::new("in"));
	let mut into = row("in", "sav", day(1, 10), 20_000);
	into.payee = Some(PayeeId::new("p-chk"));
	into.transfer = Some(TransactionId::new("out"));
	add(&mut data, out);
	add(&mut data, into);
	let mut parent = row("parent", "chk", day(1, 12), -10_000);
	parent.split = SplitRole::Parent;
	let mut first = row("c1", "chk", day(1, 12), -7_000);
	first.split = SplitRole::Child {
		parent: TransactionId::new("parent"),
	};
	first.category = Some(CategoryId::new("groceries"));
	let mut second = row("c2", "chk", day(1, 12), -3_000);
	second.split = SplitRole::Child {
		parent: TransactionId::new("parent"),
	};
	second.category = Some(CategoryId::new("dining"));
	for r in [parent, first, second] {
		add(&mut data, r);
	}
	data
}

fn sum(table: &Table, account: &str, leave_out: impl Fn(&BTreeMap<String, String>) -> bool) -> i64 {
	table
		.iter()
		.filter(|r| r["account"] == account && !leave_out(r))
		.map(|r| minor(&r["amount"]))
		.sum()
}

fn minor(text: &str) -> i64 {
	let negative = text.starts_with('-');
	let (whole, cents) = text.trim_start_matches('-').split_once('.').unwrap();
	assert_eq!(cents.len(), 2, "{text}");
	let value = whole.parse::<i64>().unwrap() * 100 + cents.parse::<i64>().unwrap();
	if negative { -value } else { value }
}

#[test]
fn example_one_rows_identity_and_the_double_count_exp_e1() {
	let files = export(&example_one(), &ExportScope::default());
	let transactions = files.table("transactions.csv");
	assert_eq!(transactions.len(), 7, "6 rows in CHK and the SAV leg");
	let parents = |r: &BTreeMap<String, String>| r["is_split_parent"] == "true";
	let children = |r: &BTreeMap<String, String>| !r["parent_id"].is_empty();
	assert_eq!(sum(&transactions, "CHK", parents), 470_000);
	assert_eq!(sum(&transactions, "CHK", children), 470_000);
	assert_eq!(
		sum(&transactions, "CHK", |_| false),
		460_000,
		"the double count the README warns about"
	);
	for r in files.table("accounts.csv") {
		let id = &r["name"];
		assert_eq!(
			minor(&r["balance"]),
			sum(&transactions, id, parents),
			"{id}"
		);
		assert_eq!(r["balance_before"], "", "no start date, no balance_before");
	}
	let by_id = |id: &str| transactions.iter().find(|r| r["id"] == id).unwrap();
	assert_eq!(by_id("parent")["is_split_parent"], "true");
	assert_eq!(by_id("parent")["amount"], "-100.00");
	assert_eq!(by_id("c1")["parent_id"], "parent");
	assert_eq!(by_id("c1")["category"], "Groceries");
	assert_eq!(by_id("start")["starting_balance"], "true");
	assert_eq!(by_id("pay")["starting_balance"], "false");
	assert_eq!(by_id("out")["transfer_account"], "SAV");
	assert_eq!(by_id("out")["transfer_id"], "in");
	assert_eq!(by_id("in")["account"], "SAV");
	assert_eq!(by_id("in")["transfer_id"], "out");
}

#[test]
fn an_unpaired_transfer_has_an_account_and_no_link_exp_e4() {
	let mut data = base();
	let mut lone = row("lone", "chk", day(1, 3), -10_000);
	lone.payee = Some(PayeeId::new("p-brk"));
	add(&mut data, lone);
	let mut half = row("half", "chk", day(1, 4), -500);
	half.payee = Some(PayeeId::new("p-sav"));
	half.transfer = Some(TransactionId::new("gone"));
	add(&mut data, half);
	let mut a = row("a", "chk", day(1, 5), -900);
	a.payee = Some(PayeeId::new("p-sav"));
	a.transfer = Some(TransactionId::new("b"));
	let mut b = row("b", "sav", day(1, 5), 800);
	b.payee = Some(PayeeId::new("p-chk"));
	b.transfer = Some(TransactionId::new("a"));
	add(&mut data, a);
	add(&mut data, b);
	let table = export(&data, &ExportScope::default()).table("transactions.csv");
	let get = |id: &str| table.iter().find(|r| r["id"] == id).unwrap().clone();
	assert_eq!(get("lone")["transfer_account"], "BRK");
	assert_eq!(get("lone")["transfer_id"], "");
	assert_eq!(get("half")["transfer_account"], "SAV");
	assert_eq!(
		get("half")["transfer_id"],
		"",
		"its other leg doesn't exist"
	);
	assert_eq!(
		get("a")["transfer_id"],
		"",
		"the legs don't net to zero, so they aren't a pair"
	);
	assert_eq!(get("b")["transfer_id"], "");
}

#[test]
fn a_date_limited_export_carries_the_balance_before_it_exp_e5() {
	let mut data = base();
	add(&mut data, row("open", "chk", day(1, 5), 300_000));
	add(&mut data, row("feb", "chk", day(2, 10), -4_000));
	add(&mut data, row("mar", "chk", day(3, 12), -6_000));
	let scope = ExportScope {
		from: Some(day(3, 1)),
		to: Some(day(3, 31)),
		..ExportScope::default()
	};
	let files = export(&data, &scope);
	let rows = files.table("transactions.csv");
	assert_eq!(
		rows.iter().map(|r| r["id"].as_str()).collect::<Vec<_>>(),
		vec!["mar"]
	);
	let chk = files
		.table("accounts.csv")
		.into_iter()
		.find(|r| r["name"] == "CHK")
		.unwrap();
	assert_eq!(minor(&chk["balance_before"]), 296_000);
	assert_eq!(minor(&chk["balance"]), 290_000);
	assert_eq!(
		minor(&chk["balance_before"]) + sum(&rows, "CHK", |_| false),
		minor(&chk["balance"])
	);

	let later = ExportScope {
		to: Some(day(2, 28)),
		..ExportScope::default()
	};
	let chk = export(&data, &later)
		.table("accounts.csv")
		.into_iter()
		.find(|r| r["name"] == "CHK")
		.unwrap();
	assert_eq!(
		minor(&chk["balance"]),
		296_000,
		"the balance is as of the end date"
	);
}

#[test]
fn hidden_and_closed_rows_are_exported_and_deleted_ones_are_not_exp_e3() {
	let mut data = base();
	data.accounts
		.get_mut(&AccountId::new("sav"))
		.unwrap()
		.closed = true;
	let paycheck = CategoryId::new("paycheck");
	data.categories.insert(
		paycheck.clone(),
		Category {
			id: paycheck,
			name: "Paycheck".to_owned(),
			is_income: true,
			..data.categories[&CategoryId::new("dining")].clone()
		},
	);
	let mut old = row("old", "sav", day(1, 3), -3_000);
	old.category = Some(CategoryId::new("old"));
	add(&mut data, old);
	let mut gone = row("gone", "chk", day(1, 3), -100);
	gone.tombstone = true;
	add(&mut data, gone);
	let mut orphan = row("orphan", "chk", day(1, 3), -200);
	orphan.split = SplitRole::Child {
		parent: TransactionId::new("missing"),
	};
	add(&mut data, orphan);
	let files = export(&data, &ExportScope::default());
	let rows = files.table("transactions.csv");
	assert_eq!(
		rows.iter().map(|r| r["id"].as_str()).collect::<Vec<_>>(),
		vec!["old"]
	);
	assert_eq!(rows[0]["category"], "Old Gym");
	let accounts = files.table("accounts.csv");
	assert_eq!(
		accounts.iter().find(|r| r["name"] == "SAV").unwrap()["closed"],
		"true"
	);
	assert_eq!(
		accounts.iter().find(|r| r["name"] == "SAV").unwrap()["balance"],
		"-30.00"
	);
	let categories = files.table("categories.csv");
	assert_eq!(
		categories.iter().find(|r| r["name"] == "Old Gym").unwrap()["hidden"],
		"true"
	);
	assert!(
		files
			.text("categories.csv")
			.starts_with("id,name,group,hidden,archived_on,is_income\n")
	);
	for row in &categories {
		let is_income = data.categories[&CategoryId::new(row["id"].as_str())].is_income;
		assert_eq!(row["is_income"], is_income.to_string(), "{}", row["name"]);
	}
	assert!(categories.iter().any(|row| row["is_income"] == "true"));
}

#[test]
fn amounts_have_two_places_in_every_currency_and_zero_is_unsigned_exp_e2() {
	let mut data = base();
	data.format.currency_code = Some("JPY".to_owned());
	for (id, minor) in [
		("a", -50_000),
		("b", 150_050),
		("c", 0),
		("d", -5),
		("e", 7),
	] {
		add(&mut data, row(id, "chk", day(1, 2), minor));
	}
	let files = export(&data, &ExportScope::default());
	let amounts: BTreeMap<String, String> = files
		.table("transactions.csv")
		.into_iter()
		.map(|r| (r["id"].clone(), r["amount"].clone()))
		.collect();
	assert_eq!(amounts["a"], "-500.00");
	assert_eq!(amounts["b"], "1500.50");
	assert_eq!(amounts["c"], "0.00");
	assert_eq!(amounts["d"], "-0.05");
	assert_eq!(amounts["e"], "0.07");
	let readme = files.text("README.txt");
	assert!(readme.contains("Amounts are in JPY and always have 2 decimals"));
	assert!(
		!export(&base(), &ExportScope::default())
			.text("README.txt")
			.contains("JPY")
	);
}

#[test]
fn text_a_spreadsheet_could_run_is_written_with_an_apostrophe() {
	let mut data = base();
	data.payees.insert(
		PayeeId::new("evil"),
		Payee {
			id: PayeeId::new("evil"),
			name: "=HYPERLINK(\"http://example.invalid\",\"x\")".to_owned(),
			transfer_account: None,
			favorite: false,
			learn_categories: false,
			tombstone: false,
		},
	);
	let mut r = row("r", "chk", day(1, 2), -1_234);
	r.payee = Some(PayeeId::new("evil"));
	r.notes = Some("@SUM(1+1)".to_owned());
	add(&mut data, r);
	let mut plus = row("s", "chk", day(1, 3), 100);
	plus.notes = Some("+1 refund, \"quoted\"\nsecond line".to_owned());
	add(&mut data, plus);
	let rows = export(&data, &ExportScope::default()).table("transactions.csv");
	let get = |id: &str| rows.iter().find(|r| r["id"] == id).unwrap().clone();
	assert_eq!(
		get("r")["payee"],
		"'=HYPERLINK(\"http://example.invalid\",\"x\")"
	);
	assert_eq!(get("r")["notes"], "'@SUM(1+1)");
	assert_eq!(get("r")["amount"], "-12.34", "an amount is never guarded");
	assert_eq!(get("s")["notes"], "'+1 refund, \"quoted\"\nsecond line");
}

#[test]
fn reconciliation_adjustments_are_flagged() {
	let mut data = base();
	add(&mut data, row("adj", "chk", day(1, 2), -250));
	data.transaction_meta.insert(
		TransactionId::new("adj"),
		TransactionMeta {
			adjustment: true,
			needs_actual: None,
		},
	);
	let rows = export(&data, &ExportScope::default()).table("transactions.csv");
	assert_eq!(rows[0]["reconciliation_adjustment"], "true");
}

#[test]
fn the_readme_defines_columns_and_never_interprets_them_exp_4() {
	let readme = export(&example_one(), &ExportScope::default()).text("README.txt");
	let is_income = "  is_income                   true for a category in an income group.\n";
	assert_eq!(
		readme.matches(is_income).count(),
		1,
		"EXP-4's one exception"
	);
	let readme = readme.replace(is_income, "").to_lowercase();
	for word in [
		"income",
		"expense",
		"spending",
		"cost",
		"net ",
		"profit",
		"deductible",
		"tax",
	] {
		assert!(!readme.contains(word), "the README says {word:?}");
	}
	for column in [
		"amount",
		"date",
		"starting_balance",
		"transfer_id",
		"is_split_parent",
		"parent_id",
		"balance_before",
	] {
		assert!(
			readme.contains(column),
			"the README doesn't define {column}"
		);
	}
	assert!(readme.contains("a transfer appears once in each account, and a split appears as one row with its total and one row per line"));
}

#[test]
fn every_fixture_closes_its_balances_to_the_cent_exp_3() {
	for name in ["small", "all-features"] {
		let data = load_fixture(name);
		let files = export(&data, &ExportScope::default());
		let rows = files.table("transactions.csv");
		let accounts = files.table("accounts.csv");
		assert!(!accounts.is_empty() && !rows.is_empty());
		for account in accounts {
			let from_rows = sum(&rows, &account["name"], |r| r["is_split_parent"] == "true");
			assert_eq!(
				minor(&account["balance"]),
				from_rows,
				"{name}: {}",
				account["name"]
			);
		}
		let listed: Vec<&str> = rows.iter().map(|r| r["id"].as_str()).collect();
		let live = data.transactions.values().filter(|t| !t.tombstone).count();
		assert!(listed.len() <= live);
	}
}

#[test]
fn two_categories_with_one_name_are_told_apart_in_the_budget_file() {
	let mut data = base();
	data.categories
		.get_mut(&CategoryId::new("dining"))
		.unwrap()
		.name = "Groceries".to_owned();
	let month = YearMonth::parse("2026-10").unwrap();
	for (id, minor) in [("groceries", 40_000), ("dining", 1_500)] {
		data.budget_cells.insert(
			(month, CategoryId::new(id)),
			BudgetCell {
				month,
				category: CategoryId::new(id),
				budgeted: Money::from_minor(minor),
				carryover: false,
				goal: None,
				long_goal: false,
			},
		);
	}
	let files = export(&data, &ExportScope::default());
	assert!(
		files
			.text("budget.csv")
			.starts_with("month,category,budgeted,category_id\n"),
		"the new column comes last, so a reader that goes by position still works"
	);
	let budgeted: BTreeMap<String, String> = files
		.table("budget.csv")
		.into_iter()
		.map(|row| (row["category_id"].clone(), row["budgeted"].clone()))
		.collect();
	assert_eq!(budgeted["groceries"], "400.00");
	assert_eq!(budgeted["dining"], "15.00");
	let listed: Vec<String> = files
		.table("categories.csv")
		.into_iter()
		.map(|row| row["id"].clone())
		.collect();
	assert!(budgeted.keys().all(|id| listed.contains(id)));
	for column in ["category_id", "is_income"] {
		assert!(files.text("README.txt").contains(column), "{column}");
	}
}

#[test]
fn a_narrower_scope_keeps_only_those_accounts() {
	let data = example_one();
	let scope = ExportScope {
		accounts: Some([AccountId::new("sav")].into_iter().collect()),
		..ExportScope::default()
	};
	let files = export(&data, &scope);
	let rows = files.table("transactions.csv");
	assert_eq!(rows.len(), 1);
	assert_eq!(rows[0]["account"], "SAV");
	assert_eq!(files.table("accounts.csv").len(), 1);
}
