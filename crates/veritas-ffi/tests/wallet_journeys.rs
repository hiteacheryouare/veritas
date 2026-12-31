#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! The Wallet (docs/finance/wallet.md) through the exported API: every card
//! command, the figures its page and forms read, and the card password from
//! setting it to losing it. The rules themselves are tested in
//! veritas-session's `wallet` tests.

use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;

use veritas_ffi::{
	BudgetPlace, CancelToken, CardDetailEdit, CardDetailField, CardDetailsError, CardEdit,
	CardEffects, CardFee, CardKind, CardLoad, CardLoadSource, CardLook, CardPayee, CardPrint,
	CardPurchase, CardReload, CardSetAside, Command, FfiError, GiftCardsEnvelope, Month,
	NewAccount, NewAccountKind, NewBudgetOptions, NewCard, NumberFormat, NumberStyle,
	PaidAnotherWay, RegisterFilter, RegisterRow, RegisterScope, RegisterSort, RegisterSortKey,
	RemovedFace, Session, WalletCard, WalletCommand, WalletEnvelope, WalletPage,
	ai_snapshot_defaults,
};

const NUMBER: &str = "6011734925580416";
const PIN: &str = "83519274";
const PASSWORD: &str = "tin lantern, two owls";
const NEXT: &str = "copper kettle";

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

impl Drop for Scratch {
	fn drop(&mut self) {
		let _ = std::fs::remove_dir_all(&self.0);
	}
}

/// Checking at 100,000 and a credit card that owes 20,000.
struct Household {
	session: Arc<Session>,
	today: String,
	scratch: Scratch,
}

impl Household {
	fn new() -> Self {
		static NEXT: AtomicUsize = AtomicUsize::new(0);
		let scratch = Scratch(Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!(
			"ffi-wallet-{}-{}",
			std::process::id(),
			NEXT.fetch_add(1, Ordering::Relaxed)
		)));
		let _ = std::fs::remove_dir_all(&scratch.0);
		std::fs::create_dir_all(&scratch.0).unwrap();
		let account = |name: &str, kind, starting_balance| NewAccount {
			name: name.to_owned(),
			kind,
			starting_balance,
			loan: None,
			savings_rate: None,
		};
		let today: String = rusqlite::Connection::open_in_memory()
			.unwrap()
			.query_row("SELECT date('now')", [], |row| row.get(0))
			.unwrap();
		let session = block_on(Session::create_budget(
			"Household".to_owned(),
			scratch.0.join("Household").display().to_string(),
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
				accounts: vec![
					account("Checking", NewAccountKind::Checking, 100_000),
					account("Blue card", NewAccountKind::CreditCard, 20_000),
				],
			},
			today.clone(),
			CancelToken::new(),
		))
		.unwrap();
		Household {
			session,
			today,
			scratch,
		}
	}

	/// Every command is previewed first, and the save has to do what the
	/// preview said or refuse in the same words.
	fn try_run(&self, command: WalletCommand) -> Result<(), FfiError> {
		let preview = self
			.session
			.card_preview(command.clone(), self.today.clone());
		let saved = self.session.perform(Command::Wallet {
			command,
			today: self.today.clone(),
		});
		match (&preview, &saved) {
			(Ok(preview), Ok(_)) => {
				let did = self.session.card_effects().unwrap();
				let amounts = |effects: &CardEffects| {
					effects
						.set_asides
						.iter()
						.map(|effect| (effect.moved.month, effect.moved.amount, effect.asked))
						.collect::<Vec<_>>()
				};
				assert_eq!(amounts(&preview.effects), amounts(&did));
				assert_eq!(preview.effects.brought_back, did.brought_back);
				assert_eq!(preview.effects.removed_faces, did.removed_faces);
				let month = self
					.session
					.budget_month(preview.month, self.today.clone())
					.unwrap();
				assert_eq!(preview.to_budget, month.to_budget);
			}
			(Err(preview), Err(saved)) => assert_eq!(preview.to_string(), saved.to_string()),
			_ => panic!("the preview said {preview:?} and the save {saved:?}"),
		}
		saved.map(drop)
	}

	fn run(&self, command: WalletCommand) {
		self.try_run(command).unwrap();
	}

	fn page(&self) -> WalletPage {
		self.session.wallet(self.today.clone()).unwrap()
	}

	fn card(&self, id: &str) -> WalletCard {
		self.page()
			.cards
			.into_iter()
			.find(|card| card.id == id)
			.unwrap()
	}

	fn balance(&self, id: &str) -> i64 {
		self.card(id).account.unwrap().balance
	}

	fn undo_name(&self) -> String {
		self.session.state().unwrap().undo_name.unwrap()
	}

	fn account(&self, name: &str) -> String {
		self.session
			.accounts()
			.unwrap()
			.accounts
			.into_iter()
			.find(|account| account.name == name)
			.unwrap()
			.id
	}

	fn month(&self) -> Month {
		let mut parts = self.today.split('-');
		Month {
			year: parts.next().unwrap().parse().unwrap(),
			month: parts.next().unwrap().parse().unwrap(),
		}
	}

	fn envelopes(&self, income: bool) -> Vec<(String, i64)> {
		self.session
			.budget_month(self.month(), self.today.clone())
			.unwrap()
			.groups
			.into_iter()
			.filter(|group| group.is_income == income)
			.flat_map(|group| group.envelopes)
			.map(|envelope| (envelope.id, envelope.available))
			.collect()
	}

	fn income(&self) -> String {
		self.envelopes(true).remove(0).0
	}

	fn spending(&self) -> String {
		self.envelopes(false).pop().unwrap().0
	}

	fn available(&self, id: &str) -> i64 {
		self.envelopes(false)
			.into_iter()
			.find(|(envelope, _)| envelope == id)
			.unwrap()
			.1
	}

	fn gift_cards(&self) -> String {
		match self.session.card_choices().unwrap().gift_cards {
			GiftCardsEnvelope::Found { category_id } => category_id,
			other => panic!("{other:?}"),
		}
	}

	fn load(&self, amount: i64, source: CardLoadSource) -> CardLoad {
		CardLoad {
			amount,
			date: self.today.clone(),
			source,
			payee: None,
			notes: None,
		}
	}

	fn gift(&self, id: &str, amount: i64) -> WalletCommand {
		WalletCommand::AddCard {
			card_id: id.to_owned(),
			look: look(),
			expiry: Some("2031-06".to_owned()),
			card: NewCard::StoredValue {
				kind: CardKind::Gift,
				name: format!("Card {id}"),
				load: Some(self.load(
					amount,
					CardLoadSource::Income {
						category_id: self.income(),
					},
				)),
				envelope: WalletEnvelope::GiftCards,
				follows_purchases: true,
			},
		}
	}

	fn purchase(&self, id: &str, amount: i64) -> CardPurchase {
		CardPurchase {
			id: id.to_owned(),
			amount,
			date: self.today.clone(),
			payee: Some(CardPayee::Named {
				name: "Corner Cafe".to_owned(),
			}),
			category_id: Some(self.spending()),
			notes: None,
			rest: None,
		}
	}

	fn moved(&self, from: Option<&str>, to: Option<&str>, amount: i64) -> CardSetAside {
		let place = |id: Option<&str>| BudgetPlace {
			category_id: id.map(str::to_owned),
		};
		CardSetAside {
			month: self.month(),
			from: place(from),
			to: place(to),
			amount,
		}
	}

	fn rows(&self, account_id: String) -> Vec<RegisterRow> {
		self.session
			.register(
				RegisterScope::Account { account_id },
				RegisterFilter {
					search: None,
					status: None,
					from: None,
					to: None,
					category_id: None,
					payee_id: None,
					uncategorized: false,
					tag: None,
				},
				RegisterSort {
					key: RegisterSortKey::Date,
					ascending: false,
				},
				0,
				50,
			)
			.unwrap()
			.rows
	}

	fn set_password(&self) {
		block_on(
			self.session
				.set_card_password(PASSWORD.to_owned(), CancelToken::new()),
		)
		.unwrap();
	}

	fn unlock(&self, password: &str) -> Result<(), CardDetailsError> {
		block_on(
			self.session
				.unlock_cards(password.to_owned(), CancelToken::new()),
		)
	}

	fn number(&self, id: &str) -> Result<String, CardDetailsError> {
		self.session
			.card_detail(id.to_owned(), CardDetailField::Number)
	}
}

fn look() -> CardLook {
	CardLook {
		design: "plain".to_owned(),
		colorway: 1,
		picture: None,
	}
}

fn save(text: &str) -> CardDetailEdit {
	CardDetailEdit::Save {
		text: text.to_owned(),
	}
}

fn nothing_printed() -> CardPrint {
	CardPrint {
		last_four: None,
		name_on_card: None,
	}
}

#[test]
fn a_gift_card_from_adding_it_to_putting_it_away() {
	let home = Household::new();
	let page = home.page();
	assert_eq!(page.left_on_gift_cards, None);
	assert_eq!(page.owed_on_credit_cards, Some(20_000));
	assert_eq!(page.cards.len(), 1, "a credit card account shows itself");
	assert_eq!(
		home.session.card_choices().unwrap().gift_cards,
		GiftCardsEnvelope::Missing
	);

	home.run(home.gift("g", 5_000));
	assert!(matches!(
		home.try_run(home.gift("g", 5_000)),
		Err(FfiError::Invalid { .. })
	));
	let (gift, dining) = (home.gift_cards(), home.spending());
	assert_eq!(home.undo_name(), "Add Card");
	assert_eq!(home.page().left_on_gift_cards, Some(5_000));
	assert_eq!(home.available(&gift), 5_000);
	let card = home.card("g");
	assert_eq!(card.expiry.as_deref(), Some("2031-06"));
	assert_eq!(card.envelope_id.as_deref(), Some(gift.as_str()));

	let short = |amount| {
		home.session
			.card_shortfall("g".to_owned(), amount, home.today.clone())
			.unwrap()
	};
	assert_eq!((short(6_000), short(5_000), short(1)), (1_000, 0, 0));
	let checking = home.account("Checking");
	home.run(WalletCommand::RecordPurchase {
		card_id: "g".to_owned(),
		purchase: CardPurchase {
			rest: Some(PaidAnotherWay {
				id: "rest".to_owned(),
				account_id: checking.clone(),
				amount: 500,
			}),
			..home.purchase("lunch", 3_500)
		},
	});
	let moved = home.moved(Some(&gift), Some(&dining), 3_000);
	let effects = home.session.card_effects().unwrap();
	assert_eq!(effects.set_asides.len(), 1);
	assert_eq!(effects.set_asides[0].transaction_id, "lunch");
	assert_eq!(effects.set_asides[0].moved, moved);
	assert_eq!(effects.set_asides[0].asked, 3_000);
	assert!(!effects.set_asides[0].taken_back);
	let rows = home.rows(home.card("g").account.unwrap().id);
	assert_eq!(rows[0].amount, -3_000);
	assert_eq!(rows[0].set_aside, Some(moved));
	assert!(
		home.rows(checking)
			.iter()
			.all(|row| row.set_aside.is_none())
	);

	let difference = |says| {
		home.session
			.card_balance_difference("g".to_owned(), says, home.today.clone())
			.unwrap()
	};
	assert_eq!((difference(1_500), difference(2_000)), (-500, 0));
	let update = |row: &str, seen, says| WalletCommand::UpdateBalance {
		card_id: "g".to_owned(),
		row_id: row.to_owned(),
		says,
		seen,
		category_id: None,
	};
	assert!(home.try_run(update("stale", 2_500, 1_500)).is_err());
	home.run(update("counted", 2_000, 0));
	assert_eq!(home.balance("g"), 0);
	assert!(home.card("g").offer_put_away);

	home.run(WalletCommand::PutAway {
		card_id: "g".to_owned(),
	});
	assert_eq!(
		home.card("g").put_away.unwrap().on.as_deref(),
		Some(home.today.as_str())
	);
	home.run(WalletCommand::BringBack {
		card_id: "g".to_owned(),
	});
	assert!(home.card("g").put_away.is_none());
	home.session.undo().unwrap();
	home.session.undo().unwrap();
	assert_eq!(home.balance("g"), 0);
	assert!(home.card("g").put_away.is_none());
}

#[test]
fn a_card_bought_with_a_fee_takes_its_budget_from_the_place_picked() {
	let home = Household::new();
	let (checking, dining) = (home.account("Checking"), home.spending());
	home.run(home.gift("g", 1_000));
	let source = home
		.session
		.card_load_source(
			Some("g".to_owned()),
			CardKind::Gift,
			Some(home.gift_cards()),
			2_000,
			home.today.clone(),
			home.today.clone(),
		)
		.unwrap();
	assert_eq!(source, Some(BudgetPlace { category_id: None }));
	home.run(WalletCommand::AddMoney {
		card_id: "g".to_owned(),
		row_id: "more".to_owned(),
		load: home.load(
			2_000,
			CardLoadSource::Bought {
				paid_from: checking.clone(),
				fee: Some(CardFee {
					amount: 300,
					category_id: dining.clone(),
				}),
				budget_from: Some(BudgetPlace {
					category_id: Some(dining.clone()),
				}),
			},
		),
	});
	assert_eq!(home.balance("g"), 3_000);
	assert_eq!(
		home.session.card_effects().unwrap().set_asides[0].moved,
		home.moved(Some(&dining), Some(&home.gift_cards()), 2_000)
	);
	assert_eq!(
		home.session.card_last_paid_from("g".to_owned()).unwrap(),
		Some(checking)
	);
	let refund = CardLoadSource::Refund {
		category_id: dining.clone(),
	};
	let rewards = CardLoadSource::Rewards { category_id: None };
	for (row, source, amount) in [("back", refund, 100), ("extra", rewards, 50)] {
		home.run(WalletCommand::AddMoney {
			card_id: "g".to_owned(),
			row_id: row.to_owned(),
			load: home.load(amount, source),
		});
	}
	assert_eq!(home.balance("g"), 3_150);

	let to = |id: Option<String>| {
		home.session
			.card_envelope_change("g".to_owned(), id, home.today.clone())
			.unwrap()
	};
	let held = home.available(&home.gift_cards());
	assert_eq!(
		to(Some(dining.clone())),
		Some(home.moved(Some(&home.gift_cards()), Some(&dining), held.min(3_150)))
	);
	home.run(WalletCommand::EditCard {
		card_id: "g".to_owned(),
		edit: CardEdit {
			name: "Lunch card".to_owned(),
			look: look(),
			expiry: Some("2031-06-14".to_owned()),
			print: nothing_printed(),
			envelope: WalletEnvelope::Existing {
				category_id: dining.clone(),
			},
			follows_purchases: false,
		},
	});
	let card = home.card("g");
	assert_eq!(card.name, "Lunch card");
	assert_eq!(card.expiry.as_deref(), Some("2031-06-14"));
	assert_eq!(card.envelope_id, Some(dining));
	assert!(!card.follows_purchases);
	assert!(matches!(
		home.try_run(WalletCommand::AddCard {
			card_id: "bad".to_owned(),
			look: look(),
			expiry: Some("June".to_owned()),
			card: NewCard::Counted {
				name: "Bus".to_owned(),
				envelope: WalletEnvelope::None,
			},
		}),
		Err(FfiError::Invalid { .. })
	));
}

#[test]
fn a_transit_card_in_both_ways_of_counting() {
	let home = Household::new();
	let (checking, travel) = (home.account("Checking"), home.spending());
	home.run(WalletCommand::AddCard {
		card_id: "bus".to_owned(),
		look: look(),
		expiry: None,
		card: NewCard::Counted {
			name: "Bay card".to_owned(),
			envelope: WalletEnvelope::Existing {
				category_id: travel.clone(),
			},
		},
	});
	assert!(
		home.card("bus").account.is_none(),
		"no balance at all, not 0"
	);
	home.run(WalletCommand::Reload {
		card_id: "bus".to_owned(),
		reload: CardReload {
			id: "reload".to_owned(),
			amount: 2_500,
			date: home.today.clone(),
			paid_from: checking,
			category_id: None,
			payee: None,
			notes: None,
		},
	});
	assert_eq!(home.undo_name(), "Reload Card");
	assert_eq!(home.available(&travel), -2_500);

	home.run(WalletCommand::StartTracking {
		card_id: "bus".to_owned(),
		says: 1_800,
		envelope: WalletEnvelope::Existing {
			category_id: travel.clone(),
		},
		follows_purchases: true,
		category_id: None,
	});
	assert_eq!(home.available(&travel), -700, "no longer counted as spent");
	assert_eq!(home.page().on_transit_cards, Some(1_800));
	home.run(WalletCommand::RecordRide {
		card_id: "bus".to_owned(),
		purchase: home.purchase("ride", 300),
	});
	assert_eq!(home.undo_name(), "Record Ride");
	assert_eq!(home.balance("bus"), 1_500);

	let snapshot = home
		.session
		.ai_snapshot(
			ai_snapshot_defaults(),
			home.today.clone(),
			format!("{}T12:00:00Z", home.today),
		)
		.unwrap();
	let json: serde_json::Value = serde_json::from_str(&snapshot.json).unwrap();
	let kinds: Vec<(&str, Option<&str>)> = json["accounts"]
		.as_array()
		.unwrap()
		.iter()
		.map(|account| {
			(
				account["name"].as_str().unwrap(),
				account.get("cardKind").and_then(|kind| kind.as_str()),
			)
		})
		.collect();
	assert!(kinds.contains(&("Bay card", Some("transit"))), "{kinds:?}");
	assert!(kinds.contains(&("Checking", None)), "{kinds:?}");
	assert!(kinds.contains(&("Blue card", None)), "{kinds:?}");

	home.run(WalletCommand::StopTracking {
		card_id: "bus".to_owned(),
		row_id: "last".to_owned(),
		seen: 1_500,
		category_id: None,
	});
	assert!(home.card("bus").account.is_none());
}

#[test]
fn credit_and_debit_cards_are_ordered_restyled_and_removed() {
	let home = Household::new();
	let (checking, blue) = (home.account("Checking"), home.account("Blue card"));
	let choices = home.session.card_choices().unwrap();
	assert_eq!(choices.can_have_credit, std::slice::from_ref(&blue));
	assert_eq!(choices.can_have_debit, std::slice::from_ref(&checking));
	assert_eq!(choices.can_become_card, std::slice::from_ref(&checking));
	let face = |id: &str, kind, account_id: &str| WalletCommand::AddCard {
		card_id: id.to_owned(),
		look: look(),
		expiry: None,
		card: NewCard::Face {
			kind,
			name: format!("Card {id}"),
			account_id: account_id.to_owned(),
			print: CardPrint {
				last_four: Some("4821".to_owned()),
				name_on_card: Some("Robin Vale".to_owned()),
			},
		},
	};
	let printed = format!("{:?}", face("d", CardKind::Debit, &checking));
	assert!(
		!printed.contains("4821") && !printed.contains("Robin"),
		"{printed}"
	);
	let pictured = CardLook {
		picture: Some(vec![211, 212, 213]),
		..look()
	};
	let printed = format!("{pictured:?}");
	assert!(
		printed.contains("has_picture: true") && !printed.contains("211"),
		"{printed}"
	);
	home.run(face("one", CardKind::Debit, &checking));
	home.run(face("two", CardKind::Debit, &checking));
	home.run(face("three", CardKind::Credit, &blue));
	let order = || -> Vec<String> {
		home.page()
			.cards
			.into_iter()
			.filter(|card| card.kind == CardKind::Debit)
			.map(|card| card.id)
			.collect()
	};
	assert_eq!(order(), ["one", "two"]);
	assert_eq!(home.page().owed_on_credit_cards, Some(20_000));
	let one = home.card("one");
	assert!(one.account.as_ref().unwrap().shared);
	assert_eq!(one.print.last_four.as_deref(), Some("4821"));
	assert!(!format!("{one:?}").contains("4821"));

	home.run(WalletCommand::MoveCard {
		card_id: "two".to_owned(),
		before_card_id: Some("one".to_owned()),
	});
	assert_eq!(order(), ["two", "one"]);
	home.run(WalletCommand::ChangeDesign {
		card_id: "one".to_owned(),
		look: CardLook {
			colorway: 3,
			..look()
		},
	});
	assert_eq!(home.card("one").colorway, 3);
	assert_eq!(home.session.wallet_picture("one".to_owned()).unwrap(), None);
	home.run(WalletCommand::RemoveCard {
		card_id: "two".to_owned(),
	});
	assert_eq!(order(), ["one"]);
	home.run(WalletCommand::RemoveCard {
		card_id: "one".to_owned(),
	});
	home.run(WalletCommand::AddCard {
		card_id: "was-checking".to_owned(),
		look: look(),
		expiry: None,
		card: NewCard::ExistingAccount {
			kind: CardKind::Transit,
			account_id: checking,
			envelope: WalletEnvelope::None,
			follows_purchases: true,
		},
	});
	assert_eq!(home.balance("was-checking"), 100_000);

	home.session
		.perform(Command::SetAccountOffBudget {
			account_id: blue.clone(),
			off_budget: true,
			interest_category_id: None,
		})
		.unwrap();
	let removed = home.session.card_effects().unwrap().removed_faces;
	let gone = |card_id: String, name: &str| RemovedFace {
		card_id,
		kind: CardKind::Credit,
		name: Some(name.to_owned()),
		account_id: blue.clone(),
	};
	assert_eq!(
		removed,
		[
			gone(format!("face-{blue}"), "Blue card"),
			gone("three".to_owned(), "Card three"),
		]
	);
}

#[test]
fn a_card_password_from_setting_it_to_losing_it() {
	let home = Household::new();
	assert!(!home.session.card_details().unwrap().has_password);
	assert!(matches!(
		home.unlock(PASSWORD),
		Err(CardDetailsError::NoPassword)
	));
	assert!(matches!(
		block_on(
			home.session
				.set_card_password("7 chars".to_owned(), CancelToken::new())
		),
		Err(CardDetailsError::PasswordTooShort { least: 8 })
	));
	home.set_password();

	let add = |id: &str, number| {
		home.session.perform_with_details(
			home.gift(id, 2_000),
			number,
			save(PIN),
			home.today.clone(),
		)
	};
	add("g", save(NUMBER)).unwrap();
	assert_eq!(home.undo_name(), "Add Card");
	assert_eq!(home.number("g").unwrap(), NUMBER);
	let details = home.session.card_details().unwrap();
	assert!(details.has_password && details.unlocked);
	assert_eq!(details.saved.len(), 2);

	home.session.lock_cards().unwrap();
	assert!(matches!(home.number("g"), Err(CardDetailsError::Locked)));
	assert!(matches!(
		add("h", save(NUMBER)),
		Err(CardDetailsError::Locked)
	));
	assert_eq!(home.balance("g"), 2_000, "a balance never needs it");
	assert!(matches!(
		home.unlock("tin lantern, two owl"),
		Err(CardDetailsError::WrongPassword)
	));

	let closed = CancelToken::new();
	closed.cancel();
	assert!(matches!(
		block_on(
			home.session
				.unlock_cards(PASSWORD.to_owned(), closed.clone())
		),
		Err(CardDetailsError::Budget {
			error: FfiError::Cancelled
		})
	));
	assert!(!home.session.card_details().unwrap().unlocked);
	let change = |old: &str, new: &str, cancel| {
		block_on(
			home.session
				.change_card_password(old.to_owned(), new.to_owned(), cancel),
		)
	};
	assert!(change(PASSWORD, NEXT, closed).is_err());
	let changed = change(PASSWORD, NEXT, CancelToken::new()).unwrap();
	assert!(changed.everything, "the app hears it has something to save");
	assert!(matches!(
		home.unlock(PASSWORD),
		Err(CardDetailsError::WrongPassword)
	));
	home.unlock(NEXT).unwrap();
	assert_eq!(home.number("g").unwrap(), NUMBER);
	assert!(matches!(
		home.session
			.card_detail("elsewhere".to_owned(), CardDetailField::Pin),
		Err(CardDetailsError::NothingSaved)
	));

	home.session
		.perform_with_details(
			WalletCommand::EditCard {
				card_id: "g".to_owned(),
				edit: CardEdit {
					name: "Card g".to_owned(),
					look: look(),
					expiry: None,
					print: nothing_printed(),
					envelope: WalletEnvelope::GiftCards,
					follows_purchases: true,
				},
			},
			CardDetailEdit::Keep,
			CardDetailEdit::Erase,
			home.today.clone(),
		)
		.unwrap();
	assert_eq!(home.session.card_details().unwrap().saved.len(), 1);
	home.session.erase_card_details().unwrap();
	let details = home.session.card_details().unwrap();
	assert!(!details.has_password && !details.unlocked && details.saved.is_empty());
	assert_eq!(home.balance("g"), 2_000);
	home.session.undo().unwrap();
	assert!(home.session.card_details().unwrap().saved.is_empty());
	assert!(home.scratch.0.exists());
}
