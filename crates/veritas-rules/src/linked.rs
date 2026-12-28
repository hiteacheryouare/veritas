//! The rows linked to a schedule, read once for every bill on a page.

use std::collections::{BTreeMap, BTreeSet};
use std::sync::OnceLock;

use veritas_domain::{
	Account, AccountId, BillPayment, BudgetData, CivilDate, CoreError, LiveRows, Money, ScheduleId,
	SplitRole, Transaction, TransactionId,
};

use crate::bills_page::owner;

/// Every transaction that isn't deleted and is linked to a schedule, or
/// recorded as paying one, in id order. A page of bills builds one and asks it
/// about each of them, instead of reading every transaction again for each.
/// It borrows the budget, so the budget can't change while one is in use.
pub struct LinkedRows<'a> {
	budget: &'a BudgetData,
	rows: Vec<&'a Transaction>,
	by_schedule: BTreeMap<&'a ScheduleId, Vec<&'a Transaction>>,
	payments: BTreeMap<&'a ScheduleId, Vec<&'a BillPayment>>,
	live: Live<'a>,
	loans: OnceLock<LoanRows<'a>>,
}

/// What the loans' books are read from, for all of them at once.
#[derive(Default)]
struct LoanRows<'a> {
	/// The rows of each account off budget, split parents left out.
	accounts: BTreeMap<&'a AccountId, Vec<&'a Transaction>>,
	/// The lines of each split.
	lines: BTreeMap<&'a TransactionId, Vec<&'a Transaction>>,
}

/// The rows a balance is added up from.
enum Live<'a> {
	Shared(&'a LiveRows<'a>),
	/// Read once, when the first balance is asked for.
	WhenAsked(OnceLock<LiveRows<'a>>),
}

impl<'a> LinkedRows<'a> {
	pub fn new(budget: &'a BudgetData) -> Self {
		let mut rows = budget
			.transactions
			.values()
			.filter(|row| !row.tombstone && row.schedule.is_some())
			.collect();
		budget.add_recorded(&mut rows);
		Self::grouped(budget, rows, Live::WhenAsked(OnceLock::new()))
	}

	/// The same as [`Self::new`], from rows already read.
	pub fn among(live: &'a LiveRows<'a>) -> Self {
		Self::grouped(live.budget(), live.linked().to_vec(), Live::Shared(live))
	}

	fn grouped(budget: &'a BudgetData, rows: Vec<&'a Transaction>, live: Live<'a>) -> Self {
		let mut by_schedule: BTreeMap<_, Vec<_>> = BTreeMap::new();
		for row in &rows {
			if let Some(schedule) = owner(budget, row) {
				by_schedule.entry(schedule).or_default().push(*row);
			}
		}
		let mut payments: BTreeMap<_, Vec<_>> = BTreeMap::new();
		for payment in budget.bill_payments.values() {
			payments.entry(&payment.bill).or_default().push(payment);
		}
		LinkedRows {
			budget,
			rows,
			by_schedule,
			payments,
			live,
			loans: OnceLock::new(),
		}
	}

	/// Whether these are the rows of `budget` itself, not of a copy of it.
	pub(crate) fn are_of(&self, budget: &BudgetData) -> bool {
		std::ptr::eq(self.budget, budget)
	}

	pub(crate) fn budget(&self) -> &'a BudgetData {
		self.budget
	}

	/// The live rows of some accounts in id order, split parents left out.
	pub(crate) fn rows_of(
		&self,
		accounts: &BTreeSet<&'a AccountId>,
	) -> BTreeMap<&'a AccountId, Vec<&'a Transaction>> {
		let live = self.live();
		let wanted: Vec<Option<&AccountId>> = live
			.accounts()
			.iter()
			.map(|account| accounts.get(&account.id).copied())
			.collect();
		let mut found: BTreeMap<_, Vec<_>> = BTreeMap::new();
		for row in live.rows() {
			let account = row.account.and_then(|at| *wanted.get(at as usize)?);
			if let Some(account) = account {
				found.entry(account).or_default().push(row.transaction);
			}
		}
		found
	}

	fn live(&self) -> &LiveRows<'a> {
		match &self.live {
			Live::Shared(live) => live,
			Live::WhenAsked(live) => live.get_or_init(|| LiveRows::new(self.budget)),
		}
	}

	fn loans(&self) -> &LoanRows<'a> {
		self.loans.get_or_init(|| {
			let live = self.live();
			let mut loans = LoanRows::default();
			for row in live.rows() {
				if live
					.account_of(row)
					.is_some_and(|account| account.off_budget)
				{
					let rows = loans.accounts.entry(&row.transaction.account);
					rows.or_default().push(row.transaction);
				}
			}
			for line in live.split_lines() {
				if let SplitRole::Child { parent } = &line.split {
					loans.lines.entry(parent).or_default().push(*line);
				}
			}
			loans
		})
	}

	/// The live rows of an account off budget in id order, split parents left
	/// out.
	pub(crate) fn off_budget_rows(&self, account: &AccountId) -> &[&'a Transaction] {
		self.loans()
			.accounts
			.get(account)
			.map_or(&[], Vec::as_slice)
	}

	/// The live lines of a split in id order.
	pub(crate) fn lines_of(&self, parent: &TransactionId) -> &[&'a Transaction] {
		self.loans().lines.get(parent).map_or(&[], Vec::as_slice)
	}

	/// The account's balance through `date`. Bills that pay a loan each ask
	/// for one, so the budget is read once for all of them.
	pub fn balance_on(&self, account: &AccountId, date: CivilDate) -> Result<Money, CoreError> {
		let off_budget = |account: &Account| account.off_budget;
		if !self.budget.accounts.get(account).is_some_and(off_budget) {
			return self.live().balance_on(account, date);
		}
		let rows = self.off_budget_rows(account).iter();
		Money::checked_sum(rows.filter(|row| row.date <= date).map(|row| row.amount))
	}

	/// Each linked row with the bill it belongs to.
	pub fn owners(&self) -> impl Iterator<Item = (&'a TransactionId, &'a ScheduleId)> {
		self.by_schedule
			.iter()
			.flat_map(|(bill, rows)| rows.iter().map(|row| (&row.id, *bill)))
	}

	pub(crate) fn all(&self) -> &[&'a Transaction] {
		&self.rows
	}

	pub(crate) fn payments(&self, id: &ScheduleId) -> &[&'a BillPayment] {
		self.payments.get(id).map_or(&[], Vec::as_slice)
	}

	pub(crate) fn of(&self, id: &ScheduleId) -> &[&'a Transaction] {
		self.by_schedule.get(id).map_or(&[], Vec::as_slice)
	}
}

#[cfg(test)]
mod tests {
	use veritas_domain::{BudgetType, SplitRole, TransactionId};

	use super::*;

	fn row(id: &str, account: &str, split: SplitRole) -> Transaction {
		Transaction {
			id: TransactionId::new(id),
			account: AccountId::new(account),
			date: CivilDate::new(2026, 11, 2).unwrap(),
			amount: Money::from_minor(-100),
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
		}
	}

	fn ids(rows: &[&Transaction]) -> Vec<String> {
		rows.iter().map(|row| row.id.to_string()).collect()
	}

	fn part_of(parent: &str) -> SplitRole {
		SplitRole::Child {
			parent: TransactionId::new(parent),
		}
	}

	#[test]
	fn a_loans_rows_and_a_splits_lines_leave_out_deleted_ones_and_parents() {
		let mut budget = BudgetData::empty(BudgetType::Envelope);
		for (id, off_budget) in [("checking", false), ("loan", true)] {
			let id = AccountId::new(id);
			budget.accounts.insert(
				id.clone(),
				Account {
					name: id.to_string(),
					id,
					off_budget,
					closed: false,
					group: None,
					sort_order: 0.0,
					tombstone: false,
					last_reconciled: None,
				},
			);
		}
		for (at, role, gone) in [
			("e checking", SplitRole::None, false),
			("d loan", SplitRole::Parent, false),
			("c loan", part_of("d"), false),
			("b loan", part_of("d"), true),
			("a loan", SplitRole::None, false),
			("f loan", SplitRole::None, true),
			("h checking", SplitRole::Parent, true),
			("g checking", part_of("h"), false),
		] {
			let (id, account) = at.split_once(' ').unwrap();
			let row = Transaction {
				tombstone: gone,
				..row(id, account, role)
			};
			budget.transactions.insert(row.id.clone(), row);
		}
		let live = LiveRows::new(&budget);
		for linked in [LinkedRows::new(&budget), LinkedRows::among(&live)] {
			assert_eq!(
				ids(linked.off_budget_rows(&AccountId::new("loan"))),
				["a", "c"]
			);
			assert_eq!(ids(linked.lines_of(&TransactionId::new("d"))), ["c"]);
			assert!(linked.lines_of(&TransactionId::new("h")).is_empty());
			assert!(linked.lines_of(&TransactionId::new("a")).is_empty());
		}
	}

	#[test]
	fn a_row_only_recorded_as_paying_a_bill_is_among_its_rows() {
		let mut budget = BudgetData::empty(BudgetType::Envelope);
		for (id, linked, gone) in [
			("c", true, false),
			("b", false, false),
			("a", false, true),
			("d", true, false),
			("e", false, false),
		] {
			let row = Transaction {
				schedule: linked.then(|| ScheduleId::new("rent")),
				tombstone: gone,
				..row(id, "checking", SplitRole::None)
			};
			budget.transactions.insert(row.id.clone(), row);
		}
		for id in ["a", "b", "d"] {
			let payment = BillPayment {
				transaction: TransactionId::new(id),
				bill: ScheduleId::new("rent"),
				date: CivilDate::new(2026, 11, 1).unwrap(),
				through: None,
				undivided: false,
			};
			budget
				.bill_payments
				.insert(payment.transaction.clone(), payment);
		}
		let live = LiveRows::new(&budget);
		for linked in [LinkedRows::new(&budget), LinkedRows::among(&live)] {
			assert_eq!(ids(linked.all()), ["b", "c", "d"]);
			assert_eq!(ids(linked.of(&ScheduleId::new("rent"))), ["b", "c", "d"]);
		}
	}

	#[test]
	fn holds_each_schedules_rows_in_id_order_without_deleted_or_unlinked_ones() {
		let mut budget = BudgetData::empty(BudgetType::Envelope);
		for (id, schedule, tombstone) in [
			("d", Some("rent"), false),
			("a", Some("rent"), false),
			("c", Some("power"), false),
			("b", Some("rent"), true),
			("e", None, false),
		] {
			let row = Transaction {
				schedule: schedule.map(ScheduleId::new),
				tombstone,
				..row(id, "checking", SplitRole::None)
			};
			budget.transactions.insert(row.id.clone(), row);
		}
		let linked = LinkedRows::new(&budget);
		assert_eq!(ids(linked.all()), ["a", "c", "d"]);
		assert_eq!(ids(linked.of(&ScheduleId::new("rent"))), ["a", "d"]);
		assert_eq!(ids(linked.of(&ScheduleId::new("power"))), ["c"]);
		assert!(linked.of(&ScheduleId::new("gym")).is_empty());
	}
}
