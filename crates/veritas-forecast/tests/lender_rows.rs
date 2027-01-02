//! FC-1, LR: payments to a loan's lender recorded as spending
//! (docs/finance/forecasting.md, LR-E1 to LR-E10).

#![allow(clippy::unwrap_used, reason = "integration tests fail by panicking")]

mod support;

use serde_json::json;
use support::*;
use veritas_domain::{
	AccountKind, AccountMeta, ConditionsOp, LoanPart, LoanPaymentPart, LoanPaymentPartId, Rule,
	RuleId, RuleStage, Schedule, ScheduleId, SplitRole, Transaction, TransactionId,
};
use veritas_forecast::{Forecaster, Projection, ScheduledFlows};

const TODAY: &str = "2026-12-14";
const LENDER: &str = "Harbor Home Loans";
const OLD_MONTHS: [&str; 5] = ["2026-06", "2026-07", "2026-08", "2026-09", "2026-10"];

fn lent(book: &mut Book, loan: &str, payment: Option<i64>) {
	let meta = AccountMeta {
		kind: Some(AccountKind::Liability),
		loan_payment: payment.map(cents),
		loan_payment_day: payment.map(|_| 1),
		lender: Some(LENDER.to_owned()),
		..Default::default()
	};
	book.budget.account_meta.insert(acct(loan), meta);
}

/// The home loan with nothing recorded into it.
fn unpaid_loan() -> Book {
	let mut book = Book::household();
	book.category("Housing", "Bills").payee(LENDER);
	book.opening("CHK", "2026-05-31", 5_000_000);
	book.opening("LOAN", "2026-05-31", -20_000_000);
	lent(&mut book, "LOAN", Some(150_000));
	book
}

fn home_loan() -> Book {
	let mut book = unpaid_loan();
	book.transfer("CHK", "LOAN", "2026-11-01", -150_000);
	book
}

fn old<'a>(book: &'a mut Book, on: &str, amount: i64) -> &'a mut Transaction {
	book.spend("Housing", on, -amount).payee_is(LENDER)
}

fn old_split(book: &mut Book, on: &str, lines: &[(&str, i64)]) -> String {
	let id = format!("split-{on}");
	let total: i64 = lines.iter().map(|(_, amount)| amount).sum();
	let whole = book.row_with_id(&id, "CHK", on, -total);
	whole.payee_is(LENDER).split = SplitRole::Parent;
	for (category, amount) in lines {
		book.spend(category, on, -amount).child_of(&id);
	}
	id
}

fn flows_on(book: &Book, today: &str) -> ScheduledFlows {
	let forecaster = Forecaster::new(&book.budget).unwrap();
	let through = Forecaster::horizon_end(date(today)).unwrap();
	forecaster.scheduled_flows(date(today), through).unwrap()
}

fn projected_on(book: &Book, today: &str) -> Projection {
	let forecaster = Forecaster::new(&book.budget).unwrap();
	let known = flows_on(book, today);
	forecaster.project(date(today), &known, None).unwrap()
}

/// The rows a loan takes, by date and size.
fn taken_on(book: &Book, today: &str) -> Vec<(String, i64)> {
	let taken = flows_on(book, today).repeated;
	let rows = taken.iter().map(|id| &book.budget.transactions[id]);
	let mut rows: Vec<_> = rows
		.map(|row| (row.date.to_string(), -row.amount.minor()))
		.collect();
	rows.sort();
	rows
}

fn taken(book: &Book) -> Vec<(String, i64)> {
	taken_on(book, TODAY)
}

fn rows(all: &[(&str, i64)]) -> Vec<(String, i64)> {
	let all = all.iter();
	all.map(|(on, amount)| ((*on).to_owned(), *amount))
		.collect()
}

/// What January takes from checking, and how much of it is a typical month's.
fn january(book: &Book) -> (i64, i64) {
	let projection = projected_on(book, TODAY);
	let checking = |month: usize| projection.months[month].balances[&acct("CHK")].minor();
	let typical = projection.months[1].baselined_net_flow.minor();
	(checking(0) - checking(1), -typical)
}

#[test]
fn lr_e1_old_rows_to_the_lender_are_not_forecast_beside_the_loan() {
	let mut book = home_loan();
	for month in OLD_MONTHS {
		old(&mut book, &format!("{month}-01"), 150_000);
	}
	assert_eq!(january(&book), (150_000, 0));
}

/// 150000 to the lender on the 1st, June to October.
fn with_old_rows(mut book: Book) -> Book {
	for month in OLD_MONTHS {
		old(&mut book, &format!("{month}-01"), 150_000);
	}
	book
}

#[test]
fn lr_e2_a_row_within_the_margin_is_taken() {
	let mut book = home_loan();
	old(&mut book, "2026-09-01", 158_000);
	old(&mut book, "2026-10-01", 165_000);
	assert_eq!(taken(&book), rows(&[("2026-09-01", 158_000)]));
	let mut book = home_loan();
	old(&mut book, "2026-07-01", 138_749);
	old(&mut book, "2026-08-01", 138_750);
	old(&mut book, "2026-09-01", 161_250);
	old(&mut book, "2026-10-01", 161_251);
	let edges = [("2026-08-01", 138_750), ("2026-09-01", 161_250)];
	assert_eq!(taken(&book), rows(&edges));
}

#[test]
fn lr_e3_extra_principal_inside_a_row_leaves_with_it() {
	let mut book = home_loan();
	old(&mut book, "2026-10-01", 160_000);
	old(&mut book, "2026-10-02", 20_000);
	assert_eq!(taken(&book), rows(&[("2026-10-01", 160_000)]));
	let (all, typical) = january(&book);
	assert_eq!(all - typical, 150_000);
}

#[test]
fn lr_e4_a_split_is_taken_whole() {
	let parts = [("Housing", 61_000), ("Electric", 51_200), ("Fun", 37_800)];
	let mut book = home_loan();
	for month in OLD_MONTHS {
		old_split(&mut book, &format!("{month}-01"), &parts);
	}
	assert_eq!(taken(&book).len(), 15);
	assert_eq!(january(&book), (150_000, 0));
}

#[test]
fn lr_e5_each_due_date_takes_one_row_and_none_when_a_recorded_payment_is_for_it() {
	let mut book = home_loan();
	old(&mut book, "2026-10-01", 150_000);
	old(&mut book, "2026-10-12", 150_000);
	old(&mut book, "2026-11-03", 150_000);
	assert_eq!(taken(&book), rows(&[("2026-10-01", 150_000)]));
}

/// Only a payment of exactly 150000 is a regular one with no interest line.
#[test]
fn lr_4_a_recorded_payment_near_the_stored_one_pays_its_date() {
	let after = |paid: i64| {
		let mut book = unpaid_loan();
		book.transfer("CHK", "LOAN", "2026-11-01", -paid);
		old(&mut book, "2026-11-03", 150_000);
		taken(&book).len()
	};
	assert_eq!((after(161_250), after(161_251)), (0, 1));
}

#[test]
fn lr_4_a_payment_recorded_for_a_day_ahead_pays_the_date_nearest_it() {
	let with_one_on = |ahead: Option<&str>| {
		let mut book = home_loan();
		old(&mut book, "2026-12-01", 150_000);
		if let Some(on) = ahead {
			book.transfer("CHK", "LOAN", on, -150_000);
		}
		taken_on(&book, "2026-12-02").len()
	};
	assert_eq!(with_one_on(None), 1);
	assert_eq!(with_one_on(Some("2026-12-04")), 0, "December's, paid late");
	assert_eq!(with_one_on(Some("2026-12-30")), 1, "January's");
}

#[test]
fn lr_1_a_payment_recorded_only_for_a_day_ahead_takes_nothing() {
	let mut book = with_old_rows(unpaid_loan());
	book.transfer("CHK", "LOAN", "2027-01-01", -150_000);
	assert!(taken(&book).is_empty());
}

#[test]
fn lr_e6_nothing_is_taken_until_a_payment_is_recorded() {
	let mut book = with_old_rows(unpaid_loan());
	old(&mut book, "2026-11-01", 150_000);
	assert!(taken(&book).is_empty());
	assert_eq!(january(&book), (150_000, 150_000));
	let missed = flows_on(&book, TODAY).unforecast;
	assert_eq!(missed[0].loan, Some(acct("LOAN")));
}

#[test]
fn lr_e7_other_spending_stays() {
	let mut book = home_loan();
	old(&mut book, "2026-10-01", 2_500);
	book.payee("Harbor Storage");
	old(&mut book, "2026-09-01", 150_000).payee_is("Harbor Storage");
	assert!(taken(&book).is_empty());
}

#[test]
fn lr_e8_a_row_for_a_date_ahead_stays() {
	let mut book = home_loan();
	old(&mut book, "2026-12-28", 150_000);
	assert!(taken_on(&book, "2026-12-30").is_empty());
	assert_eq!(
		taken_on(&book, "2027-01-02"),
		rows(&[("2026-12-28", 150_000)])
	);
}

/// The home loan beside another from the same lender, last paid `latest`.
fn two_loans(payment: Option<i64>, latest: i64) -> Book {
	let mut book = home_loan();
	book.account("SECOND", true);
	book.opening("SECOND", "2026-05-31", -10_000_000);
	lent(&mut book, "SECOND", payment);
	book.transfer("CHK", "SECOND", "2026-11-01", -latest);
	book
}

#[test]
fn lr_e9_a_loan_that_is_not_forecast_keeps_the_rows_nearer_its_payment() {
	let mut book = two_loans(None, 145_000);
	old(&mut book, "2026-09-01", 145_000);
	old(&mut book, "2026-10-01", 150_000);
	assert_eq!(taken(&book), rows(&[("2026-10-01", 150_000)]));
	old(&mut book, "2026-08-01", 147_500);
	assert_eq!(taken(&book).len(), 1, "a tie stays");
}

#[test]
fn lr_e10_two_loans_each_take_their_own() {
	let mut book = two_loans(Some(40_000), 40_000);
	let mut all = Vec::new();
	for month in OLD_MONTHS {
		for amount in [40_000, 150_000] {
			let on = format!("{month}-01");
			old(&mut book, &on, amount);
			all.push((on, amount));
		}
	}
	assert_eq!(taken(&book), all);
	assert_eq!(january(&book), (190_000, 0));
}

#[test]
fn lr_e11_two_equal_loans_share_the_rows() {
	let mut book = two_loans(Some(150_000), 150_000);
	for month in OLD_MONTHS {
		old(&mut book, &format!("{month}-01"), 150_000);
		old(&mut book, &format!("{month}-01"), 150_000);
	}
	assert_eq!(taken(&book).len(), 10);
	assert_eq!(january(&book), (300_000, 0));
}

#[test]
fn lr_e12_a_row_goes_on_to_the_other_loan_once_the_nearer_date_has_one() {
	let mut book = two_loans(Some(145_000), 145_000);
	for month in OLD_MONTHS {
		old(&mut book, &format!("{month}-01"), 150_000);
		old(&mut book, &format!("{month}-01"), 150_000);
	}
	assert_eq!(taken(&book).len(), 10);
	assert_eq!(january(&book), (295_000, 0));
}

/// The home loan, and a second at 145000 whose recorded payment is December's.
fn second_paid_in_december() -> Book {
	let mut book = home_loan();
	book.account("SECOND", true);
	book.opening("SECOND", "2026-05-31", -10_000_000);
	lent(&mut book, "SECOND", Some(145_000));
	book.transfer("CHK", "SECOND", "2026-12-01", -145_000);
	book
}

#[test]
fn lr_e13_a_row_goes_on_to_the_other_loan_when_the_nearer_date_is_paid() {
	let mut book = second_paid_in_december();
	old(&mut book, "2026-11-02", 148_000);
	assert_eq!(taken(&book), rows(&[("2026-11-02", 148_000)]));
}

#[test]
fn lr_e14_a_loan_that_is_not_forecast_still_keeps_the_row() {
	let mut book = second_paid_in_december();
	book.account("THIRD", true);
	book.opening("THIRD", "2026-05-31", -10_000_000);
	lent(&mut book, "THIRD", None);
	book.transfer("CHK", "THIRD", "2026-11-01", -147_000);
	old(&mut book, "2026-11-02", 149_000);
	assert!(taken(&book).is_empty());
}

#[test]
fn lr_4_due_dates_take_the_nearest_amount_then_the_nearest_date() {
	let mut book = home_loan();
	old(&mut book, "2026-10-01", 151_000);
	old(&mut book, "2026-10-12", 150_000);
	assert_eq!(taken(&book), rows(&[("2026-10-12", 150_000)]));
	let mut book = home_loan();
	old(&mut book, "2026-09-01", 150_000);
	old(&mut book, "2026-09-16", 150_000);
	let first = rows(&[("2026-09-01", 150_000)]);
	assert_eq!(taken(&book), first, "as near to October 1");
	old(&mut book, "2026-09-17", 150_000);
	assert_eq!(taken(&book).len(), 2, "nearer October 1");
	let mut book = home_loan();
	let meta = book.budget.account_meta.get_mut(&acct("LOAN")).unwrap();
	meta.loan_payment_day = Some(31);
	old(&mut book, "2026-09-30", 150_000);
	assert_eq!(taken(&book).len(), 1, "a short month's last day");
}

#[test]
fn lr_4_a_late_payment_is_for_the_date_the_loan_says() {
	let mut book = unpaid_loan();
	let parts = [("Loan interest", 90_000)];
	let paid = old_split(&mut book, "2026-10-14", &parts);
	let whole = TransactionId::new(&paid);
	book.budget.transactions.get_mut(&whole).unwrap().amount = cents(-100_000);
	book.transfer("CHK", "LOAN", "2026-10-14", -10_000)
		.child_of(&paid);
	old(&mut book, "2026-10-01", 150_000);
	old(&mut book, "2026-09-01", 150_000);
	let taken = taken(&book);
	assert!(taken.contains(&("2026-09-01".to_owned(), 150_000)));
	assert!(!taken.contains(&("2026-10-01".to_owned(), 150_000)));
}

#[test]
fn lr_2_a_recorded_payments_payee_names_the_lender_too() {
	let recorded_split = |lender: Option<&str>| {
		let mut book = unpaid_loan();
		let meta = book.budget.account_meta.get_mut(&acct("LOAN")).unwrap();
		meta.lender = lender.map(str::to_owned);
		let paid = old_split(&mut book, "2026-11-01", &[("Loan interest", 90_000)]);
		let whole = TransactionId::new(&paid);
		book.budget.transactions.get_mut(&whole).unwrap().amount = cents(-150_000);
		book.transfer("CHK", "LOAN", "2026-11-01", -60_000)
			.child_of(&paid);
		old(&mut book, "2026-10-01", 150_000);
		taken(&book)
	};
	let both = rows(&[("2026-10-01", 150_000), ("2026-11-01", 90_000)]);
	assert_eq!(recorded_split(None), both, "with its own interest line");
	assert_eq!(recorded_split(Some(" harbor  HOME loans ")), both);

	let mut book = with_old_rows(home_loan());
	let meta = book.budget.account_meta.get_mut(&acct("LOAN")).unwrap();
	meta.lender = Some(" ".to_owned());
	assert!(taken(&book).is_empty());
}

#[test]
fn lr_3_only_unlinked_spending_from_an_account_that_paid_the_loan_is_taken() {
	let mut book = home_loan();
	old(&mut book, "2026-06-01", 150_000).account = acct("VISA");
	old(&mut book, "2026-07-01", -150_000);
	old(&mut book, "2026-08-01", 150_000).bill("Other");
	old_split(&mut book, "2026-09-01", &[("Housing", 150_000)]);
	for row in book.budget.transactions.values_mut() {
		if row.date == date("2026-09-01") && row.split != SplitRole::Parent {
			row.bill("Other");
		}
	}
	assert!(taken(&book).is_empty());
}

/// Its interest is no spending the home loan could take.
#[test]
fn lr_7_a_payment_into_another_loan_is_never_taken() {
	let into_the_other = |mapped: bool| {
		let mut book = two_loans(None, 130_000);
		let split = [("Loan interest", 150_000)];
		let id = old_split(&mut book, "2026-10-01", &split);
		let line = book.budget.transactions.values_mut();
		let mut lines =
			line.filter(|row| row.date == date("2026-10-01") && row.split != SplitRole::Parent);
		let line = lines.next().unwrap().id.clone();
		if mapped {
			let part = LoanPaymentPart {
				id: LoanPaymentPartId::new("part"),
				payment: TransactionId::new(&id),
				line,
				part: LoanPart::Interest,
				loan: Some(acct("SECOND")),
				computed: None,
				tombstone: false,
			};
			book.budget.loan_payment_parts.insert(part.id.clone(), part);
		}
		taken(&book).len()
	};
	assert_eq!(into_the_other(false), 1);
	assert_eq!(into_the_other(true), 0);
	let mut book = two_loans(None, 130_000);
	let id = old_split(&mut book, "2026-10-01", &[("Loan interest", 90_000)]);
	let whole = TransactionId::new(&id);
	book.budget.transactions.get_mut(&whole).unwrap().amount = cents(-150_000);
	book.transfer("CHK", "SECOND", "2026-10-01", -60_000)
		.child_of(&id);
	assert!(taken(&book).is_empty());
}

#[test]
fn lr_1_a_loan_closed_or_paid_off_takes_nothing() {
	let mut book = with_old_rows(home_loan());
	let loan = book.budget.accounts.get_mut(&acct("LOAN")).unwrap();
	loan.closed = true;
	assert!(taken(&book).is_empty());
	let mut book = with_old_rows(home_loan());
	book.transfer("CHK", "LOAN", "2026-12-02", -19_850_000);
	assert!(taken(&book).is_empty());
}

#[test]
fn lr_6_a_taken_row_leaves_month_to_date_and_the_not_forecast_note() {
	let mut book = home_loan();
	for month in ["2026-09", "2026-10", "2026-11"] {
		book.spend("Housing", &format!("{month}-20"), -10_000);
	}
	old(&mut book, "2026-12-01", 150_000);
	let december = projected_on(&book, TODAY).months[0].baselined_net_flow;
	assert_eq!(december, cents(-10_000), "still to come this month");

	let unfiled = |mut book: Book| {
		for month in OLD_MONTHS {
			old(&mut book, &format!("{month}-01"), 150_000).category = None;
		}
		projected_on(&book, TODAY).not_forecast
	};
	assert_eq!(unfiled(unpaid_loan()), cents(150_000));
	assert_eq!(unfiled(home_loan()), cents(0));
}

/// 150000 a month from CHK, starting in January.
fn add_bill(book: &mut Book, payee: &str) {
	let when = json!({
		"start": "2027-01-01", "frequency": "monthly", "interval": 1, "endMode": "never",
	});
	let is = |field: &str, op: &str, value: serde_json::Value| json!({"field": field, "op": op, "value": value});
	let conditions = json!([
		is("account", "is", json!("CHK")),
		is("payee", "is", json!(payee)),
		is("date", "isapprox", when),
		is("amount", "is", json!(-150_000)),
	]);
	let rule = Rule {
		id: RuleId::new("rule"),
		stage: RuleStage::Default,
		conditions_op: ConditionsOp::And,
		conditions_json: conditions.to_string(),
		actions_json: "[]".to_owned(),
		tombstone: false,
	};
	let bill = Schedule {
		id: ScheduleId::new("Mortgage"),
		name: Some("Mortgage".to_owned()),
		rule: rule.id.clone(),
		posts_transaction: false,
		completed: false,
		next_date: Some(date("2027-01-01")),
		tombstone: false,
	};
	book.budget.rules.insert(rule.id.clone(), rule);
	book.budget.schedules.insert(bill.id.clone(), bill);
}

#[test]
fn a_bill_added_later_takes_over() {
	let mut book = with_old_rows(home_loan());
	let before = january(&book);
	add_bill(&mut book, Book::transfer_payee("LOAN").as_str());
	assert!(taken(&book).is_empty(), "the bill has them");
	assert_eq!(january(&book), before);
}

#[test]
fn lr_3_a_row_a_bill_took_is_not_the_loans() {
	let mut book = with_old_rows(home_loan());
	add_bill(&mut book, LENDER);
	assert!(taken(&book).is_empty());
}

#[test]
fn deleting_the_recorded_payment_brings_the_old_forecast_back() {
	let mut book = with_old_rows(home_loan());
	for row in book.budget.transactions.values_mut() {
		row.tombstone |= row.transfer.is_some();
	}
	assert!(taken(&book).is_empty());
	let never_recorded = with_old_rows(unpaid_loan());
	assert_eq!(
		projected_on(&book, TODAY),
		projected_on(&never_recorded, TODAY)
	);
}

#[test]
fn a_household_with_no_loan_takes_nothing() {
	let mut book = Book::household();
	book.category("Housing", "Bills").payee(LENDER);
	book.opening("CHK", "2026-05-31", 5_000_000);
	let book = with_old_rows(book);
	assert!(taken(&book).is_empty());
	assert_eq!(january(&book), (150_000, 150_000));
}
