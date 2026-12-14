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
use veritas_session::native::{DocumentCheck, read_document_header};
use veritas_session::{CancelToken, Session, SessionOptions, SnapshotReason};
use veritas_store::{DocumentHeader, WorkingCopy};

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
