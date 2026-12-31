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
use veritas_domain::AccountRate;
use veritas_domain::{
	AccountGroup, AccountGroupId, AccountId, AccountIdentity, AccountIdentityRow, AccountKind,
	AccountMeta, AccountMetaRow, BudgetCell, BudgetData, BudgetType, Cadence, Category,
	CategoryEmoji, CategoryEmojiRow, CategoryGroup, CategoryGroupId, CategoryId, CategoryMapping,
	CategoryMeta, CategoryMetaRow, Change, CivilDate, ConditionsOp, CustomReportId,
	CustomReportRow, DashboardPage, DashboardPageId, Goal, GoalId, GoalRemoval, GoalStatus, Hold,
	IncomeDelta, LoanPart, LoanPaymentPart, LoanPaymentPartId, MigrationApplied,
	MigrationAppliedRow, Money, NextDateReset, Note, Payee, PayeeId, PayeeMapping, ReportCard,
	ReportCardId, ReportCardKind, ReportCardRow, Row, RuleId, RuleStage, Scenario, ScenarioChange,
	ScenarioEvent, ScenarioEventId, ScenarioId, ScenarioRow, Schedule, ScheduleId,
	ScheduleJsonPaths, ScheduleJsonPathsRow, ScheduleMeta, ScheduleMetaRow, Setting, SettingKey,
	SplitRole, StoreTransaction, Tag, TagId, TaxTag, Transaction, TransactionId, TransactionMeta,
	TransactionMetaRow, Widget, WidgetId, WidgetOverride, WidgetOverrideRow, YearMonth,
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

/// A column a test leaves out of the comparison: the writer stamps it from the
/// wall clock, so two exports made moments apart can't match on it.
struct Mask {
	table: &'static str,
	column: &'static str,
	rows: Box<dyn Fn(&Value) -> bool>,
	/// The dump orders rows by primary key, so masking a key column can
	/// reorder them. Both dumps are sorted on this column instead.
	sort_by: Option<&'static str>,
}

fn every_row(table: &'static str, column: &'static str) -> Mask {
	Mask {
		table,
		column,
		rows: Box::new(|_| true),
		sort_by: None,
	}
}

fn masked(dump: &[u8], masks: &[Mask]) -> Value {
	let mut dump: Value = serde_json::from_slice(dump).unwrap();
	for mask in masks {
		let rows = dump["tables"][mask.table]["rows"].as_array_mut().unwrap();
		for row in rows.iter_mut().filter(|row| (mask.rows)(row)) {
			row[mask.column] = Value::Null;
		}
		if let Some(column) = mask.sort_by {
			rows.sort_by_key(|row| row[column].to_string());
		}
	}
	dump
}

fn assert_same_masked(replayed: &[u8], today: &[u8], masks: &[Mask], label: &str) {
	let (replayed, today) = (masked(replayed, masks), masked(today, masks));
	if replayed == today {
		return;
	}
	for table in ["metadata", "schema", "tables"] {
		if replayed[table] != today[table] {
			let names: Vec<&String> = replayed[table]
				.as_object()
				.map(|tables| tables.keys().collect())
				.unwrap_or_default();
			let differing: Vec<&&String> = names
				.iter()
				.filter(|name| replayed[table][name.as_str()] != today[table][name.as_str()])
				.collect();
			panic!("{label}: {table} differs, in {differing:?}");
		}
	}
	panic!("{label}: dumps differ");
}

/// Replay's zip against today's zip, whole dump to whole dump (minus `masks`),
/// then against the oracle and Actual where they are installed.
fn assert_replay_matches(lab: &Lab, label: &str, masks: &[Mask], read_back_too: bool) {
	let today = lab.todays_export();
	let replay = lab.replay_export();
	let replayed = canonical_dump_to_vec(&replay).unwrap();
	let todays = canonical_dump_to_vec(&today).unwrap();
	if masks.is_empty() {
		assert_same_dump(&replayed, &todays, label);
	} else {
		assert_same_masked(&replayed, &todays, masks, label);
	}
	if read_back_too {
		assert_same_budget(&lab.data, &read_back(&replay, &lab.scratch), label);
	}
	if let Some(oracle) = oracle_raw_dump(&replay) {
		assert_same_dump(&replayed, &oracle, &format!("{label} against the oracle"));
	}
	if let Some(opened) = actual_opens(&replay) {
		opened.unwrap_or_else(|stderr| panic!("{label}: Actual refused the replay: {stderr}"));
	}
}

fn assert_replay_equals_today(lab: &Lab, label: &str) {
	assert_replay_matches(lab, label, &[], true);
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
	rng.pick(data.transactions.values().filter(|t| !t.tombstone))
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

fn empty_report() -> CustomReportRow {
	CustomReportRow {
		id: CustomReportId::new("empty"),
		name: None,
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
	}
}

/// What the scripted edits start from: rows the fixture is known to have.
struct Anchors {
	a: AccountId,
	b: AccountId,
	to_a: PayeeId,
	to_b: PayeeId,
	cat: CategoryId,
	cat2: CategoryId,
	schedule: Schedule,
}

fn anchors(data: &BudgetData) -> Anchors {
	let mut accounts = data
		.accounts
		.values()
		.filter(|a| !a.tombstone && !a.off_budget && !a.closed);
	let a = accounts.next().unwrap().id.clone();
	let b = accounts.next().unwrap().id.clone();
	let transfer_payee = |account: &AccountId| {
		data.payees
			.values()
			.find(|p| p.transfer_account.as_ref() == Some(account) && !p.tombstone)
			.unwrap()
			.id
			.clone()
	};
	let mut categories = data
		.categories
		.values()
		.filter(|c| !c.tombstone && !c.is_income);
	let cat = categories.next().unwrap().id.clone();
	let cat2 = categories.next().unwrap().id.clone();
	Anchors {
		to_a: transfer_payee(&a),
		to_b: transfer_payee(&b),
		a,
		b,
		cat,
		cat2,
		schedule: data
			.schedules
			.values()
			.find(|s| !s.tombstone && s.next_date.is_some())
			.unwrap()
			.clone(),
	}
}

fn leg(id: &str, account: &AccountId, payee: &PayeeId, other: &str, amount: i64) -> Transaction {
	Transaction {
		id: TransactionId::new(id),
		account: account.clone(),
		payee: Some(payee.clone()),
		transfer: Some(TransactionId::new(other)),
		..scripted_transaction(id, account, amount)
	}
}

fn scripted_transaction(id: &str, account: &AccountId, amount: i64) -> Transaction {
	Transaction {
		id: TransactionId::new(id),
		account: account.clone(),
		date: CivilDate::new(2026, 10, 12).unwrap(),
		amount: Money::from_minor(amount),
		payee: None,
		imported_payee: None,
		category: None,
		notes: None,
		cleared: false,
		reconciled: false,
		split: SplitRole::None,
		transfer: None,
		schedule: None,
		starting_balance: false,
		sort_order: 1_794_100_000_000.0,
		tombstone: false,
		split_error: None,
	}
}

fn month(text: &str) -> YearMonth {
	YearMonth::parse(text).unwrap()
}

/// Transactions of every shape: split parent and children, a transfer pair,
/// one linked to a schedule, a starting balance, and a parent that stops being
/// one (the writer's extra category write).
fn edit_transactions(editor: &mut Editor, tag: &str, at: &Anchors) {
	let id = |name: &str| format!("{tag}-{name}");
	let parent = Transaction {
		split: SplitRole::Parent,
		..scripted_transaction(&id("parent"), &at.a, -3000)
	};
	editor.put(Row::Transaction(parent.clone()));
	for (name, category, amount) in [("kid-1", &at.cat, -1000), ("kid-2", &at.cat2, -2000)] {
		editor.put(Row::Transaction(Transaction {
			split: SplitRole::Child {
				parent: parent.id.clone(),
			},
			category: Some(category.clone()),
			..scripted_transaction(&id(name), &at.a, amount)
		}));
	}
	editor.put(Row::Transaction(leg(
		&id("out"),
		&at.a,
		&at.to_b,
		&id("in"),
		-5000,
	)));
	editor.put(Row::Transaction(leg(
		&id("in"),
		&at.b,
		&at.to_a,
		&id("out"),
		5000,
	)));
	editor.put(Row::Transaction(Transaction {
		schedule: Some(at.schedule.id.clone()),
		category: Some(at.cat.clone()),
		..scripted_transaction(&id("scheduled"), &at.a, -9900)
	}));
	editor.put(Row::Transaction(Transaction {
		starting_balance: true,
		..scripted_transaction(&id("opening"), &at.b, 70_000)
	}));
	let mut ended = parent;
	ended.split = SplitRole::None;
	ended.category = Some(at.cat.clone());
	editor.put(Row::Transaction(ended));
	let mut edited = leg(&id("out"), &at.a, &at.to_b, &id("in"), -5500);
	edited.cleared = true;
	editor.put(Row::Transaction(edited));
}

/// One insert and, where the fixture has a row to change, one update for
/// every table whose writes don't read the clock.
fn edit_every_table(editor: &mut Editor, tag: &str) {
	let at = anchors(editor.data);
	let id = |name: &str| format!("{tag}-{name}");
	edit_transactions(editor, tag, &at);

	let existing_account_group = editor.data.account_groups.values().next().cloned();
	editor.put(Row::AccountGroup(AccountGroup {
		id: AccountGroupId::new(id("account-group")),
		name: "Savings pots".to_owned(),
		sort_order: 900_000.0,
		tombstone: false,
	}));
	if let Some(mut group) = existing_account_group {
		group.name = "Renamed".to_owned();
		editor.put(Row::AccountGroup(group));
	}

	let existing_group = editor
		.data
		.category_groups
		.values()
		.find(|g| !g.tombstone && !g.is_income)
		.cloned()
		.unwrap();
	editor.put(Row::CategoryGroup(CategoryGroup {
		id: CategoryGroupId::new(id("group")),
		name: "Extras".to_owned(),
		is_income: false,
		hidden: false,
		sort_order: 900_001.0,
		tombstone: false,
	}));
	let mut group = existing_group;
	group.hidden = !group.hidden;
	group.name = "Regrouped".to_owned();
	editor.put(Row::CategoryGroup(group));

	let existing_rule = editor.data.rules.values().find(|r| !r.tombstone).cloned();
	let rule = veritas_domain::Rule {
		id: RuleId::new(id("rule")),
		stage: RuleStage::Post,
		conditions_op: ConditionsOp::Or,
		conditions_json: r#"[{"field":"imported_payee","op":"is","value":"x"}]"#.to_owned(),
		actions_json: r#"[{"op":"set","field":"notes","value":"y"}]"#.to_owned(),
		tombstone: false,
	};
	editor.put(Row::Rule(rule.clone()));
	editor.put(Row::Rule(veritas_domain::Rule {
		stage: RuleStage::Pre,
		conditions_op: ConditionsOp::And,
		..rule
	}));
	if let Some(mut rule) = existing_rule {
		rule.stage = RuleStage::Post;
		rule.actions_json = "[]".to_owned();
		editor.put(Row::Rule(rule));
	}

	let existing_tag = editor.data.tags.values().find(|t| !t.tombstone).cloned();
	let tag_row = Tag {
		id: TagId::new(id("tag")),
		name: id("tag-name"),
		color: None,
		description: None,
		hidden: false,
		tombstone: false,
	};
	editor.put(Row::Tag(tag_row.clone()));
	editor.put(Row::Tag(Tag {
		color: Some("#00aa00".to_owned()),
		description: Some("green".to_owned()),
		hidden: true,
		..tag_row
	}));
	if let Some(mut existing) = existing_tag {
		existing.color = Some("#aa0000".to_owned());
		editor.put(Row::Tag(existing));
	}

	let meta = AccountMeta {
		kind: Some(AccountKind::Liability),
		loan_payment: Some(Money::from_minor(120_000)),
		loan_payment_day: Some(5),
		lender: Some("Bank".to_owned()),
		label: Some("mortgage".to_owned()),
		..Default::default()
	};
	editor.put(Row::AccountRate(
		AccountRate::first(at.a.clone(), 4_500_000).into(),
	));
	editor.put(Row::AccountMeta(AccountMetaRow {
		account: at.a.clone(),
		meta: meta.clone(),
	}));
	editor.put(Row::AccountMeta(AccountMetaRow {
		account: at.a.clone(),
		meta: AccountMeta {
			loan_payment: Some(Money::from_minor(130_000)),
			lender: None,
			..meta
		},
	}));

	let transaction_meta = TransactionMeta {
		adjustment: true,
		needs_actual: Some("a rule action".to_owned()),
	};
	editor.put(Row::TransactionMeta(TransactionMetaRow {
		transaction: TransactionId::new(id("in")),
		meta: transaction_meta.clone(),
	}));
	editor.put(Row::TransactionMeta(TransactionMetaRow {
		transaction: TransactionId::new(id("in")),
		meta: TransactionMeta {
			needs_actual: None,
			..transaction_meta
		},
	}));

	let part = LoanPaymentPart {
		id: LoanPaymentPartId::new(id("part")),
		payment: TransactionId::new(id("out")),
		line: TransactionId::new(id("kid-1")),
		part: LoanPart::Interest,
		loan: Some(veritas_domain::AccountId::new("part-loan")),
		computed: None,
		tombstone: false,
	};
	editor.put(Row::LoanPaymentPart(part.clone()));
	editor.put(Row::LoanPaymentPart(LoanPaymentPart {
		part: LoanPart::Escrow,
		..part.clone()
	}));
	editor.put(Row::LoanPaymentPart(LoanPaymentPart {
		id: LoanPaymentPartId::new(id("part-2")),
		part: LoanPart::Fees,
		loan: Some(veritas_domain::AccountId::new("part-loan")),
		tombstone: true,
		..part
	}));

	let meta = ScheduleMeta {
		paused: true,
		display_name: Some("Rent".to_owned()),
		icon: Some("house".to_owned()),
		image: Some(vec![0x89, 0x50, 0]),
		filed_as: Some(veritas_domain::Filing::Scheduled),
	};
	editor.put(Row::ScheduleMeta(ScheduleMetaRow {
		schedule: at.schedule.id.clone(),
		meta: meta.clone(),
	}));
	editor.put(Row::ScheduleMeta(ScheduleMetaRow {
		schedule: at.schedule.id.clone(),
		meta: ScheduleMeta {
			paused: false,
			icon: None,
			..meta
		},
	}));
	let paths = ScheduleJsonPaths {
		payee: Some("$[0].value".to_owned()),
		account: Some("$[1].value".to_owned()),
		amount: None,
		date: Some("$[2].value".to_owned()),
	};
	editor.put(Row::ScheduleJsonPaths(ScheduleJsonPathsRow {
		schedule: at.schedule.id.clone(),
		paths: paths.clone(),
	}));
	editor.put(Row::ScheduleJsonPaths(ScheduleJsonPathsRow {
		schedule: at.schedule.id.clone(),
		paths: ScheduleJsonPaths {
			amount: Some("$[3].value".to_owned()),
			date: None,
			..paths
		},
	}));

	let existing_report = editor
		.data
		.custom_reports
		.values()
		.find(|r| !r.tombstone)
		.cloned();
	let report = CustomReportRow {
		id: CustomReportId::new(id("report")),
		name: Some("Dining".to_owned()),
		start_date: Some("2026-01-01".to_owned()),
		date_static: Some(1),
		mode: Some("total".to_owned()),
		group_by: Some("Category".to_owned()),
		balance_type: Some("Expense".to_owned()),
		show_empty: Some(0),
		show_offbudget: Some(0),
		show_hidden: Some(0),
		show_uncategorized: Some(0),
		graph_type: Some("BarGraph".to_owned()),
		conditions: Some("[]".to_owned()),
		conditions_op: Some("and".to_owned()),
		include_current: Some(0),
		sort_by: Some("desc".to_owned()),
		trim_intervals: Some(0),
		show_trend_lines: Some(0),
		..empty_report()
	};
	editor.put(Row::CustomReport(report.clone()));
	editor.put(Row::CustomReport(CustomReportRow {
		name: Some("Dining out".to_owned()),
		interval: Some("Monthly".to_owned()),
		..report
	}));
	if let Some(mut existing) = existing_report {
		existing.name = Some("Renamed report".to_owned());
		editor.put(Row::CustomReport(existing));
	}

	let existing_page = editor
		.data
		.dashboard_pages
		.values()
		.find(|p| !p.tombstone)
		.cloned();
	let existing_widget = editor.data.widgets.values().find(|w| !w.tombstone).cloned();
	let page = DashboardPage {
		id: DashboardPageId::new(id("page")),
		name: Some("Mine".to_owned()),
		tombstone: false,
		sort_order: 900_000.0,
	};
	editor.put(Row::DashboardPage(page.clone()));
	editor.put(Row::DashboardPage(DashboardPage {
		name: Some("Mine, renamed".to_owned()),
		..page.clone()
	}));
	if let Some(mut existing) = existing_page {
		existing.name = Some("First page".to_owned());
		editor.put(Row::DashboardPage(existing));
	}
	let widget = Widget {
		id: WidgetId::new(id("widget")),
		kind: Some("markdown-card".to_owned()),
		width: Some(4),
		height: Some(2),
		x: Some(0),
		y: Some(0),
		meta: Some("{\"content\":\"hi\"}".to_owned()),
		page: Some(page.id),
		tombstone: false,
	};
	editor.put(Row::Widget(widget.clone()));
	editor.put(Row::Widget(Widget {
		width: Some(6),
		x: Some(2),
		meta: None,
		..widget
	}));
	if let Some(mut existing) = existing_widget {
		existing.y = Some(9);
		editor.put(Row::Widget(existing));
	}

	let event = |name: &str, change| ScenarioEvent {
		id: ScenarioEventId::new(id(name)),
		change,
	};
	let scenario = Scenario {
		id: ScenarioId::new(id("scenario")),
		name: "Raise".to_owned(),
		sort_order: 1.0,
		created_at: 1_794_000_000_000,
		events: vec![
			event(
				"e1",
				ScenarioChange::OneTime {
					date: CivilDate::new(2027, 2, 1).unwrap(),
					account: at.a.clone(),
					category: Some(at.cat.clone()),
					amount: Money::from_minor(-40_000),
				},
			),
			event(
				"e2",
				ScenarioChange::Recurring {
					start: CivilDate::new(2027, 1, 1).unwrap(),
					end_month: Some(month("2027-12")),
					cadence: Cadence::EveryMonths(1),
					account: at.a.clone(),
					category: None,
					amount: Money::from_minor(25_000),
				},
			),
		],
	};
	editor.put(Row::Scenario(ScenarioRow {
		id: scenario.id.clone(),
		scenario: Some(scenario.clone()),
	}));
	let mut changed = scenario;
	changed.name = "Raise and a cut".to_owned();
	changed.events.remove(0);
	changed.events.push(event(
		"e3",
		ScenarioChange::CategoryPercent {
			category: at.cat.clone(),
			percent_bp: 500,
			start_month: month("2027-01"),
			end_month: None,
		},
	));
	changed.events.push(event(
		"e4",
		ScenarioChange::IncomeChange {
			account: at.a.clone(),
			category: None,
			change: IncomeDelta::Percent(300),
			start_month: month("2027-03"),
			end_month: None,
		},
	));
	editor.put(Row::Scenario(ScenarioRow {
		id: changed.id.clone(),
		scenario: Some(changed.clone()),
	}));
	let doomed = ScenarioId::new(id("scenario-gone"));
	editor.put(Row::Scenario(ScenarioRow {
		id: doomed.clone(),
		scenario: Some(Scenario {
			id: doomed.clone(),
			name: "Gone".to_owned(),
			events: vec![event(
				"gone-e1",
				ScenarioChange::CategoryPercent {
					category: at.cat2.clone(),
					percent_bp: -200,
					start_month: month("2027-02"),
					end_month: Some(month("2027-05")),
				},
			)],
			..changed
		}),
	}));
	editor.put(Row::Scenario(ScenarioRow {
		id: doomed,
		scenario: None,
	}));

	editor.put(Row::AccountIdentity(AccountIdentityRow {
		account: at.a.clone(),
		value: Some(AccountIdentity {
			emoji: Some("🏦".to_owned()),
			logo: None,
			image: None,
		}),
	}));
	editor.put(Row::AccountIdentity(AccountIdentityRow {
		account: at.a.clone(),
		value: Some(AccountIdentity {
			emoji: None,
			logo: None,
			image: Some(vec![0x89, 0x50, 0x4e, 0x47]),
		}),
	}));
	editor.put(Row::AccountIdentity(AccountIdentityRow {
		account: at.b.clone(),
		value: Some(AccountIdentity {
			emoji: None,
			logo: Some("a-bank".to_owned()),
			image: None,
		}),
	}));
	editor.put(Row::AccountIdentity(AccountIdentityRow {
		account: at.b.clone(),
		value: None,
	}));

	editor.put(Row::CategoryEmoji(CategoryEmojiRow {
		category: at.cat.clone(),
		value: Some(CategoryEmoji {
			emoji: Some("🍎".to_owned()),
		}),
	}));
	editor.put(Row::CategoryEmoji(CategoryEmojiRow {
		category: at.cat.clone(),
		value: Some(CategoryEmoji {
			emoji: Some("🍐".to_owned()),
		}),
	}));
	editor.put(Row::CategoryEmoji(CategoryEmojiRow {
		category: at.cat2.clone(),
		value: Some(CategoryEmoji { emoji: None }),
	}));
	editor.put(Row::CategoryEmoji(CategoryEmojiRow {
		category: at.cat2,
		value: None,
	}));

	let mut format = editor.data.format.clone();
	format.currency_code = Some("JPY".to_owned());
	format.number_format = Some("comma-dot".to_owned());
	format.hide_fraction = true;
	format.hide_fraction_pref = Some("true".to_owned());
	format.symbol_position = Some("before".to_owned());
	format.symbol_space = Some("false".to_owned());
	editor.put(Row::Format(format));
}

#[test]
fn an_edit_in_every_table_replays_to_todays_export() {
	let mut lab = lab("all-features");
	let before = lab.data.clone();
	lab.edit(|editor| edit_every_table(editor, "every"));
	let kinds: std::collections::HashSet<_> = diff(&before, &lab.data, &lab.log)
		.unwrap()
		.iter()
		.map(std::mem::discriminant)
		.collect();
	assert!(
		kinds.len() >= 17,
		"only {} kinds of row changed",
		kinds.len()
	);
	assert_replay_equals_today(&lab, "an edit in every table");
}

/// Goals, widget overrides and migration records carry a `created_at` or
/// `applied_at` from the writer's clock when they are made. Everything else in
/// the dump must still match.
#[test]
fn goals_overrides_and_migration_records_replay_apart_from_their_clock_stamp() {
	let mut lab = lab("all-features");
	let at = anchors(&lab.data);
	lab.edit(|editor| {
		let goal = Goal {
			id: GoalId::new("g-1"),
			category: at.cat.clone(),
			target: Money::from_minor(100_000),
			target_date: Some(CivilDate::new(2027, 6, 1).unwrap()),
			icon: Some("star".to_owned()),
			color: Some("#ffffff".to_owned()),
			status: GoalStatus::Active,
			reached_month: None,
			closed_month: None,
			released_to: None,
			released: None,
			activity_seen_through: None,
			activity_seen_total: None,
			close_month_dismissed_available: None,
		};
		editor.put(Row::Goal(goal.clone()));
		editor.put(Row::Goal(Goal {
			target: Money::from_minor(150_000),
			status: GoalStatus::Reached,
			reached_month: Some(month("2026-10")),
			activity_seen_through: Some(month("2026-10")),
			activity_seen_total: Some(Money::from_minor(5_000)),
			..goal.clone()
		}));
		editor.put(Row::Goal(Goal {
			id: GoalId::new("g-2"),
			category: at.cat2.clone(),
			..goal
		}));
		editor.put(Row::GoalRemoval(GoalRemoval {
			id: GoalId::new("g-2"),
			goal: None,
		}));

		let widget = WidgetId::new("w-1");
		let over = WidgetOverride {
			widget: widget.clone(),
			native_type: "markdown-card".to_owned(),
			native_meta: "{}".to_owned(),
			fingerprint: "one".to_owned(),
		};
		editor.put(Row::WidgetOverride(WidgetOverrideRow {
			widget: widget.clone(),
			value: Some(over.clone()),
		}));
		editor.put(Row::WidgetOverride(WidgetOverrideRow {
			widget,
			value: Some(WidgetOverride {
				fingerprint: "two".to_owned(),
				..over.clone()
			}),
		}));
		let gone = WidgetId::new("w-2");
		editor.put(Row::WidgetOverride(WidgetOverrideRow {
			widget: gone.clone(),
			value: Some(WidgetOverride {
				widget: gone.clone(),
				..over
			}),
		}));
		editor.put(Row::WidgetOverride(WidgetOverrideRow {
			widget: gone,
			value: None,
		}));

		let card = ReportCard {
			id: ReportCardId::new("c-1"),
			page: DashboardPageId::new("p-1"),
			kind: ReportCardKind::NetProfit,
			x: 4,
			y: -7,
			width: 4,
			height: 4,
			name: Some("Left over".to_owned()),
			period: Some("last-months:6".to_owned()),
			tombstone: false,
		};
		let first = ReportCardId::new("c-1");
		let second = ReportCardId::new("c-2");
		for (id, value) in [
			(&first, Some(card.clone())),
			(
				&first,
				Some(ReportCard {
					tombstone: true,
					..card.clone()
				}),
			),
			(
				&second,
				Some(ReportCard {
					id: second.clone(),
					..card
				}),
			),
			(&second, None),
		] {
			editor.put(Row::ReportCard(ReportCardRow {
				id: id.clone(),
				value,
			}));
		}

		for (year, content) in [
			(2027, Some("first")),
			(2027, Some("second")),
			(2028, Some("gone")),
			(2028, None),
		] {
			editor.put(Row::StatementPacket(veritas_domain::StatementPacketRow {
				year,
				content: content.map(str::to_owned),
			}));
		}
		for (pin, position) in [
			("goal:g-1", Some(0)),
			("goal:g-1", Some(1)),
			("account:a-1", Some(0)),
			("account:a-1", None),
		] {
			editor.put(Row::Pin(veritas_domain::PinRow {
				pin: pin.to_owned(),
				position,
			}));
		}

		let applied = MigrationApplied {
			key: "m-1".to_owned(),
			prior: "before".to_owned(),
		};
		editor.put(Row::MigrationApplied(MigrationAppliedRow {
			key: "m-1".to_owned(),
			value: Some(applied.clone()),
		}));
		editor.put(Row::MigrationApplied(MigrationAppliedRow {
			key: "m-1".to_owned(),
			value: Some(MigrationApplied {
				prior: "after".to_owned(),
				..applied.clone()
			}),
		}));
		editor.put(Row::MigrationApplied(MigrationAppliedRow {
			key: "m-2".to_owned(),
			value: Some(MigrationApplied {
				key: "m-2".to_owned(),
				..applied
			}),
		}));
		editor.put(Row::MigrationApplied(MigrationAppliedRow {
			key: "m-2".to_owned(),
			value: None,
		}));
	});
	let stamps = [
		every_row("veritas_goal", "created_at"),
		every_row("veritas_widget_override", "created_at"),
		every_row("veritas_migration_applied", "applied_at"),
	];
	assert_replay_matches(&lab, "goals, overrides and migrations", &stamps, true);
}

/// Every order a schedule's date can be written in one session. A reset
/// stamps `base_next_date_ts` from the clock, a local write after it copies
/// that stamp, and a schedule's first `schedules_next_date` row gets a random
/// id, so those columns are left out for the schedule.
fn assert_dates_replay(
	label: &str,
	read_back_too: bool,
	edits: impl FnOnce(&mut Editor, &Schedule),
) {
	let mut lab = lab("all-features");
	let schedule = anchors(&lab.data).schedule;
	lab.edit(|editor| edits(editor, &schedule));
	let id = schedule.id.as_str().to_owned();
	let stamps = ["base_next_date_ts", "local_next_date_ts", "id"].map(|column| Mask {
		table: "schedules_next_date",
		column,
		rows: Box::new({
			let id = id.clone();
			move |row| row["schedule_id"] == id.as_str() || row["schedule_id"] == "made-and-reset"
		}),
		sort_by: Some("schedule_id"),
	});
	assert_replay_matches(&lab, label, &stamps, read_back_too);
}

fn local(schedule: &Schedule, day: u32) -> Row {
	Row::Schedule(Schedule {
		next_date: Some(CivilDate::new(2027, 1, day).unwrap()),
		..schedule.clone()
	})
}

fn reset(schedule: &Schedule, day: u32) -> Row {
	Row::NextDateReset(NextDateReset {
		schedule: schedule.id.clone(),
		date: Some(CivilDate::new(2027, 2, day).unwrap()),
	})
}

#[test]
fn a_reset_next_date_replays_with_the_base_pair() {
	assert_dates_replay("reset", true, |editor, schedule| {
		editor.put(reset(schedule, 15))
	});
}

#[test]
fn a_local_date_then_a_reset_replays_both_writes() {
	assert_dates_replay("local then reset", true, |editor, schedule| {
		editor.put(local(schedule, 10));
		editor.put(reset(schedule, 15));
	});
}

#[test]
fn a_reset_then_a_local_date_replays_both_writes() {
	assert_dates_replay("reset then local", true, |editor, schedule| {
		editor.put(reset(schedule, 15));
		editor.put(local(schedule, 10));
	});
}

#[test]
fn local_reset_local_replays_all_three_writes() {
	assert_dates_replay("local, reset, local", true, |editor, schedule| {
		editor.put(local(schedule, 10));
		editor.put(reset(schedule, 15));
		editor.put(local(schedule, 20));
	});
}

/// Made and reset within one millisecond, both stamps are equal and the loader
/// can't tell which date is newer, in today's file as much as in replay's, so
/// this one skips the read-back.
#[test]
fn a_schedule_made_and_reset_in_one_session_replays() {
	assert_dates_replay("made then reset", false, |editor, existing| {
		let made = Schedule {
			id: ScheduleId::new("made-and-reset"),
			name: Some("Made here".to_owned()),
			..existing.clone()
		};
		editor.put(Row::Schedule(made.clone()));
		editor.put(reset(&made, 15));
	});
}

/// A gap, kept executable like the reset one. An insert leaves a NULL column
/// out so the SQL default applies, as Actual's does. Today's file gets the
/// NULL back from the update that follows. State holds only the final NULL, so
/// replay inserts the row once and the default stays.
#[test]
fn a_column_cleared_in_the_session_that_made_its_row_replays_as_the_default() {
	let mut lab = lab("all-features");
	lab.edit(|editor| {
		let report = CustomReportRow {
			id: CustomReportId::new("report-cleared"),
			name: Some("Cleared".to_owned()),
			show_empty: Some(1),
			..empty_report()
		};
		editor.put(Row::CustomReport(report.clone()));
		editor.put(Row::CustomReport(CustomReportRow {
			show_empty: None,
			..report
		}));
	});
	let mask = || Mask {
		table: "custom_reports",
		column: "show_empty",
		rows: Box::new(|row| row["id"] == "report-cleared"),
		sort_by: None,
	};
	let (today, replay) = (lab.todays_export(), lab.replay_export());
	let (today, replay) = (
		canonical_dump_to_vec(&today).unwrap(),
		canonical_dump_to_vec(&replay).unwrap(),
	);
	assert_same_masked(&replay, &today, &[mask()], "cleared column");
	let show_empty = |dump: &[u8]| {
		let dump: Value = serde_json::from_slice(dump).unwrap();
		dump["tables"]["custom_reports"]["rows"]
			.as_array()
			.unwrap()
			.iter()
			.find(|row| row["id"] == "report-cleared")
			.unwrap()["show_empty"]
			.clone()
	};
	assert_eq!(show_empty(&today), Value::Null);
	assert_eq!(show_empty(&replay), Value::from(0));
}
