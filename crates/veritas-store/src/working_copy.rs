use std::path::{Path, PathBuf};
use std::time::Duration;

use rusqlite::{Connection, OpenFlags, OptionalExtension, TransactionBehavior, params};
use veritas_domain::{
	BudgetData, Change, CoreError, ReadOnlyReason, SecretChange, StoreTransaction,
};

use crate::document::{DocumentHeader, lineage_json, read_header};
use crate::rows::{self, ScheduleDateWrite};
use crate::schema::{self, LATEST_SCHEMA};
use crate::{Access, new_id, now_ms, storage};

pub(crate) const BUSY_TIMEOUT: Duration = Duration::from_secs(5);

/// One of the files of the Actual zip a budget was imported from, kept in the
/// `origin` table (D85 section 3). A budget made in Veritas has only its
/// metadata, and exports onto the pinned template.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum OriginFile {
	Db,
	Metadata,
}

impl OriginFile {
	fn stored(self) -> &'static str {
		match self {
			OriginFile::Db => "db.sqlite",
			OriginFile::Metadata => "metadata.json",
		}
	}
}

/// A budget's native working copy (D85 section 1): WAL, `synchronous=FULL`,
/// and one SQLite transaction per command. The document on disk is only ever
/// written whole from it, by [`crate::write_document`].
pub struct WorkingCopy {
	conn: Connection,
	access: Access,
	path: PathBuf,
}

pub(crate) fn remove_database(path: &Path) {
	for suffix in ["", "-wal", "-shm", "-journal"] {
		let mut name = path.as_os_str().to_owned();
		name.push(suffix);
		let _ = std::fs::remove_file(PathBuf::from(name));
	}
}

fn writable(path: &Path, flags: OpenFlags) -> Result<Connection, CoreError> {
	let conn = Connection::open_with_flags(path, flags | OpenFlags::SQLITE_OPEN_NO_MUTEX)
		.map_err(storage)?;
	if conn.is_readonly("main").map_err(storage)? {
		return Err(CoreError::Io(format!(
			"{} can't be written; check its permissions",
			path.display()
		)));
	}
	conn.busy_timeout(BUSY_TIMEOUT).map_err(storage)?;
	// On macOS a plain fsync leaves writes in the drive's cache, where a power
	// cut loses them. F_FULLFSYNC flushes it, for commits and checkpoints.
	conn.execute_batch("PRAGMA fullfsync = ON; PRAGMA checkpoint_fullfsync = ON;")
		.map_err(storage)?;
	let mode: String = conn
		.query_row("PRAGMA journal_mode = WAL", [], |row| row.get(0))
		.map_err(storage)?;
	if !mode.eq_ignore_ascii_case("wal") {
		return Err(CoreError::Storage(format!(
			"SQLite kept journal mode {mode} instead of WAL"
		)));
	}
	// An erased card number is overwritten in the file (WAL-6.2).
	conn.execute_batch(
		"PRAGMA synchronous = FULL; PRAGMA foreign_keys = ON; PRAGMA secure_delete = ON;",
	)
	.map_err(storage)?;
	Ok(conn)
}

impl WorkingCopy {
	/// Makes a new working copy at `path`, which must not exist, holding
	/// `data` and the `origin` files, under a fresh budget id and generation.
	/// Nothing is left at `path` if this fails.
	pub fn create(
		path: &Path,
		data: &BudgetData,
		origin: &[(OriginFile, &[u8])],
	) -> Result<WorkingCopy, CoreError> {
		if path.exists() {
			return Err(CoreError::Io(format!("{} already exists", path.display())));
		}
		let made = (|| {
			let mut conn = writable(
				path,
				OpenFlags::SQLITE_OPEN_READ_WRITE | OpenFlags::SQLITE_OPEN_CREATE,
			)?;
			schema::migrate(&mut conn, now_ms())?;
			let tx = conn
				.transaction_with_behavior(TransactionBehavior::Immediate)
				.map_err(storage)?;
			rows::write_budget(&tx, data)?;
			for (index, (file, bytes)) in origin.iter().enumerate() {
				if origin[..index].iter().any(|(earlier, _)| earlier == file) {
					return Err(CoreError::Internal(format!(
						"two origin {} files",
						file.stored()
					)));
				}
				tx.execute(
					"INSERT INTO origin (sha256, file, bytes) VALUES (?1, ?2, ?3)",
					params![veritas_domain::sha256_hex(bytes), file.stored(), bytes],
				)
				.map_err(storage)?;
			}
			let generation = new_id();
			tx.execute(
				"INSERT INTO document (id, budget_id, generation, lineage) VALUES (1, ?1, ?2, ?3)",
				params![
					new_id(),
					generation,
					lineage_json(std::slice::from_ref(&generation))
				],
			)
			.map_err(storage)?;
			tx.commit().map_err(storage)?;
			Ok(WorkingCopy {
				conn,
				access: Access::ReadWrite,
				path: path.to_path_buf(),
			})
		})();
		if made.is_err() {
			remove_database(path);
		}
		made
	}

	/// Opens an existing working copy. One from an older Veritas is migrated
	/// forward; one from a newer Veritas opens read-only and is never written.
	pub fn open(path: &Path) -> Result<WorkingCopy, CoreError> {
		let version = {
			let peek = Connection::open_with_flags(
				path,
				OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX,
			)
			.map_err(storage)?;
			if schema::application_id(&peek)? != schema::APPLICATION_ID {
				return Err(CoreError::Storage(format!(
					"{} isn't a Veritas working copy",
					path.display()
				)));
			}
			schema::version(&peek)?
		};
		let (conn, access) = match version {
			Some(version) if version > LATEST_SCHEMA => {
				let conn = Connection::open_with_flags(
					path,
					OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX,
				)
				.map_err(storage)?;
				conn.busy_timeout(BUSY_TIMEOUT).map_err(storage)?;
				(conn, Access::ReadOnly(ReadOnlyReason::NewerVeritasSchema))
			}
			_ => {
				let mut conn = writable(path, OpenFlags::SQLITE_OPEN_READ_WRITE)?;
				schema::migrate(&mut conn, now_ms())?;
				(conn, Access::ReadWrite)
			}
		};
		Ok(WorkingCopy {
			conn,
			access,
			path: path.to_path_buf(),
		})
	}

	/// Whether [`WorkingCopy::open`] would migrate the copy at `path` to
	/// [`LATEST_SCHEMA`]: it is a working copy from an earlier Veritas. Reads
	/// only.
	pub fn needs_migration(path: &Path) -> Result<bool, CoreError> {
		let peek = Connection::open_with_flags(
			path,
			OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX,
		)
		.map_err(storage)?;
		if schema::application_id(&peek)? != schema::APPLICATION_ID {
			return Ok(false);
		}
		schema::is_behind(&peek)
	}

	/// Whether the copy at `path` has the tables for statement packets and
	/// pins, which schema 11 added. Reads only.
	pub fn holds_packets_and_pins(path: &Path) -> Result<bool, CoreError> {
		let peek = Connection::open_with_flags(
			path,
			OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX,
		)
		.map_err(storage)?;
		Ok(schema::version(&peek)?.is_some_and(|version| version >= 11))
	}

	/// Opens a working copy without writing anything to it, not even the
	/// journal mode or a migration. A copy from a newer Veritas reports
	/// `NewerVeritasSchema`; any other is `reason`, the caller's own. A copy
	/// from an earlier Veritas can't be read without migrating, so it is
	/// refused until it is opened for writing once.
	pub fn open_read_only(path: &Path, reason: ReadOnlyReason) -> Result<WorkingCopy, CoreError> {
		let conn = Connection::open_with_flags(
			path,
			OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX,
		)
		.map_err(storage)?;
		conn.busy_timeout(BUSY_TIMEOUT).map_err(storage)?;
		if schema::application_id(&conn)? != schema::APPLICATION_ID {
			return Err(CoreError::Storage(format!(
				"{} isn't a Veritas working copy",
				path.display()
			)));
		}
		let reason = match schema::version(&conn)? {
			Some(version) if version > LATEST_SCHEMA => ReadOnlyReason::NewerVeritasSchema,
			Some(_) if schema::is_behind(&conn)? => {
				return Err(CoreError::Storage(format!(
					"{} was made by an earlier Veritas. Open it for editing once to bring it up to date",
					path.display()
				)));
			}
			_ => reason,
		};
		Ok(WorkingCopy {
			conn,
			access: Access::ReadOnly(reason),
			path: path.to_path_buf(),
		})
	}

	pub fn access(&self) -> Access {
		self.access
	}

	/// `PRAGMA quick_check`, fast enough to run while opening. Empty means
	/// the file looks sound.
	pub fn quick_check(&self) -> Result<Vec<String>, CoreError> {
		let mut statement = self.conn.prepare("PRAGMA quick_check").map_err(storage)?;
		let rows = statement
			.query_map([], |row| row.get::<_, String>(0))
			.map_err(storage)?;
		let problems: Vec<String> = rows.collect::<Result<_, _>>().map_err(storage)?;
		Ok(if problems == ["ok"] {
			Vec::new()
		} else {
			problems
		})
	}

	pub fn path(&self) -> &Path {
		&self.path
	}

	pub(crate) fn connection(&self) -> &Connection {
		&self.conn
	}

	pub(crate) fn connection_mut(&mut self) -> &mut Connection {
		&mut self.conn
	}

	pub(crate) fn ensure_writable(&self) -> Result<(), CoreError> {
		match self.access {
			Access::ReadWrite => Ok(()),
			Access::ReadOnly(reason) => Err(CoreError::ReadOnly(reason)),
		}
	}

	/// The budget as the engine reads it.
	pub fn load(&self) -> Result<BudgetData, CoreError> {
		let tx = self.conn.unchecked_transaction().map_err(storage)?;
		let data = rows::read_budget(&tx)?;
		tx.finish().map_err(storage)?;
		Ok(data)
	}

	/// The `document` row as the working copy last saved or loaded it.
	pub fn header(&self) -> Result<DocumentHeader, CoreError> {
		read_header(&self.conn)?.map_err(|reason| {
			CoreError::Storage(format!("the working copy's document row: {reason}"))
		})
	}

	/// Live transactions, a split counted once, as the conflict cards count
	/// them for a file.
	pub fn transaction_count(&self) -> Result<u64, CoreError> {
		crate::document::count_transactions(&self.conn)
	}

	/// One origin file, checked against the SHA-256 it is filed under.
	pub fn origin(&self, file: OriginFile) -> Result<Option<Vec<u8>>, CoreError> {
		let found: Option<(String, Vec<u8>)> = self
			.conn
			.query_row(
				"SELECT sha256, bytes FROM origin WHERE file = ?1",
				[file.stored()],
				|row| Ok((row.get(0)?, row.get(1)?)),
			)
			.optional()
			.map_err(storage)?;
		match found {
			Some((sha256, bytes)) if veritas_domain::sha256_hex(&bytes) != sha256 => {
				Err(CoreError::Storage(format!(
					"the origin {} doesn't match its SHA-256",
					file.stored()
				)))
			}
			found => Ok(found.map(|(_, bytes)| bytes)),
		}
	}

	/// Every schedule date write since the budget was imported or made, oldest
	/// first, for export by replay.
	pub fn schedule_date_writes(&self) -> Result<Vec<ScheduleDateWrite>, CoreError> {
		rows::read_date_writes(&self.conn)
	}

	/// Adopts a save of this working copy that landed on disk: its generation
	/// and lineage become the ones the next save starts from.
	pub fn record_saved(&mut self, saved: &DocumentHeader) -> Result<(), CoreError> {
		self.ensure_writable()?;
		let current = self.header()?;
		if saved.budget_id != current.budget_id
			|| !crate::descends_from(&saved.lineage, &current.generation)
		{
			return Err(CoreError::Invalid(
				"that save didn't come from this working copy".to_owned(),
			));
		}
		self.conn
			.execute(
				"UPDATE document SET generation = ?1, lineage = ?2, saved_by = ?3, saved_at = ?4 WHERE id = 1",
				params![
					saved.generation,
					lineage_json(&saved.lineage),
					saved.saved_by,
					saved.saved_at
				],
			)
			.map(|_| ())
			.map_err(storage)
	}

	/// Puts back the `document` row a restore from a snapshot replaced: the
	/// file's identity and the saves it has seen belong to the binding, not
	/// to the budget's contents, so a restored budget still saves onto the
	/// generation the document has on disk.
	pub fn keep_document_row(&mut self, kept: &DocumentHeader) -> Result<(), CoreError> {
		self.ensure_writable()?;
		self.conn
			.execute(
				"UPDATE document SET budget_id = ?1, generation = ?2, lineage = ?3, saved_by = ?4, saved_at = ?5 WHERE id = 1",
				params![
					kept.budget_id,
					kept.generation,
					lineage_json(&kept.lineage),
					kept.saved_by,
					kept.saved_at
				],
			)
			.map(|_| ())
			.map_err(storage)
	}

	/// Gives this working copy a budget id of its own, for a copy that becomes
	/// a separate budget (D85 section 1, Identity). The next save writes it.
	pub fn mint_budget_id(&mut self) -> Result<String, CoreError> {
		self.ensure_writable()?;
		let id = new_id();
		self.conn
			.execute("UPDATE document SET budget_id = ?1 WHERE id = 1", [&id])
			.map_err(storage)?;
		Ok(id)
	}

	/// SQLite's integrity check, CHECK constraints and foreign keys included.
	/// Empty means the file is sound.
	pub fn integrity_check(&self) -> Result<Vec<String>, CoreError> {
		crate::document::integrity_problems(&self.conn)
	}
}

/// One command's writes as one SQLite transaction (R-REL-1). Dropping it
/// without committing rolls everything back.
pub struct NativeTransaction<'a> {
	tx: rusqlite::Transaction<'a>,
}

impl veritas_domain::Store for WorkingCopy {
	type Transaction<'a> = NativeTransaction<'a>;

	fn begin(&mut self) -> Result<NativeTransaction<'_>, CoreError> {
		self.ensure_writable()?;
		let tx = self
			.conn
			.transaction_with_behavior(TransactionBehavior::Immediate)
			.map_err(storage)?;
		Ok(NativeTransaction { tx })
	}
}

impl StoreTransaction for NativeTransaction<'_> {
	fn apply(&mut self, change: &Change) -> Result<(), CoreError> {
		crate::apply::apply(&self.tx, change)
	}

	fn apply_secret(&mut self, change: &SecretChange) -> Result<(), CoreError> {
		crate::secrets::apply(&self.tx, change)
	}

	fn commit(self) -> Result<(), CoreError> {
		self.tx.commit().map_err(storage)
	}

	fn rollback(self) -> Result<(), CoreError> {
		self.tx.rollback().map_err(storage)
	}
}

#[cfg(test)]
mod tests {
	#![allow(clippy::unwrap_used)]

	use super::*;
	use veritas_domain::BudgetType;

	fn pragma(copy: &WorkingCopy, name: &str) -> String {
		copy.connection()
			.query_row(&format!("PRAGMA {name}"), [], |row| {
				row.get::<_, rusqlite::types::Value>(0)
			})
			.map(|value| match value {
				rusqlite::types::Value::Integer(n) => n.to_string(),
				rusqlite::types::Value::Text(text) => text,
				other => format!("{other:?}"),
			})
			.unwrap()
	}

	fn assert_durable(copy: &WorkingCopy) {
		assert_eq!(pragma(copy, "journal_mode"), "wal");
		assert_eq!(pragma(copy, "synchronous"), "2");
		assert_eq!(pragma(copy, "fullfsync"), "1");
		assert_eq!(pragma(copy, "checkpoint_fullfsync"), "1");
		assert_eq!(pragma(copy, "foreign_keys"), "1");
		assert_eq!(pragma(copy, "secure_delete"), "1");
	}

	/// R-REL-1's power-loss half: a commit only counts once it is on the
	/// platter, so every writable connection flushes the drive cache.
	#[test]
	fn a_writable_working_copy_flushes_the_drive_cache_on_every_commit_and_checkpoint() {
		let dir = std::env::temp_dir().join(format!("working-copy-unit-{}", std::process::id()));
		let _ = std::fs::remove_dir_all(&dir);
		std::fs::create_dir_all(&dir).unwrap();
		let path = dir.join("wc");
		let created =
			WorkingCopy::create(&path, &BudgetData::empty(BudgetType::Envelope), &[]).unwrap();
		assert_durable(&created);
		drop(created);
		let reopened = WorkingCopy::open(&path).unwrap();
		assert_durable(&reopened);
		drop(reopened);
		std::fs::remove_dir_all(&dir).unwrap();
	}
}
