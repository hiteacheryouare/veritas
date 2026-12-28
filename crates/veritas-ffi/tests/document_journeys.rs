#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! A budget that lives as a `.veritas` file (D85 Phase B part 2a), driven
//! through the exported API the way Swift's save path drives it, with
//! Actual's own reading of the export as the verdict (R-IO-2) wherever the
//! oracle is installed. The shell's coordinated swap is a rename here.

#[path = "support/children.rs"]
mod children;

use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;

use serde_json::Value;
use veritas_ffi::{
	CancelToken, Command, DocumentHeader, FfiError, NewAccount, NewAccountKind, ReadOnlyKind,
	Session, document_transaction_count, set_aside_document,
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
			"ffi-documents-{label}-{}-{}",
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

fn add_account(session: &Session, name: &str) {
	session
		.perform(Command::CreateAccount {
			account: NewAccount {
				name: name.to_owned(),
				kind: NewAccountKind::Checking,
				starting_balance: 12_500,
				loan: None,
				savings_rate: None,
			},
		})
		.unwrap();
}

/// What the shell does: write in a temp folder, swap it in, then record it.
fn save(session: &Session, document: &Path, device: &str) -> DocumentHeader {
	let temp = document.with_extension("saving");
	let header = session
		.write_document(text(&temp), device.to_owned())
		.unwrap();
	std::fs::rename(&temp, document).unwrap();
	session.record_saved(header.clone()).unwrap();
	header
}

fn load(document: &Path, into: &Path) -> Arc<Session> {
	block_on(Session::load_document(
		text(document),
		text(into),
		"Household".to_owned(),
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

/// The oracle's full dump imports the zip with Actual's own `importBudget`,
/// so a zero exit is Actual accepting it.
fn actual_reads(oracle: &Path, zip: &Path) -> Value {
	let output = children::output(
		std::process::Command::new("node")
			.current_dir(oracle)
			.arg("src/main.ts")
			.arg("dump")
			.arg(zip),
	)
	.expect("node runs");
	assert!(
		output.status.success(),
		"Actual couldn't import {}: {}",
		zip.display(),
		String::from_utf8_lossy(&output.stderr)
	);
	serde_json::from_slice(&output.stdout).unwrap()
}

fn live_account_names(dump: &Value) -> Vec<String> {
	let mut names: Vec<String> = dump["tables"]["accounts"]["rows"]
		.as_array()
		.unwrap()
		.iter()
		.filter(|row| row["tombstone"].as_i64() != Some(1))
		.map(|row| row["name"].as_str().unwrap().to_owned())
		.collect();
	names.sort();
	names
}

#[test]
fn a_budget_saved_on_one_mac_and_edited_on_another_exports_a_zip_actual_imports() {
	let scratch = Scratch::new("two-macs");
	let zip = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/small.zip");
	let document = scratch.join("Household.veritas");

	let first = block_on(Session::import_actual_zip(
		text(&zip),
		text(&scratch.join("first-mac")),
		"2026-11-18".to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	add_account(&first, "From the first Mac");
	save(&first, &document, "First Mac");
	first.close().unwrap();

	let second = load(&document, &scratch.join("second-mac"));
	add_account(&second, "From the second Mac");
	let saved = save(&second, &document, "Second Mac");
	assert_eq!(second.document_header().unwrap(), saved);
	let exported = scratch.join("export.zip");
	block_on(second.export_actual_zip(
		text(&exported),
		veritas_ffi::ActualExportOptions::default(),
		CancelToken::new(),
	))
	.unwrap();
	second.close().unwrap();

	let Some(oracle) = oracle() else {
		return;
	};
	let names = live_account_names(&actual_reads(&oracle, &exported));
	for name in ["From the first Mac", "From the second Mac"] {
		assert!(
			names.iter().any(|n| n == name),
			"{name} missing from {names:?}"
		);
	}
	let original = live_account_names(&actual_reads(&oracle, &zip));
	assert_eq!(names.len(), original.len() + 2, "{names:?}");
}

#[test]
fn a_copy_that_became_a_separate_budget_exports_a_zip_actual_imports() {
	let scratch = Scratch::new("copy");
	let zip = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/small.zip");
	let original = scratch.join("Household.veritas");
	let session = block_on(Session::import_actual_zip(
		text(&zip),
		text(&scratch.join("original")),
		"2026-11-18".to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	let first = save(&session, &original, "Test Mac");
	session.close().unwrap();
	let copy = scratch.join("Household copy.veritas");
	std::fs::copy(&original, &copy).unwrap();

	let separate = load(&copy, &scratch.join("copy"));
	let minted = separate.mint_budget_id().unwrap();
	assert_ne!(minted, first.budget_id);
	add_account(&separate, "Only in the copy");
	assert_eq!(save(&separate, &copy, "Test Mac").budget_id, minted);
	let exported = scratch.join("copy.zip");
	block_on(separate.export_actual_zip(
		text(&exported),
		veritas_ffi::ActualExportOptions::default(),
		CancelToken::new(),
	))
	.unwrap();
	separate.close().unwrap();

	let Some(oracle) = oracle() else {
		return;
	};
	let names = live_account_names(&actual_reads(&oracle, &exported));
	assert!(names.iter().any(|n| n == "Only in the copy"), "{names:?}");
}

fn saved_household(scratch: &Scratch) -> (PathBuf, DocumentHeader) {
	let zip = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/small.zip");
	let document = scratch.join("Household.veritas");
	let session = block_on(Session::import_actual_zip(
		text(&zip),
		text(&scratch.join("source")),
		"2026-11-18".to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	let header = save(&session, &document, "First Mac");
	session.close().unwrap();
	(document, header)
}

#[test]
fn a_version_looked_at_while_open_on_another_mac_cannot_be_changed() {
	let scratch = Scratch::new("look");
	let (document, _) = saved_household(&scratch);

	let looking = block_on(Session::load_document_read_only(
		text(&document),
		text(&scratch.join("looking")),
		"Household".to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	assert_eq!(
		looking.state().unwrap().read_only,
		Some(ReadOnlyKind::OpenOnAnotherMac)
	);
	let refused = looking.perform(Command::CreateAccount {
		account: NewAccount {
			name: "Nope".to_owned(),
			kind: NewAccountKind::Checking,
			starting_balance: 0,
			loan: None,
			savings_rate: None,
		},
	});
	assert!(matches!(
		refused,
		Err(FfiError::ReadOnly {
			reason: ReadOnlyKind::OpenOnAnotherMac
		})
	));
	let elsewhere = scratch.join("Elsewhere.veritas");
	assert!(matches!(
		looking.write_document(text(&elsewhere), "First Mac".to_owned()),
		Err(FfiError::ReadOnly {
			reason: ReadOnlyKind::OpenOnAnotherMac
		})
	));
	assert!(!elsewhere.exists());
	assert!(looking.snapshots().unwrap().is_empty());
	looking.close().unwrap();
}

#[test]
fn the_conflict_cards_count_transactions_the_same_from_the_file_and_the_session() {
	let scratch = Scratch::new("count");
	let (document, _) = saved_household(&scratch);
	let from_file = document_transaction_count(text(&document)).unwrap();
	assert!(from_file > 0);
	let session = load(&document, &scratch.join("counted"));
	assert_eq!(session.transaction_count().unwrap(), from_file);

	let empty = scratch.join("Empty.veritas");
	std::fs::write(&empty, b"").unwrap();
	assert!(matches!(
		document_transaction_count(text(&empty)),
		Err(FfiError::Invalid { .. })
	));
}

#[test]
fn a_version_set_aside_is_a_separate_budget_beside_the_original() {
	let scratch = Scratch::new("aside");
	let (document, saved) = saved_household(&scratch);
	let before = std::fs::read(&document).unwrap();
	let aside = scratch.join("Household (other Mac).veritas");

	let header =
		set_aside_document(text(&document), text(&aside), "Second Mac".to_owned()).unwrap();
	assert_ne!(header.budget_id, saved.budget_id);
	assert_eq!(header.lineage[0], header.generation);
	assert_eq!(header.lineage[1], saved.generation);
	assert_eq!(header.saved_by.as_deref(), Some("Second Mac"));
	assert_eq!(std::fs::read(&document).unwrap(), before);
	let loaded = load(&aside, &scratch.join("aside-wc"));
	assert_eq!(loaded.document_header().unwrap(), header);
	assert_eq!(
		loaded.transaction_count().unwrap(),
		document_transaction_count(text(&document)).unwrap()
	);

	assert!(matches!(
		set_aside_document(text(&document), text(&aside), "Second Mac".to_owned()),
		Err(FfiError::Io { .. })
	));
	let empty = scratch.join("Empty.veritas");
	std::fs::write(&empty, b"").unwrap();
	let nowhere = scratch.join("Nowhere.veritas");
	assert!(matches!(
		set_aside_document(text(&empty), text(&nowhere), "Second Mac".to_owned()),
		Err(FfiError::Invalid { .. })
	));
	assert!(!nowhere.exists());
}
