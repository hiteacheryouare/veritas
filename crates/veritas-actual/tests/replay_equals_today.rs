//! D85 test family 3, Phase A only: an export rebuilt by replaying native
//! state onto the imported origin gives the same canonical dump as today's
//! export, which is `VACUUM INTO` of the edited working copy. The dumps are
//! compared whole: Actual's tables, the veritas_* tables and the schema.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod common;

use std::path::{Path, PathBuf};

use common::{Scratch, actual_opens, assert_same_dump, fixture, imported, oracle_raw_dump, unpack};
use serde_json::Value;
use veritas_actual::replay::{diff, export_actual_zip_by_replay};
use veritas_actual::{
	Access, ExportOutcome, Store, canonical_dump_to_vec, export_actual_zip, import_actual_zip,
	load, open_read_only,
};
use veritas_domain::{
	BudgetCell, BudgetData, BudgetType, Category, CategoryId, CategoryMapping, CategoryMeta,
	CategoryMetaRow, Change, CivilDate, Hold, Money, NextDateReset, Note, Payee, PayeeId,
	PayeeMapping, Row, Setting, SettingKey, SplitRole, StoreTransaction, TaxTag, Transaction,
	TransactionId, YearMonth,
};

struct Rng(u64);

impl Rng {
	fn next(&mut self) -> u64 {
		self.0 ^= self.0 << 13;
		self.0 ^= self.0 >> 7;
		self.0 ^= self.0 << 17;
		self.0
	}

	fn below(&mut self, bound: usize) -> usize {
		(self.next() % bound as u64) as usize
	}

	fn pick<T>(&mut self, items: impl Iterator<Item = T> + Clone) -> Option<T> {
		let count = items.clone().count();
		(count > 0).then(|| items.clone().nth(self.below(count)).unwrap())
	}
}

/// An imported fixture, adopted like the app's working copy, with the untouched
/// imported db kept as the origin.
struct Lab {
	scratch: Scratch,
	origin: PathBuf,
	metadata: PathBuf,
	store: Store,
	data: BudgetData,
	log: Vec<Change>,
}

fn lab(name: &str) -> Lab {
	let scratch = Scratch::new(&format!("replay-{name}"));
	let budget = imported(import_actual_zip(&fixture(name), &scratch.join("budget")));
	let origin = scratch.join("origin.sqlite");
	std::fs::copy(&budget.db_path, &origin).unwrap();
	let mut store = Store::open(&budget.db_path, Access::ReadWrite).unwrap();
	store.adopt().unwrap();
	let data = store.load().unwrap().data;
	Lab {
		scratch,
		origin,
		metadata: budget.metadata_path,
		store,
		data,
		log: Vec::new(),
	}
}

impl Lab {
	/// Writes each row to the working copy, as the app does, and to memory,
	/// which is what replay exports.
	fn edit(&mut self, steps: impl FnOnce(&mut Editor)) {
		let mut writer = self.store.writer().unwrap();
		let mut editor = Editor {
			data: &mut self.data,
			log: &mut self.log,
			writer: &mut writer,
		};
		steps(&mut editor);
		writer.commit().unwrap();
	}

	fn todays_export(&self) -> PathBuf {
		let out = self.scratch.join("today.zip");
		match export_actual_zip(&self.store, &self.metadata, &out).unwrap() {
			ExportOutcome::Exported(_) => out,
			refused => panic!("export refused: {refused:?}"),
		}
	}

	fn replay_export(&self) -> PathBuf {
		let out = self.scratch.join("replay.zip");
		export_actual_zip_by_replay(&self.origin, &self.data, &self.log, &self.metadata, &out)
			.unwrap();
		out
	}
}

struct Editor<'a, 'conn> {
	data: &'a mut BudgetData,
	log: &'a mut Vec<Change>,
	writer: &'a mut veritas_actual::Writer<'conn>,
}

impl Editor<'_, '_> {
	fn put(&mut self, row: Row) {
		let change = Change::put(self.data, row);
		self.writer.apply(&change).unwrap();
		change.apply(self.data);
		self.log.push(change);
	}
}

fn read_back(zip: &Path, scratch: &Scratch) -> BudgetData {
	let dir = scratch.join(&format!(
		"read-back-{}",
		zip.file_stem().unwrap().to_string_lossy()
	));
	std::fs::create_dir_all(&dir).unwrap();
	let (db, _) = unpack(zip, &dir);
	load(&open_read_only(&db).unwrap()).unwrap().data
}

fn assert_same_budget(left: &BudgetData, right: &BudgetData, label: &str) {
	let name = |data: &BudgetData| format!("{data:#?}");
	if left != right {
		let (left, right) = (name(left), name(right));
		let line = left
			.lines()
			.zip(right.lines())
			.position(|(a, b)| a != b)
			.unwrap_or(0);
		panic!(
			"{label}: the replayed file reads back differently near line {line}\n  native:   {}\n  replayed: {}",
			left.lines().nth(line).unwrap_or_default(),
			right.lines().nth(line).unwrap_or_default()
		);
	}
}

/// Replay's zip against today's zip, whole dump to whole dump, then against
/// the oracle and Actual where they are installed.
fn assert_replay_equals_today(lab: &Lab, label: &str) {
	let today = lab.todays_export();
	let replay = lab.replay_export();
	let replayed = canonical_dump_to_vec(&replay).unwrap();
	assert_same_dump(&replayed, &canonical_dump_to_vec(&today).unwrap(), label);
	assert_same_budget(&lab.data, &read_back(&replay, &lab.scratch), label);
	if let Some(oracle) = oracle_raw_dump(&replay) {
		assert_same_dump(&replayed, &oracle, &format!("{label} against the oracle"));
	}
	if let Some(opened) = actual_opens(&replay) {
		opened.unwrap_or_else(|stderr| panic!("{label}: Actual refused the replay: {stderr}"));
	}
}

#[test]
fn small_replays_to_todays_export_with_no_edits() {
	assert_replay_equals_today(&lab("small"), "small");
}

#[test]
fn all_features_replays_to_todays_export_with_no_edits() {
	assert_replay_equals_today(&lab("all-features"), "all-features");
}

#[test]
fn perf_100k_replays_to_todays_export_with_no_edits() {
	assert_replay_equals_today(&lab("perf-100k"), "perf-100k");
}

fn plain_transaction(id: String, data: &BudgetData, rng: &mut Rng, step: usize) -> Transaction {
	let account = rng
		.pick(data.accounts.values().filter(|a| !a.tombstone))
		.unwrap();
	let category = rng
		.pick(
			data.categories
				.values()
				.filter(|c| !c.tombstone && !c.is_income),
		)
		.map(|category| category.id.clone());
	let payee = rng
		.pick(
			data.payees
				.values()
				.filter(|p| !p.tombstone && p.transfer_account.is_none()),
		)
		.map(|payee| payee.id.clone());
	Transaction {
		id: TransactionId::new(id),
		account: account.id.clone(),
		date: CivilDate::new(2026, 10, 1 + rng.below(27) as u32).unwrap(),
		amount: Money::from_minor(rng.below(90_000) as i64 - 45_000),
		payee,
		imported_payee: None,
		category,
		notes: (rng.below(2) == 0).then(|| format!("note {step}")),
		cleared: rng.below(2) == 0,
		reconciled: false,
		split: SplitRole::None,
		transfer: None,
		schedule: None,
		starting_balance: false,
		sort_order: 1_794_000_000_000.0 + step as f64,
		tombstone: false,
		split_error: None,
	}
}

fn editable_transaction<'a>(data: &'a BudgetData, rng: &mut Rng) -> Option<&'a Transaction> {
	rng.pick(data.transactions.values().filter(|t| {
		!t.tombstone
			&& t.split == SplitRole::None
			&& t.transfer.is_none()
			&& !t.starting_balance
			&& t.schedule.is_none()
	}))
}

fn month_of(data: &BudgetData, rng: &mut Rng) -> YearMonth {
	rng.pick(data.budget_cells.keys())
		.map(|(month, _)| *month)
		.unwrap_or_else(|| YearMonth::parse("2026-10").unwrap())
}

/// One random edit, written as rows. Only edits whose writes are the same
/// every time: nothing that stamps the wall clock.
fn random_edit(editor: &mut Editor, rng: &mut Rng, tag: &str, step: usize) {
	let id = format!("rp-{tag}-{step}");
	match rng.below(16) {
		0 | 1 => {
			let category = rng
				.pick(
					editor
						.data
						.categories
						.values()
						.filter(|c| !c.tombstone && !c.is_income),
				)
				.unwrap()
				.id
				.clone();
			let month = month_of(editor.data, rng);
			let mut cell = editor
				.data
				.budget_cells
				.get(&(month, category.clone()))
				.cloned()
				.unwrap_or(BudgetCell {
					month,
					category,
					budgeted: Money::ZERO,
					carryover: false,
					goal: None,
					long_goal: false,
				});
			cell.budgeted = Money::from_minor(rng.below(80_000) as i64);
			cell.carryover ^= rng.below(4) == 0;
			editor.put(Row::BudgetCell(cell));
		}
		2 | 3 => {
			let transaction = plain_transaction(id, editor.data, rng, step);
			editor.put(Row::Transaction(transaction));
		}
		4 | 5 => {
			if let Some(existing) = editable_transaction(editor.data, rng) {
				let mut edited = existing.clone();
				match rng.below(5) {
					0 => edited.amount = Money::from_minor(rng.below(50_000) as i64 - 25_000),
					1 => edited.notes = (rng.below(2) == 0).then(|| format!("edited {step}")),
					2 => edited.cleared = !edited.cleared,
					3 => edited.category = None,
					_ => edited.date = CivilDate::new(2026, 9, 1 + rng.below(27) as u32).unwrap(),
				}
				editor.put(Row::Transaction(edited));
			}
		}
		6 => {
			if let Some(existing) = editable_transaction(editor.data, rng) {
				let mut deleted = existing.clone();
				deleted.tombstone = true;
				editor.put(Row::Transaction(deleted));
			}
		}
		7 => {
			let payee_id = PayeeId::new(id);
			editor.put(Row::Payee(Payee {
				id: payee_id.clone(),
				name: format!("Payee {step}"),
				transfer_account: None,
				favorite: rng.below(2) == 0,
				learn_categories: true,
				tombstone: false,
			}));
			editor.put(Row::PayeeMapping(PayeeMapping {
				from: payee_id.clone(),
				to: payee_id,
			}));
		}
		8 => {
			let group = rng
				.pick(
					editor
						.data
						.category_groups
						.values()
						.filter(|g| !g.tombstone && !g.is_income),
				)
				.unwrap()
				.id
				.clone();
			let category_id = CategoryId::new(id);
			editor.put(Row::Category(Category {
				id: category_id.clone(),
				name: format!("Category {step}"),
				group,
				is_income: false,
				hidden: false,
				sort_order: 900_000.0 + step as f64,
				tombstone: false,
			}));
			editor.put(Row::CategoryMapping(CategoryMapping {
				from: category_id.clone(),
				to: category_id,
			}));
		}
		9 => {
			if let Some(existing) =
				rng.pick(editor.data.categories.values().filter(|c| !c.tombstone))
			{
				let mut edited = existing.clone();
				if rng.below(2) == 0 {
					edited.name = format!("Renamed {step}");
				} else {
					edited.hidden = !edited.hidden;
				}
				editor.put(Row::Category(edited));
			}
		}
		10 => {
			if let Some(existing) = rng.pick(
				editor
					.data
					.payees
					.values()
					.filter(|p| !p.tombstone && p.transfer_account.is_none()),
			) {
				let mut edited = existing.clone();
				edited.name = format!("Payee renamed {step}");
				editor.put(Row::Payee(edited));
			}
		}
		11 => {
			if let Some(existing) = rng.pick(editor.data.accounts.values().filter(|a| !a.tombstone))
			{
				let mut edited = existing.clone();
				if rng.below(2) == 0 {
					edited.name = format!("Account {step}");
				} else {
					edited.closed = !edited.closed;
				}
				editor.put(Row::Account(edited));
			}
		}
		12 => {
			let target = rng
				.pick(editor.data.categories.keys())
				.unwrap()
				.as_str()
				.to_owned();
			editor.put(Row::Note(Note {
				id: target,
				text: (rng.below(3) != 0).then(|| format!("a note {step}")),
			}));
			let month = month_of(editor.data, rng);
			editor.put(Row::Hold(Hold {
				month,
				amount: (rng.below(3) != 0).then(|| Money::from_minor(rng.below(9_000) as i64)),
			}));
		}
		13 => {
			if let Some(existing) =
				rng.pick(editor.data.schedules.values().filter(|s| !s.tombstone))
			{
				let mut edited = existing.clone();
				if rng.below(2) == 0 {
					edited.completed = !edited.completed;
				} else {
					edited.next_date =
						Some(CivilDate::new(2027, 1, 1 + rng.below(27) as u32).unwrap());
				}
				editor.put(Row::Schedule(edited));
			}
		}
		14 => {
			let category = rng.pick(editor.data.categories.keys()).unwrap().clone();
			let archived = rng.below(2) == 0;
			editor.put(Row::CategoryMeta(CategoryMetaRow {
				category,
				meta: CategoryMeta {
					kind: None,
					tax_bucket: None,
					archived_on: archived.then(|| CivilDate::new(2026, 10, 9).unwrap()),
				},
			}));
		}
		_ => {
			let tag = format!("rp-tag-{step}");
			editor.put(Row::TaxTag(TaxTag {
				tag: tag.clone(),
				bucket: Some("business_income".to_owned()),
			}));
			if rng.below(2) == 0 {
				editor.put(Row::TaxTag(TaxTag { tag, bucket: None }));
			}
			editor.put(Row::Setting(Setting {
				key: SettingKey::EntityName,
				value: (rng.below(3) != 0).then(|| format!("Household {step}")),
			}));
		}
	}
}

fn assert_random_edits_replay(name: &str, seed: u64, steps: usize) {
	let mut lab = lab(name);
	let mut rng = Rng(0x9E37_79B9_7F4A_7C15 ^ seed.wrapping_mul(0xD1B5_4A32_D192_ED03));
	let before = lab.data.clone();
	lab.edit(|editor| {
		for step in 0..steps {
			random_edit(editor, &mut rng, &format!("{seed}"), step);
		}
	});
	assert!(
		!diff(&before, &lab.data, &lab.log).unwrap().is_empty(),
		"{name} seed {seed}: the edits did nothing"
	);
	assert_replay_equals_today(&lab, &format!("{name} seed {seed}"));
}

#[test]
fn small_replays_to_todays_export_after_random_edits() {
	for seed in 0..12 {
		assert_random_edits_replay("small", seed, 40);
	}
}

#[test]
fn all_features_replays_to_todays_export_after_random_edits() {
	for seed in 0..12 {
		assert_random_edits_replay("all-features", seed, 40);
	}
}

#[test]
fn perf_100k_replays_to_todays_export_after_random_edits() {
	assert_random_edits_replay("perf-100k", 0, 40);
}

#[test]
fn a_reset_next_date_replays_with_the_base_pair() {
	let mut lab = lab("all-features");
	let (schedule, date) = lab
		.data
		.schedules
		.values()
		.find(|s| !s.tombstone && s.next_date.is_some())
		.map(|s| (s.id.clone(), s.next_date.unwrap()))
		.unwrap();
	let moved = CivilDate::new(date.year() + 1, 1, 15).unwrap();
	lab.edit(|editor| {
		editor.put(Row::NextDateReset(NextDateReset {
			schedule: schedule.clone(),
			date: Some(moved),
		}));
	});
	let today = canonical_dump_to_vec(&lab.todays_export()).unwrap();
	let replay = canonical_dump_to_vec(&lab.replay_export()).unwrap();
	let masked = |dump: &[u8]| -> Value {
		let mut dump: Value = serde_json::from_slice(dump).unwrap();
		let rows = dump["tables"]["schedules_next_date"]["rows"]
			.as_array_mut()
			.unwrap();
		for row in rows {
			if row["schedule_id"] == schedule.as_str() {
				assert!(row["base_next_date_ts"].as_i64().unwrap() > 0);
				row["base_next_date_ts"] = Value::Null;
			}
		}
		dump
	};
	assert_eq!(
		masked(&replay),
		masked(&today),
		"a reset date replays differently, apart from its timestamp"
	);
	assert_same_budget(
		&lab.data,
		&read_back(&lab.replay_export(), &lab.scratch),
		"reset",
	);
}

#[test]
fn state_alone_loses_which_next_date_write_was_a_reset() {
	let mut lab = lab("all-features");
	let (schedule, date) = lab
		.data
		.schedules
		.values()
		.find(|s| !s.tombstone && s.next_date.is_some())
		.map(|s| (s.id.clone(), s.next_date.unwrap()))
		.unwrap();
	let origin = lab.data.clone();
	lab.edit(|editor| {
		editor.put(Row::NextDateReset(NextDateReset {
			schedule: schedule.clone(),
			date: Some(CivilDate::new(date.year() + 1, 1, 15).unwrap()),
		}));
	});
	let from_state = diff(&origin, &lab.data, &[]).unwrap();
	let from_log = diff(&origin, &lab.data, &lab.log).unwrap();
	assert!(matches!(from_state.as_slice(), [Change::Schedule(_)]));
	assert!(matches!(from_log.as_slice(), [Change::NextDateReset(_)]));
}

#[test]
fn a_change_replay_cannot_write_is_refused_by_name() {
	let lab = lab("small");
	let mut native = lab.data.clone();
	native.budget_type = BudgetType::Tracking;
	let refused = diff(&lab.data, &native, &[]).unwrap_err();
	assert!(refused.to_string().contains("budget type"), "{refused}");
}
