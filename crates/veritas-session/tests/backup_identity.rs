#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

mod support;

use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

use chrono::NaiveDate;
use support::{TempDir, entries};
use veritas_session::{Session, SessionOptions, run_backup};
use veritas_store::WorkingCopy;

type NativeSession = Session<WorkingCopy>;

fn day(text: &str) -> NaiveDate {
	NaiveDate::parse_from_str(text, "%Y-%m-%d").unwrap()
}

fn household(root: &TempDir, backups: &Path) -> NativeSession {
	let fixture = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/small.zip");
	let mut session = NativeSession::import_actual_zip(
		&fixture,
		&root.path().join("budget"),
		SessionOptions::default(),
	)
	.unwrap();
	session.set_budget_name("Household").unwrap();
	session.set_backup_folder(Some(backups.to_path_buf()));
	session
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

/// A Finder copy of the budget's folder that the person also keeps a year of
/// older monthly backups in.
fn archive_copy(from: &Path, to: &Path) {
	finder_copy(from, to);
	let newest = entries(to)
		.into_iter()
		.filter(|file| file.ends_with(".zip"))
		.max()
		.unwrap();
	let zip = std::fs::read(to.join(newest)).unwrap();
	for month in 1..=12 {
		std::fs::write(to.join(format!("2025-{month:02}-01-Household.zip")), &zip).unwrap();
	}
}

fn assert_unchanged(folder: &Path, before: &BTreeMap<String, Vec<u8>>) {
	let now = contents(folder);
	let lost: Vec<&String> = before
		.keys()
		.filter(|file| !now.contains_key(*file))
		.collect();
	let added: Vec<&String> = now
		.keys()
		.filter(|file| !before.contains_key(*file))
		.collect();
	assert!(
		lost.is_empty() && added.is_empty(),
		"{folder:?} lost {lost:?} and gained {added:?}"
	);
}

/// A new APFS disk image, attached while the test runs.
struct Drive {
	image: PathBuf,
	mount: PathBuf,
}

impl Drive {
	fn new(scratch: &Path, label: &str) -> Drive {
		let image = scratch.join(format!("{label}.dmg"));
		let made = std::process::Command::new("hdiutil")
			.args([
				"create", "-quiet", "-size", "64m", "-fs", "APFS", "-volname", label, "-o",
			])
			.arg(&image)
			.status()
			.unwrap();
		assert!(made.success());
		let mount = scratch.join(label);
		std::fs::create_dir(&mount).unwrap();
		let attached = std::process::Command::new("hdiutil")
			.args(["attach", "-quiet", "-nobrowse", "-noverify", "-mountpoint"])
			.arg(&mount)
			.arg(&image)
			.status()
			.unwrap();
		assert!(attached.success());
		Drive { image, mount }
	}
}

impl Drop for Drive {
	fn drop(&mut self) {
		let _ = std::process::Command::new("hdiutil")
			.args(["detach", "-quiet", "-force"])
			.arg(&self.mount)
			.status();
		let _ = std::fs::remove_file(&self.image);
	}
}

#[test]
fn a_copy_on_a_second_drive_is_never_taken_for_the_recorded_folder() {
	let root = TempDir::new("backup-identity-drives");
	let first = Drive::new(root.path(), "first");
	let second = Drive::new(root.path(), "second");
	let backups = first.mount.join("Backups");
	std::fs::create_dir(&backups).unwrap();
	let mut session = household(&root, &backups);
	back_up_days(&mut session, "2026-11-01", "2026-12-10");
	archive_copy(
		&backups.join("Household"),
		&backups.join("Household archive"),
	);

	// Both folders are carried to a new drive, the archive first, and the
	// person chooses that drive's Backups folder.
	let carried = second.mount.join("Backups");
	std::fs::create_dir(&carried).unwrap();
	finder_copy(
		&backups.join("Household archive"),
		&carried.join("Household archive"),
	);
	finder_copy(&backups.join("Household"), &carried.join("Household"));
	let archive = contents(&carried.join("Household archive"));
	session.set_backup_folder(Some(carried.clone()));

	assert_eq!(back_up(&mut session, "2026-12-11").problem, None);
	assert_unchanged(&carried.join("Household archive"), &archive);
}

#[test]
fn a_copy_left_alone_after_the_recorded_folder_moves_away_is_never_pruned() {
	let root = TempDir::new("backup-identity-left-alone");
	let backups = root.path().join("Backups");
	std::fs::create_dir(&backups).unwrap();
	let mut session = household(&root, &backups);
	back_up_days(&mut session, "2026-11-01", "2026-12-10");
	archive_copy(
		&backups.join("Household"),
		&backups.join("Household archive"),
	);
	let archive = contents(&backups.join("Household archive"));

	// The budget's own folder goes to another drive; the archive stays.
	let elsewhere = root.path().join("Other drive");
	std::fs::create_dir(&elsewhere).unwrap();
	std::fs::rename(backups.join("Household"), elsewhere.join("Household")).unwrap();

	assert_eq!(back_up(&mut session, "2026-12-11").problem, None);
	assert_unchanged(&backups.join("Household archive"), &archive);
}

#[test]
fn the_only_folder_holding_the_last_backup_is_followed_to_a_new_backup_folder_and_pruned_there() {
	let root = TempDir::new("backup-identity-carried");
	let backups = root.path().join("Backups");
	std::fs::create_dir(&backups).unwrap();
	let mut session = household(&root, &backups);
	back_up_days(&mut session, "2026-11-01", "2026-12-10");

	let carried = root.path().join("New Backups");
	std::fs::create_dir(&carried).unwrap();
	std::fs::rename(backups.join("Household"), carried.join("Household")).unwrap();
	session.set_backup_folder(Some(carried.clone()));

	let followed = back_up(&mut session, "2026-12-11");
	assert_eq!((followed.problem, followed.note), (None, None));
	assert_eq!(followed.folder, Some(carried.join("Household")));
	assert!(!followed.pruned_document_days.is_empty());
	assert_eq!(entries(&carried), ["Household"]);

	let next = back_up(&mut session, "2026-12-12");
	assert_eq!(
		(next.note, next.folder),
		(None, Some(carried.join("Household")))
	);
}

#[test]
fn two_folders_holding_the_last_backup_are_left_alone_and_a_new_one_carries_on() {
	let root = TempDir::new("backup-identity-two-holders");
	let backups = root.path().join("Backups");
	std::fs::create_dir(&backups).unwrap();
	let mut session = household(&root, &backups);
	back_up_days(&mut session, "2026-11-01", "2026-12-10");

	let carried = root.path().join("New Backups");
	std::fs::create_dir(&carried).unwrap();
	finder_copy(&backups.join("Household"), &carried.join("Household"));
	finder_copy(&backups.join("Household"), &carried.join("Household copy"));
	let household_before = contents(&carried.join("Household"));
	let copy_before = contents(&carried.join("Household copy"));
	session.set_backup_folder(Some(carried.clone()));

	let first = back_up(&mut session, "2026-12-11");
	assert_eq!(first.problem, None);
	assert_eq!(first.folder, Some(carried.join("Household 2")));
	assert_eq!(
		first.note.as_deref(),
		Some(
			"2 folders in New Backups hold this budget's backups, but Veritas can't tell which is the folder it last backed up into, so this backup went into a new folder, Household 2. Nothing in them was deleted."
		)
	);

	back_up_days(&mut session, "2026-12-12", "2027-01-20");
	let later = back_up(&mut session, "2027-01-21");
	assert_eq!(
		(later.note, later.folder),
		(None, Some(carried.join("Household 2")))
	);
	assert_eq!(
		entries(&carried),
		["Household", "Household 2", "Household copy"]
	);
	assert_unchanged(&carried.join("Household"), &household_before);
	assert_unchanged(&carried.join("Household copy"), &copy_before);
}

#[test]
fn a_carried_folder_missing_the_last_backup_is_never_adopted() {
	let root = TempDir::new("backup-identity-stale-carry");
	let backups = root.path().join("Backups");
	std::fs::create_dir(&backups).unwrap();
	let mut session = household(&root, &backups);
	back_up_days(&mut session, "2026-11-01", "2026-12-09");

	let carried = root.path().join("New Backups");
	std::fs::create_dir(&carried).unwrap();
	finder_copy(&backups.join("Household"), &carried.join("Household"));
	let before = contents(&carried.join("Household"));
	back_up(&mut session, "2026-12-10");
	session.set_backup_folder(Some(carried.clone()));

	let run = back_up(&mut session, "2026-12-11");
	assert_eq!(run.problem, None);
	assert_eq!(run.folder, Some(carried.join("Household 2")));
	assert_eq!(
		run.note.as_deref(),
		Some(
			"Household in New Backups holds this budget's backups, but Veritas can't tell whether it's the folder it last backed up into or a copy, so this backup went into a new folder, Household 2. Nothing in Household was deleted."
		)
	);
	assert_unchanged(&carried.join("Household"), &before);
}
