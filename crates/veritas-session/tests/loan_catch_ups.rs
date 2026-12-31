//! docs/finance/loans.md LN-3 and LN-5.4: paying several of a loan's dates
//! together comes to what paying them one at a time would, and never to more
//! than the loan is owed.

#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

use std::collections::BTreeMap;

#[path = "support/book.rs"]
#[allow(dead_code, reason = "each test file uses its own part of the harness")]
mod book;
mod support;

use book::{Book, Lent, add_loan, bill, cents, day, exact, line, monthly, repeating};
use veritas_domain::{
	AccountId, AccountLabel, AccountMeta, BillPaymentRow, CategoryId, LoanMethod, LoanPart,
	PayeeId, Row, ScheduleId, SplitRole, Transaction, TransactionId,
};
use veritas_forecast::Forecaster;
use veritas_rules::Rest::{self, StillDue, ThatsAll};
use veritas_rules::{
	Bill, BillLine, Frequency, LinkedRows, LoanFacts, PaidLine, PayRequest, RuleBook, Sides, Wait,
};
use veritas_session::loans::{self, Parts, PaymentDraft};
use veritas_session::{bills, interest};

const FAR_FROM_PAID: i64 = 30_000_000;

fn loan(label: AccountLabel, rate_bps: Option<i64>) -> Lent {
	let meta = AccountMeta {
		label: Some(label.code().to_owned()),
		..AccountMeta::default()
	};
	Lent { meta, rate_bps }
}

fn record(book: &mut Book, loan: &str, date: &str, parts: [i64; 3]) {
	save_payment(book, &payment(loan, date, parts));
}

fn payment(loan: &str, date: &str, [interest, escrow, principal]: [i64; 3]) -> PaymentDraft {
	PaymentDraft {
		id: None,
		from: AccountId::new("checking"),
		loan: AccountId::new(loan),
		date: day(date),
		parts: Parts {
			total: cents(interest + escrow + principal),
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
		sides: Sides::new(),
	}
}

fn save_payment(book: &mut Book, draft: &PaymentDraft) {
	book.act(|data, _, clock| {
		let book = RuleBook::new(data);
		loans::record_payment(data, draft, &book, day("2027-12-31"), clock).map(|(rows, _)| rows)
	})
	.unwrap();
}

/// Loans with one recorded payment each, and what each owes after it.
fn owing(loans: &[(&str, Lent, i64, [i64; 3])]) -> Book {
	let mut book = Book::with("2026-12-02", |data| {
		for (id, meta, left, [.., principal]) in loans {
			add_loan(data, id, left + principal, meta.clone());
		}
	});
	for (id, _, _, parts) in loans {
		record(&mut book, id, "2026-12-01", *parts);
	}
	book
}

fn mortgage(left: i64) -> Book {
	let meta = loan(AccountLabel::Mortgage, Some(450));
	owing(&[("home", meta, left, [112_500, 45_000, 46_500])])
}

fn personal(rate: Option<i64>, left: i64) -> Book {
	let meta = loan(AccountLabel::PersonalLoan, rate);
	owing(&[("home", meta, left, [112_500, 0, 46_500])])
}

fn to(loan: &str, amount: Option<i64>) -> BillLine {
	BillLine {
		amount: amount.map(cents),
		payee: Some(PayeeId::new(format!("to-{loan}"))),
		category: Some(CategoryId::new("principal")),
		..BillLine::default()
	}
}

fn paying(amount: i64, start: &str) -> Bill {
	Bill {
		payee: Some(PayeeId::new("to-home")),
		category: Some(CategoryId::new("principal")),
		posts_transaction: true,
		..bill(exact(-amount), monthly(start))
	}
}

fn every_two_weeks(amount: i64) -> Bill {
	let mut date = repeating("2027-01-01", Frequency::Weekly);
	if let veritas_rules::BillDate::Repeat(repeat) = &mut date {
		repeat.interval = 2;
	}
	Bill {
		date,
		..paying(amount, "2027-01-01")
	}
}

fn with_lines(mut book: Book, amount: i64, lines: &[BillLine]) -> Book {
	let of = Bill {
		payee: Some(PayeeId::new("payee")),
		category: None,
		..paying(amount, "2027-01-01")
	};
	book.add_lines("home", &of, lines);
	book
}

fn with_bill(mut book: Book, of: &Bill) -> Book {
	book.add("home", of);
	book
}

/// Every way a bill's date can be divided, by name. Each takes what its first
/// loan owes, and what the second does when there is one.
type Shape = (&'static str, fn(i64, i64) -> Book);

const SHAPES: [Shape; 12] = [
	("a mortgage", |left, _| {
		with_bill(mortgage(left), &paying(204_000, "2027-01-01"))
	}),
	("a mortgage paid before it's due", |left, _| {
		with_bill(mortgage(left), &paying(204_000, "2026-12-25"))
	}),
	("every two weeks", |left, _| {
		with_bill(personal(Some(450), left), &every_two_weeks(102_000))
	}),
	("every two weeks with escrow", |left, _| {
		with_bill(mortgage(left), &every_two_weeks(170_000))
	}),
	("two bills in a month", |left, _| {
		let mut book = with_bill(personal(Some(450), left), &paying(100_000, "2027-01-05"));
		let mut second = paying(100_000, "2027-01-20");
		second.name = Some("Second".to_owned());
		book.add("second", &second);
		book
	}),
	("dues before the loan", |left, _| {
		let lines = [line(Some(50_000), "dues"), to("home", None)];
		with_lines(mortgage(left), 254_000, &lines)
	}),
	("dues after the loan", |left, _| {
		let lines = [to("home", Some(204_000)), line(None, "dues")];
		with_lines(mortgage(left), 254_000, &lines)
	}),
	("dues and a first date with its own amount", |left, _| {
		let lines = [line(Some(50_000), "dues"), to("home", None)];
		let mut book = with_lines(mortgage(left), 254_000, &lines);
		book.today = day("2027-01-01");
		book.give("home", "2027-01-01", Some(180_000)).unwrap();
		book
	}),
	("two loans", |left, car| {
		two_loans(left, car, &[to("car", Some(60_000)), to("home", None)])
	}),
	("two loans, the rest listed first", |left, car| {
		two_loans(left, car, &[to("home", None), to("car", Some(60_000))])
	}),
	("no rate", |left, _| {
		with_bill(personal(None, left), &paying(204_000, "2027-01-01"))
	}),
	("a first date with its own amount", |left, _| {
		let mut book = with_bill(mortgage(left), &paying(204_000, "2027-01-01"));
		book.today = day("2027-01-01");
		book.give("home", "2027-01-01", Some(130_000)).unwrap();
		book
	}),
];

fn two_loans(home: i64, car: i64, lines: &[BillLine]) -> Book {
	let meta = |rate| loan(AccountLabel::PersonalLoan, Some(rate));
	let book = owing(&[
		("home", meta(450), home, [112_500, 0, 46_500]),
		("car", meta(600), car, [25_000, 0, 35_000]),
	]);
	with_lines(book, 254_000, lines)
}

#[test]
fn the_next_payment_opens_with_the_loans_own_lines() {
	let lines = [to("home", None), to("car", Some(60_000))];
	let mut book = two_loans(FAR_FROM_PAID, 5_000_000, &lines);
	book.run("2027-01-01");
	for (loan, total, interest) in [("home", 194_000, 112_500), ("car", 60_000, 25_000)] {
		let loan = AccountId::new(loan);
		let parts = book.data().loan_payment_parts.values();
		let recorded = parts
			.filter(|part| part.loan.as_ref() == Some(&loan) && part.part == LoanPart::Interest)
			.filter_map(|part| book.data().transactions.get(&part.line))
			.max_by_key(|line| line.date);
		assert_eq!(recorded.unwrap().amount, cents(-interest));
		let opens = loans::payment_defaults(book.data(), &loan, day("2027-02-01")).unwrap();
		assert_eq!(opens.total, Some(cents(total)), "{loan}");
	}
}

/// How each loan's interest is worked out, by name.
type Method = (&'static str, Option<LoanMethod>);

const METHODS: [Method; 3] = [
	("from its rate", None),
	("tracked by the month", Some(LoanMethod::Monthly)),
	("tracked by the day", Some(LoanMethod::Daily365)),
];

/// Keeps track of the interest on each of its loans, due on the 1st.
fn tracked(book: Book, method: Option<LoanMethod>) -> Book {
	match method {
		Some(method) => tracked_from(book, method, 1, 0),
		None => book,
	}
}

fn tracked_from(mut book: Book, method: LoanMethod, due_day: u8, unpaid: i64) -> Book {
	let loans = book.data().accounts.keys().cloned();
	let loans: Vec<_> = loans
		.filter(|id| ["home", "car"].contains(&id.as_str()))
		.collect();
	for loan in loans {
		book.act(|data, today, _| {
			let mut details = interest::loan_form(data, &loan, today)?.details;
			details.rate_e8 = details.rate_e8.or(Some(4_500_000));
			details.method = method;
			details.payment_day = Some(due_day);
			details.unpaid = Some(cents(unpaid));
			details.last_payment = Some(day("2026-12-01"));
			interest::save_loan(data, &loan, &details, today).map(|change| change.rows)
		})
		.unwrap();
	}
	book
}

fn every_kind() -> impl Iterator<Item = (String, impl Fn(i64, i64) -> Book)> {
	METHODS.into_iter().flat_map(|(how, method)| {
		SHAPES.into_iter().map(move |(name, shape)| {
			let of = move |home, car| tracked(shape(home, car), method);
			(format!("{name}, {how}"), of)
		})
	})
}

struct Random(u64);

impl Random {
	fn below(&mut self, limit: i64) -> i64 {
		self.0 = self
			.0
			.wrapping_mul(6_364_136_223_846_793_005)
			.wrapping_add(1_442_695_040_888_963_407);
		i64::try_from(self.0 >> 33).unwrap() % limit
	}
}

fn owed(book: &Book, loan: &str) -> i64 {
	-loans::balance_on(book.data(), &AccountId::new(loan), day("2099-01-01"))
		.unwrap()
		.minor()
}

/// What went to each envelope and each loan.
fn paid_to(book: &Book) -> BTreeMap<String, i64> {
	let mut all = BTreeMap::new();
	for row in book.data().transactions.values() {
		if row.tombstone || row.split == SplitRole::Parent {
			continue;
		}
		let (name, amount) = match (&row.category, row.account.as_str()) {
			(Some(envelope), "checking") => (envelope.to_string(), -row.amount.minor()),
			(_, account) => (format!("in {account}"), row.amount.minor()),
		};
		*all.entry(name).or_default() += amount;
	}
	all
}

fn pay_apart(book: &mut Book, id: &str, amount: i64, today: &str, rest: Rest) -> usize {
	let mut left = amount;
	let mut rows = 0;
	for (_, due) in book.waiting(id, today) {
		let part = left.min(due);
		if part > 0 {
			book.pay(id, -part, today, rest);
			rows += 1;
		}
		left -= part;
	}
	rows
}

#[test]
fn paying_together_comes_to_the_same_as_paying_apart() {
	for (name, shape) in every_kind() {
		assert!(assert_same_either_way(&name, 25, shape) > 10, "{name}");
	}
}

/// The bill's day, the loan's own due day, and what was already owed.
#[test]
fn a_tracked_loan_paid_together_comes_to_the_same_on_any_day() {
	for bill_day in [1, 5, 15, 25] {
		for due_day in [1, 10, 31] {
			for (unpaid, first) in [(0, None), (20_000, None), (0, Some(130_000))] {
				let name = format!("the {bill_day}, due the {due_day}, {unpaid} {first:?}");
				let several = assert_same_either_way(&name, 12, |left, _| {
					let start = format!("2027-01-{bill_day:02}");
					let mut book = with_bill(mortgage(left), &paying(204_000, &start));
					book.today = day("2027-01-01");
					if first.is_some() {
						book.give("home", &start, first).unwrap();
					}
					tracked_from(book, LoanMethod::Monthly, due_day, unpaid)
				});
				assert!(several > 0, "{name}");
			}
		}
	}
}

fn assert_same_either_way(name: &str, seeds: u64, shape: impl Fn(i64, i64) -> Book) -> usize {
	let mut together_paid_several = 0;
	for seed in 0..seeds {
		let mut random = Random(seed * 7_919 + 3);
		let mut together = shape(FAR_FROM_PAID, 5_000_000);
		let mut apart = shape(FAR_FROM_PAID, 5_000_000);
		let mut today = day("2027-01-21");
		for _ in 0..6 {
			let bills = if name.starts_with("two bills in a month") {
				2
			} else {
				1
			};
			let id = ["home", "second"][usize::try_from(random.below(bills)).unwrap()];
			if random.below(2) == 0 {
				let days = u64::try_from(5 + random.below(30)).unwrap();
				today = (today.naive() + chrono::Days::new(days)).into();
			}
			(together.today, apart.today) = (today, today);
			let on = today.to_string();
			let due: i64 = together.waiting(id, &on).iter().map(|(_, left)| left).sum();
			if due == 0 {
				continue;
			}
			let amount = match random.below(2) {
				0 => due,
				_ => 1 + random.below(due),
			};
			let rest = [StillDue, StillDue, ThatsAll][usize::try_from(random.below(3)).unwrap()];
			together.pay(id, -amount, &on, rest);
			let rows = pay_apart(&mut apart, id, amount, &on, rest);
			together_paid_several += usize::from(rows > 1);
			assert_eq!(
				paid_to(&together),
				paid_to(&apart),
				"{name}, seed {seed}: {amount} on {on}"
			);
		}
	}
	together_paid_several
}

fn two_bills(home: (i64, &str), second: (i64, &str), method: LoanMethod) -> Book {
	let mut book = with_bill(personal(Some(450), FAR_FROM_PAID), &paying(home.0, home.1));
	let of = Bill {
		name: Some("Second".to_owned()),
		..paying(second.0, second.1)
	};
	book.add("second", &of);
	tracked(book, Some(method))
}

/// The interest paid since the loan was set up with 112500 of it paid.
fn interest_since(book: &Book) -> i64 {
	paid_to(book)["interest"] - 112_500
}

/// INT-4.2: a second bill's payment on a day another catches up several dates
/// takes the interest those leave, however they are paid.
#[test]
fn a_second_bill_the_same_day_takes_the_interest_the_other_leaves() {
	for together in [true, false] {
		let mut book = two_bills(
			(100_000, "2027-01-05"),
			(100_000, "2027-01-20"),
			LoanMethod::Monthly,
		);
		for (id, amount, on) in [
			("second", 70_995, "2027-01-21"),
			("home", 100_000, "2027-02-04"),
			("second", 129_005, "2027-03-10"),
			("second", 15_585, "2027-04-06"),
			("home", 277_933, "2027-04-06"),
			("second", 13_234, "2027-04-06"),
		] {
			book.today = day(on);
			if together {
				book.pay(id, -amount, on, StillDue);
			} else {
				pay_apart(&mut book, id, amount, on, StillDue);
			}
		}
		let paid = paid_to(&book);
		assert_eq!(
			(paid["interest"], paid["principal"]),
			(653_667, 112_085),
			"together: {together}"
		);
	}
}

/// INT-4.2, with 50000 of extra principal entered first. The bigger bill first
/// has January's month and no more.
#[test]
fn two_bills_on_one_day_share_its_months() {
	let mut book = two_on_one_day(&["home", "second"], [112_500, 0]);
	for (on, interest) in [("2027-02-05", 112_500), ("2027-03-05", 111_594)] {
		assert_eq!(home_fills(&mut book, on), interest, "{on}");
	}
}

/// The known limit under INT-4.2's "One bill looks ahead": with the smaller bill
/// first, 125000 is filled in where 112500 is due, and February is already paid.
#[test]
fn known_limit_a_smaller_bill_entered_first_leaves_the_bigger_two_months() {
	let mut book = two_on_one_day(&["second", "home"], [100_000, 125_000]);
	assert_eq!(home_fills(&mut book, "2027-02-05"), 112_016);
}

/// Correcting the limit above: what is left of January typed over the bigger
/// bill's interest gives the months after what they have with the bigger first.
#[test]
fn what_is_left_of_the_month_typed_on_the_bigger_bill_corrects_the_ones_after() {
	let mut book = two_on_one_day(&["second", "home"], [100_000, 125_000]);
	let left = PaymentDraft {
		id: book.posted("home", "2027-01-05"),
		..payment("home", "2027-01-05", [12_500, 0, 191_500])
	};
	assert!(left.id.is_some());
	save_payment(&mut book, &left);
	for (on, interest) in [("2027-02-05", 112_500), ("2027-03-05", 111_594)] {
		assert_eq!(home_fills(&mut book, on), interest, "{on}");
	}
}

fn two_on_one_day(order: &[&str; 2], interest: [i64; 2]) -> Book {
	let on = "2027-01-05";
	let mut book = two_bills((204_000, on), (100_000, on), LoanMethod::Monthly);
	book.today = day(on);
	record(&mut book, "home", on, [0, 0, 50_000]);
	for (id, interest) in order.iter().zip(interest) {
		let before = interest_since(&book);
		let amount = if *id == "home" { 204_000 } else { 100_000 };
		book.pay(id, -amount, on, StillDue);
		assert_eq!(interest_since(&book) - before, interest, "{order:?} {id}");
	}
	book
}

fn home_fills(book: &mut Book, on: &str) -> i64 {
	let before = interest_since(book);
	book.today = day(on);
	book.pay("home", -204_000, on, StillDue);
	interest_since(book) - before
}

/// Each payment is a bill, its interest and its principal, entered by hand on
/// Jan 1 in this order. Gives what home is filled in with on Feb 1.
fn february_after(payments: [(&str, [i64; 2]); 2], second: i64) -> i64 {
	let on = "2027-01-01";
	let mut book = two_bills((204_000, on), (second, on), LoanMethod::Monthly);
	for (bill, [interest, principal]) in payments {
		pay_parts(&mut book, bill, on, [interest, 0, principal]);
	}
	home_fills(&mut book, "2027-02-01")
}

/// The known limit under INT-4.2's "One bill looks ahead": home's principal closes
/// January at 12500, so the 100000 counts toward February. The two are January's
/// 112500, so 111782 is due.
#[test]
fn known_limit_less_than_the_month_typed_on_the_bigger_bill_leaves_the_next_one_short() {
	let payments = [("home", [12_500, 191_500]), ("second", [100_000, 0])];
	assert_eq!(february_after(payments, 100_000), 11_782);
}

/// Correcting the limit above: February typed at the right 111782 leaves March at
/// 0, where 111436 is right. January's whole 112500 on the bigger bill's payment
/// puts every later month right.
#[test]
fn a_months_interest_put_on_the_bigger_bill_corrects_the_ones_after() {
	let on = "2027-01-01";
	let january = || {
		let mut book = two_bills((204_000, on), (100_000, on), LoanMethod::Monthly);
		pay_parts(&mut book, "home", on, [12_500, 0, 191_500]);
		pay_parts(&mut book, "second", on, [100_000, 0, 0]);
		book
	};

	let mut typed = january();
	pay_parts(&mut typed, "home", "2027-02-01", [111_782, 0, 92_218]);
	assert_eq!(home_fills(&mut typed, "2027-03-01"), 0);

	let mut edited = january();
	let paid = paid_to(&edited);
	edited.today = day("2027-01-20");
	for (bill, parts) in [("home", [112_500, 0, 91_500]), ("second", [0, 0, 100_000])] {
		let draft = PaymentDraft {
			id: edited.posted(bill, on),
			..payment("home", on, parts)
		};
		assert!(draft.id.is_some(), "{bill}");
		save_payment(&mut edited, &draft);
	}
	assert_eq!(paid_to(&edited), paid, "the day's totals stay");
	for (month, interest) in [
		("2027-02-01", 111_782),
		("2027-03-01", 111_436),
		("2027-04-01", 111_089),
	] {
		assert_eq!(home_fills(&mut edited, month), interest, "{month}");
	}
}

/// INT-4.2: 40000 is less than half of February, so all of it is still due.
#[test]
fn interest_short_of_half_the_next_month_counts_toward_none() {
	let payments = [("home", [72_500, 131_500]), ("second", [40_000, 0])];
	assert_eq!(february_after(payments, 40_000), 112_007);
}

/// INT-4.2: interest paid early closes no month short. The lender takes 100 less
/// than we work out for January and for February, so 200 is still due.
#[test]
fn interest_paid_early_leaves_what_it_lacks_due() {
	let book = with_bill(
		personal(Some(450), FAR_FROM_PAID),
		&paying(112_400, "2027-02-01"),
	);
	let mut book = tracked(book, Some(LoanMethod::Monthly));
	for on in ["2027-01-01", "2027-01-05"] {
		book.today = day(on);
		record(&mut book, "home", on, [112_400, 0, 0]);
	}
	assert_eq!(home_fills(&mut book, "2027-02-01"), 200);
}

/// INT-4.2: a bill that looks ahead is filled in with what is still owed and the
/// month due next.
#[test]
fn one_bill_looks_ahead_with_what_is_still_owed() {
	let book = with_bill(
		personal(Some(450), FAR_FROM_PAID),
		&paying(204_000, "2027-01-28"),
	);
	let mut book = tracked(book, Some(LoanMethod::Monthly));
	book.today = day("2027-01-01");
	record(&mut book, "home", "2027-01-01", [112_490, 0, 0]);
	assert_eq!(home_fills(&mut book, "2027-01-28"), 112_510);
}

/// The payments with no interest part we ask about.
fn asked_about(book: &Book) -> usize {
	let linked = LinkedRows::new(book.data());
	let facts = LoanFacts::new(&linked, &AccountId::new("home"), book.today).unwrap();
	facts.missing_interest(|_| true).unwrap().len()
}

/// INT-4.2: extra principal with no bill only lowers the balance, wherever it is
/// entered among a day's bills. February's month was already worked out on Jan 1,
/// so only a daily loan has less of it, 12 days at 4.5% on the 20000.
#[test]
fn extra_principal_takes_no_interest_from_a_days_bills() {
	const EXTRA: (&str, i64) = ("extra", 20_000);
	let second = ("second", 20_000);
	let (whole, first, rest) = (("home", 204_000), ("home", 60_000), ("home", 144_000));
	for (method, january, february) in [
		(LoanMethod::Monthly, 112_500, [112_500, 112_500]),
		(LoanMethod::Daily365, 179_000, [50_316, 50_286]),
	] {
		for day_of in [
			vec![second, whole],
			vec![whole, second],
			vec![first, second, rest],
			vec![second, first, rest],
			vec![first, rest, second],
		] {
			let fill = |payments: &[(&str, i64)]| {
				let meta = mortgage(FAR_FROM_PAID);
				let mut book = with_bill(meta, &paying(204_000, "2027-01-01"));
				let of = Bill {
					name: Some("Second".to_owned()),
					..paying(20_000, "2027-01-01")
				};
				book.add("second", &of);
				let mut book = tracked(book, Some(method));
				let mut each = Vec::new();
				let on = "2027-01-20";
				book.today = day(on);
				for (id, amount) in payments {
					let before = interest_since(&book);
					if *id == "extra" {
						record(&mut book, "home", on, [0, 0, *amount]);
					} else {
						book.pay(id, -amount, on, StillDue);
						each.push(interest_since(&book) - before);
					}
				}
				assert_eq!(asked_about(&book), 0, "{payments:?}");
				assert_eq!(interest_since(&book), january, "{payments:?}");
				book.today = day("2027-02-01");
				book.pay("home", -204_000, "2027-02-01", StillDue);
				(each, interest_since(&book) - january)
			};
			let (each, next) = fill(&day_of);
			assert_eq!(next, february[0], "{day_of:?}");
			for at in 0..=day_of.len() {
				let mut payments = day_of.clone();
				payments.insert(at, EXTRA);
				let expected = (each.clone(), february[1]);
				assert_eq!(fill(&payments), expected, "{payments:?}");
			}
		}
	}
}

/// INT-4.2: with the second bill entered first, the later-dated one, January is
/// paid in full and February has its own month.
#[test]
fn a_second_bill_entered_first_leaves_the_next_month_its_interest() {
	let mut book = two_bills(
		(204_000, "2027-01-01"),
		(20_000, "2027-01-20"),
		LoanMethod::Monthly,
	);
	for (id, amount, on, interest) in [
		("second", 20_000, "2027-01-25", 20_000),
		("home", 204_000, "2027-01-25", 92_500),
		("home", 204_000, "2027-02-01", 112_500),
	] {
		let before = interest_since(&book);
		book.today = day(on);
		book.pay(id, -amount, on, StillDue);
		assert_eq!(interest_since(&book) - before, interest, "{id} {on}");
	}
}

/// Two bills on one loan, made with the first one's id the lower.
fn posting(meta: Book, bills: [(&str, i64); 2], from: &str, method: LoanMethod) -> Book {
	let mut book = meta;
	for (id, amount) in bills {
		let of = Bill {
			name: Some(id.to_owned()),
			..paying(amount, from)
		};
		book.add(id, &of);
	}
	tracked(book, Some(method))
}

/// The interest dated each of `days`, every payment of the day in the order it
/// was posted.
fn interest_on(book: &Book, days: &[String]) -> Vec<Vec<i64>> {
	let data = book.data();
	let of_day = |on: &String| {
		let mut rows: Vec<_> = data.bill_payments.keys().map(|id| book.row(id)).collect();
		rows.retain(|row| row.date == day(on));
		rows.sort_by(|a, b| a.sort_order.total_cmp(&b.sort_order));
		let places: Vec<f64> = rows.iter().map(|row| row.sort_order).collect();
		assert!(places.is_sorted_by(|a, b| a < b), "{places:?}");
		let interest = |row: &&Transaction| lines_of(book, &row.id).get("interest").copied();
		rows.iter()
			.map(|row| interest(row).unwrap_or_default())
			.collect()
	};
	days.iter().map(of_day).collect()
}

fn first_months(from: &str) -> [String; 4] {
	["01", "02", "03", "04"].map(|month| from.replace("-01-", &format!("-{month}-")))
}

/// INT-4.2: which bill was made first, and the ids their payments get, change
/// nothing about what the daily run records.
#[test]
fn bills_posted_together_put_the_same_to_interest_whatever_their_ids() {
	type Months = [[i64; 2]; 4];
	let monthly = LoanMethod::Monthly;
	let cases: [(i64, i64, &str, LoanMethod, Months); 8] = [
		(
			204_000,
			100_000,
			"2027-01-01",
			monthly,
			[[112_500, 0], [111_782, 0], [111_061, 0], [110_338, 0]],
		),
		(
			204_000,
			100_000,
			"2027-01-05",
			monthly,
			[[112_500, 0], [112_500, 0], [111_782, 0], [111_064, 0]],
		),
		(
			80_000,
			60_000,
			"2027-01-01",
			monthly,
			[
				[80_000, 32_500],
				[80_000, 32_397],
				[80_000, 32_293],
				[80_000, 32_189],
			],
		),
		(
			80_000,
			60_000,
			"2027-01-05",
			monthly,
			[
				[80_000, 32_500],
				[80_000, 32_500],
				[80_000, 32_397],
				[80_000, 32_294],
			],
		),
		(
			100_000,
			100_000,
			"2027-01-01",
			monthly,
			[
				[100_000, 12_500],
				[100_000, 12_172],
				[100_000, 11_843],
				[100_000, 11_512],
			],
		),
		(
			204_000,
			20_000,
			"2027-01-01",
			monthly,
			[[112_500, 0], [112_082, 0], [111_662, 0], [111_241, 0]],
		),
		(
			204_000,
			100_000,
			"2027-01-01",
			LoanMethod::Daily365,
			[[114_658, 0], [113_934, 0], [102_252, 0], [112_436, 0]],
		),
		(
			80_000,
			60_000,
			"2027-01-01",
			LoanMethod::Daily365,
			[
				[80_000, 34_658],
				[80_000, 34_561],
				[80_000, 23_386],
				[80_000, 34_324],
			],
		),
	];
	for (bigger, smaller, from, method, expected) in cases {
		let days = first_months(from);
		for bills in [
			[("a", bigger), ("b", smaller)],
			[("a", smaller), ("b", bigger)],
		] {
			for time in 0..6 {
				let mut each = posting(personal(Some(450), FAR_FROM_PAID), bills, from, method);
				let mut at_once = Book::with("2026-12-02", |data| data.clone_from(each.data()));
				days.iter().for_each(|on| each.run(on));
				at_once.run(&days[3]);
				for (how, book) in [("each month", &each), ("all at once", &at_once)] {
					let found = interest_on(book, &days);
					assert_eq!(
						found, expected,
						"{bills:?} {from} {method:?}, {how}, {time}"
					);
				}
			}
		}
	}
}

/// FC-2: the forecast takes bills on one day in the order the daily run posts them,
/// whatever their ids.
#[test]
fn the_forecast_takes_bills_on_one_day_as_they_post() {
	let from = "2027-01-05";
	let days = first_months(from);
	for (most, least) in [(204_000, 100_000), (204_000, 20_000), (80_000, 60_000)] {
		for method in [LoanMethod::Monthly, LoanMethod::Daily365] {
			for ids in [["a", "b"], ["b", "a"]] {
				let mut bills = [(ids[0], most), (ids[1], least)];
				bills.sort_unstable();
				let mut book = posting(personal(Some(450), FAR_FROM_PAID), bills, from, method);
				let forecast = Forecaster::new(book.data()).unwrap();
				let flows = forecast.scheduled_flows(book.today, day(&days[3]));
				let flows = flows.unwrap().flows;
				let interest = |on: &String, id: &str| -> i64 {
					let of_it = flows.iter().filter(|flow| {
						flow.date == day(on)
							&& flow.schedule == Some(ScheduleId::new(id))
							&& flow.category == Some(CategoryId::new("interest"))
					});
					of_it.map(|flow| -flow.amount.minor()).sum()
				};
				let forecast: Vec<Vec<i64>> = days
					.iter()
					.map(|on| ids.iter().map(|id| interest(on, id)).collect())
					.collect();
				days.iter().for_each(|on| book.run(on));
				assert_eq!(forecast, interest_on(&book, &days), "{bills:?} {method:?}");
			}
		}
	}
}

/// INT-4.2: the most is what the loan itself gets. Home's 120000 has 45000 of
/// escrow in it, so the bill of 100000 posts first.
#[test]
fn escrow_is_left_out_of_which_bill_pays_the_most() {
	let from = "2027-01-01";
	let meta = loan(AccountLabel::Mortgage, Some(450));
	for bills in [
		[("a", 120_000), ("b", 100_000)],
		[("a", 100_000), ("b", 120_000)],
	] {
		let paid = [70_000, 45_000, 5_000];
		let home = owing(&[("home", meta.clone(), FAR_FROM_PAID, paid)]);
		let mut book = posting(home, bills, from, LoanMethod::Monthly);
		book.run(from);
		let found = interest_on(&book, &[from.to_owned()]);
		assert_eq!(found, [[100_000, 12_500]], "{bills:?}");
	}
}

/// Bills on different loans keep the order they had.
#[test]
fn only_bills_on_one_loan_post_the_bigger_first() {
	let meta = loan(AccountLabel::PersonalLoan, Some(450));
	let owed = |id| (id, meta.clone(), FAR_FROM_PAID, [112_500, 0, 46_500]);
	let mut book = owing(&[owed("home"), owed("car")]);
	for (id, loan, amount) in [("a", "car", 90_000), ("b", "home", 204_000)] {
		let of = Bill {
			payee: Some(PayeeId::new(format!("to-{loan}"))),
			..paying(amount, "2027-01-01")
		};
		book.add(id, &of);
	}
	book.run("2027-01-01");
	let paid = book.data().bill_payments.iter();
	let mut paid: Vec<_> = paid
		.map(|(id, paid)| (book.row(id).sort_order, paid.bill.as_str().to_owned()))
		.collect();
	paid.sort_by(|a, b| a.0.total_cmp(&b.0));
	let order: Vec<&str> = paid.iter().map(|(_, bill)| bill.as_str()).collect();
	assert_eq!(order, ["a", "b"]);
}

/// A run's payments come one after the other, each with the two sides of its
/// transfer together, after what was added in the same millisecond and before
/// what is entered in the next.
#[test]
fn payments_posted_together_keep_their_order() {
	let bills = [("a", 80_000), ("b", 60_000)];
	let from = "2027-01-01";
	let home = personal(Some(450), FAR_FROM_PAID);
	let mut book = posting(home, bills, from, LoanMethod::Monthly);
	let places = |book: &Book| -> Vec<f64> {
		let ids = book.data().bill_payments.keys();
		let mut found: Vec<f64> = ids.map(|id| book.row(id).sort_order).collect();
		found.sort_by(f64::total_cmp);
		found
	};
	let now = 1_800_000_000_000.0;
	let run = |book: &mut Book, on: &str| {
		book.act(|data, _, _| bills::advance(data, day(on), now).map(|planned| planned.rows))
			.unwrap();
		places(book)
	};
	let first = run(&mut book, "2027-04-01");
	let both = run(&mut book, "2027-06-01");
	assert_eq!((first.len(), both.len()), (8, 12));
	assert_eq!(both[..8], first);
	assert!(both.is_sorted_by(|a, b| a < b), "{both:?}");
	assert!(both.iter().all(|place| (now..now + 1.0).contains(place)));
	let data = book.data();
	for row in data.transactions.values() {
		if let Some(other) = &row.transfer
			&& let Some(other) = data.transactions.get(other)
			&& matches!(
				(&row.split, &other.split),
				(SplitRole::None, SplitRole::None)
			) {
			assert_eq!(row.sort_order, other.sort_order);
		}
		if let SplitRole::Child { .. } = row.split {
			assert!([-1.0, -2.0].contains(&row.sort_order));
		}
	}
}

#[test]
fn catching_up_never_overpays_a_loan() {
	for (name, shape) in every_kind() {
		for seed in 0..40 {
			let mut random = Random(seed * 104_729 + 11);
			let home = 20_000 + random.below(500_000);
			let car = 25_000 + random.below(150_000);
			let mut book = shape(home, car);
			let today = ["2027-02-10", "2027-03-05"][usize::try_from(random.below(2)).unwrap()];
			book.today = day(today);
			let pieces = 1 + random.below(3);
			for piece in 1..=pieces {
				let asked = book.opening("home", today);
				if asked == 0 {
					break;
				}
				let amount = if piece == pieces {
					asked
				} else {
					1 + random.below(asked)
				};
				book.pay("home", -amount, today, StillDue);
				for loan in ["home", "car"] {
					let known = book.data().accounts.contains_key(&AccountId::new(loan));
					assert!(
						!known || owed(&book, loan) >= 0,
						"{name}, seed {seed}: {loan} is overpaid by {amount} of {asked}"
					);
				}
			}
			let waiting = book.waiting("home", today);
			let still_due = waiting.iter().any(|(date, _)| date.as_str() <= today);
			assert!(
				!still_due || owed(&book, "home") == 0,
				"{name}, seed {seed}: {waiting:?}"
			);
		}
	}
}

/// INT-4.2: a payment covers every month due by its own day first, so money
/// for January also covers February's interest once that is due.
#[test]
fn a_tracked_loan_paid_in_pieces_covers_both_months() {
	let book = with_bill(mortgage(30_000_000), &paying(204_000, "2027-01-01"));
	let mut book = tracked(book, Some(LoanMethod::Monthly));
	let mut paid = Vec::new();
	for (on, amount) in [
		("2027-01-01", 30_000),
		("2027-02-01", 204_000),
		("2027-02-01", 174_000),
		("2027-03-01", 204_000),
	] {
		book.today = day(on);
		let row = book.pay("home", -amount, on, StillDue);
		let lines = lines_of(&book, &row);
		paid.push(["interest", "escrow", "principal"].map(|of| lines.get(of).map_or(0, |of| *of)));
	}
	assert_eq!(
		paid,
		[
			[30_000, 0, 0],
			[159_000, 45_000, 0],
			[36_000, 45_000, 93_000],
			[112_151, 45_000, 46_849]
		]
	);
}

/// A date paid at an amount of its own says little about the next one.
#[test]
fn a_short_dates_escrow_isnt_the_next_dates() {
	for (how, method) in METHODS {
		let short = || {
			let mut book = with_bill(mortgage(FAR_FROM_PAID), &paying(204_000, "2027-01-01"));
			book.today = day("2027-01-01");
			book.give("home", "2027-01-01", Some(130_000)).unwrap();
			tracked(book, method)
		};
		let mut apart = short();
		apart.pay("home", -130_000, "2027-01-01", StillDue);
		apart.today = day("2027-02-01");
		let row = apart.pay("home", -204_000, "2027-02-01", StillDue);
		assert_eq!(lines_of(&apart, &row)["escrow"], 45_000, "{how}");
	}
}

/// Mark Paid on the first waiting date, with each part typed in.
fn pay_parts(book: &mut Book, bill: &str, on: &str, [interest, escrow, principal]: [i64; 3]) {
	book.today = day(on);
	let first = book.due(bill, on)[0];
	let parts = [
		("interest", interest, Some(LoanPart::Interest)),
		("escrow", escrow, Some(LoanPart::Escrow)),
		("principal", principal, None),
	];
	let lines = parts.into_iter().filter(|(_, amount, _)| *amount > 0);
	let lines = lines.map(|(category, amount, part)| PaidLine {
		amount: cents(-amount),
		payee: part.is_none().then(|| PayeeId::new("to-home")),
		category: Some(CategoryId::new(category)),
		notes: None,
		loan: Some(AccountId::new("home")),
		part,
		estimate: false,
	});
	let request = PayRequest {
		occurrence: first.date,
		showed: first.left,
		amount: cents(-(interest + escrow + principal)),
		date: day(on),
		rest: StillDue,
		lines: Some(lines.collect()),
		sides: Sides::new(),
	};
	book.send(bill, &request).unwrap();
}

/// The bill's amount changes after January is paid.
fn raise(book: &mut Book, to: i64) {
	let id = ScheduleId::new("home");
	book.act(|data, today, _| {
		veritas_session::bills::edit_bill(data, &id, &paying(to, "2027-01-01"), today)
	})
	.unwrap();
}

#[test]
fn a_raised_bill_keeps_what_its_last_payment_had() {
	for (how, method) in METHODS {
		let meta = loan(AccountLabel::Mortgage, Some(450));
		let old = owing(&[("home", meta, FAR_FROM_PAID, [112_500, 41_000, 46_500])]);
		let mut book = tracked(with_bill(old, &paying(204_000, "2027-01-01")), method);
		pay_parts(&mut book, "home", "2027-01-01", [112_500, 45_000, 46_500]);
		raise(&mut book, 209_000);
		book.run("2027-02-01");
		assert_eq!(
			book.wait("home"),
			Some(Wait::Amount {
				last: cents(204_000),
				now: cents(209_000)
			}),
			"{how}"
		);
		let row = book.pay("home", -209_000, "2027-02-01", StillDue);
		assert_eq!(lines_of(&book, &row)["escrow"], 45_000, "{how}");
	}
	for extra in [false, true] {
		let mut book = with_bill(
			personal(None, FAR_FROM_PAID),
			&paying(204_000, "2027-01-01"),
		);
		if extra {
			pay_parts(&mut book, "home", "2027-01-01", [112_500, 0, 137_500]);
		} else {
			book.run("2027-01-01");
		}
		pay_parts(&mut book, "home", "2027-02-01", [90_000, 0, 114_000]);
		raise(&mut book, 210_000);
		book.run("2027-03-01");
		let row = book.posted("home", "2027-03-01").expect("it posts");
		assert_eq!(lines_of(&book, &row)["interest"], 90_000, "{extra}");
	}
}

/// A bank's row its bill's rule linked has no payment record.
#[test]
fn a_linked_row_with_no_record_is_judged_by_its_own_amount() {
	let mut book = with_bill(
		personal(None, FAR_FROM_PAID),
		&paying(204_000, "2027-01-01"),
	);
	pay_parts(&mut book, "home", "2027-01-01", [112_500, 0, 137_500]);
	let january = book.posted("home", "2027-01-01").unwrap();
	pay_parts(&mut book, "home", "2027-02-01", [90_000, 0, 114_000]);
	book.act(|_, _, _| {
		let transaction = january.clone();
		let gone = BillPaymentRow {
			transaction,
			value: None,
		};
		Ok(vec![Row::BillPayment(gone)])
	})
	.unwrap();
	raise(&mut book, 210_000);
	book.run("2027-03-01");
	let row = book.posted("home", "2027-03-01").expect("it posts");
	assert_eq!(lines_of(&book, &row)["interest"], 90_000);
}

/// January's whole amount is still the bill's, so February's says nothing new.
#[test]
fn a_date_closed_short_after_reaching_principal_leaves_the_bill_posting() {
	let mut book = with_bill(mortgage(FAR_FROM_PAID), &paying(204_000, "2027-01-01"));
	book.run("2027-01-01");
	book.today = day("2027-02-01");
	book.pay("home", -180_000, "2027-02-01", ThatsAll);
	book.run("2027-03-01");
	let row = book.posted("home", "2027-03-01").expect("it posts");
	assert_eq!(lines_of(&book, &row)["escrow"], 45_000);
}

/// A catch-up closed short: its last date had no escrow.
#[test]
fn a_catch_up_closed_short_leaves_the_later_months_right() {
	let book = with_bill(mortgage(FAR_FROM_PAID), &paying(204_000, "2027-01-05"));
	let mut book = tracked(book, Some(LoanMethod::Monthly));
	book.today = day("2027-02-10");
	book.pay("home", -224_000, "2027-02-10", ThatsAll);
	for on in ["2027-03-05", "2027-04-05"] {
		book.today = day(on);
		let row = book.pay("home", -204_000, on, StillDue);
		assert_eq!(
			lines_of(&book, &row),
			of(&[("interest", 159_000), ("escrow", 45_000)]),
			"{on}"
		);
	}
}

/// A mortgage whose earlier payment had no escrow, and January's 204000.
fn no_escrow_yet(method: Option<LoanMethod>, bill: i64) -> Book {
	let meta = loan(AccountLabel::Mortgage, Some(450));
	let book = owing(&[("home", meta, FAR_FROM_PAID, [112_500, 0, 0])]);
	tracked(with_bill(book, &paying(bill, "2027-01-01")), method)
}

#[test]
fn nothing_posts_on_its_own_from_a_payment_that_may_be_missing_escrow() {
	for (how, method) in METHODS {
		let mut book = no_escrow_yet(method, 204_000);
		book.today = day("2027-01-01");
		book.give("home", "2027-01-01", Some(100_000)).unwrap();
		book.pay("home", -100_000, "2027-01-01", StillDue);
		book.run("2027-02-01");
		assert_eq!(book.posted("home", "2027-02-01"), None, "{how}");
		assert_eq!(book.wait("home"), Some(Wait::FirstPayment), "{how}");
	}
	let mut book = no_escrow_yet(Some(LoanMethod::Monthly), 204_000);
	pay_parts(&mut book, "home", "2027-01-20", [193_807, 10_193, 0]);
	book.run("2027-02-01");
	assert_eq!(book.posted("home", "2027-02-01"), None);
	assert_eq!(book.wait("home"), Some(Wait::FirstPayment));
}

#[test]
fn a_mortgage_that_pays_only_interest_posts_on_its_own() {
	for (how, method) in METHODS {
		let mut book = no_escrow_yet(method, 112_500);
		book.today = day("2027-01-01");
		book.pay("home", -112_500, "2027-01-01", StillDue);
		book.run("2027-02-01");
		assert!(book.posted("home", "2027-02-01").is_some(), "{how}");
	}
}

fn lines_of(book: &Book, row: &TransactionId) -> BTreeMap<String, i64> {
	let mut all = BTreeMap::new();
	for (name, amount) in book.lines(row) {
		*all.entry(name).or_default() += amount;
	}
	all
}

fn of(lines: &[(&str, i64)]) -> BTreeMap<String, i64> {
	lines
		.iter()
		.map(|(name, amount)| ((*name).to_owned(), *amount))
		.collect()
}

#[test]
fn two_dates_with_dues_clear_the_loan_whichever_line_comes_first() {
	let dues_first = [line(Some(30_000), "dues"), to("home", None)];
	let loan_first = [to("home", None), line(Some(30_000), "dues")];
	for lines in [dues_first, loan_first] {
		let mut book = with_lines(mortgage(40_000), 234_000, &lines);
		book.today = day("2027-02-01");
		assert_eq!(book.opening("home", "2027-02-01"), 190_300);
		let row = book.pay("home", -190_300, "2027-02-01", StillDue);
		assert_eq!(
			lines_of(&book, &row),
			of(&[
				("interest", 300),
				("escrow", 90_000),
				("principal", 40_000),
				("dues", 60_000)
			])
		);
		assert_eq!(owed(&book, "home"), 0);
		assert_eq!(book.left("home", "2027-02-28"), 0);
	}
}

#[test]
fn a_loan_that_runs_out_beside_another_still_gets_both_months_interest() {
	let home_first = [to("home", Some(100_000)), to("car", None)];
	let car_first = [to("car", None), to("home", Some(100_000))];
	for lines in [home_first, car_first] {
		let meta = || loan(AccountLabel::PersonalLoan, Some(600));
		let book = owing(&[
			("home", meta(), 40_000, [200, 0, 40_000]),
			("car", meta(), 990_100, [5_000, 0, 40_000]),
		]);
		let mut book = with_lines(book, 204_000, &lines);
		book.today = day("2027-02-01");
		assert_eq!(book.opening("home", "2027-02-01"), 408_000);
		let row = book.pay("home", -408_000, "2027-02-01", StillDue);
		assert_eq!(
			lines_of(&book, &row),
			of(&[("interest", 400 + 9_902), ("principal", 40_000 + 357_698)])
		);
		assert_eq!(owed(&book, "home"), 0);
		assert_eq!(owed(&book, "car"), 990_100 - 357_698);
	}
}

#[test]
fn a_two_week_bill_caught_up_across_months_pays_each_month_once() {
	let mut book = with_bill(
		personal(Some(450), FAR_FROM_PAID),
		&every_two_weeks(102_000),
	);
	let mut interest = Vec::new();
	for (on, dates) in [
		("2027-01-01", 1),
		("2027-01-15", 1),
		("2027-02-12", 2),
		("2027-02-26", 1),
	] {
		book.today = day(on);
		let row = book.pay("home", -102_000 * dates, on, StillDue);
		interest.push(lines_of(&book, &row)["interest"]);
	}
	assert_eq!(interest, [37_500, 37_500, 93_508, 56_008]);
}
