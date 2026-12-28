use std::fs;
use std::io::ErrorKind;
use std::path::{Path, PathBuf};
use std::time::Duration;

use chrono::{DateTime, NaiveDateTime, TimeDelta, Utc};
use rusqlite::OpenFlags;
use veritas_domain::CoreError;

use crate::fsio::{
	budget_error, reserve_partial, storage_error, sweep_stale_partials, sync_dir, utf8,
};
use crate::lock::WriterLock;
use crate::retention::{RetentionPolicy, expired};

pub const SNAPSHOTS_DIR: &str = "snapshots";

const STAMP: &str = "%Y%m%dT%H%M%S%3fZ";
const EXTENSION: &str = ".sqlite";

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SnapshotReason {
	Open,
	Import,
	Export,
	VersionChange,
	BulkEdit,
	RuleApply,
	Hourly,
	Restore,
}

impl SnapshotReason {
	pub(crate) const ALL: [SnapshotReason; 8] = [
		SnapshotReason::Open,
		SnapshotReason::Import,
		SnapshotReason::Export,
		SnapshotReason::VersionChange,
		SnapshotReason::BulkEdit,
		SnapshotReason::RuleApply,
		SnapshotReason::Hourly,
		SnapshotReason::Restore,
	];

	/// Taken on a schedule rather than before an operation.
	pub fn is_routine(self) -> bool {
		matches!(self, SnapshotReason::Open | SnapshotReason::Hourly)
	}

	fn slug(self) -> &'static str {
		match self {
			SnapshotReason::Open => "open",
			SnapshotReason::Import => "import",
			SnapshotReason::Export => "export",
			SnapshotReason::VersionChange => "version-change",
			SnapshotReason::BulkEdit => "bulk-edit",
			SnapshotReason::RuleApply => "rule-apply",
			SnapshotReason::Hourly => "hourly",
			SnapshotReason::Restore => "restore",
		}
	}

	fn from_slug(slug: &str) -> Option<Self> {
		SnapshotReason::ALL
			.into_iter()
			.find(|reason| reason.slug() == slug)
	}
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Snapshot {
	pub path: PathBuf,
	pub taken_at: DateTime<Utc>,
	pub reason: SnapshotReason,
}

impl Snapshot {
	fn file_name(taken_at: DateTime<Utc>, reason: SnapshotReason) -> String {
		format!("{}-{}{EXTENSION}", taken_at.format(STAMP), reason.slug())
	}

	fn parse(path: PathBuf) -> Option<Snapshot> {
		let name = path.file_name()?.to_str()?;
		let (stamp, slug) = name.strip_suffix(EXTENSION)?.split_once('-')?;
		let taken_at = NaiveDateTime::parse_from_str(stamp, STAMP).ok()?.and_utc();
		let reason = SnapshotReason::from_slug(slug)?;
		Some(Snapshot {
			path,
			taken_at,
			reason,
		})
	}
}

/// Copies the committed state of `db` into `snapshots_dir` with `VACUUM INTO`.
/// It reads through its own connection, so the session can stay open.
pub fn take_snapshot(
	db: &Path,
	snapshots_dir: &Path,
	reason: SnapshotReason,
	at: DateTime<Utc>,
) -> Result<Snapshot, CoreError> {
	fs::create_dir_all(snapshots_dir).map_err(budget_error("take a snapshot of"))?;
	let source = veritas_store::open_database(db, OpenFlags::SQLITE_OPEN_READ_ONLY)
		.map_err(storage_error)?;

	// VACUUM INTO accepts an empty file, so reserving it first keeps two
	// snapshots taken at once from writing into the same one.
	let (partial, reserved) = reserve_partial(
		snapshots_dir,
		&Snapshot::file_name(at, reason),
		budget_error("take a snapshot of"),
	)?;
	drop(reserved);
	let written = source
		.execute("VACUUM INTO ?1", [utf8(&partial)?])
		.map_err(storage_error)
		.and_then(|_| source.close().map_err(|(_, error)| storage_error(error)))
		.and_then(|()| {
			fs::File::open(&partial)
				.and_then(|file| file.sync_all())
				.map_err(budget_error("take a snapshot of"))
		})
		.and_then(|()| publish(&partial, snapshots_dir, reason, at));
	let _ = fs::remove_file(&partial);
	let snapshot = written?;
	sync_dir(snapshots_dir);
	Ok(snapshot)
}

/// Gives a finished copy its snapshot name. A hard link never replaces an
/// existing file, so a snapshot taken in the same millisecond moves on to
/// the next one instead of overwriting it.
fn publish(
	partial: &Path,
	snapshots_dir: &Path,
	reason: SnapshotReason,
	at: DateTime<Utc>,
) -> Result<Snapshot, CoreError> {
	let mut taken_at = at;
	loop {
		let path = snapshots_dir.join(Snapshot::file_name(taken_at, reason));
		match fs::hard_link(partial, &path) {
			Ok(()) => {
				return Ok(Snapshot {
					path,
					taken_at,
					reason,
				});
			}
			Err(error) if error.kind() == ErrorKind::AlreadyExists => {
				taken_at += TimeDelta::milliseconds(1);
			}
			Err(error) => return Err(budget_error("take a snapshot of")(error)),
		}
	}
}

/// Every snapshot in `snapshots_dir`, newest first. Files Veritas didn't name
/// are ignored, never deleted.
pub fn list_snapshots(snapshots_dir: &Path) -> Result<Vec<Snapshot>, CoreError> {
	let entries = match fs::read_dir(snapshots_dir) {
		Ok(entries) => entries,
		Err(error) if error.kind() == ErrorKind::NotFound => return Ok(Vec::new()),
		Err(error) => return Err(budget_error("read the snapshots of")(error)),
	};
	let mut snapshots = Vec::new();
	for entry in entries {
		let entry = entry.map_err(budget_error("read the snapshots of"))?;
		if let Some(snapshot) = Snapshot::parse(entry.path()) {
			snapshots.push(snapshot);
		}
	}
	snapshots.sort_by(|a, b| (b.taken_at, &b.path).cmp(&(a.taken_at, &a.path)));
	Ok(snapshots)
}

/// Deletes the snapshots `policy` no longer keeps, plus copies a crash left
/// half written. A copy still being written is never touched. Returns the
/// snapshots deleted.
pub fn prune_snapshots(
	snapshots_dir: &Path,
	policy: &RetentionPolicy,
	now: DateTime<Utc>,
) -> Result<Vec<Snapshot>, CoreError> {
	let gone = expired(&list_snapshots(snapshots_dir)?, policy, now);
	for snapshot in &gone {
		remove_if_present(&snapshot.path, "delete an old snapshot of")?;
	}
	sweep_stale_partials(snapshots_dir, None);
	Ok(gone)
}

/// Replaces `db` with `snapshot` in one call. The current database is
/// snapshotted first, so a restore can itself be undone. It deletes the
/// `-wal` and `-shm` files, which would corrupt any other connection, so it
/// takes the budget's writer lock and the session closes its own connection
/// before calling it.
pub fn restore_snapshot(
	lock: &WriterLock,
	snapshot: &Path,
	db: &Path,
	snapshots_dir: &Path,
	at: DateTime<Utc>,
) -> Result<Option<Snapshot>, CoreError> {
	lock.covers(db)?;
	ensure_intact(snapshot)?;
	let safety = if db.exists() {
		checkpoint(db)?;
		Some(take_snapshot(
			db,
			snapshots_dir,
			SnapshotReason::Restore,
			at,
		)?)
	} else {
		None
	};

	let dir = db.parent().unwrap_or(Path::new("."));
	let name = db
		.file_name()
		.map(|name| name.to_string_lossy().into_owned())
		.unwrap_or_default();
	sweep_stale_partials(dir, Some(&name));
	let (staged, mut file) = reserve_partial(dir, &name, budget_error("restore"))?;
	let copied = fs::File::open(snapshot)
		.and_then(|mut source| std::io::copy(&mut source, &mut file))
		.and_then(|_| file.sync_all())
		.map_err(budget_error("restore"))
		.and_then(|()| remove_if_present(&sidecar(db, "-wal"), "restore"))
		.and_then(|()| remove_if_present(&sidecar(db, "-shm"), "restore"))
		.and_then(|()| fs::rename(&staged, db).map_err(budget_error("restore")));
	drop(file);
	if let Err(error) = copied {
		let _ = fs::remove_file(&staged);
		return Err(error);
	}
	if let Some(dir) = db.parent() {
		sync_dir(dir);
	}
	Ok(safety)
}

fn ensure_intact(snapshot: &Path) -> Result<(), CoreError> {
	let connection = veritas_store::open_database(snapshot, OpenFlags::SQLITE_OPEN_READ_ONLY)
		.map_err(storage_error)?;
	let verdict: String = connection
		.query_row("PRAGMA quick_check", [], |row| row.get(0))
		.map_err(storage_error)?;
	if verdict == "ok" {
		Ok(())
	} else {
		Err(CoreError::Storage(format!(
			"the snapshot {} is damaged, so it wasn't restored",
			snapshot.display()
		)))
	}
}

/// Folds the WAL into the main file so swapping the file can't strand
/// committed pages in a `-wal` that would then apply to the wrong database.
fn checkpoint(db: &Path) -> Result<(), CoreError> {
	let connection =
		veritas_store::open_database(db, OpenFlags::default()).map_err(storage_error)?;
	connection
		.busy_timeout(Duration::from_secs(1))
		.map_err(storage_error)?;
	let busy: i64 = connection
		.query_row("PRAGMA wal_checkpoint(TRUNCATE)", [], |row| row.get(0))
		.map_err(storage_error)?;
	if busy != 0 {
		return Err(CoreError::Storage(
			"the budget is still in use, so the snapshot wasn't restored".to_owned(),
		));
	}
	connection
		.close()
		.map_err(|(_, error)| storage_error(error))
}

fn sidecar(db: &Path, suffix: &str) -> PathBuf {
	let mut name = db.as_os_str().to_owned();
	name.push(suffix);
	PathBuf::from(name)
}

fn remove_if_present(path: &Path, action: &str) -> Result<(), CoreError> {
	match fs::remove_file(path) {
		Err(error) if error.kind() != ErrorKind::NotFound => Err(budget_error(action)(error)),
		_ => Ok(()),
	}
}

#[cfg(test)]
mod tests {
	use super::*;

	#[test]
	fn snapshot_names_round_trip_through_parsing() {
		let at = DateTime::parse_from_rfc3339("2026-11-09T20:30:05.042Z")
			.unwrap()
			.to_utc();
		for reason in SnapshotReason::ALL {
			let name = Snapshot::file_name(at, reason);
			let parsed = Snapshot::parse(PathBuf::from("snapshots").join(&name)).unwrap();
			assert_eq!((parsed.taken_at, parsed.reason), (at, reason), "{name}");
		}
		assert_eq!(
			Snapshot::file_name(at, SnapshotReason::BulkEdit),
			"20261109T203005042Z-bulk-edit.sqlite"
		);
	}

	#[test]
	fn foreign_and_half_written_files_are_not_snapshots() {
		for name in [
			"notes.txt",
			".20261109T203005042Z-open.sqlite.partial",
			"20261109T203005042Z-someday.sqlite",
			"yesterday-open.sqlite",
		] {
			assert!(Snapshot::parse(PathBuf::from(name)).is_none(), "{name}");
		}
	}
}
