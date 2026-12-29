//! docs/finance/loans.md LN-5.10: a row a bill's own rule links pays only the
//! dates its amount covers, oldest first.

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

use book::{Book, Lent, about, bill, cents, day, exact, line, monthly};
use veritas_domain::{
	AccountId, AccountLabel, AccountMeta, CategoryId, LoanPart, PayeeId, Row, ScheduleId,
	SplitRole, Transaction, TransactionId,
};
use veritas_rules::Rest::StillDue;
use veritas_rules::{Bill, PaidLine, PayRequest, RuleBook, Wait};
use veritas_session::loans::{self, Parts, PaymentDraft};
use veritas_session::transactions::{self, Draft};

#[derive(Clone, Copy, Debug, PartialEq)]
enum From {
	Csv,
	Bank,
	Typed,
	/// Typed at an amount the bill's rule doesn't match, then linked.
	ByHand,
}

fn typed(book: &mut Book, (date, amount): (&str, i64), payee: &str) {
	let id = TransactionId::new(format!("typed-{date}-{amount}"));
	book.act(|data, _, clock| {
		let draft = Draft {
			id: Some(id.clone()),
			account: AccountId::new("checking"),
			date: day(date),
			amount: cents(amount),
			payee: Some(PayeeId::new(payee)),
			category: None,
			notes: None,
			cleared: true,
			splits: Vec::new(),
		};
		transactions::add(data, &draft, &RuleBook::new(data), clock).map(|done| done.rows)
	})
	.unwrap();
}

fn enter(book: &mut Book, bill: &str, rows: &[(&str, i64)], from: From) {
	match from {
		From::Csv => {
			let lines: String = rows
				.iter()
				.map(|(date, amount)| format!("{date},Payee,{}.00,Checking\n", amount / 100))
				.collect();
			let file = format!("Date,Payee,Amount,Account\n{lines}");
			let (import, _) = book.csv_file(&file, &["checking"]);
			book.import(&import).unwrap();
		}
		From::Bank => {
			let rows: Vec<_> = rows
				.iter()
				.map(|(date, amount)| (*date, *amount, "Payee"))
				.collect();
			let import = book.bank_file(&rows);
			book.import(&import).unwrap();
		}
		From::Typed => rows.iter().for_each(|row| typed(book, *row, "payee")),
		From::ByHand => {
			for (date, amount) in rows {
				typed(book, (date, *amount), "payee");
				let id = row_on(book, date);
				assert_eq!(book.row(&id).schedule, None);
				book.act(|data, _, _| {
					Ok(vec![Row::Transaction(Transaction {
						schedule: Some(ScheduleId::new(bill)),
						..data.transactions[&id].clone()
					})])
				})
				.unwrap();
			}
		}
	}
}

/// The latest top-level row on `date` in checking.
fn row_on(book: &Book, date: &str) -> TransactionId {
	book.data()
		.transactions
		.values()
		.filter(|row| !row.tombstone && row.date == day(date))
		.filter(|row| row.account.as_str() == "checking")
		.find(|row| !matches!(row.split, SplitRole::Child { .. }))
		.unwrap()
		.id
		.clone()
}

fn kept_id(book: &Book, date: &str) -> bool {
	book.row(&row_on(book, date)).schedule.is_some()
}

/// Rent of 150000 on the 1st, January to March missed.
fn rent() -> Book {
	let mut book = Book::new("2027-03-05");
	book.add_since(
		"2027-01-01",
		"rent",
		&bill(exact(-150_000), monthly("2027-01-01")),
	);
	book
}

fn waiting(book: &Book, bill: &str, through: &str) -> Vec<(String, i64)> {
	book.waiting(bill, through)
}

fn dates(waiting: &[(&str, i64)]) -> Vec<(String, i64)> {
	waiting
		.iter()
		.map(|(date, left)| ((*date).to_owned(), *left))
		.collect()
}

#[test]
fn one_payment_clears_the_oldest_date_wherever_it_comes_from() {
	for from in [From::Csv, From::Bank, From::Typed] {
		for (on, keeps) in [("2027-03-01", false), ("2027-01-01", true)] {
			let mut book = rent();
			enter(&mut book, "rent", &[(on, -150_000)], from);
			assert_eq!(
				waiting(&book, "rent", "2027-03-31"),
				dates(&[("2027-02-01", 150_000), ("2027-03-01", 150_000)]),
				"{from:?} on {on}"
			);
			assert_eq!(book.next("rent"), "2027-02-01");
			assert_eq!(kept_id(&book, on), keeps, "{from:?} on {on}");
			assert_eq!(book.paid_in(&on[..7]), 150_000);
			assert_eq!(book.data().bill_occurrences.len(), 0);
			book.undo();
			assert_eq!(book.left("rent", "2027-03-31"), 450_000);
			assert_eq!(book.next("rent"), "2027-01-01");
		}
	}
}

#[test]
fn a_larger_or_smaller_row_pays_by_its_amount() {
	let all: &[(&str, i64)] = &[];
	let cases = [
		(300_000, &[("2027-03-01", 150_000)][..], "2027-03-01", false),
		(
			225_000,
			&[("2027-02-01", 75_000), ("2027-03-01", 150_000)],
			"2027-03-01",
			false,
		),
		(
			100_000,
			&[
				("2027-01-01", 50_000),
				("2027-02-01", 150_000),
				("2027-03-01", 150_000),
			],
			"2027-02-01",
			false,
		),
		(450_000, all, "2027-04-01", true),
		(500_000, all, "2027-04-01", true),
	];
	for (amount, left, next, keeps) in cases {
		let mut book = rent();
		enter(&mut book, "rent", &[("2027-03-01", -amount)], From::ByHand);
		assert_eq!(
			waiting(&book, "rent", "2027-03-31"),
			dates(left),
			"{amount}"
		);
		assert_eq!(book.next("rent"), next, "{amount}");
		assert_eq!(kept_id(&book, "2027-03-01"), keeps, "{amount}");
		assert_eq!(book.paid_in("2027-03"), amount);
	}
}

#[test]
fn a_months_rows_each_pay_their_own_date_in_any_order() {
	let rows = [
		("2027-01-01", -150_000),
		("2027-02-01", -150_000),
		("2027-03-01", -150_000),
	];
	for order in [[0, 1, 2], [2, 1, 0], [1, 2, 0]] {
		for from in [From::Csv, From::Bank] {
			let mut book = rent();
			enter(&mut book, "rent", &order.map(|at| rows[at]), from);
			assert_eq!(waiting(&book, "rent", "2027-03-31"), []);
			assert_eq!(book.next("rent"), "2027-03-01");
			for (date, _) in rows {
				assert!(kept_id(&book, date), "{date}");
				assert_eq!(book.paid_in(&date[..7]), 150_000);
			}
			book.run("2027-03-05");
			assert_eq!(book.next("rent"), "2027-04-01");
		}
	}
}

#[test]
fn a_counted_row_follows_its_own_edits() {
	let mut book = rent();
	enter(&mut book, "rent", &[("2027-03-01", -150_000)], From::Bank);
	let id = row_on(&book, "2027-03-01");
	book.set_amount(&id, -300_000);
	assert_eq!(book.left("rent", "2027-03-31"), 300_000, "no new date");
	book.set_amount(&id, -90_000);
	assert_eq!(book.left("rent", "2027-03-31"), 360_000);
	book.undo();
	book.undo();

	for applied in [false, true] {
		book.act(|data, _, clock| {
			let mut draft = transactions::draft_of(data, &id)?;
			draft.notes = Some("March".to_owned());
			let rules = applied.then(|| RuleBook::new(data));
			transactions::edit(data, &id, &draft, rules.as_ref(), clock)
		})
		.unwrap();
		assert_eq!(book.row(&id).schedule, None, "rules applied: {applied}");
		assert_eq!(book.left("rent", "2027-03-31"), 300_000);
	}

	book.delete(&id);
	assert_eq!(book.left("rent", "2027-03-31"), 450_000);
	assert_eq!(book.next("rent"), "2027-02-01");
}

#[test]
fn with_one_date_waiting_a_linked_row_is_as_it_was() {
	for (amount, given) in [
		(exact(-150_000), -150_000),
		(about(-150_000), -141_000),
		(about(-150_000), -160_000),
	] {
		for from in [From::Csv, From::Bank, From::Typed] {
			let mut book = Book::new("2027-01-03");
			book.add_since("2027-01-01", "rent", &bill(amount, monthly("2027-01-01")));
			enter(&mut book, "rent", &[("2027-01-02", given)], from);
			assert!(book.data().bill_payments.is_empty());
			assert!(book.data().bill_occurrences.is_empty());
			assert_eq!(book.next("rent"), "2027-01-01");
			assert!(kept_id(&book, "2027-01-02"));
			assert_eq!(waiting(&book, "rent", "2027-01-31"), []);
		}
	}
}

/// Two dates waiting, January 1 and February 1, on February 3.
fn two(bill: &Bill) -> Book {
	let mut book = Book::new("2027-02-03");
	book.add_since("2027-01-01", "bill", bill);
	book
}

#[test]
fn an_about_bill_leaves_no_sliver_on_the_next_date() {
	let power = bill(about(-12_000), monthly("2027-01-01"));
	for (amount, from, left, next) in [
		(-12_500, From::Bank, 12_000, "2027-02-01"),
		(-11_500, From::Bank, 12_000, "2027-02-01"),
		(-24_000, From::ByHand, 0, "2027-03-01"),
	] {
		let mut book = two(&power);
		enter(&mut book, "bill", &[("2027-02-01", amount)], from);
		assert_eq!(book.left("bill", "2027-02-28"), left, "{amount}");
		assert_eq!(book.next("bill"), next, "{amount}");
		assert_eq!(kept_id(&book, "2027-02-01"), left == 0, "{amount}");
	}
}

#[test]
fn a_rest_or_an_own_amount_takes_what_it_needs() {
	let rent = bill(exact(-150_000), monthly("2027-01-01"));
	let mut book = two(&rent);
	book.give("bill", "2027-02-01", Some(120_000)).unwrap();
	enter(&mut book, "bill", &[("2027-02-01", -150_000)], From::Bank);
	assert_eq!(
		waiting(&book, "bill", "2027-02-28"),
		dates(&[("2027-02-01", 120_000)])
	);

	let mut book = Book::new("2027-01-01");
	book.add("bill", &rent);
	book.pay("bill", -90_000, "2027-01-01", StillDue);
	book.today = day("2027-02-03");
	enter(&mut book, "bill", &[("2027-02-01", -150_000)], From::Bank);
	assert_eq!(
		waiting(&book, "bill", "2027-02-28"),
		dates(&[("2027-02-01", 60_000)])
	);
	assert_eq!(book.next("bill"), "2027-03-01");
	assert!(kept_id(&book, "2027-02-01"));
}

#[test]
fn a_paycheck_that_comes_in_short_closes_its_date() {
	let mut book = two(&bill(about(240_000), monthly("2027-01-01")));
	enter(&mut book, "bill", &[("2027-02-01", 150_000)], From::ByHand);
	assert_eq!(
		waiting(&book, "bill", "2027-02-28"),
		dates(&[("2027-02-01", 240_000)])
	);
	assert_eq!(book.next("bill"), "2027-02-01");
	assert!(!kept_id(&book, "2027-02-01"));
}

#[test]
fn a_bill_with_lines_keeps_the_ones_its_rule_wrote() {
	let mut book = Book::new("2027-01-01");
	let phone = Bill {
		category: None,
		..bill(exact(-14_000), monthly("2027-01-01"))
	};
	book.add_lines(
		"bill",
		&phone,
		&[line(Some(6_000), "dues"), line(None, "bills")],
	);
	book.today = day("2027-02-03");
	enter(&mut book, "bill", &[("2027-02-01", -14_000)], From::Bank);
	let row = row_on(&book, "2027-02-01");
	assert_eq!(
		book.lines(&row),
		[("dues".to_owned(), 6_000), ("bills".to_owned(), 8_000)]
	);
	assert_eq!(book.left("bill", "2027-02-28"), 14_000);
}

/// A mortgage at 450 bps owing `left`, and its 204000 bill with January and
/// February missed.
fn missed_twice(left: i64) -> Book {
	let mut book = Book::with("2026-12-02", |data| {
		let meta = Lent {
			rate_bps: Some(450),
			meta: AccountMeta {
				label: Some(AccountLabel::Mortgage.code().to_owned()),
				lender: Some("First Lender".to_owned()),
				..AccountMeta::default()
			},
		};
		book::add_loan(data, "home", left + 46_500, meta);
	});
	let first = PaymentDraft {
		id: None,
		from: AccountId::new("checking"),
		loan: AccountId::new("home"),
		date: day("2026-12-01"),
		parts: Parts {
			total: cents(204_000),
			interest: cents(112_500),
			escrow: cents(45_000),
			fees: cents(0),
		},
		principal_category: CategoryId::new("principal"),
		interest_category: Some(CategoryId::new("interest")),
		escrow_category: Some(CategoryId::new("escrow")),
		fees_category: None,
		notes: None,
		cleared: true,
		fund_principal: false,
		sides: veritas_rules::Sides::new(),
	};
	book.act(|data, today, clock| {
		let rules = RuleBook::new(data);
		loans::record_payment(data, &first, &rules, today, clock).map(|(rows, _)| rows)
	})
	.unwrap();
	let mortgage = Bill {
		payee: Some(PayeeId::new("to-home")),
		category: Some(CategoryId::new("principal")),
		..bill(exact(-204_000), monthly("2027-01-01"))
	};
	book.add("bill", &mortgage);
	book.today = day("2027-02-03");
	book
}

/// What the loan's balance ends at, below 0 while it owes.
fn balance(book: &Book) -> i64 {
	loans::balance_on(book.data(), &AccountId::new("home"), day("2027-12-31"))
		.unwrap()
		.minor()
}

#[test]
fn a_linked_row_that_clears_the_loan_pays_both_missed_dates() {
	let mut book = missed_twice(40_000);
	typed(&mut book, ("2027-02-01", -130_300), "to-home");
	let id = row_on(&book, "2027-02-01");
	assert_eq!(book.row(&id).schedule, None);
	book.act(|data, _, _| {
		Ok(vec![Row::Transaction(Transaction {
			schedule: Some(ScheduleId::new("bill")),
			..data.transactions[&id].clone()
		})])
	})
	.unwrap();
	assert_eq!(balance(&book), 0, "{:?}", book.lines(&id));
	assert_eq!(book.left("bill", "2027-02-28"), 0);
}

#[test]
fn a_loans_row_is_split_for_the_date_it_pays() {
	let mut book = missed_twice(30_000_000);
	typed(&mut book, ("2027-02-01", -204_000), "to-home");

	let row = row_on(&book, "2027-02-01");
	let lines: Vec<(String, i64)> = [
		("interest", 112_500),
		("escrow", 45_000),
		("principal", 46_500),
	]
	.map(|(name, amount)| (name.to_owned(), amount))
	.to_vec();
	let mut written = book.lines(&row);
	written.sort_by_key(|(name, _)| lines.iter().position(|(line, _)| line == name));
	assert_eq!(written, lines);
	assert_eq!(balance(&book), -29_953_500);
	assert_eq!(book.left("bill", "2027-02-28"), 204_000);
	assert_eq!(book.next("bill"), "2027-02-01");
	assert!(!kept_id(&book, "2027-02-01"));
	book.undo();
	assert_eq!(balance(&book), -30_000_000);
	assert_eq!(book.left("bill", "2027-02-28"), 408_000);
}

/// A mortgage owing 18000000 with no rate, and the bill for 150000 that posts
/// to it on its own, January and February waiting.
fn mortgage_with_no_history() -> Book {
	let mut book = Book::with("2027-02-03", |data| {
		let meta = AccountMeta {
			label: Some(AccountLabel::Mortgage.code().to_owned()),
			..AccountMeta::default()
		};
		book::add_loan(data, "home", 18_000_000, meta);
	});
	let mortgage = Bill {
		payee: Some(PayeeId::new("to-home")),
		category: Some(CategoryId::new("principal")),
		posts_transaction: true,
		..bill(exact(-150_000), monthly("2027-01-01"))
	};
	book.add_since("2027-01-01", "home", &mortgage);
	book
}

fn owed_on_home(book: &Book) -> i64 {
	loans::balance_on(book.data(), &AccountId::new("home"), day("2027-12-31"))
		.unwrap()
		.minor()
}

/// What Mark Paid opens with: each part, its envelope and its amount.
fn opening(book: &Book, date: &str) -> Vec<(Option<LoanPart>, Option<CategoryId>, i64)> {
	let request = PayRequest {
		occurrence: day(date),
		showed: None,
		amount: cents(-150_000),
		date: day(date),
		rest: StillDue,
		lines: None,
		sides: veritas_rules::Sides::new(),
	};
	let bill = ScheduleId::new("home");
	veritas_session::bills::preview_pay(
		book.data(),
		&veritas_rules::LinkedRows::new(book.data()),
		&bill,
		&request,
		book.today,
	)
	.unwrap()
	.lines
	.into_iter()
	.map(|line| (line.part, line.category, line.amount.minor().abs()))
	.collect()
}

#[test]
fn a_row_nobody_could_divide_never_says_what_a_payment_is_made_of() {
	let mut book = mortgage_with_no_history();
	assert_eq!(book.wait("home"), Some(Wait::FirstPayment));
	let first = opening(&book, "2027-01-01");
	typed(&mut book, ("2027-02-01", -150_000), "to-home");
	let row = row_on(&book, "2027-02-01");
	assert!(book.lines(&row).is_empty(), "it stays one transfer");
	assert_eq!(book.left("home", "2027-02-28"), 150_000, "and pays January");
	assert_eq!(owed_on_home(&book), -17_850_000);

	assert_eq!(book.wait("home"), Some(Wait::FirstPayment));
	assert_eq!(opening(&book, "2027-02-01"), first, "Mark Paid still asks");
	book.run("2027-03-02");
	assert_eq!(book.posted("home", "2027-02-01"), None);
	assert_eq!(book.posted("home", "2027-03-01"), None);
	assert_eq!(
		owed_on_home(&book),
		-17_850_000,
		"nothing posts as all principal"
	);
	assert_eq!(book.left("home", "2027-03-31"), 300_000);
}

#[test]
fn a_payment_somebody_marked_as_all_principal_still_says_so() {
	let mut book = mortgage_with_no_history();
	book.today = day("2027-01-01");
	let line = PaidLine {
		payee: Some(PayeeId::new("to-home")),
		category: Some(CategoryId::new("principal")),
		amount: cents(-150_000),
		loan: Some(AccountId::new("home")),
		part: None,
		notes: None,
		estimate: false,
	};
	let request = PayRequest {
		occurrence: day("2027-01-01"),
		showed: None,
		amount: cents(-150_000),
		date: day("2027-01-01"),
		rest: StillDue,
		lines: Some(vec![line]),
		sides: veritas_rules::Sides::new(),
	};
	book.send("home", &request).unwrap();
	assert_eq!(book.wait("home"), None);
	book.run("2027-02-01");
	assert!(book.posted("home", "2027-02-01").is_some());
	assert_eq!(owed_on_home(&book), -17_700_000);
}
