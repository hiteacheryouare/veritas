//! docs/finance/interest.md INT-11.1: what a person types as unpaid on a loan.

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
use veritas_domain::{
	AccountLabel, CivilDate, CoreError, LoanMethod, Money, PeriodStatus, Row, SplitRole,
	Transaction, TransactionId, UnpaidFigure,
};
use veritas_rules::{InterestBook, LinkedRows, Revised};
use veritas_session::interest::{self, SpanEntry};
use veritas_session::{settings, transactions};

/// 2000 of principal paid on December 16, with 9000 typed as unpaid after it.
fn base(today: &str) -> Book {
	let mut book = partly_paid(today);
	says_unpaid(&mut book, 9_000);
	book
}

fn on(date: &str, amount: i64) -> (String, i64) {
	(date.to_owned(), -amount)
}

/// The entry shown on a date for what was typed as unpaid.
fn typed_row(book: &Book, date: &str) -> Transaction {
	let figures = book.data().unpaid_of(&loan()).into_iter();
	let mut rows = figures.filter_map(|figure| book.data().unpaid_row(figure));
	rows.find(|row| row.date == day(date)).unwrap().clone()
}

fn write(book: &mut Book, row: Transaction) {
	book.act(|_, _, _| Ok(vec![Row::Transaction(row.clone())]))
		.unwrap();
}

fn clear_entry(book: &mut Book, date: &str) {
	let row = typed_row(book, date);
	write(
		book,
		Transaction {
			cleared: true,
			..row
		},
	);
}

fn delete_entry(book: &mut Book, date: &str) {
	let row = typed_row(book, date).id;
	book.act(|data, _, _| transactions::delete(data, &row))
		.unwrap();
}

fn figures(book: &Book) -> Vec<UnpaidFigure> {
	book.data()
		.unpaid_of(&loan())
		.into_iter()
		.cloned()
		.collect()
}

/// The days the typed figures are about.
fn about(book: &Book) -> Vec<String> {
	let figures = figures(book).into_iter();
	figures.map(|figure| figure.day.to_string()).collect()
}

fn first_offer(book: &Book) -> Option<Revised> {
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	interest.revised(&loan()).unwrap().into_iter().next()
}

/// Use, on the first entry offered another figure, whichever kind it is.
fn use_first(book: &mut Book) {
	let found = first_offer(book).unwrap();
	uses(book, &found);
}

fn uses(book: &mut Book, found: &Revised) {
	book.act(|data, today, _| {
		let key = interest::EntryKey {
			end: found.end,
			unpaid: found.unpaid(),
		};
		interest::use_new(data, &loan(), key, today)
	})
	.unwrap();
}

fn last_paid(book: &mut Book, date: Option<&str>) {
	save_with_due(book, |details| details.last_payment = date.map(day));
}

/// The transfer made on a day, moved to another.
fn move_payment(book: &mut Book, from: &str, to: &str) {
	let parent = paid_on(book, from);
	book.act(|data, _, clock| {
		let mut draft = transactions::draft_of(data, &parent)?;
		draft.date = day(to);
		transactions::edit(data, &parent, &draft, None, clock)
	})
	.unwrap();
}

/// What Loan details says while the person types a figure.
fn compared(book: &Book, figure: i64) -> (Option<i64>, Option<(i64, String)>) {
	let change = plan(book, |details| details.unpaid = Some(cents(figure))).unwrap();
	let said = change.said_unpaid;
	let answers = (change.stays, change.removed.payments);
	let when = (book.today, 0.0);
	let (rows, _) =
		interest::with_changes(book.data(), &loan(), change.rows, answers, when).unwrap();
	let after = interest::in_balance_after(book.data(), &loan(), &rows, said, book.today).unwrap();
	let short = after
		.short
		.map(|(short, on)| (short.minor(), on.to_string()));
	(after.more.map(Money::minor), short)
}

fn reconciled_through(book: &mut Book, date: &str) {
	let mut account = book.data().accounts[&loan()].clone();
	let noon = day(date).naive().and_hms_opt(12, 0, 0).unwrap();
	account.last_reconciled = Some(noon.and_utc().timestamp_millis().to_string());
	book.act(|_, _, _| Ok(vec![Row::Account(account.clone())]))
		.unwrap();
}

/// 1200000 at 6.8% daily, being paid, with a payment on December 16 in the
/// register and `unpaid` typed for it.
fn paid_in_december(principal: i64, unpaid: i64) -> Book {
	let mut book = owing("2026-12-16", AccountLabel::AutoLoan, 1_200_000 + principal);
	save(&mut book, |details| details.rate_e8 = Some(RATE));
	pay(&mut book, "2026-12-16", principal, 0);
	says_unpaid(&mut book, unpaid);
	book
}

/// The same with that date typed in Loan details instead.
fn set_up_with_december(unpaid: i64) -> Book {
	let mut book = owing("2026-12-20", AccountLabel::AutoLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.last_payment = Some(day("2026-12-16"));
		details.unpaid = Some(cents(unpaid));
	});
	book
}

/// Probe 3: 5000 typed for December 16, 1000 of interest paid on January 10 and
/// no more paid from the 11th.
fn probe_3() -> Book {
	let mut book = set_up_with_december(5_000);
	book.today = day("2027-01-11");
	pay(&mut book, "2027-01-10", 1_000, 1_000);
	set_span(&mut book, None, Some(stretch("2027-01-11", None))).unwrap();
	run(&mut book, "2027-02-01");
	assert_eq!(
		added(&book),
		[on("2027-01-11", 4_000), on("2027-01-31", 10_507)]
	);
	book
}

/// Nobody ever paid from December 31, and 1241 was unpaid then.
fn never_paid(today: &str) -> Book {
	let mut book = unpaid_from("2026-12-31", false, &[]);
	says_unpaid(&mut book, 1_241);
	run(&mut book, today);
	book
}

mod base_case {
	use super::*;

	/// 5.1: 940 is all the loan doesn't have already.
	#[test]
	fn the_rest_is_an_entry_on_the_payments_day() {
		for typed_on in ["2026-12-20", "2027-01-05"] {
			let mut book = base(typed_on);
			assert_eq!(typed(&book), [on("2026-12-16", 940)], "{typed_on}");
			assert_eq!((says(&book), in_balance(&book) > 0), (9_000, true));
			if typed_on == "2026-12-20" {
				assert_eq!(owed(&book), 1_205_647);
			}
			run(&mut book, "2027-02-01");
			assert_eq!(
				added(&book),
				[
					on("2026-11-30", 6_707),
					on("2026-12-16", 940),
					on("2026-12-31", 6_930),
					on("2027-01-31", 6_930),
				]
			);
			assert_eq!((owed(&book), says(&book)), (1_219_507, 9_000));
		}
	}

	#[test]
	fn interest_charged_on_what_was_added_takes_the_entry_in() {
		let mut book = base("2026-12-20");
		let span = SpanEntry {
			capitalizes_on: Some(day("2027-01-01")),
			..stretch("2026-11-01", None)
		};
		set_span(&mut book, Some("2026-11-01"), Some(span)).unwrap();
		run(&mut book, "2027-02-01");
		assert_eq!(added(&book).pop(), Some(on("2027-01-31", 7_003)));
	}

	#[test]
	fn a_deleted_payment_leaves_nothing_for_the_entry() {
		let mut book = base("2027-01-05");
		drop_payment(&mut book, "2026-12-16");
		assert_eq!(offers(&book), [("2026-12-16".to_owned(), 0)]);
		assert_eq!(says(&book), 11_000);
		use_first(&mut book);
		assert_eq!((says(&book), offers(&book)), (10_060, vec![]));
		assert_eq!(
			added(&book),
			[on("2026-11-30", 6_707), on("2026-12-31", 6_930)]
		);
		assert_eq!(figures(&book)[0].figure, cents(9_000), "the record stays");
	}

	#[test]
	fn a_deleted_entry_is_nobody_elses() {
		let mut book = base("2027-01-05");
		delete_entry(&mut book, "2026-12-16");
		run(&mut book, "2027-02-01");
		assert_eq!(offers(&book), []);
		let rows = ["2026-12-31", "2027-01-31"].map(|end| on(end, 6_930));
		assert_eq!(added(&book)[1..], rows);
		assert_eq!(figures(&book)[0].status, PeriodStatus::Rejected);
		says_unpaid(&mut book, 9_000);
		assert_eq!(
			typed(&book),
			[on("2026-12-16", 940)],
			"typing brings it back"
		);
	}

	#[test]
	fn less_than_the_loan_has_changes_nothing() {
		for typed_on in ["2026-12-20", "2027-01-05"] {
			let mut book = partly_paid(typed_on);
			assert_eq!(compared(&book, 8_000), (Some(60), None));
			says_unpaid(&mut book, 8_000);
			run(&mut book, "2027-01-05");
			assert_eq!(
				added(&book),
				[on("2026-11-30", 6_707), on("2026-12-31", 6_930)]
			);
			assert_eq!(says(&book), 8_060);
		}
	}

	#[test]
	fn less_on_a_loan_being_paid_wins() {
		let mut book = set_up_with_december(0);
		book.today = day("2027-01-10");
		pay(&mut book, "2027-01-10", 1_000, 1_000);
		assert_eq!(says(&book), 4_589);
		let plain = {
			let mut plain = Book::with("2027-01-10", |data| data.clone_from(book.data()));
			plain.today = day("2027-02-10");
			unpaid(&plain)
		};
		assert_eq!(plain, 11_519);
		says_unpaid(&mut book, 2_000);
		assert_eq!((says(&book), typed(&book)), (2_000, vec![]));
		book.today = day("2027-02-10");
		assert_eq!(unpaid(&book), 8_930);

		pay(&mut book, "2027-02-10", 8_930, 8_930);
		book.today = day("2027-02-11");
		set_span(&mut book, None, Some(stretch("2027-02-11", None))).unwrap();
		run(&mut book, "2027-03-01");
		assert_eq!(added(&book), [on("2027-02-28", 4_248)]);
	}

	#[test]
	fn the_days_before_the_payment_are_counted_while_they_build() {
		let mut book = unpaid_since_november("2026-12-20");
		pay(&mut book, "2026-12-15", 2_000, 0);
		says_unpaid(&mut book, 9_000);
		assert_eq!(typed(&book), [on("2026-12-15", 1_163)]);
		run(&mut book, "2027-01-05");
		assert_eq!(
			(typed(&book), offers(&book)),
			(vec![on("2026-12-15", 1_163)], vec![])
		);
	}

	/// Both lines are only for a figure being typed.
	#[test]
	fn a_figure_is_compared_only_while_it_is_typed() {
		let mut book = base("2027-01-05");
		let opened = form(&book).in_balance;
		assert_eq!((opened.more, opened.short), (None, None));
		assert_eq!(compared(&book, 9_000), (None, None), "what it opened with");
		assert_eq!(compared(&book, 8_000), (Some(60), None));
		assert_eq!(compared(&book, 9_500), (None, None), "the entry follows it");

		retype(&mut book, "2026-12-16", 1_200);
		assert_eq!(says(&book), 9_260);
		assert_eq!(form(&book).in_balance.more, None);
		assert_eq!(compared(&book, 9_260), (None, None));
		assert_eq!(compared(&book, 9_000), (None, None), "typed again, so ours");
	}

	/// A cleared entry stays whatever is typed.
	#[test]
	fn a_figure_is_compared_with_an_entry_that_stays() {
		let on_entry = |amount: i64| {
			let mut book = base("2027-01-05");
			retype(&mut book, "2026-12-16", amount);
			clear_entry(&mut book, "2026-12-16");
			let opened = form(&book).in_balance;
			assert_eq!((opened.more, opened.short), (None, None), "{amount}");
			assert_eq!(compared(&book, says(&book)), (None, None), "{amount}");
			compared(&book, 9_000)
		};
		assert_eq!(on_entry(1_200), (Some(260), None));
		assert_eq!(on_entry(800), (None, Some((140, "2026-12-16".to_owned()))));
		assert_eq!(on_entry(940), (None, None));
	}
}

/// 5.2: H3's probes.
mod probes {
	use super::*;

	fn probe_1() -> Book {
		let mut book = owing("2026-11-25", AccountLabel::AutoLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.last_payment = Some(day("2026-11-20"));
			details.unpaid = Some(cents(900));
			details.paying = not_since("2026-11-20");
		});
		run(&mut book, "2026-12-20");
		pay(&mut book, "2026-12-16", 1_000, 0);
		let more = says(&book) + 940;
		says_unpaid(&mut book, more);
		run(&mut book, "2027-02-01");
		book
	}

	#[test]
	fn one_two_figures_are_two_entries() {
		let mut book = probe_1();
		assert_eq!(typed(&book), [on("2026-11-20", 900), on("2026-12-16", 940)]);
		let rows = |book: &Book, more: &[(&str, i64)]| {
			let ends = ["2026-11-30", "2026-12-31", "2027-01-31"];
			let all = added(book).into_iter();
			let found: Vec<_> = all.filter(|row| ends.contains(&row.0.as_str())).collect();
			let more: Vec<_> = more.iter().map(|(end, amount)| on(end, *amount)).collect();
			assert_eq!(found, more);
		};
		let months = [
			("2026-11-30", 2_459),
			("2026-12-31", 6_930),
			("2027-01-31", 6_930),
		];
		rows(&book, &months);
		clear(&mut book, "2027-01-31");
		assert_eq!(offers(&book), []);
		run(&mut book, "2027-03-01");
		save_with_due(&mut book, |details| details.method = LoanMethod::Daily36525);
		assert_eq!(
			added(&book),
			[
				on("2026-11-20", 900),
				on("2026-11-30", 2_457),
				on("2026-12-16", 944),
				on("2026-12-31", 6_926),
				on("2027-01-31", 6_930),
				on("2027-02-28", 6_255),
			]
		);
	}

	/// Case 12: nothing comes back for the one that is gone.
	#[test]
	fn one_a_deleted_entry_leaves_the_other_as_it_was() {
		let mut book = probe_1();
		delete_entry(&mut book, "2026-12-16");
		run(&mut book, "2027-03-01");
		assert_eq!(typed(&book), [on("2026-11-20", 900)]);
		assert_eq!(offers(&book), []);
	}

	/// Cases 11 and 14, too: the figure stays with the payment it is about.
	#[test]
	fn two_a_last_payment_put_back_leaves_everything_as_it_was() {
		let mut book = base("2027-01-05");
		run(&mut book, "2027-02-01");
		let before = added(&book);
		last_paid(&mut book, Some("2027-01-16"));
		assert_eq!(about(&book), ["2026-12-16"]);
		assert_eq!(added(&book).pop(), Some(on("2027-01-31", 3_577)));
		assert_eq!(says(&book), 12_577);
		last_paid(&mut book, Some("2026-12-16"));
		assert_eq!((says(&book), offers(&book)), (9_000, vec![]));
		assert_eq!(added(&book), before);
	}

	#[test]
	fn three_a_deleted_payment_offers_what_it_had_paid() {
		let mut book = probe_3();
		drop_payment(&mut book, "2027-01-10");
		let january = ("2027-01-31".to_owned(), -10_507);
		let offered = offers(&book);
		assert!(!offered.contains(&january));
		assert_eq!(offered, [("2027-01-11".to_owned(), -5_000)]);
	}

	#[test]
	fn four_clearing_a_row_pays_nothing() {
		let mut book = probe_3();
		assert_eq!(says(&book), 9_589);
		clear(&mut book, "2027-01-31");
		assert_eq!(says(&book), 9_589);
		clear_entry(&mut book, "2027-01-11");
		assert_eq!((says(&book), offers(&book)), (9_589, vec![]));
	}

	#[test]
	fn six_yen_stay_whole() {
		let mut book = unpaid_since_november("2027-01-05");
		book.act(|data, _, _| settings::set_currency(data, "JPY"))
			.unwrap();
		pay(&mut book, "2026-12-16", 2_000, 0);
		says_unpaid(&mut book, 9_000);
		run(&mut book, "2027-02-01");
		assert_eq!(typed(&book), [on("2026-12-16", 900)]);
		assert_eq!(says(&book), 9_000);
		assert_eq!(added(&book).pop(), Some(on("2027-01-31", 6_900)));
		last_paid(&mut book, Some("2027-01-16"));
		assert_eq!(typed(&book), [on("2026-12-16", 900)]);
		assert_eq!(added(&book).pop(), Some(on("2027-01-31", 3_600)));
		let later = Some(stretch("2027-01-11", None));
		set_span(&mut book, Some("2026-11-01"), later).unwrap();
		assert_eq!(
			added(&book),
			[on("2027-01-11", 9_000), on("2027-01-31", 3_600)]
		);
		assert_eq!(offers(&book), []);
	}

	#[test]
	fn seven_a_method_put_back_keeps_a_row_across_the_last_payment() {
		let mut book = owing("2027-01-01", AccountLabel::AutoLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.paying = not_since("2026-12-22");
		});
		run(&mut book, "2027-02-04");
		last_paid(&mut book, Some("2027-01-10"));
		let january = |book: &Book| {
			let mut rows = added(book).into_iter();
			rows.find(|(end, _)| end.starts_with("2027-01")).unwrap()
		};
		assert_eq!(january(&book), on("2027-01-31", 4_918));
		save_with_due(&mut book, |details| {
			details.paying = paying_from("2027-01-22");
		});
		let now = |book: &Book| (january(book), says(book));
		let paid = (on("2027-01-21", 2_683), 2_236);
		assert_eq!(now(&book), paid);
		for (method, payment_day) in [
			(LoanMethod::Monthly, Some(11)),
			(LoanMethod::Daily365, None),
		] {
			save_with_due(&mut book, |details| {
				(details.method, details.payment_day) = (method, payment_day);
			});
		}
		assert_eq!(now(&book), paid);
	}
}

/// 5.3.
mod dates {
	use super::*;

	/// 1800 typed for a last payment that isn't in the register, on a loan not
	/// paid from March 1.
	fn paused_from_march() -> Book {
		let mut book = owing("2027-02-25", AccountLabel::AutoLoan, 1_418_301);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.last_payment = Some(day("2027-02-21"));
			details.unpaid = Some(cents(1_800));
		});
		book.today = day("2027-04-01");
		set_span(&mut book, None, Some(stretch("2027-03-01", None))).unwrap();
		run(&mut book, "2027-04-01");
		book
	}

	#[test]
	fn the_entry_follows_the_date_typed_in_loan_details() {
		let mut book = paused_from_march();
		for (last, march, dated) in [
			("2027-02-21", 10_305, "2027-03-01"),
			("2027-02-25", 9_248, "2027-03-01"),
			("2027-03-01", 8_191, "2027-03-01"),
			("2027-03-02", 7_927, "2027-03-02"),
			("2027-02-21", 10_305, "2027-03-01"),
		] {
			last_paid(&mut book, Some(last));
			assert_eq!(about(&book), [last]);
			assert_eq!(
				added(&book),
				[on(dated, 1_800), on("2027-03-31", march)],
				"{last}"
			);
		}
		last_paid(&mut book, Some("2027-03-02"));
		for (figure, total) in [(2_500, 10_427), (0, 7_927)] {
			says_unpaid(&mut book, figure);
			let all: i64 = added(&book).iter().map(|row| -row.1).sum();
			assert_eq!(all, total, "{figure}");
		}
	}

	#[test]
	fn a_moved_payment_takes_the_figure_with_it() {
		let mut book = owing("2027-03-21", AccountLabel::AutoLoan, 1_200_000);
		save(&mut book, |details| details.rate_e8 = Some(RATE));
		pay(&mut book, "2027-03-20", 2_000, 2_000);
		says_unpaid(&mut book, 2_500);
		book.today = day("2027-04-20");
		assert_eq!(unpaid(&book), 9_430);
		move_payment(&mut book, "2027-03-20", "2027-03-22");
		assert_eq!(about(&book), ["2027-03-22"]);
		assert_eq!(unpaid(&book), 8_983);
	}

	/// The figure is what was unpaid in all, so an earlier row that comes to more
	/// leaves less for the entry. A row that is only cleared changes nothing.
	#[test]
	fn an_earlier_row_typed_over_offers_what_it_leaves() {
		let mut book = base("2027-01-05");
		clear(&mut book, "2026-11-30");
		assert_eq!(offers(&book), []);
		retype(&mut book, "2026-11-30", 7_000);
		assert_eq!(typed(&book), [on("2026-12-16", 940)]);
		assert_eq!(offers(&book), [("2026-12-16".to_owned(), -647)]);
		use_first(&mut book);
		assert_eq!(typed(&book), [on("2026-12-16", 647)]);
		assert_eq!((says(&book), offers(&book)), (9_000, vec![]));
	}

	#[test]
	fn a_moved_payment_dates_its_entry_and_offers_the_amount() {
		let mut book = base("2027-01-05");
		move_payment(&mut book, "2026-12-16", "2026-12-18");
		assert_eq!(about(&book), ["2026-12-18"]);
		assert_eq!(typed(&book), [on("2026-12-18", 940)]);
		assert_eq!(offers(&book), [("2026-12-18".to_owned(), -492)]);
		use_first(&mut book);
		assert_eq!((says(&book), offers(&book)), (9_000, vec![]));
	}

	/// Case 2.
	#[test]
	fn a_cleared_entry_stays_when_its_payment_moves() {
		let mut book = base("2027-01-05");
		clear_entry(&mut book, "2026-12-16");
		move_payment(&mut book, "2026-12-16", "2026-12-18");
		assert_eq!(typed(&book), [on("2026-12-16", 940)]);
		assert_eq!((figures(&book).len(), offers(&book)), (1, vec![]));
	}

	#[test]
	fn the_day_interest_starts_has_its_own_row_and_the_entry() {
		for (paid, december, january) in [(true, 223, 6_903), (false, 224, 6_930)] {
			let last = "2026-12-31";
			let mut book = owing("2027-01-02", AccountLabel::AutoLoan, 1_200_000);
			if paid {
				pay(&mut book, last, 5_000, 0);
			}
			save(&mut book, |details| {
				details.rate_e8 = Some(RATE);
				details.last_payment = Some(day(last));
				details.unpaid = Some(cents(1_241));
				details.paying = not_since(last);
			});
			run(&mut book, "2027-02-01");
			assert_eq!(
				added(&book),
				[
					on(last, december),
					on(last, 1_241),
					on("2027-01-31", january)
				]
			);
		}
	}

	/// Cases 3 and 16.
	#[test]
	fn a_loan_never_paid_keeps_its_figure_on_its_first_day() {
		let mut book = never_paid("2027-02-01");
		let start = [on("2026-12-31", 224), on("2026-12-31", 1_241)];
		assert_eq!((says(&book), &added(&book)[..2]), (1_241, &start[..]));
		assert_eq!(added(&book)[2], on("2027-01-31", 6_930));
		last_paid(&mut book, Some("2027-01-10"));
		assert_eq!(
			(about(&book), says(&book)),
			(vec!["2026-12-31".to_owned()], 1_465)
		);
		assert_eq!(added(&book)[..2], start);
		assert_eq!(added(&book)[2], on("2027-01-31", 4_918));
	}

	#[test]
	fn a_loan_never_paid_has_its_entry_in_the_next_stretch() {
		let mut book = never_paid("2027-02-01");
		set_span(&mut book, Some("2026-12-31"), None).unwrap();
		assert_eq!(added(&book), []);
		book.today = day("2027-06-02");
		set_span(&mut book, None, Some(stretch("2027-06-01", None))).unwrap();
		run(&mut book, "2027-06-02");
		assert_eq!(about(&book), ["2026-12-31"]);
		assert_eq!(typed(&book), [on("2027-06-01", 1_241)]);
	}

	/// The figure stops at the date typed in Loan details.
	#[test]
	fn a_moved_payment_never_takes_the_figure_before_the_last_one() {
		let set_up = || {
			let mut book = owing("2026-12-20", AccountLabel::AutoLoan, 1_202_000);
			save(&mut book, |details| {
				details.rate_e8 = Some(RATE);
				details.last_payment = Some(day("2026-12-16"));
			});
			pay(&mut book, "2026-12-16", 5_000, 3_000);
			says_unpaid(&mut book, 5_000);
			book
		};
		let february = |book: &mut Book| {
			book.today = day("2027-02-10");
			unpaid(book)
		};
		for (moves, day_now, prefilled) in [
			(&["2026-12-15"][..], "2026-12-16", 17_519),
			(&["2026-12-18"], "2026-12-18", 17_072),
			(&["2026-12-18", "2026-12-14"], "2026-12-16", 17_519),
		] {
			let mut book = set_up();
			let mut at = "2026-12-16";
			for to in moves {
				move_payment(&mut book, at, to);
				at = to;
			}
			assert_eq!(about(&book), [day_now], "{moves:?}");
			assert_eq!(february(&mut book), prefilled, "{moves:?}");
		}
	}
}

/// A last payment typed in Loan details beside those in the register.
mod last_payments {
	use super::*;

	fn refused(book: &Book, last: &str) -> Option<String> {
		let planned = plan(book, |details| {
			details.rate_e8 = Some(RATE);
			details.last_payment = Some(day(last));
		});
		match planned {
			Ok(_) => None,
			Err(CoreError::Invalid(words)) => Some(words),
			Err(other) => panic!("{other:?}"),
		}
	}

	fn paid_in_january(method: LoanMethod) -> Book {
		let mut book = owing("2027-01-20", AccountLabel::AutoLoan, 1_200_000);
		for date in ["2026-12-20", "2027-01-10"] {
			pay(&mut book, date, 1_000, 0);
		}
		let set_up = |details: &mut interest::LoanDetails| {
			details.rate_e8 = Some(RATE);
			details.payment_day = Some(1);
			details.method = method;
		};
		assert!(plan(&book, set_up).is_ok());
		book
	}

	const JANUARY_10: &str = "The register has a payment on Jan 10, 2027, so choose that date or a later one, or change or delete that payment first.";

	#[test]
	fn the_register_has_a_later_one() {
		for method in [LoanMethod::Daily365, LoanMethod::Monthly] {
			let mut book = paid_in_january(method);
			for is_set_up in [false, true] {
				if is_set_up {
					save(&mut book, |details| {
						details.rate_e8 = Some(RATE);
						details.payment_day = Some(1);
						details.method = method;
					});
				}
				for last in ["2026-12-16", "2026-12-20", "2027-01-09"] {
					let words = refused(&book, last);
					assert_eq!(words.as_deref(), Some(JANUARY_10), "{last} {method:?}");
				}
				for last in ["2027-01-10", "2027-01-15"] {
					assert_eq!(refused(&book, last), None, "{last} {method:?}");
				}
			}
			drop_payment(&mut book, "2027-01-10");
			assert_eq!(refused(&book, "2026-12-20"), None, "{method:?}");
		}
	}

	/// The 25 days before January 10 would add 5589 more.
	#[test]
	fn an_earlier_one_never_adds_the_days_before_it() {
		let mut book = owing("2027-01-20", AccountLabel::AutoLoan, 1_201_000);
		pay(&mut book, "2027-01-10", 1_000, 0);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.paying = not_since("2027-01-11");
		});
		run(&mut book, "2027-02-01");
		assert_eq!(added(&book), [on("2027-01-31", 4_918)]);
		assert_eq!(refused(&book, "2026-12-16").as_deref(), Some(JANUARY_10));
	}

	/// The payment of January 10 came after the date typed, and is counted.
	#[test]
	fn a_typed_date_can_be_corrected() {
		let mut book = set_up_with_december(0);
		book.today = day("2027-01-20");
		pay(&mut book, "2027-01-10", 1_000, 0);
		assert_eq!(refused(&book, "2026-12-14"), None);
		last_paid(&mut book, Some("2026-12-14"));
		assert_eq!(refused(&book, "2026-12-16"), None);
		assert_eq!(refused(&book, "2026-12-01"), None);
	}
}

/// Section 4, the cases the ones above don't have.
mod cases {
	use super::*;

	/// 1 and 4.
	#[test]
	fn a_figure_counts_an_entry_dated_after_it() {
		let mut book = probe_3();
		says_unpaid(&mut book, 9_600);
		let entries = [on("2027-01-11", 4_000), on("2027-01-11", 11)];
		assert_eq!((typed(&book), says(&book)), (entries.to_vec(), 9_600));

		let mut book = probe_3();
		set_span(&mut book, Some("2027-01-11"), None).unwrap();
		assert_eq!(added(&book), []);
		book.today = day("2027-02-10");
		assert_eq!(unpaid(&book), 16_519);
	}

	/// 3.
	#[test]
	fn a_corrected_date_moves_its_figure_and_a_cleared_one_leaves_it() {
		let mut book = owing("2027-01-12", AccountLabel::AutoLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.last_payment = Some(day("2027-01-10"));
			details.unpaid = Some(cents(1_241));
			details.paying = not_since("2026-12-31");
		});
		run(&mut book, "2027-01-13");
		assert_eq!(typed(&book), [on("2027-01-10", 1_241)]);
		last_paid(&mut book, Some("2027-01-05"));
		assert_eq!(typed(&book), [on("2027-01-05", 1_241)]);
		last_paid(&mut book, Some("2027-01-10"));
		last_paid(&mut book, None);
		assert_eq!(about(&book), ["2027-01-10"]);
	}

	/// 4, and the entry date in 2.
	#[test]
	fn a_figure_typed_after_the_stretch_ends_is_dated_its_own_day() {
		let mut book = partly_paid("2027-01-11");
		let ended = stretch("2026-11-01", Some("2027-01-10"));
		set_span(&mut book, Some("2026-11-01"), Some(ended)).unwrap();
		run(&mut book, "2027-02-01");
		says_unpaid(&mut book, 9_000);
		assert_eq!(typed(&book), [on("2026-12-16", 940)]);
	}

	/// 5.
	#[test]
	fn a_payment_before_the_entry_pays_some_of_it() {
		for cleared in [false, true] {
			let mut book = set_up_with_december(5_000);
			book.today = day("2027-01-11");
			set_span(&mut book, None, Some(stretch("2027-01-11", None))).unwrap();
			run(&mut book, "2027-02-01");
			assert_eq!(typed(&book), [on("2027-01-11", 5_000)]);
			if cleared {
				clear_entry(&mut book, "2027-01-11");
			}
			let row = added(&book).pop().unwrap();
			pay(&mut book, "2027-01-10", 1_000, 1_000);
			let offered = if cleared {
				("2027-01-31".to_owned(), row.1 + 1_000)
			} else {
				assert_eq!(says(&book), 10_589);
				("2027-01-11".to_owned(), -4_000)
			};
			assert_eq!(offers(&book), [offered], "cleared: {cleared}");
			use_first(&mut book);
			assert_eq!((says(&book), offers(&book)), (9_589, vec![]));
		}
	}

	/// 6.
	#[test]
	fn what_is_left_of_a_month_is_already_unpaid() {
		let set_up = |figure: i64| {
			let mut book = owing("2027-01-22", AccountLabel::Mortgage, 30_000_000);
			save(&mut book, |details| {
				details.rate_e8 = Some(4_625_000);
				details.payment_day = Some(1);
			});
			pay(&mut book, "2027-01-21", 5_000, 5_000);
			assert_eq!(says(&book), 110_625);
			says_unpaid(&mut book, figure);
			assert_eq!(says(&book), figure);
			book.today = day("2027-01-23");
			save_with_due(&mut book, |details| {
				details.paying = not_since("2027-01-23");
			});
			run(&mut book, "2027-02-02");
			book
		};
		assert_eq!(added(&set_up(60_000)), [on("2027-02-01", 110_625)]);
		let book = set_up(120_000);
		assert_eq!(
			added(&book),
			[on("2027-01-23", 9_375), on("2027-02-01", 110_625)]
		);
	}

	/// 7.
	#[test]
	fn an_entry_that_was_nothing_is_added_once_it_comes_to_something() {
		let bigger = |book: &mut Book| {
			drop_payment(book, "2026-12-16");
			pay(book, "2026-12-16", 3_000, 0);
		};
		let mut book = partly_paid("2027-01-05");
		says_unpaid(&mut book, 8_000);
		assert_eq!(typed(&book), []);
		bigger(&mut book);
		assert_eq!(
			(typed(&book), offers(&book)),
			(vec![on("2026-12-16", 940)], vec![])
		);
		book.undo();
		assert_eq!(typed(&book), [], "one undo takes back both");

		let mut book = partly_paid("2027-01-05");
		says_unpaid(&mut book, 8_100);
		assert_eq!(typed(&book), [on("2026-12-16", 40)]);
		bigger(&mut book);
		assert_eq!(offers(&book), [("2026-12-16".to_owned(), -1_040)]);
	}

	/// 8.
	#[test]
	fn an_answered_entry_gives_a_payment_nothing() {
		let mut book = base("2027-01-05");
		let ended = stretch("2026-11-01", Some("2026-12-31"));
		set_span(&mut book, Some("2026-11-01"), Some(ended)).unwrap();
		retype(&mut book, "2026-12-16", 800);
		book.today = day("2027-01-31");
		assert_eq!(unpaid(&book), 6_707);

		let mut book = base("2027-01-05");
		clear_entry(&mut book, "2026-12-16");
		let refused = plan(&book, |details| details.unpaid = Some(cents(9_100)));
		assert!(refused.is_err());
		assert!(plan(&book, |details| details.unpaid = Some(cents(9_000))).is_ok());
	}

	/// 9.
	#[test]
	fn the_larger_of_two_figures_about_a_day_counts() {
		let mut book = base("2027-01-05");
		run(&mut book, "2027-01-12");
		pay(&mut book, "2027-01-10", 1_000, 0);
		says_unpaid(&mut book, 15_000);
		assert_eq!(typed(&book).len(), 2);
		move_payment(&mut book, "2027-01-10", "2026-12-16");
		let mut guard = 0;
		while !offers(&book).is_empty() {
			use_first(&mut book);
			guard += 1;
			assert!(guard < 5);
		}
		let whole: i64 = typed(&book).iter().map(|row| -row.1).sum();
		assert_eq!(whole, 15_000 - (6_707 + 3_353 - 3_000));
		assert_eq!(says(&book), 15_000);
	}

	#[test]
	fn a_figure_from_the_start_is_paid_by_that_days_payment() {
		let mut book = never_paid("2027-01-02");
		pay(&mut book, "2026-12-31", 5_000, 0);
		says_unpaid(&mut book, 1_000);
		let rows = added(&book);
		assert_eq!(
			typed(&book),
			[on("2026-12-31", 1_241), on("2026-12-31", 1_000)]
		);
		let december: i64 = rows.iter().map(|row| -row.1).sum::<i64>() - 2_241;
		assert_eq!(owed(&book) - december, 1_197_241);
	}

	/// 10.
	#[test]
	fn a_figure_stays_while_another_payment_is_on_its_day() {
		let mut book = unpaid_since_november("2027-01-05");
		pay(&mut book, "2026-12-16", 1_000, 0);
		pay(&mut book, "2026-12-16", 1_000, 0);
		says_unpaid(&mut book, 10_000);
		assert_eq!(typed(&book), [on("2026-12-16", 1_940)]);
		drop_payment(&mut book, "2026-12-16");
		assert_eq!(about(&book), ["2026-12-16"]);
		assert_eq!(offers(&book), [("2026-12-16".to_owned(), -940)]);
	}

	/// 13.
	#[test]
	fn principal_on_the_entrys_day_comes_after_it() {
		let mut book = probe_3();
		pay(&mut book, "2027-01-11", 4_000, 0);
		assert!(offers(&book).iter().all(|(end, _)| end != "2027-01-11"));
		assert_eq!(typed(&book), [on("2027-01-11", 4_000)]);
	}

	/// 14, and what a later last payment does to an entry dated after it.
	#[test]
	fn a_later_last_payment_covers_an_earlier_figure() {
		let mut book = paid_in_december(2_000, 5_000);
		book.today = day("2027-01-11");
		last_paid(&mut book, Some("2027-01-10"));
		let in_february = |book: &Book| {
			unpaid(&Book::with("2027-02-10", |data| {
				data.clone_from(book.data())
			}))
		};
		assert_eq!(in_february(&book), 6_930);
		last_paid(&mut book, None);
		assert_eq!(in_february(&book), 17_519);

		last_paid(&mut book, Some("2027-01-10"));
		book.today = day("2027-02-02");
		set_span(&mut book, None, Some(stretch("2027-02-01", None))).unwrap();
		run(&mut book, "2027-02-02");
		assert_eq!(typed(&book), []);
		last_paid(&mut book, None);
		assert_eq!(typed(&book), [on("2027-02-01", 5_000)]);
	}

	#[test]
	fn a_later_last_payment_takes_the_entry_out_unless_it_is_answered() {
		let set_up = || {
			let mut book = paid_in_december(2_000, 5_000);
			book.today = day("2027-02-02");
			set_span(&mut book, None, Some(stretch("2027-02-01", None))).unwrap();
			run(&mut book, "2027-02-02");
			assert_eq!(typed(&book), [on("2027-02-01", 5_000)]);
			book
		};
		let later = |details: &mut interest::LoanDetails| {
			details.last_payment = Some(day("2027-01-10"));
		};
		let mut book = set_up();
		let change = save_with_due(&mut book, later);
		assert_eq!(change.removed.dates, [day("2027-02-01")]);
		assert_eq!(typed(&book), []);

		let mut book = set_up();
		clear_entry(&mut book, "2027-02-01");
		assert!(plan(&book, later).is_err());

		let mut book = set_up();
		retype(&mut book, "2027-02-01", 4_000);
		save_with_due(&mut book, later);
		assert_eq!(typed(&book), [on("2027-02-01", 4_000)]);
	}

	/// The payoff left the loan 500 overpaid, so less is owed on December 16 than
	/// the interest in its rows.
	#[test]
	fn an_entry_that_gets_a_date_later_makes_up_what_was_typed_on_an_overpaid_loan() {
		let mut book = unpaid_since_november("2026-12-16");
		clear(&mut book, "2026-11-30");
		let ended = stretch("2026-11-01", Some("2026-12-01"));
		set_span(&mut book, Some("2026-11-01"), Some(ended)).unwrap();
		run(&mut book, "2026-12-16");
		pay(&mut book, "2026-11-15", 1_200_500, 0);
		pay(&mut book, "2026-12-16", 100, 0);
		says_unpaid(&mut book, 9_000);
		assert_eq!((typed(&book), owed(&book)), (vec![], 6_331));

		book.today = day("2027-01-09");
		save_with_due(&mut book, |details| {
			details.last_payment = Some(day("2027-01-08"));
			details.paying = not_since("2027-01-05");
		});
		assert_eq!(typed(&book), [on("2027-01-05", 2_669)]);
		assert_eq!((says(&book), owed(&book)), (9_000, 9_000));
	}

	/// 15.
	#[test]
	fn an_entry_moved_into_reconciled_days_waits() {
		let mut book = owing("2027-03-06", AccountLabel::AutoLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.last_payment = Some(day("2027-03-05"));
			details.unpaid = Some(cents(1_800));
			details.paying = not_since("2027-03-01");
		});
		run(&mut book, "2027-03-07");
		assert_eq!(typed(&book), [on("2027-03-05", 1_800)]);
		reconciled_through(&mut book, "2027-03-03");
		last_paid(&mut book, Some("2027-03-02"));
		assert_eq!(typed(&book), []);
		assert_eq!(waiting(&book), [on("2027-03-02", 1_800)]);
	}

	/// 15, for one typed after the days were reconciled.
	#[test]
	fn an_entry_typed_for_reconciled_days_waits_at_once() {
		let mut book = partly_paid("2027-01-05");
		reconciled_through(&mut book, "2027-01-04");
		says_unpaid(&mut book, 9_000);
		assert_eq!(typed(&book), []);
		assert_eq!(waiting(&book), [on("2026-12-16", 940)]);
		book.undo();
		assert_eq!(waiting(&book), []);
	}

	/// 17.
	#[test]
	fn a_later_payment_in_the_register_leaves_the_entry() {
		let mut book = probe_3();
		run(&mut book, "2027-02-10");
		pay(&mut book, "2027-02-05", 500, 0);
		assert_eq!(typed(&book), [on("2027-01-11", 4_000)]);
		assert!(offers(&book).iter().all(|(end, _)| end != "2027-01-11"));
	}

	/// INT-6.8: one not in the books yet is matched as other interest is.
	#[test]
	fn an_entry_that_may_be_in_the_register_asks() {
		let mut book = partly_paid("2027-01-05");
		let opened = book.data().transactions.values();
		let opened = opened.filter(|row| row.account == loan() && row.amount.is_negative());
		let bank = Transaction {
			id: TransactionId::new("bank"),
			date: day("2026-12-17"),
			amount: cents(-940),
			transfer: None,
			starting_balance: false,
			cleared: true,
			..opened.min_by_key(|row| row.date).unwrap().clone()
		};
		let before = says(&book);
		says_unpaid(&mut book, before + 940);
		assert_eq!(typed(&book).len(), 1);
		book.undo();
		write(&mut book, bank);
		let shown = says(&book);
		says_unpaid(&mut book, shown + 940);
		assert_eq!(typed(&book), []);
		run(&mut book, "2027-01-06");
		let page = interest::account_today(book.data(), &loan(), book.today).unwrap();
		let entry = &page.waiting[0];
		assert_eq!(entry.maybe, Some(TransactionId::new("bank")));
		assert!(entry.rates.is_empty() && entry.unrated.is_none());
		assert_eq!(interest::can_add(&page.waiting), 0);
		let id = entry.unpaid.clone().unwrap();
		let key = interest::EntryKey {
			end: entry.end,
			unpaid: Some(&id),
		};
		assert!(interest::add(book.data(), &loan(), entry.end, book.today, 1.0).is_err());
		let row = TransactionId::new("bank");
		book.act(|data, today, _| interest::confirm(data, &loan(), key, &row, today))
			.unwrap();
		assert_eq!(typed(&book), [on("2026-12-17", 940)]);
	}
}

fn saves(book: &mut Book, change: impl Fn(&mut interest::LoanDetails)) {
	if let Ok(planned) = plan(book, change) {
		let answers = (planned.stays, planned.removed.payments);
		let when = (book.today, 0.0);
		let (rows, _) =
			interest::with_changes(book.data(), &loan(), planned.rows, answers, when).unwrap();
		book.act(|_, _, _| Ok(rows.clone())).unwrap();
	}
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

/// INT-11.1: the second offer is a fault we ship, since what an entry comes to
/// must not depend on what it holds now. How much a later payoff keeps a cleared
/// row up depends on the balance, which has this typed entry in it. Before
/// 66b6c59cf only the first figure was offered, and only once.
#[test]
fn known_limit_an_entry_moved_into_a_cleared_row_is_offered_again_after_use() {
	for (paid, to, first, again) in [
		(100, "2026-11-14", 6_159, 6_179),
		(2_567, "2026-11-21", 5_385, 5_793),
	] {
		let mut book = unpaid_since_november("2027-01-05");
		clear(&mut book, "2026-11-30");
		pay(&mut book, "2026-12-06", paid, paid);
		uses_all(&mut book);
		let whole = owed(&book);
		pay(&mut book, "2026-12-04", whole, 0);
		uses_all(&mut book);
		says_unpaid(&mut book, 9_000);
		assert_eq!(typed(&book), vec![("2026-12-06".to_owned(), -9_000)]);
		move_payment(&mut book, "2026-12-06", to);
		assert_eq!(typed(&book), vec![(to.to_owned(), -9_000)]);
		for offered in [first, again] {
			assert_eq!(offers(&book)[0], (to.to_owned(), -offered));
			use_first(&mut book);
		}
		assert_eq!(offers(&book), [("2026-12-31".to_owned(), -671)]);
		assert_eq!(typed(&book), vec![(to.to_owned(), -again)]);
	}
}

fn date_after(start: &str, days: i64) -> String {
	let start = day(start).naive();
	CivilDate::from(start + chrono::Days::new(days.unsigned_abs())).to_string()
}

/// A row someone typed over splits at the figure's day as ours does.
#[test]
fn a_row_typed_over_has_what_had_built_before_the_figure() {
	for (retyped, figure, entry, shown) in [
		(vec![], 447, 2, 447),
		(vec![6_706, 6_705], 447, 2, 447),
		(vec![6_706], 447, 2, 447),
		(vec![6_805], 447, 0, 452),
		(vec![5_000], 447, 116, 447),
		(vec![9_000], 447, 0, 598),
		(vec![], 3_000, 2_555, 3_000),
		(vec![6_706, 6_705], 3_000, 2_555, 3_000),
		(vec![6_706], 3_000, 2_555, 3_000),
		(vec![6_805], 3_000, 2_548, 3_000),
		(vec![5_000], 3_000, 2_669, 3_000),
		(vec![9_000], 3_000, 2_402, 3_000),
	] {
		let mut book = unpaid_since_november("2026-11-03");
		pay(&mut book, "2026-11-03", 2, 2);
		run(&mut book, "2026-12-11");
		assert_eq!(added(&book), [on("2026-11-30", 6_705)]);
		for amount in &retyped {
			retype(&mut book, "2026-11-30", *amount);
		}
		says_unpaid(&mut book, figure);
		let entries: i64 = typed(&book).iter().map(|row| -row.1).sum();
		assert_eq!(
			(entries, says(&book)),
			(entry, shown),
			"{retyped:?} {figure}"
		);
		assert_eq!(offers(&book), vec![], "{retyped:?}");
	}
}

/// Nor when it is beside a cleared row whose days a payoff paid.
#[test]
fn an_entry_moved_beside_a_cleared_row_is_settled_once() {
	for (figure, from, paid_off, to, entry) in [
		(3_000, "2026-12-17", "2026-11-29", "2026-11-14", 3_000),
		(17_480, "2026-12-17", "2026-11-22", "2026-11-21", 12_533),
		(17_480, "2026-12-06", "2026-11-15", "2026-11-14", 14_492),
	] {
		let mut book = unpaid_since_november("2026-12-31");
		clear(&mut book, "2026-11-30");
		pay(&mut book, from, 2_567, 2_567);
		uses_all(&mut book);
		let whole = owed(&book);
		pay(&mut book, paid_off, whole, 0);
		uses_all(&mut book);
		saves(&mut book, |details| details.unpaid = Some(cents(figure)));
		move_payment(&mut book, from, to);
		if let Some(at) = offers(&book).iter().position(|one| one.0 == to) {
			let found = any_offer(&book, at).unwrap();
			uses(&mut book, &found);
		}
		assert!(offers(&book).iter().all(|one| one.0 != to), "{figure} {to}");
		assert!(added(&book).contains(&on(to, entry)), "{:?}", added(&book));
	}
}

/// What an entry has now never decides what it comes to, so Use settles it.
#[test]
fn an_entry_between_two_payoffs_is_settled_once() {
	for (dropped, moved) in [("2026-12-11", "2026-11-01"), ("2026-11-01", "2026-12-11")] {
		let mut book = unpaid_since_november("2026-12-11");
		clear(&mut book, "2026-11-30");
		pay(&mut book, "2026-12-11", 1_565, 1_565);
		let whole = owed(&book);
		pay(&mut book, "2026-11-01", whole + 6_100, 6_100);
		drop_payment(&mut book, dropped);
		move_payment(&mut book, moved, "2026-11-18");
		saves(&mut book, |details| details.unpaid = Some(cents(19_185)));
		let whole = owed(&book);
		pay(&mut book, "2026-11-06", whole + 5_901, 5_901);
		uses_all(&mut book);
	}
}

/// The same beside a row someone typed over that a payoff has paid.
#[test]
fn an_entry_beside_a_paid_off_row_is_settled_once() {
	let mut book = unpaid_since_november("2026-12-31");
	retype(&mut book, "2026-11-30", 1_524);
	let whole = owed(&book);
	pay(&mut book, "2026-11-24", whole + 7_719, 7_719);
	says_unpaid(&mut book, 424);
	assert_eq!(typed(&book), [on("2026-11-24", 424)]);
	assert_eq!((offers(&book), says(&book)), (vec![], 424));
}

/// INT-11.1: a cleared row across the typed day holds no more of what is unpaid
/// than the balance does, so clearing it changes nothing.
#[test]
fn a_cleared_row_a_payoff_paid_holds_nothing_unpaid() {
	let start = "2026-11-01";
	for clears in [false, true] {
		for figure in [1, 300] {
			let mut book = owing(start, AccountLabel::AutoLoan, 1_200_000);
			saves(&mut book, |details| {
				details.rate_e8 = Some(RATE);
				details.paying = not_since(start);
			});
			run(&mut book, "2026-12-31");
			pay(&mut book, "2026-11-02", 1_206_707, 0);
			if clears {
				take(&mut book, start, Step::Clear(0));
			}
			assert_eq!((says(&book), owed(&book)), (0, 0), "{clears}");
			saves(&mut book, |details| details.unpaid = Some(cents(figure)));
			let rows = [on("2026-11-02", figure), on("2026-11-30", 6_707)];
			assert_eq!(added(&book), rows, "{clears}");
			assert_eq!((says(&book), owed(&book)), (figure, figure), "{clears}");
			assert_eq!(offers(&book), vec![], "{clears}");
		}
	}
}

/// What a payoff settled comes back only as far as no row after it takes it,
/// and an entry dated after it was never in it.
#[test]
fn an_entry_moved_past_a_payoff_takes_nothing_from_it() {
	for typed_first in [true, false] {
		for figure in [50, 2_000] {
			let start = "2026-11-01";
			let mut book = unpaid_since_november("2027-02-04");
			let types = |book: &mut Book| {
				saves(book, |details| details.unpaid = Some(cents(figure)));
				pay(book, "2026-12-16", figure, 0);
			};
			pay(&mut book, "2026-12-14", 1_220_567, 0);
			assert_eq!((owed(&book), offers(&book)), (0, vec![]));
			if typed_first {
				types(&mut book);
				assert_eq!((owed(&book), offers(&book)), (0, vec![]));
			}
			set_span(&mut book, Some(start), Some(stretch("2027-01-05", None))).unwrap();
			run(&mut book, "2027-02-04");
			if !typed_first {
				types(&mut book);
			}
			let rows = [on("2027-01-05", figure), on("2027-01-31", 6_036)];
			let case = format!("{typed_first} {figure}");
			assert_eq!(added(&book), rows, "{case}");
			assert_eq!((offers(&book), owed(&book)), (vec![], -14_531), "{case}");
		}
	}
}

/// INT-11.1: an entry is what its figure leaves over the rows in the balance, so
/// it goes down once an earlier one goes up.
#[test]
fn an_entry_used_before_an_earlier_row_follows_it() {
	for orders in [vec![0], vec![1, 0, 0]] {
		let mut book = unpaid_since_november("2026-12-31");
		pay(&mut book, "2026-11-17", 9_375, 7_788);
		uses_all(&mut book);
		pay(&mut book, "2026-12-22", 2_905, 2_905);
		says_unpaid(&mut book, 9_782);
		drop_payment(&mut book, "2026-12-22");
		pay(&mut book, "2026-12-07", 9_496, 6_099);
		drop_payment(&mut book, "2026-11-17");
		let rows = [on("2026-11-30", 3_126), on("2026-12-22", 4_872)];
		assert_eq!(added(&book), rows);
		for nth in orders {
			let found = any_offer(&book, nth).unwrap();
			uses(&mut book, &found);
		}
		uses_all(&mut book);
		let rows = [on("2026-11-30", 6_707), on("2026-12-22", 3_119)];
		assert_eq!((added(&book), says(&book)), (rows.to_vec(), 9_782));
	}
}

/// INT-6.6: a row used before an earlier entry is offered again once the entry
/// is, because a payment then lowers what interest is charged on.
#[test]
fn a_row_used_before_an_earlier_entry_is_offered_again() {
	for orders in [
		vec![0],
		vec![0, 1, 0],
		vec![1, 0],
		vec![1, 1, 0],
		vec![2, 0],
		vec![2, 1, 0],
	] {
		let start = "2026-11-01";
		let mut book = owing(start, AccountLabel::AutoLoan, 1_200_000);
		saves(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.payment_day = Some(1);
			details.paying = not_since(start);
		});
		run(&mut book, "2026-12-31");
		pay(&mut book, "2026-11-13", 10_597, 5_854);
		set_span(&mut book, Some(start), None).unwrap();
		let ended = stretch("2026-11-15", Some("2026-12-24"));
		set_span(&mut book, None, Some(ended)).unwrap();
		run(&mut book, "2026-12-31");
		says_unpaid(&mut book, 5_060);
		pay(&mut book, "2026-11-23", 3_712, 2_888);
		uses_all(&mut book);
		drop_payment(&mut book, "2026-11-13");
		let entry = ("2026-11-15".to_owned(), 0);
		let first = [entry, on("2026-11-30", 71_782), on("2026-12-24", 5_365)];
		assert_eq!(offers(&book), first);
		let mut pressed = 0;
		for nth in &orders {
			if let Some(found) = any_offer(&book, *nth) {
				uses(&mut book, &found);
				pressed += 1;
			}
		}
		if orders == [1, 1, 0] {
			let again = [on("2026-11-30", 71_780), on("2026-12-24", 5_362)];
			assert_eq!((pressed, offers(&book)), (3, again.to_vec()));
		}
		uses_all(&mut book);
		let rows = [on("2026-11-30", 71_780), on("2026-12-24", 5_362)];
		assert_eq!(added(&book), rows, "{orders:?}");
	}
}

/// Monthly, due the 1st, last paid Jan 5, February in the books at 6800 and
/// `typed` as unpaid.
fn january_payoff(typed: Option<i64>, since: Option<&str>) -> Book {
	let mut book = owing("2027-01-05", AccountLabel::AutoLoan, 1_200_000);
	book.today = day("2027-02-04");
	saves(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.payment_day = Some(1);
		details.last_payment = Some(day("2027-01-05"));
		if let Some(since) = since {
			details.paying = not_since(since);
		}
		by_month(details);
	});
	if let Some(figure) = typed {
		saves(&mut book, |details| details.unpaid = Some(cents(figure)));
	}
	run(&mut book, "2027-02-04");
	book
}

/// INT-4.2 and INT-11.1: a payoff with interest takes the month in progress,
/// principal alone takes none, and only what interest left of a figure comes
/// back to its entry.
#[test]
fn a_monthly_payoff_before_the_stretch_ends_at_what_is_owed() {
	let (near, far) = ("2027-01-23", "2027-01-10");
	for (paid, typed, principal, interest, entry, february, balance) in [
		(near, 500, 1_206_800, 300, 200, 6_600, 0),
		(near, 500, 1_206_800, 500, 0, 6_800, 0),
		(near, 3_000, 1_205_800, 0, 3_000, 6_800, 4_000),
		(near, 0, 1_205_800, 0, 0, 6_800, 1_000),
		(near, 3_000, 1_205_799, 1, 3_000, 2_799, 0),
		(near, 3_000, 1_200_000, 5_800, 0, 0, 0),
		(far, 3_000, 1_205_800, 0, 3_000, 6_800, 4_000),
		(far, 3_000, 1_205_799, 1, 3_000, 2_799, 0),
		(far, 0, 1_205_799, 1, 0, 5_799, 0),
	] {
		for clears in [None, Some(false), Some(true)] {
			if clears.is_some() && entry != typed || typed == 0 && clears.is_some() {
				continue;
			}
			let mut book = january_payoff((typed > 0).then_some(typed), Some("2027-01-30"));
			let rows = |entry: i64, february: i64| -> Vec<(String, i64)> {
				let rows = [("2027-01-30", entry), ("2027-02-01", february)];
				let rows = rows.into_iter().filter(|row| row.1 > 0);
				rows.map(|(date, amount)| on(date, amount)).collect()
			};
			assert_eq!(added(&book), rows(typed, 6_800));
			if clears == Some(false) {
				clear_entry(&mut book, "2027-01-30");
			}
			pay(&mut book, paid, principal + interest, interest);
			if clears == Some(true) {
				clear_entry(&mut book, "2027-01-30");
			}
			let case = format!("{paid} {typed} {principal} {interest} {clears:?}");
			let changed = [
				(entry != typed).then(|| on("2027-01-30", entry)),
				(february != 6_800).then(|| on("2027-02-01", february)),
			];
			let changed: Vec<_> = changed.into_iter().flatten().collect();
			assert_eq!(offers(&book), changed, "{case}");
			uses_all(&mut book);
			assert_eq!(
				(added(&book), owed(&book)),
				(rows(entry, february), balance),
				"{case}"
			);
		}
	}
}

/// An earlier figure's entry counts from the day it is dated, cleared or not.
#[test]
fn an_entry_counts_another_moved_to_its_day() {
	let start = "2026-11-01";
	for clears in [false, true] {
		let mut book = unpaid_since_november("2027-02-04");
		says_unpaid(&mut book, 5);
		let whole = owed(&book);
		pay(&mut book, "2026-11-02", whole + 4_789, 4_789);
		says_unpaid(&mut book, 5_714);
		set_span(&mut book, Some(start), Some(stretch("2026-11-18", None))).unwrap();
		run(&mut book, "2027-02-04");
		if clears {
			clear_entry(&mut book, "2026-11-18");
		}
		let rows = [
			on("2026-11-18", 5_714),
			on("2026-11-30", 2_906),
			on("2026-12-31", 6_930),
			on("2027-01-31", 6_930),
		];
		assert_eq!((added(&book), offers(&book)), (rows.to_vec(), vec![]));
		assert_eq!((owed(&book), says(&book)), (1_908, 1_908), "{clears}");
	}
}

/// A part month that ends on a figure's day is interest already added, whether
/// or not its row can change (INT-11.1).
#[test]
fn a_part_month_that_ends_that_day_is_in_the_books() {
	for (answers, holds, entry) in [
		("", 5_922, 0),
		("clears", 5_922, 0),
		("retypes", 5_922, 0),
		("retypes", 5_900, 22),
		("retypes", 6_000, 0),
	] {
		for typed_first in [false, true] {
			for figure in [6_802, 12_722] {
				let mut book = owing("2026-12-01", AccountLabel::AutoLoan, 1_200_000);
				saves(&mut book, |details| {
					details.rate_e8 = Some(RATE);
					details.payment_day = Some(1);
					details.last_payment = Some(day("2026-12-01"));
					by_month(details);
				});
				book.today = day("2027-02-04");
				let ended = stretch("2026-12-22", Some("2027-01-27"));
				set_span(&mut book, None, Some(ended)).unwrap();
				run(&mut book, "2027-02-04");
				pay(&mut book, "2027-01-27", 1, 1);
				uses_all(&mut book);
				let types = |book: &mut Book| {
					let (more, short) = compared(book, figure);
					let beyond = says(book) - figure;
					assert_eq!((more, short), ((beyond > 0).then_some(beyond), None));
					says_unpaid(book, figure);
				};
				if typed_first {
					types(&mut book);
				}
				match answers {
					"clears" => clear(&mut book, "2027-01-27"),
					"retypes" => {
						retype(&mut book, "2027-01-27", 5_923);
						retype(&mut book, "2027-01-27", holds);
					}
					_ => {}
				}
				if !typed_first {
					types(&mut book);
				}
				run(&mut book, "2027-02-04");
				uses_all(&mut book);
				// Typing what is already there keeps no figure.
				let entry = if figure == 12_722 && !typed_first {
					entry
				} else {
					0
				};
				let mut rows = vec![on("2027-01-01", 6_800), on("2027-01-27", holds)];
				rows.extend((entry > 0).then(|| on("2027-01-27", entry)));
				let mut shown = added(&book);
				shown.sort();
				rows.sort();
				let case = format!("{answers} {holds} {typed_first} {figure}");
				assert_eq!(shown, rows, "{case}");
				let whole = 6_800 + holds + entry;
				assert_eq!(
					(says(&book), owed(&book)),
					(whole, 1_200_000 + whole),
					"{case}"
				);
			}
		}
	}
}

/// Whether an entry is cleared decides nothing about the rows after it.
#[test]
fn a_cleared_entry_moves_no_row() {
	for figure in [3_000, 9_000] {
		for clears in [None, Some(false), Some(true)] {
			let mut book = owing("2027-01-05", AccountLabel::AutoLoan, 1_200_000);
			book.today = day("2027-02-04");
			saves(&mut book, |details| {
				details.rate_e8 = Some(RATE);
				details.last_payment = Some(day("2027-01-05"));
				details.paying = not_since("2027-01-15");
			});
			saves(&mut book, |details| details.unpaid = Some(cents(figure)));
			run(&mut book, "2027-02-04");
			let entry = on("2027-01-15", figure);
			assert_eq!(added(&book), [entry.clone(), on("2027-01-31", 6_036)]);
			if clears == Some(false) {
				clear_entry(&mut book, "2027-01-15");
			}
			let principal = owed(&book) - 4_000;
			pay(&mut book, "2027-01-10", principal + 1, 1);
			if clears == Some(true) {
				clear_entry(&mut book, "2027-01-15");
			}
			let case = format!("{figure} {clears:?}");
			assert_eq!(offers(&book), [on("2027-01-31", 2_036)], "{case}");
			uses_all(&mut book);
			assert_eq!(added(&book), [entry, on("2027-01-31", 2_036)], "{case}");
			assert_eq!(owed(&book), 0, "{case}");
		}
	}
}

/// Payments, payoffs, figures typed, stretches moved and rows answered, in any
/// order.
#[derive(Clone, Copy, Debug)]
enum Step {
	Stretch(i64, Option<i64>),
	Unstretch,
	Pay(i64, i64, i64),
	PayOff(i64, i64),
	Drop(usize),
	Move(usize, i64),
	Says(i64),
	Clear(usize),
	Retype(usize, i64),
	Use(usize),
}

fn steps() -> impl proptest::strategy::Strategy<Value = Step> {
	use proptest::prelude::{Just, Strategy};
	proptest::prop_oneof![
		(0..60i64, 0..9_000i64, 1..9_000i64).prop_map(|(at, one, two)| Step::Pay(at, one, two)),
		(0..60i64, 0..9_000i64).prop_map(|(at, interest)| Step::PayOff(at, interest)),
		(0..60i64).prop_map(|at| Step::PayOff(at, 0)),
		(0..60i64, 1..9_000i64).prop_map(|(at, interest)| Step::Pay(at, 0, interest)),
		(0..5usize).prop_map(Step::Drop),
		(0..5usize, 0..60i64).prop_map(|(nth, at)| Step::Move(nth, at)),
		(0..20_000i64).prop_map(Step::Says),
		(0..5usize).prop_map(Step::Clear),
		(0..5usize, 1..12_000i64).prop_map(|(nth, amount)| Step::Retype(nth, amount)),
		(0..5usize).prop_map(Step::Use),
		(0..60i64, proptest::option::of(1..40i64)).prop_map(|(at, long)| Step::Stretch(at, long)),
		Just(Step::Unstretch),
	]
}

fn any_offer(book: &Book, nth: usize) -> Option<Revised> {
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let mut found = interest.revised(&loan()).unwrap();
	let nth = nth.checked_rem(found.len())?;
	Some(found.swap_remove(nth))
}

/// The day the last stretch without payments starts.
fn last_stretch(book: &Book) -> Option<String> {
	let last = book.data().spans_of(&loan()).last();
	last.map(|span| span.from.to_string())
}

fn take(book: &mut Book, start: &str, step: Step) {
	let nth_of = |rows: Vec<Transaction>, nth: usize| {
		let len = rows.len();
		rows.into_iter().nth(nth.checked_rem(len).unwrap_or(0))
	};
	let payments = |book: &Book| -> Vec<Transaction> {
		let is_line = |row: &Transaction| matches!(row.split, SplitRole::Child { .. });
		let rows = book.data().transactions.values().filter(|row| {
			row.account.as_str() == "checking"
				&& !row.tombstone
				&& !row.starting_balance
				&& !is_line(row)
		});
		rows.cloned().collect()
	};
	let open = |book: &Book| -> Vec<Transaction> {
		let rows = book.data().added_interest_rows();
		let rows = rows.filter(|added| !added.row.cleared);
		rows.map(|added| added.row.clone()).collect()
	};
	match step {
		Step::Pay(at, principal, interest) => {
			pay(book, &date_after(start, at), principal + interest, interest);
		}
		Step::PayOff(at, interest) => {
			let whole = owed(book);
			if whole > 0 {
				pay(book, &date_after(start, at), whole + interest, interest);
			}
		}
		Step::Drop(nth) => {
			if let Some(row) = nth_of(payments(book), nth) {
				book.act(|data, _, _| transactions::delete(data, &row.id))
					.unwrap();
			}
		}
		Step::Move(nth, at) => {
			if let Some(row) = nth_of(payments(book), nth) {
				book.act(|data, _, clock| {
					let mut draft = transactions::draft_of(data, &row.id)?;
					draft.date = day(&date_after(start, at));
					transactions::edit(data, &row.id, &draft, None, clock)
				})
				.unwrap();
			}
		}
		Step::Says(figure) => saves(book, |details| details.unpaid = Some(cents(figure))),
		Step::Clear(nth) => {
			if let Some(row) = nth_of(open(book), nth) {
				write(
					book,
					Transaction {
						cleared: true,
						..row
					},
				);
			}
		}
		Step::Retype(nth, amount) => {
			if let Some(row) = nth_of(open(book), nth) {
				write(
					book,
					Transaction {
						amount: cents(-amount),
						..row
					},
				);
			}
		}
		Step::Use(nth) => {
			if let Some(found) = any_offer(book, nth) {
				uses(book, &found);
			}
		}
		Step::Stretch(at, long) => {
			let until = long.map(|long| date_after(start, at + long));
			let new = stretch(&date_after(start, at), until.as_deref());
			let from = last_stretch(book);
			drop(set_span(book, from.as_deref(), Some(new)));
		}
		Step::Unstretch => {
			if let Some(from) = last_stretch(book) {
				drop(set_span(book, Some(&from), None));
			}
		}
	}
}

proptest::proptest! {
	#![proptest_config(random::same_cases())]

	/// Right after a save, the total at the figure's day is what was typed, or
	/// what was already there if that is more.
	#[test]
	fn a_save_comes_to_what_was_typed(
		stops in 0..60i64,
		ends in proptest::option::of(1..60i64),
		paid in proptest::collection::vec((0..90i64, 100..6_000i64, 0..4_000i64), 1..4),
		figures in proptest::collection::vec(0..20_000i64, 1..4),
		monthly: bool,
	) {
		let start = "2026-11-01";
		let mut book = owing(start, AccountLabel::AutoLoan, 1_200_000);
		saves(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.payment_day = Some(1);
			if monthly {
				by_month(details);
			}
		});
		book.today = day(&date_after(start, 95));
		let until = ends.map(|ends| date_after(start, stops + ends));
		let first = date_after(start, stops);
		set_span(&mut book, None, Some(stretch(&first, until.as_deref()))).unwrap();
		let today = book.today.to_string();
		run(&mut book, &today);
		for (at, principal, interest) in &paid {
			pay(&mut book, &date_after(start, *at), principal + interest, *interest);
		}
		uses_all(&mut book);
		for figure in figures {
			let before = says(&book);
			if figure == before {
				continue;
			}
			let (more, short) = compared(&book, figure);
			says_unpaid(&mut book, figure);
			let shown = says(&book);
			proptest::prop_assert_eq!(short, None);
			proptest::prop_assert_eq!(shown - figure, more.unwrap_or(0));
			proptest::prop_assert!(shown >= figure);
			proptest::prop_assert!(shown == figure || shown <= before.max(figure), "{} {} {}", before, figure, shown);
		}
	}

	/// Clearing or retyping one of our rows with nothing offered changes no
	/// other row, offer or unpaid figure, now or a month later.
	#[test]
	fn an_answered_row_changes_nothing_else(
		paid in proptest::collection::vec((1..90i64, 0..6_000i64, 0..9_000i64), 0..5),
		typed_on in proptest::collection::vec((0..90i64, 0..20_000i64), 0..3),
		(nth, retyped) in (0..8usize, proptest::option::of(1..9_000i64)),
		monthly: bool,
	) {
		let start = "2026-11-01";
		let mut book = owing(start, AccountLabel::AutoLoan, 1_200_000);
		saves(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.payment_day = Some(1);
			details.paying = not_since(start);
			if monthly {
				by_month(details);
			}
		});
		let mut paid = paid;
		paid.sort_unstable();
		for (at, principal, interest) in &paid {
			if principal + interest > 0 {
				let on = date_after(start, *at);
				run(&mut book, &on);
				pay(&mut book, &on, principal + interest, *interest);
				if let Some((_, figure)) = typed_on.iter().find(|(after, _)| after % 3 == at % 3) {
					saves(&mut book, |details| details.unpaid = Some(cents(*figure)));
				}
			}
		}
		run(&mut book, &date_after(start, 95));
		uses_all(&mut book);
		let rows: Vec<Transaction> = book
			.data()
			.added_interest_rows()
			.map(|added| added.row.clone())
			.collect();
		if rows.is_empty() {
			return Ok(());
		}
		let row = rows[nth % rows.len()].clone();
		let mut answered = Book::with(&book.today.to_string(), |data| data.clone_from(book.data()));
		let own = match retyped {
			Some(amount) => Transaction { amount: cents(-amount), ..row.clone() },
			None => Transaction { cleared: true, ..row.clone() },
		};
		let differs = (row.amount.minor() - own.amount.minor()).abs();
		write(&mut answered, own);
		for later in [95, 126] {
			let on = date_after(start, later);
			run(&mut book, &on);
			run(&mut answered, &on);
			let others = |book: &Book| -> Vec<(TransactionId, CivilDate, i64)> {
				let rows = book.data().added_interest_rows();
				let rows = rows.filter(|added| added.row.id != row.id);
				let mut rows: Vec<_> = rows
					.map(|added| (added.row.id.clone(), added.row.date, added.row.amount.minor()))
					.collect();
				rows.sort_by_key(|one| (one.1, one.2));
				rows
			};
			let (was, now) = (others(&book), others(&answered));
			// A payment of interest in a row someone retyped can pay other days,
			// and a figure typed after it is less by what is in the books.
			let is_paid = paid.iter().any(|(.., interest)| *interest > 0);
			let is_before = figures(&book).iter().any(|figure| figure.day >= row.date);
			if differs == 0 || !is_paid && !is_before {
				proptest::prop_assert_eq!(was.len(), now.len());
				let cent = i64::from(!monthly);
				for (one, two) in was.iter().zip(&now) {
					proptest::prop_assert_eq!(one.1, two.1);
					proptest::prop_assert!((one.2 - two.2).abs() <= cent, "{:?} {:?}", one, two);
				}
				proptest::prop_assert!(offers(&answered).is_empty(), "{:?}", offers(&answered));
			}
			if differs == 0 {
				proptest::prop_assert!((says(&book) - says(&answered)).abs() <= i64::from(!monthly));
			}
		}
	}

	/// Whatever was paid, typed, cleared or retyped before, in any order, a row
	/// holds what was offered once Use is pressed, and using every offer ends at
	/// the same figures in any order (INT-6.6).
	#[test]
	fn use_settles_everything_in_the_end(
		taken in proptest::collection::vec(steps(), 1..12),
		order in proptest::collection::vec(0..5usize, 1..6),
		monthly: bool,
	) {
		let start = "2026-11-01";
		let mut book = owing(start, AccountLabel::AutoLoan, 1_200_000);
		saves(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.payment_day = Some(1);
			details.paying = not_since(start);
			if monthly {
				by_month(details);
			}
		});
		run(&mut book, &date_after(start, 60));
		// A stretch taken out after a payoff leaves the loan overpaid.
		let moves = |step: &Step| matches!(step, Step::Stretch(..) | Step::Unstretch);
		let same_stretch = !taken.iter().any(moves);
		for step in taken {
			take(&mut book, start, step);
			let today = book.today.to_string();
			run(&mut book, &today);
		}
		let mut oldest_first = Book::with(&book.today.to_string(), |data| data.clone_from(book.data()));
		uses_all(&mut oldest_first);
		let mut used = 0;
		let mut order = order.into_iter().cycle();
		while let Some(found) = any_offer(&book, order.next().unwrap()) {
			uses(&mut book, &found);
			let row = &book.data().transactions[&found.row];
			let holds = if row.tombstone { Money::ZERO } else { row.amount };
			proptest::prop_assert_eq!(holds, found.now, "{:?}", found);
			let again = (0..offers(&book).len()).filter_map(|nth| any_offer(&book, nth));
			let again: Vec<_> = again.filter(|one| one.row == found.row).collect();
			proptest::prop_assert!(again.is_empty(), "{:?} again: {:?}", found, again);
			used += 1;
			proptest::prop_assert!(used < 40, "never settles: {:?}", offers(&book));
		}
		let ends = |book: &Book| (added(book), says(book), owed(book), unpaid(book));
		proptest::prop_assert_eq!(ends(&book), ends(&oldest_first));
		run(&mut book, &date_after(start, 95));
		uses_all(&mut book);
		let loan_rows = book.data().transactions.values().filter(|row| {
			row.account == loan() && !row.tombstone && row.transfer.is_some()
		});
		let last_paid = loan_rows.map(|row| row.date).max();
		let last = figures(&book).into_iter().max_by_key(|figure| figure.day);
		let last = last.filter(|figure| last_paid.is_none_or(|paid| paid <= figure.day));
		let is_ours = |figure: &UnpaidFigure| {
			let row = book.data().unpaid_row(figure);
			row.is_none_or(|row| !row.cleared && figure.computed == Some(row.amount))
		};
		if let Some(figure) = last.filter(|figure| same_stretch && is_ours(figure)) {
			let unpaid = figure.figure.minor().min(says(&book));
			let holds = unpaid == 0 || owed(&book) >= unpaid;
			proptest::prop_assert!(holds, "{} beside {}", owed(&book), unpaid);
		}
	}

	/// A monthly payoff with interest takes the month in progress once, on any
	/// day of it, with or without a stretch or a figure (INT-4.2).
	#[test]
	fn a_monthly_payoff_takes_the_month_in_progress_once(
		at in 1..27i64,
		since in proptest::option::of(1..27i64),
		typed in proptest::option::of(1..6_000i64),
		(over, interest) in (0..14_000i64, 1..9_000i64),
	) {
		let last = "2027-01-05";
		let paid = date_after(last, at);
		let since = since.filter(|since| at + since < 27);
		let since = since.map(|since| date_after(last, at + since));
		let mut book = january_payoff(typed, since.as_deref());
		pay(&mut book, &paid, 1_200_000 + over + interest, interest);
		uses_all(&mut book);
		let (entry, february) = if since.is_some() {
			let left = (typed.unwrap_or(0) - interest).max(0);
			let entry = left.min(over);
			(entry, (over - entry).min(6_800))
		} else {
			(0, 0)
		};
		// An entry a cent off stays as it is.
		let apart = (owed(&book) - (entry + february - over)).abs();
		proptest::prop_assert!(apart <= 1, "{} against {}", owed(&book), entry + february - over);
		for later in ["2027-02-04", "2027-02-20", "2027-03-20"] {
			run(&mut book, later);
			proptest::prop_assert!(offers(&book).is_empty());
			if since.is_none() {
				proptest::prop_assert_eq!(unpaid(&book), 0, "{}", later);
			}
		}
	}

	/// Adding a stretch and deleting it, or moving the last payment and putting
	/// it back, leaves everything as it was.
	#[test]
	fn a_change_put_back_leaves_everything_as_it_was(
		(at, figure) in (1..90i64, 0..20_000i64),
		(later, length) in (31..60i64, 1..30i64),
		moved in 1..90i64,
	) {
		let start = "2026-11-01";
		let mut book = owing(start, AccountLabel::AutoLoan, 1_200_000);
		saves(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.paying = not_since(start);
		});
		run(&mut book, &date_after(start, 95));
		pay(&mut book, &date_after(start, at), 2_000, 0);
		saves(&mut book, |details| details.unpaid = Some(cents(figure)));
		let ended = date_after(start, 95);
		set_span(&mut book, Some(start), Some(stretch(start, Some(&ended)))).unwrap();
		run(&mut book, &date_after(start, 190));
		uses_all(&mut book);
		let now = |book: &Book| (added(book), offers(book), says(book), figures(book), unpaid(book));
		let before = now(&book);

		let first = date_after(start, 95 + later);
		let last = date_after(start, 95 + later + length);
		set_span(&mut book, None, Some(stretch(&first, Some(&last)))).unwrap();
		let today = book.today.to_string();
		run(&mut book, &today);
		set_span(&mut book, Some(&first), None).unwrap();
		proptest::prop_assert_eq!(now(&book), before.clone());

		let was = form(&book).details.last_payment.unwrap();
		// The form goes on showing the payment in the register over an earlier date.
		if moved > at && plan(&book, |details| details.last_payment = Some(day(&date_after(start, moved)))).is_ok() {
			last_paid(&mut book, Some(&date_after(start, moved)));
			last_paid(&mut book, Some(&was.to_string()));
			let (rows, offers, shown, figures, unpaid) = now(&book);
			let shows = (before.2 - shown).abs() <= 1;
			proptest::prop_assert!(shows, "{} against {}", shown, before.2);
			proptest::prop_assert_eq!((rows, offers, before.2, figures, unpaid), before);
		}
	}

	/// The same facts recorded in another order come to the same.
	#[test]
	fn the_order_things_are_recorded_in_changes_nothing(
		(at, figure) in (31..60i64, 0..20_000i64),
		stops in 1..30i64,
		order in 0..2usize,
	) {
		let start = "2026-11-01";
		let on = date_after(start, at);
		let from = date_after(start, stops);
		let books = [false, true].map(|flipped| {
			let mut book = owing(start, AccountLabel::AutoLoan, 1_200_000);
			saves(&mut book, |details| {
				details.rate_e8 = Some(RATE);
				details.last_payment = Some(day(start));
			});
			book.today = day(&date_after(start, 95));
			let stretched = |book: &mut Book| {
				set_span(book, None, Some(stretch(&from, None))).unwrap();
				run(book, &date_after(start, 95));
			};
			if flipped && order == 0 {
				stretched(&mut book);
			}
			pay(&mut book, &on, 2_000, 0);
			if flipped && order == 1 {
				stretched(&mut book);
			}
			if !flipped {
				stretched(&mut book);
			}
			saves(&mut book, |details| details.unpaid = Some(cents(figure)));
			uses_all(&mut book);
			(added(&book), says(&book))
		});
		proptest::prop_assert_eq!(&books[0], &books[1]);
	}
}

#[test]
fn a_figure_typed_while_paying_goes_to_the_next_payment() {
	let mut book = paid_in_december(2_000, 5_000);
	assert_eq!((says(&book), typed(&book)), (5_000, vec![]));
	book.today = day("2027-02-10");
	assert_eq!(unpaid(&book), 17_519);
}
