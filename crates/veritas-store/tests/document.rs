//! D85 test family 6, the core-level cases: the document file a save writes,
//! the header the every-save check reads, lineage, copies, and the files a
//! load refuses.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod common;

use std::path::{Path, PathBuf};

use common::*;
use rusqlite::Connection;
use veritas_domain::*;
use veritas_store::{
	Access, Checked, DocumentHeader, LINEAGE_LEN, Loaded, Refusal, Relation, WorkingCopy,
	descends_from, load_document, read_document_header, relation, write_document,
};

fn header(path: &Path) -> DocumentHeader {
	match read_document_header(path).unwrap() {
		Checked::Valid(header) => header,
		Checked::Refused(refusal) => panic!("header refused: {refusal}"),
	}
}

fn loaded(document: &Path, working_copy: &Path) -> Loaded {
	match load_document(document, working_copy).unwrap() {
		Checked::Valid(loaded) => loaded,
		Checked::Refused(refusal) => panic!("load refused: {refusal}"),
	}
}

fn refusal(document: &Path, scratch: &Scratch) -> Refusal {
	let target = scratch.join("refused-working-copy");
	let refused = match load_document(document, &target).unwrap() {
		Checked::Refused(refusal) => refusal,
		Checked::Valid(_) => panic!("{} was adopted", document.display()),
	};
	assert!(
		!scratch
			.listing()
			.iter()
			.any(|name| name.starts_with("refused-working-copy")),
		"a refused load left a working copy behind: {:?}",
		scratch.listing()
	);
	refused
}

/// Saves the way the shell does: into a fresh temp path, then the shell's
/// swap, then the working copy adopts the save.
fn save(copy: &mut WorkingCopy, scratch: &Scratch, name: &str) -> (PathBuf, DocumentHeader) {
	let temp = scratch.join(&format!("{name}.tmp"));
	let saved = write_document(copy, &temp, "Ryan's MacBook").unwrap();
	let document = scratch.join(name);
	std::fs::rename(&temp, &document).unwrap();
	copy.record_saved(&saved).unwrap();
	(document, saved)
}

fn edit(copy: &mut WorkingCopy, memory: &mut BudgetData, amount: i64) {
	let change = Change::put(
		memory,
		Row::Hold(Hold {
			month: month(2026, 12),
			amount: Some(money(amount)),
		}),
	);
	let mut tx = Store::begin(copy).unwrap();
	tx.apply(&change).unwrap();
	tx.commit().unwrap();
	change.apply(memory);
}

#[test]
fn a_saved_document_is_one_complete_file_that_loads_back() {
	let scratch = Scratch::new("save-load");
	let data = every_map();
	let mut copy = working_copy(&scratch, &data);
	let before = copy.header().unwrap();
	let temp = scratch.join("Household.veritas.tmp");
	let saved = write_document(&copy, &temp, "Ryan's MacBook").unwrap();

	assert_eq!(
		scratch.listing(),
		[
			"Household.veritas.tmp",
			"working.veritas-wc",
			"working.veritas-wc-shm",
			"working.veritas-wc-wal"
		],
		"no journal, WAL or shm file beside the document"
	);
	let bytes = std::fs::read(&temp).unwrap();
	assert_eq!(&bytes[18..20], [1, 1], "rollback-journal mode, not WAL");
	assert_eq!(saved.budget_id, before.budget_id);
	assert_ne!(saved.generation, before.generation);
	assert_eq!(saved.lineage, [saved.generation.clone(), before.generation]);
	assert_eq!(saved.saved_by.as_deref(), Some("Ryan's MacBook"));
	assert!(saved.saved_at.is_some());
	assert_eq!(header(&temp), saved);

	let reload = loaded(&temp, &scratch.join("second-wc"));
	assert_same(&reload.data, &data, "loaded document");
	assert_eq!(reload.header, saved);
	assert_eq!(reload.working_copy.header().unwrap(), saved);
	assert_eq!(reload.working_copy.access(), Access::ReadWrite);
	assert_eq!(
		reload
			.working_copy
			.origin(veritas_store::OriginFile::Db)
			.unwrap()
			.unwrap(),
		ORIGIN_DB
	);

	copy.record_saved(&saved).unwrap();
	assert_eq!(copy.header().unwrap(), saved);
}

#[test]
fn a_document_with_the_retired_typical_deposit_row_still_opens() {
	let scratch = Scratch::new("retired-setting");
	let data = every_map();
	let copy = working_copy(&scratch, &data);
	let temp = scratch.join("Household.veritas");
	write_document(&copy, &temp, "Ryan's MacBook").unwrap();
	Connection::open(&temp)
		.unwrap()
		.execute(
			"INSERT INTO settings (key, value) VALUES ('paycheck.typical_deposit', '{}')",
			[],
		)
		.unwrap();
	let reload = loaded(&temp, &scratch.join("second-wc"));
	assert_same(&reload.data, &data, "the retired row is skipped");
}

#[test]
fn a_document_with_a_setting_this_version_does_not_know_is_still_refused() {
	let scratch = Scratch::new("unknown-setting");
	let data = every_map();
	let copy = working_copy(&scratch, &data);
	let temp = scratch.join("Household.veritas");
	write_document(&copy, &temp, "Ryan's MacBook").unwrap();
	Connection::open(&temp)
		.unwrap()
		.execute_batch(
			"PRAGMA ignore_check_constraints = ON;
			 INSERT INTO settings (key, value) VALUES ('paycheck.gross_pay', '{}');",
		)
		.unwrap();
	assert!(
		!matches!(
			load_document(&temp, &scratch.join("second-wc")),
			Ok(Checked::Valid(_))
		),
		"a setting from a newer Veritas is not dropped on open"
	);
}

#[test]
fn reading_the_header_creates_nothing_beside_the_document() {
	let scratch = Scratch::new("header-ro");
	let copy = working_copy(&scratch, &every_map());
	let dir = Scratch::new("header-ro-doc");
	let document = dir.join("Household.veritas");
	write_document(&copy, &document, "Mac").unwrap();
	let modified = std::fs::metadata(&document).unwrap().modified().unwrap();
	header(&document);
	assert!(matches!(
		load_document(&document, &scratch.join("wc2")).unwrap(),
		Checked::Valid(_)
	));
	assert_eq!(dir.listing(), ["Household.veritas"]);
	assert_eq!(
		std::fs::metadata(&document).unwrap().modified().unwrap(),
		modified
	);
}

#[test]
fn write_document_never_touches_an_existing_file() {
	let scratch = Scratch::new("no-overwrite");
	let copy = working_copy(&scratch, &every_map());
	let existing = scratch.join("Household.veritas");
	std::fs::write(&existing, b"the user's document").unwrap();
	assert!(matches!(
		write_document(&copy, &existing, "Mac"),
		Err(CoreError::Io(_))
	));
	assert_eq!(std::fs::read(&existing).unwrap(), b"the user's document");
}

#[test]
fn each_save_mints_a_random_generation_and_extends_the_lineage() {
	let scratch = Scratch::new("lineage");
	let mut memory = every_map();
	let mut copy = working_copy(&scratch, &memory);
	let mut generations = copy.header().unwrap().lineage;
	for n in 0..5 {
		edit(&mut copy, &mut memory, n);
		let (_, saved) = save(&mut copy, &scratch, &format!("{n}.veritas"));
		generations.insert(0, saved.generation.clone());
		assert_eq!(saved.lineage, generations, "save {n}");
	}
	let unique: std::collections::BTreeSet<&String> = generations.iter().collect();
	assert_eq!(unique.len(), generations.len(), "generations never repeat");
}

#[test]
fn lineage_tells_descent_from_divergence() {
	let scratch = Scratch::new("relation");
	let mut memory = every_map();
	let mut copy = working_copy(&scratch, &memory);
	let (base_doc, base) = save(&mut copy, &scratch, "base.veritas");

	// Two Macs load the same generation and each save.
	let mut mac_a = loaded(&base_doc, &scratch.join("mac-a")).working_copy;
	let mut mac_b = loaded(&base_doc, &scratch.join("mac-b")).working_copy;
	edit(&mut mac_a, &mut memory, 1);
	let (_, a) = save(&mut mac_a, &scratch, "a.veritas");
	edit(&mut mac_b, &mut memory, 2);
	let (_, b) = save(&mut mac_b, &scratch, "b.veritas");
	edit(&mut mac_a, &mut memory, 3);
	let (_, a2) = save(&mut mac_a, &scratch, "a2.veritas");

	assert_eq!(relation(&a, &a), Relation::Same);
	assert_eq!(relation(&a, &base), Relation::FirstDescends);
	assert_eq!(relation(&base, &a2), Relation::SecondDescends);
	assert_eq!(relation(&a2, &a), Relation::FirstDescends);
	assert_eq!(relation(&a, &b), Relation::Diverged);
	assert_eq!(relation(&a2, &b), Relation::Diverged);
	assert_eq!(a.budget_id, b.budget_id);

	// A working copy refuses to adopt a save that isn't its own.
	assert!(matches!(
		mac_b.record_saved(&a2),
		Err(CoreError::Invalid(_))
	));
}

/// Stands in for `count` saves made on another device.
fn saves_elsewhere(copy: &mut WorkingCopy, count: usize) {
	let now = copy.header().unwrap();
	let mut lineage: Vec<String> = (0..count).map(|_| veritas_store::new_id()).collect();
	lineage.extend(now.lineage.iter().cloned());
	assert!(lineage.len() <= LINEAGE_LEN);
	copy.record_saved(&DocumentHeader {
		generation: lineage[0].clone(),
		lineage,
		..now
	})
	.unwrap();
}

#[test]
fn a_copy_is_behind_until_the_lineage_no_longer_reaches_it() {
	let scratch = Scratch::new("far-behind");
	let mut copy = working_copy(&scratch, &every_map());
	let (_, left_behind) = save(&mut copy, &scratch, "left-behind.veritas");

	saves_elsewhere(&mut copy, 64);
	let (_, sixty_five_later) = save(&mut copy, &scratch, "65-later.veritas");
	assert_eq!(
		relation(&left_behind, &sixty_five_later),
		Relation::SecondDescends
	);

	saves_elsewhere(&mut copy, LINEAGE_LEN - 67);
	let (document, furthest) = save(&mut copy, &scratch, "furthest.veritas");
	assert_eq!(header(&document), furthest);
	assert_eq!(furthest.lineage.len(), LINEAGE_LEN);
	assert_eq!(furthest.lineage.last(), Some(&left_behind.generation));
	assert_eq!(relation(&left_behind, &furthest), Relation::SecondDescends);

	let (_, too_far) = save(&mut copy, &scratch, "too-far.veritas");
	assert_eq!(too_far.lineage.len(), LINEAGE_LEN);
	assert_eq!(relation(&left_behind, &too_far), Relation::Diverged);
}

#[test]
fn a_lineage_longer_than_this_version_writes_still_opens() {
	let scratch = Scratch::new("longer-lineage");
	let mut copy = working_copy(&scratch, &every_map());
	let (document, saved) = save(&mut copy, &scratch, "longer.veritas");
	let mut lineage = saved.lineage;
	lineage.extend((0..LINEAGE_LEN).map(|_| veritas_store::new_id()));
	let conn = Connection::open(&document).unwrap();
	conn.execute(
		"UPDATE document SET lineage = ?1",
		[format!("[\"{}\"]", lineage.join("\",\""))],
	)
	.unwrap();
	conn.close().unwrap();

	let mut longer = loaded(&document, &scratch.join("longer"));
	assert_eq!(longer.header.lineage, lineage);
	let (_, next) = save(&mut longer.working_copy, &scratch, "next.veritas");
	assert_eq!(next.lineage.len(), LINEAGE_LEN);
	assert_eq!(next.lineage[1..], lineage[..LINEAGE_LEN - 1]);
}

#[test]
fn a_copy_keeps_its_generation_and_never_sees_the_others_edits() {
	let scratch = Scratch::new("duplicate");
	let mut memory = every_map();
	let original_data = memory.clone();
	let mut copy = working_copy(&scratch, &memory);
	let (original_doc, original) = save(&mut copy, &scratch, "Household.veritas");

	let duplicate_doc = scratch.join("Household copy.veritas");
	std::fs::copy(&original_doc, &duplicate_doc).unwrap();
	assert_eq!(
		header(&duplicate_doc),
		original,
		"a Finder copy keeps the id and generation"
	);

	let mut dup = loaded(&duplicate_doc, &scratch.join("dup-wc")).working_copy;
	let new_id = dup.mint_budget_id().unwrap();
	assert_ne!(new_id, original.budget_id);
	let mut dup_memory = memory.clone();
	edit(&mut dup, &mut dup_memory, 999);
	let temp = scratch.join("dup.tmp");
	let dup_saved = write_document(&dup, &temp, "Mac").unwrap();
	std::fs::rename(&temp, &duplicate_doc).unwrap();
	dup.record_saved(&dup_saved).unwrap();
	assert_eq!(dup_saved.budget_id, new_id);
	assert!(descends_from(&dup_saved.lineage, &original.generation));

	assert_eq!(header(&original_doc), original);
	let reopened = loaded(&original_doc, &scratch.join("original-wc"));
	assert_same(
		&reopened.data,
		&original_data,
		"the original after the copy's edit",
	);
	assert_eq!(reopened.header.generation, original.generation);
	edit(&mut copy, &mut memory, 1);
	assert_same(
		&loaded(&duplicate_doc, &scratch.join("dup-wc-2")).data,
		&dup_memory,
		"the copy",
	);
}

#[test]
fn a_file_that_isnt_a_complete_veritas_document_is_refused() {
	let scratch = Scratch::new("refusals");
	let copy = working_copy(&scratch, &every_map());
	let good = scratch.join("good.veritas");
	write_document(&copy, &good, "Mac").unwrap();
	let bytes = std::fs::read(&good).unwrap();

	let write = |name: &str, contents: &[u8]| {
		let path = scratch.join(name);
		std::fs::write(&path, contents).unwrap();
		path
	};
	assert_eq!(
		refusal(&write("empty.veritas", b""), &scratch),
		Refusal::NotSqlite
	);
	assert_eq!(
		refusal(&write("zeros.veritas", &vec![0; bytes.len()]), &scratch),
		Refusal::NotSqlite,
		"an evicted placeholder full of zeros"
	);
	assert_eq!(
		refusal(
			&write("text.veritas", &b"not a database ".repeat(20)),
			&scratch
		),
		Refusal::NotSqlite
	);
	let half = write("half.veritas", &bytes[..bytes.len() / 2]);
	assert!(matches!(
		refusal(&half, &scratch),
		Refusal::Truncated { .. }
	));
	assert!(matches!(
		read_document_header(&half).unwrap(),
		Checked::Refused(Refusal::Truncated { .. })
	));

	let foreign = scratch.join("foreign.sqlite");
	Connection::open(&foreign)
		.unwrap()
		.execute_batch("CREATE TABLE t (x); INSERT INTO t VALUES (1);")
		.unwrap();
	assert_eq!(refusal(&foreign, &scratch), Refusal::NotVeritas);

	let mut damaged = bytes.clone();
	let page = usize::from(u16::from_be_bytes([bytes[16], bytes[17]]));
	for byte in &mut damaged[page * 3..page * 3 + 64] {
		*byte ^= 0xA5;
	}
	assert!(matches!(
		refusal(&write("damaged.veritas", &damaged), &scratch),
		Refusal::Damaged(_)
	));

	let tamper = |name: &str, sql: &str| {
		let path = scratch.join(name);
		std::fs::copy(&good, &path).unwrap();
		let conn = Connection::open(&path).unwrap();
		conn.execute_batch(sql).unwrap();
		conn.close().unwrap();
		path
	};
	for (name, sql) in [
		("no-row.veritas", "DELETE FROM document"),
		(
			"bad-generation.veritas",
			"UPDATE document SET generation = 'seven', lineage = '[\"seven\"]'",
		),
		(
			"bad-lineage.veritas",
			"UPDATE document SET lineage = '[\"00000000-0000-4000-8000-000000000000\"]'",
		),
		(
			"empty-lineage.veritas",
			"UPDATE document SET lineage = '[]'",
		),
		("no-schema.veritas", "DROP TABLE schema_migrations"),
	] {
		assert!(
			matches!(
				refusal(&tamper(name, sql), &scratch),
				Refusal::BadDocumentRow(_)
			),
			"{name}"
		);
	}
	for (name, sql) in [
		(
			"trigger.veritas",
			"CREATE TRIGGER planted AFTER INSERT ON transactions BEGIN DELETE FROM accounts; END",
		),
		(
			"view.veritas",
			"CREATE VIEW planted AS SELECT * FROM transactions",
		),
	] {
		assert_eq!(
			refusal(&tamper(name, sql), &scratch),
			Refusal::Altered,
			"{name}"
		);
	}
	let broken_row = tamper(
		"bad-cell.veritas",
		"PRAGMA ignore_check_constraints = ON; UPDATE accounts SET off_budget = 7",
	);
	assert!(matches!(
		refusal(&broken_row, &scratch),
		Refusal::Damaged(_) | Refusal::Unreadable(_)
	));
	let bad_date = tamper(
		"bad-date.veritas",
		"UPDATE transactions SET date = 20261399",
	);
	assert!(matches!(
		refusal(&bad_date, &scratch),
		Refusal::Unreadable(_)
	));
	let dangling = tamper(
		"dangling.veritas",
		"PRAGMA foreign_keys = OFF; DELETE FROM scenarios WHERE id = 'scenario-1'",
	);
	assert!(matches!(refusal(&dangling, &scratch), Refusal::Damaged(_)));

	assert!(matches!(
		load_document(
			&scratch.join("missing.veritas"),
			&scratch.join("wc-missing")
		),
		Err(CoreError::Io(_))
	));
}

#[test]
fn a_document_from_a_newer_veritas_opens_read_only() {
	let scratch = Scratch::new("newer");
	let data = every_map();
	let copy = working_copy(&scratch, &data);
	let document = scratch.join("newer.veritas");
	write_document(&copy, &document, "Mac").unwrap();
	let conn = Connection::open(&document).unwrap();
	conn.execute_batch(
		"INSERT INTO schema_migrations (version, applied_at) VALUES (99, 0);
		 CREATE TABLE future_feature (id TEXT PRIMARY KEY) STRICT;
		 ALTER TABLE accounts ADD COLUMN future_column TEXT;",
	)
	.unwrap();
	conn.close().unwrap();

	assert_eq!(header(&document).schema_version, 99);
	let mut newer = loaded(&document, &scratch.join("newer-wc"));
	assert_eq!(
		newer.working_copy.access(),
		Access::ReadOnly(ReadOnlyReason::NewerVeritasSchema)
	);
	assert_same(&newer.data, &data, "a newer file's known tables");
	assert!(matches!(
		Store::begin(&mut newer.working_copy),
		Err(CoreError::ReadOnly(ReadOnlyReason::NewerVeritasSchema))
	));
	assert!(matches!(
		write_document(&newer.working_copy, &scratch.join("again.veritas"), "Mac"),
		Err(CoreError::ReadOnly(_))
	));
	let version: i64 = Connection::open(scratch.join("newer-wc"))
		.unwrap()
		.query_row("SELECT max(version) FROM schema_migrations", [], |row| {
			row.get(0)
		})
		.unwrap();
	assert_eq!(version, 99, "the working copy wasn't migrated or written");
}
