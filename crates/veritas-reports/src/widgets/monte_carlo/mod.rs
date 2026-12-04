//! The Monte Carlo card (`reports/monte-carlo/MonteCarloCard.tsx`): thousands
//! of seeded runs of a retirement drawdown, summarized as the share that
//! lasted and a fan chart of balances in today's money. The engine is the
//! one the full report page runs, so the whole simulation result is here.

mod cashflow;
mod config;
mod detail;
mod fdlibm;
mod history;
mod investment;
mod js;
mod settings;
mod simulation;
mod story;

pub use cashflow::{
	CashflowChart, CashflowGroup, CashflowGroupKind, CashflowPoint, CashflowSeries,
	CashflowSeriesKind, PotBalancesPoint, SeriesColor, cashflow_chart, pot_balances,
};
pub use config::{
	AllocationPreset, DEFAULT_HISTORICAL_BLOCK_LENGTH, InvestmentTransition, MonteCarloConfig,
	MonteCarloContribution, MonteCarloIncomeStream, MonteCarloInvestmentFields,
	MonteCarloInvestmentPhase, MonteCarloLumpSum, MonteCarloPot, MonteCarloSpendingPhase,
	MonteCarloTaxBand, MonteCarloWithdrawalRule, ReturnModel, TaxModel, WITHDRAWAL_RULE_DEFAULTS,
	WithdrawalRuleType, WithdrawalStrategy, monte_carlo_config_from_meta,
};
pub use detail::{FactorRule, FloorCeilingBound, RuleAction, RuleExplanation, RunDetailRow};
pub use history::{HISTORICAL_ANNUAL_RETURNS, HistoricalYear};
pub use investment::{AssetWeights, PotInvestment, pot_asset_weights, pot_investment_at_age};
pub(crate) use settings::lump_sums_json;
pub use settings::{
	LumpSumWarning, MonteCarloPotChoice, MonteCarloSettings, lump_sum_warning, monte_carlo_settings,
};
pub use simulation::{
	DEFAULT_SIMULATION_SEED, DepletionCount, MAX_AMOUNT, MAX_ANNUAL_FEE_RATE,
	MAX_HISTORICAL_BLOCK_LENGTH, MAX_HORIZON_YEARS, MAX_SIMULATION_COUNT, MAX_TAX_BAND_RATE,
	MAX_WITHDRAWAL_TAX_RATE, MIN_HISTORICAL_BLOCK_LENGTH, MIN_HORIZON_YEARS, MIN_SIMULATION_COUNT,
	MonteCarloParams, MonteCarloResult, PercentileBand, monte_carlo_horizon_years,
	run_monte_carlo_simulation,
};
pub use story::{
	Funding, LumpSumOutcome, PlanComparison, RuleFigures, RunFigures, RunTotals, SpentVersusPlan,
	YearFigures, rule_figures, run_figures,
};

use veritas_domain::{AccountId, BudgetData, CoreError, Money, SplitRole};

use crate::json::Json;
use js::{js_max, js_round};

/// What the card shows, plus the run it summarizes.
#[derive(Clone, Debug, PartialEq)]
pub struct MonteCarloCard {
	pub result: MonteCarloResult,
	/// `Math.round(successRate * 1000) / 10`: the headline, to one decimal.
	pub success_percent: f64,
	/// The configured current age, where the chart starts.
	pub start_age: f64,
	/// The age the success rate runs to.
	pub end_age: f64,
	/// The fan chart, one point per year from the start.
	pub chart: Vec<MonteCarloChartPoint>,
}

/// One year of the fan chart (`MonteCarloGraph.tsx:53-67`). The card shades
/// p10–p90 and p25–p75 and draws p50; its tooltip lists p90, p75, p50, p25
/// and p10.
#[derive(Clone, Debug, PartialEq)]
pub struct MonteCarloChartPoint {
	/// 0 is the start.
	pub year: usize,
	/// The current age plus `year`; ages needn't be whole.
	pub age: f64,
	/// Whole minor units, or NaN or infinite when a run's balance is, which
	/// Actual draws as it is.
	pub p5: f64,
	pub p10: f64,
	pub p25: f64,
	pub p30: f64,
	pub p50: f64,
	pub p70: f64,
	pub p75: f64,
	pub p90: f64,
}

/// `accountBalance` (`desktop-client/src/spreadsheet/bindings.ts:23-31`), the
/// balance `useResolvedMonteCarloConfig` reads for a linked pot: every live
/// row of the account that isn't a split's child, whatever its date. A
/// missing or deleted account sums to 0, which AQL's `calculate` returns
/// for no rows.
fn account_balance(budget: &BudgetData, account: &str) -> Result<Money, CoreError> {
	let id = AccountId::new(account);
	if budget
		.accounts
		.get(&id)
		.is_none_or(|account| account.tombstone)
	{
		return Ok(Money::ZERO);
	}
	Money::checked_sum(
		budget
			.transactions
			.values()
			.filter(|row| {
				row.account == id && !row.tombstone && !matches!(row.split, SplitRole::Child { .. })
			})
			.map(|row| row.amount),
	)
}

/// The run the card draws: the settings as stored, each linked pot at its
/// account's balance, deflated to today's money, with the
/// default seed.
fn card_params(budget: &BudgetData, meta: Option<&Json>) -> Result<MonteCarloParams, CoreError> {
	let mut config = monte_carlo_config_from_meta(meta)?;
	for pot in &mut config.pots {
		if let Some(account) = &pot.account_id {
			pot.starting_balance = js_max(0.0, account_balance(budget, account)?.minor() as f64);
		}
	}
	Ok(MonteCarloParams {
		horizon_years: monte_carlo_horizon_years(&config),
		config,
		seed: DEFAULT_SIMULATION_SEED,
		capture_run_detail: None,
		deflate_to_todays_money: true,
	})
}

/// `rankSimulationsWorstFirst` (`monteCarloSimulation.ts:1354-1385`): by
/// ending balance, then a run that ran out before one that lasted, earlier
/// failures first. Stable, as V8's sort is. A NaN balance compares as a tie
/// with every run, which no total order can hold, so those runs are left
/// out of the sort and keep their places: the finite runs sort into the
/// places around them, in the order the comparator gives them.
pub fn rank_runs_worst_first(ending_balances: &[f64], depletion_years: &[i32]) -> Vec<usize> {
	let mut finite: Vec<usize> = (0..ending_balances.len())
		.filter(|&run| !ending_balances[run].is_nan())
		.collect();
	finite.sort_by(|&a, &b| {
		let by_balance = ending_balances[a] - ending_balances[b];
		if by_balance != 0.0 && !by_balance.is_nan() {
			return by_balance.total_cmp(&0.0);
		}
		match (depletion_years[a], depletion_years[b]) {
			(-1, -1) => std::cmp::Ordering::Equal,
			(-1, _) => std::cmp::Ordering::Greater,
			(_, -1) => std::cmp::Ordering::Less,
			(a, b) => a.cmp(&b),
		}
	});
	let mut sorted = finite.into_iter();
	(0..ending_balances.len())
		.map(|run| {
			if ending_balances[run].is_nan() {
				run
			} else {
				sorted.next().unwrap_or(run)
			}
		})
		.collect()
}

/// What a pot held in one year, for the run detail's Allocation column:
/// the mix the pot was in that year, or `None` with the return a mix-less
/// pot draws around.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct YearAllocation {
	pub weights: Option<AssetWeights>,
	pub mean: f64,
}

/// One run of the report page's year-by-year table
/// (`MonteCarloRunDetailTable.tsx`), picked as the page's percentile picker
/// picks it: the run at `round(percentile × (count − 1))` of the worst-first
/// ranking.
#[derive(Clone, Debug, PartialEq)]
pub struct MonteCarloRunDetail {
	/// 0-based; the page shows it plus 1.
	pub simulation_index: usize,
	pub simulation_count: usize,
	pub start_age: f64,
	/// Every captured year, the after-depletion ones included; the table
	/// shows only the funded years and the cashflow keeps the rest.
	pub rows: Vec<RunDetailRow>,
	pub config: MonteCarloConfig,
	/// Per row, then per pot, when some pot has investment phases (the only
	/// time the page shows the column); otherwise empty.
	pub allocations: Vec<Vec<YearAllocation>>,
}

/// Where `percentile` falls in a worst-first ranking of `count` runs:
/// `round(percentile × (count − 1))`, as the report page's picker rounds it.
pub fn percentile_rank(count: usize, percentile: f64) -> usize {
	js_round(percentile * count.saturating_sub(1) as f64) as usize
}

pub fn monte_carlo_run_detail(
	budget: &BudgetData,
	meta: Option<&Json>,
	percentile: f64,
) -> Result<MonteCarloRunDetail, CoreError> {
	if !(0.0..=1.0).contains(&percentile) {
		return Err(CoreError::Invalid(
			"A run's percentile must be between 0 and 1.".to_owned(),
		));
	}
	let params = card_params(budget, meta)?;
	let result = run_monte_carlo_simulation(&params)?;
	let ranked = rank_runs_worst_first(
		&result.ending_balances,
		&result.depletion_year_by_simulation,
	);
	capture(
		params,
		ranked[percentile_rank(result.simulation_count, percentile)],
	)
}

/// The run the runs list opens: the one at `simulation_index`, 0-based.
pub fn monte_carlo_run_detail_at(
	budget: &BudgetData,
	meta: Option<&Json>,
	simulation_index: usize,
) -> Result<MonteCarloRunDetail, CoreError> {
	let detail = capture(card_params(budget, meta)?, simulation_index)?;
	if simulation_index >= detail.simulation_count {
		return Err(CoreError::Invalid(format!(
			"There is no run {} of {}.",
			simulation_index + 1,
			detail.simulation_count
		)));
	}
	Ok(detail)
}

/// The report page's results for the card: every run worst outcome first
/// (the runs list), and when the runs that ran out did so (the histogram).
#[derive(Clone, Debug, PartialEq)]
pub struct MonteCarloReport {
	pub start_age: f64,
	/// Every run's index, worst outcome first.
	pub ranked: Vec<usize>,
	pub result: MonteCarloResult,
}

/// The depletion histogram's figures (`MonteCarlo.tsx:680-760`,
/// `MonteCarloHistogram.tsx`): each bar at the age of the year that couldn't
/// be funded, and the worst, typical and luckiest failure ages.
#[derive(Clone, Debug, PartialEq)]
pub struct DepletionSummary {
	/// One bar per simulated year: its age and the runs that ran out then.
	pub bins: Vec<(f64, u32)>,
	pub failed: u32,
	pub survived: u32,
	pub earliest_age: Option<f64>,
	pub median_age: Option<f64>,
	pub latest_age: Option<f64>,
}

/// The report page's main chart views (`MonteCarloGraphView`), each but
/// "all scenarios" drawn as one line.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FanView {
	/// The run that ran out first, or ended lowest (`worstRunPath`).
	SingleWorst,
	/// The 5th percentile.
	WorstCase,
	/// The 30th.
	Pessimistic,
	/// The 50th.
	Median,
	/// The 70th.
	Optimistic,
}

/// One year of the fan chart (`MonteCarloGraph.tsx`): the bands "all
/// scenarios" shades, at `startAge + year`.
#[derive(Clone, Debug, PartialEq)]
pub struct FanPoint {
	pub year: usize,
	pub age: f64,
	pub p10: f64,
	pub p25: f64,
	pub p50: f64,
	pub p75: f64,
	pub p90: f64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct FanChart {
	pub points: Vec<FanPoint>,
	/// Each single-line view's value per point (`VIEW_DATA_KEYS`).
	pub lines: Vec<(FanView, Vec<f64>)>,
}

pub fn fan_chart(report: &MonteCarloReport) -> FanChart {
	let bands = &report.result.percentile_bands;
	let line = |read: fn(&PercentileBand) -> f64| bands.iter().map(read).collect::<Vec<f64>>();
	let worst = &report.result.worst_run_path;
	FanChart {
		points: bands
			.iter()
			.map(|band| FanPoint {
				year: band.year,
				age: report.start_age + band.year as f64,
				p10: band.p10,
				p25: band.p25,
				p50: band.p50,
				p75: band.p75,
				p90: band.p90,
			})
			.collect(),
		lines: vec![
			(
				FanView::SingleWorst,
				bands
					.iter()
					.map(|band| worst.get(band.year).copied().unwrap_or(0.0))
					.collect(),
			),
			(FanView::WorstCase, line(|band| band.p5)),
			(FanView::Pessimistic, line(|band| band.p30)),
			(FanView::Median, line(|band| band.p50)),
			(FanView::Optimistic, line(|band| band.p70)),
		],
	}
}

/// The first and last years of the historical returns the historical models
/// draw from, which "How does this simulation work?" names.
pub fn history_span() -> (u16, u16) {
	(
		HISTORICAL_ANNUAL_RETURNS[0].year,
		HISTORICAL_ANNUAL_RETURNS[HISTORICAL_ANNUAL_RETURNS.len() - 1].year,
	)
}

/// One row of the runs list (`MonteCarloRunsTable.tsx:150-225`).
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct RunSummary {
	pub simulation_index: usize,
	/// The age of the year that couldn't be funded; `None` for a run that
	/// lasted.
	pub depletion_age: Option<f64>,
	/// `Math.round`ed, as the list shows them.
	pub ending_balance: f64,
	pub total_withdrawn: f64,
}

/// The runs list, worst outcome first.
pub fn run_summaries(report: &MonteCarloReport) -> Vec<RunSummary> {
	let result = &report.result;
	report
		.ranked
		.iter()
		.map(|&index| {
			let depletion_year = result.depletion_year_by_simulation[index];
			RunSummary {
				simulation_index: index,
				depletion_age: (depletion_year >= 0)
					.then(|| report.start_age + f64::from(depletion_year) - 1.0),
				ending_balance: js_round(result.ending_balances[index]),
				total_withdrawn: js_round(result.total_withdrawn_by_simulation[index]),
			}
		})
		.collect()
}

pub fn depletion_summary(report: &MonteCarloReport) -> DepletionSummary {
	let age = |year: usize| report.start_age + year as f64 - 1.0;
	let result = &report.result;
	let failed = result
		.depletion_histogram
		.iter()
		.map(|entry| entry.count)
		.sum::<u32>();
	DepletionSummary {
		bins: result
			.depletion_histogram
			.iter()
			.map(|entry| (age(entry.year), entry.count))
			.collect(),
		failed,
		survived: result.simulation_count as u32 - failed,
		earliest_age: result.earliest_depletion_year.map(age),
		median_age: result.median_depletion_year.map(age),
		latest_age: result.latest_depletion_year.map(age),
	}
}

pub fn monte_carlo_report(
	budget: &BudgetData,
	meta: Option<&Json>,
) -> Result<MonteCarloReport, CoreError> {
	let params = card_params(budget, meta)?;
	let result = run_monte_carlo_simulation(&params)?;
	Ok(MonteCarloReport {
		start_age: params.config.current_age,
		ranked: rank_runs_worst_first(
			&result.ending_balances,
			&result.depletion_year_by_simulation,
		),
		result,
	})
}

fn capture(
	params: MonteCarloParams,
	simulation_index: usize,
) -> Result<MonteCarloRunDetail, CoreError> {
	let captured = run_monte_carlo_simulation(&MonteCarloParams {
		capture_run_detail: Some(simulation_index),
		..params.clone()
	})?;
	let simulation_count = captured.simulation_count;
	let rows = captured.run_detail.unwrap_or_default();
	let config = params.config;
	let allocations = if config
		.pots
		.iter()
		.any(|pot| !pot.investment_phases.is_empty())
	{
		rows.iter()
			.map(|row| {
				let age = config.current_age + row.year as f64 - 1.0;
				config
					.pots
					.iter()
					.map(|pot| {
						let investment = pot_investment_at_age(pot, config.current_age, age);
						YearAllocation {
							weights: investment.weights,
							mean: investment.mean,
						}
					})
					.collect()
			})
			.collect()
	} else {
		Vec::new()
	};
	Ok(MonteCarloRunDetail {
		simulation_index,
		simulation_count,
		start_age: config.current_age,
		rows,
		config,
		allocations,
	})
}

/// The card's headline: `Math.round(successRate * 1000) / 10`, a percent
/// to one decimal (`MonteCarloCard.tsx:61`).
pub fn success_percent(success_rate: f64) -> f64 {
	js_round(success_rate * 1000.0) / 10.0
}

/// The Monte Carlo card for its meta. A pot linked to an account starts at
/// that account's balance, or 0 when it's negative
/// (`useResolvedMonteCarloConfig.ts`). The card always deflates to today's
/// money and uses the default seed.
pub fn monte_carlo_card(
	budget: &BudgetData,
	meta: Option<&Json>,
) -> Result<MonteCarloCard, CoreError> {
	let params = card_params(budget, meta)?;
	let current_age = params.config.current_age;
	let result = run_monte_carlo_simulation(&params)?;
	let chart = result
		.percentile_bands
		.iter()
		.map(|band| MonteCarloChartPoint {
			year: band.year,
			age: current_age + band.year as f64,
			p5: band.p5,
			p10: band.p10,
			p25: band.p25,
			p30: band.p30,
			p50: band.p50,
			p70: band.p70,
			p75: band.p75,
			p90: band.p90,
		})
		.collect();
	Ok(MonteCarloCard {
		success_percent: success_percent(result.success_rate),
		start_age: current_age,
		end_age: current_age + result.horizon_years as f64,
		chart,
		result,
	})
}
