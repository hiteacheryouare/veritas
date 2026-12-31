//! FC-2 known flows from the budget itself (R-FC-1, R-BILL-5): bills and
//! income schedules expanded with Actual's recurrence, and loan payments
//! from loan metadata.

#![allow(clippy::unwrap_used, clippy::panic)]

mod support;

use serde_json::{Value, json};
use support::*;
use veritas_domain::{
	AccountKind, AccountLabel, AccountMeta, CategoryKind, ConditionsOp, PayeeId, Rule, RuleId,
	RuleStage, Schedule, ScheduleId, SplitRole, Transaction,
};
use veritas_forecast::{
	Certainty, ESTIMATED_SPLIT, FlowKind, Forecaster, NO_INTEREST_LINE, ScheduledFlows,
};

const TODAY: &str = "2027-01-15";

fn condition(field: &str, op: &str, value: Value) -> Value {
	let kind = match field {
		"payee" | "account" => "id",
		"amount" => "number",
		"date" => "date",
		_ => "string",
	};
	json!({"op": op, "field": field, "value": value, "type": kind})
}

fn monthly_on(start: &str) -> Value {
	json!({"start": start, "frequency": "monthly", "interval": 1, "endMode": "never"})
}

/// A schedule the way Actual stores one: a rule matching account, date and
/// amount, setting the category, plus the schedule row.
fn schedule<'a>(
	book: &'a mut Book,
	id: &str,
	date: Value,
	amount: Value,
	category: Option<&str>,
	next: &str,
) -> &'a mut Schedule {
	let conditions = json!([
		condition("account", "is", json!("CHK")),
		condition("date", "isapprox", date),
		amount,
	]);
	let actions = match category {
		Some(category) => {
			json!([{"op": "set", "field": "category", "value": category, "type": "id"}])
		}
		None => json!([]),
	};
	let rule = RuleId::new(format!("rule-{id}"));
	book.budget.rules.insert(
		rule.clone(),
		Rule {
			id: rule.clone(),
			stage: RuleStage::Default,
			conditions_op: ConditionsOp::And,
			conditions_json: conditions.to_string(),
			actions_json: actions.to_string(),
			tombstone: false,
		},
	);
	book.budget.schedules.insert(
		ScheduleId::new(id),
		Schedule {
			id: ScheduleId::new(id),
			name: Some(id.to_owned()),
			rule,
			posts_transaction: false,
			completed: false,
			next_date: Some(date_of(next)),
			tombstone: false,
		},
	);
	book.budget.schedules.get_mut(&ScheduleId::new(id)).unwrap()
}

fn date_of(text: &str) -> veritas_domain::CivilDate {
	date(text)
}

fn flows(book: &Book) -> ScheduledFlows {
	let forecaster = Forecaster::new(&book.budget).unwrap();
	let through = Forecaster::horizon_end(date(TODAY)).unwrap();
	forecaster.scheduled_flows(date(TODAY), through).unwrap()
}

fn of<'a>(flows: &'a ScheduledFlows, name: &str) -> Vec<&'a veritas_forecast::KnownFlow> {
	flows
		.flows
		.iter()
		.filter(|flow| flow.name == name)
		.collect()
}

#[test]
fn fc_2_exact_bill_repeats_monthly_through_the_horizon() {
	let mut book = Book::household();
	schedule(
		&mut book,
		"Rent",
		monthly_on("2026-06-01"),
		condition("amount", "is", json!(-165000)),
		Some("Rent"),
		"2027-02-01",
	);
	let result = flows(&book);
	let rent = of(&result, "Rent");
	assert_eq!(rent.len(), 12);
	assert_eq!(
		(rent[0].date, rent[11].date),
		(date("2027-02-01"), date("2028-01-01"))
	);
	assert!(rent.iter().all(|flow| flow.amount == cents(-165000)
		&& flow.kind == FlowKind::Expense
		&& flow.category == Some(cat("Rent"))
		&& flow.certainty == Certainty::Exact
		&& flow.account == acct("CHK")));
	assert!(result.unforecast.is_empty());
}

#[test]
fn r_bill_5_biweekly_paycheck_is_income() {
	let mut book = Book::household();
	schedule(
		&mut book,
		"Pay",
		json!({"start": "2027-01-01", "frequency": "weekly", "interval": 2, "endMode": "never"}),
		condition("amount", "is", json!(150000)),
		Some("Paycheck"),
		"2027-01-29",
	);
	let result = flows(&book);
	let pay = of(&result, "Pay");
	assert!(pay.iter().all(|flow| flow.kind == FlowKind::Income));
	assert_eq!(pay[0].date, date("2027-01-29"));
	let in_2027 = pay.iter().filter(|flow| flow.date.year() == 2027).count();
	assert_eq!(
		in_2027, 25,
		"27 in the year, minus Jan 1 and 15 already paid"
	);
}

#[test]
fn fc_2_estimates_use_linked_payments_and_midpoints() {
	let mut book = Book::household();
	for (month, amount) in [
		("2026-10", -9000),
		("2026-11", -9100),
		("2026-12", -9000),
		("2027-01", -9100),
	] {
		book.spend("Electric", &format!("{month}-05"), amount)
			.bill("Electric");
	}
	schedule(
		&mut book,
		"Electric",
		monthly_on("2026-10-05"),
		condition("amount", "isapprox", json!(-8000)),
		Some("Electric"),
		"2027-02-05",
	);
	schedule(
		&mut book,
		"Water",
		monthly_on("2026-10-20"),
		condition("amount", "isbetween", json!({"num1": -3000, "num2": -5001})),
		Some("Electric"),
		"2027-01-20",
	);
	let result = flows(&book);
	let electric = of(&result, "Electric");
	assert_eq!(electric[0].amount, cents(-9050));
	assert_eq!(electric[0].certainty, Certainty::Estimate);
	let water = of(&result, "Water");
	assert_eq!(water[0].date, date("2027-01-20"));
	assert_eq!(water[0].amount, cents(-4000), "Math.round(-4000.5)");
}

#[test]
fn fc_2_card_payment_schedules_are_transfers() {
	let mut book = Book::household();
	let card = schedule(
		&mut book,
		"Card",
		monthly_on("2026-12-28"),
		condition("amount", "is", json!(-60000)),
		None,
		"2027-01-28",
	)
	.rule
	.clone();
	let rule = book.budget.rules.get_mut(&card).unwrap();
	let mut conditions: Value = serde_json::from_str(&rule.conditions_json).unwrap();
	conditions
		.as_array_mut()
		.unwrap()
		.push(condition("payee", "is", json!("payee-VISA")));
	rule.conditions_json = conditions.to_string();
	let result = flows(&book);
	assert_eq!(
		of(&result, "Card")[0].kind,
		FlowKind::Transfer {
			counterpart: acct("VISA")
		}
	);
}

#[test]
fn fc_3_overdue_bills_count_now_and_unreadable_schedules_are_reported() {
	let mut book = Book::household();
	schedule(
		&mut book,
		"Late",
		monthly_on("2026-11-10"),
		condition("amount", "is", json!(-2000)),
		Some("Fun"),
		"2027-01-10",
	);
	schedule(
		&mut book,
		"Done",
		monthly_on("2026-11-10"),
		condition("amount", "is", json!(-2000)),
		Some("Fun"),
		"2027-02-10",
	)
	.completed = true;
	schedule(
		&mut book,
		"Vague",
		json!("2027-03"),
		condition("amount", "is", json!(-2000)),
		Some("Fun"),
		"2027-03-01",
	);
	let broken = schedule(
		&mut book,
		"Broken",
		monthly_on("2026-11-10"),
		condition("amount", "is", json!(-2000)),
		None,
		"2027-02-10",
	)
	.rule
	.clone();
	book.budget.rules.get_mut(&broken).unwrap().conditions_json = "not json".to_owned();
	let result = flows(&book);
	let late: Vec<_> = of(&result, "Late").iter().map(|flow| flow.date).collect();
	assert_eq!(late[..2], [date("2027-01-10"), date("2027-02-10")]);
	let projection = Forecaster::new(&book.budget)
		.unwrap()
		.project(date(TODAY), &result, None)
		.unwrap();
	assert_eq!(projection.months[0].known_net_income, cents(-2000));
	assert_eq!(projection.overdue[0].date, date("2027-01-10"));
	assert!(of(&result, "Done").is_empty());
	assert!(of(&result, "Vague").is_empty());
	let unforecast: Vec<_> = result
		.unforecast
		.iter()
		.map(|item| item.schedule.clone().unwrap())
		.collect();
	assert_eq!(
		unforecast,
		[ScheduleId::new("Broken"), ScheduleId::new("Vague")]
	);
}

#[test]
fn d2_a_bill_the_forecast_cannot_read_says_so_without_the_word_rule() {
	let mut book = Book::household();
	let any = schedule(
		&mut book,
		"Any",
		monthly_on("2026-11-10"),
		condition("amount", "is", json!(-2000)),
		Some("Fun"),
		"2027-02-10",
	)
	.rule
	.clone();
	book.budget.rules.get_mut(&any).unwrap().conditions_op = ConditionsOp::Or;
	let gone = schedule(
		&mut book,
		"Gone",
		monthly_on("2026-11-10"),
		condition("amount", "is", json!(-2000)),
		Some("Fun"),
		"2027-02-10",
	)
	.rule
	.clone();
	book.budget.rules.get_mut(&gone).unwrap().tombstone = true;
	let torn = schedule(
		&mut book,
		"Torn",
		monthly_on("2026-11-10"),
		condition("amount", "is", json!(-2000)),
		Some("Fun"),
		"2027-02-10",
	)
	.rule
	.clone();
	book.budget.rules.get_mut(&torn).unwrap().conditions_json = "[{".to_owned();
	let result = flows(&book);
	let reasons: Vec<(String, String)> = result
		.unforecast
		.iter()
		.map(|item| {
			(
				item.schedule.clone().unwrap().to_string(),
				item.reason.clone(),
			)
		})
		.collect();
	assert_eq!(
		reasons,
		[
			(
				"Any".to_owned(),
				"it has settings only Actual can apply.".to_owned()
			),
			("Gone".to_owned(), "its settings are missing.".to_owned()),
			(
				"Torn".to_owned(),
				"one of its conditions can't be read.".to_owned()
			),
		]
	);
	assert!(reasons.iter().all(|(_, reason)| !reason.contains("rule")));
}

fn loan_book() -> Book {
	let mut book = Book::household();
	book.opening("CHK", "2026-11-30", 500000);
	book.opening("LOAN", "2026-11-30", -1012000);
	book.row_with_id("pay", "CHK", "2026-12-10", -40000).split = SplitRole::Parent;
	book.transfer("CHK", "LOAN", "2026-12-10", -32000)
		.in_category("Loan principal")
		.child_of("pay");
	book.spend("Loan interest", "2026-12-10", -8000)
		.child_of("pay");
	book.set_rate("LOAN", 980);
	book.budget.account_meta.insert(
		acct("LOAN"),
		AccountMeta {
			kind: Some(AccountKind::Liability),
			loan_payment: Some(cents(40000)),
			loan_payment_day: Some(10),
			lender: None,
			label: None,
			..Default::default()
		},
	);
	book
}

#[test]
fn fc_2_loan_payments_come_from_loan_metadata() {
	let book = loan_book();
	let result = flows(&book);
	let loan = of(&result, "LOAN");
	assert_eq!(loan.len(), 24, "interest and principal for 12 months");
	assert_eq!(loan[0].date, date("2027-02-10"));
	assert_eq!(
		(loan[0].amount, loan[0].kind.clone()),
		(cents(-8003), FlowKind::Expense)
	);
	assert_eq!(loan[0].category, Some(cat("Loan interest")));
	assert_eq!(
		(
			loan[1].amount,
			loan[1].kind.clone(),
			loan[1].category.clone()
		),
		(
			cents(-31997),
			FlowKind::Transfer {
				counterpart: acct("LOAN")
			},
			Some(cat("Loan principal"))
		)
	);

	let projection = Forecaster::new(&book.budget)
		.unwrap()
		.project(date(TODAY), &result, None)
		.unwrap();
	assert_eq!(projection.months[1].balances[&acct("LOAN")], cents(-948003));
}

/// What a day's flows add to an account, from either side.
fn moved(flows: &ScheduledFlows, account: &str, on: &str) -> i64 {
	let on_day = flows.flows.iter().filter(|flow| flow.date == date(on));
	on_day
		.map(|flow| match &flow.kind {
			_ if flow.account == acct(account) => flow.amount.minor(),
			FlowKind::Transfer { counterpart } if *counterpart == acct(account) => {
				-flow.amount.minor()
			}
			_ => 0,
		})
		.sum()
}

/// A transfer's schedule, which Actual keeps on either of its accounts.
fn move_schedule<'a>(
	book: &'a mut Book,
	accounts: (&str, &str),
	when: (Value, &str),
	amount: i64,
) -> &'a mut Schedule {
	named_move(book, "Payment", accounts, when, amount)
}

fn named_move<'a>(
	book: &'a mut Book,
	name: &str,
	(on, other): (&str, &str),
	(when, next): (Value, &str),
	amount: i64,
) -> &'a mut Schedule {
	let amount = condition("amount", "is", json!(amount));
	schedule(book, name, when.clone(), amount.clone(), None, next);
	let rule = book
		.budget
		.rules
		.get_mut(&RuleId::new(format!("rule-{name}")));
	let payee = Book::transfer_payee(other);
	rule.unwrap().conditions_json = json!([
		condition("account", "is", json!(on)),
		condition("payee", "is", json!(payee.as_str())),
		condition("date", "isapprox", when),
		amount,
	])
	.to_string();
	let id = ScheduleId::new(name);
	book.budget.schedules.get_mut(&id).unwrap()
}

fn on_the_loan(book: &mut Book, amount: i64) -> &mut Schedule {
	let when = (monthly_on("2026-12-10"), "2027-02-10");
	move_schedule(book, ("LOAN", "CHK"), when, amount)
}

#[test]
fn fc_2_a_schedule_on_the_loans_side_is_the_loans_payment() {
	let mut book = loan_book();
	on_the_loan(&mut book, 40000);
	let result = flows(&book);
	assert!(result.unforecast.is_empty(), "{:?}", result.unforecast);
	assert!(result.loans.is_empty(), "nothing is split");
	assert_eq!(result.flows.len(), 12, "one transfer a month");
	for flow in &result.flows {
		let on = flow.date.to_string();
		assert!(matches!(flow.kind, FlowKind::Transfer { .. }), "{on}");
		assert_eq!(moved(&result, "CHK", &on), -40000, "{on}");
		assert_eq!(moved(&result, "LOAN", &on), 40000, "{on}");
	}
}

#[test]
fn fc_2_only_a_repeating_payment_replaces_the_stored_one() {
	let stored = |book: &Book| of(&flows(book), "LOAN").len();
	let mut book = loan_book();
	let once = (json!("2027-02-20"), "2027-02-20");
	move_schedule(&mut book, ("LOAN", "CHK"), once, 5000);
	assert_eq!(stored(&book), 24);
	assert_eq!(moved(&flows(&book), "CHK", "2027-02-20"), -5000);

	for (sides, amount) in [(("LOAN", "CHK"), 40000), (("CHK", "LOAN"), -40000)] {
		let mut book = loan_book();
		let once = (json!("2027-02-10"), "2027-02-10");
		move_schedule(&mut book, sides, once, amount);
		let result = flows(&book);
		for due in ["2027-02-10", "2027-03-10", "2028-01-10"] {
			assert_eq!(moved(&result, "CHK", due), -40000, "{sides:?} {due}");
		}
		assert_eq!(result.loans, [acct("LOAN")], "listed once");
	}

	let mut book = loan_book();
	on_the_loan(&mut book, 40000).completed = true;
	assert_eq!(stored(&book), 24, "an ended one");

	let mut book = loan_book();
	on_the_loan(&mut book, -40000);
	assert_eq!(
		moved(&flows(&book), "CHK", "2027-02-10"),
		0,
		"a draw and a payment"
	);
}

/// A card's payment is one whole transfer, and still the only one.
#[test]
fn fc_2_a_cards_schedule_replaces_its_stored_payment() {
	for (sides, amount) in [(("LOAN", "CHK"), 40000), (("CHK", "LOAN"), -40000)] {
		let mut book = loan_book();
		let meta = book.budget.account_meta.get_mut(&acct("LOAN")).unwrap();
		meta.label = Some(AccountLabel::CreditCard.code().to_owned());
		let when = (monthly_on("2026-12-10"), "2027-02-10");
		move_schedule(&mut book, sides, when, amount);
		let result = flows(&book);
		assert_eq!(moved(&result, "CHK", "2027-02-10"), -40000, "{sides:?}");
		assert_eq!(moved(&result, "LOAN", "2027-02-10"), 40000, "{sides:?}");
	}
}

#[test]
fn fc_2_a_loan_without_a_recorded_payment_is_reported() {
	let mut book = Book::household();
	book.budget.account_meta.insert(
		acct("LOAN"),
		AccountMeta {
			kind: Some(AccountKind::Liability),
			loan_payment: Some(cents(40000)),
			loan_payment_day: Some(10),
			lender: None,
			label: None,
			..Default::default()
		},
	);
	let result = flows(&book);
	assert!(result.flows.is_empty());
	assert_eq!(result.unforecast[0].loan, Some(acct("LOAN")));
}

#[test]
fn fc_3_worked_example_from_the_budgets_own_schedules() {
	let mut book = Book::household();
	book.opening("CHK", "2026-06-30", 531800);
	for month in [
		"2026-07", "2026-08", "2026-09", "2026-10", "2026-11", "2026-12",
	] {
		book.spend("Groceries", &format!("{month}-15"), -43000);
	}
	book.spend("Groceries", "2027-01-10", -20000);
	book.spend("Rent", "2027-01-01", -165000).bill("Rent");
	book.spend("Paycheck", "2027-01-01", 300000).bill("Pay");
	schedule(
		&mut book,
		"Rent",
		monthly_on("2026-06-01"),
		condition("amount", "is", json!(-165000)),
		Some("Rent"),
		"2027-02-01",
	);
	schedule(
		&mut book,
		"Pay",
		monthly_on("2026-06-01"),
		condition("amount", "is", json!(300000)),
		Some("Paycheck"),
		"2027-02-01",
	);
	let forecaster = Forecaster::new(&book.budget).unwrap();
	let through = Forecaster::horizon_end(date(TODAY)).unwrap();
	let known = forecaster.scheduled_flows(date(TODAY), through).unwrap();
	let projection = forecaster.project(date(TODAY), &known, None).unwrap();
	assert_eq!(projection.months[0].net_worth, cents(365800));
	assert_eq!(projection.months[1].net_worth, cents(457800));
	assert!(
		projection
			.baselines
			.iter()
			.all(|baseline| baseline.category != cat("Paycheck"))
	);
}

#[test]
fn fc_2_loan_escrow_repeats_from_the_last_payment() {
	let mut book = Book::household();
	book.opening("CHK", "2026-11-30", 500000);
	book.opening("LOAN", "2026-11-30", -1012000);
	book.row_with_id("pay", "CHK", "2026-12-10", -90270).split = SplitRole::Parent;
	book.transfer("CHK", "LOAN", "2026-12-10", -32000)
		.in_category("Loan principal")
		.child_of("pay");
	book.spend("Loan interest", "2026-12-10", -8270)
		.child_of("pay");
	book.spend("Electric", "2026-12-10", -50000).child_of("pay");
	book.set_rate("LOAN", 980);
	book.budget.account_meta.insert(
		acct("LOAN"),
		AccountMeta {
			kind: Some(AccountKind::Liability),
			loan_payment: Some(cents(100000)),
			loan_payment_day: Some(10),
			lender: None,
			label: None,
			..Default::default()
		},
	);
	let result = flows(&book);
	let february: Vec<_> = of(&result, "LOAN")
		.into_iter()
		.filter(|flow| flow.date == date("2027-02-10"))
		.map(|flow| (flow.amount.minor(), flow.category.clone()))
		.collect();
	assert_eq!(
		february,
		[
			(-8003, Some(cat("Loan interest"))),
			(-50000, Some(cat("Electric"))),
			(-41997, Some(cat("Loan principal"))),
		],
		"FC-2, DEBT-2.1a: interest, then escrow, then principal"
	);
}

#[test]
fn fc_2_a_metadata_loan_below_its_interest_warns() {
	let mut book = loan_book();
	book.budget
		.account_meta
		.get_mut(&acct("LOAN"))
		.unwrap()
		.loan_payment = Some(cents(5000));
	let result = flows(&book);
	assert_eq!(result.shortfalls.len(), 12);
	assert_eq!(result.shortfalls[0].date, date("2027-02-10"));
	assert_eq!(result.shortfalls[0].uncovered, cents(8003 - 5000));
}

#[test]
fn fc_2_a_mortgage_bill_is_split_not_one_transfer() {
	let mut book = Book::household();
	book.opening("CHK", "2026-12-31", 1_000_000);
	book.opening("LOAN", "2026-12-31", -30_019_900);
	book.row_with_id("jan", "CHK", "2027-01-01", -220000).split = SplitRole::Parent;
	book.transfer("CHK", "LOAN", "2027-01-01", -19900)
		.in_category("Loan principal")
		.child_of("jan");
	book.spend("Loan interest", "2027-01-01", -150100)
		.child_of("jan");
	book.spend("Electric", "2027-01-01", -50000).child_of("jan");
	book.set_rate("LOAN", 600);
	book.budget.account_meta.insert(
		acct("LOAN"),
		AccountMeta {
			kind: Some(AccountKind::Liability),
			loan_payment: None,
			loan_payment_day: None,
			lender: None,
			label: None,
			..Default::default()
		},
	);
	let rule = schedule(
		&mut book,
		"Mortgage",
		monthly_on("2026-12-01"),
		condition("amount", "is", json!(-220000)),
		None,
		"2027-02-01",
	)
	.rule
	.clone();
	let rule = book.budget.rules.get_mut(&rule).unwrap();
	let mut conditions: Value = serde_json::from_str(&rule.conditions_json).unwrap();
	conditions
		.as_array_mut()
		.unwrap()
		.push(condition("payee", "is", json!("payee-LOAN")));
	rule.conditions_json = conditions.to_string();

	let result = flows(&book);
	let february: Vec<_> = of(&result, "Mortgage")
		.into_iter()
		.filter(|flow| flow.date == date("2027-02-01"))
		.map(|flow| {
			(
				flow.amount.minor(),
				flow.kind.clone(),
				flow.category.clone(),
			)
		})
		.collect();
	let principal = FlowKind::Transfer {
		counterpart: acct("LOAN"),
	};
	assert_eq!(
		february,
		[
			(-150000, FlowKind::Expense, Some(cat("Loan interest"))),
			(-50000, FlowKind::Expense, Some(cat("Electric"))),
			(-20000, principal, Some(cat("Loan principal"))),
		],
		"FC-2, DEBT-2.1a: a bill paying a loan is interest, escrow, then principal"
	);
	let projection = Forecaster::new(&book.budget)
		.unwrap()
		.project(date(TODAY), &result, None)
		.unwrap();
	let feb = &projection.months[1];
	assert_eq!(feb.net_income, cents(-200000));
	assert_eq!(
		feb.net_worth.minor(),
		projection.months[0].net_worth.minor() - 200000
	);
	assert_eq!(feb.balances[&acct("LOAN")], cents(-29_980_000));
}

#[test]
fn fc_2_a_loan_bill_with_no_recorded_payment_is_the_loans_payment() {
	let mut book = Book::household();
	book.opening("LOAN", "2026-12-31", -1_000_000);
	let rule = schedule(
		&mut book,
		"Car loan",
		monthly_on("2026-12-10"),
		condition("amount", "is", json!(-40000)),
		None,
		"2027-02-10",
	)
	.rule
	.clone();
	let rule = book.budget.rules.get_mut(&rule).unwrap();
	let mut conditions: Value = serde_json::from_str(&rule.conditions_json).unwrap();
	conditions
		.as_array_mut()
		.unwrap()
		.push(condition("payee", "is", json!("payee-LOAN")));
	rule.conditions_json = conditions.to_string();
	let result = flows(&book);
	assert!(result.unforecast.is_empty(), "{:?}", result.unforecast);
	assert_eq!(moved(&result, "CHK", "2027-02-10"), -40000);
	assert_eq!(result.interest_assumed_zero, [acct("LOAN")]);
}

/// The last payment as the wizard writes it: each part's line recorded in
/// veritas_loan_payment_part (D76), or `None` for a line it didn't record.
fn mapped_last_payment(
	book: &mut Book,
	owed_before: i64,
	principal: i64,
	parts: &[(&str, i64, Option<veritas_domain::LoanPart>)],
	rate: Option<i64>,
) {
	let plain: Vec<(&str, i64)> = parts.iter().map(|(c, a, _)| (*c, *a)).collect();
	last_payment(book, owed_before, principal, &plain);
	book.budget.account_rates.clear();
	if let Some(bps) = rate {
		book.set_rate("LOAN", bps);
	}
	let mut lines: Vec<&veritas_domain::Transaction> = book
		.budget
		.transactions
		.values()
		.filter(|row| {
			matches!(&row.split, SplitRole::Child { parent } if parent.as_str() == "dec")
				&& row.transfer.is_none()
		})
		.collect();
	lines.sort_by(|a, b| {
		b.sort_order
			.total_cmp(&a.sort_order)
			.then_with(|| a.id.cmp(&b.id))
	});
	let rows: Vec<veritas_domain::LoanPaymentPart> = parts
		.iter()
		.map(|(category, amount, part)| (cat(category), -amount, part))
		.filter_map(|(category, amount, part)| {
			let line = lines.iter().find(|line| {
				line.category.as_ref() == Some(&category) && line.amount.minor() == amount
			})?;
			Some(veritas_domain::LoanPaymentPart {
				id: veritas_domain::LoanPaymentPartId::new(format!("part-{}", line.id)),
				payment: veritas_domain::TransactionId::new("dec"),
				line: line.id.clone(),
				part: (*part)?,
				loan: None,
				computed: None,
				tombstone: false,
			})
		})
		.collect();
	for row in rows {
		book.budget.loan_payment_parts.insert(row.id.clone(), row);
	}
}

fn last_payment(book: &mut Book, owed_before: i64, principal: i64, parts: &[(&str, i64)]) {
	book.opening("CHK", "2026-11-30", 2_000_000);
	book.opening("LOAN", "2026-11-30", -owed_before);
	let total: i64 = principal + parts.iter().map(|(_, amount)| amount).sum::<i64>();
	book.row_with_id("dec", "CHK", "2026-12-01", -total).split = SplitRole::Parent;
	book.transfer("CHK", "LOAN", "2026-12-01", -principal)
		.in_category("Loan principal")
		.child_of("dec");
	for (category, amount) in parts {
		book.spend(category, "2026-12-01", -amount).child_of("dec");
	}
	book.set_rate("LOAN", 600);
	book.budget.account_meta.insert(
		acct("LOAN"),
		AccountMeta {
			kind: Some(AccountKind::Liability),
			loan_payment: Some(cents(total)),
			loan_payment_day: Some(1),
			lender: None,
			label: None,
			..Default::default()
		},
	);
}

fn february(result: &ScheduledFlows) -> Vec<(i64, Option<veritas_domain::CategoryId>)> {
	of(result, "LOAN")
		.into_iter()
		.filter(|flow| flow.date == date("2027-02-01"))
		.map(|flow| (flow.amount.minor(), flow.category.clone()))
		.collect()
}

#[test]
fn fc_2_fl_4_a_tie_goes_to_the_category_that_sorts_first() {
	let mut book = Book::household();
	last_payment(
		&mut book,
		30_000_000,
		20000,
		&[("Electric", 140000), ("Loan interest", 160000)],
	);
	let result = flows(&book);
	assert_eq!(
		february(&result),
		[
			(-149900, Some(cat("Electric"))),
			(-160000, Some(cat("Loan interest"))),
			(-10100, Some(cat("Loan principal"))),
		],
		"FL-4: Electric sorts first, so it holds the interest; the rate sets the amount"
	);
}

#[test]
fn fc_2_fl_5_a_fee_in_the_interest_category_is_not_repeated() {
	let mut book = Book::household();
	last_payment(
		&mut book,
		30_020_000,
		20000,
		&[
			("Loan interest", 150100),
			("Loan interest", 3500),
			("Electric", 50000),
		],
	);
	let result = flows(&book);
	let february = february(&result);
	assert_eq!(
		february[1],
		(-50000, Some(cat("Electric"))),
		"FL-5: escrow is 50000"
	);
	assert_eq!(
		result
			.not_repeated
			.iter()
			.map(|part| (part.category.clone(), part.amount.minor()))
			.collect::<Vec<_>>(),
		[(Some(cat("Loan interest")), 3500)]
	);
}

#[test]
fn fc_2_a_schedule_overrides_the_loan_metadata() {
	let mut book = Book::household();
	last_payment(&mut book, 30_000_000, 20000, &[("Loan interest", 150000)]);
	let rule = schedule(
		&mut book,
		"Mortgage",
		monthly_on("2026-12-15"),
		condition("amount", "is", json!(-200000)),
		None,
		"2027-01-15",
	)
	.rule
	.clone();
	let rule = book.budget.rules.get_mut(&rule).unwrap();
	let mut conditions: Value = serde_json::from_str(&rule.conditions_json).unwrap();
	conditions
		.as_array_mut()
		.unwrap()
		.push(condition("payee", "is", json!("payee-LOAN")));
	rule.conditions_json = conditions.to_string();
	let result = flows(&book);
	assert!(
		of(&result, "LOAN").is_empty(),
		"no metadata flows for a scheduled loan"
	);
	let dates: Vec<_> = of(&result, "Mortgage")
		.iter()
		.map(|flow| flow.date.day())
		.collect();
	assert!(dates.iter().all(|day| *day == 15));
}

#[test]
fn fc_2_fl_5b_interest_and_escrow_can_share_a_category() {
	let mut book = Book::household();
	book.category("Mortgage", "Debt");
	last_payment(
		&mut book,
		30_020_000,
		20000,
		&[("Mortgage", 150100), ("Mortgage", 50000)],
	);
	let result = flows(&book);
	assert_eq!(
		february(&result)[1],
		(-50000, Some(cat("Mortgage"))),
		"FL-5b: escrow is repeated"
	);
	assert!(result.not_repeated.is_empty());
	assert_eq!(
		result.escrow_sources[0].text(&book.budget),
		"Escrow taken from Mortgage $500.00, the same envelope as the interest"
	);
}

#[test]
fn fc_2_fl_5c_a_lone_fee_is_taken_as_escrow_and_shown() {
	let mut book = Book::household();
	last_payment(
		&mut book,
		30_020_000,
		20000,
		&[("Loan interest", 150100), ("Loan interest", 3500)],
	);
	let result = flows(&book);
	assert_eq!(
		february(&result)[1],
		(-3500, Some(cat("Loan interest"))),
		"FL-5c"
	);
	assert_eq!(
		result.escrow_sources[0].text(&book.budget),
		"Escrow taken from Loan interest $35.00, the same envelope as the interest"
	);
	assert_eq!(
		result.estimated_splits,
		[acct("LOAN")],
		"FL-5c is made in Actual, with no mapping: {ESTIMATED_SPLIT}"
	);
	assert!(
		of(&result, "LOAN")
			.iter()
			.all(|flow| flow.certainty == Certainty::Estimate),
		"an unmapped split is estimated, not known"
	);
}

#[test]
fn fc_2_fl_5d_a_mapped_fee_is_never_taken_as_escrow() {
	// FC-2 case 1, FL-5d: written by the wizard, interest 150100 and a late
	// fee 3500 in the same category, no escrow line, both recorded.
	use veritas_domain::LoanPart::{Fees, Interest};
	let mut book = Book::household();
	mapped_last_payment(
		&mut book,
		30_020_000,
		20000,
		&[
			("Loan interest", 150100, Some(Interest)),
			("Loan interest", 3500, Some(Fees)),
		],
		Some(600),
	);
	let result = flows(&book);
	let february = february(&result);
	assert!(
		february.iter().all(|(amount, _)| *amount != -3500),
		"escrow is 0, so the fee is never repeated: {february:?}"
	);
	assert_eq!(
		february.len(),
		2,
		"interest and principal only: {february:?}"
	);
	assert_eq!(
		result
			.not_repeated
			.iter()
			.map(|part| (part.category.clone(), part.amount.minor()))
			.collect::<Vec<_>>(),
		[(Some(cat("Loan interest")), 3500)],
		"listed as Not repeated: Loan interest 3500"
	);
	assert!(result.escrow_sources.is_empty() && result.estimated_splits.is_empty());
	assert!(
		of(&result, "LOAN")
			.iter()
			.all(|flow| flow.certainty == Certainty::Exact),
		"a mapped split is known"
	);
}

#[test]
fn fc_2_fl_5e_a_mapped_payment_with_no_rate_is_forecast() {
	// FC-2 case 1, FL-5e: interest 150100 and escrow 50000 recorded, no
	// rate. The interest line is identified, so the loan isn't "not
	// forecast", and its amount is the interest.
	use veritas_domain::LoanPart::{Escrow, Interest};
	let mut book = Book::household();
	mapped_last_payment(
		&mut book,
		30_020_000,
		20000,
		&[
			("Loan interest", 150100, Some(Interest)),
			("Electric", 50000, Some(Escrow)),
		],
		None,
	);
	let result = flows(&book);
	assert!(result.unforecast.is_empty(), "{:?}", result.unforecast);
	let february = february(&result);
	assert_eq!(
		&february[..2],
		[
			(-150100, Some(cat("Loan interest"))),
			(-50000, Some(cat("Electric"))),
		]
	);
}

#[test]
fn fc_2_a_principal_only_payment_is_known_and_flags_zero_interest() {
	// FC-2: a last payment with no expense lines needs no mapping. Its split
	// is known, escrow is 0, and with no rate interest is taken as 0 and
	// flagged, so the screen shows NO_INTEREST_LINE.
	let mut book = Book::household();
	mapped_last_payment(&mut book, 30_000_000, 20000, &[], None);
	let result = flows(&book);
	assert!(result.unforecast.is_empty(), "{:?}", result.unforecast);
	assert!(result.estimated_splits.is_empty());
	assert_eq!(
		result.interest_assumed_zero,
		[acct("LOAN")],
		"{NO_INTEREST_LINE}"
	);
	let february = february(&result);
	assert_eq!(february, [(-20000, Some(cat("Loan principal")))]);
	assert!(
		of(&result, "LOAN")
			.iter()
			.all(|flow| flow.certainty == Certainty::Exact)
	);

	let mut with_rate = Book::household();
	mapped_last_payment(&mut with_rate, 30_000_000, 20000, &[], Some(600));
	assert!(
		flows(&with_rate).interest_assumed_zero.is_empty(),
		"with a rate, interest comes from the rate"
	);
}

/// A payment to the loan as the wizard writes it, with each line's part recorded.
fn recorded(book: &mut Book, account: &str, on: &str, principal: i64, parts: &[(&str, i64)]) {
	let id = format!("paid-{on}");
	let total = principal + parts.iter().map(|(_, amount)| amount).sum::<i64>();
	book.row_with_id(&id, account, on, -total).split = SplitRole::Parent;
	if principal > 0 {
		book.transfer(account, "LOAN", on, -principal)
			.in_category("Loan principal")
			.child_of(&id);
	}
	for (category, amount) in parts {
		let line = book.row(account, on, -amount);
		line.category = Some(cat(category));
		let line = line.child_of(&id).id.clone();
		let part = veritas_domain::LoanPaymentPart {
			id: veritas_domain::LoanPaymentPartId::new(format!("part-{line}")),
			payment: veritas_domain::TransactionId::new(id.clone()),
			line,
			part: match *category {
				"Loan interest" => veritas_domain::LoanPart::Interest,
				_ => veritas_domain::LoanPart::Escrow,
			},
			loan: Some(acct("LOAN")),
			computed: None,
			tombstone: false,
		};
		book.budget.loan_payment_parts.insert(part.id.clone(), part);
	}
}

/// 30000000 at 4.625%, with 204000 due on the 1st, paid from A in January and
/// with no principal from B in February.
fn paid_from_two_accounts() -> Book {
	let mut book = mortgage_due(204_000);
	let lines = [("Loan interest", 115_625), ("Electric", 45_000)];
	recorded(&mut book, "A", "2027-01-01", 43_375, &lines);
	recorded(&mut book, "B", "2027-02-01", 0, &lines);
	book
}

fn mortgage_due(payment: i64) -> Book {
	let mut book = Book::household();
	book.account("A", false)
		.account("B", false)
		.account("C", false);
	for account in ["A", "B", "C"] {
		book.opening(account, "2026-11-30", 2_000_000);
	}
	book.opening("LOAN", "2026-11-30", -30_000_000);
	book.set_rate("LOAN", 0);
	for rate in book.budget.account_rates.values_mut() {
		rate.rate_e8 = 4_625_000;
	}
	book.budget.account_meta.insert(
		acct("LOAN"),
		AccountMeta {
			kind: Some(AccountKind::Liability),
			loan_payment: Some(cents(payment)),
			loan_payment_day: Some(1),
			..Default::default()
		},
	);
	book
}

type Paid = (String, i64, Option<veritas_domain::CategoryId>);

fn march(book: &Book) -> Vec<Paid> {
	let today = date("2027-02-10");
	let through = Forecaster::horizon_end(today).unwrap();
	let forecaster = Forecaster::new(&book.budget).unwrap();
	let result = forecaster.scheduled_flows(today, through).unwrap();
	assert!(result.unforecast.is_empty(), "{:?}", result.unforecast);
	of(&result, "LOAN")
		.into_iter()
		.filter(|flow| flow.date == date("2027-03-01"))
		.map(|flow| {
			let from = flow.account.to_string();
			(from, flow.amount.minor(), flow.category.clone())
		})
		.collect()
}

fn from(account: &str, amounts: [i64; 3]) -> Vec<Paid> {
	["Loan interest", "Electric", "Loan principal"]
		.into_iter()
		.zip(amounts)
		.map(|(category, amount)| (account.to_owned(), -amount, Some(cat(category))))
		.collect()
}

#[test]
fn fc_2_a_payment_with_no_principal_sets_the_account_the_loan_is_paid_from() {
	let as_paid = [115_458, 45_000, 43_542];
	let mut book = paid_from_two_accounts();
	assert_eq!(march(&book), from("B", as_paid));

	recorded(
		&mut book,
		"C",
		"2027-02-20",
		0,
		&[("Loan interest", 115_458)],
	);
	assert_eq!(
		march(&book),
		from("B", as_paid),
		"one entered ahead isn't the latest"
	);

	let mut book = paid_from_two_accounts();
	recorded(&mut book, "C", "2027-02-05", 20_000, &[]);
	assert_eq!(
		march(&book),
		from("B", [115_381, 45_000, 43_619]),
		"extra principal changes neither"
	);
}

/// One payment from B on Feb 1 to a car loan and to LOAN, which has no rate.
/// `fee` is a line no part names.
fn one_payment_to_two_loans(principal: i64, fee: Option<i64>) -> Book {
	use veritas_domain::{LoanPart, LoanPaymentPart, LoanPaymentPartId, TransactionId};
	let mut book = mortgage_due(principal + 100_000);
	book.budget.account_rates.clear();
	book.account("CAR", true)
		.category("Car interest", "Bills")
		.category("Car escrow", "Bills");
	book.opening("CAR", "2026-11-30", -900_000);
	let car = AccountMeta {
		kind: Some(AccountKind::Liability),
		loan_payment: Some(cents(57_000)),
		loan_payment_day: Some(1),
		..Default::default()
	};
	book.budget.account_meta.insert(acct("CAR"), car);
	let total = 157_000 + principal + fee.unwrap_or(0);
	book.row_with_id("both", "B", "2027-02-01", -total).split = SplitRole::Parent;
	if principal > 0 {
		book.transfer("B", "LOAN", "2027-02-01", -principal)
			.in_category("Loan principal")
			.child_of("both");
	}
	for (category, amount, part) in [
		("Car interest", 12_000, Some((LoanPart::Interest, "CAR"))),
		("Car escrow", 45_000, Some((LoanPart::Escrow, "CAR"))),
		("Loan interest", 100_000, Some((LoanPart::Interest, "LOAN"))),
		("Electric", fee.unwrap_or(0), None),
	] {
		if amount == 0 {
			continue;
		}
		let line = book.row("B", "2027-02-01", -amount);
		line.category = Some(cat(category));
		let line = line.child_of("both").id.clone();
		let Some((part, loan)) = part else {
			continue;
		};
		let id = LoanPaymentPartId::new(format!("part-{line}"));
		let part = LoanPaymentPart {
			id: id.clone(),
			payment: TransactionId::new("both"),
			line,
			part,
			loan: Some(acct(loan)),
			computed: None,
			tombstone: false,
		};
		book.budget.loan_payment_parts.insert(id, part);
	}
	book
}

#[test]
fn fc_2_one_payment_to_two_loans_gives_each_its_own_lines() {
	let interest = ("B".to_owned(), -100_000, Some(cat("Loan interest")));
	let principal = ("B".to_owned(), -20_000, Some(cat("Loan principal")));
	assert_eq!(
		march(&one_payment_to_two_loans(0, None)),
		std::slice::from_ref(&interest)
	);
	assert_eq!(
		march(&one_payment_to_two_loans(20_000, None)),
		[interest, principal]
	);

	let book = one_payment_to_two_loans(20_000, Some(1_500));
	let today = date("2027-02-10");
	let through = Forecaster::horizon_end(today).unwrap();
	let forecaster = Forecaster::new(&book.budget).unwrap();
	let result = forecaster.scheduled_flows(today, through).unwrap();
	let not_repeated = result.not_repeated.iter();
	let not_repeated: Vec<_> = not_repeated
		.map(|row| (row.loan.as_str(), row.amount.minor()))
		.collect();
	assert_eq!(not_repeated, [("CAR", 1_500)], "a fee is listed once");
}

#[test]
fn fc_2_the_principals_envelope_comes_from_the_latest_regular_payment_that_has_any() {
	let mut book = paid_from_two_accounts();
	book.category("Extra", "Debt")
		.kind("Extra", CategoryKind::DebtPrincipal);
	book.transfer("C", "LOAN", "2027-02-05", -20_000)
		.in_category("Extra");
	assert_eq!(march(&book), from("B", [115_381, 45_000, 43_619]));

	let january = veritas_domain::TransactionId::new("paid-2027-01-01");
	for row in book.budget.transactions.values_mut() {
		let child = matches!(&row.split, SplitRole::Child { parent } if *parent == january);
		if child || row.id == january {
			row.tombstone = true;
		}
	}
	let envelopes: Vec<_> = march(&book)
		.into_iter()
		.map(|(from, _, envelope)| (from, envelope))
		.collect();
	assert_eq!(
		envelopes.last().unwrap(),
		&("B".to_owned(), Some(cat("Extra"))),
		"no regular payment has any, so the latest principal does"
	);
}

#[test]
fn fc_2_a_loan_only_ever_paid_interest_is_forecast_from_those_payments() {
	let paid = |payment: i64| {
		let mut book = mortgage_due(payment);
		for on in ["2027-01-01", "2027-02-01"] {
			recorded(&mut book, "B", on, 0, &[("Loan interest", 115_625)]);
		}
		march(&book)
	};
	let interest = || ("B".to_owned(), -115_625, Some(cat("Loan interest")));
	assert_eq!(paid(115_625), [interest()]);
	assert_eq!(
		paid(204_000),
		[interest(), ("B".to_owned(), -88_375, None)],
		"no payment says which envelope principal comes from"
	);
}

#[test]
fn fc_2_escrow_repeats_from_a_full_payment_that_reached_no_principal() {
	let mut book = mortgage_due(160_000);
	book.budget.account_rates.clear();
	let lines = |interest, escrow| [("Loan interest", interest), ("Electric", escrow)];
	recorded(
		&mut book,
		"A",
		"2027-01-01",
		15_000,
		&lines(100_000, 45_000),
	);
	recorded(&mut book, "A", "2027-02-01", 0, &lines(112_000, 48_000));
	assert_eq!(march(&book), from("A", [112_000, 48_000, 0])[..2]);

	recorded(&mut book, "A", "2027-02-05", 0, &lines(0, 5_000)[1..]);
	assert_eq!(
		march(&book),
		from("A", [112_000, 43_000, 0])[..2],
		"part of a payment never sets the escrow, and comes off the one it is for"
	);
}

#[test]
fn fc_2_a_mapped_payment_with_no_interest_line_and_no_rate_is_flagged() {
	use veritas_domain::LoanPart::Escrow;
	let mut book = Book::household();
	mapped_last_payment(
		&mut book,
		30_020_000,
		20000,
		&[("Electric", 50000, Some(Escrow))],
		None,
	);
	let result = flows(&book);
	assert_eq!(result.interest_assumed_zero, [acct("LOAN")]);
	assert_eq!(
		NO_INTEREST_LINE,
		"No interest recorded on its last payment, so its interest counts as 0"
	);
}

/// LOAN paid 35000 a month from checking, and what says its next payments.
fn paid_from(envelope: Option<&str>, stored: Option<(i64, u8)>) -> Book {
	let mut book = Book::household();
	book.category("Car Loan", "Bills");
	book.opening("CHK", "2026-09-30", 405_000);
	book.opening("LOAN", "2026-09-30", -1_105_000);
	book.set_rate("LOAN", 600);
	for on in ["2026-10-15", "2026-11-15", "2026-12-15"] {
		let paid = book.transfer("CHK", "LOAN", on, -35_000);
		paid.category = envelope.map(cat);
	}
	let meta = AccountMeta {
		kind: Some(AccountKind::Liability),
		loan_payment: stored.map(|(payment, _)| cents(payment)),
		loan_payment_day: stored.map(|(_, day)| day),
		..Default::default()
	};
	book.budget.account_meta.insert(acct("LOAN"), meta);
	book
}

fn at_year_end(book: &Book) -> ScheduledFlows {
	let forecaster = Forecaster::new(&book.budget).unwrap();
	let flows = forecaster.scheduled_flows(date("2026-12-30"), date("2027-03-31"));
	flows.unwrap()
}

fn left_out(book: &Book) -> Vec<(String, String)> {
	let missed = at_year_end(book).unforecast.into_iter();
	missed
		.map(|one| {
			let schedule = one.schedule.map(|id| id.to_string());
			let name = schedule.or(one.loan.map(|id| id.to_string()));
			(name.unwrap(), one.reason)
		})
		.collect()
}

/// Fred's example for FC-2, A payment into a loan.
#[test]
fn fc_2_a_payment_into_a_loan_counts_whatever_its_envelope() {
	for envelope in [Some("Car Loan"), Some("Loan principal"), None] {
		let book = paid_from(envelope, Some((35_000, 15)));
		let flows = at_year_end(&book);
		assert!(flows.unforecast.is_empty(), "{:?}", flows.unforecast);
		let projection = Forecaster::new(&book.budget)
			.unwrap()
			.project(date("2026-12-30"), &flows, None)
			.unwrap();
		let march = &projection.months[3];
		assert_eq!(march.month, ym("2027-03"));
		assert_eq!(march.balances[&acct("CHK")], cents(195_000), "{envelope:?}");
		assert_eq!(march.balances[&acct("LOAN")], cents(-909_549));
		assert_eq!(march.net_worth, cents(-714_549));
		assert_eq!(projection.asset_purchases, 0, "paying a loan buys nothing");
	}
}

#[test]
fn fc_2_a_payment_into_a_loan_comes_from_a_budget_account() {
	let mut book = paid_from(None, Some((35_000, 15)));
	book.budget
		.transactions
		.retain(|_, row| row.transfer.is_none());
	book.transfer("SAV", "LOAN", "2026-12-15", -35_000);
	let reason = "no payment to this loan from a budget account is recorded yet, so we can't tell how its payments split.";
	assert_eq!(left_out(&book), [("LOAN".to_owned(), reason.to_owned())]);
}

/// Money a loan's split also moves to savings makes it no payment to two loans.
#[test]
fn fc_2_a_split_that_also_saves_keeps_its_interest_with_the_loan() {
	let with_savings = |saves: bool| {
		let mut book = paid_from(Some("Car Loan"), Some((35_000, 15)));
		book.budget.account_rates.clear();
		book.account("A", true);
		let total = if saves { -45_000 } else { -35_000 };
		book.row_with_id("last", "CHK", "2026-12-20", total).split = SplitRole::Parent;
		book.transfer("CHK", "LOAN", "2026-12-20", -29_000)
			.in_category("Car Loan")
			.child_of("last");
		book.spend("Loan interest", "2026-12-20", -6_000)
			.child_of("last");
		if saves {
			book.transfer("CHK", "A", "2026-12-20", -10_000)
				.in_category("Fun")
				.child_of("last");
		}
		at_year_end(&book).flows
	};
	let flows = with_savings(true);
	let interest = |flow: &&veritas_forecast::KnownFlow| flow.kind == FlowKind::Expense;
	assert_eq!(flows.iter().find(interest).unwrap().amount, cents(-6_000));
	assert_eq!(flows, with_savings(false));
}

#[test]
fn fc_2_a_loan_paid_by_hand_is_listed_until_something_says_what_comes_next() {
	let listed = |change: &dyn Fn(&mut Book)| {
		let mut book = paid_from(Some("Car Loan"), None);
		change(&mut book);
		left_out(&book)
	};
	let reason = "no repeating bill pays it. If a bill pays its lender, open that bill and set Pay to this loan. If not, add a payment amount and day in Loan Details.";
	let by_hand = [("LOAN".to_owned(), reason.to_owned())];
	assert_eq!(listed(&|_| ()), by_hand);
	assert_eq!(
		listed(&|book| {
			book.budget.account_meta.clear();
		}),
		by_hand,
		"a negative balance is a loan too"
	);
	assert_eq!(
		listed(&|book| {
			let meta = book.budget.account_meta.get_mut(&acct("LOAN"));
			meta.unwrap().loan_payment = Some(cents(35_000));
		}),
		by_hand,
		"an amount with no day"
	);
	let monthly = |book: &mut Book, sides, amount| {
		let when = (monthly_on("2026-10-15"), "2027-01-15");
		move_schedule(book, sides, when, amount).completed = false;
	};
	assert_eq!(
		listed(&|book| {
			monthly(book, ("CHK", "LOAN"), -35_000);
			let id = ScheduleId::new("Payment");
			book.budget.schedules.get_mut(&id).unwrap().completed = true;
		}),
		by_hand,
		"an ended bill"
	);
	let once = |book: &mut Book| {
		let once = (json!("2027-01-15"), "2027-01-15");
		move_schedule(book, ("CHK", "LOAN"), once, -35_000);
	};
	assert_eq!(listed(&once), by_hand, "one payment says nothing after it");

	assert!(listed(&|book| monthly(book, ("CHK", "LOAN"), -35_000)).is_empty());
	assert!(listed(&|book| monthly(book, ("LOAN", "CHK"), 35_000)).is_empty());
	let closed = |book: &mut Book| {
		let loan = book.budget.accounts.get_mut(&acct("LOAN"));
		loan.unwrap().closed = true;
	};
	assert!(listed(&closed).is_empty());
	let card = |book: &mut Book| {
		let meta = book.budget.account_meta.get_mut(&acct("LOAN")).unwrap();
		meta.label = Some(AccountLabel::CreditCard.code().to_owned());
	};
	assert!(listed(&card).is_empty(), "a card has no Loan Details");
	let paid_off = |book: &mut Book| {
		book.transfer("CHK", "LOAN", "2026-12-20", -1_000_000);
	};
	assert!(listed(&paid_off).is_empty());
	let long_ago = |book: &mut Book| {
		let rows = book.budget.transactions.values_mut();
		rows.filter(|row| row.transfer.is_some())
			.for_each(|row| row.date = date("2026-05-31"));
	};
	assert!(listed(&long_ago).is_empty());
	let draws = |book: &mut Book| {
		book.budget
			.transactions
			.retain(|_, row| row.transfer.is_none());
		book.transfer("CHK", "LOAN", "2026-12-15", 35_000);
	};
	assert!(listed(&draws).is_empty(), "money borrowed is no payment");
}

/// Its own lines change nothing about which loan it pays.
#[test]
fn fc_2_a_split_schedule_on_the_loans_side_replaces_the_stored_payment() {
	let mut book = loan_book();
	on_the_loan(&mut book, 40000);
	let rule = book.budget.rules.get_mut(&RuleId::new("rule-Payment"));
	rule.unwrap().actions_json = json!([
		{"op": "set-split-amount", "value": 30000, "options": {"splitIndex": 1, "method": "fixed-amount"}},
		{"op": "set-split-amount", "value": null, "options": {"splitIndex": 2, "method": "remainder"}},
	])
	.to_string();
	let result = flows(&book);
	assert!(result.unforecast.is_empty(), "{:?}", result.unforecast);
	for on in ["2027-02-10", "2027-03-10", "2028-01-10"] {
		assert_eq!(moved(&result, "CHK", on), -40000, "{on}");
		assert_eq!(moved(&result, "LOAN", on), 40000, "{on}");
	}
}

/// Fred's example for FC-2: a loan with a bill, before its first payment.
fn never_paid(rate: Option<i64>) -> Book {
	let mut book = paid_from(None, None);
	let rows = &mut book.budget.transactions;
	rows.retain(|_, row| row.transfer.is_none());
	book.budget.account_rates.clear();
	if let Some(bps) = rate {
		book.set_rate("LOAN", bps);
	}
	label(&mut book, Some(AccountLabel::AutoLoan));
	let when = (monthly_on("2027-01-01"), "2027-01-01");
	move_schedule(&mut book, ("CHK", "LOAN"), when, -35_000);
	book
}

fn label(book: &mut Book, label: Option<AccountLabel>) {
	let meta = book.budget.account_meta.get_mut(&acct("LOAN")).unwrap();
	meta.label = label.map(|label| label.code().to_owned());
}

#[test]
fn fc_2_a_loan_never_paid_is_forecast_from_its_bill() {
	for (rate, owed, worth, months) in [
		(
			Some(600),
			-1_016_133,
			-716_133,
			[(5525, 29475), (5378, 29622), (5230, 29770)],
		),
		(None, -1_000_000, -700_000, [(0, 35_000); 3]),
	] {
		let book = never_paid(rate);
		let flows = at_year_end(&book);
		assert!(flows.unforecast.is_empty(), "{:?}", flows.unforecast);
		assert_eq!(flows.loans, [acct("LOAN")]);
		assert_eq!(flows.never_paid, [acct("LOAN")]);
		assert_eq!(flows.interest_assumed_zero.is_empty(), rate.is_some());
		assert!(flows.no_escrow_known.is_empty(), "a car loan has none");
		for flow in &flows.flows {
			assert_eq!(flow.certainty, Certainty::Estimate);
			assert_eq!(flow.category, None, "nothing says which envelope");
		}
		for (on, (interest, principal)) in ["2027-01-01", "2027-02-01", "2027-03-01"]
			.into_iter()
			.zip(months)
		{
			let on_day = flows.flows.iter().filter(|flow| flow.date == date(on));
			let spent: i64 = on_day
				.filter(|flow| flow.kind == FlowKind::Expense)
				.map(|flow| -flow.amount.minor())
				.sum();
			assert_eq!(
				(spent, moved(&flows, "LOAN", on)),
				(interest, principal),
				"{on}"
			);
		}
		let projection = Forecaster::new(&book.budget)
			.unwrap()
			.project(date("2026-12-30"), &flows, None)
			.unwrap();
		let march = &projection.months[3];
		assert_eq!(march.balances[&acct("CHK")], cents(300_000));
		assert_eq!(march.balances[&acct("LOAN")], cents(owed));
		assert_eq!(march.net_worth, cents(worth));
	}
}

#[test]
fn fc_2_a_mortgage_never_paid_says_no_escrow_is_counted() {
	let mut book = never_paid(Some(600));
	for kind in [Some(AccountLabel::Mortgage), None] {
		label(&mut book, kind);
		assert_eq!(at_year_end(&book).no_escrow_known, [acct("LOAN")]);
	}

	book.transfer("CHK", "LOAN", "2026-12-15", -35_000);
	let paid = at_year_end(&book);
	assert!(
		paid.no_escrow_known.is_empty(),
		"a payment says what it holds"
	);
}

#[test]
fn fc_2_a_one_time_bill_is_forecast_for_a_loan_never_paid() {
	let mut book = never_paid(Some(600));
	let once = (json!("2027-01-01"), "2027-01-01");
	move_schedule(&mut book, ("CHK", "LOAN"), once, -35_000);
	let flows = at_year_end(&book);
	assert_eq!(moved(&flows, "CHK", "2027-01-01"), -35_000);
	assert_eq!(moved(&flows, "LOAN", "2027-01-01"), 29_475);
	assert_eq!(flows.flows.len(), 2);
}

/// 1105000 owed at 600 bps after a last payment nothing mapped, whose one
/// expense line is interest, and a bill for each of `bills`: its account, the
/// day it starts on, and its amount.
fn unmapped(owed: i64, bills: &[(&str, &str, i64)]) -> Book {
	let mut book = Book::household();
	book.account("A", false);
	last_payment(
		&mut book,
		owed + 29_475,
		29_475,
		&[("Loan interest", 5_525)],
	);
	let meta = book.budget.account_meta.get_mut(&acct("LOAN")).unwrap();
	(meta.loan_payment, meta.loan_payment_day) = (None, None);
	for (at, (account, on, amount)) in bills.iter().enumerate() {
		let when = (monthly_on(on), *on);
		named_move(
			&mut book,
			&format!("Bill {at}"),
			(account, "LOAN"),
			when,
			-amount,
		);
	}
	book
}

/// Each date's interest, principal, and what is owed after it.
fn paid_down(flows: &ScheduledFlows, mut owed: i64) -> Vec<(String, i64, i64, i64)> {
	let dates: std::collections::BTreeSet<_> = flows.flows.iter().map(|flow| flow.date).collect();
	dates
		.into_iter()
		.map(|on| {
			let on_day = flows.flows.iter().filter(|flow| flow.date == on);
			let (spent, principal): (Vec<_>, Vec<_>) =
				on_day.partition(|flow| flow.kind == FlowKind::Expense);
			let sum = |flows: Vec<&veritas_forecast::KnownFlow>| -> i64 {
				flows.iter().map(|flow| -flow.amount.minor()).sum()
			};
			let principal = sum(principal);
			owed -= principal;
			(on.to_string(), sum(spent), principal, owed)
		})
		.collect()
}

#[test]
fn fc_2_two_bills_on_one_loan_share_its_interest_and_its_payoff() {
	let owed = 1_105_000;
	let book = unmapped(
		owed,
		&[("CHK", "2027-01-15", 5_000), ("CHK", "2027-01-01", 35_000)],
	);
	let flows = at_year_end(&book);
	let expected = [
		("2027-01-01", 5525, 29_475, 1_075_525),
		("2027-01-15", 0, 5_000, 1_070_525),
		("2027-02-01", 5353, 29_647, 1_040_878),
		("2027-02-15", 0, 5_000, 1_035_878),
		("2027-03-01", 5179, 29_821, 1_006_057),
		("2027-03-15", 0, 5_000, 1_001_057),
	];
	let expected =
		expected.map(|(on, interest, principal, owed)| (on.to_owned(), interest, principal, owed));
	assert_eq!(paid_down(&flows, owed), expected, "Fred's example");
	assert_eq!(flows.loans, [acct("LOAN")], "listed once");
	assert_eq!(flows.estimated_splits, [acct("LOAN")]);
	let bill = |on: &str| {
		let mut on_day = flows.flows.iter().filter(|flow| flow.date == date(on));
		on_day.next().unwrap().schedule.clone().unwrap()
	};
	assert_eq!(bill("2027-01-15"), ScheduleId::new("Bill 0"));
	assert_eq!(bill("2027-02-01"), ScheduleId::new("Bill 1"));
}

#[test]
fn fc_2_bills_that_tie_share_a_months_interest_and_stop_at_the_payoff() {
	let bills = [("CHK", "2027-01-01", 35_000), ("A", "2027-01-01", 35_000)];
	let flows = at_year_end(&unmapped(100_000, &bills));
	let interest = |on: &str| -> Vec<i64> {
		let on_day = flows.flows.iter().filter(|flow| flow.date == date(on));
		let spent = on_day.filter(|flow| flow.kind == FlowKind::Expense);
		spent.map(|flow| -flow.amount.minor()).collect()
	};
	assert_eq!(interest("2027-01-01"), [250, 250]);
	let paid: i64 = flows
		.flows
		.iter()
		.map(|flow| match flow.kind {
			FlowKind::Transfer { .. } => -flow.amount.minor(),
			_ => 0,
		})
		.sum();
	assert_eq!(paid, 100_000, "never past the payoff");
	assert!(flows.flows.iter().any(|flow| flow.account == acct("A")));
}

/// loans.md LN-3: escrow is what this bill last paid.
#[test]
fn fc_2_each_bill_on_a_loan_repeats_its_own_escrow() {
	let mut book = Book::household();
	book.account("A", false);
	let parts = [("Loan interest", 5_525), ("Electric", 4_000)];
	last_payment(&mut book, 1_200_000, 30_475, &parts);
	let meta = book.budget.account_meta.get_mut(&acct("LOAN")).unwrap();
	(meta.loan_payment, meta.loan_payment_day) = (None, None);
	book.row_with_id("nov", "A", "2026-11-01", -80_000).split = SplitRole::Parent;
	book.transfer("A", "LOAN", "2026-11-01", -65_475)
		.in_category("Loan principal")
		.child_of("nov");
	for (category, amount) in [("Loan interest", 5_525), ("Groceries", 9_000)] {
		let line = book.spend(category, "2026-11-01", -amount);
		line.account = acct("A");
		line.child_of("nov");
	}
	let mut every_other = monthly_on("2027-01-01");
	every_other["interval"] = json!(2);
	for (name, account, when, amount) in [
		("Small", "CHK", monthly_on("2027-01-01"), -40_000),
		("Big", "A", every_other, -80_000),
	] {
		named_move(
			&mut book,
			name,
			(account, "LOAN"),
			(when, "2027-01-01"),
			amount,
		);
	}
	let flows = at_year_end(&book);
	let escrow = |account: &str, on: &str| -> Vec<(i64, String)> {
		let on_day = flows.flows.iter().filter(|flow| flow.date == date(on));
		on_day
			.filter(|flow| flow.account == acct(account) && flow.kind == FlowKind::Expense)
			.filter(|flow| flow.category != Some(cat("Loan interest")))
			.map(|flow| {
				let category = flow.category.as_ref().unwrap();
				(-flow.amount.minor(), category.to_string())
			})
			.collect()
	};
	let (small, big) = (
		(4_000, "Electric".to_owned()),
		(9_000, "Groceries".to_owned()),
	);
	assert_eq!(escrow("CHK", "2027-01-01"), std::slice::from_ref(&small));
	assert_eq!(escrow("A", "2027-01-01"), std::slice::from_ref(&big));
	assert_eq!(escrows_named(&flows), [big.clone(), small.clone()]);
	assert_eq!(escrow("CHK", "2027-02-01"), [small]);
	assert!(escrow("A", "2027-02-01").is_empty());
}

fn escrows_named(flows: &ScheduledFlows) -> Vec<(i64, String)> {
	let sources = flows.escrow_sources.iter();
	sources
		.map(|of| (of.amount.minor(), of.category.as_ref().unwrap().to_string()))
		.collect()
}

#[test]
fn fc_2_a_bill_whose_loan_is_paid_off_first_names_no_escrow() {
	let mut book = Book::household();
	book.account("A", false);
	let parts = [("Loan interest", 500), ("Electric", 5_000)];
	last_payment(&mut book, 141_800, 34_500, &parts);
	let meta = book.budget.account_meta.get_mut(&acct("LOAN")).unwrap();
	(meta.loan_payment, meta.loan_payment_day) = (None, None);
	book.row_with_id("nov", "A", "2026-11-28", -80_000).split = SplitRole::Parent;
	book.transfer("A", "LOAN", "2026-11-28", -77_300)
		.in_category("Loan principal")
		.child_of("nov");
	for (category, amount) in [("Loan interest", 700), ("Groceries", 2_000)] {
		let line = book.spend(category, "2026-11-28", -amount);
		line.account = acct("A");
		line.child_of("nov");
	}
	let mut every_other = monthly_on("2027-01-28");
	every_other["interval"] = json!(2);
	let monthly = (monthly_on("2027-01-01"), "2027-01-01");
	named_move(&mut book, "First", ("CHK", "LOAN"), monthly, -40_000);
	let later = (every_other, "2027-01-28");
	named_move(&mut book, "Later", ("A", "LOAN"), later, -80_000);
	let flows = at_year_end(&book);
	assert!(
		!flows.flows.is_empty()
			&& flows
				.flows
				.iter()
				.all(|flow| flow.date == date("2027-01-01")),
		"the first bill clears the loan: {:?}",
		flows.flows
	);
	assert_eq!(escrows_named(&flows), [(5_000, "Electric".to_owned())]);
}

#[test]
fn fc_2_a_stored_payment_that_takes_no_escrow_names_none() {
	let named = [
		("escrow is paid", 1_105_000, 40_000),
		("all interest", 1_105_000, 3_000),
		("nothing owed", 0, 40_000),
	]
	.map(|(case, owed, stored)| {
		let mut book = Book::household();
		let parts = [("Loan interest", 5_525), ("Electric", 4_000)];
		last_payment(&mut book, owed + 30_475, 30_475, &parts);
		let meta = book.budget.account_meta.get_mut(&acct("LOAN")).unwrap();
		meta.loan_payment = Some(cents(stored));
		let flows = at_year_end(&book);
		assert_eq!(flows.loans, [acct("LOAN")], "{case}");
		(case, escrows_named(&flows))
	});
	let paid = vec![(4_000, "Electric".to_owned())];
	assert_eq!(
		named,
		[
			("escrow is paid", paid),
			("all interest", vec![]),
			("nothing owed", vec![])
		]
	);
}

#[test]
fn fc_2_a_payment_that_is_all_interest_names_no_escrow() {
	for (amount, named) in [
		(-5_000, vec![]),
		(-40_000, vec![(4_000, "Electric".to_owned())]),
	] {
		let mut book = Book::household();
		let parts = [("Loan interest", 5_525), ("Electric", 4_000)];
		last_payment(&mut book, 1_200_000, 30_475, &parts);
		let meta = book.budget.account_meta.get_mut(&acct("LOAN")).unwrap();
		(meta.loan_payment, meta.loan_payment_day) = (None, None);
		let when = (monthly_on("2027-01-01"), "2027-01-01");
		named_move(&mut book, "Only", ("CHK", "LOAN"), when, amount);
		let flows = at_year_end(&book);
		assert!(!flows.flows.is_empty(), "the bill is forecast");
		assert_eq!(escrows_named(&flows), named, "a payment of {amount}");
	}
}

#[test]
fn fc_2_a_loan_that_never_owed_anything_is_listed_and_one_paid_off_is_not() {
	let reason = "nothing owed on this loan is recorded yet, so we can't work out its payments until you enter what you owe.";
	let mut book = never_paid(Some(600));
	let rows = &mut book.budget.transactions;
	rows.retain(|_, row| row.account != acct("LOAN"));
	let flows = at_year_end(&book);
	assert_eq!(left_out(&book), [("LOAN".to_owned(), reason.to_owned())]);
	assert!(flows.flows.is_empty() && flows.loans.is_empty());

	let mut paid = never_paid(Some(600));
	paid.opening("LOAN", "2026-12-20", 1_105_000);
	assert!(left_out(&paid).is_empty(), "nothing is missing");
	assert!(at_year_end(&paid).flows.is_empty());

	book.opening("LOAN", "2027-01-20", -1_105_000);
	let later = at_year_end(&book);
	assert!(left_out(&book).is_empty(), "it owes from January");
	assert_eq!(moved(&later, "CHK", "2027-02-01"), -35_000);
}

/// 40000 a month from CHK on the loan's own day, to a payee that is no account.
fn bill_to<'a>(book: &'a mut Book, id: &str, payee: &str) -> &'a mut Schedule {
	book.payee(payee);
	let amount = condition("amount", "is", json!(-40_000));
	let when = monthly_on("2026-12-10");
	schedule(book, id, when, amount, Some("Rent"), "2027-02-10");
	let rule = RuleId::new(format!("rule-{id}"));
	let rule = book.budget.rules.get_mut(&rule).unwrap();
	let mut conditions: Vec<Value> = serde_json::from_str(&rule.conditions_json).unwrap();
	conditions.push(condition("payee", "is", json!(payee)));
	rule.conditions_json = json!(conditions).to_string();
	book.budget.schedules.get_mut(&ScheduleId::new(id)).unwrap()
}

fn lent_by(book: &mut Book, lender: &str) {
	let meta = book.budget.account_meta.get_mut(&acct("LOAN")).unwrap();
	meta.lender = Some(lender.to_owned());
}

fn link(book: &mut Book, row: &str, bill: &str) {
	let id = veritas_domain::TransactionId::new(row);
	book.budget.transactions.get_mut(&id).unwrap().schedule = Some(ScheduleId::new(bill));
}

fn twice(book: &Book) -> Vec<(String, String)> {
	let found = flows(book).counted_twice.into_iter();
	found
		.map(|one| (one.loan.to_string(), one.bill_name))
		.collect()
}

fn pair(bill: &str) -> (String, String) {
	("LOAN".to_owned(), bill.to_owned())
}

#[test]
fn fc_2_a_bill_whose_payment_went_into_the_loan_may_be_counted_twice() {
	let mut book = loan_book();
	bill_to(&mut book, "Auto", "Harbor");
	assert!(
		twice(&book).is_empty(),
		"the same amount and day say nothing"
	);
	let without = flows(&book).flows;
	link(&mut book, "pay", "Auto");
	assert_eq!(twice(&book), [pair("Auto")], "one line of its split");
	assert_eq!(moved(&flows(&book), "CHK", "2027-02-10"), -80_000);
	assert_eq!(flows(&book).flows, without, "no figure changes");

	let mut book = loan_book();
	bill_to(&mut book, "Auto", "Harbor");
	let whole = book
		.transfer("CHK", "LOAN", "2026-12-28", -5_000)
		.id
		.clone();
	link(&mut book, whole.as_str(), "Auto");
	assert_eq!(twice(&book), [pair("Auto")], "all of it");
}

#[test]
fn fc_2_a_bill_that_pays_the_loans_lender_may_be_counted_twice() {
	for (payee, lender, is_it) in [
		("Harbor Credit Union", "Harbor Credit Union", true),
		("Harbor Credit Union", "  harbor  CREDIT union ", true),
		("Harbor Credit Union", "Harbor", false),
		("Harbor Credit Union", " ", false),
		("", " ", false),
	] {
		let mut book = loan_book();
		bill_to(&mut book, "Auto", payee);
		let without = flows(&book).flows;
		lent_by(&mut book, lender);
		let expected: &[_] = if is_it { &[pair("Auto")] } else { &[] };
		assert_eq!(twice(&book), expected, "{payee:?} for {lender:?}");
		assert_eq!(flows(&book).flows, without, "no figure changes");
	}
}

#[test]
fn fc_2_every_bill_that_may_pay_the_loan_is_named() {
	let mut book = loan_book();
	lent_by(&mut book, "Harbor");
	bill_to(&mut book, "Auto", "Harbor");
	bill_to(&mut book, "Extra", "Someone else");
	bill_to(&mut book, "Rent", "Landlord");
	link(&mut book, "pay", "Extra");
	assert_eq!(twice(&book), [pair("Auto"), pair("Extra")]);
	let bill = ScheduleId::new("Auto");
	book.budget.schedules.get_mut(&bill).unwrap().name = None;
	assert_eq!(twice(&book), [pair("Harbor"), pair("Extra")]);
}

#[test]
fn fc_2_a_listed_bill_says_whether_it_has_split_lines() {
	let mut book = loan_book();
	lent_by(&mut book, "Harbor");
	bill_to(&mut book, "Auto", "Harbor");
	let is_split = |book: &Book| flows(book).counted_twice[0].is_split;
	assert!(!is_split(&book));
	let lines = json!([
		{"op": "set-split-amount", "value": -30_000, "options": {"splitIndex": 1, "method": "fixed-amount"}},
		{"op": "set-split-amount", "value": null, "options": {"splitIndex": 2, "method": "remainder"}},
	]);
	let rule = book.budget.rules.get_mut(&RuleId::new("rule-Auto"));
	rule.unwrap().actions_json = lines.to_string();
	assert!(is_split(&book));
}

#[test]
fn fc_2_only_what_the_forecast_takes_out_twice_is_listed() {
	let listed = |change: &dyn Fn(&mut Book)| {
		let mut book = loan_book();
		lent_by(&mut book, "Harbor");
		bill_to(&mut book, "Auto", "Harbor");
		link(&mut book, "pay", "Auto");
		change(&mut book);
		twice(&book)
	};
	assert_eq!(listed(&|_| ()), [pair("Auto")]);
	let rule = |book: &mut Book, change: &dyn Fn(&str) -> String| {
		let rule = book.budget.rules.get_mut(&RuleId::new("rule-Auto"));
		let rule = rule.unwrap();
		rule.conditions_json = change(&rule.conditions_json);
	};
	let to = |account: &str| {
		let payee = format!("\"value\":\"{}\"", Book::transfer_payee(account));
		move |text: &str| text.replace("\"value\":\"Harbor\"", &payee)
	};
	assert!(
		listed(&|book| rule(book, &to("LOAN"))).is_empty(),
		"it pays the loan"
	);
	let other = |book: &mut Book| {
		book.account("BOAT", true);
		rule(book, &to("BOAT"));
	};
	assert!(listed(&other).is_empty(), "it pays another account now");
	let as_well = |book: &mut Book| {
		let when = (monthly_on("2026-12-10"), "2027-02-10");
		move_schedule(book, ("CHK", "LOAN"), when, -40_000);
	};
	assert!(listed(&as_well).is_empty(), "another bill pays the loan");
	let received = |text: &str| text.replace("-40000", "40000");
	assert!(listed(&|book| rule(book, &received)).is_empty(), "money in");
	let ended = |text: &str| {
		let end = "\"endMode\":\"on_date\",\"endDate\":\"2027-01-10\"";
		text.replace("\"endMode\":\"never\"", end)
	};
	let on_its_last_date = |book: &mut Book| {
		rule(book, &ended);
		let bill = book.budget.schedules.get_mut(&ScheduleId::new("Auto"));
		bill.unwrap().next_date = Some(date("2027-01-10"));
	};
	assert!(listed(&on_its_last_date).is_empty(), "it ended");
	let change = |change: fn(&mut Schedule)| {
		move |book: &mut Book| {
			let bill = ScheduleId::new("Auto");
			change(book.budget.schedules.get_mut(&bill).unwrap());
		}
	};
	assert!(
		listed(&change(|bill| bill.completed = true)).is_empty(),
		"paused"
	);
	assert!(
		listed(&change(|bill| bill.tombstone = true)).is_empty(),
		"deleted"
	);
	let once = |book: &mut Book| {
		let amount = condition("amount", "is", json!(-40_000));
		schedule(
			book,
			"Auto",
			json!("2027-02-10"),
			amount,
			None,
			"2027-02-10",
		);
	};
	assert!(listed(&once).is_empty(), "one payment");
	let not_stored = |change: fn(&mut AccountMeta)| {
		move |book: &mut Book| change(book.budget.account_meta.get_mut(&acct("LOAN")).unwrap())
	};
	assert!(listed(&not_stored(|loan| loan.loan_payment = None)).is_empty());
	assert!(listed(&not_stored(|loan| loan.loan_payment_day = None)).is_empty());
	let paid_off = |book: &mut Book| {
		book.transfer("CHK", "LOAN", "2027-01-12", -980_000);
	};
	assert!(listed(&paid_off).is_empty(), "nothing is owed");
}

fn projected(book: &Book) -> veritas_forecast::Projection {
	let forecaster = Forecaster::new(&book.budget).unwrap();
	let known = flows(book);
	forecaster.project(date(TODAY), &known, None).unwrap()
}

const HALF_YEAR: [&str; 6] = [
	"2026-07", "2026-08", "2026-09", "2026-10", "2026-11", "2026-12",
];

#[test]
fn fc_2_a_bill_with_no_envelope_is_listed_where_its_rows_are_counted_twice() {
	let listed = |amount: i64| {
		let mut book = Book::household();
		for month in HALF_YEAR {
			book.spend("Rent", &format!("{month}-20"), -165_000);
		}
		book.spend("Rent", "2027-01-01", amount).bill("Rent");
		let is = condition("amount", "is", json!(amount));
		let when = monthly_on("2026-07-01");
		schedule(&mut book, "Rent", when, is, None, "2027-02-01");
		projected(&book).possible_double_counts
	};
	assert_eq!(listed(-165_000), [cat("Rent")]);
	assert!(listed(-400_000).is_empty(), "more than twice as much");
	assert!(listed(165_000).is_empty(), "money back is no bill");
}

/// Pay on the 1st with no envelope, already received for January.
fn deposit(book: &mut Book, amount: i64) {
	let is = condition("amount", "is", json!(amount));
	let when = monthly_on("2026-07-01");
	schedule(book, "Pay", when, is, None, "2027-02-01");
}

fn deposited(book: &mut Book, on: &str, lines: &[(&str, i64)]) -> String {
	let id = format!("deposit-{on}");
	let total = lines.iter().map(|(_, amount)| amount).sum();
	book.row_with_id(&id, "CHK", on, total).split = SplitRole::Parent;
	for (category, amount) in lines {
		book.spend(category, on, *amount).child_of(&id);
	}
	id
}

fn next_month(book: &Book) -> i64 {
	projected(book).months[1].net_income.minor()
}

#[test]
fn fc_2_a_paycheck_with_no_envelope_is_not_added_to_a_typical_month() {
	let mut book = Book::household();
	for month in HALF_YEAR {
		book.spend("Paycheck", &format!("{month}-20"), 300_000);
	}
	book.spend("Paycheck", "2027-01-01", 300_000).bill("Pay");
	deposit(&mut book, 300_000);
	assert_eq!(flows(&book).flows[0].kind, FlowKind::Income);
	assert_eq!(next_month(&book), 300_000);

	book.row("CHK", "2027-01-02", 300_000).bill("Pay");
	assert_eq!(next_month(&book), 300_000, "one nobody filed yet");
}

fn each_month(book: &mut Book, category: &str, amount: i64) {
	for month in HALF_YEAR {
		book.spend(category, &format!("{month}-15"), amount);
	}
}

/// Six linked paychecks, each read by its lines.
fn six_paychecks(book: &mut Book, lines: impl Fn(&str) -> Vec<(&'static str, i64)>) {
	deposit(book, 300_000);
	for month in HALF_YEAR {
		let paid = deposited(book, &format!("{month}-01"), &lines(month));
		link(book, &paid, "Pay");
	}
}

/// How much a 10% raise on `category` adds to a month.
fn raised(book: &Book, category: Option<&str>) -> i64 {
	let change = veritas_domain::ScenarioChange::IncomeChange {
		account: acct("CHK"),
		category: category.map(cat),
		change: veritas_domain::IncomeDelta::Percent(1_000),
		start_month: ym("2027-02"),
		end_month: None,
	};
	let forecaster = Forecaster::new(&book.budget).unwrap();
	let what_if = scenario("Raise", vec![change]);
	let known = flows(book).flows;
	let projection = forecaster.project(date(TODAY), &known, Some(&what_if));
	projection.unwrap().months[1].scenario_net_income.minor()
}

#[test]
fn fc_2_one_deposit_filed_elsewhere_does_not_move_a_paycheck() {
	let mut book = Book::household();
	book.category("Bonus", "Income");
	let latest = *HALF_YEAR.last().unwrap();
	six_paychecks(&mut book, |month| {
		vec![(if month == latest { "Bonus" } else { "Paycheck" }, 300_000)]
	});
	each_month(&mut book, "Paycheck", 10_000);
	assert_eq!(next_month(&book), 300_000);
	assert_eq!(raised(&book, Some("Paycheck")), 30_000);
	assert_eq!(raised(&book, Some("Bonus")), 0);
}

#[test]
fn fc_2_a_split_paycheck_feeds_its_most_common_then_largest_income_envelope() {
	let mut book = Book::household();
	book.category("Bonus", "Income");
	six_paychecks(&mut book, |_| {
		vec![
			("Paycheck", 400_000),
			("Bonus", 50_000),
			("Electric", -90_000),
			("Rent", -60_000),
		]
	});
	each_month(&mut book, "Bonus", 10_000);
	assert_eq!(next_month(&book), 300_000 + 10_000, "Bonus keeps its month");
	assert_eq!(raised(&book, None), 31_000);
	assert_eq!(raised(&book, Some("Paycheck")), 30_000);
}

#[test]
fn fc_2_a_share_of_the_rent_is_spending_coming_back() {
	let mut book = Book::household();
	for month in HALF_YEAR {
		book.spend("Rent", &format!("{month}-20"), -165_000);
	}
	deposit(&mut book, 60_000);
	assert_eq!(
		flows(&book).flows[0].kind,
		FlowKind::Income,
		"nothing to read"
	);
	book.spend("Rent", "2027-01-01", 60_000).bill("Pay");
	let share = &flows(&book).flows[0];
	assert_eq!(
		(&share.kind, share.amount),
		(&FlowKind::Expense, cents(60_000))
	);
	assert_eq!(next_month(&book), 60_000 - 165_000);
	assert_eq!(raised(&book, None), 0);
	assert!(projected(&book).possible_double_counts.is_empty());

	book.spend("Paycheck", "2026-12-01", 60_000).bill("Pay");
	let is_income = |book: &Book| flows(book).flows[0].kind == FlowKind::Income;
	assert!(is_income(&book), "as many of each");
	book.category("Savings", "Goals")
		.kind("Savings", CategoryKind::Savings);
	book.spend("Savings", "2026-11-01", 60_000).bill("Pay");
	assert!(is_income(&book), "savings have no say");
	book.spend("Rent", "2026-10-01", 60_000).bill("Pay");
	assert!(!is_income(&book));
}

#[test]
fn fc_1_a_loan_bills_interest_and_escrow_are_in_no_typical_month() {
	let baselined = |bill: Option<i64>, stored: bool| {
		let mut book = unmapped(1_105_000, &[]);
		for month in ["2026-07", "2026-08", "2026-09", "2026-10", "2026-11"] {
			let parts = [("Loan interest", 5_525), ("Electric", 9_000)];
			recorded(&mut book, "CHK", &format!("{month}-01"), 29_475, &parts);
		}
		if stored {
			let meta = book.budget.account_meta.get_mut(&acct("LOAN")).unwrap();
			(meta.loan_payment, meta.loan_payment_day) = (Some(cents(44_000)), Some(1));
		}
		if let Some(amount) = bill {
			let when = (monthly_on("2027-01-01"), "2027-01-01");
			move_schedule(&mut book, ("CHK", "LOAN"), when, amount);
		}
		let forecaster = Forecaster::new(&book.budget).unwrap();
		let known = at_year_end(&book);
		let projection = forecaster.project(date("2026-12-30"), &known, None);
		projection.unwrap().months[2].baselined_net_flow.minor()
	};
	assert_eq!(baselined(None, true), 0);
	assert_eq!(baselined(Some(-44_000), false), 0);
	assert_eq!(baselined(Some(-44_000), true), 0);
	assert_eq!(baselined(Some(-5_000), false), -14_525);
}

/// Its earlier rows are paid to this payee, or paid by it.
const PAYEE: &str = "Payee";

fn from_payee(row: &mut Transaction) -> &mut Transaction {
	row.payee = Some(PayeeId::new(PAYEE));
	row
}

/// A schedule that starts on February 3.
fn new_bill(book: &mut Book, id: &str, amount: i64, actions: Value) {
	let when = (monthly_on("2027-02-03"), "2027-02-03");
	new_bill_on(book, id, when, amount, actions);
}

fn new_bill_on(book: &mut Book, id: &str, when: (Value, &str), amount: i64, actions: Value) {
	book.payee(PAYEE);
	let is = condition("amount", "is", json!(amount));
	schedule(book, id, when.0, is, None, when.1);
	let rule = book
		.budget
		.rules
		.get_mut(&RuleId::new(format!("rule-{id}")));
	let rule = rule.unwrap();
	let mut conditions: Vec<Value> = serde_json::from_str(&rule.conditions_json).unwrap();
	conditions.push(condition("payee", "is", json!(PAYEE)));
	rule.conditions_json = json!(conditions).to_string();
	rule.actions_json = actions.to_string();
}

fn in_envelope(category: &str) -> Value {
	json!([{"op": "set", "field": "category", "value": category, "type": "id"}])
}

/// February with a 7000 Electric bill and what `rows` adds to each past month.
fn beside_a_bill(rows: impl Fn(&mut Book, &str)) -> i64 {
	let mut book = Book::household();
	new_bill(&mut book, "Bill", -7_000, in_envelope("Electric"));
	for month in HALF_YEAR {
		rows(&mut book, month);
	}
	next_month(&book) + 7_000
}

fn electric(book: &mut Book, on: &str, amount: i64) {
	from_payee(book.spend("Electric", on, amount));
}

#[test]
fn fc_1_a_new_bill_takes_the_payments_recorded_before_it() {
	let paid = |day: &str, amount: i64| {
		beside_a_bill(|book, month| electric(book, &format!("{month}-{day}"), amount))
	};
	assert_eq!(paid("03", -7_000), 0);
	assert_eq!(paid("03", -7_525), 0);
	assert_eq!(paid("03", -7_526), -7_526);
	assert_eq!(paid("03", -6_475), 0);
	assert_eq!(paid("03", -6_474), -6_474);
	assert_eq!(paid("01", -7_000), 0);
	assert_eq!(paid("05", -7_000), 0);
	assert_eq!(paid("06", -7_000), -7_000);
}

#[test]
fn fc_1_a_linked_payment_keeps_to_its_own_date_beside_an_earlier_row() {
	let left_over = |when: (Value, &str), typed: &str, linked: &str| {
		let mut book = Book::household();
		new_bill_on(&mut book, "Bill", when, -7_000, in_envelope("Electric"));
		electric(&mut book, typed, -7_000);
		from_payee(book.spend("Electric", linked, -7_000)).bill("Bill");
		projected(&book).months[1].baselined_net_flow.minor()
	};
	let every_3_days = json!({
		"start": "2026-12-01", "frequency": "daily", "interval": 3, "endMode": "never",
	});
	let when = || (every_3_days.clone(), "2027-01-18");
	assert_eq!(left_over(when(), "2026-12-04", "2026-12-06"), 0);
	assert_eq!(left_over(when(), "2026-12-07", "2026-12-05"), 0);
	assert_eq!(left_over(when(), "2026-12-04", "2026-12-05"), -7_000);

	let mut on_two_days = monthly_on("2026-12-16");
	on_two_days["patterns"] = json!([
		{"type": "day", "value": 16}, {"type": "day", "value": 17},
	]);
	let when = || (on_two_days.clone(), "2027-01-16");
	assert_eq!(left_over(when(), "2026-12-14", "2026-12-18"), 0);
	assert_eq!(left_over(when(), "2026-12-19", "2026-12-15"), 0);
}

#[test]
fn fc_1_a_row_that_is_not_the_bills_stays_in_the_typical_month() {
	let twice_that_day = beside_a_bill(|book, month| {
		electric(book, &format!("{month}-03"), -7_000);
		electric(book, &format!("{month}-03"), -7_000);
	});
	assert_eq!(twice_that_day, -7_000);
	let nearest_amount = beside_a_bill(|book, month| {
		electric(book, &format!("{month}-03"), -7_100);
		electric(book, &format!("{month}-05"), -7_000);
	});
	assert_eq!(nearest_amount, -7_100);
	let beside_a_linked_one = beside_a_bill(|book, month| {
		book.spend("Electric", &format!("{month}-04"), -7_000)
			.bill("Bill");
		electric(book, &format!("{month}-03"), -7_000);
	});
	assert_eq!(beside_a_linked_one, -7_000);
	let other_envelope = beside_a_bill(|book, month| {
		from_payee(book.spend("Groceries", &format!("{month}-03"), -7_000));
	});
	assert_eq!(other_envelope, -7_000);
	let other_payee = beside_a_bill(|book, month| {
		book.spend("Electric", &format!("{month}-03"), -7_000);
	});
	assert_eq!(other_payee, -7_000);
	let other_account = beside_a_bill(|book, month| {
		let row = book.row("VISA", &format!("{month}-03"), -7_000);
		from_payee(row).category = Some(cat("Electric"));
	});
	assert_eq!(other_account, -7_000);
	let beside_a_transfer = beside_a_bill(|book, month| {
		from_payee(book.transfer("CHK", "VISA", &format!("{month}-03"), -7_000));
		electric(book, &format!("{month}-04"), -7_000);
	});
	assert_eq!(beside_a_transfer, 0);
}

#[test]
fn fc_1_an_ended_bill_takes_no_earlier_row_and_two_bills_never_share_one() {
	let mut book = Book::household();
	new_bill(&mut book, "Bill", -7_000, in_envelope("Electric"));
	for month in HALF_YEAR {
		electric(&mut book, &format!("{month}-03"), -7_000);
	}
	let bill = |book: &mut Book, completed: bool| {
		let bill = book.budget.schedules.get_mut(&ScheduleId::new("Bill"));
		bill.unwrap().completed = completed;
	};
	bill(&mut book, true);
	assert_eq!(next_month(&book), -7_000);
	bill(&mut book, false);
	assert_eq!(next_month(&book), -7_000);
	new_bill(&mut book, "Another", -7_000, in_envelope("Electric"));
	assert_eq!(next_month(&book), -14_000);
	for month in HALF_YEAR {
		electric(&mut book, &format!("{month}-04"), -7_000);
	}
	assert_eq!(next_month(&book), -14_000);
}

#[test]
fn fc_1_earlier_payments_with_no_envelope_are_forecast() {
	let mut book = Book::household();
	for month in HALF_YEAR {
		from_payee(book.row("CHK", &format!("{month}-03"), -150_000));
	}
	assert_eq!(projected(&book).not_forecast, cents(150_000));
	new_bill(&mut book, "Rent", -150_000, json!([]));
	assert_eq!(projected(&book).not_forecast, cents(0));
	assert_eq!(next_month(&book), -150_000);
}

#[test]
fn fc_1_a_new_paycheck_takes_the_deposits_recorded_before_it() {
	let paid = |amount: i64| {
		let mut book = Book::household();
		new_bill(&mut book, "Pay", 238_500, json!([]));
		for month in HALF_YEAR {
			from_payee(book.spend("Paycheck", &format!("{month}-03"), amount));
		}
		(next_month(&book), projected(&book).possible_double_counts)
	};
	assert_eq!(paid(238_500), (238_500, vec![]));
	assert_eq!(paid(238_500 - 17_888), (238_500, vec![]));
	let missed = 238_500 - 17_889;
	assert_eq!(paid(missed), (238_500 + missed, vec![cat("Paycheck")]));
}

fn earlier_split(book: &mut Book, month: &str, lines: &[(&str, i64)]) -> String {
	let id = deposited(book, &format!("{month}-03"), lines);
	let row = veritas_domain::TransactionId::new(&id);
	from_payee(book.budget.transactions.get_mut(&row).unwrap());
	id
}

#[test]
fn fc_1_a_split_paycheck_is_taken_whole() {
	let pay = [
		("Paycheck", 400_000),
		("Electric", -60_000),
		("Groceries", -40_000),
	];
	for linked in [1, 0] {
		let mut book = Book::household();
		new_bill(&mut book, "Pay", 300_000, json!([]));
		for (at, month) in HALF_YEAR.iter().rev().enumerate() {
			let id = earlier_split(&mut book, month, &pay);
			if at < linked {
				link(&mut book, &id, "Pay");
			}
		}
		assert_eq!(flows(&book).flows[0].kind, FlowKind::Income);
		assert_eq!(next_month(&book), 300_000, "{linked} linked");
	}
}

#[test]
fn fc_1_a_split_bill_takes_the_whole_split_or_nothing() {
	let next = |row: &dyn Fn(&mut Book, &str)| {
		let mut book = Book::household();
		let lines = json!([
			{"op": "set", "field": "category", "value": "Rent", "type": "id", "options": {"splitIndex": 1}},
			{"op": "set-split-amount", "value": -180_000, "options": {"splitIndex": 1, "method": "fixed-amount"}},
			{"op": "set", "field": "category", "value": "Electric", "type": "id", "options": {"splitIndex": 2}},
			{"op": "set-split-amount", "value": null, "options": {"splitIndex": 2, "method": "remainder"}},
		]);
		new_bill(&mut book, "Bill", -200_000, lines);
		for month in HALF_YEAR {
			row(&mut book, month);
		}
		next_month(&book)
	};
	let lines = [("Rent", -180_000), ("Electric", -20_000)];
	let whole = next(&|book, month| {
		earlier_split(book, month, &lines);
	});
	assert_eq!(whole, -200_000);
	let elsewhere = next(&|book, month| {
		earlier_split(book, month, &[("Groceries", -200_000)]);
	});
	assert_eq!(elsewhere, -400_000);
	let one_line_linked = next(&|book, month| {
		let id = earlier_split(book, month, &lines);
		let rows = book.budget.transactions.values_mut();
		let is_rent = |row: &&mut Transaction| {
			row.category == Some(cat("Rent"))
				&& matches!(&row.split, SplitRole::Child { parent } if parent.as_str() == id)
		};
		rows.filter(is_rent).for_each(|row| {
			row.bill("Other");
		});
	});
	assert_eq!(one_line_linked, -220_000);
}

/// A typical month of `book` beside a bill with a line that pays `line`, after
/// six payments in its envelope to a payee who may be the loan's `lender`.
fn beside_a_bill_to(mut book: Book, line: &str, lender: &str) -> i64 {
	lent_by(&mut book, lender);
	let payee = Book::transfer_payee(line);
	let lines = json!([
		{"op": "set", "field": "payee", "value": payee.as_str(), "type": "id", "options": {"splitIndex": 1}},
		{"op": "set-split-amount", "value": -30_000, "options": {"splitIndex": 1, "method": "fixed-amount"}},
		{"op": "set", "field": "category", "value": "Electric", "type": "id", "options": {"splitIndex": 2}},
		{"op": "set-split-amount", "value": null, "options": {"splitIndex": 2, "method": "remainder"}},
	]);
	new_bill(&mut book, "Bill", -40_000, lines);
	for month in HALF_YEAR {
		from_payee(book.spend("Rent", &format!("{month}-03"), -40_000));
	}
	projected(&book).months[1].baselined_net_flow.minor()
}

#[test]
fn lr_1_payments_a_bill_to_savings_leaves_are_taken_by_the_loan_they_went_to() {
	assert_eq!(beside_a_bill_to(loan_book(), "SAV", "Payee"), 0);
	let left = beside_a_bill_to(loan_book(), "SAV", "Someone else");
	assert_eq!(left, -40_000);
}

#[test]
fn fc_1_a_bill_that_pays_a_loan_takes_earlier_payments_to_its_lender() {
	let typed = |line: &str, lender: &str| {
		let mut book = loan_book();
		let recorded = date("2026-12-10");
		book.budget
			.transactions
			.retain(|_, row| row.date != recorded);
		beside_a_bill_to(book, line, lender)
	};
	assert_eq!(typed("LOAN", " payee"), 0, "in any envelope");
	assert_eq!(typed("LOAN", "Someone else"), -40_000);
	assert_eq!(typed("SAV", "Payee"), -40_000, "no loan is paid");
}

/// A typical month beside a bill that pays `account` now, after two payments
/// `linked` to it and four older ones nothing links.
fn after_paying(
	account: &str,
	linked: impl Fn(&mut Book, &str),
	older: impl Fn(&mut Book, &str),
) -> i64 {
	let mut book = loan_book();
	book.payee(PAYEE);
	let when = (monthly_on("2026-11-03"), "2027-02-03");
	named_move(&mut book, "Bill", ("CHK", account), when, -40_000);
	for month in &HALF_YEAR[..4] {
		older(&mut book, month);
	}
	for month in &HALF_YEAR[4..] {
		linked(&mut book, month);
	}
	projected(&book).months[1].baselined_net_flow.minor()
}

#[test]
fn fc_1_a_bill_that_pays_a_loan_takes_earlier_payments_to_who_it_paid_before() {
	let rent = |book: &mut Book, month: &str| {
		from_payee(book.spend("Rent", &format!("{month}-03"), -40_000)).bill("Bill");
	};
	let typed = |category: &'static str| {
		move |book: &mut Book, month: &str| {
			from_payee(book.spend(category, &format!("{month}-03"), -40_000));
		}
	};
	assert_eq!(after_paying("LOAN", rent, typed("Rent")), 0);
	assert_eq!(after_paying("LOAN", rent, typed("Dining")), -40_000);
	assert_eq!(after_paying("SAV", rent, typed("Rent")), -40_000, "no loan");
	let into_the_loan = |book: &mut Book, month: &str| {
		book.transfer("CHK", "LOAN", &format!("{month}-03"), -40_000)
			.bill("Bill");
	};
	let after = after_paying("LOAN", into_the_loan, typed("Rent"));
	assert_eq!(after, -40_000, "its payee is an account");

	let split = |lines: &'static [(&str, i64)], is_linked: bool| {
		move |book: &mut Book, month: &str| {
			let id = earlier_split(book, month, lines);
			if is_linked {
				link(book, &id, "Bill");
			}
		}
	};
	let two = split(&[("Rent", -30_000), ("Electric", -10_000)], true);
	assert_eq!(after_paying("LOAN", two, typed("Electric")), 0);
	let one_of_them = split(&[("Dining", -30_000), ("Electric", -10_000)], false);
	assert_eq!(after_paying("LOAN", two, one_of_them), 0);
	let neither = split(&[("Dining", -40_000)], false);
	assert_eq!(after_paying("LOAN", two, neither), -40_000);
	let linked_line = |book: &mut Book, month: &str| {
		let id = earlier_split(book, month, &[("Rent", -40_000)]);
		for row in book.budget.transactions.values_mut() {
			if matches!(&row.split, SplitRole::Child { parent } if parent.as_str() == id) {
				row.bill("Bill");
			}
		}
	};
	assert_eq!(after_paying("LOAN", linked_line, typed("Rent")), 0);
}

#[test]
fn fc_1_a_line_of_a_larger_split_is_never_taken_alone() {
	let mut book = Book::household();
	new_bill(&mut book, "Pay", 300_000, json!([]));
	for month in HALF_YEAR {
		let id = earlier_split(
			&mut book,
			month,
			&[("Paycheck", 300_000), ("Side gigs", 200_000)],
		);
		for row in book.budget.transactions.values_mut() {
			if matches!(&row.split, SplitRole::Child { parent } if parent.as_str() == id) {
				from_payee(row);
			}
		}
	}
	assert_eq!(next_month(&book), 300_000 + 500_000);
}

#[test]
fn fc_1_earlier_shares_of_the_rent_say_it_is_spending_coming_back() {
	let mut book = Book::household();
	new_bill(&mut book, "Pay", 60_000, json!([]));
	for month in HALF_YEAR {
		book.spend("Rent", &format!("{month}-20"), -165_000);
		from_payee(book.spend("Rent", &format!("{month}-03"), 60_000));
	}
	assert_eq!(flows(&book).flows[0].kind, FlowKind::Expense);
	assert_eq!(next_month(&book), 60_000 - 165_000);
	assert_eq!(raised(&book, None), 0);
}
