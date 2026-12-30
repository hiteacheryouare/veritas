//! docs/finance/interest.md INT-4 and INT-11.1: what a loan's details set up,
//! and what happens to its interest while nobody is paying it.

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

use book::{Book, Lent, add_loan, bill, cents, day, exact, monthly};
use veritas_domain::{
	AccountId, AccountInterest, AccountLabel, AccountMeta, BudgetData, CategoryId, CivilDate,
	CoreError, HeldDays, InterestPeriod, InterestPeriodRow, LoanMethod, Money, PayeeId,
	PeriodStatus, RateBasis, Row, ScheduleId, SpanReason, Transaction, TransactionId,
};
use veritas_rules::{
	Bill, InterestBook, LinkedRows, LoanFacts, LoanQuestion, Rest, RuleBook, Sides, WholePayment,
};
use veritas_session::interest::{
	self, BillSwitch, ChargedOnAdded, LoanChange, LoanDetails, LoanForm, Paying, RateEntry,
	SpanEntry, StillBuilding,
};
use veritas_session::loans::{self, Parts, PaymentDraft};
use veritas_session::payees;
use veritas_session::transactions::{self, Draft};

const RATE: i64 = 6_800_000;

fn loan() -> AccountId {
	AccountId::new("debt")
}

fn owing(today: &str, label: AccountLabel, owed: i64) -> Book {
	Book::with(today, |data| {
		let meta = AccountMeta {
			label: Some(label.code().to_owned()),
			..AccountMeta::default()
		};
		add_loan(data, "debt", owed, Lent::from(meta));
	})
}

fn form(book: &Book) -> LoanForm {
	interest::loan_form(book.data(), &loan(), book.today).unwrap()
}

fn plan(book: &Book, change: impl Fn(&mut LoanDetails)) -> Result<LoanChange, CoreError> {
	let mut wanted = form(book).details;
	change(&mut wanted);
	interest::save_loan(book.data(), &loan(), &wanted, book.today)
}

fn save(book: &mut Book, change: impl Fn(&mut LoanDetails)) -> LoanChange {
	let planned = plan(book, change).unwrap();
	let rows = planned.rows.clone();
	book.act(|_, _, _| Ok(rows.clone())).unwrap();
	planned
}

fn not_since(since: &str) -> Paying {
	Paying::No {
		since: day(since),
		interest: StillBuilding::Yes,
		added: ChargedOnAdded::NotYet,
	}
}

fn not_building(since: &str, again: Option<&str>) -> Paying {
	Paying::No {
		since: day(since),
		interest: StillBuilding::No {
			again: again.map(day),
		},
		added: ChargedOnAdded::NotYet,
	}
}

fn paying_from(first: &str) -> Paying {
	Paying::Yes {
		first_payment: Some(day(first)),
	}
}

fn starts(book: &Book) -> CivilDate {
	book.data().account_interest[&loan()].accrue_from
}

fn run(book: &mut Book, today: &str) -> usize {
	book.today = day(today);
	let daily = interest::daily(book.data(), book.today, 1.0).unwrap();
	book.found(|_| daily.held.clone());
	if !daily.added.is_empty() {
		book.act(|_, _, _| Ok(daily.booked.clone())).unwrap();
	}
	daily.added.len()
}

fn added(book: &Book) -> Vec<(String, i64)> {
	let rows = book.data().interest_periods.values();
	rows.filter_map(|period| book.data().interest_row(period))
		.map(|row| (row.date.to_string(), row.amount.minor()))
		.collect()
}

fn waiting(book: &Book) -> Vec<(String, i64)> {
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let entries = interest.waiting(&loan()).unwrap().into_iter();
	entries
		.map(|entry| (entry.end.to_string(), entry.amount.minor()))
		.collect()
}

fn rows(expected: &[(&str, i64)]) -> Vec<(String, i64)> {
	let rows = expected.iter();
	rows.map(|(date, amount)| ((*date).to_owned(), *amount))
		.collect()
}

fn owed(book: &Book) -> i64 {
	-loans::balance_on(book.data(), &loan(), book.today)
		.unwrap()
		.minor()
}

fn unpaid(book: &Book) -> i64 {
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let unpaid = interest.unpaid(&loan(), book.today).unwrap().unwrap();
	unpaid.interest.minor()
}

fn question(book: &Book) -> Option<LoanQuestion> {
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	interest.question(&loan(), false).unwrap()
}

fn rates(book: &Book) -> Vec<(Option<String>, i64)> {
	let account = loan();
	let rates = book.data().rates_of(&account);
	rates
		.map(|rate| (rate.from.map(|from| from.to_string()), rate.rate_e8))
		.collect()
}

fn draft(date: &str, total: i64, interest: i64) -> PaymentDraft {
	PaymentDraft {
		id: None,
		from: AccountId::new("checking"),
		loan: loan(),
		date: day(date),
		parts: Parts {
			total: cents(total),
			interest: cents(interest),
			escrow: cents(0),
			fees: cents(0),
		},
		principal_category: CategoryId::new("principal"),
		interest_category: Some(CategoryId::new("interest")),
		escrow_category: None,
		fees_category: None,
		notes: None,
		cleared: true,
		fund_principal: false,
		sides: Sides::new(),
	}
}

fn pay(book: &mut Book, date: &str, total: i64, interest: i64) {
	let draft = draft(date, total, interest);
	book.act(|data, today, clock| {
		let rules = RuleBook::new(data);
		loans::record_payment(data, &draft, &rules, today, clock).map(|(rows, _)| rows)
	})
	.unwrap();
}

fn loan_bill(start: &str, amount: i64) -> Bill {
	Bill {
		payee: Some(PayeeId::new("to-debt")),
		category: Some(CategoryId::new("principal")),
		..bill(exact(-amount), monthly(start))
	}
}

/// Every INT-11.1 row about a loan.
#[test]
fn where_a_loans_interest_starts() {
	let start = |label, day_due: Option<u8>, last: Option<&str>, first: Option<&str>| {
		let mut book = owing("2027-01-10", label, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.payment_day = day_due;
			details.last_payment = last.map(day);
			details.first_due = first.map(day);
		});
		let settings = &book.data().account_interest[&loan()];
		let method = settings.loan_method().unwrap();
		(
			settings.accrue_from.to_string(),
			settings.interest_day,
			method,
		)
	};
	let (mortgage, car) = (AccountLabel::Mortgage, AccountLabel::AutoLoan);
	let monthly = LoanMethod::Monthly;
	for (day_due, last, first, from, on) in [
		(Some(1), Some("2026-12-28"), None, "2027-01-02", 1),
		(Some(1), Some("2027-01-05"), None, "2027-01-02", 1),
		(Some(1), Some("2027-01-01"), None, "2027-01-02", 1),
		(Some(1), Some("2026-12-10"), None, "2026-12-02", 1),
		(Some(15), Some("2026-12-14"), None, "2026-12-16", 15),
		(Some(1), None, Some("2027-05-01"), "2027-04-02", 1),
		(None, None, Some("2027-05-10"), "2027-04-11", 10),
		(None, None, None, "2027-01-02", 1),
	] {
		let expected = (from.to_owned(), on, monthly);
		assert_eq!(start(mortgage, day_due, last, first), expected, "{last:?}");
	}
	assert_eq!(
		start(car, Some(10), Some("2027-01-05"), None),
		("2027-01-05".to_owned(), 31, LoanMethod::Daily365)
	);
	assert_eq!(
		start(AccountLabel::StudentLoan, None, None, None),
		("2026-01-01".to_owned(), 31, LoanMethod::Daily36525),
		"no payment yet, so from the day it was lent"
	);
}

/// A payment looks as far ahead as the loan's bill does.
#[test]
fn a_bill_on_the_sixteenth_keeps_its_place() {
	for paid in ["2026-12-16", "2026-12-18"] {
		let mut book = owing("2026-12-20", AccountLabel::Mortgage, 30_000_000);
		book.add("due", &loan_bill("2027-01-16", 204_000));
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.payment_day = Some(1);
			details.last_payment = Some(day(paid));
		});
		assert_eq!(starts(&book), day("2027-01-02"), "{paid}");
	}
}

#[test]
fn the_form_opens_as_it_was_saved() {
	let mut book = owing("2027-01-10", AccountLabel::StudentLoan, 1_200_000);
	let fresh = form(&book);
	assert!(!fresh.tracked);
	assert_eq!(fresh.details.method, LoanMethod::Daily36525);
	assert_eq!(fresh.details.check_months, Some(12));
	assert_eq!(fresh.details.rate_e8, None);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.payment = Some(cents(20_000));
		details.payment_day = Some(15);
		details.lender = Some("  First Lender ".to_owned());
		details.unpaid = Some(cents(450));
		details.check_months = None;
	});
	let saved = form(&book);
	assert!(saved.tracked);
	assert_eq!(saved.details.lender.as_deref(), Some("First Lender"));
	assert_eq!(saved.details.unpaid, Some(cents(450)));
	assert_eq!(saved.details.check_months, None);
	let nothing = LoanChange {
		said_unpaid: Some(cents(450)),
		..LoanChange::default()
	};
	assert_eq!(plan(&book, |_| {}).unwrap(), nothing);
	let from = starts(&book);
	save(&mut book, |details| details.payment = Some(cents(25_000)));
	assert_eq!(starts(&book), from, "only what changed is worked out again");
	pay(&mut book, "2027-01-10", 20_000, 4_000);
	assert_eq!(form(&book).details.unpaid, None, "the payment covered it");
	assert_eq!(plan(&book, |_| {}).unwrap(), LoanChange::default());
}

#[test]
fn what_the_form_refuses() {
	let mut book = owing("2027-01-10", AccountLabel::StudentLoan, 1_200_000);
	let no = |book: &Book, change: fn(&mut LoanDetails)| assert!(plan(book, change).is_err());
	no(&book, |details| details.paying = not_since("2027-01-01"));
	save(&mut book, |details| details.rate_e8 = Some(RATE));
	no(&book, |details| details.rate_e8 = None);
	let above = plan(&book, |details| details.rate_e8 = Some(1_000_000_010));
	assert_eq!(
		above.unwrap_err().to_string(),
		CoreError::Invalid("Enter a rate from 0% to 1,000%.".to_owned()).to_string()
	);
	no(&book, |details| {
		details.last_payment = Some(day("2027-01-11"))
	});
	no(&book, |details| details.unpaid = Some(cents(-1)));
	no(&book, |details| details.paying = not_since("2027-01-11"));
	pay(&mut book, "2027-01-05", 20_000, 4_000);
	no(&book, |details| details.paying = not_since("2027-01-05"));
	save(&mut book, |details| {
		details.paying = not_since("2027-01-06")
	});
	no(&book, |details| {
		details.paying = Paying::Yes {
			first_payment: None,
		};
	});
	no(&book, |details| details.paying = paying_from("2027-01-05"));
}

/// INT-2.1.
#[test]
fn a_loan_grows_by_hundreds_of_percent() {
	for (rate_e8, method, expected) in [
		(400_000_000, LoanMethod::Daily365, [-407_671, -368_219]),
		(1_000_000_000, LoanMethod::Daily365, [-1_019_178, -920_548]),
		(400_000_000, LoanMethod::Monthly, [-400_000, -400_000]),
		(1_000_000_000, LoanMethod::Monthly, [-1_000_000, -1_000_000]),
	] {
		let mut book = owing("2027-01-01", AccountLabel::PersonalLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(rate_e8);
			details.method = method;
			details.payment_day = Some(1);
			details.paying = not_since("2027-01-01");
		});
		run(&mut book, "2027-03-01");
		let amounts: Vec<i64> = added(&book).iter().map(|(_, amount)| *amount).collect();
		assert_eq!(amounts, expected, "{rate_e8} {method:?}");
	}
}

/// Interest on interest at 1,000% passes what an account can hold in 4 years.
#[test]
fn a_loan_that_outgrows_what_we_can_hold_is_refused_whole() {
	let book = owing("2027-01-01", AccountLabel::PersonalLoan, 1_200_000);
	let planned = plan(&book, |details| {
		details.rate_e8 = Some(1_000_000_000);
		details.method = LoanMethod::Daily365;
		details.paying = Paying::No {
			since: day("2020-01-01"),
			interest: StillBuilding::Yes,
			added: ChargedOnAdded::AsAdded,
		};
	})
	.unwrap();
	let answers = (planned.stays, planned.removed.payments);
	let when = (book.today, 0.0);
	let saved = interest::with_changes(book.data(), &loan(), planned.rows, answers, when);
	assert!(matches!(saved, Err(CoreError::Overflow)), "{saved:?}");
}

/// INT-4.6's rows, through the form and the daily run.
#[test]
fn a_loan_nobody_is_paying_grows_by_its_interest() {
	let mut book = owing("2027-01-01", AccountLabel::StudentLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = Paying::No {
			since: day("2027-01-01"),
			interest: StillBuilding::Yes,
			added: ChargedOnAdded::From(day("2027-07-01")),
		};
	});
	assert_eq!(run(&mut book, "2027-07-01"), 6);
	let six = [
		("2027-01-31", -6_926),
		("2027-02-28", -6_255),
		("2027-03-31", -6_926),
		("2027-04-30", -6_702),
		("2027-05-31", -6_926),
		("2027-06-30", -6_702),
	];
	assert_eq!(added(&book), rows(&six));
	assert_eq!(owed(&book), 1_240_437);
	assert_eq!(run(&mut book, "2027-08-01"), 1);
	assert_eq!(added(&book)[6].1, -7_159);
	assert_eq!(unpaid(&book), 0);
	assert_eq!(
		form(&book).details.paying,
		Paying::No {
			since: day("2027-01-01"),
			interest: StillBuilding::Yes,
			added: ChargedOnAdded::From(day("2027-07-01")),
		}
	);
}

/// INT-4.1f, a payment already made.
#[test]
fn paying_again_ends_the_stretch_the_day_before() {
	let mut book = owing("2027-01-01", AccountLabel::StudentLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2027-01-01");
	});
	run(&mut book, "2027-03-01");
	book.today = day("2027-03-10");
	assert_eq!(question(&book), None);
	pay(&mut book, "2027-03-10", 20_000, 0);
	run(&mut book, "2027-04-02");
	assert_eq!(added(&book).len(), 3);
	let Some(LoanQuestion::PayingAgain { date, amount, .. }) = question(&book) else {
		panic!("a payment while it isn't being paid asks");
	};
	assert_eq!((date, amount), (day("2027-03-10"), cents(20_000)));

	let change = save(&mut book, |details| {
		details.paying = paying_from("2027-03-10")
	});
	// 9 days on 1200000: 2010.6.
	assert_eq!(
		reworked(&change.reworked),
		[moved(("2027-03-31", 6_898), ("2027-03-09", 2_011))]
	);
	assert_eq!(change.adds_through, Some(day("2027-03-09")));
	assert_eq!(question(&book), None);
	assert_eq!(added(&book)[2], ("2027-03-09".to_owned(), -2_011));
	assert_eq!(run(&mut book, "2027-04-02"), 0);
	assert_eq!(
		form(&book).details.paying,
		Paying::Yes {
			first_payment: None
		}
	);
	book.undo();
	assert_eq!(
		added(&book)[2].0,
		"2027-03-31",
		"one step takes it all back"
	);
}

#[test]
fn a_first_payment_to_come_ends_it_on_the_interest_day_before() {
	let mut book = owing("2027-01-01", AccountLabel::StudentLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2027-01-01");
	});
	run(&mut book, "2027-03-05");
	let change = plan(&book, |details| details.paying = paying_from("2027-03-15")).unwrap();
	assert_eq!((change.adds_through, change.removed.dates.len()), (None, 0));
	let change = save(&mut book, |details| {
		details.paying = paying_from("2027-04-15")
	});
	assert_eq!(change.adds_through, Some(day("2027-03-31")));
	assert_eq!(run(&mut book, "2027-04-02"), 1);
	assert_eq!(run(&mut book, "2027-06-01"), 0);

	let again = save(&mut book, |details| {
		details.paying = not_since("2027-04-01")
	});
	assert_eq!(again.removed.rows.len(), 0);
	assert_eq!(book.data().interest_spans.len(), 1, "it goes on as one");
	assert_eq!(run(&mut book, "2027-06-01"), 2);
}

#[test]
fn a_cleared_row_keeps_its_days() {
	let mut book = owing("2027-01-01", AccountLabel::StudentLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2027-01-01");
	});
	run(&mut book, "2027-03-01");
	book.found(|data| {
		let period = &data.interest_periods[&(loan(), day("2027-02-28"))];
		let mut row = data.interest_row(period).unwrap().clone();
		row.cleared = true;
		vec![Row::Transaction(row)]
	});
	let refused = plan(&book, |details| details.paying = paying_from("2027-02-10"));
	assert_eq!(
		refused.unwrap_err().to_string(),
		"The interest added on Feb 28, 2027 is cleared, so this change can't leave it out."
	);
	plan(&book, |details| details.paying = paying_from("2027-03-01")).unwrap();
	let later = plan(&book, |details| details.paying = not_since("2027-02-01")).unwrap();
	assert_eq!(later.removed.dates, [day("2027-01-31")]);
	assert_eq!(later.removed.total, cents(6_926));
}

/// INT-4.10.
#[test]
fn a_loan_whose_interest_stopped_adds_nothing_until_it_starts_again() {
	let mut book = owing("2027-01-01", AccountLabel::StudentLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_building("2027-01-01", None);
	});
	let zero = Some("2027-01-01".to_owned());
	assert_eq!(rates(&book), [(None, RATE), (zero.clone(), 0)]);
	let settings = &book.data().account_interest[&loan()];
	assert_eq!(settings.rate_check_months, Some(6), "so it isn't forgotten");
	assert_eq!(run(&mut book, "2027-03-01"), 0);
	assert_eq!(question(&book), None);
	let opened = form(&book).details;
	assert_eq!(opened.rate_e8, Some(RATE), "the rate it goes back to");
	assert_eq!(opened.paying, not_building("2027-01-01", None));

	save(&mut book, |details| {
		details.paying = not_building("2027-01-01", Some("2027-03-01"));
	});
	let march = Some("2027-03-01".to_owned());
	assert_eq!(rates(&book), [(None, RATE), (zero, 0), (march, RATE)]);
	assert_eq!(run(&mut book, "2027-04-01"), 1);
	assert_eq!(added(&book), rows(&[("2027-03-31", -6_926)]));

	book.undo();
	book.undo();
	save(&mut book, |details| {
		details.paying = not_since("2027-01-01")
	});
	assert_eq!(rates(&book), [(None, RATE)], "it was building all along");
	assert_eq!(
		run(&mut book, "2027-04-01"),
		2,
		"March waits, as it was undone"
	);
}

#[test]
fn paying_again_starts_a_stopped_rate() {
	let mut book = owing("2027-01-01", AccountLabel::StudentLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_building("2027-01-01", None);
	});
	book.today = day("2027-03-10");
	let change = save(&mut book, |details| {
		details.paying = paying_from("2027-04-15")
	});
	assert_eq!(
		change.adds_through, None,
		"nothing built, so nothing is added"
	);
	assert_eq!(rates(&book)[2], (Some("2027-04-15".to_owned()), RATE));
	assert_eq!(form(&book).details.rate_e8, Some(0), "until April 15");
	assert_eq!(plan(&book, |_| {}).unwrap(), LoanChange::default());
	assert_eq!(run(&mut book, "2027-04-15"), 0);
	assert_eq!(unpaid(&book), 0);
	assert_eq!(run(&mut book, "2027-04-29"), 0);
	// 14 days on 1200000.
	assert_eq!(unpaid(&book), 3_128);
}

/// INT-6.6 on a loan nobody pays: each month offers its own new figure, oldest
/// first, and the balance moves by what is used.
#[test]
fn a_rate_entered_late_is_offered_month_by_month() {
	let late = |method| {
		let mut book = owing("2027-01-01", AccountLabel::StudentLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.method = method;
			details.payment_day = Some(1);
			details.paying = not_since("2027-01-01");
		});
		for on in ["2027-02-01", "2027-03-01", "2027-04-01", "2027-05-01"] {
			run(&mut book, on);
		}
		book.act(|data, today, _| {
			let entry = RateEntry {
				from: Some(day("2027-02-10")),
				rate_e8: 5_800_000,
				basis: RateBasis::Nominal,
				waives_unpaid: false,
			};
			interest::set_rate(data, &loan(), &entry, today)
		})
		.unwrap();
		book
	};
	let changed = |book: &Book| {
		let linked = LinkedRows::new(book.data());
		let interest = InterestBook::new(&linked, book.today).unwrap();
		let changed = interest.revised(&loan()).unwrap().into_iter();
		changed
			.map(|one| {
				let end = one.period.end.to_string();
				(end, -one.recorded.minor(), -one.now.minor())
			})
			.collect::<Vec<_>>()
	};
	let answer = |book: &mut Book, uses: bool| {
		let end = day(&changed(book)[0].0);
		book.act(|data, today, _| {
			if uses {
				interest::use_new(data, &loan(), end, today)
			} else {
				interest::keep(data, &loan(), end, today)
			}
		})
		.unwrap();
	};
	let one = |end: &str, recorded, now| (end.to_owned(), recorded, now);

	let mut daily = late(LoanMethod::Daily365);
	// February is 9 days at 6.8% and 19 at 5.8%.
	let february = one("2027-02-28", 6_260, 5_635);
	let march = one("2027-03-31", 6_930, 5_911);
	let april = one("2027-04-30", 6_707, 5_721);
	assert_eq!(changed(&daily), [february, march.clone(), april.clone()]);
	assert_eq!(owed(&daily), 1_226_827);
	answer(&mut daily, true);
	assert_eq!(changed(&daily), [march, april.clone()]);
	assert_eq!(owed(&daily), 1_226_202);
	answer(&mut daily, false);
	assert_eq!(changed(&daily), [april]);
	assert_eq!(owed(&daily), 1_226_202, "March stays as recorded");
	answer(&mut daily, true);
	assert_eq!(changed(&daily), []);
	assert_eq!(owed(&daily), 1_225_216);

	let mut monthly = late(LoanMethod::Monthly);
	assert_eq!(changed(&monthly), [one("2027-04-01", 6_800, 5_800)]);
	answer(&mut monthly, true);
	assert_eq!(changed(&monthly), []);
	assert_eq!(owed(&monthly), 1_226_200);
}

/// INT-6.14: a monthly entry names the one rate its month used.
#[test]
fn a_waiting_month_names_the_rate_it_used() {
	let named = |method| {
		let mut book = owing("2027-01-02", AccountLabel::StudentLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.method = method;
			details.payment_day = Some(1);
			details.paying = not_since("2027-01-02");
		});
		book.act(|data, today, _| {
			let entry = RateEntry {
				from: Some(day("2027-02-10")),
				rate_e8: 5_800_000,
				basis: RateBasis::Nominal,
				waives_unpaid: false,
			};
			interest::set_rate(data, &loan(), &entry, today)
		})
		.unwrap();
		book.today = day("2027-05-02");
		let linked = LinkedRows::new(book.data());
		let interest = InterestBook::new(&linked, book.today).unwrap();
		let entries = interest.entries(&loan()).unwrap().into_iter();
		entries
			.map(|entry| {
				let rates = entry.rates.iter().map(|days| days.rate.rate_e8);
				(entry.end.to_string(), rates.collect::<Vec<_>>())
			})
			.collect::<Vec<_>>()
	};
	let of = |end: &str, rates: &[i64]| (end.to_owned(), rates.to_vec());
	assert_eq!(
		named(LoanMethod::Monthly)[..3],
		[
			of("2027-02-01", &[RATE]),
			of("2027-03-01", &[RATE]),
			of("2027-04-01", &[5_800_000]),
		]
	);
	assert_eq!(
		named(LoanMethod::Daily365)[..3],
		[
			of("2027-01-31", &[RATE]),
			of("2027-02-28", &[RATE, 5_800_000]),
			of("2027-03-31", &[5_800_000]),
		]
	);
}

/// A monthly month has the rate of its first day, the day after a due date.
#[test]
fn a_monthly_loan_stops_and_starts_building_on_a_due_date() {
	let mut book = owing("2027-02-10", AccountLabel::Mortgage, 30_000_000);
	pay(&mut book, "2027-02-01", 115_625, 0);
	save(&mut book, |details| {
		details.rate_e8 = Some(4_625_000);
		details.method = LoanMethod::Monthly;
		details.payment_day = Some(1);
	});
	let since = form(&book).since;
	assert_eq!(since, day("2027-02-02"));
	save(&mut book, |details| {
		details.paying = not_building("2027-02-02", None)
	});
	assert_eq!(run(&mut book, "2027-04-20"), 0);
	save(&mut book, |details| {
		details.paying = paying_from("2027-06-01")
	});
	assert_eq!(run(&mut book, "2027-06-01"), 0);
	assert_eq!(unpaid(&book), 115_179, "May");
}

fn stops_building(paid: &str, since: &str) -> Book {
	let mut book = owing("2027-02-10", AccountLabel::Mortgage, 30_000_000);
	pay(&mut book, paid, 115_625, 0);
	save(&mut book, |details| {
		details.rate_e8 = Some(4_625_000);
		details.method = LoanMethod::Monthly;
		details.payment_day = Some(1);
	});
	assert_eq!(form(&book).since, day(since));
	save(&mut book, |details| {
		details.paying = not_building(since, None)
	});
	book
}

/// INT-4.10: the day the last payment happened to be made never leaves a month
/// charged, and the day someone says payments started never leaves one free.
#[test]
fn a_monthly_loan_that_isnt_building_adds_no_month() {
	for (paid, since) in [
		("2027-01-28", "2027-01-29"),
		("2027-02-01", "2027-02-02"),
		("2027-02-03", "2027-02-04"),
		("2027-02-05", "2027-02-06"),
	] {
		for said in ["2027-05-20", "2027-06-05", "2027-06-20"] {
			let mut book = stops_building(paid, since);
			assert_eq!(rates(&book)[1], (Some(since.to_owned()), 0));
			for today in ["2027-03-01", "2027-03-02", "2027-05-20", said] {
				assert_eq!(run(&mut book, today), 0, "{paid} {today}");
				assert_eq!(unpaid(&book), 0, "{paid} {today}");
			}
			let change = save(&mut book, |details| {
				details.paying = paying_from("2027-06-05")
			});
			assert_eq!(change.adds_through, None, "{paid} {said}");
			assert_eq!(rates(&book)[2], (Some("2027-06-02".to_owned()), 4_625_000));
			assert_eq!(run(&mut book, "2027-07-01"), 0, "{paid} {said}");
			assert_eq!(unpaid(&book), 115_179, "{paid} {said}");
		}
	}
}

#[test]
fn a_month_that_stops_and_starts_building_is_charged() {
	let mut book = stops_building("2027-02-03", "2027-02-04");
	book.today = day("2027-02-25");
	save(&mut book, |details| {
		details.paying = paying_from("2027-02-20")
	});
	let stop = (Some("2027-02-04".to_owned()), 0);
	let start = (Some("2027-02-20".to_owned()), 4_625_000);
	assert_eq!(rates(&book)[1..], [stop, start]);
	assert!(book.data().interest_spans.is_empty());
	assert_eq!(run(&mut book, "2027-03-01"), 0);
	assert_eq!(unpaid(&book), 115_625);

	let mut book = stops_building("2027-02-01", "2027-02-02");
	book.today = day("2027-02-25");
	save(&mut book, |details| {
		details.paying = paying_from("2027-02-20")
	});
	assert_eq!(run(&mut book, "2027-03-01"), 0);
	assert_eq!(unpaid(&book), 115_179, "from the month's first day");

	let mut book = stops_building("2027-02-03", "2027-02-04");
	let paused = not_building("2027-02-04", Some("2027-02-20"));
	save(&mut book, |details| details.paying = paused);
	assert_eq!(form(&book).details.paying, paused);
	assert_eq!(run(&mut book, "2027-03-02"), 1);
	assert_eq!(added(&book), rows(&[("2027-03-01", -115_625)]));
}

#[test]
fn paying_again_the_month_a_rate_stopped_brings_it_back() {
	let mut book = stops_building("2027-02-01", "2027-02-02");
	save(&mut book, |details| {
		details.paying = not_since("2027-02-02")
	});
	assert_eq!(run(&mut book, "2027-04-20"), 2);
	book.act(|data, today, _| {
		let entry = RateEntry {
			from: Some(day("2027-04-10")),
			rate_e8: 0,
			basis: RateBasis::Nominal,
			waives_unpaid: false,
		};
		interest::set_rate(data, &loan(), &entry, today)
	})
	.unwrap();
	save(&mut book, |details| {
		details.paying = paying_from("2027-04-20");
	});
	assert_eq!(run(&mut book, "2027-05-01"), 0);
	assert!(unpaid(&book) > 115_000, "April");
}

/// INT-4.10: no day before the first payment builds, whenever it is entered.
#[test]
fn a_stopped_daily_loan_builds_from_its_first_payment() {
	// 43 days on 1200000 with the day before the stop, or 14.
	for (paid, since, first, built) in [
		(Some("2027-01-31"), "2027-02-01", "2027-02-20", 9_607),
		(Some("2027-02-03"), "2027-02-04", "2027-02-20", 9_607),
		(None, "2027-01-10", "2027-03-20", 3_128),
	] {
		for said in ["2027-02-10", first, "2027-03-25"] {
			let mut book = owing(since, AccountLabel::StudentLoan, 1_200_000);
			if let Some(paid) = paid {
				pay(&mut book, paid, 1_000, 1_000);
			}
			save(&mut book, |details| {
				details.rate_e8 = Some(RATE);
				details.paying = not_building(since, None);
			});
			run(&mut book, said);
			save(&mut book, |details| details.paying = paying_from(first));
			let start = (Some(first.to_owned()), RATE);
			assert_eq!(rates(&book).last(), Some(&start), "{since} {said}");
			book.today = book.today.max(day(first));
			run(&mut book, "2027-04-03");
			let total = owed(&book) - 1_200_000 + unpaid(&book);
			// The day before the stop is rounded apart when a row adds it.
			assert!(
				(built - 1..=built).contains(&total),
				"{since} {said} {total}"
			);
		}
	}
}

/// INT-4.10: a rate that goes to 0 later in a stretch leaves the months it was
/// building, whatever day the stretch began.
#[test]
fn a_stretch_that_was_building_keeps_its_first_month() {
	for (paid, since, month) in [
		("2027-02-01", "2027-02-02", -115_179),
		("2027-02-03", "2027-02-04", -115_625),
	] {
		for zero in ["2027-02-20", "2027-03-01"] {
			let mut book = stops_building(paid, since);
			save(&mut book, |details| details.paying = not_since(since));
			book.act(|data, today, _| {
				let entry = RateEntry {
					from: Some(day(zero)),
					rate_e8: 0,
					basis: RateBasis::Nominal,
					waives_unpaid: false,
				};
				interest::set_rate(data, &loan(), &entry, today)
			})
			.unwrap();
			run(&mut book, "2027-04-20");
			assert_eq!(
				added(&book),
				rows(&[("2027-03-01", month)]),
				"{paid} {zero}"
			);
		}
	}
}

/// INT-4.1a: a first payment with a month's interest due in it is named.
#[test]
fn a_first_payment_recorded_whole_is_named_when_a_month_is_due() {
	for (first, named) in [("2027-06-01", true), ("2027-06-05", false)] {
		let mut book = stops_building("2027-02-03", "2027-02-04");
		run(&mut book, "2027-06-10");
		whole(&mut book, first);
		let planned = plan(&book, |details| details.paying = paying_from(first)).unwrap();
		let payments = planned.removed.payments.iter();
		let days: Vec<_> = payments.map(|paid| paid.on).collect();
		assert_eq!(days == [day(first)], named, "{days:?}");
	}
}

/// INT-4.10: a stop on a due date is after the month that date ends.
#[test]
fn a_monthly_loan_that_stops_on_a_due_date_keeps_the_month_before() {
	let mut book = stops_building("2027-02-01", "2027-02-02");
	save(&mut book, |details| {
		details.paying = not_since("2027-02-02")
	});
	book.today = day("2027-03-01");
	save(&mut book, |details| {
		details.paying = not_building("2027-03-01", None);
	});
	assert_eq!(run(&mut book, "2027-04-20"), 1);
	assert_eq!(added(&book), rows(&[("2027-03-01", -115_179)]));
}

/// INT-4.10: a first payment on a due date carries the month before it.
#[test]
fn a_first_payment_on_a_due_date_carries_its_month() {
	for said in ["2027-05-20", "2027-06-01", "2027-06-10"] {
		let mut book = stops_building("2027-02-03", "2027-02-04");
		run(&mut book, said);
		save(&mut book, |details| {
			details.paying = paying_from("2027-06-01")
		});
		assert_eq!(rates(&book)[2], (Some("2027-05-02".to_owned()), 4_625_000));
		assert_eq!(
			preview(&book, "2027-06-01", 204_000, 0).interest,
			Some(cents(115_179)),
			"{said}"
		);
	}
}

#[test]
fn a_changed_rate_corrects_the_one_in_effect() {
	let mut book = owing("2027-01-10", AccountLabel::AutoLoan, 2_000_000);
	save(&mut book, |details| details.rate_e8 = Some(RATE));
	book.act(|data, today, _| {
		let entry = RateEntry {
			from: Some(day("2027-02-01")),
			rate_e8: 7_000_000,
			basis: RateBasis::Nominal,
			waives_unpaid: true,
		};
		interest::set_rate(data, &loan(), &entry, today)
	})
	.unwrap();
	book.today = day("2027-03-01");
	assert_eq!(form(&book).details.rate_e8, Some(7_000_000));
	save(&mut book, |details| details.rate_e8 = Some(7_100_000));
	let corrected = book.data().rate_entry_on(&loan(), book.today).unwrap();
	assert_eq!(
		(corrected.rate_e8, corrected.waives_unpaid),
		(7_100_000, true)
	);
	assert_eq!(rates(&book).len(), 2);
	save(&mut book, |details| details.method = LoanMethod::Monthly);
	assert_eq!(starts(&book), day("2026-01-02"));
}

/// INT-4.1c.
#[test]
fn ninety_days_without_a_payment_asks_once() {
	let mut book = owing("2027-01-10", AccountLabel::StudentLoan, 1_200_000);
	pay(&mut book, "2027-01-10", 20_000, 0);
	save(&mut book, |details| details.rate_e8 = Some(RATE));
	book.today = day("2027-04-09");
	assert_eq!(question(&book), None);
	book.today = day("2027-04-10");
	let asks = |on: &str| {
		Some(LoanQuestion::StillPaying {
			last_paid: Some(day(on)),
		})
	};
	assert_eq!(question(&book), asks("2027-01-10"));
	assert_eq!(form(&book).since, day("2027-01-11"));
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	assert_eq!(
		interest.question(&loan(), true).unwrap(),
		None,
		"a bill is due"
	);
	drop(interest);
	drop(linked);
	book.act(|data, today, _| interest::still_paying(data, &loan(), today))
		.unwrap();
	book.today = day("2027-09-01");
	assert_eq!(question(&book), None);
	pay(&mut book, "2027-09-01", 20_000, 0);
	book.today = day("2027-12-01");
	assert_eq!(question(&book), asks("2027-09-01"), "a new gap asks again");
}

#[test]
fn just_this_once_leaves_it_as_it_is() {
	let mut book = owing("2027-01-01", AccountLabel::StudentLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2027-01-01");
	});
	book.today = day("2027-01-20");
	pay(&mut book, "2027-01-20", 20_000, 0);
	assert!(question(&book).is_some());
	book.act(|data, today, _| interest::just_this_once(data, &loan(), today))
		.unwrap();
	pay(&mut book, "2027-01-20", 20_000, 0);
	assert_eq!(question(&book), None);
	assert_eq!(run(&mut book, "2027-02-01"), 1);
}

#[test]
fn its_bill_pauses_and_resumes_with_it() {
	let mut book = owing("2027-01-10", AccountLabel::StudentLoan, 1_200_000);
	book.add("due", &loan_bill("2027-02-01", 20_000));
	let paused = |book: &Book| form(book).bill.map(|bill| bill.paused);
	assert_eq!(paused(&book), Some(false));
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2027-01-10");
		details.bill = BillSwitch::Pause;
	});
	assert_eq!(paused(&book), Some(true));
	assert!(book.data().schedules[&ScheduleId::new("due")].completed);
	save(&mut book, |details| {
		details.paying = paying_from("2027-02-01");
		details.bill = BillSwitch::Resume;
	});
	assert_eq!(paused(&book), Some(false));
	let span = book.data().interest_spans.values().next().unwrap();
	assert_eq!(span.until, Some(day("2027-01-31")));
	book.undo();
	book.undo();
	assert_eq!(paused(&book), Some(false));
	assert!(book.data().account_interest.is_empty());
}

fn stretch(from: &str, until: Option<&str>) -> SpanEntry {
	SpanEntry {
		from: day(from),
		until: until.map(day),
		capitalizes_on: None,
		reason: SpanReason::NotPaying,
	}
}

/// What it takes out or changes comes to, as a magnitude.
fn set_span(book: &mut Book, old: Option<&str>, new: Option<SpanEntry>) -> Result<i64, CoreError> {
	let old = old.map(day);
	let change = interest::set_span(book.data(), &loan(), old, new, book.today)?;
	book.act(|_, _, _| Ok(change.rows.clone()))?;
	let was = change.reworked.iter().map(|one| one.was.amount.minor());
	Ok(change.removed.total.minor() + was.sum::<i64>())
}

/// Each row a save changes, with its date and amount before and after.
fn reworked(changed: &[interest::Reworked]) -> Vec<(String, i64, String, i64)> {
	let rows = changed.iter().map(|one| {
		let (was, now) = (one.was, one.now);
		(
			was.on.to_string(),
			was.amount.minor(),
			now.on.to_string(),
			now.amount.minor(),
		)
	});
	rows.collect()
}

fn moved(was: (&str, i64), now: (&str, i64)) -> (String, i64, String, i64) {
	(was.0.to_owned(), was.1, now.0.to_owned(), now.1)
}

/// A monthly loan whose last payment, on December 12, was for December 15. Like
/// most imported history, its payments have no interest part.
fn paid_before_its_due_date() -> Book {
	paid_on(
		"2027-01-01",
		&["2026-10-13", "2026-11-12", "2026-12-12"],
		(LoanMethod::Monthly, 15),
	)
}

fn paid_on(today: &str, payments: &[&str], (method, payment_day): (LoanMethod, u8)) -> Book {
	let mut book = Book::with(today, |data| {
		let meta = AccountMeta {
			label: Some(AccountLabel::AutoLoan.code().to_owned()),
			..AccountMeta::default()
		};
		add_loan(data, "debt", 1_200_000, Lent::from(meta));
	});
	for paid in payments {
		pay(&mut book, paid, 10_000, 0);
	}
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.method = method;
		details.payment_day = Some(payment_day);
	});
	book
}

fn settings(book: &Book) -> AccountInterest {
	book.data().account_interest[&loan()].clone()
}

/// What it comes to over the next months.
fn comes_to(book: &mut Book) -> (AccountInterest, Vec<(String, i64)>, i64) {
	for today in ["2027-01-20", "2027-02-20", "2027-04-01"] {
		run(book, today);
	}
	(settings(book), added(book), unpaid(book))
}

/// INT-11: no stretch changes the payment a loan was set up with.
#[test]
fn a_deleted_stretch_owes_no_month_the_last_payment_was_for() {
	let was = settings(&paid_before_its_due_date());
	let untouched = comes_to(&mut paid_before_its_due_date());
	for from in ["2026-11-20", "2026-12-01", "2026-12-12"] {
		for until in [None, Some("2026-12-12"), Some("2026-12-31")] {
			let mut book = paid_before_its_due_date();
			let before = unpaid(&book);
			set_span(&mut book, None, Some(stretch(from, until))).unwrap();
			assert_eq!(settings(&book).last_paid, Some(day("2026-11-12")));
			assert_eq!(form(&book).details.last_payment, Some(day("2026-12-12")));
			set_span(&mut book, Some(from), None).unwrap();
			assert_eq!((settings(&book), unpaid(&book)), (was.clone(), before));
			book.undo();
			assert_eq!(settings(&book).set_up_paid, Some(day("2026-12-12")));
			book.undo();
			assert_eq!((settings(&book), unpaid(&book)), (was.clone(), before));
			assert_eq!(comes_to(&mut book), untouched, "{from} {until:?}");
		}
	}
}

#[test]
fn a_moved_stretch_comes_to_what_one_set_there_first_does() {
	let ends = [None, Some("2026-12-31"), Some("2027-01-01")];
	let froms = ["2026-11-20", "2026-12-12", "2026-12-14", "2026-12-17"];
	for (from, until) in froms
		.iter()
		.flat_map(|from| ends.map(|until| (*from, until)))
	{
		for (to, then) in froms
			.iter()
			.flat_map(|from| ends.map(|until| (*from, until)))
		{
			let mut fresh = paid_before_its_due_date();
			set_span(&mut fresh, None, Some(stretch(to, then))).unwrap();
			let mut book = paid_before_its_due_date();
			set_span(&mut book, None, Some(stretch(from, until))).unwrap();
			let before = settings(&book);
			set_span(&mut book, Some(from), Some(stretch(to, then))).unwrap();
			let case = format!("{from} {until:?} to {to} {then:?}");
			assert_eq!(settings(&book), settings(&fresh), "{case}");
			if (from, until) != (to, then) {
				book.undo();
				assert_eq!(settings(&book), before, "{case}");
				set_span(&mut book, Some(from), Some(stretch(to, then))).unwrap();
			}
			assert_eq!(comes_to(&mut book), comes_to(&mut fresh), "{case}");
			set_span(&mut book, Some(to), None).unwrap();
			assert_eq!(
				settings(&book),
				settings(&paid_before_its_due_date()),
				"{case}"
			);
		}
	}
}

/// A mistaken stretch can add a row in a later one, for days the last payment
/// covers once it is gone.
#[test]
fn a_deleted_stretch_takes_what_it_added_to_a_later_one() {
	for (last, payment_day, real, until, mistaken) in [
		("2027-01-16", 17, "2027-01-17", None, "2026-12-21"),
		(
			"2027-01-11",
			12,
			"2027-01-12",
			Some("2027-01-12"),
			"2026-11-17",
		),
	] {
		let payments = ["2026-10-13", "2026-11-12", "2026-12-12", last];
		let mut book = paid_on("2027-02-01", &payments, (LoanMethod::Monthly, payment_day));
		set_span(&mut book, None, Some(stretch(real, until))).unwrap();
		run(&mut book, "2027-02-02");
		let before = (settings(&book), added(&book), unpaid(&book));
		assert!(before.1.is_empty());
		let one_day = stretch(mistaken, Some(mistaken));
		set_span(&mut book, None, Some(one_day)).unwrap();
		run(&mut book, "2027-02-02");
		assert!(added(&book).len() > 1, "{:?}", added(&book));
		let gone: i64 = added(&book).iter().map(|(_, amount)| -amount).sum();
		let removed = set_span(&mut book, Some(mistaken), None).unwrap();
		assert_eq!(removed, gone, "the confirm names every row");
		run(&mut book, "2027-02-02");
		assert_eq!((settings(&book), added(&book), unpaid(&book)), before);
	}
}

#[test]
fn a_deleted_stretch_leaves_nothing_on_a_loan_with_a_typed_unpaid_figure() {
	let payments = ["2026-10-14", "2026-11-14", "2026-12-14"];
	let mut book = paid_on("2027-01-20", &payments, (LoanMethod::Monthly, 27));
	save(&mut book, |details| details.unpaid = Some(cents(500)));
	set_span(&mut book, None, Some(stretch("2026-12-15", None))).unwrap();
	run(&mut book, "2027-01-20");
	let before = (settings(&book), added(&book), unpaid(&book));
	let mistaken = stretch("2026-12-14", Some("2026-12-14"));
	set_span(&mut book, None, Some(mistaken)).unwrap();
	run(&mut book, "2027-01-20");
	assert_ne!(added(&book), before.1);
	set_span(&mut book, Some("2026-12-14"), None).unwrap();
	run(&mut book, "2027-01-20");
	assert_eq!((settings(&book), added(&book), unpaid(&book)), before);
}

/// INT-11: a new method or payment day reads the loan as if it had been set up
/// that way, a moved start too.
#[test]
fn a_new_payment_day_keeps_the_payment_a_stretch_moved_past() {
	let payments = ["2026-10-13", "2026-11-13", "2026-12-13"];
	let ways = [
		(LoanMethod::Monthly, 1),
		(LoanMethod::Monthly, 10),
		(LoanMethod::Monthly, 15),
		(LoanMethod::Monthly, 20),
		(LoanMethod::Daily365, 15),
	];
	for (first, then) in ways
		.iter()
		.flat_map(|first| ways.map(|then| (*first, then)))
	{
		for from in ["2026-11-20", "2026-12-11", "2026-12-13", "2026-12-18"] {
			let case = format!("{first:?} to {then:?} from {from}");
			let set_up = |way| {
				let mut book = paid_on("2027-03-01", &payments, way);
				set_span(&mut book, None, Some(stretch(from, None))).unwrap();
				book
			};
			let mut book = set_up(first);
			save(&mut book, |details| {
				(details.method, details.payment_day) = (then.0, Some(then.1));
			});
			let mut fresh = set_up(then);
			assert_eq!(starts(&book), starts(&fresh), "{case}");
			for today in ["2027-03-01", "2027-04-20"] {
				run(&mut book, today);
				run(&mut fresh, today);
				assert_eq!(added(&book), added(&fresh), "{case}");
				assert_eq!(unpaid(&book), unpaid(&fresh), "{case}");
			}
			set_span(&mut book, Some(from), None).unwrap();
			let plain = settings(&paid_on("2027-03-01", &payments, then));
			let now = settings(&book);
			assert_eq!(
				(now.accrue_from, now.last_paid),
				(plain.accrue_from, plain.last_paid)
			);
		}
	}
}

#[test]
fn a_balance_that_stops_including_its_interest_gives_a_stretch_back() {
	let payments = ["2026-11-14", "2026-12-14"];
	let mut book = paid_on("2027-01-01", &payments, (LoanMethod::Monthly, 15));
	book.found(|data| {
		let start = &data.transactions[&TransactionId::new("debt-start")];
		vec![Row::Transaction(Transaction {
			date: day("2027-01-01"),
			..start.clone()
		})]
	});
	set_span(
		&mut book,
		None,
		Some(stretch("2026-12-02", Some("2026-12-06"))),
	)
	.unwrap();
	run(&mut book, "2027-01-20");
	let before = (settings(&book), added(&book), unpaid(&book));
	assert!(!before.1.is_empty());
	save(&mut book, includes);
	run(&mut book, "2027-01-20");
	assert!(added(&book).is_empty());
	save(&mut book, lacks);
	run(&mut book, "2027-01-20");
	assert_eq!((settings(&book), added(&book), unpaid(&book)), before);

	save(&mut book, includes);
	set_span(&mut book, None, Some(stretch("2026-12-20", None))).unwrap();
	set_span(&mut book, Some("2026-12-20"), None).unwrap();
	save(&mut book, lacks);
	run(&mut book, "2027-01-20");
	assert_eq!((settings(&book), added(&book), unpaid(&book)), before);
}

#[test]
fn loan_details_moves_and_ends_a_stretch_the_same_way() {
	let was = settings(&paid_before_its_due_date());
	let since = |book: &mut Book, since: &str| {
		save(book, |details| details.paying = not_since(since));
	};
	let mut moved = paid_before_its_due_date();
	since(&mut moved, "2026-12-12");
	assert_eq!(settings(&moved).last_paid, Some(day("2026-11-12")));
	assert_eq!(plan(&moved, |_| {}).unwrap(), LoanChange::default());
	since(&mut moved, "2026-12-17");
	let mut fresh = paid_before_its_due_date();
	since(&mut fresh, "2026-12-17");
	assert_eq!(settings(&moved), settings(&fresh));
	assert_eq!(comes_to(&mut moved), comes_to(&mut fresh));

	let mut mistaken = paid_before_its_due_date();
	since(&mut mistaken, "2026-12-12");
	save(&mut mistaken, |details| {
		details.paying = paying_from("2026-12-12");
	});
	assert!(mistaken.data().interest_spans.is_empty());
	let now = settings(&mistaken);
	assert_eq!(
		(now.accrue_from, now.last_paid),
		(was.accrue_from, was.last_paid)
	);
}

/// A loan set up as not being paid since its last payment keeps that payment.
#[test]
fn a_stretch_from_setup_can_be_deleted_too() {
	let set_up = |paying: Option<Paying>| {
		let mut book = paid_before_its_due_date();
		book.undo();
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.method = LoanMethod::Monthly;
			details.payment_day = Some(15);
			if let Some(paying) = paying {
				details.paying = paying;
			}
		});
		book
	};
	let mut book = set_up(Some(not_since("2026-12-12")));
	assert_eq!(settings(&book).last_paid, Some(day("2026-11-12")));
	assert_eq!(plan(&book, |_| {}).unwrap(), LoanChange::default());
	set_span(&mut book, Some("2026-12-12"), None).unwrap();
	let (now, plain) = (settings(&book), settings(&set_up(None)));
	assert_eq!(
		(now.accrue_from, now.last_paid),
		(plain.accrue_from, plain.last_paid)
	);
	assert_eq!(unpaid(&book), unpaid(&set_up(None)));
}

/// What the person said was unpaid after that payment stays with it.
#[test]
fn an_unpaid_figure_outlives_a_deleted_stretch() {
	let mut book = paid_before_its_due_date();
	set_span(
		&mut book,
		None,
		Some(stretch("2026-12-12", Some("2026-12-31"))),
	)
	.unwrap();
	save(&mut book, |details| details.unpaid = Some(cents(500)));
	set_span(&mut book, Some("2026-12-12"), None).unwrap();
	let mut said = paid_before_its_due_date();
	save(&mut said, |details| details.unpaid = Some(cents(500)));
	assert_eq!(settings(&book), settings(&said));
	assert_eq!(unpaid(&book), unpaid(&said));
}

/// INT-4.1a's past stretch, shortened, moved and deleted.
#[test]
fn a_past_stretch_can_be_added_changed_and_deleted() {
	let mut book = owing("2027-06-10", AccountLabel::StudentLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.last_payment = Some(day("2026-12-31"));
	});
	let to = |from: &str, until: &str| Some(stretch(from, Some(until)));
	set_span(&mut book, None, to("2027-01-01", "2027-04-10")).unwrap();
	assert!(set_span(&mut book, None, to("2027-04-10", "2027-05-10")).is_err());
	assert!(set_span(&mut book, None, to("2027-05-10", "2027-05-01")).is_err());
	assert_eq!(run(&mut book, "2027-06-10"), 4);
	let all = added(&book);
	assert_eq!(all[3].0, "2027-04-10");

	let first = Some("2027-01-01");
	let gone = set_span(&mut book, first, to("2027-01-01", "2027-03-15")).unwrap();
	assert_eq!(gone, -all[2].1 - all[3].1);
	assert_eq!(run(&mut book, "2027-06-10"), 0);
	assert_eq!(added(&book).last().unwrap().0, "2027-03-15");

	let gone = set_span(&mut book, first, to("2027-02-01", "2027-03-15")).unwrap();
	assert_eq!(gone, 7_149 + 6_255, "December 31 went in with January");
	assert_eq!(run(&mut book, "2027-06-10"), 0);
	let rows = added(&book);
	assert_eq!(rows.len(), 2);
	assert_eq!(
		(rows[0].0.as_str(), rows[0].1),
		("2027-02-28", -13_405),
		"February has everything unpaid when the stretch began"
	);
	set_span(&mut book, Some("2027-02-01"), None).unwrap();
	assert_eq!(added(&book), []);
	assert_eq!(owed(&book), 1_200_000);
	assert!(set_span(&mut book, first, None).is_err());
}

/// Changing how a loan's interest builds loses nothing: the last payment
/// typed stays the last payment, and interest still waiting keeps its figure.
#[test]
fn starting_over_loses_no_interest() {
	let mut book = owing("2027-01-01", AccountLabel::AutoLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.last_payment = Some(day("2026-12-31"));
	});
	save(&mut book, |details| {
		details.method = LoanMethod::Daily36525;
	});
	assert_eq!(starts(&book), day("2026-12-31"));
	assert_eq!(form(&book).details.last_payment, Some(day("2026-12-31")));
	save(&mut book, |details| details.method = LoanMethod::Daily365);
	let january = stretch("2027-01-01", Some("2027-01-31"));
	set_span(&mut book, None, Some(january)).unwrap();
	assert_eq!(run(&mut book, "2027-02-10"), 1);
	let january = added(&book)[0].clone();
	book.undo();
	assert_eq!(run(&mut book, "2027-02-10"), 0, "undone interest waits");
	pay(&mut book, "2027-02-10", 50_000, 2_010);
	// The payment of December 31 covers January 1, so a month is 6800.
	save(&mut book, |details| details.payment_day = Some(1));
	for (method, figure) in [
		(LoanMethod::Daily36525, -7_149),
		(LoanMethod::Daily365, january.1),
	] {
		save(&mut book, |details| details.method = method);
		assert_eq!(waiting(&book), [("2027-01-31".to_owned(), figure)]);
	}
	save(&mut book, |details| details.method = LoanMethod::Monthly);
	assert_eq!(waiting(&book), rows(&[("2027-01-31", -6_800)]));
	assert_eq!(run(&mut book, "2027-02-10"), 0, "its days still wait");
	save(&mut book, |details| details.method = LoanMethod::Daily365);
	assert_eq!(waiting(&book), [january]);
}

/// Undoing added interest leaves it waiting, but not for a stretch that is
/// undone with it and set again later.
#[test]
fn a_stretch_undone_and_set_again_never_waits() {
	for from_details in [true, false] {
		let mut book = owing("2027-01-01", AccountLabel::StudentLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.last_payment = Some(day("2026-12-31"));
		});
		let set = |book: &mut Book| {
			if from_details {
				save(book, |details| details.paying = not_since("2027-01-01"));
			} else {
				set_span(book, None, Some(stretch("2027-01-01", None))).unwrap();
			}
		};
		set(&mut book);
		assert_eq!(run(&mut book, "2027-04-01"), 3);
		book.undo();
		assert_eq!(run(&mut book, "2027-04-01"), 0, "undone interest waits");
		book.undo();
		set(&mut book);
		assert_eq!(run(&mut book, "2027-04-01"), 3);
	}
}

fn fresh(since: &str, today: &str) -> Vec<(String, i64)> {
	let mut book = owing(since, AccountLabel::StudentLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since(since);
	});
	run(&mut book, today);
	added(&book)
}

/// With no payment before it, the stretch's first day is where interest starts.
#[test]
fn a_loan_never_paid_counts_from_the_day_it_says() {
	for (first, then) in [("2027-03-01", "2027-01-01"), ("2027-01-01", "2027-03-01")] {
		for from_details in [true, false] {
			let mut book = owing("2027-04-01", AccountLabel::StudentLoan, 1_200_000);
			save(&mut book, |details| {
				details.rate_e8 = Some(RATE);
				details.paying = not_since(first);
			});
			run(&mut book, "2027-04-01");
			if from_details {
				save(&mut book, |details| details.paying = not_since(then));
			} else {
				set_span(&mut book, Some(first), Some(stretch(then, None))).unwrap();
			}
			run(&mut book, "2027-04-01");
			assert_eq!(added(&book), fresh(then, "2027-04-01"), "{first} to {then}");
		}
	}
}

/// The first row holds the interest unpaid when the stretch began, so an
/// earlier start takes it out and adds those days once.
#[test]
fn a_stretch_that_starts_earlier_counts_no_day_twice() {
	for from_details in [true, false] {
		for cleared in [false, true] {
			let mut book = owing("2027-02-05", AccountLabel::StudentLoan, 1_200_000);
			save(&mut book, |details| {
				details.rate_e8 = Some(RATE);
				details.last_payment = Some(day("2026-12-10"));
			});
			set_span(&mut book, None, Some(stretch("2027-01-10", None))).unwrap();
			assert_eq!(run(&mut book, "2027-02-05"), 1);
			let once = added(&book);
			if cleared {
				let row = book.data().interest_periods.values().next().unwrap();
				let row = veritas_domain::Transaction {
					cleared: true,
					..book.data().interest_row(row).unwrap().clone()
				};
				book.act(|_, _, _| Ok(vec![Row::Transaction(row.clone())]))
					.unwrap();
			}
			let earlier = |book: &mut Book| {
				if from_details {
					let planned = plan(book, |details| details.paying = not_since("2026-12-11"))?;
					book.act(|_, _, _| Ok(planned.rows.clone()))
				} else {
					let to = stretch("2026-12-11", None);
					set_span(book, Some("2027-01-10"), Some(to)).map(|_| ())
				}
			};
			earlier(&mut book).unwrap();
			if cleared {
				assert_eq!(run(&mut book, "2027-02-05"), 0, "it holds those days");
				assert_eq!(added(&book), once);
				continue;
			}
			assert_eq!(run(&mut book, "2027-02-05"), 1);
			let sum = |rows: &[(String, i64)]| rows.iter().map(|(_, amount)| amount).sum::<i64>();
			assert_eq!(added(&book).len(), 2);
			assert!(
				(sum(&added(&book)) - sum(&once)).abs() <= 1,
				"{:?}",
				added(&book)
			);
		}
	}
}

/// A stretch added before another takes back what the later one's first row
/// already had.
#[test]
fn a_past_stretch_before_another_counts_no_day_twice() {
	let mut book = owing("2027-04-05", AccountLabel::StudentLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.last_payment = Some(day("2026-12-31"));
	});
	set_span(&mut book, None, Some(stretch("2027-03-01", None))).unwrap();
	assert_eq!(run(&mut book, "2027-04-05"), 1);
	let once: i64 = added(&book).iter().map(|(_, amount)| amount).sum();
	let past = stretch("2027-01-01", Some("2027-02-28"));
	assert_eq!(set_span(&mut book, None, Some(past)).unwrap(), -once);
	assert_eq!(run(&mut book, "2027-04-05"), 2);
	let after: i64 = added(&book).iter().map(|(_, amount)| amount).sum();
	assert!((after - once).abs() <= 40, "{once} against {after}");
}

/// Two missed months stay unpaid when the payment day or the method changes.
#[test]
fn a_new_payment_day_keeps_what_is_unpaid() {
	let missed = |due: &str, day_of: u8| {
		let mut book = owing("2027-01-05", AccountLabel::Mortgage, 30_000_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(4_625_000);
			details.payment_day = Some(day_of);
			details.first_due = Some(day(due));
		});
		book.today = day("2027-04-02");
		pay(&mut book, "2027-04-01", 115_625, 115_625);
		book
	};
	let fresh = missed("2027-02-15", 15);
	assert_eq!(form(&fresh).details.unpaid, Some(cents(115_625)));
	for old_way in [false, true] {
		let mut book = missed("2027-02-01", 1);
		assert_eq!(form(&book).details.unpaid, Some(cents(231_250)));
		if old_way {
			let mut terms = loans::loan_terms(book.data(), &loan(), book.today)
				.unwrap()
				.unwrap();
			terms.payment_day = Some(15);
			book.act(|data, today, now| loans::set_loan_terms(data, &loan(), &terms, today, now))
				.unwrap();
		} else {
			save(&mut book, |details| details.payment_day = Some(15));
		}
		assert_eq!(form(&book).details, form(&fresh).details);
		assert_eq!(unpaid(&book), unpaid(&fresh));
	}
	let mut book = owing("2027-01-05", AccountLabel::AutoLoan, 2_000_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.last_payment = Some(day("2026-12-31"));
	});
	book.today = day("2027-02-02");
	pay(&mut book, "2027-02-01", 5_000, 5_000);
	let before = unpaid(&book);
	save(&mut book, |details| details.method = LoanMethod::Daily36525);
	assert!((unpaid(&book) - before).abs() <= 10, "0.07% of 33 days");
}

fn mortgage(today: &str, change: impl Fn(&mut LoanDetails)) -> Book {
	let mut book = owing(today, AccountLabel::Mortgage, 30_000_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(4_625_000);
		details.payment_day = Some(1);
		change(details);
	});
	book
}

fn months_unpaid(book: &Book) -> u32 {
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let unpaid = interest.unpaid(&loan(), book.today).unwrap().unwrap();
	unpaid.months
}

/// The last payment the person gave stands, whatever an old import left in
/// the register.
#[test]
fn a_typed_last_payment_outlives_an_older_one_in_the_register() {
	let mut book = owing("2027-01-10", AccountLabel::Mortgage, 30_000_000);
	pay(&mut book, "2026-09-01", 150_000, 0);
	save(&mut book, |details| {
		details.rate_e8 = Some(4_625_000);
		details.payment_day = Some(1);
		details.last_payment = Some(day("2027-01-01"));
	});
	assert_eq!(starts(&book), day("2027-01-02"));
	assert!(!form(&book).paid_in_register);
	save(&mut book, |details| details.payment_day = Some(3));
	assert_eq!(starts(&book), day("2027-01-04"));
	assert_eq!(months_unpaid(&book), 0);
	save(&mut book, |details| details.method = LoanMethod::Daily365);
	assert_eq!(starts(&book), day("2027-01-01"), "the day of the payment");
	assert_eq!(form(&book).details.last_payment, Some(day("2027-01-01")));
}

/// A stretch starts a loan nobody paid yet, whenever it was added here.
#[test]
fn a_loan_never_paid_follows_its_stretch_however_it_builds() {
	for label in [AccountLabel::Mortgage, AccountLabel::StudentLoan] {
		let setup = |paying: Option<&str>| {
			let mut book = Book::with("2027-04-02", |data| {
				let meta = AccountMeta {
					label: Some(label.code().to_owned()),
					..AccountMeta::default()
				};
				add_loan(data, "debt", 1_200_000, Lent::from(meta));
				for row in data.transactions.values_mut() {
					if row.account == loan() {
						row.date = day("2027-04-01");
					}
				}
			});
			save(&mut book, |details| {
				details.rate_e8 = Some(RATE);
				if let Some(since) = paying {
					details.paying = not_since(since);
				}
			});
			book
		};
		for then in ["2027-01-01", "2027-03-01"] {
			let mut fresh = setup(Some(then));
			run(&mut fresh, "2027-04-02");
			assert!(!added(&fresh).is_empty());
			for first in [None, Some("2027-02-01")] {
				let mut book = setup(first);
				run(&mut book, "2027-04-02");
				save(&mut book, |details| details.paying = not_since(then));
				run(&mut book, "2027-04-02");
				assert_eq!(added(&book), added(&fresh), "{label:?} {first:?} to {then}");
			}
		}
	}
}

/// A late payment covers the month it was late for and no other.
#[test]
fn a_month_after_a_late_payment_stays_due() {
	let late = || {
		let mut book = mortgage("2027-01-05", |details| {
			details.last_payment = Some(day("2027-01-01"));
		});
		book.today = day("2027-03-02");
		pay(&mut book, "2027-02-20", 150_000, 115_625);
		assert_eq!(months_unpaid(&book), 1);
		book
	};
	let mut book = late();
	save(&mut book, |details| details.payment_day = Some(3));
	book.today = day("2027-04-04");
	assert_eq!(months_unpaid(&book), 2);
	let mut book = late();
	let before = unpaid(&book);
	save(&mut book, |details| details.unpaid = Some(cents(20_000)));
	assert_eq!(months_unpaid(&book), 1);
	assert_eq!(unpaid(&book), before + 20_000);
	assert_eq!(form(&book).details.unpaid, Some(cents(20_000)));
	save(&mut book, |details| details.unpaid = None);
	assert_eq!(unpaid(&book), before);
}

/// A row added on the day of a payment has that month's interest.
#[test]
fn a_payment_on_the_day_interest_is_added_leaves_nothing_unpaid() {
	let mut book = mortgage("2027-01-05", |details| {
		details.last_payment = Some(day("2027-01-01"));
	});
	let whole = SpanEntry {
		reason: SpanReason::WholeTransfers,
		..stretch("2027-01-02", None)
	};
	set_span(&mut book, None, Some(whole)).unwrap();
	book.today = day("2027-03-02");
	pay(&mut book, "2027-02-01", 150_000, 0);
	pay(&mut book, "2027-03-01", 150_000, 0);
	assert_eq!(run(&mut book, "2027-03-02"), 2);
	assert_eq!(form(&book).details.unpaid, None);
	let march = &book.data().interest_periods[&(loan(), day("2027-03-01"))];
	let march = Transaction {
		cleared: true,
		..book.data().interest_row(march).unwrap().clone()
	};
	book.act(|_, _, _| Ok(vec![Row::Transaction(march.clone())]))
		.unwrap();
	let change = save(&mut book, |details| details.payment_day = Some(5));
	assert_eq!(change.stays.len(), 1);
	assert_eq!(form(&book).details.unpaid, None);
	assert_eq!(run(&mut book, "2027-04-06"), 2);
	let rows = added(&book);
	let dates: Vec<&str> = rows.iter().map(|(date, _)| date.as_str()).collect();
	assert_eq!(
		dates,
		["2027-02-01", "2027-03-01", "2027-03-05", "2027-04-05"]
	);
	let (february, march, april) = (-rows[0].1, -rows[2].1, -rows[3].1);
	// The cleared row of March 1 holds February's days, so 27 of the month's
	// 31 come before it and 4 of the next one's 28 after.
	assert_eq!(february, 100_705, "115625 x 27 / 31");
	assert!((march - 16_499).abs() < 100, "115493 x 4 / 28, {rows:?}");
	assert!((april - 115_625).abs() < 1_000, "{rows:?}");
}

/// Added interest still waiting keeps its figure when a later payment is
/// given, and only dates an open form shows can move it.
#[test]
fn interest_waiting_before_a_later_payment_keeps_its_figure() {
	let mut book = owing("2027-01-01", AccountLabel::AutoLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.last_payment = Some(day("2026-12-31"));
	});
	let january = stretch("2027-01-01", Some("2027-01-31"));
	set_span(&mut book, None, Some(january)).unwrap();
	assert_eq!(run(&mut book, "2027-02-10"), 1);
	let january = added(&book)[0].clone();
	book.undo();
	assert_eq!(run(&mut book, "2027-02-10"), 0);
	save(&mut book, |details| {
		details.last_payment = Some(day("2027-02-08"))
	});
	assert_eq!(starts(&book), day("2027-02-08"));
	assert_eq!(waiting(&book), std::slice::from_ref(&january));
	let end = day("2027-01-31");
	book.act(|data, today, clock| {
		interest::add(data, &loan(), end, today, clock).map(|answer| answer.rows)
	})
	.unwrap();
	assert_eq!(added(&book), [january]);
}

/// An extra payment of principal inside a stretch covers no interest and
/// stops no change to it.
#[test]
fn an_extra_payment_inside_a_stretch_covers_no_interest() {
	let setup = |late: bool| {
		let mut book = owing("2027-01-01", AccountLabel::AutoLoan, 1_200_000);
		let details = |details: &mut LoanDetails| {
			details.rate_e8 = Some(RATE);
			details.paying = not_since("2026-12-11");
		};
		pay(&mut book, "2026-12-10", 20_000, 5_000);
		if !late {
			save(&mut book, details);
		}
		book.today = day("2027-03-02");
		pay(&mut book, "2027-02-15", 30_000, 0);
		if late {
			save(&mut book, details);
		}
		book
	};
	let mut first = setup(false);
	let mut second = setup(true);
	assert_eq!(starts(&second), day("2026-12-10"));
	assert_eq!(
		run(&mut first, "2027-03-02"),
		run(&mut second, "2027-03-02")
	);
	assert_eq!(added(&first), added(&second));
	save(&mut second, |details| {
		details.method = LoanMethod::Daily36525
	});
	assert_eq!(starts(&second), day("2026-12-10"));
	let ends = stretch("2026-12-11", Some("2027-02-28"));
	set_span(&mut second, Some("2026-12-11"), Some(ends)).unwrap();
}

/// A new payment day in a stretch's first days keeps its first month.
#[test]
fn a_new_payment_day_keeps_a_stretchs_first_month() {
	let setup = |due: u8| {
		let mut book = mortgage("2027-01-20", |details| {
			details.paying = not_since("2027-01-20");
		});
		if due != 1 {
			save(&mut book, |details| details.payment_day = Some(due));
		}
		run(&mut book, "2027-02-05");
		added(&book)
	};
	assert_eq!(setup(3), rows(&[("2027-02-03", -115_625)]));
	assert_eq!(setup(1), rows(&[("2027-02-01", -115_625)]));
}

/// A loan nobody paid yet keeps the day it was lent and its first due date,
/// however its interest builds.
#[test]
fn a_new_loan_keeps_its_first_dates() {
	let lent = |change: &dyn Fn(&mut LoanDetails)| {
		let mut book = Book::with("2027-01-25", |data| {
			add_loan(data, "debt", 1_200_000, Lent::from(AccountMeta::default()));
			for row in data.transactions.values_mut() {
				if row.account == loan() {
					row.date = day("2027-01-20");
				}
			}
		});
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.payment_day = Some(1);
			change(details);
		});
		book.today = day("2027-04-02");
		book
	};
	let mut book = lent(&|details| {
		details.method = LoanMethod::Monthly;
		details.first_due = Some(day("2027-03-01"));
	});
	assert_eq!(months_unpaid(&book), 2);
	save(&mut book, |details| details.payment_day = Some(15));
	assert_eq!(form(&book).details.first_due, Some(day("2027-03-15")));
	save(&mut book, |details| details.payment_day = Some(1));
	assert_eq!(form(&book).details.first_due, Some(day("2027-03-01")));
	assert_eq!(months_unpaid(&book), 2);
	save(&mut book, |details| details.method = LoanMethod::Daily365);
	assert_eq!(starts(&book), day("2027-01-20"));
	save(&mut book, |details| details.method = LoanMethod::Monthly);
	assert_eq!(form(&book).details.first_due, Some(day("2027-03-01")));

	let mut book = lent(&|details| details.method = LoanMethod::Daily365);
	assert_eq!(starts(&book), day("2027-01-20"));
	save(&mut book, |details| details.method = LoanMethod::Monthly);
	assert_eq!(form(&book).details.first_due, Some(day("2027-02-01")));
	save(&mut book, |details| details.method = LoanMethod::Daily365);
	assert_eq!(starts(&book), day("2027-01-20"));
}

/// A first stretch moved later leaves a loan last paid when it was.
#[test]
fn a_stretch_moved_past_a_payment_counts_from_it() {
	let owing = |since: &str| {
		let mut book = owing("2027-01-02", AccountLabel::AutoLoan, 1_200_000);
		if since == "2027-01-01" {
			save(&mut book, |details| {
				details.rate_e8 = Some(RATE);
				details.paying = not_since(since);
			});
		}
		book.today = day("2027-04-02");
		pay(&mut book, "2027-02-15", 20_000, 0);
		if since != "2027-01-01" {
			save(&mut book, |details| {
				details.rate_e8 = Some(RATE);
				details.paying = not_since(since);
			});
		}
		book
	};
	let mut fresh = owing("2027-03-01");
	assert_eq!(starts(&fresh), day("2027-02-15"));
	assert_eq!(run(&mut fresh, "2027-04-02"), 1);
	let mut book = owing("2027-01-01");
	run(&mut book, "2027-04-02");
	save(&mut book, |details| {
		details.paying = not_since("2027-03-01")
	});
	run(&mut book, "2027-04-02");
	assert_eq!(added(&book), added(&fresh));
}

/// What the person said a payment left unpaid goes with the payment.
#[test]
fn a_corrected_figure_goes_with_its_payment() {
	let mut book = owing("2027-01-10", AccountLabel::AutoLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.last_payment = Some(day("2027-01-10"));
	});
	book.today = day("2027-03-02");
	let before = unpaid(&book);
	pay(&mut book, "2027-02-10", 5_000, 5_000);
	save(&mut book, |details| details.unpaid = None);
	assert_eq!(form(&book).details.unpaid, None);
	assert!(unpaid(&book) < before / 2);
	let mut made = book.data().transactions.values();
	let mistake = made
		.find(|row| {
			let line = matches!(row.split, veritas_domain::SplitRole::Child { .. });
			row.date == day("2027-02-10") && !line
		})
		.unwrap()
		.id
		.clone();
	book.act(|data, _, _| veritas_session::transactions::delete(data, &mistake))
		.unwrap();
	assert_eq!(unpaid(&book), before);
}

/// What was unpaid at a payment inside a new stretch has every day before it.
#[test]
fn an_unpaid_figure_given_at_setup_counts_once() {
	let mut book = owing("2026-12-01", AccountLabel::AutoLoan, 1_200_000);
	pay(&mut book, "2026-12-10", 20_000, 5_000);
	book.today = day("2027-03-02");
	pay(&mut book, "2027-02-15", 30_000, 0);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2026-12-11");
		details.unpaid = Some(cents(14_970));
	});
	assert_eq!(starts(&book), day("2027-02-15"));
	assert_eq!(run(&mut book, "2027-03-02"), 1);
	// 14 days on 1155000 after 14970.
	assert_eq!(added(&book), rows(&[("2027-02-28", -14_970 - 3_012)]));
	let longer = stretch("2026-12-05", None);
	assert!(set_span(&mut book, Some("2026-12-11"), Some(longer)).is_err());
	save(&mut book, |details| {
		details.paying = not_since("2026-12-12")
	});
	assert_eq!(starts(&book), day("2027-02-15"));
}

/// A correction from before the start a new method gives still counts.
#[test]
fn a_corrected_figure_outlives_a_new_method() {
	let mut book = owing("2027-01-20", AccountLabel::AutoLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.payment_day = Some(1);
		details.last_payment = Some(day("2027-01-20"));
	});
	book.today = day("2027-02-10");
	pay(&mut book, "2027-01-28", 1_000, 1_000);
	save(&mut book, |details| details.unpaid = Some(cents(5_000)));
	save(&mut book, |details| details.method = LoanMethod::Monthly);
	assert_eq!(starts(&book), day("2027-02-02"));
	assert!(unpaid(&book) >= 5_000);
}

/// The form shows the figure that counts after a new method, and changes it.
#[test]
fn a_corrected_figure_can_be_corrected_after_a_new_method() {
	let mut book = owing("2027-01-20", AccountLabel::AutoLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.payment_day = Some(1);
		details.last_payment = Some(day("2027-01-20"));
	});
	book.today = day("2027-02-10");
	pay(&mut book, "2027-01-28", 1_000, 1_000);
	save(&mut book, |details| details.unpaid = Some(cents(5_000)));
	save(&mut book, |details| details.method = LoanMethod::Monthly);
	assert_eq!(form(&book).details.unpaid, Some(cents(5_000)));
	let before = unpaid(&book);
	save(&mut book, |details| details.unpaid = Some(cents(3_000)));
	assert_eq!(form(&book).details.unpaid, Some(cents(3_000)));
	assert_eq!(unpaid(&book), before - 2_000);
	save(&mut book, |details| details.unpaid = None);
	assert_eq!(unpaid(&book), before - 5_000);
}

/// A figure a later payment covered doesn't come back with a new method.
#[test]
fn a_figure_paid_since_stays_paid() {
	for corrected in [true, false] {
		let mut book = owing("2027-01-20", AccountLabel::AutoLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.payment_day = Some(1);
			details.last_payment = Some(day("2027-01-20"));
			details.unpaid = (!corrected).then(|| cents(5_000));
		});
		book.today = day("2027-02-10");
		if corrected {
			pay(&mut book, "2027-01-28", 1_000, 1_000);
			save(&mut book, |details| details.unpaid = Some(cents(5_000)));
		}
		pay(&mut book, "2027-02-01", 30_000, 6_000);
		save(&mut book, |details| details.method = LoanMethod::Monthly);
		assert_eq!(starts(&book), day("2027-02-02"));
		assert_eq!(form(&book).details.unpaid, None);
	}
}

/// Payments between where a stretch was and where it is now cover what was
/// unpaid before them.
#[test]
fn a_figure_paid_before_a_moved_stretch_stays_paid() {
	let mut book = owing("2027-04-02", AccountLabel::AutoLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2027-01-01");
		details.unpaid = Some(cents(3_000));
	});
	let january = stretch("2027-01-01", Some("2027-01-31"));
	set_span(&mut book, Some("2027-01-01"), Some(january)).unwrap();
	book.today = day("2027-05-02");
	pay(&mut book, "2027-02-10", 30_000, 10_000);
	pay(&mut book, "2027-03-10", 30_000, 6_000);
	let april = stretch("2027-04-01", Some("2027-04-30"));
	set_span(&mut book, Some("2027-01-01"), Some(april)).unwrap();
	run(&mut book, "2027-05-02");
	// 52 days on 1156000 from March 10, the payment's own day.
	let built = (1_200_000 - 20_000 - 24_000) * 68 * 52 / 365_000;
	let total: i64 = added(&book).iter().map(|(_, amount)| amount).sum();
	assert!((total + built).abs() <= 1, "{total} against {built}");
}

/// More principal paid during a stretch covers no month due after it.
#[test]
fn an_extra_payment_covers_no_month_ahead() {
	let mut book = mortgage("2027-01-02", |details| {
		details.paying = not_since("2027-01-01");
	});
	book.today = day("2027-03-02");
	pay(&mut book, "2027-02-20", 20_000, 0);
	save(&mut book, |details| {
		details.paying = not_since("2027-03-01")
	});
	run(&mut book, "2027-03-02");
	let dates = |book: &Book| -> Vec<String> { added(book).into_iter().map(|row| row.0).collect() };
	assert_eq!(dates(&book), ["2027-03-01"]);

	let mut book = owing("2027-01-02", AccountLabel::Mortgage, 30_000_000);
	book.today = day("2027-03-02");
	pay(&mut book, "2027-02-20", 20_000, 0);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.payment_day = Some(1);
		details.paying = not_since("2026-12-11");
		details.unpaid = Some(cents(7_000));
	});
	assert_eq!(starts(&book), day("2027-02-02"));
	run(&mut book, "2027-03-02");
	assert_eq!(dates(&book), ["2027-03-01"]);
}

/// INT-4.2: a payment settles a month ahead when it is as large as the stored
/// payment or the bill, whichever is lower.
#[test]
fn a_payment_as_large_as_the_stored_one_settles_the_month_ahead() {
	for (extra, interest) in [(35_000, 0), (34_999, 2_722)] {
		let mut book = Book::with("2026-12-15", |data| {
			let meta = AccountMeta {
				label: Some(AccountLabel::Mortgage.code().to_owned()),
				loan_payment: Some(cents(35_000)),
				..AccountMeta::default()
			};
			add_loan(data, "debt", 800_000, Lent::from(meta));
		});
		pay(&mut book, "2026-12-15", 40_000, 3_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(4_500_000);
			details.payment_day = Some(15);
			details.last_payment = Some(day("2026-12-15"));
		});
		book.today = day("2027-01-20");
		pay(&mut book, "2027-01-15", 40_000, 2_861);
		pay(&mut book, "2027-01-20", extra, 2_722);
		book.add("debt", &loan_bill("2027-02-15", 40_000));
		book.today = day("2027-02-15");
		let before = owed(&book);
		book.pay("debt", -40_000, "2027-02-15", Rest::ThatsAll);
		assert_eq!(before - owed(&book), 40_000 - interest, "{extra}");
	}
}

/// A first due date outlasts a stretch that began on the loan's first day.
#[test]
fn a_stretch_on_the_first_day_leaves_the_first_due_date() {
	let mut book = mortgage("2027-01-02", |details| {
		details.first_due = Some(day("2027-02-01"));
	});
	assert_eq!(starts(&book), day("2027-01-02"));
	book.today = day("2027-03-20");
	save(&mut book, |details| {
		details.paying = not_since("2027-01-02")
	});
	save(&mut book, |details| {
		details.paying = not_since("2027-03-10")
	});
	assert_eq!(starts(&book), day("2027-01-02"));
	assert_eq!(months_unpaid(&book), 2);
}

/// A stretch from before the loan was in the books leaves nothing when it goes.
#[test]
fn deleting_a_stretch_from_before_the_loan_leaves_no_interest() {
	for (method, start) in [
		(LoanMethod::Monthly, "2027-01-02"),
		(LoanMethod::Daily365, "2027-01-20"),
	] {
		let mut book = Book::with("2027-01-25", |data| {
			add_loan(data, "debt", 1_200_000, Lent::from(AccountMeta::default()));
			for row in data.transactions.values_mut() {
				if row.account == loan() {
					row.date = day("2027-01-20");
				}
			}
		});
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.payment_day = Some(1);
			details.method = method;
			details.paying = not_since("2026-11-20");
		});
		assert_eq!(starts(&book), day("2026-11-20"));
		set_span(&mut book, Some("2026-11-20"), None).unwrap();
		assert_eq!(starts(&book), day(start));
		let changed = plan(&book, |details| details.paying = not_since("2026-11-20")).unwrap();
		book.act(|_, _, _| Ok(changed.rows.clone())).unwrap();
		assert_eq!(starts(&book), day("2026-11-20"));
	}
}

/// A loan never paid keeps the start it was set up with, whatever stretch is
/// added, moved or deleted.
#[test]
fn a_mistaken_stretch_leaves_a_new_loans_start() {
	for (method, start, months) in [
		(LoanMethod::Monthly, "2027-02-02", 1),
		(LoanMethod::Daily365, "2027-01-20", 0),
	] {
		let mut book = Book::with("2027-01-25", |data| {
			add_loan(data, "debt", 1_200_000, Lent::from(AccountMeta::default()));
			for row in data.transactions.values_mut() {
				if row.account == loan() {
					row.date = day("2027-01-20");
				}
			}
		});
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.payment_day = Some(1);
			details.method = method;
			details.first_due = (method == LoanMethod::Monthly).then(|| day("2027-03-01"));
		});
		book.today = day("2027-03-02");
		let settings = |book: &Book| book.data().account_interest[&loan()].clone();
		let (set_up, before) = (settings(&book), unpaid(&book));
		assert_eq!((starts(&book), months_unpaid(&book)), (day(start), months));

		set_span(&mut book, None, Some(stretch("2027-01-10", None))).unwrap();
		assert_eq!(starts(&book), day("2027-01-10"));
		set_span(&mut book, Some("2027-01-10"), None).unwrap();
		assert_eq!((settings(&book), unpaid(&book)), (set_up.clone(), before));

		set_span(&mut book, None, Some(stretch("2027-01-10", None))).unwrap();
		save(&mut book, |details| {
			details.paying = not_since("2027-02-20")
		});
		assert_eq!(starts(&book), day(start));
		save(&mut book, |details| {
			details.paying = not_since("2027-01-10")
		});
		save(&mut book, |details| {
			details.paying = paying_from("2027-01-10")
		});
		assert_eq!((starts(&book), unpaid(&book)), (day(start), before));
	}
}

/// A stretch moved past a payment and back again counts what it did before.
#[test]
fn a_stretch_moved_back_starts_where_it_says() {
	let moved = |dates: &[&str]| {
		let mut book = owing("2027-04-02", AccountLabel::AutoLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.paying = not_since("2027-01-01");
		});
		pay(&mut book, "2027-02-20", 20_000, 0);
		for date in dates {
			save(&mut book, |details| details.paying = not_since(date));
		}
		run(&mut book, "2027-04-02");
		(starts(&book), added(&book))
	};
	assert_eq!(moved(&["2027-03-01", "2027-02-01"]), moved(&["2027-02-01"]));
}

/// Older payments brought in later leave what was typed as unpaid since then.
#[test]
fn older_payments_leave_a_typed_unpaid_figure() {
	let mut book = owing("2027-03-02", AccountLabel::AutoLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2027-03-01");
		details.unpaid = Some(cents(3_000));
	});
	pay(&mut book, "2027-01-10", 20_000, 5_000);
	assert_eq!(form(&book).details.unpaid, Some(cents(3_000)));
	run(&mut book, "2027-04-02");
	let march = 1_185_000 * 68 * 31 / 365_000 + 3_000;
	let total: i64 = added(&book).iter().map(|(_, amount)| amount).sum();
	assert!((total + march).abs() <= 1, "{total} against {march}");
}

/// A loan added today that hasn't been paid for months stands at today's
/// balance all along, whatever interest is dated before it.
#[test]
fn months_before_a_loan_was_added_are_charged_on_what_it_owes() {
	for (added_as, second) in [
		// 31 days on 1200000 at 6.8%, then on that and November's 6707.
		(ChargedOnAdded::NotYet, 6_930),
		(ChargedOnAdded::AsAdded, 6_969),
	] {
		let mut book = Book::with("2027-01-25", |data| {
			add_loan(data, "debt", 1_200_000, Lent::from(AccountMeta::default()));
			for row in data.transactions.values_mut() {
				if row.account == loan() {
					row.date = day("2027-01-25");
				}
			}
		});
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.paying = Paying::No {
				since: day("2026-11-01"),
				interest: StillBuilding::Yes,
				added: added_as,
			};
		});
		run(&mut book, "2027-01-25");
		let expected = rows(&[("2026-11-30", -6_707), ("2026-12-31", -second)]);
		assert_eq!(added(&book), expected);
		let linked = LinkedRows::new(book.data());
		let interest = InterestBook::new(&linked, book.today).unwrap();
		for entry in interest.entries(&loan()).unwrap() {
			let period = &book.data().interest_periods[&(loan(), entry.end)];
			assert_eq!(Some(entry.amount), period.computed, "{entry:?}");
		}
	}
}

fn added_on(today: &str, label: AccountLabel, owed: i64) -> Book {
	Book::with(today, |data| {
		let meta = AccountMeta {
			label: Some(label.code().to_owned()),
			..AccountMeta::default()
		};
		add_loan(data, "debt", owed, Lent::from(meta));
		for row in data.transactions.values_mut() {
			if row.account == loan() {
				row.date = day(today);
			}
		}
	})
}

/// What we say saving adds is what the rest of the day then adds.
fn save_and_run(book: &mut Book, change: impl Fn(&mut LoanDetails)) -> Option<(String, i64)> {
	let planned = plan(book, &change).unwrap();
	let said = with_changes(book, &planned).1.adds().unwrap();
	let days =
		|book: &Book| -> std::collections::BTreeMap<_, _> { added(book).into_iter().collect() };
	save(book, change);
	let before = days(book);
	let today = book.today.to_string();
	run(book, &today);
	let mut new = days(book);
	new.retain(|date, _| !before.contains_key(date));
	let written = new.first_key_value().map(|(first, _)| {
		let last = new.last_key_value().unwrap().0;
		(day(first), day(last), -new.values().sum::<i64>())
	});
	assert_eq!(
		said.map(|adds| (adds.first, adds.last, adds.total.minor())),
		written
	);
	said.map(|adds| {
		(
			format!("{} to {}", adds.first, adds.last),
			adds.total.minor(),
		)
	})
}

fn expenses(book: &Book) -> i64 {
	let data = book.data();
	let dates = veritas_reports::Period::new(day("2026-01-01"), book.today).unwrap();
	let rows = veritas_reports::classify(data);
	let income = veritas_reports::income_statement(data, &rows, dates).unwrap();
	income.total_expenses.total.minor()
}

/// 85 days unpaid on the day it was added. The person says whether the
/// balance they typed has that interest already.
#[test]
fn a_loan_added_after_months_unpaid_adds_what_its_balance_lacks() {
	let unpaid_since_november = |includes: bool| {
		move |details: &mut LoanDetails| {
			details.rate_e8 = Some(RATE);
			details.paying = not_since("2026-11-01");
			details.balance_includes = includes;
		}
	};
	let fresh = || added_on("2027-01-25", AccountLabel::AutoLoan, 1_200_000);

	let mut lacks = fresh();
	assert!(!form(&lacks).details.balance_includes);
	let adds = save_and_run(&mut lacks, unpaid_since_november(false));
	assert_eq!(adds, Some(("2026-11-30 to 2026-12-31".to_owned(), 13_637)));
	assert_eq!((owed(&lacks), expenses(&lacks)), (1_213_637, 13_637));

	let mut has = fresh();
	assert_eq!(save_and_run(&mut has, unpaid_since_november(true)), None);
	assert_eq!((added(&has), waiting(&has)), (vec![], vec![]));
	assert_eq!((owed(&has), expenses(&has)), (1_200_000, 0));
	assert_eq!(
		(unpaid(&has), form(&has).details.balance_includes),
		(0, true)
	);
	run(&mut has, "2027-03-01");
	// January 26 to 31 on 1200000, then February's 28 days on it.
	assert_eq!(
		added(&has),
		rows(&[("2027-01-31", -1_341), ("2027-02-28", -6_260)])
	);

	save(&mut has, |details| {
		details.rate_e8 = Some(RATE);
		details.payment = Some(cents(20_000));
	});
	assert!(form(&has).details.balance_includes);
	assert_eq!(added(&has).len(), 2);
}

/// The answer can be changed later, and undone.
#[test]
fn what_a_balance_includes_can_be_changed() {
	let mut book = added_on("2027-01-25", AccountLabel::AutoLoan, 1_200_000);
	save_and_run(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2026-11-01");
	});
	run(&mut book, "2027-03-01");
	let lacks = added(&book);
	assert_eq!(lacks.len(), 4);

	let change = plan(&book, |details| details.balance_includes = true).unwrap();
	let dates = change.removed.dates.iter().map(ToString::to_string);
	let dates: Vec<_> = dates.collect();
	assert_eq!(dates, ["2026-11-30", "2026-12-31"]);
	assert_eq!(change.removed.total.minor(), 13_637);
	assert_eq!(
		reworked(&change.reworked),
		[moved(("2027-01-31", 6_930), ("2027-01-31", 1_341))]
	);
	let added_again = save_and_run(&mut book, |details| details.balance_includes = true);
	assert_eq!(added_again, None);
	assert_eq!(added(&book)[0], ("2027-01-31".to_owned(), -1_341));
	assert!(form(&book).details.balance_includes);
	let settings = &book.data().account_interest[&loan()];
	assert_eq!(settings.included_through, Some(day("2027-01-25")));

	save_and_run(&mut book, |details| details.balance_includes = false);
	assert_eq!(added(&book), lacks);
	book.undo();
	book.undo();
	assert_eq!(added(&book)[0], ("2027-01-31".to_owned(), -1_341));
	book.undo();
	assert_eq!(added(&book), lacks);
}

fn includes(details: &mut LoanDetails) {
	details.balance_includes = true;
}

fn lacks(details: &mut LoanDetails) {
	details.balance_includes = false;
}

fn clear_all(book: &mut Book) {
	let on_loan = book.data().transactions.values();
	let cleared: Vec<_> = on_loan
		.filter(|row| row.account == loan() && !row.starting_balance)
		.map(|row| {
			Row::Transaction(veritas_domain::Transaction {
				cleared: true,
				reconciled: true,
				..row.clone()
			})
		})
		.collect();
	book.found(|_| cleared.clone());
}

/// A stretch that starts later has what built up before it in its first row.
#[test]
fn a_later_stretchs_first_row_follows_what_a_balance_includes() {
	let mut book = added_on("2027-01-25", AccountLabel::AutoLoan, 1_200_000);
	save_and_run(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.last_payment = Some(day("2026-12-05"));
	});
	book.today = day("2027-03-01");
	set_span(&mut book, None, Some(stretch("2027-02-10", None))).unwrap();
	run(&mut book, "2027-03-01");
	// 86 days from December 5, or 34 from January 26.
	let (since_paid, since_added) = (
		rows(&[("2027-02-28", -19_226)]),
		rows(&[("2027-02-28", -7_601)]),
	);
	assert_eq!(added(&book), since_paid);
	save_and_run(&mut book, includes);
	assert_eq!(added(&book), since_added);
	save_and_run(&mut book, lacks);
	assert_eq!(added(&book), since_paid);
	clear_all(&mut book);
	assert!(matches!(plan(&book, includes), Err(CoreError::Invalid(_))));
}

/// The days a deleted row was for stay out, and the rest of its month comes
/// back.
#[test]
fn a_deleted_part_month_keeps_its_days() {
	let mut book = added_on("2027-01-25", AccountLabel::AutoLoan, 1_200_000);
	save_and_run(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2026-11-01");
		details.balance_includes = true;
	});
	run(&mut book, "2027-02-01");
	assert_eq!(added(&book), rows(&[("2027-01-31", -1_341)]));
	let row = book.data().interest_periods[&(loan(), day("2027-01-31"))].clone();
	let row = book.data().interest_row(&row).unwrap().id.clone();
	book.act(|data, _, _| transactions::delete(data, &row))
		.unwrap();
	save_and_run(&mut book, lacks);
	let months = [
		("2026-11-30", -6_707),
		("2026-12-31", -6_930),
		("2027-01-25", -5_589),
	];
	assert_eq!(added(&book), rows(&months));
}

/// A month that starts after what a balance includes is no part of it.
#[test]
fn a_month_after_what_a_balance_includes_stays() {
	let mut book = added_on("2027-01-31", AccountLabel::AutoLoan, 1_200_000);
	save_and_run(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2026-11-01");
	});
	run(&mut book, "2027-03-01");
	clear_february(&mut book);
	let change = plan(&book, includes).unwrap();
	let dates = change.removed.dates.iter().map(ToString::to_string);
	let dates: Vec<_> = dates.collect();
	assert_eq!(dates, ["2026-11-30", "2026-12-31", "2027-01-31"]);
	save_and_run(&mut book, includes);
	assert_eq!(added(&book).len(), 1);
	save_and_run(&mut book, lacks);
	assert_eq!(added(&book).len(), 4);
}

fn clear_february(book: &mut Book) {
	let february = book.data().transactions.values();
	let february = february.filter(|row| row.date == day("2027-02-28"));
	let rows: Vec<_> = february
		.map(|row| {
			Row::Transaction(veritas_domain::Transaction {
				cleared: true,
				..row.clone()
			})
		})
		.collect();
	assert_eq!(rows.len(), 1);
	book.found(|_| rows.clone());
}

/// Months from before a last payment the person typed can't be worked out
/// again, so what was added for them stays.
#[test]
fn months_before_a_later_start_stay_added() {
	let mut book = added_on("2027-01-25", AccountLabel::AutoLoan, 1_200_000);
	save_and_run(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2026-11-01");
	});
	run(&mut book, "2027-02-20");
	let months = added(&book);
	assert_eq!(months.len(), 3);
	set_span(
		&mut book,
		Some("2026-11-01"),
		Some(stretch("2026-11-01", Some("2027-02-09"))),
	)
	.unwrap();
	save_and_run(&mut book, |details| {
		details.last_payment = Some(day("2027-02-10"));
	});
	assert_eq!(added(&book), months);
	save_and_run(&mut book, includes);
	// January's has 6 days after the balance was typed.
	let cut = rows(&[("2027-01-31", -1_341)]);
	assert_eq!(added(&book), cut);
	save_and_run(&mut book, lacks);
	assert_eq!(added(&book), cut);
}

/// A payment inside a stretch, with the balance's interest in it, moves no
/// start until the balance lacks it.
#[test]
fn a_start_inside_a_stretch_follows_what_a_balance_includes() {
	let fresh = |balance_includes: bool| {
		let mut book = added_on("2027-01-05", AccountLabel::AutoLoan, 1_200_000);
		pay(&mut book, "2027-01-10", 20_000, 0);
		book.today = day("2027-02-01");
		save_and_run(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.last_payment = Some(day("2027-01-10"));
			details.balance_includes = balance_includes;
		});
		book
	};
	let mut first = fresh(false);
	set_span(&mut first, None, Some(stretch("2027-01-01", None))).unwrap();
	run(&mut first, "2027-02-01");

	let mut later = fresh(true);
	set_span(&mut later, None, Some(stretch("2027-01-01", None))).unwrap();
	run(&mut later, "2027-02-01");
	save_and_run(&mut later, lacks);
	assert_eq!(starts(&later), starts(&first));
	assert_eq!(added(&later), added(&first));

	let mut at_once = fresh(false);
	let both = |details: &mut LoanDetails| {
		details.paying = not_since("2027-01-01");
		details.balance_includes = true;
	};
	save_and_run(&mut at_once, both);
	let mut one_by_one = fresh(false);
	save_and_run(&mut one_by_one, includes);
	save_and_run(&mut one_by_one, |details| {
		details.paying = not_since("2027-01-01");
	});
	assert_eq!(starts(&at_once), starts(&one_by_one));
	assert_eq!(added(&at_once), added(&one_by_one));
}

/// Paying again promises a last row only when there are days left for it.
#[test]
fn paying_again_adds_nothing_a_balance_already_has() {
	let through = |balance_includes: bool| {
		let mut book = added_on("2027-01-25", AccountLabel::AutoLoan, 1_200_000);
		save_and_run(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.paying = not_since("2026-11-01");
			details.balance_includes = balance_includes;
		});
		let change = plan(&book, |details| {
			details.paying = paying_from("2027-01-20");
		});
		change.unwrap().adds_through
	};
	assert_eq!(through(false), Some(day("2027-01-19")));
	assert_eq!(through(true), None);
}

/// A whole transfer with nothing due on it hides no later one.
#[test]
fn a_whole_transfer_with_nothing_due_is_passed_over() {
	let mut book = added_on("2027-01-05", AccountLabel::AutoLoan, 1_200_000);
	save_and_run(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.last_payment = Some(day("2027-01-05"));
		details.balance_includes = true;
	});
	whole(&mut book, "2027-01-05");
	whole(&mut book, "2027-02-05");
	book.today = day("2027-02-06");
	let later = offered(&book).map(|found| found.on);
	assert_eq!(later, Some(day("2027-02-05")));
}

/// A row the lender's statement has already matched stays.
#[test]
fn a_cleared_row_keeps_what_a_balance_includes() {
	let mut book = added_on("2027-01-25", AccountLabel::AutoLoan, 1_200_000);
	save_and_run(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2026-11-01");
	});
	let matched = book.data().transactions.values();
	let matched = matched.filter(|row| row.account == loan() && !row.starting_balance);
	let rows: Vec<_> = matched
		.map(|row| {
			Row::Transaction(veritas_domain::Transaction {
				cleared: true,
				reconciled: true,
				..row.clone()
			})
		})
		.collect();
	book.found(|_| rows.clone());
	let refused = plan(&book, |details| details.balance_includes = true);
	let says = refused.unwrap_err().to_string();
	assert!(
		says.ends_with(" is cleared, so this change can't leave it out."),
		"{says}"
	);
}

/// A monthly figure is shared out by days when the balance has part of it.
#[test]
fn a_monthly_loans_balance_can_have_part_of_a_month() {
	let mut book = added_on("2027-01-20", AccountLabel::Mortgage, 30_000_000);
	let adds = save_and_run(&mut book, |details| {
		details.rate_e8 = Some(4_625_000);
		details.payment_day = Some(1);
		details.paying = not_since("2026-11-02");
		details.balance_includes = true;
	});
	assert_eq!(adds, None);
	run(&mut book, "2027-03-02");
	// What is left of 115625 after 20 of January's 31 days, then a whole month.
	assert_eq!(
		added(&book),
		rows(&[("2027-02-01", -41_028), ("2027-03-01", -115_625)])
	);
}

/// Two rows for parts of one month leave the rest of it due.
#[test]
fn two_parts_of_a_month_come_to_the_month() {
	for (includes, january) in [(false, 4_168), (true, 1_536)] {
		let mut book = added_on("2027-01-12", AccountLabel::Mortgage, 1_200_000);
		save_and_run(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.payment_day = Some(1);
			details.balance_includes = includes;
		});
		book.today = day("2027-03-05");
		for part in ["2027-01-19", "2027-02-07"] {
			set_span(&mut book, None, Some(stretch(part, Some(part)))).unwrap();
			run(&mut book, "2027-03-05");
		}
		// January's 6800 for 19 of its 31 days, less the 12 it had when it was
		// added, then the other 12 and 6 of February's 28.
		assert_eq!(
			added(&book),
			rows(&[("2027-01-19", -january), ("2027-02-07", -4_332)])
		);
	}
}

/// The same answer on a loan in payments leaves nothing unpaid that day.
#[test]
fn a_loan_in_payments_can_start_with_its_interest_included() {
	let due = |includes: bool| {
		let mut book = added_on("2027-01-25", AccountLabel::AutoLoan, 1_200_000);
		save_and_run(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.last_payment = Some(day("2027-01-05"));
			details.balance_includes = includes;
		});
		book.today = day("2027-02-05");
		preview(&book, "2027-02-05", 45_000, 0)
			.interest
			.unwrap()
			.minor()
	};
	// 31 days from January 5, or 10 from January 26.
	assert_eq!((due(false), due(true)), (6_930, 2_236));
}

/// A balance brought into line the day a loan was added is what it stood at
/// all along. It isn't a payment.
#[test]
fn an_adjustment_the_day_a_loan_was_added_joins_its_balance() {
	let mut book = added_on("2027-01-25", AccountLabel::AutoLoan, 1_200_000);
	book.act(|data, today, clock| {
		let (statement, rules) = (cents(-1_190_000), RuleBook::new(data));
		let planned = payees::reconcile_adjustment(data, &loan(), statement, &rules, today, clock)?;
		Ok(planned.rows)
	})
	.unwrap();
	save_and_run(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2026-11-01");
	});
	assert_eq!(
		added(&book),
		rows(&[("2026-11-30", -6_651), ("2026-12-31", -6_873)])
	);
}

/// A payment on the day a loan was added covers what was added before it, and
/// leaves the months before it alone.
#[test]
fn a_payment_the_day_a_loan_was_added_counts_from_that_day() {
	let mut book = Book::with("2027-01-25", |data| {
		add_loan(data, "debt", 1_200_000, Lent::from(AccountMeta::default()));
		for row in data.transactions.values_mut() {
			if row.account == loan() {
				row.date = day("2027-01-25");
			}
		}
	});
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2026-11-01");
	});
	run(&mut book, "2027-01-25");
	pay(&mut book, "2027-01-25", 20_000, 0);
	run(&mut book, "2027-02-01");
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let entries = interest.entries(&loan()).unwrap().into_iter();
	let worked_out: Vec<_> = entries.map(|entry| entry.amount.minor()).collect();
	// January: 24 days on 1200000, then 7 on 1193637.
	assert_eq!(worked_out, [-6_707, -6_930, -6_922]);
	assert_eq!(added(&book).last().unwrap().1, -6_922);
}

/// A mortgage added on its first due date owes that month.
#[test]
fn a_first_due_date_can_be_the_day_a_loan_was_added() {
	let mut book = Book::with("2027-02-01", |data| {
		add_loan(data, "debt", 30_000_000, Lent::from(AccountMeta::default()));
		for row in data.transactions.values_mut() {
			if row.account == loan() {
				row.date = day("2027-02-01");
			}
		}
	});
	save(&mut book, |details| {
		details.rate_e8 = Some(4_625_000);
		details.payment_day = Some(1);
		details.method = LoanMethod::Monthly;
		details.first_due = Some(day("2027-02-01"));
	});
	assert_eq!(starts(&book), day("2027-01-02"));
	assert_eq!(form(&book).details.first_due, Some(day("2027-02-01")));
	book.today = day("2027-02-02");
	assert_eq!((months_unpaid(&book), unpaid(&book)), (1, 115_625 + 3_801));
	set_span(&mut book, None, Some(stretch("2026-12-15", None))).unwrap();
	set_span(&mut book, Some("2026-12-15"), None).unwrap();
	assert_eq!(starts(&book), day("2027-01-02"));
}

/// A stretch moved past another leaves the other where it was.
#[test]
fn a_stretch_moved_past_another_leaves_its_interest() {
	let mut book = owing("2027-07-02", AccountLabel::AutoLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2027-01-01");
	});
	set_span(
		&mut book,
		Some("2027-01-01"),
		Some(stretch("2027-01-01", Some("2027-01-31"))),
	)
	.unwrap();
	set_span(
		&mut book,
		None,
		Some(stretch("2027-03-01", Some("2027-03-31"))),
	)
	.unwrap();
	let moved = stretch("2027-06-01", Some("2027-06-30"));
	set_span(&mut book, Some("2027-01-01"), Some(moved)).unwrap();
	assert_eq!(starts(&book), day("2027-03-01"));
	run(&mut book, "2027-07-02");
	let ends: Vec<_> = added(&book).into_iter().map(|(on, _)| on).collect();
	assert_eq!(ends, ["2027-03-31", "2027-06-30"]);
	// 122 days from March 1 through June 30.
	let total: i64 = added(&book).iter().map(|(_, amount)| amount).sum();
	assert!(
		(total + 1_200_000 * 68 * 122 / 365_000).abs() <= 60,
		"{total}"
	);
}

#[test]
fn a_rate_of_nothing_is_checked_every_six_months() {
	let mut book = owing("2027-04-01", AccountLabel::StudentLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2027-01-01");
	});
	let none = RateEntry {
		from: Some(day("2027-03-01")),
		rate_e8: 0,
		basis: veritas_domain::RateBasis::Nominal,
		waives_unpaid: false,
	};
	book.act(|data, today, _| interest::set_rate(data, &loan(), &none, today))
		.unwrap();
	let settings = &book.data().account_interest[&loan()];
	assert_eq!(settings.rate_check_months, Some(6));

	let checked = |book: &Book| book.data().account_interest[&loan()].rate_check_months;
	book.undo();
	let until_march = RateEntry {
		rate_e8: RATE,
		..none
	};
	book.act(|data, today, _| interest::set_rate(data, &loan(), &until_march, today))
		.unwrap();
	assert_eq!(checked(&book), Some(12));
	let february = RateEntry {
		from: Some(day("2027-02-01")),
		..none
	};
	book.act(|data, today, _| {
		interest::replace_rate(data, &loan(), until_march.from, &february, today)
	})
	.unwrap();
	assert_eq!(
		checked(&book),
		Some(6),
		"the entry it replaces doesn't end it"
	);
	let plain = AccountId::new("checking");
	assert!(interest::set_rate(book.data(), &plain, &none, book.today).is_err());
}

/// Payments with no interest part leave the balance low once nothing adds
/// interest for their days, so a shorter stretch names them.
#[test]
fn shortening_a_stretch_names_its_payments_without_interest() {
	let mut book = owing("2027-06-10", AccountLabel::StudentLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.last_payment = Some(day("2026-12-31"));
	});
	let from = day("2027-01-01");
	set_span(&mut book, None, Some(stretch("2027-01-01", None))).unwrap();
	pay(&mut book, "2027-03-20", 5_000, 0);
	pay(&mut book, "2027-05-20", 6_000, 0);
	assert_eq!(run(&mut book, "2027-06-10"), 5);
	let entry = stretch("2027-01-01", Some("2027-04-30"));
	let change =
		interest::set_span(book.data(), &loan(), Some(from), Some(entry), book.today).unwrap();
	let named: Vec<_> = change
		.removed
		.payments
		.iter()
		.map(|paid| (paid.on, paid.amount.minor()))
		.collect();
	assert_eq!(named, [(day("2027-05-20"), 6_000)]);
}

/// The payments a stretch leaves are named only when interest was due on them.
#[test]
fn only_payments_that_carry_interest_are_named() {
	let named = |book: &Book, from: &str| -> Vec<(String, i64)> {
		let gone = interest::set_span(book.data(), &loan(), Some(day(from)), None, book.today);
		let payments = gone.unwrap().removed.payments.into_iter();
		payments
			.map(|paid| (paid.on.to_string(), paid.amount.minor()))
			.collect()
	};
	let daily = |rate_e8: i64| {
		let mut book = owing("2027-06-10", AccountLabel::AutoLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(rate_e8);
			details.last_payment = Some(day("2026-12-31"));
		});
		set_span(&mut book, None, Some(stretch("2027-01-01", None))).unwrap();
		pay(&mut book, "2027-03-20", 45_000, 0);
		pay(&mut book, "2027-03-20", 5_000, 0);
		pay(&mut book, "2027-04-20", 45_000, 0);
		book
	};
	let both = rows(&[("2027-03-20", 45_000), ("2027-04-20", 45_000)]);
	assert_eq!(named(&daily(RATE), "2027-01-01"), both);
	assert_eq!(named(&daily(0), "2027-01-01"), []);

	let mut book = mortgage("2027-03-20", |details| {
		details.last_payment = Some(day("2027-01-01"));
	});
	pay(&mut book, "2027-02-01", 159_000, 115_625);
	set_span(&mut book, None, Some(stretch("2027-02-05", None))).unwrap();
	pay(&mut book, "2027-02-15", 20_000, 0);
	assert_eq!(named(&book, "2027-02-05"), []);
	let mut split = draft("2027-03-01", 204_000, 0);
	split.parts.escrow = cents(45_000);
	split.escrow_category = Some(CategoryId::new("interest"));
	book.act(|data, today, clock| {
		let rules = RuleBook::new(data);
		loans::record_payment(data, &split, &rules, today, clock).map(|(rows, _)| rows)
	})
	.unwrap();
	assert_eq!(named(&book, "2027-02-05"), rows(&[("2027-03-01", 204_000)]));
}

/// With no stretch left, nothing covers the first payment either.
#[test]
fn a_first_payment_the_day_a_stretch_began_is_named() {
	let mut book = owing("2027-02-10", AccountLabel::AutoLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.last_payment = Some(day("2026-12-31"));
	});
	save(&mut book, |details| {
		details.paying = not_since("2027-01-20")
	});
	pay(&mut book, "2027-01-20", 45_000, 0);
	let named = |first: &str| -> Vec<_> {
		let change = plan(&book, |details| details.paying = paying_from(first)).unwrap();
		let payments = change.removed.payments.iter();
		payments
			.map(|paid| (paid.on, paid.amount.minor()))
			.collect()
	};
	assert_eq!(named("2027-01-20"), [(day("2027-01-20"), 45_000)]);
	assert_eq!(named("2027-01-21"), []);
}

/// Saving terms on a loan that keeps track of interest keeps its interest.
#[test]
fn loan_terms_saved_the_old_way_keep_the_interest() {
	let mut book = owing("2027-06-10", AccountLabel::StudentLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.last_payment = Some(day("2027-05-31"));
	});
	let before = book.data().account_interest[&loan()].clone();
	let terms = veritas_domain::LoanTerms {
		rate_e8: Some(5_500_000),
		payment: Some(cents(14_000)),
		payment_day: Some(15),
		lender: None,
	};
	book.act(|data, today, now| loans::set_loan_terms(data, &loan(), &terms, today, now))
		.unwrap();
	assert_eq!(rates(&book), [(None, 5_500_000)]);
	let after = &book.data().account_interest[&loan()];
	assert_eq!(
		(after.active, after.accrue_from),
		(true, before.accrue_from)
	);
	assert_eq!(
		book.data().account_meta[&loan()].loan_payment,
		Some(cents(14_000))
	);
}

/// The next payment asks for what a short one leaves, so there is nothing to
/// record by hand.
#[test]
fn a_payment_below_its_interest_only_suggests_an_adjustment_without_tracking() {
	let refusal = |book: &Book| {
		let draft = draft("2027-06-10", 5_000, 6_000);
		let rules = RuleBook::new(book.data());
		loans::record_payment(book.data(), &draft, &rules, book.today, 1.0)
			.unwrap_err()
			.to_string()
	};
	let mut book = owing("2027-06-10", AccountLabel::StudentLoan, 1_200_000);
	assert!(refusal(&book).contains("adjustment"));
	save(&mut book, |details| details.rate_e8 = Some(RATE));
	assert!(!refusal(&book).contains("adjustment"));
}

/// INT-4.1a: a payment after the stretch that covers its days too.
#[test]
fn a_later_payment_that_took_the_stretchs_interest_is_named() {
	let mut book = owing("2027-05-01", AccountLabel::StudentLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.last_payment = Some(day("2026-12-31"));
	});
	pay(&mut book, "2027-04-15", 20_000, 20_000 - 1_000);
	let entry = stretch("2027-01-01", Some("2027-03-31"));
	let change = interest::set_span(book.data(), &loan(), None, Some(entry), book.today).unwrap();
	let overlap = change.overlap.unwrap();
	assert_eq!(overlap.date, day("2027-04-15"));
	assert_eq!(
		(overlap.interest, overlap.built),
		(cents(19_000), cents(3_128))
	);
	let extra = overlap.counted_twice;
	assert_eq!(extra, cents(19_000 - 3_128));
	let payment: TransactionId = overlap.payment.unwrap();
	book.act(|data, _, _| {
		let mut rows = change.rows.clone();
		rows.extend(interest::move_to_principal(data, &loan(), &payment, extra)?);
		Ok(rows)
	})
	.unwrap();
	assert_eq!(owed(&book), 1_200_000 - 16_872);
	let clean = interest::set_span(
		book.data(),
		&loan(),
		Some(day("2027-01-01")),
		Some(entry),
		book.today,
	);
	assert_eq!(clean.unwrap().overlap, None);
}

/// INT-4.7.
#[test]
fn whole_transfers_can_have_their_interest_added() {
	let mut book = owing("2027-01-10", AccountLabel::AutoLoan, 2_000_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(7_250_000);
		details.last_payment = Some(day("2027-01-10"));
	});
	book.found(|data: &BudgetData| {
		let mut settings = data.account_interest[&loan()].clone();
		settings.interest_day = 10;
		settings.accrue_from = day("2027-01-11");
		vec![Row::AccountInterest(settings.into())]
	});
	let entry = SpanEntry {
		reason: SpanReason::WholeTransfers,
		..stretch("2027-01-11", None)
	};
	book.today = day("2027-01-11");
	set_span(&mut book, None, Some(entry)).unwrap();
	pay(&mut book, "2027-02-10", 45_000, 0);
	assert_eq!(run(&mut book, "2027-02-11"), 1);
	assert_eq!(added(&book), rows(&[("2027-02-10", -12_306)]));
	assert_eq!(owed(&book), 1_967_306);
	assert_eq!(question(&book), None, "only a loan nobody pays asks");
	assert_eq!(
		form(&book).details.paying,
		Paying::Yes {
			first_payment: None
		}
	);
	let period = &book.data().interest_periods[&(loan(), day("2027-02-10"))];
	assert_eq!(period.status, PeriodStatus::Booked);
}

fn preview(book: &Book, date: &str, total: i64, interest: i64) -> loans::InterestDue {
	let draft = draft(date, total, interest);
	let preview = loans::payment_preview(book.data(), &draft, book.today).unwrap();
	assert_eq!(preview.estimate, None, "one figure for interest, not two");
	preview.due.unwrap()
}

fn computed(book: &Book) -> Vec<Option<i64>> {
	let parts = book.data().loan_payment_parts.values();
	parts
		.filter(|part| !part.tombstone)
		.map(|part| part.computed.map(veritas_domain::Money::minor))
		.collect()
}

/// INT-4.1e and INT-14.17.
#[test]
fn interest_already_added_is_never_charged_again() {
	let mut book = owing("2027-01-01", AccountLabel::StudentLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2027-01-01");
	});
	run(&mut book, "2027-03-01");
	save(&mut book, |details| {
		details.paying = paying_from("2027-03-01")
	});
	book.today = day("2027-03-15");
	assert_eq!(
		preview(&book, "2027-03-15", 10_000, 0).interest,
		Some(cents(3_128))
	);
	let twice = preview(&book, "2027-03-15", 10_000, 10_000);
	let twice = twice.counted_twice.unwrap();
	assert_eq!(
		(twice.amount, twice.through),
		(cents(6_872), day("2027-02-28"))
	);
	assert_eq!(
		preview(&book, "2027-03-15", 10_000, 3_128).counted_twice,
		None
	);
	let most = preview(&book, "2027-03-15", 50_000, 40_000);
	assert_eq!(
		most.counted_twice.unwrap().amount,
		cents(13_181),
		"all that was added"
	);
	let inside = preview(&book, "2027-02-15", 10_000, 0);
	assert_eq!(inside.interest, None);
	assert_eq!(inside.why_blank, Some(veritas_rules::NoPrefill::Added));

	pay(&mut book, "2027-03-15", 10_000, 3_128);
	assert_eq!(computed(&book), [Some(3_128)], "saved as we filled it in");
	assert_eq!(owed(&book), 1_213_181 - 6_872);
	book.today = day("2027-03-29");
	assert_eq!(
		preview(&book, "2027-03-29", 10_000, 0).interest,
		Some(cents(3_128))
	);
	let defaults = loans::payment_defaults(book.data(), &loan(), book.today).unwrap();
	assert_eq!(defaults.interest, Some(cents(3_128)));
	let early = preview(&book, "2027-03-10", 10_000, 0);
	let later = veritas_rules::NoPrefill::LaterPayment(day("2027-03-15"));
	assert_eq!(early.why_blank, Some(later));
	pay(&mut book, "2027-03-29", 10_000, 3_000);
	assert!(computed(&book).contains(&None), "the person's own figure");
}

/// INT-4.1e in Move money. What is typed over the 3128 that is new is only
/// counted twice while that much would still be owed.
#[test]
fn use_never_takes_a_loan_below_nothing_and_settles_it_in_one_press() {
	let mut book = owing("2027-01-01", AccountLabel::StudentLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2027-01-01");
	});
	run(&mut book, "2027-03-01");
	save(&mut book, |details| {
		details.paying = paying_from("2027-03-01")
	});
	book.today = day("2027-03-15");
	let warned = |total: i64, typed: i64| {
		let found = preview(&book, "2027-03-15", total, typed).counted_twice;
		found.map(|found| (found.amount.minor(), found.new.minor()))
	};
	assert_eq!(warned(1_216_312, 3_131), None);
	assert_eq!(warned(1_216_309, 16_309), Some((13_181, 3_128)));

	let owed = 1_213_181;
	for total in [
		10_000, 1_213_181, 1_216_309, 1_216_312, 1_220_000, 1_230_000,
	] {
		for typed in (0..=20_000)
			.step_by(1_009)
			.chain([3_127, 3_128, 3_131, 16_309])
		{
			let left = owed - (total - typed);
			let case = format!("{total} with {typed}");
			let Some((amount, to_use)) = warned(total, typed) else {
				continue;
			};
			assert!(left > 0, "{case}: it reaches 0 as typed");
			assert!(amount > 2 && amount <= left, "{case}");
			assert!(owed - (total - to_use) >= 0, "{case}: Use pays too much");
			assert_eq!(warned(total, to_use), None, "{case}: Use settles it");
		}
	}
}

fn in_yen(book: &mut Book) {
	book.act(|data, _, _| veritas_session::settings::set_currency(data, "JPY"))
		.unwrap();
}

/// 9,000 yen at 6.5%, not paid from January through February.
fn deferred_in_yen(before_its_rows: bool) -> Book {
	let mut book = owing("2027-01-01", AccountLabel::StudentLoan, 900_000);
	if before_its_rows {
		in_yen(&mut book);
	}
	save(&mut book, |details| {
		details.rate_e8 = Some(6_500_000);
		details.paying = not_since("2027-01-01");
	});
	run(&mut book, "2027-03-01");
	save(&mut book, |details| {
		details.paying = paying_from("2027-03-01")
	});
	book.today = day("2027-03-14");
	if !before_its_rows {
		in_yen(&mut book);
	}
	book
}

/// INT-9.2. In dollars the same loan adds 4965 and 4485.
#[test]
fn a_loan_in_yen_adds_and_proposes_whole_yen() {
	let mut book = deferred_in_yen(true);
	assert_eq!(
		added(&book),
		rows(&[("2027-01-31", -5_000), ("2027-02-28", -4_500)])
	);
	assert_eq!(unpaid(&book), 2_100);
	let due = preview(&book, "2027-03-14", 30_000, 2_100);
	assert_eq!(
		(due.interest, due.counted_twice),
		(Some(cents(2_100)), None)
	);

	pay(&mut book, "2027-03-14", 30_000, 2_100);
	assert_eq!(owed(&book), 900_000 + 9_500 - 27_900);
	assert_eq!(unpaid(&book), 0);
}

/// Rows from before keep their hundredths, and rounding alone never asks to
/// change them.
#[test]
fn interest_already_on_a_loan_in_yen_stays_as_it_is() {
	let mut book = deferred_in_yen(false);
	let kept = rows(&[("2027-01-31", -4_965), ("2027-02-28", -4_485)]);
	assert_eq!(added(&book), kept);
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	assert_eq!(interest.revised(&loan()).unwrap(), []);
	let due = preview(&book, "2027-03-14", 30_000, 2_100);
	assert_eq!(
		(due.interest, due.counted_twice),
		(Some(cents(2_100)), None)
	);

	save(&mut book, |details| {
		details.method = LoanMethod::Daily365;
	});
	assert_eq!(added(&book), kept, "4968 and 4488 are the same whole yen");
}

fn whole(book: &mut Book, date: &str) {
	let wanted = Draft {
		id: None,
		account: AccountId::new("checking"),
		date: day(date),
		amount: cents(-45_000),
		payee: Some(PayeeId::new("to-debt")),
		category: Some(CategoryId::new("principal")),
		notes: None,
		cleared: false,
		splits: Vec::new(),
	};
	book.act(|data, _, clock| {
		transactions::insert(data, &wanted, None, clock).map(|planned| planned.rows)
	})
	.unwrap();
}

fn offered(book: &Book) -> Option<WholePayment> {
	let linked = LinkedRows::new(book.data());
	let facts = LoanFacts::new(&linked, &loan(), book.today).unwrap();
	facts.whole_payment().unwrap()
}

/// INT-4.1d.
#[test]
fn a_whole_transfer_can_be_split_later() {
	let mut book = owing("2027-02-10", AccountLabel::AutoLoan, 2_000_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(7_250_000);
		details.last_payment = Some(day("2027-01-10"));
	});
	whole(&mut book, "2027-02-10");
	whole(&mut book, "2027-03-10");
	book.today = day("2027-03-10");
	let first = offered(&book).unwrap();
	assert_eq!((first.on, first.amount), (day("2027-02-10"), cents(45_000)));
	assert_eq!(first.interest, cents(12_315));
	let split = PaymentDraft {
		id: Some(first.transaction.clone()),
		..draft("2027-02-10", 45_000, 12_315)
	};
	let due = loans::payment_preview(book.data(), &split, book.today).unwrap();
	assert_eq!(due.due.unwrap().interest, Some(cents(12_315)));
	book.act(|data, today, clock| {
		let rules = RuleBook::new(data);
		loans::record_payment(data, &split, &rules, today, clock).map(|(rows, _)| rows)
	})
	.unwrap();
	assert_eq!(owed(&book), 2_000_000 - 32_685 - 45_000);
	assert_eq!(computed(&book), [Some(12_315)]);
	let second = offered(&book).unwrap();
	assert_eq!(
		(second.on, second.interest),
		(day("2027-03-10"), cents(10_942))
	);
}

/// INT-4.1a: a payment from before the stretch that set the start back moves
/// the start when it is recorded, so a later change moves nothing.
#[test]
fn a_payment_before_the_stretch_moves_the_start_when_it_is_recorded() {
	let mut book = owing("2026-12-31", AccountLabel::AutoLoan, 1_200_000);
	pay(&mut book, "2026-12-31", 10_000, 0);
	save(&mut book, |details| {
		details.rate_e8 = Some(12_000_000);
		details.method = LoanMethod::Daily365;
	});
	set_span(&mut book, None, Some(stretch("2026-12-30", None))).unwrap();
	assert_eq!((starts(&book), unpaid(&book)), (day("2026-12-30"), 395));
	let before = settings(&book);

	pay(&mut book, "2026-12-29", 10_000, 0);
	assert_eq!((starts(&book), unpaid(&book)), (day("2026-12-29"), 782));
	let moved = settings(&book);
	book.undo();
	assert_eq!((settings(&book), unpaid(&book)), (before.clone(), 395));
	book.bus.redo().unwrap();
	assert_eq!((settings(&book), unpaid(&book)), (moved.clone(), 782));

	assert_eq!(plan(&book, |_| {}).unwrap(), LoanChange::default());
	save(&mut book, |details| details.method = LoanMethod::Daily36525);
	assert_eq!((starts(&book), unpaid(&book)), (day("2026-12-29"), 782));
	save(&mut book, |details| details.method = LoanMethod::Daily365);
	assert_eq!(settings(&book), moved);

	let paid = book.data().transactions.values().find(|row| {
		row.date == day("2026-12-29")
			&& row.account.as_str() == "checking"
			&& !matches!(row.split, veritas_domain::SplitRole::Child { .. })
	});
	let paid = paid.unwrap().id.clone();
	book.delete(&paid);
	assert_eq!((settings(&book), unpaid(&book)), (before, 395));
}

/// A daily loan last paid on December 10 with its December interest added.
fn december_added() -> Book {
	let mut book = owing("2026-12-10", AccountLabel::AutoLoan, 1_200_000);
	pay(&mut book, "2026-12-10", 10_000, 0);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.method = LoanMethod::Daily365;
	});
	book.today = day("2026-12-11");
	save(&mut book, |details| {
		details.paying = not_since("2026-12-11")
	});
	run(&mut book, "2027-01-05");
	assert_eq!(added(&book), rows(&[("2026-12-31", -4_877)]));
	assert_eq!(owed(&book), 1_194_877);
	book
}

fn by_the_month(details: &mut LoanDetails) {
	details.method = LoanMethod::Monthly;
	details.payment_day = Some(19);
}

/// INT-11.1: a new method charges from its own start, so a row that begins
/// before it goes even when it runs past it.
#[test]
fn a_row_that_runs_past_a_new_start_is_taken_out() {
	let mut book = december_added();
	let before = book.data().clone();
	let change = save(&mut book, by_the_month);
	assert_eq!(change.removed.dates, [day("2026-12-31")]);
	assert_eq!(change.removed.total, cents(4_877));
	assert_eq!(starts(&book), day("2026-12-20"));
	assert_eq!((added(&book), owed(&book)), (Vec::new(), 1_190_000));
	book.undo();
	assert_eq!(book.data(), &before);
	book.bus.redo().unwrap();

	run(&mut book, "2027-01-25");
	assert_eq!(added(&book), rows(&[("2027-01-19", -6_743)]));
	assert_eq!(owed(&book), 1_196_743);
	run(&mut book, "2027-03-25");
	assert_eq!(owed(&book), 1_210_229);
}

#[test]
fn a_skipped_row_that_runs_past_a_new_start_keeps_its_days() {
	let mut book = december_added();
	let row = book
		.data()
		.interest_row(december(&book))
		.unwrap()
		.id
		.clone();
	book.delete(&row);
	let skipped = december(&book).clone();
	assert_eq!(skipped.status, PeriodStatus::Rejected);
	let change = save(&mut book, by_the_month);
	assert_eq!(change.removed.dates, []);
	assert_eq!(december(&book), &skipped);
	run(&mut book, "2027-01-25");
	assert_eq!(added(&book), rows(&[("2027-01-19", -3_915)]));
	assert_eq!(owed(&book), 1_193_915);
	run(&mut book, "2027-03-25");
	assert_eq!(owed(&book), 1_207_401);
	assert_eq!(december(&book), &skipped);
}

fn december(book: &Book) -> &veritas_domain::InterestPeriod {
	let mut periods = book.data().interest_periods.values();
	periods
		.find(|period| period.end == day("2026-12-31"))
		.unwrap()
}

#[test]
fn a_cleared_row_that_begins_before_a_new_start_refuses_it() {
	for reconciled in [false, true] {
		let mut book = december_added();
		let row = book.data().interest_row(december(&book)).unwrap().clone();
		let row = Transaction {
			cleared: !reconciled,
			reconciled,
			..row
		};
		book.act(|_, _, _| Ok(vec![Row::Transaction(row.clone())]))
			.unwrap();
		assert_eq!(
			plan(&book, by_the_month).unwrap_err().to_string(),
			"The interest added on Dec 31, 2026 is cleared, so this change can't leave it out."
		);
	}
}

/// INT-6.15: rows from the new start on are dated and figured the new way too.
#[test]
fn rows_after_a_new_start_follow_the_new_way() {
	let mut book = december_added();
	run(&mut book, "2027-02-05");
	let change = save(&mut book, by_the_month);
	assert_eq!(change.removed.dates, [day("2026-12-31")]);
	assert_eq!(
		reworked(&change.reworked),
		[moved(("2027-01-31", 6_873), ("2027-01-19", 6_743))]
	);
	assert_eq!(added(&book), rows(&[("2027-01-19", -6_743)]));
	assert_eq!(run(&mut book, "2027-02-05"), 0);
}

/// INT-11.1: a stretch's first row charges what was unpaid before it too, so
/// the day the stretch began changes nothing.
#[test]
fn the_day_a_stretch_began_does_not_change_what_a_new_method_takes_out() {
	for since in ["2026-11-03", "2026-11-10", "2026-11-11", "2026-11-15"] {
		let mut book = owing("2026-11-02", AccountLabel::AutoLoan, 1_200_000);
		pay(&mut book, "2026-11-02", 10_000, 0);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.method = LoanMethod::Daily365;
		});
		book.today = day("2026-11-15");
		save(&mut book, |details| details.paying = not_since(since));
		run(&mut book, "2026-12-05");
		assert_eq!(added(&book), rows(&[("2026-11-30", -6_429)]), "{since}");
		let change = save(&mut book, |details| {
			details.method = LoanMethod::Monthly;
			details.payment_day = Some(10);
		});
		assert_eq!(change.removed.dates, [day("2026-11-30")], "{since}");
		assert_eq!(starts(&book), day("2026-11-11"), "{since}");
		run(&mut book, "2027-01-15");
		assert_eq!(owed(&book), 1_203_486, "{since}");
	}
}

/// A stretch set to start earlier leaves interest added before the last payment
/// the person gave, which isn't worked out again.
#[test]
fn an_earlier_stretch_leaves_interest_from_before_the_last_payment() {
	let mut book = added_on("2027-01-01", AccountLabel::StudentLoan, 1_200_000);
	book.today = day("2027-01-10");
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2027-01-10");
	});
	run(&mut book, "2027-02-10");
	let january = added(&book);
	assert_eq!(january.len(), 1);
	save(&mut book, |details| {
		details.last_payment = Some(day("2027-02-10"));
		details.unpaid = Some(cents(447));
	});
	assert_eq!(starts(&book), day("2027-02-10"));
	let change = save(&mut book, |details| {
		details.paying = not_since("2027-01-05")
	});
	assert_eq!(change.removed.dates, []);
	run(&mut book, "2027-02-10");
	assert_eq!(added(&book), january);
}

/// A row that begins before the last payment the person gave isn't worked out
/// again when a stretch starts earlier.
#[test]
fn an_earlier_stretch_leaves_a_month_the_last_payment_is_inside() {
	for last in ["2027-02-10", "2027-02-28", "2027-03-10"] {
		let mut book = added_on("2027-01-01", AccountLabel::StudentLoan, 1_200_000);
		book.today = day("2027-01-10");
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.paying = not_since("2027-01-10");
		});
		run(&mut book, "2027-03-10");
		let before = added(&book);
		assert_eq!(before.len(), 2);
		save(&mut book, |details| {
			details.last_payment = Some(day(last));
			details.unpaid = Some(cents(447));
		});
		let change = save(&mut book, |details| {
			details.paying = not_since("2027-01-05")
		});
		assert_eq!(change.removed.dates, [], "{last}");
		run(&mut book, "2027-03-10");
		assert_eq!(added(&book), before, "{last}");
		assert_eq!(owed(&book), 1_211_170, "{last}");
	}
}

fn revised(book: &Book) -> Vec<(String, i64)> {
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let revised = interest.revised(&loan()).unwrap().into_iter();
	revised
		.map(|one| (one.period.end.to_string(), one.now.minor()))
		.collect()
}

/// INT-6.6: a row that begins before the last payment the person gave can't be
/// worked out again, so no other figure is offered for it, whatever changes.
#[test]
fn nothing_is_offered_for_a_row_that_begins_before_the_last_payment() {
	for last in ["2027-02-10", "2027-02-28", "2027-03-10"] {
		let mut book = added_on("2027-01-01", AccountLabel::StudentLoan, 1_200_000);
		book.today = day("2027-01-10");
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.paying = not_since("2027-01-10");
		});
		run(&mut book, "2027-03-10");
		save(&mut book, |details| {
			details.last_payment = Some(day(last));
			details.unpaid = Some(cents(447));
		});
		assert_eq!(revised(&book), [], "{last}");
		assert_eq!(owed(&book), 1_211_170, "{last}");
		let february =
			book.act(|data, today, _| interest::use_new(data, &loan(), day("2027-02-28"), today));
		assert!(february.is_err(), "{last}");

		run(&mut book, "2027-04-10");
		let march = added(&book).pop().unwrap();
		book.act(|data, today, _| {
			let entry = RateEntry {
				from: Some(day("2027-01-15")),
				rate_e8: 5_800_000,
				basis: RateBasis::Nominal,
				waives_unpaid: false,
			};
			interest::set_rate(data, &loan(), &entry, today)
		})
		.unwrap();
		let ends: Vec<_> = revised(&book).into_iter().map(|(end, _)| end).collect();
		assert_eq!(ends, [march.0], "{last}: only a month from the start on");
	}
}

/// A month still waiting when the person gives a last payment inside it keeps
/// what it came to, and is added at that.
#[test]
fn a_waiting_month_the_last_payment_is_inside_keeps_its_figure() {
	let mut book = added_on("2027-01-01", AccountLabel::StudentLoan, 1_200_000);
	book.today = day("2027-01-10");
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2027-01-10");
	});
	run(&mut book, "2027-02-10");
	run(&mut book, "2027-03-10");
	book.undo();
	let february = rows(&[("2027-02-28", -6_255)]);
	assert_eq!(waiting(&book), february);
	save(&mut book, |details| {
		details.last_payment = Some(day("2027-02-10"));
		details.unpaid = Some(cents(447));
	});
	assert_eq!(waiting(&book), february);
	book.act(|data, today, clock| {
		interest::add(data, &loan(), day("2027-02-28"), today, clock).map(|answer| answer.rows)
	})
	.unwrap();
	assert_eq!(owed(&book), 1_211_170);
	assert_eq!(revised(&book), []);
	run(&mut book, "2027-04-10");
	assert_eq!(
		added(&book).pop(),
		rows(&[("2027-03-31", -6_926)]).pop(),
		"March is a month of its own"
	);
}

/// INT-4.1a: deleting a stretch puts the start back after the payment the loan
/// was set up with, so another stretch's row that has days from before it is
/// taken out and added again from there.
#[test]
fn deleting_a_stretch_leaves_no_days_the_payment_covers_in_another() {
	assert_eq!(
		after_deleting_a_stretch(None),
		rows(&[("2027-02-15", -6_743)])
	);
	// A row the person deleted keeps its days.
	let deleted = after_deleting_a_stretch(Some("2027-02-01"));
	// 14 of the month's 31 days.
	assert_eq!(deleted, rows(&[("2027-02-15", -3_045)]));
}

fn after_deleting_a_stretch(deleted: Option<&str>) -> Vec<(String, i64)> {
	let mut book = added_on("2026-12-01", AccountLabel::AutoLoan, 1_200_000);
	book.today = day("2027-01-05");
	pay(&mut book, "2027-01-05", 10_000, 0);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.method = LoanMethod::Monthly;
		details.payment_day = Some(1);
		details.last_payment = Some(day("2027-01-05"));
	});
	book.today = day("2027-02-10");
	let stretch = |book: &mut Book, old: Option<&str>, new: Option<(&str, Option<&str>)>| {
		book.act(|data, today, _| {
			let entry = new.map(|(from, until)| SpanEntry {
				from: day(from),
				until: until.map(day),
				capitalizes_on: None,
				reason: SpanReason::NotPaying,
			});
			interest::set_span(data, &loan(), old.map(day), entry, today).map(|change| change.rows)
		})
		.unwrap();
	};
	stretch(&mut book, None, Some(("2027-01-01", Some("2027-01-08"))));
	stretch(&mut book, None, Some(("2027-01-10", None)));
	run(&mut book, "2027-02-10");
	if let Some(end) = deleted {
		let row = &book.data().interest_periods[&(loan(), day(end))];
		let row = book.data().interest_row(row).unwrap().id.clone();
		book.delete(&row);
	}
	save(&mut book, |details| details.payment_day = Some(15));
	assert_eq!(starts(&book), day("2027-01-01"));
	stretch(&mut book, Some("2027-01-01"), None);
	run(&mut book, "2027-02-20");
	assert_eq!(starts(&book), day("2027-01-16"));
	added(&book)
}

/// INT-4.1g: a row partly in the balance that runs past the last payment the
/// person gave is worked out again from that payment, so no day is in both.
#[test]
fn a_row_partly_in_the_balance_is_worked_out_again_from_the_last_payment() {
	for (is_waiting, at_once) in [(false, false), (true, false), (false, true), (true, true)] {
		let mut book = added_on("2027-01-20", AccountLabel::StudentLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.paying = not_since("2026-11-01");
		});
		run(&mut book, "2027-02-10");
		if is_waiting {
			book.undo();
		}
		save(&mut book, |details| {
			details.last_payment = Some(day("2027-01-25"));
			details.balance_includes = at_once;
		});
		if !at_once {
			save(&mut book, |details| details.balance_includes = true);
		}
		run(&mut book, "2027-02-10");
		let case = format!("waiting {is_waiting}, at once {at_once}");
		assert_eq!(added(&book), rows(&[("2027-01-31", -1_564)]), "{case}");
		assert_eq!(owed(&book), 1_201_564, "{case}");
	}
}

/// INT-4.1g: saying the balance never had the interest leaves a row that begins
/// before the last payment the person gave.
#[test]
fn a_row_the_last_payment_is_inside_stays_when_the_balance_has_no_interest() {
	let mut book = added_on("2027-01-20", AccountLabel::StudentLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2026-11-01");
		details.balance_includes = true;
	});
	run(&mut book, "2027-03-10");
	let before = added(&book);
	assert_eq!(before.len(), 2);
	save(&mut book, |details| {
		details.last_payment = Some(day("2027-01-25"));
	});
	let change = save(&mut book, |details| details.balance_includes = false);
	assert_eq!(starts(&book), day("2027-01-25"));
	assert_eq!(change.removed.dates, []);
	run(&mut book, "2027-03-10");
	assert_eq!(added(&book), before);
	assert_eq!(revised(&book), []);
}

/// A last payment and a stretch's first day saved together come to what they do
/// saved one after the other.
#[test]
fn a_last_payment_and_an_earlier_stretch_can_be_saved_together() {
	let mut book = added_on("2027-01-01", AccountLabel::StudentLoan, 1_200_000);
	book.today = day("2027-01-10");
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2027-01-10");
	});
	run(&mut book, "2027-02-10");
	let january = added(&book);
	assert_eq!(january.len(), 1);
	let change = save(&mut book, |details| {
		details.last_payment = Some(day("2027-02-10"));
		details.unpaid = Some(cents(447));
		details.paying = not_since("2027-01-05");
	});
	assert_eq!(starts(&book), day("2027-02-10"));
	assert_eq!(change.removed.dates, []);
	run(&mut book, "2027-02-10");
	assert_eq!(added(&book), january);
}

/// Going back to the real last payment and an earlier stretch in one save adds
/// each day once.
#[test]
fn a_corrected_last_payment_and_an_earlier_stretch_add_each_day_once() {
	let set_up = |paying: &str| {
		let mut book = added_on("2026-12-20", AccountLabel::StudentLoan, 1_200_000);
		book.today = day("2027-01-10");
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.last_payment = Some(day("2026-12-20"));
			details.paying = not_since(paying);
		});
		run(&mut book, "2027-02-10");
		book
	};
	let mut book = set_up("2027-01-10");
	assert_eq!(added(&book).len(), 1);
	save(&mut book, |details| {
		details.last_payment = Some(day("2027-02-10"));
		details.unpaid = Some(cents(447));
	});
	assert_eq!(starts(&book), day("2027-02-10"));
	save(&mut book, |details| {
		details.last_payment = Some(day("2026-12-20"));
		details.unpaid = None;
		details.paying = not_since("2026-12-25");
	});
	run(&mut book, "2027-02-10");
	assert_eq!(added(&book), added(&set_up("2026-12-25")));
}

/// A payment short of the interest due leaves days before it to charge, and a
/// new start takes out the row that holds them.
#[test]
fn a_short_interest_payment_does_not_hide_the_days_before_a_new_start() {
	for (method, last, day_due, start, row) in [
		(
			LoanMethod::Daily365,
			"2026-11-02",
			10,
			"2026-11-11",
			"2026-11-30",
		),
		(
			LoanMethod::Monthly,
			"2026-10-23",
			20,
			"2026-10-21",
			"2026-12-10",
		),
	] {
		let mut book = owing(last, AccountLabel::AutoLoan, 1_200_000);
		pay(&mut book, last, 10_000, 0);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.method = method;
			details.payment_day = Some(10);
		});
		book.today = day("2026-11-12");
		pay(&mut book, "2026-11-12", 100, 100);
		book.today = day("2026-11-15");
		save(&mut book, |details| {
			details.paying = not_since("2026-11-15")
		});
		run(&mut book, "2026-12-12");
		assert_eq!(added(&book).len(), 1, "{method:?}");
		let change = save(&mut book, |details| {
			details.method = LoanMethod::Monthly;
			details.payment_day = Some(day_due);
		});
		assert_eq!(starts(&book), day(start), "{method:?}");
		let was: Vec<_> = change.reworked.iter().map(|one| one.was.on).collect();
		let named = [change.removed.dates, was].concat();
		assert_eq!(named, [day(row)], "{method:?}");
	}
}

/// A month falls due whole, so its row charges days before a start inside it.
/// Charged by the day, the loan owes nothing from before that start, and going
/// back brings the month back.
#[test]
fn a_new_method_charges_from_a_start_inside_a_month() {
	let mut book = added_on("2026-12-01", AccountLabel::StudentLoan, 1_200_000);
	book.today = day("2027-01-01");
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.method = LoanMethod::Monthly;
		details.payment_day = Some(1);
		details.first_due = Some(day("2027-02-01"));
		details.paying = not_since("2027-01-01");
	});
	run(&mut book, "2027-01-02");
	let (start, month) = (starts(&book), added(&book));
	assert_eq!((start, month.len()), (day("2027-01-01"), 1));
	let change = save(&mut book, |details| details.method = LoanMethod::Daily365);
	assert_eq!(change.removed.dates, [day("2027-01-01")]);
	assert_eq!((starts(&book), added(&book)), (start, Vec::new()));
	save(&mut book, |details| details.method = LoanMethod::Monthly);
	run(&mut book, "2027-01-02");
	assert_eq!((starts(&book), added(&book)), (start, month));
}

/// INT-4.1a: a payment recorded late never moves the start past interest that
/// charged the days before it. Loan details does, and names it.
#[test]
fn a_late_payment_leaves_the_start_of_interest_already_added() {
	let mut book = owing("2026-12-16", AccountLabel::AutoLoan, 1_200_000);
	pay(&mut book, "2026-10-22", 10_000, 0);
	pay(&mut book, "2026-12-15", 10_000, 0);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.method = LoanMethod::Daily365;
	});
	set_span(&mut book, None, Some(stretch("2026-12-11", None))).unwrap();
	assert_eq!(starts(&book), day("2026-10-22"));
	run(&mut book, "2027-01-05");
	let december = added(&book);
	assert_eq!(december.len(), 1);

	for late in ["2026-11-27", "2026-12-02"] {
		pay(&mut book, late, 10_000, 0);
		assert_eq!(starts(&book), day("2026-10-22"), "{late}");
		assert_eq!(added(&book), december, "{late}");
	}
	let change = save(&mut book, by_the_month);
	assert_eq!(starts(&book), day("2026-11-20"));
	assert_eq!(
		reworked(&change.reworked),
		[moved(("2026-12-31", 15_709), ("2026-12-19", 6_743))]
	);
}

/// INT-4.1e, A later payment already has interest.
#[test]
fn interest_beside_a_later_payment_counts_only_what_is_new() {
	for (later, twice, new) in [
		(0, 5_872, 3_128),
		(100, 5_872, 3_128),
		(3_128, 5_872, 3_128),
		(5_000, 7_745, 1_255),
		(6_255, 9_000, 0),
	] {
		let mut book = owing("2027-01-01", AccountLabel::StudentLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.paying = not_since("2027-01-01");
		});
		run(&mut book, "2027-03-01");
		save(&mut book, |details| {
			details.paying = paying_from("2027-03-01")
		});
		book.today = day("2027-03-29");
		pay(&mut book, "2027-03-29", 10_000, later);
		let warned = |typed: i64| {
			let found = preview(&book, "2027-03-15", 10_000, typed).counted_twice;
			found.map(|found| {
				let theirs: Vec<_> = found
					.later
					.iter()
					.map(|paid| (paid.on, paid.interest))
					.collect();
				let expected = (later > 0).then_some((day("2027-03-29"), cents(later)));
				assert_eq!(theirs, Vec::from_iter(expected), "{later}");
				(found.amount.minor(), found.new.minor())
			})
		};
		assert_eq!(warned(9_000), Some((twice, new)), "{later}");
		assert_eq!(warned(0), None, "{later}");
		assert_eq!(
			warned(new),
			None,
			"{later}: Use leaves nothing to warn about"
		);
		if later == 6_255 {
			assert_eq!(warned(3_128), Some((3_128, 0)));
		}
	}
}

/// The plain loan terms can't show what they would take out.
#[test]
fn loan_terms_that_would_take_out_interest_are_refused() {
	let mut book = mortgage("2026-12-20", |details| {
		details.last_payment = Some(day("2026-12-02"));
		details.paying = not_since("2026-12-03");
	});
	run(&mut book, "2027-01-05");
	assert_eq!(added(&book).len(), 1);
	let terms = |payment_day| veritas_domain::LoanTerms {
		rate_e8: form(&book).details.rate_e8,
		payment: None,
		payment_day: Some(payment_day),
		lender: None,
	};
	let set = |day| loans::set_loan_terms(book.data(), &loan(), &terms(day), book.today, 1.0);
	assert!(set(1).is_ok());
	assert_eq!(
		set(5).unwrap_err().to_string(),
		interest::words::REMOVES_INTEREST
	);
}

#[test]
fn loan_terms_add_the_interest_they_make_due() {
	let mut book = mortgage("2026-12-20", |details| {
		details.last_payment = Some(day("2026-12-02"));
		details.paying = not_since("2026-12-03");
	});
	book.today = day("2027-01-05");
	let rate = |book: &Book| form(book).details.rate_e8;
	let before = rate(&book);
	let terms = veritas_domain::LoanTerms {
		rate_e8: Some(6_000_000),
		payment: None,
		payment_day: Some(1),
		lender: None,
	};
	book.act(|data, today, now| loans::set_loan_terms(data, &loan(), &terms, today, now))
		.unwrap();
	assert_eq!(rate(&book), Some(6_000_000));
	assert_eq!(added(&book), rows(&[("2027-01-01", -150_000)]));
	book.bus.undo().unwrap();
	assert_eq!((rate(&book), added(&book)), (before, Vec::new()));
}

/// An account whose interest can't be worked out is named, and stops no other.
#[test]
fn an_account_with_an_impossible_amount_is_skipped_by_itself() {
	let mut book = mortgage("2026-12-20", |details| {
		details.last_payment = Some(day("2026-12-02"));
		details.paying = not_since("2026-12-03");
	});
	let broken = AccountId::new("savings");
	book.act(|data, today, _| {
		let settings = interest::SavingsSettings {
			active: true,
			category: Some(CategoryId::new("pay")),
			posting: veritas_domain::Posting::Auto,
			rate: Some((4_000_000, veritas_domain::RateBasis::Apy)),
			..interest::savings_form(data, &AccountId::new("savings"), today)?.settings
		};
		interest::save_savings(data, &broken, &settings, today)
	})
	.unwrap();
	book.found(|data| {
		let start = data.transactions.values().next().unwrap();
		let typed_wrong = ["one", "two"].map(|id| Transaction {
			id: TransactionId::new(id),
			account: broken.clone(),
			amount: cents(i64::MAX / 2 + 1),
			..start.clone()
		});
		typed_wrong.map(Row::Transaction).into()
	});
	book.today = day("2027-01-05");
	let daily = interest::daily(book.data(), book.today, 1.0).unwrap();
	assert_eq!(daily.added, [day("2027-01-01")], "the loan's");
	assert_eq!(daily.skipped, std::slice::from_ref(&broken));
	let shown = interest::account_today(book.data(), &loan(), book.today).unwrap();
	assert!(
		shown.tracked && shown.loan.is_some(),
		"its page still opens"
	);
	assert!(interest::account_today(book.data(), &broken, book.today).is_err());
}

/// loans.md LN-3: a bill that posts itself records only the interest we
/// haven't added.
#[test]
fn a_bill_that_posts_itself_never_counts_added_interest_again() {
	let mut book = owing("2026-12-31", AccountLabel::StudentLoan, 1_209_000);
	pay(&mut book, "2026-12-31", 10_000, 1_000);
	book.today = day("2027-01-01");
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2027-01-01");
	});
	run(&mut book, "2027-03-01");
	assert_eq!(owed(&book), 1_213_404);
	save(&mut book, |details| {
		details.paying = paying_from("2027-03-01")
	});
	book.add(
		"debt",
		&Bill {
			posts_transaction: true,
			..loan_bill("2027-03-15", 10_000)
		},
	);
	book.run("2027-03-15");
	let posted = book.posted("debt", "2027-03-15").expect("it doesn't wait");
	assert_eq!(
		book.lines(&posted),
		[
			("interest".to_owned(), 3_128),
			("principal".to_owned(), 6_872)
		]
	);
	assert_eq!(owed(&book), 1_213_404 - 6_872);
}

/// A loan nobody has paid yet, with everything but how it builds left alone.
fn unpaid_mortgage(owed: i64, rate_e8: i64, (payment_day, since, today): (u8, &str, &str)) -> Book {
	let mut book = added_on(since, AccountLabel::Mortgage, owed);
	save(&mut book, |details| {
		details.rate_e8 = Some(rate_e8);
		details.payment_day = Some(payment_day);
		details.paying = not_since(since);
	});
	run(&mut book, today);
	book
}

fn clear(book: &mut Book, end: &str) {
	let period = &book.data().interest_periods[&(loan(), day(end))];
	let row = Transaction {
		cleared: true,
		..book.data().interest_row(period).unwrap().clone()
	};
	book.act(|_, _, _| Ok(vec![Row::Transaction(row.clone())]))
		.unwrap();
}

fn with_changes(book: &Book, planned: &LoanChange) -> (Vec<Row>, interest::InterestChanges) {
	let answers = (planned.stays.clone(), planned.removed.payments.clone());
	let when = (book.today, 0.0);
	interest::with_changes(book.data(), &loan(), planned.rows.clone(), answers, when).unwrap()
}

/// Saves, with what that makes due in the same step.
fn save_with_due(book: &mut Book, change: impl Fn(&mut LoanDetails)) -> LoanChange {
	let planned = plan(book, change).unwrap();
	let (rows, shown) = with_changes(book, &planned);
	assert_eq!(shown.changed, planned.reworked);
	let dates: Vec<_> = shown.removed.iter().map(|one| one.on).collect();
	assert_eq!(dates, planned.removed.dates);
	let before = owed(book);
	book.act(|_, _, _| Ok(rows.clone())).unwrap();
	assert_eq!(owed(book) - before, shown.net.minor());
	planned
}

fn daily(details: &mut LoanDetails) {
	details.method = LoanMethod::Daily365;
}

fn by_month(details: &mut LoanDetails) {
	details.method = LoanMethod::Monthly;
}

/// INT-6.15, example A.
#[test]
fn a_new_method_and_back_leaves_the_interest_as_it_was() {
	let mut book = unpaid_mortgage(30_000_000, 4_625_000, (1, "2026-12-31", "2027-01-02"));
	let month = rows(&[("2027-01-01", -115_625)]);
	assert_eq!(added(&book), month);
	save_with_due(&mut book, daily);
	assert_eq!(added(&book), rows(&[("2026-12-31", -3_801)]));
	let balance = owed(&book);
	save_with_due(&mut book, by_month);
	assert_eq!(added(&book), month);
	assert_eq!(owed(&book) - balance, 111_824);
	assert_eq!(revised(&book), []);
}

/// INT-6.15, example AA: a period goes with whichever holds more of its days.
#[test]
fn a_month_with_one_waiting_day_is_added() {
	let mut book = added_on("2027-01-01", AccountLabel::AutoLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(6_800_000);
		details.paying = not_since("2027-01-01");
	});
	assert_eq!(run(&mut book, "2027-02-10"), 1);
	assert_eq!(run(&mut book, "2027-03-10"), 1);
	book.undo();
	assert_eq!(added(&book), rows(&[("2027-01-31", -6_930)]));
	let change = save_with_due(&mut book, |details| {
		by_month(details);
		details.payment_day = Some(2);
	});
	assert_eq!(
		reworked(&change.reworked),
		vec![(
			"2027-01-31".to_owned(),
			6_930,
			"2027-02-02".to_owned(),
			6_800
		)]
	);
	assert_eq!(
		added(&book),
		rows(&[("2027-01-02", -6_800), ("2027-02-02", -6_800)])
	);
	assert_eq!(waiting(&book).len(), 1);
	assert_eq!(waiting(&book)[0].0, "2027-03-02");
}

/// INT-6.15, example C, and INT-4.2's month a cleared row holds part of.
#[test]
fn a_cleared_row_stays_and_its_month_owes_the_rest() {
	let mut book = unpaid_mortgage(30_000_000, 4_625_000, (1, "2026-12-31", "2027-01-02"));
	save_with_due(&mut book, daily);
	clear(&mut book, "2026-12-31");
	let change = save_with_due(&mut book, by_month);
	assert_eq!(
		(reworked(&change.reworked), change.removed.dates.len()),
		(vec![], 0)
	);
	assert_eq!(change.stays.len(), 1);
	assert_eq!(change.stays[0].why, interest::Fixed::Cleared);
	assert_eq!(
		added(&book),
		rows(&[("2026-12-31", -3_801), ("2027-01-01", -111_895)])
	);
}

/// INT-4.2, examples T, U and W: a new payment day or method charges the days
/// a cleared row didn't, with or without a record of which those were.
#[test]
fn a_new_payment_day_or_method_loses_no_day() {
	let small = (1_190_000, 6_800_000);
	let large = (30_000_000, 4_625_000);
	for (loan, (day_was, since, row, today), new_day, expected) in [
		(
			small,
			(10, "2026-12-05", "2027-01-10", "2027-01-25"),
			Some(20),
			("2027-01-20", -2_175),
		),
		(
			small,
			(20, "2027-01-05", "2027-01-20", "2027-02-12"),
			Some(10),
			("2027-02-10", -4_568),
		),
		(
			large,
			(1, "2026-11-15", "2027-01-01", "2027-01-31"),
			None,
			("2027-01-31", -117_842),
		),
	] {
		for says in [true, false] {
			let mut book = unpaid_mortgage(loan.0, loan.1, (day_was, since, today));
			clear(&mut book, row);
			if !says {
				book.act(|data, _, _| {
					let period = data.interest_periods[&(self::loan(), day(row))].clone();
					let silent = InterestPeriod {
						holds: None,
						took_unpaid: None,
						..period
					};
					Ok(vec![Row::InterestPeriod(InterestPeriodRow::from(silent))])
				})
				.unwrap();
			}
			book.today = day(today);
			save_with_due(&mut book, |details| match new_day {
				Some(day) => details.payment_day = Some(day),
				None => daily(details),
			});
			run(&mut book, "2027-02-19");
			let rows = added(&book);
			assert!(rows.iter().any(|found| found.0 == row), "{rows:?}");
			let next = rows.iter().find(|found| found.0 == expected.0);
			// The new day makes December 10 to 19 due too, which only a row that
			// says what it holds leaves out.
			let more = if says && new_day == Some(10) {
				-2_175
			} else {
				0
			};
			assert_eq!(
				next.map(|found| found.1),
				Some(expected.1 + more),
				"{says}: {rows:?}"
			);
		}
	}
}

/// INT-4.2, example V: a stretch's last row charged its own last day.
#[test]
fn a_longer_stretch_goes_on_after_its_cleared_last_row() {
	let mut book = unpaid_mortgage(1_190_000, 6_800_000, (20, "2026-12-21", "2027-01-05"));
	let set = |book: &mut Book, until: Option<&str>| {
		set_span(book, Some("2026-12-21"), Some(stretch("2026-12-21", until))).unwrap();
	};
	set(&mut book, Some("2027-01-10"));
	run(&mut book, "2027-01-12");
	assert_eq!(added(&book), rows(&[("2027-01-10", -4_785)]));
	clear(&mut book, "2027-01-10");
	set(&mut book, None);
	run(&mut book, "2027-01-21");
	assert_eq!(
		added(&book),
		rows(&[("2027-01-10", -4_785), ("2027-01-20", -1_958)])
	);
}

/// INT-4.1a, examples X, Y and Z: a stretch around a last payment that wasn't
/// in the register moves the start when that payment is recorded with no
/// interest in it.
#[test]
fn the_payment_a_loan_was_set_up_with_moves_its_start_when_it_is_recorded() {
	let set_up = |since: &str| {
		let mut book = added_on("2027-01-01", AccountLabel::Mortgage, 24_000_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(5_125_000);
			details.payment_day = Some(1);
			details.last_payment = Some(day("2026-12-31"));
			details.paying = not_since(since);
		});
		book
	};
	let settings = |book: &Book| book.data().account_interest[&loan()].clone();
	let start = |book: &Book| {
		let settings = settings(book);
		(
			settings.accrue_from,
			settings.last_paid,
			settings.set_up_paid,
		)
	};
	let there_and_back = |book: &mut Book| {
		save_with_due(book, daily);
		save_with_due(book, by_month);
	};
	let paid = Some(day("2026-12-31"));
	let before = (day("2026-12-02"), paid, None);

	for (since, months) in [
		("2026-12-31", rows(&[])),
		("2026-11-15", rows(&[("2026-12-01", -102_500)])),
	] {
		let mut book = set_up(since);
		assert_eq!(start(&book), before);
		assert_eq!(added(&book), []);
		pay(&mut book, "2026-12-31", 5_000, 0);
		assert_eq!(start(&book), (day(since), None, paid), "at once");
		assert_eq!(added(&book), months);
		let was = settings(&book);
		there_and_back(&mut book);
		assert_eq!((settings(&book), added(&book)), (was, months));
		run(&mut book, "2027-01-02");
		let january = added(&book).pop().unwrap();
		assert_eq!(january.0, "2027-01-01");
	}

	let mut book = set_up("2026-11-15");
	pay(&mut book, "2026-12-31", 5_000, 1_000);
	assert_eq!((start(&book), added(&book)), (before, vec![]));
	there_and_back(&mut book);
	assert_eq!(start(&book), before);
}

/// INT-11.1: the remembered set-up payment moves nothing once it has interest
/// in it.
#[test]
fn a_remembered_payment_with_interest_in_it_never_moves_the_start() {
	let mut book = owing("2027-01-07", AccountLabel::AutoLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.payment_day = Some(31);
		details.last_payment = Some(day("2026-12-31"));
		details.paying = not_since("2026-12-31");
	});
	pay(&mut book, "2026-12-31", 5_000, 0);
	let monthly = |details: &mut LoanDetails| {
		by_month(details);
		details.payment_day = Some(1);
	};
	let start = |book: &Book| {
		let settings = &book.data().account_interest[&loan()];
		(settings.accrue_from, settings.last_paid)
	};
	let was = (day("2026-12-31"), Some(day("2026-12-31")));
	assert_eq!(start(&book), was);
	save_with_due(&mut book, monthly);
	assert_eq!(start(&book), (day("2026-12-31"), None));
	save_with_due(&mut book, |details| {
		daily(details);
		details.payment_day = Some(31);
	});
	assert_eq!(start(&book), was);
	let remembered = |book: &Book| book.data().account_interest[&loan()].set_up_paid;
	assert_eq!(remembered(&book), was.1);

	let old = book.data().transactions.values();
	let old = old.filter(|row| row.account == loan() && row.date == day("2026-12-31"));
	let old = old.map(|row| (row.amount.minor(), row.id.clone()));
	let (_, old) = old.max().unwrap();
	book.act(|data, _, _| transactions::delete(data, &old))
		.unwrap();
	pay(&mut book, "2026-12-31", 5_000, 1_000);
	assert_eq!(start(&book), was);
	save_with_due(&mut book, monthly);
	assert_eq!(start(&book), (day("2026-12-02"), was.1));
}

/// INT-4.1a: a last payment with interest in it may have covered the days
/// before it, so saying later that the balance has none of the interest leaves
/// the start where saying it first does.
#[test]
fn a_last_payment_with_interest_in_it_never_moves_the_start() {
	let set_up = |includes: bool, interest: i64| {
		let mut book = added_on("2027-01-01", AccountLabel::Mortgage, 24_000_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(5_125_000);
			details.payment_day = Some(1);
			details.last_payment = Some(day("2026-12-31"));
			details.paying = not_since("2026-11-15");
			details.balance_includes = includes;
		});
		pay(&mut book, "2026-12-31", 5_000, interest);
		save_with_due(&mut book, |details| details.balance_includes = false);
		let start = book.data().account_interest[&loan()].accrue_from;
		(start, added(&book))
	};
	for includes in [false, true] {
		let whole = rows(&[("2026-12-01", -102_500)]);
		assert_eq!(set_up(includes, 0), (day("2026-11-15"), whole));
		assert_eq!(set_up(includes, 1_000), (day("2026-12-02"), vec![]));
	}
}

/// 1200000 at 6.8% nobody pays from November 1, opened on `today`.
fn unpaid_since_november(today: &str) -> Book {
	let mut book = owing("2026-11-01", AccountLabel::AutoLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2026-11-01");
	});
	run(&mut book, today);
	book
}

fn says_unpaid(book: &mut Book, amount: i64) {
	save_with_due(book, |details| details.unpaid = Some(cents(amount)));
}

fn in_balance(book: &Book) -> i64 {
	form(book).in_balance.interest.minor()
}

/// INT-11.1, examples E and F: a typed unpaid figure has the interest already
/// added in it, so only the rest is owed again.
#[test]
fn a_typed_unpaid_figure_adds_only_what_the_balance_lacks() {
	let paid = |typed: Option<i64>| {
		let mut book = unpaid_since_november("2027-01-10");
		let ended = stretch("2026-11-01", Some("2027-01-09"));
		set_span(&mut book, Some("2026-11-01"), Some(ended)).unwrap();
		run(&mut book, "2027-01-10");
		let on = [
			("2026-11-30", -6_707),
			("2026-12-31", -6_930),
			("2027-01-09", -2_012),
		];
		assert_eq!(added(&book), rows(&on));
		pay(&mut book, "2027-01-10", 10_000, 0);
		assert_eq!(in_balance(&book), 5_649);
		assert_eq!(form(&book).details.unpaid, Some(cents(5_649)));
		if let Some(typed) = typed {
			says_unpaid(&mut book, typed);
			assert_eq!(in_balance(&book), 5_649);
			assert_eq!(form(&book).details.unpaid, Some(cents(typed.max(5_649))));
		}
		assert_eq!(added(&book), rows(&on));
		book.today = day("2027-02-10");
		book
	};
	for (typed, february) in [
		(None, 6_930),
		(Some(5_649), 6_930),
		(Some(6_000), 7_281),
		(Some(9_000), 10_281),
		(Some(5_000), 6_930),
	] {
		assert_eq!(unpaid(&paid(typed)), february, "{typed:?}");
	}
	let mut late = paid(Some(6_000));
	pay(&mut late, "2026-12-15", 2_000, 0);
	assert_eq!(in_balance(&late), 3_649);
	assert_eq!(form(&late).details.unpaid, Some(cents(6_000)));
	assert_eq!(unpaid(&late), 9_281);
}

/// INT-11.1, examples G and H: a row across the payment has only its days
/// before it in the figure, and takes none of the rest.
#[test]
fn a_typed_unpaid_figure_passes_over_the_row_it_falls_in() {
	for (skipped, already, january) in [(false, 5_060, 7_370), (true, 1_707, 10_723)] {
		let mut book = unpaid_since_november("2027-01-05");
		pay(&mut book, "2026-12-16", 5_000, 0);
		if skipped {
			let december = &book.data().interest_periods[&(loan(), day("2026-12-31"))];
			let row = Transaction {
				tombstone: true,
				..book.data().interest_row(december).unwrap().clone()
			};
			book.act(|_, _, _| Ok(vec![Row::Transaction(row.clone())]))
				.unwrap();
		}
		assert_eq!(in_balance(&book), already);
		says_unpaid(&mut book, 5_500);
		run(&mut book, "2027-02-01");
		let mut expected = vec![("2026-11-30", -6_707)];
		expected.extend((!skipped).then_some(("2026-12-31", -6_930)));
		expected.push(("2027-01-31", -january));
		assert_eq!(added(&book), rows(&expected));
	}
}

/// INT-11.1, example I.
#[test]
fn a_typed_unpaid_figure_goes_to_a_months_next_row() {
	let since = (1, "2027-01-02", "2027-03-11");
	let mut book = unpaid_mortgage(30_000_000, 4_625_000, since);
	let mut expected = vec![("2027-02-01", -115_625), ("2027-03-01", -115_625)];
	assert_eq!(added(&book), rows(&expected));
	pay(&mut book, "2027-03-10", 200_000, 0);
	assert_eq!(in_balance(&book), 31_250);
	says_unpaid(&mut book, 40_000);
	run(&mut book, "2027-04-02");
	expected.push(("2027-04-01", -124_375));
	assert_eq!(added(&book), rows(&expected));
}

/// INT-11.1: what the form showed was about the last payment it opened with.
/// Another date for it owes nothing the balance has again.
#[test]
fn a_new_last_payment_owes_nothing_in_the_balance_again() {
	let mut book = unpaid_since_november("2027-01-05");
	assert_eq!(in_balance(&book), 0);
	save_with_due(&mut book, |details| {
		details.last_payment = Some(day("2027-01-04"));
	});
	assert_eq!(in_balance(&book), 6_707 + 6_930);
	save_with_due(&mut book, |details| {
		details.last_payment = Some(day("2026-12-01"));
	});
	assert_eq!(in_balance(&book), 6_707);
	assert_eq!(form(&book).details.unpaid, Some(cents(6_707)));
}

/// INT-11.1: a row across a last payment has its days before it in the figure
/// whether or not that payment is in the register, and takes none of the rest.
#[test]
fn a_row_across_a_last_payment_counts_when_the_payment_isnt_recorded() {
	const ADDED: i64 = 6_707 + 3_353;
	for recorded in [false, true] {
		let after = |typed: Option<i64>| {
			let mut book = unpaid_since_november("2027-01-05");
			if recorded {
				pay(&mut book, "2026-12-16", 1, 0);
			}
			save_with_due(&mut book, |details| {
				details.last_payment = Some(day("2026-12-16"));
			});
			let paid = i64::from(recorded);
			assert_eq!(in_balance(&book), ADDED - paid, "recorded: {recorded}");
			assert_eq!(form(&book).details.unpaid, Some(cents(ADDED - paid)));
			if let Some(typed) = typed {
				says_unpaid(&mut book, typed - paid);
				assert_eq!(in_balance(&book), ADDED - paid, "{typed}");
			}
			run(&mut book, "2027-02-01");
			added(&book)
		};
		for (typed, january) in [
			(None, 6_930),
			(Some(ADDED), 6_930),
			(Some(ADDED - 60), 6_930),
			(Some(ADDED + 1_940), 8_870),
		] {
			let on = [
				("2026-11-30", -6_707),
				("2026-12-31", -6_930),
				("2027-01-31", -january),
			];
			assert_eq!(after(typed), rows(&on), "{typed:?} recorded: {recorded}");
		}
	}
}

/// INT-11.1: what a typed unpaid figure adds is taken once, by the first month
/// after the payment, whatever becomes of that month's row.
#[test]
fn a_typed_unpaid_figure_is_taken_once() {
	type Answer = fn(&mut Book);
	let deletes: Answer = |book| {
		let january = &book.data().interest_periods[&(loan(), day("2027-01-31"))];
		let row = january.transaction.clone().unwrap();
		book.act(|data, _, _| transactions::delete(data, &row))
			.unwrap();
	};
	let answers: [(&str, Answer, Option<i64>); 4] = [
		("left", |_| (), Some(7_870)),
		("cleared", |book| clear(book, "2027-01-31"), Some(7_870)),
		(
			"retyped",
			|book| retype(book, "2027-01-31", 7_500),
			Some(7_500),
		),
		("deleted", deletes, None),
	];
	for recorded in [true, false] {
		for (answer, act, january) in answers {
			let mut book = unpaid_since_november("2027-01-05");
			if recorded {
				pay(&mut book, "2026-12-16", 2_000, 0);
			}
			save_with_due(&mut book, |details| {
				details.last_payment = Some(day("2026-12-16"));
			});
			says_unpaid(&mut book, if recorded { 9_000 } else { 11_000 });
			run(&mut book, "2027-02-01");
			assert_eq!(added(&book).pop(), rows(&[("2027-01-31", -7_870)]).pop());
			act(&mut book);
			run(&mut book, "2027-03-02");
			let mut expected = vec![("2026-11-30", -6_707), ("2026-12-31", -6_930)];
			expected.extend(january.map(|figure| ("2027-01-31", -figure)));
			expected.push(("2027-02-28", -6_260));
			assert_eq!(
				added(&book),
				rows(&expected),
				"{answer}, recorded: {recorded}"
			);
		}
	}
}

/// INT-11.1: a row that stays, or one skipped or deleted, has only what it
/// took. The rest goes to the next one we work out.
#[test]
fn what_is_typed_after_a_row_stays_goes_to_the_next_one() {
	type Answer = fn(&mut Book);
	let january = |book: &Book| book.data().interest_periods[&(loan(), day("2027-01-31"))].clone();
	let answers: [(&str, Answer); 4] = [
		("cleared", |book| clear(book, "2027-01-31")),
		("retyped", |book| retype(book, "2027-01-31", 7_500)),
		("deleted", |book| {
			let january = &book.data().interest_periods[&(loan(), day("2027-01-31"))];
			let row = january.transaction.clone().unwrap();
			book.act(|data, _, _| transactions::delete(data, &row))
				.unwrap();
		}),
		("moved", |book| {
			let january = &book.data().interest_periods[&(loan(), day("2027-01-31"))];
			let row = january.transaction.clone().unwrap();
			book.act(|data, _, clock| {
				let mut draft = transactions::draft_of(data, &row)?;
				draft.account = AccountId::new("checking");
				transactions::edit(data, &row, &draft, None, clock)
			})
			.unwrap();
		}),
	];
	let paid = || {
		let mut book = unpaid_since_november("2027-01-05");
		pay(&mut book, "2026-12-16", 2_000, 0);
		save_with_due(&mut book, |details| {
			details.last_payment = Some(day("2026-12-16"));
		});
		book
	};
	let february = |book: &mut Book| {
		run(book, "2027-03-02");
		added(book).pop()
	};
	let is = |amount: i64| Some(("2027-02-28".to_owned(), -amount));
	for (answer, act) in answers {
		let mut first = paid();
		says_unpaid(&mut first, 9_000);
		run(&mut first, "2027-02-01");
		act(&mut first);
		assert_eq!(january(&first).took_unpaid, Some(cents(940)), "{answer}");
		assert_eq!(form(&first).details.unpaid, Some(cents(9_000)));
		let mut corrected = Book::with("2027-02-01", |data| *data = first.data().clone());
		assert_eq!(february(&mut first), is(6_260), "{answer}");
		says_unpaid(&mut corrected, 9_500);
		assert_eq!(february(&mut corrected), is(6_760), "{answer}");

		let mut then = paid();
		run(&mut then, "2027-02-01");
		act(&mut then);
		says_unpaid(&mut then, 9_000);
		assert_eq!(january(&then).took_unpaid, None, "{answer}");
		assert_eq!(february(&mut then), is(7_200), "{answer}");
	}

	let mut waiting = paid();
	says_unpaid(&mut waiting, 9_000);
	// Reconciled past January's end, so it asks before it adds it.
	let mut account = waiting.data().accounts[&loan()].clone();
	let noon = day("2027-01-31").naive().and_hms_opt(12, 0, 0).unwrap();
	account.last_reconciled = Some(noon.and_utc().timestamp_millis().to_string());
	waiting
		.act(|_, _, _| Ok(vec![Row::Account(account.clone())]))
		.unwrap();
	run(&mut waiting, "2027-02-01");
	waiting
		.act(|data, today, _| interest::skip(data, &loan(), day("2027-01-31"), today))
		.unwrap();
	assert_eq!(january(&waiting).took_unpaid, Some(cents(940)));
	run(&mut waiting, "2027-03-02");
	waiting
		.act(|data, today, clock| interest::add_all(data, None, today, clock).map(|all| all.rows))
		.unwrap();
	assert_eq!(added(&waiting).pop(), is(6_260));
}

/// INT-11.1: what a row took of a typed figure is for no days, so a payment
/// inside the row leaves all of it and only the rest is shared.
#[test]
fn what_a_row_took_isnt_shared_by_its_days() {
	let paid = |january: fn(&mut Book), more: i64| {
		let mut book = unpaid_since_november("2027-01-05");
		pay(&mut book, "2026-12-16", 2_000, 0);
		save_with_due(&mut book, |details| {
			details.last_payment = Some(day("2026-12-16"));
		});
		says_unpaid(&mut book, 9_000);
		run(&mut book, "2027-02-01");
		january(&mut book);
		pay(&mut book, "2027-01-15", 2_000, 0);
		let left = form(&book).details.unpaid.unwrap().minor();
		assert_eq!(left, in_balance(&book));
		if more > 0 {
			says_unpaid(&mut book, left + more);
		}
		run(&mut book, "2027-03-02");
		(left, added(&book).split_off(2))
	};
	let cleared: fn(&mut Book) = |book| clear(book, "2027-01-31");
	let two =
		|january: i64, february: i64| rows(&[("2027-01-31", -january), ("2027-02-28", -february)]);
	assert_eq!(paid(cleared, 0), (13_707, two(7_870, 6_260)));
	assert_eq!(paid(cleared, 100), (13_707, two(7_870, 6_360)));
	assert_eq!(paid(|_| (), 0), (13_707, two(7_870, 6_260)));
	// January hands back what it took, and February takes it.
	assert_eq!(paid(|_| (), 100), (13_707, two(6_930, 7_300)));
	// A figure of their own can be less than what it took.
	let less: fn(&mut Book) = |book| retype(book, "2027-01-31", 500);
	assert_eq!(paid(less, 0), (10_137, two(500, 6_260)));
}

/// INT-11.1: once a row that stays has what was typed for an earlier payment,
/// a later payment left only the days since that row.
#[test]
fn what_a_row_took_isnt_left_unpaid_by_a_later_payment() {
	let paid = |cleared: bool, more: i64| {
		let mut book = unpaid_since_november("2027-01-05");
		pay(&mut book, "2026-12-16", 2_000, 0);
		save_with_due(&mut book, |details| {
			details.last_payment = Some(day("2026-12-16"));
		});
		says_unpaid(&mut book, 9_000);
		run(&mut book, "2027-02-01");
		if cleared {
			clear(&mut book, "2027-01-31");
		} else {
			retype(&mut book, "2027-01-31", 7_500);
		}
		run(&mut book, "2027-02-10");
		pay(&mut book, "2027-02-10", 2_000, 0);
		let left = form(&book).details.unpaid.unwrap().minor();
		assert_eq!(left - in_balance(&book), 2_012, "cleared: {cleared}");
		if more > 0 {
			says_unpaid(&mut book, left + more);
			assert_eq!(form(&book).details.unpaid, Some(cents(left + more)));
		}
		run(&mut book, "2027-04-01");
		added(&book).split_off(3)
	};
	for (cleared, more) in [(true, 0), (true, 100), (false, 0), (false, 100)] {
		let on = [("2027-02-28", -6_260), ("2027-03-31", -6_930 - more)];
		assert_eq!(paid(cleared, more), rows(&on), "cleared: {cleared}");
	}
}

/// INT-11.1: what a row that stays took of the typed figure isn't added again
/// under a later setup.
#[test]
fn what_a_row_took_of_a_typed_figure_isnt_added_again_under_a_new_setup() {
	let answered = |deleted: bool, recorded: bool| {
		let mut book = unpaid_since_november("2027-01-05");
		if recorded {
			pay(&mut book, "2026-12-16", 2_000, 0);
		}
		save_with_due(&mut book, |details| {
			details.last_payment = Some(day("2026-12-16"));
		});
		says_unpaid(&mut book, if recorded { 9_000 } else { 11_000 });
		run(&mut book, "2027-02-01");
		retype(&mut book, "2027-01-31", 7_500);
		if deleted {
			let january = &book.data().interest_periods[&(loan(), day("2027-01-31"))];
			let row = january.transaction.clone().unwrap();
			book.act(|data, _, _| transactions::delete(data, &row))
				.unwrap();
		}
		run(&mut book, "2027-02-20");
		book
	};
	for deleted in [false, true] {
		for (due, december) in [(1, 6_800), (10, 4_826), (31, 10_060)] {
			let mut book = answered(deleted, true);
			save_with_due(&mut book, |details| {
				by_month(details);
				details.payment_day = Some(due);
			});
			let on = |date: &str| added(&book).into_iter().find(|(on, _)| on == date);
			let is = |date: &str, amount: i64| Some((date.to_owned(), -amount));
			assert_eq!(on("2026-12-31"), is("2026-12-31", december), "due {due}");
			let january = is("2027-01-31", 7_500).filter(|_| !deleted);
			assert_eq!(on("2027-01-31"), january);
			run(&mut book, "2027-04-12");
			let mut later = added(&book)
				.into_iter()
				.filter(|(on, _)| on.as_str() > "2027-01-31");
			assert!(later.all(|(_, amount)| amount >= -6_800), "due {due}");
		}
	}

	// December's row is from before the day interest counts from, so it's cut
	// and never worked out again.
	let cut = || {
		let mut book = answered(false, false);
		let first = book.data().spans_of(&loan()).next().unwrap().from;
		let first = first.to_string();
		set_span(&mut book, Some(&first), Some(stretch("2026-12-11", None))).unwrap();
		assert_eq!(starts(&book), day("2026-12-16"));
		assert_eq!(added(&book)[0], rows(&[("2026-12-31", -4_695)])[0]);
		book
	};
	let mut later = cut();
	set_span(
		&mut later,
		Some("2026-12-11"),
		Some(stretch("2026-12-14", None)),
	)
	.unwrap();
	assert_eq!(added(&later)[0], rows(&[("2026-12-31", -4_024)])[0]);
	let mut monthly = cut();
	save_with_due(&mut monthly, |details| {
		by_month(details);
		details.payment_day = Some(10);
	});
	assert_eq!(added(&monthly)[0], rows(&[("2026-12-31", -4_695)])[0]);
}

/// INT-4.1a and INT-4.1g, examples K, L and M: a row from before the day
/// interest counts from is cut to the days still added.
#[test]
fn a_row_partly_from_before_the_start_is_cut_to_its_days() {
	let december = || {
		let mut book = unpaid_since_november("2027-01-05");
		save_with_due(&mut book, |details| {
			details.last_payment = Some(day("2026-12-16"));
		});
		assert_eq!(starts(&book), day("2026-12-16"));
		book
	};
	let on = |book: &Book| added(book).pop().unwrap();
	let is = |date: &str, amount: i64| (date.to_owned(), -amount);
	let from = |book: &Book| {
		book.data()
			.spans_of(&loan())
			.next()
			.unwrap()
			.from
			.to_string()
	};

	let mut later = december();
	assert_eq!(on(&later), is("2026-12-31", 6_930));
	let first = from(&later);
	set_span(&mut later, Some(&first), Some(stretch("2026-12-11", None))).unwrap();
	assert_eq!(added(&later), rows(&[("2026-12-31", -4_695)]));

	let mut shorter = december();
	let ended = stretch(&first, Some("2026-12-10"));
	set_span(&mut shorter, Some(&first), Some(ended)).unwrap();
	assert_eq!(on(&shorter), is("2026-12-10", 2_235));

	let mut own = december();
	let row = &own.data().interest_periods[&(loan(), day("2026-12-31"))];
	let row = Transaction {
		amount: cents(-7_000),
		..own.data().interest_row(row).unwrap().clone()
	};
	own.act(|_, _, _| Ok(vec![Row::Transaction(row.clone())]))
		.unwrap();
	set_span(&mut own, Some(&first), Some(stretch("2026-12-11", None))).unwrap();
	assert_eq!(on(&own), is("2026-12-31", 7_000));

	let mut cleared = december();
	clear(&mut cleared, "2026-12-31");
	let moved = set_span(
		&mut cleared,
		Some(&first),
		Some(stretch("2026-12-11", None)),
	);
	assert!(moved.is_err());
	let ended = stretch(&first, Some("2026-12-10"));
	assert!(set_span(&mut cleared, Some(&first), Some(ended)).is_err());

	let mut included = added_on("2026-12-10", AccountLabel::AutoLoan, 1_200_000);
	save(&mut included, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2026-12-01");
	});
	run(&mut included, "2027-01-05");
	save_with_due(&mut included, |details| {
		details.last_payment = Some(day("2027-01-03"));
	});
	assert_eq!(added(&included), rows(&[("2026-12-31", -6_930)]));
	save_with_due(&mut included, |details| details.balance_includes = true);
	assert_eq!(added(&included), rows(&[("2026-12-31", -4_695)]));
}

/// INT-6.15: a row around the days of one the person changed goes when a
/// stretch no longer has its date, though that one's days are charged again.
#[test]
fn a_row_around_a_changed_one_goes_with_its_stretch() {
	let unpaid = || {
		let mut book = added_on("2027-01-28", AccountLabel::Mortgage, 24_000_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(5_125_000);
			details.payment_day = Some(1);
			details.last_payment = Some(day("2027-01-01"));
			details.paying = not_since("2027-01-28");
		});
		run(&mut book, "2027-04-11");
		book
	};
	let ended = stretch("2027-02-28", Some("2027-03-01"));
	let mut book = unpaid();
	retype(&mut book, "2027-03-01", 1);
	let shorter = stretch("2027-03-01", None);
	set_span(&mut book, Some("2027-01-28"), Some(shorter)).unwrap();
	let around = rows(&[("2027-03-01", -1), ("2027-04-01", -205_000)]);
	assert_eq!(added(&book), around);
	set_span(&mut book, Some("2027-03-01"), Some(ended)).unwrap();
	assert_eq!(added(&book), rows(&[("2027-03-01", -205_000)]));
	let mut first = unpaid();
	set_span(&mut first, Some("2027-01-28"), Some(ended)).unwrap();
	assert_eq!(added(&book), added(&first));
}

fn took(book: &Book) -> Vec<Option<i64>> {
	let periods = book.data().interest_periods.values();
	periods
		.map(|period| period.took_unpaid.map(|took| took.minor()))
		.collect()
}

/// 1200000 at 6.8% nobody pays from `since`, with one payment before that is
/// known, when there is one.
fn unpaid_from(since: &str, monthly: bool, paid: &[(&str, i64)]) -> Book {
	let mut book = owing("2027-01-02", AccountLabel::AutoLoan, 1_200_000);
	for (on, amount) in paid {
		pay(&mut book, on, *amount, 0);
	}
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since(since);
		if monthly {
			by_month(details);
			details.payment_day = Some(1);
		}
	});
	run(&mut book, "2027-01-02");
	book
}

/// INT-11.1: a payment can't cover what was unpaid just after it, so a daily
/// loan's row dated that day takes none of it.
#[test]
fn a_figure_about_the_day_interest_starts_goes_to_the_next_row() {
	let last = "2026-12-31";
	for paid in [&[(last, 5_000)][..], &[(last, 3_000), (last, 2_000)], &[]] {
		let recorded = !paid.is_empty();
		let mut book = unpaid_from(last, false, paid);
		if !recorded {
			save_with_due(&mut book, |details| details.last_payment = Some(day(last)));
		}
		assert_eq!(form(&book).details.unpaid, None);
		says_unpaid(&mut book, 1_241);
		run(&mut book, "2027-02-01");
		let (december, january) = if recorded { (223, 8_144) } else { (224, 8_171) };
		let on = rows(&[(last, -december), ("2027-01-31", -january)]);
		assert_eq!(added(&book), on, "{paid:?}");
		assert_eq!(took(&book), [None, Some(1_241)]);
		assert_eq!(form(&book).details.unpaid, Some(cents(1_241)));
		assert_eq!(in_balance(&book), 0);
	}
}

/// INT-11.1: a loan never paid has its figure in its first row, even dated the
/// day its interest starts, and only there.
#[test]
fn a_loan_never_paid_has_its_figure_in_its_first_row_once() {
	for cleared in [false, true] {
		let mut book = unpaid_from("2026-12-31", false, &[]);
		says_unpaid(&mut book, 1_241);
		if cleared {
			clear(&mut book, "2026-12-31");
		}
		run(&mut book, "2027-02-01");
		let on = [("2026-12-31", -1_465), ("2027-01-31", -6_930)];
		assert_eq!(added(&book), rows(&on), "cleared: {cleared}");
		save_with_due(&mut book, |details| {
			details.last_payment = Some(day("2027-01-10"));
		});
		assert_eq!(form(&book).details.unpaid, Some(cents(3_477)));
		assert_eq!(in_balance(&book), 3_477);
		run(&mut book, "2027-03-01");
		assert_eq!(added(&book).pop(), rows(&[("2027-02-28", -6_260)]).pop());
	}
}

/// INT-4.1a: the interest in a payment covers days not in a row yet, so a loan
/// paid off while it isn't being paid owes nothing after.
#[test]
fn a_loan_paid_off_inside_a_stretch_adds_nothing_after() {
	let mut book = unpaid_since_november("2026-12-20");
	assert_eq!(added(&book), rows(&[("2026-11-30", -6_707)]));
	let (balance, days) = (owed(&book), unpaid(&book));
	assert_eq!((balance, days), (1_206_707, 4_248));
	pay(&mut book, "2026-12-20", balance + days, days);
	assert_eq!((owed(&book), unpaid(&book)), (0, 0));
	run(&mut book, "2027-02-01");
	assert_eq!((owed(&book), added(&book).len()), (0, 1));
}

/// 1200000 at 6.8% daily, not paid since November 1, with November added and
/// 2000 of principal paid on December 16.
fn partly_paid(today: &str) -> Book {
	let mut book = unpaid_since_november("2026-12-16");
	pay(&mut book, "2026-12-16", 2_000, 0);
	run(&mut book, today);
	assert_eq!(
		owed(&book),
		1_204_707 + added(&book).iter().skip(1).map(|row| -row.1).sum::<i64>()
	);
	book
}

/// Unpaid interest as Loan details shows it.
fn says(book: &Book) -> i64 {
	form(book).details.unpaid.unwrap_or(Money::ZERO).minor()
}

/// The loan's side of the transfer made on a day.
fn transferred(book: &Book, date: &str) -> TransactionId {
	let rows = book.data().transactions.values();
	let mut on = rows.filter(|row| row.account == loan() && row.date == day(date));
	on.find(|row| row.transfer.is_some()).unwrap().id.clone()
}

fn drop_payment(book: &mut Book, date: &str) {
	let into = transferred(book, date);
	book.act(|data, _, _| veritas_session::transactions::delete(data, &into))
		.unwrap();
}

fn borrow(book: &mut Book, date: &str, amount: i64) {
	let opened = book.data().transactions.values();
	let opened = opened.filter(|row| row.account == loan() && row.amount.is_negative());
	let row = Transaction {
		id: TransactionId::new("borrowed"),
		date: day(date),
		amount: cents(-amount),
		transfer: None,
		starting_balance: false,
		..opened.min_by_key(|row| row.date).unwrap().clone()
	};
	book.act(|_, _, _| Ok(vec![Row::Transaction(row.clone())]))
		.unwrap();
}

/// Interest typed on a payment, what of it was counted twice and what to use
/// instead.
fn twice(book: &Book, date: &str, principal: i64, interest: i64) -> Option<(i64, i64)> {
	let found = preview(book, date, principal + interest, interest).counted_twice?;
	Some((found.amount.minor(), found.new.minor()))
}

/// INT-4.1h: interest paid inside a stretch comes off the row its days are in.
#[test]
fn interest_paid_inside_a_stretch_is_not_added_too() {
	let whole = 1_204_707;
	for (principal, interest, warned, december, balance, shown) in [
		(whole, 4_248, None, None, 0, 0),
		(whole, 4_247, None, None, 0, 0),
		(0, 1_000, None, Some(5_930), 1_210_637, 7_955),
		(
			0,
			6_000,
			Some((1_752, 4_248)),
			Some(2_683),
			1_207_390,
			4_707,
		),
		(1_752, 4_248, None, Some(2_683), 1_205_638, 2_955),
	] {
		let case = format!("{principal} and {interest}");
		let mut book = partly_paid("2026-12-20");
		assert_eq!(
			twice(&book, "2026-12-20", principal, interest),
			warned,
			"{case}"
		);
		pay(&mut book, "2026-12-20", principal + interest, interest);
		assert_eq!(says(&book), shown, "{case}");
		run(&mut book, "2027-01-01");
		let mut expected = vec![("2026-11-30".to_owned(), -6_707)];
		expected.extend(december.map(|amount| ("2026-12-31".to_owned(), -amount)));
		assert_eq!(added(&book), expected, "{case}");
		assert_eq!(owed(&book), balance, "{case}");
		assert_eq!(says(&book), shown, "{case}");
	}
}

/// INT-4.1h: each payment pays what built since the one before it.
#[test]
fn each_payment_inside_a_stretch_pays_what_built_since_the_last() {
	let mut book = partly_paid("2026-12-20");
	pay(&mut book, "2026-12-10", 6_000, 6_000);
	assert_eq!(twice(&book, "2026-12-20", 0, 1_000), None);
	pay(&mut book, "2026-12-20", 1_000, 1_000);
	run(&mut book, "2027-01-01");
	assert_eq!(added(&book)[1..], rows(&[("2026-12-31", -3_918)]));
}

/// INT-4.1h: a payment entered after the row its days are in is offered the row
/// without them, and one of nothing goes but isn't deleted for good.
#[test]
fn a_payoff_entered_late_takes_its_row_out() {
	let mut book = partly_paid("2027-01-05");
	pay(&mut book, "2026-12-20", 1_204_707 + 4_248, 4_248);
	assert_eq!(offers(&book), [("2026-12-31".to_owned(), 0)]);
	uses(&mut book, "2026-12-31");
	assert_eq!((owed(&book), added(&book).len()), (0, 1));
	assert_eq!(run(&mut book, "2027-01-06"), 0);
	drop_payment(&mut book, "2026-12-20");
	assert_eq!(run(&mut book, "2027-01-07"), 1);
	assert_eq!(added(&book)[1..], rows(&[("2026-12-31", -6_930)]));
}

/// What the entries that wait may have had paid, by their dates.
fn may_be_paid(book: &Book) -> Vec<(String, i64, Option<i64>)> {
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let waiting = interest.waiting(&loan()).unwrap().into_iter();
	waiting
		.map(|entry| {
			let paid = entry.may_be_paid.map(Money::minor);
			(entry.end.to_string(), -entry.amount.minor(), paid)
		})
		.collect()
}

/// INT-4.1h: an entry that waits keeps its figure beside a payment, which says
/// how much of it that may have paid, and a payoff drops it.
#[test]
fn a_payment_after_an_entry_that_waits_says_what_it_may_have_paid() {
	let november = "2026-11-30".to_owned();
	for (date, principal, interest, paid, december) in [
		("2026-12-20", 0, 1_000, Some(None), Some(5_930)),
		("2026-12-20", 1_200_000, 10_955, None, None),
		("2026-12-20", 0, 6_707, Some(Some(2_459)), Some(2_683)),
		("2026-12-01", 0, 6_707, Some(Some(6_707)), Some(6_930)),
	] {
		let case = format!("{date} {principal} and {interest}");
		let mut book = unpaid_since_november("2026-12-20");
		book.undo();
		assert_eq!(twice(&book, date, principal, interest), None, "{case}");
		pay(&mut book, date, principal + interest, interest);
		let line = paid.map(|paid| (november.clone(), 6_707, paid));
		assert_eq!(may_be_paid(&book), Vec::from_iter(line.clone()), "{case}");
		if line.is_some() {
			let end = day(&november);
			book.act(|data, today, now| Ok(interest::add(data, &loan(), end, today, now)?.rows))
				.unwrap();
			assert_eq!(offers(&book), Vec::new(), "{case}");
		}
		run(&mut book, "2027-01-01");
		let rows = added(&book);
		let last = rows.iter().find(|(date, _)| date == "2026-12-31");
		assert_eq!(last.map(|row| -row.1), december, "{case}");
		if principal > 0 {
			assert_eq!((owed(&book), rows.len()), (0, 0));
			drop_payment(&mut book, date);
			assert_eq!(may_be_paid(&book)[0], (november.clone(), 6_707, None));
		}
	}
}

/// INT-6.2 and INT-6.14: Add All stops before an entry a payment may have paid,
/// and a shortened list still shows it.
#[test]
fn an_entry_that_may_be_paid_is_answered_by_itself() {
	for (today, ends) in [
		("2027-01-02", &["2026-11-30", "2026-12-31"][..]),
		(
			"2027-05-02",
			&[
				"2026-11-30",
				"2026-12-31",
				"2027-01-31",
				"2027-02-28",
				"2027-03-31",
				"2027-04-30",
			],
		),
	] {
		let mut book = unpaid_since_november(today);
		book.undo();
		let first = &today[..8];
		pay(&mut book, &format!("{first}01"), 5_000, 5_000);
		let entries = waiting(&book);
		assert!(
			entries
				.iter()
				.map(|entry| entry.0.as_str())
				.eq(ends.iter().copied())
		);
		let paid = may_be_paid(&book).into_iter().map(|entry| entry.2);
		let last = ends.len() - 1;
		assert!(
			paid.eq((0..=last).map(|at| (at == last).then_some(5_000))),
			"{today}"
		);

		let page = interest::account_today(book.data(), &loan(), book.today).unwrap();
		assert_eq!(interest::can_add(&page.waiting), last);
		let hidden = interest::hidden_entries(&page.waiting).unwrap();
		let hidden = hidden.map_or(Vec::new(), |rest| rest.ends);
		let expected = if last < 4 { &[][..] } else { &ends[3..last] };
		assert!(
			hidden
				.iter()
				.map(ToString::to_string)
				.eq(expected.iter().copied())
		);

		let answered = interest::add_all(book.data(), None, book.today, 1.0).unwrap();
		assert_eq!(answered.added, last);
		book.act(|_, _, _| Ok(answered.rows.clone())).unwrap();
		assert_eq!(waiting(&book).len(), 1);
		let answered = interest::add_all(book.data(), None, book.today, 1.0).unwrap();
		assert_eq!(answered.added, 0);
	}
}

/// INT-4.1h: a payment on a due date pays the month due that day.
#[test]
fn interest_paid_on_a_due_date_is_for_the_month_due_then() {
	for entered in ["2027-01-01", "2027-01-02"] {
		let mut book = unpaid_monthly(entered);
		let is_late = entered == "2027-01-02";
		assert_eq!(added(&book).len(), usize::from(is_late));
		assert_eq!(twice(&book, "2027-01-01", 0, 6_800), None);
		pay(&mut book, "2027-01-01", 6_800, 6_800);
		if is_late {
			assert_eq!(offers(&book), [("2027-01-01".to_owned(), 0)]);
			uses(&mut book, "2027-01-01");
		}
		run(&mut book, "2027-02-02");
		assert_eq!(added(&book), rows(&[("2027-02-01", -6_800)]), "{entered}");
	}
}

/// INT-4.1h: days the person deleted aren't paid.
#[test]
fn interest_paid_after_a_deleted_row_is_not_for_its_days() {
	let mut book = unpaid_since_november("2026-12-20");
	let period = &book.data().interest_periods[&(loan(), day("2026-11-30"))];
	let row = period.transaction.clone().unwrap();
	book.act(|data, _, _| transactions::delete(data, &row))
		.unwrap();
	pay(&mut book, "2026-12-20", 4_248, 4_248);
	run(&mut book, "2027-01-01");
	assert_eq!(added(&book), rows(&[("2026-12-31", -2_683)]));
}

/// Each row of 1200000 at 6.8% from November 1, worked out apart from the app.
/// Payments are the days since then and their interest.
fn rows_by_hand(monthly: bool, months: &[(i64, i64)], paid: &[(i64, i64)]) -> Vec<i64> {
	let (day, whole) = (1_200_000_i128 * 68, 365 * 1_000);
	let rounds = |exact: i128| (2 * exact + whole) / (2 * whole);
	let each = months.iter().map(|&(first, last)| {
		if monthly {
			let inside = |paid: &&(i64, i64)| paid.0 > first && paid.0 <= last;
			let theirs: i64 = paid.iter().filter(inside).map(|paid| paid.1).sum();
			return (6_800 - theirs).max(0);
		}
		let (mut left, mut since) = (0, first);
		for &(on, interest) in paid.iter().filter(|paid| paid.0 >= first && paid.0 <= last) {
			left += i128::from(on - since) * day;
			since = on;
			let is_all = i128::from(interest) >= rounds(left);
			left = if is_all {
				0
			} else {
				left - i128::from(interest) * whole
			};
		}
		i64::try_from(rounds(left + i128::from(last + 1 - since) * day)).unwrap()
	});
	each.collect()
}

proptest::proptest! {
	/// INT-4.1h: rows leave out what payments of interest paid, whatever order
	/// they were recorded in.
	#[test]
	fn interest_paid_inside_a_stretch_is_counted_once(
		monthly in proptest::bool::ANY,
		paid in proptest::collection::btree_map(1..120i64, 1..9_000i64, 0..7),
		shuffled in 0..5_040usize,
	) {
		let start = day("2026-11-01");
		let on = |days: i64| CivilDate::from(start.naive() + chrono::Days::new(days.unsigned_abs()));
		let paid: Vec<(i64, i64)> = paid.into_iter().collect();
		let set_up = || {
			let mut book = owing("2026-11-01", AccountLabel::AutoLoan, 1_200_000);
			save(&mut book, |details| {
				details.rate_e8 = Some(RATE);
				if monthly {
					by_month(details);
					details.payment_day = Some(1);
					details.last_payment = Some(start);
				} else {
					details.paying = not_since("2026-11-01");
				}
			});
			book.today = on(1);
			if monthly {
				set_span(&mut book, None, Some(stretch("2026-11-02", None))).unwrap();
			}
			book
		};
		// Four months, each through its last day or its due date.
		let months = if monthly {
			[(0, 30), (30, 61), (61, 92), (92, 120)]
		} else {
			[(0, 29), (30, 60), (61, 91), (92, 119)]
		};
		let by_hand = rows_by_hand(monthly, &months, &paid);
		let ends = months.map(|(_, last)| on(last).to_string());
		let expected: Vec<_> = ends.into_iter().zip(by_hand).filter(|row| row.1 != 0).collect();
		let shows = |book: &Book| -> Vec<(String, i64)> {
			added(book).into_iter().map(|(date, amount)| (date, -amount)).collect()
		};

		let mut live = set_up();
		for &(date, interest) in &paid {
			run(&mut live, &on(date).to_string());
			pay(&mut live, &on(date).to_string(), interest, interest);
		}
		run(&mut live, &on(121).to_string());
		proptest::prop_assert_eq!(offers(&live), Vec::new());
		proptest::prop_assert_eq!(shows(&live), expected.clone());

		let mut late = set_up();
		run(&mut late, &on(121).to_string());
		let (mut left, mut nth) = (paid, shuffled);
		while !left.is_empty() {
			let (date, interest) = left.remove(nth % left.len());
			nth /= left.len() + 1;
			pay(&mut late, &on(date).to_string(), interest, interest);
		}
		while let Some((end, _)) = offers(&late).first() {
			uses(&mut late, end);
		}
		proptest::prop_assert_eq!(shows(&late), expected);
	}
}

/// INT-4.1h: a row the person cleared holds its days, so interest paid for them
/// was counted when it was added.
#[test]
fn a_cleared_row_leaves_a_payment_inside_it_nothing_to_pay() {
	let mut book = partly_paid("2027-01-05");
	clear(&mut book, "2026-12-31");
	assert_eq!(twice(&book, "2026-12-20", 0, 1_000), Some((1_000, 0)));
	pay(&mut book, "2026-12-20", 1_000, 1_000);
	run(&mut book, "2027-02-01");
	assert_eq!(
		added(&book)[1..],
		rows(&[("2026-12-31", -6_930), ("2027-01-31", -6_930)])
	);
}

/// 1200000 due on the 1st, last paid on December 1, at 6800 a month.
fn unpaid_monthly(today: &str) -> Book {
	let mut book = owing("2026-12-01", AccountLabel::AutoLoan, 1_200_000);
	save(&mut book, |details| {
		by_month(details);
		details.payment_day = Some(1);
		details.rate_e8 = Some(RATE);
		details.last_payment = Some(day("2026-12-01"));
	});
	book.today = day(today);
	set_span(&mut book, None, Some(stretch("2026-12-02", None))).unwrap();
	run(&mut book, today);
	book
}

/// INT-4.1h: on a monthly loan it pays the months due and then the one under
/// way.
#[test]
fn interest_paid_inside_a_monthly_stretch_is_not_added_too() {
	let mut book = unpaid_monthly("2026-12-20");
	pay(&mut book, "2026-12-20", 1_000, 1_000);
	assert_eq!(says(&book), 0);
	run(&mut book, "2027-01-02");
	assert_eq!(added(&book), rows(&[("2027-01-01", -5_800)]));

	let mut book = unpaid_monthly("2026-12-20");
	pay(&mut book, "2026-12-20", 1_204_168, 4_168);
	run(&mut book, "2027-02-02");
	assert_eq!((owed(&book), added(&book)), (0, Vec::new()));
}

/// INT-4.1h: borrowed again after a payoff, it is charged from then.
#[test]
fn a_loan_borrowed_on_again_after_a_payoff_owes_from_then() {
	let mut book = partly_paid("2026-12-20");
	pay(&mut book, "2026-12-20", 1_204_707 + 4_248, 4_248);
	borrow(&mut book, "2026-12-26", 100_000);
	run(&mut book, "2027-01-01");
	assert_eq!(added(&book)[1..], rows(&[("2026-12-31", -112)]));

	let mut book = unpaid_monthly("2026-12-20");
	pay(&mut book, "2026-12-20", 1_204_168, 4_168);
	borrow(&mut book, "2026-12-26", 100_000);
	run(&mut book, "2027-02-02");
	assert_eq!(added(&book), rows(&[("2027-02-01", -567)]));
}

/// INT-4.1f: a payoff isn't asked about.
#[test]
fn a_loan_paid_off_is_not_asked_if_it_is_being_paid_again() {
	let mut book = partly_paid("2026-12-20");
	let paid = |found: Option<LoanQuestion>| match found {
		Some(LoanQuestion::PayingAgain { date, .. }) => Some(date),
		_ => None,
	};
	assert_eq!(paid(question(&book)), Some(day("2026-12-16")));
	drop_payment(&mut book, "2026-12-16");
	pay(&mut book, "2026-12-20", 1_206_707 + 4_248, 4_248);
	assert_eq!(question(&book), None);
}

/// INT-4.1a: a stretch with interest paid in it can end, but not start over it.
#[test]
fn a_stretch_with_interest_paid_in_it_can_end() {
	let mut book = partly_paid("2026-12-20");
	pay(&mut book, "2026-12-10", 1_000, 1_000);
	let ends = stretch("2026-11-01", Some("2026-12-15"));
	set_span(&mut book, Some("2026-11-01"), Some(ends)).unwrap();
	run(&mut book, "2026-12-21");
	assert_eq!(added(&book)[1..], rows(&[("2026-12-15", -2_353)]));
	set_span(
		&mut book,
		Some("2026-11-01"),
		Some(stretch("2026-12-12", None)),
	)
	.unwrap();
	let over = stretch("2026-12-05", None);
	assert!(set_span(&mut book, Some("2026-12-12"), Some(over)).is_err());
}

/// INT-6.15: a row from before the last payment may have no place the other way,
/// and the confirm names it.
#[test]
fn a_change_of_method_and_back_names_a_row_from_before_the_last_payment() {
	let mut book = owing("2027-01-02", AccountLabel::AutoLoan, 2_000_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(7_250_000);
		details.paying = not_since("2026-12-31");
	});
	let over = stretch("2026-12-31", Some("2027-01-01"));
	set_span(&mut book, Some("2026-12-31"), Some(over)).unwrap();
	run(&mut book, "2027-01-03");
	save(&mut book, |details| {
		details.last_payment = Some(day("2027-01-02"));
	});
	let both = rows(&[("2026-12-31", -397), ("2027-01-01", -397)]);
	assert_eq!(added(&book), both);
	let there = save_with_due(&mut book, |details| {
		by_month(details);
		details.payment_day = Some(18);
	});
	assert_eq!((added(&book), there.removed.dates), (both.clone(), vec![]));
	let back = save_with_due(&mut book, |details| {
		daily(details);
		details.payment_day = None;
	});
	assert_eq!(back.removed.dates, [day("2027-01-01")]);
	assert_eq!(added(&book), rows(&[("2026-12-31", -397)]));
	book.undo();
	assert_eq!(added(&book), both);
}

/// INT-11.1: a payment of interest covers the days before it and leaves the rest
/// unpaid, which clearing the row they are in changes nothing about.
#[test]
fn clearing_a_row_keeps_what_a_payment_of_interest_left() {
	let mut book = unpaid_since_november("2027-01-05");
	pay(&mut book, "2026-12-16", 2_000, 0);
	save(&mut book, |details| {
		details.last_payment = Some(day("2026-12-16"));
	});
	let through = stretch("2026-11-01", Some("2026-12-31"));
	set_span(&mut book, Some("2026-11-01"), Some(through)).unwrap();
	run(&mut book, "2027-01-21");
	pay(&mut book, "2027-01-10", 1_500, 1_500);
	set_span(&mut book, None, Some(stretch("2027-01-20", None))).unwrap();
	run(&mut book, "2027-02-01");
	assert_eq!(added(&book)[2], ("2027-01-31".to_owned(), -5_430));
	assert_eq!(form(&book).details.unpaid, Some(cents(12_149)));
	clear(&mut book, "2027-01-31");
	assert_eq!(form(&book).details.unpaid, Some(cents(12_149)));
}

/// INT-4.2: a row that stays holds its days, so a stretch that ends before it
/// has nothing of its own to add for them.
#[test]
fn days_a_row_past_the_stretch_holds_are_no_entry_of_their_own() {
	let mut book = owing("2026-11-01", AccountLabel::AutoLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2026-11-01");
	});
	run(&mut book, "2027-01-24");
	save_with_due(&mut book, |details| {
		details.last_payment = Some(day("2026-12-23"));
	});
	retype(&mut book, "2026-12-31", 100);
	save_with_due(&mut book, |details| {
		details.paying = paying_from("2026-12-31")
	});
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let entries = interest.entries(&loan()).unwrap();
	let ends: Vec<_> = entries.iter().map(|entry| entry.end.to_string()).collect();
	assert_eq!(ends, ["2026-11-30", "2026-12-31"]);
}

/// INT-4.2: a row of only what a payment left short, dated a due date it
/// covered, has no day of the month after it.
#[test]
fn a_row_of_only_what_was_left_short_holds_no_day_of_the_next_month() {
	let mut book = owing("2027-01-22", AccountLabel::Mortgage, 30_000_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(4_625_000);
		details.payment_day = Some(1);
	});
	pay(&mut book, "2027-01-21", 100_000, 100_000);
	book.today = day("2027-01-23");
	save(&mut book, |details| {
		details.paying = not_since("2027-01-23")
	});
	run(&mut book, "2027-02-02");
	clear(&mut book, "2027-02-01");
	run(&mut book, "2027-03-02");
	assert_eq!(
		added(&book),
		rows(&[("2027-02-01", -15_625), ("2027-03-01", -115_625)])
	);
}

/// INT-4.2: days a cleared row holds stay out of the month once, whatever holds
/// the days beside them.
#[test]
fn days_two_rows_of_a_month_hold_are_taken_off_once() {
	let mut book = unpaid_mortgage(24_000_000, 5_125_000, (1, "2026-11-06", "2026-11-06"));
	set_span(
		&mut book,
		Some("2026-11-06"),
		Some(stretch("2026-11-06", Some("2026-12-02"))),
	)
	.unwrap();
	run(&mut book, "2026-12-10");
	clear(&mut book, "2026-12-01");
	save(&mut book, |details| details.payment_day = Some(6));
	let before = unpaid(&book) + owed(&book);
	clear(&mut book, "2026-12-02");
	assert_eq!(unpaid(&book) + owed(&book), before);
}

/// INT-4.1a: a last payment inside a stretch starts the loan from that payment
/// again, even one saved in place of it and then put back.
#[test]
fn a_last_payment_put_back_starts_the_loan_from_it() {
	for (monthly, start) in [(false, "2027-02-05"), (true, "2027-02-02")] {
		let mut book = owing("2027-01-20", AccountLabel::AutoLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.payment_day = Some(1);
			details.paying = not_since("2027-01-20");
			if monthly {
				by_month(details);
			}
		});
		run(&mut book, "2027-02-10");
		pay(&mut book, "2027-02-05", 1_000, 1_000);
		for last in ["2027-02-08", "2027-02-05"] {
			save_with_due(&mut book, |details| {
				details.last_payment = Some(day(last));
				details.unpaid = Some(Money::ZERO);
			});
		}
		assert_eq!(starts(&book), day(start), "monthly {monthly}");
	}
}

fn offers(book: &Book) -> Vec<(String, i64)> {
	let linked = LinkedRows::new(book.data());
	let interest = veritas_rules::InterestBook::new(&linked, book.today).unwrap();
	let revised = interest.revised(&loan()).unwrap().into_iter();
	revised
		.map(|found| (found.period.end.to_string(), found.now.minor()))
		.collect()
}

fn uses(book: &mut Book, end: &str) {
	book.act(|data, today, _| interest::use_new(data, &loan(), day(end), today))
		.unwrap();
}

fn keeps(book: &mut Book, end: &str) {
	book.act(|data, today, _| interest::keep(data, &loan(), day(end), today))
		.unwrap();
}

/// INT-11.1: a row holds what its record says it took while Keep and Use are
/// offered on it, so the figure is on the loan once.
#[test]
fn a_row_holds_what_it_took_until_it_is_answered() {
	let paid_later = |today: &str| {
		let mut book = unpaid_from("2026-12-31", false, &[]);
		says_unpaid(&mut book, 1_241);
		pay(&mut book, "2026-12-31", 5_000, 0);
		assert_eq!(form(&book).details.unpaid, None);
		run(&mut book, today);
		assert_eq!(offers(&book), rows(&[("2026-12-31", -223)]));
		book
	};
	let on =
		|december: i64, january: i64| rows(&[("2026-12-31", -december), ("2027-01-31", -january)]);
	let february = |book: &mut Book| {
		run(book, "2027-03-01");
		added(book).pop().unwrap().1
	};

	let mut used = paid_later("2027-02-01");
	assert_eq!(added(&used), on(1_465, 6_910));
	uses(&mut used, "2026-12-31");
	assert_eq!(form(&used).details.unpaid, Some(cents(1_241)));
	assert_eq!(offers(&used), rows(&[("2027-01-31", -8_144)]));
	let mut kept = Book::with("2027-02-01", |data| *data = used.data().clone());
	uses(&mut used, "2027-01-31");
	assert_eq!((added(&used), offers(&used)), (on(223, 8_144), vec![]));
	let plain = february(&mut used);

	keeps(&mut kept, "2027-01-31");
	assert_eq!((added(&kept), offers(&kept)), (on(223, 6_910), vec![]));
	assert_eq!(february(&mut kept), plain);

	let mut early = paid_later("2027-01-05");
	uses(&mut early, "2026-12-31");
	run(&mut early, "2027-02-01");
	assert_eq!((added(&early), offers(&early)), (on(223, 8_144), vec![]));

	let mut stays = paid_later("2027-01-05");
	keeps(&mut stays, "2026-12-31");
	assert_eq!(owed(&stays), 1_196_465);
	run(&mut stays, "2027-02-01");
	assert_eq!((added(&stays), offers(&stays)), (on(1_465, 6_910), vec![]));
}

/// INT-11.1: a loan never paid has what the person typed in its first row, even
/// one dated the day its interest starts.
#[test]
fn a_row_on_the_day_a_loan_starts_takes_the_figure_once() {
	let first = || {
		let mut book = unpaid_mortgage(24_000_000, 5_125_000, (1, "2027-01-01", "2027-01-01"));
		save(&mut book, |details| details.unpaid = Some(cents(5_000)));
		run(&mut book, "2027-01-02");
		assert_eq!(added(&book), rows(&[("2027-01-01", -107_500)]));
		assert_eq!(took(&book), [Some(5_000)]);
		book
	};
	let mut cleared = first();
	clear(&mut cleared, "2027-01-01");
	run(&mut cleared, "2027-02-02");
	assert_eq!(added(&cleared)[1], ("2027-02-01".to_owned(), -102_500));

	let mut paid = first();
	run(&mut paid, "2027-02-11");
	save_with_due(&mut paid, |details| {
		details.last_payment = Some(day("2027-02-10"));
	});
	run(&mut paid, "2027-03-02");
	assert_eq!(added(&paid)[2], ("2027-03-01".to_owned(), -102_500));
}

/// INT-4.2: a row of only what the person typed, dated a due date a payment
/// covered, has no day of the month after it.
#[test]
fn a_row_of_only_a_typed_figure_holds_no_day_of_the_next_month() {
	let mut book = owing("2027-01-22", AccountLabel::Mortgage, 30_000_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(4_625_000);
		details.payment_day = Some(1);
	});
	pay(&mut book, "2027-01-21", 200_000, 115_625);
	book.today = day("2027-01-23");
	save(&mut book, |details| {
		details.paying = not_since("2027-01-23")
	});
	says_unpaid(&mut book, 60_000);
	run(&mut book, "2027-02-02");
	assert_eq!(added(&book), rows(&[("2027-02-01", -60_000)]));
	clear(&mut book, "2027-02-01");
	run(&mut book, "2027-03-02");
	assert_eq!(added(&book)[1], ("2027-03-01".to_owned(), -115_300));
}

/// INT-11.1: what a row took of a later figure never comes off the one the loan
/// was set up with.
#[test]
fn a_later_figure_leaves_the_first_as_it_was() {
	let mut book = owing("2026-06-02", AccountLabel::AutoLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2026-06-01");
		details.unpaid = Some(cents(9_000));
	});
	run(&mut book, "2026-08-05");
	assert_eq!(took(&book)[0], Some(9_000));
	let june = added(&book)[0].clone();
	pay(&mut book, "2026-08-05", 5_000, 0);
	let four_days = 894;
	let more = in_balance(&book) + four_days + 700;
	says_unpaid(&mut book, more);
	run(&mut book, "2026-10-01");
	assert_eq!(took(&book)[3], Some(700));
	assert_eq!(offers(&book), []);
	clear(&mut book, "2026-09-30");
	assert_eq!((offers(&book), &added(&book)[0]), (vec![], &june));
}

/// INT-11.1: a figure about a payment on a row's own date, a due date or a
/// stretch's last day goes to what comes after it.
#[test]
fn a_figure_about_a_rows_own_date_goes_to_the_next_one() {
	for (monthly, on, ends, in_it, next) in [
		(false, "2026-12-31", false, 8_413, ("2027-01-31", -7_930)),
		(false, "2026-12-31", true, 8_413, ("2027-01-31", -7_930)),
		(true, "2027-01-01", false, 15_400, ("2027-02-01", -7_800)),
		(true, "2027-01-01", true, 15_400, ("2027-02-01", -7_800)),
	] {
		let mut book = unpaid_from("2026-11-01", monthly, &[]);
		if ends {
			let ended = stretch("2026-11-01", Some(on));
			set_span(&mut book, Some("2026-11-01"), Some(ended)).unwrap();
		}
		let before = added(&book);
		pay(&mut book, on, 5_000, 0);
		assert_eq!(in_balance(&book), in_it);
		says_unpaid(&mut book, in_it + 1_000);
		assert_eq!(added(&book), before, "{on}, ends: {ends}");
		if ends {
			let again = stretch("2027-01-02", None);
			set_span(&mut book, None, Some(again)).unwrap();
		}
		run(&mut book, "2027-02-02");
		assert_eq!(added(&book).pop(), rows(&[next]).pop());
		assert_eq!(took(&book).pop(), Some(Some(1_000)));
		assert_eq!(form(&book).details.unpaid, Some(cents(in_it + 1_000)));
		assert_eq!(in_balance(&book), in_it);
	}
}

/// INT-4.1a: what a row took of a typed figure is for no days, so a stretch
/// that cuts the row leaves all of it.
#[test]
fn a_cut_leaves_what_a_row_took_of_a_typed_figure() {
	let january = || {
		let mut book = unpaid_since_november("2027-01-05");
		pay(&mut book, "2026-12-16", 2_000, 0);
		save_with_due(&mut book, |details| {
			details.last_payment = Some(day("2026-12-16"));
		});
		says_unpaid(&mut book, 9_000);
		run(&mut book, "2027-02-05");
		assert_eq!(took(&book), [None, None, Some(940)]);
		save_with_due(&mut book, |details| {
			details.last_payment = Some(day("2027-01-16"));
		});
		assert_eq!(starts(&book), day("2027-01-16"));
		assert_eq!(added(&book).pop(), rows(&[("2027-01-31", -7_870)]).pop());
		book
	};
	for (from, until, row) in [
		("2027-01-11", None, ("2027-01-31", -5_635)),
		("2026-11-01", Some("2027-01-10"), ("2027-01-10", -3_175)),
	] {
		let mut book = january();
		set_span(&mut book, Some("2026-11-01"), Some(stretch(from, until))).unwrap();
		assert_eq!(added(&book).pop(), rows(&[row]).pop());
		assert_eq!(took(&book).pop(), Some(Some(940)));
	}
}

/// INT-11.1: a figure left as it was under another last payment has only what
/// no row that stays took of it.
#[test]
fn another_last_payment_leaves_out_what_a_row_took() {
	let january = |waits: bool, last: &str| {
		let mut book = unpaid_since_november("2027-01-05");
		pay(&mut book, "2026-12-16", 2_000, 0);
		save_with_due(&mut book, |details| {
			details.last_payment = Some(day("2026-12-16"));
		});
		says_unpaid(&mut book, 9_000);
		if waits {
			let mut account = book.data().accounts[&loan()].clone();
			let noon = day("2027-01-31").naive().and_hms_opt(12, 0, 0).unwrap();
			account.last_reconciled = Some(noon.and_utc().timestamp_millis().to_string());
			book.act(|_, _, _| Ok(vec![Row::Account(account.clone())]))
				.unwrap();
		}
		run(&mut book, "2027-02-05");
		save_with_due(&mut book, |details| details.last_payment = Some(day(last)));
		let unpaid = form(&book).details.unpaid.map(|unpaid| unpaid.minor());
		assert_eq!(unpaid, Some(in_balance(&book)), "waits: {waits}, {last}");
		run(&mut book, "2027-03-01");
		if waits {
			book.act(|data, today, _| interest::skip(data, &loan(), day("2027-01-31"), today))
				.unwrap();
			run(&mut book, "2027-03-02");
		}
		(unpaid, added(&book).split_off(2))
	};
	for waits in [false, true] {
		let mut on = rows(&[("2027-01-31", -7_870), ("2027-02-28", -6_260)]);
		if waits {
			on.remove(0);
		}
		assert_eq!(january(waits, "2027-01-16"), (Some(15_930), on.clone()));
		assert_eq!(january(waits, "2027-02-01"), (Some(19_507), on));
	}

	let mut monthly = unpaid_mortgage(24_000_000, 5_125_000, (1, "2027-01-01", "2027-03-02"));
	pay(&mut monthly, "2027-03-02", 5_000, 0);
	says_unpaid(&mut monthly, 303_440);
	run(&mut monthly, "2027-04-05");
	assert_eq!(
		added(&monthly).pop(),
		rows(&[("2027-04-01", -103_440)]).pop()
	);
	save_with_due(&mut monthly, |details| {
		details.last_payment = Some(day("2027-04-02"));
	});
	assert_eq!(form(&monthly).details.unpaid, Some(cents(405_940)));
	run(&mut monthly, "2027-05-02");
	assert_eq!(
		added(&monthly).pop(),
		rows(&[("2027-05-01", -102_500)]).pop()
	);
}

/// INT-4.1g: a balance that includes the interest has what was unpaid when it
/// was added, so a row cut for that keeps none of it, unless what the person
/// typed was about a payment since.
#[test]
fn a_balance_that_includes_the_interest_has_what_a_row_took() {
	let set_up = |monthly: bool, settled: bool| {
		let mut book = added_on("2026-11-25", AccountLabel::AutoLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.unpaid = Some(cents(900));
			details.last_payment = Some(day("2026-11-20"));
			details.paying = not_since("2026-11-20");
			if monthly {
				by_month(details);
				details.payment_day = Some(5);
				details.last_payment = Some(day("2026-11-05"));
				details.paying = not_since("2026-11-06");
			}
		});
		run(&mut book, "2026-12-08");
		if settled {
			save_with_due(&mut book, |details| {
				details.last_payment = Some(day("2026-12-07"));
			});
		}
		assert_eq!(took(&book), [Some(900)]);
		book
	};
	for (monthly, date, whole, left) in [
		(false, "2026-11-30", 3_359, 1_118),
		(true, "2026-12-05", 7_700, 2_040),
	] {
		for settled in [false, true] {
			let mut book = set_up(monthly, settled);
			assert_eq!(added(&book), rows(&[(date, -whole)]));
			save_with_due(&mut book, |details| details.balance_includes = true);
			assert_eq!(added(&book), rows(&[(date, -left)]), "settled: {settled}");
			assert_eq!(took(&book), [None]);
		}
	}

	for (about, left, keeps) in [
		("2026-11-25", 2_040, None),
		("2026-11-28", 2_940, Some(900)),
		("2026-12-06", 2_040, None),
	] {
		let mut book = set_up(true, true);
		let settings = AccountInterest {
			left_unpaid: Some((day(about), cents(900))),
			..book.data().account_interest[&loan()].clone()
		};
		book.act(|_, _, _| Ok(vec![Row::AccountInterest(settings.clone().into())]))
			.unwrap();
		save_with_due(&mut book, |details| details.balance_includes = true);
		assert_eq!(
			added(&book),
			rows(&[("2026-12-05", -left)]),
			"about {about}"
		);
		assert_eq!(took(&book), [keeps], "about {about}");
	}
}

/// INT-4.1a: a row that comes out takes what it took with it, and the next row
/// has that while the typed figure is still kept.
#[test]
fn what_a_row_took_goes_to_the_next_one_when_it_comes_out() {
	for typed in [None, Some(9_000)] {
		let mut book = unpaid_since_november("2027-01-05");
		pay(&mut book, "2026-12-16", 2_000, 0);
		save_with_due(&mut book, |details| {
			details.last_payment = Some(day("2026-12-16"));
		});
		if let Some(typed) = typed {
			says_unpaid(&mut book, typed);
		}
		run(&mut book, "2027-02-10");
		let ended = stretch("2026-11-01", Some("2026-12-31"));
		set_span(&mut book, Some("2026-11-01"), Some(ended)).unwrap();
		assert_eq!(took(&book), [None, None]);
		set_span(&mut book, None, Some(stretch("2027-02-01", None))).unwrap();
		run(&mut book, "2027-03-01");
		let beyond = typed.map_or(0, |_| 940);
		assert_eq!(
			added(&book),
			rows(&[
				("2026-11-30", -6_707),
				("2026-12-31", -6_930),
				("2027-02-28", -6_930 - 6_260 - beyond),
			])
		);
		assert_eq!(took(&book).pop(), Some(typed.map(|_| 940)));
	}
}

/// INT-6.15, examples B and D.
#[test]
fn a_mistaken_stretch_gives_a_later_row_its_days_back() {
	for own in [false, true] {
		let mut book = unpaid_mortgage(24_000_000, 5_125_000, (16, "2026-12-16", "2026-12-20"));
		let month = rows(&[("2026-12-16", -102_500)]);
		assert_eq!(added(&book), month);
		let set = |book: &mut Book, old: Option<&str>, new: Option<SpanEntry>| {
			let change =
				interest::set_span(book.data(), &loan(), old.map(day), new, book.today).unwrap();
			book.act(|data, today, clock| {
				interest::with_due(data, &loan(), change.rows.clone(), today, clock)
			})
			.unwrap();
			change
		};
		let mistaken = stretch("2026-11-27", Some("2026-11-27"));
		let change = set(&mut book, None, Some(mistaken));
		assert_eq!(
			change.reworked[0].now.amount,
			cents(61_500),
			"{:?}",
			change.reworked
		);
		assert_eq!(
			added(&book),
			rows(&[("2026-11-27", -41_000), ("2026-12-16", -61_500)])
		);
		if own {
			let period = &book.data().interest_periods[&(loan(), day("2026-12-16"))];
			let kept = veritas_domain::InterestPeriod {
				computed: None,
				..period.clone()
			};
			book.found(|_| vec![Row::InterestPeriod(kept.clone().into())]);
		}
		let change = set(&mut book, Some("2026-11-27"), None);
		assert_eq!(change.removed.dates, [day("2026-11-27")]);
		if own {
			assert_eq!(change.stays[0].why, interest::Fixed::OwnFigure);
			assert_eq!(added(&book), rows(&[("2026-12-16", -61_500)]));
		} else {
			assert_eq!(
				change.reworked[0].now.amount,
				cents(102_500),
				"{:?}",
				change.reworked
			);
			assert_eq!(added(&book), month);
		}
	}
}

/// INT-6.15, example N: what a cleared row holds is known by its days, so a
/// rate corrected since doesn't make it look older than it is.
#[test]
fn a_cleared_row_after_a_new_start_never_refuses_it() {
	for since in ["2027-02-11", "2027-01-02"] {
		let mut book = owing("2027-02-10", AccountLabel::AutoLoan, 1_200_000);
		pay(&mut book, "2027-01-02", 10_000, 0);
		if since == "2027-02-11" {
			pay(&mut book, "2027-02-10", 10_000, 0);
		}
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.method = LoanMethod::Daily365;
		});
		book.today = day("2027-02-11");
		save(&mut book, |details| {
			details.paying = not_since("2027-02-11")
		});
		run(&mut book, "2027-03-05");
		let row = added(&book)[0].clone();
		assert_eq!(row.0, "2027-02-28");
		clear(&mut book, "2027-02-28");
		book.act(|data, today, _| {
			let rate = RateEntry {
				from: None,
				rate_e8: 7_400_000,
				basis: RateBasis::Nominal,
				waives_unpaid: false,
			};
			interest::replace_rate(data, &loan(), None, &rate, today)
		})
		.unwrap();
		let planned = plan(&book, |details| {
			details.method = LoanMethod::Monthly;
			details.payment_day = Some(10);
		});
		if since == "2027-02-11" {
			assert_eq!(planned.unwrap().removed.dates, []);
		} else {
			assert!(planned.is_err(), "it holds days from before the new start");
		}
	}
}

/// INT-6.15, example Q.
#[test]
fn a_moved_stretch_changes_only_its_first_row() {
	for paid in [false, true] {
		let mut book = owing("2026-11-01", AccountLabel::AutoLoan, 1_200_000);
		save(&mut book, |details| {
			details.rate_e8 = Some(RATE);
			details.last_payment = paid.then(|| day("2026-11-01"));
			details.first_due = None;
			if !paid {
				details.paying = not_since("2026-11-01");
			}
		});
		if paid {
			set_span(&mut book, None, Some(stretch("2026-11-01", None))).unwrap();
		}
		run(&mut book, "2027-01-05");
		let months = rows(&[("2026-11-30", -6_707), ("2026-12-31", -6_930)]);
		assert_eq!(added(&book), months);
		let to = stretch("2026-11-11", None);
		let change = interest::set_span(
			book.data(),
			&loan(),
			Some(day("2026-11-01")),
			Some(to),
			book.today,
		)
		.unwrap();
		assert_eq!(change.removed.dates, []);
		if paid {
			assert_eq!(reworked(&change.reworked), []);
		} else {
			assert_eq!(
				reworked(&change.reworked),
				[moved(("2026-11-30", 6_707), ("2026-11-30", 4_471))]
			);
		}
		book.act(|_, _, _| Ok(change.rows.clone())).unwrap();
		assert_eq!(run(&mut book, "2027-01-05"), 0);
	}
}

/// `owed` at 6.8% in yen, unpaid from November 1 with December 16 as its last
/// payment, opened on January 5.
fn cut_in_yen(owed: i64) -> Book {
	let mut book = owing("2026-11-01", AccountLabel::AutoLoan, owed);
	in_yen(&mut book);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2026-11-01");
	});
	run(&mut book, "2027-01-05");
	save_with_due(&mut book, |details| {
		details.last_payment = Some(day("2026-12-16"));
	});
	book
}

/// INT-9.2 and INT-4.1a. A row cut to some of its days is a whole yen too, and
/// one that comes to nothing goes.
#[test]
fn a_row_in_yen_is_cut_to_whole_yen() {
	let (first, tenth) = (Some("2026-11-01"), Some("2026-12-10"));
	let mut later = cut_in_yen(1_200_000);
	assert_eq!(
		added(&later),
		rows(&[("2026-11-30", -6_700), ("2026-12-31", -6_900)])
	);
	set_span(&mut later, first, Some(stretch("2026-12-11", None))).unwrap();
	assert_eq!(added(&later), rows(&[("2026-12-31", -4_700)]));

	let mut shorter = cut_in_yen(1_200_000);
	set_span(&mut shorter, first, Some(stretch("2026-11-01", tenth))).unwrap();
	let cut = rows(&[("2026-11-30", -6_700), ("2026-12-10", -2_200)]);
	assert_eq!(added(&shorter), cut);

	let mut small = cut_in_yen(12_000);
	assert_eq!(
		added(&small),
		rows(&[("2026-11-30", -100), ("2026-12-31", -100)])
	);
	set_span(&mut small, first, Some(stretch("2026-11-01", tenth))).unwrap();
	assert_eq!(added(&small), rows(&[("2026-11-30", -100)]));
	let loan = loan();
	let mut periods = small.data().periods_of(&loan);
	assert!(periods.all(|period| period.end < day("2026-12-01")));
}

/// INT-9.2 and INT-11.1, example G in yen: 3300 of December's 6900 is from
/// before the payment.
#[test]
fn interest_unpaid_in_yen_is_whole_yen() {
	let mut book = owing("2026-11-01", AccountLabel::AutoLoan, 1_200_000);
	in_yen(&mut book);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2026-11-01");
	});
	run(&mut book, "2027-01-05");
	pay(&mut book, "2026-12-16", 5_000, 0);
	assert_eq!(in_balance(&book), 6_700 - 5_000 + 3_300);
	assert_eq!(form(&book).details.unpaid, Some(cents(5_000)));
	says_unpaid(&mut book, 5_500);
	assert_eq!(form(&book).details.unpaid, Some(cents(5_500)));
	run(&mut book, "2027-02-01");
	let january = ("2027-01-31", -7_400);
	assert_eq!(
		added(&book),
		rows(&[("2026-11-30", -6_700), ("2026-12-31", -6_900), january])
	);
}

/// 24000000 at 5.125%, monthly, due on the 1st and not paid from January 1,
/// with a last payment of April 2 given after its rows were added.
fn four_months_unpaid(change: impl Fn(&mut Book)) -> Book {
	let mut book = owing("2027-01-02", AccountLabel::Mortgage, 24_000_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(5_125_000);
		details.payment_day = Some(1);
		details.last_payment = Some(day("2026-12-01"));
	});
	save_with_due(&mut book, |details| {
		details.paying = not_since("2027-01-01");
	});
	run(&mut book, "2027-04-14");
	let months = ["2027-01-01", "2027-02-01", "2027-03-01", "2027-04-01"];
	assert_eq!(added(&book), rows(&months.map(|month| (month, -102_500))));
	change(&mut book);
	save_with_due(&mut book, |details| {
		details.last_payment = Some(day("2027-04-02"));
	});
	book
}

/// Every row of interest on the loan has a record, and no two records hold the
/// same day.
fn assert_each_day_is_held_once(book: &Book) {
	let data = book.data();
	let recorded: Vec<_> = data.periods_of(&loan()).collect();
	for row in data.transactions.values().filter(|row| !row.tombstone) {
		if row.account == loan() && row.transfer.is_none() && !row.id.as_str().ends_with("-start") {
			let own = recorded
				.iter()
				.filter(|one| one.transaction.as_ref() == Some(&row.id));
			assert_eq!(own.count(), 1, "{} {}", row.date, row.amount.minor());
		}
	}
	for pair in recorded.windows(2) {
		assert!(pair[0].days().through < pair[1].days().from, "{pair:?}");
	}
}

/// INT-4.1a: a month doesn't charge the due date it starts on by itself, and a
/// day later it keeps two days.
#[test]
fn a_stretch_that_ends_on_a_due_date_leaves_nothing_of_the_month_after_it() {
	let first = "2027-01-01";
	let ends = |book: &mut Book, until: &str| {
		set_span(book, Some(first), Some(stretch(first, Some(until))))
	};
	let three = rows(&[
		("2027-01-01", -102_500),
		("2027-02-01", -102_500),
		("2027-03-01", -102_500),
	]);

	let mut shorter = four_months_unpaid(|_| ());
	ends(&mut shorter, "2027-03-01").unwrap();
	assert_eq!(added(&shorter), three);
	assert_each_day_is_held_once(&shorter);

	let mut again = four_months_unpaid(|_| ());
	save_with_due(&mut again, |details| {
		details.paying = paying_from("2027-03-02")
	});
	assert_eq!(added(&again), three);
	assert_each_day_is_held_once(&again);

	set_span(&mut shorter, Some(first), None).unwrap();
	assert_eq!(added(&shorter), []);

	let mut longer = four_months_unpaid(|_| ());
	ends(&mut longer, "2027-03-02").unwrap();
	let two_days = [three.clone(), rows(&[("2027-03-02", -6_613)])].concat();
	assert_eq!(added(&longer), two_days);
	let total: i64 = added(&longer).iter().map(|(_, amount)| amount).sum();
	assert_eq!(total, -314_113);
	assert_each_day_is_held_once(&longer);

	let mut cleared = four_months_unpaid(|book| clear(book, "2027-04-01"));
	assert!(ends(&mut cleared, "2027-03-01").is_err());

	let mut own = four_months_unpaid(|book| retype(book, "2027-04-01", 100_000));
	ends(&mut own, "2027-03-01").unwrap();
	let kept = [three, rows(&[("2027-04-01", -100_000)])].concat();
	assert_eq!(added(&own), kept);
}

fn retype(book: &mut Book, date: &str, amount: i64) {
	let row = &book.data().interest_periods[&(loan(), day(date))];
	let row = Transaction {
		amount: cents(-amount),
		..book.data().interest_row(row).unwrap().clone()
	};
	book.act(|_, _, _| Ok(vec![Row::Transaction(row.clone())]))
		.unwrap();
}

/// INT-4.1a: days another record holds are counted once, by that one.
#[test]
fn a_cut_leaves_out_the_days_another_record_holds() {
	let mut book = four_months_unpaid(|book| {
		retype(book, "2027-03-01", 100_000);
		let first = Some("2027-01-01");
		set_span(book, first, Some(stretch("2027-03-01", None))).unwrap();
		assert_eq!(added(book).pop(), rows(&[("2027-04-01", -307_500)]).pop());
	});
	let first = Some("2027-03-01");
	set_span(&mut book, first, Some(stretch("2027-03-10", None))).unwrap();
	assert_eq!(added(&book).pop(), rows(&[("2027-04-01", -72_742)]).pop());
}

/// INT-4.1a: a record that already ends on a stretch's new last day stays as it
/// is, and the row cut to that day keeps a record of its own.
#[test]
fn a_cut_never_takes_another_records_date() {
	let mut book = four_months_unpaid(|_| ());
	let april = book.data().interest_periods[&(loan(), day("2027-04-01"))].clone();
	let skipped = InterestPeriod {
		start: day("2027-03-06"),
		end: day("2027-03-10"),
		status: PeriodStatus::Rejected,
		transaction: None,
		computed: None,
		holds: Some(HeldDays {
			from: day("2027-03-06"),
			through: day("2027-03-10"),
		}),
		..april
	};
	book.act(|_, _, _| Ok(vec![Row::InterestPeriod(skipped.clone().into())]))
		.unwrap();
	let first = "2027-01-01";
	let ended = stretch(first, Some("2027-03-10"));
	set_span(&mut book, Some(first), Some(ended)).unwrap();
	let records = &book.data().interest_periods;
	assert_eq!(records[&(loan(), day("2027-03-10"))], skipped);
	// 5 of the 26 days nothing else holds.
	let cut = &records[&(loan(), day("2027-04-01"))];
	let row = book.data().interest_row(cut).unwrap();
	assert_eq!((row.date, row.amount), (day("2027-03-10"), cents(-19_712)));
	assert_eq!(book.data().estimate_row(cut), Some(row));

	// It belongs to the stretch it was cut to, so it goes with it.
	set_span(&mut book, Some(first), None).unwrap();
	assert_eq!(added(&book), []);
}
