#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! D87 phase 2 through the exported API the way Swift drives it: a proposal
//! is pasted or left by another AI app, each change gets a card computed on
//! a copy, and only a click on that change applies it, as one undo step.

use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;

use serde_json::{Value, json};
use veritas_ffi::{
	CancelToken, Command, EntityKind, FfiError, Month, ProposalApproval, ProposalCard,
	ProposalCardStatus, ProposalChangeState, ProposalPick, ProposalSource, ProposalValue, Session,
	SnapshotKind, SplitLineDraft, TransactionDraft,
};

const TODAY: &str = "2026-11-13";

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
			"ffi-proposals-{label}-{}-{}",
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

fn import(scratch: &Scratch) -> Arc<Session> {
	let zip =
		Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/all-features.zip");
	let session = block_on(Session::import_actual_zip(
		zip.display().to_string(),
		scratch.0.join("budget").display().to_string(),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	session.budget_month(month(), TODAY.to_owned()).unwrap();
	session
}

fn month() -> Month {
	Month {
		year: 2026,
		month: 11,
	}
}

struct Envelope {
	id: String,
	name: String,
	budgeted: i64,
	available: i64,
}

/// The expense envelopes of November, as the Budget screen reads them.
fn envelopes(session: &Session) -> Vec<Envelope> {
	session
		.budget_month(month(), TODAY.to_owned())
		.unwrap()
		.groups
		.into_iter()
		.filter(|group| !group.is_income)
		.flat_map(|group| group.envelopes)
		.map(|envelope| Envelope {
			id: envelope.id,
			name: envelope.name,
			budgeted: envelope.budgeted,
			available: envelope.available,
		})
		.collect()
}

fn envelope(session: &Session, id: &str) -> Envelope {
	envelopes(session)
		.into_iter()
		.find(|envelope| envelope.id == id)
		.unwrap()
}

fn to_budget(session: &Session) -> i64 {
	session
		.budget_month(month(), TODAY.to_owned())
		.unwrap()
		.to_budget
}

fn budget_id(session: &Session) -> String {
	session.document_header().unwrap().budget_id
}

fn proposal(session: &Session, changes: Value) -> String {
	serde_json::to_string_pretty(&json!({
		"format": "veritas.proposal",
		"version": 1,
		"basedOn": { "budgetId": budget_id(session), "asOf": "2026-11-13T14:02:11Z" },
		"title": "Tidy November",
		"changes": changes,
	}))
	.unwrap()
}

fn chat(json: &str) -> String {
	format!("Here is what I suggest.\n\n```json\n{json}\n```\n\nApprove what you like.")
}

fn import_text(session: &Session, text: String) -> String {
	session
		.import_proposal(text, ProposalSource::Paste)
		.unwrap()
		.proposal_id
}

fn cards(session: &Session, id: &str) -> Vec<ProposalCard> {
	session
		.proposal(id.to_owned(), TODAY.to_owned(), Vec::new())
		.unwrap()
		.cards
}

fn card(session: &Session, id: &str, change: &str) -> ProposalCard {
	cards(session, id)
		.into_iter()
		.find(|card| card.change_id == change)
		.unwrap()
}

fn approve(session: &Session, id: &str, card: &ProposalCard, anyway: bool) -> ProposalApproval {
	session
		.approve_proposal_change(
			id.to_owned(),
			card.change_id.clone(),
			Vec::new(),
			card.fingerprint.clone(),
			anyway,
			TODAY.to_owned(),
		)
		.unwrap()
}

fn message(error: FfiError) -> String {
	match error {
		FfiError::Invalid { message } => message,
		other => panic!("expected a message for the person, got {other:?}"),
	}
}

fn amount_of(value: &ProposalValue) -> i64 {
	match value {
		ProposalValue::Amount { amount } => *amount,
		other => panic!("not an amount: {other:?}"),
	}
}

fn money(cents: i64) -> String {
	let sign = if cents < 0 { "-" } else { "" };
	format!("{sign}{}.{:02}", cents.abs() / 100, cents.abs() % 100)
}

fn bulk_snapshots(session: &Session) -> usize {
	session
		.snapshots()
		.unwrap()
		.iter()
		.filter(|snapshot| snapshot.reason == SnapshotKind::BulkEdit)
		.count()
}

fn two_envelopes(session: &Session) -> (Envelope, Envelope) {
	let mut list = envelopes(session).into_iter();
	(list.next().unwrap(), list.next().unwrap())
}

#[test]
fn a_pasted_chat_answer_lands_in_the_inbox_and_undo_takes_it_out() {
	let scratch = Scratch::new("paste");
	let session = import(&scratch);
	let (from, to) = two_envelopes(&session);
	let text = chat(&proposal(
		&session,
		json!([{
			"id": "c1", "op": "budget.move", "month": "2026-11",
			"from": { "categoryId": from.id, "name": from.name },
			"to": { "categoryId": to.id, "name": to.name },
			"amount": "1.00", "reason": "A small move."
		}]),
	));
	let imported = session
		.import_proposal(text.clone(), ProposalSource::Paste)
		.unwrap();
	assert_eq!(imported.title, "Tidy November");
	assert_eq!(imported.changes, 1);
	let list = session.proposals().unwrap();
	assert_eq!(list.len(), 1);
	assert_eq!(list[0].pending, 1);
	assert_eq!(list[0].source, ProposalSource::Paste);
	assert_eq!(list[0].as_of, "2026-11-13T14:02:11Z");
	assert_eq!(session.proposal_pending_changes().unwrap(), 1);
	assert_eq!(
		session.state().unwrap().undo_name.as_deref(),
		Some("Add Suggestion")
	);

	let again = session
		.import_proposal(text, ProposalSource::File)
		.unwrap_err();
	assert_eq!(
		message(again),
		"These suggestions are already waiting for review."
	);

	session.undo().unwrap();
	assert!(session.proposals().unwrap().is_empty());
	session.redo().unwrap();
	assert_eq!(session.proposals().unwrap().len(), 1);
}

#[test]
fn a_proposal_for_another_budget_or_not_a_proposal_is_refused_with_a_reason() {
	let scratch = Scratch::new("refused");
	let session = import(&scratch);
	let other = proposal(
		&session,
		json!([{ "id": "c1", "op": "goal.create", "name": "Trip", "target": "100.00", "reason": "r" }]),
	)
	.replace(&budget_id(&session), "someone-elses-budget");
	assert_eq!(
		message(
			session
				.import_proposal(other, ProposalSource::Paste)
				.unwrap_err()
		),
		"These suggestions were made for a different budget."
	);
	let newer = proposal(&session, json!([])).replace("\"version\": 1", "\"version\": 2");
	assert_eq!(
		message(
			session
				.import_proposal(newer, ProposalSource::Paste)
				.unwrap_err()
		),
		"These suggestions were written for a newer version of Veritas. Give the AI app the text from Copy Instructions, and ask it again."
	);
	assert!(
		session
			.import_proposal(
				"Sorry, I can't help with that.".to_owned(),
				ProposalSource::Paste
			)
			.is_err()
	);
	assert!(
		session
			.import_proposal("{}".to_owned(), ProposalSource::OtherApp)
			.is_err(),
		"other AI apps come in through their folder"
	);
	assert!(session.proposals().unwrap().is_empty());
}

#[test]
fn a_move_card_shows_the_real_figures_and_one_click_applies_it_as_one_undo_step() {
	let scratch = Scratch::new("move");
	let session = import(&scratch);
	let (from, to) = two_envelopes(&session);
	let before_to_budget = to_budget(&session);
	let id = import_text(
		&session,
		proposal(
			&session,
			json!([
				{
					"id": "c1", "op": "budget.move", "month": "2026-11",
					"from": { "categoryId": from.id, "name": from.name },
					"to": { "categoryId": to.id, "name": to.name },
					"amount": "12.34",
					"expect": { "fromAvailable": money(from.available) },
					"reason": "Cover it."
				},
				{
					"id": "c2", "op": "budget.set", "month": "2026-11",
					"category": { "categoryId": to.id, "name": to.name },
					"amount": money(to.budgeted + 100), "reason": "Round it."
				}
			]),
		),
	);
	let shown = card(&session, &id, "c1");
	assert_eq!(shown.status, ProposalCardStatus::Ready);
	assert!(shown.approvable);
	assert!(shown.stale.is_empty());
	let figure = |subject: &str, label: &str| {
		shown
			.figures
			.iter()
			.find(|figure| figure.subject == subject && figure.label == label)
			.unwrap()
			.clone()
	};
	let from_available = figure(&from.name, "Available");
	assert_eq!(amount_of(&from_available.before), from.available);
	assert_eq!(amount_of(&from_available.after), from.available - 1234);
	let to_budgeted = figure(&to.name, "Budgeted");
	assert_eq!(amount_of(&to_budgeted.after), to.budgeted + 1234);
	assert!(shown.to_budget.is_empty());
	assert_eq!(shown.notes[0], "To Budget stays the same.");
	assert!(
		shown.notes.contains(
			&"Later months build on this one, so their figures can change too.".to_owned()
		),
		"the budget has months after November"
	);
	assert_eq!(
		envelope(&session, &from.id).available,
		from.available,
		"a card changes nothing"
	);

	let snapshots = bulk_snapshots(&session);
	let ProposalApproval::Applied { change } = approve(&session, &id, &shown, false) else {
		panic!("the click applies it");
	};
	assert!(!change.entities.is_empty());
	assert_eq!(
		envelope(&session, &from.id).available,
		from.available - 1234
	);
	assert_eq!(envelope(&session, &to.id).budgeted, to.budgeted + 1234);
	assert_eq!(to_budget(&session), before_to_budget);
	assert_eq!(bulk_snapshots(&session), snapshots + 1, "a snapshot first");
	assert_eq!(
		session.state().unwrap().undo_name.as_deref(),
		Some("Approve Suggestion")
	);
	assert_eq!(
		card(&session, &id, "c1").state,
		ProposalChangeState::Approved
	);

	let second = card(&session, &id, "c2");
	assert_eq!(second.status, ProposalCardStatus::Ready);
	assert_eq!(
		second.to_budget.len(),
		1,
		"setting the cell moves To Budget"
	);
	assert_eq!(second.to_budget[0].before, before_to_budget);
	assert_eq!(
		second.to_budget[0].after,
		before_to_budget + 1134,
		"the cell goes from {} to {}",
		to.budgeted + 1234,
		to.budgeted + 100
	);
	assert!(second.notes.contains(
		&"The AI app didn't say which amounts it saw, so we couldn't check whether they've changed since.".to_owned()
	));
	let ProposalApproval::Applied { .. } = approve(&session, &id, &second, false) else {
		panic!("the second change applies");
	};
	assert_eq!(
		bulk_snapshots(&session),
		snapshots + 1,
		"only the first change from a proposal snapshots"
	);
	assert_eq!(session.proposal_pending_changes().unwrap(), 0);

	session.undo().unwrap();
	session.undo().unwrap();
	assert_eq!(envelope(&session, &from.id).available, from.available);
	assert_eq!(envelope(&session, &to.id).budgeted, to.budgeted);
	assert_eq!(
		card(&session, &id, "c1").state,
		ProposalChangeState::Pending
	);
	assert_eq!(session.proposal_pending_changes().unwrap(), 2);
}

#[test]
fn figures_the_ai_did_not_see_need_a_second_click() {
	let scratch = Scratch::new("stale");
	let session = import(&scratch);
	let (from, to) = two_envelopes(&session);
	let id = import_text(
		&session,
		proposal(
			&session,
			json!([{
				"id": "c1", "op": "budget.move", "month": "2026-11",
				"from": { "categoryId": from.id, "name": from.name },
				"to": { "categoryId": to.id, "name": to.name },
				"amount": "1.00",
				"expect": { "fromAvailable": money(from.available + 5000) },
				"reason": "Cover it."
			}]),
		),
	);
	let shown = card(&session, &id, "c1");
	assert_eq!(shown.stale.len(), 1);
	assert!(shown.stale[0].contains(" when the AI app looked, and it's "));
	assert!(!shown.notes.contains(
		&"The AI app didn't say which amounts it saw, so we couldn't check whether they've changed since.".to_owned()
	));
	let ProposalApproval::NeedsConfirmation { card: again } = approve(&session, &id, &shown, false)
	else {
		panic!("a stale change waits for a second click");
	};
	assert_eq!(envelope(&session, &from.id).available, from.available);
	let ProposalApproval::Applied { .. } = approve(&session, &id, &again, true) else {
		panic!("Approve Anyway applies it");
	};
	assert_eq!(envelope(&session, &from.id).available, from.available - 100);
}

#[test]
fn a_figure_that_moved_after_the_card_was_shown_stops_the_click() {
	let scratch = Scratch::new("moved");
	let session = import(&scratch);
	let (from, to) = two_envelopes(&session);
	let id = import_text(
		&session,
		proposal(
			&session,
			json!([{
				"id": "c1", "op": "budget.move", "month": "2026-11",
				"from": { "categoryId": from.id, "name": from.name },
				"to": { "categoryId": to.id, "name": to.name },
				"amount": "1.00", "reason": "Cover it."
			}]),
		),
	);
	let shown = card(&session, &id, "c1");
	session
		.perform(Command::SetBudget {
			month: month(),
			category_id: from.id.clone(),
			amount: from.budgeted + 777,
		})
		.unwrap();
	let ProposalApproval::Changed {
		card: fresh,
		message,
	} = approve(&session, &id, &shown, false)
	else {
		panic!("nothing applies when a figure moved");
	};
	assert_eq!(
		message,
		"These figures changed after you opened this card, so we haven't approved it yet. If they still look right, approve it again."
	);
	assert_ne!(fresh.fingerprint, shown.fingerprint);
	assert_eq!(envelope(&session, &from.id).budgeted, from.budgeted + 777);
	let ProposalApproval::Applied { .. } = approve(&session, &id, &fresh, false) else {
		panic!("the fresh card applies");
	};
}

#[test]
fn reject_and_remove_are_undo_steps() {
	let scratch = Scratch::new("reject");
	let session = import(&scratch);
	let id = import_text(
		&session,
		proposal(
			&session,
			json!([
				{ "id": "c1", "op": "goal.create", "name": "Trip", "target": "100.00", "reason": "r" },
				{ "id": "c2", "op": "goal.create", "name": "Bike", "target": "200.00", "reason": "r" }
			]),
		),
	);
	session
		.reject_proposal_change(id.clone(), "c1".to_owned())
		.unwrap();
	assert_eq!(
		session.state().unwrap().undo_name.as_deref(),
		Some("Dismiss Suggestion")
	);
	assert_eq!(
		card(&session, &id, "c1").state,
		ProposalChangeState::Rejected
	);
	assert_eq!(session.proposals().unwrap()[0].rejected, 1);
	assert!(
		session
			.reject_proposal_change(id.clone(), "c1".to_owned())
			.is_err()
	);
	session.undo().unwrap();
	assert_eq!(
		card(&session, &id, "c1").state,
		ProposalChangeState::Pending
	);

	session.remove_proposal(id.clone()).unwrap();
	assert_eq!(
		session.state().unwrap().undo_name.as_deref(),
		Some("Remove Suggestion")
	);
	assert!(session.proposals().unwrap().is_empty());
	session.undo().unwrap();
	assert_eq!(session.proposals().unwrap().len(), 1);
}

#[test]
fn a_goal_and_a_rule_say_they_leave_to_budget_alone() {
	let scratch = Scratch::new("goal-rule");
	let session = import(&scratch);
	let (category, _) = two_envelopes(&session);
	let id = import_text(
		&session,
		proposal(
			&session,
			json!([
				{ "id": "g1", "op": "goal.create", "name": "Summer trip", "target": "1800.00", "targetDate": "2027-06-30", "reason": "r" },
				{
					"id": "r1", "op": "rule.create",
					"conditions": [{ "field": "importedPayee", "op": "contains", "value": "STARBUCKS" }],
					"actions": [{ "field": "category", "value": { "categoryId": category.id, "name": category.name } }],
					"reason": "r"
				}
			]),
		),
	);
	let goal = card(&session, &id, "g1");
	assert_eq!(goal.status, ProposalCardStatus::Ready);
	assert_eq!(
		goal.notes,
		vec![
			"This is a new goal, and it gets its own envelope.".to_owned(),
			"To Budget stays the same, because a goal doesn't set money aside until you budget for it.".to_owned()
		]
	);
	let target = goal
		.figures
		.iter()
		.find(|figure| figure.label == "Target")
		.unwrap();
	assert_eq!(target.after, ProposalValue::Amount { amount: 180_000 });
	assert_eq!(target.before, ProposalValue::Nothing);
	let goals_before = session.goals(TODAY.to_owned()).unwrap().goals.len();
	let ProposalApproval::Applied { .. } = approve(&session, &id, &goal, false) else {
		panic!("the goal is created");
	};
	assert_eq!(
		session.goals(TODAY.to_owned()).unwrap().goals.len(),
		goals_before + 1
	);

	let rule = card(&session, &id, "r1");
	assert_eq!(rule.status, ProposalCardStatus::Ready);
	assert!(rule.rule.is_some());
	assert!(rule.to_budget.is_empty());
	assert_eq!(
		rule.notes,
		vec![
			"To Budget stays the same for now, because a rule only acts on transactions added after it."
				.to_owned()
		]
	);
	assert!(
		rule.rule_matches
			.as_deref()
			.is_some_and(|text| text.contains(" match") && text.contains(" this rule"))
	);
	let rules_before = session.rules().unwrap().len();
	let ProposalApproval::Applied { .. } = approve(&session, &id, &rule, false) else {
		panic!("the rule is created");
	};
	assert_eq!(session.rules().unwrap().len(), rules_before + 1);
}

fn add(session: &Session, transaction: TransactionDraft) -> String {
	session
		.perform(Command::AddTransaction { transaction })
		.unwrap()
		.entities
		.iter()
		.find(|entity| entity.kind == EntityKind::Transaction)
		.and_then(|entity| entity.id.clone())
		.unwrap()
}

fn account(session: &Session) -> String {
	session
		.accounts()
		.unwrap()
		.accounts
		.into_iter()
		.find(|account| !account.off_budget && !account.closed)
		.unwrap()
		.id
}

#[test]
fn categorizing_says_what_it_files_and_a_split_total_is_refused() {
	let scratch = Scratch::new("categorize");
	let session = import(&scratch);
	let (category, other) = two_envelopes(&session);
	let account = account(&session);
	let plain = add(
		&session,
		TransactionDraft {
			id: None,
			account_id: account.clone(),
			date: "2026-11-10".to_owned(),
			amount: -4_250,
			payee_id: None,
			payee_name: Some("Corner Cafe".to_owned()),
			category_id: None,
			notes: None,
			cleared: false,
			splits: Vec::new(),
		},
	);
	let split = "5b1c2d3e-0000-4000-8000-00000000a11d".to_owned();
	add(
		&session,
		TransactionDraft {
			id: Some(split.clone()),
			account_id: account,
			date: "2026-11-11".to_owned(),
			amount: -3_000,
			payee_id: None,
			payee_name: Some("Market".to_owned()),
			category_id: None,
			notes: None,
			cleared: false,
			splits: vec![
				SplitLineDraft {
					id: None,
					amount: -1_000,
					payee_id: None,
					payee_name: None,
					category_id: Some(other.id.clone()),
					notes: None,
				},
				SplitLineDraft {
					id: None,
					amount: -2_000,
					payee_id: None,
					payee_name: None,
					category_id: None,
					notes: None,
				},
			],
		},
	);
	let id = import_text(
		&session,
		proposal(
			&session,
			json!([
				{
					"id": "t1", "op": "transaction.categorize",
					"transaction": { "transactionId": plain },
					"category": { "categoryId": category.id, "name": category.name },
					"expect": { "categoryId": null, "amount": "-42.50" },
					"reason": "Coffee."
				},
				{
					"id": "t2", "op": "transaction.categorize",
					"transaction": { "transactionId": split },
					"category": { "categoryId": category.id, "name": category.name },
					"reason": "Groceries."
				}
			]),
		),
	);
	let shown = card(&session, &id, "t1");
	assert_eq!(shown.status, ProposalCardStatus::Ready);
	assert!(shown.stale.is_empty());
	assert_eq!(
		shown.summary,
		format!(
			"Put the 42.50 payment to Corner Cafe on November 10 in the {} envelope.",
			category.name
		)
	);
	assert_eq!(shown.counted_before, None, "spending before and after");
	assert!(shown.figures.iter().all(|figure| figure.label != "Kind"));
	let transaction = shown.transaction.clone().unwrap();
	assert_eq!(transaction.amount, -4_250);
	assert_eq!(transaction.payee.as_deref(), Some("Corner Cafe"));
	let ProposalApproval::Applied { .. } = approve(&session, &id, &shown, false) else {
		panic!("the categorization applies");
	};
	let total = card(&session, &id, "t2");
	assert_eq!(
		total.status,
		ProposalCardStatus::Refused {
			message: "This transaction is split, so the envelope has to go on one of its lines."
				.to_owned()
		}
	);
	assert!(!total.approvable);
	session.reject_proposal_change(id, "t2".to_owned()).unwrap();
}

#[test]
fn a_name_two_categories_share_asks_which_one() {
	let scratch = Scratch::new("pick");
	let session = import(&scratch);
	let (category, to) = two_envelopes(&session);
	let groups = session
		.budget_month(month(), TODAY.to_owned())
		.unwrap()
		.groups;
	let other_group = groups
		.iter()
		.filter(|group| !group.is_income)
		.find(|group| {
			!group
				.envelopes
				.iter()
				.any(|envelope| envelope.id == category.id)
		})
		.unwrap()
		.id
		.clone();
	session
		.perform(Command::CreateCategory {
			group_id: other_group,
			name: category.name.clone(),
		})
		.unwrap();
	let id = import_text(
		&session,
		proposal(
			&session,
			json!([{
				"id": "c1", "op": "budget.move", "month": "2026-11",
				"from": { "name": category.name },
				"to": { "categoryId": to.id, "name": to.name },
				"amount": "1.00", "reason": "r"
			}]),
		),
	);
	let ProposalCardStatus::NeedsPick { unresolved } = card(&session, &id, "c1").status else {
		panic!("two envelopes share the name");
	};
	assert_eq!(unresolved.len(), 1);
	assert_eq!(unresolved[0].slot, "from");
	assert_eq!(unresolved[0].choices.len(), 2);
	let picks = vec![ProposalPick {
		change_id: "c1".to_owned(),
		slot: "from".to_owned(),
		id: category.id.clone(),
	}];
	let picked = session
		.proposal(id.clone(), TODAY.to_owned(), picks.clone())
		.unwrap()
		.cards
		.remove(0);
	assert_eq!(picked.status, ProposalCardStatus::Ready);
	let applied = session
		.approve_proposal_change(
			id,
			"c1".to_owned(),
			picks,
			picked.fingerprint,
			false,
			TODAY.to_owned(),
		)
		.unwrap();
	assert!(matches!(applied, ProposalApproval::Applied { .. }));
	assert_eq!(
		envelope(&session, &category.id).budgeted,
		category.budgeted - 100
	);
}

#[test]
fn a_past_month_shows_this_months_to_budget_too() {
	let scratch = Scratch::new("past");
	let session = import(&scratch);
	let (category, _) = two_envelopes(&session);
	let id = import_text(
		&session,
		proposal(
			&session,
			json!([{
				"id": "c1", "op": "budget.set", "month": "2026-10",
				"category": { "categoryId": category.id, "name": category.name },
				"amount": "9999.99", "reason": "r"
			}]),
		),
	);
	let shown = card(&session, &id, "c1");
	assert_eq!(shown.status, ProposalCardStatus::Ready);
	assert_eq!(
		shown.month,
		Some(Month {
			year: 2026,
			month: 10
		})
	);
	assert!(
		shown
			.notes
			.contains(&"This changes a month that's already over.".to_owned())
	);
	let months: Vec<Month> = shown.to_budget.iter().map(|line| line.month).collect();
	assert_eq!(
		months,
		vec![
			Month {
				year: 2026,
				month: 10
			},
			month()
		]
	);
	let goes_negative = shown
		.to_budget
		.iter()
		.any(|line| line.after < 0 && line.before >= 0);
	assert_eq!(
		shown
			.warnings
			.iter()
			.any(|line| line.starts_with("This leaves To Budget ")),
		goes_negative
	);
	assert!(!shown.large.is_empty(), "{:?}", shown.large);
}

#[test]
fn files_from_other_ai_apps_are_checked_from_scratch_and_bad_ones_set_aside() {
	let scratch = Scratch::new("bridge");
	let session = import(&scratch);
	let inbox = scratch.0.join("inbox");
	let refused = scratch.0.join("refused");
	std::fs::create_dir_all(&inbox).unwrap();
	let good = proposal(
		&session,
		json!([{ "id": "g1", "op": "goal.create", "name": "Trip", "target": "100.00", "reason": "r" }]),
	);
	std::fs::write(inbox.join("a.json"), &good).unwrap();
	std::fs::write(
		inbox.join("b.json"),
		"{\"format\": \"veritas.proposal\", \"version\": 1}",
	)
	.unwrap();
	std::fs::write(inbox.join(".c.json.tmp"), "half written").unwrap();
	let undo_before = session.state().unwrap().undo_name;
	let ingest = session
		.ingest_bridge_inbox(inbox.display().to_string(), refused.display().to_string())
		.unwrap();
	assert_eq!((ingest.taken, ingest.refused), (1, 1));
	assert!(!inbox.join("a.json").exists());
	assert!(refused.join("b.json").exists());
	assert!(
		!std::fs::read_to_string(refused.join("b.json.reason"))
			.unwrap()
			.trim()
			.is_empty()
	);
	assert!(
		inbox.join(".c.json.tmp").exists(),
		"a file still being written is left"
	);
	let list = session.proposals().unwrap();
	assert_eq!(list.len(), 1);
	assert_eq!(list[0].source, ProposalSource::OtherApp);
	assert_eq!(
		session.state().unwrap().undo_name,
		undo_before,
		"arriving on its own is no undo step"
	);

	for n in 0..25 {
		let text = good.replace("\"Trip\"", &format!("\"Trip {n}\""));
		std::fs::write(inbox.join(format!("n{n:02}.json")), text).unwrap();
	}
	let ingest = session
		.ingest_bridge_inbox(inbox.display().to_string(), refused.display().to_string())
		.unwrap();
	assert_eq!(ingest.taken, 19, "at most 20 waiting from other AI apps");
	assert_eq!(ingest.refused, 6);
	let reason = std::fs::read_to_string(refused.join("n24.json.reason")).unwrap();
	assert!(reason.starts_with(
		"20 sets of suggestions from AI apps are already waiting, which is as many as we hold."
	));
}
