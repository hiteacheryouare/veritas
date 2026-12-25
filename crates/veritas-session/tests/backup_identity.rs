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
	session.set_volume_ids(Some(std::sync::Arc::new(support::ByUuid)));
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
		hdiutil(
			&[
				"create", "-quiet", "-size", "64m", "-fs", "APFS", "-volname", label, "-o",
			],
			&[&image],
		);
		let mount = scratch.join(label);
		std::fs::create_dir(&mount).unwrap();
		hdiutil(
			&["attach", "-quiet", "-nobrowse", "-noverify", "-mountpoint"],
			&[&mount, &image],
		);
		Drive { image, mount }
	}
}

impl Drop for Drive {
	fn drop(&mut self) {
		detach(&self.mount);
		let _ = std::fs::remove_file(&self.image);
	}
}

/// Runs `hdiutil`, and fails with what it said. `-quiet` is left off, since
/// it hides the reason too. A busy disk system, or a failure with no reason,
/// is tried again: up to 3 times in all.
fn hdiutil(args: &[&str], paths: &[&Path]) {
	if let Err(failure) = try_hdiutil(args, paths) {
		panic!("{failure}");
	}
}

fn try_hdiutil(args: &[&str], paths: &[&Path]) -> Result<(), String> {
	const TRIES: u32 = 3;
	let args: Vec<&str> = args
		.iter()
		.copied()
		.filter(|arg| *arg != "-quiet")
		.collect();
	let mut attempt = 1;
	loop {
		let output = std::process::Command::new("hdiutil")
			.args(&args)
			.args(paths)
			.output()
			.map_err(|error| format!("hdiutil {args:?} {paths:?} didn't start: {error}"))?;
		if output.status.success() {
			return Ok(());
		}
		let stderr = String::from_utf8_lossy(&output.stderr).trim().to_owned();
		let reason = stderr.lines().find_map(|line| {
			line.split_once(" failed - ")
				.map(|(_, reason)| reason.trim())
		});
		let transient = reason.is_none_or(|reason| reason.to_lowercase().contains("resource busy"));
		if !transient || attempt == TRIES {
			return Err(format!(
				"hdiutil {args:?} {paths:?} failed on try {attempt} of {TRIES} with {}: {stderr}",
				output.status
			));
		}
		if args.first() == Some(&"create")
			&& let Some(image) = paths.last()
		{
			let _ = std::fs::remove_file(image);
		}
		std::thread::sleep(std::time::Duration::from_millis(250 * u64::from(attempt)));
		attempt += 1;
	}
}

/// Best effort, from `Drop`: a panic there would abort the test run.
fn detach(mount: &Path) {
	if let Err(failure) = try_hdiutil(&["detach", "-quiet", "-force"], &[mount]) {
		eprintln!("{failure}");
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
fn a_folder_moved_to_a_new_backup_folder_is_left_alone_and_a_new_one_carries_on() {
	let root = TempDir::new("backup-identity-moved");
	let backups = root.path().join("Backups");
	std::fs::create_dir(&backups).unwrap();
	let mut session = household(&root, &backups);
	back_up_days(&mut session, "2026-11-01", "2026-12-10");

	let carried = root.path().join("New Backups");
	std::fs::create_dir(&carried).unwrap();
	std::fs::rename(backups.join("Household"), carried.join("Household")).unwrap();
	let moved = contents(&carried.join("Household"));
	session.set_backup_folder(Some(carried.clone()));

	let first = back_up(&mut session, "2026-12-11");
	assert_eq!(first.problem, None);
	assert_eq!(first.folder, Some(carried.join("Household 2")));
	assert_eq!(
		first.note.as_deref(),
		Some(
			"Veritas can't tell whether Household in New Backups is the folder it last backed up into or a copy of it, so this backup went into a new folder, Household 2. Veritas won't change or delete anything in Household. Delete it yourself when you no longer need it."
		)
	);

	back_up_days(&mut session, "2026-12-12", "2027-01-20");
	let later = back_up(&mut session, "2027-01-21");
	assert_eq!(
		(later.note, later.folder),
		(None, Some(carried.join("Household 2")))
	);
	assert!(!later.pruned_document_days.is_empty());
	assert_eq!(entries(&carried), ["Household", "Household 2"]);
	assert_unchanged(&carried.join("Household"), &moved);
}

/// A run whose two writes both fail, as when the budget can't be copied out.
fn back_up_failing(session: &mut NativeSession, on: &str) -> veritas_session::BackupResult {
	let plan = session.start_backup(day(on), "Test Mac").unwrap();
	std::fs::remove_file(&plan.copy).unwrap();
	let result = run_backup(plan);
	session.record_backup(result.clone());
	result
}

#[test]
fn a_run_beside_a_moved_folder_that_writes_nothing_leaves_no_empty_folder() {
	let root = TempDir::new("backup-identity-beside-fails");
	let backups = root.path().join("Backups");
	std::fs::create_dir(&backups).unwrap();
	let mut session = household(&root, &backups);
	back_up_days(&mut session, "2026-11-01", "2026-12-10");
	let carried = root.path().join("New Backups");
	std::fs::create_dir(&carried).unwrap();
	std::fs::rename(backups.join("Household"), carried.join("Household")).unwrap();
	let moved = contents(&carried.join("Household"));
	session.set_backup_folder(Some(carried.clone()));

	for on in ["2026-12-11", "2026-12-12", "2026-12-13"] {
		let failed = back_up_failing(&mut session, on);
		assert!(failed.problem.is_some(), "{on}");
		assert!(!failed.wrote_anything(), "{on}");
		assert_eq!(entries(&carried), ["Household"], "{on}");
		assert_eq!((failed.folder, failed.note), (None, None), "{on}");
	}

	let next = back_up(&mut session, "2026-12-14");
	assert_eq!(next.problem, None);
	assert_eq!(next.folder, Some(carried.join("Household 2")));
	assert_eq!(entries(&carried), ["Household", "Household 2"]);
	assert_unchanged(&carried.join("Household"), &moved);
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
			"Veritas can't tell whether any of the 2 folders in New Backups that hold this budget's backups is the folder it last backed up into, so this backup went into a new folder, Household 2. Veritas won't change or delete anything in them. Delete them yourself when you no longer need them."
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
fn two_drives_swapped_at_one_mount_point_each_keep_and_prune_their_own_folder() {
	let root = TempDir::new("backup-identity-rotate-back");
	let volume = root.path().join("Volumes/Backup");
	let (first, second) = (
		root.path().join("first.dmg"),
		root.path().join("second.dmg"),
	);
	for image in [&first, &second] {
		hdiutil(
			&[
				"create", "-quiet", "-size", "64m", "-fs", "APFS", "-volname", "Backup", "-o",
			],
			&[image],
		);
	}
	let backups = volume.join("Backups");
	let mut session;
	{
		let _first = plug(&first, &volume);
		std::fs::create_dir(&backups).unwrap();
		session = household(&root, &backups);
		back_up_days(&mut session, "2026-11-01", "2026-11-30");
	}
	{
		let _second = plug(&second, &volume);
		std::fs::create_dir(&backups).unwrap();
		let started = back_up(&mut session, "2026-12-01");
		assert_eq!((started.problem, started.note), (None, None));
		back_up_days(&mut session, "2026-12-02", "2026-12-31");
	}
	let _first = plug(&first, &volume);

	let back = back_up(&mut session, "2027-01-01");
	assert_eq!((back.problem, back.note), (None, None));
	assert_eq!(back.folder, Some(backups.join("Household")));
	assert!(!back.pruned_document_days.is_empty());
	assert_eq!(entries(&backups), ["Household"]);
}

#[test]
fn without_a_volume_id_nothing_is_ever_pruned_or_recorded() {
	let root = TempDir::new("backup-identity-no-volume");
	let backups = root.path().join("Backups");
	std::fs::create_dir(&backups).unwrap();
	let mut session = household(&root, &backups);
	session.set_volume_ids(None);

	back_up_days(&mut session, "2026-11-01", "2026-12-10");
	let last = back_up(&mut session, "2026-12-11");

	assert_eq!(last.problem, None);
	assert_eq!(
		last.note.as_deref(),
		Some(
			"Veritas can't tell which disk Backups is on, so it doesn't delete old backups there. This backup went into Household."
		)
	);
	let documents = entries(&backups.join("Household"))
		.into_iter()
		.filter(|file| file.ends_with(".veritas"))
		.count();
	assert_eq!(documents, 41, "every day's copy is kept");
	assert!(!root.path().join("budget/backup-folder-id").exists());
}

fn budget_named(root: &TempDir, name: &str, backups: &Path) -> NativeSession {
	let mut session = household(root, backups);
	session.set_budget_name(name).unwrap();
	session
}

/// A drive that comes and goes at one mount point, as a USB drive does at
/// /Volumes/<its name>. Unplugged when dropped.
struct Plugged(PathBuf);

fn plug(image: &Path, at: &Path) -> Plugged {
	std::fs::create_dir_all(at).unwrap();
	hdiutil(
		&["attach", "-quiet", "-nobrowse", "-noverify", "-mountpoint"],
		&[at, image],
	);
	Plugged(at.to_path_buf())
}

impl Drop for Plugged {
	fn drop(&mut self) {
		detach(&self.0);
	}
}

#[test]
fn a_second_drive_of_the_same_name_swapped_in_never_has_a_copy_pruned() {
	// Two backup drives both named "Backup", swapped at the same mount point
	// for off-site rotation. The second gets the same device number, the
	// same canonical path and inode numbers from the same counter.
	let root = TempDir::new("backup-identity-rotation");
	let volume = root.path().join("Volumes/Backup");
	let (first, second) = (
		root.path().join("first.dmg"),
		root.path().join("second.dmg"),
	);
	for image in [&first, &second] {
		hdiutil(
			&[
				"create", "-quiet", "-size", "64m", "-fs", "APFS", "-volname", "Backup", "-o",
			],
			&[image],
		);
	}
	// Where the second drive's counter starts, so the recorded folder can be
	// made to sit far enough past it for the archive to be steered onto it.
	let second_starts = {
		let _second = plug(&second, &volume);
		let probe = volume.join("Notes");
		std::fs::create_dir(&probe).unwrap();
		inode(&probe)
	};
	let staged = root.path().join("staged");
	let backups = volume.join("Backups");
	let mut session;
	{
		let _first = plug(&first, &volume);
		let photos = volume.join("Photos");
		std::fs::create_dir(&photos).unwrap();
		for n in 0.. {
			let photo = photos.join(format!("{n}.jpg"));
			std::fs::write(&photo, b"").unwrap();
			if inode(&photo) > second_starts + 1024 {
				break;
			}
		}
		std::fs::create_dir(&backups).unwrap();
		session = household(&root, &backups);
		back_up_days(&mut session, "2026-11-01", "2026-12-10");
		std::fs::create_dir(&staged).unwrap();
		archive_copy(
			&backups.join("Household"),
			&staged.join("Household archive"),
		);
		finder_copy(&backups.join("Household"), &staged.join("Household"));
	}
	let recorded = std::fs::read_to_string(root.path().join("budget/backup-folder-id")).unwrap();
	let recorded: u64 = veritas_session::FolderRecord::parse(&recorded)
		.unwrap()
		.folders[0]
		.inode;

	let _second = plug(&second, &volume);
	std::fs::create_dir(&backups).unwrap();
	// Whatever else is on the second drive decides which number the archive
	// gets. Each folder made here takes the next number, and every one that
	// isn't the recorded one is moved aside into Notes.
	let archive = backups.join("Household archive");
	for n in 0.. {
		std::fs::create_dir(&archive).unwrap();
		let got = inode(&archive);
		if got == recorded {
			break;
		}
		assert!(
			got < recorded,
			"this disk image numbered a folder {got}, past the recorded {recorded}, so the archive can't be given the recorded number and the test would prove nothing"
		);
		std::fs::rename(&archive, volume.join(format!("Notes/{n}"))).unwrap();
	}
	for name in entries(&staged.join("Household archive")) {
		std::fs::copy(
			staged.join("Household archive").join(&name),
			archive.join(&name),
		)
		.unwrap();
	}
	finder_copy(&staged.join("Household"), &backups.join("Household"));
	assert_eq!(
		inode(&archive),
		recorded,
		"the archive on the second drive has the recorded folder's number"
	);
	let before = contents(&archive);

	assert_eq!(back_up(&mut session, "2026-12-11").problem, None);
	assert_unchanged(&archive, &before);
}

#[test]
fn a_budget_whose_name_holds_root_keeps_its_folder_record() {
	// `FolderRecord::parse` splits at the first "root ", which here is inside
	// "file 2026-12-10-Beetroot Farm.veritas", so the record reads as none and
	// the round-3 left-alone archive is pruned again.
	let root = TempDir::new("backup-identity-beetroot");
	let backups = root.path().join("Backups");
	std::fs::create_dir(&backups).unwrap();
	let mut session = budget_named(&root, "Beetroot Farm", &backups);
	back_up_days(&mut session, "2026-11-01", "2026-12-10");
	let text = std::fs::read_to_string(root.path().join("budget/backup-folder-id")).unwrap();
	assert!(
		veritas_session::FolderRecord::parse(&text).is_some(),
		"the record reads back:\n{text}"
	);

	let copy = backups.join("Beetroot Farm archive");
	finder_copy(&backups.join("Beetroot Farm"), &copy);
	let zip = std::fs::read(copy.join("2026-12-10-Beetroot Farm.zip")).unwrap();
	for month in 1..=12 {
		std::fs::write(
			copy.join(format!("2025-{month:02}-01-Beetroot Farm.zip")),
			&zip,
		)
		.unwrap();
	}
	let archive = contents(&copy);
	let elsewhere = root.path().join("Other drive");
	std::fs::create_dir(&elsewhere).unwrap();
	std::fs::rename(
		backups.join("Beetroot Farm"),
		elsewhere.join("Beetroot Farm"),
	)
	.unwrap();

	assert_eq!(back_up(&mut session, "2026-12-11").problem, None);
	assert_unchanged(&copy, &archive);
}

const NOT_STEADY: &str = "Veritas doesn't delete old backups automatically on the disk Backups is on. This backup went into Household archive. Delete old backups there yourself when you no longer need them.";

fn move_tree(from: &Path, to: &Path) {
	std::fs::create_dir_all(to).unwrap();
	for name in support::entries(from) {
		std::fs::copy(from.join(&name), to.join(&name)).unwrap();
	}
	// Finder's ._ files on exFAT can make the first pass find it not empty.
	let gone = (0..10).any(|_| std::fs::remove_dir_all(from).is_ok() || !from.exists());
	assert!(gone, "{from:?} is still there");
}

fn inode(path: &Path) -> u64 {
	std::os::unix::fs::MetadataExt::ino(&std::fs::metadata(path).unwrap())
}

/// Everything `folder` held is still there, byte for byte, and all it gained
/// is the backup made on `day`, with the `._` files exFAT keeps beside them.
fn assert_kept(folder: &Path, before: &BTreeMap<String, Vec<u8>>, day: &str) {
	let now = contents(folder);
	let changed: Vec<&String> = before
		.iter()
		.filter(|(file, bytes)| now.get(*file) != Some(bytes))
		.map(|(file, _)| file)
		.collect();
	let added: Vec<&String> = now
		.keys()
		.filter(|file| !before.contains_key(*file) && !file.starts_with("._"))
		.collect();
	assert!(changed.is_empty(), "{folder:?} lost or changed {changed:?}");
	assert_eq!(
		added,
		[
			&format!("{day}-Household.veritas"),
			&format!("{day}-Household.zip")
		]
	);
}

#[test]
fn an_archive_put_back_on_an_exfat_stick_is_never_taken_for_the_folder_moved_off_it() {
	// exFAT numbers a folder by where its entry sits in the directory, so a
	// folder made where a deleted one was gets the deleted one's inode. The
	// person moves the budget's folder off the stick, ejects it, and later
	// puts an archive copy of the backups back on it. exFAT doesn't support
	// persistent IDs, so nothing on it is ever recorded or pruned.
	let root = TempDir::new("backup-identity-exfat-slot");
	let stick = root.path().join("stick.dmg");
	hdiutil(
		&[
			"create", "-quiet", "-size", "64m", "-fs", "ExFAT", "-volname", "STICK", "-o",
		],
		&[&stick],
	);
	let volume = root.path().join("Volumes/STICK");
	let backups = volume.join("Backups");
	let on_the_mac = root.path().join("On the Mac");
	std::fs::create_dir(&on_the_mac).unwrap();
	let mut session;
	let moved;
	{
		let _stick = plug(&stick, &volume);
		std::fs::create_dir(&backups).unwrap();
		session = household(&root, &backups);
		back_up_days(&mut session, "2026-11-01", "2026-12-10");
		archive_copy(
			&backups.join("Household"),
			&on_the_mac.join("Household archive"),
		);
		moved = inode(&backups.join("Household"));
		move_tree(&backups.join("Household"), &on_the_mac.join("Household"));
	}
	assert!(!root.path().join("budget/backup-folder-id").exists());
	// Whether the archive lands in the freed entry depends on whether a
	// Finder ._ file got there first, so the person may plug it in again.
	let archive = backups.join("Household archive");
	let mut plugged = None;
	for _ in 0..8 {
		let stick = plug(&stick, &volume);
		if archive.exists() {
			std::fs::remove_dir_all(&archive).unwrap();
		}
		finder_copy(&on_the_mac.join("Household archive"), &archive);
		if inode(&archive) == moved {
			plugged = Some(stick);
			break;
		}
	}
	assert!(
		plugged.is_some(),
		"the archive never took the moved folder's entry"
	);
	let before = contents(&archive);

	let last = back_up(&mut session, "2026-12-11");

	assert_eq!(last.problem, None);
	assert_kept(&archive, &before, "2026-12-11");
	assert!(last.pruned_document_days.is_empty());
	assert_eq!(last.note.as_deref(), Some(NOT_STEADY));
	assert!(!root.path().join("budget/backup-folder-id").exists());
}

/// A shell that names the volume but can't say whether it supports
/// persistent IDs.
struct UuidOnly;

impl veritas_session::VolumeIds for UuidOnly {
	fn volume_id(&self, root: &Path) -> Option<String> {
		support::ByUuid.volume_id(root)
	}

	fn supports_persistent_ids(&self, _root: &Path) -> Option<bool> {
		None
	}
}

#[test]
fn without_word_of_persistent_ids_nothing_is_ever_pruned_or_recorded() {
	let root = TempDir::new("backup-identity-no-persistent-ids");
	let backups = root.path().join("Backups");
	std::fs::create_dir(&backups).unwrap();
	let mut session = household(&root, &backups);
	session.set_volume_ids(Some(std::sync::Arc::new(UuidOnly)));

	let first = back_up(&mut session, "2026-11-01");
	back_up_days(&mut session, "2026-11-02", "2026-12-10");
	let last = back_up(&mut session, "2026-12-11");

	let note = "Veritas doesn't delete old backups automatically on the disk Backups is on. This backup went into Household. Delete old backups there yourself when you no longer need them.";
	let documents = entries(&backups.join("Household"))
		.into_iter()
		.filter(|file| file.ends_with(".veritas"))
		.count();
	assert_eq!(documents, 41, "every day's copy is kept");
	assert_eq!((first.problem, first.note.as_deref()), (None, Some(note)));
	assert_eq!((last.problem, last.note.as_deref()), (None, Some(note)));
	assert!(!root.path().join("budget/backup-folder-id").exists());
}
