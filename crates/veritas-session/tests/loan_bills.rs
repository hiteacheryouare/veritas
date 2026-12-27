//! docs/finance/loans.md LN-2 and LN-3: a bill that pays a loan writes its
//! interest, escrow and principal.

#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]
#![allow(dead_code, reason = "the harness serves several test files")]

#[path = "support/book.rs"]
mod book;
mod support;

use book::{Book, add_loan, bill, cents, day, exact, line, monthly};
use veritas_domain::{
	AccountId, AccountLabel, AccountMeta, BudgetData, CategoryId, LoanPart, PayeeId, TransactionId,
};
use veritas_rules::Rest::{StillDue, ThatsAll};
use veritas_rules::{Bill, BillLine, PaidLine, PayRequest, Wait, month_interest};
use veritas_session::loans::{self, Parts, PaymentDraft};

const OWED: i64 = 30_000_000;

fn mortgage(rate: Option<i64>) -> AccountMeta {
	AccountMeta {
		loan_rate_bps: rate,
		label: Some(AccountLabel::Mortgage.code().to_owned()),
		lender: Some("First Lender".to_owned()),
		..AccountMeta::default()
	}
}

fn to_home(amount: i64, start: &str) -> Bill {
	Bill {
		payee: Some(PayeeId::new("to-home")),
		category: Some(CategoryId::new("principal")),
		posts_transaction: true,
		..bill(exact(-amount), monthly(start))
	}
}

/// A payment written with the loan's own Record payment.
fn record(book: &mut Book, date: &str, total: i64, interest: i64, escrow: i64) {
	let draft = PaymentDraft {
		id: None,
		from: AccountId::new("checking"),
		loan: AccountId::new("home"),
		date: day(date),
		parts: Parts {
			total: cents(total),
			interest: cents(interest),
			escrow: cents(escrow),
			fees: cents(0),
		},
		principal_category: CategoryId::new("principal"),
		interest_category: Some(CategoryId::new("interest")),
		escrow_category: Some(CategoryId::new("escrow")),
		fees_category: None,
		notes: None,
		cleared: true,
		fund_principal: false,
	};
	book.act(|data, _, clock| {
		let book = veritas_rules::RuleBook::new(data);
		loans::record_payment(data, &draft, &book, clock).map(|(rows, _)| rows)
	})
	.unwrap();
}

/// A mortgage owing 30000000 on January 1 with one split payment before that,
/// and its 204000 bill due on the 1st.
fn home_at(rate: Option<i64>, change: impl FnOnce(&mut BudgetData)) -> Book {
	let mut book = Book::with("2026-12-02", |data| {
		add_loan(data, "home", OWED + 46_500, mortgage(rate));
		change(data);
	});
	record(&mut book, "2026-12-01", 204_000, 112_500, 45_000);
	book.add("home", &to_home(204_000, "2027-01-01"));
	book
}

fn home() -> Book {
	home_at(Some(450), |_| {})
}

fn split(interest: i64, escrow: i64, principal: i64) -> Vec<(String, i64)> {
	[
		("interest", interest),
		("escrow", escrow),
		("principal", principal),
	]
	.into_iter()
	.filter(|(_, amount)| *amount != 0)
	.map(|(name, amount)| (name.to_owned(), amount))
	.collect()
}

fn owed(book: &Book, loan: &str) -> i64 {
	-loans::balance_on(book.data(), &AccountId::new(loan), day("2099-01-01"))
		.unwrap()
		.minor()
}

#[test]
fn the_month_is_worked_out_to_the_cent_at_a_finer_rate() {
	assert_eq!(month_interest(cents(OWED), 4_625_000), cents(115_625));
	assert_eq!(month_interest(cents(29_956_625), 4_625_000), cents(115_458));
	assert_eq!(month_interest(cents(OWED), 4_500_000), cents(112_500));
}

#[test]
fn a_linked_bill_posts_interest_escrow_and_principal() {
	let mut book = home();
	book.run("2027-01-01");
	let january = book.posted("home", "2027-01-01").unwrap();
	assert_eq!(book.lines(&january), split(112_500, 45_000, 46_500));
	assert_eq!(book.row(&january).amount, cents(-204_000));
	assert!(book.row(&january).schedule.is_some());
	let lender = book.row(&january).payee.clone().unwrap();
	assert_eq!(book.data().payees[&lender].name, "First Lender");
	assert_eq!(owed(&book, "home"), OWED - 46_500);
	assert_eq!(book.paid_in("2027-01"), 204_000);

	let parts = book
		.data()
		.loan_payment_parts_for(&january, &AccountId::new("home"));
	assert_eq!(
		parts.iter().map(|(part, _)| *part).collect::<Vec<_>>(),
		[LoanPart::Interest, LoanPart::Escrow]
	);

	book.run("2027-02-01");
	let february = book.posted("home", "2027-02-01").unwrap();
	assert_eq!(book.lines(&february), split(112_326, 45_000, 46_674));
	book.undo();
	assert_eq!(owed(&book, "home"), OWED - 46_500);
	assert_eq!(book.posted("home", "2027-02-01"), None);
}

#[test]
fn mark_paid_writes_the_same_split_and_extra_goes_to_principal() {
	let mut book = home();
	book.today = day("2027-01-01");
	let id = book.pay("home", -204_000, "2027-01-01", ThatsAll);
	assert_eq!(book.lines(&id), split(112_500, 45_000, 46_500));
	book.undo();
	let id = book.pay("home", -250_000, "2027-01-01", ThatsAll);
	assert_eq!(book.lines(&id), split(112_500, 45_000, 92_500));
	assert_eq!(book.next("home"), "2027-01-01");
	book.run("2027-01-02");
	assert_eq!(
		book.waiting("home", "2027-02-01"),
		[("2027-02-01".to_owned(), 204_000)],
		"the next date stays due in full"
	);
}

#[test]
fn parts_of_a_date_add_up_to_one_payment() {
	let mut book = home();
	book.today = day("2027-01-01");
	let first = book.pay("home", -100_000, "2027-01-01", StillDue);
	let second = book.pay("home", -104_000, "2027-01-10", ThatsAll);
	assert_eq!(book.lines(&first), split(100_000, 0, 0));
	assert_eq!(book.lines(&second), split(12_500, 45_000, 46_500));

	let mut book = home();
	book.today = day("2027-01-25");
	book.run("2027-01-25");
	let early = book.pay("home", -130_000, "2027-01-25", StillDue);
	book.today = day("2027-02-01");
	let rest = book.pay("home", -74_000, "2027-02-01", ThatsAll);
	assert_eq!(book.lines(&early), split(112_326, 17_674, 0));
	assert_eq!(book.lines(&rest), split(0, 27_326, 46_674));
}

#[test]
fn a_part_entered_again_is_split_the_same_way() {
	let mut book = home();
	book.today = day("2027-01-01");
	let first = book.pay("home", -130_000, "2027-01-01", StillDue);
	assert_eq!(book.lines(&first), split(112_500, 17_500, 0));
	book.delete(&first);
	let again = book.pay("home", -130_000, "2027-01-01", StillDue);
	assert_eq!(book.lines(&again), split(112_500, 17_500, 0));
	let rest = book.pay("home", -74_000, "2027-01-01", ThatsAll);
	assert_eq!(book.lines(&rest), split(0, 27_500, 46_500));
}

#[test]
fn two_missed_dates_each_bring_their_own_interest_and_escrow() {
	let mut book = home();
	book.today = day("2027-02-01");
	assert_eq!(book.opening("home", "2027-02-01"), 408_000);
	let id = book.pay("home", -408_000, "2027-02-01", ThatsAll);
	assert_eq!(book.lines(&id), split(225_000, 90_000, 93_000));
	assert_eq!(book.next("home"), "2027-03-01");

	book.run("2027-03-01");
	let march = book.posted("home", "2027-03-01").expect("it posts");
	let interest = month_interest(cents(OWED - 93_000), 4_500_000).minor();
	assert_eq!(
		book.lines(&march),
		split(interest, 45_000, 204_000 - 45_000 - interest),
		"the row that paid two dates isn't the escrow pattern"
	);
}

#[test]
fn a_catch_up_paid_short_covers_every_dates_interest_first() {
	let mut book = home();
	book.today = day("2027-02-01");
	let id = book.pay("home", -300_000, "2027-02-01", StillDue);
	assert_eq!(book.lines(&id), split(225_000, 75_000, 0));
	let rest = book.pay("home", -108_000, "2027-02-02", ThatsAll);
	assert_eq!(book.lines(&rest), split(0, 15_000, 93_000));
}

#[test]
fn missed_dates_posted_on_their_own_see_each_other() {
	let mut book = home();
	book.run("2027-03-01");
	let rows: Vec<_> = ["2027-01-01", "2027-02-01", "2027-03-01"]
		.iter()
		.map(|date| book.lines(&book.posted("home", date).unwrap()))
		.collect();
	let third = month_interest(cents(OWED - 46_500 - 46_674), 4_500_000).minor();
	assert_eq!(
		rows,
		[
			split(112_500, 45_000, 46_500),
			split(112_326, 45_000, 46_674),
			split(third, 45_000, 159_000 - third)
		]
	);
}

#[test]
fn only_the_bill_paying_the_most_takes_interest() {
	let extra_first = |extra: &str| {
		let mut book = home();
		let mut of = to_home(20_000, extra);
		of.name = Some("extra".to_owned());
		book.add("extra", &of);
		book.run("2027-01-15");
		let date = extra;
		(
			book.lines(&book.posted("home", "2027-01-01").unwrap()),
			book.row(&book.posted("extra", date).unwrap()).clone(),
			book.lines(&book.posted("extra", date).unwrap()),
		)
	};
	for date in ["2026-12-20", "2027-01-01", "2027-01-15"] {
		let (home, extra, lines) = extra_first(date);
		assert_eq!(extra.amount, cents(-20_000));
		assert!(lines.is_empty(), "all principal is one plain transfer");
		assert_eq!(extra.payee, Some(PayeeId::new("to-home")));
		let interest = home[0].1;
		let base = if date < "2027-01-01" {
			OWED - 20_000
		} else {
			OWED
		};
		assert_eq!(interest, month_interest(cents(base), 4_500_000).minor());
		assert_eq!(home[1], ("escrow".to_owned(), 45_000));
	}
}

#[test]
fn two_equal_bills_on_one_loan_share_the_months_interest() {
	let mut book = Book::with("2026-12-02", |data| {
		let mut meta = mortgage(Some(450));
		meta.label = Some(AccountLabel::PersonalLoan.code().to_owned());
		add_loan(data, "home", OWED + 1, meta);
	});
	record(&mut book, "2026-12-01", 100_001, 100_000, 0);
	for (id, date) in [("one", "2027-01-05"), ("two", "2027-01-20")] {
		let mut of = to_home(100_000, date);
		of.name = Some(id.to_owned());
		book.add(id, &of);
	}
	book.run("2027-01-20");
	assert_eq!(
		book.lines(&book.posted("one", "2027-01-05").unwrap()),
		split(56_250, 0, 43_750)
	);
	assert_eq!(
		book.lines(&book.posted("two", "2027-01-20").unwrap()),
		split(56_250, 0, 43_750)
	);
}

#[test]
fn a_new_monthly_amount_waits_and_says_both_figures() {
	let mut book = home();
	book.run("2027-01-01");
	let id = veritas_domain::ScheduleId::new("home");
	book.act(|data, today, _| {
		veritas_session::bills::edit_bill(data, &id, &to_home(209_000, "2027-01-01"), today)
	})
	.unwrap();
	book.run("2027-02-01");
	assert_eq!(book.posted("home", "2027-02-01"), None);
	assert_eq!(
		book.wait("home"),
		Some(Wait::Amount {
			last: cents(204_000),
			now: cents(209_000)
		})
	);
	assert_eq!(book.left("home", "2027-02-01"), 209_000);
	assert!(book.post("home", true).is_err());

	let first = book.due("home", "2027-02-01")[0];
	let lines = [
		("interest", 112_326, Some(LoanPart::Interest)),
		("escrow", 50_000, Some(LoanPart::Escrow)),
		("principal", 46_674, None),
	]
	.map(|(category, amount, part)| PaidLine {
		amount: cents(-amount),
		payee: part.is_none().then(|| PayeeId::new("to-home")),
		category: Some(CategoryId::new(category)),
		notes: None,
		loan: Some(AccountId::new("home")),
		part,
	});
	let paid = book
		.send(
			"home",
			&PayRequest {
				occurrence: first.date,
				showed: first.left,
				amount: cents(-209_000),
				date: day("2027-02-01"),
				rest: ThatsAll,
				lines: Some(lines.to_vec()),
			},
		)
		.unwrap();
	assert_eq!(book.lines(&paid), split(112_326, 50_000, 46_674));
	book.run("2027-03-01");
	let march = book.posted("home", "2027-03-01").expect("it posts again");
	assert_eq!(book.lines(&march)[1], ("escrow".to_owned(), 50_000));
}

#[test]
fn extra_paid_last_time_waits_once() {
	let mut book = home();
	book.today = day("2027-01-01");
	book.pay("home", -250_000, "2027-01-01", ThatsAll);
	book.run("2027-02-01");
	assert_eq!(
		book.wait("home"),
		Some(Wait::Amount {
			last: cents(250_000),
			now: cents(204_000)
		})
	);
	let id = book.pay("home", -204_000, "2027-02-01", ThatsAll);
	assert_eq!(book.lines(&id)[1], ("escrow".to_owned(), 45_000));
	book.run("2027-03-01");
	assert!(book.posted("home", "2027-03-01").is_some());
}

#[test]
fn a_payment_closed_short_is_not_the_pattern() {
	let mut book = home();
	book.run("2027-01-01");
	book.today = day("2027-02-01");
	book.pay("home", -120_000, "2027-02-01", ThatsAll);
	book.run("2027-03-01");
	let march = book.posted("home", "2027-03-01").expect("it posts");
	assert_eq!(book.lines(&march)[1], ("escrow".to_owned(), 45_000));
}

#[test]
fn a_loans_first_payment_waits_for_the_person() {
	let mut book = Book::with("2027-01-01", |data| {
		add_loan(data, "home", OWED, mortgage(Some(450)));
	});
	book.add("home", &to_home(204_000, "2027-01-01"));
	book.run("2027-01-01");
	assert_eq!(book.posted("home", "2027-01-01"), None);
	assert_eq!(book.wait("home"), Some(Wait::FirstPayment));
	assert!(
		book.try_pay("home", -204_000, "2027-01-01", ThatsAll)
			.is_err(),
		"no envelope for the interest yet"
	);
}

#[test]
fn a_loan_with_no_rate_takes_the_last_payments_interest() {
	let mut book = home_at(None, |_| {});
	book.run("2027-01-01");
	let january = book.posted("home", "2027-01-01").unwrap();
	assert_eq!(book.lines(&january), split(112_500, 45_000, 46_500));

	let mut book = Book::with("2027-01-01", |data| {
		add_loan(
			data,
			"home",
			OWED,
			AccountMeta {
				label: Some(AccountLabel::AutoLoan.code().to_owned()),
				..AccountMeta::default()
			},
		);
	});
	book.add("home", &to_home(204_000, "2027-01-01"));
	assert_eq!(book.wait("home"), Some(Wait::FirstPayment));
}

#[test]
fn principal_needs_a_debt_paydown_envelope() {
	let mut book = home();
	let id = veritas_domain::ScheduleId::new("home");
	book.act(|data, today, _| {
		let wrong = Bill {
			category: Some(CategoryId::new("bills")),
			..to_home(204_000, "2027-01-01")
		};
		veritas_session::bills::edit_bill(data, &id, &wrong, today)
	})
	.unwrap();
	book.run("2027-01-01");
	assert_eq!(book.posted("home", "2027-01-01"), None);
	assert_eq!(book.wait("home"), Some(Wait::Envelope));
	assert!(
		book.try_pay("home", -204_000, "2027-01-01", ThatsAll)
			.is_err()
	);
}

#[test]
fn the_last_payment_is_what_is_owed_and_then_nothing_posts() {
	let mut book = Book::with("2026-12-02", |data| {
		add_loan(data, "home", 70_000, mortgage(Some(450)));
	});
	record(&mut book, "2026-12-01", 204_000, 139_000, 45_000);
	book.add("home", &to_home(204_000, "2027-01-01"));
	let interest = month_interest(cents(50_000), 4_500_000).minor();
	book.today = day("2027-01-01");
	assert_eq!(book.opening("home", "2027-01-01"), 95_000 + interest);
	book.run("2027-01-01");
	let last = book.posted("home", "2027-01-01").unwrap();
	assert_eq!(book.lines(&last), split(interest, 45_000, 50_000));
	assert_eq!(owed(&book, "home"), 0);
	assert_eq!(book.left("home", "2027-01-31"), 0);
	book.run("2027-02-01");
	assert_eq!(book.posted("home", "2027-02-01"), None);
	assert_eq!(book.wait("home"), Some(Wait::PaidOff));
	book.today = day("2027-02-01");
	assert!(book.post("home", true).is_err());
}

#[test]
fn a_mortgage_and_dues_give_extra_to_the_loan() {
	let build = |mortgage_first: bool| {
		let mut book = home_at(Some(450), |_| {});
		book.act(|data, _, _| {
			veritas_session::bills::delete_bill(data, &veritas_domain::ScheduleId::new("home"))
		})
		.unwrap();
		let loan = BillLine {
			payee: Some(PayeeId::new("to-home")),
			..line(None, "principal")
		};
		let dues = line(Some(30_000), "dues");
		let lines = if mortgage_first {
			[loan, dues]
		} else {
			[dues, loan]
		};
		book.add_lines(
			"both",
			&bill(exact(-234_000), monthly("2027-01-01")),
			&lines,
		);
		book.today = day("2027-01-01");
		book
	};
	let mut book = build(false);
	let id = book.pay("both", -250_000, "2027-01-01", ThatsAll);
	let mut lines = vec![("dues".to_owned(), 30_000)];
	lines.extend(split(112_500, 45_000, 62_500));
	assert_eq!(book.lines(&id), lines);
	let mut book = build(true);
	let id = book.pay("both", -200_000, "2027-01-01", ThatsAll);
	assert_eq!(book.lines(&id), split(112_500, 45_000, 42_500));
}

#[test]
fn borrowing_from_the_loan_is_never_read_as_a_payment() {
	let mut book = home();
	book.today = day("2026-12-20");
	book.act(|data, _, clock| {
		let draft = veritas_session::transactions::Draft {
			id: Some(TransactionId::new("drawn")),
			account: AccountId::new("checking"),
			date: day("2026-12-20"),
			amount: cents(1_000_000),
			payee: Some(PayeeId::new("to-home")),
			category: Some(CategoryId::new("principal")),
			notes: None,
			cleared: true,
			splits: Vec::new(),
		};
		let rules = veritas_rules::RuleBook::new(data);
		veritas_session::transactions::insert(data, &draft, Some(&rules), clock)
			.map(|planned| planned.rows)
	})
	.unwrap();
	let defaults =
		loans::payment_defaults(book.data(), &AccountId::new("home"), book.today).unwrap();
	assert_eq!(defaults.total, Some(cents(204_000)));
	assert_eq!(defaults.escrow, Some(cents(45_000)));
	book.run("2027-01-01");
	let january = book.posted("home", "2027-01-01").expect("it posts");
	let interest = month_interest(cents(OWED + 1_000_000), 4_500_000).minor();
	assert_eq!(
		book.lines(&january),
		split(interest, 45_000, 159_000 - interest)
	);
}
