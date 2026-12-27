use std::collections::BTreeSet;

use rusqlite::{Connection, OptionalExtension};
use veritas_domain::CoreError;

use crate::storage;

/// `PRAGMA application_id` of every native file: "VERI" in ASCII. A SQLite
/// file without it isn't a Veritas document.
pub const APPLICATION_ID: i32 = 0x5645_5249;

/// Forward-only migrations, compiled in. A file's `schema_migrations` lists
/// the versions it has; a version above [`LATEST_SCHEMA`] means a newer
/// Veritas wrote it, and the file opens read-only. Version 1 mirrors the
/// budget model (D85 Phase B), 2 holds the proposal inbox (D87),
/// 3 to 7 give Veritas's own concepts their own tables (Phase C), 8 adds a
/// bill's picture and filing (BL-7), 9 adds Veritas's own report cards
/// (D93), 10 adds the Wallet (D94), and 11 adds statement packets and pins.
pub(crate) const MIGRATIONS: [(i64, &str); 11] = [
	(1, include_str!("schema/v1.sql")),
	(2, include_str!("schema/v2.sql")),
	(3, include_str!("schema/v3.sql")),
	(4, include_str!("schema/v4.sql")),
	(5, include_str!("schema/v5.sql")),
	(6, include_str!("schema/v6.sql")),
	(7, include_str!("schema/v7.sql")),
	(8, include_str!("schema/v8.sql")),
	(9, include_str!("schema/v9.sql")),
	(10, include_str!("schema/v10.sql")),
	(11, include_str!("schema/v11.sql")),
];

pub const LATEST_SCHEMA: i64 = 11;

/// Schema 12, waiting for 10 and 11 to reach dev. The `bill-tables` feature
/// makes its tables without listing the version in a file, for the tests.
const BILL_TABLES_SQL: &str = include_str!("schema/v12.sql");

/// Goes at the end of `v12.sql` once 12 is a numbered migration, which runs once.
const PART_LOANS_SQL: &str = "ALTER TABLE loan_payment_parts ADD COLUMN loan_id TEXT";

fn has_part_loans(conn: &Connection) -> Result<bool, CoreError> {
	conn.query_row(
		"SELECT EXISTS (SELECT 1 FROM pragma_table_info('loan_payment_parts') WHERE name = 'loan_id')",
		[],
		|row| row.get(0),
	)
	.map_err(storage)
}

/// Whether this build's files hold `bill_occurrences` and `bill_payments`.
pub const HAS_BILL_TABLES: bool = cfg!(feature = "bill-tables");

pub(crate) fn has_bill_tables(conn: &Connection) -> Result<bool, CoreError> {
	conn.query_row(
		"SELECT EXISTS (SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'bill_payments')",
		[],
		|row| row.get(0),
	)
	.map_err(storage)
}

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

/// The versions a file has. One can be missing below the highest: branches
/// add versions in any order, so a file may have 9 before 8 exists.
fn applied(conn: &Connection) -> Result<BTreeSet<i64>, CoreError> {
	if version(conn)?.is_none() {
		return Ok(BTreeSet::new());
	}
	let mut statement = conn
		.prepare("SELECT version FROM schema_migrations")
		.map_err(storage)?;
	let versions = statement.query_map([], |row| row.get(0)).map_err(storage)?;
	versions.collect::<Result<_, _>>().map_err(storage)
}

/// Whether an earlier Veritas made the file, so [`migrate`] has work to do.
pub(crate) fn is_behind(conn: &Connection) -> Result<bool, CoreError> {
	let applied = applied(conn)?;
	Ok(applied.last().is_some_and(|last| *last <= LATEST_SCHEMA)
		&& MIGRATIONS
			.iter()
			.any(|(version, _)| !applied.contains(version)))
}

/// Brings a working copy's schema up to [`LATEST_SCHEMA`] in one transaction.
/// Never called on a file from a newer Veritas, which opens read-only.
pub(crate) fn migrate(conn: &mut Connection, now_ms: i64) -> Result<(), CoreError> {
	migrate_through(conn, &MIGRATIONS, now_ms)
}

fn migrate_through(
	conn: &mut Connection,
	migrations: &[(i64, &str)],
	now_ms: i64,
) -> Result<(), CoreError> {
	let tx = conn.transaction().map_err(storage)?;
	tx.execute_batch(MIGRATIONS_TABLE).map_err(storage)?;
	let applied = applied(&tx)?;
	if let Some(current) = applied.last().filter(|last| **last > LATEST_SCHEMA) {
		return Err(CoreError::Internal(format!(
			"schema {current} is newer than this Veritas's {LATEST_SCHEMA}"
		)));
	}
	for (version, sql) in migrations {
		if applied.contains(version) {
			continue;
		}
		tx.execute_batch(sql).map_err(storage)?;
		tx.execute(
			"INSERT INTO schema_migrations (version, applied_at) VALUES (?1, ?2)",
			(version, now_ms),
		)
		.map_err(storage)?;
	}
	if HAS_BILL_TABLES {
		tx.execute_batch(BILL_TABLES_SQL).map_err(storage)?;
		if !has_part_loans(&tx)? {
			tx.execute_batch(PART_LOANS_SQL).map_err(storage)?;
		}
	}
	tx.execute_batch(&format!("PRAGMA application_id = {APPLICATION_ID}"))
		.map_err(storage)?;
	tx.commit().map_err(storage)
}

#[cfg(test)]
mod tests {
	#![allow(clippy::unwrap_used, reason = "tests fail by panicking")]

	use super::*;

	fn v1_file() -> Connection {
		let conn = Connection::open_in_memory().unwrap();
		conn.execute_batch(MIGRATIONS_TABLE).unwrap();
		conn.execute_batch(MIGRATIONS[0].1).unwrap();
		conn.execute("INSERT INTO schema_migrations VALUES (1, 0)", [])
			.unwrap();
		conn.execute_batch(
			"INSERT INTO account_meta VALUES ('house', 'asset', NULL, NULL, NULL, NULL, 'house');
			INSERT INTO account_meta VALUES ('car-loan', 'liability', 980, 41200, 12, 'Lakeshore', 'auto_loan');
			INSERT INTO account_types VALUES ('car-loan', 'debt');
			INSERT INTO goals VALUES ('g', 'cat', 500000, 20270601, 'house', 'teal', 'active', NULL, NULL, NULL, NULL, NULL, NULL, NULL);
			INSERT INTO tags VALUES ('t', 'medical', '#0F8A9A', NULL, 1, 0);
			INSERT INTO schedule_meta VALUES ('s', 1, 'Rent', 'house');",
		)
		.unwrap();
		conn
	}

	fn rows(conn: &Connection, sql: &str) -> Vec<String> {
		let mut statement = conn.prepare(sql).unwrap();
		statement
			.query_map([], |row| {
				let count = row.as_ref().column_count();
				Ok((0..count)
					.map(|index| match row.get_ref(index).unwrap() {
						rusqlite::types::ValueRef::Null => "null".to_owned(),
						rusqlite::types::ValueRef::Integer(value) => value.to_string(),
						rusqlite::types::ValueRef::Text(text) => {
							String::from_utf8_lossy(text).into_owned()
						}
						other => format!("{other:?}"),
					})
					.collect::<Vec<_>>()
					.join("|"))
			})
			.unwrap()
			.map(Result::unwrap)
			.collect()
	}

	#[test]
	fn a_version_1_file_moves_every_veritas_concept_into_its_own_table() {
		let mut conn = v1_file();
		migrate(&mut conn, 7).unwrap();
		assert_eq!(version(&conn).unwrap(), Some(LATEST_SCHEMA));
		assert_eq!(
			rows(
				&conn,
				"SELECT account_id, kind, label, valuation_cadence FROM account_treatment ORDER BY account_id"
			),
			["car-loan|liability|auto_loan|off", "house|asset|house|off"],
			"existing accounts start with no cadence (VAL-12.3)"
		);
		assert_eq!(
			rows(&conn, "SELECT * FROM loan_terms"),
			["car-loan|980|41200|12|Lakeshore"],
			"only an account with terms has a row"
		);
		assert_eq!(
			rows(&conn, "SELECT * FROM actual_account_types"),
			["car-loan|debt"]
		);
		assert_eq!(
			rows(&conn, "SELECT id, target, status FROM goals"),
			["g|500000|active"]
		);
		assert_eq!(
			rows(&conn, "SELECT name, color, hidden FROM tags"),
			["medical|#0F8A9A|1"]
		);
		assert_eq!(
			rows(&conn, "SELECT schedule_id, paused, display_name FROM bills"),
			["s|1|Rent"]
		);
		assert_eq!(
			rows(&conn, "SELECT image, filed_as FROM bills"),
			["null|null"]
		);
		assert_eq!(rows(&conn, "SELECT count(*) FROM asset_valuations"), ["0"]);
		assert_eq!(rows(&conn, "SELECT count(*) FROM ai_proposals"), ["0"]);
		assert_eq!(
			rows(
				&conn,
				"SELECT version, applied_at FROM schema_migrations WHERE version > 1"
			),
			[
				"2|7", "3|7", "4|7", "5|7", "6|7", "7|7", "8|7", "9|7", "10|7", "11|7"
			]
		);
	}

	/// Branches ship versions out of order, so a file can be missing any of the
	/// newest ones.
	#[test]
	fn a_file_missing_any_of_the_newest_versions_ends_with_all_of_them() {
		let newest = [8, 9, 10, 11];
		for missing in 0..1_u32 << newest.len() {
			let missing: Vec<i64> = newest
				.into_iter()
				.enumerate()
				.filter(|(index, _)| missing & (1 << index) != 0)
				.map(|(_, version)| version)
				.collect();
			let shipped: Vec<_> = MIGRATIONS
				.into_iter()
				.filter(|(version, _)| !missing.contains(version))
				.collect();
			let mut conn = v1_file();
			migrate_through(&mut conn, &shipped, 7).unwrap();
			assert_eq!(is_behind(&conn).unwrap(), !missing.is_empty());

			migrate(&mut conn, 12).unwrap();
			assert!(!is_behind(&conn).unwrap(), "missing {missing:?}");
			assert_eq!(version(&conn).unwrap(), Some(LATEST_SCHEMA));
			assert_eq!(
				rows(&conn, "SELECT schedule_id, image, filed_as FROM bills"),
				["s|null|null"]
			);
			for table in [
				"report_cards",
				"cards",
				"card_moves",
				"card_secrets",
				"card_vault",
				"statement_packets",
				"budget_pins",
			] {
				assert_eq!(
					rows(&conn, &format!("SELECT count(*) FROM {table}")),
					["0"],
					"{table}, missing {missing:?}"
				);
			}
			let applied: Vec<String> = newest
				.into_iter()
				.map(|version| {
					let at = if missing.contains(&version) { 12 } else { 7 };
					format!("{version}|{at}")
				})
				.collect();
			assert_eq!(
				rows(
					&conn,
					"SELECT version, applied_at FROM schema_migrations WHERE version > 7 ORDER BY version"
				),
				applied
			);
		}
	}

	#[test]
	fn migrating_twice_changes_nothing_and_a_newer_file_is_never_migrated() {
		let mut conn = v1_file();
		migrate(&mut conn, 7).unwrap();
		migrate(&mut conn, 8).unwrap();
		assert_eq!(
			rows(&conn, "SELECT count(*) FROM schema_migrations"),
			["11"]
		);
		conn.execute("INSERT INTO schema_migrations VALUES (99, 9)", [])
			.unwrap();
		assert!(matches!(
			migrate(&mut conn, 11),
			Err(CoreError::Internal(_))
		));
	}
}
