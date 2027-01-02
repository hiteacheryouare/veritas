//! The `.veritas` document file (D85 section 1): written whole from the working
//! copy, read without creating anything beside it, and checked before any
//! of it is trusted. File coordination and the swap into place are the
//! shell's job.

use std::fmt;
use std::io::Read;
use std::path::Path;

use rusqlite::{Connection, OpenFlags};
use veritas_domain::{BudgetData, CoreError, ReadOnlyReason, file_error, shown_name};

use crate::schema::{self, APPLICATION_ID};
use crate::working_copy::{WorkingCopy, remove_database};
use crate::{new_id, now_ms, open_database, storage};

/// How many generation ids a save keeps in the file's lineage, newest first.
/// A longer lineage still reads, so this can grow without an older Veritas
/// refusing the file. At 39 bytes an id, a full one is 40 KB of every save.
pub const LINEAGE_LEN: usize = 1024;

/// A document's `document` row.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DocumentHeader {
	pub budget_id: String,
	/// A UUIDv4 minted by every save, never counted.
	pub generation: String,
	/// The last [`LINEAGE_LEN`] generations this file carried, newest first,
	/// `generation` included.
	pub lineage: Vec<String>,
	/// The name of the device that last saved the file.
	pub saved_by: Option<String>,
	/// When it was last saved, in Unix milliseconds.
	pub saved_at: Option<i64>,
	/// The highest native schema version in the file.
	pub schema_version: i64,
}

/// Why a file isn't adopted as a document. The file is never changed.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Refusal {
	/// Empty, or not a SQLite database: a placeholder that hasn't downloaded,
	/// or some other kind of file.
	NotSqlite,
	/// A SQLite database Veritas didn't write.
	NotVeritas,
	/// Shorter than its own header says, as a file still downloading is.
	Truncated { expected: u64, actual: u64 },
	/// SQLite found damage.
	Damaged(Vec<String>),
	/// The `document` row is missing or malformed.
	BadDocumentRow(String),
	/// The tables don't read back as a budget.
	Unreadable(String),
	/// It has SQLite triggers or views, which Veritas never writes.
	Altered,
}

impl Refusal {
	/// What a placeholder or a file still downloading looks like: empty, not
	/// yet a database, or shorter than its header says.
	pub fn may_be_downloading(&self) -> bool {
		matches!(self, Refusal::NotSqlite | Refusal::Truncated { .. })
	}
}

impl fmt::Display for Refusal {
	fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
		match self {
			Refusal::NotSqlite => {
				f.write_str("it isn't a Veritas document, or it hasn't finished downloading")
			}
			Refusal::NotVeritas => f.write_str("it's a database, but not one Veritas made"),
			Refusal::Truncated { expected, actual } => write!(
				f,
				"it's {actual} bytes of an expected {expected}, so it hasn't finished downloading or was cut off"
			),
			Refusal::Damaged(problems) => write!(
				f,
				"SQLite found damage ({} problem{})",
				problems.len(),
				if problems.len() == 1 { "" } else { "s" }
			),
			Refusal::BadDocumentRow(reason) => write!(f, "its document record is broken: {reason}"),
			Refusal::Unreadable(reason) => write!(f, "its budget can't be read: {reason}"),
			Refusal::Altered => f.write_str("another app changed it in a way Veritas never does"),
		}
	}
}

/// A file that passed every check, or why it didn't.
#[derive(Debug)]
pub enum Checked<T> {
	Valid(T),
	Refused(Refusal),
}

/// A document loaded into a new working copy.
pub struct Loaded {
	pub working_copy: WorkingCopy,
	pub data: BudgetData,
	pub header: DocumentHeader,
}

/// True when the file whose lineage this is has carried `generation`. A
/// generation older than the lineage reaches counts as diverged.
pub fn descends_from(lineage: &[String], generation: &str) -> bool {
	lineage.iter().any(|id| id == generation)
}

/// How two files of one budget relate.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Relation {
	Same,
	/// The first holds every save the second does, and more.
	FirstDescends,
	SecondDescends,
	/// Each holds saves the other never saw: a conflict.
	Diverged,
}

pub fn relation(first: &DocumentHeader, second: &DocumentHeader) -> Relation {
	if first.generation == second.generation {
		Relation::Same
	} else if descends_from(&first.lineage, &second.generation) {
		Relation::FirstDescends
	} else if descends_from(&second.lineage, &first.generation) {
		Relation::SecondDescends
	} else {
		Relation::Diverged
	}
}

fn is_uuid(text: &str) -> bool {
	uuid::Uuid::parse_str(text).is_ok_and(|id| id.hyphenated().to_string() == text)
}

/// The lineage column: a JSON array of UUID strings, which need no escaping.
pub(crate) fn lineage_json(lineage: &[String]) -> String {
	let ids: Vec<String> = lineage.iter().map(|id| format!("\"{id}\"")).collect();
	format!("[{}]", ids.join(","))
}

/// The `document` row, or why it can't be trusted.
pub(crate) fn read_header(conn: &Connection) -> Result<Result<DocumentHeader, String>, CoreError> {
	let Some(schema_version) = schema::version(conn)? else {
		return Ok(Err("it has no schema version".to_owned()));
	};
	let has_table: bool = conn
		.query_row(
			"SELECT EXISTS (SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'document')",
			[],
			|row| row.get(0),
		)
		.map_err(storage)?;
	if !has_table {
		return Ok(Err("there's no document table".to_owned()));
	}
	let rows: Vec<(String, String, Option<String>, Option<i64>)> = {
		let mut statement = conn
			.prepare("SELECT budget_id, generation, saved_by, saved_at FROM document")
			.map_err(storage)?;
		let rows = statement
			.query_map([], |row| {
				Ok((row.get(0)?, row.get(1)?, row.get(2)?, row.get(3)?))
			})
			.map_err(storage)?;
		rows.collect::<Result<_, _>>().map_err(storage)?
	};
	let count = rows.len();
	let mut rows = rows.into_iter();
	let (Some((budget_id, generation, saved_by, saved_at)), None) = (rows.next(), rows.next())
	else {
		return Ok(Err(format!("it has {count} document rows instead of one")));
	};
	let lineage: Vec<(String, String)> = {
		let mut statement = conn
			.prepare(
				"SELECT CAST(each.value AS TEXT), each.type FROM document, json_each(document.lineage) AS each \
				 ORDER BY each.key",
			)
			.map_err(storage)?;
		let rows = statement
			.query_map([], |row| Ok((row.get(0)?, row.get(1)?)))
			.map_err(storage)?;
		rows.collect::<Result<_, _>>().map_err(storage)?
	};
	let problem = if !is_uuid(&budget_id) {
		Some("the budget id isn't a UUID".to_owned())
	} else if !is_uuid(&generation) {
		Some("the generation isn't a UUID".to_owned())
	} else if lineage.is_empty() {
		Some("the lineage holds no generations".to_owned())
	} else if lineage
		.iter()
		.any(|(id, kind)| kind != "text" || !is_uuid(id))
	{
		Some("the lineage holds something other than generation ids".to_owned())
	} else if lineage[0].0 != generation {
		Some("the lineage doesn't start with the generation".to_owned())
	} else {
		None
	};
	if let Some(problem) = problem {
		return Ok(Err(problem));
	}
	Ok(Ok(DocumentHeader {
		budget_id,
		generation,
		lineage: lineage.into_iter().map(|(id, _)| id).collect(),
		saved_by,
		saved_at,
		schema_version,
	}))
}

/// `PRAGMA integrity_check`, CHECK constraints included, then
/// `PRAGMA foreign_key_check`. Empty means the file is sound.
pub(crate) fn integrity_problems(conn: &Connection) -> Result<Vec<String>, CoreError> {
	let mut problems: Vec<String> = {
		let mut statement = conn.prepare("PRAGMA integrity_check").map_err(storage)?;
		let rows = statement
			.query_map([], |row| row.get::<_, String>(0))
			.map_err(storage)?;
		rows.collect::<Result<_, _>>().map_err(storage)?
	};
	if problems == ["ok"] {
		problems.clear();
	}
	let mut statement = conn.prepare("PRAGMA foreign_key_check").map_err(storage)?;
	let dangling = statement
		.query_map([], |row| {
			Ok(format!(
				"a {} row points at a missing {} row",
				row.get::<_, String>(0)?,
				row.get::<_, String>(2)?
			))
		})
		.map_err(storage)?;
	for line in dangling {
		problems.push(line.map_err(storage)?);
	}
	Ok(problems)
}

/// Reads the 100-byte SQLite header before SQLite opens the file, so an
/// empty placeholder or a partial download is named for what it is.
fn precheck(path: &Path) -> Result<Option<Refusal>, CoreError> {
	let mut file = std::fs::File::open(path).map_err(|error| file_error("read", path, &error))?;
	let actual = file
		.metadata()
		.map_err(|error| file_error("read", path, &error))?
		.len();
	let mut header = [0u8; 100];
	if actual < header.len() as u64 {
		return Ok(Some(Refusal::NotSqlite));
	}
	file.read_exact(&mut header)
		.map_err(|error| file_error("read", path, &error))?;
	if &header[..16] != b"SQLite format 3\0" {
		return Ok(Some(Refusal::NotSqlite));
	}
	let be32 = |at: usize| {
		u32::from_be_bytes([header[at], header[at + 1], header[at + 2], header[at + 3]])
	};
	if be32(68) as i32 != APPLICATION_ID {
		return Ok(Some(Refusal::NotVeritas));
	}
	let page_size = match u16::from_be_bytes([header[16], header[17]]) {
		1 => 65_536,
		size => u64::from(size),
	};
	// The in-header page count is valid only when the change counter matches
	// the version-valid-for number (SQLite file format, section 1.3.7).
	let pages = u64::from(be32(28));
	if be32(24) == be32(92) && pages > 0 && actual < page_size * pages {
		return Ok(Some(Refusal::Truncated {
			expected: page_size * pages,
			actual,
		}));
	}
	Ok(None)
}

/// `file:` URI text for `path`, every byte outside the unreserved set escaped.
fn uri_path(path: &Path) -> String {
	use std::os::unix::ffi::OsStrExt;
	let mut out = String::new();
	for &byte in path.as_os_str().as_bytes() {
		if byte.is_ascii_alphanumeric() || b"-._~/".contains(&byte) {
			out.push(char::from(byte));
		} else {
			out.push_str(&format!("%{byte:02X}"));
		}
	}
	out
}

/// Opens the document with `mode=ro&immutable=1`: SQLite takes no lock and
/// creates no journal, WAL or shm file beside it.
fn open_immutable(path: &Path) -> Result<Connection, CoreError> {
	open_database(
		format!("file:{}?mode=ro&immutable=1", uri_path(path)),
		OpenFlags::SQLITE_OPEN_READ_ONLY
			| OpenFlags::SQLITE_OPEN_URI
			| OpenFlags::SQLITE_OPEN_NO_MUTEX,
	)
	.map_err(storage)
}

/// SQLite's own complaints about a file it is reading are damage, not a
/// failure of Veritas.
fn damage_as_refusal<T>(result: Result<T, CoreError>) -> Result<Checked<T>, CoreError> {
	match result {
		Ok(value) => Ok(Checked::Valid(value)),
		Err(CoreError::Storage(reason)) => Ok(Checked::Refused(Refusal::Damaged(vec![reason]))),
		Err(other) => Err(other),
	}
}

/// The checks every adopted file passes: the header bytes, then the
/// `document` row. `full` adds SQLite's integrity check, which reads every
/// page.
fn checked_header(
	path: &Path,
	full: bool,
) -> Result<Checked<(Connection, DocumentHeader)>, CoreError> {
	if let Some(refusal) = precheck(path)? {
		return Ok(Checked::Refused(refusal));
	}
	let checked = damage_as_refusal((|| {
		let conn = open_immutable(path)?;
		if full {
			let problems = integrity_problems(&conn)?;
			if !problems.is_empty() {
				return Ok(Err(Refusal::Damaged(problems)));
			}
		}
		Ok(match read_header(&conn)? {
			Ok(header) => Ok((conn, header)),
			Err(reason) => Err(Refusal::BadDocumentRow(reason)),
		})
	})())?;
	Ok(match checked {
		Checked::Valid(Ok(found)) => Checked::Valid(found),
		Checked::Valid(Err(refusal)) | Checked::Refused(refusal) => Checked::Refused(refusal),
	})
}

/// The document row of the file at `path`, read without creating anything
/// beside it, for the check every save makes first (D85 section 1). Doesn't
/// run the integrity check; [`load_document`] does.
pub fn read_document_header(path: &Path) -> Result<Checked<DocumentHeader>, CoreError> {
	Ok(match checked_header(path, false)? {
		Checked::Valid((_, header)) => Checked::Valid(header),
		Checked::Refused(refusal) => Checked::Refused(refusal),
	})
}

/// Writes the working copy's committed state to `dest`, which must not
/// exist, as a complete document: `VACUUM INTO`, rollback-journal mode, a new
/// generation at the head of the lineage, then fsync. The working copy isn't
/// changed; once the shell has swapped `dest` into place it calls
/// [`WorkingCopy::record_saved`] with the header returned here. Writing only
/// reads the working copy, so a read-only one writes too, except one from a
/// newer Veritas, whose tables this version can't vouch for.
pub fn write_document(
	working_copy: &WorkingCopy,
	dest: &Path,
	device: &str,
) -> Result<DocumentHeader, CoreError> {
	if let crate::Access::ReadOnly(ReadOnlyReason::NewerVeritasSchema) = working_copy.access() {
		return Err(CoreError::ReadOnly(ReadOnlyReason::NewerVeritasSchema));
	}
	let current = working_copy.header()?;
	let (generation, lineage) = next_generation(&current.lineage);
	let header = DocumentHeader {
		budget_id: current.budget_id,
		generation,
		lineage,
		saved_by: Some(device.to_owned()),
		saved_at: Some(now_ms()),
		schema_version: current.schema_version,
	};
	finish_document(dest, header, |target| {
		working_copy
			.connection()
			.execute("VACUUM INTO ?1", [target])
			.map_err(storage)
			.map(drop)
	})
}

/// A new generation and the lineage it heads: itself, then `previous`,
/// truncated to [`LINEAGE_LEN`].
fn next_generation(previous: &[String]) -> (String, Vec<String>) {
	let generation = new_id();
	let mut lineage = vec![generation.clone()];
	lineage.extend(previous.iter().take(LINEAGE_LEN - 1).cloned());
	(generation, lineage)
}

/// Claims `dest`, has `copy` fill it, then makes it a finished document
/// carrying `header`: rollback-journal mode, full sync, the `document` row
/// updated, fsync. `dest` is removed again on any failure.
fn finish_document(
	dest: &Path,
	header: DocumentHeader,
	copy: impl FnOnce(&str) -> Result<(), CoreError>,
) -> Result<DocumentHeader, CoreError> {
	let target = dest
		.to_str()
		.ok_or_else(|| CoreError::Io(format!("{} isn't a UTF-8 path", dest.display())))?;
	// Claiming the path first makes everything at `dest` ours, so a failure
	// below can remove it. VACUUM INTO accepts an existing empty file.
	std::fs::OpenOptions::new()
		.write(true)
		.create_new(true)
		.open(dest)
		.map_err(|error| match error.kind() {
			std::io::ErrorKind::AlreadyExists => {
				CoreError::Io(format!("{} already exists", shown_name(dest)))
			}
			_ => file_error("save", dest, &error),
		})?;
	let written = (|| {
		copy(target)?;
		let doc = open_database(
			dest,
			OpenFlags::SQLITE_OPEN_READ_WRITE | OpenFlags::SQLITE_OPEN_NO_MUTEX,
		)
		.map_err(storage)?;
		doc.execute_batch("PRAGMA fullfsync = ON")
			.map_err(storage)?;
		let mode: String = doc
			.query_row("PRAGMA journal_mode = DELETE", [], |row| row.get(0))
			.map_err(storage)?;
		if !mode.eq_ignore_ascii_case("delete") {
			return Err(CoreError::Storage(format!(
				"the document kept journal mode {mode}"
			)));
		}
		doc.execute_batch("PRAGMA synchronous = FULL")
			.map_err(storage)?;
		let changed = doc
			.execute(
				"UPDATE document SET budget_id = ?1, generation = ?2, lineage = ?3, saved_by = ?4, saved_at = ?5 WHERE id = 1",
				rusqlite::params![
					header.budget_id,
					header.generation,
					lineage_json(&header.lineage),
					header.saved_by,
					header.saved_at
				],
			)
			.map_err(storage)?;
		if changed != 1 {
			return Err(CoreError::Internal(
				"the document copy has no document row".to_owned(),
			));
		}
		doc.close().map_err(|(_, error)| storage(error))?;
		std::fs::File::open(dest)
			.and_then(|file| file.sync_all())
			.map_err(|error| file_error("save", dest, &error))?;
		for suffix in ["-wal", "-shm", "-journal"] {
			let mut name = dest.as_os_str().to_owned();
			name.push(suffix);
			if Path::new(&name).exists() {
				return Err(CoreError::Internal(format!(
					"SQLite left a {suffix} file beside the document"
				)));
			}
		}
		Ok(header)
	})();
	if written.is_err() {
		remove_database(dest);
	}
	written
}

/// Writes the document at `source` to `dest`, which must not exist, as a
/// separate budget: a new budget id and generation, a lineage that starts
/// there and then continues with `source`'s, `device` as `saved_by`. The
/// source gets the checks [`load_document`] makes and is only read. A file
/// that fails them is refused as [`Refusal`] says and leaves nothing at
/// `dest`.
pub fn set_aside_document(
	source: &Path,
	dest: &Path,
	device: &str,
) -> Result<Checked<DocumentHeader>, CoreError> {
	let (conn, current) = match checked_header(source, true)? {
		Checked::Valid(found) => found,
		Checked::Refused(refusal) => return Ok(Checked::Refused(refusal)),
	};
	let (generation, lineage) = next_generation(&current.lineage);
	let header = DocumentHeader {
		budget_id: new_id(),
		generation,
		lineage,
		saved_by: Some(device.to_owned()),
		saved_at: Some(now_ms()),
		schema_version: current.schema_version,
	};
	finish_document(dest, header, |target| {
		conn.execute("VACUUM INTO ?1", [target])
			.map_err(storage)
			.map(drop)
	})
	.map(Checked::Valid)
}

/// What the conflict cards show of a document: live transactions, a split
/// counted once. Tombstoned rows and split children aren't counted.
pub(crate) fn count_transactions(conn: &Connection) -> Result<u64, CoreError> {
	let count: i64 = conn
		.query_row(
			"SELECT COUNT(*) FROM transactions WHERE tombstone = 0 AND split != 'child'",
			[],
			|row| row.get(0),
		)
		.map_err(storage)?;
	Ok(u64::try_from(count).unwrap_or_default())
}

/// [`count_transactions`] for the document at `path`, which gets the header
/// check only and is opened `mode=ro&immutable=1`.
pub fn document_transaction_count(path: &Path) -> Result<Checked<u64>, CoreError> {
	let (conn, _) = match checked_header(path, false)? {
		Checked::Valid(found) => found,
		Checked::Refused(refusal) => return Ok(Checked::Refused(refusal)),
	};
	damage_as_refusal(count_transactions(&conn))
}

/// Whether the file holds anything that runs or stands in for a table. An
/// Actual file has views, but its rows are read into Veritas's own tables, so
/// none of them reach a document.
fn has_triggers_or_views(conn: &Connection) -> Result<bool, CoreError> {
	conn.query_row(
		"SELECT EXISTS (SELECT 1 FROM sqlite_master WHERE type IN ('trigger', 'view'))",
		[],
		|row| row.get(0),
	)
	.map_err(storage)
}

/// Checks the document at `path` (header bytes, integrity, foreign keys, the
/// `document` row, no triggers or views) and copies it into a new working copy at `working_copy`,
/// which must not exist. A file that fails is refused with the reason and
/// nothing is left at `working_copy`; the document is only ever read. A
/// document from a newer Veritas loads read-only.
pub fn load_document(path: &Path, working_copy: &Path) -> Result<Checked<Loaded>, CoreError> {
	if working_copy.exists() {
		return Err(CoreError::Io(format!(
			"{} already exists",
			working_copy.display()
		)));
	}
	let target = working_copy
		.to_str()
		.ok_or_else(|| CoreError::Io(format!("{} isn't a UTF-8 path", working_copy.display())))?;
	let (conn, header) = match checked_header(path, true)? {
		Checked::Valid(found) => found,
		Checked::Refused(refusal) => return Ok(Checked::Refused(refusal)),
	};
	match damage_as_refusal(has_triggers_or_views(&conn))? {
		Checked::Valid(false) => {}
		Checked::Valid(true) => return Ok(Checked::Refused(Refusal::Altered)),
		Checked::Refused(refusal) => return Ok(Checked::Refused(refusal)),
	}
	if let Checked::Refused(refusal) =
		damage_as_refusal(conn.execute("VACUUM INTO ?1", [target]).map_err(storage))?
	{
		remove_database(working_copy);
		return Ok(Checked::Refused(refusal));
	}
	drop(conn);
	let loaded = WorkingCopy::open(working_copy).and_then(|copy| match copy.load() {
		Ok(data) => Ok(Checked::Valid(Loaded {
			working_copy: copy,
			data,
			header,
		})),
		Err(CoreError::Storage(reason)) => Ok(Checked::Refused(Refusal::Unreadable(reason))),
		Err(other) => Err(other),
	});
	if !matches!(loaded, Ok(Checked::Valid(_))) {
		remove_database(working_copy);
	}
	loaded
}

#[cfg(test)]
mod tests {
	#![allow(clippy::unwrap_used)]

	use super::*;
	use veritas_domain::BudgetType;

	#[test]
	fn a_save_that_fails_part_way_leaves_nothing_at_dest() {
		let dir = std::env::temp_dir().join(format!("document-unit-{}", std::process::id()));
		let _ = std::fs::remove_dir_all(&dir);
		std::fs::create_dir_all(&dir).unwrap();
		let copy = WorkingCopy::create(
			&dir.join("wc"),
			&BudgetData::empty(BudgetType::Envelope),
			&[],
		)
		.unwrap();
		copy.connection().execute_batch("BEGIN").unwrap();
		let dest = dir.join("Saved.veritas");
		assert!(matches!(
			write_document(&copy, &dest, "Mac"),
			Err(CoreError::Storage(_))
		));
		assert!(!dest.exists(), "the claimed path is removed again");
		copy.connection().execute_batch("ROLLBACK").unwrap();
		write_document(&copy, &dest, "Mac").unwrap();
		drop(copy);
		std::fs::remove_dir_all(&dir).unwrap();
	}
}
