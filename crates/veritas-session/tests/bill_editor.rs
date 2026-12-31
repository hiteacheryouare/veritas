//! docs/finance/bills.md BL-9: what the bill editor shows and what it saves.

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

use book::{Book, Lent, about, add_loan, bill, cents, day, exact, monthly};
use proptest::prelude::*;
use veritas_domain::{
	AccountId, AccountLabel, AccountMeta, BudgetData, CategoryId, CivilDate, CoreError, Filing,
	PayeeId, Row, ScheduleId,
};
use veritas_rules::Rest::StillDue;
use veritas_rules::{
	Bill, BillAmount, BillDate, EnvelopeChoice, Happens, Parties, Party, bill_from_schedule,
};
use veritas_session::bill_editor::{self, Editing, Form, NextParts, SplitPreview};
use veritas_session::filing;

const TODAY: &str = "2027-03-01";
const MARCH: &str = "2027-03-31";

fn labelled(label: AccountLabel, rate_bps: Option<i64>) -> Lent {
	Lent {
		meta: AccountMeta {
			label: Some(label.code().to_owned()),
			..AccountMeta::default()
		},
		rate_bps,
	}
}

fn household(data: &mut BudgetData) {
	add_loan(
		data,
		"student",
		1_482_000,
		labelled(AccountLabel::StudentLoan, Some(600)),
	);
	add_loan(
		data,
		"car",
		900_000,
		labelled(AccountLabel::AutoLoan, Some(500)),
	);
	add_loan(data, "brokerage", -5_000_000, Lent::default());
	add_loan(data, "joint", -400_000, Lent::default());
	data.accounts
		.get_mut(&AccountId::new("joint"))
		.unwrap()
		.off_budget = false;
	let mut water = data.payees[&PayeeId::new("payee")].clone();
	for id in ["water", "roofing"] {
		water.id = PayeeId::new(id);
		data.payees.insert(water.id.clone(), water.clone());
		data.payee_mapping
			.insert(water.id.clone(), water.id.clone());
	}
}

fn account(id: &str) -> Option<Party> {
	Some(Party::Account(AccountId::new(id)))
}

fn payee(id: &str) -> Option<Party> {
	Some(Party::Payee(PayeeId::new(id)))
}

fn parties(happens: Happens, from: Option<Party>, to: Option<Party>) -> Parties {
	Parties { happens, from, to }
}

/// The loan's payment, entered by hand and kept on the loan's side.
fn kept_on_loan(amount: BillAmount) -> Bill {
	Bill {
		account: Some(AccountId::new("student")),
		payee: Some(PayeeId::new("to-checking")),
		category: None,
		..bill(amount, monthly("2027-01-15"))
	}
}

fn student() -> Book {
	student_with(household)
}

fn student_with(change: impl FnOnce(&mut BudgetData)) -> Book {
	let mut book = Book::with(TODAY, change);
	book.add_since("2027-01-02", "s", &kept_on_loan(exact(32_000)));
	book
}

fn one_time(account: &str, payee: &str, amount: i64, category: Option<&str>) -> Bill {
	Bill {
		account: Some(AccountId::new(account)),
		payee: Some(PayeeId::new(payee)),
		category: category.map(CategoryId::new),
		..bill(exact(amount), BillDate::Once(day("2027-03-20")))
	}
}

/// The editor, open on one item.
#[derive(Clone)]
struct Open {
	id: Option<ScheduleId>,
	bill: Bill,
	parties: Parties,
	filed_as: Option<Filing>,
	splits: bool,
}

impl Open {
	fn on(book: &Book, id: &str) -> Self {
		let (id, bill) = (ScheduleId::new(id), stored(book, id));
		let mut open = Open {
			parties: bill.parties(Filing::Bill, book.data()),
			id: Some(id),
			bill,
			filed_as: None,
			splits: false,
		};
		open.parties = open.form_from(book, None).parties;
		open
	}

	fn new(book: &Book, filing: Filing) -> Self {
		let mut open = Open {
			id: None,
			bill: Bill {
				payee: None,
				account: None,
				category: None,
				..bill(exact(0), monthly("2027-03-10"))
			},
			parties: parties(Happens::PaySomeone, None, None),
			filed_as: Some(filing),
			splits: false,
		};
		open.parties = open.form_from(book, None).parties;
		open
	}

	fn editing<'a>(&'a self, parties: Option<&'a Parties>) -> Editing<'a> {
		Editing {
			id: self.id.as_ref(),
			bill: &self.bill,
			parties,
			filed_as: self.filed_as,
			splits_interest: self.splits,
		}
	}

	fn form_from(&self, book: &Book, parties: Option<&Parties>) -> Form {
		bill_editor::form(book.data(), self.editing(parties), book.today).unwrap()
	}

	fn form(&self, book: &Book) -> Form {
		self.form_from(book, Some(&self.parties))
	}

	fn amount(mut self, amount: BillAmount) -> Self {
		self.bill.amount = amount;
		self
	}

	fn from(mut self, party: Option<Party>) -> Self {
		self.parties.from = party;
		self
	}

	fn to(mut self, party: Option<Party>) -> Self {
		self.parties.to = party;
		self
	}

	fn switch(mut self, happens: Happens) -> Self {
		self.parties = self.parties.switched(happens);
		self
	}

	fn envelope(mut self, category: Option<&str>) -> Self {
		self.bill.category = category.map(CategoryId::new);
		self
	}

	fn rows(&self, data: &BudgetData, today: CivilDate) -> Result<Vec<Row>, CoreError> {
		let new = ScheduleId::new("new");
		let saved = bill_editor::save(data, &new, self.editing(Some(&self.parties)), today)?;
		let id = self.id.as_ref().unwrap_or(&new);
		let mut rows = saved.rows;
		rows.extend(filing::editor_rows(
			data,
			id,
			&saved.bill,
			saved.filed_as,
			None,
			today,
		)?);
		Ok(rows)
	}

	fn save(&self, book: &mut Book) -> Result<(), CoreError> {
		book.act(|data, today, _| self.rows(data, today))
	}

	fn refused(&self, book: &mut Book) -> String {
		let before = book.data().clone();
		let Err(CoreError::Invalid(message)) = self.save(book) else {
			panic!("saved");
		};
		assert_eq!(*book.data(), before);
		message
	}
}

fn stored(book: &Book, id: &str) -> Bill {
	let data = book.data();
	let schedule = &data.schedules[&ScheduleId::new(id)];
	bill_from_schedule(schedule, &data.rules[&schedule.rule], data)
		.unwrap()
		.bill
}

fn sides(book: &Book, id: &str) -> (String, String, i64) {
	let bill = stored(book, id);
	(
		bill.account.map(|id| id.to_string()).unwrap_or_default(),
		bill.payee.map(|id| id.to_string()).unwrap_or_default(),
		bill.amount.posted().minor(),
	)
}

fn is(book: &Book, id: &str, account: &str, payee: &str, amount: i64) {
	assert_eq!(
		sides(book, id),
		(account.to_owned(), payee.to_owned(), amount)
	);
}

fn filed(book: &Book, id: &str) -> Filing {
	let linked = veritas_rules::LinkedRows::new(book.data());
	filing::filing(book.data(), &linked, &ScheduleId::new(id), book.today).unwrap()
}

#[test]
fn a_loan_payment_kept_on_the_loan_shows_who_is_paid_and_who_pays() {
	let mut book = student();
	let open = Open::on(&book, "s");
	assert_eq!(
		open.parties,
		parties(Happens::PaySomeone, account("checking"), account("student"))
	);
	let form = open.form(&book);
	assert_eq!(form.filing, Filing::Bill);
	assert_eq!(form.filings, [Filing::Bill, Filing::Scheduled]);
	assert_eq!(form.envelopes, EnvelopeChoice::Hidden);
	assert_eq!(form.loan, None);
	assert_eq!(book.left("s", MARCH), 96_000);

	let before = book.data().clone();
	open.save(&mut book).unwrap();
	assert_eq!(*book.data(), before);
}

#[test]
fn a_payment_kept_on_the_loan_takes_a_new_amount_above_zero() {
	let mut book = student();
	Open::on(&book, "s")
		.amount(exact(35_000))
		.save(&mut book)
		.unwrap();
	is(&book, "s", "student", "to-checking", 35_000);
	assert_eq!(book.next("s"), "2027-01-15");

	let none = Open::on(&book, "s").amount(exact(0));
	assert_eq!(none.refused(&mut book), "Enter an amount above zero.");
}

#[test]
fn another_account_to_pay_from_keeps_the_dates_and_another_loan_starts_again() {
	let mut book = student();
	Open::on(&book, "s")
		.from(account("joint"))
		.save(&mut book)
		.unwrap();
	is(&book, "s", "student", "to-joint", 32_000);
	assert_eq!(book.next("s"), "2027-01-15");

	let mut book = student();
	Open::on(&book, "s")
		.to(account("car"))
		.save(&mut book)
		.unwrap();
	is(&book, "s", "car", "to-checking", 32_000);
	assert_eq!(book.next("s"), "2027-03-15");
	assert_eq!(book.left("s", MARCH), 32_000);
}

#[test]
fn paying_someone_who_isnt_an_account_moves_the_bill_to_the_account_that_pays() {
	let mut book = student();
	Open::on(&book, "s")
		.to(payee("water"))
		.envelope(Some("bills"))
		.save(&mut book)
		.unwrap();
	is(&book, "s", "checking", "water", -32_000);
	assert_eq!(book.next("s"), "2027-03-15");
	assert_eq!(stored(&book, "s").category, Some(CategoryId::new("bills")));
}

#[test]
fn a_switch_between_paying_and_getting_paid_turns_the_amount_and_drops_the_envelope() {
	let mut book = Book::with(TODAY, household);
	book.add(
		"roof",
		&one_time("checking", "roofing", -50_000, Some("bills")),
	);
	let open = Open::on(&book, "roof").switch(Happens::GetPaid);
	assert_eq!(
		open.parties,
		parties(Happens::GetPaid, payee("roofing"), account("checking"))
	);
	let form = open.form(&book);
	assert!(form.drops_envelope);
	assert_eq!(form.envelopes, EnvelopeChoice::All);
	assert_eq!(form.filings, [Filing::Paycheck, Filing::Scheduled]);
	open.envelope(None).save(&mut book).unwrap();
	is(&book, "roof", "checking", "roofing", 50_000);
	assert_eq!(stored(&book, "roof").category, None);
	assert_eq!(book.next("roof"), "2027-03-20");

	let back = Open::on(&book, "roof").switch(Happens::PaySomeone);
	back.save(&mut book).unwrap();
	is(&book, "roof", "checking", "roofing", -50_000);
}

#[test]
fn moving_money_keeps_the_account_already_there() {
	for (to, envelopes) in [
		("savings", EnvelopeChoice::Hidden),
		("brokerage", EnvelopeChoice::NoIncome),
	] {
		let mut book = Book::with(TODAY, household);
		book.add(
			"roof",
			&one_time("checking", "roofing", -50_000, Some("bills")),
		);
		let open = Open::on(&book, "roof").switch(Happens::MoveMoney);
		assert_eq!(
			open.parties,
			parties(Happens::MoveMoney, account("checking"), None)
		);
		assert_eq!(open.form(&book).parties, open.parties);
		assert_eq!(open.refused(&mut book), "Choose two different accounts.");
		assert_eq!(
			open.clone().to(account("checking")).refused(&mut book),
			"Choose two different accounts."
		);

		let open = open.to(account(to));
		assert_eq!(open.form(&book).envelopes, envelopes);
		open.save(&mut book).unwrap();
		is(&book, "roof", "checking", &format!("to-{to}"), -50_000);
		assert_eq!(book.next("roof"), "2027-03-20");
		let kept = (envelopes != EnvelopeChoice::Hidden).then(|| CategoryId::new("bills"));
		assert_eq!(stored(&book, "roof").category, kept);
	}
}

#[test]
fn a_move_already_kept_off_budget_stays_there() {
	let mut book = Book::with(TODAY, household);
	book.add("m", &one_time("brokerage", "to-checking", -10_000, None));
	let open = Open::on(&book, "m");
	assert_eq!(
		open.parties,
		parties(
			Happens::MoveMoney,
			account("brokerage"),
			account("checking")
		)
	);
	let before = book.data().clone();
	open.save(&mut book).unwrap();
	assert_eq!(*book.data(), before);
	open.amount(exact(12_000)).save(&mut book).unwrap();
	is(&book, "m", "brokerage", "to-checking", -12_000);
}

#[test]
fn a_new_move_is_kept_on_the_side_that_has_an_envelope() {
	for (from, to, account_kept, payee_kept, amount) in [
		("brokerage", "checking", "checking", "to-brokerage", 10_000),
		("checking", "brokerage", "checking", "to-brokerage", -10_000),
		("checking", "savings", "checking", "to-savings", -10_000),
		("brokerage", "student", "brokerage", "to-student", -10_000),
	] {
		let mut book = Book::with(TODAY, household);
		let open = Open::new(&book, Filing::Scheduled)
			.switch(Happens::MoveMoney)
			.from(account(from))
			.to(account(to))
			.amount(exact(10_000));
		open.save(&mut book).unwrap();
		is(&book, "new", account_kept, payee_kept, amount);
		assert_eq!(filed(&book, "new"), Filing::Scheduled);
	}
}

/// Fred, 2026-12-31: a move whose own account would leave the budget is kept
/// on the other side, so its envelope can be chosen.
#[test]
fn a_move_that_starts_outside_the_budget_is_turned_to_the_budgets_side() {
	let mut book = Book::with(TODAY, household);
	let moved = Bill {
		date: monthly("2027-01-15"),
		..one_time("checking", "to-savings", -10_000, None)
	};
	book.add_since("2027-01-02", "m", &moved);
	let open = Open::on(&book, "m").from(account("brokerage"));
	let form = open.form(&book);
	assert!(form.drops_envelope);
	assert_eq!(form.envelopes, EnvelopeChoice::All);
	assert_eq!(
		open.clone().from(account("student")).form(&book).envelopes,
		EnvelopeChoice::NoIncome,
		"money from a loan is never income"
	);
	open.envelope(Some("pay")).save(&mut book).unwrap();
	is(&book, "m", "savings", "to-brokerage", 10_000);
	assert_eq!(book.next("m"), "2027-03-15");
}

#[test]
fn a_switch_away_from_moving_money_keeps_its_dates_until_the_account_changes() {
	let start = |from: &str| {
		let mut book = Book::with(TODAY, household);
		let moved = Bill {
			date: monthly("2027-01-15"),
			..one_time("checking", "to-brokerage", 10_000, Some("pay"))
		};
		book.add_since("2027-01-02", "m", &moved);
		book.act(|data, today, _| {
			filing::file_schedule(data, &ScheduleId::new("m"), Filing::Scheduled, today)
		})
		.unwrap();
		let open = Open::on(&book, "m")
			.switch(Happens::PaySomeone)
			.from(account(from))
			.to(payee("water"));
		open.save(&mut book).unwrap();
		book
	};
	let book = start("brokerage");
	is(&book, "m", "brokerage", "water", -10_000);
	assert_eq!(book.next("m"), "2027-01-15");
	assert_eq!(filed(&book, "m"), Filing::Scheduled);

	let book = start("checking");
	is(&book, "m", "checking", "water", -10_000);
	assert_eq!(book.next("m"), "2027-03-15");
	assert_eq!(
		filed(&book, "m"),
		Filing::Scheduled,
		"a repeating payment would be a bill by default"
	);
}

#[test]
fn an_edit_never_changes_the_type() {
	let mut book = Book::with(TODAY, household);
	book.add("water", &bill(exact(-4_000), monthly("2027-03-10")));
	assert_eq!(filed(&book, "water"), Filing::Bill);
	let savings = Open::on(&book, "water").to(account("savings"));
	assert_eq!(savings.form(&book).envelopes, EnvelopeChoice::Hidden);
	savings.save(&mut book).unwrap();
	is(&book, "water", "checking", "to-savings", -4_000);
	assert_eq!(filed(&book, "water"), Filing::Bill);
	assert_eq!(
		stored(&book, "water").category,
		Some(CategoryId::new("bills")),
		"an envelope with no row to show it is left as it is"
	);

	book.add("pay", &bill(exact(200_000), monthly("2027-03-10")));
	let outside = Open::on(&book, "pay").to(account("brokerage"));
	let form = outside.form(&book);
	assert_eq!(form.filing, Filing::Paycheck);
	assert_eq!(
		form.filings,
		[Filing::Bill, Filing::Paycheck, Filing::Scheduled]
	);
	assert_eq!(
		outside.refused(&mut book),
		"Only money coming in can be a paycheck. File this as a bill or a scheduled transaction."
	);
}

#[test]
fn a_new_paycheck_or_match_goes_into_its_account() {
	let mut book = Book::with(TODAY, household);
	let open = Open::new(&book, Filing::Paycheck);
	assert_eq!(open.parties, parties(Happens::GetPaid, None, None));
	open.from(payee("payee"))
		.to(account("checking"))
		.amount(exact(200_000))
		.envelope(Some("pay"))
		.save(&mut book)
		.unwrap();
	is(&book, "new", "checking", "payee", 200_000);
	assert_eq!(filed(&book, "new"), Filing::Paycheck);

	let mut book = Book::with(TODAY, household);
	book.add("match", &{
		Bill {
			account: Some(AccountId::new("brokerage")),
			category: None,
			..bill(exact(15_000), monthly("2027-03-10"))
		}
	});
	book.act(|data, today, _| {
		filing::file_schedule(data, &ScheduleId::new("match"), Filing::Bill, today)
	})
	.unwrap();
	let open = Open::on(&book, "match");
	assert_eq!(
		open.parties,
		parties(Happens::GetPaid, payee("payee"), account("brokerage"))
	);
	assert_eq!(open.form(&book).envelopes, EnvelopeChoice::Hidden);
}

#[test]
fn an_estimate_says_what_a_post_adds() {
	let book = student();
	let open = Open::on(&book, "s");
	let adds = |amount| open.clone().amount(amount).form(&book).adds;
	assert_eq!(adds(about(-8_000)), cents(8_000));
	assert_eq!(
		adds(BillAmount::Between(cents(8_000), cents(9_001))),
		cents(8_501)
	);
}

fn offered(book: &Book) -> Option<SplitPreview> {
	Open::on(book, "s").form(book).split
}

#[test]
fn splitting_off_the_interest_turns_the_payment_around_and_keeps_its_dates() {
	let mut book = student();
	assert_eq!(
		offered(&book),
		Some(SplitPreview {
			whole: cents(32_000),
			next: Some(NextParts {
				interest: cents(7_410),
				escrow: cents(0),
				principal: cents(24_590),
			}),
			asks: true,
		})
	);
	let mut open = Open::on(&book, "s");
	open.splits = true;
	assert_eq!(
		open.refused(&mut book),
		"Choose a debt paydown envelope for the principal."
	);
	assert_eq!(
		open.clone().envelope(Some("bills")).refused(&mut book),
		"Put the principal in a debt paydown envelope."
	);
	open.envelope(Some("principal")).save(&mut book).unwrap();
	is(&book, "s", "checking", "to-student", -32_000);
	assert_eq!(book.next("s"), "2027-01-15");
	assert_eq!(book.left("s", MARCH), 96_000);
	assert_eq!(filed(&book, "s"), Filing::Bill);
	let form = Open::on(&book, "s").form(&book);
	assert_eq!(form.split, None);
	assert_eq!(form.loan, Some(AccountId::new("student")));

	let owed = |book: &Book| {
		veritas_session::loans::balance_on(book.data(), &AccountId::new("student"), day(MARCH))
			.unwrap()
			.minor()
	};
	let undone = {
		let mut undone = student();
		let mut open = Open::on(&undone, "s").envelope(Some("principal"));
		open.splits = true;
		let before = undone.data().clone();
		open.save(&mut undone).unwrap();
		undone.bus.undo().unwrap();
		(before, undone.data().clone())
	};
	assert_eq!(undone.0, undone.1);

	let request = veritas_rules::PayRequest {
		occurrence: day("2027-01-15"),
		showed: book.due("s", TODAY)[0].left,
		amount: cents(-32_000),
		date: day("2027-01-15"),
		rest: StillDue,
		lines: Some(vec![
			part(7_410, "interest", Some(veritas_domain::LoanPart::Interest)),
			part(24_590, "principal", None),
		]),
		sides: veritas_rules::Sides::new(),
	};
	book.send("s", &request).unwrap();
	assert_eq!(owed(&book), -1_457_410);
	assert_eq!(book.left("s", MARCH), 64_000);
}

fn part(
	amount: i64,
	category: &str,
	part: Option<veritas_domain::LoanPart>,
) -> veritas_rules::PaidLine {
	veritas_rules::PaidLine {
		amount: cents(-amount),
		payee: part.is_none().then(|| PayeeId::new("to-student")),
		category: Some(CategoryId::new(category)),
		notes: None,
		loan: Some(AccountId::new("student")),
		part,
		estimate: false,
	}
}

#[test]
fn the_split_follows_the_amount_and_goes_when_the_accounts_change() {
	let book = student();
	let open = Open::on(&book, "s");
	let next = open.clone().amount(exact(40_000)).form(&book).split;
	assert_eq!(next.unwrap().next.unwrap().principal, cents(32_590));
	let joint = open.clone().from(account("joint"));
	assert_eq!(joint.form(&book).split, None);
	assert_eq!(
		joint.from(account("checking")).form(&book).split,
		offered(&book)
	);
}

#[test]
fn nothing_is_worked_out_about_the_split_until_there_is_an_amount() {
	let book = student();
	let split = Open::on(&book, "s").amount(exact(0)).form(&book).split;
	let split = split.expect("it's still a payment on the loan's side");
	assert_eq!(
		(split.whole, split.next, split.asks),
		(cents(0), None, false)
	);
}

#[test]
fn the_split_can_change_the_amount_and_the_date_with_it() {
	let mut book = student();
	let mut open = Open::on(&book, "s")
		.amount(BillAmount::Between(cents(30_000), cents(34_000)))
		.envelope(Some("principal"));
	open.splits = true;
	open.bill.date = monthly("2027-01-20");
	open.save(&mut book).unwrap();
	assert_eq!(
		stored(&book, "s").amount,
		BillAmount::Between(cents(-30_000), cents(-34_000))
	);
	assert_eq!(book.next("s"), "2027-03-20");
}

#[test]
fn the_split_is_offered_only_where_it_can_be_made() {
	let with = |change: &dyn Fn(&mut BudgetData)| {
		offered(&student_with(|data| {
			household(data);
			change(data);
		}))
	};
	let student_loan = AccountId::new("student");
	assert!(with(&|_| {}).is_some());
	let relabel = |data: &mut BudgetData, label: AccountLabel, rate: Option<i64>| {
		data.account_rates.clear();
		if let Some(bps) = rate {
			let rate = veritas_domain::AccountRate::first(student_loan.clone(), bps * 10_000);
			data.account_rates.insert(rate.key(), rate);
		}
		data.account_meta.get_mut(&student_loan).unwrap().label = Some(label.code().to_owned());
	};

	let no_rate = with(&|data| relabel(data, AccountLabel::StudentLoan, None)).unwrap();
	assert_eq!((no_rate.next, no_rate.asks), (None, true));
	assert_eq!(
		with(&|data| relabel(data, AccountLabel::StudentLoan, Some(0))),
		None,
		"nothing to split"
	);
	assert!(with(&|data| relabel(data, AccountLabel::Mortgage, Some(0))).is_some());
	let unread = with(&|data| relabel(data, AccountLabel::Mortgage, Some(600))).unwrap();
	assert_eq!((unread.next, unread.asks), (None, true));
	assert_eq!(
		with(&|data| relabel(data, AccountLabel::CreditCard, Some(600))),
		None
	);
	assert_eq!(
		with(&|data| {
			let start = data
				.transactions
				.values_mut()
				.find(|row| row.account == student_loan);
			start.unwrap().amount = cents(0);
		}),
		None,
		"nothing is owed"
	);
	for closed in ["student", "checking"] {
		assert_eq!(
			with(&|data| {
				let account = data.accounts.get_mut(&AccountId::new(closed));
				account.unwrap().closed = true;
			}),
			None
		);
	}

	let mut book = student();
	book.act(|data, _, _| veritas_session::bills::end_bill(data, &ScheduleId::new("s"), true))
		.unwrap();
	assert_eq!(offered(&book), None);
}

const ACCOUNTS: [&str; 5] = ["checking", "savings", "brokerage", "student", "loan"];

fn any_bill() -> impl Strategy<Value = Bill> {
	let payees = prop::sample::select(vec![
		None,
		Some("payee"),
		Some("water"),
		Some("to-checking"),
		Some("to-savings"),
		Some("to-brokerage"),
		Some("to-student"),
	]);
	let accounts = prop::option::of(prop::sample::select(ACCOUNTS.to_vec()));
	let amounts = prop_oneof![
		(-90_000i64..90_000).prop_map(exact),
		(-90_000i64..90_000).prop_map(about),
		(
			1i64..40_000,
			40_001i64..90_000,
			any::<bool>(),
			any::<bool>()
		)
			.prop_map(|(low, high, first, second)| {
				let signed = |amount: i64, minus: bool| cents(if minus { -amount } else { amount });
				BillAmount::Between(signed(low, first), signed(high, second))
			}),
	];
	let categories = prop::option::of(prop::sample::select(vec!["bills", "pay", "principal"]));
	(payees, accounts, amounts, categories, any::<bool>()).prop_map(
		|(payee, account, amount, category, once)| Bill {
			payee: payee.map(PayeeId::new),
			account: account.map(AccountId::new),
			category: category.map(CategoryId::new),
			..bill(
				amount,
				if once {
					BillDate::Once(day("2027-03-20"))
				} else {
					monthly("2027-01-15")
				},
			)
		},
	)
}

fn own_account_only(bill: &Bill) -> bool {
	bill.account
		.as_ref()
		.zip(bill.payee.as_ref())
		.is_some_and(|(account, payee)| payee.as_str() == format!("to-{account}"))
}

proptest! {
	#![proptest_config(ProptestConfig { cases: 256, ..ProptestConfig::default() })]

	/// Rule 2, and the rows a save writes read back as the rows the person saw.
	#[test]
	fn saving_with_nothing_changed_writes_nothing(bill in any_bill(), scheduled in any::<bool>()) {
		prop_assume!(!own_account_only(&bill));
		let mut book = Book::with(TODAY, household);
		book.add_since("2027-01-02", "b", &bill);
		if scheduled {
			book.act(|data, today, _| {
				filing::file_schedule(data, &ScheduleId::new("b"), Filing::Scheduled, today)
			})
			.unwrap();
		}
		let mut open = Open::on(&book, "b");
		let before = book.data().clone();
		open.save(&mut book).unwrap();
		prop_assert_eq!(book.data(), &before);
		open.bill.amount = match open.bill.amount {
			BillAmount::Exact(amount) => exact(amount.minor().abs()),
			BillAmount::About(amount) => about(amount.minor().abs()),
			BillAmount::Between(low, high) => BillAmount::Between(
				cents(low.minor().abs()),
				cents(high.minor().abs()),
			),
		};
		open.save(&mut book).unwrap();
		prop_assert_eq!(book.data(), &before);
	}

	#[test]
	fn what_is_saved_reads_back_as_it_was_shown(
		bill in any_bill(),
		happens in prop::sample::select(vec![
			Happens::PaySomeone,
			Happens::GetPaid,
			Happens::MoveMoney,
		]),
		from in prop::sample::select(ACCOUNTS.to_vec()),
		to in prop::sample::select(ACCOUNTS.to_vec()),
	) {
		prop_assume!(!own_account_only(&bill) && from != to);
		let mut book = Book::with(TODAY, household);
		book.add_since("2027-01-02", "b", &bill);
		book.act(|data, today, _| {
			filing::file_schedule(data, &ScheduleId::new("b"), Filing::Scheduled, today)
		})
		.unwrap();
		let mut open = Open::on(&book, "b").switch(happens).amount(exact(7_000));
		match happens {
			Happens::PaySomeone => open = open.from(account(from)).to(payee("water")),
			Happens::GetPaid => open = open.from(payee("water")).to(account(to)),
			Happens::MoveMoney => open = open.from(account(from)).to(account(to)),
		}
		open.save(&mut book).unwrap();
		let again = Open::on(&book, "b");
		prop_assert_eq!(&again.parties, &open.parties);
		prop_assert_eq!(again.bill.amount.posted().minor().abs(), 7_000);
		prop_assert_eq!(filed(&book, "b"), Filing::Scheduled);
	}
}
