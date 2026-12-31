//! The figures on Veritas's own report cards (docs/finance/report-cards.md).
//! Every one comes from the classification, and none decides how a row counts.

use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	AccountId, BudgetData, CategoryId, CategoryKind, CivilDate, CoreError, GoalStatus, Money,
	TransactionId, TransactionKind,
};

use crate::{
	CategoryLine, Classification, ClassifiedRow, Decision, Line, NetProfit, Period, Section,
	is_unreviewed, net_profit, placement,
};

/// How many accounts the Debt paydown card lists before it folds the rest.
pub const CARD_ACCOUNTS: usize = 3;

#[derive(Clone, Debug, PartialEq)]
pub struct AccountLine {
	pub account: AccountId,
	pub line: Line,
}

/// Money that left under one envelope, or under none, and what a person can
/// say about it (RC-4).
#[derive(Clone, Debug, PartialEq)]
pub struct EnvelopeLine {
	pub category: Option<CategoryId>,
	/// Its goal is open, so it can only be spending.
	pub open_goal: bool,
	pub line: Line,
}

/// RC-6.4: a payment to a loan that isn't counted as debt paydown.
#[derive(Clone, Debug, PartialEq)]
pub struct UncountedPayment {
	pub account: AccountId,
	pub envelope: EnvelopeLine,
}

/// RC-2 and RC-3.
#[derive(Clone, Debug, PartialEq)]
pub struct MoneyWent {
	pub net_profit: NetProfit,
	/// Expenses less interest added to loans, which no cash paid (INT-10.8).
	pub spent: Line,
	/// Largest first (RC-2.5).
	pub spending: Vec<CategoryLine>,
	pub debt_by_account: Vec<AccountLine>,
	pub savings: Vec<CategoryLine>,
	pub unreviewed_out: Line,
	pub unreviewed_in: Line,
	pub total: Line,
	/// RC-5: part of spending, never of the total twice.
	pub unsorted: Vec<EnvelopeLine>,
	pub unsorted_out: Line,
	/// RC-3.1.
	pub on_budget_loans: Vec<AccountLine>,
	/// RC-3.3.
	pub budget_moves: Vec<AccountLine>,
}

/// RC-6.
#[derive(Clone, Debug, PartialEq)]
pub struct DebtPaydown {
	pub paydown: Line,
	pub accounts: Vec<LoanLine>,
	/// The accounts past the first [`CARD_ACCOUNTS`], when there are any.
	pub rest: Option<Line>,
	pub owed: Money,
	/// What was owed the day before, `None` when nothing was a loan then.
	pub owed_before: Option<Money>,
	/// Interest added to loans in the period (INT-10.8). It is beside the
	/// paydown and never part of it.
	pub added_interest: Line,
	pub has_loans: bool,
	pub on_budget_loans: Vec<AccountLine>,
	pub uncounted: Vec<UncountedPayment>,
	pub misfiled: Vec<EnvelopeLine>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct LoanLine {
	pub account: AccountId,
	pub paid: Line,
	/// RC-6.3: only when the payment was split.
	pub same_payment: Option<Line>,
	/// RC-6.6: interest entered in the loan's own account in the period.
	pub charged_in_account: bool,
	pub added_interest: Line,
}

/// One of a card's own lines, for its transactions (RC-1.6).
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum CardLine {
	Total,
	/// Expenses less interest added to loans.
	Spending,
	UnreviewedOut,
	UnreviewedIn,
	/// `None` is every unsorted envelope.
	Unsorted(Option<CategoryId>),
	OnBudgetLoan(AccountId),
	BudgetMoves(AccountId),
	DebtTo(AccountId),
	/// Every account after the ones the card lists.
	DebtToOthers,
	SamePayment(AccountId),
	/// `None` is every loan.
	AddedInterest(Option<AccountId>),
	Uncounted {
		account: AccountId,
		category: Option<CategoryId>,
	},
	Misfiled(CategoryId),
}

fn gather<'a>(
	rows: impl IntoIterator<Item = &'a ClassifiedRow>,
	magnitude: fn(Money) -> Result<Money, CoreError>,
) -> Result<Line, CoreError> {
	let mut line = Line::default();
	for row in rows {
		line.total = line.total.checked_add(magnitude(row.amount)?)?;
		line.rows.push(row.id.clone());
	}
	Ok(line)
}

fn out<'a>(rows: impl IntoIterator<Item = &'a ClassifiedRow>) -> Result<Line, CoreError> {
	gather(rows, Money::checked_neg)
}

fn into<'a>(rows: impl IntoIterator<Item = &'a ClassifiedRow>) -> Result<Line, CoreError> {
	gather(rows, Ok)
}

fn largest_first<T>(lines: &mut [T], total: impl Fn(&T) -> Money) {
	lines.sort_by_key(|line| std::cmp::Reverse(total(line)));
}

fn grouped<'a, K: Ord>(
	rows: impl IntoIterator<Item = &'a ClassifiedRow>,
	key: impl Fn(&ClassifiedRow) -> Option<K>,
) -> BTreeMap<K, Vec<&'a ClassifiedRow>> {
	let mut groups: BTreeMap<K, Vec<&ClassifiedRow>> = BTreeMap::new();
	for row in rows {
		if let Some(key) = key(row) {
			groups.entry(key).or_default().push(row);
		}
	}
	groups
}

fn by_account<'a>(
	rows: impl IntoIterator<Item = &'a ClassifiedRow>,
	account: impl Fn(&ClassifiedRow) -> Option<AccountId>,
	line: fn(Vec<&'a ClassifiedRow>) -> Result<Line, CoreError>,
) -> Result<Vec<AccountLine>, CoreError> {
	let mut lines = grouped(rows, account)
		.into_iter()
		.map(|(account, rows)| {
			Ok(AccountLine {
				account,
				line: line(rows)?,
			})
		})
		.collect::<Result<Vec<_>, CoreError>>()?;
	largest_first(&mut lines, |line| line.line.total);
	Ok(lines)
}

/// An `active` or `reached` goal holds the envelope, which can then only be
/// spending (CLS-3.3).
pub fn has_open_goal(budget: &BudgetData, category: &CategoryId) -> bool {
	budget
		.goals
		.values()
		.any(|goal| &goal.category == category && goal.status != GoalStatus::Closed)
}

/// RC-5.1.
pub fn is_unsorted(budget: &BudgetData, row: &ClassifiedRow) -> bool {
	row.is_primary()
		&& row.decision == Decision::CapitalizedExpense
		&& row.category.as_ref().is_some_and(|category| {
			budget
				.category_meta
				.get(category)
				.and_then(|meta| meta.kind)
				.is_none() && !has_open_goal(budget, category)
		})
}

fn envelope_line(budget: &BudgetData, category: Option<CategoryId>, line: Line) -> EnvelopeLine {
	EnvelopeLine {
		open_goal: category
			.as_ref()
			.is_some_and(|category| has_open_goal(budget, category)),
		category,
		line,
	}
}

/// The receiving side of every pair between two budget accounts.
fn budget_moves(
	classification: &Classification,
	period: Period,
) -> impl Iterator<Item = &ClassifiedRow> {
	classification.within(period).iter().filter(|row| {
		row.on_budget
			&& row.decision == Decision::OnBudgetTransfer
			&& row.partner.is_some()
			&& row.amount.minor() > 0
	})
}

fn on_budget_loans(
	budget: &BudgetData,
	classification: &Classification,
	period: Period,
) -> Result<Vec<AccountLine>, CoreError> {
	by_account(
		budget_moves(classification, period).filter(|row| budget.has_loan_details(&row.account)),
		|row| Some(row.account.clone()),
		into,
	)
}

fn rows_of_kind(
	classification: &Classification,
	period: Period,
	kind: TransactionKind,
) -> impl Iterator<Item = &ClassifiedRow> {
	classification
		.within(period)
		.iter()
		.filter(move |row| row.is_primary() && row.kind() == kind)
}

fn debt_by_account(
	classification: &Classification,
	period: Period,
) -> Result<Vec<AccountLine>, CoreError> {
	by_account(
		rows_of_kind(classification, period, TransactionKind::DebtPrincipal),
		|row| row.transfer_account.clone(),
		out,
	)
}

fn sorted_categories(section: &Section) -> Vec<CategoryLine> {
	let mut lines = section.categories.clone();
	largest_first(&mut lines, |line| line.total);
	lines
}

/// The magnitudes of the money that left in unsorted envelopes.
fn unsorted(
	budget: &BudgetData,
	classification: &Classification,
	period: Period,
) -> Result<Vec<EnvelopeLine>, CoreError> {
	let rows = classification
		.within(period)
		.iter()
		.filter(|row| row.amount.is_negative() && is_unsorted(budget, row));
	let mut lines = grouped(rows, |row| row.category.clone())
		.into_iter()
		.map(|(category, rows)| Ok(envelope_line(budget, Some(category), out(rows)?)))
		.collect::<Result<Vec<_>, CoreError>>()?;
	largest_first(&mut lines, |line| line.line.total);
	Ok(lines)
}

fn joined<'a>(lines: impl IntoIterator<Item = &'a Line>) -> Result<Line, CoreError> {
	let mut all = Line::default();
	for line in lines {
		all.total = all.total.checked_add(line.total)?;
		all.rows.extend(line.rows.iter().cloned());
	}
	Ok(all)
}

/// `line`'s rows back in date order, then by id.
fn in_order(classification: &Classification, mut line: Line) -> Line {
	line.rows
		.sort_by_cached_key(|id| (classification.get(id).map(|row| row.date), id.clone()));
	line
}

pub fn unsorted_line(
	budget: &BudgetData,
	classification: &Classification,
	period: Period,
) -> Result<(Vec<EnvelopeLine>, Line), CoreError> {
	let envelopes = unsorted(budget, classification, period)?;
	let all = in_order(
		classification,
		joined(envelopes.iter().map(|envelope| &envelope.line))?,
	);
	Ok((envelopes, all))
}

pub fn money_went(
	budget: &BudgetData,
	classification: &Classification,
	period: Period,
) -> Result<MoneyWent, CoreError> {
	let net_profit = net_profit(budget, classification, period)?;
	let unreviewed = || {
		classification
			.within(period)
			.iter()
			.filter(|row| row.is_primary() && is_unreviewed(row))
	};
	let unreviewed_out = out(unreviewed().filter(|row| row.amount.is_negative()))?;
	let unreviewed_in = into(unreviewed().filter(|row| row.amount.minor() > 0))?;
	let part = |section: &Section| Line {
		total: section.total,
		rows: section.rows.clone(),
	};
	let added = net_profit
		.added_interest
		.rows
		.iter()
		.collect::<BTreeSet<_>>();
	let spent = Line {
		total: net_profit
			.expenses
			.total
			.checked_sub(net_profit.added_interest.total)?,
		rows: net_profit
			.expenses
			.rows
			.iter()
			.filter(|id| !added.contains(id))
			.cloned()
			.collect(),
	};
	let total = in_order(
		classification,
		joined([
			&spent,
			&part(&net_profit.debt_paydown),
			&part(&net_profit.savings),
			&unreviewed_out,
		])?,
	);
	let (unsorted, unsorted_out) = unsorted_line(budget, classification, period)?;
	Ok(MoneyWent {
		spent,
		spending: sorted_categories(&net_profit.expenses),
		debt_by_account: debt_by_account(classification, period)?,
		savings: sorted_categories(&net_profit.savings),
		unreviewed_out,
		unreviewed_in,
		total,
		unsorted,
		unsorted_out,
		on_budget_loans: on_budget_loans(budget, classification, period)?,
		budget_moves: by_account(
			budget_moves(classification, period),
			|row| Some(row.account.clone()),
			into,
		)?,
		net_profit,
	})
}

/// RC-6.10: whether `account` is a loan with `balance` left in it.
fn is_loan(budget: &BudgetData, account: &AccountId, balance: Money) -> bool {
	budget
		.accounts
		.get(account)
		.is_some_and(|account| account.off_budget)
		&& placement(budget, account, balance).liability
}

/// An off-budget account on one day that moved it.
struct AccountDay {
	date: CivilDate,
	/// At the end of the day.
	balance: i128,
	/// What arrived that day from budget accounts.
	from_budget: i128,
}

/// Every off-budget account's balance day by day, read in one pass, so the
/// questions below don't each add up every row again.
struct OffBudgetBalances<'a> {
	budget: &'a BudgetData,
	accounts: BTreeMap<&'a AccountId, Vec<AccountDay>>,
}

fn money(minor: i128) -> Result<Money, CoreError> {
	i64::try_from(minor)
		.map(Money::from_minor)
		.map_err(|_| CoreError::Overflow)
}

impl<'a> OffBudgetBalances<'a> {
	fn new(budget: &'a BudgetData, classification: &'a Classification) -> Self {
		let mut accounts: BTreeMap<_, Vec<AccountDay>> = BTreeMap::new();
		for row in classification.rows().iter().filter(|row| !row.on_budget) {
			let amount = i128::from(row.amount.minor());
			let from_budget = amount > 0
				&& row
					.transfer_account
					.as_ref()
					.and_then(|account| budget.accounts.get(account))
					.is_some_and(|account| !account.off_budget);
			let days = accounts.entry(&row.account).or_default();
			let balance = days.last().map_or(0, |day| day.balance);
			if days.last().is_none_or(|day| day.date != row.date) {
				days.push(AccountDay {
					date: row.date,
					balance,
					from_budget: 0,
				});
			}
			if let Some(day) = days.last_mut() {
				day.balance += amount;
				if from_budget {
					day.from_budget += amount;
				}
			}
		}
		OffBudgetBalances { budget, accounts }
	}

	/// The last day on or before `on` that moved the account.
	fn day(days: &[AccountDay], on: CivilDate) -> Option<&AccountDay> {
		days.partition_point(|day| day.date <= on)
			.checked_sub(1)
			.and_then(|last| days.get(last))
	}

	/// What the loans that had been opened by then owe at the end of `on`, or
	/// `None` when none had.
	fn owed_on(&self, on: CivilDate) -> Result<Option<Money>, CoreError> {
		let mut owed = None;
		for (account, days) in &self.accounts {
			let Some(day) = Self::day(days, on) else {
				continue;
			};
			let balance = money(day.balance)?;
			if is_loan(self.budget, account, balance) {
				owed = Some(owed.unwrap_or(Money::ZERO).checked_sub(balance)?);
			}
		}
		Ok(owed)
	}

	/// RC-6.10: whether the account `row` pays was a loan when it was paid,
	/// with that day's transfers in from budget accounts left out of its
	/// balance.
	fn paid_a_loan(&self, row: &ClassifiedRow) -> Result<bool, CoreError> {
		let Some(account) = &row.transfer_account else {
			return Ok(false);
		};
		let paid_on = row
			.partner
			.as_ref()
			.map_or(row.date, |partner| partner.date);
		let before = self
			.accounts
			.get(account)
			.and_then(|days| Self::day(days, paid_on))
			.map_or(0, |day| {
				if day.date == paid_on {
					day.balance - day.from_budget
				} else {
					day.balance
				}
			});
		Ok(is_loan(self.budget, account, money(before)?))
	}
}

fn uncounted(
	budget: &BudgetData,
	classification: &Classification,
	balances: &OffBudgetBalances,
	period: Period,
) -> Result<Vec<UncountedPayment>, CoreError> {
	let mut groups: BTreeMap<(AccountId, Option<CategoryId>), Vec<&ClassifiedRow>> =
		BTreeMap::new();
	for row in classification.within(period) {
		let uncounted = matches!(
			row.decision,
			Decision::CapitalizedExpense | Decision::UncategorizedTransfer
		);
		if !(row.is_primary() && row.on_budget && uncounted && row.amount.is_negative()) {
			continue;
		}
		let Some(account) = row.transfer_account.clone() else {
			continue;
		};
		if balances.paid_a_loan(row)? {
			let category = row
				.category
				.clone()
				.filter(|_| row.decision == Decision::CapitalizedExpense);
			groups.entry((account, category)).or_default().push(row);
		}
	}
	let mut payments = groups
		.into_iter()
		.map(|((account, category), rows)| {
			Ok(UncountedPayment {
				account,
				envelope: envelope_line(budget, category, out(rows)?),
			})
		})
		.collect::<Result<Vec<_>, CoreError>>()?;
	largest_first(&mut payments, |payment| payment.envelope.line.total);
	Ok(payments)
}

/// RC-6.5: rows in a debt envelope that aren't transfers, net of refunds. An
/// envelope that took in more than it paid has no line.
fn misfiled(
	budget: &BudgetData,
	classification: &Classification,
	period: Period,
) -> Result<Vec<EnvelopeLine>, CoreError> {
	let rows = classification.within(period).iter().filter(|row| {
		row.is_primary()
			&& row.decision == Decision::MisfiledTransferCategory
			&& row.category.as_ref().is_some_and(|category| {
				budget.effective_category_kind(category).0 == CategoryKind::DebtPrincipal
			})
	});
	let mut lines = grouped(rows, |row| row.category.clone())
		.into_iter()
		.map(|(category, rows)| Ok(envelope_line(budget, Some(category), out(rows)?)))
		.collect::<Result<Vec<_>, CoreError>>()?;
	lines.retain(|line| line.line.total.minor() > 0);
	largest_first(&mut lines, |line| line.line.total);
	Ok(lines)
}

/// RC-6.3: the spending lines of the splits that paid each account. A split
/// that paid two loans doesn't say whose they were, so it gives none.
fn same_payment(
	classification: &Classification,
	period: Period,
) -> Result<BTreeMap<AccountId, Line>, CoreError> {
	let paid = grouped(
		rows_of_kind(classification, period, TransactionKind::DebtPrincipal),
		|row| row.parent.clone(),
	);
	let mut charges: BTreeMap<AccountId, Vec<&ClassifiedRow>> = BTreeMap::new();
	for row in rows_of_kind(classification, period, TransactionKind::Expense) {
		if row.transfer_account.is_some() {
			continue;
		}
		let Some(paid) = row.parent.as_ref().and_then(|parent| paid.get(parent)) else {
			continue;
		};
		let mut accounts = paid.iter().filter_map(|row| row.transfer_account.as_ref());
		if let Some(account) = accounts.next()
			&& accounts.all(|other| other == account)
		{
			charges.entry(account.clone()).or_default().push(row);
		}
	}
	charges
		.into_iter()
		.map(|(account, rows)| Ok((account, out(rows)?)))
		.collect()
}

fn added_interest(
	classification: &Classification,
	period: Period,
	loan: Option<&AccountId>,
) -> Result<Line, CoreError> {
	out(classification.within(period).iter().filter(|row| {
		row.decision == Decision::AddedInterest && loan.is_none_or(|loan| &row.account == loan)
	}))
}

pub fn debt_paydown(
	budget: &BudgetData,
	classification: &Classification,
	period: Period,
	day_before: CivilDate,
) -> Result<DebtPaydown, CoreError> {
	let mut same_payment = same_payment(classification, period)?;
	let by_account = debt_by_account(classification, period)?;
	let paydown = in_order(
		classification,
		joined(by_account.iter().map(|line| &line.line))?,
	);
	let folds = by_account.len() > CARD_ACCOUNTS;
	let rest = folds
		.then(|| {
			joined(by_account.iter().skip(CARD_ACCOUNTS).map(|line| &line.line))
				.map(|line| in_order(classification, line))
		})
		.transpose()?;
	let accounts = by_account
		.into_iter()
		.map(|line| {
			Ok(LoanLine {
				added_interest: added_interest(classification, period, Some(&line.account))?,
				same_payment: same_payment.remove(&line.account),
				charged_in_account: classification.within(period).iter().any(|row| {
					row.account == line.account
						&& row.decision == Decision::OffBudgetRevaluation
						&& row.amount.is_negative()
				}),
				account: line.account,
				paid: line.line,
			})
		})
		.collect::<Result<Vec<_>, CoreError>>()?;
	let balances = OffBudgetBalances::new(budget, classification);
	let owed = balances.owed_on(period.last())?;
	Ok(DebtPaydown {
		paydown,
		accounts,
		rest,
		owed: owed.unwrap_or(Money::ZERO),
		owed_before: balances.owed_on(day_before)?,
		added_interest: added_interest(classification, period, None)?,
		has_loans: owed.is_some()
			|| budget
				.accounts
				.values()
				.any(|account| !account.tombstone && is_loan(budget, &account.id, Money::ZERO)),
		on_budget_loans: on_budget_loans(budget, classification, period)?,
		uncounted: uncounted(budget, classification, &balances, period)?,
		misfiled: misfiled(budget, classification, period)?,
	})
}

/// RC-4.4: every transfer in the envelope went to an account that was a loan
/// when it was paid.
pub fn pays_only_loans(
	budget: &BudgetData,
	classification: &Classification,
	category: &CategoryId,
) -> Result<bool, CoreError> {
	let balances = OffBudgetBalances::new(budget, classification);
	let mut any = false;
	for row in classification.rows() {
		let is_transfer = row.is_primary()
			&& row.on_budget
			&& row.category.as_ref() == Some(category)
			&& row
				.transfer_account
				.as_ref()
				.and_then(|account| budget.accounts.get(account))
				.is_some_and(|account| account.off_budget);
		if !is_transfer {
			continue;
		}
		if !balances.paid_a_loan(row)? {
			return Ok(false);
		}
		any = true;
	}
	Ok(any)
}

/// RC-4.3: how many of the envelope's rows aren't transfers, and so stay
/// spending whatever kind it takes.
pub fn purchases_in(classification: &Classification, category: &CategoryId) -> usize {
	classification
		.rows()
		.iter()
		.filter(|row| {
			row.is_primary()
				&& row.category.as_ref() == Some(category)
				&& matches!(
					row.decision,
					Decision::Expense | Decision::MisfiledTransferCategory
				)
		})
		.count()
}

/// The rows behind one of a card's lines, by date then id.
pub fn card_rows(
	budget: &BudgetData,
	classification: &Classification,
	period: Period,
	line: &CardLine,
) -> Result<Vec<TransactionId>, CoreError> {
	let of = |lines: Vec<AccountLine>, account: &AccountId| {
		lines
			.into_iter()
			.find(|line| &line.account == account)
			.map(|line| line.line.rows)
			.unwrap_or_default()
	};
	let envelope = |lines: Vec<EnvelopeLine>, category: &CategoryId| {
		lines
			.into_iter()
			.find(|line| line.category.as_ref() == Some(category))
			.map(|line| line.line.rows)
			.unwrap_or_default()
	};
	Ok(match line {
		CardLine::Total => money_went(budget, classification, period)?.total.rows,
		CardLine::Spending => money_went(budget, classification, period)?.spent.rows,
		CardLine::UnreviewedOut => {
			money_went(budget, classification, period)?
				.unreviewed_out
				.rows
		}
		CardLine::UnreviewedIn => {
			money_went(budget, classification, period)?
				.unreviewed_in
				.rows
		}
		CardLine::Unsorted(None) => unsorted_line(budget, classification, period)?.1.rows,
		CardLine::Unsorted(Some(category)) => {
			envelope(unsorted(budget, classification, period)?, category)
		}
		CardLine::OnBudgetLoan(account) => {
			of(on_budget_loans(budget, classification, period)?, account)
		}
		CardLine::BudgetMoves(account) => budget_moves(classification, period)
			.filter(|row| &row.account == account)
			.map(|row| row.id.clone())
			.collect(),
		CardLine::DebtTo(account) => of(debt_by_account(classification, period)?, account),
		CardLine::DebtToOthers => {
			let rest = debt_by_account(classification, period)?;
			let rest = joined(rest.iter().skip(CARD_ACCOUNTS).map(|line| &line.line))?;
			in_order(classification, rest).rows
		}
		CardLine::SamePayment(account) => same_payment(classification, period)?
			.remove(account)
			.map(|line| line.rows)
			.unwrap_or_default(),
		CardLine::AddedInterest(loan) => {
			added_interest(classification, period, loan.as_ref())?.rows
		}
		CardLine::Uncounted { account, category } => {
			let balances = OffBudgetBalances::new(budget, classification);
			uncounted(budget, classification, &balances, period)?
				.into_iter()
				.find(|payment| {
					&payment.account == account && &payment.envelope.category == category
				})
				.map(|payment| payment.envelope.line.rows)
				.unwrap_or_default()
		}
		CardLine::Misfiled(category) => {
			envelope(misfiled(budget, classification, period)?, category)
		}
	})
}
