#![allow(
	dead_code,
	reason = "each test crate includes this file and uses only part of it"
)]

//! The Actual file behind a native budget. A budget's own `db.sqlite` is
//! native now, so a test that checks what Actual would see, or that needs
//! rows as Actual writes them, goes through an Actual zip. Include it with
//! `#[path = "support/actual_file.rs"] mod actual_file;`.

use std::path::{Path, PathBuf};

use veritas_actual::{ExportOutcome, ImportOutcome};

/// Unpacks the Actual zip into `folder` and returns the Actual `db.sqlite`.
pub fn unpack(zip: &Path, folder: &Path) -> PathBuf {
	match veritas_actual::import_actual_zip(zip, folder).unwrap() {
		ImportOutcome::Imported(budget) => budget.db_path,
		ImportOutcome::Refused(report) => panic!("the zip didn't import: {report:?}"),
	}
}

/// Opens the Actual file an Actual zip holds, in a scratch folder beside it.
pub fn open(zip: &Path) -> rusqlite::Connection {
	let folder = zip.with_extension("actual");
	let _ = std::fs::remove_dir_all(&folder);
	rusqlite::Connection::open(unpack(zip, &folder)).unwrap()
}

/// Runs `sql` on the Actual file inside `zip` and zips it back over `zip`.
pub fn rewrite(zip: &Path, sql: &str) {
	let folder = zip.with_extension("actual");
	let _ = std::fs::remove_dir_all(&folder);
	let db = unpack(zip, &folder);
	rusqlite::Connection::open(&db)
		.unwrap()
		.execute_batch(sql)
		.unwrap();
	let store = veritas_actual::open_budget(&db).unwrap();
	let outcome =
		veritas_actual::export_actual_zip(&store, &folder.join("metadata.json"), zip).unwrap();
	assert!(matches!(outcome, ExportOutcome::Exported(_)));
	drop(store);
	std::fs::remove_dir_all(&folder).unwrap();
}
