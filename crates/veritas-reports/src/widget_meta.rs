//! A widget's settings as Actual keeps them in `dashboard.meta`, and the
//! rows Actual's dashboard handlers write (`lc/server/dashboard/app.ts`).
//! Settings are written back key by key, so keys Veritas doesn't know keep
//! their text.

use veritas_domain::{
	BudgetData, BudgetType, CoreError, DashboardPage, DashboardPageId, Row, Widget, WidgetId,
	YearMonth,
};

use crate::dashboard::{GRID_COLUMNS, WidgetType, live_pages};
use crate::filter::TransactionFilter;
use crate::json::Json;
use crate::widgets::monte_carlo::{MonteCarloSettings, lump_sums_json, monte_carlo_settings};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TimeFrame {
	pub mode: String,
	pub start: String,
	pub end: String,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct WidgetSettings {
	pub name: Option<String>,
	pub time_frame: Option<TimeFrame>,
	/// Each condition as Actual stores it.
	pub conditions: Vec<Json>,
	pub conditions_or: bool,
	pub mode: Option<String>,
	/// The summary card's `type`, kept inside its `content` JSON text.
	pub summary: Option<String>,
	/// The markdown card's text.
	pub content: Option<String>,
	pub text_align: Option<String>,
	pub formula: Option<String>,
	/// The custom report a `custom-report` widget shows.
	pub report_id: Option<String>,
	/// The budget analysis card's `showBalance`, read as its card reads it
	/// (`meta?.showBalance ?? true`): `None` when the key is absent or null.
	pub show_balance: Option<bool>,
	/// The balance forecast card's own `accounts`, `None` when absent. Read
	/// only: it is written as line 1's accounts when lines are saved.
	pub accounts: Option<Vec<String>>,
	/// The balance forecast card's `series`. `None` when it has none, or when
	/// a line can't be read, which `write_settings` then refuses to replace.
	pub lines: Option<Vec<ForecastLineSetting>>,
	/// The Monte Carlo card's one-off withdrawals and the plan facts their
	/// editor needs; `None` for other cards and for a Monte Carlo card whose
	/// settings Veritas can't read. Only its lump sums are written.
	pub monte_carlo: Option<MonteCarloSettings>,
	/// The spending card's months; `None` for other cards.
	pub spending: Option<SpendingDates>,
}

/// The months the spending card compares (`Spending.tsx` `onSaveWidget`).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SpendingDates {
	/// `isLive`: the card follows the current month.
	pub live: bool,
	/// `YYYY-MM`, `None` when the card doesn't store it.
	pub compare: Option<String>,
	pub compare_to: Option<String>,
	pub average: AverageWindow,
}

/// `averageRange`, normalized as the card reads it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AverageWindow {
	LastMonths(u32),
	YearToDate,
	AllTime,
}

pub(crate) fn average_window(meta: Option<&Json>) -> AverageWindow {
	let range = meta.and_then(|meta| meta.get("averageRange"));
	let field = |key: &str| range.and_then(|range| range.get(key));
	match field("mode").and_then(Json::as_str) {
		Some("year-to-date") => AverageWindow::YearToDate,
		Some("all-time") => AverageWindow::AllTime,
		Some("last-n-months") => match field("months").and_then(Json::as_i64) {
			Some(6) => AverageWindow::LastMonths(6),
			Some(12) => AverageWindow::LastMonths(12),
			_ => AverageWindow::LastMonths(3),
		},
		_ => AverageWindow::LastMonths(3),
	}
}

fn spending_dates(meta: Option<&Json>) -> SpendingDates {
	SpendingDates {
		live: !matches!(
			meta.and_then(|meta| meta.get("isLive")),
			Some(Json::Bool(false))
		),
		compare: text(meta, "compare"),
		compare_to: text(meta, "compareTo"),
		average: average_window(meta),
	}
}

fn write_spending(
	entries: &mut Vec<(String, Json)>,
	old: Option<&SpendingDates>,
	new: &SpendingDates,
) {
	if old.map(|old| old.live) != Some(new.live) {
		set(entries, "isLive", Some(Json::Bool(new.live)));
	}
	if old.and_then(|old| old.compare.as_ref()) != new.compare.as_ref() {
		set(entries, "compare", string(new.compare.as_ref()));
	}
	if old.and_then(|old| old.compare_to.as_ref()) != new.compare_to.as_ref() {
		set(entries, "compareTo", string(new.compare_to.as_ref()));
	}
	if old.map(|old| old.average) != Some(new.average) {
		let mode = |mode: &str| ("mode".to_owned(), Json::String(mode.to_owned()));
		let range = match new.average {
			AverageWindow::LastMonths(months) => vec![
				mode("last-n-months"),
				("months".to_owned(), Json::Number(months.to_string())),
			],
			AverageWindow::YearToDate => vec![mode("year-to-date")],
			AverageWindow::AllTime => vec![mode("all-time")],
		};
		set(entries, "averageRange", Some(Json::Object(range)));
	}
}

/// What a card's filters can narrow.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum FilterScope {
	/// The card reads no filters.
	#[default]
	None,
	/// Only conditions on envelopes and their groups.
	Envelopes,
	Any,
}

/// The settings a card's figures answer to, so an editor offers no control
/// that does nothing.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct WidgetControls {
	pub range: bool,
	pub filters: FilterScope,
	/// The keys the card stores and reads that Veritas doesn't edit.
	pub kept: Vec<&'static str>,
}

pub fn widget_controls(
	budget: &BudgetData,
	kind: WidgetType,
	meta: Option<&Json>,
) -> WidgetControls {
	let tracking = kind == WidgetType::BalanceForecast
		&& budget.budget_type == BudgetType::Tracking
		&& text(meta, "source").as_deref() == Some("tracking-budget");
	let rolls = kind == WidgetType::BalanceForecast
		&& !tracking
		&& meta
			.and_then(|meta| meta.get("monthsFromToday"))
			.is_some_and(|months| !matches!(months, Json::Null));
	let kept: &[&'static str] = match kind {
		WidgetType::NetWorth => &["interval"],
		WidgetType::BudgetAnalysis => &["showHiddenCategories"],
		WidgetType::Crossover => &[
			"expenseCategoryIds",
			"incomeAccountIds",
			"safeWithdrawalRate",
			"estimatedReturn",
			"expectedContribution",
			"projectionType",
			"expenseAdjustmentFactor",
			"showHiddenCategories",
		],
		WidgetType::Formula => &["queries", "fontSizeMode", "staticFontSize", "showTitle"],
		WidgetType::Sankey => &[
			"topNcategories",
			"categorySort",
			"showPercentages",
			"groupAccounts",
			"showTransfers",
			"layerFrom",
			"layerTo",
		],
		WidgetType::BalanceForecast => &["monthsFromToday", "source", "granularity", "yAxisBase"],
		WidgetType::AgeOfMoney => &["granularity"],
		_ => &[],
	};
	let mut kept: Vec<&'static str> = kept
		.iter()
		.copied()
		.filter(|key| {
			meta.and_then(|meta| meta.get(key))
				.is_some_and(|value| !matches!(value, Json::Null))
		})
		.collect();
	if kind == WidgetType::Summary
		&& summary_content(meta)
			.as_ref()
			.and_then(|content| content.get("divisorConditions"))
			.and_then(Json::as_array)
			.is_some_and(|conditions| !conditions.is_empty())
	{
		kept.push("divisorConditions");
	}
	if kind == WidgetType::MonteCarlo && matches!(meta, Some(Json::Object(_))) {
		kept.push("plan");
	}
	WidgetControls {
		range: match kind {
			WidgetType::Spending
			| WidgetType::CustomReport
			| WidgetType::Markdown
			| WidgetType::Formula
			| WidgetType::MonteCarlo => false,
			WidgetType::BalanceForecast => !rolls,
			_ => true,
		},
		filters: match kind {
			WidgetType::Crossover
			| WidgetType::CustomReport
			| WidgetType::Markdown
			| WidgetType::Formula
			| WidgetType::MonteCarlo => FilterScope::None,
			WidgetType::BudgetAnalysis => FilterScope::Envelopes,
			WidgetType::Sankey if text(meta, "mode").as_deref() == Some("budgeted") => {
				FilterScope::Envelopes
			}
			WidgetType::BalanceForecast if tracking => FilterScope::None,
			_ => FilterScope::Any,
		},
		kept,
	}
}

/// One balance forecast line as `ForecastSeriesEditor.tsx` edits it.
#[derive(Clone, Debug, PartialEq)]
pub struct ForecastLineSetting {
	pub id: String,
	pub name: String,
	/// `None` means every account and the bills with no account; an empty
	/// list means none.
	pub accounts: Option<Vec<String>>,
	pub conditions: Vec<Json>,
	pub conditions_or: bool,
}

fn id_list(value: &Json) -> Option<Vec<String>> {
	value
		.as_array()?
		.iter()
		.map(|id| id.as_str().map(str::to_owned))
		.collect()
}

/// `meta.series` as lines. `Err` when a line isn't one Veritas can edit.
fn forecast_lines(meta: Option<&Json>) -> Result<Option<Vec<ForecastLineSetting>>, ()> {
	let Some(series) = meta.and_then(|meta| meta.get("series")) else {
		return Ok(None);
	};
	let lines = series.as_array().ok_or(())?;
	if lines.is_empty() {
		return Ok(None);
	}
	lines
		.iter()
		.map(|line| {
			let accounts = match line.get("accounts") {
				None => None,
				Some(value) => Some(id_list(value).ok_or(())?),
			};
			let conditions = match line.get("conditions") {
				None => Vec::new(),
				Some(value) => value.as_array().ok_or(())?.to_vec(),
			};
			Ok(ForecastLineSetting {
				id: line.get("id").and_then(Json::as_str).ok_or(())?.to_owned(),
				name: line
					.get("name")
					.and_then(Json::as_str)
					.ok_or(())?
					.to_owned(),
				accounts,
				conditions,
				conditions_or: line.get("conditionsOp").and_then(Json::as_str) == Some("or"),
			})
		})
		.collect::<Result<Vec<_>, ()>>()
		.map(Some)
}

/// Actual's `SORT_INCREMENT` (`lc/server/db/sort.ts:1`).
const SORT_INCREMENT: f64 = 16384.0;

/// The text Actual gives a new markdown card (`Overview.tsx` `onAddWidget`).
pub const DEFAULT_MARKDOWN: &str =
	"### Text Widget\n\nEdit this widget to change the **markdown** content.";

/// `meta` for a markdown card nobody has written in yet.
pub fn default_markdown_meta() -> String {
	Json::Object(vec![(
		"content".to_owned(),
		Json::String(DEFAULT_MARKDOWN.to_owned()),
	)])
	.stringify()
}

fn text(meta: Option<&Json>, key: &str) -> Option<String> {
	meta.and_then(|meta| meta.get(key))
		.and_then(Json::as_str)
		.map(str::to_owned)
}

/// JavaScript's truthiness, for a key Actual's card tests as it is stored.
fn truthy(value: &Json) -> bool {
	match value {
		Json::Null => false,
		Json::Bool(value) => *value,
		Json::Number(text) => text.parse::<f64>().is_ok_and(|number| number != 0.0),
		Json::String(text) => !text.is_empty(),
		Json::Array(_) | Json::Object(_) => true,
	}
}

fn summary_content(meta: Option<&Json>) -> Option<Json> {
	text(meta, "content").and_then(|content| Json::parse(&content).ok())
}

pub fn parse_meta(meta: Option<&str>) -> Result<Option<Json>, CoreError> {
	match meta {
		None | Some("null") => Ok(None),
		Some(text) => Json::parse(text).map(Some).map_err(|_| unreadable_card()),
	}
}

/// Removing a card always works, so that's the one fix the message offers.
pub(crate) fn unreadable_card() -> CoreError {
	CoreError::Invalid(
		"We can't read this card's saved settings, so we can't show it. Remove the card and add it again."
			.to_owned(),
	)
}

pub fn read_settings(kind: Option<WidgetType>, meta: Option<&Json>) -> WidgetSettings {
	let time_frame = meta
		.and_then(|meta| meta.get("timeFrame"))
		.filter(|frame| matches!(frame, Json::Object(_)))
		.map(|frame| {
			let field = |key: &str| frame.get(key).and_then(Json::as_str).unwrap_or_default();
			TimeFrame {
				mode: frame
					.get("mode")
					.and_then(Json::as_str)
					.unwrap_or("sliding-window")
					.to_owned(),
				start: field("start").to_owned(),
				end: field("end").to_owned(),
			}
		});
	let summary = kind == Some(WidgetType::Summary);
	let markdown = kind == Some(WidgetType::Markdown);
	let forecast = kind == Some(WidgetType::BalanceForecast);
	WidgetSettings {
		name: text(meta, "name"),
		time_frame,
		conditions: meta
			.and_then(|meta| meta.get("conditions"))
			.and_then(Json::as_array)
			.unwrap_or_default()
			.to_vec(),
		conditions_or: text(meta, "conditionsOp").as_deref() == Some("or"),
		mode: text(meta, "mode"),
		summary: summary
			.then(|| {
				summary_content(meta).and_then(|content| {
					content
						.get("type")
						.and_then(Json::as_str)
						.map(str::to_owned)
				})
			})
			.flatten(),
		content: markdown.then(|| text(meta, "content")).flatten(),
		text_align: text(meta, "text_align"),
		formula: text(meta, "formula"),
		report_id: (kind == Some(WidgetType::CustomReport))
			.then(|| text(meta, "id"))
			.flatten(),
		show_balance: (kind == Some(WidgetType::BudgetAnalysis))
			.then(|| meta.and_then(|meta| meta.get("showBalance")))
			.flatten()
			.filter(|value| !matches!(value, Json::Null))
			.map(truthy),
		monte_carlo: (kind == Some(WidgetType::MonteCarlo))
			.then(|| monte_carlo_settings(meta))
			.flatten(),
		accounts: forecast
			.then(|| meta.and_then(|meta| meta.get("accounts")).and_then(id_list))
			.flatten(),
		lines: forecast
			.then(|| forecast_lines(meta).ok().flatten())
			.flatten(),
		spending: (kind == Some(WidgetType::Spending)).then(|| spending_dates(meta)),
	}
}

fn ids(list: &[String]) -> Json {
	Json::Array(list.iter().cloned().map(Json::String).collect())
}

/// `onSaveWidget` (`BalanceForecast.tsx:225-236`): each line, a blank name
/// saved as "Line {n}", then line 1's `accounts`, `conditions` and
/// `conditionsOp` copied up to the card, a key line 1 lacks removed as
/// Actual's spread of `undefined` drops it. A line that wasn't edited keeps
/// its stored JSON byte for byte, and an edited one keeps the keys Veritas
/// doesn't edit. A line without `accounts` stays without it.
fn write_lines(
	entries: &mut Vec<(String, Json)>,
	old: Option<&Json>,
	lines: Option<&[ForecastLineSetting]>,
) -> Result<(), CoreError> {
	let Ok(old_lines) = forecast_lines(old) else {
		return Err(CoreError::Invalid(
			"We can't read this card's lines, so change them in Actual.".to_owned(),
		));
	};
	let Some(lines) = lines.filter(|lines| !lines.is_empty()) else {
		set(entries, "series", None);
		return Ok(());
	};
	let stored = old
		.and_then(|meta| meta.get("series"))
		.and_then(Json::as_array)
		.unwrap_or_default();
	let stored_line = |id: &str| {
		stored
			.iter()
			.position(|line| line.get("id").and_then(Json::as_str) == Some(id))
	};
	let mut series = Vec::with_capacity(lines.len());
	for (index, line) in lines.iter().enumerate() {
		let at = stored_line(&line.id);
		let unedited = at.is_some_and(|at| {
			old_lines
				.as_ref()
				.and_then(|old| old.get(at))
				.is_some_and(|old| old == line)
		});
		if let (true, Some(at)) = (unedited, at) {
			series.push(stored[at].clone());
			continue;
		}
		check_conditions(&line.conditions, line.conditions_or)?;
		let mut fields = match at.map(|at| &stored[at]) {
			Some(Json::Object(fields)) => fields.clone(),
			_ => Vec::new(),
		};
		let name = match line.name.trim() {
			"" => format!("Line {}", index + 1),
			trimmed => trimmed.to_owned(),
		};
		set(&mut fields, "id", Some(Json::String(line.id.clone())));
		set(&mut fields, "name", Some(Json::String(name)));
		set(&mut fields, "accounts", line.accounts.as_deref().map(ids));
		set(
			&mut fields,
			"conditions",
			Some(Json::Array(line.conditions.clone())),
		);
		set(&mut fields, "conditionsOp", Some(op(line.conditions_or)));
		series.push(Json::Object(fields));
	}
	let first = series[0].clone();
	for key in ["accounts", "conditions", "conditionsOp"] {
		set(entries, key, first.get(key).cloned());
	}
	set(entries, "series", Some(Json::Array(series)));
	Ok(())
}

fn op(any: bool) -> Json {
	Json::String(if any { "or" } else { "and" }.to_owned())
}

fn set(entries: &mut Vec<(String, Json)>, key: &str, value: Option<Json>) {
	let at = entries.iter().position(|(name, _)| name == key);
	match (at, value) {
		(Some(at), Some(value)) => entries[at].1 = value,
		(None, Some(value)) => entries.push((key.to_owned(), value)),
		(Some(at), None) => {
			entries.remove(at);
		}
		(None, None) => {}
	}
}

fn string(value: Option<&String>) -> Option<Json> {
	value.map(|value| Json::String(value.clone()))
}

fn frame(old: Option<&Json>, frame: &TimeFrame) -> Json {
	let mut entries = match old {
		Some(Json::Object(entries)) => entries.clone(),
		_ => Vec::new(),
	};
	set(
		&mut entries,
		"start",
		Some(Json::String(frame.start.clone())),
	);
	set(&mut entries, "end", Some(Json::String(frame.end.clone())));
	set(&mut entries, "mode", Some(Json::String(frame.mode.clone())));
	Json::Object(entries)
}

/// The fields Actual's filter editor gives a condition's `type`
/// (`shared/rules.ts` `FIELD_INFO`).
fn field_type(field: &str) -> Option<&'static str> {
	Some(match field {
		"imported_payee" | "payee_name" | "notes" => "string",
		"payee" | "category" | "category_group" | "account" => "id",
		"date" => "date",
		"amount" => "number",
		"cleared" | "reconciled" | "transfer" | "parent" => "boolean",
		"saved" => "saved",
		_ => return None,
	})
}

/// A condition the way Actual's filter editor saves it: `{field, op, value,
/// options, type}`, `options` only when there are any (`FiltersMenu.tsx`
/// `onValidateAndApply`).
pub fn condition(
	field: &str,
	op: &str,
	value: Json,
	options: Option<Json>,
) -> Result<Json, CoreError> {
	let kind = field_type(field)
		.ok_or_else(|| CoreError::Invalid(format!("We can't filter by {field}.")))?;
	let mut entries = vec![
		("field".to_owned(), Json::String(field.to_owned())),
		("op".to_owned(), Json::String(op.to_owned())),
		("value".to_owned(), value),
	];
	if let Some(options) = options.filter(|options| !matches!(options, Json::Null)) {
		entries.push(("options".to_owned(), options));
	}
	entries.push(("type".to_owned(), Json::String(kind.to_owned())));
	Ok(Json::Object(entries))
}

/// Refuses conditions Veritas can't evaluate, as Actual's `rule-validate`
/// refuses ones it can't run.
pub fn check_conditions(conditions: &[Json], any: bool) -> Result<(), CoreError> {
	TransactionFilter::new(conditions, any).map(|_| ())
}

fn check_spending(dates: &SpendingDates) -> Result<(), CoreError> {
	for month in [&dates.compare, &dates.compare_to].into_iter().flatten() {
		YearMonth::parse(month).map_err(|_| {
			CoreError::Invalid(format!(
				"\"{month}\" isn't a month we can read, so choose another one."
			))
		})?;
	}
	Ok(())
}

/// The meta text with `settings` applied. Only keys whose value changed are
/// touched; `None` means nothing changed.
pub fn write_settings(
	kind: Option<WidgetType>,
	meta: Option<&str>,
	settings: &WidgetSettings,
) -> Result<Option<String>, CoreError> {
	let parsed = parse_meta(meta)?;
	let old = read_settings(kind, parsed.as_ref());
	let mut settings = settings.clone();
	settings.monte_carlo = match (settings.monte_carlo.take(), &old.monte_carlo) {
		(Some(new), Some(old)) => Some(MonteCarloSettings {
			lump_sums: new.lump_sums,
			..old.clone()
		}),
		(Some(new), None) if !new.lump_sums.is_empty() => {
			return Err(CoreError::Invalid(
				"We can't read this card's settings, so edit its one-off withdrawals in Actual."
					.to_owned(),
			));
		}
		(_, old) => old.clone(),
	};
	let settings = &settings;
	if old == *settings {
		return Ok(None);
	}
	let mut entries = match &parsed {
		Some(Json::Object(entries)) => entries.clone(),
		None => Vec::new(),
		Some(_) => {
			return Err(CoreError::Invalid(
				"a widget's settings aren't an object".to_owned(),
			));
		}
	};
	if old.name != settings.name {
		set(&mut entries, "name", string(settings.name.as_ref()));
	}
	if old.conditions != settings.conditions {
		check_conditions(&settings.conditions, settings.conditions_or)?;
		set(
			&mut entries,
			"conditions",
			Some(Json::Array(settings.conditions.clone())),
		);
	}
	if old.conditions_or != settings.conditions_or {
		let op = if settings.conditions_or { "or" } else { "and" };
		set(
			&mut entries,
			"conditionsOp",
			Some(Json::String(op.to_owned())),
		);
	}
	if old.time_frame != settings.time_frame {
		let value = settings
			.time_frame
			.as_ref()
			.map(|new| frame(parsed.as_ref().and_then(|meta| meta.get("timeFrame")), new));
		set(&mut entries, "timeFrame", value);
	}
	if old.mode != settings.mode {
		set(&mut entries, "mode", string(settings.mode.as_ref()));
	}
	if kind == Some(WidgetType::Summary) && old.summary != settings.summary {
		let mut content = match summary_content(parsed.as_ref()) {
			Some(Json::Object(entries)) => entries,
			_ => Vec::new(),
		};
		set(&mut content, "type", string(settings.summary.as_ref()));
		set(
			&mut entries,
			"content",
			Some(Json::String(Json::Object(content).stringify())),
		);
	}
	if kind == Some(WidgetType::Markdown) && old.content != settings.content {
		set(&mut entries, "content", string(settings.content.as_ref()));
	}
	if old.text_align != settings.text_align {
		set(
			&mut entries,
			"text_align",
			string(settings.text_align.as_ref()),
		);
	}
	if old.formula != settings.formula {
		set(&mut entries, "formula", string(settings.formula.as_ref()));
	}
	if kind == Some(WidgetType::CustomReport) && old.report_id != settings.report_id {
		set(&mut entries, "id", string(settings.report_id.as_ref()));
	}
	if kind == Some(WidgetType::BudgetAnalysis) && old.show_balance != settings.show_balance {
		set(
			&mut entries,
			"showBalance",
			settings.show_balance.map(Json::Bool),
		);
	}
	if let (Some(WidgetType::Spending), Some(new)) = (kind, &settings.spending)
		&& old.spending.as_ref() != Some(new)
	{
		check_spending(new)?;
		write_spending(&mut entries, old.spending.as_ref(), new);
	}
	if let (Some(old), Some(new)) = (&old.monte_carlo, &settings.monte_carlo)
		&& old.lump_sums != new.lump_sums
	{
		let value = lump_sums_json(parsed.as_ref(), &old.lump_sums, &new.lump_sums)?;
		set(&mut entries, "lumpSums", Some(value));
	}
	if kind == Some(WidgetType::BalanceForecast) && old.lines != settings.lines {
		write_lines(&mut entries, parsed.as_ref(), settings.lines.as_deref())?;
	}
	Ok(Some(Json::Object(entries).stringify()))
}

pub(crate) fn live_page<'a>(
	budget: &'a BudgetData,
	id: &str,
) -> Result<&'a DashboardPage, CoreError> {
	budget
		.dashboard_pages
		.get(&DashboardPageId::new(id))
		.filter(|page| !page.tombstone)
		.ok_or_else(|| CoreError::NotFound {
			entity: "dashboard",
			id: id.to_owned(),
		})
}

pub fn live_widget<'a>(budget: &'a BudgetData, id: &str) -> Result<&'a Widget, CoreError> {
	budget
		.widgets
		.get(&WidgetId::new(id))
		.filter(|widget| !widget.tombstone && widget.kind.is_some())
		.ok_or_else(|| CoreError::NotFound {
			entity: "widget",
			id: id.to_owned(),
		})
}

fn check_report(budget: &BudgetData, settings: &WidgetSettings) -> Result<(), CoreError> {
	let Some(id) = &settings.report_id else {
		return Err(CoreError::Invalid(
			"Choose the custom report this card shows.".to_owned(),
		));
	};
	let live = budget
		.custom_reports
		.get(&veritas_domain::CustomReportId::new(id.as_str()))
		.is_some_and(|row| !row.tombstone);
	if live {
		Ok(())
	} else {
		Err(CoreError::NotFound {
			entity: "custom report",
			id: id.clone(),
		})
	}
}

/// A new widget on `page`, as `dashboard-add-widget` inserts it. Settings
/// left at their defaults store `meta` as null, as Actual's add menu does;
/// a markdown card without text gets Actual's starter text.
pub fn add_widget(
	budget: &BudgetData,
	id: WidgetId,
	page: &str,
	kind: &str,
	(x, y, width, height): (i64, i64, i64, i64),
	settings: &WidgetSettings,
) -> Result<Row, CoreError> {
	let page = live_page(budget, page)?;
	let known = WidgetType::parse(kind)
		.ok_or_else(|| CoreError::Invalid(format!("Actual has no {kind} card.")))?;
	let mut settings = settings.clone();
	if known == WidgetType::CustomReport {
		check_report(budget, &settings)?;
	}
	if known == WidgetType::Markdown && settings.content.is_none() {
		settings.content = Some(DEFAULT_MARKDOWN.to_owned());
	}
	let meta = write_settings(Some(known), None, &settings)?;
	let placed = place(Some(known), x, y, width, height);
	Ok(Row::Widget(Widget {
		id,
		kind: Some(kind.to_owned()),
		width: Some(placed.2),
		height: Some(placed.3),
		x: Some(placed.0),
		y: Some(placed.1),
		meta,
		page: Some(page.id.clone()),
		tombstone: false,
	}))
}

/// A frame clamped to the grid and the type's minimum size, as `x`, `y`,
/// `width` and `height`. A widget dragged above or left of the grid lands
/// on its edge.
pub(crate) fn place(
	kind: Option<WidgetType>,
	x: i64,
	y: i64,
	width: i64,
	height: i64,
) -> (i64, i64, i64, i64) {
	let (min_width, min_height) = kind.map_or((1, 1), WidgetType::minimum_size);
	let width = width.clamp(min_width, GRID_COLUMNS);
	let height = height.max(min_height);
	(x.clamp(0, GRID_COLUMNS - width), y.max(0), width, height)
}

pub fn set_widget_settings(
	budget: &BudgetData,
	id: &str,
	settings: &WidgetSettings,
) -> Result<Vec<Row>, CoreError> {
	let widget = live_widget(budget, id)?;
	let kind = widget
		.kind
		.as_deref()
		.and_then(WidgetType::parse)
		.ok_or_else(|| {
			CoreError::Invalid(
				"We can't change this kind of card's settings here, so change them in Actual."
					.to_owned(),
			)
		})?;
	if kind == WidgetType::CustomReport {
		check_report(budget, settings)?;
	}
	Ok(
		match write_settings(Some(kind), widget.meta.as_deref(), settings)? {
			Some(meta) => vec![Row::Widget(Widget {
				meta: Some(meta),
				..widget.clone()
			})],
			None => Vec::new(),
		},
	)
}

/// `dashboard-remove-widget`: the row is tombstoned.
pub fn remove_widget(budget: &BudgetData, id: &str) -> Result<Vec<Row>, CoreError> {
	let widget = live_widget(budget, id)?;
	Ok(vec![Row::Widget(Widget {
		tombstone: true,
		..widget.clone()
	})])
}

fn page_name(name: &str) -> Result<String, CoreError> {
	let name = name.trim();
	if name.is_empty() {
		return Err(CoreError::Invalid(
			"Enter a name for the dashboard.".to_owned(),
		));
	}
	Ok(name.to_owned())
}

/// `dashboard-create` appends the page one `SORT_INCREMENT` past the last
/// live page, or at `SORT_INCREMENT` when there is none
/// (`lc/server/dashboard/app.ts:111-124`, `shoveSortOrders` in
/// `lc/server/db/sort.ts:34-45`).
pub fn create_page(budget: &BudgetData, id: DashboardPageId, name: &str) -> Result<Row, CoreError> {
	let last = budget
		.dashboard_pages
		.values()
		.filter(|page| !page.tombstone)
		.map(|page| page.sort_order)
		.max_by(f64::total_cmp);
	Ok(Row::DashboardPage(DashboardPage {
		id,
		name: Some(page_name(name)?),
		tombstone: false,
		sort_order: last.unwrap_or(0.0) + SORT_INCREMENT,
	}))
}

/// `dashboard-rename`.
pub fn rename_page(budget: &BudgetData, id: &str, name: &str) -> Result<Vec<Row>, CoreError> {
	let page = live_page(budget, id)?;
	let name = page_name(name)?;
	if page.name.as_deref() == Some(name.as_str()) {
		return Ok(Vec::new());
	}
	Ok(vec![Row::DashboardPage(DashboardPage {
		name: Some(name),
		..page.clone()
	})])
}

/// `dashboard-move`: the page goes before `before`, or last when `before` is
/// `None`, and every live page is renumbered to `(index + 1) * 16384` in the
/// new order (`lc/server/dashboard/app.ts:149-190`). A deleted or unknown
/// page or target is `NotFound`, and moving a page before itself does
/// nothing. Only the pages whose `sort_order` changes are written; Actual
/// writes every page, which leaves the same values.
pub fn move_page(
	budget: &BudgetData,
	id: &str,
	before: Option<&str>,
) -> Result<Vec<Row>, CoreError> {
	let moved = live_page(budget, id)?;
	if let Some(before) = before {
		live_page(budget, before)?;
		if before == id {
			return Ok(Vec::new());
		}
	}
	let mut pages = live_pages(budget);
	pages.retain(|page| page.id != moved.id);
	let at = before
		.and_then(|before| pages.iter().position(|page| page.id.as_str() == before))
		.unwrap_or(pages.len());
	pages.insert(at, moved);
	let first = live_pages(budget).first().map(|page| page.id.clone());
	let pinned = (pages.first().map(|page| &page.id) != first.as_ref())
		.then(|| crate::own_cards::pinned(budget))
		.into_iter()
		.flatten();
	Ok(pages
		.into_iter()
		.zip(1_u32..)
		.map(|(page, place)| (page, f64::from(place) * SORT_INCREMENT))
		.filter(|(page, sort_order)| page.sort_order.total_cmp(sort_order).is_ne())
		.map(|(page, sort_order)| {
			Row::DashboardPage(DashboardPage {
				sort_order,
				..page.clone()
			})
		})
		.chain(pinned)
		.collect())
}

/// `dashboard-delete`: the page and its live widgets are tombstoned, and the
/// last page can't go.
pub fn delete_page(budget: &BudgetData, id: &str) -> Result<Vec<Row>, CoreError> {
	let page = live_page(budget, id)?;
	let live = budget
		.dashboard_pages
		.values()
		.filter(|page| !page.tombstone)
		.count();
	if live <= 1 {
		return Err(CoreError::Invalid(
			"You can't delete the last dashboard.".to_owned(),
		));
	}
	let mut rows = vec![Row::DashboardPage(DashboardPage {
		tombstone: true,
		..page.clone()
	})];
	rows.extend(
		budget
			.widgets
			.values()
			.filter(|widget| !widget.tombstone && widget.page.as_ref() == Some(&page.id))
			.map(|widget| {
				Row::Widget(Widget {
					tombstone: true,
					..widget.clone()
				})
			}),
	);
	rows.extend(crate::own_cards::removed_with(budget, &page.id));
	Ok(rows)
}

#[cfg(test)]
mod tests {
	use super::*;
	use crate::widgets::monte_carlo::MonteCarloLumpSum;

	fn meta(text: &str) -> Option<String> {
		Some(text.to_owned())
	}

	#[test]
	fn unchanged_settings_write_nothing() {
		let stored = r#"{"name":"Cash","future":{"x":1.50},"timeFrame":{"start":"2026-01","end":"2026-06","mode":"static"}}"#;
		let kind = Some(WidgetType::CashFlow);
		let settings = read_settings(kind, parse_meta(Some(stored)).unwrap().as_ref());
		assert_eq!(write_settings(kind, Some(stored), &settings).unwrap(), None);
	}

	#[test]
	fn a_change_touches_only_its_key_and_keeps_unknown_text() {
		let stored = r#"{"name":"Cash","future":{"x":1.50},"timeFrame":{"start":"2026-01","end":"2026-06","mode":"static"}}"#;
		let kind = Some(WidgetType::CashFlow);
		let mut settings = read_settings(kind, parse_meta(Some(stored)).unwrap().as_ref());
		settings.name = Some("Money".to_owned());
		settings.conditions_or = true;
		assert_eq!(
			write_settings(kind, Some(stored), &settings).unwrap(),
			meta(
				r#"{"name":"Money","future":{"x":1.50},"timeFrame":{"start":"2026-01","end":"2026-06","mode":"static"},"conditionsOp":"or"}"#
			)
		);
	}

	#[test]
	fn the_summary_type_lives_inside_its_content_text() {
		let stored = r#"{"content":"{\"type\":\"percentage\",\"divisorConditions\":[]}"}"#;
		let kind = Some(WidgetType::Summary);
		let mut settings = read_settings(kind, parse_meta(Some(stored)).unwrap().as_ref());
		assert_eq!(settings.summary.as_deref(), Some("percentage"));
		settings.summary = Some("sum".to_owned());
		assert_eq!(
			write_settings(kind, Some(stored), &settings).unwrap(),
			meta(r#"{"content":"{\"type\":\"sum\",\"divisorConditions\":[]}"}"#)
		);
	}

	#[test]
	fn lump_sums_are_written_key_by_key_and_new_ones_whole() {
		let stored = r#"{"currentAge":55,"taxModel":"bands","lumpSums":[{"id":"house","age":62,"amount":1.5e7,"note":"keep"},{"amount":5},{"age":70.5,"amount":250000.4}],"pots":[{"id":"isa","name":"ISA"},{"id":"spare","isSurplus":true,"accessAge":57}]}"#;
		let kind = Some(WidgetType::MonteCarlo);
		let mut settings = read_settings(kind, parse_meta(Some(stored)).unwrap().as_ref());
		let editor = settings.monte_carlo.clone().unwrap();
		assert!(editor.uses_tax_bands);
		assert_eq!(editor.current_age, 55.0);
		assert_eq!(editor.pots.len(), 2);
		assert_eq!(editor.pots[1].access_age, Some(57.0));
		assert_eq!(
			editor.lump_sums.len(),
			2,
			"the entry without an age is dropped"
		);
		assert_eq!(editor.lump_sums[1].id, "lump-sum-2");
		assert_eq!(editor.lump_sums[1].amount, 250_000.0);
		assert_eq!(write_settings(kind, Some(stored), &settings).unwrap(), None);

		let lump_sums = &mut settings.monte_carlo.as_mut().unwrap().lump_sums;
		lump_sums[0].source_pot_id = Some("isa".to_owned());
		lump_sums[0].tax_rate = 0.2;
		let mut added = lump_sums[1].clone();
		added.id = "car".to_owned();
		added.name = "Car".to_owned();
		added.age = 60.0;
		added.amount = 2_000_000.0;
		lump_sums.push(added);
		settings.monte_carlo.as_mut().unwrap().current_age = 99.0;
		assert_eq!(
			write_settings(kind, Some(stored), &settings).unwrap(),
			meta(
				r#"{"currentAge":55,"taxModel":"bands","lumpSums":[{"id":"house","age":62,"amount":1.5e7,"note":"keep","sourcePotId":"isa","taxRate":0.2},{"age":70.5,"amount":250000.4},{"id":"car","name":"Car","age":60,"amount":2000000,"adjustsWithInflation":true,"sourcePotId":null,"taxRate":0,"taxableFraction":0}],"pots":[{"id":"isa","name":"ISA"},{"id":"spare","isSurplus":true,"accessAge":57}]}"#
			),
			"only lump sums are written, never the plan facts beside them"
		);
	}

	#[test]
	fn lump_sum_amounts_read_within_the_runs_bounds_and_keep_their_text() {
		let stored = r#"{"lumpSums":[{"id":"big","age":60,"amount":1e20,"taxRate":5,"taxableFraction":-1},{"id":"negative","age":60,"amount":-5}]}"#;
		let kind = Some(WidgetType::MonteCarlo);
		let mut settings = read_settings(kind, parse_meta(Some(stored)).unwrap().as_ref());
		let amounts: Vec<f64> = settings
			.monte_carlo
			.as_ref()
			.unwrap()
			.lump_sums
			.iter()
			.map(|it| it.amount)
			.collect();
		assert_eq!(amounts, vec![100_000_000_000_000.0, 0.0]);
		let big = &settings.monte_carlo.as_ref().unwrap().lump_sums[0];
		assert_eq!(
			(big.tax_rate, big.taxable_fraction),
			(0.75, 0.0),
			"as the run reads them"
		);
		settings.monte_carlo.as_mut().unwrap().lump_sums[1].name = "Gift".to_owned();
		assert_eq!(
			write_settings(kind, Some(stored), &settings).unwrap(),
			meta(
				r#"{"lumpSums":[{"id":"big","age":60,"amount":1e20,"taxRate":5,"taxableFraction":-1},{"id":"negative","age":60,"amount":-5,"name":"Gift"}]}"#
			)
		);
	}

	#[test]
	fn a_typed_amount_is_saved_within_zero_and_the_maximum_as_actuals_editor_does() {
		let stored = r#"{"lumpSums":[{"id":"house","age":62,"amount":5000000}]}"#;
		let kind = Some(WidgetType::MonteCarlo);
		let mut settings = read_settings(kind, parse_meta(Some(stored)).unwrap().as_ref());
		settings.monte_carlo.as_mut().unwrap().lump_sums[0].amount = -500.0;
		assert_eq!(
			write_settings(kind, Some(stored), &settings).unwrap(),
			meta(r#"{"lumpSums":[{"id":"house","age":62,"amount":0}]}"#)
		);
		settings.monte_carlo.as_mut().unwrap().lump_sums[0].amount = 1e20;
		assert_eq!(
			write_settings(kind, Some(stored), &settings).unwrap(),
			meta(r#"{"lumpSums":[{"id":"house","age":62,"amount":100000000000000}]}"#)
		);
	}

	#[test]
	fn the_editors_defaults_and_notes_come_from_the_core() {
		use crate::widgets::monte_carlo::{LumpSumWarning, lump_sum_warning};
		let kind = Some(WidgetType::MonteCarlo);
		let read = |text: &str| {
			read_settings(kind, parse_meta(Some(text)).unwrap().as_ref())
				.monte_carlo
				.unwrap()
		};
		let plan = read(
			r#"{"currentAge":60,"targetAge":90,"pots":[{"id":"isa","name":"ISA"},{"id":"pension","accessAge":67}]}"#,
		);
		assert_eq!(plan.last_age, 89.0);
		assert_eq!(plan.new_lump_sum.age, 65.0, "a few years out");
		assert_eq!(plan.new_lump_sum.amount, 1_000_000.0);
		assert!(plan.new_lump_sum.id.is_empty() && plan.new_lump_sum.adjusts_with_inflation);
		let near_the_end = read(r#"{"currentAge":87,"targetAge":90}"#);
		assert_eq!(
			near_the_end.new_lump_sum.age, 89.0,
			"never past the last year"
		);

		let at = |age: f64, source: Option<&str>| MonteCarloLumpSum {
			age,
			source_pot_id: source.map(str::to_owned),
			..plan.new_lump_sum.clone()
		};
		assert_eq!(
			lump_sum_warning(&plan, &at(90.0, Some("pension"))),
			Some(LumpSumWarning::OutsidePlan {
				age: 90.0,
				current_age: 60.0,
				last_age: 89.0
			}),
			"outside the plan wins over a locked pot"
		);
		assert!(matches!(
			lump_sum_warning(&plan, &at(59.0, None)),
			Some(LumpSumWarning::OutsidePlan { .. })
		));
		assert_eq!(
			lump_sum_warning(&plan, &at(62.0, Some("pension"))),
			Some(LumpSumWarning::SourceLocked {
				pot_name: String::new(),
				access_age: 67.0,
				age: 62.0
			})
		);
		assert_eq!(lump_sum_warning(&plan, &at(67.0, Some("pension"))), None);
		assert_eq!(lump_sum_warning(&plan, &at(62.0, Some("isa"))), None);
		assert_eq!(lump_sum_warning(&plan, &at(62.0, Some("gone"))), None);
	}

	#[test]
	fn lump_sums_actuals_editor_would_never_save_are_refused() {
		let kind = Some(WidgetType::MonteCarlo);
		let fresh = read_settings(kind, None);
		let base = MonteCarloLumpSum {
			id: "a".to_owned(),
			name: String::new(),
			age: 65.0,
			amount: 1_000_000.0,
			adjusts_with_inflation: true,
			source_pot_id: None,
			tax_rate: 0.0,
			taxable_fraction: 0.0,
		};
		let write = |lump_sums: Vec<MonteCarloLumpSum>| {
			let mut settings = fresh.clone();
			settings.monte_carlo.as_mut().unwrap().lump_sums = lump_sums;
			write_settings(kind, None, &settings)
		};
		assert_eq!(
			write(vec![base.clone()]).unwrap(),
			meta(
				r#"{"lumpSums":[{"id":"a","name":"","age":65,"amount":1000000,"adjustsWithInflation":true,"sourcePotId":null,"taxRate":0,"taxableFraction":0}]}"#
			)
		);
		for broken in [
			MonteCarloLumpSum {
				id: String::new(),
				..base.clone()
			},
			MonteCarloLumpSum {
				age: f64::NAN,
				..base.clone()
			},
			MonteCarloLumpSum {
				amount: f64::NAN,
				..base.clone()
			},
			MonteCarloLumpSum {
				tax_rate: 0.8,
				..base.clone()
			},
			MonteCarloLumpSum {
				taxable_fraction: 1.5,
				..base.clone()
			},
		] {
			assert!(matches!(write(vec![broken]), Err(CoreError::Invalid(_))));
		}
		assert!(matches!(
			write(vec![base.clone(), base.clone()]),
			Err(CoreError::Invalid(_))
		));
		let unreadable = r#"{"returnModel":"lottery"}"#;
		let mut settings = read_settings(kind, parse_meta(Some(unreadable)).unwrap().as_ref());
		assert_eq!(settings.monte_carlo, None);
		settings.monte_carlo = fresh.monte_carlo.clone();
		assert_eq!(
			write_settings(kind, Some(unreadable), &settings).unwrap(),
			None
		);
		settings.monte_carlo.as_mut().unwrap().lump_sums = vec![base];
		assert!(matches!(
			write_settings(kind, Some(unreadable), &settings),
			Err(CoreError::Invalid(_))
		));
	}

	#[test]
	fn show_balance_reads_as_actuals_card_and_writes_a_boolean_in_place() {
		let kind = Some(WidgetType::BudgetAnalysis);
		let read = |stored: &str| {
			read_settings(kind, parse_meta(Some(stored)).unwrap().as_ref()).show_balance
		};
		assert_eq!(read(r#"{"name":"B"}"#), None);
		assert_eq!(read(r#"{"showBalance":null}"#), None);
		assert_eq!(read(r#"{"showBalance":false}"#), Some(false));
		assert_eq!(read(r#"{"showBalance":0}"#), Some(false));
		assert_eq!(read(r#"{"showBalance":"no"}"#), Some(true));
		assert_eq!(
			read_settings(
				Some(WidgetType::CashFlow),
				parse_meta(Some(r#"{"showBalance":false}"#))
					.unwrap()
					.as_ref()
			)
			.show_balance,
			None
		);

		let stored = r#"{"showBalance":"no","graphType":"Line","future":{"x":1.50}}"#;
		let mut settings = read_settings(kind, parse_meta(Some(stored)).unwrap().as_ref());
		assert_eq!(write_settings(kind, Some(stored), &settings).unwrap(), None);
		settings.show_balance = Some(false);
		assert_eq!(
			write_settings(kind, Some(stored), &settings).unwrap(),
			meta(r#"{"showBalance":false,"graphType":"Line","future":{"x":1.50}}"#)
		);
		settings.show_balance = None;
		assert_eq!(
			write_settings(kind, Some(stored), &settings).unwrap(),
			meta(r#"{"graphType":"Line","future":{"x":1.50}}"#)
		);
		let added = WidgetSettings {
			show_balance: Some(true),
			..WidgetSettings::default()
		};
		assert_eq!(
			write_settings(kind, None, &added).unwrap(),
			meta(r#"{"showBalance":true}"#)
		);
	}

	fn line(
		id: &str,
		name: &str,
		accounts: Option<&[&str]>,
		conditions: Vec<Json>,
	) -> ForecastLineSetting {
		ForecastLineSetting {
			id: id.to_owned(),
			name: name.to_owned(),
			accounts: accounts.map(|list| list.iter().map(|id| (*id).to_owned()).collect()),
			conditions,
			conditions_or: false,
		}
	}

	/// `BalanceForecast.tsx:225-236` and `:474-483`: the first line is seeded
	/// from the card's own accounts and filters, and saving copies line 1 back
	/// up.
	#[test]
	fn saving_forecast_lines_mirrors_line_one_to_the_card() {
		let kind = Some(WidgetType::BalanceForecast);
		let stored = r#"{"name":"Cash","accounts":["chk"],"conditions":[],"conditionsOp":"and","yAxisBase":"Auto"}"#;
		let parsed = parse_meta(Some(stored)).unwrap();
		let mut settings = read_settings(kind, parsed.as_ref());
		assert_eq!(settings.accounts, Some(vec!["chk".to_owned()]));
		assert_eq!(settings.lines, None);
		assert_eq!(write_settings(kind, Some(stored), &settings).unwrap(), None);
		let rent = condition("amount", "lt", Json::Number("0".to_owned()), None).unwrap();
		settings.lines = Some(vec![
			line("a", "  ", None, vec![rent.clone()]),
			line("b", "Checking", Some(&["chk"]), Vec::new()),
		]);
		let written = write_settings(kind, Some(stored), &settings)
			.unwrap()
			.unwrap();
		assert_eq!(
			written,
			format!(
				r#"{{"name":"Cash","conditions":[{rent}],"conditionsOp":"and","yAxisBase":"Auto","series":[{{"id":"a","name":"Line 1","conditions":[{rent}],"conditionsOp":"and"}},{{"id":"b","name":"Checking","accounts":["chk"],"conditions":[],"conditionsOp":"and"}}]}}"#,
				rent = rent.stringify()
			),
			"line 1 has no accounts, so the card's accounts go too: absent is every account"
		);
		let reread = read_settings(kind, parse_meta(Some(&written)).unwrap().as_ref());
		assert_eq!(reread.lines.as_ref().map(Vec::len), Some(2));
		assert_eq!(reread.accounts, None);
		assert_eq!(write_settings(kind, Some(&written), &reread).unwrap(), None);
	}

	#[test]
	fn a_saved_line_keeps_keys_veritas_doesnt_edit() {
		let kind = Some(WidgetType::BalanceForecast);
		let stored = r#"{"series":[{"id":"a","name":"Mine","color":"teal","conditions":[],"conditionsOp":"and"}]}"#;
		let mut settings = read_settings(kind, parse_meta(Some(stored)).unwrap().as_ref());
		settings.lines.as_mut().unwrap()[0].name = " Ours ".to_owned();
		assert_eq!(
			write_settings(kind, Some(stored), &settings)
				.unwrap()
				.unwrap(),
			r#"{"series":[{"id":"a","name":"Ours","color":"teal","conditions":[],"conditionsOp":"and"}],"conditions":[],"conditionsOp":"and"}"#
		);
	}

	#[test]
	fn an_unedited_line_keeps_its_stored_text_byte_for_byte() {
		let kind = Some(WidgetType::BalanceForecast);
		let kept = r##"{"id":"b","name":"  ","accounts":[],"conditions":[{"field":"notes","op":"hasTags","value":"#trip","type":"string","customName":"Trip"}],"conditionsOp":"or","weight":1.50}"##;
		let stored = format!(
			r#"{{"accounts":["chk"],"series":[{{"id":"a","name":"One","accounts":["chk"],"conditions":[],"conditionsOp":"and"}},{kept}]}}"#
		);
		let mut settings = read_settings(kind, parse_meta(Some(&stored)).unwrap().as_ref());
		let lines = settings.lines.as_mut().unwrap();
		lines[0].accounts = None;
		let written = write_settings(kind, Some(&stored), &settings)
			.unwrap()
			.unwrap();
		assert!(written.contains(kept), "{written}");
		assert_eq!(
			written,
			format!(
				r#"{{"series":[{{"id":"a","name":"One","conditions":[],"conditionsOp":"and"}},{kept}],"conditions":[],"conditionsOp":"and"}}"#
			),
			"Clear account limit removes the key on the line and, through the copy, on the card"
		);
	}

	#[test]
	fn lines_veritas_cant_read_are_never_replaced() {
		let kind = Some(WidgetType::BalanceForecast);
		let stored = r#"{"series":[{"id":"a","conditions":[],"conditionsOp":"and"}]}"#;
		let mut settings = read_settings(kind, parse_meta(Some(stored)).unwrap().as_ref());
		assert_eq!(settings.lines, None);
		settings.name = Some("Renamed".to_owned());
		assert_eq!(
			write_settings(kind, Some(stored), &settings)
				.unwrap()
				.unwrap(),
			r#"{"series":[{"id":"a","conditions":[],"conditionsOp":"and"}],"name":"Renamed"}"#
		);
		settings.lines = Some(vec![line("b", "Line 1", None, Vec::new())]);
		assert!(matches!(
			write_settings(kind, Some(stored), &settings),
			Err(CoreError::Invalid(_))
		));
	}

	#[test]
	fn default_settings_store_null_meta() {
		assert_eq!(
			write_settings(Some(WidgetType::NetWorth), None, &WidgetSettings::default()).unwrap(),
			None
		);
	}

	#[test]
	fn conditions_are_saved_the_way_actuals_filter_editor_saves_them() {
		let made = condition(
			"amount",
			"gte",
			Json::Number("2000".to_owned()),
			Some(Json::parse(r#"{"outflow":true}"#).unwrap()),
		)
		.unwrap();
		assert_eq!(
			made.stringify(),
			r#"{"field":"amount","op":"gte","value":2000,"options":{"outflow":true},"type":"number"}"#
		);
		assert!(condition("bogus", "is", Json::Null, None).is_err());
	}

	fn page(id: &str, sort_order: f64, tombstone: bool) -> DashboardPage {
		DashboardPage {
			id: DashboardPageId::new(id),
			name: Some(id.to_owned()),
			tombstone,
			sort_order,
		}
	}

	fn created_sort_order(pages: &[DashboardPage]) -> f64 {
		let mut budget = BudgetData::empty(veritas_domain::BudgetType::Envelope);
		for page in pages {
			budget.dashboard_pages.insert(page.id.clone(), page.clone());
		}
		match create_page(&budget, DashboardPageId::new("new"), "New").unwrap() {
			Row::DashboardPage(page) => page.sort_order,
			other => panic!("created {other:?}"),
		}
	}

	#[test]
	fn a_new_page_goes_one_step_past_the_last_live_page_as_actual_26_12_does() {
		assert_eq!(created_sort_order(&[]), 16384.0);
		assert_eq!(
			created_sort_order(&[page("main", 16384.0, false), page("deep", 32768.0, false)]),
			49152.0
		);
		assert_eq!(
			created_sort_order(&[page("main", 16384.0, false), page("gone", 99999.0, true)]),
			32768.0,
			"a deleted page doesn't count"
		);
		assert_eq!(
			created_sort_order(&[page("old", 0.0, false)]),
			16384.0,
			"a NULL sort_order reads as 0, as JavaScript adds null"
		);
		assert_eq!(
			created_sort_order(&[
				page("main", 16384.0, false),
				page("older client", 1e9, false)
			]),
			1e9 + 16384.0
		);
	}

	fn moved(pages: &[DashboardPage], id: &str, before: Option<&str>) -> Vec<(String, f64)> {
		let mut budget = BudgetData::empty(veritas_domain::BudgetType::Envelope);
		for page in pages {
			budget.dashboard_pages.insert(page.id.clone(), page.clone());
		}
		move_page(&budget, id, before)
			.unwrap()
			.into_iter()
			.filter(|row| !matches!(row, Row::ReportCard(_)))
			.map(|row| match row {
				Row::DashboardPage(page) => (page.id.to_string(), page.sort_order),
				other => panic!("moved {other:?}"),
			})
			.collect()
	}

	fn written(rows: &[(&str, f64)]) -> Vec<(String, f64)> {
		rows.iter()
			.map(|(id, sort_order)| ((*id).to_owned(), *sort_order))
			.collect()
	}

	#[test]
	fn a_move_renumbers_every_live_page_as_actual_26_12_does() {
		let three = [
			page("a", 16384.0, false),
			page("b", 32768.0, false),
			page("c", 49152.0, false),
		];
		assert_eq!(
			moved(&three, "c", Some("a")),
			written(&[("c", 16384.0), ("a", 32768.0), ("b", 49152.0)])
		);
		assert_eq!(
			moved(&three, "a", None),
			written(&[("b", 16384.0), ("c", 32768.0), ("a", 49152.0)])
		);
		assert_eq!(moved(&three, "b", Some("c")), Vec::new(), "already there");
		assert_eq!(moved(&three, "b", Some("b")), Vec::new());
		assert_eq!(
			moved(
				&[
					page("seeded", 0.0, false),
					page("old client", 1e9, false),
					page("z", 1e9, false),
					page("gone", 5.0, true),
				],
				"z",
				Some("old client")
			),
			written(&[("seeded", 16384.0), ("z", 32768.0), ("old client", 49152.0)]),
			"pages that tie are renumbered too, and a deleted page is skipped"
		);
	}

	#[test]
	fn a_move_refuses_a_deleted_or_unknown_page_or_target() {
		let mut budget = BudgetData::empty(veritas_domain::BudgetType::Envelope);
		for page in [page("a", 16384.0, false), page("gone", 32768.0, true)] {
			budget.dashboard_pages.insert(page.id.clone(), page);
		}
		for (id, before) in [
			("gone", None),
			("nope", Some("a")),
			("a", Some("gone")),
			("a", Some("nope")),
		] {
			assert!(
				matches!(
					move_page(&budget, id, before),
					Err(CoreError::NotFound { .. })
				),
				"{id} before {before:?}"
			);
		}
	}
}
