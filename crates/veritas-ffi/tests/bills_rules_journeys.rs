#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! Bills and the daily schedule service (R-BILL-1 to R-BILL-5), and a rules
//! session in the sentence editor (R-RULE-2, R-RULE-3), driven through the
//! exported API over several days, with Actual's own service, rule search and
//! reading of the same file as the verdict wherever the oracle is installed.

#[path = "support/children.rs"]
mod children;
#[path = "support/closing.rs"]
mod closing;

use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;

use serde_json::{Value, json};
use veritas_ffi::{
	BillAccountProblem, BillAmount, BillDate, BillDraft, BillFiling, BillFrequency, BillIconPick,
	BillRepeat, BillRepeatEnd, BillState, BillStatus, BillWeekend, CancelToken, Change, Command,
	EntityKind, FfiError, InterestArrives, InterestBasis, InterestCommand, InterestCompounds,
	InterestPosting, InterestProblem, InterestRateDraft, RuleAccess, RuleAction, RuleActionOp,
	RuleCondition, RuleConditionOp, RuleConditionsOp, RuleDraft, RuleField, RuleSource, RuleStage,
	RuleValue, SavingsInterest, Session, TransactionDraft,
};

const CHECKING: &str = "79664b3b-072e-442d-9082-0c1e02c242c0";
const SAVINGS: &str = "91c4a470-079c-4d7c-ab80-575788e5dc9d";
const SAVINGS_TRANSFER: &str = "6f3425f0-a50b-4997-a827-f445037e53f9";
const LANDLORD: &str = "8adebb90-d2c2-481b-8403-3d35ae4fa1b9";
const CITY_POWER: &str = "91c8df64-c2b7-4d28-a462-f481a46e1cc2";
const ACME: &str = "9d6b94a1-40db-4e98-adef-909218936e39";
const RENT: &str = "6a2a7900-aeac-482b-a592-ce709c1f4b4b";
const UTILITIES: &str = "e4b52b78-abc8-4d7d-9d50-a6ed7900e41c";
const INCOME: &str = "3c1699a5-522a-435e-86dc-93d900a14f0e";
const CORNER_GROCER: &str = "836cf416-110a-4fdd-8190-abff53421c2c";
const GROCERIES: &str = "3eb3739d-9384-490c-8e5f-73a396bf02e4";
const DINING_OUT: &str = "4668e3ba-d3bd-4b9d-9e21-1e232be57c69";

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
			"ffi-bills-{label}-{}-{}",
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

fn import(scratch: &Scratch, zip: &Path, name: &str) -> Arc<Session> {
	block_on(Session::import_actual_zip(
		text(zip),
		text(&scratch.join(name)),
		"2026-11-18".to_owned(),
		CancelToken::new(),
	))
	.unwrap()
}

fn reopen(scratch: &Scratch, name: &str) -> Arc<Session> {
	children::while_no_child_starts(|| {
		block_on(Session::open(
			text(&scratch.join(name)),
			"2026-11-18".to_owned(),
			CancelToken::new(),
		))
		.unwrap()
	})
}

fn export(session: &Session, zip: &Path) {
	block_on(session.export_actual_zip(
		text(zip),
		veritas_ffi::ActualExportOptions::default(),
		CancelToken::new(),
	))
	.unwrap();
}

/// The day the shell last read the budget as of, which commands plan against.
fn see(session: &Session, day: &str) {
	let month = veritas_ffi::parse_month(day[..7].to_owned()).unwrap();
	session.budget_month(month, day.to_owned()).unwrap();
}

fn perform(session: &Session, command: Command) -> Change {
	session.perform(command).unwrap()
}

/// The date the bill's card shows, which a post has to name (BL-6 rule 10).
fn waiting(session: &Session, id: &str, today: &str) -> String {
	session
		.upcoming(400, today.to_owned())
		.unwrap()
		.into_iter()
		.find(|row| row.bill_id == id)
		.unwrap()
		.date
}

fn created(change: &Change, kind: EntityKind) -> String {
	change
		.entities
		.iter()
		.find(|e| e.kind == kind && e.id.is_some())
		.and_then(|e| e.id.clone())
		.unwrap()
}

fn last_run(scratch: &Scratch, name: &str) -> Option<String> {
	let text = std::fs::read_to_string(scratch.join(name).join("metadata.json")).unwrap();
	let value: Value = serde_json::from_str(&text).unwrap();
	value["lastScheduleRun"].as_str().map(str::to_owned)
}

fn sqlite(scratch: &Scratch, name: &str) -> rusqlite::Connection {
	rusqlite::Connection::open(scratch.join(name).join("db.sqlite")).unwrap()
}

/// Refuses every value of `column` that isn't in the table yet, until
/// [`disk_says_yes`].
fn disk_says_no(scratch: &Scratch, name: &str, table: &str, column: &str) {
	let conn = sqlite(scratch, name);
	let stored: String = conn
		.query_row(
			&format!("SELECT group_concat(quote({column})) FROM {table}"),
			[],
			|row| row.get(0),
		)
		.unwrap();
	conn.execute_batch(&format!(
		"ALTER TABLE {table} ADD COLUMN cowboy_veto INTEGER CONSTRAINT \"the disk said no\" CHECK ({column} IN ({stored}))"
	))
	.unwrap();
}

fn disk_says_yes(scratch: &Scratch, name: &str, table: &str) {
	sqlite(scratch, name)
		.execute_batch(&format!("ALTER TABLE {table} DROP COLUMN cowboy_veto"))
		.unwrap();
}

fn monthly(start: &str, weekend: Option<BillWeekend>) -> BillDate {
	repeat(
		start,
		1,
		BillFrequency::Monthly,
		weekend,
		BillRepeatEnd::Never,
	)
}

fn repeat(
	start: &str,
	interval: u32,
	frequency: BillFrequency,
	weekend: Option<BillWeekend>,
	end: BillRepeatEnd,
) -> BillDate {
	BillDate::Repeat {
		repeat: BillRepeat {
			start: start.to_owned(),
			interval,
			frequency,
			patterns: Vec::new(),
			weekend,
			end,
		},
	}
}

fn bill(
	name: &str,
	payee: &str,
	amount: BillAmount,
	date: BillDate,
	category: Option<&str>,
	auto_post: bool,
) -> BillDraft {
	BillDraft {
		name: Some(name.to_owned()),
		payee_id: Some(payee.to_owned()),
		account_id: Some(CHECKING.to_owned()),
		amount,
		date,
		category_id: category.map(str::to_owned),
		auto_post,
		extras: None,
		filed_as: None,
		icon: None,
		lines: None,
		parties: None,
	}
}

fn create(session: &Session, id: &str, draft: BillDraft) {
	perform(
		session,
		Command::CreateBill {
			bill_id: Some(id.to_owned()),
			bill: draft,
		},
	);
}

/// A household's recurring money, set up on 31 October.
fn household_bills(session: &Session) {
	// 1 November is a Sunday, so rent posts on Monday the 2nd.
	create(
		session,
		"rent",
		bill(
			"Rent",
			LANDLORD,
			BillAmount::Exact { amount: -150_000 },
			monthly("2026-11-01", Some(BillWeekend::MondayAfter)),
			Some(RENT),
			true,
		),
	);
	// Confirm-first: the service never posts it.
	create(
		session,
		"power",
		bill(
			"Power",
			CITY_POWER,
			BillAmount::About { amount: -8_000 },
			monthly("2026-11-15", Some(BillWeekend::FridayBefore)),
			Some(UTILITIES),
			false,
		),
	);
	// Income every other Friday (R-BILL-5).
	create(
		session,
		"paycheck",
		bill(
			"Paycheck",
			ACME,
			BillAmount::Exact { amount: 250_000 },
			repeat(
				"2026-11-06",
				2,
				BillFrequency::Weekly,
				None,
				BillRepeatEnd::Never,
			),
			Some(INCOME),
			true,
		),
	);
	// A transfer to savings, which posts its other leg too.
	create(
		session,
		"savings",
		bill(
			"Savings",
			SAVINGS_TRANSFER,
			BillAmount::Exact { amount: -20_000 },
			monthly("2026-11-20", None),
			None,
			true,
		),
	);
	// A one-off membership fee that ends after its first charge.
	create(
		session,
		"gym",
		bill(
			"Gym joining fee",
			ACME,
			BillAmount::Exact { amount: -4_000 },
			repeat(
				"2026-11-10",
				1,
				BillFrequency::Monthly,
				None,
				BillRepeatEnd::AfterOccurrences { count: 1 },
			),
			None,
			true,
		),
	);
}

/// small.zip with the household's bills, exported as the base every
/// timeline starts from.
fn household_base(scratch: &Scratch) -> PathBuf {
	let session = import(scratch, &small_zip(), "setup");
	see(&session, "2026-10-31");
	household_bills(&session);
	let base = scratch.join("base.zip");
	export(&session, &base);
	session.close().unwrap();
	base
}

const DAYS: [&str; 9] = [
	"2026-11-01",
	"2026-11-02",
	"2026-11-06",
	"2026-11-10",
	"2026-11-13",
	"2026-11-20",
	"2026-11-21",
	"2026-12-01",
	"2026-12-02",
];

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

/// Actual imports and loads `zip` as of `today` and dumps its tables and its
/// own computed schedules.
fn actual_reads(oracle: &Path, zip: &Path, today: &str) -> Value {
	serde_json::from_slice(&node(oracle, &["dump", &text(zip), "--today", today])).unwrap()
}

/// Runs Actual's own handlers for `ops` on `zip` as of `today`. Chained runs
/// need distinct seeds, or Actual hands out the same ids again.
fn actual_apply(oracle: &Path, zip: &Path, ops: Value, out: &Path, today: &str, seed: u32) {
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
			"--seed",
			&seed.to_string(),
		],
	);
}

fn rows<'a>(dump: &'a Value, table: &str) -> &'a Vec<Value> {
	dump["tables"][table]["rows"].as_array().unwrap()
}

/// Every live transaction a bill made, as Actual stores it, without ids and
/// sort orders. A transfer's other leg is paired by its schedule's leg.
fn posted(dump: &Value) -> Vec<Value> {
	let transactions = rows(dump, "transactions");
	let mut posted: Vec<Value> = transactions
		.iter()
		.filter(|row| row["tombstone"] != 1)
		.filter_map(|row| {
			let schedule = row["schedule"].as_str().map(str::to_owned).or_else(|| {
				transactions
					.iter()
					.find(|other| other["id"] == row["transferred_id"])
					.and_then(|other| other["schedule"].as_str())
					.map(|s| format!("{s} (other leg)"))
			})?;
			Some(json!({
				"schedule": schedule,
				"acct": row["acct"],
				"date": row["date"],
				"amount": row["amount"],
				"payee": row["description"],
				"category": row["category"],
				"notes": row["notes"],
				"cleared": row["cleared"],
				"isParent": row["isParent"],
				"isChild": row["isChild"],
				"transfer": row["transferred_id"].is_string(),
			}))
		})
		.collect();
	posted.sort_by_key(|row| row.to_string());
	posted
}

fn count(dump: &Value, schedule: &str) -> usize {
	posted(dump)
		.iter()
		.filter(|row| row["schedule"] == schedule)
		.count()
}

fn schedules(dump: &Value) -> Value {
	dump["computed"]["schedules"].clone()
}

#[test]
fn a_month_of_bills_posts_the_same_rows_whether_veritas_actual_or_both_open_the_budget() {
	// R-BILL-1, R-BILL-2, R-BILL-5, §10: a month of auto-post bills, with the
	// service run on the days the budget is opened. Veritas alone (with an
	// undo and a reopen along the way), Actual alone, and the two taking
	// turns all end with each occurrence posted exactly once.
	let scratch = Scratch::new("month");
	let base = household_base(&scratch);
	let Some(oracle) = oracle() else { return };

	// Veritas alone, left open across the days, as the app's timer does.
	let veritas = import(&scratch, &base, "veritas");
	let mut veritas = veritas;
	for day in DAYS {
		see(&veritas, day);
		veritas.maintain(day.to_owned()).unwrap();
		match day {
			"2026-11-02" => {
				assert!(
					!veritas.state().unwrap().can_undo,
					"the run is not an undo step, as in Actual"
				);
				veritas.undo().unwrap();
				assert!(
					veritas
						.maintain(day.to_owned())
						.unwrap()
						.change
						.entities
						.is_empty(),
					"once a day"
				);
				let rent = veritas
					.bills(day.to_owned())
					.unwrap()
					.into_iter()
					.find(|b| b.id == "rent")
					.unwrap();
				assert_eq!(
					rent.status,
					BillStatus::Paid,
					"undo never takes back what the service posted"
				);
			}
			"2026-11-13" => {
				veritas.close().unwrap();
				veritas = reopen(&scratch, "veritas");
				see(&veritas, day);
				veritas.maintain(day.to_owned()).unwrap();
			}
			"2026-11-20" => {
				assert!(
					veritas
						.maintain(day.to_owned())
						.unwrap()
						.change
						.entities
						.is_empty(),
					"once a day"
				);
			}
			_ => {}
		}
		assert_eq!(last_run(&scratch, "veritas").as_deref(), Some(day));
	}
	let ours = scratch.join("veritas-alone.zip");
	export(&veritas, &ours);
	veritas.close().unwrap();

	// Actual alone, opening the same base on the same days.
	let mut zip = base.clone();
	for (seed, day) in DAYS.iter().enumerate() {
		let out = scratch.join(&format!("actual-{day}.zip"));
		actual_apply(
			&oracle,
			&zip,
			json!([{"op": "openBudgetSchedules"}]),
			&out,
			day,
			seed as u32 + 10,
		);
		zip = out;
	}
	let theirs = zip;

	// Taking turns: Veritas on odd days, Actual on even ones, each opening
	// the file the other left.
	let mut zip = base.clone();
	for (step, day) in DAYS.iter().enumerate() {
		let out = scratch.join(&format!("turns-{day}.zip"));
		if step % 2 == 0 {
			let session = import(&scratch, &zip, &format!("turns-{day}"));
			see(&session, day);
			session.maintain((*day).to_owned()).unwrap();
			export(&session, &out);
			session.close().unwrap();
		} else {
			actual_apply(
				&oracle,
				&zip,
				json!([{"op": "openBudgetSchedules"}]),
				&out,
				day,
				step as u32 + 100,
			);
		}
		zip = out;
	}
	let turns = zip;

	let last = DAYS[DAYS.len() - 1];
	let (ours, theirs, turns) = (
		actual_reads(&oracle, &ours, last),
		actual_reads(&oracle, &theirs, last),
		actual_reads(&oracle, &turns, last),
	);
	assert_eq!(
		posted(&ours),
		posted(&theirs),
		"Veritas alone matches Actual alone"
	);
	assert_eq!(
		posted(&turns),
		posted(&theirs),
		"taking turns matches Actual alone"
	);
	assert_eq!(
		count(&ours, "rent"),
		2,
		"2 Nov (Monday after the 1st) and 1 Dec"
	);
	assert_eq!(count(&ours, "paycheck"), 2, "6 and 20 Nov");
	assert_eq!(
		count(&ours, "savings"),
		2,
		"the transfer and its other leg, both linked to the bill"
	);
	assert_eq!(count(&ours, "gym"), 1, "it ends after one charge");
	assert_eq!(
		count(&ours, "power"),
		0,
		"confirm-first bills wait for Paid"
	);
	assert_eq!(schedules(&ours), schedules(&theirs));
	assert_eq!(schedules(&turns), schedules(&theirs));
}

#[test]
fn opening_a_budget_on_a_bills_due_day_posts_it_and_leaves_nothing_to_undo() {
	// R-BILL-2, R-REL-5: the app opens a budget and runs `maintain` at once.
	// On all-features, Rent auto-posts on 3 Dec 2026, so the open posts it,
	// and there's still nothing to undo or redo, as when Actual opens it.
	const RENT_BILL: &str = "a03f874c-fde2-4296-b515-fa2f0fb33c4b";
	let day = "2026-12-03";
	let scratch = Scratch::new("open-undo");
	let zip =
		Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/all-features.zip");
	let session = import(&scratch, &zip, "budget");
	see(&session, day);
	assert_eq!(bill_on(&session, RENT_BILL, day).status, BillStatus::Due);

	let posted = session.maintain(day.to_owned()).unwrap();
	assert!(
		posted
			.change
			.entities
			.iter()
			.any(|e| e.kind == EntityKind::Transaction),
		"the open posted Rent"
	);
	assert_eq!(bill_on(&session, RENT_BILL, day).status, BillStatus::Paid);
	let state = session.state().unwrap();
	assert!(!state.can_undo, "opening a budget leaves nothing to undo");
	assert!(!state.can_redo);
	session.close().unwrap();

	let session = reopen(&scratch, "budget");
	see(&session, day);
	session.maintain(day.to_owned()).unwrap();
	assert!(!session.state().unwrap().can_undo, "nor does reopening it");
	session.close().unwrap();
}

fn bill_on(session: &Session, id: &str, day: &str) -> veritas_ffi::BillSummary {
	session
		.bills(day.to_owned())
		.unwrap()
		.into_iter()
		.find(|b| b.id == id)
		.unwrap()
}

/// The live transaction Actual posted for `schedule` on `date`.
fn posted_id(dump: &Value, schedule: &str, date: i64) -> String {
	rows(dump, "transactions")
		.iter()
		.find(|row| row["schedule"] == schedule && row["date"] == date && row["tombstone"] != 1)
		.unwrap()["id"]
		.as_str()
		.unwrap()
		.to_owned()
}

#[test]
fn paid_with_an_edited_amount_and_date_writes_what_actual_writes_when_you_post_and_edit() {
	// R-BILL-3: Paid on the confirm-first power bill, due Friday 13 Nov,
	// paid on the 12th for 83.42. In Actual that's "Post transaction", which
	// since 26.12 moves the bill on, then editing the row's amount and date.
	let scratch = Scratch::new("paid");
	let base = household_base(&scratch);
	let Some(oracle) = oracle() else { return };
	let day = "2026-11-12";

	let session = import(&scratch, &base, "veritas");
	see(&session, day);
	let before = bill_on(&session, "power", day);
	assert_eq!(before.next_date.as_deref(), Some("2026-11-13"));
	assert_eq!(before.scheduled_amount, Some(-8_000));
	perform(
		&session,
		Command::PayBill {
			payment: veritas_ffi::BillPayment {
				bill_id: "power".to_owned(),
				occurrence: waiting(&session, "power", day),
				amount: -8_342,
				date: day.to_owned(),
				showed: None,
				rest: veritas_ffi::BillRest::ThatsAll,
				lines: None,
				sides: Vec::new(),
				budget_principal: false,
			},
		},
	);
	// Paid the day before the next date moves the bill on at once, as Actual
	// 26.12's Post transaction does (Ryan's ruling for #160).
	let paid = bill_on(&session, "power", day);
	assert_eq!(
		paid.next_date.as_deref(),
		Some("2026-12-15"),
		"the 12th pays the 13th, so the bill moves on (Sunday 13 Dec moves to Monday)"
	);
	let ours = scratch.join("ours.zip");
	export(&session, &ours);
	session.close().unwrap();

	let posted_zip = scratch.join("posted.zip");
	actual_apply(
		&oracle,
		&base,
		json!([{"op": "postSchedule", "id": "power", "today": false}]),
		&posted_zip,
		day,
		1,
	);
	let row = posted_id(
		&actual_reads(&oracle, &posted_zip, day),
		"power",
		20_261_113,
	);
	let theirs = scratch.join("theirs.zip");
	actual_apply(
		&oracle,
		&posted_zip,
		json!([{"op": "updateTransaction", "id": row, "fields": {"amount": -8_342, "date": day}}]),
		&theirs,
		day,
		2,
	);

	let (ours_dump, theirs_dump) = (
		actual_reads(&oracle, &ours, day),
		actual_reads(&oracle, &theirs, day),
	);
	assert_eq!(posted(&ours_dump), posted(&theirs_dump));
	assert_eq!(count(&ours_dump, "power"), 1);
	assert_eq!(
		schedules(&ours_dump)["power"],
		schedules(&theirs_dump)["power"],
		"Actual reads the same next date and upcoming dates"
	);

	// A few days on, both sides move the bill on the same way.
	let (ours_later, theirs_later) = (
		scratch.join("ours-later.zip"),
		scratch.join("theirs-later.zip"),
	);
	let open = json!([{"op": "openBudgetSchedules"}]);
	actual_apply(&oracle, &ours, open.clone(), &ours_later, "2026-11-16", 3);
	actual_apply(&oracle, &theirs, open, &theirs_later, "2026-11-16", 4);
	let (ours_later, theirs_later) = (
		actual_reads(&oracle, &ours_later, "2026-11-16"),
		actual_reads(&oracle, &theirs_later, "2026-11-16"),
	);
	assert_eq!(
		schedules(&ours_later)["power"],
		schedules(&theirs_later)["power"]
	);
	assert_eq!(posted(&ours_later), posted(&theirs_later));
}

#[test]
fn the_daily_run_leaves_both_undo_names_as_they_were() {
	let scratch = Scratch::new("run-names");
	let base = household_base(&scratch);
	let session = import(&scratch, &base, "veritas");
	see(&session, "2026-11-05");
	perform(
		&session,
		Command::PayBill {
			payment: veritas_ffi::BillPayment {
				bill_id: "paycheck".to_owned(),
				occurrence: waiting(&session, "paycheck", "2026-11-05"),
				amount: 251_250,
				date: "2026-11-05".to_owned(),
				showed: None,
				rest: veritas_ffi::BillRest::ThatsAll,
				lines: None,
				sides: Vec::new(),
				budget_principal: false,
			},
		},
	);
	perform(
		&session,
		Command::PauseBill {
			bill_id: "paycheck".to_owned(),
		},
	);
	session.undo().unwrap();
	let before = session.state().unwrap();
	assert_eq!(before.undo_name.as_deref(), Some("Mark Received"));
	assert_eq!(before.redo_name.as_deref(), Some("Pause"));
	assert!(before.can_redo);

	let posted = session.maintain("2026-11-05".to_owned()).unwrap();
	assert!(
		!posted.change.entities.is_empty(),
		"rent is overdue and auto-posts"
	);
	let after = session.state().unwrap();
	assert_eq!(after.undo_name, before.undo_name);
	assert_eq!(after.redo_name, before.redo_name);
	assert!(after.can_redo);

	session.redo().unwrap();
	let redone = session.state().unwrap();
	assert_eq!(redone.undo_name.as_deref(), Some("Pause"));
	assert_eq!(redone.redo_name, None);
}

#[test]
fn paying_an_auto_post_bill_by_hand_never_lets_either_app_post_it_again() {
	// R-BILL-2, R-BILL-3, R-BILL-5: Paid on a due auto-post bill before the
	// day's run, Paid early on next month's rent, and an income bill paid a
	// day early. Neither Veritas's service nor Actual's posts any of them again.
	let scratch = Scratch::new("paid-auto");
	let base = household_base(&scratch);
	let session = import(&scratch, &base, "veritas");

	see(&session, "2026-11-02");
	assert_eq!(
		bill_on(&session, "rent", "2026-11-02").status,
		BillStatus::Due
	);
	perform(
		&session,
		Command::PayBill {
			payment: veritas_ffi::BillPayment {
				bill_id: "rent".to_owned(),
				occurrence: waiting(&session, "rent", "2026-11-02"),
				amount: -151_000,
				date: "2026-11-02".to_owned(),
				showed: None,
				rest: veritas_ffi::BillRest::ThatsAll,
				lines: None,
				sides: Vec::new(),
				budget_principal: false,
			},
		},
	);
	session.maintain("2026-11-02".to_owned()).unwrap();

	see(&session, "2026-11-05");
	let paycheck = bill_on(&session, "paycheck", "2026-11-05");
	assert!(paycheck.is_income);
	assert_eq!(paycheck.scheduled_amount, Some(250_000));
	let tray = session.upcoming(7, "2026-11-05".to_owned()).unwrap();
	assert!(
		tray.iter()
			.any(|u| u.bill_id == "paycheck" && u.is_income && u.date == "2026-11-06")
	);
	perform(
		&session,
		Command::PayBill {
			payment: veritas_ffi::BillPayment {
				bill_id: "paycheck".to_owned(),
				occurrence: waiting(&session, "paycheck", "2026-11-05"),
				amount: 251_250,
				date: "2026-11-05".to_owned(),
				showed: None,
				rest: veritas_ffi::BillRest::ThatsAll,
				lines: None,
				sides: Vec::new(),
				budget_principal: false,
			},
		},
	);
	session.maintain("2026-11-06".to_owned()).unwrap();

	see(&session, "2026-11-21");
	session.maintain("2026-11-21".to_owned()).unwrap();
	assert_eq!(
		bill_on(&session, "rent", "2026-11-21").next_date.as_deref(),
		Some("2026-12-01")
	);
	perform(
		&session,
		Command::PayBill {
			payment: veritas_ffi::BillPayment {
				bill_id: "rent".to_owned(),
				occurrence: waiting(&session, "rent", "2026-11-21"),
				amount: -150_000,
				date: "2026-11-21".to_owned(),
				showed: None,
				rest: veritas_ffi::BillRest::ThatsAll,
				lines: None,
				sides: Vec::new(),
				budget_principal: false,
			},
		},
	);
	assert_eq!(
		bill_on(&session, "rent", "2026-11-21").next_date.as_deref(),
		Some("2027-01-01"),
		"paid outside the window Actual counts, so the bill moves on to January"
	);
	session.maintain("2026-12-01".to_owned()).unwrap();
	let ours = scratch.join("ours.zip");
	export(&session, &ours);
	let rent_rows = || {
		let mut rows: Vec<(String, i64)> = session
			.register(
				veritas_ffi::RegisterScope::All,
				veritas_ffi::RegisterFilter::default(),
				veritas_ffi::RegisterSort {
					key: veritas_ffi::RegisterSortKey::Date,
					ascending: true,
				},
				0,
				1_000,
			)
			.unwrap()
			.rows
			.into_iter()
			.filter(|r| r.schedule_id.as_deref() == Some("rent"))
			.map(|r| (r.date, r.amount))
			.collect();
		rows.sort();
		rows
	};
	assert_eq!(
		rent_rows(),
		[
			("2026-11-02".to_owned(), -151_000),
			("2026-11-21".to_owned(), -150_000)
		],
		"the paid amounts, and no service post on 2 Nov or 1 Dec"
	);
	session.close().unwrap();

	let Some(oracle) = oracle() else { return };
	let mut zip = ours;
	for (seed, day) in ["2026-11-02", "2026-11-06", "2026-12-01", "2026-12-02"]
		.iter()
		.enumerate()
	{
		let out = scratch.join(&format!("actual-{day}.zip"));
		let mut ops = vec![json!({"op": "openBudgetSchedules"})];
		if *day == "2026-11-02" {
			ops.push(json!({"op": "runSchedules"}));
		}
		actual_apply(
			&oracle,
			&zip,
			Value::Array(ops),
			&out,
			day,
			seed as u32 + 20,
		);
		zip = out;
	}
	let dump = actual_reads(&oracle, &zip, "2026-12-02");
	assert_eq!(
		count(&dump, "rent"),
		2,
		"Actual posts neither rent again: {:?}",
		posted(&dump)
	);
	assert_eq!(
		count(&dump, "paycheck"),
		2,
		"5 Nov paid by hand, then Actual posts 20 Nov"
	);
	assert!(posted(&dump).iter().any(|row| row["schedule"] == "paycheck"
		&& row["date"] == 20_261_105
		&& row["amount"] == 251_250));
	assert_eq!(schedules(&dump)["rent"]["nextDate"], "2027-01-01");
}

fn conditions_of(dump: &Value, schedule: &str) -> Value {
	let rule = rows(dump, "schedules")
		.iter()
		.find(|row| row["id"] == schedule)
		.unwrap()["rule"]
		.clone();
	let stored = rows(dump, "rules")
		.iter()
		.find(|row| row["id"] == rule)
		.unwrap();
	serde_json::from_str(stored["conditions"].as_str().unwrap()).unwrap()
}

#[test]
fn pausing_resuming_skipping_editing_and_ending_bills_matches_actual_over_a_month() {
	// R-BILL-1, R-BILL-3: each day the budget is opened first (the day's
	// run), then one person's change, in Veritas and in Actual on the same base.
	let scratch = Scratch::new("lifecycle");
	let base = household_base(&scratch);
	let session = import(&scratch, &base, "veritas");
	let id = |bill: &str| bill.to_owned();

	let mut steps: Vec<(&str, Option<Value>)> = Vec::new();
	let day_of =
		|session: &Session, day: &'static str, command: Option<Command>, op: Option<Value>| {
			see(session, day);
			session.maintain(day.to_owned()).unwrap();
			if let Some(command) = command {
				perform(session, command);
			}
			(day, op)
		};
	steps.push(day_of(
		&session,
		"2026-11-05",
		Some(Command::PauseBill {
			bill_id: id("paycheck"),
		}),
		Some(json!({"op": "updateSchedule", "id": "paycheck", "fields": {"completed": true}})),
	));
	steps.push(day_of(&session, "2026-11-06", None, None));
	assert_eq!(
		bill_on(&session, "paycheck", "2026-11-06").state,
		BillState::Paused
	);
	steps.push(day_of(&session, "2026-11-09", Some(Command::ResumeBill { bill_id: id("paycheck") }),
		Some(json!({"op": "updateSchedule", "id": "paycheck", "fields": {"completed": false}, "resetNextDate": true}))));
	assert_eq!(
		bill_on(&session, "paycheck", "2026-11-09")
			.next_date
			.as_deref(),
		Some("2026-11-20"),
		"Restart picks up from today; the paused 6 Nov isn't caught up"
	);

	let mut power = bill(
		"Power",
		CITY_POWER,
		BillAmount::About { amount: -9_000 },
		monthly("2026-11-16", None),
		Some(UTILITIES),
		false,
	);
	power.auto_post = true;
	see(&session, "2026-11-10");
	session.maintain("2026-11-10".to_owned()).unwrap();
	perform(
		&session,
		Command::EditBill {
			bill_id: id("power"),
			bill: power,
		},
	);
	let edited = scratch.join("edited.zip");
	export(&session, &edited);
	steps.push(("2026-11-10", Some(json!({"op": "editPower"}))));
	assert_eq!(
		bill_on(&session, "power", "2026-11-10")
			.next_date
			.as_deref(),
		Some("2026-11-16")
	);
	assert_eq!(
		last_run(&scratch, "veritas"),
		None,
		"saving an auto-post bill lets the service run again today"
	);

	steps.push(day_of(&session, "2026-11-16", None, None));
	steps.push(day_of(
		&session,
		"2026-11-21",
		Some(Command::EndBill {
			bill_id: id("savings"),
		}),
		Some(json!({"op": "updateSchedule", "id": "savings", "fields": {"completed": true}})),
	));
	assert_eq!(
		bill_on(&session, "savings", "2026-11-21").state,
		BillState::Ended
	);
	steps.push(day_of(
		&session,
		"2026-11-25",
		Some(Command::SkipBill {
			bill_id: id("rent"),
			occurrence: None,
		}),
		Some(json!({"op": "skipSchedule", "id": "rent"})),
	));
	assert_eq!(
		bill_on(&session, "rent", "2026-11-25").next_date.as_deref(),
		Some("2027-01-01")
	);
	steps.push(day_of(&session, "2026-12-01", None, None));
	steps.push(day_of(&session, "2026-12-02", None, None));
	assert!(
		matches!(
			session.perform(Command::ResumeBill {
				bill_id: id("rent")
			}),
			Err(FfiError::Invalid { .. })
		),
		"resuming an active bill is refused"
	);
	let ours = scratch.join("ours.zip");
	export(&session, &ours);
	session.close().unwrap();

	let Some(oracle) = oracle() else { return };
	let edit_conditions = conditions_of(&actual_reads(&oracle, &edited, "2026-11-10"), "power");
	let mut zip = base.clone();
	for (seed, (day, op)) in steps.iter().enumerate() {
		let mut ops = vec![json!({"op": "openBudgetSchedules"})];
		match op {
			Some(op) if op["op"] == "editPower" => ops.push(json!({
				"op": "updateSchedule", "id": "power",
				"fields": {"name": "Power", "posts_transaction": true},
				"conditions": edit_conditions, "resetNextDate": true,
			})),
			Some(op) => {
				ops.push(json!({"op": "tick"}));
				ops.push(op.clone());
			}
			None => {}
		}
		let out = scratch.join(&format!("actual-{seed}.zip"));
		actual_apply(
			&oracle,
			&zip,
			Value::Array(ops),
			&out,
			day,
			seed as u32 + 40,
		);
		zip = out;
	}
	let (ours, theirs) = (
		actual_reads(&oracle, &ours, "2026-12-02"),
		actual_reads(&oracle, &zip, "2026-12-02"),
	);
	assert_eq!(posted(&ours), posted(&theirs));
	assert_eq!(schedules(&ours), schedules(&theirs));
	assert_eq!(
		count(&ours, "paycheck"),
		1,
		"only 20 Nov: 6 Nov fell in the pause"
	);
	assert_eq!(
		count(&ours, "power"),
		1,
		"auto-post from the edit on, 16 Nov"
	);
	assert_eq!(
		count(&ours, "savings"),
		2,
		"November's transfer and its leg, none after the end"
	);
	assert_eq!(count(&ours, "rent"), 1, "December skipped");
}

#[test]
fn interest_that_cant_be_added_is_kept_as_a_problem_and_never_stops_the_bills() {
	let scratch = Scratch::new("failed-interest");
	let base = household_base(&scratch);
	let session = import(&scratch, &base, "veritas");
	see(&session, "2026-10-31");
	perform(
		&session,
		Command::Interest {
			command: InterestCommand::SaveSavings {
				account_id: SAVINGS.to_owned(),
				interest: SavingsInterest {
					is_on: true,
					posting: InterestPosting::AddIt,
					arrives: InterestArrives::EveryMonth,
					compounds: InterestCompounds::EveryDay,
					last_arrived: Some("2026-09-30".to_owned()),
					category_id: Some(INCOME.to_owned()),
					rate: Some(InterestRateDraft {
						from: None,
						rate_e8: 4_400_000,
						basis: InterestBasis::Apy,
						forgives_unpaid: false,
					}),
				},
			},
			today: "2026-10-31".to_owned(),
			shown: None,
			previewed: None,
		},
	);
	session.close().unwrap();
	let veto = "ALTER TABLE interest_periods ADD COLUMN cowboy_veto INTEGER \
		CONSTRAINT \"the disk said no\" CHECK (period_end = 0)";
	sqlite(&scratch, "veritas").execute_batch(veto).unwrap();

	let session = reopen(&scratch, "veritas");
	see(&session, "2026-11-02");
	let ran = session.maintain("2026-11-02".to_owned()).unwrap();
	assert_eq!(ran.interest_added, None);
	let state = session.state().unwrap();
	assert_eq!(state.schedule_problem, None);
	let Some(InterestProblem::Failed { message }) = state.interest_problem else {
		panic!("{:?}", state.interest_problem);
	};
	assert!(message.contains("the disk said no"), "{message}");
	assert_eq!(
		bill_on(&session, "rent", "2026-11-02").status,
		BillStatus::Paid,
		"the bills still post"
	);

	disk_says_yes(&scratch, "veritas", "interest_periods");
	let ran = session.maintain("2026-11-02".to_owned()).unwrap();
	assert_eq!(ran.interest_added.unwrap().entries, 1);
	assert_eq!(session.state().unwrap().interest_problem, None);
	session.close().unwrap();
}

#[test]
fn a_failed_service_commit_or_bill_save_never_touches_last_schedule_run() {
	// §10, contract v8: lastScheduleRun is written after the commit, so a
	// commit that fails leaves the day to run again, and a bill save that
	// fails doesn't clear it. A failed run never fails `maintain`: the shell
	// reads it from state() until a later run works.
	let scratch = Scratch::new("failed-commit");
	let base = household_base(&scratch);
	let session = import(&scratch, &base, "veritas");
	session.close().unwrap();
	assert_eq!(last_run(&scratch, "veritas"), None);

	disk_says_no(&scratch, "veritas", "transactions", "id");
	let session = reopen(&scratch, "veritas");
	see(&session, "2026-11-02");
	let failed = session.maintain("2026-11-02".to_owned()).unwrap();
	assert!(failed.change.entities.is_empty(), "{failed:?}");
	let problem = session.state().unwrap().schedule_problem;
	assert!(
		problem
			.as_deref()
			.is_some_and(|problem| problem.contains("the disk said no")),
		"{problem:?}"
	);
	assert_eq!(
		last_run(&scratch, "veritas"),
		None,
		"a failed run doesn't mark the day done"
	);
	let again = session.maintain("2026-11-02".to_owned()).unwrap();
	assert!(again.change.entities.is_empty());
	assert!(
		session.state().unwrap().schedule_problem.is_some(),
		"each tick tries again and keeps the problem while it lasts"
	);
	assert_eq!(
		bill_on(&session, "rent", "2026-11-02").status,
		BillStatus::Due
	);

	disk_says_yes(&scratch, "veritas", "transactions");
	session.maintain("2026-11-02".to_owned()).unwrap();
	assert_eq!(session.state().unwrap().schedule_problem, None);
	assert_eq!(last_run(&scratch, "veritas").as_deref(), Some("2026-11-02"));
	assert_eq!(
		bill_on(&session, "rent", "2026-11-02").status,
		BillStatus::Paid
	);

	disk_says_no(&scratch, "veritas", "schedules", "id");
	disk_says_no(&scratch, "veritas", "rules", "conditions");
	let phone = bill(
		"Phone",
		CITY_POWER,
		BillAmount::Exact { amount: -5_500 },
		monthly("2026-11-18", None),
		None,
		true,
	);
	let failed = session.perform(Command::CreateBill {
		bill_id: Some("phone".to_owned()),
		bill: phone,
	});
	assert!(
		matches!(failed, Err(FfiError::Storage { .. })),
		"{failed:?}"
	);
	assert_eq!(
		last_run(&scratch, "veritas").as_deref(),
		Some("2026-11-02"),
		"a failed create leaves the day done"
	);
	let mut gym = bill(
		"Gym joining fee",
		ACME,
		BillAmount::Exact { amount: -4_500 },
		monthly("2026-11-11", None),
		None,
		true,
	);
	gym.payee_id = Some(ACME.to_owned());
	let failed = session.perform(Command::EditBill {
		bill_id: "gym".to_owned(),
		bill: gym,
	});
	assert!(
		matches!(failed, Err(FfiError::Storage { .. })),
		"{failed:?}"
	);
	assert_eq!(
		last_run(&scratch, "veritas").as_deref(),
		Some("2026-11-02"),
		"a failed edit leaves the day done"
	);
	assert!(
		session
			.bills("2026-11-02".to_owned())
			.unwrap()
			.iter()
			.all(|b| b.id != "phone")
	);
	session.close().unwrap();
}

fn condition(field: RuleField, op: RuleConditionOp, value: RuleValue) -> RuleCondition {
	RuleCondition { field, op, value }
}

fn set(field: RuleField, value: RuleValue) -> RuleAction {
	RuleAction {
		op: RuleActionOp::Set,
		field: Some(field),
		value,
		split_index: 0,
	}
}

fn line(split_index: u32, share: RuleValue, category: &str) -> [RuleAction; 2] {
	[
		RuleAction {
			op: RuleActionOp::SetSplitAmount,
			field: None,
			value: share,
			split_index,
		},
		RuleAction {
			op: RuleActionOp::Set,
			field: Some(RuleField::Category),
			value: id(category),
			split_index,
		},
	]
}

fn id(id: &str) -> RuleValue {
	RuleValue::Id {
		id: Some(id.to_owned()),
	}
}

fn words(text: &str) -> RuleValue {
	RuleValue::Text {
		text: text.to_owned(),
	}
}

fn draft(
	op: RuleConditionsOp,
	conditions: Vec<RuleCondition>,
	actions: Vec<RuleAction>,
) -> RuleDraft {
	RuleDraft {
		stage: RuleStage::Default,
		conditions_op: op,
		conditions,
		actions,
	}
}

fn create_rule(session: &Session, draft: RuleDraft) -> String {
	created(
		&perform(session, Command::CreateRule { draft }),
		EntityKind::Rule,
	)
}

fn preview(session: &Session, rule: &str) -> Vec<veritas_ffi::RuleMatch> {
	block_on(session.rule_preview(
		RuleSource::Saved {
			rule_id: rule.to_owned(),
		},
		CancelToken::new(),
	))
	.unwrap()
}

fn spend(
	id: &str,
	date: &str,
	amount: i64,
	payee: Option<&str>,
	payee_name: Option<&str>,
	notes: Option<&str>,
) -> Command {
	Command::AddTransaction {
		transaction: TransactionDraft {
			id: Some(id.to_owned()),
			account_id: CHECKING.to_owned(),
			date: date.to_owned(),
			amount,
			payee_id: payee.map(str::to_owned),
			payee_name: payee_name.map(str::to_owned),
			category_id: None,
			notes: notes.map(str::to_owned),
			cleared: false,
			splits: Vec::new(),
		},
	}
}

/// A template action and a repeating-date condition, which the sentence
/// editor can't show, made by Actual's own createRule.
fn actual_only_rules() -> Value {
	json!([
		{"op": "createRule", "id": "actual-template", "conditions": [
			{"field": "imported_payee", "op": "contains", "value": "PAYPAL", "type": "string"}
		], "actions": [
			{"op": "set", "field": "notes", "value": "", "type": "string",
			 "options": {"template": "{{imported_payee}} via PayPal"}}
		]},
		{"op": "createRule", "id": "actual-repeating", "stage": "pre", "conditions": [
			{"field": "date", "op": "is", "type": "date", "value": {
				"start": "2026-08-01", "frequency": "monthly", "interval": 1, "patterns": [],
				"skipWeekend": false, "weekendSolveMode": "before", "endMode": "never"}}
		], "actions": [
			{"op": "set", "field": "cleared", "value": true, "type": "boolean"}
		]}
	])
}

/// small.zip with a few unfiled card purchases, then two rules only Actual can edit.
fn rules_base(scratch: &Scratch, oracle: &Path) -> PathBuf {
	let session = import(scratch, &small_zip(), "setup");
	see(&session, "2026-11-05");
	perform(
		&session,
		spend(
			"amzn-1",
			"2026-10-21",
			-2_399,
			None,
			Some("AMZN Mktp US*2K4"),
			None,
		),
	);
	perform(
		&session,
		spend(
			"amzn-2",
			"2026-10-25",
			-5_649,
			None,
			Some("AMZN Mktp US*7Q1"),
			Some("birthday #gift"),
		),
	);
	perform(
		&session,
		spend(
			"grocer",
			"2026-10-28",
			-3_200,
			Some(CORNER_GROCER),
			None,
			Some("weekly shop"),
		),
	);
	perform(
		&session,
		spend("costco", "2026-11-03", -15_000, None, Some("Costco"), None),
	);
	let ours = scratch.join("base-veritas.zip");
	export(&session, &ours);
	session.close().unwrap();
	let base = scratch.join("base.zip");
	actual_apply(oracle, &ours, actual_only_rules(), &base, "2026-11-05", 1);
	base
}

/// Actual's rule editor search for each rule, in its order.
fn actual_matches(oracle: &Path, zip: &Path, rules: &[&str], scratch: &Scratch) -> Value {
	let file = scratch.join("rule-ids.json");
	std::fs::write(&file, json!(rules).to_string()).unwrap();
	serde_json::from_slice(&node(
		oracle,
		&[
			"rule-matches",
			&text(zip),
			&text(&file),
			"--today",
			"2026-11-05",
		],
	))
	.unwrap()
}

/// Every live transaction as Actual stores it, with payees by name so a payee
/// each side created reads the same, and split lines under their parent.
fn ledger(dump: &Value) -> Vec<Value> {
	let payees: std::collections::BTreeMap<&str, &Value> = rows(dump, "payees")
		.iter()
		.map(|row| (row["id"].as_str().unwrap(), &row["name"]))
		.collect();
	let mapped: std::collections::BTreeMap<&str, &str> = rows(dump, "payee_mapping")
		.iter()
		.map(|row| {
			(
				row["id"].as_str().unwrap(),
				row["targetId"].as_str().unwrap(),
			)
		})
		.collect();
	let name = |payee: &Value| {
		payee.as_str().map(|p| {
			payees
				.get(mapped.get(p).copied().unwrap_or(p))
				.cloned()
				.cloned()
		})
	};
	let transactions = rows(dump, "transactions");
	let parent_of = |row: &Value| {
		transactions
			.iter()
			.find(|p| p["id"] == row["parent_id"])
			.map(|p| (p["date"].clone(), p["amount"].clone()))
	};
	let mut ledger: Vec<Value> = transactions
		.iter()
		.filter(|row| row["tombstone"] != 1)
		.map(|row| {
			json!({
				"acct": row["acct"], "date": row["date"], "amount": row["amount"],
				"payee": name(&row["description"]), "category": row["category"], "notes": row["notes"],
				"cleared": row["cleared"], "isParent": row["isParent"], "isChild": row["isChild"],
				"error": row["error"], "parent": parent_of(row),
			})
		})
		.collect();
	ledger.sort_by_key(|row| row.to_string());
	ledger
}

fn rule_row(dump: &Value, id: &str) -> Value {
	rows(dump, "rules")
		.iter()
		.find(|row| row["id"] == id)
		.unwrap()
		.clone()
}

#[test]
fn a_rules_session_previews_exactly_what_actual_finds_and_applies_what_actual_applies() {
	// R-RULE-2: create, edit and delete rules in the sentence editor, a split
	// rule, and "Apply to existing" on the rows the preview lists. The preview
	// must find the rows Actual's rule editor finds, and the apply must write
	// what the preview promised and what Actual's rule-apply-actions writes.
	let Some(oracle) = oracle() else { return };
	let scratch = Scratch::new("rules");
	let base = rules_base(&scratch, &oracle);
	let session = import(&scratch, &base, "veritas");
	see(&session, "2026-11-05");
	let groups = session
		.budget_month(
			veritas_ffi::parse_month("2026-11".to_owned()).unwrap(),
			"2026-11-05".to_owned(),
		)
		.unwrap()
		.groups;
	let everyday = groups
		.iter()
		.find(|g| g.envelopes.iter().any(|e| e.id == GROCERIES))
		.unwrap()
		.id
		.clone();
	let shopping = created(
		&perform(
			&session,
			Command::CreateCategory {
				group_id: everyday,
				name: "Shopping".to_owned(),
			},
		),
		EntityKind::Category,
	);
	let costco = session
		.payees()
		.unwrap()
		.into_iter()
		.find(|p| p.name == "Costco")
		.unwrap()
		.id;

	let amazon = create_rule(
		&session,
		draft(
			RuleConditionsOp::And,
			vec![condition(
				RuleField::Payee,
				RuleConditionOp::Contains,
				words("amzn"),
			)],
			vec![
				set(RuleField::PayeeName, words("Amazon")),
				set(RuleField::Category, id(&shopping)),
			],
		),
	);
	let weekly = create_rule(
		&session,
		draft(
			RuleConditionsOp::And,
			vec![condition(
				RuleField::Notes,
				RuleConditionOp::Contains,
				words("weekly shop"),
			)],
			vec![set(RuleField::Category, id(GROCERIES))],
		),
	);
	perform(
		&session,
		Command::EditRule {
			rule_id: amazon.clone(),
			draft: draft(
				RuleConditionsOp::And,
				vec![condition(
					RuleField::Payee,
					RuleConditionOp::Contains,
					words("amzn"),
				)],
				vec![
					set(RuleField::PayeeName, words("Amazon")),
					set(RuleField::Category, id(&shopping)),
					RuleAction {
						op: RuleActionOp::AppendNotes,
						field: None,
						value: words(" (online)"),
						split_index: 0,
					},
				],
			),
		},
	);
	perform(
		&session,
		Command::DeleteRule {
			rule_id: weekly.clone(),
		},
	);
	let mut split_actions = Vec::new();
	split_actions.extend(line(1, RuleValue::Percent { percent: 60.0 }, GROCERIES));
	split_actions.extend(line(2, RuleValue::Nothing, DINING_OUT));
	let costco_rule = create_rule(
		&session,
		draft(
			RuleConditionsOp::And,
			vec![condition(
				RuleField::Payee,
				RuleConditionOp::Is,
				id(&costco),
			)],
			split_actions,
		),
	);
	let searches = [
		draft(
			RuleConditionsOp::And,
			vec![condition(
				RuleField::Payee,
				RuleConditionOp::Matches,
				words("^AMZN.*\\*7"),
			)],
			vec![set(RuleField::Notes, words("regex"))],
		),
		draft(
			RuleConditionsOp::Or,
			vec![
				condition(RuleField::Notes, RuleConditionOp::HasTags, words("#gift")),
				condition(
					RuleField::Amount,
					RuleConditionOp::Lt,
					RuleValue::Amount { amount: -100_000 },
				),
			],
			vec![set(RuleField::Cleared, RuleValue::Bool { value: true })],
		),
		draft(
			RuleConditionsOp::And,
			vec![
				condition(
					RuleField::Amount,
					RuleConditionOp::IsApprox,
					RuleValue::Amount { amount: -12_657 },
				),
				condition(
					RuleField::Date,
					RuleConditionOp::Gte,
					RuleValue::Date {
						date: "2026-09-01".to_owned(),
					},
				),
			],
			vec![set(RuleField::Notes, words("approx"))],
		),
		draft(
			RuleConditionsOp::And,
			vec![condition(
				RuleField::Category,
				RuleConditionOp::Is,
				RuleValue::Id { id: None },
			)],
			vec![set(RuleField::Category, id(GROCERIES))],
		),
	];
	let searches: Vec<String> = searches
		.into_iter()
		.map(|d| create_rule(&session, d))
		.collect();

	let listed = session.rules().unwrap();
	let access = |id: &str| listed.iter().find(|r| r.id == id).map(|r| r.access.clone());
	assert_eq!(access(&amazon), Some(RuleAccess::Editable));
	assert_eq!(access(&weekly), None, "a deleted rule leaves the list");
	// A template is edited as its text since v64; Veritas still doesn't run it.
	assert_eq!(access("actual-template"), Some(RuleAccess::Editable));
	let actual_only = "actual-repeating";
	assert!(
		matches!(access(actual_only), Some(RuleAccess::EditInActual { .. })),
		"{actual_only}: {:?}",
		access(actual_only)
	);
	assert!(matches!(
		session.perform(Command::EditRule {
			rule_id: actual_only.to_owned(),
			draft: draft(
				RuleConditionsOp::And,
				vec![condition(
					RuleField::Notes,
					RuleConditionOp::Contains,
					words("x")
				)],
				vec![set(RuleField::Cleared, RuleValue::Bool { value: true })],
			),
		}),
		Err(FfiError::Invalid { .. })
	));
	let template = listed.iter().find(|r| r.id == "actual-template").unwrap();
	assert!(
		!template.runs_in_veritas,
		"Veritas can't run a template action"
	);
	assert!(matches!(
		block_on(session.rule_preview(
			RuleSource::Saved {
				rule_id: "actual-template".to_owned()
			},
			CancelToken::new()
		)),
		Err(FfiError::Invalid { .. })
	));
	assert!(
		matches!(
			session.perform(Command::ApplyRule {
				source: RuleSource::Saved {
					rule_id: "actual-template".to_owned()
				},
				transaction_ids: vec!["amzn-1".to_owned()],
			}),
			Err(FfiError::Invalid { .. })
		),
		"a rule Veritas can't run writes nothing (D60)"
	);
	let saved = scratch.join("rules.zip");
	export(&session, &saved);

	// The preview finds what Actual's rule editor finds, in its order.
	let mut all: Vec<&str> = vec![amazon.as_str(), costco_rule.as_str()];
	all.extend(searches.iter().map(String::as_str));
	let theirs = actual_matches(&oracle, &saved, &all, &scratch);
	for rule in &all {
		let ours: Vec<String> = preview(&session, rule)
			.into_iter()
			.map(|m| m.transaction_id)
			.collect();
		let expected: Vec<String> = serde_json::from_value(theirs[*rule].clone()).unwrap();
		assert_eq!(ours, expected, "rule {rule}");
	}

	// Apply to the rows the preview lists, and check each landed as previewed.
	let found = preview(&session, &amazon);
	assert_eq!(
		found
			.iter()
			.map(|m| m.transaction_id.as_str())
			.collect::<Vec<_>>(),
		["amzn-2", "amzn-1"]
	);
	perform(
		&session,
		Command::ApplyRule {
			source: RuleSource::Saved {
				rule_id: amazon.clone(),
			},
			transaction_ids: found.iter().map(|m| m.transaction_id.clone()).collect(),
		},
	);
	for promised in &found {
		let row = session
			.register_row(promised.transaction_id.clone())
			.unwrap();
		for change in &promised.changes {
			match change.field {
				veritas_ffi::RuleChangedField::Category => {
					assert_eq!(
						change.after,
						RuleValue::Id {
							id: row.category_id.clone()
						}
					)
				}
				veritas_ffi::RuleChangedField::Notes => {
					assert_eq!(
						change.after,
						RuleValue::Text {
							text: row.notes.clone().unwrap_or_default()
						}
					)
				}
				veritas_ffi::RuleChangedField::Payee => {
					assert_eq!(row.payee_name.as_deref(), Some("Amazon"));
					assert!(
						matches!(&change.after, RuleValue::Text { text } if text == "Amazon")
							|| change.after
								== RuleValue::Id {
									id: row.payee_id.clone()
								}
					);
				}
				other => panic!("the amazon rule changes nothing else, got {other:?}"),
			}
		}
	}
	let split = preview(&session, &costco_rule);
	assert_eq!(split.len(), 1);
	perform(
		&session,
		Command::ApplyRule {
			source: RuleSource::Saved {
				rule_id: costco_rule.clone(),
			},
			transaction_ids: vec!["costco".to_owned()],
		},
	);
	let parent = session.register_row("costco".to_owned()).unwrap();
	let lines: Vec<(i64, Option<String>)> = parent
		.lines
		.iter()
		.map(|l| (l.amount, l.category_id.clone()))
		.collect();
	let promised: Vec<(i64, Option<String>)> = split[0]
		.split_lines
		.iter()
		.map(|l| (l.amount, l.category_id.clone()))
		.collect();
	assert_eq!(lines, promised);
	assert_eq!(
		lines,
		[
			(-9_000, Some(GROCERIES.to_owned())),
			(-6_000, Some(DINING_OUT.to_owned()))
		]
	);
	let applied = scratch.join("applied.zip");
	export(&session, &applied);

	// Actual applies the same rules to the same rows of the same file.
	let theirs_zip = scratch.join("theirs.zip");
	actual_apply(
		&oracle,
		&saved,
		json!([
			{"op": "applyActions", "rule": amazon, "transactions": ["amzn-2", "amzn-1"]},
			{"op": "applyActions", "rule": costco_rule, "transactions": ["costco"]}
		]),
		&theirs_zip,
		"2026-11-05",
		7,
	);
	let (ours, theirs) = (
		actual_reads(&oracle, &applied, "2026-11-05"),
		actual_reads(&oracle, &theirs_zip, "2026-11-05"),
	);
	assert_eq!(ledger(&ours), ledger(&theirs));

	// The rules only Actual can edit come through the session byte for byte.
	let original = actual_reads(&oracle, &base, "2026-11-05");
	for actual_only in ["actual-template", "actual-repeating"] {
		assert_eq!(
			rule_row(&ours, actual_only),
			rule_row(&original, actual_only),
			"{actual_only}"
		);
	}

	// Undoing the split apply puts the purchase back as one row.
	session.undo().unwrap();
	assert!(
		session
			.register_row("costco".to_owned())
			.unwrap()
			.lines
			.is_empty()
	);
	session.close().unwrap();
}

#[test]
fn the_preview_finds_what_actuals_rule_editor_finds_for_each_kind_of_condition() {
	// R-RULE-2: one saved rule per condition shape, each previewed in Veritas
	// and searched in Actual's rule editor on the same file. Empty notes,
	// empty categories, transfers and amounts by direction are where a search
	// and a rule run most often part ways.
	let Some(oracle) = oracle() else { return };
	let scratch = Scratch::new("matcher");
	let base = rules_base(&scratch, &oracle);
	let session = import(&scratch, &base, "veritas");
	see(&session, "2026-11-05");
	let savings = "91c4a470-079c-4d7c-ab80-575788e5dc9d";
	let ids = |ids: &[&str]| RuleValue::Ids {
		ids: ids.iter().map(|s| (*s).to_owned()).collect(),
	};
	let shapes = [
		condition(
			RuleField::Notes,
			RuleConditionOp::DoesNotContain,
			words("shop"),
		),
		condition(
			RuleField::Notes,
			RuleConditionOp::IsNot,
			words("weekly shop"),
		),
		condition(RuleField::Notes, RuleConditionOp::Is, words("WEEKLY SHOP")),
		condition(RuleField::Notes, RuleConditionOp::Matches, words("^birth")),
		condition(
			RuleField::Notes,
			RuleConditionOp::HasAnyTag,
			words("#gift #birthday"),
		),
		condition(RuleField::Category, RuleConditionOp::IsNot, id(GROCERIES)),
		condition(
			RuleField::Category,
			RuleConditionOp::NotOneOf,
			ids(&[GROCERIES, RENT]),
		),
		condition(
			RuleField::Payee,
			RuleConditionOp::NotOneOf,
			ids(&[LANDLORD, ACME]),
		),
		condition(
			RuleField::Payee,
			RuleConditionOp::DoesNotContain,
			words("amzn"),
		),
		condition(
			RuleField::Payee,
			RuleConditionOp::Is,
			RuleValue::Id { id: None },
		),
		condition(
			RuleField::ImportedPayee,
			RuleConditionOp::Contains,
			words("power"),
		),
		condition(
			RuleField::Amount,
			RuleConditionOp::IsBetween,
			RuleValue::AmountRange {
				num1: -10_000,
				num2: -2_000,
			},
		),
		condition(
			RuleField::AmountOutflow,
			RuleConditionOp::Gt,
			RuleValue::Amount { amount: 10_000 },
		),
		condition(
			RuleField::AmountInflow,
			RuleConditionOp::Gte,
			RuleValue::Amount { amount: 400_000 },
		),
		condition(
			RuleField::Amount,
			RuleConditionOp::IsApprox,
			RuleValue::Amount { amount: -150_000 },
		),
		condition(
			RuleField::Date,
			RuleConditionOp::Is,
			RuleValue::Month {
				month: "2026-10".to_owned(),
			},
		),
		condition(
			RuleField::Date,
			RuleConditionOp::Lt,
			RuleValue::Date {
				date: "2026-09-02".to_owned(),
			},
		),
		condition(RuleField::Account, RuleConditionOp::Is, id(savings)),
		condition(
			RuleField::Transfer,
			RuleConditionOp::Is,
			RuleValue::Bool { value: true },
		),
		condition(
			RuleField::Cleared,
			RuleConditionOp::Is,
			RuleValue::Bool { value: false },
		),
	];
	let mut rules = Vec::new();
	for shape in shapes {
		let made = session.perform(Command::CreateRule {
			draft: draft(
				RuleConditionsOp::And,
				vec![shape.clone()],
				vec![set(RuleField::Notes, words("found"))],
			),
		});
		let made = made.unwrap_or_else(|error| {
			panic!("{shape:?} is a condition Actual's editor builds: {error:?}")
		});
		rules.push((created(&made, EntityKind::Rule), shape));
	}
	let saved = scratch.join("rules.zip");
	export(&session, &saved);
	let ids: Vec<&str> = rules.iter().map(|(id, _)| id.as_str()).collect();
	let theirs = actual_matches(&oracle, &saved, &ids, &scratch);
	let mut wrong = Vec::new();
	for (rule, shape) in &rules {
		let ours: Vec<String> = preview(&session, rule)
			.into_iter()
			.map(|m| m.transaction_id)
			.collect();
		let expected: Vec<String> = serde_json::from_value(theirs[rule.as_str()].clone()).unwrap();
		if ours != expected {
			wrong.push(format!(
				"{shape:?}\n  Veritas {ours:?}\n  Actual  {expected:?}"
			));
		}
	}
	assert!(wrong.is_empty(), "{}", wrong.join("\n"));
	session.close().unwrap();
}

/// The full integrity check and the open snapshot run in the background.
fn settled(session: &Session) {
	for _ in 0..400 {
		if !session.state().unwrap().checking {
			return;
		}
		std::thread::sleep(std::time::Duration::from_millis(25));
	}
	panic!("the background check never finished");
}

fn posts_of(session: &Session, bill: &str) -> Vec<(String, i64)> {
	let mut rows: Vec<(String, i64)> = session
		.register(
			veritas_ffi::RegisterScope::All,
			veritas_ffi::RegisterFilter::default(),
			veritas_ffi::RegisterSort {
				key: veritas_ffi::RegisterSortKey::Date,
				ascending: true,
			},
			0,
			1_000,
		)
		.unwrap()
		.rows
		.into_iter()
		.filter(|r| r.schedule_id.as_deref() == Some(bill))
		.map(|r| (r.date, r.amount))
		.collect();
	rows.sort();
	rows
}

fn newest_snapshot(session: &Session, kind: veritas_ffi::SnapshotKind) -> String {
	session
		.snapshots()
		.unwrap()
		.into_iter()
		.find(|s| s.reason == kind)
		.unwrap_or_else(|| panic!("no {kind:?} snapshot"))
		.id
}

fn account_named(session: &Session, name: &str) -> String {
	let list = session.accounts().unwrap();
	list.accounts
		.into_iter()
		.find(|account| account.name == name)
		.unwrap()
		.id
}

/// Every row of the budget, without what each import stamps on its own copy.
fn contents(scratch: &Scratch, name: &str) -> Vec<String> {
	let db = sqlite(scratch, name);
	let tables: Vec<String> = db
		.prepare("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT IN ('document', 'schema_migrations') ORDER BY name")
		.unwrap()
		.query_map([], |row| row.get(0))
		.unwrap()
		.collect::<Result<_, _>>()
		.unwrap();
	let mut found = Vec::new();
	for table in tables {
		let mut every = db.prepare(&format!("SELECT * FROM \"{table}\"")).unwrap();
		let width = every.column_count();
		let mut rows = every.query([]).unwrap();
		while let Some(row) = rows.next().unwrap() {
			let cells: Vec<rusqlite::types::Value> =
				(0..width).map(|at| row.get(at).unwrap()).collect();
			found.push(format!("{table} {cells:?}"));
		}
	}
	found
}

/// What another app would open from an export taken now.
fn exported(scratch: &Scratch, session: &Session, name: &str) -> Vec<String> {
	let zip = scratch.join(&format!("{name}.zip"));
	export(session, &zip);
	import(scratch, &zip, name).close().unwrap();
	contents(scratch, name)
}

#[test]
fn the_daily_run_leaves_a_transfer_alone_while_its_other_account_is_closed() {
	let scratch = Scratch::new("closed-other-side");
	let session = import(&scratch, &household_base(&scratch), "veritas");
	see(&session, "2026-11-10");
	session.maintain("2026-11-10".to_owned()).unwrap();
	let savings = account_named(&session, "Savings");
	assert_eq!(
		bill_on(&session, "savings", "2026-11-10").account_problem,
		None
	);
	perform(
		&session,
		Command::CloseAccount {
			account_id: savings.clone(),
			transfer_to_account_id: Some(CHECKING.to_owned()),
			category_id: None,
			final_interest: None,
		},
	);
	// The run on the 21st also posts the paycheck, so what the transfer's skips
	// leave behind is read over the two days after it.
	see(&session, "2026-11-21");
	session.maintain("2026-11-21".to_owned()).unwrap();
	assert!(posts_of(&session, "savings").is_empty());
	let waiting = exported(&scratch, &session, "waiting");
	for day in ["2026-11-22", "2026-11-23"] {
		see(&session, day);
		session.maintain(day.to_owned()).unwrap();
		assert_eq!(
			last_run(&scratch, "veritas").as_deref(),
			Some(day),
			"the day counts as run"
		);
	}
	let skipped = exported(&scratch, &session, "skipped");
	let changed: Vec<_> = (skipped.iter().filter(|row| !waiting.contains(row)))
		.chain(waiting.iter().filter(|row| !skipped.contains(row)))
		.collect();
	assert!(changed.is_empty(), "{changed:#?}");

	let stopped = bill_on(&session, "savings", "2026-11-23");
	assert_eq!(stopped.next_date.as_deref(), Some("2026-11-20"));
	assert_eq!(
		stopped.account_problem,
		Some(BillAccountProblem::OtherClosed)
	);
	let refused = session
		.perform(Command::PayBill {
			payment: veritas_ffi::BillPayment {
				bill_id: "savings".to_owned(),
				occurrence: "2026-11-20".to_owned(),
				amount: -20_000,
				date: "2026-11-23".to_owned(),
				showed: None,
				rest: veritas_ffi::BillRest::ThatsAll,
				lines: None,
				sides: Vec::new(),
				budget_principal: false,
			},
		})
		.unwrap_err();
	assert!(
		refused
			.to_string()
			.contains(&stopped.account_refusal.unwrap())
	);

	perform(
		&session,
		Command::ReopenAccount {
			account_id: savings,
		},
	);
	see(&session, "2026-12-21");
	session.maintain("2026-12-21".to_owned()).unwrap();
	assert_eq!(
		posts_of(&session, "savings"),
		[
			("2026-11-20".to_owned(), -20_000),
			("2026-11-20".to_owned(), 20_000),
			("2026-12-20".to_owned(), -20_000),
			("2026-12-20".to_owned(), 20_000)
		],
		"opened again, every missed date is posted"
	);
	session.close().unwrap();
}

#[test]
fn choosing_another_account_for_a_stopped_transfer_never_posts_the_dates_it_missed() {
	let scratch = Scratch::new("replaced-other-side");
	let session = import(&scratch, &household_base(&scratch), "veritas");
	see(&session, "2026-11-10");
	let savings = account_named(&session, "Savings");
	let elsewhere = || {
		let mut draft = bill_on(&session, "savings", "2026-12-21").draft.unwrap();
		draft.payee_id = Some(LANDLORD.to_owned());
		Command::EditBill {
			bill_id: "savings".to_owned(),
			bill: draft,
		}
	};
	see(&session, "2026-12-21");
	perform(&session, elsewhere());
	let next = || bill_on(&session, "savings", "2026-12-21").next_date;
	assert_eq!(
		next().as_deref(),
		Some("2026-11-20"),
		"as Actual, while it's open"
	);
	session.undo().unwrap();

	perform(
		&session,
		Command::CloseAccount {
			account_id: savings,
			transfer_to_account_id: Some(CHECKING.to_owned()),
			category_id: None,
			final_interest: None,
		},
	);
	session.maintain("2026-12-21".to_owned()).unwrap();
	assert_eq!(next().as_deref(), Some("2026-11-20"));
	perform(&session, elsewhere());
	assert_eq!(next().as_deref(), Some("2027-01-20"));
	session.maintain("2026-12-21".to_owned()).unwrap();
	assert!(posts_of(&session, "savings").is_empty());
	session.close().unwrap();
}

#[test]
fn restoring_a_snapshot_lets_the_service_run_again_without_posting_anything_twice() {
	// R-BILL-2, R-REL-3: a restore clears lastScheduleRun, as Actual's
	// loadBackup leads to. Restoring from before the day's run reposts what
	// the restore took away; restoring from after it posts nothing again.
	let scratch = Scratch::new("restore");
	let base = household_base(&scratch);
	let session = import(&scratch, &base, "veritas");
	see(&session, "2026-11-02");
	settled(&session);
	let before_run = session
		.snapshots()
		.unwrap()
		.first()
		.expect("the open takes a snapshot")
		.id
		.clone();

	session.maintain("2026-11-02".to_owned()).unwrap();
	assert_eq!(
		posts_of(&session, "rent"),
		[("2026-11-02".to_owned(), -150_000)]
	);
	assert_eq!(last_run(&scratch, "veritas").as_deref(), Some("2026-11-02"));

	session.restore_snapshot(before_run).unwrap();
	assert!(
		posts_of(&session, "rent").is_empty(),
		"the restore took the post away"
	);
	assert_eq!(
		last_run(&scratch, "veritas"),
		None,
		"so the day can run again"
	);
	session.maintain("2026-11-02".to_owned()).unwrap();
	assert_eq!(
		posts_of(&session, "rent"),
		[("2026-11-02".to_owned(), -150_000)]
	);

	// Exporting snapshots the budget first, with the rent posted.
	export(&session, &scratch.join("midday.zip"));
	let after_run = newest_snapshot(&session, veritas_ffi::SnapshotKind::Export);
	session.restore_snapshot(after_run).unwrap();
	assert_eq!(last_run(&scratch, "veritas"), None);
	session.maintain("2026-11-02".to_owned()).unwrap();
	assert_eq!(
		posts_of(&session, "rent"),
		[("2026-11-02".to_owned(), -150_000)],
		"the restored budget already paid rent"
	);
	assert_eq!(last_run(&scratch, "veritas").as_deref(), Some("2026-11-02"));

	see(&session, "2026-11-06");
	session.maintain("2026-11-06".to_owned()).unwrap();
	let ours = scratch.join("ours.zip");
	export(&session, &ours);
	session.close().unwrap();

	let Some(oracle) = oracle() else { return };
	let open = json!([{"op": "openBudgetSchedules"}]);
	let ours_later = scratch.join("ours-later.zip");
	actual_apply(&oracle, &ours, open.clone(), &ours_later, "2026-11-10", 60);
	let mut zip = base;
	for (seed, day) in ["2026-11-02", "2026-11-06", "2026-11-10"]
		.iter()
		.enumerate()
	{
		let out = scratch.join(&format!("actual-{day}.zip"));
		actual_apply(&oracle, &zip, open.clone(), &out, day, seed as u32 + 70);
		zip = out;
	}
	let (ours, theirs) = (
		actual_reads(&oracle, &ours_later, "2026-11-10"),
		actual_reads(&oracle, &zip, "2026-11-10"),
	);
	assert_eq!(
		posted(&ours),
		posted(&theirs),
		"nothing Actual alone wouldn't post"
	);
	assert_eq!(schedules(&ours), schedules(&theirs));
}

#[test]
fn a_tracking_budget_opened_read_only_shows_its_goals_and_bills_and_stays_as_it_was() {
	// 46e3016: a read-only open shows the goals and bills it holds, runs no
	// maintenance and changes nothing.
	let scratch = Scratch::new("old-read-only");
	let session = import(&scratch, &small_zip(), "old");
	see(&session, "2026-11-02");
	let goal = created(
		&perform(
			&session,
			Command::CreateGoal {
				name: "Bike".to_owned(),
				target: 60_000,
				target_date: None,
				icon: None,
				color: None,
			},
		),
		EntityKind::Goal,
	);
	perform(
		&session,
		closing::close_goal(&session, "2026-11-02", &goal, None, false),
	);
	household_bills(&session);
	perform(
		&session,
		Command::PauseBill {
			bill_id: "gym".to_owned(),
		},
	);
	settled(&session);
	session.close().unwrap();

	let db = sqlite(&scratch, "old");
	db.execute_batch("UPDATE budget SET budget_type = 'tracking';")
		.unwrap();
	let fingerprint = |db: &rusqlite::Connection| -> Vec<String> {
		let mut rows: Vec<String> = db
			.prepare(
				"SELECT name || ':' || sql FROM sqlite_master WHERE type = 'table' ORDER BY name",
			)
			.unwrap()
			.query_map([], |row| row.get(0))
			.unwrap()
			.map(Result::unwrap)
			.collect();
		for query in [
			"SELECT quote(id) || quote(status) || quote(closed_month) FROM goals ORDER BY id",
			"SELECT quote(schedule_id) || quote(paused) FROM bills ORDER BY schedule_id",
		] {
			rows.extend(
				db.prepare(query)
					.unwrap()
					.query_map([], |row| row.get::<_, String>(0))
					.unwrap()
					.map(Result::unwrap),
			);
		}
		rows
	};
	let before = fingerprint(&db);
	drop(db);
	let metadata_before = std::fs::read(scratch.join("old").join("metadata.json")).unwrap();

	let session = reopen(&scratch, "old");
	assert_eq!(
		session.state().unwrap().read_only,
		Some(veritas_ffi::ReadOnlyKind::TrackingBudget)
	);
	see(&session, "2026-11-02");
	let goals = session.goals("2026-11-02".to_owned()).unwrap().goals;
	let bike = goals.iter().find(|g| g.id == goal).unwrap();
	assert_eq!(bike.state, veritas_ffi::GoalState::Closed);
	assert!(!bike.new_activity);
	let bills = session.bills("2026-11-02".to_owned()).unwrap();
	assert_eq!(bills.len(), 5);
	assert_eq!(
		bills.iter().find(|b| b.id == "gym").unwrap().state,
		BillState::Paused,
		"the paused bill still reads as paused"
	);
	session.upcoming(30, "2026-11-02".to_owned()).unwrap();
	session.rules().unwrap();
	session.maintain("2026-11-02".to_owned()).unwrap();
	assert!(
		posts_of(&session, "rent").is_empty(),
		"a read-only budget posts nothing"
	);
	assert_eq!(session.state().unwrap().schedule_problem, None);
	settled(&session);
	session.close().unwrap();

	assert_eq!(
		fingerprint(&sqlite(&scratch, "old")),
		before,
		"nothing was added or changed"
	);
	assert_eq!(
		std::fs::read(scratch.join("old").join("metadata.json")).unwrap(),
		metadata_before,
		"lastScheduleRun isn't touched either"
	);
}

fn scheduled_rows(session: &Session, schedule: &str) -> Vec<veritas_ffi::RegisterRow> {
	session
		.register(
			veritas_ffi::RegisterScope::Account {
				account_id: CHECKING.to_owned(),
			},
			veritas_ffi::RegisterFilter::default(),
			veritas_ffi::RegisterSort {
				key: veritas_ffi::RegisterSortKey::Date,
				ascending: false,
			},
			0,
			500,
		)
		.unwrap()
		.rows
		.into_iter()
		.filter(|row| row.schedule_id.as_deref() == Some(schedule))
		.collect()
}

#[test]
fn an_auto_posted_about_or_between_bill_reads_as_an_estimate_until_edited_or_cleared() {
	// Ryan's ruling for v12: an About or Between bill posts as Actual does,
	// and its row carries the estimate marker while it still holds the
	// amount Actual's schedule service posts (getScheduledAmount: the
	// number, or Math.round of the range's middle) and isn't cleared. An
	// exact bill never does. Rows Actual posted count the same.
	let scratch = Scratch::new("estimate");
	let setup = import(&scratch, &small_zip(), "setup");
	see(&setup, "2026-10-31");
	let water = bill(
		"Water",
		CITY_POWER,
		BillAmount::Between {
			low: -6_001,
			high: -9_000,
		},
		monthly("2026-11-03", None),
		Some(UTILITIES),
		true,
	);
	let power = bill(
		"Power",
		CITY_POWER,
		BillAmount::About { amount: -9_000 },
		monthly("2026-11-03", None),
		Some(UTILITIES),
		true,
	);
	let rent = bill(
		"Rent",
		LANDLORD,
		BillAmount::Exact { amount: -150_000 },
		monthly("2026-11-03", None),
		Some(RENT),
		true,
	);
	let tie = bill(
		"Sewer",
		CITY_POWER,
		BillAmount::Between {
			low: -1_000,
			high: -1_001,
		},
		monthly("2026-11-03", None),
		Some(UTILITIES),
		true,
	);
	create(&setup, "water", water);
	create(&setup, "tie", tie);
	create(&setup, "power", power);
	create(&setup, "rent", rent);
	let base = scratch.join("base.zip");
	export(&setup, &base);
	setup.close().unwrap();

	let check = |session: &Session, who: &str| {
		let mut water = scheduled_rows(session, "water");
		let mut power = scheduled_rows(session, "power");
		let rent = scheduled_rows(session, "rent");
		assert_eq!(
			(water.len(), power.len(), rent.len()),
			(1, 1, 1),
			"{who} posts each bill once"
		);
		assert_eq!(water[0].amount, -7_500, "{who}: Math.round(-7500.5)");
		let tie = scheduled_rows(session, "tie");
		assert_eq!(
			(tie.len(), tie[0].amount),
			(1, -1_000),
			"{who}: a negative tie rounds toward +∞, as Math.round does"
		);
		assert!(tie[0].is_unconfirmed_estimate, "{who}");
		assert_eq!(power[0].amount, -9_000, "{who}");
		assert!(water[0].is_unconfirmed_estimate, "{who}: Between");
		assert!(power[0].is_unconfirmed_estimate, "{who}: About");
		assert!(
			!rent[0].is_unconfirmed_estimate,
			"{who}: an exact bill never is"
		);
		(water.remove(0), power.remove(0))
	};

	let session = import(&scratch, &base, "veritas");
	see(&session, "2026-11-03");
	session.maintain("2026-11-03".to_owned()).unwrap();
	let (water_row, power_row) = check(&session, "Veritas");

	perform(
		&session,
		Command::EditTransaction {
			transaction_id: water_row.id.clone(),
			transaction: TransactionDraft {
				id: Some(water_row.id.clone()),
				account_id: water_row.account_id.clone(),
				date: water_row.date.clone(),
				amount: -7_312,
				payee_id: water_row.payee_id.clone(),
				payee_name: None,
				category_id: water_row.category_id.clone(),
				notes: water_row.notes.clone(),
				cleared: false,
				splits: Vec::new(),
			},
		},
	);
	assert!(
		!scheduled_rows(&session, "water")[0].is_unconfirmed_estimate,
		"the real amount replaces the estimate"
	);
	perform(
		&session,
		Command::SetCleared {
			transaction_ids: vec![power_row.id.clone()],
			cleared: true,
		},
	);
	assert!(
		!scheduled_rows(&session, "power")[0].is_unconfirmed_estimate,
		"clearing it confirms the amount"
	);
	session.undo().unwrap();
	assert!(scheduled_rows(&session, "power")[0].is_unconfirmed_estimate);
	session.close().unwrap();

	let Some(oracle) = oracle() else { return };
	let theirs = scratch.join("actual-posted.zip");
	actual_apply(
		&oracle,
		&base,
		json!([{"op": "openBudgetSchedules"}]),
		&theirs,
		"2026-11-03",
		7,
	);
	let opened = import(&scratch, &theirs, "actual");
	see(&opened, "2026-11-03");
	check(&opened, "Actual");
	opened.close().unwrap();
}

// Contract v13: what the bill and rule screens show beside the v8 models.

/// What Actual itself says about bills (the oracle's `bill-facts`): linked
/// transactions in Actual's order, `v_schedules` rows and previewed dates.
fn bill_facts(oracle: &Path, zip: &Path, request: Value, today: &str, scratch: &Scratch) -> Value {
	let file = scratch.join("bill-facts.json");
	std::fs::write(&file, request.to_string()).unwrap();
	serde_json::from_slice(&node(
		oracle,
		&["bill-facts", &text(zip), &text(&file), "--today", today],
	))
	.unwrap()
}

fn actual_schedule<'a>(facts: &'a Value, id: &str) -> &'a Value {
	facts["schedules"]
		.as_array()
		.unwrap()
		.iter()
		.find(|row| row["id"] == id)
		.unwrap()
}

fn name_of(dump: &Value, table: &str, id: &Value) -> Option<String> {
	rows(dump, table)
		.iter()
		.find(|row| &row["id"] == id)
		.and_then(|row| row["name"].as_str())
		.map(str::to_owned)
}

const HOUSEHOLD: [&str; 5] = ["rent", "power", "paycheck", "savings", "gym"];

#[test]
fn a_bills_last_payment_is_the_newest_transaction_actual_links_to_it() {
	// v13 lastPaidAmount and lastPaidDate: after a month of posting, Paid with
	// an edited amount and a transfer, each bill's last payment is the first
	// row Actual's own query lists for it in the bill's account.
	let scratch = Scratch::new("last-paid");
	let base = household_base(&scratch);
	let session = import(&scratch, &base, "veritas");
	see(&session, "2026-10-31");
	create(
		&session,
		"phone",
		bill(
			"Phone",
			ACME,
			BillAmount::Exact { amount: -4_500 },
			monthly("2026-12-05", None),
			None,
			false,
		),
	);
	for day in [
		"2026-11-02",
		"2026-11-06",
		"2026-11-10",
		"2026-11-20",
		"2026-12-01",
	] {
		see(&session, day);
		session.maintain(day.to_owned()).unwrap();
	}
	perform(
		&session,
		Command::PayBill {
			payment: veritas_ffi::BillPayment {
				bill_id: "power".to_owned(),
				occurrence: waiting(&session, "power", "2026-12-01"),
				amount: -8_350,
				date: "2026-11-13".to_owned(),
				showed: None,
				rest: veritas_ffi::BillRest::ThatsAll,
				lines: None,
				sides: Vec::new(),
				budget_principal: false,
			},
		},
	);
	let last = |id: &str| {
		let bill = bill_on(&session, id, "2026-12-01");
		(bill.last_paid_date, bill.last_paid_amount)
	};
	assert_eq!(last("rent"), (Some("2026-12-01".into()), Some(-150_000)));
	assert_eq!(last("power"), (Some("2026-11-13".into()), Some(-8_350)));
	assert_eq!(last("paycheck"), (Some("2026-11-20".into()), Some(250_000)));
	assert_eq!(
		last("savings"),
		(Some("2026-11-20".into()), Some(-20_000)),
		"the leg in the bill's account, not the other leg"
	);
	assert_eq!(last("phone"), (None, None), "never paid");
	let ours = scratch.join("ours.zip");
	export(&session, &ours);
	session.close().unwrap();
	let Some(oracle) = oracle() else { return };

	let mut ids = HOUSEHOLD.to_vec();
	ids.push("phone");
	let facts = bill_facts(
		&oracle,
		&ours,
		json!({"linked": ids}),
		"2026-12-01",
		&scratch,
	);
	assert!(
		facts["linked"]["savings"]
			.as_array()
			.unwrap()
			.iter()
			.any(|row| row["account"] != CHECKING && row["amount"] == 20_000),
		"Actual links the transfer's other leg to the bill too"
	);
	let session = reopen(&scratch, "veritas");
	for id in ids {
		let theirs = facts["linked"][id]
			.as_array()
			.unwrap()
			.iter()
			.find(|row| row["account"] == CHECKING)
			.map(|row| {
				(
					row["date"].as_str().unwrap().to_owned(),
					row["amount"].as_i64().unwrap(),
				)
			});
		let bill = bill_on(&session, id, "2026-12-01");
		assert_eq!(
			bill.last_paid_date.zip(bill.last_paid_amount),
			theirs,
			"{id}"
		);
	}
	session.close().unwrap();
}

#[test]
fn the_next_dates_preview_matches_actuals_schedule_editor() {
	// v13 previewBillDates: Actual's schedule editor previews a repeat with
	// `schedule/get-upcoming-dates`, whose weekend moves can land before today
	// or twice on one Monday, and a one-time date only when it hasn't passed.
	let today = "2026-11-15";
	let draft = |name: &str, date: BillDate| {
		bill(
			name,
			ACME,
			BillAmount::Exact { amount: -100 },
			date,
			None,
			false,
		)
	};
	let with_patterns = |mut date: BillDate, patterns: Vec<veritas_ffi::BillRepeatPattern>| {
		if let BillDate::Repeat { repeat } = &mut date {
			repeat.patterns = patterns;
		}
		date
	};
	let repeats = [
		draft(
			"Friday before",
			monthly("2026-08-15", Some(BillWeekend::FridayBefore)),
		),
		draft(
			"Daily, Monday after",
			repeat(
				"2026-11-01",
				1,
				BillFrequency::Daily,
				Some(BillWeekend::MondayAfter),
				BillRepeatEnd::Never,
			),
		),
		draft(
			"Three fortnights",
			repeat(
				"2026-11-06",
				2,
				BillFrequency::Weekly,
				None,
				BillRepeatEnd::AfterOccurrences { count: 3 },
			),
		),
		draft(
			"Last day and second Friday",
			with_patterns(
				repeat(
					"2026-09-01",
					1,
					BillFrequency::Monthly,
					None,
					BillRepeatEnd::OnDate {
						date: "2027-01-31".into(),
					},
				),
				vec![
					veritas_ffi::BillRepeatPattern::Day { day: -1 },
					veritas_ffi::BillRepeatPattern::Weekday {
						weekday: veritas_ffi::BillWeekday::Friday,
						nth: 2,
					},
				],
			),
		),
		draft(
			"Leap day",
			repeat(
				"2024-02-29",
				1,
				BillFrequency::Yearly,
				None,
				BillRepeatEnd::Never,
			),
		),
		draft(
			"The 3rd and last day, 24 times",
			with_patterns(
				repeat(
					"2026-01-03",
					1,
					BillFrequency::Monthly,
					None,
					BillRepeatEnd::AfterOccurrences { count: 24 },
				),
				vec![
					veritas_ffi::BillRepeatPattern::Day { day: 3 },
					veritas_ffi::BillRepeatPattern::Day { day: -1 },
				],
			),
		),
	];
	let count = 4;
	let ours: Vec<Vec<String>> = repeats
		.iter()
		.map(|draft| {
			veritas_ffi::preview_bill_dates(draft.clone(), today.to_owned(), count).unwrap()
		})
		.collect();
	assert_eq!(
		ours[0],
		["2026-11-13", "2026-12-15", "2027-01-15", "2027-02-15"],
		"15 November is a Sunday, so it shows on the Friday before today"
	);
	assert_eq!(
		ours[1],
		["2026-11-16", "2026-11-16", "2026-11-17", "2026-11-18"],
		"today, a Sunday, moves to Monday the 16th along with the 16th itself"
	);
	assert_eq!(
		ours[2],
		["2026-11-20", "2026-12-04"],
		"the third is the last"
	);
	assert_eq!(
		ours[5],
		["2026-11-30", "2026-12-03", "2026-12-31"],
		"two dates a month, and 31 December is the 24th"
	);
	let once = |date: &str| {
		veritas_ffi::preview_bill_dates(
			draft("Once", BillDate::Once { date: date.into() }),
			today.to_owned(),
			count,
		)
		.unwrap()
	};
	assert_eq!(once("2026-11-15"), ["2026-11-15"]);
	assert_eq!(
		once("2026-11-14"),
		Vec::<String>::new(),
		"a date gone by previews nothing"
	);
	let impossible = with_patterns(
		monthly("2026-11-01", None),
		vec![veritas_ffi::BillRepeatPattern::Day { day: 32 }],
	);
	assert!(matches!(
		veritas_ffi::preview_bill_dates(draft("Impossible", impossible), today.to_owned(), count),
		Err(FfiError::Invalid { .. })
	));
	assert!(
		veritas_ffi::preview_bill_dates(repeats[0].clone(), today.to_owned(), 101).is_err(),
		"at most 100 dates"
	);
	let Some(oracle) = oracle() else { return };

	// Actual previews the RecurConfig each draft saves as.
	let scratch = Scratch::new("preview");
	let session = import(&scratch, &small_zip(), "veritas");
	see(&session, today);
	for (n, draft) in repeats.iter().enumerate() {
		create(&session, &format!("preview-{n}"), draft.clone());
	}
	let saved = scratch.join("saved.zip");
	export(&session, &saved);
	session.close().unwrap();
	let dump = actual_reads(&oracle, &saved, today);
	let mut upcoming: Vec<Value> = (0..repeats.len())
		.map(|n| {
			let conditions = conditions_of(&dump, &format!("preview-{n}"));
			let date = conditions
				.as_array()
				.unwrap()
				.iter()
				.find(|c| c["field"] == "date")
				.unwrap()["value"]
				.clone();
			json!({"config": date, "count": count})
		})
		.collect();
	upcoming.push(json!({"config": {
		"start": "2026-11-01", "interval": 1, "frequency": "monthly",
		"patterns": [{"value": 32, "type": "day"}], "skipWeekend": false,
		"weekendSolveMode": "before", "endMode": "never", "endOccurrences": 1,
		"endDate": "2026-11-01"}, "count": count}));
	let facts = bill_facts(
		&oracle,
		&small_zip(),
		json!({"upcoming": upcoming}),
		today,
		&scratch,
	);
	let theirs = facts["upcoming"].as_array().unwrap();
	for (n, dates) in ours.iter().enumerate() {
		assert_eq!(
			&json!(dates),
			&theirs[n],
			"{}",
			repeats[n].name.as_deref().unwrap()
		);
	}
	assert_eq!(theirs[repeats.len()], "Invalid rule");
}

#[test]
fn upcoming_bills_carry_their_amount_kind_account_and_category() {
	// v13 UpcomingBill.amountKind, accountName and categoryName, against
	// `v_schedules` (`_amountOp`, `_account`) and the rule's category action.
	let scratch = Scratch::new("upcoming-fields");
	let base = household_base(&scratch);
	let session = import(&scratch, &base, "veritas");
	see(&session, "2026-10-31");
	create(
		&session,
		"water",
		bill(
			"Water",
			CITY_POWER,
			BillAmount::Between {
				low: -4_000,
				high: -6_000,
			},
			monthly("2026-11-18", None),
			Some(UTILITIES),
			false,
		),
	);
	let upcoming = session.upcoming(30, "2026-11-01".to_owned()).unwrap();
	let first = |id: &str| {
		upcoming
			.iter()
			.find(|bill| bill.bill_id == id)
			.unwrap()
			.clone()
	};
	let kinds = |id: &str| {
		let bill = first(id);
		(bill.amount_kind, bill.category_name, bill.account_name)
	};
	assert_eq!(
		kinds("rent"),
		(
			Some(veritas_ffi::BillAmountKind::Exact),
			Some("Rent".into()),
			Some("Checking".into())
		)
	);
	assert_eq!(kinds("power").0, Some(veritas_ffi::BillAmountKind::About));
	assert_eq!(kinds("water").0, Some(veritas_ffi::BillAmountKind::Between));
	assert_eq!(kinds("savings").1, None, "a bill without a category");
	let ours = scratch.join("ours.zip");
	export(&session, &ours);
	let Some(oracle) = oracle() else { return };

	let dump = actual_reads(&oracle, &ours, "2026-11-01");
	let facts = bill_facts(&oracle, &ours, json!({}), "2026-11-01", &scratch);
	for row in &upcoming {
		let theirs = actual_schedule(&facts, &row.bill_id);
		let kind = match theirs["_amountOp"].as_str() {
			Some("is") => Some(veritas_ffi::BillAmountKind::Exact),
			Some("isapprox") => Some(veritas_ffi::BillAmountKind::About),
			Some("isbetween") => Some(veritas_ffi::BillAmountKind::Between),
			_ => None,
		};
		assert_eq!(row.amount_kind, kind, "{}", row.bill_id);
		assert_eq!(
			row.account_name,
			name_of(&dump, "accounts", &theirs["_account"]),
			"{}",
			row.bill_id
		);
		let category = theirs["_actions"]
			.as_array()
			.unwrap()
			.iter()
			.find(|action| action["op"] == "set" && action["field"] == "category")
			.map(|action| action["value"].clone());
		assert_eq!(
			row.category_name,
			category.and_then(|id| name_of(&dump, "categories", &id)),
			"{}",
			row.bill_id
		);
	}
	session.close().unwrap();
}

/// A stored rule's items with Actual's public field names, as its API takes them.
fn public_items(items: &Value) -> Vec<Value> {
	items
		.as_array()
		.unwrap()
		.iter()
		.map(|item| {
			let mut item = item.clone();
			let field = match item["field"].as_str() {
				Some("acct") => Some("account"),
				Some("description") => Some("payee"),
				_ => None,
			};
			if let Some(field) = field {
				item["field"] = json!(field);
			}
			item
		})
		.collect()
}

#[test]
fn a_schedule_actual_edited_into_a_shape_bills_cant_show_says_why() {
	// v13 readOnlyReason and customParts: Actual's own rule editor turns the
	// household's bills into shapes the bill screen can't show or doesn't
	// show in full. The read-only ones are still listed, with the reason.
	let scratch = Scratch::new("read-only");
	let base = household_base(&scratch);
	let Some(oracle) = oracle() else { return };
	let dump = actual_reads(&oracle, &base, "2026-11-01");
	let rule_of = |schedule: &str| {
		rows(&dump, "schedules")
			.iter()
			.find(|row| row["id"] == schedule)
			.unwrap()["rule"]
			.clone()
	};
	let actions_of = |schedule: &str| {
		let rule = rule_of(schedule);
		let stored = rows(&dump, "rules")
			.iter()
			.find(|row| row["id"] == rule)
			.unwrap();
		serde_json::from_str::<Value>(stored["actions"].as_str().unwrap()).unwrap()
	};
	let edit = |schedule: &str, change: &dyn Fn(&mut Vec<Value>, &mut Vec<Value>)| {
		let mut conditions = public_items(&conditions_of(&dump, schedule));
		let mut actions = public_items(&actions_of(schedule));
		change(&mut conditions, &mut actions);
		json!({"op": "updateRule", "id": rule_of(schedule), "conditions": conditions, "actions": actions})
	};
	let ops = json!([
		edit("rent", &|c, _| c.retain(|c| c["field"] != "amount")),
		edit("power", &|c, _| {
			for c in c.iter_mut().filter(|c| c["field"] == "amount") {
				c["value"] = json!(-8000.5);
			}
		}),
		edit("paycheck", &|c, _| c.retain(|c| c["field"] != "date")),
		edit("savings", &|c, _| {
			for c in c.iter_mut().filter(|c| c["field"] == "date") {
				*c = json!({"op": "is", "field": "date", "value": "2026-12", "type": "date"});
			}
		}),
		edit("gym", &|c, a| {
			c.push(json!({"op": "contains", "field": "notes", "value": "gym", "type": "string"}));
			a.push(
				json!({"op": "set", "field": "notes", "value": "joining fee", "type": "string"}),
			);
		}),
	]);
	let edited = scratch.join("edited.zip");
	actual_apply(&oracle, &base, ops, &edited, "2026-11-01", 3);
	let session = import(&scratch, &edited, "veritas");
	let bills = session.bills("2026-11-01".to_owned()).unwrap();
	let find = |id: &str| bills.iter().find(|bill| bill.id == id).unwrap();
	use veritas_ffi::{BillCustomPart, BillReadOnlyReason};
	for (id, reason) in [
		("rent", BillReadOnlyReason::NoAmount),
		("power", BillReadOnlyReason::UnsupportedAmount),
		("paycheck", BillReadOnlyReason::NoDate),
		("savings", BillReadOnlyReason::UnsupportedDate),
	] {
		let bill = find(id);
		assert_eq!(bill.read_only_reason, Some(reason), "{id}");
		assert_eq!(bill.draft, None, "{id}");
		assert!(bill.custom_parts.is_empty(), "{id}");
	}
	let gym = find("gym");
	assert!(gym.draft.is_some() && gym.custom_rule);
	assert_eq!(gym.read_only_reason, None);
	assert_eq!(
		gym.custom_parts,
		[
			BillCustomPart::ExtraConditions,
			BillCustomPart::ExtraActions
		]
	);
	assert_eq!(find("rent").amount_kind, None);
	assert_eq!(
		find("power").amount_kind,
		Some(veritas_ffi::BillAmountKind::About),
		"its amount still reads as About, though not as whole cents"
	);

	// Actual still lists every one of them, with no amount op where Veritas has no kind.
	let facts = bill_facts(&oracle, &edited, json!({}), "2026-11-01", &scratch);
	for id in HOUSEHOLD {
		let theirs = actual_schedule(&facts, id);
		assert_eq!(
			theirs["_amountOp"].is_null(),
			find(id).amount_kind.is_none(),
			"{id}"
		);
	}
	session.close().unwrap();
}

#[test]
fn skip_is_offered_exactly_when_actuals_skip_moves_the_bill() {
	// v13 canSkip: Actual offers Skip on every schedule that isn't completed
	// (SchedulesTable.tsx:189-194), but it only moves one with a later date
	// (`getNextDateAfter`). Each bill is skipped in Actual on the same file.
	let scratch = Scratch::new("can-skip");
	let session = import(&scratch, &small_zip(), "setup");
	see(&session, "2026-10-31");
	household_bills(&session);
	create(
		&session,
		"dentist",
		bill(
			"Dentist",
			ACME,
			BillAmount::Exact { amount: -12_000 },
			BillDate::Once {
				date: "2026-11-25".into(),
			},
			None,
			false,
		),
	);
	create(
		&session,
		"course",
		bill(
			"Course",
			ACME,
			BillAmount::Exact { amount: -3_000 },
			repeat(
				"2026-10-10",
				1,
				BillFrequency::Monthly,
				None,
				BillRepeatEnd::AfterOccurrences { count: 2 },
			),
			None,
			false,
		),
	);
	perform(
		&session,
		Command::PauseBill {
			bill_id: "paycheck".into(),
		},
	);
	let ids = [
		"rent", "power", "paycheck", "savings", "gym", "dentist", "course",
	];
	let can_skip: Vec<bool> = ids
		.iter()
		.map(|id| bill_on(&session, id, "2026-10-31").can_skip)
		.collect();
	assert_eq!(can_skip, [true, true, false, true, false, false, false]);
	let base = scratch.join("base.zip");
	export(&session, &base);
	for (id, offered) in ids
		.iter()
		.zip(&can_skip)
		.filter(|(id, _)| **id != "paycheck")
	{
		let skipped = session.perform(Command::SkipBill {
			bill_id: (*id).to_owned(),
			occurrence: None,
		});
		assert_eq!(skipped.is_ok(), *offered, "{id}");
	}
	session.close().unwrap();
	let Some(oracle) = oracle() else { return };

	let before = schedules(&actual_reads(&oracle, &base, "2026-10-31"));
	let skips: Vec<Value> = ids
		.iter()
		.map(|id| json!({"op": "skipSchedule", "id": id}))
		.collect();
	let skipped = scratch.join("skipped.zip");
	actual_apply(&oracle, &base, json!(skips), &skipped, "2026-10-31", 4);
	let after = schedules(&actual_reads(&oracle, &skipped, "2026-10-31"));
	for (id, offered) in ids.iter().zip(can_skip) {
		let moved = before[*id]["nextDate"] != after[*id]["nextDate"];
		if before[*id]["completed"] == true {
			assert!(!offered, "{id}: Actual hides Skip on a completed schedule");
		} else {
			assert_eq!(offered, moved, "{id}");
		}
	}
}

fn kind_name(field: RuleField) -> &'static str {
	match field {
		RuleField::ImportedPayee => "imported_payee",
		RuleField::Payee => "payee",
		RuleField::PayeeName => "payee_name",
		RuleField::Account => "account",
		RuleField::Category => "category",
		RuleField::CategoryGroup => "category_group",
		RuleField::Notes => "notes",
		RuleField::Amount => "amount",
		RuleField::AmountInflow => "amount-inflow",
		RuleField::AmountOutflow => "amount-outflow",
		RuleField::Date => "date",
		RuleField::Cleared => "cleared",
		RuleField::Reconciled => "reconciled",
		RuleField::Transfer => "transfer",
		RuleField::Parent => "parent",
		RuleField::Saved => "saved",
	}
}

fn op_name(op: RuleConditionOp) -> &'static str {
	match op {
		RuleConditionOp::Is => "is",
		RuleConditionOp::IsNot => "isNot",
		RuleConditionOp::Contains => "contains",
		RuleConditionOp::DoesNotContain => "doesNotContain",
		RuleConditionOp::Matches => "matches",
		RuleConditionOp::OneOf => "oneOf",
		RuleConditionOp::NotOneOf => "notOneOf",
		RuleConditionOp::HasTags => "hasTags",
		RuleConditionOp::HasAnyTag => "hasAnyTag",
		RuleConditionOp::IsApprox => "isapprox",
		RuleConditionOp::IsBetween => "isbetween",
		RuleConditionOp::Gt => "gt",
		RuleConditionOp::Gte => "gte",
		RuleConditionOp::Lt => "lt",
		RuleConditionOp::Lte => "lte",
		RuleConditionOp::OnBudget => "onBudget",
		RuleConditionOp::OffBudget => "offBudget",
		RuleConditionOp::And => "and",
	}
}

fn action_op_name(op: RuleActionOp) -> &'static str {
	match op {
		RuleActionOp::Set => "set",
		RuleActionOp::PrependNotes => "prepend-notes",
		RuleActionOp::AppendNotes => "append-notes",
		RuleActionOp::DeleteTransaction => "delete-transaction",
		RuleActionOp::SetSplitAmount => "set-split-amount",
		RuleActionOp::LinkSchedule => "link-schedule",
	}
}

fn strings_of(value: &Value) -> Vec<String> {
	value
		.as_array()
		.unwrap()
		.iter()
		.map(|item| item.as_str().unwrap().to_owned())
		.collect()
}

/// A value of `kind` for `field`, naming entities small.zip has.
fn sample(kind: veritas_ffi::RuleValueKind, field: RuleField, group: &str) -> RuleValue {
	use veritas_ffi::RuleValueKind as K;
	let entity = match field {
		RuleField::Payee => LANDLORD,
		RuleField::Account => CHECKING,
		RuleField::CategoryGroup => group,
		_ => RENT,
	};
	match kind {
		K::Id => id(entity),
		K::Ids => RuleValue::Ids {
			ids: vec![entity.to_owned()],
		},
		K::Text => words("rent"),
		K::Texts => RuleValue::Texts {
			texts: vec!["rent".to_owned()],
		},
		K::Amount => RuleValue::Amount { amount: 5_000 },
		K::AmountRange => RuleValue::AmountRange {
			num1: 1_000,
			num2: 5_000,
		},
		K::Date => RuleValue::Date {
			date: "2026-11-01".to_owned(),
		},
		K::DateMonthOrYear => RuleValue::Month {
			month: "2026-11".to_owned(),
		},
		K::DateRange => RuleValue::DateRange {
			num1: "2026-11-01".to_owned(),
			num2: "2026-11-30".to_owned(),
		},
		K::Bool => RuleValue::Bool { value: true },
		K::Percent => RuleValue::Percent { percent: 50.0 },
		K::Nothing => RuleValue::Nothing,
	}
}

#[test]
fn rule_choices_are_what_actuals_rule_editor_offers_and_every_one_saves() {
	// v13 ruleChoices: the condition fields and their ops, the action ops and
	// fields and the split-line fields come from Actual's own tables (run from
	// its shared/rules.ts and read from RuleEditor.tsx), and a draft built from
	// each choice saves and loads in Actual.
	let choices = veritas_ffi::rule_choices().unwrap();
	let scratch = Scratch::new("choices");
	let session = import(&scratch, &small_zip(), "veritas");
	see(&session, "2026-11-05");
	let group = session
		.budget_month(
			veritas_ffi::parse_month("2026-11".to_owned()).unwrap(),
			"2026-11-05".to_owned(),
		)
		.unwrap()
		.groups
		.into_iter()
		.find(|group| !group.is_income)
		.unwrap()
		.id;
	let notes = |text: &str| set(RuleField::Notes, words(text));
	let any = || {
		condition(
			RuleField::ImportedPayee,
			RuleConditionOp::Contains,
			words("choice"),
		)
	};
	let mut saved = Vec::new();
	for choice in &choices.condition_fields {
		for op in &choice.ops {
			let value = sample(op.value, choice.field, &group);
			saved.push(create_rule(
				&session,
				draft(
					RuleConditionsOp::And,
					vec![condition(choice.field, op.op, value)],
					vec![notes("condition")],
				),
			));
		}
	}
	for field in &choices.action_fields {
		saved.push(create_rule(
			&session,
			draft(
				RuleConditionsOp::And,
				vec![any()],
				vec![set(field.field, sample(field.value, field.field, &group))],
			),
		));
	}
	for op in &choices.action_ops {
		let Some(kind) = op.value else { continue };
		saved.push(create_rule(
			&session,
			draft(
				RuleConditionsOp::And,
				vec![any()],
				vec![RuleAction {
					op: op.op,
					field: None,
					value: sample(kind, RuleField::Notes, &group),
					split_index: 0,
				}],
			),
		));
	}
	let mut split = Vec::new();
	for (n, kind) in choices.split_amounts.iter().enumerate() {
		let line = n as u32 + 1;
		split.push(RuleAction {
			op: RuleActionOp::SetSplitAmount,
			field: None,
			value: sample(*kind, RuleField::Amount, &group),
			split_index: line,
		});
		for field in &choices.split_line_fields {
			split.push(RuleAction {
				op: RuleActionOp::Set,
				field: Some(field.field),
				value: sample(field.value, field.field, &group),
				split_index: line,
			});
		}
	}
	saved.push(create_rule(
		&session,
		draft(RuleConditionsOp::And, vec![any()], split),
	));
	let ours = scratch.join("ours.zip");
	export(&session, &ours);
	session.close().unwrap();
	let Some(oracle) = oracle() else { return };

	let theirs: Value = serde_json::from_slice(&node(&oracle, &["rule-choices"])).unwrap();
	let fields: Vec<&str> = choices
		.condition_fields
		.iter()
		.map(|choice| kind_name(choice.field))
		.collect();
	assert_eq!(json!(fields), theirs["conditionFields"]);
	assert_eq!(theirs["inflowOutflowDropIsBetween"], true);
	for choice in &choices.condition_fields {
		let field = kind_name(choice.field);
		let signed = field.starts_with("amount-");
		let mut ops = strings_of(&theirs["validOps"][if signed { "amount" } else { field }]);
		if signed {
			ops.retain(|op| op != "isbetween");
		}
		let ours: Vec<&str> = choice.ops.iter().map(|op| op_name(op.op)).collect();
		assert_eq!(ours, ops, "{field}");
	}
	let action_ops: Vec<&str> = choices
		.action_ops
		.iter()
		.map(|op| action_op_name(op.op))
		.collect();
	assert_eq!(json!(action_ops), theirs["actionOps"]);
	assert_eq!(theirs["hidesNameFields"], true);
	let offered: Vec<String> = strings_of(&theirs["actionFields"])
		.into_iter()
		.filter(|field| !field.contains("_name"))
		.collect();
	let action_fields: Vec<&str> = choices
		.action_fields
		.iter()
		.map(|field| kind_name(field.field))
		.collect();
	assert_eq!(action_fields, offered);
	let parent_only = strings_of(&theirs["parentOnlyFields"]);
	let split_fields: Vec<&str> = choices
		.split_line_fields
		.iter()
		.map(|field| kind_name(field.field))
		.collect();
	let offered_split: Vec<&String> = offered
		.iter()
		.filter(|field| !parent_only.contains(field))
		.collect();
	assert_eq!(split_fields, offered_split);
	assert_eq!(
		theirs["allocationMethods"],
		json!(["fixed-amount", "fixed-percent", "remainder"])
	);
	use veritas_ffi::RuleValueKind as K;
	assert_eq!(choices.split_amounts, [K::Amount, K::Percent, K::Nothing]);

	// Actual loads every rule those choices made: `rule-get` throws otherwise.
	let ids: Vec<&str> = saved.iter().map(String::as_str).collect();
	let matches = actual_matches(&oracle, &ours, &ids, &scratch);
	assert_eq!(matches.as_object().unwrap().len(), saved.len());
}

#[test]
fn a_bills_rule_is_listed_with_the_bills_name() {
	// v13 RuleSentence.billName: the rules page names the bill a rule belongs
	// to, the name Actual stores on the schedule.
	let scratch = Scratch::new("bill-names");
	let base = household_base(&scratch);
	let session = import(&scratch, &base, "veritas");
	see(&session, "2026-11-01");
	let editable = create_rule(
		&session,
		draft(
			RuleConditionsOp::And,
			vec![condition(
				RuleField::Notes,
				RuleConditionOp::Contains,
				words("rent"),
			)],
			vec![set(RuleField::Category, id(RENT))],
		),
	);
	let rules = session.rules().unwrap();
	let named: Vec<(String, Option<String>)> = rules
		.iter()
		.filter_map(|rule| match &rule.access {
			RuleAccess::Bill { schedule_id } => Some((schedule_id.clone(), rule.bill_name.clone())),
			_ => None,
		})
		.collect();
	assert_eq!(named.len(), HOUSEHOLD.len());
	assert!(named.contains(&("gym".to_owned(), Some("Gym joining fee".to_owned()))));
	assert_eq!(
		rules
			.iter()
			.find(|rule| rule.id == editable)
			.unwrap()
			.bill_name,
		None
	);
	session.close().unwrap();
	let Some(oracle) = oracle() else { return };

	let dump = actual_reads(&oracle, &base, "2026-11-01");
	for (schedule, name) in named {
		assert_eq!(
			name,
			name_of(&dump, "schedules", &json!(schedule)),
			"{schedule}"
		);
	}
}

#[test]
fn a_preview_flags_reconciled_rows_and_rows_that_may_need_actual() {
	// v13 RuleMatch.reconciled and mayNeedActual: a row Actual reconciled and
	// a row saved while a rule only Actual can run applied to it are flagged
	// in the preview, the way Actual and the register store them.
	let scratch = Scratch::new("match-flags");
	let Some(oracle) = oracle() else { return };
	let base = rules_base(&scratch, &oracle);
	let reconciled = scratch.join("reconciled.zip");
	actual_apply(
		&oracle,
		&base,
		json!([
			{"op": "updateTransaction", "id": "grocer", "fields": {"cleared": true, "reconciled": true}},
			{"op": "createRule", "id": "actual-lunch", "conditions": [
				{"field": "notes", "op": "contains", "value": "lunch", "type": "string"}
			], "actions": [
				{"op": "set", "field": "notes", "value": "", "type": "string",
				 "options": {"template": "{{notes}} (work)"}}
			]}
		]),
		&reconciled,
		"2026-11-05",
		5,
	);
	let session = import(&scratch, &reconciled, "veritas");
	see(&session, "2026-11-05");
	// "actual-lunch" has a template action, which only Actual can run.
	perform(
		&session,
		spend(
			"lunch",
			"2026-11-01",
			-1_850,
			None,
			Some("Diner"),
			Some("lunch out"),
		),
	);
	let rule = create_rule(
		&session,
		draft(
			RuleConditionsOp::Or,
			vec![
				condition(RuleField::Notes, RuleConditionOp::Contains, words("weekly")),
				condition(RuleField::Notes, RuleConditionOp::Contains, words("lunch")),
				condition(
					RuleField::Amount,
					RuleConditionOp::Is,
					RuleValue::Amount { amount: -2_399 },
				),
			],
			vec![set(RuleField::Category, id(DINING_OUT))],
		),
	);
	let matches = preview(&session, &rule);
	let flags = |id: &str| {
		let found = matches.iter().find(|m| m.transaction_id == id).unwrap();
		(found.reconciled, found.may_need_actual)
	};
	let register = scheduled_rows_all(&session);
	let needs = |id: &str| {
		register
			.iter()
			.find(|row| row.id == id)
			.unwrap()
			.needs_actual
			.is_some()
	};
	assert_eq!(flags("grocer"), (true, false));
	assert_eq!(flags("lunch"), (false, needs("lunch")));
	assert!(
		needs("lunch"),
		"the template rule may apply to it in Actual"
	);
	assert_eq!(flags("amzn-1"), (false, false));
	let ours = scratch.join("ours.zip");
	export(&session, &ours);
	session.close().unwrap();
	let dump = actual_reads(&oracle, &ours, "2026-11-05");
	for found in &matches {
		let row = rows(&dump, "transactions")
			.iter()
			.find(|row| row["id"] == found.transaction_id.as_str())
			.unwrap();
		assert_eq!(
			found.reconciled,
			row["reconciled"] == 1,
			"{}",
			found.transaction_id
		);
	}
}

fn scheduled_rows_all(session: &Session) -> Vec<veritas_ffi::RegisterRow> {
	session
		.register(
			veritas_ffi::RegisterScope::Account {
				account_id: CHECKING.to_owned(),
			},
			veritas_ffi::RegisterFilter::default(),
			veritas_ffi::RegisterSort {
				key: veritas_ffi::RegisterSortKey::Date,
				ascending: false,
			},
			0,
			500,
		)
		.unwrap()
		.rows
}

#[test]
fn amount_inflow_and_outflow_conditions_use_actuals_signs() {
	// v13 sign convention: `amount` compares Actual's signed amount, inflow a
	// positive amount as it is, outflow a negative amount as its absolute
	// value. The preview searches as Actual's rule editor does, where 0 is
	// neither money in nor money out.
	let scratch = Scratch::new("signs");
	let Some(oracle) = oracle() else { return };
	let base = rules_base(&scratch, &oracle);
	let session = import(&scratch, &base, "veritas");
	see(&session, "2026-11-05");
	perform(
		&session,
		spend(
			"refund",
			"2026-11-04",
			2_399,
			None,
			Some("AMZN refund"),
			None,
		),
	);
	perform(
		&session,
		spend("zero", "2026-11-04", 0, None, Some("Free sample"), None),
	);
	let amount = |n: i64| RuleValue::Amount { amount: n };
	let rule = |field: RuleField, op: RuleConditionOp, value: RuleValue| {
		create_rule(
			&session,
			draft(
				RuleConditionsOp::And,
				vec![condition(field, op, value)],
				vec![set(RuleField::Category, id(GROCERIES))],
			),
		)
	};
	// small.zip has more rows; these are the ones this test added or knows.
	let known = ["amzn-1", "amzn-2", "grocer", "costco", "refund", "zero"];
	let cases = [
		(
			rule(RuleField::Amount, RuleConditionOp::Is, amount(-2_399)),
			vec!["amzn-1"],
		),
		(
			rule(RuleField::AmountOutflow, RuleConditionOp::Is, amount(2_399)),
			vec!["amzn-1"],
		),
		(
			rule(RuleField::AmountInflow, RuleConditionOp::Is, amount(2_399)),
			vec!["refund"],
		),
		(
			rule(RuleField::AmountOutflow, RuleConditionOp::Gt, amount(5_000)),
			vec!["costco", "amzn-2"],
		),
		(
			rule(RuleField::AmountInflow, RuleConditionOp::Lte, amount(0)),
			vec![],
		),
		(
			rule(RuleField::AmountOutflow, RuleConditionOp::Lte, amount(0)),
			vec![],
		),
		(
			rule(RuleField::Amount, RuleConditionOp::Is, amount(0)),
			vec!["zero"],
		),
	];
	let ours = scratch.join("ours.zip");
	export(&session, &ours);
	let ids: Vec<&str> = cases.iter().map(|(id, _)| id.as_str()).collect();
	let theirs = actual_matches(&oracle, &ours, &ids, &scratch);
	for (rule, expected) in &cases {
		let found: Vec<String> = preview(&session, rule)
			.into_iter()
			.map(|m| m.transaction_id)
			.collect();
		assert_eq!(json!(found), theirs[rule.as_str()], "rule {rule}");
		let ours: Vec<&str> = found
			.iter()
			.map(String::as_str)
			.filter(|id| known.contains(id))
			.collect();
		assert_eq!(ours, *expected, "rule {rule}");
	}
	session.close().unwrap();
}

#[test]
fn a_range_bill_takes_its_smaller_amount_first_and_reads_actuals_either_way() {
	// v13: Actual's editor keeps a range's ends as typed and orders them only
	// when it matches (condition.ts:326-330). Veritas orders a range by size,
	// not sign: it refuses a draft whose first amount is the larger one, and
	// reads a range Actual saved larger amount first smaller first, so that
	// bill stays editable, posts the same and reads "$40 and $60" in Actual.
	let scratch = Scratch::new("range-order");
	let session = import(&scratch, &small_zip(), "veritas");
	see(&session, "2026-11-01");
	let water = |low: i64, high: i64| {
		bill(
			"Water",
			CITY_POWER,
			BillAmount::Between { low, high },
			monthly("2026-11-18", None),
			Some(UTILITIES),
			true,
		)
	};
	let refused = session.perform(Command::CreateBill {
		bill_id: Some("water".to_owned()),
		bill: water(-6_000, -4_000),
	});
	assert!(
		matches!(&refused, Err(FfiError::Invalid { message }) if message == "Put the smaller amount first."),
		"{refused:?}"
	);
	let ours = scratch.join("ours.zip");
	export(&session, &ours);
	session.close().unwrap();
	let Some(oracle) = oracle() else { return };

	let theirs = scratch.join("theirs.zip");
	actual_apply(
		&oracle,
		&ours,
		json!([{"op": "createSchedule", "id": "water", "name": "Water", "postsTransaction": true,
			"payee": CITY_POWER, "account": CHECKING, "amountOp": "isbetween",
			"amount": {"num1": -6_000, "num2": -4_000},
			"date": {"start": "2026-11-18", "interval": 1, "frequency": "monthly", "patterns": [],
				"skipWeekend": false, "weekendSolveMode": "before", "endMode": "never",
				"endOccurrences": 1, "endDate": "2026-11-18"}}]),
		&theirs,
		"2026-11-01",
		6,
	);
	let session = import(&scratch, &theirs, "edited");
	see(&session, "2026-11-01");
	let read = bill_on(&session, "water", "2026-11-01");
	assert_eq!(
		read.draft.as_ref().unwrap().amount,
		BillAmount::Between {
			low: -4_000,
			high: -6_000
		}
	);
	assert_eq!(read.scheduled_amount, Some(-5_000));
	let mut draft = read.draft.unwrap();
	draft.name = Some("Water and sewer".to_owned());
	perform(
		&session,
		Command::EditBill {
			bill_id: "water".to_owned(),
			bill: draft,
		},
	);
	see(&session, "2026-11-18");
	session.maintain("2026-11-18".to_owned()).unwrap();
	let after = scratch.join("posted.zip");
	export(&session, &after);
	session.close().unwrap();
	let dump = actual_reads(&oracle, &after, "2026-11-18");
	let rows: Vec<Value> = posted(&dump)
		.into_iter()
		.filter(|row| row["schedule"] == "water")
		.collect();
	assert_eq!(rows.len(), 1);
	assert_eq!(rows[0]["amount"], -5_000, "the middle, as Actual posts it");
	let conditions = conditions_of(&dump, "water");
	let amount = conditions
		.as_array()
		.unwrap()
		.iter()
		.find(|c| c["field"] == "amount")
		.unwrap();
	assert_eq!(amount["value"], json!({"num1": -4_000, "num2": -6_000}));
}

#[test]
fn post_today_moves_an_early_bill_on_as_actual_does() {
	// Two bills, one due in 2 days and one in 5. "Post today" on each, then
	// the schedule service once both dates have passed. Since 26.12 a post
	// before the next date pays that occurrence, so both move on, in Veritas
	// and in Actual.
	let scratch = Scratch::new("post-today-early");
	let setup = import(&scratch, &small_zip(), "setup");
	see(&setup, "2026-11-16");
	for (id, start) in [("near", "2026-11-18"), ("far", "2026-11-21")] {
		create(
			&setup,
			id,
			bill(
				id,
				CITY_POWER,
				BillAmount::Exact { amount: -3_000 },
				monthly(start, None),
				Some(UTILITIES),
				false,
			),
		);
	}
	let base = scratch.join("base.zip");
	export(&setup, &base);
	setup.close().unwrap();

	let session = import(&scratch, &base, "veritas");
	see(&session, "2026-11-16");
	for id in ["near", "far"] {
		perform(
			&session,
			Command::PostBillNow {
				bill_id: id.to_owned(),
				occurrence: waiting(&session, id, "2026-11-16"),
				dated_today: true,
				showed: None,
			},
		);
	}
	session.maintain("2026-11-22".to_owned()).unwrap();
	let ours: Vec<(String, Option<String>)> = ["near", "far"]
		.iter()
		.map(|id| {
			(
				id.to_string(),
				bill_on(&session, id, "2026-11-22").next_date,
			)
		})
		.collect();
	assert_eq!(
		ours,
		[
			("near".to_owned(), Some("2026-12-18".to_owned())),
			("far".to_owned(), Some("2026-12-21".to_owned())),
		],
		"Post today paid each and moved it on"
	);
	session.close().unwrap();

	let Some(oracle) = oracle() else { return };
	let posted_zip = scratch.join("actual-posted.zip");
	actual_apply(
		&oracle,
		&base,
		json!([{"op": "postSchedule", "id": "near", "today": true}, {"op": "postSchedule", "id": "far", "today": true}]),
		&posted_zip,
		"2026-11-16",
		31,
	);
	let ran = scratch.join("actual-ran.zip");
	actual_apply(
		&oracle,
		&posted_zip,
		json!([{"op": "openBudgetSchedules"}]),
		&ran,
		"2026-11-22",
		32,
	);
	let dump: Value = serde_json::from_slice(&node(
		&oracle,
		&["dump", &text(&ran), "--today", "2026-11-22"],
	))
	.unwrap();
	let theirs: Vec<(String, Option<String>)> = ["near", "far"]
		.iter()
		.map(|id| {
			(
				id.to_string(),
				dump["computed"]["schedules"][id]["nextDate"]
					.as_str()
					.map(str::to_owned),
			)
		})
		.collect();
	assert_eq!(ours, theirs, "Actual's service agrees");
}

#[test]
fn a_date_range_rule_is_listed_runs_and_saves_as_actual_26_12_stores_it() {
	// v30: Actual 26.12 takes `isbetween` on a date, two full days in either
	// order with both ends counting (lc/server/rules/condition.ts:34-45,
	// 339-345). Before, Veritas took such a rule for one Actual drops.
	let choices = veritas_ffi::rule_choices().unwrap();
	let date_ops: Vec<(RuleConditionOp, veritas_ffi::RuleValueKind)> = choices
		.condition_fields
		.iter()
		.find(|choice| choice.field == RuleField::Date)
		.unwrap()
		.ops
		.iter()
		.map(|choice| (choice.op, choice.value))
		.collect();
	assert!(date_ops.contains(&(
		RuleConditionOp::IsBetween,
		veritas_ffi::RuleValueKind::DateRange
	)));

	let scratch = Scratch::new("date-range");
	let session = import(&scratch, &small_zip(), "veritas");
	see(&session, "2026-11-12");
	let range = RuleValue::DateRange {
		num1: "2026-11-10".to_owned(),
		num2: "2026-11-01".to_owned(),
	};
	let rule = create_rule(
		&session,
		draft(
			RuleConditionsOp::And,
			vec![condition(
				RuleField::Date,
				RuleConditionOp::IsBetween,
				range.clone(),
			)],
			vec![set(RuleField::Notes, words("early november"))],
		),
	);
	let listed = session
		.rules()
		.unwrap()
		.into_iter()
		.find(|sentence| sentence.id == rule)
		.unwrap();
	assert_eq!(listed.access, RuleAccess::Editable);
	assert!(listed.runs_in_veritas);
	assert_eq!(listed.conditions[0].value, range);

	for (id, date) in [
		("before", "2026-10-31"),
		("first", "2026-11-01"),
		("last", "2026-11-10"),
		("after", "2026-11-11"),
	] {
		perform(&session, spend(id, date, -1_000, None, Some("Shop"), None));
	}
	let notes: Vec<(String, Option<String>)> = scheduled_rows_all(&session)
		.into_iter()
		.filter(|row| ["before", "first", "last", "after"].contains(&row.id.as_str()))
		.map(|row| (row.id, row.notes))
		.collect();
	let early = |id: &str| (id.to_owned(), Some("early november".to_owned()));
	assert_eq!(
		notes,
		[
			("after".to_owned(), None),
			early("last"),
			early("first"),
			("before".to_owned(), None)
		]
	);
	session.close().unwrap();

	let stored: String = sqlite(&scratch, "veritas")
		.query_row(
			"SELECT conditions FROM rules WHERE id = ?",
			[&rule],
			|row| row.get(0),
		)
		.unwrap();
	assert_eq!(
		stored,
		r#"[{"op":"isbetween","field":"date","value":{"num1":"2026-11-10","num2":"2026-11-01"},"type":"date"}]"#
	);
}

#[test]
fn posting_a_bill_before_its_date_moves_it_on_or_ends_it() {
	// Actual 26.12's postTransactionForSchedule (lc/server/schedules/app.ts:
	// 624-635): a post before the next date pays that occurrence. Ending an
	// auto-post bill lets the service run again today, as updateSchedule does.
	let scratch = Scratch::new("post-early");
	let session = import(&scratch, &small_zip(), "veritas");
	see(&session, "2026-11-05");
	create(
		&session,
		"water",
		bill(
			"Water",
			CITY_POWER,
			BillAmount::Exact { amount: -4_000 },
			monthly("2026-11-20", None),
			None,
			false,
		),
	);
	create(
		&session,
		"permit",
		bill(
			"Parking permit",
			CITY_POWER,
			BillAmount::Exact { amount: -6_000 },
			BillDate::Once {
				date: "2026-11-25".to_owned(),
			},
			None,
			true,
		),
	);
	session.maintain("2026-11-05".to_owned()).unwrap();
	assert_eq!(last_run(&scratch, "veritas").as_deref(), Some("2026-11-05"));

	perform(
		&session,
		Command::PostBillNow {
			bill_id: "water".to_owned(),
			occurrence: waiting(&session, "water", "2026-11-05"),
			dated_today: false,
			showed: None,
		},
	);
	let water = bill_on(&session, "water", "2026-11-05");
	assert_eq!(water.next_date.as_deref(), Some("2026-12-20"));
	assert_eq!(water.last_paid_date.as_deref(), Some("2026-11-20"));

	perform(
		&session,
		Command::PostBillNow {
			bill_id: "permit".to_owned(),
			occurrence: waiting(&session, "permit", "2026-11-05"),
			dated_today: true,
			showed: None,
		},
	);
	let permit = bill_on(&session, "permit", "2026-11-05");
	assert_eq!(permit.status, BillStatus::Completed);
	assert_eq!(permit.last_paid_date.as_deref(), Some("2026-11-05"));
	assert_eq!(last_run(&scratch, "veritas"), None);

	// Ryan's ruling for #160: Paid before the next date moves the bill on at
	// once too, even dated inside the window where it counts anyway.
	perform(
		&session,
		Command::PayBill {
			payment: veritas_ffi::BillPayment {
				bill_id: "water".to_owned(),
				occurrence: waiting(&session, "water", "2026-11-05"),
				amount: -4_150,
				date: "2026-12-19".to_owned(),
				showed: None,
				rest: veritas_ffi::BillRest::ThatsAll,
				lines: None,
				sides: Vec::new(),
				budget_principal: false,
			},
		},
	);
	let water = bill_on(&session, "water", "2026-11-05");
	assert_eq!(water.next_date.as_deref(), Some("2027-01-20"));
	assert_eq!(water.last_paid_amount, Some(-4_150));
	session.close().unwrap();
}

#[test]
fn one_time_bills_that_have_run_and_ended_bills_are_listed_as_ended_but_paused_ones_are_not() {
	let scratch = Scratch::new("ended-group");
	let session = import(&scratch, &small_zip(), "veritas");
	see(&session, "2026-10-31");
	let once = |date: &str| BillDate::Once {
		date: date.to_owned(),
	};
	let amount = BillAmount::Exact { amount: -4_000 };
	create(
		&session,
		"ran",
		bill("Ran", ACME, amount, once("2026-11-10"), None, true),
	);
	create(
		&session,
		"ahead",
		bill("Ahead", ACME, amount, once("2026-12-20"), None, false),
	);
	create(
		&session,
		"rent",
		bill(
			"Rent",
			LANDLORD,
			amount,
			monthly("2026-11-01", None),
			None,
			false,
		),
	);
	let series = |id: &str, start: &str, end: BillRepeatEnd, auto_post: bool| {
		create(
			&session,
			id,
			bill(
				id,
				LANDLORD,
				amount,
				repeat(start, 1, BillFrequency::Monthly, None, end),
				None,
				auto_post,
			),
		);
	};
	series(
		"dated",
		"2026-09-10",
		BillRepeatEnd::OnDate {
			date: "2026-11-10".to_owned(),
		},
		true,
	);
	series(
		"counted",
		"2026-10-10",
		BillRepeatEnd::AfterOccurrences { count: 2 },
		true,
	);
	series(
		"lastdue",
		"2026-09-10",
		BillRepeatEnd::OnDate {
			date: "2026-11-10".to_owned(),
		},
		false,
	);
	series(
		"later",
		"2026-09-10",
		BillRepeatEnd::OnDate {
			date: "2027-12-10".to_owned(),
		},
		true,
	);
	series(
		"morecount",
		"2026-10-10",
		BillRepeatEnd::AfterOccurrences { count: 6 },
		true,
	);
	create(
		&session,
		"paused",
		bill(
			"Paused",
			LANDLORD,
			amount,
			monthly("2026-11-05", None),
			None,
			false,
		),
	);
	create(
		&session,
		"stopped",
		bill(
			"Stopped",
			LANDLORD,
			amount,
			monthly("2026-11-07", None),
			None,
			false,
		),
	);
	perform(
		&session,
		Command::PauseBill {
			bill_id: "paused".to_owned(),
		},
	);
	perform(
		&session,
		Command::EndBill {
			bill_id: "stopped".to_owned(),
		},
	);
	see(&session, "2026-11-13");
	session.maintain("2026-11-13".to_owned()).unwrap();

	let ended = |id: &str| bill_on(&session, id, "2026-11-13").is_ended;
	assert_eq!(
		bill_on(&session, "ran", "2026-11-13").state,
		BillState::Active,
		"Actual only completes a one-time bill on a later run"
	);
	assert!(ended("ran"), "a one-time bill that posted is done");
	assert!(
		ended("dated"),
		"a repeating bill whose end date has passed is done"
	);
	assert!(
		ended("counted"),
		"a repeating bill that used its last occurrence is done"
	);
	assert!(
		!ended("lastdue"),
		"the last occurrence is still unpaid, so the bill is not done"
	);
	assert!(!ended("later"), "an end date still ahead keeps it listed");
	assert!(
		!ended("morecount"),
		"occurrences still to come keep it listed"
	);
	assert!(ended("stopped"), "an ended bill is done");
	assert!(
		!ended("ahead"),
		"a one-time bill still ahead stays in the list"
	);
	assert!(!ended("rent"), "a repeating bill stays in the list");
	assert!(!ended("paused"), "a paused bill is not an ended one");
	assert_eq!(
		bill_on(&session, "paused", "2026-11-13").state,
		BillState::Paused
	);
	session.close().unwrap();
}

fn notes_of(dump: &Value, imported: &str) -> Value {
	rows(dump, "transactions")
		.iter()
		.find(|row| row["tombstone"] != 1 && row["imported_description"] == imported)
		.map_or(Value::Null, |row| row["notes"].clone())
}

#[test]
fn a_template_and_a_bills_extra_settings_are_edited_here_and_actual_runs_the_edits() {
	// v64 (grievance: "less reliance on Actual for editing rules"): a rule
	// with a template and a bill whose rule holds more than the bill's own
	// fields are edited in Veritas. Actual loads both edits, runs the edited
	// template on a new purchase, and finds the bill's payments with the
	// extra condition.
	let Some(oracle) = oracle() else { return };
	let scratch = Scratch::new("native-edits");
	let base = rules_base(&scratch, &oracle);
	let session = import(&scratch, &base, "veritas");
	see(&session, "2026-11-05");

	let template = session
		.rules()
		.unwrap()
		.into_iter()
		.find(|rule| rule.id == "actual-template")
		.unwrap();
	assert_eq!(template.access, RuleAccess::Editable);
	assert!(!template.runs_in_veritas);
	assert_eq!(
		template.actions[0].value,
		RuleValue::Template {
			template: "{{imported_payee}} via PayPal".to_owned()
		}
	);
	let edit = |text: &str| Command::EditRule {
		rule_id: "actual-template".to_owned(),
		draft: RuleDraft {
			stage: template.stage,
			conditions_op: template.conditions_op,
			conditions: template.conditions.clone(),
			actions: vec![RuleAction {
				value: RuleValue::Template {
					template: text.to_owned(),
				},
				..template.actions[0].clone()
			}],
		},
	};
	assert!(
		matches!(
			session.perform(edit("{{lookAlike imported_payee}}")),
			Err(FfiError::Invalid { .. })
		),
		"a helper Actual lacks would make Actual drop the rule"
	);
	perform(
		&session,
		edit("{{concat imported_payee \" paid by PayPal\"}}"),
	);

	create(
		&session,
		"rent",
		bill(
			"Rent",
			LANDLORD,
			BillAmount::Exact { amount: -165_000 },
			monthly("2026-12-01", None),
			Some(RENT),
			false,
		),
	);
	let rent = bill_on(&session, "rent", "2026-11-05");
	assert_eq!(rent.extras.as_ref().map(|e| e.conditions.len()), Some(0));
	assert!(rent.extras_editable);
	let extras = veritas_ffi::BillExtras {
		conditions: vec![condition(
			RuleField::ImportedPayee,
			RuleConditionOp::Contains,
			words("LANDLORD"),
		)],
		actions: vec![set(RuleField::Notes, words("monthly rent"))],
		conditions_op: RuleConditionsOp::And,
	};
	// bills.md BL-2 rules 2 and 5: each of the bill's own fields has one place.
	for (refused, message) in [
		(
			veritas_ffi::BillExtras {
				conditions: vec![condition(RuleField::Payee, RuleConditionOp::Is, id(ACME))],
				actions: Vec::new(),
				conditions_op: RuleConditionsOp::And,
			},
			"Set the bill's payee, account, amount and date with the bill's own fields.",
		),
		(
			veritas_ffi::BillExtras {
				conditions: Vec::new(),
				actions: vec![set(RuleField::Category, id(UTILITIES))],
				conditions_op: RuleConditionsOp::And,
			},
			"Set the bill's envelope with the bill's own field.",
		),
		(
			veritas_ffi::BillExtras {
				conditions: Vec::new(),
				actions: vec![set(RuleField::Amount, RuleValue::Amount { amount: -2_000 })],
				conditions_op: RuleConditionsOp::And,
			},
			"Set the bill's amount with the bill's own field.",
		),
	] {
		let refusal = session.perform(Command::EditBill {
			bill_id: "rent".to_owned(),
			bill: BillDraft {
				extras: Some(refused),
				..rent.draft.clone().unwrap()
			},
		});
		assert!(
			matches!(&refusal, Err(FfiError::Invalid { message: got }) if got == message),
			"{refusal:?}"
		);
	}
	perform(
		&session,
		Command::EditBill {
			bill_id: "rent".to_owned(),
			bill: BillDraft {
				extras: Some(extras.clone()),
				..rent.draft.clone().unwrap()
			},
		},
	);
	let rent = bill_on(&session, "rent", "2026-11-05");
	assert_eq!(rent.extras, Some(extras.clone()));
	assert!(rent.extras_editable);
	assert_eq!(
		rent.custom_parts,
		[
			veritas_ffi::BillCustomPart::ExtraConditions,
			veritas_ffi::BillCustomPart::ExtraActions
		]
	);
	// Editing the bill's own fields keeps the extras where they are.
	perform(
		&session,
		Command::EditBill {
			bill_id: "rent".to_owned(),
			bill: BillDraft {
				name: Some("Flat rent".to_owned()),
				..rent.draft.clone().unwrap()
			},
		},
	);
	assert_eq!(bill_on(&session, "rent", "2026-11-05").extras, Some(extras));
	let ours = scratch.join("native-edits.zip");
	export(&session, &ours);
	session.close().unwrap();

	let bill_rule = rows(&actual_reads(&oracle, &ours, "2026-11-05"), "schedules")
		.iter()
		.find(|row| row["id"] == "rent")
		.unwrap()["rule"]
		.as_str()
		.unwrap()
		.to_owned();
	let matches = actual_matches(&oracle, &ours, &["actual-template", &bill_rule], &scratch);
	assert!(
		matches.is_array() || matches.is_object(),
		"Actual loads both rules: {matches}"
	);

	let after = scratch.join("native-edits-after.zip");
	actual_apply(
		&oracle,
		&ours,
		json!([
			{"op": "addTransactions", "account": CHECKING, "transactions": [
				{"date": "2026-11-05", "amount": -1_299, "imported_payee": "PAYPAL *STORE"},
				{"date": "2026-12-01", "amount": -165_000, "payee": LANDLORD, "imported_payee": "LANDLORD LLC"}
			]}
		]),
		&after,
		"2026-11-05",
		21,
	);
	let theirs = actual_reads(&oracle, &after, "2026-11-05");
	assert_eq!(
		notes_of(&theirs, "PAYPAL *STORE"),
		json!("PAYPAL *STORE paid by PayPal")
	);
	assert_eq!(notes_of(&theirs, "LANDLORD LLC"), json!("monthly rent"));
}

#[test]
fn every_template_veritas_saves_is_one_actual_loads_and_runs() {
	// Actual compiles a template and runs it on an empty transaction when it
	// loads its rules, and drops a rule whose template throws (action.ts:67-77).
	let Some(oracle) = oracle() else { return };
	let scratch = Scratch::new("template-sweep");
	let base = rules_base(&scratch, &oracle);
	let candidates = [
		"{{imported_payee}}}",
		"{{else}}",
		"{{regex \"PAYPAL\" \"(\" \"\"}}",
		"{{fixed 1 101}}",
		"{{day \"not a date\"}}",
		"{{fixed amount 101}}",
		"{{fixed amount -1}}",
		"{{addDays \"not a date\" 3}}",
		"{{format \"not a date\" \"yyyy\"}}",
		"{{regex \"PAYPAL\" \"[\" \"\"}}",
		"{{regex imported_payee \"(\" \"\"}}",
		"{{replaceAll imported_payee \"/PAYPAL/i\" \"\"}}",
	];
	let mut dropped = Vec::new();
	for (n, candidate) in candidates.iter().enumerate() {
		let session = import(&scratch, &base, &format!("sweep-{n}"));
		see(&session, "2026-11-05");
		let template = session
			.rules()
			.unwrap()
			.into_iter()
			.find(|rule| rule.id == "actual-template")
			.unwrap();
		let saved = session.perform(Command::EditRule {
			rule_id: "actual-template".to_owned(),
			draft: RuleDraft {
				stage: template.stage,
				conditions_op: template.conditions_op,
				conditions: template.conditions.clone(),
				actions: vec![RuleAction {
					value: RuleValue::Template {
						template: (*candidate).to_owned(),
					},
					..template.actions[0].clone()
				}],
			},
		});
		if saved.is_err() {
			session.close().unwrap();
			continue;
		}
		let ours = scratch.join(&format!("sweep-{n}.zip"));
		export(&session, &ours);
		session.close().unwrap();
		let after = scratch.join(&format!("sweep-{n}-after.zip"));
		actual_apply(
			&oracle,
			&ours,
			json!([{"op": "addTransactions", "account": CHECKING, "transactions": [
				{"date": "2026-11-05", "amount": -1_299, "imported_payee": "PAYPAL *STORE", "notes": "seed"}
			]}]),
			&after,
			"2026-11-05",
			30 + n as u32,
		);
		let theirs = actual_reads(&oracle, &after, "2026-11-05");
		if notes_of(&theirs, "PAYPAL *STORE") == json!("seed") {
			dropped.push(*candidate);
		}
	}
	assert!(
		dropped.is_empty(),
		"Veritas saved these templates, and Actual drops the rule when it loads: {dropped:?}"
	);
}

#[test]
fn a_bill_whose_category_actuals_rule_editor_set_still_saves_from_the_bill_editor() {
	// Actual's rule editor stores an action it adds with options.splitIndex 0
	// (RuleEditor.tsx:1213), and "Edit as rule" is how Actual gives a schedule
	// a category. The bill editor sends the extras it shows with every save.
	let Some(oracle) = oracle() else { return };
	let scratch = Scratch::new("editor-category");
	let session = import(&scratch, &small_zip(), "setup");
	let ours = scratch.join("setup.zip");
	export(&session, &ours);
	session.close().unwrap();
	let scheduled = scratch.join("scheduled.zip");
	actual_apply(
		&oracle,
		&ours,
		json!([{"op": "createSchedule", "id": "gym", "name": "Gym", "payee": ACME, "account": CHECKING,
			"amount": -4_500, "amountOp": "is",
			"date": {"start": "2026-11-20", "frequency": "monthly", "interval": 1, "patterns": [],
				"skipWeekend": false, "weekendSolveMode": "after", "endMode": "never"}}]),
		&scheduled,
		"2026-11-05",
		1,
	);
	let dump = actual_reads(&oracle, &scheduled, "2026-11-05");
	let rule = rows(&dump, "schedules")
		.iter()
		.find(|row| row["id"] == "gym")
		.unwrap()["rule"]
		.as_str()
		.unwrap()
		.to_owned();
	let stored = rule_row(&dump, &rule);
	let conditions: Vec<Value> =
		serde_json::from_str::<Vec<Value>>(stored["conditions"].as_str().unwrap())
			.unwrap()
			.into_iter()
			.map(|mut condition| {
				let public = match condition["field"].as_str().unwrap() {
					"description" => "payee",
					"acct" => "account",
					other => other,
				}
				.to_owned();
				condition["field"] = json!(public);
				condition
			})
			.collect();
	let mut actions: Vec<Value> =
		serde_json::from_str(stored["actions"].as_str().unwrap()).unwrap();
	actions.push(
		json!({"op": "set", "field": "category", "value": UTILITIES, "type": "id",
		"options": {"splitIndex": 0}}),
	);
	let base = scratch.join("base.zip");
	actual_apply(
		&oracle,
		&scheduled,
		json!([{"op": "updateRule", "id": rule, "conditions": conditions, "actions": actions}]),
		&base,
		"2026-11-05",
		2,
	);

	let session = import(&scratch, &base, "veritas");
	see(&session, "2026-11-05");
	let gym = bill_on(&session, "gym", "2026-11-05");
	assert!(gym.extras_editable);
	let saved = session.perform(Command::EditBill {
		bill_id: "gym".to_owned(),
		bill: BillDraft {
			name: Some("Gym membership".to_owned()),
			extras: gym.extras.clone(),
			..gym.draft.clone().unwrap()
		},
	});
	assert!(
		saved.is_ok(),
		"the bill editor's save of a rename: {saved:?}"
	);
	assert_eq!(
		bill_on(&session, "gym", "2026-11-05").extras,
		gym.extras,
		"the category Actual set is kept"
	);
	assert_eq!(
		gym.draft.as_ref().unwrap().category_id.as_deref(),
		Some(UTILITIES),
		"the category field shows the category Actual's rule editor set"
	);

	// A save that sends no extras, as the editor does when they can't be
	// edited, keeps the category and its stored text.
	let saved = session.perform(Command::EditBill {
		bill_id: "gym".to_owned(),
		bill: BillDraft {
			name: Some("Gym and pool".to_owned()),
			extras: None,
			..bill_on(&session, "gym", "2026-11-05").draft.unwrap()
		},
	});
	assert!(saved.is_ok(), "{saved:?}");
	let kept = scratch.join("kept.zip");
	export(&session, &kept);
	session.close().unwrap();
	let dump = actual_reads(&oracle, &kept, "2026-11-05");
	let before = rule_row(&actual_reads(&oracle, &base, "2026-11-05"), &rule);
	let after = rule_row(&dump, &rule);
	assert_eq!(
		after["actions"], before["actions"],
		"the category action keeps the text Actual's rule editor wrote"
	);
	assert_eq!(
		after["conditions"], before["conditions"],
		"a rename leaves the date condition's stored text as Actual wrote it"
	);
}

#[test]
fn every_edge_template_veritas_takes_actual_loads_and_runs_on_a_transaction() {
	// The other side of the sweep above: the templates the check accepts at
	// its edges save, and Actual loads the rule and runs it on a real row.
	let Some(oracle) = oracle() else { return };
	let scratch = Scratch::new("template-edges");
	let base = rules_base(&scratch, &oracle);
	let candidates = [
		"{{fixed amount 100}}",
		"{{fixed amount 0}}",
		"{{regex imported_payee \"PAY(PAL)?\" \"x\"}}",
		"{{regex imported_payee \"/pay+?/gi\" \"x\"}}",
		"{{replace imported_payee \"(\" \"x\"}}",
		"{{replaceAll imported_payee \"/A/g\" \"x\"}}",
		"{{day date}} {{month today}}",
		"{{format date \"do 'of' MMMM\"}}",
		"{{addDays date 3}} {{subMonths today -2}} {{setDay date 1}}",
		"{{concat  notes ' ' 12}} {{debug cleared}} {{add balance -1.25}}",
		"{{regex amount \".*4+\" \"x\"}} {{subYears date -10000}} {{setDay today 31}}",
		"{{regex imported_payee \"/^(Inc|LLC)?[-A-Z0-9 ]+?$/im\" \"x\"}}",
		"{{format date \"EEEE, do MMMM yyyy HH:mm 'Q'Qo ''yy\"}}",
	];
	for (n, candidate) in candidates.iter().enumerate() {
		let session = import(&scratch, &base, &format!("edge-{n}"));
		see(&session, "2026-11-05");
		let template = session
			.rules()
			.unwrap()
			.into_iter()
			.find(|rule| rule.id == "actual-template")
			.unwrap();
		let saved = session.perform(Command::EditRule {
			rule_id: "actual-template".to_owned(),
			draft: RuleDraft {
				stage: template.stage,
				conditions_op: template.conditions_op,
				conditions: template.conditions.clone(),
				actions: vec![RuleAction {
					value: RuleValue::Template {
						template: (*candidate).to_owned(),
					},
					..template.actions[0].clone()
				}],
			},
		});
		assert!(saved.is_ok(), "{candidate}: {saved:?}");
		let ours = scratch.join(&format!("edge-{n}.zip"));
		export(&session, &ours);
		session.close().unwrap();
		let after = scratch.join(&format!("edge-{n}-after.zip"));
		actual_apply(
			&oracle,
			&ours,
			json!([{"op": "addTransactions", "account": CHECKING, "transactions": [
				{"date": "2026-11-05", "amount": -1_299, "imported_payee": "PAYPAL *STORE", "notes": "seed"}
			]}]),
			&after,
			"2026-11-05",
			60 + n as u32,
		);
		let theirs = actual_reads(&oracle, &after, "2026-11-05");
		assert_ne!(
			notes_of(&theirs, "PAYPAL *STORE"),
			json!("seed"),
			"{candidate}: Actual dropped the rule or didn't run it"
		);
	}
}

#[test]
fn a_template_veritas_saves_never_stops_actual_adding_the_rows_it_matches() {
	// Actual runs a template on `{}` when it loads the rule, and again on every
	// row the rule matches. A throw on the row isn't caught (action.ts:158-162),
	// so addTransactions, and with it an import or a bank sync, fails.
	let Some(oracle) = oracle() else { return };
	let scratch = Scratch::new("template-runs");
	let base = rules_base(&scratch, &oracle);
	let candidates = [
		"{{regex imported_payee \"^*\" \"\"}}",
		"{{regex imported_payee \"$+\" \"\"}}",
		"{{format date \"yyo\"}}",
		"{{format date \"MMo\"}}",
	];
	let mut breaks = Vec::new();
	for (n, candidate) in candidates.iter().enumerate() {
		let session = import(&scratch, &base, &format!("runs-{n}"));
		see(&session, "2026-11-05");
		let template = session
			.rules()
			.unwrap()
			.into_iter()
			.find(|rule| rule.id == "actual-template")
			.unwrap();
		let saved = session.perform(Command::EditRule {
			rule_id: "actual-template".to_owned(),
			draft: RuleDraft {
				stage: template.stage,
				conditions_op: template.conditions_op,
				conditions: template.conditions.clone(),
				actions: vec![RuleAction {
					value: RuleValue::Template {
						template: (*candidate).to_owned(),
					},
					..template.actions[0].clone()
				}],
			},
		});
		if saved.is_err() {
			session.close().unwrap();
			continue;
		}
		let ours = scratch.join(&format!("runs-{n}.zip"));
		export(&session, &ours);
		session.close().unwrap();
		let ops = scratch.join(&format!("runs-{n}.ops.json"));
		std::fs::write(
			&ops,
			json!({"version": 1, "ops": [{"op": "addTransactions", "account": CHECKING, "transactions": [
				{"date": "2026-11-05", "amount": -1_299, "imported_payee": "PAYPAL *STORE", "notes": "seed"}
			]}]})
			.to_string(),
		)
		.unwrap();
		let after = scratch.join(&format!("runs-{n}-after.zip"));
		let output = children::output(
			std::process::Command::new("node")
				.current_dir(&oracle)
				.arg("src/main.ts")
				.args([
					"apply",
					&text(&ours),
					&text(&ops),
					"--out",
					&text(&after),
					"--today",
					"2026-11-05",
					"--seed",
					&(50 + n).to_string(),
				]),
		)
		.expect("node runs");
		if !output.status.success() {
			let stderr = String::from_utf8_lossy(&output.stderr);
			breaks.push((
				*candidate,
				stderr.lines().next().unwrap_or_default().to_owned(),
			));
		}
	}
	assert!(
		breaks.is_empty(),
		"Veritas saved these, and Actual can't add a row they match: {breaks:#?}"
	);
}

/// Actual's verdict on a template: it authors a rule with it (createRule
/// runs the template on `{}` as loading does, action.ts:67-77), then adds a
/// matching row with a date, an amount and notes. The rule also clears the
/// row, so a rule Actual dropped leaves it uncleared.
#[derive(Debug, PartialEq)]
enum Verdict {
	Refused(String),
	ThrowsOnTheRow(String),
	Dropped,
	Ran(Value),
}

fn actual_runs(oracle: &Path, base: &Path, scratch: &Scratch, n: usize, template: &str) -> Verdict {
	let out = scratch.join(&format!("diff-{n}.zip"));
	let file = out.with_extension("ops.json");
	let ops = json!([
		{"op": "createRule", "id": format!("diff-{n}"), "conditions": [
			{"field": "imported_payee", "op": "contains", "value": "PROBE", "type": "string"}
		], "actions": [
			{"op": "set", "field": "cleared", "value": true, "type": "boolean"},
			{"op": "set", "field": "notes", "value": "", "type": "string", "options": {"template": template}}
		]},
		{"op": "addTransactions", "account": CHECKING, "transactions": [
			{"date": "2026-11-05", "amount": -123_456, "imported_payee": "PROBE Shop 42", "notes": "seed"}
		]}
	]);
	std::fs::write(&file, json!({"version": 1, "ops": ops}).to_string()).unwrap();
	let output = children::output(
		std::process::Command::new("node")
			.current_dir(oracle)
			.arg("src/main.ts")
			.args([
				"apply",
				&text(base),
				&text(&file),
				"--out",
				&text(&out),
				"--today",
				"2026-11-05",
				"--seed",
				&(40 + n).to_string(),
			]),
	)
	.expect("node runs");
	if !output.status.success() {
		let stderr = String::from_utf8_lossy(&output.stderr);
		let first = stderr.lines().next().unwrap_or_default().to_owned();
		return if stderr.contains("Op #1") {
			Verdict::ThrowsOnTheRow(first)
		} else {
			Verdict::Refused(first)
		};
	}
	let dump = actual_reads(oracle, &out, "2026-11-05");
	let row = rows(&dump, "transactions")
		.iter()
		.find(|row| row["tombstone"] != 1 && row["imported_description"] == "PROBE Shop 42")
		.unwrap()
		.clone();
	if row["cleared"] == json!(1) || row["cleared"] == json!(true) {
		Verdict::Ran(row["notes"].clone())
	} else {
		Verdict::Dropped
	}
}

#[test]
fn the_template_check_agrees_with_actual_both_ways() {
	let Some(oracle) = oracle() else { return };
	let scratch = Scratch::new("template-diff");
	let base = rules_base(&scratch, &oracle);
	// Real-world: Actual's docs (rule-templating.md and its screenshot) and
	// Actual's own tests (rules/index.test.ts, transaction-rules.test.ts).
	let real_world = [
		"{{replace imported_payee \" 12345\" \"\"}}",
		"{{div amount 100}}",
		"Hey {{notes}}! You just payed {{amount}}",
		"{{ floor (div (mul balance (div 7.99 100)) 12) }}",
		"{{notes}}",
		"Balance: {{balance}}, Amount: {{amount}}",
		"New balance: {{add balance amount}}",
		"{{debug notes}}",
		"well balanced",
		"{{fixed (div amount 100) 2}}",
		"{{regex imported_payee \"/^probe/i\" \"Probe\"}}",
		"{{replaceAll imported_payee \" \" \"-\"}}",
		"{{concat payee_name \" \" notes}}",
		"{{addMonths date 1}}",
		"{{subDays today 7}}",
		"{{setDay date 0}}",
		"{{format date \"MMMM yyyy\"}}",
		"{{format date \"do 'of' MMMM\"}}",
		"{{year date}}",
		"{{abs amount}}",
		"{{min amount 0}}",
		"{{#if notes}}{{notes}}{{else}}none{{/if}}",
		"{{!-- keep the shop --}}{{imported_payee}}",
		"{{{imported_payee}}}",
	];
	// Shapes built to slip past a checker: Actual throws on some on load, on
	// others when the rule runs on the row.
	let hostile = [
		"{{imported_payee}}}",
		"{{else}}",
		"{{regex \"PAYPAL\" \"(\" \"\"}}",
		"{{fixed 1 101}}",
		"{{day \"not a date\"}}",
		"{{regex imported_payee \"^*\" \"\"}}",
		"{{regex imported_payee \"$+\" \"\"}}",
		"{{regex imported_payee \"(?:)*x\" \"\"}}",
		"{{regex imported_payee \"[]\" \"\"}}",
		"{{regex imported_payee \"[^]\" \"\"}}",
		"{{regex imported_payee \"]\" \"\"}}",
		"{{regex imported_payee \"{\" \"\"}}",
		"{{regex imported_payee \"a{,3}\" \"\"}}",
		"{{regex imported_payee \"x{2,1}\" \"\"}}",
		"{{regex imported_payee \"[z-a]\" \"\"}}",
		"{{regex imported_payee \"a{2}{3}\" \"\"}}",
		"{{regex imported_payee \"a{1000000}\" \"\"}}",
		"{{regex imported_payee \"[[:alpha:]]\" \"\"}}",
		"{{regex imported_payee \"/a/u\" \"\"}}",
		"{{regex imported_payee \"/(?<shop>PROBE)/\" \"\"}}",
		"{{regex imported_payee \"/(?=P)/\" \"\"}}",
		"{{replaceAll imported_payee \"/P/y\" \"\"}}",
		"{{replace imported_payee \"/(/\" \"\"}}",
		"{{format date \"yyo\"}}",
		"{{format date \"MMo\"}}",
		"{{format date \"bad\"}}",
		"{{format date \"Q\"}}",
		"{{format date \"YYYY\"}}",
		"{{format date \"PPPPpppp\"}}",
		"{{addDays date \"3\"}}",
		"{{addDays date 1.5}}",
		"{{addYears date 10000}}",
		"{{setDay date 99999}}",
		"{{lookup this \"notes\"}}",
		"{{lookup notes 0}}",
		"{{lookup notes notes}}",
		"{{log notes}}",
		"{{log}}",
		"{{concat \"a\" 'b'}}",
		"{{this.notes}}",
		"{{notes.length}}",
		"{{1}}",
		"{{\"text\"}}",
		"{{undefined}}",
		"{{fixed amount 100.5}}",
		"{{fixed amount \"1e2\"}}",
		"{{fixed amount true}}",
		"{{fixed amount null}}",
		"{{fixed amount \"0x64\"}}",
		"{{fixed amount \"0x65\"}}",
		"{{fixed amount \" 101 \"}}",
		"{{mod amount 0}}",
		"{{div 1 0}}",
		"{{min}}",
		"\\\\{{notes}}",
		"{{notes}}text}}more",
	];
	let session = import(&scratch, &base, "veritas");
	see(&session, "2026-11-05");
	let template = session
		.rules()
		.unwrap()
		.into_iter()
		.find(|rule| rule.id == "actual-template")
		.unwrap();
	let mut escapes = Vec::new();
	let mut false_refusals = Vec::new();
	for (n, candidate) in real_world.iter().chain(hostile.iter()).enumerate() {
		let saved = session.perform(Command::EditRule {
			rule_id: "actual-template".to_owned(),
			draft: RuleDraft {
				stage: template.stage,
				conditions_op: template.conditions_op,
				conditions: template.conditions.clone(),
				actions: vec![RuleAction {
					value: RuleValue::Template {
						template: (*candidate).to_owned(),
					},
					..template.actions[0].clone()
				}],
			},
		});
		let veritas = match &saved {
			Ok(_) => "saves".to_owned(),
			Err(FfiError::Invalid { message }) => format!("refuses: {message}"),
			Err(other) => panic!("{candidate}: {other:?}"),
		};
		let actual = actual_runs(&oracle, &base, &scratch, n, candidate);
		let runs = matches!(actual, Verdict::Ran(_));
		eprintln!("{candidate:<50} Veritas {veritas}; Actual {actual:?}");
		match (saved.is_ok(), runs) {
			(true, false) => escapes.push((*candidate, actual)),
			(false, true) if n < real_world.len() => false_refusals.push(*candidate),
			_ => {}
		}
	}
	session.close().unwrap();
	assert!(
		escapes.is_empty(),
		"Veritas saves these, and Actual drops or can't run them: {escapes:?}"
	);
	eprintln!("real-world templates Actual runs that Veritas refuses: {false_refusals:?}");
}

#[test]
fn a_stored_template_veritas_cant_check_still_lets_its_rule_be_edited() {
	// Actual's own test template, with subexpressions. Editing the rule's
	// condition must save and keep the template byte for byte.
	let Some(oracle) = oracle() else { return };
	let scratch = Scratch::new("subexpression");
	let base = rules_base(&scratch, &oracle);
	let authored = scratch.join("authored.zip");
	actual_apply(
		&oracle,
		&base,
		json!([{"op": "createRule", "id": "interest", "conditions": [
			{"field": "imported_payee", "op": "contains", "value": "INTEREST", "type": "string"}
		], "actions": [
			{"op": "set", "field": "notes", "value": "", "type": "string",
			 "options": {"template": "{{ floor (div (mul balance (div 7.99 100)) 12) }}"}}
		]}]),
		&authored,
		"2026-11-05",
		3,
	);
	let original = actual_reads(&oracle, &authored, "2026-11-05");
	let session = import(&scratch, &authored, "veritas");
	see(&session, "2026-11-05");
	let rule = session
		.rules()
		.unwrap()
		.into_iter()
		.find(|rule| rule.id == "interest")
		.unwrap();
	eprintln!("access {:?}, actions {:?}", rule.access, rule.actions);
	let saved = session.perform(Command::EditRule {
		rule_id: "interest".to_owned(),
		draft: RuleDraft {
			stage: rule.stage,
			conditions_op: rule.conditions_op,
			conditions: vec![condition(
				RuleField::ImportedPayee,
				RuleConditionOp::Contains,
				words("MONTHLY INTEREST"),
			)],
			actions: rule.actions.clone(),
		},
	});
	if rule.access == RuleAccess::Editable {
		assert!(
			saved.is_ok(),
			"an editable rule saves a condition edit: {saved:?}"
		);
	}
	let ours = scratch.join("ours.zip");
	export(&session, &ours);
	session.close().unwrap();
	let theirs = actual_reads(&oracle, &ours, "2026-11-05");
	assert_eq!(
		rule_row(&theirs, "interest")["actions"],
		rule_row(&original, "interest")["actions"],
		"the template is kept byte for byte"
	);
}

#[test]
fn a_template_veritas_saves_is_one_actual_can_author_and_run() {
	// Handlebars' lexer reads `true`, `false`, `null` and `undefined` as
	// literals even after a dot, so `notes.true` is a parse error. It splits
	// on JavaScript's whitespace, which has no U+0085. `toFixed` reads its
	// digits with `Number`, which trims U+FEFF and has no 64-bit limit. And
	// Handlebars' `lookup` takes its options object from the third argument.
	let Some(oracle) = oracle() else { return };
	let scratch = Scratch::new("template-author");
	let base = rules_base(&scratch, &oracle);
	let candidates = [
		"{{notes.true}}",
		"{{date.false}}",
		"{{concat notes.null}}",
		"{{notes.undefined}}",
		"{{concat\u{0085}\"x\"}}",
		"{{fixed amount \"\u{FEFF}101\"}}",
		"{{fixed amount \"0x10000000000000000\"}}",
		"{{lookup \"abc\" 0 1}}",
		"{{lookup notes 0 1}}",
	];
	let session = import(&scratch, &base, "veritas");
	see(&session, "2026-11-05");
	let template = session
		.rules()
		.unwrap()
		.into_iter()
		.find(|rule| rule.id == "actual-template")
		.unwrap();
	let mut breaks = Vec::new();
	for (n, candidate) in candidates.iter().enumerate() {
		let saved = session.perform(Command::EditRule {
			rule_id: "actual-template".to_owned(),
			draft: RuleDraft {
				stage: template.stage,
				conditions_op: template.conditions_op,
				conditions: template.conditions.clone(),
				actions: vec![RuleAction {
					value: RuleValue::Template {
						template: (*candidate).to_owned(),
					},
					..template.actions[0].clone()
				}],
			},
		});
		if saved.is_err() {
			continue;
		}
		let actual = actual_runs(&oracle, &base, &scratch, 200 + n, candidate);
		if !matches!(actual, Verdict::Ran(_)) {
			breaks.push((*candidate, actual));
		}
	}
	session.close().unwrap();
	assert!(
		breaks.is_empty(),
		"Veritas saved these, and Actual can't author or run them: {breaks:#?}"
	);
}

/// splitmix64, so each seed gives the same candidates on every machine.
struct FuzzRandom(u64);

impl FuzzRandom {
	fn next(&mut self) -> u64 {
		self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
		let mut z = self.0;
		z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
		z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
		z ^ (z >> 31)
	}

	fn below(&mut self, bound: usize) -> usize {
		(self.next() % bound as u64) as usize
	}

	fn pick<'a, T>(&mut self, items: &'a [T]) -> &'a T {
		&items[self.below(items.len())]
	}

	fn chance(&mut self, percent: usize) -> bool {
		self.below(100) < percent
	}
}

fn fuzz_regex_atom(random: &mut FuzzRandom, depth: usize) -> String {
	match random.below(if depth > 2 { 6 } else { 9 }) {
		0 | 1 => random
			.pick(&[
				"a", "P", "Z", "z", "0", "9", "_", " ", "-", "/", ":", "é", "😀", "=", "!", "<",
				">", ",", "#", "&", "~", "'",
			])
			.to_string(),
		2 => ".".to_owned(),
		3 => random.pick(&["^", "$"]).to_string(),
		4 | 5 => {
			let mut class = String::from("[");
			if random.chance(30) {
				class.push('^');
			}
			for _ in 0..1 + random.below(3) {
				class.push_str(random.pick(&[
					"a",
					"Z",
					"0",
					"a-z",
					"A-Z",
					"0-9",
					"-",
					"^",
					"$",
					".",
					"(",
					")",
					"|",
					"*",
					"+",
					"?",
					"/",
					"é",
					"A-^",
					"!-#",
					"z-a",
					"]",
					"[",
					"&",
					"~",
					"-a",
					"a-",
					"\u{00FF}-\u{0100}",
				]));
			}
			if !random.chance(5) {
				class.push(']');
			}
			class
		}
		_ => {
			let open = random
				.pick(&["(", "(?:", "(?=", "(?!", "(?<n>", "(?<=", "("])
				.to_string();
			let mut group = open;
			group.push_str(&fuzz_regex(random, depth + 1));
			if !random.chance(5) {
				group.push(')');
			}
			group
		}
	}
}

fn fuzz_regex(random: &mut FuzzRandom, depth: usize) -> String {
	let mut pattern = String::new();
	let branches = if random.chance(25) {
		2 + random.below(2)
	} else {
		1
	};
	for branch in 0..branches {
		if branch > 0 {
			pattern.push('|');
		}
		for _ in 0..random.below(5) {
			pattern.push_str(&fuzz_regex_atom(random, depth));
			if random.chance(35) {
				pattern.push_str(random.pick(&[
					"*", "+", "?", "*?", "+?", "??", "**", "*+", "?*", "{2}", "{1,}", "{,2}",
				]));
			}
		}
	}
	pattern
}

fn fuzz_regex_template(random: &mut FuzzRandom) -> String {
	let pattern = if random.chance(15) {
		(0..1 + random.below(6))
			.map(|_| {
				*random.pick(&[
					"^", "$", "*", "+", "?", "(", ")", "[", "]", "|", ".", "-", "a", "/", "{", "}",
				])
			})
			.collect()
	} else {
		fuzz_regex(random, 0)
	};
	let helper = *random.pick(&["regex", "regex", "replace", "replaceAll"]);
	let slashed = helper != "regex" || random.chance(50);
	let text = if slashed {
		let flags: String = ["g", "i", "m", "u", "y", "s", "d", "g"]
			.iter()
			.filter(|_| random.chance(25))
			.copied()
			.collect();
		format!("/{pattern}/{flags}")
	} else {
		pattern
	};
	let quote = if text.contains('"') { '\'' } else { '"' };
	let replacement = random.pick(&["", "$1", "$&", "$<n>", "$$", "x", "$'", "$`"]);
	let value = random.pick(&[
		"imported_payee",
		"notes",
		"amount",
		"payee_name",
		"date",
		"this",
	]);
	format!("{{{{{helper} {value} {quote}{text}{quote} \"{replacement}\"}}}}")
}

fn fuzz_date_format(random: &mut FuzzRandom) -> String {
	const LETTERS: &str = "GyYRuQqMLwIdDEeciabBhHKkmsSXxOztTPpfgjlnorvACFJNUVWZ";
	let letters: Vec<char> = LETTERS.chars().collect();
	let mut format = String::new();
	for _ in 0..1 + random.below(5) {
		match random.below(10) {
			0..=5 => {
				let letter = *random.pick(&letters);
				let longest = if random.chance(80) { 4 } else { 7 };
				let run = 1 + random.below(longest);
				format.extend(std::iter::repeat_n(letter, run));
				if random.chance(15) {
					format.push('o');
				}
			}
			6 => format
				.push_str(random.pick(&[" ", "-", "/", ":", ".", ", ", "0", "12", "_", "é", "😀"])),
			7 => format
				.push_str(random.pick(&["'", "''", "'of'", "'x", "'''", "'it''s'", "''''", "'o'"])),
			8 => format.push('o'),
			_ => format.push_str(random.pick(&[
				"do", "Mo", "yo", "Qo", "Do", "Eo", "ao", "So", "oo", "yyo", "MMo",
			])),
		}
	}
	format
}

fn fuzz_date_template(random: &mut FuzzRandom) -> String {
	let format = fuzz_date_format(random);
	let quote = if format.contains('"') { '\'' } else { '"' };
	let day = random.pick(&["date", "today", "date"]);
	format!("{{{{format {day} {quote}{format}{quote}}}}}")
}

const FUZZ_ARGS: &[&str] = &[
	"date",
	"today",
	"amount",
	"notes",
	"imported_payee",
	"payee_name",
	"this",
	"this.notes",
	"notes.length",
	"notes.true",
	"notes.false",
	"notes.null",
	"notes.undefined",
	"date.true",
	"balance",
	"cleared",
	"subtransactions",
	"true.notes",
	"null",
	"undefined",
	"true",
	"false",
	"0",
	"-0",
	"1",
	"2",
	"-1",
	"100",
	"101",
	"1.5",
	"10000",
	"-10000",
	"10001",
	"\"\"",
	"\"x\"",
	"\"0x65\"",
	"\"0x64\"",
	"\"\u{FEFF}101\"",
	"\"\u{FEFF}0x65\"",
	"\"0x10000000000000000\"",
	"\"0b11111111111111111111111111111111111111111111111111111111111111111\"",
	"\"0o7777777777777777777777777\"",
	"\"1e2\"",
	"\"1e3\"",
	"\" 101\"",
	"\"\u{0085}101\"",
	"\"\u{3000}101\"",
	"\"Infinity\"",
	"\"-Infinity\"",
	"\"-0x65\"",
	"\"abc\"",
	"'q'",
	"\"yyyy\"",
	"\"/a/g\"",
	"\"^*\"",
];

fn fuzz_structural_template(random: &mut FuzzRandom) -> String {
	const HELPERS: &[&str] = &[
		"regex",
		"replace",
		"replaceAll",
		"add",
		"sub",
		"div",
		"mul",
		"mod",
		"floor",
		"ceil",
		"round",
		"abs",
		"min",
		"max",
		"fixed",
		"day",
		"month",
		"year",
		"format",
		"addDays",
		"subDays",
		"addMonths",
		"subMonths",
		"addWeeks",
		"subWeeks",
		"addYears",
		"subYears",
		"setDay",
		"debug",
		"concat",
		"lookup",
		"log",
		"fixed",
		"lookup",
		"lookup",
		"fixed",
	];
	let separator = |random: &mut FuzzRandom| -> &'static str {
		if random.chance(8) {
			random.pick(&[
				"\u{0085}", "\t", "\u{00A0}", "\u{3000}", "\u{FEFF}", "\u{2028}", "\n", "  ",
			])
		} else {
			" "
		}
	};
	let mut body = String::new();
	if random.chance(15) {
		body.push_str(random.pick(&FUZZ_ARGS[..17]));
	} else {
		body.push_str(random.pick(HELPERS));
		for _ in 0..random.below(5) {
			body.push_str(separator(random));
			body.push_str(random.pick(FUZZ_ARGS));
		}
	}
	let pad = |random: &mut FuzzRandom| -> &'static str {
		if random.chance(10) {
			random.pick(&[" ", "\u{0085}", "\u{FEFF}", "\t"])
		} else {
			""
		}
	};
	let (lead, trail) = (pad(random), pad(random));
	let prefix = if random.chance(20) {
		*random.pick(&["x", "}", "{", "\\", "}}", "{ {"])
	} else {
		""
	};
	let suffix = if random.chance(20) {
		*random.pick(&["x", "}", "{", "\\", "}}", " }"])
	} else {
		""
	};
	format!("{prefix}{{{{{lead}{body}{trail}}}}}{suffix}")
}

/// Authors every candidate in Actual as a rule of its own that sets each
/// field Veritas saves a template or formula on (notes, imported payee and
/// payee name) with it as `options.{option}`, and then clears the row, matching one row by its imported payee. Adds the
/// rows one op at a time and finds each again by its imported id, which no
/// template touches; an uncleared row means Actual dropped the rule. A
/// failing op names the candidate that broke, which is set aside before the
/// batch runs again. Returns what broke.
fn fuzz_batch(
	oracle: &Path,
	base: &Path,
	scratch: &Scratch,
	label: &str,
	candidates: &[String],
	option: &str,
) -> Vec<(String, String)> {
	let mut live: Vec<usize> = (0..candidates.len()).collect();
	let mut broken = Vec::new();
	for attempt in 0..120 {
		let payee = |k: usize| format!("FZQ{k:05}");
		let mut ops = Vec::new();
		for &k in &live {
			let template = |field: &str| json!({"op": "set", "field": field, "value": "", "type": "string", "options": {option: candidates[k]}});
			ops.push(
				json!({"op": "createRule", "id": format!("fz-{k}"), "conditions": [
					{"field": "imported_payee", "op": "is", "value": payee(k), "type": "string"}
				], "actions": [
					template("notes"),
					template("payee_name"),
					template("imported_payee"),
					{"op": "set", "field": "cleared", "value": true, "type": "boolean"}
				]}),
			);
		}
		for &k in &live {
			ops.push(json!({"op": "addTransactions", "account": CHECKING, "transactions": [
				{"date": "2026-11-05", "amount": -123_456, "imported_payee": payee(k), "imported_id": payee(k), "notes": "seed note"}
			]}));
		}
		let file = scratch.join(&format!("{label}-{attempt}.ops.json"));
		let out = scratch.join(&format!("{label}-{attempt}.zip"));
		std::fs::write(&file, json!({"version": 1, "ops": ops}).to_string()).unwrap();
		let output = children::output_within(
			std::process::Command::new("node")
				.current_dir(oracle)
				.args(["src/main.ts", "apply"])
				.args([
					&text(base),
					&text(&file),
					"--out",
					&text(&out),
					"--today",
					"2026-11-05",
					"--seed",
					&(7_000 + attempt).to_string(),
				]),
			std::time::Duration::from_secs(900),
		)
		.expect("node runs");
		let _ = std::fs::remove_file(&file);
		let Some(output) = output else {
			panic!("the oracle took over 900 s on {label}")
		};
		if output.status.success() {
			let dump = actual_reads(oracle, &out, "2026-11-05");
			let _ = std::fs::remove_file(&out);
			for &k in &live {
				let row = rows(&dump, "transactions")
					.iter()
					.find(|row| row["tombstone"] != 1 && row["financial_id"] == json!(payee(k)))
					.unwrap_or_else(|| panic!("no row for {:?}", candidates[k]));
				if !(row["cleared"] == json!(1) || row["cleared"] == json!(true)) {
					broken.push((candidates[k].clone(), "dropped".to_owned()));
				}
			}
			return broken;
		}
		let stderr = String::from_utf8_lossy(&output.stderr).into_owned();
		let op = stderr
			.split("Op #")
			.nth(1)
			.and_then(|rest| rest.split(|ch: char| !ch.is_ascii_digit()).next())
			.and_then(|digits| digits.parse::<usize>().ok())
			.unwrap_or_else(|| panic!("the oracle failed without naming an op: {stderr}"));
		let first = stderr
			.lines()
			.find(|line| line.contains("Op #"))
			.unwrap_or_default()
			.to_owned();
		let k = if op < live.len() {
			live[op]
		} else {
			live[op - live.len()]
		};
		eprintln!("BROKE {:?}: {first}", candidates[k]);
		broken.push((candidates[k].clone(), first));
		live.retain(|&other| other != k);
	}
	panic!("{label}: more than 120 candidates broke; stopped");
}

#[test]
fn no_fuzzed_template_veritas_saves_breaks_actual() {
	let Some(oracle) = oracle() else { return };
	let scratch = Scratch::new("template-fuzz");
	let base = rules_base(&scratch, &oracle);
	let seed: u64 = std::env::var("VERITAS_FUZZ_SEED")
		.ok()
		.and_then(|s| s.parse().ok())
		.unwrap_or(239);
	let count: usize = std::env::var("VERITAS_FUZZ_COUNT")
		.ok()
		.and_then(|s| s.parse().ok())
		.unwrap_or(10_000)
		.min(20_000);
	let mut random = FuzzRandom(seed);
	let mut candidates: Vec<String> = [
		"{{lookup notes 0 1}}",
		"{{lookup \"abc\" 0 1}}",
		"{{lookup this \"notes\" \"x\"}}",
		"{{notes.true}}",
		"{{notes.null}}",
		"{{notes.undefined}}",
		"{{date.false}}",
		"{{concat notes.true}}",
		"{{fixed amount \"\u{FEFF}101\"}}",
		"{{fixed amount \"0x10000000000000000\"}}",
		"{{fixed amount \"0b11111111111111111111111111111111111111111111111111111111111111111\"}}",
		"{{fixed amount \"0o7777777777777777777777777\"}}",
		"{{concat\u{0085}\"x\"}}",
		"{{concat\u{0085}'x'}}",
		"{{regex imported_payee \"(^)*\" \"\"}}",
		"{{regex imported_payee \"(?:$)+\" \"\"}}",
		"{{regex imported_payee \"[--]\" \"\"}}",
		"{{regex imported_payee \".*.*.*.*.*.*x\" \"\"}}",
		"{{true.notes}}",
		"{{format date \"''''yo\"}}",
	]
	.iter()
	.map(|candidate| (*candidate).to_owned())
	.collect();
	for n in 0..count {
		candidates.push(match n % 4 {
			0 | 1 => fuzz_regex_template(&mut random),
			2 => fuzz_date_template(&mut random),
			_ => fuzz_structural_template(&mut random),
		});
	}
	candidates.sort();
	candidates.dedup();

	let session = import(&scratch, &base, "veritas");
	see(&session, "2026-11-05");
	let template = session
		.rules()
		.unwrap()
		.into_iter()
		.find(|rule| rule.id == "actual-template")
		.unwrap();
	let mut saved = Vec::new();
	for candidate in &candidates {
		let result = session.perform(Command::EditRule {
			rule_id: "actual-template".to_owned(),
			draft: RuleDraft {
				stage: template.stage,
				conditions_op: template.conditions_op,
				conditions: template.conditions.clone(),
				actions: vec![RuleAction {
					value: RuleValue::Template {
						template: candidate.clone(),
					},
					..template.actions[0].clone()
				}],
			},
		});
		match result {
			Ok(_) => saved.push(candidate.clone()),
			Err(FfiError::Invalid { .. }) => {}
			Err(other) => panic!("{candidate:?}: {other:?}"),
		}
	}
	session.close().unwrap();
	eprintln!(
		"seed {seed}: {} candidates, Veritas saved {}",
		candidates.len(),
		saved.len()
	);
	let mut broken = Vec::new();
	for (chunk, batch) in saved.chunks(300).enumerate() {
		broken.extend(fuzz_batch(
			&oracle,
			&base,
			&scratch,
			&format!("fuzz-{chunk}"),
			batch,
			"template",
		));
	}
	assert!(
		broken.is_empty(),
		"Veritas saved these, and Actual can't author or run them: {broken:#?}"
	);
}

/// Saves `template` on the "actual-template" rule, setting `field`, exports,
/// and lets Actual add a row that rule matches. `Err` is Actual's error,
/// `Ok` the row's notes and date.
fn exported_rule_runs(
	oracle: &Path,
	base: &Path,
	scratch: &Scratch,
	name: &str,
	field: RuleField,
	template: &str,
) -> Option<Result<(Value, Value), String>> {
	let session = import(scratch, base, name);
	see(&session, "2026-11-05");
	let rule = session
		.rules()
		.unwrap()
		.into_iter()
		.find(|rule| rule.id == "actual-template")
		.unwrap();
	let saved = session.perform(Command::EditRule {
		rule_id: "actual-template".to_owned(),
		draft: RuleDraft {
			stage: rule.stage,
			conditions_op: rule.conditions_op,
			conditions: rule.conditions.clone(),
			actions: vec![RuleAction {
				field: Some(field),
				value: RuleValue::Template {
					template: template.to_owned(),
				},
				..rule.actions[0].clone()
			}],
		},
	});
	if saved.is_err() {
		session.close().unwrap();
		return None;
	}
	let ours = scratch.join(&format!("{name}.zip"));
	export(&session, &ours);
	session.close().unwrap();
	let ops = scratch.join(&format!("{name}.ops.json"));
	std::fs::write(
		&ops,
		json!({"version": 1, "ops": [{"op": "addTransactions", "account": CHECKING, "transactions": [
			{"date": "2026-11-05", "amount": -1_299, "imported_payee": "PAYPAL *STORE", "notes": "seed"}
		]}]})
		.to_string(),
	)
	.unwrap();
	let after = scratch.join(&format!("{name}-after.zip"));
	let output = children::output(
		std::process::Command::new("node")
			.current_dir(oracle)
			.arg("src/main.ts")
			.args([
				"apply",
				&text(&ours),
				&text(&ops),
				"--out",
				&text(&after),
				"--today",
				"2026-11-05",
				"--seed",
				"91",
			]),
	)
	.expect("node runs");
	if !output.status.success() {
		let stderr = String::from_utf8_lossy(&output.stderr);
		return Some(Err(stderr
			.lines()
			.find(|line| line.contains("Op #"))
			.unwrap_or_default()
			.to_owned()));
	}
	let dump = actual_reads(oracle, &after, "2026-11-05");
	let row = rows(&dump, "transactions")
		.iter()
		.find(|row| row["tombstone"] != 1 && row["imported_description"] == "PAYPAL *STORE")
		.unwrap()
		.clone();
	Some(Ok((row["notes"].clone(), row["date"].clone())))
}

#[test]
fn a_template_with_a_nul_is_refused_or_runs_in_actual() {
	// Handlebars' lexer reads plain text as `[^\x00]`, so a NUL anywhere in a
	// template is "Lexical error ... Unrecognized text" when Actual compiles
	// it, and Actual drops the rule when it loads it.
	let Some(oracle) = oracle() else { return };
	let scratch = Scratch::new("template-nul");
	let base = rules_base(&scratch, &oracle);
	let mut dropped = Vec::new();
	for (n, template) in ["Shop\u{0}", "{{imported_payee}}\u{0}"].iter().enumerate() {
		let outcome = exported_rule_runs(
			&oracle,
			&base,
			&scratch,
			&format!("nul-{n}"),
			RuleField::Notes,
			template,
		);
		if let Some(Ok((notes, _))) = &outcome
			&& *notes == json!("seed")
		{
			dropped.push(*template);
		}
	}
	assert!(
		dropped.is_empty(),
		"Veritas saved these, and Actual dropped the rule: {dropped:?}"
	);
}

#[test]
fn a_template_on_the_amount_field_veritas_saves_lets_actual_add_the_row() {
	// action.ts stores `parseFloat` of the output as the amount, with no
	// rounding (the formula path calls amountToInteger; the template path
	// doesn't), and Actual's database layer throws "Can't convert to integer"
	// for a fraction. So addTransactions, and with it an import or a bank
	// sync, fails on every row the rule matches.
	let Some(oracle) = oracle() else { return };
	let scratch = Scratch::new("template-amount-field");
	let base = rules_base(&scratch, &oracle);
	let mut breaks = Vec::new();
	for (n, template) in ["{{div amount 2}}", "{{mul amount 1.1}}", "{{amount}}.5"]
		.iter()
		.enumerate()
	{
		let outcome = exported_rule_runs(
			&oracle,
			&base,
			&scratch,
			&format!("amount-{n}"),
			RuleField::Amount,
			template,
		);
		if let Some(Err(error)) = outcome {
			breaks.push((*template, error));
		}
	}
	assert!(
		breaks.is_empty(),
		"Veritas saved these on the amount, and Actual can't add a row they match: {breaks:#?}"
	);
}

#[test]
fn a_template_on_the_date_field_veritas_saves_lets_actual_add_the_row() {
	// action.ts turns a date template's output into a Date and back; a date
	// before 1995-01-01 or with a five-digit year then fails Actual's
	// database layer ("Invalid date", schema-helpers.ts:25-31), and
	// addTransactions fails with it.
	let Some(oracle) = oracle() else { return };
	let scratch = Scratch::new("template-date-assert");
	let base = rules_base(&scratch, &oracle);
	let mut breaks = Vec::new();
	for (n, template) in [
		"{{subYears date 40}}",
		"{{addYears date 8000}}",
		"{{day date}}",
	]
	.iter()
	.enumerate()
	{
		let outcome = exported_rule_runs(
			&oracle,
			&base,
			&scratch,
			&format!("date-assert-{n}"),
			RuleField::Date,
			template,
		);
		if let Some(Err(error)) = outcome {
			breaks.push((*template, error));
		}
	}
	assert!(
		breaks.is_empty(),
		"Veritas saved these on the date, and Actual can't add a row they match: {breaks:#?}"
	);
}

const STRUCTURE_HEADS: &[&str] = &[
	"regex",
	"replace",
	"replaceAll",
	"add",
	"sub",
	"div",
	"mul",
	"mod",
	"floor",
	"ceil",
	"round",
	"abs",
	"min",
	"max",
	"fixed",
	"day",
	"month",
	"year",
	"format",
	"addDays",
	"subDays",
	"addMonths",
	"subMonths",
	"addWeeks",
	"subWeeks",
	"addYears",
	"subYears",
	"setDay",
	"debug",
	"concat",
	"concat",
	"concat",
	"today",
	"date",
	"amount",
	"balance",
	"account",
	"payee",
	"payee_name",
	"imported_payee",
	"notes",
	"cleared",
	"reconciled",
	"imported_id",
	"is_child",
	"is_parent",
	"parent_id",
	"schedule",
	"starting_balance_flag",
	"transfer_id",
	"Notes",
	"notes_",
	"lookup",
	"log",
	"if",
	"each",
	"with",
	"unless",
	"else",
	"this",
	"constructor",
	"__proto__",
	"toString",
	"valueOf",
	"hasOwnProperty",
	"helperMissing",
	"blockHelperMissing",
	"true",
	"null",
	"undefined",
	"1",
	"\"x\"",
];

const STRUCTURE_ARGS: &[&str] = &[
	"today",
	"date",
	"amount",
	"balance",
	"account",
	"payee",
	"payee_name",
	"imported_payee",
	"notes",
	"cleared",
	"reconciled",
	"imported_id",
	"is_child",
	"is_parent",
	"parent_id",
	"schedule",
	"starting_balance_flag",
	"transfer_id",
	"0",
	"-0",
	"00",
	"007",
	"1",
	"-1",
	"2",
	"100",
	"0100",
	"101",
	"10000",
	"-10000",
	"010000",
	"10001",
	"1.0",
	"0.5",
	"-0.0",
	"99999999999999999999",
	"1.5",
	"2.9",
	"\"\"",
	"''",
	"\" \"",
	"\"a'b\"",
	"'a\"b'",
	"\"😀\"",
	"\"\u{0}\"",
	"\"\u{200B}\"",
	"\"\u{FFFE}\"",
	"\"\u{7F}\"",
	"\"=\"",
	"\"a b\"",
	"'yyyy-MM-dd'",
	"\"/a/g\"",
	"\"/A/gi\"",
	"\"a|b\"",
	"\"MMMM do\"",
	"\"\u{2028}\"",
	"\"\t\"",
	"\"x\"",
	"'x'",
	"\"-\"",
	"\" 12345\"",
	"\"/^fzq/i\"",
	"\"^F\"",
	"\"Q\"",
	"\"do 'of' MMMM\"",
	"\"''\"",
	"\"'\"",
	"'\"'",
];

fn structure_space(random: &mut FuzzRandom) -> &'static str {
	if random.chance(85) {
		random.pick(&[" ", " ", " ", "\t", "  ", " \t "])
	} else {
		random.pick(&[
			"\u{0085}", "\u{00A0}", "\u{3000}", "\u{FEFF}", "\u{2028}", "\n", "\r", "\u{0}",
			"\u{B}", "\u{C}", "\u{200B}", "\u{1680}", "\u{180E}",
		])
	}
}

fn structure_text(random: &mut FuzzRandom) -> &'static str {
	if random.chance(60) {
		""
	} else {
		random.pick(&[
			"x", "Shop ", "}", "}}", "{", "\\", "\u{0}", "a\u{0}b", "\r\n", "\n", "\u{2028}", "é",
			"😀", "\t", "\u{FEFF}", "\u{7F}", "\u{1}", "{ {", "} }", "\\\\", "{}", "@", "#",
		])
	}
}

fn structure_mustache(random: &mut FuzzRandom) -> String {
	let open = if random.chance(92) {
		"{{"
	} else {
		*random.pick(&[
			"{{~", "{{{", "{{!", "{{#", "{{&", "{{>", "{{^", "{{/", "{{*",
		])
	};
	let close = if random.chance(94) {
		"}}"
	} else {
		*random.pick(&["~}}", "}}}", "} }"])
	};
	let mut body = String::new();
	if random.chance(30) {
		body.push_str(structure_space(random));
	}
	body.push_str(random.pick(STRUCTURE_HEADS));
	for _ in 0..random.below(5) {
		body.push_str(structure_space(random));
		body.push_str(random.pick(STRUCTURE_ARGS));
	}
	if random.chance(30) {
		body.push_str(structure_space(random));
	}
	format!("{open}{body}{close}")
}

fn structure_structure_template(random: &mut FuzzRandom) -> String {
	if random.chance(8) {
		const SOUP: &[&str] = &[
			"{{", "}}", "{", "}", " ", "\t", "notes", "concat", "\"", "'", "\\", "\u{0}", "~", "!",
			"#", "/", "^", "&", ">", "else", ".", "..", "@root", "=", "(", ")", "|", "1", "-", "x",
		];
		return (0..1 + random.below(9))
			.map(|_| *random.pick(SOUP))
			.collect();
	}
	let mut template = String::new();
	for _ in 0..1 + random.below(3) {
		template.push_str(structure_text(random));
		template.push_str(&structure_mustache(random));
	}
	template.push_str(structure_text(random));
	template
}

#[test]
fn no_structural_template_veritas_saves_breaks_actual_on_any_field_it_fills() {
	let Some(oracle) = oracle() else { return };
	let scratch = Scratch::new("structure-fuzz");
	let base = rules_base(&scratch, &oracle);
	let seed: u64 = std::env::var("VERITAS_FUZZ_SEED")
		.ok()
		.and_then(|s| s.parse().ok())
		.unwrap_or(4_239);
	let count: usize = std::env::var("VERITAS_FUZZ_COUNT")
		.ok()
		.and_then(|s| s.parse().ok())
		.unwrap_or(2_000)
		.min(60_000);
	let mut random = FuzzRandom(seed);
	let mut candidates: Vec<String> = [
		"a\u{0}b",
		"{{notes}}\u{0}",
		"\u{0}",
		"{{concat \"a\" notes}}\u{0}",
		"Shop {{imported_payee}}",
	]
	.iter()
	.map(|candidate| (*candidate).to_owned())
	.collect();
	for _ in 0..count {
		candidates.push(structure_structure_template(&mut random));
	}
	candidates.sort();
	candidates.dedup();
	let session = import(&scratch, &base, "veritas");
	see(&session, "2026-11-05");
	let template = session
		.rules()
		.unwrap()
		.into_iter()
		.find(|rule| rule.id == "actual-template")
		.unwrap();
	let mut saved = Vec::new();
	for candidate in &candidates {
		let result = session.perform(Command::EditRule {
			rule_id: "actual-template".to_owned(),
			draft: RuleDraft {
				stage: template.stage,
				conditions_op: template.conditions_op,
				conditions: template.conditions.clone(),
				actions: vec![RuleAction {
					value: RuleValue::Template {
						template: candidate.clone(),
					},
					..template.actions[0].clone()
				}],
			},
		});
		match result {
			Ok(_) => saved.push(candidate.clone()),
			Err(FfiError::Invalid { .. }) => {}
			Err(other) => panic!("{candidate:?}: {other:?}"),
		}
	}
	session.close().unwrap();
	eprintln!(
		"seed {seed}: {} candidates, Veritas saved {}",
		candidates.len(),
		saved.len()
	);
	let mut broken = Vec::new();
	for (chunk, batch) in saved.chunks(300).enumerate() {
		broken.extend(fuzz_batch(
			&oracle,
			&base,
			&scratch,
			&format!("structure-{chunk}"),
			batch,
			"template",
		));
	}
	assert!(
		broken.is_empty(),
		"Veritas saved these, and Actual can't author or run them: {broken:#?}"
	);
}

/// Authors a rule with `actions` in Actual, matching one row by its imported
/// payee, and adds that row. `Err` is Actual's error, `Ok` the row.
fn actual_adds_with(
	oracle: &Path,
	base: &Path,
	scratch: &Scratch,
	n: usize,
	actions: Value,
) -> Result<Value, String> {
	let out = scratch.join(&format!("formula-{n}.zip"));
	let file = out.with_extension("ops.json");
	let ops = json!([
		{"op": "createRule", "id": format!("formula-{n}"), "conditions": [
			{"field": "imported_payee", "op": "is", "value": "FORMULA PROBE", "type": "string"}
		], "actions": actions},
		{"op": "addTransactions", "account": CHECKING, "transactions": [
			{"date": "2026-11-05", "amount": -123_456, "imported_payee": "FORMULA PROBE", "notes": "seed"}
		]}
	]);
	std::fs::write(&file, json!({"version": 1, "ops": ops}).to_string()).unwrap();
	let output = children::output(
		std::process::Command::new("node")
			.current_dir(oracle)
			.arg("src/main.ts")
			.args([
				"apply",
				&text(base),
				&text(&file),
				"--out",
				&text(&out),
				"--today",
				"2026-11-05",
				"--seed",
				&(300 + n).to_string(),
			]),
	)
	.expect("node runs");
	if !output.status.success() {
		let stderr = String::from_utf8_lossy(&output.stderr);
		return Err(stderr
			.lines()
			.find(|line| line.contains("Op #"))
			.unwrap_or_default()
			.to_owned());
	}
	let dump = actual_reads(oracle, &out, "2026-11-05");
	Ok(rows(&dump, "transactions")
		.iter()
		.find(|row| {
			row["tombstone"] != 1
				&& row["imported_description"] == "FORMULA PROBE"
				&& row["is_child"] != 1
		})
		.unwrap()
		.clone())
}

#[test]
fn a_formula_on_an_amount_or_a_date_can_stop_actual_adding_the_row_so_veritas_saves_none_there() {
	// action.ts rounds a formula's amount and records an error, leaving the
	// field, for a result that isn't a number (an overflow such as =1E+307
	// is one). But text parseFloat reads as Infinity, or a date before 1995,
	// reaches Actual's database layer, which throws (schema-helpers.ts:25-50),
	// and the add fails with it.
	let Some(oracle) = oracle() else { return };
	let scratch = Scratch::new("formula-fields");
	let base = rules_base(&scratch, &oracle);
	let set = |field: &str, kind: &str, formula: &str| json!({"op": "set", "field": field, "value": null, "type": kind, "options": {"formula": formula}});
	let split = |formula: &str| {
		json!([
			{"op": "set-split-amount", "value": null, "type": "number", "options": {"method": "formula", "splitIndex": 1, "formula": formula}},
			{"op": "set-split-amount", "value": null, "type": "number", "options": {"method": "remainder", "splitIndex": 2}}
		])
	};
	let rounded = actual_adds_with(
		&oracle,
		&base,
		&scratch,
		0,
		json!([set("amount", "number", "=amount/3")]),
	);
	assert_eq!(
		rounded.map(|row| row["amount"].clone()),
		Ok(json!(-41_152)),
		"a fraction is rounded"
	);
	let kept = actual_adds_with(
		&oracle,
		&base,
		&scratch,
		1,
		json!([set("amount", "number", "=\"abc\"")]),
	);
	assert_eq!(
		kept.map(|row| row["amount"].clone()),
		Ok(json!(-123_456)),
		"a non-number leaves the amount"
	);
	for (n, actions) in [
		(2, json!([set("amount", "number", "=\"Infinity\"")])),
		(3, split("=\"Infinity\"")),
		(4, json!([set("date", "date", "=\"1990-01-01\"")])),
	] {
		let outcome = actual_adds_with(&oracle, &base, &scratch, n, actions.clone());
		assert!(
			outcome.is_err(),
			"Actual added the row with {actions}: {outcome:?}"
		);
	}

	let authored = scratch.join("formula-authored.zip");
	actual_apply(
		&oracle,
		&base,
		json!([{"op": "createRule", "id": "doubled", "conditions": [
			{"field": "imported_payee", "op": "contains", "value": "DOUBLE", "type": "string"}
		], "actions": [set("amount", "number", "=amount*2")]}]),
		&authored,
		"2026-11-05",
		5,
	);
	let session = import(&scratch, &authored, "veritas");
	see(&session, "2026-11-05");
	let rule = session
		.rules()
		.unwrap()
		.into_iter()
		.find(|rule| rule.id == "doubled")
		.unwrap();
	let edited = session.perform(Command::EditRule {
		rule_id: "doubled".to_owned(),
		draft: RuleDraft {
			stage: rule.stage,
			conditions_op: rule.conditions_op,
			conditions: rule.conditions.clone(),
			actions: vec![RuleAction {
				value: RuleValue::Formula {
					formula: "=amount*3".to_owned(),
				},
				..rule.actions[0].clone()
			}],
		},
	});
	assert!(
		matches!(edited, Err(FfiError::Invalid { .. })),
		"{edited:?}"
	);
	let kept = session.perform(Command::EditRule {
		rule_id: "doubled".to_owned(),
		draft: RuleDraft {
			stage: rule.stage,
			conditions_op: rule.conditions_op,
			conditions: vec![condition(
				RuleField::ImportedPayee,
				RuleConditionOp::Contains,
				words("DOUBLED"),
			)],
			actions: rule.actions.clone(),
		},
	});
	assert!(
		kept.is_ok(),
		"an edit that keeps the stored formula saves: {kept:?}"
	);
	session.close().unwrap();
}

#[test]
fn a_date_veritas_saves_on_a_bill_or_rule_never_stops_actual_loading_or_adding() {
	// condition.ts:53-73: with `>`, `>=`, `<` or `<=`, Actual asserts an exact
	// day, so a month there makes the rule invalid and Actual drops it when it
	// loads; with_bill_extras doesn't run the `support()` check edit_rule runs
	// (sentence.rs:1035). schema-helpers.ts:25-31: a date before 1995-01-01
	// fails Actual's database, and addTransactions with it.
	let Some(oracle) = oracle() else { return };
	let scratch = Scratch::new("bill-dates");
	let cases = [
		(
			"control: extra condition date > 2026-10-01",
			veritas_ffi::BillExtras {
				conditions: vec![condition(
					RuleField::Date,
					RuleConditionOp::Gt,
					RuleValue::Date {
						date: "2026-10-01".to_owned(),
					},
				)],
				actions: Vec::new(),
				conditions_op: RuleConditionsOp::And,
			},
		),
		(
			"extra condition date > 2026-10",
			veritas_ffi::BillExtras {
				conditions: vec![condition(
					RuleField::Date,
					RuleConditionOp::Gt,
					RuleValue::Date {
						date: "2026-10".to_owned(),
					},
				)],
				actions: Vec::new(),
				conditions_op: RuleConditionsOp::And,
			},
		),
		(
			"extra action set date 1990-01-01",
			veritas_ffi::BillExtras {
				conditions: Vec::new(),
				actions: vec![set(
					RuleField::Date,
					RuleValue::Date {
						date: "1990-01-01".to_owned(),
					},
				)],
				conditions_op: RuleConditionsOp::And,
			},
		),
	];
	let mut problems = Vec::new();
	for (n, (label, extras)) in cases.into_iter().enumerate() {
		let session = import(&scratch, &small_zip(), &format!("bill-{n}"));
		see(&session, "2026-11-05");
		create(
			&session,
			"rent",
			bill(
				"Rent",
				LANDLORD,
				BillAmount::Exact { amount: -165_000 },
				monthly("2026-12-01", None),
				Some(RENT),
				false,
			),
		);
		let rent = bill_on(&session, "rent", "2026-11-05");
		let saved = session.perform(Command::EditBill {
			bill_id: "rent".to_owned(),
			bill: BillDraft {
				extras: Some(extras),
				..rent.draft.clone().unwrap()
			},
		});
		assert!(
			!(label.starts_with("control") && saved.is_err()),
			"{label} must save: {saved:?}"
		);
		if saved.is_err() {
			session.close().unwrap();
			continue;
		}
		let ours = scratch.join(&format!("bill-{n}.zip"));
		export(&session, &ours);
		session.close().unwrap();
		let ops = scratch.join(&format!("bill-{n}.ops.json"));
		std::fs::write(
			&ops,
			json!({"version": 1, "ops": [{"op": "addTransactions", "account": CHECKING, "transactions": [
				{"date": "2026-12-01", "amount": -165_000, "payee": LANDLORD, "imported_payee": "LANDLORD DEC"}
			]}]})
			.to_string(),
		)
		.unwrap();
		let after = scratch.join(&format!("bill-{n}-after.zip"));
		let output = children::output(
			std::process::Command::new("node")
				.current_dir(&oracle)
				.arg("src/main.ts")
				.args([
					"apply",
					&text(&ours),
					&text(&ops),
					"--out",
					&text(&after),
					"--today",
					"2026-12-01",
					"--seed",
					&(120 + n).to_string(),
				]),
		)
		.expect("node runs");
		if !output.status.success() {
			let stderr = String::from_utf8_lossy(&output.stderr);
			problems.push(format!(
				"{label}: {}",
				stderr
					.lines()
					.find(|line| line.contains("Op #"))
					.unwrap_or_default()
			));
			continue;
		}
		let dump = actual_reads(&oracle, &after, "2026-12-01");
		let payment = rows(&dump, "transactions")
			.iter()
			.find(|row| row["tombstone"] != 1 && row["imported_description"] == "LANDLORD DEC")
			.unwrap()
			.clone();
		if payment["schedule"] != json!("rent") {
			problems.push(format!(
				"{label}: Actual dropped the bill's rule, so the payment isn't linked"
			));
		}
	}
	assert!(
		!problems
			.iter()
			.any(|problem| problem.starts_with("control")),
		"the control links: {problems:#?}"
	);
	assert!(
		problems.is_empty(),
		"Veritas saved these bills, and Actual can't use them: {problems:#?}"
	);
}

const FORMULA_FUNCTIONS: &[&str] = &[
	"SUM",
	"CONCATENATE",
	"CONCAT",
	"TEXT",
	"LEFT",
	"RIGHT",
	"MID",
	"LEN",
	"UPPER",
	"LOWER",
	"PROPER",
	"TRIM",
	"SUBSTITUTE",
	"REPLACE",
	"FIND",
	"SEARCH",
	"IF",
	"IFERROR",
	"ISBLANK",
	"VALUE",
	"ROUND",
	"ABS",
	"DATE",
	"YEAR",
	"MONTH",
	"DAY",
	"TODAY",
	"NOW",
	"REPT",
	"CHAR",
	"UNICHAR",
	"CODE",
	"EXACT",
	"AND",
	"OR",
	"NOT",
	"SEQUENCE",
	"INDIRECT",
	"OFFSET",
	"BALANCE_OF",
	"NOPE",
	"MAX",
	"MIN",
	"POWER",
	"MOD",
	"INT",
	"FIXED",
	"DOLLAR",
	"T",
	"N",
	"ROWS",
	"XOR",
];

const FORMULA_ATOMS: &[&str] = &[
	"amount",
	"notes",
	"payee_name",
	"imported_payee",
	"date",
	"today",
	"account_name",
	"category_name",
	"balance",
	"cleared",
	"payee",
	"account",
	"category",
	"parent_amount",
	"parent_notes",
	"0",
	"1",
	"-1",
	"2.5",
	"1E+307",
	"1E+308",
	"9.99E+307",
	"100",
	"1000000",
	"\"\"",
	"\"x\"",
	"\"😀\"",
	"\"a\"\"b\"",
	"\"=1+1\"",
	"\"Infinity\"",
	"\"NaN\"",
	"\"2026-11-05\"",
	"TRUE",
	"FALSE",
	"A1",
	"B2",
	"A1:A3",
	"Sheet1!A1",
	"#REF!",
	"#N/A",
	"{1,2}",
	"\"\u{0}\"",
	"\"\u{2028}\"",
	"(1/0)",
	"-amount",
];

fn formula_formula_expression(random: &mut FuzzRandom, depth: usize) -> String {
	match random.below(if depth > 2 { 3 } else { 7 }) {
		0..=2 => random.pick(FORMULA_ATOMS).to_string(),
		3 | 4 => {
			let function = random.pick(FORMULA_FUNCTIONS);
			let arguments: Vec<String> = (0..random.below(4))
				.map(|_| formula_formula_expression(random, depth + 1))
				.collect();
			let separator = if random.chance(90) { "," } else { ";" };
			let close = if random.chance(96) { ")" } else { "" };
			format!("{function}({}{close}", arguments.join(separator))
		}
		_ => {
			let left = formula_formula_expression(random, depth + 1);
			let right = formula_formula_expression(random, depth + 1);
			let operator =
				random.pick(&["&", "+", "-", "*", "/", "^", "=", "<>", "<", ">=", " ", "%"]);
			format!("{left}{operator}{right}")
		}
	}
}

fn formula_formula(random: &mut FuzzRandom) -> String {
	let lead = if random.chance(93) {
		"="
	} else {
		*random.pick(&["", "==", " =", "+", "'=", "\u{FEFF}="])
	};
	let tail = if random.chance(92) {
		""
	} else {
		*random.pick(&[")", "(", "\"", " ", "\n", "\u{0}", ",", "&"])
	};
	format!("{lead}{}{tail}", formula_formula_expression(random, 0))
}

#[test]
fn no_fuzzed_formula_veritas_saves_breaks_actual_on_any_field_it_fills() {
	let Some(oracle) = oracle() else { return };
	let scratch = Scratch::new("formula-fuzz");
	let base = rules_base(&scratch, &oracle);
	let seed: u64 = std::env::var("VERITAS_FUZZ_SEED")
		.ok()
		.and_then(|s| s.parse().ok())
		.unwrap_or(5_239);
	let count: usize = std::env::var("VERITAS_FUZZ_COUNT")
		.ok()
		.and_then(|s| s.parse().ok())
		.unwrap_or(300)
		.min(60_000);
	let mut random = FuzzRandom(seed);
	let mut candidates: Vec<String> = [
		"=REPT(\"x\",1000000)",
		"=SEQUENCE(1000)",
		"=1/0",
		"=",
		"=NOPE(1)",
		"=\"Infinity\"",
		"=TEXT(date,\"yyyy\")&\" \"&imported_payee",
	]
	.iter()
	.map(|candidate| (*candidate).to_owned())
	.collect();
	for _ in 0..count {
		candidates.push(formula_formula(&mut random));
	}
	candidates.sort();
	candidates.dedup();
	let session = import(&scratch, &base, "veritas");
	see(&session, "2026-11-05");
	let rule = session
		.rules()
		.unwrap()
		.into_iter()
		.find(|rule| rule.id == "actual-template")
		.unwrap();
	let mut saved = Vec::new();
	for candidate in &candidates {
		let result = session.perform(Command::EditRule {
			rule_id: "actual-template".to_owned(),
			draft: RuleDraft {
				stage: rule.stage,
				conditions_op: rule.conditions_op,
				conditions: rule.conditions.clone(),
				actions: vec![RuleAction {
					value: RuleValue::Formula {
						formula: candidate.clone(),
					},
					..rule.actions[0].clone()
				}],
			},
		});
		match result {
			Ok(_) => saved.push(candidate.clone()),
			Err(FfiError::Invalid { .. }) => {}
			Err(other) => panic!("{candidate:?}: {other:?}"),
		}
	}
	session.close().unwrap();
	eprintln!(
		"seed {seed}: {} formulas, Veritas saved {}",
		candidates.len(),
		saved.len()
	);
	let mut broken = Vec::new();
	for (chunk, batch) in saved.chunks(300).enumerate() {
		broken.extend(fuzz_batch(
			&oracle,
			&base,
			&scratch,
			&format!("formula-{chunk}"),
			batch,
			"formula",
		));
	}
	assert!(
		broken.is_empty(),
		"Veritas saved these formulas, and Actual can't author or run them: {broken:#?}"
	);
}

const FUZZ_DAYS: &[&str] = &[
	"2026-11-05",
	"1995-01-01",
	"1994-12-31",
	"1990-01-01",
	"0026-11-20",
	"2099-12-31",
	"2100-01-01",
	"9999-12-31",
	"2026-10",
	"2026",
	"2026-02-30",
	"10000-01-01",
	"",
];

fn fuzz_rule_value(
	random: &mut FuzzRandom,
	kind: veritas_ffi::RuleValueKind,
	field: RuleField,
	group: &str,
) -> RuleValue {
	use veritas_ffi::RuleValueKind as K;
	const KINDS: [K; 12] = [
		K::Id,
		K::Ids,
		K::Text,
		K::Texts,
		K::Amount,
		K::AmountRange,
		K::Date,
		K::DateMonthOrYear,
		K::DateRange,
		K::Bool,
		K::Percent,
		K::Nothing,
	];
	const AMOUNTS: &[i64] = &[
		0,
		-1,
		1,
		5_000,
		-165_000,
		i64::MAX,
		i64::MIN,
		9_007_199_254_740_993,
	];
	let kind = if random.chance(5) {
		*random.pick(&KINDS)
	} else {
		kind
	};
	if random.chance(75) {
		return sample(kind, field, group);
	}
	let day = |random: &mut FuzzRandom| random.pick(FUZZ_DAYS).to_string();
	let entity = |random: &mut FuzzRandom| {
		random
			.pick(&[
				LANDLORD, CHECKING, RENT, UTILITIES, ACME, group, "missing", "",
			])
			.to_string()
	};
	match kind {
		K::Id => RuleValue::Id {
			id: (!random.chance(10)).then(|| entity(random)),
		},
		K::Ids => RuleValue::Ids {
			ids: (0..random.below(3)).map(|_| entity(random)).collect(),
		},
		K::Text => words(random.pick(&[
			"",
			" ",
			"rent",
			"a\u{0}b",
			"日本",
			"\u{2028}",
			"{{notes}}",
			"=1+1",
		])),
		K::Texts => RuleValue::Texts {
			texts: (0..random.below(3))
				.map(|_| random.pick(&["", "rent", "x"]).to_string())
				.collect(),
		},
		K::Amount => RuleValue::Amount {
			amount: *random.pick(AMOUNTS),
		},
		K::AmountRange => RuleValue::AmountRange {
			num1: *random.pick(AMOUNTS),
			num2: *random.pick(AMOUNTS),
		},
		K::Date => RuleValue::Date { date: day(random) },
		K::DateMonthOrYear => match random.below(3) {
			0 => RuleValue::Month {
				month: random
					.pick(&["2026-11", "1990-01", "2026-13", "0026-01", ""])
					.to_string(),
			},
			1 => RuleValue::Year {
				year: *random.pick(&[2026, 1994, 1995, 2099, 2100, 9999, 10_000, 0]),
			},
			_ => RuleValue::Date { date: day(random) },
		},
		K::DateRange => RuleValue::DateRange {
			num1: day(random),
			num2: day(random),
		},
		K::Bool => RuleValue::Bool {
			value: random.chance(50),
		},
		K::Percent => RuleValue::Percent {
			percent: *random.pick(&[0.0, 50.0, 100.0, 150.0, -1.0, f64::NAN, 33.333]),
		},
		K::Nothing => RuleValue::Nothing,
	}
}

fn fuzz_conditions(
	random: &mut FuzzRandom,
	choices: &veritas_ffi::RuleChoices,
	group: &str,
	most: usize,
) -> Vec<RuleCondition> {
	(0..random.below(most + 1))
		.map(|_| {
			let choice = random.pick(&choices.condition_fields);
			let op = random.pick(&choice.ops);
			condition(
				choice.field,
				op.op,
				fuzz_rule_value(random, op.value, choice.field, group),
			)
		})
		.collect()
}

fn fuzz_actions(
	random: &mut FuzzRandom,
	choices: &veritas_ffi::RuleChoices,
	group: &str,
) -> Vec<RuleAction> {
	let mut actions = Vec::new();
	for _ in 0..random.below(4) {
		if random.chance(25) {
			let op = random.pick(&choices.action_ops);
			let Some(kind) = op.value else { continue };
			if op.op == RuleActionOp::DeleteTransaction {
				continue;
			}
			actions.push(RuleAction {
				op: op.op,
				field: None,
				value: fuzz_rule_value(random, kind, RuleField::Notes, group),
				split_index: 0,
			});
		} else {
			let field = random.pick(&choices.action_fields);
			actions.push(set(
				field.field,
				fuzz_rule_value(random, field.value, field.field, group),
			));
		}
	}
	if random.chance(15) {
		for line in 1..=1 + random.below(2) as u32 {
			let kind = *random.pick(&choices.split_amounts);
			actions.push(RuleAction {
				op: RuleActionOp::SetSplitAmount,
				field: None,
				value: fuzz_rule_value(random, kind, RuleField::Amount, group),
				split_index: line,
			});
			if random.chance(50) {
				let field = random.pick(&choices.split_line_fields);
				actions.push(RuleAction {
					op: RuleActionOp::Set,
					field: Some(field.field),
					value: fuzz_rule_value(random, field.value, field.field, group),
					split_index: line,
				});
			}
		}
	}
	actions
}

/// One save through Veritas's real paths.
#[derive(Clone, Debug)]
enum RulePlan {
	Create(RuleDraft),
	CreateThenEdit(RuleDraft, RuleDraft),
	BillWithExtras(BillDate, veritas_ffi::BillExtras),
	BillThenExtras(BillDate, veritas_ffi::BillExtras),
}

/// `FUZZ_DAYS` and the days a bill's schedule turns on: Sundays at the 1995
/// edge, so a weekend move can cross it, and a 1992 start.
const BILL_DAYS: &[&str] = &[
	"1992-01-15",
	"1994-11-01",
	"1994-12-25",
	"1995-01-08",
	"2026-11-01",
	"2099-12-27",
];

/// Half the bills fall due on the day their payment is added. The rest take
/// a schedule of every kind the bill editor offers, with days from
/// `FUZZ_DAYS` and `BILL_DAYS`.
fn fuzz_bill_date(random: &mut FuzzRandom) -> BillDate {
	let day = |random: &mut FuzzRandom| {
		if random.chance(50) {
			random.pick(FUZZ_DAYS).to_string()
		} else {
			random.pick(BILL_DAYS).to_string()
		}
	};
	if random.chance(50) {
		return monthly("2026-12-01", None);
	}
	if random.chance(20) {
		return BillDate::Once { date: day(random) };
	}
	let frequency = *random.pick(&[
		BillFrequency::Daily,
		BillFrequency::Weekly,
		BillFrequency::Monthly,
		BillFrequency::Yearly,
	]);
	let mut patterns = Vec::new();
	if frequency == BillFrequency::Monthly && random.chance(30) {
		for _ in 0..1 + random.below(2) {
			patterns.push(if random.chance(50) {
				veritas_ffi::BillRepeatPattern::Day {
					day: *random.pick(&[1, 15, 31, -1]),
				}
			} else {
				veritas_ffi::BillRepeatPattern::Weekday {
					weekday: *random.pick(&[
						veritas_ffi::BillWeekday::Sunday,
						veritas_ffi::BillWeekday::Friday,
					]),
					nth: *random.pick(&[1, 5, -1]),
				}
			});
		}
	}
	BillDate::Repeat {
		repeat: BillRepeat {
			start: day(random),
			interval: *random.pick(&[1, 1, 2, 3, 12]),
			frequency,
			patterns,
			weekend: *random.pick(&[
				None,
				Some(BillWeekend::FridayBefore),
				Some(BillWeekend::MondayAfter),
			]),
			end: match random.below(3) {
				0 => BillRepeatEnd::Never,
				1 => BillRepeatEnd::AfterOccurrences {
					count: *random.pick(&[1, 2, 5, 12, 500]),
				},
				_ => BillRepeatEnd::OnDate { date: day(random) },
			},
		},
	}
}

fn fuzz_rule_draft(
	random: &mut FuzzRandom,
	choices: &veritas_ffi::RuleChoices,
	group: &str,
	k: usize,
) -> RuleDraft {
	let mut conditions = vec![condition(
		RuleField::ImportedPayee,
		RuleConditionOp::Is,
		words(&format!("FZR{k:04}")),
	)];
	conditions.extend(fuzz_conditions(random, choices, group, 2));
	draft(
		RuleConditionsOp::Or,
		conditions,
		fuzz_actions(random, choices, group),
	)
}

/// One plan per save path that must save, numbered from `first`, so the fuzz
/// can't pass by refusing everything.
fn control_plans(first: usize) -> Vec<(usize, RulePlan)> {
	let notes = |k: usize, text: &str| {
		draft(
			RuleConditionsOp::Or,
			vec![condition(
				RuleField::ImportedPayee,
				RuleConditionOp::Is,
				words(&format!("FZR{k:04}")),
			)],
			vec![set(RuleField::Notes, words(text))],
		)
	};
	let extras = veritas_ffi::BillExtras {
		conditions: Vec::new(),
		actions: vec![set(RuleField::Notes, words("control"))],
		conditions_op: RuleConditionsOp::And,
	};
	let k = |n: usize| first + n;
	vec![
		(k(0), RulePlan::Create(notes(k(0), "control"))),
		(
			k(1),
			RulePlan::CreateThenEdit(notes(k(1), "control"), notes(k(1), "edited")),
		),
		(
			k(2),
			RulePlan::BillWithExtras(monthly("2026-12-01", None), extras.clone()),
		),
		(
			k(3),
			RulePlan::BillThenExtras(
				repeat(
					"1992-01-15",
					1,
					BillFrequency::Monthly,
					Some(BillWeekend::FridayBefore),
					BillRepeatEnd::Never,
				),
				extras,
			),
		),
	]
}

/// Rule plan `k` matches the row whose imported payee is `FZR{k}`: its
/// conditions are joined with "or" and one of them is that payee. Bill `k`
/// matches the landlord's payment of its own amount, on 2026-12-01 unless it
/// drew its own dates. Half the
/// bills get a date condition, since a month or year there is easy to get
/// wrong.
fn fuzz_rule_plan(
	random: &mut FuzzRandom,
	choices: &veritas_ffi::RuleChoices,
	group: &str,
	k: usize,
) -> RulePlan {
	match random.below(10) {
		0..=4 => RulePlan::Create(fuzz_rule_draft(random, choices, group, k)),
		5 | 6 => {
			let first = fuzz_rule_draft(random, choices, group, k);
			RulePlan::CreateThenEdit(first, fuzz_rule_draft(random, choices, group, k))
		}
		_ => {
			let mut conditions = fuzz_conditions(random, choices, group, 2);
			if random.chance(50) {
				let date = choices
					.condition_fields
					.iter()
					.find(|choice| choice.field == RuleField::Date)
					.unwrap();
				let op = random.pick(&date.ops);
				conditions.push(condition(
					RuleField::Date,
					op.op,
					fuzz_rule_value(random, op.value, RuleField::Date, group),
				));
			}
			let extras = veritas_ffi::BillExtras {
				conditions,
				actions: fuzz_actions(random, choices, group),
				conditions_op: RuleConditionsOp::And,
			};
			let date = fuzz_bill_date(random);
			if random.chance(50) {
				RulePlan::BillWithExtras(date, extras)
			} else {
				RulePlan::BillThenExtras(date, extras)
			}
		}
	}
}

/// Saves each plan through Veritas in a fresh copy of the small budget and
/// exports it, before Veritas's daily run as a bill made after that day's run
/// reaches Actual. Returns the zip; for each plan that saved, its index, what
/// of it saved and the id of the rule it wrote; and, with `daily_run`, what
/// went wrong when Veritas's daily run then posted the bills.
fn save_plans(
	oracle: &Path,
	scratch: &Scratch,
	name: &str,
	plans: &[(usize, RulePlan)],
	daily_run: bool,
) -> (PathBuf, Vec<(usize, RulePlan, String)>, Vec<String>) {
	let session = import(scratch, &small_zip(), name);
	see(&session, "2026-11-05");
	let mut saved = Vec::new();
	let mut bills = Vec::new();
	for (k, plan) in plans {
		let rule_command = |draft: &RuleDraft| Command::CreateRule {
			draft: draft.clone(),
		};
		let bill_id = format!("fzb-{k}");
		let landlord = |date: &BillDate, extras: Option<veritas_ffi::BillExtras>| BillDraft {
			extras,
			..bill(
				&format!("FZB{k:04}"),
				LANDLORD,
				BillAmount::Exact {
					amount: bill_amount(*k),
				},
				date.clone(),
				Some(RENT),
				true,
			)
		};
		match plan {
			RulePlan::Create(draft) => {
				if let Ok(change) = session.perform(rule_command(draft)) {
					saved.push((*k, plan.clone(), created(&change, EntityKind::Rule)));
				}
			}
			RulePlan::CreateThenEdit(first, second) => {
				let Ok(change) = session.perform(rule_command(first)) else {
					continue;
				};
				let id = created(&change, EntityKind::Rule);
				let edited = session.perform(Command::EditRule {
					rule_id: id.clone(),
					draft: second.clone(),
				});
				let kept = if edited.is_ok() {
					plan.clone()
				} else {
					RulePlan::Create(first.clone())
				};
				saved.push((*k, kept, id));
			}
			RulePlan::BillWithExtras(date, extras) => {
				let made = session.perform(Command::CreateBill {
					bill_id: Some(bill_id.clone()),
					bill: landlord(date, Some(extras.clone())),
				});
				if made.is_ok() {
					bills.push((*k, plan.clone(), bill_id));
				}
			}
			RulePlan::BillThenExtras(date, extras) => {
				let made = session.perform(Command::CreateBill {
					bill_id: Some(bill_id.clone()),
					bill: landlord(date, None),
				});
				if made.is_err() {
					continue;
				}
				let edited = session.perform(Command::EditBill {
					bill_id: bill_id.clone(),
					bill: landlord(date, Some(extras.clone())),
				});
				if edited.is_ok() {
					bills.push((*k, plan.clone(), bill_id));
				}
			}
		}
	}
	let zip = scratch.join(&format!("{name}.zip"));
	export(&session, &zip);
	let mut ran = Vec::new();
	let after_run = scratch.join(&format!("{name}-ran.zip"));
	if daily_run {
		if let Err(error) = session.maintain("2026-11-05".to_owned()) {
			ran.push(format!("Veritas's daily run failed: {error:?}"));
		}
		export(&session, &after_run);
	}
	session.close().unwrap();
	if !bills.is_empty() {
		let dump = actual_reads(oracle, &zip, "2026-11-05");
		let posted = if daily_run {
			actual_reads(oracle, &after_run, "2026-11-05")
		} else {
			json!({"tables": {"transactions": {"rows": []}}})
		};
		for (k, plan, bill_id) in bills {
			let schedule = rows(&dump, "schedules")
				.iter()
				.find(|row| row["id"] == json!(bill_id))
				.unwrap();
			for row in rows(&posted, "transactions")
				.iter()
				.filter(|row| row["schedule"] == json!(bill_id) && row["tombstone"] != 1)
			{
				let date = row["date"].as_i64().unwrap_or_default();
				if !(19_950_101..=20_991_231).contains(&date) {
					ran.push(format!("Veritas's daily run posted {date} for {plan:?}"));
				}
			}
			saved.push((k, plan, schedule["rule"].as_str().unwrap().to_owned()));
		}
	}
	let _ = std::fs::remove_file(&after_run);
	(zip, saved, ran)
}

/// Each bill's own amount, so a bill's payment matches that bill alone.
fn bill_amount(k: usize) -> i64 {
	-165_000 - k as i64
}

/// The plan with only the conditions that pick its own row, so in one batch
/// no other rule's actions land on that row and undo what broke it.
fn on_own_row(plan: &RulePlan) -> RulePlan {
	let own = |draft: &RuleDraft| RuleDraft {
		conditions: draft.conditions[..1].to_vec(),
		..draft.clone()
	};
	let bare = |extras: &veritas_ffi::BillExtras| veritas_ffi::BillExtras {
		conditions: Vec::new(),
		..extras.clone()
	};
	match plan {
		RulePlan::Create(draft) => RulePlan::Create(own(draft)),
		RulePlan::CreateThenEdit(first, second) => {
			RulePlan::CreateThenEdit(own(first), own(second))
		}
		RulePlan::BillWithExtras(date, extras) => {
			RulePlan::BillWithExtras(date.clone(), bare(extras))
		}
		RulePlan::BillThenExtras(date, extras) => {
			RulePlan::BillThenExtras(date.clone(), bare(extras))
		}
	}
}

/// Actual adds one row each plan matches, all in one op, then runs the
/// bills the way it does when a budget opens; `Err` is its error.
fn plans_add(
	oracle: &Path,
	scratch: &Scratch,
	zip: &Path,
	plans: &[(usize, RulePlan)],
	label: &str,
) -> Result<(), String> {
	let rows: Vec<Value> = plans
		.iter()
		.map(|(k, plan)| match plan {
			RulePlan::Create(_) | RulePlan::CreateThenEdit(..) => {
				json!({"date": "2026-11-05", "amount": -5_000, "imported_payee": format!("FZR{k:04}"), "notes": "seed"})
			}
			_ => json!({"date": "2026-12-01", "amount": bill_amount(*k), "payee": LANDLORD, "imported_payee": format!("FZB{k:04}")}),
		})
		.collect();
	let ops = scratch.join(&format!("{label}.ops.json"));
	std::fs::write(&ops, json!({"version": 1, "ops": [{"op": "addTransactions", "account": CHECKING, "transactions": rows}, {"op": "openBudgetSchedules"}]}).to_string()).unwrap();
	let after = scratch.join(&format!("{label}-after.zip"));
	let output = children::output(
		std::process::Command::new("node")
			.current_dir(oracle)
			.arg("src/main.ts")
			.args([
				"apply",
				&text(zip),
				&text(&ops),
				"--out",
				&text(&after),
				"--today",
				"2026-12-01",
				"--seed",
				"77",
			]),
	)
	.expect("node runs");
	let _ = std::fs::remove_file(&ops);
	if output.status.success() {
		let _ = std::fs::remove_file(&after);
		Ok(())
	} else {
		let stderr = String::from_utf8_lossy(&output.stderr);
		Err(stderr
			.lines()
			.find(|line| line.contains("Op #"))
			.unwrap_or(&stderr)
			.to_owned())
	}
}

#[test]
fn no_fuzzed_rule_or_bill_veritas_saves_stops_actual_loading_it_or_adding_its_rows() {
	// Every rule-writing path at once: rules created, rules edited, bills
	// created with extra settings and bills given them later, from Actual's
	// own field and operator tables with values at and past the edges. For
	// each one that saves, Actual must load the rule, add a row it matches and
	// run its bills, which post themselves.
	let Some(oracle) = oracle() else { return };
	let scratch = Scratch::new("rule-fuzz");
	let seed: u64 = std::env::var("VERITAS_FUZZ_SEED")
		.ok()
		.and_then(|s| s.parse().ok())
		.unwrap_or(6_239);
	let count: usize = std::env::var("VERITAS_FUZZ_COUNT")
		.ok()
		.and_then(|s| s.parse().ok())
		.unwrap_or(1_500)
		.min(5_000);
	let choices = veritas_ffi::rule_choices().unwrap();
	let group = {
		let session = import(&scratch, &small_zip(), "group");
		see(&session, "2026-11-05");
		let month = veritas_ffi::parse_month("2026-11".to_owned()).unwrap();
		let group = session
			.budget_month(month, "2026-11-05".to_owned())
			.unwrap()
			.groups
			.into_iter()
			.find(|group| !group.is_income)
			.unwrap()
			.id;
		session.close().unwrap();
		group
	};
	let mut random = FuzzRandom(seed);
	let mut plans: Vec<(usize, RulePlan)> = (0..count)
		.map(|k| (k, fuzz_rule_plan(&mut random, &choices, &group, k)))
		.collect();
	let controls = control_plans(count);
	plans.extend(controls.iter().cloned());
	let (zip, saved, _) = save_plans(&oracle, &scratch, "all", &plans, false);
	for (k, plan) in &controls {
		assert!(
			saved
				.iter()
				.any(|(saved, kept, _)| saved == k && format!("{kept:?}") == format!("{plan:?}")),
			"a control must save: {plan:?}"
		);
	}
	eprintln!(
		"seed {seed}: {} plans, Veritas saved {}",
		plans.len(),
		saved.len()
	);

	let mut problems = Vec::new();
	let mut ids: Vec<String> = saved.iter().map(|(_, _, id)| id.clone()).collect();
	loop {
		let file = scratch.join("rule-ids.json");
		std::fs::write(&file, json!(ids).to_string()).unwrap();
		let output = children::output(
			std::process::Command::new("node")
				.current_dir(&oracle)
				.arg("src/main.ts")
				.args([
					"rule-matches",
					&text(&zip),
					&text(&file),
					"--today",
					"2026-12-01",
				]),
		)
		.expect("node runs");
		if output.status.success() {
			break;
		}
		let stderr = String::from_utf8_lossy(&output.stderr).into_owned();
		let dropped = ids
			.iter()
			.find(|id| stderr.contains(&format!("Rule {id} isn't loaded")))
			.cloned();
		let Some(dropped) = dropped else {
			panic!("Actual's rule search failed: {stderr}")
		};
		let plan = &saved.iter().find(|(_, _, id)| *id == dropped).unwrap().1;
		problems.push(format!("Actual drops the rule of {plan:?}"));
		ids.retain(|id| *id != dropped);
	}

	let resave = |label: &str, plans: &[(usize, RulePlan)]| {
		let (zip, saved, _) = save_plans(&oracle, &scratch, label, plans, false);
		let saved: Vec<(usize, RulePlan)> =
			saved.into_iter().map(|(k, plan, _)| (k, plan)).collect();
		let added = plans_add(&oracle, &scratch, &zip, &saved, label);
		(saved, added)
	};
	let own_rows: Vec<(usize, RulePlan)> = saved
		.iter()
		.map(|(k, plan, _)| (*k, on_own_row(plan)))
		.collect();
	// Veritas leaves a bill to Actual when a rule it can't run meets the
	// payment, so its daily run is checked with each rule on its own row.
	let (_, _, ran) = save_plans(&oracle, &scratch, "daily-run", &own_rows, true);
	problems.extend(ran);
	let mut live = own_rows;
	for round in 0..20 {
		let (kept, added) = resave(&format!("add-{round}"), &live);
		live = kept;
		let Err(error) = added else {
			break;
		};
		let mut suspects = live.clone();
		let mut step = 0;
		while suspects.len() > 1 {
			let half = suspects.split_off(suspects.len() / 2);
			if resave(&format!("bisect-{round}-{step}"), &suspects)
				.1
				.is_ok()
			{
				suspects = half;
			}
			step += 1;
		}
		let culprit = suspects.pop().unwrap();
		problems.push(format!(
			"Actual can't add a row or run the bills for {:?}: {error}",
			culprit.1
		));
		live.retain(|(k, _)| *k != culprit.0);
	}
	assert!(
		problems.is_empty(),
		"Veritas saved these, and Actual can't use them: {problems:#?}"
	);
}

#[test]
fn a_bill_veritas_saves_never_stops_actuals_schedule_run() {
	// schema-helpers.ts:25-31: Actual's database refuses a date before
	// 1995-01-01, so posting an auto-post bill due on such a day throws, and
	// advanceSchedulesService (schedules/app.ts:687) rethrows it on every sync.
	let Some(oracle) = oracle() else { return };
	let scratch = Scratch::new("bill-own-date-run");
	let cases = [
		(
			"control: once 2026-11-01",
			BillDate::Once {
				date: "2026-11-01".to_owned(),
			},
		),
		(
			"once 1990-05-01",
			BillDate::Once {
				date: "1990-05-01".to_owned(),
			},
		),
		(
			"monthly 1989-01-15 to 1990-06-15",
			repeat(
				"1989-01-15",
				1,
				BillFrequency::Monthly,
				None,
				BillRepeatEnd::OnDate {
					date: "1990-06-15".to_owned(),
				},
			),
		),
	];
	let mut problems = Vec::new();
	for (n, (label, date)) in cases.into_iter().enumerate() {
		let session = import(&scratch, &small_zip(), &format!("run-{n}"));
		see(&session, "2026-11-04");
		let saved = session.perform(Command::CreateBill {
			bill_id: Some("rent".to_owned()),
			bill: bill(
				"Rent",
				LANDLORD,
				BillAmount::Exact { amount: -165_000 },
				date,
				Some(RENT),
				true,
			),
		});
		assert!(
			!(label.starts_with("control") && saved.is_err()),
			"{label} must save: {saved:?}"
		);
		if saved.is_err() {
			session.close().unwrap();
			continue;
		}
		let ours = scratch.join(&format!("run-{n}.zip"));
		export(&session, &ours);
		session.close().unwrap();
		let ops = scratch.join(&format!("run-{n}.ops.json"));
		std::fs::write(
			&ops,
			json!({"version": 1, "ops": [{"op": "openBudgetSchedules"}]}).to_string(),
		)
		.unwrap();
		let after = scratch.join(&format!("run-{n}-after.zip"));
		let output = children::output(
			std::process::Command::new("node")
				.current_dir(&oracle)
				.arg("src/main.ts")
				.args([
					"apply",
					&text(&ours),
					&text(&ops),
					"--out",
					&text(&after),
					"--today",
					"2026-11-05",
					"--seed",
					&(140 + n).to_string(),
				]),
		)
		.expect("node runs");
		if !output.status.success() {
			let stderr = String::from_utf8_lossy(&output.stderr);
			problems.push(format!(
				"{label}: {}",
				stderr
					.lines()
					.find(|line| line.contains("Error"))
					.unwrap_or_default()
			));
		}
	}
	assert!(problems.is_empty(), "{problems:#?}");
}

#[test]
fn a_repeating_bill_veritas_saves_never_falls_due_before_1995() {
	// A repeat's start may be before 1995, but a repeat that runs out before
	// 1995, or whose last day moves back across 1995-01-01 for a weekend,
	// still falls due on a day Actual's database refuses
	// (schema-helpers.ts:25-31), so Actual's schedule run fails on every open.
	let Some(oracle) = oracle() else { return };
	let scratch = Scratch::new("early-repeat-run");
	let cases = [
		(
			"control: monthly from 1992-01-15, never ends",
			repeat(
				"1992-01-15",
				1,
				BillFrequency::Monthly,
				None,
				BillRepeatEnd::Never,
			),
		),
		(
			"monthly from 1992-01-15, after 5",
			repeat(
				"1992-01-15",
				1,
				BillFrequency::Monthly,
				None,
				BillRepeatEnd::AfterOccurrences { count: 5 },
			),
		),
		(
			"monthly from 1995-01-01, after 1, Friday before",
			repeat(
				"1995-01-01",
				1,
				BillFrequency::Monthly,
				Some(BillWeekend::FridayBefore),
				BillRepeatEnd::AfterOccurrences { count: 1 },
			),
		),
		(
			"monthly 1994-11-01 to 1995-01-01, Friday before",
			repeat(
				"1994-11-01",
				1,
				BillFrequency::Monthly,
				Some(BillWeekend::FridayBefore),
				BillRepeatEnd::OnDate {
					date: "1995-01-01".to_owned(),
				},
			),
		),
	];
	let mut problems = Vec::new();
	for (n, (label, date)) in cases.into_iter().enumerate() {
		let session = import(&scratch, &small_zip(), &format!("run-{n}"));
		see(&session, "2026-11-04");
		let saved = session.perform(Command::CreateBill {
			bill_id: Some("rent".to_owned()),
			bill: bill(
				"Rent",
				LANDLORD,
				BillAmount::Exact { amount: -165_000 },
				date,
				Some(RENT),
				true,
			),
		});
		assert!(
			!(label.starts_with("control") && saved.is_err()),
			"{label} must save: {saved:?}"
		);
		if saved.is_err() {
			session.close().unwrap();
			continue;
		}
		let ours = scratch.join(&format!("run-{n}.zip"));
		export(&session, &ours);
		session.close().unwrap();
		let ops = scratch.join(&format!("run-{n}.ops.json"));
		std::fs::write(
			&ops,
			json!({"version": 1, "ops": [{"op": "openBudgetSchedules"}]}).to_string(),
		)
		.unwrap();
		let after = scratch.join(&format!("run-{n}-after.zip"));
		let output = children::output(
			std::process::Command::new("node")
				.current_dir(&oracle)
				.arg("src/main.ts")
				.args([
					"apply",
					&text(&ours),
					&text(&ops),
					"--out",
					&text(&after),
					"--today",
					"2026-11-05",
					"--seed",
					&(160 + n).to_string(),
				]),
		)
		.expect("node runs");
		if !output.status.success() {
			let stderr = String::from_utf8_lossy(&output.stderr);
			problems.push(format!(
				"{label}: {}",
				stderr
					.lines()
					.find(|line| line.contains("Error"))
					.unwrap_or_default()
			));
		}
	}
	assert!(problems.is_empty(), "{problems:#?}");
}

/// Actual's own tables in an export, row by row.
fn actual_rows(zip: &Path, scratch: &Scratch, name: &str) -> Vec<String> {
	drop(import(scratch, zip, name));
	let conn = sqlite(scratch, name);
	["schedules", "rules", "transactions", "payees", "notes"]
		.iter()
		.flat_map(|table| {
			let mut statement = conn
				.prepare(&format!("SELECT * FROM {table} ORDER BY 1"))
				.unwrap();
			let width = statement.column_count();
			statement
				.query_map([], |row| {
					Ok((0..width)
						.map(|index| format!("{:?}", row.get_ref(index).unwrap()))
						.collect::<Vec<_>>()
						.join("|"))
				})
				.unwrap()
				.map(|row| format!("{table}: {}", row.unwrap()))
				.collect::<Vec<_>>()
		})
		.collect()
}

fn picture() -> Vec<u8> {
	let mut png = vec![0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13];
	png.extend_from_slice(b"IHDR");
	png.extend_from_slice(&128u32.to_be_bytes());
	png.extend_from_slice(&128u32.to_be_bytes());
	png.extend_from_slice(&[8, 6, 0, 0, 0]);
	png
}

/// BL-7 rules 5 and 7, and a bill's picture: one undo step each, nothing of
/// Actual's touched, and all of it back after an Actual export and import.
#[test]
fn filing_and_icons_survive_an_actual_export_and_import_bl_7() {
	const TODAY: &str = "2026-11-03";
	let scratch = Scratch::new("filing");
	let session = import(&scratch, &small_zip(), "budget");
	see(&session, TODAY);
	let once = |name: &str, amount: i64, filed_as, icon| BillDraft {
		filed_as,
		icon,
		..bill(
			name,
			CITY_POWER,
			BillAmount::Exact { amount },
			BillDate::Once {
				date: "2026-11-20".to_owned(),
			},
			Some(UTILITIES),
			false,
		)
	};
	create(&session, "plain", once("New tires", -48_000, None, None));
	create(
		&session,
		"chosen",
		once(
			"Dentist",
			-20_000,
			Some(BillFiling::Bill),
			Some(BillIconPick::Image { png: picture() }),
		),
	);
	assert_eq!(
		session.state().unwrap().undo_name.as_deref(),
		Some("Add Bill")
	);
	session.undo().unwrap();
	assert!(
		session
			.bills(TODAY.to_owned())
			.unwrap()
			.iter()
			.all(|bill| bill.id != "chosen"),
		"the bill, its filing and its picture are one step"
	);
	session.redo().unwrap();
	create(
		&session,
		"wage",
		BillDraft {
			filed_as: Some(BillFiling::Paycheck),
			..bill(
				"Wages",
				ACME,
				BillAmount::Exact { amount: 240_000 },
				monthly("2026-11-13", None),
				Some(INCOME),
				false,
			)
		},
	);

	let before = scratch.join("before.zip");
	export(&session, &before);
	let left = session
		.bills_overview(TODAY.to_owned())
		.unwrap()
		.left_to_pay;

	perform(
		&session,
		Command::FileBill {
			bill_id: "plain".to_owned(),
			filing: BillFiling::Bill,
		},
	);
	assert_eq!(
		session.state().unwrap().undo_name.as_deref(),
		Some("File as Bill")
	);
	perform(
		&session,
		Command::FileBill {
			bill_id: "wage".to_owned(),
			filing: BillFiling::Scheduled,
		},
	);
	perform(
		&session,
		Command::SetBillIcon {
			bill_id: "plain".to_owned(),
			pick: BillIconPick::Icon {
				icon: "🛞".to_owned(),
			},
		},
	);
	let refused = session.perform(Command::FileBill {
		bill_id: "plain".to_owned(),
		filing: BillFiling::Paycheck,
	});
	assert!(
		matches!(refused, Err(FfiError::Invalid { .. })),
		"{refused:?}"
	);

	let after = scratch.join("after.zip");
	export(&session, &after);
	assert_eq!(
		actual_rows(&before, &scratch, "rows-before"),
		actual_rows(&after, &scratch, "rows-after"),
		"filing and icons never touch Actual's rows"
	);

	let back = import(&scratch, &after, "back");
	see(&back, TODAY);
	for session in [&session, &back] {
		let overview = session.bills_overview(TODAY.to_owned()).unwrap();
		assert_eq!(overview.left_to_pay, left);
		let bills = session.bills(TODAY.to_owned()).unwrap();
		let find = |id: &str| bills.iter().find(|bill| bill.id == id).unwrap();
		assert_eq!(
			(find("plain").filing, find("plain").icon.as_deref()),
			(BillFiling::Bill, Some("🛞"))
		);
		assert_eq!(find("chosen").filing, BillFiling::Bill);
		assert_eq!(find("wage").filing, BillFiling::Scheduled);
		let pictures = session.bill_pictures().unwrap();
		assert_eq!(pictures.len(), 1);
		assert_eq!(
			(pictures[0].bill_id.as_str(), &pictures[0].png),
			("chosen", &picture())
		);
	}

	let turned = back
		.bill_form(
			None,
			BillDraft {
				filed_as: Some(BillFiling::Scheduled),
				..once("Dentist", 20_000, None, None)
			},
			TODAY.to_owned(),
		)
		.unwrap();
	assert_eq!(
		turned.filings,
		[BillFiling::Paycheck, BillFiling::Scheduled]
	);
}

/// Actual's Delete takes the schedule and its rule. What it paid stays and
/// still counts (BL-7 rule 16), and one undo brings the bill back.
#[test]
fn deleting_a_bill_keeps_its_payments_bl_7_16() {
	const TODAY: &str = "2026-11-03";
	let scratch = Scratch::new("delete-bill");
	let session = import(&scratch, &small_zip(), "budget");
	see(&session, TODAY);
	create(
		&session,
		"tires",
		bill(
			"New tires",
			CITY_POWER,
			BillAmount::Exact { amount: -48_000 },
			monthly("2026-11-02", None),
			Some(UTILITIES),
			false,
		),
	);
	perform(
		&session,
		Command::PayBill {
			payment: veritas_ffi::BillPayment {
				bill_id: "tires".to_owned(),
				occurrence: waiting(&session, "tires", TODAY),
				amount: -48_000,
				date: TODAY.to_owned(),
				showed: None,
				rest: veritas_ffi::BillRest::ThatsAll,
				lines: None,
				sides: Vec::new(),
				budget_principal: false,
			},
		},
	);
	let look = || {
		let overview = session.bills_overview(TODAY.to_owned()).unwrap();
		let listed = session
			.bills(TODAY.to_owned())
			.unwrap()
			.iter()
			.any(|bill| bill.id == "tires");
		(listed, session.rules().unwrap().len(), overview.paid)
	};
	let (listed, rules, paid) = look();
	assert!(listed && paid >= 48_000);

	perform(
		&session,
		Command::DeleteBill {
			bill_id: "tires".to_owned(),
		},
	);
	assert_eq!(look(), (false, rules - 1, paid));
	assert_eq!(
		session.state().unwrap().undo_name.as_deref(),
		Some("Delete")
	);
	let again = session.perform(Command::DeleteBill {
		bill_id: "tires".to_owned(),
	});
	assert!(matches!(again, Err(FfiError::NotFound { .. })), "{again:?}");

	session.undo().unwrap();
	assert_eq!(look(), (true, rules, paid));
}

// BL-6 rule 10: a double click sends one request twice. The second finds its
// date no longer waiting and writes to neither account of a move.
#[test]
fn a_post_asked_for_twice_is_written_once() {
	const TODAY: &str = "2026-11-06";
	let scratch = Scratch::new("post-twice");
	let base = household_base(&scratch);
	let session = import(&scratch, &base, "budget");
	see(&session, TODAY);
	let posted = |id: &str| {
		let paid = session.bills_overview(TODAY.to_owned()).unwrap();
		let accounts = session.accounts().unwrap().accounts;
		let balances: Vec<_> = accounts.iter().map(|account| account.total).collect();
		(balances, paid.paid, bill_on(&session, id, TODAY).next_date)
	};
	for (id, today) in [("savings", TODAY), ("power", TODAY)] {
		let before = posted(id);
		let request = Command::PostBillNow {
			bill_id: id.to_owned(),
			occurrence: waiting(&session, id, today),
			dated_today: true,
			showed: None,
		};
		perform(&session, request.clone());
		let once = posted(id);
		assert_ne!(once, before);
		let again = session.perform(request);
		assert!(matches!(again, Err(FfiError::Invalid { .. })), "{again:?}");
		assert_eq!(posted(id), once, "{id}: nothing more moved");
	}

	let request = Command::PayBill {
		payment: veritas_ffi::BillPayment {
			bill_id: "paycheck".to_owned(),
			occurrence: waiting(&session, "paycheck", TODAY),
			amount: 250_000,
			date: TODAY.to_owned(),
			showed: None,
			rest: veritas_ffi::BillRest::ThatsAll,
			lines: None,
			sides: Vec::new(),
			budget_principal: false,
		},
	};
	perform(&session, request.clone());
	assert_eq!(
		session.state().unwrap().undo_name.as_deref(),
		Some("Mark Received")
	);
	let once = posted("paycheck");
	assert!(session.perform(request).is_err());
	assert_eq!(posted("paycheck"), once);
}

/// BL-6 rule 11 (Ryan, 2026-12-26): nothing a person posts goes into a closed
/// account, and everything else about its bills still works.
#[test]
fn a_bill_on_a_closed_account_is_refused_whole_and_can_still_be_managed() {
	const TODAY: &str = "2026-11-13";
	let scratch = Scratch::new("closed-account");
	let base = household_base(&scratch);
	let session = import(&scratch, &base, "budget");
	see(&session, TODAY);
	let named = |name: &str| {
		let accounts = session.accounts().unwrap().accounts;
		accounts.into_iter().find(|a| a.name == name).unwrap().id
	};
	let savings = named("Savings");
	let state = || {
		let accounts = session.accounts().unwrap().accounts;
		let totals: Vec<_> = accounts.iter().map(|account| account.total).collect();
		(
			totals,
			session.bills(TODAY.to_owned()).unwrap(),
			session.bills_overview(TODAY.to_owned()).unwrap(),
			session.state().unwrap().undo_name,
		)
	};
	let asks = |id: &str| {
		let occurrence = waiting(&session, id, TODAY);
		let post = |dated_today| Command::PostBillNow {
			bill_id: id.to_owned(),
			occurrence: occurrence.clone(),
			dated_today,
			showed: None,
		};
		[
			post(true),
			post(false),
			Command::PayBill {
				payment: veritas_ffi::BillPayment {
					bill_id: id.to_owned(),
					occurrence: occurrence.clone(),
					amount: -7_300,
					date: TODAY.to_owned(),
					showed: None,
					rest: veritas_ffi::BillRest::ThatsAll,
					lines: None,
					sides: Vec::new(),
					budget_principal: false,
				},
			},
		]
	};
	let refused = |id: &str, says: &str| {
		let before = state();
		for ask in asks(id) {
			let answer = session.perform(ask);
			assert!(
				matches!(&answer, Err(FfiError::Invalid { message }) if message.contains(says)),
				"{id}: {answer:?}"
			);
		}
		assert_eq!(state(), before, "{id}: nothing written, no undo step");
	};
	let close = |account: &str, into: &str| {
		perform(
			&session,
			Command::CloseAccount {
				account_id: account.to_owned(),
				transfer_to_account_id: Some(into.to_owned()),
				category_id: None,
				final_interest: None,
			},
		);
	};

	// The other side of the transfer.
	close(&savings, CHECKING);
	refused("savings", "to or from a closed account");
	session.undo().unwrap();

	// The bill's own.
	close(CHECKING, &savings);
	refused("power", "Its account is closed");

	let next = |id: &str| bill_on(&session, id, TODAY).next_date;
	let before = next("power");
	perform(
		&session,
		Command::SkipBill {
			bill_id: "power".to_owned(),
			occurrence: None,
		},
	);
	assert_ne!(next("power"), before);
	session.undo().unwrap();
	assert_eq!(next("power"), before);

	for filing in [BillFiling::Scheduled, BillFiling::Bill] {
		perform(
			&session,
			Command::FileBill {
				bill_id: "power".to_owned(),
				filing,
			},
		);
		assert_eq!(bill_on(&session, "power", TODAY).filing, filing);
	}
	for stop in [
		Command::PauseBill {
			bill_id: "power".to_owned(),
		},
		Command::EndBill {
			bill_id: "power".to_owned(),
		},
	] {
		perform(&session, stop);
		perform(
			&session,
			Command::ResumeBill {
				bill_id: "power".to_owned(),
			},
		);
		assert_eq!(
			bill_on(&session, "power", TODAY).state,
			veritas_ffi::BillState::Active
		);
	}

	// Choosing an open account is one way out the message gives.
	let mut draft = bill_on(&session, "power", TODAY).draft.unwrap();
	draft.account_id = Some(savings);
	perform(
		&session,
		Command::EditBill {
			bill_id: "power".to_owned(),
			bill: draft,
		},
	);
	let [post_today, ..] = asks("power");
	perform(&session, post_today);
	assert_eq!(
		bill_on(&session, "power", TODAY).last_paid_date.as_deref(),
		Some(TODAY)
	);
	session.undo().unwrap();
	assert_eq!(bill_on(&session, "power", TODAY).last_paid_date, None);
}
