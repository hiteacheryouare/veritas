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
use veritas_session::{Cadence, Session, SessionOptions, run_backup};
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
	session.set_volume_ids(Some(std::sync::Arc::new(support::ByDevice)));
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
	let left = entries(root.path().join("budget").as_path());
	assert!(
		left.iter()
			.all(|entry| entry == veritas_session::BACKUP_FOLDER_ID_FILE
				|| (!entry.contains("backup") && !entry.ends_with(".partial"))),
		"nothing is left in the working copy's folder but the folder it recorded: {left:?}"
	);
	assert!(
		left.iter()
			.any(|entry| entry == veritas_session::BACKUP_FOLDER_ID_FILE)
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
	// self-check refuses it.
	let conn = Connection::open(dir.join("db.sqlite")).unwrap();
	let account: String = conn
		.query_row("SELECT id FROM accounts LIMIT 1", [], |row| row.get(0))
		.unwrap();
	conn.execute(
		"INSERT INTO actual_account_types (account_id, type) VALUES (?1, 'savings')",
		[account],
	)
	.unwrap();
	drop(conn);
	let mut session = NativeSession::open(&dir, SessionOptions::default()).unwrap();
	session.set_backup_folder(Some(backups.clone()));
	session.set_volume_ids(Some(std::sync::Arc::new(support::ByDevice)));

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
	assert_eq!(
		problem,
		"We checked the export against the budget and they didn't match, so nothing was written. Budget › Check Budget for Problems… may find the cause."
	);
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
	let id = session.document_header().unwrap().budget_id;
	let folder = veritas_session::budget_folder(
		&backups,
		"Household",
		&id,
		&veritas_session::Volume::Unnamed,
		true,
	)
	.unwrap()
	.unwrap();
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
	session.set_volume_ids(Some(std::sync::Arc::new(support::ByDevice)));

	let plan = session.start_backup(day("2026-12-14"), "Test Mac").unwrap();
	let result = run_backup(plan);

	assert!(
		result
			.problem
			.unwrap()
			.contains("we can't find the backup folder")
	);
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
	other.set_volume_ids(Some(std::sync::Arc::new(support::ByDevice)));

	back_up(&mut session, "2026-12-14");
	back_up(&mut other, "2026-12-14");

	let folders = entries(&backups);
	assert_eq!(folders.len(), 2, "{folders:?}");
	assert!(folders.contains(&"Household".to_owned()));
	assert!(!other.backup_is_due(day("2026-12-14")).unwrap());
	assert!(!session.backup_is_due(day("2026-12-14")).unwrap());
}

fn every_day(from: &str, to: &str) -> Vec<NaiveDate> {
	day(from)
		.iter_days()
		.take_while(|current| *current <= day(to))
		.collect()
}

fn kept_days(folder: &Path, name: &str, extension: &str) -> Vec<String> {
	let suffix = format!("-{name}.{extension}");
	entries(folder)
		.into_iter()
		.filter(|file| {
			std::fs::symlink_metadata(folder.join(file)).is_ok_and(|metadata| metadata.is_file())
		})
		.filter_map(|file| file.strip_suffix(&suffix).map(str::to_owned))
		.collect()
}

fn marker_id(folder: &Path) -> String {
	std::fs::read_to_string(folder.join(".veritas-budget-id"))
		.unwrap()
		.lines()
		.next()
		.unwrap()
		.to_owned()
}

fn hidden_leftovers(dir: &Path) -> Vec<String> {
	if !dir.is_dir() {
		return Vec::new();
	}
	entries(dir)
		.into_iter()
		.filter(|file| file.ends_with(".partial"))
		.collect()
}

#[test]
fn a_backup_folder_shared_with_the_users_files_and_look_alike_budgets_keeps_them_all() {
	// R-REL-4: the folder Ryan picks already holds his own Actual exports,
	// which Actual names `YYYY-MM-DD-<budget>.zip` too. Three budgets back up
	// into it: "Home", "home" (one name to a case-insensitive disk) and
	// "Home Office".
	let Setup {
		root,
		backups,
		session: home,
		name: _,
	} = setup("daily-shared");
	let mut budgets = vec![home];
	for (label, name) in [("lower", "home"), ("office", "Home Office")] {
		let mut other = NativeSession::import_actual_zip(
			&fixture(),
			&root.path().join(label),
			SessionOptions::default(),
		)
		.unwrap();
		other.set_budget_name(name).unwrap();
		other.set_backup_folder(Some(backups.clone()));
		other.set_volume_ids(Some(std::sync::Arc::new(support::ByDevice)));
		budgets.push(other);
	}
	budgets[0].set_budget_name("Home").unwrap();
	let mine = [
		(
			"2025-06-01-Home.zip",
			b"exported from Actual by hand".as_slice(),
		),
		("Home notes.txt", b"which account is which"),
		("Taxes/2025-01-01-Home.zip", b"kept for the IRS"),
		("Home/2026-11-02-Home copy.zip", b"a copy I made"),
		("Home/Home.zip", b"no date"),
		(
			"Home/2026-10-02-Home.veritas/inside.txt",
			b"a folder named like a backup",
		),
	];
	std::fs::create_dir_all(backups.join("Taxes")).unwrap();
	std::fs::create_dir_all(backups.join("Home/2026-10-02-Home.veritas")).unwrap();
	for (path, bytes) in mine {
		std::fs::write(backups.join(path), bytes).unwrap();
	}
	std::os::unix::fs::symlink(
		backups.join("Home notes.txt"),
		backups.join("Home/2026-10-01-Home.zip"),
	)
	.unwrap();

	for today in every_day("2026-11-01", "2026-12-10") {
		let today = today.format("%Y-%m-%d").to_string();
		for budget in &mut budgets {
			let result = back_up(budget, &today);
			assert_eq!(result.problem, None, "{today}");
		}
	}

	for (path, bytes) in mine {
		assert_eq!(std::fs::read(backups.join(path)).unwrap(), bytes, "{path}");
	}
	assert_eq!(
		std::fs::read_link(backups.join("Home/2026-10-01-Home.zip")).unwrap(),
		backups.join("Home notes.txt")
	);
	let expected = [
		"2026-11-22",
		"2026-11-29",
		"2026-11-30",
		"2026-12-04",
		"2026-12-05",
		"2026-12-06",
		"2026-12-07",
		"2026-12-08",
		"2026-12-09",
		"2026-12-10",
	];
	let folders: Vec<String> = entries(&backups)
		.into_iter()
		.filter(|entry| backups.join(entry).join(".veritas-budget-id").is_file())
		.collect();
	assert_eq!(folders.len(), 3, "{folders:?}");
	for budget in &budgets {
		let id = budget.document_header().unwrap().budget_id;
		let name = budget.budget_name().unwrap().unwrap();
		let folder = folders
			.iter()
			.map(|entry| backups.join(entry))
			.find(|folder| marker_id(folder) == id)
			.unwrap_or_else(|| panic!("{name} has no folder"));
		for extension in ["zip", "veritas"] {
			assert_eq!(
				kept_days(&folder, &name, extension),
				expected,
				"{name} {extension} in {}",
				folder.display()
			);
		}
		let DocumentCheck::Valid(copy) =
			read_document_header(&folder.join(format!("2026-12-10-{name}.veritas"))).unwrap()
		else {
			panic!("{name}'s copy isn't a document");
		};
		assert_eq!(
			copy.budget_id, id,
			"{name}'s folder holds another budget's copy"
		);
	}
}

#[test]
fn a_read_only_backup_folder_is_reported_leaves_the_old_backups_and_never_stops_editing() {
	// R-REL-4: a drive mounted read-only, or a folder whose permissions changed.
	use std::os::unix::fs::PermissionsExt;
	let Setup {
		root: _root,
		backups,
		mut session,
		name: _,
	} = setup("daily-read-only");
	let read_only = |path: &Path, yes: bool| {
		std::fs::set_permissions(
			path,
			std::fs::Permissions::from_mode(if yes { 0o555 } else { 0o755 }),
		)
		.unwrap();
	};

	read_only(&backups, true);
	let refused = back_up(&mut session, "2026-12-14");
	read_only(&backups, false);
	assert!(refused.problem.is_some());
	assert!(!refused.wrote_anything());
	assert!(entries(&backups).is_empty());
	assert!(session.backup_is_due(day("2026-12-14")).unwrap());
	rename_first_account(&mut session, "Edited after the failed backup");

	assert_eq!(back_up(&mut session, "2026-12-15").problem, None);
	let folder = backups.join("Household");
	let before = entries(&folder);
	let zip = std::fs::read(folder.join("2026-12-15-Household.zip")).unwrap();

	read_only(&folder, true);
	let refused = back_up(&mut session, "2026-12-16");
	read_only(&folder, false);
	assert!(refused.problem.is_some());
	assert_eq!(refused.actual, None);
	assert_eq!(refused.document, None);
	assert_eq!(
		entries(&folder),
		before,
		"nothing new and nothing half written"
	);
	assert_eq!(
		std::fs::read(folder.join("2026-12-15-Household.zip")).unwrap(),
		zip
	);
	assert_eq!(
		session.last_backup().unwrap().problem,
		refused.problem,
		"the failure is what the banner shows"
	);
	rename_first_account(&mut session, "Edited after the second failed backup");
	assert!(session.backup_is_due(day("2026-12-16")).unwrap());

	assert_eq!(back_up(&mut session, "2026-12-16").problem, None);
	assert!(folder.join("2026-12-16-Household.veritas").is_file());
}

#[test]
fn two_windows_first_backing_up_two_budgets_with_one_name_at_once_keep_them_apart() {
	// R-REL-4: the same Actual zip imported twice is two budgets with one
	// name. Opened in two windows on the first day, both runs look for the
	// budget's folder at the same moment.
	let Setup {
		root,
		backups,
		mut session,
		name: _,
	} = setup("daily-race");
	let mut other = NativeSession::import_actual_zip(
		&fixture(),
		&root.path().join("other"),
		SessionOptions::default(),
	)
	.unwrap();
	other.set_budget_name("Household").unwrap();
	let ids = [
		session.document_header().unwrap().budget_id,
		other.document_header().unwrap().budget_id,
	];
	for attempt in 0..30 {
		let shared = backups.join(format!("attempt {attempt}"));
		std::fs::create_dir(&shared).unwrap();
		session.set_backup_folder(Some(shared.clone()));
		session.set_volume_ids(Some(std::sync::Arc::new(support::ByDevice)));
		other.set_backup_folder(Some(shared.clone()));
		other.set_volume_ids(Some(std::sync::Arc::new(support::ByDevice)));
		let plans = [
			session.start_backup(day("2026-12-14"), "Test Mac").unwrap(),
			other.start_backup(day("2026-12-14"), "Test Mac").unwrap(),
		];
		let start = std::sync::Arc::new(std::sync::Barrier::new(2));
		let runs: Vec<_> = plans
			.into_iter()
			.map(|plan| {
				let start = std::sync::Arc::clone(&start);
				std::thread::spawn(move || {
					start.wait();
					run_backup(plan)
				})
			})
			.collect();
		let results: Vec<_> = runs.into_iter().map(|run| run.join().unwrap()).collect();

		for (result, id) in results.iter().zip(&ids) {
			assert_eq!(result.problem, None, "attempt {attempt}");
			let copy = result.document.as_ref().unwrap();
			let DocumentCheck::Valid(header) = read_document_header(copy).unwrap() else {
				panic!("attempt {attempt}: not a document");
			};
			assert_eq!(
				&header.budget_id,
				id,
				"attempt {attempt}: {}",
				copy.display()
			);
			assert_eq!(marker_id(copy.parent().unwrap()), *id, "attempt {attempt}");
		}
		assert_eq!(
			entries(&shared).len(),
			2,
			"attempt {attempt}: {:?}",
			entries(&shared)
		);
	}
}

const KILL_DIR: &str = "VERITAS_BACKUP_KILL_DIR";
const KILL_FIRST_DAY: &str = "VERITAS_BACKUP_KILL_FIRST_DAY";

fn say(line: &str) {
	use std::io::Write;
	println!("\nbackup-{line}");
	std::io::stdout().flush().unwrap();
}

#[test]
#[ignore = "helper process, spawned and killed by the backup kill tests"]
fn back_up_a_day_at_a_time_until_killed() {
	let Some(dir) = std::env::var_os(KILL_DIR) else {
		return;
	};
	let dir = PathBuf::from(dir);
	let mut session = NativeSession::open(&dir.join("budget"), SessionOptions::default()).unwrap();
	session.set_backup_folder(Some(dir.join("Backups")));
	session.set_volume_ids(Some(std::sync::Arc::new(support::ByDevice)));
	let mut today = day(&std::env::var(KILL_FIRST_DAY).unwrap());
	say("ready");
	loop {
		let result = back_up(&mut session, &today.format("%Y-%m-%d").to_string());
		assert_eq!(result.problem, None);
		say(&format!("done {today}"));
		today = today.succ_opt().unwrap();
	}
}

/// Starts the helper on `first_day`, kills it `delay` after it is ready, and
/// returns the days whose runs it finished.
fn back_up_and_kill(
	dir: &Path,
	first_day: NaiveDate,
	delay: std::time::Duration,
) -> Vec<NaiveDate> {
	run_helper_and_kill(dir, first_day, |events| {
		events.ready();
		std::thread::sleep(delay);
	})
}

/// Runs the helper until it finishes one day, then kills it. Returns that
/// run's days and the window the kill moments spread over: twice the time
/// that day took, so on a slow machine kills still land mid-write.
fn time_a_finished_day(dir: &Path, first_day: NaiveDate) -> (Vec<NaiveDate>, std::time::Duration) {
	let mut took = std::time::Duration::ZERO;
	let done = run_helper_and_kill(dir, first_day, |events| {
		events.ready();
		let started = std::time::Instant::now();
		events.finished_a_day();
		took = started.elapsed();
	});
	let window = (took * 2).max(std::time::Duration::from_millis(400));
	(done, window)
}

/// The day after the next one a run could have started, so every run gets
/// a day nothing has touched.
fn next_first_day(done: &[NaiveDate], first_day: NaiveDate) -> NaiveDate {
	done.last()
		.map_or(first_day, |last| last.succ_opt().unwrap())
		.succ_opt()
		.unwrap()
}

struct HelperEvents {
	ready: std::sync::mpsc::Receiver<()>,
	finished: std::sync::mpsc::Receiver<()>,
}

impl HelperEvents {
	fn ready(&self) {
		self.wait(
			&self.ready,
			"the backing-up process never opened the budget",
		);
	}

	fn finished_a_day(&self) {
		self.wait(
			&self.finished,
			"the backing-up process never finished a day",
		);
	}

	fn wait(&self, events: &std::sync::mpsc::Receiver<()>, failure: &str) {
		assert!(events.recv_timeout(HELPER_WAIT).is_ok(), "{failure}");
	}
}

/// How long a step of the helper may take before the test gives up. Only a
/// failure waits this long, so it allows for a machine running every other
/// test and two builds at once.
const HELPER_WAIT: std::time::Duration = std::time::Duration::from_secs(300);

/// Kills the helper the moment a temporary file it hasn't left before
/// shows up in `dir`, so the kill lands mid-write however loaded the
/// machine is. Returns the days it finished, and whether a new temporary
/// file was still there after the kill (the write could finish in between).
fn kill_once_a_write_begins(
	run_dir: &Path,
	first_day: NaiveDate,
	dir: &Path,
) -> (Vec<NaiveDate>, bool) {
	let before = hidden_leftovers(dir);
	let fresh = |names: Vec<String>| names.into_iter().any(|name| !before.contains(&name));
	let done = run_helper_and_kill(run_dir, first_day, |events| {
		events.ready();
		let deadline = std::time::Instant::now() + HELPER_WAIT;
		while !fresh(hidden_leftovers(dir)) {
			assert!(
				std::time::Instant::now() < deadline,
				"no write began in {}",
				dir.display()
			);
			std::thread::sleep(std::time::Duration::from_micros(100));
		}
	});
	(done, fresh(hidden_leftovers(dir)))
}

fn run_helper_and_kill(
	dir: &Path,
	first_day: NaiveDate,
	until_kill: impl FnOnce(&HelperEvents),
) -> Vec<NaiveDate> {
	use std::io::BufRead;
	// Killed, it never removes what it was writing there.
	let temporary = dir.join("temporary");
	std::fs::create_dir_all(&temporary).unwrap();
	let mut child = std::process::Command::new(std::env::current_exe().unwrap())
		.args([
			"--exact",
			"back_up_a_day_at_a_time_until_killed",
			"--ignored",
			"--nocapture",
			"--test-threads=1",
		])
		.env(KILL_DIR, dir)
		.env("TMPDIR", &temporary)
		.env(KILL_FIRST_DAY, first_day.format("%Y-%m-%d").to_string())
		.stdin(std::process::Stdio::null())
		.stdout(std::process::Stdio::piped())
		.stderr(std::process::Stdio::null())
		.spawn()
		.unwrap();
	let stdout = child.stdout.take().unwrap();
	let (ready, started) = std::sync::mpsc::channel();
	let (finished, finishes) = std::sync::mpsc::channel();
	let reader = std::thread::spawn(move || {
		let mut done = Vec::new();
		for line in std::io::BufReader::new(stdout)
			.lines()
			.map_while(Result::ok)
		{
			if line == "backup-ready" {
				let _ = ready.send(());
			} else if let Some(day_done) = line.strip_prefix("backup-done ") {
				done.push(day(day_done));
				let _ = finished.send(());
			}
		}
		done
	});
	let events = HelperEvents {
		ready: started,
		finished: finishes,
	};
	let waited = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| until_kill(&events)));
	if let Err(failure) = waited {
		let _ = child.kill();
		std::panic::resume_unwind(failure);
	}
	child.kill().unwrap();
	child.wait().unwrap();
	reader.join().unwrap()
}

/// The same kill moments on every run.
struct Moments(u64);

impl Moments {
	fn next_delay(&mut self, window: std::time::Duration) -> std::time::Duration {
		self.0 ^= self.0 << 13;
		self.0 ^= self.0 >> 7;
		self.0 ^= self.0 << 17;
		let window = u64::try_from(window.as_micros()).unwrap_or(u64::MAX).max(1);
		std::time::Duration::from_micros(self.0 % window)
	}
}

/// Checks every file in the budget's backup folder that wears Veritas's
/// naming: a `.veritas` copy loads whole, a zip ends in its central directory.
fn assert_every_named_backup_is_whole(folder: &Path, scratch: &Path, kill: usize) {
	// A kill before the first run creates the budget's folder leaves nothing to check.
	if !folder.is_dir() {
		return;
	}
	for file in entries(folder) {
		let Some((_, kind)) = veritas_session::parse_backup_file_name(&file, "Household") else {
			continue;
		};
		let path = folder.join(&file);
		match kind {
			veritas_session::BackupKind::Document => {
				let loaded = scratch.join(format!("check-{kill}-{file}"));
				match veritas_store::load_document(&path, &loaded).unwrap() {
					veritas_store::Checked::Valid(_) => {}
					veritas_store::Checked::Refused(refusal) => {
						panic!("kill {kill}: {file} counts as a backup but is refused: {refusal}")
					}
				}
				let _ = std::fs::remove_file(&loaded);
			}
			veritas_session::BackupKind::Actual => {
				let bytes = std::fs::read(&path).unwrap();
				let tail = &bytes[bytes.len().saturating_sub(64 * 1024)..];
				assert!(
					tail.windows(4).any(|window| window == b"PK\x05\x06"),
					"kill {kill}: {file} counts as a backup but is cut short ({} bytes)",
					bytes.len()
				);
			}
		}
	}
}

fn kills() -> usize {
	std::env::var("VERITAS_CRASH_KILLS")
		.ok()
		.and_then(|kills| kills.parse().ok())
		.unwrap_or(12)
}

#[test]
fn a_backup_killed_at_any_moment_never_leaves_a_half_file_that_counts_as_a_backup() {
	// R-REL-4: Veritas is quit, crashes or loses power while the day's run
	// writes. Whatever wears a backup's name afterwards is a whole backup,
	// and the budget opens and backs up again.
	let Setup {
		root,
		backups,
		session,
		name: _,
	} = setup("daily-kill");
	drop(session);
	let scratch = root.path().join("checks");
	std::fs::create_dir(&scratch).unwrap();
	let folder = backups.join("Household");
	let mut moments = Moments(0x2c_2026_1214);
	let (done, window) = time_a_finished_day(root.path(), day("2026-01-01"));
	let mut first_day = next_first_day(&done, day("2026-01-01"));
	assert_every_named_backup_is_whole(&folder, &scratch, usize::MAX);
	for kill in 0..kills() {
		let done = back_up_and_kill(root.path(), first_day, moments.next_delay(window));
		first_day = next_first_day(&done, first_day);
		assert_every_named_backup_is_whole(&folder, &scratch, kill);
	}

	let mut session =
		NativeSession::open(&root.path().join("budget"), SessionOptions::default()).unwrap();
	session.set_backup_folder(Some(backups.clone()));
	session.set_volume_ids(Some(std::sync::Arc::new(support::ByDevice)));
	assert!(session.backup_is_due(first_day).unwrap());
	let result = back_up(&mut session, &first_day.format("%Y-%m-%d").to_string());
	assert_eq!(result.problem, None);
	assert_every_named_backup_is_whole(&folder, &scratch, usize::MAX);
}

#[test]
fn a_backup_cut_short_leaves_no_temporary_files_once_a_later_run_is_done() {
	// R-REL-4: a run killed mid-write leaves its temporary files: a hidden
	// partial in the backup folder (which syncs to OneDrive) and a whole copy
	// of the budget in the working copy's folder. Like a snapshot's, they're
	// left for an hour in case a writer is still filling them, and a later
	// run clears them.
	let Setup {
		root,
		backups,
		session,
		name: _,
	} = setup("daily-leftovers");
	drop(session);
	let working = root.path().join("budget");
	let folder = backups.join("Household");
	let mut first_day = day("2026-01-01");
	for dir in [&working, &folder] {
		let mut cut_short = false;
		for _ in 0..20 {
			let (done, left) = kill_once_a_write_begins(root.path(), first_day, dir);
			first_day = next_first_day(&done, first_day);
			if left {
				cut_short = true;
				break;
			}
		}
		assert!(cut_short, "no kill landed mid-write in {}", dir.display());
	}
	for dir in [&working, &folder] {
		for file in hidden_leftovers(dir) {
			support::age_file(&dir.join(file), std::time::Duration::from_secs(2 * 60 * 60));
		}
	}

	let mut session = NativeSession::open(&working, SessionOptions::default()).unwrap();
	session.set_backup_folder(Some(backups.clone()));
	session.set_volume_ids(Some(std::sync::Arc::new(support::ByDevice)));
	let later = first_day.checked_add_days(chrono::Days::new(3)).unwrap();
	assert_eq!(
		back_up(&mut session, &later.format("%Y-%m-%d").to_string()).problem,
		None
	);

	assert_eq!(
		[hidden_leftovers(&folder), hidden_leftovers(&working)],
		[Vec::<String>::new(), Vec::new()],
		"left in the backup folder and in the working copy's folder"
	);
}

#[test]
fn asking_whether_a_backup_is_due_reads_the_session_and_leaves_the_folder_to_the_caller() {
	// R-REL-4: the folder may be a stalled network volume, so the session is
	// held only to read the probe, and the folder is read afterwards.
	let Setup {
		root: _root,
		backups,
		mut session,
		name: _,
	} = setup("daily-probe");
	session.set_backup_folder(Some(backups.join("not there")));
	session.set_volume_ids(Some(std::sync::Arc::new(support::ByDevice)));

	let probe = session.backup_probe().unwrap().unwrap();

	assert_eq!(probe.name, "Household");
	assert!(probe.is_due(day("2026-12-14"), Cadence::Daily).is_err());
	session.set_backup_folder(None);
	assert!(session.backup_probe().unwrap().is_none());
}

#[test]
fn a_renamed_budget_keeps_one_folder_and_its_history_under_the_new_name() {
	// R-REL-4
	let Setup {
		root: _root,
		backups,
		mut session,
		name: _,
	} = setup("daily-rename");
	for today in every_day("2026-11-01", "2026-12-10") {
		let today = today.format("%Y-%m-%d").to_string();
		assert_eq!(back_up(&mut session, &today).problem, None);
	}
	let before = entries(&backups);
	assert_eq!(before, ["Household"]);

	session.set_budget_name("Family").unwrap();
	let result = back_up(&mut session, "2026-12-11");

	assert_eq!(result.problem, None);
	assert_eq!(
		entries(&backups),
		["Family"],
		"the folder was renamed, not copied"
	);
	let kept = kept_days(&backups.join("Family"), "Family", "zip");
	assert_eq!(kept.last().map(String::as_str), Some("2026-12-11"));
	assert!(kept.len() > 1, "the old files came along: {kept:?}");
	assert!(
		!hidden_leftovers(&backups.join("Family"))
			.iter()
			.any(|f| f.contains("Household"))
	);
	assert!(
		!session.backup_is_due(day("2026-12-11")).unwrap(),
		"due is asked of the renamed folder"
	);
}

#[test]
fn a_budget_renamed_midyear_keeps_one_history_and_steps_around_the_users_folder_and_link() {
	// R-REL-4: backed up every day from 2026-01-15 to 2027-01-03 except a
	// holiday from 2026-12-20 to 2026-12-27, renamed in June, then renamed
	// again to a name the user already has a folder of, and a link, called.
	// 2026 has an ISO week 53, from 2026-12-28 to 2027-01-03.
	let Setup {
		root,
		backups,
		mut session,
		name: _,
	} = setup("daily-rename-year");
	let holiday = day("2026-12-20")..=day("2026-12-27");
	for today in every_day("2026-01-15", "2027-01-03")
		.into_iter()
		.filter(|today| !holiday.contains(today))
	{
		if today == day("2026-06-15") {
			session.set_budget_name("Family").unwrap();
		}
		let today = today.format("%Y-%m-%d").to_string();
		assert_eq!(back_up(&mut session, &today).problem, None, "{today}");
		let name = session.budget_name().unwrap().unwrap();
		let folder = backups.join(&name);
		let zips = kept_days(&folder, &name, "zip");
		assert_eq!(zips.last(), Some(&today));
		assert!(zips.len() <= 23, "{today}: {} zips kept", zips.len());
	}
	assert_eq!(entries(&backups), ["Family"]);
	let family = backups.join("Family");
	let year = [
		"2026-02-28",
		"2026-03-31",
		"2026-04-30",
		"2026-05-31",
		"2026-06-30",
		"2026-07-31",
		"2026-08-31",
		"2026-09-30",
		"2026-10-31",
		"2026-11-30",
		// the newest of the weeks before the holiday week, which has none
		"2026-12-06",
		"2026-12-13",
		"2026-12-19",
		// the last seven days, all in week 53, which is one week across New Year
		"2026-12-28",
		"2026-12-29",
		"2026-12-30",
		"2026-12-31",
		"2027-01-01",
		"2027-01-02",
		"2027-01-03",
	];
	for extension in ["zip", "veritas"] {
		assert_eq!(kept_days(&family, "Family", extension), year, "{extension}");
	}
	assert!(
		entries(&family)
			.iter()
			.all(|file| !file.contains("Household")),
		"{:?}",
		entries(&family)
	);

	let mine = backups.join("Budget 2027");
	std::fs::create_dir(&mine).unwrap();
	std::fs::write(mine.join("2027-01-01-Budget 2027.zip"), b"exported by hand").unwrap();
	let elsewhere = root.path().join("Elsewhere");
	std::fs::create_dir(&elsewhere).unwrap();
	std::os::unix::fs::symlink(&elsewhere, backups.join("Budget 2027 2")).unwrap();
	session.set_budget_name("Budget 2027").unwrap();
	assert_eq!(back_up(&mut session, "2027-01-04").problem, None);

	assert_eq!(entries(&mine), ["2027-01-01-Budget 2027.zip"]);
	assert!(
		entries(&elsewhere).is_empty(),
		"nothing went through the link"
	);
	assert_eq!(
		entries(&backups),
		["Budget 2027", "Budget 2027 2", "Budget 2027 3"]
	);
	let moved = backups.join("Budget 2027 3");
	assert_eq!(
		marker_id(&moved),
		session.document_header().unwrap().budget_id
	);
	let after = [
		"2026-02-28",
		"2026-03-31",
		"2026-04-30",
		"2026-05-31",
		"2026-06-30",
		"2026-07-31",
		"2026-08-31",
		"2026-09-30",
		"2026-10-31",
		"2026-11-30",
		"2026-12-13",
		"2026-12-19",
		"2026-12-29",
		"2026-12-30",
		"2026-12-31",
		"2027-01-01",
		"2027-01-02",
		"2027-01-03",
		"2027-01-04",
	];
	for extension in ["zip", "veritas"] {
		assert_eq!(
			kept_days(&moved, "Budget 2027", extension),
			after,
			"{extension}"
		);
	}
	assert!(!session.backup_is_due(day("2027-01-04")).unwrap());
}

#[test]
fn weekly_backups_run_once_per_iso_week_through_week_53_and_keep_the_tiers() {
	// R-REL-4: opened every day from 2026-11-01 to 2027-02-15 except a holiday
	// from 2026-12-21 to 2026-12-30. Week 53 (2026-12-28 to 2027-01-03) is
	// first opened on Thursday 2026-12-31.
	let Setup {
		root: _root,
		backups,
		mut session,
		name: _,
	} = setup("weekly");
	let holiday = day("2026-12-21")..=day("2026-12-30");
	let mut ran = Vec::new();
	for today in every_day("2026-11-01", "2027-02-15")
		.into_iter()
		.filter(|today| !holiday.contains(today))
	{
		let probe = session.backup_probe().unwrap().unwrap();
		if probe.is_due(today, Cadence::Weekly).unwrap() {
			let today = today.format("%Y-%m-%d").to_string();
			assert_eq!(back_up(&mut session, &today).problem, None, "{today}");
			ran.push(today);
		}
	}

	assert_eq!(
		ran,
		[
			"2026-11-01",
			"2026-11-02",
			"2026-11-09",
			"2026-11-16",
			"2026-11-23",
			"2026-11-30",
			"2026-12-07",
			"2026-12-14",
			"2026-12-31",
			"2027-01-04",
			"2027-01-11",
			"2027-01-18",
			"2027-01-25",
			"2027-02-01",
			"2027-02-08",
			"2027-02-15",
		]
	);
	let expected = [
		"2026-11-30",
		"2026-12-31",
		"2027-01-04",
		"2027-01-11",
		"2027-01-18",
		"2027-01-25",
		"2027-02-01",
		"2027-02-08",
		"2027-02-15",
	];
	for extension in ["zip", "veritas"] {
		assert_eq!(
			kept_days(&backups.join("Household"), "Household", extension),
			expected
		);
	}
}

#[test]
fn a_budgets_own_folder_inside_another_budgets_folder_or_on_the_default_prunes_only_its_own() {
	// R-REL-4: Household uses the default folder. A second "Household" is
	// given Household's backup folder as its own, and Holiday Fund is given
	// the default folder itself.
	let Setup {
		root,
		backups,
		session: household,
		name: _,
	} = setup("own-folders");
	let mut budgets = vec![(household, backups.clone())];
	for (label, name, folder) in [
		("twin", "Household", backups.join("Household")),
		("holiday", "Holiday Fund", backups.clone()),
	] {
		let mut other = NativeSession::import_actual_zip(
			&fixture(),
			&root.path().join(label),
			SessionOptions::default(),
		)
		.unwrap();
		other.set_budget_name(name).unwrap();
		budgets.push((other, folder));
	}
	for today in every_day("2026-11-01", "2026-12-10") {
		let today = today.format("%Y-%m-%d").to_string();
		for (budget, folder) in &mut budgets {
			budget.set_backup_folder(Some(folder.clone()));
			budget.set_volume_ids(Some(std::sync::Arc::new(support::ByDevice)));
			assert_eq!(back_up(budget, &today).problem, None, "{today}");
		}
	}

	let expected = [
		"2026-11-22",
		"2026-11-29",
		"2026-11-30",
		"2026-12-04",
		"2026-12-05",
		"2026-12-06",
		"2026-12-07",
		"2026-12-08",
		"2026-12-09",
		"2026-12-10",
	];
	assert_eq!(entries(&backups), ["Holiday Fund", "Household"]);
	let household = backups.join("Household");
	let twin = household.join("Household");
	for (folder, name, budget) in [
		(&household, "Household", 0),
		(&twin, "Household", 1),
		(&backups.join("Holiday Fund"), "Holiday Fund", 2),
	] {
		assert_eq!(
			marker_id(folder),
			budgets[budget].0.document_header().unwrap().budget_id,
			"{}",
			folder.display()
		);
		for extension in ["zip", "veritas"] {
			assert_eq!(
				kept_days(folder, name, extension),
				expected,
				"{} {extension}",
				folder.display()
			);
		}
	}
}
