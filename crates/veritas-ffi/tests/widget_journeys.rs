#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! The native dashboard (D73, R-REP-4) through the exported API, beyond the
//! fixture: Actual's own card code run on a budget Actual and Veritas both
//! edited, with tagged, split, transfer and edge-dated rows and filters that
//! use tags and repeating dates, at edge todays; every dashboard edit walked
//! back and forth through undo, redo and a reopen; and settings saves that
//! keep keys Veritas doesn't know exactly as Actual would.

use std::collections::BTreeMap;
use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;

#[path = "support/children.rs"]
mod children;
mod support;

use serde_json::{Value, json};
use support::cards::{as_actual, theirs_comparable};
use veritas_ffi::{
	CancelToken, Change, Command, DashboardPage, DashboardWidget, EntityKind, FormulaValue,
	MonteCarloLumpSum, RuleCondition, RuleConditionOp, RuleField, RuleValue, Session,
	SplitLineDraft, TransactionDraft, WidgetConfig, WidgetTimeFrame, WidgetView,
};

const MAIN: &str = "48f79e8a-0a29-4f3c-a7a3-9c04110766ad";
const DEEP_DIVE: &str = "76608b8e-9055-432d-a3cf-0f3f1623c5a7";
const CHECKING: &str = "0a1c000f-c328-42b8-8966-a4be59a2504b";
const SAVINGS: &str = "66260e81-beca-4d3d-8ab4-00c8dc2c2ded";
const VISA: &str = "2cf26d00-3bc3-4cd9-a05c-5d9552dd0e63";
const BROKERAGE: &str = "3128ef6e-0073-4914-b33a-9808cc093fa4";
const GROCERIES: &str = "fc093a41-2d11-4d98-a211-e5db92205f23";
const DINING_OUT: &str = "fffcd498-80e7-4984-b378-87cee6b5625c";
const VACATION: &str = "0c2998b7-d4f3-42d6-aca6-ef72ed399ca8";
const HOUSEHOLD: &str = "e2dcc389-9fe5-4b1f-93d6-0099cd592c17";
const SKYAIR: &str = "23f67807-675f-4225-a732-ac37528cf2aa";
const TRATTORIA: &str = "595fbfc6-8cb7-4e42-b56a-a74acd76be9b";
const POP_UP: &str = "0d7c5a4e-5e1f-4b8a-9c3d-2f6e8a1b7c90";
const SPENDING_REPORT: &str = "c7eaad37-4a0f-4f44-8c5e-ca30ff232dd2";
const SPENDING_CARD: &str = "07fb54b8-dd18-40de-8bca-381826688a49";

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
			"ffi-widgets-{label}-{}-{}",
			std::process::id(),
			NEXT.fetch_add(1, Ordering::Relaxed)
		));
		let _ = std::fs::remove_dir_all(&path);
		std::fs::create_dir_all(&path).unwrap();
		Scratch(path)
	}

	fn join(&self, name: &str) -> PathBuf {
		self.0.join(name)
	}
}

impl Drop for Scratch {
	fn drop(&mut self) {
		let _ = std::fs::remove_dir_all(&self.0);
	}
}

fn root() -> PathBuf {
	Path::new(env!("CARGO_MANIFEST_DIR")).join("../..")
}

fn all_features() -> PathBuf {
	root().join("fixtures/synthetic/all-features.zip")
}

fn text(path: &Path) -> String {
	path.display().to_string()
}

fn import(zip: &Path, into: &Path) -> Arc<Session> {
	block_on(Session::import_actual_zip(
		text(zip),
		text(into),
		"2026-11-18".to_owned(),
		CancelToken::new(),
	))
	.unwrap()
}

fn open(dir: &Path) -> Arc<Session> {
	children::while_no_child_starts(|| {
		block_on(Session::open(
			text(dir),
			"2026-11-18".to_owned(),
			CancelToken::new(),
		))
		.unwrap()
	})
}

fn export(session: &Session, zip: &Path) {
	block_on(session.export_actual_zip(
		text(zip),
		veritas_ffi::ActualExportOptions::default(),
		CancelToken::new(),
	))
	.unwrap();
}

fn perform(session: &Session, command: Command) -> Change {
	session.perform(command).unwrap()
}

fn created(change: &Change, kind: EntityKind) -> String {
	change
		.entities
		.iter()
		.find(|e| e.kind == kind && e.id.is_some())
		.and_then(|e| e.id.clone())
		.unwrap()
}

fn dashboards(session: &Session, today: &str) -> Vec<DashboardPage> {
	block_on(session.dashboards(today.to_owned(), 1, CancelToken::new())).unwrap()
}

fn widget<'a>(pages: &'a [DashboardPage], id: &str) -> &'a DashboardWidget {
	pages
		.iter()
		.flat_map(|p| &p.widgets)
		.find(|w| w.id == id)
		.unwrap_or_else(|| panic!("no widget {id}"))
}

fn blank() -> WidgetConfig {
	WidgetConfig {
		name: None,
		time_frame: None,
		conditions: Vec::new(),
		conditions_or: false,
		mode: None,
		summary: None,
		content: None,
		text_align: None,
		formula: None,
		report_id: None,
		show_balance: None,
		forecast_lines: None,
		forecast_accounts: None,
		forecast_account_names: Vec::new(),
		forecast_max_lines: 4,
		monte_carlo: None,
		period: None,
		spending: None,
	}
}

/// A filter as the Mac's editor builds one, from Actual's field and op
/// names.
fn condition(field: &str, op: &str, value: Value) -> RuleCondition {
	let field = match field {
		"notes" => RuleField::Notes,
		"amount" => RuleField::Amount,
		"account" => RuleField::Account,
		"date" => RuleField::Date,
		other => panic!("no test field {other}"),
	};
	let op = match op {
		"hasTags" => RuleConditionOp::HasTags,
		"hasAnyTag" => RuleConditionOp::HasAnyTag,
		"isNot" => RuleConditionOp::IsNot,
		"lt" => RuleConditionOp::Lt,
		"gte" => RuleConditionOp::Gte,
		"lte" => RuleConditionOp::Lte,
		other => panic!("no test op {other}"),
	};
	let value = match (field, value) {
		(RuleField::Account, Value::String(id)) => RuleValue::Id { id: Some(id) },
		(RuleField::Date, Value::String(date)) => RuleValue::Date { date },
		(_, Value::String(text)) => RuleValue::Text { text },
		(_, Value::Number(amount)) => RuleValue::Amount {
			amount: amount.as_i64().unwrap(),
		},
		(_, other) => panic!("no test value {other}"),
	};
	RuleCondition { field, op, value }
}

fn frame(mode: &str, start: &str, end: &str) -> Option<WidgetTimeFrame> {
	Some(WidgetTimeFrame {
		mode: mode.to_owned(),
		start: start.to_owned(),
		end: end.to_owned(),
	})
}

fn oracle() -> Option<PathBuf> {
	let oracle = root().join("tools/actual-oracle");
	if oracle.join("node_modules").exists() {
		return Some(oracle);
	}
	assert!(
		std::env::var_os("VERITAS_REQUIRE_ORACLE").is_none(),
		"VERITAS_REQUIRE_ORACLE is set but tools/actual-oracle/node_modules is missing"
	);
	eprintln!("skipping the Actual side: run `cargo xtask oracle setup`");
	None
}

fn node(oracle: &Path, args: &[&str], today: &str, seed: u32) -> Vec<u8> {
	let output = children::output(
		std::process::Command::new("node")
			.current_dir(oracle)
			.arg("src/main.ts")
			.args(args)
			.args(["--today", today, "--seed", &seed.to_string()]),
	)
	.expect("node runs");
	assert!(
		output.status.success(),
		"the oracle failed on {args:?}: {}",
		String::from_utf8_lossy(&output.stderr)
	);
	output.stdout
}

fn apply(oracle: &Path, zip: &Path, ops: Value, out: &Path, seed: u32) {
	let file = out.with_extension("ops.json");
	std::fs::write(&file, json!({"version": 1, "ops": ops}).to_string()).unwrap();
	node(
		oracle,
		&["apply", &text(zip), &text(&file), "--out", &text(out)],
		"2026-11-13",
		seed,
	);
}

fn raw_dump(oracle: &Path, zip: &Path) -> Value {
	serde_json::from_slice(&node(
		oracle,
		&["dump", &text(zip), "--raw-only"],
		"2026-11-13",
		1,
	))
	.unwrap()
}

fn table<'a>(dump: &'a Value, name: &str) -> BTreeMap<String, &'a Value> {
	dump["tables"][name]["rows"]
		.as_array()
		.unwrap()
		.iter()
		.map(|row| (row["id"].as_str().unwrap().to_owned(), row))
		.collect()
}

fn entry(id: &str, account: &str, date: &str, amount: i64) -> TransactionDraft {
	TransactionDraft {
		id: Some(id.to_owned()),
		account_id: account.to_owned(),
		date: date.to_owned(),
		amount,
		payee_id: None,
		payee_name: None,
		category_id: None,
		notes: None,
		cleared: true,
		splits: Vec::new(),
	}
}

/// all-features after a few months of real use in Actual: tagged trips,
/// a split dinner whose lines carry their own tags, a transfer, refunds,
/// and rows on month, quarter, leap-free February and year edges, plus
/// cards configured in Actual with tag, repeating-date and amount filters
/// and every edge time frame.
fn edited_in_actual(oracle: &Path, scratch: &Scratch) -> PathBuf {
	let trip = |date: &str, amount: i64, notes: &str| json!({"date": date, "amount": amount, "payee": SKYAIR, "category": VACATION, "notes": notes});
	let card = |id: &str, kind: &str, y: i64, meta: Value| {
		json!({"op": "addDashboardWidget", "id": id, "page": DEEP_DIVE, "type": kind,
			"x": 0, "y": 40 + y, "width": 4, "height": if kind == "crossover-card" || kind == "budget-analysis-card" { 3 } else { 2 },
			"meta": meta})
	};
	let tagged =
		|tags: &str| json!([{"field": "notes", "op": "hasTags", "value": tags, "type": "string"}]);
	let last_days = json!({"start": "2025-11-30", "frequency": "monthly", "interval": 1,
		"patterns": [{"type": "day", "value": -1}], "skipWeekend": true, "weekendSolveMode": "before",
		"endMode": "never"});
	let fortnights =
		json!({"start": "2025-12-29", "frequency": "weekly", "interval": 2, "endMode": "never"});
	let ops = json!([
		{"op": "addTransactions", "account": VISA, "transactions": [
			trip("2025-12-31", -48_000, "Flights #trip"),
			trip("2026-01-01", -12_500, "Hotel #trip #work"),
			trip("2026-02-28", -7_725, "Taxi #trip#work"),
			trip("2026-03-01", 4_000, "Refund ##trip"),
			trip("2026-03-31", -1_999, "Bags #Trip"),
			{"date": "2026-06-30", "amount": -9_000, "payee": TRATTORIA, "notes": "Team dinner #work",
				"subtransactions": [
					{"amount": -6_000, "category": DINING_OUT, "notes": "mine #work"},
					{"amount": -3_000, "category": HOUSEHOLD, "notes": "#trip leftovers"},
				]},
			{"date": "2026-09-30", "amount": -2_500, "payee": TRATTORIA, "category": DINING_OUT, "notes": "lunch"},
		]},
		{"op": "addTransactions", "account": CHECKING, "transactions": [
			{"date": "2026-01-31", "amount": -30_000, "payee": {"transferTo": SAVINGS}, "notes": "save #goal"},
			{"date": "2025-11-30", "amount": 1_500, "payee": TRATTORIA, "category": DINING_OUT, "notes": "refund"},
		]},
		card("cw-trip-sum", "summary-card", 0, json!({"name": "Trips", "content": "{\"type\":\"sum\"}",
			"conditions": tagged("#trip"), "conditionsOp": "and",
			"timeFrame": {"start": "2025-12", "end": "2026-03", "mode": "static"}})),
		card("cw-any-tag", "summary-card", 1, json!({"content": "{\"type\":\"avgPerTransact\"}",
			"conditions": [{"field": "notes", "op": "hasAnyTag", "value": "#trip #work", "type": "string"}],
			"conditionsOp": "and", "timeFrame": {"mode": "yearToDate"}})),
		card("cw-month-ends", "summary-card", 2, json!({"content": "{\"type\":\"sum\"}",
			"conditions": [{"field": "date", "op": "is", "value": last_days, "type": "date"}],
			"conditionsOp": "and", "timeFrame": {"mode": "lastYear"}})),
		card("cw-share", "summary-card", 3, json!({"content": format!("{{\"type\":\"percentage\",\"divisorConditions\":{},\"divisorConditionsOp\":\"or\"}}",
			json!([{"field": "amount", "op": "lt", "value": 0, "type": "number"}])),
			"conditions": tagged("#work"), "conditionsOp": "or", "timeFrame": {"mode": "priorYearToDate"}})),
		card("cw-fortnights", "summary-card", 4, json!({"content": "{\"type\":\"avgPerMonth\"}",
			"conditions": [{"field": "date", "op": "isapprox", "value": fortnights, "type": "date"},
				{"field": "amount", "op": "isbetween", "value": {"num1": 1000, "num2": 50000}, "type": "number", "options": {"outflow": true}}],
			"conditionsOp": "and", "timeFrame": {"mode": "previousQuarter"}})),
		card("cw-quarter", "summary-card", 5, json!({"content": "{\"type\":\"avgPerYear\"}",
			"timeFrame": {"mode": "currentQuarter"}})),
		card("cw-last-month", "summary-card", 6, json!({"timeFrame": {"mode": "lastMonth"}})),
		card("cw-calendar", "calendar-card", 7, json!({"conditions": tagged("#trip"), "conditionsOp": "and",
			"timeFrame": {"start": "2025-12", "end": "2026-03", "mode": "static"}})),
		card("cw-calendar-year-end", "calendar-card", 8, json!({
			"timeFrame": {"start": "2025-12-15", "end": "2026-01-15", "mode": "static"}})),
		card("cw-age-daily", "age-of-money-card", 9, json!({"granularity": "daily",
			"timeFrame": {"start": "2026-01", "end": "2026-03", "mode": "static"},
			"conditions": [{"field": "account", "op": "oneOf", "value": [CHECKING, VISA], "type": "id"}], "conditionsOp": "and"})),
		card("cw-age-weekly", "age-of-money-card", 10, json!({"granularity": "weekly",
			"timeFrame": {"mode": "yearToDate"}})),
		card("cw-analysis", "budget-analysis-card", 11, json!({"showHiddenCategories": true,
			"timeFrame": {"start": "2025-12", "end": "2026-03", "mode": "static"},
			"conditions": [{"field": "category", "op": "oneOf", "value": [VACATION, DINING_OUT], "type": "id"}], "conditionsOp": "and"})),
		card("cw-analysis-quarter", "budget-analysis-card", 12, json!({"timeFrame": {"mode": "previousQuarter"}})),
		card("cw-net-worth-stacked", "net-worth-card", 20, json!({"mode": "stacked",
			"timeFrame": {"mode": "yearToDate"}})),
		card("cw-net-worth", "net-worth-card", 14, json!({"interval": "Weekly",
			"conditions": tagged("#trip"), "conditionsOp": "and",
			"timeFrame": {"start": "2025-12", "end": "2026-03", "mode": "static"}})),
		card("cw-cash-flow", "cash-flow-card", 15, json!({"timeFrame": {"mode": "lastYear"},
			"conditions": [{"field": "amount", "op": "gt", "value": -50_000, "type": "number"}], "conditionsOp": "and"})),
		card("cw-spending-average", "spending-card", 16, json!({"mode": "average",
			"conditions": [{"field": "account", "op": "isNot", "value": VISA, "type": "id"}], "conditionsOp": "and"})),
		card("cw-formula", "formula-card", 17, json!({"formula": "=ROUND(QUERY(\"trips\") / 3, 2)",
			"queries": {"trips": {"conditions": tagged("#trip"), "conditionsOp": "and",
				"timeFrame": {"start": "2025-12", "end": "2026-03", "mode": "static"}}}})),
		card("cw-formula-error", "formula-card", 18, json!({"formula": "=1/0"})),
		card("cw-monte-carlo", "monte-carlo-card", 19, json!({"simulationCount": 1000,
			"currentAge": 40, "targetAge": 90,
			"pots": [{"id": "linked", "accountId": BROKERAGE}, {"id": "cash", "startingBalance": 5_000_000}],
			"spendingPhases": [{"id": "all", "annualWithdrawal": 2_500_000}],
			"lumpSums": [{"id": "roof", "age": 55, "amount": 3_000_000, "sourcePotId": "cash", "taxRate": 0.2},
				{"id": "boat", "age": 70.5, "amount": 9_000_000, "adjustsWithInflation": false}]})),
		card("cw-crossover", "crossover-card", 13, json!({"incomeAccountIds": [BROKERAGE, SAVINGS],
			"expenseCategoryIds": [GROCERIES, DINING_OUT, VACATION], "safeWithdrawalRate": 0.03,
			"projectionType": "median", "expectedContribution": 25_000,
			"timeFrame": {"start": "2025-12", "end": "2026-09", "mode": "static"}})),
	]);
	let out = scratch.join("edited-in-actual.zip");
	apply(oracle, &all_features(), ops, &out, 7);
	out
}

/// Which cards a journey compares with Actual. Formula cards run in their
/// own `_formula_cards` tests, the clean-room formula engine's acceptance
/// suite (D75).
#[derive(Clone, Copy, PartialEq, Eq)]
enum Cards {
	AllButFormula,
	FormulaOnly,
	ForecastOnly,
}

impl Cards {
	fn compares(self, kind: &str) -> bool {
		match self {
			Cards::ForecastOnly => kind == "balance-forecast-card",
			_ => (kind == "formula-card") == (self == Cards::FormulaOnly),
		}
	}
}

/// Every card on Veritas's export that `cards` takes, run through Actual's
/// card code with the meta Veritas wrote, against what Veritas's own
/// dashboard shows. Counts every card drawn natively, compared or not.
fn same_cards_as_actual(
	oracle: &Path,
	session: &Session,
	zip: &Path,
	today: &str,
	cards: Cards,
) -> usize {
	let ours = dashboards(session, today);
	let dump = raw_dump(oracle, zip);
	let rows = table(&dump, "dashboard");
	let mut requests = Vec::new();
	let mut expected = Vec::new();
	let mut drawn = 0;
	for widget in ours.iter().flat_map(|p| &p.widgets) {
		let native = [
			"summary-card",
			"calendar-card",
			"age-of-money-card",
			"budget-analysis-card",
			"crossover-card",
			"net-worth-card",
			"cash-flow-card",
			"spending-card",
			"formula-card",
			"monte-carlo-card",
			"sankey-card",
			"balance-forecast-card",
		];
		let Some(shown) = as_actual(&widget.view) else {
			assert!(
				!native.contains(&widget.kind.as_str()),
				"{} {} on {today} isn't drawn: {:?}",
				widget.kind,
				widget.id,
				widget.view
			);
			continue;
		};
		drawn += 1;
		if !cards.compares(&widget.kind) {
			continue;
		}
		let row = rows[&widget.id];
		let meta: Value = row["meta"]
			.as_str()
			.map_or(Value::Null, |text| serde_json::from_str(text).unwrap());
		let oracle_card = match widget.kind.as_str() {
			"balance-forecast-card" => "forecast-card",
			other => other,
		};
		requests.push(
			json!({"id": widget.id, "type": oracle_card, "meta": meta, "firstDayOfWeekIdx": "0"}),
		);
		expected.push((widget.id.clone(), widget.kind.clone(), meta, shown));
	}
	let file = zip.with_extension(format!("{today}.widgets.json"));
	std::fs::write(&file, Value::Array(requests).to_string()).unwrap();
	let theirs: Value = serde_json::from_slice(&node(
		oracle,
		&["widgets", &text(zip), &text(&file)],
		today,
		1,
	))
	.unwrap();
	let mut failures = Vec::new();
	for (id, kind, meta, shown) in &expected {
		let result = &theirs[id.as_str()];
		assert!(
			kind == "formula-card"
				|| result.get("error").is_none()
				|| shown == &json!({"error": true}),
			"Actual's {kind} failed on {meta}: {result}"
		);
		let actuals = theirs_comparable(kind, result, today);
		if shown != &actuals {
			failures.push(format!(
				"{kind} {id} on {today} with {meta}\n ours:   {shown}\n Actual: {actuals}"
			));
		}
	}
	assert!(
		failures.is_empty(),
		"{} of {} cards differ from Actual's:\n{}",
		failures.len(),
		expected.len(),
		failures.join("\n\n")
	);
	drawn
}

#[test]
fn every_native_card_matches_actuals_card_code_on_a_budget_both_apps_edited() {
	every_native_card_matches_actuals_card_code_on_a_budget_both_apps_edited_comparing(
		Cards::AllButFormula,
	);
}

#[test]
fn every_native_card_matches_actuals_card_code_on_a_budget_both_apps_edited_formula_cards() {
	every_native_card_matches_actuals_card_code_on_a_budget_both_apps_edited_comparing(
		Cards::FormulaOnly,
	);
}

fn every_native_card_matches_actuals_card_code_on_a_budget_both_apps_edited_comparing(
	cards: Cards,
) {
	let scratch = Scratch::new("edited");
	let Some(oracle) = oracle() else {
		return;
	};
	let actual_made = edited_in_actual(&oracle, &scratch);
	let session = import(&actual_made, &scratch.join("veritas"));

	let mut weekend = entry("weekend-trip", VISA, "2026-05-02", -22_000);
	weekend.payee_id = Some(SKYAIR.to_owned());
	weekend.notes = Some("Weekend away #trip".to_owned());
	weekend.splits = vec![
		SplitLineDraft {
			id: None,
			amount: -15_000,
			payee_id: None,
			payee_name: None,
			category_id: Some(VACATION.to_owned()),
			notes: Some("room #trip".to_owned()),
		},
		SplitLineDraft {
			id: None,
			amount: -7_000,
			payee_id: None,
			payee_name: None,
			category_id: Some(DINING_OUT.to_owned()),
			notes: Some("#work meals".to_owned()),
		},
	];
	perform(
		&session,
		Command::AddTransaction {
			transaction: weekend,
		},
	);
	let mut year_end = entry("year-end", CHECKING, "2025-12-31", -4_200);
	year_end.payee_id = Some(TRATTORIA.to_owned());
	year_end.category_id = Some(DINING_OUT.to_owned());
	year_end.notes = Some("NYE #Trip".to_owned());
	perform(
		&session,
		Command::AddTransaction {
			transaction: year_end,
		},
	);
	let mut trips = widget(&dashboards(&session, "2026-11-13"), "cw-trip-sum")
		.config
		.clone();
	trips
		.conditions
		.push(condition("date", "gte", json!("2025-12-01")));
	trips
		.conditions
		.push(condition("date", "lte", json!("2026-05-31")));
	trips.time_frame = frame("static", "2025-11", "2026-06");
	trips.summary = Some("avgPerMonth".to_owned());
	perform(
		&session,
		Command::SetWidgetConfig {
			widget_id: "cw-trip-sum".to_owned(),
			config: trips,
		},
	);
	perform(
		&session,
		Command::AddWidget {
			page_id: MAIN.to_owned(),
			kind: "calendar-card".to_owned(),
			x: 0,
			y: 60,
			width: 4,
			height: 2,
			config: WidgetConfig {
				conditions: vec![
					condition("notes", "hasAnyTag", json!("#work #goal")),
					condition("account", "isNot", json!(VISA)),
				],
				conditions_or: true,
				time_frame: frame("sliding-window", "2026-01", "2026-03"),
				..blank()
			},
		},
	);
	perform(
		&session,
		Command::AddWidget {
			page_id: MAIN.to_owned(),
			kind: "summary-card".to_owned(),
			x: 4,
			y: 60,
			width: 4,
			height: 2,
			config: WidgetConfig {
				name: Some("Work share".to_owned()),
				summary: Some("percentage".to_owned()),
				conditions: vec![condition("notes", "hasTags", json!("#work"))],
				time_frame: frame("full", "2025-11-01", "2026-11-13"),
				..blank()
			},
		},
	);

	let zip = scratch.join("veritas.zip");
	export(&session, &zip);
	let mut compared = 0;
	for today in ["2026-01-01", "2026-03-31", "2026-04-01", "2026-11-13"] {
		compared += same_cards_as_actual(&oracle, &session, &zip, today, cards);
	}
	assert!(
		compared >= 4 * 20,
		"every native card on both pages, at each today ({compared})"
	);
}

/// The same cards in a 0-place currency (D83): Actual's card code reads raw
/// integers whatever the currency, so Veritas must never rescale a card.
#[test]
fn every_native_card_matches_actuals_card_code_in_a_zero_place_currency() {
	every_native_card_matches_actuals_card_code_in_a_zero_place_currency_comparing(
		Cards::AllButFormula,
	);
}

#[test]
fn every_native_card_matches_actuals_card_code_in_a_zero_place_currency_formula_cards() {
	every_native_card_matches_actuals_card_code_in_a_zero_place_currency_comparing(
		Cards::FormulaOnly,
	);
}

fn every_native_card_matches_actuals_card_code_in_a_zero_place_currency_comparing(cards: Cards) {
	let scratch = Scratch::new("yen");
	let Some(oracle) = oracle() else {
		return;
	};
	let card = |id: &str, kind: &str, y: i64, meta: Value| {
		json!({"op": "addDashboardWidget", "id": id, "page": DEEP_DIVE, "type": kind,
			"x": 0, "y": 60 + 3 * y, "width": 4, "height": 3, "meta": meta})
	};
	let spring = json!({"start": "2026-02", "end": "2026-05", "mode": "static"});
	let ops = json!([
		{"op": "setPreference", "id": "defaultCurrencyCode", "value": "JPY"},
		{"op": "addTransactions", "account": CHECKING, "transactions": [
			{"date": "2026-03-02", "amount": -1_234, "payee": TRATTORIA, "category": DINING_OUT},
			{"date": "2026-03-15", "amount": -98_765, "payee": SKYAIR, "category": VACATION},
			{"date": "2026-04-01", "amount": -7, "category": GROCERIES},
			{"date": "2026-04-30", "amount": -50_001, "payee": {"transferTo": SAVINGS}},
		]},
		{"op": "setBudgetAmount", "month": "2026-04", "category": GROCERIES, "amount": 33_333},
		card("yen-summary", "summary-card", 0, json!({"content": "{\"type\":\"avgPerMonth\"}", "timeFrame": spring})),
		card("yen-calendar", "calendar-card", 1, json!({"timeFrame": spring})),
		card("yen-age", "age-of-money-card", 2, json!({"timeFrame": spring})),
		card("yen-analysis", "budget-analysis-card", 3, json!({"timeFrame": spring})),
		card("yen-crossover", "crossover-card", 4, json!({"incomeAccountIds": [BROKERAGE],
			"expenseCategoryIds": [GROCERIES, DINING_OUT], "timeFrame": spring})),
		card("yen-net-worth", "net-worth-card", 5, json!({"mode": "stacked", "timeFrame": spring})),
		card("yen-cash-flow", "cash-flow-card", 6, json!({"timeFrame": spring})),
		card("yen-spending", "spending-card", 7, json!({"mode": "budget"})),
		card("yen-formula", "formula-card", 8, json!({"formula": "=BUDGET_QUERY(\"budgeted\", {\"fc093a41-2d11-4d98-a211-e5db92205f23\"}, \"2026-04\", \"2026-04\")"})),
		card("yen-monte-carlo", "monte-carlo-card", 9, json!({"simulationCount": 1000,
			"currentAge": 50, "targetAge": 80, "pots": [{"id": "linked", "accountId": CHECKING}],
			"spendingPhases": [{"id": "all", "annualWithdrawal": 1_000_000}],
			"lumpSums": [{"id": "gift", "age": 60, "amount": 2_000_000}]})),
	]);
	let actual_made = scratch.join("yen.zip");
	apply(&oracle, &all_features(), ops, &actual_made, 11);
	let session = import(&actual_made, &scratch.join("veritas"));
	assert_eq!(
		session
			.overview("2026-11-18".to_owned())
			.unwrap()
			.number_format
			.unwrap()
			.currency
			.as_deref(),
		Some("JPY")
	);
	let pages = dashboards(&session, "2026-11-13");
	assert!(
		!cards.compares("formula-card")
			|| matches!(
				widget(&pages, "yen-formula").view,
				WidgetView::Formula {
					value: FormulaValue::Number { value },
					..
				} if value == 333.33
			),
		"BUDGET_QUERY reads the stored 33333 at 2 decimals, as Actual does (D83): {:?}",
		widget(&pages, "yen-formula").view
	);
	let zip = scratch.join("veritas.zip");
	export(&session, &zip);
	let mut compared = 0;
	for today in ["2026-04-15", "2026-11-13"] {
		compared += same_cards_as_actual(&oracle, &session, &zip, today, cards);
	}
	assert!(
		compared >= 2 * 10,
		"every yen card at each today ({compared})"
	);
}

const BROKERAGE_ID: &str = BROKERAGE;
const CAR_LOAN: &str = "87979271-7007-41a8-a77e-7bce6f3e2da1";
const RENT: &str = "63f26a17-4832-430e-b385-2a693a684509";

/// One card of each kind D73 newly draws, as Actual's editors save them,
/// with budget lines, transfers and ranges that run past the budget.
fn every_new_kind(prefix: &str, page: &str, y: i64) -> Vec<Value> {
	let food = json!({"conditions": [{"field": "category", "op": "oneOf", "value": [GROCERIES, DINING_OUT], "type": "id"}],
		"conditionsOp": "and", "timeFrame": {"start": "2026-09", "end": "2026-11", "mode": "static"}});
	let budget_query = |dimension: &str, start: &str, end: &str| {
		format!(
			"BUDGET_QUERY(\"{dimension}\", QUERY_EXTRACT_CATEGORIES(\"food\"), \"{start}\", \"{end}\")"
		)
	};
	let cards = [
		(
			"net-worth-daily",
			"net-worth-card",
			json!({"interval": "Daily",
			"timeFrame": {"start": "2026-03", "end": "2026-11", "mode": "static"}}),
		),
		(
			"net-worth-yearly",
			"net-worth-card",
			json!({"interval": "Yearly",
			"timeFrame": {"start": "2025-01", "end": "2027-12", "mode": "full"}}),
		),
		(
			"net-worth-transfers",
			"net-worth-card",
			json!({"conditions": [{"field": "transfer", "op": "is", "value": true, "type": "boolean"}],
			"conditionsOp": "and"}),
		),
		("cash-flow", "cash-flow-card", Value::Null),
		(
			"cash-flow-year",
			"cash-flow-card",
			json!({"timeFrame": {"mode": "lastYear"}}),
		),
		(
			"cash-flow-checking",
			"cash-flow-card",
			json!({"conditions": [{"field": "account", "op": "is", "value": CHECKING, "type": "id"}],
			"conditionsOp": "and", "timeFrame": {"start": "2026-09", "end": "2027-12", "mode": "static"}}),
		),
		(
			"spending-budget",
			"spending-card",
			json!({"mode": "budget"}),
		),
		(
			"spending-budget-food",
			"spending-card",
			json!({"mode": "budget",
			"conditions": [{"field": "category", "op": "oneOf", "value": [GROCERIES, DINING_OUT], "type": "id"}], "conditionsOp": "and"}),
		),
		(
			"spending-average",
			"spending-card",
			json!({"mode": "average"}),
		),
		(
			"sankey-transfers",
			"sankey-card",
			json!({"mode": "spent", "showTransfers": true, "groupAccounts": true,
			"timeFrame": {"start": "2026-09", "end": "2026-11", "mode": "static"}}),
		),
		(
			"sankey-accounts",
			"sankey-card",
			json!({"mode": "spent", "showTransfers": true, "layerFrom": "account", "layerTo": "category",
			"timeFrame": {"start": "2026-10", "end": "2026-11", "mode": "static"}}),
		),
		(
			"sankey-budgeted",
			"sankey-card",
			json!({"mode": "budgeted",
			"timeFrame": {"start": "2026-09", "end": "2026-11", "mode": "static"}}),
		),
		(
			"sankey-budgeted-ahead",
			"sankey-card",
			json!({"mode": "budgeted",
			"timeFrame": {"start": "2027-08", "end": "2027-10", "mode": "static"}}),
		),
		(
			"sankey-budgeted-full",
			"sankey-card",
			json!({"mode": "budgeted",
			"timeFrame": {"start": "2025-01", "end": "2027-12", "mode": "full"}}),
		),
		("forecast", "balance-forecast-card", Value::Null),
		(
			"forecast-daily",
			"balance-forecast-card",
			json!({"granularity": "Daily",
			"timeFrame": {"start": "2026-11", "end": "2027-01", "mode": "static"}}),
		),
		(
			"forecast-checking",
			"balance-forecast-card",
			json!({"accounts": [CHECKING],
			"conditions": [{"field": "amount", "op": "lt", "value": 0, "type": "number"}], "conditionsOp": "and"}),
		),
		(
			"formula-budget",
			"formula-card",
			json!({"formula": format!("={}", budget_query("budgeted", "2026-09", "2026-11")),
			"queries": {"food": food}}),
		),
		(
			"formula-mixed",
			"formula-card",
			json!({"formula": format!("=QUERY(\"food\") + {}", budget_query("budgeted", "2026-09", "2026-11")),
			"queries": {"food": food}}),
		),
		(
			"formula-unbudgeted",
			"formula-card",
			json!({"formula": format!("=ROUND({}, 2)", budget_query("balance_end", "2029-01", "2029-03")),
			"queries": {"food": food}}),
		),
		(
			"formula-missing-query",
			"formula-card",
			json!({"formula": "=QUERY(\"travel\")", "queries": {"food": food}}),
		),
		(
			"formula-bad-dimension",
			"formula-card",
			json!({"formula": format!("={}", budget_query("carryover", "2026-09", "2026-11")),
			"queries": {"food": food}}),
		),
		(
			"monte-carlo",
			"monte-carlo-card",
			json!({"simulationCount": 500, "currentAge": 35, "targetAge": 85,
			"pots": [{"id": "brokerage", "accountId": BROKERAGE_ID}, {"id": "checking", "accountId": CHECKING}],
			"spendingPhases": [{"id": "all", "annualWithdrawal": 300_000_000}]}),
		),
		(
			"budget-analysis",
			"budget-analysis-card",
			json!({"timeFrame": {"start": "2026-08", "end": "2026-12", "mode": "static"}}),
		),
	];
	cards
		.into_iter()
		.enumerate()
		.map(|(n, (id, kind, meta))| {
			json!({"op": "addDashboardWidget", "id": format!("{prefix}-{id}"), "page": page, "type": kind,
				"x": 0, "y": y + 3 * i64::try_from(n).unwrap(), "width": 4, "height": 3, "meta": meta})
		})
		.collect()
}

#[test]
fn every_new_card_matches_actual_in_a_yen_budget_with_transfers_and_months_past_the_budget() {
	every_new_card_matches_actual_in_a_yen_budget_with_transfers_and_months_past_the_budget_comparing(Cards::AllButFormula);
}

#[test]
fn every_new_card_matches_actual_in_a_yen_budget_with_transfers_and_months_past_the_budget_formula_cards()
 {
	every_new_card_matches_actual_in_a_yen_budget_with_transfers_and_months_past_the_budget_comparing(Cards::FormulaOnly);
}

fn every_new_card_matches_actual_in_a_yen_budget_with_transfers_and_months_past_the_budget_comparing(
	cards: Cards,
) {
	// A household that keeps its books in yen (every amount stored at 2
	// implied decimals, D83), moves money between on- and off-budget
	// accounts, and has
	// one bill entered a year ahead, so some budgeted ranges reach months
	// Actual has no budget for. A refund from a payee that was later deleted
	// sits beside a grocery row with no payee: AQL joins neither payee, so
	// the Sankey card sums the two together.
	let scratch = Scratch::new("yen");
	let Some(oracle) = oracle() else {
		return;
	};
	let budgeted = |month: &str, category: &str, amount: i64| json!({"op": "setBudgetAmount", "month": month, "category": category, "amount": amount});
	let mut ops = vec![
		json!({"op": "createPayee", "id": POP_UP, "name": "Pop-up market"}),
		json!({"op": "setPreference", "id": "defaultCurrencyCode", "value": "JPY"}),
		json!({"op": "setPreference", "id": "hideFraction", "value": "true"}),
		budgeted("2026-09", GROCERIES, 30_000),
		budgeted("2026-10", GROCERIES, 30_000),
		budgeted("2026-11", GROCERIES, 32_000),
		budgeted("2026-11", DINING_OUT, 15_000),
		budgeted("2026-11", VACATION, 50_000),
		budgeted("2026-10", RENT, 120_000),
		json!({"op": "addTransactions", "account": CHECKING, "transactions": [
			{"date": "2026-10-15", "amount": -3_000_000, "payee": {"transferTo": CAR_LOAN}, "notes": "loan payment"},
			{"date": "2026-10-28", "amount": -10_000_000, "payee": {"transferTo": BROKERAGE_ID}, "notes": "invest"},
			{"date": "2026-11-03", "amount": -2_500_000, "payee": {"transferTo": SAVINGS}, "notes": "save"},
			{"date": "2026-11-05", "amount": -4_200_000, "payee": {"transferTo": VISA}, "notes": "card payment"},
			{"date": "2026-11-06", "amount": -480_000, "payee": TRATTORIA, "category": DINING_OUT, "notes": "ramen"},
			{"date": "2026-11-01", "amount": -1_250_000, "category": GROCERIES, "notes": "market"},
			{"date": "2027-10-01", "amount": -1_200_000, "category": HOUSEHOLD, "notes": "registration"},
			{"date": "2026-11-02", "amount": 2_000_000, "payee": POP_UP, "category": GROCERIES, "notes": "refund"},
		]}),
		json!({"op": "deletePayee", "id": POP_UP}),
	];
	ops.extend(every_new_kind("yen", DEEP_DIVE, 80));
	let actual_made = scratch.join("yen.zip");
	apply(&oracle, &all_features(), Value::Array(ops), &actual_made, 9);
	let session = import(&actual_made, &scratch.join("veritas"));
	assert_eq!(
		session
			.overview("2026-11-18".to_owned())
			.unwrap()
			.number_format
			.unwrap()
			.currency
			.as_deref(),
		Some("JPY")
	);

	perform(
		&session,
		Command::SetBudget {
			month: veritas_ffi::Month {
				year: 2026,
				month: 11,
			},
			category_id: HOUSEHOLD.to_owned(),
			amount: veritas_ffi::evaluate_amount(
				"20000".to_owned(),
				veritas_ffi::NumberStyle::CommaDot,
			)
			.unwrap(),
		},
	);
	let mut ramen = entry("yen-ramen", VISA, "2026-11-12", -150_000);
	ramen.category_id = Some(DINING_OUT.to_owned());
	perform(&session, Command::AddTransaction { transaction: ramen });
	let mut cash_back = entry("yen-cash-back", CHECKING, "2026-11-04", 5_000_000);
	cash_back.category_id = Some(HOUSEHOLD.to_owned());
	perform(
		&session,
		Command::AddTransaction {
			transaction: cash_back,
		},
	);
	let no_payee_node = dashboards(&session, "2026-11-13")
		.iter()
		.flat_map(|page| &page.widgets)
		.any(|widget| match &widget.view {
			WidgetView::Sankey { nodes, .. } => nodes
				.iter()
				.any(|node| node.label == veritas_ffi::SankeyLabel::NoPayee),
			_ => false,
		});
	assert!(
		no_payee_node,
		"money in to an expense category with no payee draws a (No payee) node (PAR-3)"
	);

	let zip = scratch.join("veritas.zip");
	export(&session, &zip);
	let new_cards = || {
		dashboards(&session, "2026-11-13")
			.iter()
			.flat_map(|page| &page.widgets)
			.filter(|widget| widget.id.starts_with("yen-"))
			.count()
	};
	assert_eq!(new_cards(), 24);
	let mut compared = 0;
	for today in ["2026-11-13", "2026-12-01", "2027-01-31", "2026-04-01"] {
		compared += same_cards_as_actual(&oracle, &session, &zip, today, cards);
	}
	assert!(compared >= 4 * 24, "{compared}");
	let problems: Vec<String> = dashboards(&session, "2026-11-13")
		.iter()
		.flat_map(|page| &page.widgets)
		.filter_map(|widget| match &widget.view {
			WidgetView::Problem { message, .. } => Some(format!("{}: {message}", widget.id)),
			_ => None,
		})
		.collect();
	assert!(
		problems
			.iter()
			.any(|problem| problem
				== "yen-sankey-budgeted-ahead: There's no budget for November 2027."),
		"a budgeted range reaching past the budget says so: {problems:?}"
	);
}

#[test]
fn every_new_card_matches_actual_on_a_brand_new_empty_budget() {
	every_new_card_matches_actual_on_a_brand_new_empty_budget_comparing(Cards::AllButFormula);
}

#[test]
fn every_new_card_matches_actual_on_a_brand_new_empty_budget_formula_cards() {
	every_new_card_matches_actual_on_a_brand_new_empty_budget_comparing(Cards::FormulaOnly);
}

fn every_new_card_matches_actual_on_a_brand_new_empty_budget_comparing(cards: Cards) {
	// A budget made in Veritas a moment ago: no accounts, no transactions,
	// no budget cells. Each new card is added once in Veritas with nothing
	// set, and again in Actual with the settings a long-time user has
	// (filters and pots that name accounts and categories this budget
	// doesn't have). Then one account and one expense arrive, still with no
	// budget.
	let scratch = Scratch::new("empty");
	let Some(oracle) = oracle() else {
		return;
	};
	let session = block_on(Session::create_budget(
		"Fresh start".to_owned(),
		text(&scratch.join("fresh")),
		veritas_ffi::NumberFormat {
			currency: None,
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
		"2026-11-18".to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	let mut pages = dashboards(&session, "2026-11-13");
	if pages.is_empty() {
		perform(
			&session,
			Command::CreateDashboard {
				name: "Main".to_owned(),
			},
		);
		pages = dashboards(&session, "2026-11-13");
	}
	let page = pages[0].id.clone();
	for (n, kind) in [
		"net-worth-card",
		"cash-flow-card",
		"spending-card",
		"sankey-card",
		"balance-forecast-card",
		"formula-card",
		"monte-carlo-card",
	]
	.into_iter()
	.enumerate()
	{
		perform(
			&session,
			Command::AddWidget {
				page_id: page.clone(),
				kind: kind.to_owned(),
				x: 4,
				y: 3 * i64::try_from(n).unwrap(),
				width: 4,
				height: 3,
				config: blank(),
			},
		);
	}
	let made_here = scratch.join("made-in-veritas.zip");
	export(&session, &made_here);
	session.close().unwrap();

	let actual_made = scratch.join("edited-in-actual.zip");
	apply(
		&oracle,
		&made_here,
		Value::Array(every_new_kind("empty", &page, 40)),
		&actual_made,
		11,
	);
	let session = import(&actual_made, &scratch.join("veritas"));
	let zip = scratch.join("veritas.zip");
	export(&session, &zip);
	let mut compared = 0;
	for today in ["2026-11-13", "2026-12-01", "2027-02-28"] {
		compared += same_cards_as_actual(&oracle, &session, &zip, today, cards);
	}
	assert!(compared >= 3 * (7 + 24), "{compared}");

	let checking = created(
		&perform(
			&session,
			Command::CreateAccount {
				account: veritas_ffi::NewAccount {
					name: "Checking".to_owned(),
					kind: veritas_ffi::NewAccountKind::Checking,
					starting_balance: 0,
					loan: None,
					savings_rate: None,
				},
			},
		),
		EntityKind::Account,
	);
	let mut coffee = entry("first-coffee", &checking, "2026-11-10", -450);
	coffee.payee_name = Some("Corner cafe".to_owned());
	perform(
		&session,
		Command::AddTransaction {
			transaction: coffee,
		},
	);
	let zip = scratch.join("first-expense.zip");
	export(&session, &zip);
	for today in ["2026-11-13", "2026-12-01"] {
		compared += same_cards_as_actual(&oracle, &session, &zip, today, cards);
	}
	assert!(compared >= 5 * (7 + 24), "{compared}");
}

#[test]
fn filters_veritas_cannot_type_or_actual_does_not_define_survive_saves_as_actuals_editor_keeps_them()
 {
	// A card and a custom report whose filters came from a newer Actual: a
	// repeating date (typed as `.raw`), a field and an op Actual 26.12 doesn't
	// define, a named filter and an outflow range. Veritas renames
	// both, which must leave every filter's text exactly as stored; then it
	// drops the first filter and edits another, which must come out as
	// Actual's editor saves the same edit.
	let scratch = Scratch::new("filter-text");
	let Some(oracle) = oracle() else {
		return;
	};
	let plain = r#"{"field":"notes","op":"contains","value":"trip","type":"string"}"#;
	let repeating_value = r#"{"start":"2026-01-31","frequency":"monthly","interval":1,"patterns":[{"type":"day","value":-1}],"skipWeekend":true,"weekendSolveMode":"before","endMode":"never"}"#;
	let repeating =
		format!(r#"{{"field":"date","op":"is","value":{repeating_value},"type":"date"}}"#);
	let unknown_field =
		r#"{"field":"mood","op":"is","value":"happy","type":"string","since":"27.1"}"#;
	let amount = r#"{"field":"amount","op":"gt","value":-50000,"type":"number"}"#;
	let unknown_op = r#"{"field":"notes","op":"startsWith","value":"Re","type":"string"}"#;
	let named = format!(
		r#"{{"field":"category","op":"oneOf","value":["{GROCERIES}","{DINING_OUT}"],"type":"id","customName":"Food"}}"#
	);
	let outflow = r#"{"field":"amount","op":"isbetween","value":{"num1":1000,"num2":90000},"type":"number","options":{"outflow":true}}"#;
	let stored = [
		plain.to_owned(),
		repeating.clone(),
		unknown_field.to_owned(),
		amount.to_owned(),
		unknown_op.to_owned(),
		named.clone(),
		outflow.to_owned(),
	];
	let list = |items: &[&str]| format!("[{}]", items.join(","));
	let all: Vec<&str> = stored.iter().map(String::as_str).collect();
	let base = scratch.join("base.zip");
	apply(
		&oracle,
		&all_features(),
		json!([
			{"op": "addDashboardWidget", "id": "filter-card", "page": MAIN, "type": "summary-card",
				"x": 0, "y": 50, "width": 4, "height": 2,
				"metaText": format!(r#"{{"name":"Filtered","conditions":{},"conditionsOp":"and"}}"#, list(&all))},
			{"op": "updateCustomReport", "id": SPENDING_REPORT,
				"setText": format!(r#"{{"conditions":{}}}"#, list(&all))},
		]),
		&base,
		12,
	);
	let stored_text = |zip: &Path| -> (String, String) {
		let dump = raw_dump(&oracle, zip);
		let meta: Value = serde_json::from_str(
			table(&dump, "dashboard")["filter-card"]["meta"]
				.as_str()
				.unwrap(),
		)
		.unwrap();
		let report = table(&dump, "custom_reports")[SPENDING_REPORT]["conditions"]
			.as_str()
			.unwrap()
			.to_owned();
		let card_text = table(&dump, "dashboard")["filter-card"]["meta"]
			.as_str()
			.unwrap()
			.to_owned();
		let start = card_text.find("\"conditions\":").unwrap() + "\"conditions\":".len();
		let len = serde_json::to_string(&meta["conditions"]).unwrap().len();
		(card_text[start..start + len].to_owned(), report)
	};
	assert_eq!(stored_text(&base), (list(&all), list(&all)));

	let session = import(&base, &scratch.join("veritas"));
	let config = widget(&dashboards(&session, "2026-11-13"), "filter-card")
		.config
		.clone();
	let report = block_on(session.custom_report(
		SPENDING_REPORT.to_owned(),
		"2026-11-13".to_owned(),
		CancelToken::new(),
	))
	.unwrap()
	.settings;
	assert_eq!(
		config.conditions, report.conditions,
		"the card and the report read the same filters the same way"
	);
	assert_eq!(
		config.conditions.len(),
		5,
		"the field and op Actual doesn't define aren't listed: {:?}",
		config.conditions
	);
	assert_eq!(config.conditions[1].field, RuleField::Date);
	let RuleValue::Raw { json: shown } = &config.conditions[1].value else {
		panic!("a repeating date is raw: {:?}", config.conditions[1]);
	};
	assert_eq!(
		serde_json::from_str::<Value>(shown).unwrap(),
		serde_json::from_str::<Value>(repeating_value).unwrap(),
		"a repeating date comes back with its stored value"
	);
	assert_eq!(config.conditions[4].field, RuleField::AmountOutflow);

	let mut renamed = config.clone();
	renamed.name = Some("Filtered, renamed".to_owned());
	perform(
		&session,
		Command::SetWidgetConfig {
			widget_id: "filter-card".to_owned(),
			config: renamed,
		},
	);
	let mut renamed_report = report.clone();
	renamed_report.name = "Spending, renamed".to_owned();
	perform(
		&session,
		Command::SaveCustomReport {
			settings: renamed_report,
		},
	);
	let renamed_zip = scratch.join("renamed.zip");
	export(&session, &renamed_zip);
	assert_eq!(
		stored_text(&renamed_zip),
		(list(&all), list(&all)),
		"a rename leaves every filter's text as stored"
	);

	let mut edited = config.clone();
	edited.conditions.remove(0);
	let at = edited
		.conditions
		.iter()
		.position(|condition| condition.field == RuleField::Amount)
		.unwrap();
	edited.conditions[at].value = RuleValue::Amount { amount: -60_000 };
	perform(
		&session,
		Command::SetWidgetConfig {
			widget_id: "filter-card".to_owned(),
			config: edited.clone(),
		},
	);
	let mut edited_report = report;
	edited_report.conditions = edited.conditions.clone();
	perform(
		&session,
		Command::SaveCustomReport {
			settings: edited_report,
		},
	);
	let ours = scratch.join("veritas-edit.zip");
	export(&session, &ours);

	let new_amount = r#"{"field":"amount","op":"gt","value":-60000,"type":"number"}"#;
	let actuals_edit = list(&[
		&repeating,
		unknown_field,
		new_amount,
		unknown_op,
		&named,
		outflow,
	]);
	let theirs = scratch.join("actual-edit.zip");
	apply(
		&oracle,
		&base,
		json!([
			{"op": "updateWidgetMeta", "id": "filter-card",
				"setText": format!(r#"{{"conditions":{actuals_edit}}}"#)},
			{"op": "updateCustomReport", "id": SPENDING_REPORT,
				"setText": format!(r#"{{"conditions":{actuals_edit}}}"#)},
		]),
		&theirs,
		13,
	);
	assert_eq!(stored_text(&theirs), (actuals_edit.clone(), actuals_edit));
	assert_eq!(
		stored_text(&ours),
		stored_text(&theirs),
		"Veritas's edit against Actual's"
	);
}

#[test]
fn a_daily_or_weekly_net_worth_card_whose_range_starts_after_today_shows_what_actual_shows() {
	// A static range that starts after today, as when the clock is behind
	// the months a card was set to. Actual clamps a daily or weekly range's
	// end to today and still draws the first period, with the net worth as
	// of today; Veritas must show the same point and headline, not an empty
	// card reading 0.
	let scratch = Scratch::new("net-worth-ahead");
	let Some(oracle) = oracle() else {
		return;
	};
	let ahead = json!({"start": "2026-10", "end": "2026-11", "mode": "static"});
	let ops: Vec<Value> = ["Daily", "Weekly", "Monthly"]
		.into_iter()
		.enumerate()
		.map(|(n, interval)| {
			json!({"op": "addDashboardWidget", "id": format!("ahead-{interval}"), "page": DEEP_DIVE,
				"type": "net-worth-card", "x": 0, "y": 80 + 2 * i64::try_from(n).unwrap(), "width": 4, "height": 2,
				"meta": {"interval": interval, "timeFrame": ahead}})
		})
		.collect();
	let actual_made = scratch.join("ahead.zip");
	apply(
		&oracle,
		&all_features(),
		Value::Array(ops),
		&actual_made,
		14,
	);
	let session = import(&actual_made, &scratch.join("veritas"));
	let zip = scratch.join("veritas.zip");
	export(&session, &zip);
	same_cards_as_actual(&oracle, &session, &zip, "2026-04-01", Cards::AllButFormula);
}

/// Everything the dashboard editor shows, as text: `WidgetView` holds
/// floats, so it compares through `Debug`.
fn editor(session: &Session) -> String {
	let reports: Vec<_> = session
		.custom_reports()
		.unwrap()
		.into_iter()
		.map(|item| {
			let view = block_on(session.custom_report(
				item.id.clone(),
				"2026-11-13".to_owned(),
				CancelToken::new(),
			))
			.unwrap();
			(item, view.settings)
		})
		.collect();
	format!("{:#?}\n{reports:#?}", dashboards(session, "2026-11-13"))
}

#[test]
fn every_dashboard_edit_is_one_undo_step_and_survives_redo_and_a_reopen() {
	let scratch = Scratch::new("undo");
	let dir = scratch.join("veritas");
	let session = import(&all_features(), &dir);
	let mut shown = vec![editor(&session)];
	let mut step = |command: Command| -> Change {
		let change = perform(&session, command);
		let now = editor(&session);
		assert_ne!(&now, shown.last().unwrap(), "every edit changes the editor");
		shown.push(now);
		change
	};

	let page = created(
		&step(Command::CreateDashboard {
			name: "Trips".to_owned(),
		}),
		EntityKind::DashboardPage,
	);
	let card = created(
		&step(Command::AddWidget {
			page_id: page.clone(),
			kind: "summary-card".to_owned(),
			x: 0,
			y: 0,
			width: 4,
			height: 2,
			config: WidgetConfig {
				name: Some("Trips".to_owned()),
				conditions: vec![condition("notes", "hasTags", json!("#trip"))],
				..blank()
			},
		}),
		EntityKind::Widget,
	);
	let mut config = blank();
	config.name = Some("All trips".to_owned());
	config.summary = Some("avgPerTransact".to_owned());
	config.conditions = vec![
		condition("notes", "hasTags", json!("#trip")),
		condition("amount", "lt", json!(0)),
	];
	config.time_frame = frame("lastYear", "", "");
	step(Command::SetWidgetConfig {
		widget_id: card.clone(),
		config,
	});
	step(Command::PlaceWidget {
		widget_id: card.clone(),
		x: 8,
		y: 1,
		width: 4,
		height: 3,
	});
	step(Command::RenameDashboard {
		page_id: page.clone(),
		name: "Travel".to_owned(),
	});
	step(Command::MoveDashboard {
		page_id: page.clone(),
		before_page_id: Some(MAIN.to_owned()),
	});
	let spending = block_on(session.custom_report(
		SPENDING_REPORT.to_owned(),
		"2026-11-13".to_owned(),
		CancelToken::new(),
	))
	.unwrap()
	.settings;
	let mut report = spending.clone();
	report.name = "Trip spending".to_owned();
	report.conditions = vec![condition("notes", "hasTags", json!("#trip"))];
	report.conditions_or = false;
	let report_id = created(
		&step(Command::CreateCustomReport { settings: report }),
		EntityKind::CustomReport,
	);
	step(Command::AddWidget {
		page_id: page.clone(),
		kind: "custom-report".to_owned(),
		x: 0,
		y: 3,
		width: 4,
		height: 2,
		config: WidgetConfig {
			report_id: Some(report_id),
			show_balance: None,
			forecast_lines: None,
			forecast_accounts: None,
			forecast_account_names: Vec::new(),
			forecast_max_lines: 4,
			monte_carlo: None,
			period: None,
			spending: None,
			..blank()
		},
	});
	let mut filtered = spending;
	filtered
		.conditions
		.push(condition("amount", "lt", json!(-1000)));
	filtered.conditions_or = true;
	step(Command::SaveCustomReport { settings: filtered });
	step(Command::RemoveWidget {
		widget_id: SPENDING_CARD.to_owned(),
	});
	step(Command::DeleteDashboard {
		page_id: DEEP_DIVE.to_owned(),
	});

	let steps = shown.len() - 1;
	for n in (0..steps).rev() {
		session.undo().unwrap();
		assert_eq!(editor(&session), shown[n], "undoing step {}", n + 1);
	}
	for (n, expected) in shown.iter().enumerate().skip(1) {
		session.redo().unwrap();
		assert_eq!(&editor(&session), expected, "redoing step {n}");
	}
	session.close().unwrap();
	let reopened = open(&dir);
	assert_eq!(&editor(&reopened), shown.last().unwrap(), "after a reopen");
	assert!(
		dashboards(&reopened, "2026-11-13")
			.iter()
			.all(|page| page.id != DEEP_DIVE)
	);
}

#[test]
fn the_budget_analysis_cards_show_balance_reads_and_saves_as_actuals_card_does() {
	// Two cards Actual made: one with showBalance stored beside keys Veritas
	// never reads, one without it. Veritas turns the first off and the second
	// on; Actual's handler makes the same change. The meta text must match
	// byte for byte, and the card's numbers must not move.
	let scratch = Scratch::new("show-balance");
	let Some(oracle) = oracle() else {
		return;
	};
	let stored = r#"{"name":"Plan","graphType":"Line","showBalance":true,"balanceOnly":false,"futureKey":{"nested":[1,2.5,null]},"showHiddenCategories":true}"#;
	let base = scratch.join("base.zip");
	apply(
		&oracle,
		&all_features(),
		json!([
			{"op": "addDashboardWidget", "id": "with-key", "page": MAIN, "type": "budget-analysis-card",
				"x": 0, "y": 50, "width": 4, "height": 2, "metaText": stored},
			{"op": "addDashboardWidget", "id": "without-key", "page": MAIN, "type": "budget-analysis-card",
				"x": 4, "y": 50, "width": 4, "height": 2, "metaText": r#"{"graphType":"Bar"}"#},
		]),
		&base,
		9,
	);
	let session = import(&base, &scratch.join("veritas"));
	let pages = dashboards(&session, "2026-11-13");
	let with_key = widget(&pages, "with-key").clone();
	let without_key = widget(&pages, "without-key").clone();
	assert_eq!(with_key.config.show_balance, Some(true));
	assert_eq!(
		without_key.config.show_balance, None,
		"absent reads nil, which Actual shows"
	);

	let mut off = with_key.config.clone();
	off.show_balance = Some(false);
	let change = perform(
		&session,
		Command::SetWidgetConfig {
			widget_id: "with-key".to_owned(),
			config: off,
		},
	);
	assert!(!change.entities.is_empty());
	let mut on = without_key.config.clone();
	on.show_balance = Some(true);
	perform(
		&session,
		Command::SetWidgetConfig {
			widget_id: "without-key".to_owned(),
			config: on,
		},
	);
	let after = dashboards(&session, "2026-11-13");
	assert_eq!(widget(&after, "with-key").config.show_balance, Some(false));
	assert_eq!(
		widget(&after, "without-key").config.show_balance,
		Some(true)
	);
	assert_eq!(
		widget(&after, "with-key").view,
		with_key.view,
		"showBalance only hides a line, the figures stay"
	);

	let ours_zip = scratch.join("veritas.zip");
	export(&session, &ours_zip);
	let theirs_zip = scratch.join("actual.zip");
	apply(
		&oracle,
		&base,
		json!([
			{"op": "updateWidgetMeta", "id": "with-key", "setText": r#"{"showBalance":false}"#},
			{"op": "updateWidgetMeta", "id": "without-key", "setText": r#"{"showBalance":true}"#},
		]),
		&theirs_zip,
		10,
	);
	let ours = raw_dump(&oracle, &ours_zip);
	let theirs = raw_dump(&oracle, &theirs_zip);
	for id in ["with-key", "without-key"] {
		assert_eq!(
			table(&ours, "dashboard")[id]["meta"],
			table(&theirs, "dashboard")[id]["meta"],
			"{id}"
		);
	}

	session.undo().unwrap();
	assert_eq!(
		widget(&dashboards(&session, "2026-11-13"), "without-key")
			.config
			.show_balance,
		None,
		"each save is one undo step"
	);
	session.undo().unwrap();
	let undone_zip = scratch.join("undone.zip");
	export(&session, &undone_zip);
	assert_eq!(
		table(&raw_dump(&oracle, &undone_zip), "dashboard")["with-key"]["meta"],
		json!(stored),
		"undo puts the original text back byte for byte"
	);
}

#[test]
fn monte_carlo_one_off_withdrawals_save_as_actuals_editor_saves_them() {
	// A card Actual made with one lump sum beside keys Veritas never reads.
	// Veritas changes its amount and adds a second; the meta keeps every
	// other byte, the card draws what Actual's card code draws for the
	// saved meta, and one undo puts the original text back.
	let scratch = Scratch::new("lump-sums");
	let Some(oracle) = oracle() else {
		return;
	};
	let stored = r##"{"name":"Retire","simulationCount":1000,"taxModel":"bands","lumpSums":[{"id":"house","age":62,"amount":15000000,"adjustsWithInflation":false,"note":"deposit"}],"futureKey":{"nested":[1,2.5,null]},"timeFrame":{"start":"2026-01","end":"2026-03","mode":"static"},"conditions":[{"field":"notes","op":"hasTags","value":"#x","type":"string"}],"conditionsOp":"and"}"##;
	let base = scratch.join("base.zip");
	apply(
		&oracle,
		&all_features(),
		json!([
			{"op": "addDashboardWidget", "id": "retire", "page": MAIN, "type": "monte-carlo-card",
				"x": 0, "y": 50, "width": 4, "height": 2, "metaText": stored},
		]),
		&base,
		9,
	);
	let session = import(&base, &scratch.join("veritas"));
	let before = widget(&dashboards(&session, "2026-11-13"), "retire").clone();
	let settings = before.config.monte_carlo.clone().unwrap();
	assert!(settings.uses_tax_bands);
	assert_eq!(settings.current_age, 60.0);
	assert_eq!(settings.lump_sums.len(), 1);
	assert_eq!(settings.lump_sums[0].amount, 15_000_000);
	assert!(settings.pots.iter().any(|pot| pot.is_surplus));

	let mut config = before.config.clone();
	let editor = config.monte_carlo.as_mut().unwrap();
	editor.lump_sums[0].amount = 9_000_000;
	editor.lump_sums.push(MonteCarloLumpSum {
		id: "car".to_owned(),
		name: "Car".to_owned(),
		age: 65.0,
		amount: 2_000_000,
		adjusts_with_inflation: true,
		source_pot_id: Some("pot-1".to_owned()),
		tax_rate: 0.0,
		taxable_fraction: 0.5,
	});
	editor.current_age = 20.0;
	perform(
		&session,
		Command::SetWidgetConfig {
			widget_id: "retire".to_owned(),
			config,
		},
	);
	let after = widget(&dashboards(&session, "2026-11-13"), "retire").clone();
	assert_eq!(
		after.config.monte_carlo.as_ref().unwrap().lump_sums.len(),
		2
	);
	assert_ne!(after.view, before.view, "the plan changed, so the card did");

	let ours_zip = scratch.join("veritas.zip");
	export(&session, &ours_zip);
	assert_eq!(
		table(&raw_dump(&oracle, &ours_zip), "dashboard")["retire"]["meta"],
		json!(
			r##"{"name":"Retire","simulationCount":1000,"taxModel":"bands","lumpSums":[{"id":"house","age":62,"amount":9000000,"adjustsWithInflation":false,"note":"deposit"},{"id":"car","name":"Car","age":65,"amount":2000000,"adjustsWithInflation":true,"sourcePotId":"pot-1","taxRate":0,"taxableFraction":0.5}],"futureKey":{"nested":[1,2.5,null]},"timeFrame":{"start":"2026-01","end":"2026-03","mode":"static"},"conditions":[{"field":"notes","op":"hasTags","value":"#x","type":"string"}],"conditionsOp":"and"}"##
		),
		"only lumpSums changes, and only the edited key inside it; a time frame and filters the card never shows stay"
	);
	let saved: Value = serde_json::from_str(
		table(&raw_dump(&oracle, &ours_zip), "dashboard")["retire"]["meta"]
			.as_str()
			.unwrap(),
	)
	.unwrap();
	let request = scratch.join("request.json");
	std::fs::write(
		&request,
		json!([{"id": "retire", "type": "monte-carlo-card", "meta": saved}]).to_string(),
	)
	.unwrap();
	let theirs: Value = serde_json::from_slice(&node(
		&oracle,
		&["widgets", &text(&ours_zip), &text(&request)],
		"2026-11-13",
		1,
	))
	.unwrap();
	assert_eq!(
		as_actual(&after.view).unwrap(),
		theirs_comparable("monte-carlo-card", &theirs["retire"], "2026-11-13"),
		"Actual's card code draws the saved plan the same"
	);

	// The report page's run detail for the saved plan: the run Actual's
	// percentile picker opens, year by year, lump sums included.
	for percentile in [0.0, 0.5, 1.0] {
		let ours =
			block_on(session.monte_carlo_run("retire".to_owned(), percentile, CancelToken::new()))
				.unwrap();
		std::fs::write(
			&request,
			json!([{"id": "retire", "type": "monte-carlo-card", "meta": saved, "capturePercentile": percentile}])
				.to_string(),
		)
		.unwrap();
		let theirs: Value = serde_json::from_slice(&node(
			&oracle,
			&["widgets", &text(&ours_zip), &text(&request)],
			"2026-11-13",
			1,
		))
		.unwrap();
		let picked = &theirs["retire"]["picked"];
		assert_eq!(
			picked["simulationIndex"].as_u64(),
			Some(u64::from(ours.simulation_index)),
			"{percentile}"
		);
		let rows = picked["runDetail"].as_array().unwrap();
		assert_eq!(ours.years.len(), rows.len());
		assert_eq!(ours.lump_sum_names, vec!["".to_owned(), "Car".to_owned()]);
		for (year, row) in ours.years.iter().zip(rows) {
			let number = |key: &str| row[key].as_f64().unwrap();
			let numbers = |key: &str| -> Vec<f64> {
				row[key]
					.as_array()
					.unwrap()
					.iter()
					.map(|value| value.as_f64().unwrap())
					.collect()
			};
			assert_eq!(year.lump_sum_withdrawal, number("lumpSumWithdrawal"));
			assert_eq!(year.lump_sum_tax, number("lumpSumTax"));
			assert_eq!(year.lump_sum_amounts, numbers("lumpSumAmounts"));
			assert_eq!(year.pot_lump_sums, numbers("potLumpSums"));
			assert_eq!(year.end_balance, number("endBalance"));
			assert_eq!(year.growth, number("growth"));
			assert_eq!(year.spent, number("spent"));
			assert_eq!(year.after_depletion, row.get("afterDepletion").is_some());
			assert_eq!(
				year.inaccessible_balance,
				row.get("inaccessibleBalance").and_then(Value::as_f64)
			);
		}
		assert!(
			ours.years.iter().any(|year| year.lump_sum_withdrawal > 0.0),
			"{percentile}: a lump sum shows in the run"
		);
	}
	assert!(
		block_on(session.monte_carlo_run(SPENDING_CARD.to_owned(), 0.5, CancelToken::new()))
			.is_err(),
		"only a Monte Carlo card has runs"
	);

	// The report page around it: the runs list in Actual's worst-first
	// order, each row opening the run it names, and the histogram's bars.
	let report =
		block_on(session.monte_carlo_report("retire".to_owned(), CancelToken::new())).unwrap();
	std::fs::write(
		&request,
		json!([{"id": "retire", "type": "monte-carlo-card", "meta": saved, "rank": true}])
			.to_string(),
	)
	.unwrap();
	let theirs: Value = serde_json::from_slice(&node(
		&oracle,
		&["widgets", &text(&ours_zip), &text(&request)],
		"2026-11-13",
		1,
	))
	.unwrap();
	let ranked: Vec<u64> = theirs["retire"]["ranked"]
		.as_array()
		.unwrap()
		.iter()
		.map(|index| index.as_u64().unwrap())
		.collect();
	assert_eq!(
		report
			.runs
			.iter()
			.map(|run| u64::from(run.simulation_index))
			.collect::<Vec<_>>(),
		ranked,
		"the runs list's order"
	);
	let histogram = theirs["retire"]["result"]["depletionHistogram"]
		.as_array()
		.unwrap();
	assert_eq!(report.histogram.len(), histogram.len());
	for (ours, theirs) in report.histogram.iter().zip(histogram) {
		assert_eq!(u64::from(ours.count), theirs["count"].as_u64().unwrap());
		assert_eq!(ours.age, 60.0 + theirs["year"].as_f64().unwrap() - 1.0);
	}
	assert_eq!(
		report.failed_count + report.survived_count,
		report.simulation_count
	);
	let worst = report.runs[0];
	let opened = block_on(session.monte_carlo_run_at(
		"retire".to_owned(),
		worst.simulation_index,
		CancelToken::new(),
	))
	.unwrap();
	assert_eq!(opened.simulation_index, worst.simulation_index);
	let median =
		block_on(session.monte_carlo_run("retire".to_owned(), 0.0, CancelToken::new())).unwrap();
	assert_eq!(
		opened, median,
		"the worst row opens the same run as the worst-run picker"
	);
	assert_eq!(opened.pot_balances.len(), opened.years.len());
	assert_eq!(opened.cashflow.points.len(), opened.years.len());
	assert!(
		block_on(session.monte_carlo_run_at(
			"retire".to_owned(),
			report.simulation_count,
			CancelToken::new()
		))
		.is_err(),
		"a run past the last is refused"
	);

	session.undo().unwrap();
	let undone_zip = scratch.join("undone.zip");
	export(&session, &undone_zip);
	assert_eq!(
		table(&raw_dump(&oracle, &undone_zip), "dashboard")["retire"]["meta"],
		json!(stored),
		"undo puts the original text back byte for byte"
	);
}

#[test]
fn a_settings_save_keeps_keys_veritas_does_not_know_exactly_as_actuals_save_does() {
	// A card Actual configured, with keys from a newer Actual and nested
	// values Veritas never reads. Veritas changes its name, filters and
	// time frame; Actual makes the same change with its own handler. The
	// stored meta text must come out byte for byte the same.
	let scratch = Scratch::new("meta");
	let Some(oracle) = oracle() else {
		return;
	};
	let content = r#"{"type":"percentage","divisorConditions":[{"field":"amount","op":"lt","value":0,"type":"number"}],"divisorConditionsOp":"and","futureInner":["keep"]}"#;
	let quoted = |text: &str| serde_json::to_string(text).unwrap();
	let meta_text = format!(
		r##"{{"name":"Trips","futureKey":{{"nested":[1,2.5,-0.125,1e+21,"x\"y\\z",null,true]}},"comparisonMode":"previousYear","content":{},"emoji":{},"timeFrame":{{"start":"2026-01","end":"2026-03","mode":"static"}},"conditions":[{{"field":"notes","op":"hasTags","value":"#trip","type":"string","customName":"Trip tag"}}],"conditionsOp":"and","zeroAndBig":[0,12345678901234567000,0.1]}}"##,
		quoted(content),
		quoted("café ☕ 😀\u{2028}line\u{0001}"),
	);
	let base = scratch.join("base.zip");
	apply(
		&oracle,
		&all_features(),
		json!([{"op": "addDashboardWidget", "id": "meta-card", "page": MAIN, "type": "summary-card",
			"x": 0, "y": 50, "width": 4, "height": 2, "metaText": meta_text}]),
		&base,
		7,
	);
	let before = table(&raw_dump(&oracle, &base), "dashboard")["meta-card"]["meta"]
		.as_str()
		.unwrap()
		.to_owned();

	let session = import(&base, &scratch.join("veritas"));
	let mut config = widget(&dashboards(&session, "2026-11-13"), "meta-card")
		.config
		.clone();
	assert_eq!(config.conditions.len(), 1);
	config.name = Some("Trips abroad".to_owned());
	config
		.conditions
		.push(condition("amount", "lt", json!(-1000)));
	config.conditions_or = true;
	config.time_frame = frame("static", "2025-12", "2026-06");
	config.summary = Some("avgPerMonth".to_owned());
	perform(
		&session,
		Command::SetWidgetConfig {
			widget_id: "meta-card".to_owned(),
			config: config.clone(),
		},
	);
	let ours_zip = scratch.join("veritas.zip");
	export(&session, &ours_zip);
	let ours = table(&raw_dump(&oracle, &ours_zip), "dashboard")["meta-card"]["meta"]
		.as_str()
		.unwrap()
		.to_owned();

	let theirs_zip = scratch.join("actual.zip");
	let set_text = format!(
		r#"{{"name":"Trips abroad","conditionsOp":"or","timeFrame":{{"start":"2025-12","end":"2026-06","mode":"static"}},"content":{}}}"#,
		quoted(&content.replace("percentage", "avgPerMonth")),
	);
	apply(
		&oracle,
		&base,
		json!([{"op": "updateWidgetMeta", "id": "meta-card",
			"appendConditionsText": r#"[{"field":"amount","op":"lt","value":-1000,"type":"number"}]"#,
			"setText": set_text}]),
		&theirs_zip,
		8,
	);
	let theirs = table(&raw_dump(&oracle, &theirs_zip), "dashboard")["meta-card"]["meta"]
		.as_str()
		.unwrap()
		.to_owned();
	assert_eq!(
		ours, theirs,
		"Veritas's save against Actual's, from\n{before}"
	);
	for kept in [
		r#""futureKey":{"nested":[1,2.5,-0.125,1e+21,"x\"y\\z",null,true]}"#,
		r#""comparisonMode":"previousYear""#,
		r#""customName":"Trip tag""#,
		r#"\"futureInner\":[\"keep\"]"#,
	] {
		assert!(ours.contains(kept), "{kept} kept in {ours}");
	}

	perform(
		&session,
		Command::SetWidgetConfig {
			widget_id: "meta-card".to_owned(),
			config,
		},
	);
	session.undo().unwrap();
	session.undo().unwrap();
	let restored = widget(&dashboards(&session, "2026-11-13"), "meta-card")
		.config
		.clone();
	assert_eq!(restored.name.as_deref(), Some("Trips"));
	let undone_zip = scratch.join("undone.zip");
	export(&session, &undone_zip);
	assert_eq!(
		table(&raw_dump(&oracle, &undone_zip), "dashboard")["meta-card"]["meta"],
		json!(before),
		"undo puts the original text back byte for byte"
	);
}

#[test]
fn dashboards_are_listed_in_actuals_order() {
	// Actual 26.12 lists dashboard pages by `sort_order`, then id, and opens
	// the first one. A page created later whose id happens to sort first must
	// not jump ahead of Main, a page moved in Actual keeps its place in
	// Veritas, and a page Veritas creates goes last in both apps.
	let scratch = Scratch::new("page-order");
	let Some(oracle) = oracle() else {
		return;
	};
	let zip = scratch.join("pages.zip");
	apply(
		&oracle,
		&all_features(),
		json!([
			{"op": "createDashboardPage", "id": "0a000000-0000-4000-8000-000000000001", "name": "Taxes"},
			{"op": "createDashboardPage", "id": "ff000000-0000-4000-8000-000000000002", "name": "Zoo"},
			{"op": "moveDashboardPage", "id": "ff000000-0000-4000-8000-000000000002", "targetId": MAIN},
		]),
		&zip,
		7,
	);
	let theirs = |zip: &Path| -> Vec<String> {
		serde_json::from_slice::<Value>(&node(
			&oracle,
			&["dashboards", &text(zip)],
			"2026-11-13",
			1,
		))
		.unwrap()["pages"]
			.as_array()
			.unwrap()
			.iter()
			.map(|page| page["name"].as_str().unwrap().to_owned())
			.collect()
	};
	let ours = |session: &Session| -> Vec<String> {
		dashboards(session, "2026-11-13")
			.into_iter()
			.map(|page| page.name)
			.collect()
	};
	assert_eq!(theirs(&zip), ["Zoo", "Main", "Deep dive", "Taxes"]);
	let dir = scratch.join("veritas");
	let session = import(&zip, &dir);
	assert_eq!(ours(&session), theirs(&zip));

	let taxes = dashboards(&session, "2026-11-13")[3].id.clone();
	perform(&session, Command::DeleteDashboard { page_id: taxes });
	for name in ["Budget", "Annual"] {
		perform(
			&session,
			Command::CreateDashboard {
				name: name.to_owned(),
			},
		);
	}
	let expected = ["Zoo", "Main", "Deep dive", "Budget", "Annual"];
	assert_eq!(ours(&session), expected);
	let edited = scratch.join("edited.zip");
	export(&session, &edited);
	assert_eq!(theirs(&edited), expected, "Actual agrees on the export");
	session.close().unwrap();
	assert_eq!(ours(&open(&dir)), expected, "a reopen keeps the order");
}

/// What Actual stores for each page: its `sort_order` and the rest of the
/// row, by id.
fn page_rows(oracle: &Path, zip: &Path) -> BTreeMap<String, Value> {
	table(&raw_dump(oracle, zip), "dashboard_pages")
		.into_iter()
		.map(|(id, row)| (id, row.clone()))
		.collect()
}

#[test]
fn moving_a_dashboard_writes_what_actuals_dashboard_move_writes() {
	// G2. The same moves made by Veritas's `MoveDashboard` and by Actual's
	// own `dashboard-move` handler leave the same `dashboard_pages` rows,
	// every page renumbered, and Actual lists Veritas's export in Veritas's
	// order. Each move is one undo step.
	let scratch = Scratch::new("page-move");
	let Some(oracle) = oracle() else {
		return;
	};
	const TAXES: &str = "0a000000-0000-4000-8000-000000000001";
	const ZOO: &str = "ff000000-0000-4000-8000-000000000002";
	let start = scratch.join("pages.zip");
	apply(
		&oracle,
		&all_features(),
		json!([
			{"op": "createDashboardPage", "id": TAXES, "name": "Taxes"},
			{"op": "createDashboardPage", "id": ZOO, "name": "Zoo"},
		]),
		&start,
		7,
	);
	let moves: [(&str, Option<&str>); 5] = [
		(ZOO, Some(MAIN)),
		(MAIN, None),
		(TAXES, Some(DEEP_DIVE)),
		(DEEP_DIVE, Some(DEEP_DIVE)),
		(ZOO, Some(TAXES)),
	];

	let dir = scratch.join("veritas");
	let session = import(&start, &dir);
	let names = |session: &Session| -> Vec<String> {
		dashboards(session, "2026-11-13")
			.into_iter()
			.map(|page| page.name)
			.collect()
	};
	let mut shown = vec![names(&session)];
	for (page, before) in moves {
		perform(
			&session,
			Command::MoveDashboard {
				page_id: page.to_owned(),
				before_page_id: before.map(str::to_owned),
			},
		);
		shown.push(names(&session));
	}
	assert_eq!(
		shown.last().unwrap(),
		&["Zoo", "Taxes", "Deep dive", "Main"]
	);
	for refused in [
		Command::MoveDashboard {
			page_id: "no-such-page".to_owned(),
			before_page_id: None,
		},
		Command::MoveDashboard {
			page_id: ZOO.to_owned(),
			before_page_id: Some("no-such-page".to_owned()),
		},
	] {
		assert!(
			matches!(
				session.perform(refused),
				Err(veritas_ffi::FfiError::NotFound { .. })
			),
			"Actual refuses a page or target it doesn't have"
		);
	}
	let ours = scratch.join("ours.zip");
	export(&session, &ours);

	let theirs = scratch.join("theirs.zip");
	let ops: Vec<Value> = moves
		.iter()
		.map(|(page, before)| json!({"op": "moveDashboardPage", "id": page, "targetId": before}))
		.collect();
	apply(&oracle, &start, Value::Array(ops), &theirs, 7);
	assert_eq!(
		page_rows(&oracle, &ours),
		page_rows(&oracle, &theirs),
		"Actual writes the same dashboard_pages rows"
	);
	let listed: Vec<String> = serde_json::from_slice::<Value>(&node(
		&oracle,
		&["dashboards", &text(&ours)],
		"2026-11-13",
		1,
	))
	.unwrap()["pages"]
		.as_array()
		.unwrap()
		.iter()
		.map(|page| page["name"].as_str().unwrap().to_owned())
		.collect();
	assert_eq!(
		&listed,
		shown.last().unwrap(),
		"Actual reads the export in order"
	);

	let mut expected = shown.clone();
	expected.dedup();
	for n in (0..expected.len() - 1).rev() {
		session.undo().unwrap();
		assert_eq!(names(&session), expected[n], "undoing move {}", n + 1);
	}
}

#[test]
fn a_widget_whose_page_is_gone_shows_on_the_first_page_and_keeps_its_page() {
	// G3. A widget synced from a device whose seeded page had another id
	// points at a page this file doesn't have. Actual keeps the row live and
	// its dashboard hook shows it on the first page by `sort_order`
	// (`dc/hooks/useDashboardPages.ts:18-38`). That hook is React, so the
	// oracle can't run it: the oracle makes the row through Actual's own
	// `dashboard-add-widget` and moves Deep dive first, and the test checks
	// Veritas adopts it there and never rewrites its page.
	let scratch = Scratch::new("orphan");
	let Some(oracle) = oracle() else {
		return;
	};
	const ORPHAN: &str = "0e000000-0000-4000-8000-00000000000a";
	const OTHER_DEVICE_PAGE: &str = "d0000000-0000-4000-8000-0000000000aa";
	let zip = scratch.join("orphan.zip");
	apply(
		&oracle,
		&all_features(),
		json!([
			{"op": "addDashboardWidget", "id": ORPHAN, "page": OTHER_DEVICE_PAGE, "type": "markdown-card",
				"x": 0, "y": 60, "width": 4, "height": 2, "meta": {"content": "From my phone"}},
			{"op": "moveDashboardPage", "id": DEEP_DIVE, "targetId": MAIN},
		]),
		&zip,
		7,
	);
	let stored = table(&raw_dump(&oracle, &zip), "dashboard")[ORPHAN].clone();
	assert_eq!(stored["dashboard_page_id"], json!(OTHER_DEVICE_PAGE));
	assert_eq!(
		stored["tombstone"],
		json!(0),
		"Actual keeps the widget live"
	);

	let session = import(&zip, &scratch.join("veritas"));
	let pages = dashboards(&session, "2026-11-13");
	let holding: Vec<&str> = pages
		.iter()
		.filter(|page| page.widgets.iter().any(|widget| widget.id == ORPHAN))
		.map(|page| page.id.as_str())
		.collect();
	assert_eq!(holding, [DEEP_DIVE], "only on the first page");
	assert!(matches!(
		&widget(&pages, ORPHAN).view,
		WidgetView::Markdown { text, .. } if text == "From my phone"
	));

	perform(
		&session,
		Command::PlaceWidget {
			widget_id: ORPHAN.to_owned(),
			x: 4,
			y: 0,
			width: 4,
			height: 2,
		},
	);
	perform(
		&session,
		Command::MoveDashboard {
			page_id: MAIN.to_owned(),
			before_page_id: Some(DEEP_DIVE.to_owned()),
		},
	);
	let pages = dashboards(&session, "2026-11-13");
	assert_eq!(pages[0].id, MAIN);
	assert!(pages[0].widgets.iter().any(|widget| widget.id == ORPHAN));
	assert!(pages[1].widgets.iter().all(|widget| widget.id != ORPHAN));

	let exported = scratch.join("exported.zip");
	export(&session, &exported);
	let written = table(&raw_dump(&oracle, &exported), "dashboard")[ORPHAN].clone();
	assert_eq!(
		written["dashboard_page_id"],
		json!(OTHER_DEVICE_PAGE),
		"adopting is display only"
	);
	assert_eq!(
		(written["x"].clone(), written["y"].clone()),
		(json!(4), json!(0))
	);
}

#[test]
fn adding_and_moving_a_widget_clamp_its_frame_the_same_way() {
	// A frame dragged above or left of the grid, past its right edge, or
	// below the type's minimum size lands on the grid, whether the widget is
	// new or moved.
	let scratch = Scratch::new("clamp");
	let session = import(&all_features(), &scratch.join("veritas"));
	let main = dashboards(&session, "2026-11-13")[0].id.clone();
	let moved = created(
		&perform(
			&session,
			Command::AddWidget {
				page_id: main.clone(),
				kind: "net-worth-card".to_owned(),
				x: 0,
				y: 30,
				width: 4,
				height: 2,
				config: blank(),
			},
		),
		EntityKind::Widget,
	);
	for ((x, y, width, height), expected) in [
		((-3, -2, 1, 1), (0, 0, 3, 2)),
		((11, -5, 4, 1), (8, 0, 4, 2)),
		((-1, 7, 20, 5), (0, 7, 12, 5)),
	] {
		let added = created(
			&perform(
				&session,
				Command::AddWidget {
					page_id: main.clone(),
					kind: "net-worth-card".to_owned(),
					x,
					y,
					width,
					height,
					config: blank(),
				},
			),
			EntityKind::Widget,
		);
		let lands_on_the_grid = |id: &str| {
			let pages = dashboards(&session, "2026-11-13");
			let card = widget(&pages, id);
			assert_eq!(
				(card.x, card.y, card.width, card.height),
				expected,
				"{x}, {y}, {width}x{height}"
			);
		};
		lands_on_the_grid(&added);
		perform(
			&session,
			Command::PlaceWidget {
				widget_id: moved.clone(),
				x,
				y,
				width,
				height,
			},
		);
		lands_on_the_grid(&moved);
	}
}

fn row_json(row: &veritas_reports::QueryRow) -> Value {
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

fn sorted(values: &[Value]) -> Vec<String> {
	let mut keys: Vec<String> = values.iter().map(Value::to_string).collect();
	keys.sort();
	keys
}

#[test]
fn saved_filters_select_the_same_rows_as_actual_on_a_budget_both_apps_edited() {
	// The filter engine on rows the fixture lacks: tags on split lines but
	// not their parent, a tag glued to another, a refund carrying `##trip`,
	// a capitalized tag, a transfer, and dates on month, quarter and year
	// edges, filtered by tags, repeating dates with a weekend rule, amount
	// ranges with outflow and inflow options, and payees on split lines.
	let scratch = Scratch::new("filters");
	let Some(oracle) = oracle() else {
		return;
	};
	let actual_made = edited_in_actual(&oracle, &scratch);
	let dir = scratch.join("veritas");
	let session = import(&actual_made, &dir);
	let mut extra = entry("glued", VISA, "2026-07-31", -3_300);
	extra.payee_id = Some(TRATTORIA.to_owned());
	extra.category_id = Some(DINING_OUT.to_owned());
	extra.notes = Some("#work#trip tapas".to_owned());
	perform(&session, Command::AddTransaction { transaction: extra });
	let zip = scratch.join("veritas.zip");
	export(&session, &zip);
	session.close().unwrap();

	let budget = working_copy_data(&dir);
	let base = veritas_reports::CustomReport::from_row(
		&budget.custom_reports[&veritas_domain::CustomReportId::new(SPENDING_REPORT)],
	)
	.unwrap();
	let month_ends = json!({"start": "2025-11-30", "frequency": "monthly", "interval": 1,
		"patterns": [{"type": "day", "value": -1}], "skipWeekend": true, "weekendSolveMode": "after",
		"endMode": "never"});
	let quarterly = json!({"start": "2025-12-31", "frequency": "monthly", "interval": 3,
		"endMode": "after_n_occurrences", "endOccurrences": 3});
	let cases = [
		json!([{"field": "notes", "op": "hasTags", "value": "#trip", "type": "string"}]),
		json!([{"field": "notes", "op": "hasTags", "value": "#trip #work", "type": "string"}]),
		json!([{"field": "notes", "op": "hasAnyTag", "value": "#Trip #goal", "type": "string"}]),
		json!([{"field": "notes", "op": "contains", "value": "#trip", "type": "string"}]),
		json!([{"field": "date", "op": "is", "value": month_ends, "type": "date"}]),
		json!([{"field": "date", "op": "isapprox", "value": quarterly, "type": "date"}]),
		json!([{"field": "date", "op": "is", "value": "2026-03", "type": "date"},
			{"field": "date", "op": "is", "value": "2025-12-31", "type": "date"}]),
		json!([{"field": "amount", "op": "isbetween", "value": {"num1": 5000, "num2": 2000}, "type": "number", "options": {"outflow": true}}]),
		json!([{"field": "amount", "op": "gte", "value": 1500, "type": "number", "options": {"inflow": true}}]),
		json!([{"field": "payee", "op": "is", "value": TRATTORIA, "type": "id"},
			{"field": "category", "op": "isNot", "value": DINING_OUT, "type": "id"}]),
		json!([{"field": "transfer", "op": "is", "value": true, "type": "boolean"},
			{"field": "notes", "op": "hasTags", "value": "#goal", "type": "string"}]),
		json!([{"field": "parent", "op": "is", "value": true, "type": "boolean"}]),
	];
	let mut requests = Vec::new();
	let mut ours = Vec::new();
	for (index, conditions) in cases.iter().enumerate() {
		for or in [false, true] {
			let mut report = base.clone();
			report.id = veritas_domain::CustomReportId::new(format!("filter-{index}-{or}"));
			report.interval = veritas_reports::Interval::Daily;
			report.conditions = veritas_reports::Json::parse(&conditions.to_string())
				.unwrap()
				.as_array()
				.unwrap()
				.to_vec();
			report.conditions_or = or;
			let (start, end) = ("2025-11-01", "2026-12-31");
			requests.push(json!({
				"id": report.id.to_string(), "startDate": start, "endDate": end, "interval": "Daily",
				"conditions": conditions, "conditionsOp": if or { "or" } else { "and" },
			}));
			let (assets, debts) = veritas_reports::report_rows(&budget, &report, start, end)
				.unwrap_or_else(|error| panic!("{conditions}: {error}"));
			ours.push((report.id.to_string(), conditions.clone(), or, assets, debts));
			if conditions.as_array().unwrap().len() == 1 {
				break;
			}
		}
	}
	let file = scratch.join("requests.json");
	std::fs::write(&file, Value::Array(requests).to_string()).unwrap();
	let theirs: Value = serde_json::from_slice(&node(
		&oracle,
		&["report-rows", &text(&zip), &text(&file)],
		"2026-11-13",
		1,
	))
	.unwrap();
	let mut matched_any = false;
	for (id, conditions, or, assets, debts) in ours {
		for (side, rows) in [("assets", assets), ("debts", debts)] {
			let rows: Vec<Value> = rows.iter().map(row_json).collect();
			matched_any |= !rows.is_empty();
			assert_eq!(
				sorted(&rows),
				sorted(theirs[id.as_str()][side].as_array().unwrap()),
				"{conditions} (or: {or}) {side}"
			);
		}
	}
	assert!(matched_any);
}

#[test]
fn page_order_holds_through_deleting_the_first_page_undo_redo_reopen_and_a_round_trip() {
	// The first page is the one both apps open. Deleting it, creating and
	// undoing pages, redoing them, reopening and taking the file through
	// Actual and back must leave Veritas listing pages exactly as Actual
	// reads the same file.
	let scratch = Scratch::new("page-order-edits");
	let Some(oracle) = oracle() else {
		return;
	};
	let theirs = |zip: &Path| -> Vec<String> {
		serde_json::from_slice::<Value>(&node(
			&oracle,
			&["dashboards", &text(zip)],
			"2026-11-13",
			1,
		))
		.unwrap()["pages"]
			.as_array()
			.unwrap()
			.iter()
			.map(|page| page["name"].as_str().unwrap().to_owned())
			.collect()
	};
	let ours = |session: &Session| -> Vec<String> {
		dashboards(session, "2026-11-13")
			.into_iter()
			.map(|page| page.name)
			.collect()
	};
	let mut exports = 0;
	let mut agrees = |session: &Session, expected: &[&str], what: &str| {
		assert_eq!(ours(session), expected, "{what}");
		exports += 1;
		let zip = scratch.join(&format!("check-{exports}.zip"));
		export(session, &zip);
		assert_eq!(theirs(&zip), expected, "Actual reads the export {what}");
	};
	let create = |session: &Session, name: &str| -> String {
		created(
			&perform(
				session,
				Command::CreateDashboard {
					name: name.to_owned(),
				},
			),
			EntityKind::DashboardPage,
		)
	};

	let dir = scratch.join("veritas");
	let session = import(&all_features(), &dir);
	perform(
		&session,
		Command::DeleteDashboard {
			page_id: MAIN.to_owned(),
		},
	);
	agrees(&session, &["Deep dive"], "after deleting the first page");
	for name in ["One", "Two", "Three"] {
		create(&session, name);
	}
	agrees(
		&session,
		&["Deep dive", "One", "Two", "Three"],
		"after three creates",
	);
	session.undo().unwrap();
	session.undo().unwrap();
	agrees(&session, &["Deep dive", "One"], "after undoing two creates");
	session.redo().unwrap();
	agrees(&session, &["Deep dive", "One", "Two"], "after a redo");
	create(&session, "Four");
	agrees(
		&session,
		&["Deep dive", "One", "Two", "Four"],
		"a create after undone ones goes last",
	);
	for _ in 0..4 {
		session.undo().unwrap();
	}
	agrees(
		&session,
		&["Main", "Deep dive"],
		"undoing back to the start",
	);
	for _ in 0..2 {
		session.redo().unwrap();
	}
	agrees(
		&session,
		&["Deep dive", "One"],
		"redoing the delete and a create",
	);
	session.close().unwrap();
	let session = open(&dir);
	agrees(&session, &["Deep dive", "One"], "after a reopen");

	let ours_zip = scratch.join("veritas.zip");
	export(&session, &ours_zip);
	session.close().unwrap();
	let back = scratch.join("back.zip");
	apply(
		&oracle,
		&ours_zip,
		json!([
			{"op": "createDashboardPage", "id": "00000000-0000-4000-8000-0000000000aa", "name": "From Actual"},
		]),
		&back,
		9,
	);
	assert_eq!(theirs(&back), ["Deep dive", "One", "From Actual"]);
	let returned = import(&back, &scratch.join("returned"));
	agrees(
		&returned,
		&["Deep dive", "One", "From Actual"],
		"after a page made in Actual",
	);
	create(&returned, "Five");
	agrees(
		&returned,
		&["Deep dive", "One", "From Actual", "Five"],
		"a Veritas page after Actual's",
	);
}

/// PAR-6 rule 1 and the line editor (`BalanceForecast.tsx:225-236`,
/// `ForecastSeriesEditor.tsx`): lines edited in Veritas are saved as
/// Actual's editor saves them. A blank name becomes "Line {n}", Clear account
/// limit removes the key, a new line gets an id, line 1 is copied up to the
/// card, and a line nobody touched keeps its text byte for byte, a filter
/// Veritas can't type included. Actual then reads the same lines back and
/// draws the same card from them.
#[test]
fn forecast_lines_edited_in_veritas_are_what_actual_reads_back() {
	let scratch = Scratch::new("forecast-lines");
	let Some(oracle) = oracle() else {
		return;
	};
	let checking = CHECKING;
	let untouched = format!(
		r##"{{"id":"cards","name":"Cards","accounts":["{checking}"],"conditions":[{{"field":"notes","op":"hasTags","value":"#trip","type":"string","customName":"Trip tag"}}],"conditionsOp":"or","shade":0.50}}"##
	);
	let meta_text = format!(
		r#"{{"name":"Compare","timeFrame":{{"start":"2026-11","end":"2027-04","mode":"static"}},"accounts":["{checking}"],"conditions":[],"conditionsOp":"and","series":[{{"id":"all","name":"All","accounts":["{checking}"],"conditions":[],"conditionsOp":"and","color":"teal"}},{untouched},{{"id":"chk","name":"Checking","accounts":["{checking}"],"conditions":[],"conditionsOp":"and"}}]}}"#
	);
	let base = scratch.join("base.zip");
	apply(
		&oracle,
		&all_features(),
		json!([{"op": "addDashboardWidget", "id": "lines-card", "page": MAIN, "type": "balance-forecast-card",
			"x": 0, "y": 50, "width": 4, "height": 3, "metaText": meta_text}]),
		&base,
		7,
	);
	let stored = table(&raw_dump(&oracle, &base), "dashboard")["lines-card"]["meta"]
		.as_str()
		.unwrap()
		.to_owned();
	let untouched = untouched.replace("0.50", "0.5");
	assert!(
		stored.contains(&untouched),
		"Actual stores the line as JSON text: {stored}"
	);
	let session = import(&base, &scratch.join("veritas"));
	let mut config = widget(&dashboards(&session, "2026-11-13"), "lines-card")
		.config
		.clone();
	let mut lines = config.forecast_lines.clone().unwrap();
	assert_eq!(lines.len(), 3);
	assert_eq!(lines[0].account_names, ["Checking"]);
	lines[0].name = " ".to_owned();
	lines[0].accounts = None;
	lines[0].account_names = Vec::new();
	lines[0]
		.conditions
		.push(condition("amount", "lt", json!(0)));
	lines[2].accounts = None;
	lines.push(veritas_ffi::ForecastLineConfig {
		id: String::new(),
		name: "Extra".to_owned(),
		accounts: None,
		account_names: Vec::new(),
		conditions: Vec::new(),
		conditions_or: false,
	});
	config.forecast_lines = Some(lines);
	perform(
		&session,
		Command::SetWidgetConfig {
			widget_id: "lines-card".to_owned(),
			config,
		},
	);
	let ours_zip = scratch.join("veritas.zip");
	export(&session, &ours_zip);
	let saved = table(&raw_dump(&oracle, &ours_zip), "dashboard")["lines-card"]["meta"]
		.as_str()
		.unwrap()
		.to_owned();
	assert!(
		saved.contains(&untouched),
		"the line nobody edited keeps its text: {saved}"
	);
	let ours: Value = serde_json::from_str(&saved).unwrap();
	let series = ours["series"].as_array().unwrap();
	assert_eq!(series.len(), 4);
	assert_eq!(series[0]["name"], "Line 1");
	assert_eq!(
		series[0]["color"], "teal",
		"a key Veritas doesn't edit stays"
	);
	assert!(series[0].get("accounts").is_none());
	assert!(
		series[2].get("accounts").is_none(),
		"Clear account limit removes the key"
	);
	assert!(series[3]["id"].as_str().is_some_and(|id| !id.is_empty()));
	assert!(series[3].get("accounts").is_none());
	assert!(
		ours.get("accounts").is_none(),
		"line 1's absent accounts are copied up"
	);
	assert_eq!(ours["conditions"], series[0]["conditions"]);
	assert_eq!(ours["conditionsOp"], series[0]["conditionsOp"]);

	let read_back: Value = serde_json::from_slice(&node(
		&oracle,
		&["dashboards", &text(&ours_zip)],
		"2026-11-13",
		1,
	))
	.unwrap();
	let theirs = read_back["widgets"]
		.as_array()
		.unwrap()
		.iter()
		.find(|widget| widget["id"] == "lines-card")
		.unwrap()["meta"]
		.clone();
	for key in ["series", "accounts", "conditions", "conditionsOp"] {
		assert_eq!(
			theirs.get(key),
			ours.get(key),
			"Actual reads back the same {key}"
		);
	}
	assert!(
		same_cards_as_actual(
			&oracle,
			&session,
			&ours_zip,
			"2026-11-13",
			Cards::ForecastOnly
		) > 0
	);
	let pages = dashboards(&session, "2026-11-13");
	let WidgetView::BalanceForecast {
		lines: drawn,
		contributors: None,
		..
	} = &widget(&pages, "lines-card").view
	else {
		panic!("the card draws its lines and no panel");
	};
	assert_eq!(drawn.len(), 4);
}

/// The budget as Veritas computes on it: the native working copy, not an
/// Actual file.
fn working_copy_data(dir: &std::path::Path) -> veritas_domain::BudgetData {
	veritas_store::WorkingCopy::open_read_only(
		&dir.join("db.sqlite"),
		veritas_domain::ReadOnlyReason::OpenElsewhere,
	)
	.unwrap()
	.load()
	.unwrap()
}
