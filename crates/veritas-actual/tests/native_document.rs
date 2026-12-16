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

fn today() -> CivilDate {
	CivilDate::new(2026, 12, 16).unwrap()
}

fn imported(zip: &Path, working_copy: &Path) -> ImportedDocument {
	match import_actual_zip_as_document(zip, working_copy, today()).unwrap() {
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
			import_actual_zip_as_document(&zip, &scratch.join("wc"), today()).is_err(),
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
	match import_actual_zip_as_document(&zip, &scratch.join("wc"), today()) {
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
fn a_state_replay_cant_write_is_refused_by_name() {
	let scratch = Scratch::new("native-unwritable");
	let mut doc = imported(&fixture("small"), &scratch.join("wc"));
	let account = doc.data.accounts.keys().next().unwrap().clone();
	// Actual's own account type: replay has no way to write it, so the export
	// is refused before anything is read back.
	drop(doc.working_copy);
	Connection::open(scratch.join("wc"))
		.unwrap()
		.execute(
			"INSERT INTO actual_account_types (account_id, type) VALUES (?1, 'savings')",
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

fn commit(copy: &mut WorkingCopy, change: Change) {
	let mut tx = copy.begin().unwrap();
	tx.apply(&change).unwrap();
	tx.commit().unwrap();
}

#[test]
fn an_export_the_actual_reader_reads_back_differently_is_refused_by_name() {
	let scratch = Scratch::new("native-read-back");
	let mut doc = imported(&fixture("small"), &scratch.join("wc"));
	// Actual's writer skips NULL columns on insert, so the file gets the
	// columns' SQL defaults (mode 'total', graph_type 'BarGraph', ...) and
	// reads back as a different report. Only the read-back check sees it.
	let report = CustomReportRow {
		id: CustomReportId::new("defaults-report"),
		name: Some("Defaults".to_owned()),
		start_date: None,
		end_date: None,
		date_static: None,
		date_range: None,
		mode: None,
		group_by: None,
		balance_type: None,
		show_empty: None,
		show_offbudget: None,
		show_hidden: None,
		show_uncategorized: None,
		selected_categories: None,
		graph_type: None,
		conditions: None,
		conditions_op: None,
		metadata: None,
		interval: None,
		color_scheme: None,
		tombstone: false,
		include_current: None,
		sort_by: None,
		trim_intervals: None,
		show_trend_lines: None,
	};
	commit(
		&mut doc.working_copy,
		Change::CustomReport(Delta {
			key: report.id.clone(),
			before: None,
			after: Some(report),
		}),
	);
	let out = scratch.join("out.zip");
	assert_eq!(
		export_document_to_actual_zip(&doc.working_copy, &out).unwrap(),
		DocumentExport::Mismatch {
			entity: "custom report defaults-report".to_owned()
		}
	);
	assert!(!out.exists());
}

fn next_date_columns(zip: &Path, schedule: &ScheduleId, scratch: &Scratch) -> (i64, i64) {
	let dir = scratch.join("read-back");
	std::fs::create_dir_all(&dir).unwrap();
	let (db, _) = unpack(zip, &dir);
	Connection::open(&db)
		.unwrap()
		.query_row(
			"SELECT local_next_date, base_next_date FROM schedules_next_date \
			 WHERE schedule_id = ?1 AND tombstone = 0",
			[schedule.as_str()],
			|row| Ok((row.get(0)?, row.get(1)?)),
		)
		.unwrap()
}

fn a_schedule_with_a_next_date(data: &BudgetData) -> Schedule {
	data.schedules
		.values()
		.find(|schedule| !schedule.tombstone && schedule.next_date.is_some())
		.unwrap()
		.clone()
}

#[test]
fn a_native_next_date_reset_exports_as_actuals_reset() {
	let scratch = Scratch::new("native-reset");
	let mut doc = imported(&fixture("all-features"), &scratch.join("wc"));
	let schedule = a_schedule_with_a_next_date(&doc.data);
	let reset_to = CivilDate::new(2031, 7, 4).unwrap();
	commit(
		&mut doc.working_copy,
		Change::NextDateReset(Delta {
			key: schedule.id.clone(),
			before: Some(NextDateReset {
				schedule: schedule.id.clone(),
				date: schedule.next_date,
			}),
			after: Some(NextDateReset {
				schedule: schedule.id.clone(),
				date: Some(reset_to),
			}),
		}),
	);
	let out = scratch.join("out.zip");
	exported(&doc.working_copy, &out);
	let (_, base) = next_date_columns(&out, &schedule.id, &scratch);
	assert_eq!(base, 20310704);
	assert_eq!(
		actual_reads(&out, &scratch).schedules[&schedule.id].next_date,
		Some(reset_to)
	);
}

#[test]
fn a_local_date_then_a_reset_then_a_local_date_export_in_that_order() {
	let scratch = Scratch::new("native-local-reset-local");
	let mut doc = imported(&fixture("all-features"), &scratch.join("wc"));
	let mut memory = doc.data.clone();
	let schedule = a_schedule_with_a_next_date(&memory);
	let date = |day| CivilDate::new(2031, 7, day).unwrap();
	let local = |day| {
		Row::Schedule(Schedule {
			next_date: Some(date(day)),
			..schedule.clone()
		})
	};
	let reset = Row::NextDateReset(NextDateReset {
		schedule: schedule.id.clone(),
		date: Some(date(4)),
	});
	for row in [local(1), reset, local(9)] {
		let change = Change::put(&memory, row);
		commit(&mut doc.working_copy, change.clone());
		change.apply(&mut memory);
	}
	assert_eq!(memory.schedules[&schedule.id].next_date, Some(date(9)));
	let out = scratch.join("out.zip");
	exported(&doc.working_copy, &out);
	assert_eq!(
		next_date_columns(&out, &schedule.id, &scratch),
		(20310709, 20310704),
		"the last local date over the reset's base"
	);
	assert_eq!(actual_reads(&out, &scratch), memory);
}

fn computed_section(dump: &[u8]) -> String {
	let text = String::from_utf8(dump.to_vec()).unwrap();
	let start = text
		.find("\t\"computed\": ")
		.expect("a full dump has computed values");
	let end = text.find("\n\t\"format\": ").unwrap();
	text[start..end].to_owned()
}

/// Family 3 of contracts/canonical-dump.md, through a native document: Actual
/// imports the export, computes the original's budget from it, and its own
/// re-export changes nothing but the CRDT clock.
fn assert_actual_accepts_the_native_export(name: &str) {
	let scratch = Scratch::new(&format!("native-acceptance-{name}"));
	let (out, _) = through_a_document(&fixture(name), &scratch);
	let Some(original) = common::oracle(&["dump".as_ref(), fixture(name).as_os_str()]) else {
		return;
	};
	let ours = common::oracle(&["dump".as_ref(), out.as_os_str()]).unwrap();
	assert_eq!(
		computed_section(&ours),
		computed_section(&original),
		"{name}: Actual computes a different budget from the native export"
	);

	let reexported = common::actual_reexport(&out, &scratch).unwrap();
	let before = String::from_utf8(canonical_dump_to_vec(&out).unwrap()).unwrap();
	let after = String::from_utf8(canonical_dump_to_vec(&reexported).unwrap()).unwrap();
	let (before, after): (Vec<&str>, Vec<&str>) =
		(before.lines().collect(), after.lines().collect());
	assert_eq!(before.len(), after.len(), "{name}");
	let differing: Vec<(&str, &str)> = before
		.iter()
		.zip(&after)
		.filter(|(a, b)| a != b)
		.map(|(a, b)| (*a, *b))
		.collect();
	assert_eq!(differing.len(), 1, "{name}: {differing:#?}");
	assert!(differing[0].0.contains("\"clock\":"), "{differing:?}");
}

#[test]
fn actual_accepts_the_small_native_export_r_io_2() {
	assert_actual_accepts_the_native_export("small");
}

#[test]
fn actual_accepts_the_all_features_native_export_r_io_2() {
	assert_actual_accepts_the_native_export("all-features");
}

#[test]
fn actual_accepts_the_perf_100k_native_export_r_io_2() {
	assert_actual_accepts_the_native_export("perf-100k");
}

fn sql_row_id(conn: &Connection, sql: &str) -> String {
	conn.query_row(sql, [], |row| row.get(0)).unwrap()
}

#[test]
fn unmodeled_data_survives_edits_to_the_rows_that_carry_it_r_io_5() {
	let scratch = Scratch::new("native-unknown-edited");
	let (db_path, metadata) = unpack(&fixture("all-features"), &scratch.0);
	let conn = Connection::open(&db_path).unwrap();
	conn.execute_batch(
		"CREATE TABLE future_feature (id TEXT PRIMARY KEY, payload BLOB);
		 INSERT INTO future_feature VALUES ('f1', X'cafe');
		 ALTER TABLE transactions ADD COLUMN future_flag INTEGER DEFAULT 7;
		 UPDATE transactions SET future_flag = 42;",
	)
	.unwrap();
	let transaction = sql_row_id(
		&conn,
		"SELECT id FROM transactions WHERE tombstone = 0 AND isParent = 0 AND isChild = 0 \
		 AND transferred_id IS NULL AND schedule IS NULL AND category IS NOT NULL \
		 AND starting_balance_flag = 0 ORDER BY id LIMIT 1",
	);
	let widget = sql_row_id(
		&conn,
		"SELECT id FROM dashboard WHERE type = 'future-widget-card'",
	);
	let rule = sql_row_id(
		&conn,
		"SELECT id FROM rules WHERE actions LIKE '%\"template\"%' AND tombstone = 0",
	);
	drop(conn);
	let source = scratch.join("future.zip");
	pack(&db_path, &metadata, &source);

	let mut doc = imported(&source, &scratch.join("wc"));
	let data = doc.data.clone();
	let edited_transaction = Transaction {
		amount: Money::from_minor(-12_345),
		notes: Some("edited in Veritas".to_owned()),
		..data.transactions[&TransactionId::new(&transaction)].clone()
	};
	let edited_widget = Widget {
		x: Some(0),
		y: Some(99),
		..data.widgets[&WidgetId::new(&widget)].clone()
	};
	let original_rule = data.rules[&RuleId::new(&rule)].clone();
	let (stage, stage_sql) = if original_rule.stage == RuleStage::Pre {
		(RuleStage::Post, "'post'")
	} else {
		(RuleStage::Pre, "'pre'")
	};
	let edited_rule = Rule {
		stage,
		..original_rule
	};
	for row in [
		Row::Transaction(edited_transaction),
		Row::Widget(edited_widget),
		Row::Rule(edited_rule),
	] {
		commit(&mut doc.working_copy, Change::put(&data, row));
	}

	let document = scratch.join("Edited.veritas");
	write_document(&doc.working_copy, &document, "Mac").unwrap();
	let loaded = match load_document(&document, &scratch.join("loaded-wc")).unwrap() {
		Checked::Valid(loaded) => loaded,
		Checked::Refused(refusal) => panic!("{refusal}"),
	};
	let out = scratch.join("out.zip");
	exported(&loaded.working_copy, &out);

	// The same three edits made directly in the source file: the export must
	// equal it in every table, unknown ones and unknown columns included.
	Connection::open(&db_path)
		.unwrap()
		.execute_batch(&format!(
			"UPDATE transactions SET amount = -12345, notes = 'edited in Veritas' WHERE id = '{transaction}';
			 UPDATE dashboard SET x = 0, y = 99 WHERE id = '{widget}';
			 UPDATE rules SET stage = {stage_sql} WHERE id = '{rule}';"
		))
		.unwrap();
	let expected = scratch.join("expected.zip");
	pack(&db_path, &metadata, &expected);
	assert_same_dump(
		&canonical_dump_of_actual_tables(&out).unwrap(),
		&canonical_dump_of_actual_tables(&expected).unwrap(),
		"edited rows that carry unmodeled data",
	);

	let dir = scratch.join("check");
	std::fs::create_dir(&dir).unwrap();
	let (db, _) = unpack(&out, &dir);
	let flag: i64 = Connection::open(db)
		.unwrap()
		.query_row(
			"SELECT future_flag FROM transactions WHERE id = ?1",
			[&transaction],
			|row| row.get(0),
		)
		.unwrap();
	assert_eq!(flag, 42, "the edited transaction lost its unknown column");
}
