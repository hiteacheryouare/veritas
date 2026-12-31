//! docs/finance/interest.md INT-10: what interest does to every statement and
//! report, on the household INT-10.6 works through.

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

use book::{Book, add_loan, cents, day};
use veritas_domain::{
	Account, AccountId, AccountInterest, AccountLabel, AccountMeta, AccountRate, AddedInterest,
	BudgetData, CategoryId, CategoryMeta, InterestKind, InterestSpan, LoanMethod, Money, PaidEvery,
	Posting, RateBasis, Row, SavingsCompounding, SpanReason, SplitRole, Transaction, TransactionId,
};
use veritas_forecast::wrapped;
use veritas_reports::{
	Bucket, Decision, NodeKind, Period, balance_sheet, cash_flow, classify, debt_paydown,
	income_statement, money_went, net_profit, owners_equity, sankey, tax_summary,
};
use veritas_rules::{InterestBook, LinkedRows, RuleBook, Sides, behind_on_payments};
use veritas_session::accounts::{self, set_off_budget};
use veritas_session::interest::{self, RateEntry, SavingsSettings};
use veritas_session::loans::{self, Parts, PaymentDraft};
use veritas_session::off_budget_flip::{FlipReport, off_budget_flip_preview};
use veritas_session::transactions;

fn id(text: &str) -> AccountId {
	AccountId::new(text)
}

fn row(id: &str, account: &str, date: &str, amount: i64, category: Option<&str>) -> Transaction {
	Transaction {
		id: TransactionId::new(id),
		account: AccountId::new(account),
		date: day(date),
		amount: cents(amount),
		payee: None,
		category: category.map(CategoryId::new),
		notes: None,
		cleared: true,
		reconciled: false,
		split: SplitRole::None,
		transfer: None,
		schedule: None,
		starting_balance: category.is_none(),
		sort_order: 0.0,
		imported_payee: None,
		tombstone: false,
		split_error: None,
	}
}

fn put(data: &mut BudgetData, row: Transaction) {
	data.transactions.insert(row.id.clone(), row);
}

fn lend(data: &mut BudgetData, loan: &str, owed: i64, method: LoanMethod, from: &str, rate: i64) {
	let label = if method == LoanMethod::Daily36525 {
		AccountLabel::StudentLoan
	} else {
		AccountLabel::AutoLoan
	};
	let meta = AccountMeta {
		label: Some(label.code().to_owned()),
		..AccountMeta::default()
	};
	add_loan(data, loan, owed, meta);
	let rate = AccountRate::first(id(loan), rate);
	data.account_rates.insert(rate.key(), rate);
	data.account_interest.insert(
		id(loan),
		AccountInterest {
			account: id(loan),
			active: true,
			kind: InterestKind::Loan {
				method,
				added: AddedInterest::Simple,
			},
			interest_day: 31,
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

/// December 31 2026: checking 500000, savings that asks 1000000, off-budget
/// savings that doesn't 500000, a deferred student loan of 1200000 and a car
/// of 2000000 last paid on December 10.
fn household() -> Book {
	let mut book = Book::with("2027-01-01", |data| {
		let mut hys: Account = data.accounts[&id("savings")].clone();
		hys.id = id("hys");
		hys.name = "hys".to_owned();
		hys.off_budget = true;
		data.accounts.insert(hys.id.clone(), hys);
		let mut earned = data.categories[&CategoryId::new("pay")].clone();
		earned.id = CategoryId::new("earned");
		earned.name = "Interest".to_owned();
		data.category_mapping
			.insert(earned.id.clone(), earned.id.clone());
		data.category_meta.insert(
			earned.id.clone(),
			CategoryMeta {
				kind: None,
				archived_on: None,
				tax_bucket: Some("interest_income".to_owned()),
			},
		);
		data.categories.insert(earned.id.clone(), earned);
		for (account, amount) in [
			("checking", 500_000),
			("savings", 1_000_000),
			("hys", 500_000),
		] {
			let start = format!("{account}-start");
			put(data, row(&start, account, "2026-01-01", amount, None));
		}
		lend(
			data,
			"student",
			1_200_000,
			LoanMethod::Daily36525,
			"2027-01-01",
			6_800_000,
		);
		lend(
			data,
			"car",
			2_000_000,
			LoanMethod::Daily365,
			"2026-12-10",
			7_250_000,
		);
		let span = InterestSpan {
			account: id("student"),
			from: day("2027-01-01"),
			until: Some(day("2027-02-28")),
			capitalizes_on: None,
			reason: SpanReason::NotPaying,
			asked_paying: false,
		};
		data.interest_spans
			.insert((span.account.clone(), span.from), span);
		for (month, wages) in [("01", "w1"), ("02", "w2")] {
			let on = |day: &str| format!("2027-{month}-{day}");
			put(
				data,
				row(wages, "checking", &on("05"), 400_000, Some("pay")),
			);
			let food = format!("food-{month}");
			put(
				data,
				row(&food, "checking", &on("06"), -60_000, Some("bills")),
			);
		}
	});
	for (account, posting, category) in [
		("savings", Posting::Ask, Some(CategoryId::new("earned"))),
		("hys", Posting::Auto, None),
	] {
		let settings = SavingsSettings {
			active: true,
			posting,
			paid_every: PaidEvery::Month,
			compounding: SavingsCompounding::Daily,
			last_arrived: Some(day("2026-12-31")),
			category,
			rate: Some((4_400_000, RateBasis::Apy)),
		};
		book.act(|data, today, _| interest::save_savings(data, &id(account), &settings, today))
			.unwrap();
	}
	pay(&mut book, "car", "2027-01-10", 45_000, 12_315);
	book
}

fn pay(book: &mut Book, loan: &str, date: &str, total: i64, interest: i64) {
	let draft = PaymentDraft {
		id: None,
		from: id("checking"),
		loan: id(loan),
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
	};
	book.act(|data, today, clock| {
		let rules = RuleBook::new(data);
		loans::record_payment(data, &draft, &rules, today, clock).map(|(rows, _)| rows)
	})
	.unwrap();
}

fn run(book: &mut Book, today: &str) {
	book.today = day(today);
	let daily = interest::daily(book.data(), book.today, 1.0).unwrap();
	book.found(|_| daily.held.clone());
	book.act(|_, _, _| Ok(daily.booked.clone())).unwrap();
}

fn confirm(book: &mut Book, end: &str) {
	book.act(|data, today, clock| {
		interest::add(data, &id("savings"), day(end), today, clock).map(|answer| answer.rows)
	})
	.unwrap();
}

fn january() -> Book {
	let mut book = household();
	run(&mut book, "2027-02-01");
	confirm(&mut book, "2027-01-31");
	book
}

/// January, then February with savings' interest still waiting.
fn february() -> Book {
	let mut book = january();
	pay(&mut book, "car", "2027-02-10", 45_000, 12_114);
	run(&mut book, "2027-03-01");
	book
}

fn month(first: &str, last: &str) -> Period {
	Period::new(day(first), day(last)).unwrap()
}

const JANUARY: (&str, &str) = ("2027-01-01", "2027-01-31");
const FEBRUARY: (&str, &str) = ("2027-02-01", "2027-02-28");

/// Net worth, income, expenses, net income, off-budget interest and budget
/// cash, with every ST-3 check.
fn figures(book: &Book, (first, last): (&str, &str)) -> [i64; 6] {
	let data = book.data();
	let rows = classify(data);
	let dates = month(first, last);
	let sheet = balance_sheet(data, &rows, dates.last()).unwrap();
	let income = income_statement(data, &rows, dates).unwrap();
	let equity = owners_equity(data, &rows, dates).unwrap();
	let cash = cash_flow(data, &rows, dates).unwrap();
	assert_eq!(equity.closing, sheet.net_worth);
	assert_eq!(equity.unexplained().unwrap(), Money::ZERO);
	assert_eq!(equity.net_income.total, income.net_income.total);
	assert_eq!(cash.net_profit.total, income.net_income.total);
	assert_eq!(cash.unexplained().unwrap(), Money::ZERO);
	let groups = income.expenses.iter().map(|group| group.total);
	let groups = Money::checked_sum(groups).unwrap();
	assert_eq!(
		groups.checked_add(income.added_interest.total).unwrap(),
		income.total_expenses.total
	);
	[
		sheet.net_worth.minor(),
		income.total_revenue.total.minor(),
		income.total_expenses.total.minor(),
		income.net_income.total.minor(),
		equity.off_budget_interest.total.minor(),
		cash.closing.minor(),
	]
}

fn balances(book: &Book, on: &str) -> BTreeMap<String, i64> {
	let rows = classify(book.data());
	veritas_reports::account_balances(book.data(), &rows, day(on))
		.unwrap()
		.into_iter()
		.map(|line| (line.account.to_string(), line.balance.minor()))
		.collect()
}

fn balance(book: &Book, account: &str, on: &str) -> i64 {
	balances(book, on)[account]
}

#[test]
fn january_ties_on_every_statement() {
	let book = january();
	let on = JANUARY.1;
	for (account, expected) in [
		("checking", 795_000),
		("savings", 1_003_664),
		("hys", 501_832),
		("student", -1_206_926),
		("car", -1_967_315),
	] {
		assert_eq!(balance(&book, account, on), expected, "{account}");
	}
	assert_eq!(
		figures(&book, JANUARY),
		[-873_745, 403_664, 79_241, 324_423, 1_832, 1_798_664]
	);
	let data = book.data();
	let rows = classify(data);
	let dates = month(JANUARY.0, JANUARY.1);
	let sheet = balance_sheet(data, &rows, dates.last()).unwrap();
	assert_eq!(sheet.total_assets, cents(2_300_496));
	assert_eq!(sheet.total_liabilities, cents(3_174_241));
	let equity = owners_equity(data, &rows, dates).unwrap();
	assert_eq!(equity.opening, cents(-1_200_000));
	assert_eq!(equity.revaluations.total, Money::ZERO);
	assert_eq!(equity.loan_entries.total, Money::ZERO);
	let cash = cash_flow(data, &rows, dates).unwrap();
	assert_eq!(cash.opening, cents(1_500_000));
	assert_eq!(cash.added_interest.total, cents(6_926));
	assert_eq!(cash.debt_paydown.total, cents(-32_685));
	assert_eq!(cash.net_cash_flow.total, cents(298_664));
	assert_eq!(data.estimated_interest().len(), 3);
}

#[test]
fn a_waiting_entry_is_in_no_figure_until_it_is_added() {
	let mut book = february();
	assert_eq!(
		figures(&book, FEBRUARY),
		[-550_454, 400_000, 78_369, 321_631, 1_660, 2_093_664]
	);
	let on = FEBRUARY.1;
	assert_eq!(balance(&book, "checking", on), 1_090_000);
	assert_eq!(balance(&book, "hys", on), 503_492);
	assert_eq!(balance(&book, "student", on), -1_213_181);
	assert_eq!(balance(&book, "car", on), -1_934_429);
	confirm(&mut book, "2027-02-28");
	assert_eq!(
		figures(&book, FEBRUARY),
		[-547_133, 403_321, 78_369, 324_952, 1_660, 2_096_985]
	);
	assert_eq!(balance(&book, "savings", on), 1_006_985);
}

/// INT-14.9.
#[test]
fn a_rate_entered_later_leaves_every_past_figure_alone() {
	let mut book = february();
	let past = ["2026-12-31", "2027-01-10", "2027-01-31", "2027-02-10"];
	let read = |book: &Book| {
		let rows = classify(book.data());
		let months = [JANUARY, FEBRUARY].map(|dates| {
			(
				figures(book, dates),
				net_profit(book.data(), &rows, month(dates.0, dates.1)).unwrap(),
			)
		});
		(past.map(|on| balances(book, on)), months)
	};
	let before = read(&book);
	for account in ["savings", "hys", "student", "car"] {
		let savings = matches!(account, "savings" | "hys");
		let rate = RateEntry {
			from: Some(day("2027-01-05")),
			rate_e8: 2_000_000,
			basis: if savings {
				RateBasis::Apy
			} else {
				RateBasis::Nominal
			},
			waives_unpaid: false,
		};
		book.act(|data, today, _| interest::set_rate(data, &id(account), &rate, today))
			.unwrap();
	}
	assert_eq!(read(&book), before, "added");
	book.act(|data, _, _| interest::delete_rate(data, &id("car"), Some(day("2027-01-05"))))
		.unwrap();
	assert_eq!(read(&book), before, "deleted");
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	assert!(!interest.revised(&id("savings")).unwrap().is_empty());
}

#[test]
fn a_payment_that_covers_added_interest_counts_it_once() {
	let mut book = february();
	book.today = day("2027-03-15");
	pay(&mut book, "student", "2027-03-15", 20_000, 3_128);
	assert_eq!(balance(&book, "student", "2027-03-15"), -1_196_309);
	let data = book.data();
	let rows = classify(data);
	let report = net_profit(data, &rows, month("2027-01-01", "2027-03-31")).unwrap();
	let student: i64 = rows
		.rows()
		.iter()
		.filter(|row| {
			row.decision == Decision::AddedInterest
				|| (row.date == day("2027-03-15")
					&& row.category == Some(CategoryId::new("interest")))
		})
		.map(|row| -row.amount.minor())
		.sum();
	assert_eq!(student, 16_309);
	assert_eq!(report.added_interest.total, cents(13_181));
	assert_eq!(report.debt_paydown.total, cents(32_685 + 32_886 + 16_872));
	assert!(!tax_summary(data, &rows, 2026).unwrap().paid_added_interest);
	assert!(tax_summary(data, &rows, 2027).unwrap().paid_added_interest);
}

/// The person can point at one line of a deposit, or split a row we added.
#[test]
fn interest_in_a_split_is_still_interest() {
	let earned = |book: &Book| {
		let rows = classify(book.data());
		let earned = rows.rows().iter();
		earned
			.filter(|row| row.account == id("hys") && row.decision == Decision::OffBudgetInterest)
			.map(|row| row.amount.minor())
			.sum::<i64>()
	};
	let mut book = household();
	book.today = day("2027-02-10");
	let before = earned(&book);
	book.found(|_| {
		let mut whole = row("deposit", "hys", "2027-01-31", 53_664, None);
		whole.starting_balance = false;
		whole.split = SplitRole::Parent;
		let line = |name: &str, amount| Transaction {
			split: SplitRole::Child {
				parent: whole.id.clone(),
			},
			..Transaction {
				id: TransactionId::new(name),
				amount: cents(amount),
				..whole.clone()
			}
		};
		let lines = [line("moved", 50_000), line("interest", 3_664)];
		std::iter::once(whole.clone())
			.chain(lines)
			.map(Row::Transaction)
			.collect()
	});
	let line = TransactionId::new("interest");
	book.act(|data, today, _| interest::confirm(data, &id("hys"), day("2027-01-31"), &line, today))
		.unwrap();
	assert_eq!(earned(&book) - before, 3_664);

	let mut book = february();
	let added = |book: &Book| {
		let data = book.data();
		let period = data.periods_of(&id("student")).next().unwrap();
		data.interest_row(period).unwrap().id.clone()
	};
	let january = added(&book);
	book.act(|data, _, clock| {
		let mut draft = transactions::draft_of(data, &january)?;
		let half = draft.amount.minor() / 2;
		draft.splits = [half, draft.amount.minor() - half]
			.map(|amount| transactions::Line {
				id: None,
				amount: cents(amount),
				payee: None,
				category: None,
				notes: None,
			})
			.to_vec();
		transactions::edit(data, &january, &draft, None, clock)
	})
	.unwrap();
	book.today = day("2027-03-15");
	pay(&mut book, "student", "2027-03-15", 20_000, 3_128);
	let rows = classify(book.data());
	let summary = tax_summary(book.data(), &rows, 2027).unwrap();
	assert!(summary.paid_added_interest);
	let report = net_profit(book.data(), &rows, month("2027-01-01", "2027-03-31")).unwrap();
	assert_eq!(report.added_interest.total, cents(13_181));
}

#[test]
fn the_report_cards_leave_added_interest_out_of_the_money_that_went() {
	let book = january();
	let data = book.data();
	let rows = classify(data);
	let dates = month(JANUARY.0, JANUARY.1);
	let went = money_went(data, &rows, dates).unwrap();
	assert_eq!(went.spent.total, cents(72_315));
	assert_eq!(went.total.total, cents(105_000));
	assert_eq!(went.spent.rows.len(), 2);
	let card = debt_paydown(data, &rows, dates, day("2026-12-31")).unwrap();
	assert_eq!(card.paydown.total, cents(32_685));
	assert_eq!(card.added_interest.total, cents(6_926));
	assert_eq!(card.owed, cents(3_174_241));
	assert_eq!(card.owed_before, Some(cents(3_200_000)));
	let [car] = card.accounts.as_slice() else {
		panic!("only the car was paid");
	};
	assert_eq!(car.same_payment.as_ref().unwrap().total, cents(12_315));
	assert_eq!(car.added_interest.total, Money::ZERO);
	assert!(!car.charged_in_account);
}

#[test]
fn the_flow_of_money_shows_added_interest_on_both_sides() {
	let book = january();
	let data = book.data();
	let flow = sankey(data, &classify(data), month(JANUARY.0, JANUARY.1)).unwrap();
	let value = |kind: NodeKind| flow.node(&kind).map(|node| node.value.minor());
	assert_eq!(value(NodeKind::Income), Some(410_590));
	assert!(
		flow.node(&NodeKind::Income).unwrap().rows.is_empty(),
		"ST-8 rule 6: its rows leave out the interest that joined the loan"
	);
	assert_eq!(value(NodeKind::AddedToLoans), Some(6_926));
	assert_eq!(value(NodeKind::InterestAdded), Some(6_926));
	assert_eq!(value(NodeKind::DebtPaydown), Some(32_685));
	assert_eq!(value(NodeKind::Unallocated), Some(298_664));
	assert_eq!(value(NodeKind::Category(None)), None);
}

#[test]
fn tax_counts_what_was_credited_and_says_what_is_left_out() {
	let mut book = february();
	let interest = |book: &Book| {
		let summary = tax_summary(book.data(), &classify(book.data()), 2027).unwrap();
		let bucket = summary.bucket(Bucket::InterestIncome).unwrap().clone();
		let off_budget: i64 = summary
			.off_budget_interest
			.iter()
			.map(|found| found.line.total.minor())
			.sum();
		assert_eq!(summary.buckets.len(), 1);
		assert!(!summary.paid_added_interest);
		(bucket.total.minor(), bucket.estimated.minor(), off_budget)
	};
	assert_eq!(interest(&book), (3_664, 3_664, 3_492));
	let january = book.data().interest_periods[&(id("savings"), day("2027-01-31"))]
		.transaction
		.clone()
		.unwrap();
	book.act(|data, _, _| transactions::set_cleared(data, std::slice::from_ref(&january), true))
		.unwrap();
	assert_eq!(interest(&book), (3_664, 0, 3_492));
}

#[test]
fn tax_says_how_much_of_what_is_off_budget_is_an_estimate() {
	let mut book = february();
	let hys = |book: &Book, end: &str| {
		let period = &book.data().interest_periods[&(id("hys"), day(end))];
		period.transaction.clone().unwrap()
	};
	let clear = |book: &mut Book, end: &str| {
		let row = hys(book, end);
		book.act(|data, _, _| transactions::set_cleared(data, std::slice::from_ref(&row), true))
			.unwrap();
	};
	let estimated = |book: &Book| {
		let summary = tax_summary(book.data(), &classify(book.data()), 2027).unwrap();
		let bucket = summary.bucket(Bucket::InterestIncome).unwrap();
		(
			summary.off_budget_estimated.minor(),
			bucket.estimated.minor(),
		)
	};
	assert_eq!(estimated(&book), (3_492, 3_664));
	clear(&mut book, "2027-01-31");
	assert_eq!(estimated(&book), (1_660, 3_664));
	clear(&mut book, "2027-02-28");
	assert_eq!(estimated(&book), (0, 3_664));
}

#[test]
fn a_loan_behind_on_payments_says_about_how_much_is_unpaid() {
	let mut book = january();
	book.today = day("2027-04-01");
	let behind = |on: &str| {
		behind_on_payments(book.data(), day(on), book.today)
			.unwrap()
			.into_iter()
			.map(|(loan, amount)| (loan.to_string(), amount.minor()))
			.collect::<Vec<_>>()
	};
	assert_eq!(behind("2027-01-31"), [], "21 days");
	assert_eq!(behind("2027-02-24"), [], "45 days");
	// 1967315 at 7.25%, 46 days: 390.768… a day.
	assert_eq!(behind("2027-02-25"), [("car".to_owned(), 17_975)]);
	assert_eq!(
		behind("2028-01-01"),
		behind("2027-04-01"),
		"never ahead of today"
	);
}

#[test]
fn a_file_that_lost_its_records_reads_the_rows_as_actual_would() {
	let book = january();
	let with = classify(book.data());
	let mut data = book.data().clone();
	data.interest_periods.clear();
	let without = classify(&data);
	for row in with.rows() {
		let plain = without.get(&row.id).unwrap();
		assert_eq!((plain.amount, plain.date), (row.amount, row.date));
		if matches!(
			row.decision,
			Decision::AddedInterest | Decision::OffBudgetInterest
		) {
			assert_eq!(plain.decision, Decision::OffBudgetRevaluation);
		} else {
			assert_eq!(plain.decision, row.decision);
		}
	}
	let equity = owners_equity(&data, &without, month(JANUARY.0, JANUARY.1)).unwrap();
	assert_eq!(equity.loan_entries.total, cents(-6_926));
	assert_eq!(equity.revaluations.total, cents(1_832));
	assert_eq!(equity.unexplained().unwrap(), Money::ZERO);
}

#[test]
fn wrapped_counts_added_interest_and_never_calls_it_a_day_of_spending() {
	let book = january();
	let data = book.data();
	let year = wrapped(data, &classify(data), 2027, day("2027-01-31")).unwrap();
	assert_eq!(year.total_out, cents(79_241));
	assert!(year.no_spend.dates.contains(&day("2027-01-31")));
	assert_eq!(year.changes_in_asset_value, Money::ZERO);
	let named: i64 = year
		.top_categories
		.iter()
		.map(|rank| rank.total.minor())
		.sum();
	assert_eq!(named, 72_315);
	assert!(year.top_payees.is_empty());
}

#[test]
fn savings_moves_on_budget_with_its_interest_as_income() {
	let mut book = household();
	run(&mut book, "2028-01-01");
	let data = book.data();
	let flip =
		off_budget_flip_preview(data, &classify(data), &id("hys"), book.today, None).unwrap();
	let interest = flip.interest.clone().unwrap();
	assert_eq!(interest.rows, 12);
	assert_eq!(interest.category, Some(CategoryId::new("earned")));
	assert_eq!(flip.envelope_entries, 12);
	assert_eq!(flip.envelope_amount, interest.amount);
	let effect = |report: FlipReport| {
		let found = flip.effects.iter().find(|effect| effect.report == report);
		let found = found.unwrap();
		found.after.minor() - found.before.minor()
	};
	assert_eq!(effect(FlipReport::Expenses), 0);
	let december = data.interest_periods[&(id("hys"), day("2027-12-31"))].clone();
	let december = data.interest_row(&december).unwrap().amount.minor();
	assert_eq!(effect(FlipReport::Income), december);

	let wages = CategoryId::new("pay");
	book.act(|data, today, _| set_off_budget(data, &id("hys"), false, Some(&wages), today))
		.unwrap();
	let rows = classify(book.data());
	let filed = rows.rows().iter().filter(|row| {
		row.account == id("hys")
			&& row.decision == Decision::Income
			&& row.category.as_ref() == Some(&wages)
	});
	assert_eq!(filed.count(), 12);
	book.undo();
	assert!(book.data().accounts[&id("hys")].off_budget);
	assert_eq!(
		balance(&book, "hys", "2027-12-31"),
		500_000 + interest.amount.minor()
	);
}

#[test]
fn a_loan_with_added_interest_stays_off_budget() {
	let mut book = january();
	let move_on = |book: &mut Book, account: &str| {
		book.act(|data, today, _| set_off_budget(data, &id(account), false, None, today))
	};
	let refused = move_on(&mut book, "student").unwrap_err();
	assert!(refused.to_string().contains("stays off budget"));
	move_on(&mut book, "car").unwrap();
	assert!(!book.data().account_interest[&id("car")].active);
}

#[test]
fn closing_adds_the_banks_last_interest_before_the_balance_moves() {
	let mut book = household();
	run(&mut book, "2027-02-10");
	let close = |book: &mut Book, interest: i64| {
		book.act(|data, today, clock| {
			accounts::close_with_interest(
				data,
				&id("savings"),
				cents(interest),
				Some(&id("checking")),
				None,
				today,
				clock,
			)
		})
	};
	assert!(close(&mut book, 1_100).is_err(), "January is waiting");
	confirm(&mut book, "2027-01-31");
	close(&mut book, 1_100).unwrap();
	assert_eq!(balance(&book, "savings", "2027-02-10"), 0);
	let last = &book.data().interest_periods[&(id("savings"), day("2027-02-10"))];
	assert_eq!(last.start, day("2027-02-01"));
	assert_eq!(book.data().interest_row(last).unwrap().amount, cents(1_100));
	assert_eq!(
		tax_summary(book.data(), &classify(book.data()), 2027)
			.unwrap()
			.bucket(Bucket::InterestIncome)
			.unwrap()
			.total,
		cents(4_764)
	);
	book.act(|data, _, _| accounts::reopen_account(data, &id("savings")))
		.unwrap();
	book.today = day("2027-04-01");
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	assert_eq!(interest.waiting(&id("savings")).unwrap(), []);
}
