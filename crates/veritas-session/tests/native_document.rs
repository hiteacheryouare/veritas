#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! D85 Phase B part 2a: a session on the native working copy, and the
//! document calls the shell's save path makes on it. The shell's coordinated
//! swap is a rename here; the Swift tests cover the coordination itself.

mod support;

use std::path::{Path, PathBuf};

use support::TempDir;
use veritas_domain::{BudgetData, CoreError, ReadOnlyReason, Row};
use veritas_session::native::{
	DocumentCheck, document_transaction_count, read_document_header, set_aside_document,
};
use veritas_session::{CancelToken, Session, SessionOptions, SnapshotReason};
use veritas_store::{DocumentHeader, LINEAGE_LEN, WorkingCopy};

type NativeSession = Session<WorkingCopy>;

fn fixture(name: &str) -> PathBuf {
	Path::new(env!("CARGO_MANIFEST_DIR"))
		.join("../../fixtures/synthetic")
		.join(format!("{name}.zip"))
}

fn imported(root: &TempDir, folder: &str) -> NativeSession {
	NativeSession::import_actual_zip(
		&fixture("small"),
		&root.path().join(folder),
		SessionOptions::default(),
	)
	.unwrap()
}

fn first_account_name(session: &NativeSession) -> String {
	let data = session.data().unwrap();
	data.accounts
		.values()
		.filter(|account| !account.tombstone)
		.min_by(|a, b| a.id.as_str().cmp(b.id.as_str()))
		.unwrap()
		.name
		.clone()
}

fn rename(session: &mut NativeSession, to: &'static str) {
	session
		.perform(&move |data: &BudgetData| {
			let mut account = data
				.accounts
				.values()
				.filter(|account| !account.tombstone)
				.min_by(|a, b| a.id.as_str().cmp(b.id.as_str()))
				.unwrap()
				.clone();
			account.name = to.to_owned();
			Ok(vec![Row::Account(account)])
		})
		.unwrap();
}

fn on_disk(path: &Path) -> DocumentHeader {
	match read_document_header(path).unwrap() {
		DocumentCheck::Valid(header) => header,
		DocumentCheck::Refused(refusal) => panic!("{refusal}"),
	}
}

/// What the shell does: write beside the document, then swap it in.
fn save(session: &mut NativeSession, document: &Path) -> DocumentHeader {
	let temp = document.with_extension("saving");
	let header = session.write_document(&temp, "Test Mac").unwrap();
	std::fs::rename(&temp, document).unwrap();
	session.record_saved(&header).unwrap();
	header
}

#[test]
fn an_imported_budget_saves_to_a_document_and_loads_back_with_its_edits() {
	let root = TempDir::new("native-save");
	let mut session = imported(&root, "wc");
	let document = root.path().join("Household.veritas");
	let first = save(&mut session, &document);
	rename(&mut session, "Saved Checking");
	let second = save(&mut session, &document);
	assert_eq!(second.budget_id, first.budget_id);
	assert_eq!(second.lineage[1], first.generation);
	assert_eq!(on_disk(&document), second);
	assert_eq!(session.document_header().unwrap(), second);
	drop(session);

	let loaded = NativeSession::load_document_until(
		&document,
		&root.path().join("loaded"),
		"Household",
		SessionOptions::default(),
		&CancelToken::default(),
	)
	.unwrap();
	assert_eq!(first_account_name(&loaded), "Saved Checking");
	assert_eq!(loaded.budget_name().unwrap().as_deref(), Some("Household"));
	assert_eq!(
		loaded.document_header().unwrap().generation,
		second.generation
	);
}

#[test]
fn a_file_that_isnt_a_document_is_refused_and_nothing_is_left_behind() {
	let root = TempDir::new("native-refuse");
	let document = root.path().join("Broken.veritas");
	std::fs::write(&document, b"").unwrap();
	assert!(matches!(
		read_document_header(&document).unwrap(),
		DocumentCheck::Refused(refusal) if refusal.may_be_downloading()
	));
	let refused = NativeSession::load_document_until(
		&document,
		&root.path().join("wc"),
		"Broken",
		SessionOptions::default(),
		&CancelToken::default(),
	);
	assert!(matches!(refused, Err(CoreError::Invalid(_))));
	assert_eq!(root.entries(), ["Broken.veritas"]);
}

#[test]
fn a_crash_between_the_swap_and_record_saved_is_recovered_from_the_file() {
	let root = TempDir::new("native-crash-after-swap");
	let mut session = imported(&root, "wc");
	let document = root.path().join("Household.veritas");
	save(&mut session, &document);
	rename(&mut session, "Before the crash");
	let temp = root.path().join("pending.veritas");
	let pending = session.write_document(&temp, "Test Mac").unwrap();
	std::fs::rename(&temp, &document).unwrap();
	drop(session);

	let mut reopened =
		NativeSession::open(&root.path().join("wc"), SessionOptions::default()).unwrap();
	let landed = on_disk(&document);
	assert_eq!(landed.generation, pending.generation);
	assert_ne!(
		reopened.document_header().unwrap().generation,
		landed.generation
	);
	reopened.record_saved(&landed).unwrap();
	assert_eq!(reopened.document_header().unwrap(), landed);
	let next = save(&mut reopened, &document);
	assert_eq!(next.lineage[1], pending.generation);
}

#[test]
fn a_save_that_isnt_from_this_working_copy_is_refused() {
	let root = TempDir::new("native-foreign-save");
	let mut first = imported(&root, "first");
	let mut second = imported(&root, "second");
	let document = root.path().join("First.veritas");
	let header = first.write_document(&document, "Test Mac").unwrap();
	assert!(matches!(
		second.record_saved(&header),
		Err(CoreError::Invalid(_))
	));
	first.record_saved(&header).unwrap();
}

#[test]
fn importing_the_same_zip_twice_gives_two_budgets() {
	let root = TempDir::new("native-two-imports");
	let first = imported(&root, "first");
	let second = imported(&root, "second");
	assert_ne!(
		first.document_header().unwrap().budget_id,
		second.document_header().unwrap().budget_id
	);
}

#[test]
fn a_copy_that_becomes_a_separate_budget_writes_its_new_id_on_its_first_save() {
	let root = TempDir::new("native-copy");
	let mut session = imported(&root, "wc");
	let document = root.path().join("Household.veritas");
	let original = save(&mut session, &document);
	drop(session);
	let copy = root.path().join("Household copy.veritas");
	std::fs::copy(&document, &copy).unwrap();

	let mut adopted = NativeSession::load_document_until(
		&copy,
		&root.path().join("copy-wc"),
		"Household copy",
		SessionOptions::default(),
		&CancelToken::default(),
	)
	.unwrap();
	let minted = adopted.mint_budget_id().unwrap();
	assert_ne!(minted, original.budget_id);
	let saved = save(&mut adopted, &copy);
	assert_eq!(saved.budget_id, minted);
	assert_eq!(on_disk(&document).budget_id, original.budget_id);
}

#[test]
fn restoring_a_snapshot_keeps_the_generation_the_document_has() {
	let root = TempDir::new("native-restore");
	let mut session = imported(&root, "wc");
	let document = root.path().join("Household.veritas");
	let snapshot = session.snapshot(SnapshotReason::BulkEdit).unwrap();
	rename(&mut session, "After the snapshot");
	let saved = save(&mut session, &document);
	session
		.restore(&snapshot.path.file_name().unwrap().to_string_lossy())
		.unwrap();
	assert_ne!(first_account_name(&session), "After the snapshot");
	assert_eq!(session.document_header().unwrap(), saved);
	let next = save(&mut session, &document);
	assert_eq!(next.lineage[1], saved.generation);
}

#[test]
fn a_read_only_window_never_writes_a_document() {
	let root = TempDir::new("native-read-only");
	let writer = imported(&root, "wc");
	let reader = NativeSession::open(&root.path().join("wc"), SessionOptions::default()).unwrap();
	assert_eq!(reader.read_only(), Some(ReadOnlyReason::OpenElsewhere));
	let document = root.path().join("Household.veritas");
	assert!(matches!(
		reader.write_document(&document, "Test Mac"),
		Err(CoreError::ReadOnly(ReadOnlyReason::OpenElsewhere))
	));
	assert!(!document.exists());
	drop(writer);
}

#[test]
fn a_tracking_budget_still_writes_its_document_and_it_loads_back_read_only() {
	let root = TempDir::new("native-tracking");
	drop(imported(&root, "wc"));
	rusqlite::Connection::open(root.path().join("wc/db.sqlite"))
		.unwrap()
		.execute_batch("UPDATE budget SET budget_type = 'tracking' WHERE id = 1")
		.unwrap();
	let session = NativeSession::open(&root.path().join("wc"), SessionOptions::default()).unwrap();
	assert_eq!(session.read_only(), Some(ReadOnlyReason::TrackingBudget));
	let document = root.path().join("Household.veritas");
	let written = session.write_document(&document, "Test Mac").unwrap();
	assert_eq!(on_disk(&document), written);
	drop(session);

	let loaded = NativeSession::load_document_until(
		&document,
		&root.path().join("loaded"),
		"Household",
		SessionOptions::default(),
		&CancelToken::default(),
	)
	.unwrap();
	assert_eq!(loaded.read_only(), Some(ReadOnlyReason::TrackingBudget));
	assert_eq!(
		loaded.document_header().unwrap().generation,
		written.generation
	);
}

#[test]
fn a_new_budget_is_a_native_working_copy_named_for_the_budget() {
	let root = TempDir::new("native-create");
	let budget = veritas_domain::NewBudget {
		name: "Household".to_owned(),
		format: veritas_domain::NumberFormat {
			currency: Some("USD".to_owned()),
			style: veritas_domain::NumberStyle::CommaDot,
			hide_decimals: false,
			symbol_first: true,
			symbol_space: false,
		},
		retirement_401k: false,
		hsa: false,
		accounts: Vec::new(),
	};
	let session =
		NativeSession::create_budget(&root.path().join("wc"), &budget, SessionOptions::default())
			.unwrap();
	assert_eq!(session.read_only(), None);
	assert_eq!(session.budget_name().unwrap().as_deref(), Some("Household"));
	assert!(
		WorkingCopy::open_read_only(
			&root.path().join("wc/db.sqlite"),
			ReadOnlyReason::OpenElsewhere
		)
		.is_ok()
	);
}

#[test]
fn export_replays_the_working_copy_onto_its_origin() {
	let root = TempDir::new("native-export");
	let mut session = imported(&root, "wc");
	rename(&mut session, "Exported Checking");
	let zip = root.path().join("export.zip");
	session.export_actual_zip(&zip).unwrap();
	let unpacked = root.path().join("unpacked");
	veritas_actual::import_actual_zip(&zip, &unpacked).unwrap();
	let store = veritas_actual::Store::open(
		&unpacked.join("db.sqlite"),
		veritas_actual::Access::ReadOnly(ReadOnlyReason::OpenElsewhere),
	)
	.unwrap();
	let data = store.load().unwrap().data;
	assert!(
		data.accounts
			.values()
			.any(|account| account.name == "Exported Checking")
	);
}

fn load_read_only(document: &Path, into: &Path) -> Result<NativeSession, CoreError> {
	NativeSession::load_document_until(
		document,
		into,
		"Household",
		SessionOptions {
			forced_read_only: Some(ReadOnlyReason::OpenOnAnotherMac),
			..SessionOptions::default()
		},
		&CancelToken::default(),
	)
}

/// A saved document whose transactions are a plain one, a split with two
/// children and a deleted plain one: two live transactions, counted once each.
fn document_with_known_transactions(root: &TempDir) -> PathBuf {
	let mut session = imported(root, "source-wc");
	let document = root.path().join("Counted.veritas");
	save(&mut session, &document);
	drop(session);
	let conn = rusqlite::Connection::open(&document).unwrap();
	let account: String = conn
		.query_row("SELECT id FROM accounts LIMIT 1", [], |row| row.get(0))
		.unwrap();
	conn.execute_batch("DELETE FROM transactions").unwrap();
	for (id, split, parent, tombstone) in [
		("plain", "none", None, 0),
		("parent", "parent", None, 0),
		("child-1", "child", Some("parent"), 0),
		("child-2", "child", Some("parent"), 0),
		("deleted", "none", None, 1),
	] {
		conn.execute(
			"INSERT INTO transactions (id, account_id, date, amount, cleared, reconciled, split, parent_id, \
			 starting_balance, sort_order, tombstone) VALUES (?1, ?2, 20260101, -500, 0, 0, ?3, ?4, 0, 1.0, ?5)",
			rusqlite::params![id, account, split, parent, tombstone],
		)
		.unwrap();
	}
	conn.close().unwrap();
	document
}

#[test]
fn a_document_opened_read_only_on_purpose_refuses_every_write_and_leaves_no_trace() {
	let root = TempDir::new("native-forced-read-only");
	let mut source = imported(&root, "source-wc");
	let document = root.path().join("Household.veritas");
	save(&mut source, &document);
	drop(source);

	let mut session = load_read_only(&document, &root.path().join("viewing")).unwrap();
	assert_eq!(session.read_only(), Some(ReadOnlyReason::OpenOnAnotherMac));
	let name = first_account_name(&session);
	assert!(matches!(
		session.perform(&|data: &BudgetData| {
			let mut account = data.accounts.values().next().unwrap().clone();
			account.name = "Nope".to_owned();
			Ok(vec![Row::Account(account)])
		}),
		Err(CoreError::ReadOnly(ReadOnlyReason::OpenOnAnotherMac))
	));
	assert_eq!(first_account_name(&session), name);
	assert!(matches!(
		session.write_document(&root.path().join("Out.veritas"), "Test Mac"),
		Err(CoreError::ReadOnly(ReadOnlyReason::OpenOnAnotherMac))
	));
	assert!(!root.path().join("Out.veritas").exists());

	session.wait_for_open_check();
	assert!(session.snapshots().unwrap().is_empty());
	assert!(
		!root.path().join("viewing/veritas.lock").exists(),
		"a read-only look takes no writer lock"
	);
}

#[test]
fn a_stronger_reason_in_the_file_wins_over_the_chosen_read_only() {
	let root = TempDir::new("native-forced-stronger");
	let mut source = imported(&root, "source-wc");
	let document = root.path().join("Household.veritas");
	save(&mut source, &document);
	drop(source);
	rusqlite::Connection::open(&document)
		.unwrap()
		.execute_batch("UPDATE budget SET budget_type = 'tracking' WHERE id = 1")
		.unwrap();

	let session = load_read_only(&document, &root.path().join("viewing")).unwrap();
	assert_eq!(session.read_only(), Some(ReadOnlyReason::TrackingBudget));
}

#[test]
fn a_transaction_count_is_live_transactions_with_a_split_counted_once() {
	let root = TempDir::new("native-count");
	let document = document_with_known_transactions(&root);
	assert_eq!(document_transaction_count(&document).unwrap(), 2);
	let session = NativeSession::load_document_until(
		&document,
		&root.path().join("counted-wc"),
		"Household",
		SessionOptions::default(),
		&CancelToken::default(),
	)
	.unwrap();
	assert_eq!(session.transaction_count().unwrap(), 2);
}

#[test]
fn counting_a_file_that_isnt_a_document_is_invalid() {
	let root = TempDir::new("native-count-refused");
	let empty = root.path().join("Empty.veritas");
	std::fs::write(&empty, b"").unwrap();
	assert!(matches!(
		document_transaction_count(&empty),
		Err(CoreError::Invalid(_))
	));
	assert_eq!(root.path().read_dir().unwrap().count(), 1);
}

#[test]
fn a_version_set_aside_is_a_separate_budget_that_descends_from_nothing_shared() {
	let root = TempDir::new("native-set-aside");
	let mut source = imported(&root, "source-wc");
	rename(&mut source, "Set Aside Checking");
	let document = root.path().join("Household.veritas");
	let saved = save(&mut source, &document);
	drop(source);
	let before = std::fs::read(&document).unwrap();

	let aside = root.path().join("Household (set aside).veritas");
	let header = set_aside_document(&document, &aside, "Other Mac").unwrap();
	assert_ne!(header.budget_id, saved.budget_id);
	assert_ne!(header.generation, saved.generation);
	assert_eq!(header.lineage[0], header.generation);
	assert_eq!(header.lineage[1..], saved.lineage[..]);
	assert_eq!(header.saved_by.as_deref(), Some("Other Mac"));
	assert!(header.saved_at.is_some());
	assert_eq!(on_disk(&aside), header);
	assert_eq!(std::fs::read(&document).unwrap(), before);
	assert_eq!(
		root.path().read_dir().unwrap().count(),
		3,
		"only the two documents and the working copy: no -wal, -shm or -journal"
	);

	let loaded = NativeSession::load_document_until(
		&aside,
		&root.path().join("aside-wc"),
		"Household (set aside)",
		SessionOptions::default(),
		&CancelToken::default(),
	)
	.unwrap();
	assert_eq!(first_account_name(&loaded), "Set Aside Checking");
	assert_eq!(loaded.document_header().unwrap(), header);
}

#[test]
fn a_full_lineage_set_aside_stays_full() {
	let root = TempDir::new("native-set-aside-long");
	let mut source = imported(&root, "source-wc");
	let document = root.path().join("Household.veritas");
	save(&mut source, &document);
	drop(source);
	let mut lineage = on_disk(&document).lineage;
	lineage.resize_with(LINEAGE_LEN, veritas_store::new_id);
	let conn = rusqlite::Connection::open(&document).unwrap();
	conn.execute(
		"UPDATE document SET lineage = ?1",
		[serde_json::to_string(&lineage).unwrap()],
	)
	.unwrap();
	conn.close().unwrap();
	let header = set_aside_document(&document, &root.path().join("Aside.veritas"), "Mac").unwrap();
	assert_eq!(header.lineage.len(), LINEAGE_LEN);
	assert_eq!(header.lineage[1..], lineage[..LINEAGE_LEN - 1]);
}

#[test]
fn setting_aside_never_overwrites_and_never_adopts_a_bad_file() {
	let root = TempDir::new("native-set-aside-refused");
	let mut source = imported(&root, "source-wc");
	let document = root.path().join("Household.veritas");
	save(&mut source, &document);
	drop(source);

	let taken = root.path().join("Taken.veritas");
	std::fs::write(&taken, b"mine").unwrap();
	assert!(matches!(
		set_aside_document(&document, &taken, "Mac"),
		Err(CoreError::Io(message)) if message.contains("already exists")
	));
	assert_eq!(std::fs::read(&taken).unwrap(), b"mine");

	let empty = root.path().join("Empty.veritas");
	std::fs::write(&empty, b"").unwrap();
	let aside = root.path().join("Aside.veritas");
	assert!(matches!(
		set_aside_document(&empty, &aside, "Mac"),
		Err(CoreError::Invalid(_))
	));
	assert!(!aside.exists());

	let mut damaged = std::fs::read(&document).unwrap();
	let middle = damaged.len() / 2;
	damaged[middle..middle + 4096].fill(0xA5);
	let damaged_file = root.path().join("Damaged.veritas");
	std::fs::write(&damaged_file, damaged).unwrap();
	assert!(matches!(
		set_aside_document(&damaged_file, &aside, "Mac"),
		Err(CoreError::Invalid(_))
	));
	assert!(!aside.exists());
}

const UNDO_VERSION_12: &str = include_str!("support/undo_v12.sql");

/// Turns a current working copy back into one an earlier Veritas (schema 6) wrote.
fn as_schema_6(db: &Path) {
	let conn = rusqlite::Connection::open(db).unwrap();
	conn.execute_batch(UNDO_VERSION_12).unwrap();
	conn.execute_batch(
		"DROP TABLE statement_packets;
		DROP TABLE budget_pins;
		DROP TABLE card_vault;
		DROP TABLE card_secrets;
		DROP TABLE card_moves;
		DROP TABLE cards;
		DROP TABLE report_cards;
		DROP TABLE asset_valuations;
		ALTER TABLE bills DROP COLUMN image;
		ALTER TABLE bills DROP COLUMN filed_as;
		DELETE FROM schema_migrations WHERE version >= 7;",
	)
	.unwrap();
}

/// Takes the `missing` ones of versions 8 to 12 back out of a file, as a
/// build of a branch that didn't have them yet wrote it.
fn without_versions(db: &Path, missing: &[i64]) {
	let conn = rusqlite::Connection::open(db).unwrap();
	for version in missing {
		let undone = match version {
			8 => "ALTER TABLE bills DROP COLUMN image; ALTER TABLE bills DROP COLUMN filed_as;",
			9 => "DROP TABLE report_cards;",
			10 => {
				"DROP TABLE card_vault; DROP TABLE card_secrets; DROP TABLE card_moves; DROP TABLE cards;"
			}
			11 => "DROP TABLE statement_packets; DROP TABLE budget_pins;",
			12 => UNDO_VERSION_12,
			other => panic!("no way back from {other}"),
		};
		conn.execute_batch(undone).unwrap();
		conn.execute(
			"DELETE FROM schema_migrations WHERE version = ?1",
			[version],
		)
		.unwrap();
	}
}

#[test]
fn a_budget_missing_any_of_the_newest_versions_opens_with_all_of_them() {
	let root = TempDir::new("native-any-order");
	let before = {
		let session = imported(&root, "budget");
		session
			.write_document(&root.path().join("whole.veritas"), "Mac")
			.unwrap();
		session.data().unwrap().clone()
	};
	let has_all = |session: &NativeSession, label: &str| {
		assert_eq!(session.read_only(), None, "{label}");
		assert!(*session.data().unwrap() == before, "{label}: same budget");
		let conn = rusqlite::Connection::open(session.dir().join("db.sqlite")).unwrap();
		let applied: String = conn
			.query_row(
				"SELECT group_concat(version, ' ') FROM (SELECT version FROM schema_migrations ORDER BY version)",
				[],
				|row| row.get(0),
			)
			.unwrap();
		assert_eq!(applied, "1 2 3 4 5 6 7 8 9 10 11 12", "{label}");
	};
	let open_without = |choice: usize| {
		let missing: Vec<i64> = [8, 9, 10, 11, 12]
			.into_iter()
			.enumerate()
			.filter_map(|(at, version)| (choice >> at & 1 == 1).then_some(version))
			.collect();

		let dir = root.path().join(format!("folder-{choice}"));
		std::fs::create_dir(&dir).unwrap();
		for file in [veritas_session::DB_FILE, veritas_session::METADATA_FILE] {
			std::fs::copy(root.path().join("budget").join(file), dir.join(file)).unwrap();
		}
		let db = dir.join(veritas_session::DB_FILE);
		without_versions(&db, &missing);
		assert_eq!(
			WorkingCopy::needs_migration(&db).unwrap(),
			!missing.is_empty()
		);
		let session = NativeSession::open(&dir, SessionOptions::default()).unwrap();
		has_all(&session, &format!("a folder without {missing:?}"));

		let document = root.path().join(format!("{choice}.veritas"));
		std::fs::copy(root.path().join("whole.veritas"), &document).unwrap();
		without_versions(&document, &missing);
		let session = NativeSession::load_document_until(
			&document,
			&root.path().join(format!("loaded-{choice}")),
			"Household",
			SessionOptions::default(),
			&CancelToken::default(),
		)
		.unwrap();
		has_all(&session, &format!("a document without {missing:?}"));
	};
	std::thread::scope(|threads| {
		for choice in 0..32 {
			threads.spawn(move || open_without(choice));
		}
	});
}

#[test]
fn an_older_working_copy_is_snapshotted_before_its_schema_moves_forward() {
	// D85 Phase C: the restore list holds the budget as the earlier Veritas left it.
	let root = TempDir::new("native-migrate");
	let dir = root.path().join("budget");
	let name = {
		let session = imported(&root, "budget");
		first_account_name(&session)
	};
	let db = dir.join(veritas_session::DB_FILE);
	as_schema_6(&db);
	assert!(WorkingCopy::needs_migration(&db).unwrap());
	assert!(
		WorkingCopy::open_read_only(&db, ReadOnlyReason::OpenElsewhere).is_err(),
		"a read-only open of an older schema is refused"
	);

	let session = NativeSession::open(&dir, SessionOptions::default()).unwrap();
	assert_eq!(
		first_account_name(&session),
		name,
		"the budget is the same after the move"
	);
	assert!(!WorkingCopy::needs_migration(&db).unwrap());
	let taken: Vec<_> = session
		.snapshots()
		.unwrap()
		.into_iter()
		.filter(|snapshot| snapshot.reason == SnapshotReason::VersionChange)
		.collect();
	assert_eq!(taken.len(), 1, "one snapshot, taken before the migration");
	let held = rusqlite::Connection::open(&taken[0].path).unwrap();
	let version: i64 = held
		.query_row("SELECT max(version) FROM schema_migrations", [], |row| {
			row.get(0)
		})
		.unwrap();
	assert_eq!(version, 6, "the snapshot is the file as it was");
}
