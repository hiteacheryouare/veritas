#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! Closing an envelope or a goal and covering one from several places
//! (R-BUD-5, R-GOAL-4, docs/finance/to-budget.md TB-13 and TB-14) through the
//! exported API: the same moves made in Actual give the same file, a write
//! that breaks partway changes nothing, and the money in every month adds up
//! to what it did before.

#[path = "support/children.rs"]
mod children;

use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;

use serde_json::{Value, json};
use veritas_ffi::{
	BudgetMonth, BudgetPlace, CancelToken, Command, EnvelopeRow, FfiError, GoalState, Month,
	Session, SplitDraft, SplitRow, TransactionDraft, split_evenly,
};

const CHECKING: &str = "0a1c000f-c328-42b8-8966-a4be59a2504b";
const GROCERIES: &str = "fc093a41-2d11-4d98-a211-e5db92205f23";
const DINING_OUT: &str = "fffcd498-80e7-4984-b378-87cee6b5625c";
const HOUSEHOLD: &str = "e2dcc389-9fe5-4b1f-93d6-0099cd592c17";
const FUN_MONEY: &str = "b07b454d-836a-4659-877c-e69391584e6b";
const TO_BUDGET: &str = "to-budget";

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
			"ffi-closing-{label}-{}-{}",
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

fn text(path: &Path) -> String {
	path.display().to_string()
}

fn add_months(month: Month, step: i32) -> Month {
	let index = month.year * 12 + i32::try_from(month.month).unwrap() - 1 + step;
	Month {
		year: index.div_euclid(12),
		month: u32::try_from(index.rem_euclid(12)).unwrap() + 1,
	}
}

fn key(month: Month) -> String {
	format!("{:04}-{:02}", month.year, month.month)
}

/// The all-features fixture open today: a command dates itself by the core's
/// own clock, so every month here is counted from this one.
struct Household {
	scratch: Scratch,
	session: Arc<Session>,
	today: String,
}

impl Household {
	fn new(label: &str) -> Self {
		let scratch = Scratch::new(label);
		let fixture =
			Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/all-features.zip");
		let session = import(&fixture, &scratch.join("budget"));
		let household = Household {
			scratch,
			session,
			today: rusqlite::Connection::open_in_memory()
				.unwrap()
				.query_row("SELECT date('now', 'localtime')", [], |row| row.get(0))
				.unwrap(),
		};
		household
			.session
			.refresh_budget_range(household.today())
			.unwrap();
		household
	}

	fn today(&self) -> String {
		self.today.clone()
	}

	fn month(&self, step: i32) -> Month {
		add_months(
			Month {
				year: self.today[..4].parse().unwrap(),
				month: self.today[5..7].parse().unwrap(),
			},
			step,
		)
	}

	fn sheet(&self, step: i32) -> BudgetMonth {
		self.session
			.budget_month(self.month(step), self.today())
			.unwrap()
	}

	/// Last month to three months ahead, which every journey here reaches.
	fn sheets(&self) -> Vec<BudgetMonth> {
		(-2..=3).map(|step| self.sheet(step)).collect()
	}

	fn perform(&self, command: Command) {
		self.session.perform(command).unwrap();
	}

	fn budget(&self, step: i32, id: &str, amount: i64) {
		self.perform(Command::SetBudget {
			month: self.month(step),
			category_id: id.to_owned(),
			amount,
		});
	}

	fn hold(&self, step: i32, id: &str, available: i64) {
		let row = envelope(&self.sheet(step), id);
		self.budget(step, id, row.budgeted - row.available + available);
	}

	fn spend(&self, step: i32, id: &str, amount: i64) {
		self.perform(Command::AddTransaction {
			transaction: TransactionDraft {
				id: None,
				account_id: CHECKING.to_owned(),
				date: format!("{}-01", key(self.month(step))),
				amount: -amount,
				payee_id: None,
				payee_name: Some("Corner Shop".to_owned()),
				category_id: Some(id.to_owned()),
				notes: None,
				cleared: false,
				splits: Vec::new(),
			},
		});
	}

	fn export(&self, name: &str) -> PathBuf {
		let zip = self.scratch.join(name);
		block_on(self.session.export_actual_zip(
			text(&zip),
			veritas_ffi::ActualExportOptions::default(),
			CancelToken::new(),
		))
		.unwrap();
		zip
	}

	fn on_disk(&self, sql: &str) {
		rusqlite::Connection::open(self.scratch.join("budget").join("db.sqlite"))
			.unwrap()
			.execute_batch(sql)
			.unwrap();
	}

	/// The rows a second program reads from the working copy right now.
	fn stored(&self) -> Vec<String> {
		let conn =
			rusqlite::Connection::open(self.scratch.join("budget").join("db.sqlite")).unwrap();
		[
			"SELECT 'cell|' || month || '|' || category_id || '|' || budgeted || '|' || carryover FROM budget_cells ORDER BY 1",
			"SELECT 'note|' || id || '|' || COALESCE(note, '') FROM notes ORDER BY 1",
			"SELECT 'envelope|' || id || '|' || hidden FROM categories ORDER BY 1",
			"SELECT 'archived|' || category_id || '|' || COALESCE(archived_on, '') FROM category_meta ORDER BY 1",
			"SELECT 'goal|' || id || '|' || status || '|' || COALESCE(released, '') FROM goals ORDER BY 1",
		]
		.iter()
		.flat_map(|sql| {
			conn.prepare(sql)
				.unwrap()
				.query_map([], |row| row.get::<_, String>(0))
				.unwrap()
				.map(Result::unwrap)
				.collect::<Vec<_>>()
		})
		.collect()
	}
}

fn import(zip: &Path, folder: &Path) -> Arc<Session> {
	block_on(Session::import_actual_zip(
		text(zip),
		text(folder),
		"2026-11-18".to_owned(),
		CancelToken::new(),
	))
	.unwrap()
}

fn envelope(sheet: &BudgetMonth, id: &str) -> EnvelopeRow {
	sheet
		.groups
		.iter()
		.flat_map(|group| &group.envelopes)
		.find(|envelope| envelope.id == id)
		.unwrap_or_else(|| panic!("no envelope {id} in {}", key(sheet.month)))
		.clone()
}

fn place(id: &str) -> BudgetPlace {
	BudgetPlace {
		category_id: (id != TO_BUDGET).then(|| id.to_owned()),
	}
}

fn rows(split: &[(&str, i64)]) -> Vec<SplitRow> {
	split
		.iter()
		.map(|(id, amount)| SplitRow {
			place: place(id),
			amount: *amount,
		})
		.collect()
}

fn close(id: &str, balance: i64, split: &[(&str, i64)], later: Option<&str>) -> Command {
	Command::CloseEnvelope {
		category_id: id.to_owned(),
		balance,
		rows: rows(split),
		move_later_to: later.map(place),
	}
}

/// Every envelope's available, hidden ones included, with To Budget and what
/// is held for the next month: all the money the budget covers that month.
fn everything(sheet: &BudgetMonth) -> i64 {
	let envelopes: i64 = sheet
		.groups
		.iter()
		.filter(|group| !group.is_income)
		.flat_map(|group| &group.envelopes)
		.map(|envelope| envelope.available)
		.sum();
	envelopes + sheet.to_budget - sheet.for_next_month
}

fn totals(sheets: &[BudgetMonth]) -> Vec<i64> {
	sheets.iter().map(everything).collect()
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

fn node(oracle: &Path, args: &[&str]) -> Vec<u8> {
	let output = children::output(
		std::process::Command::new("node")
			.current_dir(oracle)
			.arg("src/main.ts")
			.args(args),
	)
	.expect("node runs");
	assert!(
		output.status.success(),
		"the oracle failed on {args:?}: {}",
		String::from_utf8_lossy(&output.stderr)
	);
	output.stdout
}

fn actual_reads(oracle: &Path, zip: &Path, today: &str) -> Value {
	serde_json::from_slice(&node(oracle, &["dump", &text(zip), "--today", today])).unwrap()
}

fn actual_apply(oracle: &Path, zip: &Path, ops: Vec<Value>, out: &Path, today: &str) {
	let file = out.with_extension("ops.json");
	std::fs::write(&file, json!({"version": 1, "ops": ops}).to_string()).unwrap();
	node(
		oracle,
		&[
			"apply",
			&text(zip),
			&text(&file),
			"--out",
			&text(out),
			"--today",
			today,
		],
	);
}

fn move_in_actual(month: Month, from: &str, to: &str, amount: i64) -> Value {
	json!({ "op": "moveBudget", "month": key(month), "from": from, "to": to, "amount": amount })
}

/// The tables closing writes and every figure Actual works out from them.
fn budget_in_actual(dump: &Value) -> Vec<(&'static str, Value)> {
	let rows = |table: &str| dump["tables"][table]["rows"].as_array().unwrap().clone();
	let mut cells: Vec<Value> = rows("zero_budgets")
		.into_iter()
		.filter(|row| row["amount"] != 0)
		.map(|row| {
			json!([
				row["month"],
				row["category"],
				row["amount"],
				row["carryover"]
			])
		})
		.collect();
	cells.sort_by_key(Value::to_string);
	let notes = rows("notes")
		.into_iter()
		.filter(|row| row["id"].as_str().unwrap().starts_with("budget-"))
		.collect();
	let hidden = rows("categories")
		.into_iter()
		.map(|row| json!([row["id"], row["hidden"]]))
		.collect();
	vec![
		("figures", dump["computed"]["months"].clone()),
		("budgeted", Value::Array(cells)),
		("notes", Value::Array(notes)),
		("hidden", Value::Array(hidden)),
		("transactions", Value::Array(rows("transactions"))),
	]
}

fn assert_same_in_actual(ours: &Value, theirs: &Value) {
	for ((what, ours), (_, theirs)) in budget_in_actual(ours)
		.into_iter()
		.zip(budget_in_actual(theirs))
	{
		assert_eq!(ours, theirs, "{what}");
	}
}

#[test]
fn closing_writes_what_the_same_moves_write_in_actual_and_the_file_goes_there_and_back() {
	let home = Household::new("actual");
	home.hold(0, FUN_MONEY, 10_001);
	home.budget(1, FUN_MONEY, 5_000);
	home.budget(2, FUN_MONEY, -1_500);
	let before = home.sheets();
	let before_zip = home.export("before.zip");

	let shares = split_evenly(10_001, 3);
	assert_eq!(shares, [3_334, 3_334, 3_333]);
	let split = [
		(GROCERIES, shares[0]),
		(TO_BUDGET, shares[1]),
		(DINING_OUT, shares[2]),
	];
	home.perform(close(FUN_MONEY, 10_001, &split, Some(HOUSEHOLD)));
	let closed = home.sheets();
	assert_eq!(envelope(&closed[2], FUN_MONEY).available, 0);
	assert_eq!(totals(&closed), totals(&before));
	let zip = home.export("after.zip");

	let there = home.scratch.join("there");
	let back = import(&zip, &there);
	back.refresh_budget_range(home.today()).unwrap();
	for sheet in &closed {
		let mut again = back.budget_month(sheet.month, home.today()).unwrap();
		again.old_scale_notice.clone_from(&sheet.old_scale_notice);
		assert_eq!(again, *sheet, "{} after the round trip", key(sheet.month));
	}
	assert_eq!(back.archived_balances(home.today()).unwrap(), []);

	let Some(oracle) = oracle() else { return };
	let by_hand = home.scratch.join("by-hand.zip");
	let mut ops: Vec<Value> = split
		.iter()
		.map(|(to, amount)| move_in_actual(home.month(0), FUN_MONEY, to, *amount))
		.collect();
	ops.push(move_in_actual(home.month(1), FUN_MONEY, HOUSEHOLD, 5_000));
	ops.push(move_in_actual(home.month(2), FUN_MONEY, HOUSEHOLD, -1_500));
	ops.push(json!({ "op": "updateCategory", "id": FUN_MONEY, "fields": { "hidden": true } }));
	actual_apply(&oracle, &before_zip, ops, &by_hand, &home.today());
	assert_same_in_actual(
		&actual_reads(&oracle, &zip, &home.today()),
		&actual_reads(&oracle, &by_hand, &home.today()),
	);
}

#[test]
fn covering_a_past_month_writes_what_the_same_moves_write_in_actual() {
	let home = Household::new("cover");
	home.spend(-1, DINING_OUT, 40_000);
	home.hold(-1, DINING_OUT, -6_500);
	home.hold(-1, GROCERIES, 4_000);
	home.hold(-1, HOUSEHOLD, 0);
	let before = home.sheets();
	let before_zip = home.export("before.zip");

	let past = home.month(-1);
	let split = [(GROCERIES, 2_167), (HOUSEHOLD, 2_167), (TO_BUDGET, 2_166)];
	assert!(
		before[1].to_budget >= 2_166,
		"Actual clamps To Budget's row"
	);
	home.perform(Command::CoverFromSeveral {
		month: past,
		category_id: DINING_OUT.to_owned(),
		rows: rows(&split),
	});
	let covered = home.sheets();
	assert_eq!(envelope(&covered[1], DINING_OUT).available, 0);
	assert_eq!(envelope(&covered[1], HOUSEHOLD).available, -2_167);
	assert_eq!(covered[0], before[0], "the month before is untouched");
	assert_eq!(totals(&covered), totals(&before));

	let Some(oracle) = oracle() else { return };
	let zip = home.export("after.zip");
	let by_hand = home.scratch.join("by-hand.zip");
	let ops = split
		.iter()
		.map(|(from, amount)| match *from {
			TO_BUDGET => json!({
				"op": "coverOverspending", "month": key(past), "from": from, "to": DINING_OUT, "amount": amount
			}),
			_ => move_in_actual(past, from, DINING_OUT, *amount),
		})
		.collect();
	actual_apply(&oracle, &before_zip, ops, &by_hand, &home.today());
	assert_same_in_actual(
		&actual_reads(&oracle, &zip, &home.today()),
		&actual_reads(&oracle, &by_hand, &home.today()),
	);
}

/// Breaks the write that `table` takes, but only once the money has moved, so
/// the failure is never before the first change.
fn break_after_the_money_moved(home: &Household, table: &str, moved: &str, step: i32, now: i64) {
	let month = home.month(step);
	let number = month.year * 100 + i32::try_from(month.month).unwrap();
	home.on_disk(&format!(
		"CREATE TRIGGER full_disk BEFORE INSERT ON {table}
		 WHEN EXISTS (SELECT 1 FROM budget_cells WHERE month = {number} AND category_id = '{moved}' AND budgeted = {now})
		 BEGIN SELECT RAISE(ABORT, 'disk I/O error'); END;"
	));
}

/// `command` fails twice with nothing changed, works once the disk does,
/// can't be made again, and is one step to undo and redo.
fn fails_whole_then_lands_once(home: &Household, command: &Command) {
	let (before, stored) = (home.sheets(), home.stored());
	let undo = home.session.state().unwrap().undo_name;
	for attempt in 1..=2 {
		let failed = home.session.perform(command.clone());
		assert!(
			matches!(failed, Err(FfiError::Storage { .. })),
			"attempt {attempt}: {failed:?}"
		);
		assert_eq!(home.sheets(), before, "attempt {attempt}");
		assert_eq!(home.stored(), stored, "attempt {attempt}, on disk");
		assert_eq!(home.session.state().unwrap().undo_name, undo);
	}

	home.on_disk("DROP TRIGGER full_disk");
	home.perform(command.clone());
	let after = home.sheets();
	assert_ne!(after, before);
	assert_eq!(totals(&after), totals(&before));
	let landed = home.stored();

	let again = home.session.perform(command.clone());
	assert!(matches!(again, Err(FfiError::Invalid { .. })), "{again:?}");
	assert_eq!(home.sheets(), after, "made exactly once");

	home.session.undo().unwrap();
	assert_eq!(home.sheets(), before, "one step puts everything back");
	assert_eq!(home.session.state().unwrap().undo_name, undo);
	home.session.redo().unwrap();
	assert_eq!(home.sheets(), after);
	assert_eq!(home.stored(), landed);
}

#[test]
fn a_close_that_breaks_partway_changes_nothing_and_the_retry_lands_once() {
	let home = Household::new("broken-close");
	home.hold(0, FUN_MONEY, 10_001);
	home.budget(1, FUN_MONEY, 5_000);
	let now = envelope(&home.sheet(0), FUN_MONEY).budgeted - 10_001;
	break_after_the_money_moved(&home, "category_meta", FUN_MONEY, 0, now);
	let split = [(GROCERIES, 5_001), (TO_BUDGET, 5_000)];
	fails_whole_then_lands_once(&home, &close(FUN_MONEY, 10_001, &split, Some(TO_BUDGET)));
}

#[test]
fn closing_a_shortfall_that_breaks_partway_changes_nothing_and_the_retry_lands_once() {
	let home = Household::new("broken-shortfall");
	home.hold(0, FUN_MONEY, -7_001);
	let now = envelope(&home.sheet(0), FUN_MONEY).budgeted + 7_001;
	break_after_the_money_moved(&home, "category_meta", FUN_MONEY, 0, now);
	let split = [(DINING_OUT, 3_501), (TO_BUDGET, 3_500)];
	fails_whole_then_lands_once(&home, &close(FUN_MONEY, -7_001, &split, None));
}

#[test]
fn a_cover_that_breaks_partway_changes_nothing_and_the_retry_lands_once() {
	let home = Household::new("broken-cover");
	home.hold(-1, DINING_OUT, -6_500);
	let now = envelope(&home.sheet(-1), DINING_OUT).budgeted + 6_500;
	break_after_the_money_moved(&home, "notes", DINING_OUT, -1, now);
	fails_whole_then_lands_once(
		&home,
		&Command::CoverFromSeveral {
			month: home.month(-1),
			category_id: DINING_OUT.to_owned(),
			rows: rows(&[(GROCERIES, 2_500), (TO_BUDGET, 4_000)]),
		},
	);
}

#[test]
fn a_goal_whose_close_breaks_partway_stays_open_and_the_retry_closes_it_once() {
	let home = Household::new("broken-goal");
	home.perform(Command::CreateGoal {
		name: "New bike".to_owned(),
		target: 60_000,
		target_date: None,
		icon: None,
		color: None,
	});
	let goal = || {
		let goals = home.session.goals(home.today()).unwrap().goals;
		goals
			.into_iter()
			.find(|goal| goal.name == "New bike")
			.unwrap()
	};
	let envelope_id = goal().category_id;
	home.budget(0, &envelope_id, 20_001);
	home.budget(1, &envelope_id, 2_000);
	break_after_the_money_moved(&home, "goals", &envelope_id, 0, 0);
	let command = Command::CloseGoal {
		goal_id: goal().id,
		balance: 20_001,
		rows: rows(&[(GROCERIES, 10_001), (TO_BUDGET, 10_000)]),
		move_later_to: Some(place(HOUSEHOLD)),
	};
	fails_whole_then_lands_once(&home, &command);
	assert_eq!(goal().state, GoalState::Closed);
	home.session.undo().unwrap();
	assert_eq!(
		(goal().state, goal().available),
		(GoalState::Active, 20_001)
	);
}

/// Spending already dated next month was counting on what this month carried.
#[test]
fn the_preview_and_the_close_agree_on_next_month_when_it_already_has_spending() {
	let home = Household::new("next-month");
	home.hold(0, FUN_MONEY, 8_000);
	home.spend(1, FUN_MONEY, 6_000);
	let before = home.sheets();
	let draft = SplitDraft {
		place: Some(place(GROCERIES)),
		amount: None,
	};
	let preview = home
		.session
		.close_preview(FUN_MONEY.to_owned(), vec![draft], None, home.today())
		.unwrap();
	assert_eq!(home.sheets(), before, "a preview writes nothing");
	let below = preview.below_zero.unwrap();
	assert_eq!((below.month, below.amount), (home.month(1), -6_000));

	home.perform(close(FUN_MONEY, 8_000, &[(GROCERIES, 8_000)], None));
	let after = home.sheets();
	assert_eq!(envelope(&after[3], FUN_MONEY).available, -6_000);
	assert_eq!(
		Some(envelope(&after[2], GROCERIES).available),
		preview.split.rows[0].change.as_ref().map(|c| c.after)
	);
	assert_eq!(totals(&after), totals(&before));
}
