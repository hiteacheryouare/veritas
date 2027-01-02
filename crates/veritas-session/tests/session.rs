#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

mod support;

use std::cell::Cell;
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::sync::mpsc::{Receiver, Sender, channel};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use chrono::{DateTime, TimeDelta, Utc};
use rusqlite::Connection;
use support::{TempDir, entries};
use veritas_actual::Loaded;
use veritas_domain::{
	AccountId, BudgetData, Change, CivilDate, CoreError, LocalTime, Money, ReadOnlyReason, Row,
	Store, StoreTransaction, ZoneOffset,
};
use veritas_session::{
	Access, ActualExportChoices, Backend, ChangeListener, ChangeSet, Command, RetentionPolicy,
	Session, SessionOptions, SharedSession, SnapshotReason, acquire,
};

/// veritas-actual's real read path, with writes counted instead of saved
/// until the store's write path lands. Everything that reaches the file in
/// these tests (adopt, snapshots, restores) is real.
struct ReadPath {
	store: veritas_actual::Store,
	writes: usize,
}

struct Counted<'a> {
	writes: &'a mut usize,
	pending: usize,
}

impl Store for ReadPath {
	type Transaction<'a> = Counted<'a>;

	fn begin(&mut self) -> Result<Counted<'_>, CoreError> {
		Ok(Counted {
			writes: &mut self.writes,
			pending: 0,
		})
	}
}

thread_local! {
	/// Makes the store panic on the nth write of this thread's next command.
	static PANIC_ON_WRITE: Cell<Option<usize>> = const { Cell::new(None) };
	/// Makes adopt answer as veritas-actual does for tables from a newer Veritas.
	static NEWER_VERITAS_TABLES: Cell<bool> = const { Cell::new(false) };
	/// Makes a read-only open fail the way it does on a journal a killed
	/// writer left, until recover_after_crash runs. Counts the recoveries.
	static CRASHED_JOURNAL: Cell<bool> = const { Cell::new(false) };
	static RECOVERIES: Cell<usize> = const { Cell::new(0) };
}

impl StoreTransaction for Counted<'_> {
	fn apply(&mut self, _: &Change) -> Result<(), CoreError> {
		if PANIC_ON_WRITE.get() == Some(self.pending) {
			PANIC_ON_WRITE.set(None);
			panic!("index out of bounds: the len is 0 but the index is 7");
		}
		self.pending += 1;
		Ok(())
	}

	fn commit(self) -> Result<(), CoreError> {
		*self.writes += self.pending;
		Ok(())
	}

	fn rollback(self) -> Result<(), CoreError> {
		Ok(())
	}
}

impl Backend for ReadPath {
	fn open(db: &Path, access: veritas_actual::Access) -> Result<Self, CoreError> {
		if CRASHED_JOURNAL.get() && matches!(access, veritas_actual::Access::ReadOnly(_)) {
			return Err(CoreError::Storage(
				"attempt to write a readonly database".to_owned(),
			));
		}
		veritas_actual::Store::open(db, access).map(|store| ReadPath { store, writes: 0 })
	}

	fn read_only_reason(&self) -> Result<Option<ReadOnlyReason>, CoreError> {
		<veritas_actual::Store as Backend>::read_only_reason(&self.store)
	}

	fn quick_problems(&self) -> Result<Vec<String>, CoreError> {
		let verdict = self.store.pragma_text("quick_check")?;
		Ok(if verdict == "ok" {
			Vec::new()
		} else {
			vec![verdict]
		})
	}

	fn verify(db: &Path) -> Result<veritas_actual::AuditReport, CoreError> {
		let plan = BACKGROUND_CHECKS.lock().unwrap().remove(db);
		if let Some(plan) = plan {
			if let Some(gate) = plan.gate {
				let _ = gate.recv();
			}
			if plan.fails {
				return Ok(veritas_actual::AuditReport::from_integrity(vec![
					"page 7 is never used".to_owned(),
				]));
			}
		}
		<veritas_actual::Store as Backend>::verify(db)
	}

	fn adopt(&mut self) -> Result<(), CoreError> {
		if NEWER_VERITAS_TABLES.get() {
			return Err(CoreError::ReadOnly(ReadOnlyReason::NewerVeritasSchema));
		}
		self.store.adopt()
	}

	fn load(&self) -> Result<Loaded, CoreError> {
		self.store.load()
	}

	fn export_actual_zip(
		&self,
		snapshot: Option<&Path>,
		metadata: &Path,
		to: &Path,
		choices: &veritas_session::ActualExportChoices,
		today: veritas_domain::CivilDate,
		cancel: &veritas_session::CancelToken,
	) -> Result<veritas_actual::ExportOutcome, CoreError> {
		<veritas_actual::Store as Backend>::export_actual_zip(
			&self.store,
			snapshot,
			metadata,
			to,
			choices,
			today,
			cancel,
		)
	}

	fn create(
		dir: &Path,
		budget: &veritas_domain::NewBudget,
		today: veritas_domain::CivilDate,
	) -> Result<(), CoreError> {
		<veritas_actual::Store as Backend>::create(dir, budget, today)
	}

	fn import_actual_zip(
		zip: &Path,
		dir: &Path,
		today: veritas_domain::CivilDate,
		cancel: &veritas_session::CancelToken,
	) -> Result<veritas_session::FromActual, CoreError> {
		<veritas_actual::Store as Backend>::import_actual_zip(zip, dir, today, cancel)
	}

	fn recover_after_crash(db: &Path) -> Result<(), CoreError> {
		CRASHED_JOURNAL.set(false);
		RECOVERIES.set(RECOVERIES.get() + 1);
		<veritas_actual::Store as Backend>::recover_after_crash(db)
	}
}

/// How the background check of one database should behave: wait for the
/// test to release it, and report damage. The check runs on another thread,
/// so this is keyed by database path rather than thread-local.
struct CheckPlan {
	gate: Option<Receiver<()>>,
	fails: bool,
}

static BACKGROUND_CHECKS: Mutex<BTreeMap<PathBuf, CheckPlan>> = Mutex::new(BTreeMap::new());

/// Holds `dir`'s background check until the returned sender sends.
fn hold_background_check(dir: &Path, fails: bool) -> Sender<()> {
	let (release, gate) = channel();
	BACKGROUND_CHECKS.lock().unwrap().insert(
		dir.join("db.sqlite"),
		CheckPlan {
			gate: Some(gate),
			fails,
		},
	);
	release
}

type TestSession = Session<ReadPath>;

fn fixture(name: &str) -> PathBuf {
	Path::new(env!("CARGO_MANIFEST_DIR"))
		.join("../../fixtures/synthetic")
		.join(format!("{name}.zip"))
}

/// A clock the test moves by hand.
#[derive(Clone)]
struct TestClock(Arc<Mutex<DateTime<Utc>>>);

impl TestClock {
	fn new() -> Self {
		let start = DateTime::parse_from_rfc3339("2026-11-10T09:00:00Z")
			.unwrap()
			.to_utc();
		TestClock(Arc::new(Mutex::new(start)))
	}

	fn advance(&self, by: TimeDelta) {
		*self.0.lock().unwrap() += by;
	}

	fn options(&self) -> SessionOptions {
		let now = self.0.clone();
		SessionOptions {
			clock: Arc::new(move || *now.lock().unwrap()),
			..SessionOptions::default()
		}
	}
}

/// An imported copy of `small`, editable by SQL before a session opens it.
fn imported(label: &str) -> (TempDir, PathBuf) {
	let root = TempDir::new(label);
	let dir = root.path().join("budget");
	veritas_actual::import_actual_zip(&fixture("small"), &dir).unwrap();
	(root, dir)
}

fn sql(dir: &Path, statement: &str) {
	Connection::open(dir.join("db.sqlite"))
		.unwrap()
		.execute_batch(statement)
		.unwrap();
}

fn first_account(data: &BudgetData) -> AccountId {
	data.accounts.keys().next().unwrap().clone()
}

fn account_name(session: &TestSession, id: &AccountId) -> String {
	session.data().unwrap().accounts[id].name.clone()
}

fn rename(to: &'static str) -> impl Fn(&BudgetData) -> Result<Vec<Row>, CoreError> {
	move |data: &BudgetData| {
		let mut account = data.accounts[&first_account(data)].clone();
		account.name = to.to_owned();
		Ok(vec![Row::Account(account)])
	}
}

struct BulkRename;

impl Command for BulkRename {
	fn plan(&self, data: &BudgetData) -> Result<Vec<Row>, CoreError> {
		rename("Bulk")(data)
	}

	fn snapshot_first(&self) -> Option<SnapshotReason> {
		Some(SnapshotReason::BulkEdit)
	}
}

#[derive(Default)]
struct Recorder(Mutex<Vec<ChangeSet>>);

impl ChangeListener for Recorder {
	fn changed(&self, changes: &ChangeSet) {
		self.0.lock().unwrap().push(changes.clone());
	}
}

fn reasons(session: &TestSession) -> Vec<SnapshotReason> {
	session
		.snapshots()
		.unwrap()
		.into_iter()
		.rev()
		.map(|snapshot| snapshot.reason)
		.collect()
}

#[test]
fn importing_a_zip_opens_a_writable_budget_and_snapshots_it_first() {
	// R-IO-1, R-REL-3, R-REL-6
	let root = TempDir::new("session-import");
	let dir = root.path().join("budget");
	let mut session =
		TestSession::import_actual_zip(&fixture("small"), &dir, TestClock::new().options())
			.unwrap();
	assert_eq!(session.wait_for_open_check(), None);

	assert_eq!(session.read_only(), None);
	assert!(!session.data().unwrap().accounts.is_empty());
	assert!(session.load_report().skipped.is_empty());
	let mut taken = reasons(&session);
	taken.sort_by_key(|reason| format!("{reason:?}"));
	assert_eq!(
		taken,
		[SnapshotReason::Import, SnapshotReason::Open],
		"the import's own snapshot, and the open check's"
	);
	assert!(matches!(acquire(&dir).unwrap(), Access::ReadOnly(_)));

	session.perform(&rename("Everyday")).unwrap();
	assert!(session.can_undo());
}

#[test]
fn an_imported_budget_keeps_its_open_snapshot_when_the_check_finishes_first() {
	// R-REL-3. CI once saw only the import snapshot: the open check finished
	// while the session's thread was descheduled, so the import snapshot came
	// out newer, replaced the open one in its hour, and the prune deleted it.
	let session_thread = std::thread::current().id();
	let now = Arc::new(Mutex::new(
		DateTime::parse_from_rfc3339("2026-11-10T09:00:00Z")
			.unwrap()
			.to_utc(),
	));
	let slow_on_the_session_thread = SessionOptions {
		clock: Arc::new(move || {
			if std::thread::current().id() == session_thread {
				std::thread::sleep(Duration::from_millis(300));
			}
			let mut now = now.lock().unwrap();
			*now += TimeDelta::milliseconds(10);
			*now
		}),
		..SessionOptions::default()
	};
	let root = TempDir::new("session-import-order");
	let mut session = TestSession::import_actual_zip(
		&fixture("small"),
		&root.path().join("budget"),
		slow_on_the_session_thread,
	)
	.unwrap();
	session.wait_for_open_check();

	assert_eq!(
		reasons(&session),
		[SnapshotReason::Import, SnapshotReason::Open],
		"the import's snapshot, then the open check's"
	);
}

#[test]
fn a_second_session_on_the_same_budget_is_read_only_and_takes_no_snapshots() {
	// R-REL-6
	let (_root, dir) = imported("session-second");
	let clock = TestClock::new();
	let mut first = TestSession::open(&dir, clock.options()).unwrap();
	first.wait_for_open_check();
	let mut second = TestSession::open(&dir, clock.options()).unwrap();
	second.wait_for_open_check();

	assert_eq!(second.read_only(), Some(ReadOnlyReason::OpenElsewhere));
	let refused = |result: Result<ChangeSet, CoreError>| {
		matches!(
			result,
			Err(CoreError::ReadOnly(ReadOnlyReason::OpenElsewhere))
		)
	};
	assert!(refused(second.perform(&rename("Nope"))));
	let unplannable = |_: &BudgetData| -> Result<Vec<Row>, CoreError> {
		Err(CoreError::Invalid("no".to_owned()))
	};
	assert!(
		refused(second.perform(&unplannable)),
		"the read-only reason comes before the plan's own error"
	);
	assert!(refused(second.restore("anything.sqlite")));
	assert!(matches!(
		second.snapshot(SnapshotReason::Hourly),
		Err(CoreError::ReadOnly(_))
	));
	assert_eq!(reasons(&second), [SnapshotReason::Open]);
}

#[test]
fn opening_waits_briefly_for_a_writer_that_is_closing() {
	// R-REL-6
	let (_root, dir) = imported("session-retry");
	let held = acquire(&dir).unwrap();
	assert!(matches!(held, Access::Writer(_)));
	let held = Mutex::new(Some(held));
	let release_once = Arc::new(move || drop(held.lock().unwrap().take()));
	let options = SessionOptions {
		before_lock_retry: Some(release_once),
		..TestClock::new().options()
	};

	let session = TestSession::open(&dir, options).unwrap();

	assert_eq!(session.read_only(), None);
}

#[test]
fn a_file_from_a_newer_actual_opens_read_only_without_adopting_it() {
	// R-IO-7
	let (_root, dir) = imported("session-newer");
	sql(
		&dir,
		"INSERT INTO __migrations__ (id) VALUES (1790000000000);",
	);

	let mut session = TestSession::open(&dir, TestClock::new().options()).unwrap();
	session.wait_for_open_check();

	assert_eq!(
		session.read_only(),
		Some(ReadOnlyReason::NewerActualVersion)
	);
	let adopted: bool = Connection::open(dir.join("db.sqlite"))
		.unwrap()
		.query_row(
			"SELECT EXISTS (SELECT 1 FROM sqlite_master WHERE name = 'veritas_meta')",
			[],
			|row| row.get(0),
		)
		.unwrap();
	assert!(!adopted);
	assert!(session.snapshots().unwrap().is_empty());
}

#[test]
fn a_file_from_an_older_actual_is_refused() {
	// R-IO-7
	let (_root, dir) = imported("session-older");
	sql(
		&dir,
		"DELETE FROM __migrations__ WHERE id = (SELECT MAX(id) FROM __migrations__);",
	);
	let result = TestSession::open(&dir, TestClock::new().options());
	assert!(
		matches!(result, Err(CoreError::UpgradeInActualFirst { .. })),
		"{:?}",
		result.err()
	);
}

#[test]
fn tables_from_a_newer_veritas_open_read_only() {
	let (_root, dir) = imported("session-newer-veritas");
	NEWER_VERITAS_TABLES.set(true);
	let session = TestSession::open(&dir, TestClock::new().options());
	NEWER_VERITAS_TABLES.set(false);
	let mut session = session.unwrap();
	session.wait_for_open_check();
	assert_eq!(
		session.read_only(),
		Some(ReadOnlyReason::NewerVeritasSchema)
	);
	assert!(session.snapshots().unwrap().is_empty());
}

#[test]
fn a_tracking_budget_opens_read_only() {
	// R-BUD-2
	let (_root, dir) = imported("session-tracking");
	sql(
		&dir,
		"INSERT INTO preferences (id, value) VALUES ('budgetType', 'tracking')
		ON CONFLICT (id) DO UPDATE SET value = excluded.value;",
	);
	let session = TestSession::open(&dir, TestClock::new().options()).unwrap();
	assert_eq!(session.read_only(), Some(ReadOnlyReason::TrackingBudget));
}

#[test]
fn a_folder_without_a_budget_is_a_file_error() {
	let root = TempDir::new("session-empty");
	let result = TestSession::open(root.path(), TestClock::new().options());
	assert!(
		matches!(result, Err(CoreError::Io(_))),
		"{:?}",
		result.err()
	);
}

#[test]
fn hourly_snapshots_happen_only_while_the_budget_has_changes() {
	// R-REL-3
	let (_root, dir) = imported("session-hourly");
	let clock = TestClock::new();
	let mut session = TestSession::open(&dir, clock.options()).unwrap();
	session.wait_for_open_check();

	clock.advance(TimeDelta::hours(3));
	assert_eq!(session.snapshot_if_due().unwrap(), None);

	session.perform(&rename("Everyday")).unwrap();
	assert!(session.snapshot_if_due().unwrap().is_some());

	clock.advance(TimeDelta::minutes(30));
	session.perform(&rename("Again")).unwrap();
	assert_eq!(session.snapshot_if_due().unwrap(), None);
	clock.advance(TimeDelta::minutes(31));
	assert!(session.snapshot_if_due().unwrap().is_some());

	assert_eq!(
		reasons(&session),
		[
			SnapshotReason::Open,
			SnapshotReason::Hourly,
			SnapshotReason::Hourly
		]
	);
}

/// A budget opened at 09:00, then changed and snapshotted each hour for three
/// hours: four snapshots, each in an hour of its own.
fn four_hours_of_snapshots(label: &str, clock: &TestClock) -> (TempDir, PathBuf) {
	let (root, dir) = imported(label);
	let mut session = TestSession::open(&dir, clock.options()).unwrap();
	session.wait_for_open_check();
	for name in ["One", "Two", "Three"] {
		clock.advance(TimeDelta::hours(1));
		session.perform(&rename(name)).unwrap();
		assert!(session.snapshot_if_due().unwrap().is_some());
	}
	assert_eq!(session.snapshots().unwrap().len(), 4);
	(root, dir)
}

fn keep_one_hour() -> RetentionPolicy {
	RetentionPolicy {
		hourly: 1,
		daily: 0,
		monthly: 0,
		operation_days: 0,
	}
}

#[test]
fn the_open_snapshot_is_pruned_with_the_retention_set_after_opening() {
	// R-REL-3: the shell keeps a person's retention and hands it over once the
	// budget opens, so the open snapshot's prune waits for it.
	let clock = TestClock::new();
	let (_root, dir) = four_hours_of_snapshots("session-open-retention", &clock);
	clock.advance(TimeDelta::hours(1));
	let options = SessionOptions {
		retention: keep_one_hour(),
		..clock.options()
	};
	let mut session = TestSession::open(&dir, options).unwrap();
	session.wait_for_open_check();
	assert_eq!(
		session.snapshots().unwrap().len(),
		5,
		"the open check prunes nothing"
	);

	session.set_retention(RetentionPolicy::default());
	assert_eq!(session.snapshot_if_due().unwrap(), None);
	assert_eq!(
		session.snapshots().unwrap().len(),
		5,
		"the default keeps every hour"
	);
	assert!(session.snapshot_problem().is_none());
}

#[test]
fn without_a_retention_handed_over_the_first_maintenance_prunes_with_the_one_it_opened_with() {
	// R-REL-3
	let clock = TestClock::new();
	let (_root, dir) = four_hours_of_snapshots("session-open-prune", &clock);
	clock.advance(TimeDelta::hours(1));
	let options = SessionOptions {
		retention: keep_one_hour(),
		..clock.options()
	};
	let mut session = TestSession::open(&dir, options).unwrap();
	session.wait_for_open_check();
	assert_eq!(session.snapshot_if_due().unwrap(), None);
	assert_eq!(reasons(&session), [SnapshotReason::Open]);
	clock.advance(TimeDelta::hours(1));
	session.perform(&rename("Later")).unwrap();
	assert!(session.snapshot_if_due().unwrap().is_some());
	assert_eq!(
		reasons(&session),
		[SnapshotReason::Hourly],
		"the open prune runs once, then the usual one"
	);
}

#[test]
fn a_bulk_edit_is_snapshotted_before_it_runs() {
	// R-REL-3
	let (_root, dir) = imported("session-bulk");
	let clock = TestClock::new();
	let mut session = TestSession::open(&dir, clock.options()).unwrap();
	session.wait_for_open_check();
	clock.advance(TimeDelta::minutes(5));

	session.perform(&BulkRename).unwrap();

	// The open snapshot shares its hour with the newer one, so it's pruned.
	assert_eq!(reasons(&session), [SnapshotReason::BulkEdit]);
	let id = first_account(session.data().unwrap());
	assert_eq!(account_name(&session, &id), "Bulk");
}

#[test]
fn restore_brings_back_a_snapshot_and_tells_every_view_to_refetch() {
	// R-REL-3
	let (_root, dir) = imported("session-restore");
	let clock = TestClock::new();
	let mut session = TestSession::open(&dir, clock.options()).unwrap();
	session.wait_for_open_check();
	let listener = Arc::new(Recorder::default());
	session.subscribe(listener.clone());
	let id = first_account(session.data().unwrap());
	let original = account_name(&session, &id);
	let opened = session.snapshots().unwrap()[0].clone();

	clock.advance(TimeDelta::minutes(10));
	sql(
		&dir,
		&format!("UPDATE accounts SET name = 'Changed on disk' WHERE id = '{id}';"),
	);
	let kathmandu = LocalTime::new(vec![ZoneOffset {
		from_ms: 0,
		seconds: 20_700,
	}])
	.unwrap();
	session.set_local_time(kathmandu.clone());
	session.reload().unwrap();
	assert_eq!(account_name(&session, &id), "Changed on disk");
	assert_eq!(session.data().unwrap().local_time, kathmandu);

	session.perform(&rename("Edited")).unwrap();
	clock.advance(TimeDelta::minutes(10));
	let opened_id = opened.path.file_name().unwrap().to_str().unwrap();
	let changed = session.restore(opened_id).unwrap();

	assert!(changed.everything);
	assert_eq!(account_name(&session, &id), original);
	let journal: String = Connection::open(dir.join("db.sqlite"))
		.unwrap()
		.query_row("PRAGMA journal_mode", [], |row| row.get(0))
		.unwrap();
	assert_eq!(journal, "wal", "snapshot copies come back in delete mode");
	assert!(!session.can_undo());
	let heard = listener.0.lock().unwrap();
	assert_eq!(heard.iter().filter(|set| set.everything).count(), 2);

	let safety = session.snapshots().unwrap()[0].clone();
	assert_eq!(safety.reason, SnapshotReason::Restore);
	let saved: String = Connection::open(&safety.path)
		.unwrap()
		.query_row(
			&format!("SELECT name FROM accounts WHERE id = '{id}'"),
			[],
			|row| row.get(0),
		)
		.unwrap();
	assert_eq!(saved, "Changed on disk");
}

#[test]
fn restoring_a_snapshot_that_does_not_exist_changes_nothing() {
	let (_root, dir) = imported("session-restore-missing");
	let mut session = TestSession::open(&dir, TestClock::new().options()).unwrap();
	let before = session.data().unwrap().clone();
	for id in ["20990101T000000000Z-open.sqlite", "../db.sqlite", ""] {
		assert!(
			matches!(session.restore(id), Err(CoreError::NotFound { .. })),
			"{id:?}"
		);
	}
	assert_eq!(session.data().unwrap(), &before);
}

#[test]
fn a_panic_in_a_command_reloads_the_budget_and_the_session_keeps_working() {
	// R-REL-7
	let (_root, dir) = imported("session-panic-plan");
	let shared = SharedSession::new(TestSession::open(&dir, TestClock::new().options()).unwrap());
	let listener = Arc::new(Recorder::default());
	shared
		.with(|session| {
			session.subscribe(listener.clone());
			Ok(())
		})
		.unwrap();
	let before = shared.with(|session| session.data().cloned()).unwrap();

	let buggy = |_: &BudgetData| -> Result<Vec<Row>, CoreError> { panic!("a bug in a command") };
	let result = shared.with(|session| session.perform(&buggy));

	match result {
		Err(CoreError::Internal(message)) => {
			assert!(message.contains("a bug in a command"), "{message}");
			assert!(message.contains("reloaded"), "{message}");
		}
		other => panic!("expected an internal error, got {other:?}"),
	}
	assert_eq!(
		shared.with(|session| session.data().cloned()).unwrap(),
		before
	);
	assert!(listener.0.lock().unwrap().iter().any(|set| set.everything));
	shared
		.with(|session| session.perform(&rename("After the bug")))
		.unwrap();
}

#[test]
fn a_store_that_panics_mid_command_leaves_memory_matching_the_disk() {
	// R-REL-1, R-REL-7: the first row reached memory before the second write
	// panicked; the reload puts memory back to what the file holds.
	let (_root, dir) = imported("session-panic-store");
	let shared = SharedSession::new(TestSession::open(&dir, TestClock::new().options()).unwrap());
	let on_disk = shared.with(|session| session.data().cloned()).unwrap();
	let two_rows = |data: &BudgetData| -> Result<Vec<Row>, CoreError> {
		let mut rows = Vec::new();
		for (index, account) in data.accounts.values().take(2).enumerate() {
			let mut account = account.clone();
			account.name = format!("Half done {index}");
			rows.push(Row::Account(account));
		}
		assert_eq!(rows.len(), 2);
		Ok(rows)
	};

	PANIC_ON_WRITE.set(Some(1));
	let result = shared.with(|session| session.perform(&two_rows));

	assert!(matches!(result, Err(CoreError::Internal(_))), "{result:?}");
	assert_eq!(
		shared.with(|session| session.data().cloned()).unwrap(),
		on_disk
	);
	assert!(!shared.with(|session| Ok(session.can_undo())).unwrap());
}

#[test]
fn a_failed_full_check_turns_the_budget_read_only_after_it_opens() {
	// R-REL-2, R-PERF-1: the quick check passes, so the budget opens at once
	// and takes edits. When the full check in the background finds damage, it
	// turns read-only, every view refetches, and no snapshot of it is kept.
	let (_root, dir) = imported("session-background-damage");
	let release = hold_background_check(&dir, true);
	let mut session = TestSession::open(&dir, TestClock::new().options()).unwrap();
	let listener = Arc::new(Recorder::default());
	session.subscribe(listener.clone());

	assert_eq!(session.read_only(), None);
	session.perform(&rename("Before the verdict")).unwrap();
	assert_eq!(session.poll(), None);

	release.send(()).unwrap();
	let changed = session.wait_for_open_check().unwrap();

	assert!(changed.everything);
	assert_eq!(session.read_only(), Some(ReadOnlyReason::AuditFailed));
	assert!(listener.0.lock().unwrap().iter().any(|set| set.everything));
	assert!(matches!(
		session.perform(&rename("After the verdict")),
		Err(CoreError::ReadOnly(ReadOnlyReason::AuditFailed))
	));
	assert!(session.snapshots().unwrap().is_empty());
}

#[test]
fn closing_waits_for_the_open_check_and_its_snapshot() {
	// The contract's close() "releases the connection now". The open check and
	// its snapshot hold connections of their own, so close waits for them:
	// afterwards a write with no busy timeout gets the file, and deleting the
	// folder isn't undone by a late snapshot recreating `snapshots`.
	let (_root, dir) = imported("session-close-waits");
	let release = hold_background_check(&dir, false);
	let shared = Arc::new(SharedSession::new(
		TestSession::open(&dir, TestClock::new().options()).unwrap(),
	));
	let (closed, heard) = channel();
	let closer = {
		let shared = shared.clone();
		std::thread::spawn(move || {
			shared.close().unwrap();
			closed.send(()).unwrap();
		})
	};
	assert!(
		heard.recv_timeout(Duration::from_millis(300)).is_err(),
		"close returned while the open check was still running"
	);

	release.send(()).unwrap();
	heard.recv_timeout(Duration::from_secs(60)).unwrap();
	closer.join().unwrap();
	let snapshots = std::fs::read_dir(dir.join("snapshots")).unwrap().count();
	assert_eq!(
		snapshots, 1,
		"the open snapshot finished before close returned"
	);

	let writer = Connection::open(dir.join("db.sqlite")).unwrap();
	writer.busy_timeout(Duration::ZERO).unwrap();
	writer
		.execute_batch("BEGIN IMMEDIATE; UPDATE accounts SET name = name; COMMIT;")
		.unwrap();
	drop(writer);
	std::fs::remove_dir_all(&dir).unwrap();
	std::thread::sleep(Duration::from_millis(100));
	assert!(!dir.exists());
	assert!(matches!(
		shared.with(|session| session.data().cloned()),
		Err(CoreError::Invalid(_))
	));
}

#[test]
fn a_damaged_file_outranks_another_window_having_it_open() {
	let (_root, dir) = imported("session-background-rank");
	let mut first = TestSession::open(&dir, TestClock::new().options()).unwrap();
	first.wait_for_open_check();
	let release = hold_background_check(&dir, true);
	let mut second = TestSession::open(&dir, TestClock::new().options()).unwrap();
	assert_eq!(second.read_only(), Some(ReadOnlyReason::OpenElsewhere));

	release.send(()).unwrap();
	second.wait_for_open_check();

	assert_eq!(second.read_only(), Some(ReadOnlyReason::AuditFailed));
}

#[test]
fn a_failed_hourly_snapshot_is_reported_without_failing_the_tick() {
	let (_root, dir) = imported("session-hourly-problem");
	let clock = TestClock::new();
	let mut session = TestSession::open(&dir, clock.options()).unwrap();
	session.wait_for_open_check();
	std::fs::remove_dir_all(dir.join("snapshots")).unwrap();
	std::fs::write(dir.join("snapshots"), b"a file where the folder should be").unwrap();
	session.perform(&rename("Everyday")).unwrap();
	clock.advance(TimeDelta::hours(3));

	assert_eq!(session.snapshot_if_due().unwrap(), None);
	assert!(matches!(session.snapshot_problem(), Some(CoreError::Io(_))));

	std::fs::remove_file(dir.join("snapshots")).unwrap();
	assert!(
		session.snapshot_if_due().unwrap().is_some(),
		"the next tick tries again"
	);
	assert!(session.snapshot_problem().is_none());
}

#[test]
fn a_failed_open_snapshot_is_reported_without_blocking_the_budget() {
	// R-REL-3, R-REL-4's rule that safety failures alert and never block.
	let (_root, dir) = imported("session-snapshot-problem");
	std::fs::write(dir.join("snapshots"), b"a file where the folder should be").unwrap();
	let mut session = TestSession::open(&dir, TestClock::new().options()).unwrap();

	assert_eq!(session.wait_for_open_check(), None);

	assert!(
		matches!(session.snapshot_problem(), Some(CoreError::Io(_))),
		"{:?}",
		session.snapshot_problem()
	);
	assert_eq!(session.read_only(), None);
	session.perform(&rename("Still editable")).unwrap();

	std::fs::remove_file(dir.join("snapshots")).unwrap();
	session.snapshot(SnapshotReason::Hourly).unwrap();
	assert!(
		session.snapshot_problem().is_none(),
		"any later snapshot holds the budget as it is now"
	);
}

#[test]
fn a_failed_import_snapshot_stays_reported_after_later_snapshots_work() {
	// R-REL-3, R-REL-4. The snapshots folder is blocked only until the open
	// check runs: the import snapshot fails, the open snapshot works.
	let root = TempDir::new("session-import-snapshot-problem");
	let dir = root.path().join("budget");
	let blocked = dir.join("snapshots");
	let session_thread = std::thread::current().id();
	let fixed = TestClock::new().options().clock;
	let options = SessionOptions {
		clock: Arc::new(move || {
			if std::thread::current().id() == session_thread {
				if !blocked.exists() {
					let _ = std::fs::write(&blocked, b"a file where the folder should be");
				}
			} else {
				let _ = std::fs::remove_file(&blocked);
			}
			fixed()
		}),
		..SessionOptions::default()
	};
	let mut session = TestSession::import_actual_zip(&fixture("small"), &dir, options).unwrap();
	assert_eq!(session.wait_for_open_check(), None);
	assert_eq!(reasons(&session), [SnapshotReason::Open]);
	assert!(
		matches!(session.snapshot_problem(), Some(CoreError::Io(_))),
		"the open snapshot working doesn't hide the import's failure: {:?}",
		session.snapshot_problem()
	);
	assert_eq!(
		session.snapshot_problem_reason(),
		Some(SnapshotReason::Import)
	);

	session.perform(&rename("Everyday")).unwrap();
	session.snapshot(SnapshotReason::Hourly).unwrap();
	assert!(
		session.snapshot_problem().is_some(),
		"no later snapshot holds the budget as it arrived"
	);
	assert_eq!(
		session.snapshot_problem_reason(),
		Some(SnapshotReason::Import)
	);
}

#[test]
fn edits_through_the_store_backend_survive_closing_and_reopening() {
	// R-REL-1, R-REL-5 end to end on SQLite: a command, its undo and its redo
	// each land in the file, and a fresh session loads what memory held.
	let (_root, dir) = imported("session-store-backend");
	let clock = TestClock::new();
	let mut session = Session::<veritas_actual::Store>::open(&dir, clock.options()).unwrap();
	assert_eq!(session.wait_for_open_check(), None);
	let id = first_account(session.data().unwrap());
	let original = session.data().unwrap().accounts[&id].name.clone();

	session.perform(&rename("Everyday")).unwrap();
	let renamed = session.data().unwrap().clone();
	drop(session);
	let reopened = Session::<veritas_actual::Store>::open(&dir, clock.options()).unwrap();
	assert_eq!(reopened.data().unwrap(), &renamed);
	assert_eq!(reopened.data().unwrap().accounts[&id].name, "Everyday");
	drop(reopened);

	let mut session = Session::<veritas_actual::Store>::open(&dir, clock.options()).unwrap();
	session.perform(&rename("Again")).unwrap();
	session.undo().unwrap();
	drop(session);
	let reopened = Session::<veritas_actual::Store>::open(&dir, clock.options()).unwrap();
	assert_eq!(reopened.data().unwrap().accounts[&id].name, "Everyday");
	assert_ne!(original, "Everyday");
}

#[test]
fn the_open_audit_finds_broken_references_and_keeps_the_report_for_the_shell() {
	// R-REL-2: opening an already-imported budget audits it, not only import.
	// A broken reference is reported and left alone; the budget stays
	// writable, because only damage SQLite itself finds makes it read-only.
	let (_root, dir) = imported("session-open-audit");
	sql(
		&dir,
		"UPDATE transactions SET acct = 'no-such-account'
		WHERE id = (SELECT id FROM transactions WHERE tombstone = 0 AND isParent = 0 LIMIT 1);",
	);
	let mut session =
		Session::<veritas_actual::Store>::open(&dir, TestClock::new().options()).unwrap();
	assert!(session.audit_report().is_none());

	assert_eq!(session.wait_for_open_check(), None);

	let report = session.audit_report().unwrap();
	assert!(!report.is_corrupt());
	assert_eq!(report.violations.len(), 1, "{report:?}");
	let violation = &report.violations[0];
	assert_eq!(
		violation.check,
		veritas_actual::Check::MissingReference("account")
	);
	assert_eq!(violation.table, "transactions");
	assert_eq!(violation.related.as_deref(), Some("no-such-account"));
	assert_eq!(session.read_only(), None);
}

#[test]
fn closing_a_shared_session_frees_the_budget_at_once() {
	// R-REL-6: the next window gets the writer lock without waiting for the
	// last reference to the closed session to go away.
	let (_root, dir) = imported("session-close");
	let shared = SharedSession::new(TestSession::open(&dir, TestClock::new().options()).unwrap());
	assert!(matches!(acquire(&dir).unwrap(), Access::ReadOnly(_)));

	shared.close().unwrap();

	assert!(matches!(acquire(&dir).unwrap(), Access::Writer(_)));
	assert!(matches!(
		shared.with(|session| session.data().cloned()),
		Err(CoreError::Invalid(_))
	));
}

#[test]
fn exporting_snapshots_first_and_writes_a_zip_actual_can_import() {
	// R-IO-2, R-REL-3
	let (root, dir) = imported("session-export");
	let clock = TestClock::new();
	let mut session = Session::<veritas_actual::Store>::open(&dir, clock.options()).unwrap();
	session.wait_for_open_check();
	clock.advance(TimeDelta::minutes(5));
	session.perform(&rename("Exported")).unwrap();
	let to = root.path().join("out.zip");

	let report = session.export_actual_zip(&to).unwrap();

	assert!(report.is_clean(), "{report:?}");
	assert!(
		session
			.snapshots()
			.unwrap()
			.iter()
			.any(|snapshot| snapshot.reason == SnapshotReason::Export)
	);
	let again = root.path().join("again");
	let reimported =
		Session::<veritas_actual::Store>::import_actual_zip(&to, &again, clock.options()).unwrap();
	let id = first_account(reimported.data().unwrap());
	assert_eq!(reimported.data().unwrap().accounts[&id].name, "Exported");
}

#[test]
fn a_read_only_window_can_still_export() {
	// R-IO-2: exporting reads the file, so a second window may do it, and it
	// takes no snapshot because it can't write.
	let (root, dir) = imported("session-export-read-only");
	let _writer = Session::<veritas_actual::Store>::open(&dir, TestClock::new().options()).unwrap();
	let mut reader =
		Session::<veritas_actual::Store>::open(&dir, TestClock::new().options()).unwrap();
	assert_eq!(reader.read_only(), Some(ReadOnlyReason::OpenElsewhere));

	reader
		.export_actual_zip(&root.path().join("out.zip"))
		.unwrap();

	assert!(root.path().join("out.zip").is_file());
}

#[test]
fn the_overview_names_the_budget_and_groups_every_live_account() {
	// docs/finance/statements.md ST-9
	let (_root, dir) = imported("session-overview");
	let mut session = TestSession::open(&dir, TestClock::new().options()).unwrap();

	let overview = session.overview().unwrap();

	assert_eq!(overview.budget_name, session.budget_name().unwrap());
	assert_eq!(overview.groups.len(), 4);
	let listed: usize = overview
		.groups
		.iter()
		.map(|group| group.accounts.len())
		.sum();
	let live = session
		.data()
		.unwrap()
		.accounts
		.values()
		.filter(|account| !account.tombstone)
		.count();
	assert!(listed >= live, "{listed} listed, {live} live");
}

fn new_budget(name: &str) -> veritas_domain::NewBudget {
	veritas_domain::NewBudget {
		name: name.to_owned(),
		format: veritas_domain::NumberFormat {
			currency: Some("USD".to_owned()),
			style: veritas_domain::NumberStyle::CommaDot,
			hide_decimals: false,
			symbol_first: true,
			symbol_space: false,
		},
		retirement_401k: true,
		hsa: false,
		accounts: Vec::new(),
	}
}

#[test]
fn a_new_budget_is_built_aside_and_renamed_into_place_before_it_opens() {
	// R-IO-0, PLAN §6.6: no half-made budget is ever visible at its folder.
	let root = TempDir::new("session-create");
	let dir = root.path().join("Household");

	let session = TestSession::create_budget(
		&dir,
		&new_budget("  Household  "),
		TestClock::new().options(),
	)
	.unwrap();

	assert_eq!(session.read_only(), None);
	assert_eq!(session.budget_name().unwrap().as_deref(), Some("Household"));
	assert_eq!(entries(root.path()), ["Household"]);
	assert!(matches!(
		TestSession::create_budget(&dir, &new_budget("Again"), TestClock::new().options()),
		Err(CoreError::Io(_))
	));
	assert!(matches!(
		TestSession::create_budget(
			&root.path().join("Blank"),
			&new_budget("  "),
			TestClock::new().options()
		),
		Err(CoreError::Invalid(_))
	));
	assert_eq!(entries(root.path()), ["Household"]);
}

/// The clock at `instant`, read by somebody whose own date is `today`.
fn at(instant: &str, today: CivilDate) -> SessionOptions {
	let now = DateTime::parse_from_rfc3339(instant).unwrap().to_utc();
	SessionOptions {
		clock: Arc::new(move || now),
		today: Some(today),
		..SessionOptions::default()
	}
}

#[test]
fn a_new_or_imported_budget_uses_the_persons_date_and_not_utcs() {
	let new_years_eve = CivilDate::new(2026, 12, 31).unwrap();
	let new_years_day = CivilDate::new(2027, 1, 1).unwrap();
	let budget = veritas_domain::NewBudget {
		accounts: vec![veritas_domain::NewAccount {
			name: "Everyday".to_owned(),
			kind: veritas_domain::NewAccountKind::Checking,
			starting_balance: Money::from_minor(125_000),
			loan: None,
		}],
		..new_budget("Household")
	};
	for (place, instant, today) in [
		("new-york-evening", "2027-01-01T01:00:00Z", new_years_eve),
		("tokyo-morning", "2026-12-31T22:30:00Z", new_years_day),
	] {
		let root = TempDir::new(&format!("session-date-{place}"));
		let mut made = Session::<veritas_store::WorkingCopy>::create_budget(
			&root.path().join("Made"),
			&budget,
			at(instant, today),
		)
		.unwrap();
		let dates: Vec<CivilDate> = made
			.data()
			.unwrap()
			.transactions
			.values()
			.map(|row| row.date)
			.collect();
		assert_eq!(dates, [today], "{place}");
		let everyday = made.overview().unwrap().groups[0].accounts[0].balance;
		assert_eq!(everyday, Money::from_minor(125_000), "{place}");

		let zip = root.path().join("Made.zip");
		made.export_actual_zip(&zip).unwrap();
		let mut imported = Session::<veritas_store::WorkingCopy>::import_actual_zip(
			&zip,
			&root.path().join("Imported"),
			at(instant, today),
		)
		.unwrap();
		assert_eq!(imported.today(), today, "{place}");
		let everyday = imported.overview().unwrap().groups[0].accounts[0].balance;
		assert_eq!(everyday, Money::from_minor(125_000), "{place}");
	}
}

#[test]
fn a_new_budget_starts_with_its_accounts_in_the_right_groups() {
	// R-IO-0, D8, D56, docs/finance/statements.md ST-9.2: each kind lands in
	// its sidebar group, and what a liability owes is stored negative.
	use veritas_domain::{Money, NewAccount, NewAccountKind};
	use veritas_session::AccountGroupKind;
	let root = TempDir::new("session-create-real");
	let account = |name: &str, kind, typed: i64| NewAccount {
		name: name.to_owned(),
		kind,
		starting_balance: Money::from_minor(typed),
		loan: None,
	};
	let budget = veritas_domain::NewBudget {
		accounts: vec![
			account("Checking", NewAccountKind::Checking, 250_000),
			account("Visa", NewAccountKind::CreditCard, 45_000),
			account("Brokerage", NewAccountKind::Investment, 900_000),
			account("Mortgage", NewAccountKind::Mortgage, 25_000_000),
		],
		hsa: true,
		..new_budget("Household")
	};
	let mut session = Session::<veritas_actual::Store>::create_budget(
		&root.path().join("Household"),
		&budget,
		TestClock::new().options(),
	)
	.unwrap();
	session.wait_for_open_check();

	assert_eq!(session.read_only(), None);
	assert!(
		session.audit_report().unwrap().is_clean(),
		"{:?}",
		session.audit_report()
	);
	let overview = session.overview().unwrap();
	assert_eq!(overview.budget_name.as_deref(), Some("Household"));
	let group = |kind: AccountGroupKind| -> Vec<(String, i64)> {
		overview
			.groups
			.iter()
			.find(|group| group.kind == kind)
			.unwrap()
			.accounts
			.iter()
			.map(|account| (account.name.clone(), account.balance.minor()))
			.collect()
	};
	assert_eq!(
		group(AccountGroupKind::Cash),
		[("Checking".to_owned(), 250_000)]
	);
	assert_eq!(
		group(AccountGroupKind::Credit),
		[("Visa".to_owned(), -45_000)]
	);
	assert_eq!(
		group(AccountGroupKind::Loans),
		[("Mortgage".to_owned(), -25_000_000)]
	);
	let investments = group(AccountGroupKind::Investments);
	assert!(investments.contains(&("Brokerage".to_owned(), 900_000)));
	assert_eq!(
		investments.len(),
		3,
		"the 401(k) and HSA too: {investments:?}"
	);
	let metadata = std::fs::read_to_string(root.path().join("Household/metadata.json")).unwrap();
	assert!(!metadata.contains(".creating"), "{metadata}");
	assert_eq!(entries(root.path()), ["Household"]);
}

#[test]
fn a_cancelled_import_create_or_export_leaves_nothing_behind() {
	// The shell cancels long work when the user closes the sheet.
	let root = TempDir::new("session-cancel");
	let cancel = veritas_session::CancelToken::default();
	cancel.cancel();
	let clock = TestClock::new();

	let imported = TestSession::import_actual_zip_until(
		&fixture("small"),
		&root.path().join("Imported"),
		clock.options(),
		&cancel,
	);
	assert!(
		matches!(imported, Err(CoreError::Cancelled)),
		"{:?}",
		imported.err()
	);
	let created = TestSession::create_budget_until(
		&root.path().join("Created"),
		&new_budget("Created"),
		clock.options(),
		&cancel,
	);
	assert!(
		matches!(created, Err(CoreError::Cancelled)),
		"{:?}",
		created.err()
	);
	assert!(
		entries(root.path()).is_empty(),
		"{:?}",
		entries(root.path())
	);

	let dir = root.path().join("budget");
	veritas_actual::import_actual_zip(&fixture("small"), &dir).unwrap();
	let mut session = TestSession::open(&dir, clock.options()).unwrap();
	let to = root.path().join("out.zip");
	let exported = session.export_actual_zip_until(&to, &ActualExportChoices::default(), &cancel);
	assert!(
		matches!(exported, Err(CoreError::Cancelled)),
		"{:?}",
		exported.err()
	);
	assert_eq!(entries(root.path()), ["budget"]);
}

#[test]
fn setup_accounts_need_a_name_and_a_balance_that_fits() {
	// R-IO-0: checked before the store is asked, so nothing is built.
	let root = TempDir::new("session-create-accounts");
	let clock = TestClock::new();
	let with = |name: &str, typed: i64| veritas_domain::NewBudget {
		accounts: vec![veritas_domain::NewAccount {
			name: name.to_owned(),
			kind: veritas_domain::NewAccountKind::CreditCard,
			starting_balance: veritas_domain::Money::from_minor(typed),
			loan: None,
		}],
		..new_budget("Household")
	};
	assert!(matches!(
		TestSession::create_budget(&root.path().join("a"), &with("  ", 45_000), clock.options()),
		Err(CoreError::Invalid(_))
	));
	for too_large in [i64::MIN, -(1 << 51), 1 << 51, i64::MAX] {
		assert!(
			matches!(
				TestSession::create_budget(
					&root.path().join("b"),
					&with("Visa", too_large),
					clock.options()
				),
				Err(CoreError::Overflow)
			),
			"{too_large}"
		);
	}
	assert!(entries(root.path()).is_empty());
	TestSession::create_budget(
		&root.path().join("c"),
		&with(" Visa ", 45_000),
		clock.options(),
	)
	.unwrap();
	// Actual's limit itself is fine.
	TestSession::create_budget(
		&root.path().join("d"),
		&with("Largest", (1 << 51) - 1),
		clock.options(),
	)
	.unwrap();
}

#[test]
fn a_crashed_writers_journal_is_recovered_before_the_budget_opens() {
	// A writer killed mid-write can leave a journal only a read-write
	// connection may replay. The window holding the lock recovers it first;
	// a window without the lock never tries.
	let (_root, dir) = imported("session-recover");
	let holder = acquire(&dir).unwrap();
	CRASHED_JOURNAL.set(true);
	let refused = TestSession::open(&dir, TestClock::new().options());
	assert!(
		matches!(refused, Err(CoreError::Storage(_))),
		"{:?}",
		refused.err()
	);
	assert_eq!(RECOVERIES.get(), 0);
	drop(holder);

	let session = TestSession::open(&dir, TestClock::new().options()).unwrap();

	CRASHED_JOURNAL.set(false);
	assert_eq!(RECOVERIES.get(), 1);
	assert_eq!(session.read_only(), None);
}

#[test]
fn a_hot_journal_left_by_a_killed_writer_is_rolled_back_when_the_budget_opens() {
	// R-REL-1: a writer dies mid-transaction with pages already spilled into
	// the file. Copying the file and its journal while the transaction is open
	// leaves exactly that. Opening must roll the journal back through
	// veritas_actual::recover_after_crash and load the state from before.
	let (root, dir) = imported("session-hot-journal");
	let before = {
		let mut first =
			Session::<veritas_actual::Store>::open(&dir, TestClock::new().options()).unwrap();
		// Its background check reads the file; let it finish before the writer
		// needs the file to itself.
		first.wait_for_open_check();
		first.data().unwrap().clone()
	};
	let writer = Connection::open(dir.join("db.sqlite")).unwrap();
	writer
		.execute_batch(
			"PRAGMA journal_mode = DELETE;
			PRAGMA cache_size = 1;
			BEGIN IMMEDIATE;
			UPDATE accounts SET name = 'Half written';
			CREATE TABLE spill (x);
			WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 20000)
			INSERT INTO spill SELECT randomblob(100) FROM n;",
		)
		.unwrap();
	let crashed = root.path().join("crashed");
	std::fs::create_dir(&crashed).unwrap();
	for file in ["db.sqlite", "db.sqlite-journal", "metadata.json"] {
		std::fs::copy(dir.join(file), crashed.join(file)).unwrap();
	}
	drop(writer);

	let mut session =
		Session::<veritas_actual::Store>::open(&crashed, TestClock::new().options()).unwrap();

	assert_eq!(session.read_only(), None);
	assert_eq!(session.data().unwrap().accounts, before.accounts);
	assert!(!crashed.join("db.sqlite-journal").exists());
	session.wait_for_open_check();
	assert!(!session.audit_report().unwrap().is_corrupt());
}

#[test]
fn the_cached_envelope_sheet_always_matches_a_fresh_one() {
	// R-PERF-2: commits update the cached sheet incrementally. After every
	// kind of change, and after undo and redo, it must equal a full recompute.
	use veritas_domain::{BudgetCell, Hold, Money};
	use veritas_engine::EnvelopeSheet;
	let (_root, dir) = imported("session-sheet-cache");
	let mut session =
		Session::<veritas_actual::Store>::open(&dir, TestClock::new().options()).unwrap();
	let today = veritas_domain::CivilDate::new(2026, 11, 15).unwrap();
	let check = |session: &mut Session<veritas_actual::Store>, step: &str| {
		session
			.with_sheet(today, |data, cached| {
				let fresh = EnvelopeSheet::compute(data, today)?;
				assert_eq!(cached.months(), fresh.months(), "{step}");
				for month in fresh.months() {
					assert_eq!(cached.month(*month), fresh.month(*month), "{step}: {month}");
				}
				Ok(())
			})
			.unwrap();
	};
	check(&mut session, "opened");
	let (month, category) = session
		.with_sheet(today, |data, sheet| {
			let month = sheet.months()[sheet.months().len() / 2];
			let category = data
				.categories
				.values()
				.find(|c| !c.tombstone && !c.is_income)
				.unwrap()
				.id
				.clone();
			Ok((month, category))
		})
		.unwrap();

	type Step = Box<dyn Fn(&BudgetData) -> Result<Vec<Row>, CoreError>>;
	let steps: Vec<(&str, Step)> = vec![
		(
			"budget",
			Box::new(move |_| {
				Ok(vec![Row::BudgetCell(BudgetCell {
					month,
					category: category.clone(),
					budgeted: Money::from_minor(12_345),
					carryover: false,
					goal: None,
					long_goal: false,
				})])
			}),
		),
		(
			"hold",
			Box::new(move |_| {
				Ok(vec![Row::Hold(Hold {
					month,
					amount: Some(Money::from_minor(500)),
				})])
			}),
		),
		(
			"transaction",
			Box::new(|data: &BudgetData| {
				let mut transaction = data
					.transactions
					.values()
					.find(|t| !t.tombstone && t.category.is_some())
					.unwrap()
					.clone();
				transaction.amount = transaction.amount.checked_sub(Money::from_minor(777))?;
				Ok(vec![Row::Transaction(transaction)])
			}),
		),
		("rename", Box::new(rename_category("Renamed"))),
	];
	for (step, command) in &steps {
		session.perform(command).unwrap();
		check(&mut session, step);
	}
	for step in ["undo 1", "undo 2", "undo 3", "undo 4"] {
		session.undo().unwrap();
		check(&mut session, step);
	}
	for step in ["redo 1", "redo 2"] {
		session.redo().unwrap();
		check(&mut session, step);
	}
}

fn rename_category(to: &'static str) -> impl Fn(&BudgetData) -> Result<Vec<Row>, CoreError> {
	move |data: &BudgetData| {
		let mut category = data
			.categories
			.values()
			.find(|c| !c.tombstone && !c.is_income)
			.unwrap()
			.clone();
		category.name = to.to_owned();
		Ok(vec![Row::Category(category)])
	}
}

/// MIG-1.8: only the upgrade sheet's two settings are written outside undo,
/// so no write there can be clobbered by undo or redo.
#[test]
fn only_the_upgrade_settings_are_written_outside_undo() {
	let (_root, dir) = imported("outside-undo");
	let mut session = TestSession::open(&dir, TestClock::new().options()).unwrap();
	let setting = |key| {
		Row::Setting(veritas_domain::Setting {
			key,
			value: Some("1".to_owned()),
		})
	};
	assert!(matches!(
		session.write_outside_undo(vec![setting(veritas_domain::SettingKey::EntityName)]),
		Err(CoreError::Invalid(_))
	));
	assert!(matches!(
		session.write_outside_undo(vec![
			rename("Outside")(session.data().unwrap())
				.unwrap()
				.remove(0)
		]),
		Err(CoreError::Invalid(_))
	));
	assert!(
		!session
			.data()
			.unwrap()
			.settings
			.contains_key(&veritas_domain::SettingKey::EntityName)
	);
	session
		.write_outside_undo(vec![setting(veritas_domain::SettingKey::MigrationOffered)])
		.unwrap();
	assert!(!session.can_undo(), "the offer is not an undo step");
}
