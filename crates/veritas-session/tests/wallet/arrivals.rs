//! Money arriving on a card that owes, or in an envelope that already holds
//! it (GC-2.4, TR-3.1), and what follows a card to its new envelope (GC-2.6).

use proptest::prelude::*;
use veritas_domain::{AccountId, BudgetData, CardId, CardKind, SplitRole};
use veritas_engine::Envelope;
use veritas_session::transactions::Line;
use veritas_session::wallet::{CountedReload, LoadSource, WalletCommand, default_load_source};

use crate::books::*;
use crate::gift_examples::{change_envelope, existing, income};

const TODAY: &str = "2027-03-31";
const MARCH: &str = "2027-03";

fn from_chk(from: Option<Envelope>) -> LoadSource {
	LoadSource::Bought {
		paid_from: AccountId::new(CHK),
		fee: None,
		budget_from: from,
	}
}

fn load(books: &mut Books, id: &str, row: &str, date: &str, amount: i64, from: Option<Envelope>) {
	let load = books.load(amount, date, from_chk(from));
	books.run(WalletCommand::AddMoney {
		card: card(id),
		row: txn(row),
		load,
	});
}

/// What a row, or the other side of its transfer, set aside and what it only
/// paid off.
fn moved_and_owed(books: &Books, id: &str) -> (i64, i64) {
	let moves = &books.data().card_moves;
	let record = moves
		.get(&txn(id))
		.or_else(|| moves.get(books.row(id).transfer.as_ref()?))
		.unwrap();
	(record.amount.minor(), record.owed.minor())
}

/// A gift card of 1000 that a 1200 lunch took to 200 below 0.
fn overspent() -> Books {
	let mut books = household(TODAY);
	books.gift("g", 1_000, "2027-03-01");
	books.enter("g", "lunch", "2027-03-02", -1_200, Some("dining"));
	assert_eq!(books.moved(), ["gift-cards > dining 1000"]);
	books
}

/// GC-2.4: a refund gives the card no more than its envelope has left.
#[test]
fn a_refund_into_an_overspent_envelope_sets_aside_what_that_can_give() {
	let mut books = household(TODAY);
	books.gift("g", 1_000, "2027-03-01");
	books.enter(CHK, "over", "2027-03-02", -800, Some("fun"));
	books.enter("g", "refund", "2027-03-03", 1_000, Some("fun"));
	assert_eq!(books.moved(), ["fun > gift-cards 200"]);
	assert_eq!(books.available(MARCH, "fun"), 0);
	assert_eq!(moved_and_owed(&books, "refund"), (200, 0));
}

#[test]
fn a_refund_after_an_overspent_purchase_sets_aside_only_what_the_card_holds() {
	let mut books = overspent();
	let before = books.data().clone();
	books.enter("g", "refund", "2027-03-03", 1_200, Some("dining"));
	assert_eq!(books.moved(), ["dining > gift-cards 1000"]);
	assert_eq!(books.balance("g"), 1_000);
	assert_eq!(moved_and_owed(&books, "refund"), (1_000, 200));
	assert_eq!(books.available(MARCH, GIFT), 1_000);
	assert_eq!(books.available(MARCH, "dining"), 20_000);
	assert_eq!(books.month(MARCH).1, 0);
	books.check_undo(&before);
}

/// The card envelope can hold other money too, which the refund leaves alone.
#[test]
fn a_refund_is_set_aside_in_an_envelope_that_holds_other_money() {
	let mut books = household(TODAY);
	books.stored(CardKind::Gift, "g", 5_000, "2027-03-01", "groceries");
	books.enter("g", "lunch", "2027-03-02", -4_000, Some("dining"));
	books.enter("g", "refund", "2027-03-03", 4_000, Some("dining"));
	assert_eq!(books.available(MARCH, "groceries"), 59_405 + 5_000);
	assert_eq!(books.available(MARCH, "dining"), 20_000);
}

#[test]
fn every_kind_of_money_arriving_pays_off_the_card_first() {
	let mut own = overspent();
	load(&mut own, "g", "load", "2027-03-03", 5_000, None);
	assert_eq!(own.moved(), ["to-budget > gift-cards 4800"]);

	let mut gift = overspent();
	let more = gift.load(5_000, "2027-03-03", income("presents"));
	gift.run(WalletCommand::AddMoney {
		card: card("g"),
		row: txn("load"),
		load: more,
	});
	assert_eq!(gift.moved(), ["to-budget > gift-cards 4800"]);

	let mut sent = overspent();
	sent.stored(CardKind::Gift, "bare", 5_000, "2027-03-01", "");
	sent.move_money("load", "bare", "g", "2027-03-03", 5_000);
	assert_eq!(sent.moved(), ["to-budget > gift-cards 4800"]);

	for books in [own, gift, sent] {
		assert_eq!(books.available(MARCH, GIFT), 4_800);
		assert_eq!(books.balance("g"), 4_800);
	}

	let mut small = overspent();
	load(&mut small, "g", "load", "2027-03-03", 150, None);
	assert_eq!(moved_and_owed(&small, "load"), (0, 150));
	assert_eq!(small.available(MARCH, GIFT), 0);
}

#[test]
fn an_edited_load_keeps_what_it_paid_off() {
	let mut books = overspent();
	load(&mut books, "g", "load", "2027-03-03", 5_000, None);
	books.edit("load", |row| row.date = day("2027-03-05"));
	assert_eq!(moved_and_owed(&books, "load"), (4_800, 200));
	books.edit("load", |row| row.amount = cents(-6_000));
	assert_eq!(moved_and_owed(&books, "load"), (5_800, 200));
	books.edit("load", |row| row.amount = cents(-100));
	assert_eq!(moved_and_owed(&books, "load"), (0, 100));

	// What was spent since is not something the load paid off.
	let mut books = household(TODAY);
	books.gift("g", 0, "2027-03-01");
	load(&mut books, "g", "load", "2027-03-02", 5_000, None);
	books.enter("g", "dinner", "2027-03-03", -4_000, Some("dining"));
	books.edit("load", |row| row.date = day("2027-03-01"));
	assert_eq!(books.available(MARCH, GIFT), 1_000);
	assert_eq!(moved_and_owed(&books, "load"), (5_000, 0));
}

#[test]
fn split_lines_share_what_the_row_paid_off() {
	let mut books = overspent();
	books.enter("g", "both", "2027-03-03", 1_000, Some("presents"));
	assert_eq!(books.recorded("both"), Some(800));
	books.edit("both", |row| {
		row.category = None;
		row.splits = vec![line(150, Some("presents")), line(850, Some("pay"))];
	});
	let records = |books: &Books| -> Vec<(i64, i64)> {
		let data = books.data();
		let mut lines: Vec<_> = data
			.transactions
			.values()
			.filter(|row| !row.tombstone && row.account == books.acct("g"))
			.filter(|row| row.amount.minor() > 0 && row.split != SplitRole::Parent)
			.filter_map(|row| data.card_moves.get(&row.id))
			.map(|record| (record.amount.minor(), record.owed.minor()))
			.collect();
		lines.sort_unstable();
		lines
	};
	assert_eq!(records(&books), [(0, 150), (800, 50), (1_000, 0)]);
	assert_eq!(books.available(MARCH, GIFT), 800);
	books.edit("both", |row| {
		row.splits.clear();
		row.category = Some(cat("presents"));
	});
	assert_eq!(records(&books), [(800, 200), (1_000, 0)]);
}

/// The place the form would pick, and what a load with no picker moves.
fn picked_and_moved(books: &mut Books, amount: i64) -> (Option<Envelope>, Vec<String>) {
	let account = books.acct("t");
	let today = books.session.today();
	let picked = books
		.session
		.with_sheet(today, |data, sheet| {
			default_load_source(
				data,
				sheet,
				CardKind::Transit,
				Some(&account),
				Some(&cat("transit")),
				cents(amount),
				day("2027-03-05"),
			)
		})
		.unwrap();
	load(books, "t", "load", "2027-03-05", amount, None);
	(picked, books.moved())
}

#[test]
fn a_transit_load_takes_from_to_budget_only_what_its_envelope_lacks() {
	let own = Some(Envelope::Category(cat("transit")));
	for (budgeted, on_card, amount, picked, moved) in [
		(2_000, 300, 2_000, own.clone(), &[][..]),
		(
			0,
			3_000,
			2_000,
			Some(Envelope::ToBudget),
			&["to-budget > transit 2000"],
		),
		(
			1_500,
			0,
			4_000,
			Some(Envelope::ToBudget),
			&["to-budget > transit 2500"],
		),
		(
			0,
			0,
			5_000,
			Some(Envelope::ToBudget),
			&["to-budget > transit 5000"],
		),
	] {
		let mut books = household(TODAY);
		books.budget(MARCH, "transit", budgeted);
		books.stored(CardKind::Transit, "t", on_card, "2027-03-01", "transit");
		let got = picked_and_moved(&mut books, amount);
		assert_eq!(got.0, picked, "{budgeted} {on_card} {amount}");
		let steps: Vec<_> = got
			.1
			.iter()
			.filter(|step| !step.starts_with("transit >"))
			.collect();
		assert_eq!(steps, moved.iter().collect::<Vec<_>>());
		assert!(books.available(MARCH, "transit") >= books.balance("t"));
	}
}

#[test]
fn a_transit_load_with_nothing_to_take_it_from_asks() {
	let mut books = household(TODAY);
	books.stored(CardKind::Transit, "t", 0, "2027-03-01", "transit");
	let more = books.load(30_000, "2027-03-05", from_chk(None));
	let command = WalletCommand::AddMoney {
		card: card("t"),
		row: txn("load"),
		load: more,
	};
	assert_eq!(books.to_budget(MARCH), 20_000);
	assert!(books.try_run(command).is_err());
}

#[test]
fn a_transit_load_that_was_covered_stays_covered_when_its_date_changes() {
	let mut books = household(TODAY);
	books.budget(MARCH, "transit", 4_000);
	books.stored(CardKind::Transit, "t", 0, "2027-03-01", "transit");
	load(&mut books, "t", "load", "2027-03-05", 4_000, None);
	books.enter("t", "rides", "2027-03-06", -3_000, Some("transit"));
	books.edit("load", |row| row.date = day("2027-03-04"));
	assert_eq!(moved_and_owed(&books, "load").0, 0);
	assert_eq!(books.available(MARCH, "transit"), 1_000);
}

/// Two cards on one envelope can't both count on the same money in it.
#[test]
fn cards_that_share_an_envelope_share_what_it_holds() {
	let mut books = household(TODAY);
	books.stored(CardKind::Transit, "other", 3_000, "2027-03-01", "transit");
	books.stored(CardKind::Transit, "t", 0, "2027-03-01", "transit");
	load(&mut books, "t", "load", "2027-03-05", 2_000, None);
	assert_eq!(books.available(MARCH, "transit"), 5_000);
}

#[test]
fn a_load_edited_after_its_card_changed_envelopes_moves_by_the_change() {
	let mut books = household(TODAY);
	books.budget(MARCH, "transit", 1_500);
	books.stored(CardKind::Transit, "t", 0, "2027-03-01", "transit");
	load(&mut books, "t", "load", "2027-03-05", 4_000, None);
	assert_eq!(moved_and_owed(&books, "load").0, 2_500);
	change_envelope(&mut books, "t", existing("fun"));
	let (transit, fun) = (
		books.available(MARCH, "transit"),
		books.available(MARCH, "fun"),
	);
	books.edit("load", |row| row.date = day("2027-03-04"));
	assert_eq!(books.moved(), [""; 0]);
	books.edit("load", |row| row.amount = cents(-4_600));
	assert_eq!(moved_and_owed(&books, "load").0, 3_100);
	assert_eq!(books.available(MARCH, "transit"), transit);
	assert_eq!(books.available(MARCH, "fun"), fun + 600);
}

#[test]
fn a_deleted_purchase_gives_its_money_back_to_the_envelope_the_card_has_now() {
	let mut books = household(TODAY);
	books.gift("g", 5_000, "2027-03-01");
	books.enter("g", "lunch", "2027-03-02", -2_000, Some("dining"));
	change_envelope(&mut books, "g", existing("fun"));
	assert_eq!(books.available(MARCH, "fun"), 3_000);
	let before = books.data().clone();
	books.delete("lunch");
	assert_eq!(
		books.moved(),
		["dining > gift-cards 2000", "gift-cards > fun 2000"]
	);
	assert_eq!(books.available(MARCH, "fun"), 5_000);
	assert_eq!(books.available(MARCH, GIFT), 0);
	books.check_undo(&before);
}

#[test]
fn a_deleted_load_from_before_the_change_leaves_every_cell_at_0() {
	let mut books = household(TODAY);
	books.gift("g", 0, "2027-02-01");
	load(&mut books, "g", "load", "2027-02-10", 5_000, None);
	change_envelope(&mut books, "g", existing("fun"));
	books.delete("load");
	for month in ["2027-02", MARCH] {
		for envelope in [GIFT, "fun"] {
			assert_eq!(books.budgeted(month, envelope), 0, "{month} {envelope}");
			assert_eq!(books.available(month, envelope), 0, "{month} {envelope}");
		}
	}
}

/// A purchase filed in the old envelope itself moves no budget, but what it
/// spent there still follows the card.
#[test]
fn an_edited_purchase_filed_in_the_old_envelope_follows_the_card() {
	let mut books = household(TODAY);
	books.gift("g", 5_000, "2027-03-01");
	books.enter("g", "book", "2027-03-02", -2_000, Some(GIFT));
	change_envelope(&mut books, "g", existing("fun"));
	books.edit("book", |row| row.amount = cents(-2_500));
	assert_eq!(books.moved(), ["fun > gift-cards 500"]);
	assert_eq!(books.available(MARCH, "fun"), 2_500);
	books.edit("book", |row| row.category = Some(cat("dining")));
	assert_eq!(books.available(MARCH, "fun"), 2_500);
	assert_eq!(books.available(MARCH, GIFT), 0);
	assert_eq!(books.available(MARCH, "dining"), 20_000);
}

#[test]
fn both_sides_of_a_card_transfer_follow_their_cards() {
	let mut books = household(TODAY);
	books.gift("a", 5_000, "2027-03-01");
	books.stored(CardKind::Gift, "b", 0, "2027-03-01", "books");
	books.move_money("over", "a", "b", "2027-03-02", 2_000);
	change_envelope(&mut books, "a", existing("fun"));
	change_envelope(&mut books, "b", existing("fuel"));
	books.delete("over");
	assert_eq!(books.available(MARCH, "fun"), 5_000);
	for envelope in [GIFT, "books", "fuel"] {
		assert_eq!(books.available(MARCH, envelope), 0, "{envelope}");
	}
}

/// 5000 in Gift cards, 2000 of it spent there, and the rest moved to Fun.
fn moved_to_fun() -> Books {
	let mut books = household(TODAY);
	books.gift("g", 5_000, "2027-03-01");
	books.enter("g", "book", "2027-03-02", -2_000, Some(GIFT));
	change_envelope(&mut books, "g", existing("fun"));
	books
}

#[test]
fn a_purchase_that_leaves_the_card_gives_its_money_to_the_new_envelope() {
	let mut books = moved_to_fun();
	let chk = books.acct(CHK);
	books.edit("book", |row| row.account = chk.clone());
	assert_eq!(books.moved(), ["gift-cards > fun 2000"]);
	assert_eq!(books.available(MARCH, "fun"), 5_000);
	assert_eq!(books.available(MARCH, GIFT), -2_000);

	let mut books = moved_to_fun();
	books.stored(CardKind::Gift, "other", 3_000, "2027-03-01", "books");
	let other = books.acct("other");
	books.edit("book", |row| row.account = other.clone());
	assert_eq!(
		books.moved(),
		["books > gift-cards 2000", "gift-cards > fun 2000"]
	);
	assert_eq!(books.available(MARCH, "fun"), 5_000);
	assert_eq!(books.available(MARCH, GIFT), 0);
	assert_eq!(books.available(MARCH, "books"), 1_000);
}

#[test]
fn a_transfer_inside_one_envelope_follows_a_card_that_left_it() {
	let mut books = household(TODAY);
	books.gift("a", 5_000, "2027-03-01");
	books.gift("b", 0, "2027-03-01");
	books.move_money("over", "a", "b", "2027-03-02", 2_000);
	change_envelope(&mut books, "a", existing("fun"));
	books.edit("over", |row| row.amount = cents(-1_500));
	assert_eq!(books.moved(), ["gift-cards > fun 500"]);
	books.delete("over");
	assert_eq!(books.available(MARCH, "fun"), 5_000);
	assert_eq!(books.available(MARCH, GIFT), 0);
}

#[test]
fn a_load_that_was_all_owed_works_out_the_rest_when_it_grows() {
	let mut books = overspent();
	load(&mut books, "g", "load", "2027-03-03", 100, None);
	assert_eq!(moved_and_owed(&books, "load"), (0, 100));
	books.edit("load", |row| row.amount = cents(-5_000));
	assert_eq!(moved_and_owed(&books, "load"), (4_800, 200));
	assert_eq!(books.available(MARCH, GIFT), books.balance("g"));
}

#[test]
fn income_split_into_a_refund_and_income_owes_once() {
	for refund_first in [true, false] {
		let mut books = overspent();
		books.enter("g", "both", "2027-03-03", 1_000, Some("presents"));
		books.edit("both", |row| {
			row.category = None;
			row.splits = vec![line(150, Some("dining")), line(850, Some("presents"))];
			if !refund_first {
				row.splits.reverse();
			}
		});
		assert_eq!(books.available(MARCH, GIFT), 800, "{refund_first}");
	}
}

/// One command gives what its rows would give entered one at a time.
#[test]
fn a_load_does_not_count_the_spending_after_it() {
	let start = || {
		let mut books = household(TODAY);
		books.budget(MARCH, "transit", 2_000);
		books.stored(CardKind::Transit, "t", 0, "2027-03-01", "transit");
		books
	};
	let mut together = start();
	let load_line = Line {
		payee: Some(together.to(CHK)),
		..line(2_000, None)
	};
	together.split(
		"t",
		"both",
		"2027-03-05",
		vec![line(-200, Some("transit")), load_line],
	);
	let mut apart = start();
	load(&mut apart, "t", "load", "2027-03-05", 2_000, None);
	apart.enter("t", "fee", "2027-03-05", -200, Some("transit"));
	for books in [together, apart] {
		assert_eq!(books.available(MARCH, "transit"), 1_800);
		assert_eq!(books.budgeted(MARCH, "transit"), 2_000);
	}
}

const HELD_IN: [&str; 3] = [GIFT, "fun", "fuel"];

/// Rows, edits, deletes and new envelopes on two cards that never go below 0,
/// in envelopes that hold nothing else.
fn changes() -> impl Strategy<Value = Vec<(u8, usize, usize, i64, usize)>> {
	let change = (0u8..12, 0usize..2, 0usize..5, 1i64..3_000, 0usize..16);
	prop::collection::vec(change, 4..22)
}

/// `false` when it can't be done without taking a card below 0.
fn change_books(
	books: &mut Books,
	(what, at, place, amount, target): (u8, usize, usize, i64, usize),
	n: usize,
) -> bool {
	let names = ["a", "b"];
	let (name, other) = (names[at], names[1 - at]);
	let held = books.balance(name);
	let filed = ["dining", "books", GIFT, "fun", "fuel"][place];
	let row = format!("row-{n}");
	let of_card: Vec<_> = books
		.data()
		.transactions
		.values()
		.filter(|row| !row.tombstone && row.account == books.acct(name))
		.filter(|row| !row.starting_balance)
		.cloned()
		.collect();
	let picked = (!of_card.is_empty()).then(|| of_card[target % of_card.len()].clone());
	match (what, picked) {
		(0, _) => {
			let more = books.load(amount, TODAY, income("presents"));
			books.run(WalletCommand::AddMoney {
				card: card(name),
				row: txn(&row),
				load: more,
			});
		}
		(1, _) => {
			let place = Some(Envelope::Category(cat("dining")));
			load(books, name, &row, TODAY, amount, place);
		}
		(2..=4, _) if held >= amount => books.enter(name, &row, TODAY, -amount, Some(filed)),
		(5, _) if held >= amount => books.move_money(&row, name, other, TODAY, amount),
		(6 | 7, _) => change_envelope(books, name, existing(HELD_IN[place % 3])),
		(8 | 9, Some(row)) => {
			let far = row.transfer.as_ref().is_some_and(|leg| {
				let leg = &books.data().transactions[leg];
				leg.account == books.acct(other) && books.balance(other) < leg.amount.minor()
			});
			if held < row.amount.minor() || far {
				return false;
			}
			books.delete(row.id.as_str());
		}
		(10, Some(row)) if row.category.is_some() && row.amount.minor() < 0 => {
			let less = row.amount.minor() / 2;
			books.edit(row.id.as_str(), |draft| {
				draft.amount = cents(less.min(-1));
				draft.category = Some(cat(filed));
			});
		}
		(11, Some(row)) if row.category.is_some() && row.amount.minor() < 0 => {
			if books.balance(other) < -row.amount.minor() {
				return false;
			}
			let account = books.acct(other);
			books.edit(row.id.as_str(), |draft| draft.account = account.clone());
		}
		_ => return false,
	}
	true
}

/// One thing a person does next, in the order it happens.
#[derive(Clone, Debug)]
struct Step {
	what: u8,
	card: usize,
	envelope: usize,
	amount: i64,
	picks: u8,
}

const CARDS: [&str; 3] = ["one", "two", "ride"];

fn steps() -> impl Strategy<Value = Vec<Step>> {
	let step = (0u8..11, 0usize..3, 0usize..4, 1i64..6_000, 0u8..4).prop_map(
		|(what, card, envelope, amount, picks)| Step {
			what,
			card,
			envelope,
			amount,
			picks,
		},
	);
	prop::collection::vec(step, 1..20)
}

struct History {
	books: Books,
	/// Every account a card has had.
	accounts: Vec<AccountId>,
	/// What the envelopes were given by hand.
	by_hand: [(&'static str, i64); 2],
	/// Money that came in from outside the budget.
	came_in: i64,
}

impl History {
	fn new() -> Self {
		let mut books = household(TODAY);
		books.budget(MARCH, "transit", 1_000);
		books.gift("one", 5_000, "2027-03-01");
		books.stored(CardKind::Gift, "two", 0, "2027-03-01", GIFT);
		books.stored(CardKind::Transit, "ride", 2_000, "2027-03-01", "transit");
		let accounts = CARDS.map(|name| books.acct(name)).to_vec();
		History {
			books,
			accounts,
			by_hand: [(GIFT, 0), ("transit", 1_000)],
			came_in: 100_000 + 7_000,
		}
	}

	fn tracked(&self, name: &str) -> bool {
		self.books.data().cards[&CardId::new(name)]
			.account
			.is_some()
	}

	fn held(&self, name: &str) -> i64 {
		if self.tracked(name) {
			self.books.balance(name)
		} else {
			0
		}
	}

	/// What the cards in `envelope` hold.
	fn on_cards(&self, envelope: &str) -> i64 {
		CARDS
			.iter()
			.filter(|name| {
				self.books.data().cards[&CardId::new(**name)].envelope == Some(cat(envelope))
			})
			.map(|name| self.held(name).max(0))
			.sum()
	}

	/// What the cards' own rows and the moves made for them left in
	/// `envelope`.
	fn set_aside(&self, envelope: &str, by_hand: i64) -> i64 {
		let data: &BudgetData = self.books.data();
		let budgeted: i64 = data
			.budget_cells
			.iter()
			.filter(|((_, id), _)| *id == cat(envelope))
			.map(|(_, cell)| cell.budgeted.minor())
			.sum();
		let filed: i64 = data
			.transactions
			.values()
			.filter(|row| !row.tombstone && self.accounts.contains(&row.account))
			.filter(|row| row.category == Some(cat(envelope)))
			.map(|row| row.amount.minor())
			.sum();
		budgeted - by_hand + filed
	}

	fn short(&self, envelope: &str) -> i64 {
		(self.on_cards(envelope) - self.books.available(MARCH, envelope)).max(0)
	}

	/// Does one step. `None` when it was refused, else whether it was a load
	/// that nobody picked a source for.
	fn act(&mut self, step: &Step, n: usize) -> Option<bool> {
		let name = CARDS[step.card];
		let envelope = ["dining", "books", "fun", "groceries"][step.envelope];
		let row = format!("act-{n}");
		let tracked = self.tracked(name);
		match step.what {
			0..=2 if tracked => {
				let picked = match step.picks {
					0 => Some(Envelope::Category(cat(envelope))),
					1 => Some(Envelope::ToBudget),
					_ => None,
				};
				let nobody = picked.is_none();
				let load = self.books.load(step.amount, TODAY, from_chk(picked));
				self.add(name, &row, load)?;
				Some(nobody)
			}
			3 if tracked => {
				let load = self.books.load(step.amount, TODAY, income("presents"));
				self.add(name, &row, load)?;
				self.came_in += step.amount;
				Some(false)
			}
			4 | 5 if tracked => {
				self.books
					.enter(name, &row, TODAY, -step.amount, Some(envelope));
				Some(false)
			}
			6 if tracked => {
				self.books
					.enter(name, &row, TODAY, step.amount, Some(envelope));
				Some(false)
			}
			7 if tracked && self.held(name) >= 0 => {
				self.books.says(name, &row, step.amount);
				Some(false)
			}
			8 if tracked && self.held(CARDS[(step.card + 1) % 3]) >= 0 => {
				let to = CARDS[(step.card + 1) % 3];
				if !self.tracked(to) {
					return None;
				}
				self.books.move_money(&row, name, to, TODAY, step.amount);
				Some(false)
			}
			9 if self.tracked("ride") => {
				if self.held("ride") < 0 {
					return None;
				}
				let seen = cents(self.held("ride"));
				self.books
					.try_run(WalletCommand::StopTracking {
						card: card("ride"),
						row: txn(&row),
						seen,
						category: None,
					})
					.ok()?;
				Some(false)
			}
			9 => {
				self.books.run(WalletCommand::StartTracking {
					card: card("ride"),
					says: cents(step.amount),
					envelope: existing("transit"),
					follows_purchases: true,
					category: None,
				});
				self.accounts.push(self.books.acct("ride"));
				Some(false)
			}
			10 if !self.tracked("ride") => {
				// Budgeted first, so the envelope isn't overspent by a row that
				// isn't on a card.
				let budgeted = self.books.budgeted(MARCH, "transit") + step.amount;
				self.books.budget(MARCH, "transit", budgeted);
				self.by_hand[1].1 += step.amount;
				self.books.run(WalletCommand::Reload {
					card: card("ride"),
					reload: CountedReload {
						id: txn(&row),
						amount: cents(step.amount),
						date: day(TODAY),
						paid_from: AccountId::new(CHK),
						category: None,
						payee: None,
						notes: None,
					},
				});
				Some(false)
			}
			_ => None,
		}
	}

	fn add(&mut self, name: &str, row: &str, load: veritas_session::wallet::Load) -> Option<()> {
		self.books
			.try_run(WalletCommand::AddMoney {
				card: card(name),
				row: txn(row),
				load,
			})
			.ok()
	}
}

proptest! {
	#![proptest_config(ProptestConfig {
		cases: 24,
		max_shrink_iters: 200,
		..ProptestConfig::default()
	})]

	#[test]
	fn each_envelope_holds_what_its_cards_do_through_every_change(changes in changes()) {
		let mut books = household(TODAY);
		books.gift("a", 5_000, "2027-03-01");
		books.gift("b", 1_000, "2027-03-01");
		for (n, change) in changes.iter().enumerate() {
			if !change_books(&mut books, *change, n) {
				continue;
			}
			for envelope in HELD_IN {
				let on_cards: i64 = ["a", "b"]
					.iter()
					.filter(|name| {
						books.data().cards[&card(name)].envelope == Some(cat(envelope))
					})
					.map(|name| books.balance(name))
					.sum();
				prop_assert_eq!(
					books.available(MARCH, envelope),
					on_cards,
					"{} after {:?}",
					envelope,
					change
				);
			}
		}
	}

	#[test]
	fn cards_never_have_more_set_aside_than_they_hold(steps in steps()) {
		let mut history = History::new();
		for (n, step) in steps.iter().enumerate() {
			let short = history.by_hand.map(|(envelope, _)| history.short(envelope));
			let Some(nobody_picked) = history.act(step, n) else {
				continue;
			};
			for (at, (envelope, by_hand)) in history.by_hand.into_iter().enumerate() {
				let set_aside = history.set_aside(envelope, by_hand);
				let on_cards = history.on_cards(envelope);
				prop_assert!(
					set_aside <= on_cards,
					"{envelope} has {set_aside} for cards that hold {on_cards}, after {step:?}"
				);
				if nobody_picked {
					prop_assert!(
						history.short(envelope) <= short[at],
						"{step:?} left {envelope} shorter than it was"
					);
				}
			}
			let kept: i64 = [CHK, "one", "two"]
				.iter()
				.map(|name| history.books.balance(name))
				.sum::<i64>()
				+ history.held("ride");
			prop_assert_eq!(
				history.books.month(MARCH).1,
				history.came_in - kept,
				"spending is the money that left, after {:?}",
				step
			);
		}
	}
}
