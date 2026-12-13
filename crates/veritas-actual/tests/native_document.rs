//! D85 Phase B through the native store. Family 1 (R-IO-3): every fixture
//! imported into a native document, saved, loaded and exported by replay
//! gives back the same Actual tables. Plus the import rules of section 3
//! and family 6's import cases.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod common;

use std::path::{Path, PathBuf};

use common::{Scratch, assert_same_dump, fixture, oracle_raw_dump, pack, unpack};
use rusqlite::Connection;
use veritas_actual::{
	Check, DocumentExport, DocumentImport, ImportedDocument, canonical_dump_of_actual_tables,
	canonical_dump_to_vec, create_budget_document, export_document_to_actual_zip,
	import_actual_zip_as_document, load, open_read_only,
};
use veritas_domain::*;
use veritas_store::{Access, Checked, OriginFile, WorkingCopy, load_document, write_document};

fn imported(zip: &Path, working_copy: &Path) -> ImportedDocument {
	match import_actual_zip_as_document(zip, working_copy).unwrap() {
		DocumentImport::Imported(imported) => *imported,
		DocumentImport::Refused(audit) => panic!("import refused: {audit:?}"),
	}
}

fn exported(copy: &WorkingCopy, to: &Path) {
	match export_document_to_actual_zip(copy, to).unwrap() {
		DocumentExport::Exported(_) => {}
		other => panic!("export refused: {other:?}"),
	}
}

/// Import, save the document, load it into a fresh working copy, export.
fn through_a_document(zip: &Path, scratch: &Scratch) -> (PathBuf, BudgetData) {
	let first = imported(zip, &scratch.join("import-wc"));
	let document = scratch.join("Household.veritas");
	write_document(&first.working_copy, &document, "Mac").unwrap();
	let loaded = match load_document(&document, &scratch.join("loaded-wc")).unwrap() {
		Checked::Valid(loaded) => loaded,
		Checked::Refused(refusal) => panic!("{refusal}"),
	};
	assert_eq!(
		loaded.data, first.data,
		"the document holds what was imported"
	);
	let out = scratch.join("exported.zip");
	exported(&loaded.working_copy, &out);
	(out, loaded.data)
}

fn actual_reads(zip: &Path, scratch: &Scratch) -> BudgetData {
	let dir = scratch.join("read-back");
	std::fs::create_dir_all(&dir).unwrap();
	let (db, _) = unpack(zip, &dir);
	load(&open_read_only(&db).unwrap()).unwrap().data
}

fn assert_round_trips(name: &str) {
	let scratch = Scratch::new(&format!("native-round-trip-{name}"));
	let (out, native) = through_a_document(&fixture(name), &scratch);
	let ours = canonical_dump_of_actual_tables(&out).unwrap();
	assert_same_dump(
		&ours,
		&canonical_dump_of_actual_tables(&fixture(name)).unwrap(),
		name,
	);
	assert_eq!(
		actual_reads(&fixture(name), &scratch),
		native,
		"{name}: the native store holds what the Actual reader reads"
	);
	if let Some(oracle) = oracle_raw_dump(&out) {
		assert_same_dump(
			&canonical_dump_to_vec(&out).unwrap(),
			&oracle,
			&format!("{name} against the oracle's dump"),
		);
	}
}

#[test]
fn small_round_trips_through_a_native_document_r_io_3() {
	assert_round_trips("small");
}

#[test]
fn all_features_round_trips_through_a_native_document_r_io_3() {
	assert_round_trips("all-features");
}

#[test]
fn perf_100k_round_trips_through_a_native_document_r_io_3() {
	assert_round_trips("perf-100k");
}

#[test]
fn an_unknown_table_and_column_survive_through_the_origin_r_io_5() {
	let scratch = Scratch::new("native-unknown");
	let (db_path, metadata) = unpack(&fixture("small"), &scratch.0);
	Connection::open(&db_path)
		.unwrap()
		.execute_batch(
			"CREATE TABLE future_feature (id TEXT PRIMARY KEY, payload BLOB);
			 INSERT INTO future_feature VALUES ('f1', X'cafe');
			 ALTER TABLE transactions ADD COLUMN future_flag INTEGER DEFAULT 7;",
		)
		.unwrap();
	let source = scratch.join("future.zip");
	pack(&db_path, &metadata, &source);
	let (out, _) = through_a_document(&source, &scratch);
	let dump = canonical_dump_of_actual_tables(&out).unwrap();
	assert_same_dump(
		&dump,
		&canonical_dump_of_actual_tables(&source).unwrap(),
		"unknown table and column",
	);
	assert!(
		String::from_utf8(dump)
			.unwrap()
			.contains("\"future_feature\"")
	);
}

#[test]
fn the_export_is_shaped_like_actuals_and_keeps_the_metadata_r_io_2() {
	let scratch = Scratch::new("native-shape");
	let (out, _) = through_a_document(&fixture("all-features"), &scratch);
	let mut archive = zip::ZipArchive::new(std::fs::File::open(&out).unwrap()).unwrap();
	let names: Vec<String> = archive
		.file_names()
		.map(|name| name.unwrap().into_owned())
		.collect();
	assert_eq!(names, ["db.sqlite", "metadata.json"]);
	let mut metadata = String::new();
	std::io::Read::read_to_string(
		&mut archive.by_name("metadata.json").unwrap(),
		&mut metadata,
	)
	.unwrap();
	let written: serde_json::Value = serde_json::from_str(&metadata).unwrap();
	let (_, original) = unpack(&fixture("all-features"), &scratch.0);
	let original: serde_json::Value = serde_json::from_slice(&original).unwrap();
	assert_eq!(written["resetClock"], serde_json::Value::Bool(true));
	assert_eq!(written["budgetName"], original["budgetName"]);
	assert_eq!(written["id"], original["id"]);
	let leftovers: Vec<String> = std::fs::read_dir(&scratch.0)
		.unwrap()
		.map(|entry| entry.unwrap().file_name().into_string().unwrap())
		.filter(|name| name.contains("partial"))
		.collect();
	assert!(leftovers.is_empty(), "{leftovers:?}");
}

#[test]
fn the_origin_is_the_zips_files_byte_for_byte() {
	let scratch = Scratch::new("native-origin");
	let doc = imported(&fixture("small"), &scratch.join("wc"));
	let (db, metadata) = unpack(&fixture("small"), &scratch.0);
	assert_eq!(
		doc.working_copy.origin(OriginFile::Db).unwrap().unwrap(),
		std::fs::read(db).unwrap()
	);
	assert_eq!(
		doc.working_copy
			.origin(OriginFile::Metadata)
			.unwrap()
			.unwrap(),
		metadata
	);
	assert!(doc.audit.is_clean(), "{:?}", doc.audit);
	assert_eq!(doc.working_copy.access(), Access::ReadWrite);
}

#[test]
fn importing_one_zip_twice_gives_two_budgets() {
	let scratch = Scratch::new("native-twice");
	let first = imported(&fixture("small"), &scratch.join("first"));
	let second = imported(&fixture("small"), &scratch.join("second"));
	let (a, b) = (
		first.working_copy.header().unwrap(),
		second.working_copy.header().unwrap(),
	);
	assert_ne!(a.budget_id, b.budget_id);
	assert_ne!(a.generation, b.generation);
	assert_eq!(first.data, second.data);
}

fn with_db(sql: &str, label: &str) -> (Scratch, PathBuf) {
	let scratch = Scratch::new(label);
	let (db_path, metadata) = unpack(&fixture("small"), &scratch.0);
	Connection::open(&db_path)
		.unwrap()
		.execute_batch(sql)
		.unwrap();
	let zip = scratch.join("edited.zip");
	pack(&db_path, &metadata, &zip);
	std::fs::remove_file(db_path).unwrap();
	(scratch, zip)
}

#[test]
fn a_file_from_a_newer_actual_imports_read_write_and_keeps_its_migrations() {
	let (scratch, zip) = with_db(
		"INSERT INTO __migrations__ (id) VALUES (1795000000000);",
		"native-newer-actual",
	);
	let mut doc = imported(&zip, &scratch.join("wc"));
	assert_eq!(doc.working_copy.access(), Access::ReadWrite);
	let note = Change::put(
		&doc.data,
		Row::Note(Note {
			id: "budget-202611".to_owned(),
			text: Some("from Veritas".to_owned()),
		}),
	);
	let mut tx = Store::begin(&mut doc.working_copy).unwrap();
	tx.apply(&note).unwrap();
	tx.commit().unwrap();
	let out = scratch.join("out.zip");
	exported(&doc.working_copy, &out);
	let dir = scratch.join("check");
	std::fs::create_dir(&dir).unwrap();
	let (db, _) = unpack(&out, &dir);
	let conn = Connection::open(db).unwrap();
	let newest: i64 = conn
		.query_row("SELECT max(id) FROM __migrations__", [], |row| row.get(0))
		.unwrap();
	assert_eq!(newest, 1_795_000_000_000);
	let written: String = conn
		.query_row(
			"SELECT note FROM notes WHERE id = 'budget-202611'",
			[],
			|row| row.get(0),
		)
		.unwrap();
	assert_eq!(written, "from Veritas");
}

#[test]
fn a_file_actual_itself_would_refuse_isnt_imported_and_leaves_nothing() {
	for (sql, label) in [
		(
			"DELETE FROM __migrations__ WHERE id > 1780606215001;",
			"native-older-actual",
		),
		("DROP TABLE __migrations__;", "native-no-migrations"),
	] {
		let (scratch, zip) = with_db(sql, label);
		assert!(
			import_actual_zip_as_document(&zip, &scratch.join("wc")).is_err(),
			"{label}"
		);
		assert!(!scratch.join("wc").exists(), "{label}");
	}
}

#[test]
fn a_damaged_database_is_refused_and_leaves_nothing_d51() {
	let scratch = Scratch::new("native-damaged");
	let (db_path, metadata) = unpack(&fixture("all-features"), &scratch.0);
	let mut bytes = std::fs::read(&db_path).unwrap();
	let page = usize::from(u16::from_be_bytes([bytes[16], bytes[17]]));
	for byte in &mut bytes[page * 5..page * 5 + 200] {
		*byte ^= 0x5A;
	}
	std::fs::write(&db_path, bytes).unwrap();
	let zip = scratch.join("damaged.zip");
	pack(&db_path, &metadata, &zip);
	match import_actual_zip_as_document(&zip, &scratch.join("wc")) {
		Ok(DocumentImport::Refused(audit)) => assert!(audit.is_corrupt()),
		Ok(DocumentImport::Imported(_)) => panic!("a damaged file was imported"),
		Err(error) => panic!("expected a refusal, got {error}"),
	}
	assert!(!scratch.join("wc").exists());
}

#[test]
fn a_category_hard_deleted_in_actual_still_reimports_with_an_orphan_goal() {
	let scratch = Scratch::new("native-orphan-goal");
	let mut doc = imported(&fixture("all-features"), &scratch.join("wc"));
	let category = doc
		.data
		.categories
		.values()
		.find(|c| {
			!c.is_income && !c.tombstone && !doc.data.goals.values().any(|g| g.category == c.id)
		})
		.unwrap()
		.id
		.clone();
	let goal = Goal {
		id: GoalId::new("native-goal"),
		category: category.clone(),
		target: Money::from_minor(100_000),
		target_date: None,
		icon: None,
		color: None,
		status: GoalStatus::Active,
		reached_month: None,
		closed_month: None,
		released_to: None,
		released: None,
		activity_seen_through: None,
		activity_seen_total: None,
		close_month_dismissed_available: None,
	};
	let change = Change::put(&doc.data, Row::Goal(goal));
	let mut tx = Store::begin(&mut doc.working_copy).unwrap();
	tx.apply(&change).unwrap();
	tx.commit().unwrap();
	let out = scratch.join("out.zip");
	exported(&doc.working_copy, &out);

	// Reset sync hard-deletes tombstoned rows: the category is simply gone.
	let dir = scratch.join("reset");
	std::fs::create_dir(&dir).unwrap();
	let (db, metadata) = unpack(&out, &dir);
	Connection::open(&db)
		.unwrap()
		.execute("DELETE FROM categories WHERE id = ?1", [category.as_str()])
		.unwrap();
	let reset = scratch.join("reset.zip");
	pack(&db, &metadata, &reset);

	let again = imported(&reset, &scratch.join("again"));
	assert_eq!(
		again.data.goals[&GoalId::new("native-goal")].category,
		category
	);
	let dangling: Vec<_> = again
		.audit
		.violations
		.iter()
		.filter(|v| v.table == "veritas_goal" && v.related.as_deref() == Some(category.as_str()))
		.map(|v| v.check.clone())
		.collect();
	assert_eq!(
		dangling,
		[Check::MissingReference("category")],
		"{:?}",
		again.audit
	);
}

#[test]
fn a_new_budget_exports_onto_the_template_and_passes_the_self_check() {
	let scratch = Scratch::new("native-new");
	let account = |name: &str, kind, cents| NewAccount {
		name: name.to_owned(),
		kind,
		starting_balance: Money::from_minor(cents),
		loan: None,
	};
	let budget = NewBudget {
		name: "Household".to_owned(),
		format: NumberFormat {
			currency: Some("EUR".to_owned()),
			style: NumberStyle::DotComma,
			hide_decimals: false,
			symbol_first: false,
			symbol_space: true,
		},
		retirement_401k: true,
		hsa: true,
		accounts: vec![
			account("Checking", NewAccountKind::Checking, 150_000),
			account("Visa", NewAccountKind::CreditCard, 25_000),
			account("Mortgage", NewAccountKind::Mortgage, 30_000_000),
		],
	};
	let (copy, data) = create_budget_document(
		&scratch.join("wc"),
		&budget,
		CivilDate::new(2026, 12, 13).unwrap(),
	)
	.unwrap();
	assert_eq!(copy.origin(OriginFile::Db).unwrap(), None);
	assert!(!data.categories.is_empty());
	let out = scratch.join("new.zip");
	exported(&copy, &out);
	assert_eq!(actual_reads(&out, &scratch), data);
	if let Some(Err(stderr)) = common::actual_opens(&out) {
		panic!("Actual refused a new native budget's export: {stderr}");
	}
}

#[test]
fn an_export_that_would_read_back_differently_is_refused_by_name() {
	let scratch = Scratch::new("native-mismatch");
	let mut doc = imported(&fixture("small"), &scratch.join("wc"));
	let account = doc.data.accounts.keys().next().unwrap().clone();
	// Actual's own account type: replay has no way to write it, so the
	// self-check must catch it rather than publish a file that loses it.
	drop(doc.working_copy);
	Connection::open(scratch.join("wc"))
		.unwrap()
		.execute(
			"INSERT INTO account_types (account_id, type) VALUES (?1, 'savings')",
			[account.as_str()],
		)
		.unwrap();
	doc.working_copy = WorkingCopy::open(&scratch.join("wc")).unwrap();
	let out = scratch.join("out.zip");
	assert_eq!(
		export_document_to_actual_zip(&doc.working_copy, &out).unwrap(),
		DocumentExport::Mismatch {
			entity: "account types".to_owned()
		}
	);
	assert!(!out.exists());
}
