//! The onboarding paycheck bill (docs/finance/bills.md BL-5): the typical
//! deposit onboarding asks for becomes one recurring expected income bill.

use chrono::{Datelike, Days, Weekday};
use veritas_domain::{AccountId, BudgetData, CategoryId, CivilDate, CoreError, Money};
use veritas_rules::{
	Bill, BillAmount, BillDate, Frequency, Repeat, RepeatEnd, RepeatPattern, WeekendMove,
};

/// How often the paycheck lands, as onboarding asks it. `Varies` is pay with
/// no steady rhythm, and makes no bill.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DepositCadence {
	Weekly,
	EveryTwoWeeks,
	TwiceMonthly,
	Monthly,
	Varies,
}

/// BL-5 rule 10. Actual refuses two schedules with the same name.
pub const NAME: &str = "Paycheck";
const WAGES: &str = "Wages";
const STARTING_BALANCES: &str = "Starting Balances";

/// BL-5 rule 9.
pub const NOT_ONE_AMOUNT: &str = "Enter one amount more than zero.";

/// The bill BL-5 makes from the answer, or `None` when it makes none: the
/// cadence varies, there is no live open on-budget deposit account, no income
/// envelope to put it in, or a bill named "Paycheck" already exists. A given
/// `next_payday` sets its dates (rule 16) or is refused (rule 17).
pub fn paycheck_bill(
	data: &BudgetData,
	amount: Money,
	cadence: DepositCadence,
	account: Option<&AccountId>,
	next_payday: Option<CivilDate>,
	today: CivilDate,
) -> Result<Option<Bill>, CoreError> {
	if amount <= Money::ZERO {
		return Err(CoreError::Invalid(NOT_ONE_AMOUNT.to_owned()));
	}
	if cadence == DepositCadence::Varies {
		return Ok(None);
	}
	let Some(account) = account.filter(|id| {
		data.accounts
			.get(*id)
			.is_some_and(|account| !account.tombstone && !account.closed && !account.off_budget)
	}) else {
		return Ok(None);
	};
	let date = match next_payday {
		Some(picked) => picked_date(cadence, picked, today)?,
		None => first_date(cadence, today),
	};
	let Some(date) = date else {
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

/// What the screen reads back for a picked next payday (BL-5 rules 16 and
/// 17): the stored start, the first payday the repeat gives (later than the
/// start when a 29th or 30th becomes the last day), the date that payday
/// falls due after any weekend move, and the days of the month it repeats on
/// (-1 the last day; none for a weekly cadence). `None` when the cadence varies.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PaycheckDates {
	pub start: CivilDate,
	pub first: CivilDate,
	pub shown: CivilDate,
	pub days: Vec<i8>,
}

pub fn paycheck_dates(
	cadence: DepositCadence,
	picked: CivilDate,
	today: CivilDate,
) -> Result<Option<PaycheckDates>, CoreError> {
	Ok(picked_date(cadence, picked, today)?.map(|repeat| {
		let days = month_days(&repeat);
		let first = first_payday(picked, &days);
		PaycheckDates {
			start: repeat.start,
			first,
			shown: friday_before(first),
			days,
		}
	}))
}

fn month_days(repeat: &Repeat) -> Vec<i8> {
	repeat
		.patterns
		.iter()
		.filter_map(|pattern| match pattern {
			RepeatPattern::Day(day) => Some(*day),
			RepeatPattern::Weekday(..) => None,
		})
		.collect()
}

/// The first date the repeat lands on from the picked day: the pick itself,
/// or for a 29th or 30th stored as -1, the last day of that month. A day past
/// the month's length is skipped the way rschedule skips it
/// (`veritas_rules::recur`, `monthly_on_the_31st_skips_short_months`).
fn first_payday(picked: CivilDate, days: &[i8]) -> CivilDate {
	let length = i64::from(picked.naive().num_days_in_month());
	let from = i64::from(picked.naive().day());
	days.iter()
		.map(|&day| {
			if day < 0 {
				length + i64::from(day) + 1
			} else {
				i64::from(day)
			}
		})
		.filter(|day| (from..=length).contains(day))
		.min()
		.and_then(|day| picked.naive().with_day(u32::try_from(day).ok()?))
		.map_or(picked, CivilDate::from)
}

/// BL-5 rule 3's weekend move on one date: a Saturday or Sunday falls due the Friday before.
fn friday_before(date: CivilDate) -> CivilDate {
	let back = match date.naive().weekday() {
		Weekday::Sat => 1,
		Weekday::Sun => 2,
		_ => 0,
	};
	CivilDate::from(date.naive() - Days::new(back))
}

fn spoken(date: CivilDate) -> String {
	date.naive().format("%B %-d, %Y").to_string()
}

/// BL-5 rules 16 and 17: the recurrence a picked next payday makes, or why it can't make one.
fn picked_date(
	cadence: DepositCadence,
	picked: CivilDate,
	today: CivilDate,
) -> Result<Option<Repeat>, CoreError> {
	let refuse = |message: String| Err(CoreError::Invalid(message));
	let longest_gap = match cadence {
		DepositCadence::Varies => return Ok(None),
		DepositCadence::Weekly => 7,
		DepositCadence::EveryTwoWeeks => 14,
		DepositCadence::TwiceMonthly => 16,
		DepositCadence::Monthly => 31,
	};
	if picked < today {
		return refuse(format!(
			"{} is before today. Pick the next payday, today or later.",
			spoken(picked)
		));
	}
	let day = picked.naive().day();
	let is_last_day = (picked.naive() + Days::new(1)).month() != picked.naive().month();
	let to_last_day = is_last_day || day == 29 || day == 30;
	let d = day as i8;
	let (interval, frequency, patterns) = match cadence {
		DepositCadence::Varies => return Ok(None),
		DepositCadence::Weekly => (1, Frequency::Weekly, vec![]),
		DepositCadence::EveryTwoWeeks => (2, Frequency::Weekly, vec![]),
		DepositCadence::Monthly => (
			1,
			Frequency::Monthly,
			vec![if to_last_day { -1 } else { d }],
		),
		DepositCadence::TwiceMonthly => (
			1,
			Frequency::Monthly,
			match d {
				_ if is_last_day => vec![15, -1],
				15 | 30 => vec![15, -1],
				29 => vec![14, -1],
				1 => vec![1, 15],
				16 => vec![1, 16],
				2..=13 => vec![d, d + 15],
				_ => vec![d - 15, d],
			},
		),
	};
	let shown = friday_before(first_payday(picked, &patterns));
	if shown < today {
		return refuse(format!(
			"Pay due on a weekend lands the Friday before, {}, and that's before today. Pick a weekday from today on, or a later weekend.",
			spoken(shown)
		));
	}
	let latest = CivilDate::from(today.naive() + Days::new(longest_gap));
	if picked > latest {
		return refuse(format!(
			"That's further off than one pay period. Pick a date on or before {}.",
			spoken(latest)
		));
	}
	if cadence == DepositCadence::TwiceMonthly && day == 14 {
		return refuse(
			"We can't tell the second payday from the 14th. Pick the last day of the month or another date."
				.to_owned(),
		);
	}
	Ok(Some(Repeat {
		start: picked,
		interval,
		frequency,
		patterns: patterns.into_iter().map(RepeatPattern::Day).collect(),
		weekend: Some(WeekendMove::Before),
		end: RepeatEnd::Never,
	}))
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
			None,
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
				None,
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
				None,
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
			None,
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

	fn picked(
		cadence: DepositCadence,
		picked: &str,
		today: &str,
	) -> Result<Option<Bill>, CoreError> {
		paycheck_bill(
			&data(),
			Money::from_minor(240000),
			cadence,
			Some(&main()),
			Some(day(picked)),
			day(today),
		)
	}

	fn refusal(result: Result<Option<Bill>, CoreError>) -> String {
		match result {
			Err(CoreError::Invalid(message)) => message,
			other => panic!("refused, not {other:?}"),
		}
	}

	fn days(cadence: DepositCadence, date: &str, today: &str) -> Vec<i8> {
		paycheck_dates(cadence, day(date), day(today))
			.unwrap()
			.unwrap()
			.days
	}

	#[test]
	fn example_14_every_two_weeks_starts_on_the_picked_payday() {
		let repeat =
			repeat(picked(DepositCadence::EveryTwoWeeks, "2026-12-25", "2026-12-21").unwrap());
		assert_eq!(
			(repeat.start, repeat.interval, repeat.patterns),
			(day("2026-12-25"), 2, vec![])
		);
		assert_eq!(repeat.weekend, Some(WeekendMove::Before));
		assert!(
			refusal(picked(
				DepositCadence::EveryTwoWeeks,
				"2027-01-05",
				"2026-12-21"
			))
			.contains("January 4, 2027")
		);
	}

	#[test]
	fn example_15_a_payday_of_today_is_accepted() {
		assert!(
			picked(DepositCadence::Weekly, "2026-12-21", "2026-12-21")
				.unwrap()
				.is_some()
		);
	}

	#[test]
	fn example_16_a_date_before_today_is_refused_and_never_rolled_forward() {
		let message = refusal(picked(DepositCadence::Weekly, "2026-12-20", "2026-12-21"));
		assert_eq!(
			message,
			"December 20, 2026 is before today. Pick the next payday, today or later."
		);
	}

	#[test]
	fn example_17_a_weekend_pick_keeps_its_start_and_falls_due_the_friday_before() {
		let message = refusal(picked(DepositCadence::Weekly, "2026-12-19", "2026-12-19"));
		assert!(message.contains("December 18, 2026"), "{message}");
		refusal(picked(DepositCadence::Weekly, "2026-12-20", "2026-12-19"));
		assert!(
			picked(DepositCadence::Weekly, "2026-12-21", "2026-12-19")
				.unwrap()
				.is_some()
		);
		let dates = paycheck_dates(DepositCadence::Weekly, day("2026-12-26"), day("2026-12-21"))
			.unwrap()
			.unwrap();
		assert_eq!(
			(dates.start, dates.shown),
			(day("2026-12-26"), day("2026-12-25"))
		);
	}

	#[test]
	fn example_18_a_date_past_the_longest_gap_names_the_latest_one() {
		let message = refusal(picked(DepositCadence::Weekly, "2026-12-29", "2026-12-21"));
		assert_eq!(
			message,
			"That's further off than one pay period. Pick a date on or before December 28, 2026."
		);
		assert!(
			picked(DepositCadence::Monthly, "2027-01-21", "2026-12-21")
				.unwrap()
				.is_some()
		);
		refusal(picked(DepositCadence::Monthly, "2027-01-22", "2026-12-21"));
	}

	#[test]
	fn examples_19_to_21_monthly_takes_the_day_or_the_last_day() {
		assert_eq!(
			days(DepositCadence::Monthly, "2026-12-31", "2026-12-21"),
			vec![-1]
		);
		assert_eq!(
			days(DepositCadence::Monthly, "2027-01-01", "2026-12-21"),
			vec![1]
		);
		assert_eq!(
			days(DepositCadence::Monthly, "2027-02-28", "2027-02-10"),
			vec![-1]
		);
		let dates = paycheck_dates(
			DepositCadence::Monthly,
			day("2027-02-28"),
			day("2027-02-10"),
		)
		.unwrap()
		.unwrap();
		assert_eq!(dates.shown, day("2027-02-26"));
	}

	#[test]
	fn examples_22_to_24_twice_monthly_guesses_the_second_payday() {
		assert_eq!(
			days(DepositCadence::TwiceMonthly, "2027-01-01", "2026-12-21"),
			vec![1, 15]
		);
		assert_eq!(
			days(DepositCadence::TwiceMonthly, "2027-01-05", "2026-12-21"),
			vec![5, 20]
		);
		assert_eq!(
			days(DepositCadence::TwiceMonthly, "2026-12-31", "2026-12-21"),
			vec![15, -1]
		);
		assert_eq!(
			days(DepositCadence::TwiceMonthly, "2026-12-22", "2026-12-21"),
			vec![7, 22]
		);
		assert_eq!(
			days(DepositCadence::TwiceMonthly, "2027-01-15", "2027-01-02"),
			vec![15, -1]
		);
		assert_eq!(
			days(DepositCadence::TwiceMonthly, "2027-01-16", "2027-01-02"),
			vec![1, 16]
		);
		refusal(picked(
			DepositCadence::TwiceMonthly,
			"2027-01-14",
			"2027-01-02",
		));
	}

	#[test]
	fn a_29th_or_30th_is_paid_on_the_last_day_of_every_month() {
		let today = day("2026-12-21");
		assert_eq!(
			days(DepositCadence::Monthly, "2026-12-29", "2026-12-21"),
			vec![-1]
		);
		assert_eq!(
			days(DepositCadence::TwiceMonthly, "2026-12-30", "2026-12-21"),
			vec![15, -1]
		);
		assert_eq!(
			days(DepositCadence::TwiceMonthly, "2026-12-29", "2026-12-21"),
			vec![14, -1]
		);

		let dates = paycheck_dates(DepositCadence::Monthly, day("2026-12-30"), today)
			.unwrap()
			.unwrap();
		assert_eq!(dates.days, vec![-1]);
		assert_eq!(dates.start, day("2026-12-30"), "stored as picked (rule 16)");
		assert_eq!(dates.first, day("2026-12-31"));
		assert_eq!(dates.shown, day("2026-12-31"));

		let bill = picked(DepositCadence::Monthly, "2026-12-30", "2026-12-21")
			.unwrap()
			.unwrap();
		assert_eq!(bill.next_date(today).unwrap(), Some(dates.shown));
		assert_eq!(
			bill.upcoming_dates(today, 4).unwrap(),
			[
				day("2026-12-31"),
				day("2027-01-29"),
				day("2027-02-26"),
				day("2027-03-31")
			],
			"the last day every month, February included, each moved off a weekend"
		);
	}

	#[test]
	fn a_last_day_pick_on_a_weekend_checks_the_friday_before_that_last_day() {
		let dates = paycheck_dates(
			DepositCadence::Monthly,
			day("2027-01-30"),
			day("2027-01-29"),
		)
		.unwrap()
		.unwrap();
		assert_eq!(dates.first, day("2027-01-31"));
		assert_eq!(dates.shown, day("2027-01-29"));
		let message = refusal(picked(DepositCadence::Monthly, "2027-01-30", "2027-01-30"));
		assert!(message.contains("January 29, 2027"), "{message}");
	}

	#[test]
	fn examples_25_and_26_no_date_or_no_bill_check_nothing() {
		assert_eq!(
			repeat(bill(&data(), DepositCadence::Monthly, "2026-12-21")).start,
			day("2026-12-22")
		);
		assert_eq!(
			picked(DepositCadence::Varies, "1999-01-01", "2026-12-21").unwrap(),
			None
		);
		let no_account = paycheck_bill(
			&data(),
			Money::from_minor(1),
			DepositCadence::Weekly,
			None,
			Some(day("1999-01-01")),
			day("2026-12-21"),
		);
		assert_eq!(no_account.unwrap(), None);
		assert_eq!(
			paycheck_dates(DepositCadence::Varies, day("1999-01-01"), day("2026-12-21")).unwrap(),
			None
		);
	}
}
