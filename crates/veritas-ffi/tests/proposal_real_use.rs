#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! D87 phases 2 and 3 used the way people and hostile files use them: a
//! proposal written against what the AI saw, approved and rejected in any
//! order, undone and redone, with the budget moving underneath it, and
//! files dropped in the bridge inbox by something other than the helper.
//! Every figure is checked against the Budget screen's own read.

use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;
use std::time::{Duration, Instant};

use serde_json::{Value, json};
use veritas_ffi::{
	CancelToken, Command, EntityKind, FfiError, Month, ProposalApproval, ProposalCard,
	ProposalCardStatus, ProposalChangeState, ProposalPick, ProposalSource, ProposalValue, Session,
	TransactionDraft,
};

const TODAY: &str = "2026-11-13";
const AS_OF: &str = "2026-11-13T14:02:11Z";
const NOT_CHECKED: &str = "The AI app didn't say which amounts it saw, so we couldn't check whether they've changed since.";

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
			"ffi-proposal-use-{label}-{}-{}",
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

#[derive(Clone, Debug, PartialEq, Eq)]
struct Envelope {
	id: String,
	name: String,
	budgeted: i64,
	available: i64,
	spent: i64,
}

fn read_envelopes(session: &Session, income: bool) -> Vec<Envelope> {
	session
		.budget_month(month(), TODAY.to_owned())
		.unwrap()
		.groups
		.into_iter()
		.filter(|group| group.is_income == income)
		.flat_map(|group| group.envelopes)
		.map(|envelope| Envelope {
			id: envelope.id,
			name: envelope.name,
			budgeted: envelope.budgeted,
			available: envelope.available,
			spent: envelope.spent,
		})
		.collect()
}

fn envelope(session: &Session, id: &str) -> Envelope {
	read_envelopes(session, false)
		.into_iter()
		.chain(read_envelopes(session, true))
		.find(|envelope| envelope.id == id)
		.unwrap()
}

fn to_budget(session: &Session) -> i64 {
	session
		.budget_month(month(), TODAY.to_owned())
		.unwrap()
		.to_budget
}

/// To Budget and the two envelopes, as the Budget screen shows them.
fn figures(session: &Session, a: &str, b: &str) -> (i64, Envelope, Envelope) {
	(
		to_budget(session),
		envelope(session, a),
		envelope(session, b),
	)
}

fn budget_id(session: &Session) -> String {
	session.document_header().unwrap().budget_id
}

fn proposal_for(budget: &str, changes: Value) -> String {
	serde_json::to_string_pretty(&json!({
		"format": "veritas.proposal",
		"version": 1,
		"basedOn": { "budgetId": budget, "asOf": AS_OF },
		"title": "From a chat",
		"changes": changes,
	}))
	.unwrap()
}

fn proposal(session: &Session, changes: Value) -> String {
	proposal_for(&budget_id(session), changes)
}

fn import_text(session: &Session, text: String) -> String {
	session
		.import_proposal(text, ProposalSource::Paste)
		.unwrap()
		.proposal_id
}

fn card(session: &Session, id: &str, change: &str) -> ProposalCard {
	session
		.proposal(id.to_owned(), TODAY.to_owned(), Vec::new())
		.unwrap()
		.cards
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

fn applied(approval: ProposalApproval) {
	assert!(
		matches!(approval, ProposalApproval::Applied { .. }),
		"expected the click to apply: {approval:?}"
	);
}

fn message(error: FfiError) -> String {
	match error {
		FfiError::Invalid { message } => message,
		other => panic!("expected a message for the person, got {other:?}"),
	}
}

fn money(cents: i64) -> String {
	let sign = if cents < 0 { "-" } else { "" };
	format!("{sign}{}.{:02}", cents.abs() / 100, cents.abs() % 100)
}

fn state(session: &Session, id: &str, change: &str) -> ProposalChangeState {
	card(session, id, change).state
}

fn two_envelopes(session: &Session) -> (Envelope, Envelope) {
	let mut list = read_envelopes(session, false).into_iter();
	(list.next().unwrap(), list.next().unwrap())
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

fn transfer_draft(account: &str, amount: i64, transfer_payee: String) -> TransactionDraft {
	TransactionDraft {
		id: None,
		account_id: account.to_owned(),
		date: "2026-11-10".to_owned(),
		amount,
		payee_id: Some(transfer_payee),
		payee_name: None,
		category_id: None,
		notes: None,
		cleared: false,
		splits: Vec::new(),
	}
}

#[test]
fn a_mixed_proposal_keeps_every_figure_exact_through_approve_reject_undo_and_redo() {
	let scratch = Scratch::new("journey");
	let session = import(&scratch);
	let (a, b) = two_envelopes(&session);
	let start = figures(&session, &a.id, &b.id);
	let goals_before = session.goals(TODAY.to_owned()).unwrap().goals.len();
	let id = import_text(
		&session,
		proposal(
			&session,
			json!([
				{
					"id": "fund", "op": "budget.move", "month": "2026-11",
					"from": { "toBudget": true },
					"to": { "categoryId": a.id, "name": a.name },
					"amount": "25.00",
					"expect": { "toBudget": money(start.0) },
					"reason": "Fund the first envelope."
				},
				{
					"id": "shift", "op": "budget.move", "month": "2026-11",
					"from": { "categoryId": a.id, "name": a.name },
					"to": { "categoryId": b.id, "name": b.name },
					"amount": "10.00",
					"expect": { "fromAvailable": money(a.available) },
					"reason": "Then pass some on."
				},
				{
					"id": "set", "op": "budget.set", "month": "2026-11",
					"category": { "categoryId": b.id, "name": b.name },
					"amount": money(b.budgeted + 500),
					"reason": "Round the second one up."
				},
				{ "id": "trip", "op": "goal.create", "name": "Trip", "target": "900.00", "reason": "A trip fund." },
				{ "id": "close", "op": "account.close", "reason": "Not something Veritas lets an AI do." }
			]),
		),
	);

	applied(approve(&session, &id, &card(&session, &id, "fund"), false));
	let funded = figures(&session, &a.id, &b.id);
	assert_eq!(funded.0, start.0 - 2_500);
	assert_eq!(funded.1.budgeted, a.budgeted + 2_500);
	assert_eq!(funded.1.available, a.available + 2_500);
	assert_eq!(funded.2, start.2);

	let shift = card(&session, &id, "shift");
	assert_eq!(
		shift.stale,
		vec![format!(
			"What's available in {} was {} when the AI app looked, and it's {} now.",
			a.name,
			money(a.available),
			money(a.available + 2_500)
		)],
		"the first approval moved the figure the AI saw (PROP-4.3)"
	);
	let ProposalApproval::NeedsConfirmation { card: confirm } =
		approve(&session, &id, &shift, false)
	else {
		panic!("a changed figure waits for Approve Anyway");
	};
	assert_eq!(
		figures(&session, &a.id, &b.id),
		funded,
		"nothing applied yet"
	);
	applied(approve(&session, &id, &confirm, true));
	let shifted = figures(&session, &a.id, &b.id);
	assert_eq!(shifted.0, funded.0, "envelope to envelope leaves To Budget");
	assert_eq!(shifted.1.budgeted, funded.1.budgeted - 1_000);
	assert_eq!(shifted.2.budgeted, b.budgeted + 1_000);
	assert_eq!(shifted.2.available, b.available + 1_000);

	session
		.reject_proposal_change(id.clone(), "set".to_owned())
		.unwrap();
	assert_eq!(figures(&session, &a.id, &b.id), shifted);

	let unsupported = card(&session, &id, "close");
	assert!(!unsupported.approvable);
	let refused = session
		.approve_proposal_change(
			id.clone(),
			"close".to_owned(),
			Vec::new(),
			unsupported.fingerprint.clone(),
			true,
			TODAY.to_owned(),
		)
		.unwrap_err();
	assert_eq!(
		message(refused),
		"We can't make this kind of change (account.close)."
	);
	session
		.reject_proposal_change(id.clone(), "close".to_owned())
		.unwrap();

	let trip = card(&session, &id, "trip");
	applied(approve(&session, &id, &trip, false));
	let twice = session
		.approve_proposal_change(
			id.clone(),
			"trip".to_owned(),
			Vec::new(),
			trip.fingerprint.clone(),
			false,
			TODAY.to_owned(),
		)
		.unwrap_err();
	assert_eq!(message(twice), "You already approved this suggestion.");
	assert_eq!(
		session.goals(TODAY.to_owned()).unwrap().goals.len(),
		goals_before + 1,
		"a second click makes no second goal"
	);
	assert_eq!(session.proposals().unwrap()[0].pending, 0);

	let steps = [
		("trip", ProposalChangeState::Approved, shifted.clone()),
		("close", ProposalChangeState::Rejected, shifted.clone()),
		("set", ProposalChangeState::Rejected, shifted.clone()),
		("shift", ProposalChangeState::Approved, funded.clone()),
		("fund", ProposalChangeState::Approved, start.clone()),
	];
	for (change, was, after_undo) in &steps {
		assert_eq!(state(&session, &id, change), *was);
		session.undo().unwrap();
		assert_eq!(
			state(&session, &id, change),
			ProposalChangeState::Pending,
			"undo puts {change} back to waiting"
		);
		assert_eq!(
			figures(&session, &a.id, &b.id),
			*after_undo,
			"after undoing {change}"
		);
	}
	assert_eq!(
		session.goals(TODAY.to_owned()).unwrap().goals.len(),
		goals_before
	);
	assert_eq!(session.proposals().unwrap()[0].pending, 5);

	for (change, was, _) in steps.iter().rev() {
		session.redo().unwrap();
		assert_eq!(state(&session, &id, change), *was, "redo of {change}");
	}
	assert_eq!(figures(&session, &a.id, &b.id), shifted);
	assert_eq!(
		session.goals(TODAY.to_owned()).unwrap().goals.len(),
		goals_before + 1
	);
	assert_eq!(session.proposals().unwrap()[0].pending, 0);
}

#[test]
fn a_stale_card_confirmed_after_the_budget_moved_again_applies_nothing() {
	let scratch = Scratch::new("stale-twice");
	let session = import(&scratch);
	let (a, b) = two_envelopes(&session);
	let id = import_text(
		&session,
		proposal(
			&session,
			json!([{
				"id": "c1", "op": "budget.move", "month": "2026-11",
				"from": { "categoryId": a.id, "name": a.name },
				"to": { "categoryId": b.id, "name": b.name },
				"amount": "5.00",
				"expect": { "fromAvailable": money(a.available + 1) },
				"reason": "r"
			}]),
		),
	);
	let ProposalApproval::NeedsConfirmation { card: shown } =
		approve(&session, &id, &card(&session, &id, "c1"), false)
	else {
		panic!("the AI saw another figure");
	};
	session
		.perform(Command::SetBudget {
			month: month(),
			category_id: a.id.clone(),
			amount: a.budgeted - 4_000,
		})
		.unwrap();
	let moved = figures(&session, &a.id, &b.id);
	let ProposalApproval::Changed { card: fresh, .. } = approve(&session, &id, &shown, true) else {
		panic!("Approve Anyway on figures that moved again must not apply");
	};
	assert_eq!(figures(&session, &a.id, &b.id), moved);
	assert_eq!(fresh.stale.len(), 1, "the fresh card still says it changed");
	assert_eq!(state(&session, &id, "c1"), ProposalChangeState::Pending);
}

#[test]
fn an_expect_given_for_the_to_budget_end_of_a_move_is_never_silently_skipped() {
	let scratch = Scratch::new("expect-to-budget-end");
	let session = import(&scratch);
	let (a, _) = two_envelopes(&session);
	let id = import_text(
		&session,
		proposal(
			&session,
			json!([{
				"id": "c1", "op": "budget.move", "month": "2026-11",
				"from": { "toBudget": true },
				"to": { "categoryId": a.id, "name": a.name },
				"amount": "5.00",
				"expect": { "fromAvailable": "123456.78" },
				"reason": "The AI put To Budget's figure in fromAvailable."
			}]),
		),
	);
	let shown = card(&session, &id, "c1");
	let refused = matches!(shown.status, ProposalCardStatus::Refused { .. }) && !shown.approvable;
	let flagged = !shown.stale.is_empty() || shown.notes.iter().any(|note| note == NOT_CHECKED);
	assert!(
		refused || flagged,
		"PROP-4.1: fromAvailable isn't allowed on a To Budget end. The card neither refuses \
		 the change nor says its amounts weren't checked, so one click applies a move whose \
		 expect was never compared: {shown:#?}"
	);
}

#[test]
fn a_category_deleted_after_import_never_receives_the_change() {
	let scratch = Scratch::new("deleted-category");
	let session = import(&scratch);
	let group = session
		.budget_month(month(), TODAY.to_owned())
		.unwrap()
		.groups
		.into_iter()
		.find(|group| !group.is_income)
		.unwrap()
		.id;
	let created = session
		.perform(Command::CreateCategory {
			group_id: group,
			name: "Short-lived".to_owned(),
		})
		.unwrap()
		.entities
		.iter()
		.find(|entity| entity.kind == EntityKind::Category)
		.and_then(|entity| entity.id.clone())
		.unwrap();
	let id = import_text(
		&session,
		proposal(
			&session,
			json!([{
				"id": "c1", "op": "budget.set", "month": "2026-11",
				"category": { "categoryId": created, "name": "Short-lived" },
				"amount": "50.00", "reason": "r"
			}]),
		),
	);
	let shown = card(&session, &id, "c1");
	assert_eq!(shown.status, ProposalCardStatus::Ready);
	let before = to_budget(&session);
	session
		.perform(Command::DeleteCategory {
			category_id: created.clone(),
		})
		.unwrap();

	let gone = card(&session, &id, "c1");
	let ProposalCardStatus::NeedsPick { unresolved } = &gone.status else {
		panic!("a deleted category can't be budgeted: {gone:#?}");
	};
	assert!(unresolved[0].choices.is_empty());
	assert!(matches!(
		approve(&session, &id, &shown, false),
		ProposalApproval::Changed { .. }
	));
	let picked_deleted = session.approve_proposal_change(
		id.clone(),
		"c1".to_owned(),
		vec![ProposalPick {
			change_id: "c1".to_owned(),
			slot: "category".to_owned(),
			id: created.clone(),
		}],
		gone.fingerprint.clone(),
		true,
		TODAY.to_owned(),
	);
	assert!(
		!matches!(picked_deleted, Ok(ProposalApproval::Applied { .. })),
		"picking the deleted id is no way around it: {picked_deleted:?}"
	);
	assert_eq!(to_budget(&session), before);
	assert_eq!(state(&session, &id, "c1"), ProposalChangeState::Pending);
}

#[test]
fn a_hidden_category_shows_its_real_figures_and_takes_the_change() {
	let scratch = Scratch::new("hidden");
	let session = import(&scratch);
	let (a, _) = two_envelopes(&session);
	session
		.perform(Command::SetCategoryHidden {
			category_id: a.id.clone(),
			hidden: true,
		})
		.unwrap();
	let id = import_text(
		&session,
		proposal(
			&session,
			json!([{
				"id": "c1", "op": "budget.set", "month": "2026-11",
				"category": { "name": a.name },
				"amount": money(a.budgeted + 700),
				"expect": { "budgeted": money(a.budgeted), "available": money(a.available) },
				"reason": "r"
			}]),
		),
	);
	let shown = card(&session, &id, "c1");
	assert_eq!(shown.status, ProposalCardStatus::Ready);
	assert!(shown.stale.is_empty(), "{:?}", shown.stale);
	let budgeted = shown
		.figures
		.iter()
		.find(|figure| figure.subject == a.name && figure.label == "Budgeted")
		.expect("the hidden envelope's figures are on the card");
	assert_eq!(
		budgeted.before,
		ProposalValue::Amount { amount: a.budgeted }
	);
	assert_eq!(
		budgeted.after,
		ProposalValue::Amount {
			amount: a.budgeted + 700
		}
	);
	applied(approve(&session, &id, &shown, false));
	assert_eq!(envelope(&session, &a.id).budgeted, a.budgeted + 700);
}

fn two_on_budget_accounts(session: &Session) -> (String, String) {
	let list: Vec<String> = session
		.accounts()
		.unwrap()
		.accounts
		.into_iter()
		.filter(|account| !account.off_budget && !account.closed)
		.map(|account| account.id)
		.collect();
	(list[0].clone(), list[1].clone())
}

#[test]
fn categorizing_a_transfer_between_budget_accounts_is_refused_and_leaves_the_budget_alone() {
	let scratch = Scratch::new("transfer");
	let session = import(&scratch);
	let (a, _) = two_envelopes(&session);
	let (from, to) = two_on_budget_accounts(&session);
	let transfer_payee = session
		.payees()
		.unwrap()
		.into_iter()
		.find(|payee| payee.transfer_account_id.as_deref() == Some(to.as_str()))
		.unwrap()
		.id;
	let row = add(&session, transfer_draft(&from, -12_300, transfer_payee));
	assert!(
		session
			.register_row(row.clone())
			.unwrap()
			.counterpart_id
			.is_some(),
		"the row is a transfer"
	);
	let start = (to_budget(&session), envelope(&session, &a.id));
	let id = import_text(
		&session,
		proposal(
			&session,
			json!([{
				"id": "t1", "op": "transaction.categorize",
				"transaction": { "transactionId": row },
				"category": { "categoryId": a.id, "name": a.name },
				"reason": "The AI took a transfer for spending."
			}]),
		),
	);
	let shown = card(&session, &id, "t1");
	let outcome = if shown.approvable {
		Some(approve(&session, &id, &shown, true))
	} else {
		None
	};
	assert_eq!(
		(to_budget(&session), envelope(&session, &a.id)),
		start,
		"a transfer between two budget accounts takes no category in Actual; the card was \
		 {:?} and the click gave {outcome:?}",
		shown.status
	);
}

#[test]
fn a_hundred_changes_open_and_a_hundred_and_first_is_refused() {
	let scratch = Scratch::new("hundred");
	let session = import(&scratch);
	let (a, _) = two_envelopes(&session);
	let change = |n: usize| {
		json!({
			"id": format!("c{n}"), "op": "budget.set", "month": "2026-11",
			"category": { "categoryId": a.id, "name": a.name },
			"amount": money(a.budgeted + i64::try_from(n).unwrap()), "reason": "r"
		})
	};
	let over: Vec<Value> = (0..101).map(change).collect();
	assert_eq!(
		message(
			session
				.import_proposal(
					proposal(&session, Value::Array(over)),
					ProposalSource::Paste
				)
				.unwrap_err()
		),
		"This suggestion has 101 changes. Veritas reads at most 100."
	);
	let full: Vec<Value> = (0..100).map(change).collect();
	let id = import_text(&session, proposal(&session, Value::Array(full)));
	let started = Instant::now();
	let detail = session
		.proposal(id.clone(), TODAY.to_owned(), Vec::new())
		.unwrap();
	let took = started.elapsed();
	assert_eq!(detail.cards.len(), 100);
	assert!(
		detail
			.cards
			.iter()
			.all(|card| card.status == ProposalCardStatus::Ready)
	);
	assert!(
		took < Duration::from_secs(10),
		"opening a 100-change proposal took {took:?}"
	);
	eprintln!("100 cards built in {took:?}");
}

#[test]
fn hostile_pastes_are_refused_whole_and_nothing_reaches_the_inbox() {
	let scratch = Scratch::new("hostile-paste");
	let session = import(&scratch);
	let good = |extra: &str| {
		proposal(
			&session,
			json!([{ "id": "g1", "op": "goal.create", "name": "Trip", "target": "1.00", "reason": "r" }]),
		)
		.replacen('{', &format!("{{{extra}"), 1)
	};
	let deep = format!(
		"{{\"format\": \"veritas.proposal\", \"version\": 1, \"x\": {}{}}}",
		"[".repeat(100_000),
		"]".repeat(100_000)
	);
	let cases = [
		("deeply nested", deep),
		("an unknown top-level field", good("\"apply\": true, ")),
		(
			"version 1.0",
			good("").replace("\"version\": 1", "\"version\": 1.0"),
		),
		(
			"version as text",
			good("").replace("\"version\": 1", "\"version\": \"1\""),
		),
		(
			"version 0",
			good("").replace("\"version\": 1", "\"version\": 0"),
		),
		(
			"a number too big for f64",
			good("").replace("\"version\": 1", "\"version\": 1e309"),
		),
		(
			"over 256 KB",
			format!("{}{}", good(""), " ".repeat(256 * 1024)),
		),
	];
	for (what, text) in cases {
		let outcome = session.import_proposal(text, ProposalSource::Paste);
		match outcome {
			Err(FfiError::Invalid { .. }) => {}
			other => panic!("{what}: expected a refusal, got {other:?}"),
		}
	}
	assert!(session.proposals().unwrap().is_empty());
}

#[test]
fn bad_changes_in_a_good_proposal_are_refused_one_by_one_and_never_apply() {
	let scratch = Scratch::new("bad-changes");
	let session = import(&scratch);
	let (a, b) = two_envelopes(&session);
	let start = figures(&session, &a.id, &b.id);
	let id = import_text(
		&session,
		proposal(
			&session,
			json!([
				{ "id": "float", "op": "budget.set", "month": "2026-11", "category": { "categoryId": a.id }, "amount": 40.5, "reason": "r" },
				{ "id": "huge", "op": "budget.set", "month": "2026-11", "category": { "categoryId": a.id }, "amount": "1e309", "reason": "r" },
				{ "id": "typo", "op": "budget.set", "month": "2026-11", "category": { "categoryId": a.id }, "amount": "1.00", "ammount": "9.00", "reason": "r" },
				{ "id": "expect-typo", "op": "budget.set", "month": "2026-11", "category": { "categoryId": a.id }, "amount": "1.00", "expect": { "availible": "1.00" }, "reason": "r" },
				{ "id": "ref-typo", "op": "budget.set", "month": "2026-11", "category": { "categoryID": a.id }, "amount": "1.00", "reason": "r" },
				{ "id": "far", "op": "budget.set", "month": "2031-01", "category": { "categoryId": a.id }, "amount": "1.00", "reason": "r" },
				{ "id": "self", "op": "budget.move", "month": "2026-11", "from": { "categoryId": a.id }, "to": { "categoryId": a.id }, "amount": "1.00", "reason": "r" },
				{ "id": "negative", "op": "budget.move", "month": "2026-11", "from": { "categoryId": a.id }, "to": { "categoryId": b.id }, "amount": "-1.00", "reason": "r" },
				{ "id": "ghost", "op": "transaction.categorize", "transaction": { "transactionId": "00000000-0000-4000-8000-000000000000" }, "category": { "categoryId": a.id }, "reason": "r" },
				{ "id": "fine", "op": "goal.create", "name": "Kept", "target": "10.00", "reason": "r" }
			]),
		),
	);
	let detail = session
		.proposal(id.clone(), TODAY.to_owned(), Vec::new())
		.unwrap();
	for card in &detail.cards {
		if card.change_id == "fine" {
			assert!(card.approvable);
			continue;
		}
		assert!(
			!card.approvable,
			"{} must not be approvable: {card:#?}",
			card.change_id
		);
		if card.change_id == "typo" {
			let ProposalCardStatus::Refused { message } = &card.status else {
				panic!("{card:#?}");
			};
			assert!(
				message.starts_with(
					"The AI app made a mistake in this change. Ask it to try again, and tell it this: "
				) && message.contains("ammount"),
				"{message}"
			);
		}
		let attempt = session.approve_proposal_change(
			id.clone(),
			card.change_id.clone(),
			Vec::new(),
			card.fingerprint.clone(),
			true,
			TODAY.to_owned(),
		);
		assert!(
			matches!(attempt, Err(FfiError::Invalid { .. })),
			"{}: {attempt:?}",
			card.change_id
		);
		session
			.reject_proposal_change(id.clone(), card.change_id.clone())
			.unwrap();
	}
	assert_eq!(figures(&session, &a.id, &b.id), start);
	assert_eq!(session.proposals().unwrap()[0].pending, 1);
}

fn bridge_proposal(session: &Session, name: &str) -> String {
	proposal(
		session,
		json!([{ "id": "g1", "op": "goal.create", "name": name, "target": "1.00", "reason": "r" }]),
	)
}

#[test]
fn hand_written_files_in_the_inbox_land_in_refused_and_never_show_as_proposals() {
	let scratch = Scratch::new("inbox-hostile");
	let session = import(&scratch);
	let inbox = scratch.0.join("inbox");
	let refused = scratch.0.join("refused");
	let outside = scratch.0.join("outside");
	std::fs::create_dir_all(&inbox).unwrap();
	std::fs::create_dir_all(&outside).unwrap();

	let precious = outside.join("precious.json");
	std::fs::write(&precious, bridge_proposal(&session, "From a symlink")).unwrap();
	std::os::unix::fs::symlink(&precious, inbox.join("link.json")).unwrap();
	std::fs::create_dir_all(inbox.join("folder.json")).unwrap();
	let fifo = inbox.join("pipe.json");
	let made = std::process::Command::new("mkfifo")
		.arg(&fifo)
		.status()
		.unwrap();
	assert!(made.success());
	std::fs::write(inbox.join("binary.json"), [0xff, 0xfe, 0x00, 0x7b]).unwrap();
	std::fs::write(
		inbox.join("huge.json"),
		format!(
			"{}{}",
			bridge_proposal(&session, "Huge"),
			" ".repeat(256 * 1024)
		),
	)
	.unwrap();
	std::fs::write(
		inbox.join("other-budget.json"),
		proposal_for(
			"someone-elses-budget",
			json!([{ "id": "g1", "op": "goal.create", "name": "X", "target": "1.00", "reason": "r" }]),
		),
	)
	.unwrap();
	std::fs::write(
		inbox.join("newer.json"),
		bridge_proposal(&session, "Newer").replace("\"version\": 1", "\"version\": 9"),
	)
	.unwrap();
	std::fs::write(
		inbox.join("chat.json"),
		"Sure! Here's a plan: move it all to Savings.",
	)
	.unwrap();
	std::fs::write(inbox.join("good.json"), bridge_proposal(&session, "Good")).unwrap();

	let (sender, receiver) = std::sync::mpsc::channel();
	let ingesting = Arc::clone(&session);
	let (inbox_text, refused_text) = (inbox.display().to_string(), refused.display().to_string());
	std::thread::spawn(move || {
		let _ = sender.send(ingesting.ingest_bridge_inbox(inbox_text, refused_text));
	});
	let ingest = receiver
		.recv_timeout(Duration::from_secs(20))
		.expect("a FIFO in the inbox must not hang the app")
		.unwrap();

	assert_eq!((ingest.taken, ingest.refused), (1, 8));
	let titles: Vec<String> = session
		.proposals()
		.unwrap()
		.into_iter()
		.map(|summary| summary.title)
		.collect();
	assert_eq!(titles, vec!["From a chat".to_owned()]);
	let detail = session
		.proposal(
			session.proposals().unwrap()[0].id.clone(),
			TODAY.to_owned(),
			Vec::new(),
		)
		.unwrap();
	assert_eq!(
		detail.cards[0]
			.figures
			.iter()
			.find(|figure| figure.label == "Target")
			.map(|figure| figure.after.clone()),
		Some(ProposalValue::Amount { amount: 100 })
	);
	assert!(
		precious.is_file(),
		"the file a symlink pointed at outside the inbox is left where it was"
	);
	assert_eq!(
		std::fs::read_dir(&inbox).unwrap().count(),
		0,
		"the inbox is empty afterwards"
	);
	for name in [
		"link.json",
		"folder.json",
		"pipe.json",
		"binary.json",
		"huge.json",
		"other-budget.json",
		"newer.json",
		"chat.json",
	] {
		let reason = std::fs::read_to_string(refused.join(format!("{name}.reason")))
			.unwrap_or_else(|_| panic!("{name} has a reason beside it"));
		assert!(!reason.trim().is_empty(), "{name}");
	}
	assert_eq!(
		std::fs::read_to_string(refused.join("other-budget.json.reason"))
			.unwrap()
			.trim(),
		"This suggestion was made for a different budget."
	);
	assert_eq!(
		std::fs::read_to_string(refused.join("newer.json.reason"))
			.unwrap()
			.trim(),
		"These suggestions were written for a newer version of Veritas. Give the AI app the text from Copy Instructions, and ask it again."
	);
}

#[test]
fn a_file_named_after_an_existing_proposal_cannot_take_over_its_id() {
	let scratch = Scratch::new("inbox-id");
	let session = import(&scratch);
	let pasted = import_text(&session, bridge_proposal(&session, "Pasted"));
	let inbox = scratch.0.join("inbox");
	std::fs::create_dir_all(&inbox).unwrap();
	std::fs::write(
		inbox.join(format!("{pasted}.json")),
		bridge_proposal(&session, "Impostor"),
	)
	.unwrap();
	let ingest = session
		.ingest_bridge_inbox(
			inbox.display().to_string(),
			scratch.0.join("refused").display().to_string(),
		)
		.unwrap();
	assert_eq!(ingest.taken, 1);
	let list = session.proposals().unwrap();
	assert_eq!(list.len(), 2);
	let original = list.iter().find(|summary| summary.id == pasted).unwrap();
	assert_eq!(original.source, ProposalSource::Paste);
	let impostor = list.iter().find(|summary| summary.id != pasted).unwrap();
	assert_eq!(impostor.source, ProposalSource::OtherApp);
}

#[test]
fn turning_the_bridge_off_never_follows_a_link_out_of_the_folder() {
	let scratch = Scratch::new("off-link");
	let session = import(&scratch);
	let id = session.budget_id().unwrap().unwrap();
	let folder = scratch.0.join("bridge").join(&id);
	std::fs::create_dir_all(folder.join("inbox")).unwrap();
	let precious = scratch.0.join("precious");
	std::fs::create_dir_all(&precious).unwrap();
	std::fs::write(precious.join("keep.txt"), "mine").unwrap();
	std::os::unix::fs::symlink(&precious, folder.join("inbox").join("escape")).unwrap();
	veritas_ffi::remove_bridge_folder(folder.display().to_string()).unwrap();
	assert!(!folder.exists());
	assert_eq!(
		std::fs::read_to_string(precious.join("keep.txt")).unwrap(),
		"mine"
	);
}

#[test]
/// PROP-3.9: the card refuses, rather than being approved with no effect.
fn categorizing_an_off_budget_row_is_refused_on_the_card_and_changes_nothing() {
	let scratch = Scratch::new("off-budget");
	let session = import(&scratch);
	let (a, b) = two_envelopes(&session);
	let off = session
		.accounts()
		.unwrap()
		.accounts
		.into_iter()
		.find(|account| account.off_budget && !account.closed)
		.unwrap()
		.id;
	let row = add(
		&session,
		TransactionDraft {
			id: None,
			account_id: off,
			date: "2026-11-10".to_owned(),
			amount: -5_000,
			payee_id: None,
			payee_name: Some("Broker fee".to_owned()),
			category_id: None,
			notes: None,
			cleared: false,
			splits: Vec::new(),
		},
	);
	let start = figures(&session, &a.id, &b.id);
	let id = import_text(
		&session,
		proposal(
			&session,
			json!([{
				"id": "t1", "op": "transaction.categorize",
				"transaction": { "transactionId": row },
				"category": { "categoryId": a.id, "name": a.name },
				"reason": "r"
			}]),
		),
	);
	let shown = card(&session, &id, "t1");
	assert_eq!(
		shown.status,
		ProposalCardStatus::Refused {
			message: "This transaction is in an off-budget account, so it can't have an envelope."
				.to_owned()
		}
	);
	assert!(!shown.approvable);
	assert!(shown.figures.is_empty());
	assert_eq!(session.register_row(row).unwrap().category_id, None);
	assert_eq!(figures(&session, &a.id, &b.id), start);
}

#[test]
fn a_proposal_arriving_from_another_app_survives_undo_and_redo_around_it() {
	let scratch = Scratch::new("outside-undo");
	let session = import(&scratch);
	let (a, _) = two_envelopes(&session);
	session
		.perform(Command::SetBudget {
			month: month(),
			category_id: a.id.clone(),
			amount: a.budgeted + 900,
		})
		.unwrap();
	let pasted = import_text(&session, bridge_proposal(&session, "Pasted"));
	let inbox = scratch.0.join("inbox");
	std::fs::create_dir_all(&inbox).unwrap();
	std::fs::write(
		inbox.join("arrived.json"),
		bridge_proposal(&session, "Arrived"),
	)
	.unwrap();
	let ingest = session
		.ingest_bridge_inbox(
			inbox.display().to_string(),
			scratch.0.join("refused").display().to_string(),
		)
		.unwrap();
	assert_eq!(ingest.taken, 1);
	let ids = |session: &Session| -> Vec<String> {
		let mut ids: Vec<String> = session
			.proposals()
			.unwrap()
			.into_iter()
			.map(|summary| summary.id)
			.collect();
		ids.sort();
		ids
	};
	let both = ids(&session);
	assert_eq!(both.len(), 2);

	session.undo().unwrap();
	assert_eq!(
		ids(&session),
		vec!["arrived".to_owned()],
		"undoing the paste leaves the arrived proposal"
	);
	session.undo().unwrap();
	assert_eq!(envelope(&session, &a.id).budgeted, a.budgeted);
	assert_eq!(ids(&session), vec!["arrived".to_owned()]);
	session.redo().unwrap();
	session.redo().unwrap();
	assert_eq!(envelope(&session, &a.id).budgeted, a.budgeted + 900);
	assert_eq!(ids(&session), both);
	assert!(both.contains(&pasted));
}
