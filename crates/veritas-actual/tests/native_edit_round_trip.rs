//! D85 Phase B family 2: random edit sequences through a native document.
//! Each edit is one store command on the working copy and one change in
//! memory; the saved, loaded and exported budget holds exactly the edited
//! state, leaves every other Actual table as it was, and (with the oracle)
//! Actual makes the same rows and computes the same budget from the same
//! edits through its own API.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod common;

use std::collections::BTreeSet;
use std::path::Path;

use common::{Scratch, fixture, oracle, unpack};
use proptest::prelude::*;
use proptest::sample::Index;
use proptest::test_runner::{Config, TestRunner};
use serde_json::{Value, json};
use veritas_actual::{
	DocumentExport, DocumentImport, ImportedDocument, canonical_dump_of_actual_tables,
	canonical_dump_to_vec, export_document_to_actual_zip, import_actual_zip_as_document, load,
	open_read_only,
};
use veritas_domain::{
	AccountId, BudgetCell, BudgetData, CategoryId, Change, CivilDate, Money, Note, Row, SplitRole,
	Store, StoreTransaction, Transaction, TransactionId, YearMonth,
};
use veritas_store::{Checked, load_document, write_document};

const EDITED_TABLES: [&str; 3] = ["transactions", "zero_budgets", "notes"];

#[derive(Clone, Debug)]
enum Edit {
	Budget {
		month: u32,
		category: Index,
		amount: i64,
	},
	Add {
		account: Index,
		category: Index,
		day: u32,
		amount: i64,
		notes: Option<String>,
	},
	Delete {
		transaction: Index,
	},
	Note {
		category: Index,
		text: String,
	},
}

fn edit() -> impl Strategy<Value = Edit> {
	prop_oneof![
		(0..12u32, any::<Index>(), -500_000..500_000i64).prop_map(|(month, category, amount)| {
			Edit::Budget {
				month,
				category,
				amount,
			}
		}),
		(
			any::<Index>(),
			any::<Index>(),
			0..300u32,
			-9_999..-1i64,
			proptest::option::of("[A-Za-z0-9 ]{1,20}"),
		)
			.prop_map(|(account, category, day, amount, notes)| Edit::Add {
				account,
				category,
				day,
				amount,
				notes,
			}),
		any::<Index>().prop_map(|transaction| Edit::Delete { transaction }),
		(any::<Index>(), "[A-Za-z0-9 ]{1,40}")
			.prop_map(|(category, text)| Edit::Note { category, text }),
	]
}

/// What an edit may touch: the same choices the Actual side can make through
/// its API without rules, transfers or schedules joining in.
struct Candidates {
	accounts: Vec<AccountId>,
	categories: Vec<CategoryId>,
	deletable: Vec<Transaction>,
}

impl Candidates {
	fn of(data: &BudgetData) -> Candidates {
		let accounts = data
			.accounts
			.values()
			.filter(|account| !account.off_budget && !account.closed && !account.tombstone)
			.map(|account| account.id.clone())
			.collect();
		let categories = data
			.categories
			.values()
			.filter(|category| {
				!category.is_income
					&& !category.hidden
					&& !category.tombstone
					&& !data.category_groups[&category.group].tombstone
			})
			.map(|category| category.id.clone())
			.collect();
		let deletable = data
			.transactions
			.values()
			.filter(|t| {
				t.split == SplitRole::None
					&& t.transfer.is_none()
					&& t.schedule.is_none()
					&& !t.starting_balance
					&& !t.tombstone && t.category.is_some()
			})
			.cloned()
			.collect();
		let candidates = Candidates {
			accounts,
			categories,
			deletable,
		};
		assert!(
			!candidates.accounts.is_empty()
				&& !candidates.categories.is_empty()
				&& !candidates.deletable.is_empty(),
			"all-features no longer has something to edit"
		);
		candidates
	}
}

fn month(offset: u32) -> YearMonth {
	YearMonth::parse("2025-11")
		.unwrap()
		.offset(i32::try_from(offset).unwrap())
		.unwrap()
}

fn day(offset: u32) -> CivilDate {
	CivilDate::new(2026, offset / 30 + 1, offset % 28 + 1).unwrap()
}

/// The edits as rows, in order, and the same edits as `oracle apply` ops.
/// A transaction already deleted earlier in the sequence isn't deleted again.
fn resolve(edits: &[Edit], data: &BudgetData, candidates: &Candidates) -> (Vec<Row>, Value) {
	let mut rows = Vec::new();
	let mut ops = Vec::new();
	let mut deleted = BTreeSet::new();
	let mut cells = data.budget_cells.clone();
	for (n, edit) in edits.iter().enumerate() {
		match edit {
			Edit::Budget {
				month: offset,
				category,
				amount,
			} => {
				let month = month(*offset);
				let category =
					candidates.categories[category.index(candidates.categories.len())].clone();
				let before = cells.get(&(month, category.clone()));
				let cell = BudgetCell {
					month,
					category: category.clone(),
					budgeted: Money::from_minor(*amount),
					carryover: before.is_some_and(|cell| cell.carryover),
					goal: before.and_then(|cell| cell.goal),
					long_goal: before.is_some_and(|cell| cell.long_goal),
				};
				cells.insert((month, category.clone()), cell.clone());
				ops.push(json!({
					"op": "setBudgetAmount",
					"month": month.to_string(),
					"category": category.as_str(),
					"amount": amount,
				}));
				rows.push(Row::BudgetCell(cell));
			}
			Edit::Add {
				account,
				category,
				day: offset,
				amount,
				notes,
			} => {
				let id = format!("veritas-edit-{n}");
				let account = candidates.accounts[account.index(candidates.accounts.len())].clone();
				let category =
					candidates.categories[category.index(candidates.categories.len())].clone();
				let date = day(*offset);
				let mut transaction = json!({
					"id": id,
					"date": date.to_string(),
					"amount": amount,
					"category": category.as_str(),
					"cleared": false,
				});
				if let Some(notes) = notes {
					transaction["notes"] = json!(notes);
				}
				ops.push(json!({
					"op": "addTransactions",
					"account": account.as_str(),
					"transactions": [transaction],
				}));
				rows.push(Row::Transaction(Transaction {
					id: TransactionId::new(&id),
					account,
					date,
					amount: Money::from_minor(*amount),
					payee: None,
					imported_payee: None,
					category: Some(category),
					notes: notes.clone(),
					cleared: false,
					reconciled: false,
					split: SplitRole::None,
					transfer: None,
					schedule: None,
					starting_balance: false,
					sort_order: 1_794_000_000_000.0 + n as f64,
					tombstone: false,
					split_error: None,
				}));
			}
			Edit::Delete { transaction } => {
				let target = &candidates.deletable[transaction.index(candidates.deletable.len())];
				if !deleted.insert(target.id.clone()) {
					continue;
				}
				ops.push(json!({"op": "deleteTransaction", "id": target.id.as_str()}));
				rows.push(Row::Transaction(Transaction {
					tombstone: true,
					..target.clone()
				}));
			}
			Edit::Note { category, text } => {
				let category = &candidates.categories[category.index(candidates.categories.len())];
				ops.push(json!({"op": "setNote", "id": category.as_str(), "note": text}));
				rows.push(Row::Note(Note {
					id: category.as_str().to_owned(),
					text: Some(text.clone()),
				}));
			}
		}
	}
	(rows, json!({"version": 1, "ops": ops}))
}

fn tables(dump: &[u8]) -> serde_json::Map<String, Value> {
	let mut parsed: Value = serde_json::from_slice(dump).unwrap();
	parsed["tables"].as_object_mut().unwrap().clone()
}

/// A table's rows without `sort_order`, which Actual stamps from the clock.
fn rows_without_sort_order(tables: &serde_json::Map<String, Value>, table: &str) -> Vec<Value> {
	let mut rows = tables[table]["rows"].as_array().unwrap().clone();
	for row in &mut rows {
		row.as_object_mut().unwrap().remove("sort_order");
	}
	rows.sort_by_key(|row| row["id"].to_string());
	rows
}

fn actual_computed(zip: &Path) -> Option<Value> {
	let dump = oracle(&["dump".as_ref(), zip.as_os_str()])?;
	let mut parsed: Value = serde_json::from_slice(&dump).unwrap();
	Some(parsed["computed"].take())
}

fn one_case(document: &Path, candidates: &Candidates, edits: &[Edit]) {
	let scratch = Scratch::new("native-edit-case");
	let mut copy = match load_document(document, &scratch.join("wc")).unwrap() {
		Checked::Valid(loaded) => loaded,
		Checked::Refused(refusal) => panic!("{refusal}"),
	};
	let mut memory = copy.data.clone();
	let (rows, ops) = resolve(edits, &memory, candidates);
	for row in rows {
		let change = Change::put(&memory, row);
		let mut tx = copy.working_copy.begin().unwrap();
		tx.apply(&change).unwrap();
		tx.commit().unwrap();
		change.apply(&mut memory);
	}
	assert_eq!(
		copy.working_copy.load().unwrap(),
		memory,
		"the working copy"
	);

	let saved = scratch.join("Edited.veritas");
	write_document(&copy.working_copy, &saved, "Mac").unwrap();
	let reloaded = match load_document(&saved, &scratch.join("reloaded-wc")).unwrap() {
		Checked::Valid(loaded) => loaded,
		Checked::Refused(refusal) => panic!("{refusal}"),
	};
	assert_eq!(reloaded.data, memory, "the saved document");

	let ours = scratch.join("veritas.zip");
	match export_document_to_actual_zip(&reloaded.working_copy, &ours).unwrap() {
		DocumentExport::Exported(_) => {}
		other => panic!("export refused: {other:?}"),
	}
	let read_back = scratch.join("read-back");
	std::fs::create_dir_all(&read_back).unwrap();
	let (db, _) = unpack(&ours, &read_back);
	assert_eq!(
		load(&open_read_only(&db).unwrap()).unwrap().data,
		memory,
		"the Actual reader reads the edited budget back"
	);

	let mut untouched = tables(&canonical_dump_of_actual_tables(&fixture("all-features")).unwrap());
	let mut exported = tables(&canonical_dump_of_actual_tables(&ours).unwrap());
	for table in EDITED_TABLES {
		untouched.remove(table);
		exported.remove(table);
	}
	assert_eq!(exported, untouched, "an edit reached a table it shouldn't");

	let Some(our_budget) = actual_computed(&ours) else {
		return;
	};
	let ops_path = scratch.join("ops.json");
	std::fs::write(&ops_path, serde_json::to_vec(&ops).unwrap()).unwrap();
	let theirs = scratch.join("actual.zip");
	oracle(&[
		"apply".as_ref(),
		fixture("all-features").as_os_str(),
		ops_path.as_os_str(),
		"--out".as_ref(),
		theirs.as_os_str(),
	])
	.unwrap();
	assert_eq!(
		our_budget,
		actual_computed(&theirs).unwrap(),
		"Actual computes a different budget from the same edits: {ops}"
	);
	let (ours, theirs) = (
		tables(&canonical_dump_to_vec(&ours).unwrap()),
		tables(&canonical_dump_to_vec(&theirs).unwrap()),
	);
	for table in EDITED_TABLES {
		assert_eq!(
			rows_without_sort_order(&ours, table),
			rows_without_sort_order(&theirs, table),
			"{table} differs from Actual's after {ops}"
		);
	}
}

#[test]
fn random_edits_survive_a_native_document_and_match_actuals_own_r_io_2() {
	let scratch = Scratch::new("native-edits");
	let base: ImportedDocument = match import_actual_zip_as_document(
		&fixture("all-features"),
		&scratch.join("import-wc"),
		day(0),
	)
	.unwrap()
	{
		DocumentImport::Imported(imported) => *imported,
		DocumentImport::Refused(audit) => panic!("import refused: {audit:?}"),
	};
	let document = scratch.join("Household.veritas");
	write_document(&base.working_copy, &document, "Mac").unwrap();
	let candidates = Candidates::of(&base.data);

	TestRunner::new(Config::with_cases(8))
		.run(&proptest::collection::vec(edit(), 1..6), |edits| {
			one_case(&document, &candidates, &edits);
			Ok(())
		})
		.unwrap();
}
