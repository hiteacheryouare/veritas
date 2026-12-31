//! docs/finance/interest.md INT-8: a rate from two balances.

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

use book::{Book, Lent, add_loan, cents, day};
use veritas_domain::{
	AccountId, AccountLabel, AccountMeta, BudgetData, CategoryId, CoreError, LoanMethod, Money,
	PaidEvery, Posting, SavingsCompounding, SplitRole, Transaction, TransactionId,
};
use veritas_session::interest::{
	self, Finding, FoundRate, Look, Reading, SavingsSettings, ask_on, finding_due, loan_form,
	save_loan, start_finding, wait_for_next, work_out,
};
use veritas_session::loans::{self, Parts, PaymentDraft};

fn id(text: &str) -> AccountId {
	AccountId::new(text)
}

fn put(data: &mut BudgetData, id: &str, account: &str, date: &str, amount: i64, notes: &str) {
	let id = TransactionId::new(id);
	data.transactions.insert(
		id.clone(),
		Transaction {
			id,
			account: AccountId::new(account),
			date: day(date),
			amount: cents(amount),
			payee: None,
			category: None,
			notes: Some(notes.to_owned()),
			cleared: true,
			reconciled: false,
			split: SplitRole::None,
			transfer: None,
			schedule: None,
			starting_balance: false,
			sort_order: 0.0,
			imported_payee: None,
			tombstone: false,
			split_error: None,
		},
	);
}

fn look(balance: i64, on: &str) -> Look {
	Look {
		balance: cents(balance),
		on: day(on),
	}
}

fn start(book: &mut Book, account: &str, balance: i64, on: &str) {
	book.today = day(on);
	book.act(|data, today, _| {
		let look = look(balance, on);
		let ask = ask_on(data, &id(account), look.on, today)?;
		start_finding(data, &id(account), look, ask, today)
	})
	.unwrap();
}

fn read(book: &mut Book, account: &str, reading: Reading) -> Finding {
	book.today = reading.look.on;
	work_out(book.data(), &id(account), &reading, book.today).unwrap()
}

fn next(balance: i64, on: &str) -> Reading {
	Reading {
		look: look(balance, on),
		interest: None,
	}
}

fn savings(change: impl FnOnce(&mut BudgetData)) -> Book {
	Book::with("2027-01-01", |data| {
		put(data, "start", "savings", "2026-01-01", 1_000_000, "");
		change(data);
	})
}

fn rate_of(found: &Finding) -> (i64, i64) {
	match found {
		Finding::Rate { interest, rate } => (interest.minor(), rate.rate_e8),
		other => panic!("{other:?}"),
	}
}

#[test]
fn a_months_growth_is_an_apy() {
	let mut book = savings(|_| {});
	start(&mut book, "savings", 1_000_000, "2027-01-10");
	assert_eq!(
		finding_due(book.data(), day("2027-02-08")),
		Vec::<(AccountId, Look)>::new()
	);
	assert_eq!(
		finding_due(book.data(), day("2027-02-09")),
		[(id("savings"), look(1_000_000, "2027-01-10"))]
	);
	let found = read(&mut book, "savings", next(1_003_664, "2027-02-01"));
	assert_eq!(rate_of(&found), (3664, 4_400_000));

	let settings = SavingsSettings {
		active: true,
		posting: Posting::Ask,
		paid_every: PaidEvery::Month,
		compounding: SavingsCompounding::Daily,
		last_arrived: Some(day("2027-01-31")),
		category: Some(CategoryId::new("pay")),
		rate: Some((4_400_000, veritas_domain::RateBasis::Apy)),
	};
	book.act(|data, today, _| interest::save_savings(data, &id("savings"), &settings, today))
		.unwrap();
	assert!(book.data().tracked_interest(&id("savings")).is_some());
	assert!(finding_due(book.data(), day("2028-01-01")).is_empty());
}

#[test]
fn using_what_was_found_starts_savings_or_replaces_its_rate() {
	let found_at = |rate_e8: i64| FoundRate {
		rate_e8,
		basis: veritas_domain::RateBasis::Apy,
		method: None,
		high: false,
	};
	let nowhere = savings(|_| {});
	let refused = interest::use_found(
		nowhere.data(),
		&id("savings"),
		&found_at(4_400_000),
		nowhere.today,
	);
	assert!(
		matches!(refused, Err(CoreError::Invalid(_))),
		"with no interest envelope the person picks one"
	);
	let mut book = savings(|data| {
		let pay = data.categories.get_mut(&CategoryId::new("pay")).unwrap();
		"Interest".clone_into(&mut pay.name);
	});
	start(&mut book, "savings", 1_000_000, "2027-01-10");
	let use_it = |book: &mut Book, rate_e8: i64| {
		let found = found_at(rate_e8);
		book.act(|data, today, _| {
			interest::use_found(data, &id("savings"), &found, today).map(|change| change.rows)
		})
		.unwrap();
	};
	book.today = day("2027-02-01");
	use_it(&mut book, 4_400_000);
	let settings = book.data().tracked_interest(&id("savings")).unwrap();
	assert_eq!((settings.known_balance, settings.remind_on), (None, None));
	assert!(finding_due(book.data(), day("2028-01-01")).is_empty());

	book.today = day("2027-05-10");
	use_it(&mut book, 4_100_000);
	let on = |date: &str| {
		let rate = book.data().rate_entry_on(&id("savings"), day(date));
		rate.unwrap().rate_e8
	};
	assert_eq!((on("2027-05-09"), on("2027-05-10")), (4_400_000, 4_100_000));
}

/// Three months of interest in one line can't be told from three smaller ones.
#[test]
fn savings_paid_every_quarter_cant_be_worked_out() {
	let mut book = savings(|_| {});
	let settings = SavingsSettings {
		active: true,
		posting: Posting::Ask,
		paid_every: PaidEvery::Quarter,
		compounding: SavingsCompounding::Daily,
		last_arrived: Some(day("2026-12-31")),
		category: Some(CategoryId::new("pay")),
		rate: Some((4_400_000, veritas_domain::RateBasis::Apy)),
	};
	assert!(interest::can_find_rate(
		book.data(),
		&id("savings"),
		book.today
	));
	book.act(|data, today, _| interest::save_savings(data, &id("savings"), &settings, today))
		.unwrap();
	assert!(!interest::can_find_rate(
		book.data(),
		&id("savings"),
		book.today
	));
	let refused = start_finding(
		book.data(),
		&id("savings"),
		look(1_000_000, "2027-01-01"),
		day("2027-02-01"),
		book.today,
	);
	assert!(matches!(refused, Err(CoreError::Invalid(_))));
}

#[test]
fn money_in_and_out_between_the_balances_is_not_interest() {
	let mut book = savings(|data| {
		put(data, "in", "savings", "2027-01-16", 500_000, "bonus");
		put(
			data,
			"paid",
			"savings",
			"2027-01-31",
			4_609,
			"Interest paid",
		);
	});
	start(&mut book, "savings", 1_000_000, "2027-01-10");
	let found = read(&mut book, "savings", next(1_504_609, "2027-02-02"));
	assert_eq!(rate_of(&found), (4609, 4_400_000));
	let given = Reading {
		interest: Some(cents(4609)),
		..next(1_500_000, "2027-02-02")
	};
	assert_eq!(
		rate_of(&read(&mut book, "savings", given)),
		(4609, 4_400_000)
	);
}

#[test]
fn results_that_make_no_sense_say_why() {
	let mut book = savings(|data| {
		put(data, "in", "savings", "2027-01-16", 500_000, "bonus");
	});
	start(&mut book, "savings", 1_000_000, "2027-01-10");
	assert_eq!(
		read(&mut book, "savings", next(1_500_000, "2027-01-20")),
		Finding::NotYet {
			since: day("2027-01-10"),
			after: day("2027-01-31"),
		}
	);
	assert_eq!(
		read(&mut book, "savings", next(1_500_000, "2027-02-01")),
		Finding::NoInterest
	);
	assert_eq!(
		read(&mut book, "savings", next(1_490_000, "2027-02-01")),
		Finding::LessThanRecorded {
			before: look(1_000_000, "2027-01-10"),
			recorded: cents(500_000),
			after: look(1_490_000, "2027-02-01"),
			missing: cents(10_000),
		}
	);
	assert_eq!(
		read(&mut book, "savings", next(1_900_000, "2027-02-01")),
		Finding::TooHigh
	);
	let high = read(&mut book, "savings", next(1_520_000, "2027-02-01"));
	assert!(
		matches!(high, Finding::Rate { rate, .. } if rate.high),
		"{high:?}"
	);

	let early = work_out(
		book.data(),
		&id("savings"),
		&next(1_000_000, "2027-01-10"),
		day("2027-02-01"),
	);
	assert!(matches!(early, Err(CoreError::Invalid(_))));
}

fn car() -> Book {
	Book::with("2027-01-10", |data| {
		let meta = AccountMeta {
			label: Some(AccountLabel::AutoLoan.code().to_owned()),
			..AccountMeta::default()
		};
		add_loan(
			data,
			"car",
			2_000_000,
			Lent {
				meta,
				rate_bps: None,
			},
		);
	})
}

fn pay(book: &mut Book, date: &str, interest: i64) {
	let draft = PaymentDraft {
		id: None,
		from: id("checking"),
		loan: id("car"),
		date: day(date),
		parts: Parts {
			total: cents(45_000),
			interest: cents(interest),
			escrow: Money::ZERO,
			fees: Money::ZERO,
		},
		principal_category: CategoryId::new("principal"),
		interest_category: Some(CategoryId::new("interest")),
		escrow_category: None,
		fees_category: None,
		notes: None,
		cleared: true,
		fund_principal: false,
		sides: veritas_rules::Sides::new(),
	};
	book.today = day(date);
	book.act(|data, today, clock| {
		let rules = veritas_rules::RuleBook::new(data);
		loans::record_payment(data, &draft, &rules, today, clock).map(|(rows, _)| rows)
	})
	.unwrap();
}

fn rate(rate_e8: i64, method: LoanMethod) -> FoundRate {
	FoundRate {
		rate_e8,
		basis: veritas_domain::RateBasis::Nominal,
		method: Some(method),
		high: false,
	}
}

/// The first payment left whole or split any way comes to the same interest.
#[test]
fn one_loan_payment_fits_two_rates_and_the_next_decides() {
	for split in [0, 12_315, 9_000] {
		let mut book = car();
		start(&mut book, "car", 2_000_000, "2027-01-10");
		assert_eq!(
			book.data().account_interest[&id("car")].remind_on,
			Some(day("2027-02-09"))
		);
		pay(&mut book, "2027-02-10", split);
		let first = next(1_967_315, "2027-02-12");
		assert_eq!(
			read(&mut book, "car", first),
			Finding::Either {
				interest: cents(12_315),
				daily: rate(7_250_000, LoanMethod::Daily365),
				monthly: rate(7_389_000, LoanMethod::Monthly),
			}
		);
		book.act(|data, today, _| {
			wait_for_next(data, &id("car"), &first, day("2027-03-11"), today)
		})
		.unwrap();
		pay(&mut book, "2027-03-10", split);
		assert_eq!(
			read(&mut book, "car", next(1_933_257, "2027-03-11")),
			Finding::Rate {
				interest: cents(10_942),
				rate: rate(7_250_000, LoanMethod::Daily365),
			}
		);
		let monthly = read(&mut book, "car", next(1_934_429, "2027-03-11"));
		assert!(
			matches!(monthly, Finding::Rate { rate, .. } if rate.method == Some(LoanMethod::Monthly))
		);
		assert!(matches!(
			read(&mut book, "car", next(1_935_500, "2027-03-11")),
			Finding::Newer { rate, .. } if rate.method == Some(LoanMethod::Daily365)
		));
	}
}

/// INT-2.1.
#[test]
fn a_loans_rate_is_found_up_to_1000_percent() {
	let mut book = car();
	start(&mut book, "car", 2_000_000, "2027-01-10");
	pay(&mut book, "2027-02-10", 0);
	let found = read(&mut book, "car", next(2_634_452, "2027-02-12"));
	assert!(
		matches!(found, Finding::Either { daily, .. } if daily.rate_e8 == 400_000_000 && daily.high),
		"{found:?}"
	);
	let found = read(&mut book, "car", next(3_823_493, "2027-02-12"));
	assert_eq!(found, Finding::TooHigh);
}

#[test]
fn the_rate_found_starts_the_loans_interest() {
	let mut book = car();
	start(&mut book, "car", 2_000_000, "2027-01-10");
	assert_eq!(
		read(&mut book, "car", next(2_000_000, "2027-02-01")),
		Finding::NotYet {
			since: day("2027-01-10"),
			after: day("2027-03-03"),
		}
	);
	pay(&mut book, "2027-02-10", 12_315);
	let mut details = loan_form(book.data(), &id("car"), book.today)
		.unwrap()
		.details;
	details.rate_e8 = Some(7_250_000);
	let typed = save_loan(book.data(), &id("car"), &details, book.today).unwrap();
	let found = rate(7_250_000, LoanMethod::Daily365);
	let used = interest::use_found(book.data(), &id("car"), &found, book.today).unwrap();
	for rows in [used.rows, typed.rows] {
		book.act(|_, _, _| Ok(rows.clone())).unwrap();
		let settings = book.data().tracked_interest(&id("car")).unwrap();
		assert_eq!(settings.accrue_from, day("2027-02-10"));
		assert_eq!((settings.known_balance, settings.remind_on), (None, None));
		let rate = book.data().rate_entry_on(&id("car"), book.today).unwrap();
		assert_eq!(rate.rate_e8, 7_250_000);
		book.bus.undo().unwrap();
	}
}
