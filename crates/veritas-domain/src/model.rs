//! The loaded budget as plain data (PLAN §6.5). veritas-actual fills it from
//! Actual's tables; every crate above the store reads only these types.
//! Tombstoned rows are kept, because history and mapping resolution need them.

use std::collections::BTreeMap;

use crate::{
	AccountGroupId, AccountId, AccountIdentity, AccountKind, AiProposal, AiProposalDecision,
	BudgetType, Card, CardId, CardMove, CategoryEmoji, CategoryGroupId, CategoryId, CategoryKind,
	CivilDate, CustomReportId, DashboardPageId, GoalId, GoalStatus, ImportSource,
	LoanPaymentPartId, Money, PayeeId, ProposalChangeKey, ProposalId, ReportCardId, RuleId,
	Scenario, ScenarioId, ScheduleId, TagId, TransactionId, ValuationId, WidgetId, YearMonth,
};

#[derive(Clone, Debug, PartialEq)]
pub struct Account {
	pub id: AccountId,
	pub name: String,
	pub off_budget: bool,
	pub closed: bool,
	pub group: Option<AccountGroupId>,
	pub sort_order: f64,
	pub tombstone: bool,
	/// When a reconcile last finished, as Actual stores it: `String(Date.now())`,
	/// epoch milliseconds as text (docs/actual-format.md §4.7).
	pub last_reconciled: Option<String>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct AccountGroup {
	pub id: AccountGroupId,
	pub name: String,
	pub sort_order: f64,
	pub tombstone: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub struct CategoryGroup {
	pub id: CategoryGroupId,
	pub name: String,
	pub is_income: bool,
	pub hidden: bool,
	pub sort_order: f64,
	pub tombstone: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Category {
	pub id: CategoryId,
	pub name: String,
	pub group: CategoryGroupId,
	pub is_income: bool,
	pub hidden: bool,
	pub sort_order: f64,
	pub tombstone: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Payee {
	pub id: PayeeId,
	pub name: String,
	/// Set on the one payee Actual keeps per account for transfers to it.
	pub transfer_account: Option<AccountId>,
	pub favorite: bool,
	pub learn_categories: bool,
	pub tombstone: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum SplitRole {
	None,
	Parent,
	Child { parent: TransactionId },
}

impl Transaction {
	/// Its own id, then that of the transaction it is a line of.
	pub fn ids(&self) -> impl Iterator<Item = &TransactionId> {
		let parent = match &self.split {
			SplitRole::Child { parent } => Some(parent),
			SplitRole::None | SplitRole::Parent => None,
		};
		std::iter::once(&self.id).chain(parent)
	}
}

#[derive(Clone, Debug, PartialEq)]
pub struct Transaction {
	pub id: TransactionId,
	pub account: AccountId,
	pub date: CivilDate,
	pub amount: Money,
	pub payee: Option<PayeeId>,
	/// The payee text from a bank import (`imported_description`), which rules can match.
	pub imported_payee: Option<String>,
	pub category: Option<CategoryId>,
	pub notes: Option<String>,
	pub cleared: bool,
	pub reconciled: bool,
	pub split: SplitRole,
	/// The other leg of a transfer pair.
	pub transfer: Option<TransactionId>,
	pub schedule: Option<ScheduleId>,
	pub starting_balance: bool,
	pub sort_order: f64,
	pub tombstone: bool,
	/// A split parent's stored `error` JSON (`SplitTransactionError`), kept
	/// as Actual wrote it.
	pub split_error: Option<String>,
}

/// One envelope in one month (Actual's `zero_budgets` row).
#[derive(Clone, Debug, PartialEq)]
pub struct BudgetCell {
	pub month: YearMonth,
	pub category: CategoryId,
	pub budgeted: Money,
	pub carryover: bool,
	pub goal: Option<Money>,
	pub long_goal: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RuleStage {
	Pre,
	Default,
	Post,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ConditionsOp {
	And,
	Or,
}

/// Conditions and actions stay as Actual's JSON text, so rules Veritas can't
/// evaluate pass through byte for byte (R-RULE-3). veritas-rules parses them.
#[derive(Clone, Debug, PartialEq)]
pub struct Rule {
	pub id: RuleId,
	pub stage: RuleStage,
	pub conditions_op: ConditionsOp,
	pub conditions_json: String,
	pub actions_json: String,
	pub tombstone: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Schedule {
	pub id: ScheduleId,
	pub name: Option<String>,
	pub rule: RuleId,
	pub posts_transaction: bool,
	pub completed: bool,
	pub next_date: Option<CivilDate>,
	pub tombstone: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Tag {
	pub id: TagId,
	pub name: String,
	pub color: Option<String>,
	pub description: Option<String>,
	pub hidden: bool,
	pub tombstone: bool,
}

/// A Veritas setting kept as a `veritas_meta` row. Only these keys are ever
/// read or written, so `schema_version` can't be touched.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum SettingKey {
	/// The name on every statement's header (ST-3). Unset falls back to the
	/// budget's name.
	EntityName,
	/// MIG-1.1: `1` once the upgrade sheet has offered itself after an import.
	MigrationOffered,
	/// MIG-1.6: a JSON array of the suggestion keys the user dismissed.
	MigrationDismissed,
	/// CLS-12.20: `2dp` once the budget's amounts are known to be at 2
	/// implied decimals in every currency: stamped when Veritas creates it,
	/// or when the user dismisses the old-scale notice.
	AmountScale,
	/// CSV-6.1: a JSON array of saved CSV column mappings, keyed by header
	/// signature. No value from a row is ever stored in it.
	CsvMappings,
}

impl SettingKey {
	/// `amount_scale`'s value on a budget written at 2 implied decimals.
	pub const ONE_SCALE: &'static str = "2dp";

	pub const ALL: [SettingKey; 5] = [
		SettingKey::EntityName,
		SettingKey::MigrationOffered,
		SettingKey::MigrationDismissed,
		SettingKey::AmountScale,
		SettingKey::CsvMappings,
	];

	/// Ids Veritas once wrote and no longer reads: a file or an export that
	/// still has one opens without it. `paycheck.typical_deposit` became the
	/// Paycheck bill (docs/finance/bills.md BL-5 rule 12).
	pub const RETIRED: [&'static str; 1] = ["paycheck.typical_deposit"];

	pub fn id(self) -> &'static str {
		match self {
			SettingKey::EntityName => "entity_name",
			SettingKey::MigrationOffered => "migration.offered",
			SettingKey::MigrationDismissed => "migration.dismissed",
			SettingKey::AmountScale => "amount_scale",
			SettingKey::CsvMappings => "import.csv.mappings",
		}
	}

	pub fn parse(id: &str) -> Option<SettingKey> {
		SettingKey::ALL.into_iter().find(|key| key.id() == id)
	}
}

#[derive(Clone, Debug, PartialEq)]
pub struct CategoryMeta {
	pub kind: Option<CategoryKind>,
	pub tax_bucket: Option<String>,
	pub archived_on: Option<CivilDate>,
}

#[derive(Clone, Debug, PartialEq, Default)]
pub struct AccountMeta {
	pub kind: Option<AccountKind>,
	pub loan_payment: Option<Money>,
	pub loan_payment_day: Option<u8>,
	pub lender: Option<String>,
	/// ST-11.10.2: the raw code, kept as written so an unknown one survives a rewrite.
	pub label: Option<String>,
	/// VAL-12.1: how often its value is due for an update.
	pub valuation_cadence: crate::ValuationCadence,
}

/// A `schedules_json_paths` row: JSON paths such as `$[2]` into the rule's
/// conditions, which `v_schedules` reads the payee, account, amount and date through.
#[derive(Clone, Debug, PartialEq, Eq, Default)]
pub struct ScheduleJsonPaths {
	pub payee: Option<String>,
	pub account: Option<String>,
	pub amount: Option<String>,
	pub date: Option<String>,
}

/// Pause and End are both Actual's Complete; this only says which one the
/// bill screen shows. It never changes what posts.
#[derive(Clone, Debug, PartialEq, Eq, Default)]
pub struct ScheduleMeta {
	pub paused: bool,
	/// MIG-6.2: the name Bills shows in Veritas only. Actual never sees it.
	pub display_name: Option<String>,
	/// MIG-6.3: an SF Symbol name or one emoji, Veritas only.
	pub icon: Option<String>,
	/// A PNG no larger than 128 by 128. Shown only when there is no `icon`.
	pub image: Option<Vec<u8>>,
	/// BL-7 rule 5: where the person filed it. `None` is the default filing.
	pub filed_as: Option<Filing>,
}

/// BL-7: where a schedule is listed and what it is called. It never changes
/// a figure.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Filing {
	Bill,
	Paycheck,
	Scheduled,
}

impl Filing {
	pub const ALL: [Filing; 3] = [Filing::Bill, Filing::Paycheck, Filing::Scheduled];

	pub fn stored(self) -> &'static str {
		match self {
			Filing::Bill => "bill",
			Filing::Paycheck => "paycheck",
			Filing::Scheduled => "scheduled",
		}
	}

	/// `None` for a word another version may have written, so the default applies.
	pub fn from_stored(text: &str) -> Option<Self> {
		Filing::ALL
			.into_iter()
			.find(|filing| filing.stored() == text)
	}
}

impl ScheduleMeta {
	/// What the schedule shows: its symbol or emoji, else its picture.
	pub fn shown_image(&self) -> Option<&[u8]> {
		self.image
			.as_deref()
			.filter(|bytes| self.icon.is_none() && crate::check_identity_image(bytes).is_ok())
	}
}

/// `veritas_widget_override` (MIG-3.4): in Veritas, an Actual dashboard
/// widget shows as a native card while `fingerprint` still matches the
/// widget and its report (MIG-3.6).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct WidgetOverride {
	pub widget: WidgetId,
	pub native_type: String,
	pub native_meta: String,
	pub fingerprint: String,
}

/// `veritas_migration_applied` (MIG-7.1): what one converted item's Revert
/// restores, as JSON.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MigrationApplied {
	pub key: String,
	pub prior: String,
}

/// Actual's category template columns, read only for the upgrade's goal
/// signal (MIG-4.2 S1). Veritas never writes them.
#[derive(Clone, Debug, PartialEq, Eq, Default)]
pub struct CategoryTemplates {
	pub goal_def: Option<String>,
	pub template_settings: Option<String>,
}

/// Which part of a loan payment an expense line is (D76, DEBT-3).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LoanPart {
	Interest,
	Escrow,
	Fees,
}

impl LoanPart {
	/// The value stored in `veritas_loan_payment_part.part`.
	pub fn stored(self) -> &'static str {
		match self {
			LoanPart::Interest => "interest",
			LoanPart::Escrow => "escrow",
			LoanPart::Fees => "fees",
		}
	}

	pub fn from_stored(text: &str) -> Option<LoanPart> {
		match text {
			"interest" => Some(LoanPart::Interest),
			"escrow" => Some(LoanPart::Escrow),
			"fees" => Some(LoanPart::Fees),
			_ => None,
		}
	}
}

/// `veritas_loan_payment_part` (D76): the wizard records which expense
/// line of a payment (`payment`, the split) is which part, so the next
/// pre-fill never guesses from position. Principal isn't stored: it is the
/// transfer line.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LoanPaymentPart {
	pub id: LoanPaymentPartId,
	pub payment: TransactionId,
	pub line: TransactionId,
	pub part: LoanPart,
	/// The loan this part belongs to. `None` on a part recorded before one
	/// payment could pay several.
	pub loan: Option<AccountId>,
	/// The interest figure we pre-filled, when it was saved unchanged
	/// (INT-3.3). `None` once the figure is the person's own.
	pub computed: Option<Money>,
	pub tombstone: bool,
}

/// docs/finance/classification.md CLS-5: a reconciliation adjustment Veritas made.
#[derive(Clone, Debug, PartialEq, Eq, Default)]
pub struct TransactionMeta {
	pub adjustment: bool,
	/// Why the row may need a look in Actual, such as a rule action Veritas
	/// can't run. Written by veritas-rules.
	pub needs_actual: Option<String>,
}

/// Actual's `custom_reports` row as stored. Its text columns stay as Actual
/// wrote them, so a report Veritas never edits is written back unchanged;
/// veritas-reports reads the settings out of it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CustomReportRow {
	pub id: CustomReportId,
	pub name: Option<String>,
	pub start_date: Option<String>,
	pub end_date: Option<String>,
	pub date_static: Option<i64>,
	pub date_range: Option<String>,
	pub mode: Option<String>,
	pub group_by: Option<String>,
	pub balance_type: Option<String>,
	pub show_empty: Option<i64>,
	pub show_offbudget: Option<i64>,
	pub show_hidden: Option<i64>,
	pub show_uncategorized: Option<i64>,
	pub selected_categories: Option<String>,
	pub graph_type: Option<String>,
	pub conditions: Option<String>,
	pub conditions_op: Option<String>,
	pub metadata: Option<String>,
	pub interval: Option<String>,
	pub color_scheme: Option<String>,
	pub tombstone: bool,
	pub include_current: Option<i64>,
	pub sort_by: Option<String>,
	pub trim_intervals: Option<i64>,
	pub show_trend_lines: Option<i64>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct DashboardPage {
	pub id: DashboardPageId,
	pub name: Option<String>,
	pub tombstone: bool,
	/// Actual lists pages by `(sort_order, id)` and opens the first
	/// (`lc/server/aql/schema/index.ts:299-300`). NULL loads as 0, which
	/// sorts first as SQLite's NULL does.
	pub sort_order: f64,
}

/// One `dashboard` row. `kind` is Actual's widget `type`, kept as text so
/// widget types Veritas doesn't know survive untouched, and `meta` is the
/// stored JSON text.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Widget {
	pub id: WidgetId,
	pub kind: Option<String>,
	pub width: Option<i64>,
	pub height: Option<i64>,
	pub x: Option<i64>,
	pub y: Option<i64>,
	pub meta: Option<String>,
	pub page: Option<DashboardPageId>,
	pub tombstone: bool,
}

/// Actual's synced number-format preferences, as stored: `numberFormat`
/// (`comma-dot`, `dot-comma`, `space-comma`, `apostrophe-dot` or another
/// value a newer Actual writes), `hideFraction`, `defaultCurrencyCode`,
/// `currencySymbolPosition` (`before` or `after`) and
/// `currencySpaceBetweenAmountAndSymbol` (`true` or `false`). `None` means
/// the preference isn't set.
#[derive(Clone, Debug, PartialEq, Eq, Default)]
pub struct FormatPrefs {
	pub number_format: Option<String>,
	pub hide_fraction: bool,
	/// The `hideFraction` row's text, or `None` when there is no row, so a
	/// write puts back exactly what was there. `hide_fraction` is this read as
	/// Actual reads it: on only for `true`.
	pub hide_fraction_pref: Option<String>,
	pub currency_code: Option<String>,
	pub symbol_position: Option<String>,
	pub symbol_space: Option<String>,
}

impl FormatPrefs {
	/// The currency's places, which decide only how a stored amount is shown
	/// (CLS-12.15, CLS-12.17): 2 for no currency or a code Actual's table
	/// doesn't list (CLS-12.7).
	pub fn decimal_places(&self) -> u8 {
		self.currency_code
			.as_deref()
			.and_then(crate::currency)
			.map_or(2, |currency| currency.decimal_places)
	}
}

#[derive(Clone, Debug, PartialEq)]
pub struct Goal {
	pub id: GoalId,
	pub category: CategoryId,
	pub target: Money,
	pub target_date: Option<CivilDate>,
	pub icon: Option<String>,
	pub color: Option<String>,
	pub status: GoalStatus,
	pub reached_month: Option<YearMonth>,
	pub closed_month: Option<YearMonth>,
	pub released_to: Option<CategoryId>,
	pub released: Option<Money>,
	/// GOAL-6's dismiss (D72): activity through this month, totalling
	/// `activity_seen_total`, was seen, and the close month's ending available
	/// was `close_month_dismissed_available`.
	pub activity_seen_through: Option<YearMonth>,
	pub activity_seen_total: Option<Money>,
	pub close_month_dismissed_available: Option<Money>,
}

/// Everything Veritas models about one budget. Collections are keyed by id;
/// `BTreeMap` keeps iteration deterministic for tests and dumps.
#[derive(Clone, Debug, PartialEq)]
pub struct BudgetData {
	pub budget_type: BudgetType,
	pub accounts: BTreeMap<AccountId, Account>,
	pub account_groups: BTreeMap<AccountGroupId, AccountGroup>,
	pub category_groups: BTreeMap<CategoryGroupId, CategoryGroup>,
	pub categories: BTreeMap<CategoryId, Category>,
	pub payees: BTreeMap<PayeeId, Payee>,
	pub transactions: BTreeMap<TransactionId, Transaction>,
	pub budget_cells: BTreeMap<(YearMonth, CategoryId), BudgetCell>,
	/// Actual's manual hold for next month (`zero_budget_months.buffered`). A row
	/// whose value is NULL is `None`, which Actual reads as "ignore the auto hold".
	pub holds: BTreeMap<YearMonth, Option<Money>>,
	pub rules: BTreeMap<RuleId, Rule>,
	pub schedules: BTreeMap<ScheduleId, Schedule>,
	pub tags: BTreeMap<TagId, Tag>,
	/// Actual's `notes` table: category, account and budget-month notes by id.
	/// `None` is a row whose note is NULL, which is how Actual clears one.
	pub notes: BTreeMap<String, Option<String>>,
	/// Where each category or payee id reads as, including self-mappings. A
	/// deleted or merged id points at its replacement.
	pub category_mapping: BTreeMap<CategoryId, CategoryId>,
	pub payee_mapping: BTreeMap<PayeeId, PayeeId>,
	pub category_meta: BTreeMap<CategoryId, CategoryMeta>,
	pub account_meta: BTreeMap<AccountId, AccountMeta>,
	pub transaction_meta: BTreeMap<TransactionId, TransactionMeta>,
	/// `veritas_loan_payment_part` (D76).
	pub loan_payment_parts: BTreeMap<LoanPaymentPartId, LoanPaymentPart>,
	/// `veritas_tax_tag`: Actual tag name (without `#`) to TAX-2 bucket id.
	pub tax_tags: BTreeMap<String, String>,
	/// `veritas_meta` rows other than `schema_version`.
	pub settings: BTreeMap<SettingKey, String>,
	/// `schedules_json_paths`: where each schedule condition sits in its rule.
	pub schedule_json_paths: BTreeMap<ScheduleId, ScheduleJsonPaths>,
	/// `veritas_schedule_meta`: how Veritas labels a completed bill.
	pub schedule_meta: BTreeMap<ScheduleId, ScheduleMeta>,
	pub format: FormatPrefs,
	pub goals: BTreeMap<GoalId, Goal>,
	pub custom_reports: BTreeMap<CustomReportId, CustomReportRow>,
	pub dashboard_pages: BTreeMap<DashboardPageId, DashboardPage>,
	pub widgets: BTreeMap<WidgetId, Widget>,
	pub scenarios: BTreeMap<ScenarioId, Scenario>,
	pub widget_overrides: BTreeMap<WidgetId, WidgetOverride>,
	pub migration_applied: BTreeMap<String, MigrationApplied>,
	/// Actual's `accounts.type` (`savings`, `investment` and the rest), read
	/// only, for MIG-5.3.
	pub account_types: BTreeMap<AccountId, String>,
	pub category_templates: BTreeMap<CategoryId, CategoryTemplates>,
	/// `veritas_account_identity`: the emoji, bank logo or image an account shows.
	pub account_identities: BTreeMap<AccountId, AccountIdentity>,
	/// `veritas_category_emoji`: a category's own emoji, or a deliberate none.
	pub category_emoji: BTreeMap<CategoryId, CategoryEmoji>,
	/// `veritas_import_source` (D86): where each imported row came from.
	pub import_sources: BTreeMap<TransactionId, ImportSource>,
	/// `ai_proposals` (D87): proposals taken in from an outside AI.
	pub ai_proposals: BTreeMap<ProposalId, AiProposal>,
	/// `ai_proposal_decisions` (D87): the person's decision on each change; no entry is pending.
	pub ai_decisions: BTreeMap<ProposalChangeKey, AiProposalDecision>,
	/// D88: the values stated for assets (docs/finance/valuations.md).
	pub asset_valuations: BTreeMap<ValuationId, crate::AssetValuation>,
	/// D93: Veritas's own dashboard cards, once someone has changed them.
	pub report_cards: BTreeMap<ReportCardId, crate::ReportCard>,
	/// The statement packet of each statement year, as the app's own JSON.
	pub statement_packets: BTreeMap<i32, String>,
	/// What is pinned to the sidebar, with its place in the order.
	pub pins: BTreeMap<String, i64>,
	/// The dates of bills with figures of their own (LN-5).
	pub bill_occurrences: BTreeMap<(ScheduleId, CivilDate), crate::BillOccurrence>,
	/// The date each payment of a bill pays (LN-5).
	pub bill_payments: BTreeMap<TransactionId, crate::BillPayment>,
	/// How each tracked account's interest is worked out (INT-11).
	pub account_interest: BTreeMap<AccountId, crate::AccountInterest>,
	/// Each account's rates, by the day they start. `None` is the beginning.
	pub account_rates: BTreeMap<(AccountId, Option<CivilDate>), crate::AccountRate>,
	/// The days a loan's interest is added to its balance (INT-4.1a).
	pub interest_spans: BTreeMap<(AccountId, CivilDate), crate::InterestSpan>,
	/// What became of each period's interest, by its last day (INT-6.3).
	pub interest_periods: BTreeMap<(AccountId, CivilDate), crate::InterestPeriod>,
	/// The unpaid interest a person typed for each loan (INT-11.1).
	pub unpaid_figures: BTreeMap<(AccountId, crate::UnpaidFigureId), crate::UnpaidFigure>,
	/// The rows of `transactions` derived from valuations (VAL-3), by the
	/// valuation each comes from. Empty in the native store's form, which
	/// holds no derived row; filled once they are materialized.
	pub value_updates: BTreeMap<TransactionId, ValuationId>,
	/// `veritas_card` (docs/finance/wallet.md WAL-5.1).
	pub cards: BTreeMap<CardId, Card>,
	/// `veritas_card_move`: the budget that moved with each card row (GC-2.6).
	pub card_moves: BTreeMap<TransactionId, CardMove>,
	/// The person's time zone while the budget is open. No file holds it.
	pub local_time: crate::LocalTime,
}

impl BudgetData {
	/// How many rows the budget has, over every table.
	pub fn row_count(&self) -> u64 {
		let BudgetData {
			budget_type: _,
			format: _,
			local_time: _,
			value_updates: _,
			accounts,
			account_groups,
			category_groups,
			categories,
			payees,
			transactions,
			budget_cells,
			holds,
			rules,
			schedules,
			tags,
			notes,
			category_mapping,
			payee_mapping,
			category_meta,
			account_meta,
			transaction_meta,
			loan_payment_parts,
			tax_tags,
			settings,
			schedule_json_paths,
			schedule_meta,
			goals,
			custom_reports,
			dashboard_pages,
			widgets,
			scenarios,
			widget_overrides,
			migration_applied,
			account_types,
			category_templates,
			account_identities,
			category_emoji,
			import_sources,
			ai_proposals,
			ai_decisions,
			asset_valuations,
			report_cards,
			statement_packets,
			pins,
			bill_occurrences,
			bill_payments,
			account_interest,
			account_rates,
			interest_spans,
			interest_periods,
			unpaid_figures,
			cards,
			card_moves,
		} = self;
		let rows = [
			accounts.len(),
			account_groups.len(),
			category_groups.len(),
			categories.len(),
			payees.len(),
			transactions.len(),
			budget_cells.len(),
			holds.len(),
			rules.len(),
			schedules.len(),
			tags.len(),
			notes.len(),
			category_mapping.len(),
			payee_mapping.len(),
			category_meta.len(),
			account_meta.len(),
			transaction_meta.len(),
			loan_payment_parts.len(),
			tax_tags.len(),
			settings.len(),
			schedule_json_paths.len(),
			schedule_meta.len(),
			goals.len(),
			custom_reports.len(),
			dashboard_pages.len(),
			widgets.len(),
			scenarios.len(),
			widget_overrides.len(),
			migration_applied.len(),
			account_types.len(),
			category_templates.len(),
			account_identities.len(),
			category_emoji.len(),
			import_sources.len(),
			ai_proposals.len(),
			ai_decisions.len(),
			asset_valuations.len(),
			report_cards.len(),
			statement_packets.len(),
			pins.len(),
			bill_occurrences.len(),
			bill_payments.len(),
			account_interest.len(),
			account_rates.len(),
			interest_spans.len(),
			interest_periods.len(),
			unpaid_figures.len(),
			cards.len(),
			card_moves.len(),
		];
		rows.iter().map(|rows| *rows as u64).sum()
	}

	pub fn empty(budget_type: BudgetType) -> Self {
		BudgetData {
			budget_type,
			accounts: BTreeMap::new(),
			account_groups: BTreeMap::new(),
			category_groups: BTreeMap::new(),
			categories: BTreeMap::new(),
			payees: BTreeMap::new(),
			transactions: BTreeMap::new(),
			budget_cells: BTreeMap::new(),
			holds: BTreeMap::new(),
			rules: BTreeMap::new(),
			schedules: BTreeMap::new(),
			tags: BTreeMap::new(),
			notes: BTreeMap::new(),
			category_mapping: BTreeMap::new(),
			payee_mapping: BTreeMap::new(),
			category_meta: BTreeMap::new(),
			account_meta: BTreeMap::new(),
			transaction_meta: BTreeMap::new(),
			loan_payment_parts: BTreeMap::new(),
			tax_tags: BTreeMap::new(),
			settings: BTreeMap::new(),
			schedule_json_paths: BTreeMap::new(),
			schedule_meta: BTreeMap::new(),
			format: FormatPrefs::default(),
			goals: BTreeMap::new(),
			custom_reports: BTreeMap::new(),
			dashboard_pages: BTreeMap::new(),
			widgets: BTreeMap::new(),
			scenarios: BTreeMap::new(),
			widget_overrides: BTreeMap::new(),
			migration_applied: BTreeMap::new(),
			account_types: BTreeMap::new(),
			category_templates: BTreeMap::new(),
			account_identities: BTreeMap::new(),
			category_emoji: BTreeMap::new(),
			import_sources: BTreeMap::new(),
			ai_proposals: BTreeMap::new(),
			ai_decisions: BTreeMap::new(),
			asset_valuations: BTreeMap::new(),
			report_cards: BTreeMap::new(),
			statement_packets: BTreeMap::new(),
			pins: BTreeMap::new(),
			bill_occurrences: BTreeMap::new(),
			bill_payments: BTreeMap::new(),
			account_interest: BTreeMap::new(),
			account_rates: BTreeMap::new(),
			interest_spans: BTreeMap::new(),
			interest_periods: BTreeMap::new(),
			unpaid_figures: BTreeMap::new(),
			value_updates: BTreeMap::new(),
			cards: BTreeMap::new(),
			card_moves: BTreeMap::new(),
			local_time: crate::LocalTime::default(),
		}
	}

	/// One lookup, exactly as Actual's views join `category_mapping`: Actual keeps
	/// the table flattened when it deletes, and a category with no mapping row
	/// resolves to nothing, so its transactions count nowhere.
	pub fn resolve_category(&self, id: &CategoryId) -> Option<&CategoryId> {
		self.category_mapping.get(id)
	}

	/// Whether the menus offer this envelope now: there, not hidden, not
	/// archived and not in a hidden group.
	pub fn can_choose(&self, id: &CategoryId) -> bool {
		let id = self.resolve_category(id).unwrap_or(id);
		let archived = self
			.category_meta
			.get(id)
			.is_some_and(|meta| meta.archived_on.is_some());
		!archived
			&& self
				.categories
				.get(id)
				.filter(|category| !category.tombstone && !category.hidden)
				.and_then(|category| self.category_groups.get(&category.group))
				.is_some_and(|group| !group.tombstone && !group.hidden)
	}

	/// The kind a category acts as (CLS-3.1), from its `is_income` flag and
	/// its `veritas_category_meta` kind. A category the budget doesn't have
	/// counts as not income.
	pub fn category_kind(&self, id: &CategoryId) -> CategoryKind {
		self.effective_category_kind(id).0
	}

	/// [`BudgetData::category_kind`] plus CLS-3.1's `kind_conflict`: true when
	/// the stored kind disagrees with Actual's income/expense flag.
	pub fn effective_category_kind(&self, id: &CategoryId) -> (CategoryKind, bool) {
		let is_income = self.categories.get(id).is_some_and(|c| c.is_income);
		let stored = self.category_meta.get(id).and_then(|meta| meta.kind);
		CategoryKind::effective(is_income, stored)
	}

	pub fn resolve_payee(&self, id: &PayeeId) -> Option<&PayeeId> {
		self.payee_mapping.get(id)
	}

	/// D76: the recorded parts of loan payment `payment` that can still be
	/// used, in Actual's split order. A `veritas_loan_payment_part` row
	/// counts only when it is live, the payment is live, and its line is a
	/// live child of that payment in a live expense category (through the
	/// category mapping). The first row for a part wins. DEBT-3's pre-fill
	/// and FC-2's forecast both read parts only through this. One payment can
	/// pay several loans, and a part that names another isn't this one's.
	pub fn loan_payment_parts_for(
		&self,
		payment: &TransactionId,
		loan: &AccountId,
	) -> Vec<(LoanPart, &Transaction)> {
		let is_for = |part: &LoanPaymentPart| part.loan.as_ref().is_none_or(|of| of == loan);
		if self
			.transactions
			.get(payment)
			.is_none_or(|row| row.tombstone)
		{
			return Vec::new();
		}
		let mut found: Vec<(LoanPart, &Transaction)> = Vec::new();
		for row in self
			.loan_payment_parts
			.values()
			.filter(|row| &row.payment == payment && is_for(row))
		{
			let Some(line) = self.loan_part_line(row) else {
				continue;
			};
			if found.iter().any(|(part, _)| *part == row.part) {
				continue;
			}
			found.push((row.part, line));
		}
		found.sort_by(|(_, a), (_, b)| {
			b.sort_order
				.total_cmp(&a.sort_order)
				.then_with(|| a.id.cmp(&b.id))
		});
		found
	}

	/// The line a part names, when the part still counts (D76).
	pub fn loan_part_line(&self, part: &LoanPaymentPart) -> Option<&Transaction> {
		let line = self.transactions.get(&part.line)?;
		let child = matches!(&line.split, SplitRole::Child { parent } if *parent == part.payment);
		let expense = line
			.category
			.as_ref()
			.and_then(|category| self.resolve_category(category))
			.filter(|category| self.categories.get(*category).is_some_and(|c| !c.tombstone))
			.is_some_and(|category| self.category_kind(category) == CategoryKind::Expense);
		(!part.tombstone && !line.tombstone && child && line.transfer.is_none() && expense)
			.then_some(line)
	}
}

#[cfg(test)]
mod tests {
	use super::*;

	/// CLS-3.1 through the budget: the category's flag plus its stored kind.
	#[test]
	fn cls_3_1_category_kinds_come_from_the_flag_and_the_metadata() {
		let mut budget = BudgetData::empty(BudgetType::Envelope);
		let id = CategoryId::new;
		for (name, is_income) in [
			("salary", true),
			("loan", false),
			("odd", false),
			("rent", false),
		] {
			budget.categories.insert(
				id(name),
				Category {
					id: id(name),
					name: name.to_owned(),
					group: CategoryGroupId::new("g"),
					is_income,
					hidden: false,
					sort_order: 0.0,
					tombstone: false,
				},
			);
		}
		let meta = |kind| CategoryMeta {
			kind: Some(kind),
			tax_bucket: None,
			archived_on: None,
		};
		budget
			.category_meta
			.insert(id("loan"), meta(CategoryKind::DebtPrincipal));
		budget
			.category_meta
			.insert(id("odd"), meta(CategoryKind::Income));
		assert_eq!(
			budget.effective_category_kind(&id("salary")),
			(CategoryKind::Income, false)
		);
		assert_eq!(
			budget.category_kind(&id("loan")),
			CategoryKind::DebtPrincipal
		);
		assert_eq!(
			budget.effective_category_kind(&id("odd")),
			(CategoryKind::Expense, true)
		);
		assert_eq!(budget.category_kind(&id("rent")), CategoryKind::Expense);
		assert_eq!(budget.category_kind(&id("missing")), CategoryKind::Expense);
	}

	#[test]
	fn categories_resolve_with_one_lookup_like_actuals_views() {
		let mut budget = BudgetData::empty(BudgetType::Envelope);
		let id = CategoryId::new;
		budget.category_mapping.insert(id("food"), id("food"));
		budget.category_mapping.insert(id("dining"), id("food"));
		assert_eq!(budget.resolve_category(&id("dining")), Some(&id("food")));
		assert_eq!(budget.resolve_category(&id("food")), Some(&id("food")));
		assert_eq!(budget.resolve_category(&id("unmapped")), None);
	}
}
