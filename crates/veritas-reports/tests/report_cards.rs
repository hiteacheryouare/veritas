//! docs/finance/report-cards.md RC-12: the cases Veritas's own cards must
//! get right, one per row of its tables.

#![allow(clippy::unwrap_used, reason = "integration tests fail by panicking")]

mod support;

use support::*;
use veritas_domain::{
	AccountId, AccountMeta, CategoryKind, Goal, GoalId, GoalStatus, Money, PayeeId,
};
use veritas_reports::{
	AccountLine, CardLine, CardPeriod, DebtPaydown, EnvelopeLine, MoneyWent, Period, card_rows,
	cash_flow, debt_paydown, money_went, net_profit, pays_only_loans, purchases_in,
};

fn went(book: &Book, period: Period) -> MoneyWent {
	money_went(&book.budget, &book.classify(), period).unwrap()
}

fn debt(book: &Book, period: Period) -> DebtPaydown {
	let before = period.first().naive().pred_opt().unwrap().into();
	debt_paydown(&book.budget, &book.classify(), period, before).unwrap()
}

/// Spending, debt paydown, savings, unreviewed out, total.
fn parts(card: &MoneyWent) -> [i64; 5] {
	[
		card.net_profit.expenses.total,
		card.net_profit.debt_paydown.total,
		card.net_profit.savings.total,
		card.unreviewed_out.total,
		card.total.total,
	]
	.map(Money::minor)
}

fn accounts(lines: &[AccountLine]) -> Vec<(&str, i64)> {
	lines
		.iter()
		.map(|line| (line.account.as_str(), line.line.total.minor()))
		.collect()
}

fn envelopes(lines: &[EnvelopeLine]) -> Vec<(&str, i64)> {
	lines
		.iter()
		.map(|line| {
			(
				line.category.as_ref().map_or("(none)", |id| id.as_str()),
				line.line.total.minor(),
			)
		})
		.collect()
}

fn uncounted(card: &DebtPaydown) -> Vec<(&str, &str, i64)> {
	card.uncounted
		.iter()
		.map(|payment| {
			(
				payment.account.as_str(),
				payment
					.envelope
					.category
					.as_ref()
					.map_or("(none)", |id| id.as_str()),
				payment.envelope.line.total.minor(),
			)
		})
		.collect()
}

/// RC-2.4, and RC-1.6 for the total: its rows add up to it.
fn assert_identity(book: &Book, period: Period) {
	let classification = book.classify();
	let card = went(book, period);
	let statement = cash_flow(&book.budget, &classification, period).unwrap();
	assert_eq!(
		card.net_profit.income.total.minor() + card.unreviewed_in.total.minor()
			- card.total.total.minor(),
		statement.change_from_operations.minor(),
	);
	let rows = card_rows(&book.budget, &classification, period, &CardLine::Total).unwrap();
	let sum: i64 = rows
		.iter()
		.map(|id| classification.get(id).unwrap().amount.minor())
		.sum();
	assert_eq!(-sum, card.total.total.minor());
}

/// A household with Checking, a car loan, a boat loan and a brokerage.
fn household() -> Book {
	let mut book = Book::new();
	book.account("Checking", false)
		.account("Car Loan", true)
		.account("Boat Loan", true)
		.account("Brokerage", true)
		.group("Income", true)
		.group("Everyday", false)
		.category("Paycheck", "Income", None)
		.category("Groceries", "Everyday", None)
		.category("Car payment", "Everyday", None)
		.category("Investing", "Everyday", None);
	for (id, account, balance) in [
		("open-chk", "Checking", 500_000),
		("open-car", "Car Loan", -980_000),
		("open-boat", "Boat Loan", -400_000),
		("open-brk", "Brokerage", 900_000),
	] {
		book.row(id, account, "2026-10-31", balance)
			.starting_balance = true;
	}
	book
}

fn december() -> Period {
	period("2026-12-01", "2026-12-26")
}

/// RC-5's worked example.
fn day_one() -> Book {
	let mut book = household();
	book.row("pay", "Checking", "2026-12-04", 300_000)
		.in_category("Paycheck");
	book.row("food", "Checking", "2026-12-06", -42_000)
		.in_category("Groceries");
	book.transfer("car", "Checking", "Car Loan", "2026-12-08", -35_000)
		.in_category("Car payment");
	book.transfer("boat", "Checking", "Boat Loan", "2026-12-09", -15_000);
	book.transfer("invest", "Checking", "Brokerage", "2026-12-10", -20_000)
		.in_category("Investing");
	book
}

fn goal(book: &mut Book, category: &str, status: GoalStatus) {
	book.budget.goals.insert(
		GoalId::new(category),
		Goal {
			id: GoalId::new(category),
			category: cat(category),
			target: Money::from_minor(150_000),
			target_date: None,
			icon: None,
			color: None,
			status,
			reached_month: None,
			closed_month: None,
			released_to: None,
			released: None,
			activity_seen_through: None,
			activity_seen_total: None,
			close_month_dismissed_available: None,
		},
	);
}

fn lender(book: &mut Book, account: &str) {
	book.budget.account_meta.insert(
		AccountId::new(account),
		AccountMeta {
			lender: Some("Harbor Credit Union".to_owned()),
			..AccountMeta::default()
		},
	);
}

#[test]
fn r1_the_master_scenarios_january() {
	let book = master();
	let card = went(&book, month("2027-01"));
	assert_eq!(parts(&card), [65_500, 32_000, 20_000, 0, 117_500]);
	assert_eq!(card.net_profit.income.total.minor(), 300_000);
	assert_eq!(card.net_profit.net_cash_flow.total.minor(), 182_500);
	assert_eq!(accounts(&card.debt_by_account), [("LOAN", 32_000)]);
	let largest = card.spending[0].category.as_ref().unwrap();
	assert_eq!(largest, &cat("Car purchase"));
	assert_identity(&book, month("2027-01"));

	let loans = debt(&book, month("2027-01"));
	assert_eq!(loans.paydown.total.minor(), 32_000);
	assert_eq!(
		loans.accounts[0]
			.same_payment
			.as_ref()
			.unwrap()
			.total
			.minor(),
		8_000
	);
	assert_eq!(loans.owed.minor(), 948_000);
	assert_eq!(loans.owed_before.unwrap().minor(), 980_000);
}

#[test]
fn r2_the_same_month_with_no_stored_kinds() {
	let mut book = master();
	book.budget.category_meta.clear();
	let card = went(&book, month("2027-01"));
	assert_eq!(parts(&card), [117_500, 0, 0, 0, 117_500]);
	assert_eq!(card.unsorted_out.total.minor(), 102_000);
	assert_eq!(card.net_profit.net_profit.total.minor(), 182_500);
	assert_identity(&book, month("2027-01"));
}

#[test]
fn r3_sorting_moves_money_between_parts_and_never_changes_the_total() {
	let mut book = day_one();
	let card = went(&book, december());
	assert_eq!(parts(&card), [97_000, 0, 0, 15_000, 112_000]);
	assert_eq!(card.unsorted_out.total.minor(), 55_000);
	assert_eq!(
		envelopes(&card.unsorted),
		[("Car payment", 35_000), ("Investing", 20_000)]
	);
	assert_eq!(card.net_profit.net_profit.total.minor(), 203_000);
	assert_eq!(card.net_profit.net_cash_flow.total.minor(), 203_000);
	assert_identity(&book, december());

	book.meta("Car payment", CategoryKind::DebtPrincipal)
		.meta("Investing", CategoryKind::Savings);
	let card = went(&book, december());
	assert_eq!(parts(&card), [42_000, 35_000, 20_000, 15_000, 112_000]);
	assert_eq!(card.unsorted_out.total.minor(), 0);
	assert_eq!(card.net_profit.net_profit.total.minor(), 258_000);
	assert_identity(&book, december());

	book.get("boat").in_category("Car payment");
	let card = went(&book, december());
	assert_eq!(parts(&card), [42_000, 50_000, 20_000, 0, 112_000]);
	assert!(card.unreviewed_out.rows.is_empty());
	assert_eq!(card.net_profit.net_cash_flow.total.minor(), 188_000);
	assert_eq!(
		accounts(&card.debt_by_account),
		[("Car Loan", 35_000), ("Boat Loan", 15_000)]
	);
	assert_identity(&book, december());
}

#[test]
fn r4_every_way_a_loan_payment_can_be_entered() {
	struct Case {
		name: &'static str,
		kind: Option<CategoryKind>,
		category: Option<&'static str>,
		transfer: bool,
		parts: [i64; 5],
		unsorted: i64,
		paydown: i64,
		uncounted: i64,
		misfiled: i64,
	}
	let plain = Case {
		name: "",
		kind: None,
		category: Some("Car payment"),
		transfer: true,
		parts: [35_000, 0, 0, 0, 35_000],
		unsorted: 0,
		paydown: 0,
		uncounted: 0,
		misfiled: 0,
	};
	let cases = [
		Case {
			name: "a debt envelope",
			kind: Some(CategoryKind::DebtPrincipal),
			parts: [0, 35_000, 0, 0, 35_000],
			paydown: 35_000,
			..plain
		},
		Case {
			name: "an envelope with no stored kind",
			unsorted: 35_000,
			uncounted: 35_000,
			..plain
		},
		Case {
			name: "a stored expense",
			kind: Some(CategoryKind::Expense),
			uncounted: 35_000,
			..plain
		},
		Case {
			name: "a savings envelope",
			kind: Some(CategoryKind::Savings),
			parts: [0, 0, 35_000, 0, 35_000],
			..plain
		},
		Case {
			name: "no envelope",
			category: None,
			parts: [0, 0, 0, 35_000, 35_000],
			uncounted: 35_000,
			..plain
		},
		Case {
			name: "not a transfer, in a debt envelope",
			kind: Some(CategoryKind::DebtPrincipal),
			transfer: false,
			misfiled: 35_000,
			..plain
		},
		Case {
			name: "not a transfer, in an ordinary envelope",
			transfer: false,
			..plain
		},
	];
	for case in cases {
		let mut book = household();
		if let Some(kind) = case.kind {
			book.meta("Car payment", kind);
		}
		let row = if case.transfer {
			book.transfer("car", "Checking", "Car Loan", "2026-12-08", -35_000)
		} else {
			book.row("car", "Checking", "2026-12-08", -35_000)
		};
		if let Some(category) = case.category {
			row.in_category(category);
		}
		let card = went(&book, december());
		assert_eq!(parts(&card), case.parts, "{}", case.name);
		assert_eq!(
			card.unsorted_out.total.minor(),
			case.unsorted,
			"{}",
			case.name
		);
		let loans = debt(&book, december());
		assert_eq!(loans.paydown.total.minor(), case.paydown, "{}", case.name);
		let not_counted: i64 = uncounted(&loans).iter().map(|line| line.2).sum();
		assert_eq!(not_counted, case.uncounted, "{}", case.name);
		let misfiled: i64 = envelopes(&loans.misfiled).iter().map(|line| line.1).sum();
		assert_eq!(misfiled, case.misfiled, "{}", case.name);
		assert_identity(&book, december());
	}
}

#[test]
fn r4_a_split_payment_lists_the_rest_of_it() {
	let mut book = household();
	book.meta("Car payment", CategoryKind::DebtPrincipal)
		.category("Interest", "Everyday", None);
	book.parent("pay", "Checking", "2026-12-08", -35_000);
	book.transfer("principal", "Checking", "Car Loan", "2026-12-08", -27_000)
		.in_category("Car payment")
		.child_of("pay");
	book.row("interest", "Checking", "2026-12-08", -8_000)
		.in_category("Interest")
		.child_of("pay");
	assert_eq!(
		parts(&went(&book, december())),
		[8_000, 27_000, 0, 0, 35_000]
	);
	let loans = debt(&book, december());
	assert_eq!(loans.paydown.total.minor(), 27_000);
	assert_eq!(
		loans.accounts[0]
			.same_payment
			.as_ref()
			.unwrap()
			.total
			.minor(),
		8_000
	);
}

#[test]
fn rc6_3_another_loans_payment_in_the_same_split_isnt_this_loans_spending() {
	let mut book = household();
	book.meta("Car payment", CategoryKind::DebtPrincipal)
		.category("Interest", "Everyday", None)
		.category("Boat payment", "Everyday", None)
		.account("Boat Loan", true);
	book.parent("pay", "Checking", "2026-12-08", -70_000);
	book.transfer("principal", "Checking", "Car Loan", "2026-12-08", -27_000)
		.in_category("Car payment")
		.child_of("pay");
	book.row("interest", "Checking", "2026-12-08", -8_000)
		.in_category("Interest")
		.child_of("pay");
	book.transfer("boat", "Checking", "Boat Loan", "2026-12-08", -35_000)
		.in_category("Boat payment")
		.child_of("pay");
	let loans = debt(&book, december());
	assert_eq!(loans.accounts[0].account.as_str(), "Car Loan");
	assert_eq!(
		loans.accounts[0]
			.same_payment
			.as_ref()
			.unwrap()
			.total
			.minor(),
		8_000
	);
}

#[test]
fn rc6_5_a_misfiled_line_is_net_of_refunds_and_a_refund_alone_has_none() {
	let mut book = household();
	book.meta("Car payment", CategoryKind::DebtPrincipal);
	book.row("refund", "Checking", "2026-12-10", 5_000)
		.in_category("Car payment");
	assert_eq!(envelopes(&debt(&book, december()).misfiled), []);
	book.row("paid", "Checking", "2026-12-08", -5_000)
		.in_category("Car payment");
	assert_eq!(envelopes(&debt(&book, december()).misfiled), []);
	book.row("more", "Checking", "2026-12-09", -30_000)
		.in_category("Car payment");
	assert_eq!(
		envelopes(&debt(&book, december()).misfiled),
		[("Car payment", 30_000)]
	);
}

#[test]
fn st6_1_the_balance_moving_for_other_reasons_is_flagged() {
	let mut book = household();
	book.row("food", "Checking", "2026-12-08", -4_000);
	let flow = |book: &Book| cash_flow(&book.budget, &book.classify(), december()).unwrap();
	assert!(!flow(&book).moved_otherwise());
	book.transfer("out", "Checking", "Brokerage", "2026-12-09", -3_000);
	assert!(flow(&book).moved_otherwise());
}

#[test]
fn r5_money_coming_in_never_hides_a_loan_payment() {
	let mut book = household();
	book.transfer("car", "Checking", "Car Loan", "2026-12-08", -35_000);
	book.transfer("back", "Checking", "Brokerage", "2026-12-09", 35_000);
	let card = went(&book, december());
	assert_eq!(card.unreviewed_out.total.minor(), 35_000);
	assert_eq!(card.unreviewed_in.total.minor(), 35_000);
	assert_eq!(card.total.total.minor(), 35_000);
	assert_eq!(card.net_profit.unreviewed.total.minor(), 0);
	assert_identity(&book, december());
}

#[test]
fn r6_a_refund_alone_makes_the_total_negative() {
	let mut book = household();
	book.row("refund", "Checking", "2027-04-10", 10_000)
		.in_category("Groceries");
	assert_eq!(
		parts(&went(&book, month("2027-04"))),
		[-10_000, 0, 0, 0, -10_000]
	);
}

#[test]
fn r9_no_comparison_when_the_history_starts_part_way_through_it() {
	let mut book = Book::new();
	book.account("Checking", false).account("Savings", true);
	book.row("early", "Savings", "2025-01-05", 1_000);
	book.row("first", "Checking", "2026-11-10", 5_000);
	let dates = CardPeriod::ThisMonth
		.resolve(date("2026-12-26"), 1)
		.unwrap();
	assert_eq!(dates.comparison(&book.classify()), None);
	book.row("first", "Checking", "2026-11-01", 5_000);
	assert_eq!(
		dates.comparison(&book.classify()),
		Some(period("2026-11-01", "2026-11-26"))
	);
}

#[test]
fn r10_a_later_purchase_waits_for_its_day() {
	let mut book = household();
	book.row("later", "Checking", "2026-12-30", -9_000)
		.in_category("Groceries");
	let dates = CardPeriod::ThisMonth
		.resolve(date("2026-12-26"), 1)
		.unwrap();
	assert_eq!(went(&book, dates.shown).total.total.minor(), 0);
	assert_eq!(
		book.net_profit(month("2026-12")).expenses.total.minor(),
		9_000
	);
}

#[test]
fn r11_keeping_an_envelope_as_spending_only_takes_it_off_the_line() {
	let mut book = day_one();
	let before = parts(&went(&book, december()));
	book.meta("Car payment", CategoryKind::Expense);
	let card = went(&book, december());
	assert_eq!(parts(&card), before);
	assert_eq!(card.unsorted_out.total.minor(), 20_000);
}

#[test]
fn r12_a_card_payment_counts_nowhere() {
	let book = master();
	assert_eq!(went(&book, month("2027-02")).total.total.minor(), 2_500);
	assert_identity(&book, month("2027-02"));
}

#[test]
fn r13_and_r14_a_payment_to_a_loan_inside_the_budget_is_named() {
	let mut book = household();
	book.account("Student Loan", false);
	book.row("open-student", "Student Loan", "2026-10-31", -700_000)
		.starting_balance = true;
	book.transfer("student", "Checking", "Student Loan", "2026-12-08", -35_000);

	let card = went(&book, december());
	assert_eq!(card.total.total.minor(), 0);
	assert!(card.on_budget_loans.is_empty());
	assert_eq!(accounts(&card.budget_moves), [("Student Loan", 35_000)]);

	lender(&mut book, "Student Loan");
	let card = went(&book, december());
	assert_eq!(parts(&card), [0; 5]);
	assert_eq!(accounts(&card.on_budget_loans), [("Student Loan", 35_000)]);
	assert_eq!(
		accounts(&debt(&book, december()).on_budget_loans),
		[("Student Loan", 35_000)]
	);

	book.budget
		.accounts
		.get_mut(&AccountId::new("Student Loan"))
		.unwrap()
		.off_budget = true;
	let card = went(&book, december());
	assert_eq!(card.unreviewed_out.total.minor(), 35_000);
	assert!(card.on_budget_loans.is_empty());
}

#[test]
fn r15_an_open_goals_envelope_is_never_unsorted() {
	let mut book = household();
	book.account("Travel", true)
		.category("Japan trip", "Everyday", None);
	goal(&mut book, "Japan trip", GoalStatus::Active);
	book.transfer("trip", "Checking", "Travel", "2026-12-08", -10_000)
		.in_category("Japan trip");
	for status in [GoalStatus::Active, GoalStatus::Reached] {
		goal(&mut book, "Japan trip", status);
		let card = went(&book, december());
		assert_eq!(card.net_profit.expenses.total.minor(), 10_000);
		assert_eq!(card.unsorted_out.total.minor(), 0);
	}
	goal(&mut book, "Japan trip", GoalStatus::Closed);
	assert_eq!(went(&book, december()).unsorted_out.total.minor(), 10_000);
}

#[test]
fn r15_a_loan_paid_from_an_open_goal_offers_no_kind() {
	let mut book = household();
	goal(&mut book, "Car payment", GoalStatus::Active);
	book.transfer("car", "Checking", "Car Loan", "2026-12-08", -35_000)
		.in_category("Car payment");
	let loans = debt(&book, december());
	assert_eq!(uncounted(&loans), [("Car Loan", "Car payment", 35_000)]);
	assert!(loans.uncounted[0].envelope.open_goal);
}

#[test]
fn r16_and_r17_an_uncounted_payment_keeps_its_line_until_the_kind_is_debt() {
	let mut book = household();
	book.transfer("car", "Checking", "Car Loan", "2026-12-08", -35_000)
		.in_category("Car payment");
	assert_eq!(went(&book, december()).unsorted_out.total.minor(), 35_000);
	assert_eq!(
		uncounted(&debt(&book, december())),
		[("Car Loan", "Car payment", 35_000)]
	);

	book.meta("Car payment", CategoryKind::Expense);
	assert_eq!(went(&book, december()).unsorted_out.total.minor(), 0);
	assert_eq!(
		uncounted(&debt(&book, december())),
		[("Car Loan", "Car payment", 35_000)]
	);

	book.meta("Car payment", CategoryKind::DebtPrincipal);
	assert!(debt(&book, december()).uncounted.is_empty());
	assert_eq!(parts(&went(&book, december())), [0, 35_000, 0, 0, 35_000]);
}

fn paid_off_by_february() -> Book {
	let mut book = household();
	book.budget
		.transactions
		.retain(|id, _| !id.as_str().starts_with("open-"));
	book.row("open", "Car Loan", "2026-12-31", -70_000)
		.starting_balance = true;
	book.transfer("jan", "Checking", "Car Loan", "2027-01-10", -35_000)
		.in_category("Car payment");
	book.transfer("feb", "Checking", "Car Loan", "2027-02-10", -35_000)
		.in_category("Car payment");
	book
}

#[test]
fn r18_a_loan_paid_off_later_was_still_a_loan_when_it_was_paid() {
	let book = paid_off_by_february();
	let january = debt(&book, month("2027-01"));
	assert_eq!(uncounted(&january), [("Car Loan", "Car payment", 35_000)]);
	assert_eq!(january.owed.minor(), 35_000);
	assert_eq!(january.owed_before.unwrap().minor(), 70_000);

	let february = debt(&book, month("2027-02"));
	assert_eq!(uncounted(&february), [("Car Loan", "Car payment", 35_000)]);
	assert_eq!(february.owed.minor(), 0);
	assert_eq!(february.owed_before.unwrap().minor(), 35_000);

	let march = debt(&book, period("2027-03-01", "2027-03-05"));
	assert!(march.uncounted.is_empty() && march.accounts.is_empty() && !march.has_loans);
	assert_eq!(march.owed_before, None);
}

#[test]
fn r19_a_payment_on_the_day_the_loan_starts() {
	let mut book = paid_off_by_february();
	book.budget
		.transactions
		.retain(|id, _| id.as_str().starts_with("nothing"));
	book.row("open", "Car Loan", "2027-01-10", -50_000)
		.starting_balance = true;
	book.transfer("jan", "Checking", "Car Loan", "2027-01-10", -20_000)
		.in_category("Car payment");
	let january = debt(&book, month("2027-01"));
	assert_eq!(uncounted(&january), [("Car Loan", "Car payment", 20_000)]);
	assert_eq!(january.owed.minor(), 30_000);
	assert_eq!(january.owed_before, None);
}

#[test]
fn a_payment_that_reaches_the_loan_days_later_is_judged_on_the_day_it_arrives() {
	let mut book = household();
	book.budget
		.transactions
		.retain(|id, _| !id.as_str().starts_with("open-"));
	book.row("open", "Car Loan", "2027-01-10", -50_000)
		.starting_balance = true;
	book.transfer("jan", "Checking", "Car Loan", "2027-01-08", -20_000)
		.in_category("Car payment");
	book.get("janm").date = date("2027-01-10");
	let january = debt(&book, month("2027-01"));
	assert_eq!(uncounted(&january), [("Car Loan", "Car payment", 20_000)]);
	assert_eq!(january.owed.minor(), 30_000);
	assert_eq!(january.owed_before, None);
}

#[test]
fn two_payments_that_clear_a_loan_on_one_day_both_went_to_a_loan() {
	let mut book = household();
	book.account("Savings", false);
	book.row("small", "Boat Loan", "2026-12-01", 380_000);
	book.transfer("a", "Checking", "Boat Loan", "2026-12-08", -10_000)
		.in_category("Car payment");
	book.transfer("b", "Savings", "Boat Loan", "2026-12-08", -10_000)
		.in_category("Car payment");
	assert_eq!(
		uncounted(&debt(&book, december())),
		[("Boat Loan", "Car payment", 20_000)]
	);
}

#[test]
fn r20_a_kind_set_later_applies_to_past_months() {
	let mut book = paid_off_by_february();
	book.meta("Car payment", CategoryKind::DebtPrincipal);
	for (period, owed) in [("2027-01", 35_000), ("2027-02", 0)] {
		let card = debt(&book, month(period));
		assert_eq!(card.paydown.total.minor(), 35_000);
		assert!(card.uncounted.is_empty());
		assert_eq!(card.owed.minor(), owed);
	}
}

#[test]
fn rc6_6_interest_entered_in_the_loan_is_noticed_and_never_netted() {
	let mut book = household();
	book.meta("Car payment", CategoryKind::DebtPrincipal);
	book.transfer("car", "Checking", "Car Loan", "2026-12-08", -35_000)
		.in_category("Car payment");
	book.row("charge", "Car Loan", "2026-12-15", -8_000).payee = Some(PayeeId::new("Lender"));
	let card = debt(&book, december());
	assert_eq!(card.paydown.total.minor(), 35_000);
	assert!(card.accounts[0].charged_in_account);
	assert_eq!(
		card.owed_before.unwrap().minor() - card.owed.minor(),
		27_000
	);
}

#[test]
fn four_loans_fold_into_three_and_a_rest_that_adds_up() {
	let mut book = household();
	book.meta("Car payment", CategoryKind::DebtPrincipal);
	for (index, amount) in [9_000, 7_000, 5_000, 3_000, 1_000].into_iter().enumerate() {
		let account = format!("Loan {index}");
		book.account(&account, true);
		book.row(&format!("open-{index}"), &account, "2026-10-31", -100_000)
			.starting_balance = true;
		book.transfer(
			&format!("pay-{index}"),
			"Checking",
			&account,
			"2026-12-08",
			-amount,
		)
		.in_category("Car payment");
	}
	let card = debt(&book, december());
	let listed: i64 = card.accounts[..3]
		.iter()
		.map(|line| line.paid.total.minor())
		.sum();
	let rest = card.rest.unwrap();
	assert_eq!(rest.total.minor(), 4_000);
	assert_eq!(listed + rest.total.minor(), card.paydown.total.minor());
	assert_eq!(
		card_rows(
			&book.budget,
			&book.classify(),
			december(),
			&CardLine::DebtToOthers
		)
		.unwrap(),
		ids(&["pay-3", "pay-4"])
	);
}

#[test]
fn rc4_the_fix_knows_what_an_envelope_holds() {
	let mut book = day_one();
	book.row("gas", "Checking", "2026-12-11", -4_000)
		.in_category("Car payment");
	let classification = book.classify();
	let only_loans = |category| pays_only_loans(&book.budget, &classification, &cat(category));
	assert!(only_loans("Car payment").unwrap());
	assert!(!only_loans("Investing").unwrap());
	assert!(!only_loans("Groceries").unwrap(), "it pays no account");
	assert_eq!(purchases_in(&classification, &cat("Car payment")), 1);
}

#[test]
fn rc1_8_a_card_and_the_net_profit_report_agree_on_any_dates() {
	let book = master();
	let classification = book.classify();
	for period in [
		month("2027-01"),
		month("2027-02"),
		period("2027-01-05", "2027-02-01"),
	] {
		let report = net_profit(&book.budget, &classification, period).unwrap();
		assert_eq!(went(&book, period).net_profit, report);
	}
}
