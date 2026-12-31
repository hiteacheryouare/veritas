//! Importing a YNAB export as a whole new budget (D86 phase 4,
//! docs/finance/ynab-import-export.md). The providers crate reads the two
//! files. `analyze` decides what the records become under the user's choices,
//! `prepare` words the plan summary and the loss lines, and `YnabImport`
//! writes everything into a budget that has no accounts or transactions.

mod analyze;
mod write;

use std::collections::hash_map::Entry;
use std::collections::{BTreeSet, HashMap, HashSet};
use std::path::Path;

use veritas_domain::{
	BudgetData, BudgetType, CivilDate, CoreError, FormatPrefs, ImportSource, NewAccountKind,
	NewBudget, NumberFormat, NumberStyle, Row, Transaction, YearMonth, file_reason,
};
use veritas_providers::csv_import::DateFormat;
use veritas_providers::ynab::{self, Block, InputFile, Marks, PlanOutcome, loss};
use veritas_providers::{Loss, LossKind};

use crate::bus::Command;
use crate::csv_import::money_text;
use crate::undo_name::UndoName;
use crate::{Backend, CancelToken, Session, SessionOptions};

pub use analyze::{
	AccountInfo, Analysis, Cat, ClearedState, Counts, Evidence, Finding, FindingKind,
	IncomeQuestion, PaymentEvidence, PaymentReview, Placement, RowPlan, SourceInfo, cleared_state,
	flag_color,
};

pub const INCOME_GROUP: &str = "Income";
pub const INCOME_CATEGORY: &str = "Income";
pub const STARTING_BALANCES: &str = "Starting Balances";
pub const MAX_LISTED_FINDINGS: usize = 20;

/// A category as the files name it: the group text and the category text, trimmed.
#[derive(Clone, Debug, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct Source {
	pub group: String,
	pub category: String,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PaymentChoice {
	NotImported,
	Keep,
}

/// The answer to "Which YNAB category holds your income?" (YNAB-5.2).
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub enum IncomeAnswer {
	#[default]
	Unanswered,
	NoneOfThese,
	Pick(Source),
}

#[derive(Clone, Debug, Default)]
pub struct Spec {
	/// Chosen, or `None` to use the order the dates prove (YNAB-3.5).
	pub date_order: Option<DateFormat>,
	/// The user accepted a file symbol that differs from the budget's (YNAB-3.1).
	pub confirm_currency: bool,
	/// By the account's name in the file. An account with no entry has no type yet.
	pub account_types: Vec<(String, NewAccountKind)>,
	pub income: IncomeAnswer,
	/// Overrides what test T of YNAB-5.4 selects.
	pub payment: Vec<(Source, PaymentChoice)>,
	/// Categories the user ticked to hide (YNAB-5.3).
	pub hidden: Vec<Source>,
	/// The created Income group's name. `None` is "Income".
	pub income_group_name: Option<String>,
	/// The created Income category's name. `None` is "Income".
	pub income_category_name: Option<String>,
}

#[derive(Clone, Debug)]
pub struct NamedFile {
	pub name: String,
	pub bytes: Vec<u8>,
}

/// What the budget being built says about numbers and currency.
#[derive(Clone, Debug)]
pub struct Basics {
	pub style: NumberStyle,
	pub code: Option<String>,
	pub symbol: Option<String>,
	pub prefs: FormatPrefs,
}

fn style_of(value: Option<&str>) -> NumberStyle {
	[
		NumberStyle::CommaDot,
		NumberStyle::DotComma,
		NumberStyle::SpaceComma,
		NumberStyle::ApostropheDot,
		NumberStyle::CommaDotIn,
	]
	.into_iter()
	.find(|style| Some(style.actual_value()) == value)
	.unwrap_or(NumberStyle::CommaDot)
}

impl Basics {
	pub fn from_prefs(prefs: &FormatPrefs) -> Basics {
		let code = prefs.currency_code.clone().filter(|code| !code.is_empty());
		let symbol = code
			.as_deref()
			.and_then(veritas_domain::currency)
			.map(|currency| currency.symbol.to_owned())
			.filter(|symbol| !symbol.is_empty());
		Basics {
			style: style_of(prefs.number_format.as_deref()),
			code,
			symbol,
			prefs: prefs.clone(),
		}
	}

	pub fn from_format(format: &NumberFormat) -> Basics {
		Basics::from_prefs(&FormatPrefs {
			number_format: Some(format.style.actual_value().to_owned()),
			hide_fraction: format.hides_fraction(),
			hide_fraction_pref: (format.hides_fraction() || format.currency.is_some())
				.then(|| format.hides_fraction().to_string()),
			currency_code: format.currency.clone(),
			symbol_position: format.currency.is_some().then(|| {
				if format.symbol_first {
					"before"
				} else {
					"after"
				}
				.to_owned()
			}),
			symbol_space: format
				.currency
				.is_some()
				.then(|| format.symbol_space.to_string()),
		})
	}

	fn marks(&self) -> Marks {
		Marks {
			style: self.style,
			symbol: self.symbol.clone(),
			code: self.code.clone(),
		}
	}

	fn money(&self, minor: i64) -> String {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		data.format = self.prefs.clone();
		money_text(&data, minor)
	}
}

/// What stops the import until the user acts (YNAB-3, YNAB-4.2, YNAB-5).
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Blocker {
	/// More than one date order reads every date, or none does.
	DateOrder,
	DecimalMark(String),
	/// Every row of the register file was refused, so there is nothing to import.
	NothingReadable,
	/// The file's currency symbol differs from the budget's.
	Currency {
		file: String,
		budget: String,
	},
	/// Accounts with no type yet.
	AccountTypes {
		accounts: Vec<String>,
	},
	/// "Which YNAB category holds your income?" has no answer.
	Income,
	/// Two names that Actual would refuse to keep apart, or an empty name.
	Names {
		problems: Vec<String>,
	},
}

impl Blocker {
	pub fn message(&self) -> String {
		match self {
			Blocker::DateOrder => "Choose the order of the dates in this file.".to_owned(),
			Blocker::DecimalMark(text) => text.clone(),
			Blocker::NothingReadable => {
				"None of the rows in the register file could be read, so there is nothing to import."
					.to_owned()
			}
			Blocker::Currency { file, budget } => format!(
				"This file's amounts use {file} and this budget is in {budget}. Amounts are imported as written, without conversion."
			),
			Blocker::AccountTypes { .. } => "Choose a type for every account.".to_owned(),
			Blocker::Income => "Choose which of the file's categories holds your income.".to_owned(),
			Blocker::Names { problems } => problems.join(" "),
		}
	}
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct GroupPlan {
	pub name: String,
	/// Indexes into `Analysis::sources`.
	pub categories: Vec<usize>,
}

/// The groups and categories the import creates (YNAB-5.1, YNAB-5.2).
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Layout {
	pub income_group: String,
	/// `None` when no record in an on-budget account is YNAB's income category.
	pub income_category: Option<String>,
	pub picked: Option<usize>,
	pub groups: Vec<GroupPlan>,
}

impl Layout {
	/// The names of the categories made in the income group, in order.
	pub fn income_categories(&self, analysis: &Analysis) -> Vec<String> {
		std::iter::once(STARTING_BALANCES.to_owned())
			.chain(self.income_category.clone())
			.chain(
				self.picked
					.map(|at| analysis.sources[at].source.category.clone()),
			)
			.collect()
	}

	pub fn created_categories(&self) -> usize {
		self.groups
			.iter()
			.map(|group| group.categories.len())
			.sum::<usize>()
			+ 1 + usize::from(self.income_category.is_some())
			+ usize::from(self.picked.is_some())
	}
}

fn layout_of(analysis: &Analysis, spec: &Spec) -> Layout {
	let mut groups: Vec<GroupPlan> = Vec::new();
	let mut group_at: HashMap<&str, usize> = HashMap::new();
	for (at, info) in analysis.sources.iter().enumerate() {
		if info.placement != Placement::Expense {
			continue;
		}
		let next = groups.len();
		let index = *group_at.entry(info.source.group.as_str()).or_insert(next);
		if index == next {
			groups.push(GroupPlan {
				name: info.source.group.clone(),
				categories: Vec::new(),
			});
		}
		groups[index].categories.push(at);
	}
	let name = |edited: &Option<String>, default: &str| {
		edited
			.as_deref()
			.map_or_else(|| default.to_owned(), |text| text.trim().to_owned())
	};
	Layout {
		income_group: name(&spec.income_group_name, INCOME_GROUP),
		income_category: analysis
			.rta_matched
			.then(|| name(&spec.income_category_name, INCOME_CATEGORY)),
		picked: analysis
			.sources
			.iter()
			.position(|info| info.placement == Placement::Picked),
		groups,
	}
}

/// Names that differ only in case, found in one pass: each later name is reported against the first one.
fn case_clashes<'a>(names: impl Iterator<Item = &'a str>, mut found: impl FnMut(&str, &str)) {
	let mut first: HashMap<String, &str> = HashMap::new();
	for name in names {
		match first.entry(name.to_uppercase()) {
			Entry::Occupied(earlier) => found(earlier.get(), name),
			Entry::Vacant(slot) => {
				slot.insert(name);
			}
		}
	}
}

fn name_problems(analysis: &Analysis, layout: &Layout) -> Vec<String> {
	let mut problems = Vec::new();
	if layout.income_group.is_empty() {
		problems.push("Name the income group.".to_owned());
	}
	if layout.income_category.as_deref() == Some("") {
		problems.push("Name the income envelope.".to_owned());
	}
	let group_names = layout
		.groups
		.iter()
		.map(|group| group.name.as_str())
		.chain(std::iter::once(layout.income_group.as_str()));
	case_clashes(group_names, |a, b| {
		problems.push(format!(
			"The groups {a} and {b} have the same name. Rename one."
		));
	});
	for group in &layout.groups {
		let names = group
			.categories
			.iter()
			.map(|at| analysis.sources[*at].source.category.as_str());
		case_clashes(names, |a, b| {
			problems.push(format!(
				"{} has two categories named {a} and {b}. Rename one.",
				group.name
			));
		});
	}
	let income_names = std::iter::once(STARTING_BALANCES)
		.chain(layout.income_category.as_deref())
		.chain(
			layout
				.picked
				.map(|at| analysis.sources[at].source.category.as_str()),
		);
	case_clashes(income_names, |a, b| {
		problems.push(format!(
			"{} has two categories named {a} and {b}. Rename one.",
			layout.income_group
		));
	});
	problems
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Summary {
	/// `R` of YNAB-8.3.
	pub register_records: usize,
	/// `I` of YNAB-8.3.
	pub imported: usize,
	/// `F` of YNAB-8.3.
	pub refused: usize,
	pub accounts: usize,
	pub categories: usize,
	pub money_in: i64,
	pub money_out: i64,
}

pub struct Prepared {
	pub analysis: Analysis,
	pub layout: Layout,
	pub blockers: Vec<Blocker>,
	pub summary: Summary,
	pub losses: Vec<Loss>,
	pub findings: Vec<Finding>,
	pub finding_count: usize,
	/// The payment categories' Assigned figures, which go to a review list (YNAB-6.5).
	pub payment_review: Vec<PaymentReview>,
	pub payment_total: i64,
	pub payment_text: Option<String>,
	pub basics: Basics,
}

fn invalid(text: impl Into<String>) -> CoreError {
	CoreError::Invalid(text.into())
}

/// Reads the files under `spec` and says what an import would do. Nothing is written.
pub fn prepare(
	files: &[NamedFile],
	spec: &Spec,
	basics: &Basics,
	today: CivilDate,
	cancel: &CancelToken,
) -> Result<Prepared, CoreError> {
	let inputs: Vec<InputFile<'_>> = files
		.iter()
		.map(|file| InputFile {
			name: &file.name,
			bytes: &file.bytes,
		})
		.collect();
	let opened = ynab::open(&inputs)?;
	let read = ynab::read_all(&opened, &basics.marks(), spec.date_order, today)?;
	cancel.check()?;
	let mut blockers: Vec<Blocker> = Vec::new();
	for block in &read.blocks {
		blockers.push(match block {
			Block::DateOrder => Blocker::DateOrder,
			Block::DecimalMark(text) => Blocker::DecimalMark(text.clone()),
		});
	}
	if read.blocks.is_empty() && read.records.is_empty() {
		blockers.push(Blocker::NothingReadable);
	}
	if let Some(symbol) = read.symbol.as_deref() {
		let matches_budget =
			Some(symbol) == basics.symbol.as_deref() || Some(symbol) == basics.code.as_deref();
		let nothing_to_compare = basics.symbol.is_none() && basics.code.is_none();
		if !matches_budget && !nothing_to_compare && !spec.confirm_currency {
			blockers.push(Blocker::Currency {
				file: symbol.to_owned(),
				budget: basics
					.code
					.clone()
					.or_else(|| basics.symbol.clone())
					.unwrap_or_default(),
			});
		}
	}
	let analysis = analyze::analyze(read, spec, today, cancel)?;
	if analysis.counts.overflow {
		return Err(invalid(
			"The amounts in these files add up to more than we can hold, so we can't import them.",
		));
	}
	let layout = layout_of(&analysis, spec);
	if !analysis.read.records.is_empty() {
		let untyped: Vec<String> = analysis
			.accounts
			.iter()
			.filter(|account| account.kind.is_none())
			.map(|account| account.name.clone())
			.collect();
		if !untyped.is_empty() {
			blockers.push(Blocker::AccountTypes { accounts: untyped });
		}
		if !analysis.income.candidates.is_empty() && analysis.income.answered.is_none() {
			blockers.push(Blocker::Income);
		}
		let problems = name_problems(&analysis, &layout);
		if !problems.is_empty() {
			blockers.push(Blocker::Names { problems });
		}
	}

	let read = &analysis.read;
	let summary = Summary {
		register_records: read.register_records,
		imported: read.records.len(),
		refused: read.refused.len(),
		accounts: analysis.accounts.len(),
		categories: layout.created_categories(),
		money_in: analysis.money_in,
		money_out: analysis.money_out,
	};

	let payment_total = analysis.payment_total;
	let payment_months: BTreeSet<YearMonth> = analysis
		.payment_review
		.iter()
		.flat_map(|review| review.months.iter())
		.filter(|(_, amount)| *amount != 0)
		.map(|(month, _)| *month)
		.collect();
	let payment_categories = analysis
		.sources
		.iter()
		.filter(|info| info.placement == Placement::NotImported)
		.count();
	let payment_text = (!analysis.payment_review.is_empty()).then(|| {
		format!(
			"You assigned {} to card payment categories in YNAB. We don't have an envelope like that: a card purchase already comes out of its own envelope, and overspending on a card comes out of next month's To Budget.",
			basics.money(payment_total)
		)
	});

	let mut losses: Vec<Loss> = Vec::new();
	let mut push = |line: Loss| {
		if line.count > 0 {
			losses.push(line);
		}
	};
	push(veritas_providers::csv_import::loss::unreadable(
		read.refused.len(),
	));
	match &read.plan {
		PlanOutcome::NotChosen => push(loss::no_plan_file()),
		PlanOutcome::Refused(reason) => push(loss::plan_refused(reason)),
		PlanOutcome::Read => push(loss::plan_records_unreadable(read.plan_refused)),
	}
	push(loss::columns_not_imported(&read.extra_columns));
	push(loss::no_targets());
	let plan_read = read.plan == PlanOutcome::Read;
	if plan_read {
		push(loss::payment_categories(
			payment_categories,
			&basics.money(payment_total),
			payment_months.len(),
		));
	}
	let counts = &analysis.counts;
	push(loss::category_cleared(counts.category_cleared));
	if plan_read {
		push(loss::overspent(counts.overspent));
	}
	push(loss::unpaired_transfers(counts.unpaired));
	push(loss::split_parts(counts.split_parts));
	push(loss::flags_unrecognized(counts.flags_unrecognized));
	push(loss::flags_kept(counts.flags_kept));
	push(loss::spending_transfers(counts.spending_transfers));
	push(loss::accounts_open(analysis.accounts.len()));
	push(loss::no_starting_row(counts.no_starting_row));
	let hidden: HashSet<&Source> = spec.hidden.iter().collect();
	let visible = analysis
		.sources
		.iter()
		.filter(|info| matches!(info.placement, Placement::Expense | Placement::Picked))
		.filter(|info| !hidden.contains(&info.source))
		.count();
	push(loss::hidden_state(visible));
	if plan_read {
		push(loss::not_in_plan(analysis.not_in_plan));
	}
	let finding_count = analysis.findings.len();
	push(loss::figures_differ(finding_count));
	push(loss::starting_category(counts.starting_category));
	push(loss::category_without_group(counts.no_group));
	push(loss::cleared_unrecognized(counts.cleared_unrecognized));
	push(loss::reconciled(counts.reconciled));
	let left_off: usize = counts.left_off.values().sum();
	let only_account = match counts.left_off.keys().collect::<Vec<_>>().as_slice() {
		[only] => Some(analysis.accounts[**only].name.as_str()),
		_ => None,
	};
	push(loss::categories_left_off(left_off, only_account));
	push(loss::no_activity(analysis.no_activity.len()));
	for (source, rows) in &analysis.rows_reducing_spending {
		push(loss::rows_reduce_spending(
			*rows,
			&analysis.sources[*source].source.category,
		));
	}
	for income in &analysis.income_assigned {
		push(loss::income_assigned(
			&basics.money(income.total),
			&income.category,
			income.months,
		));
	}
	push(Loss::new(
		LossKind::FutureDated,
		counts.future,
		format!(
			"{} dated after today.",
			if counts.future == 1 {
				"1 row is".to_owned()
			} else {
				format!("{} rows are", counts.future)
			}
		),
	));

	let findings: Vec<Finding> = analysis
		.findings
		.iter()
		.take(MAX_LISTED_FINDINGS)
		.cloned()
		.collect();
	let payment_review = analysis.payment_review.clone();
	Ok(Prepared {
		analysis,
		layout,
		blockers,
		summary,
		losses,
		findings,
		finding_count,
		payment_review,
		payment_total,
		payment_text,
		basics: basics.clone(),
	})
}

impl Prepared {
	/// The first thing that stops the import from being written, if any.
	pub fn first_blocker(&self) -> Option<&Blocker> {
		self.blockers.first()
	}
}

/// A whole-budget import into a budget with no accounts or transactions (YNAB-D10).
#[derive(Clone, Debug)]
pub struct YnabImport {
	pub files: Vec<NamedFile>,
	pub spec: Spec,
	pub today: CivilDate,
	pub now_ms: f64,
	/// Stops the read of the files that `plan` repeats. Never cancelled by default.
	pub cancel: CancelToken,
}

impl Command for YnabImport {
	fn plan(&self, data: &BudgetData) -> Result<Vec<Row>, CoreError> {
		let basics = Basics::from_prefs(&data.format);
		let prepared = prepare(&self.files, &self.spec, &basics, self.today, &self.cancel)?;
		if let Some(blocker) = prepared.first_blocker() {
			return Err(invalid(blocker.message()));
		}
		write::rows(data, &prepared, &self.spec, self.today, self.now_ms)
	}

	fn undo_name(&self, _: &BudgetData) -> Option<UndoName> {
		Some(UndoName::ImportFromYnab)
	}
}

impl<B: Backend> Session<B> {
	/// Makes a new budget in `budget_dir`, which must not exist yet, from a YNAB export (YNAB-D10).
	/// Everything is checked before the folder is made, and a write that fails takes the folder away again.
	pub fn create_ynab_budget_until(
		budget_dir: &Path,
		name: &str,
		format: &NumberFormat,
		import: &YnabImport,
		options: SessionOptions,
		cancel: &CancelToken,
	) -> Result<Self, CoreError> {
		let prepared = prepare(
			&import.files,
			&import.spec,
			&Basics::from_format(format),
			import.today,
			cancel,
		)?;
		if let Some(blocker) = prepared.first_blocker() {
			return Err(invalid(blocker.message()));
		}
		cancel.check()?;
		let budget = NewBudget {
			name: name.to_owned(),
			format: format.clone(),
			retirement_401k: false,
			hsa: false,
			accounts: Vec::new(),
		};
		let options = SessionOptions {
			today: Some(import.today),
			..options
		};
		let mut session = Session::create_budget_until(budget_dir, &budget, options, cancel)?;
		// MIG-1.1: a YNAB import makes the upgrade offer due. A new budget never
		// carries `migration.offered`, and the write stays outside undo so
		// undoing the import leaves it.
		let written = session
			.perform(import)
			.map(|_| ())
			.and_then(|()| {
				session
					.write_outside_undo(crate::migration::offer_due_rows())
					.map(|_| ())
			})
			.and_then(|()| cancel.check());
		if let Err(error) = written {
			drop(session);
			return Err(match std::fs::remove_dir_all(budget_dir) {
				Ok(()) => error,
				Err(left) => CoreError::Io(format!(
					"The import stopped ({}), and we couldn't clear away the part it had already made ({}). It doesn't show up anywhere in Veritas and only takes up space on this Mac, so you can import the files again.",
					error.plain(),
					file_reason(&left)
				)),
			});
		}
		Ok(session)
	}
}

/// Right after the import: rows that came over as a transfer leg with no partner, and are
/// each other's only partner within the match window, by structure only (YNAB-7.4).
/// Rows that came from a bank file (they have an import source) are never offered, so a
/// later OFX or CSV import's "Payment: Thank you" is not mistaken for a leg.
pub fn transfer_pairs(
	data: &BudgetData,
	today: CivilDate,
) -> Result<Vec<crate::csv_import::TransferPair>, CoreError> {
	let rows: Vec<&Transaction> = data
		.transactions
		.values()
		.filter(|row| {
			crate::transactions::alive(data, row)
				&& row.transfer.is_none()
				&& row.split == veritas_domain::SplitRole::None
				&& data
					.import_sources
					.get(&row.id)
					.is_none_or(|source| source.provider == ImportSource::ACTUAL)
				&& row
					.imported_payee
					.as_deref()
					.is_some_and(analyze::has_marker)
		})
		.collect();
	crate::csv_import::pairs_among(data, &rows, &|_| true, today)
}
