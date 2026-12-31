//! WAL-11.5, a repeated press, and WAL-11.6. A refusal writes nothing.

use veritas_domain::{
	Account, AccountId, AccountLabel, AccountMeta, AccountMetaRow, BudgetData, CardKind, CoreError,
	LoanTerms, Money, NewAccountKind, Row,
};
use veritas_rules::RuleBook;
use veritas_session::accounts;
use veritas_session::wallet::{
	CardEdit, CardEnvelope, Load, LoadSource, NewCard, NewCardBody, Printed, WalletCommand,
	can_have_face,
};

use veritas_session::UndoName;

use crate::books::*;
use crate::figures::face;
use crate::gift_examples::{existing, income, purchase};

const TODAY: &str = "2027-03-31";

fn refused(books: &mut Books, command: WalletCommand) {
	let before = books.data().clone();
	let named = format!("{command:?}");
	assert!(books.try_run(command).is_err(), "{named}");
	assert_eq!(books.data(), &before, "{named}");
}

fn refused_rows(
	books: &mut Books,
	what: &str,
	plan: impl Fn(&BudgetData, &AccountId) -> Result<Vec<Row>, CoreError>,
) {
	let account = books.acct("g");
	let before = books.data().clone();
	assert!(
		books.try_write(|data| plan(data, &account)).is_err(),
		"{what}"
	);
	assert_eq!(books.data(), &before, "{what}");
}

fn with_gift() -> Books {
	let mut books = household(TODAY);
	books.gift("g", 5_000, "2027-03-01");
	books
}

#[test]
fn a_gift_card_account_stays_what_it_is() {
	let mut books = with_gift();
	refused_rows(&mut books, "off budget", |data, account| {
		accounts::set_off_budget(data, account, true, None, day(TODAY))
	});
	refused_rows(&mut books, "loan details", |data, account| {
		veritas_session::loans::set_loan_terms(
			data,
			account,
			&LoanTerms {
				rate_e8: Some(5_000_000),
				..LoanTerms::default()
			},
			day("2027-03-01"),
			1.0,
		)
	});
	refused_rows(&mut books, "a value", |data, account| {
		veritas_session::valuations::set_value(
			data,
			&veritas_session::valuations::ValueEntry {
				account: account.clone(),
				date: day(TODAY),
				value: cents(100),
				note: None,
				source: veritas_domain::ValuationSource::Manual,
			},
			day(TODAY),
			0,
		)
	});
	refused_rows(&mut books, "another type", |data, account| {
		veritas_session::account_type::set_account_label(data, account, AccountLabel::Savings)
	});
	refused_rows(&mut books, "a reconcile adjustment", |data, account| {
		veritas_session::payees::reconcile_adjustment(
			data,
			account,
			cents(4_000),
			&RuleBook::new(data),
			day(TODAY),
			0.0,
		)
		.map(|planned| planned.rows)
	});
	refused_rows(&mut books, "closing with money on it", |data, account| {
		accounts::close_account(data, account, None, None, day(TODAY), 0.0)
	});
	refused_rows(&mut books, "a closing transfer", |data, account| {
		accounts::close_account(
			data,
			account,
			Some(&AccountId::new(CHK)),
			None,
			day(TODAY),
			0.0,
		)
	});
	refused_rows(&mut books, "a number in its name", |data, account| {
		accounts::rename_account(data, account, "Cafe 1234-5678")
	});
}

#[test]
fn put_away_needs_zero_now_and_across_every_row() {
	let mut books = with_gift();
	let put_away = || WalletCommand::PutAway { card: card("g") };
	refused(&mut books, put_away());
	refused(&mut books, WalletCommand::RemoveCard { card: card("g") });
	refused(&mut books, WalletCommand::BringBack { card: card("g") });
	// 0 across all rows, and still 1000 today.
	books.enter("g", "most", "2027-03-02", -4_000, Some("dining"));
	books.enter("g", "later", "2027-04-20", -1_000, Some("dining"));
	assert_eq!(books.balance("g"), 0);
	assert!(!books.face("g").offer_put_away);
	refused(&mut books, put_away());
	// 0 today, and money due later.
	books.delete("later");
	books.enter("g", "rest", "2027-03-03", -1_000, Some("dining"));
	books.enter("g", "refund", "2027-04-20", 500, Some("dining"));
	assert!(!books.face("g").offer_put_away);
	refused(&mut books, put_away());
	books.delete("refund");
	books.run(put_away());
	assert_eq!(
		books.face("g").put_away.unwrap().on,
		Some(day(TODAY)),
		"the day it was put away"
	);
	refused(&mut books, put_away());
	books.run(WalletCommand::BringBack { card: card("g") });
	assert_eq!(books.data().cards[&card("g")].put_away_on, None);
}

#[test]
fn a_card_with_no_rows_is_deleted_not_closed() {
	let mut books = household(TODAY);
	books.stored(CardKind::Gift, "g", 0, "2027-03-01", GIFT);
	let account = books.acct("g");
	let before = books.data().clone();
	books.put_away("g");
	assert!(books.data().accounts[&account].tombstone);
	assert!(books.data().cards.is_empty());
	books.check_undo(&before);
}

fn with_details(last_four: &str, name_on_card: &str) -> WalletCommand {
	let mut new = face("d", CardKind::Debit, CHK);
	new.body = NewCardBody::Face {
		kind: CardKind::Debit,
		account: AccountId::new(CHK),
		printed: Printed {
			last_four: Some(last_four.to_owned()),
			name_on_card: Some(name_on_card.to_owned()),
		},
	};
	WalletCommand::AddCard(new)
}

#[test]
fn a_credit_or_debit_card_keeps_four_digits_and_no_more() {
	let mut books = household(TODAY);
	for digits in ["4111111111111111", "12345", "123", "12a4", "1234 5678"] {
		refused(&mut books, with_details(digits, "SAM PIKE"));
	}
	refused(&mut books, with_details("1234", "4111 1111 1111 1111"));
	let error = books
		.try_run(with_details("4111111111111111", "SAM PIKE"))
		.unwrap_err();
	assert!(
		!error.to_string().contains("4111"),
		"the number isn't repeated"
	);
	books.run(with_details("1234", "SAM PIKE"));
	assert_eq!(books.face("d").printed.last_four.as_deref(), Some("1234"));
}

#[test]
fn a_number_in_a_card_name_is_refused_on_every_way_in() {
	let mut books = with_gift();
	let named = "Cafe 6011 0000 9999";
	let mut new = face("d", CardKind::Debit, CHK);
	new.name = named.to_owned();
	refused(&mut books, WalletCommand::AddCard(new));
	refused(
		&mut books,
		WalletCommand::EditCard {
			card: card("g"),
			edit: CardEdit {
				name: named.to_owned(),
				look: look(),
				expiry: None,
				printed: Printed::default(),
				envelope: existing(GIFT),
				follows_purchases: true,
			},
		},
	);
	books.account("6011000099990000", NewAccountKind::Cash);
	let becoming = NewCard {
		id: card("x"),
		name: String::new(),
		look: look(),
		expiry: None,
		body: NewCardBody::ExistingAccount {
			kind: CardKind::Gift,
			account: AccountId::new("6011000099990000"),
			envelope: CardEnvelope::None,
			follows_purchases: true,
		},
	};
	refused(&mut books, WalletCommand::AddCard(becoming));
}

/// WAL-1.3a.
#[test]
fn a_face_goes_only_on_the_side_its_account_is_on() {
	let mut books = household(TODAY);
	books.account("savings", NewAccountKind::Savings);
	books.account("loan", NewAccountKind::Loan);
	for (id, off_budget) in [("plain", false), ("old-loan", true)] {
		books.account(id, NewAccountKind::Cash);
		books.write(move |data| {
			Ok(vec![
				Row::AccountMeta(AccountMetaRow {
					account: AccountId::new(id),
					meta: AccountMeta::default(),
				}),
				Row::Account(Account {
					off_budget,
					..data.accounts[&AccountId::new(id)].clone()
				}),
			])
		});
	}
	books.enter("plain", "p", "2027-03-01", 100, Some("pay"));
	books.enter("old-loan", "l", "2027-03-01", -100, None);
	let try_face = |books: &mut Books, kind, account: &str, fits: bool| {
		let id = AccountId::new(account);
		assert_eq!(can_have_face(books.data(), &id, kind), fits, "{account}");
		let command = WalletCommand::AddCard(face("n", kind, account));
		if fits {
			let before = books.data().clone();
			books.run(command);
			books.session.undo().unwrap();
			assert_eq!(books.data().cards, before.cards);
		} else {
			refused(books, command);
		}
	};
	for account in [CHK, "savings", "loan", "plain", "old-loan"] {
		try_face(&mut books, CardKind::Credit, account, false);
	}
	for (account, fits) in [
		(CHK, true),
		("savings", true),
		("plain", true),
		("loan", false),
		("old-loan", false),
	] {
		try_face(&mut books, CardKind::Debit, account, fits);
	}
	// Below 0 on budget with no side set, it could be either.
	books.enter("plain", "q", "2027-03-02", -300, Some("food"));
	try_face(&mut books, CardKind::Debit, "plain", true);
	try_face(&mut books, CardKind::Credit, "plain", true);
}

/// A second press of a load's button is refused by the row it chose.
#[test]
fn the_same_load_is_never_written_twice() {
	let mut books = with_gift();
	let command = WalletCommand::AddMoney {
		card: card("g"),
		row: txn("load"),
		load: books.load(700, "2027-03-02", income("presents")),
	};
	books.run(command.clone());
	refused(&mut books, command);
}

#[test]
fn a_command_and_a_card_print_without_their_last_four_or_name() {
	let mut books = household(TODAY);
	let printed = || Printed {
		last_four: Some("7391".to_owned()),
		name_on_card: Some("ROWAN PIKE".to_owned()),
	};
	let mut new = face("d", CardKind::Debit, CHK);
	new.body = NewCardBody::Face {
		kind: CardKind::Debit,
		account: AccountId::new(CHK),
		printed: printed(),
	};
	let add = WalletCommand::AddCard(new);
	let edit = WalletCommand::EditCard {
		card: card("d"),
		edit: CardEdit {
			name: "Blue".to_owned(),
			look: look(),
			expiry: None,
			printed: printed(),
			envelope: CardEnvelope::None,
			follows_purchases: true,
		},
	};
	let mut shown = format!("{add:?} {edit:?}");
	books.run(add);
	shown += &format!("{:?}", books.page());
	assert!(shown.contains("has_last_four: true"));
	assert!(
		!shown.contains("7391") && !shown.contains("ROWAN"),
		"{shown}"
	);
}

#[test]
fn only_a_fitting_account_becomes_a_card() {
	let mut books = household(TODAY);
	books.account(VISA, NewAccountKind::CreditCard);
	books.account("brokerage", NewAccountKind::Investment);
	books.account("overdrawn", NewAccountKind::Checking);
	books.enter("overdrawn", "o", "2027-03-01", -1, Some("food"));
	books.account("with-face", NewAccountKind::Checking);
	books.run(WalletCommand::AddCard(face(
		"d",
		CardKind::Debit,
		"with-face",
	)));
	books.gift("g", 5, "2027-03-01");
	let card_account = books.acct("g").to_string();
	for account in [VISA, "brokerage", "overdrawn", "with-face", &card_account] {
		let command = WalletCommand::AddCard(NewCard {
			id: card("new"),
			name: String::new(),
			look: look(),
			expiry: None,
			body: NewCardBody::ExistingAccount {
				kind: CardKind::Gift,
				account: AccountId::new(account),
				envelope: CardEnvelope::None,
				follows_purchases: true,
			},
		});
		refused(&mut books, command);
	}
	refused(
		&mut books,
		WalletCommand::AddCard(face("n", CardKind::Credit, &card_account)),
	);
	refused(
		&mut books,
		WalletCommand::AddCard(face("n", CardKind::Debit, &card_account)),
	);
	refused(
		&mut books,
		WalletCommand::AddCard(face("n", CardKind::Debit, VISA)),
	);
	refused(
		&mut books,
		WalletCommand::AddCard(face("n", CardKind::Credit, "with-face")),
	);
	refused(
		&mut books,
		WalletCommand::AddCard(face("n", CardKind::Gift, CHK)),
	);
}

/// Everything that writes money carries an id the form chose, so the second
/// press of its button finds the first one's work.
#[test]
fn a_repeated_press_never_writes_twice() {
	let mut books = with_gift();
	books.stored(CardKind::Transit, "t", 700, "2027-03-01", "transit");
	let load = |source| Load {
		amount: cents(1_000),
		date: day("2027-03-05"),
		source,
		payee: None,
		notes: None,
	};
	let presses = [
		WalletCommand::AddCard(face("d", CardKind::Debit, CHK)),
		WalletCommand::AddCard(NewCard {
			id: card("another"),
			name: "Another".to_owned(),
			look: look(),
			expiry: None,
			body: NewCardBody::StoredValue {
				kind: CardKind::Gift,
				load: Some(Load::already_had(cents(100), day(TODAY))),
				envelope: existing(GIFT),
				follows_purchases: true,
			},
		}),
		WalletCommand::AddMoney {
			card: card("g"),
			row: txn("load"),
			load: load(LoadSource::Bought {
				paid_from: AccountId::new(CHK),
				fee: Some((cents(50), cat("bank-fees"))),
				budget_from: None,
			}),
		},
		WalletCommand::RecordPurchase {
			card: card("g"),
			purchase: purchase("buy", "2027-03-06", 500, "dining"),
		},
		WalletCommand::UpdateBalance {
			card: card("g"),
			row: txn("update"),
			says: cents(2_000),
			seen: cents(5_500),
			category: None,
		},
		WalletCommand::StopTracking {
			card: card("t"),
			row: txn("stop"),
			seen: cents(700),
			category: None,
		},
	];
	for press in presses {
		books.run(press.clone());
		refused(&mut books, press);
	}
}

#[test]
fn an_answer_to_an_old_balance_is_refused_and_a_match_writes_nothing() {
	let mut books = with_gift();
	let update = |says, seen| WalletCommand::UpdateBalance {
		card: card("g"),
		row: txn("update"),
		says: cents(says),
		seen: cents(seen),
		category: None,
	};
	refused(&mut books, update(4_000, 4_999));
	refused(&mut books, update(-1, 5_000));
	let before = books.data().clone();
	books.run(update(5_000, 5_000));
	assert_eq!(books.data(), &before);
	assert!(!books.session.can_undo() || books.data() == &before);
}

#[test]
fn a_balance_update_without_a_card_envelope_asks_for_one() {
	let mut books = household(TODAY);
	books.stored(CardKind::Gift, "g", 5_000, "2027-03-01", "");
	let update = |category: Option<&str>| WalletCommand::UpdateBalance {
		card: card("g"),
		row: txn("update"),
		says: Money::ZERO,
		seen: cents(5_000),
		category: category.map(cat),
	};
	refused(&mut books, update(None));
	refused(&mut books, update(Some("pay")));
	books.run(update(Some("fun")));
	let row = books.row("update");
	assert_eq!(row.payee, None);
	assert_eq!(row.notes.as_deref(), Some("Card balance updated"));
	assert_eq!(books.month("2027-03").1, 5_000);
}

#[test]
fn money_goes_on_a_card_only_from_a_place_that_can_pay() {
	let mut books = with_gift();
	books.account("brokerage", NewAccountKind::Investment);
	let g = books.acct("g");
	let from = |account: AccountId, budget_from| WalletCommand::AddMoney {
		card: card("g"),
		row: txn("load"),
		load: Load {
			amount: cents(30_000),
			date: day("2027-03-05"),
			source: LoadSource::Bought {
				paid_from: account,
				fee: None,
				budget_from,
			},
			payee: None,
			notes: None,
		},
	};
	refused(&mut books, from(AccountId::new("brokerage"), None));
	refused(&mut books, from(g, None));
	// To Budget holds 20000, so the person has to say where it comes from.
	refused(&mut books, from(AccountId::new(CHK), None));
	let groceries = veritas_engine::Envelope::Category(cat("groceries"));
	books.run(from(AccountId::new(CHK), Some(groceries)));
	assert_eq!(books.moved(), ["groceries > gift-cards 30000"]);
}

/// The Edit menu says what happened: a reload, and a delete when the card had
/// no transactions to keep.
#[test]
fn undo_names_what_the_person_did() {
	let mut books = household(TODAY);
	books.stored(CardKind::Transit, "t", 0, "2027-03-01", "transit");
	let load = books.load(500, "2027-03-02", income("presents"));
	for (put_away, id) in [(true, "x"), (false, "y")] {
		let card_id = card(id);
		books.run(WalletCommand::AddCard(NewCard {
			id: card_id.clone(),
			name: format!("{id} card"),
			look: look(),
			expiry: None,
			body: NewCardBody::StoredValue {
				kind: CardKind::Gift,
				load: None,
				envelope: existing(GIFT),
				follows_purchases: true,
			},
		}));
		books.run(if put_away {
			WalletCommand::PutAway { card: card_id }
		} else {
			WalletCommand::RemoveCard { card: card_id }
		});
		assert_eq!(books.session.undo_name(), Some(UndoName::DeleteCard));
	}
	books.run(WalletCommand::AddMoney {
		card: card("t"),
		row: txn("load"),
		load,
	});
	assert_eq!(books.session.undo_name(), Some(UndoName::ReloadCard));
}

#[test]
fn a_transit_card_with_later_rows_cannot_switch_and_says_why() {
	let mut books = household(TODAY);
	books.stored(CardKind::Transit, "t", 900, "2027-03-01", "transit");
	books.enter("t", "later", "2027-04-20", -300, Some("transit"));
	let before = books.data().clone();
	let error = books
		.try_run(WalletCommand::StopTracking {
			card: card("t"),
			row: txn("left"),
			seen: cents(900),
			category: Some(cat("transit")),
		})
		.unwrap_err();
	assert!(error.to_string().contains("dated after today"), "{error}");
	assert!(*books.data() == before);
}
