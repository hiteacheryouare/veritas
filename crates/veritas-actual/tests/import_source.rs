//! D86 section 3: where an imported row came from lives in a Veritas-only
//! table. It survives export and import, outlives its transaction's deletion,
//! and Actual's own tables carry nothing of it.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod common;

use common::{Scratch, fixture, imported};
use veritas_actual::{Access, Store};
use veritas_actual::{
	ExportOutcome, canonical_dump_of_actual_tables, export_actual_zip, import_actual_zip,
};
use veritas_domain::ImportSource;

#[test]
fn import_sources_survive_export_and_import_and_stay_out_of_actuals_tables() {
	let scratch = Scratch::new("import-source");
	let budget = imported(import_actual_zip(
		&fixture("all-features"),
		&scratch.join("budget"),
	));
	let mut store = Store::open(&budget.db_path, Access::ReadWrite).unwrap();
	store.adopt().unwrap();
	let data = store.load().unwrap().data;

	let mut rows = data.transactions.values().filter(|row| !row.tombstone);
	let first = rows.next().unwrap();
	let second = rows.next().unwrap();
	let with_id = ImportSource {
		provider: "ofx".to_owned(),
		account: first.account.clone(),
		external_id: Some("2026-0101-A".to_owned()),
		fingerprint: None,
		batch: "batch-1".to_owned(),
	};
	let with_fingerprint = ImportSource {
		provider: "qif".to_owned(),
		account: second.account.clone(),
		external_id: None,
		fingerprint: Some("v1|a|2026-01-01|-450|coffee|0".to_owned()),
		batch: "batch-1".to_owned(),
	};
	let mut writer = store.writer().unwrap();
	writer
		.put_import_source(&first.id, None, Some(&with_id))
		.unwrap();
	writer
		.put_import_source(&second.id, None, Some(&with_fingerprint))
		.unwrap();
	writer.commit().unwrap();

	let exported = scratch.join("exported.zip");
	match export_actual_zip(&store, &budget.metadata_path, &exported).unwrap() {
		ExportOutcome::Exported(audit) => assert!(audit.is_clean(), "{audit:?}"),
		refused => panic!("export refused: {refused:?}"),
	}
	let reimported = imported(import_actual_zip(&exported, &scratch.join("again")));
	assert!(reimported.audit.is_clean(), "{:?}", reimported.audit);
	let mut again = Store::open(&reimported.db_path, Access::ReadWrite).unwrap();
	again.adopt().unwrap();
	let back = again.load().unwrap().data;
	assert_eq!(back.import_sources.len(), 2);
	assert_eq!(back.import_sources[&first.id], with_id);
	assert_eq!(back.import_sources[&second.id], with_fingerprint);

	let mut writer = again.writer().unwrap();
	writer
		.put_import_source(&first.id, Some(&with_id), None)
		.unwrap();
	writer.commit().unwrap();
	assert_eq!(again.load().unwrap().data.import_sources.len(), 1);

	let plain = imported(import_actual_zip(
		&fixture("all-features"),
		&scratch.join("plain"),
	));
	let mut plain_store = Store::open(&plain.db_path, Access::ReadWrite).unwrap();
	plain_store.adopt().unwrap();
	let plain_zip = scratch.join("plain.zip");
	match export_actual_zip(&plain_store, &plain.metadata_path, &plain_zip).unwrap() {
		ExportOutcome::Exported(audit) => assert!(audit.is_clean(), "{audit:?}"),
		refused => panic!("export refused: {refused:?}"),
	}
	assert_eq!(
		canonical_dump_of_actual_tables(&exported).unwrap(),
		canonical_dump_of_actual_tables(&plain_zip).unwrap()
	);
}
