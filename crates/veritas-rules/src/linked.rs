//! The rows linked to a schedule, read once for every bill on a page.

use std::collections::BTreeMap;

use veritas_domain::{BudgetData, ScheduleId, Transaction};

/// Every transaction that isn't deleted and is linked to a schedule, in id
/// order. A page of bills builds one and asks it about each of them, instead
/// of reading every transaction again for each bill.
pub struct LinkedRows<'a> {
	rows: Vec<&'a Transaction>,
	by_schedule: BTreeMap<&'a ScheduleId, Vec<&'a Transaction>>,
}

impl<'a> LinkedRows<'a> {
	pub fn new(budget: &'a BudgetData) -> Self {
		let mut rows = Vec::new();
		let mut by_schedule: BTreeMap<_, Vec<_>> = BTreeMap::new();
		for row in budget.transactions.values().filter(|row| !row.tombstone) {
			if let Some(schedule) = &row.schedule {
				rows.push(row);
				by_schedule.entry(schedule).or_default().push(row);
			}
		}
		LinkedRows { rows, by_schedule }
	}

	pub(crate) fn all(&self) -> &[&'a Transaction] {
		&self.rows
	}

	pub(crate) fn of(&self, id: &ScheduleId) -> &[&'a Transaction] {
		self.by_schedule.get(id).map_or(&[], Vec::as_slice)
	}
}

#[cfg(test)]
mod tests {
	use veritas_domain::{AccountId, BudgetType, CivilDate, Money, SplitRole, TransactionId};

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
