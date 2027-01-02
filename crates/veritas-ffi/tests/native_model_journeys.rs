#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! D85 Phase C through the exported API: an Actual budget edited natively
//! (goals, tags, bills, account labels, values and cadences), exported to
//! Actual, read by Actual itself and imported again with nothing dropped;
//! and a `.veritas` document an earlier Veritas saved, loaded the way the
//! shell loads one.

#[path = "support/children.rs"]
mod children;

use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;

use veritas_ffi::{
	BillAmount, BillDate, BillDraft, BillFrequency, BillRepeat, BillRepeatEnd, CancelToken, Change,
	Command, EntityKind, FfiError, NewAccount, NewAccountKind, Session, SnapshotKind,
	TransactionDraft, ValueCadence,
};

const TODAY: &str = "2098-06-30";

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
			"ffi-native-model-{label}-{}-{}",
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

fn new_account(session: &Session, name: &str, kind: NewAccountKind) -> String {
	let change = perform(
		session,
		Command::CreateAccount {
			account: NewAccount {
				name: name.to_owned(),
				kind,
				starting_balance: 0,
				loan: None,
				savings_rate: None,
			},
		},
	);
	created(&change, EntityKind::Account)
}

fn add(session: &Session, account: &str, date: &str, amount: i64, payee: Option<&str>) {
	perform(
		session,
		Command::AddTransaction {
			transaction: TransactionDraft {
				id: None,
				account_id: account.to_owned(),
				date: date.to_owned(),
				amount,
				payee_id: payee.map(str::to_owned),
				payee_name: None,
				category_id: None,
				notes: None,
				cleared: true,
				splits: Vec::new(),
			},
		},
	);
}

fn set_value(session: &Session, account: &str, date: &str, value: i64) {
	perform(
		session,
		Command::SetAssetValue {
			account_id: account.to_owned(),
			date: date.to_owned(),
			value,
			note: Some("from the portal".to_owned()),
			today: TODAY.to_owned(),
		},
	);
}

fn small_zip() -> PathBuf {
	Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/small.zip")
}

fn import(zip: &Path, into: &Path) -> Arc<Session> {
	block_on(Session::import_actual_zip(
		text(zip),
		text(into),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap()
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

fn oracle_run(oracle: &Path, args: &[&str], zip: &Path) -> Vec<u8> {
	let output = children::output(
		std::process::Command::new("node")
			.current_dir(oracle)
			.arg("src/main.ts")
			.args(args)
			.arg(zip),
	)
	.expect("node runs");
	assert!(
		output.status.success(),
		"Actual couldn't read {}: {}",
		zip.display(),
		String::from_utf8_lossy(&output.stderr)
	);
	output.stdout
}

fn same_dump(ours: &[u8], theirs: &[u8], label: &str) {
	if ours == theirs {
		return;
	}
	let a: Vec<&[u8]> = ours.split(|&b| b == b'\n').collect();
	let b: Vec<&[u8]> = theirs.split(|&b| b == b'\n').collect();
	let line = a
		.iter()
		.zip(&b)
		.position(|(x, y)| x != y)
		.unwrap_or(a.len().min(b.len()));
	let show = |lines: &[&[u8]]| {
		lines
			.get(line)
			.map(|l| String::from_utf8_lossy(l).into_owned())
			.unwrap_or_else(|| "<end>".to_owned())
	};
	panic!(
		"{label}: dumps differ at line {}\n  first:  {}\n  second: {}",
		line + 1,
		show(&a),
		show(&b)
	);
}

type GoalView = (String, i64, Option<String>, Option<String>, Option<String>);
type ValueView = (String, i64, i64, bool);

/// Everything a person set natively, as the screens read it.
#[derive(Debug, PartialEq)]
struct Native {
	goals: Vec<GoalView>,
	tags: Vec<(String, Option<String>, bool)>,
	bills: Vec<(String, Option<String>, String)>,
	labels: Vec<(String, Option<String>)>,
	values: Vec<(String, Vec<ValueView>)>,
	cadences: Vec<(String, ValueCadence)>,
}

fn native(session: &Session, accounts: &[(&str, &str)]) -> Native {
	let mut goals: Vec<_> = session
		.goals(TODAY.to_owned())
		.unwrap()
		.goals
		.into_iter()
		.map(|goal| {
			(
				goal.name,
				goal.target,
				goal.target_date,
				goal.icon,
				goal.color,
			)
		})
		.collect();
	goals.sort();
	let mut tags: Vec<_> = session
		.tags()
		.unwrap()
		.into_iter()
		.map(|tag| (tag.name, tag.color, tag.hidden))
		.collect();
	tags.sort();
	let mut bills: Vec<_> = session
		.bills(TODAY.to_owned())
		.unwrap()
		.into_iter()
		.map(|bill| (bill.id, bill.name, format!("{:?}", bill.state)))
		.collect();
	bills.sort();
	let by_name = |name: &str| {
		accounts
			.iter()
			.find(|(n, _)| *n == name)
			.map(|(_, id)| (*id).to_owned())
			.unwrap()
	};
	Native {
		goals,
		tags,
		bills,
		labels: accounts
			.iter()
			.map(|(name, id)| {
				(
					(*name).to_owned(),
					session
						.account_type((*id).to_owned(), TODAY.to_owned())
						.unwrap()
						.label,
				)
			})
			.collect(),
		values: ["Brokerage", "House"]
			.iter()
			.map(|name| {
				(
					(*name).to_owned(),
					session
						.asset_values(by_name(name))
						.unwrap()
						.into_iter()
						.map(|v| (v.date, v.value, v.change, v.opening))
						.collect(),
				)
			})
			.collect(),
		cadences: ["Brokerage", "House"]
			.iter()
			.map(|name| {
				(
					(*name).to_owned(),
					session
						.asset_value_status(by_name(name), TODAY.to_owned())
						.unwrap()
						.cadence,
				)
			})
			.collect(),
	}
}

fn account_ids(session: &Session) -> Vec<(String, String)> {
	session
		.accounts()
		.unwrap()
		.accounts
		.into_iter()
		.map(|row| (row.name, row.id))
		.collect()
}

#[test]
fn an_actual_budget_edited_natively_exports_imports_and_exports_again_with_nothing_dropped() {
	let scratch = Scratch::new("round-trip");
	let session = import(&small_zip(), &scratch.join("first"));

	// Goals: one with every field, one retargeted.
	let trip = created(
		&perform(
			&session,
			Command::CreateGoal {
				name: "Trip to Kyoto".to_owned(),
				target: 450_000,
				target_date: Some("2099-04-01".to_owned()),
				icon: Some("airplane".to_owned()),
				color: Some("teal".to_owned()),
			},
		),
		EntityKind::Goal,
	);
	perform(
		&session,
		Command::RetargetGoal {
			goal_id: trip.clone(),
			target: 475_050,
			target_date: Some("2099-05-01".to_owned()),
		},
	);
	perform(
		&session,
		Command::CreateGoal {
			name: "New tires".to_owned(),
			target: 89_999,
			target_date: None,
			icon: None,
			color: None,
		},
	);
	// Tags with a color, hidden, and one deleted.
	for tag in ["hsa-receipts", "reimburse-me", "old-tag"] {
		perform(
			&session,
			Command::CreateTag {
				tag: tag.to_owned(),
			},
		);
	}
	perform(
		&session,
		Command::SetTagColor {
			tag: "hsa-receipts".to_owned(),
			color: Some("#0F8A9A".to_owned()),
		},
	);
	perform(
		&session,
		Command::SetTagsHidden {
			tags: vec!["reimburse-me".to_owned()],
			hidden: true,
		},
	);
	perform(
		&session,
		Command::DeleteTags {
			tags: vec!["old-tag".to_owned()],
		},
	);

	// A bill, paused.
	let checking = new_account(&session, "Everyday", NewAccountKind::Checking);
	let bill = created(
		&perform(
			&session,
			Command::CreateBill {
				bill_id: None,
				bill: BillDraft {
					name: Some("Gym (downtown)".to_owned()),
					payee_id: None,
					account_id: Some(checking.clone()),
					amount: BillAmount::Exact { amount: -4_999 },
					date: BillDate::Repeat {
						repeat: BillRepeat {
							start: "2098-07-05".to_owned(),
							interval: 1,
							frequency: BillFrequency::Monthly,
							patterns: Vec::new(),
							weekend: None,
							end: BillRepeatEnd::Never,
						},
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
		),
		EntityKind::Schedule,
	);
	perform(&session, Command::PauseBill { bill_id: bill });

	// Accounts with labels, values and cadences.
	let brokerage = new_account(&session, "Brokerage", NewAccountKind::Investment);
	let house = new_account(&session, "House", NewAccountKind::Property);
	let car_loan = new_account(&session, "Car loan", NewAccountKind::AutoLoan);
	let to_checking = session
		.payees()
		.unwrap()
		.into_iter()
		.find(|payee| payee.transfer_account_id.as_deref() == Some(checking.as_str()))
		.unwrap()
		.id;
	add(
		&session,
		&brokerage,
		"2098-01-03",
		500_000,
		Some(&to_checking),
	);
	set_value(&session, &brokerage, "2098-01-31", 512_345);
	set_value(&session, &brokerage, "2098-02-28", 512_345);
	set_value(&session, &brokerage, "2098-03-31", 498_000);
	add(
		&session,
		&brokerage,
		"2098-04-10",
		-50_000,
		Some(&to_checking),
	);
	set_value(&session, &brokerage, "2098-04-30", 455_555);
	set_value(&session, &house, "2098-01-15", 42_000_000);
	set_value(&session, &house, "2098-06-01", 43_100_000);
	perform(
		&session,
		Command::SetAssetValueCadence {
			account_id: house.clone(),
			cadence: ValueCadence::Quarterly,
		},
	);
	perform(
		&session,
		Command::SetAccountType {
			account_id: brokerage.clone(),
			label: "retirement".to_owned(),
		},
	);
	let _ = car_loan;

	let ids = account_ids(&session);
	let names: Vec<(&str, &str)> = ids
		.iter()
		.filter(|(name, _)| ["Brokerage", "House", "Car loan", "Everyday"].contains(&name.as_str()))
		.map(|(name, id)| (name.as_str(), id.as_str()))
		.collect();
	let before = native(&session, &names);
	assert_eq!(
		before.values[0].1[1],
		("2098-02-28".to_owned(), 512_345, 0, false),
		"a confirmed value with no change is kept (VAL-3.7)"
	);

	let first = scratch.join("first.zip");
	let findings = block_on(session.export_actual_zip(
		text(&first),
		veritas_ffi::ActualExportOptions::default(),
		CancelToken::new(),
	))
	.unwrap();
	assert!(findings.is_empty(), "{findings:?}");
	session.close().unwrap();

	let back = import(&first, &scratch.join("back"));
	let back_ids = account_ids(&back);
	assert_eq!(back_ids, ids, "every account comes back with its id");
	assert_eq!(
		native(&back, &names),
		before,
		"goals, tags, bills, labels, values and cadences survive the trip"
	);

	let again = scratch.join("again.zip");
	block_on(back.export_actual_zip(
		text(&again),
		veritas_ffi::ActualExportOptions::default(),
		CancelToken::new(),
	))
	.unwrap();
	back.close().unwrap();
	same_dump(
		&veritas_actual::canonical_dump_to_vec(&again).unwrap(),
		&veritas_actual::canonical_dump_to_vec(&first).unwrap(),
		"export, import, export",
	);

	let Some(oracle) = oracle() else {
		return;
	};
	oracle_run(&oracle, &["dump"], &first);
	same_dump(
		&veritas_actual::canonical_dump_to_vec(&first).unwrap(),
		&oracle_run(&oracle, &["dump", "--raw-only"], &first),
		"Actual's reading of the export",
	);
}

// ---- documents an earlier Veritas saved ----

/// What the shell does: write beside the document, then swap it in.
fn save(session: &Session, document: &Path) {
	let temp = document.with_extension("saving");
	let header = session
		.write_document(text(&temp), "Old Mac".to_owned())
		.unwrap();
	std::fs::rename(&temp, document).unwrap();
	session.record_saved(header).unwrap();
}

const UNDO_VERSION_12: &str = include_str!("../../veritas-session/tests/support/undo_v12.sql");

/// Turns a saved document into the file schema 1 or 2 wrote: every Phase C
/// table put back as it was, and no inbox for schema 1.
fn rewind_to_version(document: &Path, version: i64) {
	let inbox = if version < 2 {
		"DROP TABLE ai_proposal_decisions; DROP TABLE ai_proposals;"
	} else {
		""
	};
	let conn = rusqlite::Connection::open(document).unwrap();
	conn.execute_batch(&format!(
		"BEGIN;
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
		CREATE TABLE tags_v1 (id TEXT NOT NULL PRIMARY KEY, name TEXT NOT NULL, color TEXT, description TEXT, hidden INTEGER NOT NULL CHECK (hidden IN (0, 1)), tombstone INTEGER NOT NULL CHECK (tombstone IN (0, 1))) STRICT;
		INSERT INTO tags_v1 SELECT * FROM tags;
		DROP TABLE tags;
		ALTER TABLE tags_v1 RENAME TO tags;
		CREATE TABLE goals_v1 (id TEXT NOT NULL PRIMARY KEY, category_id TEXT NOT NULL, target INTEGER NOT NULL, target_date INTEGER, icon TEXT, color TEXT, status TEXT NOT NULL CHECK (status IN ('active', 'reached', 'closed')), reached_month INTEGER, closed_month INTEGER, released_to_category_id TEXT, released INTEGER, activity_seen_through INTEGER, activity_seen_total INTEGER, close_month_dismissed_available INTEGER) STRICT;
		INSERT INTO goals_v1 SELECT * FROM goals;
		DROP TABLE goals;
		ALTER TABLE goals_v1 RENAME TO goals;
		CREATE TABLE account_meta (account_id TEXT NOT NULL PRIMARY KEY, kind TEXT CHECK (kind IN ('asset', 'liability')), loan_rate_bps INTEGER, loan_payment INTEGER, loan_payment_day INTEGER CHECK (loan_payment_day BETWEEN 0 AND 255), lender TEXT, label TEXT) STRICT;
		INSERT INTO account_meta SELECT t.account_id, t.kind, l.rate_bps, l.payment, l.payment_day, l.lender, t.label FROM account_treatment t LEFT JOIN loan_terms l USING (account_id);
		DROP TABLE account_treatment;
		DROP TABLE loan_terms;
		ALTER TABLE actual_account_types RENAME TO account_types;
		DELETE FROM schema_migrations WHERE version > {version};
		COMMIT;"
	))
	.unwrap();
}

fn schema_version(db: &Path) -> i64 {
	rusqlite::Connection::open_with_flags(db, rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY)
		.unwrap()
		.query_row("SELECT max(version) FROM schema_migrations", [], |row| {
			row.get(0)
		})
		.unwrap()
}

/// A household document as an earlier Veritas saved it: a goal, a tag
/// color, a loan's terms.
fn old_document(scratch: &Scratch) -> PathBuf {
	let session = import(&small_zip(), &scratch.join("old-mac"));
	perform(
		&session,
		Command::CreateGoal {
			name: "Emergency fund".to_owned(),
			target: 1_000_000,
			target_date: None,
			icon: Some("umbrella".to_owned()),
			color: Some("teal".to_owned()),
		},
	);
	perform(
		&session,
		Command::CreateTag {
			tag: "medical".to_owned(),
		},
	);
	perform(
		&session,
		Command::SetTagColor {
			tag: "medical".to_owned(),
			color: Some("#0F8A9A".to_owned()),
		},
	);
	new_account(&session, "Car loan", NewAccountKind::AutoLoan);
	let document = scratch.join("Household.veritas");
	save(&session, &document);
	session.close().unwrap();
	rewind_to_version(&document, 1);
	assert_eq!(schema_version(&document), 1);
	document
}

fn version_changes(session: &Session) -> usize {
	session
		.snapshots()
		.unwrap()
		.into_iter()
		.filter(|snapshot| snapshot.reason == SnapshotKind::VersionChange)
		.count()
}

#[test]
fn loading_an_older_document_moves_it_forward_with_its_goals_tags_and_loans() {
	let scratch = Scratch::new("old-document");
	let document = old_document(&scratch);
	let untouched = std::fs::read(&document).unwrap();
	let session = block_on(Session::load_document(
		text(&document),
		text(&scratch.join("new-mac")),
		"Household".to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	assert!(session.state().unwrap().read_only.is_none());
	let goals = session.goals(TODAY.to_owned()).unwrap().goals;
	assert_eq!(
		goals
			.iter()
			.map(|goal| (goal.name.as_str(), goal.target, goal.icon.as_deref()))
			.collect::<Vec<_>>(),
		[("Emergency fund", 1_000_000, Some("umbrella"))]
	);
	assert!(
		session
			.tags()
			.unwrap()
			.iter()
			.any(|tag| tag.name == "medical" && tag.color.as_deref() == Some("#0F8A9A"))
	);
	let loan = session
		.accounts()
		.unwrap()
		.accounts
		.into_iter()
		.find(|row| row.name == "Car loan")
		.unwrap()
		.id;
	assert_eq!(
		session
			.account_type(loan, TODAY.to_owned())
			.unwrap()
			.label
			.as_deref(),
		Some("auto_loan")
	);
	assert_eq!(
		std::fs::read(&document).unwrap(),
		untouched,
		"loading only reads the document"
	);
	save(&session, &document);
	assert_eq!(
		schema_version(&document),
		12,
		"the next save writes schema 12"
	);
	session.close().unwrap();
}

/// docs/native-format.md and contracts/ffi.md v63: "Opening an older
/// document for editing first takes a snapshot of it (reason
/// `version_change`), then migrates it." The shell opens a document it
/// isn't bound to with `loadDocument`, so that path snapshots the document
/// as the earlier Veritas saved it.
#[test]
fn loading_an_older_document_for_editing_snapshots_it_before_the_move() {
	let scratch = Scratch::new("old-document-snapshot");
	let document = old_document(&scratch);
	let session = block_on(Session::load_document(
		text(&document),
		text(&scratch.join("new-mac")),
		"Household".to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	assert_eq!(
		version_changes(&session),
		1,
		"the restore list holds the budget as the earlier Veritas saved it"
	);
	let before = session
		.snapshots()
		.unwrap()
		.into_iter()
		.find(|snapshot| snapshot.reason == SnapshotKind::VersionChange)
		.unwrap();
	let path = scratch.join("new-mac").join("snapshots").join(&before.id);
	assert_eq!(schema_version(&path), 1);
	session.close().unwrap();
}

#[test]
fn a_read_only_load_of_an_older_document_writes_nothing_to_it() {
	let scratch = Scratch::new("old-document-read-only");
	let document = old_document(&scratch);
	let untouched = std::fs::read(&document).unwrap();
	let modified = std::fs::metadata(&document).unwrap().modified().unwrap();
	let beside = |dir: &Path| -> Vec<String> {
		let mut names: Vec<String> = std::fs::read_dir(dir)
			.unwrap()
			.map(|entry| entry.unwrap().file_name().to_string_lossy().into_owned())
			.collect();
		names.sort();
		names
	};
	let listing = beside(&scratch.0);
	let loaded = block_on(Session::load_document_read_only(
		text(&document),
		text(&scratch.join("look")),
		"Household".to_owned(),
		CancelToken::new(),
	));
	if let Ok(session) = &loaded {
		assert!(session.state().unwrap().read_only.is_some());
		assert!(matches!(
			session.perform(Command::CreateTag {
				tag: "x".to_owned()
			}),
			Err(FfiError::ReadOnly { .. })
		));
	}
	assert_eq!(std::fs::read(&document).unwrap(), untouched);
	assert_eq!(
		std::fs::metadata(&document).unwrap().modified().unwrap(),
		modified
	);
	let mut expected = listing;
	if loaded.is_ok() {
		expected.push("look".to_owned());
		expected.sort();
	}
	assert_eq!(
		beside(&scratch.0),
		expected,
		"nothing else appears beside it"
	);
	if let Ok(session) = loaded {
		session.close().unwrap();
	}
}

/// Values live in the document as the record (schema 7 on): saved on one Mac
/// and loaded on another, every value, change and balance comes back.
#[test]
fn values_saved_in_a_document_load_on_another_mac_with_the_same_balances() {
	let scratch = Scratch::new("document-values");
	let session = import(&small_zip(), &scratch.join("first-mac"));
	let checking = new_account(&session, "Everyday", NewAccountKind::Checking);
	let brokerage = new_account(&session, "Brokerage", NewAccountKind::Investment);
	let to_checking = session
		.payees()
		.unwrap()
		.into_iter()
		.find(|payee| payee.transfer_account_id.as_deref() == Some(checking.as_str()))
		.unwrap()
		.id;
	add(
		&session,
		&brokerage,
		"2098-01-03",
		500_000,
		Some(&to_checking),
	);
	set_value(&session, &brokerage, "2098-01-31", 512_345);
	set_value(&session, &brokerage, "2098-02-28", 512_345);
	add(
		&session,
		&brokerage,
		"2098-03-03",
		-12_345,
		Some(&to_checking),
	);
	set_value(&session, &brokerage, "2098-03-31", 480_001);
	let values = |session: &Session| {
		session
			.asset_values(brokerage.clone())
			.unwrap()
			.into_iter()
			.map(|v| (v.date, v.value, v.change, v.note))
			.collect::<Vec<_>>()
	};
	let balances = |session: &Session| {
		session
			.accounts()
			.unwrap()
			.accounts
			.into_iter()
			.map(|row| (row.id, row.total))
			.collect::<Vec<_>>()
	};
	let before = (values(&session), balances(&session));
	let document = scratch.join("Household.veritas");
	save(&session, &document);
	session.close().unwrap();
	assert_eq!(schema_version(&document), 12);

	let other = block_on(Session::load_document(
		text(&document),
		text(&scratch.join("second-mac")),
		"Household".to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	assert_eq!((values(&other), balances(&other)), before);
	other.close().unwrap();
}

fn june() -> veritas_ffi::Month {
	veritas_ffi::Month {
		year: 2098,
		month: 6,
	}
}

fn budgeted(session: &Session) -> Vec<(String, String, i64)> {
	session
		.budget_month(june(), TODAY.to_owned())
		.unwrap()
		.groups
		.into_iter()
		.filter(|group| !group.is_income)
		.flat_map(|group| group.envelopes)
		.map(|envelope| (envelope.id, envelope.name, envelope.budgeted))
		.collect()
}

fn approve_change(
	session: &Session,
	proposal: &str,
	change: &str,
) -> veritas_ffi::ProposalApproval {
	let card = session
		.proposal(proposal.to_owned(), TODAY.to_owned(), Vec::new())
		.unwrap()
		.cards
		.into_iter()
		.find(|card| card.change_id == change)
		.unwrap();
	assert_eq!(
		card.status,
		veritas_ffi::ProposalCardStatus::Ready,
		"{card:?}"
	);
	session
		.approve_proposal_change(
			proposal.to_owned(),
			change.to_owned(),
			Vec::new(),
			card.fingerprint,
			false,
			TODAY.to_owned(),
		)
		.unwrap()
}

/// Migration 2's inbox through migrations 3 to 7: a real proposal, one change
/// approved before the move and one left pending, which still approves after.
#[test]
fn a_version_2_document_keeps_its_proposal_and_its_pending_change_still_approves() {
	let scratch = Scratch::new("old-inbox");
	let session = import(&small_zip(), &scratch.join("old-mac"));
	let envelopes = budgeted(&session);
	let ((first, first_name, _), (second, second_name, _)) =
		(envelopes[0].clone(), envelopes[1].clone());
	let written = serde_json::json!({
		"format": "veritas.proposal",
		"version": 1,
		"basedOn": {
			"budgetId": session.document_header().unwrap().budget_id,
			"asOf": "2098-06-29T10:00:00Z"
		},
		"title": "Round June",
		"changes": [
			{ "id": "c1", "op": "budget.set", "month": "2098-06",
			  "category": { "categoryId": first, "name": first_name },
			  "amount": "120.00", "reason": "Round it." },
			{ "id": "c2", "op": "budget.set", "month": "2098-06",
			  "category": { "categoryId": second, "name": second_name },
			  "amount": "80.00", "reason": "Round it too." }
		]
	})
	.to_string();
	let proposal = session
		.import_proposal(written, veritas_ffi::ProposalSource::Paste)
		.unwrap()
		.proposal_id;
	assert!(matches!(
		approve_change(&session, &proposal, "c1"),
		veritas_ffi::ProposalApproval::Applied { .. }
	));
	let document = scratch.join("Household.veritas");
	save(&session, &document);
	session.close().unwrap();
	rewind_to_version(&document, 2);
	assert_eq!(schema_version(&document), 2);

	let session = block_on(Session::load_document(
		text(&document),
		text(&scratch.join("new-mac")),
		"Household".to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	assert!(session.state().unwrap().read_only.is_none());
	let listed = session.proposals().unwrap();
	assert_eq!(
		listed
			.iter()
			.map(|summary| (
				summary.id.as_str(),
				summary.title.as_str(),
				summary.approved,
				summary.pending
			))
			.collect::<Vec<_>>(),
		[(proposal.as_str(), "Round June", 1, 1)]
	);
	assert!(matches!(
		approve_change(&session, &proposal, "c2"),
		veritas_ffi::ProposalApproval::Applied { .. }
	));
	let after = budgeted(&session);
	let of = |id: &str| after.iter().find(|(found, ..)| found == id).unwrap().2;
	assert_eq!((of(&first), of(&second)), (12_000, 8_000));
	assert_eq!(session.proposals().unwrap()[0].pending, 0);
}
