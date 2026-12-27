//! WAL-10's transit cards, TR-X1 to TR-X6, and TR-3.5's switch both ways.

use veritas_domain::{AccountId, CardKind};
use veritas_engine::Envelope;
use veritas_session::make_transfer;
use veritas_session::transactions::Line;
use veritas_session::wallet::{
	CardEnvelope, CountedReload, LoadSource, NewCard, NewCardBody, WalletCommand,
};

use crate::books::*;
use crate::gift_examples::{change_envelope, existing, income};

const APRIL: &str = "2027-04";
const TODAY: &str = "2027-04-30";

fn counted(books: &mut Books, id: &str) {
	books.run(WalletCommand::AddCard(NewCard {
		id: card(id),
		name: format!("{id} card"),
		look: look(),
		expiry: None,
		body: NewCardBody::Counted {
			envelope: existing("transit"),
		},
	}));
}

fn reload(id: &str, amount: i64) -> CountedReload {
	CountedReload {
		id: txn(id),
		amount: cents(amount),
		date: day("2027-04-05"),
		paid_from: AccountId::new(CHK),
		category: None,
		payee: None,
		notes: None,
	}
}

fn start_tracking(
	id: &str,
	says: i64,
	envelope: CardEnvelope,
	category: Option<&str>,
) -> WalletCommand {
	WalletCommand::StartTracking {
		card: card(id),
		says: cents(says),
		envelope,
		follows_purchases: true,
		category: category.map(cat),
	}
}

#[test]
fn tr_x1_and_x2_counted_when_loaded() {
	let mut books = household("2027-05-31");
	counted(&mut books, "t");
	let accounts = books.data().accounts.len();
	books.run(WalletCommand::Reload {
		card: card("t"),
		reload: reload("load", 2_000),
	});
	assert_eq!(books.month(APRIL), (0, 2_000, -2_000));
	assert_eq!(books.data().accounts.len(), accounts);
	assert_eq!(books.face("t").account, None);
	assert_eq!(books.page().on_transit_cards, None, "no figure, not 0");
	books.enter(CHK, "refund", "2027-05-10", 500, Some("transit"));
	assert_eq!(books.month("2027-05"), (0, -500, 500));
	assert_eq!(books.moved(), [""; 0]);
}

#[test]
fn tr_x3_a_tracked_card_with_no_rides_entered_but_one() {
	let mut books = household(TODAY);
	books.budget(APRIL, "transit", 2_000);
	let before = books.net_worth(TODAY);
	books.stored(CardKind::Transit, "t", 300, "2027-04-01", "transit");
	assert_eq!(books.available(APRIL, "transit"), 2_300);
	let load = books.load(
		2_000,
		"2027-04-02",
		LoadSource::Bought {
			paid_from: AccountId::new(CHK),
			fee: None,
			budget_from: Some(Envelope::Category(cat("transit"))),
		},
	);
	books.run(WalletCommand::AddMoney {
		card: card("t"),
		row: txn("load"),
		load,
	});
	assert_eq!(books.available(APRIL, "transit"), 2_300, "no budget moves");
	books.enter("t", "ride", "2027-04-03", -275, Some("transit"));
	books.says("t", "update", 650);
	assert_eq!(books.row("update").amount, cents(-1_375));
	assert_eq!(books.month(APRIL).1, 1_650);
	assert_eq!(books.balance("t"), 650);
	assert_eq!(books.available(APRIL, "transit"), 650);
	assert_eq!(books.balance(CHK), 98_000);
	assert_eq!(books.net_worth(TODAY) - before, -1_650 + 300);
}

#[test]
fn tr_x4_a_commuter_deduction_counted_when_loaded() {
	let mut books = household(TODAY);
	books.split(
		CHK,
		"pay",
		"2027-04-15",
		vec![
			line(100_000, Some("pay")),
			line(-20_000, Some("taxes")),
			line(-5_000, Some("transit")),
		],
	);
	assert_eq!(books.row("pay").amount, cents(75_000));
	assert_eq!(books.month(APRIL), (100_000, 25_000, 75_000));
}

#[test]
fn tr_x5_the_same_deduction_tracked() {
	let mut books = household(TODAY);
	books.stored(CardKind::Transit, "t", 0, "2027-04-01", "transit");
	let mut to_card = line(-5_000, None);
	to_card.payee = Some(books.to("t"));
	books.split(
		CHK,
		"pay",
		"2027-04-15",
		vec![
			line(100_000, Some("pay")),
			line(-20_000, Some("taxes")),
			to_card,
		],
	);
	assert_eq!(books.month(APRIL), (100_000, 20_000, 80_000));
	assert_eq!(books.balance("t"), 5_000);
	assert_eq!(books.moved(), ["to-budget > transit 5000"]);
	assert_eq!(books.available(APRIL, "transit"), 5_000);
}

#[test]
fn tr_x6_a_benefit_card() {
	let mut books = household(TODAY);
	let load = books.load(30_000, "2027-04-01", income("presents"));
	books.loaded(CardKind::Transit, "b", load, existing("groceries"), true);
	books.enter("b", "food", "2027-04-02", -12_000, Some("groceries"));
	assert_eq!(books.balance("b"), 18_000);
	assert_eq!(books.budgeted(APRIL, "groceries"), 30_000);
	assert_eq!(books.available(APRIL, "groceries"), 59_405 + 18_000);
}

/// TR-3.5: what was counted when it was loaded is counted once in all.
#[test]
fn switching_to_tracking_counts_the_money_once() {
	let mut books = household(TODAY);
	counted(&mut books, "t");
	books.run(WalletCommand::Reload {
		card: card("t"),
		reload: reload("load", 2_000),
	});
	let past = books.row("load").clone();
	let worth = books.net_worth(TODAY);
	let before = books.data().clone();
	books.run(start_tracking("t", 1_200, existing("transit"), None));
	assert_eq!(books.balance("t"), 1_200);
	assert_eq!(books.month(APRIL), (0, 800, -800));
	assert_eq!(books.net_worth(TODAY) - worth, 1_200);
	assert_eq!(books.budgeted(APRIL, "transit"), 0, "no budget moves");
	assert_eq!(books.available(APRIL, "transit"), -800);
	let data = books.data();
	let row = data
		.transactions
		.values()
		.find(|row| row.account == books.acct("t"))
		.unwrap();
	assert_eq!((row.amount, row.date), (cents(1_200), day(TODAY)));
	assert_eq!(row.category, Some(cat("transit")));
	assert_eq!(row.notes.as_deref(), Some("Card balance updated"));
	assert!(row.cleared && !row.starting_balance);
	assert_eq!(books.face("t").name, "t card");
	assert_eq!(*books.row("load"), past);
	books.check_undo(&before);

	books.enter("t", "rides", TODAY, -1_200, Some("transit"));
	assert_eq!(books.month(APRIL), (0, 2_000, -2_000));
	assert_eq!(books.net_worth(TODAY), worth);
}

#[test]
fn switching_to_tracking_and_back_changes_nothing_in_all() {
	let mut books = household(TODAY);
	counted(&mut books, "t");
	books.run(WalletCommand::Reload {
		card: card("t"),
		reload: reload("load", 2_000),
	});
	let (spent, worth) = (books.month(APRIL), books.net_worth(TODAY));
	books.run(start_tracking("t", 1_200, existing("transit"), None));
	books.run(WalletCommand::StopTracking {
		card: card("t"),
		row: txn("rest"),
		seen: cents(1_200),
		category: None,
	});
	assert_eq!(books.month(APRIL), spent);
	assert_eq!(books.net_worth(TODAY), worth);
	assert_eq!(books.available(APRIL, "transit"), -2_000);
}

#[test]
fn switching_to_tracking_with_no_envelope_asks_for_one() {
	let mut books = household(TODAY);
	counted(&mut books, "t");
	let before = books.data().clone();
	let without = |says, category| start_tracking("t", says, CardEnvelope::None, category);
	assert!(books.try_run(without(1_200, None)).is_err());
	assert!(books.try_run(without(-1, Some("transit"))).is_err());
	same(books.data(), &before, "refused");
	books.run(without(1_200, Some("transit")));
	assert_eq!(books.month(APRIL), (0, -1_200, 1_200));
	assert_eq!(books.available(APRIL, "transit"), 1_200);
	assert_eq!(books.moved(), [""; 0]);

	books.session.undo().unwrap();
	books.run(without(0, None));
	assert_eq!(books.month(APRIL), (0, 0, 0), "an empty card needs none");
}

#[test]
fn switching_to_counting_spends_what_was_left_and_keeps_the_card() {
	let mut books = household(TODAY);
	books.stored(CardKind::Transit, "t", 1_200, "2027-04-01", "transit");
	books.enter("t", "coffee", "2027-04-02", -200, Some("dining"));
	let account = books.acct("t");
	let before = books.data().clone();
	books.run(WalletCommand::StopTracking {
		card: card("t"),
		row: txn("rest"),
		seen: cents(1_000),
		category: None,
	});
	assert_eq!(books.month(APRIL).1, 1_200);
	assert!(books.data().accounts[&account].closed);
	let face = books.face("t");
	assert_eq!((face.account, face.put_away), (None, None));
	assert_eq!(face.name, "t card");
	assert_eq!(books.available(APRIL, "transit"), 0);
	books.check_undo(&before);

	// TR-3.5: a recorded row on the old account still follows GC-2.6.
	assert_eq!(books.budgeted(APRIL, "dining"), 200);
	books.delete("coffee");
	assert_eq!(books.budgeted(APRIL, "dining"), 0);
}

#[test]
fn switching_to_counting_works_when_the_later_rows_come_to_nothing() {
	let mut books = household(TODAY);
	books.stored(CardKind::Transit, "t", 1_000, "2027-04-01", "transit");
	books.enter("t", "later", "2027-05-10", -300, Some("transit"));
	books.enter("t", "refund", "2027-05-11", 300, Some("transit"));
	books.run(WalletCommand::StopTracking {
		card: card("t"),
		row: txn("rest"),
		seen: cents(1_000),
		category: None,
	});
	assert_eq!(books.row("rest").amount, cents(-1_000));
	assert_eq!(books.face("t").account, None);
}

#[test]
fn a_recorded_ride_can_be_split_after_its_card_stopped_being_tracked() {
	let mut books = household(TODAY);
	books.stored(CardKind::Transit, "t", 1_000, "2027-04-01", "transit");
	books.enter("t", "trip", "2027-04-02", -600, Some("dining"));
	books.run(WalletCommand::StopTracking {
		card: card("t"),
		row: txn("rest"),
		seen: cents(400),
		category: None,
	});
	books.edit("trip", |row| {
		row.category = None;
		row.splits = vec![line(-200, Some("dining")), line(-400, Some("fun"))];
	});
	assert_eq!(books.budgeted(APRIL, "dining"), 200);
	assert_eq!(books.budgeted(APRIL, "fun"), 400);
	assert_eq!(books.available(APRIL, "transit"), 0);
}

#[test]
fn a_transfer_from_a_card_no_longer_tracked_is_split_and_joined_as_one_move() {
	let mut books = household(TODAY);
	books.stored(CardKind::Transit, "t", 1_000, "2027-04-01", "transit");
	books.stored(CardKind::Gift, "g", 0, "2027-04-01", GIFT);
	books.move_money("over", "t", "g", "2027-04-02", 600);
	books.run(WalletCommand::StopTracking {
		card: card("t"),
		row: txn("rest"),
		seen: cents(400),
		category: None,
	});
	let to_budget = books.to_budget(APRIL);
	let to_card = books.to("g");
	books.edit("over", |row| {
		row.payee = None;
		row.splits = vec![
			Line {
				payee: Some(to_card.clone()),
				..line(-400, None)
			},
			line(-200, Some("dining")),
		];
	});
	assert_eq!(books.available(APRIL, GIFT), 400);
	assert_eq!(
		books.available(APRIL, "transit"),
		200,
		"the meal is a new line, and no card is tracked to follow it"
	);
	assert_eq!(books.budgeted(APRIL, "dining"), 0);
	assert_eq!(books.to_budget(APRIL), to_budget);
	assert_eq!(books.data().card_moves.len(), 3, "one for the transfer");

	books.edit("over", |row| {
		row.splits.clear();
		row.payee = Some(to_card.clone());
	});
	assert_eq!(books.available(APRIL, GIFT), 600);
	assert_eq!(books.available(APRIL, "transit"), 0);
	assert_eq!(books.to_budget(APRIL), to_budget);
}

/// Both rows of the transfer are new here, and take over different records.
#[test]
fn a_split_joined_into_one_transfer_from_a_card_no_longer_tracked_moves_it_once() {
	let mut books = household(TODAY);
	books.stored(CardKind::Transit, "t", 1_000, "2027-04-01", "transit");
	books.stored(CardKind::Gift, "g", 0, "2027-04-01", GIFT);
	let from_card = books.to("t");
	books.split(
		"g",
		"both",
		"2027-04-02",
		vec![
			line(100, Some("presents")),
			Line {
				payee: Some(from_card.clone()),
				..line(400, None)
			},
		],
	);
	books.run(WalletCommand::StopTracking {
		card: card("t"),
		row: txn("rest"),
		seen: cents(600),
		category: None,
	});
	let records = books.data().card_moves.len();
	books.edit("both", |row| {
		row.splits.clear();
		row.payee = Some(from_card.clone());
	});
	assert_eq!(
		books.available(APRIL, GIFT),
		400,
		"all the card had to give"
	);
	assert_eq!(books.data().card_moves.len(), records - 1);
	assert_eq!(books.recorded("both"), None, "the sender has the record");
}

/// Two rows that each moved budget become one transfer, which moves it once
/// whichever row's id comes first and with the envelope each record names.
#[test]
fn two_recorded_rows_linked_as_one_transfer_move_their_budget_once() {
	for (out, back) in [("1-out", "2-in"), ("2-out", "1-in")] {
		for tracked in [true, false] {
			let mut books = household(TODAY);
			books.stored(CardKind::Transit, "t", 1_000, "2027-04-01", "transit");
			books.stored(CardKind::Gift, "g", 0, "2027-04-01", GIFT);
			books.enter("t", out, "2027-04-02", -600, Some("dining"));
			let to_budget = books.to_budget(APRIL);
			books.enter("g", back, "2027-04-02", 600, Some("presents"));
			if tracked {
				change_envelope(&mut books, "g", existing("fun"));
				change_envelope(&mut books, "t", existing("books"));
			} else {
				books.run(WalletCommand::StopTracking {
					card: card("t"),
					row: txn("rest"),
					seen: cents(400),
					category: None,
				});
			}
			let moved_by_hand = books.budgeted(APRIL, GIFT) - 600;
			let transit = books.budgeted(APRIL, "transit");
			books.write(|data| {
				make_transfer::make_transfer(data, &[txn(out), txn(back)], None, day(TODAY))
			});
			assert_eq!(books.budgeted(APRIL, "dining"), 0);
			assert_eq!(books.to_budget(APRIL), to_budget);
			let pair: Vec<_> = [out, back].map(|id| books.recorded(id)).to_vec();
			assert_eq!(pair, [Some(-600), None], "one record, on the sender");
			let record = &books.data().card_moves[&txn(out)];
			assert_eq!(
				(record.envelope.clone(), record.other.clone()),
				(cat("transit"), Some(cat(GIFT))),
				"what each was recorded with"
			);
			assert_eq!(books.budgeted(APRIL, GIFT), moved_by_hand + 600);
			assert_eq!(books.budgeted(APRIL, "transit"), transit);
		}
	}
}

#[test]
fn switching_to_counting_in_another_envelope_moves_its_budget_there() {
	let mut books = household(TODAY);
	books.stored(CardKind::Transit, "t", 1_000, "2027-04-01", "transit");
	books.run(WalletCommand::StopTracking {
		card: card("t"),
		row: txn("rest"),
		seen: cents(1_000),
		category: Some(cat("fun")),
	});
	assert_eq!(books.moved(), ["transit > fun 1000"]);
	assert_eq!(books.available(APRIL, "fun"), 0);
}

#[test]
fn a_transit_card_at_zero_is_never_offered_to_be_put_away() {
	let mut books = household(TODAY);
	books.stored(CardKind::Transit, "t", 1_000, "2027-04-01", "transit");
	books.says("t", "spent", 0);
	assert!(!books.face("t").offer_put_away);
	books.put_away("t");
	assert!(books.face("t").put_away.is_some(), "but the person can");
}

#[test]
fn a_counted_card_needs_an_envelope_to_file_a_reload() {
	let mut books = household(TODAY);
	books.run(WalletCommand::AddCard(NewCard {
		id: card("t"),
		name: "Bay card".to_owned(),
		look: look(),
		expiry: None,
		body: NewCardBody::Counted {
			envelope: CardEnvelope::None,
		},
	}));
	let command = WalletCommand::Reload {
		card: card("t"),
		reload: reload("load", 2_000),
	};
	assert!(books.try_run(command).is_err());
}
