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

use book::{Book, Lent, add_loan, bill, cents, day, exact, line, monthly};
use veritas_domain::{
	AccountId, AccountKind, AccountLabel, AccountMeta, BudgetData, CategoryGroupId, CategoryId,
	CategoryMeta, CategoryMetaRow, LoanPart, Money, PayeeId, Row, ScheduleId, SmallestUnit,
	SplitRole, Transaction, TransactionId,
};
use veritas_forecast::{Certainty, FlowKind, Forecaster};
use veritas_rules::Rest::{StillDue, ThatsAll};
use veritas_rules::{
	Bill, BillDate, BillLine, Frequency, PaidLine, PayRequest, Repeat, RepeatEnd, Wait, WeekendMove,
};
use veritas_session::loans::{self, Parts, PaymentDraft};
use veritas_session::transactions::{self, Draft, Line};

const OWED: i64 = 30_000_000;

fn month_interest(owed: Money, rate_e8: i64) -> Money {
	veritas_domain::month_interest(owed, rate_e8, SmallestUnit::CENT).unwrap()
}

fn mortgage(rate_bps: Option<i64>) -> Lent {
	let meta = AccountMeta {
		label: Some(AccountLabel::Mortgage.code().to_owned()),
		lender: Some("First Lender".to_owned()),
		..AccountMeta::default()
	};
	Lent { meta, rate_bps }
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
	record_to(book, "home", date, [total, interest, escrow]);
}

fn record_to(book: &mut Book, loan: &str, date: &str, [total, interest, escrow]: [i64; 3]) {
	let draft = PaymentDraft {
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
	};
	book.act(|data, _, clock| {
		let book = veritas_rules::RuleBook::new(data);
		loans::record_payment(data, &draft, &book, day("2027-12-31"), clock).map(|(rows, _)| rows)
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
fn a_catch_up_paid_short_pays_the_first_date_whole_before_the_next() {
	let mut book = home();
	book.today = day("2027-02-01");
	let id = book.pay("home", -300_000, "2027-02-01", StillDue);
	assert_eq!(book.lines(&id), split(208_500, 45_000, 46_500));
	let rest = book.pay("home", -108_000, "2027-02-02", ThatsAll);
	assert_eq!(book.lines(&rest), split(16_500, 45_000, 46_500));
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
		meta.meta.label = Some(AccountLabel::PersonalLoan.code().to_owned());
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
		estimate: false,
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
				sides: veritas_rules::Sides::new(),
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

fn hide(book: &mut Book, envelope: &str, hidden: bool) {
	book.act(|data, _, _| {
		let mut category = data.categories[&CategoryId::new(envelope)].clone();
		category.hidden = hidden;
		Ok(vec![Row::Category(category)])
	})
	.unwrap();
}

/// Closing or archiving an envelope puts it out of the menus.
fn archive(book: &mut Book, envelope: &str) {
	book.act(|data, today, _| {
		let id = CategoryId::new(envelope);
		let meta = CategoryMeta {
			kind: data.category_meta.get(&id).and_then(|meta| meta.kind),
			tax_bucket: None,
			archived_on: Some(today),
		};
		Ok(vec![Row::CategoryMeta(CategoryMetaRow {
			category: id,
			meta,
		})])
	})
	.unwrap();
}

/// Moves an envelope to a group of its own and hides the group.
fn hide_group_of(book: &mut Book, envelope: &str) {
	book.act(|data, _, _| {
		let mut category = data.categories[&CategoryId::new(envelope)].clone();
		let mut group = data.category_groups[&category.group].clone();
		group.id = CategoryGroupId::new("put-away");
		group.name = "Put away".to_owned();
		group.hidden = true;
		category.group = group.id.clone();
		Ok(vec![Row::CategoryGroup(group), Row::Category(category)])
	})
	.unwrap();
}

fn envelopes(book: &Book) -> [Option<String>; 3] {
	let known = loans::payment_defaults(book.data(), &AccountId::new("home"), book.today).unwrap();
	[
		known.interest_category,
		known.escrow_category,
		known.principal_category,
	]
	.map(|envelope| envelope.map(|id| id.to_string()))
}

#[test]
fn an_envelope_put_away_is_never_a_payments_starting_choice() {
	let all = ["interest", "escrow", "principal"];
	for (at, name) in all.into_iter().enumerate() {
		for put_away in [
			|book: &mut Book, name: &str| hide(book, name, true),
			archive,
			hide_group_of,
		] {
			let mut book = home();
			let paid = book.data().transactions.clone();
			assert_eq!(envelopes(&book), all.map(|name| Some(name.to_owned())));
			put_away(&mut book, name);
			let mut left = all.map(|name| Some(name.to_owned()));
			left[at] = None;
			assert_eq!(envelopes(&book), left, "{name}");
			assert_eq!(book.data().transactions, paid, "{name}: history stays");
		}
	}
}

#[test]
fn the_only_debt_envelope_starts_a_loans_first_payment_and_never_replaces_one_put_away() {
	let another = |data: &mut BudgetData| {
		let mut category = data.categories[&CategoryId::new("principal")].clone();
		category.id = CategoryId::new("other-principal");
		category.name = "Other principal".to_owned();
		let meta = data.category_meta[&CategoryId::new("principal")].clone();
		data.category_mapping
			.insert(category.id.clone(), category.id.clone());
		data.category_meta.insert(category.id.clone(), meta);
		data.categories.insert(category.id.clone(), category);
	};
	let first = Book::with("2027-01-01", |data| {
		add_loan(data, "home", OWED, mortgage(Some(450)));
	});
	assert_eq!(
		envelopes(&first),
		[None, None, Some("principal".to_owned())]
	);

	let mut book = home_at(Some(450), another);
	hide(&mut book, "principal", true);
	let kept = [Some("interest".to_owned()), Some("escrow".to_owned()), None];
	assert_eq!(envelopes(&book), kept);
}

#[test]
fn a_bill_never_posts_into_an_envelope_put_away() {
	for name in ["interest", "escrow", "principal"] {
		let mut book = home();
		hide(&mut book, name, true);
		book.run("2027-01-01");
		assert_eq!(book.posted("home", "2027-01-01"), None, "{name}");
		assert!(book.wait("home").is_some(), "{name}");
		assert!(
			book.try_pay("home", -204_000, "2027-01-01", ThatsAll)
				.is_err(),
			"{name} has to be chosen"
		);

		let expected: Vec<_> = split(112_500, 45_000, 46_500)
			.into_iter()
			.map(|(envelope, amount)| ((envelope != name).then_some(envelope), amount))
			.collect();
		let lines: Vec<_> = preview_lines(&book, "home", 204_000, "2027-01-01")
			.into_iter()
			.map(|line| {
				let envelope = line.category.map(|id| id.to_string());
				(envelope, line.amount.minor().abs())
			})
			.collect();
		assert_eq!(lines, expected, "{name}");

		hide(&mut book, name, false);
		book.run("2027-01-02");
		let january = book.posted("home", "2027-01-01").unwrap();
		assert_eq!(book.lines(&january), split(112_500, 45_000, 46_500));
	}
}

#[test]
fn a_line_at_nothing_offers_no_envelope_put_away_either() {
	let mut book = home();
	for name in ["interest", "escrow", "principal"] {
		hide(&mut book, name, true);
	}
	let linked = veritas_rules::LinkedRows::new(book.data());
	let shown = veritas_session::payment_lines::shown(
		book.data(),
		&linked,
		&ScheduleId::new("home"),
		&[],
		book.today,
	)
	.unwrap();
	assert_eq!(shown.lines.len(), 3);
	assert!(shown.lines.iter().all(|line| line.category.is_none()));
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

// forecasting.md FC-2, "Bill payments entered ahead".
#[test]
fn a_payment_entered_ahead_is_forecast_once_with_its_months_interest() {
	let mut book = Book::with("2026-12-31", |data| {
		add_loan(data, "home", OWED + 46_500, mortgage(Some(450)));
	});
	record(&mut book, "2026-12-01", 204_000, 112_500, 45_000);
	let BillDate::Repeat(weekly) = book::weekly("2027-01-01") else {
		panic!("a repeat");
	};
	let biweekly = Repeat {
		interval: 2,
		..weekly
	};
	let to_pay = Bill {
		date: BillDate::Repeat(biweekly),
		posts_transaction: false,
		..to_home(204_000, "2027-01-01")
	};
	book.add("home", &to_pay);
	let january = |book: &Book| {
		let mut totals = std::collections::BTreeMap::new();
		for (_, category, amount) in forecast(book, "2027-01-31") {
			*totals.entry(category).or_insert(0) += amount;
		}
		totals
	};
	let expected = january(&book);
	assert_eq!(expected["interest"], 112_500);
	assert_eq!(expected.values().sum::<i64>(), 3 * 204_000);
	book.pay("home", -204_000, "2027-01-02", ThatsAll);
	assert_eq!(january(&book), expected);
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
			sides: veritas_rules::Sides::new(),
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
	assert!(!loans::paid_outside(book.data(), &id, &loan, book.today).unwrap());
	book.run("2026-12-01");
	let december = book.posted("home", "2026-12-01").unwrap();
	assert!(loans::paid_outside(book.data(), &id, &loan, book.today).unwrap());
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

/// LN-2: what the bill paid another loan isn't spending, so nothing is said of
/// it.
#[test]
fn a_bill_moved_to_another_loan_says_nothing_of_what_it_paid_the_first() {
	let mut book = home_at(Some(450), |data| {
		add_loan(
			data,
			"car",
			2_000_000,
			borrowed(AccountLabel::AutoLoan, None),
		);
	});
	book.run("2027-01-01");
	assert!(book.posted("home", "2027-01-01").is_some());
	let id = ScheduleId::new("home");
	let outside = |book: &Book| {
		loans::paid_outside(book.data(), &id, &AccountId::new("car"), book.today).unwrap()
	};
	assert!(!outside(&book));
	let january = book.posted("home", "2027-01-01").unwrap();
	let ordinary = Transaction {
		id: TransactionId::new("ordinary"),
		date: day("2026-12-20"),
		amount: cents(-5_000),
		payee: None,
		category: Some(CategoryId::new("bills")),
		split: SplitRole::None,
		transfer: None,
		..book.row(&january).clone()
	};
	book.act(|_, _, _| Ok(vec![Row::Transaction(ordinary.clone())]))
		.unwrap();
	assert!(outside(&book));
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
		sides: veritas_rules::Sides::new(),
	};
	let preview = veritas_session::bills::preview_pay(
		book.data(),
		&veritas_rules::LinkedRows::new(book.data()),
		&id,
		&request,
		book.today,
	)
	.unwrap();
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
		estimate: false,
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
		sides: veritas_rules::Sides::new(),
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

/// Income of `amount` on January 1.
fn earn(book: &mut Book, amount: i64) {
	book.act(|data, _, clock| {
		let draft = veritas_session::transactions::Draft {
			id: Some(TransactionId::new("income")),
			account: AccountId::new("checking"),
			date: day("2027-01-01"),
			amount: cents(amount),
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
		earn(&mut book, income);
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
			sides: veritas_rules::Sides::new(),
		};
		let preview = veritas_session::bills::preview_pay(
			book.data(),
			&veritas_rules::LinkedRows::new(book.data()),
			&id,
			&request,
			book.today,
		)
		.unwrap();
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

fn borrowed(label: AccountLabel, rate_bps: Option<i64>) -> Lent {
	let meta = AccountMeta {
		label: Some(label.code().to_owned()),
		..AccountMeta::default()
	};
	Lent { meta, rate_bps }
}

/// A row and its loan leg, linked to the bill the way Actual posts one.
fn posted_by_actual(book: &mut Book, bill: &str, date: &str, amount: i64) {
	let id = |end: &str| TransactionId::new(format!("actual-{date}{end}"));
	let row = |id: TransactionId, other, account: &str, payee: &str, amount: i64| Transaction {
		id,
		account: AccountId::new(account),
		date: day(date),
		amount: cents(amount),
		payee: Some(PayeeId::new(payee)),
		category: (amount < 0).then(|| CategoryId::new("principal")),
		notes: None,
		cleared: false,
		reconciled: false,
		split: SplitRole::None,
		transfer: Some(other),
		schedule: Some(ScheduleId::new(bill)),
		starting_balance: false,
		sort_order: 1.0,
		imported_payee: None,
		tombstone: false,
		split_error: None,
	};
	let to_loan = format!("to-{bill}");
	book.act(|_, _, _| {
		Ok(vec![
			Row::Transaction(row(id(""), id("-leg"), "checking", &to_loan, -amount)),
			Row::Transaction(row(id("-leg"), id(""), bill, "to-checking", amount)),
		])
	})
	.unwrap();
}

fn to_car(amount: i64, start: &str) -> Bill {
	Bill {
		payee: Some(PayeeId::new("to-car")),
		..to_home(amount, start)
	}
}

fn preview(book: &Book, id: &str, amount: i64, date: &str) -> Vec<(String, i64)> {
	preview_lines(book, id, amount, date)
		.iter()
		.map(|line| {
			let part = line.part.map_or("principal", |part| part.stored());
			(part.to_owned(), line.amount.minor().abs())
		})
		.collect()
}

fn preview_lines(book: &Book, id: &str, amount: i64, date: &str) -> Vec<PaidLine> {
	let first = book.due(id, date)[0];
	let request = PayRequest {
		occurrence: first.date,
		showed: first.left,
		amount: cents(-amount),
		date: day(date),
		rest: StillDue,
		lines: None,
		sides: veritas_rules::Sides::new(),
	};
	let id = ScheduleId::new(id);
	veritas_session::bills::preview_pay(
		book.data(),
		&veritas_rules::LinkedRows::new(book.data()),
		&id,
		&request,
		book.today,
	)
	.unwrap()
	.lines
}

#[test]
fn a_loan_added_partway_through_a_month_has_that_months_interest() {
	let mut book = Book::with("2026-12-28", |data| {
		let meta = borrowed(AccountLabel::AutoLoan, Some(600));
		add_loan(data, "car", 1_200_000, meta);
		let start = data
			.transactions
			.get_mut(&TransactionId::new("car-start"))
			.unwrap();
		start.date = day("2026-12-20");
	});
	book.add("car", &to_car(40_000, "2026-12-28"));
	assert_eq!(
		preview(&book, "car", 40_000, "2026-12-28"),
		split(6_000, 0, 34_000)
	);
	assert_eq!(
		preview(&book, "car", 40_000, "2026-12-18"),
		split(6_000, 0, 34_000),
		"dated before the loan was added, it isn't paid off"
	);
}

#[test]
fn a_one_time_extra_payment_leaves_the_mortgage_its_interest() {
	let mut book = home();
	let lump = Bill {
		date: BillDate::Once(day("2028-06-15")),
		..to_home(3_000_000, "2028-06-15")
	};
	book.add("lump", &lump);
	book.run("2027-01-01");
	let january = book.posted("home", "2027-01-01").unwrap();
	assert_eq!(book.lines(&january), split(112_500, 45_000, 46_500));
	let june: Vec<i64> = forecast(&book, "2028-06-30")
		.into_iter()
		.filter(|(date, ..)| date == "2028-06-15")
		.map(|(.., amount)| amount)
		.collect();
	assert_eq!(june, [3_000_000], "the extra is all principal");
}

#[test]
fn money_drawn_from_a_loan_is_one_line_and_takes_no_interest() {
	let mut book = home();
	let aid = Bill {
		payee: Some(PayeeId::new("payee")),
		posts_transaction: true,
		..bill(exact(500_000), monthly("2027-01-03"))
	};
	let drawn = BillLine {
		payee: Some(PayeeId::new("to-home")),
		..line(None, "bills")
	};
	book.add_lines("aid", &aid, &[line(Some(100_000), "pay"), drawn]);
	book.run("2027-01-01");
	let january = book.posted("home", "2027-01-01").unwrap();
	assert_eq!(book.lines(&january), split(112_500, 45_000, 46_500));
	book.run("2027-01-03");
	let aid = book.posted("aid", "2027-01-03").unwrap();
	assert_eq!(
		book.lines(&aid),
		[("pay".to_owned(), 100_000), ("bills".to_owned(), 400_000)]
	);
}

#[test]
fn an_asset_or_a_credit_card_is_paid_with_one_transfer_and_never_waits() {
	let pinned = AccountMeta {
		kind: Some(AccountKind::Asset),
		..AccountMeta::default()
	};
	for meta in [
		borrowed(AccountLabel::House, None),
		borrowed(AccountLabel::CreditCard, None),
		pinned.into(),
	] {
		let mut book = Book::with("2026-12-02", |data| {
			add_loan(data, "car", 300_000, meta.clone());
		});
		book.add("car", &to_car(20_000, "2027-01-01"));
		book.run("2027-01-01");
		book.run("2027-02-01");
		for date in ["2027-01-01", "2027-02-01"] {
			let row = book.posted("car", date).expect("it posts");
			assert!(book.lines(&row).is_empty(), "{:?}", meta.meta);
			assert_eq!(book.row(&row).amount, cents(-20_000));
		}
		assert_eq!(owed(&book, "car"), 260_000);
	}
}

#[test]
fn the_payment_that_clears_a_loan_settles_its_date() {
	let mut book = Book::with("2026-12-02", |data| {
		add_loan(data, "home", 40_000 + 46_500, mortgage(Some(450)));
	});
	record(&mut book, "2026-12-01", 204_000, 112_500, 45_000);
	book.add("home", &to_home(204_000, "2027-01-01"));
	book.today = day("2027-01-01");
	assert_eq!(book.opening("home", "2027-01-01"), 85_150);
	let last = book.pay("home", -85_150, "2027-01-01", StillDue);
	assert_eq!(book.lines(&last), split(150, 45_000, 40_000));
	assert_eq!(owed(&book, "home"), 0);
	assert_eq!(book.left("home", "2027-01-31"), 0);
	book.undo();
	book.pay("home", -85_000, "2027-01-01", StillDue);
	assert_eq!(owed(&book, "home"), 150);
	assert_eq!(
		book.left("home", "2027-01-31"),
		119_000,
		"short of clearing it, the rest stays due"
	);
}

#[test]
fn a_bills_other_lines_stay_due_after_its_loan_is_cleared() {
	let mut book = Book::with("2026-12-02", |data| {
		add_loan(data, "home", 40_000 + 46_500, mortgage(Some(450)));
	});
	record(&mut book, "2026-12-01", 204_000, 112_500, 45_000);
	let loan = BillLine {
		payee: Some(PayeeId::new("to-home")),
		..line(None, "principal")
	};
	let both = Bill {
		payee: Some(PayeeId::new("payee")),
		posts_transaction: false,
		..to_home(234_000, "2027-01-01")
	};
	book.add_lines("home", &both, &[loan, line(Some(30_000), "dues")]);
	book.today = day("2027-01-01");
	book.pay("home", -85_150, "2027-01-01", StillDue);
	assert_eq!(owed(&book, "home"), 0);
	assert!(book.left("home", "2027-01-31") > 0);
	assert_eq!(book.opening("home", "2027-01-01"), 30_000);
	let dues = book.pay("home", -30_000, "2027-01-01", StillDue);
	assert_eq!(book.lines(&dues), [("dues".to_owned(), 30_000)]);
	assert_eq!(book.left("home", "2027-01-31"), 0);
}

#[test]
fn a_whole_transfer_says_nothing_about_a_loans_interest_when_it_has_no_rate() {
	let mut book = Book::with("2026-12-02", |data| {
		let meta = borrowed(AccountLabel::AutoLoan, None);
		add_loan(data, "car", 1_200_000, meta);
	});
	book.add("car", &to_car(40_000, "2026-12-05"));
	book.today = day("2026-12-05");
	assert_eq!(book.wait("car"), Some(Wait::FirstPayment));
	let parts = vec![
		loan_part("car", "interest", 6_000, Some(LoanPart::Interest)),
		loan_part("car", "principal", 34_000, None),
	];
	let first = book.due("car", "2026-12-05")[0];
	let request = PayRequest {
		occurrence: first.date,
		showed: first.left,
		amount: cents(-40_000),
		date: first.date,
		rest: ThatsAll,
		lines: Some(parts),
		sides: veritas_rules::Sides::new(),
	};
	book.send("car", &request).unwrap();
	posted_by_actual(&mut book, "car", "2027-01-05", 40_000);
	book.run("2027-01-06");
	book.run("2027-02-05");
	let february = book.posted("car", "2027-02-05").unwrap();
	assert_eq!(book.lines(&february), split(6_000, 0, 34_000));
}

fn loan_part(loan: &str, envelope: &str, amount: i64, part: Option<LoanPart>) -> PaidLine {
	PaidLine {
		payee: part.is_none().then(|| PayeeId::new(format!("to-{loan}"))),
		loan: Some(AccountId::new(loan)),
		..crate::part(envelope, amount, part)
	}
}

#[test]
fn an_interest_free_loan_waits_only_for_its_first_payment() {
	for label in [AccountLabel::PersonalLoan, AccountLabel::LineOfCredit] {
		let mut book = Book::with("2027-01-01", |data| {
			add_loan(data, "car", 1_200_000, borrowed(label, None));
		});
		book.add("car", &to_car(40_000, "2027-01-01"));
		book.run("2027-01-01");
		assert_eq!(book.wait("car"), Some(Wait::FirstPayment));
		book.pay("car", -40_000, "2027-01-01", ThatsAll);
		book.run("2027-02-01");
		let february = book.posted("car", "2027-02-01").expect("it posts");
		assert!(book.lines(&february).is_empty());
		assert_eq!(owed(&book, "car"), 1_120_000);
	}
}

#[test]
fn a_catch_up_after_a_part_brings_the_whole_months_interest() {
	let mut book = home_at(Some(450), |_| {});
	let every_two_weeks = Bill {
		date: BillDate::Repeat(Repeat {
			start: day("2027-01-02"),
			interval: 2,
			frequency: Frequency::Weekly,
			patterns: Vec::new(),
			weekend: None,
			end: RepeatEnd::Never,
		}),
		..to_home(100_000, "2027-01-02")
	};
	book.act(|data, _, _| {
		let home = &data.schedules[&ScheduleId::new("home")];
		Ok(vec![Row::Schedule(veritas_domain::Schedule {
			tombstone: true,
			..home.clone()
		})])
	})
	.unwrap();
	book.add("extra", &every_two_weeks);
	book.today = day("2027-01-30");
	let interest = |lines: &[(String, i64)]| -> i64 {
		let of = lines.iter().filter(|(name, _)| name == "interest");
		of.map(|(_, amount)| amount).sum()
	};
	let part = book.pay("extra", -30_000, "2027-01-02", StillDue);
	assert_eq!(interest(&book.lines(&part)), 30_000);
	let rest = book.pay("extra", -270_000, "2027-01-30", StillDue);
	assert_eq!(interest(&book.lines(&rest)), 82_500);
}

#[test]
fn a_date_moved_off_the_weekend_keeps_its_own_month() {
	for (weekend, short_month) in [
		(WeekendMove::Before, ["2027-04-01", "2027-04-30"]),
		(WeekendMove::After, ["2027-04-01", "2027-05-03"]),
	] {
		let mut book = home_at(Some(450), |_| {});
		let moving = Bill {
			date: BillDate::Repeat(Repeat {
				start: day("2027-01-01"),
				interval: 1,
				frequency: Frequency::Monthly,
				patterns: Vec::new(),
				weekend: Some(weekend),
				end: RepeatEnd::Never,
			}),
			..to_home(204_000, "2027-01-01")
		};
		book.act(|data, today, _| {
			veritas_session::bills::edit_bill(data, &ScheduleId::new("home"), &moving, today)
		})
		.unwrap();
		let expected: Vec<_> = forecast(&book, "2027-08-02");
		for month in 1..=8 {
			book.run(&format!("2027-{month:02}-03"));
			book.run(&format!("2027-{month:02}-28"));
		}
		for date in short_month {
			let row = if book.posted("home", date).is_none() {
				book.run(date);
				book.posted("home", date).unwrap()
			} else {
				book.posted("home", date).unwrap()
			};
			let interest = book.lines(&row)[0].1;
			assert!(interest > 111_000, "{date} takes a month: {interest}");
		}
		let posted: Vec<_> = posted(&book)
			.into_iter()
			.filter(|(date, ..)| date.as_str() <= "2027-08-02")
			.collect();
		assert_eq!(posted, expected);
	}
}

fn pay_home_by_rule(book: &mut Book) {
	let rule = veritas_domain::Rule {
		id: veritas_domain::RuleId::new("servicer"),
		stage: veritas_domain::RuleStage::Default,
		conditions_op: veritas_domain::ConditionsOp::And,
		conditions_json: r#"[{"op":"is","field":"account","value":"checking","type":"id"}]"#
			.to_owned(),
		actions_json: r#"[{"op":"set","field":"payee","value":"to-home","type":"id"}]"#.to_owned(),
		tombstone: false,
	};
	book.act(|_, _, _| Ok(vec![Row::Rule(rule.clone())]))
		.unwrap();
}

#[test]
fn a_bank_row_the_rules_made_a_loan_transfer_is_split_too() {
	let mut book = home();
	book.today = day("2027-01-05");
	book.pay("home", -100_000, "2027-01-01", StillDue);
	pay_home_by_rule(&mut book);
	let mut file = book.bank_file(&[("2027-01-05", -104_000, "")]);
	let offers = book.offers(&file);
	file.choices = vec![choice(&offers[0])];
	book.bus.perform(&file).unwrap();
	let paid = paid_row(&book, -104_000);
	assert_eq!(book.lines(&paid), split(12_500, 45_000, 46_500));
	assert_eq!(owed(&book, "home"), OWED - 46_500);
	let legs =
		book.data().transactions.values().filter(|row| {
			!row.tombstone && row.account.as_str() == "home" && row.amount > cents(0)
		});
	assert_eq!(legs.count(), 2, "one for December and one for the rest");

	let row = book.row(&paid).clone();
	assert_eq!(
		book.data().payees[row.payee.as_ref().unwrap()].name,
		"First Lender"
	);
	let mut children: Vec<&Transaction> = book
		.data()
		.transactions
		.values()
		.filter(|line| {
			!line.tombstone
				&& line.split
					== SplitRole::Child {
						parent: paid.clone(),
					}
		})
		.collect();
	children.sort_by(|a, b| b.sort_order.total_cmp(&a.sort_order));
	let noted = Draft {
		id: None,
		account: row.account.clone(),
		date: row.date,
		amount: row.amount,
		payee: row.payee.clone(),
		category: None,
		notes: Some("a note".to_owned()),
		cleared: row.cleared,
		splits: children
			.into_iter()
			.map(|line| Line {
				id: Some(line.id.clone()),
				amount: line.amount,
				payee: line.payee.clone(),
				category: line.category.clone(),
				notes: line.notes.clone(),
			})
			.collect(),
	};
	book.act(|data, _, clock| {
		let book = veritas_rules::RuleBook::new(data);
		transactions::edit(data, &paid, &noted, Some(&book), clock)
	})
	.unwrap();
	assert_eq!(book.row(&paid).notes.as_deref(), Some("a note"));
	assert_eq!(book.lines(&paid), split(12_500, 45_000, 46_500));
	assert_eq!(owed(&book, "home"), OWED - 46_500, "a note moves no money");
}

#[test]
fn a_replacement_bill_takes_no_interest_before_it_starts() {
	for (since, new) in [
		("2024-01-01", 230_000),
		("2027-01-01", 209_000),
		("2027-01-01", 230_000),
	] {
		let mut book = Book::with("2026-12-02", |data| {
			add_loan(data, "home", OWED + 46_500, mortgage(Some(450)));
		});
		record(&mut book, "2026-12-01", 204_000, 112_500, 45_000);
		let old = Bill {
			date: BillDate::Repeat(Repeat {
				start: day(since),
				interval: 1,
				frequency: Frequency::Monthly,
				patterns: Vec::new(),
				weekend: None,
				end: RepeatEnd::OnDate(day("2027-01-01")),
			}),
			..to_home(204_000, since)
		};
		book.add_since("2027-01-01", "old", &old);
		book.add("new", &to_home(new, "2027-02-01"));
		book.run("2027-01-01");
		let january = book.posted("old", "2027-01-01").expect("it posts");
		assert_eq!(
			book.lines(&january),
			split(112_500, 45_000, 46_500),
			"{since} {new}"
		);
		book.today = day("2027-02-01");
		assert_eq!(
			preview(&book, "new", new, "2027-02-01")[0],
			("interest".to_owned(), 112_326),
			"and from then on it does"
		);
	}
}

fn ending(amount: i64, start: &str, last: &str) -> Bill {
	Bill {
		date: BillDate::Repeat(Repeat {
			start: day(start),
			interval: 1,
			frequency: Frequency::Monthly,
			patterns: Vec::new(),
			weekend: None,
			end: RepeatEnd::OnDate(day(last)),
		}),
		..to_home(amount, start)
	}
}

fn first_months(book: &mut Book, bill: &str, months: &[&str]) -> Vec<Vec<(String, i64)>> {
	let mut paid = Vec::new();
	for month in months {
		book.run(month);
		let row = book.posted(bill, month).expect("it posts");
		paid.push(book.lines(&row));
	}
	paid
}

#[test]
fn a_bill_keeps_its_interest_until_a_bigger_one_takes_over() {
	let months = ["2027-01-01", "2027-02-01", "2027-03-01", "2027-04-01"];
	let mut alone = home();
	let expected = first_months(&mut alone, "home", &months);
	assert_eq!(expected[1], split(112_326, 45_000, 46_674));
	for (since, new) in [
		("2027-01-01", 150_000),
		("2027-01-01", 300_000),
		("2024-01-01", 300_000),
	] {
		let mut book = Book::with("2026-12-02", |data| {
			add_loan(data, "home", OWED + 46_500, mortgage(Some(450)));
		});
		record(&mut book, "2026-12-01", 204_000, 112_500, 45_000);
		book.add_since("2027-01-01", "old", &ending(204_000, since, "2027-04-01"));
		book.add("new", &to_home(new, "2027-05-01"));
		let old = first_months(&mut book, "old", &months);
		assert_eq!(old, expected, "{since} {new}");
	}

	let mut endless = home();
	endless.add("new", &to_home(300_000, "2027-06-01"));
	assert_eq!(first_months(&mut endless, "home", &months), expected);
}

#[test]
fn an_extra_bill_never_hides_the_main_bills_escrow_or_takes_its_interest() {
	let extra = |book: &mut Book, start: &str| {
		let mut of = to_home(20_000, start);
		of.name = Some("extra".to_owned());
		book.add("extra", &of);
	};
	let mut book = home();
	extra(&mut book, "2026-12-20");
	book.run("2026-12-20");
	book.run("2027-01-01");
	let january = book.posted("home", "2027-01-01").expect("it posts");
	assert_eq!(book.lines(&january), split(112_425, 45_000, 46_575));

	let mut book = home();
	let lump = Bill {
		name: Some("lump".to_owned()),
		date: BillDate::Once(day("2026-12-20")),
		..to_home(20_000, "2026-12-20")
	};
	book.add("lump", &lump);
	book.run("2026-12-20");
	book.run("2026-12-24");
	assert!(book.completed("lump"));
	book.run("2027-01-01");
	let january = book.posted("home", "2027-01-01").expect("it posts");
	assert_eq!(
		book.lines(&january),
		split(112_425, 45_000, 46_575),
		"nor does a one-time extra that is over"
	);

	let mut book = Book::with("2026-12-02", |data| {
		add_loan(data, "home", OWED + 46_500, mortgage(Some(450)));
	});
	record(&mut book, "2026-12-01", 204_000, 112_500, 45_000);
	book.add("old", &ending(204_000, "2027-01-01", "2027-02-01"));
	book.add("new", &to_home(209_000, "2027-03-01"));
	extra(&mut book, "2027-01-15");
	for today in ["2027-01-01", "2027-01-15", "2027-02-01", "2027-02-15"] {
		book.run(today);
	}
	let february = book.posted("old", "2027-02-01").expect("it posts");
	assert_eq!(book.lines(&february), split(112_251, 45_000, 46_749));
	book.run("2027-03-01");
	assert_eq!(book.posted("new", "2027-03-01"), None);
	assert_eq!(
		book.wait("new"),
		Some(Wait::Amount {
			last: cents(204_000),
			now: cents(209_000)
		})
	);
}

/// loans.md LN-3's pattern, on a loan that isn't a mortgage and has a rate.
#[test]
fn extra_principal_never_takes_a_new_bills_escrow_from_it() {
	let car = |recorded: &[(&str, [i64; 3])]| {
		let mut book = Book::with("2026-12-22", |data| {
			let meta = borrowed(AccountLabel::AutoLoan, Some(725));
			add_loan(data, "car", 2_000_000, meta);
		});
		for (date, parts) in recorded {
			record_to(&mut book, "car", date, *parts);
		}
		book.add("car", &to_car(45_000, "2027-01-01"));
		book
	};
	let regular = ("2026-12-01", [45_000, 12_315, 2_500]);
	let extra = ("2026-12-20", [20_000, 0, 0]);
	let shown = |book: &Book| preview(book, "car", 45_000, "2027-01-01");

	let mut book = car(&[regular, extra]);
	assert_eq!(shown(&book), split(11_780, 2_500, 30_720));
	book.run("2027-01-01");
	let january = book.posted("car", "2027-01-01").expect("it posts");
	assert_eq!(book.lines(&january), split(11_780, 2_500, 30_720));

	let later = ("2026-12-21", [5_000, 0, 0]);
	assert_eq!(
		shown(&car(&[regular, extra, later])),
		split(11_750, 2_500, 30_750),
		"however many there are"
	);
	assert_eq!(
		shown(&car(&[extra, later])),
		split(11_932, 0, 33_068),
		"a loan that only ever had principal payments has no escrow"
	);
}

#[test]
fn part_of_a_date_leaves_the_rest_due_on_a_loan_that_never_owed_anything() {
	let mut book = Book::with("2026-12-02", |data| {
		add_loan(
			data,
			"car",
			0,
			borrowed(AccountLabel::PersonalLoan, Some(0)),
		);
	});
	book.add("car", &to_car(40_000, "2027-01-01"));
	book.today = day("2027-01-03");
	book.pay("car", -15_000, "2027-01-03", StillDue);
	assert_eq!(book.left("car", "2027-01-31"), 25_000);
}

#[test]
fn a_bank_row_that_clears_a_loan_settles_its_date() {
	let mut book = Book::with("2026-12-02", |data| {
		add_loan(data, "home", 50_000 + 46_500, mortgage(Some(450)));
	});
	record(&mut book, "2026-12-01", 204_000, 112_500, 45_000);
	book.add("home", &to_home(204_000, "2027-01-01"));
	book.today = day("2027-01-01");
	let mut file = book.bank_file(&[("2027-01-01", -95_188, "First Lender")]);
	let offers = book.offers(&file);
	assert_eq!(offers[0].short, None, "nothing is left to ask about");
	file.choices = vec![choice(&offers[0])];
	book.bus.perform(&file).unwrap();
	let last = paid_row(&book, -95_188);
	assert_eq!(book.lines(&last), split(188, 45_000, 50_000));
	assert_eq!(owed(&book, "home"), 0);
	assert_eq!(book.left("home", "2027-01-31"), 0);
}

#[test]
fn a_draw_counts_toward_the_next_months_interest_however_late_it_posts() {
	let mut february = Vec::new();
	for runs in [
		&["2027-02-01"][..],
		&["2027-01-01", "2027-01-05", "2027-02-01"],
	] {
		let mut book = home();
		let draw = Bill {
			date: BillDate::Once(day("2027-01-05")),
			..to_home(-400_000, "2027-01-05")
		};
		book.add("draw", &draw);
		let expected: Vec<_> = forecast(&book, "2027-02-02")
			.into_iter()
			.filter(|(date, ..)| date == "2027-02-01")
			.map(|(_, name, amount)| (name, amount))
			.collect();
		for today in runs {
			book.run(today);
		}
		let row = book.posted("home", "2027-02-01").unwrap();
		assert_eq!(book.lines(&row)[0], ("interest".to_owned(), 113_826));
		assert!(
			expected.iter().any(|(_, amount)| *amount == 113_826),
			"the forecast agrees: {expected:?}"
		);
		february.push(book.lines(&row));
	}
	assert_eq!(february[0], february[1]);
}

#[test]
fn an_empty_list_of_lines_is_split_as_the_preview_shows() {
	let mut book = home();
	book.today = day("2027-01-01");
	let request = PayRequest {
		lines: Some(Vec::new()),
		..PayRequest::in_full(day("2027-01-01"), cents(-204_000), day("2027-01-01"))
	};
	let paid = book.send("home", &request).unwrap();
	assert_eq!(book.lines(&paid), split(112_500, 45_000, 46_500));
}

#[test]
fn part_of_a_loan_payment_named_for_its_lender_is_offered() {
	let mut book = home();
	book.today = day("2027-01-01");
	let mut file = book.bank_file(&[
		("2027-01-01", -100_000, "FIRST LENDER"),
		("2027-01-01", -100_000, "Somebody else"),
	]);
	let offers = book.offers(&file);
	assert_eq!(offers.len(), 1, "{offers:?}");
	assert_eq!((offers[0].row, offers[0].short), (0, Some(cents(104_000))));
	file.choices = vec![choice(&offers[0])];
	book.bus.perform(&file).unwrap();
	let paid = paid_row(&book, -100_000);
	assert_eq!(book.lines(&paid), split(100_000, 0, 0));
	assert_eq!(book.left("home", "2027-01-31"), 104_000);
}

#[test]
fn a_payment_in_a_file_with_its_loans_own_rows_takes_interest_after_them() {
	let extra = "2026-12-15,Extra,10000.00,Home\n";
	let payment = "2027-01-01,Servicer,-1040.00,Checking\n";
	for (rows, accounts) in [
		([extra, payment], ["home", "checking"]),
		([payment, extra], ["checking", "home"]),
	] {
		let mut book = home();
		book.today = day("2027-01-05");
		book.pay("home", -100_000, "2027-01-01", StillDue);
		let file = format!("Date,Payee,Amount,Account\n{}", rows.concat());
		let (mut import, offers) = book.csv_file(&file, &accounts);
		assert_eq!(offers.len(), 1);
		import.choices = vec![choice(&offers[0])];
		book.import(&import).unwrap();
		let paid = paid_row(&book, -104_000);
		assert_eq!(book.lines(&paid), split(8_750, 45_000, 50_250));
	}
}

#[test]
fn a_bank_row_for_the_whole_loan_payment_is_offered_whoever_it_names() {
	for payee in ["First Lender", "Somebody else", ""] {
		let mut book = home();
		book.today = day("2027-01-02");
		let mut file = book.bank_file(&[("2027-01-01", -204_000, payee)]);
		let offers = book.offers(&file);
		assert_eq!(offers.len(), 1, "{payee}");
		assert_eq!((offers[0].date, offers[0].short), (day("2027-01-01"), None));
		file.choices = vec![choice(&offers[0])];
		book.bus.perform(&file).unwrap();
		let paid = paid_row(&book, -204_000);
		assert_eq!(book.lines(&paid), split(112_500, 45_000, 46_500));
		assert_eq!(owed(&book, "home"), OWED - 46_500);
		assert_eq!(book.left("home", "2027-01-31"), 0);
	}
}

#[test]
fn imp_e24_a_match_from_before_the_file_keeps_the_rows_bill_offer() {
	let mut book = home();
	book.today = day("2027-01-02");
	let earlier = "Date,Payee,Amount,Account\n2026-12-30,Card payment,-2040.00,Checking\n";
	let (earlier, _) = book.csv_file(earlier, &["checking"]);
	book.import(&earlier).unwrap();
	let mut file = book.bank_file(&[("2027-01-01", -204_000, "Somebody else")]);
	let shown = veritas_session::import::preview(
		book.data(),
		veritas_session::import::Source {
			bytes: &file.bytes,
			file_name: &file.file_name,
		},
		&file.account,
		0,
		&file.options,
		book.today,
	)
	.unwrap();
	let status = &shown.review.rows[0].status;
	assert!(
		matches!(status, veritas_providers::RowStatus::Matched { .. }) && status.is_new(),
		"{status:?}"
	);
	assert_eq!(shown.offers.len(), 1);
	file.choices = vec![choice(&shown.offers[0])];
	book.import(&file).unwrap();
	assert_eq!(book.left("home", "2027-01-31"), 0);
}

#[test]
fn whole_loan_payments_in_one_file_each_pay_their_own_date() {
	let due = ["2027-01-01", "2027-02-01", "2027-03-01"];
	let mut rows = due.map(|date| (date, -204_000, "First Lender"));
	let mut results = Vec::new();
	for _ in 0..2 {
		let mut book = home();
		book.today = day("2027-03-03");
		let mut file = book.bank_file(&rows);
		let offers = book.offers(&file);
		let found: Vec<_> = offers
			.iter()
			.map(|offer| (rows[offer.row].0, offer.date.to_string()))
			.collect();
		let expected: Vec<_> = rows
			.iter()
			.map(|(date, ..)| (*date, (*date).to_owned()))
			.collect();
		assert_eq!(found, expected);
		file.choices = offers.iter().map(choice).collect();
		book.bus.perform(&file).unwrap();
		assert_eq!(book.left("home", "2027-03-31"), 0);
		let mut splits: Vec<_> = book
			.data()
			.bill_payments
			.values()
			.map(|paid| (paid.date, book.lines(&paid.transaction)))
			.collect();
		splits.sort();
		results.push((owed(&book, "home"), splits));
		rows.reverse();
	}
	assert_eq!(results[0], results[1]);
}

#[test]
fn a_row_the_loan_bills_rule_links_is_not_offered() {
	let mut book = home();
	book.today = day("2027-01-02");
	pay_home_by_rule(&mut book);
	let named = book.bank_file(&[("2027-01-01", -204_000, "First Lender")]);
	assert_eq!(book.offers(&named).len(), 1, "it never reaches the loan");
	let file = book.bank_file(&[("2027-01-01", -204_000, "")]);
	assert_eq!(book.offers(&file), []);
	book.bus.perform(&file).unwrap();
	assert_eq!(book.left("home", "2027-01-31"), 0);
	assert_eq!(owed(&book, "home"), OWED - 204_000);
	book.run("2027-01-03");
	assert_eq!(
		owed(&book, "home"),
		OWED - 204_000,
		"nothing posts it again"
	);
}

/// The loan's own copy of its principal, as its file brings it in.
fn from_the_lender(book: &mut Book, rows: &[(&str, i64)]) {
	let named: Vec<_> = rows
		.iter()
		.map(|(date, amount)| (*date, *amount, "Payment received"))
		.collect();
	let mut file = book.bank_file(&named);
	file.account = AccountId::new("home");
	file.batch = "lender".to_owned();
	book.bus.perform(&file).unwrap();
}

fn live(book: &Book) -> Vec<Transaction> {
	let rows = book.data().transactions.values();
	rows.filter(|row| !row.tombstone).cloned().collect()
}

/// Every live row in the loan's account since the new year, with what it's a
/// transfer with.
fn on_the_loan(book: &Book) -> Vec<(String, i64, bool)> {
	let mut rows: Vec<_> = book
		.data()
		.transactions
		.values()
		.filter(|row| !row.tombstone && row.account.as_str() == "home")
		.filter(|row| row.date > day("2026-12-05"))
		.map(|row| {
			let joined = row.transfer.as_ref().is_some_and(|other| {
				book.row(other).transfer.as_ref() == Some(&row.id)
					&& book.row(other).amount == cents(-row.amount.minor())
			});
			(row.date.to_string(), row.amount.minor(), joined)
		})
		.collect();
	rows.sort();
	rows
}

const JANUARY: (i64, i64, i64) = (112_500, 45_000, 46_500);

#[test]
fn a_payment_joins_the_row_the_loans_own_file_brought_in_first() {
	for on in ["2026-12-30", "2027-01-01", "2027-01-04"] {
		let mut book = home();
		book.today = day("2027-01-05");
		from_the_lender(&mut book, &[(on, 46_500)]);
		let before = live(&book);

		let mut file = book.bank_file(&[("2027-01-01", -204_000, "First Lender")]);
		let offers = book.offers(&file);
		assert_eq!((offers.len(), offers[0].asks.len()), (1, 0));
		file.choices = vec![choice(&offers[0])];
		book.bus.perform(&file).unwrap();
		let check = |book: &Book, way: &str| {
			let paid = paid_row(book, -204_000);
			assert_eq!(
				book.lines(&paid),
				split(JANUARY.0, JANUARY.1, JANUARY.2),
				"{way} {on}"
			);
			assert_eq!(owed(book, "home"), OWED - 46_500, "{way} {on}");
			assert_eq!(on_the_loan(book), [(on.to_owned(), 46_500, true)]);
			assert_eq!(book.left("home", "2027-01-31"), 0);
		};
		check(&book, "import");
		book.undo();
		assert_eq!(live(&book), before);

		book.pay("home", -204_000, "2027-01-01", StillDue);
		check(&book, "mark paid");
		let from_file = book.data().transactions.values().find(|row| {
			row.account.as_str() == "home" && row.date == day(on) && row.amount == cents(46_500)
		});
		let sources = &book.data().import_sources;
		assert!(
			sources.contains_key(&from_file.unwrap().id),
			"still the bank's"
		);
		book.undo();
		assert_eq!(live(&book), before);

		book.post("home", false).unwrap();
		check(&book, "post");
		book.undo();

		record(&mut book, "2027-01-01", 204_000, 112_500, 45_000);
		assert_eq!(owed(&book, "home"), OWED - 46_500, "record payment");
		assert_eq!(on_the_loan(&book), [(on.to_owned(), 46_500, true)]);
		book.undo();
		assert_eq!(live(&book), before);
	}
}

#[test]
fn the_loans_own_file_after_the_payment_matches_it() {
	let mut book = home();
	book.today = day("2027-01-05");
	let mut file = book.bank_file(&[("2027-01-01", -204_000, "First Lender")]);
	file.choices = vec![choice(&book.offers(&file)[0])];
	book.bus.perform(&file).unwrap();
	let mut rows = book.bank_file(&[("2027-01-03", 46_500, "Payment received")]);
	rows.account = AccountId::new("home");
	rows.batch = "lender".to_owned();
	let refused = book.bus.perform(&rows).unwrap_err().to_string();
	assert!(refused.contains("Nothing is selected"), "{refused}");
	assert_eq!(owed(&book, "home"), OWED - 46_500);
	assert_eq!(on_the_loan(&book).len(), 1);
}

#[test]
fn one_file_with_both_sides_of_a_loan_payment_pays_it_once() {
	let payment = "2027-01-01,First Lender,-2040.00,Checking\n";
	let received = "2027-01-02,Payment received,465.00,Home\n";
	for (rows, accounts) in [
		([payment, received], ["checking", "home"]),
		([received, payment], ["home", "checking"]),
	] {
		let mut book = home();
		book.today = day("2027-01-05");
		let before = live(&book);
		let file = format!("Date,Payee,Amount,Account\n{}", rows.concat());
		let (mut import, offers) = book.csv_file(&file, &accounts);
		assert_eq!((offers.len(), offers[0].asks.len()), (1, 0));
		import.choices = vec![choice(&offers[0])];
		book.import(&import).unwrap();
		let paid = paid_row(&book, -204_000);
		assert_eq!(book.lines(&paid), split(112_500, 45_000, 46_500));
		assert_eq!(owed(&book, "home"), OWED - 46_500);
		assert_eq!(
			on_the_loan(&book),
			[("2027-01-02".to_owned(), 46_500, true)]
		);
		book.undo();
		assert_eq!(live(&book), before);
	}
}

#[test]
fn every_month_joins_its_own_row() {
	let mut book = home();
	let mut rows = Vec::new();
	let mut balance = OWED;
	for date in ["2027-01-01", "2027-02-01", "2027-03-01"] {
		let interest = month_interest(cents(balance), 4_500_000).minor();
		let principal = 204_000 - 45_000 - interest;
		balance -= principal;
		rows.push((date, principal));
	}
	book.today = day("2027-03-02");
	from_the_lender(&mut book, &rows);
	assert_eq!(owed(&book, "home"), balance);
	book.run("2027-03-03");
	assert_eq!(book.left("home", "2027-03-31"), 0);
	assert_eq!(owed(&book, "home"), balance);
	assert!(on_the_loan(&book).iter().all(|(.., joined)| *joined));
	assert_eq!(on_the_loan(&book).len(), 3);
}

#[test]
fn the_payment_that_clears_a_loan_joins_its_own_row() {
	let mut book = home();
	book.act(|data, _, _| {
		let opening = data
			.transactions
			.values()
			.find(|row| row.account.as_str() == "home" && row.amount < cents(0))
			.unwrap();
		Ok(vec![Row::Transaction(Transaction {
			amount: cents(-46_500 - 40_000),
			..opening.clone()
		})])
	})
	.unwrap();
	assert_eq!(owed(&book, "home"), 40_000);
	book.today = day("2027-01-02");
	from_the_lender(&mut book, &[("2027-01-01", 40_000)]);
	assert_eq!(book.wait("home"), None, "40000, its interest and escrow");
	assert_eq!(book.opening("home", "2027-01-01"), 40_000 + 150 + 45_000);
	book.pay("home", -85_150, "2027-01-01", StillDue);
	assert_eq!(owed(&book, "home"), 0);
	assert_eq!(
		on_the_loan(&book),
		[("2027-01-01".to_owned(), 40_000, true)]
	);
	assert_eq!(book.left("home", "2027-01-31"), 0);
}

fn answer(id: Option<&TransactionId>) -> veritas_rules::Sides {
	[(AccountId::new("home"), id.cloned())].into()
}

#[test]
fn two_rows_that_could_be_the_payment_are_asked_about() {
	let mut book = home();
	book.today = day("2027-01-05");
	from_the_lender(&mut book, &[("2027-01-01", 46_500), ("2027-01-03", 46_500)]);
	let before = live(&book);
	assert_eq!(book.wait("home"), Some(Wait::OtherSide));
	assert!(book.post("home", false).is_err());
	book.run("2027-01-05");
	assert_eq!(book.left("home", "2027-01-31"), 204_000, "it waits");

	let first = book.due("home", "2027-01-01")[0];
	let mut request = PayRequest {
		showed: first.left,
		..PayRequest::in_full(first.date, cents(-204_000), first.date)
	};
	let id = ScheduleId::new("home");
	let shown = |book: &Book, request: &PayRequest| {
		veritas_session::bills::preview_pay(
			book.data(),
			&veritas_rules::LinkedRows::new(book.data()),
			&id,
			request,
			book.today,
		)
		.unwrap()
	};
	let asked = shown(&book, &request);
	assert_eq!(asked.asks.len(), 1);
	let dates: Vec<_> = asked.asks[0]
		.rows
		.iter()
		.map(|id| book.row(id).date)
		.collect();
	assert_eq!(dates, [day("2027-01-01"), day("2027-01-03")]);
	let refused = book.send("home", &request).unwrap_err().to_string();
	assert!(refused.contains("Choose which one it is"), "{refused}");
	assert_eq!(live(&book), before);

	let second = asked.asks[0].rows[1].clone();
	request.sides = answer(Some(&second));
	let answered = shown(&book, &request);
	assert_eq!(
		(answered.asks, answered.answered),
		(vec![], asked.asks.clone())
	);
	book.send("home", &request).unwrap();
	assert!(book.row(&second).transfer.is_some());
	assert_eq!(owed(&book, "home"), OWED - 2 * 46_500);
	book.undo();

	request.sides = answer(None);
	book.send("home", &request).unwrap();
	assert_eq!(on_the_loan(&book).len(), 3, "none of them, so a new one");
	book.undo();

	let mut file = book.bank_file(&[("2027-01-01", -204_000, "First Lender")]);
	let offer = book.offers(&file).remove(0);
	assert_eq!(offer.asks, asked.asks);
	file.choices = vec![choice(&offer)];
	assert!(book.bus.perform(&file).is_err());
	file.choices[0].toward.as_mut().unwrap().sides = answer(Some(&second));
	book.bus.perform(&file).unwrap();
	assert!(book.row(&second).transfer.is_some());
}

#[test]
fn a_file_with_two_rows_that_could_be_the_payment_asks_which() {
	let mut book = home();
	book.today = day("2027-01-05");
	let file = "Date,Payee,Amount,Account\n2027-01-01,First Lender,-2040.00,Checking\n2027-01-01,Payment received,465.00,Home\n2027-01-03,Extra,465.00,Home\n";
	let (mut import, offers) = book.csv_file(file, &["checking", "home"]);
	let asks = &offers[0].asks;
	assert_eq!(
		asks[0].rows,
		[1, 2].map(veritas_session::bill_offers::file_row)
	);
	import.choices = vec![choice(&offers[0])];
	assert!(book.import(&import).is_err());
	import.choices[0].toward.as_mut().unwrap().sides = answer(Some(&asks[0].rows[1]));
	book.import(&import).unwrap();
	assert_eq!(
		on_the_loan(&book),
		[
			("2027-01-01".to_owned(), 46_500, false),
			("2027-01-03".to_owned(), 46_500, true)
		]
	);
}

fn choice(offer: &veritas_session::bill_offers::BillOffer) -> veritas_session::import::Choice {
	veritas_session::import::Choice {
		row: offer.row,
		action: veritas_providers::RowAction::Add,
		toward: Some(veritas_session::bill_offers::TowardBill {
			bill: offer.bill.clone(),
			date: offer.date,
			rest: StillDue,
			sides: veritas_rules::Sides::new(),
		}),
		existing: None,
	}
}

fn paid_row(book: &Book, amount: i64) -> TransactionId {
	let mut ids = book.data().bill_payments.keys();
	ids.find(|id| book.row(id).amount == cents(amount))
		.unwrap()
		.clone()
}

#[test]
fn sending_the_one_line_back_writes_the_same_transfer() {
	let mut book = Book::with("2027-01-01", |data| {
		add_loan(
			data,
			"car",
			1_200_000,
			borrowed(AccountLabel::PersonalLoan, None),
		);
	});
	book.add("car", &to_car(40_000, "2027-01-01"));
	let first = book.due("car", "2027-01-01")[0];
	let request = PayRequest {
		occurrence: first.date,
		showed: first.left,
		amount: cents(-40_000),
		date: first.date,
		rest: ThatsAll,
		lines: Some(vec![loan_part("car", "principal", 40_000, None)]),
		sides: veritas_rules::Sides::new(),
	};
	let row = book.send("car", &request).unwrap();
	assert!(book.lines(&row).is_empty());
	assert!(book.row(&row).transfer.is_some());
	assert_eq!(book.row(&row).category, Some(CategoryId::new("principal")));
}

#[test]
fn a_split_bill_is_forecast_though_its_loan_was_never_paid() {
	let mut book = Book::with("2027-01-01", |data| {
		add_loan(data, "home", OWED, mortgage(Some(450)));
	});
	let loan = BillLine {
		payee: Some(PayeeId::new("to-home")),
		..line(None, "principal")
	};
	let both = Bill {
		payee: Some(PayeeId::new("payee")),
		..to_home(234_000, "2027-02-01")
	};
	book.add_lines("home", &both, &[loan, line(Some(30_000), "dues")]);
	assert_eq!(
		forecast(&book, "2027-02-28"),
		[
			("2027-02-01".to_owned(), "none".to_owned(), 112_500),
			("2027-02-01".to_owned(), "principal".to_owned(), 91_500),
			("2027-02-01".to_owned(), "dues".to_owned(), 30_000),
		]
	);
	let flows = Forecaster::new(book.data())
		.unwrap()
		.scheduled_flows(book.today, day("2027-02-28"))
		.unwrap();
	assert!(flows.unforecast.is_empty(), "{:?}", flows.unforecast);
	for flow in flows.flows {
		let is_dues = flow.category == Some(CategoryId::new("dues"));
		assert_eq!(flow.certainty == Certainty::Exact, is_dues, "{flow:?}");
	}
}

fn first_payment(book: &Book, lines: Vec<PaidLine>) -> PayRequest {
	let first = book.due("home", "2027-01-01")[0];
	PayRequest {
		occurrence: first.date,
		showed: first.left,
		amount: cents(-204_000),
		date: first.date,
		rest: ThatsAll,
		lines: Some(lines),
		sides: veritas_rules::Sides::new(),
	}
}

#[test]
fn two_principal_envelopes_share_what_is_left_to_budget() {
	let mut book = home_at(Some(450), |data| {
		let id = CategoryId::new("extra");
		let mut category = data.categories[&CategoryId::new("principal")].clone();
		category.id = id.clone();
		"extra".clone_into(&mut category.name);
		data.categories.insert(id.clone(), category);
		data.category_mapping.insert(id.clone(), id.clone());
		let kind = data.category_meta[&CategoryId::new("principal")].clone();
		data.category_meta.insert(id, kind);
	});
	earn(&mut book, 204_000 + 30_000);
	book.today = day("2027-01-01");
	let request = first_payment(
		&book,
		vec![
			part("interest", 112_500, Some(LoanPart::Interest)),
			part("escrow", 45_000, Some(LoanPart::Escrow)),
			part("principal", 26_500, None),
			part("extra", 20_000, None),
		],
	);
	let id = ScheduleId::new("home");
	let preview = veritas_session::bills::preview_pay(
		book.data(),
		&veritas_rules::LinkedRows::new(book.data()),
		&id,
		&request,
		book.today,
	)
	.unwrap();
	let given: Vec<_> = preview
		.funding
		.iter()
		.map(|given| {
			let (asked, budgeted) = (given.asked.minor(), given.budgeted.minor());
			(given.category.as_str(), asked, budgeted)
		})
		.collect();
	assert_eq!(
		given,
		[("principal", 26_500, 26_500), ("extra", 20_000, 3_500)]
	);
	book.act(|data, today, clock| {
		veritas_session::bills::pay_bill(data, &id, &request, true, today, clock)
	})
	.unwrap();
	let month = veritas_domain::YearMonth::parse("2027-01").unwrap();
	for (envelope, budgeted) in [("principal", 26_500), ("extra", 3_500)] {
		let cell = &book.data().budget_cells[&(month, CategoryId::new(envelope))];
		assert_eq!(cell.budgeted, cents(budgeted), "{envelope}");
	}
}

#[test]
fn a_payments_lines_add_up_to_it() {
	let mut book = home();
	book.today = day("2027-01-01");
	for (principal, saves) in [(46_499, false), (46_501, false), (46_500, true)] {
		let request = first_payment(
			&book,
			vec![
				part("interest", 112_500, Some(LoanPart::Interest)),
				part("escrow", 45_000, Some(LoanPart::Escrow)),
				part("principal", principal, None),
			],
		);
		assert_eq!(book.send("home", &request).is_ok(), saves, "{principal}");
	}
}

/// A whole transfer to the loan that the bill's own rule links.
fn typed_to_home(book: &mut Book, date: &str) -> TransactionId {
	let id = TransactionId::new("typed");
	book.act(|data, _, clock| {
		let draft = Draft {
			id: Some(id.clone()),
			account: AccountId::new("checking"),
			date: day(date),
			amount: cents(-204_000),
			payee: Some(PayeeId::new("to-home")),
			category: Some(CategoryId::new("principal")),
			notes: None,
			cleared: true,
			splits: Vec::new(),
		};
		let rules = veritas_rules::RuleBook::new(data);
		transactions::add(data, &draft, &rules, clock).map(|done| done.rows)
	})
	.unwrap();
	id
}

/// January's row could be joined to either of two transactions in the loan's
/// account, so it was counted for January and left whole.
fn left_whole() -> (Book, TransactionId) {
	let mut book = home();
	book.today = day("2027-02-01");
	from_the_lender(&mut book, &[("2027-01-01", 46_500), ("2027-01-03", 46_500)]);
	let id = typed_to_home(&mut book, "2027-01-02");
	assert!(book.lines(&id).is_empty());
	assert_eq!(book.left("home", "2027-02-01"), 204_000, "it pays January");
	(book, id)
}

#[test]
fn a_row_that_could_be_two_payments_never_says_there_is_no_escrow() {
	let (book, id) = left_whole();
	assert!(book.data().bill_payments[&id].undivided);
	let february = preview(&book, "home", 204_000, "2027-02-01");
	assert_eq!(february[1], ("escrow".to_owned(), 45_000));
	assert_ne!(february[0].1, 0);
}

#[test]
fn a_row_left_whole_counts_once_its_parts_are_recorded() {
	let (mut book, id) = left_whole();
	let escrow = 50_000;
	book.act(|data, _, clock| {
		let line = |amount: i64, payee: &str, category: &str| Line {
			id: None,
			amount: cents(-amount),
			payee: Some(PayeeId::new(payee)),
			category: Some(CategoryId::new(category)),
			notes: None,
		};
		let draft = Draft {
			id: Some(id.clone()),
			account: AccountId::new("checking"),
			date: day("2027-01-02"),
			amount: cents(-204_000),
			payee: None,
			category: None,
			notes: None,
			cleared: true,
			splits: vec![
				line(112_500, "payee", "interest"),
				line(escrow, "payee", "escrow"),
				line(41_500, "to-home", "principal"),
			],
		};
		let rules = veritas_rules::RuleBook::new(data);
		let mut rows = transactions::edit(data, &id, &draft, Some(&rules), clock)?;
		let parts: Vec<Row> = rows
			.iter()
			.filter_map(|row| match row {
				Row::Transaction(row) if matches!(row.split, SplitRole::Child { .. }) => Some(row),
				_ => None,
			})
			.filter_map(|line| {
				let part = match line.category.as_ref()?.as_str() {
					"interest" => LoanPart::Interest,
					"escrow" => LoanPart::Escrow,
					_ => return None,
				};
				Some(Row::LoanPaymentPart(veritas_domain::LoanPaymentPart {
					id: veritas_domain::LoanPaymentPartId::new(part.stored()),
					payment: id.clone(),
					line: line.id.clone(),
					part,
					loan: Some(AccountId::new("home")),
					computed: None,
					tombstone: false,
				}))
			})
			.collect();
		rows.extend(parts);
		Ok(rows)
	})
	.unwrap();
	let february = preview(&book, "home", 204_000, "2027-02-01");
	assert_eq!(february[1], ("escrow".to_owned(), escrow));
}

fn totals(book: &Book, rows: &[TransactionId]) -> Vec<(String, i64)> {
	let lines: Vec<_> = rows
		.iter()
		.flat_map(|row| match book.lines(row) {
			whole if whole.is_empty() => {
				vec![("principal".to_owned(), -book.row(row).amount.minor())]
			}
			lines => lines,
		})
		.collect();
	["interest", "escrow", "principal"]
		.map(|name| {
			let of = lines.iter().filter(|(line, _)| line == name);
			(name.to_owned(), of.map(|(_, amount)| amount).sum())
		})
		.into_iter()
		.filter(|(_, amount): &(String, i64)| *amount != 0)
		.collect()
}

#[test]
fn two_dates_paid_in_three_parts_come_to_what_they_would_have_apart() {
	for part in [1, 30_000, 100_000, 150_000, 157_500] {
		let mut book = home();
		book.today = day("2027-01-01");
		let first = book.pay("home", -part, "2027-01-01", StillDue);
		book.today = day("2027-02-02");
		let second = book.pay("home", -204_000, "2027-02-01", StillDue);
		let third = book.pay("home", part - 204_000, "2027-02-02", StillDue);
		assert_eq!(book.left("home", "2027-02-28"), 0);
		assert_eq!(
			totals(&book, &[first, second, third]),
			split(225_000, 90_000, 93_000),
			"{part}"
		);
	}
}

#[test]
fn a_small_part_then_a_catch_up_then_the_rest_split_date_by_date() {
	for (part, rows) in [
		(
			30_000,
			[
				(30_000, 0, 0),
				(112_500, 45_000, 46_500),
				(82_500, 45_000, 46_500),
			],
		),
		(
			100_000,
			[
				(100_000, 0, 0),
				(112_500, 45_000, 46_500),
				(12_500, 45_000, 46_500),
			],
		),
	] {
		let mut book = home();
		book.today = day("2027-01-01");
		let first = book.pay("home", -part, "2027-01-01", StillDue);
		book.today = day("2027-02-02");
		let second = book.pay("home", -204_000, "2027-02-01", StillDue);
		let third = book.pay("home", part - 204_000, "2027-02-02", StillDue);
		for (row, (interest, escrow, principal)) in [first, second, third].iter().zip(rows) {
			assert_eq!(
				totals(&book, std::slice::from_ref(row)),
				split(interest, escrow, principal),
				"{part}"
			);
		}
		assert_eq!(owed(&book, "home"), 29_907_000);
		assert_eq!(
			preview(&book, "home", 204_000, "2027-03-01"),
			split(112_151, 45_000, 46_849)
		);
	}
}

#[test]
fn a_date_a_catch_up_reached_is_never_the_pattern() {
	for part in [30_000, 100_000, 150_000] {
		let mut book = home();
		book.today = day("2027-01-01");
		book.pay("home", -part, "2027-01-01", StillDue);
		book.today = day("2027-02-02");
		book.pay("home", -204_000, "2027-02-01", StillDue);
		book.pay("home", -204_000, "2027-02-02", StillDue);
		let march = preview(&book, "home", 204_000, "2027-03-01");
		assert_eq!(march[1], ("escrow".to_owned(), 45_000), "{part}");
	}
}

/// A mortgage with `left` still owed and January and February both missed.
fn nearly_paid_off(left: i64) -> Book {
	let mut book = Book::with("2026-12-02", |data| {
		add_loan(data, "home", left + 20_000, mortgage(Some(450)));
	});
	record(&mut book, "2026-12-01", 204_000, 139_000, 45_000);
	book.add("home", &to_home(204_000, "2027-01-01"));
	book.today = day("2027-02-01");
	book
}

#[test]
fn paying_what_is_asked_on_two_missed_dates_clears_the_loan_exactly() {
	for (left, asked, interest) in [
		(40_000, 130_300, 300),
		(100_000, 190_750, 750),
		(300_000, 392_250, 2_250),
	] {
		let mut book = nearly_paid_off(left);
		assert_eq!(book.opening("home", "2027-02-01"), asked, "{left}");
		let row = book.pay("home", -asked, "2027-02-01", StillDue);
		assert_eq!(book.lines(&row), split(interest, 90_000, left), "{left}");
		assert_eq!(owed(&book, "home"), 0, "{left}");
		assert_eq!(book.left("home", "2027-02-28"), 0, "{left}");
		book.undo();
		assert_eq!(owed(&book, "home"), left);
		assert_eq!(book.opening("home", "2027-02-01"), asked, "{left}");
	}
}

#[test]
fn a_loan_cleared_in_two_pieces_is_never_overpaid() {
	for left in [1, 40_000, 100_000, 158_000, 300_000] {
		let asked = nearly_paid_off(left).opening("home", "2027-02-01");
		for tenth in 1..10 {
			let mut book = nearly_paid_off(left);
			let first = book.pay("home", -asked * tenth / 10, "2027-02-01", StillDue);
			assert!(owed(&book, "home") >= 0, "{left} {tenth}");
			let rest = book.opening("home", "2027-02-01");
			let mut rows = vec![first];
			if owed(&book, "home") > 0 {
				rows.push(book.pay("home", -rest, "2027-02-01", StillDue));
			}
			assert_eq!(owed(&book, "home"), 0, "{left} {tenth}");
			assert_eq!(book.left("home", "2027-02-28"), 0, "{left} {tenth}");
			if rows.len() == 2 {
				let paid = totals(&book, &rows);
				assert_eq!(paid.last().unwrap().1, left, "{left} {tenth}: {paid:?}");
			}
		}
	}
}
