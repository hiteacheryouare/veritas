//! A budget's live rows, read once for everything that adds them up.

use chrono::NaiveDate;

use crate::{
	Account, AccountId, BudgetData, CivilDate, CoreError, IdMap, Money, SplitRole, Transaction,
	TransactionId,
};

/// One live row with what most sums need of it beside the transaction, so a
/// sum that stops there never reads the transaction itself.
#[derive(Clone, Copy, Debug)]
pub struct LiveRow<'a> {
	pub date: NaiveDate,
	pub amount: Money,
	/// The row's account as a position in [`LiveRows::accounts`], `None` when
	/// the budget lacks it.
	pub account: Option<u32>,
	pub transaction: &'a Transaction,
}

/// Every row Actual's `transactions` table shows, in id order: split children
/// but not their parents, and nothing deleted. A page of cards reads one of
/// these instead of each card reading the whole budget.
#[derive(Clone, Debug)]
pub struct LiveRows<'a> {
	budget: &'a BudgetData,
	accounts: Vec<&'a Account>,
	rows: Vec<LiveRow<'a>>,
	/// The rows linked to a schedule or recorded as paying one, deleted ones
	/// left out and split parents kept.
	linked: Vec<&'a Transaction>,
	split_lines: Vec<&'a Transaction>,
	bounds: Option<(NaiveDate, NaiveDate)>,
}

impl<'a> LiveRows<'a> {
	pub fn new(budget: &'a BudgetData) -> Self {
		let accounts: Vec<&Account> = budget.accounts.values().collect();
		let positions: IdMap<&AccountId, u32> = budget.accounts.keys().zip(0..).collect();
		let mut rows = Vec::with_capacity(budget.transactions.len());
		let mut linked = Vec::new();
		let mut parents: IdMap<&TransactionId, &Transaction> = IdMap::default();
		let mut children = Vec::new();
		let mut bounds: Option<(NaiveDate, NaiveDate)> = None;
		let mut any = false;
		for transaction in budget.transactions.values() {
			if transaction.split == SplitRole::Parent {
				parents.insert(&transaction.id, transaction);
			}
			if transaction.tombstone {
				continue;
			}
			any = true;
			let date = transaction.date.naive();
			if transaction.schedule.is_some() {
				linked.push(transaction);
			}
			match &transaction.split {
				SplitRole::Child { parent } => children.push((rows.len(), parent)),
				SplitRole::None | SplitRole::Parent => {
					bounds = Some(bounds.map_or((date, date), |(first, last)| {
						(first.min(date), last.max(date))
					}));
				}
			}
			if transaction.split != SplitRole::Parent {
				rows.push(LiveRow {
					date,
					amount: transaction.amount,
					account: positions.get(&transaction.account).copied(),
					transaction,
				});
			}
		}
		budget.add_recorded(&mut linked);
		let mut gone = Vec::new();
		let mut split_lines = Vec::new();
		for (position, parent) in children {
			let found = parents.get(parent).copied();
			let found = found.or_else(|| budget.transactions.get(parent));
			if found.is_none_or(|parent| parent.tombstone) {
				gone.push(position);
			} else {
				split_lines.push(rows[position].transaction);
			}
		}
		if !gone.is_empty() {
			let mut position = 0;
			rows.retain(|_| {
				position += 1;
				gone.binary_search(&(position - 1)).is_err()
			});
		}
		LiveRows {
			budget,
			accounts,
			rows,
			linked,
			split_lines,
			bounds: bounds.or(any.then_some((NaiveDate::MAX, NaiveDate::MIN))),
		}
	}

	pub fn budget(&self) -> &'a BudgetData {
		self.budget
	}

	/// The budget's accounts in id order, deleted ones included.
	pub fn accounts(&self) -> &[&'a Account] {
		&self.accounts
	}

	pub fn account_of(&self, row: &LiveRow) -> Option<&'a Account> {
		self.accounts.get(row.account? as usize).copied()
	}

	pub fn rows(&self) -> &[LiveRow<'a>] {
		&self.rows
	}

	pub fn linked(&self) -> &[&'a Transaction] {
		&self.linked
	}

	/// The lines of live splits, in id order.
	pub fn split_lines(&self) -> &[&'a Transaction] {
		&self.split_lines
	}

	/// Actual's `get-earliest-transaction` and `get-latest-transaction`: the
	/// dates of the oldest and newest rows, split parents counted and children
	/// not.
	pub fn bounds(&self) -> Option<(NaiveDate, NaiveDate)> {
		self.bounds
	}

	/// The account's balance through `date`.
	pub fn balance_on(&self, account: &AccountId, date: CivilDate) -> Result<Money, CoreError> {
		let date = date.naive();
		let position = self
			.accounts
			.iter()
			.zip(0..)
			.find_map(|(found, position)| (&found.id == account).then_some(position));
		Money::checked_sum(
			self.rows
				.iter()
				.filter(|row| {
					row.date <= date
						&& row.account == position
						&& (position.is_some() || &row.transaction.account == account)
				})
				.map(|row| row.amount),
		)
	}
}

#[cfg(test)]
mod tests {
	use super::*;
	use crate::{BudgetType, ScheduleId};

	fn day(day: u32) -> CivilDate {
		CivilDate::new(2026, 11, day).unwrap()
	}

	fn add(budget: &mut BudgetData, id: &str, account: &str, on: u32, split: SplitRole) {
		let id = TransactionId::new(id);
		budget.transactions.insert(
			id.clone(),
			Transaction {
				id,
				account: AccountId::new(account),
				date: day(on),
				amount: Money::from_minor(i64::from(on)),
				payee: None,
				category: None,
				notes: None,
				cleared: false,
				reconciled: false,
				split,
				transfer: None,
				schedule: None,
				starting_balance: false,
				sort_order: 0.0,
				imported_payee: None,
				tombstone: false,
				split_error: None,
			},
		);
	}

	fn part_of(parent: &str) -> SplitRole {
		SplitRole::Child {
			parent: TransactionId::new(parent),
		}
	}

	fn change(budget: &mut BudgetData, id: &str, edit: impl FnOnce(&mut Transaction)) {
		edit(
			budget
				.transactions
				.get_mut(&TransactionId::new(id))
				.unwrap(),
		);
	}

	fn ids(rows: &LiveRows) -> Vec<String> {
		rows.rows()
			.iter()
			.map(|row| row.transaction.id.to_string())
			.collect()
	}

	#[test]
	fn holds_the_rows_actual_shows_with_their_balances_dates_and_schedules() {
		let mut budget = BudgetData::empty(BudgetType::Envelope);
		for id in ["checking", "savings"] {
			let id = AccountId::new(id);
			budget.accounts.insert(
				id.clone(),
				Account {
					name: id.to_string(),
					id,
					off_budget: false,
					closed: false,
					group: None,
					sort_order: 0.0,
					tombstone: false,
					last_reconciled: None,
				},
			);
		}
		add(&mut budget, "a", "checking", 5, SplitRole::None);
		add(&mut budget, "b-child", "checking", 1, part_of("split"));
		add(&mut budget, "c-gone", "checking", 2, SplitRole::None);
		add(&mut budget, "d-child", "checking", 7, part_of("z-gone"));
		add(&mut budget, "e-child", "checking", 7, part_of("nowhere"));
		add(&mut budget, "f-child", "checking", 8, part_of("a"));
		add(&mut budget, "g", "savings", 9, SplitRole::None);
		add(&mut budget, "h", "missing", 10, SplitRole::None);
		add(&mut budget, "split", "checking", 20, SplitRole::Parent);
		add(&mut budget, "z-gone", "checking", 30, SplitRole::Parent);
		for id in ["c-gone", "z-gone"] {
			change(&mut budget, id, |row| row.tombstone = true);
		}
		for id in ["a", "c-gone", "split"] {
			change(&mut budget, id, |row| {
				row.schedule = Some(ScheduleId::new("rent"));
			});
		}

		let rows = LiveRows::new(&budget);
		assert_eq!(ids(&rows), ["a", "b-child", "f-child", "g", "h"]);
		assert_eq!(
			rows.bounds(),
			Some((day(5).naive(), day(20).naive())),
			"a split's parent counts and its children don't"
		);
		let linked: Vec<_> = rows.linked().iter().map(|row| row.id.as_str()).collect();
		assert_eq!(linked, ["a", "split"]);
		let lines: Vec<_> = rows
			.split_lines()
			.iter()
			.map(|row| row.id.as_str())
			.collect();
		assert_eq!(lines, ["b-child", "f-child"]);
		let accounts: Vec<_> = rows
			.rows()
			.iter()
			.map(|row| rows.account_of(row).map(|account| account.id.as_str()))
			.collect();
		let checking = Some("checking");
		assert_eq!(
			accounts,
			[checking, checking, checking, Some("savings"), None]
		);
		let balance = |account: &str, on: u32| {
			rows.balance_on(&AccountId::new(account), day(on))
				.unwrap()
				.minor()
		};
		assert_eq!(
			(balance("checking", 7), balance("checking", 8)),
			(5 + 1, 5 + 1 + 8)
		);
		assert_eq!((balance("savings", 8), balance("savings", 9)), (0, 9));
		assert_eq!(balance("missing", 30), 10);
	}

	#[test]
	fn a_budget_with_no_transactions_has_no_dates() {
		let budget = BudgetData::empty(BudgetType::Envelope);
		assert_eq!(LiveRows::new(&budget).bounds(), None);
	}
}
