//! The onboarding paycheck bill (docs/finance/bills.md BL-5): the typical
//! deposit onboarding asks for becomes one recurring expected income bill.

use chrono::{Datelike, Days, Weekday};
use veritas_domain::{AccountId, BudgetData, CategoryId, CivilDate, CoreError, Money};
use veritas_rules::{
	Bill, BillAmount, BillDate, Frequency, Repeat, RepeatEnd, RepeatPattern, WeekendMove,
};

use crate::typical_deposit::DepositCadence;

/// BL-5 rule 10. Actual refuses two schedules with the same name.
pub const NAME: &str = "Paycheck";
const WAGES: &str = "Wages";
const STARTING_BALANCES: &str = "Starting Balances";

/// BL-5 rule 9.
pub const NOT_ONE_AMOUNT: &str = "Enter one amount more than zero.";

/// The bill BL-5 makes from the answer, or `None` when it makes none: the
/// cadence varies, there is no live open on-budget deposit account, no income
/// envelope to put it in, or a bill named "Paycheck" already exists.
pub fn paycheck_bill(
	data: &BudgetData,
	amount: Money,
	cadence: DepositCadence,
	account: Option<&AccountId>,
	today: CivilDate,
) -> Result<Option<Bill>, CoreError> {
	if amount <= Money::ZERO {
		return Err(CoreError::Invalid(NOT_ONE_AMOUNT.to_owned()));
	}
	let Some(date) = first_date(cadence, today) else {
		return Ok(None);
	};
	let Some(account) = account.filter(|id| {
		data.accounts
			.get(*id)
			.is_some_and(|account| !account.tombstone && !account.closed && !account.off_budget)
	}) else {
		return Ok(None);
	};
	if has_paycheck_bill(data) {
		return Ok(None);
	}
	let Some(category) = income_envelope(data) else {
		return Ok(None);
	};
	Ok(Some(Bill {
		name: Some(NAME.to_owned()),
		payee: None,
		account: Some(account.clone()),
		amount: BillAmount::About(amount),
		date: BillDate::Repeat(date),
		category: Some(category),
		posts_transaction: false,
	}))
}

fn has_paycheck_bill(data: &BudgetData) -> bool {
	data.schedules
		.values()
		.any(|schedule| !schedule.tombstone && schedule.name.as_deref() == Some(NAME))
}

/// Wages, else the first live income envelope that isn't Starting Balances.
fn income_envelope(data: &BudgetData) -> Option<CategoryId> {
	let mut income: Vec<_> = data
		.categories
		.values()
		.filter(|category| {
			category.is_income
				&& !category.tombstone
				&& !category.name.eq_ignore_ascii_case(STARTING_BALANCES)
		})
		.collect();
	income.sort_by(|a, b| {
		a.sort_order
			.total_cmp(&b.sort_order)
			.then_with(|| a.id.as_str().cmp(b.id.as_str()))
	});
	income
		.iter()
		.find(|category| category.name == WAGES)
		.or_else(|| income.first())
		.map(|category| category.id.clone())
}

/// BL-5 rules 3 and 5.
fn first_date(cadence: DepositCadence, today: CivilDate) -> Option<Repeat> {
	let plus = |days: u64| CivilDate::from(today.naive() + Days::new(days));
	let weekday_on_or_after = |date: CivilDate| {
		let shift = match date.naive().weekday() {
			Weekday::Sat => 2,
			Weekday::Sun => 1,
			_ => 0,
		};
		CivilDate::from(date.naive() + Days::new(shift))
	};
	let (start, interval, frequency, patterns) = match cadence {
		DepositCadence::Varies => return None,
		DepositCadence::Weekly => (weekday_on_or_after(plus(7)), 1, Frequency::Weekly, vec![]),
		DepositCadence::EveryTwoWeeks => {
			(weekday_on_or_after(plus(14)), 2, Frequency::Weekly, vec![])
		}
		DepositCadence::TwiceMonthly => (
			plus(1),
			1,
			Frequency::Monthly,
			vec![RepeatPattern::Day(15), RepeatPattern::Day(-1)],
		),
		DepositCadence::Monthly => (plus(1), 1, Frequency::Monthly, vec![RepeatPattern::Day(-1)]),
	};
	Some(Repeat {
		start,
		interval,
		frequency,
		patterns,
		weekend: Some(WeekendMove::Before),
		end: RepeatEnd::Never,
	})
}

#[cfg(test)]
mod tests {
	use veritas_domain::{
		Account, BudgetType, Category, CategoryGroupId, RuleId, Schedule, ScheduleId,
	};

	use super::*;

	fn day(text: &str) -> CivilDate {
		let parts: Vec<u32> = text.split('-').map(|part| part.parse().unwrap()).collect();
		CivilDate::new(parts[0] as i32, parts[1], parts[2]).unwrap()
	}

	fn category(id: &str, name: &str, is_income: bool, sort_order: f64) -> Category {
		Category {
			id: CategoryId::new(id),
			name: name.to_owned(),
			group: CategoryGroupId::new("income"),
			is_income,
			hidden: false,
			sort_order,
			tombstone: false,
		}
	}

	fn data() -> BudgetData {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		for (id, off_budget, closed) in [
			("main", false, false),
			("401k", true, false),
			("old", false, true),
		] {
			data.accounts.insert(
				AccountId::new(id),
				Account {
					id: AccountId::new(id),
					name: id.to_owned(),
					off_budget,
					closed,
					group: None,
					sort_order: 1.0,
					tombstone: false,
					last_reconciled: None,
				},
			);
		}
		for category in [
			category("starting", "Starting Balances", true, 5.0),
			category("wages", "Wages", true, 1.0),
			category("interest", "Interest", true, 2.0),
			category("groceries", "Groceries", false, 0.5),
		] {
			data.categories.insert(category.id.clone(), category);
		}
		data
	}

	fn main() -> AccountId {
		AccountId::new("main")
	}

	fn bill(data: &BudgetData, cadence: DepositCadence, today: &str) -> Option<Bill> {
		paycheck_bill(
			data,
			Money::from_minor(240000),
			cadence,
			Some(&main()),
			day(today),
		)
		.unwrap()
	}

	fn repeat(bill: Option<Bill>) -> Repeat {
		match bill.expect("a bill").date {
			BillDate::Repeat(repeat) => repeat,
			BillDate::Once(_) => panic!("a repeating bill"),
		}
	}

	#[test]
	fn example_1_every_two_weeks_is_about_the_amount_in_wages_and_waits_for_paid() {
		let made = bill(&data(), DepositCadence::EveryTwoWeeks, "2026-12-21").unwrap();
		assert_eq!(made.name.as_deref(), Some("Paycheck"));
		assert_eq!(made.payee, None);
		assert_eq!(made.account, Some(main()));
		assert_eq!(made.amount, BillAmount::About(Money::from_minor(240000)));
		assert_eq!(made.category, Some(CategoryId::new("wages")));
		assert!(!made.posts_transaction);
		let repeat = repeat(Some(made));
		assert_eq!(repeat.start, day("2027-01-04"));
		assert_eq!((repeat.interval, repeat.frequency), (2, Frequency::Weekly));
		assert_eq!(repeat.weekend, Some(WeekendMove::Before));
		assert_eq!(repeat.end, RepeatEnd::Never);
	}

	#[test]
	fn example_2_weekly_starts_a_week_out() {
		let repeat = repeat(bill(&data(), DepositCadence::Weekly, "2026-12-21"));
		assert_eq!((repeat.start, repeat.interval), (day("2026-12-28"), 1));
	}

	#[test]
	fn example_3_a_two_week_start_on_a_weekend_moves_to_monday() {
		assert_eq!(
			repeat(bill(&data(), DepositCadence::EveryTwoWeeks, "2026-12-18")).start,
			day("2027-01-01")
		);
		assert_eq!(
			repeat(bill(&data(), DepositCadence::EveryTwoWeeks, "2026-12-19")).start,
			day("2027-01-04")
		);
	}

	#[test]
	fn examples_4_and_5_twice_monthly_and_monthly_take_the_15th_and_the_last_day() {
		let twice = repeat(bill(&data(), DepositCadence::TwiceMonthly, "2026-12-21"));
		assert_eq!(twice.start, day("2026-12-22"));
		assert_eq!(
			twice.patterns,
			vec![RepeatPattern::Day(15), RepeatPattern::Day(-1)]
		);
		let monthly = repeat(bill(&data(), DepositCadence::Monthly, "2026-12-21"));
		assert_eq!(
			(monthly.frequency, monthly.patterns),
			(Frequency::Monthly, vec![RepeatPattern::Day(-1)])
		);
	}

	#[test]
	fn example_6_it_varies_makes_no_bill() {
		assert_eq!(bill(&data(), DepositCadence::Varies, "2026-12-21"), None);
	}

	#[test]
	fn example_7_no_live_open_on_budget_account_makes_no_bill() {
		let data = data();
		for account in [
			None,
			Some(AccountId::new("401k")),
			Some(AccountId::new("old")),
			Some(AccountId::new("missing")),
		] {
			let made = paycheck_bill(
				&data,
				Money::from_minor(240000),
				DepositCadence::Monthly,
				account.as_ref(),
				day("2026-12-21"),
			)
			.unwrap();
			assert_eq!(made, None);
		}
	}

	#[test]
	fn example_9_zero_or_less_is_refused_with_the_plain_line() {
		for minor in [0, -40000] {
			let refused = paycheck_bill(
				&data(),
				Money::from_minor(minor),
				DepositCadence::Monthly,
				Some(&main()),
				day("2026-12-21"),
			);
			assert!(
				matches!(refused, Err(CoreError::Invalid(message)) if message == NOT_ONE_AMOUNT)
			);
		}
	}

	#[test]
	fn example_10_cents_are_kept_exactly() {
		let made = paycheck_bill(
			&data(),
			Money::from_minor(240050),
			DepositCadence::Monthly,
			Some(&main()),
			day("2026-12-21"),
		)
		.unwrap()
		.unwrap();
		assert_eq!(made.amount, BillAmount::About(Money::from_minor(240050)));
	}

	#[test]
	fn example_12_without_wages_the_first_income_envelope_but_never_starting_balances() {
		let mut data = data();
		data.categories.remove(&CategoryId::new("wages"));
		assert_eq!(
			bill(&data, DepositCadence::Monthly, "2026-12-21")
				.unwrap()
				.category,
			Some(CategoryId::new("interest"))
		);
		data.categories.remove(&CategoryId::new("interest"));
		assert_eq!(bill(&data, DepositCadence::Monthly, "2026-12-21"), None);
	}

	#[test]
	fn example_13_a_second_paycheck_bill_is_never_made() {
		let mut data = data();
		data.schedules.insert(
			ScheduleId::new("s"),
			Schedule {
				id: ScheduleId::new("s"),
				name: Some("Paycheck".to_owned()),
				rule: RuleId::new("r"),
				posts_transaction: false,
				completed: false,
				next_date: None,
				tombstone: false,
			},
		);
		assert_eq!(bill(&data, DepositCadence::Monthly, "2026-12-21"), None);
	}
}
