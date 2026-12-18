#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! PR #238 probes: the backup folder's Finder duplicates and renames,
//! driven through the session the way the shell drives a daily run.

mod support;

use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

use chrono::NaiveDate;
use support::{TempDir, entries};
use veritas_session::{Session, SessionOptions, run_backup};
use veritas_store::WorkingCopy;

type NativeSession = Session<WorkingCopy>;

fn fixture() -> PathBuf {
	Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/small.zip")
}

fn day(text: &str) -> NaiveDate {
	NaiveDate::parse_from_str(text, "%Y-%m-%d").unwrap()
}

fn household(root: &TempDir) -> (NativeSession, PathBuf) {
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
	(session, backups)
}

fn back_up(session: &mut NativeSession, on: &str) -> veritas_session::BackupResult {
	let plan = session.start_backup(day(on), "Test Mac").unwrap();
	let result = run_backup(plan);
	session.record_backup(result.clone());
	result
}

fn back_up_days(session: &mut NativeSession, from: &str, to: &str) {
	let mut today = day(from);
	while today <= day(to) {
		let text = today.format("%Y-%m-%d").to_string();
		assert_eq!(back_up(session, &text).problem, None, "{text}");
		today = today.succ_opt().unwrap();
	}
}

/// What Finder's "Keep Both" leaves when the folder comes back from a drive.
fn finder_copy(from: &Path, to: &Path) {
	std::fs::create_dir(to).unwrap();
	for name in entries(from) {
		std::fs::copy(from.join(&name), to.join(&name)).unwrap();
	}
}

fn contents(folder: &Path) -> BTreeMap<String, Vec<u8>> {
	entries(folder)
		.into_iter()
		.map(|name| {
			let bytes = std::fs::read(folder.join(&name)).unwrap();
			(name, bytes)
		})
		.collect()
}

#[test]
fn a_kept_both_copy_of_the_backup_folder_never_takes_over_after_the_budget_is_renamed() {
	// R-REL-4. The person brings an older backup folder back from a drive and
	// Finder's "Keep Both" names it "Household 2". It holds monthly backups
	// the tiers already pruned here.
	let root = TempDir::new("backup-duplicates-keep-both");
	let (mut session, backups) = household(&root);
	back_up_days(&mut session, "2026-11-01", "2026-12-10");
	let duplicate = backups.join("Household 2");
	finder_copy(&backups.join("Household"), &duplicate);
	let zip = std::fs::read(duplicate.join("2026-12-10-Household.zip")).unwrap();
	for month in 1..=12 {
		std::fs::write(
			duplicate.join(format!("2025-{month:02}-01-Household.zip")),
			&zip,
		)
		.unwrap();
	}
	let before = contents(&duplicate);

	session.set_budget_name("Joint").unwrap();
	assert_eq!(
		back_up(&mut session, "2026-12-11").folder,
		Some(backups.join("Joint"))
	);
	let next = back_up(&mut session, "2026-12-12");

	assert_eq!(
		next.folder,
		Some(backups.join("Joint")),
		"the budget keeps backing up into the folder it renamed"
	);
	assert_eq!(
		entries(&backups),
		["Household 2", "Joint"],
		"the copy keeps its name"
	);
	assert_eq!(
		contents(&duplicate),
		before,
		"nothing in the copy is renamed or pruned"
	);
}

#[test]
fn a_finder_duplicate_named_copy_never_takes_over_after_the_budget_is_renamed() {
	let root = TempDir::new("backup-duplicates-copy");
	let (mut session, backups) = household(&root);
	back_up_days(&mut session, "2026-11-01", "2026-12-10");
	let duplicate = backups.join("Household copy");
	finder_copy(&backups.join("Household"), &duplicate);
	let before = contents(&duplicate);

	session.set_budget_name("Joint").unwrap();
	back_up_days(&mut session, "2026-12-11", "2026-12-13");

	assert_eq!(entries(&backups), ["Household copy", "Joint"]);
	assert_eq!(contents(&duplicate), before);
}

#[test]
fn a_case_only_rename_keeps_the_history_beside_a_finder_duplicate() {
	let root = TempDir::new("backup-duplicates-case");
	let (mut session, backups) = household(&root);
	back_up_days(&mut session, "2026-11-01", "2026-12-10");
	let duplicate = backups.join("Household copy");
	finder_copy(&backups.join("Household"), &duplicate);
	let before = contents(&duplicate);
	let kept = entries(&backups.join("Household")).len();

	session.set_budget_name("HOUSEHOLD").unwrap();
	let result = back_up(&mut session, "2026-12-11");

	assert_eq!(result.problem, None);
	assert_eq!(result.folder, Some(backups.join("HOUSEHOLD")));
	assert_eq!(result.renamed_from, Some(backups.join("Household")));
	assert_eq!(entries(&backups), ["HOUSEHOLD", "Household copy"]);
	let files = entries(&backups.join("HOUSEHOLD"));
	assert!(
		files
			.iter()
			.filter(|f| !f.starts_with('.'))
			.all(|f| f.contains("HOUSEHOLD")),
		"{files:?}"
	);
	assert!(
		files.len() >= kept - 2,
		"the history came along: {} of {kept}",
		files.len()
	);
	assert_eq!(contents(&duplicate), before);
}

#[test]
fn an_icloud_copy_of_either_folder_never_takes_over_after_a_rename() {
	// iCloud keeps both sides of a conflict as `Name 2`, marker and all. Here
	// one copy of the old folder arrives after the rename, and one of the new.
	let root = TempDir::new("backup-duplicates-icloud");
	let (mut session, backups) = household(&root);
	back_up_days(&mut session, "2026-11-01", "2026-12-10");
	let held = root.path().join("held");
	finder_copy(&backups.join("Household"), &held);
	session.set_budget_name("Joint").unwrap();
	assert_eq!(
		back_up(&mut session, "2026-12-11").folder,
		Some(backups.join("Joint"))
	);

	let old_copy = backups.join("Household 2");
	finder_copy(&held, &old_copy);
	let new_copy = backups.join("Joint 2");
	finder_copy(&backups.join("Joint"), &new_copy);
	let (old_before, new_before) = (contents(&old_copy), contents(&new_copy));
	back_up_days(&mut session, "2026-12-12", "2026-12-20");

	assert_eq!(
		back_up(&mut session, "2026-12-21").folder,
		Some(backups.join("Joint"))
	);
	assert_eq!(entries(&backups), ["Household 2", "Joint", "Joint 2"]);
	assert_eq!(
		contents(&old_copy),
		old_before,
		"the old folder's copy is untouched"
	);
	assert_eq!(
		contents(&new_copy),
		new_before,
		"the new folder's copy is untouched"
	);
}

#[test]
fn two_folders_that_could_each_be_the_budgets_are_written_into_but_never_pruned() {
	// The person's own `Household` folder made Veritas use `Household 2`, and
	// an iCloud copy of that came back as `Household 3`: nothing tells them apart.
	let root = TempDir::new("backup-duplicates-equal");
	let (mut session, backups) = household(&root);
	std::fs::create_dir(backups.join("Household")).unwrap();
	back_up_days(&mut session, "2026-11-01", "2026-12-10");
	let ours = backups.join("Household 2");
	let copy = backups.join("Household 3");
	finder_copy(&ours, &copy);
	let (ours_before, copy_before) = (contents(&ours), contents(&copy));

	let mut pruned = Vec::new();
	let mut today = day("2026-12-11");
	while today <= day("2027-01-20") {
		let result = back_up(&mut session, &today.format("%Y-%m-%d").to_string());
		assert_eq!(result.problem, None);
		assert_eq!(
			result.folder,
			Some(ours.clone()),
			"the first by name, every time"
		);
		pruned.extend(result.pruned_document_days);
		today = today.succ_opt().unwrap();
	}

	assert!(
		pruned.is_empty(),
		"nothing is pruned while it's unclear: {pruned:?}"
	);
	let now = contents(&ours);
	assert!(
		ours_before
			.iter()
			.all(|(name, bytes)| now.get(name) == Some(bytes)),
		"every older backup is kept"
	);
	assert_eq!(contents(&copy), copy_before, "the copy is untouched");
}
