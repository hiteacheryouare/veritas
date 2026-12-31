//! docs/finance/debt.md DEBT-6 A.8: who a loan payment's interest, escrow and
//! fees are paid to, however the payment is written.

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
use support::TempDir;
use veritas_domain::{
	AccountId, AccountMeta, AccountMetaRow, BudgetData, CategoryId, CategoryKind, CategoryMeta,
	CategoryMetaRow, ConditionsOp, LoanPart, NewAccount, NewAccountKind, NewBudget, NumberFormat,
	NumberStyle, PayeeId, Row, Rule, RuleId, RuleStage, ScheduleId, Transaction, TransactionId,
};
use veritas_providers::RowAction;
use veritas_rules::Rest::{StillDue, ThatsAll};
use veritas_rules::{Bill, BillLine, LinkedRows, PaidLine, PayRequest, RuleBook, Sides};
use veritas_session::bill_offers::TowardBill;
use veritas_session::import::Choice;
use veritas_session::loans::{self, Parts, PaymentDraft};
use veritas_session::transactions::{self, Draft};
use veritas_session::{Session, SessionOptions, bills};
use veritas_store::WorkingCopy;

type NativeSession = Session<WorkingCopy>;
type Payees = Vec<(String, String)>;

const TOTAL: i64 = 204_000;

fn recorded(book: &mut Book, loan: &str, date: &str) -> TransactionId {
	let id = TransactionId::new(format!("{loan}-{date}"));
	let draft = PaymentDraft {
		id: Some(id.clone()),
		from: AccountId::new("checking"),
		loan: AccountId::new(loan),
		date: day(date),
		parts: Parts {
			total: cents(TOTAL),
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
		sides: Sides::new(),
	};
	book.act(|data, today, clock| {
		let rules = RuleBook::new(data);
		loans::record_payment(data, &draft, &rules, today, clock).map(|(rows, _)| rows)
	})
	.unwrap();
	id
}

/// Loans last paid on December 1, and the Lender each has had since then. No
/// payee has a Lender's name yet.
fn lent(loans: &[(&str, Option<&str>)]) -> Book {
	let mut book = Book::with("2026-12-02", |data| {
		for (loan, _) in loans {
			let lent = Lent {
				rate_bps: Some(450),
				..Lent::default()
			};
			add_loan(data, loan, 30_046_500, lent);
		}
	});
	for (loan, lender) in loans {
		recorded(&mut book, loan, "2026-12-01");
		book.found(|data| {
			let account = AccountId::new(*loan);
			let meta = AccountMeta {
				lender: lender.map(str::to_owned),
				..data.account_meta[&account].clone()
			};
			vec![Row::AccountMeta(AccountMetaRow { account, meta })]
		});
	}
	book
}

fn home(lender: Option<&str>) -> Book {
	let mut book = lent(&[("home", lender)]);
	let to_home = Bill {
		payee: Some(PayeeId::new("to-home")),
		category: Some(CategoryId::new("principal")),
		posts_transaction: true,
		..bill(exact(-TOTAL), monthly("2027-01-01"))
	};
	book.add("home", &to_home);
	book
}

/// One bill with `payee` and a line for each loan.
fn two(home: Option<&str>, car: Option<&str>, payee: Option<&str>) -> Book {
	let mut book = lent(&[("home", home), ("car", car)]);
	let both = Bill {
		payee: payee.map(PayeeId::new),
		posts_transaction: true,
		..bill(exact(-2 * TOTAL), monthly("2027-01-01"))
	};
	let to = |payee: &str, amount| BillLine {
		payee: Some(PayeeId::new(payee)),
		..line(amount, "principal")
	};
	let lines = [to("to-home", None), to("to-car", Some(TOTAL))];
	book.add_lines("both", &both, &lines);
	book
}

/// Each line's envelope and the name of its payee, or the id of an account's.
fn payees(data: &BudgetData, id: &TransactionId) -> Payees {
	let name = |line: &Transaction| {
		let Some(id) = line.payee.as_ref() else {
			return "none".to_owned();
		};
		let payee = &data.payees[id];
		assert_eq!(payee.transfer_account.is_some(), line.transfer.is_some());
		payee
			.transfer_account
			.as_ref()
			.map_or_else(|| payee.name.clone(), |to| format!("to-{to}"))
	};
	transactions::children(data, id)
		.into_iter()
		.map(|line| (line.category.as_ref().unwrap().to_string(), name(line)))
		.collect()
}

fn of(loan: &str, costs: &str) -> Payees {
	let to_loan = format!("to-{loan}");
	[
		("interest", costs),
		("escrow", costs),
		("principal", &to_loan),
	]
	.map(|(envelope, payee)| (envelope.to_owned(), payee.to_owned()))
	.to_vec()
}

fn has_payee(book: &Book, name: &str) -> bool {
	let mut live = book.data().payees.values().filter(|payee| !payee.tombstone);
	live.any(|payee| payee.name == name)
}

/// January's payment, by the daily run and by Mark Paid.
fn paid(book: impl Fn() -> Book, id: &str, amount: i64) -> [(Book, TransactionId); 2] {
	let mut posted = book();
	posted.run("2027-01-01");
	let row = posted.posted(id, "2027-01-01").unwrap();
	let mut marked = book();
	marked.today = day("2027-01-01");
	let by_hand = marked.pay(id, -amount, "2027-01-01", ThatsAll);
	[(posted, row), (marked, by_hand)]
}

/// January's payment from a bank file, counted toward the bill in its review.
fn chosen_in_review(book: Book, payee: &str) -> (Book, TransactionId) {
	chosen(book, TOTAL, payee)
}

fn chosen(mut book: Book, amount: i64, payee: &str) -> (Book, TransactionId) {
	book.today = day("2027-01-02");
	let mut file = book.bank_file(&[("2027-01-01", -amount, payee)]);
	let offers = book.offers(&file);
	assert_eq!(offers.len(), 1);
	file.choices = vec![Choice {
		row: 0,
		action: RowAction::Add,
		toward: Some(TowardBill {
			bill: offers[0].bill.clone(),
			date: offers[0].date,
			rest: StillDue,
			sides: Sides::new(),
		}),
		existing: None,
	}];
	book.import(&file).unwrap();
	let id = book.data().bill_payments.keys().next().unwrap().clone();
	(book, id)
}

/// January's payment as a typed row, with February waiting too (LN-5.10). The
/// bill's rule links it, or the person does.
fn linked_later(book: Book, payee: Option<&str>) -> (Book, TransactionId) {
	linked(book, "home", TOTAL, payee)
}

fn linked(mut book: Book, bill: &str, amount: i64, payee: Option<&str>) -> (Book, TransactionId) {
	book.today = day("2027-02-02");
	let id = TransactionId::new("typed");
	let draft = Draft {
		id: Some(id.clone()),
		account: AccountId::new("checking"),
		date: day("2027-02-01"),
		amount: cents(-amount),
		payee: payee.map(PayeeId::new),
		category: None,
		notes: None,
		cleared: true,
		splits: Vec::new(),
	};
	book.act(|data, _, clock| {
		transactions::add(data, &draft, &RuleBook::new(data), clock).map(|done| done.rows)
	})
	.unwrap();
	if book.data().bill_payments.contains_key(&id) {
		return (book, id);
	}
	book.act(|data, _, _| {
		Ok(vec![Row::Transaction(Transaction {
			schedule: Some(ScheduleId::new(bill)),
			..data.transactions[&id].clone()
		})])
	})
	.unwrap();
	(book, id)
}

fn amounts() -> Vec<(String, i64)> {
	[
		("interest", 112_500),
		("escrow", 45_000),
		("principal", 46_500),
	]
	.map(|(envelope, amount)| (envelope.to_owned(), amount))
	.to_vec()
}

#[test]
fn a_bills_interest_and_escrow_have_the_payee_move_money_gives_them() {
	let mut by_hand = home(Some("Harbor Home Loans"));
	let recorded = recorded(&mut by_hand, "home", "2027-01-01");
	let mut expected = payees(by_hand.data(), &recorded);
	expected.rotate_left(1);
	assert_eq!(expected, of("home", "Harbor Home Loans"));

	for (mut book, id) in paid(|| home(Some("Harbor Home Loans")), "home", TOTAL) {
		assert_eq!(payees(book.data(), &id), expected);
		assert_eq!(book.lines(&id), amounts());
		assert_eq!(book.row(&id).amount, cents(-TOTAL));
		assert!(has_payee(&book, "Harbor Home Loans"));
		book.undo();
		assert!(!has_payee(&book, "Harbor Home Loans"));
	}
}

#[test]
fn a_bill_to_a_loan_with_no_lender_gives_them_no_payee() {
	for lender in [None, Some("  ")] {
		for (book, id) in paid(|| home(lender), "home", TOTAL) {
			assert_eq!(payees(book.data(), &id), of("home", "none"));
			assert_eq!(book.lines(&id), amounts());
		}
	}
}

/// Sends every row in checking to the loan.
fn add_rule_to_home(book: &mut Book) {
	let rule = Rule {
		id: RuleId::new("servicer"),
		stage: RuleStage::Default,
		conditions_op: ConditionsOp::And,
		conditions_json: r#"[{"op":"is","field":"account","value":"checking","type":"id"}]"#
			.to_owned(),
		actions_json: r#"[{"op":"set","field":"payee","value":"to-home","type":"id"}]"#.to_owned(),
		tombstone: false,
	};
	book.act(|_, _, _| Ok(vec![Row::Rule(rule.clone())]))
		.unwrap();
}

/// A bill to an ordinary payee, whose rows a rule sends to the loan.
fn sent_to_the_loan_by_a_rule(lender: Option<&str>) -> Book {
	let mut book = lent(&[("home", lender)]);
	let to_servicer = Bill {
		payee: Some(PayeeId::new("payee")),
		category: Some(CategoryId::new("principal")),
		posts_transaction: true,
		..bill(exact(-TOTAL), monthly("2027-01-01"))
	};
	book.add("home", &to_servicer);
	add_rule_to_home(&mut book);
	book
}

#[test]
fn a_bill_a_rule_sends_to_its_loan_still_names_the_bills_own_payee() {
	for (lender, costs) in [
		(None, "payee"),
		(Some("Harbor Home Loans"), "Harbor Home Loans"),
	] {
		for (book, id) in paid(|| sent_to_the_loan_by_a_rule(lender), "home", TOTAL) {
			assert_eq!(payees(book.data(), &id), of("home", costs));
			assert_eq!(book.lines(&id), amounts());
		}
	}
}

#[test]
fn a_bank_rows_interest_and_escrow_go_to_the_lender_or_the_rows_own_payee() {
	let lender = || home(Some("Harbor Home Loans"));
	for (mut book, id) in [
		chosen_in_review(lender(), "Servicer"),
		linked_later(lender(), Some("payee")),
		linked_later(lender(), Some("to-home")),
	] {
		assert_eq!(payees(book.data(), &id), of("home", "Harbor Home Loans"));
		assert_eq!(book.lines(&id), amounts());
		assert_eq!(book.row(&id).amount, cents(-TOTAL));
		assert!(has_payee(&book, "Harbor Home Loans"));
		book.undo();
		assert!(!has_payee(&book, "Harbor Home Loans"));
	}
	for (payee, (book, id)) in [
		("Servicer", chosen_in_review(home(None), "Servicer")),
		("none", chosen_in_review(home(None), "")),
		("payee", linked_later(home(None), Some("payee"))),
		("none", linked_later(home(None), Some("to-home"))),
	] {
		assert_eq!(payees(book.data(), &id), of("home", payee));
		assert_eq!(book.lines(&id), amounts());
	}
}

#[test]
fn a_bank_row_with_no_payee_of_its_own_uses_its_bills() {
	for (payee, costs, own) in [
		("", "payee", None),
		("Servicer", "Servicer", Some("Servicer")),
	] {
		let (book, id) = chosen(two(None, None, Some("payee")), 2 * TOTAL, payee);
		let expected = [of("home", costs), of("car", costs)].concat();
		assert_eq!(payees(book.data(), &id), expected);
		assert_eq!(book.lines(&id), [amounts(), amounts()].concat());
		let kept = book.row(&id).payee.as_ref();
		let kept = kept.map(|payee| book.data().payees[payee].name.as_str());
		assert_eq!(kept, own, "the row's own payee stays");
	}
	let (book, id) = chosen(two(None, None, Some("to-home")), 2 * TOTAL, "");
	let none = [of("home", "none"), of("car", "none")].concat();
	assert_eq!(payees(book.data(), &id), none);

	let ruled = || {
		let mut book = two(None, None, Some("payee"));
		add_rule_to_home(&mut book);
		book
	};
	let its_bills = [of("home", "payee"), of("car", "payee")].concat();
	for (book, id) in [
		chosen(ruled(), 2 * TOTAL, ""),
		linked(ruled(), "both", 2 * TOTAL, None),
	] {
		assert_eq!(payees(book.data(), &id), its_bills);
	}
}

#[test]
fn each_loan_a_bill_pays_gives_its_own_lender() {
	let (first, second) = (Some("Harbor Home Loans"), Some("Tidewater Auto"));
	for (home, car, payee, costs) in [
		(first, second, None, ["Harbor Home Loans", "Tidewater Auto"]),
		(
			first,
			second,
			Some("payee"),
			["Harbor Home Loans", "Tidewater Auto"],
		),
		(first, None, Some("payee"), ["Harbor Home Loans", "payee"]),
		(first, None, None, ["Harbor Home Loans", "none"]),
		(None, second, Some("to-home"), ["none", "Tidewater Auto"]),
	] {
		for (book, id) in paid(|| two(home, car, payee), "both", 2 * TOTAL) {
			let expected = [of("home", costs[0]), of("car", costs[1])].concat();
			assert_eq!(payees(book.data(), &id), expected);
			assert_eq!(book.lines(&id), [amounts(), amounts()].concat());
		}
	}
}

#[test]
fn a_lender_two_payees_are_named_for_is_the_one_move_money_uses() {
	let book = || {
		let mut book = home(Some("Payee"));
		book.found(|data| {
			let mut twin = data.payees[&PayeeId::new("payee")].clone();
			twin.id = PayeeId::new("twin");
			vec![Row::Payee(twin)]
		});
		book
	};
	let mut by_hand = book();
	let recorded = recorded(&mut by_hand, "home", "2027-01-01");
	let of_interest = |book: &Book, id: &TransactionId| {
		let lines = transactions::children(book.data(), id);
		let interest = CategoryId::new("interest");
		let mut lines = lines.into_iter();
		let line = lines.find(|line| line.category.as_ref() == Some(&interest));
		line.unwrap().payee.clone()
	};
	let expected = of_interest(&by_hand, &recorded);
	assert_eq!(expected, Some(PayeeId::new("payee")));
	for (book, id) in paid(book, "home", TOTAL) {
		assert_eq!(of_interest(&book, &id), expected);
	}
}

/// A budget with one loan and a payment to it that its bill made.
fn paid_in_a_session(root: &TempDir) -> (NativeSession, TransactionId) {
	let budget = NewBudget {
		name: "Household".to_owned(),
		format: NumberFormat {
			currency: Some("USD".to_owned()),
			style: NumberStyle::CommaDot,
			hide_decimals: false,
			symbol_first: true,
			symbol_space: false,
		},
		retirement_401k: false,
		hsa: false,
		accounts: [
			("Checking", NewAccountKind::Checking, 500_000),
			("Mortgage", NewAccountKind::Loan, 30_000_000),
		]
		.map(|(name, kind, balance)| NewAccount {
			name: name.to_owned(),
			kind,
			starting_balance: cents(balance),
			loan: None,
		})
		.to_vec(),
	};
	let options = SessionOptions {
		today: Some(day("2027-01-01")),
		..SessionOptions::default()
	};
	let mut session =
		NativeSession::create_budget(&root.path().join("made"), &budget, options).unwrap();
	let data = session.data().unwrap().clone();
	let account = |name: &str| {
		let mut accounts = data.accounts.values();
		accounts.find(|row| row.name == name).unwrap().id.clone()
	};
	let loan = account("Mortgage");
	let to_loan = transactions::transfer_payee(&data, &loan);
	let envelope = |name: &str| {
		let mut envelopes = data.categories.values();
		envelopes.find(|row| row.name == name).unwrap().id.clone()
	};
	let (principal, interest) = (envelope("Miscellaneous"), envelope("Home Maintenance"));
	let setup = vec![
		Row::AccountMeta(AccountMetaRow {
			account: loan.clone(),
			meta: AccountMeta {
				lender: Some("Harbor Home Loans".to_owned()),
				..data.account_meta.get(&loan).cloned().unwrap_or_default()
			},
		}),
		Row::CategoryMeta(CategoryMetaRow {
			category: principal.clone(),
			meta: CategoryMeta {
				kind: Some(CategoryKind::DebtPrincipal),
				tax_bucket: None,
				archived_on: None,
			},
		}),
	];
	session
		.perform(&move |_: &BudgetData| Ok(setup.clone()))
		.unwrap();
	let to_home = Bill {
		account: Some(account("Checking")),
		payee: to_loan.clone(),
		category: Some(principal.clone()),
		..bill(exact(-TOTAL), monthly("2027-01-01"))
	};
	let id = ScheduleId::new(veritas_actual::new_id());
	let added = id.clone();
	session
		.perform(&move |data: &BudgetData| {
			bills::create_bill(data, &added, &to_home, day("2027-01-01"))
		})
		.unwrap();
	let (data, today) = (session.data().unwrap(), day("2027-01-01"));
	let linked = LinkedRows::new(data);
	let due = veritas_rules::due_dates(data, &linked, &id, today, today).unwrap();
	let showed = due[0].left;
	let part = |amount: i64, category: &CategoryId, part: Option<LoanPart>| PaidLine {
		amount: cents(-amount),
		payee: to_loan.clone().filter(|_| part.is_none()),
		category: Some(category.clone()),
		notes: None,
		loan: Some(loan.clone()),
		part,
		estimate: false,
	};
	let request = PayRequest {
		occurrence: day("2027-01-01"),
		showed,
		amount: cents(-TOTAL),
		date: day("2027-01-01"),
		rest: ThatsAll,
		lines: Some(vec![
			part(112_500, &interest, Some(LoanPart::Interest)),
			part(91_500, &principal, None),
		]),
		sides: Sides::new(),
	};
	session
		.perform(&move |data: &BudgetData| {
			bills::pay_bill(data, &id, &request, false, day("2027-01-01"), 1.0)
		})
		.unwrap();
	let paid = session.data().unwrap().bill_payments.keys().next();
	let paid = paid.unwrap().clone();
	(session, paid)
}

#[test]
fn the_lender_comes_back_from_actual_on_the_same_line() {
	let root = TempDir::new("loan-line-payees");
	let (mut session, id) = paid_in_a_session(&root);
	let original = session.data().unwrap().clone();
	let names: Vec<_> = payees(&original, &id)
		.into_iter()
		.map(|(_, payee)| payee)
		.collect();
	assert_eq!(names[0], "Harbor Home Loans");

	let zip = root.path().join("out.zip");
	let findings = session.export_actual_zip(&zip).unwrap();
	assert!(findings.is_clean(), "{findings:?}");
	let options = SessionOptions::default();
	let back = NativeSession::import_actual_zip(&zip, &root.path().join("back"), options).unwrap();
	let back = back.data().unwrap();
	assert_eq!(back.transactions, original.transactions);
	assert_eq!(back.payees, original.payees);
	assert_eq!(back.loan_payment_parts, original.loan_payment_parts);
}
