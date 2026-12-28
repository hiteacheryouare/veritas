//! docs/finance/statements.md ST-11: an account's type is derived from the
//! ST-9.1 side and Actual's `offbudget` flag, and choosing one pins the side.

use veritas_domain::{
	AccountId, AccountKind, AccountLabel, AccountMeta, AccountMetaRow, BudgetData, CivilDate,
	CoreError, Money, Row,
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
			AccountType::InvestmentOrOtherAsset => "Investments & other assets",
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
				"An asset outside your budget: money you move into it is Savings only under a savings envelope."
			}
			AccountType::Loan => {
				"A debt outside your budget: a payment into it is Debt paydown only under a debt paydown envelope."
			}
		}
	}

	pub fn kind(self) -> AccountKind {
		match self {
			AccountType::Cash | AccountType::InvestmentOrOtherAsset => AccountKind::Asset,
			AccountType::Credit | AccountType::Loan => AccountKind::Liability,
		}
	}
}

impl AccountType {
	pub fn of_label(label: AccountLabel) -> AccountType {
		AccountType::of(label.off_budget(), label.kind() == AccountKind::Liability)
	}
}

/// ST-11.10.1's label, as the picker and the headline show it.
pub fn label_title(label: AccountLabel) -> &'static str {
	match label {
		AccountLabel::Checking => "Checking",
		AccountLabel::Savings => "Savings",
		AccountLabel::Cash => "Cash",
		AccountLabel::CreditCard => "Credit card",
		AccountLabel::LineOfCredit => "Line of credit",
		AccountLabel::Brokerage => "Brokerage",
		AccountLabel::Retirement => "Retirement",
		AccountLabel::House => "House",
		AccountLabel::Vehicle => "Vehicle",
		AccountLabel::OtherAsset => "Other asset",
		AccountLabel::StudentLoan => "Student loan",
		AccountLabel::Mortgage => "Mortgage",
		AccountLabel::AutoLoan => "Auto loan",
		AccountLabel::PersonalLoan => "Personal loan",
		AccountLabel::OtherLoan => "Other loan",
	}
}

/// ST-11.10.1's sentence, word for word. Shown only beside its row in the picker.
pub fn label_sentence(label: AccountLabel) -> &'static str {
	match label {
		AccountLabel::Checking => "A bank account for everyday deposits and payments.",
		AccountLabel::Savings => {
			"A bank account inside your budget for money you keep apart from checking. Moving money into it from another budget account is moving money, not the Savings line of reports."
		}
		AccountLabel::Cash => "Cash you hold, such as a wallet or a cash box.",
		AccountLabel::CreditCard => {
			"A card whose balance you owe and pay down from another budget account."
		}
		AccountLabel::LineOfCredit => {
			"A credit line you borrow from and pay back, kept inside your budget."
		}
		AccountLabel::Brokerage => "An account that holds investments such as stocks and funds.",
		AccountLabel::Retirement => {
			"An account set aside for retirement, such as a 401(k) or an IRA."
		}
		AccountLabel::House => "A home you own.",
		AccountLabel::Vehicle => "A car or other vehicle you own.",
		AccountLabel::OtherAsset => "Any other asset you keep outside your budget.",
		AccountLabel::StudentLoan => "Money you borrowed to pay for school.",
		AccountLabel::Mortgage => "A loan you took to buy a home.",
		AccountLabel::AutoLoan => "A loan you took to buy a vehicle.",
		AccountLabel::PersonalLoan => {
			"A loan from a bank or lender that was not for one specific purchase."
		}
		AccountLabel::OtherLoan => "Any other debt you keep outside your budget.",
	}
}

/// ST-11.4: the labels on one side of the budget, in ST-11.10.1's order.
pub fn offered_labels(off_budget: bool) -> Vec<AccountLabel> {
	AccountLabel::ALL
		.iter()
		.copied()
		.filter(|label| label.off_budget() == off_budget)
		.collect()
}

/// ST-11.10.5: the stored code counts only when it is a shipped label whose
/// type is the derived one. Nothing is written or cleared by reading it.
pub fn effective_label(
	data: &BudgetData,
	id: &AccountId,
	account_type: AccountType,
) -> Option<AccountLabel> {
	data.account_meta
		.get(id)
		.and_then(|meta| meta.label.as_deref())
		.and_then(AccountLabel::from_code)
		.filter(|label| AccountType::of_label(*label) == account_type)
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AccountTypeView {
	pub account: AccountId,
	pub name: String,
	pub balance: Money,
	pub off_budget: bool,
	pub account_type: AccountType,
	/// ST-11.10.5: `None` when none is stored or the stored one does not fit.
	pub label: Option<AccountLabel>,
	pub rule: PlacementRule,
	pub has_loan_details: bool,
	/// Actual's own `accounts.type` text, shown as a plain fact (MIG-11.1).
	pub actual_type: Option<String>,
	/// VAL-2.8: it has values, so only asset labels are offered.
	pub valued: bool,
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
	data.account_meta
		.get(id)
		.is_some_and(|meta| meta.loan_payment.is_some() || meta.lender.is_some())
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
		let account_type = AccountType::of(account.off_budget, placed.liability);
		out.push(AccountTypeView {
			account: account.id.clone(),
			name: account.name.clone(),
			balance: line.balance,
			off_budget: account.off_budget,
			account_type,
			label: effective_label(data, &account.id, account_type),
			rule: placed.rule,
			has_loan_details: has_loan_details(data, &account.id),
			actual_type: data.account_types.get(&account.id).cloned(),
			valued: crate::valuations::has_valuations(data, &account.id),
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

/// ST-11.4 and ST-11.10.4: one upsert of `kind` and `label`, loan fields kept.
/// Only a label on the account's own budget side is accepted. A choice that
/// would write what the row already holds writes nothing.
pub fn set_account_label(
	data: &BudgetData,
	id: &AccountId,
	label: AccountLabel,
) -> Result<Vec<Row>, CoreError> {
	let account = live_account(data, id)?;
	crate::wallet::refuse_card(data, id, crate::wallet::NO_TYPE_CHANGE)?;
	if label.off_budget() != account.off_budget {
		return Err(CoreError::Invalid(
			"That type is for the other side of the budget. Move the account first.".to_owned(),
		));
	}
	if label.kind() == AccountKind::Liability && crate::valuations::has_valuations(data, id) {
		return Err(CoreError::Invalid(
			crate::valuations::NO_LOAN_LABEL.to_owned(),
		));
	}
	let current = data.account_meta.get(id).cloned().unwrap_or_default();
	if current.kind == Some(label.kind()) && current.label.as_deref() == Some(label.code()) {
		return Ok(Vec::new());
	}
	Ok(vec![Row::AccountMeta(AccountMetaRow {
		account: id.clone(),
		meta: AccountMeta {
			kind: Some(label.kind()),
			label: Some(label.code().to_owned()),
			..current
		},
	})])
}

/// A copy of the budget with the pending labels pinned (MIG-11.3).
pub fn pinned(data: &BudgetData, pins: &[(AccountId, AccountLabel)]) -> BudgetData {
	let mut copy = data.clone();
	for (id, label) in pins {
		let meta = copy.account_meta.entry(id.clone()).or_default();
		meta.kind = Some(label.kind());
		meta.label = Some(label.code().to_owned());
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
			loan_payment: Some(Money::from_minor(41_000)),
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
		let rows =
			set_account_label(&data, &AccountId::new("owed"), AccountLabel::OtherAsset).unwrap();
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
		assert!(set_account_label(&data, &AccountId::new("chk"), AccountLabel::Mortgage).is_err());
		let rows =
			set_account_label(&data, &AccountId::new("loan"), AccountLabel::Mortgage).unwrap();
		let Row::AccountMeta(row) = &rows[0] else {
			panic!("one account meta row");
		};
		assert_eq!(row.meta.kind, Some(AccountKind::Liability));
		assert_eq!(row.meta.loan_payment, loan_details().loan_payment);
	}

	fn apply(data: &mut BudgetData, id: &str, label: AccountLabel) -> Vec<Row> {
		let rows = set_account_label(data, &AccountId::new(id), label).unwrap();
		for row in &rows {
			if let Row::AccountMeta(row) = row {
				data.account_meta
					.insert(row.account.clone(), row.meta.clone());
			}
		}
		rows
	}

	fn headline(data: &BudgetData, id: &str) -> Option<AccountLabel> {
		view(data, &classify(data), today(), &AccountId::new(id))
			.unwrap()
			.label
	}

	#[test]
	fn labeling_an_account_pins_its_side_and_shows_the_label_a7_a8() {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		account(
			&mut data,
			"everyday",
			false,
			120_000,
			AccountMeta::default(),
		);
		account(
			&mut data,
			"overdrawn",
			false,
			-1_500,
			AccountMeta::default(),
		);
		assert_eq!(headline(&data, "everyday"), None);
		assert_eq!(
			type_of(&data, "overdrawn"),
			(AccountType::Credit, PlacementRule::NegativeBalance)
		);
		apply(&mut data, "everyday", AccountLabel::Savings);
		assert_eq!(headline(&data, "everyday"), Some(AccountLabel::Savings));
		assert_eq!(
			type_of(&data, "everyday"),
			(AccountType::Cash, PlacementRule::Pinned)
		);
		apply(&mut data, "overdrawn", AccountLabel::Checking);
		assert_eq!(
			type_of(&data, "overdrawn"),
			(AccountType::Cash, PlacementRule::Pinned)
		);
	}

	#[test]
	fn choosing_what_the_row_already_holds_writes_nothing() {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		account(&mut data, "chk", false, 100, AccountMeta::default());
		assert_eq!(apply(&mut data, "chk", AccountLabel::Checking).len(), 1);
		assert!(apply(&mut data, "chk", AccountLabel::Checking).is_empty());
		assert_eq!(apply(&mut data, "chk", AccountLabel::Savings).len(), 1);
	}

	#[test]
	fn a_flag_flip_hides_a_label_without_writing_a_thing_a10() {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		account(&mut data, "reserve", false, 50_000, AccountMeta::default());
		apply(&mut data, "reserve", AccountLabel::Savings);
		let id = AccountId::new("reserve");
		data.accounts.get_mut(&id).unwrap().off_budget = true;
		let stored = data.account_meta.get(&id).cloned();
		assert_eq!(headline(&data, "reserve"), None);
		assert_eq!(
			type_of(&data, "reserve").0,
			AccountType::InvestmentOrOtherAsset
		);
		assert_eq!(data.account_meta.get(&id).cloned(), stored);
		data.accounts.get_mut(&id).unwrap().off_budget = false;
		assert_eq!(headline(&data, "reserve"), Some(AccountLabel::Savings));
		data.accounts.get_mut(&id).unwrap().off_budget = true;
		apply(&mut data, "reserve", AccountLabel::OtherAsset);
		assert_eq!(headline(&data, "reserve"), Some(AccountLabel::OtherAsset));
	}

	#[test]
	fn each_side_is_offered_its_own_labels_a11() {
		assert_eq!(offered_labels(false).len(), 5);
		assert_eq!(offered_labels(true).len(), 10);
		let mut data = BudgetData::empty(BudgetType::Envelope);
		account(&mut data, "student", false, 38_550, loan_details());
		account(&mut data, "mortgage", true, 0, loan_details());
		assert!(
			set_account_label(&data, &AccountId::new("student"), AccountLabel::Mortgage).is_err()
		);
		assert!(
			set_account_label(&data, &AccountId::new("mortgage"), AccountLabel::CreditCard)
				.is_err()
		);
		apply(&mut data, "mortgage", AccountLabel::Mortgage);
		let meta = data.account_meta.get(&AccountId::new("mortgage")).unwrap();
		assert_eq!(meta.loan_payment, loan_details().loan_payment);
		assert_eq!(type_of(&data, "mortgage").0, AccountType::Loan);
		data.transactions.clear();
		account(&mut data, "paid", true, 5_000, loan_details());
		apply(&mut data, "paid", AccountLabel::StudentLoan);
		assert_eq!(type_of(&data, "paid").0, AccountType::Loan);
	}

	#[test]
	fn a_stored_label_that_does_not_fit_is_ignored_a13() {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		let wrong_type = AccountMeta {
			kind: Some(AccountKind::Asset),
			label: Some("mortgage".to_owned()),
			..AccountMeta::default()
		};
		let unknown = AccountMeta {
			label: Some("boat".to_owned()),
			..AccountMeta::default()
		};
		account(&mut data, "a", true, 900_000, wrong_type);
		account(&mut data, "b", true, 900_000, unknown);
		assert_eq!(headline(&data, "a"), None);
		assert_eq!(headline(&data, "b"), None);
		assert_eq!(type_of(&data, "a").0, AccountType::InvestmentOrOtherAsset);
	}

	#[test]
	fn the_label_sentences_are_present_for_every_label() {
		for label in AccountLabel::ALL {
			assert!(!label_title(*label).is_empty());
			assert!(label_sentence(*label).ends_with('.'));
		}
	}
}
