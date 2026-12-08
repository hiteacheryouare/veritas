//! Importing a CSV into existing or new accounts, with the user's category
//! and account choices (docs/finance/csv-import.md CSV-3 to CSV-12). The
//! providers crate reads and analyzes the file. This module resolves what the
//! user chose against the budget, reviews each target account with the same
//! dedupe as OFX and QIF, and writes everything as one undo step.

use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};

use veritas_domain::{
	AccountId, BudgetData, CategoryGroupId, CategoryId, CivilDate, CoreError, ImportSource,
	NewAccount, NewAccountKind, Row, Setting, SettingKey, Transaction, TransactionId,
};
use veritas_providers::csv_import::{
	self, Analysis, Mapping, Options, SavedMapping, loss, parse_saved, stage, write_saved,
};
use veritas_providers::{
	DuplicateKind, ImportPlan, Loss, LossKind, ProviderId, Review, ReviewContext, RowAction,
	RowStatus, StagedTransactions, match_window_days, normalize_payee, review,
};
use veritas_rules::RuleBook;

use crate::bus::Command;
use crate::import::{CHANGED, Choice, Writer, apply_rows, live_target, pick_actions, warnings};
use crate::snapshot::SnapshotReason;
use crate::undo_name::UndoName;

const OPENING_BALANCES: &str = "Starting Balances";

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum AccountChoice {
	LeaveOut,
	Existing(AccountId),
	Create { name: String, kind: NewAccountKind },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum GroupChoice {
	Existing(CategoryGroupId),
	New(String),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum CategoryChoice {
	Uncategorized,
	Existing(CategoryId),
	Create { name: String, group: GroupChoice },
}

#[derive(Clone, Debug)]
pub struct Spec {
	pub mapping: Mapping,
	pub tag_excluded: bool,
	/// The one account of a file with no account column.
	pub target: Option<AccountId>,
	/// By the order the analysis lists the file's accounts.
	pub accounts: Vec<AccountChoice>,
	/// By the source category's text.
	pub categories: Vec<(String, CategoryChoice)>,
}

/// How many rows carry a source category, by where they go (CSV-7.1.1, CSV-7.4).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct CategoryRows {
	/// Rows going into on-budget accounts, which keep a mapped category.
	pub on_budget: usize,
	/// Rows going into off-budget accounts, which have none (CL17).
	pub off_budget: usize,
}

/// What the account step shows for one source account (CSV-9.5).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct AccountCategories {
	/// Rows that carry a category the user mapped.
	pub categorized: usize,
	/// Of those, rows that go into an off-budget account, so the category is left off.
	pub left_off: usize,
}

pub struct Prepared {
	pub work: BudgetData,
	pub created: Vec<Row>,
	pub analysis: Analysis,
	pub plan: ImportPlan,
	pub staged: StagedTransactions,
	/// Per staged account: where its rows go, or `None` when left out.
	pub targets: Vec<Option<AccountId>>,
	pub category_of: HashMap<String, CategoryId>,
	/// By the source category's text.
	pub category_rows: BTreeMap<String, CategoryRows>,
	/// By source account, as `targets`.
	pub account_categories: Vec<AccountCategories>,
	pub reviews: Vec<Option<Review>>,
	pub losses: Vec<Loss>,
	pub warnings: Vec<String>,
}

fn invalid(text: &str) -> CoreError {
	CoreError::Invalid(text.to_owned())
}

pub fn money_text(data: &BudgetData, minor: i64) -> String {
	let prefs = &data.format;
	let currency = prefs
		.currency_code
		.as_deref()
		.and_then(veritas_domain::currency);
	let (thousands, decimal) = match prefs.number_format.as_deref() {
		Some("dot-comma") => ('.', ','),
		Some("space-comma") => ('\u{a0}', ','),
		Some("apostrophe-dot") => ('\'', '.'),
		_ => (',', '.'),
	};
	let whole_units = minor.unsigned_abs() / 100;
	let cents = minor.unsigned_abs() % 100;
	let digits = whole_units.to_string();
	let mut grouped = String::new();
	for (at, digit) in digits.chars().enumerate() {
		if at > 0 && (digits.len() - at).is_multiple_of(3) {
			grouped.push(thousands);
		}
		grouped.push(digit);
	}
	let places = currency.map_or(2, |c| c.decimal_places);
	let number = if places == 0 && cents == 0 {
		grouped
	} else {
		format!("{grouped}{decimal}{cents:02}")
	};
	let sign = if minor < 0 { "-" } else { "" };
	let Some(currency) = currency.filter(|c| !c.symbol.is_empty()) else {
		return format!("{sign}{number}");
	};
	let first = prefs
		.symbol_position
		.as_deref()
		.map_or(currency.symbol_first, |p| p == "before");
	let spaced = prefs
		.symbol_space
		.as_deref()
		.map_or(currency.symbol_space(), |s| s == "true");
	let gap = if spaced { " " } else { "" };
	if first {
		format!("{sign}{}{gap}{number}", currency.symbol)
	} else {
		format!("{sign}{number}{gap}{}", currency.symbol)
	}
}

fn category_named_for_opening(name: &str) -> bool {
	name.trim().eq_ignore_ascii_case(OPENING_BALANCES)
}

fn live_target_category(data: &BudgetData, id: &CategoryId) -> Result<(), CoreError> {
	let category = data
		.categories
		.get(id)
		.filter(|category| !category.tombstone)
		.ok_or_else(|| CoreError::NotFound {
			entity: "category",
			id: id.to_string(),
		})?;
	if category.hidden || category_named_for_opening(&category.name) {
		return Err(invalid("That category can't be chosen for imported rows."));
	}
	Ok(())
}

/// Reads the file under the spec and resolves the user's choices against `data`.
/// Nothing is written: `work` holds the budget with the new groups,
/// categories and accounts the choices create.
pub fn prepare(
	data: &BudgetData,
	bytes: &[u8],
	file_name: &str,
	spec: &Spec,
	today: CivilDate,
	now_ms: f64,
) -> Result<Prepared, CoreError> {
	let problems = spec.mapping.problems();
	if !problems.is_empty() {
		return Err(invalid("The column mapping isn't complete."));
	}
	let file = csv_import::open(bytes, &spec.mapping)?;
	let analysis = csv_import::analyze(
		&file,
		&spec.mapping,
		&Options {
			today,
			tag_excluded: spec.tag_excluded,
		},
	)?;
	let provider = spec
		.mapping
		.preset
		.map_or(ProviderId::CSV, |preset| preset.provider());
	let money = |minor: i64| money_text(data, minor);

	let mut work = data.clone();
	let mut created: Vec<Row> = Vec::new();
	let mut push = |work: &mut BudgetData, rows: Vec<Row>| {
		apply_rows(work, &rows);
		created.extend(rows);
	};

	let mut targets: Vec<Option<AccountId>> = Vec::new();
	let mut created_accounts = 0usize;
	let mut out_warnings: Vec<String> = Vec::new();
	if analysis.has_accounts {
		for at in 0..analysis.accounts.len() {
			let choice = spec.accounts.get(at).unwrap_or(&AccountChoice::LeaveOut);
			targets.push(match choice {
				AccountChoice::LeaveOut => None,
				AccountChoice::Existing(id) => {
					live_target(&work, id)?;
					Some(id.clone())
				}
				AccountChoice::Create { name, kind } => {
					let (rows, id) = crate::accounts::create_account(
						&work,
						&NewAccount {
							name: name.clone(),
							kind: *kind,
							starting_balance: veritas_domain::Money::ZERO,
							loan: None,
						},
						today,
						now_ms,
					)?;
					push(&mut work, rows);
					created_accounts += 1;
					Some(id)
				}
			});
		}
	} else {
		let target = spec
			.target
			.clone()
			.ok_or_else(|| invalid("Choose the account to import into."))?;
		live_target(&work, &target)?;
		targets.push(Some(target));
	}
	let mut seen_targets: Vec<&AccountId> = Vec::new();
	for target in targets.iter().flatten() {
		if seen_targets.contains(&target) {
			let name = work
				.accounts
				.get(target)
				.map_or(String::new(), |a| a.name.clone());
			let line = format!("Two accounts in the file go into {name}.");
			if !out_warnings.contains(&line) {
				out_warnings.push(line);
			}
		} else {
			seen_targets.push(target);
		}
	}
	for target in seen_targets {
		for line in warnings(&work, target) {
			if !out_warnings.contains(&line) {
				out_warnings.push(line);
			}
		}
	}

	let off_budget = |work: &BudgetData, id: &AccountId| {
		work.accounts
			.get(id)
			.is_some_and(|account| account.off_budget)
	};
	let target_of = |row: &veritas_providers::csv_import::ParsedRow| {
		targets
			.get(row.account.unwrap_or(0))
			.and_then(Option::as_ref)
	};
	let mut category_rows: BTreeMap<String, CategoryRows> = BTreeMap::new();
	for row in analysis.rows() {
		if let (Some(text), Some(target)) = (row.category.as_deref(), target_of(row)) {
			let counts = category_rows.entry(text.to_owned()).or_default();
			if off_budget(&work, target) {
				counts.off_budget += 1;
			} else {
				counts.on_budget += 1;
			}
		}
	}

	let mut new_groups: BTreeMap<String, CategoryGroupId> = BTreeMap::new();
	let mut category_of: HashMap<String, CategoryId> = HashMap::new();
	let mut created_categories = 0usize;
	let mut created_in_group: Vec<(String, Option<String>)> = Vec::new();
	let mut skipped_creates: HashSet<String> = HashSet::new();
	let lines = analysis.category_lines();
	for (text, choice) in &spec.categories {
		if !lines.iter().any(|line| &line.text == text) {
			continue;
		}
		match choice {
			CategoryChoice::Uncategorized => {}
			CategoryChoice::Existing(id) => {
				live_target_category(&work, id)?;
				category_of.insert(text.clone(), id.clone());
			}
			CategoryChoice::Create { name, group } => {
				if category_named_for_opening(name) {
					return Err(invalid("That name is used for opening balances."));
				}
				if category_rows
					.get(text)
					.is_none_or(|rows| rows.on_budget == 0)
				{
					skipped_creates.insert(text.clone());
					continue;
				}
				let (group_id, group_name) = match group {
					GroupChoice::Existing(id) => (id.clone(), None),
					GroupChoice::New(group_name) => {
						let key = group_name.trim().to_lowercase();
						let existing = work
							.category_groups
							.values()
							.find(|group| {
								!group.tombstone
									&& !group.is_income && group.name.trim().to_lowercase() == key
							})
							.map(|group| group.id.clone());
						if let Some(known) = new_groups.get(&key).cloned().or(existing) {
							(known, Some(group_name.trim().to_owned()))
						} else {
							let (rows, id) = crate::categories::create_group(&work, group_name)?;
							push(&mut work, rows);
							new_groups.insert(key, id.clone());
							(id, Some(group_name.trim().to_owned()))
						}
					}
				};
				let (rows, id) = crate::categories::create_category(&work, &group_id, name)?;
				push(&mut work, rows);
				created_categories += 1;
				created_in_group.push((
					text.clone(),
					group_name.or_else(|| {
						work.category_groups
							.get(&group_id)
							.map(|group| group.name.clone())
					}),
				));
				category_of.insert(text.clone(), id);
			}
		}
	}

	let mut account_categories: Vec<AccountCategories> = (0..targets.len().max(1))
		.map(|_| AccountCategories::default())
		.collect();
	for row in analysis.rows() {
		let carries = row
			.category
			.as_deref()
			.is_some_and(|text| category_of.contains_key(text) || skipped_creates.contains(text));
		if !carries {
			continue;
		}
		let at = row.account.unwrap_or(0);
		if let Some(counts) = account_categories.get_mut(at) {
			counts.categorized += 1;
			if target_of(row).is_some_and(|target| off_budget(&work, target)) {
				counts.left_off += 1;
			}
		}
	}

	let assigned = |text: &str| category_of.contains_key(text) || skipped_creates.contains(text);
	let plan = stage::plan(
		&analysis,
		provider,
		file_name,
		spec.mapping.date_format,
		spec.tag_excluded,
		&money,
		&assigned,
	);
	let staged = match &plan.content {
		veritas_providers::PlanContent::Transactions(staged) => staged.clone(),
		veritas_providers::PlanContent::Budget { .. } => {
			return Err(CoreError::Internal("a CSV plan held a budget".to_owned()));
		}
	};
	let staged = &staged;

	let reviews: Vec<Option<Review>> = targets
		.iter()
		.enumerate()
		.map(|(at, target)| {
			target.as_ref().map(|target| {
				review(
					&ReviewContext {
						data: &work,
						target,
						provider,
						today,
					},
					staged,
					at,
				)
			})
		})
		.collect();

	let mut losses = plan.losses.clone();
	let mut push_loss = |line: Loss| {
		if line.count > 0 {
			losses.push(line);
		}
	};
	let kept = [
		LossKind::CategoriesNotImported,
		LossKind::BeforeStartingBalance,
		LossKind::FutureDated,
		LossKind::SharedIds,
	];
	for kind in kept {
		let count: usize = reviews
			.iter()
			.flatten()
			.flat_map(|reviewed| reviewed.losses.iter())
			.filter(|line| line.kind == kind)
			.map(|line| line.count)
			.sum();
		if count == 0 {
			continue;
		}
		let first = reviews
			.iter()
			.flatten()
			.flat_map(|reviewed| reviewed.losses.iter())
			.find(|line| line.kind == kind);
		if let Some(first) = first {
			push_loss(if reviews.iter().flatten().count() == 1 {
				first.clone()
			} else {
				merged(kind, count, first)
			});
		}
	}
	let left_out: usize = staged
		.transactions
		.iter()
		.filter(|row| targets.get(row.account).is_some_and(Option::is_none))
		.count();
	push_loss(loss::account_rows_left_out(left_out));
	push_loss(loss::accounts_created(created_accounts));
	push_loss(loss::categories_created(created_categories));
	let left_off_accounts: BTreeSet<&AccountId> = account_categories
		.iter()
		.zip(&targets)
		.filter(|(counts, _)| counts.left_off > 0)
		.filter_map(|(_, target)| target.as_ref())
		.collect();
	let only_account = match left_off_accounts.iter().collect::<Vec<_>>().as_slice() {
		[only] => work
			.accounts
			.get(**only)
			.map(|account| account.name.as_str()),
		_ => None,
	};
	push_loss(loss::categories_left_off(
		account_categories
			.iter()
			.map(|counts| counts.left_off)
			.sum(),
		only_account,
	));

	let parent_unused = staged
		.transactions
		.iter()
		.filter(|row| {
			let Some(meta) = &row.csv else { return false };
			let Some(parent) = &meta.parent_category else {
				return false;
			};
			let carried = meta.source_category.as_ref().is_some_and(|text| {
				created_in_group.iter().any(|(line, group)| {
					line == text
						&& group
							.as_deref()
							.is_some_and(|name| name.eq_ignore_ascii_case(parent))
				})
			});
			!carried
		})
		.count();
	push_loss(loss::parent_category(parent_unused));

	let mut refund_lines: Vec<(String, usize)> = Vec::new();
	for (text, id) in &category_of {
		let expense = work.category_kind(id) == veritas_domain::CategoryKind::Expense;
		let entering = staged
			.transactions
			.iter()
			.filter(|row| {
				row.amount.minor() > 0
					&& row
						.csv
						.as_ref()
						.and_then(|meta| meta.source_category.as_ref())
						== Some(text) && targets
					.get(row.account)
					.and_then(Option::as_ref)
					.is_some_and(|target| !off_budget(&work, target))
			})
			.count();
		if expense && entering > 0 {
			let name = work
				.categories
				.get(id)
				.map_or(String::new(), |category| category.name.clone());
			refund_lines.push((name, entering));
		}
	}
	refund_lines.sort();
	for (name, entering) in refund_lines {
		push_loss(loss::refunds_reduce_spending(entering, &name));
	}

	Ok(Prepared {
		staged: staged.clone(),
		work,
		created,
		analysis,
		plan,
		targets,
		category_of,
		category_rows,
		account_categories,
		reviews,
		losses,
		warnings: out_warnings,
	})
}

fn merged(kind: LossKind, count: usize, sample: &Loss) -> Loss {
	let message = match kind {
		LossKind::CategoriesNotImported => loss::categories_not_imported(count).message,
		LossKind::FutureDated => format!(
			"{} dated after today.",
			if count == 1 {
				"1 row is".to_owned()
			} else {
				format!("{count} rows are")
			}
		),
		LossKind::SharedIds => format!(
			"{} share an id with another row in this file.",
			if count == 1 {
				"1 row".to_owned()
			} else {
				format!("{count} rows")
			}
		),
		_ => sample.message.clone(),
	};
	Loss::new(kind, count, message)
}

/// The numbers of the plan summary (CSV-12).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Summary {
	pub rows_in_file: usize,
	pub added: usize,
	pub imported_before: usize,
	pub repeated_ids: usize,
	pub matched_left_out: usize,
	pub linked: usize,
	pub not_selected: usize,
	pub not_imported: usize,
	pub money_in: i64,
	pub money_out: i64,
}

impl Summary {
	/// The identity of CSV-12: every row of the file is in exactly one term.
	pub fn terms(&self) -> usize {
		self.added
			+ self.imported_before
			+ self.repeated_ids
			+ self.matched_left_out
			+ self.linked
			+ self.not_selected
			+ self.not_imported
	}
}

pub fn summary(prepared: &Prepared, choices: &[Choice]) -> Result<Summary, CoreError> {
	let reviews: Vec<&Review> = prepared.reviews.iter().flatten().collect();
	let actions = pick_actions(&reviews, choices)?;
	let staged = &prepared.staged;
	let mut out = Summary {
		rows_in_file: prepared.analysis.outcomes.len(),
		..Summary::default()
	};
	let readable = staged.transactions.len();
	let reviewed_rows: usize = reviews.iter().map(|reviewed| reviewed.rows.len()).sum();
	out.not_imported = out.rows_in_file - readable + (readable - reviewed_rows);
	for (reviewed, row_actions) in reviews.iter().zip(&actions) {
		for (row, action) in reviewed.rows.iter().zip(row_actions) {
			match (&row.status, action) {
				(_, RowAction::Add) => {
					out.added += 1;
					let amount = staged
						.transactions
						.get(row.index)
						.map_or(0, |r| r.amount.minor());
					if amount >= 0 {
						out.money_in += amount;
					} else {
						out.money_out -= amount;
					}
				}
				(_, RowAction::Attach) => out.linked += 1,
				(RowStatus::Duplicate(DuplicateKind::RepeatedInFile), _) => out.repeated_ids += 1,
				(RowStatus::Duplicate(_), _) => out.imported_before += 1,
				(RowStatus::Matched { .. }, _) => out.matched_left_out += 1,
				_ => out.not_selected += 1,
			}
		}
	}
	Ok(out)
}

#[derive(Clone, Debug)]
pub struct CsvImport {
	pub bytes: Vec<u8>,
	pub file_name: String,
	pub spec: Spec,
	pub choices: Vec<Choice>,
	pub mark_cleared: bool,
	pub today: CivilDate,
	pub now_ms: f64,
	pub batch: String,
}

impl Command for CsvImport {
	fn plan(&self, data: &BudgetData) -> Result<Vec<Row>, CoreError> {
		let prepared = prepare(
			data,
			&self.bytes,
			&self.file_name,
			&self.spec,
			self.today,
			self.now_ms,
		)?;
		let reviews: Vec<&Review> = prepared.reviews.iter().flatten().collect();
		let actions = pick_actions(&reviews, &self.choices)?;
		let staged = &prepared.staged;
		let provider = prepared.plan.provider;
		let writer = Writer {
			mark_cleared: self.mark_cleared,
			now_ms: self.now_ms + 1.0,
		};
		let book = RuleBook::new(&prepared.work);
		let mut work = prepared.work.clone();
		let mut rows = prepared.created.clone();
		let created_len = rows.len();
		let mut added = 0usize;
		let present: Vec<(usize, &AccountId)> = prepared
			.targets
			.iter()
			.enumerate()
			.filter_map(|(at, target)| target.as_ref().map(|target| (at, target)))
			.collect();
		for ((_, target), (reviewed, row_actions)) in
			present.iter().zip(reviews.iter().zip(&actions))
		{
			for (row, action) in reviewed.rows.iter().zip(row_actions) {
				let staged_row = staged
					.transactions
					.get(row.index)
					.ok_or_else(|| invalid(CHANGED))?;
				let source = ImportSource {
					provider: provider.as_str().to_owned(),
					account: (*target).clone(),
					external_id: staged_row.external_id.clone(),
					fingerprint: Some(row.fingerprint.clone()),
					batch: self.batch.clone(),
				};
				match (action, &row.status) {
					(RowAction::Add, _) => {
						let category = staged_row
							.csv
							.as_ref()
							.and_then(|meta| meta.source_category.as_ref())
							.and_then(|text| prepared.category_of.get(text))
							.filter(|_| !work.accounts.get(*target).is_some_and(|a| a.off_budget))
							.cloned();
						writer.add(
							&mut work, &book, target, category, staged_row, source, added,
							&mut rows,
						)?;
						added += 1;
					}
					(RowAction::Attach, RowStatus::Matched { existing, .. }) => {
						writer.attach(&mut work, existing, staged_row, source, &mut rows)?;
					}
					_ => {}
				}
			}
		}
		if rows.len() == created_len {
			return Err(invalid("Nothing is selected to import."));
		}
		Ok(rows)
	}

	fn snapshot_first(&self) -> Option<SnapshotReason> {
		Some(SnapshotReason::Import)
	}

	fn undo_name(&self, _: &BudgetData) -> Option<UndoName> {
		Some(UndoName::ImportTransactions)
	}
}

/// The saved mappings of the budget. A value that can't be read is an error
/// the caller shows, and it is never overwritten (CSV-6.1).
pub fn saved_mappings(data: &BudgetData) -> Result<Vec<SavedMapping>, CoreError> {
	parse_saved(
		data.settings
			.get(&SettingKey::CsvMappings)
			.map(String::as_str),
	)
	.map_err(|_| invalid("The saved mappings couldn't be read, so they aren't changed."))
}

fn setting_rows(data: &BudgetData, mappings: &[SavedMapping]) -> Vec<Row> {
	let value = write_saved(mappings);
	if data.settings.get(&SettingKey::CsvMappings) == value.as_ref() {
		return Vec::new();
	}
	vec![Row::Setting(Setting {
		key: SettingKey::CsvMappings,
		value,
	})]
}

/// "Save as new" when `replace` is `None`, "Update {name}" when it names a mapping.
pub fn save_mapping(
	data: &BudgetData,
	replace: Option<&str>,
	saved: SavedMapping,
) -> Result<Vec<Row>, CoreError> {
	let mut all = saved_mappings(data)?;
	let name = csv_import::clean_name(&saved.name).map_err(invalid)?;
	let saved = SavedMapping { name, ..saved };
	match replace {
		Some(id) => {
			let slot = all
				.iter_mut()
				.find(|mapping| mapping.id == id)
				.ok_or_else(|| CoreError::NotFound {
					entity: "saved mapping",
					id: id.to_owned(),
				})?;
			*slot = SavedMapping {
				id: id.to_owned(),
				..saved
			};
		}
		None => all.push(saved),
	}
	Ok(setting_rows(data, &all))
}

pub fn delete_mapping(data: &BudgetData, id: &str) -> Result<Vec<Row>, CoreError> {
	let mut all = saved_mappings(data)?;
	let before = all.len();
	all.retain(|mapping| mapping.id != id);
	if all.len() == before {
		return Err(CoreError::NotFound {
			entity: "saved mapping",
			id: id.to_owned(),
		});
	}
	Ok(setting_rows(data, &all))
}

/// One pair of imported rows that look like the two halves of a transfer (CSV-10.2).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TransferPair {
	pub first: TransactionId,
	pub second: TransactionId,
	pub message: Option<String>,
	/// Both rows carry the file's own transfer marker. It orders the list and
	/// is supporting text only (CSV-10.2).
	pub marked: bool,
}

/// A file row's date, signed amount and normalized payee: how a row the file
/// marked as a transfer is found again among the rows it became.
pub type MarkKey = (CivilDate, i64, String);

pub fn marked_rows(analysis: &Analysis) -> BTreeSet<MarkKey> {
	analysis
		.rows()
		.filter(|row| row.marked_transfer)
		.map(|row| {
			(
				row.date,
				row.amount,
				normalize_payee(row.payee.as_deref().unwrap_or_default()),
			)
		})
		.collect()
}

fn batch_rows<'a>(data: &'a BudgetData, batch: &str) -> Vec<&'a Transaction> {
	data.import_sources
		.iter()
		.filter(|(_, source)| source.batch == batch)
		.filter_map(|(id, _)| data.transactions.get(id))
		.filter(|row| {
			crate::transactions::alive(data, row)
				&& row.transfer.is_none()
				&& row.split == veritas_domain::SplitRole::None
		})
		.collect()
}

fn partners(row: &Transaction, rows: &[&Transaction]) -> Vec<TransactionId> {
	rows.iter()
		.filter(|other| {
			other.account != row.account
				&& row.amount.minor() != 0
				&& row.amount.minor().checked_add(other.amount.minor()) == Some(0)
				&& other
					.date
					.naive()
					.signed_duration_since(row.date.naive())
					.num_days()
					.abs() <= match_window_days()
		})
		.map(|other| other.id.clone())
		.collect()
}

/// What linking will change about categories, and nothing it will not (CSV-10.4).
fn link_message(data: &BudgetData, first: &Transaction, second: &Transaction) -> Option<String> {
	let account_of = |row: &Transaction| data.accounts.get(&row.account);
	let off = |row: &Transaction| account_of(row).is_some_and(|account| account.off_budget);
	let name_of = |row: &Transaction| {
		account_of(row).map_or("on-budget account", |account| account.name.as_str())
	};
	match (off(first), off(second)) {
		(true, true) => None,
		(false, false) => match (first.category.is_some(), second.category.is_some()) {
			(true, true) => Some("Linking clears the category on both rows.".to_owned()),
			(true, false) => Some(format!(
				"Linking clears the category on the {} row.",
				name_of(first)
			)),
			(false, true) => Some(format!(
				"Linking clears the category on the {} row.",
				name_of(second)
			)),
			(false, false) => None,
		},
		(first_off, _) => {
			let on_budget = if first_off { second } else { first };
			on_budget.category.is_some().then(|| {
				format!(
					"Linking keeps the category on the {} row.",
					name_of(on_budget)
				)
			})
		}
	}
}

/// Rows of this import that are each other's only partner, by structure and
/// never by any text (CSV-10.2). Pairs the file marked as transfers come
/// first, then oldest first.
pub fn transfer_pairs(
	data: &BudgetData,
	batch: &str,
	marked: &BTreeSet<MarkKey>,
) -> Vec<TransferPair> {
	let rows = batch_rows(data, batch);
	let is_marked = |row: &Transaction| {
		let payee = row
			.payee
			.as_ref()
			.and_then(|id| data.payees.get(id))
			.map_or("", |payee| payee.name.as_str());
		marked.contains(&(row.date, row.amount.minor(), normalize_payee(payee)))
	};
	let mut found: Vec<(&Transaction, &Transaction)> = Vec::new();
	for row in &rows {
		let mine = partners(row, &rows);
		let [other_id] = mine.as_slice() else {
			continue;
		};
		let Some(other) = rows.iter().find(|candidate| &candidate.id == other_id) else {
			continue;
		};
		if partners(other, &rows).as_slice() == [row.id.clone()] && row.id < other.id {
			found.push((row, other));
		}
	}
	found.sort_by(|a, b| {
		let key = |pair: &(&Transaction, &Transaction)| {
			(
				!(is_marked(pair.0) && is_marked(pair.1)),
				pair.0.date,
				pair.0.amount,
				pair.0.id.clone(),
			)
		};
		key(a).cmp(&key(b))
	});
	found
		.into_iter()
		.map(|(first, second)| TransferPair {
			first: first.id.clone(),
			second: second.id.clone(),
			marked: is_marked(first) && is_marked(second),
			message: link_message(data, first, second),
		})
		.collect()
}
