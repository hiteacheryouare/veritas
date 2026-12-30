//! R-REP-4: Actual's custom reports and dashboards on the all-features
//! fixture. Query rows are compared with Actual's own query engine through the
//! oracle (`report-rows`), live ranges with Actual's `getLiveRange` rules, and
//! saved reports must round-trip byte for byte.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod support;

use chrono::NaiveDate;
use serde_json::{Value, json};
use support::actual::{fixture, oracle};
use support::*;
use veritas_domain::{BudgetData, CoreError, CustomReportId, CustomReportRow, Money};
use veritas_reports::{
	BalanceType, CustomReport, GroupBy, Json, QueryRow, SortBy, WidgetContent, WidgetType,
	dashboards, evaluate_report, evaluate_report_until, place_widget, report_range, report_rows,
};

const ORACLE_TODAY: &str = "2026-11-09";

fn today() -> NaiveDate {
	NaiveDate::parse_from_str(ORACLE_TODAY, "%Y-%m-%d").unwrap()
}

fn all_features() -> BudgetData {
	fixture("all-features")
}

fn live_reports(budget: &BudgetData) -> Vec<CustomReport> {
	budget
		.custom_reports
		.values()
		.filter(|row| !row.tombstone)
		.map(|row| CustomReport::from_row(row).unwrap())
		.collect()
}

fn row_json(row: &QueryRow) -> Value {
	let id = |value: Option<String>| value.map_or(Value::Null, Value::String);
	json!({
		"account": id(row.account.as_ref().map(ToString::to_string)),
		"accountOffBudget": row.account_off_budget,
		"amount": row.amount.minor(),
		"category": id(row.category.as_ref().map(ToString::to_string)),
		"categoryGroup": id(row.category_group.as_ref().map(ToString::to_string)),
		"categoryGroupHidden": row.category_group_hidden,
		"categoryHidden": row.category_hidden,
		"categoryIncome": row.category_income,
		"date": row.date,
		"payee": id(row.payee.as_ref().map(ToString::to_string)),
		"transferAccount": id(row.transfer_account.as_ref().map(ToString::to_string)),
	})
}

fn sorted(values: Vec<Value>) -> Vec<String> {
	let mut keys: Vec<String> = values.iter().map(Value::to_string).collect();
	keys.sort();
	keys
}

/// `report-rows` from the oracle, or `None` when it isn't installed.
fn oracle_rows(requests: &Value) -> Option<Value> {
	oracle("report-rows", "all-features", requests, ORACLE_TODAY)
}

#[test]
fn r_rep_4_query_rows_match_actuals_query_engine() {
	let budget = all_features();
	let mut reports = live_reports(&budget);
	assert_eq!(reports.len(), 2, "all-features has two custom reports");
	let base = reports[1].clone();
	for (index, (interval, conditions, or)) in [
		(veritas_reports::Interval::Yearly, "[]", false),
		(veritas_reports::Interval::Quarterly, "[]", false),
		(veritas_reports::Interval::Weekly, "[]", false),
		(veritas_reports::Interval::Daily, r#"[{"field":"amount","op":"lt","value":-5000,"type":"number"}]"#, false),
		(veritas_reports::Interval::Monthly, r#"[{"field":"notes","op":"contains","value":"PAYMENT","type":"string"},{"field":"category","op":"is","value":null,"type":"id"}]"#, true),
		(veritas_reports::Interval::Monthly, r#"[{"field":"account","op":"isNot","value":"0a1c000f-c328-42b8-8966-a4be59a2504b","type":"id"},{"field":"amount","op":"gte","value":2000,"type":"number","options":{"outflow":true}}]"#, false),
		(veritas_reports::Interval::Monthly, r#"[{"field":"transfer","op":"is","value":true,"type":"boolean"},{"field":"date","op":"is","value":"2026-03","type":"date"}]"#, true),
	]
	.into_iter()
	.enumerate()
	{
		let mut variant = base.clone();
		variant.id = CustomReportId::new(format!("variant-{index}"));
		variant.interval = interval;
		variant.conditions = Json::parse(conditions).unwrap().as_array().unwrap().to_vec();
		variant.conditions_or = or;
		variant.row.conditions = Some(conditions.to_owned());
		reports.push(variant);
	}
	let mut requests = Vec::new();
	let mut ours = Vec::new();
	for report in &reports {
		let (start, end) = report_range(report, &budget, today(), 0).unwrap();
		let interval = format!("{:?}", report.interval);
		let conditions: Value =
			serde_json::from_str(report.row.conditions.as_deref().unwrap_or("[]")).unwrap();
		requests.push(json!({
			"id": report.id.to_string(),
			"startDate": start,
			"endDate": end,
			"interval": interval,
			"conditions": conditions,
			"conditionsOp": if report.conditions_or { "or" } else { "and" },
		}));
		let (assets, debts) = report_rows(&budget, report, &start, &end).unwrap();
		assert!(
			!assets.is_empty() || !debts.is_empty(),
			"{} has rows",
			report.name
		);
		ours.push((report.id.clone(), assets, debts));
	}
	let Some(theirs) = oracle_rows(&Value::Array(requests)) else {
		return;
	};
	for (id, assets, debts) in ours {
		let expected = &theirs[id.as_str()];
		for (side, rows) in [("assets", assets), ("debts", debts)] {
			let actual = sorted(rows.iter().map(row_json).collect());
			let wanted = sorted(expected[side].as_array().unwrap().clone());
			assert_eq!(actual, wanted, "{id} {side}");
		}
	}
}

fn named<'a, T>(
	items: impl Iterator<Item = &'a T>,
	name: &str,
	pick: impl Fn(&T) -> (&str, String),
) -> String
where
	T: 'a,
{
	items
		.map(pick)
		.find(|(item, _)| *item == name)
		.map(|(_, id)| id)
		.unwrap_or_else(|| panic!("all-features has {name}"))
}

/// Every condition op Actual's filter bar offers, each run alone through
/// `conditionsToAQL` and the AQL compiler, against Veritas's filter.
#[test]
fn r_rep_4_every_filter_condition_matches_actuals_query() {
	let budget = all_features();
	let base = live_reports(&budget)[1].clone();
	let payee = named(budget.payees.values(), "Corner Grocer", |p| {
		(p.name.as_str(), p.id.to_string())
	});
	let category = named(budget.categories.values(), "Groceries", |c| {
		(c.name.as_str(), c.id.to_string())
	});
	let group = named(budget.category_groups.values(), "Everyday", |g| {
		(g.name.as_str(), g.id.to_string())
	});
	let account = named(budget.accounts.values(), "Checking", |a| {
		(a.name.as_str(), a.id.to_string())
	});
	let cases = vec![
		json!([{"field": "payee", "op": "contains", "value": "grocer", "type": "id"}]),
		json!([{"field": "payee", "op": "doesNotContain", "value": "grocer", "type": "id"}]),
		json!([{"field": "payee", "op": "matches", "value": "^Corner", "type": "id"}]),
		json!([{"field": "payee", "op": "matches", "value": "grocer", "type": "id"}]),
		json!([{"field": "payee", "op": "contains", "value": "checking", "type": "id"}]),
		json!([{"field": "payee", "op": "is", "value": null, "type": "id"}]),
		json!([{"field": "payee", "op": "isNot", "value": payee, "type": "id"}]),
		json!([{"field": "payee", "op": "oneOf", "value": [payee, null], "type": "id"}]),
		json!([{"field": "payee", "op": "notOneOf", "value": [payee], "type": "id"}]),
		json!([{"field": "category", "op": "contains", "value": "din", "type": "id"}]),
		json!([{"field": "category", "op": "is", "value": null, "type": "id"}]),
		json!([{"field": "category", "op": "isNot", "value": null, "type": "id"}]),
		json!([{"field": "category", "op": "notOneOf", "value": [category], "type": "id"}]),
		json!([{"field": "category", "op": "oneOf", "value": [], "type": "id"}]),
		json!([{"field": "category_group", "op": "is", "value": group, "type": "id"}]),
		json!([{"field": "category_group", "op": "contains", "value": "every", "type": "id"}]),
		json!([{"field": "account", "op": "onBudget", "value": null, "type": "id"}]),
		json!([{"field": "account", "op": "offBudget", "value": null, "type": "id"}]),
		json!([{"field": "account", "op": "contains", "value": "card", "type": "id"}]),
		json!([{"field": "account", "op": "matches", "value": "^Old", "type": "id"}]),
		json!([{"field": "account", "op": "is", "value": account, "type": "id"}]),
		json!([{"field": "notes", "op": "contains", "value": "#REIM", "type": "string"}]),
		json!([{"field": "notes", "op": "doesNotContain", "value": "payment", "type": "string"}]),
		json!([{"field": "notes", "op": "is", "value": "", "type": "string"}]),
		json!([{"field": "notes", "op": "isNot", "value": "Weekly shop", "type": "string"}]),
		json!([{"field": "notes", "op": "matches", "value": "^card", "type": "string"}]),
		json!([{"field": "notes", "op": "hasTags", "value": "#reimbursable", "type": "string"}]),
		json!([{"field": "notes", "op": "hasAnyTag", "value": "#vacation #reimbursable", "type": "string"}]),
		json!([{"field": "notes", "op": "hasTags", "value": "#Vacation", "type": "string"}]),
		json!([{"field": "notes", "op": "hasTags", "value": "###", "type": "string"}]),
		json!([{"field": "notes", "op": "oneOf", "value": ["refund"], "type": "string"}]),
		json!([{"field": "imported_payee", "op": "is", "value": "", "type": "string"}]),
		json!([{"field": "imported_payee", "op": "isNot", "value": "skyair", "type": "string"}]),
		json!([{"field": "imported_payee", "op": "oneOf", "value": ["", "SkyAir"], "type": "string"}]),
		json!([{"field": "amount", "op": "isapprox", "value": -12000, "type": "number"}]),
		json!([{"field": "amount", "op": "isbetween", "value": {"num1": -100, "num2": -5000}, "type": "number"}]),
		json!([{"field": "amount", "op": "is", "value": 1299, "type": "number", "options": {"inflow": true}}]),
		json!([{"field": "amount", "op": "lt", "value": 5000, "type": "number", "options": {"outflow": true}}]),
		json!([{"field": "amount", "op": "isapprox", "value": 5000, "type": "number", "options": {"outflow": true}}]),
		json!([{"field": "date", "op": "isapprox", "value": "2026-03-15", "type": "date"}]),
		json!([{"field": "date", "op": "is", "value": "2026", "type": "date"}]),
		json!([{"field": "date", "op": "gt", "value": "2026-06-01", "type": "date"}]),
		json!([{"field": "date", "op": "lte", "value": "2026-01-31", "type": "date"}]),
		json!([{"field": "date", "op": "is", "value": {"start": "2026-01-25", "frequency": "monthly", "interval": 1, "endMode": "never"}, "type": "date"}]),
		json!([{"field": "date", "op": "isapprox", "value": {"start": "2025-12-01", "frequency": "weekly", "interval": 2, "endMode": "never"}, "type": "date"}]),
		json!([{"field": "cleared", "op": "is", "value": false, "type": "boolean"}]),
		json!([{"field": "reconciled", "op": "is", "value": true, "type": "boolean"}]),
		json!([{"field": "transfer", "op": "is", "value": false, "type": "boolean"}]),
		json!([{"field": "parent", "op": "is", "value": false, "type": "boolean"}]),
		json!([
			{"field": "notes", "op": "oneOf", "value": ["x"], "type": "string"},
			{"field": "saved", "op": "is", "value": "anything", "type": "saved"},
			{"field": "payee", "op": "is", "value": payee, "type": "id", "customName": "Mine"}
		]),
	];
	let mut requests = Vec::new();
	let mut ours = Vec::new();
	for (index, conditions) in cases.iter().enumerate() {
		for or in [false, true] {
			let mut variant = base.clone();
			variant.id = CustomReportId::new(format!("filter-{index}-{or}"));
			variant.interval = veritas_reports::Interval::Daily;
			variant.conditions = Json::parse(&conditions.to_string())
				.unwrap()
				.as_array()
				.unwrap()
				.to_vec();
			variant.conditions_or = or;
			let (start, end) = ("2025-01-01", "2026-12-31");
			requests.push(json!({
				"id": variant.id.to_string(),
				"startDate": start,
				"endDate": end,
				"interval": "Daily",
				"conditions": conditions,
				"conditionsOp": if or { "or" } else { "and" },
			}));
			let (assets, debts) = report_rows(&budget, &variant, start, end)
				.unwrap_or_else(|error| panic!("{conditions}: {error}"));
			ours.push((variant.id.clone(), conditions.clone(), assets, debts));
			if conditions.as_array().unwrap().len() == 1 {
				break;
			}
		}
	}
	let Some(theirs) = oracle_rows(&Value::Array(requests)) else {
		return;
	};
	for (id, conditions, assets, debts) in ours {
		let expected = &theirs[id.as_str()];
		for (side, rows) in [("assets", assets), ("debts", debts)] {
			let actual = sorted(rows.iter().map(row_json).collect());
			let wanted = sorted(expected[side].as_array().unwrap().clone());
			assert_eq!(actual, wanted, "{conditions} {side}");
		}
	}
}

#[test]
fn r_rep_4_saved_reports_round_trip_byte_for_byte() {
	let budget = all_features();
	for row in budget.custom_reports.values() {
		let report = CustomReport::from_row(row).unwrap();
		assert_eq!(&report.to_row(), row, "{} round trip", row.id);
	}
	let row = budget.custom_reports.values().next().unwrap();
	let mut report = CustomReport::from_row(row).unwrap();
	report.name = "Groceries and dining".to_owned();
	let saved = report.to_row();
	assert_eq!(saved.name.as_deref(), Some("Groceries and dining"));
	assert_eq!(
		CustomReportRow {
			name: row.name.clone(),
			..saved.clone()
		},
		row.clone(),
		"only the edited column changes"
	);

	report
		.conditions
		.push(Json::parse(r#"{"field":"amount","op":"lt","value":-500,"type":"number"}"#).unwrap());
	report.sort_by = SortBy::Name;
	let saved = report.to_row();
	assert_eq!(
		saved.conditions.as_deref(),
		Some(
			r#"[{"field":"category","op":"oneOf","value":["fc093a41-2d11-4d98-a211-e5db92205f23","fffcd498-80e7-4984-b378-87cee6b5625c"],"type":"id"},{"field":"amount","op":"lt","value":-500,"type":"number"}]"#
		)
	);
	assert_eq!(saved.sort_by.as_deref(), Some("name"));
	assert_eq!(saved.metadata, row.metadata);
}

/// A report row with every column unset, as a fresh `custom_reports` row
/// with SQL defaults left out.
fn blank_report() -> CustomReportRow {
	CustomReportRow {
		id: CustomReportId::new("blank"),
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

fn live_report(range: &str, include_current: bool) -> CustomReport {
	CustomReport::from_row(&CustomReportRow {
		id: CustomReportId::new("r"),
		date_static: Some(0),
		date_range: Some(range.to_owned()),
		include_current: Some(i64::from(include_current)),
		..blank_report()
	})
	.unwrap()
}

#[test]
fn r_rep_4_live_ranges_follow_get_live_range() {
	let mut book = Book::new();
	book.account("CHK", false);
	book.row("first", "CHK", "2025-02-14", -100);
	book.row("last", "CHK", "2026-10-30", -100);
	let range = |name: &str, include: bool| {
		let (start, end) =
			report_range(&live_report(name, include), &book.budget, today(), 0).unwrap();
		format!("{start} {end}")
	};
	assert_eq!(range("Last 6 months", false), "2026-05-01 2026-10-31");
	assert_eq!(range("Last 6 months", true), "2026-05-01 2026-11-30");
	assert_eq!(range("Last 12 months", false), "2025-11-01 2026-10-31");
	assert_eq!(range("This month", false), "2026-11-01 2026-11-30");
	assert_eq!(range("Last month", false), "2026-10-01 2026-10-31");
	assert_eq!(
		range("Last month", true),
		"2026-10-01 2026-11-30",
		"the stored flag still counts"
	);
	assert_eq!(range("This week", false), "2026-11-08 2026-11-14");
	assert_eq!(range("Last week", false), "2026-11-01 2026-11-07");
	assert_eq!(range("Year to date", false), "2026-01-01 2026-11-09");
	assert_eq!(
		range("Last year", false),
		"2025-02-14 2025-12-31",
		"clamped to the first row"
	);
	assert_eq!(range("Prior year to date", false), "2025-02-14 2025-11-09");
	assert_eq!(range("Current quarter", false), "2026-10-01 2026-12-31");
	assert_eq!(range("Previous quarter", false), "2026-07-01 2026-09-30");
	assert_eq!(range("Last 30 days", false), "2026-10-11 2026-11-09");
	assert_eq!(range("All time", false), "2025-02-14 2026-10-30");
}

fn spending_report(group_by: &str, balance: &str, sort: &str) -> CustomReportRow {
	CustomReportRow {
		id: CustomReportId::new("spend"),
		start_date: Some("2027-01-01".to_owned()),
		end_date: Some("2027-02-28".to_owned()),
		date_static: Some(1),
		mode: Some("total".to_owned()),
		group_by: Some(group_by.to_owned()),
		balance_type: Some(balance.to_owned()),
		sort_by: Some(sort.to_owned()),
		interval: Some("Monthly".to_owned()),
		show_hidden: Some(0),
		show_offbudget: Some(0),
		show_uncategorized: Some(1),
		..blank_report()
	}
}

fn totals(data: &veritas_reports::ReportData) -> Vec<(String, i64)> {
	data.groups
		.iter()
		.map(|group| (group.name.clone(), group.balances.total_debts.minor()))
		.collect()
}

#[test]
fn r_rep_4_payment_by_category_uses_actuals_buckets_filters_and_sort() {
	let mut book = master();
	book.budget
		.categories
		.get_mut(&cat("Car purchase"))
		.unwrap()
		.hidden = true;
	book.row("U", "CHK", "2027-01-22", -700);
	let report = CustomReport::from_row(&spending_report("Category", "Payment", "desc")).unwrap();
	assert_eq!(report.balance_type, BalanceType::TotalDebts);
	let data = evaluate_report(&book.budget, &report, today(), 0).unwrap();
	assert_eq!(
		totals(&data),
		[
			("Loan principal", -32_000),
			("Savings", -20_000),
			("Transfers", -10_000),
			("Loan interest", -8_000),
			("Groceries", -7_500),
			("Clothing", -4_000),
			("Uncategorized", -1_900),
		]
		.map(|(name, amount)| (name.to_owned(), amount))
	);
	assert_eq!(data.totals.total_debts.minor(), -83_400);
	assert_eq!(data.intervals.len(), 2);
	assert_eq!(data.intervals[0].interval.start, "2027-01-01");
	assert_eq!(data.intervals[0].interval.end, "2027-01-31");
	assert_eq!(data.intervals[1].interval.end, "2027-02-28");
	assert_eq!(
		data.intervals[1].interval.balances.total_debts.minor(),
		-12_500
	);
}

#[test]
fn r_rep_4_hidden_and_off_budget_rows_appear_when_asked() {
	let mut book = master();
	book.budget
		.categories
		.get_mut(&cat("Car purchase"))
		.unwrap()
		.hidden = true;
	let mut row = spending_report("Category", "Payment", "asc");
	row.show_hidden = Some(1);
	row.show_offbudget = Some(1);
	let data = evaluate_report(
		&book.budget,
		&CustomReport::from_row(&row).unwrap(),
		today(),
		0,
	)
	.unwrap();
	let car = data
		.groups
		.iter()
		.find(|group| group.name == "Car purchase")
		.unwrap();
	assert_eq!(car.balances.total_debts.minor(), -50_000);
	assert_eq!(
		data.groups.first().map(|g| g.name.as_str()),
		Some("Uncategorized"),
		"asc on debts runs the smallest payments first"
	);
}

#[test]
fn r_rep_4_net_by_group_and_name_sort() {
	let book = master();
	let row = spending_report("Group", "Net", "name");
	let report = CustomReport::from_row(&row).unwrap();
	assert_eq!(report.group_by, GroupBy::Group);
	let data = evaluate_report(&book.budget, &report, today(), 0).unwrap();
	let names: Vec<_> = data
		.groups
		.iter()
		.map(|group| group.name.as_str())
		.collect();
	let mut sorted = names.clone();
	sorted.sort_by_key(|name| name.to_lowercase());
	assert_eq!(names, sorted);
	let income = data
		.groups
		.iter()
		.find(|group| group.name == "Income")
		.unwrap();
	assert_eq!(income.balances.total_totals.minor(), 600_000);
	assert_eq!(
		data.totals.total_totals,
		Money::from_minor(data.totals.total_assets.minor() + data.totals.total_debts.minor())
	);
}

#[test]
fn r_rep_4_unsupported_settings_say_so_instead_of_guessing() {
	let book = master();
	let budgeted =
		CustomReport::from_row(&spending_report("Category", "Budgeted", "desc")).unwrap();
	assert!(evaluate_report(&book.budget, &budgeted, today(), 0).is_err());
	let mut row = spending_report("Category", "Payment", "desc");
	row.conditions = Some(r#"[{"field":"payee_name","op":"is","value":"x"}]"#.to_owned());
	let payee_name = CustomReport::from_row(&row).unwrap();
	assert!(evaluate_report(&book.budget, &payee_name, today(), 0).is_err());
}

#[test]
fn a_report_with_settings_we_dont_know_names_the_setting() {
	let refused = |row: &CustomReportRow| match CustomReport::from_row(row) {
		Err(CoreError::Invalid(message)) => message,
		other => panic!("{other:?}"),
	};
	let row = spending_report("Category", "Payment", "desc");
	let mut group_by = row.clone();
	group_by.group_by = Some("Weather".to_owned());
	assert_eq!(
		refused(&group_by),
		"This report's Group by setting is one we don't know, so we can't show it."
	);
	let mut balance = row.clone();
	balance.balance_type = Some("Weather".to_owned());
	assert_eq!(
		refused(&balance),
		"This report's Balance setting is one we don't know, so we can't show it."
	);
	let mut interval = row.clone();
	interval.interval = Some("Hourly".to_owned());
	assert_eq!(
		refused(&interval),
		"This report's Interval setting is one we don't know, so we can't show it."
	);
	let mut sort_by = row.clone();
	sort_by.sort_by = Some("color".to_owned());
	assert_eq!(
		refused(&sort_by),
		"This report's Sort by setting is one we don't know, so we can't show it."
	);
	for conditions in ["not json", r#"{"field":"notes"}"#] {
		let mut filters = row.clone();
		filters.conditions = Some(conditions.to_owned());
		assert_eq!(
			refused(&filters),
			"We can't read this report's filters, so we can't show it."
		);
	}
	assert!(matches!(
		veritas_reports::parse_meta(Some("{not json")),
		Err(CoreError::Invalid(message)) if message == "We can't read this card's saved settings, so we can't show it. Remove the card and add it again."
	));
}

#[test]
fn r_rep_4_dashboards_keep_unknown_widgets_as_placeholders() {
	let budget = all_features();
	let pages = dashboards(&budget).unwrap();
	let names: Vec<_> = pages.iter().map(|page| page.name.as_str()).collect();
	assert_eq!(names, ["Main", "Deep dive"]);
	let deep = &pages[1];
	assert_eq!(deep.widgets.len(), 10);
	assert!(deep.widgets.iter().any(|widget| widget.content
		== WidgetContent::Placeholder {
			kind: "future-widget-card".to_owned()
		}));
	assert!(deep.widgets.iter().any(|widget| widget.content
		== WidgetContent::CustomReport(CustomReportId::new(
			"c7eaad37-4a0f-4f44-8c5e-ca30ff232dd2"
		))));
	assert!(deep.widgets.iter().any(|widget| matches!(
		&widget.content,
		WidgetContent::Markdown { align: Some(align), .. } if align == "left"
	)));
	let first = &deep.widgets[0];
	assert_eq!((first.x, first.y, first.width, first.height), (0, 0, 8, 2));
	assert!(
		pages[0]
			.widgets
			.iter()
			.filter(|widget| !matches!(widget.content, WidgetContent::OwnCard(_)))
			.all(|widget| widget.y >= 0 && widget.x + widget.width <= 12)
	);

	let placeholder = budget
		.widgets
		.values()
		.find(|widget| widget.kind.as_deref() == Some("future-widget-card"))
		.unwrap();
	let moved = place_widget(placeholder, 11, 7, 1, 1).unwrap();
	assert_eq!(
		(moved.x, moved.y, moved.width, moved.height),
		(Some(11), Some(7), Some(1), Some(1))
	);
	assert_eq!(
		(&moved.kind, &moved.meta),
		(&placeholder.kind, &placeholder.meta),
		"untouched"
	);
	let sankey = budget
		.widgets
		.values()
		.find(|widget| widget.kind.as_deref() == Some("sankey-card"))
		.unwrap();
	let clamped = place_widget(sankey, 10, 0, 1, 1).unwrap();
	assert_eq!(
		(clamped.x, clamped.width, clamped.height),
		(Some(9), Some(3), Some(3))
	);
	assert_eq!(WidgetType::Sankey.minimum_size(), (3, 3));
	let pulled_back = place_widget(placeholder, -2, -1, 1, 1).unwrap();
	assert_eq!((pulled_back.x, pulled_back.y), (Some(0), Some(0)));
}

/// What a custom report's graph and legend draw, against Actual's own
/// `createCustomSpreadsheet`. The legend is the report's groups, in order,
/// under the names the core gives them. Actual's intervals also stack every
/// empty or hidden category at zero, which its graph never draws, so a chart
/// draws `groups` and never names a stacked key itself.
///
/// Empty rows count too: Actual 26.12 decides which rows a report may list
/// with `reportCategoryLists` (`spreadsheets/reportCategoryLists.ts`), so
/// "Show empty rows" never brings back a hidden category, one the category
/// conditions leave out, or an Uncategorized entry that is switched off
/// (G5). The last cases filter by category with empty rows shown.
#[test]
fn r_rep_4_legend_names_and_stacks_match_actuals_spreadsheet() {
	let budget = all_features();
	let cases = [
		(
			"Category", "Payment", "desc", "Monthly", false, false, true, true, false,
		),
		(
			"Category", "Payment", "desc", "Monthly", true, false, true, true, false,
		),
		(
			"Category", "Net", "name", "Monthly", false, true, false, false, false,
		),
		(
			"Category",
			"Net Payment",
			"asc",
			"Yearly",
			true,
			true,
			true,
			false,
			true,
		),
		(
			"Category", "Deposit", "budget", "Monthly", false, false, true, true, true,
		),
		(
			"Group", "Payment", "desc", "Monthly", false, false, true, true, false,
		),
		(
			"Group",
			"Net Deposit",
			"budget",
			"Monthly",
			true,
			true,
			false,
			true,
			false,
		),
		(
			"Account", "Net", "desc", "Monthly", false, false, true, true, false,
		),
		(
			"Payee", "Payment", "desc", "Monthly", false, false, true, false, true,
		),
		(
			"Category",
			"Payment",
			"desc",
			"Quarterly",
			false,
			false,
			true,
			true,
			false,
		),
		(
			"Group",
			"Net Deposit",
			"budget",
			"Quarterly",
			true,
			true,
			false,
			true,
			true,
		),
	];
	let gifts = "30470428-ba0a-4bfc-8c4a-ba901a52c302";
	let groceries = "fc093a41-2d11-4d98-a211-e5db92205f23";
	let everyday = budget
		.category_groups
		.values()
		.find(|group| group.name == "Everyday")
		.map(|group| group.id.to_string())
		.unwrap();
	let filtered = [
		(
			(
				"Category", "Payment", "desc", "Monthly", false, true, true, true, false,
			),
			json!([{"field": "category", "op": "oneOf", "value": [groceries, gifts], "type": "id"}]),
			false,
		),
		(
			(
				"Category", "Payment", "desc", "Monthly", true, true, true, true, false,
			),
			json!([{"field": "category", "op": "oneOf", "value": [groceries, gifts], "type": "id"}]),
			false,
		),
		(
			(
				"Category", "Net", "name", "Monthly", false, true, true, false, false,
			),
			json!([{"field": "category_group", "op": "is", "value": everyday, "type": "id"}, {"field": "notes", "op": "contains", "value": "a", "type": "string"}]),
			false,
		),
		(
			(
				"Category", "Payment", "desc", "Monthly", false, true, true, true, false,
			),
			json!([{"field": "category", "op": "is", "value": groceries, "type": "id"}, {"field": "amount", "op": "lt", "value": -5000, "type": "number"}]),
			true,
		),
		(
			(
				"Category", "Net", "desc", "Monthly", false, true, true, true, false,
			),
			json!([{"field": "category", "op": "is", "value": null, "type": "id"}]),
			false,
		),
		(
			(
				"Group", "Payment", "desc", "Monthly", true, true, true, true, false,
			),
			json!([{"field": "category", "op": "matches", "value": "^G", "type": "id"}]),
			false,
		),
		(
			(
				"Category", "Net", "desc", "Yearly", false, true, false, true, false,
			),
			json!([{"field": "category", "op": "doesNotContain", "value": "o", "type": "id"}]),
			false,
		),
		(
			(
				"Group", "Net", "desc", "Monthly", false, true, false, false, false,
			),
			json!([{"field": "category", "op": "is", "value": gifts, "type": "id"}]),
			false,
		),
	];
	let mut requests = Vec::new();
	let mut ours = Vec::new();
	for (
		index,
		(
			(group_by, balance, sort, interval, hidden, empty, uncategorized, off_budget, trim),
			conditions,
			or,
		),
	) in cases
		.into_iter()
		.map(|case| (case, json!([]), false))
		.chain(filtered)
		.enumerate()
	{
		let id = format!("legend-{index}");
		let row = CustomReportRow {
			id: CustomReportId::new(id.clone()),
			start_date: Some("2025-11-01".to_owned()),
			end_date: Some("2026-11-09".to_owned()),
			date_static: Some(1),
			mode: Some("time".to_owned()),
			group_by: Some(group_by.to_owned()),
			balance_type: Some(balance.to_owned()),
			sort_by: Some(sort.to_owned()),
			interval: Some(interval.to_owned()),
			graph_type: Some("StackedBarGraph".to_owned()),
			show_hidden: Some(i64::from(hidden)),
			show_empty: Some(i64::from(empty)),
			show_uncategorized: Some(i64::from(uncategorized)),
			show_offbudget: Some(i64::from(off_budget)),
			trim_intervals: Some(i64::from(trim)),
			conditions: Some(conditions.to_string()),
			conditions_op: Some(if or { "or" } else { "and" }.to_owned()),
			..blank_report()
		};
		let report = CustomReport::from_row(&row).unwrap();
		let balance_op = match report.balance_type {
			BalanceType::TotalDebts => "totalDebts",
			BalanceType::TotalAssets => "totalAssets",
			BalanceType::TotalTotals => "totalTotals",
			BalanceType::NetDebts => "netDebts",
			BalanceType::NetAssets => "netAssets",
			BalanceType::TotalBudgeted => "totalBudgeted",
		};
		let data = evaluate_report(&budget, &report, today(), 0).unwrap();
		requests.push(json!({
			"id": id,
			"type": "custom-report",
			"firstDayOfWeekIdx": "0",
			"meta": {
				"startDate": data.start, "endDate": data.end, "interval": interval,
				"groupBy": group_by, "balanceTypeOp": balance_op, "sortByOp": sort,
				"showHiddenCategories": hidden, "showEmpty": empty,
				"showUncategorized": uncategorized, "showOffBudget": off_budget,
				"trimIntervals": trim, "graphType": "StackedBarGraph",
				"conditions": conditions, "conditionsOp": if or { "or" } else { "and" },
			},
		}));
		let legend: Vec<Value> = data
			.groups
			.iter()
			.map(|group| {
				let key = if group.id.is_empty() {
					&group.name
				} else {
					&group.id
				};
				json!({"dataKey": key, "id": group.id, "name": group.name})
			})
			.collect();
		let stacked: Vec<Value> = data
			.intervals
			.iter()
			.map(|interval| {
				Value::Object(
					interval
						.stacked
						.iter()
						.map(|(key, amount)| (key.clone(), json!(amount.minor())))
						.collect(),
				)
			})
			.collect();
		ours.push((id, json!({"legend": legend, "stacked": stacked})));
	}
	let Some(theirs) = oracle(
		"widgets",
		"all-features",
		&Value::Array(requests),
		ORACLE_TODAY,
	) else {
		return;
	};
	for (id, ours) in ours {
		assert_eq!(ours, theirs[id.as_str()], "{id}");
	}
}

/// Actual 26.12's Quarterly interval: months are queried as for Monthly and
/// rolled up into quarters keyed by their first month
/// (`months.ts:466-487`, `custom-spreadsheet.ts:234-243`), so a quarter holds
/// exactly its three months, and a quarter the range starts or ends inside
/// still gets a column.
#[test]
fn r_rep_4_quarterly_rolls_months_up_into_quarters() {
	let budget = all_features();
	let report = |interval: &str| {
		CustomReport::from_row(&CustomReportRow {
			id: CustomReportId::new(format!("quarterly-{interval}")),
			start_date: Some("2025-11-01".to_owned()),
			end_date: Some("2026-11-09".to_owned()),
			date_static: Some(1),
			mode: Some("time".to_owned()),
			group_by: Some("Category".to_owned()),
			balance_type: Some("Net".to_owned()),
			interval: Some(interval.to_owned()),
			show_uncategorized: Some(1),
			show_offbudget: Some(1),
			..blank_report()
		})
		.unwrap()
	};
	let quarterly = evaluate_report(&budget, &report("Quarterly"), today(), 0).unwrap();
	let monthly = evaluate_report(&budget, &report("Monthly"), today(), 0).unwrap();

	let asked = std::cell::Cell::new(0);
	let stop_on_third = || {
		asked.set(asked.get() + 1);
		asked.get() >= 3
	};
	assert!(
		matches!(
			evaluate_report_until(&budget, &report("Monthly"), today(), 0, &stop_on_third),
			Err(CoreError::Cancelled)
		),
		"a closing window's cancel stops a report part way through"
	);
	assert_eq!(asked.get(), 3, "it stops at the first check that says so");
	let never = || false;
	assert_eq!(
		evaluate_report_until(&budget, &report("Monthly"), today(), 0, &never).unwrap(),
		monthly
	);

	let keys: Vec<&str> = quarterly
		.intervals
		.iter()
		.map(|interval| interval.interval.interval.as_str())
		.collect();
	assert_eq!(
		keys,
		["2025-10", "2026-01", "2026-04", "2026-07", "2026-10"]
	);
	assert_eq!(quarterly.totals, monthly.totals);

	let quarter_of = |month: &str| {
		let (year, month) = month.split_once('-').unwrap();
		let first = (month.parse::<u32>().unwrap() - 1) / 3 * 3 + 1;
		format!("{year}-{first:02}")
	};
	assert_eq!(quarterly.groups.len(), monthly.groups.len());
	for group in &quarterly.groups {
		let by_month = monthly
			.groups
			.iter()
			.find(|other| other.id == group.id && other.name == group.name)
			.unwrap();
		for interval in &group.intervals {
			let months: i64 = by_month
				.intervals
				.iter()
				.filter(|month| quarter_of(&month.interval) == interval.interval)
				.map(|month| month.balances.total_totals.minor())
				.sum();
			assert_eq!(
				interval.balances.total_totals.minor(),
				months,
				"{} in {}",
				group.name,
				interval.interval
			);
		}
	}
	let last = &quarterly.intervals[4].interval;
	assert_eq!(
		(last.start.as_str(), last.end.as_str()),
		("2026-10", "2026-11-09")
	);
	let first = &quarterly.intervals[0].interval;
	assert_eq!(first.start, "2025-11-01");
}
