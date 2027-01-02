//! Importing a CSV into existing or new accounts, with the user's category
//! and account choices (docs/finance/csv-import.md CSV-3 to CSV-12). The
//! providers crate reads and analyzes the file. This module resolves what the
//! user chose against the budget, reviews each target account with the same
//! dedupe as OFX and QIF, and writes everything as one undo step.

use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};

use veritas_domain::{
	AccountId, BudgetData, CancelToken, CategoryGroupId, CategoryId, CivilDate, CoreError,
	ImportSource, Money, NewAccount, NewAccountKind, Row, Setting, SettingKey, Transaction,
	TransactionId,
};
use veritas_providers::csv_import::{
	self, Analysis, Mapping, Options, SavedMapping, loss, parse_saved, stage, write_saved,
};
use veritas_providers::{
	DuplicateKind, ImportPlan, Loss, LossKind, MatchedFrom, PlanContent, ProviderId, Review,
	ReviewContext, ReviewRow, RowAction, RowStatus, StagedTransaction, StagedTransactions,
	normalize_payee, review_together,
};
use veritas_rules::{InterestBook, LinkedRows, RuleBook};

use crate::bill_offers::{self, BillOffer};
use crate::bus::Command;
use crate::import::{
	CHANGED, Choice, Writer, apply_rows, check_answers, is_liability, live_target, pick_actions,
	staged_review, warnings,
};
use crate::interest;
use crate::snapshot::SnapshotReason;
use crate::undo_name::UndoName;
use crate::valuations::{StatementReview, set_statement_value};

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
	/// What a value column says the target account is worth (CSV-4.12).
	pub value: Option<StatementReview>,
	/// The rows that could go toward a bill's date (LN-5.8).
	pub offers: Vec<BillOffer>,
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
		return Err(invalid("That envelope can't be chosen for imported rows."));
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
		return Err(invalid(
			"Finish matching the file's columns before you import.",
		));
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
			let line = format!(
				"Two accounts in the file go into {}",
				veritas_domain::end_with_period(&name)
			);
			if !out_warnings.contains(&line) {
				out_warnings.push(line);
			}
		} else {
			seen_targets.push(target);
		}
	}
	for target in seen_targets {
		for line in warnings(&work, target, today)? {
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
	let line_texts: HashSet<&str> = lines.iter().map(|line| line.text.as_str()).collect();
	for (text, choice) in &spec.categories {
		if !line_texts.contains(text.as_str()) {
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
					return Err(invalid(
						"That name is kept for starting balances, so choose another one.",
					));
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
									&& !group.hidden && !group.is_income
									&& group.name.trim().to_lowercase() == key
							})
							.map(|group| group.id.clone());
						if let Some(known) = new_groups.get(&key).cloned().or(existing) {
							(known, Some(group_name.trim().to_owned()))
						} else {
							let (rows, id) = crate::categories::create_group(&work, group_name)
								.map_err(|error| named_line(text, error))?;
							push(&mut work, rows);
							new_groups.insert(key, id.clone());
							(id, Some(group_name.trim().to_owned()))
						}
					}
				};
				let name_key = name.trim().to_lowercase();
				let present = work
					.categories
					.values()
					.find(|category| {
						!category.tombstone
							&& !category.hidden && category.group == group_id
							&& category.name.trim().to_lowercase() == name_key
					})
					.map(|category| category.id.clone());
				if let Some(present) = present {
					category_of.insert(text.clone(), present);
					continue;
				}
				let (rows, id) = crate::categories::create_category(&work, &group_id, name)
					.map_err(|error| named_line(text, error))?;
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

	let assigned = |text: &str| category_of.contains_key(text) || skipped_creates.contains(text);
	let mut plan = stage::plan(
		&analysis,
		provider,
		file_name,
		spec.mapping.date_format,
		spec.tag_excluded,
		&money,
		&assigned,
	);
	withhold_wrong_side_balance(&mut plan, &analysis, &targets, &work, today, &money)?;
	let staged = match &plan.content {
		veritas_providers::PlanContent::Transactions(staged) => staged.clone(),
		veritas_providers::PlanContent::Budget { .. } => {
			return Err(CoreError::Internal("a CSV plan held a budget".to_owned()));
		}
	};
	let staged = &staged;

	let mut sources_of: BTreeMap<&AccountId, Vec<usize>> = BTreeMap::new();
	for (at, target) in targets.iter().enumerate() {
		if let Some(target) = target {
			sources_of.entry(target).or_default().push(at);
		}
	}
	let mut reviews: Vec<Option<Review>> = targets.iter().map(|_| None).collect();
	for (target, sources) in sources_of {
		let context = ReviewContext {
			data: &work,
			target,
			provider,
			today,
		};
		for (at, review) in sources
			.iter()
			.zip(review_together(&context, staged, &sources))
		{
			reviews[*at] = Some(review);
		}
	}

	let tracked = |target: &AccountId| work.tracked_interest(target).is_some();
	if targets.iter().flatten().any(tracked) {
		let linked = LinkedRows::new(&work);
		let book = InterestBook::new(&linked, today)?;
		let filed = |row: &StagedTransaction| {
			let text = row.csv.as_ref()?.source_category.as_ref()?;
			category_of.get(text)
		};
		for (target, review) in targets.iter().zip(&mut reviews) {
			if let (Some(target), Some(review)) = (target, review) {
				interest::match_interest(&book, target, staged, review, today, filed)?;
			}
		}
	}

	let added = rows_added_by_default(&reviews)?;
	let mut account_categories: Vec<AccountCategories> = (0..targets.len().max(1))
		.map(|_| AccountCategories::default())
		.collect();
	for (at, row) in staged.transactions.iter().enumerate() {
		let carries = row
			.csv
			.as_ref()
			.and_then(|meta| meta.source_category.as_deref())
			.is_some_and(assigned);
		let target = targets.get(row.account).and_then(Option::as_ref);
		if !carries || (target.is_some() && !added.contains(&at)) {
			continue;
		}
		if let Some(counts) = account_categories.get_mut(row.account) {
			counts.categorized += 1;
			if target.is_some_and(|target| off_budget(&work, target)) {
				counts.left_off += 1;
			}
		}
	}
	let mut losses = plan.losses.clone();
	recount_file_losses(&mut losses, staged, &added, spec.tag_excluded, &money);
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
		let contributing = reviews
			.iter()
			.flatten()
			.filter(|reviewed| reviewed.losses.iter().any(|line| line.kind == kind))
			.count();
		if let Some(first) = first {
			push_loss(if contributing == 1 {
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
	let mut left_off_by_account: BTreeMap<&AccountId, usize> = BTreeMap::new();
	for (at, row) in staged.transactions.iter().enumerate() {
		let Some(text) = row
			.csv
			.as_ref()
			.and_then(|meta| meta.source_category.as_deref())
		else {
			continue;
		};
		if !added.contains(&at) || !assigned(text) {
			continue;
		}
		if let Some(target) = targets.get(row.account).and_then(Option::as_ref)
			&& off_budget(&work, target)
		{
			*left_off_by_account.entry(target).or_default() += 1;
		}
	}
	let only_account = match left_off_by_account.keys().collect::<Vec<_>>().as_slice() {
		[only] => work
			.accounts
			.get(**only)
			.map(|account| account.name.as_str()),
		_ => None,
	};
	push_loss(loss::categories_left_off(
		left_off_by_account.values().sum(),
		only_account,
	));

	let parent_unused = staged
		.transactions
		.iter()
		.enumerate()
		.filter(|(at, _)| added.contains(at))
		.filter(|(_, row)| {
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
			.enumerate()
			.filter(|(at, row)| {
				added.contains(at)
					&& row.amount.minor() > 0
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

	let value = match targets.first() {
		Some(Some(target)) if analysis.value.is_some() => {
			staged_review(&work, staged, 0, target, today)?
		}
		_ => None,
	};
	let mut offers = Vec::new();
	let reviewed: Vec<(&AccountId, &Review)> = targets
		.iter()
		.zip(&reviews)
		.filter_map(|(target, review)| target.as_ref().zip(review.as_ref()))
		.collect();
	let with_rows;
	let known = if reviewed.len() > 1 {
		with_rows = bill_offers::with_file_rows(&work, staged, &reviewed)?;
		&with_rows
	} else {
		&work
	};
	let linked = LinkedRows::new(known);
	for (target, review) in &reviewed {
		offers.extend(bill_offers::offers(&linked, staged, review, target, today)?);
	}
	Ok(Prepared {
		value,
		offers,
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

impl Prepared {
	/// `None` while any row has no target account to compare against.
	pub fn already_imported(&self) -> Option<&'static str> {
		let reviews: Option<Vec<&Review>> = self.reviews.iter().map(Option::as_ref).collect();
		crate::import::already_imported(
			reviews?
				.into_iter()
				.flat_map(|review| &review.rows)
				.map(|row| &row.status),
			self.value.as_ref(),
		)
	}
}

/// The rows the review adds when the user changes nothing (IMP-6.4), by their
/// index in the plan. A row skipped as imported before, left out as a match or
/// held back is not one of them (CSV-7.4, CSV-12).
fn rows_added_by_default(reviews: &[Option<Review>]) -> Result<HashSet<usize>, CoreError> {
	let reviewed: Vec<&Review> = reviews.iter().flatten().collect();
	let actions = pick_actions(&reviewed, &[])?;
	Ok(reviewed
		.iter()
		.zip(&actions)
		.flat_map(|(review, actions)| review.rows.iter().zip(actions))
		.filter(|(row, action)| row.status.adds(**action))
		.map(|(row, _)| row.index)
		.collect())
}

/// CSV-4.8, CSV-D7: a positive statement balance is not offered for a
/// liability, which Veritas stores negative.
fn withhold_wrong_side_balance(
	plan: &mut ImportPlan,
	analysis: &Analysis,
	targets: &[Option<AccountId>],
	work: &BudgetData,
	today: CivilDate,
	money: &dyn Fn(i64) -> String,
) -> Result<(), CoreError> {
	let (false, [Some(target)]) = (analysis.has_accounts, targets) else {
		return Ok(());
	};
	let PlanContent::Transactions(staged) = &mut plan.content else {
		return Ok(());
	};
	let Some(account) = staged.accounts.first_mut() else {
		return Ok(());
	};
	let Some(offered) = account
		.ledger_balance
		.as_ref()
		.map(|balance| balance.amount.minor())
		.filter(|minor| *minor > 0)
	else {
		return Ok(());
	};
	if !is_liability(work, target, today)? {
		return Ok(());
	}
	account.ledger_balance = None;
	let name = work
		.accounts
		.get(target)
		.map_or("", |account| account.name.as_str());
	let after_file_lines = plan
		.losses
		.iter()
		.rposition(|line| {
			matches!(
				line.kind,
				LossKind::Unreadable
					| LossKind::DateFormatMismatch
					| LossKind::ChooseDecimalMark
					| LossKind::PendingLeftOut
					| LossKind::TagsChanged
					| LossKind::TagsDropped
					| LossKind::ColumnsNotImported
					| LossKind::BalanceDisagrees
			)
		})
		.map_or(0, |at| at + 1);
	plan.losses.insert(
		after_file_lines,
		loss::balance_wrong_side(&money(offered), name),
	);
	Ok(())
}

fn named_line(text: &str, error: CoreError) -> CoreError {
	match error {
		CoreError::Invalid(message) => CoreError::Invalid(format!("{text}: {message}")),
		other => other,
	}
}

/// CL1, CL2, CL5, CL6, CL8, CL11, CL18 and CL19 are counted from the file, so they are
/// counted again over the rows that will be added.
fn recount_file_losses(
	losses: &mut Vec<Loss>,
	staged: &StagedTransactions,
	added: &HashSet<usize>,
	tag_excluded: bool,
	money: &dyn Fn(i64) -> String,
) {
	let live = |pick: fn(&veritas_providers::CsvRowMeta) -> bool| {
		staged
			.transactions
			.iter()
			.enumerate()
			.filter(|(at, _)| added.contains(at))
			.filter(|(_, row)| row.csv.as_ref().is_some_and(pick))
			.map(|(_, row)| row.amount.minor())
			.collect::<Vec<i64>>()
	};
	let excluded = live(|meta| meta.excluded);
	let going_out: i64 = excluded.iter().filter(|amount| **amount < 0).sum();
	let recurring = live(|meta| meta.recurring).len();
	let marked = live(|meta| meta.marked_transfer).len();
	let starting_balances = live(|meta| meta.starting_balance).len();
	let split_parts = live(|meta| meta.split_part).len();
	let owners = live(|meta| meta.owner).len();
	let tags = |pick: fn(&veritas_providers::CsvRowMeta) -> usize| -> usize {
		staged
			.transactions
			.iter()
			.enumerate()
			.filter(|(at, _)| added.contains(at))
			.filter_map(|(_, row)| row.csv.as_ref())
			.map(pick)
			.sum()
	};
	let tags_changed = tags(|meta| meta.tags_changed);
	let tags_dropped = tags(|meta| meta.tags_dropped);
	for line in losses.iter_mut() {
		match line.kind {
			LossKind::ExcludedMarked => {
				*line = loss::excluded(
					excluded.len(),
					(going_out < 0).then(|| money(-going_out)).as_deref(),
					tag_excluded,
				);
			}
			LossKind::TagsChanged => *line = loss::tags_changed(tags_changed),
			LossKind::TagsDropped => *line = loss::tags_dropped(tags_dropped),
			LossKind::OwnerNotKept => *line = loss::owner(owners),
			LossKind::RecurringMarked => *line = loss::recurring(recurring),
			LossKind::MarkedTransfers => *line = loss::marked_transfers(marked),
			LossKind::StartingBalanceRows => {
				*line = loss::starting_balance_rows(starting_balances);
			}
			LossKind::SplitPartRows => *line = loss::split_part_rows(split_parts),
			_ => {}
		}
	}
	losses.retain(|line| line.count > 0);
}

fn merged(kind: LossKind, count: usize, sample: &Loss) -> Loss {
	let message = match kind {
		LossKind::BeforeStartingBalance => format!(
			"{} dated before {} account's starting balance, which may already include {}, so {} selected.",
			if count == 1 {
				"1 row is".to_owned()
			} else {
				format!("{count} rows are")
			},
			if count == 1 { "its" } else { "their" },
			if count == 1 { "it" } else { "them" },
			if count == 1 {
				"it isn't"
			} else {
				"they aren't"
			}
		),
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
	/// Left out for matching a row the person entered.
	pub matched_left_out: usize,
	/// Left out for matching a row an earlier file brought in.
	pub imported_left_out: usize,
	pub linked: usize,
	/// How many of `linked` are to a row an earlier file brought in.
	pub linked_to_imported: usize,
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
			+ self.imported_left_out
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
			let is_imported = matches!(
				row.status,
				RowStatus::Matched {
					from: MatchedFrom::Imported { .. },
					..
				}
			);
			match (&row.status, action) {
				(status, action) if status.adds(*action) => {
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
				(_, RowAction::Attach | RowAction::AsInterest) => {
					out.linked += 1;
					out.linked_to_imported += usize::from(is_imported);
				}
				(RowStatus::Duplicate(DuplicateKind::RepeatedInFile), _) => out.repeated_ids += 1,
				(RowStatus::Duplicate(_), _) => out.imported_before += 1,
				(RowStatus::Matched { .. }, _) if is_imported => out.imported_left_out += 1,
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
	/// The value column's value as the user left it in the review (CSV-4.12).
	pub value: Option<(CivilDate, Money)>,
	/// Stops the import, and hears how many of its rows are done.
	pub cancel: CancelToken,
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
		check_answers(&reviews, &self.choices)?;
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
		let toward = bill_offers::chosen(&prepared.offers, &self.choices)?;
		let mut closing = bill_offers::Closing::new(&toward);
		let present: Vec<(usize, &AccountId)> = prepared
			.targets
			.iter()
			.enumerate()
			.filter_map(|(at, target)| target.as_ref().map(|target| (at, target)))
			.collect();
		let mut picked = Vec::new();
		let mut added = 0usize;
		for ((_, target), (reviewed, row_actions)) in
			present.iter().zip(reviews.iter().zip(&actions))
		{
			for (row, action) in reviewed.rows.iter().zip(row_actions) {
				picked.push((*target, row, action, added));
				added += usize::from(row.status.adds(*action));
			}
		}
		let amount = |row: &ReviewRow| staged.transactions.get(row.index).map(|row| row.amount);
		let paying: Vec<(&AccountId, Option<Money>)> = picked
			.iter()
			.filter(|(_, row, ..)| toward.contains_key(&row.index))
			.map(|(target, row, ..)| {
				(
					*target,
					amount(row).and_then(|paid| paid.checked_neg().ok()),
				)
			})
			.collect();
		// What the person put toward a bill goes ahead of the rows its rule
		// links, oldest first, and after what the file says about the accounts
		// it pays into.
		picked.sort_by_key(|(target, row, ..)| {
			let pays_none = paying.iter().all(|(from, _)| from != target);
			let other_side = |(from, received): &(&AccountId, Option<Money>)| {
				from != target && *received == amount(row)
			};
			if toward.contains_key(&row.index) {
				let staged = staged.transactions.get(row.index);
				(1, staged.map(|row| row.date))
			} else if pays_none || paying.iter().any(other_side) {
				(0, None)
			} else {
				(2, None)
			}
		});
		let mut made: BTreeMap<TransactionId, TransactionId> = BTreeMap::new();
		self.cancel.expect(picked.len() as u64 * 2);
		for (target, row, action, at) in picked {
			self.cancel.advance(1)?;
			let staged_row = staged
				.transactions
				.get(row.index)
				.ok_or_else(|| invalid(CHANGED))?;
			let source = ImportSource {
				provider: provider.as_str().to_owned(),
				account: target.clone(),
				external_id: staged_row.external_id.clone(),
				fingerprint: Some(row.fingerprint.clone()),
				batch: self.batch.clone(),
			};
			let category = staged_row
				.csv
				.as_ref()
				.and_then(|meta| meta.source_category.as_ref())
				.and_then(|text| prepared.category_of.get(text))
				.filter(|_| !work.accounts.get(target).is_some_and(|a| a.off_budget))
				.cloned();
			match (action, &row.status) {
				(RowAction::Add, _) => {
					let mut paying = toward.get(&row.index).map(|chosen| closing.next(chosen));
					for side in paying
						.iter_mut()
						.flat_map(|paying| paying.sides.values_mut())
					{
						if let Some(id) = side.as_ref().and_then(|side| made.get(side)) {
							*side = Some(id.clone());
						}
					}
					let id = writer.add(
						&mut work,
						&book,
						target,
						category,
						staged_row,
						source,
						at,
						paying.as_ref().map(|chosen| (chosen, self.today)),
						&mut rows,
					)?;
					made.insert(bill_offers::file_row(row.index), id);
				}
				(RowAction::Attach, RowStatus::Matched { existing, .. }) => {
					writer.attach(&mut work, existing, staged_row, source, &mut rows)?;
				}
				(RowAction::AsInterest, RowStatus::Interest(found)) => {
					let place = (target, category, at);
					interest::as_interest(
						&writer, &mut work, &book, place, found, staged_row, source, &mut rows,
					)?;
				}
				(RowAction::Attach, RowStatus::Interest(found)) => {
					interest::link(
						&writer, &mut work, target, found, staged_row, source, &mut rows,
					)?;
				}
				_ => {}
			}
		}
		if let Some((on, value)) = self.value {
			let target = match (&prepared.value, prepared.targets.first()) {
				(Some(_), Some(Some(target))) => target,
				_ => return Err(invalid(CHANGED)),
			};
			rows.extend(set_statement_value(
				&work,
				target,
				on,
				value,
				self.today,
				self.now_ms as i64,
			)?);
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

	fn cancel(&self) -> Option<&CancelToken> {
		Some(&self.cancel)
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
	.map_err(|_| {
		invalid("We couldn't read your saved column mappings, so we left them as they are.")
	})
}

/// What the mapper and the list read: a value that can't be read is no
/// mappings (CSV-6.1), so it never stops an import. Saving and deleting still
/// refuse to overwrite it.
pub fn readable_saved_mappings(data: &BudgetData) -> Vec<SavedMapping> {
	saved_mappings(data).unwrap_or_default()
}

/// Whether the stored mappings are there and can't be read.
pub fn saved_mappings_unreadable(data: &BudgetData) -> bool {
	saved_mappings(data).is_err()
}

/// The way out of an unreadable value: drop it. A value that reads fine is left alone.
pub fn discard_unreadable_mappings(data: &BudgetData) -> Result<Vec<Row>, CoreError> {
	if !saved_mappings_unreadable(data) {
		return Ok(Vec::new());
	}
	Ok(vec![Row::Setting(Setting {
		key: SettingKey::CsvMappings,
		value: None,
	})])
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

/// Dates in days from a fixed day, with the sum of the row indexes up to each
/// place. A window of days then gives how many rows it holds and the sum of
/// their indexes, so a lone row is found without looking at the others.
struct DateIndex {
	days: Vec<i64>,
	sums: Vec<u128>,
}

impl DateIndex {
	fn new(mut entries: Vec<(i64, usize)>) -> Self {
		entries.sort_unstable();
		let mut sums = Vec::with_capacity(entries.len() + 1);
		let mut total = 0u128;
		sums.push(total);
		for (_, at) in &entries {
			total += *at as u128;
			sums.push(total);
		}
		Self {
			days: entries.into_iter().map(|(day, _)| day).collect(),
			sums,
		}
	}

	fn window(&self, day: i64) -> (usize, u128) {
		let reach = veritas_domain::MATCH_WINDOW_DAYS;
		let low = self.days.partition_point(|at| *at < day - reach);
		let high = self.days.partition_point(|at| *at <= day + reach);
		(high - low, self.sums[high] - self.sums[low])
	}
}

/// For each row, the one row of another account with the opposite amount
/// within the window, when there is exactly one. Looks only at rows with the
/// same amount: it takes about n log n, not n squared (CSV-10.2).
fn lone_partners(rows: &[&Transaction]) -> Vec<Option<usize>> {
	let Some(base) = rows.first().map(|row| row.date.naive()) else {
		return Vec::new();
	};
	let day_of = |row: &Transaction| row.date.naive().signed_duration_since(base).num_days();
	let mut by_amount: HashMap<i64, Vec<(i64, usize)>> = HashMap::new();
	let mut by_account: BTreeMap<(i64, &AccountId), Vec<(i64, usize)>> = BTreeMap::new();
	for (at, row) in rows.iter().enumerate() {
		let amount = row.amount.minor();
		by_amount.entry(amount).or_default().push((day_of(row), at));
		by_account
			.entry((amount, &row.account))
			.or_default()
			.push((day_of(row), at));
	}
	let by_amount: HashMap<i64, DateIndex> = by_amount
		.into_iter()
		.map(|(amount, entries)| (amount, DateIndex::new(entries)))
		.collect();
	let by_account: BTreeMap<(i64, &AccountId), DateIndex> = by_account
		.into_iter()
		.map(|(key, entries)| (key, DateIndex::new(entries)))
		.collect();
	rows.iter()
		.map(|row| {
			let opposite = row.amount.minor().checked_neg()?;
			if opposite == 0 {
				return None;
			}
			let day = day_of(row);
			let (all, all_sum) = by_amount.get(&opposite)?.window(day);
			let (own, own_sum) = by_account
				.get(&(opposite, &row.account))
				.map_or((0, 0), |index| index.window(day));
			(all - own == 1).then(|| (all_sum - own_sum) as usize)
		})
		.collect()
}

/// The row that left the account comes first and the row that entered comes
/// second, whatever order their ids are in, so a line can say which way the
/// money went (CSV-10.2). A pair never has two amounts of the same sign.
fn out_first<'a>(a: &'a Transaction, b: &'a Transaction) -> (&'a Transaction, &'a Transaction) {
	if a.amount.minor() < 0 { (a, b) } else { (b, a) }
}

/// What linking will change about envelopes, and nothing it will not (CSV-10.4).
fn link_message(
	data: &BudgetData,
	linked: &LinkedRows,
	first: &Transaction,
	second: &Transaction,
	today: CivilDate,
) -> Result<Option<String>, CoreError> {
	let account_of = |row: &Transaction| data.accounts.get(&row.account);
	let off = |row: &Transaction| account_of(row).is_some_and(|account| account.off_budget);
	let name_of = |row: &Transaction| {
		account_of(row).map_or("on-budget account", |account| account.name.as_str())
	};
	Ok(match (off(first), off(second)) {
		(true, true) => None,
		(false, false) => match (first.category.is_some(), second.category.is_some()) {
			(true, true) => Some("Linking clears the envelope on both rows.".to_owned()),
			(true, false) => Some(format!(
				"Linking clears the envelope on the {} row.",
				name_of(first)
			)),
			(false, true) => Some(format!(
				"Linking clears the envelope on the {} row.",
				name_of(second)
			)),
			(false, false) => None,
		},
		(first_off, _) => {
			let on_budget = if first_off { second } else { first };
			let account = name_of(on_budget);
			let filed = on_budget
				.category
				.as_ref()
				.and_then(|id| data.resolve_category(id));
			let filed_after =
				crate::make_transfer::question_about(data, linked, first, second, today)?
					.map_or_else(|| filed.cloned(), |question| question.category);
			let envelope = |id: &CategoryId| data.categories.get(id).map(|found| &found.name);
			match (
				filed.and_then(envelope),
				filed_after.as_ref().and_then(envelope),
			) {
				(None, None) => None,
				(Some(_), Some(_)) if filed == filed_after.as_ref() => {
					Some(format!("Linking keeps the envelope on the {account} row."))
				}
				(Some(old), Some(new)) => Some(format!(
					"Linking moves the {account} row out of {old} and into {new}."
				)),
				(Some(old), None) => Some(format!(
					"Linking moves the {account} row out of {old} and leaves it Uncategorized."
				)),
				(None, Some(new)) => Some(format!("Linking puts the {account} row in {new}.")),
			}
		}
	})
}

/// Rows of this import that are each other's only partner, by structure and
/// never by any text (CSV-10.2). Pairs the file marked as transfers come
/// first, then oldest first.
pub fn transfer_pairs(
	data: &BudgetData,
	batch: &str,
	marked: &BTreeSet<MarkKey>,
	today: CivilDate,
) -> Result<Vec<TransferPair>, CoreError> {
	let rows = batch_rows(data, batch);
	let is_marked = |row: &Transaction| {
		let payee = row
			.payee
			.as_ref()
			.and_then(|id| data.payees.get(id))
			.map_or("", |payee| payee.name.as_str());
		marked.contains(&(row.date, row.amount.minor(), normalize_payee(payee)))
	};
	pairs_among(data, &rows, &is_marked, today)
}

/// `transfer_pairs` over any set of rows, with `is_marked` saying which rows carry a transfer marker.
pub(crate) fn pairs_among(
	data: &BudgetData,
	rows: &[&Transaction],
	is_marked: &dyn Fn(&Transaction) -> bool,
	today: CivilDate,
) -> Result<Vec<TransferPair>, CoreError> {
	let partner = lone_partners(rows);
	let mut found: Vec<(&Transaction, &Transaction)> = Vec::new();
	for (at, other) in partner.iter().enumerate() {
		let Some(other) = *other else { continue };
		if at < other && partner[other] == Some(at) {
			found.push(out_first(rows[at], rows[other]));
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
	let linked = LinkedRows::new(data);
	found
		.into_iter()
		.map(|(first, second)| {
			Ok(TransferPair {
				first: first.id.clone(),
				second: second.id.clone(),
				marked: is_marked(first) && is_marked(second),
				message: link_message(data, &linked, first, second, today)?,
			})
		})
		.collect()
}

#[cfg(test)]
mod tests {
	use std::time::{Duration, Instant};

	use veritas_domain::{Money, SplitRole};

	use super::*;

	fn row(id: &str, account: usize, day: usize, amount: i64) -> Transaction {
		Transaction {
			id: TransactionId::new(id),
			account: AccountId::new(format!("account-{account}")),
			date: CivilDate::new(
				2000 + (day / 336) as i32,
				1 + ((day / 28) % 12) as u32,
				1 + (day % 28) as u32,
			)
			.unwrap(),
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
			sort_order: 0.0,
			tombstone: false,
			split_error: None,
		}
	}

	#[test]
	fn the_row_that_left_is_first_whichever_id_sorts_first() {
		for (out_id, into_id) in [("a", "z"), ("z", "a")] {
			let out = row(out_id, 1, 0, -30_000);
			let into = row(into_id, 2, 1, 30_000);
			let (first, second) = out_first(&out, &into);
			assert_eq!((first.id.as_str(), second.id.as_str()), (out_id, into_id));
			let (first, second) = out_first(&into, &out);
			assert_eq!((first.id.as_str(), second.id.as_str()), (out_id, into_id));
		}
	}

	#[test]
	fn a_row_pairs_only_with_the_one_row_that_pairs_back() {
		let rows = [
			row("a", 1, 0, -500),
			row("b", 2, 1, 500),
			row("c", 1, 0, -700),
			row("d", 2, 1, 700),
			row("e", 3, 2, 700),
			row("f", 1, 0, -900),
			row("g", 1, 1, 900),
		];
		let refs: Vec<&Transaction> = rows.iter().collect();
		let partner = lone_partners(&refs);
		assert_eq!(partner[0], Some(1));
		assert_eq!(partner[1], Some(0));
		assert_eq!(partner[2], None, "-700 has two partners");
		assert_eq!(partner[3], Some(2), "its partner doesn't pair back");
		assert_eq!(partner[5], None, "the same account is never a partner");
		let window = veritas_domain::MATCH_WINDOW_DAYS;
		let far = [
			row("x", 1, 0, -100),
			row("y", 2, (window + 1) as usize, 100),
		];
		let far_refs: Vec<&Transaction> = far.iter().collect();
		assert_eq!(lone_partners(&far_refs), vec![None, None]);
	}

	fn time_for(rows: usize) -> Duration {
		let all: Vec<Transaction> = (0..rows)
			.map(|at| {
				let sign = if at % 2 == 0 { -1 } else { 1 };
				row(
					&format!("t{at}"),
					at % 7,
					at / 40,
					sign * (1 + (at / 2 % 3_000) as i64),
				)
			})
			.collect();
		let refs: Vec<&Transaction> = all.iter().collect();
		(0..3)
			.map(|_| {
				let started = Instant::now();
				let _ = lone_partners(&refs);
				started.elapsed()
			})
			.min()
			.unwrap()
	}

	#[test]
	fn pairing_four_times_the_rows_takes_about_four_times_as_long() {
		let small = time_for(20_000);
		let large = time_for(80_000);
		assert!(
			large < small * 10 + Duration::from_millis(100),
			"20k rows took {small:?} and 80k rows took {large:?}, which is not linear"
		);
	}
}
