//! The Monte Carlo report page's year-by-year table for one run
//! (`MonteCarloRunDetailTable.tsx`), picked as the page's percentile picker
//! picks it (v34).

use std::sync::Arc;

use veritas_domain::{BudgetData, CoreError};
use veritas_reports::monte_carlo::{
	self as engine, FactorRule, FloorCeilingBound, Funding, PlanComparison, RuleAction,
	RuleExplanation, RunDetailRow, SpentVersusPlan, YearFigures,
};
use veritas_reports::{self as reports, Json, WidgetType};

use crate::FfiError;
use crate::blocking::{CancelToken as CancelHandle, run};
use crate::dashboards::MonteCarloPotChoice;
use crate::session::Session;

/// One run, year by year. Amounts are `f64` whole minor units in today's
/// money, as the card's figures are; they can be NaN or infinite where a
/// run's balance is.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct MonteCarloRun {
	/// 0-based; Actual shows "Run {index + 1} of {count}".
	pub simulation_index: u32,
	pub simulation_count: u32,
	pub start_age: f64,
	/// Every captured year. Years after the plan ran out have
	/// `afterDepletion` set; the table leaves them out, as Actual's does.
	pub years: Vec<MonteCarloYear>,
	/// The plan's pots, in the order of every per-pot list.
	pub pots: Vec<MonteCarloPotChoice>,
	/// Each one-off withdrawal's name as stored (blank for "One-off {n}"),
	/// in the order of `lumpSumAmounts`.
	pub lump_sum_names: Vec<String>,
	/// Each income stream's name as stored (blank for "Income {n}"), in the
	/// order of `incomeAmounts`.
	pub income_stream_names: Vec<String>,
	/// The plan has contributions, or a surplus pot: the Contributions
	/// columns show.
	pub has_contributions: bool,
	/// The rule's settings, which the year's working quotes.
	pub rule: MonteCarloRuleSettings,
	/// The last listed year ended with money left.
	pub survived: bool,
	/// The run's cost over the years the table lists.
	pub totals: MonteCarloRunTotals,
	/// v37: the run's cashflow chart (`monteCarloCashflowChart.ts`).
	pub cashflow: MonteCarloCashflow,
	/// v37: the run's pot balances chart, one point per captured year.
	pub pot_balances: Vec<MonteCarloPotBalancesPoint>,
}

/// v37. Which series a cashflow bar belongs to. `index` numbers its label
/// as Actual does: the pot's, stream's, contribution's or lump sum's place,
/// and a phase's place in the spending editor.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum MonteCarloSeriesKind {
	Pot,
	Income,
	Phase,
	Tax,
	Contribution,
	Surplus,
	LumpSum,
}

/// v37. A series slot, never wrapped and graphite past the sixth, or the
/// reports' negative colour, which tax takes.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum MonteCarloSeriesColor {
	Palette { index: u32 },
	Negative,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct MonteCarloSeries {
	pub kind: MonteCarloSeriesKind,
	pub index: u32,
	/// As stored; blank means the default label.
	pub name: String,
	pub color: MonteCarloSeriesColor,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum MonteCarloCashflowGroupKind {
	Withdrawals,
	Income,
	Tax,
	Spending,
	Contributions,
	Saved,
	LumpSums,
}

/// v37. A section of the cashflow tooltip.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct MonteCarloCashflowGroup {
	pub kind: MonteCarloCashflowGroupKind,
	/// Indexes into `inflow` then `outflow`.
	pub series: Vec<u32>,
	/// A single-series group shows only its heading row.
	pub list_members: bool,
}

/// v37. One year of the cashflow chart.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct MonteCarloCashflowPoint {
	pub year: u32,
	pub age: f64,
	/// Spending the plan still called for after it ran out, drawn dimmed.
	pub after_depletion: bool,
	/// Income that left the plan.
	pub unspent_income: f64,
	/// Per series, `inflow` then `outflow`: positive in, negative out.
	pub amounts: Vec<f64>,
	/// Per group, the sum of its series.
	pub group_totals: Vec<f64>,
}

/// v37. Money in above zero, money out below.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct MonteCarloCashflow {
	pub inflow: Vec<MonteCarloSeries>,
	pub outflow: Vec<MonteCarloSeries>,
	pub groups: Vec<MonteCarloCashflowGroup>,
	pub points: Vec<MonteCarloCashflowPoint>,
}

/// v37. One year of the pot balances chart: each pot's end balance, in pot
/// order, and their total.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct MonteCarloPotBalancesPoint {
	pub year: u32,
	pub age: f64,
	pub after_depletion: bool,
	pub balances: Vec<f64>,
	pub total: f64,
}

/// v37. The report page's results: every run worst outcome first, and the
/// depletion histogram.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct MonteCarloReport {
	pub simulation_count: u32,
	pub start_age: f64,
	/// Worst outcome first (`rankSimulationsWorstFirst`).
	pub runs: Vec<MonteCarloRunSummary>,
	/// One bar per simulated year, at the age of the year that couldn't be
	/// funded.
	pub histogram: Vec<MonteCarloDepletionBin>,
	pub failed_count: u32,
	pub survived_count: u32,
	pub earliest_depletion_age: Option<f64>,
	pub median_depletion_age: Option<f64>,
	pub latest_depletion_age: Option<f64>,
	/// The main chart's bands, one point per year from the start.
	pub fan: Vec<MonteCarloFanPoint>,
	/// Each single-line view of the main chart, one value per `fan` point.
	pub fan_lines: Vec<MonteCarloFanLine>,
	/// Which explanation "How does this simulation work?" gives.
	pub return_model: MonteCarloReturnModel,
	/// The historical returns' first and last years, which it names.
	pub history_first_year: u16,
	pub history_last_year: u16,
}

/// v37. One year of the main chart, at `startAge + year`.
#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct MonteCarloFanPoint {
	pub year: u32,
	pub age: f64,
	pub p10: f64,
	pub p25: f64,
	pub p50: f64,
	pub p75: f64,
	pub p90: f64,
}

/// v37. The main chart's views (`MonteCarloGraphView`) drawn as one line.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum MonteCarloFanView {
	SingleWorst,
	WorstCase,
	Pessimistic,
	Median,
	Optimistic,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct MonteCarloFanLine {
	pub view: MonteCarloFanView,
	pub values: Vec<f64>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum MonteCarloReturnModel {
	Normal,
	HistoricalBootstrap,
	HistoricalBlockBootstrap,
	HistoricalSequence,
}

/// v37. One row of the runs list.
#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct MonteCarloRunSummary {
	/// 0-based, for `monteCarloRunAt`.
	pub simulation_index: u32,
	/// The age of the year that couldn't be funded; `nil` for a run that lasted.
	pub depletion_age: Option<f64>,
	/// Rounded to whole minor units, as the list shows it.
	pub ending_balance: f64,
	pub total_withdrawn: f64,
}

#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct MonteCarloDepletionBin {
	pub age: f64,
	pub count: u32,
}

fn series(series: &engine::CashflowSeries) -> MonteCarloSeries {
	MonteCarloSeries {
		kind: match series.kind {
			engine::CashflowSeriesKind::Pot => MonteCarloSeriesKind::Pot,
			engine::CashflowSeriesKind::Income => MonteCarloSeriesKind::Income,
			engine::CashflowSeriesKind::Phase => MonteCarloSeriesKind::Phase,
			engine::CashflowSeriesKind::Tax => MonteCarloSeriesKind::Tax,
			engine::CashflowSeriesKind::Contribution => MonteCarloSeriesKind::Contribution,
			engine::CashflowSeriesKind::Surplus => MonteCarloSeriesKind::Surplus,
			engine::CashflowSeriesKind::LumpSum => MonteCarloSeriesKind::LumpSum,
		},
		index: count(series.index),
		name: series.name.clone(),
		color: match series.color {
			engine::SeriesColor::Palette(index) => MonteCarloSeriesColor::Palette {
				index: count(index),
			},
			engine::SeriesColor::Negative => MonteCarloSeriesColor::Negative,
		},
	}
}

fn count(value: usize) -> u32 {
	u32::try_from(value).unwrap_or(u32::MAX)
}

fn cashflow(chart: engine::CashflowChart) -> MonteCarloCashflow {
	MonteCarloCashflow {
		inflow: chart.inflow.iter().map(series).collect(),
		outflow: chart.outflow.iter().map(series).collect(),
		groups: chart
			.groups
			.into_iter()
			.map(|group| MonteCarloCashflowGroup {
				kind: match group.kind {
					engine::CashflowGroupKind::Withdrawals => {
						MonteCarloCashflowGroupKind::Withdrawals
					}
					engine::CashflowGroupKind::Income => MonteCarloCashflowGroupKind::Income,
					engine::CashflowGroupKind::Tax => MonteCarloCashflowGroupKind::Tax,
					engine::CashflowGroupKind::Spending => MonteCarloCashflowGroupKind::Spending,
					engine::CashflowGroupKind::Contributions => {
						MonteCarloCashflowGroupKind::Contributions
					}
					engine::CashflowGroupKind::Saved => MonteCarloCashflowGroupKind::Saved,
					engine::CashflowGroupKind::LumpSums => MonteCarloCashflowGroupKind::LumpSums,
				},
				series: group.series.into_iter().map(count).collect(),
				list_members: group.list_members,
			})
			.collect(),
		points: chart
			.points
			.into_iter()
			.map(|point| MonteCarloCashflowPoint {
				year: count(point.year),
				age: point.age,
				after_depletion: point.after_depletion,
				unspent_income: point.unspent_income,
				amounts: point.amounts,
				group_totals: point.group_totals,
			})
			.collect(),
	}
}

/// Summed over the years the table lists (`MonteCarloRunDetailTable.tsx:172-185`).
#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct MonteCarloRunTotals {
	/// Regular and one-off withdrawals together.
	pub withdrawn: f64,
	pub tax: f64,
	pub fees: f64,
	pub income: f64,
	pub income_tax: f64,
	pub lump_sums: f64,
}

/// How the year's spending was paid for, one case per story
/// (`monteCarloYearStory.ts:266-328`).
#[derive(Debug, Clone, Copy, PartialEq, uniffi::Enum)]
pub enum MonteCarloFunding {
	/// The plan couldn't fund the year; `locked` stayed in pots not yet
	/// accessible.
	Short {
		spent: f64,
		planned: f64,
		locked: Option<f64>,
	},
	FromPots {
		spent: f64,
	},
	IncomeCoveredAll {
		spent: f64,
	},
	IncomeToContributions {
		net_income: f64,
		spent: f64,
	},
	/// `toContributions` is the income paid into pots, when any was.
	Split {
		from_income: f64,
		to_contributions: Option<f64>,
		spent: f64,
	},
}

/// The year's one-off withdrawals: the nets asked for, the gross less its
/// tax that came out, and whether that fell short.
#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct MonteCarloLumpSumOutcome {
	pub requested: f64,
	pub received: f64,
	pub short: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, uniffi::Enum)]
pub enum MonteCarloSpentVersusPlan {
	AsPlanned,
	Short { by: f64 },
	Over { by: f64 },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum MonteCarloPlanComparison {
	Below,
	Above,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct MonteCarloRuleSettings {
	pub prosperity_trigger_pct: f64,
	pub prosperity_increase_pct: f64,
	pub preservation_trigger_pct: f64,
	pub preservation_cut_pct: f64,
	pub balance_threshold_multiple: f64,
	pub consecutive_years: f64,
	pub ratchet_increase_pct: f64,
	pub floor_pct: f64,
	pub ceiling_pct: f64,
	pub upper_rate_threshold: f64,
	pub upper_cut_pct: f64,
	pub lower_rate_threshold: f64,
	pub lower_increase_pct: f64,
}

/// One simulated year (`MonteCarloRunDetailRow`). The balance chain is
/// `startBalance + contributions + surplusSaved − withdrawal −
/// lumpSumWithdrawal + growth − feesPaid = endBalance`.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct MonteCarloYear {
	/// 1-based; the age is `startAge + year − 1`.
	pub year: u32,
	pub start_balance: f64,
	pub withdrawal: f64,
	pub planned_spending: f64,
	pub spent: f64,
	pub growth: f64,
	pub end_balance: f64,
	pub pot_balances: Vec<f64>,
	pub pot_start_balances: Vec<f64>,
	/// `nil` with inflation off, and after the plan ran out.
	pub inflation: Option<f64>,
	pub income: f64,
	pub income_amounts: Vec<f64>,
	pub income_tax: f64,
	pub unspent_income: f64,
	pub surplus_saved: f64,
	pub contributions: f64,
	pub pot_contributions: Vec<f64>,
	pub contribution_amounts: Vec<f64>,
	pub pot_withdrawals: Vec<f64>,
	pub pot_taxes: Vec<f64>,
	pub pot_taxables: Vec<f64>,
	pub tax_paid: f64,
	/// The gross taken for the year's one-off withdrawals, on top of
	/// `withdrawal`.
	pub lump_sum_withdrawal: f64,
	pub lump_sum_tax: f64,
	/// The net each one-off withdrawal asked for; on a failure year what
	/// was asked, not what was delivered.
	pub lump_sum_amounts: Vec<f64>,
	pub pot_lump_sums: Vec<f64>,
	pub fees_paid: f64,
	pub pot_fees: Vec<f64>,
	/// `nil` for a pot that held nothing.
	pub pot_returns: Vec<Option<f64>>,
	pub rule_explanation: Option<MonteCarloRuleExplanation>,
	pub minimum_applied: bool,
	/// Money still locked in pots in the year the plan failed.
	pub inaccessible_balance: Option<f64>,
	pub after_depletion: bool,
	/// What each pot was invested in that year, when some pot has
	/// investment phases (the only time Actual shows the column); empty
	/// otherwise.
	pub allocations: Vec<MonteCarloAllocation>,
	/// The year the run failed; the table shows no growth for it.
	pub is_failure: bool,
	/// Growth over what stayed invested after the year's money moved; `nil`
	/// on the failure year or when nothing stayed invested.
	pub growth_rate: Option<f64>,
	pub funding: MonteCarloFunding,
	/// `nil` when no one-off withdrawal fell in this year.
	pub lump_sum_outcome: Option<MonteCarloLumpSumOutcome>,
	pub spent_versus_plan: MonteCarloSpentVersusPlan,
	/// Income less its tax.
	pub net_income: f64,
	/// The regular withdrawal less its tax.
	pub net_withdrawal: f64,
	/// The Contributions column: contributions plus income saved into the
	/// surplus pot.
	pub contributed: f64,
	/// Each pot's Contributed cell, in pot order, the year's saving folded
	/// into the surplus pot's.
	pub pot_contributed: Vec<f64>,
}

/// A pot's mix in one year, or `nil` weights with the return a mix-less
/// pot draws around.
#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct MonteCarloAllocation {
	pub weights: Option<MonteCarloWeights>,
	pub mean: f64,
}

#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct MonteCarloWeights {
	pub stocks: f64,
	pub bonds: f64,
	pub cash: f64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum MonteCarloBound {
	Floor,
	Ceiling,
	Rate,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum MonteCarloFactorRule {
	Guardrails,
	Ratcheting,
	Boundaries,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum MonteCarloRuleAction {
	Cut,
	Raise,
	None,
}

/// How the withdrawal rule set the year's amount
/// (`MonteCarloRuleExplanation`).
#[derive(Debug, Clone, PartialEq, uniffi::Enum)]
pub enum MonteCarloRuleExplanation {
	/// Floor & ceiling's first spending year, which sets its rate.
	Anchor { rate: f64 },
	FloorCeiling {
		rate: f64,
		unclamped: f64,
		floor: f64,
		ceiling: f64,
		applied: MonteCarloBound,
	},
	Factor {
		rule: MonteCarloFactorRule,
		factor: f64,
		previous_factor: f64,
		planned: f64,
		adjusted: f64,
		action: MonteCarloRuleAction,
		current_rate: Option<f64>,
		reference_rate: Option<f64>,
		ratchet_streak: Option<u32>,
		/// Last year's adjusted level, `round(planned × previousFactor)`,
		/// which a change moves spending from.
		from: f64,
		/// Where the result sits against the plan when earlier years had
		/// changed it.
		versus_plan: Option<MonteCarloPlanComparison>,
	},
}

fn explanation(explanation: RuleExplanation) -> MonteCarloRuleExplanation {
	let figures = engine::rule_figures(&explanation);
	match explanation {
		RuleExplanation::Anchor { rate } => MonteCarloRuleExplanation::Anchor { rate },
		RuleExplanation::FloorCeiling {
			rate,
			unclamped,
			floor,
			ceiling,
			applied,
		} => MonteCarloRuleExplanation::FloorCeiling {
			rate,
			unclamped,
			floor,
			ceiling,
			applied: match applied {
				FloorCeilingBound::Floor => MonteCarloBound::Floor,
				FloorCeilingBound::Ceiling => MonteCarloBound::Ceiling,
				FloorCeilingBound::Rate => MonteCarloBound::Rate,
			},
		},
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
		} => MonteCarloRuleExplanation::Factor {
			rule: match rule {
				FactorRule::Guardrails => MonteCarloFactorRule::Guardrails,
				FactorRule::Ratcheting => MonteCarloFactorRule::Ratcheting,
				FactorRule::Boundaries => MonteCarloFactorRule::Boundaries,
			},
			factor,
			previous_factor,
			planned,
			adjusted,
			action: match action {
				RuleAction::Cut => MonteCarloRuleAction::Cut,
				RuleAction::Raise => MonteCarloRuleAction::Raise,
				RuleAction::None => MonteCarloRuleAction::None,
			},
			current_rate,
			reference_rate,
			ratchet_streak,
			from: figures.map_or(planned, |figures| figures.from),
			versus_plan: figures
				.and_then(|figures| figures.versus_plan)
				.map(|comparison| match comparison {
					PlanComparison::Below => MonteCarloPlanComparison::Below,
					PlanComparison::Above => MonteCarloPlanComparison::Above,
				}),
		},
	}
}

fn funding(funding: Funding) -> MonteCarloFunding {
	match funding {
		Funding::Short {
			spent,
			planned,
			locked,
		} => MonteCarloFunding::Short {
			spent,
			planned,
			locked,
		},
		Funding::FromPots { spent } => MonteCarloFunding::FromPots { spent },
		Funding::IncomeCoveredAll { spent } => MonteCarloFunding::IncomeCoveredAll { spent },
		Funding::IncomeToContributions { net_income, spent } => {
			MonteCarloFunding::IncomeToContributions { net_income, spent }
		}
		Funding::Split {
			from_income,
			to_contributions,
			spent,
		} => MonteCarloFunding::Split {
			from_income,
			to_contributions,
			spent,
		},
	}
}

fn year(
	row: RunDetailRow,
	allocations: Vec<engine::YearAllocation>,
	figures: YearFigures,
) -> MonteCarloYear {
	MonteCarloYear {
		is_failure: figures.is_failure,
		growth_rate: figures.growth_rate,
		funding: funding(figures.funding),
		lump_sum_outcome: figures
			.lump_sum_outcome
			.map(|outcome| MonteCarloLumpSumOutcome {
				requested: outcome.requested,
				received: outcome.received,
				short: outcome.short,
			}),
		spent_versus_plan: match figures.spent_versus_plan {
			SpentVersusPlan::AsPlanned => MonteCarloSpentVersusPlan::AsPlanned,
			SpentVersusPlan::Short { by } => MonteCarloSpentVersusPlan::Short { by },
			SpentVersusPlan::Over { by } => MonteCarloSpentVersusPlan::Over { by },
		},
		net_income: figures.net_income,
		net_withdrawal: figures.net_withdrawal,
		contributed: figures.contributed,
		pot_contributed: figures.pot_contributed,
		year: u32::try_from(row.year).unwrap_or(u32::MAX),
		start_balance: row.start_balance,
		withdrawal: row.withdrawal,
		planned_spending: row.planned_spending,
		spent: row.spent,
		growth: row.growth,
		end_balance: row.end_balance,
		pot_balances: row.pot_balances,
		pot_start_balances: row.pot_start_balances,
		inflation: row.inflation,
		income: row.income,
		income_amounts: row.income_amounts,
		income_tax: row.income_tax,
		unspent_income: row.unspent_income,
		surplus_saved: row.surplus_saved,
		contributions: row.contributions,
		pot_contributions: row.pot_contributions,
		contribution_amounts: row.contribution_amounts,
		pot_withdrawals: row.pot_withdrawals,
		pot_taxes: row.pot_taxes,
		pot_taxables: row.pot_taxables,
		tax_paid: row.tax_paid,
		lump_sum_withdrawal: row.lump_sum_withdrawal,
		lump_sum_tax: row.lump_sum_tax,
		lump_sum_amounts: row.lump_sum_amounts,
		pot_lump_sums: row.pot_lump_sums,
		fees_paid: row.fees_paid,
		pot_fees: row.pot_fees,
		pot_returns: row.pot_returns,
		rule_explanation: row.rule_explanation.map(explanation),
		minimum_applied: row.minimum_applied,
		inaccessible_balance: row.inaccessible_balance,
		after_depletion: row.after_depletion,
		allocations: allocations
			.into_iter()
			.map(|allocation| MonteCarloAllocation {
				weights: allocation.weights.map(|weights| MonteCarloWeights {
					stocks: weights.stocks,
					bonds: weights.bonds,
					cash: weights.cash,
				}),
				mean: allocation.mean,
			})
			.collect(),
	}
}

/// Which run to open: by the page's percentile picker, or the runs list's row.
pub(crate) enum RunPick {
	Percentile(f64),
	Index(usize),
}

fn monte_carlo_meta(budget: &BudgetData, widget_id: &str) -> Result<Option<Json>, CoreError> {
	let widget = reports::live_widget(budget, widget_id)?;
	if widget.kind.as_deref().and_then(WidgetType::parse) != Some(WidgetType::MonteCarlo) {
		return Err(CoreError::Invalid(
			"Only a Monte Carlo card has runs.".to_owned(),
		));
	}
	reports::parse_meta(widget.meta.as_deref())
}

pub(crate) fn monte_carlo_report(
	budget: &BudgetData,
	widget_id: &str,
) -> Result<MonteCarloReport, CoreError> {
	let meta = monte_carlo_meta(budget, widget_id)?;
	let report = engine::monte_carlo_report(budget, meta.as_ref())?;
	let summary = engine::depletion_summary(&report);
	let fan = engine::fan_chart(&report);
	let (history_first_year, history_last_year) = engine::history_span();
	let return_model = match engine::monte_carlo_config_from_meta(meta.as_ref())?.return_model {
		engine::ReturnModel::Normal => MonteCarloReturnModel::Normal,
		engine::ReturnModel::HistoricalBootstrap => MonteCarloReturnModel::HistoricalBootstrap,
		engine::ReturnModel::HistoricalBlockBootstrap => {
			MonteCarloReturnModel::HistoricalBlockBootstrap
		}
		engine::ReturnModel::HistoricalSequence => MonteCarloReturnModel::HistoricalSequence,
	};
	let result = &report.result;
	Ok(MonteCarloReport {
		simulation_count: count(result.simulation_count),
		start_age: report.start_age,
		runs: engine::run_summaries(&report)
			.into_iter()
			.map(|run| MonteCarloRunSummary {
				simulation_index: count(run.simulation_index),
				depletion_age: run.depletion_age,
				ending_balance: run.ending_balance,
				total_withdrawn: run.total_withdrawn,
			})
			.collect(),
		histogram: summary
			.bins
			.iter()
			.map(|&(age, count)| MonteCarloDepletionBin { age, count })
			.collect(),
		failed_count: summary.failed,
		survived_count: summary.survived,
		earliest_depletion_age: summary.earliest_age,
		median_depletion_age: summary.median_age,
		latest_depletion_age: summary.latest_age,
		fan: fan
			.points
			.iter()
			.map(|point| MonteCarloFanPoint {
				year: count(point.year),
				age: point.age,
				p10: point.p10,
				p25: point.p25,
				p50: point.p50,
				p75: point.p75,
				p90: point.p90,
			})
			.collect(),
		fan_lines: fan
			.lines
			.into_iter()
			.map(|(view, values)| MonteCarloFanLine {
				view: match view {
					engine::FanView::SingleWorst => MonteCarloFanView::SingleWorst,
					engine::FanView::WorstCase => MonteCarloFanView::WorstCase,
					engine::FanView::Pessimistic => MonteCarloFanView::Pessimistic,
					engine::FanView::Median => MonteCarloFanView::Median,
					engine::FanView::Optimistic => MonteCarloFanView::Optimistic,
				},
				values,
			})
			.collect(),
		return_model,
		history_first_year,
		history_last_year,
	})
}

pub(crate) fn monte_carlo_run(
	budget: &BudgetData,
	widget_id: &str,
	pick: RunPick,
) -> Result<MonteCarloRun, CoreError> {
	let meta = monte_carlo_meta(budget, widget_id)?;
	let detail = match pick {
		RunPick::Percentile(percentile) => {
			engine::monte_carlo_run_detail(budget, meta.as_ref(), percentile)?
		}
		RunPick::Index(index) => engine::monte_carlo_run_detail_at(budget, meta.as_ref(), index)?,
	};
	let config = detail.config;
	let chart = cashflow(engine::cashflow_chart(&config, &detail.rows));
	let pot_balances = engine::pot_balances(&config, &detail.rows)
		.into_iter()
		.map(|point| MonteCarloPotBalancesPoint {
			year: count(point.year),
			age: point.age,
			after_depletion: point.after_depletion,
			balances: point.balances,
			total: point.total,
		})
		.collect();
	let surplus: Vec<bool> = config.pots.iter().map(|pot| pot.is_surplus).collect();
	let figures = engine::run_figures(&detail.rows, &surplus);
	let mut allocations = detail.allocations.into_iter();
	let years = detail
		.rows
		.into_iter()
		.zip(figures.years)
		.map(|(row, figures)| year(row, allocations.next().unwrap_or_default(), figures))
		.collect();
	let totals = figures.totals;
	let rule = &config.withdrawal_rule;
	Ok(MonteCarloRun {
		simulation_index: u32::try_from(detail.simulation_index).unwrap_or(u32::MAX),
		simulation_count: u32::try_from(detail.simulation_count).unwrap_or(u32::MAX),
		start_age: detail.start_age,
		years,
		has_contributions: !config.contributions.is_empty()
			|| config.pots.iter().any(|pot| pot.is_surplus),
		pots: config
			.pots
			.iter()
			.map(|pot| MonteCarloPotChoice {
				id: pot.id.clone(),
				name: pot.name.clone(),
				is_surplus: pot.is_surplus,
				access_age: pot.access_age,
			})
			.collect(),
		lump_sum_names: config.lump_sums.iter().map(|it| it.name.clone()).collect(),
		income_stream_names: config
			.income_streams
			.iter()
			.map(|it| it.name.clone())
			.collect(),
		survived: figures.survived,
		cashflow: chart,
		pot_balances,
		totals: MonteCarloRunTotals {
			withdrawn: totals.withdrawn,
			tax: totals.tax,
			fees: totals.fees,
			income: totals.income,
			income_tax: totals.income_tax,
			lump_sums: totals.lump_sums,
		},
		rule: MonteCarloRuleSettings {
			prosperity_trigger_pct: rule.prosperity_trigger_pct,
			prosperity_increase_pct: rule.prosperity_increase_pct,
			preservation_trigger_pct: rule.preservation_trigger_pct,
			preservation_cut_pct: rule.preservation_cut_pct,
			balance_threshold_multiple: rule.balance_threshold_multiple,
			consecutive_years: rule.consecutive_years,
			ratchet_increase_pct: rule.ratchet_increase_pct,
			floor_pct: rule.floor_pct,
			ceiling_pct: rule.ceiling_pct,
			upper_rate_threshold: rule.upper_rate_threshold,
			upper_cut_pct: rule.upper_cut_pct,
			lower_rate_threshold: rule.lower_rate_threshold,
			lower_increase_pct: rule.lower_increase_pct,
		},
	})
}

/// v38. The 0-based position of `percentile` (0 the worst run, 1 the best)
/// in a worst-first list of `run_count` runs, rounded as Actual's report page
/// rounds it, for the runs list's "Jump to". `0` for an empty list.
#[uniffi::export]
pub fn monte_carlo_run_rank(run_count: u32, percentile: f64) -> u32 {
	let rank = engine::percentile_rank(run_count as usize, percentile.clamp(0.0, 1.0));
	u32::try_from(rank).unwrap_or(u32::MAX)
}

#[uniffi::export]
impl Session {
	/// v34. The Monte Carlo card's run at `percentile` of the worst-first
	/// ranking (0 the worst run, 0.5 the median, 1 the best), year by year,
	/// as Actual's report page shows it. A percentile outside 0 to 1, or a
	/// widget that isn't a Monte Carlo card, is `Invalid`.
	pub async fn monte_carlo_run(
		&self,
		widget_id: String,
		percentile: f64,
		cancel: Arc<CancelHandle>,
	) -> Result<MonteCarloRun, FfiError> {
		let core = self.core.clone();
		run(&cancel, move |cancel| {
			if cancel.is_cancelled() {
				return Err(FfiError::Cancelled);
			}
			core.call(|session| {
				monte_carlo_run(session.data()?, &widget_id, RunPick::Percentile(percentile))
			})
		})
		.await
	}

	/// v37. The run the runs list opens, by its 0-based `simulationIndex`,
	/// year by year. An index past the last run is `Invalid`.
	pub async fn monte_carlo_run_at(
		&self,
		widget_id: String,
		simulation_index: u32,
		cancel: Arc<CancelHandle>,
	) -> Result<MonteCarloRun, FfiError> {
		let core = self.core.clone();
		run(&cancel, move |cancel| {
			if cancel.is_cancelled() {
				return Err(FfiError::Cancelled);
			}
			core.call(|session| {
				monte_carlo_run(
					session.data()?,
					&widget_id,
					RunPick::Index(simulation_index as usize),
				)
			})
		})
		.await
	}

	/// v37. The report page's runs list, worst outcome first, and its
	/// depletion histogram, for a Monte Carlo card.
	pub async fn monte_carlo_report(
		&self,
		widget_id: String,
		cancel: Arc<CancelHandle>,
	) -> Result<MonteCarloReport, FfiError> {
		let core = self.core.clone();
		run(&cancel, move |cancel| {
			if cancel.is_cancelled() {
				return Err(FfiError::Cancelled);
			}
			core.call(|session| monte_carlo_report(session.data()?, &widget_id))
		})
		.await
	}
}

#[cfg(test)]
mod run_rank_tests {
	use super::monte_carlo_run_rank;

	#[test]
	fn no_runs_ranks_zero() {
		assert_eq!(monte_carlo_run_rank(0, 0.5), 0);
		assert_eq!(monte_carlo_run_rank(0, 1.0), 0);
	}

	#[test]
	fn a_percentile_outside_zero_to_one_is_held_to_it() {
		assert_eq!(monte_carlo_run_rank(101, -0.5), 0);
		assert_eq!(monte_carlo_run_rank(101, 1.5), 100);
		assert_eq!(monte_carlo_run_rank(101, f64::INFINITY), 100);
		assert_eq!(monte_carlo_run_rank(101, f64::NEG_INFINITY), 0);
	}

	#[test]
	fn a_nan_percentile_ranks_zero() {
		assert_eq!(monte_carlo_run_rank(101, f64::NAN), 0);
	}

	#[test]
	fn ties_round_half_up_as_math_round_does() {
		assert_eq!(monte_carlo_run_rank(4, 0.5), 2);
		assert_eq!(monte_carlo_run_rank(2, 0.5), 1);
		assert_eq!(monte_carlo_run_rank(6, 0.5), 3);
		assert_eq!(monte_carlo_run_rank(101, 0.5), 50);
	}
}
