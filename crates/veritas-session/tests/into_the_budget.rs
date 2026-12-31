//! docs/finance/loans.md LN-17: money coming into the budget, and the
//! refinancing, selling and buying it is there for (LN-7, LN-8, LN-11 to LN-13).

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

use book::{Book, add_loan, cents, day};
use veritas_domain::{
	AccountId, AccountKind, AccountLabel, AccountMeta, BudgetData, CategoryId, CategoryKind,
	CategoryMeta, PayeeId, Row, Transaction, TransactionId, ValuationSource, YearMonth,
};
use veritas_providers::RowAction;
use veritas_reports::{Period, balance_sheet, cash_flow, classify, net_profit, owners_equity};
use veritas_rules::RuleBook;
use veritas_session::import::Choice;
use veritas_session::make_transfer::{linking_question, make_transfer};
use veritas_session::transactions::{self, Draft, Line};
use veritas_session::transfers::TransferPurpose::{Debt, Other, Savings};
use veritas_session::transfers::{Filed, transfer_question};
use veritas_session::valuations::{self, ValueEntry};

const TODAY: &str = "2027-03-31";

fn labelled(label: AccountLabel) -> AccountMeta {
	AccountMeta {
		label: Some(label.code().to_owned()),
		..AccountMeta::default()
	}
}

fn give_kind(data: &mut BudgetData, category: &str, kind: CategoryKind) {
	data.category_meta.insert(
		CategoryId::new(category),
		CategoryMeta {
			kind: Some(kind),
			tax_bucket: None,
			archived_on: None,
		},
	);
}

/// Checking, a house, two cars, a brokerage and three loans, all empty.
/// "dues" is the savings envelope, "principal" the debt paydown one.
fn household() -> Book {
	Book::with(TODAY, |data| {
		give_kind(data, "dues", CategoryKind::Savings);
		for (id, meta) in [
			("house", labelled(AccountLabel::House)),
			("car", labelled(AccountLabel::Vehicle)),
			("new-car", labelled(AccountLabel::Vehicle)),
			("brokerage", labelled(AccountLabel::Brokerage)),
			("mortgage", labelled(AccountLabel::Mortgage)),
			("old-loan", labelled(AccountLabel::Mortgage)),
			("new-loan", labelled(AccountLabel::Mortgage)),
		] {
			add_loan(data, id, 0, meta);
		}
	})
}

impl Book {
	fn record(&mut self, id: &str, date: &str, account: &str, lines: &[(&str, &str, i64)]) {
		let line = |&(to, category, amount): &(&str, &str, i64)| Line {
			id: None,
			amount: cents(amount),
			payee: Some(PayeeId::new(if to.is_empty() {
				"payee".to_owned()
			} else {
				format!("to-{to}")
			})),
			category: (!category.is_empty()).then(|| CategoryId::new(category)),
			notes: None,
		};
		let mut lines: Vec<Line> = lines.iter().map(line).collect();
		let amount = cents(lines.iter().map(|line| line.amount.minor()).sum());
		let only = (lines.len() == 1).then(|| lines.remove(0));
		let draft = Draft {
			id: Some(TransactionId::new(id)),
			account: AccountId::new(account),
			date: day(date),
			amount,
			payee: only.as_ref().and_then(|line| line.payee.clone()),
			category: only.and_then(|line| line.category),
			notes: None,
			cleared: false,
			splits: lines,
		};
		self.act(|data, _, clock| {
			transactions::add(data, &draft, &RuleBook::new(data), clock).map(|planned| planned.rows)
		})
		.unwrap();
	}

	fn value(&mut self, account: &str, date: &str, value: i64) {
		self.act(|data, today, _| {
			let entry = ValueEntry {
				account: AccountId::new(account),
				date: day(date),
				value: cents(value),
				source: ValuationSource::Manual,
				note: None,
			};
			valuations::set_value(data, &entry, today, 1)
		})
		.unwrap();
	}

	/// An amount already owed on a loan, or already worth something.
	fn opening_balance(&mut self, account: &str, amount: i64) {
		let id = TransactionId::new(format!("{account}-start"));
		self.act(|data, _, _| {
			Ok(vec![veritas_domain::Row::Transaction(Transaction {
				amount: cents(amount),
				..data.transactions[&id].clone()
			})])
		})
		.unwrap();
	}

	fn balance(&self, account: &str) -> i64 {
		classify(self.data())
			.rows()
			.iter()
			.filter(|row| row.account.as_str() == account)
			.map(|row| row.amount.minor())
			.sum()
	}

	fn category(&self, id: &str) -> Option<String> {
		self.row(&TransactionId::new(id))
			.category
			.as_ref()
			.map(ToString::to_string)
	}

	/// March's figures, after ST-3's four checks.
	fn march(&self) -> Figures {
		let data = self.data();
		let classification = classify(data);
		let period = Period::month(YearMonth::parse("2027-03").unwrap());
		let report = net_profit(data, &classification, period).unwrap();
		let sheet = balance_sheet(data, &classification, period.last()).unwrap();
		let equity = owners_equity(data, &classification, period).unwrap();
		let flow = cash_flow(data, &classification, period).unwrap();
		assert_eq!(
			sheet
				.total_assets
				.checked_sub(sheet.total_liabilities)
				.unwrap(),
			sheet.net_worth
		);
		assert_eq!(equity.net_income, report.net_profit);
		assert_eq!(equity.closing, sheet.net_worth);
		assert_eq!(equity.unexplained().unwrap(), cents(0));
		assert_eq!(flow.unexplained().unwrap(), cents(0));
		assert_eq!(report.unreviewed.total, cents(0));
		Figures {
			income: report.income.total.minor(),
			expenses: report.expenses.total.minor(),
			paydown: report.debt_paydown.total.minor(),
			savings: report.savings.total.minor(),
			value: equity.revaluations.total.minor(),
			worth: equity.closing.minor() - equity.opening.minor(),
			cash: report.net_cash_flow.total.minor(),
		}
	}
}

#[derive(Debug, Default, PartialEq)]
struct Figures {
	income: i64,
	expenses: i64,
	paydown: i64,
	savings: i64,
	/// Change in the value of what is owned.
	value: i64,
	/// Change in net worth.
	worth: i64,
	cash: i64,
}

#[test]
fn a_move_across_the_budgets_edge_asks_and_opens_on_what_it_knows() {
	let mut book = household();
	book.opening_balance("old-loan", -500_000);
	let ask = |from: &str, to: &str| {
		transfer_question(
			book.data(),
			&AccountId::new(from),
			&AccountId::new(to),
			None,
			day(TODAY),
		)
		.unwrap()
	};
	assert_eq!(ask("checking", "savings"), None);
	assert_eq!(ask("house", "old-loan"), None);
	for (from, to, incoming, answer, category, income) in [
		(
			"old-loan",
			"checking",
			true,
			Some(Debt),
			Some("principal"),
			false,
		),
		(
			"new-loan",
			"checking",
			true,
			Some(Debt),
			Some("principal"),
			false,
		),
		("house", "checking", true, Some(Savings), Some("dues"), true),
		("car", "checking", true, Some(Savings), Some("dues"), true),
		("brokerage", "checking", true, None, None, true),
		(
			"checking",
			"old-loan",
			false,
			Some(Debt),
			Some("principal"),
			true,
		),
		("checking", "house", false, None, None, true),
		("checking", "brokerage", false, None, None, true),
	] {
		let question = ask(from, to).unwrap();
		assert_eq!(question.incoming, incoming, "{from} to {to}");
		assert_eq!(question.answer, answer, "{from} to {to}");
		assert_eq!(
			question.category,
			category.map(CategoryId::new),
			"{from} to {to}"
		);
		assert_eq!(question.income_offered, income, "{from} to {to}");
		assert_eq!(question.leaves, None);
		assert_eq!(
			question.outside.as_str(),
			if incoming { from } else { to },
			"{from} to {to}"
		);
	}
}

#[test]
fn an_income_envelope_is_dropped_once_and_an_answer_already_given_is_kept() {
	let book = household();
	let ask = |from: &str, category: &str, answered: bool| {
		let question = transfer_question(
			book.data(),
			&AccountId::new(from),
			&AccountId::new("checking"),
			Some(Filed {
				category: &CategoryId::new(category),
				answered,
			}),
			day(TODAY),
		)
		.unwrap()
		.unwrap();
		(
			question.answer,
			question.category.map(|id| id.to_string()),
			question.leaves.map(|id| id.to_string()),
		)
	};
	let opens = |answer, category: &str, leaves: Option<&str>| {
		(
			Some(answer),
			Some(category.to_owned()),
			leaves.map(str::to_owned),
		)
	};
	assert_eq!(
		ask("house", "pay", false),
		opens(Savings, "dues", Some("pay"))
	);
	assert_eq!(ask("house", "pay", true), opens(Other, "pay", None));
	assert_eq!(ask("house", "bills", false), opens(Other, "bills", None));
	for answered in [false, true] {
		assert_eq!(
			ask("mortgage", "pay", answered),
			opens(Debt, "principal", Some("pay"))
		);
	}
	assert_eq!(ask("mortgage", "bills", true), opens(Other, "bills", None));
	assert_eq!(ask("brokerage", "pay", false), opens(Other, "pay", None));
	assert_eq!(ask("brokerage", "dues", true), opens(Savings, "dues", None));
	assert_eq!(
		ask("mortgage", "dues", true),
		opens(Savings, "dues", None),
		"an answer is changed by the person only"
	);
}

#[test]
fn several_envelopes_of_a_kind_or_none_leave_the_envelope_to_the_person() {
	let ask = |book: &Book| {
		let question = transfer_question(
			book.data(),
			&AccountId::new("mortgage"),
			&AccountId::new("checking"),
			None,
			day(TODAY),
		)
		.unwrap()
		.unwrap();
		(question.answer, question.category)
	};
	let several = Book::with(TODAY, |data| {
		add_loan(data, "mortgage", 100, labelled(AccountLabel::Mortgage));
		give_kind(data, "escrow", CategoryKind::DebtPrincipal);
	});
	assert_eq!(ask(&several), (Some(Debt), None));
	let none = Book::with(TODAY, |data| {
		add_loan(data, "mortgage", 100, labelled(AccountLabel::Mortgage));
		data.category_meta.clear();
	});
	assert_eq!(ask(&none), (Some(Debt), None));
}

fn deposit(from: &str, category: &str) -> (Book, [TransactionId; 2]) {
	let mut book = household();
	book.record("out", "2027-03-10", from, &[("", "", -250_000)]);
	book.record("in", "2027-03-11", "checking", &[("", category, 250_000)]);
	(book, [TransactionId::new("in"), TransactionId::new("out")])
}

#[test]
fn make_transfer_asks_about_money_coming_in_and_drops_income_from_a_house_or_loan() {
	for (from, filed, kept) in [
		("house", "pay", Some("dues")),
		("car", "pay", Some("dues")),
		("house", "bills", Some("bills")),
		("mortgage", "pay", Some("principal")),
		("mortgage", "", Some("principal")),
		("mortgage", "bills", Some("bills")),
		("brokerage", "pay", Some("pay")),
		("brokerage", "", None),
	] {
		let (mut book, ids) = deposit(from, filed);
		let question = linking_question(book.data(), &ids, day(TODAY)).unwrap();
		assert_eq!(
			question.unwrap().category,
			kept.map(CategoryId::new),
			"{from}, {filed}"
		);
		book.act(|data, today, _| make_transfer(data, &ids, None, today))
			.unwrap();
		assert_eq!(book.category("in").as_deref(), kept, "{from}, {filed}");
		assert_eq!(book.category("out"), None);
		book.undo();
		assert_eq!(
			book.category("in").as_deref(),
			Some(filed).filter(|f| !f.is_empty())
		);
	}
}

#[test]
fn make_transfer_takes_the_envelope_the_person_picks_but_never_income_for_a_loan() {
	let (mut book, ids) = deposit("house", "pay");
	let pay = CategoryId::new("pay");
	book.act(|data, today, _| make_transfer(data, &ids, Some(&pay), today))
		.unwrap();
	assert_eq!(book.category("in").as_deref(), Some("pay"), "their choice");

	let (mut book, ids) = deposit("mortgage", "bills");
	assert!(
		book.act(|data, today, _| make_transfer(data, &ids, Some(&pay), today))
			.is_err()
	);
	assert_eq!(book.category("in").as_deref(), Some("bills"));
	assert!(
		book.act(|data, today, _| {
			make_transfer(data, &ids, Some(&CategoryId::new("gone")), today)
		})
		.is_err()
	);
}

#[test]
fn make_transfer_asks_nothing_when_money_leaves_the_budget() {
	let mut book = household();
	book.record("in", "2027-03-10", "house", &[("", "", 250_000)]);
	book.record("out", "2027-03-11", "checking", &[("", "bills", -250_000)]);
	let ids = [TransactionId::new("out"), TransactionId::new("in")];
	assert_eq!(
		linking_question(book.data(), &ids, day(TODAY)).unwrap(),
		None
	);
	book.act(|data, today, _| make_transfer(data, &ids, None, today))
		.unwrap();
	assert_eq!(book.category("out").as_deref(), Some("bills"));
}

#[test]
fn an_envelope_chosen_from_the_outside_account_lands_on_the_budget_side() {
	let mut book = household();
	let inside = |book: &Book| -> Vec<(i64, Option<String>)> {
		let mut rows: Vec<_> = book
			.data()
			.transactions
			.values()
			.filter(|row| !row.tombstone && row.account.as_str() == "checking")
			.map(|row| {
				(
					row.amount.minor(),
					row.category.as_ref().map(ToString::to_string),
				)
			})
			.collect();
		rows.sort();
		rows
	};
	book.record(
		"in",
		"2027-03-10",
		"house",
		&[("checking", "dues", -250_000)],
	);
	assert_eq!(book.category("in"), None);
	assert_eq!(inside(&book), [(250_000, Some("dues".to_owned()))]);

	let id = TransactionId::new("in");
	let save = |book: &mut Book, category: Option<&str>| {
		book.act(|data, _, clock| {
			let mut draft = transactions::draft_of(data, &id)?;
			draft.category = category.map(CategoryId::new);
			transactions::edit(data, &id, &draft, None, clock)
		})
		.unwrap();
	};
	save(&mut book, None);
	assert_eq!(inside(&book), [(250_000, Some("dues".to_owned()))]);
	save(&mut book, Some("bills"));
	assert_eq!(inside(&book), [(250_000, Some("bills".to_owned()))]);

	book.record(
		"both",
		"2027-03-11",
		"house",
		&[
			("checking", "dues", -30_000),
			("mortgage", "principal", -20_000),
			("checking", "bills", -10_000),
		],
	);
	assert_eq!(
		inside(&book),
		[
			(10_000, Some("bills".to_owned())),
			(30_000, Some("dues".to_owned())),
			(250_000, Some("bills".to_owned())),
		]
	);
	assert!(
		book.data()
			.transactions
			.values()
			.filter(|row| row.account.as_str() != "checking")
			.all(|row| row.category.is_none())
	);
}

/// Saves the split again as the sheet opens it, twice, then imports the
/// bank's line for it, and nothing changes.
fn saving_and_importing_change_nothing(book: &mut Book, id: &str, date: &str) {
	let id = TransactionId::new(id);
	let rows = |book: &Book| -> Vec<Transaction> {
		let mut rows: Vec<Transaction> = book
			.data()
			.transactions
			.values()
			.filter(|row| !row.tombstone)
			.cloned()
			.collect();
		rows.sort_by(|a, b| a.id.cmp(&b.id));
		rows
	};
	let before = rows(book);
	for _ in 0..2 {
		book.act(|data, _, clock| {
			let draft = transactions::draft_of(data, &id)?;
			transactions::edit(data, &id, &draft, None, clock)
		})
		.unwrap();
		assert_eq!(rows(book), before);
	}
	let total = book.row(&id).amount.minor();
	if total == 0 {
		return;
	}
	let mut import = book.bank_file(&[(date, total, "Closing agent")]);
	import.choices = vec![Choice {
		row: 0,
		action: RowAction::Attach,
		existing: Some(id.clone()),
		toward: None,
	}];
	book.import(&import).unwrap();
	let after = rows(book);
	assert_eq!(after.len(), before.len(), "matched, not added");
	assert_eq!(
		after.iter().map(|row| row.amount).collect::<Vec<_>>(),
		before.iter().map(|row| row.amount).collect::<Vec<_>>()
	);
}

#[test]
fn ln_11_every_refinancing_adds_up() {
	for (new_loan, bank, paydown) in [
		(28_700_000, 0, -700_000),
		(30_700_000, 2_000_000, -2_700_000),
		(28_000_000, -700_000, 0),
		(27_000_000, -1_700_000, 1_000_000),
	] {
		let mut book = household();
		book.opening_balance("old-loan", -28_000_000);
		book.record(
			"payoff",
			"2027-03-10",
			"new-loan",
			&[("old-loan", "", -28_000_000)],
		);
		let mut lines = vec![("", "interest", -69_041), ("", "bills", -630_959)];
		if new_loan != 28_000_000 {
			lines.insert(0, ("new-loan", "principal", new_loan - 28_000_000));
		}
		book.record("bank", "2027-03-15", "checking", &lines);

		assert_eq!(book.row(&TransactionId::new("bank")).amount, cents(bank));
		assert_eq!(book.balance("old-loan"), 0);
		assert_eq!(book.balance("new-loan"), -new_loan);
		assert_eq!(
			book.march(),
			Figures {
				expenses: 700_000,
				paydown,
				worth: -700_000,
				cash: bank,
				..Figures::default()
			},
			"a new loan of {new_loan}"
		);
		saving_and_importing_change_nothing(&mut book, "bank", "2027-03-16");
	}
}

#[test]
fn ln_11_consolidating_new_borrowing_and_a_fee_added_to_the_loan() {
	let mut book = household();
	book.opening_balance("old-loan", -600_000);
	book.opening_balance("mortgage", -400_000);
	book.record(
		"one",
		"2027-03-10",
		"new-loan",
		&[("old-loan", "", -600_000)],
	);
	book.record(
		"two",
		"2027-03-10",
		"new-loan",
		&[("mortgage", "", -400_000)],
	);
	assert_eq!(book.march(), Figures::default());
	assert_eq!(book.balance("new-loan"), -1_000_000);

	let mut book = household();
	book.record(
		"borrowed",
		"2027-03-10",
		"checking",
		&[("new-loan", "principal", 900_000)],
	);
	assert_eq!(
		book.march(),
		Figures {
			paydown: -900_000,
			cash: 900_000,
			..Figures::default()
		}
	);

	let mut book = household();
	book.record(
		"fee",
		"2027-03-10",
		"checking",
		&[("new-loan", "principal", 3_500), ("", "bills", -3_500)],
	);
	assert_eq!(
		book.march(),
		Figures {
			expenses: 3_500,
			paydown: -3_500,
			worth: -3_500,
			..Figures::default()
		}
	);
}

#[test]
fn ln_12_selling_a_home() {
	let mut book = household();
	book.value("house", "2027-02-01", 36_500_000);
	book.opening_balance("mortgage", -28_000_000);
	book.record(
		"payoff",
		"2027-03-10",
		"house",
		&[("mortgage", "", -28_000_000)],
	);
	book.record(
		"bank",
		"2027-03-12",
		"checking",
		&[
			("house", "dues", 12_000_000),
			("", "interest", -69_041),
			("", "bills", -2_400_000),
		],
	);
	book.value("house", "2027-03-13", 0);
	assert_eq!(
		book.row(&TransactionId::new("bank")).amount,
		cents(9_530_959)
	);
	assert_eq!((book.balance("house"), book.balance("mortgage")), (0, 0));
	assert_eq!(
		book.march(),
		Figures {
			expenses: 2_469_041,
			savings: -12_000_000,
			value: 3_500_000,
			worth: 1_030_959,
			cash: 9_530_959,
			..Figures::default()
		}
	);
	saving_and_importing_change_nothing(&mut book, "bank", "2027-03-13");
}

/// LN-12: a deposit that reaches the bank after the sale takes a house valued
/// at 0 that day below it, which asks for the value to be dated again.
#[test]
fn ln_12_a_deposit_that_lands_after_the_sale() {
	let mut book = household();
	book.value("house", "2027-02-01", 36_500_000);
	book.opening_balance("mortgage", -28_000_000);
	let payoff = [("mortgage", "", -28_000_000)];
	book.record("payoff", "2027-03-10", "house", &payoff);
	book.value("house", "2027-03-10", 0);
	book.record(
		"bank",
		"2027-03-12",
		"checking",
		&[
			("house", "dues", 12_000_000),
			("", "interest", -69_041),
			("", "bills", -2_400_000),
		],
	);
	assert_eq!(book.balance("house"), -12_000_000);
	let asks = |book: &Book| {
		valuations::below_zero_after(book.data(), &TransactionId::new("bank")).unwrap()
	};
	let asked = asks(&book);
	assert_eq!(asked.len(), 1);
	assert_eq!(
		(asked[0].account.as_str(), asked[0].date),
		("house", day("2027-03-12"))
	);
	book.value("house", "2027-03-12", 0);
	assert_eq!(asks(&book).len(), 0);
	assert_eq!((book.balance("house"), book.balance("mortgage")), (0, 0));
	assert_eq!(
		book.march(),
		Figures {
			expenses: 2_469_041,
			savings: -12_000_000,
			value: 3_500_000,
			worth: 1_030_959,
			cash: 9_530_959,
			..Figures::default()
		}
	);
}

#[test]
fn ln_12_a_car_sold_for_less_than_is_owed() {
	let mut book = household();
	book.value("car", "2027-02-01", 1_500_000);
	book.opening_balance("old-loan", -1_800_000);
	book.record("sold", "2027-03-10", "car", &[("old-loan", "", -1_400_000)]);
	book.record(
		"rest",
		"2027-03-10",
		"checking",
		&[
			("old-loan", "principal", -400_000),
			("", "interest", -4_000),
		],
	);
	book.value("car", "2027-03-11", 0);
	assert_eq!(book.balance("old-loan"), 0);
	assert_eq!(
		book.march(),
		Figures {
			expenses: 4_000,
			paydown: 400_000,
			value: -100_000,
			worth: -104_000,
			cash: -404_000,
			..Figures::default()
		}
	);
}

#[test]
fn ln_12_trading_in_and_a_total_loss() {
	let trade = |owed: i64, moves: &[(&str, &str, i64)], new_car: i64, value: i64| {
		let mut book = household();
		book.value("car", "2027-02-01", 1_500_000);
		book.opening_balance("old-loan", -owed);
		for (at, (from, to, amount)) in moves.iter().enumerate() {
			book.record(
				&format!("move-{at}"),
				"2027-03-10",
				from,
				&[(to, "", -amount)],
			);
		}
		book.value("car", "2027-03-11", 0);
		assert_eq!(book.balance("new-car"), new_car);
		assert_eq!(
			book.march(),
			Figures {
				value,
				worth: value,
				..Figures::default()
			}
		);
		(book.balance("old-loan"), book.balance("new-loan"))
	};
	let equity = [
		("car", "old-loan", 1_000_000),
		("car", "new-car", 600_000),
		("new-loan", "new-car", 2_400_000),
	];
	assert_eq!(
		trade(1_000_000, &equity, 3_000_000, 100_000),
		(0, -2_400_000)
	);
	let negative = [
		("car", "old-loan", 1_400_000),
		("new-loan", "old-loan", 400_000),
		("new-loan", "new-car", 3_000_000),
	];
	assert_eq!(
		trade(1_800_000, &negative, 3_000_000, -100_000),
		(0, -3_400_000)
	);
	let loss = [("car", "old-loan", 1_350_000)];
	assert_eq!(trade(1_800_000, &loss, 0, -150_000), (-450_000, 0));
}

#[test]
fn ln_13_an_overpayment_refunded_and_a_loan_forgiven() {
	let mut book = household();
	book.opening_balance("mortgage", 12_000);
	book.record(
		"refund",
		"2027-03-10",
		"checking",
		&[("mortgage", "principal", 12_000)],
	);
	assert_eq!(book.balance("mortgage"), 0);
	assert_eq!(
		book.march(),
		Figures {
			paydown: -12_000,
			cash: 12_000,
			..Figures::default()
		}
	);

	let mut book = household();
	book.opening_balance("old-loan", -500_000);
	book.record("forgiven", "2027-03-10", "old-loan", &[("", "", 500_000)]);
	let march = book.march();
	assert_eq!((march.worth, march.income, march.paydown), (500_000, 0, 0));
}

#[test]
fn ln_8_buying_a_home_with_a_loan_and_ln_7s_card() {
	let mut book = household();
	book.record(
		"down",
		"2027-03-10",
		"checking",
		&[("house", "dues", -4_000_000)],
	);
	book.record(
		"loan",
		"2027-03-10",
		"mortgage",
		&[("house", "", -32_000_000)],
	);
	book.record(
		"costs",
		"2027-03-10",
		"checking",
		&[("", "bills", -600_000)],
	);
	book.value("house", "2027-03-11", 36_500_000);
	assert_eq!(
		book.march(),
		Figures {
			expenses: 600_000,
			savings: 4_000_000,
			value: 500_000,
			worth: -100_000,
			cash: -4_600_000,
			..Figures::default()
		}
	);
	assert_eq!(book.balance("house") + book.balance("mortgage"), 4_500_000);
}

#[test]
fn a_pinned_asset_is_never_a_loan() {
	let book = Book::with(TODAY, |data| {
		let meta = AccountMeta {
			kind: Some(AccountKind::Asset),
			..AccountMeta::default()
		};
		add_loan(data, "overdrawn", 5_000, meta);
	});
	let question = transfer_question(
		book.data(),
		&AccountId::new("overdrawn"),
		&AccountId::new("checking"),
		None,
		day(TODAY),
	)
	.unwrap()
	.unwrap();
	assert_eq!((question.answer, question.income_offered), (None, true));
}

#[test]
fn make_transfer_keeps_an_envelope_that_was_merged_into_another() {
	let (mut book, ids) = deposit("brokerage", "bills");
	book.act(|data, _, _| {
		let old = data.categories[&CategoryId::new("bills")].clone();
		Ok(vec![
			Row::Category(veritas_domain::Category {
				tombstone: true,
				..old
			}),
			Row::CategoryMapping(veritas_domain::CategoryMapping {
				from: CategoryId::new("bills"),
				to: CategoryId::new("escrow"),
			}),
		])
	})
	.unwrap();
	book.act(|data, today, _| make_transfer(data, &ids, None, today))
		.unwrap();
	assert_eq!(book.category("in").as_deref(), Some("escrow"));
}

fn from_loan(category: Option<&str>) -> Draft {
	Draft {
		id: Some(TransactionId::new("draw")),
		account: AccountId::new("checking"),
		date: day("2027-03-10"),
		amount: cents(250_000),
		payee: Some(PayeeId::new("to-mortgage")),
		category: category.map(CategoryId::new),
		notes: None,
		cleared: false,
		splits: Vec::new(),
	}
}

#[test]
fn borrowed_money_is_never_newly_filed_as_income() {
	let mut book = household();
	let add = |book: &mut Book, draft: &Draft| {
		book.act(|data, _, clock| {
			transactions::add(data, draft, &RuleBook::new(data), clock).map(|planned| planned.rows)
		})
	};
	let refused = add(&mut book, &from_loan(Some("pay"))).unwrap_err();
	assert!(refused.to_string().contains("Borrowed money isn't income"));
	let split = Draft {
		amount: cents(300_000),
		payee: Some(PayeeId::new("payee")),
		splits: [("to-mortgage", 250_000), ("payee", 50_000)]
			.map(|(payee, amount)| Line {
				id: None,
				amount: cents(amount),
				payee: Some(PayeeId::new(payee)),
				category: Some(CategoryId::new("pay")),
				notes: None,
			})
			.to_vec(),
		..from_loan(None)
	};
	assert!(add(&mut book, &split).is_err(), "nor on a split's line");

	add(&mut book, &from_loan(Some("principal"))).unwrap();
	let id = TransactionId::new("draw");
	let edit = |book: &mut Book, draft: &Draft| {
		book.act(|data, _, clock| {
			transactions::edit(data, &id, draft, Some(&RuleBook::new(data)), clock)
		})
	};
	assert!(edit(&mut book, &from_loan(Some("pay"))).is_err());
	assert!(
		book.act(|data, _, _| transactions::file(data, &id, &CategoryId::new("pay")))
			.is_err()
	);
	assert_eq!(book.category("draw").as_deref(), Some("principal"));

	book.act(|data, _, _| {
		Ok(vec![Row::Transaction(Transaction {
			category: Some(CategoryId::new("pay")),
			..data.transactions[&id].clone()
		})])
	})
	.unwrap();
	let mut saved = from_loan(Some("pay"));
	saved.notes = Some("the note changed".to_owned());
	edit(&mut book, &saved).unwrap();
	assert_eq!(
		book.category("draw").as_deref(),
		Some("pay"),
		"one saved that way before saves again"
	);
}

#[test]
fn a_rules_income_envelope_is_dropped_from_borrowed_money() {
	let mut book = household();
	book.act(|_, _, _| {
		Ok(vec![Row::Rule(veritas_domain::Rule {
			id: veritas_domain::RuleId::new("deposits"),
			stage: veritas_domain::RuleStage::Default,
			conditions_op: veritas_domain::ConditionsOp::And,
			conditions_json: r#"[{"op":"gt","field":"amount","value":0,"type":"number"}]"#
				.to_owned(),
			actions_json: r#"[{"op":"set","field":"category","value":"pay","type":"id"}]"#
				.to_owned(),
			tombstone: false,
		})])
	})
	.unwrap();
	book.act(|data, _, clock| {
		transactions::add(data, &from_loan(None), &RuleBook::new(data), clock)
			.map(|planned| planned.rows)
	})
	.unwrap();
	assert_eq!(book.category("draw"), None);
	let deposit = Draft {
		id: Some(TransactionId::new("wages")),
		payee: Some(PayeeId::new("payee")),
		..from_loan(None)
	};
	book.act(|data, _, clock| {
		transactions::add(data, &deposit, &RuleBook::new(data), clock).map(|planned| planned.rows)
	})
	.unwrap();
	assert_eq!(book.category("wages").as_deref(), Some("pay"));
}

#[test]
fn moving_a_deposit_onto_a_loan_is_a_new_filing() {
	let mut book = household();
	let from = |payee: &str| Draft {
		payee: Some(PayeeId::new(payee)),
		..from_loan(Some("pay"))
	};
	book.act(|data, _, clock| {
		transactions::add(data, &from("to-brokerage"), &RuleBook::new(data), clock)
			.map(|planned| planned.rows)
	})
	.unwrap();
	assert_eq!(book.category("draw").as_deref(), Some("pay"));
	let id = TransactionId::new("draw");
	let refused = book.act(|data, _, clock| {
		transactions::edit(
			data,
			&id,
			&from("to-mortgage"),
			Some(&RuleBook::new(data)),
			clock,
		)
	});
	assert!(
		refused
			.unwrap_err()
			.to_string()
			.contains("Borrowed money isn't income")
	);
}

#[test]
fn a_files_income_envelope_is_dropped_from_borrowed_money_and_stops_nothing() {
	let mut book = household();
	let draft = from_loan(Some("pay"));
	book.act(|data, _, clock| {
		transactions::add_imported(data, &draft, None, &RuleBook::new(data), clock)
			.map(|planned| planned.rows)
	})
	.unwrap();
	assert_eq!(book.category("draw"), None);
}
