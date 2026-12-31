//! docs/finance/loans.md LN-16: a bill whose payment is several lines.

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

use book::{Book, Lent, add_loan, bill, cents, day, exact, line, monthly};
use veritas_domain::{AccountLabel, AccountMeta, PayeeId, ScheduleId};
use veritas_rules::Rest::{StillDue, ThatsAll};
use veritas_rules::{BillLine, Wait, bill_lines};
use veritas_session::bills;

fn split(lines: &[(&str, i64)]) -> Vec<(String, i64)> {
	lines
		.iter()
		.map(|(category, amount)| ((*category).to_owned(), *amount))
		.collect()
}

/// Phone 6000 into dues, and the rest of 14000 into bills.
fn phone() -> Book {
	let mut book = Book::new("2027-01-01");
	let mut of = bill(exact(-14_000), monthly("2027-01-01"));
	of.posts_transaction = true;
	book.add_lines(
		"phone",
		&of,
		&[line(Some(6_000), "dues"), line(None, "bills")],
	);
	book
}

#[test]
fn a_bill_posts_its_lines_and_money_above_goes_to_the_rest() {
	let mut book = phone();
	let id = book.pay("phone", -14_550, "2027-01-01", ThatsAll);
	assert_eq!(book.lines(&id), split(&[("dues", 6_000), ("bills", 8_550)]));
	book.undo();
	book.run("2027-01-01");
	let id = book.posted("phone", "2027-01-01").unwrap();
	assert_eq!(book.lines(&id), split(&[("dues", 6_000), ("bills", 8_000)]));
	assert_eq!(book.row(&id).amount, cents(-14_000));
	assert_eq!(book.paid_in("2027-01"), 14_000);
}

#[test]
fn a_short_payment_fills_the_lines_in_order_whatever_becomes_of_the_rest() {
	for rest in [StillDue, ThatsAll] {
		let mut book = phone();
		let id = book.pay("phone", -5_000, "2027-01-01", rest);
		assert_eq!(book.lines(&id), split(&[("dues", 5_000)]), "{rest:?}");
	}
	let mut book = phone();
	book.pay("phone", -5_000, "2027-01-01", StillDue);
	let second = book.pay("phone", -4_000, "2027-01-02", StillDue);
	assert_eq!(
		book.lines(&second),
		split(&[("dues", 1_000), ("bills", 3_000)])
	);
	let third = book.pay("phone", -5_000, "2027-01-03", ThatsAll);
	assert_eq!(book.lines(&third), split(&[("bills", 5_000)]));
}

#[test]
fn a_dates_own_amount_moves_the_rest_and_waits_below_the_fixed_lines() {
	let mut book = phone();
	book.give("phone", "2027-01-01", Some(12_000)).unwrap();
	assert_eq!(book.wait("phone"), None);
	book.run("2027-01-01");
	let id = book.posted("phone", "2027-01-01").unwrap();
	assert_eq!(book.lines(&id), split(&[("dues", 6_000), ("bills", 6_000)]));

	let mut book = phone();
	book.give("phone", "2027-01-01", Some(5_000)).unwrap();
	assert_eq!(book.wait("phone"), Some(Wait::Lines));
	book.run("2027-01-01");
	assert_eq!(book.posted("phone", "2027-01-01"), None);
	assert_eq!(
		book.left("phone", "2027-01-31"),
		5_000,
		"it still shows as due"
	);
	assert!(book.post("phone", true).is_err());
	book.pay("phone", -5_000, "2027-01-01", ThatsAll);
	assert_eq!(book.left("phone", "2027-01-31"), 0);
}

#[test]
fn a_payment_of_two_dates_gives_each_its_lines() {
	let mut book = Book::new("2027-02-01");
	let today = std::mem::replace(&mut book.today, day("2027-01-01"));
	book.add_lines(
		"phone",
		&bill(exact(-14_000), monthly("2027-01-01")),
		&[line(Some(6_000), "dues"), line(None, "bills")],
	);
	book.today = today;
	let id = book.pay("phone", -21_000, "2027-02-01", StillDue);
	assert_eq!(
		book.lines(&id),
		split(&[("dues", 12_000), ("bills", 9_000)])
	);
	let rest = book.pay("phone", -7_000, "2027-02-01", StillDue);
	assert_eq!(book.lines(&rest), split(&[("bills", 7_000)]));
}

/// Loans A 30000 (the rest) and B 20000, no interest, in that order.
fn two_loans(owed_b: i64) -> Book {
	let zero = Lent {
		rate_bps: Some(0),
		meta: AccountMeta {
			label: Some(AccountLabel::StudentLoan.code().to_owned()),
			..AccountMeta::default()
		},
	};
	let mut book = Book::with("2027-01-01", |data| {
		add_loan(data, "a", 1_000_000, zero.clone());
		add_loan(data, "b", owed_b, zero.clone());
	});
	let to = |payee: &str, amount| BillLine {
		payee: Some(PayeeId::new(payee)),
		..line(amount, "principal")
	};
	let mut of = bill(exact(-50_000), monthly("2027-01-01"));
	of.posts_transaction = true;
	of.category = None;
	book.add_lines("loans", &of, &[to("to-a", None), to("to-b", Some(20_000))]);
	book
}

fn amounts(book: &Book, id: &veritas_domain::TransactionId) -> Vec<(String, i64)> {
	veritas_session::transactions::children(book.data(), id)
		.iter()
		.map(|line| {
			let payee = line.payee.as_ref().unwrap().to_string();
			(payee, line.amount.minor().abs())
		})
		.collect()
}

#[test]
fn a_loan_group_fills_its_loans_in_order_and_gives_extra_to_the_rest() {
	for (paid, a, b) in [
		(60_000, 40_000, 20_000),
		(50_000, 30_000, 20_000),
		(40_000, 30_000, 10_000),
		(50_001, 30_001, 20_000),
	] {
		let mut book = two_loans(1_000_000);
		let id = book.pay("loans", -paid, "2027-01-01", ThatsAll);
		assert_eq!(
			amounts(&book, &id),
			split(&[("to-a", a), ("to-b", b)]),
			"{paid} paid"
		);
	}
	let mut book = two_loans(1_000_000);
	let first = book.pay("loans", -35_000, "2027-01-01", StillDue);
	assert_eq!(
		amounts(&book, &first),
		split(&[("to-a", 30_000), ("to-b", 5_000)])
	);
	let second = book.pay("loans", -15_000, "2027-01-02", StillDue);
	assert_eq!(amounts(&book, &second), split(&[("to-b", 15_000)]));
}

#[test]
fn a_loan_group_posts_a_dates_lower_amount_in_order() {
	let mut book = two_loans(1_000_000);
	book.give("loans", "2027-01-01", Some(15_000)).unwrap();
	assert_eq!(book.wait("loans"), None);
	book.run("2027-01-01");
	let id = book.posted("loans", "2027-01-01").unwrap();
	assert_eq!(amounts(&book, &id), split(&[("to-a", 15_000)]));
}

#[test]
fn what_one_loan_does_not_take_goes_to_the_other() {
	let mut book = two_loans(5_000);
	assert_eq!(book.opening("loans", "2027-01-01"), 50_000);
	book.run("2027-01-01");
	let id = book.posted("loans", "2027-01-01").unwrap();
	assert_eq!(
		amounts(&book, &id),
		split(&[("to-a", 45_000), ("to-b", 5_000)])
	);
	book.run("2027-02-01");
	let id = book.posted("loans", "2027-02-01").unwrap();
	assert_eq!(amounts(&book, &id), split(&[("to-a", 50_000)]));
}

#[test]
fn a_line_to_a_loan_that_was_closed_is_left_out() {
	let mut book = two_loans(1_000_000);
	book.act(|data, _, _| {
		let account = veritas_domain::AccountId::new("b");
		Ok(vec![veritas_domain::Row::Account(
			veritas_domain::Account {
				closed: true,
				..data.accounts[&account].clone()
			},
		)])
	})
	.unwrap();
	book.run("2027-01-01");
	let id = book.posted("loans", "2027-01-01").unwrap();
	assert_eq!(amounts(&book, &id), split(&[("to-a", 50_000)]));
}

#[test]
fn a_loan_group_posts_less_at_the_end_and_then_nothing() {
	let zero = Lent {
		rate_bps: Some(0),
		meta: AccountMeta {
			label: Some(AccountLabel::StudentLoan.code().to_owned()),
			..AccountMeta::default()
		},
	};
	let mut book = Book::with("2027-01-01", |data| {
		add_loan(data, "a", 12_000, zero.clone());
		add_loan(data, "b", 5_000, zero.clone());
	});
	let to = |payee: &str, amount| BillLine {
		payee: Some(PayeeId::new(payee)),
		..line(amount, "principal")
	};
	let mut of = bill(exact(-50_000), monthly("2027-01-01"));
	of.posts_transaction = true;
	book.add_lines("loans", &of, &[to("to-a", None), to("to-b", Some(20_000))]);
	assert_eq!(book.opening("loans", "2027-01-01"), 17_000);
	book.run("2027-01-01");
	let id = book.posted("loans", "2027-01-01").unwrap();
	assert_eq!(book.row(&id).amount, cents(-17_000));
	assert_eq!(book.left("loans", "2027-01-31"), 0);
	book.run("2027-02-01");
	assert_eq!(book.posted("loans", "2027-02-01"), None);
	assert_eq!(book.wait("loans"), Some(Wait::PaidOff));
}

#[test]
fn saving_the_same_lines_keeps_the_rule_and_no_lines_makes_an_ordinary_bill() {
	let mut book = phone();
	let id = ScheduleId::new("phone");
	let stored = bill_lines(book.data(), &id).unwrap();
	assert_eq!(stored[0].amount, Some(cents(6_000)));
	assert_eq!(stored[1].amount, None);
	let rule = book.data().schedules[&id].rule.clone();
	let before = book.data().rules[&rule].actions_json.clone();
	let mut of = bill(exact(-14_000), monthly("2027-01-01"));
	of.posts_transaction = true;
	book.act(|data, today, _| {
		let rows = bills::edit_bill(data, &id, &of, today)?;
		bills::with_lines(data, &id, rows, &of, &stored)
	})
	.unwrap();
	assert_eq!(book.data().rules[&rule].actions_json, before);
	book.act(|data, today, _| {
		let rows = bills::edit_bill(data, &id, &of, today)?;
		bills::with_lines(data, &id, rows, &of, &[])
	})
	.unwrap();
	assert_eq!(bill_lines(book.data(), &id), None);
	let paid = book.pay("phone", -14_000, "2027-01-01", ThatsAll);
	assert_eq!(book.lines(&paid), split(&[]));
}

#[test]
fn percent_lines_from_actual_post_and_stay_as_they_were() {
	let book = phone();
	let id = ScheduleId::new("phone");
	let rule = book.data().schedules[&id].rule.clone();
	let mut data = book.data().clone();
	let stored = data.rules.get_mut(&rule).unwrap();
	stored.actions_json = stored.actions_json.replace(
		r#""value":-6000,"type":"number","options":{"method":"fixed-amount""#,
		r#""value":25,"type":"number","options":{"method":"fixed-percent""#,
	);
	let changed = stored.actions_json.clone();
	assert!(changed.contains("fixed-percent"));
	let mut book = Book::with("2027-01-01", |fresh| *fresh = data);
	assert_eq!(bill_lines(book.data(), &id), None);
	book.run("2027-01-01");
	let posted = book.posted("phone", "2027-01-01").unwrap();
	assert_eq!(
		book.lines(&posted),
		split(&[("dues", 3_500), ("bills", 10_500)])
	);
	let mut of = bill(exact(-16_000), monthly("2027-01-01"));
	of.posts_transaction = true;
	book.act(|data, today, _| bills::edit_bill(data, &id, &of, today))
		.unwrap();
	assert_eq!(book.data().rules[&rule].actions_json, changed);
}

#[test]
fn lines_need_one_that_takes_the_rest_and_no_more_than_the_bill() {
	let mut book = Book::new("2027-01-01");
	let of = bill(exact(-14_000), monthly("2027-01-01"));
	let id = ScheduleId::new("phone");
	for lines in [
		vec![line(Some(6_000), "dues"), line(Some(8_000), "bills")],
		vec![line(None, "dues"), line(None, "bills")],
		vec![line(Some(0), "dues"), line(None, "bills")],
		vec![line(Some(14_001), "dues"), line(None, "bills")],
	] {
		let saved = book.act(|data, today, _| {
			let rows = bills::create_bill(data, &id, &of, today)?;
			bills::with_lines(data, &id, rows, &of, &lines)
		});
		assert!(saved.is_err(), "{lines:?}");
	}
}
