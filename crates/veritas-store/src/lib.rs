//! The Veritas-native store (D85): the working copy, its schema and the
//! `.veritas` document file. It knows nothing of Actual's format, which lives
//! in `veritas-actual`.

mod apply;
mod codec;
mod document;
mod rows;
mod schema;
mod secrets;
mod working_copy;

use std::time::{SystemTime, UNIX_EPOCH};

use rusqlite::config::DbConfig;
use rusqlite::{Connection, ErrorCode, OpenFlags};
use std::path::Path;
use veritas_domain::{CoreError, ReadOnlyReason};

pub use document::{
	Checked, DocumentHeader, LINEAGE_LEN, Loaded, Refusal, Relation, descends_from,
	document_transaction_count, load_document, read_document_header, relation, set_aside_document,
	write_document,
};
pub use rows::{DateWriteKind, ScheduleDateWrite};
pub use schema::{APPLICATION_ID, LATEST_SCHEMA};
pub use working_copy::{NativeTransaction, OriginFile, WorkingCopy};

/// Whether Veritas may write a budget. A read-only budget is opened without
/// any write, so it isn't switched to WAL, adopted or edited.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Access {
	ReadWrite,
	ReadOnly(ReadOnlyReason),
}

/// Opens a database file with its triggers switched off. Neither Veritas nor
/// Actual writes any, so one in a file was planted there, and it would run
/// inside our own writes.
pub fn open_database(path: impl AsRef<Path>, flags: OpenFlags) -> rusqlite::Result<Connection> {
	let conn = Connection::open_with_flags(path, flags)?;
	conn.set_db_config(DbConfig::SQLITE_DBCONFIG_ENABLE_TRIGGER, false)?;
	Ok(conn)
}

/// An id in the shape Actual generates: a lowercase UUIDv4.
pub fn new_id() -> String {
	uuid::Uuid::new_v4().to_string()
}

pub(crate) fn now_ms() -> i64 {
	SystemTime::now()
		.duration_since(UNIX_EPOCH)
		.map(|elapsed| i64::try_from(elapsed.as_millis()).unwrap_or(i64::MAX))
		.unwrap_or_default()
}

pub(crate) fn storage(error: rusqlite::Error) -> CoreError {
	match error.sqlite_error_code() {
		Some(ErrorCode::NotADatabase) => {
			CoreError::Storage("the file isn't a SQLite database".to_owned())
		}
		_ => CoreError::Storage(error.to_string()),
	}
}

#[cfg(test)]
mod tests {
	#![allow(clippy::unwrap_used)]

	#[test]
	fn a_trigger_planted_in_a_file_never_runs() {
		let path = std::env::temp_dir().join(format!("planted-{}", std::process::id()));
		let _ = std::fs::remove_file(&path);
		rusqlite::Connection::open(&path)
			.unwrap()
			.execute_batch(
				"CREATE TABLE kept (x); INSERT INTO kept VALUES (1); CREATE TABLE t (x);
				 CREATE TRIGGER planted AFTER INSERT ON t BEGIN DELETE FROM kept; END;",
			)
			.unwrap();
		let conn = super::open_database(&path, rusqlite::OpenFlags::default()).unwrap();
		conn.execute("INSERT INTO t VALUES (1)", []).unwrap();
		let kept: i64 = conn
			.query_row("SELECT count(*) FROM kept", [], |row| row.get(0))
			.unwrap();
		assert_eq!(kept, 1);
		drop(conn);
		std::fs::remove_file(&path).unwrap();
	}

	/// docs/native-format.md documents every table with every column.
	#[test]
	fn the_format_doc_names_every_table_and_column() {
		let doc = include_str!("../../../docs/native-format.md");
		let schema: String = crate::schema::MIGRATIONS
			.iter()
			.map(|(_, sql)| *sql)
			.collect();
		for (table, _) in crate::rows::mirrored_tables() {
			assert!(
				doc.contains(&format!("`{table}`")),
				"{table} isn't documented"
			);
		}
		for line in schema.lines() {
			let line = line.trim();
			let Some(column) = line.split_whitespace().next() else {
				continue;
			};
			let defines = ["TEXT", "INTEGER", "REAL", "BLOB"]
				.iter()
				.any(|kind| line.split_whitespace().nth(1) == Some(kind));
			if defines {
				assert!(
					doc.contains(&format!("`{column}`")),
					"column {column} isn't documented"
				);
			}
		}
	}

	#[test]
	fn every_setting_key_is_one_the_schema_accepts() {
		let schema = include_str!("schema/v1.sql");
		let check = schema
			.lines()
			.find(|line| line.contains("key TEXT NOT NULL PRIMARY KEY CHECK"))
			.unwrap();
		for key in veritas_domain::SettingKey::ALL {
			assert!(check.contains(&format!("'{}'", key.id())), "{}", key.id());
		}
	}
}
