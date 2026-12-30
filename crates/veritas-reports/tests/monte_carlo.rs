//! D73: the Monte Carlo card, compared with Actual's own
//! `runMonteCarloSimulation`, run by the oracle (`widgets`) on the same
//! fixture and meta. On arm64 every value matches bit for bit, since the
//! engine runs V8's own fdlibm; raw values may still differ by 1e-9
//! relative (an absolute 1e-9 below magnitude 1) for an oracle on another
//! V8 build (`docs/oracle.md`). What the card and graph display, and every
//! count and depletion year, must be identical.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod support;

use serde_json::{Map, Value, json};
use support::actual::{fixture, oracle};
use veritas_domain::BudgetData;
use veritas_reports::monte_carlo::{
	CashflowSeries, CashflowSeriesKind, DEFAULT_SIMULATION_SEED, FanView, Funding,
	MonteCarloConfig, MonteCarloParams, MonteCarloResult, PlanComparison, RuleAction,
	RuleExplanation, RunDetailRow, SeriesColor, SpentVersusPlan, cashflow_chart, fan_chart,
	monte_carlo_config_from_meta, monte_carlo_horizon_years, monte_carlo_report,
	monte_carlo_run_detail, monte_carlo_run_detail_at, pot_balances, rank_runs_worst_first,
	rule_figures, run_figures, run_monte_carlo_simulation, run_summaries,
};
use veritas_reports::{Json, MonteCarloCard, monte_carlo_card};

const ORACLE_TODAY: &str = "2026-11-09";
const TOLERANCE: f64 = 1e-9;

fn meta(value: &Value) -> Option<Json> {
	(!value.is_null()).then(|| Json::parse(&value.to_string()).unwrap())
}

/// A whole number as JSON writes an integer, so it compares equal to the
/// oracle's.
fn num(value: f64) -> Value {
	if value.is_finite() && value.fract() == 0.0 && value.abs() < 9e15 {
		json!(value as i64)
	} else {
		json!(value)
	}
}

fn nums(values: &[f64]) -> Value {
	Value::Array(values.iter().copied().map(num).collect())
}

fn opt(value: Option<f64>) -> Value {
	value.map_or(Value::Null, num)
}

fn explanation_json(explanation: &RuleExplanation) -> Value {
	match explanation {
		RuleExplanation::Anchor { rate } => json!({"kind": "anchor", "rate": num(*rate)}),
		RuleExplanation::FloorCeiling {
			rate,
			unclamped,
			floor,
			ceiling,
			applied,
		} => json!({
			"kind": "floor-ceiling",
			"rate": num(*rate),
			"unclamped": num(*unclamped),
			"floor": num(*floor),
			"ceiling": num(*ceiling),
			"applied": format!("{applied:?}").to_lowercase(),
		}),
		RuleExplanation::Factor {
			rule,
			factor,
			previous_factor,
			planned,
			adjusted,
			action,
			current_rate,
			reference_rate,
			ratchet_streak,
		} => {
			let mut object = json!({
				"kind": "factor",
				"rule": format!("{rule:?}").to_lowercase(),
				"factor": num(*factor),
				"previousFactor": num(*previous_factor),
				"planned": num(*planned),
				"adjusted": num(*adjusted),
				"action": format!("{action:?}").to_lowercase(),
			});
			if let Some(rate) = current_rate {
				object["currentRate"] = num(*rate);
			}
			if let Some(rate) = reference_rate {
				object["referenceRate"] = num(*rate);
			}
			if let Some(streak) = ratchet_streak {
				object["ratchetStreak"] = json!(streak);
			}
			object
		}
	}
}

fn row_json(row: &RunDetailRow) -> Value {
	let mut object = json!({
		"year": row.year,
		"startBalance": num(row.start_balance),
		"withdrawal": num(row.withdrawal),
		"plannedSpending": num(row.planned_spending),
		"spent": num(row.spent),
		"growth": num(row.growth),
		"endBalance": num(row.end_balance),
		"potBalances": nums(&row.pot_balances),
		"potStartBalances": nums(&row.pot_start_balances),
		"inflation": opt(row.inflation),
		"income": num(row.income),
		"incomeAmounts": nums(&row.income_amounts),
		"incomeTax": num(row.income_tax),
		"unspentIncome": num(row.unspent_income),
		"surplusSaved": num(row.surplus_saved),
		"contributions": num(row.contributions),
		"potContributions": nums(&row.pot_contributions),
		"contributionAmounts": nums(&row.contribution_amounts),
		"potWithdrawals": nums(&row.pot_withdrawals),
		"potTaxes": nums(&row.pot_taxes),
		"potTaxables": nums(&row.pot_taxables),
		"taxPaid": num(row.tax_paid),
		"lumpSumWithdrawal": num(row.lump_sum_withdrawal),
		"lumpSumTax": num(row.lump_sum_tax),
		"lumpSumAmounts": nums(&row.lump_sum_amounts),
		"potLumpSums": nums(&row.pot_lump_sums),
		"feesPaid": num(row.fees_paid),
		"potFees": nums(&row.pot_fees),
		"potReturns": Value::Array(row.pot_returns.iter().copied().map(opt).collect()),
	});
	if let Some(explanation) = &row.rule_explanation {
		object["ruleExplanation"] = explanation_json(explanation);
	}
	if row.minimum_applied {
		object["minimumApplied"] = json!(true);
	}
	if let Some(locked) = row.inaccessible_balance {
		object["inaccessibleBalance"] = num(locked);
	}
	if row.after_depletion {
		object["afterDepletion"] = json!(true);
	}
	object
}

/// `MonteCarloResult` as Actual's JSON names it.
fn result_json(result: &MonteCarloResult) -> Value {
	let year = |year: Option<usize>| year.map_or(Value::Null, |year| json!(year));
	json!({
		"successRate": num(result.success_rate),
		"percentileBands": result.percentile_bands.iter().map(|band| json!({
			"year": band.year,
			"p5": num(band.p5),
			"p10": num(band.p10),
			"p25": num(band.p25),
			"p30": num(band.p30),
			"p50": num(band.p50),
			"p70": num(band.p70),
			"p75": num(band.p75),
			"p90": num(band.p90),
		})).collect::<Vec<_>>(),
		"depletionHistogram": result.depletion_histogram.iter()
			.map(|entry| json!({"year": entry.year, "count": entry.count}))
			.collect::<Vec<_>>(),
		"depletionProbabilityByYear": nums(&result.depletion_probability_by_year),
		"medianEndingBalance": num(result.median_ending_balance),
		"medianTotalWithdrawn": num(result.median_total_withdrawn),
		"medianDepletionYear": year(result.median_depletion_year),
		"earliestDepletionYear": year(result.earliest_depletion_year),
		"latestDepletionYear": year(result.latest_depletion_year),
		"worstRunPath": nums(&result.worst_run_path),
		"endingBalances": nums(&result.ending_balances),
		"depletionYearBySimulation": result.depletion_year_by_simulation,
		"totalWithdrawnBySimulation": nums(&result.total_withdrawn_by_simulation),
		"runDetail": result.run_detail.as_ref().map_or(Value::Null, |rows| {
			Value::Array(rows.iter().map(row_json).collect())
		}),
		"simulationCount": result.simulation_count,
		"horizonYears": result.horizon_years,
	})
}

/// The oracle writes non-integers as their JavaScript text.
fn number(value: &Value) -> Option<f64> {
	match value {
		Value::Number(number) => number.as_f64(),
		Value::String(text) => text.parse().ok(),
		_ => None,
	}
}

/// The largest relative difference seen, and where.
#[derive(Default)]
struct Worst {
	difference: f64,
	at: String,
}

/// Compares two JSON trees, numbers within `tolerance` relative (absolute
/// below magnitude 1). Strings that hold numbers compare as numbers.
fn compare(path: &str, ours: &Value, theirs: &Value, tolerance: f64, worst: &mut Worst) {
	match (ours, theirs) {
		(Value::Object(ours), Value::Object(theirs)) => {
			let keys = |map: &Map<String, Value>| {
				let mut keys: Vec<String> = map.keys().cloned().collect();
				keys.sort();
				keys
			};
			assert_eq!(keys(ours), keys(theirs), "{path}: keys");
			for (key, value) in ours {
				compare(
					&format!("{path}.{key}"),
					value,
					&theirs[key],
					tolerance,
					worst,
				);
			}
		}
		(Value::Array(ours), Value::Array(theirs)) => {
			assert_eq!(ours.len(), theirs.len(), "{path}: length");
			for (index, (ours, theirs)) in ours.iter().zip(theirs).enumerate() {
				compare(&format!("{path}[{index}]"), ours, theirs, tolerance, worst);
			}
		}
		(Value::Number(_), _) | (Value::Null, Value::String(_)) => {
			let a = number(ours).unwrap_or(f64::NAN);
			let b = number(theirs)
				.unwrap_or_else(|| panic!("{path}: we have {ours}, Actual has {theirs}"));
			if a.is_nan() && b.is_nan() {
				return;
			}
			let difference = (a - b).abs() / 1f64.max(a.abs()).max(b.abs());
			assert!(
				difference <= tolerance,
				"{path}: we have {a}, Actual has {b} (difference {difference:e})"
			);
			if difference > worst.difference {
				worst.difference = difference;
				worst.at = path.to_owned();
			}
		}
		_ => assert_eq!(ours, theirs, "{path}"),
	}
}

/// Everything the card and graph display, and every count, exactly.
fn check_exact(label: &str, card: &MonteCarloCard, ours: &Value, theirs: &Value) {
	let mut ignored = Worst::default();
	for key in [
		"successRate",
		"percentileBands",
		"depletionHistogram",
		"depletionProbabilityByYear",
		"medianEndingBalance",
		"medianTotalWithdrawn",
		"medianDepletionYear",
		"earliestDepletionYear",
		"latestDepletionYear",
		"worstRunPath",
		"depletionYearBySimulation",
		"simulationCount",
		"horizonYears",
	] {
		compare(
			&format!("{label} {key}"),
			&ours[key],
			&theirs["result"][key],
			0.0,
			&mut ignored,
		);
	}
	assert_eq!(
		number(&theirs["successPercent"]),
		Some(card.success_percent),
		"{label} success percent"
	);
	assert_eq!(
		number(&theirs["endAge"]),
		Some(card.end_age),
		"{label} end age"
	);
	let start_age = number(&theirs["startAge"]).unwrap();
	let bands = theirs["result"]["percentileBands"].as_array().unwrap();
	assert_eq!(card.chart.len(), bands.len(), "{label} chart");
	for (point, band) in card.chart.iter().zip(bands) {
		assert_eq!(
			point.age,
			start_age + point.year as f64,
			"{label} age {}",
			point.year
		);
		let shown = [
			("p5", point.p5),
			("p10", point.p10),
			("p25", point.p25),
			("p30", point.p30),
			("p50", point.p50),
			("p70", point.p70),
			("p75", point.p75),
			("p90", point.p90),
		];
		for (key, value) in shown {
			let theirs = number(&band[key]).unwrap();
			assert!(
				theirs == value || (theirs.is_nan() && value.is_nan()),
				"{label} year {} {key}: {theirs} against {value}",
				point.year
			);
		}
	}
}

struct Case {
	id: String,
	meta: Value,
	capture: Option<usize>,
}

fn case(id: impl Into<String>, meta: Value) -> Case {
	Case {
		id: id.into(),
		meta,
		capture: None,
	}
}

/// What we compute for a case: the card, and the engine's result with any
/// captured run.
fn ours(budget: &BudgetData, case: &Case) -> (MonteCarloCard, MonteCarloResult) {
	let meta = meta(&case.meta);
	let card = monte_carlo_card(budget, meta.as_ref()).unwrap();
	let Some(capture) = case.capture else {
		let result = card.result.clone();
		return (card, result);
	};
	let config = monte_carlo_config_from_meta(meta.as_ref()).unwrap();
	let captured = run_monte_carlo_simulation(&MonteCarloParams {
		horizon_years: monte_carlo_horizon_years(&config),
		config,
		seed: DEFAULT_SIMULATION_SEED,
		capture_run_detail: Some(capture),
		deflate_to_todays_money: true,
	})
	.unwrap();
	assert_eq!(
		MonteCarloResult {
			run_detail: None,
			..captured.clone()
		},
		card.result,
		"{}: capturing a run changed the others",
		case.id
	);
	(card, captured)
}

/// Runs every case through both apps and compares them, returning the
/// worst relative difference.
fn compare_cases(budget: &BudgetData, cases: &[Case]) -> Worst {
	let computed: Vec<_> = cases.iter().map(|case| ours(budget, case)).collect();
	let requests: Vec<Value> = cases
		.iter()
		.map(|case| {
			let mut request = json!({"id": case.id, "type": "monte-carlo-card", "meta": case.meta});
			if let Some(capture) = case.capture {
				request["captureRunDetail"] = json!(capture);
			}
			request
		})
		.collect();
	let mut worst = Worst::default();
	let Some(theirs) = oracle(
		"widgets",
		"all-features",
		&Value::Array(requests),
		ORACLE_TODAY,
	) else {
		return worst;
	};
	for (case, (card, result)) in cases.iter().zip(&computed) {
		let theirs = &theirs[case.id.as_str()];
		let label = format!("{} {}", case.id, case.meta);
		assert!(
			theirs.get("error").is_none(),
			"{label}: Actual failed: {theirs}"
		);
		let ours = result_json(result);
		compare(&label, &ours, &theirs["result"], TOLERANCE, &mut worst);
		check_exact(&label, card, &ours, theirs);
	}
	worst
}

fn with(base: &Value, extra: Value) -> Value {
	let mut meta = base.clone();
	for (key, value) in extra.as_object().unwrap() {
		meta[key] = value.clone();
	}
	meta
}

fn report(name: &str, cases: usize, worst: &Worst) {
	eprintln!(
		"{name}: {cases} cases, worst relative difference {:e} at {}",
		worst.difference, worst.at
	);
}

fn quick() -> Value {
	json!({"simulationCount": 1000})
}

fn three_pots() -> Value {
	json!([
		{"id": "isa", "name": "ISA", "startingBalance": 30_000_000, "allocationPreset": "equity-80", "expectedReturnMean": 0.065, "returnStdDev": 0.12},
		{"id": "pension", "startingBalance": 60_000_000, "accessAge": 63, "allocationPreset": "equity-60", "expectedReturnMean": 0.06, "returnStdDev": 0.1, "withdrawalTaxRate": 0.2, "taxableFraction": 0.75},
		{"id": "cash", "startingBalance": 5_000_000, "allocationPreset": "cash", "expectedReturnMean": 0.03, "returnStdDev": 0.015},
	])
}

#[test]
fn d73_monte_carlo_card_matches_actual_across_models() {
	let budget = fixture("all-features");
	let base = quick();
	let mut cases = vec![
		case("default-null", json!(null)),
		case("default-empty", json!({})),
	];
	for model in [
		"normal",
		"historical-bootstrap",
		"historical-block-bootstrap",
		"historical-sequence",
	] {
		for preset in [
			"equity-100",
			"equity-80",
			"equity-60",
			"equity-40",
			"cash",
			"custom",
		] {
			cases.push(case(
				format!("model-{model}-{preset}"),
				with(
					&base,
					json!({"returnModel": model, "pots": [{"id": "only", "allocationPreset": preset, "expectedReturnMean": 0.055, "returnStdDev": 0.13}]}),
				),
			));
		}
		for (name, shares) in [
			("mix", json!([0.7, 0.2, 0.1])),
			("dust", json!([0.7, 0.3, 0.0])),
			("incomplete", json!([0.5, 0.3, 0.0])),
			("negative", json!([1.2, -0.2, 0.0])),
		] {
			cases.push(case(
				format!("model-{model}-custom-{name}"),
				with(
					&base,
					json!({"returnModel": model, "pots": [{"id": "only", "allocationPreset": "custom-mix", "allocationStocks": shares[0], "allocationBonds": shares[1], "allocationCash": shares[2]}]}),
				),
			));
		}
		cases.push(case(
			format!("model-{model}-mixed-pots"),
			with(&base, json!({"returnModel": model, "pots": three_pots()})),
		));
	}
	for length in [0.0, 1.0, 2.5, 5.0, 10.0, 30.0, 45.0] {
		cases.push(case(
			format!("block-{length}"),
			with(
				&base,
				json!({"returnModel": "historical-block-bootstrap", "historicalBlockLength": length, "pots": three_pots()}),
			),
		));
	}
	for (name, extra) in [
		(
			"glide",
			json!({"pots": [{"id": "glide", "allocationPreset": "equity-100", "investmentPhases": [
				{"id": "a", "fromAge": 70, "transition": "gradual", "allocationPreset": "equity-40", "annualFeeRate": 0.004},
				{"id": "b", "fromAge": 80, "allocationPreset": "cash"},
				{"id": "dropped", "allocationPreset": "custom"},
			]}]}),
		),
		(
			"reached-phase",
			json!({"pots": [{"id": "old", "allocationPreset": "custom", "expectedReturnMean": 0.09, "returnStdDev": 0.2, "investmentPhases": [
				{"id": "past", "fromAge": 55, "allocationPreset": "equity-80"},
				{"id": "later", "fromAge": 75, "transition": "gradual", "allocationPreset": "custom", "expectedReturnMean": 0.02, "returnStdDev": 0.05},
			]}]}),
		),
	] {
		for model in ["normal", "historical-bootstrap"] {
			cases.push(case(
				format!("phases-{name}-{model}"),
				with(&with(&base, extra.clone()), json!({"returnModel": model})),
			));
		}
	}
	let worst = compare_cases(&budget, &cases);
	report("models", cases.len(), &worst);
}

#[test]
fn d73_monte_carlo_card_matches_actual_across_withdrawals() {
	let budget = fixture("all-features");
	let base = with(
		&quick(),
		json!({"pots": three_pots(), "spendingPhases": [{"id": "s", "annualWithdrawal": 4_200_000}]}),
	);
	let mut cases = Vec::new();
	for strategy in ["proportional", "sequential", "best-performer", "target-mix"] {
		for model in ["normal", "historical-bootstrap"] {
			cases.push(case(
				format!("strategy-{strategy}-{model}"),
				with(
					&base,
					json!({"withdrawalStrategy": strategy, "returnModel": model}),
				),
			));
		}
		let mut surplus = three_pots();
		surplus
			.as_array_mut()
			.unwrap()
			.insert(1, json!({"id": "spare", "name": "Spare", "isSurplus": true, "startingBalance": 999, "accountId": "ignored"}));
		cases.push(case(
			format!("strategy-{strategy}-surplus"),
			with(
				&base,
				json!({"withdrawalStrategy": strategy, "pots": surplus, "incomeStreams": [{"id": "pension", "fromAge": 67, "annualAmount": 6_000_000}]}),
			),
		));
	}
	let rules = [
		json!({"type": "none"}),
		json!({"type": "guardrails"}),
		json!({"type": "guardrails", "preservationTriggerPct": 0.1, "preservationCutPct": 0.2, "prosperityTriggerPct": 0.1, "prosperityIncreasePct": 0.15}),
		json!({"type": "ratcheting"}),
		json!({"type": "ratcheting", "consecutiveYears": 1, "balanceThresholdMultiple": 1.1}),
		json!({"type": "floor-ceiling"}),
		json!({"type": "floor-ceiling", "floorPct": 0.05, "ceilingPct": 0.5}),
		json!({"type": "boundaries"}),
		json!({"type": "boundaries", "upperRateThreshold": 0.05, "lowerRateThreshold": null}),
	];
	for (index, rule) in rules.iter().enumerate() {
		cases.push(case(
			format!("rule-{index}"),
			with(&base, json!({"withdrawalRule": rule})),
		));
		cases.push(case(
			format!("rule-{index}-minimum"),
			with(
				&base,
				json!({"withdrawalRule": rule, "minimumSpending": 3_800_000, "spendingPhases": [{"id": "s", "annualWithdrawal": 4_200_000}, {"id": "later", "fromAge": 75, "annualWithdrawal": 3_000_000}]}),
			),
		));
	}
	let worst = compare_cases(&budget, &cases);
	report("withdrawals", cases.len(), &worst);
}

#[test]
fn d73_monte_carlo_card_matches_actual_across_flows_and_taxes() {
	let budget = fixture("all-features");
	let base = with(&quick(), json!({"pots": three_pots()}));
	let streams = json!([
		{"id": "salary", "toAge": 64, "annualAmount": 7_000_000, "adjustsWithInflation": true, "taxRate": 0.25, "taxableFraction": 1},
		{"id": "state", "fromAge": 67, "annualAmount": 1_100_000, "taxRate": 0.1, "taxableFraction": 0.85},
		{"id": "annuity", "fromAge": 70, "toAge": 80, "annualAmount": 500_000, "adjustsWithInflation": false},
	]);
	let contributions = json!([
		{"id": "outside", "potId": "isa", "toAge": 64, "annualAmount": 1_200_000},
		{"id": "sacrifice", "potId": "pension", "sourceIncomeStreamId": "salary", "beforeTax": true, "annualAmount": 900_000, "adjustsWithInflation": false},
		{"id": "after-tax", "potId": "isa", "sourceIncomeStreamId": "salary", "annualAmount": 10_000_000},
		{"id": "lost-pot", "potId": "gone", "annualAmount": 500_000},
		{"id": "lost-stream", "potId": "isa", "sourceIncomeStreamId": "gone", "annualAmount": 500_000},
	]);
	let phases = json!([
		{"id": "work", "annualWithdrawal": 0},
		{"id": "go-go", "fromAge": 65, "annualWithdrawal": 5_500_000},
		{"id": "slow", "fromAge": 75, "annualWithdrawal": 4_000_000},
		{"id": "no-go", "fromAge": 85, "annualWithdrawal": 3_500_000},
	]);
	let bands = json!([
		{"id": "basic", "from": 1_257_000, "rate": 0.2},
		{"id": "higher", "from": 5_027_000, "rate": 0.4},
		{"id": "additional", "from": 12_514_000, "rate": 0.45},
	]);
	let mut cases = Vec::new();
	for tax_model in ["flat", "bands"] {
		for (name, extra) in [
			("phases", json!({"spendingPhases": phases})),
			(
				"income",
				json!({"incomeStreams": streams, "spendingPhases": phases}),
			),
			(
				"contributions",
				json!({"incomeStreams": streams, "contributions": contributions, "spendingPhases": phases, "currentAge": 55}),
			),
			(
				"rule",
				json!({"incomeStreams": streams, "contributions": contributions, "spendingPhases": phases, "currentAge": 55, "withdrawalRule": {"type": "guardrails"}, "minimumSpending": 4_000_000}),
			),
		] {
			cases.push(case(
				format!("{tax_model}-{name}"),
				with(
					&with(&base, extra),
					json!({"taxModel": tax_model, "taxBands": bands}),
				),
			));
		}
	}
	cases.push(case(
		"bands-unsorted",
		with(
			&base,
			json!({"taxModel": "bands", "taxBands": [{"id": "b", "from": 6_000_000, "rate": 0.4}, {"id": "a", "from": 0, "rate": 0.1}, {"id": "c", "from": 6_000_000, "rate": 0.5}]}),
		),
	));
	cases.push(case(
		"bands-zero-rates",
		with(
			&base,
			json!({"taxModel": "bands", "taxBands": [{"id": "z"}]}),
		),
	));
	for (name, fees) in [
		("rate", json!({"annualFeeRate": 0.0075})),
		("fixed", json!({"annualFeeFixed": 150_000})),
		(
			"fixed-inflating",
			json!({"annualFeeFixed": 150_000, "feeAdjustsWithInflation": true, "annualFeeRate": 0.2}),
		),
	] {
		let mut pots = three_pots();
		for pot in pots.as_array_mut().unwrap() {
			for (key, value) in fees.as_object().unwrap() {
				pot[key] = value.clone();
			}
		}
		cases.push(case(
			format!("fees-{name}"),
			with(&base, json!({"pots": pots})),
		));
	}
	for (name, inflation) in [
		("off", json!({"inflationMean": null})),
		(
			"fixed",
			json!({"inflationMean": 0.03, "inflationStdDev": 0}),
		),
		(
			"volatile",
			json!({"inflationMean": 0.03, "inflationStdDev": 0.05}),
		),
		(
			"wild",
			json!({"inflationMean": -0.2, "inflationStdDev": 0.6}),
		),
	] {
		for model in ["normal", "historical-block-bootstrap"] {
			cases.push(case(
				format!("inflation-{name}-{model}"),
				with(
					&with(&base, inflation.clone()),
					json!({"returnModel": model, "incomeStreams": streams}),
				),
			));
		}
	}
	let worst = compare_cases(&budget, &cases);
	report("flows and taxes", cases.len(), &worst);
}

#[test]
fn d73_monte_carlo_card_resolves_linked_pots_and_extremes() {
	let budget = fixture("all-features");
	let mut cases = Vec::new();
	let mut accounts: Vec<_> = budget.accounts.values().collect();
	accounts.sort_by_key(|account| account.id.to_string());
	for account in &accounts {
		cases.push(case(
			format!("linked-{}", account.id),
			json!({"simulationCount": 1000, "targetAge": 61, "pots": [{"id": "linked", "startingBalance": 12_345, "accountId": account.id.to_string()}]}),
		));
	}
	cases.push(case(
		"linked-missing",
		json!({"simulationCount": 1000, "targetAge": 61, "pots": [{"id": "linked", "startingBalance": 12_345, "accountId": "no-such-account"}]}),
	));
	let mut linked_pots = three_pots();
	for (pot, account) in linked_pots
		.as_array_mut()
		.unwrap()
		.iter_mut()
		.zip(&accounts)
	{
		pot["accountId"] = json!(account.id.to_string());
	}
	cases.push(case(
		"linked-portfolio",
		json!({"simulationCount": 1000, "pots": linked_pots, "spendingPhases": [{"id": "s", "annualWithdrawal": 300_000}]}),
	));
	for (name, ages) in [
		("one-year", json!({"currentAge": 60, "targetAge": 61})),
		("backwards", json!({"currentAge": 60, "targetAge": 40})),
		("century", json!({"currentAge": 20, "targetAge": 140})),
		("fractional", json!({"currentAge": 60.4, "targetAge": 90.7})),
		("half", json!({"currentAge": 60, "targetAge": 72.5})),
	] {
		cases.push(case(
			format!("ages-{name}"),
			with(&quick(), with(&ages, json!({"pots": three_pots()}))),
		));
	}
	for count in [1.0, 999.4, 1000.0, 1500.5, 5000.0, 10_000.0, 25_000.0] {
		cases.push(case(
			format!("count-{count}"),
			json!({"simulationCount": count}),
		));
	}
	cases.push(case(
		"sequence-ignores-count",
		json!({"simulationCount": 10_000, "returnModel": "historical-sequence"}),
	));
	let worst = compare_cases(&budget, &cases);
	report("linked pots and extremes", cases.len(), &worst);
	let Some(theirs) = oracle(
		"widgets",
		"all-features",
		&json!([{"id": "all", "type": "monte-carlo-card", "meta": {"simulationCount": 1000, "targetAge": 61, "pots": accounts.iter().map(|account| json!({"id": account.id.to_string(), "accountId": account.id.to_string()})).collect::<Vec<_>>()}}]),
		ORACLE_TODAY,
	) else {
		return;
	};
	let balances = theirs["all"]["balances"].as_object().unwrap();
	assert!(
		balances
			.values()
			.any(|balance| balance.as_i64().is_some_and(|balance| balance < 0)),
		"a linked pot covers an overdrawn account: {balances:?}"
	);
}

/// The run the report page drills into, for runs that last and runs that
/// run out, under each rule, with flows, taxes and fees.
#[test]
fn d73_monte_carlo_card_matches_actual_run_detail() {
	let budget = fixture("all-features");
	let rich = json!({
		"simulationCount": 1000,
		"currentAge": 55,
		"pots": [
			{"id": "isa", "startingBalance": 20_000_000, "allocationPreset": "equity-80", "annualFeeRate": 0.003},
			{"id": "spare", "isSurplus": true},
			{"id": "pension", "startingBalance": 40_000_000, "accessAge": 58, "withdrawalTaxRate": 0.2, "taxableFraction": 0.75, "annualFeeFixed": 20_000, "feeAdjustsWithInflation": true},
		],
		"incomeStreams": [
			{"id": "salary", "toAge": 59, "annualAmount": 6_000_000, "taxRate": 0.3, "taxableFraction": 1},
			{"id": "state", "fromAge": 67, "annualAmount": 1_100_000, "taxRate": 0.1},
		],
		"contributions": [
			{"id": "sacrifice", "potId": "pension", "sourceIncomeStreamId": "salary", "beforeTax": true, "annualAmount": 800_000},
			{"id": "top-up", "potId": "isa", "toAge": 59, "annualAmount": 300_000, "adjustsWithInflation": false},
		],
		"spendingPhases": [
			{"id": "work", "annualWithdrawal": 3_000_000},
			{"id": "retired", "fromAge": 60, "annualWithdrawal": 5_000_000},
		],
		"minimumSpending": 3_500_000,
	});
	let mut cases = Vec::new();
	for rule in [
		"none",
		"guardrails",
		"ratcheting",
		"floor-ceiling",
		"boundaries",
	] {
		for tax_model in ["flat", "bands"] {
			let value = with(
				&rich,
				json!({"withdrawalRule": {"type": rule, "consecutiveYears": 2}, "taxModel": tax_model, "taxBands": [{"id": "a", "from": 1_000_000, "rate": 0.2}, {"id": "b", "from": 5_000_000, "rate": 0.4}]}),
			);
			let card = monte_carlo_card(&budget, meta(&value).as_ref()).unwrap();
			let depletions = &card.result.depletion_year_by_simulation;
			let failed = depletions.iter().position(|year| *year > 0);
			let lasted = depletions.iter().position(|year| *year < 0);
			for (name, capture) in [
				("first", Some(0)),
				("failed", failed),
				("lasted", lasted),
				("last", Some(999)),
			] {
				if let Some(capture) = capture {
					cases.push(Case {
						id: format!("detail-{rule}-{tax_model}-{name}"),
						meta: value.clone(),
						capture: Some(capture),
					});
				}
			}
		}
	}
	cases.push(Case {
		id: "detail-out-of-range".into(),
		meta: rich.clone(),
		capture: Some(1000),
	});
	cases.push(Case {
		id: "detail-flat-money".into(),
		meta: with(
			&rich,
			json!({"inflationMean": null, "returnModel": "historical-sequence"}),
		),
		capture: Some(40),
	});
	let after_depletion = cases.iter().any(|case| {
		ours(&budget, case)
			.1
			.run_detail
			.is_some_and(|rows| rows.iter().any(|row| row.after_depletion))
	});
	assert!(after_depletion, "some captured run runs out");
	let worst = compare_cases(&budget, &cases);
	report("run detail", cases.len(), &worst);
}

/// PAR-4: one-off withdrawals, under both tax models, from a chosen pot or
/// the withdrawal order, in runs that last and runs they break.
#[test]
fn d73_monte_carlo_card_matches_actual_with_lump_sums() {
	let budget = fixture("all-features");
	let bands = json!([
		{"id": "basic", "from": 1_257_000, "rate": 0.2},
		{"id": "higher", "from": 5_027_000, "rate": 0.4},
		{"id": "additional", "from": 12_514_000, "rate": 0.45},
	]);
	let streams = json!([
		{"id": "salary", "toAge": 64, "annualAmount": 7_000_000, "taxRate": 0.25, "taxableFraction": 1},
		{"id": "state", "fromAge": 67, "annualAmount": 1_100_000, "taxRate": 0.1, "taxableFraction": 0.85},
	]);
	let mut surplus_pots = three_pots();
	surplus_pots
		.as_array_mut()
		.unwrap()
		.insert(1, json!({"id": "spare", "isSurplus": true}));
	let base = with(
		&quick(),
		json!({"pots": surplus_pots, "incomeStreams": streams, "spendingPhases": [{"id": "s", "annualWithdrawal": 3_500_000}]}),
	);
	let house = json!({"id": "house", "name": "House", "age": 62, "amount": 15_000_000, "adjustsWithInflation": false});
	let lump_sum_sets = [
		("one", json!([house])),
		(
			"inflating-pension",
			json!([{"id": "cash", "age": 66, "amount": 8_000_000, "sourcePotId": "pension", "taxRate": 0.2, "taxableFraction": 0.6}]),
		),
		(
			"stacked",
			json!([
				{"id": "a", "age": 65, "amount": 5_000_000, "sourcePotId": "pension", "taxRate": 0.4, "taxableFraction": 1},
				{"id": "b", "age": 65, "amount": 3_000_000, "taxRate": 0.1, "taxableFraction": 0.5},
				{"id": "c", "age": 70.5, "amount": 2_000_000, "sourcePotId": "cash"},
			]),
		),
		(
			"locked-source",
			json!([{"id": "early", "age": 61, "amount": 4_000_000, "sourcePotId": "pension", "taxRate": 0.3, "taxableFraction": 1}]),
		),
		(
			"odd-sources",
			json!([
				{"id": "surplus", "age": 64, "amount": 1_000_000, "sourcePotId": "spare"},
				{"id": "gone", "age": 64, "amount": 1_000_000, "sourcePotId": "deleted-pot"},
				{"age": 66.5, "amount": 500_000},
			]),
		),
		(
			"dropped-and-outside",
			json!([
				{"id": "no-age", "amount": 90_000_000},
				{"id": "text-age", "age": "62", "amount": 90_000_000},
				{"id": "past", "age": 40, "amount": 90_000_000},
				{"id": "beyond", "age": 140, "amount": 90_000_000},
				{"id": "zero", "age": 63, "amount": 0},
				{"id": "negative", "age": 63, "amount": -5_000_000},
				{"id": "huge-rate", "age": 63, "amount": 1_000_000, "taxRate": 5, "taxableFraction": 7},
			]),
		),
		(
			"breaks-plans",
			json!([{"id": "yacht", "age": 68, "amount": 60_000_000, "taxRate": 0.25, "taxableFraction": 1}]),
		),
	];
	let mut cases = Vec::new();
	for tax_model in ["flat", "bands"] {
		for (name, lump_sums) in &lump_sum_sets {
			cases.push(case(
				format!("lump-{tax_model}-{name}"),
				with(
					&base,
					json!({"lumpSums": lump_sums, "taxModel": tax_model, "taxBands": bands}),
				),
			));
		}
	}
	for strategy in ["sequential", "best-performer", "target-mix"] {
		cases.push(case(
			format!("lump-strategy-{strategy}"),
			with(
				&base,
				json!({"withdrawalStrategy": strategy, "lumpSums": lump_sum_sets[2].1}),
			),
		));
	}
	for model in ["historical-bootstrap", "historical-sequence"] {
		cases.push(case(
			format!("lump-model-{model}"),
			with(
				&base,
				json!({"returnModel": model, "lumpSums": lump_sum_sets[0].1, "withdrawalRule": {"type": "guardrails"}, "minimumSpending": 3_000_000}),
			),
		));
	}
	cases.push(case(
		"lump-fractional-age",
		with(
			&base,
			json!({"currentAge": 60.4, "lumpSums": [{"id": "x", "age": 62, "amount": 9_000_000}]}),
		),
	));
	cases.push(case(
		"lump-inflation-off",
		with(
			&base,
			json!({"inflationMean": null, "lumpSums": lump_sum_sets[1].1}),
		),
	));
	let detailed = with(
		&base,
		json!({"lumpSums": lump_sum_sets[2].1, "taxModel": "bands", "taxBands": bands, "withdrawalRule": {"type": "guardrails"}, "minimumSpending": 3_000_000}),
	);
	let breaking = with(
		&base,
		json!({"lumpSums": lump_sum_sets[6].1, "taxModel": "flat"}),
	);
	for (name, value) in [("stacked", &detailed), ("breaking", &breaking)] {
		let card = monte_carlo_card(&budget, meta(value).as_ref()).unwrap();
		let depletions = &card.result.depletion_year_by_simulation;
		for (which, capture) in [
			("first", Some(0)),
			("failed", depletions.iter().position(|year| *year > 0)),
			("lasted", depletions.iter().position(|year| *year < 0)),
		] {
			if let Some(capture) = capture {
				cases.push(Case {
					id: format!("lump-detail-{name}-{which}"),
					meta: value.clone(),
					capture: Some(capture),
				});
			}
		}
	}
	for tax_model in ["flat", "bands"] {
		cases.push(Case {
			id: format!("lump-detail-shortfall-{tax_model}"),
			meta: with(
				&base,
				json!({"lumpSums": [house, {"id": "castle", "age": 63, "amount": 200_000_000, "sourcePotId": "isa", "taxRate": 0.2, "taxableFraction": 1}], "taxModel": tax_model, "taxBands": bands}),
			),
			capture: Some(0),
		});
	}
	let breaks_in_its_year = cases.iter().any(|case| {
		ours(&budget, case).1.run_detail.is_some_and(|rows| {
			rows.windows(2).any(|pair| {
				pair[0].lump_sum_withdrawal > 0.0
					&& !pair[0].after_depletion
					&& pair[1].after_depletion
			})
		})
	});
	assert!(
		breaks_in_its_year,
		"some captured run fails in a lump sum's year"
	);
	let worst = compare_cases(&budget, &cases);
	report("lump sums", cases.len(), &worst);
}

/// PAR-4's worked examples: one untaxed pot of 400,000.00 that neither grows
/// nor shrinks, 20,000.00 a year from age 60 to 78, inflation off, with the
/// first run captured.
fn par4_params(extra: Value) -> MonteCarloParams {
	let base = json!({
		"simulationCount": 1000,
		"currentAge": 60,
		"targetAge": 78,
		"inflationMean": null,
		"pots": [{"id": "only", "startingBalance": 40_000_000, "allocationPreset": "custom", "expectedReturnMean": 0, "returnStdDev": 0}],
		"spendingPhases": [{"id": "s", "annualWithdrawal": 2_000_000}],
	});
	let config = monte_carlo_config_from_meta(meta(&with(&base, extra)).as_ref()).unwrap();
	MonteCarloParams {
		horizon_years: monte_carlo_horizon_years(&config),
		config,
		seed: DEFAULT_SIMULATION_SEED,
		capture_run_detail: Some(0),
		deflate_to_todays_money: true,
	}
}

fn par4_plan(extra: Value) -> MonteCarloResult {
	run_monte_carlo_simulation(&par4_params(extra)).unwrap()
}

fn lump_sum(fields: Value) -> Value {
	with(
		&json!({"id": "lump", "age": 62, "amount": 10_000_000, "adjustsWithInflation": false}),
		fields,
	)
}

#[test]
fn par4_a_lump_sum_comes_out_before_the_years_spending() {
	let result = par4_plan(json!({"lumpSums": [lump_sum(json!({}))]}));
	let rows = result.run_detail.unwrap();
	assert_eq!(rows[0].end_balance, 38_000_000.0);
	assert_eq!(rows[1].end_balance, 36_000_000.0);
	let year3 = &rows[2];
	assert_eq!(year3.lump_sum_withdrawal, 10_000_000.0);
	assert_eq!(year3.lump_sum_tax, 0.0);
	assert_eq!(year3.lump_sum_amounts, vec![10_000_000.0]);
	assert_eq!(year3.pot_lump_sums, vec![10_000_000.0]);
	assert_eq!(year3.withdrawal, 2_000_000.0);
	assert_eq!(year3.end_balance, 24_000_000.0);
	assert_eq!(
		year3.start_balance + year3.contributions + year3.surplus_saved
			- year3.withdrawal
			- year3.lump_sum_withdrawal
			+ year3.growth
			- year3.fees_paid,
		year3.end_balance
	);
	assert!(
		rows.iter()
			.filter(|row| row.year != 3)
			.all(|row| row.lump_sum_withdrawal == 0.0 && row.lump_sum_amounts == vec![0.0])
	);
}

#[test]
fn par4_a_lump_sum_turns_a_plan_that_lasts_into_one_that_fails() {
	assert_eq!(par4_plan(json!({})).success_rate, 1.0);
	let result = par4_plan(json!({"lumpSums": [lump_sum(json!({}))]}));
	assert_eq!(result.success_rate, 0.0);
	assert_eq!(result.earliest_depletion_year, Some(16));
	let rows = result.run_detail.unwrap();
	assert_eq!(rows[14].end_balance, 0.0);
	assert!(!rows[14].after_depletion);
	assert!(rows[16].after_depletion);
}

#[test]
fn par4_the_flat_model_grosses_a_lump_sum_up_by_its_own_rate() {
	let result =
		par4_plan(json!({"lumpSums": [lump_sum(json!({"amount": 7_500_000, "taxRate": 0.25}))]}));
	let year3 = &result.run_detail.unwrap()[2];
	assert_eq!(year3.lump_sum_withdrawal, 10_000_000.0);
	assert_eq!(year3.lump_sum_tax, 2_500_000.0);
	assert_eq!(year3.lump_sum_amounts, vec![7_500_000.0]);
	assert_eq!(year3.tax_paid, 0.0);
}

#[test]
fn par4_a_lump_sum_the_pots_cannot_fund_fails_its_year() {
	let pots = json!([{"id": "only", "startingBalance": 12_000_000, "allocationPreset": "custom", "expectedReturnMean": 0, "returnStdDev": 0}]);
	assert_eq!(
		par4_plan(json!({"pots": pots})).earliest_depletion_year,
		Some(7)
	);
	let result = par4_plan(json!({"pots": pots, "lumpSums": [lump_sum(json!({}))]}));
	assert_eq!(result.earliest_depletion_year, Some(3));
	let year3 = &result.run_detail.unwrap()[2];
	assert_eq!(year3.lump_sum_withdrawal, 8_000_000.0);
	assert_eq!(year3.lump_sum_amounts, vec![10_000_000.0]);
	assert_eq!(year3.withdrawal, 0.0);
	assert_eq!(year3.inaccessible_balance, None);
}

#[test]
fn par4_ages_round_as_javascript_and_land_only_inside_the_plan() {
	let year_of = |age: Value| {
		par4_plan(json!({"lumpSums": [lump_sum(json!({"age": age}))]}))
			.run_detail
			.unwrap()
			.iter()
			.find(|row| row.lump_sum_withdrawal > 0.0)
			.map(|row| row.year)
	};
	assert_eq!(year_of(json!(62.5)), Some(4));
	assert_eq!(year_of(json!(61.5)), Some(3));
	assert_eq!(year_of(json!(99)), None);
	assert_eq!(year_of(json!(null)), None);
	let config = monte_carlo_config_from_meta(
		meta(&json!({"lumpSums": [{"id": "no-age", "amount": 5}, {"age": 70}]})).as_ref(),
	)
	.unwrap();
	assert_eq!(config.lump_sums.len(), 1);
	assert_eq!(config.lump_sums[0].id, "lump-sum-1");
	assert_eq!(config.lump_sums[0].amount, 1_000_000.0);
	assert!(config.lump_sums[0].adjusts_with_inflation);
}

#[test]
fn par4_a_chosen_pot_is_drained_first() {
	let pots = json!([
		{"id": "first", "startingBalance": 30_000_000, "allocationPreset": "custom", "expectedReturnMean": 0, "returnStdDev": 0},
		{"id": "second", "startingBalance": 6_000_000, "allocationPreset": "custom", "expectedReturnMean": 0, "returnStdDev": 0},
	]);
	let result = par4_plan(json!({
		"pots": pots,
		"withdrawalStrategy": "sequential",
		"lumpSums": [lump_sum(json!({"age": 60, "sourcePotId": "second"}))],
	}));
	let year1 = &result.run_detail.unwrap()[0];
	assert_eq!(year1.pot_lump_sums, vec![4_000_000.0, 6_000_000.0]);
	assert_eq!(year1.pot_withdrawals, vec![2_000_000.0, 0.0]);
}

#[test]
fn par4_an_inflating_lump_sum_asks_for_todays_money_at_that_years_prices() {
	let inflating = json!({
		"inflationMean": 0.05,
		"inflationStdDev": 0,
		"lumpSums": [lump_sum(json!({"adjustsWithInflation": true}))],
	});
	let todays = par4_plan(inflating.clone()).run_detail.unwrap();
	assert_eq!(todays[2].lump_sum_amounts, vec![10_000_000.0]);
	let nominal = run_monte_carlo_simulation(&MonteCarloParams {
		deflate_to_todays_money: false,
		..par4_params(inflating)
	})
	.unwrap();
	assert_eq!(
		nominal.run_detail.unwrap()[2].lump_sum_amounts,
		vec![11_025_000.0]
	);
}

/// PAR-5: the floor never lifts spending above the phase's plan.
#[test]
fn par5_the_minimum_spending_floor_is_capped_at_the_plan() {
	let withdrawals = |phase: i64, income: i64| {
		let result = run_monte_carlo_simulation(&par4_params(json!({
			"currentAge": 60,
			"targetAge": 64,
			"withdrawalRule": {"type": "guardrails", "preservationTriggerPct": 0, "preservationCutPct": 0.2, "prosperityTriggerPct": 1},
			"minimumSpending": 3_000_000,
			"spendingPhases": [{"id": "s", "annualWithdrawal": phase}],
			"incomeStreams": [{"id": "part-time", "annualAmount": income, "adjustsWithInflation": false}],
		})))
		.unwrap();
		result
			.run_detail
			.unwrap()
			.iter()
			.map(|row| (row.withdrawal, row.planned_spending, row.minimum_applied))
			.collect::<Vec<_>>()
	};
	let withdrawals_no_cut = |phase: i64, income: i64| {
		let result = run_monte_carlo_simulation(&par4_params(json!({
			"currentAge": 60,
			"targetAge": 64,
			"withdrawalRule": {"type": "guardrails", "preservationTriggerPct": 10, "prosperityTriggerPct": 1},
			"minimumSpending": 3_000_000,
			"spendingPhases": [{"id": "s", "annualWithdrawal": phase}],
			"incomeStreams": [{"id": "part-time", "annualAmount": income, "adjustsWithInflation": false}],
		})))
		.unwrap();
		result
			.run_detail
			.unwrap()
			.iter()
			.map(|row| (row.withdrawal, row.planned_spending, row.minimum_applied))
			.collect::<Vec<_>>()
	};
	let cheaper = withdrawals(2_000_000, 500_000);
	assert_eq!(cheaper[0], (1_500_000.0, 2_000_000.0, false));
	assert!(
		cheaper[1..]
			.iter()
			.all(|year| year.0 == 1_500_000.0 && year.1 == 2_000_000.0)
	);
	assert!(cheaper[1..].iter().any(|year| year.2));
	let no_cut = withdrawals_no_cut(2_000_000, 500_000);
	assert!(
		no_cut
			.iter()
			.all(|year| *year == (1_500_000.0, 2_000_000.0, false)),
		"P5-2: a rule that leaves 1,500,000 is not lifted: {no_cut:?}"
	);
	let retired = withdrawals(4_000_000, 0);
	assert!(retired[1..].iter().all(|year| year.0 >= 3_000_000.0));
	assert!(
		retired[1..]
			.iter()
			.any(|year| year.0 == 3_000_000.0 && year.2)
	);
	let idle = withdrawals(0, 0);
	assert!(idle.iter().all(|year| year.0 == 0.0 && !year.2));
}

/// The run the report page's percentile picker opens
/// (`rankSimulationsWorstFirst`, then `round(p × (count − 1))`), and its
/// year-by-year rows, against Actual's own ranking and capture.
#[test]
fn d73_monte_carlo_run_detail_picks_the_run_actuals_percentile_picker_picks() {
	let budget = fixture("all-features");
	let plans = [
		(
			"lump-sums",
			json!({"simulationCount": 1000, "pots": three_pots(), "taxModel": "bands",
				"taxBands": [{"id": "a", "from": 1_257_000, "rate": 0.2}],
				"spendingPhases": [{"id": "s", "annualWithdrawal": 4_500_000}],
				"lumpSums": [{"id": "house", "age": 63, "amount": 12_000_000, "sourcePotId": "isa", "taxableFraction": 0.5}],
				"withdrawalRule": {"type": "guardrails"}, "minimumSpending": 3_500_000}),
		),
		(
			"phases",
			json!({"simulationCount": 1000, "returnModel": "historical-bootstrap",
				"pots": [{"id": "glide", "allocationPreset": "equity-100", "investmentPhases": [
					{"id": "a", "fromAge": 70, "transition": "gradual", "allocationPreset": "equity-40"}]}]}),
		),
		("sequence", json!({"returnModel": "historical-sequence"})),
	];
	let mut checked = 0;
	for (name, meta_value) in &plans {
		let parsed = meta(meta_value);
		for percentile in [0.0, 0.25, 0.5, 0.75, 1.0] {
			let ours = monte_carlo_run_detail(&budget, parsed.as_ref(), percentile).unwrap();
			let Some(theirs) = oracle(
				"widgets",
				"all-features",
				&json!([{"id": "run", "type": "monte-carlo-card", "meta": meta_value, "capturePercentile": percentile}]),
				ORACLE_TODAY,
			) else {
				return;
			};
			let picked = &theirs["run"]["picked"];
			let label = format!("{name} at {percentile}");
			assert_eq!(
				picked["simulationIndex"].as_u64(),
				Some(ours.simulation_index as u64),
				"{label}: the picked run"
			);
			let rows = Value::Array(ours.rows.iter().map(row_json).collect());
			compare(
				&label,
				&rows,
				&picked["runDetail"],
				0.0,
				&mut Worst::default(),
			);
			assert_eq!(ours.allocations.is_empty(), *name != "phases", "{label}");
			checked += 1;
		}
	}
	eprintln!("run detail picks: {checked} checked");
	assert!(monte_carlo_run_detail(&budget, None, 1.5).is_err());
}

/// A number as JavaScript's `String(number)` writes it.
fn js_string(value: f64) -> String {
	if value.fract() == 0.0 && value.abs() < 1e21 {
		format!("{}", value as i64)
	} else {
		format!("{value}")
	}
}

/// Every sentence of an oracle year story: `{key, options}`, several per
/// string where Actual joins two.
fn sentences(story: &Value) -> Vec<Value> {
	story
		.as_array()
		.unwrap()
		.iter()
		.flat_map(|text| {
			serde_json::Deserializer::from_str(text.as_str().unwrap())
				.into_iter::<Value>()
				.map(Result::unwrap)
				.collect::<Vec<_>>()
		})
		.collect()
}

fn said(sentences: &[Value], key: &str, options: Value) -> bool {
	sentences.iter().any(|sentence| {
		sentence["key"] == key
			&& options
				.as_object()
				.unwrap()
				.iter()
				.all(|(name, value)| sentence["options"][name] == *value)
	})
}

/// The table's and year story's derived figures, computed in the core,
/// against Actual's own story code (`buildMonteCarloYearStory`) run on the
/// same captured runs, and against the table's arithmetic
/// (`MonteCarloRunDetailTable.tsx`) on Actual's own rows.
#[test]
fn d73_monte_carlo_year_figures_match_actuals_table_and_story() {
	let budget = fixture("all-features");
	let mut surplus_pots = three_pots();
	surplus_pots
		.as_array_mut()
		.unwrap()
		.insert(1, json!({"id": "spare", "isSurplus": true}));
	let flows = json!({"simulationCount": 1000, "currentAge": 55, "pots": surplus_pots,
		"incomeStreams": [
			{"id": "salary", "toAge": 59, "annualAmount": 9_000_000, "taxRate": 0.3},
			{"id": "state", "fromAge": 67, "annualAmount": 1_100_000},
		],
		"contributions": [
			{"id": "sacrifice", "potId": "pension", "sourceIncomeStreamId": "salary", "beforeTax": true, "annualAmount": 800_000},
			{"id": "after-tax", "potId": "isa", "sourceIncomeStreamId": "salary", "annualAmount": 20_000_000},
		],
		"spendingPhases": [
			{"id": "work", "annualWithdrawal": 2_500_000},
			{"id": "go", "fromAge": 60, "annualWithdrawal": 5_500_000},
		],
		"lumpSums": [
			{"id": "house", "name": "House", "age": 62, "amount": 12_000_000, "sourcePotId": "isa", "taxRate": 0.2},
			{"id": "car", "age": 62, "amount": 3_000_000},
			{"id": "boat", "age": 75, "amount": 40_000_000},
		],
		"minimumSpending": 4_000_000});
	let mut plans = Vec::new();
	for rule in [
		json!({"type": "guardrails"}),
		json!({"type": "ratcheting", "consecutiveYears": 1, "balanceThresholdMultiple": 1.05}),
		json!({"type": "boundaries", "upperRateThreshold": 0.05}),
		json!({"type": "floor-ceiling"}),
	] {
		plans.push(with(&flows, json!({"withdrawalRule": rule})));
	}
	plans.push(
		json!({"simulationCount": 1000, "pots": [{"id": "only", "startingBalance": 30_000_000}],
		"spendingPhases": [{"id": "s", "annualWithdrawal": 3_000_000}]}),
	);
	// Income that pays for everything, income that pays part of it, and
	// income that pays part of it after a contribution takes its share.
	plans.push(
		json!({"simulationCount": 1000, "pots": [{"id": "only", "startingBalance": 30_000_000}],
		"incomeStreams": [{"id": "rent", "annualAmount": 6_000_000}],
		"spendingPhases": [{"id": "s", "annualWithdrawal": 3_000_000}]}),
	);
	plans.push(
		json!({"simulationCount": 1000, "pots": [{"id": "only", "startingBalance": 60_000_000}],
		"incomeStreams": [{"id": "part-time", "annualAmount": 2_000_000}],
		"spendingPhases": [{"id": "s", "annualWithdrawal": 5_000_000}]}),
	);
	plans.push(json!({"simulationCount": 1000, "pots": [{"id": "isa", "startingBalance": 60_000_000}],
		"incomeStreams": [{"id": "salary", "annualAmount": 9_000_000, "taxRate": 0.3}],
		"contributions": [{"id": "saving", "potId": "isa", "sourceIncomeStreamId": "salary", "annualAmount": 2_000_000}],
		"spendingPhases": [{"id": "s", "annualWithdrawal": 6_000_000}]}));
	plans.push(json!({"simulationCount": 1000,
		"pots": [{"id": "isa", "startingBalance": 30_000_000}, {"id": "spare", "isSurplus": true}],
		"incomeStreams": [{"id": "rent", "annualAmount": 6_000_000}],
		"spendingPhases": [{"id": "s", "annualWithdrawal": 3_000_000}]}));
	let mut saved_a_surplus = false;
	let mut seen = std::collections::BTreeSet::new();
	for meta_value in &plans {
		let parsed = meta(meta_value);
		for percentile in [0.0, 0.25, 0.5, 0.75, 1.0] {
			let detail = monte_carlo_run_detail(&budget, parsed.as_ref(), percentile).unwrap();
			let surplus: Vec<bool> = detail
				.config
				.pots
				.iter()
				.map(|pot| pot.is_surplus)
				.collect();
			let figures = run_figures(&detail.rows, &surplus);
			let Some(theirs) = oracle(
				"widgets",
				"all-features",
				&json!([{"id": "run", "type": "monte-carlo-card", "meta": meta_value, "capturePercentile": percentile}]),
				ORACLE_TODAY,
			) else {
				return;
			};
			let picked = &theirs["run"]["picked"];
			let rows = picked["runDetail"].as_array().unwrap();
			let stories = picked["stories"].as_array().unwrap();
			let n = |row: &Value, key: &str| number(&row[key]).unwrap_or(0.0);
			let s = |value: f64| json!(js_string(value));

			// MonteCarloRunDetailTable.tsx:137-138 and 172-185, on Actual's rows.
			let listed: Vec<&Value> = rows
				.iter()
				.filter(|row| row.get("afterDepletion").is_none())
				.collect();
			let last = listed.last().unwrap();
			let survived = n(last, "endBalance") > 0.0;
			assert_eq!(figures.survived, survived);
			let total =
				|read: &dyn Fn(&Value) -> f64| listed.iter().fold(0.0, |sum, row| sum + read(row));
			assert_eq!(
				figures.totals.withdrawn,
				total(&|row| n(row, "withdrawal") + n(row, "lumpSumWithdrawal"))
			);
			assert_eq!(
				figures.totals.tax,
				total(&|row| n(row, "taxPaid") + n(row, "lumpSumTax"))
			);
			assert_eq!(figures.totals.fees, total(&|row| n(row, "feesPaid")));
			assert_eq!(figures.totals.income, total(&|row| n(row, "income")));
			assert_eq!(figures.totals.income_tax, total(&|row| n(row, "incomeTax")));
			assert_eq!(
				figures.totals.lump_sums,
				total(&|row| n(row, "lumpSumWithdrawal"))
			);

			for ((row, year), (ours, story)) in rows
				.iter()
				.zip(&figures.years)
				.zip(detail.rows.iter().zip(stories))
			{
				let label = format!("{meta_value} at {percentile}, year {}", ours.year);
				// :635-654, the growth column.
				let failure =
					row.get("afterDepletion").is_none() && row["year"] == last["year"] && !survived;
				let base =
					n(row, "startBalance") + n(row, "contributions") + n(row, "surplusSaved")
						- n(row, "withdrawal")
						- n(row, "lumpSumWithdrawal");
				let growth = (!failure && base > 0.0).then(|| n(row, "growth") / base);
				assert_eq!(year.is_failure, failure, "{label}");
				assert_eq!(year.growth_rate, growth, "{label}");
				assert_eq!(
					year.net_income,
					n(row, "income") - n(row, "incomeTax"),
					"{label}"
				);
				assert_eq!(
					year.net_withdrawal,
					n(row, "withdrawal") - n(row, "taxPaid"),
					"{label}"
				);
				saved_a_surplus |=
					n(row, "surplusSaved") > 0.0 && row.get("afterDepletion").is_none();
				// :700-703 and :1246-1252, the Contributions column and cells.
				assert_eq!(
					year.contributed,
					n(row, "contributions") + n(row, "surplusSaved"),
					"{label}"
				);
				let pot_contributed: Vec<f64> = surplus
					.iter()
					.enumerate()
					.map(|(pot, is_surplus)| {
						number(&row["potContributions"][pot]).unwrap_or(0.0)
							+ if *is_surplus {
								n(row, "surplusSaved")
							} else {
								0.0
							}
					})
					.collect();
				assert_eq!(year.pot_contributed, pot_contributed, "{label}");
				// :257-283, the Spent line.
				let (spent, planned) = (n(row, "spent"), n(row, "plannedSpending"));
				let versus = if spent < planned {
					SpentVersusPlan::Short {
						by: planned - spent,
					}
				} else if spent > planned {
					SpentVersusPlan::Over {
						by: spent - planned,
					}
				} else {
					SpentVersusPlan::AsPlanned
				};
				assert_eq!(year.spent_versus_plan, versus, "{label}");
				if let Some(outcome) = year.lump_sum_outcome {
					assert_eq!(
						outcome.received,
						n(row, "lumpSumWithdrawal") - n(row, "lumpSumTax"),
						"{label}"
					);
				}

				let said_here = sentences(story);
				let (key, options) = match year.funding {
					Funding::Short {
						spent,
						planned,
						locked,
					} => {
						if let Some(locked) = locked {
							assert!(
								said(
									&said_here,
									"{{amount}} was still locked in pots that had not reached their access age.",
									json!({"amount": s(locked)})
								),
								"{label}"
							);
						}
						(
							"Only {{spent}} of the {{planned}} planned could be funded - the plan ran out of accessible money here.",
							json!({"spent": s(spent), "planned": s(planned)}),
						)
					}
					Funding::FromPots { spent } => (
						"Spent {{spent}} as planned, funded from the pots.",
						json!({"spent": s(spent)}),
					),
					Funding::IncomeCoveredAll { spent } => (
						"Income covered all of the {{spent}} spent, so nothing had to come from the pots.",
						json!({"spent": s(spent)}),
					),
					Funding::IncomeToContributions { net_income, spent } => (
						"The {{netIncome}} income all went into contributions, so the {{spent}} spent came from the pots.",
						json!({"netIncome": s(net_income), "spent": s(spent)}),
					),
					Funding::Split {
						from_income,
						to_contributions: Some(to),
						spent,
					} => (
						"Income covered {{fromIncome}} of the {{spent}} spent, with another {{toContributions}} of it going into contributions; withdrawals covered the rest.",
						json!({"fromIncome": s(from_income), "toContributions": s(to), "spent": s(spent)}),
					),
					Funding::Split {
						from_income,
						to_contributions: None,
						spent,
					} => (
						"Income covered {{fromIncome}} of the {{spent}} spent; withdrawals covered the rest.",
						json!({"fromIncome": s(from_income), "spent": s(spent)}),
					),
				};
				assert!(
					said(&said_here, key, options),
					"{label}: {key} in {said_here:?}"
				);
				seen.insert(key.to_owned());

				let lump_keys: Vec<&Value> = said_here
					.iter()
					.filter(|sentence| {
						sentence["key"]
							.as_str()
							.unwrap()
							.to_lowercase()
							.contains("one-off")
					})
					.collect();
				match year.lump_sum_outcome {
					None => assert!(lump_keys.is_empty(), "{label}"),
					Some(outcome) => {
						assert_eq!(lump_keys.len(), 1, "{label}");
						let key = lump_keys[0]["key"].as_str().unwrap();
						assert_eq!(
							key.contains("could not be fully funded"),
							outcome.short,
							"{label}: {key}"
						);
						assert_eq!(
							lump_keys[0]["options"]["amount"],
							s(outcome.requested),
							"{label}"
						);
						seen.insert(
							if outcome.short {
								"lump short"
							} else {
								"lump taken"
							}
							.to_owned(),
						);
					}
				}

				if let Some(explanation) = &ours.rule_explanation
					&& let Some(rule) = rule_figures(explanation)
					&& let veritas_reports::monte_carlo::RuleExplanation::Factor { action, .. } =
						explanation
				{
					if *action != RuleAction::None {
						assert!(
							said_here
								.iter()
								.any(|sentence| sentence["options"]["from"] == s(rule.from)),
							"{label}: from {}",
							rule.from
						);
					}
					let below = said(
						&said_here,
						"With earlier changes included, that is below the {{planned}} planned.",
						json!({}),
					);
					let above = said(
						&said_here,
						"With earlier changes included, that is above the {{planned}} planned.",
						json!({}),
					);
					if *action != RuleAction::None {
						assert_eq!(
							below,
							rule.versus_plan == Some(PlanComparison::Below),
							"{label}"
						);
						assert_eq!(
							above,
							rule.versus_plan == Some(PlanComparison::Above),
							"{label}"
						);
					}
					if rule.versus_plan.is_some() {
						seen.insert("versus plan".to_owned());
					}
				}
			}
		}
	}
	assert!(saved_a_surplus, "some listed year saves into a surplus pot");
	eprintln!("year figures: stories seen {seen:?}");
	for story in [
		"Only {{spent}} of the {{planned}} planned could be funded - the plan ran out of accessible money here.",
		"Spent {{spent}} as planned, funded from the pots.",
		"Income covered all of the {{spent}} spent, so nothing had to come from the pots.",
		"The {{netIncome}} income all went into contributions, so the {{spent}} spent came from the pots.",
		"Income covered {{fromIncome}} of the {{spent}} spent, with another {{toContributions}} of it going into contributions; withdrawals covered the rest.",
		"Income covered {{fromIncome}} of the {{spent}} spent; withdrawals covered the rest.",
		"lump short",
		"lump taken",
		"versus plan",
	] {
		assert!(seen.contains(story), "the plans reach {story}: {seen:?}");
	}
}

/// The label Actual's chart gives a series, as the Mac words it.
fn series_label(config: &MonteCarloConfig, series: &CashflowSeries) -> String {
	let pot_label = |index: usize| {
		let pot = &config.pots[index];
		if !pot.name.is_empty() {
			pot.name.clone()
		} else if pot.is_surplus {
			"Surplus cash".to_owned()
		} else {
			let ordinal = config.pots[..=index]
				.iter()
				.filter(|pot| !pot.is_surplus)
				.count();
			format!("Pot {ordinal}")
		}
	};
	let named = |default: String| {
		if series.name.is_empty() {
			default
		} else {
			series.name.clone()
		}
	};
	match series.kind {
		CashflowSeriesKind::Pot => pot_label(series.index),
		CashflowSeriesKind::Income => named(format!("Income {}", series.index + 1)),
		CashflowSeriesKind::Phase => named(format!("Phase {}", series.index + 1)),
		CashflowSeriesKind::Tax => "Tax".to_owned(),
		CashflowSeriesKind::Contribution => named(format!("Contribution {}", series.index + 1)),
		CashflowSeriesKind::Surplus => format!(
			"Saved into {}",
			config
				.pots
				.iter()
				.position(|pot| pot.is_surplus)
				.map_or("Surplus cash".to_owned(), pot_label)
		),
		CashflowSeriesKind::LumpSum => named(format!("One-off {}", series.index + 1)),
	}
}

/// Actual's scale step for our colour: it wraps at its nine steps and money
/// out counts down from the last, where we keep a place and reverse only the
/// six slots.
fn actual_step(place: usize, money_out: bool) -> usize {
	if !money_out {
		return place % 9;
	}
	let order = if place < 6 { 5 - place } else { place };
	8 - order % 9
}

fn series_json(config: &MonteCarloConfig, series: &CashflowSeries, money_out: bool) -> Value {
	let kind = match series.kind {
		CashflowSeriesKind::Pot => "pot",
		CashflowSeriesKind::Income => "income",
		CashflowSeriesKind::Phase => "phase",
		CashflowSeriesKind::Tax => "tax",
		CashflowSeriesKind::Contribution => "contribution",
		CashflowSeriesKind::Surplus => "surplus",
		CashflowSeriesKind::LumpSum => "lumpSum",
	};
	let color = match series.color {
		SeriesColor::Palette(place) => {
			format!(
				"var(--color-chartQual{})",
				actual_step(place, money_out) + 1
			)
		}
		SeriesColor::Negative => "var(--color-reportsNumberNegative)".to_owned(),
	};
	json!({"kind": kind, "label": series_label(config, series), "color": color})
}

/// The report page beyond the year-by-year table: the runs list's
/// worst-first order and the cashflow chart for the run its picker opens,
/// against Actual's `rankSimulationsWorstFirst` and
/// `buildMonteCarloCashflowChart` on the same run.
#[test]
fn d73_monte_carlo_report_page_matches_actual() {
	let budget = fixture("all-features");
	let mut surplus_pots = three_pots();
	surplus_pots.as_array_mut().unwrap().insert(
		1,
		json!({"id": "spare", "name": "Rainy day", "isSurplus": true}),
	);
	let plans = [
		(
			"everything",
			json!({"simulationCount": 1000, "currentAge": 55, "pots": surplus_pots, "taxModel": "flat",
			"incomeStreams": [
				{"id": "salary", "name": "Salary", "toAge": 59, "annualAmount": 9_000_000, "taxRate": 0.3},
				{"id": "state", "fromAge": 67, "annualAmount": 1_100_000},
				{"id": "never", "fromAge": 150, "annualAmount": 1_000_000},
			],
			"contributions": [
				{"id": "top-up", "potId": "isa", "toAge": 59, "annualAmount": 600_000},
				{"id": "nothing", "potId": "isa", "fromAge": 150, "annualAmount": 600_000},
				{"id": "sacrifice", "name": "Sacrifice", "potId": "pension", "sourceIncomeStreamId": "salary", "beforeTax": true, "annualAmount": 800_000},
			],
			"spendingPhases": [
				{"id": "later", "name": "Slow", "fromAge": 75, "annualWithdrawal": 3_500_000},
				{"id": "work", "annualWithdrawal": 3_000_000},
				{"id": "go", "fromAge": 60, "annualWithdrawal": 5_000_000},
			],
			"lumpSums": [
				{"id": "house", "name": "House", "age": 62, "amount": 12_000_000, "sourcePotId": "isa", "taxRate": 0.2},
				{"id": "beyond", "age": 150, "amount": 1_000_000},
				{"id": "car", "age": 70, "amount": 3_000_000},
			]}),
		),
		(
			"breaks",
			json!({"simulationCount": 1000, "pots": three_pots(), "taxModel": "bands",
				"taxBands": [{"id": "a", "from": 1_000_000, "rate": 0.2}],
				"spendingPhases": [{"id": "s", "annualWithdrawal": 6_000_000}],
				"lumpSums": [{"id": "yacht", "age": 66, "amount": 50_000_000, "taxableFraction": 1}]}),
		),
		("defaults", json!({})),
	];
	let mut checked = 0;
	for (name, meta_value) in &plans {
		let parsed = meta(meta_value);
		let report = monte_carlo_report(&budget, parsed.as_ref()).unwrap();
		for percentile in [0.0, 0.5, 1.0] {
			let detail = monte_carlo_run_detail(&budget, parsed.as_ref(), percentile).unwrap();
			let chart = cashflow_chart(&detail.config, &detail.rows);
			let Some(theirs) = oracle(
				"widgets",
				"all-features",
				&json!([{"id": "run", "type": "monte-carlo-card", "meta": meta_value, "capturePercentile": percentile, "rank": true}]),
				ORACLE_TODAY,
			) else {
				return;
			};
			let label = format!("{name} at {percentile}");
			let ranked: Vec<usize> = theirs["run"]["ranked"]
				.as_array()
				.unwrap()
				.iter()
				.map(|index| index.as_u64().unwrap() as usize)
				.collect();
			assert_eq!(report.ranked, ranked, "{label}: the runs list's order");
			// The runs list's rows, as MonteCarloRunsTable.tsx renders them.
			let rows: Vec<Value> = run_summaries(&report)
				.iter()
				.map(|run| {
					json!({
						"simulationIndex": run.simulation_index,
						"depletionAge": run.depletion_age.map_or(Value::Null, num),
						"endingBalance": num(run.ending_balance),
						"totalWithdrawn": num(run.total_withdrawn),
					})
				})
				.collect();
			compare(
				&format!("{label} runs list"),
				&Value::Array(rows),
				&theirs["run"]["runsList"],
				0.0,
				&mut Worst::default(),
			);
			// The pot balances chart (monteCarloPotBalancesChart.ts).
			let theirs_pots = &theirs["run"]["picked"]["potBalances"];
			let ours_pots = pot_balances(&detail.config, &detail.rows);
			let data = theirs_pots["data"].as_array().unwrap();
			let totals = theirs_pots["totals"].as_array().unwrap();
			assert_eq!(ours_pots.len(), data.len(), "{label}: pot balance years");
			for ((ours, theirs), total) in ours_pots.iter().zip(data).zip(totals) {
				let pot_keys: Vec<String> = (0..ours.balances.len())
					.map(|pot| format!("pot-{pot}"))
					.collect();
				compare(
					&format!("{label} pots year {}", ours.year),
					&json!({"year": ours.year, "age": num(ours.age), "afterDepletion": ours.after_depletion, "balances": nums(&ours.balances), "total": num(ours.total)}),
					&json!({"year": theirs["year"], "age": theirs["age"], "afterDepletion": theirs["afterDepletion"], "balances": pot_keys.iter().map(|key| theirs["amounts"][key].clone()).collect::<Vec<_>>(), "total": total}),
					0.0,
					&mut Worst::default(),
				);
			}
			// MonteCarloGraph.tsx: each point at startAge + year, and the
			// single-line views read VIEW_DATA_KEYS from the same bands.
			let fan = fan_chart(&report);
			let bands = theirs["run"]["result"]["percentileBands"]
				.as_array()
				.unwrap();
			let worst = theirs["run"]["result"]["worstRunPath"].as_array().unwrap();
			let start = number(&theirs["run"]["startAge"]).unwrap();
			assert_eq!(fan.points.len(), bands.len(), "{label}");
			for (point, band) in fan.points.iter().zip(bands) {
				assert_eq!(point.age, start + number(&band["year"]).unwrap(), "{label}");
				for (ours, key) in [
					(point.p10, "p10"),
					(point.p25, "p25"),
					(point.p50, "p50"),
					(point.p75, "p75"),
					(point.p90, "p90"),
				] {
					assert_eq!(Some(ours), number(&band[key]), "{label} {key}");
				}
			}
			for (view, values) in &fan.lines {
				let expected: Vec<Option<f64>> = bands
					.iter()
					.map(|band| match view {
						FanView::SingleWorst => {
							number(&worst[band["year"].as_u64().unwrap() as usize])
						}
						FanView::WorstCase => number(&band["p5"]),
						FanView::Pessimistic => number(&band["p30"]),
						FanView::Median => number(&band["p50"]),
						FanView::Optimistic => number(&band["p70"]),
					})
					.collect();
				assert_eq!(
					values.iter().copied().map(Some).collect::<Vec<_>>(),
					expected,
					"{label} {view:?}"
				);
			}
			let cashflow = &theirs["run"]["picked"]["cashflow"];
			let series_of = |key: &str| -> Vec<Value> {
				cashflow[key]
					.as_array()
					.unwrap()
					.iter()
					.map(
						|series| json!({"kind": series["kind"], "label": series["label"], "color": series["color"]}),
					)
					.collect()
			};
			let ours_series = |list: &[CashflowSeries], money_out: bool| -> Vec<Value> {
				list.iter()
					.map(|series| series_json(&detail.config, series, money_out))
					.collect()
			};
			assert_eq!(
				ours_series(&chart.inflow, false),
				series_of("inflowSeries"),
				"{label}: money in"
			);
			assert_eq!(
				ours_series(&chart.outflow, true),
				series_of("outflowSeries"),
				"{label}: money out"
			);
			let keys: Vec<String> = cashflow["inflowSeries"]
				.as_array()
				.unwrap()
				.iter()
				.chain(cashflow["outflowSeries"].as_array().unwrap())
				.map(|series| series["key"].as_str().unwrap().to_owned())
				.collect();
			let theirs_groups: Vec<Value> = cashflow["tooltipGroups"]
				.as_array()
				.unwrap()
				.iter()
				.map(|group| {
					json!({
						"heading": group["heading"],
						"series": group["series"].as_array().unwrap().iter().map(|series| series["key"].clone()).collect::<Vec<_>>(),
						"listMembers": group["listMembers"],
					})
				})
				.collect();
			let ours_groups: Vec<Value> = chart
				.groups
				.iter()
				.map(|group| {
					json!({
						"heading": format!("{:?}", group.kind),
						"series": group.series.iter().map(|index| json!(keys[*index])).collect::<Vec<_>>(),
						"listMembers": group.list_members,
					})
				})
				.collect();
			let heading = |name: &str| match name {
				"Withdrawals" => "Withdrawals",
				"Income" => "Income",
				"Tax" => "Tax",
				"Spending" => "Spending",
				"Contributions" => "Contributions",
				"Saved" => "Saved",
				_ => "One-off withdrawals",
			};
			let ours_groups: Vec<Value> = ours_groups
				.into_iter()
				.map(|mut group| {
					group["heading"] = json!(heading(group["heading"].as_str().unwrap()));
					group
				})
				.collect();
			assert_eq!(ours_groups, theirs_groups, "{label}: the tooltip's groups");
			let points = cashflow["data"].as_array().unwrap();
			assert_eq!(chart.points.len(), points.len(), "{label}: years");
			for (ours, theirs) in chart.points.iter().zip(points) {
				let ours_json = json!({
					"year": ours.year,
					"age": num(ours.age),
					"afterDepletion": ours.after_depletion,
					"unspentIncome": num(ours.unspent_income),
					"amounts": nums(&ours.amounts),
					"groupTotals": nums(&ours.group_totals),
				});
				let theirs_json = json!({
					"year": theirs["year"],
					"age": theirs["age"],
					"afterDepletion": theirs["afterDepletion"],
					"unspentIncome": theirs["unspentIncome"],
					"amounts": keys.iter().map(|key| theirs["amounts"][key].clone()).collect::<Vec<_>>(),
					// The tooltip's group total: its members summed in order.
					"groupTotals": theirs_groups.iter().map(|group| {
						num(group["series"].as_array().unwrap().iter().fold(0.0, |sum, key| {
							sum + number(&theirs["amounts"][key.as_str().unwrap()]).unwrap_or(0.0)
						}))
					}).collect::<Vec<_>>(),
				});
				compare(
					&format!("{label} year {}", ours.year),
					&ours_json,
					&theirs_json,
					0.0,
					&mut Worst::default(),
				);
			}
			checked += 1;
		}
		let index = report.ranked[report.ranked.len() / 3];
		let at = monte_carlo_run_detail_at(&budget, parsed.as_ref(), index).unwrap();
		assert_eq!(at.simulation_index, index);
		let config = monte_carlo_config_from_meta(parsed.as_ref()).unwrap();
		let captured = run_monte_carlo_simulation(&MonteCarloParams {
			horizon_years: monte_carlo_horizon_years(&config),
			config,
			seed: DEFAULT_SIMULATION_SEED,
			capture_run_detail: Some(index),
			deflate_to_todays_money: true,
		})
		.unwrap();
		assert_eq!(
			Some(at.rows),
			captured.run_detail,
			"{name}: the run the list opens"
		);
		assert!(
			monte_carlo_run_detail_at(&budget, parsed.as_ref(), report.result.simulation_count)
				.is_err()
		);
	}
	eprintln!("report page: {checked} cashflow charts checked");
}

#[test]
fn ranking_puts_failures_before_survivors_at_the_same_balance() {
	let ranked = rank_runs_worst_first(&[0.0, 5.0, 0.0, 0.0, 2.0], &[-1, -1, 7, 3, -1]);
	assert_eq!(ranked, vec![3, 2, 0, 4, 1]);
}

#[test]
fn a_nan_balance_ranks_as_a_tie_as_javascripts_sort_reads_nan() {
	// `balanceDiff !== 0` holds for NaN, so Actual returns NaN, which sort
	// reads as a tie: the depletion years are never consulted and the runs
	// keep their order.
	let ranked = rank_runs_worst_first(&[f64::NAN, 0.0], &[-1, 4]);
	assert_eq!(ranked, vec![0, 1]);
	// NaN runs keep their places and never reach the sort, so no comparison
	// breaks its total order; the finite runs rank as they would alone.
	let balances = [5.0, f64::NAN, 1.0, f64::NAN, 3.0, f64::INFINITY, 1.0];
	let years = [-1, -1, 4, 2, -1, -1, 2];
	let ranked = rank_runs_worst_first(&balances, &years);
	assert_eq!(ranked, vec![6, 1, 2, 3, 4, 0, 5]);
	let finite: Vec<usize> = ranked
		.into_iter()
		.filter(|run| !balances[*run].is_nan())
		.collect();
	assert_eq!(finite, rank_finite_alone(&balances, &years));
}

fn rank_finite_alone(balances: &[f64], years: &[i32]) -> Vec<usize> {
	let kept: Vec<usize> = (0..balances.len())
		.filter(|run| !balances[*run].is_nan())
		.collect();
	let ranked = rank_runs_worst_first(
		&kept.iter().map(|run| balances[*run]).collect::<Vec<_>>(),
		&kept.iter().map(|run| years[*run]).collect::<Vec<_>>(),
	);
	ranked.into_iter().map(|index| kept[index]).collect()
}

#[test]
fn monte_carlo_meta_actual_never_writes_is_unsupported() {
	let budget = fixture("all-features");
	for value in [
		json!({"returnModel": "lottery"}),
		json!({"withdrawalRule": {"type": null}}),
		json!({"pots": [{"id": "a", "startingBalance": "lots"}]}),
		json!({"pots": "all of them"}),
	] {
		assert!(
			monte_carlo_card(&budget, meta(&value).as_ref()).is_err(),
			"{value} is unsupported"
		);
	}
	let infinite = Json::parse(r#"{"currentAge": 1e400, "targetAge": 1e400}"#).unwrap();
	assert!(monte_carlo_card(&budget, Some(&infinite)).is_err());
}
