//! The report page's cashflow chart for one run
//! (`graphs/util/monteCarloCashflowChart.ts`): money in above zero, money
//! out below, one stacked series per pot, income stream, spending phase,
//! contribution and one-off withdrawal.

use super::config::{MonteCarloConfig, MonteCarloSpendingPhase};
use super::detail::RunDetailRow;
use super::js::stable_sort;

/// Veritas's coloured series slots (design/tokens.md, Chart palette). Past
/// them a series is graphite, so a colour never comes round again as Actual's
/// nine-step `getColorScale('qualitative')` does.
const SLOTS: usize = 6;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CashflowSeriesKind {
	Pot,
	Income,
	Phase,
	Tax,
	Contribution,
	Surplus,
	LumpSum,
}

/// A series' colour: a series slot, or the reports' negative colour, which
/// tax takes. Money in takes the slots in order and money out takes them from
/// the last, as Actual's scale does, and a place past the slots is graphite.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SeriesColor {
	Palette(usize),
	Negative,
}

/// One stacked series. `index` numbers it as Actual's label does: the
/// pot's place, the stream's, contribution's or lump sum's in the settings,
/// and for a phase its place in the spending editor (0 for the stand-in
/// phase of a plan without any).
#[derive(Clone, Debug, PartialEq)]
pub struct CashflowSeries {
	pub kind: CashflowSeriesKind,
	pub index: usize,
	/// As stored; blank means the default label.
	pub name: String,
	pub color: SeriesColor,
}

#[derive(Clone, Debug, PartialEq)]
pub struct CashflowPoint {
	pub year: usize,
	pub age: f64,
	pub after_depletion: bool,
	/// Income that left the plan; 0 when a surplus pot saved it.
	pub unspent_income: f64,
	/// One amount per series, inflows then outflows: positive in, negative out.
	pub amounts: Vec<f64>,
	/// One total per tooltip group, the sum of its series that year.
	pub group_totals: Vec<f64>,
}

/// A headed section of the chart's tooltip (`MonteCarloCashflowTooltipGroup`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CashflowGroupKind {
	Withdrawals,
	Income,
	Tax,
	Spending,
	Contributions,
	Saved,
	LumpSums,
}

#[derive(Clone, Debug, PartialEq)]
pub struct CashflowGroup {
	pub kind: CashflowGroupKind,
	/// Indexes into inflows then outflows.
	pub series: Vec<usize>,
	/// A single-series group (tax, saved) shows only its heading row.
	pub list_members: bool,
}

/// One year of the pot balances chart (`monteCarloPotBalancesChart.ts`):
/// each pot's end-of-year balance, stacked to the plan's total.
#[derive(Clone, Debug, PartialEq)]
pub struct PotBalancesPoint {
	pub year: usize,
	pub age: f64,
	pub after_depletion: bool,
	/// In pot order.
	pub balances: Vec<f64>,
	pub total: f64,
}

/// `buildMonteCarloPotBalancesChart`: every pot every year, zero after the
/// plan ran out.
pub fn pot_balances(config: &MonteCarloConfig, rows: &[RunDetailRow]) -> Vec<PotBalancesPoint> {
	rows.iter()
		.map(|row| {
			let balances: Vec<f64> = (0..config.pots.len())
				.map(|pot| at(&row.pot_balances, pot))
				.collect();
			PotBalancesPoint {
				year: row.year,
				age: config.current_age + row.year as f64 - 1.0,
				after_depletion: row.after_depletion,
				total: balances.iter().fold(0.0, |sum, balance| sum + balance),
				balances,
			}
		})
		.collect()
}

#[derive(Clone, Debug, PartialEq)]
pub struct CashflowChart {
	/// Pot withdrawals (regular and one-off), then income streams.
	pub inflow: Vec<CashflowSeries>,
	/// Planned spending by phase, tax, contributions, money saved, then
	/// one-off withdrawals.
	pub outflow: Vec<CashflowSeries>,
	/// The tooltip's sections: withdrawals, income, tax, spending,
	/// contributions, saved and one-offs, each only when it has series.
	pub groups: Vec<CashflowGroup>,
	pub points: Vec<CashflowPoint>,
}

fn inflow_color(index: usize) -> SeriesColor {
	SeriesColor::Palette(index)
}

fn outflow_color(index: usize) -> SeriesColor {
	let place = if index < SLOTS {
		SLOTS - 1 - index
	} else {
		index
	};
	SeriesColor::Palette(place)
}

fn at(list: &[f64], index: usize) -> f64 {
	list.get(index).copied().unwrap_or(0.0)
}

/// Money out stacks below zero, and nothing moving is a plain 0.
fn out(amount: f64) -> f64 {
	if amount > 0.0 { -amount } else { 0.0 }
}

/// `resolveSpendingPhases`: by start age, a phase without one first, with
/// the stand-in phase when there are none. Each phase keeps its place in
/// the settings, `None` for the stand-in.
fn resolve_phases(phases: &[MonteCarloSpendingPhase]) -> Vec<(Option<usize>, Option<f64>, String)> {
	let mut resolved: Vec<(Option<usize>, Option<f64>, String)> = phases
		.iter()
		.enumerate()
		.map(|(index, phase)| (Some(index), phase.from_age, phase.name.clone()))
		.collect();
	stable_sort(&mut resolved, |a, b| {
		a.1.unwrap_or(f64::NEG_INFINITY) - b.1.unwrap_or(f64::NEG_INFINITY)
	});
	if resolved.is_empty() {
		resolved.push((None, None, String::new()));
	}
	resolved
}

/// `getActiveSpendingPhase`: the last phase started by `age`, else the first.
fn active_phase(phases: &[(Option<usize>, Option<f64>, String)], age: f64) -> usize {
	let mut active = 0;
	for (index, phase) in phases.iter().enumerate() {
		if phase.1.is_none_or(|from| from <= age) {
			active = index;
		} else {
			break;
		}
	}
	active
}

/// `buildMonteCarloCashflowChart` over a captured run's rows, after-depletion
/// years included. Spending and one-offs show what the plan called for, so a
/// shortfall year's inflows fall visibly short of its outflows. Fees stay out.
pub fn cashflow_chart(config: &MonteCarloConfig, rows: &[RunDetailRow]) -> CashflowChart {
	let pots = &config.pots;
	let phases = resolve_phases(&config.spending_phases);
	let has_tax = rows
		.iter()
		.any(|row| row.tax_paid != 0.0 || row.income_tax != 0.0 || row.lump_sum_tax != 0.0);
	let pays = |amounts: fn(&RunDetailRow) -> &Vec<f64>, index: usize| {
		rows.iter().any(|row| at(amounts(row), index) != 0.0)
	};

	let mut inflow: Vec<CashflowSeries> = pots
		.iter()
		.enumerate()
		.map(|(index, pot)| CashflowSeries {
			kind: CashflowSeriesKind::Pot,
			index,
			name: pot.name.clone(),
			color: inflow_color(index),
		})
		.collect();
	for (index, stream) in config.income_streams.iter().enumerate() {
		if pays(|row| &row.income_amounts, index) {
			inflow.push(CashflowSeries {
				kind: CashflowSeriesKind::Income,
				index,
				name: stream.name.clone(),
				color: inflow_color(pots.len() + index),
			});
		}
	}

	let mut outflow: Vec<CashflowSeries> = phases
		.iter()
		.enumerate()
		.map(|(index, (configured, _, name))| CashflowSeries {
			kind: CashflowSeriesKind::Phase,
			index: configured.unwrap_or(0),
			name: name.clone(),
			color: outflow_color(index),
		})
		.collect();
	if has_tax {
		outflow.push(CashflowSeries {
			kind: CashflowSeriesKind::Tax,
			index: 0,
			name: String::new(),
			color: SeriesColor::Negative,
		});
	}
	for (index, contribution) in config.contributions.iter().enumerate() {
		if pays(|row| &row.contribution_amounts, index) {
			outflow.push(CashflowSeries {
				kind: CashflowSeriesKind::Contribution,
				index,
				name: contribution.name.clone(),
				color: outflow_color(phases.len() + index),
			});
		}
	}
	if rows.iter().any(|row| row.surplus_saved > 0.0) {
		outflow.push(CashflowSeries {
			kind: CashflowSeriesKind::Surplus,
			index: 0,
			name: String::new(),
			color: outflow_color(phases.len() + config.contributions.len()),
		});
	}
	for (index, lump_sum) in config.lump_sums.iter().enumerate() {
		if pays(|row| &row.lump_sum_amounts, index) {
			outflow.push(CashflowSeries {
				kind: CashflowSeriesKind::LumpSum,
				index,
				name: lump_sum.name.clone(),
				color: outflow_color(phases.len() + config.contributions.len() + 1 + index),
			});
		}
	}

	let all: Vec<&CashflowSeries> = inflow.iter().chain(&outflow).collect();
	let of_kind = |kind: CashflowSeriesKind| -> Vec<usize> {
		all.iter()
			.enumerate()
			.filter(|(_, series)| series.kind == kind)
			.map(|(index, _)| index)
			.collect()
	};
	let groups: Vec<CashflowGroup> = [
		(
			CashflowGroupKind::Withdrawals,
			CashflowSeriesKind::Pot,
			true,
		),
		(CashflowGroupKind::Income, CashflowSeriesKind::Income, true),
		(CashflowGroupKind::Tax, CashflowSeriesKind::Tax, false),
		(CashflowGroupKind::Spending, CashflowSeriesKind::Phase, true),
		(
			CashflowGroupKind::Contributions,
			CashflowSeriesKind::Contribution,
			true,
		),
		(CashflowGroupKind::Saved, CashflowSeriesKind::Surplus, false),
		(
			CashflowGroupKind::LumpSums,
			CashflowSeriesKind::LumpSum,
			true,
		),
	]
	.into_iter()
	.filter_map(|(kind, series_kind, list_members)| {
		let series = of_kind(series_kind);
		// Withdrawals and spending always show; the rest only with series.
		let always = matches!(
			kind,
			CashflowGroupKind::Withdrawals | CashflowGroupKind::Spending
		);
		(always || !series.is_empty()).then_some(CashflowGroup {
			kind,
			series,
			list_members,
		})
	})
	.collect();

	let points = rows
		.iter()
		.map(|row| {
			let age = config.current_age + row.year as f64 - 1.0;
			let active = active_phase(&phases, age);
			let mut phase_position = 0;
			let amounts = inflow
				.iter()
				.chain(&outflow)
				.map(|series| match series.kind {
					CashflowSeriesKind::Pot => {
						at(&row.pot_withdrawals, series.index)
							+ at(&row.pot_lump_sums, series.index)
					}
					CashflowSeriesKind::Income => at(&row.income_amounts, series.index),
					CashflowSeriesKind::Phase => {
						let position = phase_position;
						phase_position += 1;
						if position == active {
							-row.planned_spending
						} else {
							0.0
						}
					}
					CashflowSeriesKind::Tax => {
						out(row.tax_paid + row.income_tax + row.lump_sum_tax)
					}
					CashflowSeriesKind::Contribution => {
						out(at(&row.contribution_amounts, series.index))
					}
					CashflowSeriesKind::Surplus => out(row.surplus_saved),
					CashflowSeriesKind::LumpSum => out(at(&row.lump_sum_amounts, series.index)),
				})
				.collect::<Vec<f64>>();
			let group_totals = groups
				.iter()
				.map(|group| {
					group
						.series
						.iter()
						.fold(0.0, |sum, index| sum + amounts[*index])
				})
				.collect();
			CashflowPoint {
				year: row.year,
				age,
				after_depletion: row.after_depletion,
				unspent_income: if row.surplus_saved > 0.0 {
					0.0
				} else {
					row.unspent_income
				},
				amounts,
				group_totals,
			}
		})
		.collect();

	CashflowChart {
		inflow,
		outflow,
		groups,
		points,
	}
}
