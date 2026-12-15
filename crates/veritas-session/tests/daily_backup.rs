#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! D85 Phase B part 2c: the backup run on a native working copy. The shell
//! picks the local day and the device name and runs the second half off the
//! session, as these tests do.

mod support;

use std::path::{Path, PathBuf};

use chrono::NaiveDate;
use rusqlite::Connection;
use support::{TempDir, entries};
use veritas_domain::{BudgetData, Row};
use veritas_session::native::{DocumentCheck, read_document_header};
use veritas_session::{Session, SessionOptions, run_backup};
use veritas_store::WorkingCopy;

type NativeSession = Session<WorkingCopy>;

fn fixture() -> PathBuf {
	Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/small.zip")
}

fn day(text: &str) -> NaiveDate {
	NaiveDate::parse_from_str(text, "%Y-%m-%d").unwrap()
}

struct Setup {
	root: TempDir,
	backups: PathBuf,
	session: NativeSession,
	name: String,
}

fn setup(label: &str) -> Setup {
	let root = TempDir::new(label);
	let mut session = NativeSession::import_actual_zip(
		&fixture(),
		&root.path().join("budget"),
		SessionOptions::default(),
	)
	.unwrap();
	session.set_budget_name("Household").unwrap();
	let backups = root.path().join("Backups");
	std::fs::create_dir(&backups).unwrap();
	session.set_backup_folder(Some(backups.clone()));
	Setup {
		root,
		backups,
		session,
		name: "Household".to_owned(),
	}
}

fn back_up(session: &mut NativeSession, on: &str) -> veritas_session::BackupResult {
	let plan = session.start_backup(day(on), "Test Mac").unwrap();
	let result = run_backup(plan);
	session.record_backup(result.clone());
	result
}

fn rename_first_account(session: &mut NativeSession, to: &'static str) {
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

#[test]
fn a_run_writes_the_zip_and_a_copy_of_the_document_into_the_budgets_folder() {
	// R-REL-4
	let Setup {
		root,
		backups,
		mut session,
		name,
	} = setup("daily-both");
	let working = session.document_header().unwrap();

	let result = back_up(&mut session, "2026-12-14");

	assert_eq!(result.problem, None);
	let folder = backups.join(&name);
	assert_eq!(result.actual, Some(folder.join("2026-12-14-Household.zip")));
	assert_eq!(
		result.document,
		Some(folder.join("2026-12-14-Household.veritas"))
	);
	assert_eq!(
		entries(&folder),
		[
			".veritas-budget-id",
			"2026-12-14-Household.veritas",
			"2026-12-14-Household.zip"
		]
	);
	let DocumentCheck::Valid(copy) =
		read_document_header(&folder.join("2026-12-14-Household.veritas")).unwrap()
	else {
		panic!("the copy isn't a document");
	};
	assert_eq!(copy.budget_id, working.budget_id);
	assert_eq!(Some(copy.generation.clone()), result.document_generation);
	assert_eq!(copy.lineage[1..], working.lineage[..copy.lineage.len() - 1]);
	assert_eq!(copy.saved_by.as_deref(), Some("Test Mac"));
	assert_eq!(
		session.document_header().unwrap(),
		working,
		"the working copy's own generation is untouched"
	);
	assert_eq!(session.last_backup().unwrap().document, result.document);
	let zip = std::fs::read(folder.join("2026-12-14-Household.zip")).unwrap();
	assert_eq!(&zip[..2], b"PK");
	assert!(
		entries(root.path().join("budget").as_path())
			.iter()
			.all(|entry| !entry.contains("backup") && !entry.ends_with(".partial")),
		"nothing is left in the working copy's folder"
	);
}

#[test]
fn the_backup_holds_the_budget_as_it_was_when_the_run_began_and_editing_never_waits() {
	// R-REL-4: the export runs from the copy, not the session.
	let Setup {
		root: _root,
		backups,
		mut session,
		name: _,
	} = setup("daily-free");
	let before = session.data().unwrap().accounts.len();
	let plan = session.start_backup(day("2026-12-14"), "Test Mac").unwrap();

	rename_first_account(&mut session, "Edited during the backup");
	let result = run_backup(plan);
	assert_eq!(result.problem, None);

	let copy = backups
		.join("Household")
		.join("2026-12-14-Household.veritas");
	let reopened = NativeSession::load_document_until(
		&copy,
		&backups.parent().unwrap().join("reopened"),
		"Household",
		SessionOptions::default(),
		&veritas_session::CancelToken::default(),
	)
	.unwrap();
	let names: Vec<String> = reopened
		.data()
		.unwrap()
		.accounts
		.values()
		.map(|account| account.name.clone())
		.collect();
	assert_eq!(names.len(), before);
	assert!(!names.contains(&"Edited during the backup".to_owned()));
	drop(reopened);
	std::fs::remove_dir_all(backups.parent().unwrap().join("reopened")).unwrap();
}

#[test]
fn a_run_is_due_once_a_day() {
	// R-REL-4
	let Setup {
		root: _root,
		backups: _,
		mut session,
		name: _,
	} = setup("daily-due");
	assert!(session.backup_is_due(day("2026-12-14")).unwrap());

	back_up(&mut session, "2026-12-14");

	assert!(!session.backup_is_due(day("2026-12-14")).unwrap());
	assert!(session.backup_is_due(day("2026-12-15")).unwrap());
	session.set_backup_folder(None);
	assert!(
		!session.backup_is_due(day("2026-12-15")).unwrap(),
		"no folder, no backup"
	);
}

#[test]
fn a_second_run_the_same_day_replaces_the_files_whole() {
	let Setup {
		root: _root,
		backups,
		mut session,
		name: _,
	} = setup("daily-twice");
	back_up(&mut session, "2026-12-14");
	rename_first_account(&mut session, "Later the same day");
	back_up(&mut session, "2026-12-14");

	assert_eq!(
		entries(&backups.join("Household")),
		[
			".veritas-budget-id",
			"2026-12-14-Household.veritas",
			"2026-12-14-Household.zip"
		]
	);
}

#[test]
fn a_failed_self_check_writes_no_zip_but_still_writes_the_document_copy() {
	// R-REL-4
	let Setup {
		root,
		backups,
		session,
		name: _,
	} = setup("daily-selfcheck");
	let dir = root.path().join("budget");
	drop(session);
	// Actual's own account type: replay can't write it, so the export's
	// self-check refuses by name.
	let conn = Connection::open(dir.join("db.sqlite")).unwrap();
	let account: String = conn
		.query_row("SELECT id FROM accounts LIMIT 1", [], |row| row.get(0))
		.unwrap();
	conn.execute(
		"INSERT INTO account_types (account_id, type) VALUES (?1, 'savings')",
		[account],
	)
	.unwrap();
	drop(conn);
	let mut session = NativeSession::open(&dir, SessionOptions::default()).unwrap();
	session.set_backup_folder(Some(backups.clone()));

	let result = back_up(&mut session, "2026-12-14");

	assert_eq!(result.actual, None);
	assert_eq!(
		result.document,
		Some(
			backups
				.join("Household")
				.join("2026-12-14-Household.veritas")
		)
	);
	let problem = result.problem.unwrap();
	assert!(problem.contains("account types"), "{problem}");
	assert_eq!(
		entries(&backups.join("Household")),
		[".veritas-budget-id", "2026-12-14-Household.veritas"]
	);
	assert_eq!(session.last_backup().unwrap().problem, Some(problem));
	assert!(
		!session.backup_is_due(day("2026-12-14")).unwrap(),
		"the document copy counts as today's backup, so a bad export isn't retried on every save"
	);

	let folder = backups.join("Household");
	let months: Vec<String> = (1..=14)
		.map(|n| {
			format!(
				"{}-{:02}-01-Household.zip",
				2025 + (n - 1) / 12,
				(n - 1) % 12 + 1
			)
		})
		.collect();
	for file in &months {
		std::fs::write(folder.join(file), b"an old zip").unwrap();
	}
	back_up(&mut session, "2026-12-15");
	assert!(
		months.iter().all(|file| folder.join(file).is_file()),
		"a run that wrote no zip prunes no zips, even ones the tiers would drop"
	);
}

#[test]
fn old_backups_are_pruned_after_a_run_and_other_files_never_are() {
	// R-REL-4
	let Setup {
		root: _root,
		backups,
		mut session,
		name: _,
	} = setup("daily-prune");
	let folder = backups.join("Household");
	std::fs::create_dir(&folder).unwrap();
	let mut stale = Vec::new();
	for offset in 0..60u32 {
		let date = day("2026-10-01") + chrono::Days::new(u64::from(offset));
		for ext in ["zip", "veritas"] {
			let file = format!("{}-Household.{ext}", date.format("%Y-%m-%d"));
			std::fs::write(folder.join(&file), b"old").unwrap();
			stale.push(file);
		}
	}
	std::fs::write(folder.join("My notes.txt"), b"mine").unwrap();
	std::fs::write(folder.join("2026-10-05-Household.zip.bak"), b"mine").unwrap();

	let result = back_up(&mut session, "2026-12-14");
	assert_eq!(result.problem, None);

	let left = entries(&folder);
	assert!(left.contains(&"My notes.txt".to_owned()));
	assert!(left.contains(&"2026-10-05-Household.zip.bak".to_owned()));
	assert!(left.contains(&"2026-12-14-Household.zip".to_owned()));
	let zips = left
		.iter()
		.filter(|file| file.ends_with("Household.zip"))
		.count();
	let documents = left
		.iter()
		.filter(|file| file.ends_with("Household.veritas"))
		.count();
	// 2026-10-01 .. 2026-11-29 plus today: 7 days, 4 weeks, 2 months here.
	assert_eq!(zips, documents);
	assert!(zips < 15, "{zips} zips kept");
	assert!(left.contains(&"2026-11-29-Household.zip".to_owned()));
	assert!(left.contains(&"2026-10-31-Household.zip".to_owned()));
}

#[test]
fn a_missing_backup_folder_is_reported_and_nothing_is_created() {
	// R-REL-4
	let Setup {
		root,
		backups: _,
		mut session,
		name: _,
	} = setup("daily-missing");
	let gone = root.path().join("Disconnected");
	session.set_backup_folder(Some(gone.clone()));

	let plan = session.start_backup(day("2026-12-14"), "Test Mac").unwrap();
	let result = run_backup(plan);

	assert!(result.problem.unwrap().contains("isn't available"));
	assert_eq!(result.document, None);
	assert_eq!(result.actual, None);
	assert!(!gone.exists());
	session.perform(&|_: &BudgetData| Ok(vec![])).unwrap();
}

#[test]
fn two_budgets_with_one_name_keep_to_their_own_folders() {
	let Setup {
		root,
		backups,
		mut session,
		name: _,
	} = setup("daily-twins");
	let mut other = NativeSession::import_actual_zip(
		&fixture(),
		&root.path().join("other"),
		SessionOptions::default(),
	)
	.unwrap();
	other.set_budget_name("Household").unwrap();
	other.set_backup_folder(Some(backups.clone()));

	back_up(&mut session, "2026-12-14");
	back_up(&mut other, "2026-12-14");

	let folders = entries(&backups);
	assert_eq!(folders.len(), 2, "{folders:?}");
	assert!(folders.contains(&"Household".to_owned()));
	assert!(!other.backup_is_due(day("2026-12-14")).unwrap());
	assert!(!session.backup_is_due(day("2026-12-14")).unwrap());
}
