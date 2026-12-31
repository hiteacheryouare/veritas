//! R-PERF-4 on perf-100k: a typical report within 100 ms and a year-long
//! Sankey within 500 ms, each timed from the loaded budget, classification
//! included, because any edit makes the session classify again.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

use std::hint::black_box;
use std::path::Path;

use criterion::{Criterion, criterion_group, criterion_main};
use veritas_domain::{BudgetData, CivilDate, LiveRows, YearMonth};
use veritas_reports::{
	Json, Period, age_of_money, balance_forecast_card, balance_sheet, budget_analysis, calendar,
	cash_flow, classify, crossover, formula_card, monte_carlo_card, net_profit, net_worth_by_month,
	owners_equity, sankey, sankey_card, summary, tax_summary,
};

fn load_perf_100k() -> BudgetData {
	let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
	let scratch =
		Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!("perf-100k-{}", std::process::id()));
	let _ = std::fs::remove_dir_all(&scratch);
	let veritas_actual::ImportOutcome::Imported(budget) =
		veritas_actual::import_actual_zip(&root.join("fixtures/synthetic/perf-100k.zip"), &scratch)
			.unwrap()
	else {
		panic!("perf-100k imports cleanly");
	};
	let mut store =
		veritas_actual::Store::open(&budget.db_path, veritas_actual::Access::ReadWrite).unwrap();
	store.adopt().unwrap();
	let data = store.load().unwrap().data;
	drop(store);
	let _ = std::fs::remove_dir_all(&scratch);
	data
}

fn reports(c: &mut Criterion) {
	let budget = load_perf_100k();
	let last = budget
		.transactions
		.values()
		.map(|row| row.date)
		.max()
		.expect("perf-100k has rows");
	let year = last.year() - 1;
	let full_year = Period::new(
		CivilDate::new(year, 1, 1).unwrap(),
		CivilDate::new(year, 12, 31).unwrap(),
	)
	.unwrap();
	let month = Period::month(YearMonth::new(year, 6).unwrap());
	let first_month = budget
		.transactions
		.values()
		.map(|row| row.date)
		.min()
		.unwrap()
		.year_month();

	let mut group = c.benchmark_group("perf-100k");
	group.sample_size(20);
	group.bench_function("classify", |b| b.iter(|| classify(black_box(&budget))));
	group.bench_function("net profit, one month", |b| {
		b.iter(|| net_profit(&budget, &classify(&budget), month).unwrap())
	});
	group.bench_function("net profit, one year", |b| {
		b.iter(|| net_profit(&budget, &classify(&budget), full_year).unwrap())
	});
	group.bench_function("balance sheet", |b| {
		b.iter(|| balance_sheet(&budget, &classify(&budget), last).unwrap())
	});
	group.bench_function("owner's equity, one year", |b| {
		b.iter(|| owners_equity(&budget, &classify(&budget), full_year).unwrap())
	});
	group.bench_function("cash flow, one year", |b| {
		b.iter(|| cash_flow(&budget, &classify(&budget), full_year).unwrap())
	});
	group.bench_function("net worth, every month", |b| {
		b.iter(|| {
			net_worth_by_month(&budget, &classify(&budget), first_month, last.year_month()).unwrap()
		})
	});
	group.bench_function("tax summary, one year", |b| {
		b.iter(|| tax_summary(&budget, &classify(&budget), year).unwrap())
	});
	group.bench_function("sankey, one year", |b| {
		b.iter(|| sankey(&budget, &classify(&budget), full_year).unwrap())
	});
	let cached = classify(&budget);
	group.bench_function("net profit, one month, classification cached", |b| {
		b.iter(|| net_profit(&budget, &cached, month).unwrap())
	});
	group.bench_function("sankey, one year, classification cached", |b| {
		b.iter(|| sankey(&budget, &cached, full_year).unwrap())
	});
	group.finish();
}

/// D73's cards on perf-100k, each over a year of history, filtered the way
/// a typical card is.
fn widgets(c: &mut Criterion) {
	let budget = load_perf_100k();
	let last = budget
		.transactions
		.values()
		.map(|row| row.date)
		.max()
		.expect("perf-100k has rows");
	let today = last.naive();
	let sheet = veritas_engine::EnvelopeSheet::compute(&budget, last).unwrap();
	let first = |pick: &dyn Fn(&veritas_domain::Category) -> bool| {
		budget
			.categories
			.values()
			.find(|category| !category.tombstone && pick(category))
			.map(|category| category.id.to_string())
			.unwrap()
	};
	let category = first(&|category| !category.is_income);
	let year = format!(
		r#"{{"start":"{}","end":"{}","mode":"static"}}"#,
		(today - chrono::Months::new(11)).format("%Y-%m"),
		today.format("%Y-%m")
	);
	let filtered = |extra: &str| {
		Json::parse(&format!(
			r#"{{"timeFrame":{year},"conditions":[{{"field":"category","op":"isNot","value":"{category}","type":"id"}},{{"field":"notes","op":"doesNotContain","value":"zzz","type":"string"}}],"conditionsOp":"and"{extra}}}"#
		))
		.unwrap()
	};
	let summary_meta = filtered(r#","content":"{\"type\":\"avgPerMonth\"}""#);
	let plain = filtered("");
	let weekly = filtered(r#","granularity":"weekly""#);
	let crossover_meta = Json::parse(&format!(r#"{{"timeFrame":{year}}}"#)).unwrap();
	let sankey_spent = filtered(r#","showTransfers":true,"categorySort":"global""#);
	let sankey_budgeted = filtered(r#","mode":"budgeted""#);
	let forecast_daily = Json::parse(&format!(
		r#"{{"granularity":"Daily","conditions":[{{"field":"category","op":"isNot","value":"{category}","type":"id"}},{{"field":"notes","op":"doesNotContain","value":"zzz","type":"string"}}]}}"#
	))
	.unwrap();
	let account = budget
		.accounts
		.values()
		.find(|account| !account.tombstone)
		.map(|account| account.id.to_string())
		.unwrap();
	let monte_carlo_heavy = Json::parse(&format!(
		r#"{{"simulationCount":10000,"currentAge":20,"targetAge":120,"taxModel":"bands",
		"withdrawalStrategy":"target-mix","withdrawalRule":{{"type":"guardrails"}},"minimumSpending":2500000,"inflationStdDev":0.03,
		"taxBands":[{{"id":"a","from":1257000,"rate":0.2}},{{"id":"b","from":5027000,"rate":0.4}}],
		"pots":[{{"id":"surplus","isSurplus":true}},{{"id":"linked","accountId":"{account}","annualFeeRate":0.002}},
		{{"id":"pension","startingBalance":40000000,"accessAge":57,"taxableFraction":0.75,"annualFeeFixed":20000,"feeAdjustsWithInflation":true,
		"investmentPhases":[{{"id":"glide","fromAge":60,"transition":"gradual","allocationPreset":"equity-40"}}]}},
		{{"id":"cash","startingBalance":5000000,"allocationPreset":"cash"}}],
		"incomeStreams":[{{"id":"salary","toAge":60,"annualAmount":6000000,"taxableFraction":1}},{{"id":"state","fromAge":67,"annualAmount":1100000}}],
		"contributions":[{{"id":"sacrifice","potId":"pension","sourceIncomeStreamId":"salary","beforeTax":true,"annualAmount":800000}}],
		"spendingPhases":[{{"id":"work","annualWithdrawal":3000000}},{{"id":"retired","fromAge":60,"annualWithdrawal":4500000}}]}}"#
	))
	.unwrap();
	let query = format!(
		r#"{{"timeFrame":{year},"conditions":[{{"field":"category","op":"isNot","value":"{category}","type":"id"}},{{"field":"notes","op":"doesNotContain","value":"zzz","type":"string"}}]}}"#
	);
	let formula = |text: &str| {
		Json::parse(&format!(
			r#"{{"formula":{text:?},"queries":{{"spent":{query}}}}}"#
		))
		.unwrap()
	};
	let formula_query = formula(r#"=ROUND(QUERY("spent")/12, 2)"#);
	let formula_budget = formula(
		r#"=BUDGET_QUERY("balance_end", QUERY_EXTRACT_CATEGORIES("spent"), QUERY_EXTRACT_TIMEFRAME_START("spent"), QUERY_EXTRACT_TIMEFRAME_END("spent"))"#,
	);

	let mut group = c.benchmark_group("perf-100k widgets");
	group.sample_size(20);
	group.bench_function("summary, average per month", |b| {
		b.iter(|| summary(&LiveRows::new(&budget), Some(&summary_meta), today).unwrap())
	});
	group.bench_function("calendar, one year", |b| {
		b.iter(|| calendar(&LiveRows::new(&budget), Some(&plain), today, 0).unwrap())
	});
	group.bench_function("age of money, weekly", |b| {
		b.iter(|| age_of_money(&budget, Some(&weekly), today).unwrap())
	});
	group.bench_function("budget analysis, one year", |b| {
		b.iter(|| budget_analysis(&budget, &sheet, Some(&plain), today).unwrap())
	});
	group.bench_function("crossover, one year", |b| {
		b.iter(|| crossover(&budget, Some(&crossover_meta), today).unwrap())
	});
	group.bench_function("sankey card, one year", |b| {
		b.iter(|| sankey_card(&budget, &sheet, Some(&sankey_spent), today, None).unwrap())
	});
	group.bench_function("sankey card, budgeted, one year", |b| {
		b.iter(|| sankey_card(&budget, &sheet, Some(&sankey_budgeted), today, None).unwrap())
	});
	group.bench_function("balance forecast, next twelve months", |b| {
		b.iter(|| balance_forecast_card(&budget, &sheet, None, today).unwrap())
	});
	group.bench_function("balance forecast, daily, filtered", |b| {
		b.iter(|| balance_forecast_card(&budget, &sheet, Some(&forecast_daily), today).unwrap())
	});
	group.bench_function("monte carlo, default", |b| {
		b.iter(|| monte_carlo_card(&budget, None).unwrap())
	});
	group.bench_function("monte carlo, 10,000 runs over 100 years", |b| {
		b.iter(|| monte_carlo_card(&budget, Some(&monte_carlo_heavy)).unwrap())
	});
	group.bench_function("formula, QUERY over a year", |b| {
		b.iter(|| formula_card(&budget, &sheet, Some(&formula_query), today).unwrap())
	});
	group.bench_function("formula, BUDGET_QUERY over a year", |b| {
		b.iter(|| formula_card(&budget, &sheet, Some(&formula_budget), today).unwrap())
	});
	group.finish();
}

criterion_group!(benches, reports, widgets);
criterion_main!(benches);
