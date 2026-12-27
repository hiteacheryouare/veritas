//! Transfers on cards that are saved again, made from two rows, or left
//! behind when a card stops being tracked, and what the core says moved
//! (GC-2.6).

use veritas_domain::{AccountId, CardKind};
use veritas_engine::Envelope;
use veritas_session::transactions::Line;
use veritas_session::wallet::{
	LoadSource, WalletCommand, budget_moved, default_load_source, envelope_change_amount,
	moved_with,
};
use veritas_session::{categories, make_transfer};

use crate::books::*;
use crate::gift_examples::{change_envelope, existing};

const TODAY: &str = "2027-03-31";
const MARCH: &str = "2027-03";

fn held(books: &Books, envelopes: &[&str]) -> Vec<i64> {
	envelopes
		.iter()
		.map(|envelope| books.available(MARCH, envelope))
		.collect()
}

fn stop_tracking(books: &mut Books, id: &str, row: &str) {
	let seen = cents(books.balance(id));
	books.run(WalletCommand::StopTracking {
		card: card(id),
		row: txn(row),
		seen,
		category: None,
	});
}

/// The row that opened a card.
fn opening(books: &Books, id: &str) -> String {
	let account = books.acct(id);
	books
		.data()
		.transactions
		.values()
		.find(|row| row.starting_balance && row.account == account)
		.unwrap()
		.id
		.to_string()
}

fn pair(books: &mut Books, a: &str, b: &str) {
	books.write(|data| make_transfer::make_transfer(data, &[txn(a), txn(b)], None, day(TODAY)));
}

/// 2000 put on a transit card, 1500 of it from a gift card.
fn reload_from_a_gift_card() -> Books {
	let mut books = household(TODAY);
	books.gift("a", 5_000, "2027-03-01");
	books.stored(CardKind::Transit, "t", 1_000, "2027-03-01", "transit");
	let from_a = Line {
		payee: Some(books.to("a")),
		..line(1_500, None)
	};
	books.split(
		"t",
		"reload",
		"2027-03-02",
		vec![from_a, line(500, Some("presents"))],
	);
	assert_eq!(held(&books, &[GIFT, "transit"]), [3_500, 3_000]);
	books
}

#[test]
fn saving_a_split_on_a_card_that_stopped_being_tracked_moves_nothing() {
	let mut books = reload_from_a_gift_card();
	stop_tracking(&mut books, "t", "rest");
	assert_eq!(held(&books, &[GIFT, "transit"]), [3_500, 0]);
	let (cells, moves) = (
		books.data().budget_cells.clone(),
		books.data().card_moves.len(),
	);
	for note in ["once", "twice"] {
		books.edit("reload", |row| row.notes = Some(note.to_owned()));
		assert_eq!(books.data().budget_cells, cells, "{note}");
		assert_eq!(books.data().card_moves.len(), moves, "{note}");
	}
	assert_eq!(books.balance("a"), 3_500);
}

#[test]
fn an_opening_balance_that_becomes_a_transfer_counts_once() {
	let mut books = household(TODAY);
	books.gift("a", 5_000, "2027-03-01");
	books.stored(CardKind::Gift, "b", 8_000, "2027-03-01", "");
	let row = opening(&books, "a");
	let from_b = books.to("b");
	let before = books.data().clone();
	books.edit(&row, |row| row.payee = Some(from_b.clone()));
	assert_eq!((books.balance("a"), books.balance("b")), (5_000, 3_000));
	assert_eq!(held(&books, &[GIFT]), [5_000]);
	books.check_undo(&before);
	books.delete(&row);
	assert_eq!(books.balance("a"), 0);
	assert_eq!(held(&books, &[GIFT]), [0]);
	assert_eq!(books.data().card_moves.len(), 0);
}

#[test]
fn an_opening_balance_paired_with_spending_on_another_card_counts_once() {
	let mut books = household(TODAY);
	books.gift("a", 5_000, "2027-03-01");
	books.gift("b", 8_000, "2027-03-01");
	books.enter("b", "bought", "2027-03-02", -5_000, Some("dining"));
	let dining = books.available(MARCH, "dining");
	let row = opening(&books, "a");
	pair(&mut books, "bought", &row);
	assert_eq!((books.balance("a"), books.balance("b")), (5_000, 3_000));
	assert_eq!(held(&books, &[GIFT]), [8_000]);
	assert_eq!(books.available(MARCH, "dining"), dining);
}

/// The paying side of a load has no record, and the card's own names no other
/// card, so only the card's row says what moved.
#[test]
fn only_a_card_shows_what_a_load_moved() {
	let mut books = household(TODAY);
	books.gift("a", 5_000, "2027-03-01");
	books.gift("b", 0, "2027-03-01");
	books.stored(CardKind::Gift, "c", 0, "2027-03-01", "fun");
	books.move_money("load", CHK, "a", "2027-03-02", 1_000);
	books.move_money("between", "a", "c", "2027-03-03", 700);
	books.move_money("within", "a", "b", "2027-03-04", 300);
	let shown = |id: &str| {
		let far = books.row(id).transfer.clone().unwrap();
		[txn(id), far].map(|id| moved_with(books.data(), &id).map(|moved| moved.amount.minor()))
	};
	assert_eq!(shown("load"), [None, Some(1_000)]);
	assert_eq!(shown("between"), [Some(700), Some(700)]);
	assert_eq!(shown("within"), [None, None]);
}

/// GC-2.6, Deleted envelopes: nothing the core hands out names the old one.
#[test]
fn an_envelope_deleted_with_its_history_moved_is_read_as_the_new_one() {
	let mut books = household(TODAY);
	books.budget(MARCH, "transit", 5_000);
	books.stored(CardKind::Transit, "t", 1_000, "2027-03-01", "transit");
	books.enter("t", "ride", "2027-03-02", -200, Some("dining"));
	let months = books.sheet().months().to_vec();
	books.write(|data| {
		categories::delete_category_moving_history(data, &months, &cat("transit"), &cat("fun"))
	});
	let face = books.face("t");
	assert_eq!(face.envelope, Some(cat("fun")));
	assert!(face.envelope_works);
	let fun = Envelope::Category(cat("fun"));
	let moved = moved_with(books.data(), &txn("ride")).unwrap();
	assert_eq!(
		(moved.from, moved.to),
		(fun.clone(), Envelope::Category(cat("dining")))
	);
	let account = books.acct("t");
	let source = default_load_source(
		books.data(),
		&books.sheet(),
		CardKind::Transit,
		Some(&account),
		Some(&cat("transit")),
		cents(500),
		day(TODAY),
	);
	assert_eq!(source.unwrap(), Some(fun.clone()));
	let more = books.load(
		500,
		TODAY,
		LoadSource::Bought {
			paid_from: AccountId::new(CHK),
			fee: None,
			budget_from: Some(fun),
		},
	);
	books.run(WalletCommand::AddMoney {
		card: card("t"),
		row: txn("more"),
		load: more,
	});

	// Saving the form as it opened keeps the envelope and moves nothing.
	books.write(|data| categories::set_category_hidden(data, &cat("fun"), true));
	assert!(books.available(MARCH, "fun") > 0 && books.balance("t") > 0);
	let cells = books.data().budget_cells.clone();
	let change =
		envelope_change_amount(books.data(), &books.sheet(), &card("t"), Some(&cat("fun")));
	assert_eq!(change.unwrap(), cents(0));
	change_envelope(&mut books, "t", existing("fun"));
	assert_eq!(books.data().budget_cells, cells);
	assert_eq!(books.face("t").envelope, Some(cat("fun")));

	books.write(|data| categories::rename_category(data, &cat("dining"), "Eating out"));
	books.write(|data| {
		categories::delete_category_moving_history(data, &months, &cat("dining"), &cat("fun"))
	});
	let record = &books.data().card_moves[&txn("ride")];
	assert_eq!(record.amount, cents(-200));
	assert_eq!(budget_moved(books.data(), record).unwrap(), None);
	assert_eq!(moved_with(books.data(), &txn("ride")), None, "one envelope");
}
