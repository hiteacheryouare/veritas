//! docs/finance/loans.md LN-5: part of one date, one odd amount, and what a
//! payment does to a bill's dates.

#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

#[path = "support/book.rs"]
#[allow(dead_code, reason = "each test file uses its own part of the harness")]
mod book;
mod support;

use book::{Book, about, bill, cents, day, exact, line, monthly, weekly};
use veritas_domain::{AccountId, CategoryId, PayeeId, Row, ScheduleId, Transaction, TransactionId};
use veritas_forecast::{Certainty, Forecaster};
use veritas_providers::RowAction;
use veritas_rules::Rest::{StillDue, ThatsAll};
use veritas_rules::{Bill, BillAmount, BillDate, Frequency, PayRequest, Repeat, RepeatEnd, Rest};
use veritas_session::bill_offers::{BillOffer, TowardBill};
use veritas_session::import::Choice;

fn dates(waiting: &[(&str, i64)]) -> Vec<(String, i64)> {
	waiting
		.iter()
		.map(|(date, left)| ((*date).to_owned(), *left))
		.collect()
}

fn rent() -> Book {
	let mut book = Book::new("2027-01-01");
	book.add("rent", &bill(exact(-150_000), monthly("2027-01-01")));
	book
}

#[test]
fn a_part_keeps_the_rest_due_until_it_is_paid() {
	let mut book = rent();
	let first = book.pay("rent", -90_000, "2027-01-01", StillDue);
	assert_eq!(
		book.waiting("rent", "2027-01-31"),
		dates(&[("2027-01-01", 60_000)])
	);
	assert_eq!(book.next("rent"), "2027-02-01");
	assert!(
		book.row(&first).schedule.is_some(),
		"Jan 1 isn't in Feb's window"
	);

	book.today = day("2027-01-15");
	book.pay("rent", -60_000, "2027-01-15", ThatsAll);
	assert_eq!(book.left("rent", "2027-01-31"), 0);
	assert_eq!(book.paid_in("2027-01"), 150_000);
	assert_eq!(book.next("rent"), "2027-02-01");

	book.delete(&first);
	assert_eq!(
		book.waiting("rent", "2027-01-31"),
		dates(&[("2027-01-01", 90_000)])
	);
	book.undo();
	assert_eq!(book.left("rent", "2027-01-31"), 0);
}

#[test]
fn correcting_a_part_moves_what_is_left() {
	let mut book = rent();
	let first = book.pay("rent", -90_000, "2027-01-01", StillDue);
	book.set_amount(&first, -40_000);
	assert_eq!(book.left("rent", "2027-01-31"), 110_000);
	book.set_amount(&first, -150_000);
	assert_eq!(book.left("rent", "2027-01-31"), 0);
}

#[test]
fn skipping_a_part_paid_date_lets_the_rest_go() {
	let mut book = rent();
	book.pay("rent", -90_000, "2027-01-01", StillDue);
	book.skip("rent").unwrap();
	assert_eq!(book.left("rent", "2027-01-31"), 0);
	assert_eq!(book.next("rent"), "2027-02-01");
	let occurrence = &book.data().bill_occurrences[&(ScheduleId::new("rent"), day("2027-01-01"))];
	assert_eq!(occurrence.amount, cents(-90_000));
	assert_eq!(occurrence.paid_from, cents(-90_000));
	book.undo();
	assert_eq!(book.left("rent", "2027-01-31"), 60_000);
}

#[test]
fn money_above_the_bill_never_pays_a_date_to_come() {
	let mut book = Book::new("2027-02-01");
	book.add("loan", &bill(exact(-204_000), monthly("2027-02-01")));
	book.pay("loan", -250_000, "2027-02-01", ThatsAll);
	assert_eq!(
		book.waiting("loan", "2027-03-01"),
		dates(&[("2027-03-01", 204_000)])
	);
}

#[test]
fn an_about_bill_closes_at_actuals_allowance() {
	for (paid, left) in [(-11_500, 0), (-11_100, 0), (-11_099, 901), (-5_000, 7_000)] {
		let mut book = Book::new("2027-01-10");
		book.add("power", &bill(about(-12_000), monthly("2027-01-10")));
		book.pay("power", paid, "2027-01-10", StillDue);
		assert_eq!(book.left("power", "2027-01-31"), left, "{paid}");
	}
	let mut book = Book::new("2027-01-10");
	book.add("power", &bill(about(-12_000), monthly("2027-01-10")));
	book.pay("power", -5_000, "2027-01-10", StillDue);
	assert!(book.due("power", "2027-01-31")[0].left.unwrap().about);
	book.pay("power", -6_100, "2027-01-10", StillDue);
	assert_eq!(book.left("power", "2027-01-31"), 0);
}

#[test]
fn a_between_bill_closes_at_its_low_end() {
	let between = BillAmount::Between(cents(-4_000), cents(-6_000));
	let mut book = Book::new("2027-01-10");
	book.add("water", &bill(between, monthly("2027-01-10")));
	book.pay("water", -2_000, "2027-01-10", StillDue);
	assert_eq!(book.left("water", "2027-01-31"), 3_000);
	book.pay("water", -2_000, "2027-01-10", StillDue);
	assert_eq!(book.left("water", "2027-01-31"), 0);
}

#[test]
fn part_of_a_paycheck_waits_only_when_kept() {
	for (rest, left) in [(ThatsAll, 0), (StillDue, 90_000)] {
		let mut book = Book::new("2027-01-15");
		book.add("pay", &bill(about(240_000), monthly("2027-01-15")));
		book.pay("pay", 150_000, "2027-01-15", rest);
		assert_eq!(book.left("pay", "2027-01-31"), left);
		assert_eq!(book.paid_in("2027-01"), 150_000);
	}
}

fn cleaner() -> Book {
	let mut book = Book::new("2026-12-24");
	book.add_since(
		"2026-12-03",
		"cleaner",
		&bill(exact(-8_000), weekly("2026-12-03")),
	);
	assert_eq!(book.left("cleaner", "2026-12-31"), 40_000);
	book
}

#[test]
fn mark_paid_pays_missed_dates_by_amount_oldest_first() {
	for (amount, rest, next, linked, left) in [
		(-8_000, ThatsAll, "2026-12-10", false, 32_000),
		(-5_000, StillDue, "2026-12-10", false, 35_000),
		(-5_000, ThatsAll, "2026-12-10", false, 32_000),
		(-12_000, ThatsAll, "2026-12-17", false, 24_000),
		(-32_000, ThatsAll, "2026-12-31", true, 8_000),
	] {
		let mut book = cleaner();
		let row = book.pay("cleaner", amount, "2026-12-24", rest);
		assert_eq!(book.next("cleaner"), next, "{amount}");
		assert_eq!(book.row(&row).schedule.is_some(), linked, "{amount}");
		assert_eq!(book.left("cleaner", "2026-12-31"), left, "{amount}");
		assert_eq!(book.paid_in("2026-12"), -amount);
		book.undo();
		assert_eq!(book.left("cleaner", "2026-12-31"), 40_000);
		book.pay("cleaner", amount, "2026-12-24", rest);
		book.run("2026-12-24");
		assert_eq!(
			book.left("cleaner", "2026-12-31"),
			left,
			"after the daily run"
		);
	}
}

#[test]
fn a_part_then_the_rest_of_a_missed_date() {
	let mut book = cleaner();
	book.pay("cleaner", -5_000, "2026-12-24", StillDue);
	book.pay("cleaner", -3_000, "2026-12-24", ThatsAll);
	assert_eq!(book.left("cleaner", "2026-12-31"), 32_000);
	assert_eq!(book.next("cleaner"), "2026-12-10");
}

#[test]
fn lowering_a_payment_of_several_dates_reopens_the_newest() {
	let mut book = cleaner();
	let row = book.pay("cleaner", -32_000, "2026-12-24", ThatsAll);
	book.set_amount(&row, -20_000);
	assert_eq!(
		book.waiting("cleaner", "2026-12-24"),
		dates(&[("2026-12-17", 4_000), ("2026-12-24", 8_000)])
	);
}

#[test]
fn a_post_pays_only_the_date_on_the_card() {
	let mut book = cleaner();
	let first = book.post("cleaner", false).unwrap();
	assert_eq!(book.row(&first).date, day("2026-12-03"));
	assert!(book.row(&first).schedule.is_some());
	assert_eq!(book.next("cleaner"), "2026-12-10");
	let second = book.post("cleaner", true).unwrap();
	assert_eq!(book.row(&second).date, day("2026-12-24"));
	assert!(book.row(&second).schedule.is_none());
	assert_eq!(book.next("cleaner"), "2026-12-17");
	assert_eq!(book.left("cleaner", "2026-12-31"), 24_000);
	assert_eq!(book.paid_in("2026-12"), 16_000);
}

#[test]
fn a_post_after_a_part_writes_what_is_left() {
	let mut book = rent();
	book.pay("rent", -90_000, "2027-01-01", StillDue);
	let rest = book.post("rent", true).unwrap();
	assert_eq!(book.row(&rest).amount, cents(-60_000));
	assert_eq!(book.left("rent", "2027-01-31"), 0);
}

#[test]
fn a_part_dated_in_the_next_dates_window_goes_without_the_schedule() {
	let mut book = rent();
	book.today = day("2027-01-30");
	let row = book.pay("rent", -90_000, "2027-01-30", StillDue);
	assert!(book.row(&row).schedule.is_none());
	assert_eq!(
		book.waiting("rent", "2027-02-01"),
		dates(&[("2027-01-01", 60_000), ("2027-02-01", 150_000)])
	);
	assert_eq!(book.paid_in("2027-01"), 90_000);
}

#[test]
fn the_same_press_twice_adds_one_part() {
	let mut book = rent();
	let first = book.due("rent", "2027-01-01")[0];
	let request = PayRequest {
		occurrence: first.date,
		showed: first.left,
		amount: cents(-90_000),
		date: day("2027-01-01"),
		rest: StillDue,
		lines: None,
		sides: veritas_rules::Sides::new(),
	};
	book.send("rent", &request).unwrap();
	assert!(book.send("rent", &request).is_err());
	assert_eq!(book.left("rent", "2027-01-31"), 60_000);
}

#[test]
fn a_part_paid_date_never_posts_on_its_own() {
	let mut book = Book::new("2027-01-01");
	let mut auto = bill(exact(-150_000), monthly("2027-01-01"));
	auto.posts_transaction = true;
	book.add("rent", &auto);
	book.pay("rent", -90_000, "2027-01-01", StillDue);
	book.run("2027-01-01");
	book.run("2027-01-31");
	assert_eq!(book.data().transactions.len(), 1);
	book.run("2027-02-01");
	assert_eq!(book.data().transactions.len(), 2);
	assert_eq!(
		book.waiting("rent", "2027-02-01"),
		dates(&[("2027-01-01", 60_000)])
	);
}

#[test]
fn lowering_a_posted_row_says_only_part_left() {
	let mut book = Book::new("2027-01-10");
	let mut phone = bill(exact(-6_500), monthly("2027-01-10"));
	phone.posts_transaction = true;
	book.add("phone", &phone);
	book.run("2027-01-10");
	let row = book.data().bill_payments.keys().next().unwrap().clone();
	book.set_amount(&row, -4_000);
	assert_eq!(book.left("phone", "2027-01-31"), 2_500);
	book.run("2027-01-11");
	assert_eq!(book.left("phone", "2027-01-31"), 2_500);
	assert_eq!(book.next("phone"), "2027-02-10");
	book.undo();
	book.undo();
	assert_eq!(book.left("phone", "2027-01-31"), 0);
}

#[test]
fn deleting_the_only_payment_brings_its_date_back() {
	let mut book = rent();
	let row = book.pay("rent", -150_000, "2027-01-01", ThatsAll);
	book.run("2027-01-02");
	assert_eq!(book.next("rent"), "2027-02-01");
	book.delete(&row);
	assert_eq!(
		book.waiting("rent", "2027-01-31"),
		dates(&[("2027-01-01", 150_000)])
	);
}

#[test]
fn a_settled_short_paycheck_stays_settled_until_its_row_goes() {
	let mut book = Book::new("2027-01-15");
	book.add("pay", &bill(about(240_000), monthly("2027-01-15")));
	let row = book.pay("pay", 150_000, "2027-01-15", ThatsAll);
	book.run("2027-01-16");
	book.set_amount(&row, 149_000);
	assert_eq!(book.left("pay", "2027-01-31"), 0);
	book.delete(&row);
	assert_eq!(book.left("pay", "2027-01-31"), 240_000);
}

#[test]
fn raising_the_bill_leaves_past_dates_paid() {
	let mut book = rent();
	book.pay("rent", -150_000, "2027-01-01", ThatsAll);
	book.run("2027-01-02");
	let raised = bill(exact(-160_000), monthly("2027-01-01"));
	book.act(|data, today, _| {
		veritas_session::bills::edit_bill(data, &ScheduleId::new("rent"), &raised, today)
	})
	.unwrap();
	assert_eq!(book.left("rent", "2027-01-31"), 0);
	assert_eq!(book.left("rent", "2027-02-01"), 160_000);
}

#[test]
fn one_dates_own_amount_is_exact_and_posts() {
	let mut book = Book::new("2027-01-02");
	let mut power = bill(about(-12_000), monthly("2027-01-10"));
	power.posts_transaction = true;
	book.add("power", &power);
	book.give("power", "2027-02-10", Some(20_000)).unwrap();
	let own = book.due("power", "2027-02-10")[1];
	assert_eq!(own.left.unwrap().low, cents(20_000));
	assert!(!own.left.unwrap().about);
	book.run("2027-02-10");
	let amounts: Vec<i64> = book
		.data()
		.transactions
		.values()
		.map(|row| row.amount.minor())
		.collect();
	assert_eq!(amounts.iter().sum::<i64>(), -32_000);
	assert_eq!(book.left("power", "2027-02-10"), 0);
}

#[test]
fn a_date_with_its_own_amount_is_part_paid_below_it() {
	let mut book = Book::new("2027-01-02");
	book.add("power", &bill(about(-12_000), monthly("2027-01-10")));
	book.give("power", "2027-01-10", Some(20_000)).unwrap();
	book.pay("power", -19_000, "2027-01-02", StillDue);
	assert_eq!(book.left("power", "2027-01-31"), 1_000);
	assert_eq!(book.next("power"), "2027-02-10");
}

#[test]
fn an_own_amount_goes_with_its_date() {
	let given = |book: &Book| book.data().bill_occurrences.len();
	let mut book = Book::new("2027-01-02");
	book.add("power", &bill(exact(-12_000), monthly("2027-01-10")));
	book.give("power", "2027-01-10", Some(20_000)).unwrap();
	book.skip("power").unwrap();
	assert_eq!(given(&book), 0);
	assert_eq!(book.left("power", "2027-01-31"), 0);
	book.undo();
	assert_eq!(given(&book), 1);

	let moved = bill(exact(-12_000), monthly("2027-01-20"));
	book.act(|data, today, _| {
		veritas_session::bills::edit_bill(data, &ScheduleId::new("power"), &moved, today)
	})
	.unwrap();
	assert_eq!(given(&book), 0);
	book.undo();

	book.give("power", "2027-01-10", None).unwrap();
	assert_eq!(book.left("power", "2027-01-31"), 12_000);
	assert!(book.give("power", "2027-01-11", Some(5_000)).is_err());
	assert!(book.give("power", "2027-01-10", Some(0)).is_err());
}

#[test]
fn a_linked_row_with_no_record_never_pays_a_rest() {
	let mut book = cleaner();
	book.pay("cleaner", -5_000, "2026-12-24", StillDue);
	book.found(|data| {
		let mut row = data.transactions.values().next().unwrap().clone();
		row.id = veritas_domain::TransactionId::new("bank");
		row.amount = cents(-8_000);
		row.schedule = Some(ScheduleId::new("cleaner"));
		vec![veritas_domain::Row::Transaction(row)]
	});
	assert_eq!(
		book.waiting("cleaner", "2026-12-31"),
		dates(&[("2026-12-03", 3_000), ("2026-12-31", 8_000)])
	);
}

#[test]
fn a_rest_outlives_the_end_of_its_bill() {
	for paused in [true, false] {
		let mut book = rent();
		book.pay("rent", -90_000, "2027-01-01", StillDue);
		book.act(|data, _, _| {
			veritas_session::bills::end_bill(data, &ScheduleId::new("rent"), paused)
		})
		.unwrap();
		assert_eq!(
			book.waiting("rent", "2027-12-31"),
			dates(&[("2027-01-01", 60_000)])
		);
		book.pay("rent", -60_000, "2027-01-01", ThatsAll);
		assert_eq!(book.left("rent", "2027-12-31"), 0);
	}
	let mut once = Book::new("2027-01-01");
	once.add(
		"deposit",
		&bill(exact(-50_000), BillDate::Once(day("2027-01-05"))),
	);
	once.pay("deposit", -20_000, "2027-01-01", StillDue);
	assert!(once.completed("deposit"));
	assert_eq!(once.left("deposit", "2027-01-31"), 30_000);
}

#[test]
fn deleting_a_bill_keeps_what_was_paid() {
	let mut book = rent();
	book.pay("rent", -90_000, "2027-01-01", StillDue);
	book.act(|data, _, _| veritas_session::bills::delete_bill(data, &ScheduleId::new("rent")))
		.unwrap();
	assert!(book.data().bill_occurrences.is_empty());
	assert_eq!(book.paid_in("2027-01"), 90_000);
	book.undo();
	assert_eq!(book.left("rent", "2027-01-31"), 60_000);
}

/// Every flow the forecast sees through `through`, in date order.
fn coming(book: &Book, through: &str) -> Vec<(String, i64, bool)> {
	Forecaster::new(book.data())
		.unwrap()
		.scheduled_flows(book.today, day(through))
		.unwrap()
		.flows
		.into_iter()
		.map(|flow| {
			(
				flow.date.to_string(),
				flow.amount.minor(),
				flow.certainty == Certainty::Exact,
			)
		})
		.collect()
}

#[test]
fn the_forecast_takes_what_is_left_and_a_dates_own_amount() {
	let mut book = rent();
	book.pay("rent", -90_000, "2027-01-01", StillDue);
	book.give("rent", "2027-02-01", Some(160_000)).unwrap();
	assert_eq!(
		coming(&book, "2027-03-01"),
		[
			("2027-01-01".to_owned(), -60_000, true),
			("2027-02-01".to_owned(), -160_000, true),
			("2027-03-01".to_owned(), -150_000, true),
		]
	);
	book.pay("rent", -60_000, "2027-01-01", StillDue);
	assert_eq!(coming(&book, "2027-02-01").len(), 1, "January is paid");
}

#[test]
fn the_forecast_keeps_the_rest_of_a_bill_that_ended() {
	let mut book = Book::new("2027-01-01");
	book.add(
		"fee",
		&bill(exact(-90_000), BillDate::Once(day("2027-01-01"))),
	);
	book.pay("fee", -30_000, "2027-01-01", StillDue);
	assert_eq!(
		coming(&book, "2027-12-31"),
		[("2027-01-01".to_owned(), -60_000, true)]
	);
}

#[test]
fn an_about_bills_forecast_reads_each_date_as_one_amount() {
	let mut book = Book::new("2027-01-01");
	book.add("power", &bill(about(-12_000), monthly("2027-01-01")));
	book.pay("power", -5_000, "2027-01-01", StillDue);
	assert_eq!(
		coming(&book, "2027-02-01")[1].1,
		-12_000,
		"a part is not what the bill came to"
	);
	book.pay("power", -6_600, "2027-01-01", StillDue);
	assert_eq!(
		coming(&book, "2027-02-01"),
		[("2027-02-01".to_owned(), -11_600, false)]
	);
}

fn toward(offer: &BillOffer, rest: Rest) -> Choice {
	Choice {
		row: offer.row,
		action: RowAction::Add,
		existing: None,
		toward: Some(TowardBill {
			bill: offer.bill.clone(),
			date: offer.date,
			rest,
			sides: veritas_rules::Sides::new(),
		}),
	}
}

#[test]
fn a_bank_row_equal_to_a_rest_is_offered_and_waits_for_the_person() {
	let mut book = rent();
	book.pay("rent", -90_000, "2027-01-01", StillDue);
	book.today = day("2027-01-15");
	let mut import = book.bank_file(&[("2027-01-14", -60_000, "ACH 0042")]);
	let offers = book.offers(&import);
	assert_eq!(offers.len(), 1);
	assert_eq!(
		(offers[0].date, offers[0].left, offers[0].short),
		(day("2027-01-01"), cents(60_000), None)
	);

	book.import(&import).unwrap();
	assert_eq!(
		book.left("rent", "2027-01-31"),
		60_000,
		"never paid down without the person"
	);
	book.undo();

	import.choices = vec![toward(&offers[0], StillDue)];
	book.import(&import).unwrap();
	assert_eq!(book.left("rent", "2027-01-31"), 0);
	assert_eq!(book.paid_in("2027-01"), 150_000);
	assert_eq!(book.next("rent"), "2027-02-01");
	book.undo();
	assert_eq!(book.left("rent", "2027-01-31"), 60_000);
}

#[test]
fn a_smaller_bank_row_with_the_bills_payee_is_offered_as_part_of_it() {
	let mut book = rent();
	let mut import = book.bank_file(&[
		("2027-01-01", -40_000, "Payee"),
		("2027-01-01", -40_000, "Somebody else"),
		("2027-01-01", 40_000, "Payee"),
	]);
	let offers = book.offers(&import);
	assert_eq!(offers.len(), 1, "{offers:?}");
	assert_eq!((offers[0].row, offers[0].short), (0, Some(cents(110_000))));
	assert_eq!(offers[0].rest, StillDue);

	import.choices = vec![toward(&offers[0], offers[0].rest)];
	book.import(&import).unwrap();
	assert_eq!(
		book.waiting("rent", "2027-01-31"),
		dates(&[("2027-01-01", 110_000)])
	);
	assert_eq!(book.next("rent"), "2027-02-01");
	let paid = book.data().bill_payments.keys().next().unwrap();
	assert_eq!(
		book.row(paid).category.as_ref().unwrap().as_str(),
		"bills",
		"filed as Mark Paid files it"
	);
	book.run("2027-02-01");
	assert_eq!(book.left("rent", "2027-02-01"), 260_000);
}

#[test]
fn part_of_a_paycheck_in_a_bank_file_starts_on_thats_all() {
	let mut book = Book::new("2027-01-08");
	book.add("pay", &bill(about(240_000), monthly("2027-01-08")));
	let mut import = book.bank_file(&[("2027-01-08", 150_000, "payee")]);
	let offers = book.offers(&import);
	assert_eq!(offers[0].rest, ThatsAll);
	import.choices = vec![toward(&offers[0], ThatsAll)];
	book.import(&import).unwrap();
	assert_eq!(book.left("pay", "2027-01-31"), 0);
}

#[test]
fn a_bank_row_the_bills_rule_links_is_not_offered() {
	let mut book = rent();
	let import = book.bank_file(&[("2027-01-02", -150_000, "Payee")]);
	assert_eq!(book.offers(&import), []);
	book.import(&import).unwrap();
	assert_eq!(book.left("rent", "2027-01-31"), 0);
}

#[test]
fn a_bank_row_can_only_go_toward_a_date_the_review_offered() {
	let mut book = rent();
	let mut import = book.bank_file(&[("2027-01-01", -40_000, "Payee")]);
	let offer = BillOffer {
		date: day("2027-02-01"),
		..book.offers(&import).remove(0)
	};
	import.choices = vec![toward(&offer, StillDue)];
	assert!(book.import(&import).is_err());
}

#[test]
fn correcting_the_date_of_a_catch_up_changes_no_date_it_paid() {
	let mut book = cleaner();
	let id = book.pay("cleaner", -32_000, "2026-12-24", StillDue);
	for date in ["2026-12-23", "2026-12-09", "2027-01-06"] {
		book.act(|data, _, clock| {
			let mut draft = veritas_session::transactions::draft_of(data, &id)?;
			draft.date = day(date);
			veritas_session::transactions::edit(data, &id, &draft, None, clock)
		})
		.unwrap();
		assert_eq!(book.left("cleaner", "2026-12-24"), 0, "dated {date}");
	}
	book.set_amount(&id, -30_000);
	assert_eq!(
		book.waiting("cleaner", "2026-12-24"),
		dates(&[("2026-12-24", 2_000)])
	);
}

#[test]
fn a_date_missed_before_a_bills_last_one_stays_due_when_the_last_is_paid() {
	let ending = BillDate::Repeat(Repeat {
		start: day("2026-12-03"),
		interval: 1,
		frequency: Frequency::Weekly,
		patterns: Vec::new(),
		weekend: None,
		end: RepeatEnd::OnDate(day("2026-12-10")),
	});
	let mut book = Book::new("2026-12-12");
	book.add_since("2026-12-01", "cleaner", &bill(exact(-8_000), ending));
	book.give("cleaner", "2026-12-10", Some(9_000)).unwrap();
	let mut import = book.bank_file(&[("2026-12-10", -9_000, "ACH 7")]);
	let offers = book.offers(&import);
	assert_eq!(offers[0].date, day("2026-12-10"));
	import.choices = vec![toward(&offers[0], StillDue)];
	book.import(&import).unwrap();
	assert!(book.completed("cleaner"));
	assert_eq!(
		book.waiting("cleaner", "2026-12-31"),
		dates(&[("2026-12-03", 8_000)])
	);
	book.pay("cleaner", -8_000, "2026-12-12", StillDue);
	assert_eq!(book.left("cleaner", "2026-12-31"), 0);
}

#[test]
fn a_date_given_an_amount_on_a_bill_without_one_takes_money_out() {
	let mut book = Book::new("2026-12-10");
	book.add("cleaner", &bill(exact(-8_000), weekly("2026-12-10")));
	book.act(|data, _, _| {
		let id = &data.schedules[&ScheduleId::new("cleaner")].rule;
		let rule = data.rules[id].clone();
		let conditions: Vec<serde_json::Value> =
			serde_json::from_str::<Vec<serde_json::Value>>(&rule.conditions_json)
				.unwrap()
				.into_iter()
				.filter(|condition| condition["field"] != "amount")
				.collect();
		Ok(vec![veritas_domain::Row::Rule(veritas_domain::Rule {
			conditions_json: serde_json::to_string(&conditions).unwrap(),
			..rule
		})])
	})
	.unwrap();
	book.give("cleaner", "2026-12-10", Some(7_000)).unwrap();
	let row = book.post("cleaner", true).unwrap();
	assert_eq!(book.row(&row).amount, cents(-7_000));
}

fn made_in_actual(book: &mut Book, bill: &str, date: &str, amount: i64, next: &str) {
	book.found(|data| {
		let schedule = data.schedules[&ScheduleId::new(bill)].clone();
		vec![
			veritas_domain::Row::Transaction(veritas_domain::Transaction {
				id: veritas_domain::TransactionId::new(format!("actual-{date}")),
				account: veritas_domain::AccountId::new("checking"),
				date: day(date),
				amount: cents(amount),
				payee: Some(veritas_domain::PayeeId::new("payee")),
				category: None,
				notes: None,
				cleared: false,
				reconciled: false,
				split: veritas_domain::SplitRole::None,
				transfer: None,
				schedule: Some(schedule.id.clone()),
				starting_balance: false,
				sort_order: 0.0,
				imported_payee: None,
				tombstone: false,
				split_error: None,
			}),
			veritas_domain::Row::Schedule(veritas_domain::Schedule {
				next_date: Some(day(next)),
				..schedule
			}),
		]
	});
}

#[test]
fn a_date_with_its_own_amount_that_actual_paid_is_paid() {
	let mut book = Book::new("2027-01-20");
	book.add("rent", &bill(exact(-150_000), monthly("2027-02-01")));
	book.give("rent", "2027-02-01", Some(120_000)).unwrap();
	book.today = day("2027-02-20");
	made_in_actual(&mut book, "rent", "2027-02-01", -150_000, "2027-03-01");
	assert_eq!(book.left("rent", "2027-02-28"), 0);
	let linked = veritas_rules::LinkedRows::new(book.data());
	let export = veritas_rules::read_differently(book.data(), &linked, book.today);
	assert_eq!((export.part_paid, export.own_amounts), (0, 0));
}

#[test]
fn one_row_made_in_actual_pays_one_date_with_its_own_amount() {
	let mut book = Book::new("2026-12-01");
	book.add("cleaner", &bill(exact(-8_000), weekly("2026-12-03")));
	book.give("cleaner", "2026-12-03", Some(9_000)).unwrap();
	book.give("cleaner", "2026-12-10", Some(9_500)).unwrap();
	book.today = day("2026-12-12");
	made_in_actual(&mut book, "cleaner", "2026-12-04", -8_000, "2026-12-17");
	assert_eq!(
		book.waiting("cleaner", "2026-12-12"),
		dates(&[("2026-12-10", 9_500)])
	);
}

#[test]
fn a_paycheck_paid_in_two_parts_takes_its_deductions_once() {
	let mut book = Book::new("2027-01-08");
	let pay = bill(exact(240_000), monthly("2027-01-08"));
	book.add("pay", &pay);
	let lines = [book::line(None, "pay"), book::line(Some(-60_000), "bills")];
	book.act(|data, _, _| {
		let id = data.schedules[&ScheduleId::new("pay")].rule.clone();
		let rule = &data.rules[&id];
		let mut actions: Vec<serde_json::Value> = serde_json::from_str(&rule.actions_json).unwrap();
		for (at, (method, value, category)) in [
			("remainder", serde_json::Value::Null, "pay"),
			("fixed-amount", serde_json::json!(-60_000), "bills"),
		]
		.into_iter()
		.enumerate()
		{
			let options = serde_json::json!({"splitIndex": at + 1, "method": method});
			actions.push(serde_json::json!({
				"op": "set-split-amount", "value": value, "options": options,
			}));
			actions.push(serde_json::json!({
				"op": "set", "field": "category", "value": category, "type": "id",
				"options": {"splitIndex": at + 1},
			}));
		}
		Ok(vec![veritas_domain::Row::Rule(veritas_domain::Rule {
			actions_json: serde_json::to_string(&actions).unwrap(),
			..rule.clone()
		})])
	})
	.unwrap();
	let id = ScheduleId::new("pay");
	let read = veritas_rules::bill_lines(book.data(), &id).expect("the lines are read");
	assert_eq!(
		read.iter().map(|line| line.amount).collect::<Vec<_>>(),
		lines.iter().map(|line| line.amount).collect::<Vec<_>>()
	);
	let filed = |book: &Book, category: &str| -> i64 {
		let rows = book.data().transactions.values();
		rows.filter(|row| !row.tombstone)
			.filter(|row| {
				row.category
					.as_ref()
					.is_some_and(|id| id.as_str() == category)
			})
			.map(|row| row.amount.minor())
			.sum()
	};
	let first = book.pay("pay", 150_000, "2027-01-08", StillDue);
	assert_eq!(
		book.lines(&first),
		[("pay".to_owned(), 210_000), ("bills".to_owned(), 60_000)]
	);
	book.pay("pay", 90_000, "2027-01-08", StillDue);
	assert_eq!(
		(filed(&book, "pay"), filed(&book, "bills")),
		(300_000, -60_000)
	);
	assert_eq!(book.left("pay", "2027-01-31"), 0);

	book.today = day("2027-03-08");
	book.pay("pay", 480_000, "2027-03-08", StillDue);
	assert_eq!(
		(filed(&book, "pay"), filed(&book, "bills")),
		(900_000, -180_000)
	);
}

#[test]
fn nothing_or_the_wrong_direction_is_no_payment() {
	let mut book = rent();
	for amount in [0, 150_000] {
		assert!(
			book.try_pay("rent", amount, "2027-01-01", StillDue)
				.is_err()
		);
	}
	assert_eq!(book.left("rent", "2027-01-31"), 150_000);
	assert!(book.data().transactions.is_empty());
}

#[test]
fn two_bank_rows_never_pay_the_same_rest() {
	let mut book = rent();
	book.pay("rent", -90_000, "2027-01-01", StillDue);
	book.today = day("2027-01-15");
	let mut import = book.bank_file(&[
		("2027-01-14", -60_000, "ACH 0042"),
		("2027-01-14", -60_000, "ACH 0043"),
	]);
	let offers = book.offers(&import);
	assert_eq!(offers.len(), 2);
	import.choices = offers.iter().map(|offer| toward(offer, StillDue)).collect();
	let refused = book.import(&import).unwrap_err();
	assert!(refused.to_string().contains("changed"), "{refused}");
	assert_eq!(book.left("rent", "2027-01-31"), 60_000);
	import.choices.truncate(1);
	book.import(&import).unwrap();
	assert_eq!(book.left("rent", "2027-01-31"), 0);
}

#[test]
fn part_of_one_month_and_all_of_the_next_import_in_any_order() {
	let part = ("2027-01-01", -40_000, "Payee");
	let whole = ("2027-02-01", -150_000, "Payee");
	for rows in [[part, whole], [whole, part]] {
		let mut book = rent();
		book.today = day("2027-02-01");
		let mut import = book.bank_file(&rows);
		let offers = book.offers(&import);
		assert_eq!(offers.len(), 1);
		import.choices = vec![toward(&offers[0], StillDue)];
		book.import(&import).unwrap();
		assert_eq!(
			book.waiting("rent", "2027-02-01"),
			dates(&[("2027-02-01", 110_000)])
		);
		book.undo();

		let body: String = rows
			.map(|(date, amount, payee)| format!("{date},{payee},{}.00,Checking\n", amount / 100))
			.concat();
		let file = format!("Date,Payee,Amount,Account\n{body}");
		import_csv(&mut book, &file, &["checking"]);
		assert_eq!(
			book.waiting("rent", "2027-02-01"),
			dates(&[("2027-02-01", 110_000)])
		);
	}
}

#[test]
fn the_banks_copy_of_a_part_is_not_the_other_part() {
	let mut book = Book::new("2027-01-01");
	book.add("rent", &bill(exact(-120_000), monthly("2027-01-01")));
	book.pay("rent", -60_000, "2027-01-01", StillDue);
	book.today = day("2027-01-03");
	let import = book.bank_file(&[("2027-01-02", -60_000, "Payee")]);
	assert_eq!(book.offers(&import), []);
}

fn saving(amount: i64, date: veritas_rules::BillDate) -> veritas_rules::Bill {
	veritas_rules::Bill {
		payee: Some(veritas_domain::PayeeId::new("to-savings")),
		category: None,
		..bill(exact(-amount), date)
	}
}

fn part_saved() -> Book {
	let mut book = Book::new("2027-01-01");
	book.add("save", &saving(50_000, monthly("2027-01-01")));
	book.pay("save", -30_000, "2027-01-01", StillDue);
	book.today = day("2027-01-06");
	book
}

fn saved(book: &Book) -> Vec<i64> {
	book.data()
		.transactions
		.values()
		.filter(|row| !row.tombstone && row.account.as_str() == "savings")
		.map(|row| row.amount.minor())
		.collect()
}

#[test]
fn redating_a_transfer_that_paid_a_date_leaves_the_next_one_due() {
	let mut book = Book::new("2027-01-01");
	book.add("save", &saving(8_000, monthly("2027-01-01")));
	let paid = book.pay("save", -8_000, "2027-01-01", ThatsAll);
	book.run("2027-01-02");
	redate(&mut book, &paid, "2027-01-30");
	book.run("2027-02-05");
	assert_eq!(
		book.waiting("save", "2027-02-05"),
		dates(&[("2027-02-01", 8_000)])
	);

	let mut book = Book::new("2026-12-03");
	book.add("save", &saving(8_000, weekly("2026-12-03")));
	book.give("save", "2026-12-10", Some(9_000)).unwrap();
	let paid = book.pay("save", -8_000, "2026-12-03", ThatsAll);
	redate(&mut book, &paid, "2026-12-08");
	book.run("2026-12-11");
	assert_eq!(
		book.waiting("save", "2026-12-11"),
		dates(&[("2026-12-10", 9_000)]),
		"nor does it pay a date with its own amount"
	);
}

#[test]
fn a_next_date_moves_on_once_its_payment_is_dated_before_its_window() {
	let mut book = Book::new("2026-12-20");
	let posting = |date| Bill {
		posts_transaction: true,
		..bill(exact(-150_000), date)
	};
	book.add("rent", &posting(monthly("2027-02-01")));
	book.add(
		"twice",
		&posting(BillDate::Repeat(Repeat {
			start: day("2026-12-20"),
			interval: 1,
			frequency: Frequency::Monthly,
			patterns: Vec::new(),
			weekend: None,
			end: RepeatEnd::AfterOccurrences(2),
		})),
	);
	for today in ["2026-12-20", "2027-01-20", "2027-02-01"] {
		book.run(today);
	}
	assert_eq!(book.next("rent"), "2027-02-01");
	assert!(!book.completed("twice"));

	let rent = book.posted("rent", "2027-02-01").unwrap();
	redate(&mut book, &rent, "2027-01-31");
	assert_eq!(book.next("rent"), "2027-03-01");
	assert_eq!(book.waiting("rent", "2027-02-28"), []);
	book.undo();
	assert_eq!(book.next("rent"), "2027-02-01");

	let last = book.posted("twice", "2027-01-20").unwrap();
	redate(&mut book, &last, "2027-01-19");
	assert!(book.completed("twice"));
	assert_eq!(book.waiting("twice", "2027-02-28"), []);
}

#[test]
fn a_payment_redated_into_the_next_dates_window_drops_the_schedule() {
	let mut book = Book::new("2027-01-01");
	book.add("save", &saving(8_000, monthly("2027-01-01")));
	let paid = book.pay("save", -8_000, "2027-01-01", ThatsAll);
	let other = book.row(&paid).transfer.clone().unwrap();
	assert!(book.row(&other).schedule.is_some());
	redate(&mut book, &paid, "2027-01-31");
	assert_eq!(book.next("save"), "2027-02-01");
	for side in [&paid, &other] {
		assert_eq!(book.row(side).schedule, None);
	}
	assert_eq!(
		book.waiting("save", "2027-02-01"),
		dates(&[("2027-02-01", 8_000)])
	);
}

#[test]
fn letting_a_lowered_then_deleted_payment_go_takes_one_press() {
	let mut book = Book::new("2027-01-01");
	book.add("dues", &bill(exact(-5_000), monthly("2027-01-01")));
	let paid = book.pay("dues", -5_000, "2027-01-01", StillDue);
	book.set_amount(&paid, -2_000);
	book.delete(&paid);
	assert_eq!(
		book.waiting("dues", "2027-01-31"),
		dates(&[("2027-01-01", 5_000)])
	);
	book.skip("dues").unwrap();
	assert_eq!(book.waiting("dues", "2027-01-31"), []);
}

#[test]
fn two_bank_rows_close_one_date_short_together() {
	let rows = [
		("2027-01-01", -60_000, "Payee"),
		("2027-01-02", -30_000, "Payee"),
	];
	for answers in [
		[ThatsAll, ThatsAll],
		[ThatsAll, StillDue],
		[StillDue, ThatsAll],
	] {
		let mut book = Book::new("2027-01-02");
		book.add_since(
			"2027-01-01",
			"rent",
			&bill(exact(-100_000), monthly("2027-01-01")),
		);
		let mut import = book.bank_file(&rows);
		import.choices = book
			.offers(&import)
			.iter()
			.zip(answers)
			.map(|(offer, rest)| toward(offer, rest))
			.collect();
		assert_eq!(import.choices.len(), 2);
		book.import(&import).unwrap();
		assert_eq!(book.waiting("rent", "2027-01-31"), []);
		assert_eq!(book.paid_in("2027-01"), 90_000);
		assert_eq!(
			book.waiting("rent", "2027-02-01"),
			dates(&[("2027-02-01", 100_000)])
		);
	}
}

/// Both sides of a transfer take the date, as an edit gives it.
fn redate(book: &mut Book, id: &veritas_domain::TransactionId, date: &str) {
	book.act(|data, _, _| {
		let rows = data.transactions.values();
		Ok(rows
			.filter(|row| row.id == *id || row.transfer.as_ref() == Some(id))
			.map(|row| {
				Row::Transaction(Transaction {
					date: day(date),
					..row.clone()
				})
			})
			.collect())
	})
	.unwrap();
}

#[test]
fn a_bank_row_is_never_put_into_a_closed_account() {
	let mut book = part_saved();
	let import = book.bank_file(&[("2027-01-05", -20_000, "XFER TO SAV")]);
	assert_eq!(book.offers(&import).len(), 1);
	book.act(|data, _, _| {
		let savings = veritas_domain::AccountId::new("savings");
		Ok(vec![Row::Account(veritas_domain::Account {
			closed: true,
			..data.accounts[&savings].clone()
		})])
	})
	.unwrap();
	assert_eq!(book.offers(&import), []);
}

#[test]
fn savings_own_file_and_checkings_make_one_move() {
	let mut book = part_saved();
	let mut theirs = book.bank_file(&[("2027-01-05", 20_000, "FROM CHK")]);
	theirs.account = veritas_domain::AccountId::new("savings");
	theirs.file_name = "savings.ofx".to_owned();
	book.bus.perform(&theirs).unwrap();
	let mut import = book.bank_file(&[("2027-01-06", -20_000, "XFER TO SAV")]);
	let offers = book.offers(&import);
	import.choices = vec![toward(&offers[0], StillDue)];
	book.import(&import).unwrap();
	assert_eq!(
		saved(&book).iter().sum::<i64>(),
		50_000,
		"{:?}",
		saved(&book)
	);
	assert_eq!(book.left("save", "2027-01-31"), 0);
	let rows = &book.data().transactions;
	let ours = rows
		.values()
		.find(|row| row.amount == cents(-20_000))
		.unwrap();
	let far = &rows[ours.transfer.as_ref().unwrap()];
	assert_eq!(far.transfer.as_ref(), Some(&ours.id));
	assert_eq!(far.imported_payee.as_deref(), Some("FROM CHK"));
}

fn import_csv(book: &mut Book, file: &str, accounts: &[&str]) {
	let (mut import, offers) = book.csv_file(file, accounts);
	assert_eq!(offers.len(), 1);
	import.choices = vec![toward(&offers[0], StillDue)];
	book.import(&import).unwrap();
}

#[test]
fn one_file_with_both_sides_makes_one_move_in_either_order() {
	let ours = "2027-01-05,XFER TO SAV,-200.00,Checking\n";
	let theirs = "2027-01-05,FROM CHK,200.00,Savings\n";
	for (first, second) in [(ours, theirs), (theirs, ours)] {
		let mut book = part_saved();
		let file = format!("Date,Payee,Amount,Account\n{first}{second}");
		let accounts = if first == ours {
			["checking", "savings"]
		} else {
			["savings", "checking"]
		};
		import_csv(&mut book, &file, &accounts);
		assert_eq!(saved(&book).iter().sum::<i64>(), 50_000, "{first}");
		assert_eq!(book.left("save", "2027-01-31"), 0);
		book.undo();
		assert_eq!(saved(&book).iter().sum::<i64>(), 30_000);
	}
}

#[test]
fn a_bank_row_for_the_last_line_of_a_bill_keeps_its_own_payee() {
	let mut book = Book::new("2027-01-01");
	let club = veritas_rules::Bill {
		payee: None,
		..bill(exact(-3_000), monthly("2027-01-01"))
	};
	book.add_lines(
		"club",
		&club,
		&[line(Some(1_200), "bills"), line(None, "dues")],
	);
	book.pay("club", -1_200, "2027-01-01", StillDue);
	book.today = day("2027-01-06");
	let mut import = book.bank_file(&[("2027-01-05", -1_800, "CLUB AT THE BANK")]);
	let offers = book.offers(&import);
	import.choices = vec![toward(&offers[0], StillDue)];
	book.import(&import).unwrap();
	let data = book.data();
	let mut rows = data.transactions.values();
	let row = rows.find(|row| row.amount == cents(-1_800)).unwrap();
	assert_eq!(row.category, Some(CategoryId::new("dues")));
	let payee = &data.payees[row.payee.as_ref().unwrap()];
	assert_eq!(payee.name.to_uppercase(), "CLUB AT THE BANK");
}

#[test]
fn a_deposit_that_paid_something_else_is_not_the_other_side() {
	let mut book = part_saved();
	let pay = veritas_rules::Bill {
		account: Some(veritas_domain::AccountId::new("savings")),
		..bill(exact(20_000), monthly("2027-01-05"))
	};
	book.add("pay", &pay);
	let wages = book.pay("pay", 20_000, "2027-01-05", ThatsAll);
	let before = book.row(&wages).clone();
	let mut import = book.bank_file(&[("2027-01-05", -20_000, "XFER TO SAV")]);
	let offers = book.offers(&import);
	import.choices = vec![toward(&offers[0], StillDue)];
	book.import(&import).unwrap();
	assert_eq!(*book.row(&wages), before);
	assert_eq!(saved(&book).iter().sum::<i64>(), 70_000);
}

#[test]
fn a_bank_row_for_a_savings_bill_moves_the_money() {
	let mut book = part_saved();
	let mut import = book.bank_file(&[("2027-01-05", -20_000, "XFER TO SAV")]);
	let offers = book.offers(&import);
	import.choices = vec![toward(&offers[0], StillDue)];
	book.import(&import).unwrap();
	assert_eq!(saved(&book).iter().sum::<i64>(), 50_000);
	assert_eq!(book.left("save", "2027-01-31"), 0);
	let row = book.data().transactions.values();
	let mut row = row.filter(|row| row.amount == cents(-20_000));
	assert_eq!(
		row.next().unwrap().imported_payee.as_deref(),
		Some("XFER TO SAV")
	);
}

#[test]
fn a_bank_row_with_a_mistyped_year_is_still_reviewed() {
	let book = rent();
	let import = book.bank_file(&[
		("9999-12-31", -40_000, "Payee"),
		("2027-01-01", -40_000, "Payee"),
	]);
	let offers = book.offers(&import);
	assert!(offers.iter().any(|offer| offer.row == 1));
}

#[test]
fn a_second_bank_row_still_counts_when_the_first_is_near_enough() {
	let mut book = Book::new("2027-01-10");
	book.add("power", &bill(about(-12_000), monthly("2027-01-10")));
	let mut import = book.bank_file(&[
		("2027-01-10", -8_000, "Payee"),
		("2027-01-10", -3_200, "Payee"),
		("2027-01-10", -700, "Payee"),
	]);
	let offers = book.offers(&import);
	assert_eq!(offers.len(), 3);
	import.choices = offers.iter().map(|offer| toward(offer, StillDue)).collect();
	book.import(&import).unwrap();
	assert_eq!(book.paid_in("2027-01"), 11_900);
	assert_eq!(book.waiting("power", "2027-01-31"), []);
}

#[test]
fn money_coming_back_never_pays_a_bill() {
	let mut book = rent();
	let paid = book.pay("rent", -150_000, "2027-01-01", StillDue);
	assert_eq!(book.waiting("rent", "2027-01-31"), []);
	book.set_amount(&paid, 150_000);
	assert_eq!(
		book.waiting("rent", "2027-01-31"),
		dates(&[("2027-01-01", 150_000)])
	);
}

#[test]
fn every_catch_up_after_a_part_lowers_what_is_left_by_all_of_it() {
	for (part, second_left, third_left) in [
		(90_000, 210_000, 60_000),
		(149_999, 150_001, 1),
		(1, 299_999, 149_999),
	] {
		let mut book = rent();
		book.pay("rent", -part, "2027-01-01", StillDue);
		book.today = day("2027-03-05");
		book.pay("rent", -150_000, "2027-03-05", StillDue);
		assert_eq!(book.left("rent", "2027-03-05"), second_left, "{part}");
		book.pay("rent", -150_000, "2027-03-05", StillDue);
		assert_eq!(
			book.waiting("rent", "2027-03-05"),
			dates(&[("2027-03-01", third_left)]),
			"{part}"
		);
	}
}

#[test]
fn a_part_is_counted_before_a_catch_up_whatever_their_ids() {
	let mut book = rent();
	let part = book.pay("rent", -30_000, "2027-01-01", StillDue);
	book.today = day("2027-02-01");
	let catch_up = book.pay("rent", -200_000, "2027-02-01", StillDue);
	for (first, second) in [("a", "z"), ("z", "a")] {
		let mut data = book.data().clone();
		for (old, new) in [(&part, first), (&catch_up, second)] {
			let new = TransactionId::new(new);
			let mut row = data.transactions.remove(old).unwrap();
			let mut payment = data.bill_payments.remove(old).unwrap();
			row.id = new.clone();
			payment.transaction = new.clone();
			data.transactions.insert(new.clone(), row);
			data.bill_payments.insert(new, payment);
		}
		let renamed = Book::with("2027-02-01", |seeded| *seeded = data);
		assert_eq!(
			renamed.waiting("rent", "2027-02-01"),
			dates(&[("2027-02-01", 70_000)]),
			"{first} then {second}"
		);
	}
}

#[test]
fn a_late_payment_that_looks_like_the_next_ones_moves_the_bill_on() {
	let mut book = rent();
	book.today = day("2027-01-31");
	let paid = book.pay("rent", -150_000, "2027-01-31", ThatsAll);
	assert_eq!(book.row(&paid).schedule, None);
	assert_eq!(book.next("rent"), "2027-02-01");
	assert_eq!(
		book.waiting("rent", "2027-02-01"),
		dates(&[("2027-02-01", 150_000)])
	);
}

/// A transfer to savings that posts itself, saved Dec 1. Savings then shuts
/// and, on Dec 24, the bill moves to new savings.
fn moved_off_shut_savings(date: BillDate, is_deleted: bool) -> (Book, Bill) {
	let mut book = Book::with("2026-12-24", |data| {
		let mut account = data.accounts[&AccountId::new("savings")].clone();
		account.id = AccountId::new("new-savings");
		let mut payee = data.payees[&PayeeId::new("to-savings")].clone();
		payee.id = PayeeId::new("to-new-savings");
		payee.transfer_account = Some(account.id.clone());
		data.payee_mapping
			.insert(payee.id.clone(), payee.id.clone());
		data.payees.insert(payee.id.clone(), payee);
		data.accounts.insert(account.id.clone(), account);
	});
	let moving = Bill {
		payee: Some(PayeeId::new("to-savings")),
		category: None,
		posts_transaction: true,
		..bill(exact(-30_000), date)
	};
	book.add_since("2026-10-01", "move", &moving);
	book.found(|data| {
		let mut savings = data.accounts[&AccountId::new("savings")].clone();
		savings.closed = !is_deleted;
		savings.tombstone = is_deleted;
		vec![Row::Account(savings)]
	});
	let changed = Bill {
		payee: Some(PayeeId::new("to-new-savings")),
		..moving
	};
	(book, changed)
}

fn save_move(book: &mut Book, changed: &Bill) {
	book.act(|data, today, _| {
		veritas_session::bills::edit_bill(data, &ScheduleId::new("move"), changed, today)
	})
	.unwrap();
}

fn posts_itself(book: &Book) -> bool {
	book.data().schedules[&ScheduleId::new("move")].posts_transaction
}

/// Each row in `account` as its date and amount.
fn rows_in(book: &Book, account: &str) -> Vec<(String, i64)> {
	let mut rows: Vec<_> = book
		.data()
		.transactions
		.values()
		.filter(|row| !row.tombstone && row.account.as_str() == account && !row.starting_balance)
		.map(|row| (row.date.to_string(), row.amount.minor()))
		.collect();
	rows.sort();
	rows
}

// BL-6 rule 11, "Fixing it".
#[test]
fn an_overdue_one_time_transfer_waits_once_its_shut_account_is_replaced() {
	for is_deleted in [false, true] {
		let once = BillDate::Once(day("2026-12-10"));
		let (mut book, changed) = moved_off_shut_savings(once, is_deleted);
		save_move(&mut book, &changed);
		assert_eq!(book.next("move"), "2026-12-10");
		assert!(!posts_itself(&book));
		book.run("2026-12-24");
		assert_eq!(rows_in(&book, "checking"), []);
		assert_eq!(book.left("move", "2026-12-31"), 30_000);

		book.undo();
		assert!(posts_itself(&book), "one undo step");
		save_move(&mut book, &changed);
		book.pay("move", -30_000, "2026-12-24", ThatsAll);
		assert_eq!(
			rows_in(&book, "checking"),
			dates(&[("2026-12-24", -30_000)])
		);
		assert_eq!(
			rows_in(&book, "new-savings"),
			dates(&[("2026-12-24", 30_000)])
		);
		assert_eq!(book.left("move", "2026-12-31"), 0);
	}
}

/// A bill or a paycheck that posts itself from checking, which then shuts.
/// Saving it on savings stands for the edit on Dec 24.
fn moved_off_shut_checking(amount: i64, date: BillDate, is_deleted: bool) -> (Book, Bill) {
	let mut book = Book::new("2026-12-24");
	let own = Bill {
		posts_transaction: true,
		..bill(exact(amount), date)
	};
	book.add_since("2026-10-01", "move", &own);
	book.found(|data| {
		let mut checking = data.accounts[&AccountId::new("checking")].clone();
		checking.closed = !is_deleted;
		checking.tombstone = is_deleted;
		vec![Row::Account(checking)]
	});
	let changed = Bill {
		account: Some(AccountId::new("savings")),
		..own
	};
	(book, changed)
}

/// What the forecast holds as due now, and savings today and at the month's end.
fn due_now(book: &Book) -> (Vec<(String, i64)>, i64, i64) {
	let forecaster = Forecaster::new(book.data()).unwrap();
	let through = Forecaster::horizon_end(book.today).unwrap();
	let known = forecaster
		.scheduled_flows(book.today, through)
		.unwrap()
		.flows;
	let projection = forecaster.project(book.today, &known, None).unwrap();
	let savings = |held: &std::collections::BTreeMap<AccountId, veritas_domain::Money>| {
		held.get(&AccountId::new("savings"))
			.map_or(0, |held| held.minor())
	};
	let overdue = projection.overdue.iter();
	(
		overdue
			.map(|flow| (flow.date.to_string(), flow.amount.minor()))
			.collect(),
		savings(&projection.balances_today),
		savings(&projection.months[0].balances),
	)
}

#[test]
fn an_overdue_one_time_bill_waits_once_its_own_shut_account_is_replaced() {
	for (amount, is_deleted) in [(-30_000, false), (-30_000, true), (30_000, false)] {
		let once = BillDate::Once(day("2026-12-10"));
		let (mut book, changed) = moved_off_shut_checking(amount, once, is_deleted);
		save_move(&mut book, &changed);
		assert_eq!(book.next("move"), "2026-12-10");
		assert!(!posts_itself(&book));
		book.run("2026-12-24");
		assert_eq!(rows_in(&book, "savings"), []);
		assert_eq!(
			book.waiting("move", "2026-12-31"),
			dates(&[("2026-12-10", 30_000)])
		);
		let waiting = dates(&[("2026-12-10", amount)]);
		assert_eq!(due_now(&book), (waiting, 0, amount), "forecast as due now");

		book.undo();
		assert!(posts_itself(&book), "one undo step");
		save_move(&mut book, &changed);
		book.pay("move", amount, "2026-12-24", ThatsAll);
		let once_only = dates(&[("2026-12-24", amount)]);
		assert_eq!(rows_in(&book, "savings"), once_only);
		assert_eq!(due_now(&book), (vec![], amount, amount), "counted once");
		book.run("2026-12-24");
		assert_eq!(rows_in(&book, "savings"), once_only, "Mark Paid posts once");
		assert_eq!(rows_in(&book, "checking"), []);
		assert_eq!(book.waiting("move", "2026-12-31"), []);
	}
}

#[test]
fn a_bill_moved_between_open_accounts_still_posts_its_past_date() {
	let once = BillDate::Once(day("2026-12-10"));
	let (mut book, changed) = moved_off_shut_checking(-30_000, once, false);
	book.found(|data| {
		let mut checking = data.accounts[&AccountId::new("checking")].clone();
		checking.closed = false;
		vec![Row::Account(checking)]
	});
	save_move(&mut book, &changed);
	assert!(posts_itself(&book));
	book.run("2026-12-24");
	assert_eq!(rows_in(&book, "savings"), dates(&[("2026-12-10", -30_000)]));
}

#[test]
fn turning_auto_post_back_on_later_posts_the_waiting_date() {
	let once = BillDate::Once(day("2026-12-10"));
	let (mut book, changed) = moved_off_shut_savings(once, false);
	save_move(&mut book, &changed);
	save_move(&mut book, &changed);
	assert!(posts_itself(&book));
	book.run("2026-12-24");
	assert_eq!(
		rows_in(&book, "checking"),
		dates(&[("2026-12-10", -30_000)])
	);
}

#[test]
fn a_transfer_dated_today_still_posts_once_its_shut_account_is_replaced() {
	let once = BillDate::Once(day("2026-12-24"));
	let (mut book, changed) = moved_off_shut_savings(once, false);
	save_move(&mut book, &changed);
	assert!(posts_itself(&book));
	book.run("2026-12-24");
	assert_eq!(
		rows_in(&book, "checking"),
		dates(&[("2026-12-24", -30_000)])
	);
	assert_eq!(
		rows_in(&book, "new-savings"),
		dates(&[("2026-12-24", 30_000)])
	);
}

#[test]
fn a_repeat_goes_on_posting_from_its_next_date_once_its_shut_account_is_replaced() {
	let (mut book, changed) = moved_off_shut_savings(monthly("2026-10-28"), false);
	save_move(&mut book, &changed);
	assert_eq!(book.next("move"), "2026-12-28");
	assert!(posts_itself(&book));
	book.run("2026-12-24");
	assert_eq!(rows_in(&book, "checking"), []);
	book.run("2026-12-28");
	assert_eq!(
		rows_in(&book, "checking"),
		dates(&[("2026-12-28", -30_000)])
	);
}

#[test]
fn a_repeat_with_no_date_left_waits_once_its_shut_account_is_replaced() {
	let BillDate::Repeat(repeat) = monthly("2026-10-10") else {
		panic!("a repeat");
	};
	let ended = BillDate::Repeat(Repeat {
		end: RepeatEnd::OnDate(day("2026-12-10")),
		..repeat
	});
	let (mut book, changed) = moved_off_shut_savings(ended, false);
	assert_eq!(book.left("move", "2026-12-31"), 90_000);
	save_move(&mut book, &changed);
	assert_eq!(book.next("move"), "2026-12-10");
	assert!(!posts_itself(&book));
	book.run("2026-12-24");
	assert_eq!(rows_in(&book, "checking"), []);
	assert_eq!(book.left("move", "2026-12-31"), 30_000);
}
