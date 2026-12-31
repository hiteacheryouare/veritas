//! GC-2's own cases: which rows run, which never do, and what a change takes
//! back. Then the same over made-up histories, where no cent may go missing.

use std::collections::BTreeMap;

use proptest::prelude::*;
use veritas_domain::{
	AccountId, BudgetData, CardKind, CategoryId, CategoryMeta, CategoryMetaRow, CoreError,
	NewAccountKind, Row, ScheduleId, SplitRole, TransactionId, YearMonth,
};
use veritas_engine::Envelope;
use veritas_rules::{Bill, BillAmount, BillDate, RuleBook};
use veritas_session::wallet::{
	CardEdit, CardEnvelope, GiftCardsEnvelope, LoadSource, NewCard, NewCardBody, Printed,
	WalletCommand, gift_cards_envelope,
};
use veritas_session::{accounts, bills, categories, make_transfer, payees, transactions};

use crate::books::*;
use crate::gift_examples::{change_envelope, existing, income};

const MARCH: &str = "2027-03";
const TODAY: &str = "2027-03-31";

fn with_card() -> Books {
	let mut books = household(TODAY);
	books.gift("g", 5_000, "2027-03-01");
	books
}

#[test]
fn a_set_aside_leaves_the_note_a_budget_move_leaves() {
	let mut books = with_card();
	let note = |books: &Books| {
		books
			.data()
			.notes
			.iter()
			.find(|(id, _)| id.contains(MARCH))
			.and_then(|(_, text)| text.clone())
			.unwrap()
	};
	assert!(note(&books).contains("from To Budget"), "{}", note(&books));
	let lines = note(&books).lines().count();
	books.enter("g", "none", "2027-03-02", -100, Some(GIFT));
	assert_eq!(
		note(&books).lines().count(),
		lines,
		"a move of 0 has no note"
	);
	books.enter("g", "meal", "2027-03-02", -1_000, Some("dining"));
	assert_eq!(note(&books).lines().count(), lines + 1);
}

#[test]
fn a_row_waits_for_its_envelope() {
	let mut books = with_card();
	books.enter("g", "row", "2027-03-02", -1_000, None);
	assert_eq!(books.moved(), [""; 0]);
	assert_eq!(books.recorded("row"), None);
	books.edit("row", |row| row.category = Some(cat("dining")));
	assert_eq!(books.moved(), ["gift-cards > dining 1000"]);
	books.edit("row", |row| row.category = None);
	assert_eq!(books.budgeted(MARCH, "dining"), 0);
	assert_eq!(
		books.recorded("row"),
		None,
		"left unfiled, it is only reversed"
	);
}

#[test]
fn filing_a_card_row_moves_its_budget() {
	let mut books = with_card();
	books.enter("g", "row", "2027-03-02", -3_000, None);
	books.write(|data| transactions::file(data, &txn("row"), &cat("dining")));
	assert_eq!(books.moved(), ["gift-cards > dining 3000"]);
	assert_eq!(books.recorded("row"), Some(-3_000));
	assert_eq!(books.budgeted(MARCH, "dining"), 3_000);
}

#[test]
fn every_way_of_linking_a_transfer_loads_the_card_once() {
	let mut books = with_card();
	books.enter(CHK, "out", "2027-03-02", -700, Some("fun"));
	books.enter("g", "in", "2027-03-02", 700, None);
	books.write(|data| {
		make_transfer::make_transfer(data, &[txn("out"), txn("in")], None, day(TODAY))
	});
	assert_eq!(books.moved(), ["to-budget > gift-cards 700"]);
	assert_eq!(books.recorded("in"), Some(700));
	assert_eq!(books.recorded("out"), None);
	books.write(|data| {
		transactions::duplicate(data, &txn("out"), Some(txn("copy")), None, 0.0)
			.map(|planned| planned.rows)
	});
	assert_eq!(books.moved(), ["to-budget > gift-cards 700"]);
	assert_eq!(books.balance("g"), 6_400);
	assert_eq!(books.available(MARCH, GIFT), 6_400);
}

#[test]
fn a_changed_transfer_is_changed_from_either_side() {
	let mut books = with_card();
	books.move_money("load", CHK, "g", "2027-03-02", 1_000);
	books.edit("load", |row| row.amount = cents(-1_500));
	assert_eq!(books.available(MARCH, GIFT), 6_500);
	let leg = books.row("load").transfer.clone().unwrap();
	books.edit(leg.as_str(), |row| row.amount = cents(400));
	assert_eq!(books.available(MARCH, GIFT), 5_400);
	assert_eq!(
		books.data().card_moves.len(),
		2,
		"the card's own load, and this one"
	);
	books.delete("load");
	assert_eq!(books.available(MARCH, GIFT), 5_000);
	assert_eq!(books.data().card_moves.len(), 1);
}

#[test]
fn a_transfer_with_an_account_outside_the_budget_is_read_by_its_envelope() {
	let mut books = with_card();
	books.account("brokerage", NewAccountKind::Investment);
	books.move_money("plain", "g", "brokerage", "2027-03-02", 1_000);
	assert_eq!(books.moved(), [""; 0]);
	books.edit("plain", |row| row.category = Some(cat("fun")));
	assert_eq!(books.moved(), ["gift-cards > fun 1000"]);
}

/// A load of `g` typed in its form, budgeted from dining.
fn load_from_dining(books: &mut Books, paid_from: &str, amount: i64) {
	let load = books.load(
		amount,
		"2027-03-02",
		LoadSource::Bought {
			paid_from: books.acct(paid_from),
			fee: None,
			budget_from: Some(Envelope::Category(cat("dining"))),
		},
	);
	books.run(WalletCommand::AddMoney {
		card: card("g"),
		row: txn("load"),
		load,
	});
}

#[test]
fn a_load_keeps_the_source_it_was_budgeted_from() {
	let mut books = household(TODAY);
	books.stored(CardKind::Gift, "g", 0, "2027-03-01", GIFT);
	load_from_dining(&mut books, CHK, 2_000);
	assert_eq!(books.budgeted(MARCH, "dining"), -2_000);
	books.edit("load", |row| row.amount = cents(-3_000));
	assert_eq!(books.budgeted(MARCH, "dining"), -3_000);
	assert_eq!(books.to_budget(MARCH), 20_000);
}

#[test]
fn an_edit_uses_the_recorded_envelope_even_when_it_is_hidden_and_following_is_off() {
	let mut books = with_card();
	books.enter("g", "row", "2027-03-02", -1_000, Some("dining"));
	change_envelope(&mut books, "g", existing("fun"));
	books.write(|data| categories::set_category_hidden(data, &cat(GIFT), true));
	books.budget(MARCH, GIFT, 5_000);
	books.edit("row", |row| row.amount = cents(-2_000));
	assert_eq!(books.budgeted(MARCH, "dining"), 2_000);
	assert_eq!(
		books.moved(),
		[
			"dining > gift-cards 1000",
			"gift-cards > dining 2000",
			"fun > gift-cards 1000"
		],
		"the envelope the card has now pays for the rest"
	);
	assert_eq!(books.budgeted(MARCH, GIFT), 5_000);
	// A new row on the card uses the envelope it has now.
	books.enter("g", "new", "2027-03-03", -100, Some("dining"));
	assert_eq!(books.moved(), ["fun > dining 100"]);
}

/// The card's envelope and follow setting, as its form saves them.
pub fn change_card(books: &mut Books, id: &str, envelope: &str, follows_purchases: bool) {
	books.run(WalletCommand::EditCard {
		card: card(id),
		edit: CardEdit {
			name: format!("{id} card"),
			look: look(),
			expiry: None,
			printed: Printed::default(),
			envelope: existing(envelope),
			follows_purchases,
		},
	});
}

#[test]
fn splitting_and_unsplitting_a_recorded_purchase_keep_what_its_record_says() {
	let mut books = with_card();
	books.enter("g", "meal", "2027-03-02", -3_000, Some("dining"));
	change_card(&mut books, "g", "fun", false);
	let whole = books.data().clone();
	books.edit("meal", |row| {
		row.category = None;
		row.splits = vec![line(-1_000, Some("dining")), line(-2_000, Some("books"))];
	});
	assert_eq!(
		books.moved(),
		[
			"dining > gift-cards 3000",
			"gift-cards > dining 1000",
			"gift-cards > books 2000",
		]
	);
	assert_eq!(books.budgeted(MARCH, "books"), 2_000);
	assert_eq!(books.budgeted(MARCH, "dining"), 1_000);
	books.edit("meal", |row| {
		row.splits.push(line(-500, Some("groceries")));
		row.amount = cents(-3_500);
	});
	assert_eq!(books.moved().last().unwrap(), "gift-cards > groceries 0");
	books.edit("meal", |row| {
		row.splits.clear();
		row.amount = cents(-3_000);
		row.category = Some(cat("dining"));
	});
	assert_eq!(books.recorded("meal"), Some(-3_000));
	assert_eq!(
		read_as(books.data()).budget_cells,
		read_as(&whole).budget_cells
	);
	// A new row still goes by the card as it is now.
	books.enter("g", "new", "2027-03-05", -100, Some("dining"));
	assert_eq!(books.moved(), [""; 0]);
}

#[test]
fn with_following_off_a_purchase_in_the_cards_own_envelope_has_no_record() {
	let mut books = with_card();
	change_card(&mut books, "g", GIFT, false);
	books.enter("g", "meal", "2027-03-02", -1_000, Some(GIFT));
	assert_eq!(books.recorded("meal"), None);
	books.edit("meal", |row| row.category = Some(cat("dining")));
	assert_eq!(books.moved(), [""; 0]);
	assert_eq!(books.budgeted(MARCH, "dining"), 0);
}

#[test]
fn splitting_a_purchase_that_never_moved_budget_moves_none() {
	let mut books = with_card();
	change_card(&mut books, "g", GIFT, false);
	books.enter("g", "meal", "2027-03-02", -3_000, Some("dining"));
	change_card(&mut books, "g", GIFT, true);
	books.edit("meal", |row| {
		row.category = None;
		row.splits = vec![line(-1_000, Some("dining")), line(-2_000, Some("books"))];
	});
	assert_eq!(books.moved(), [""; 0]);
}

/// A load of `g` from CHK with a fee the card took, typed on the card's side.
fn with_fee(books: &Books, row: &mut transactions::Draft, fee_first: bool) {
	row.payee = None;
	row.category = None;
	row.splits = vec![
		line(-200, Some("bank-fees")),
		transactions::Line {
			payee: Some(books.to(CHK)),
			..line(5_200, None)
		},
	];
	if !fee_first {
		row.splits.reverse();
	}
}

fn without_fee(books: &Books, row: &mut transactions::Draft) {
	row.splits.clear();
	row.payee = Some(books.to(CHK));
}

/// An empty card, following off unless `follows`.
fn bare_card(follows: bool) -> Books {
	let mut books = household(TODAY);
	books.stored(CardKind::Gift, "g", 0, "2027-03-01", GIFT);
	change_card(&mut books, "g", GIFT, follows);
	books
}

/// Edits a row with drafts made from the budget as it is.
fn redo(books: &mut Books, id: &str, change: impl Fn(&Books, &mut transactions::Draft)) {
	let mut draft = transactions::draft_of(books.data(), &txn(id)).unwrap();
	change(books, &mut draft);
	books.edit(id, |row| *row = draft.clone());
}

#[test]
fn a_load_and_its_fee_joined_again_keep_the_load_set_aside() {
	let mut books = bare_card(false);
	let mut draft = draft(&books.acct("g"), "2027-03-02", 5_000, None);
	draft.id = Some(txn("load"));
	with_fee(&books, &mut draft, true);
	books.save(draft);
	assert_eq!(books.available(MARCH, GIFT), 5_200);
	assert_eq!(books.budgeted(MARCH, "bank-fees"), 0);

	redo(&mut books, "load", without_fee);
	assert_eq!(books.recorded("load"), Some(5_000));
	assert_eq!(books.available(MARCH, GIFT), 5_000);

	// Joined into a purchase instead, only the load is taken back.
	books.session.undo().unwrap();
	books.edit("load", |row| {
		row.splits.clear();
		row.amount = cents(-1_000);
		row.category = Some(cat("dining"));
	});
	assert_eq!(books.moved(), ["gift-cards > to-budget 5200"]);
	assert_eq!(books.recorded("load"), None);
}

#[test]
fn a_fee_added_to_a_load_goes_by_the_cards_follow_setting() {
	// The money put on the card comes first, wherever its line is.
	for (follows, fee_first, gift_cards, fees) in [
		(false, false, 5_200, 0),
		(false, true, 5_200, 0),
		(true, false, 5_000, 200),
		(true, true, 5_000, 200),
	] {
		let mut books = bare_card(true);
		load_from_dining(&mut books, CHK, 5_000);
		change_card(&mut books, "g", GIFT, follows);
		let on_card = books.row("load").transfer.clone().unwrap();
		redo(&mut books, on_card.as_str(), |books, row| {
			with_fee(books, row, fee_first)
		});
		assert_eq!(books.available(MARCH, GIFT), gift_cards);
		assert_eq!(books.budgeted(MARCH, "bank-fees"), fees);
		assert_eq!(books.budgeted(MARCH, "dining"), -5_200);

		redo(&mut books, on_card.as_str(), without_fee);
		assert_eq!(books.available(MARCH, GIFT), 5_000);
		assert_eq!(
			books.budgeted(MARCH, "dining"),
			-5_000,
			"the picked source is kept"
		);
	}
}

/// A joined row never moves budget for a part that never moved any.
#[test]
fn a_split_with_one_recorded_purchase_only_takes_it_back_when_joined() {
	let mut books = with_card();
	change_card(&mut books, "g", GIFT, false);
	books.split(
		"g",
		"meal",
		"2027-03-02",
		vec![line(-3_000, Some("dining")), line(-1_000, None)],
	);
	change_card(&mut books, "g", GIFT, true);
	books.edit("meal", |row| row.splits[1].category = Some(cat("books")));
	assert_eq!(books.moved(), ["gift-cards > books 1000"]);
	assert_eq!(books.available(MARCH, GIFT), 4_000);
	books.edit("meal", |row| {
		row.splits.clear();
		row.category = Some(cat("dining"));
	});
	assert_eq!(books.moved(), ["books > gift-cards 1000"]);
	assert_eq!(books.available(MARCH, GIFT), 5_000);
	assert_eq!(books.budgeted(MARCH, "dining"), 0);
	assert_eq!(books.recorded("meal"), None);
}

/// Adding a fee to a transfer splits it, and its other side is a new row.
#[test]
fn a_load_given_a_fee_later_is_still_the_same_load() {
	let mut books = household(TODAY);
	books.stored(CardKind::Gift, "g", 0, "2027-03-01", GIFT);
	load_from_dining(&mut books, CHK, 2_000);
	let to_card = books.to("g");
	let add_fee = |row: &mut transactions::Draft| {
		row.payee = None;
		row.amount = cents(row.amount.minor() - 50);
		row.splits = vec![
			transactions::Line {
				payee: Some(to_card.clone()),
				..line(row.amount.minor() + 50, None)
			},
			line(-50, Some("bank-fees")),
		];
	};
	books.edit("load", add_fee);
	assert_eq!(books.moved(), [""; 0], "it ends where it began");
	assert_eq!(books.budgeted(MARCH, "dining"), -2_000);
	assert_eq!(books.data().card_moves.len(), 1);

	// The same edit on a load from before the account was a card.
	books.account("old", NewAccountKind::Cash);
	books.move_money("past", CHK, "old", "2027-03-02", 1_000);
	books.run(WalletCommand::AddCard(NewCard {
		id: card("o"),
		name: String::new(),
		look: look(),
		expiry: None,
		body: NewCardBody::ExistingAccount {
			kind: CardKind::Gift,
			account: AccountId::new("old"),
			envelope: existing(GIFT),
			follows_purchases: true,
		},
	}));
	let to_card = books.to("o");
	books.edit("past", |row| {
		row.payee = None;
		row.amount = cents(-1_050);
		row.splits = vec![
			transactions::Line {
				payee: Some(to_card.clone()),
				..line(-1_000, None)
			},
			line(-50, Some("bank-fees")),
		];
	});
	assert_eq!(books.moved(), [""; 0]);
	assert_eq!(books.balance("o"), 1_000);
}

/// One transfer rewritten as two: the row on the card it was on is the same
/// load, and the one on another card is new.
#[test]
fn a_transfer_split_across_two_cards_only_loads_the_new_one() {
	let mut books = household(TODAY);
	books.account("old", NewAccountKind::Cash);
	books.move_money("past", CHK, "old", "2027-03-02", 1_000);
	books.run(WalletCommand::AddCard(NewCard {
		id: card("a"),
		name: String::new(),
		look: look(),
		expiry: None,
		body: NewCardBody::ExistingAccount {
			kind: CardKind::Gift,
			account: AccountId::new("old"),
			envelope: existing(GIFT),
			follows_purchases: true,
		},
	}));
	books.stored(CardKind::Gift, "b", 0, "2027-03-01", "fun");
	let (to_a, to_b) = (books.to("a"), books.to("b"));
	books.edit("past", |row| {
		row.payee = None;
		row.amount = cents(-3_000);
		row.splits = [(&to_a, -1_000), (&to_b, -2_000)]
			.map(|(payee, amount)| transactions::Line {
				payee: Some(payee.clone()),
				..line(amount, None)
			})
			.to_vec();
	});
	assert_eq!(books.moved(), ["to-budget > fun 2000"]);
	assert_eq!((books.balance("a"), books.balance("b")), (1_000, 2_000));
}

#[test]
fn a_load_from_a_card_with_no_envelope_keeps_the_source_picked_for_it() {
	let mut books = household(TODAY);
	books.stored(CardKind::Gift, "bare", 5_000, "2027-03-01", "");
	books.stored(CardKind::Gift, "g", 0, "2027-03-01", GIFT);
	load_from_dining(&mut books, "bare", 2_000);
	assert_eq!(books.moved(), ["dining > gift-cards 2000"]);
	books.edit("load", |row| row.amount = cents(-3_000));
	assert_eq!(books.budgeted(MARCH, "dining"), -3_000);
	assert_eq!(books.available(MARCH, GIFT), 3_000);
}

#[test]
fn loading_from_a_card_with_an_envelope_asks_for_no_other_source() {
	let mut books = household(TODAY);
	books.stored(CardKind::Gift, "s", 5_000, "2027-03-01", "fun");
	books.stored(CardKind::Gift, "g", 0, "2027-03-01", GIFT);
	books.budget(MARCH, "food", 20_000);
	assert_eq!(books.to_budget(MARCH), 0);
	let load = books.load(
		2_000,
		"2027-03-02",
		LoadSource::Bought {
			paid_from: books.acct("s"),
			fee: None,
			budget_from: None,
		},
	);
	books.run(WalletCommand::AddMoney {
		card: card("g"),
		row: txn("load"),
		load,
	});
	assert_eq!(books.moved(), ["fun > gift-cards 2000"]);
}

#[test]
fn a_hidden_card_envelope_of_the_same_name_does_not_block_a_new_one() {
	let mut books = household(TODAY);
	books.write(|data| categories::set_category_hidden(data, &cat(GIFT), true));
	let load = books.load(1_000, "2027-03-01", income("presents"));
	books.loaded(CardKind::Gift, "g", load, CardEnvelope::GiftCards, true);
	let made = books.data().cards[&card("g")].envelope.clone().unwrap();
	assert_ne!(made, cat(GIFT));
	assert_ne!(
		books.data().categories[&made].group,
		books.data().categories[&cat(GIFT)].group
	);
}

#[test]
fn a_hidden_or_archived_card_envelope_sets_nothing_aside() {
	let mut books = with_card();
	books.write(|data| categories::archive_category(data, &cat(GIFT), day(TODAY)));
	assert!(!books.face("g").envelope_works);
	books.enter("g", "meal", "2027-03-02", -1_000, Some("dining"));
	assert_eq!(books.moved(), [""; 0]);
	assert_eq!(books.recorded("meal"), None);
}

#[test]
fn reversing_follows_the_record_even_into_the_red() {
	let mut books = with_card();
	books.enter("g", "meal", "2027-03-02", -4_000, Some("dining"));
	books.move_budget(MARCH, 24_000, "dining", "groceries");
	books.delete("meal");
	assert_eq!(
		books.available(MARCH, "dining"),
		-4_000,
		"shown, not adjusted"
	);
	assert_eq!(books.available(MARCH, GIFT), 5_000);
}

#[test]
fn after_a_plain_delete_the_reversal_changes_the_other_side_only() {
	let mut books = with_card();
	books.enter("g", "meal", "2027-03-02", -1_000, Some("fun"));
	// Veritas refuses this for an envelope with history, and Actual allows it.
	books.write(|data| {
		Ok(vec![Row::Category(veritas_domain::Category {
			tombstone: true,
			..data.categories[&cat("fun")].clone()
		})])
	});
	let to_budget = books.to_budget(MARCH);
	books.delete("meal");
	assert_eq!(books.available(MARCH, GIFT), 5_000);
	assert_eq!(books.to_budget(MARCH), to_budget - 1_000);
}

#[test]
fn a_negative_envelope_or_card_gives_nothing() {
	let mut books = with_card();
	books.budget(MARCH, GIFT, -100);
	books.enter("g", "one", "2027-03-02", -1_000, Some("dining"));
	assert_eq!(books.recorded("one"), Some(0));
	books.budget(MARCH, GIFT, 9_000);
	books.enter("g", "two", "2027-03-03", -5_000, Some("dining"));
	assert_eq!(books.recorded("two"), Some(-4_000));
	books.enter("g", "three", "2027-03-04", -5_000, Some("dining"));
	assert_eq!(books.recorded("three"), Some(0), "the card is at -1000");
}

/// GC-2.9: each of these leaves the budget cells and records alone.
#[test]
fn what_is_not_a_change_to_a_row_never_runs_the_rule() {
	let mut books = with_card();
	books.move_money("load", CHK, "g", "2027-03-02", 1_000);
	books.enter("g", "meal", "2027-03-03", -2_000, Some("dining"));
	books.account("payer", NewAccountKind::Checking);
	books.enter("payer", "in", "2027-03-01", 500, Some("pay"));
	books.move_money("other", "payer", "g", "2027-03-04", 500);
	// Moved by hand, so a second run would come out differently.
	books.move_budget(MARCH, 2_000, GIFT, "groceries");
	let shop = books
		.data()
		.payees
		.values()
		.find(|payee| payee.name == "Starting Balance")
		.unwrap()
		.id
		.clone();
	type Step = Box<dyn Fn(&veritas_domain::BudgetData) -> Result<Vec<Row>, CoreError>>;
	let steps: Vec<(&str, Step)> = vec![
		(
			"rename",
			Box::new(|data| accounts::rename_account(data, &AccountId::new(CHK), "Bank")),
		),
		(
			"close",
			Box::new(|data| {
				accounts::close_account(data, &AccountId::new("payer"), None, None, day(TODAY), 0.0)
			}),
		),
		(
			"off budget",
			Box::new(|data| {
				accounts::set_off_budget(data, &AccountId::new(CHK), true, None, day(TODAY))
			}),
		),
		(
			"on budget",
			Box::new(|data| {
				accounts::set_off_budget(data, &AccountId::new(CHK), false, None, day(TODAY))
			}),
		),
		(
			"payee",
			Box::new(move |data| payees::rename_payee(data, &shop, "Opening")),
		),
		(
			"hide",
			Box::new(|data| categories::set_category_hidden(data, &cat(GIFT), true)),
		),
		(
			"show",
			Box::new(|data| categories::set_category_hidden(data, &cat(GIFT), false)),
		),
		(
			"archive",
			Box::new(|data| categories::archive_category(data, &cat("dining"), day(TODAY))),
		),
		(
			"kind",
			Box::new(|_| {
				Ok(vec![Row::CategoryMeta(CategoryMetaRow {
					category: cat("fun"),
					meta: CategoryMeta {
						kind: Some(veritas_domain::CategoryKind::Savings),
						tax_bucket: None,
						archived_on: None,
					},
				})])
			}),
		),
	];
	for (name, step) in steps {
		let before = books.data().clone();
		books.write(|data| step(data));
		assert_eq!(books.data().budget_cells, before.budget_cells, "{name}");
		assert_eq!(books.data().card_moves, before.card_moves, "{name}");
		assert_eq!(books.moved(), [""; 0], "{name}");
		same_after_undo(&mut books, &before);
	}
}

fn same_after_undo(books: &mut Books, before: &veritas_domain::BudgetData) {
	books.check_undo(before);
}

#[test]
fn importing_or_reopening_a_budget_sets_nothing_aside() {
	let mut books = with_card();
	books.enter("g", "meal", "2027-03-02", -1_000, Some("dining"));
	let before = books.data().clone();
	let Books { session, root } = books;
	drop(session);
	let reopened =
		veritas_session::Session::open(&root.path().join("budget"), options(TODAY)).unwrap();
	let books = Books {
		session: reopened,
		root,
	};
	assert_eq!(books.data(), &before);
}

fn bill(account: &AccountId, payee: Option<veritas_domain::PayeeId>, amount: i64) -> Bill {
	Bill {
		name: Some("Club".to_owned()),
		payee,
		account: Some(account.clone()),
		amount: BillAmount::Exact(cents(amount)),
		date: BillDate::Once(day("2027-03-31")),
		category: (amount < 0).then(|| cat("dining")),
		posts_transaction: true,
	}
}

fn plan_bill(books: &mut Books, id: &str, bill: Bill) {
	let id = ScheduleId::new(id);
	books.write(move |data| bills::create_bill(data, &id, &bill, day("2027-03-20")));
}

#[test]
fn a_bill_paid_from_a_card_moves_its_budget_with_it() {
	let mut books = with_card();
	let account = books.acct("g");
	plan_bill(&mut books, "club", bill(&account, None, -1_000));
	books.session.run_schedules(day(TODAY)).unwrap();
	assert_eq!(books.balance("g"), 4_000);
	assert_eq!(books.moved(), ["gift-cards > dining 1000"]);
}

#[test]
fn a_bill_is_not_posted_to_a_put_away_card_and_does_not_bring_it_back() {
	let mut books = with_card();
	let account = books.acct("g");
	let to_card = books.to("g");
	books.says("g", "gone", 0);
	plan_bill(&mut books, "club", bill(&account, None, -1_000));
	let reload = bill(&AccountId::new(CHK), Some(to_card), -500);
	plan_bill(
		&mut books,
		"reload",
		Bill {
			name: Some("Reload".to_owned()),
			category: None,
			..reload
		},
	);
	books.put_away("g");
	let rows = books.data().transactions.len();
	books.session.run_schedules(day(TODAY)).unwrap();
	assert_eq!(books.data().transactions.len(), rows);
	assert!(books.face("g").put_away.is_some());
	assert!(books.session.card_effects().brought_back.is_empty());
}

#[test]
fn a_transfer_from_the_other_account_brings_a_card_back() {
	let mut books = with_card();
	books.says("g", "gone", 0);
	books.put_away("g");
	books.edit("gone", |row| row.notes = Some("spent it".to_owned()));
	assert!(books.face("g").put_away.is_some(), "a note doesn't");
	books.move_money("again", CHK, "g", "2027-03-20", 500);
	assert!(books.face("g").put_away.is_none());
	assert_eq!(books.data().cards[&card("g")].put_away_on, None);
	assert_eq!(books.session.card_effects().brought_back.len(), 1);
}

#[test]
fn the_shared_envelope_is_found_by_name_or_made() {
	let mut books = household(TODAY);
	assert_eq!(
		gift_cards_envelope(books.data()),
		GiftCardsEnvelope::Found(cat(GIFT))
	);
	books.write(|data| categories::rename_category(data, &cat(GIFT), "The gift card"));
	assert_eq!(
		gift_cards_envelope(books.data()),
		GiftCardsEnvelope::Found(cat(GIFT)),
		"CLS-13.1's key"
	);
	books.write(|data| categories::rename_category(data, &cat("fun"), "Gift Cards"));
	let load = books.load(1_000, "2027-03-01", income("presents"));
	let add = |books: &mut Books, id: &str| {
		let load = load.clone();
		books.try_run(WalletCommand::AddCard(veritas_session::wallet::NewCard {
			id: card(id),
			name: id.to_owned(),
			look: look(),
			expiry: None,
			body: veritas_session::wallet::NewCardBody::StoredValue {
				kind: CardKind::Gift,
				load: Some(load),
				envelope: CardEnvelope::GiftCards,
				follows_purchases: true,
			},
		}))
	};
	assert!(
		add(&mut books, "two-match").is_err(),
		"several matches, ask"
	);
	for id in [GIFT, "fun"] {
		books.write(|data| categories::rename_category(data, &cat(id), "Something else"));
		books.write(|data| categories::set_category_hidden(data, &cat(id), true));
		books.write(|data| categories::rename_category(data, &cat(id), id));
	}
	assert_eq!(
		gift_cards_envelope(books.data()),
		GiftCardsEnvelope::Missing
	);
	let before = books.data().clone();
	add(&mut books, "first").unwrap();
	let made = books.data().cards[&card("first")].envelope.clone().unwrap();
	assert_eq!(books.data().categories[&made].name, "Gift cards");
	assert_eq!(books.available(MARCH, made.as_str()), 1_000);
	books.check_undo(&before);
	add(&mut books, "second").unwrap();
	assert_eq!(books.data().cards[&card("second")].envelope, Some(made));
}

/// One thing a person might do, with everything about it made up.
#[derive(Clone, Debug)]
struct Act {
	what: u8,
	card: usize,
	envelope: usize,
	amount: i64,
	month: u32,
	day: u32,
	target: usize,
}

const CARDS: [&str; 3] = ["one", "two", "ride"];

/// Every account each card has had. A transit card gets another when it's
/// tracked again.
type Accounts = [Vec<AccountId>; 3];

const ENVELOPES: [&str; 5] = ["dining", "books", GIFT, "fun", "transit"];

fn acts() -> impl Strategy<Value = Vec<Act>> {
	acts_like(0u8..20, 0usize..3)
}

/// Mostly transfers on the transit card, saved again before and after it
/// stops being tracked.
fn transfers_and_saves() -> impl Strategy<Value = Vec<Act>> {
	let what = prop::sample::select(vec![3, 13, 15, 15, 15, 16, 16, 16, 17, 18, 19]);
	acts_like(what, prop::sample::select(vec![0, 1, 2, 2, 2, 2]))
}

fn acts_like(
	what: impl Strategy<Value = u8>,
	card: impl Strategy<Value = usize>,
) -> impl Strategy<Value = Vec<Act>> {
	let act = (
		what,
		card,
		0usize..5,
		1i64..9_000,
		1u32..=4,
		1u32..=28,
		0usize..16,
	)
		.prop_map(|(what, card, envelope, amount, month, day, target)| Act {
			what,
			card,
			envelope,
			amount,
			month,
			day,
			target,
		});
	prop::collection::vec(act, 1..14)
}

/// Does one act. `false` when it was refused, which is fine. `history` gets
/// the budget after every step but the last.
fn act(
	books: &mut Books,
	accounts: &mut Accounts,
	act: &Act,
	n: usize,
	history: &mut Vec<BudgetData>,
) -> bool {
	let on = format!("2027-{:02}-{:02}", act.month, act.day);
	let name = CARDS[act.card];
	let envelope = ENVELOPES[act.envelope];
	let had = &accounts[act.card];
	let account = had[act.day as usize % had.len()].clone();
	let next = accounts[(act.card + 1) % 3].last().unwrap().clone();
	// A card that stops being tracked with no rows takes its account along.
	if [&account, &next].map(|id| books.data().accounts[id].tombstone) != [false, false] {
		return false;
	}
	let rows: Vec<_> = books
		.data()
		.transactions
		.values()
		.filter(|row| {
			!row.tombstone
				&& row.account == account
				&& !matches!(row.split, veritas_domain::SplitRole::Child { .. })
		})
		.map(|row| row.id.clone())
		.collect();
	let picked = (!rows.is_empty()).then(|| rows[act.target % rows.len()].clone());
	let typed = |id: String, draft: transactions::Draft| {
		move |data: &veritas_domain::BudgetData| {
			let draft = transactions::Draft {
				id: Some(txn(&id)),
				..draft.clone()
			};
			Ok(transactions::add(data, &draft, &RuleBook::new(data), 0.0)?.rows)
		}
	};
	let id = format!("act-{n}");
	match act.what {
		0 | 1 => books
			.try_write(typed(id, draft(&account, &on, -act.amount, Some(envelope))))
			.is_ok(),
		2 => books
			.try_write(typed(id, draft(&account, &on, act.amount, Some(envelope))))
			.is_ok(),
		3 => {
			let other = [AccountId::new(CHK), next][act.target % 2].clone();
			let mut row = draft(&account, &on, -act.amount, None);
			if act.target.is_multiple_of(3) {
				row.amount = cents(act.amount);
			}
			row.payee = transactions::transfer_payee(books.data(), &other);
			books.try_write(typed(id, row)).is_ok()
		}
		4 => {
			let mut row = draft(&account, &on, -act.amount - 1, None);
			row.splits = vec![line(-act.amount, Some(envelope)), line(-1, Some("books"))];
			books.try_write(typed(id, row)).is_ok()
		}
		5 => picked.is_some_and(|id| {
			books
				.try_write(|data| transactions::delete(data, &id))
				.is_ok()
		}),
		6 => picked.is_some_and(|id| {
			books
				.try_write(|data| {
					let mut row = transactions::draft_of(data, &id)?;
					row.date = day(&on);
					if row.splits.is_empty() {
						row.amount = cents(-act.amount);
						if row.category.is_some() {
							row.category = Some(cat(envelope));
						}
					}
					transactions::edit(data, &id, &row, Some(&RuleBook::new(data)), 0.0)
				})
				.is_ok()
		}),
		7 => {
			let seen = cents(books.balance(name));
			books
				.try_run(WalletCommand::UpdateBalance {
					card: card(name),
					row: txn(&id),
					says: cents(act.amount),
					seen,
					category: None,
				})
				.is_ok()
		}
		8 => {
			change_card(books, name, envelope, act.target.is_multiple_of(2));
			true
		}
		9..=11 => picked.is_some_and(|id| split_or_join(books, &id, name, &next, act)),
		12 => {
			let (from, to) = (format!("{id}-a"), format!("{id}-b"));
			let (from, to) = if act.target.is_multiple_of(2) {
				(from, to)
			} else {
				(to, from)
			};
			let paid = typed(
				from.clone(),
				draft(&account, &on, -act.amount, Some(envelope)),
			);
			let got = typed(to.clone(), draft(&next, &on, act.amount, Some("books")));
			books.write(paid);
			history.push(books.data().clone());
			books.write(got);
			history.push(books.data().clone());
			books
				.try_write(|data| {
					make_transfer::make_transfer(data, &[txn(&from), txn(&to)], None, day(TODAY))
				})
				.unwrap();
			true
		}
		15 => picked.is_some_and(|id| {
			let before = books.data().clone();
			let saved = books.try_write(|data| {
				let mut row = transactions::draft_of(data, &id)?;
				row.notes = Some(format!("note {n}"));
				transactions::edit(data, &id, &row, Some(&RuleBook::new(data)), 0.0)
			});
			// A pair on two dates takes one date when either is saved.
			let what_counts = |data: &BudgetData| -> Vec<_> {
				data.transactions
					.values()
					.map(|row| (row.date, row.amount, row.account.clone()))
					.collect()
			};
			if what_counts(books.data()) == what_counts(&before) {
				assert_eq!(books.data().budget_cells, before.budget_cells, "a note");
				assert_eq!(books.data().card_moves, before.card_moves, "a note");
			}
			saved.is_ok()
		}),
		16 => {
			let other = [AccountId::new(CHK), next][act.target % 2].clone();
			let sign = if act.target.is_multiple_of(3) { -1 } else { 1 };
			let mut row = draft(&account, &on, sign * (act.amount + 500), None);
			row.splits = vec![
				transactions::Line {
					payee: transactions::transfer_payee(books.data(), &other),
					..line(sign * act.amount, None)
				},
				line(sign * 500, Some(["presents", envelope][act.target % 2])),
			];
			books.try_write(typed(id, row)).is_ok()
		}
		17 => picked.is_some_and(|id| {
			let other = [AccountId::new(CHK), next][act.target % 2].clone();
			books
				.try_write(|data| {
					let mut row = transactions::draft_of(data, &id)?;
					if row.splits.is_empty() {
						row.payee = transactions::transfer_payee(data, &other);
						row.category = None;
					}
					transactions::edit(data, &id, &row, Some(&RuleBook::new(data)), 0.0)
				})
				.is_ok()
		}),
		18 => {
			let opened = books
				.data()
				.transactions
				.values()
				.find(|row| {
					row.starting_balance
						&& row.account == account
						&& !row.tombstone && row.transfer.is_none()
						&& row.split == SplitRole::None
				})
				.cloned();
			let Some(opened) = opened else {
				return false;
			};
			let spent = -opened.amount.minor();
			let paid = typed(id.clone(), draft(&next, &on, spent, Some(envelope)));
			books.write(paid);
			history.push(books.data().clone());
			books
				.try_write(|data| {
					make_transfer::make_transfer(
						data,
						&[txn(&id), opened.id.clone()],
						None,
						day(TODAY),
					)
				})
				.unwrap();
			true
		}
		19 => {
			let started = books
				.try_run(WalletCommand::StartTracking {
					card: card("ride"),
					says: cents(act.amount),
					envelope: existing("transit"),
					follows_purchases: true,
					category: None,
				})
				.is_ok();
			if started {
				accounts[2].push(books.acct("ride"));
			}
			started
		}
		13 => {
			let seen = cents(books.balance("ride"));
			books
				.try_run(WalletCommand::StopTracking {
					card: card("ride"),
					row: txn(&id),
					seen,
					category: None,
				})
				.is_ok()
		}
		_ => {
			books.move_budget(
				&format!("2027-{:02}", act.month),
				act.amount % 1_000,
				GIFT,
				envelope,
			);
			true
		}
	}
}

/// Splits a purchase or a transfer, or makes a split one row again, and
/// checks which of the new lines have a record against GC-2.6's Splits.
fn split_or_join(
	books: &mut Books,
	id: &TransactionId,
	name: &str,
	next: &AccountId,
	act: &Act,
) -> bool {
	let envelope = ENVELOPES[act.envelope];
	let on_card = books.data().cards[&card(name)].clone();
	let into_transfer = act.amount % 2 == 1;
	let joins = books.row(id.as_str()).split == SplitRole::Parent;
	// Each line: whether it is money in or out, and whether it has a record.
	let lines = |books: &Books| -> Vec<(bool, bool)> {
		let data = books.data();
		data.transactions
			.values()
			.filter(|row| !row.tombstone && row.split != SplitRole::Parent)
			.filter(|row| row.category.is_some() || row.transfer.is_some())
			.filter(|row| {
				row.id == *id || matches!(&row.split, SplitRole::Child { parent } if parent == id)
			})
			.map(|row| {
				let other = row.transfer.as_ref();
				let recorded = data.card_moves.contains_key(&row.id)
					|| other.is_some_and(|other| data.card_moves.contains_key(other));
				let is_income = row
					.category
					.as_ref()
					.is_some_and(|id| data.categories[id].is_income);
				(
					other.is_some() || is_income || row.starting_balance,
					recorded,
				)
			})
			.collect()
	};
	let before = lines(books);
	let split = |data: &BudgetData| {
		let mut row = transactions::draft_of(data, id)?;
		if row.splits.is_empty() {
			let part = row.amount.minor() / 3;
			row.splits = vec![
				transactions::Line {
					payee: row.payee.take(),
					category: row.category.take(),
					..line(part, None)
				},
				line(
					row.amount.minor() - part,
					Some(if part > 0 && into_transfer {
						"presents"
					} else {
						envelope
					}),
				),
			];
		} else {
			row.splits.clear();
			if into_transfer {
				row.payee = transactions::transfer_payee(data, next);
			} else {
				row.payee = None;
				row.category = Some(cat(envelope));
			}
		}
		transactions::edit(data, id, &row, Some(&RuleBook::new(data)), 0.0)
	};
	if books.try_write(split).is_err() {
		return false;
	}
	// A new row on another card is a new load there, whatever this one was.
	let still_its_account = on_card.account.as_ref() == Some(&books.row(id.as_str()).account);
	if !still_its_account || joins && into_transfer {
		return true;
	}
	for (money, recorded) in lines(books) {
		let same: Vec<bool> = before
			.iter()
			.filter(|(was, _)| *was == money)
			.map(|(_, recorded)| *recorded)
			.collect();
		let expected = if same.is_empty() {
			before.iter().all(|(_, recorded)| *recorded) && (money || on_card.follows_purchases)
		} else {
			same.iter().all(|recorded| *recorded)
		};
		assert_eq!(recorded, expected, "{id}, money in or out: {money}");
	}
	true
}

/// Actual's identity: what is budgeted and what isn't adds up to the cash in
/// the budget, in the last month that has everything in it.
fn conserved(books: &Books) {
	const LAST: &str = "2027-04";
	let sheet = books.sheet();
	let month = sheet.month(ym(LAST)).unwrap();
	let held: i64 = month
		.categories
		.iter()
		.filter(|(id, _)| !books.data().categories[*id].is_income)
		.map(|(_, cell)| cell.balance.minor())
		.sum();
	let cash: i64 = books
		.data()
		.accounts
		.keys()
		.map(|id| accounts::balances(books.data(), id).unwrap().total.minor())
		.sum();
	let unfiled: i64 = books
		.data()
		.transactions
		.values()
		.filter(|row| {
			!row.tombstone
				&& row.category.is_none()
				&& row.transfer.is_none()
				&& row.split != veritas_domain::SplitRole::Parent
		})
		.map(|row| row.amount.minor())
		.sum();
	assert_eq!(held + month.summary.to_budget.minor(), cash - unfiled);
}

/// A record says what is in the budget because of its row, so what the cells
/// hold beyond the records is what was there without any card.
fn budgeted_by_records(books: &Books) -> i64 {
	books
		.data()
		.card_moves
		.values()
		.map(|record| match record.other {
			Some(_) => 0,
			None => record.amount.minor(),
		})
		.sum()
}

fn budgeted_in_all(books: &Books) -> i64 {
	books
		.data()
		.budget_cells
		.values()
		.map(|cell| cell.budgeted.minor())
		.sum()
}

/// What each envelope is budgeted in each month beyond what the records say
/// moved there.
fn without_records(books: &Books) -> BTreeMap<(YearMonth, CategoryId), i64> {
	let mut left: BTreeMap<(YearMonth, CategoryId), i64> = books
		.data()
		.budget_cells
		.iter()
		.map(|(key, cell)| (key.clone(), cell.budgeted.minor()))
		.collect();
	for record in books.data().card_moves.values() {
		let amount = record.amount.minor();
		*left
			.entry((record.month, record.envelope.clone()))
			.or_default() -= amount;
		if let Some(other) = &record.other {
			*left.entry((record.month, other.clone())).or_default() += amount;
		}
	}
	left.retain(|_, amount| *amount != 0);
	left
}

fn records_fit_their_rows(books: &Books) {
	let data = books.data();
	for (id, record) in &data.card_moves {
		assert_eq!(id, &record.transaction);
		let row = &data.transactions[id];
		assert!(!row.tombstone, "no record outlives its row");
		assert!(
			row.transfer
				.as_ref()
				.is_none_or(|leg| !data.card_moves.contains_key(leg)),
			"a transfer moves budget once"
		);
	}
}

fn three_cards() -> (Books, Accounts) {
	let mut books = household("2027-03-31");
	books.gift("one", 5_000, "2027-03-01");
	books.stored(CardKind::Gift, "two", 3_000, "2027-02-10", "fun");
	books.stored(CardKind::Transit, "ride", 2_000, "2027-03-01", "transit");
	let accounts = CARDS.map(|name| vec![books.acct(name)]);
	(books, accounts)
}

/// GC-2.6: a record is all its row did to the budget, envelope by
/// envelope. Cards keep their envelopes here, because changing one moves
/// budget that no record names (GC-2.8).
fn check_each_envelope(acts: &[Act]) {
	let (mut books, mut accounts) = three_cards();
	let mut expected = without_records(&books);
	for (n, next) in acts.iter().enumerate() {
		if next.what == 8 {
			continue;
		}
		let budgeted = books.data().budget_cells.clone();
		let done = act(&mut books, &mut accounts, next, n, &mut Vec::new());
		if done && next.what == 14 {
			for (key, cell) in &books.data().budget_cells {
				let was = budgeted.get(key).map_or(0, |cell| cell.budgeted.minor());
				*expected.entry(key.clone()).or_default() += cell.budgeted.minor() - was;
			}
			expected.retain(|_, amount| *amount != 0);
		}
		assert_eq!(&without_records(&books), &expected, "after {:?}", next);
		records_fit_their_rows(&books);
	}
}

proptest! {
	#![proptest_config(ProptestConfig {
		cases: 60,
		max_shrink_iters: 200,
		..ProptestConfig::default()
	})]

	#[test]
	fn each_envelope_and_month_holds_what_its_records_say(acts in acts()) {
		check_each_envelope(&acts);
	}

	#[test]
	fn each_envelope_does_through_transfers_and_saves(acts in transfers_and_saves()) {
		check_each_envelope(&acts);
	}

	#[test]
	fn no_cent_is_made_or_lost(acts in acts()) {
		let (mut books, mut accounts) = three_cards();
		let base = budgeted_in_all(&books) - budgeted_by_records(&books);
		let mut history = vec![books.data().clone()];
		for (n, next) in acts.iter().enumerate() {
			if !act(&mut books, &mut accounts, next, n, &mut history) || books.data() == history.last().unwrap() {
				continue;
			}
			conserved(&books);
			prop_assert_eq!(
				budgeted_in_all(&books) - budgeted_by_records(&books),
				base,
				"only what a record says came from To Budget did"
			);
			records_fit_their_rows(&books);
			history.push(books.data().clone());
		}
		while history.len() > 1 {
			history.pop();
			books.session.undo().unwrap();
			same(books.data(), history.last().unwrap(), "undo");
		}
	}
}
