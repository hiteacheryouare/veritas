//! docs/finance/interest.md INT-4 and loans.md LN-14: what a payment to a loan
//! with tracked interest is made of, whichever way it is made.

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

use std::collections::BTreeMap;

use book::{Book, Lent, add_loan, bill, cents, day, exact, monthly};
use veritas_domain::{
	AccountId, AccountInterest, AccountLabel, AccountMeta, AccountRate, AddedInterest, BudgetData,
	CategoryId, InterestKind, InterestPeriod, InterestSpan, LOAN_INTEREST_NOTE, LoanMethod,
	LoanPart, PayeeId, PeriodStatus, Row, ScheduleId, SpanReason, SplitRole, TransactionId,
	day_after,
};
use veritas_forecast::{FlowKind, Forecaster};
use veritas_rules::Rest::{StillDue, ThatsAll};
use veritas_rules::{
	Bill, BillDate, Frequency, LinkedRows, PayRequest, Repeat, RepeatEnd, Wait, WeekendMove,
};
use veritas_session::interest::{self, CountedElsewhere};
use veritas_session::loans::{self, Parts, PaymentDraft};
use veritas_session::transactions::{self, Draft, Line};

const OWED: i64 = 30_000_000;

fn labeled(label: AccountLabel) -> Lent {
	Lent {
		meta: AccountMeta {
			label: Some(label.code().to_owned()),
			lender: Some("First Lender".to_owned()),
			..AccountMeta::default()
		},
		rate_bps: None,
	}
}

fn track(data: &mut BudgetData, loan: &str, method: LoanMethod, due: u8, from: &str, rate_e8: i64) {
	let account = AccountId::new(loan);
	let rate = AccountRate::first(account.clone(), rate_e8);
	data.account_rates.insert(rate.key(), rate);
	data.account_interest.insert(
		account.clone(),
		AccountInterest {
			account,
			active: true,
			kind: InterestKind::Loan {
				method,
				added: AddedInterest::Simple,
			},
			interest_day: due,
			accrue_from: day(from),
			periods_from: day(from),
			unpaid_asked_on: None,
			rate_check_months: None,
			rate_confirmed_on: None,
			remind_on: None,
			known_balance: None,
			earlier_balance: None,
			last_paid: None,
			first_due: None,
			included_through: None,
			set_up_paid: None,
		},
	);
}

fn pause(data: &mut BudgetData, loan: &str, from: &str, until: Option<&str>) {
	let span = InterestSpan {
		account: AccountId::new(loan),
		from: day(from),
		until: until.map(day),
		capitalizes_on: None,
		reason: SpanReason::NotPaying,
		asked_paying: false,
	};
	put_span(data, span);
}

fn to(loan: &str, amount: i64, date: BillDate) -> Bill {
	Bill {
		payee: Some(PayeeId::new(format!("to-{loan}"))),
		category: Some(CategoryId::new("principal")),
		posts_transaction: true,
		..bill(exact(-amount), date)
	}
}

/// A payment written with the loan's own Record payment.
fn draft_payment(loan: &str, date: &str, total: i64, interest: i64, escrow: i64) -> PaymentDraft {
	PaymentDraft {
		id: None,
		from: AccountId::new("checking"),
		loan: AccountId::new(loan),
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
		sides: veritas_rules::Sides::new(),
	}
}

fn record(book: &mut Book, loan: &str, date: &str, total: i64, interest: i64, escrow: i64) {
	save(book, &draft_payment(loan, date, total, interest, escrow));
}

fn save(book: &mut Book, draft: &PaymentDraft) {
	book.act(|data, _, clock| {
		let book = veritas_rules::RuleBook::new(data);
		loans::record_payment(data, draft, &book, day("2027-12-31"), clock).map(|(rows, _)| rows)
	})
	.unwrap();
}

/// A payment as its form opens, ready to change.
fn draft_of(book: &Book, payment: &TransactionId) -> Draft {
	let row = book.row(payment);
	let lines = transactions::children(book.data(), payment);
	Draft {
		id: None,
		account: row.account.clone(),
		date: row.date,
		amount: row.amount,
		payee: row.payee.clone(),
		category: None,
		notes: None,
		cleared: false,
		splits: lines
			.into_iter()
			.map(|line| Line {
				id: Some(line.id.clone()),
				amount: line.amount,
				payee: line.payee.clone(),
				category: line.category.clone(),
				notes: None,
			})
			.collect(),
	}
}

fn new_line(payee: Option<&str>, category: Option<&str>) -> Line {
	Line {
		id: None,
		amount: cents(-5_000),
		payee: payee.map(PayeeId::new),
		category: category.map(CategoryId::new),
		notes: None,
	}
}

/// INT-4.1b, for a payment that may hold interest for a loan whose interest is
/// being added.
#[test]
fn a_payments_interest_is_warned_about_only_for_the_loan_it_is_for() {
	let mut book = home(|data| {
		add_loan(data, "car", 2_000_000, labeled(AccountLabel::AutoLoan));
		let method = LoanMethod::Daily365;
		track(data, "car", method, 10, "2027-01-10", 7_250_000);
		pause(data, "car", "2027-02-01", None);
		let merged = CategoryId::new("merged");
		data.category_mapping
			.insert(merged, CategoryId::new("interest"));
	});
	let february = interest::daily(book.data(), day("2027-02-15"), 1.0).unwrap();
	assert_eq!(february.added.ends, [day("2027-02-10")]);
	book.act(|_, _, _| Ok(february.booked.clone())).unwrap();
	let mut paid = |loan: &str, date: &str, total, interest, escrow| {
		let before: Vec<_> = book.data().transactions.keys().cloned().collect();
		record(&mut book, loan, date, total, interest, escrow);
		let mut rows = book.data().transactions.values();
		let new = rows.find(|row| {
			!before.contains(&row.id)
				&& row.account.as_str() == "checking"
				&& !matches!(row.split, SplitRole::Child { .. })
		});
		new.unwrap().id.clone()
	};
	let to_home = paid("home", "2027-02-15", 204_000, 115_625, 45_000);
	let to_car = paid("car", "2027-02-16", 14_000, 12_000, 0);
	let all_interest = paid("car", "2027-02-17", 12_000, 12_000, 0);
	let with_escrow = paid("car", "2027-02-18", 4_000, 0, 3_000);
	let asks = |draft: &Draft, editing: Option<&TransactionId>| {
		let found = interest::counted_elsewhere(book.data(), draft, editing).unwrap();
		found.map(|found| match found {
			CountedElsewhere::Added { interest, twice } => {
				assert_eq!(twice.through, day("2027-02-10"));
				(interest.minor(), twice.amount.minor())
			}
			CountedElsewhere::InPayments => panic!("it's a payment"),
		})
	};

	let mut both = draft_of(&book, &to_home);
	both.splits.push(new_line(Some("to-car"), None));
	assert_eq!(asks(&both, Some(&to_home)), None, "it's the mortgage's");
	assert_eq!(
		asks(&draft_of(&book, &to_car), Some(&to_car)),
		Some((12_000, 12_000))
	);
	let whole = draft_of(&book, &all_interest);
	assert_eq!(asks(&whole, Some(&all_interest)), Some((12_000, 10_712)));
	let mut escrow = draft_of(&book, &with_escrow);
	for line in &mut escrow.splits {
		if line.category.is_some() && line.amount == cents(-3_000) {
			line.category = Some(CategoryId::new("interest"));
		}
	}
	assert_eq!(asks(&escrow, Some(&with_escrow)), None, "it's escrow");

	let mut typed = |lines: Vec<Line>| {
		escrow.splits = lines;
		asks(&escrow, None)
	};
	let car = || new_line(Some("to-car"), None);
	let interest = || new_line(None, Some("interest"));
	assert_eq!(typed(vec![car(), interest()]), Some((5_000, 4_603)));
	assert_eq!(
		typed(vec![car(), new_line(None, Some("merged"))]),
		Some((5_000, 4_603))
	);
	assert_eq!(typed(vec![car(), new_line(None, Some("escrow"))]), None);
	let home = new_line(Some("to-home"), None);
	assert_eq!(typed(vec![car(), home, interest()]), None);
}

/// A mortgage due on the 1st that owes 30000000 once December is paid, tracked
/// from the day after.
fn home(change: impl FnOnce(&mut BudgetData)) -> Book {
	let mut book = Book::with("2026-12-02", |data| {
		add_loan(data, "home", OWED + 43_375, labeled(AccountLabel::Mortgage));
		track(
			data,
			"home",
			LoanMethod::Monthly,
			1,
			"2026-12-02",
			4_625_000,
		);
		change(data);
	});
	record(&mut book, "home", "2026-12-01", 204_000, 115_625, 45_000);
	book
}

fn home_due(amount: i64, date: BillDate) -> Book {
	let mut book = home(|_| {});
	book.add("home", &to("home", amount, date));
	book
}

/// A car loan paid on the 10th that owes 2000000 once January is paid.
fn car() -> Book {
	car_with(|_| {})
}

fn car_with(change: impl FnOnce(&mut BudgetData)) -> Book {
	let mut book = Book::with("2027-01-10", |data| {
		add_loan(data, "car", 2_032_685, labeled(AccountLabel::AutoLoan));
		track(
			data,
			"car",
			LoanMethod::Daily365,
			10,
			"2027-01-10",
			7_250_000,
		);
		change(data);
	});
	record(&mut book, "car", "2027-01-10", 45_000, 12_315, 0);
	book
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

fn preview(book: &Book, bill: &str, amount: i64, on: &str) -> Vec<(String, i64)> {
	let first = book.due(bill, on)[0];
	let request = PayRequest {
		occurrence: first.date,
		showed: first.left,
		amount: cents(-amount),
		date: day(on),
		rest: StillDue,
		lines: None,
		sides: veritas_rules::Sides::new(),
	};
	veritas_session::bills::preview_pay(
		book.data(),
		&LinkedRows::new(book.data()),
		&ScheduleId::new(bill),
		&request,
		book.today,
	)
	.unwrap()
	.lines
	.iter()
	.map(|line| {
		let part = line.part.map_or("principal", |part| part.stored());
		(part.to_owned(), line.amount.minor().abs())
	})
	.collect()
}

fn interest_of(book: &Book, id: &TransactionId) -> i64 {
	let lines = book.lines(id);
	let interest = lines.iter().filter(|(name, _)| name == "interest");
	interest.map(|(_, amount)| amount).sum()
}

/// What every payment of bills is made of, in date order.
fn paid(book: &Book) -> Vec<(String, String, i64)> {
	let mut payments: Vec<_> = book.data().bill_payments.values().collect();
	payments.sort_by_key(|payment| (payment.date, payment.bill.clone()));
	let mut found = Vec::new();
	for payment in payments {
		let mut lines = book.lines(&payment.transaction);
		if lines.is_empty() {
			let row = book.row(&payment.transaction);
			lines.push(("principal".to_owned(), row.amount.minor().abs()));
		}
		let date = payment.date.to_string();
		found.extend(
			lines
				.into_iter()
				.map(|(name, amount)| (date.clone(), name, amount)),
		);
	}
	found
}

fn forecast(book: &Book, through: &str) -> Vec<(String, String, i64)> {
	let forecaster = Forecaster::new(book.data()).unwrap();
	let flows = forecaster
		.scheduled_flows(book.today, day(through))
		.unwrap()
		.flows;
	flows
		.into_iter()
		.map(|flow| {
			let category = flow.category.unwrap().to_string();
			(flow.date.to_string(), category, flow.amount.minor().abs())
		})
		.collect()
}

fn posted(book: &Book, bill: &str, date: &str) -> TransactionId {
	book.posted(bill, date)
		.unwrap_or_else(|| panic!("{bill} waits on {date}: {:?}", book.wait(bill)))
}

#[test]
fn a_bill_on_the_due_day_pays_each_month_once() {
	let mut book = home_due(204_000, monthly("2027-01-01"));
	book.run("2027-01-01");
	let january = posted(&book, "home", "2027-01-01");
	assert_eq!(book.lines(&january), split(115_625, 45_000, 43_375));
	book.run("2027-02-01");
	let february = posted(&book, "home", "2027-02-01");
	assert_eq!(book.lines(&february), split(115_458, 45_000, 43_542));
}

#[test]
fn a_bill_dated_the_25th_pays_the_month_it_comes_before() {
	let mut book = home_due(204_000, monthly("2026-12-25"));
	book.run("2026-12-25");
	let december = posted(&book, "home", "2026-12-25");
	assert_eq!(book.lines(&december), split(115_625, 45_000, 43_375));

	let mut missed = home_due(204_000, monthly("2026-12-25"));
	missed.today = day("2027-01-25");
	let both = missed.pay("home", -408_000, "2027-01-25", ThatsAll);
	assert_eq!(missed.lines(&both), split(231_250, 90_000, 86_750));
}

#[test]
fn a_new_mortgage_carries_one_month_on_its_first_payment() {
	let mut book = Book::with("2027-03-10", |data| {
		add_loan(data, "home", OWED, labeled(AccountLabel::Mortgage));
		let start = data
			.transactions
			.get_mut(&TransactionId::new("home-start"))
			.unwrap();
		start.date = day("2027-03-10");
		track(
			data,
			"home",
			LoanMethod::Monthly,
			1,
			"2027-04-02",
			4_625_000,
		);
	});
	book.add("home", &to("home", 204_000, monthly("2027-05-01")));
	book.today = day("2027-05-01");
	assert_eq!(book.wait("home"), Some(Wait::FirstPayment));
	assert_eq!(preview(&book, "home", 204_000, "2027-05-01")[0].1, 115_625);
}

#[test]
fn a_part_payment_leaves_the_escrow_for_the_rest() {
	let mut book = home_due(204_000, monthly("2027-01-01"));
	book.today = day("2027-01-01");
	let first = book.pay("home", -150_000, "2027-01-01", StillDue);
	assert_eq!(book.lines(&first), split(115_625, 34_375, 0));
	let rest = book.pay("home", -54_000, "2027-01-03", ThatsAll);
	assert_eq!(book.lines(&rest), split(0, 10_625, 43_375));

	let mut book = home_due(204_000, monthly("2027-01-01"));
	book.today = day("2027-01-01");
	let first = book.pay("home", -100_000, "2027-01-01", StillDue);
	assert_eq!(book.lines(&first), split(100_000, 0, 0));
	let rest = book.pay("home", -104_000, "2027-01-03", ThatsAll);
	assert_eq!(book.lines(&rest), split(15_625, 45_000, 43_375));
}

#[test]
fn a_missed_month_never_takes_the_escrow() {
	let mut book = home_due(204_000, monthly("2027-02-01"));
	book.today = day("2027-02-01");
	let paid = book.pay("home", -204_000, "2027-02-01", ThatsAll);
	assert_eq!(book.lines(&paid), split(159_000, 45_000, 0));
	book.run("2027-03-01");
	let march = posted(&book, "home", "2027-03-01");
	assert_eq!(
		book.lines(&march),
		split(159_000, 45_000, 0),
		"72250 of January and February, and March's 115625"
	);
}

fn every_two_weeks(start: &str) -> BillDate {
	BillDate::Repeat(Repeat {
		start: day(start),
		interval: 2,
		frequency: Frequency::Weekly,
		patterns: Vec::new(),
		weekend: None,
		end: RepeatEnd::Never,
	})
}

#[test]
fn a_two_week_bill_pays_each_month_from_the_last_date_before_it() {
	let mut book = Book::with("2027-01-02", |data| {
		add_loan(
			data,
			"home",
			29_920_500,
			labeled(AccountLabel::PersonalLoan),
		);
		track(
			data,
			"home",
			LoanMethod::Monthly,
			1,
			"2027-01-02",
			4_625_000,
		);
	});
	record(&mut book, "home", "2027-01-01", 1, 1, 0);
	book.add("home", &to("home", 79_500, every_two_weeks("2027-01-15")));
	book.run("2027-03-12");
	for (date, interest) in [
		("2027-01-15", 0),
		("2027-01-29", 79_500),
		("2027-02-12", 35_819),
		("2027-02-26", 79_500),
		("2027-03-12", 35_512),
	] {
		let id = posted(&book, "home", date);
		let found = interest_of(&book, &id);
		assert_eq!(found, interest, "{date}");
	}
	assert_eq!(owed(&book, "home"), 29_753_331);
}

#[test]
fn a_smaller_second_bill_never_takes_next_months_interest() {
	let mut book = home_due(204_000, monthly("2027-01-01"));
	book.add("extra", &to("home", 20_000, monthly("2027-01-20")));
	book.run("2027-02-01");
	assert!(book.lines(&posted(&book, "extra", "2027-01-20")).is_empty());
	let february = posted(&book, "home", "2027-02-01");
	assert_eq!(book.lines(&february), split(115_458, 45_000, 43_542));
}

#[test]
fn of_two_equal_bills_the_first_after_the_due_day_looks_ahead() {
	for (first, second) in [("one", "two"), ("two", "one")] {
		let mut book = Book::with("2026-12-02", |data| {
			add_loan(data, "home", OWED + 1, labeled(AccountLabel::PersonalLoan));
			track(
				data,
				"home",
				LoanMethod::Monthly,
				1,
				"2027-01-02",
				4_625_000,
			);
		});
		record(&mut book, "home", "2026-12-01", 100_001, 100_000, 0);
		book.add(first, &to("home", 150_000, monthly("2027-01-05")));
		book.add(second, &to("home", 150_000, monthly("2027-01-20")));
		book.run("2027-01-20");
		assert_eq!(
			book.lines(&posted(&book, first, "2027-01-05")),
			split(115_625, 0, 34_375)
		);
		assert!(book.lines(&posted(&book, second, "2027-01-20")).is_empty());
	}
}

#[test]
fn a_daily_loans_bill_pays_the_days_since_the_last_payment() {
	let mut book = car();
	book.add("car", &to("car", 45_000, monthly("2027-02-10")));
	book.run("2027-03-10");
	assert_eq!(
		book.lines(&posted(&book, "car", "2027-02-10")),
		split(12_315, 0, 32_685)
	);
	assert_eq!(
		book.lines(&posted(&book, "car", "2027-03-10")),
		split(10_942, 0, 34_058)
	);
}

/// INT-4.2: extra principal entered on the day a bill posts leaves the bill its
/// interest.
#[test]
fn a_bill_has_its_interest_beside_extra_principal_that_day() {
	let mut book = home_due(204_000, monthly("2027-01-01"));
	record(&mut book, "home", "2027-01-01", 500_000, 0, 0);
	book.run("2027-01-01");
	let january = posted(&book, "home", "2027-01-01");
	assert_eq!(book.lines(&january), split(115_625, 45_000, 43_375));

	let mut book = car();
	book.add("car", &to("car", 45_000, monthly("2027-02-10")));
	record(&mut book, "car", "2027-02-10", 50_000, 0, 0);
	book.run("2027-02-10");
	let february = posted(&book, "car", "2027-02-10");
	assert_eq!(book.lines(&february), split(12_315, 0, 32_685));
}

/// INT-11: a payment with no principal line is still a payment to the loan.
#[test]
fn an_interest_only_payment_is_the_last_payment() {
	let mut book = car();
	record(&mut book, "car", "2027-02-10", 10_000, 10_000, 0);
	book.add("car", &to("car", 35_000, monthly("2027-02-20")));
	book.run("2027-02-20");
	let paid = posted(&book, "car", "2027-02-20");
	assert_eq!(book.lines(&paid), split(6_288, 0, 28_712));
}

#[test]
fn a_bill_dated_before_a_payment_with_interest_waits() {
	let mut book = car();
	book.add("car", &to("car", 45_000, monthly("2027-02-10")));
	record(&mut book, "car", "2027-02-15", 45_000, 14_301, 0);
	book.run("2027-02-15");
	assert_eq!(
		book.wait("car"),
		Some(Wait::LaterPayment(day("2027-02-15")))
	);
	let paid = book.pay("car", -45_000, "2027-02-10", ThatsAll);
	assert!(book.lines(&paid).is_empty(), "all principal");
}

#[test]
fn a_bill_that_pays_a_paused_loan_is_all_principal() {
	let mut book = home(|data| pause(data, "home", "2027-01-15", None));
	book.add("home", &to("home", 204_000, monthly("2027-02-01")));
	book.run("2027-02-01");
	let paid = posted(&book, "home", "2027-02-01");
	assert_eq!(book.lines(&paid), split(0, 45_000, 159_000));
}

#[test]
fn the_forecast_and_the_register_split_every_payment_the_same_way() {
	let mut two = home_due(204_000, monthly("2027-01-01"));
	two.add("extra", &to("home", 20_000, monthly("2027-01-20")));
	let mut daily = car();
	daily.add("car", &to("car", 45_000, monthly("2027-02-10")));
	let changing = |from: &str| {
		let mut book = home(|data| {
			let mut rate = AccountRate::first(AccountId::new("home"), 5_625_000);
			rate.from = Some(day(from));
			data.account_rates.insert(rate.key(), rate);
		});
		book.add("home", &to("home", 204_000, monthly("2027-01-01")));
		book.add("extra", &to("home", 20_000, monthly("2027-01-20")));
		book
	};
	let books = [
		changing("2027-03-01"),
		changing("2027-02-16"),
		home_due(204_000, monthly("2026-12-25")),
		home_due(204_000, every_two_weeks("2027-01-15")),
		two,
		daily,
	];
	for mut book in books {
		let expected = forecast(&book, "2027-12-31");
		assert!(expected.len() > 20);
		book.run("2027-12-31");
		assert_eq!(paid(&book), expected);
	}
}

/// What the forecast says is owed on `loan` and paid out of checking by the end
/// of the year, and the interest that costs.
fn year_end(book: &Book, loan: &str) -> (i64, i64) {
	let flows = Forecaster::new(book.data())
		.unwrap()
		.scheduled_flows(book.today, day("2027-12-31"))
		.unwrap()
		.flows;
	let (mut owes, mut interest) = (owed(book, loan), 0);
	for flow in flows {
		let to_loan = matches!(&flow.kind, FlowKind::Transfer { counterpart } if counterpart.as_str() == loan);
		let added = flow.account.as_str() == loan;
		if to_loan || added {
			owes += if added {
				-flow.amount.minor()
			} else {
				flow.amount.minor()
			};
		}
		if added
			|| flow
				.category
				.as_ref()
				.is_some_and(|of| of.as_str() == "interest")
		{
			interest -= flow.amount.minor();
		}
		assert_eq!(added, flow.category.is_none());
	}
	(owes, interest)
}

/// Lives the year a day at a time, as the app does each morning.
fn live(book: &mut Book, loan: &str) -> (i64, i64) {
	let before = owed(book, loan);
	let mut date = book.today;
	while date < day("2028-01-01") {
		date = day_after(date).unwrap();
		book.run(&date.to_string());
		let daily = interest::daily(book.data(), date, 1.0).unwrap();
		book.found(|_| daily.held.clone());
		book.act(|_, _, _| Ok(daily.booked.clone())).unwrap();
	}
	let paid: i64 = paid(book)
		.iter()
		.filter(|(_, name, _)| name == "principal")
		.map(|(.., amount)| amount)
		.sum();
	let owes = -loans::balance_on(book.data(), &AccountId::new(loan), day("2027-12-31"))
		.unwrap()
		.minor();
	let added = owes - before + paid;
	let in_payments: i64 = self::paid(book)
		.iter()
		.filter(|(_, name, _)| name == "interest")
		.map(|(.., amount)| amount)
		.sum();
	(owes, added + in_payments)
}

fn span(
	from: &str,
	until: Option<&str>,
	reason: SpanReason,
	capitalizes: Option<&str>,
) -> InterestSpan {
	InterestSpan {
		account: AccountId::new("car"),
		from: day(from),
		until: until.map(day),
		capitalizes_on: capitalizes.map(day),
		reason,
		asked_paying: false,
	}
}

fn put_span(data: &mut BudgetData, span: InterestSpan) {
	data.interest_spans
		.insert((span.account.clone(), span.from), span);
}

#[test]
fn a_year_of_added_interest_is_forecast_as_it_will_be_added() {
	let deferred = SpanReason::NotPaying;
	let whole = SpanReason::WholeTransfers;
	for (span, from, added) in [
		(
			span("2027-01-11", None, deferred, None),
			None,
			AddedInterest::Simple,
		),
		(
			span("2027-01-11", None, deferred, None),
			None,
			AddedInterest::Capitalizing,
		),
		(
			span(
				"2027-01-11",
				Some("2027-06-30"),
				deferred,
				Some("2027-07-01"),
			),
			Some("2027-07-10"),
			AddedInterest::Simple,
		),
		(
			span("2027-01-11", None, whole, None),
			Some("2027-02-10"),
			AddedInterest::Simple,
		),
	] {
		let mut book = car_with(|data| {
			let settings = data.account_interest.get_mut(&span.account).unwrap();
			settings.kind = InterestKind::Loan {
				method: LoanMethod::Daily365,
				added,
			};
			let rate = AccountRate {
				from: Some(day("2027-09-01")),
				rate_e8: 9_000_000,
				..data.account_rates.values().next().unwrap().clone()
			};
			data.account_rates.insert(rate.key(), rate);
			put_span(data, span.clone());
		});
		if let Some(first) = from {
			book.add("car", &to("car", 45_000, monthly(first)));
		}
		let expected = year_end(&book, "car");
		assert!(expected.1 > 100_000, "{expected:?}");
		assert_eq!(live(&mut book, "car"), expected, "{span:?} {added:?}");
	}
}

#[test]
fn a_year_at_1000_percent_is_forecast_as_it_will_be_added() {
	for added in [AddedInterest::Simple, AddedInterest::Capitalizing] {
		for method in [LoanMethod::Daily365, LoanMethod::Monthly] {
			let mut book = car_with(|data| {
				for rate in data.account_rates.values_mut() {
					rate.rate_e8 = 1_000_000_000;
				}
				let settings = data.account_interest.get_mut(&AccountId::new("car"));
				settings.unwrap().kind = InterestKind::Loan { method, added };
				let deferred = SpanReason::NotPaying;
				put_span(data, span("2027-01-11", None, deferred, None));
			});
			let expected = year_end(&book, "car");
			assert!(expected.1 > 10_000_000, "{expected:?}");
			assert_eq!(live(&mut book, "car"), expected, "{method:?} {added:?}");
		}
	}
}

/// A bill or a payment of its own that clears a loan and what a stretch added
/// to it pays nothing more after that.
#[test]
fn a_loan_paid_off_after_a_stretch_is_forecast_no_further() {
	let span = |until, reason| span("2026-12-16", until, reason, None);
	let owing = |method| {
		let mut book = Book::with("2026-12-28", |data| {
			let mut lent = labeled(AccountLabel::AutoLoan);
			lent.meta.loan_payment = Some(cents(35_000));
			lent.meta.loan_payment_day = Some(15);
			add_loan(data, "car", 85_000, lent);
			track(data, "car", method, 15, "2026-12-16", 4_500_000);
		});
		record(&mut book, "car", "2026-12-15", 35_000, 100, 0);
		book
	};
	for method in [LoanMethod::Monthly, LoanMethod::Daily365] {
		for reason in [SpanReason::NotPaying, SpanReason::WholeTransfers] {
			let mut book = owing(method);
			book.found(|_| vec![Row::InterestSpan(span(None, reason).into())]);
			book.add("car", &to("car", 35_000, monthly("2027-01-15")));
			let expected = year_end(&book, "car");
			assert_eq!(expected.0, 0, "{method:?} {reason:?}");
			assert_eq!(live(&mut book, "car"), expected, "{method:?} {reason:?}");
		}
		let mut book = owing(method);
		let ended = span(Some("2027-02-15"), SpanReason::NotPaying);
		book.found(|_| vec![Row::InterestSpan(ended.clone().into())]);
		assert_eq!(year_end(&book, "car").0, 0, "{method:?}, no bill");
	}
}

#[test]
fn interest_that_ended_before_today_and_nothing_added_counts_now() {
	let paused = span("2027-01-11", None, SpanReason::NotPaying, None);
	let mut book = car_with(|data| put_span(data, paused));
	book.today = day("2027-03-20");
	let flows = Forecaster::new(book.data())
		.unwrap()
		.scheduled_flows(book.today, day("2027-04-30"))
		.unwrap()
		.flows;
	let found: Vec<_> = flows
		.iter()
		.map(|flow| (flow.date.to_string(), flow.amount.minor()))
		.collect();
	let on = |date: &str, amount| (date.to_owned(), amount);
	assert_eq!(
		found,
		[
			on("2027-03-20", -12_712),
			on("2027-03-20", -11_123),
			on("2027-04-10", -12_315)
		]
	);
}

#[test]
fn a_loan_with_a_payment_and_no_bill_is_divided_by_its_own_method() {
	let with_payment = |data: &mut BudgetData| {
		let meta = data.account_meta.get_mut(&AccountId::new("car")).unwrap();
		meta.loan_payment = Some(cents(45_000));
		meta.loan_payment_day = Some(10);
	};
	let book = car_with(with_payment);
	let split = forecast(&book, "2027-03-31");
	let part = |date: &str, name: &str, amount| (date.to_owned(), name.to_owned(), amount);
	assert_eq!(
		split,
		[
			part("2027-02-10", "interest", 12_315),
			part("2027-02-10", "principal", 32_685),
			part("2027-03-10", "interest", 10_942),
			part("2027-03-10", "principal", 34_058),
		]
	);
	let paused = span("2027-02-11", None, SpanReason::NotPaying, None);
	let book = car_with(|data| {
		with_payment(data);
		put_span(data, paused);
	});
	let flows = Forecaster::new(book.data())
		.unwrap()
		.scheduled_flows(book.today, day("2027-03-31"))
		.unwrap()
		.flows;
	let last = flows.last().unwrap();
	assert_eq!(flows.len(), 3);
	assert_eq!(
		(last.account.as_str(), last.amount),
		("car", cents(-11_332))
	);
}

/// A loan that owes 50000 on December 28 at 4.5%, with 35000 due on the 15th,
/// and `typed` already entered for January 10.
fn typed_ahead(method: LoanMethod, typed: &[(&str, i64)]) -> Book {
	let mut book = Book::with("2026-12-28", |data| {
		let mut lent = labeled(AccountLabel::AutoLoan);
		lent.meta.loan_payment = Some(cents(35_000));
		lent.meta.loan_payment_day = Some(15);
		add_loan(data, "car", 85_000, lent);
		track(data, "car", method, 15, "2026-12-16", 4_500_000);
	});
	record(&mut book, "car", "2026-12-15", 35_000, 0, 0);
	for (date, amount) in typed {
		record(&mut book, "car", date, *amount, 0, 0);
	}
	book
}

/// Gives the checking side of what was typed for January to a bill.
fn give_to_a_bill(book: &mut Book) {
	book.found(|data| {
		let rows = data.transactions.values();
		let ahead = rows.filter(|row| row.date > day("2026-12-31"));
		let paying = ahead.filter(|row| row.account.as_str() == "checking");
		let linked = paying.map(|row| veritas_domain::Transaction {
			schedule: Some(ScheduleId::new("extra")),
			..row.clone()
		});
		linked.map(Row::Transaction).collect()
	});
}

fn dated(book: &Book) -> Vec<(String, i64)> {
	let flows = Forecaster::new(book.data())
		.unwrap()
		.scheduled_flows(book.today, day("2027-03-31"))
		.unwrap()
		.flows;
	flows
		.iter()
		.map(|flow| (flow.date.to_string(), flow.amount.minor()))
		.collect()
}

/// forecasting.md FC-2: a payment entered ahead is counted once, typed by hand
/// or made by a bill, and a loan it pays off still owes what its method leaves
/// unless a bill pays it.
#[test]
fn a_payment_entered_ahead_on_a_tracked_loan_is_forecast_once() {
	let (monthly_loan, daily) = (LoanMethod::Monthly, LoanMethod::Daily365);
	let expected = |rows: &[(&str, i64)]| rows_of(rows);
	for (method, typed, alone, with_a_bill) in [
		(
			monthly_loan,
			50_000,
			vec![("2027-01-10", -50_000), ("2027-01-15", -188)],
			vec![("2027-01-10", -50_000)],
		),
		(
			monthly_loan,
			20_000,
			vec![
				("2027-01-10", -20_000),
				("2027-01-15", -188),
				("2027-01-15", -30_000),
			],
			vec![
				("2027-01-10", -20_000),
				("2027-01-15", -188),
				("2027-01-15", -30_000),
			],
		),
		(
			daily,
			50_000,
			vec![("2027-01-10", -50_000)],
			vec![("2027-01-10", -50_000)],
		),
		(
			daily,
			20_000,
			vec![
				("2027-01-10", -20_000),
				("2027-01-15", -18),
				("2027-01-15", -30_000),
			],
			vec![
				("2027-01-10", -20_000),
				("2027-01-15", -18),
				("2027-01-15", -30_000),
			],
		),
	] {
		for is_linked in [false, true] {
			let case = format!("{method:?}, {typed}, linked: {is_linked}");
			let mut book = typed_ahead(method, &[("2027-01-10", typed)]);
			if is_linked {
				give_to_a_bill(&mut book);
			}
			assert_eq!(dated(&book), expected(&alone), "{case}");
			book.add("car", &to("car", 35_000, monthly("2027-01-15")));
			assert_eq!(dated(&book), expected(&with_a_bill), "{case}, with a bill");
		}
	}
}

/// forecasting.md FC-2: a payment typed for later in the month than the due
/// date leaves less for the one on the due date to pay.
#[test]
fn a_payment_typed_for_after_the_due_date_never_pays_more_than_is_owed() {
	for (amount, expected) in [
		(
			50_000,
			vec![
				("2027-01-15", -188),
				("2027-01-20", -50_000),
				("2027-02-15", -188),
			],
		),
		(
			30_000,
			vec![
				("2027-01-15", -188),
				("2027-01-15", -20_000),
				("2027-01-20", -30_000),
				("2027-02-15", -113),
			],
		),
	] {
		let book = typed_ahead(LoanMethod::Monthly, &[("2027-01-20", amount)]);
		assert_eq!(dated(&book), rows_of(&expected));
	}
}

fn typed(id: &str, account: &str, date: &str, amount: i64) -> veritas_domain::Transaction {
	veritas_domain::Transaction {
		id: TransactionId::new(id),
		account: AccountId::new(account),
		date: day(date),
		amount: cents(amount),
		payee: Some(PayeeId::new("payee")),
		category: None,
		notes: None,
		cleared: false,
		reconciled: false,
		split: SplitRole::None,
		transfer: None,
		schedule: None,
		starting_balance: false,
		sort_order: 0.0,
		imported_payee: None,
		tombstone: false,
		split_error: None,
	}
}

/// A paycheck typed for `on` whose lines pay the loan and savings, which gets
/// its side on `later`.
fn paycheck_that_pays_the_loan([on, later]: [&str; 2], wages: i64) -> Vec<Row> {
	let line = |id: &str, amount| veritas_domain::Transaction {
		split: SplitRole::Child {
			parent: TransactionId::new("check"),
		},
		..typed(id, "checking", on, amount)
	};
	let pair = |mut out: veritas_domain::Transaction, account: &str, date: &str| {
		let to = format!("on-{account}");
		let mut arrives = typed(&to, account, date, -out.amount.minor());
		out.payee = Some(PayeeId::new(format!("to-{account}")));
		arrives.payee = Some(PayeeId::new("to-checking"));
		out.transfer = Some(arrives.id.clone());
		arrives.transfer = Some(out.id.clone());
		[out, arrives]
	};
	let [mut to_loan, on_loan] = pair(line("loan-line", -20_000), "car", on);
	to_loan.category = Some(CategoryId::new("principal"));
	let [to_savings, on_savings] = pair(line("savings-line", -5_000), "savings", later);
	let mut earned = line("wages", wages);
	earned.category = Some(CategoryId::new("pay"));
	let mut whole = typed("check", "checking", on, wages - 25_000);
	whole.split = SplitRole::Parent;
	let rows = [whole, earned, to_loan, on_loan, to_savings, on_savings];
	rows.map(Row::Transaction).into()
}

#[test]
fn every_part_and_leg_of_a_loan_payment_typed_ahead_is_forecast() {
	let mut book = typed_ahead(LoanMethod::Monthly, &[]);
	book.found(|_| paycheck_that_pays_the_loan(["2027-01-10", "2027-01-12"], 100_000));
	let mut flows = dated(&book);
	flows.sort();
	assert_eq!(
		flows,
		rows_of(&[
			("2027-01-10", -20_000),
			("2027-01-10", -5_000),
			("2027-01-10", 100_000),
			("2027-01-12", 5_000),
			("2027-01-15", -30_000),
			("2027-01-15", -188),
		])
	);
}

/// `amount` in `category` on the 5th of every month of 2026, with `december`
/// so far this month.
fn each_month(category: &str, amount: i64, december: i64) -> Vec<Row> {
	let months = (1..=12).map(|month| {
		let on = format!("2026-{month:02}-05");
		let amount = if month == 12 { december } else { amount };
		let mut row = typed(&format!("{category}-{on}"), "checking", &on, amount);
		row.category = Some(CategoryId::new(category));
		Row::Transaction(row)
	});
	months.collect()
}

fn projected(book: &Book) -> veritas_forecast::Projection {
	let forecaster = Forecaster::new(book.data()).unwrap();
	let through = Forecaster::horizon_end(book.today).unwrap();
	let known = forecaster.scheduled_flows(book.today, through).unwrap();
	forecaster.project(book.today, &known, None).unwrap()
}

/// forecasting.md FC-1, Income typed ahead: it is part of its own month's
/// baseline and leaves every other month alone.
#[test]
fn income_typed_ahead_beside_a_loan_payment_is_part_of_that_months_baseline() {
	let january = ["2027-01-10", "2027-01-12"];
	let december = ["2026-12-29", "2026-12-31"];
	for (dates, wages, so_far, expected) in [
		(january, 100_000, 200_000, [0, 100_000, 200_000]),
		(january, 250_000, 200_000, [0, 0, 200_000]),
		(december, 100_000, 60_000, [40_000, 200_000, 200_000]),
		(december, 150_000, 60_000, [0, 200_000, 200_000]),
	] {
		let mut book = typed_ahead(LoanMethod::Monthly, &[]);
		book.found(|_| each_month("pay", 200_000, so_far));
		book.found(|_| paycheck_that_pays_the_loan(dates, wages));
		let projection = projected(&book);
		let months = projection.months.iter().take(3);
		let still_to_come: Vec<_> = months
			.map(|month| month.baselined_net_flow.minor())
			.collect();
		assert_eq!(still_to_come, expected, "{dates:?} {wages}");
		assert!(projection.possible_double_counts.is_empty());
	}
}

/// forecasting.md FC-1, Rows typed ahead: another envelope's line on the same
/// split is part of its own month's baseline.
#[test]
fn spending_typed_ahead_beside_a_loan_payment_is_part_of_that_months_baseline() {
	for (on, expected) in [
		("2027-01-10", [-20_000, -25_000, -30_000]),
		("2026-12-29", [-15_000, -30_000, -30_000]),
	] {
		let mut book = typed_ahead(LoanMethod::Monthly, &[]);
		book.found(|_| each_month("dues", -30_000, -10_000));
		book.found(|_| {
			let mut rows = paycheck_that_pays_the_loan([on, on], -5_000);
			for row in &mut rows {
				if let Row::Transaction(row) = row
					&& row.id.as_str() == "wages"
				{
					row.category = Some(CategoryId::new("dues"));
				}
			}
			rows
		});
		let projection = projected(&book);
		let months = projection.months.iter().take(3);
		let still_to_come: Vec<_> = months
			.map(|month| month.baselined_net_flow.minor())
			.collect();
		assert_eq!(still_to_come, expected, "{on}");
		assert!(projection.possible_double_counts.is_empty());
	}
}

/// A loan paid 35000 by hand on the 15th of June to December, 1600 of it
/// interest and 5000 escrow, with no bill.
fn paid_by_hand(is_tracked: bool, today: &str) -> Book {
	let mut book = Book::with(today, |data| {
		let mut lent = labeled(AccountLabel::AutoLoan);
		lent.meta.loan_payment = Some(cents(35_000));
		lent.meta.loan_payment_day = Some(15);
		lent.rate_bps = (!is_tracked).then_some(450);
		add_loan(data, "car", 600_000, lent);
		if is_tracked {
			let method = LoanMethod::Monthly;
			track(data, "car", method, 15, "2026-12-16", 4_500_000);
		}
	});
	for month in 6..=12 {
		let on = format!("2026-{month:02}-15");
		record(&mut book, "car", &on, 35_000, 1_600, 5_000);
	}
	book
}

/// forecasting.md FC-2, A payment already in the month.
#[test]
fn a_payment_already_in_the_month_is_not_made_again() {
	let january = |book: &Book| -> Vec<(String, i64)> {
		let rows = dated(book).into_iter();
		rows.filter(|(date, _)| date.starts_with("2027-01"))
			.collect()
	};
	let due =
		|parts: &[i64]| -> Vec<_> { parts.iter().map(|part| ("2027-01-15", *part)).collect() };
	let regular = due(&[-1_505, -5_000, -28_495]);
	for ((on, total, interest, escrow), left) in [
		(("2027-01-10", 35_000, 1_600, 5_000), vec![]),
		(("2027-01-20", 35_000, 1_600, 5_000), vec![]),
		(("2027-01-10", 35_000, 0, 0), vec![]),
		(
			("2027-01-10", 20_000, 1_505, 2_000),
			due(&[-3_000, -12_000]),
		),
		(
			("2027-01-20", 20_000, 1_505, 2_000),
			due(&[-3_000, -12_000]),
		),
		(("2027-01-10", 20_000, 0, 0), regular.clone()),
	] {
		let case = format!("{total} on {on} with {interest} and {escrow}");
		let mut book = paid_by_hand(true, "2026-12-28");
		assert_eq!(january(&book), rows_of(&regular));
		record(&mut book, "car", on, total, interest, escrow);
		let mut flows = january(&book);
		flows.retain(|(date, _)| date == "2027-01-15");
		assert_eq!(flows, rows_of(&left), "{case}");
		if total == 35_000 && interest > 0 {
			let baselined = projected(&book).months[1].baselined_net_flow;
			assert_eq!(baselined, cents(0), "{case}");
		}
		for is_tracked in [true, false] {
			let mut book = paid_by_hand(is_tracked, "2027-01-12");
			if on < "2027-01-12" {
				record(&mut book, "car", on, total, interest, escrow);
				if escrow > 0 || total == 35_000 {
					assert_eq!(
						january(&book),
						rows_of(&left),
						"{case}, tracked: {is_tracked}"
					);
				}
			}
		}
	}
}

/// The interest on a payment typed for after the due date is that month's, and
/// the next month still charges its own.
#[test]
fn a_month_settled_after_its_due_date_leaves_the_next_months_interest() {
	for (total, interest, expected) in [
		(
			10_000,
			188,
			vec![
				("2027-01-15", -25_000),
				("2027-01-20", -9_812),
				("2027-01-20", -188),
				("2027-02-15", -94),
				("2027-02-15", -15_188),
			],
		),
		(
			10_000,
			100,
			vec![
				("2027-01-15", -88),
				("2027-01-15", -24_912),
				("2027-01-20", -9_900),
				("2027-01-20", -100),
				("2027-02-15", -94),
				("2027-02-15", -15_188),
			],
		),
	] {
		let mut book = typed_ahead(LoanMethod::Monthly, &[]);
		record(&mut book, "car", "2027-01-20", total, interest, 0);
		let mut flows = dated(&book);
		flows.sort_by(|a, b| a.0.cmp(&b.0));
		assert_eq!(flows, rows_of(&expected), "{interest}");
	}
}

/// A payment typed two months ahead leaves the interest of the months before
/// it alone.
#[test]
fn a_payment_typed_further_ahead_keeps_the_earlier_months_interest() {
	for method in [LoanMethod::Monthly, LoanMethod::Daily365] {
		for has_bill in [false, true] {
			let months = |typed: Option<i64>| {
				let mut book = Book::with("2026-12-28", |data| {
					let mut lent = labeled(AccountLabel::Mortgage);
					lent.meta.loan_payment = Some(cents(220_000));
					lent.meta.loan_payment_day = Some(15);
					add_loan(data, "home", 22_060_000, lent);
					track(data, "home", method, 15, "2026-12-16", 6_000_000);
				});
				record(&mut book, "home", "2026-12-15", 220_000, 110_000, 50_000);
				if has_bill {
					book.add("home", &to("home", 220_000, monthly("2027-01-15")));
				}
				if let Some(interest) = typed {
					record(&mut book, "home", "2027-03-15", 220_000, interest, 50_000);
				}
				let mut flows = dated(&book);
				flows.retain(|(date, _)| date.as_str() < "2027-03-01");
				flows
			};
			let expected = months(None);
			assert!(
				expected.len() == 6 && expected[0].1 < -100_000,
				"{expected:?}"
			);
			assert_eq!(
				months(Some(110_000)),
				expected,
				"{method:?}, bill: {has_bill}"
			);
		}
	}
}

/// A loan with 35000 due on the 28th, paid that day from June to `last`.
fn due_on_the_28th(is_tracked: bool, last: u32) -> Book {
	let mut book = Book::with("2026-12-10", |data| {
		let mut lent = labeled(AccountLabel::AutoLoan);
		lent.meta.loan_payment = Some(cents(35_000));
		lent.meta.loan_payment_day = Some(28);
		lent.rate_bps = (!is_tracked).then_some(450);
		add_loan(data, "car", 600_000, lent);
		if is_tracked {
			let from = format!("2026-{last:02}-29");
			track(data, "car", LoanMethod::Monthly, 28, &from, 4_500_000);
		}
	});
	for month in 6..=last {
		let on = format!("2026-{month:02}-28");
		record(&mut book, "car", &on, 35_000, 1_600, 5_000);
	}
	book
}

/// forecasting.md FC-2: a payment up to 15 days late is for the month before
/// when nothing else paid that month.
#[test]
fn a_late_payment_leaves_this_months_payment_to_make() {
	let on_its_date = |book: &Book, date: &str| -> Vec<i64> {
		let rows = dated(book).into_iter();
		rows.filter(|(on, _)| on == date)
			.map(|(_, amount)| amount)
			.collect()
	};
	for is_tracked in [true, false] {
		for (interest, escrow) in [(1_600, 5_000), (0, 0)] {
			let case = format!("tracked: {is_tracked}, interest: {interest}");
			let pay = |book: &mut Book, on: &str| record(book, "car", on, 35_000, interest, escrow);
			let mut late = due_on_the_28th(is_tracked, 10);
			pay(&mut late, "2026-12-03");
			let december = on_its_date(&late, "2026-12-28");
			assert_eq!(december.iter().sum::<i64>(), -35_000, "{case}");
			let owed = owed(&late, "car");
			// A tracked month is charged on what was owed on its last due date.
			let paid_since = 35_000 - interest - escrow;
			let base = owed + if is_tracked { paid_since } else { 0 };
			assert_eq!(december[0], -(base * 45 + 6_000) / 12_000, "{case}");

			let mut early = due_on_the_28th(is_tracked, 11);
			pay(&mut early, "2026-12-03");
			assert!(on_its_date(&early, "2026-12-28").is_empty(), "{case}");
			assert_eq!(
				on_its_date(&early, "2027-01-28").iter().sum::<i64>(),
				-35_000
			);
		}
	}
	let mut ahead = due_on_the_28th(true, 11);
	record(&mut ahead, "car", "2027-01-05", 35_000, 1_600, 5_000);
	assert!(on_its_date(&ahead, "2026-12-28").is_empty());
	assert_eq!(
		on_its_date(&ahead, "2027-01-28").iter().sum::<i64>(),
		-35_000
	);
}

/// interest.md INT-4.2: two small payments in one month prepay nothing, and the
/// payment form and the forecast agree on the next month's interest.
#[test]
fn two_small_payments_with_interest_leave_the_next_months_interest_due() {
	let mut book = typed_ahead(LoanMethod::Monthly, &[]);
	record(&mut book, "car", "2027-01-20", 10_000, 100, 0);
	record(&mut book, "car", "2027-01-25", 10_000, 100, 0);
	assert_eq!(
		dated(&book),
		rows_of(&[
			("2027-01-15", -15_000),
			("2027-01-20", -9_900),
			("2027-01-20", -100),
			("2027-01-25", -9_900),
			("2027-01-25", -100),
			("2027-02-15", -131),
			("2027-02-15", -15_200),
		])
	);
	record(&mut book, "car", "2027-01-15", 15_000, 0, 0);
	let draft = draft_payment("car", "2027-02-15", 35_000, 0, 0);
	let form = loans::payment_preview(book.data(), &draft, day("2027-02-15")).unwrap();
	assert_eq!(form.due.unwrap().interest, Some(cents(131)));
}

/// interest.md INT-4.2: what a loan is paid now says nothing about whether an
/// earlier payment was a whole one.
#[test]
fn a_raised_payment_leaves_the_months_before_it() {
	let paid = |stored: Option<i64>, ended: bool| {
		let mut book = Book::with("2026-12-04", |data| {
			let mut lent = labeled(AccountLabel::AutoLoan);
			lent.meta.loan_payment = stored.map(cents);
			lent.meta.loan_payment_day = Some(28);
			add_loan(data, "car", 500_000, lent);
			track(
				data,
				"car",
				LoanMethod::Monthly,
				28,
				"2026-09-29",
				4_500_000,
			);
		});
		if ended {
			let until = |last: &str| {
				let BillDate::Repeat(repeat) = monthly("2026-10-28") else {
					panic!("a repeat");
				};
				BillDate::Repeat(Repeat {
					end: RepeatEnd::OnDate(day(last)),
					..repeat
				})
			};
			book.add("old", &to("car", 34_000, until("2026-12-01")));
			book.add("new", &to("car", 36_000, monthly("2026-12-28")));
		}
		for on in ["2026-10-28", "2026-11-28", "2026-12-03"] {
			record(&mut book, "car", on, 34_000, 2_000, 0);
		}
		if ended {
			let rows: Vec<Row> = book
				.data()
				.transactions
				.values()
				.filter(|row| row.amount == cents(-34_000))
				.map(|row| {
					Row::Transaction(veritas_domain::Transaction {
						schedule: Some(ScheduleId::new("old")),
						..row.clone()
					})
				})
				.collect();
			assert_eq!(rows.len(), 3);
			book.act(|_, _, _| Ok(rows.clone())).unwrap();
		}
		let draft = draft_payment("car", "2027-01-28", 35_000, 0, 0);
		let form = loans::payment_preview(book.data(), &draft, day("2027-01-28")).unwrap();
		form.due.unwrap().interest
	};
	assert_eq!(paid(Some(34_000), false), Some(cents(1_515)));
	assert_eq!(paid(Some(35_000), false), Some(cents(1_515)));
	assert_eq!(paid(None, true), Some(cents(1_515)), "an ended bill's");
}

fn stored_payment(is_tracked: bool, due: u8, today: &str, from: &str) -> Book {
	Book::with(today, |data| {
		let mut lent = labeled(AccountLabel::AutoLoan);
		lent.meta.loan_payment = Some(cents(35_000));
		lent.meta.loan_payment_day = Some(due);
		lent.rate_bps = (!is_tracked).then_some(450);
		add_loan(data, "car", 600_000, lent);
		if is_tracked {
			let method = LoanMethod::Monthly;
			track(data, "car", method, due, from, 4_500_000);
		}
	})
}

/// forecasting.md FC-2, A payment already in the month: which due date each
/// payment is for.
#[test]
fn each_payment_is_for_one_due_date() {
	let whole = |dates: &[&'static str]| -> Vec<_> {
		let dates = dates.iter();
		dates.map(|date| (*date, 35_000, 5_000)).collect()
	};
	let all = -35_000;
	for (due, today, from, payments, expected) in [
		(
			1,
			"2026-12-31",
			"2026-11-02",
			whole(&["2026-12-01", "2026-12-30"]),
			vec![("2027-02-01", all), ("2027-03-01", all)],
		),
		(
			1,
			"2026-12-31",
			"2026-09-02",
			whole(&["2026-09-30", "2026-10-30", "2026-11-30", "2026-12-30"]),
			vec![("2027-02-01", all), ("2027-03-01", all)],
		),
		(
			1,
			"2026-12-31",
			"2026-11-02",
			whole(&["2026-12-20"]),
			vec![
				("2027-01-01", all),
				("2027-02-01", all),
				("2027-03-01", all),
			],
		),
		(
			28,
			"2026-12-10",
			"2026-10-29",
			vec![("2026-12-03", 20_000, 2_000), ("2026-12-05", 15_000, 3_000)],
			vec![
				("2026-12-28", all),
				("2027-01-28", all),
				("2027-02-28", all),
				("2027-03-28", all),
			],
		),
		(
			28,
			"2026-12-10",
			"2026-10-29",
			whole(&["2026-12-03"]),
			vec![
				("2026-12-28", all),
				("2027-01-28", all),
				("2027-02-28", all),
				("2027-03-28", all),
			],
		),
		(
			28,
			"2026-12-10",
			"2026-10-29",
			whole(&["2026-11-28", "2026-12-03"]),
			vec![
				("2027-01-28", all),
				("2027-02-28", all),
				("2027-03-28", all),
			],
		),
		(
			28,
			"2026-12-10",
			"2026-08-29",
			whole(&["2026-10-05", "2026-11-05", "2026-12-05"]),
			vec![
				("2026-12-28", all),
				("2027-01-28", all),
				("2027-02-28", all),
				("2027-03-28", all),
			],
		),
		(
			5,
			"2026-12-10",
			"2026-09-06",
			whole(&["2026-10-05", "2026-11-05", "2026-12-05"]),
			vec![
				("2027-01-05", all),
				("2027-02-05", all),
				("2027-03-05", all),
			],
		),
	] {
		for is_tracked in [true, false] {
			let mut book = stored_payment(is_tracked, due, today, from);
			for (on, total, escrow) in &payments {
				record(&mut book, "car", on, *total, 1_600, *escrow);
			}
			let case = format!("due on {due}, {payments:?}, tracked: {is_tracked}");
			let mut totals: BTreeMap<String, i64> = BTreeMap::new();
			let mut most = BTreeMap::new();
			for (date, amount) in dated(&book) {
				*totals.entry(date.clone()).or_default() += amount;
				most.entry(date).or_insert(amount);
			}
			let totals: Vec<_> = totals.into_iter().collect();
			assert_eq!(totals, rows_of(&expected), "{case}");
			let interest = most
				.values()
				.all(|interest| (-2_300..-1_000).contains(interest));
			assert!(interest, "{case}: {most:?}");
		}
	}
}

/// forecasting.md FC-2, Rows entered ahead on a loan a bill pays.
#[test]
fn a_payoff_typed_ahead_on_an_untracked_loan_with_a_bill_leaves_checking() {
	for (typed, expected) in [
		(50_000, vec![("2027-01-10", -50_000)]),
		(
			20_000,
			vec![
				("2027-01-10", -20_000),
				("2027-01-15", -188),
				("2027-01-15", -30_000),
			],
		),
	] {
		let mut book = Book::with("2026-12-28", |data| {
			let mut lent = labeled(AccountLabel::AutoLoan);
			lent.rate_bps = Some(450);
			add_loan(data, "car", 85_000, lent);
		});
		record(&mut book, "car", "2026-12-15", 35_000, 0, 0);
		book.add("car", &to("car", 35_000, monthly("2027-01-15")));
		record(&mut book, "car", "2027-01-10", typed, 0, 0);
		assert_eq!(dated(&book), rows_of(&expected), "{typed}");
	}
}

/// forecasting.md FC-1, Rows typed ahead: a projected line that looks like a
/// typed one is still projected.
#[test]
fn a_projected_line_that_matches_a_typed_one_is_not_typed() {
	let mut book = paid_by_hand(true, "2026-12-28");
	record(&mut book, "car", "2027-01-15", 20_000, 1_505, 2_500);
	let escrow = dated(&book);
	let escrow = escrow.iter().filter(|flow| flow.1 == -2_500);
	assert_eq!(escrow.count(), 2);
	// Interest paid before is the loan's, and so is the escrow.
	let january = projected(&book).months[1].baselined_net_flow;
	assert_eq!(january, cents(0));
}

/// forecasting.md FC-1, A stored payment's interest and escrow: the loan's own
/// flows repeat them, so no baseline does. What else is spent there stays.
#[test]
fn a_stored_payments_interest_and_escrow_are_in_no_baseline() {
	let months = |book: &Book| -> Vec<(i64, i64)> {
		let months = projected(book).months.into_iter().take(3);
		months
			.map(|month| {
				let known = month.known_net_income.minor();
				(known, month.baselined_net_flow.minor())
			})
			.collect()
	};
	for is_mapped in [true, false] {
		let mut book = paid_by_hand(true, "2026-12-28");
		if !is_mapped {
			book.found(|data| {
				let parts = data.loan_payment_parts.values().cloned();
				parts
					.map(|part| {
						Row::LoanPaymentPart(veritas_domain::LoanPaymentPart {
							tombstone: true,
							..part
						})
					})
					.collect()
			});
		}
		let none = months(&book);
		assert_eq!(
			none.iter().map(|(_, rest)| *rest).collect::<Vec<_>>(),
			[0, 0, 0]
		);
		// 60 a month of other spending filed with the escrow.
		book.found(|_| each_month("escrow", -6_000, 0));
		let with: Vec<_> = months(&book).iter().map(|(_, rest)| *rest).collect();
		assert_eq!(with, [-6_000, -6_000, -6_000], "mapped: {is_mapped}");

		// Typed for January, the loan's own lines leave that spending.
		record(&mut book, "car", "2027-01-10", 35_000, 1_600, 5_000);
		assert_eq!(months(&book)[1], (-6_600, -6_000));
	}
}

/// A loan with no payment to read is not forecast, so its month stays in the
/// baseline.
#[test]
fn a_loan_that_is_not_forecast_leaves_its_interest_in_the_baseline() {
	let mut book = paid_by_hand(true, "2026-12-28");
	book.found(|data| {
		let mut meta = data.account_meta[&AccountId::new("car")].clone();
		meta.loan_payment = None;
		vec![Row::AccountMeta(veritas_domain::AccountMetaRow {
			account: AccountId::new("car"),
			meta,
		})]
	});
	assert_eq!(
		projected(&book).months[1].baselined_net_flow,
		cents(-1_600 - 5_000)
	);
}

/// A payment as Actual has it, with nothing to say which line is which.
fn unmapped(on: &str, [interest, escrow, principal]: [i64; 3]) -> Vec<Row> {
	let line = |part: &str, amount: i64| veritas_domain::Transaction {
		category: Some(CategoryId::new(part)),
		split: SplitRole::Child {
			parent: TransactionId::new(format!("{on}-whole")),
		},
		..typed(&format!("{on}-{part}"), "checking", on, -amount)
	};
	let mut whole = typed(
		&format!("{on}-whole"),
		"checking",
		on,
		-interest - escrow - principal,
	);
	whole.split = SplitRole::Parent;
	let mut out = line("principal", principal);
	let mut arrives = typed(&format!("{on}-loan"), "car", on, principal);
	out.payee = Some(PayeeId::new("to-car"));
	arrives.payee = Some(PayeeId::new("to-checking"));
	out.transfer = Some(arrives.id.clone());
	arrives.transfer = Some(out.id.clone());
	let mut rows = vec![whole, out, arrives];
	rows.extend([("interest", interest), ("escrow", escrow)].map(|(part, of)| line(part, of)));
	rows.into_iter().map(Row::Transaction).collect()
}

fn on_date(book: &Book, date: &str) -> Vec<i64> {
	let rows = dated(book).into_iter().filter(|(on, _)| on == date);
	rows.map(|(_, amount)| amount).collect()
}

/// forecasting.md FC-2: the last payment that paid all of it sets the escrow,
/// and the envelopes an unmapped payment is recognised by.
#[test]
fn an_extra_or_part_payment_does_not_change_the_escrow_repeated() {
	for is_tracked in [true, false] {
		for is_mapped in [true, false] {
			let case = format!("tracked: {is_tracked}, mapped: {is_mapped}");
			let mut book = stored_payment(is_tracked, 15, "2027-01-12", "2026-11-16");
			for on in ["2026-11-15", "2026-12-15", "2027-01-05"] {
				if is_mapped {
					record(&mut book, "car", on, 35_000, 1_600, 5_000);
				} else {
					book.found(|_| unmapped(on, [1_600, 5_000, 28_400]));
				}
			}
			record(&mut book, "car", "2027-01-08", 5_000, 0, 0);
			assert!(on_date(&book, "2027-01-15").is_empty(), "{case}");
			let february = on_date(&book, "2027-02-15");
			assert_eq!(february[1], -5_000, "{case}");
			assert_eq!(february.iter().sum::<i64>(), -35_000, "{case}");
		}
	}
}

/// forecasting.md FC-2, Reading the last payment's split: a payment of
/// principal alone changes neither the escrow, the envelopes nor the account
/// the next ones come from.
#[test]
fn a_payment_of_principal_alone_changes_nothing_repeated() {
	let extras = [
		("savings", 40_000),
		("savings", 20_000),
		("checking", 35_000),
		("checking", 40_000),
	];
	for (from, amount) in extras {
		for is_tracked in [true, false] {
			for is_mapped in [true, false] {
				for has_bill in [true, false] {
					let case = format!(
						"{amount} from {from}, tracked: {is_tracked}, mapped: {is_mapped}, bill: {has_bill}"
					);
					let mut book = stored_payment(is_tracked, 15, "2026-12-28", "2026-10-16");
					for on in ["2026-11-15", "2026-12-15"] {
						if is_mapped {
							record(&mut book, "car", on, 35_000, 1_600, 5_000);
						} else {
							book.found(|_| unmapped(on, [1_600, 5_000, 28_400]));
						}
					}
					if has_bill {
						// loans.md LN-3 looks for escrow on a mortgage only.
						let label = AccountLabel::Mortgage.code().to_owned();
						book.found(|data| {
							let account = AccountId::new("car");
							let mut meta = data.account_meta[&account].clone();
							meta.label = Some(label.clone());
							vec![Row::AccountMeta(veritas_domain::AccountMetaRow {
								account,
								meta,
							})]
						});
						book.add("car", &to("car", 35_000, monthly("2027-01-15")));
					}
					let mut extra = draft_payment("car", "2026-12-18", amount, 0, 0);
					extra.from = AccountId::new(from);
					// Exactly the payment is a regular one, whose envelope is kept.
					if amount != 35_000 {
						extra.principal_category = CategoryId::new("extra");
					}
					book.found(|data| {
						let of = CategoryId::new("extra");
						let kept = &data.categories[&CategoryId::new("principal")];
						let made = veritas_domain::Category {
							id: of.clone(),
							name: "Extra".to_owned(),
							..kept.clone()
						};
						vec![
							Row::Category(made),
							Row::CategoryMapping(veritas_domain::CategoryMapping {
								from: of.clone(),
								to: of.clone(),
							}),
							Row::CategoryMeta(veritas_domain::CategoryMetaRow {
								meta: data.category_meta[&CategoryId::new("principal")].clone(),
								category: of,
							}),
						]
					});
					save(&mut book, &extra);
					// 35000 again in December is January's, paid early.
					let date = if amount == 35_000 {
						"2027-02-15"
					} else {
						"2027-01-15"
					};
					let forecaster = Forecaster::new(book.data()).unwrap();
					let through = day("2027-03-31");
					let flows = forecaster
						.scheduled_flows(book.today, through)
						.unwrap()
						.flows;
					let flows: Vec<_> = flows
						.iter()
						.filter(|flow| flow.date == day(date) && flow.account.as_str() != "car")
						.collect();
					let paid: i64 = flows.iter().map(|flow| flow.amount.minor()).sum();
					assert_eq!(paid, -35_000, "{case}");
					let parts: std::collections::BTreeMap<_, _> = flows
						.iter()
						.map(|flow| {
							assert_eq!(flow.account.as_str(), "checking", "{case}");
							let of = flow.category.as_ref().expect("an envelope");
							(of.as_str(), flow.amount.minor())
						})
						.collect();
					let envelopes: Vec<_> = parts.keys().copied().collect();
					assert_eq!(envelopes, ["escrow", "interest", "principal"], "{case}");
					assert_eq!(parts["escrow"], -5_000, "{case}");
				}
			}
		}
	}
}

/// forecasting.md FC-2: a payment typed for a later month leaves less for the
/// dates before it.
#[test]
fn a_payment_typed_for_a_later_month_never_pays_more_than_is_owed() {
	let mut book = typed_ahead(LoanMethod::Monthly, &[("2027-02-20", 30_000)]);
	let expected = [
		("2027-01-15", -188),
		("2027-01-15", -20_000),
		("2027-02-15", -113),
		("2027-02-20", -30_000),
		("2027-03-15", -113),
	];
	assert_eq!(dated(&book), rows_of(&expected));
	give_to_a_bill(&mut book);
	assert_eq!(dated(&book), rows_of(&expected));

	let mut untracked = Book::with("2026-12-28", |data| {
		let mut lent = labeled(AccountLabel::AutoLoan);
		lent.meta.loan_payment = Some(cents(35_000));
		lent.meta.loan_payment_day = Some(15);
		lent.rate_bps = Some(450);
		add_loan(data, "car", 85_000, lent);
	});
	record(&mut untracked, "car", "2026-12-15", 35_000, 0, 0);
	record(&mut untracked, "car", "2027-02-20", 30_000, 0, 0);
	give_to_a_bill(&mut untracked);
	let principal: i64 = dated(&untracked)
		.iter()
		.map(|(_, amount)| amount)
		.filter(|amount| **amount < -1_000)
		.sum();
	assert_eq!(principal, -50_000);
}

/// forecasting.md FC-2: a payment of interest alone, and one of principal and a
/// fee, are the month's regular payment too.
#[test]
fn interest_alone_or_a_fee_counts_toward_the_months_payment() {
	for is_tracked in [true, false] {
		for ((total, interest, fees), left) in [
			((1_505, 1_505, 0), vec![-5_000, -28_495]),
			((35_000, 0, 1_000), vec![]),
		] {
			let case = format!("tracked: {is_tracked}, {total}");
			let mut book = paid_by_hand(is_tracked, "2027-01-12");
			let mut draft = draft_payment("car", "2027-01-05", total, interest, 0);
			draft.parts.fees = cents(fees);
			draft.fees_category = (fees > 0).then(|| CategoryId::new("dues"));
			save(&mut book, &draft);
			assert_eq!(on_date(&book, "2027-01-15"), left, "{case}");
		}
	}
	let mut ahead = paid_by_hand(true, "2026-12-28");
	record(&mut ahead, "car", "2027-01-05", 1_505, 1_505, 0);
	assert_eq!(on_date(&ahead, "2027-01-05"), [-1_505]);
	assert_eq!(on_date(&ahead, "2027-01-15"), [-5_000, -28_495]);
}

fn rows_of(rows: &[(&str, i64)]) -> Vec<(String, i64)> {
	let rows = rows.iter();
	rows.map(|(date, amount)| ((*date).to_owned(), *amount))
		.collect()
}

fn on_day(bill_day: u32, weekend: Option<WeekendMove>) -> BillDate {
	BillDate::Repeat(Repeat {
		start: day(&format!("2027-01-{bill_day:02}")),
		interval: 1,
		frequency: Frequency::Monthly,
		patterns: Vec::new(),
		weekend,
		end: RepeatEnd::Never,
	})
}

/// INT-14.16. A year of payments carries a year of months, whichever day the
/// bill comes on, and a missed date changes when they are paid and not which.
#[test]
fn a_bill_on_any_day_pays_every_month_once() {
	for bill_day in 1..=28 {
		for weekend in [None, Some(WeekendMove::Before), Some(WeekendMove::After)] {
			let start = || {
				let mut book = home(|_| {});
				book.today = day("2026-12-31");
				if bill_day != 1 {
					record(&mut book, "home", "2026-12-30", 204_000, 115_625, 45_000);
				}
				book.add("home", &to("home", 204_000, on_day(bill_day, weekend)));
				book
			};
			let mut on_time = start();
			for month in 1..=12 {
				let end = format!("2027-{month:02}-28");
				on_time.run(&end);
			}
			on_time.run("2028-01-03");
			let interest: Vec<i64> = paid(&on_time)
				.into_iter()
				.filter(|(_, name, _)| name == "interest")
				.map(|(.., amount)| amount)
				.collect();
			let context = format!("{bill_day} {weekend:?}");
			assert_eq!(
				interest.len(),
				paid_dates(&on_time).len(),
				"{context}: {interest:?}"
			);
			assert!(
				interest
					.windows(2)
					.all(|pair| (0..400).contains(&(pair[0] - pair[1]))),
				"{context}: {interest:?}"
			);
		}
	}
}

fn paid_dates(book: &Book) -> std::collections::BTreeSet<String> {
	let payments = book.data().bill_payments.values();
	payments.map(|payment| payment.date.to_string()).collect()
}

#[test]
fn missed_dates_paid_later_take_the_months_they_would_have() {
	for bill_day in 1..=28 {
		let start = || {
			let mut book = home(|_| {});
			if bill_day != 1 {
				record(&mut book, "home", "2026-12-30", 204_000, 115_625, 45_000);
			}
			book.add("home", &to("home", 204_000, on_day(bill_day, None)));
			book.today = day(&format!("2027-02-{bill_day:02}"));
			book
		};
		let on = format!("2027-02-{bill_day:02}");
		let mut together = start();
		let both = together.pay("home", -408_000, &on, ThatsAll);
		let mut parts = start();
		let first = parts.pay("home", -100_000, &on, StillDue);
		let second = parts.pay("home", -308_000, &on, ThatsAll);
		let owed = |book: &Book| owed(book, "home");
		assert_eq!(owed(&together), owed(&parts), "{bill_day}");
		assert_eq!(
			interest_of(&parts, &first) + interest_of(&parts, &second),
			interest_of(&together, &both),
			"{bill_day}"
		);
		let march = format!("2027-03-{bill_day:02}");
		together.today = day(&march);
		let next = together.pay("home", -204_000, &march, ThatsAll);
		let month = interest_of(&together, &next);
		assert!((115_000..115_625).contains(&month), "{bill_day}: {month}");
	}
}

fn estimated(book: &Book, payment: &TransactionId) -> Vec<(String, i64)> {
	let estimates = book.data().estimated_interest();
	veritas_session::transactions::children(book.data(), payment)
		.iter()
		.filter(|line| estimates.contains(&line.id))
		.map(|line| {
			let category = line.category.as_ref().unwrap();
			(category.to_string(), line.amount.minor().abs())
		})
		.collect()
}

/// INT-3.6: a payment's interest is an estimate until the person changes it or
/// the bank confirms the payment.
#[test]
fn a_bills_own_interest_is_an_estimate_and_the_persons_is_not() {
	let mut book = home_due(204_000, monthly("2027-01-01"));
	book.run("2027-01-01");
	let january = posted(&book, "home", "2027-01-01");
	assert_eq!(
		estimated(&book, &january),
		[("interest".to_owned(), 115_625)]
	);

	let first = book.due("home", "2027-02-01")[0];
	book.today = first.date;
	let request = PayRequest {
		occurrence: first.date,
		showed: first.left,
		amount: cents(-204_000),
		date: first.date,
		rest: StillDue,
		lines: None,
		sides: veritas_rules::Sides::new(),
	};
	let shown = veritas_session::bills::preview_pay(
		book.data(),
		&LinkedRows::new(book.data()),
		&ScheduleId::new("home"),
		&request,
		book.today,
	)
	.unwrap()
	.lines;
	assert_eq!(shown.iter().filter(|line| line.estimate).count(), 1);
	let as_shown = PayRequest {
		lines: Some(shown.clone()),
		..request.clone()
	};
	let february = book.send("home", &as_shown).unwrap();
	assert_eq!(
		estimated(&book, &february),
		[("interest".to_owned(), 115_458)]
	);
	book.undo();

	let mut edited = shown;
	for line in &mut edited {
		let change = match line.part {
			Some(LoanPart::Interest) => -42,
			None => 42,
			Some(_) => 0,
		};
		line.amount = line.amount.checked_add(cents(change)).unwrap();
		line.estimate = line.estimate && change == 0;
	}
	let request = PayRequest {
		lines: Some(edited),
		..request
	};
	let february = book.send("home", &request).unwrap();
	assert_eq!(book.lines(&february), split(115_500, 45_000, 43_500));
	assert_eq!(estimated(&book, &february), []);
}

/// INT-13's Count in Net profit, for rows added on `dates` whose records were
/// lost: the days each rebuilt record covers.
fn rebuilt(
	lent: Lent,
	dates: &[&str],
	change: impl FnOnce(&mut BudgetData),
) -> Vec<(String, String)> {
	let mut book = Book::with("2027-04-10", |data| {
		add_loan(data, "car", 2_000_000, lent);
		for date in dates {
			let mut row = typed(&format!("added-{date}"), "car", date, -12_083);
			row.payee = None;
			row.notes = Some(LOAN_INTEREST_NOTE.to_owned());
			data.transactions.insert(row.id.clone(), row);
		}
		change(data);
	});
	let kept = book.data().interest_periods.clone();
	book.act(|data, today, _| interest::count_lost_interest(data, today))
		.unwrap();
	let periods = book.data().interest_periods.iter();
	let new = periods.filter(|(key, _)| !kept.contains_key(*key));
	new.map(|(_, period)| {
		assert_eq!((period.computed, &period.holds), (None, &None));
		(period.start.to_string(), period.end.to_string())
	})
	.collect()
}

fn days(expected: &[(&str, &str)]) -> Vec<(String, String)> {
	let days = expected.iter();
	days.map(|(from, to)| ((*from).to_owned(), (*to).to_owned()))
		.collect()
}

#[test]
fn a_monthly_loans_rebuilt_records_start_the_day_after_a_due_date() {
	let mortgage = || labeled(AccountLabel::Mortgage);
	let fifteenth = ["2027-02-15", "2027-03-15"];
	assert_eq!(
		rebuilt(mortgage(), &fifteenth, |_| {}),
		days(&[("2027-01-16", "2027-02-15"), ("2027-02-16", "2027-03-15")])
	);

	let mut due_the_10th = mortgage();
	due_the_10th.meta.loan_payment_day = Some(10);
	assert_eq!(
		rebuilt(due_the_10th.clone(), &fifteenth, |_| {}),
		days(&[("2027-02-11", "2027-02-15"), ("2027-02-16", "2027-03-15")]),
		"the loan's payment day comes before the row's"
	);

	let first = ["2027-02-01", "2027-03-01"];
	for lent in [mortgage(), labeled(AccountLabel::AutoLoan), due_the_10th] {
		let tracked = |data: &mut BudgetData| {
			track(data, "car", LoanMethod::Monthly, 1, "2027-03-02", 7_250_000);
		};
		assert_eq!(
			rebuilt(lent, &first, tracked),
			days(&[("2027-01-02", "2027-02-01"), ("2027-02-02", "2027-03-01")]),
			"the settings that are left say how it builds"
		);
	}
}

#[test]
fn a_daily_loans_first_rebuilt_record_starts_with_its_month_or_its_stretch() {
	for (stretch, from) in [
		(None, "2027-02-01"),
		(Some("2027-01-05"), "2027-02-01"),
		(Some("2027-02-10"), "2027-02-10"),
		(Some("2027-03-05"), "2027-02-01"),
	] {
		let paused = |data: &mut BudgetData| {
			if let Some(stretch) = stretch {
				pause(data, "car", stretch, None);
			}
		};
		let car = labeled(AccountLabel::AutoLoan);
		assert_eq!(
			rebuilt(car, &["2027-02-28", "2027-03-31"], paused),
			days(&[(from, "2027-02-28"), ("2027-03-01", "2027-03-31")]),
			"{stretch:?}"
		);
	}
}

#[test]
fn a_rebuilt_record_never_takes_the_days_of_one_that_was_skipped_or_waits() {
	for status in [PeriodStatus::Rejected, PeriodStatus::Held] {
		let left = |data: &mut BudgetData| {
			let row = typed("kept", "car", "2027-01-15", -4_000);
			let added = Some(row.id.clone());
			data.transactions.insert(row.id.clone(), row);
			for (start, end, status, transaction) in [
				("2026-12-16", "2027-01-15", PeriodStatus::Booked, added),
				("2027-01-16", "2027-02-15", status, None),
			] {
				let period = InterestPeriod {
					account: AccountId::new("car"),
					start: day(start),
					end: day(end),
					status,
					transaction,
					computed: None,
					holds: None,
				};
				data.interest_periods
					.insert((period.account.clone(), period.end), period);
			}
		};
		let mortgage = labeled(AccountLabel::Mortgage);
		assert_eq!(
			rebuilt(mortgage, &["2027-03-15"], left),
			days(&[("2027-02-16", "2027-03-15")]),
			"{status:?}"
		);
	}
}

#[test]
fn a_rebuilt_record_starts_after_the_added_interest_that_kept_its_own() {
	for label in [AccountLabel::AutoLoan, AccountLabel::Mortgage] {
		let recorded = |data: &mut BudgetData| {
			let row = typed("kept", "car", "2027-02-10", -4_000);
			let period = InterestPeriod {
				account: AccountId::new("car"),
				start: day("2027-01-11"),
				end: day("2027-02-10"),
				status: PeriodStatus::Booked,
				transaction: Some(row.id.clone()),
				computed: None,
				holds: None,
			};
			data.transactions.insert(row.id.clone(), row);
			data.interest_periods
				.insert((period.account.clone(), period.end), period);
		};
		assert_eq!(
			rebuilt(labeled(label), &["2027-02-28", "2027-03-31"], recorded),
			days(&[("2027-02-11", "2027-02-28"), ("2027-03-01", "2027-03-31")])
		);
	}
}
