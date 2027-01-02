//! WAL-10's gift cards: the March table and GC-X1 to GC-X31.

use veritas_domain::{CardKind, NewAccountKind, Row, RuleId, RuleStage, Transaction};
use veritas_engine::Envelope;
use veritas_session::wallet::{
	CardEdit, CardEnvelope, LoadSource, PaidAnotherWay, Printed, Purchase, WalletCommand,
	envelope_change,
};
use veritas_session::{categories, transactions};

use crate::books::*;

const MARCH: &str = "2027-03";
const TODAY: &str = "2027-03-31";

pub fn income(category: &str) -> LoadSource {
	LoadSource::Income {
		category: cat(category),
	}
}

fn bought(fee: Option<(i64, &str)>, from: Option<Envelope>) -> LoadSource {
	LoadSource::Bought {
		paid_from: books_chk(),
		fee: fee.map(|(amount, category)| (cents(amount), cat(category))),
		budget_from: from,
	}
}

fn books_chk() -> veritas_domain::AccountId {
	veritas_domain::AccountId::new(CHK)
}

pub fn purchase(id: &str, date: &str, amount: i64, category: &str) -> Purchase {
	Purchase {
		id: txn(id),
		amount: cents(amount),
		date: day(date),
		payee: None,
		category: Some(cat(category)),
		notes: None,
		rest: None,
	}
}

pub fn existing(id: &str) -> CardEnvelope {
	CardEnvelope::Existing(cat(id))
}

/// Rows 1 to 8 of the table, checking the last column as it goes.
pub fn march(books: &mut Books) {
	let gift_cards = |books: &Books| books.available(MARCH, GIFT);
	books.gift("a", 2_500, "2027-03-01");
	assert_eq!(gift_cards(books), 2_500);

	let load = books.load(5_000, "2027-03-02", income("presents"));
	books.loaded(CardKind::Gift, "b", load, existing(GIFT), true);
	assert_eq!(gift_cards(books), 7_500);

	let source = bought(Some((595, "bank-fees")), Some(Envelope::ToBudget));
	let load = books.load(10_000, "2027-03-03", source);
	books.loaded(CardKind::Gift, "c", load, existing(GIFT), true);
	assert_eq!(books.moved(), ["to-budget > gift-cards 10000"]);
	assert_eq!(gift_cards(books), 17_500);

	books.run(WalletCommand::RecordPurchase {
		card: card("b"),
		purchase: Purchase {
			rest: Some(PaidAnotherWay {
				id: txn("4-chk"),
				account: books_chk(),
				amount: cents(1_500),
			}),
			..purchase("4", "2027-03-04", 6_500, "groceries")
		},
	});
	assert_eq!(gift_cards(books), 12_500);

	books.enter("c", "5", "2027-03-05", -4_000, Some("dining"));
	assert_eq!(gift_cards(books), 8_500);
	books.enter("c", "6", "2027-03-06", 1_200, Some("dining"));
	assert_eq!(books.moved(), ["dining > gift-cards 1200"]);
	assert_eq!(gift_cards(books), 9_700);
	books.enter("a", "7", "2027-03-07", -2_160, Some("books"));
	assert_eq!(gift_cards(books), 7_540);
	books.move_money("8", "a", CHK, "2027-03-08", 340);
	assert_eq!(books.moved(), ["gift-cards > to-budget 340"]);
	assert_eq!(gift_cards(books), 7_200);
}

pub fn check_march(books: &Books) {
	let balances = [CHK, "a", "b", "c"].map(|account| books.balance(account));
	assert_eq!(balances, [88_245, 0, 0, 7_200]);
	assert_eq!(books.net_worth(TODAY), 95_445);
	assert_eq!(books.month(MARCH), (5_000, 12_055, -7_055));
	assert_eq!(books.to_budget(MARCH), 10_340);
	let envelopes = [GIFT, "groceries", "dining", "books", "bank-fees"]
		.map(|envelope| books.available(MARCH, envelope));
	assert_eq!(envelopes, [7_200, 57_905, 20_000, 0, 0]);
	assert_eq!(
		books.to_budget(MARCH) + envelopes.iter().sum::<i64>(),
		95_445
	);
	let budgeted =
		[GIFT, "groceries", "dining", "books"].map(|envelope| books.budgeted(MARCH, envelope));
	assert_eq!(budgeted, [7_200, 5_000, 2_800, 2_160], "WAL-8's proof");
}

#[test]
fn the_march_table() {
	let mut books = household(TODAY);
	march(&mut books);
	books.put_away("a");
	books.put_away("b");
	assert_eq!(books.moved(), [""; 0]);
	check_march(&books);
}

#[test]
fn gc_x1_a_late_refund_brings_the_card_back() {
	let mut books = household("2027-04-30");
	march(&mut books);
	books.put_away("b");
	let march_before = books.month(MARCH);
	books.enter("b", "late", "2027-04-10", 2_000, Some("groceries"));
	assert_eq!(books.session.card_effects().brought_back.len(), 1);
	assert!(books.face("b").put_away.is_none());
	assert_eq!(books.balance("b"), 2_000);
	assert_eq!(books.month("2027-04"), (0, -2_000, 2_000));
	assert_eq!(books.moved(), ["groceries > gift-cards 2000"]);
	assert_eq!(books.month(MARCH), march_before);
}

#[test]
fn gc_x2_a_card_bought_on_credit_is_one_expense() {
	let mut books = household(TODAY);
	books.account(VISA, NewAccountKind::CreditCard);
	let source = LoadSource::Bought {
		paid_from: veritas_domain::AccountId::new(VISA),
		fee: None,
		budget_from: Some(Envelope::ToBudget),
	};
	let load = books.load(5_000, "2027-02-10", source);
	books.loaded(CardKind::Gift, "d", load, existing(GIFT), true);
	books.enter(VISA, "fuel", "2027-03-02", -3_000, Some("fuel"));
	books.move_money("pay", CHK, VISA, "2027-03-20", 8_000);
	books.enter("d", "meal", "2027-03-21", -5_000, Some("dining"));
	assert_eq!(books.month(MARCH).1, 8_000);
	assert_eq!(books.month("2027-02").1, 0);
}

#[test]
fn gc_x3_a_discounted_card_costs_what_was_paid() {
	let mut books = household(TODAY);
	let source = bought(None, Some(Envelope::ToBudget));
	let load = books.load(4_500, "2027-03-01", source);
	books.loaded(CardKind::Gift, "e", load, existing(GIFT), true);
	let bonus = books.load(500, "2027-03-01", LoadSource::Rewards { category: None });
	books.run(WalletCommand::AddMoney {
		card: card("e"),
		row: txn("bonus"),
		load: bonus,
	});
	books.enter("e", "food", "2027-03-02", -5_000, Some("groceries"));
	assert_eq!(books.month(MARCH).1, 4_500);
	assert_eq!(books.balance("e"), 0);
}

#[test]
fn gc_x4_a_card_bought_to_give_is_an_expense() {
	let mut books = household(TODAY);
	books.enter(CHK, "gift", "2027-03-01", -5_000, Some("gifts"));
	assert_eq!(books.month(MARCH).1, 5_000);
	assert!(books.page().cards.is_empty());
}

#[test]
fn gc_x5_a_purchase_bigger_than_the_card() {
	let mut books = household(TODAY);
	books.gift("g", 1_000, "2027-03-01");
	let before = books.data().clone();
	books.run(WalletCommand::RecordPurchase {
		card: card("g"),
		purchase: purchase("big", "2027-03-02", 1_200, "dining"),
	});
	assert_eq!(books.balance("g"), -200);
	assert_eq!(books.moved(), ["gift-cards > dining 1000"]);
	assert!(!books.face("g").offer_put_away);
	books.check_undo(&before);

	books.session.undo().unwrap();
	books.run(WalletCommand::RecordPurchase {
		card: card("g"),
		purchase: Purchase {
			rest: Some(PaidAnotherWay {
				id: txn("rest"),
				account: books_chk(),
				amount: cents(200),
			}),
			..purchase("big-2", "2027-03-02", 1_200, "dining")
		},
	});
	assert_eq!(books.balance("g"), 0);
	assert_eq!(books.row("rest").amount, cents(-200));
	assert!(books.face("g").offer_put_away);
	books.check_undo(&before);
}

#[test]
fn gc_x6_a_fee_then_a_write_off() {
	let mut books = household(TODAY);
	books.gift("g", 2_500, "2027-03-01");
	books.enter("g", "fee", "2027-03-02", -300, Some("bank-fees"));
	books.says("g", "gone", 0);
	assert_eq!(books.row("gone").amount, cents(-2_200));
	assert_eq!(books.month(MARCH).1, 2_500);
	assert_eq!(books.available(MARCH, GIFT), 0);
}

#[test]
fn gc_x7_a_foreign_card_books_the_difference_when_empty() {
	let mut books = household(TODAY);
	let load = books.load(5_400, "2027-03-01", income("presents"));
	books.loaded(CardKind::Gift, "f", load, existing(GIFT), true);
	books.enter("f", "one", "2027-03-02", -3_200, Some("dining"));
	books.enter("f", "two", "2027-03-03", -2_100, Some("dining"));
	books.says("f", "three", 0);
	assert_eq!(books.row("three").amount, cents(-100));
	assert_eq!(books.month(MARCH).1, 5_400);
}

#[test]
fn gc_x8_the_card_envelope_is_the_spending_envelope() {
	let mut books = household(TODAY);
	let load = books.load(5_000, "2027-03-01", income("presents"));
	books.loaded(CardKind::Gift, "g", load, existing("groceries"), true);
	books.enter("g", "food", "2027-03-02", -5_000, Some("groceries"));
	assert_eq!(books.budgeted(MARCH, "groceries"), 5_000);
	assert_eq!(books.available(MARCH, "groceries"), 59_405);
	assert_eq!(books.recorded("food"), Some(0));
}

#[test]
fn gc_x9_no_card_envelope() {
	let mut books = household(TODAY);
	let load = books.load(5_000, "2027-03-01", income("presents"));
	books.loaded(CardKind::Gift, "g", load, CardEnvelope::None, true);
	assert_eq!(books.to_budget(MARCH), 25_000);
	books.enter("g", "meal", "2027-03-02", -5_000, Some("dining"));
	assert_eq!(books.moved(), [""; 0]);
	assert_eq!(books.available(MARCH, "dining"), 15_000);
	assert!(books.data().card_moves.is_empty());
}

#[test]
fn gc_x10_only_what_the_envelope_has_moves() {
	let mut books = household(TODAY);
	books.gift("g", 5_000, "2027-03-01");
	books.move_budget(MARCH, 2_000, GIFT, "groceries");
	books.enter("g", "meal", "2027-03-02", -4_000, Some("dining"));
	assert_eq!(books.moved(), ["gift-cards > dining 3000"]);
	assert_eq!(
		books.session.card_effects().set_asides[0].asked,
		cents(4_000),
		"so the entry can say it was less than the row"
	);
}

#[test]
fn gc_x11_deleting_a_purchase_takes_its_budget_back() {
	let mut books = household(TODAY);
	books.gift("c", 10_000, "2027-03-01");
	let empty = books.data().clone();
	books.enter("c", "5", "2027-03-05", -4_000, Some("dining"));
	let before = books.data().clone();
	books.delete("5");
	assert_eq!(books.balance("c"), 10_000);
	assert_eq!(books.budgeted(MARCH, GIFT), 10_000);
	assert_eq!(books.budgeted(MARCH, "dining"), 0);
	assert_eq!(books.data().card_moves, empty.card_moves);
	books.check_undo(&before);
}

#[test]
fn gc_x12_employer_value_on_a_paycheck_split_counts_once() {
	let mut books = household(TODAY);
	books.stored(CardKind::Gift, "g", 0, "2027-03-01", GIFT);
	let mut to_card = line(-2_500, None);
	to_card.payee = Some(books.to("g"));
	books.split(
		CHK,
		"pay",
		"2027-03-15",
		vec![
			line(102_500, Some("pay")),
			line(-20_000, Some("taxes")),
			to_card,
		],
	);
	assert_eq!(books.row("pay").amount, cents(80_000));
	assert_eq!(books.balance("g"), 2_500);
	assert_eq!(books.month(MARCH), (102_500, 20_000, 82_500));
	assert_eq!(books.available(MARCH, GIFT), 2_500);
}

#[test]
fn gc_x13_putting_a_card_away_changes_no_report() {
	let mut books = household(TODAY);
	march(&mut books);
	check_march(&books);
	books.put_away("a");
	check_march(&books);
}

#[test]
fn gc_x14_a_split_takes_its_lines_in_order() {
	let mut books = household(TODAY);
	books.gift("g", 5_000, "2027-03-01");
	books.split(
		"g",
		"s",
		"2027-03-02",
		vec![line(-3_000, Some("dining")), line(-1_500, Some("books"))],
	);
	assert_eq!(
		books.moved(),
		["gift-cards > dining 3000", "gift-cards > books 1500"]
	);
	assert_eq!(books.balance("g"), 500);
	assert_eq!(books.available(MARCH, GIFT), 500);
}

#[test]
fn gc_x14_the_first_line_is_served_first_when_it_runs_short() {
	let mut books = household(TODAY);
	books.gift("g", 4_000, "2027-03-01");
	books.split(
		"g",
		"s",
		"2027-03-02",
		vec![line(-3_000, Some("dining")), line(-1_500, Some("books"))],
	);
	assert_eq!(
		books.moved(),
		["gift-cards > dining 3000", "gift-cards > books 1000"]
	);
}

#[test]
fn gc_x15_a_past_month_never_leaves_a_later_one_short() {
	let mut books = household(TODAY);
	books.gift("g", 5_000, "2027-02-05");
	books.move_budget(MARCH, 3_000, GIFT, "groceries");
	books.enter("g", "meal", "2027-02-10", -4_000, Some("dining"));
	assert_eq!(books.moved(), ["gift-cards > dining 2000"]);
	assert_eq!(books.budgeted("2027-02", "dining"), 22_000);
	assert_eq!(books.available("2027-02", GIFT), 3_000);
	assert_eq!(books.available(MARCH, GIFT), 0);
}

#[test]
fn gc_x16_a_purchase_before_the_set_aside_moves_nothing() {
	let mut books = household(TODAY);
	books.gift("g", 5_000, "2027-02-05");
	books.enter("g", "meal", "2027-01-20", -4_000, Some("dining"));
	assert_eq!(books.budgeted("2027-01", GIFT), 0);
	assert_eq!(books.recorded("meal"), Some(0));
}

#[test]
fn gc_x17_editing_later_runs_it_again() {
	let mut books = household(TODAY);
	books.gift("g", 5_000, "2027-03-01");
	books.enter("g", "row", "2027-03-02", -4_000, Some("dining"));
	let before = books.data().clone();
	books.edit("row", |row| {
		row.amount = cents(-2_500);
		row.category = Some(cat("groceries"));
	});
	assert_eq!(books.budgeted(MARCH, "dining"), 0);
	assert_eq!(books.budgeted(MARCH, "groceries"), 2_500);
	assert_eq!(books.budgeted(MARCH, GIFT), 2_500);
	assert_eq!(books.recorded("row"), Some(-2_500));
	books.check_undo(&before);
}

#[test]
fn gc_x18_never_more_than_the_card_holds() {
	let mut books = household(TODAY);
	books.gift("g", 1_000, "2027-03-01");
	books.move_budget(MARCH, 4_000, "groceries", GIFT);
	books.enter("g", "big", "2027-03-02", -1_200, Some("dining"));
	assert_eq!(books.moved(), ["gift-cards > dining 1000"]);
	assert_eq!(books.balance("g"), -200);
}

/// A rule that files every row in Dining, as Actual stores it.
pub fn rule(books: &mut Books, id: &str, conditions: &str, actions: &str) {
	books.write(|_| {
		Ok(vec![Row::Rule(veritas_domain::Rule {
			id: RuleId::new(id),
			stage: RuleStage::Default,
			conditions_op: veritas_domain::ConditionsOp::And,
			conditions_json: conditions.to_owned(),
			actions_json: actions.to_owned(),
			tombstone: false,
		})])
	});
}

const SPENT: &str = r#"[{"op":"lt","field":"amount","value":0,"type":"number"}]"#;

pub fn dining_rule(books: &mut Books) {
	let to_dining = r#"[{"op":"set","field":"category","value":"dining","type":"id"}]"#;
	rule(books, "to-dining", SPENT, to_dining);
}

#[test]
fn a_preview_names_the_envelope_a_rule_picks() {
	let mut books = household(TODAY);
	books.gift("g", 5_000, "2027-03-01");
	let written = |books: &mut Books, rest: Option<i64>| {
		let command = WalletCommand::RecordPurchase {
			card: card("g"),
			purchase: Purchase {
				category: None,
				rest: rest.map(|amount| PaidAnotherWay {
					id: txn("rest"),
					account: books_chk(),
					amount: cents(amount),
				}),
				..purchase("lunch", TODAY, 600, "dining")
			},
		};
		let today = books.session.today();
		let preview = books.session.card_preview(&command, today).unwrap();
		preview
			.written
			.into_iter()
			.map(|row| {
				let account = row.account.to_string();
				(account, row.amount.minor(), row.envelopes)
			})
			.collect::<Vec<_>>()
	};
	let g = books.acct("g").to_string();
	let row = |account: &str, amount, envelopes: &[Option<&str>]| {
		let envelopes: Vec<_> = envelopes.iter().map(|id| id.map(cat)).collect();
		(account.to_owned(), amount, envelopes)
	};
	assert_eq!(written(&mut books, None), [row(&g, -600, &[None])]);
	dining_rule(&mut books);
	let dining = [Some("dining")];
	assert_eq!(written(&mut books, None), [row(&g, -600, &dining)]);
	assert_eq!(
		written(&mut books, Some(200)),
		[row(&g, -400, &dining), row(CHK, -200, &dining)]
	);

	let on_checking = r#"[{"op":"is","field":"account","value":"chk","type":"id"}]"#;
	let to_fun = r#"[{"op":"set","field":"category","value":"fun","type":"id"}]"#;
	rule(&mut books, "z-checking", on_checking, to_fun);
	assert_eq!(
		written(&mut books, Some(200)),
		[row(&g, -400, &dining), row(CHK, -200, &[Some("fun")])],
		"each payer runs the rules by itself"
	);

	let splits = r#"[
		{"op":"set-split-amount","value":-250,"options":{"splitIndex":1,"method":"fixed-amount"}},
		{"op":"set","field":"category","value":"groceries","type":"id","options":{"splitIndex":1}},
		{"op":"set-split-amount","value":null,"options":{"splitIndex":2,"method":"remainder"}}
	]"#;
	rule(&mut books, "to-dining", SPENT, splits);
	assert_eq!(
		written(&mut books, None),
		[row(&g, -600, &[Some("groceries"), None])],
		"a split says where its lines go"
	);
}

pub fn bank_file(
	books: &Books,
	account: &str,
	rows: &[(&str, &str, &str)],
) -> veritas_session::import::TransactionImport {
	let body: String = rows
		.iter()
		.map(|(id, posted, amount)| {
			format!(
				"<STMTTRN><TRNTYPE>DEBIT<DTPOSTED>{posted}<TRNAMT>{amount}<FITID>{id}<NAME>Shop {id}</STMTTRN>"
			)
		})
		.collect();
	let file = format!(
		"OFXHEADER:100\nDATA:OFXSGML\nVERSION:102\n\n<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>USD<BANKACCTFROM><BANKID>1<ACCTID>2<ACCTTYPE>CHECKING</BANKACCTFROM><BANKTRANLIST>{body}</BANKTRANLIST></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>"
	);
	veritas_session::import::TransactionImport {
		bytes: file.into_bytes(),
		file_name: "card.ofx".to_owned(),
		account: books.acct(account),
		statement: 0,
		options: veritas_providers::ImportOptions::default(),
		choices: Vec::new(),
		mark_cleared: false,
		confirm_currency: true,
		today: books.session.today(),
		now_ms: 1_000.0,
		batch: "batch".to_owned(),
		value: None,
		cancel: veritas_session::CancelToken::default(),
	}
}

pub fn import(books: &mut Books, account: &str, rows: &[(&str, &str, &str)]) {
	let import = bank_file(books, account, rows);
	books.session.perform(&import).unwrap();
}

#[test]
fn gc_x19_an_import_runs_by_date_after_its_rules() {
	let mut books = household(TODAY);
	books.gift("g", 5_000, "2027-03-01");
	dining_rule(&mut books);
	let before = books.data().clone();
	import(
		&mut books,
		"g",
		&[
			("late", "20270303", "-30.00"),
			("early", "20270302", "-30.00"),
		],
	);
	assert_eq!(
		books.moved(),
		["gift-cards > dining 3000", "gift-cards > dining 2000"]
	);
	let on = |date: &str| -> &Transaction {
		books
			.data()
			.transactions
			.values()
			.find(|row| row.date == day(date) && row.account == books.acct("g"))
			.unwrap()
	};
	assert_eq!(
		books.recorded(on("2027-03-02").id.as_str()),
		Some(-3_000),
		"March 2 comes first whatever the file says"
	);
	assert_eq!(books.balance("g"), -1_000);
	books.check_undo(&before);
}

#[test]
fn gc_x20_budget_moved_by_hand_leaves_a_record_of_nothing() {
	let mut books = household(TODAY);
	books.gift("g", 5_000, "2027-03-01");
	books.move_budget(MARCH, 5_000, GIFT, "groceries");
	books.enter("g", "meal", "2027-03-02", -4_000, Some("dining"));
	assert_eq!(books.recorded("meal"), Some(0));
	assert_eq!(books.budgeted(MARCH, "dining"), 0);
	books.move_budget(MARCH, 5_000, "groceries", GIFT);
	books.edit("meal", |row| row.amount = cents(-3_000));
	assert_eq!(
		books.recorded("meal"),
		Some(-3_000),
		"an edit runs it again"
	);
}

#[test]
fn gc_x21_with_following_off_only_loads_are_set_aside() {
	let mut books = household(TODAY);
	let load = books.load(5_000, "2027-03-01", income("presents"));
	books.loaded(CardKind::Gift, "g", load, existing(GIFT), false);
	assert_eq!(books.available(MARCH, GIFT), 5_000);
	books.enter("g", "meal", "2027-03-02", -2_000, Some("dining"));
	assert_eq!(books.available(MARCH, GIFT), 5_000);
	assert_eq!(books.recorded("meal"), None);
	books.move_money("out", "g", CHK, "2027-03-03", 3_000);
	assert_eq!(
		books.moved(),
		["gift-cards > to-budget 3000"],
		"a cash-out still carries the budget (GC-2.1)"
	);
}

pub fn change_envelope(books: &mut Books, id: &str, envelope: CardEnvelope) {
	books.run(WalletCommand::EditCard {
		card: card(id),
		edit: CardEdit {
			name: format!("{id} card"),
			look: look(),
			expiry: None,
			printed: Printed::default(),
			envelope,
			follows_purchases: true,
		},
	});
}

#[test]
fn gc_x22_changing_the_envelope_takes_the_budget_along() {
	let mut books = household(TODAY);
	books.gift("g", 3_000, "2027-02-10");
	let before = books.data().clone();
	change_envelope(&mut books, "g", existing("dining"));
	assert_eq!(books.budgeted(MARCH, GIFT), -3_000, "in the current month");
	assert_eq!(books.available(MARCH, "dining"), 23_000);
	assert_eq!(books.data().card_moves, before.card_moves);
	books.check_undo(&before);

	change_envelope(&mut books, "g", CardEnvelope::None);
	assert_eq!(books.available(MARCH, "dining"), 20_000);
	assert_eq!(books.to_budget(MARCH), 20_000 + 3_000);
	change_envelope(&mut books, "g", CardEnvelope::GiftCards);
	assert_eq!(books.available(MARCH, GIFT), 3_000);
	assert_eq!(books.to_budget(MARCH), 20_000);
}

/// GC-2.8 with rows after today: only what is on the card now and still will
/// be goes along.
#[test]
fn changing_the_envelope_leaves_what_later_rows_have_spoken_for() {
	let mut books = household(TODAY);
	books.gift("a", 5_000, "2027-03-01");
	books.gift("b", 5_000, "2027-03-01");
	books.enter("a", "later", "2027-04-20", -4_000, None);
	change_envelope(&mut books, "a", existing("fun"));
	assert_eq!(books.available(MARCH, "fun"), 1_000);
	assert_eq!(books.available(MARCH, GIFT), 9_000, "b's is still there");

	books.enter("b", "coming", "2027-04-20", 2_000, None);
	change_envelope(&mut books, "b", existing("fun"));
	assert_eq!(books.available(MARCH, "fun"), 6_000, "not the later load");
}

#[test]
fn a_hidden_or_archived_envelope_gives_up_what_it_holds() {
	let put_out_of_sight = |books: &mut Books, hide: bool| {
		books.write(|data| {
			if hide {
				categories::set_category_hidden(data, &cat(GIFT), true)
			} else {
				categories::archive_category(data, &cat(GIFT), day(TODAY))
			}
		});
	};
	for hide in [true, false] {
		let mut books = household(TODAY);
		books.gift("g", 3_000, "2027-03-01");
		let to_budget = books.to_budget(MARCH);
		put_out_of_sight(&mut books, hide);
		let preview = |books: &Books, envelope: &str| {
			envelope_change(
				books.data(),
				&books.sheet(),
				&card("g"),
				Some(&cat(envelope)),
			)
			.unwrap()
			.map(|moved| (moved.from, moved.to, moved.amount))
		};
		let fun = Envelope::Category(cat("fun"));
		assert_eq!(preview(&books, GIFT), None, "left as it is, nothing moves");
		assert_eq!(
			preview(&books, "fun"),
			Some((Envelope::Category(cat(GIFT)), fun.clone(), cents(3_000)))
		);
		change_envelope(&mut books, "g", existing("fun"));
		assert_eq!(books.available(MARCH, "fun"), 3_000);
		assert_eq!(books.available(MARCH, GIFT), 0);
		assert_eq!(books.to_budget(MARCH), to_budget);

		// With nothing in it, it counts as To Budget.
		let mut books = household(TODAY);
		books.gift("g", 3_000, "2027-03-01");
		books.budget(MARCH, GIFT, 0);
		put_out_of_sight(&mut books, hide);
		let to_budget = books.to_budget(MARCH);
		assert_eq!(
			preview(&books, "fun"),
			Some((Envelope::ToBudget, fun, cents(3_000)))
		);
		change_envelope(&mut books, "g", existing("fun"));
		assert_eq!(books.available(MARCH, "fun"), 3_000);
		assert_eq!(books.to_budget(MARCH), to_budget - 3_000);
	}
}

#[test]
fn a_balance_update_reads_today_and_leaves_later_rows_alone() {
	let mut books = household(TODAY);
	books.gift("g", 5_000, "2027-03-01");
	books.enter("g", "later", "2027-04-20", -1_000, Some("dining"));
	books.run(WalletCommand::UpdateBalance {
		card: card("g"),
		row: txn("update"),
		says: cents(4_500),
		seen: cents(5_000),
		category: None,
	});
	let row = books.row("update");
	assert_eq!((row.amount, row.date), (cents(-500), day(TODAY)));
	assert!(row.cleared);
	assert_eq!(books.balance("g"), 3_500);
	assert_eq!(books.row("later").amount, cents(-1_000));
}

#[test]
fn gc_x23_with_no_picker_to_budget_pays_and_may_go_below_zero() {
	let mut books = household(TODAY);
	books.stored(CardKind::Gift, "g", 0, "2027-03-01", GIFT);
	books.budget(MARCH, "food", 18_000);
	assert_eq!(books.to_budget(MARCH), 2_000);
	books.move_money("load", CHK, "g", "2027-03-02", 5_000);
	assert_eq!(books.to_budget(MARCH), -3_000);
	assert_eq!(books.available(MARCH, GIFT), 5_000);
}

/// GC-2.2: only a save that lowers To Budget is told about it, in the month it
/// leaves lowest.
#[test]
fn a_preview_says_when_the_save_leaves_to_budget_below_zero() {
	let mut books = household("2027-04-30");
	books.stored(CardKind::Gift, "g", 0, "2027-03-01", GIFT);
	books.budget(MARCH, "food", 14_000);
	books.budget("2027-04", "food", 3_000);
	assert_eq!(
		(books.to_budget(MARCH), books.to_budget("2027-04")),
		(6_000, 3_000)
	);
	let short = |books: &mut Books, amount, date: &str, source| {
		let command = WalletCommand::AddMoney {
			card: card("g"),
			row: txn("load"),
			load: books.load(amount, date, source),
		};
		let today = books.session.today();
		books
			.session
			.card_preview(&command, today)
			.unwrap()
			.to_budget_short
			.map(|short| (short.month, short.to_budget.minor()))
	};
	let mine = || bought(None, Some(Envelope::ToBudget));
	assert_eq!(short(&mut books, 3_000, "2027-03-02", mine()), None);
	let april = Some((ym("2027-04"), -1_000));
	assert_eq!(short(&mut books, 4_000, "2027-03-02", mine()), april);
	assert_eq!(short(&mut books, 4_000, "2027-04-02", mine()), april);

	books.budget("2027-04", "food", 8_000);
	assert_eq!(books.to_budget("2027-04"), -2_000);
	assert_eq!(
		short(&mut books, 4_000, "2027-04-02", income("presents")),
		None
	);
	assert_eq!(
		short(&mut books, 100, "2027-04-02", mine()),
		Some((ym("2027-04"), -2_100))
	);
}

#[test]
fn gc_x24_a_gift_taken_back() {
	let mut books = household(TODAY);
	books.gift("g", 5_000, "2027-03-01");
	let to_budget = books.to_budget(MARCH);
	books.enter("g", "back", "2027-03-02", -5_000, Some("presents"));
	assert_eq!(books.moved(), ["gift-cards > to-budget 5000"]);
	assert_eq!(books.to_budget(MARCH), to_budget);
}

#[test]
fn gc_x25_a_row_moved_to_another_card() {
	let mut books = household(TODAY);
	books.gift("j", 5_000, "2027-03-01");
	books.stored(CardKind::Gift, "k", 5_000, "2027-03-01", "fun");
	books.enter("j", "meal", "2027-03-02", -4_000, Some("dining"));
	let before = books.data().clone();
	let k = books.acct("k");
	books.edit("meal", |row| row.account = k.clone());
	assert_eq!((books.balance("j"), books.balance("k")), (5_000, 1_000));
	assert_eq!(books.available(MARCH, GIFT), 5_000);
	assert_eq!(books.available(MARCH, "fun"), 1_000);
	assert_eq!(books.budgeted(MARCH, "dining"), 4_000);
	books.check_undo(&before);
}

#[test]
fn gc_x46_a_purchase_moved_onto_a_card_with_an_envelope() {
	for from in ["bare", CHK] {
		let mut books = household(TODAY);
		books.stored(CardKind::Gift, "bare", 5_000, "2027-03-01", "");
		books.gift("g", 5_000, "2027-03-01");
		books.budget(MARCH, "dining", 20_000);
		books.enter(from, "meal", "2027-03-02", -2_000, Some("dining"));
		assert_eq!(books.moved(), [""; 0]);
		assert_eq!(books.recorded("meal"), None);

		let (home, g) = (books.acct(from), books.acct("g"));
		let left = |books: &Books| {
			(
				books.available(MARCH, GIFT),
				books.budgeted(MARCH, "dining"),
			)
		};
		for _ in 0..2 {
			let before = books.data().clone();
			books.edit("meal", |row| row.account = g.clone());
			assert_eq!(books.moved(), ["gift-cards > dining 2000"], "from {from}");
			assert_eq!(books.recorded("meal"), Some(-2_000));
			assert_eq!(left(&books), (3_000, 22_000));
			books.check_undo(&before);

			let before = books.data().clone();
			books.edit("meal", |row| row.account = home.clone());
			assert_eq!(books.moved(), ["dining > gift-cards 2000"], "to {from}");
			assert_eq!(books.recorded("meal"), None);
			assert_eq!(left(&books), (5_000, 20_000));
			books.check_undo(&before);
		}

		books.edit("meal", |row| {
			row.account = g.clone();
			row.category = None;
			row.splits = vec![line(-1_200, Some("dining")), line(-800, Some("books"))];
		});
		assert_eq!(
			books.moved(),
			["gift-cards > dining 1200", "gift-cards > books 800"],
			"split and moved in one edit"
		);
	}
}

fn card_side(books: &Books, id: &str) -> String {
	let leg = books.data().transactions[&txn(id)].transfer.clone();
	leg.unwrap().to_string()
}

#[test]
fn gc_x47_a_load_moved_onto_a_card_with_an_envelope() {
	let mut books = household(TODAY);
	books.stored(CardKind::Gift, "bare", 0, "2027-03-01", "");
	books.gift("g", 0, "2027-03-01");
	books.move_money("load", CHK, "bare", "2027-03-02", 3_000);
	assert_eq!(books.moved(), [""; 0]);
	let side = card_side(&books, "load");
	let (bare, g) = (books.acct("bare"), books.acct("g"));
	let before = books.data().clone();
	books.edit(&side, |row| row.account = g.clone());
	assert_eq!(books.moved(), ["to-budget > gift-cards 3000"]);
	assert_eq!(books.recorded(&side), Some(3_000));
	books.check_undo(&before);
	books.edit(&side, |row| row.account = bare.clone());
	assert_eq!(books.moved(), ["gift-cards > to-budget 3000"]);
	assert_eq!(books.recorded(&side), None);
	assert_eq!(books.available(MARCH, GIFT), 0);
}

#[test]
fn gc_x48_a_row_with_no_record_moved_within_one_envelope() {
	let mut books = household(TODAY);
	books.account("old", NewAccountKind::Cash);
	books.move_money("load", CHK, "old", "2027-03-02", 3_000);
	books.run(WalletCommand::AddCard(veritas_session::wallet::NewCard {
		id: card("old-card"),
		name: String::new(),
		look: look(),
		expiry: None,
		body: veritas_session::wallet::NewCardBody::ExistingAccount {
			kind: CardKind::Gift,
			account: veritas_domain::AccountId::new("old"),
			envelope: existing(GIFT),
			follows_purchases: true,
		},
	}));
	books.budget(MARCH, GIFT, 3_000);
	books.gift("g", 0, "2027-03-01");
	let (side, g) = (card_side(&books, "load"), books.acct("g"));
	books.edit(&side, |row| row.account = g.clone());
	assert_eq!(books.balance("g"), 3_000);
	assert_eq!(books.moved(), [""; 0]);
	assert_eq!(books.recorded(&side), None);
	assert_eq!(books.available(MARCH, GIFT), 3_000);
}

#[test]
fn gc_x26_one_envelope_between_two_cards() {
	let mut books = household(TODAY);
	let load = books.load(3_000, "2027-03-01", income("presents"));
	books.loaded(CardKind::Gift, "bare", load, CardEnvelope::None, true);
	books.stored(CardKind::Gift, "g", 0, "2027-03-01", GIFT);
	books.move_money("there", "bare", "g", "2027-03-02", 3_000);
	assert_eq!(books.moved(), ["to-budget > gift-cards 3000"]);
	assert_eq!(books.data().card_moves.len(), 1, "one record for the pair");
	books.move_money("back", "g", "bare", "2027-03-03", 3_000);
	assert_eq!(books.moved(), ["gift-cards > to-budget 3000"]);
	assert_eq!(books.data().card_moves.len(), 2);
}

#[test]
fn gc_x27_recategorizing_in_bulk_ignores_the_order_given() {
	for order in [["first", "second"], ["second", "first"]] {
		let mut books = household(TODAY);
		books.gift("g", 5_000, "2027-03-01");
		books.enter("g", "first", "2027-03-02", -3_000, Some("dining"));
		books.enter("g", "second", "2027-03-03", -3_000, Some("dining"));
		assert_eq!(books.budgeted(MARCH, "dining"), 5_000);
		let before = books.data().clone();
		books.write(|data| {
			Ok(order
				.iter()
				.map(|id| {
					Row::Transaction(Transaction {
						category: Some(cat("books")),
						..data.transactions[&txn(id)].clone()
					})
				})
				.collect())
		});
		assert_eq!(books.budgeted(MARCH, "dining"), 0);
		assert_eq!(books.budgeted(MARCH, "books"), 5_000);
		assert_eq!(books.recorded("first"), Some(-3_000));
		assert_eq!(books.recorded("second"), Some(-2_000));
		books.check_undo(&before);
	}
}

#[test]
fn gc_x28_a_deleted_envelope_is_read_through_its_mapping() {
	let mut books = household(TODAY);
	books.gift("g", 5_000, "2027-03-01");
	books.enter("g", "meal", "2027-03-02", -4_000, Some("dining"));
	let months = books.sheet().months().to_vec();
	books.write(move |data| {
		veritas_session::categories::delete_category_moving_history(
			data,
			&months,
			&cat("dining"),
			&cat("food"),
		)
	});
	let food = books.budgeted(MARCH, "food");
	let gift = books.budgeted(MARCH, GIFT);
	books.delete("meal");
	assert_eq!(books.budgeted(MARCH, "food"), food - 4_000);
	assert_eq!(books.budgeted(MARCH, GIFT), gift + 4_000);
}

#[test]
fn gc_x29_splitting_a_row() {
	let split = |books: &mut Books| {
		books.edit("row", |row| {
			row.category = None;
			row.splits = vec![line(-3_000, Some("dining")), line(-2_000, Some("books"))];
		});
	};
	let mut never_filed = household(TODAY);
	never_filed.gift("g", 5_000, "2027-03-01");
	never_filed.enter("g", "row", "2027-03-02", -5_000, None);
	split(&mut never_filed);
	assert_eq!(
		never_filed.moved(),
		["gift-cards > dining 3000", "gift-cards > books 2000"]
	);

	// Filed before the account became a card, so it has no record.
	let mut history = household(TODAY);
	history.account("old", NewAccountKind::Cash);
	history.enter("old", "opening-2", "2027-03-01", 10_000, Some("presents"));
	history.enter("old", "row", "2027-03-02", -5_000, Some("food"));
	history.run(WalletCommand::AddCard(veritas_session::wallet::NewCard {
		id: card("old-card"),
		name: String::new(),
		look: look(),
		expiry: None,
		body: veritas_session::wallet::NewCardBody::ExistingAccount {
			kind: CardKind::Gift,
			account: veritas_domain::AccountId::new("old"),
			envelope: existing(GIFT),
			follows_purchases: true,
		},
	}));
	assert_eq!(history.moved(), [""; 0], "WAL-5.3 sets nothing aside");
	history.budget(MARCH, GIFT, 5_000);
	split(&mut history);
	assert_eq!(history.moved(), [""; 0]);
	assert!(history.data().card_moves.is_empty());
}

#[test]
fn gc_x30_deleting_a_purchase_brings_a_used_up_card_back() {
	let mut books = household(TODAY);
	books.gift("g", 4_000, "2027-03-01");
	books.enter("g", "all", "2027-03-02", -4_000, Some("dining"));
	books.put_away("g");
	let before = books.data().clone();
	books.delete("all");
	assert!(books.face("g").put_away.is_none());
	assert_eq!(books.balance("g"), 4_000);
	assert_eq!(books.available(MARCH, GIFT), 4_000);
	books.check_undo(&before);
}

#[test]
fn gc_x31_a_note_or_a_check_mark_is_not_a_change() {
	let mut books = household(TODAY);
	books.gift("g", 4_000, "2027-03-01");
	books.enter("g", "row", "2027-03-02", -1_000, Some("dining"));
	// Budget moved by hand, so running the rule again would show.
	books.move_budget(MARCH, 3_000, GIFT, "groceries");
	let before = books.data().clone();
	books.edit("row", |row| row.notes = Some("with Sam".to_owned()));
	books.write(|data| transactions::set_cleared(data, &[txn("row")], true));
	let after = books.data();
	assert_eq!(after.budget_cells, before.budget_cells);
	assert_eq!(after.notes, before.notes);
	assert_eq!(after.card_moves, before.card_moves);
}
