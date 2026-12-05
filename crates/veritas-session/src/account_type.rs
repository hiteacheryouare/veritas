//! docs/finance/statements.md ST-11: an account's type is derived from the
//! ST-9.1 side and Actual's `offbudget` flag, and choosing one pins the side.

use veritas_domain::{
	AccountId, AccountKind, AccountMeta, AccountMetaRow, BudgetData, CivilDate, CoreError, Money,
	Row,
};
use veritas_reports::{Classification, Decision, Period, PlacementRule, account_balances};

use crate::accounts::live_account;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AccountType {
	Cash,
	Credit,
	InvestmentOrOtherAsset,
	Loan,
}

impl AccountType {
	pub fn of(off_budget: bool, liability: bool) -> AccountType {
		match (off_budget, liability) {
			(false, false) => AccountType::Cash,
			(false, true) => AccountType::Credit,
			(true, false) => AccountType::InvestmentOrOtherAsset,
			(true, true) => AccountType::Loan,
		}
	}

	pub fn off_budget(self) -> bool {
		matches!(
			self,
			AccountType::InvestmentOrOtherAsset | AccountType::Loan
		)
	}

	pub fn title(self) -> &'static str {
		match self {
			AccountType::Cash => "Cash",
			AccountType::Credit => "Credit",
			AccountType::InvestmentOrOtherAsset => "Investment or other asset",
			AccountType::Loan => "Loan",
		}
	}

	/// The ST-9.2 sidebar heading.
	pub fn group_title(self) -> &'static str {
		match self {
			AccountType::Cash => "Cash",
			AccountType::Credit => "Credit",
			AccountType::InvestmentOrOtherAsset => "Investments & Other assets",
			AccountType::Loan => "Loans",
		}
	}

	/// ST-11.2's sentences, word for word.
	pub fn sentence(self) -> &'static str {
		match self {
			AccountType::Cash => {
				"Counts as budget cash, and moving money to another budget account is never an expense."
			}
			AccountType::Credit => {
				"A debt inside your budget: charges are Expenses when you make them, and paying it from another budget account is moving money, not Debt paydown."
			}
			AccountType::InvestmentOrOtherAsset => {
				"An asset outside your budget: money you move into it is Savings only under a savings category."
			}
			AccountType::Loan => {
				"A debt outside your budget: a payment into it is Debt paydown only under a debt principal category."
			}
		}
	}

	/// The two types on one side of the budget (ST-11.4).
	pub fn choices(off_budget: bool) -> [AccountType; 2] {
		if off_budget {
			[AccountType::InvestmentOrOtherAsset, AccountType::Loan]
		} else {
			[AccountType::Cash, AccountType::Credit]
		}
	}

	pub fn kind(self) -> AccountKind {
		match self {
			AccountType::Cash | AccountType::InvestmentOrOtherAsset => AccountKind::Asset,
			AccountType::Credit | AccountType::Loan => AccountKind::Liability,
		}
	}
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AccountTypeView {
	pub account: AccountId,
	pub name: String,
	pub balance: Money,
	pub off_budget: bool,
	pub account_type: AccountType,
	pub rule: PlacementRule,
	pub has_loan_details: bool,
	/// Actual's own `accounts.type` text, shown as a plain fact (MIG-11.1).
	pub actual_type: Option<String>,
}

/// ST-11.8's figures, positive magnitudes over the last 12 months.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct MovedInto {
	pub debt_paydown: Money,
	pub savings: Money,
	pub expenses: Money,
	pub income: Money,
	pub unreviewed: Money,
}

impl MovedInto {
	pub fn is_empty(&self) -> bool {
		[
			self.debt_paydown,
			self.savings,
			self.expenses,
			self.income,
			self.unreviewed,
		]
		.iter()
		.all(|amount| *amount == Money::ZERO)
	}
}

/// ST-11.2's reason line.
pub fn reason_text(rule: PlacementRule) -> &'static str {
	match rule {
		PlacementRule::Pinned => "Set by you.",
		PlacementRule::LoanDetails => "It has loan details.",
		PlacementRule::NegativeBalance => "Its balance is below zero.",
		PlacementRule::Nothing => "Nothing marks it as a debt.",
	}
}

/// ST-11.5: an on-budget account with loan details.
pub const ON_BUDGET_LOAN_LINE: &str = "Payments into it are moving money, not Debt paydown. Move it off budget to count them as Debt paydown.";

fn has_loan_details(data: &BudgetData, id: &AccountId) -> bool {
	data.account_meta.get(id).is_some_and(|meta| {
		meta.loan_rate_bps.is_some() || meta.loan_payment.is_some() || meta.lender.is_some()
	})
}

/// Every live, open account in the sidebar's order, with its type.
pub fn views(
	data: &BudgetData,
	classification: &Classification,
	today: CivilDate,
) -> Result<Vec<AccountTypeView>, CoreError> {
	let mut out = Vec::new();
	for line in account_balances(data, classification, today)? {
		let Some(account) = data.accounts.get(&line.account) else {
			continue;
		};
		if account.tombstone || account.closed {
			continue;
		}
		let placed = veritas_reports::placement(data, &account.id, line.balance);
		out.push(AccountTypeView {
			account: account.id.clone(),
			name: account.name.clone(),
			balance: line.balance,
			off_budget: account.off_budget,
			account_type: AccountType::of(account.off_budget, placed.liability),
			rule: placed.rule,
			has_loan_details: has_loan_details(data, &account.id),
			actual_type: data.account_types.get(&account.id).cloned(),
		});
	}
	Ok(out)
}

pub fn view(
	data: &BudgetData,
	classification: &Classification,
	today: CivilDate,
	id: &AccountId,
) -> Result<AccountTypeView, CoreError> {
	live_account(data, id)?;
	views(data, classification, today)?
		.into_iter()
		.find(|view| &view.account == id)
		.ok_or_else(|| CoreError::Invalid("That account is closed.".to_owned()))
}

/// ST-11.4: one upsert of `kind`, loan fields kept. Only the two types on the
/// account's own budget side are offered.
pub fn set_account_type(
	data: &BudgetData,
	id: &AccountId,
	account_type: AccountType,
) -> Result<Vec<Row>, CoreError> {
	let account = live_account(data, id)?;
	if account_type.off_budget() != account.off_budget {
		return Err(CoreError::Invalid(
			"That type is for the other side of the budget. Move the account first.".to_owned(),
		));
	}
	Ok(vec![Row::AccountMeta(AccountMetaRow {
		account: id.clone(),
		meta: AccountMeta {
			kind: Some(account_type.kind()),
			..data.account_meta.get(id).cloned().unwrap_or_default()
		},
	})])
}

/// A copy of the budget with the pending types pinned (MIG-11.3).
pub fn pinned(data: &BudgetData, pins: &[(AccountId, AccountType)]) -> BudgetData {
	let mut copy = data.clone();
	for (id, account_type) in pins {
		let meta = copy.account_meta.entry(id.clone()).or_default();
		meta.kind = Some(account_type.kind());
	}
	copy
}

/// ST-11.8 over the 12 calendar months ending with today's.
pub fn moved_into(
	classification: &Classification,
	id: &AccountId,
	today: CivilDate,
) -> Result<MovedInto, CoreError> {
	let window = Period::new(today.year_month().offset(-11)?.first_day(), today)?;
	let mut sums = [Money::ZERO; 5];
	for row in classification.rows().iter().filter(|row| {
		row.is_primary() && row.transfer_account.as_ref() == Some(id) && window.contains(row.date)
	}) {
		let slot = match row.decision {
			Decision::DebtPrincipalTransfer => 0,
			Decision::SavingsTransfer => 1,
			Decision::CapitalizedExpense => 2,
			Decision::CapitalizedIncome => 3,
			Decision::UncategorizedTransfer => 4,
			_ => continue,
		};
		sums[slot] = sums[slot].checked_add(row.amount)?;
	}
	Ok(MovedInto {
		debt_paydown: sums[0].checked_neg()?,
		savings: sums[1].checked_neg()?,
		expenses: sums[2].checked_neg()?,
		income: sums[3],
		unreviewed: sums[4].checked_neg()?,
	})
}

#[cfg(test)]
mod tests {
	use veritas_domain::{Account, BudgetType, SplitRole, Transaction, TransactionId};
	use veritas_reports::classify;

	use super::*;

	fn today() -> CivilDate {
		CivilDate::new(2026, 11, 22).unwrap()
	}

	fn account(data: &mut BudgetData, id: &str, off_budget: bool, balance: i64, meta: AccountMeta) {
		let account_id = AccountId::new(id);
		data.accounts.insert(
			account_id.clone(),
			Account {
				id: account_id.clone(),
				name: id.to_owned(),
				off_budget,
				closed: false,
				group: None,
				sort_order: data.accounts.len() as f64,
				tombstone: false,
				last_reconciled: None,
			},
		);
		data.account_meta.insert(account_id.clone(), meta);
		if balance != 0 {
			let transaction = TransactionId::new(format!("{id}-open"));
			data.transactions.insert(
				transaction.clone(),
				Transaction {
					id: transaction,
					account: account_id,
					date: CivilDate::new(2026, 1, 1).unwrap(),
					amount: Money::from_minor(balance),
					payee: None,
					imported_payee: None,
					category: None,
					notes: None,
					cleared: true,
					reconciled: false,
					split: SplitRole::None,
					transfer: None,
					schedule: None,
					starting_balance: true,
					sort_order: 0.0,
					tombstone: false,
					split_error: None,
				},
			);
		}
	}

	fn type_of(data: &BudgetData, id: &str) -> (AccountType, PlacementRule) {
		let view = view(data, &classify(data), today(), &AccountId::new(id)).unwrap();
		(view.account_type, view.rule)
	}

	fn loan_details() -> AccountMeta {
		AccountMeta {
			loan_rate_bps: Some(500),
			..AccountMeta::default()
		}
	}

	#[test]
	fn a_loan_is_a_loan_at_zero_and_when_overpaid() {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		account(&mut data, "deferred", true, 0, loan_details());
		account(&mut data, "overpaid", true, 5_000, loan_details());
		assert_eq!(
			type_of(&data, "deferred"),
			(AccountType::Loan, PlacementRule::LoanDetails)
		);
		assert_eq!(
			type_of(&data, "overpaid"),
			(AccountType::Loan, PlacementRule::LoanDetails)
		);
	}

	#[test]
	fn a_balance_alone_decides_until_the_user_pins_it() {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		account(&mut data, "owed", true, -400_000, AccountMeta::default());
		assert_eq!(
			type_of(&data, "owed"),
			(AccountType::Loan, PlacementRule::NegativeBalance)
		);
		let rows = set_account_type(
			&data,
			&AccountId::new("owed"),
			AccountType::InvestmentOrOtherAsset,
		)
		.unwrap();
		data.account_meta.insert(
			AccountId::new("owed"),
			match &rows[0] {
				Row::AccountMeta(row) => row.meta.clone(),
				other => panic!("{other:?}"),
			},
		);
		assert_eq!(
			type_of(&data, "owed"),
			(AccountType::InvestmentOrOtherAsset, PlacementRule::Pinned)
		);
	}

	#[test]
	fn an_on_budget_account_with_loan_details_is_credit() {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		account(&mut data, "student", false, 38_550, loan_details());
		assert_eq!(
			type_of(&data, "student"),
			(AccountType::Credit, PlacementRule::LoanDetails)
		);
	}

	#[test]
	fn the_other_budget_sides_types_are_refused_and_loan_fields_are_kept() {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		account(&mut data, "chk", false, 100, AccountMeta::default());
		account(&mut data, "loan", true, -100, loan_details());
		assert!(set_account_type(&data, &AccountId::new("chk"), AccountType::Loan).is_err());
		let rows = set_account_type(&data, &AccountId::new("loan"), AccountType::Loan).unwrap();
		let Row::AccountMeta(row) = &rows[0] else {
			panic!("one account meta row");
		};
		assert_eq!(row.meta.kind, Some(AccountKind::Liability));
		assert_eq!(row.meta.loan_rate_bps, Some(500));
	}
}
