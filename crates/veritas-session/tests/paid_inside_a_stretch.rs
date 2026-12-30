//! docs/finance/interest.md INT-4.1h: a payment with interest in it while a
//! loan's interest is being added to its balance, and one that pays it off.

#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

#[path = "support/book.rs"]
#[allow(dead_code, reason = "each test file uses its own part of the harness")]
mod book;
#[path = "support/debt.rs"]
#[allow(dead_code, reason = "each test file uses its own part of the harness")]
mod debt;
#[path = "support/random.rs"]
mod random;
mod support;

use book::{Book, cents, day};
use debt::*;
use proptest::prelude::{Just, Strategy, any, prop_oneof};
use proptest::{collection, option};
use veritas_domain::{AccountLabel, CivilDate, Row, Transaction, UnpaidFigureId};
use veritas_rules::{InterestBook, LinkedRows, Revised, RuleBook};
use veritas_session::interest;
use veritas_session::loans::{self, PaymentDraft};
use veritas_session::transactions;

fn on(date: &str, amount: i64) -> (String, i64) {
	(date.to_owned(), -amount)
}

/// The row of a period, as a magnitude.
fn row(book: &Book, end: &str) -> Option<i64> {
	let period = book.data().interest_periods.get(&(loan(), day(end)))?;
	Some(-book.data().interest_row(period)?.amount.minor())
}

fn pays(book: &mut Book, date: &str, principal: i64, interest: i64) {
	pay(book, date, principal + interest, interest);
}

/// The base case with its 940 entry, before December is added.
fn with_entry() -> Book {
	let mut book = partly_paid("2026-12-20");
	says_unpaid(&mut book, 9_000);
	assert_eq!(
		(typed(&book), owed(&book)),
		(vec![on("2026-12-16", 940)], 1_205_647)
	);
	book
}

/// November waiting, on a loan not paid since.
fn november_waits(today: &str) -> Book {
	let mut book = unpaid_since_november(today);
	book.undo();
	assert_eq!(
		(waiting(&book)[0].clone(), owed(&book)),
		(on("2026-11-30", 6_707), 1_200_000)
	);
	book
}

fn adds_first(book: &mut Book) {
	let (end, unpaid) = first_waiting(book).unwrap();
	book.act(|data, today, now| {
		let key = interest::EntryKey {
			end,
			unpaid: unpaid.as_ref(),
		};
		Ok(interest::add(data, &loan(), key, today, now)?.rows)
	})
	.unwrap();
}

fn first_waiting(book: &Book) -> Option<(CivilDate, Option<UnpaidFigureId>)> {
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let waiting = interest.waiting(&loan()).unwrap().into_iter();
	waiting.map(|entry| (entry.end, entry.unpaid)).next()
}

fn use_first(book: &mut Book) {
	use_one(book, 0);
}

fn use_one(book: &mut Book, at: usize) {
	let found = offered(book, at);
	book.act(|data, today, _| interest::use_new(data, &loan(), key_of(&found), today))
		.unwrap();
}

fn keep_one(book: &mut Book, at: usize) {
	let found = offered(book, at);
	book.act(|data, today, _| interest::keep(data, &loan(), key_of(&found), today))
		.unwrap();
}

fn offered(book: &Book, at: usize) -> Revised {
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	interest.revised(&loan()).unwrap().remove(at)
}

fn key_of(found: &Revised) -> interest::EntryKey<'_> {
	interest::EntryKey {
		end: found.end,
		unpaid: found.unpaid(),
	}
}

fn keeps_all(book: &mut Book) -> usize {
	let mut taken = 0;
	while !offers(book).is_empty() {
		keep_one(book, 0);
		taken += 1;
		assert!(taken < 10);
	}
	taken
}

fn uses_each(book: &mut Book) -> usize {
	let mut taken = 0;
	while !offers(book).is_empty() {
		use_first(book);
		taken += 1;
		assert!(taken < 200);
	}
	taken
}

fn uses_all(book: &mut Book) {
	for _ in 0..100 {
		if offers(book).is_empty() {
			return;
		}
		use_first(book);
	}
	panic!("still offered: {:?}", offers(book));
}

/// The first table of 6.2.
#[test]
fn a_payment_beside_a_typed_entry() {
	for (principal, interest, warned, december, balance, shown) in [
		(1_205_647, 4_248, None, None, 0, 0),
		(1_205_647, 4_247, None, None, 0, 0),
		(0, 1_000, None, Some(5_930), 1_211_577, 8_895),
		(
			0,
			6_000,
			Some((1_752, 4_248)),
			Some(2_683),
			1_208_330,
			5_647,
		),
		(1_752, 4_248, None, Some(2_683), 1_206_578, 3_895),
	] {
		let case = format!("{principal} and {interest}");
		let mut book = with_entry();
		let date = "2026-12-20";
		assert_eq!(twice(&book, date, principal, interest), warned, "{case}");
		pays(&mut book, date, principal, interest);
		assert_eq!(says(&book), shown, "{case}");
		run(&mut book, "2027-01-01");
		assert_eq!(row(&book, "2026-12-31"), december, "{case}");
		assert_eq!((owed(&book), says(&book)), (balance, shown), "{case}");
		assert_eq!(offers(&book), [], "{case}");
	}

	let mut late = with_entry();
	run(&mut late, "2027-01-05");
	pays(&mut late, "2026-12-20", 1_205_647, 4_248);
	assert_eq!(offers(&late), [("2026-12-31".to_owned(), 0)]);
}

#[test]
fn interest_beyond_what_had_built_pays_no_later_day() {
	let mut book = with_entry();
	pays(&mut book, "2026-12-10", 0, 3_000);
	pays(&mut book, "2026-12-20", 0, 1_000);
	run(&mut book, "2027-01-01");
	assert_eq!(row(&book, "2026-12-31"), Some(3_918));
}

/// 4248 is what nineteen days of December come to, whether or not its row is in
/// the books.
#[test]
fn days_built_before_a_payment_are_shown_alike_before_and_after_the_row() {
	let mut book = unpaid_since_november("2026-12-20");
	pays(&mut book, "2026-12-16", 2_000, 0);
	pays(&mut book, "2026-12-20", 4_707, 0);
	assert_eq!(owed(&book), 1_200_000);
	assert_eq!(says(&book), 4_248);
	run(&mut book, "2027-01-02");
	assert_eq!(says(&book), 4_248);
}

/// A payment entered after its row was added is no more counted twice than one
/// entered before.
#[test]
fn a_payment_entered_late_is_not_said_to_count_twice() {
	for run_first in [false, true] {
		let mut book = with_entry();
		if run_first {
			run(&mut book, "2027-01-05");
		}
		assert_eq!(twice(&book, "2026-12-20", 0, 1_000), None);
		assert_eq!(twice(&book, "2026-12-20", 0, 6_000), Some((1_752, 4_248)));
	}
}

#[test]
fn a_payment_beside_an_entry_that_waits() {
	let mut book = november_waits("2026-12-20");
	pays(&mut book, "2026-12-20", 0, 1_000);
	assert_eq!(may_be_paid(&book), [("2026-11-30".to_owned(), 6_707, None)]);
	run(&mut book, "2027-01-01");
	adds_first(&mut book);
	while first_waiting(&book).is_some() {
		adds_first(&mut book);
	}
	run(&mut book, "2027-01-02");
	let added: i64 = added(&book).iter().map(|row| -row.1).sum();
	assert_eq!(added + 1_000, 13_637);

	// Added first, so the payment pays it again.
	let mut book = november_waits("2026-12-20");
	adds_first(&mut book);
	let warned = twice(&book, "2026-12-20", 1_200_000, 10_955);
	assert_eq!(warned, Some((6_707, 4_248)));
	pays(&mut book, "2026-12-20", 1_206_707, 4_248);
	assert_eq!(owed(&book), 0);
}

#[test]
fn a_payoff_leaves_what_its_principal_paid_waiting() {
	for (principal, waits) in [(1_206_707, 6_707), (1_203_000, 3_000)] {
		let mut book = november_waits("2026-12-20");
		pays(&mut book, "2026-12-20", principal, 4_248);
		assert_eq!(waiting(&book), [on("2026-11-30", waits)], "{principal}");
		adds_first(&mut book);
		assert_eq!((owed(&book), offers(&book)), (0, vec![]), "{principal}");
		run(&mut book, "2027-01-02");
		assert_eq!(added(&book), [on("2026-11-30", waits)], "{principal}");
		if waits == 3_000 {
			drop_payment(&mut book, "2026-12-20");
			assert_eq!(offers(&book)[0], ("2026-11-30".to_owned(), -6_707));
		}
	}
}

#[test]
fn a_monthly_payment_pays_the_month_under_way() {
	let mut book = unpaid_monthly("2026-12-20");
	pays(&mut book, "2026-12-20", 0, 1_000);
	assert_eq!(says(&book), 0);
	run(&mut book, "2027-01-02");
	assert_eq!(row(&book, "2027-01-01"), Some(5_800));

	let mut book = unpaid_monthly("2027-01-01");
	pays(&mut book, "2027-01-01", 0, 6_800);
	run(&mut book, "2027-01-02");
	assert_eq!(added(&book), []);

	let mut book = unpaid_monthly("2026-12-20");
	pays(&mut book, "2026-12-20", 1_200_000, 4_168);
	run(&mut book, "2027-02-02");
	assert_eq!((owed(&book), added(&book)), (0, vec![]));
}

/// The monthly table of rows the person answered.
mod monthly_rows_that_stay {
	use super::*;

	fn next(book: &mut Book, ends: &[&str]) {
		for (today, end) in [("2027-02-02", "2027-02-01"), ("2027-03-02", "2027-03-01")] {
			run(book, today);
			assert_eq!(
				row(book, end),
				ends.contains(&end).then_some(6_800),
				"{end}"
			);
		}
	}

	#[test]
	fn one_net_of_a_payment_leaves_every_later_month_alone() {
		for keeps in [false, true] {
			let mut book = unpaid_monthly("2026-12-20");
			pays(&mut book, "2026-12-20", 0, 1_000);
			run(&mut book, "2027-01-02");
			if keeps {
				drop_payment(&mut book, "2026-12-20");
				self::keeps(&mut book, "2027-01-01");
				book.undo();
				book.undo();
				retype(&mut book, "2027-01-01", 5_800);
				retype(&mut book, "2027-01-01", 5_801);
				retype(&mut book, "2027-01-01", 5_800);
			} else {
				clear(&mut book, "2027-01-01");
			}
			drop_payment(&mut book, "2026-12-20");
			assert_eq!(twice(&book, "2026-12-20", 0, 1_000), None, "entered again");
			pays(&mut book, "2026-12-20", 0, 1_000);
			next(&mut book, &["2027-02-01", "2027-03-01"]);
			assert_eq!(row(&book, "2027-01-01"), Some(5_800));
		}
	}

	#[test]
	fn a_whole_one_leaves_a_payment_nothing_to_pay() {
		let mut book = unpaid_monthly("2027-01-02");
		clear(&mut book, "2027-01-01");
		assert_eq!(twice(&book, "2026-12-20", 0, 1_000), Some((1_000, 0)));
		assert_eq!(twice(&book, "2027-01-01", 0, 6_800), Some((6_800, 0)));
		pays(&mut book, "2026-12-20", 0, 1_000);
		next(&mut book, &["2027-02-01", "2027-03-01"]);
	}

	fn ended() -> Book {
		let mut book = unpaid_monthly("2026-12-20");
		let until = stretch("2026-12-02", Some("2026-12-25"));
		set_span(&mut book, Some("2026-12-02"), Some(until)).unwrap();
		run(&mut book, "2026-12-26");
		assert_eq!(row(&book, "2026-12-25"), Some(5_484));
		book
	}

	/// What a payment on the due date would still pay.
	fn still_due(book: &Book) -> i64 {
		unpaid(&Book::with("2027-01-01", |data| {
			data.clone_from(book.data())
		}))
	}

	#[test]
	fn a_stretch_that_ends_inside_the_month_leaves_the_rest_due() {
		assert_eq!(still_due(&ended()), 1_316);

		let mut book = unpaid_monthly("2026-12-20");
		pays(&mut book, "2026-12-20", 0, 1_000);
		let until = stretch("2026-12-02", Some("2026-12-25"));
		set_span(&mut book, Some("2026-12-02"), Some(until)).unwrap();
		run(&mut book, "2026-12-26");
		assert_eq!(
			(row(&book, "2026-12-25"), still_due(&book)),
			(Some(4_484), 1_316)
		);
		clear(&mut book, "2026-12-25");
		assert_eq!((offers(&book), still_due(&book)), (vec![], 1_316));

		let mut book = ended();
		clear(&mut book, "2026-12-25");
		assert_eq!(twice(&book, "2026-12-20", 0, 1_000), None);
		assert_eq!(twice(&book, "2026-12-20", 0, 2_000), Some((684, 1_316)));
		let mut more = Book::with("2026-12-26", |data| data.clone_from(book.data()));
		pays(&mut book, "2026-12-20", 0, 1_000);
		assert_eq!(still_due(&book), 316);
		pays(&mut more, "2026-12-20", 0, 2_000);
		assert_eq!(still_due(&more), 0);
	}
}

/// The daily list.
mod daily_rows_that_stay {
	use super::*;

	#[test]
	fn a_cleared_one_leaves_a_payment_nothing_to_pay() {
		let mut book = partly_paid("2027-01-05");
		assert_eq!(owed(&book), 1_211_637);
		clear(&mut book, "2026-12-31");
		assert_eq!(twice(&book, "2026-12-20", 0, 1_000), Some((1_000, 0)));
	}

	#[test]
	fn a_lower_one_has_the_payment_in_it() {
		let mut book = partly_paid("2027-01-05");
		retype(&mut book, "2026-12-31", 5_000);
		assert_eq!(twice(&book, "2026-12-20", 0, 1_000), None);
		pays(&mut book, "2026-12-20", 0, 1_000);
		run(&mut book, "2027-02-01");
		assert_eq!(
			(row(&book, "2027-01-31"), offers(&book)),
			(Some(6_930), vec![])
		);
	}

	#[test]
	fn one_lowered_by_principal_has_no_interest_in_it() {
		let mut book = unpaid_since_november("2026-12-20");
		pays(&mut book, "2026-12-10", 606_707, 0);
		run(&mut book, "2027-01-05");
		assert_eq!(row(&book, "2026-12-31"), Some(4_471));
		clear(&mut book, "2026-12-31");
		assert_eq!(twice(&book, "2026-12-20", 0, 1_000), Some((1_000, 0)));
	}

	#[test]
	fn a_payoff_beside_a_cleared_one_leaves_its_row() {
		let mut book = partly_paid("2027-01-05");
		clear(&mut book, "2026-12-31");
		let warned = twice(&book, "2026-12-20", 1_204_707, 4_248);
		assert_eq!(warned, Some((4_248, 0)));
		pays(&mut book, "2026-12-20", 1_208_955, 0);
		assert_eq!(owed(&book), 2_682);
	}

	/// Its row holds December 11 to 31, and an earlier last payment leaves the
	/// ten days before in no row.
	#[test]
	fn days_beside_a_cleared_one_are_still_paid() {
		let mut book = owing("2026-12-11", AccountLabel::AutoLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.last_payment = Some(day("2026-12-11"));
			details.paying = not_since("2026-12-11");
		});
		run(&mut book, "2027-01-05");
		assert_eq!(row(&book, "2026-12-31"), Some(4_695));
		clear(&mut book, "2026-12-31");
		save_with_due(&mut book, |details| {
			details.last_payment = Some(day("2026-12-01"));
		});
		assert_eq!(row(&book, "2026-12-31"), Some(4_695));
		assert_eq!(twice(&book, "2026-12-20", 0, 1_000), None);
		pays(&mut book, "2026-12-20", 0, 1_000);
		run(&mut book, "2027-02-01");
		assert_eq!(row(&book, "2027-01-31"), Some(8_166));
	}
}

mod payoffs {
	use super::*;

	/// Balance 1211637 with December's 6930 in it.
	fn whole() -> Book {
		let book = partly_paid("2027-01-05");
		assert_eq!(owed(&book), 1_211_637);
		book
	}

	#[test]
	fn a_row_its_principal_paid_stays() {
		for (date, interest) in [
			("2026-12-31", 1),
			("2026-12-31", 0),
			("2026-12-20", 0),
			("2026-12-20", 1),
		] {
			let mut book = whole();
			pays(&mut book, date, 1_211_637, interest);
			let case = format!("{date} with {interest}");
			assert_eq!(row(&book, "2026-12-31"), Some(6_930), "{case}");
			assert_eq!((offers(&book), owed(&book)), (vec![], 0), "{case}");
			run(&mut book, "2027-03-05");
			assert_eq!((offers(&book), owed(&book)), (vec![], 0), "{case}");
			drop_payment(&mut book, date);
			uses_all(&mut book);
			let mut without = whole();
			run(&mut without, "2027-03-05");
			run(&mut book, "2027-03-05");
			assert_eq!(added(&book), added(&without), "{case}");
		}
	}

	#[test]
	fn a_waiting_typed_entry_is_dropped() {
		let mut book = whole();
		reconcile(&mut book, "2026-12-30");
		says_unpaid(&mut book, 9_000);
		assert_eq!(typed(&book), []);
		run(&mut book, "2027-01-06");
		assert_eq!(waiting(&book), [on("2026-12-16", 940)]);
		pays(&mut book, "2026-12-31", 1_211_637, 1);
		assert_eq!((waiting(&book), offers(&book)), (vec![], vec![]));
		assert_eq!((row(&book, "2026-12-31"), owed(&book)), (Some(6_930), 0));
		drop_payment(&mut book, "2026-12-31");
		assert_eq!(waiting(&book), [on("2026-12-16", 940)]);
	}

	fn reconcile(book: &mut Book, date: &str) {
		let mut account = book.data().accounts[&loan()].clone();
		let noon = day(date).naive().and_hms_opt(12, 0, 0).unwrap();
		account.last_reconciled = Some(noon.and_utc().timestamp_millis().to_string());
		book.act(|_, _, _| Ok(vec![Row::Account(account.clone())]))
			.unwrap();
	}

	#[test]
	fn two_rows_after_it_stay_when_its_principal_paid_both() {
		let mut book = whole();
		run(&mut book, "2027-02-01");
		assert_eq!(owed(&book), 1_218_567);
		pays(&mut book, "2026-12-20", 1_218_567, 1);
		assert_eq!((offers(&book), owed(&book)), (vec![], 0));
	}

	#[test]
	fn a_row_not_added_yet_takes_only_what_would_be_left() {
		for (principal, interest, december, balance) in [
			(1_205_207, 4_248, None, -500),
			(1_208_954, 1, Some(4_247), 0),
			(1_211_637, 1, Some(4_247), -2_683),
		] {
			let mut book = partly_paid("2026-12-20");
			pays(&mut book, "2026-12-20", principal, interest);
			run(&mut book, "2027-01-02");
			assert_eq!(row(&book, "2026-12-31"), december, "{principal}");
			assert_eq!(
				(owed(&book), offers(&book)),
				(balance, vec![]),
				"{principal}"
			);
		}

		let mut book = partly_paid("2026-12-20");
		pays(&mut book, "2026-12-10", 0, 2_012);
		pays(&mut book, "2026-12-20", 1_205_207, 2_236);
		run(&mut book, "2027-01-02");
		assert_eq!((row(&book, "2026-12-31"), owed(&book)), (None, -500));
	}

	#[test]
	fn a_monthly_row_keeps_what_its_principal_paid() {
		for (principal, offered, balance) in [
			(1_206_800, None, 0),
			(1_203_000, Some(-3_000), 0),
			(1_200_000, Some(0), 0),
		] {
			let mut book = unpaid_monthly("2027-01-02");
			assert_eq!(owed(&book), 1_206_800);
			pays(&mut book, "2026-12-20", principal, 100);
			let expected = offered.map(|now| ("2027-01-01".to_owned(), now));
			assert_eq!(offers(&book), Vec::from_iter(expected), "{principal}");
			uses_all(&mut book);
			assert_eq!(owed(&book), balance, "{principal}");
		}
	}

	#[test]
	fn money_borrowed_after_it_never_undoes_it() {
		let mut book = partly_paid("2026-12-20");
		pays(&mut book, "2026-12-20", 1_204_707, 4_248);
		borrow(&mut book, "2026-12-26", 100_000);
		run(&mut book, "2027-01-02");
		assert_eq!(row(&book, "2026-12-31"), Some(112));
		clear(&mut book, "2026-12-31");
		assert_eq!((offers(&book), waiting(&book)), (vec![], vec![]));
		assert_eq!(
			added(&book),
			[on("2026-11-30", 6_707), on("2026-12-31", 112)]
		);

		let mut book = unpaid_monthly("2026-12-20");
		pays(&mut book, "2026-12-20", 1_200_000, 4_168);
		borrow(&mut book, "2026-12-26", 100_000);
		run(&mut book, "2027-02-02");
		assert_eq!(added(&book), [on("2027-02-01", 567)]);
		clear(&mut book, "2027-02-01");
		run(&mut book, "2027-02-02");
		assert_eq!((offers(&book), waiting(&book)), (vec![], vec![]));
		assert_eq!(added(&book), [on("2027-02-01", 567)]);
	}

	/// What a payoff paid of the rows after it is for those rows. A payment on
	/// money borrowed since lowers its own rows whether it is entered on time or
	/// late (INT-4.1h).
	#[test]
	fn a_payment_entered_late_on_money_borrowed_since_lowers_its_rows() {
		let daily = [
			on("2026-11-30", 6_707),
			on("2026-12-31", 6_930),
			on("2027-01-31", 6_930),
		];
		let monthly = ["2026-12-01", "2027-01-01", "2027-02-01"].map(|end| on(end, 6_800));
		let after_two = [
			("2027-03-31", 3_186),
			("2027-04-30", 3_353),
			("2027-05-31", 3_465),
		];
		let after_one = [
			("2027-03-31", 3_157),
			("2027-04-30", 3_353),
			("2027-05-31", 3_465),
		];
		let by_months = [("2027-05-01", 3_400), ("2027-06-01", 3_400)];
		for (by_day, twice, over, later, balance) in [
			(true, true, 0, &after_two[..], 610_004),
			(true, false, 0, &after_one[..], 609_975),
			(true, false, 50_000, &after_one[..], 609_975),
			(false, true, 0, &by_months[..], 606_800),
			(false, false, 0, &by_months[..], 606_800),
			(false, false, 50_000, &by_months[..], 606_800),
		] {
			for late in [false, true] {
				let mut book = if by_day {
					unpaid_since_november("2027-02-04")
				} else {
					let mut book = owing("2026-11-02", AccountLabel::AutoLoan, 1_200_000);
					save(&mut book, |details| {
						details.rate_e8 = Some(RATE);
						details.payment_day = Some(1);
						details.paying = not_since("2026-11-02");
						by_month(details);
					});
					run(&mut book, "2027-02-04");
					book
				};
				let whole = owed(&book);
				pays(&mut book, "2026-12-02", whole + over, 0);
				if twice {
					borrow(&mut book, "2026-12-06", 900_000);
					pays(&mut book, "2027-02-04", 900_000, 1);
				}
				run(&mut book, "2027-03-09");
				borrow(&mut book, "2027-03-09", 900_000 + over);
				if !late {
					run(&mut book, "2027-03-20");
					pays(&mut book, "2027-03-20", 300_000, 0);
				}
				run(&mut book, "2027-06-20");
				if late {
					pays(&mut book, "2027-03-20", 300_000, 0);
				}
				uses_all(&mut book);
				let mut rows = if by_day {
					daily.to_vec()
				} else {
					monthly.to_vec()
				};
				rows.extend(later.iter().map(|(end, figure)| on(end, *figure)));
				let case = format!("{by_day} {twice} {over} {late}");
				assert_eq!((added(&book), owed(&book)), (rows, balance), "{case}");
			}
		}
	}

	/// A row that holds no more than money borrowed since a payoff charges it has
	/// no share of what the payoff paid, whichever is entered first (INT-4.1h).
	#[test]
	fn a_row_for_no_more_than_new_money_has_no_share() {
		let january = "2027-01-31";
		let enters: [fn(&mut Book); 3] = [
			|book| pays(book, "2027-01-01", 1_206_930, 0),
			|book| borrow(book, "2027-01-02", 1_300_000),
			|book| pays(book, "2027-01-17", 500_000, 0),
		];
		for order in [
			[0, 1, 2],
			[0, 2, 1],
			[1, 0, 2],
			[1, 2, 0],
			[2, 0, 1],
			[2, 1, 0],
		] {
			let payoff_first = order.iter().position(|which| *which == 0)
				< order.iter().position(|which| *which == 1);
			for uses_each in [false, true] {
				if uses_each && !payoff_first {
					continue;
				}
				let mut book = unpaid_since_january();
				for which in order {
					enters[which](&mut book);
					if uses_each {
						uses_all(&mut book);
					}
				}
				let case = format!("{order:?} {uses_each}");
				if !uses_each {
					assert_eq!(offers(&book), vec![on(january, 5_830)], "{case}");
				}
				uses_all(&mut book);
				assert_eq!(added(&book), vec![on(january, 5_830)], "{case}");
				assert_eq!(owed(&book), 798_900, "{case}");
			}
		}
	}

	/// A row holds only the days no payment had paid when it was added. One that
	/// stays as it is leaves what a payoff paid of the others where it was.
	#[test]
	fn one_cleared_beside_days_paid_since_moves_no_other() {
		for (principal, offered) in [(1_209_084, 1_930), (1_213_584, 6_430)] {
			for cleared in [None, Some(true), Some(false)] {
				let mut book = unpaid_since_november("2027-02-04");
				pays(&mut book, "2026-11-30", 0, 6_483);
				uses_all(&mut book);
				let whole = [
					on("2026-11-30", 224),
					on("2026-12-31", 6_930),
					on("2027-01-31", 6_930),
				];
				assert_eq!((added(&book), owed(&book)), (whole.to_vec(), 1_214_084));
				if cleared == Some(true) {
					clear(&mut book, "2026-11-30");
				}
				pays(&mut book, "2026-11-20", principal, 0);
				if cleared == Some(false) {
					clear(&mut book, "2026-11-30");
				}
				let case = format!("{principal} {cleared:?}");
				assert_eq!(offers(&book), [on("2027-01-31", offered)], "{case}");
				uses_all(&mut book);
				assert_eq!(owed(&book), 0, "{case}");
			}
		}
	}

	/// A typed figure counts a row that a payoff keeps up at what it shows, so
	/// clearing the row moves nothing (INT-11.1).
	#[test]
	fn a_typed_figure_counts_a_row_it_keeps_up_at_what_it_shows() {
		for cleared in [false, true] {
			for late in [200_000, 209_000] {
				let mut book = unpaid_since_november("2027-02-04");
				pays(&mut book, "2026-11-11", 1, 0);
				says_unpaid(&mut book, 3_000);
				uses_all(&mut book);
				let rows = [
					on("2026-11-11", 764),
					on("2026-11-30", 6_707),
					on("2026-12-31", 6_930),
					on("2027-01-31", 6_930),
				];
				assert_eq!(added(&book), rows);
				let whole = owed(&book);
				pays(&mut book, "2026-12-10", whole, 0);
				if cleared {
					clear(&mut book, "2026-11-30");
				}
				pays(&mut book, "2026-11-01", late, 0);
				assert_eq!((offers(&book), owed(&book)), (vec![], -late), "{cleared}");
				assert_eq!(added(&book), rows);
			}
		}
	}

	/// The same for the entry of an earlier figure, and for a row that comes to
	/// what it says beside a balance of 0.
	#[test]
	fn a_typed_figure_counts_a_cleared_row_a_payoff_paid() {
		for cleared in [false, true] {
			let mut book = owing("2026-11-01", AccountLabel::AutoLoan, 1_200_000);
			save(&mut book, |details| {
				details.rate_e8 = Some(RATE);
				details.payment_day = Some(1);
				details.paying = not_since("2026-11-01");
			});
			run(&mut book, "2027-02-04");
			let later = stretch("2026-12-02", None);
			set_span(&mut book, Some("2026-11-01"), Some(later)).unwrap();
			run(&mut book, "2027-02-04");
			pays(&mut book, "2026-11-30", 0, 1);
			says_unpaid(&mut book, 8_577);
			for (on, short) in [("2026-11-01", 85), ("2026-12-01", 0)] {
				let whole = owed(&book);
				pays(&mut book, on, whole - short, 0);
			}
			says_unpaid(&mut book, 1);
			if cleared {
				clear_typed(&mut book);
			}
			let rows = [
				on("2026-12-02", 8_577),
				on("2026-12-31", 6_707),
				on("2027-01-31", 6_930),
			];
			assert_eq!((added(&book), offers(&book)), (rows.to_vec(), vec![]));

			let mut book = unpaid_since_november("2027-02-04");
			pays(&mut book, "2026-11-03", 0, 297);
			for (on, short) in [("2026-12-31", 8_272), ("2027-01-15", 0)] {
				let whole = owed(&book);
				pays(&mut book, on, whole - short, 0);
			}
			says_unpaid(&mut book, 3);
			if cleared {
				clear(&mut book, "2027-01-31");
			}
			assert!(added(&book).contains(&on("2027-01-15", 1)));
			assert_eq!(offers(&book), vec![]);
		}
	}

	/// An entry a payoff keeps counts at what it shows, up to what is owed, so the
	/// next figure's entry leaves no more owed than was typed (INT-11.1).
	#[test]
	fn a_typed_figure_counts_an_earlier_entry_a_payoff_keeps() {
		for retyped in [false, true] {
			let mut book = unpaid_since_november("2027-02-04");
			let later = stretch("2026-12-05", Some("2027-01-23"));
			set_span(&mut book, Some("2026-11-01"), Some(later)).unwrap();
			run(&mut book, "2027-02-04");
			pays(&mut book, "2026-11-19", 4_119, 5_547);
			pays(&mut book, "2026-11-09", 3_210, 5_963);
			says_unpaid(&mut book, 14_794);
			uses_all(&mut book);
			let whole = owed(&book);
			pays(&mut book, "2026-12-02", whole - 111, 0);
			if retyped {
				let first = book.data().unpaid_of(&loan())[0].clone();
				let row = book.data().unpaid_row(&first).unwrap().clone();
				let amount = cents(row.amount.minor() - 1);
				for row in [
					Transaction {
						amount,
						..row.clone()
					},
					row,
				] {
					book.act(|_, _, _| Ok(vec![Row::Transaction(row.clone())]))
						.unwrap();
				}
			}
			says_unpaid(&mut book, 19_250);
			let entries = [on("2026-12-05", 14_794), on("2026-12-05", 19_139)];
			assert_eq!(typed(&book), entries, "{retyped}");
			assert_eq!(owed(&book), 19_250);
		}
	}

	/// A typed figure counts what a row dated after it carries from before it,
	/// and what a payoff paid in the row's place, whoever's the row is
	/// (INT-11.1).
	#[test]
	fn a_typed_figure_counts_what_a_later_row_carries() {
		let answers: [fn(&mut Book, i64); 3] = [
			|_, _| (),
			|book, _| clear(book, "2027-01-01"),
			|book, is| {
				retype(book, "2027-01-01", is - 1);
				retype(book, "2027-01-01", is);
			},
		];
		let starts_later = |book: &mut Book| {
			let later = stretch("2026-12-02", None);
			set_span(book, Some("2026-11-01"), Some(later)).unwrap();
			run(book, "2027-02-04");
		};
		let set_up = || {
			let mut book = owing("2026-11-01", AccountLabel::AutoLoan, 1_200_000);
			save(&mut book, |details| {
				details.rate_e8 = Some(RATE);
				details.payment_day = Some(1);
				details.paying = not_since("2026-11-01");
				by_month(details);
			});
			run(&mut book, "2027-02-04");
			book
		};
		for answer in answers {
			let mut book = set_up();
			pays(&mut book, "2026-11-16", 0, 5_586);
			pays(&mut book, "2026-11-01", 0, 6_800);
			says_unpaid(&mut book, 1_215);
			starts_later(&mut book);
			answer(&mut book, 8_014);
			let rows = [
				on("2026-12-02", 1),
				on("2027-01-01", 8_014),
				on("2027-02-01", 6_800),
			];
			assert_eq!((added(&book), offers(&book)), (rows.to_vec(), vec![]));

			let mut book = set_up();
			pays(&mut book, "2026-12-01", 0, 1);
			says_unpaid(&mut book, 13_600);
			let whole = owed(&book);
			pays(&mut book, "2026-12-24", whole, 0);
			starts_later(&mut book);
			answer(&mut book, 6_800);
			let rows = [
				on("2026-12-02", 1),
				on("2027-01-01", 6_800),
				on("2027-02-01", 6_800),
			];
			assert_eq!((added(&book), offers(&book)), (rows.to_vec(), vec![]));
			assert_eq!(owed(&book), -13_600);
		}
	}

	/// A second payoff keeps a row it paid, though the first one overpaid as
	/// much.
	#[test]
	fn a_second_one_keeps_the_row_it_paid() {
		let january = vec![on("2027-01-31", 6_930)];
		let mut book = unpaid_since_january();
		pays(&mut book, "2027-01-01", 1_206_930, 0);
		borrow(&mut book, "2027-01-02", 1_300_000);
		pays(&mut book, "2027-01-17", 1_300_000, 0);
		assert_eq!((offers(&book), owed(&book)), (vec![], 0));
		assert_eq!(added(&book), january);
	}

	/// A known limit (INT-4.1h). Nothing we store says a row was charged on money
	/// borrowed since a payoff.
	/// One that holds more than that money charges now keeps its share, so the
	/// balance can read high by what was overpaid.
	#[test]
	fn known_limit_a_row_that_holds_more_than_new_money_charges_stays_too_high() {
		for (over, offered) in [
			(
				0,
				vec![
					on("2027-03-31", 3_350),
					on("2027-04-30", 4_370),
					on("2027-05-31", 4_516),
				],
			),
			(50_000, vec![]),
		] {
			let mut book = unpaid_since_november("2027-02-04");
			let whole = owed(&book);
			pays(&mut book, "2026-12-02", whole + over, 0);
			run(&mut book, "2027-03-09");
			borrow(&mut book, "2027-03-09", 900_000 + over);
			run(&mut book, "2027-06-20");
			save(&mut book, |details| details.rate_e8 = Some(6_000_000));
			assert_eq!((offers(&book), owed(&book)), (offered, 913_868));
		}
		let mut book = unpaid_since_january();
		borrow(&mut book, "2027-01-02", 1_300_000);
		uses_all(&mut book);
		pays(&mut book, "2027-01-01", 1_206_930, 0);
		pays(&mut book, "2027-01-17", 500_000, 0);
		uses_all(&mut book);
		assert_eq!(added(&book), vec![on("2027-01-31", 12_760)]);
		assert_eq!(owed(&book), 805_830);
	}

	fn unpaid_since_january() -> Book {
		let mut book = owing("2027-01-01", AccountLabel::AutoLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.paying = not_since("2027-01-01");
			daily(details);
		});
		run(&mut book, "2027-02-04");
		assert_eq!(added(&book), vec![on("2027-01-31", 6_930)]);
		book
	}

	/// A row that can't change takes its turn by its date, so it moves no other
	/// (INT-4.1h).
	#[test]
	fn a_row_that_stays_takes_its_turn() {
		let january = "2027-01-31";
		let set_up = |principal| {
			let mut book = unpaid_since_november("2027-02-04");
			if let Some((on, before)) = principal {
				pays(&mut book, on, before, 0);
			}
			let rows = [6_707, 6_930, 6_930];
			let ends = ["2026-11-30", "2026-12-31", january];
			let rows: Vec<_> = ends.iter().zip(rows).map(|(end, is)| on(end, is)).collect();
			assert_eq!(added(&book), rows);
			book
		};
		let answers: [fn(&mut Book); 2] = [
			|book| clear(book, "2027-01-31"),
			|book| {
				retype(book, "2027-01-31", 6_931);
				retype(book, "2027-01-31", 6_930);
			},
		];
		for answer in answers {
			for answered_first in [false, true] {
				let mut book = set_up(Some(("2027-01-01", 1)));
				let whole = owed(&book);
				let mut answered = set_up(Some(("2027-01-01", 1)));
				if answered_first {
					answer(&mut answered);
				}
				pays(&mut answered, "2026-12-11", whole, 0);
				if !answered_first {
					answer(&mut answered);
				}
				assert_eq!((offers(&answered), owed(&answered)), (vec![], 0));
				assert_eq!(row(&answered, "2026-12-31"), Some(6_930));
				pays(&mut book, "2026-12-11", whole, 0);
				uses_all(&mut book);
				let after = (row(&book, "2026-12-31"), row(&book, january), owed(&book));
				assert_eq!(after, (Some(6_930), Some(6_929), -1));

				let mut book = set_up(None);
				pays(&mut book, "2026-12-20", 1_213_637, 0);
				assert_eq!(offers(&book), [(january.to_owned(), 0)]);
				let mut answered = set_up(None);
				if answered_first {
					answer(&mut answered);
				}
				pays(&mut answered, "2026-12-20", 1_213_637, 0);
				if !answered_first {
					answer(&mut answered);
				}
				assert_eq!((offers(&answered), owed(&answered)), (vec![], 6_930));
				assert_eq!(row(&answered, "2026-12-31"), Some(6_930));
				uses_all(&mut book);
				assert_eq!((row(&book, "2026-12-31"), owed(&book)), (Some(6_930), 0));
			}
		}
	}

	/// Clearing a later row leaves a payoff one (INT-4.1h).
	#[test]
	fn a_cleared_row_after_it_leaves_it_a_payoff() {
		let mut book = unpaid_since_november("2027-02-04");
		pays(&mut book, "2026-12-20", 2_684, 4_247);
		uses_all(&mut book);
		assert_eq!(
			(row(&book, "2026-12-31"), owed(&book)),
			(Some(2_683), 1_213_636)
		);
		pays(&mut book, "2026-12-01", 1_213_636, 0);
		assert_eq!(offers(&book), [on("2027-01-31", 4_246)]);
		clear(&mut book, "2027-01-31");
		assert_eq!((offers(&book), owed(&book)), (vec![], 0));
		assert_eq!(row(&book, "2026-12-31"), Some(2_683));
	}

	/// Interest paid once nothing is owed settles nothing (INT-4.1h).
	/// The row the payoff's day is in takes its turn too, for its days before the
	/// payoff and after them.
	#[test]
	fn a_cleared_row_a_payoff_falls_in_takes_its_turn() {
		for (principal, january) in [(1_215_567, 1_930), (1_220_067, 6_430)] {
			for clears in [None, Some(true), Some(false)] {
				let mut book = unpaid_since_november("2027-02-04");
				if clears == Some(true) {
					clear(&mut book, "2026-12-31");
				}
				pays(&mut book, "2026-12-20", principal, 0);
				if clears == Some(false) {
					clear(&mut book, "2026-12-31");
				}
				let case = format!("{principal} {clears:?}");
				assert_eq!(offers(&book), [on("2027-01-31", january)], "{case}");
				uses_all(&mut book);
				assert_eq!((offers(&book), owed(&book)), (vec![], 0), "{case}");
				assert_eq!(row(&book, "2026-12-31"), Some(6_930), "{case}");
			}
		}
	}

	/// A row a second payoff gives back to counts for a figure typed after it, the
	/// same whether or not it is cleared.
	#[test]
	fn a_row_given_back_twice_is_in_the_books_whole() {
		for clears in [false, true] {
			let mut book = unpaid_since_november("2027-02-04");
			pays(&mut book, "2026-12-31", 3_603, 1_347);
			says_unpaid(&mut book, 3_604);
			uses_all(&mut book);
			let whole = owed(&book);
			pays(&mut book, "2026-11-30", whole - 4_374, 0);
			let whole = owed(&book);
			pays(&mut book, "2027-01-01", whole - 2_396, 0);
			if clears {
				let rows = book.data().transactions.values();
				let mut rows = rows.filter(|row| row.amount == cents(-5_583) && !row.tombstone);
				let own = rows.next().unwrap().clone();
				let own = Transaction {
					cleared: true,
					..own
				};
				book.act(|_, _, _| Ok(vec![Row::Transaction(own.clone())]))
					.unwrap();
			}
			says_unpaid(&mut book, 3_000);
			assert!(added(&book).contains(&on("2027-01-01", 2_998)), "{clears}");
			assert_eq!(offers(&book), [on("2027-01-31", 4_534)], "{clears}");
		}
	}

	#[test]
	fn interest_paid_after_it_changes_nothing() {
		let rows = [
			("2026-11-30", 6_707),
			("2026-12-31", 6_930),
			("2027-01-31", 6_930),
		];
		let rows = rows.map(|(end, is)| on(end, is));
		let mut book = unpaid_since_november("2027-02-04");
		pays(&mut book, "2026-12-08", 1_220_567, 0);
		assert_eq!((offers(&book), owed(&book)), (vec![], 0));
		pays(&mut book, "2026-12-20", 0, 50);
		assert_eq!(
			(added(&book), offers(&book), owed(&book)),
			(rows.to_vec(), vec![], 0)
		);
	}

	/// What is typed after each of two payoffs is still unpaid, so neither paid
	/// it (INT-11.1).
	#[test]
	fn figures_typed_after_two_leave_every_row_alone() {
		let mut book = unpaid_since_november("2027-02-04");
		pays(&mut book, "2026-12-08", 1_220_567, 1_603);
		assert_eq!((offers(&book), owed(&book)), (vec![], 0));
		says_unpaid(&mut book, 18_368);
		assert_eq!((offers(&book), owed(&book)), (vec![], 18_368));
		pays(&mut book, "2027-01-01", 18_368, 3_683);
		assert_eq!((offers(&book), owed(&book)), (vec![], 0));
		says_unpaid(&mut book, 500);
		let rows = [
			on("2026-11-30", 6_707),
			on("2026-12-08", 18_368),
			on("2026-12-31", 6_930),
			on("2027-01-01", 500),
			on("2027-01-31", 6_930),
		];
		assert_eq!(
			(added(&book), offers(&book), owed(&book)),
			(rows.to_vec(), vec![], 500)
		);
		assert_eq!(says(&book), 500);
	}

	/// What finds the loan at 0 is an overpayment and gives no row anything.
	#[test]
	fn a_payment_after_it_gives_nothing_back() {
		let mut book = whole();
		run(&mut book, "2027-02-01");
		pays(&mut book, "2026-12-20", 1_208_955, 0);
		assert_eq!(
			offers(&book),
			[
				("2026-12-31".to_owned(), -4_248),
				("2027-01-31".to_owned(), 0)
			]
		);
		pays(&mut book, "2027-01-10", 2_000, 0);
		uses_all(&mut book);
		assert_eq!(
			(
				row(&book, "2026-12-31"),
				row(&book, "2027-01-31"),
				owed(&book)
			),
			(Some(4_248), None, -2_000)
		);
	}

	/// December's 4248 is still owed after principal alone, and the next payment
	/// has all of it, most of it as principal.
	#[test]
	fn a_payment_after_it_gives_back_the_interest_still_owed() {
		let mut book = whole();
		pays(&mut book, "2026-12-20", 1_204_707, 0);
		pays(&mut book, "2026-12-28", 4_148, 100);
		uses_all(&mut book);
		assert_eq!((row(&book, "2026-12-31"), owed(&book)), (Some(4_148), 0));
	}

	/// The days it takes out were paid as principal. Splitting the payment
	/// records the interest built before it, and the rest was for later days.
	#[test]
	fn a_stretch_that_ends_earlier_takes_out_what_it_paid() {
		let started = "2026-11-01";
		for (until, left, below, interest, overpaid) in [
			(Some("2026-11-20"), Some(4_471), 9_166, 6_483, 2_683),
			(None, None, 13_637, 10_955, 2_682),
		] {
			let mut book = added_on(started, AccountLabel::AutoLoan, 1_200_000);
			save(&mut book, |details| {
				details.rate_e8 = Some(RATE);
				details.paying = not_since(started);
			});
			run(&mut book, "2027-01-05");
			let unpaid = [on("2026-11-30", 6_707), on("2026-12-31", 6_930)];
			assert_eq!(added(&book), unpaid);
			pays(&mut book, "2026-12-20", 1_213_637, 0);
			assert_eq!((offers(&book), owed(&book)), (vec![], 0));
			let ends = until.map(|until| stretch(started, Some(until)));
			let from = Some(day(started));
			let change = interest::set_span(book.data(), &loan(), from, ends, book.today).unwrap();
			let payments = change.removed.payments.iter();
			let payments: Vec<_> = payments
				.map(|paid| (paid.on.to_string(), paid.amount.minor()))
				.collect();
			assert_eq!(payments, [("2026-12-20".to_owned(), 1_213_637)]);
			book.act(|_, _, _| Ok(change.rows.clone())).unwrap();
			let rows: Vec<_> = left
				.map(|left| on("2026-11-20", left))
				.into_iter()
				.collect();
			assert_eq!((added(&book), owed(&book)), (rows.clone(), -below));

			let split = |interest| PaymentDraft {
				id: Some(paid_on(&book, "2026-12-20")),
				..draft("2026-12-20", 1_213_637, interest)
			};
			let preview = loans::payment_preview(book.data(), &split(0), book.today).unwrap();
			assert_eq!(preview.due.unwrap().interest, Some(cents(interest)));
			let split = split(interest);
			book.act(|data, today, clock| {
				let rules = RuleBook::new(data);
				loans::record_payment(data, &split, &rules, today, clock).map(|(rows, _)| rows)
			})
			.unwrap();
			assert_eq!((added(&book), owed(&book)), (rows, -overpaid));
			assert_eq!(offers(&book), vec![]);
		}
	}

	#[test]
	fn a_save_after_it_leaves_its_row() {
		let mut book = whole();
		pays(&mut book, "2026-12-31", 1_211_637, 1);
		save_with_due(&mut book, |details| details.payment = Some(cents(20_000)));
		assert_eq!((row(&book, "2026-12-31"), owed(&book)), (Some(6_930), 0));
		save_with_due(&mut book, |details| {
			details.method = veritas_domain::LoanMethod::Daily36525;
		});
		assert_eq!(row(&book, "2026-11-30"), Some(6_707));
		assert_eq!((offers(&book), owed(&book)), (vec![], 0));
	}

	/// Whichever day it is dated: its principal paid the row as it was.
	#[test]
	fn a_save_after_it_never_lowers_a_row_from_before_it() {
		for (principal, interest, november, balance) in [
			(1_206_707, 0, 6_707, 0),
			(1_206_707, 1, 6_707, 0),
			(1_206_704, 0, 6_704, 0),
			(1_206_700, 0, 6_702, 2),
			(1_206_709, 0, 6_707, -2),
		] {
			let case = format!("{principal} and {interest}");
			let mut book = unpaid_since_november("2026-12-20");
			pays(&mut book, "2026-12-01", principal, interest);
			save_with_due(&mut book, |details| {
				details.method = veritas_domain::LoanMethod::Daily36525;
			});
			assert_eq!(row(&book, "2026-11-30"), Some(november), "{case}");
			assert_eq!((offers(&book), owed(&book)), (vec![], balance), "{case}");
			drop_payment(&mut book, "2026-12-01");
			let offered = (november != 6_702).then(|| ("2026-11-30".to_owned(), -6_702));
			assert_eq!(offers(&book), Vec::from_iter(offered), "{case}");
			uses_all(&mut book);
			assert_eq!(row(&book, "2026-11-30"), Some(6_702), "{case}");
		}
	}

	/// A rate corrected on its own offers a new figure and saves nothing yet.
	#[test]
	fn nor_does_an_offer() {
		let mut book = unpaid_since_november("2026-12-20");
		pays(&mut book, "2026-12-01", 1_206_707, 0);
		let mut rate = book.data().rates_of(&loan()).next().unwrap().clone();
		rate.rate_e8 = RATE - 100_000;
		book.act(|_, _, _| Ok(vec![Row::AccountRate(rate.clone().into())]))
			.unwrap();
		assert_eq!((offers(&book), owed(&book)), (vec![], 0));
		drop_payment(&mut book, "2026-12-01");
		assert_eq!(offers(&book), [("2026-11-30".to_owned(), -6_608)]);
	}
}

/// 1200000 at 6.8%, monthly, due the 1st, last paid Nov 1. With `not_paid`,
/// December's and January's months are in the balance: a stretch of not paying
/// that ended on Jan 1 added them.
fn two_months_unpaid(not_paid: bool) -> Book {
	let mut book = owing("2026-11-01", AccountLabel::AutoLoan, 1_200_000);
	book.today = day("2027-01-10");
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.payment_day = Some(1);
		details.last_payment = Some(day("2026-11-01"));
		by_month(details);
	});
	if not_paid {
		let ended = stretch("2026-11-02", Some("2027-01-01"));
		set_span(&mut book, None, Some(ended)).unwrap();
	}
	run(&mut book, "2027-01-10");
	book
}

/// 1200000 at 6.8% nobody pays from November 1, by the day or due the 1st.
fn nobody_pays(monthly: bool, today: &str) -> Book {
	let mut book = owing("2026-11-01", AccountLabel::AutoLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.payment_day = Some(1);
		details.paying = not_since("2026-11-01");
		if monthly {
			by_month(details);
		}
	});
	run(&mut book, today);
	book
}

/// INT-4.2: a payoff with interest settles every month through the one in
/// progress, however small its interest is.
#[test]
fn a_payoff_settles_every_month_before_it() {
	for (principal, interest, balance) in [
		(1_213_600, 1, -13_600),
		(1_200_000, 1, 0),
		(1_200_000, 13_600, 0),
	] {
		let mut book = two_months_unpaid(false);
		assert_eq!((added(&book), owed(&book)), (vec![], 1_200_000));
		pays(&mut book, "2027-01-10", principal, interest);
		for today in ["2027-01-10", "2027-02-01", "2027-02-10", "2027-03-10"] {
			run(&mut book, today);
			let case = format!("{principal} {interest} {today}");
			assert_eq!((added(&book), offers(&book)), (vec![], vec![]), "{case}");
			assert_eq!((owed(&book), unpaid(&book)), (balance, 0), "{case}");
		}
	}
}

/// Payments of one day are one payment, whichever is entered first (INT-4.1h).
/// Interest paid the day after one settles as much (INT-4.2).
#[test]
fn payments_of_one_day_pay_off_as_one() {
	let first = "2026-11-10";
	for interest in [1, 3_000, 6_800] {
		for paid in [
			&[(first, 1_200_000, interest)][..],
			&[(first, 1_200_000, 0), (first, 0, interest)],
			&[(first, 0, interest), (first, 1_200_000, 0)],
			&[(first, 1_199_000, 0), (first, 1_000, interest)],
			&[(first, 1_200_000, 0), ("2026-11-11", 0, interest)],
		] {
			let mut book = owing("2026-11-10", AccountLabel::AutoLoan, 1_200_000);
			save(&mut book, |details| {
				details.rate_e8 = Some(RATE);
				details.payment_day = Some(1);
				details.paying = paying_from("2026-12-01");
				by_month(details);
			});
			for (on, principal, interest) in paid {
				run(&mut book, on);
				pays(&mut book, on, *principal, *interest);
			}
			run(&mut book, "2026-12-05");
			assert_eq!((owed(&book), unpaid(&book)), (0, 0), "{paid:?}");
		}
	}
}

/// INT-4.1h: the days before the last payment typed in Loan details are unpaid
/// again once that payment is entered with no interest. A payoff's principal pays
/// them the same whether or not the row they would be in is cleared.
#[test]
fn a_payoff_on_the_last_paid_day_pays_the_days_before_a_cleared_row() {
	let all = [
		("2026-11-30", 671),
		("2026-12-31", 6_930),
		("2027-01-31", 6_930),
	];
	for (left, january) in [(0, 6_930), (500, 6_430), (5_000, 1_930)] {
		for cleared in [None, Some(true), Some(false)] {
			let mut book = unpaid_since_november("2027-02-04");
			save(&mut book, |details| {
				details.last_payment = Some(day("2026-11-28"))
			});
			uses_all(&mut book);
			assert_eq!(added(&book), all.map(|(end, amount)| on(end, amount)));
			if cleared == Some(true) {
				clear(&mut book, "2026-11-30");
			}
			pays(&mut book, "2026-11-28", 1_214_531 - left, 0);
			if cleared == Some(false) {
				clear(&mut book, "2026-11-30");
			}
			run(&mut book, "2027-02-04");
			uses_all(&mut book);
			let rows = [all[0], all[1], ("2027-01-31", january)];
			let rows = rows.map(|(end, amount)| on(end, amount));
			assert_eq!(
				(added(&book), owed(&book)),
				(rows.to_vec(), 0),
				"{left} {cleared:?}"
			);
		}
	}
}

/// INT-4.1h: what a payoff's principal paid of the interest under way stays paid
/// when interest recorded later settles the rest, also before that is in a row.
#[test]
fn what_a_payoff_paid_of_the_days_under_way_is_kept() {
	for (monthly, over, later, comes_to) in [
		(true, 2_000, (500, 1_000), 2_500),
		(true, 2_000, (0, 1_000), 2_000),
		(true, 2_000, (9_000, 1), 6_799),
		(true, 2_000, (500, 0), 6_800),
		(false, 2_000, (500, 1_000), 2_000),
		(false, 2_000, (500, 1), 2_011),
		(false, 300, (500, 1_000), 800),
	] {
		for late in [false, true] {
			let mut book = nobody_pays(monthly, "2026-12-15");
			let whole = owed(&book);
			if late {
				run(&mut book, "2027-01-02");
			}
			pays(&mut book, "2026-12-10", whole + over, 0);
			pays(&mut book, "2026-12-12", later.0, later.1);
			run(&mut book, "2027-01-02");
			uses_all(&mut book);
			let end = if monthly { "2027-01-01" } else { "2026-12-31" };
			let case = format!("{monthly} {over} {later:?} {late}");
			assert_eq!(row(&book, end), Some(comes_to), "{case}");
			assert_eq!(owed(&book), comes_to - over - later.0, "{case}");
		}
	}
}

/// INT-4.1h: a row a payoff's principal paid stays, also when the interest of a
/// payment after it covers an earlier month whose row was used down to nothing.
#[test]
fn a_month_used_down_to_nothing_takes_nothing_of_a_payoff() {
	let mut book = nobody_pays(true, "2027-02-04");
	pays(&mut book, "2026-12-04", 1_253, 6_800);
	uses_all(&mut book);
	let rows = ["2026-11-01", "2026-12-01", "2027-02-01"].map(|end| on(end, 6_800));
	assert_eq!((added(&book), owed(&book)), (rows.to_vec(), 1_219_147));
	pays(&mut book, "2026-12-02", 1_220_400, 0);
	assert_eq!((added(&book), offers(&book)), (rows.to_vec(), vec![]));
	assert_eq!((owed(&book), unpaid(&book)), (-1_253, 0));
}

/// What a payoff gives back can't have paid interest on money borrowed after it.
#[test]
fn a_payoff_pays_none_of_what_later_borrowing_charges() {
	for interest in [1, 3] {
		let mut book = nobody_pays(false, "2027-02-04");
		let whole = owed(&book);
		pays(&mut book, "2027-01-22", whole, 0);
		let rows = book.data().added_interest_rows().map(|one| one.row);
		let first = rows.min_by_key(|row| row.date).unwrap().id.clone();
		book.delete(&first);
		borrow(&mut book, "2027-02-03", 50_000);
		assert_eq!((owed(&book), unpaid(&book)), (43_293, 7));
		pays(&mut book, "2027-02-04", 43_293, interest);
		run(&mut book, "2027-03-08");
		assert_eq!(row(&book, "2027-02-28"), None);
		assert_eq!((offers(&book), owed(&book)), (vec![], 0));
	}
}

/// INT-11.1: interest a payment paid isn't in the books as well when a payoff
/// keeps its row up. With interest from Nov 25, 1804 is left of the days before
/// Dec 18, and of 1500 typed for Dec 5, 1400 is.
#[test]
fn a_row_a_payoff_keeps_up_has_none_of_what_interest_paid() {
	for (paid_on, paid, figure, short, entry) in [
		("2026-12-18", 3_338, 6_447, 6_846, 4_643),
		("2026-12-05", 835, 1_500, 0, 100),
	] {
		for clears in [None, Some(false), Some(true)] {
			let mut book = nobody_pays(false, "2027-02-04");
			pays(&mut book, paid_on, 0, paid);
			says_unpaid(&mut book, figure);
			let whole = owed(&book);
			pays(&mut book, "2027-01-01", whole - short, 0);
			if clears == Some(false) {
				clear(&mut book, "2026-12-31");
			}
			let moved = stretch("2026-11-25", Some("2027-01-10"));
			set_span(&mut book, Some("2026-11-01"), Some(moved)).unwrap();
			run(&mut book, "2027-02-04");
			assert_eq!(typed(&book), vec![on(paid_on, entry)], "{clears:?}");
			let before = (added(&book), offers(&book), owed(&book));
			if clears == Some(true) {
				clear(&mut book, "2026-12-31");
			}
			let after = (added(&book), offers(&book), owed(&book));
			assert_eq!(before, after, "{clears:?}");
		}
	}
}

/// INT-11.1: a row that is cleared or retyped counts the same, also when the payoff
/// came after it ended. Of 17776, the rows from before Dec 19 still have 1968 and
/// 2084 is left of the days since.
#[test]
fn a_cleared_row_a_later_payoff_keeps_up_counts_the_same() {
	let answers: [fn(&mut Book); 3] = [
		|_| (),
		|book| clear(book, "2026-12-31"),
		|book| {
			retype(book, "2026-12-31", 6_931);
			retype(book, "2026-12-31", 6_930);
		},
	];
	for answer in answers {
		let mut book = nobody_pays(false, "2027-02-04");
		pays(&mut book, "2026-11-27", 0, 2_303);
		pays(&mut book, "2026-12-19", 1_765, 1_940);
		pays(&mut book, "2026-11-04", 0, 1_326);
		says_unpaid(&mut book, 17_776);
		let whole = owed(&book);
		pays(&mut book, "2027-01-04", whole + 8_954, 0);
		let moved = stretch("2026-11-24", None);
		set_span(&mut book, Some("2026-11-01"), Some(moved)).unwrap();
		run(&mut book, "2027-02-04");
		answer(&mut book);
		assert_eq!(offers(&book), vec![on("2026-12-19", 13_724)]);
	}
}

/// INT-11.1: a row a payoff keeps down is in the books at the 6800 it shows, so
/// the typed figure is owed what it has beyond that.
#[test]
fn a_typed_figure_counts_a_row_a_payoff_keeps_down_at_what_it_shows() {
	for (figure, from, entry) in [(6_803, "2026-12-02", 3), (6_900, "2026-12-26", 100)] {
		for clears in [false, true] {
			let mut book = nobody_pays(true, "2027-02-04");
			pays(&mut book, "2026-11-01", 0, 1);
			pays(&mut book, "2027-01-01", 0, 1);
			says_unpaid(&mut book, figure);
			let whole = owed(&book);
			pays(&mut book, "2027-01-02", whole, 1);
			let moved = stretch(from, None);
			set_span(&mut book, Some("2026-11-01"), Some(moved)).unwrap();
			run(&mut book, "2027-02-04");
			assert_eq!(typed(&book), vec![on("2027-01-01", entry)]);
			if clears {
				clear(&mut book, "2027-01-01");
			}
			uses_all(&mut book);
			assert_eq!(typed(&book), vec![on("2027-01-01", entry)], "{clears}");
		}
	}
}

/// INT-4.1h: a payoff's interest goes to the month in progress before an entry
/// from before it, also when that month has a row. Of 8758, 1958 is left for the
/// 3674, and principal paid the rest.
#[test]
fn a_payoff_pays_the_month_in_progress_before_an_earlier_entry() {
	for clears in [false, true] {
		let mut book = nobody_pays(true, "2027-02-04");
		pays(&mut book, "2027-01-01", 0, 1_209);
		pays(&mut book, "2026-12-06", 0, 2_785);
		says_unpaid(&mut book, 6_480);
		uses_all(&mut book);
		let whole = owed(&book);
		pays(&mut book, "2027-01-06", whole - 4_873, 8_758);
		let moved = stretch("2026-12-18", None);
		set_span(&mut book, Some("2026-11-01"), Some(moved)).unwrap();
		run(&mut book, "2027-02-04");
		if clears {
			clear(&mut book, "2027-01-01");
		}
		assert_eq!(typed(&book), vec![on("2027-01-01", 1_716)], "{clears}");
		assert_eq!((offers(&book), owed(&book)), (vec![], -7_011), "{clears}");
	}
}

/// INT-11.1: marking a row cleared adds nothing by itself. An entry it makes due
/// waits until it is added or skipped.
#[test]
fn an_entry_a_cleared_row_makes_due_waits_for_an_answer() {
	let marks = |book: &mut Book, cleared: bool, reconciled: bool| {
		let mut rows = book.data().added_interest_rows().map(|one| one.row);
		let row = rows.find(|row| row.date == day("2027-01-22")).unwrap();
		let row = Transaction {
			cleared,
			reconciled,
			..row.clone()
		};
		drop(rows);
		book.act(|_, _, _| Ok(vec![Row::Transaction(row.clone())]))
			.unwrap();
	};
	let imports = |book: &mut Book| {
		let mut file = book.bank_file(&[("2027-01-22", -4_918, "Interest")]);
		file.account = loan();
		book.import(&file).unwrap();
	};
	let clears = |book: &mut Book| marks(book, true, false);
	let reconciles = |book: &mut Book| marks(book, true, true);
	let answers: [&dyn Fn(&mut Book); 3] = [&clears, &reconciles, &imports];
	for answer in answers {
		let mut book = nobody_pays(false, "2027-02-04");
		pays(&mut book, "2026-12-01", 101, 0);
		says_unpaid(&mut book, 101);
		let whole = owed(&book);
		pays(&mut book, "2026-11-01", whole - 7_600, 0);
		let whole = owed(&book);
		pays(&mut book, "2027-01-23", whole, 1);
		let moved = stretch("2026-11-26", Some("2027-01-22"));
		set_span(&mut book, Some("2026-11-01"), Some(moved)).unwrap();
		run(&mut book, "2027-02-04");
		let before = (added(&book), owed(&book));
		assert_eq!((typed(&book), before.1), (vec![], -7_601));

		answer(&mut book);
		let mut rows = book.data().added_interest_rows().map(|one| one.row);
		assert!(rows.any(|row| row.date == day("2027-01-22") && row.cleared));
		drop(rows);
		assert_eq!((added(&book), owed(&book)), before);
		assert_eq!(waiting(&book), [on("2026-12-01", 100)]);
		pays(&mut book, "2027-02-04", 1, 0);
		run(&mut book, "2027-03-04");
		assert_eq!((typed(&book), owed(&book)), (vec![], -7_602));
		assert_eq!(waiting(&book), [on("2026-12-01", 100)]);

		let (end, unpaid) = first_waiting(&book).unwrap();
		let mut skipped = Book::with("2027-03-04", |data| data.clone_from(book.data()));
		skipped
			.act(|data, today, _| {
				let key = interest::EntryKey {
					end,
					unpaid: unpaid.as_ref(),
				};
				interest::skip(data, &loan(), key, today)
			})
			.unwrap();
		run(&mut skipped, "2027-04-04");
		assert_eq!((waiting(&skipped), typed(&skipped)), (vec![], vec![]));
		adds_first(&mut book);
		assert_eq!(typed(&book), [on("2026-12-01", 100)]);

		marks(&mut book, false, false);
		assert_eq!(typed(&book), [on("2026-12-01", 100)]);
	}
}

/// INT-4.1h: a payoff's principal pays the rest of a month its stretch ended in
/// before a row gets any back, so a row cleared at more than it comes to leaves
/// less for it.
#[test]
fn a_payoff_pays_the_rest_of_a_month_before_it_gives_back() {
	for (cleared, december, rest) in [(false, 5_832, 0), (true, 5_830, 2_101)] {
		let mut book = nobody_pays(true, "2027-02-04");
		let ended = stretch("2026-11-19", Some("2027-01-17"));
		set_span(&mut book, Some("2026-11-01"), Some(ended)).unwrap();
		run(&mut book, "2027-02-04");
		pays(&mut book, "2026-11-19", 0, 970);
		pays(&mut book, "2026-12-02", 0, 2_103);
		let whole = owed(&book);
		pays(&mut book, "2027-01-02", whole, 0);
		if cleared {
			clear(&mut book, "2027-01-01");
		}
		assert_eq!(offers(&book)[0], on("2026-12-01", december), "{cleared}");
		assert_eq!(unpaid(&book), rest, "{cleared}");
	}
}

/// INT-4.1h: clearing November changes what December is offered after a payoff
/// entered late. The spec doesn't say which of the two is right.
#[test]
fn known_limit_a_late_payoff_and_a_moved_stretch_change_with_a_cleared_row() {
	for (cleared, december) in [(false, 224), (true, 3_503)] {
		let mut book = nobody_pays(false, "2027-02-04");
		pays(&mut book, "2026-12-12", 3_279, 2_459);
		pays(&mut book, "2027-01-07", 1, 1_341);
		says_unpaid(&mut book, 895);
		uses_all(&mut book);
		let whole = owed(&book);
		pays(&mut book, "2026-11-01", whole - 7_674, 1);
		let whole = owed(&book);
		pays(&mut book, "2027-01-08", whole, 1);
		let moved = stretch("2026-11-02", Some("2026-12-31"));
		set_span(&mut book, Some("2026-11-01"), Some(moved)).unwrap();
		run(&mut book, "2027-02-04");
		if cleared {
			clear(&mut book, "2026-11-30");
		}
		assert!(
			offers(&book).contains(&on("2026-12-31", december)),
			"{cleared}"
		);
	}
}

/// INT-4.1h: the 6483 is right, since the loan is at 0, so Keep is.
#[test]
fn known_limit_a_late_payoff_offers_a_daily_row_at_0_on_a_settled_loan() {
	let mut book = nobody_pays(false, "2027-02-04");
	let first = stretch("2026-11-05", Some("2026-12-29"));
	set_span(&mut book, Some("2026-11-01"), Some(first)).unwrap();
	run(&mut book, "2027-02-04");
	pays(&mut book, "2026-12-30", 1, 0);
	says_unpaid(&mut book, 402);
	pays(&mut book, "2026-11-01", 1_205_811, 1);
	pays(&mut book, "2026-12-31", 6_484, 400);
	assert_eq!((row(&book, "2026-12-29"), owed(&book)), (Some(6_483), 0));
	assert_eq!(offers(&book), [on("2026-12-29", 0)]);
	clear(&mut book, "2026-11-30");
	assert_eq!((offers(&book), owed(&book)), (vec![], 0));
}

/// INT-4.1h: 439 is 2 of 31 days. The row for December holds all of a month that
/// interest already paid, so clearing it makes none of those days due again.
#[test]
fn a_cleared_row_for_a_paid_month_offers_none_of_its_days_after_a_typed_figure() {
	for cleared in [false, true] {
		let mut book = nobody_pays(true, "2027-02-04");
		pays(&mut book, "2026-12-21", 1, 5_860);
		pays(&mut book, "2026-12-22", 0, 940);
		says_unpaid(&mut book, 1);
		uses_all(&mut book);
		let whole = owed(&book);
		pays(&mut book, "2026-12-02", whole, 0);
		let moved = stretch("2026-11-18", Some("2027-01-02"));
		set_span(&mut book, Some("2026-11-01"), Some(moved)).unwrap();
		run(&mut book, "2027-02-04");
		if cleared {
			clear(&mut book, "2027-01-01");
		}
		assert_eq!(row(&book, "2027-01-02"), Some(439));
		let mut offers = offers(&book).into_iter();
		assert_eq!(offers.find(|one| one.0 == "2027-01-02"), None, "{cleared}");
	}
}

/// INT-4.1h: the same after a payoff entered late, with 22 of 31 days, 4826.
#[test]
fn a_cleared_row_for_a_paid_month_offers_none_of_its_days_after_a_late_payoff() {
	let mut book = nobody_pays(true, "2027-02-04");
	pays(&mut book, "2026-12-03", 1, 5_246);
	pays(&mut book, "2026-12-04", 0, 1_554);
	uses_all(&mut book);
	let whole = owed(&book);
	pays(&mut book, "2026-12-02", whole, 0);
	let moved = stretch("2026-11-24", Some("2027-01-22"));
	set_span(&mut book, Some("2026-11-01"), Some(moved)).unwrap();
	run(&mut book, "2027-02-04");
	for cleared in [false, true] {
		if cleared {
			clear(&mut book, "2027-01-01");
		}
		assert_eq!(row(&book, "2027-01-22"), Some(4_826));
		assert_eq!(offers(&book), []);
	}
}

/// INT-4.1h: a monthly row for a month a payment already covered holds all of
/// it, so clearing the row makes none of its days due again. The first is paid off
/// by 6800 more than was owed, and the second has its stretch moved. Neither
/// February row should be here (`known_limit_interest_after_an_overpaid_payoff_*`).
#[test]
fn a_row_for_a_month_already_paid_holds_all_of_it() {
	for (first, over, payoff, moved) in [
		("2027-01-14", 6_800, "2027-01-03", None),
		("2027-01-08", 0, "2027-01-02", Some("2026-12-02")),
	] {
		for cleared in [false, true] {
			let mut book = nobody_pays(true, "2027-02-04");
			pays(&mut book, first, 0, 6_800);
			uses_all(&mut book);
			let whole = owed(&book);
			pays(&mut book, payoff, whole + over, 0);
			if let Some(from) = moved {
				let moved = stretch(from, None);
				set_span(&mut book, Some("2026-11-01"), Some(moved)).unwrap();
			}
			run(&mut book, "2027-02-04");
			let left = owed(&book);
			if cleared {
				clear(&mut book, "2027-02-01");
			}
			for today in ["2027-03-02", "2027-04-02"] {
				run(&mut book, today);
				assert_eq!(owed(&book), left, "{first}, cleared {cleared}, {today}");
			}
		}
	}
}

/// INT-4.1h: the interest on Jan 14 doesn't come off the row it is for. `right` is
/// what that row should be. Typing it over the row, or deleting the row when there
/// should be none, stays.
#[test]
fn known_limit_interest_after_an_overpaid_payoff_leaves_its_row_too_high() {
	for (monthly, over, interest, has, right) in [
		(true, 6_800, 6_800, 6_800, None),
		(true, 6_800, 3_000, 6_800, Some(3_800)),
		(true, 2_000, 6_000, 2_000, Some(800)),
		(false, 100, 6_800, 100, None),
	] {
		let end = if monthly { "2027-02-01" } else { "2027-01-31" };
		let whole = owed(&nobody_pays(monthly, "2027-01-20"));
		for (entered, interest_first, uses) in [
			("2027-01-20", false, true),
			("2027-01-20", true, true),
			("2027-02-04", false, true),
			("2027-02-04", false, false),
		] {
			let mut book = nobody_pays(monthly, entered);
			if interest_first {
				pays(&mut book, "2027-01-14", 0, interest);
			}
			pays(&mut book, "2027-01-03", whole + over, 0);
			if !interest_first {
				pays(&mut book, "2027-01-14", 0, interest);
			}
			let case = format!("{monthly} {over} {interest}, {entered} {interest_first} {uses}");
			// A row booked before the payoff is offered what is too high here first.
			if uses {
				uses_all(&mut book);
				stays_too_high(&mut book, end, (has, has - over), &case);
			}
			corrected(&mut book, end, (right, right.unwrap_or(0) - over), &case);
		}
	}
}

/// The same once moving the stretch takes 13600 of rows out: the interest on Jan 8
/// is January's, so -13600 with no February row is right.
#[test]
fn known_limit_interest_after_a_payoff_a_moved_stretch_overpays_leaves_its_row() {
	for interest_first in [false, true] {
		let mut book = nobody_pays(true, "2027-01-20");
		let whole = owed(&book);
		if interest_first {
			pays(&mut book, "2027-01-08", 0, 6_800);
		}
		pays(&mut book, "2027-01-02", whole, 0);
		if !interest_first {
			pays(&mut book, "2027-01-08", 0, 6_800);
		}
		let moved = stretch("2026-12-02", None);
		set_span(&mut book, Some("2026-11-01"), Some(moved)).unwrap();
		let case = format!("{interest_first}");
		stays_too_high(&mut book, "2027-02-01", (6_800, -6_800), &case);
		corrected(&mut book, "2027-02-01", (None, -13_600), &case);
	}
}

fn stays_too_high(book: &mut Book, end: &str, (has, left): (i64, i64), case: &str) {
	for today in ["2027-02-04", "2027-03-02", "2027-04-02"] {
		run(book, today);
		assert_eq!((row(book, end), owed(book)), (Some(has), left), "{case}");
		assert_eq!(offers(book), [], "{case}");
	}
	book.today = day("2027-02-04");
}

fn corrected(book: &mut Book, end: &str, (right, left): (Option<i64>, i64), case: &str) {
	match right {
		Some(amount) => retype(book, end, amount),
		None => {
			let period = &book.data().interest_periods[&(loan(), day(end))];
			let row = book.data().interest_row(period).unwrap().id.clone();
			book.act(|data, _, _| transactions::delete(data, &row))
				.unwrap();
		}
	}
	let rows = added(book);
	for today in [
		"2027-02-04",
		"2027-02-05",
		"2027-03-02",
		"2027-04-02",
		"2027-05-02",
	] {
		run(book, today);
		assert_eq!((added(book), owed(book)), (rows.clone(), left), "{case}");
		assert_eq!(offers(book), [], "{case}");
	}
	assert_eq!(row(book, end), right, "{case}");
}

/// The entry of the figure typed can be offered another amount too. It should
/// stay at 2.
#[test]
fn known_limit_a_moved_stretch_offers_a_typed_entry_at_0_with_a_cleared_row() {
	for (cleared, comes_to) in [(false, None), (true, Some(0))] {
		let mut book = nobody_pays(true, "2027-02-04");
		pays(&mut book, "2026-11-16", 0, 1);
		let whole = owed(&book);
		pays(&mut book, "2026-11-18", whole, 0);
		let whole = owed(&book) + 1;
		pays(&mut book, "2026-11-01", whole, 0);
		says_unpaid(&mut book, 2);
		let moved = stretch("2026-11-17", None);
		set_span(&mut book, Some("2026-11-01"), Some(moved)).unwrap();
		run(&mut book, "2027-02-04");
		if cleared {
			clear(&mut book, "2026-12-01");
		}
		let offers = offers(&book).into_iter().find(|one| one.0 == "2026-11-18");
		assert_eq!(
			(typed(&book), offers.map(|one| one.1)),
			(vec![on("2026-11-18", 2)], comes_to)
		);
	}
}

/// A payoff of principal alone beside a figure typed for its loan can change with
/// a cleared row too. For the first two cases the spec doesn't say which is right.
/// In the last, 6004 is wrong whether the row is cleared or not: nothing should be
/// offered, and Keep is the right answer.
#[test]
fn known_limit_a_payoff_of_principal_beside_a_typed_figure_changes_with_a_cleared_row() {
	for (cleared, left) in [(false, 1_291), (true, 1_293)] {
		let mut book = nobody_pays(true, "2027-02-04");
		pays(&mut book, "2027-01-02", 1_294, 1_711);
		says_unpaid(&mut book, 5_090);
		uses_all(&mut book);
		let whole = owed(&book);
		pays(&mut book, "2026-11-01", whole - 3_796, 0);
		let whole = owed(&book);
		pays(&mut book, "2027-01-03", whole - 3_798, 0);
		if cleared {
			clear(&mut book, "2027-01-01");
		}
		assert_eq!(offers(&book), [on("2027-02-01", left)], "{cleared}");
	}
	for (cleared, entry) in [(false, 9), (true, 6)] {
		let mut book = nobody_pays(false, "2027-02-04");
		pays(&mut book, "2027-01-11", 0, 1);
		says_unpaid(&mut book, 15_873);
		let whole = owed(&book);
		pays(&mut book, "2027-01-12", whole - 8, 0);
		let whole = owed(&book);
		pays(&mut book, "2026-11-30", whole, 0);
		if cleared {
			clear(&mut book, "2027-01-31");
		}
		assert_eq!(offers(&book), [on("2027-01-11", entry)], "{cleared}");
	}
	for cleared in [false, true] {
		let mut book = nobody_pays(true, "2027-02-04");
		pays(&mut book, "2026-11-17", 0, 2_930);
		pays(&mut book, "2026-11-05", 796, 3_870);
		uses_all(&mut book);
		let whole = owed(&book) + 1;
		pays(&mut book, "2026-11-02", whole, 0);
		says_unpaid(&mut book, 1);
		if cleared {
			clear(&mut book, "2026-12-01");
		}
		assert_eq!(offers(&book), [on("2027-02-01", 6_004)], "{cleared}");
	}
}

/// INT-4.1h: Use can move a little at a time between a row and a typed figure's
/// entry, when payments are entered after the rows they lower. It ends, and so
/// does Keep, with one press for each offer.
#[test]
fn known_limit_use_takes_many_steps_beside_payments_entered_late() {
	let two_payoffs = || {
		let mut book = nobody_pays(true, "2027-02-04");
		pays(&mut book, "2026-12-02", 0, 1);
		says_unpaid(&mut book, 13_593);
		let whole = owed(&book);
		pays(&mut book, "2027-01-02", whole - 10, 0);
		let whole = owed(&book);
		pays(&mut book, "2026-11-02", whole, 40);
		book
	};
	let one_payoff = || {
		let mut book = nobody_pays(true, "2027-02-04");
		let first = stretch("2026-11-05", Some("2026-12-18"));
		set_span(&mut book, Some("2026-11-01"), Some(first)).unwrap();
		run(&mut book, "2027-02-04");
		pays(&mut book, "2026-11-05", 0, 2_060);
		pays(&mut book, "2026-12-02", 0, 2_810);
		says_unpaid(&mut book, 6_801);
		let whole = owed(&book);
		pays(&mut book, "2026-12-03", whole, 0);
		book
	};
	let mut book = two_payoffs();
	assert_eq!((uses_each(&mut book), owed(&book)), (41, 2));
	let mut book = two_payoffs();
	assert_eq!((keeps_all(&mut book), owed(&book)), (2, 3));

	let mut book = one_payoff();
	assert_eq!((uses_each(&mut book), owed(&book)), (100, 0));
	let mut book = one_payoff();
	assert_eq!((keeps_all(&mut book), owed(&book)), (1, 0));
}

/// None of these should be offered. Use on the typed entry changes nothing, Use on
/// a row leaves the loan below 0, and Keep on any one of them ends them all.
#[test]
fn known_limit_use_can_change_nothing_after_a_retyped_and_reconciled_row() {
	let typed_late = || {
		let mut book = nobody_pays(false, "2027-02-04");
		let whole = owed(&book);
		pays(&mut book, "2026-12-28", whole - 2_755, 1);
		retype(&mut book, "2026-11-30", 11_631);
		let row = book.data().added_interest_rows().map(|one| one.row);
		let row = row.min_by_key(|row| row.date).unwrap().clone();
		let row = Transaction {
			cleared: true,
			reconciled: true,
			..row
		};
		book.act(|_, _, _| Ok(vec![Row::Transaction(row.clone())]))
			.unwrap();
		says_unpaid(&mut book, 2);
		let whole = owed(&book);
		pays(&mut book, "2027-02-04", whole, 0);
		book
	};
	let (entry, december, january) = (
		on("2026-12-28", 0),
		on("2026-12-31", 6_181),
		on("2027-01-31", 0),
	);
	let all = vec![entry.clone(), december.clone(), january];
	assert_eq!(offers(&typed_late()), all);
	for (at, left, still) in [
		(0, 0, all),
		(1, -749, vec![]),
		(2, -6_930, vec![entry, december]),
	] {
		let mut used = typed_late();
		let before = added(&used);
		use_one(&mut used, at);
		assert_eq!((owed(&used), offers(&used)), (left, still), "{at}");
		assert_eq!(added(&used) == before, at == 0);
		let mut kept = typed_late();
		keep_one(&mut kept, at);
		assert_eq!((owed(&kept), offers(&kept)), (0, vec![]), "{at}");
		assert_eq!(added(&kept), before);
	}
}

/// INT-11.1: a figure typed again after a later payment is a new one for that
/// day. What is still unpaid of the first counts toward it.
#[test]
fn a_figure_typed_again_after_a_payment_adds_what_is_not_unpaid_already() {
	for (moves, principal, first, shown, second, balance) in [
		(false, Err(6_846), 0, 0, 6_447, 13_293),
		(true, Err(6_846), 4_643, 0, 6_447, 7_875),
		(true, Ok(10_000), 4_643, 2_914, 3_533, 1_208_683),
	] {
		let mut book = nobody_pays(false, "2027-02-04");
		pays(&mut book, "2026-12-18", 0, 3_338);
		says_unpaid(&mut book, 6_447);
		let all_but = |left: i64| owed(&book) - left;
		let principal = principal.unwrap_or_else(all_but);
		pays(&mut book, "2027-01-01", principal, 0);
		if moves {
			let moved = stretch("2026-11-25", Some("2027-01-10"));
			set_span(&mut book, Some("2026-11-01"), Some(moved)).unwrap();
			run(&mut book, "2027-02-04");
		}
		let entry = |on_day: &str, amount: i64| (amount > 0).then(|| on(on_day, amount));
		let mut entries: Vec<_> = entry("2026-12-18", first).into_iter().collect();
		assert_eq!(typed(&book), entries);
		assert_eq!(says(&book), shown);

		let planned = plan(&book, |details| details.unpaid = Some(cents(6_447))).unwrap();
		let (_, changes) = with_changes(&book, &planned);
		let named: Vec<_> = changes
			.added
			.iter()
			.map(|one| (one.on, one.amount))
			.collect();
		assert_eq!(named, [(day("2027-01-01"), cents(second))]);
		says_unpaid(&mut book, 6_447);
		entries.extend(entry("2027-01-01", second));
		assert_eq!(typed(&book), entries);
		assert_eq!(owed(&book), balance);
	}
}

/// INT-4.1h: with no row for them yet, the days before a payoff of principal
/// alone stay unpaid, since what it paid of them shows in the balance.
#[test]
fn a_payoff_of_principal_leaves_days_in_no_row_unpaid() {
	let mut book = nobody_pays(false, "2026-12-15");
	pays(&mut book, "2026-12-10", 1_208_707, 0);
	assert_eq!((owed(&book), unpaid(&book)), (-2_000, 2_012));
	run(&mut book, "2027-01-02");
	assert_eq!((row(&book, "2026-12-31"), owed(&book)), (Some(2_012), 12));
}

/// INT-4.1h: a payment made when nothing is owed gives nothing back, and leaves
/// what a payoff before it did.
#[test]
fn a_payment_with_nothing_owed_settles_nothing() {
	let mut book = nobody_pays(true, "2026-12-15");
	let whole = owed(&book);
	pays(&mut book, "2026-12-10", whole + 2_000, 3_000);
	pays(&mut book, "2026-12-12", 500, 1_000);
	assert_eq!((owed(&book), unpaid(&book)), (-2_500, 0));
	run(&mut book, "2027-02-02");
	let rows = [
		on("2026-11-01", 6_800),
		on("2026-12-01", 6_800),
		on("2027-01-01", 2_000),
	];
	assert_eq!((added(&book), owed(&book)), (rows.to_vec(), -500));
}

/// INT-4.1h: a payment after a payoff gives a row back no more than was still
/// owed, less its own interest.
#[test]
fn a_payment_after_a_payoff_gives_back_what_was_left_less_its_interest() {
	for (interest, january) in [(1, 6_799), (1_000, 5_800)] {
		let mut book = nobody_pays(true, "2027-01-10");
		pays(&mut book, "2026-12-16", 5_000, interest);
		let whole = owed(&book);
		pays(&mut book, "2026-12-07", whole, 0);
		assert_eq!(offers(&book), [on("2027-01-01", january)]);
		uses_all(&mut book);
		assert_eq!((offers(&book), owed(&book)), (vec![], -interest));
	}
}

/// INT-11.1: what is still owing of a typed figure doesn't stop a payoff taking
/// the month in progress.
#[test]
fn a_payoff_takes_the_month_beside_a_typed_figure() {
	let mut book = owing("2026-11-01", AccountLabel::AutoLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.payment_day = Some(1);
		details.last_payment = Some(day("2026-11-01"));
		details.unpaid = Some(cents(500));
		by_month(details);
	});
	run(&mut book, "2026-11-10");
	pays(&mut book, "2026-11-10", 1_200_000, 1);
	borrow(&mut book, "2026-12-01", 100_000);
	for (today, all) in [("2026-12-01", 0), ("2027-01-01", 567)] {
		run(&mut book, today);
		assert_eq!((owed(&book), unpaid(&book)), (100_000, all), "{today}");
	}
}

/// INT-11.1: a figure typed for a loan never paid is from before its first day's
/// payments, so a payoff that day gives its entry back what it paid of it.
#[test]
fn a_payoff_on_the_first_day_keeps_the_entry_it_paid() {
	for interest in [0, 1] {
		let mut book = added_on("2026-11-01", AccountLabel::AutoLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.payment_day = Some(1);
		});
		run(&mut book, "2027-01-10");
		set_span(&mut book, None, Some(stretch("2026-11-20", None))).unwrap();
		run(&mut book, "2027-01-10");
		says_unpaid(&mut book, 500);
		let rows = [
			on("2026-11-20", 500),
			on("2026-11-30", 6_707),
			on("2026-12-31", 6_930),
		];
		assert_eq!(added(&book), rows);
		pays(&mut book, "2026-11-01", 1_214_137, interest);
		assert_eq!((added(&book), offers(&book)), (rows.to_vec(), vec![]));
		assert_eq!((owed(&book), unpaid(&book)), (0, 0), "{interest}");
	}
}

/// INT-4.1h: a payoff from before a typed figure's day paid none of it, so its
/// entry falls when a later payment covers it.
#[test]
fn a_payoff_before_a_typed_figure_keeps_no_entry_of_it() {
	for over in [0, 2_000] {
		let mut book = owing("2026-11-01", AccountLabel::AutoLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.payment_day = Some(1);
			details.last_payment = Some(day("2026-11-01"));
			by_month(details);
		});
		run(&mut book, "2027-01-10");
		pays(&mut book, "2026-11-20", 1_200_000 + over, 0);
		borrow(&mut book, "2026-12-01", 100_000);
		pays(&mut book, "2026-12-10", 500, 0);
		says_unpaid(&mut book, 3_000);
		set_span(&mut book, None, Some(stretch("2026-12-20", None))).unwrap();
		run(&mut book, "2027-01-10");
		assert_eq!(
			(typed(&book), offers(&book)),
			(vec![on("2026-12-20", 3_000)], vec![])
		);
		pays(&mut book, "2026-12-15", 1_000, 0);
		assert_eq!(offers(&book), [on("2026-12-20", 0)], "{over}");
	}
}

/// INT-4.1: a stretch that starts inside a month still adds all of it, whatever
/// interest the payoff after it has.
#[test]
fn a_stretch_moved_into_a_paid_off_month_keeps_its_row() {
	for interest in [0, 1] {
		for cleared in [false, true] {
			let mut book = owing("2026-11-01", AccountLabel::AutoLoan, 1_200_000);
			save(&mut book, |details| {
				details.rate_e8 = Some(RATE);
				details.payment_day = Some(1);
				details.paying = not_since("2026-11-01");
				by_month(details);
			});
			run(&mut book, "2027-02-04");
			pays(&mut book, "2027-01-01", 0, 1);
			says_unpaid(&mut book, 3_510);
			uses_all(&mut book);
			let whole = owed(&book);
			pays(&mut book, "2027-01-02", whole, interest);
			let later = stretch("2026-12-16", None);
			set_span(&mut book, Some("2026-11-01"), Some(later)).unwrap();
			run(&mut book, "2027-02-04");
			if cleared {
				clear(&mut book, "2027-01-01");
			}
			let rows = [on("2027-01-01", 6_799), on("2027-02-01", 6_800)];
			assert_eq!((added(&book), offers(&book)), (rows.to_vec(), vec![]));
		}
	}
}

/// INT-4.2: interest beyond what a payoff settles prepays no month of what is
/// borrowed after it.
#[test]
fn extra_interest_in_a_payoff_prepays_nothing() {
	let mut book = owing("2026-11-01", AccountLabel::AutoLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.payment_day = Some(1);
		details.last_payment = Some(day("2026-11-01"));
		by_month(details);
	});
	run(&mut book, "2026-11-07");
	pays(&mut book, "2026-11-04", 1_200_000, 7_233);
	borrow(&mut book, "2026-11-07", 100_000);
	for (today, all) in [
		("2026-12-01", 0),
		("2027-01-01", 567),
		("2027-02-01", 1_134),
	] {
		run(&mut book, today);
		assert_eq!((owed(&book), unpaid(&book)), (100_000, all), "{today}");
	}
}

/// INT-4.2: a lender can bill the last interest after the balance is paid, and
/// whatever it is, nothing is unpaid then.
#[test]
fn interest_recorded_once_nothing_is_owed_settles_everything() {
	let paid_off = |typed: Option<i64>| {
		let mut book = owing("2026-11-01", AccountLabel::AutoLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.payment_day = Some(1);
			details.last_payment = Some(day("2026-11-01"));
			details.unpaid = typed.map(cents);
			by_month(details);
		});
		run(&mut book, "2026-11-10");
		pays(&mut book, "2026-11-10", 1_200_000, 0);
		book
	};
	let mut book = paid_off(None);
	run(&mut book, "2026-12-01");
	assert_eq!((owed(&book), unpaid(&book)), (0, 6_800));
	for typed in [None, Some(3_000)] {
		for (on, interest) in [
			("2026-11-11", 6_800),
			("2026-12-11", 6_800),
			("2026-11-11", 2_236),
			("2026-11-11", 10_000),
		] {
			let mut book = paid_off(typed);
			run(&mut book, on);
			pays(&mut book, on, 0, interest);
			for today in ["2026-12-11", "2027-01-01", "2027-03-20"] {
				run(&mut book, today);
				let case = format!("{typed:?} {interest} on {on}, {today}");
				assert_eq!((owed(&book), unpaid(&book)), (0, 0), "{case}");
				assert_eq!(added(&book), [], "{case}");
			}
		}
	}
}

/// INT-4.2: a payment is asked for what its day's payments come to as one, less
/// the interest the others have, so extra principal entered first hides nothing.
#[test]
fn a_second_payment_of_a_day_is_asked_for_what_the_first_left() {
	for (monthly, last, on, first, fills) in [
		(true, "2026-12-01", "2027-01-01", (10_000, 0), Some(6_800)),
		(
			true,
			"2026-12-01",
			"2027-01-01",
			(10_000, 1_000),
			Some(5_800),
		),
		(true, "2026-12-01", "2027-01-01", (10_000, 6_800), None),
		(false, "2026-12-10", "2027-01-10", (10_000, 0), Some(6_930)),
		(
			false,
			"2026-12-10",
			"2027-01-10",
			(10_000, 1_000),
			Some(5_930),
		),
		(false, "2026-12-10", "2027-01-10", (0, 1_000), Some(5_930)),
	] {
		let mut book = owing(last, AccountLabel::AutoLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.payment_day = Some(1);
			details.last_payment = Some(day(last));
			if monthly {
				by_month(details);
			}
		});
		run(&mut book, on);
		let filled = |book: &Book| preview(book, on, 45_000, 0).interest.map(|of| of.minor());
		let missing = |book: &Book| {
			let linked = LinkedRows::new(book.data());
			let facts = veritas_rules::LoanFacts::new(&linked, &loan(), book.today).unwrap();
			facts.missing_interest(|_| true).unwrap().len()
		};
		pays(&mut book, on, first.0, first.1);
		assert_eq!(filled(&book), fills, "{monthly} {first:?}");
		assert_eq!(missing(&book), usize::from(first.1 == 0));
		if let Some(fills) = fills {
			pays(&mut book, on, 45_000 - fills, fills);
			assert_eq!((filled(&book), missing(&book)), (None, 0));
			assert_eq!(unpaid(&book), 0);
		}
	}
}

/// INT-4.2: on a monthly loan they are one payment on any other day too, and
/// what one of interest alone leaves counts toward the next month.
#[test]
fn payments_of_one_day_pay_their_months_as_one() {
	for (paid_through, on, payments, left, due_on, due) in [
		(
			"2026-11-01",
			"2027-01-10",
			&[(1_000, 6_800)][..],
			8_812,
			"2027-02-01",
			13_600,
		),
		(
			"2026-11-01",
			"2027-01-10",
			&[(1_000, 0), (0, 6_800)],
			8_812,
			"2027-02-01",
			13_600,
		),
		(
			"2026-11-01",
			"2027-01-10",
			&[(1_000, 3_400), (0, 3_400)],
			8_812,
			"2027-02-01",
			13_600,
		),
		(
			"2026-12-01",
			"2027-01-20",
			&[(1_000, 6_800), (0, 1_000)],
			5_800,
			"2027-02-01",
			5_800,
		),
	] {
		for reversed in [false, true] {
			let mut book = owing(paid_through, AccountLabel::AutoLoan, 1_200_000);
			save(&mut book, |details| {
				details.rate_e8 = Some(RATE);
				details.payment_day = Some(1);
				details.last_payment = Some(day(paid_through));
				by_month(details);
			});
			run(&mut book, on);
			let mut payments = payments.to_vec();
			if reversed {
				payments.reverse();
			}
			for (principal, interest) in &payments {
				pays(&mut book, on, *principal, *interest);
			}
			let case = format!("{on} {payments:?}");
			assert_eq!((owed(&book), unpaid(&book)), (1_199_000, left), "{case}");
			run(&mut book, due_on);
			assert_eq!(unpaid(&book), due, "{case}");
		}
	}
}

/// The same with both months in the balance. Interest pays nothing off, so only
/// principal for all of it is a payoff, and interest that is in the balance
/// already is for no later month.
#[test]
fn a_payoff_of_months_in_the_balance_takes_the_next_one_too() {
	for (principal, interest, balance, due, warned) in [
		(1_213_600, 1, 0, [0, 0, 0], None),
		(1_213_600, 0, 0, [6_800, 6_800, 6_800], None),
		(1_200_000, 1, 13_600, [6_800, 6_877, 6_954], None),
		(
			1_200_000,
			13_600,
			13_600,
			[6_800, 6_877, 6_954],
			Some((13_600, 0)),
		),
	] {
		let mut book = two_months_unpaid(true);
		let rows = [on("2026-12-01", 6_800), on("2027-01-01", 6_800)];
		assert_eq!((added(&book), owed(&book)), (rows.to_vec(), 1_213_600));
		let case = format!("{principal} {interest}");
		assert_eq!(
			twice(&book, "2027-01-10", principal, interest),
			warned,
			"{case}"
		);
		pays(&mut book, "2027-01-10", principal, interest);
		assert_eq!((offers(&book), owed(&book)), (vec![], balance), "{case}");
		for (today, due) in ["2027-02-01", "2027-03-01", "2027-04-01"]
			.into_iter()
			.zip(due)
		{
			run(&mut book, today);
			let entries = (added(&book), offers(&book));
			assert_eq!(entries, (rows.to_vec(), vec![]), "{case} {today}");
			assert_eq!(unpaid(&book), due, "{case} {today}");
		}
	}
}

/// INT-4.2: a second installment paid with the first settles the next month,
/// unless interest in the balance is still unpaid. Then it is counted twice.
#[test]
fn two_installments_at_once_beside_interest_in_the_balance() {
	for (not_paid, first, interest, warned, due) in [
		(false, 0, 13_600, None, 0),
		(true, 13_600, 13_600, None, 0),
		(true, 0, 13_600, Some((6_800, 6_800)), 6_727),
		(true, 0, 6_800, None, 6_689),
	] {
		let principal = 40_000 - interest;
		let mut book = two_months_unpaid(not_paid);
		if first > 0 {
			pays(&mut book, "2027-01-10", first, 0);
		} else if !not_paid {
			pays(&mut book, "2027-01-10", 0, 13_600);
		}
		run(&mut book, "2027-02-01");
		let case = format!("{not_paid} {first} {interest}");
		assert_eq!(unpaid(&book), 6_800, "{case}");
		let found = twice(&book, "2027-02-01", principal, interest);
		assert_eq!(found, warned, "{case}");
		pays(&mut book, "2027-02-01", principal, interest);
		assert_eq!(unpaid(&book), 0, "{case}");
		run(&mut book, "2027-03-01");
		assert_eq!((unpaid(&book), offers(&book)), (due, vec![]), "{case}");
	}
}

/// Whole months in a cleared or retyped row that are due by a figure's day are
/// still unpaid, as they are in one of ours.
#[test]
fn a_row_of_two_months_splits_at_a_figure_between_them() {
	let start = "2026-11-01";
	for answers in ["", "clears", "retypes"] {
		let mut book = owing(start, AccountLabel::AutoLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.payment_day = Some(1);
			details.paying = not_since(start);
			by_month(details);
		});
		run(&mut book, "2027-02-04");
		says_unpaid(&mut book, 6_801);
		let whole = owed(&book);
		pays(&mut book, "2026-11-02", whole, 0);
		set_span(&mut book, Some(start), Some(stretch("2026-12-02", None))).unwrap();
		let rows = [
			on("2026-12-02", 1),
			on("2027-01-01", 6_800),
			on("2027-02-01", 6_800),
		];
		assert_eq!((added(&book), says(&book)), (rows.to_vec(), 6_800));
		match answers {
			"clears" => clear(&mut book, "2027-01-01"),
			"retypes" => {
				retype(&mut book, "2027-01-01", 6_799);
				retype(&mut book, "2027-01-01", 6_800);
			}
			_ => {}
		}
		assert_eq!(
			(added(&book), says(&book)),
			(rows.to_vec(), 6_800),
			"{answers}"
		);
		assert_eq!(offers(&book), vec![], "{answers}");
	}
}

fn date_after(start: &str, days: i64) -> String {
	let start = day(start).naive();
	CivilDate::from(start + chrono::Days::new(days.unsigned_abs())).to_string()
}

/// Whether rows come to the same but for 1. An answered row's own figure was
/// rounded when it was added, and the days a payment or a typed figure splits it
/// at are worked out from that instead of from the whole, so what is left for
/// another row can round the other way.
fn are_near<Key: PartialEq>(one: &[(Key, i64)], other: &[(Key, i64)]) -> bool {
	let of = |rows: &[(Key, i64)], key: &Key| {
		rows.iter().find(|row| row.0 == *key).map_or(0, |row| row.1)
	};
	let mut rows = one.iter().chain(other);
	rows.all(|(key, _)| of(one, key).abs_diff(of(other, key)) <= 1)
}

fn payment_row(book: &Book, before: &[Transaction]) -> Transaction {
	let new = book.data().transactions.values().filter(|row| {
		row.account == loan()
			&& row.transfer.is_some()
			&& !before.iter().any(|old| old.id == row.id)
	});
	new.max_by_key(|row| row.date).unwrap().clone()
}

type Moved = Option<(i64, Option<i64>)>;

/// A loan nobody pays from November 1, with what is recorded and changed on it
/// afterwards. Days count from then.
#[derive(Clone, Debug)]
struct History {
	monthly: bool,
	/// Principal and interest on a day.
	paid: Vec<(i64, i64, i64)>,
	/// Interest on a day, and principal beside the whole balance.
	off: Vec<(i64, i64, i64)>,
	figure: Option<i64>,
	figure_after: Option<i64>,
	moved: Moved,
	settled: bool,
	moves_first: bool,
}

fn histories() -> impl Strategy<Value = History> {
	let or_none = |most: i64| prop_oneof![Just(0i64), 0..most];
	let paid = collection::vec((0..90i64, or_none(5_000), 0..8_000i64), 0..4);
	let beside = prop_oneof![Just(0i64), -9_000..9_000i64];
	let off = collection::vec((0..90i64, or_none(9_000), beside), 0..3);
	let figures = (option::of(0..20_000i64), option::of(0..20_000i64));
	let moved = option::of((0..60i64, option::of(5..60i64)));
	let flags = any::<(bool, bool, bool)>();
	let all = (paid, off, figures, moved, flags);
	all.prop_map(|(paid, off, figures, moved, flags)| History {
		monthly: flags.0,
		paid,
		off,
		figure: figures.0,
		figure_after: figures.1,
		moved,
		settled: flags.1,
		moves_first: flags.2,
	})
}

impl History {
	const START: &str = "2026-11-01";

	/// Every payoff with some interest.
	fn with_interest_in_payoffs(&self, all: bool) -> Self {
		let least = i64::from(all);
		let off = self.off.iter();
		let off = off.map(|(at, interest, beside)| (*at, (*interest).max(least), *beside));
		History {
			off: off.collect(),
			..self.clone()
		}
	}

	fn book(&self) -> Book {
		let start = Self::START;
		let mut book = owing(start, AccountLabel::AutoLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.payment_day = Some(1);
			details.paying = not_since(start);
			if self.monthly {
				by_month(details);
			}
		});
		run(&mut book, &date_after(start, 95));
		self.moves(&mut book, self.moves_first);
		for (at, principal, interest) in &self.paid {
			if principal + interest > 0 {
				pays(&mut book, &date_after(start, *at), *principal, *interest);
			}
		}
		types(&mut book, self.figure);
		if self.settled {
			uses_all(&mut book);
		}
		for (at, interest, beside) in &self.off {
			let principal = owed(&book) + beside;
			if principal > 0 {
				pays(&mut book, &date_after(start, *at), principal, *interest);
			}
		}
		types(&mut book, self.figure_after);
		self.moves(&mut book, !self.moves_first);
		book
	}

	fn moves(&self, book: &mut Book, now: bool) {
		let Some((at, long)) = self.moved.filter(|_| now) else {
			return;
		};
		let until = long.map(|long| date_after(Self::START, at + long));
		let new = stretch(&date_after(Self::START, at), until.as_deref());
		if set_span(book, Some(Self::START), Some(new)).is_ok() {
			run(book, &date_after(Self::START, 95));
		}
	}
}

fn types(book: &mut Book, figure: Option<i64>) {
	let Some(figure) = figure else {
		return;
	};
	if plan(book, |details| details.unpaid = Some(cents(figure))).is_ok() {
		says_unpaid(book, figure);
	}
}

proptest::proptest! {
	#![proptest_config(random::same_cases())]

	/// Using every offer never leaves the loan overpaid unless the person paid
	/// more than there was, and a payoff taken back brings back what was there.
	/// Once nothing is owed, a payment lowers the balance by its principal and
	/// changes no row.
	#[test]
	fn a_payoff_never_overpays_and_can_be_taken_back(
		monthly: bool,
		paid in proptest::collection::vec((0..60i64, 0..5_000i64, 0..5_000i64), 0..3),
		(at, interest, today) in (1..90i64, 0..12_000i64, 0..60i64),
		cleared in proptest::option::of(0..4usize),
		waits: bool,
		again in (1..60i64, 1..5_000i64, 0..5_000i64),
	) {
		let start = "2026-11-02";
		let mut book = owing(start, AccountLabel::AutoLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.payment_day = Some(1);
			details.paying = not_since(start);
			if monthly {
				by_month(details);
			}
		});
		let mut paid = paid;
		paid.sort_unstable();
		let latest = paid.last().map_or(0, |paid| paid.0).max(at + today);
		// What was paid after a payoff is an overpayment.
		let after = paid.iter().filter(|paid| paid.0 > at);
		let over: i64 = after.map(|paid| paid.1 + paid.2).sum();
		for (on, principal, interest) in paid {
			let on = date_after(start, on);
			run(&mut book, &on);
			if principal + interest > 0 {
				pays(&mut book, &on, principal, interest);
			}
		}
		uses_all(&mut book);
		run(&mut book, &date_after(start, latest));
		if waits && !added(&book).is_empty() {
			let last = added(&book).pop().unwrap();
			if last.0 > date_after(start, 60) {
				book.undo();
			}
		}
		uses_all(&mut book);
		if let Some(nth) = cleared {
			let ends: Vec<_> = added(&book).into_iter().map(|row| row.0).collect();
			if !ends.is_empty() {
				clear(&mut book, &ends[nth % ends.len()]);
			}
		}
		let state = |book: &Book| (added(book), offers(book), waiting(book), says(book));
		let before = state(&book);
		let whole = owed(&book);
		let known: Vec<Transaction> = book.data().transactions.values().cloned().collect();
		let on = date_after(start, at);
		pays(&mut book, &on, whole, interest);
		let payoff = payment_row(&book, &known);

		let mut used = Book::with(&book.today.to_string(), |data| data.clone_from(book.data()));
		uses_all(&mut used);
		proptest::prop_assert!(owed(&used) >= -over, "{} owed", owed(&used));
		if over == 0 && interest > 0 {
			proptest::prop_assert_eq!(owed(&used), 0);
		}
		let later = date_after(start, latest + 70);
		run(&mut used, &later);
		uses_all(&mut used);
		while first_waiting(&used).is_some() {
			adds_first(&mut used);
		}
		proptest::prop_assert!(owed(&used) >= -over, "{} owed later", owed(&used));
		let (rows, left) = (added(&used), owed(&used));
		if left <= 0 {
			let (days, principal, beside) = again;
			let beside = if interest > 0 { beside } else { 0 };
			pays(&mut used, &date_after(start, latest + days), principal, beside);
			proptest::prop_assert_eq!(offers(&used), vec![]);
			proptest::prop_assert_eq!((added(&used), owed(&used)), (rows, left - principal));
		}

		book.undo();
		proptest::prop_assert_eq!(state(&book), before.clone());
		book.bus.redo().unwrap();
		book.act(|data, _, _| transactions::delete(data, &payoff.id)).unwrap();
		proptest::prop_assert_eq!(state(&book), before);
	}

	/// A payoff of principal alone, up to the interest built since the last row,
	/// comes to the same whether that is in a row yet or not, whatever is paid
	/// after it or borrowed of what it left over.
	#[test]
	fn a_payoff_of_principal_comes_to_the_same_before_its_row(
		monthly: bool,
		at in 1..29i64,
		of_unpaid in 0..101i64,
		lent in proptest::option::of((0..5i64, 1..101i64)),
		later in proptest::collection::vec((0..9i64, 0..9_000i64, 0..9_000i64), 0..3),
	) {
		let start = "2026-12-01";
		let mut early = nobody_pays(monthly, &date_after(start, at));
		let whole = owed(&early);
		let over = unpaid(&early) * of_unpaid / 100;
		let mut late = nobody_pays(monthly, "2027-01-15");
		for (book, is_early) in [(&mut early, true), (&mut late, false)] {
			let on = |days: i64| date_after(start, (at + days).min(30));
			pays(book, &on(0), whole + over, 0);
			if let Some((days, of_over)) = lent.filter(|_| over > 0) {
				if is_early {
					run(book, &on(days));
				}
				borrow(book, &on(days), (over * of_over / 100).max(1));
			}
			let mut later = later.clone();
			later.sort_unstable();
			for (days, principal, interest) in later {
				if principal + interest > 0 {
					let on = on(days + 5);
					if is_early {
						run(book, &on);
					}
					pays(book, &on, principal, interest);
				}
			}
			run(book, "2027-01-15");
			while first_waiting(book).is_some() {
				adds_first(book);
			}
			uses_all(book);
		}
		proptest::prop_assert_eq!(added(&early), added(&late));
		proptest::prop_assert_eq!((owed(&early), unpaid(&early)), (owed(&late), unpaid(&late)));
	}

	/// Clearing a row, or typing its own amount over it, moves no other row and
	/// no other offer. One offered another figure leaves the loan owing something
	/// else, which decides whether a later payment after a payoff, or one that
	/// isn't for the whole balance, pays the loan off, and what a payoff has left
	/// for the rest of a month a stretch ended in. Those are left out, and so is a
	/// stretch moved after a payoff entered late (`known_limit_*_late_payoff*`). With
	/// a figure typed, every payoff here has an interest part
	/// (`known_limit_a_payoff_of_principal_*`).
	#[test]
	fn an_answered_row_moves_no_other(
		history in histories(),
		nth in 0..9usize,
		retypes: bool,
	) {
		let History { paid, off, .. } = &history;
		let start = History::START;
		let is_typed = history.figure.or(history.figure_after).is_some();
		let is_moved_last = history.moved.is_some() && !history.moves_first;
		let first_off = off.iter().map(|one| one.0).min();
		let days = paid.iter().chain(off).map(|one| one.0);
		let later: Vec<_> = days.filter(|day| first_off.is_some_and(|first| *day > first)).collect();
		if is_moved_last && !later.is_empty() {
			return Ok(());
		}
		let ends_early = history.moved.is_some_and(|(_, long)| long.is_some());
		let whole: Vec<_> = off.iter().filter(|_| ends_early).map(|one| one.0).collect();
		let near: Vec<_> = off.iter().filter(|one| one.2 != 0).map(|one| one.0).collect();
		let mut book = history.with_interest_in_payoffs(is_typed).book();
		let rows: Vec<Transaction> = book.data().added_interest_rows().map(|one| one.row.clone()).collect();
		if rows.is_empty() {
			return Ok(());
		}
		let own = rows[nth % rows.len()].clone();
		let mut answered = Book::with(&book.today.to_string(), |data| data.clone_from(book.data()));
		let mut writes = |row: Transaction| answered.act(|_, _, _| Ok(vec![Row::Transaction(row.clone())])).unwrap();
		if retypes {
			writes(Transaction { amount: cents(own.amount.minor() - 1), ..own.clone() });
			writes(own.clone());
		} else {
			writes(Transaction { cleared: true, ..own.clone() });
		}
		let day_of = |at: i64| day(&date_after(start, at));
		let is_offered = {
			let linked = LinkedRows::new(book.data());
			let interest = InterestBook::new(&linked, book.today).unwrap();
			let revised = interest.revised(&loan()).unwrap();
			revised.iter().any(|found| found.row == own.id)
		};
		let payoffs = later.iter().chain(&near).chain(&whole);
		if is_offered && payoffs.clone().any(|day| day_of(*day) >= own.date) {
			return Ok(());
		}
		// What each other row comes to. What a row is off by is shared over its days,
		// so one cleared while it is offered another figure moves a figure typed for
		// a day inside it.
		let comes_to = |book: &Book| -> Vec<((CivilDate, Option<UnpaidFigureId>), i64)> {
			let linked = LinkedRows::new(book.data());
			let interest = InterestBook::new(&linked, book.today).unwrap();
			let revised = interest.revised(&loan()).unwrap();
			let rows = book.data().added_interest_rows().map(|one| one.row);
			let others = rows.filter(|row| row.id != own.id);
			let others = others.map(|row| {
				let typed = book.data().unpaid_figure_of(&row.id).map(|figure| figure.id.clone());
				let mut now = revised.iter().filter(|found| found.row == row.id);
				let now = now.find(|_| !is_offered || typed.is_none());
				((row.date, typed), now.map_or(row.amount, |found| found.now).minor())
			});
			others.collect()
		};
		// The figure it moves decides the same for the payments after that day.
		let own_days = book.data().interest_period_of(&own.id).map(|period| period.days());
		let mut inside = book.data().unpaid_of(&loan()).into_iter().map(|one| one.day);
		let inside = inside.find(|day| own_days.is_some_and(|own| own.from < *day && *day <= own.through));
		let is_after = |day: &i64| inside.is_some_and(|inside| day_of(*day) >= inside);
		if is_offered && payoffs.clone().any(is_after) {
			return Ok(());
		}
		let (was, now) = (comes_to(&book), comes_to(&answered));
		proptest::prop_assert!(are_near(&was, &now), "{:?} of {:?}: {:?} then {:?}", own.date, added(&book), was, now);
		if !is_offered {
			uses_all(&mut book);
			uses_all(&mut answered);
			let used = &book.data().transactions[&own.id];
			if !used.tombstone && used.amount == own.amount {
				let (was, now) = (comes_to(&book), comes_to(&answered));
				proptest::prop_assert!(are_near(&was, &now), "{:?} used: {:?} then {:?}", own.date, was, now);
			}
		}
	}

	/// INT-11.1: marking any row cleared or reconciled, and taking that back,
	/// changes no interest and no balance, then, with what is recorded next or
	/// once two more months end.
	#[test]
	fn a_cleared_row_changes_nothing_by_itself(
		history in histories(),
		nth in 0..9usize,
		reconciled: bool,
	) {
		let mut book = history.book();
		let today = book.today.to_string();
		run(&mut book, &today);
		let rows: Vec<_> = book.data().added_interest_rows().map(|one| one.row.id.clone()).collect();
		if rows.is_empty() {
			return Ok(());
		}
		let own = rows[nth % rows.len()].clone();
		let before = (added(&book), owed(&book));
		let months_on = |book: &Book| {
			let mut later = Book::with(&today, |data| data.clone_from(book.data()));
			[31, 62].map(|days| {
				run(&mut later, &date_after(&today, days));
				(added(&later), owed(&later))
			})
		};
		// Clearing a row with an offer is also an answer to it.
		let is_answered = offers(&book).is_empty();
		let later = months_on(&book);
		for cleared in [true, false] {
			let row = Transaction {
				cleared,
				reconciled: cleared && reconciled,
				..book.data().transactions[&own].clone()
			};
			book.act(|_, _, _| Ok(vec![Row::Transaction(row.clone())])).unwrap();
			proptest::prop_assert_eq!(&(added(&book), owed(&book)), &before, "cleared {}", cleared);
			let row = Transaction {
				notes: Some(format!("cleared {cleared}")),
				..row
			};
			book.act(|_, _, _| Ok(vec![Row::Transaction(row.clone())])).unwrap();
			run(&mut book, &today);
			proptest::prop_assert_eq!(&(added(&book), owed(&book)), &before, "after cleared {}", cleared);
			if is_answered {
				proptest::prop_assert_eq!(&months_on(&book), &later, "months after cleared {}", cleared);
			}
		}
	}

	/// A payment that finds nothing owed changes no row, also while the rows
	/// after the payoff still have what it leaves them to give back.
	#[test]
	fn a_payment_after_a_payoff_is_all_overpaid(
		monthly: bool,
		at in 1..90i64,
		(under, interest) in (0..25_000i64, 1..12_000i64),
		(days, principal, beside) in (1..60i64, 1..9_000i64, 0..5_000i64),
	) {
		let start = "2026-11-02";
		let mut book = owing(start, AccountLabel::AutoLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.payment_day = Some(1);
			details.paying = not_since(start);
			if monthly {
				by_month(details);
			}
		});
		run(&mut book, &date_after(start, 155));
		let whole = owed(&book);
		let on = date_after(start, at);
		pays(&mut book, &on, whole - under, interest);
		let copy = || Book::with(&book.today.to_string(), |data| data.clone_from(book.data()));
		let mut used = copy();
		uses_all(&mut used);
		proptest::prop_assume!(owed(&used) == 0);
		let mut again = copy();
		pays(&mut again, &date_after(start, at + days), principal, beside);
		uses_all(&mut again);
		proptest::prop_assert_eq!(added(&again), added(&used));
		proptest::prop_assert_eq!(owed(&again), -principal);
	}

	/// A payoff has paid the rows as they were, so nothing worked out again
	/// after it leaves less than nothing.
	#[test]
	fn a_save_after_a_payoff_never_overpays(
		monthly: bool,
		at in 1..150i64,
		interest in 0..12_000i64,
		rates in proptest::collection::vec(-300_000..300_000i64, 1..3),
		other_method: bool,
		saves: bool,
	) {
		let start = "2026-11-02";
		let mut book = owing(start, AccountLabel::AutoLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.payment_day = Some(1);
			details.paying = not_since(start);
			if monthly {
				by_month(details);
			}
		});
		run(&mut book, &date_after(start, 155));
		let whole = owed(&book);
		pays(&mut book, &date_after(start, at), whole, interest);
		uses_all(&mut book);
		proptest::prop_assert_eq!(owed(&book), 0);
		for change in rates {
			if saves {
				save_with_due(&mut book, |details| {
					details.rate_e8 = Some(RATE + change);
					if other_method {
						details.method = veritas_domain::LoanMethod::Daily36525;
					}
				});
			} else {
				let mut rate = book.data().rates_of(&loan()).next().unwrap().clone();
				rate.rate_e8 = RATE + change;
				book.act(|_, _, _| Ok(vec![Row::AccountRate(rate.clone().into())]))
					.unwrap();
			}
			proptest::prop_assert!(owed(&book) >= 0, "{} owed", owed(&book));
			while !offers(&book).is_empty() {
				use_first(&mut book);
				proptest::prop_assert!(owed(&book) >= 0, "{} owed once used", owed(&book));
			}
		}
	}

	/// A payment on money borrowed after a payoff comes to the same entered on
	/// time or late, whatever the payoff paid of the rows after it.
	#[test]
	fn a_payment_after_new_borrowing_comes_to_the_same_entered_late(
		monthly: bool,
		(at, interest) in (1..95i64, proptest::prop_oneof![proptest::strategy::Just(0i64), 1..9_000i64]),
		between in proptest::option::of((1..60i64, 20_000..900_000i64)),
		cleared in proptest::option::of(0..4usize),
		(days, borrowed) in (1..40i64, 100_000..900_000i64),
		over in proptest::prop_oneof![proptest::strategy::Just(0i64), 1..60_000i64],
		(after, principal, part) in (0..50i64, 0..90_000i64, 0..9_000i64),
	) {
		let start = "2026-11-02";
		let mut book = owing(start, AccountLabel::AutoLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.payment_day = Some(1);
			details.paying = not_since(start);
			if monthly {
				by_month(details);
			}
		});
		run(&mut book, &date_after(start, 95));
		if let Some(nth) = cleared {
			let ends: Vec<_> = added(&book).into_iter().map(|row| row.0).collect();
			clear(&mut book, &ends[nth % ends.len()]);
		}
		let whole = owed(&book);
		pays(&mut book, &date_after(start, at), whole + over, interest);
		uses_all(&mut book);
		if let Some((later, amount)) = between {
			let on = date_after(start, (at + later).min(95));
			borrow(&mut book, &on, amount);
			uses_all(&mut book);
		}
		let left = owed(&book);
		if left > 0 {
			pays(&mut book, &date_after(start, 95), left, 1);
			uses_all(&mut book);
		}
		run(&mut book, &date_after(start, 126));
		uses_all(&mut book);
		if owed(&book) > 0 || !waiting(&book).is_empty() || principal + part == 0 {
			return Ok(());
		}
		let lent = date_after(start, 126 + days);
		run(&mut book, &lent);
		borrow(&mut book, &lent, borrowed);
		let paid_on = date_after(start, 126 + days + after);
		let end = date_after(start, 250);
		let mut on_time = Book::with(&book.today.to_string(), |data| data.clone_from(book.data()));
		run(&mut on_time, &paid_on);
		pays(&mut on_time, &paid_on, principal, part);
		// A payoff keeps the rows it paid more than was owed for.
		if owed(&on_time) < 0 {
			return Ok(());
		}
		run(&mut on_time, &end);
		uses_all(&mut on_time);
		run(&mut book, &end);
		pays(&mut book, &paid_on, principal, part);
		uses_all(&mut book);
		proptest::prop_assert_eq!(added(&book), added(&on_time));
		proptest::prop_assert_eq!((owed(&book), says(&book)), (owed(&on_time), says(&on_time)));
	}

	/// A payment comes to the same entered as its principal and its interest, in
	/// either order, or as two with some of each. Interest entered alone on an
	/// ordinary day can count toward a monthly loan's next month (INT-4.2), so
	/// then only the order makes no difference.
	#[test]
	fn a_payment_split_on_its_day_comes_to_the_same(
		(monthly, not_paid) in proptest::prelude::any::<(bool, bool)>(),
		paid in proptest::collection::vec((
			(1..90i64, proptest::option::of(proptest::prop_oneof![proptest::strategy::Just(0i64), 0..9_000i64])),
			proptest::prop_oneof![proptest::strategy::Just(0i64), 0..9_000i64],
			(proptest::prelude::any::<bool>(), proptest::option::of(0..100i64)),
		), 1..5),
		figure in proptest::option::of(0..20_000i64),
		uses: bool,
	) {
		let start = "2026-11-02";
		let set_up = || {
			let mut book = owing(start, AccountLabel::AutoLoan, 1_200_000);
			save(&mut book, |details| {
				details.rate_e8 = Some(RATE);
				details.payment_day = Some(1);
				details.paying = if not_paid { not_since(start) } else { paying_from("2026-12-01") };
				if monthly {
					by_month(details);
				}
			});
			run(&mut book, &date_after(start, 95));
			book
		};
		let (mut whole, mut split, mut turned) = (set_up(), set_up(), set_up());
		let mut principals: Vec<(i64, i64)> = Vec::new();
		for ((at, principal), interest, (first, some)) in paid {
			let principal = principal.unwrap_or_else(|| owed(&whole).max(0));
			let on = date_after(start, at);
			if principal + interest == 0 {
				continue;
			}
			let part = some.map_or((principal, 0), |some| (principal * some / 100, interest * some / 100));
			let mut parts = [part, (principal - part.0, interest - part.1)];
			if first {
				parts.reverse();
			}
			principals.push((at, principal));
			let paid = principals.iter().filter(|one| one.0 <= at).map(|one| one.1);
			let is_ordinary = monthly && !not_paid && paid.sum::<i64>() < 1_200_000;
			let has_interest_alone = parts.iter().any(|part| part.0 == 0 && part.1 > 0);
			let enters = |book: &mut Book, parts: &[(i64, i64)]| {
				for (principal, interest) in parts.iter().filter(|part| part.0 + part.1 > 0) {
					pays(book, &on, *principal, *interest);
				}
			};
			enters(&mut split, &parts);
			if is_ordinary && has_interest_alone {
				enters(&mut whole, &parts);
			} else {
				enters(&mut whole, &[(principal, interest)]);
			}
			parts.reverse();
			enters(&mut turned, &parts);
			let came_to = |book: &Book| (added(book), offers(book), owed(book), unpaid(book));
			proptest::prop_assert_eq!(came_to(&split), came_to(&whole));
			proptest::prop_assert_eq!(came_to(&split), came_to(&turned));
			if uses {
				uses_all(&mut whole);
				uses_all(&mut split);
				uses_all(&mut turned);
			}
		}
		if let Some(figure) = figure {
			let can = plan(&whole, |details| details.unpaid = Some(cents(figure))).is_ok();
			proptest::prop_assert_eq!(plan(&split, |details| details.unpaid = Some(cents(figure))).is_ok(), can);
			if can {
				says_unpaid(&mut whole, figure);
				says_unpaid(&mut split, figure);
				says_unpaid(&mut turned, figure);
			}
		}
		let ends = |book: &Book| (added(book), offers(book), owed(book), unpaid(book), says(book));
		proptest::prop_assert_eq!(ends(&split), ends(&whole));
		proptest::prop_assert_eq!(ends(&split), ends(&turned));
	}

	/// Payments come to the same whichever is entered first.
	#[test]
	fn payments_entered_in_any_order_come_to_the_same(
		monthly: bool,
		paid in proptest::collection::vec((1..90i64, 0..9_000i64, 0..9_000i64), 1..5),
		order in 0..120usize,
	) {
		let start = "2026-11-02";
		let set_up = || {
			let mut book = owing(start, AccountLabel::AutoLoan, 1_200_000);
			save(&mut book, |details| {
				details.rate_e8 = Some(RATE);
				details.payment_day = Some(1);
				details.paying = not_since(start);
				if monthly {
					by_month(details);
				}
			});
			run(&mut book, &date_after(start, 95));
			book
		};
		let paid: Vec<_> = paid.into_iter().filter(|(_, principal, interest)| principal + interest > 0).collect();
		let mut first = set_up();
		for (on, principal, interest) in &paid {
			pays(&mut first, &date_after(start, *on), *principal, *interest);
		}
		uses_all(&mut first);
		let mut other = set_up();
		let (mut left, mut nth) = (paid, order);
		while !left.is_empty() {
			let (on, principal, interest) = left.remove(nth % left.len());
			nth /= left.len() + 1;
			pays(&mut other, &date_after(start, on), principal, interest);
			if order % 2 == 0 {
				uses_all(&mut other);
			}
		}
		uses_all(&mut other);
		proptest::prop_assert_eq!(added(&first), added(&other));
		proptest::prop_assert_eq!(says(&first), says(&other));
	}
}
