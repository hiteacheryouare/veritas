//! v52, docs/finance/statements.md ST-11.6: what flipping an account's
//! budget flag does to how history is counted. The shell words it.

use veritas_domain::{AccountId, Money};
use veritas_session::off_budget_flip::{self as core, OffBudgetFlip};

use crate::budget::civil_date;
use crate::session::Session;
use crate::{FfiError, Month};

/// What a changed primary leg is counted as afterwards. The first seven are
/// ST-10.1's Net Profit names, `budgetTransfers` and `offBudgetTransfers` are
/// transfers that count in no total.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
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

impl From<core::FlipOutcome> for FlipOutcome {
	fn from(value: core::FlipOutcome) -> Self {
		match value {
			core::FlipOutcome::Income => FlipOutcome::Income,
			core::FlipOutcome::Expenses => FlipOutcome::Expenses,
			core::FlipOutcome::DebtPaydown => FlipOutcome::DebtPaydown,
			core::FlipOutcome::Savings => FlipOutcome::Savings,
			core::FlipOutcome::UnreviewedTransfers => FlipOutcome::UnreviewedTransfers,
			core::FlipOutcome::BudgetTransfers => FlipOutcome::BudgetTransfers,
			core::FlipOutcome::OffBudgetTransfers => FlipOutcome::OffBudgetTransfers,
			core::FlipOutcome::Adjustments => FlipOutcome::Adjustments,
			core::FlipOutcome::StartingBalances => FlipOutcome::StartingBalances,
		}
	}
}

/// One line of the confirm: `rows` primary legs of one sort ending up as one
/// outcome. `amount` adds the rows' amounts without their signs, in minor
/// units.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct OffBudgetFlipChange {
	/// A transfer row ("moves between accounts") as against any other entry.
	pub transfer: bool,
	pub outcome: FlipOutcome,
	pub rows: u32,
	pub amount: i64,
}

/// A Net Profit screen line (ST-10.1).
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum FlipReport {
	Income,
	Expenses,
	NetProfit,
	DebtPaydown,
	Savings,
	NetCashFlow,
	UnreviewedTransfers,
}

impl From<core::FlipReport> for FlipReport {
	fn from(value: core::FlipReport) -> Self {
		match value {
			core::FlipReport::Income => FlipReport::Income,
			core::FlipReport::Expenses => FlipReport::Expenses,
			core::FlipReport::NetProfit => FlipReport::NetProfit,
			core::FlipReport::DebtPaydown => FlipReport::DebtPaydown,
			core::FlipReport::Savings => FlipReport::Savings,
			core::FlipReport::NetCashFlow => FlipReport::NetCashFlow,
			core::FlipReport::UnreviewedTransfers => FlipReport::UnreviewedTransfers,
		}
	}
}

/// One line's figure for the latest complete month before and after, CLS-6
/// figures in minor units. Every line is listed, changed or not.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct OffBudgetFlipEffect {
	pub report: FlipReport,
	pub before: i64,
	pub after: i64,
}

/// v87. The interest rows that become income, `amount` in all. Both are 0
/// when interest is on and there is none yet.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct OffBudgetFlipInterest {
	pub rows: u32,
	pub amount: i64,
	/// The income envelope to offer first, `nil` when the person has to choose.
	pub category_id: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct OffBudgetFlipPreview {
	pub account_id: String,
	pub account_name: String,
	/// Where the account goes: `true` is "Move Off Budget".
	pub to_off_budget: bool,
	/// False when no row changes, no categorized entry is affected and nobody
	/// has to choose where interest goes: the flip is written without a confirm.
	pub needs_confirm: bool,
	/// Rows whose kind, leg or flags change, both legs of a pair.
	pub rows_changed: u32,
	pub changes: Vec<OffBudgetFlipChange>,
	/// Categorized entries of the account, which stop counting in their
	/// envelopes going off budget and start going on, and their amounts
	/// without signs.
	pub envelope_entries: u32,
	pub envelope_amount: i64,
	/// v87, INT-6.12: set when savings with its interest on, or with some
	/// recorded, moves on budget.
	pub interest: Option<OffBudgetFlipInterest>,
	/// The latest complete month, the one `effects` is for.
	pub month: Month,
	pub effects: Vec<OffBudgetFlipEffect>,
}

fn minor(money: Money) -> i64 {
	money.minor()
}

impl From<OffBudgetFlip> for OffBudgetFlipPreview {
	fn from(flip: OffBudgetFlip) -> Self {
		OffBudgetFlipPreview {
			needs_confirm: flip.needs_confirm(),
			account_id: flip.account.to_string(),
			account_name: flip.name,
			to_off_budget: flip.to_off_budget,
			rows_changed: flip.rows_changed,
			changes: flip
				.changes
				.into_iter()
				.map(|change| OffBudgetFlipChange {
					transfer: change.transfer,
					outcome: change.outcome.into(),
					rows: change.rows,
					amount: minor(change.amount),
				})
				.collect(),
			envelope_entries: flip.envelope_entries,
			envelope_amount: minor(flip.envelope_amount),
			interest: flip.interest.map(|interest| OffBudgetFlipInterest {
				rows: interest.rows,
				amount: minor(interest.amount),
				category_id: interest.category.map(|id| id.to_string()),
			}),
			month: flip.month.into(),
			effects: flip
				.effects
				.into_iter()
				.map(|effect| OffBudgetFlipEffect {
					report: effect.report.into(),
					before: minor(effect.before),
					after: minor(effect.after),
				})
				.collect(),
		}
	}
}

#[uniffi::export]
impl Session {
	/// v52, ST-11.6: what `setAccountOffBudget` would change if the account
	/// moved to the other side of the budget, over all of history. Writes
	/// nothing. `today` is the local date, `YYYY-MM-DD`, and decides the
	/// latest complete month. Errors as the command would.
	pub fn off_budget_flip_preview(
		&self,
		account_id: String,
		today: String,
	) -> Result<OffBudgetFlipPreview, FfiError> {
		self.core.call(|session| {
			let today = civil_date(&today)?;
			session
				.with_classification(|data, classification| {
					core::off_budget_flip_preview(
						data,
						classification,
						&AccountId::new(account_id.as_str()),
						today,
						None,
					)
				})
				.map(Into::into)
		})
	}
}
