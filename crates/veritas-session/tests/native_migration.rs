#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! D85 Phase C: a working copy an earlier Veritas wrote (schema 1) holding
//! goals, tag colors, bill names and odd account treatments, opened by this
//! Veritas. The schema moves to 7 with nothing lost, a `version_change`
//! snapshot of the old file comes first and can be restored, a second open
//! changes nothing, a read-only open writes nothing, and a process killed
//! at any moment of the move leaves the old file and its snapshot whole.

mod support;

use std::io::{BufRead, BufReader, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::mpsc;
use std::time::{Duration, Instant};

use rusqlite::Connection;
use support::TempDir;
use veritas_domain::AccountRate;
use veritas_domain::{
	AccountId, AccountKind, AccountMeta, AccountMetaRow, AiDecisionRow, AiProposal, AiProposalRow,
	BudgetData, CategoryId, CivilDate, Goal, GoalId, GoalStatus, Money, ProposalChangeKey,
	ProposalDecision, ProposalId, ProposalSource, ReadOnlyReason, Row, ScheduleMeta,
	ScheduleMetaRow, Tag, TagId, YearMonth,
};
use veritas_session::packets::{
	PacketContent, PacketPage, StatementPacket, pins, set_pins, set_statement_packet,
};
use veritas_session::{
	DB_FILE, SNAPSHOTS_DIR, Session, SessionOptions, SnapshotReason, list_snapshots,
};
use veritas_store::WorkingCopy;

type NativeSession = Session<WorkingCopy>;

const CRASH_DIR: &str = "VERITAS_MIGRATION_CRASH_DIR";

fn fixture(name: &str) -> PathBuf {
	Path::new(env!("CARGO_MANIFEST_DIR"))
		.join("../../fixtures/synthetic")
		.join(format!("{name}.zip"))
}

fn live_categories(data: &BudgetData) -> Vec<CategoryId> {
	data.categories
		.values()
		.filter(|category| !category.tombstone && !category.is_income)
		.map(|category| category.id.clone())
		.collect()
}

fn live_accounts(data: &BudgetData) -> Vec<AccountId> {
	data.accounts
		.values()
		.filter(|account| !account.tombstone)
		.map(|account| account.id.clone())
		.collect()
}

/// What an earlier Veritas could have written in a household's budget:
/// an active goal with every field set, a closed goal that released its
/// money, tag colors and a hidden tag (and a deleted one), a paused bill
/// with its own name and icon, an auto loan with its terms, a house label,
/// a lender with no kind, and Actual's own account type text.
fn household(data: &BudgetData) -> Vec<Row> {
	let categories = live_categories(data);
	let accounts = live_accounts(data);
	assert!(
		categories.len() >= 3 && accounts.len() >= 3,
		"the fixture is too small"
	);
	let month = |year, month| YearMonth::new(year, month).unwrap();
	let mut rows = vec![
		Row::Goal(Goal {
			id: GoalId::new("goal-emergency-fund"),
			category: categories[0].clone(),
			target: Money::from_minor(1_250_000),
			target_date: Some(CivilDate::new(2027, 12, 31).unwrap()),
			icon: Some("umbrella.fill".to_owned()),
			color: Some("teal".to_owned()),
			status: GoalStatus::Active,
			reached_month: None,
			closed_month: None,
			released_to: None,
			released: None,
			activity_seen_through: Some(month(2026, 11)),
			activity_seen_total: Some(Money::from_minor(-4_200)),
			close_month_dismissed_available: None,
		}),
		Row::Goal(Goal {
			id: GoalId::new("goal-old-laptop"),
			category: categories[1].clone(),
			target: Money::from_minor(180_000),
			target_date: None,
			icon: None,
			color: None,
			status: GoalStatus::Closed,
			reached_month: Some(month(2026, 3)),
			closed_month: Some(month(2026, 5)),
			released_to: Some(categories[2].clone()),
			released: Some(Money::from_minor(1_999)),
			activity_seen_through: None,
			activity_seen_total: None,
			close_month_dismissed_available: Some(Money::from_minor(0)),
		}),
		Row::Tag(Tag {
			id: TagId::new("tag-medical"),
			name: "hsa-receipts-2026".to_owned(),
			color: Some("#0F8A9A".to_owned()),
			description: Some("HSA receipts".to_owned()),
			hidden: false,
			tombstone: false,
		}),
		Row::Tag(Tag {
			id: TagId::new("tag-reimbursable"),
			name: "reimburse-me".to_owned(),
			color: None,
			description: None,
			hidden: true,
			tombstone: false,
		}),
		Row::Tag(Tag {
			id: TagId::new("tag-gone"),
			name: "trip-kyoto-2025".to_owned(),
			color: Some("#23169C".to_owned()),
			description: None,
			hidden: false,
			tombstone: true,
		}),
		Row::AccountRate(AccountRate::first(accounts[0].clone(), 6_490_000).into()),
		Row::AccountMeta(AccountMetaRow {
			account: accounts[0].clone(),
			meta: AccountMeta {
				kind: Some(AccountKind::Liability),
				loan_payment: Some(Money::from_minor(41_200)),
				loan_payment_day: Some(12),
				lender: Some("Lakeshore Credit Union".to_owned()),
				label: Some("auto_loan".to_owned()),
				..AccountMeta::default()
			},
		}),
		Row::AccountMeta(AccountMetaRow {
			account: accounts[1].clone(),
			meta: AccountMeta {
				kind: Some(AccountKind::Asset),
				label: Some("house".to_owned()),
				..AccountMeta::default()
			},
		}),
		Row::AccountMeta(AccountMetaRow {
			account: accounts[2].clone(),
			meta: AccountMeta {
				lender: Some("Grandma".to_owned()),
				label: Some("a-label-from-a-newer-veritas".to_owned()),
				..AccountMeta::default()
			},
		}),
	];
	if let Some(schedule) = data.schedules.values().find(|schedule| !schedule.tombstone) {
		rows.push(Row::ScheduleMeta(ScheduleMetaRow {
			schedule: schedule.id.clone(),
			meta: ScheduleMeta {
				paused: true,
				display_name: Some("Rent (Maple St)".to_owned()),
				icon: Some("🏠".to_owned()),
				..ScheduleMeta::default()
			},
		}));
	}
	rows
}

/// Builds the household natively, then turns its working copy back into
/// the file schema 1 wrote: every Phase C table is put back as it was.
/// Returns the budget as this Veritas loaded it before the rewind.
fn version_1_household(dir: &Path) -> BudgetData {
	older_household(dir, 1)
}

/// The inbox schema 2 added (D87): one proposal with one decision, the text
/// as an AI wrote it. `native_model_journeys` approves a pending change
/// after the move through the exported API.
fn inbox() -> Vec<Row> {
	let proposal = ProposalId::new("proposal-1");
	vec![
		Row::AiProposal(AiProposalRow {
			id: proposal.clone(),
			value: Some(AiProposal {
				id: proposal.clone(),
				source: ProposalSource::Paste,
				received_at: 1_765_000_000_000,
				text: r#"{"format":"veritas.proposal","version":1,"basedOn":{"budgetId":"household","asOf":"2025-12-06T05:46:40Z"},"title":"Round December","changes":[{"id":"c1","op":"budget.set","month":"2025-12","category":{"name":"Groceries"},"amount":"400.00","reason":"Round it."}]}"#
					.to_owned(),
			}),
		}),
		Row::AiDecision(AiDecisionRow {
			key: ProposalChangeKey {
				proposal,
				change: "c1".to_owned(),
			},
			value: Some(ProposalDecision::Approved),
		}),
	]
}

/// The household as the Veritas that wrote schema `version` (1 or 2) left it.
fn older_household(dir: &Path, version: i64) -> BudgetData {
	let mut session =
		NativeSession::import_actual_zip(&fixture("all-features"), dir, SessionOptions::default())
			.unwrap();
	session
		.perform(&|data: &BudgetData| {
			let mut rows = household(data);
			if version >= 2 {
				rows.extend(inbox());
			}
			Ok(rows)
		})
		.unwrap();
	let schedules = session.data().unwrap().schedule_meta.len();
	assert!(schedules > 0, "the fixture has a schedule to name");
	let account = live_accounts(session.data().unwrap())[3].clone();
	drop(session);
	let db = dir.join(DB_FILE);
	Connection::open(&db)
		.unwrap()
		.execute(
			"INSERT OR REPLACE INTO actual_account_types VALUES (?1, 'investment')",
			[account.as_str()],
		)
		.unwrap();
	let mut session = NativeSession::open(dir, SessionOptions::default()).unwrap();
	session.wait_for_open_check();
	let before = session.data().unwrap().clone();
	assert_eq!(
		before.account_types.get(&account).map(String::as_str),
		Some("investment")
	);
	drop(session);
	rewind(&db, version);
	before
}

const UNDO_VERSION_12: &str = include_str!("support/undo_v12.sql");

/// Puts every Phase C table back as it was before migration 3, and drops the
/// inbox too when `version` is 1.
fn rewind(db: &Path, version: i64) {
	let inbox = if version < 2 {
		"DROP TABLE ai_proposal_decisions; DROP TABLE ai_proposals;"
	} else {
		""
	};
	let conn = Connection::open(db).unwrap();
	conn.execute_batch(&format!(
		"PRAGMA wal_checkpoint(TRUNCATE);
		BEGIN;
		{inbox}
		DROP TABLE card_vault;
		DROP TABLE card_secrets;
		DROP TABLE card_moves;
		DROP TABLE cards;
		DROP TABLE asset_valuations;
		DROP TABLE report_cards; DROP TABLE statement_packets; DROP TABLE budget_pins;
		{UNDO_VERSION_12}
		ALTER TABLE bills DROP COLUMN image;
		ALTER TABLE bills DROP COLUMN filed_as;
		ALTER TABLE bills RENAME TO schedule_meta;
		CREATE TABLE tags_v1 (
			id TEXT NOT NULL PRIMARY KEY,
			name TEXT NOT NULL,
			color TEXT,
			description TEXT,
			hidden INTEGER NOT NULL CHECK (hidden IN (0, 1)),
			tombstone INTEGER NOT NULL CHECK (tombstone IN (0, 1))
		) STRICT;
		INSERT INTO tags_v1 SELECT * FROM tags;
		DROP TABLE tags;
		ALTER TABLE tags_v1 RENAME TO tags;
		CREATE TABLE goals_v1 (
			id TEXT NOT NULL PRIMARY KEY,
			category_id TEXT NOT NULL,
			target INTEGER NOT NULL,
			target_date INTEGER,
			icon TEXT,
			color TEXT,
			status TEXT NOT NULL CHECK (status IN ('active', 'reached', 'closed')),
			reached_month INTEGER,
			closed_month INTEGER,
			released_to_category_id TEXT,
			released INTEGER,
			activity_seen_through INTEGER,
			activity_seen_total INTEGER,
			close_month_dismissed_available INTEGER
		) STRICT;
		INSERT INTO goals_v1 SELECT * FROM goals;
		DROP TABLE goals;
		ALTER TABLE goals_v1 RENAME TO goals;
		CREATE TABLE account_meta (
			account_id TEXT NOT NULL PRIMARY KEY,
			kind TEXT CHECK (kind IN ('asset', 'liability')),
			loan_rate_bps INTEGER,
			loan_payment INTEGER,
			loan_payment_day INTEGER CHECK (loan_payment_day BETWEEN 0 AND 255),
			lender TEXT,
			label TEXT
		) STRICT;
		INSERT INTO account_meta
			SELECT t.account_id, t.kind, l.rate_bps, l.payment, l.payment_day, l.lender, t.label
			FROM account_treatment t LEFT JOIN loan_terms l USING (account_id);
		DROP TABLE account_treatment;
		DROP TABLE loan_terms;
		ALTER TABLE actual_account_types RENAME TO account_types;
		DELETE FROM schema_migrations WHERE version > {version};
		COMMIT;"
	))
	.unwrap();
}

fn schema_version(db: &Path) -> i64 {
	Connection::open(db)
		.unwrap()
		.query_row("SELECT max(version) FROM schema_migrations", [], |row| {
			row.get(0)
		})
		.unwrap()
}

fn version_changes(dir: &Path) -> Vec<veritas_session::Snapshot> {
	list_snapshots(&dir.join(SNAPSHOTS_DIR))
		.unwrap()
		.into_iter()
		.filter(|snapshot| snapshot.reason == SnapshotReason::VersionChange)
		.collect()
}

fn digest(path: &Path) -> Vec<u8> {
	std::fs::read(path).unwrap()
}

#[test]
fn a_version_1_household_moves_to_the_latest_version_with_nothing_lost() {
	let root = TempDir::new("migrate-household");
	let dir = root.path().join("budget");
	let before = version_1_household(&dir);
	let db = dir.join(DB_FILE);
	assert_eq!(schema_version(&db), 1);
	let old_file = digest(&db);

	let mut session = NativeSession::open(&dir, SessionOptions::default()).unwrap();
	session.wait_for_open_check();
	assert_eq!(session.read_only(), None);
	assert_eq!(schema_version(&db), 12);
	let after = session.data().unwrap().clone();
	assert_eq!(after.goals, before.goals, "goals");
	assert_eq!(after.tags, before.tags, "tags, deleted ones included");
	assert_eq!(after.schedule_meta, before.schedule_meta, "bills");
	assert_eq!(
		after.account_meta, before.account_meta,
		"account treatment and loan terms"
	);
	assert_eq!(
		after.account_types, before.account_types,
		"Actual's account type"
	);
	assert!(
		after == before,
		"the whole budget is the same after the move"
	);

	let taken = version_changes(&dir);
	assert_eq!(taken.len(), 1, "one snapshot, before the move");
	assert_eq!(
		schema_version(&taken[0].path),
		1,
		"the snapshot is the file the earlier Veritas left"
	);
	let held = Connection::open(&taken[0].path).unwrap();
	let terms: (i64, i64, String) = held
		.query_row(
			"SELECT loan_rate_bps, loan_payment, lender FROM account_meta WHERE label = 'auto_loan'",
			[],
			|row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
		)
		.unwrap();
	assert_eq!(terms, (649, 41_200, "Lakeshore Credit Union".to_owned()));
	drop(held);
	assert_ne!(digest(&db), old_file);
}

/// A budget saved by the Veritas that added the inbox (schema 2) moves
/// through migrations 3 to 7 with its proposals and decisions intact.
#[test]
fn a_version_2_budget_keeps_its_inbox_through_the_phase_c_migrations() {
	let root = TempDir::new("migrate-inbox");
	let dir = root.path().join("budget");
	let before = older_household(&dir, 2);
	let db = dir.join(DB_FILE);
	assert_eq!(schema_version(&db), 2);
	let rows = |query: &str| -> Vec<String> {
		let conn = Connection::open(&db).unwrap();
		let mut statement = conn.prepare(query).unwrap();
		statement
			.query_map([], |row| row.get(0))
			.unwrap()
			.map(Result::unwrap)
			.collect()
	};
	let proposals =
		"SELECT id || '|' || source || '|' || received_at || '|' || text FROM ai_proposals";
	let decisions =
		"SELECT proposal_id || '|' || change_id || '|' || decision FROM ai_proposal_decisions";
	let held = (rows(proposals), rows(decisions));
	assert_eq!(held.1, ["proposal-1|c1|approved"]);

	let mut session = NativeSession::open(&dir, SessionOptions::default()).unwrap();
	session.wait_for_open_check();
	assert_eq!(session.read_only(), None);
	assert_eq!(schema_version(&db), 12);
	let after = session.data().unwrap().clone();
	assert_eq!(after.ai_proposals.len(), 1);
	assert_eq!(
		after.ai_proposals, before.ai_proposals,
		"the proposal as received"
	);
	assert_eq!(after.ai_decisions, before.ai_decisions, "its decision");
	assert!(
		after == before,
		"the whole budget is the same after the move"
	);
	drop(session);
	assert_eq!((rows(proposals), rows(decisions)), held);

	let taken = version_changes(&dir);
	assert_eq!(taken.len(), 1);
	assert_eq!(
		schema_version(&taken[0].path),
		2,
		"the snapshot is the schema 2 file"
	);
}

fn packet(words: &str) -> StatementPacket {
	StatementPacket {
		pages: vec![PacketPage {
			id: "1".to_owned(),
			content: PacketContent::Preface {
				text: words.to_owned(),
			},
		}],
		..StatementPacket::default()
	}
}

fn packet_in(data: &BudgetData) -> Option<StatementPacket> {
	StatementPacket::from_stored(&data.statement_packets[&2031])
}

#[test]
fn a_snapshot_from_before_packets_and_pins_leaves_the_budgets_own() {
	let root = TempDir::new("restore-packets");
	let dir = root.path().join("budget");
	older_household(&dir, 2);
	let mut session = NativeSession::open(&dir, SessionOptions::default()).unwrap();
	session.wait_for_open_check();
	let id = |path: &Path| path.file_name().unwrap().to_str().unwrap().to_owned();
	let older = id(&version_changes(&dir)[0].path);
	let write = |session: &mut NativeSession, text: &str, pins: &[&str]| {
		let pins: Vec<String> = pins.iter().map(|pin| (*pin).to_owned()).collect();
		session
			.perform(&|data: &BudgetData| {
				let mut rows = set_statement_packet(data, 2031, Some(&packet(text)))?;
				rows.extend(set_pins(data, &pins));
				Ok(rows)
			})
			.unwrap();
	};
	let kept = |session: &NativeSession| {
		let data = session.data().unwrap();
		(data.statement_packets.clone(), pins(data))
	};
	write(&mut session, "First words", &["goal:g", "report:netProfit"]);
	let first = kept(&session);

	let goals = session.data().unwrap().goals.clone();
	session.restore(&older).unwrap();
	assert_eq!(kept(&session), first);
	assert_eq!(session.data().unwrap().goals, goals);
	assert!(!session.can_undo());
	session.reload().unwrap();
	assert_eq!(kept(&session), first, "on disk too");

	write(&mut session, "Later words", &["goal:h"]);
	let newer = session
		.snapshots()
		.unwrap()
		.into_iter()
		.find(|snapshot| snapshot.reason == SnapshotReason::Restore)
		.unwrap();
	session.restore(&id(&newer.path)).unwrap();
	assert_eq!(
		kept(&session),
		first,
		"a snapshot that holds them brings back its own"
	);
}

#[test]
fn a_snapshot_from_just_before_packets_or_pins_moved_in_leaves_them() {
	let root = TempDir::new("restore-moved");
	let dir = root.path().join("budget");
	older_household(&dir, 2);
	let mut session = NativeSession::open(&dir, SessionOptions::default()).unwrap();
	session.wait_for_open_check();
	let id = |path: &Path| path.file_name().unwrap().to_str().unwrap().to_owned();
	let before =
		|session: &mut NativeSession| id(&session.snapshot(SnapshotReason::Import).unwrap().path);
	let nothing = before(&mut session);
	session
		.perform(&|data: &BudgetData| Ok(set_pins(data, &["goal:g".to_owned()])))
		.unwrap();
	let only_pins = before(&mut session);
	session
		.perform(&|data: &BudgetData| {
			let mut rows = set_statement_packet(data, 2031, Some(&packet("First words")))?;
			rows.extend(set_pins(data, &["goal:h".to_owned()]));
			Ok(rows)
		})
		.unwrap();

	session.restore(&nothing).unwrap();
	let data = session.data().unwrap();
	assert_eq!(packet_in(data), Some(packet("First words")));
	assert_eq!(pins(data), ["goal:h"]);

	session.restore(&only_pins).unwrap();
	session.reload().unwrap();
	let data = session.data().unwrap();
	assert_eq!(packet_in(data), Some(packet("First words")));
	assert_eq!(pins(data), ["goal:g"], "the snapshot's own pins");
}

#[test]
fn opening_again_changes_nothing_and_the_version_change_snapshot_restores() {
	let root = TempDir::new("migrate-again");
	let dir = root.path().join("budget");
	let before = version_1_household(&dir);
	let db = dir.join(DB_FILE);
	{
		let mut session = NativeSession::open(&dir, SessionOptions::default()).unwrap();
		session.wait_for_open_check();
	}
	let migrations = || -> Vec<i64> {
		let conn = Connection::open(&db).unwrap();
		let mut statement = conn
			.prepare("SELECT version FROM schema_migrations ORDER BY version")
			.unwrap();
		statement
			.query_map([], |row| row.get(0))
			.unwrap()
			.map(Result::unwrap)
			.collect()
	};
	let first = migrations();
	assert_eq!(first, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]);

	let mut session = NativeSession::open(&dir, SessionOptions::default()).unwrap();
	session.wait_for_open_check();
	assert_eq!(migrations(), first, "no migration runs twice");
	assert_eq!(version_changes(&dir).len(), 1, "and no second snapshot");
	assert!(session.data().unwrap() == &before);

	// The snapshot is a real safety net: restoring it brings back the old
	// file, which the reopen moves forward again to the same budget.
	let snapshot = version_changes(&dir).remove(0);
	let name = snapshot
		.path
		.file_name()
		.unwrap()
		.to_string_lossy()
		.into_owned();
	session
		.perform(&|data: &BudgetData| {
			let mut tag = data.tags[&TagId::new("tag-medical")].clone();
			tag.color = Some("#000000".to_owned());
			Ok(vec![Row::Tag(tag)])
		})
		.unwrap();
	session.restore(&name).unwrap();
	assert_eq!(schema_version(&db), 12);
	assert!(
		session.data().unwrap() == &before,
		"the restored budget is the one before the move"
	);
}

#[test]
fn a_read_only_open_of_a_version_1_copy_writes_nothing() {
	let root = TempDir::new("migrate-read-only");
	let dir = root.path().join("budget");
	version_1_household(&dir);
	let db = dir.join(DB_FILE);
	let listing = support::entries(&dir);
	let old_file = digest(&db);
	let snapshots = list_snapshots(&dir.join(SNAPSHOTS_DIR)).unwrap().len();

	let opened = NativeSession::open(
		&dir,
		SessionOptions {
			forced_read_only: Some(ReadOnlyReason::OpenOnAnotherMac),
			..SessionOptions::default()
		},
	);
	assert!(
		opened.is_err(),
		"an older schema can't be read without moving it"
	);
	assert_eq!(digest(&db), old_file, "the file is untouched");
	assert_eq!(schema_version(&db), 1);
	assert_eq!(support::entries(&dir), listing, "nothing appears beside it");
	assert_eq!(
		list_snapshots(&dir.join(SNAPSHOTS_DIR)).unwrap().len(),
		snapshots,
		"and no snapshot is taken"
	);
}

fn say(line: &str) {
	println!("\nmigrate-{line}");
	std::io::stdout().flush().unwrap();
}

#[test]
#[ignore = "helper process, spawned and killed by the migration crash harness"]
fn open_until_killed() {
	let Some(dir) = std::env::var_os(CRASH_DIR) else {
		return;
	};
	say("opening");
	let session = NativeSession::open(Path::new(&dir), SessionOptions::default()).unwrap();
	say("opened");
	drop(session);
	loop {
		std::thread::park();
	}
}

/// Starts the helper on `dir` and kills it `delay` after it begins to open
/// the budget, so a slow process start never moves the kill. Returns how
/// long the open took when it finished before the kill.
fn open_and_kill(dir: &Path, delay: Duration) -> Option<Duration> {
	let mut child = Command::new(std::env::current_exe().unwrap())
		.args([
			"--exact",
			"open_until_killed",
			"--ignored",
			"--nocapture",
			"--test-threads=1",
		])
		.env(CRASH_DIR, dir)
		.stdin(Stdio::null())
		.stdout(Stdio::piped())
		.stderr(Stdio::null())
		.spawn()
		.unwrap();
	let stdout = child.stdout.take().unwrap();
	let (heard, events) = mpsc::channel();
	let reader = std::thread::spawn(move || {
		for line in BufReader::new(stdout).lines().map_while(Result::ok) {
			if let Some(event) = line.strip_prefix("migrate-") {
				let _ = heard.send((event.to_owned(), Instant::now()));
			}
		}
	});
	let opening = match events.recv_timeout(Duration::from_secs(300)) {
		Ok((event, at)) if event == "opening" => at,
		other => {
			let _ = child.kill();
			panic!("the helper never began to open the budget: {other:?}");
		}
	};
	let finished = match events.recv_timeout(delay) {
		Ok((event, at)) if event == "opened" => Some(at - opening),
		_ => None,
	};
	child.kill().unwrap();
	child.wait().unwrap();
	reader.join().unwrap();
	finished
}

/// How long the helper takes to open a fresh copy, so the kills spread
/// over the whole open.
fn time_to_open(template: &Path, scratch: &Path) -> Duration {
	let dir = scratch.join("timing");
	copy_budget(template, &dir);
	let took = open_and_kill(&dir, Duration::from_secs(300)).expect("the helper opens the budget");
	std::fs::remove_dir_all(&dir).unwrap();
	took
}

fn copy_budget(from: &Path, to: &Path) {
	std::fs::create_dir_all(to).unwrap();
	for name in [DB_FILE, veritas_session::METADATA_FILE] {
		std::fs::copy(from.join(name), to.join(name)).unwrap();
	}
}

struct Moments(u64);

impl Moments {
	fn up_to(&mut self, longest: Duration) -> Duration {
		self.0 ^= self.0 << 13;
		self.0 ^= self.0 >> 7;
		self.0 ^= self.0 << 17;
		let longest = u64::try_from(longest.as_micros())
			.unwrap_or(u64::MAX)
			.max(1);
		Duration::from_micros(self.0 % longest)
	}
}

/// Kills the helper `delay` after it begins to open a fresh copy of
/// `template` in `dir`, checks the file is wholly one schema or the other,
/// and that it reopens as `before`. Returns the schema it was left at, and
/// how long the open took when it finished first.
fn kill_and_check(
	template: &Path,
	dir: &Path,
	before: &BudgetData,
	label: &str,
	delay: Duration,
) -> (i64, Option<Duration>) {
	copy_budget(template, dir);
	let db = dir.join(DB_FILE);
	let took = open_and_kill(dir, delay);

	let version = schema_version(&db);
	let conn = Connection::open(&db).unwrap();
	let tables = |name: &str| -> i64 {
		conn.query_row(
			"SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = ?1",
			[name],
			|row| row.get(0),
		)
		.unwrap()
	};
	match version {
		1 => assert_eq!(
			(tables("account_meta"), tables("asset_valuations")),
			(1, 0),
			"{label}: a schema 1 file is all schema 1"
		),
		12 => {
			assert_eq!(
				(tables("account_meta"), tables("asset_valuations")),
				(0, 1),
				"{label}: a schema 12 file is all schema 12"
			);
			assert_eq!(
				version_changes(dir).len(),
				1,
				"{label}: a moved file has its snapshot"
			);
		}
		other => panic!("{label}: the file stopped at schema {other}"),
	}
	drop(conn);
	for snapshot in version_changes(dir) {
		let held = Connection::open(&snapshot.path).unwrap();
		let verdict: String = held
			.query_row("PRAGMA quick_check", [], |row| row.get(0))
			.unwrap();
		assert_eq!(verdict, "ok", "{label}: a listed snapshot is whole");
		assert_eq!(schema_version(&snapshot.path), 1, "{label}");
	}

	let mut session = NativeSession::open(dir, SessionOptions::default()).unwrap();
	session.wait_for_open_check();
	assert!(
		session.data().unwrap() == before,
		"{label}: the budget reopens as it was"
	);
	assert_eq!(schema_version(&db), 12);
	drop(session);
	std::fs::remove_dir_all(dir).unwrap();
	(version, took)
}

/// Where the kills left the file, and the shortest delay that still found it
/// moved: a kill before the move has to land sooner than that.
struct Seen {
	old: usize,
	moved: usize,
	finished: usize,
	earliest_move: Duration,
}

impl Seen {
	fn new() -> Self {
		Seen {
			old: 0,
			moved: 0,
			finished: 0,
			earliest_move: Duration::from_secs(300),
		}
	}

	fn tally(&mut self, version: i64, delay: Duration, took: Option<Duration>) -> Option<Duration> {
		if version == 1 {
			self.old += 1;
		} else {
			self.moved += 1;
			self.earliest_move = self.earliest_move.min(delay);
		}
		if let Some(took) = took {
			self.finished += 1;
			self.earliest_move = self.earliest_move.min(took);
		}
		took
	}
}

#[test]
fn a_process_killed_while_moving_the_schema_leaves_the_old_file_and_its_snapshot_whole() {
	const EXTRA_KILLS: usize = 40;
	let kills: usize = std::env::var("VERITAS_CRASH_KILLS")
		.ok()
		.and_then(|kills| kills.parse().ok())
		.unwrap_or(20);
	let root = TempDir::new("migrate-crash");
	let template = root.path().join("template");
	let before = version_1_household(&template);
	let mut window = time_to_open(&template, root.path()).mul_f64(1.3);
	let mut moments = Moments(0x2545_F491_4F6C_DD1D);
	let mut seen = Seen::new();

	for kill in 0..kills {
		// The first kill lands as the open begins and the second after it
		// ends; the rest land at random over the open as this machine is
		// running it now.
		let delay = match kill {
			0 => Duration::ZERO,
			1 => Duration::from_secs(300),
			_ => moments.up_to(window),
		};
		let dir = root.path().join(format!("kill-{kill}"));
		let (version, took) =
			kill_and_check(&template, &dir, &before, &format!("kill {kill}"), delay);
		if let Some(took) = seen.tally(version, delay, took) {
			window = window.min(took.mul_f64(1.3)).max(took);
		}
	}

	// On a busy machine the move can beat every kill. Keep killing sooner,
	// halving the latest moment each time, until both sides are seen.
	let mut extra = 0;
	let mut latest = seen.earliest_move;
	while (seen.old == 0 || seen.moved == 0) && extra < EXTRA_KILLS {
		let delay = if seen.old == 0 {
			latest /= 2;
			moments.up_to(latest)
		} else {
			Duration::from_secs(300)
		};
		let dir = root.path().join(format!("extra-{extra}"));
		let label = format!("extra kill {extra}");
		let (version, took) = kill_and_check(&template, &dir, &before, &label, delay);
		seen.tally(version, delay, took);
		latest = latest.min(seen.earliest_move);
		extra += 1;
	}

	let Seen {
		old,
		moved,
		finished,
		earliest_move,
	} = seen;
	eprintln!(
		"migration crash harness: {kills} kills and {extra} extra in {window:?}: {old} left at schema 1, {moved} moved, {finished} finished opening, earliest move seen {earliest_move:?}"
	);
	assert!(
		old > 0 && moved > 0,
		"the kills landed on both sides of the move, within {EXTRA_KILLS} extra kills"
	);
}
