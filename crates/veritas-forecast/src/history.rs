use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	AccountId, BudgetData, CategoryId, CategoryKind, CivilDate, CoreError, IdMap, ScheduleId,
	TransactionId, TransactionKind, YearMonth,
};
use veritas_reports::{Classification, ClassifiedRow, Decision, Period, account_balances};
use veritas_rules::LinkedRows;

/// Whether a baseline forecasts money spent or money earned. Both are
/// positive magnitudes: a spending baseline of 43000 is $430 out.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum Side {
	Spending,
	Income,
}

impl Side {
	/// What a row in a category on this side adds to its month.
	fn counts(self, row: &ClassifiedRow) -> Result<Option<i64>, CoreError> {
		Ok(match (self, row.kind()) {
			(Side::Spending, TransactionKind::Expense) => Some(row.amount.checked_neg()?.minor()),
			(Side::Income, TransactionKind::Income) => Some(row.amount.minor()),
			_ => None,
		})
	}
}

/// One category's monthly series `x(c, m)` (FC-1): non-bill rows of the
/// category's own kind, as a positive-means-normal magnitude. WAL-7: income on a
/// gift or transit card is left out, and no baseline posts to one.
#[derive(Clone, Debug)]
pub(crate) struct Series {
	pub category: CategoryId,
	pub side: Side,
	/// The category's first row of its kind, bill-linked rows included.
	pub first: Option<CivilDate>,
	days: BTreeMap<CivilDate, i64>,
	accounts: BTreeMap<(YearMonth, AccountId), i64>,
	/// Some of its rows are on a gift or transit card, which `accounts` leaves
	/// out.
	on_cards: bool,
}

impl Series {
	pub fn first_month(&self) -> Option<YearMonth> {
		self.first.map(CivilDate::year_month)
	}

	pub fn month(&self, month: YearMonth) -> Result<i64, CoreError> {
		let period = Period::month(month);
		self.sum(period.first(), period.last())
	}

	pub fn sum(&self, first: CivilDate, last: CivilDate) -> Result<i64, CoreError> {
		if first > last {
			return Ok(0);
		}
		self.days
			.range(first..=last)
			.try_fold(0i64, |total, (_, x)| total.checked_add(*x))
			.ok_or(CoreError::Overflow)
	}

	/// The account with the largest `|amount|` over `months`, ties to the
	/// lower account sort order (FC-3).
	pub fn account(
		&self,
		budget: &BudgetData,
		months: &[YearMonth],
	) -> Result<Option<AccountId>, CoreError> {
		let mut totals = BTreeMap::new();
		self.add_accounts(months, &mut totals)?;
		Ok(largest(budget, totals))
	}

	/// The series without `rows` of its category that it counts.
	pub fn without<'a>(
		&self,
		budget: &BudgetData,
		rows: impl Iterator<Item = &'a ClassifiedRow>,
	) -> Result<Series, CoreError> {
		let mut left = self.clone();
		for row in rows {
			let Some(x) = self.side.counts(row)? else {
				continue;
			};
			if let Some(day) = left.days.get_mut(&row.date) {
				*day = day.checked_sub(x).ok_or(CoreError::Overflow)?;
			}
			let spent = (row.date.year_month(), row.account.clone());
			if budget.stored_value_card(&row.account).is_none()
				&& let Some(account) = left.accounts.get_mut(&spent)
			{
				*account = account
					.checked_sub(row.amount.checked_abs()?.minor())
					.ok_or(CoreError::Overflow)?;
				if *account == 0 {
					left.accounts.remove(&spent);
				}
			}
		}
		Ok(left)
	}

	fn add_accounts<'a>(
		&'a self,
		months: &[YearMonth],
		totals: &mut BTreeMap<&'a AccountId, i64>,
	) -> Result<(), CoreError> {
		for month in months {
			for ((_, account), value) in self
				.accounts
				.range((*month, AccountId::new(""))..)
				.take_while(|((at, _), _)| at == month)
			{
				let total = totals.entry(account).or_default();
				*total = total.checked_add(*value).ok_or(CoreError::Overflow)?;
			}
		}
		Ok(())
	}
}

fn largest(budget: &BudgetData, totals: BTreeMap<&AccountId, i64>) -> Option<AccountId> {
	let order = |account: &AccountId| {
		budget
			.accounts
			.get(account)
			.map_or(f64::MAX, |account| account.sort_order)
	};
	totals
		.into_iter()
		.max_by(|(a, x), (b, y)| {
			x.cmp(y)
				.then_with(|| order(b).total_cmp(&order(a)))
				.then_with(|| b.cmp(a))
		})
		.map(|(account, _)| account.clone())
}

/// Every baselined category's series. Built once per budget; a forecast for
/// any "today" reads it.
#[derive(Clone, Debug)]
pub(crate) struct History {
	pub series: Vec<Series>,
}

impl History {
	pub fn new(
		budget: &BudgetData,
		classification: &Classification,
		bill_rows: &BillRows,
	) -> Result<History, CoreError> {
		let mut series: BTreeMap<CategoryId, Series> = budget
			.categories
			.keys()
			.filter(|id| baselined(budget, id))
			.filter_map(|id| {
				let side = match budget.category_kind(id) {
					CategoryKind::Expense => Side::Spending,
					CategoryKind::Income => Side::Income,
					CategoryKind::DebtPrincipal | CategoryKind::Savings => return None,
				};
				Some((
					id.clone(),
					Series {
						category: id.clone(),
						side,
						first: None,
						days: BTreeMap::new(),
						accounts: BTreeMap::new(),
						on_cards: false,
					},
				))
			})
			.collect();

		let cards: BTreeSet<&AccountId> = budget
			.cards
			.values()
			.filter_map(|card| card.account.as_ref())
			.filter(|account| budget.stored_value_card(account).is_some())
			.collect();
		for row in classification.rows() {
			if asset_purchase(row) {
				continue;
			}
			let Some(category) = row.category.as_ref().filter(|_| row.is_primary()) else {
				continue;
			};
			let Some(entry) = series.get_mut(category) else {
				continue;
			};
			let Some(x) = entry.side.counts(row)? else {
				continue;
			};
			let on_card = cards.contains(&row.account);
			if on_card && entry.side == Side::Income {
				continue;
			}
			entry.first = Some(entry.first.map_or(row.date, |first| first.min(row.date)));
			if bill_rows.has(row) {
				continue;
			}
			let day = entry.days.entry(row.date).or_default();
			*day = day.checked_add(x).ok_or(CoreError::Overflow)?;
			if on_card {
				entry.on_cards = true;
				continue;
			}
			let account = entry
				.accounts
				.entry((row.date.year_month(), row.account.clone()))
				.or_default();
			*account = account
				.checked_add(
					row.amount
						.minor()
						.checked_abs()
						.ok_or(CoreError::Overflow)?,
				)
				.ok_or(CoreError::Overflow)?;
		}
		Ok(History {
			series: series.into_values().collect(),
		})
	}

	/// Where a baseline whose rows are all on gift and transit cards posts:
	/// the account that spending over `months` came from the most, or the
	/// first one there is (FC-3).
	pub fn account_for_cards(
		&self,
		budget: &BudgetData,
		series: &Series,
		months: &[YearMonth],
	) -> Result<Option<AccountId>, CoreError> {
		if !series.on_cards {
			return Ok(None);
		}
		let mut totals: BTreeMap<&AccountId, i64> = budget
			.accounts
			.values()
			.filter(|account| !account.tombstone && !account.closed && !account.off_budget)
			.filter(|account| budget.stored_value_card(&account.id).is_none())
			.map(|account| (&account.id, 0))
			.collect();
		let mut spent = BTreeMap::new();
		for series in self
			.series
			.iter()
			.filter(|series| series.side == Side::Spending)
		{
			series.add_accounts(months, &mut spent)?;
		}
		for (account, total) in &mut totals {
			*total = spent.get(account).copied().unwrap_or(0);
		}
		Ok(largest(budget, totals))
	}
}

pub(crate) fn hidden(budget: &BudgetData, id: &CategoryId) -> bool {
	budget.categories.get(id).is_none_or(|category| {
		category.hidden
			|| budget
				.category_groups
				.get(&category.group)
				.is_some_and(|group| group.hidden)
	})
}

pub(crate) fn archived(budget: &BudgetData, id: &CategoryId) -> bool {
	budget
		.category_meta
		.get(id)
		.is_some_and(|meta| meta.archived_on.is_some())
}

/// Categories that get a baseline: live, visible and not archived.
pub(crate) fn baselined(budget: &BudgetData, id: &CategoryId) -> bool {
	budget
		.categories
		.get(id)
		.is_some_and(|category| !category.tombstone)
		&& !hidden(budget, id)
		&& !archived(budget, id)
}

/// FC-3 asset purchases: an on-budget to off-budget transfer in an expense
/// or income category (CLS-4 rows 8 and 9). It moves money into an asset the
/// user still owns, so no baseline counts it (ST-4 E2).
pub(crate) fn asset_purchase(row: &ClassifiedRow) -> bool {
	matches!(
		row.decision,
		Decision::CapitalizedExpense | Decision::CapitalizedIncome
	)
}

/// The bill each row is linked to or recorded as paying. A split child counts
/// when its parent is linked, since Actual links the parent.
pub(crate) struct BillRows<'a>(IdMap<&'a TransactionId, &'a ScheduleId>);

impl<'a> BillRows<'a> {
	pub fn new(linked: &LinkedRows<'a>) -> Self {
		BillRows(linked.owners().collect())
	}

	pub fn bill(&self, row: &ClassifiedRow) -> Option<&'a ScheduleId> {
		self.of(&row.id).or_else(|| self.of(row.parent.as_ref()?))
	}

	pub fn of(&self, row: &TransactionId) -> Option<&'a ScheduleId> {
		self.0.get(row).copied()
	}

	pub fn has(&self, row: &ClassifiedRow) -> bool {
		self.bill(row).is_some()
	}
}

/// ST-2's balance of every account at the end of `on`, from veritas-reports.
pub(crate) fn balances(
	budget: &BudgetData,
	classification: &Classification,
	on: CivilDate,
) -> Result<BTreeMap<AccountId, i64>, CoreError> {
	Ok(account_balances(budget, classification, on)?
		.into_iter()
		.map(|line| (line.account, line.balance.minor()))
		.collect())
}
