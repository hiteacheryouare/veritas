//! Loans paid off (docs/finance/celebrations.md CEL-1).

use std::collections::BTreeMap;

use veritas_domain::{AccountId, BudgetData, CivilDate, CoreError, Money, SplitRole, Transaction};

use crate::transactions::{alive, register_order};

/// The open loans that owe something, read before a command so `paid_off`
/// can say which of them it finished paying.
pub struct LoansOwing(Vec<AccountId>);

impl LoansOwing {
	pub fn of(data: &BudgetData, today: CivilDate) -> Result<LoansOwing, CoreError> {
		let owing = balances(data, today)?
			.into_iter()
			.filter(|(account, balance)| {
				balance.is_negative() && is_loan(data, account, *balance) && is_open(data, account)
			})
			.map(|(account, _)| account.clone())
			.collect();
		Ok(LoansOwing(owing))
	}

	/// The ones that owe exactly nothing now. An overpaid loan isn't one.
	pub fn paid_off(
		&self,
		data: &BudgetData,
		today: CivilDate,
	) -> Result<Vec<AccountId>, CoreError> {
		if self.0.is_empty() {
			return Ok(Vec::new());
		}
		let now = balances(data, today)?;
		Ok(self
			.0
			.iter()
			.filter(|account| is_open(data, account))
			.filter(|account| now.get(account) == Some(&Money::ZERO))
			.cloned()
			.collect())
	}
}

/// The date of the row that took the loan from owing to exactly 0, while it
/// still owes nothing. `None` for any account that isn't a loan.
pub fn paid_off_on(
	data: &BudgetData,
	account: &AccountId,
	today: CivilDate,
) -> Result<Option<CivilDate>, CoreError> {
	let mut rows: Vec<&Transaction> = data
		.transactions
		.values()
		.filter(|row| &row.account == account && counts(data, row, today))
		.collect();
	// The register lists a starting balance above its day's other rows, but it was owed before them.
	rows.sort_by(|a, b| {
		a.date
			.cmp(&b.date)
			.then(b.starting_balance.cmp(&a.starting_balance))
			.then_with(|| register_order(a, b).reverse())
	});
	let mut balance = Money::ZERO;
	let mut paid_off = None;
	for row in rows {
		let before = balance;
		balance = balance.checked_add(row.amount)?;
		if balance.is_negative() {
			paid_off = None;
		} else if before.is_negative() {
			paid_off = is_loan(data, account, before).then_some(row.date);
		}
	}
	Ok(paid_off.filter(|_| balance == Money::ZERO))
}

fn balances(data: &BudgetData, today: CivilDate) -> Result<BTreeMap<&AccountId, Money>, CoreError> {
	let mut balances = BTreeMap::new();
	for row in data.transactions.values() {
		let is_off_budget = data
			.accounts
			.get(&row.account)
			.is_some_and(|account| account.off_budget);
		if is_off_budget && counts(data, row, today) {
			let balance = balances.entry(&row.account).or_insert(Money::ZERO);
			*balance = balance.checked_add(row.amount)?;
		}
	}
	Ok(balances)
}

fn counts(data: &BudgetData, row: &Transaction, today: CivilDate) -> bool {
	row.date <= today && row.split != SplitRole::Parent && alive(data, row)
}

/// Judged by what it owed: one placed by its negative balance alone leaves the
/// Loans group at 0.
fn is_loan(data: &BudgetData, account: &AccountId, balance: Money) -> bool {
	data.accounts
		.get(account)
		.is_some_and(|found| found.off_budget)
		&& crate::overview::placement(data, account, balance).0
}

fn is_open(data: &BudgetData, account: &AccountId) -> bool {
	data.accounts
		.get(account)
		.is_some_and(|found| !found.closed && !found.tombstone)
}
