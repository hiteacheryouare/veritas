use std::collections::{BTreeMap, BTreeSet};
use std::time::{SystemTime, UNIX_EPOCH};

use rusqlite::types::Value;
use rusqlite::{OptionalExtension, Transaction as SqlTransaction, params_from_iter};
use veritas_domain::{
	Account, AccountGroup, AccountId, AccountIdentity, AccountKind, AccountMeta, AiProposal,
	BudgetCell, BudgetType, Cadence, Category, CategoryEmoji, CategoryGroup, CategoryId,
	CategoryKind, CategoryMeta, CivilDate, CoreError, CustomReportRow, DashboardPage, Goal,
	GoalStatus, ImportSource, IncomeDelta, LoanPaymentPart, MigrationApplied, Money, Payee,
	PayeeId, ProposalChangeKey, ProposalDecision, ProposalId, Rule, RuleStage, Scenario,
	ScenarioChange, Schedule, ScheduleId, ScheduleJsonPaths, ScheduleMeta, SplitRole, Tag,
	Transaction, TransactionId, TransactionMeta, Widget, WidgetOverride, YearMonth,
};
use veritas_domain::{
	AccountInterest, AccountRate, InterestColumns, InterestPeriod, InterestSpan, UnpaidFigure,
	UnpaidFigureId,
};
use veritas_domain::{
	AssetValuation, BillOccurrence, BillPayment, Card, CardExpiry, CardId, CardMove, Filing,
	FormatPrefs, ReportCard, ReportCardId, SettingKey, ValuationCadence, ValuationId,
};

use crate::connection::storage;
use crate::load::{BUDGET_CELL_PICK, NEXT_DATE_PICK};

/// A row as the columns Veritas models, in a fixed order per table.
type Columns = Vec<(&'static str, Value)>;

fn flag(value: bool) -> Value {
	Value::Integer(i64::from(value))
}

fn text(value: Option<&str>) -> Value {
	value.map_or(Value::Null, |text| Value::Text(text.to_owned()))
}

fn owned(value: &str) -> Value {
	Value::Text(value.to_owned())
}

fn money(value: Option<Money>) -> Value {
	value.map_or(Value::Null, |amount| Value::Integer(amount.minor()))
}

fn date(value: Option<CivilDate>) -> Value {
	value.map_or(Value::Null, |date| {
		Value::Integer(
			i64::from(date.year()) * 10_000 + i64::from(date.month()) * 100 + i64::from(date.day()),
		)
	})
}

fn db_month(month: YearMonth) -> i64 {
	i64::from(month.year()) * 100 + i64::from(month.month())
}

fn text_month(value: Option<YearMonth>) -> Value {
	value.map_or(Value::Null, |month| Value::Text(month.to_string()))
}

fn now_ms() -> i64 {
	SystemTime::now()
		.duration_since(UNIX_EPOCH)
		.map(|elapsed| i64::try_from(elapsed.as_millis()).unwrap_or(i64::MAX))
		.unwrap_or_default()
}

fn account_columns(row: &Account) -> Columns {
	vec![
		("name", owned(&row.name)),
		("offbudget", flag(row.off_budget)),
		("closed", flag(row.closed)),
		(
			"account_group_id",
			text(row.group.as_ref().map(|id| id.as_str())),
		),
		("sort_order", Value::Real(row.sort_order)),
		("tombstone", flag(row.tombstone)),
		("last_reconciled", text(row.last_reconciled.as_deref())),
	]
}

fn account_group_columns(row: &AccountGroup) -> Columns {
	vec![
		("name", owned(&row.name)),
		("sort_order", Value::Real(row.sort_order)),
		("tombstone", flag(row.tombstone)),
	]
}

fn category_group_columns(row: &CategoryGroup) -> Columns {
	vec![
		("name", owned(&row.name)),
		("is_income", flag(row.is_income)),
		("hidden", flag(row.hidden)),
		("sort_order", Value::Real(row.sort_order)),
		("tombstone", flag(row.tombstone)),
	]
}

fn category_columns(row: &Category) -> Columns {
	vec![
		("name", owned(&row.name)),
		("cat_group", owned(row.group.as_str())),
		("is_income", flag(row.is_income)),
		("hidden", flag(row.hidden)),
		("sort_order", Value::Real(row.sort_order)),
		("tombstone", flag(row.tombstone)),
	]
}

fn payee_columns(row: &Payee) -> Columns {
	vec![
		("name", owned(&row.name)),
		(
			"transfer_acct",
			text(row.transfer_account.as_ref().map(|id| id.as_str())),
		),
		("favorite", flag(row.favorite)),
		("learn_categories", flag(row.learn_categories)),
		("tombstone", flag(row.tombstone)),
	]
}

fn transaction_columns(row: &Transaction) -> Columns {
	let (is_parent, is_child, parent) = match &row.split {
		SplitRole::None => (false, false, None),
		SplitRole::Parent => (true, false, None),
		SplitRole::Child { parent } => (false, true, Some(parent.as_str())),
	};
	vec![
		("acct", owned(row.account.as_str())),
		("date", date(Some(row.date))),
		("amount", Value::Integer(row.amount.minor())),
		(
			"description",
			text(row.payee.as_ref().map(|id| id.as_str())),
		),
		("imported_description", text(row.imported_payee.as_deref())),
		(
			"category",
			text(row.category.as_ref().map(|id| id.as_str())),
		),
		("notes", text(row.notes.as_deref())),
		("cleared", flag(row.cleared)),
		("reconciled", flag(row.reconciled)),
		("isParent", flag(is_parent)),
		("isChild", flag(is_child)),
		("parent_id", text(parent)),
		(
			"transferred_id",
			text(row.transfer.as_ref().map(|id| id.as_str())),
		),
		(
			"schedule",
			text(row.schedule.as_ref().map(|id| id.as_str())),
		),
		("starting_balance_flag", flag(row.starting_balance)),
		("sort_order", Value::Real(row.sort_order)),
		("tombstone", flag(row.tombstone)),
		("error", text(row.split_error.as_deref())),
	]
}

fn rule_columns(row: &Rule) -> Columns {
	vec![
		(
			"stage",
			match row.stage {
				RuleStage::Pre => owned("pre"),
				RuleStage::Default => Value::Null,
				RuleStage::Post => owned("post"),
			},
		),
		(
			"conditions_op",
			owned(match row.conditions_op {
				veritas_domain::ConditionsOp::And => "and",
				veritas_domain::ConditionsOp::Or => "or",
			}),
		),
		("conditions", owned(&row.conditions_json)),
		("actions", owned(&row.actions_json)),
		("tombstone", flag(row.tombstone)),
	]
}

fn schedule_columns(row: &Schedule) -> Columns {
	vec![
		("name", text(row.name.as_deref())),
		("rule", owned(row.rule.as_str())),
		("posts_transaction", flag(row.posts_transaction)),
		("completed", flag(row.completed)),
		("tombstone", flag(row.tombstone)),
	]
}

fn tag_columns(row: &Tag) -> Columns {
	vec![
		("tag", owned(&row.name)),
		("color", text(row.color.as_deref())),
		("description", text(row.description.as_deref())),
		("hidden", flag(row.hidden)),
		("tombstone", flag(row.tombstone)),
	]
}

fn budget_cell_columns(row: &BudgetCell) -> Columns {
	vec![
		("amount", Value::Integer(row.budgeted.minor())),
		("carryover", flag(row.carryover)),
		("goal", money(row.goal)),
		("long_goal", flag(row.long_goal)),
	]
}

fn category_kind(kind: CategoryKind) -> &'static str {
	match kind {
		CategoryKind::Income => "income",
		CategoryKind::Expense => "expense",
		CategoryKind::DebtPrincipal => "debt_principal",
		CategoryKind::Savings => "savings",
	}
}

fn category_meta_columns(row: &CategoryMeta) -> Columns {
	vec![
		("kind", text(row.kind.map(category_kind))),
		("tax_bucket", text(row.tax_bucket.as_deref())),
		("archived_on", date(row.archived_on)),
	]
}

fn account_meta_columns(row: &AccountMeta) -> Columns {
	vec![
		(
			"kind",
			text(row.kind.map(|kind| match kind {
				AccountKind::Asset => "asset",
				AccountKind::Liability => "liability",
			})),
		),
		("loan_payment", money(row.loan_payment)),
		(
			"loan_payment_day",
			row.loan_payment_day
				.map_or(Value::Null, |day| Value::Integer(i64::from(day))),
		),
		("lender", text(row.lender.as_deref())),
		("label", text(row.label.as_deref())),
		(
			"valuation_cadence",
			text(match row.valuation_cadence {
				ValuationCadence::Off => None,
				cadence => Some(cadence.stored()),
			}),
		),
	]
}

fn asset_valuation_columns(row: &AssetValuation) -> Columns {
	vec![
		("account_id", owned(row.account.as_str())),
		("date", date(Some(row.date))),
		("value", money(Some(row.value))),
		("source", owned(row.source.stored())),
		("note", text(row.note.as_deref())),
		("needs_review", flag(row.needs_review)),
		("previous_value", money(row.previous_value)),
		("release", Value::Integer(i64::from(row.release))),
		(
			"exported_id",
			owned(veritas_domain::exported_id(&row.id, row.release).as_str()),
		),
		("created_at", Value::Integer(row.created_at)),
	]
}

fn card_columns(card: &Card) -> Columns {
	vec![
		("kind", owned(card.kind.stored())),
		(
			"account_id",
			text(card.account.as_ref().map(AccountId::as_str)),
		),
		("name", opt_text(card.name.as_deref())),
		("design", owned(&card.design)),
		("colorway", Value::Integer(i64::from(card.colorway))),
		(
			"picture",
			card.picture.clone().map_or(Value::Null, Value::Blob),
		),
		(
			"expiry",
			text(card.expiry.map(CardExpiry::stored).as_deref()),
		),
		("sort_order", Value::Real(card.sort_order)),
		(
			"category_id",
			text(card.envelope.as_ref().map(CategoryId::as_str)),
		),
		("follows_purchases", flag(card.follows_purchases)),
		("last_four", text(card.last_four.as_deref())),
		("name_on_card", opt_text(card.name_on_card.as_deref())),
		("put_away_on", date(card.put_away_on)),
	]
}

fn card_move_columns(row: &CardMove) -> Columns {
	vec![
		("account_id", owned(row.account.as_str())),
		(
			"other_account_id",
			text(row.other_account.as_ref().map(AccountId::as_str)),
		),
		("category_id", owned(row.envelope.as_str())),
		(
			"other_category_id",
			text(row.other.as_ref().map(CategoryId::as_str)),
		),
		("month", owned(&row.month.to_string())),
		("amount", Value::Integer(row.amount.minor())),
		("owed", Value::Integer(row.owed.minor())),
	]
}

fn transaction_meta_columns(row: &TransactionMeta) -> Columns {
	vec![
		("adjustment", flag(row.adjustment)),
		("needs_actual", text(row.needs_actual.as_deref())),
	]
}

fn bill_occurrence_columns(row: &BillOccurrence) -> Columns {
	vec![
		("amount", Value::Integer(row.amount.minor())),
		("paid_from", Value::Integer(row.paid_from.minor())),
	]
}

fn bill_payment_columns(row: &BillPayment) -> Columns {
	vec![
		("schedule_id", owned(row.bill.as_str())),
		("date", date(Some(row.date))),
		("through", date(row.through)),
		("undivided", flag(row.undivided)),
	]
}

fn loan_payment_part_columns(row: &LoanPaymentPart) -> Columns {
	vec![
		("payment", owned(row.payment.as_str())),
		("line", owned(row.line.as_str())),
		("part", owned(row.part.stored())),
		("loan_id", text(row.loan.as_ref().map(AccountId::as_str))),
		("computed", money(row.computed)),
		("tombstone", flag(row.tombstone)),
	]
}

fn account_interest_columns(row: &AccountInterest) -> Columns {
	let kind = InterestColumns::of(&row.kind);
	let (known, known_on) = row.known_balance.map(|(on, amount)| (amount, on)).unzip();
	let (earlier, earlier_on) = row.earlier_balance.map(|(on, amount)| (amount, on)).unzip();
	let (left, left_on) = row.left_unpaid.map(|(on, amount)| (amount, on)).unzip();
	vec![
		("active", flag(row.active)),
		("posting", owned(kind.posting)),
		("interest_day", Value::Integer(i64::from(row.interest_day))),
		("paid_every", owned(kind.paid_every)),
		("compounding", owned(kind.compounding)),
		("loan_method", text(kind.loan_method)),
		("category_id", text(kind.category)),
		("accrue_from", date(Some(row.accrue_from))),
		("periods_from", date(Some(row.periods_from))),
		("unpaid_at_start", money(row.unpaid_at_start)),
		("unpaid_asked_on", date(row.unpaid_asked_on)),
		(
			"rate_check_months",
			row.rate_check_months
				.map_or(Value::Null, |months| Value::Integer(i64::from(months))),
		),
		("rate_confirmed_on", date(row.rate_confirmed_on)),
		("remind_on", date(row.remind_on)),
		("known_balance", money(known)),
		("known_balance_on", date(known_on)),
		("earlier_balance", money(earlier)),
		("earlier_balance_on", date(earlier_on)),
		("left_unpaid", money(left)),
		("left_unpaid_on", date(left_on)),
		("last_paid_on", date(row.last_paid)),
		("first_due_on", date(row.first_due)),
		("interest_included_through", date(row.included_through)),
		("set_up_paid_on", date(row.set_up_paid)),
	]
}

fn account_rate_columns(row: &AccountRate) -> Columns {
	vec![
		("rate_e8", Value::Integer(row.rate_e8)),
		("basis", owned(row.basis.stored())),
		("waives_unpaid", flag(row.waives_unpaid)),
	]
}

fn interest_span_columns(row: &InterestSpan) -> Columns {
	vec![
		("until", date(row.until)),
		("capitalizes_on", date(row.capitalizes_on)),
		("reason", owned(row.reason.stored())),
		("asked_paying", flag(row.asked_paying)),
	]
}

fn interest_period_columns(row: &InterestPeriod) -> Columns {
	vec![
		("period_start", date(Some(row.start))),
		("status", owned(row.status.stored())),
		(
			"transaction_id",
			text(row.transaction.as_ref().map(TransactionId::as_str)),
		),
		("computed", money(row.computed)),
		("holds_from", date(row.holds.map(|days| days.from))),
		("holds_through", date(row.holds.map(|days| days.through))),
		("took_unpaid", money(row.took_unpaid)),
	]
}

fn unpaid_figure_columns(row: &UnpaidFigure) -> Columns {
	vec![
		("account_id", owned(row.account.as_str())),
		("never_paid", flag(row.never_paid)),
		("day", date(Some(row.day))),
		("figure", money(Some(row.figure))),
		("status", owned(row.status.stored())),
		("computed", money(row.computed)),
		(
			"transaction_id",
			text(row.transaction.as_ref().map(TransactionId::as_str)),
		),
	]
}

fn account_identity_columns(row: &AccountIdentity) -> Columns {
	vec![
		("emoji", text(row.emoji.as_deref())),
		("logo", text(row.logo.as_deref())),
		("image", row.image.clone().map_or(Value::Null, Value::Blob)),
	]
}

fn import_source_columns(row: &ImportSource) -> Columns {
	vec![
		("provider", owned(&row.provider)),
		("account_id", owned(row.account.as_str())),
		("external_id", opt_text(row.external_id.as_deref())),
		("fingerprint", opt_text(row.fingerprint.as_deref())),
		("batch_id", owned(&row.batch)),
	]
}

fn ai_proposal_columns(row: &AiProposal) -> Columns {
	vec![
		("source", owned(row.source.id())),
		("received_at", Value::Integer(row.received_at)),
		("text", owned(&row.text)),
	]
}

fn category_emoji_columns(row: &CategoryEmoji) -> Columns {
	vec![("emoji", text(row.emoji.as_deref()))]
}

fn schedule_meta_columns(row: &ScheduleMeta) -> Columns {
	vec![
		("paused", flag(row.paused)),
		("display_name", opt_text(row.display_name.as_deref())),
		("icon", opt_text(row.icon.as_deref())),
		("image", row.image.clone().map_or(Value::Null, Value::Blob)),
		("filed_as", opt_text(row.filed_as.map(Filing::stored))),
	]
}

fn opt_text(value: Option<&str>) -> Value {
	value.map_or(Value::Null, owned)
}

fn widget_override_columns(row: &WidgetOverride) -> Columns {
	vec![
		("native_type", owned(&row.native_type)),
		("native_meta", owned(&row.native_meta)),
		("fingerprint", owned(&row.fingerprint)),
	]
}

fn report_card_columns(row: &ReportCard) -> Columns {
	vec![
		("page_id", owned(row.page.as_str())),
		("kind", owned(row.kind.stored())),
		("x", Value::Integer(row.x)),
		("y", Value::Integer(row.y)),
		("width", Value::Integer(row.width)),
		("height", Value::Integer(row.height)),
		("name", opt_text(row.name.as_deref())),
		("period", opt_text(row.period.as_deref())),
		("removed", Value::Integer(i64::from(row.tombstone))),
	]
}

fn migration_applied_columns(row: &MigrationApplied) -> Columns {
	vec![("prior", owned(&row.prior))]
}

fn goal_columns(row: &Goal) -> Columns {
	vec![
		("category_id", owned(row.category.as_str())),
		("target_cents", Value::Integer(row.target.minor())),
		("target_date", date(row.target_date)),
		("icon", text(row.icon.as_deref())),
		("color", text(row.color.as_deref())),
		(
			"status",
			owned(match row.status {
				GoalStatus::Active => "active",
				GoalStatus::Reached => "reached",
				GoalStatus::Closed => "closed",
			}),
		),
		("reached_month", text_month(row.reached_month)),
		("closed_month", text_month(row.closed_month)),
		(
			"released_to_category_id",
			text(row.released_to.as_ref().map(|id| id.as_str())),
		),
		("released_cents", money(row.released)),
		(
			"activity_seen_through",
			text_month(row.activity_seen_through),
		),
		("activity_seen_total", money(row.activity_seen_total)),
		(
			"close_month_dismissed_available",
			money(row.close_month_dismissed_available),
		),
	]
}

fn scenario_columns(row: &Scenario) -> Columns {
	vec![
		("name", owned(&row.name)),
		("sort_order", Value::Real(row.sort_order)),
		("created_at", Value::Integer(row.created_at)),
	]
}

/// One `veritas_scenario_event` row: its scenario's id and the change. Every
/// column is written, so an edit that changes the kind clears the old one's.
fn scenario_event_columns((scenario, change): &(String, ScenarioChange)) -> Columns {
	let none = || Value::Null;
	let id = |value: Option<&str>| text(value);
	let (mut account, mut category, mut goal) = (none(), none(), none());
	let (mut amount, mut percent, mut on_date) = (none(), none(), none());
	let (mut start, mut end) = (none(), none());
	let (mut months, mut weeks) = (none(), none());
	match change {
		ScenarioChange::OneTime {
			date: when,
			account: on,
			category: filed,
			amount: value,
		} => {
			account = owned(on.as_str());
			category = id(filed.as_ref().map(|c| c.as_str()));
			amount = Value::Integer(value.minor());
			on_date = date(Some(*when));
			start = owned(&when.year_month().to_string());
		}
		// D50 defers the counterpart column, so the session never plans one.
		ScenarioChange::OneTimeTransfer { .. } => {}
		ScenarioChange::Recurring {
			start: first,
			end_month,
			cadence,
			account: on,
			category: filed,
			amount: value,
		} => {
			account = owned(on.as_str());
			category = id(filed.as_ref().map(|c| c.as_str()));
			amount = Value::Integer(value.minor());
			on_date = date(Some(*first));
			start = owned(&first.year_month().to_string());
			end = text_month(*end_month);
			match cadence {
				Cadence::EveryMonths(n) => months = Value::Integer(i64::from(*n)),
				Cadence::EveryWeeks(n) => weeks = Value::Integer(i64::from(*n)),
			}
		}
		ScenarioChange::CategoryPercent {
			category: changed,
			percent_bp,
			start_month,
			end_month,
		} => {
			category = owned(changed.as_str());
			percent = Value::Integer(*percent_bp);
			start = owned(&start_month.to_string());
			end = text_month(*end_month);
		}
		ScenarioChange::IncomeChange {
			account: on,
			category: fed,
			change,
			start_month,
			end_month,
		} => {
			account = owned(on.as_str());
			category = id(fed.as_ref().map(|c| c.as_str()));
			match change {
				IncomeDelta::Amount(value) => amount = Value::Integer(value.minor()),
				IncomeDelta::Percent(bp) => percent = Value::Integer(*bp),
			}
			start = owned(&start_month.to_string());
			end = text_month(*end_month);
		}
		ScenarioChange::GoalContribution {
			goal: target,
			amount: value,
			start_month,
			end_month,
		} => {
			goal = owned(target.as_str());
			amount = Value::Integer(value.minor());
			start = owned(&start_month.to_string());
			end = text_month(*end_month);
		}
	}
	vec![
		("scenario_id", owned(scenario)),
		("kind", owned(change.kind())),
		("account_id", account),
		("category_id", category),
		("goal_id", goal),
		("amount", amount),
		("percent_bp", percent),
		("on_date", on_date),
		("start_month", start),
		("end_month", end),
		("every_months", months),
		("every_weeks", weeks),
	]
}

fn number(value: Option<i64>) -> Value {
	value.map_or(Value::Null, Value::Integer)
}

fn custom_report_columns(row: &CustomReportRow) -> Columns {
	vec![
		("name", text(row.name.as_deref())),
		("start_date", text(row.start_date.as_deref())),
		("end_date", text(row.end_date.as_deref())),
		("date_static", number(row.date_static)),
		("date_range", text(row.date_range.as_deref())),
		("mode", text(row.mode.as_deref())),
		("group_by", text(row.group_by.as_deref())),
		("balance_type", text(row.balance_type.as_deref())),
		("show_empty", number(row.show_empty)),
		("show_offbudget", number(row.show_offbudget)),
		("show_hidden", number(row.show_hidden)),
		("show_uncategorized", number(row.show_uncategorized)),
		(
			"selected_categories",
			text(row.selected_categories.as_deref()),
		),
		("graph_type", text(row.graph_type.as_deref())),
		("conditions", text(row.conditions.as_deref())),
		("conditions_op", text(row.conditions_op.as_deref())),
		("metadata", text(row.metadata.as_deref())),
		("interval", text(row.interval.as_deref())),
		("color_scheme", text(row.color_scheme.as_deref())),
		("tombstone", flag(row.tombstone)),
		("include_current", number(row.include_current)),
		("sort_by", text(row.sort_by.as_deref())),
		("trim_intervals", number(row.trim_intervals)),
		("show_trend_lines", number(row.show_trend_lines)),
	]
}

fn dashboard_page_columns(row: &DashboardPage) -> Columns {
	vec![
		("name", text(row.name.as_deref())),
		("sort_order", Value::Real(row.sort_order)),
		("tombstone", flag(row.tombstone)),
	]
}

fn widget_columns(row: &Widget) -> Columns {
	vec![
		("type", text(row.kind.as_deref())),
		("width", number(row.width)),
		("height", number(row.height)),
		("x", number(row.x)),
		("y", number(row.y)),
		("meta", text(row.meta.as_deref())),
		("tombstone", flag(row.tombstone)),
		(
			"dashboard_page_id",
			text(row.page.as_ref().map(|id| id.as_str())),
		),
	]
}

fn quote(name: &str) -> String {
	format!("\"{}\"", name.replace('"', "\"\""))
}

/// One SQLite transaction of row writes, in Actual's style: an insert names
/// only the columns Veritas has a value for, so every other column keeps its
/// SQL default, and an update sets only the columns that changed, so columns
/// Veritas doesn't know about survive. Actual rows are never deleted
/// or replaced; a delete is `tombstone = 1`.
pub struct Writer<'conn> {
	tx: SqlTransaction<'conn>,
	budget_type: BudgetType,
	new_categories: BTreeSet<CategoryId>,
	new_payees: BTreeSet<PayeeId>,
	new_accounts: BTreeSet<AccountId>,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Nulls {
	/// Leave NULL columns out of an insert, as Actual's `convertForInsert`
	/// does, so the SQL default applies.
	Skip,
	/// Write NULL explicitly, for rows whose NULL means something.
	Write,
}

fn invalid(message: &str) -> CoreError {
	CoreError::Invalid(message.to_owned())
}

impl<'conn> Writer<'conn> {
	pub(crate) fn new(tx: SqlTransaction<'conn>, budget_type: BudgetType) -> Self {
		Writer {
			tx,
			budget_type,
			new_categories: BTreeSet::new(),
			new_payees: BTreeSet::new(),
			new_accounts: BTreeSet::new(),
		}
	}

	fn insert(
		&self,
		table: &str,
		key: &[(&str, Value)],
		columns: &Columns,
		nulls: Nulls,
	) -> Result<(), CoreError> {
		let written: Vec<&(&str, Value)> = key
			.iter()
			.chain(columns.iter())
			.filter(|(_, value)| nulls == Nulls::Write || *value != Value::Null)
			.collect();
		let names = written
			.iter()
			.map(|(name, _)| quote(name))
			.collect::<Vec<_>>()
			.join(", ");
		let marks = vec!["?"; written.len()].join(", ");
		self.tx
			.execute(
				&format!("INSERT INTO {} ({names}) VALUES ({marks})", quote(table)),
				params_from_iter(written.iter().map(|(_, value)| value)),
			)
			.map_err(storage)?;
		Ok(())
	}

	/// Sets the columns whose value differs between `before` and `after`.
	fn update(
		&self,
		table: &str,
		key: &[(&str, Value)],
		before: &Columns,
		after: &Columns,
	) -> Result<(), CoreError> {
		let changed: Vec<&(&str, Value)> = after
			.iter()
			.zip(before)
			.filter(|(new, old)| new.1 != old.1)
			.map(|(new, _)| new)
			.collect();
		if changed.is_empty() {
			return Ok(());
		}
		let sets = changed
			.iter()
			.map(|(name, _)| format!("{} = ?", quote(name)))
			.collect::<Vec<_>>()
			.join(", ");
		let wheres = key
			.iter()
			.map(|(name, _)| format!("{} = ?", quote(name)))
			.collect::<Vec<_>>()
			.join(" AND ");
		let values = changed
			.iter()
			.map(|(_, value)| value)
			.chain(key.iter().map(|(_, value)| value));
		let updated = self
			.tx
			.execute(
				&format!("UPDATE {} SET {sets} WHERE {wheres}", quote(table)),
				params_from_iter(values),
			)
			.map_err(storage)?;
		if updated == 1 {
			Ok(())
		} else {
			Err(CoreError::NotFound {
				entity: "row",
				id: format!(
					"{table} {}",
					key.first()
						.map(|(_, value)| format!("{value:?}"))
						.unwrap_or_default()
				),
			})
		}
	}

	/// The shared path for Actual's tombstoned tables.
	fn put_actual<T>(
		&self,
		table: &str,
		id: &str,
		before: Option<&T>,
		after: Option<&T>,
		columns: fn(&T) -> Columns,
	) -> Result<bool, CoreError> {
		let key = [("id", owned(id))];
		match (before, after) {
			(_, None) => Err(invalid("Actual rows are tombstoned, never deleted")),
			(None, Some(after)) => self
				.insert(table, &key, &columns(after), Nulls::Skip)
				.map(|()| true),
			(Some(before), Some(after)) => self
				.update(table, &key, &columns(before), &columns(after))
				.map(|()| false),
		}
	}

	/// For veritas_* rows, which Veritas owns outright and may delete.
	fn put_veritas<T: ?Sized>(
		&self,
		table: &str,
		key_column: &'static str,
		id: &str,
		before: Option<&T>,
		after: Option<&T>,
		columns: fn(&T) -> Columns,
	) -> Result<(), CoreError> {
		self.put_keyed(table, &[(key_column, owned(id))], before, after, columns)
	}

	fn put_keyed<T: ?Sized>(
		&self,
		table: &str,
		key: &[(&'static str, Value)],
		before: Option<&T>,
		after: Option<&T>,
		columns: fn(&T) -> Columns,
	) -> Result<(), CoreError> {
		match (before, after) {
			(None, None) => Ok(()),
			(Some(_), None) => {
				let wheres = key
					.iter()
					.map(|(name, _)| format!("{} = ?", quote(name)))
					.collect::<Vec<_>>()
					.join(" AND ");
				self.tx
					.execute(
						&format!("DELETE FROM {} WHERE {wheres}", quote(table)),
						params_from_iter(key.iter().map(|(_, value)| value)),
					)
					.map(|_| ())
					.map_err(storage)
			}
			(None, Some(after)) => self.insert(table, key, &columns(after), Nulls::Write),
			(Some(before), Some(after)) => {
				self.update(table, key, &columns(before), &columns(after))
			}
		}
	}

	pub fn put_account(
		&mut self,
		before: Option<&Account>,
		after: Option<&Account>,
	) -> Result<(), CoreError> {
		let id = before
			.or(after)
			.map(|row| row.id.clone())
			.ok_or_else(|| invalid("no account"))?;
		if self.put_actual("accounts", id.as_str(), before, after, account_columns)? {
			self.new_accounts.insert(id);
		}
		Ok(())
	}

	pub fn put_account_group(
		&mut self,
		before: Option<&AccountGroup>,
		after: Option<&AccountGroup>,
	) -> Result<(), CoreError> {
		let id = before
			.or(after)
			.map(|row| row.id.as_str().to_owned())
			.unwrap_or_default();
		self.put_actual("account_groups", &id, before, after, account_group_columns)
			.map(|_| ())
	}

	pub fn put_category_group(
		&mut self,
		before: Option<&CategoryGroup>,
		after: Option<&CategoryGroup>,
	) -> Result<(), CoreError> {
		let id = before
			.or(after)
			.map(|row| row.id.as_str().to_owned())
			.unwrap_or_default();
		self.put_actual(
			"category_groups",
			&id,
			before,
			after,
			category_group_columns,
		)
		.map(|_| ())
	}

	pub fn put_category(
		&mut self,
		before: Option<&Category>,
		after: Option<&Category>,
	) -> Result<(), CoreError> {
		let id = before
			.or(after)
			.map(|row| row.id.clone())
			.ok_or_else(|| invalid("no category"))?;
		let key = [("id", owned(id.as_str()))];
		match (before, after) {
			(None, Some(after)) => {
				let mut columns = category_columns(after);
				// The AQL default, which differs from the SQL one by a space.
				columns.push(("template_settings", owned("{\"source\":\"notes\"}")));
				self.insert("categories", &key, &columns, Nulls::Skip)?;
				self.new_categories.insert(id);
				Ok(())
			}
			_ => self
				.put_actual("categories", id.as_str(), before, after, category_columns)
				.map(|_| ()),
		}
	}

	pub fn put_payee(
		&mut self,
		before: Option<&Payee>,
		after: Option<&Payee>,
	) -> Result<(), CoreError> {
		let id = before
			.or(after)
			.map(|row| row.id.clone())
			.ok_or_else(|| invalid("no payee"))?;
		if self.put_actual("payees", id.as_str(), before, after, payee_columns)? {
			self.new_payees.insert(id);
		}
		Ok(())
	}

	pub fn put_transaction(
		&mut self,
		before: Option<&Transaction>,
		after: Option<&Transaction>,
	) -> Result<(), CoreError> {
		let id = before
			.or(after)
			.map(|row| row.id.as_str().to_owned())
			.unwrap_or_default();
		self.put_actual("transactions", &id, before, after, transaction_columns)?;
		if let (Some(before), Some(after)) = (before, after)
			&& before.split == SplitRole::Parent
			&& after.split != SplitRole::Parent
		{
			// Memory reads a parent's category as NULL, the way Actual's views
			// mask it, so the column may still hold an old value. Once the row
			// stops being a split it must hold what memory says.
			self.tx
				.execute(
					"UPDATE transactions SET category = ?1 WHERE id = ?2",
					params_from_iter([
						text(after.category.as_ref().map(|id| id.as_str())),
						owned(&id),
					]),
				)
				.map_err(storage)?;
		}
		Ok(())
	}

	pub fn put_rule(
		&mut self,
		before: Option<&Rule>,
		after: Option<&Rule>,
	) -> Result<(), CoreError> {
		let id = before
			.or(after)
			.map(|row| row.id.as_str().to_owned())
			.unwrap_or_default();
		self.put_actual("rules", &id, before, after, rule_columns)
			.map(|_| ())
	}

	/// `next_date` lives in `schedules_next_date`. A changed date is written the
	/// way Actual's `setNextDate` writes one without `reset`: into the local
	/// pair, with the base timestamp, so `v_schedules` picks it.
	pub fn put_schedule(
		&mut self,
		before: Option<&Schedule>,
		after: Option<&Schedule>,
	) -> Result<(), CoreError> {
		let id = before
			.or(after)
			.map(|row| row.id.as_str().to_owned())
			.unwrap_or_default();
		self.put_actual("schedules", &id, before, after, schedule_columns)?;
		let Some(after) = after else {
			return Ok(());
		};
		if before.map(|row| row.next_date) == Some(after.next_date) {
			return Ok(());
		}
		let next = date(after.next_date);
		match self.next_date_row(&id)? {
			Some((row_id, Some(base_ts))) => self
				.tx
				.execute(
					"UPDATE schedules_next_date SET local_next_date = ?1, local_next_date_ts = ?2 WHERE id = ?3",
					params_from_iter([&next, &Value::Integer(base_ts), &owned(&row_id)]),
				)
				.map(|_| ())
				.map_err(storage),
			Some((row_id, None)) => {
				let now = Value::Integer(now_ms());
				self.tx
					.execute(
						"UPDATE schedules_next_date SET local_next_date = ?1, local_next_date_ts = ?2, \
						 base_next_date = ?1, base_next_date_ts = ?2 WHERE id = ?3",
						params_from_iter([&next, &now, &owned(&row_id)]),
					)
					.map(|_| ())
					.map_err(storage)
			}
			None => self.insert_next_date(&id, next),
		}
	}

	/// The `schedules_next_date` row `v_schedules` reads, with its base timestamp.
	fn next_date_row(&self, schedule: &str) -> Result<Option<(String, Option<i64>)>, CoreError> {
		self.tx
			.query_row(
				&format!(
					"SELECT id, base_next_date_ts FROM schedules_next_date WHERE schedule_id = ?1 \
					 ORDER BY {NEXT_DATE_PICK} LIMIT 1"
				),
				[schedule],
				|row| Ok((row.get(0)?, row.get(1)?)),
			)
			.optional()
			.map_err(storage)
	}

	/// `createSchedule`'s row: local and base both hold the date, stamped now.
	fn insert_next_date(&self, schedule: &str, next: Value) -> Result<(), CoreError> {
		let row_id: String = self
			.tx
			.query_row(
				"SELECT lower(substr(h, 1, 8) || '-' || substr(h, 9, 4) || '-4' || substr(h, 14, 3) || '-' || \
				 substr('89ab', 1 + (abs(random()) % 4), 1) || substr(h, 18, 3) || '-' || substr(h, 21, 12)) \
				 FROM (SELECT hex(randomblob(16)) AS h)",
				[],
				|row| row.get(0),
			)
			.map_err(storage)?;
		let now = Value::Integer(now_ms());
		self.insert(
			"schedules_next_date",
			&[("id", owned(&row_id))],
			&vec![
				("schedule_id", owned(schedule)),
				("local_next_date", next.clone()),
				("local_next_date_ts", now.clone()),
				("base_next_date", next),
				("base_next_date_ts", now),
			],
			Nulls::Skip,
		)
	}

	/// `setNextDate({reset: true})` (`schedules/app.ts:266-279`): the base pair
	/// takes the date and a new timestamp, so `v_schedules` reads the base. It
	/// reads the local one while the two timestamps are equal, so this one is
	/// always later, even within one millisecond.
	pub fn put_next_date_reset(
		&mut self,
		schedule: &ScheduleId,
		before: Option<Option<CivilDate>>,
		after: Option<Option<CivilDate>>,
	) -> Result<(), CoreError> {
		let Some(after) = after else {
			return Ok(());
		};
		if before == Some(after) {
			return Ok(());
		}
		let next = date(after);
		match self.next_date_row(schedule.as_str())? {
			Some((row_id, _)) => self
				.tx
				.execute(
					"UPDATE schedules_next_date SET base_next_date = ?1, base_next_date_ts = \
					 max(?2, coalesce(local_next_date_ts, 0) + 1, coalesce(base_next_date_ts, 0) + 1) \
					 WHERE id = ?3",
					params_from_iter([&next, &Value::Integer(now_ms()), &owned(&row_id)]),
				)
				.map(|_| ())
				.map_err(storage),
			None => self.insert_next_date(schedule.as_str(), next),
		}
	}

	/// `onRuleUpdate`'s row, upserted on its four columns so any column a
	/// later Actual adds survives (decision 4).
	pub fn put_schedule_json_paths(
		&mut self,
		schedule: &ScheduleId,
		before: Option<&ScheduleJsonPaths>,
		after: Option<&ScheduleJsonPaths>,
	) -> Result<(), CoreError> {
		let Some(after) = after else {
			return Ok(());
		};
		if before == Some(after) {
			return Ok(());
		}
		self.tx
			.execute(
				"INSERT INTO schedules_json_paths (schedule_id, payee, account, amount, date) \
				 VALUES (?1, ?2, ?3, ?4, ?5) ON CONFLICT (schedule_id) DO UPDATE SET \
				 payee = excluded.payee, account = excluded.account, amount = excluded.amount, \
				 date = excluded.date",
				params_from_iter([
					owned(schedule.as_str()),
					text(after.payee.as_deref()),
					text(after.account.as_deref()),
					text(after.amount.as_deref()),
					text(after.date.as_deref()),
				]),
			)
			.map(|_| ())
			.map_err(storage)
	}

	pub fn put_bill_occurrence(
		&mut self,
		(bill, day): &(ScheduleId, CivilDate),
		before: Option<&BillOccurrence>,
		after: Option<&BillOccurrence>,
	) -> Result<(), CoreError> {
		self.put_keyed(
			"veritas_bill_occurrence",
			&[
				("schedule_id", owned(bill.as_str())),
				("date", date(Some(*day))),
			],
			before,
			after,
			bill_occurrence_columns,
		)
	}

	pub fn put_bill_payment(
		&mut self,
		transaction: &TransactionId,
		before: Option<&BillPayment>,
		after: Option<&BillPayment>,
	) -> Result<(), CoreError> {
		self.put_veritas(
			"veritas_bill_payment",
			"transaction_id",
			transaction.as_str(),
			before,
			after,
			bill_payment_columns,
		)
	}

	pub fn put_account_interest(
		&mut self,
		account: &AccountId,
		before: Option<&AccountInterest>,
		after: Option<&AccountInterest>,
	) -> Result<(), CoreError> {
		self.put_veritas(
			"veritas_account_interest",
			"account_id",
			account.as_str(),
			before,
			after,
			account_interest_columns,
		)
	}

	pub fn put_account_rate(
		&mut self,
		(account, from): &(AccountId, Option<CivilDate>),
		before: Option<&AccountRate>,
		after: Option<&AccountRate>,
	) -> Result<(), CoreError> {
		let start = match from {
			None => Value::Integer(0),
			from => date(*from),
		};
		self.put_keyed(
			"veritas_account_rate",
			&[
				("account_id", owned(account.as_str())),
				("effective_from", start),
			],
			before,
			after,
			account_rate_columns,
		)
	}

	pub fn put_interest_span(
		&mut self,
		(account, from): &(AccountId, CivilDate),
		before: Option<&InterestSpan>,
		after: Option<&InterestSpan>,
	) -> Result<(), CoreError> {
		self.put_keyed(
			"veritas_interest_span",
			&[
				("account_id", owned(account.as_str())),
				("starts", date(Some(*from))),
			],
			before,
			after,
			interest_span_columns,
		)
	}

	pub fn put_interest_period(
		&mut self,
		(account, end): &(AccountId, CivilDate),
		before: Option<&InterestPeriod>,
		after: Option<&InterestPeriod>,
	) -> Result<(), CoreError> {
		self.put_keyed(
			"veritas_interest_period",
			&[
				("account_id", owned(account.as_str())),
				("period_end", date(Some(*end))),
			],
			before,
			after,
			interest_period_columns,
		)
	}

	pub fn put_unpaid_figure(
		&mut self,
		id: &UnpaidFigureId,
		before: Option<&UnpaidFigure>,
		after: Option<&UnpaidFigure>,
	) -> Result<(), CoreError> {
		self.put_keyed(
			"veritas_unpaid_figure",
			&[("id", owned(id.as_str()))],
			before,
			after,
			unpaid_figure_columns,
		)
	}

	pub fn put_loan_payment_part(
		&mut self,
		before: Option<&LoanPaymentPart>,
		after: Option<&LoanPaymentPart>,
	) -> Result<(), CoreError> {
		let Some(id) = before.or(after).map(|row| row.id.clone()) else {
			return Ok(());
		};
		self.put_veritas(
			"veritas_loan_payment_part",
			"id",
			id.as_str(),
			before,
			after,
			loan_payment_part_columns,
		)
	}

	pub fn put_schedule_meta(
		&mut self,
		schedule: &ScheduleId,
		before: Option<&ScheduleMeta>,
		after: Option<&ScheduleMeta>,
	) -> Result<(), CoreError> {
		self.put_veritas(
			"veritas_schedule_meta",
			"schedule_id",
			schedule.as_str(),
			before,
			after,
			schedule_meta_columns,
		)
	}

	pub fn put_tag(&mut self, before: Option<&Tag>, after: Option<&Tag>) -> Result<(), CoreError> {
		let id = before
			.or(after)
			.map(|row| row.id.as_str().to_owned())
			.unwrap_or_default();
		self.put_actual("tags", &id, before, after, tag_columns)
			.map(|_| ())
	}

	/// Budget rows are found by (month, category), never by id, because
	/// Actual wrote two id formats. New rows get today's format.
	pub fn put_budget_cell(
		&mut self,
		before: Option<&BudgetCell>,
		after: Option<&BudgetCell>,
	) -> Result<(), CoreError> {
		let Some(after) = after else {
			return Err(invalid("budget rows are never deleted"));
		};
		let table = match self.budget_type {
			BudgetType::Envelope => "zero_budgets",
			BudgetType::Tracking => "reflect_budgets",
		};
		let month = db_month(after.month);
		let existing: Option<String> = self
			.tx
			.query_row(
				&format!(
					"SELECT id FROM {table} WHERE month = ?1 AND category = ?2 \
					 ORDER BY {BUDGET_CELL_PICK} LIMIT 1"
				),
				params_from_iter([Value::Integer(month), owned(after.category.as_str())]),
				|row| row.get(0),
			)
			.optional()
			.map_err(storage)?;
		match (existing, before) {
			(Some(id), Some(before)) => self.update(
				table,
				&[("id", owned(&id))],
				&budget_cell_columns(before),
				&budget_cell_columns(after),
			),
			(Some(_), None) => Err(invalid("that budget row already exists")),
			(None, _) => {
				// Actual's setBudget writes only the amount, so a goal-less
				// row keeps long_goal NULL, which reads as false.
				let mut columns = budget_cell_columns(after);
				columns.retain(|(name, value)| !(*name == "long_goal" && *value == flag(false)));
				self.insert(
					table,
					&[("id", owned(&format!("{month}-{}", after.category)))],
					&[
						vec![
							("month", Value::Integer(month)),
							("category", owned(after.category.as_str())),
						],
						columns,
					]
					.concat(),
					Nulls::Skip,
				)
			}
		}
	}

	pub fn put_hold(
		&mut self,
		month: YearMonth,
		before: Option<Option<Money>>,
		after: Option<Option<Money>>,
	) -> Result<(), CoreError> {
		if self.budget_type == BudgetType::Tracking {
			return Err(invalid("a tracking budget has no hold for next month"));
		}
		let key = [("id", owned(&month.to_string()))];
		let columns = |held: Option<Money>| vec![("buffered", money(held))];
		match (before, after) {
			(_, None) => Err(invalid("holds are never deleted")),
			(None, Some(after)) => {
				self.insert("zero_budget_months", &key, &columns(after), Nulls::Write)
			}
			(Some(before), Some(after)) => self.update(
				"zero_budget_months",
				&key,
				&columns(before),
				&columns(after),
			),
		}
	}

	/// Actual clears a note by writing NULL, so a removed note becomes NULL.
	/// `None` text is a NULL note, which is how Actual clears one.
	pub fn put_note(
		&mut self,
		id: &str,
		before: Option<Option<&str>>,
		after: Option<Option<&str>>,
	) -> Result<(), CoreError> {
		let key = [("id", owned(id))];
		let columns = |note: Option<&str>| vec![("note", text(note))];
		match (before, after) {
			(_, None) => Err(invalid("notes are cleared, never deleted")),
			(None, Some(note)) => self.insert("notes", &key, &columns(note), Nulls::Write),
			(Some(old), Some(note)) => self.update("notes", &key, &columns(old), &columns(note)),
		}
	}

	pub fn put_category_mapping(
		&mut self,
		from: &CategoryId,
		before: Option<&CategoryId>,
		after: Option<&CategoryId>,
	) -> Result<(), CoreError> {
		self.put_mapping(
			"category_mapping",
			"transferId",
			from.as_str(),
			before.map(CategoryId::as_str),
			after.map(CategoryId::as_str),
		)
	}

	pub fn put_payee_mapping(
		&mut self,
		from: &PayeeId,
		before: Option<&PayeeId>,
		after: Option<&PayeeId>,
	) -> Result<(), CoreError> {
		self.put_mapping(
			"payee_mapping",
			"targetId",
			from.as_str(),
			before.map(PayeeId::as_str),
			after.map(PayeeId::as_str),
		)
	}

	fn put_mapping(
		&self,
		table: &str,
		target: &'static str,
		from: &str,
		before: Option<&str>,
		after: Option<&str>,
	) -> Result<(), CoreError> {
		let key = [("id", owned(from))];
		match (before, after) {
			(_, None) => Err(invalid("mapping rows are never deleted")),
			(None, Some(to)) => self.insert(table, &key, &vec![(target, owned(to))], Nulls::Write),
			(Some(old), Some(to)) => self.update(
				table,
				&key,
				&vec![(target, owned(old))],
				&vec![(target, owned(to))],
			),
		}
	}

	pub fn put_category_meta(
		&mut self,
		category: &CategoryId,
		before: Option<&CategoryMeta>,
		after: Option<&CategoryMeta>,
	) -> Result<(), CoreError> {
		self.put_veritas(
			"veritas_category_meta",
			"category_id",
			category.as_str(),
			before,
			after,
			category_meta_columns,
		)
	}

	pub fn put_account_identity(
		&mut self,
		account: &AccountId,
		before: Option<&AccountIdentity>,
		after: Option<&AccountIdentity>,
	) -> Result<(), CoreError> {
		self.put_veritas(
			"veritas_account_identity",
			"account_id",
			account.as_str(),
			before,
			after,
			account_identity_columns,
		)
	}

	pub fn put_import_source(
		&mut self,
		transaction: &TransactionId,
		before: Option<&ImportSource>,
		after: Option<&ImportSource>,
	) -> Result<(), CoreError> {
		self.put_veritas(
			"veritas_import_source",
			"transaction_id",
			transaction.as_str(),
			before,
			after,
			import_source_columns,
		)
	}

	pub fn put_ai_proposal(
		&mut self,
		id: &ProposalId,
		before: Option<&AiProposal>,
		after: Option<&AiProposal>,
	) -> Result<(), CoreError> {
		self.put_veritas(
			"veritas_ai_proposal",
			"id",
			id.as_str(),
			before,
			after,
			ai_proposal_columns,
		)
	}

	pub fn put_ai_decision(
		&mut self,
		key: &ProposalChangeKey,
		before: Option<ProposalDecision>,
		after: Option<ProposalDecision>,
	) -> Result<(), CoreError> {
		let table = "veritas_ai_proposal_decision";
		let id = [
			("proposal_id", owned(key.proposal.as_str())),
			("change_id", owned(&key.change)),
		];
		let columns = |decision: ProposalDecision| vec![("decision", owned(decision.id()))];
		match (before, after) {
			(None, None) => Ok(()),
			(Some(_), None) => self
				.tx
				.execute(
					&format!(
						"DELETE FROM {} WHERE proposal_id = ?1 AND change_id = ?2",
						quote(table)
					),
					[key.proposal.as_str(), key.change.as_str()],
				)
				.map(|_| ())
				.map_err(storage),
			(None, Some(after)) => self.insert(table, &id, &columns(after), Nulls::Write),
			(Some(before), Some(after)) => {
				self.update(table, &id, &columns(before), &columns(after))
			}
		}
	}

	pub fn put_category_emoji(
		&mut self,
		category: &CategoryId,
		before: Option<&CategoryEmoji>,
		after: Option<&CategoryEmoji>,
	) -> Result<(), CoreError> {
		self.put_veritas(
			"veritas_category_emoji",
			"category_id",
			category.as_str(),
			before,
			after,
			category_emoji_columns,
		)
	}

	pub fn put_account_meta(
		&mut self,
		account: &AccountId,
		before: Option<&AccountMeta>,
		after: Option<&AccountMeta>,
	) -> Result<(), CoreError> {
		self.put_veritas(
			"veritas_account_meta",
			"account_id",
			account.as_str(),
			before,
			after,
			account_meta_columns,
		)
	}

	pub fn put_asset_valuation(
		&mut self,
		valuation: &ValuationId,
		before: Option<&AssetValuation>,
		after: Option<&AssetValuation>,
	) -> Result<(), CoreError> {
		self.put_veritas(
			"veritas_asset_valuation",
			"id",
			valuation.as_str(),
			before,
			after,
			asset_valuation_columns,
		)
	}

	pub fn put_card(
		&mut self,
		id: &CardId,
		before: Option<&Card>,
		after: Option<&Card>,
	) -> Result<(), CoreError> {
		self.put_veritas(
			"veritas_card",
			"id",
			id.as_str(),
			before,
			after,
			card_columns,
		)
	}

	pub fn put_card_move(
		&mut self,
		transaction: &TransactionId,
		before: Option<&CardMove>,
		after: Option<&CardMove>,
	) -> Result<(), CoreError> {
		self.put_veritas(
			"veritas_card_move",
			"transaction_id",
			transaction.as_str(),
			before,
			after,
			card_move_columns,
		)
	}

	pub fn put_transaction_meta(
		&mut self,
		transaction: &TransactionId,
		before: Option<&TransactionMeta>,
		after: Option<&TransactionMeta>,
	) -> Result<(), CoreError> {
		self.put_veritas(
			"veritas_transaction_meta",
			"transaction_id",
			transaction.as_str(),
			before,
			after,
			transaction_meta_columns,
		)
	}

	pub fn put_custom_report(
		&mut self,
		before: Option<&CustomReportRow>,
		after: Option<&CustomReportRow>,
	) -> Result<(), CoreError> {
		let id = before
			.or(after)
			.map(|row| row.id.as_str().to_owned())
			.unwrap_or_default();
		self.put_actual("custom_reports", &id, before, after, custom_report_columns)
			.map(|_| ())
	}

	pub fn put_dashboard_page(
		&mut self,
		before: Option<&DashboardPage>,
		after: Option<&DashboardPage>,
	) -> Result<(), CoreError> {
		let id = before
			.or(after)
			.map(|row| row.id.as_str().to_owned())
			.unwrap_or_default();
		self.put_actual(
			"dashboard_pages",
			&id,
			before,
			after,
			dashboard_page_columns,
		)
		.map(|_| ())
	}

	/// A `dashboard` row. Only changed columns are written, so moving or
	/// resizing a widget touches nothing but its x, y, width and height.
	pub fn put_widget(
		&mut self,
		before: Option<&Widget>,
		after: Option<&Widget>,
	) -> Result<(), CoreError> {
		let id = before
			.or(after)
			.map(|row| row.id.as_str().to_owned())
			.unwrap_or_default();
		self.put_actual("dashboard", &id, before, after, widget_columns)
			.map(|_| ())
	}

	/// A synced preference, such as `defaultCurrencyCode` or `numberFormat`.
	/// Actual stores every value as text.
	pub fn put_preference(&mut self, id: &str, value: &str) -> Result<(), CoreError> {
		self.tx
			.execute(
				"INSERT INTO preferences (id, value) VALUES (?1, ?2) \
				 ON CONFLICT (id) DO UPDATE SET value = excluded.value",
				[id, value],
			)
			.map(|_| ())
			.map_err(storage)
	}

	/// Writes the preferences that differ between `before` and `after`. A
	/// preference that went from set to unset is deleted, so undo puts the
	/// absence back.
	pub fn put_format(
		&mut self,
		before: &FormatPrefs,
		after: &FormatPrefs,
	) -> Result<(), CoreError> {
		let pairs = [
			(
				"defaultCurrencyCode",
				&before.currency_code,
				&after.currency_code,
			),
			("numberFormat", &before.number_format, &after.number_format),
			(
				"hideFraction",
				&before.hide_fraction_pref,
				&after.hide_fraction_pref,
			),
			(
				"currencySymbolPosition",
				&before.symbol_position,
				&after.symbol_position,
			),
			(
				"currencySpaceBetweenAmountAndSymbol",
				&before.symbol_space,
				&after.symbol_space,
			),
		];
		for (id, before, after) in pairs {
			if before == after {
				continue;
			}
			match after {
				Some(value) => self.put_preference(id, value)?,
				None => {
					self.tx
						.execute("DELETE FROM preferences WHERE id = ?1", [id])
						.map_err(storage)?;
				}
			}
		}
		Ok(())
	}

	/// A `veritas_tax_tag` row: which tax bucket an Actual tag means.
	pub fn put_tax_tag(
		&mut self,
		tag: &str,
		before: Option<&str>,
		after: Option<&str>,
	) -> Result<(), CoreError> {
		self.put_veritas(
			"veritas_tax_tag",
			"tag",
			tag,
			before,
			after,
			|bucket: &str| vec![("bucket", owned(bucket))],
		)
	}

	/// A `veritas_meta` row Veritas lets the user set, never `schema_version`.
	pub fn put_setting(
		&mut self,
		key: SettingKey,
		before: Option<&str>,
		after: Option<&str>,
	) -> Result<(), CoreError> {
		self.put_veritas(
			"veritas_meta",
			"key",
			key.id(),
			before,
			after,
			|value: &str| vec![("value", owned(value))],
		)
	}

	pub fn put_goal(
		&mut self,
		before: Option<&Goal>,
		after: Option<&Goal>,
	) -> Result<(), CoreError> {
		let id = before
			.or(after)
			.map(|row| row.id.as_str().to_owned())
			.unwrap_or_default();
		if before.is_none()
			&& let Some(goal) = after
		{
			let mut columns = goal_columns(goal);
			columns.push(("created_at", Value::Integer(now_ms())));
			return self.insert(
				"veritas_goal",
				&[("id", owned(&id))],
				&columns,
				Nulls::Write,
			);
		}
		self.put_veritas("veritas_goal", "id", &id, before, after, goal_columns)
	}

	/// MIG-3.4. `created_at` is written once, when the row is made.
	pub fn put_widget_override(
		&mut self,
		before: Option<&WidgetOverride>,
		after: Option<&WidgetOverride>,
	) -> Result<(), CoreError> {
		let Some(id) = before.or(after).map(|row| row.widget.as_str().to_owned()) else {
			return Ok(());
		};
		if before.is_none()
			&& let Some(row) = after
		{
			let mut columns = widget_override_columns(row);
			columns.push(("created_at", Value::Text(now_ms().to_string())));
			return self.insert(
				"veritas_widget_override",
				&[("widget_id", owned(&id))],
				&columns,
				Nulls::Write,
			);
		}
		self.put_veritas(
			"veritas_widget_override",
			"widget_id",
			&id,
			before,
			after,
			widget_override_columns,
		)
	}

	pub fn put_report_card(
		&mut self,
		id: &ReportCardId,
		before: Option<&ReportCard>,
		after: Option<&ReportCard>,
	) -> Result<(), CoreError> {
		self.put_veritas(
			"veritas_report_card",
			"id",
			id.as_str(),
			before,
			after,
			report_card_columns,
		)
	}

	pub fn put_statement_packet(
		&mut self,
		year: i32,
		before: Option<&String>,
		after: Option<&String>,
	) -> Result<(), CoreError> {
		self.put_veritas(
			"veritas_statement_packet",
			"year",
			&year.to_string(),
			before,
			after,
			|content| vec![("content", owned(content))],
		)
	}

	pub fn put_pin(
		&mut self,
		pin: &str,
		before: Option<&i64>,
		after: Option<&i64>,
	) -> Result<(), CoreError> {
		self.put_veritas("veritas_pin", "pin", pin, before, after, |position| {
			vec![("position", Value::Integer(*position))]
		})
	}

	/// MIG-7.1. `applied_at` is written once, when the row is made.
	pub fn put_migration_applied(
		&mut self,
		before: Option<&MigrationApplied>,
		after: Option<&MigrationApplied>,
	) -> Result<(), CoreError> {
		let Some(key) = before.or(after).map(|row| row.key.clone()) else {
			return Ok(());
		};
		if before.is_none()
			&& let Some(row) = after
		{
			let mut columns = migration_applied_columns(row);
			columns.push(("applied_at", Value::Text(now_ms().to_string())));
			return self.insert(
				"veritas_migration_applied",
				&[("item_key", owned(&key))],
				&columns,
				Nulls::Write,
			);
		}
		self.put_veritas(
			"veritas_migration_applied",
			"item_key",
			&key,
			before,
			after,
			migration_applied_columns,
		)
	}

	/// A scenario and its events (R-FC-2). These two tables are the only ones
	/// a scenario ever writes.
	pub fn put_scenario(
		&mut self,
		before: Option<&Scenario>,
		after: Option<&Scenario>,
	) -> Result<(), CoreError> {
		let Some(id) = before.or(after).map(|row| row.id.as_str().to_owned()) else {
			return Ok(());
		};
		if after.is_some_and(|scenario| {
			scenario
				.events
				.iter()
				.any(|event| matches!(event.change, ScenarioChange::OneTimeTransfer { .. }))
		}) {
			return Err(invalid(
				"a one-time transfer what-if can't be stored until schema v2 (D50)",
			));
		}
		self.put_veritas(
			"veritas_scenario",
			"id",
			&id,
			before,
			after,
			scenario_columns,
		)?;
		let stored = |scenario: Option<&Scenario>| -> BTreeMap<String, (String, ScenarioChange)> {
			scenario
				.map(|scenario| {
					scenario
						.events
						.iter()
						.map(|event| {
							(
								event.id.as_str().to_owned(),
								(id.clone(), event.change.clone()),
							)
						})
						.collect()
				})
				.unwrap_or_default()
		};
		let (old, new) = (stored(before), stored(after));
		let events: BTreeSet<&String> = old.keys().chain(new.keys()).collect();
		for event in events {
			self.put_veritas(
				"veritas_scenario_event",
				"id",
				event,
				old.get(event),
				new.get(event),
				scenario_event_columns,
			)?;
		}
		Ok(())
	}

	fn exists(&self, sql: &str, id: &str) -> Result<bool, CoreError> {
		self.tx
			.query_row(&format!("SELECT EXISTS ({sql})"), [id], |row| row.get(0))
			.map_err(storage)
	}

	/// Actual writes a self-mapping with every new category and payee, and a
	/// transfer payee (plus its mapping) with every new account. Commands plan
	/// those rows explicitly so memory sees them too; this refuses a
	/// transaction that forgot one.
	fn check_side_rows(&self) -> Result<(), CoreError> {
		for id in &self.new_categories {
			if !self.exists("SELECT 1 FROM category_mapping WHERE id = ?1", id.as_str())? {
				return Err(invalid(
					"a new category needs its category_mapping row in the same change",
				));
			}
		}
		for id in &self.new_payees {
			if !self.exists("SELECT 1 FROM payee_mapping WHERE id = ?1", id.as_str())? {
				return Err(invalid(
					"a new payee needs its payee_mapping row in the same change",
				));
			}
		}
		for id in &self.new_accounts {
			let has_payee = self.exists(
				"SELECT 1 FROM payees p JOIN payee_mapping m ON m.id = p.id \
				 WHERE p.transfer_acct = ?1 AND p.tombstone = 0",
				id.as_str(),
			)?;
			if !has_payee {
				return Err(invalid(
					"a new account needs its transfer payee in the same change",
				));
			}
		}
		Ok(())
	}

	pub fn commit(self) -> Result<(), CoreError> {
		self.check_side_rows()?;
		self.tx.commit().map_err(storage)
	}

	pub fn rollback(self) -> Result<(), CoreError> {
		self.tx.rollback().map_err(storage)
	}
}
