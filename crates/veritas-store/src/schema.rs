use rusqlite::{Connection, OptionalExtension};
use veritas_domain::CoreError;

use crate::storage;

/// `PRAGMA application_id` of every native file: "VERI" in ASCII. A SQLite
/// file without it isn't a Veritas document.
pub const APPLICATION_ID: i32 = 0x5645_5249;

/// Forward-only migrations, compiled in. A file's `schema_migrations` lists
/// the versions it has; a version above [`LATEST_SCHEMA`] means a newer
/// Veritas wrote it, and the file opens read-only. Version 1 mirrors the
/// budget model (D85 Phase B); 2 to 6 give Veritas's own concepts their own
/// tables (Phase C).
pub(crate) const MIGRATIONS: [(i64, &str); 6] = [
	(1, include_str!("schema/v1.sql")),
	(2, include_str!("schema/v2.sql")),
	(3, include_str!("schema/v3.sql")),
	(4, include_str!("schema/v4.sql")),
	(5, include_str!("schema/v5.sql")),
	(6, include_str!("schema/v6.sql")),
];

pub const LATEST_SCHEMA: i64 = 6;

const MIGRATIONS_TABLE: &str = "CREATE TABLE IF NOT EXISTS schema_migrations (
	version INTEGER NOT NULL PRIMARY KEY,
	applied_at INTEGER NOT NULL
) STRICT";

/// The highest version in the file's `schema_migrations`, or `None` when the
/// table is missing or empty.
pub(crate) fn version(conn: &Connection) -> Result<Option<i64>, CoreError> {
	let has_table: bool = conn
		.query_row(
			"SELECT EXISTS (SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'schema_migrations')",
			[],
			|row| row.get(0),
		)
		.map_err(storage)?;
	if !has_table {
		return Ok(None);
	}
	conn.query_row("SELECT max(version) FROM schema_migrations", [], |row| {
		row.get::<_, Option<i64>>(0)
	})
	.optional()
	.map(Option::flatten)
	.map_err(storage)
}

pub(crate) fn application_id(conn: &Connection) -> Result<i32, CoreError> {
	conn.query_row("PRAGMA application_id", [], |row| row.get(0))
		.map_err(storage)
}

/// Brings a working copy's schema up to [`LATEST_SCHEMA`] in one transaction.
/// Never called on a file from a newer Veritas, which opens read-only.
pub(crate) fn migrate(conn: &mut Connection, now_ms: i64) -> Result<(), CoreError> {
	let tx = conn.transaction().map_err(storage)?;
	tx.execute_batch(MIGRATIONS_TABLE).map_err(storage)?;
	let current = version(&tx)?.unwrap_or(0);
	if current > LATEST_SCHEMA {
		return Err(CoreError::Internal(format!(
			"schema {current} is newer than this Veritas's {LATEST_SCHEMA}"
		)));
	}
	for (version, sql) in MIGRATIONS {
		if version <= current {
			continue;
		}
		tx.execute_batch(sql).map_err(storage)?;
		tx.execute(
			"INSERT INTO schema_migrations (version, applied_at) VALUES (?1, ?2)",
			(version, now_ms),
		)
		.map_err(storage)?;
	}
	tx.execute_batch(&format!("PRAGMA application_id = {APPLICATION_ID}"))
		.map_err(storage)?;
	tx.commit().map_err(storage)
}
