//! docs/finance/loans.md LN-2 and LN-3: a bill that pays a loan writes its
//! interest, escrow and principal.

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

use book::{Book, add_loan, bill, cents, day, exact, line, monthly};
use veritas_domain::{
	AccountId, AccountLabel, AccountMeta, BudgetData, CategoryId, LoanPart, PayeeId, TransactionId,
};
use veritas_forecast::{FlowKind, Forecaster};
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

/// What the forecast expects of each date, as `(date, category, magnitude)`.
fn forecast(book: &Book, through: &str) -> Vec<(String, String, i64)> {
	Forecaster::new(book.data())
		.unwrap()
		.scheduled_flows(book.today, day(through))
		.unwrap()
		.flows
		.into_iter()
		.map(|flow| {
			let category = flow.category.map_or("none".to_owned(), |id| id.to_string());
			if category == "principal" {
				assert!(matches!(flow.kind, FlowKind::Transfer { .. }));
			}
			(flow.date.to_string(), category, flow.amount.minor().abs())
		})
		.collect()
}

fn posted(book: &Book) -> Vec<(String, String, i64)> {
	let mut rows = Vec::new();
	let mut payments: Vec<_> = book.data().bill_payments.values().collect();
	payments.sort_by_key(|payment| (payment.date, payment.bill.clone()));
	for payment in payments {
		let mut lines = book.lines(&payment.transaction);
		if lines.is_empty() {
			let row = book.row(&payment.transaction);
			let category = row.category.as_ref().unwrap().to_string();
			lines.push((category, row.amount.minor().abs()));
		}
		rows.extend(
			lines
				.into_iter()
				.map(|(category, amount)| (payment.date.to_string(), category, amount)),
		);
	}
	rows
}

#[test]
fn the_forecast_and_the_register_split_every_payment_the_same_way() {
	let mut book = home();
	let mut extra = to_home(20_000, "2027-01-15");
	extra.name = Some("a second".to_owned());
	book.add("second", &extra);
	let expected = forecast(&book, "2027-06-30");
	assert_eq!(expected.len(), 6 * 4);
	book.run("2027-06-30");
	assert_eq!(posted(&book), expected);

	let mut book = home_at(None, |_| {});
	let expected = forecast(&book, "2027-06-30");
	book.run("2027-06-30");
	assert_eq!(posted(&book), expected);
}

#[test]
fn the_forecast_ends_with_the_loan() {
	let mut book = Book::with("2026-12-02", |data| {
		add_loan(data, "home", 600_000, mortgage(Some(450)));
	});
	record(&mut book, "2026-12-01", 204_000, 2_250, 45_000);
	book.add("home", &to_home(204_000, "2027-01-01"));
	let expected = forecast(&book, "2027-12-31");
	book.run("2027-12-31");
	assert_eq!(posted(&book), expected);
	assert_eq!(owed(&book, "home"), 0);
}

#[test]
fn part_of_a_loan_date_in_a_bank_file_is_split_like_mark_paid() {
	let mut book = home();
	book.today = day("2027-01-05");
	book.pay("home", -100_000, "2027-01-01", StillDue);
	let mut file = book.bank_file(&[("2027-01-05", -104_000, "Servicer")]);
	let offers = book.offers(&file);
	assert_eq!(offers.len(), 1);
	file.choices = vec![veritas_session::import::Choice {
		row: 0,
		action: veritas_providers::RowAction::Add,
		toward: Some(veritas_session::bill_offers::TowardBill {
			bill: offers[0].bill.clone(),
			date: offers[0].date,
			rest: StillDue,
		}),
		existing: None,
	}];
	book.bus.perform(&file).unwrap();
	let paid = book
		.data()
		.bill_payments
		.keys()
		.find(|id| book.row(id).amount == cents(-104_000))
		.unwrap()
		.clone();
	assert_eq!(book.lines(&paid), split(12_500, 45_000, 46_500));
	assert_eq!(book.row(&paid).imported_payee.as_deref(), Some("Servicer"));
	assert_eq!(owed(&book, "home"), OWED - 46_500);
	assert_eq!(book.left("home", "2027-01-31"), 0);
	book.undo();
	assert_eq!(book.left("home", "2027-01-31"), 104_000);
}

#[test]
fn pointing_a_bill_at_its_loan_changes_no_past_row() {
	let mut book = Book::with("2026-12-01", |data| {
		add_loan(data, "home", OWED, mortgage(Some(450)));
	});
	let lender = Bill {
		payee: Some(PayeeId::new("payee")),
		category: Some(CategoryId::new("bills")),
		..to_home(204_000, "2026-12-01")
	};
	book.add("home", &lender);
	let id = veritas_domain::ScheduleId::new("home");
	let loan = AccountId::new("home");
	assert!(!loans::paid_outside(book.data(), &id, &loan));
	book.run("2026-12-01");
	let december = book.posted("home", "2026-12-01").unwrap();
	assert!(loans::paid_outside(book.data(), &id, &loan));
	let before = book.row(&december).clone();
	book.act(|data, today, _| {
		veritas_session::bills::edit_bill(data, &id, &to_home(204_000, "2026-12-01"), today)
	})
	.unwrap();
	assert_eq!(book.row(&december), &before);
	assert_eq!(owed(&book, "home"), OWED);

	book.run("2027-01-01");
	assert_eq!(book.wait("home"), Some(Wait::FirstPayment));
	record(&mut book, "2026-12-15", 204_000, 112_500, 45_000);
	book.run("2027-01-02");
	assert!(book.posted("home", "2027-01-01").is_some());

	book.act(|data, today, _| veritas_session::bills::edit_bill(data, &id, &lender, today))
		.unwrap();
	book.run("2027-02-01");
	let february = book.posted("home", "2027-02-01").unwrap();
	assert!(book.lines(&february).is_empty());
	assert_eq!(book.row(&february).category, Some(CategoryId::new("bills")));
}

#[test]
fn a_whole_transfer_actual_posted_is_passed_over() {
	let mut book = home();
	book.run("2027-01-01");
	let january = book.posted("home", "2027-01-01").unwrap();
	let mut data = book.data().clone();
	let date = day("2027-02-01");
	let (out, back) = (TransactionId::new("whole"), TransactionId::new("whole-leg"));
	let row = |id: &TransactionId, account: &str, amount, other: &TransactionId| {
		veritas_domain::Transaction {
			id: id.clone(),
			account: AccountId::new(account),
			date,
			amount: cents(amount),
			payee: Some(PayeeId::new(if amount < 0 {
				"to-home"
			} else {
				"to-checking"
			})),
			category: (amount < 0).then(|| CategoryId::new("principal")),
			split: veritas_domain::SplitRole::None,
			transfer: Some(other.clone()),
			schedule: Some(veritas_domain::ScheduleId::new("home")),
			..book.row(&january).clone()
		}
	};
	for row in [
		row(&out, "checking", -204_000, &back),
		row(&back, "home", 204_000, &out),
	] {
		data.transactions.insert(row.id.clone(), row);
	}
	data.schedules
		.get_mut(&veritas_domain::ScheduleId::new("home"))
		.unwrap()
		.next_date = Some(day("2027-03-01"));
	let mut book = Book::with("2027-03-01", |fresh| *fresh = data);
	book.run("2027-03-01");
	let march = book.posted("home", "2027-03-01").expect("it posts");
	assert_eq!(book.lines(&march)[1], ("escrow".to_owned(), 45_000));
}

#[test]
fn the_principals_envelope_is_funded_only_when_asked() {
	let mut book = home();
	book.today = day("2027-01-01");
	let id = veritas_domain::ScheduleId::new("home");
	let first = book.due("home", "2027-01-01")[0];
	let request = PayRequest {
		occurrence: first.date,
		showed: first.left,
		amount: cents(-204_000),
		date: first.date,
		rest: ThatsAll,
		lines: None,
	};
	let preview =
		veritas_session::bills::preview_pay(book.data(), &id, &request, book.today).unwrap();
	assert_eq!(preview.lines.len(), 3);
	assert_eq!(preview.funding.len(), 1);
	assert_eq!(preview.funding[0].asked, cents(46_500));
	assert_eq!(
		preview.funding[0].budgeted,
		cents(0),
		"nothing is left to budget"
	);
}

fn part(envelope: &str, amount: i64, part: Option<LoanPart>) -> PaidLine {
	PaidLine {
		amount: cents(-amount),
		payee: part.is_none().then(|| PayeeId::new("to-home")),
		category: Some(CategoryId::new(envelope)),
		notes: None,
		loan: Some(AccountId::new("home")),
		part,
	}
}

#[test]
fn a_prepaid_installment_is_recorded_as_the_statement_shows_and_skip_leaves_it() {
	let mut book = home();
	book.today = day("2027-01-01");
	let first = book.due("home", "2027-01-01")[0];
	let lines = [
		("interest", 231_083, Some(LoanPart::Interest)),
		("escrow", 90_000, Some(LoanPart::Escrow)),
		("principal", 86_917, None),
	];
	let request = PayRequest {
		occurrence: first.date,
		showed: first.left,
		amount: cents(-408_000),
		date: first.date,
		rest: ThatsAll,
		lines: Some(
			lines
				.iter()
				.map(|(envelope, amount, of)| part(envelope, *amount, *of))
				.collect(),
		),
	};
	let id = book.send("home", &request).unwrap();
	assert_eq!(book.lines(&id), split(231_083, 90_000, 86_917));
	assert_eq!(owed(&book, "home"), 29_913_083);

	book.run("2027-01-02");
	assert_eq!(book.next("home"), "2027-02-01");
	book.skip("home").unwrap();
	assert_eq!(book.next("home"), "2027-03-01");
	assert_eq!(book.waiting("home", "2027-02-28"), []);
	assert_eq!(book.lines(&id), split(231_083, 90_000, 86_917));
	book.run("2027-02-28");
	assert_eq!(owed(&book, "home"), 29_913_083);
}

#[test]
fn a_catch_up_on_a_bill_due_the_25th_brings_two_months_of_interest() {
	let mut book = Book::with("2026-12-26", |data| {
		add_loan(data, "home", OWED + 46_500, mortgage(Some(450)));
	});
	record(&mut book, "2026-12-25", 204_000, 112_500, 45_000);
	book.add("home", &to_home(204_000, "2027-01-25"));
	book.today = day("2027-02-25");
	assert_eq!(book.opening("home", "2027-02-25"), 408_000);
	let id = book.pay("home", -408_000, "2027-02-25", ThatsAll);
	assert_eq!(book.lines(&id), split(225_000, 90_000, 93_000));
}

#[test]
fn budgeting_the_principal_takes_what_to_budget_has_and_says_how_much() {
	for (to_budget, budgeted) in [
		(100_000, 46_500),
		(46_500, 46_500),
		(30_000, 30_000),
		(0, 0),
	] {
		let mut book = home();
		// December's 204000 was never budgeted, so it comes out of January.
		let income = 204_000 + to_budget;
		book.act(|data, _, clock| {
			let draft = veritas_session::transactions::Draft {
				id: Some(TransactionId::new("income")),
				account: AccountId::new("checking"),
				date: day("2027-01-01"),
				amount: cents(income),
				payee: Some(PayeeId::new("payee")),
				category: Some(CategoryId::new("pay")),
				notes: None,
				cleared: true,
				splits: Vec::new(),
			};
			let book = veritas_rules::RuleBook::new(data);
			veritas_session::transactions::add(data, &draft, &book, clock).map(|done| done.rows)
		})
		.unwrap();
		book.today = day("2027-01-01");
		let id = veritas_domain::ScheduleId::new("home");
		let first = book.due("home", "2027-01-01")[0];
		let request = PayRequest {
			occurrence: first.date,
			showed: first.left,
			amount: cents(-204_000),
			date: first.date,
			rest: ThatsAll,
			lines: None,
		};
		let preview =
			veritas_session::bills::preview_pay(book.data(), &id, &request, book.today).unwrap();
		assert_eq!(
			(preview.funding[0].asked, preview.funding[0].budgeted),
			(cents(46_500), cents(budgeted)),
			"{to_budget} left to budget"
		);
		book.act(|data, today, clock| {
			veritas_session::bills::pay_bill(data, &id, &request, true, today, clock)
		})
		.unwrap();
		let now = |book: &Book| {
			let month = veritas_domain::YearMonth::parse("2027-01").unwrap();
			book.data()
				.budget_cells
				.get(&(month, CategoryId::new("principal")))
				.map_or(0, |cell| cell.budgeted.minor())
		};
		assert_eq!(now(&book), budgeted);
		book.undo();
		assert_eq!(now(&book), 0, "undone with the payment");
		assert_eq!(owed(&book, "home"), OWED);
	}
}
