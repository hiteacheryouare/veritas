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

use rusqlite::ErrorCode;
use veritas_domain::{CoreError, ReadOnlyReason};

pub use document::{
	Checked, DocumentHeader, LINEAGE_LEN, Loaded, Refusal, Relation, descends_from,
	document_transaction_count, load_document, read_document_header, relation, set_aside_document,
	write_document,
};
pub use rows::{DateWriteKind, ScheduleDateWrite};
pub use schema::{APPLICATION_ID, HAS_BILL_TABLES, LATEST_SCHEMA};
pub use working_copy::{NativeTransaction, OriginFile, WorkingCopy};

/// Whether Veritas may write a budget. A read-only budget is opened without
/// any write, so it isn't switched to WAL, adopted or edited.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Access {
	ReadWrite,
	ReadOnly(ReadOnlyReason),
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
