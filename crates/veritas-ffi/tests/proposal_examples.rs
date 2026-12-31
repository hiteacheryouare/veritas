#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

use std::cell::Cell;
use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;

use serde_json::{Value, json};
use veritas_ffi::{
	BudgetMonth, CancelToken, Command, EntityKind, EnvelopeRow, MoneyTone, Month, NewAccount,
	NewAccountKind, NewBudgetOptions, NumberFormat, NumberStyle, ProposalApproval, ProposalCard,
	ProposalCardStatus, ProposalChangeState, ProposalGroup, ProposalGroupApproval, ProposalSource,
	ProposalToBudget, ProposalValue, Session, SplitLineDraft, TransactionDraft,
};

const TODAY: &str = "2027-02-14";
const NO_EFFECT: &str = "To Budget stays the same.";
const PAST_MONTH: &str = "This changes a month that's already over.";
const LATER_MONTHS: &str = "Later months build on this one, so their figures can change too.";
const LARGE_SHARE: &str =
	"This is a large change, worth at least 5% of the income in the month's budget.";
const LARGE_KIND: &str = "This changes how the transaction counts in your reports.";
const UNCHECKED: &str = "The AI app didn't say which amounts it saw, so we couldn't check whether they've changed since.";
const NO_EFFECT_GOAL: &str = NO_EFFECT;
const NO_INCOME_BUDGET: &str = "Income envelopes don't have a budget, so there's nothing to set.";
const NO_INCOME_MOVE: &str = "Income envelopes don't have a budget, so there's nothing to move.";
const VALUE_UPDATE: &str = "This row is a value update. Change the account's value instead.";
const OUTSIDE_BUDGET: &str =
	"This transaction is in an off-budget account, so it can't have an envelope.";
const SPLIT_PARENT: &str =
	"This transaction is split, so the envelope has to go on one of its lines.";
const FROM_TO_BUDGET_CHECK: &str = "To Budget isn't an envelope, so the AI app has to send this change again with the To Budget figure it saw.";
const TO_TO_BUDGET_CHECK: &str = FROM_TO_BUDGET_CHECK;

fn ym(year: i32, month: u32) -> Month {
	Month { year, month }
}

struct Unpark(Thread);

impl Wake for Unpark {
	fn wake(self: Arc<Self>) {
		self.0.unpark();
	}
}

fn block_on<F: Future>(future: F) -> F::Output {
	let waker = Waker::from(Arc::new(Unpark(std::thread::current())));
	let mut context = Context::from_waker(&waker);
	let mut future = pin!(future);
	loop {
		if let Poll::Ready(output) = future.as_mut().poll(&mut context) {
			return output;
		}
		std::thread::park();
	}
}

struct Scratch(PathBuf);

impl Scratch {
	fn new(label: &str) -> Self {
		static NEXT: AtomicUsize = AtomicUsize::new(0);
		let path = Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!(
			"ffi-proposal-examples-{label}-{}-{}",
			std::process::id(),
			NEXT.fetch_add(1, Ordering::Relaxed)
		));
		let _ = std::fs::remove_dir_all(&path);
		std::fs::create_dir_all(&path).unwrap();
		Scratch(path)
	}
}

impl Drop for Scratch {
	fn drop(&mut self) {
		let _ = std::fs::remove_dir_all(&self.0);
	}
}

struct Fixture {
	session: Arc<Session>,
	checking: String,
	rows: Cell<u32>,
	_scratch: Scratch,
}

impl Fixture {
	fn new() -> Self {
		let scratch = Scratch::new("budget");
		let session = block_on(Session::create_budget(
			"Examples".to_owned(),
			scratch.0.join("budget").display().to_string(),
			NumberFormat {
				currency: Some("USD".to_owned()),
				style: NumberStyle::CommaDot,
				hide_decimals: false,
				symbol_first: None,
				symbol_space: None,
			},
			NewBudgetOptions {
				retirement_401k: false,
				hsa: false,
				accounts: vec![NewAccount {
					name: "CHK".to_owned(),
					kind: NewAccountKind::Checking,
					starting_balance: 0,
					loan: None,
					savings_rate: None,
				}],
			},
			TODAY.to_owned(),
			CancelToken::new(),
		))
		.unwrap();
		let checking = session.accounts().unwrap().accounts[0].id.clone();
		let fixture = Fixture {
			session,
			checking,
			rows: Cell::new(0),
			_scratch: scratch,
		};
		for (from, to) in [
			("Dining Out", "Dining"),
			("Entertainment", "Fun money"),
			("Wages", "Salary"),
		] {
			let category_id = fixture.category(from);
			fixture.perform(Command::RenameCategory {
				category_id,
				name: to.to_owned(),
			});
		}
		// A new budget's months follow the real clock; an early row keeps 2027-01 and
		// 2027-02 in range whatever day the test runs.
		fixture.row("2026-06-05", 0, None);
		fixture
	}

	fn perform(&self, command: Command) {
		self.session.perform(command).unwrap();
	}

	fn month(&self, month: Month) -> BudgetMonth {
		self.session.budget_month(month, TODAY.to_owned()).unwrap()
	}

	fn envelope(&self, month: Month, name: &str) -> EnvelopeRow {
		self.month(month)
			.groups
			.into_iter()
			.flat_map(|group| group.envelopes)
			.find(|envelope| envelope.name == name)
			.unwrap()
	}

	fn category(&self, name: &str) -> String {
		self.envelope(ym(2027, 2), name).id
	}

	fn figures(&self, month: Month, name: &str) -> (i64, i64, i64) {
		let envelope = self.envelope(month, name);
		(envelope.budgeted, envelope.spent, envelope.available)
	}

	fn budget(&self, month: Month, category: &str, amount: i64) {
		self.perform(Command::SetBudget {
			month,
			category_id: self.category(category),
			amount,
		});
	}

	fn carryover(&self, month: Month, category: &str) {
		self.perform(Command::SetCarryover {
			month,
			category_id: self.category(category),
			carryover: true,
		});
	}

	fn row(&self, date: &str, amount: i64, category: Option<&str>) -> String {
		self.rows.set(self.rows.get() + 1);
		self.session
			.perform(Command::AddTransaction {
				transaction: TransactionDraft {
					id: None,
					account_id: self.checking.clone(),
					date: date.to_owned(),
					amount,
					payee_id: None,
					payee_name: Some(format!("Payee {}", self.rows.get())),
					category_id: category.map(|name| self.category(name)),
					notes: None,
					cleared: false,
					splits: Vec::new(),
				},
			})
			.unwrap()
			.entities
			.iter()
			.find(|entity| entity.kind == EntityKind::Transaction)
			.and_then(|entity| entity.id.clone())
			.unwrap()
	}

	fn category_ref(&self, name: &str) -> Value {
		json!({ "categoryId": self.category(name), "name": name })
	}

	fn import(&self, changes: Value) -> String {
		let text = serde_json::to_string_pretty(&json!({
			"format": "veritas.proposal",
			"version": 1,
			"basedOn": {
				"budgetId": self.session.document_header().unwrap().budget_id,
				"asOf": "2027-02-14T09:00:00Z",
			},
			"title": "Worked example",
			"changes": changes,
		}))
		.unwrap();
		self.session
			.import_proposal(text, ProposalSource::Paste)
			.unwrap()
			.proposal_id
	}

	fn card(&self, proposal: &str) -> ProposalCard {
		self.session
			.proposal(proposal.to_owned(), TODAY.to_owned(), Vec::new())
			.unwrap()
			.cards
			.remove(0)
	}

	fn approve(&self, proposal: &str, card: &ProposalCard) {
		let ProposalApproval::Applied { .. } = self
			.session
			.approve_proposal_change(
				proposal.to_owned(),
				card.change_id.clone(),
				Vec::new(),
				card.fingerprint.clone(),
				false,
				TODAY.to_owned(),
			)
			.unwrap()
		else {
			panic!("the card applies on one click");
		};
	}

	fn february(january_left: i64) -> Self {
		let fixture = Fixture::new();
		let (january, february) = (ym(2027, 1), ym(2027, 2));
		fixture.row("2027-01-05", 3_000 + january_left, Some("Salary"));
		fixture.budget(january, "Groceries", 3_000);
		fixture.row("2027-02-01", 500_000, Some("Salary"));
		fixture.budget(february, "Rent", 398_000 + january_left);
		fixture.budget(february, "Fun money", 20_000);
		fixture.budget(february, "Dining", 15_000);
		fixture.budget(february, "Groceries", 40_000);
		fixture.row("2027-02-03", -8_000, Some("Fun money"));
		fixture.row("2027-02-04", -18_820, Some("Dining"));
		fixture.row("2027-02-05", -41_000, Some("Groceries"));
		assert_eq!(fixture.month(january).to_budget, january_left);
		assert_eq!(fixture.month(february).to_budget, 27_000);
		assert_eq!(fixture.month(february).income, 500_000);
		assert_eq!(
			fixture.figures(february, "Fun money"),
			(20_000, -8_000, 12_000)
		);
		assert_eq!(
			fixture.figures(february, "Dining"),
			(15_000, -18_820, -3_820)
		);
		assert_eq!(
			fixture.figures(february, "Groceries"),
			(40_000, -41_000, 2_000)
		);
		fixture
	}

	fn dining_across_january_and_february(rollover: bool) -> (Self, String) {
		let fixture = Fixture::new();
		let (january, february) = (ym(2027, 1), ym(2027, 2));
		fixture.row("2027-01-02", 500_000, Some("Salary"));
		fixture.budget(january, "Rent", 481_000);
		fixture.budget(january, "Dining", 10_000);
		fixture.row("2027-01-10", -8_000, Some("Dining"));
		if rollover {
			fixture.carryover(january, "Dining");
		}
		fixture.row("2027-02-01", 500_000, Some("Salary"));
		fixture.budget(february, "Rent", 467_000);
		fixture.budget(february, "Dining", 15_000);
		fixture.row("2027-02-05", -5_000, Some("Dining"));
		let uncategorized = fixture.row("2027-01-20", -6_000, None);
		assert_eq!(fixture.month(january).to_budget, 9_000);
		assert_eq!(fixture.month(february).to_budget, 27_000);
		assert_eq!(fixture.figures(january, "Dining"), (10_000, -8_000, 2_000));
		assert_eq!(
			fixture.figures(february, "Dining"),
			(15_000, -5_000, 12_000)
		);
		(fixture, uncategorized)
	}

	fn cards(&self, proposal: &str) -> Vec<ProposalCard> {
		self.session
			.proposal(proposal.to_owned(), TODAY.to_owned(), Vec::new())
			.unwrap()
			.cards
	}

	fn move_money(
		&self,
		from: &Value,
		to: &Value,
		amount: &str,
		month: &str,
		expect: Value,
	) -> String {
		self.import(json!([{
			"id": "m1", "op": "budget.move", "month": month,
			"from": from, "to": to, "amount": amount,
			"expect": expect, "reason": "Example."
		}]))
	}

	fn categorize(&self, transaction: &str, category: &str, amount: &str) -> String {
		self.import(json!([{
			"id": "t1", "op": "transaction.categorize",
			"transaction": { "transactionId": transaction },
			"category": self.category_ref(category),
			"expect": { "categoryId": null, "amount": amount },
			"reason": "Example."
		}]))
	}
}

fn amount_of(value: &ProposalValue) -> i64 {
	match value {
		ProposalValue::Amount { amount } => *amount,
		other => panic!("not an amount: {other:?}"),
	}
}

fn text_of(value: &ProposalValue) -> &str {
	match value {
		ProposalValue::Text { text } => text,
		other => panic!("not text: {other:?}"),
	}
}

fn pair(card: &ProposalCard, subject: &str, label: &str) -> (i64, i64) {
	let figure = card
		.figures
		.iter()
		.find(|figure| figure.subject == subject && figure.label == label)
		.unwrap_or_else(|| panic!("no {label} figure for {subject:?} on {:?}", card.figures));
	(amount_of(&figure.before), amount_of(&figure.after))
}

fn assert_notes(card: &ProposalCard, expected: &[&str]) {
	let mut shown = card.notes.clone();
	shown.sort();
	let mut wanted: Vec<String> = expected.iter().map(|note| (*note).to_owned()).collect();
	wanted.sort();
	assert_eq!(shown, wanted);
}

fn to_budget(month: Month, before: i64, after: i64) -> ProposalToBudget {
	ProposalToBudget {
		month,
		before,
		after,
		after_tone: if after < 0 {
			MoneyTone::Overspent
		} else {
			MoneyTone::Income
		},
	}
}

#[test]
fn e7_categorizing_a_january_row_without_rollover_moves_february_to_budget_by_the_overspend() {
	let (fixture, uncategorized) = Fixture::dining_across_january_and_february(false);
	let id = fixture.categorize(&uncategorized, "Dining", "-60.00");
	let card = fixture.card(&id);

	assert_eq!(card.status, ProposalCardStatus::Ready);
	assert!(card.approvable);
	assert!(card.stale.is_empty());
	assert_eq!(card.month, Some(ym(2027, 1)));
	assert_eq!(pair(&card, "Dining", "Spent"), (8_000, 14_000));
	assert_eq!(pair(&card, "Dining", "Available"), (2_000, -4_000));
	assert_eq!(
		card.to_budget,
		vec![to_budget(ym(2027, 2), 27_000, 23_000)],
		"January's To Budget doesn't change, so it has no line (SC-9)"
	);
	assert_notes(&card, &[PAST_MONTH, LATER_MONTHS]);
	assert_eq!(
		card.warnings,
		vec!["This leaves Dining overspent by $40.00 in January 2027.".to_owned()]
	);

	fixture.approve(&id, &card);
	assert_eq!(
		fixture.figures(ym(2027, 1), "Dining"),
		(10_000, -14_000, -4_000)
	);
	assert_eq!(fixture.month(ym(2027, 1)).to_budget, 9_000);
	assert_eq!(fixture.month(ym(2027, 2)).to_budget, 23_000);
	assert_eq!(fixture.month(ym(2027, 2)).overspent_last_month, -4_000);
	assert_eq!(
		fixture.figures(ym(2027, 2), "Dining"),
		(15_000, -5_000, 10_000)
	);
}

#[test]
fn e8_the_same_row_with_rollover_on_leaves_to_budget_alone_in_both_months() {
	let (fixture, uncategorized) = Fixture::dining_across_january_and_february(true);
	let id = fixture.categorize(&uncategorized, "Dining", "-60.00");
	let card = fixture.card(&id);

	assert_eq!(card.status, ProposalCardStatus::Ready);
	assert!(card.approvable);
	assert_eq!(pair(&card, "Dining", "Spent"), (8_000, 14_000));
	assert_eq!(pair(&card, "Dining", "Available"), (2_000, -4_000));
	assert!(card.to_budget.is_empty());
	assert_notes(&card, &[NO_EFFECT, PAST_MONTH, LATER_MONTHS]);
	assert_eq!(
		card.warnings,
		vec!["This leaves Dining overspent by $40.00 in January 2027.".to_owned()]
	);

	fixture.approve(&id, &card);
	assert_eq!(fixture.month(ym(2027, 1)).to_budget, 9_000);
	assert_eq!(fixture.month(ym(2027, 2)).to_budget, 27_000);
	assert_eq!(fixture.month(ym(2027, 2)).overspent_last_month, 0);
	assert_eq!(
		fixture.figures(ym(2027, 2), "Dining"),
		(15_000, -5_000, 6_000)
	);
}

#[test]
fn e9_categorizing_a_deposit_to_salary_raises_to_budget_and_is_large_for_both_reasons() {
	let fixture = Fixture::february(0);
	let deposit = fixture.row("2027-02-10", 300_000, None);
	let id = fixture.categorize(&deposit, "Salary", "3000.00");
	let card = fixture.card(&id);

	assert_eq!(card.status, ProposalCardStatus::Ready);
	assert!(card.approvable);
	assert_eq!(card.counted_before.as_deref(), Some("spending"));
	assert!(card.summary.ends_with(", so it will count as income."));
	assert_eq!(pair(&card, "Salary", "Received"), (500_000, 800_000));
	assert_eq!(
		card.figures.len(),
		1,
		"an income envelope has nothing available and spends nothing"
	);
	assert_eq!(
		card.to_budget,
		vec![to_budget(ym(2027, 2), 27_000, 327_000)]
	);
	assert_notes(&card, &[LATER_MONTHS]);
	assert!(card.warnings.is_empty());
	assert_eq!(card.large.len(), 2);
	assert!(card.large.contains(&LARGE_SHARE.to_owned()));
	assert!(card.large.contains(&LARGE_KIND.to_owned()));

	fixture.approve(&id, &card);
	assert_eq!(fixture.month(ym(2027, 2)).to_budget, 327_000);
}

fn refused(card: &ProposalCard) -> &str {
	let ProposalCardStatus::Refused { message } = &card.status else {
		panic!("expected a refusal, got {:?}", card.status);
	};
	message
}

const TO_BUDGET: fn() -> Value = || json!({ "toBudget": true });

#[test]
fn e1_covering_dining_from_fun_money_moves_no_to_budget_and_is_not_large() {
	let fixture = Fixture::february(0);
	let (fun, dining) = (
		fixture.category_ref("Fun money"),
		fixture.category_ref("Dining"),
	);
	let id = fixture.move_money(
		&fun,
		&dining,
		"38.20",
		"2027-02",
		json!({ "fromAvailable": "120.00" }),
	);
	let card = fixture.card(&id);

	assert_eq!(card.status, ProposalCardStatus::Ready);
	assert!(card.approvable);
	assert!(card.stale.is_empty());
	assert_eq!(pair(&card, "Fun money", "Budgeted"), (20_000, 16_180));
	assert_eq!(pair(&card, "Fun money", "Available"), (12_000, 8_180));
	assert_eq!(pair(&card, "Dining", "Budgeted"), (15_000, 18_820));
	assert_eq!(pair(&card, "Dining", "Available"), (-3_820, 0));
	assert!(card.to_budget.is_empty());
	assert_notes(&card, &[NO_EFFECT, LATER_MONTHS]);
	assert!(card.warnings.is_empty());
	assert!(card.large.is_empty());

	fixture.approve(&id, &card);
	assert_eq!(fixture.figures(ym(2027, 2), "Dining"), (18_820, -18_820, 0));
	assert_eq!(fixture.month(ym(2027, 2)).to_budget, 27_000);
}

#[test]
fn e2_moving_from_to_budget_into_dining_lowers_to_budget_by_the_amount() {
	let fixture = Fixture::february(0);
	let dining = fixture.category_ref("Dining");
	let id = fixture.move_money(&TO_BUDGET(), &dining, "50.00", "2027-02", json!({}));
	let card = fixture.card(&id);

	assert_eq!(card.status, ProposalCardStatus::Ready);
	assert!(card.approvable);
	assert_eq!(pair(&card, "Dining", "Budgeted"), (15_000, 20_000));
	assert_eq!(pair(&card, "Dining", "Available"), (-3_820, 1_180));
	assert_eq!(card.to_budget, vec![to_budget(ym(2027, 2), 27_000, 22_000)]);
	assert_notes(&card, &[LATER_MONTHS, UNCHECKED]);
	assert!(card.warnings.is_empty());
	assert!(card.large.is_empty());

	fixture.approve(&id, &card);
	assert_eq!(fixture.month(ym(2027, 2)).to_budget, 22_000);
}

#[test]
fn e3_overbudgeting_from_to_budget_warns_for_february_and_is_large() {
	let fixture = Fixture::february(0);
	let dining = fixture.category_ref("Dining");
	let id = fixture.move_money(&TO_BUDGET(), &dining, "300.00", "2027-02", json!({}));
	let card = fixture.card(&id);

	assert_eq!(card.status, ProposalCardStatus::Ready);
	assert!(card.approvable);
	assert_eq!(card.to_budget, vec![to_budget(ym(2027, 2), 27_000, -3_000)]);
	assert_eq!(
		card.warnings,
		vec!["This leaves To Budget $30.00 below zero in February 2027, so more is budgeted than you have.".to_owned()]
	);
	assert_eq!(card.large, vec![LARGE_SHARE.to_owned()]);
}

#[test]
fn e4_moving_fun_money_to_to_budget_raises_to_budget_by_the_amount() {
	let fixture = Fixture::february(0);
	let fun = fixture.category_ref("Fun money");
	let id = fixture.move_money(&fun, &TO_BUDGET(), "20.00", "2027-02", json!({}));
	let card = fixture.card(&id);

	assert_eq!(card.status, ProposalCardStatus::Ready);
	assert!(card.approvable);
	assert_eq!(pair(&card, "Fun money", "Budgeted"), (20_000, 18_000));
	assert_eq!(pair(&card, "Fun money", "Available"), (12_000, 10_000));
	assert_eq!(card.to_budget, vec![to_budget(ym(2027, 2), 27_000, 29_000)]);
	assert!(card.warnings.is_empty());
	assert!(card.large.is_empty());

	fixture.approve(&id, &card);
	assert_eq!(fixture.month(ym(2027, 2)).to_budget, 29_000);
}

#[test]
fn e5_budget_set_replaces_the_cell_and_to_budget_follows_the_change_in_budgeted() {
	let fixture = Fixture::february(0);
	let groceries = fixture.category_ref("Groceries");
	let id = fixture.import(json!([
		{
			"id": "up", "op": "budget.set", "month": "2027-02",
			"category": groceries, "amount": "450.00", "reason": "Example."
		},
		{
			"id": "down", "op": "budget.set", "month": "2027-02",
			"category": groceries, "amount": "380.00", "reason": "Example."
		}
	]));
	let cards = fixture.cards(&id);
	let (up, down) = (&cards[0], &cards[1]);

	assert_eq!(up.status, ProposalCardStatus::Ready);
	assert_eq!(pair(up, "Groceries", "Budgeted"), (40_000, 45_000));
	assert_eq!(pair(up, "Groceries", "Available"), (2_000, 7_000));
	assert_eq!(up.to_budget, vec![to_budget(ym(2027, 2), 27_000, 22_000)]);
	assert_notes(up, &[LATER_MONTHS, UNCHECKED]);
	assert!(up.warnings.is_empty());

	assert_eq!(down.status, ProposalCardStatus::Ready);
	assert_eq!(pair(down, "Groceries", "Budgeted"), (40_000, 38_000));
	assert_eq!(pair(down, "Groceries", "Available"), (2_000, 0));
	assert_eq!(down.to_budget, vec![to_budget(ym(2027, 2), 27_000, 29_000)]);
	assert!(down.warnings.is_empty());

	fixture.approve(&id, up);
	assert_eq!(
		fixture.figures(ym(2027, 2), "Groceries"),
		(45_000, -41_000, 7_000)
	);
	assert_eq!(fixture.month(ym(2027, 2)).to_budget, 22_000);
}

#[test]
fn e13_a_goal_update_shows_the_goal_reads_and_no_to_budget_effect() {
	let fixture = Fixture::february(0);
	fixture.budget(ym(2027, 2), "Rent", 368_000);
	fixture.perform(Command::CreateGoal {
		name: "New car".to_owned(),
		target: 150_000,
		target_date: None,
		icon: None,
		color: None,
	});
	fixture.budget(ym(2027, 2), "New car", 30_000);
	assert_eq!(fixture.month(ym(2027, 2)).to_budget, 27_000);
	let goal = fixture
		.session
		.goals(TODAY.to_owned())
		.unwrap()
		.goals
		.into_iter()
		.find(|goal| goal.name == "New car")
		.unwrap();
	assert_eq!(
		(goal.target, goal.available, goal.progress_percent),
		(150_000, 30_000, 20)
	);
	let id = fixture.import(json!([{
		"id": "g1", "op": "goal.update",
		"goal": { "goalId": goal.id, "name": "New car" },
		"target": "1800.00",
		"expect": { "target": "1500.00", "targetDate": null },
		"reason": "Example."
	}]));
	let card = fixture.card(&id);

	assert_eq!(card.status, ProposalCardStatus::Ready);
	assert!(card.approvable);
	assert!(card.stale.is_empty());
	assert_eq!(pair(&card, "New car", "Target"), (150_000, 180_000));
	let progress = card
		.figures
		.iter()
		.find(|figure| figure.label == "Progress")
		.unwrap();
	assert_eq!(text_of(&progress.before), "20%");
	assert!(card.to_budget.is_empty());
	assert_notes(&card, &[NO_EFFECT_GOAL]);
	assert_eq!(card.large, vec![LARGE_SHARE.to_owned()]);

	fixture.approve(&id, &card);
	let updated = fixture
		.session
		.goals(TODAY.to_owned())
		.unwrap()
		.goals
		.into_iter()
		.find(|goal| goal.name == "New car")
		.unwrap();
	assert_eq!(
		text_of(&progress.after),
		format!("{}%", updated.progress_percent)
	);
}

#[test]
fn e14_when_january_and_february_both_go_negative_each_gets_its_own_warning() {
	let fixture = Fixture::february(3_000);
	let dining = fixture.category_ref("Dining");
	let id = fixture.move_money(&TO_BUDGET(), &dining, "300.00", "2027-01", json!({}));
	let card = fixture.card(&id);

	assert_eq!(card.status, ProposalCardStatus::Ready);
	assert!(card.approvable);
	assert_eq!(card.month, Some(ym(2027, 1)));
	assert_eq!(
		card.to_budget,
		vec![
			to_budget(ym(2027, 1), 3_000, -27_000),
			to_budget(ym(2027, 2), 27_000, -3_000)
		]
	);
	assert_eq!(
		card.warnings,
		vec![
			"This leaves To Budget $270.00 below zero in January 2027, so more is budgeted than you have.".to_owned(),
			"This leaves To Budget $30.00 below zero in February 2027, so more is budgeted than you have.".to_owned()
		]
	);
	assert_notes(&card, &[PAST_MONTH, LATER_MONTHS, UNCHECKED]);

	fixture.approve(&id, &card);
	assert_eq!(fixture.month(ym(2027, 1)).to_budget, -27_000);
	assert_eq!(fixture.month(ym(2027, 2)).to_budget, -3_000);
}

#[test]
fn e15_budget_set_on_an_income_category_is_refused() {
	let fixture = Fixture::february(0);
	let salary = fixture.category_ref("Salary");
	let id = fixture.import(json!([{
		"id": "s1", "op": "budget.set", "month": "2027-02",
		"category": salary, "amount": "5000.00", "reason": "Example."
	}]));
	let card = fixture.card(&id);

	assert_eq!(refused(&card), NO_INCOME_BUDGET);
	assert!(!card.approvable);
	assert!(card.figures.is_empty());
	assert!(card.to_budget.is_empty());
}

#[test]
fn e16_an_expect_on_a_to_budget_end_is_refused_but_to_budget_expect_is_accepted() {
	let fixture = Fixture::february(0);
	let (fun, dining) = (
		fixture.category_ref("Fun money"),
		fixture.category_ref("Dining"),
	);
	let from_available = fixture.move_money(
		&TO_BUDGET(),
		&dining,
		"50.00",
		"2027-02",
		json!({ "fromAvailable": "270.00" }),
	);
	let to_budget_expect = fixture.move_money(
		&TO_BUDGET(),
		&dining,
		"50.00",
		"2027-02",
		json!({ "toBudget": "270.00" }),
	);
	let to_available = fixture.move_money(
		&fun,
		&TO_BUDGET(),
		"20.00",
		"2027-02",
		json!({ "toAvailable": "0.00" }),
	);

	let refused_from = fixture.card(&from_available);
	assert_eq!(refused(&refused_from), FROM_TO_BUDGET_CHECK);
	assert!(!refused_from.approvable);
	assert!(refused_from.figures.is_empty());

	let accepted = fixture.card(&to_budget_expect);
	assert_eq!(accepted.status, ProposalCardStatus::Ready);
	assert!(accepted.approvable);
	assert!(accepted.stale.is_empty());
	assert_eq!(
		accepted.to_budget,
		vec![to_budget(ym(2027, 2), 27_000, 22_000)]
	);

	let refused_to = fixture.card(&to_available);
	assert_eq!(refused(&refused_to), TO_TO_BUDGET_CHECK);
	assert!(!refused_to.approvable);
	assert!(refused_to.figures.is_empty());
}

#[test]
fn e17_a_move_into_or_out_of_an_income_category_is_refused_before_its_expect() {
	let fixture = Fixture::february(0);
	let (fun, dining, salary) = (
		fixture.category_ref("Fun money"),
		fixture.category_ref("Dining"),
		fixture.category_ref("Salary"),
	);
	let into_salary = fixture.move_money(&fun, &salary, "50.00", "2027-02", json!({}));
	let from_to_budget = fixture.move_money(
		&TO_BUDGET(),
		&salary,
		"50.00",
		"2027-02",
		json!({ "fromAvailable": "270.00" }),
	);
	let out_of_salary = fixture.move_money(&salary, &dining, "50.00", "2027-02", json!({}));
	for id in [into_salary, from_to_budget, out_of_salary] {
		let card = fixture.card(&id);
		assert_eq!(refused(&card), NO_INCOME_MOVE);
		assert!(!card.approvable);
		assert!(card.figures.is_empty());
		assert!(card.to_budget.is_empty());
		assert!(card.stale.is_empty());
		let approval = fixture.session.approve_proposal_change(
			id.clone(),
			card.change_id.clone(),
			Vec::new(),
			card.fingerprint.clone(),
			true,
			TODAY.to_owned(),
		);
		assert!(approval.unwrap_err().to_string().contains(NO_INCOME_MOVE));
		fixture
			.session
			.reject_proposal_change(id, card.change_id.clone())
			.unwrap();
	}
	assert_eq!(fixture.month(ym(2027, 2)).to_budget, 27_000);
	assert_eq!(fixture.figures(ym(2027, 2), "Fun money").0, 20_000);
}

/// BRK, off budget: 1020000 in on 2027-01-02, valued 1050000 on 2027-01-31
/// (a derived row of +30000), and a typed +5000 with no category on
/// 2027-02-03.
struct Brokerage {
	fixture: Fixture,
	account: String,
	value_update: String,
	typed: String,
}

fn brokerage() -> Brokerage {
	let fixture = Fixture::february(0);
	let change = fixture
		.session
		.perform(Command::CreateAccount {
			account: NewAccount {
				name: "BRK".to_owned(),
				kind: NewAccountKind::Investment,
				starting_balance: 0,
				loan: None,
				savings_rate: None,
			},
		})
		.unwrap();
	let account = change
		.entities
		.iter()
		.find(|entity| entity.kind == EntityKind::Account)
		.and_then(|entity| entity.id.clone())
		.unwrap();
	let add = |date: &str, amount: i64, splits: Vec<SplitLineDraft>| {
		fixture
			.session
			.perform(Command::AddTransaction {
				transaction: TransactionDraft {
					id: None,
					account_id: account.clone(),
					date: date.to_owned(),
					amount,
					payee_id: None,
					payee_name: Some("Broker".to_owned()),
					category_id: None,
					notes: None,
					cleared: true,
					splits,
				},
			})
			.unwrap()
			.entities
			.iter()
			.find(|entity| entity.kind == EntityKind::Transaction)
			.and_then(|entity| entity.id.clone())
			.unwrap()
	};
	add("2027-01-02", 1_020_000, Vec::new());
	fixture
		.session
		.perform(Command::SetAssetValue {
			account_id: account.clone(),
			date: "2027-01-31".to_owned(),
			value: 1_050_000,
			note: None,
			today: TODAY.to_owned(),
		})
		.unwrap();
	let value_update = fixture
		.session
		.asset_values(account.clone())
		.unwrap()
		.into_iter()
		.find(|value| value.date == "2027-01-31")
		.unwrap()
		.id;
	let row = fixture.session.register_row(value_update.clone()).unwrap();
	assert!(row.value_update);
	assert_eq!(row.amount, 30_000);
	let typed = add("2027-02-03", 5_000, Vec::new());
	Brokerage {
		fixture,
		account,
		value_update,
		typed,
	}
}

fn categorize_any(fixture: &Fixture, transaction: &str, category: &str) -> String {
	fixture.import(json!([{
		"id": "t1", "op": "transaction.categorize",
		"transaction": { "transactionId": transaction },
		"category": fixture.category_ref(category),
		"expect": { "categoryId": "a-category-it-never-had" },
		"reason": "Example."
	}]))
}

fn assert_refused_at_both_ends(fixture: &Fixture, id: &str, message: &str) {
	let card = fixture.card(id);
	assert_eq!(refused(&card), message);
	assert!(!card.approvable);
	assert!(card.figures.is_empty());
	assert!(card.to_budget.is_empty());
	assert!(card.stale.is_empty(), "a refused card shows no stale line");
	let error = fixture
		.session
		.approve_proposal_change(
			id.to_owned(),
			card.change_id.clone(),
			Vec::new(),
			card.fingerprint.clone(),
			true,
			TODAY.to_owned(),
		)
		.unwrap_err();
	assert!(error.to_string().contains(message), "{error}");
	let detail = fixture
		.session
		.proposal(id.to_owned(), TODAY.to_owned(), Vec::new())
		.unwrap();
	assert_eq!(
		detail.cards[0].state,
		veritas_ffi::ProposalChangeState::Pending,
		"nothing is recorded as approved"
	);
}

#[test]
fn e18_categorizing_a_value_update_row_is_refused_on_the_card_and_at_the_click() {
	let brk = brokerage();
	let fixture = &brk.fixture;
	let id = categorize_any(fixture, &brk.value_update, "Dining");
	assert_refused_at_both_ends(fixture, &id, VALUE_UPDATE);
	let row = fixture
		.session
		.register_row(brk.value_update.clone())
		.unwrap();
	assert_eq!(row.category_id, None);
	assert_eq!(row.amount, 30_000);
}

#[test]
fn e19_categorizing_a_row_outside_the_budget_is_refused_and_writes_nothing() {
	let brk = brokerage();
	let fixture = &brk.fixture;
	let before = fixture.month(ym(2027, 2));
	let id = categorize_any(fixture, &brk.typed, "Salary");
	assert_refused_at_both_ends(fixture, &id, OUTSIDE_BUDGET);
	assert_eq!(fixture.month(ym(2027, 2)).to_budget, before.to_budget);
	assert_eq!(
		fixture
			.session
			.register_row(brk.typed.clone())
			.unwrap()
			.category_id,
		None
	);
	assert!(
		!fixture.session.state().unwrap().can_undo
			|| fixture.session.state().unwrap().undo_name.as_deref() != Some("Approve Suggestion"),
		"no approve step was made"
	);
}

#[test]
fn e20_a_split_parent_outside_the_budget_gets_the_split_message_first() {
	let brk = brokerage();
	let fixture = &brk.fixture;
	let line = |amount: i64| SplitLineDraft {
		id: None,
		amount,
		payee_id: None,
		payee_name: None,
		category_id: None,
		notes: None,
	};
	let parent = fixture
		.session
		.perform(Command::AddTransaction {
			transaction: TransactionDraft {
				id: None,
				account_id: brk.account.clone(),
				date: "2027-02-06".to_owned(),
				amount: 3_000,
				payee_id: None,
				payee_name: Some("Broker".to_owned()),
				category_id: None,
				notes: None,
				cleared: true,
				splits: vec![line(1_000), line(2_000)],
			},
		})
		.unwrap()
		.entities
		.iter()
		.filter(|entity| entity.kind == EntityKind::Transaction)
		.filter_map(|entity| entity.id.clone())
		.find(|id| {
			fixture
				.session
				.register_row(id.clone())
				.is_ok_and(|row| row.amount == 3_000)
		})
		.unwrap();
	let id = categorize_any(fixture, &parent, "Dining");
	assert_eq!(refused(&fixture.card(&id)), SPLIT_PARENT);
	let value_update = categorize_any(fixture, &brk.value_update, "Dining");
	assert_eq!(refused(&fixture.card(&value_update)), VALUE_UPDATE);
}

/// PROP-9's examples: the sentence each card leads with.
#[test]
fn sc1_to_sc3_budget_sentences_carry_the_amounts_the_ends_and_the_month() {
	let fixture = Fixture::february(0);
	let (fun, dining, groceries) = (
		fixture.category_ref("Fun money"),
		fixture.category_ref("Dining"),
		fixture.category_ref("Groceries"),
	);
	let id = fixture.import(json!([
		{ "id": "sc1", "op": "budget.move", "month": "2027-02", "from": fun, "to": dining, "amount": "38.20", "reason": "Example." },
		{ "id": "sc2", "op": "budget.move", "month": "2027-02", "from": TO_BUDGET(), "to": dining, "amount": "300.00", "reason": "Example." },
		{ "id": "sc3", "op": "budget.set", "month": "2027-02", "category": groceries, "amount": "450.00", "reason": "Example." },
		{ "id": "same", "op": "budget.set", "month": "2027-02", "category": groceries, "amount": "400.00", "reason": "Example." }
	]));
	let summaries: Vec<String> = fixture
		.cards(&id)
		.into_iter()
		.map(|card| card.summary)
		.collect();
	assert_eq!(
		summaries,
		[
			"Move $38.20 from Fun money to Dining in the February budget.",
			"Move $300.00 from To Budget to Dining in the February budget.",
			"Raise the February budget for Groceries from $400.00 to $450.00.",
			"The February budget for Groceries is already $400.00, so approving this changes nothing.",
		]
	);
}

#[test]
fn sc4_and_sc5_goal_sentences_name_only_what_changes() {
	let fixture = Fixture::february(0);
	fixture.perform(Command::CreateGoal {
		name: "New car".to_owned(),
		target: 150_000,
		target_date: Some("2028-06-01".to_owned()),
		icon: None,
		color: None,
	});
	let goal = json!({ "name": "New car" });
	let id = fixture.import(json!([
		{ "id": "sc4", "op": "goal.create", "name": "Japan trip", "target": "1500.00", "targetDate": "2028-06-01", "reason": "Example." },
		{ "id": "open", "op": "goal.create", "name": "Rainy day", "target": "1500.00", "reason": "Example." },
		{ "id": "sc5", "op": "goal.update", "goal": goal, "target": "1800.00", "reason": "Example." },
		{ "id": "clear", "op": "goal.update", "goal": goal, "targetDate": null, "reason": "Example." },
		{ "id": "both", "op": "goal.update", "goal": goal, "target": "1000.00", "targetDate": "2027-12-01", "reason": "Example." }
	]));
	let cards = fixture.cards(&id);
	let summaries: Vec<&str> = cards.iter().map(|card| card.summary.as_str()).collect();
	assert_eq!(
		summaries,
		[
			"Add a goal called Japan trip, with a target of $1,500.00 by June 1, 2028.",
			"Add a goal called Rainy day, with a target of $1,500.00 and no date to reach it by.",
			"Raise the target for New car from $1,500.00 to $1,800.00.",
			"Remove the June 1, 2028 target date from New car.",
			"Lower the target for New car from $1,500.00 to $1,000.00 and change its target date from June 1, 2028 to December 1.",
		]
	);
	let after = |label: &str| {
		let figure = cards[0].figures.iter().find(|figure| figure.label == label);
		&figure.unwrap().after
	};
	assert_eq!(amount_of(after("Needed this month")), 8_824);
	assert_eq!(text_of(after("Months left")), "17");
	for card in &cards {
		assert!(
			!format!("{:?}", card.figures).contains("2028-06"),
			"no ISO date"
		);
	}
}

#[test]
fn sc6_a_rule_sentence_counts_what_it_leaves_out() {
	let fixture = Fixture::february(0);
	fixture.row("2027-02-06", -1_000, None);
	let groceries = fixture.category_ref("Groceries");
	let payee = json!({ "name": "Payee 1" });
	let is_payee = json!({ "field": "payee", "op": "is", "value": payee });
	let then = json!([{ "field": "category", "value": groceries }]);
	let note = |text: &str| json!({ "field": "notes", "op": "contains", "value": text });
	let id = fixture.import(json!([
		{ "id": "one", "op": "rule.create", "match": "all", "conditions": [is_payee], "actions": then, "reason": "Example." },
		{ "id": "five", "op": "rule.create", "match": "all", "conditions": [is_payee, note("a"), note("b"), note("c"), note("d")], "actions": then, "reason": "Example." },
		{ "id": "any", "op": "rule.create", "match": "any", "conditions": [is_payee, note("a")], "actions": then, "reason": "Example." }
	]));
	let summaries: Vec<String> = fixture
		.cards(&id)
		.into_iter()
		.map(|card| card.summary)
		.collect();
	assert_eq!(
		summaries,
		[
			"Add a rule that puts new transactions in the Groceries envelope when the payee is Payee 1.",
			"Add a rule that puts new transactions in the Groceries envelope when the payee is Payee 1 and the note contains “a” and 3 more conditions are met.",
			"Add a rule that puts new transactions in the Groceries envelope when the payee is Payee 1 or the note contains “a”.",
		]
	);
}

#[test]
fn sc7_and_sc8_a_categorize_says_how_it_counts_only_when_that_changes() {
	let fixture = Fixture::february(0);
	let loan = fixture
		.session
		.perform(Command::CreateAccount {
			account: NewAccount {
				name: "Boat Loan".to_owned(),
				kind: NewAccountKind::PersonalLoan,
				starting_balance: -912_000,
				loan: None,
				savings_rate: None,
			},
		})
		.unwrap()
		.entities
		.into_iter()
		.find(|entity| entity.kind == EntityKind::Account)
		.and_then(|entity| entity.id)
		.unwrap();
	let debt = fixture.category("Rent");
	fixture.perform(Command::RenameCategory {
		category_id: debt.clone(),
		name: "Boat payment".to_owned(),
	});
	fixture.perform(Command::SetCategoryKind {
		category_id: debt,
		kind: veritas_ffi::CategoryKind::DebtPrincipal,
	});
	let transfer_payee = fixture
		.session
		.payees()
		.unwrap()
		.into_iter()
		.find(|payee| payee.transfer_account_id.as_deref() == Some(loan.as_str()))
		.unwrap()
		.id;
	let transfer = fixture
		.session
		.perform(Command::AddTransaction {
			transaction: TransactionDraft {
				id: None,
				account_id: fixture.checking.clone(),
				date: "2027-02-03".to_owned(),
				amount: -18_250,
				payee_id: Some(transfer_payee),
				payee_name: None,
				category_id: None,
				notes: None,
				cleared: false,
				splits: Vec::new(),
			},
		})
		.unwrap()
		.entities
		.into_iter()
		.filter(|entity| entity.kind == EntityKind::Transaction)
		.filter_map(|entity| entity.id)
		.find(|id| fixture.session.register_row(id.clone()).unwrap().amount == -18_250)
		.unwrap();
	let id = fixture.categorize(&transfer, "Boat payment", "-182.50");
	let card = fixture.card(&id);
	assert_eq!(
		card.summary,
		"Put the $182.50 payment to Boat Loan on February 3 in the Boat payment envelope, so it will count as debt paydown."
	);
	assert_eq!(
		card.counted_before.as_deref(),
		Some("not counted in spending, debt paydown or savings until it has an envelope")
	);
	assert!(card.large.contains(&LARGE_KIND.to_owned()));
	assert_eq!(pair(&card, "Boat payment", "Spent"), (0, 18_250));
	assert_eq!(pair(&card, "Boat payment", "Available"), (398_000, 379_750));
	assert_eq!(
		card.transaction.as_ref().unwrap().payee.as_deref(),
		Some("Boat Loan"),
		"the register shows a transfer by its other account"
	);

	let purchase = fixture.row("2027-02-10", -4_000, None);
	let id = fixture.categorize(&purchase, "Groceries", "-40.00");
	let card = fixture.card(&id);
	assert!(
		card.summary.starts_with("Put the $40.00 payment to Payee ")
			&& card
				.summary
				.ends_with(" on February 10 in the Groceries envelope."),
		"{}",
		card.summary
	);
	assert_eq!(card.counted_before, None);
	assert_eq!(pair(&card, "Groceries", "Spent"), (41_000, 45_000));
	assert_eq!(pair(&card, "Groceries", "Available"), (2_000, -2_000));
	fixture.approve(&id, &card);
	let id = fixture.categorize(&purchase, "Dining", "-40.00");
	assert!(
		fixture
			.card(&id)
			.summary
			.ends_with(" on February 10 from Groceries to Dining.")
	);
}

fn line(amount: i64, notes: Option<&str>) -> SplitLineDraft {
	SplitLineDraft {
		id: None,
		amount,
		payee_id: None,
		payee_name: None,
		category_id: None,
		notes: notes.map(str::to_owned),
	}
}

/// A payment of 4000 to Corner Market on February 10, unless said otherwise.
struct Twin<'a> {
	payee: &'a str,
	account: &'a str,
	amount: i64,
	category: Option<&'a str>,
	notes: Option<&'a str>,
	splits: Vec<SplitLineDraft>,
}

impl Fixture {
	fn account(&self, name: &str, kind: NewAccountKind) -> String {
		self.session
			.perform(Command::CreateAccount {
				account: NewAccount {
					name: name.to_owned(),
					kind,
					starting_balance: 0,
					loan: None,
					savings_rate: None,
				},
			})
			.unwrap()
			.entities
			.into_iter()
			.find(|entity| entity.kind == EntityKind::Account)
			.and_then(|entity| entity.id)
			.unwrap()
	}

	fn twin(&self, twin: Twin<'_>) -> Vec<String> {
		self.session
			.perform(Command::AddTransaction {
				transaction: TransactionDraft {
					id: None,
					account_id: twin.account.to_owned(),
					date: "2027-02-10".to_owned(),
					amount: twin.amount,
					payee_id: None,
					payee_name: Some(twin.payee.to_owned()),
					category_id: twin.category.map(|name| self.category(name)),
					notes: twin.notes.map(str::to_owned),
					cleared: false,
					splits: twin.splits,
				},
			})
			.unwrap()
			.entities
			.into_iter()
			.filter(|entity| entity.kind == EntityKind::Transaction)
			.filter_map(|entity| entity.id)
			.collect()
	}

	/// A reply that matches one already waiting is refused, so each says something else.
	fn reason(&self) -> String {
		self.rows.set(self.rows.get() + 1);
		format!("Example {}.", self.rows.get())
	}

	fn asks_for(&self, transaction: &str, category: &str) -> String {
		self.import(json!([{
			"id": "t1", "op": "transaction.categorize",
			"transaction": { "transactionId": transaction },
			"category": self.category_ref(category),
			"reason": self.reason()
		}]))
	}

	fn puts_in(&self, transaction: &str, category: &str) -> String {
		self.card(&self.asks_for(transaction, category)).summary
	}
}

fn payment(account: &str) -> Twin<'_> {
	Twin {
		payee: "Corner Market",
		account,
		amount: -4_000,
		category: None,
		notes: None,
		splits: Vec::new(),
	}
}

/// PROP-9.2.6: two changes never lead with the same sentence.
#[test]
fn sc12_payments_that_would_read_the_same_say_what_tells_them_apart() {
	let fixture = Fixture::february(0);
	let checking = fixture.checking.clone();
	let first = fixture.twin(payment(&checking)).remove(0);
	assert_eq!(
		fixture.puts_in(&first, "Groceries"),
		"Put the $40.00 payment to Corner Market on February 10 in the Groceries envelope.",
		"nothing else reads the same, so nothing is added"
	);

	let card = fixture.account("Travel Card", NewAccountKind::CreditCard);
	let other = fixture.twin(payment(&card)).remove(0);
	let own = fixture
		.session
		.register_row(first.clone())
		.unwrap()
		.account_name;
	assert_eq!(
		fixture.puts_in(&first, "Groceries"),
		format!(
			"Put the $40.00 payment from {own} to Corner Market on February 10 in the Groceries envelope."
		)
	);
	assert_eq!(
		fixture.puts_in(&other, "Groceries"),
		"Put the $40.00 payment from Travel Card to Corner Market on February 10 in the Groceries envelope."
	);

	let noted = fixture
		.twin(Twin {
			notes: Some("birthday cake"),
			..payment(&card)
		})
		.remove(0);
	assert_eq!(
		fixture.puts_in(&noted, "Groceries"),
		"Put the $40.00 payment from Travel Card to Corner Market on February 10, the one with the note “birthday cake”, in the Groceries envelope."
	);
	assert_eq!(
		fixture.puts_in(&other, "Groceries"),
		"Put the $40.00 payment from Travel Card to Corner Market on February 10, the one with no note, in the Groceries envelope."
	);

	let filed = fixture
		.twin(Twin {
			category: Some("Dining"),
			notes: Some("birthday cake"),
			..payment(&card)
		})
		.remove(0);
	assert_eq!(
		fixture.puts_in(&filed, "Groceries"),
		"Change the envelope for the $40.00 payment from Travel Card to Corner Market on February 10, the one with the note “birthday cake”, from Dining to Groceries."
	);
	assert_eq!(
		fixture.puts_in(&noted, "Groceries"),
		"Put the $40.00 payment from Travel Card to Corner Market on February 10, the one with no envelope and the note “birthday cake”, in the Groceries envelope."
	);

	fixture.twin(payment(&card));
	assert_eq!(
		fixture.puts_in(&other, "Groceries"),
		"Put the $40.00 payment from Travel Card to Corner Market on February 10, one of 2 matching payments with no note, in the Groceries envelope."
	);
}

#[test]
fn sc11_a_split_or_an_approved_twin_is_not_alike() {
	let fixture = Fixture::february(0);
	let checking = fixture.checking.clone();
	let plain = fixture.twin(payment(&checking)).remove(0);
	fixture.twin(Twin {
		splits: vec![line(-1_000, None), line(-3_000, None)],
		..payment(&checking)
	});
	assert_eq!(
		fixture.puts_in(&plain, "Groceries"),
		"Put the $40.00 payment to Corner Market on February 10 in the Groceries envelope.",
		"a split can't be filed, so it isn't the other one"
	);

	let other = fixture.twin(payment(&checking)).remove(0);
	let own = fixture
		.session
		.register_row(plain.clone())
		.unwrap()
		.account_name;
	let id = fixture.asks_for(&plain, "Groceries");
	fixture.approve(&id, &fixture.card(&id));
	assert_eq!(
		fixture.card(&id).summary,
		format!(
			"Put the $40.00 payment from {own} to Corner Market on February 10 in the Groceries envelope."
		)
	);
	assert_eq!(
		fixture.puts_in(&other, "Groceries"),
		format!(
			"Put the $40.00 payment from {own} to Corner Market on February 10, the one with no envelope, in the Groceries envelope."
		)
	);
}

#[test]
fn sc12_lookalikes_name_the_envelope_and_the_note_together() {
	let fixture = Fixture::february(0);
	let checking = fixture.checking.clone();
	let filed = fixture
		.twin(Twin {
			category: Some("Dining"),
			..payment(&checking)
		})
		.remove(0);
	let bare = fixture.twin(payment(&checking)).remove(0);
	fixture.twin(Twin {
		notes: Some("milk"),
		..payment(&checking)
	});
	let own = fixture
		.session
		.register_row(bare.clone())
		.unwrap()
		.account_name;
	let sentence = |apart: &str| {
		format!(
			"Put the $40.00 payment from {own} to Corner Market on February 10, {apart}, in the Groceries envelope."
		)
	};
	assert_eq!(
		fixture.puts_in(&bare, "Groceries"),
		sentence("the one with no envelope and no note")
	);
	let id = fixture.asks_for(&filed, "Groceries");
	fixture
		.session
		.reject_proposal_change(id.clone(), fixture.card(&id).change_id)
		.unwrap();
	assert_eq!(
		fixture.card(&id).summary,
		sentence("the one in Dining with no note")
	);

	let card = fixture.account("Travel Card", NewAccountKind::CreditCard);
	let refund = |account: &str| {
		fixture
			.twin(Twin {
				amount: 4_000,
				..payment(account)
			})
			.remove(0)
	};
	refund(&checking);
	let refunded = refund(&card);
	assert!(
		fixture.puts_in(&refunded, "Groceries").starts_with(
			"Put the $40.00 deposit into Travel Card from Corner Market on February 10 in"
		),
		"{}",
		fixture.puts_in(&refunded, "Groceries")
	);
}

#[test]
fn a_card_names_the_payee_and_envelope_the_register_shows_after_a_merge() {
	let fixture = Fixture::february(0);
	let checking = fixture.checking.clone();
	let old = fixture
		.twin(Twin {
			category: Some("Dining"),
			..payment(&checking)
		})
		.remove(0);
	let twin = fixture
		.twin(Twin {
			category: Some("Fun money"),
			..payment(&checking)
		})
		.remove(0);
	fixture.perform(Command::DeleteCategoryMovingHistory {
		category_id: fixture.category("Dining"),
		to_category_id: fixture.category("Fun money"),
	});
	let own = fixture
		.session
		.register_row(old.clone())
		.unwrap()
		.account_name;
	let id = fixture.import(json!([{
		"id": "t1", "op": "transaction.categorize",
		"transaction": { "transactionId": old },
		"category": fixture.category_ref("Groceries"),
		"expect": { "categoryId": fixture.category("Fun money") },
		"reason": fixture.reason()
	}]));
	let card = fixture.card(&id);
	assert_eq!(
		card.summary,
		format!(
			"Change the envelope for the $40.00 payment from {own} to Corner Market on February 10, one of 2 matching payments, from Fun money to Groceries."
		)
	);
	assert!(card.stale.is_empty(), "{:?}", card.stale);
	assert!(
		card.figures
			.iter()
			.any(|figure| figure.subject == "Fun money" && figure.label == "Spent")
	);
	assert!(
		fixture
			.puts_in(&old, "Fun money")
			.contains("is already in the Fun money envelope")
	);

	let payee = |id: &str| {
		fixture
			.session
			.register_row(id.to_owned())
			.unwrap()
			.payee_id
			.unwrap()
	};
	let shop = fixture
		.twin(Twin {
			payee: "Corner Market Downtown",
			amount: -1_000,
			..payment(&checking)
		})
		.remove(0);
	fixture.perform(Command::MergePayees {
		target_payee_id: payee(&shop),
		payee_ids: vec![payee(&twin)],
	});
	assert_eq!(
		fixture.puts_in(&twin, "Groceries"),
		format!(
			"Change the envelope for the $40.00 payment from {own} to Corner Market Downtown on February 10, one of 2 matching payments, from Fun money to Groceries."
		)
	);
}

#[test]
fn sc13_equal_lines_of_one_split_say_what_tells_them_apart() {
	let fixture = Fixture::february(0);
	let checking = fixture.checking.clone();
	let lines = |splits: Vec<SplitLineDraft>| -> Vec<String> {
		let amount = splits.iter().map(|line| line.amount).sum();
		fixture
			.twin(Twin {
				amount,
				splits,
				..payment(&checking)
			})
			.into_iter()
			.filter(|id| {
				fixture
					.session
					.register_row(id.clone())
					.map_or(true, |row| row.amount != amount)
			})
			.map(|id| fixture.puts_in(&id, "Groceries"))
			.collect()
	};
	let own = fixture
		.session
		.accounts()
		.unwrap()
		.accounts
		.into_iter()
		.find(|account| account.id == checking)
		.unwrap()
		.name;
	let mut noted = lines(vec![line(-2_500, Some("milk")), line(-2_500, None)]);
	noted.sort();
	assert_eq!(
		noted,
		[
			format!(
				"Put the $25.00 line of the split payment from {own} to Corner Market on February 10, the one with no note, in the Groceries envelope."
			),
			format!(
				"Put the $25.00 line of the split payment from {own} to Corner Market on February 10, the one with the note “milk”, in the Groceries envelope."
			),
		]
	);
	for summary in lines(vec![line(-3_000, None), line(-3_000, None)]) {
		assert_eq!(
			summary,
			format!(
				"Put the $30.00 line of the split payment from {own} to Corner Market on February 10, one of 2 matching lines, in the Groceries envelope."
			)
		);
	}
}

#[test]
fn sc14_goals_and_accounts_that_share_a_name_are_told_apart() {
	let fixture = Fixture::february(0);
	let goal = || {
		let before: Vec<String> = fixture
			.session
			.goals(TODAY.to_owned())
			.unwrap()
			.goals
			.into_iter()
			.map(|goal| goal.id)
			.collect();
		fixture.perform(Command::CreateGoal {
			name: "Trip".to_owned(),
			target: 150_000,
			target_date: None,
			icon: None,
			color: None,
		});
		fixture
			.session
			.goals(TODAY.to_owned())
			.unwrap()
			.goals
			.into_iter()
			.find(|goal| !before.contains(&goal.id))
			.unwrap()
	};
	let raise = |id: &str| {
		let id = fixture.import(json!([
			{ "id": "g", "op": "goal.update", "goal": { "goalId": id, "name": "Trip" }, "target": "1800.00", "reason": fixture.reason() }
		]));
		fixture.card(&id)
	};
	let first = goal();
	assert_eq!(
		raise(&first.id).summary,
		"Raise the target for Trip from $1,500.00 to $1,800.00."
	);
	let (group, name) = fixture
		.month(ym(2027, 2))
		.groups
		.into_iter()
		.find(|group| {
			group
				.envelopes
				.iter()
				.any(|envelope| envelope.name == "Dining")
		})
		.map(|group| (group.id, group.name))
		.unwrap();
	fixture.perform(Command::MoveCategory {
		category_id: first.category_id.clone(),
		group_id: group,
		before_category_id: None,
	});
	let second = goal();
	let card = raise(&first.id);
	assert_eq!(
		card.summary,
		format!("Raise the target for Trip ({name}) from $1,500.00 to $1,800.00.")
	);
	assert!(
		card.figures
			.iter()
			.all(|figure| figure.subject == format!("Trip ({name})"))
	);
	assert_eq!(
		raise(&second.id).summary,
		"Raise the target for Trip (Goals) from $1,500.00 to $1,800.00."
	);
	let id = fixture.import(json!([
		{ "id": "g", "op": "goal.update", "goal": { "name": "Trip" }, "target": "1800.00", "reason": fixture.reason() }
	]));
	let ProposalCardStatus::NeedsPick { unresolved } = fixture.card(&id).status else {
		panic!("two goals have that name");
	};
	let mut labels: Vec<String> = unresolved[0]
		.choices
		.iter()
		.map(|choice| choice.label.clone())
		.collect();
	labels.sort();
	let mut expected = vec![format!("Trip ({name})"), "Trip (Goals)".to_owned()];
	expected.sort();
	assert_eq!(labels, expected);

	let old = fixture.account("Everyday", NewAccountKind::Checking);
	fixture.twin(payment(&old));
	fixture.perform(Command::CloseAccount {
		account_id: old.clone(),
		transfer_to_account_id: Some(fixture.checking.clone()),
		category_id: None,
		final_interest: None,
	});
	let rule = |id: &str| {
		let id = fixture.import(json!([{
			"id": "r", "op": "rule.create", "match": "all",
			"conditions": [{ "field": "account", "op": "is", "value": { "accountId": id, "name": "Everyday" } }],
			"actions": [{ "field": "category", "value": fixture.category_ref("Groceries") }],
			"reason": fixture.reason()
		}]));
		fixture.card(&id).summary
	};
	let same_type = fixture.account("Everyday", NewAccountKind::Checking);
	assert!(
		rule(&same_type).ends_with("when the account is Everyday (open)."),
		"{}",
		rule(&same_type)
	);
	assert!(rule(&old).ends_with("when the account is Everyday (closed)."));
	fixture.perform(Command::RenameAccount {
		account_id: same_type,
		name: "Daily".to_owned(),
	});
	let savings = fixture.account("Everyday", NewAccountKind::Savings);
	assert!(rule(&savings).ends_with("when the account is Everyday (Savings)."));
	assert!(rule(&old).ends_with("when the account is Everyday (Checking)."));
}

#[test]
fn sc10_a_refused_or_decided_card_restates_what_was_asked_with_no_before_figure() {
	let fixture = Fixture::february(0);
	let (salary, groceries) = (
		fixture.category_ref("Salary"),
		fixture.category_ref("Groceries"),
	);
	let id = fixture.import(json!([
		{ "id": "no", "op": "budget.set", "month": "2027-02", "category": salary, "amount": "5000.00", "reason": "Example." },
		{ "id": "yes", "op": "budget.set", "month": "2027-02", "category": groceries, "amount": "450.00", "reason": "Example." },
		{ "id": "lost", "op": "budget.set", "month": "2028-01", "category": { "name": "Gym" }, "amount": "10.00", "reason": "Example." },
		{ "id": "later", "op": "account.create", "reason": "Example." }
	]));
	let cards = fixture.cards(&id);
	assert_eq!(refused(&cards[0]), NO_INCOME_BUDGET);
	assert_eq!(
		cards[0].summary,
		"Set the February budget for Salary to $5,000.00."
	);
	fixture.approve(&id, &cards[1]);
	assert_eq!(
		fixture.cards(&id)[1].summary,
		"Set the February budget for Groceries to $450.00."
	);
	assert_eq!(
		cards[2].summary,
		"Set the January 2028 budget for “Gym” to $10.00."
	);
	assert_eq!(
		cards[3].summary,
		"The AI app asked for a change we can't read."
	);
	assert!(cards.iter().all(|card| card.reason == "Example."));
}

#[test]
fn dismissing_all_leaves_decided_changes_alone_and_undoes_in_one_step() {
	let fixture = Fixture::february(0);
	let set = |id: &str, name: &str, amount: &str| json!({ "id": id, "op": "budget.set", "month": "2027-02", "category": fixture.category_ref(name), "amount": amount, "reason": "Example." });
	let id = fixture.import(json!([
		set("one", "Groceries", "450.00"),
		set("two", "Dining", "80.00"),
		set("three", "Rent", "900.00"),
		{ "id": "unreadable", "op": "account.create", "reason": "Example." }
	]));
	fixture.approve(&id, &fixture.cards(&id)[0]);
	let states = || -> Vec<ProposalChangeState> {
		fixture.cards(&id).iter().map(|card| card.state).collect()
	};
	let (approved, waiting, dismissed) = (
		ProposalChangeState::Approved,
		ProposalChangeState::Pending,
		ProposalChangeState::Rejected,
	);

	fixture.session.reject_waiting_changes(id.clone()).unwrap();
	assert_eq!(states(), [approved, dismissed, dismissed, dismissed]);
	assert_eq!(fixture.session.proposal_pending_changes().unwrap(), 0);

	let undo = fixture.session.state().unwrap().undo_name;
	fixture.session.reject_waiting_changes(id.clone()).unwrap();
	assert_eq!(fixture.session.state().unwrap().undo_name, undo);

	fixture.session.undo().unwrap();
	assert_eq!(states(), [approved, waiting, waiting, waiting]);
}

const FEBRUARY: &str = "2027-02";

/// PROP-11's examples: To Budget is 31200, and a change is large from 25000.
struct Grouped {
	fixture: Fixture,
	reply: String,
}

fn set(fixture: &Fixture, id: &str, name: &str, amount: &str) -> Value {
	json!({
		"id": id, "op": "budget.set", "month": FEBRUARY, "category": fixture.category_ref(name),
		"amount": amount, "expect": { "budgeted": text_amount(fixture.figures(ym(2027, 2), name).0) },
		"reason": "Example."
	})
}

fn text_amount(cents: i64) -> String {
	format!("{}.{:02}", cents / 100, cents % 100)
}

impl Grouped {
	fn new(to_budget: i64, more: impl Fn(&Fixture) -> Vec<Value>) -> Self {
		let fixture = Fixture::new();
		let february = ym(2027, 2);
		fixture.row("2027-02-01", 500_000, Some("Salary"));
		fixture.perform(Command::RenameCategory {
			category_id: fixture.category("Fuel and Transit"),
			name: "Gifts".to_owned(),
		});
		for (name, amount) in [
			("Rent", 410_000 - to_budget),
			("Fun money", 20_000),
			("Dining", 25_000),
			("Groceries", 40_000),
			("Gifts", 5_000),
		] {
			fixture.budget(february, name, amount);
		}
		assert_eq!(fixture.month(february).to_budget, to_budget);
		let reply = fixture.import(Value::Array(more(&fixture)));
		Grouped { fixture, reply }
	}

	/// A, B and C.
	fn three() -> Self {
		Self::new(31_200, three)
	}

	fn groups(&self) -> Vec<ProposalGroup> {
		self.fixture
			.session
			.proposal(self.reply.clone(), TODAY.to_owned(), Vec::new())
			.unwrap()
			.groups
	}

	fn only(&self) -> ProposalGroup {
		let mut groups = self.groups();
		assert_eq!(groups.len(), 1);
		groups.remove(0)
	}

	fn checked(&self, checked: &[&str]) -> ProposalGroup {
		self.fixture
			.session
			.proposal_group(
				self.reply.clone(),
				ym(2027, 2),
				names(checked),
				Vec::new(),
				TODAY.to_owned(),
			)
			.unwrap()
			.unwrap()
	}

	fn approve(&self, checked: &[&str], fingerprint: &str) -> ProposalGroupApproval {
		self.fixture
			.session
			.approve_proposal_group(
				self.reply.clone(),
				ym(2027, 2),
				names(checked),
				Vec::new(),
				fingerprint.to_owned(),
				TODAY.to_owned(),
			)
			.unwrap()
	}

	fn applies(&self, checked: &[&str]) {
		let shown = self.checked(checked);
		let done = self.approve(checked, &shown.fingerprint);
		assert!(
			matches!(done, ProposalGroupApproval::Applied { .. }),
			"{done:?}"
		);
	}

	/// To Budget, then what is budgeted for each envelope.
	fn budget(&self) -> (i64, [i64; 4]) {
		let february = ym(2027, 2);
		(
			self.fixture.month(february).to_budget,
			["Groceries", "Dining", "Fun money", "Gifts"]
				.map(|name| self.fixture.figures(february, name).0),
		)
	}

	fn states(&self) -> Vec<ProposalChangeState> {
		let cards = self.fixture.cards(&self.reply);
		cards.iter().map(|card| card.state).collect()
	}

	fn undo_name(&self) -> Option<String> {
		self.fixture.session.state().unwrap().undo_name
	}
}

fn names(ids: &[&str]) -> Vec<String> {
	ids.iter().map(|id| (*id).to_owned()).collect()
}

fn three(fixture: &Fixture) -> Vec<Value> {
	vec![
		set(fixture, "a", "Groceries", "450.00"),
		json!({
			"id": "b", "op": "budget.move", "month": FEBRUARY,
			"from": fixture.category_ref("Dining"), "to": fixture.category_ref("Fun money"),
			"amount": "40.00", "reason": "Example."
		}),
		set(fixture, "c", "Gifts", "110.00"),
	]
}

fn pairs(group: &ProposalGroup) -> Vec<(i64, i64)> {
	group
		.to_budget
		.iter()
		.map(|pair| (pair.before, pair.after))
		.collect()
}

#[test]
fn g1_to_g3_to_budget_follows_the_checked_changes_and_each_row_keeps_its_own_figures() {
	let book = Grouped::three();
	let group = book.only();
	assert_eq!(group.title, "3 budget changes for February");
	assert_eq!(
		(group.month, &group.change_ids),
		(ym(2027, 2), &names(&["a", "b", "c"]))
	);
	assert_eq!(pairs(&group), [(31_200, 20_200)], "G-1");
	assert!(group.warnings.is_empty());
	assert_eq!(
		group.details[..3],
		book.fixture
			.cards(&book.reply)
			.iter()
			.map(|card| card.summary.clone())
			.collect::<Vec<_>>()
	);
	assert_eq!(
		group.details[3..],
		[
			LATER_MONTHS,
			"The AI app didn't say which amounts it saw for Dining and Fun money, so we couldn't check whether they've changed since."
		]
	);

	assert_eq!(pairs(&book.checked(&["b", "a"])), [(31_200, 26_200)], "G-2");
	let alone = book.checked(&["b"]);
	assert!(alone.to_budget.is_empty(), "G-3");
	assert!(alone.details.iter().any(|line| line == NO_EFFECT));
	assert!(book.checked(&[]).to_budget.is_empty());
	let card = &book.fixture.cards(&book.reply)[2];
	assert_eq!(
		pair(card, "Gifts (Transportation)", "Budgeted"),
		(5_000, 11_000)
	);
}

#[test]
fn g2_an_unchecked_change_waits_and_one_left_alone_is_a_card_again() {
	let book = Grouped::three();
	book.applies(&["a", "b"]);
	let (approved, waiting) = (ProposalChangeState::Approved, ProposalChangeState::Pending);
	assert_eq!(book.budget(), (26_200, [45_000, 21_000, 24_000, 5_000]));
	assert_eq!(book.states(), [approved, approved, waiting]);
	assert!(book.groups().is_empty());
	assert_eq!(
		book.fixture.cards(&book.reply)[2].to_budget,
		[to_budget(ym(2027, 2), 26_200, 20_200)]
	);
}

#[test]
fn g4_and_g5_a_second_change_to_an_envelope_and_a_large_one_keep_their_own_cards() {
	let book = Grouped::new(31_200, |fixture| {
		let mut changes = three(fixture);
		changes.push(set(fixture, "again", "Groceries", "470.00"));
		changes.push(set(fixture, "large", "Rent", "4038.00"));
		changes
	});
	assert_eq!(book.only().change_ids, names(&["a", "b", "c"]));
	let large = &book.fixture.cards(&book.reply)[4];
	assert_eq!(large.large, [LARGE_SHARE]);

	let alone = Grouped::new(31_200, |fixture| {
		vec![set(fixture, "a", "Groceries", "450.00")]
	});
	assert!(alone.groups().is_empty(), "a group has two or more");
}

#[test]
fn g6_changes_clean_alone_warn_when_together_they_go_below_zero() {
	let book = Grouped::new(10_000, |fixture| {
		vec![
			set(fixture, "a", "Groceries", "460.00"),
			set(fixture, "c", "Gifts", "110.00"),
		]
	});
	let group = book.only();
	assert_eq!(pairs(&group), [(10_000, -2_000)]);
	assert_eq!(
		group.warnings,
		[
			"The checked changes leave To Budget $20.00 below zero in February 2027, so more is budgeted than you have."
		]
	);
	assert!(book.checked(&["a"]).warnings.is_empty());
	book.applies(&["a", "c"]);
	assert_eq!(book.budget().0, -2_000, "it warns and doesn't block");
}

#[test]
fn g7_a_figure_that_moved_applies_nothing_and_the_group_is_worked_out_again() {
	let book = Grouped::three();
	let shown = book.only();
	book.fixture.budget(ym(2027, 2), "Gifts", 6_000);
	let before = (book.budget(), book.states(), book.undo_name());
	assert_eq!(
		book.approve(&["a", "b", "c"], &shown.fingerprint),
		ProposalGroupApproval::Changed {
			message: "These figures changed after you opened this card, so we didn't approve any of them. If they still look right, approve them again.".to_owned()
		}
	);
	assert_eq!((book.budget(), book.states(), book.undo_name()), before);
	assert_eq!(
		book.only().change_ids,
		names(&["a", "b"]),
		"Gifts isn't what the AI app saw"
	);
	assert_ne!(book.checked(&["a", "b"]).fingerprint, shown.fingerprint);
}

// Ticks reuse what the page worked out, and only while nothing has changed.
#[test]
fn a_tick_follows_every_change_to_the_budget_since_the_page_was_read() {
	let book = Grouped::three();
	let all = ["a", "b", "c"];
	let shown = book.only();
	assert_eq!(book.checked(&all), shown);

	let february = ym(2027, 2);
	book.fixture.budget(february, "Rent", 380_000);
	let moved = book.checked(&all);
	assert_eq!(pairs(&moved), [(30_000, 19_000)]);
	assert_eq!(moved, book.only());
	book.fixture.session.undo().unwrap();
	assert_eq!(book.checked(&all), shown);

	book.fixture.budget(february, "Gifts", 6_000);
	assert_eq!(book.checked(&["a", "b"]).change_ids, names(&["a", "b"]));
	book.fixture.budget(february, "Groceries", 41_000);
	assert!(book.groups().is_empty());
	let (reply, checked) = (book.reply.clone(), names(&["a"]));
	let session = &book.fixture.session;
	let gone = session.proposal_group(reply, february, checked, Vec::new(), TODAY.to_owned());
	assert_eq!(gone.unwrap(), None);
}

#[test]
fn g8_one_undo_puts_a_whole_group_back() {
	let book = Grouped::three();
	let before = book.budget();
	book.applies(&["a", "b", "c"]);
	assert_eq!(book.budget(), (20_200, [45_000, 21_000, 24_000, 11_000]));
	assert_eq!(book.undo_name().as_deref(), Some("Approve Suggestions"));
	book.fixture.session.undo().unwrap();
	assert_eq!(book.budget(), before);
	assert_eq!(book.states(), [ProposalChangeState::Pending; 3]);
	assert_eq!(book.only().change_ids, names(&["a", "b", "c"]));

	book.applies(&["b"]);
	assert_eq!(book.undo_name().as_deref(), Some("Approve Suggestion"));
}

#[test]
fn dismissing_from_a_group_leaves_the_unchecked_waiting_and_undoes_in_one_step() {
	let book = Grouped::three();
	let before = book.budget();
	book.fixture
		.session
		.reject_proposal_changes(book.reply.clone(), names(&["a", "c"]))
		.unwrap();
	let (waiting, dismissed) = (ProposalChangeState::Pending, ProposalChangeState::Rejected);
	assert_eq!(book.states(), [dismissed, waiting, dismissed]);
	assert_eq!(book.budget(), before);
	assert_eq!(book.undo_name().as_deref(), Some("Dismiss Suggestions"));
	book.fixture.session.undo().unwrap();
	assert_eq!(book.states(), [waiting; 3]);
	let twice = book
		.fixture
		.session
		.reject_proposal_changes(book.reply.clone(), names(&["a", "nope"]));
	assert!(twice.is_err());
	assert_eq!(book.states(), [waiting; 3], "all or none");
}
