#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! Upgrade to Veritas features through the exported API
//! (docs/finance/migration.md): MIG-7.3's lossless export and undo, and
//! MIG-7.4's Revert after a reopen, on the all-features fixture.

#[path = "support/children.rs"]
mod children;

use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;

use serde_json::Value;
use veritas_ffi::{
	BillFiling, CancelToken, Command, MigrationConfidence, MigrationConversion, MigrationEdits,
	MigrationItem, MigrationRevert, MigrationSelection, Month, PendingAccountType, Session,
};

const TODAY: &str = "2026-11-13";
const NOVEMBER: Month = Month {
	year: 2026,
	month: 11,
};
const GROCERIES: &str = "fc093a41-2d11-4d98-a211-e5db92205f23";

struct Unpark(Thread);

impl Wake for Unpark {
	fn wake(self: Arc<Self>) {
		self.0.unpark();
	}
}

fn block_on<F: Future>(future: F) -> F::Output {
	let waker = Waker::from(Arc::new(Unpark(std::thread::current())));
	let mut context = Context::from_waker(&waker);
	let mut future = pin!(future);
	loop {
		if let Poll::Ready(output) = future.as_mut().poll(&mut context) {
			return output;
		}
		std::thread::park();
	}
}

struct Scratch(PathBuf);

impl Scratch {
	fn new(label: &str) -> Self {
		static NEXT: AtomicUsize = AtomicUsize::new(0);
		let path = Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!(
			"ffi-migration-{label}-{}-{}",
			std::process::id(),
			NEXT.fetch_add(1, Ordering::Relaxed)
		));
		let _ = std::fs::remove_dir_all(&path);
		std::fs::create_dir_all(&path).unwrap();
		Scratch(path)
	}

	fn budget(&self) -> String {
		self.0.join("budget").display().to_string()
	}

	fn join(&self, name: &str) -> String {
		self.0.join(name).display().to_string()
	}
}

impl Drop for Scratch {
	fn drop(&mut self) {
		let _ = std::fs::remove_dir_all(&self.0);
	}
}

fn import(scratch: &Scratch) -> Arc<Session> {
	let fixture =
		Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/all-features.zip");
	let session = block_on(Session::import_actual_zip(
		fixture.display().to_string(),
		scratch.budget(),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	session.budget_month(NOVEMBER, TODAY.to_owned()).unwrap();
	session
}

fn reopen(scratch: &Scratch, session: Arc<Session>) -> Arc<Session> {
	session.close().unwrap();
	let session = children::while_no_child_starts(|| {
		block_on(Session::open(
			scratch.budget(),
			TODAY.to_owned(),
			CancelToken::new(),
		))
		.unwrap()
	});
	session.budget_month(NOVEMBER, TODAY.to_owned()).unwrap();
	session
}

/// Every Actual table of an export, row by row, keyed by primary key.
fn actual_tables(session: &Session, zip: &str) -> BTreeMap<String, BTreeMap<String, Value>> {
	block_on(session.export_actual_zip(
		zip.to_owned(),
		veritas_ffi::ActualExportOptions::default(),
		CancelToken::new(),
	))
	.unwrap();
	let dump: Value = serde_json::from_slice(
		&veritas_actual::canonical_dump_of_actual_tables(Path::new(zip)).unwrap(),
	)
	.unwrap();
	let mut tables = BTreeMap::new();
	for (name, table) in dump["tables"].as_object().unwrap() {
		let keys: Vec<String> = table["primaryKey"]
			.as_array()
			.map(|keys| {
				keys.iter()
					.filter_map(|key| key.as_str().map(str::to_owned))
					.collect()
			})
			.unwrap_or_default();
		let rows = table["rows"]
			.as_array()
			.unwrap()
			.iter()
			.map(|row| {
				let key = if keys.is_empty() {
					row.to_string()
				} else {
					keys.iter()
						.map(|key| row[key].to_string())
						.collect::<Vec<_>>()
						.join("|")
				};
				(key, row.clone())
			})
			.collect();
		tables.insert(name.clone(), rows);
	}
	tables
}

/// (table, row key, changed column) for every difference. A row only in
/// `after` reads as column `+`, only in `before` as `-`.
fn differences(
	before: &BTreeMap<String, BTreeMap<String, Value>>,
	after: &BTreeMap<String, BTreeMap<String, Value>>,
) -> BTreeSet<(String, String, String)> {
	let mut found = BTreeSet::new();
	let names: BTreeSet<&String> = before.keys().chain(after.keys()).collect();
	let empty = BTreeMap::new();
	for name in names {
		let (old, new) = (
			before.get(name).unwrap_or(&empty),
			after.get(name).unwrap_or(&empty),
		);
		let keys: BTreeSet<&String> = old.keys().chain(new.keys()).collect();
		for key in keys {
			match (old.get(key), new.get(key)) {
				(Some(_), None) => {
					found.insert((name.clone(), key.clone(), "-".to_owned()));
				}
				(None, Some(_)) => {
					found.insert((name.clone(), key.clone(), "+".to_owned()));
				}
				(Some(old), Some(new)) => {
					for (column, value) in new.as_object().unwrap() {
						if old.get(column) != Some(value) {
							found.insert((name.clone(), key.clone(), column.clone()));
						}
					}
				}
				(None, None) => {}
			}
		}
	}
	found
}

fn quoted(id: &str) -> String {
	format!("\"{id}\"")
}

#[test]
fn mig_7_3_apply_changes_only_the_allowed_actual_rows_and_undo_puts_them_back() {
	let scratch = Scratch::new("lossless");
	let session = import(&scratch);
	session
		.perform(Command::SetCategoryNote {
			category_id: GROCERIES.to_owned(),
			text: "#goal 500".to_owned(),
		})
		.unwrap();
	let before = actual_tables(&session, &scratch.join("before.zip"));

	let suggestions = session
		.migration_suggestions(TODAY.to_owned(), Vec::new())
		.unwrap();
	let goal_key = format!("goal:{GROCERIES}");
	let goal = suggestions
		.iter()
		.find(|suggestion| suggestion.key == goal_key)
		.expect("the #goal line makes Groceries a goal suggestion");
	assert_eq!(goal.confidence, MigrationConfidence::PreTicked);
	assert_eq!(goal.proposal.target, Some(50_000));
	assert!(goal.target_in_actual);
	assert_eq!(goal.found_in, "The envelope's note in Actual");
	assert_eq!(goal.filing, None);
	let listed: HashMap<String, BillFiling> = session
		.bills(TODAY.to_owned())
		.unwrap()
		.into_iter()
		.map(|bill| (bill.id, bill.filing))
		.collect();
	for suggestion in suggestions
		.iter()
		.filter(|suggestion| suggestion.conversion == MigrationConversion::Bill)
	{
		assert_eq!(
			suggestion.filing.as_ref(),
			listed.get(&suggestion.subject_id),
			"{} is filed as Bills lists it",
			suggestion.key
		);
	}
	let bills: Vec<&str> = suggestions
		.iter()
		.filter(|suggestion| {
			suggestion.conversion == MigrationConversion::Bill
				&& suggestion.confidence == MigrationConfidence::PreTicked
		})
		.map(|suggestion| suggestion.key.as_str())
		.collect();
	let mut items = vec![MigrationItem {
		key: goal_key.clone(),
		edits: MigrationEdits::default(),
	}];
	items.extend(bills.iter().map(|key| MigrationItem {
		key: (*key).to_owned(),
		edits: MigrationEdits::default(),
	}));
	session
		.apply_migration(
			MigrationSelection {
				items,
				consent_show_goals_group: true,
				account_types: Vec::new(),
			},
			TODAY.to_owned(),
		)
		.unwrap();

	assert_eq!(
		session.state().unwrap().undo_name.as_deref(),
		Some("Upgrade to Veritas Features")
	);

	let after = actual_tables(&session, &scratch.join("after.zip"));
	let groceries = quoted(GROCERIES);
	for (table, key, column) in differences(&before, &after) {
		let allowed = match table.as_str() {
			"categories" => {
				key == groceries && (column == "cat_group" || column == "sort_order")
					|| column == "sort_order"
			}
			"category_groups" => column == "+" || column == "hidden",
			_ => false,
		};
		assert!(allowed, "{table} {key} {column} isn't a MIG-2.1 write");
	}
	assert_ne!(
		before["categories"][&groceries]["cat_group"],
		after["categories"][&groceries]["cat_group"]
	);

	session.undo().unwrap();
	let state = session.state().unwrap();
	assert_eq!(state.undo_name.as_deref(), Some("Edit Note"));
	assert_eq!(
		state.redo_name.as_deref(),
		Some("Upgrade to Veritas Features")
	);
	let undone = actual_tables(&session, &scratch.join("undone.zip"));
	for (table, key, column) in differences(&before, &undone) {
		let retired = table == "category_groups"
			&& column == "+"
			&& undone["category_groups"][&key]["tombstone"] == 1;
		assert!(retired, "after undo, {table} {key} {column} differs");
	}
	assert!(
		session.applied_migrations().unwrap().is_empty(),
		"undo removes the records"
	);
}

#[test]
fn mig_7_4_a_goal_reverts_after_a_reopen_from_its_record_alone() {
	let scratch = Scratch::new("revert");
	let session = import(&scratch);
	session
		.perform(Command::SetCategoryNote {
			category_id: GROCERIES.to_owned(),
			text: "#goal 500".to_owned(),
		})
		.unwrap();
	let before = actual_tables(&session, &scratch.join("before.zip"));
	let key = format!("goal:{GROCERIES}");
	session
		.apply_migration(
			MigrationSelection {
				items: vec![MigrationItem {
					key: key.clone(),
					edits: MigrationEdits::default(),
				}],
				consent_show_goals_group: true,
				account_types: Vec::new(),
			},
			TODAY.to_owned(),
		)
		.unwrap();
	let session = reopen(&scratch, session);
	assert!(
		!session.state().unwrap().can_undo,
		"undo lives in memory only"
	);
	let applied = session.applied_migrations().unwrap();
	assert_eq!(
		applied
			.iter()
			.map(|item| item.key.as_str())
			.collect::<Vec<_>>(),
		[key.as_str()]
	);
	match session
		.revert_migration(key.clone(), None, false, TODAY.to_owned())
		.unwrap()
	{
		MigrationRevert::Reverted { notes, .. } => assert!(notes.is_empty()),
		other => panic!("{other:?}"),
	}
	assert_eq!(
		session.state().unwrap().undo_name.as_deref(),
		Some("Revert Upgrade")
	);
	let reverted = actual_tables(&session, &scratch.join("reverted.zip"));
	let groceries = quoted(GROCERIES);
	assert_eq!(
		before["categories"][&groceries]["cat_group"],
		reverted["categories"][&groceries]["cat_group"]
	);
	assert!(session.applied_migrations().unwrap().is_empty());
	assert!(
		session
			.revert_migration(key, None, false, TODAY.to_owned())
			.is_err(),
		"a second Revert finds nothing"
	);
}

#[test]
fn mig_1_8_offering_and_dismissing_leave_no_undo_step() {
	let scratch = Scratch::new("settings");
	let session = import(&scratch);
	session
		.perform(Command::SetCategoryNote {
			category_id: GROCERIES.to_owned(),
			text: "#goal 500".to_owned(),
		})
		.unwrap();
	assert!(
		session.migration_offer_due(TODAY.to_owned()).unwrap(),
		"MIG-1.1: the import made the offer due, and the #goal note gives it something to show"
	);
	let names = |session: &Session| {
		let state = session.state().unwrap();
		(state.undo_name, state.redo_name)
	};
	let edited = (Some("Edit Note".to_owned()), None);
	assert_eq!(names(&session), edited);
	session.mark_migration_offered().unwrap();
	assert_eq!(names(&session), edited, "the offer is no named step");
	assert!(
		!session.migration_offer_due(TODAY.to_owned()).unwrap(),
		"shown once"
	);
	session.undo().unwrap();
	session.redo().unwrap();
	assert!(
		!session.migration_offer_due(TODAY.to_owned()).unwrap(),
		"undo and redo skip the offer"
	);
	let key = format!("goal:{GROCERIES}");
	session.undo().unwrap();
	let undone = (None, Some("Edit Note".to_owned()));
	assert_eq!(names(&session), undone);
	session.set_migration_dismissed(key.clone(), true).unwrap();
	assert_eq!(
		names(&session),
		undone,
		"a dismissal leaves Undo and Redo as they were"
	);
	session.redo().unwrap();
	session.undo().unwrap();
	session.redo().unwrap();
	let dismissed = session
		.migration_suggestions(TODAY.to_owned(), Vec::new())
		.unwrap()
		.into_iter()
		.find(|suggestion| suggestion.key == key)
		.unwrap();
	assert!(dismissed.dismissed, "and the dismissal");
	let session = reopen(&scratch, session);
	assert!(
		!session.migration_offer_due(TODAY.to_owned()).unwrap(),
		"it survives a reopen"
	);
}

/// MIG-7.5 (and MIG-2.3): undo leaves a `zero_budgets` cell the command
/// created with no goal figure, while a cell that existed gets its goal back
/// exactly, as `createGoal` and `retargetGoal` write them.
#[test]
fn mig_7_5_undo_clears_a_created_cells_goal_and_restores_an_existing_one() {
	let scratch = Scratch::new("cells");
	let session = import(&scratch);
	let before = actual_tables(&session, &scratch.join("before.zip"));
	session
		.perform(Command::CreateGoal {
			name: "Boat".to_owned(),
			target: 120_000,
			target_date: None,
			icon: None,
			color: None,
		})
		.unwrap();
	session.undo().unwrap();
	let undone = actual_tables(&session, &scratch.join("undone.zip"));
	let created: Vec<&Value> = undone["zero_budgets"]
		.iter()
		.filter(|(key, _)| !before["zero_budgets"].contains_key(*key))
		.map(|(_, row)| row)
		.collect();
	assert!(!created.is_empty(), "the goal wrote cells of its own");
	for row in created {
		assert_eq!(row["goal"], Value::Null, "{row}");
		assert!(row["long_goal"].is_null() || row["long_goal"] == 0, "{row}");
		assert_eq!(row["amount"], 0, "{row}");
	}
	for (key, row) in &before["zero_budgets"] {
		assert_eq!(
			&undone["zero_budgets"][key], row,
			"an existing cell is as it was"
		);
	}

	session.redo().unwrap();
	let goal = session
		.goals(TODAY.to_owned())
		.unwrap()
		.goals
		.into_iter()
		.find(|goal| goal.name == "Boat")
		.unwrap();
	let created = actual_tables(&session, &scratch.join("created.zip"));
	session
		.perform(Command::RetargetGoal {
			goal_id: goal.id.clone(),
			target: 150_000,
			target_date: None,
		})
		.unwrap();
	session.undo().unwrap();
	let retargeted_back = actual_tables(&session, &scratch.join("retargeted.zip"));
	assert_eq!(
		created["zero_budgets"], retargeted_back["zero_budgets"],
		"undoing a re-target puts every existing cell's goal back"
	);
}

/// MIG-1.1 (#128): a budget made in Veritas has no `migration.offered` row,
/// so it is never offered.
#[test]
fn mig_1_1_a_budget_made_in_veritas_is_never_offered() {
	let scratch = Scratch::new("created");
	let session = block_on(Session::create_budget(
		"Fresh".to_owned(),
		scratch.budget(),
		veritas_ffi::NumberFormat {
			currency: Some("USD".to_owned()),
			style: veritas_ffi::NumberStyle::CommaDot,
			hide_decimals: false,
			symbol_first: None,
			symbol_space: None,
		},
		veritas_ffi::NewBudgetOptions {
			retirement_401k: false,
			hsa: false,
			accounts: Vec::new(),
		},
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	assert!(!session.migration_offer_due(TODAY.to_owned()).unwrap());
}

/// MIG-1.1 (#128): an import writes `0` only when the file has no
/// `migration.offered` row, so a file that comes back carrying `1`, as after
/// a round trip through Actual, isn't offered again.
#[test]
fn mig_1_1_a_file_already_offered_is_not_offered_again_after_a_round_trip() {
	let scratch = Scratch::new("round-trip");
	let session = import(&scratch);
	session
		.perform(Command::SetCategoryNote {
			category_id: GROCERIES.to_owned(),
			text: "#goal 500".to_owned(),
		})
		.unwrap();
	assert!(session.migration_offer_due(TODAY.to_owned()).unwrap());
	session.mark_migration_offered().unwrap();
	let zip = scratch.join("offered.zip");
	block_on(session.export_actual_zip(
		zip.clone(),
		veritas_ffi::ActualExportOptions::default(),
		CancelToken::new(),
	))
	.unwrap();
	session.close().unwrap();

	let again = block_on(Session::import_actual_zip(
		zip,
		scratch.join("again"),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	assert!(
		!again.migration_offer_due(TODAY.to_owned()).unwrap(),
		"the file still says 1, so the import doesn't make it due"
	);
}

/// MIG-1.1 (#128): an import quit before the offer showed, such as
/// mid-tour, leaves `0` on disk, so the next open offers it; once shown,
/// a later open doesn't.
#[test]
fn mig_1_1_an_import_closed_before_the_offer_showed_is_offered_on_the_next_open() {
	let scratch = Scratch::new("quit-mid-tour");
	let session = import(&scratch);
	session
		.perform(Command::SetCategoryNote {
			category_id: GROCERIES.to_owned(),
			text: "#goal 500".to_owned(),
		})
		.unwrap();
	let session = reopen(&scratch, session);
	assert!(
		session.migration_offer_due(TODAY.to_owned()).unwrap(),
		"imported, never shown, something to suggest"
	);
	session.mark_migration_offered().unwrap();
	let session = reopen(&scratch, session);
	assert!(
		!session.migration_offer_due(TODAY.to_owned()).unwrap(),
		"shown before the close"
	);
}

#[test]
fn mig_1_1_a_read_only_budget_never_offers_since_it_cannot_record_the_offer() {
	let scratch = Scratch::new("read-only-offer");
	let session = import(&scratch);
	session
		.perform(Command::SetCategoryNote {
			category_id: GROCERIES.to_owned(),
			text: "#goal 500".to_owned(),
		})
		.unwrap();
	session.close().unwrap();
	rusqlite::Connection::open(Path::new(&scratch.budget()).join("db.sqlite"))
		.unwrap()
		.execute_batch("INSERT INTO schema_migrations (version, applied_at) VALUES (9999, 0);")
		.unwrap();
	let session = children::while_no_child_starts(|| {
		block_on(Session::open(
			scratch.budget(),
			TODAY.to_owned(),
			CancelToken::new(),
		))
		.unwrap()
	});
	session.budget_month(NOVEMBER, TODAY.to_owned()).unwrap();
	assert!(session.state().unwrap().read_only.is_some());
	assert!(
		!session.migration_offer_due(TODAY.to_owned()).unwrap(),
		"due on disk, but read-only, so the sheet would return on every open"
	);
}

/// ST-11.4, ST-11.10: a label pins the side, writes no Actual table, is one
/// undo step, survives a reopen, and choosing it again writes nothing.
#[test]
fn st_11_10_a_label_is_one_undo_step_writes_no_actual_row_and_survives_a_reopen() {
	let scratch = Scratch::new("labels");
	let session = import(&scratch);
	let accounts = session
		.migration_accounts(TODAY.to_owned(), Vec::new())
		.unwrap();
	let on_budget = accounts
		.iter()
		.find(|row| !row.detected.off_budget)
		.expect("an on-budget account")
		.detected
		.clone();
	let off_budget = accounts
		.iter()
		.find(|row| row.detected.off_budget)
		.expect("an off-budget account")
		.detected
		.clone();
	assert_eq!(on_budget.choices.len(), 5);
	assert_eq!(off_budget.choices.len(), 10);
	let before = actual_tables(&session, &scratch.join("before.zip"));

	let wrong_side = off_budget.choices.first().unwrap().code.clone();
	assert!(
		session
			.perform(Command::SetAccountType {
				account_id: on_budget.account_id.clone(),
				label: wrong_side,
			})
			.is_err(),
		"an off-budget label is refused on an on-budget account"
	);
	assert!(
		session
			.perform(Command::SetAccountType {
				account_id: on_budget.account_id.clone(),
				label: "boat".to_owned(),
			})
			.is_err()
	);

	let pick = |code: &str| Command::SetAccountType {
		account_id: on_budget.account_id.clone(),
		label: code.to_owned(),
	};
	session.perform(pick("savings")).unwrap();
	assert_eq!(
		session.state().unwrap().undo_name.as_deref(),
		Some("Set Account Type")
	);
	let shown = session
		.account_type(on_budget.account_id.clone(), TODAY.to_owned())
		.unwrap();
	assert_eq!(shown.headline, "Savings");
	assert_eq!(shown.label.as_deref(), Some("savings"));
	assert_eq!(shown.reason, "Set by you.");
	assert_eq!(
		shown.title, "Cash",
		"the type is Cash, and the label only names it"
	);
	assert_eq!(
		differences(
			&before,
			&actual_tables(&session, &scratch.join("after.zip"))
		),
		BTreeSet::new(),
		"no Actual table changes"
	);

	session.perform(pick("savings")).unwrap();
	session.undo().unwrap();
	let undone = session
		.account_type(on_budget.account_id.clone(), TODAY.to_owned())
		.unwrap();
	assert_eq!(
		undone.label, None,
		"choosing the shown label again added no step, so one undo removes the label"
	);

	session.redo().unwrap();
	let reopened = reopen(&scratch, session);
	let again = reopened
		.account_type(on_budget.account_id.clone(), TODAY.to_owned())
		.unwrap();
	assert_eq!(again.headline, "Savings");

	let pending = vec![PendingAccountType {
		account_id: on_budget.account_id.clone(),
		label: "checking".to_owned(),
	}];
	let rows = reopened
		.migration_accounts(TODAY.to_owned(), pending)
		.unwrap();
	let row = rows
		.iter()
		.find(|row| row.detected.account_id == on_budget.account_id)
		.unwrap();
	assert_eq!(row.chosen.headline, "Checking");
}

fn off_budget_account(session: &Session) -> veritas_ffi::AccountTypeInfo {
	session
		.migration_accounts(TODAY.to_owned(), Vec::new())
		.unwrap()
		.into_iter()
		.map(|row| row.detected)
		.find(|info| info.off_budget)
		.expect("an off-budget account")
}

/// A label that changes the account's type, so the wizard's choice is not a
/// no-op against what is stored.
fn other_type_label(info: &veritas_ffi::AccountTypeInfo) -> &veritas_ffi::AccountLabelChoice {
	info.choices
		.iter()
		.find(|choice| choice.account_type != info.account_type)
		.expect("a label of the other off-budget type")
}

#[test]
fn mig_11_3_an_account_type_chosen_alone_is_stored_by_apply_and_survives_a_reopen() {
	let scratch = Scratch::new("apply-types");
	let session = import(&scratch);
	let account = off_budget_account(&session);
	let choice = other_type_label(&account).clone();
	let pending = vec![PendingAccountType {
		account_id: account.account_id.clone(),
		label: choice.code.clone(),
	}];
	session
		.apply_migration(
			MigrationSelection {
				items: Vec::new(),
				consent_show_goals_group: false,
				account_types: pending,
			},
			TODAY.to_owned(),
		)
		.unwrap();
	assert_eq!(
		session.state().unwrap().undo_name.as_deref(),
		Some("Upgrade to Veritas Features")
	);

	session.undo().unwrap();
	let undone = session
		.account_type(account.account_id.clone(), TODAY.to_owned())
		.unwrap();
	assert_eq!(undone.label, None, "one undo takes the type back");
	assert_eq!(undone.account_type, account.account_type);
	session.redo().unwrap();

	let reopened = reopen(&scratch, session);
	let stored = reopened
		.account_type(account.account_id.clone(), TODAY.to_owned())
		.unwrap();
	assert_eq!(stored.label.as_deref(), Some(choice.code.as_str()));
	assert_eq!(stored.account_type, choice.account_type);
	assert_eq!(stored.reason, "Set by you.");
}

#[test]
fn mig_11_3_account_types_and_suggestions_apply_together_and_both_persist() {
	let scratch = Scratch::new("apply-both");
	let session = import(&scratch);
	session
		.perform(Command::SetCategoryNote {
			category_id: GROCERIES.to_owned(),
			text: "#goal 500".to_owned(),
		})
		.unwrap();
	let account = off_budget_account(&session);
	let choice = other_type_label(&account).clone();
	let pending = vec![PendingAccountType {
		account_id: account.account_id.clone(),
		label: choice.code.clone(),
	}];
	let goal_key = format!("goal:{GROCERIES}");
	session
		.apply_migration(
			MigrationSelection {
				items: vec![MigrationItem {
					key: goal_key.clone(),
					edits: MigrationEdits::default(),
				}],
				consent_show_goals_group: true,
				account_types: pending,
			},
			TODAY.to_owned(),
		)
		.unwrap();

	session.undo().unwrap();
	assert_eq!(
		session
			.account_type(account.account_id.clone(), TODAY.to_owned())
			.unwrap()
			.label,
		None,
		"both come back in one undo step"
	);
	assert!(session.applied_migrations().unwrap().is_empty());
	session.redo().unwrap();

	let reopened = reopen(&scratch, session);
	let stored = reopened
		.account_type(account.account_id.clone(), TODAY.to_owned())
		.unwrap();
	assert_eq!(stored.label.as_deref(), Some(choice.code.as_str()));
	assert_eq!(stored.account_type, choice.account_type);
	assert!(
		reopened
			.applied_migrations()
			.unwrap()
			.iter()
			.any(|applied| applied.key == goal_key),
		"the goal conversion is recorded too"
	);
}

fn reached_in_wrapped(session: &Session, year: i32) -> Vec<String> {
	block_on(session.wrapped(year, TODAY.to_owned(), CancelToken::new()))
		.unwrap()
		.reached_goals
		.into_iter()
		.map(|goal| format!("{} {}-{:02}", goal.name, goal.month.year, goal.month.month))
		.collect()
}

fn goal_request(target: i64) -> veritas_ffi::GoalRequest {
	veritas_ffi::GoalRequest {
		category_id: GROCERIES.to_owned(),
		target,
		target_date: None,
		icon: None,
		color: None,
		write_note_in_actual: false,
		consent_show_goals_group: true,
	}
}

#[test]
fn goal_12_5_turn_into_envelope_leaves_wrapped_and_its_undo_brings_the_goal_back() {
	let scratch = Scratch::new("wrapped-undo");
	let session = import(&scratch);
	session.turn_into_goal(goal_request(100)).unwrap();
	let goal = session
		.goals(TODAY.to_owned())
		.unwrap()
		.goals
		.into_iter()
		.find(|goal| goal.category_id == GROCERIES)
		.expect("the new goal is listed");
	assert_eq!(
		reached_in_wrapped(&session, 2025),
		["Groceries 2025-11"],
		"GOAL-9's scan reached it in the year the envelope first held the target"
	);
	let offer = session
		.envelope_offer(goal.id.clone(), TODAY.to_owned())
		.unwrap();
	assert_eq!(offer.reached_year, Some(2025));

	session
		.turn_into_envelope(goal.id.clone(), None, TODAY.to_owned())
		.unwrap();
	assert!(reached_in_wrapped(&session, 2025).is_empty());

	session.undo().unwrap();
	assert_eq!(
		reached_in_wrapped(&session, 2025),
		["Groceries 2025-11"],
		"undo returns the row with its reached month"
	);
}

#[test]
fn goal_11_3_turning_an_envelope_into_a_goal_writes_only_the_allowed_actual_rows() {
	let scratch = Scratch::new("turn-into-goal");
	let session = import(&scratch);
	let before = actual_tables(&session, &scratch.join("before.zip"));
	session.turn_into_goal(goal_request(100)).unwrap();
	assert_eq!(
		session.state().unwrap().undo_name.as_deref(),
		Some("Turn into Goal")
	);
	let after = actual_tables(&session, &scratch.join("after.zip"));
	for (table, key, column) in differences(&before, &after) {
		let allowed = match table.as_str() {
			"categories" => {
				key == quoted(GROCERIES) && (column == "cat_group" || column == "sort_order")
					|| column == "sort_order"
			}
			"category_groups" => column == "+" || column == "hidden",
			_ => false,
		};
		assert!(allowed, "{table} {key} {column} isn't a GOAL-11.3 write");
	}
	session.undo().unwrap();
	let undone = actual_tables(&session, &scratch.join("undone.zip"));
	for (table, key, column) in differences(&before, &undone) {
		let retired = table == "category_groups"
			&& column == "+"
			&& undone["category_groups"][&key]["tombstone"] == 1;
		assert!(retired, "after undo, {table} {key} {column} differs");
	}
}
