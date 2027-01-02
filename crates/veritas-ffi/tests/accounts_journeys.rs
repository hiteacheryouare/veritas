#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! The Accounts screen (R-ACC-1 to R-ACC-5) driven through the exported API
//! the way Swift drives it, over whole sessions, with Actual's own reading of
//! the export as the verdict wherever the oracle is installed.

#[path = "support/actual_file.rs"]
mod actual_file;
#[path = "support/children.rs"]
mod children;

use std::collections::{BTreeMap, BTreeSet};
use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;

use serde_json::{Value, json};
use veritas_ffi::{
	AccountDetail, CancelToken, Change, Command, EntityKind, Month, NewAccount, NewAccountKind,
	PayeeDetail, RegisterFilter, RegisterRow, RegisterScope, RegisterSort, RegisterSortKey,
	ScenarioChange, Session, SplitLineDraft, TransactionDraft,
};

const TODAY: &str = "2026-11-15";
const NOVEMBER: Month = Month {
	year: 2026,
	month: 11,
};
const NEWEST_FIRST: RegisterSort = RegisterSort {
	key: RegisterSortKey::Date,
	ascending: false,
};

struct Unpark(Thread);

impl Wake for Unpark {
	fn wake(self: Arc<Self>) {
		self.0.unpark();
	}
}

fn block_on<F: Future>(future: F) -> F::Output {
	let waker = Waker::from(Arc::new(Unpark(std::thread::current())));
	let mut context = Context::from_waker(&waker);
	let mut future = pin!(future);
	loop {
		if let Poll::Ready(output) = future.as_mut().poll(&mut context) {
			return output;
		}
		std::thread::park();
	}
}

struct Scratch(PathBuf);

impl Scratch {
	fn new(label: &str) -> Self {
		static NEXT: AtomicUsize = AtomicUsize::new(0);
		let path = Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!(
			"ffi-accounts-{label}-{}-{}",
			std::process::id(),
			NEXT.fetch_add(1, Ordering::Relaxed)
		));
		let _ = std::fs::remove_dir_all(&path);
		std::fs::create_dir_all(&path).unwrap();
		Scratch(path)
	}

	fn join(&self, name: &str) -> PathBuf {
		self.0.join(name)
	}
}

impl Drop for Scratch {
	fn drop(&mut self) {
		let _ = std::fs::remove_dir_all(&self.0);
	}
}

fn small_zip() -> PathBuf {
	Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/small.zip")
}

fn text(path: &Path) -> String {
	path.display().to_string()
}

/// Imports `zip` into `scratch/<name>` and pins the session's today.
fn import(scratch: &Scratch, zip: &Path, name: &str) -> Arc<Session> {
	let session = block_on(Session::import_actual_zip(
		text(zip),
		text(&scratch.join(name)),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	pin_today(&session);
	session
}

fn reopen(scratch: &Scratch, name: &str) -> Arc<Session> {
	let session = children::while_no_child_starts(|| {
		block_on(Session::open(
			text(&scratch.join(name)),
			TODAY.to_owned(),
			CancelToken::new(),
		))
		.unwrap()
	});
	pin_today(&session);
	session
}

/// Commands date closing transfers and adjustments with the day the shell
/// last read the budget as of.
fn pin_today(session: &Session) {
	session.budget_month(NOVEMBER, TODAY.to_owned()).unwrap();
}

fn export(session: &Session, zip: &Path) {
	block_on(session.export_actual_zip(
		text(zip),
		veritas_ffi::ActualExportOptions::default(),
		CancelToken::new(),
	))
	.unwrap();
}

fn perform(session: &Session, command: Command) -> Change {
	session.perform(command).unwrap()
}

fn created(change: &Change, kind: EntityKind) -> String {
	change
		.entities
		.iter()
		.find(|e| e.kind == kind && e.id.is_some())
		.and_then(|e| e.id.clone())
		.unwrap()
}

fn new_account(
	session: &Session,
	name: &str,
	kind: NewAccountKind,
	starting_balance: i64,
) -> String {
	let change = perform(
		session,
		Command::CreateAccount {
			account: NewAccount {
				name: name.to_owned(),
				kind,
				starting_balance,
				loan: None,
				savings_rate: None,
			},
		},
	);
	created(&change, EntityKind::Account)
}

fn account(session: &Session, id: &str) -> AccountDetail {
	session
		.accounts()
		.unwrap()
		.accounts
		.into_iter()
		.find(|a| a.id == id)
		.unwrap()
}

fn transfer_payee(session: &Session, account: &str) -> String {
	session
		.payees()
		.unwrap()
		.into_iter()
		.find(|p| p.transfer_account_id.as_deref() == Some(account))
		.unwrap()
		.id
}

fn category(session: &Session, name: &str) -> String {
	session
		.budget_month(NOVEMBER, TODAY.to_owned())
		.unwrap()
		.groups
		.into_iter()
		.flat_map(|g| g.envelopes)
		.find(|e| e.name == name)
		.unwrap_or_else(|| panic!("small.zip has no category named {name}"))
		.id
}

fn entry(id: &str, account: &str, date: &str, amount: i64) -> TransactionDraft {
	TransactionDraft {
		id: Some(id.to_owned()),
		account_id: account.to_owned(),
		date: date.to_owned(),
		amount,
		payee_id: None,
		payee_name: None,
		category_id: None,
		notes: None,
		cleared: false,
		splits: Vec::new(),
	}
}

fn line(amount: i64, category: Option<&str>) -> SplitLineDraft {
	SplitLineDraft {
		id: None,
		amount,
		payee_id: None,
		payee_name: None,
		category_id: category.map(str::to_owned),
		notes: None,
	}
}

fn add(session: &Session, draft: TransactionDraft) -> String {
	let id = draft.id.clone().unwrap();
	perform(session, Command::AddTransaction { transaction: draft });
	id
}

fn edit(session: &Session, id: &str, draft: TransactionDraft) {
	perform(
		session,
		Command::EditTransaction {
			transaction_id: id.to_owned(),
			transaction: draft,
		},
	);
}

fn register(session: &Session, scope: RegisterScope) -> Vec<RegisterRow> {
	session
		.register(scope, RegisterFilter::default(), NEWEST_FIRST, 0, 100_000)
		.unwrap()
		.rows
}

fn in_account(account: &str) -> RegisterScope {
	RegisterScope::Account {
		account_id: account.to_owned(),
	}
}

fn sqlite(scratch: &Scratch, name: &str) -> rusqlite::Connection {
	rusqlite::Connection::open(scratch.join(name).join("db.sqlite")).unwrap()
}

/// Closes `session` and brings its budget back in through an Actual zip that
/// holds the rows `sql` adds, as an older Actual file would hold them.
fn reimported_with(scratch: &Scratch, session: &Session, name: &str, sql: &str) -> Arc<Session> {
	let zip = scratch.join(&format!("{name}-injected.zip"));
	export(session, &zip);
	session.close().unwrap();
	actual_file::rewrite(&zip, sql);
	std::fs::remove_dir_all(scratch.join(name)).unwrap();
	children::while_no_child_starts(|| import(scratch, &zip, name))
}

fn oracle() -> Option<PathBuf> {
	let oracle = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tools/actual-oracle");
	if oracle.join("node_modules").exists() {
		return Some(oracle);
	}
	assert!(
		std::env::var_os("VERITAS_REQUIRE_ORACLE").is_none(),
		"VERITAS_REQUIRE_ORACLE is set but tools/actual-oracle/node_modules is missing"
	);
	eprintln!("skipping the Actual side: run `cargo xtask oracle setup`");
	None
}

/// Actual imports and loads `zip`, and dumps its tables and its own
/// computed balances and budget months.
fn actual_reads(oracle: &Path, zip: &Path) -> Value {
	let output = children::output(
		std::process::Command::new("node")
			.current_dir(oracle)
			.arg("src/main.ts")
			.arg("dump")
			.arg(zip)
			.args(["--today", TODAY]),
	)
	.expect("node runs");
	assert!(
		output.status.success(),
		"Actual couldn't read {}: {}",
		zip.display(),
		String::from_utf8_lossy(&output.stderr)
	);
	serde_json::from_slice(&output.stdout).unwrap()
}

/// Runs Actual's own handlers for `ops` on `zip` into `out`. Each run on a
/// zip another run made needs its own `seed`, or Actual hands out the same
/// ids again and overwrites rows.
fn actual_apply(oracle: &Path, zip: &Path, ops: Value, out: &Path, seed: u32) {
	let file = out.with_extension("ops.json");
	std::fs::write(&file, json!({"version": 1, "ops": ops}).to_string()).unwrap();
	let output = children::output(
		std::process::Command::new("node")
			.current_dir(oracle)
			.arg("src/main.ts")
			.arg("apply")
			.arg(zip)
			.arg(&file)
			.arg("--out")
			.arg(out)
			.args(["--today", TODAY, "--seed", &seed.to_string()]),
	)
	.expect("node runs");
	assert!(
		output.status.success(),
		"Actual couldn't apply the ops: {}",
		String::from_utf8_lossy(&output.stderr)
	);
}

fn rows<'a>(dump: &'a Value, table: &str) -> &'a Vec<Value> {
	dump["tables"][table]["rows"].as_array().unwrap()
}

fn by_id<'a>(dump: &'a Value, table: &str) -> BTreeMap<String, &'a Value> {
	rows(dump, table)
		.iter()
		.map(|row| (row["id"].as_str().unwrap().to_owned(), row))
		.collect()
}

/// A transaction Actual counts: not deleted, and for a split line, its
/// parent isn't deleted either.
fn counted(transactions: &BTreeMap<String, &Value>, row: &Value) -> bool {
	if row["tombstone"] != 1 && row["isChild"] == 1 {
		let parent = row["parent_id"].as_str().unwrap();
		return transactions[parent]["tombstone"] != 1;
	}
	row["tombstone"] != 1
}

#[test]
fn a_month_of_account_work_reads_back_in_actual_with_the_same_numbers() {
	// R-ACC-1..4 as one session: open accounts, quick entry, a transfer edited
	// from its other side, a split with a line that pays an off-budget
	// account, a reconcile with an adjustment, an edit to a locked row, a
	// closed card and a duplicate. Then Actual imports the export.
	use NewAccountKind::{Checking, CreditCard, Investment, Savings};
	let scratch = Scratch::new("month");
	let session = import(&scratch, &small_zip(), "budget");
	let everyday = new_account(&session, "Joint checking", Checking, 250_000);
	let rainy = new_account(&session, "Rainy day", Savings, 0);
	let brokerage = new_account(&session, "Brokerage", Investment, 1_000_000);
	let card = new_account(&session, "Old card", CreditCard, 30_000);
	let groceries = category(&session, "Groceries");
	let utilities = category(&session, "Utilities");
	assert!(account(&session, &brokerage).off_budget);

	let mut shop = entry("shop", &everyday, "2026-11-02", -6_420);
	shop.payee_name = Some("corner grocer".to_owned());
	shop.category_id = Some(groceries.clone());
	shop.cleared = true;
	add(&session, shop.clone());

	let mut save = entry("save", &everyday, "2026-11-03", -20_000);
	save.payee_id = Some(transfer_payee(&session, &rainy));
	save.cleared = true;
	add(&session, save);
	let deposit = session
		.register_row("save".to_owned())
		.unwrap()
		.counterpart_id
		.unwrap();
	let mut from_savings = entry(&deposit, &rainy, "2026-11-03", 25_000);
	from_savings.payee_id = Some(transfer_payee(&session, &everyday));
	from_savings.notes = Some("november savings".to_owned());
	edit(&session, &deposit, from_savings);
	let save_row = session.register_row("save".to_owned()).unwrap();
	assert_eq!(
		(save_row.amount, save_row.notes.as_deref(), save_row.cleared),
		(-25_000, Some("november savings"), true),
		"editing the savings side drives the checking side and keeps its own cleared flag"
	);

	let mut receipt = entry("receipt", &everyday, "2026-11-06", -15_000);
	receipt.payee_name = Some("Warehouse".to_owned());
	let mut to_brokerage = line(-6_000, Some(&utilities));
	to_brokerage.payee_id = Some(transfer_payee(&session, &brokerage));
	receipt.splits = vec![line(-9_000, Some(&groceries)), to_brokerage];
	add(&session, receipt);
	let split = session.register_row("receipt".to_owned()).unwrap();
	assert_eq!(split.lines.len(), 2);
	assert_eq!(
		split.lines[1].transfer_account_id.as_deref(),
		Some(brokerage.as_str())
	);
	assert_eq!(
		split.lines[1].category_id.as_deref(),
		Some(utilities.as_str()),
		"a line that leaves the budget keeps its category"
	);

	let state = session.reconciliation(everyday.clone(), 218_480).unwrap();
	assert_eq!((state.cleared, state.difference), (218_580, -100));
	assert!(
		state.offers_adjustment,
		"a budget account offers the adjustment"
	);
	perform(
		&session,
		Command::AddReconcileAdjustment {
			account_id: everyday.clone(),
			statement_balance: 218_480,
		},
	);
	perform(
		&session,
		Command::FinishReconcile {
			account_id: everyday.clone(),
			statement_balance: 218_480,
		},
	);
	shop.notes = Some("milk and eggs".to_owned());
	edit(&session, "shop", shop);
	let shop_row = session.register_row("shop".to_owned()).unwrap();
	assert!(
		shop_row.reconciled && shop_row.cleared,
		"a notes edit leaves a locked row locked"
	);

	perform(
		&session,
		Command::CloseAccount {
			account_id: card.clone(),
			transfer_to_account_id: Some(everyday.clone()),
			category_id: None,
			final_interest: None,
		},
	);
	perform(
		&session,
		Command::DuplicateTransaction {
			transaction_id: "shop".to_owned(),
			new_id: Some("shop-again".to_owned()),
		},
	);

	let ours = session.accounts().unwrap();
	let total_of = |id: &str| ours.accounts.iter().find(|a| a.id == id).unwrap().total;
	assert_eq!(
		total_of(&everyday),
		250_000 - 6_420 - 25_000 - 15_000 - 100 - 30_000 - 6_420
	);
	assert_eq!(total_of(&rainy), 25_000);
	assert_eq!(total_of(&brokerage), 1_006_000);
	assert_eq!(total_of(&card), 0);
	let reconciled: BTreeSet<String> = register(&session, in_account(&everyday))
		.into_iter()
		.filter(|row| row.reconciled)
		.map(|row| row.id)
		.collect();
	assert_eq!(
		reconciled.len(),
		4,
		"starting balance, groceries, the transfer and the adjustment"
	);
	let budget = session.budget_month(NOVEMBER, TODAY.to_owned()).unwrap();

	let zip = scratch.join("month.zip");
	export(&session, &zip);
	let Some(oracle) = oracle() else {
		return;
	};
	let actual = actual_reads(&oracle, &zip);
	let transactions = by_id(&actual, "transactions");
	for account in &ours.accounts {
		assert_eq!(
			actual["computed"]["accounts"][&account.id]["balance"].as_i64(),
			Some(account.total),
			"{} total",
			account.name
		);
		let cleared: i64 = transactions
			.values()
			.filter(|t| t["acct"] == account.id.as_str() && t["isParent"] != 1)
			.filter(|t| counted(&transactions, t) && t["cleared"] == 1)
			.map(|t| t["amount"].as_i64().unwrap())
			.sum();
		assert_eq!(cleared, account.cleared, "{} cleared", account.name);
	}
	let theirs: BTreeSet<String> = transactions
		.values()
		.filter(|t| t["acct"] == everyday.as_str() && t["isChild"] != 1)
		.filter(|t| counted(&transactions, t) && t["reconciled"] == 1)
		.map(|t| t["id"].as_str().unwrap().to_owned())
		.collect();
	assert_eq!(theirs, reconciled);

	let november = &actual["computed"]["months"]["2026-11"];
	assert_eq!(november["toBudget"].as_i64(), Some(budget.to_budget));
	let expenses = budget.groups.iter().filter(|g| !g.is_income);
	for envelope in expenses.flat_map(|g| &g.envelopes) {
		let theirs = &november["categories"][&envelope.id];
		assert_eq!(
			(theirs["spent"].as_i64(), theirs["balance"].as_i64()),
			(Some(envelope.spent), Some(envelope.available)),
			"{}",
			envelope.name
		);
	}

	let off_budget: BTreeSet<&str> = rows(&actual, "accounts")
		.iter()
		.filter(|a| a["offbudget"] == 1)
		.map(|a| a["id"].as_str().unwrap())
		.collect();
	let payees = by_id(&actual, "payees");
	for row in transactions.values().filter(|t| counted(&transactions, t)) {
		if off_budget.contains(row["acct"].as_str().unwrap()) {
			assert_eq!(row["category"], Value::Null, "off-budget row {}", row["id"]);
		}
		if row["isParent"] == 1 {
			let lines: i64 = transactions
				.values()
				.filter(|t| t["parent_id"] == row["id"] && t["tombstone"] != 1)
				.map(|t| t["amount"].as_i64().unwrap())
				.sum();
			assert_eq!(Some(lines), row["amount"].as_i64(), "split {}", row["id"]);
		}
		let Some(other) = row["transferred_id"].as_str() else {
			continue;
		};
		let other = transactions[other];
		assert!(
			counted(&transactions, other),
			"{} pairs with a live row",
			row["id"]
		);
		assert_eq!(other["transferred_id"], row["id"]);
		assert_eq!(other["amount"].as_i64(), row["amount"].as_i64().map(|a| -a));
		let payee = payees[row["description"].as_str().unwrap()];
		assert_eq!(payee["transfer_acct"], other["acct"], "{} payee", row["id"]);
	}
}

/// Each pair's two rows as Actual stores them, found by the source account
/// and the notes the source was given.
fn pair_view(dump: &Value, source_account: &str, notes: &str) -> (String, Value, Value) {
	let transactions = by_id(dump, "transactions");
	let source = transactions
		.values()
		.find(|t| t["acct"] == source_account && t["notes"] == notes && t["tombstone"] != 1)
		.unwrap_or_else(|| panic!("no live row in {source_account} with notes {notes}"));
	let other = transactions[source["transferred_id"].as_str().unwrap()];
	assert_eq!(other["transferred_id"], source["id"]);
	let view = |row: &Value| {
		json!({
			"acct": row["acct"], "amount": row["amount"], "description": row["description"],
			"notes": row["notes"], "cleared": row["cleared"], "reconciled": row["reconciled"],
			"category": row["category"], "isParent": row["isParent"], "isChild": row["isChild"],
			"tombstone": row["tombstone"], "schedule": row["schedule"],
		})
	};
	(
		source["id"].as_str().unwrap().to_owned(),
		view(source),
		view(other),
	)
}

#[test]
fn transfers_across_the_budget_line_are_written_as_actual_writes_them() {
	// §4.2's category rules, edge case 5's ground: on→off keeps the typed
	// category and off→off rows never hold one. An envelope chosen for off→on
	// goes on the budget's row here (LN-17), where Actual's user sets it by
	// hand. Both sides start
	// from the same export, add the same three transfers, then edit them.
	// A fourth runs off→on, the user categorizes its on-budget side, then
	// moves the side typed in onto the budget: on→on clears both categories.
	let scratch = Scratch::new("budget-line");
	let session = import(&scratch, &small_zip(), "base");
	let everyday = new_account(&session, "Joint checking", NewAccountKind::Checking, 0);
	let brokerage = new_account(&session, "Brokerage", NewAccountKind::Investment, 0);
	let loan = new_account(&session, "Car loan", NewAccountKind::Loan, 0);
	let rainy = new_account(&session, "Rainy day", NewAccountKind::Savings, 0);
	let groceries = category(&session, "Groceries");
	let base = scratch.join("base.zip");
	export(&session, &base);
	session.close().unwrap();
	let pairs = [
		(everyday.clone(), brokerage.clone()),
		(brokerage.clone(), loan.clone()),
		(loan.clone(), everyday.clone()),
	];

	let veritas = import(&scratch, &base, "veritas");
	for (n, (from, to)) in pairs.iter().enumerate() {
		let mut draft = entry(&format!("pair-{n}"), from, "2026-11-10", -10_001 - n as i64);
		draft.payee_id = Some(transfer_payee(&veritas, to));
		draft.category_id = Some(groceries.clone());
		draft.notes = Some(format!("pair {n}"));
		draft.cleared = true;
		add(&veritas, draft.clone());
		draft.amount = -12_001 - n as i64;
		draft.notes = Some(format!("pair {n} edited"));
		edit(&veritas, &format!("pair-{n}"), draft);
	}
	let mut moving = entry("pair-3", &brokerage, "2026-11-10", -10_004);
	moving.payee_id = Some(transfer_payee(&veritas, &everyday));
	moving.notes = Some("pair 3".to_owned());
	moving.cleared = true;
	add(&veritas, moving.clone());
	let landed = veritas
		.register_row("pair-3".to_owned())
		.unwrap()
		.counterpart_id
		.unwrap();
	let mut categorized = entry(&landed, &everyday, "2026-11-10", 10_004);
	categorized.payee_id = Some(transfer_payee(&veritas, &brokerage));
	categorized.category_id = Some(groceries.clone());
	categorized.notes = Some("pair 3".to_owned());
	edit(&veritas, &landed, categorized);
	assert_eq!(
		veritas
			.register_row(landed.clone())
			.unwrap()
			.category_id
			.as_deref(),
		Some(groceries.as_str()),
		"off→on: the on-budget side takes a category"
	);
	moving.account_id = rainy.clone();
	moving.amount = -12_004;
	moving.notes = Some("pair 3 edited".to_owned());
	edit(&veritas, "pair-3", moving);
	assert_eq!(
		veritas
			.register_row("pair-0".to_owned())
			.unwrap()
			.category_id
			.as_deref(),
		Some(groceries.as_str())
	);
	let ours_zip = scratch.join("veritas.zip");
	export(&veritas, &ours_zip);
	let Some(oracle) = oracle() else {
		return;
	};
	let ours = actual_reads(&oracle, &ours_zip);

	let added = scratch.join("actual-added.zip");
	let adds: Vec<Value> = pairs
		.iter()
		.enumerate()
		.map(|(n, (from, to))| {
			json!({"op": "addTransactions", "account": from, "transactions": [{
				"date": "2026-11-10", "amount": -10_001 - n as i64, "payee": {"transferTo": to},
				"category": groceries, "notes": format!("pair {n}"), "cleared": true,
			}]})
		})
		.chain([
			json!({"op": "addTransactions", "account": brokerage, "transactions": [{
				"date": "2026-11-10", "amount": -10_004, "payee": {"transferTo": everyday},
				"notes": "pair 3",
			}]}),
		])
		.collect();
	actual_apply(&oracle, &base, Value::Array(adds), &added, 1);
	let after_add = actual_reads(&oracle, &added);
	let (moving, _, _) = pair_view(&after_add, &brokerage, "pair 3");
	let (borrowed, _, dropped) = pair_view(&after_add, &loan, "pair 2");
	assert_eq!(
		dropped["category"],
		Value::Null,
		"Actual drops the envelope"
	);
	let edits: Vec<Value> = pairs
		.iter()
		.enumerate()
		.map(|(n, (from, _))| {
			let (id, _, _) = pair_view(&after_add, from, &format!("pair {n}"));
			json!({"op": "updateTransaction", "id": id,
				"fields": {"amount": -12_001 - n as i64, "notes": format!("pair {n} edited")}})
		})
		.chain([
			json!({"op": "updateTransaction", "id": {"transferOf": borrowed},
				"fields": {"category": groceries}}),
			json!({"op": "updateTransaction", "id": {"transferOf": moving},
				"fields": {"category": groceries}}),
			json!({"op": "updateTransaction", "id": moving,
				"fields": {"account": rainy, "amount": -12_004, "notes": "pair 3 edited"}}),
		])
		.collect();
	let edited = scratch.join("actual-edited.zip");
	actual_apply(&oracle, &added, Value::Array(edits), &edited, 2);
	let theirs = actual_reads(&oracle, &edited);

	let typed_in = pairs
		.iter()
		.map(|(from, _)| from)
		.chain([&rainy])
		.enumerate();
	for (n, from) in typed_in {
		let notes = format!("pair {n} edited");
		let (_, our_source, our_other) = pair_view(&ours, from, &notes);
		let (_, their_source, their_other) = pair_view(&theirs, from, &notes);
		assert_eq!(our_source, their_source, "pair {n}, the side typed in");
		assert_eq!(our_other, their_other, "pair {n}, the other side");
	}
	let (_, moved, moved_other) = pair_view(&ours, &rainy, "pair 3 edited");
	assert_eq!(
		(&moved["category"], &moved_other["category"]),
		(&Value::Null, &Value::Null),
		"on→on clears both sides"
	);
	for account in [&everyday, &brokerage, &loan, &rainy] {
		assert_eq!(
			ours["computed"]["accounts"][account],
			theirs["computed"]["accounts"][account]
		);
	}
	assert_eq!(
		ours["computed"]["months"]["2026-11"],
		theirs["computed"]["months"]["2026-11"]
	);
}

/// Live rules that mention any of `payees`, with every payee id written as
/// its name so two budgets that made the same payees compare.
fn rules_naming(dump: &Value, payees: &[&str]) -> Vec<(Value, Value)> {
	let names: BTreeMap<String, String> = rows(dump, "payees")
		.iter()
		.map(|p| {
			(
				p["id"].as_str().unwrap().to_owned(),
				p["name"].as_str().unwrap_or_default().to_owned(),
			)
		})
		.collect();
	let mut found: Vec<(Value, Value)> = rows(dump, "rules")
		.iter()
		.filter(|r| r["tombstone"] != 1)
		.filter(|r| {
			let conditions = r["conditions"].as_str().unwrap_or_default();
			payees.iter().any(|p| conditions.contains(p))
		})
		.map(|r| {
			let mut conditions: Value =
				serde_json::from_str(r["conditions"].as_str().unwrap()).unwrap();
			for condition in conditions.as_array_mut().unwrap() {
				if let Some(name) = condition["value"].as_str().and_then(|id| names.get(id)) {
					condition["value"] = Value::String(name.clone());
				}
			}
			let actions: Value = serde_json::from_str(r["actions"].as_str().unwrap()).unwrap();
			(conditions, actions)
		})
		.collect();
	found.sort_by_key(|rule| rule.0.to_string() + &rule.1.to_string());
	found
}

/// A budget with one checking account and two payees Actual made, "Cafe A"
/// and "Cafe B", exported for both sides to start from.
fn two_cafes(scratch: &Scratch, oracle: &Path) -> (PathBuf, String, String, String) {
	let session = import(scratch, &small_zip(), "base");
	let everyday = new_account(&session, "Joint checking", NewAccountKind::Checking, 0);
	let groceries = category(&session, "Groceries");
	let utilities = category(&session, "Utilities");
	let base = scratch.join("base.zip");
	export(&session, &base);
	session.close().unwrap();
	let with_payees = scratch.join("with-payees.zip");
	actual_apply(
		oracle,
		&base,
		json!([
			{"op": "createPayee", "id": "cafe-a", "name": "Cafe A"},
			{"op": "createPayee", "id": "cafe-b", "name": "Cafe B"},
		]),
		&with_payees,
		11,
	);
	(with_payees, everyday, groceries, utilities)
}

fn visit(day: u32, payee: &str, category: Option<&str>) -> Value {
	let mut row = json!({"date": format!("2026-11-{day:02}"), "amount": -450 - i64::from(day),
		"payee": payee});
	if let Some(category) = category {
		row["category"] = Value::String(category.to_owned());
	}
	row
}

/// Quick entry for `payee` on day `day` of November, as the app sends it.
fn typed_visit(session: &Session, account: &str, day: u32, payee: &str, category: Option<&str>) {
	let mut draft = entry(
		&format!("visit-{day}"),
		account,
		&format!("2026-11-{day:02}"),
		-450 - i64::from(day),
	);
	draft.payee_id = Some(payee.to_owned());
	draft.category_id = category.map(str::to_owned);
	draft.cleared = true;
	add(session, draft);
}

fn category_on_day(dump: &Value, day: u32) -> Value {
	let date = 20_261_100 + i64::from(day);
	rows(dump, "transactions")
		.iter()
		.find(|t| t["date"] == date && t["tombstone"] != 1)
		.unwrap()["category"]
		.clone()
}

fn merge_a_into_b() -> Command {
	Command::MergePayees {
		target_payee_id: "cafe-b".to_owned(),
		payee_ids: vec!["cafe-a".to_owned()],
	}
}

#[test]
fn quick_entry_for_a_merged_payee_uses_the_category_its_old_name_learned() {
	// R-ACC-4 with R-ACC-5: "Cafe A" learns Groceries and is merged into
	// "Cafe B". Actual remaps rules through payee_mapping (§4.5), so the next
	// entry for Cafe B with no category gets Groceries.
	let scratch = Scratch::new("merge-fill");
	let Some(oracle) = oracle() else {
		return;
	};
	let (base, everyday, groceries, _) = two_cafes(&scratch, &oracle);

	let veritas = import(&scratch, &base, "veritas");
	for day in [1, 2, 3] {
		typed_visit(&veritas, &everyday, day, "cafe-a", Some(&groceries));
	}
	perform(&veritas, merge_a_into_b());
	typed_visit(&veritas, &everyday, 8, "cafe-b", None);
	let memory = veritas.payee_memory("cafe-b".to_owned()).unwrap().unwrap();
	assert_eq!(
		memory.category_id.as_deref(),
		Some(groceries.as_str()),
		"payee memory reads through the merge"
	);
	let ours_zip = scratch.join("veritas.zip");
	export(&veritas, &ours_zip);
	let ours = actual_reads(&oracle, &ours_zip);

	let learned = scratch.join("actual.zip");
	actual_apply(
		&oracle,
		&base,
		json!([
			{"op": "addTransactions", "account": everyday, "learnCategories": true,
				"transactions": ([1, 2, 3].map(|day| visit(day, "cafe-a", Some(&groceries))))},
			{"op": "mergePayees", "target": "cafe-b", "merge": ["cafe-a"]},
			{"op": "addTransactions", "account": everyday,
				"transactions": [visit(8, "cafe-b", None)]},
		]),
		&learned,
		12,
	);
	let theirs = actual_reads(&oracle, &learned);
	assert_eq!(category_on_day(&theirs, 8), json!(groceries));
	assert_eq!(category_on_day(&ours, 8), category_on_day(&theirs, 8));
}

#[test]
fn relearning_after_a_merge_updates_the_merged_rule_as_actual_does() {
	// §4.5: learning updates every `payee is <payee>` setter rule, matched on
	// the mapped payee, the way Actual's in-memory rules are remapped by
	// `migrateIds`. After Cafe A (Groceries) is merged into Cafe B and Cafe B
	// is put under Utilities three times, the next entry gets Utilities.
	let scratch = Scratch::new("merge-relearn");
	let Some(oracle) = oracle() else {
		return;
	};
	let (base, everyday, groceries, utilities) = two_cafes(&scratch, &oracle);

	let veritas = import(&scratch, &base, "veritas");
	for day in [1, 2, 3] {
		typed_visit(&veritas, &everyday, day, "cafe-a", Some(&groceries));
	}
	perform(&veritas, merge_a_into_b());
	for day in [5, 6, 7] {
		typed_visit(&veritas, &everyday, day, "cafe-b", Some(&utilities));
	}
	typed_visit(&veritas, &everyday, 9, "cafe-b", None);
	let ours_zip = scratch.join("veritas.zip");
	export(&veritas, &ours_zip);
	let ours = actual_reads(&oracle, &ours_zip);

	// Actual's API runs the rules over a category it is given, so the three
	// Utilities rows are added, then set by hand, and the fourth learning
	// add is the one that sees Utilities as the payee's most common category.
	let added = scratch.join("actual-added.zip");
	actual_apply(
		&oracle,
		&base,
		json!([
			{"op": "addTransactions", "account": everyday, "learnCategories": true,
				"transactions": ([1, 2, 3].map(|day| visit(day, "cafe-a", Some(&groceries))))},
			{"op": "mergePayees", "target": "cafe-b", "merge": ["cafe-a"]},
			{"op": "addTransactions", "account": everyday,
				"transactions": ([5, 6, 7].map(|day| visit(day, "cafe-b", Some(&utilities))))},
		]),
		&added,
		12,
	);
	let after_add = actual_reads(&oracle, &added);
	let mut ops: Vec<Value> = rows(&after_add, "transactions")
		.iter()
		.filter(|t| t["description"] == "cafe-b" && t["tombstone"] != 1)
		.map(
			|t| json!({"op": "updateTransaction", "id": t["id"], "fields": {"category": utilities}}),
		)
		.collect();
	assert_eq!(ops.len(), 3);
	ops.push(
		json!({"op": "addTransactions", "account": everyday, "learnCategories": true,
		"transactions": [visit(8, "cafe-b", Some(&utilities))]}),
	);
	ops.push(json!({"op": "addTransactions", "account": everyday,
		"transactions": [visit(9, "cafe-b", None)]}));
	let learned = scratch.join("actual-learned.zip");
	actual_apply(&oracle, &added, Value::Array(ops), &learned, 13);
	let theirs = actual_reads(&oracle, &learned);
	assert_eq!(category_on_day(&theirs, 9), json!(utilities));

	assert_eq!(
		category_on_day(&ours, 9),
		category_on_day(&theirs, 9),
		"the entry after relearning"
	);
	assert_eq!(
		rules_naming(&ours, &["cafe-a", "cafe-b"]),
		rules_naming(&theirs, &["cafe-a", "cafe-b"]),
		"one setter rule, now Utilities"
	);
}

#[test]
fn a_one_of_rule_for_a_merged_payee_stops_learning_adding_another() {
	// §4.5: no new rule is learned when a `payee oneOf […]` rule already sets
	// the category, and Actual reads that list through payee_mapping. The
	// list names Cafe A; once Cafe A is merged into Cafe B, Cafe B learning
	// Groceries finds it and adds nothing.
	let scratch = Scratch::new("merge-one-of");
	let Some(oracle) = oracle() else {
		return;
	};
	let (cafes, everyday, groceries, _) = two_cafes(&scratch, &oracle);
	let base = scratch.join("with-rule.zip");
	actual_apply(
		&oracle,
		&cafes,
		json!([{"op": "createRule", "id": "cafes-are-groceries",
			"conditions": [{"op": "oneOf", "field": "payee", "value": ["cafe-a"]}],
			"actions": [{"op": "set", "field": "category", "value": groceries}]}]),
		&base,
		14,
	);

	let veritas = import(&scratch, &base, "veritas");
	perform(&veritas, merge_a_into_b());
	for day in [1, 2, 3] {
		typed_visit(&veritas, &everyday, day, "cafe-b", Some(&groceries));
	}
	let ours_zip = scratch.join("veritas.zip");
	export(&veritas, &ours_zip);
	let ours = actual_reads(&oracle, &ours_zip);

	let learned = scratch.join("actual.zip");
	actual_apply(
		&oracle,
		&base,
		json!([
			{"op": "mergePayees", "target": "cafe-b", "merge": ["cafe-a"]},
			{"op": "addTransactions", "account": everyday, "learnCategories": true,
				"transactions": ([1, 2, 3].map(|day| visit(day, "cafe-b", Some(&groceries))))},
		]),
		&learned,
		15,
	);
	let theirs = actual_reads(&oracle, &learned);
	let rules = rules_naming(&theirs, &["cafe-a", "cafe-b"]);
	assert_eq!(rules.len(), 1, "Actual keeps only the oneOf rule");
	assert_eq!(rules_naming(&ours, &["cafe-a", "cafe-b"]), rules);
}

/// A split parent and its live lines, lines ordered by amount, in the
/// columns both sides are expected to write the same.
fn split_view(dump: &Value, notes: &str) -> Value {
	let transactions = by_id(dump, "transactions");
	let parent = transactions
		.values()
		.find(|t| t["notes"] == notes && t["isParent"] == 1 && t["tombstone"] != 1)
		.unwrap_or_else(|| panic!("no live split with notes {notes}"));
	let view = |row: &Value| {
		json!({
			"acct": row["acct"], "amount": row["amount"], "description": row["description"],
			"category": row["category"], "cleared": row["cleared"], "reconciled": row["reconciled"],
			"isParent": row["isParent"], "isChild": row["isChild"], "error": row["error"],
		})
	};
	let mut lines: Vec<&Value> = transactions
		.values()
		.filter(|t| t["parent_id"] == parent["id"] && t["isChild"] == 1 && t["tombstone"] != 1)
		.copied()
		.collect();
	lines.sort_by_key(|t| t["amount"].as_i64());
	json!({"parent": view(parent), "lines": lines.into_iter().map(view).collect::<Vec<_>>()})
}

#[test]
fn editing_a_split_in_an_off_budget_account_writes_what_actual_writes() {
	// §4.3 with edge case 5: an off-budget row never holds a category, and
	// that holds for split lines too. The split is added on both sides, then
	// edited: a new total, both lines kept, and a third line sent with a
	// category, which Actual's batch update drops for an off-budget account.
	let scratch = Scratch::new("off-budget-split");
	let session = import(&scratch, &small_zip(), "base");
	let brokerage = new_account(&session, "Brokerage", NewAccountKind::Investment, 0);
	let groceries = category(&session, "Groceries");
	let base = scratch.join("base.zip");
	export(&session, &base);
	session.close().unwrap();

	let veritas = import(&scratch, &base, "veritas");
	let mut draft = entry("fees", &brokerage, "2026-11-12", -9_000);
	draft.notes = Some("fees".to_owned());
	draft.cleared = true;
	draft.splits = vec![line(-6_000, Some(&groceries)), line(-3_000, None)];
	add(&veritas, draft.clone());
	let lines = veritas.register_row("fees".to_owned()).unwrap().lines;
	let id_of = |amount: i64| {
		lines
			.iter()
			.find(|l| l.amount == amount)
			.map(|l| l.id.clone())
			.unwrap()
	};
	draft.amount = -10_000;
	draft.splits = vec![
		SplitLineDraft {
			id: Some(id_of(-6_000)),
			..line(-6_000, None)
		},
		SplitLineDraft {
			id: Some(id_of(-3_000)),
			..line(-3_000, None)
		},
		line(-1_000, Some(&groceries)),
	];
	edit(&veritas, "fees", draft);
	let row = veritas.register_row("fees".to_owned()).unwrap();
	assert!(row.lines.iter().all(|l| l.category_id.is_none()));
	let ours_zip = scratch.join("veritas.zip");
	export(&veritas, &ours_zip);
	let Some(oracle) = oracle() else {
		return;
	};
	let ours = actual_reads(&oracle, &ours_zip);

	let added = scratch.join("actual-added.zip");
	actual_apply(
		&oracle,
		&base,
		json!([{"op": "addTransactions", "account": brokerage, "transactions": [{
			"id": "fees", "date": "2026-11-12", "amount": -9_000, "notes": "fees", "cleared": true,
			"subtransactions": [
				{"id": "fees-1", "amount": -6_000, "category": groceries},
				{"id": "fees-2", "amount": -3_000},
			],
		}]}]),
		&added,
		21,
	);
	let edited = scratch.join("actual-edited.zip");
	actual_apply(
		&oracle,
		&added,
		json!([{"op": "updateTransaction", "id": "fees", "fields": {
			"amount": -10_000,
			"subtransactions": [
				{"id": "fees-1", "amount": -6_000},
				{"id": "fees-2", "amount": -3_000},
				{"amount": -1_000, "category": groceries},
			],
		}}]),
		&edited,
		22,
	);
	let theirs = actual_reads(&oracle, &edited);
	assert_eq!(split_view(&ours, "fees"), split_view(&theirs, "fees"));
	assert_eq!(
		ours["computed"]["accounts"][&brokerage],
		theirs["computed"]["accounts"][&brokerage]
	);
	assert_eq!(
		ours["computed"]["months"]["2026-11"],
		theirs["computed"]["months"]["2026-11"]
	);
}

const SPLIT_ERROR: &str = r#"{"type":"SplitTransactionError","version":1,"difference":-500}"#;

fn stored_error(scratch: &Scratch, name: &str, id: &str) -> Option<String> {
	sqlite(scratch, name)
		.query_row(
			"SELECT split_error FROM transactions WHERE id = ?1",
			[id],
			|r| r.get(0),
		)
		.unwrap()
}

#[test]
fn rebalancing_an_imported_unbalanced_split_clears_the_error_actual_shows() {
	// Edge case 6: an unbalanced split from Actual is shown with its
	// difference. Once the user rebalances it, Actual must stop flagging it:
	// its register reads the stored `error` (TransactionsTable.tsx:2782-2792)
	// and `recalculateSplit` writes null for a split that adds up.
	let scratch = Scratch::new("rebalance");
	let session = import(&scratch, &small_zip(), "budget");
	let everyday = new_account(&session, "Joint checking", NewAccountKind::Checking, 0);
	let groceries = category(&session, "Groceries");
	let session = reimported_with(
		&scratch,
		&session,
		"budget",
		&format!(
			"INSERT INTO transactions (id, acct, date, amount, isParent, isChild, cleared, sort_order, tombstone, error)
			 VALUES ('odd', '{everyday}', 20261101, -3000, 1, 0, 1, 3, 0, '{SPLIT_ERROR}');
			 INSERT INTO transactions (id, acct, date, amount, isParent, isChild, parent_id, category, cleared, sort_order, tombstone)
			 VALUES ('odd-1', '{everyday}', 20261101, -2500, 0, 1, 'odd', '{groceries}', 1, -1, 0);"
		),
	);
	assert_eq!(
		session
			.register_row("odd".to_owned())
			.unwrap()
			.split_difference,
		Some(-500)
	);

	let mut fixed = entry("odd", &everyday, "2026-11-01", -3000);
	fixed.cleared = true;
	fixed.splits = vec![
		SplitLineDraft {
			id: Some("odd-1".to_owned()),
			..line(-2500, Some(&groceries))
		},
		line(-500, Some(&groceries)),
	];
	edit(&session, "odd", fixed);
	assert_eq!(
		session
			.register_row("odd".to_owned())
			.unwrap()
			.split_difference,
		None
	);
	session.undo().unwrap();
	assert_eq!(
		stored_error(&scratch, "budget", "odd").as_deref(),
		Some(SPLIT_ERROR),
		"undo puts Actual's error back"
	);
	session.redo().unwrap();
	let zip = scratch.join("fixed.zip");
	export(&session, &zip);
	session.close().unwrap();
	let flagged: Option<String> = actual_file::open(&zip)
		.query_row("SELECT error FROM transactions WHERE id = 'odd'", [], |r| {
			r.get(0)
		})
		.unwrap();
	assert_eq!(
		flagged, None,
		"the split adds up now, so Actual must not flag it"
	);
	let Some(oracle) = oracle() else {
		return;
	};
	let actual = actual_reads(&oracle, &zip);
	assert_eq!(by_id(&actual, "transactions")["odd"]["error"], Value::Null);
}

#[test]
fn an_imported_split_with_a_deleted_line_keeps_that_line_deleted() {
	// A split Actual wrote after the user removed one of its lines: the
	// removed line is a tombstoned child. It must not count, show, come back
	// on an edit or a duplicate, or change what Actual reads.
	let scratch = Scratch::new("deleted-line");
	let session = import(&scratch, &small_zip(), "budget");
	let everyday = new_account(&session, "Joint checking", NewAccountKind::Checking, 10_000);
	let groceries = category(&session, "Groceries");
	let utilities = category(&session, "Utilities");
	let session = reimported_with(
		&scratch,
		&session,
		"budget",
		&format!(
			"INSERT INTO transactions (id, acct, date, amount, isParent, isChild, cleared, sort_order, tombstone)
			 VALUES ('bill', '{everyday}', 20261104, -3000, 1, 0, 0, 5, 0);
			 INSERT INTO transactions (id, acct, date, amount, isParent, isChild, parent_id, category, cleared, sort_order, tombstone)
			 VALUES ('bill-1', '{everyday}', 20261104, -2000, 0, 1, 'bill', '{groceries}', 0, -1, 0),
			        ('bill-2', '{everyday}', 20261104, -1000, 0, 1, 'bill', '{utilities}', 0, -2, 0),
			        ('bill-gone', '{everyday}', 20261104, -700, 0, 1, 'bill', '{utilities}', 0, -3, 1);"
		),
	);
	let shown = session.register_row("bill".to_owned()).unwrap();
	assert_eq!(
		shown
			.lines
			.iter()
			.map(|l| l.id.as_str())
			.collect::<Vec<_>>(),
		["bill-1", "bill-2"]
	);
	assert_eq!(shown.split_difference, None);
	assert_eq!(account(&session, &everyday).total, 7_000);

	let mut edited = entry("bill", &everyday, "2026-11-04", -3000);
	edited.splits = vec![
		SplitLineDraft {
			id: Some("bill-1".to_owned()),
			..line(-1800, Some(&groceries))
		},
		SplitLineDraft {
			id: Some("bill-2".to_owned()),
			..line(-1000, Some(&utilities))
		},
		line(-200, Some(&utilities)),
	];
	let mut reviving = edited.clone();
	reviving.splits[2].id = Some("bill-gone".to_owned());
	assert!(
		session
			.perform(Command::EditTransaction {
				transaction_id: "bill".to_owned(),
				transaction: reviving,
			})
			.is_err(),
		"a deleted line can't be edited back to life"
	);
	edit(&session, "bill", edited);
	perform(
		&session,
		Command::DuplicateTransaction {
			transaction_id: "bill".to_owned(),
			new_id: Some("bill-copy".to_owned()),
		},
	);
	let copy = session.register_row("bill-copy".to_owned()).unwrap();
	assert_eq!(
		copy.lines.iter().map(|l| l.amount).collect::<Vec<_>>(),
		[-1800, -1000, -200]
	);
	assert_eq!(account(&session, &everyday).total, 4_000);
	let budget = session.budget_month(NOVEMBER, TODAY.to_owned()).unwrap();
	let spent = |id: &str| {
		budget
			.groups
			.iter()
			.flat_map(|g| &g.envelopes)
			.find(|e| e.id == id)
			.unwrap()
			.spent
	};
	let zip = scratch.join("bill.zip");
	export(&session, &zip);
	session.close().unwrap();
	let gone: (i64, Option<String>) = actual_file::open(&zip)
		.query_row(
			"SELECT tombstone, parent_id FROM transactions WHERE id = 'bill-gone'",
			[],
			|r| Ok((r.get(0)?, r.get(1)?)),
		)
		.unwrap();
	assert_eq!(gone, (1, Some("bill".to_owned())));

	let Some(oracle) = oracle() else {
		return;
	};
	let actual = actual_reads(&oracle, &zip);
	assert_eq!(
		actual["computed"]["accounts"][&everyday]["balance"].as_i64(),
		Some(4_000)
	);
	let november = &actual["computed"]["months"]["2026-11"]["categories"];
	for id in [&groceries, &utilities] {
		assert_eq!(november[id]["spent"].as_i64(), Some(spent(id)));
	}
}

/// Everything the Accounts screens show: the account list, every register
/// row and every payee.
fn screens(session: &Session) -> (veritas_ffi::AccountList, Vec<RegisterRow>, Vec<PayeeDetail>) {
	(
		session.accounts().unwrap(),
		register(session, RegisterScope::All),
		session.payees().unwrap(),
	)
}

#[test]
fn undo_walks_a_session_of_account_work_back_step_by_step_and_redo_replays_it() {
	// R-REL-5 over the Accounts commands: each one is a single undo step, so
	// undoing all of them shows the screens exactly as they opened, and redo
	// brings back exactly what the session made.
	use NewAccountKind::{Checking, CreditCard, Savings};
	let scratch = Scratch::new("undo");
	let session = import(&scratch, &small_zip(), "budget");
	let groceries = category(&session, "Groceries");
	let start = screens(&session);

	let mut steps = 0;
	let mut step = |command: Command| {
		perform(&session, command);
		steps += 1;
	};
	let create = |name: &str, kind, starting_balance| Command::CreateAccount {
		account: NewAccount {
			name: name.to_owned(),
			kind,
			starting_balance,
			loan: None,
			savings_rate: None,
		},
	};
	step(create("Joint checking", Checking, 120_000));
	step(create("Rainy day", Savings, 0));
	step(create("Old card", CreditCard, 4_000));
	let ids: BTreeMap<String, String> = session
		.accounts()
		.unwrap()
		.accounts
		.into_iter()
		.map(|a| (a.name, a.id))
		.collect();
	let (everyday, rainy, card) = (
		ids["Joint checking"].clone(),
		ids["Rainy day"].clone(),
		ids["Old card"].clone(),
	);
	let mut save = entry("save", &everyday, "2026-11-03", -20_000);
	save.payee_id = Some(transfer_payee(&session, &rainy));
	step(Command::AddTransaction { transaction: save });
	let mut shop = entry("shop", &everyday, "2026-11-04", -3_300);
	shop.payee_name = Some("Corner Cafe".to_owned());
	shop.splits = vec![line(-3_000, Some(&groceries)), line(-300, None)];
	step(Command::AddTransaction {
		transaction: shop.clone(),
	});
	shop.amount = -3_500;
	shop.splits = vec![line(-3_500, Some(&groceries))];
	step(Command::EditTransaction {
		transaction_id: "shop".to_owned(),
		transaction: shop,
	});
	step(Command::SetCleared {
		transaction_ids: vec!["save".to_owned(), "shop".to_owned()],
		cleared: true,
	});
	step(Command::AddReconcileAdjustment {
		account_id: everyday.clone(),
		statement_balance: 96_400,
	});
	step(Command::FinishReconcile {
		account_id: everyday.clone(),
		statement_balance: 96_400,
	});
	let cafe = session
		.register_row("shop".to_owned())
		.unwrap()
		.payee_id
		.unwrap();
	let grocer = session
		.payees()
		.unwrap()
		.into_iter()
		.find(|p| p.name == "Corner Grocer")
		.unwrap()
		.id;
	step(Command::RenamePayee {
		payee_id: cafe.clone(),
		name: "The Corner Cafe".to_owned(),
	});
	step(Command::SetPayeeFavorite {
		payee_id: grocer.clone(),
		favorite: true,
	});
	step(Command::MergePayees {
		target_payee_id: grocer,
		payee_ids: vec![cafe],
	});
	step(Command::CreateAccountGroup {
		name: "Cards".to_owned(),
	});
	step(Command::SetAccountNote {
		account_id: card.clone(),
		text: "Cancelled in October".to_owned(),
	});
	step(Command::MoveAccount {
		account_id: rainy.clone(),
		before_account_id: Some(everyday.clone()),
	});
	step(Command::CloseAccount {
		account_id: card,
		transfer_to_account_id: Some(everyday.clone()),
		category_id: None,
		final_interest: None,
	});
	step(Command::DuplicateTransaction {
		transaction_id: "save".to_owned(),
		new_id: Some("save-again".to_owned()),
	});
	step(Command::DeleteTransaction {
		transaction_id: "save".to_owned(),
	});
	let end = screens(&session);
	assert_ne!(end, start);
	assert_eq!(
		account(&session, &rainy).total,
		20_000,
		"the deleted transfer took its pair with it, the duplicate made its own"
	);

	for _ in 0..steps {
		session.undo().unwrap();
	}
	assert_eq!(screens(&session), start, "after undoing all {steps} steps");
	for _ in 0..steps {
		session.redo().unwrap();
	}
	assert_eq!(screens(&session), end, "after redoing them");
	session.close().unwrap();
	let reopened = reopen(&scratch, "budget");
	assert_eq!(screens(&reopened), end, "and on disk");
}

#[test]
fn register_pages_add_up_to_the_whole_register_and_follow_every_commit() {
	// R-PERF-3's paging: the screen asks for one page at a time, so pages
	// must tile the register with no row lost or repeated, carry the right
	// running balance, and never serve a page from before the last commit,
	// undo or redo.
	let scratch = Scratch::new("paging");
	let session = import(&scratch, &small_zip(), "budget");
	let everyday = new_account(&session, "Joint checking", NewAccountKind::Checking, 50_000);
	for n in 0..23 {
		let day = 1 + n % 6;
		let mut draft = entry(
			&format!("row-{n}"),
			&everyday,
			&format!("2026-11-{day:02}"),
			-100 - n,
		);
		draft.cleared = n % 2 == 0;
		add(&session, draft);
	}
	let scope = in_account(&everyday);
	let page = |offset: u64, limit: u64| {
		session
			.register(
				scope.clone(),
				RegisterFilter::default(),
				NEWEST_FIRST,
				offset,
				limit,
			)
			.unwrap()
	};
	let whole = page(0, 1_000);
	assert_eq!(whole.total, 24);
	let mut tiled = Vec::new();
	for offset in (0..30).step_by(5) {
		let next = page(offset, 5);
		assert_eq!(next.total, 24);
		tiled.extend(next.rows);
	}
	assert_eq!(tiled, whole.rows);
	assert_eq!(
		whole.rows[0].running_balance,
		Some(account(&session, &everyday).total)
	);
	for pair in whole.rows.windows(2) {
		assert_eq!(
			pair[0].running_balance.unwrap() - pair[0].amount,
			pair[1].running_balance.unwrap()
		);
	}
	let oldest_first = session
		.register(
			scope.clone(),
			RegisterFilter::default(),
			RegisterSort {
				key: RegisterSortKey::Date,
				ascending: true,
			},
			0,
			1_000,
		)
		.unwrap();
	let mut reversed = whole.rows.clone();
	reversed.reverse();
	assert_eq!(
		oldest_first.rows, reversed,
		"Actual 26.12 keeps each row's balance after it when the oldest comes first"
	);

	let top_before = page(0, 3).rows;
	let mut late = entry("late", &everyday, "2026-11-30", -7_777);
	late.notes = Some("late fee".to_owned());
	add(&session, late);
	let after_add = page(0, 3);
	assert_eq!(after_add.total, 25);
	assert_eq!(after_add.rows[0].id, "late");
	assert_eq!(
		after_add.rows[0].running_balance,
		Some(account(&session, &everyday).total)
	);
	session.undo().unwrap();
	assert_eq!(page(0, 3).rows, top_before, "undo is seen by the next page");
	session.redo().unwrap();
	assert_eq!(page(0, 3).rows[0].id, "late", "and so is redo");

	let mut cheaper = entry("row-0", &everyday, "2026-11-01", -50);
	cheaper.cleared = true;
	edit(&session, "row-0", cheaper);
	let edited = page(0, 1_000);
	assert_eq!(
		edited.rows[0].running_balance,
		Some(account(&session, &everyday).total)
	);
	let row = edited.rows.iter().find(|r| r.id == "row-0").unwrap();
	assert_eq!(row.amount, -50);
}

#[test]
fn closing_an_account_a_bill_pays_into_leaves_the_bill_as_actual_does() {
	// §4.9: a close writes `closed` and the closing transfer, nothing else.
	// A monthly savings transfer scheduled into the account stays exactly
	// as Actual keeps it when Actual closes the same account.
	let scratch = Scratch::new("close-scheduled");
	let session = import(&scratch, &small_zip(), "base");
	let everyday = new_account(&session, "Joint checking", NewAccountKind::Checking, 50_000);
	let rainy = new_account(&session, "Rainy day", NewAccountKind::Savings, 8_000);
	let into_rainy = transfer_payee(&session, &rainy);
	let base = scratch.join("base.zip");
	export(&session, &base);
	session.close().unwrap();
	let Some(oracle) = oracle() else {
		return;
	};
	let scheduled = scratch.join("scheduled.zip");
	actual_apply(
		&oracle,
		&base,
		json!([{"op": "createSchedule", "id": "monthly-save", "name": "Monthly savings",
			"payee": into_rainy, "account": everyday, "amount": -10_000, "amountOp": "is",
			"date": {"start": "2026-12-01", "frequency": "monthly", "interval": 1, "patterns": [],
				"skipWeekend": false, "weekendSolveMode": "after", "endMode": "never"}}]),
		&scheduled,
		21,
	);

	let veritas = import(&scratch, &scheduled, "veritas");
	perform(
		&veritas,
		Command::CloseAccount {
			account_id: rainy.clone(),
			transfer_to_account_id: Some(everyday.clone()),
			category_id: None,
			final_interest: None,
		},
	);
	assert!(account(&veritas, &rainy).closed);
	let ours_zip = scratch.join("veritas.zip");
	export(&veritas, &ours_zip);
	let ours = actual_reads(&oracle, &ours_zip);

	let closed = scratch.join("actual-closed.zip");
	actual_apply(
		&oracle,
		&scheduled,
		json!([{"op": "closeAccount", "id": rainy, "transferAccount": everyday}]),
		&closed,
		22,
	);
	let theirs = actual_reads(&oracle, &closed);
	assert_eq!(ours["tables"]["schedules"], theirs["tables"]["schedules"]);
	assert_eq!(ours["tables"]["rules"], theirs["tables"]["rules"]);
	assert_eq!(
		ours["computed"]["schedules"],
		theirs["computed"]["schedules"]
	);
	assert_eq!(ours["computed"]["accounts"], theirs["computed"]["accounts"]);
	let (_, our_close, our_deposit) = pair_view(&ours, &rainy, "Closing account");
	let (_, their_close, their_deposit) = pair_view(&theirs, &rainy, "Closing account");
	assert_eq!(our_close, their_close, "the closing transfer");
	assert_eq!(our_deposit, their_deposit, "its other side");
	let closed_flag = |dump: &Value| by_id(dump, "accounts")[&rainy]["closed"].clone();
	assert_eq!(closed_flag(&ours), json!(1));
	assert_eq!(closed_flag(&ours), closed_flag(&theirs));
}

fn noted(id: &str, account: &str, date: &str, amount: i64, notes: &str) -> TransactionDraft {
	TransactionDraft {
		notes: Some(notes.to_owned()),
		payee_name: Some("Corner grocer".to_owned()),
		..entry(id, account, date, amount)
	}
}

fn filtered(session: &Session, account: &str, filter: RegisterFilter) -> Vec<RegisterRow> {
	session
		.register(in_account(account), filter, NEWEST_FIRST, 0, 100_000)
		.unwrap()
		.rows
}

#[test]
fn the_register_charts_balances_counts_tags_and_keeps_running_balances_over_a_date_range() {
	// The Mac's register requests: balanceHistory, tags(), the exact tag
	// filter, and runningBalance with only a date range. Tags are read as
	// Actual's extractTagsFromText reads them (shared/tags.ts:34-48).
	let scratch = Scratch::new("register-history");
	let session = import(&scratch, &small_zip(), "budget");
	let everyday = new_account(
		&session,
		"Joint checking",
		NewAccountKind::Checking,
		100_000,
	);
	add(
		&session,
		noted("lunch", &everyday, "2026-11-16", -5_000, "#vtfood lunch"),
	);
	add(
		&session,
		noted("desk", &everyday, "2026-11-16", -2_000, "#vtfood#vtwork"),
	);
	add(
		&session,
		noted(
			"pay",
			&everyday,
			"2026-11-18",
			10_000,
			"pay ##vtfood #vtwork",
		),
	);
	let mut trip = noted("trip", &everyday, "2026-11-20", -3_000, "trip");
	trip.splits = vec![
		SplitLineDraft {
			notes: Some("#vttravel".to_owned()),
			..line(-1_000, None)
		},
		line(-2_000, None),
	];
	add(&session, trip);

	let history = session
		.balance_history(
			everyday.clone(),
			"2026-11-14".to_owned(),
			"2026-11-22".to_owned(),
		)
		.unwrap();
	let points: Vec<(&str, i64)> = history
		.points
		.iter()
		.map(|p| (p.date.as_str(), p.balance))
		.collect();
	assert_eq!(
		points,
		[
			("2026-11-14", 0),
			("2026-11-15", 100_000),
			("2026-11-16", 93_000),
			("2026-11-18", 103_000),
			("2026-11-20", 100_000),
			("2026-11-22", 100_000),
		]
	);
	assert_eq!(history.change, None, "the first balance is 0");
	let week = session
		.balance_history(
			everyday.clone(),
			"2026-11-15".to_owned(),
			"2026-11-18".to_owned(),
		)
		.unwrap();
	let week_change = week.change.unwrap();
	assert_eq!((week_change.tenths, week_change.debt), (30, None));
	assert!(
		session
			.balance_history(
				everyday.clone(),
				"2026-11-18".to_owned(),
				"2026-11-15".to_owned()
			)
			.is_err()
	);

	let tags: Vec<(String, u64)> = session
		.tags()
		.unwrap()
		.into_iter()
		.filter(|t| t.name.starts_with("vt"))
		.map(|t| (t.name, t.count))
		.collect();
	assert_eq!(
		tags,
		[
			("vtfood".to_owned(), 2),
			("vtwork".to_owned(), 2),
			("vttravel".to_owned(), 1)
		],
		"##vtfood is escaped, a line's notes count, ties go by name"
	);
	let counts = session.tags().unwrap();
	assert!(counts.windows(2).all(|w| w[0].count >= w[1].count));
	assert_eq!(
		session.register_row("desk".to_owned()).unwrap().tags,
		["vtfood", "vtwork"]
	);

	let tagged = |tag: &str| -> Vec<String> {
		filtered(
			&session,
			&everyday,
			RegisterFilter {
				tag: Some(tag.to_owned()),
				..RegisterFilter::default()
			},
		)
		.into_iter()
		.map(|row| row.id)
		.collect()
	};
	assert_eq!(tagged("vtwork"), ["pay", "desk"]);
	assert_eq!(tagged("vtfood"), ["desk", "lunch"]);
	assert_eq!(tagged("vttravel"), ["trip"]);
	assert!(tagged("vtwor").is_empty(), "the exact tag, not a substring");

	let whole: BTreeMap<String, Option<i64>> = register(&session, in_account(&everyday))
		.into_iter()
		.map(|row| (row.id, row.running_balance))
		.collect();
	let ranged = filtered(
		&session,
		&everyday,
		RegisterFilter {
			from: Some("2026-11-16".to_owned()),
			to: Some("2026-11-18".to_owned()),
			..RegisterFilter::default()
		},
	);
	assert_eq!(ranged.len(), 3);
	for row in &ranged {
		assert!(row.running_balance.is_some());
		assert_eq!(row.running_balance, whole[&row.id], "{}", row.id);
	}
	assert_eq!(ranged[0].running_balance, Some(103_000));
	let searched = filtered(
		&session,
		&everyday,
		RegisterFilter {
			from: Some("2026-11-16".to_owned()),
			search: Some("lunch".to_owned()),
			..RegisterFilter::default()
		},
	);
	assert_eq!(searched[0].running_balance, None);
}

#[test]
fn amounts_actual_cant_load_are_refused_before_anything_is_written() {
	// #56 follow-up: Actual can't load past 2^51 - 1 minor units
	// (shared/util.ts:426), so a command can't write one, and the mirror
	// leg's negation is checked.
	let scratch = Scratch::new("bounds");
	let session = import(&scratch, &small_zip(), "budget");
	let everyday = new_account(&session, "Joint checking", NewAccountKind::Checking, 0);
	let rainy = new_account(&session, "Rainy day", NewAccountKind::Savings, 0);
	let too_much = 1_i64 << 51;
	let overflow = |result: Result<Change, veritas_ffi::FfiError>| {
		matches!(result, Err(veritas_ffi::FfiError::Overflow))
	};
	assert!(overflow(session.perform(Command::AddTransaction {
		transaction: entry("huge", &everyday, "2026-11-16", -too_much),
	})));
	let mut split = entry("huge-split", &everyday, "2026-11-16", -10);
	split.splits = vec![line(too_much, None), line(-too_much - 10, None)];
	assert!(overflow(
		session.perform(Command::AddTransaction { transaction: split })
	));
	let mut moved = entry("moved", &everyday, "2026-11-16", -(too_much - 1));
	moved.payee_id = Some(transfer_payee(&session, &rainy));
	add(&session, moved.clone());
	assert_eq!(account(&session, &rainy).total, too_much - 1);
	moved.amount = i64::MIN;
	assert!(overflow(session.perform(Command::EditTransaction {
		transaction_id: "moved".to_owned(),
		transaction: moved,
	})));
	assert_eq!(account(&session, &rainy).total, too_much - 1);
	assert!(session.register_row("huge".to_owned()).is_err());
}

#[test]
fn imported_oddities_load_close_and_duplicate_as_actual_handles_them() {
	// #56 follow-ups: a numeric `last_reconciled`, an account whose only rows
	// are lines of a deleted split (it has no rows, so closing deletes it),
	// and duplicating an unbalanced split copies it as it is, error and all.
	let scratch = Scratch::new("oddities");
	let session = import(&scratch, &small_zip(), "budget");
	let everyday = new_account(&session, "Joint checking", NewAccountKind::Checking, 0);
	let stale = new_account(&session, "Old wallet", NewAccountKind::Cash, 0);
	let groceries = category(&session, "Groceries");
	let session = reimported_with(
		&scratch,
		&session,
		"budget",
		&format!(
			"UPDATE accounts SET last_reconciled = 1700000000000.0 WHERE id = '{everyday}';
			 INSERT INTO transactions (id, acct, date, amount, isParent, isChild, cleared, sort_order, tombstone, error)
			 VALUES ('odd', '{everyday}', 20261101, -3000, 1, 0, 1, 3, 0, '{SPLIT_ERROR}');
			 INSERT INTO transactions (id, acct, date, amount, isParent, isChild, parent_id, category, cleared, sort_order, tombstone)
			 VALUES ('odd-1', '{everyday}', 20261101, -2500, 0, 1, 'odd', '{groceries}', 1, -1, 0);
			 INSERT INTO transactions (id, acct, date, amount, isParent, isChild, cleared, sort_order, tombstone)
			 VALUES ('gone', '{stale}', 20261101, -700, 1, 0, 1, 4, 1);
			 INSERT INTO transactions (id, acct, date, amount, isParent, isChild, parent_id, cleared, sort_order, tombstone)
			 VALUES ('gone-1', '{stale}', 20261101, -700, 0, 1, 'gone', 1, -1, 0);"
		),
	);
	assert_eq!(
		account(&session, &everyday).last_reconciled.as_deref(),
		Some("1700000000000.0"),
		"the TEXT column keeps a number written as one as text, and it loads as stored"
	);

	perform(
		&session,
		Command::CloseAccount {
			account_id: stale.clone(),
			transfer_to_account_id: None,
			category_id: None,
			final_interest: None,
		},
	);
	assert!(
		session
			.accounts()
			.unwrap()
			.accounts
			.iter()
			.all(|a| a.id != stale),
		"no live rows, so it's deleted rather than closed"
	);

	perform(
		&session,
		Command::DuplicateTransaction {
			transaction_id: "odd".to_owned(),
			new_id: Some("odd-again".to_owned()),
		},
	);
	let copy = session.register_row("odd-again".to_owned()).unwrap();
	assert_eq!((copy.amount, copy.split_difference), (-3_000, Some(-500)));
	assert_eq!(copy.lines.len(), 1);
	assert!(!copy.cleared);
	assert_eq!(
		stored_error(&scratch, "budget", "odd-again").as_deref(),
		Some(SPLIT_ERROR)
	);
}

#[test]
fn closing_moves_the_whole_balance_cleared_or_not_and_files_an_expense_when_it_leaves() {
	// #56 follow-ups: a close with cleared and uncleared rows moves the total,
	// and a balance leaving the budget is spending in the category picked
	// (§4.9, CloseAccountModal.tsx:33-40).
	let scratch = Scratch::new("close-mixed");
	let session = import(&scratch, &small_zip(), "budget");
	let everyday = new_account(&session, "Joint checking", NewAccountKind::Checking, 0);
	let wallet = new_account(&session, "Wallet", NewAccountKind::Cash, 10_000);
	let brokerage = new_account(&session, "Brokerage", NewAccountKind::Investment, 0);
	let jar = new_account(&session, "Coin jar", NewAccountKind::Cash, 4_000);
	let groceries = category(&session, "Groceries");
	add(&session, entry("unchecked", &wallet, "2026-11-16", -2_500));
	let mut checked = entry("checked", &wallet, "2026-11-16", -1_000);
	checked.cleared = true;
	add(&session, checked);
	let before = account(&session, &wallet);
	assert_eq!((before.cleared, before.uncleared), (9_000, -2_500));

	perform(
		&session,
		Command::CloseAccount {
			account_id: wallet.clone(),
			transfer_to_account_id: Some(everyday.clone()),
			category_id: None,
			final_interest: None,
		},
	);
	let closed = account(&session, &wallet);
	assert!(closed.closed);
	assert_eq!(
		(closed.total, closed.cleared, closed.uncleared),
		(0, 2_500, -2_500),
		"the cleared closing transfer moves the total, uncleared rows included"
	);
	assert_eq!(account(&session, &everyday).total, 6_500);

	let spent_before = session
		.budget_month(NOVEMBER, TODAY.to_owned())
		.unwrap()
		.groups
		.into_iter()
		.flat_map(|g| g.envelopes)
		.find(|e| e.id == groceries)
		.unwrap()
		.spent;
	perform(
		&session,
		Command::CloseAccount {
			account_id: jar.clone(),
			transfer_to_account_id: Some(brokerage.clone()),
			category_id: Some(groceries.clone()),
			final_interest: None,
		},
	);
	let closing = register(&session, in_account(&jar))
		.into_iter()
		.find(|row| row.notes.as_deref() == Some("Closing account"))
		.unwrap();
	assert_eq!(
		(closing.amount, closing.category_id.as_deref()),
		(-4_000, Some(groceries.as_str()))
	);
	let other = session
		.register_row(closing.counterpart_id.unwrap())
		.unwrap();
	assert_eq!((other.amount, other.category_id), (4_000, None));
	let spent_after = session
		.budget_month(NOVEMBER, TODAY.to_owned())
		.unwrap()
		.groups
		.into_iter()
		.flat_map(|g| g.envelopes)
		.find(|e| e.id == groceries)
		.unwrap()
		.spent;
	assert_eq!(spent_after - spent_before, -4_000);
}

#[test]
fn a_just_imported_budget_has_its_import_snapshot_before_any_edit() {
	// R-REL-3: the budget as Actual handed it over is a restore point at
	// once, not only after the background open check, which a quick first
	// edit could beat.
	let scratch = Scratch::new("import-snapshot");
	let session = import(&scratch, &small_zip(), "budget");
	let snapshots = session.snapshots().unwrap();
	let imported = snapshots
		.iter()
		.find(|s| s.reason == veritas_ffi::SnapshotKind::Import)
		.expect("an import snapshot right away")
		.id
		.clone();
	let everyday = new_account(&session, "Joint checking", NewAccountKind::Checking, 0);
	session.restore_snapshot(imported).unwrap();
	assert!(
		session
			.accounts()
			.unwrap()
			.accounts
			.iter()
			.all(|a| a.id != everyday)
	);
}

#[test]
fn relearning_after_two_merges_in_a_row_updates_the_one_rule_as_actual_does() {
	// A chain: Cafe A learns Groceries, is merged into Cafe B, and Cafe B
	// into Cafe C. Cafe C is then put under Utilities three times. Actual
	// reads the rule through the flattened mapping and updates it, so the
	// next entry for Cafe C gets Utilities, with one rule left.
	let scratch = Scratch::new("merge-chain");
	let Some(oracle) = oracle() else {
		return;
	};
	let (cafes, everyday, groceries, utilities) = two_cafes(&scratch, &oracle);
	let base = scratch.join("three-cafes.zip");
	actual_apply(
		&oracle,
		&cafes,
		json!([{"op": "createPayee", "id": "cafe-c", "name": "Cafe C"}]),
		&base,
		31,
	);
	let into_c = || Command::MergePayees {
		target_payee_id: "cafe-c".to_owned(),
		payee_ids: vec!["cafe-b".to_owned()],
	};

	let veritas = import(&scratch, &base, "veritas");
	for day in [1, 2, 3] {
		typed_visit(&veritas, &everyday, day, "cafe-a", Some(&groceries));
	}
	perform(&veritas, merge_a_into_b());
	perform(&veritas, into_c());
	for day in [5, 6, 7] {
		typed_visit(&veritas, &everyday, day, "cafe-c", Some(&utilities));
	}
	typed_visit(&veritas, &everyday, 9, "cafe-c", None);
	let ours_zip = scratch.join("veritas.zip");
	export(&veritas, &ours_zip);
	let ours = actual_reads(&oracle, &ours_zip);

	let added = scratch.join("actual-added.zip");
	actual_apply(
		&oracle,
		&base,
		json!([
			{"op": "addTransactions", "account": everyday, "learnCategories": true,
				"transactions": ([1, 2, 3].map(|day| visit(day, "cafe-a", Some(&groceries))))},
			{"op": "mergePayees", "target": "cafe-b", "merge": ["cafe-a"]},
			{"op": "mergePayees", "target": "cafe-c", "merge": ["cafe-b"]},
			{"op": "addTransactions", "account": everyday,
				"transactions": ([5, 6, 7].map(|day| visit(day, "cafe-c", Some(&utilities))))},
		]),
		&added,
		32,
	);
	let after_add = actual_reads(&oracle, &added);
	let mut ops: Vec<Value> = rows(&after_add, "transactions")
		.iter()
		.filter(|t| t["description"] == "cafe-c" && t["tombstone"] != 1)
		.map(
			|t| json!({"op": "updateTransaction", "id": t["id"], "fields": {"category": utilities}}),
		)
		.collect();
	assert_eq!(ops.len(), 3);
	ops.push(
		json!({"op": "addTransactions", "account": everyday, "learnCategories": true,
		"transactions": [visit(8, "cafe-c", Some(&utilities))]}),
	);
	ops.push(json!({"op": "addTransactions", "account": everyday,
		"transactions": [visit(9, "cafe-c", None)]}));
	let learned = scratch.join("actual-learned.zip");
	actual_apply(&oracle, &added, Value::Array(ops), &learned, 33);
	let theirs = actual_reads(&oracle, &learned);
	assert_eq!(category_on_day(&theirs, 9), json!(utilities));

	assert_eq!(category_on_day(&ours, 9), category_on_day(&theirs, 9));
	let payees = ["cafe-a", "cafe-b", "cafe-c"];
	assert_eq!(rules_naming(&ours, &payees), rules_naming(&theirs, &payees));
	assert_eq!(rules_naming(&ours, &payees).len(), 1);
}

#[test]
fn a_locked_row_is_unchecked_only_after_it_is_unlocked() {
	// R-ACC-3: a reconciled row keeps counting in the cleared balance until
	// the user unlocks it. A refused uncheck changes nothing and leaves undo
	// pointing at the user's last real step.
	let scratch = Scratch::new("locked-uncheck");
	let session = import(&scratch, &small_zip(), "budget");
	let everyday = new_account(&session, "Joint checking", NewAccountKind::Checking, 40_000);
	let groceries = category(&session, "Groceries");
	let mut shop = entry("shop", &everyday, "2026-11-02", -2_000);
	shop.cleared = true;
	shop.splits = vec![line(-1_500, Some(&groceries)), line(-500, Some(&groceries))];
	add(&session, shop);
	perform(
		&session,
		Command::FinishReconcile {
			account_id: everyday.clone(),
			statement_balance: 38_000,
		},
	);
	let locked = session.register_row("shop".to_owned()).unwrap();
	assert!(locked.reconciled);
	let before = screens(&session);

	let mut uncheck = entry("shop", &everyday, "2026-11-02", -2_000);
	uncheck.notes = Some("returned the eggs".to_owned());
	uncheck.splits = locked
		.lines
		.iter()
		.map(|l| SplitLineDraft {
			id: Some(l.id.clone()),
			..line(l.amount, l.category_id.as_deref())
		})
		.collect();
	assert!(matches!(
		session.perform(Command::EditTransaction {
			transaction_id: "shop".to_owned(),
			transaction: uncheck.clone(),
		}),
		Err(veritas_ffi::FfiError::Invalid { .. })
	));
	assert_eq!(screens(&session), before, "the refusal wrote nothing");
	assert_eq!(account(&session, &everyday).cleared, 38_000);

	let mut kept = uncheck.clone();
	kept.cleared = true;
	edit(&session, "shop", kept);
	let edited = session.register_row("shop".to_owned()).unwrap();
	assert!(edited.reconciled && edited.cleared);
	assert_eq!(edited.notes.as_deref(), Some("returned the eggs"));
	session.undo().unwrap();
	assert_eq!(screens(&session), before, "undo takes back the notes edit");
	session.redo().unwrap();

	perform(
		&session,
		Command::UnlockReconciled {
			transaction_id: "shop".to_owned(),
		},
	);
	edit(&session, "shop", uncheck);
	let open = session.register_row("shop".to_owned()).unwrap();
	assert!(!open.reconciled && !open.cleared);
	assert_eq!(account(&session, &everyday).cleared, 40_000);
}

#[test]
fn a_new_accounts_starting_balance_takes_the_shells_local_date() {
	// In the US evening the UTC date is already tomorrow. The session starts
	// from the UTC date at open, so every call the shell makes with its local
	// `today` pins it: maintain, the bill screens and the loan pre-fill as
	// well as the budget reads. An account created right after only
	// maintain(today:) is dated that day, never the UTC date.
	let scratch = Scratch::new("local-today");
	let session = block_on(Session::import_actual_zip(
		text(&small_zip()),
		text(&scratch.join("budget")),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	let starting_date = |id: &str| {
		session
			.register(
				RegisterScope::Account {
					account_id: id.to_owned(),
				},
				RegisterFilter::default(),
				RegisterSort {
					key: RegisterSortKey::Date,
					ascending: true,
				},
				0,
				10,
			)
			.unwrap()
			.rows
			.into_iter()
			.find(|row| row.starting_balance)
			.unwrap()
			.date
	};
	for (pin, name, local) in [
		("maintain", "Evening checking", "2027-03-04"),
		("bills", "Bills checking", "2027-03-11"),
		("upcoming", "Tray checking", "2027-03-18"),
	] {
		match pin {
			"maintain" => {
				session.maintain(local.to_owned()).unwrap();
			}
			"bills" => {
				session.bills(local.to_owned()).unwrap();
			}
			_ => {
				session.upcoming(7, local.to_owned()).unwrap();
			}
		}
		let id = new_account(&session, name, NewAccountKind::Checking, 12_500);
		assert_eq!(starting_date(&id), local, "{pin} pins the local date");
	}
}

#[test]
fn a_reopened_budget_dates_a_new_account_by_the_local_date_its_first_call_carries() {
	// The evening case through a real reopen: the app closes and opens the
	// budget again (the session restarts from the UTC date), and the first
	// call it makes carries the local date. Each of the other date-carrying
	// calls the contract names pins it too: the bill editor's `bill` and
	// the loan wizard's pre-fill.
	let scratch = Scratch::new("local-today-reopen");
	let session = import(&scratch, &small_zip(), "budget");
	session.maintain("2027-04-01".to_owned()).unwrap();
	let loan = new_account(&session, "Car loan", NewAccountKind::Loan, 900_000);
	perform(
		&session,
		Command::CreateBill {
			bill_id: Some("gym".to_owned()),
			bill: veritas_ffi::BillDraft {
				name: Some("Gym".to_owned()),
				payee_id: None,
				account_id: Some(new_account(
					&session,
					"Everyday",
					NewAccountKind::Checking,
					0,
				)),
				amount: veritas_ffi::BillAmount::Exact { amount: -4_000 },
				date: veritas_ffi::BillDate::Once {
					date: "2027-05-01".to_owned(),
				},
				category_id: None,
				auto_post: false,
				extras: None,
				filed_as: None,
				icon: None,
				lines: None,
				parties: None,
			},
		},
	);
	session.close().unwrap();
	let starting_date = |session: &Session, id: &str| {
		register(session, in_account(id))
			.into_iter()
			.find(|row| row.starting_balance)
			.unwrap()
			.date
	};
	for (pin, local) in [
		("maintain", "2027-04-09"),
		("bill", "2027-04-16"),
		("loanPaymentDefaults", "2027-04-23"),
	] {
		let reopened = reopen(&scratch, "budget");
		match pin {
			"maintain" => {
				reopened.maintain(local.to_owned()).unwrap();
			}
			"bill" => {
				reopened.bill("gym".to_owned(), local.to_owned()).unwrap();
			}
			_ => {
				reopened
					.loan_payment_defaults(loan.clone(), local.to_owned())
					.unwrap();
			}
		}
		let id = new_account(
			&reopened,
			&format!("Opened {pin}"),
			NewAccountKind::Savings,
			7_500,
		);
		assert_eq!(
			starting_date(&reopened, &id),
			local,
			"after a reopen, {pin} alone pins the local date"
		);
		reopened.close().unwrap();
	}
}

#[test]
fn dashboards_and_custom_reports_pin_the_shells_local_date_too() {
	// v16: every call that carries the shell's `today` sets the session's
	// local date, the async report reads included. An account created right
	// after each is dated that day.
	let scratch = Scratch::new("local-today-reports");
	let zip =
		Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/all-features.zip");
	let session = block_on(Session::import_actual_zip(
		text(&zip),
		text(&scratch.join("budget")),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	let starting_date = |id: &str| {
		session
			.register(
				RegisterScope::Account {
					account_id: id.to_owned(),
				},
				RegisterFilter::default(),
				RegisterSort {
					key: RegisterSortKey::Date,
					ascending: true,
				},
				0,
				10,
			)
			.unwrap()
			.rows
			.into_iter()
			.find(|row| row.starting_balance)
			.unwrap()
			.date
	};
	let report = session
		.custom_reports()
		.unwrap()
		.into_iter()
		.next()
		.expect("all-features has a saved custom report");
	let settings = block_on(session.custom_report(
		report.id.clone(),
		"2027-01-01".to_owned(),
		CancelToken::new(),
	))
	.unwrap()
	.settings;
	for (pin, name, local) in [
		("dashboards", "Dashboard checking", "2027-05-04"),
		("customReport", "Report checking", "2027-05-11"),
		("previewCustomReport", "Preview checking", "2027-05-18"),
	] {
		match pin {
			"dashboards" => {
				block_on(session.dashboards(local.to_owned(), 1, CancelToken::new())).unwrap();
			}
			"customReport" => {
				block_on(session.custom_report(
					report.id.clone(),
					local.to_owned(),
					CancelToken::new(),
				))
				.unwrap();
			}
			_ => {
				block_on(session.preview_custom_report(
					settings.clone(),
					local.to_owned(),
					CancelToken::new(),
				))
				.unwrap();
			}
		}
		let id = new_account(&session, name, NewAccountKind::Checking, 12_500);
		assert_eq!(starting_date(&id), local, "{pin} pins the local date");
	}
}

#[test]
fn insights_calls_pin_the_shells_local_date_too() {
	// v16: wrapped, scenarios, forecast and the commands that carry `today`
	// (addScenarioEvent, editScenarioEvent) set the session's local date. An account created
	// right after each is dated that day.
	let scratch = Scratch::new("local-today-insights");
	let zip =
		Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/all-features.zip");
	let session = block_on(Session::import_actual_zip(
		text(&zip),
		text(&scratch.join("budget")),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	let starting_date = |id: &str| {
		session
			.register(
				RegisterScope::Account {
					account_id: id.to_owned(),
				},
				RegisterFilter::default(),
				RegisterSort {
					key: RegisterSortKey::Date,
					ascending: true,
				},
				0,
				10,
			)
			.unwrap()
			.rows
			.into_iter()
			.find(|row| row.starting_balance)
			.unwrap()
			.date
	};
	let scenario = created(
		&perform(
			&session,
			Command::CreateScenario {
				name: "Pinned".to_owned(),
				first_event: None,
				today: None,
			},
		),
		EntityKind::Scenario,
	);
	let mut account = new_account(&session, "First checking", NewAccountKind::Checking, 0);
	for (pin, local) in [
		("wrapped", "2027-06-01"),
		("scenarios", "2027-06-08"),
		("forecast", "2027-06-15"),
		("addScenarioEvent", "2027-07-13"),
	] {
		match pin {
			"wrapped" => {
				block_on(session.wrapped(2026, local.to_owned(), CancelToken::new())).unwrap();
			}
			"scenarios" => {
				session.scenarios(local.to_owned()).unwrap();
			}
			"forecast" => {
				block_on(session.forecast(local.to_owned(), Vec::new(), CancelToken::new()))
					.unwrap();
			}
			_ => {
				perform(
					&session,
					Command::AddScenarioEvent {
						scenario_id: scenario.clone(),
						change: ScenarioChange::OneTime {
							date: local.to_owned(),
							account_id: account.clone(),
							category_id: None,
							amount: -10_000,
						},
						today: local.to_owned(),
					},
				);
			}
		}
		account = new_account(
			&session,
			&format!("{pin} checking"),
			NewAccountKind::Checking,
			12_500,
		);
		assert_eq!(starting_date(&account), local, "{pin} pins the local date");
	}
}

fn totals(
	session: &Session,
	scope: RegisterScope,
	filter: RegisterFilter,
) -> veritas_ffi::RegisterTotals {
	session.register_totals(scope, filter).unwrap()
}

#[test]
fn the_combined_registers_list_and_total_every_matching_account_and_link_a_transfer_across_two() {
	// ST-12 and IMP-12 through the exported API: Swift's All accounts, On
	// budget and Off budget registers read these scopes, the header reads
	// `registerTotals`, and Make Transfer takes two rows from two accounts.
	let scratch = Scratch::new("combined");
	let session = import(&scratch, &small_zip(), "budget");
	let everyday = new_account(&session, "Joint checking", NewAccountKind::Checking, 0);
	let brokerage = new_account(&session, "Brokerage", NewAccountKind::Investment, 0);
	let old = new_account(&session, "Old card", NewAccountKind::Checking, 0);
	add(&session, entry("old-row", &old, "2026-11-02", 1_500));
	perform(
		&session,
		Command::CloseAccount {
			account_id: old.clone(),
			transfer_to_account_id: Some(everyday.clone()),
			category_id: None,
			final_interest: None,
		},
	);

	let mut out = entry("leg-out", &everyday, "2026-11-06", -7_000);
	out.cleared = true;
	add(&session, out);
	add(&session, entry("leg-in", &brokerage, "2026-11-06", 7_000));

	let none = RegisterFilter::default();
	let accounts = session.accounts().unwrap().accounts;
	let sum = |keep: &dyn Fn(&AccountDetail) -> bool| {
		accounts
			.iter()
			.filter(|a| keep(a))
			.map(|a| a.total)
			.sum::<i64>()
	};
	let on = totals(&session, RegisterScope::OnBudget, none.clone());
	let off = totals(&session, RegisterScope::OffBudget, none.clone());
	let all = totals(&session, RegisterScope::All, none.clone());
	assert_eq!(on.balance, sum(&|a| !a.off_budget && !a.closed));
	assert_eq!(off.balance, sum(&|a| a.off_budget && !a.closed));
	assert_eq!(all.balance, sum(&|_| true));
	assert_eq!(on.cleared + on.uncleared, on.balance);
	assert_eq!(all.filtered, None);

	let ids = |scope| {
		register(&session, scope)
			.into_iter()
			.map(|row| row.id)
			.collect::<BTreeSet<_>>()
	};
	assert!(ids(RegisterScope::OnBudget).contains("leg-out"));
	assert!(!ids(RegisterScope::OnBudget).contains("leg-in"));
	assert!(ids(RegisterScope::OffBudget).contains("leg-in"));
	assert!(!ids(RegisterScope::OnBudget).contains("old-row"));
	assert!(ids(RegisterScope::All).is_superset(&BTreeSet::from([
		"leg-out".to_owned(),
		"leg-in".to_owned(),
		"old-row".to_owned()
	])));
	let accounts_listed: BTreeSet<_> = register(&session, RegisterScope::All)
		.into_iter()
		.map(|row| row.account_name)
		.collect();
	assert!(accounts_listed.contains("Joint checking") && accounts_listed.contains("Brokerage"));

	let in_brokerage = RegisterFilter {
		search: Some("Brokerage".to_owned()),
		..RegisterFilter::default()
	};
	let narrowed = totals(&session, RegisterScope::All, in_brokerage);
	assert_eq!(narrowed.balance, all.balance);
	assert_eq!(narrowed.filtered, Some(account(&session, &brokerage).total));

	let pair = vec!["leg-out".to_owned(), "leg-in".to_owned()];
	assert!(session.can_make_transfer(pair.clone()).unwrap());
	perform(
		&session,
		Command::MakeTransfer {
			transaction_ids: pair.clone(),
			envelope: None,
		},
	);
	let linked = register(&session, RegisterScope::All);
	let leg = |id: &str| linked.iter().find(|row| row.id == id).unwrap();
	assert_eq!(leg("leg-out").counterpart_id.as_deref(), Some("leg-in"));
	assert_eq!(leg("leg-in").counterpart_id.as_deref(), Some("leg-out"));
	assert!(!session.can_make_transfer(pair).unwrap());
}

#[test]
fn deleting_a_transfer_s_two_legs_and_another_row_is_one_undo_step() {
	let scratch = Scratch::new("batch-delete");
	let session = import(&scratch, &small_zip(), "budget");
	let everyday = new_account(&session, "Joint checking", NewAccountKind::Checking, 0);
	let brokerage = new_account(&session, "Brokerage", NewAccountKind::Investment, 0);
	add(&session, entry("leg-out", &everyday, "2026-11-06", -7_000));
	add(&session, entry("leg-in", &brokerage, "2026-11-06", 7_000));
	add(&session, entry("bystander", &everyday, "2026-11-07", -300));
	perform(
		&session,
		Command::MakeTransfer {
			transaction_ids: vec!["leg-out".to_owned(), "leg-in".to_owned()],
			envelope: None,
		},
	);
	let ids = |session: &Session| {
		register(session, RegisterScope::All)
			.into_iter()
			.map(|row| row.id)
			.collect::<BTreeSet<_>>()
	};
	let before = ids(&session);
	let three = ["leg-out", "leg-in", "bystander"].map(str::to_owned);
	assert!(three.iter().all(|id| before.contains(id)));

	let missing = session.perform(Command::DeleteTransactions {
		transaction_ids: vec!["bystander".to_owned(), "nope".to_owned()],
	});
	assert!(missing.is_err(), "an id that was never there is NotFound");
	assert_eq!(ids(&session), before, "a refused delete writes nothing");

	perform(
		&session,
		Command::DeleteTransactions {
			transaction_ids: three.to_vec(),
		},
	);
	let after = ids(&session);
	assert!(
		three.iter().all(|id| !after.contains(id)),
		"all three are gone"
	);
	assert_eq!(
		session.state().unwrap().undo_name.as_deref(),
		Some("Delete Transactions")
	);

	session.undo().unwrap();
	assert_eq!(ids(&session), before, "one undo brings back all three");
	let restored = register(&session, RegisterScope::All);
	let leg = |id: &str| restored.iter().find(|row| row.id == id).unwrap();
	assert_eq!(leg("leg-out").counterpart_id.as_deref(), Some("leg-in"));
	assert_eq!(leg("leg-in").counterpart_id.as_deref(), Some("leg-out"));
}

#[test]
fn moving_an_account_off_budget_confirms_first_and_one_undo_takes_it_back() {
	// ST-11.6 (contract v52): the preview is a read, so nothing is written
	// until the move is sent; the move is one undo step; an account with
	// nothing to reclassify needs no confirm.
	use NewAccountKind::{Checking, Investment};
	use veritas_ffi::{FlipOutcome, FlipReport};
	let scratch = Scratch::new("flip");
	let session = import(&scratch, &small_zip(), "budget");
	let groceries = category(&session, "Groceries");
	let checking = new_account(&session, "Flip checking", Checking, 0);
	let brokerage = new_account(&session, "Flip brokerage", Investment, 0);
	let idle = new_account(&session, "Flip idle", Checking, 0);

	let mut bought = entry("flip-bought", &checking, "2026-10-05", -20_000);
	bought.payee_name = Some("Market".to_owned());
	bought.category_id = Some(groceries);
	add(&session, bought);
	let mut moved = entry("flip-moved", &checking, "2026-10-10", -30_000);
	moved.payee_id = Some(transfer_payee(&session, &brokerage));
	add(&session, moved);

	let before = session.state().unwrap();
	let preview = session
		.off_budget_flip_preview(checking.clone(), TODAY.to_owned())
		.unwrap();
	assert!(preview.to_off_budget);
	assert!(preview.needs_confirm);
	assert_eq!(preview.account_name, "Flip checking");
	assert_eq!(
		preview.rows_changed, 3,
		"the entry, and both legs of the move"
	);
	let outcomes: Vec<_> = preview
		.changes
		.iter()
		.map(|c| (c.transfer, c.outcome, c.rows, c.amount))
		.collect();
	assert_eq!(
		outcomes,
		vec![
			(true, FlipOutcome::OffBudgetTransfers, 1, 30_000),
			(false, FlipOutcome::Adjustments, 1, 20_000),
		]
	);
	assert_eq!(
		(preview.envelope_entries, preview.envelope_amount),
		(1, 20_000)
	);
	assert_eq!(
		preview.month,
		Month {
			year: 2026,
			month: 10
		}
	);
	// The fixture has October activity of its own, so the figures are read as
	// how far they move.
	let moves = |report: FlipReport| {
		let found = preview.effects.iter().find(|e| e.report == report).unwrap();
		found.after - found.before
	};
	assert_eq!(moves(FlipReport::Expenses), -20_000);
	assert_eq!(moves(FlipReport::UnreviewedTransfers), -30_000);
	assert_eq!(moves(FlipReport::Savings), 0);
	assert!(
		!account(&session, &checking).off_budget,
		"a preview writes nothing"
	);
	assert_eq!(session.state().unwrap().undo_name, before.undo_name);

	perform(
		&session,
		Command::SetAccountOffBudget {
			account_id: checking.clone(),
			off_budget: true,
			interest_category_id: None,
		},
	);
	assert!(account(&session, &checking).off_budget);
	let back = session
		.off_budget_flip_preview(checking.clone(), TODAY.to_owned())
		.unwrap();
	assert!(!back.to_off_budget);
	assert_eq!(back.rows_changed, 3);

	session.undo().unwrap();
	assert!(!account(&session, &checking).off_budget, "one undo step");
	assert_eq!(session.state().unwrap().undo_name, before.undo_name);

	let none = session
		.off_budget_flip_preview(idle.clone(), TODAY.to_owned())
		.unwrap();
	assert!(!none.needs_confirm);
	assert_eq!((none.rows_changed, none.envelope_entries), (0, 0));
	perform(
		&session,
		Command::SetAccountOffBudget {
			account_id: idle.clone(),
			off_budget: true,
			interest_category_id: None,
		},
	);
	assert!(account(&session, &idle).off_budget);

	assert!(
		session
			.off_budget_flip_preview("no-such-account".to_owned(), TODAY.to_owned())
			.is_err()
	);
}

#[test]
fn a_combined_register_charts_the_summed_balance_its_header_shows() {
	// Fred's ruling (ST-12.8): each combined register sums the signed
	// balances of the rows its totals sum, a transfer between two accounts
	// in scope nets to zero, and there's no percentage change.
	let scratch = Scratch::new("combined-history");
	let session = import(&scratch, &small_zip(), "budget");
	let checking = new_account(&session, "Joint checking", NewAccountKind::Checking, 0);
	let card = new_account(&session, "Visa", NewAccountKind::CreditCard, 0);
	let mortgage = new_account(&session, "Mortgage", NewAccountKind::Mortgage, 0);
	assert!(!account(&session, &card).off_budget);
	assert!(account(&session, &mortgage).off_budget);
	let history = |scope: RegisterScope| {
		session
			.register_balance_history(scope, "2099-01-01".to_owned(), "2099-01-04".to_owned())
			.unwrap()
	};
	let before = [
		RegisterScope::OnBudget,
		RegisterScope::OffBudget,
		RegisterScope::All,
	]
	.map(|scope| history(scope).points[0].balance);

	add(&session, entry("pay", &checking, "2099-01-02", 120_000));
	add(&session, entry("swipe", &card, "2099-01-02", -35_000));
	add(&session, entry("owed", &mortgage, "2099-01-02", -9_000_000));
	let mut payment = entry("payment", &checking, "2099-01-03", -10_000);
	payment.payee_id = Some(transfer_payee(&session, &card));
	add(&session, payment);

	for (n, (scope, moved)) in [
		(RegisterScope::OnBudget, 85_000),
		(RegisterScope::OffBudget, -9_000_000),
		(RegisterScope::All, -8_915_000),
	]
	.into_iter()
	.enumerate()
	{
		let chart = history(scope.clone());
		let points: Vec<(&str, i64)> = chart
			.points
			.iter()
			.map(|p| (p.date.as_str(), p.balance - before[n]))
			.collect();
		let day = |date: &str| points.iter().rev().find(|(d, _)| *d <= date).unwrap().1;
		assert_eq!(day("2099-01-01"), 0, "{scope:?}");
		assert_eq!(day("2099-01-02"), moved, "{scope:?}");
		assert_eq!(
			day("2099-01-03"),
			moved,
			"{scope:?}: paying the card moves cash and the card equally"
		);
		assert_eq!(day("2099-01-04"), moved, "{scope:?}");
		assert_eq!(chart.change, None, "{scope:?}");
		assert_eq!(
			chart.points.last().unwrap().balance,
			session
				.register_totals(scope.clone(), RegisterFilter::default())
				.unwrap()
				.balance,
			"{scope:?}: the last point is the header's balance"
		);
	}
	assert_eq!(
		session
			.register_balance_history(
				in_account(&checking),
				"2099-01-01".to_owned(),
				"2099-01-04".to_owned()
			)
			.unwrap(),
		session
			.balance_history(
				checking.clone(),
				"2099-01-01".to_owned(),
				"2099-01-04".to_owned()
			)
			.unwrap(),
		"one account reads as its own register does"
	);
	assert!(
		session
			.register_balance_history(
				RegisterScope::All,
				"2099-01-04".to_owned(),
				"2099-01-01".to_owned()
			)
			.is_err()
	);
}

#[test]
fn a_closed_account_keeps_every_combined_graph_ending_at_its_header() {
	let scratch = Scratch::new("combined-history-closed");
	let session = import(&scratch, &small_zip(), "budget");
	pin_today(&session);
	let checking = new_account(&session, "Joint checking", NewAccountKind::Checking, 0);
	let old = new_account(&session, "Old savings", NewAccountKind::Savings, 0);
	let card = new_account(&session, "Visa", NewAccountKind::CreditCard, 0);
	let (from, to) = ("2026-11-11", "2099-12-31");
	let history = |scope: RegisterScope| {
		session
			.register_balance_history(scope, from.to_owned(), to.to_owned())
			.unwrap()
	};
	let scopes = [
		RegisterScope::OnBudget,
		RegisterScope::OffBudget,
		RegisterScope::All,
	];
	let before = scopes.clone().map(|scope| history(scope).points[0].balance);

	add(&session, entry("saved", &old, "2026-11-12", 50_000));
	add(&session, entry("swipe", &card, "2026-11-13", -20_000));
	perform(
		&session,
		Command::CloseAccount {
			account_id: old.clone(),
			transfer_to_account_id: Some(checking.clone()),
			category_id: None,
			final_interest: None,
		},
	);
	assert!(account(&session, &old).closed);

	for (n, scope) in scopes.into_iter().enumerate() {
		let chart = history(scope.clone());
		let header = session
			.register_totals(scope.clone(), RegisterFilter::default())
			.unwrap()
			.balance;
		assert_eq!(
			chart.points.last().unwrap().balance,
			header,
			"{scope:?}: the last point is the header's balance after the close"
		);
		let day = |date: &str| {
			chart
				.points
				.iter()
				.rev()
				.find(|p| p.date.as_str() <= date)
				.unwrap()
				.balance - before[n]
		};
		match scope {
			RegisterScope::All => {
				assert_eq!(
					day("2026-11-12"),
					50_000,
					"the closed account's history stays in All"
				);
				assert_eq!(
					day("2026-11-13"),
					30_000,
					"the card nets against the savings"
				);
				assert_eq!(
					day(to),
					30_000,
					"closing moves money between two accounts in All"
				);
			}
			RegisterScope::OnBudget => {
				assert_eq!(
					day("2026-11-13"),
					-20_000,
					"a closed account leaves On budget, history and all"
				);
				assert_eq!(day(to), 30_000);
			}
			_ => assert_eq!(day(to), 0, "{scope:?}"),
		}
	}
}
