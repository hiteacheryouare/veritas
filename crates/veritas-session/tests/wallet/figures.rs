//! WAL-2 and WAL-10's Wallet figures: each card's own, and the three totals.

use veritas_domain::{
	AccountId, AccountLabel, BudgetData, CardExpiry, CardId, CardKind, CardRow, CoreError,
	NewAccountKind, Row,
};
use veritas_session::account_type::set_account_label;
use veritas_session::accounts;
use veritas_session::wallet::{
	CardEdit, CardEnvelope, ExpiryState, NewCard, NewCardBody, Printed, WalletCommand,
	can_have_face, card_picture, last_paid_from,
};

use crate::books::*;
use crate::gift_examples::existing;

const TODAY: &str = "2027-04-30";

pub fn face(id: &str, kind: CardKind, account: &str) -> NewCard {
	NewCard {
		id: card(id),
		name: format!("{id} card"),
		look: look(),
		expiry: None,
		body: NewCardBody::Face {
			kind,
			account: AccountId::new(account),
			printed: Printed::default(),
		},
	}
}

fn wallet() -> Books {
	let mut books = household(TODAY);
	books.enter(CHK, "spend", "2027-03-01", -11_755, Some("food"));
	books.account(VISA, NewAccountKind::CreditCard);
	books.enter(VISA, "owed", "2027-03-01", -7_500, Some("fuel"));
	books.account("overpaid", NewAccountKind::CreditCard);
	books.enter("overpaid", "credit", "2027-03-01", 2_000, Some("fuel"));
	books.gift("one", 7_200, "2027-03-01");
	books.gift("empty", 500, "2027-03-01");
	books.says("empty", "gone", 0);
	books.put_away("empty");
	books.gift("short", 1_000, "2027-03-01");
	books.enter("short", "over", "2027-03-02", -1_200, Some("dining"));
	books.stored(CardKind::Transit, "t", 650, "2027-03-01", "transit");
	books.run(WalletCommand::AddCard(NewCard {
		id: card("counted"),
		name: "Bay card".to_owned(),
		look: look(),
		expiry: None,
		body: NewCardBody::Counted {
			envelope: existing("transit"),
		},
	}));
	books
}

fn add_faces(books: &mut Books) {
	for (id, kind, account) in [
		("ours", CardKind::Debit, CHK),
		("theirs", CardKind::Debit, CHK),
		("second", CardKind::Credit, VISA),
	] {
		books.run(WalletCommand::AddCard(face(id, kind, account)));
	}
}

#[test]
fn the_figures_count_each_account_once() {
	let mut books = wallet();
	let before = books.data().clone();
	let net_worth = books.net_worth(TODAY);
	add_faces(&mut books);
	// WAL-11.4: a face writes no row and no budget cell.
	assert_eq!(books.data().transactions, before.transactions);
	assert_eq!(books.data().budget_cells, before.budget_cells);
	assert_eq!(books.net_worth(TODAY), net_worth);
	assert_eq!(net_worth, 90_395);

	let page = books.page();
	assert_eq!(page.left_on_gift_cards, Some(cents(7_200)));
	assert_eq!(page.on_transit_cards, Some(cents(650)));
	assert_eq!(page.owed_on_credit_cards, Some(cents(7_500)));
	for id in ["ours", "theirs"] {
		let account = books.face(id).account.unwrap();
		assert_eq!(account.balance, cents(88_245));
		assert!(account.shared);
	}
	let visa: Vec<_> = page
		.cards
		.iter()
		.filter_map(|card| card.account.as_ref())
		.filter(|account| account.id == AccountId::new(VISA))
		.collect();
	assert_eq!(visa.len(), 2, "the one it had, and the one added");
	assert!(
		visa.iter()
			.all(|account| account.shared && account.balance == cents(-7_500))
	);
	assert_eq!(books.face("counted").account, None);
}

#[test]
fn a_figure_with_no_card_behind_it_is_not_shown() {
	let books = household(TODAY);
	let page = books.page();
	assert_eq!(page.left_on_gift_cards, None);
	assert_eq!(page.on_transit_cards, None);
	assert_eq!(page.owed_on_credit_cards, None);
}

#[test]
fn a_credit_card_account_has_a_card_without_anyone_adding_one() {
	let mut books = household(TODAY);
	books.account(VISA, NewAccountKind::CreditCard);
	let id = CardId::new("face-visa");
	assert!(books.data().cards.is_empty(), "nothing is written for it");
	let view = books.page().cards.remove(0);
	assert_eq!(view.id, id);
	assert_eq!(view.name, VISA);
	assert!(!view.can_remove);
	assert!(
		books
			.try_run(WalletCommand::RemoveCard { card: id.clone() })
			.is_err()
	);

	let named = |name: &str| WalletCommand::EditCard {
		card: id.clone(),
		edit: CardEdit {
			name: name.to_owned(),
			look: look(),
			expiry: None,
			printed: Printed {
				last_four: Some("0042".to_owned()),
				name_on_card: Some("SAM PIKE".to_owned()),
			},
			envelope: CardEnvelope::None,
			follows_purchases: true,
		},
	};
	books.run(named("Blue card"));
	assert_eq!(
		books.page().cards.len(),
		1,
		"still one, and now it's stored"
	);
	assert_eq!(
		books.page().cards[0].printed.last_four.as_deref(),
		Some("0042")
	);
	assert!(
		books
			.try_run(WalletCommand::RemoveCard { card: id })
			.is_err()
	);

	// Another type takes it off the page and keeps what was typed.
	books.write(|data| {
		veritas_session::account_type::set_account_label(
			data,
			&AccountId::new(VISA),
			AccountLabel::LineOfCredit,
		)
	});
	assert_eq!(books.page().cards.len(), 1);
}

#[test]
fn an_account_deleted_as_empty_takes_its_faces_with_it() {
	let mut books = household(TODAY);
	books.account("new", NewAccountKind::Checking);
	books.run(WalletCommand::AddCard(face("d", CardKind::Debit, "new")));
	let before = books.data().clone();
	books.write(|data| {
		let id = AccountId::new("new");
		veritas_session::accounts::close_account(data, &id, None, None, day(TODAY), 0.0)
	});
	assert!(books.data().accounts[&AccountId::new("new")].tombstone);
	assert!(books.data().cards.is_empty());
	books.check_undo(&before);
}

#[test]
fn a_closed_account_takes_its_faces_out() {
	let mut books = household(TODAY);
	books.account("old", NewAccountKind::Checking);
	books.enter("old", "in", "2027-03-01", 100, Some("pay"));
	books.enter("old", "out", "2027-03-01", -100, Some("food"));
	books.run(WalletCommand::AddCard(face("d", CardKind::Debit, "old")));
	assert_eq!(books.page().cards.len(), 1);
	books.write(|data| {
		veritas_session::accounts::close_account(
			data,
			&AccountId::new("old"),
			None,
			None,
			day(TODAY),
			0.0,
		)
	});
	assert!(books.page().cards.is_empty());
}

#[test]
fn a_debit_card_keeps_an_overdrawn_account_in_cash() {
	let mut books = household(TODAY);
	books.account("bank", NewAccountKind::Checking);
	books.write(|data| {
		let mut meta = data.account_meta[&AccountId::new("bank")].clone();
		meta.kind = None;
		Ok(vec![veritas_domain::Row::AccountMeta(
			veritas_domain::AccountMetaRow {
				account: AccountId::new("bank"),
				meta,
			},
		)])
	});
	books.enter("bank", "over", "2027-03-01", -500, Some("food"));
	let liability = |books: &Books| {
		veritas_reports::placement(books.data(), &AccountId::new("bank"), cents(-500)).liability
	};
	assert!(liability(&books));
	books.run(WalletCommand::AddCard(face("d", CardKind::Debit, "bank")));
	assert!(!liability(&books));
}

fn expiring(books: &mut Books, expiry: CardExpiry) -> ExpiryState {
	books.run(WalletCommand::EditCard {
		card: card("g"),
		edit: CardEdit {
			name: "g card".to_owned(),
			look: look(),
			expiry: Some(expiry),
			printed: Printed::default(),
			envelope: existing(GIFT),
			follows_purchases: true,
		},
	});
	books.face("g").expiry_state
}

#[test]
fn expiry_says_soon_from_the_month_before_and_changes_no_figure() {
	let mut books = household(TODAY);
	books.gift("g", 1_000, "2027-03-01");
	let month = |text| CardExpiry::Month(ym(text));
	let on = |text| CardExpiry::Day(day(text));
	assert_eq!(expiring(&mut books, month("2027-06")), ExpiryState::None);
	assert_eq!(expiring(&mut books, month("2027-05")), ExpiryState::Soon);
	assert_eq!(
		expiring(&mut books, month("2027-04")),
		ExpiryState::Soon,
		"its last day"
	);
	assert_eq!(expiring(&mut books, on("2027-04-29")), ExpiryState::Passed);
	assert_eq!(expiring(&mut books, month("2027-03")), ExpiryState::Passed);
	assert_eq!(books.page().left_on_gift_cards, Some(cents(1_000)));
	assert!(books.face("g").put_away.is_none());
}

#[test]
fn cards_keep_the_order_a_person_gives_them_within_a_kind() {
	let mut books = household(TODAY);
	books.account(VISA, NewAccountKind::CreditCard);
	books.account("amex", NewAccountKind::CreditCard);
	for id in ["one", "two", "three"] {
		books.gift(id, 100, "2027-03-01");
	}
	let gifts = |books: &Books| -> Vec<String> {
		books
			.page()
			.cards
			.iter()
			.filter(|card| card.kind == CardKind::Gift)
			.map(|card| card.id.to_string())
			.collect()
	};
	assert_eq!(gifts(&books), ["one", "two", "three"]);
	let before = books.data().clone();
	books.run(WalletCommand::MoveCard {
		card: card("three"),
		before: Some(card("one")),
	});
	assert_eq!(gifts(&books), ["three", "one", "two"]);
	books.check_undo(&before);
	books.run(WalletCommand::MoveCard {
		card: card("three"),
		before: None,
	});
	assert_eq!(gifts(&books), ["one", "two", "three"]);

	// Faces nobody added yet can be ordered too, and stay where they're put.
	let credit = |books: &Books| -> Vec<String> {
		books
			.page()
			.cards
			.iter()
			.filter(|card| card.kind == CardKind::Credit)
			.map(|card| card.name.clone())
			.collect()
	};
	assert_eq!(credit(&books), [VISA, "amex"]);
	books.run(WalletCommand::MoveCard {
		card: card("face-amex"),
		before: Some(card("face-visa")),
	});
	assert_eq!(credit(&books), ["amex", VISA]);
	let across_kinds = WalletCommand::MoveCard {
		card: card("one"),
		before: Some(card("face-visa")),
	};
	assert!(books.try_run(across_kinds).is_err());
}

#[test]
fn a_picture_is_cleaned_and_read_on_its_own() {
	let mut books = household(TODAY);
	books.gift("g", 100, "2027-03-01");
	// A 1 x 1 JPEG header with a comment segment saying where it was taken.
	let mut picture = vec![
		0xFF, 0xD8, 0xFF, 0xFE, 0x00, 0x07, b'P', b'a', b'r', b'i', b's',
	];
	picture.extend([
		0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x00, 0x01, 0x00, 0x01, 0x01, 0x01, 0x11, 0x00,
	]);
	picture.extend([
		0xFF, 0xDA, 0x00, 0x08, 0x01, 0x01, 0x00, 0x00, 0x3F, 0x00, 0x00, 0xFF, 0xD9,
	]);
	let with = |picture: Vec<u8>| WalletCommand::ChangeDesign {
		card: card("g"),
		look: veritas_session::wallet::CardLook {
			picture: Some(picture),
			..look()
		},
	};
	books.run(with(picture));
	assert!(books.face("g").has_picture);
	let stored = card_picture(books.data(), &card("g")).unwrap();
	assert!(!stored.windows(5).any(|bytes| bytes == b"Paris"));
	assert!(books.try_run(with(b"not a picture".to_vec())).is_err());
}

#[test]
fn the_last_paying_account_is_remembered() {
	let mut books = household(TODAY);
	books.account("other", NewAccountKind::Checking);
	books.gift("g", 100, "2027-03-01");
	assert_eq!(last_paid_from(books.data(), &card("g")), None);
	books.move_money("first", CHK, "g", "2027-03-02", 500);
	books.move_money("second", "other", "g", "2027-03-05", 500);
	books.gift("h", 900, "2027-03-01");
	books.move_money("third", "h", "g", "2027-03-06", 500);
	assert_eq!(
		last_paid_from(books.data(), &card("g")),
		Some(AccountId::new("other")),
		"another card isn't how this one is paid for"
	);
	let other = AccountId::new("other");
	let chk = AccountId::new(CHK);
	books.write(|data| accounts::close_account(data, &other, Some(&chk), None, day(TODAY), 0.0));
	assert_eq!(
		last_paid_from(books.data(), &card("g")),
		Some(chk.clone()),
		"a closed account can't pay"
	);
	books.write(|data| accounts::set_off_budget(data, &chk, true, None, day(TODAY)));
	assert_eq!(last_paid_from(books.data(), &card("g")), None);
}

/// WAL-1.3b: the account wins, in the same undo step.
#[test]
fn a_face_goes_when_its_account_becomes_one_it_cant_be_on() {
	type Step = fn(&BudgetData, &AccountId) -> Result<Vec<Row>, CoreError>;
	let off: Step = |data, id| accounts::set_off_budget(data, id, true, None, day(TODAY));
	let savings: Step = |data, id| set_account_label(data, id, AccountLabel::Savings);
	let checking: Step = |data, id| set_account_label(data, id, AccountLabel::Checking);
	let line: Step = |data, id| set_account_label(data, id, AccountLabel::LineOfCredit);
	let card_label: Step = |data, id| set_account_label(data, id, AccountLabel::CreditCard);
	let rename: Step = |data, id| accounts::rename_account(data, id, "Another name");
	let cases = [
		(CardKind::Credit, VISA, off, true),
		(CardKind::Credit, VISA, savings, true),
		(CardKind::Credit, VISA, checking, true),
		(CardKind::Credit, VISA, line, false),
		(CardKind::Credit, VISA, rename, false),
		(CardKind::Debit, CHK, card_label, true),
		(CardKind::Debit, CHK, savings, false),
		(CardKind::Debit, CHK, off, false),
	];
	for (n, (kind, account, step, goes)) in cases.into_iter().enumerate() {
		let mut books = household(TODAY);
		books.account(VISA, NewAccountKind::CreditCard);
		books.enter(VISA, "owed", "2027-03-01", -7_500, Some("fuel"));
		books.gift("gift", 100, "2027-03-01");
		books.run(WalletCommand::AddCard(face("f", kind, account)));
		books.run(WalletCommand::AddCard(face("second", kind, account)));
		let before = books.data().clone();
		let id = AccountId::new(account);
		books.write(|data| step(data, &id));
		let removed = &books.session.card_effects().removed_faces;
		let on_it = |card: &&veritas_domain::Card| goes && card.account.as_ref() == Some(&id);
		let expected: Vec<_> = before
			.cards
			.values()
			.filter(on_it)
			.map(|card| card.id.as_str())
			.collect();
		assert_eq!(expected.is_empty(), !goes);
		let gone: Vec<_> = removed.iter().map(|face| face.card.as_str()).collect();
		assert_eq!(gone, expected, "case {n}");
		assert!(removed.iter().all(|face| face.account == id));
		assert_eq!(
			books.data().cards.len(),
			before.cards.len() - gone.len(),
			"case {n}"
		);
		let owes = kind == CardKind::Debit || !goes;
		assert_eq!(
			books.page().owed_on_credit_cards,
			owes.then(|| cents(7_500)),
			"case {n}"
		);
		books.check_undo(&before);
	}
}

/// WAL-1.3: a value entered on an account leaves its debit card there, and an
/// account that has one can't take a first.
#[test]
fn a_debit_card_stays_when_its_account_gets_a_stated_value() {
	let mut books = household(TODAY);
	books.account("saved", NewAccountKind::Savings);
	let saved = AccountId::new("saved");
	books.write(|data| accounts::set_off_budget(data, &saved, true, None, day(TODAY)));
	books.run(WalletCommand::AddCard(face("f", CardKind::Debit, "saved")));
	books.write(|data| {
		veritas_session::valuations::set_value(
			data,
			&veritas_session::valuations::ValueEntry {
				account: saved.clone(),
				date: day(TODAY),
				value: cents(4_000),
				note: None,
				source: veritas_domain::ValuationSource::Manual,
			},
			day(TODAY),
			0,
		)
	});
	assert!(books.data().cards.contains_key(&card("f")));
	assert_eq!(books.session.card_effects().removed_faces, []);
	books.write(|data| accounts::rename_account(data, &saved, "Another name"));
	assert!(books.data().cards.contains_key(&card("f")));
	assert!(!can_have_face(books.data(), &saved, CardKind::Debit));
}

/// WAL-8: a file may say what a command wouldn't. Its card is kept and isn't
/// counted, and no later change to the account takes it away.
#[test]
fn a_credit_face_that_came_back_off_budget_is_kept_and_not_counted() {
	let mut books = household(TODAY);
	books.account(VISA, NewAccountKind::CreditCard);
	books.enter(VISA, "owed", "2027-03-01", -7_500, Some("fuel"));
	books.run(WalletCommand::AddCard(face("f", CardKind::Credit, VISA)));
	let kept = books.data().cards[&card("f")].clone();
	let visa = AccountId::new(VISA);
	books.write(|data| accounts::set_off_budget(data, &visa, true, None, day(TODAY)));
	books.write(|_| {
		Ok(vec![Row::Card(CardRow {
			id: kept.id.clone(),
			value: Some(kept.clone()),
		})])
	});
	assert!(books.page().cards.is_empty());
	assert_eq!(books.page().owed_on_credit_cards, None);
	books.write(|data| accounts::rename_account(data, &visa, "Another name"));
	assert!(books.data().cards.contains_key(&card("f")));
	assert_eq!(books.session.card_effects().removed_faces, []);
}

/// WAL-2.3: open gift cards and tracked transit cards are in a group of their
/// own, under Credit, and in no other.
#[test]
fn the_sidebar_lists_gift_and_transit_cards_in_one_group() {
	use veritas_session::AccountGroupKind::{Cash, Credit, GiftAndTransit, Investments, Loans};
	let mut books = wallet();
	let groups = books.session.overview().unwrap().groups;
	let kinds: Vec<_> = groups.iter().map(|group| group.kind).collect();
	assert_eq!(kinds, [Cash, Credit, GiftAndTransit, Investments, Loans]);
	let cards = &groups[2];
	assert_eq!(cards.total, cents(7_650));
	let mut listed: Vec<_> = cards
		.accounts
		.iter()
		.map(|account| account.balance.minor())
		.collect();
	listed.sort_unstable();
	assert_eq!(listed, [-200, 650, 7_200], "the put-away card has left");
	assert!(
		cards
			.accounts
			.iter()
			.all(|account| !account.placed_by_balance)
	);
	let total: i64 = groups.iter().map(|group| group.total.minor()).sum();
	assert_eq!(total, books.net_worth(TODAY));

	let listed = |books: &mut Books| -> Vec<i64> {
		let groups = books.session.overview().unwrap().groups;
		groups[2]
			.accounts
			.iter()
			.map(|account| account.balance.minor())
			.collect()
	};
	assert_eq!(listed(&mut books), [7_200, -200, 650]);
	books.run(WalletCommand::MoveCard {
		card: card("short"),
		before: Some(card("one")),
	});
	assert_eq!(
		listed(&mut books),
		[-200, 7_200, 650],
		"in the Wallet's order"
	);

	let none = household(TODAY).session.overview().unwrap().groups;
	assert!(none.iter().all(|group| group.kind != GiftAndTransit));
}

/// The clock is in UTC, where an American evening is already tomorrow.
#[test]
fn a_card_on_new_years_eve_in_america_uses_the_persons_date_until_midnight() {
	let mut books = household("2027-01-01");
	let (eve, new_year) = (day("2026-12-31"), day("2027-01-01"));
	books.session.set_today(eve);
	books.gift("a", 5_000, "2026-12-30");
	books.says("a", "eve", 4_000);
	assert_eq!(books.row("eve").date, eve);
	assert_eq!(
		books.data().card_moves[&txn("eve")].month,
		ym("2026-12"),
		"the envelope moves in the old year"
	);
	assert_eq!(books.balance("a"), 4_000);
	books.says("a", "empty", 0);
	books.put_away("a");
	assert_eq!(books.data().cards[&card("a")].put_away_on, Some(eve));

	books.session.set_today(new_year);
	books.gift("b", 5_000, "2026-12-30");
	books.says("b", "new-year", 4_000);
	assert_eq!(books.row("new-year").date, new_year);
	assert_eq!(
		books.data().card_moves[&txn("new-year")].month,
		ym("2027-01")
	);
}
