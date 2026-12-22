//! The budget birthday (docs/finance/celebrations.md CEL-2): how many years
//! old the budget turns today, counted from its first real transaction.

use chrono::Datelike;
use veritas_domain::{BudgetData, CivilDate};

/// `n` when today is the budget's `n`th birthday, otherwise `None`.
pub fn budget_age(data: &BudgetData, today: CivilDate) -> Option<u32> {
	let first = first_day(data, today)?;
	let years = u32::try_from(today.year() - first.year()).ok()?;
	(years >= 1 && birthday(first, today.year()) == Some(today)).then_some(years)
}

fn first_day(data: &BudgetData, today: CivilDate) -> Option<CivilDate> {
	data.transactions
		.values()
		.filter(|row| !row.tombstone && !row.starting_balance && row.date <= today)
		.filter(|row| {
			data.accounts
				.get(&row.account)
				.is_some_and(|account| !account.tombstone)
		})
		.map(|row| row.date)
		.min()
}

/// Feb 29 falls on Feb 28 in a year without one.
fn birthday(first: CivilDate, year: i32) -> Option<CivilDate> {
	CivilDate::new(year, first.month(), first.day())
		.ok()
		.or_else(|| {
			let last = chrono::NaiveDate::from_ymd_opt(year, first.month(), 1)?
				.checked_add_months(chrono::Months::new(1))?
				.pred_opt()?;
			Some(CivilDate::from(last.with_day(last.day())?))
		})
}

#[cfg(test)]
mod tests {
	use veritas_domain::{
		Account, AccountId, BudgetType, Money, SplitRole, Transaction, TransactionId,
	};

	use super::*;

	fn day(text: &str) -> CivilDate {
		let parts: Vec<u32> = text.split('-').map(|part| part.parse().unwrap()).collect();
		CivilDate::new(parts[0] as i32, parts[1], parts[2]).unwrap()
	}

	fn data(rows: &[(&str, bool)]) -> BudgetData {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		data.accounts.insert(
			AccountId::new("main"),
			Account {
				id: AccountId::new("main"),
				name: "Main".to_owned(),
				off_budget: false,
				closed: true,
				group: None,
				sort_order: 1.0,
				tombstone: false,
				last_reconciled: None,
			},
		);
		for (index, (date, starting_balance)) in rows.iter().enumerate() {
			let id = TransactionId::new(format!("t{index}").as_str());
			data.transactions.insert(
				id.clone(),
				Transaction {
					id,
					account: AccountId::new("main"),
					date: day(date),
					amount: Money::from_minor(-100),
					payee: None,
					imported_payee: None,
					category: None,
					notes: None,
					cleared: false,
					reconciled: false,
					split: SplitRole::None,
					transfer: None,
					schedule: None,
					starting_balance: *starting_balance,
					sort_order: 1.0,
					tombstone: false,
					split_error: None,
				},
			);
		}
		data
	}

	#[test]
	fn example_1_one_year_old_on_the_day_and_two_a_year_later() {
		let data = data(&[("2025-12-24", false)]);
		assert_eq!(budget_age(&data, day("2026-12-24")), Some(1));
		assert_eq!(budget_age(&data, day("2026-12-23")), None);
		assert_eq!(budget_age(&data, day("2026-12-25")), None);
		assert_eq!(budget_age(&data, day("2027-12-24")), Some(2));
		assert_eq!(budget_age(&data, day("2025-12-24")), None);
	}

	#[test]
	fn examples_2_and_3_starting_balances_do_not_start_the_clock() {
		assert_eq!(
			budget_age(&data(&[("2025-01-01", true)]), day("2026-01-01")),
			None
		);
		let data = data(&[("2025-01-01", true), ("2025-03-10", false)]);
		assert_eq!(budget_age(&data, day("2026-03-10")), Some(1));
		assert_eq!(budget_age(&data, day("2026-01-01")), None);
	}

	#[test]
	fn example_4_a_leap_day_first_day_falls_on_feb_28() {
		let data = data(&[("2024-02-29", false)]);
		assert_eq!(budget_age(&data, day("2025-02-28")), Some(1));
		assert_eq!(budget_age(&data, day("2026-02-28")), Some(2));
		assert_eq!(budget_age(&data, day("2027-02-28")), Some(3));
		assert_eq!(budget_age(&data, day("2028-02-29")), Some(4));
		assert_eq!(budget_age(&data, day("2028-02-28")), None);
	}

	#[test]
	fn example_6_a_row_after_today_does_not_count() {
		assert_eq!(
			budget_age(&data(&[("2027-01-01", false)]), day("2026-12-21")),
			None
		);
	}
}
