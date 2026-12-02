//! PAR-6 and PAR-7 (docs/finance/parity-26-12.md): Fred's worked examples
//! for the balance forecast card's lines, contributors and posted
//! occurrences, on small hand-made budgets.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod support;

use chrono::NaiveDate;
use serde_json::{Value, json};
use support::{Book, RowExt};
use veritas_domain::{
	BudgetData, BudgetType, CivilDate, ConditionsOp, Money, Rule, RuleId, RuleStage, Schedule,
	ScheduleId,
};
use veritas_engine::EnvelopeSheet;
use veritas_reports::{BalanceForecastCard, ForecastContributor, Json, balance_forecast_card};

fn day(text: &str) -> NaiveDate {
	NaiveDate::parse_from_str(text, "%Y-%m-%d").unwrap()
}

fn rule(budget: &mut BudgetData, id: &str, conditions: Value, actions: Value) {
	budget.rules.insert(
		RuleId::new(id),
		Rule {
			id: RuleId::new(id),
			stage: RuleStage::Default,
			conditions_op: ConditionsOp::And,
			conditions_json: conditions.to_string(),
			actions_json: actions.to_string(),
			tombstone: false,
		},
	);
}

/// A bill stored the way `schedule/create` stores one, due next on `next`.
fn bill(budget: &mut BudgetData, id: &str, name: &str, next: &str, conditions: Value) {
	let rule_id = format!("{id}-rule");
	rule(
		budget,
		&rule_id,
		conditions,
		json!([{"op": "link-schedule", "value": id}]),
	);
	budget.schedules.insert(
		ScheduleId::new(id),
		Schedule {
			id: ScheduleId::new(id),
			name: Some(name.to_owned()),
			rule: RuleId::new(rule_id),
			posts_transaction: false,
			completed: false,
			next_date: Some(CivilDate::from(day(next))),
			tombstone: false,
		},
	);
}

fn once(account: &str, on: &str, amount: i64, payee: Option<&str>) -> Value {
	let mut conditions = vec![
		json!({"op": "is", "field": "account", "value": account}),
		json!({"op": "is", "field": "date", "value": on}),
		json!({"op": "is", "field": "amount", "value": amount}),
	];
	if let Some(payee) = payee {
		conditions.push(json!({"op": "is", "field": "payee", "value": payee}));
	}
	Value::Array(conditions)
}

fn card(budget: &BudgetData, meta: &Value, today: &str) -> BalanceForecastCard {
	let today = day(today);
	let sheet = EnvelopeSheet::compute(budget, CivilDate::from(today)).unwrap();
	let meta = Json::parse(&meta.to_string()).unwrap();
	balance_forecast_card(budget, &sheet, Some(&meta), today).unwrap()
}

fn ending(card: &BalanceForecastCard) -> i64 {
	card.points.last().unwrap().balance.minor()
}

fn rows(contributors: &[ForecastContributor]) -> Vec<(&str, i64, usize, bool)> {
	contributors
		.iter()
		.map(|row| {
			(
				row.name.as_str(),
				row.amount.minor(),
				row.count,
				row.is_transfer,
			)
		})
		.collect()
}

/// PAR-6's January: CHK 100000 and SAV 50000 before the 1st, groceries
/// entered on the 5th, and four bills still to come.
fn january() -> Book {
	let mut book = Book::new();
	book.account("CHK", false).account("SAV", false);
	book.payee("Grocer");
	book.row("chk-open", "CHK", "2026-12-01", 100_000);
	book.row("sav-open", "SAV", "2026-12-01", 50_000);
	book.row("groceries", "CHK", "2027-01-05", -5_000).payee =
		Some(veritas_domain::PayeeId::new("Grocer"));
	let budget = &mut book.budget;
	bill(
		budget,
		"paycheck",
		"Paycheck",
		"2027-01-15",
		once("CHK", "2027-01-15", 300_000, None),
	);
	bill(
		budget,
		"rent",
		"Rent",
		"2027-01-12",
		once("CHK", "2027-01-12", -150_000, None),
	);
	bill(
		budget,
		"savings",
		"Move to savings",
		"2027-01-20",
		once("CHK", "2027-01-20", -20_000, Some("payee-SAV")),
	);
	bill(
		budget,
		"gym",
		"Gym",
		"2027-01-25",
		once("CHK", "2027-01-25", -3_000, None),
	);
	book
}

fn january_meta(extra: Value) -> Value {
	let mut meta = json!({"timeFrame": {"start": "2027-01", "end": "2027-01", "mode": "static"}});
	for (key, value) in extra.as_object().unwrap() {
		meta[key] = value.clone();
	}
	meta
}

fn assert_identity(card: &BalanceForecastCard) {
	let summary = card.contributors.as_ref().unwrap();
	assert_eq!(
		summary
			.opening
			.checked_add(summary.recorded)
			.and_then(|sum| sum.checked_add(summary.scheduled))
			.unwrap(),
		summary.ending,
		"opening + recorded + scheduled = ending"
	);
	assert_eq!(summary.ending.minor(), ending(card));
}

#[test]
fn p6_1_a_transfer_between_included_accounts_nets_to_zero() {
	let book = january();
	let card = card(
		&book.budget,
		&january_meta(json!({"accounts": ["CHK", "SAV"]})),
		"2027-01-10",
	);
	let summary = card.contributors.as_ref().unwrap();
	assert_eq!(
		rows(&summary.inflows.rows),
		[("Paycheck", 300_000, 1, false)]
	);
	assert_eq!(
		rows(&summary.outflows.rows),
		[("Rent", -150_000, 1, false), ("Gym", -3_000, 1, false)]
	);
	assert_eq!(summary.internal_transfers, 1);
	assert_eq!(summary.opening, Money::from_minor(150_000));
	assert_eq!(summary.recorded, Money::from_minor(-5_000));
	assert_eq!(summary.scheduled, Money::from_minor(147_000));
	assert_eq!(summary.ending, Money::from_minor(292_000));
	assert_identity(&card);
	assert_eq!(card.scheduled, 4);
}

#[test]
fn p6_2_one_included_leg_keeps_the_transfer() {
	let book = january();
	let card = card(
		&book.budget,
		&january_meta(json!({"accounts": ["CHK"]})),
		"2027-01-10",
	);
	let summary = card.contributors.as_ref().unwrap();
	assert_eq!(
		rows(&summary.inflows.rows),
		[("Paycheck", 300_000, 1, false)]
	);
	assert_eq!(
		rows(&summary.outflows.rows),
		[
			("Rent", -150_000, 1, false),
			("Move to savings", -20_000, 1, true),
			("Gym", -3_000, 1, false),
		]
	);
	assert_eq!(summary.internal_transfers, 0);
	assert_eq!(summary.opening, Money::from_minor(100_000));
	assert_eq!(summary.scheduled, Money::from_minor(127_000));
	assert_eq!(summary.ending, Money::from_minor(222_000));
	assert_identity(&card);
}

#[test]
fn p6_3_a_leg_a_rule_moved_still_nets_and_counts_once() {
	let mut book = january();
	rule(
		&mut book.budget,
		"move-savings-leg",
		json!([{"op": "is", "field": "amount", "value": 20_000}]),
		json!([{"op": "set", "field": "date", "value": "2027-01-21"}]),
	);
	let card = card(
		&book.budget,
		&january_meta(json!({"accounts": ["CHK", "SAV"], "granularity": "Daily"})),
		"2027-01-10",
	);
	let summary = card.contributors.as_ref().unwrap();
	assert_eq!(summary.internal_transfers, 1);
	assert_eq!(summary.scheduled, Money::from_minor(147_000));
	assert_identity(&card);
	assert_eq!(card.scheduled, 4);
	let moved = |date: &str| {
		card.points
			.iter()
			.find(|point| point.date == date)
			.unwrap()
			.balance
			.minor()
	};
	assert_eq!(moved("2027-01-20") - moved("2027-01-19"), -20_000);
	assert_eq!(moved("2027-01-21") - moved("2027-01-20"), 20_000);
}

#[test]
fn p6_4_two_lines_each_end_on_their_own_and_the_headline_is_the_first() {
	let book = january();
	let meta = january_meta(json!({
		"series": [
			{"id": "both", "name": "All accounts", "accounts": ["CHK", "SAV"], "conditions": [], "conditionsOp": "and"},
			{"id": "chk", "name": "Checking", "accounts": ["CHK"], "conditions": [], "conditionsOp": "and"},
			{"id": "none", "name": "  ", "accounts": [], "conditions": [], "conditionsOp": "and"},
		],
		"accounts": ["CHK", "SAV"],
	}));
	let card = card(&book.budget, &meta, "2027-01-10");
	let ends: Vec<_> = card
		.lines
		.iter()
		.map(|line| {
			(
				line.name.as_str(),
				line.points.last().map(|point| point.balance.minor()),
			)
		})
		.collect();
	assert_eq!(
		ends,
		[
			("All accounts", Some(292_000)),
			("Checking", Some(222_000)),
			("Line 3", None),
		]
	);
	assert_eq!(ending(&card), 292_000);
	assert!(card.contributors.is_none());
}

#[test]
fn p6_6_the_tracking_source_has_no_lines_no_panel_and_no_rolling_range() {
	let mut book = january();
	book.budget.budget_type = BudgetType::Tracking;
	let meta = january_meta(json!({
		"source": "tracking-budget",
		"monthsFromToday": 3,
		"series": [{"id": "chk", "name": "Checking", "accounts": ["CHK"], "conditions": [], "conditionsOp": "and"}],
	}));
	let card = card(&book.budget, &meta, "2027-01-10");
	assert!(card.lines.is_empty());
	assert!(card.contributors.is_none());
	assert!(!card.from_today);
	assert_eq!(card.range.start, "2027-01");
}

#[test]
fn a_blank_bill_name_stays_blank_for_the_panel_to_word() {
	let mut book = january();
	book.budget
		.schedules
		.get_mut(&ScheduleId::new("gym"))
		.unwrap()
		.name = None;
	let card = card(
		&book.budget,
		&january_meta(json!({"accounts": ["CHK"]})),
		"2027-01-10",
	);
	let outflows = &card.contributors.as_ref().unwrap().outflows.rows;
	assert_eq!(outflows.last().unwrap().name, "");
}

/// PAR-7's February: CHK 500000 before the 1st and Insurance, -60000 a
/// month with an "about" date, next due 2027-02-14. Today is 2027-02-12.
fn february(date_op: &str) -> Book {
	let mut book = Book::new();
	book.account("CHK", false).account("SAV", false);
	book.group("Bills", false)
		.category("Auto", "Bills", None)
		.category("Health", "Bills", None);
	book.row("open", "CHK", "2027-01-01", 500_000).cleared = false;
	bill(
		&mut book.budget,
		"insurance",
		"Insurance",
		"2027-02-14",
		json!([
			{"op": "is", "field": "account", "value": "CHK"},
			{"op": date_op, "field": "date", "value": {"start": "2027-01-14", "frequency": "monthly", "interval": 1, "patterns": [], "skipWeekend": false, "weekendSolveMode": "after", "endMode": "never"}},
			{"op": "is", "field": "amount", "value": -60_000},
		]),
	);
	book
}

/// Insurance posted as a split parent carrying the bill, with its two
/// children.
fn post_split(book: &mut Book, account: &str, on: &str) {
	book.parent("ins", account, on, -60_000).schedule = Some(ScheduleId::new("insurance"));
	book.row("ins-auto", account, on, -40_000)
		.in_category("Auto")
		.child_of("ins");
	book.row("ins-health", account, on, -20_000)
		.in_category("Health")
		.child_of("ins");
}

fn february_ending(book: &Book, extra: Value) -> i64 {
	let mut meta = json!({
		"timeFrame": {"start": "2027-02", "end": "2027-02", "mode": "static"},
		"accounts": ["CHK"],
	});
	for (key, value) in extra.as_object().unwrap() {
		meta[key] = value.clone();
	}
	ending(&card(&book.budget, &meta, "2027-02-12"))
}

#[test]
fn p7_1_a_split_parent_inside_the_window_is_posted() {
	let mut book = february("isapprox");
	post_split(&mut book, "CHK", "2027-02-13");
	assert_eq!(february_ending(&book, json!({})), 440_000);
}

#[test]
fn p7_2_a_split_parent_before_the_window_is_not_posted() {
	let mut book = february("isapprox");
	post_split(&mut book, "CHK", "2027-02-11");
	assert_eq!(february_ending(&book, json!({})), 380_000);
}

#[test]
fn p7_3_an_exact_day_bill_looks_only_at_its_own_day() {
	let mut book = february("is");
	post_split(&mut book, "CHK", "2027-02-13");
	assert_eq!(february_ending(&book, json!({})), 380_000);
	let mut on_the_day = february("is");
	post_split(&mut on_the_day, "CHK", "2027-02-14");
	assert_eq!(february_ending(&on_the_day, json!({})), 440_000);
}

#[test]
fn p7_4_a_row_the_card_filters_out_still_counts_as_posted() {
	let mut book = february("isapprox");
	let posted = book.row("ins", "CHK", "2027-02-13", -60_000);
	posted.schedule = Some(ScheduleId::new("insurance"));
	posted.cleared = true;
	let filter = json!({"conditions": [{"field": "cleared", "op": "is", "value": false, "type": "boolean"}]});
	assert_eq!(february_ending(&book, filter.clone()), 500_000);
	book.get("ins").schedule = None;
	assert_eq!(february_ending(&book, filter), 440_000);
}

#[test]
fn p7_5_a_deleted_parent_is_not_posted() {
	let mut book = february("isapprox");
	post_split(&mut book, "CHK", "2027-02-13");
	for id in ["ins", "ins-auto", "ins-health"] {
		book.get(id).tombstone = true;
	}
	assert_eq!(february_ending(&book, json!({})), 440_000);
}

#[test]
fn a_row_posted_in_an_account_the_card_leaves_out_is_posted() {
	let mut book = february("isapprox");
	post_split(&mut book, "SAV", "2027-02-13");
	assert_eq!(february_ending(&book, json!({})), 500_000);
}

/// A line Actual's card would throw on is a problem card naming the line,
/// and drawing the card reads `meta` without changing it.
#[test]
fn a_line_actuals_card_cant_draw_is_named_in_the_problem() {
	let book = january();
	let today = day("2027-01-10");
	let sheet = EnvelopeSheet::compute(&book.budget, CivilDate::from(today)).unwrap();
	for (series, message) in [
		(
			json!([{"id": "a", "name": "Fine", "conditions": [], "conditionsOp": "and"}, {"id": "b", "conditions": [], "conditionsOp": "and"}]),
			"Line 2 has no name, so this card can't be drawn.",
		),
		(
			json!([{"id": "a", "name": "Checking", "accounts": null, "conditions": [], "conditionsOp": "and"}]),
			"Line 1 (\"Checking\") has its accounts set to null, so this card can't be drawn.",
		),
		(
			json!([{"id": "a", "name": "Odd", "accounts": [7], "conditions": [], "conditionsOp": "and"}]),
			"Line 1 (\"Odd\") lists accounts Veritas can't read, so this card can't be drawn.",
		),
	] {
		let text = january_meta(json!({ "series": series })).to_string();
		let meta = Json::parse(&text).unwrap();
		let refused = balance_forecast_card(&book.budget, &sheet, Some(&meta), today);
		assert!(
			matches!(&refused, Err(veritas_domain::CoreError::Invalid(found)) if found == message),
			"{refused:?}"
		);
		assert_eq!(meta.stringify(), Json::parse(&text).unwrap().stringify());
	}
}
