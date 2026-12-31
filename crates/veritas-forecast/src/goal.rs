use std::collections::BTreeMap;

use veritas_domain::{
	BudgetData, CategoryId, CivilDate, CoreError, Goal, GoalId, GoalStatus, Money, Scenario,
	TransactionKind, YearMonth,
};
use veritas_engine::EnvelopeSheet;
use veritas_reports::Classification;

use crate::baseline::months_between;
use crate::math::{ceil_div, median};
use crate::scenario::Overlay;

const PACE_MONTHS: i32 = 3;
/// FC-6's cap: a positive pace that needs longer than this has no date, never an error.
const MAX_MONTHS: i32 = 1200;

/// When a pace reaches the target: a month, never because it adds nothing,
/// or not within `MAX_MONTHS` although it adds something.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Reach {
	At(YearMonth),
	Never,
	TooSlow,
}

impl Reach {
	pub fn month(self) -> Option<YearMonth> {
		match self {
			Reach::At(month) => Some(month),
			Reach::Never | Reach::TooSlow => None,
		}
	}
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum EtaStatus {
	Reached,
	/// GOAL-10: reached, then spent below the target. No ETA and no refill.
	Spent,
	/// No complete month of contributions yet.
	NoHistory,
	/// The median pace is 0 or less.
	NotAdding,
	/// The median pace adds something, but not enough to arrive within
	/// `MAX_MONTHS`.
	TooSlow,
	Eta {
		month: YearMonth,
		optimistic: YearMonth,
		/// Never when the slowest pace adds nothing.
		pessimistic: Reach,
	},
}

/// FC-6's goal ETA from the contribution pace (R-FC-4).
#[derive(Clone, Debug, PartialEq)]
pub struct GoalEta {
	pub goal: GoalId,
	pub remaining: Money,
	/// Median, maximum and minimum of the last up to 3 complete months.
	pub pace: Option<(Money, Money, Money)>,
	pub history_months: usize,
	pub status: EtaStatus,
	/// Whether the ETA is not after the target month, when there's a target date.
	pub on_track: Option<bool>,
}

impl GoalEta {
	pub fn text(&self) -> String {
		match self.status {
			EtaStatus::Reached => "Reached".to_owned(),
			EtaStatus::Spent => "Reached and spent".to_owned(),
			EtaStatus::NoHistory => "Too soon to say when".to_owned(),
			EtaStatus::NotAdding => "Nothing is being added, so there's no date yet".to_owned(),
			EtaStatus::TooSlow => "More than 100 years away at this pace".to_owned(),
			EtaStatus::Eta {
				month,
				optimistic,
				pessimistic,
			} => match pessimistic {
				Reach::At(pessimistic) if pessimistic == optimistic => {
					format!("Around {}", month_name(month))
				}
				Reach::At(pessimistic) => format!(
					"Around {}, somewhere between {} and {}",
					month_name(month),
					month_name(optimistic),
					month_name(pessimistic)
				),
				Reach::Never => format!(
					"Around {}, but never at the slowest pace",
					month_name(month)
				),
				Reach::TooSlow => format!(
					"Around {}, but more than 100 years away at the slowest pace",
					month_name(month)
				),
			},
		}
	}

	pub fn history_label(&self) -> String {
		match self.history_months {
			1 => "1 month of history".to_owned(),
			n => format!("{n} months of history"),
		}
	}
}

pub fn month_name(month: YearMonth) -> String {
	const NAMES: [&str; 12] = [
		"January",
		"February",
		"March",
		"April",
		"May",
		"June",
		"July",
		"August",
		"September",
		"October",
		"November",
		"December",
	];
	let name = usize::try_from(month.month())
		.ok()
		.and_then(|month| NAMES.get(month.wrapping_sub(1)))
		.copied()
		.unwrap_or_default();
	format!("{name} {}", month.year())
}

/// `available` is the goal envelope's available balance for `current` from
/// the envelope sheet, so `current`'s own budgeted amount is already in it.
pub fn goal_eta(
	budget: &BudgetData,
	goal: &GoalId,
	current: YearMonth,
	available: Money,
	scenario: Option<&Scenario>,
) -> Result<GoalEta, CoreError> {
	let overlay = Overlay::new(scenario);
	let found = budget.goals.get(goal).ok_or_else(|| CoreError::NotFound {
		entity: "goal",
		id: goal.to_string(),
	})?;
	let remaining = found.target.checked_sub(available)?.max(Money::ZERO);
	let first = budget
		.budget_cells
		.values()
		.filter(|cell| cell.category == found.category && cell.month < current)
		.map(|cell| cell.month)
		.min();
	let contributions: Vec<i64> = match first {
		Some(first) => {
			let span = months_between(first, current)?.min(PACE_MONTHS);
			(1..=span)
				.rev()
				.map(|back| {
					let month = current.offset(-back)?;
					Ok(budget
						.budget_cells
						.get(&(month, found.category.clone()))
						.map_or(0, |cell| cell.budgeted.minor()))
				})
				.collect::<Result<_, CoreError>>()?
		}
		None => Vec::new(),
	};
	let pace = match (
		median(&contributions),
		contributions.iter().max(),
		contributions.iter().min(),
	) {
		(Some(mid), Some(max), Some(min)) => Some((mid, *max, *min)),
		_ => None,
	};
	let eta = |pace: i64| months_to_go(remaining, pace, goal, current, overlay);
	let status = match pace {
		_ if found.status == GoalStatus::Reached && available < found.target => EtaStatus::Spent,
		_ if found.status == GoalStatus::Reached || remaining == Money::ZERO => EtaStatus::Reached,
		None => EtaStatus::NoHistory,
		Some((mid, max, min)) => match eta(mid)? {
			Reach::Never => EtaStatus::NotAdding,
			Reach::TooSlow => EtaStatus::TooSlow,
			Reach::At(month) => EtaStatus::Eta {
				month,
				optimistic: eta(max)?.month().unwrap_or(month),
				pessimistic: eta(min)?,
			},
		},
	};
	let on_track = match (status, found.target_date) {
		(EtaStatus::Reached, Some(_)) => Some(true),
		(EtaStatus::Eta { month, .. }, Some(target)) => Some(month <= target.year_month()),
		_ => None,
	};
	Ok(GoalEta {
		goal: goal.clone(),
		remaining,
		pace: pace.map(|(mid, max, min)| {
			(
				Money::from_minor(mid),
				Money::from_minor(max),
				Money::from_minor(min),
			)
		}),
		history_months: contributions.len(),
		status,
		on_track,
	})
}

/// `ceil(remaining / pace)` months after `current`. A scenario's extra
/// contributions are added month by month until the last one changes, then
/// the steady pace finishes the count.
fn months_to_go(
	remaining: Money,
	pace: i64,
	goal: &GoalId,
	current: YearMonth,
	scenario: Overlay,
) -> Result<Reach, CoreError> {
	let remaining = i128::from(remaining.minor());
	let mut simulated = 0i32;
	// `available` already holds this month's budget; a what-if can add to it.
	let mut saved = i128::from(scenario.goal_contribution(goal, current)?.minor());
	if saved >= remaining {
		return Ok(Reach::At(current));
	}
	for (start, end) in scenario.goal_contribution_months(goal) {
		let last = end.unwrap_or(start);
		let span = months_between(current, last)?.min(MAX_MONTHS - 1) + 1;
		simulated = simulated.max(span);
	}
	for step in 1..=simulated {
		let month = current.offset(step)?;
		saved += i128::from(pace) + i128::from(scenario.goal_contribution(goal, month)?.minor());
		if saved >= remaining {
			return Ok(Reach::At(month));
		}
	}
	let after = current.offset(simulated + 1)?;
	let steady = i128::from(pace) + i128::from(scenario.goal_contribution(goal, after)?.minor());
	if steady <= 0 {
		return Ok(Reach::Never);
	}
	let total = i128::from(simulated) + ceil_div(remaining - saved, steady);
	if total > i128::from(MAX_MONTHS) {
		return Ok(Reach::TooSlow);
	}
	let total = i32::try_from(total).map_err(|_| CoreError::Overflow)?;
	current.offset(total).map(Reach::At)
}

/// DEBT-8's Spending to date: CLS-6 `expense_total` through `today` for each
/// of `categories`, the figures the Goals screen shows.
pub fn spending_to_date<'a>(
	classification: &Classification,
	categories: impl IntoIterator<Item = &'a CategoryId>,
	today: CivilDate,
) -> Result<BTreeMap<&'a CategoryId, Money>, CoreError> {
	let mut totals: BTreeMap<&CategoryId, Money> = categories
		.into_iter()
		.map(|category| (category, Money::ZERO))
		.collect();
	if totals.is_empty() {
		return Ok(totals);
	}
	for row in classification.through(today) {
		if row.is_primary()
			&& row.kind() == TransactionKind::Expense
			&& let Some(total) = row
				.category
				.as_ref()
				.and_then(|category| totals.get_mut(category))
		{
			*total = total.checked_sub(row.amount)?;
		}
	}
	Ok(totals)
}

/// The ETA of every goal that isn't closed, with `available` read from the
/// envelope sheet for the current month.
pub fn goal_etas(
	budget: &BudgetData,
	sheet: &EnvelopeSheet,
	today: CivilDate,
	scenario: Option<&Scenario>,
) -> Result<Vec<GoalEta>, CoreError> {
	let current = today.year_month();
	goals_in_order(budget)
		.into_iter()
		.filter(|goal| goal.status != GoalStatus::Closed)
		.map(|goal| {
			let available = sheet
				.category(current, &goal.category)
				.map_or(Money::ZERO, |cell| cell.balance);
			goal_eta(budget, &goal.id, current, available, scenario)
		})
		.collect()
}

/// Every goal as the budget lists its envelope.
pub fn goals_in_order(budget: &BudgetData) -> Vec<&Goal> {
	let place = |goal: &Goal| {
		let category = budget.categories.get(&goal.category);
		let group = category.and_then(|category| budget.category_groups.get(&category.group));
		(
			group.map_or(f64::MAX, |group| group.sort_order),
			category.map_or(f64::MAX, |category| category.sort_order),
			category.map(|category| &category.name),
		)
	};
	let mut goals: Vec<&Goal> = budget.goals.values().collect();
	goals.sort_by(|a, b| {
		let (a, b) = (place(a), place(b));
		a.0.total_cmp(&b.0)
			.then(a.1.total_cmp(&b.1))
			.then_with(|| a.2.cmp(&b.2))
	});
	goals
}
