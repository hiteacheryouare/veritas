//! v39, docs/finance/statements.md ST-11 and migration.md MIG-11: an
//! account's type, its sentence, and the wizard's Accounts step.

use veritas_domain::{AccountId, CivilDate, CoreError};
use veritas_session::account_type::{self as core, AccountTypeView};

use crate::FfiError;
use crate::budget::civil_date;
use crate::session::Session;

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum AccountType {
	Cash,
	Credit,
	InvestmentOrOtherAsset,
	Loan,
}

impl From<core::AccountType> for AccountType {
	fn from(value: core::AccountType) -> Self {
		match value {
			core::AccountType::Cash => AccountType::Cash,
			core::AccountType::Credit => AccountType::Credit,
			core::AccountType::InvestmentOrOtherAsset => AccountType::InvestmentOrOtherAsset,
			core::AccountType::Loan => AccountType::Loan,
		}
	}
}

impl From<AccountType> for core::AccountType {
	fn from(value: AccountType) -> Self {
		match value {
			AccountType::Cash => core::AccountType::Cash,
			AccountType::Credit => core::AccountType::Credit,
			AccountType::InvestmentOrOtherAsset => core::AccountType::InvestmentOrOtherAsset,
			AccountType::Loan => core::AccountType::Loan,
		}
	}
}

/// One ST-11.8 line: a label and a positive magnitude in minor units.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct MovedIntoLine {
	pub label: String,
	pub amount: i64,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct AccountTypeInfo {
	pub account_id: String,
	pub name: String,
	pub balance: i64,
	pub off_budget: bool,
	pub account_type: AccountType,
	pub title: String,
	pub group_title: String,
	/// ST-11.2's sentence.
	pub sentence: String,
	/// ST-11.2's reason line.
	pub reason: String,
	/// ST-11.5's line, for an on-budget account with loan details.
	pub on_budget_loan_line: Option<String>,
	/// Actual's own `accounts.type` text, a plain fact (MIG-11.1).
	pub actual_type: Option<String>,
	/// The two types on the account's budget side (ST-11.4).
	pub choices: Vec<AccountType>,
	/// ST-11.8, for an off-budget account; empty when all are zero.
	pub moved_into: Vec<MovedIntoLine>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct PendingAccountType {
	pub account_id: String,
	pub account_type: AccountType,
}

/// One row of the wizard's Accounts step (MIG-11.1).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct MigrationAccount {
	/// The type with no pending change applied.
	pub detected: AccountTypeInfo,
	/// The type with the pending change applied.
	pub chosen: AccountTypeInfo,
	/// MIG-11.4's Confirm line, when the type changed.
	pub change_line: Option<String>,
}

pub(crate) fn info(view: &AccountTypeView, moved: core::MovedInto) -> AccountTypeInfo {
	let mut moved_into = Vec::new();
	if view.off_budget && !moved.is_empty() {
		let lines = [
			("Debt paydown", moved.debt_paydown, true),
			("Savings", moved.savings, true),
			("Expenses", moved.expenses, true),
			("Income", moved.income, false),
			("Unreviewed transfers", moved.unreviewed, false),
		];
		for (label, amount, always) in lines {
			if always || amount != veritas_domain::Money::ZERO {
				moved_into.push(MovedIntoLine {
					label: label.to_owned(),
					amount: amount.minor(),
				});
			}
		}
	}
	AccountTypeInfo {
		account_id: view.account.to_string(),
		name: view.name.clone(),
		balance: view.balance.minor(),
		off_budget: view.off_budget,
		account_type: view.account_type.into(),
		title: view.account_type.title().to_owned(),
		group_title: view.account_type.group_title().to_owned(),
		sentence: view.account_type.sentence().to_owned(),
		reason: core::reason_text(view.rule).to_owned(),
		on_budget_loan_line: (!view.off_budget && view.has_loan_details)
			.then(|| core::ON_BUDGET_LOAN_LINE.to_owned()),
		actual_type: view.actual_type.clone(),
		choices: core::AccountType::choices(view.off_budget)
			.into_iter()
			.map(Into::into)
			.collect(),
		moved_into,
	}
}

pub(crate) fn pins(
	pending: &[PendingAccountType],
) -> Vec<(AccountId, veritas_session::account_type::AccountType)> {
	pending
		.iter()
		.map(|pin| {
			(
				AccountId::new(pin.account_id.as_str()),
				pin.account_type.into(),
			)
		})
		.collect()
}

fn parse_today(today: &str) -> Result<CivilDate, CoreError> {
	civil_date(today).map_err(|_| CoreError::Invalid("That date isn't valid.".to_owned()))
}

#[uniffi::export]
impl Session {
	/// v39, ST-11: one account's type, sentence and reason line. `today` is
	/// the local date, `YYYY-MM-DD`.
	pub fn account_type(
		&self,
		account_id: String,
		today: String,
	) -> Result<AccountTypeInfo, FfiError> {
		self.core.call(|session| {
			let today = parse_today(&today)?;
			session.with_sheet_and_classification(today, |data, _, classification| {
				let id = AccountId::new(account_id.as_str());
				let view = core::view(data, classification, today, &id)?;
				let moved = core::moved_into(classification, &id, today)?;
				Ok(info(&view, moved))
			})
		})
	}

	/// v39, MIG-11.1: every open account's detected type and the type with
	/// the pending changes applied. Writes nothing.
	pub fn migration_accounts(
		&self,
		today: String,
		pending: Vec<PendingAccountType>,
	) -> Result<Vec<MigrationAccount>, FfiError> {
		self.core.call(|session| {
			let today = parse_today(&today)?;
			let pins = pins(&pending);
			session.with_sheet_and_classification(today, |data, _, classification| {
				let patched = core::pinned(data, &pins);
				let detected = core::views(data, classification, today)?;
				let chosen = core::views(&patched, classification, today)?;
				Ok(detected
					.iter()
					.zip(&chosen)
					.map(|(detected, chosen)| {
						let changed = pins.iter().any(|(id, _)| *id == detected.account)
							&& chosen.account_type != detected.account_type;
						MigrationAccount {
							detected: info(detected, core::MovedInto::default()),
							chosen: info(chosen, core::MovedInto::default()),
							change_line: changed.then(|| {
								format!(
									"{} changes from {} to {} and is listed under {}.",
									chosen.name,
									detected.account_type.title(),
									chosen.account_type.title(),
									chosen.account_type.group_title()
								)
							}),
						}
					})
					.collect())
			})
		})
	}
}
