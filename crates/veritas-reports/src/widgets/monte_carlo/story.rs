//! The figures the report page's year-by-year table and year story derive
//! from a captured run (`MonteCarloRunDetailTable.tsx`,
//! `monteCarloYearStory.ts`). Every sum, difference and comparison of money
//! is made here, so the shell only words and formats them.

use super::detail::{RuleExplanation, RunDetailRow};
use super::js::js_round;

/// The run's cost, over the years the table lists
/// (`MonteCarloRunDetailTable.tsx:172-185`).
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct RunTotals {
	/// Regular and one-off withdrawals together.
	pub withdrawn: f64,
	/// Tax on both.
	pub tax: f64,
	pub fees: f64,
	pub income: f64,
	pub income_tax: f64,
	pub lump_sums: f64,
}

/// How a year's spending was paid for (`getFundingSentences`,
/// `monteCarloYearStory.ts:266-328`), one case per story.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Funding {
	/// The plan couldn't fund the year: `locked` is what stayed in pots
	/// not yet accessible.
	Short {
		spent: f64,
		planned: f64,
		locked: Option<f64>,
	},
	/// No income, so the pots paid.
	FromPots { spent: f64 },
	/// Income paid it all; nothing came from the pots.
	IncomeCoveredAll { spent: f64 },
	/// The year's net income all went into contributions.
	IncomeToContributions { net_income: f64, spent: f64 },
	/// Income paid `from_income` of it, withdrawals the rest;
	/// `to_contributions` is the income paid into pots, when any was.
	Split {
		from_income: f64,
		to_contributions: Option<f64>,
		spent: f64,
	},
}

/// What the year's one-off withdrawals asked for against what the pots gave
/// (`getLumpSumSentence`, `monteCarloYearStory.ts:340-395`).
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct LumpSumOutcome {
	/// The nets asked for, summed.
	pub requested: f64,
	/// The gross taken less its tax.
	pub received: f64,
	/// Not fully funded: a failure year, or a year after the plan ran out.
	pub short: bool,
}

/// Spent against the plan (`getSpentSentence`,
/// `MonteCarloRunDetailTable.tsx:257-283`).
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum SpentVersusPlan {
	AsPlanned,
	Short { by: f64 },
	Over { by: f64 },
}

/// One year's derived figures.
#[derive(Clone, Debug, PartialEq)]
pub struct YearFigures {
	/// The year the run failed: no growth is shown for it.
	pub is_failure: bool,
	/// Growth over what stayed invested once the year's money had moved
	/// (`MonteCarloRunDetailTable.tsx:645-654`); `None` on the failure year
	/// or when nothing stayed invested.
	pub growth_rate: Option<f64>,
	pub funding: Funding,
	pub lump_sum_outcome: Option<LumpSumOutcome>,
	pub spent_versus_plan: SpentVersusPlan,
	/// Income less its tax.
	pub net_income: f64,
	/// The regular withdrawal less its tax: what it gave to spend.
	pub net_withdrawal: f64,
	/// The Contributions column: contributions plus income saved into the
	/// surplus pot (`MonteCarloRunDetailTable.tsx:700-703`).
	pub contributed: f64,
	/// Each pot's Contributed cell, with the year's saving folded into the
	/// surplus pot's (`MonteCarloRunDetailTable.tsx:1246-1252`).
	pub pot_contributed: Vec<f64>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct RunFigures {
	/// The last listed year ended with money left
	/// (`MonteCarloRunDetailTable.tsx:137-138`).
	pub survived: bool,
	pub totals: RunTotals,
	/// One per captured row, after-depletion rows included.
	pub years: Vec<YearFigures>,
}

fn funding(row: &RunDetailRow) -> Funding {
	if row.spent < row.planned_spending {
		return Funding::Short {
			spent: row.spent,
			planned: row.planned_spending,
			locked: row.inaccessible_balance,
		};
	}
	// `row.income > 0` in Actual, so a NaN income is no income.
	if row.income.partial_cmp(&0.0) != Some(std::cmp::Ordering::Greater) {
		return Funding::FromPots { spent: row.spent };
	}
	let net_from_pots = row.withdrawal - row.tax_paid;
	if net_from_pots <= 0.0 {
		return Funding::IncomeCoveredAll { spent: row.spent };
	}
	let from_income = row.spent - net_from_pots;
	let net_income = row.income - row.income_tax;
	let to_contributions = net_income - row.unspent_income - from_income;
	if from_income <= 0.0 {
		return Funding::IncomeToContributions {
			net_income,
			spent: row.spent,
		};
	}
	Funding::Split {
		from_income,
		to_contributions: (to_contributions > 0.0).then_some(to_contributions),
		spent: row.spent,
	}
}

fn lump_sum_outcome(row: &RunDetailRow) -> Option<LumpSumOutcome> {
	if !row.lump_sum_amounts.iter().any(|amount| *amount > 0.0) {
		return None;
	}
	let requested = row
		.lump_sum_amounts
		.iter()
		.filter(|amount| **amount > 0.0)
		.fold(0.0, |sum, amount| sum + amount);
	let received = row.lump_sum_withdrawal - row.lump_sum_tax;
	let asked = row
		.lump_sum_amounts
		.iter()
		.fold(0.0, |sum, amount| sum + amount);
	Some(LumpSumOutcome {
		requested,
		received,
		short: row.after_depletion || received < asked,
	})
}

fn spent_versus_plan(row: &RunDetailRow) -> SpentVersusPlan {
	if row.spent < row.planned_spending {
		SpentVersusPlan::Short {
			by: row.planned_spending - row.spent,
		}
	} else if row.spent > row.planned_spending {
		SpentVersusPlan::Over {
			by: row.spent - row.planned_spending,
		}
	} else {
		SpentVersusPlan::AsPlanned
	}
}

/// The figures for a captured run's rows, with `surplus` saying which pots
/// (in the rows' pot order) is the surplus pot. The table lists the rows up
/// to the failure; the totals and the failure year are taken over those.
pub fn run_figures(rows: &[RunDetailRow], surplus: &[bool]) -> RunFigures {
	let listed: Vec<&RunDetailRow> = rows.iter().filter(|row| !row.after_depletion).collect();
	let last = listed.last().map(|row| row.year);
	let survived = listed.last().is_some_and(|row| row.end_balance > 0.0);
	let mut totals = RunTotals::default();
	for row in &listed {
		totals.withdrawn += row.withdrawal + row.lump_sum_withdrawal;
		totals.tax += row.tax_paid + row.lump_sum_tax;
		totals.fees += row.fees_paid;
		totals.income += row.income;
		totals.income_tax += row.income_tax;
		totals.lump_sums += row.lump_sum_withdrawal;
	}
	let years = rows
		.iter()
		.map(|row| {
			let is_failure = !row.after_depletion && Some(row.year) == last && !survived;
			let growth_base = row.start_balance + row.contributions + row.surplus_saved
				- row.withdrawal
				- row.lump_sum_withdrawal;
			YearFigures {
				is_failure,
				growth_rate: (!is_failure && growth_base > 0.0).then(|| row.growth / growth_base),
				funding: funding(row),
				lump_sum_outcome: lump_sum_outcome(row),
				spent_versus_plan: spent_versus_plan(row),
				net_income: row.income - row.income_tax,
				net_withdrawal: row.withdrawal - row.tax_paid,
				contributed: row.contributions + row.surplus_saved,
				pot_contributed: surplus
					.iter()
					.enumerate()
					.map(|(pot, is_surplus)| {
						row.pot_contributions.get(pot).copied().unwrap_or(0.0)
							+ if *is_surplus { row.surplus_saved } else { 0.0 }
					})
					.collect(),
			}
		})
		.collect();
	RunFigures {
		survived,
		totals,
		years,
	}
}

/// Where a rule's result sits against the plan once earlier changes are
/// counted (`getEarlierChangesSentence`, `monteCarloYearStory.ts:118-145`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PlanComparison {
	Below,
	Above,
}

/// A factor rule's year in numbers: spending moved `from` last year's
/// adjusted level (`Math.round(planned × previousFactor)`,
/// `monteCarloYearStory.ts:188-191`), and `versus_plan` says where the
/// result sits against the plan when earlier years had changed it.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct RuleFigures {
	pub from: f64,
	pub versus_plan: Option<PlanComparison>,
}

pub fn rule_figures(explanation: &RuleExplanation) -> Option<RuleFigures> {
	let RuleExplanation::Factor {
		planned,
		adjusted,
		previous_factor,
		..
	} = explanation
	else {
		return None;
	};
	let versus_plan = if (previous_factor - 1.0).abs() < 1e-6 {
		None
	} else if adjusted < planned {
		Some(PlanComparison::Below)
	} else if adjusted > planned {
		Some(PlanComparison::Above)
	} else {
		None
	};
	Some(RuleFigures {
		from: js_round(planned * previous_factor),
		versus_plan,
	})
}
