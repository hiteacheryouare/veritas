//! The rows linked to a schedule, read once for every bill on a page.

use std::collections::BTreeMap;
use std::sync::OnceLock;

use veritas_domain::{
	AccountId, BillPayment, BudgetData, CivilDate, CoreError, LiveRows, Money, ScheduleId,
	Transaction,
};

use crate::bills_page::owner;

/// Every transaction that isn't deleted and is linked to a schedule, or
/// recorded as paying one, in id order. A page of bills builds one and asks it about each of them, instead
/// of reading every transaction again for each bill.
pub struct LinkedRows<'a> {
	rows: Vec<&'a Transaction>,
	by_schedule: BTreeMap<&'a ScheduleId, Vec<&'a Transaction>>,
	payments: BTreeMap<&'a ScheduleId, Vec<&'a BillPayment>>,
	live: Live<'a>,
}

/// The rows a balance is added up from.
enum Live<'a> {
	Shared(&'a LiveRows<'a>),
	/// Read once, when the first balance is asked for.
	WhenAsked(&'a BudgetData, OnceLock<LiveRows<'a>>),
}

impl<'a> LinkedRows<'a> {
	pub fn new(budget: &'a BudgetData) -> Self {
		let rows = budget
			.transactions
			.values()
			.filter(|row| !row.tombstone && (row.schedule.is_some() || recorded(budget, row)))
			.collect();
		Self::grouped(budget, rows, Live::WhenAsked(budget, OnceLock::new()))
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
			rows,
			by_schedule,
			payments,
			live,
		}
	}

	/// The account's balance through `date`. Bills that pay a loan each ask
	/// for one, so the budget is read once for all of them.
	pub fn balance_on(&self, account: &AccountId, date: CivilDate) -> Result<Money, CoreError> {
		match &self.live {
			Live::Shared(live) => live.balance_on(account, date),
			Live::WhenAsked(budget, live) => live
				.get_or_init(|| LiveRows::new(budget))
				.balance_on(account, date),
		}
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

fn recorded(budget: &BudgetData, row: &Transaction) -> bool {
	!budget.bill_payments.is_empty() && budget.bill_payments.contains_key(&row.id)
}

#[cfg(test)]
mod tests {
	use veritas_domain::{BudgetType, SplitRole, TransactionId};

	use super::*;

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
			let id = TransactionId::new(id);
			budget.transactions.insert(
				id.clone(),
				Transaction {
					id,
					account: AccountId::new("checking"),
					date: CivilDate::new(2026, 11, 2).unwrap(),
					amount: Money::from_minor(-100),
					payee: None,
					category: None,
					notes: None,
					cleared: false,
					reconciled: false,
					split: SplitRole::None,
					transfer: None,
					schedule: schedule.map(ScheduleId::new),
					starting_balance: false,
					sort_order: 0.0,
					imported_payee: None,
					tombstone,
					split_error: None,
				},
			);
		}
		let linked = LinkedRows::new(&budget);
		let ids = |rows: &[&Transaction]| -> Vec<String> {
			rows.iter().map(|row| row.id.to_string()).collect()
		};
		assert_eq!(ids(linked.all()), ["a", "c", "d"]);
		assert_eq!(ids(linked.of(&ScheduleId::new("rent"))), ["a", "d"]);
		assert_eq!(ids(linked.of(&ScheduleId::new("power"))), ["c"]);
		assert!(linked.of(&ScheduleId::new("gym")).is_empty());
	}
}
