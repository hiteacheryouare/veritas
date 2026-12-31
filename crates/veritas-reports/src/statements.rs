use std::collections::BTreeMap;

use veritas_domain::{
	AccountGroupId, AccountId, BudgetData, CategoryGroupId, CivilDate, CoreError, Money,
	TransactionKind, YearMonth,
};

use crate::balances::{self, AccountBalance, Side};
use crate::{
	CategoryLine, Classification, ClassifiedRow, Decision, Line, Period, Section, months,
	net_profit,
};

#[derive(Clone, Debug, PartialEq)]
pub struct SheetLine {
	pub account: AccountId,
	/// As displayed: an asset's balance, or what a liability owes.
	pub amount: Money,
	pub closed: bool,
	pub deleted: bool,
	/// VAL-5.3: the date of the latest stated value on or before the sheet's
	/// date, for an account whose values apply.
	pub updated: Option<CivilDate>,
}

/// ST-9.2's four headings. The balance sheet heads its sections with these
/// only when the budget has no live account groups (ST-3), choosing within
/// ST-2's side by the on-budget flag.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum TypeHeading {
	Cash,
	Credit,
	Investments,
	Loans,
}

impl TypeHeading {
	pub fn title(self) -> &'static str {
		match self {
			Self::Cash => "Cash",
			Self::Credit => "Credit",
			Self::Investments => "Investments & other assets",
			Self::Loans => "Loans",
		}
	}

	/// The section's stable id across the FFI (contracts/ffi.md, `balanceSheet`).
	/// Never an account group's id, which are UUIDs.
	pub fn id(self) -> &'static str {
		match self {
			Self::Cash => "type.cash",
			Self::Credit => "type.credit",
			Self::Investments => "type.investments",
			Self::Loans => "type.loans",
		}
	}
}

#[derive(Clone, Debug, PartialEq)]
pub struct AccountGroupSection {
	/// `None` holds the accounts outside any account group.
	pub group: Option<AccountGroupId>,
	/// Set instead of `group` when the budget has no account groups (ST-3).
	pub heading: Option<TypeHeading>,
	pub accounts: Vec<SheetLine>,
	pub total: Money,
}

#[derive(Clone, Debug, PartialEq)]
pub struct BalanceSheet {
	pub as_of: CivilDate,
	pub assets: Vec<AccountGroupSection>,
	pub total_assets: Money,
	pub liabilities: Vec<AccountGroupSection>,
	pub total_liabilities: Money,
	pub net_worth: Money,
}

pub fn balance_sheet(
	budget: &BudgetData,
	classification: &Classification,
	as_of: CivilDate,
) -> Result<BalanceSheet, CoreError> {
	let balances = balances::account_balances(budget, classification, as_of)?;
	let (total_assets, total_liabilities) = balances::totals(&balances)?;
	let shown: Vec<&AccountBalance> = balances
		.iter()
		.filter(|line| !(line.closed || line.deleted) || line.balance != Money::ZERO)
		.collect();
	Ok(BalanceSheet {
		as_of,
		assets: sections(budget, &shown, Side::Asset, as_of)?,
		total_assets,
		liabilities: sections(budget, &shown, Side::Liability, as_of)?,
		total_liabilities,
		net_worth: total_assets.checked_sub(total_liabilities)?,
	})
}

/// VAL-5.3: the date of the account's latest stated value on or before
/// `as_of`, for an account whose values apply. The balance sheet's caption
/// and the snapshot's `valueUpdatedOn` (SNAP-1.3) both read it.
pub fn value_updated_on(
	budget: &BudgetData,
	account: &AccountId,
	as_of: CivilDate,
) -> Option<CivilDate> {
	if !veritas_domain::applies_to(budget, account) {
		return None;
	}
	veritas_domain::valuations_of(budget, account)
		.into_iter()
		.filter(|valuation| valuation.date <= as_of)
		.map(|valuation| valuation.date)
		.next_back()
}

fn sections(
	budget: &BudgetData,
	balances: &[&AccountBalance],
	side: Side,
	as_of: CivilDate,
) -> Result<Vec<AccountGroupSection>, CoreError> {
	let by_type = budget.account_groups.values().all(|group| group.tombstone);
	let mut groups: BTreeMap<(Option<TypeHeading>, Option<AccountGroupId>), Vec<SheetLine>> =
		BTreeMap::new();
	for line in balances.iter().filter(|line| line.side == side) {
		let amount = match side {
			Side::Asset => line.balance,
			Side::Liability => line.balance.checked_neg()?,
		};
		let key = if by_type {
			(Some(type_heading(line)), None)
		} else {
			(None, line.group.clone())
		};
		groups.entry(key).or_default().push(SheetLine {
			account: line.account.clone(),
			amount,
			closed: line.closed,
			deleted: line.deleted,
			updated: value_updated_on(budget, &line.account, as_of),
		});
	}
	let mut sections = groups
		.into_iter()
		.map(|((heading, group), accounts)| {
			Ok(AccountGroupSection {
				total: Money::checked_sum(accounts.iter().map(|line| line.amount))?,
				group,
				heading,
				accounts,
			})
		})
		.collect::<Result<Vec<_>, CoreError>>()?;
	let order = |group: &Option<AccountGroupId>| {
		group
			.as_ref()
			.and_then(|id| budget.account_groups.get(id))
			.map(|group| group.sort_order)
	};
	sections.sort_by(|a, b| {
		a.heading
			.cmp(&b.heading)
			.then_with(|| match (order(&a.group), order(&b.group)) {
				(None, None) => std::cmp::Ordering::Equal,
				(None, Some(_)) => std::cmp::Ordering::Greater,
				(Some(_), None) => std::cmp::Ordering::Less,
				(Some(x), Some(y)) => x.total_cmp(&y).then_with(|| a.group.cmp(&b.group)),
			})
	});
	Ok(sections)
}

/// ST-3's fallback heading: the side is ST-2's, and the on-budget flag picks
/// the heading within it. ST-9.1 doesn't, so an overpaid off-budget loan is
/// an asset under Investments & other assets, never Loans.
fn type_heading(line: &AccountBalance) -> TypeHeading {
	match (line.side, line.on_budget) {
		(Side::Asset, true) => TypeHeading::Cash,
		(Side::Asset, false) => TypeHeading::Investments,
		(Side::Liability, true) => TypeHeading::Credit,
		(Side::Liability, false) => TypeHeading::Loans,
	}
}

/// One category group on the income statement, its categories in budget order.
#[derive(Clone, Debug, PartialEq)]
pub struct StatementGroup {
	/// `None` holds uncategorized spending, listed last.
	pub group: Option<CategoryGroupId>,
	pub categories: Vec<CategoryLine>,
	pub total: Money,
}

/// Net Profit in accountant format (ST-3): revenue by income category, then
/// expenses by group and category. Debt paydown and savings aren't income or
/// expense, so they aren't on it.
#[derive(Clone, Debug, PartialEq)]
pub struct IncomeStatement {
	pub period: Period,
	pub revenue: Vec<StatementGroup>,
	pub total_revenue: Line,
	pub expenses: Vec<StatementGroup>,
	/// Interest added to loans: an expense in no group (INT-10.3).
	pub added_interest: Line,
	pub total_expenses: Line,
	/// Always Net Profit's `net_profit` for the same period (ST-3 check 2).
	pub net_income: Line,
}

pub fn income_statement(
	budget: &BudgetData,
	classification: &Classification,
	period: Period,
) -> Result<IncomeStatement, CoreError> {
	let report = net_profit(budget, classification, period)?;
	Ok(IncomeStatement {
		period,
		revenue: by_group(budget, &report.income)?,
		total_revenue: section_line(report.income),
		expenses: by_group(budget, &report.expenses)?,
		added_interest: report.added_interest,
		total_expenses: section_line(report.expenses),
		net_income: report.net_profit,
	})
}

/// A section's categories are already in budget order, so each group's
/// categories sit next to each other.
fn by_group(budget: &BudgetData, section: &Section) -> Result<Vec<StatementGroup>, CoreError> {
	let mut groups: Vec<StatementGroup> = Vec::new();
	for line in &section.categories {
		let group = line
			.category
			.as_ref()
			.and_then(|id| budget.categories.get(id))
			.map(|category| category.group.clone());
		match groups.last_mut() {
			Some(last) if last.group == group => {
				last.total = last.total.checked_add(line.total)?;
				last.categories.push(line.clone());
			}
			_ => groups.push(StatementGroup {
				group,
				categories: vec![line.clone()],
				total: line.total,
			}),
		}
	}
	Ok(groups)
}

/// The Statement of Owner's Equity. Its lines are the only reconciling items
/// there are: if `unexplained` is ever non-zero a row is misclassified, and
/// the audit reports it. No balancing line is ever added.
#[derive(Clone, Debug, PartialEq)]
pub struct OwnersEquity {
	pub period: Period,
	/// Net worth on the day before the period starts.
	pub opening: Money,
	pub net_income: Line,
	pub capitalized_transfers: Line,
	pub starting_balances: Line,
	pub reconciliation_adjustments: Line,
	/// E5's three lines (INT-10.5).
	pub revaluations: Line,
	pub off_budget_interest: Line,
	pub loan_entries: Line,
	pub unpaired_transfers: Line,
	/// Paired legs dated in the period whose partner is dated outside it.
	pub in_transit: Line,
	/// Net worth on the last day of the period.
	pub closing: Money,
}

impl OwnersEquity {
	pub fn lines(&self) -> [&Line; 9] {
		[
			&self.net_income,
			&self.capitalized_transfers,
			&self.starting_balances,
			&self.reconciliation_adjustments,
			&self.revaluations,
			&self.off_budget_interest,
			&self.loan_entries,
			&self.unpaired_transfers,
			&self.in_transit,
		]
	}

	pub fn unexplained(&self) -> Result<Money, CoreError> {
		let explained = Money::checked_sum(self.lines().iter().map(|line| line.total))?;
		self.closing
			.checked_sub(self.opening)?
			.checked_sub(explained)
	}
}

pub fn owners_equity(
	budget: &BudgetData,
	classification: &Classification,
	period: Period,
) -> Result<OwnersEquity, CoreError> {
	let mut capitalized = Lines::default();
	let mut starting = Lines::default();
	let mut reconciliation = Lines::default();
	let mut revaluations = Lines::default();
	let mut off_budget_interest = Lines::default();
	let mut loan_entries = Lines::default();
	let mut unpaired = Lines::default();
	let mut in_transit = Lines::default();
	let mut off_budget: BTreeMap<&AccountId, i128> = BTreeMap::new();
	for row in classification
		.before(period.first())
		.iter()
		.filter(|row| !row.on_budget)
	{
		*off_budget.entry(&row.account).or_default() += i128::from(row.amount.minor());
	}
	for row in classification.within(period) {
		let kind = row.kind();
		if row.in_transit(period) {
			in_transit.add(row, row.amount)?;
		}
		if row.is_primary()
			&& !row.flags.unpaired
			&& matches!(
				row.decision,
				Decision::CapitalizedExpense | Decision::CapitalizedIncome
			) {
			capitalized.add(row, row.amount.checked_neg()?)?;
		}
		match row.decision {
			Decision::Reconciliation => reconciliation.add(row, row.amount)?,
			Decision::OffBudgetInterest => off_budget_interest.add(row, row.amount)?,
			Decision::OffBudgetRevaluation => {
				let owed = off_budget.get(&row.account).is_some_and(|sum| *sum < 0);
				let sign = Money::from_minor(if owed { -1 } else { 0 });
				if veritas_domain::placement(budget, &row.account, sign).liability {
					loan_entries.add(row, row.amount)?;
				} else {
					revaluations.add(row, row.amount)?;
				}
			}
			_ => {}
		}
		if !row.on_budget {
			*off_budget.entry(&row.account).or_default() += i128::from(row.amount.minor());
		}
		if kind == TransactionKind::StartingBalance {
			starting.add(row, row.amount)?;
		}
		if row.flags.unpaired
			&& matches!(
				kind,
				TransactionKind::InternalTransfer
					| TransactionKind::DebtPrincipal
					| TransactionKind::SavingsContribution
			) {
			unpaired.add(row, row.amount)?;
		}
	}
	Ok(OwnersEquity {
		period,
		opening: Money::checked_sum(
			classification
				.before(period.first())
				.iter()
				.map(|row| row.amount),
		)?,
		net_income: net_profit(budget, classification, period)?.net_profit,
		capitalized_transfers: capitalized.0,
		starting_balances: starting.0,
		reconciliation_adjustments: reconciliation.0,
		revaluations: revaluations.0,
		off_budget_interest: off_budget_interest.0,
		loan_entries: loan_entries.0,
		unpaired_transfers: unpaired.0,
		in_transit: in_transit.0,
		closing: balances::net_worth(classification, period.last())?,
	})
}

/// The Cash Flow Statement over the on-budget accounts. Amounts are signed as
/// they move budget cash: debt paydown and savings are negative when money
/// left the budget.
#[derive(Clone, Debug, PartialEq)]
pub struct CashFlow {
	pub period: Period,
	pub opening: Money,
	pub net_profit: Line,
	/// Interest added to loans, back in: Net Profit has it and no cash moved
	/// (INT-10.4).
	pub added_interest: Line,
	pub debt_paydown: Line,
	pub savings: Line,
	pub net_cash_flow: Line,
	pub unreviewed_transfers: Line,
	pub change_from_operations: Money,
	/// On↔on legs dated in the period whose partner is dated outside it.
	pub in_transit: Line,
	pub starting_balances: Line,
	pub reconciliation_adjustments: Line,
	pub closing: Money,
}

impl CashFlow {
	/// ST-6.1: whether the balance changed by more or less than `net_cash_flow`.
	pub fn moved_otherwise(&self) -> bool {
		self.opening
			.checked_add(self.net_cash_flow.total)
			.map_or(true, |reached| reached != self.closing)
	}

	pub fn unexplained(&self) -> Result<Money, CoreError> {
		let explained = self
			.change_from_operations
			.checked_add(self.in_transit.total)?
			.checked_add(self.starting_balances.total)?
			.checked_add(self.reconciliation_adjustments.total)?;
		self.closing
			.checked_sub(self.opening)?
			.checked_sub(explained)
	}
}

pub fn cash_flow(
	budget: &BudgetData,
	classification: &Classification,
	period: Period,
) -> Result<CashFlow, CoreError> {
	let opening = on_budget_sum(classification.before(period.first()))?;
	cash_flow_from(budget, classification, period, opening)
}

/// The Cash flow report: one Cash Flow Statement per month, each opening where
/// the previous one closed, so the history is read once.
pub fn cash_flow_by_month(
	budget: &BudgetData,
	classification: &Classification,
	first: YearMonth,
	last: YearMonth,
) -> Result<Vec<CashFlow>, CoreError> {
	cash_flow_by_month_until(budget, classification, first, last, &|| false)
}

/// [`cash_flow_by_month`], asking `stop` before each month.
pub fn cash_flow_by_month_until(
	budget: &BudgetData,
	classification: &Classification,
	first: YearMonth,
	last: YearMonth,
	stop: &dyn Fn() -> bool,
) -> Result<Vec<CashFlow>, CoreError> {
	let mut opening = on_budget_sum(classification.before(first.first_day()))?;
	let mut statements = Vec::new();
	for month in months(first, last)? {
		if stop() {
			return Err(CoreError::Cancelled);
		}
		let statement = cash_flow_from(budget, classification, Period::month(month), opening)?;
		opening = statement.closing;
		statements.push(statement);
	}
	Ok(statements)
}

fn on_budget_sum(rows: &[ClassifiedRow]) -> Result<Money, CoreError> {
	Money::checked_sum(
		rows.iter()
			.filter(|row| row.on_budget)
			.map(|row| row.amount),
	)
}

fn cash_flow_from(
	budget: &BudgetData,
	classification: &Classification,
	period: Period,
	opening: Money,
) -> Result<CashFlow, CoreError> {
	let report = net_profit(budget, classification, period)?;
	let mut starting = Lines::default();
	let mut reconciliation = Lines::default();
	let mut in_transit = Lines::default();
	for row in classification
		.within(period)
		.iter()
		.filter(|row| row.on_budget)
	{
		if row.decision == Decision::OnBudgetTransfer && row.in_transit(period) {
			in_transit.add(row, row.amount)?;
		}
		match row.kind() {
			TransactionKind::StartingBalance => starting.add(row, row.amount)?,
			TransactionKind::Adjustment => reconciliation.add(row, row.amount)?,
			_ => {}
		}
	}
	let negated = |line: Line| -> Result<Line, CoreError> {
		Ok(Line {
			total: line.total.checked_neg()?,
			rows: line.rows,
		})
	};
	let unreviewed = negated(report.unreviewed)?;
	let change_from_operations = report.net_cash_flow.total.checked_add(unreviewed.total)?;
	Ok(CashFlow {
		period,
		opening,
		net_profit: report.net_profit,
		added_interest: report.added_interest,
		debt_paydown: negated(section_line(report.debt_paydown))?,
		savings: negated(section_line(report.savings))?,
		net_cash_flow: report.net_cash_flow,
		unreviewed_transfers: unreviewed,
		change_from_operations,
		in_transit: in_transit.0,
		starting_balances: starting.0,
		reconciliation_adjustments: reconciliation.0,
		closing: opening.checked_add(on_budget_sum(classification.within(period))?)?,
	})
}

fn section_line(section: Section) -> Line {
	Line {
		total: section.total,
		rows: section.rows,
	}
}

#[derive(Default)]
struct Lines(Line);

impl Lines {
	fn add(&mut self, row: &ClassifiedRow, amount: Money) -> Result<(), CoreError> {
		self.0.total = self.0.total.checked_add(amount)?;
		self.0.rows.push(row.id.clone());
		Ok(())
	}
}
