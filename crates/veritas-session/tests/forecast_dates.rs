//! docs/finance/forecasting.md FC-2: the forecast counts the dates the Bills
//! page calls unpaid, and the bill payments entered ahead of today, once each.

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

use book::{Book, add_loan, bill, cents, day, exact, monthly};
use veritas_domain::{
	AccountId, AccountLabel, AccountMeta, CategoryId, Money, PayeeId, Row, ScheduleId, SplitRole,
	Transaction, TransactionId,
};
use veritas_forecast::{Forecaster, KnownFlow, Projection};
use veritas_rules::Rest::ThatsAll;
use veritas_rules::{Bill, BillDate};

/// A row linked to `bill` with no payment record, as Actual writes one.
fn link(book: &mut Book, bill: &str, account: &str, amount: i64, date: &str) {
	let row = Transaction {
		id: TransactionId::new(format!("{bill}-{date}")),
		account: AccountId::new(account),
		date: day(date),
		amount: cents(amount),
		payee: Some(PayeeId::new("payee")),
		category: Some(CategoryId::new(if amount > 0 { "pay" } else { "bills" })),
		notes: None,
		cleared: false,
		reconciled: false,
		split: SplitRole::None,
		transfer: None,
		schedule: Some(ScheduleId::new(bill)),
		starting_balance: false,
		sort_order: 1.0,
		imported_payee: None,
		tombstone: false,
		split_error: None,
	};
	book.found(|_| vec![Row::Transaction(row.clone())]);
}

/// A pair of rows moving `amount` from checking to a loan, linked to
/// `bill` with no payment record.
fn link_loan_payment(book: &mut Book, bill: &str, loan: &str, amount: i64, date: &str) {
	link(book, bill, "checking", -amount, date);
	let from = TransactionId::new(format!("{bill}-{date}"));
	let to = TransactionId::new(format!("{bill}-{date}-loan"));
	book.found(|data| {
		let mut out = data.transactions[&from].clone();
		out.payee = Some(PayeeId::new(format!("to-{loan}")));
		out.category = Some(CategoryId::new("principal"));
		out.transfer = Some(to.clone());
		let mut arrives = out.clone();
		arrives.id = to.clone();
		arrives.account = AccountId::new(loan);
		arrives.amount = cents(amount);
		arrives.payee = Some(PayeeId::new("to-checking"));
		arrives.category = None;
		arrives.transfer = Some(from.clone());
		vec![Row::Transaction(out), Row::Transaction(arrives)]
	});
}

fn flows(book: &Book, through: &str) -> Vec<KnownFlow> {
	Forecaster::new(book.data())
		.unwrap()
		.scheduled_flows(book.today, day(through))
		.unwrap()
		.flows
}

fn of(book: &Book, bill: &str, through: &str) -> Vec<(String, i64)> {
	flows(book, through)
		.iter()
		.filter(|flow| flow.schedule == Some(ScheduleId::new(bill)))
		.map(|flow| (flow.date.to_string(), flow.amount.minor()))
		.collect()
}

fn dates(waiting: &[(&str, i64)]) -> Vec<(String, i64)> {
	waiting
		.iter()
		.map(|(date, amount)| ((*date).to_owned(), *amount))
		.collect()
}

fn projection(book: &Book) -> Projection {
	let forecaster = Forecaster::new(book.data()).unwrap();
	let through = Forecaster::horizon_end(book.today).unwrap();
	let known = forecaster
		.scheduled_flows(book.today, through)
		.unwrap()
		.flows;
	forecaster.project(book.today, &known, None).unwrap()
}

/// `(checking, savings, net worth)` at the end of each of the next months.
fn month_ends(book: &Book, count: usize) -> Vec<(i64, i64, i64)> {
	let projection = projection(book);
	let held = |balances: &std::collections::BTreeMap<AccountId, Money>, id: &str| {
		balances
			.get(&AccountId::new(id))
			.map_or(0, |held| held.minor())
	};
	projection
		.months
		.iter()
		.take(count)
		.map(|month| {
			(
				held(&month.balances, "checking"),
				held(&month.balances, "savings"),
				month.net_worth.minor(),
			)
		})
		.collect()
}

fn opening(book: &mut Book, amount: i64) {
	link(book, "opening", "checking", amount, "2026-12-31");
	book.found(|data| {
		let mut row = data.transactions[&TransactionId::new("opening-2026-12-31")].clone();
		row.schedule = None;
		row.category = None;
		row.starting_balance = true;
		vec![Row::Transaction(row)]
	});
}

// The worked example, "FC-2 Paid dates and payments entered ahead".
#[test]
fn a_paid_date_is_counted_once_before_the_daily_run_moves_it() {
	let mut book = Book::new("2026-12-31");
	opening(&mut book, 500_000);
	book.add("rent", &bill(exact(-150_000), monthly("2027-01-01")));
	book.add("pay", &bill(exact(240_000), monthly("2027-01-01")));
	book.add("electric", &bill(exact(-9_000), monthly("2027-01-05")));
	link(&mut book, "rent", "checking", -150_000, "2026-12-31");
	link(&mut book, "pay", "checking", 240_000, "2026-12-31");
	book.post("electric", false).unwrap();
	assert_eq!(book.next("rent"), "2027-01-01", "the run hasn't moved it");
	assert_eq!(book.next("electric"), "2027-02-05");

	assert_eq!(
		of(&book, "rent", "2027-02-28"),
		dates(&[("2027-02-01", -150_000)])
	);
	assert_eq!(
		of(&book, "pay", "2027-02-28"),
		dates(&[("2027-02-01", 240_000)])
	);
	assert_eq!(
		of(&book, "electric", "2027-02-28"),
		dates(&[("2027-01-05", -9_000), ("2027-02-05", -9_000)])
	);
	let checking: Vec<i64> = month_ends(&book, 3).iter().map(|month| month.0).collect();
	assert_eq!(checking, [590_000, 581_000, 662_000]);
}

#[test]
fn dates_the_daily_run_will_drop_are_left_out() {
	for (posts, expected) in [
		(false, dates(&[("2027-01-10", -5_000)])),
		(
			true,
			dates(&[
				("2026-11-10", -5_000),
				("2026-12-10", -5_000),
				("2027-01-10", -5_000),
			]),
		),
	] {
		let mut book = Book::new("2026-12-28");
		let gym = Bill {
			posts_transaction: posts,
			..bill(exact(-5_000), monthly("2026-10-10"))
		};
		book.add_since("2026-10-01", "gym", &gym);
		link(&mut book, "gym", "checking", -5_000, "2026-10-10");
		assert_eq!(
			of(&book, "gym", "2027-01-31"),
			expected,
			"auto-post {posts}"
		);
	}
}

#[test]
fn a_loan_whose_schedule_is_paid_is_not_paid_again_from_its_own_day() {
	let mut book = Book::with("2026-12-28", |data| {
		let meta = AccountMeta {
			label: Some(AccountLabel::AutoLoan.code().to_owned()),
			loan_payment: Some(cents(35_000)),
			loan_payment_day: Some(30),
			..AccountMeta::default()
		};
		add_loan(data, "car", 900_000, meta);
	});
	let car = Bill {
		payee: Some(PayeeId::new("to-car")),
		category: Some(CategoryId::new("principal")),
		..bill(exact(-35_000), BillDate::Once(day("2026-12-30")))
	};
	book.add("car", &car);
	link_loan_payment(&mut book, "last-month", "car", 35_000, "2026-11-30");
	let after = [
		("2027-01-30", -35_000),
		("2027-02-28", -35_000),
		("2027-03-30", -35_000),
	];
	let mut before = vec![("2026-12-30", -35_000)];
	before.extend(after);
	let all = |book: &Book| -> Vec<(String, i64)> {
		let flows = flows(book, "2027-03-31").into_iter();
		flows
			.map(|flow| (flow.date.to_string(), flow.amount.minor()))
			.collect()
	};
	assert_eq!(all(&book), dates(&before));
	link_loan_payment(&mut book, "car", "car", 35_000, "2026-12-28");
	assert_eq!(all(&book), dates(&after));
}

#[test]
fn a_transfer_entered_ahead_moves_each_account_once() {
	let mut book = Book::new("2026-12-31");
	opening(&mut book, 500_000);
	let save = Bill {
		payee: Some(PayeeId::new("to-savings")),
		category: None,
		..bill(exact(-30_000), monthly("2027-01-05"))
	};
	book.add("save", &save);
	book.pay("save", -30_000, "2027-01-04", ThatsAll);
	assert_eq!(
		of(&book, "save", "2027-02-28"),
		dates(&[("2027-01-04", -30_000), ("2027-02-05", -30_000)])
	);
	assert_eq!(
		month_ends(&book, 3),
		[
			(500_000, 0, 500_000),
			(470_000, 30_000, 500_000),
			(440_000, 60_000, 500_000)
		]
	);
}

#[test]
fn a_transfer_whose_other_side_is_already_in_only_moves_the_side_to_come() {
	let mut book = Book::new("2026-12-31");
	opening(&mut book, 500_000);
	let save = Bill {
		payee: Some(PayeeId::new("to-savings")),
		category: None,
		..bill(exact(-30_000), monthly("2027-01-05"))
	};
	book.add("save", &save);
	let row = book.pay("save", -30_000, "2027-01-04", ThatsAll);
	book.found(|data| {
		let other = data.transactions[&row].transfer.clone().unwrap();
		let mut arrived = data.transactions[&other].clone();
		arrived.date = day("2026-12-30");
		vec![Row::Transaction(arrived)]
	});
	assert_eq!(month_ends(&book, 2)[1], (470_000, 30_000, 500_000));
}

// FC-2: a bill posts nothing once nothing is owed, and the forecast agrees.
#[test]
fn a_loan_paid_off_ahead_still_owes_interest_only_when_no_bill_pays_it() {
	for (has_bill, owes) in [(false, vec![("2027-01-15", -188)]), (true, vec![])] {
		let mut book = Book::with("2026-12-28", |data| {
			let meta = AccountMeta {
				label: Some(AccountLabel::AutoLoan.code().to_owned()),
				loan_payment: Some(cents(35_000)),
				loan_payment_day: Some(15),
				..AccountMeta::default()
			};
			let rate_bps = Some(450);
			add_loan(data, "car", 85_000, book::Lent { meta, rate_bps });
		});
		let car = Bill {
			payee: Some(PayeeId::new("to-car")),
			category: Some(CategoryId::new("principal")),
			..bill(exact(-35_000), monthly("2027-01-15"))
		};
		if has_bill {
			book.add("car", &car);
		}
		link_loan_payment(&mut book, "car", "car", 35_000, "2026-12-15");
		link_loan_payment(&mut book, "extra", "car", 50_000, "2027-01-10");
		let after: Vec<(String, i64)> = flows(&book, "2027-03-31")
			.iter()
			.filter(|flow| flow.date > day("2027-01-10"))
			.map(|flow| (flow.date.to_string(), flow.amount.minor()))
			.collect();
		assert_eq!(after, dates(&owes), "paid by a bill: {has_bill}");
	}
}

// FC-2 "Double counting": one-time income is tested the way a one-time bill is.
#[test]
fn one_time_money_beside_the_same_money_typed_by_hand_may_be_counted_twice() {
	for (sign, category) in [(1, "pay"), (-1, "bills")] {
		let warned = |amount: i64| {
			let mut book = Book::new("2026-12-28");
			opening(&mut book, 5_000_000);
			for month in 1..=12 {
				let on = format!("2026-{month:02}-05");
				link(&mut book, "typed", "checking", sign * 200_000, &on);
				book.found(|data| {
					let mut row =
						data.transactions[&TransactionId::new(format!("typed-{on}"))].clone();
					row.schedule = None;
					vec![Row::Transaction(row)]
				});
			}
			book.add(
				"once",
				&bill(exact(sign * amount), BillDate::Once(day("2026-12-30"))),
			);
			projection(&book).possible_double_counts
		};
		assert_eq!(warned(200_000), [CategoryId::new(category)]);
		assert_eq!(
			warned(400_000),
			[CategoryId::new(category)],
			"half is enough"
		);
		assert_eq!(warned(400_001), []);
	}
}

// FC-1: only an active, repeating paycheck stands in for its category's baseline.
#[test]
fn one_time_income_adds_to_the_income_typed_by_hand() {
	let mut book = Book::new("2026-12-28");
	opening(&mut book, 500_000);
	for month in 1..=12 {
		let on = format!("2026-{month:02}-05");
		link(&mut book, "side", "checking", 200_000, &on);
		book.found(|data| {
			let mut row = data.transactions[&TransactionId::new(format!("side-{on}"))].clone();
			row.schedule = None;
			vec![Row::Transaction(row)]
		});
	}
	let before = month_ends(&book, 12);
	assert_eq!(before[12 - 1].0 - before[0].0, 11 * 200_000);

	let gift = bill(exact(80_000), BillDate::Once(day("2026-12-30")));
	book.add("gift", &gift);
	let with_gift: Vec<i64> = before.iter().map(|month| month.0 + 80_000).collect();
	let checking =
		|book: &Book| -> Vec<i64> { month_ends(book, 12).iter().map(|month| month.0).collect() };
	assert_eq!(checking(&book), with_gift, "still to come");
	link(&mut book, "gift", "checking", 80_000, "2026-12-30");
	assert_eq!(checking(&book), with_gift, "entered ahead");
	book.found(|data| {
		let mut done = data.schedules[&ScheduleId::new("gift")].clone();
		done.completed = true;
		vec![Row::Schedule(done)]
	});
	assert_eq!(checking(&book), with_gift, "completed");
}
