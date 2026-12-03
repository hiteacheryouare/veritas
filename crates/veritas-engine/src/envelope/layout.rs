use std::collections::HashMap;

use veritas_domain::{
	BudgetData, CategoryGroupId, CategoryId, CivilDate, CoreError, Money, YearMonth,
};

use super::activity::Activity;

/// Which groups, categories and months get cells, in Actual's order.
#[derive(Clone, Debug, PartialEq)]
pub(super) struct Layout {
	pub months: Vec<YearMonth>,
	/// Every live category of every live group, in group order.
	pub categories: Vec<CategoryLayout>,
	pub category_index: HashMap<CategoryId, usize>,
	pub groups: Vec<GroupLayout>,
	pub group_index: HashMap<CategoryGroupId, usize>,
	/// Actual's sheet throws without one; Veritas reads income as 0 (D46).
	pub income_group: Option<usize>,
}

#[derive(Clone, Debug, PartialEq)]
pub(super) struct GroupLayout {
	pub id: CategoryGroupId,
	pub is_income: bool,
	pub categories: Vec<usize>,
}

#[derive(Clone, Debug, PartialEq)]
pub(super) struct CategoryLayout {
	pub id: CategoryId,
	pub is_income: bool,
}

impl Layout {
	pub fn new(budget: &BudgetData, months: Vec<YearMonth>) -> Self {
		let mut live_groups: Vec<_> = budget
			.category_groups
			.values()
			.filter(|g| !g.tombstone)
			.collect();
		live_groups.sort_by(|a, b| {
			a.is_income
				.cmp(&b.is_income)
				.then(a.sort_order.total_cmp(&b.sort_order))
				.then(a.id.cmp(&b.id))
		});
		let mut categories = Vec::new();
		let mut groups = Vec::new();
		for group in live_groups {
			let mut members: Vec<_> = budget
				.categories
				.values()
				.filter(|c| !c.tombstone && c.group == group.id)
				.collect();
			members.sort_by(|a, b| a.sort_order.total_cmp(&b.sort_order).then(a.id.cmp(&b.id)));
			let first = categories.len();
			categories.extend(members.into_iter().map(|c| CategoryLayout {
				id: c.id.clone(),
				is_income: c.is_income,
			}));
			groups.push(GroupLayout {
				id: group.id.clone(),
				is_income: group.is_income,
				categories: (first..categories.len()).collect(),
			});
		}
		Layout {
			months,
			category_index: categories
				.iter()
				.enumerate()
				.map(|(i, c)| (c.id.clone(), i))
				.collect(),
			group_index: groups
				.iter()
				.enumerate()
				.map(|(i, g)| (g.id.clone(), i))
				.collect(),
			income_group: groups.iter().position(|g| g.is_income),
			categories,
			groups,
		}
	}

	pub fn month_index(&self, month: YearMonth) -> Option<usize> {
		let first = *self.months.first()?;
		let offset = month_number(month) - month_number(first);
		usize::try_from(offset)
			.ok()
			.filter(|index| *index < self.months.len())
	}
}

fn month_number(month: YearMonth) -> i64 {
	i64::from(month.year()) * 12 + i64::from(month.month())
}

const MIN_MONTHS_AHEAD: i32 = 12;
const MONTHS_AFTER_LATEST_ALLOCATION: i32 = 3;
const MAX_MONTHS_AHEAD: i32 = 60;

/// The months Actual's sheet holds, `first` through `last`, both included
/// (docs/finance/parity-26-12.md PAR-1).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct BudgetRange {
	pub first: YearMonth,
	pub last: YearMonth,
}

impl BudgetRange {
	/// Actual's `getBudgetRange` fed by `getLatestAllocatedMonth`
	/// (`base.ts:27-80`): three months before the earlier of the first
	/// transaction's month and today's month, through twelve months after
	/// today's, or three months past the latest allocation when that is later,
	/// held to sixty months after today's.
	pub fn of(budget: &BudgetData, today: CivilDate) -> Result<Self, CoreError> {
		Ok(BudgetRange {
			first: Self::first_for(Activity::earliest_month(budget), today)?,
			last: Self::last_for(budget, today)?,
		})
	}

	pub(super) fn last_for(budget: &BudgetData, today: CivilDate) -> Result<YearMonth, CoreError> {
		let current = today.year_month();
		let mut last = current.offset(MIN_MONTHS_AHEAD)?;
		if let Some(latest) = latest_allocated_month(budget) {
			let planned = latest.offset(MONTHS_AFTER_LATEST_ALLOCATION)?;
			if planned > last {
				last = planned.min(current.offset(MAX_MONTHS_AHEAD)?);
			}
		}
		Ok(last)
	}

	pub(super) fn first_for(
		earliest: Option<YearMonth>,
		today: CivilDate,
	) -> Result<YearMonth, CoreError> {
		let current = today.year_month();
		earliest.unwrap_or(current).min(current).offset(-3)
	}

	/// Both ranges hold today's month, so together they are one range again.
	pub fn union(self, other: BudgetRange) -> BudgetRange {
		BudgetRange {
			first: self.first.min(other.first),
			last: self.last.max(other.last),
		}
	}

	pub fn months(self) -> Result<Vec<YearMonth>, CoreError> {
		let mut months = Vec::new();
		let mut month = self.first;
		while month <= self.last {
			months.push(month);
			month = month.offset(1)?;
		}
		Ok(months)
	}
}

/// `getLatestAllocatedMonth` (`base.ts:66-80`): the last month with a
/// non-zero amount in a live category. `budget_cells` already holds the
/// active type's table, `reflect_budgets` for a tracking budget.
pub fn latest_allocated_month(budget: &BudgetData) -> Option<YearMonth> {
	budget
		.budget_cells
		.values()
		.filter(|cell| cell.budgeted != Money::ZERO)
		.filter(|cell| {
			budget
				.categories
				.get(&cell.category)
				.is_some_and(|category| !category.tombstone)
		})
		.map(|cell| cell.month)
		.max()
}
