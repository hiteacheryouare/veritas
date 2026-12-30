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
	session.set_volume_ids(Some(std::sync::Arc::new(support::ByDevice)));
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
fn the_recorded_folder_is_pruned_and_a_copy_of_it_never_is() {
	// The person's own `Household` folder made Veritas use `Household 2`, and
	// an iCloud copy of that came back as `Household 3`.
	let root = TempDir::new("backup-duplicates-recorded");
	let (mut session, backups) = household(&root);
	std::fs::create_dir(backups.join("Household")).unwrap();
	back_up_days(&mut session, "2026-11-01", "2026-12-10");
	let ours = backups.join("Household 2");
	let copy = backups.join("Household 3");
	finder_copy(&ours, &copy);
	let copy_before = contents(&copy);

	let mut pruned = Vec::new();
	let mut today = day("2026-12-11");
	while today <= day("2027-01-20") {
		let result = back_up(&mut session, &today.format("%Y-%m-%d").to_string());
		assert_eq!((result.problem, result.note), (None, None));
		assert_eq!(result.folder, Some(ours.clone()));
		pruned.extend(result.pruned_document_days);
		today = today.succ_opt().unwrap();
	}

	assert!(!pruned.is_empty(), "the budget's own folder is pruned");
	assert_eq!(contents(&copy), copy_before, "the copy is untouched");
}

#[test]
fn without_the_recorded_folder_copies_are_written_into_by_newest_and_never_pruned() {
	// The working copy lost what it recorded, as a new one on this Mac has.
	let root = TempDir::new("backup-duplicates-lost");
	let (mut session, backups) = household(&root);
	back_up_days(&mut session, "2026-11-01", "2026-12-10");
	let ours = backups.join("Household");
	let copy = backups.join("Household 2");
	finder_copy(&ours, &copy);
	with_archive(&copy, "Household");
	let copy_before = contents(&copy);
	std::fs::write(ours.join(".2026-12-11-Joint.zip.1-1.partial"), b"old").unwrap();
	let stale = std::time::SystemTime::now() - std::time::Duration::from_secs(7200);
	std::fs::File::options()
		.write(true)
		.open(ours.join(".2026-12-11-Joint.zip.1-1.partial"))
		.unwrap()
		.set_modified(stale)
		.unwrap();
	forget_recorded_folder(&root);
	session.set_budget_name("Joint").unwrap();

	let mut today = day("2026-12-11");
	while today <= day("2027-01-20") {
		let result = back_up(&mut session, &today.format("%Y-%m-%d").to_string());
		assert_eq!(result.problem, None);
		assert_eq!(
			result.folder,
			Some(ours.clone()),
			"the one holding the newest backup"
		);
		assert_eq!(
			result.note.as_deref(),
			Some(
				"2 folders in Backups hold this budget's backups, so we put this backup in Household and didn't delete any old ones. Move the folders you don't need out of Backups."
			)
		);
		assert!(result.pruned_document_days.is_empty());
		today = today.succ_opt().unwrap();
	}

	assert_eq!(
		entries(&backups),
		["Household", "Household 2"],
		"nothing renamed"
	);
	assert!(
		ours.join(".2026-12-11-Joint.zip.1-1.partial").exists(),
		"nothing swept either"
	);
	assert_eq!(contents(&copy), copy_before, "the copy is untouched");

	std::fs::remove_dir_all(&copy).unwrap();
	let sure = back_up(&mut session, "2027-01-21");
	assert_eq!(sure.note, None);
	assert_eq!(
		sure.folder,
		Some(backups.join("Joint")),
		"the only one left is followed"
	);
	assert!(!sure.pruned_document_days.is_empty());
}

fn forget_recorded_folder(root: &TempDir) {
	std::fs::remove_file(
		root.path()
			.join("budget")
			.join(veritas_session::BACKUP_FOLDER_ID_FILE),
	)
	.unwrap();
}

fn with_archive(folder: &Path, name: &str) {
	let zip = std::fs::read(folder.join(format!("2026-12-10-{name}.zip"))).unwrap();
	for month in 1..=12 {
		std::fs::write(folder.join(format!("2025-{month:02}-01-{name}.zip")), &zip).unwrap();
	}
}

/// Each named folder is the person's copy: it comes out byte for byte as it went in.
fn assert_copies_untouched(backups: &Path, copies: &[(&str, BTreeMap<String, Vec<u8>>)]) {
	for (name, before) in copies {
		let folder = backups.join(name);
		assert!(
			folder.is_dir(),
			"{name} keeps its name: {:?}",
			entries(backups)
		);
		assert_eq!(
			&contents(&folder),
			before,
			"nothing in {name} is renamed, written or pruned"
		);
	}
}

#[test]
fn renaming_back_to_the_old_name_never_hands_the_budget_to_a_kept_both_copy() {
	let root = TempDir::new("backup-duplicates-back");
	let (mut session, backups) = household(&root);
	back_up_days(&mut session, "2026-11-01", "2026-12-10");
	let copy = backups.join("Household 2");
	finder_copy(&backups.join("Household"), &copy);
	with_archive(&copy, "Household");
	let before = contents(&copy);

	session.set_budget_name("Joint").unwrap();
	assert_eq!(
		back_up(&mut session, "2026-12-11").folder,
		Some(backups.join("Joint"))
	);
	session.set_budget_name("Household").unwrap();
	let back = back_up(&mut session, "2026-12-12");
	let next = back_up(&mut session, "2026-12-13");

	assert_eq!(
		back.folder,
		Some(backups.join("Household")),
		"the budget's own folder follows it back: {:?}",
		entries(&backups)
	);
	assert_eq!(next.folder, back.folder);
	assert_copies_untouched(&backups, &[("Household 2", before)]);
}

#[test]
fn several_kept_both_copies_never_take_over_across_renames() {
	let root = TempDir::new("backup-duplicates-several");
	let (mut session, backups) = household(&root);
	back_up_days(&mut session, "2026-11-01", "2026-12-10");
	let mut copies = Vec::new();
	for name in ["Household 2", "Household 3", "Household 4"] {
		finder_copy(&backups.join("Household"), &backups.join(name));
		with_archive(&backups.join(name), "Household");
		copies.push((name, contents(&backups.join(name))));
	}

	let mut today = day("2026-12-11");
	for name in ["Joint", "Zoo", "Joint", "Household", "Zoo"] {
		session.set_budget_name(name).unwrap();
		for _ in 0..2 {
			let text = today.format("%Y-%m-%d").to_string();
			let result = back_up(&mut session, &text);
			assert_eq!(result.problem, None);
			assert_eq!(
				result.folder,
				Some(backups.join(name)),
				"{name} on {text}: {:?}",
				entries(&backups)
			);
			today = today.succ_opt().unwrap();
		}
	}
	assert_copies_untouched(&backups, &copies);
}

#[test]
fn a_copy_the_person_renamed_to_the_new_name_is_never_written_or_pruned() {
	let root = TempDir::new("backup-duplicates-exact");
	let (mut session, backups) = household(&root);
	back_up_days(&mut session, "2026-11-01", "2026-12-10");
	let copy = backups.join("Joint");
	finder_copy(&backups.join("Household"), &copy);
	with_archive(&copy, "Household");
	let before = contents(&copy);

	session.set_budget_name("Joint").unwrap();
	let first = back_up(&mut session, "2026-12-11");
	let second = back_up(&mut session, "2026-12-12");

	assert_eq!(first.problem, None);
	assert_ne!(first.folder, Some(copy.clone()), "{:?}", entries(&backups));
	assert_eq!(second.folder, first.folder);
	assert_copies_untouched(&backups, &[("Joint", before)]);
}

#[test]
fn a_case_only_rename_and_back_beside_a_kept_both_copy_keeps_one_folder() {
	let root = TempDir::new("backup-duplicates-case-back");
	let (mut session, backups) = household(&root);
	back_up_days(&mut session, "2026-11-01", "2026-12-10");
	let copy = backups.join("Household 2");
	finder_copy(&backups.join("Household"), &copy);
	with_archive(&copy, "Household");
	let before = contents(&copy);

	session.set_budget_name("HOUSEHOLD").unwrap();
	let upper = back_up(&mut session, "2026-12-11");
	session.set_budget_name("Household").unwrap();
	let lower = back_up(&mut session, "2026-12-12");

	assert_eq!(upper.folder, Some(backups.join("HOUSEHOLD")));
	assert_eq!(
		lower.folder,
		Some(backups.join("Household")),
		"{:?}",
		entries(&backups)
	);
	assert_copies_untouched(&backups, &[("Household 2", before)]);
}
