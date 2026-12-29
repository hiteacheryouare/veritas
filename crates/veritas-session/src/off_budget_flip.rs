//! ST-11.6's confirm for the budget flag (docs/finance/statements.md): what
//! flipping an account's `offbudget` does to how all of history is counted.
//! The flip is `accounts::set_off_budget` and nothing else, so the preview
//! applies that write and classifies again, as `kinds::kind_change_preview`
//! does for a category's kind.

use std::collections::{BTreeMap, HashMap, HashSet};

use veritas_domain::{
	AccountId, BudgetData, CategoryId, CategoryKind, CivilDate, CoreError, Money, TransactionId,
	YearMonth,
};
use veritas_reports::{
	Classification, ClassifiedRow, Decision, Leg, NetProfit, Period, classify, is_unreviewed,
	net_profit,
};

use crate::accounts::{live_account, set_off_budget};
use crate::migration::last_complete_month;
use crate::writes::applied;

/// What a changed primary leg is counted as afterwards, by ST-10.1's report
/// names where the report has one.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum FlipOutcome {
	Income,
	Expenses,
	DebtPaydown,
	Savings,
	UnreviewedTransfers,
	BudgetTransfers,
	OffBudgetTransfers,
	Adjustments,
	StartingBalances,
}

/// One line of the confirm: `rows` primary legs, all of one sort and one
/// outcome. A pair counts once.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FlipChange {
	/// A transfer row ("moves between accounts"), as against any other entry.
	pub transfer: bool,
	pub outcome: FlipOutcome,
	pub rows: u32,
	/// The rows' amounts added up without their signs.
	pub amount: Money,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FlipReport {
	Income,
	Expenses,
	NetProfit,
	DebtPaydown,
	Savings,
	NetCashFlow,
	UnreviewedTransfers,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FlipEffect {
	pub report: FlipReport,
	pub before: Money,
	pub after: Money,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct OffBudgetFlip {
	pub account: AccountId,
	pub name: String,
	/// Where the account goes: `true` is "Move Off Budget".
	pub to_off_budget: bool,
	/// Every row whose decision, leg or flags change, both legs of a pair.
	pub rows_changed: u32,
	pub changes: Vec<FlipChange>,
	/// Categorized rows of the account: they stop counting in their
	/// envelopes when it goes off budget, and start when it comes on.
	pub envelope_entries: u32,
	pub envelope_amount: Money,
	/// Savings moving on budget with its interest on, or with some already
	/// recorded (INT-6.12).
	pub interest: Option<FlipInterest>,
	/// The latest complete month, the one the effects are for.
	pub month: YearMonth,
	pub effects: Vec<FlipEffect>,
}

/// The interest rows that become income.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FlipInterest {
	pub rows: u32,
	pub amount: Money,
	/// The envelope they go to unless another is chosen. `None` when none is
	/// named for interest, and one has to be.
	pub category: Option<CategoryId>,
}

impl OffBudgetFlip {
	pub fn needs_confirm(&self) -> bool {
		let chooses = self
			.interest
			.as_ref()
			.is_some_and(|interest| interest.category.is_none());
		self.rows_changed > 0 || self.envelope_entries > 0 || chooses
	}
}

pub fn off_budget_flip_preview(
	data: &BudgetData,
	before: &Classification,
	account: &AccountId,
	today: CivilDate,
	interest_category: Option<&CategoryId>,
) -> Result<OffBudgetFlip, CoreError> {
	let current = live_account(data, account)?;
	let to_off_budget = !current.off_budget;
	let category = interest_category
		.cloned()
		.or_else(|| crate::interest::interest_category(data));
	// Any income envelope gives the same figures.
	let counted = category.clone().or_else(|| {
		let mut categories = data.categories.values();
		categories
			.find(|category| {
				!category.tombstone && data.category_kind(&category.id) == CategoryKind::Income
			})
			.map(|category| category.id.clone())
	});
	let after_data = applied(
		data,
		&set_off_budget(data, account, to_off_budget, counted.as_ref(), today)?,
	);
	let after = classify(&after_data);

	let was: HashMap<&TransactionId, &ClassifiedRow> =
		before.rows().iter().map(|row| (&row.id, row)).collect();
	let changed: Vec<&ClassifiedRow> = after
		.rows()
		.iter()
		.filter(|row| {
			was.get(&row.id).is_some_and(|old| {
				(old.decision, old.leg, old.flags) != (row.decision, row.leg, row.flags)
			})
		})
		.collect();
	let primaries: HashSet<&TransactionId> = changed
		.iter()
		.filter(|row| row.is_primary())
		.map(|row| &row.id)
		.collect();

	// Keyed on `entry`, not `transfer`, so that within one outcome transfers
	// sort before entries (ST-11.6.2).
	let mut lines: BTreeMap<(FlipOutcome, bool), (u32, Money)> = BTreeMap::new();
	for row in changed.iter().filter(|row| row.leg == Leg::Primary) {
		let partner_counted = row
			.partner
			.as_ref()
			.is_some_and(|partner| primaries.contains(&partner.id) && partner.id < row.id);
		if partner_counted {
			continue;
		}
		let (rows, amount) = lines
			.entry((outcome(row), row.transfer_account.is_none()))
			.or_insert((0, Money::ZERO));
		*rows += 1;
		*amount = amount.checked_add(row.amount.checked_abs()?)?;
	}
	let changes = lines
		.into_iter()
		.map(|((outcome, entry), (rows, amount))| FlipChange {
			transfer: !entry,
			outcome,
			rows,
			amount,
		})
		.collect();

	let mut envelope_entries = 0;
	let mut envelope_amount = Money::ZERO;
	let filed = if to_off_budget { before } else { &after };
	for row in filed
		.rows()
		.iter()
		.filter(|row| row.account == *account && row.category.is_some())
	{
		envelope_entries += 1;
		envelope_amount = envelope_amount.checked_add(row.amount.checked_abs()?)?;
	}

	let month = last_complete_month(today)?;
	let period = Period::month(month);
	let figures_before = net_profit(data, before, period)?;
	let figures_after = net_profit(&after_data, &after, period)?;

	Ok(OffBudgetFlip {
		account: account.clone(),
		name: current.name.clone(),
		to_off_budget,
		rows_changed: u32::try_from(changed.len()).unwrap_or(u32::MAX),
		changes,
		envelope_entries,
		envelope_amount,
		interest: (!to_off_budget)
			.then(|| flip_interest(data, account, category))
			.transpose()?
			.flatten(),
		month,
		effects: effects(&figures_before, &figures_after),
	})
}

fn flip_interest(
	data: &BudgetData,
	account: &AccountId,
	category: Option<CategoryId>,
) -> Result<Option<FlipInterest>, CoreError> {
	let rows: Vec<_> = crate::interest::booked_rows(data, account).collect();
	let on = data
		.tracked_interest(account)
		.is_some_and(|settings| !settings.is_loan());
	if rows.is_empty() && !on {
		return Ok(None);
	}
	Ok(Some(FlipInterest {
		rows: u32::try_from(rows.len()).unwrap_or(u32::MAX),
		amount: Money::checked_sum(rows.iter().map(|row| row.amount))?,
		category,
	}))
}

fn effects(before: &NetProfit, after: &NetProfit) -> Vec<FlipEffect> {
	let figure = |report: FlipReport, pick: fn(&NetProfit) -> Money| FlipEffect {
		report,
		before: pick(before),
		after: pick(after),
	};
	vec![
		figure(FlipReport::Income, |report| report.income.total),
		figure(FlipReport::Expenses, |report| report.expenses.total),
		figure(FlipReport::NetProfit, |report| report.net_profit.total),
		figure(FlipReport::DebtPaydown, |report| report.debt_paydown.total),
		figure(FlipReport::Savings, |report| report.savings.total),
		figure(FlipReport::NetCashFlow, |report| report.net_cash_flow.total),
		figure(FlipReport::UnreviewedTransfers, |report| {
			report.unreviewed.total
		}),
	]
}

fn outcome(row: &ClassifiedRow) -> FlipOutcome {
	if is_unreviewed(row) {
		return FlipOutcome::UnreviewedTransfers;
	}
	match row.decision {
		Decision::Income | Decision::CapitalizedIncome => FlipOutcome::Income,
		Decision::AddedInterest
		| Decision::Expense
		| Decision::CapitalizedExpense
		| Decision::MisfiledTransferCategory
		| Decision::Uncategorized => FlipOutcome::Expenses,
		Decision::DebtPrincipalTransfer => FlipOutcome::DebtPaydown,
		Decision::SavingsTransfer => FlipOutcome::Savings,
		Decision::OnBudgetTransfer => FlipOutcome::BudgetTransfers,
		Decision::OffBudgetTransfer | Decision::UncategorizedTransfer => {
			FlipOutcome::OffBudgetTransfers
		}
		Decision::Reconciliation | Decision::OffBudgetInterest | Decision::OffBudgetRevaluation => {
			FlipOutcome::Adjustments
		}
		Decision::StartingBalance => FlipOutcome::StartingBalances,
	}
}
