#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! Onboarding's paycheck answer through the exported API (docs/finance/bills.md
//! BL-5): every cadence and every next payday a person can pick, read back the
//! way the screen reads it and paid out the way Actual dates a schedule.
//!
//! Actual's dates are modelled here on their own, from Actual's source:
//! `recurConfigToRSchedule` turns day patterns into rschedule's `byDayOfMonth`
//! (`reference/actual/packages/loot-core/src/shared/schedules.ts:232-243`), where
//! -1 is the month's last day and a day the month lacks is skipped, and
//! `getNextDate` moves a weekend date with `getDateWithSkippedWeekend`
//! (`schedules.ts:283-317`), the Friday before for `weekendSolveMode: before`.

#[path = "support/actual_file.rs"]
mod actual_file;

use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;

use chrono::{Datelike, Days, Months, NaiveDate, Weekday};
use veritas_ffi::{
	BillStatus, BillSummary, CancelToken, Command, DepositCadence, FfiError, Month, NumberStyle,
	PaycheckDates, Session, paycheck_dates,
};

struct Unpark(Thread);

impl Wake for Unpark {
	fn wake(self: Arc<Self>) {
		self.0.unpark();
	}
}

fn block_on<F: Future>(future: F) -> F::Output {
	let waker = Waker::from(Arc::new(Unpark(std::thread::current())));
	let mut context = Context::from_waker(&waker);
	let mut future = pin!(future);
	loop {
		if let Poll::Ready(output) = future.as_mut().poll(&mut context) {
			return output;
		}
		std::thread::park();
	}
}

struct Scratch(PathBuf);

impl Scratch {
	fn new(label: &str) -> Self {
		static NEXT: AtomicUsize = AtomicUsize::new(0);
		let path = Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!(
			"ffi-paycheck-{label}-{}-{}",
			std::process::id(),
			NEXT.fetch_add(1, Ordering::Relaxed)
		));
		let _ = std::fs::remove_dir_all(&path);
		std::fs::create_dir_all(&path).unwrap();
		Scratch(path)
	}

	fn budget(&self) -> String {
		self.0.join("budget").display().to_string()
	}

	fn join(&self, name: &str) -> PathBuf {
		self.0.join(name)
	}
}

impl Drop for Scratch {
	fn drop(&mut self) {
		let _ = std::fs::remove_dir_all(&self.0);
	}
}

const STARTING_BALANCE: i64 = 150_000;

/// A budget as onboarding makes it: one kept checking account, "Main".
fn new_budget(scratch: &Scratch) -> (Arc<Session>, String) {
	let session = block_on(Session::create_budget(
		"Household".to_owned(),
		scratch.budget(),
		veritas_ffi::NumberFormat {
			currency: Some("USD".to_owned()),
			style: NumberStyle::CommaDot,
			hide_decimals: false,
			symbol_first: None,
			symbol_space: None,
		},
		veritas_ffi::NewBudgetOptions {
			retirement_401k: false,
			hsa: false,
			accounts: vec![veritas_ffi::NewAccount {
				name: "Main".to_owned(),
				kind: veritas_ffi::NewAccountKind::Checking,
				starting_balance: STARTING_BALANCE,
				loan: None,
				savings_rate: None,
			}],
		},
		"2026-11-18".to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	let main = session.overview("2026-11-18".to_owned()).unwrap().groups[0].accounts[0]
		.id
		.clone();
	(session, main)
}

fn day(text: &str) -> NaiveDate {
	NaiveDate::parse_from_str(text, "%Y-%m-%d").unwrap()
}

fn text(date: NaiveDate) -> String {
	date.format("%Y-%m-%d").to_string()
}

fn paychecks(session: &Session, today: NaiveDate) -> Vec<BillSummary> {
	session
		.bills(text(today))
		.unwrap()
		.into_iter()
		.filter(|bill| bill.name.as_deref() == Some("Paycheck"))
		.collect()
}

fn to_budget(session: &Session, today: NaiveDate) -> i64 {
	let month = Month {
		year: today.year(),
		month: today.month(),
	};
	session.budget_month(month, text(today)).unwrap().to_budget
}

fn paycheck(
	amount: i64,
	cadence: DepositCadence,
	account: &str,
	next_payday: Option<NaiveDate>,
) -> Command {
	Command::CreatePaycheckBill {
		amount,
		cadence,
		account_id: Some(account.to_owned()),
		next_payday: next_payday.map(text),
	}
}

fn is_last_day(date: NaiveDate) -> bool {
	date.succ_opt().unwrap().month() != date.month()
}

fn last_day(year: i32, month: u32) -> u32 {
	let first = NaiveDate::from_ymd_opt(year, month, 1).unwrap();
	(first + Months::new(1)).pred_opt().unwrap().day()
}

/// BL-5 rule 16's table, as written, for a pick the core accepts.
fn spec_days(cadence: DepositCadence, picked: NaiveDate) -> Vec<i8> {
	let d = picked.day() as i8;
	let last = is_last_day(picked);
	match cadence {
		DepositCadence::Weekly | DepositCadence::EveryTwoWeeks | DepositCadence::Varies => vec![],
		DepositCadence::Monthly if last || d == 29 || d == 30 => vec![-1],
		DepositCadence::Monthly => vec![d],
		DepositCadence::TwiceMonthly if last || d == 15 || d == 30 => vec![15, -1],
		DepositCadence::TwiceMonthly => match d {
			1 => vec![1, 15],
			16 => vec![1, 16],
			29 => vec![14, -1],
			2..=13 => vec![d, d + 15],
			_ => vec![d - 15, d],
		},
	}
}

/// Saturday and Sunday fall due the Friday before.
fn friday_before(date: NaiveDate) -> NaiveDate {
	match date.weekday() {
		Weekday::Sat => date - Days::new(1),
		Weekday::Sun => date - Days::new(2),
		_ => date,
	}
}

/// Actual's paydays for a schedule starting on `start`, before any weekend
/// move: every `interval` weeks, or the pattern days of every month, a day the
/// month lacks skipped and -1 its last day.
fn actual_paydays(
	cadence: DepositCadence,
	start: NaiveDate,
	days: &[i8],
	count: usize,
) -> Vec<NaiveDate> {
	match cadence {
		DepositCadence::Weekly | DepositCadence::EveryTwoWeeks => {
			let step = if cadence == DepositCadence::Weekly {
				7
			} else {
				14
			};
			(0..count as u64)
				.map(|k| start + Days::new(k * step))
				.collect()
		}
		_ => {
			let mut out = Vec::new();
			let mut month = start.with_day(1).unwrap();
			while out.len() < count {
				let length = last_day(month.year(), month.month());
				let mut in_month: Vec<NaiveDate> = days
					.iter()
					.filter_map(|&pattern| {
						let day = if pattern < 0 { length } else { pattern as u32 };
						(day <= length).then(|| month.with_day(day).unwrap())
					})
					.filter(|date| *date >= start)
					.collect();
				in_month.sort();
				in_month.dedup();
				out.extend(in_month);
				month = month + Months::new(1);
			}
			out.truncate(count);
			out
		}
	}
}

fn longest_gap(cadence: DepositCadence) -> u64 {
	match cadence {
		DepositCadence::Weekly => 7,
		DepositCadence::EveryTwoWeeks => 14,
		DepositCadence::TwiceMonthly => 16,
		DepositCadence::Monthly => 31,
		DepositCadence::Varies => 0,
	}
}

/// BL-5 rule 17: why a pick is refused, or `None` when it makes a bill.
fn refusal(cadence: DepositCadence, picked: NaiveDate, today: NaiveDate) -> Option<&'static str> {
	if picked < today {
		return Some("a: before today");
	}
	let first = actual_paydays(cadence, picked, &spec_days(cadence, picked), 1)[0];
	if friday_before(first) < today {
		return Some("b: weekend move before today");
	}
	if picked > today + Days::new(longest_gap(cadence)) {
		return Some("c: too far");
	}
	if cadence == DepositCadence::TwiceMonthly && picked.day() == 14 && !is_last_day(picked) {
		return Some("d: twice-monthly 14th");
	}
	None
}

const CADENCES: [DepositCadence; 4] = [
	DepositCadence::Weekly,
	DepositCadence::EveryTwoWeeks,
	DepositCadence::TwiceMonthly,
	DepositCadence::Monthly,
];

/// Todays that put the edges inside the sweep: a weekend today, a month ending
/// on a weekend, February in a common and a leap year, and a 30-day month's end.
const TODAYS: [&str; 6] = [
	"2026-12-21",
	"2026-12-19",
	"2027-01-30",
	"2027-02-10",
	"2028-02-14",
	"2027-04-28",
];

#[test]
fn bl5_every_pick_reads_back_the_dates_its_bill_then_falls_due_on_as_actual_dates_them() {
	let scratch = Scratch::new("sweep");
	let (session, main) = new_budget(&scratch);
	let mut accepted = 0;
	for today in TODAYS.map(day) {
		for cadence in CADENCES {
			let first_pick = today - Days::new(3);
			let last_pick = today + Days::new(longest_gap(cadence) + 3);
			for picked in first_pick.iter_days().take_while(|date| *date <= last_pick) {
				let case = format!("{cadence:?}, today {today}, picked {picked}");
				let read_back = paycheck_dates(cadence, text(picked), text(today));
				assert!(paychecks(&session, today).is_empty(), "{case}");
				let made = session.perform(paycheck(240_000, cadence, &main, Some(picked)));
				if let Some(why) = refusal(cadence, picked, today) {
					assert!(
						matches!(read_back, Err(FfiError::Invalid { .. })),
						"{case}: the screen accepts a pick BL-5 17{why} refuses: {read_back:?}"
					);
					assert!(
						matches!(made, Err(FfiError::Invalid { .. })),
						"{case}: the bill is made for a pick BL-5 17{why} refuses"
					);
					assert!(paychecks(&session, today).is_empty(), "{case}");
					continue;
				}
				made.unwrap_or_else(|error| panic!("{case}: refused {error:?}"));
				accepted += 1;

				let days = spec_days(cadence, picked);
				let paydays: Vec<String> = actual_paydays(cadence, picked, &days, 13)
					.into_iter()
					.map(|date| text(friday_before(date)))
					.collect();
				let PaycheckDates {
					start,
					first,
					shown,
					days: read_days,
				} = read_back.unwrap().unwrap();
				let first_payday = actual_paydays(cadence, picked, &days, 1)[0];
				assert_eq!(start, text(picked), "{case}: the stored start");
				assert_eq!(read_days, days, "{case}: BL-5 rule 16's days");
				assert_eq!(first, text(first_payday), "{case}: the first payday");
				assert_eq!(shown, paydays[0], "{case}: the date the screen reads back");

				let bills = paychecks(&session, today);
				assert_eq!(bills.len(), 1, "{case}");
				let bill = &bills[0];
				assert_eq!(
					bill.next_date.as_deref(),
					Some(shown.as_str()),
					"{case}: the bill falls due on the date the screen read back"
				);
				assert_ne!(bill.status, BillStatus::Missed, "{case}: missed on day one");
				let due: Vec<String> = session
					.upcoming(400, text(today))
					.unwrap()
					.into_iter()
					.filter(|occurrence| occurrence.bill_id == bill.id)
					.map(|occurrence| occurrence.date)
					.take(paydays.len())
					.collect();
				assert_eq!(
					due, paydays,
					"{case}: a year of paydays as Actual dates them"
				);

				session.undo().unwrap();
			}
		}
	}
	assert!(accepted > 300, "only {accepted} picks were accepted");
}

/// The class BL-5 rule 16 exists for: a 29th or 30th payday is paid every
/// month, February included, on the month's last day or the Friday before it.
#[test]
fn bl5_a_29th_or_30th_payday_is_paid_in_every_month_of_the_year_including_february() {
	let scratch = Scratch::new("month-end");
	let (session, main) = new_budget(&scratch);
	for (today, picked) in [
		("2026-12-21", "2026-12-29"),
		("2026-12-21", "2026-12-30"),
		("2027-01-20", "2027-01-29"),
		("2027-01-20", "2027-01-30"),
		("2027-04-20", "2027-04-29"),
		("2027-04-20", "2027-04-30"),
		("2028-01-20", "2028-01-29"),
		("2028-01-20", "2028-01-30"),
	] {
		let today = day(today);
		let picked = day(picked);
		for cadence in [DepositCadence::Monthly, DepositCadence::TwiceMonthly] {
			let case = format!("{cadence:?} picked {picked}");
			assert!(paychecks(&session, today).is_empty(), "{case}");
			session
				.perform(paycheck(240_000, cadence, &main, Some(picked)))
				.unwrap();
			let bill = paychecks(&session, today).remove(0);
			let due: Vec<NaiveDate> = session
				.upcoming(400, text(today))
				.unwrap()
				.into_iter()
				.filter(|occurrence| occurrence.bill_id == bill.id)
				.map(|occurrence| day(&occurrence.date))
				.collect();
			let mut month = picked.with_day(1).unwrap() + Months::new(1);
			for _ in 0..12 {
				let last = month
					.with_day(last_day(month.year(), month.month()))
					.unwrap();
				let in_month: Vec<_> = due
					.iter()
					.filter(|date| date.year() == month.year() && date.month() == month.month())
					.collect();
				assert!(
					in_month.contains(&&friday_before(last)),
					"{case}: {} has no payday on its last day or the Friday before: {in_month:?}",
					month.format("%B %Y")
				);
				let expected = if cadence == DepositCadence::Monthly {
					1
				} else {
					2
				};
				assert_eq!(in_month.len(), expected, "{case}: {month}");
				month = month + Months::new(1);
			}
			session.undo().unwrap();
		}
	}
}

/// BL-5 rule 8 and examples 11 and 15: the bill leaves To Budget alone until
/// Paid, Paid adds exactly the amount, and undoing Paid takes it back out.
#[test]
fn bl5_to_budget_moves_only_when_the_paycheck_is_marked_paid() {
	let scratch = Scratch::new("paid");
	let (session, main) = new_budget(&scratch);
	let today = day("2026-12-21");
	assert_eq!(to_budget(&session, today), STARTING_BALANCE);

	session
		.perform(paycheck(60_050, DepositCadence::Weekly, &main, Some(today)))
		.unwrap();
	let bill = paychecks(&session, today).remove(0);
	assert_eq!(bill.status, BillStatus::Due, "a payday of today is due");
	assert_eq!(bill.next_date.as_deref(), Some("2026-12-21"));
	assert_eq!(to_budget(&session, today), STARTING_BALANCE);
	for month in ["2027-01-15", "2027-06-15"] {
		assert_eq!(
			to_budget(&session, day(month)),
			STARTING_BALANCE,
			"no future month counts a paycheck that hasn't come"
		);
	}
	assert_eq!(
		to_budget(&session, today),
		STARTING_BALANCE,
		"back on today"
	);

	session
		.perform(Command::PayBill {
			payment: veritas_ffi::BillPayment {
				bill_id: bill.id.clone(),
				occurrence: bill.next_date.clone().unwrap(),
				amount: bill.scheduled_amount.unwrap(),
				date: text(today),
				showed: None,
				rest: veritas_ffi::BillRest::ThatsAll,
				lines: None,
				sides: Vec::new(),
				budget_principal: false,
			},
		})
		.unwrap();
	assert_eq!(to_budget(&session, today), STARTING_BALANCE + 60_050);
	assert_eq!(
		paychecks(&session, today).remove(0).status,
		BillStatus::Paid
	);

	session.undo().unwrap();
	assert_eq!(to_budget(&session, today), STARTING_BALANCE);
	assert_eq!(paychecks(&session, today).len(), 1);
}

/// BL-5 rule 11 and example 13: once a "Paycheck" bill exists, onboarding's
/// answer writes nothing and refuses nothing, whatever date it carries.
#[test]
fn bl5_with_a_paycheck_bill_already_there_a_second_answer_writes_nothing_and_refuses_nothing() {
	let scratch = Scratch::new("replay");
	let (session, main) = new_budget(&scratch);
	let today = day("2026-12-21");
	session
		.perform(paycheck(
			240_000,
			DepositCadence::EveryTwoWeeks,
			&main,
			None,
		))
		.unwrap();
	let original = paychecks(&session, today);
	assert_eq!(original.len(), 1);

	session
		.perform(paycheck(
			99_900,
			DepositCadence::Monthly,
			&main,
			Some(day("2026-12-31")),
		))
		.unwrap();
	assert_eq!(
		paychecks(&session, today),
		original,
		"the bill is left alone"
	);

	for (cadence, picked) in [
		(DepositCadence::Weekly, "2026-12-14"),
		(DepositCadence::Weekly, "2027-03-01"),
		(DepositCadence::TwiceMonthly, "2027-01-14"),
	] {
		let outcome = session.perform(paycheck(99_900, cadence, &main, Some(day(picked))));
		assert!(
			outcome.is_ok(),
			"{cadence:?} {picked}: a Paycheck bill exists, so nothing is checked: {outcome:?}"
		);
		assert_eq!(paychecks(&session, today), original);
	}

	session.undo().unwrap();
	assert!(
		paychecks(&session, today).is_empty(),
		"the replays left no undo step of their own"
	);
}

/// BL-5 rule 12: a budget that still carries the retired setting imports,
/// and nothing reads it: its bills are the ones the same file has without it.
#[test]
fn bl5_an_actual_file_still_carrying_the_typical_deposit_imports_and_reopens() {
	let scratch = Scratch::new("retired");
	let fixture =
		Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/all-features.zip");
	let zip = scratch.join("with-deposit.zip");
	std::fs::copy(&fixture, &zip).unwrap();
	actual_file::rewrite(
		&zip,
		"CREATE TABLE IF NOT EXISTS veritas_meta (key TEXT PRIMARY KEY, value TEXT); \
		 INSERT OR REPLACE INTO veritas_meta (key, value) VALUES \
		 ('paycheck.typical_deposit', '{\"amount\":240000,\"cadence\":\"every_two_weeks\"}');",
	);
	let carried: String = actual_file::open(&zip)
		.query_row(
			"SELECT value FROM veritas_meta WHERE key = 'paycheck.typical_deposit'",
			[],
			|row| row.get(0),
		)
		.unwrap();
	assert!(carried.contains("240000"), "the file carries the row");

	let today = "2026-11-13".to_owned();
	let plain = block_on(Session::import_actual_zip(
		fixture.display().to_string(),
		scratch.join("plain").display().to_string(),
		"2026-11-18".to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	let expected = plain.bills(today.clone()).unwrap();
	plain.close().unwrap();

	let session = block_on(Session::import_actual_zip(
		zip.display().to_string(),
		scratch.budget(),
		"2026-11-18".to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	assert_eq!(session.bills(today.clone()).unwrap(), expected);
	session.close().unwrap();
	let reopened = block_on(Session::open(
		scratch.budget(),
		"2026-11-18".to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	assert_eq!(reopened.bills(today).unwrap(), expected);
	reopened.close().unwrap();
}

/// What Actual reads from the exported file for a 30th payday: the schedule's
/// rule holds the recurrence the dates above model (-1 is the last day, a
/// weekend falls due the Friday before), About the amount in Wages, and no
/// auto-post. The column and JSON shapes are `schedules.ts:201-252` and
/// `extractScheduleConds` (`schedules.ts:256-281`).
#[test]
fn bl5_the_exported_file_holds_the_last_day_recurrence_actual_dates_the_bill_by() {
	let scratch = Scratch::new("exported");
	let (session, main) = new_budget(&scratch);
	let today = day("2026-12-21");
	assert!(paychecks(&session, today).is_empty());
	session
		.perform(paycheck(
			240_000,
			DepositCadence::Monthly,
			&main,
			Some(day("2026-12-30")),
		))
		.unwrap();
	let zip = scratch.join("paycheck.zip");
	block_on(session.export_actual_zip(
		zip.display().to_string(),
		veritas_ffi::ActualExportOptions::default(),
		CancelToken::new(),
	))
	.unwrap();

	let file = actual_file::open(&zip);
	let (rule, posts, next): (String, i64, i64) = file
		.query_row(
			"SELECT s.rule, s.posts_transaction, n.local_next_date FROM schedules s \
			 JOIN schedules_next_date n ON n.schedule_id = s.id \
			 WHERE s.name = 'Paycheck' AND s.tombstone = 0",
			[],
			|row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
		)
		.unwrap();
	assert_eq!(posts, 0, "the bill waits for Paid");
	assert_eq!(
		next, 20_261_231,
		"Actual's next date is the last day of December"
	);
	let conditions: String = file
		.query_row(
			"SELECT conditions FROM rules WHERE id = ?1",
			[&rule],
			|row| row.get(0),
		)
		.unwrap();
	let conditions: serde_json::Value = serde_json::from_str(&conditions).unwrap();
	let find = |field: &str| {
		conditions
			.as_array()
			.unwrap()
			.iter()
			.find(|condition| condition["field"] == field)
			.unwrap_or_else(|| panic!("no {field} condition in {conditions}"))
			.clone()
	};
	let date = find("date");
	assert_eq!(date["op"], "isapprox");
	assert_eq!(date["value"]["frequency"], "monthly");
	assert_eq!(date["value"]["start"], "2026-12-30");
	assert_eq!(
		date["value"]["patterns"],
		serde_json::json!([{"type": "day", "value": -1}])
	);
	assert_eq!(date["value"]["skipWeekend"], true);
	assert_eq!(date["value"]["weekendSolveMode"], "before");
	let amount = find("amount");
	assert_eq!(amount["op"], "isapprox");
	assert_eq!(amount["value"], 240_000);
	assert_eq!(find("acct")["value"], main.as_str());
}
