//! docs/finance/import-export.md EXP-6.4: Actual makes the edit, the file is
//! imported, and the summary's own steps are followed with Move budget. Every
//! card envelope then holds what its cards hold, and the budget is the one
//! the same edit made in Veritas gives.

use std::collections::BTreeMap;

use serde_json::{Value, json};
use veritas_domain::{BudgetType, CardKind, Category, CategoryId, Row, SplitRole};
use veritas_engine::Envelope;
use veritas_session::transactions::Line;
use veritas_session::wallet::CardRowChange;

use crate::actual::{back_on, oracle};
use crate::books::*;
use crate::gift_examples::existing;
use crate::rule::change_card;

const MARCH: &str = "2027-03";
const TODAY: &str = "2027-03-31";
const DAY: &str = "2027-03-10";

/// Two gift cards share an envelope, one has its own, and budget doesn't
/// follow the last.
fn cards() -> Books {
	let mut books = household(TODAY);
	books.gift("a", 10_000, "2027-03-01");
	books.gift("b", 4_000, "2027-03-01");
	books.stored(CardKind::Gift, "gas", 6_000, "2027-03-01", "fuel");
	let load = veritas_session::wallet::Load::already_had(cents(5_000), day("2027-03-01"));
	books.loaded(CardKind::Gift, "still", load, existing("books"), false);
	books
}

fn edited(books: &mut Books, ops: &[Value]) -> Option<Books> {
	edited_on(TODAY, books, ops)
}

/// The file after `ops` in Actual, imported on `today`.
fn edited_on(today: &str, books: &mut Books, ops: &[Value]) -> Option<Books> {
	let zip = books.root.path().join("export.zip");
	let list = books.root.path().join("ops.json");
	let out = books.root.path().join("edited.zip");
	books.session.export_actual_zip(&zip).unwrap();
	std::fs::write(&list, json!({"version": 1, "ops": ops}).to_string()).unwrap();
	oracle(&[
		"apply".as_ref(),
		zip.as_os_str(),
		list.as_os_str(),
		"--out".as_ref(),
		out.as_os_str(),
	])?;
	Some(back_on(today, &out))
}

/// The summary's steps, as `from > to amount`.
fn steps(books: &Books) -> Vec<String> {
	let name = |envelope: &Envelope| match envelope {
		Envelope::ToBudget => "to-budget".to_owned(),
		Envelope::Category(id) => id.to_string(),
	};
	let mut steps: Vec<String> = books
		.session
		.card_rows_edited_in_actual()
		.iter()
		.map(|edit| {
			format!(
				"{} > {} {}",
				name(&edit.to_move.from),
				name(&edit.to_move.to),
				edit.to_move.amount.minor()
			)
		})
		.collect();
	steps.sort();
	steps
}

fn follow(books: &mut Books) {
	for edit in books.session.card_rows_edited_in_actual().to_vec() {
		let month = edit.to_move.month.to_string();
		let amount = edit.to_move.amount.minor();
		for (envelope, change) in [(&edit.to_move.from, -amount), (&edit.to_move.to, amount)] {
			if let Envelope::Category(id) = envelope {
				let now = books.budgeted(&month, id.as_str());
				books.budget(&month, id.as_str(), now + change);
			}
		}
	}
}

fn check_card_envelopes(books: &Books, what: &str) {
	let mut on_cards: BTreeMap<CategoryId, i64> = BTreeMap::new();
	for card in books.data().cards.values() {
		if let (Some(envelope), Some(account), true) =
			(&card.envelope, &card.account, card.follows_purchases)
		{
			*on_cards.entry(envelope.clone()).or_default() += books.balance(account.as_str());
		}
	}
	for (envelope, held) in on_cards {
		assert_eq!(
			books.available(MARCH, envelope.as_str()),
			held,
			"{what}: {envelope}"
		);
	}
}

struct Case {
	what: &'static str,
	before: fn(&mut Books),
	in_actual: fn(&Books) -> Vec<Value>,
	/// The same edit made here, where the app has one.
	here: fn(&mut Books),
	steps: &'static [&'static str],
	/// What each envelope holds once they are followed.
	then: &'static [(&'static str, i64)],
}

fn purchase(books: &mut Books) {
	books.enter("a", "p", DAY, -4_000, Some("dining"));
}

fn update(id: &str, fields: Value) -> Vec<Value> {
	vec![json!({"op": "updateTransaction", "id": id, "fields": fields})]
}

fn line_filed_in(books: &Books, envelope: &str) -> String {
	books
		.data()
		.transactions
		.values()
		.find(|row| row.category == Some(cat(envelope)))
		.unwrap()
		.id
		.to_string()
}

fn ids_of_lines(books: &Books, top: &str) -> Vec<String> {
	let is_line =
		|split: &SplitRole| matches!(split, SplitRole::Child { parent } if parent.as_str() == top);
	books
		.data()
		.transactions
		.values()
		.filter(|row| is_line(&row.split) && !row.tombstone)
		.map(|row| row.id.to_string())
		.collect()
}

fn loaded_row(books: &Books, card: &str) -> String {
	books
		.data()
		.transactions
		.values()
		.find(|row| row.account == books.acct(card) && row.transfer.is_some())
		.unwrap()
		.id
		.to_string()
}

/// Checking pays 5,000 onto a card, and 200 for doing so.
fn paid_with_a_fee(books: &mut Books) {
	let load = Line {
		payee: Some(books.to("a")),
		..line(-5_000, None)
	};
	books.split(CHK, "m", DAY, vec![load, line(-200, Some("bank-fees"))]);
}

fn split_in_two(books: &mut Books) {
	books.edit("p", |row| {
		row.splits = vec![line(-1_000, Some("dining")), line(-3_000, Some("fun"))];
	});
}

fn two_lines() -> Value {
	json!([{"amount": -1_000, "category": "dining"}, {"amount": -3_000, "category": "fun"}])
}

const CASES: &[Case] = &[
	Case {
		what: "deleted",
		before: purchase,
		in_actual: |_| vec![json!({"op": "deleteTransaction", "id": "p"})],
		here: |books| books.delete("p"),
		steps: &["dining > gift-cards 4000"],
		then: &[(GIFT, 14_000), ("dining", 20_000)],
	},
	Case {
		what: "moved to checking",
		before: purchase,
		in_actual: |_| update("p", json!({"account": CHK})),
		here: |books| {
			let to = books.acct(CHK);
			books.edit("p", |row| row.account = to.clone());
		},
		steps: &["dining > gift-cards 4000"],
		then: &[(GIFT, 14_000), ("dining", 16_000)],
	},
	Case {
		what: "split on its card",
		before: purchase,
		in_actual: |_| update("p", json!({"subtransactions": two_lines()})),
		here: split_in_two,
		steps: &["dining > fun 3000"],
		then: &[(GIFT, 10_000), ("dining", 20_000), ("fun", 0)],
	},
	Case {
		what: "split, one line in the card's own envelope",
		before: purchase,
		in_actual: |_| {
			update(
				"p",
				json!({"subtransactions": [
					{"amount": -1_000, "category": "dining"},
					{"amount": -3_000, "category": GIFT},
				]}),
			)
		},
		here: |books| {
			books.edit("p", |row| {
				row.splits = vec![line(-1_000, Some("dining")), line(-3_000, Some(GIFT))];
			});
		},
		steps: &["dining > gift-cards 3000"],
		then: &[(GIFT, 10_000), ("dining", 20_000)],
	},
	Case {
		what: "filed in the card's own envelope, then split",
		before: |books| books.enter("a", "p", DAY, -4_000, Some(GIFT)),
		in_actual: |_| update("p", json!({"subtransactions": two_lines()})),
		here: split_in_two,
		steps: &["gift-cards > dining 1000", "gift-cards > fun 3000"],
		then: &[(GIFT, 10_000), ("dining", 20_000), ("fun", 0)],
	},
	Case {
		what: "split and its amount changed",
		before: purchase,
		in_actual: |_| {
			update(
				"p",
				json!({"amount": -5_000, "subtransactions": [
					{"amount": -2_000, "category": "dining"},
					{"amount": -3_000, "category": "fun"},
				]}),
			)
		},
		here: |books| {
			books.edit("p", |row| {
				row.amount = cents(-5_000);
				row.splits = vec![line(-2_000, Some("dining")), line(-3_000, Some("fun"))];
			});
		},
		steps: &["dining > fun 2000", "gift-cards > fun 1000"],
		then: &[(GIFT, 9_000), ("dining", 20_000), ("fun", 0)],
	},
	Case {
		what: "moved to a card in the same envelope",
		before: purchase,
		in_actual: |books| update("p", json!({"account": books.acct("b").as_str()})),
		here: |books| {
			let to = books.acct("b");
			books.edit("p", |row| row.account = to.clone());
		},
		steps: &[],
		then: &[(GIFT, 10_000), ("dining", 20_000)],
	},
	Case {
		what: "moved to a card in another envelope",
		before: purchase,
		in_actual: |books| update("p", json!({"account": books.acct("gas").as_str()})),
		here: |books| {
			let to = books.acct("gas");
			books.edit("p", |row| row.account = to.clone());
		},
		steps: &["fuel > gift-cards 4000"],
		then: &[(GIFT, 14_000), ("fuel", 2_000), ("dining", 20_000)],
	},
	Case {
		what: "split and moved to a card in another envelope",
		before: purchase,
		in_actual: |books| {
			let mut ops = update("p", json!({"account": books.acct("gas").as_str()}));
			ops.extend(update("p", json!({"subtransactions": two_lines()})));
			ops
		},
		here: |books| {
			let to = books.acct("gas");
			books.edit("p", |row| {
				row.account = to.clone();
				row.splits = vec![line(-1_000, Some("dining")), line(-3_000, Some("fun"))];
			});
		},
		steps: &["dining > fun 3000", "fuel > gift-cards 4000"],
		then: &[
			(GIFT, 14_000),
			("fuel", 2_000),
			("dining", 20_000),
			("fun", 0),
		],
	},
	Case {
		what: "moved to a card budget doesn't follow",
		before: purchase,
		in_actual: |books| update("p", json!({"account": books.acct("still").as_str()})),
		here: |books| {
			let to = books.acct("still");
			books.edit("p", |row| row.account = to.clone());
		},
		steps: &["dining > gift-cards 4000"],
		then: &[(GIFT, 14_000), ("books", 5_000), ("dining", 16_000)],
	},
	Case {
		what: "a gift on the card split into a gift and a refund",
		before: |books| books.enter("a", "g", DAY, 3_000, Some("presents")),
		in_actual: |_| {
			update(
				"g",
				json!({"subtransactions": [
					{"amount": 2_000, "category": "presents"},
					{"amount": 1_000, "category": "dining"},
				]}),
			)
		},
		here: |books| {
			books.edit("g", |row| {
				row.splits = vec![line(2_000, Some("presents")), line(1_000, Some("dining"))];
			});
		},
		steps: &["dining > to-budget 1000"],
		then: &[(GIFT, 17_000), ("dining", 20_000)],
	},
	Case {
		what: "the row that paid for a load split into the load and a fee",
		before: |books| books.move_money("m", CHK, "a", DAY, 5_000),
		in_actual: |books| {
			update(
				"m",
				json!({"subtransactions": [
					{"amount": -3_000, "payee": {"transferTo": books.acct("a").as_str()}},
					{"amount": -2_000, "category": "bank-fees", "payee": null},
				]}),
			)
		},
		here: |books| {
			let payee = books.to("a");
			books.edit("m", |row| {
				let load = Line {
					payee: Some(payee.clone()),
					..line(-3_000, None)
				};
				row.payee = None;
				row.splits = vec![load, line(-2_000, Some("bank-fees"))];
			});
		},
		steps: &["gift-cards > to-budget 2000"],
		then: &[(GIFT, 17_000)],
	},
	Case {
		what: "the row that paid for a load split, all of it still on the card",
		before: |books| books.move_money("m", CHK, "a", DAY, 5_000),
		in_actual: |books| {
			let a = books.acct("a");
			let line = |amount: i64| json!({"amount": amount, "payee": {"transferTo": a.as_str()}});
			update(
				"m",
				json!({"subtransactions": [line(-3_000), line(-2_000)]}),
			)
		},
		here: |books| {
			let payee = books.to("a");
			books.edit("m", |row| {
				let load = |amount| Line {
					payee: Some(payee.clone()),
					..line(amount, None)
				};
				row.payee = None;
				row.splits = vec![load(-3_000), load(-2_000)];
			});
		},
		steps: &[],
		then: &[(GIFT, 19_000)],
	},
	Case {
		what: "a line of a split deleted, the other as it was",
		before: |books| {
			books.split(
				"a",
				"p",
				DAY,
				vec![line(-1_000, Some("dining")), line(-3_000, Some("fun"))],
			);
		},
		in_actual: |books| {
			let fun = line_filed_in(books, "fun");
			let mut ops = vec![json!({"op": "deleteTransaction", "id": fun})];
			ops.extend(update("p", json!({"amount": -1_000})));
			ops
		},
		here: |books| {
			books.edit("p", |row| {
				row.splits
					.retain(|line| line.category == Some(cat("dining")));
				row.amount = cents(-1_000);
			});
		},
		steps: &["fun > gift-cards 3000"],
		then: &[(GIFT, 13_000), ("dining", 20_000), ("fun", 0)],
	},
	Case {
		what: "a line deleted beside one in the card's own envelope",
		before: |books| {
			let lines = vec![line(-1_000, Some(GIFT)), line(-3_000, Some("fun"))];
			books.split("a", "p", DAY, lines);
		},
		in_actual: |books| {
			let fun = line_filed_in(books, "fun");
			let mut ops = vec![json!({"op": "deleteTransaction", "id": fun})];
			ops.extend(update("p", json!({"amount": -1_000})));
			ops
		},
		here: |books| {
			books.edit("p", |row| {
				row.splits.retain(|line| line.category == Some(cat(GIFT)));
				row.amount = cents(-1_000);
			});
		},
		steps: &["fun > gift-cards 3000"],
		then: &[(GIFT, 13_000), ("fun", 0)],
	},
	Case {
		what: "a load deleted on its card, and not paid for again",
		before: paid_with_a_fee,
		in_actual: |books| vec![json!({"op": "deleteTransaction", "id": loaded_row(books, "a")})],
		here: |books| {
			books.edit("m", |row| {
				for line in &mut row.splits {
					line.payee = None;
				}
			});
		},
		steps: &["gift-cards > to-budget 5000"],
		then: &[(GIFT, 14_000)],
	},
	Case {
		what: "a card to card transfer turned round, then deleted, after its card changed",
		before: |books| {
			books.move_money("m", "a", "gas", DAY, 2_000);
			change_card(books, "gas", GIFT, true);
		},
		in_actual: |_| {
			let mut ops = update("m", json!({"amount": 500}));
			ops.push(json!({"op": "deleteTransaction", "id": "m"}));
			ops
		},
		here: |books| books.delete("m"),
		steps: &[],
		then: &[(GIFT, 20_000)],
	},
	Case {
		what: "a card to card transfer deleted",
		before: |books| books.move_money("m", "a", "gas", DAY, 2_000),
		in_actual: |_| vec![json!({"op": "deleteTransaction", "id": "m"})],
		here: |books| books.delete("m"),
		steps: &["fuel > gift-cards 2000"],
		then: &[(GIFT, 14_000), ("fuel", 6_000)],
	},
	Case {
		what: "filed in the card's own envelope, then moved to a card in another",
		before: |books| books.enter("a", "p", DAY, -2_000, Some(GIFT)),
		in_actual: |books| update("p", json!({"account": books.acct("gas").as_str()})),
		here: |books| {
			let to = books.acct("gas");
			books.edit("p", |row| row.account = to.clone());
		},
		steps: &["fuel > gift-cards 2000"],
		then: &[(GIFT, 14_000), ("fuel", 4_000)],
	},
	Case {
		what: "a refund split",
		before: |books| {
			purchase(books);
			books.enter("a", "r", "2027-03-12", 3_000, Some("dining"));
		},
		in_actual: |_| {
			update(
				"r",
				json!({"subtransactions": [
					{"amount": 1_000, "category": "dining"},
					{"amount": 2_000, "category": "groceries"},
				]}),
			)
		},
		here: |books| {
			books.edit("r", |row| {
				row.splits = vec![line(1_000, Some("dining")), line(2_000, Some("groceries"))];
			});
		},
		steps: &["groceries > dining 2000"],
		then: &[(GIFT, 13_000), ("dining", 20_000)],
	},
	Case {
		what: "a refund moved to a card in another envelope",
		before: |books| {
			purchase(books);
			books.enter("a", "r", "2027-03-12", 3_000, Some("dining"));
		},
		in_actual: |books| update("r", json!({"account": books.acct("gas").as_str()})),
		here: |books| {
			let to = books.acct("gas");
			books.edit("r", |row| row.account = to.clone());
		},
		steps: &["gift-cards > fuel 3000"],
		then: &[(GIFT, 10_000), ("fuel", 9_000), ("dining", 20_000)],
	},
	Case {
		what: "a ride moved to a gift card",
		before: |books| {
			books.stored(CardKind::Transit, "bus", 5_000, "2027-03-01", "transit");
			books.enter("bus", "p", DAY, -2_000, Some("fun"));
		},
		in_actual: |books| update("p", json!({"account": books.acct("a").as_str()})),
		here: |books| {
			let to = books.acct("a");
			books.edit("p", |row| row.account = to.clone());
		},
		steps: &["gift-cards > transit 2000"],
		then: &[(GIFT, 12_000), ("transit", 5_000), ("fun", 0)],
	},
	Case {
		what: "a transit reload split into the reload and a fee",
		before: |books| {
			books.stored(CardKind::Transit, "bus", 5_000, "2027-03-01", "transit");
			books.move_money("m", CHK, "bus", DAY, 5_000);
		},
		in_actual: |books| {
			update(
				"m",
				json!({"subtransactions": [
					{"amount": -3_000, "payee": {"transferTo": books.acct("bus").as_str()}},
					{"amount": -2_000, "category": "bank-fees", "payee": null},
				]}),
			)
		},
		here: |books| {
			let payee = books.to("bus");
			books.edit("m", |row| {
				let load = Line {
					payee: Some(payee.clone()),
					..line(-3_000, None)
				};
				row.payee = None;
				row.splits = vec![load, line(-2_000, Some("bank-fees"))];
			});
		},
		steps: &["transit > to-budget 2000"],
		then: &[("transit", 8_000)],
	},
	Case {
		what: "a split made one row again",
		before: |books| {
			let lines = vec![line(-1_000, Some("dining")), line(-3_000, Some("fun"))];
			books.split("a", "p", DAY, lines);
		},
		in_actual: |books| {
			let mut ops: Vec<Value> = ["dining", "fun"]
				.map(|id| json!({"op": "deleteTransaction", "id": line_filed_in(books, id)}))
				.into();
			ops.extend(update("p", json!({"amount": -4_000, "category": "dining"})));
			ops
		},
		here: |books| {
			books.edit("p", |row| {
				row.splits.clear();
				row.category = Some(cat("dining"));
			});
		},
		steps: &["fun > dining 3000"],
		then: &[(GIFT, 10_000), ("dining", 20_000), ("fun", 0)],
	},
	Case {
		what: "the split that paid for a load made one row again",
		before: paid_with_a_fee,
		in_actual: |books| {
			let mut ops: Vec<Value> = ids_of_lines(books, "m")
				.into_iter()
				.map(|id| json!({"op": "deleteTransaction", "id": id}))
				.collect();
			let to_a = json!({"transferTo": books.acct("a").as_str()});
			ops.extend(update("m", json!({"amount": -5_000, "payee": to_a})));
			ops
		},
		here: |books| {
			let payee = books.to("a");
			books.edit("m", |row| {
				row.splits.clear();
				row.amount = cents(-5_000);
				row.payee = Some(payee.clone());
			});
		},
		steps: &[],
		then: &[(GIFT, 19_000)],
	},
	Case {
		what: "the lines of the split that paid for a load written again",
		before: paid_with_a_fee,
		in_actual: |books| {
			update(
				"m",
				json!({"subtransactions": [
					{"amount": -5_000, "payee": {"transferTo": books.acct("a").as_str()}},
					{"amount": -200, "category": "bank-fees", "payee": null},
				]}),
			)
		},
		here: |_| {},
		steps: &[],
		then: &[(GIFT, 19_000)],
	},
	Case {
		what: "a purchase that became a load of its card",
		before: purchase,
		in_actual: |books| {
			let to_a = json!({"transferTo": books.acct("a").as_str()});
			update("p", json!({"account": CHK, "payee": to_a}))
		},
		here: |books| {
			let (from, payee) = (books.acct(CHK), books.to("a"));
			books.edit("p", |row| {
				row.account = from.clone();
				row.payee = Some(payee.clone());
				row.category = None;
			});
		},
		steps: &["dining > gift-cards 4000", "to-budget > gift-cards 4000"],
		then: &[(GIFT, 18_000), ("dining", 20_000)],
	},
	Case {
		what: "a purchase that became a load of a card in another envelope",
		before: purchase,
		in_actual: |books| {
			let to_gas = json!({"transferTo": books.acct("gas").as_str()});
			update("p", json!({"account": CHK, "payee": to_gas}))
		},
		here: |books| {
			let (from, payee) = (books.acct(CHK), books.to("gas"));
			books.edit("p", |row| {
				row.account = from.clone();
				row.payee = Some(payee.clone());
				row.category = None;
			});
		},
		steps: &["dining > gift-cards 4000", "to-budget > fuel 4000"],
		then: &[(GIFT, 14_000), ("fuel", 10_000), ("dining", 20_000)],
	},
	Case {
		what: "a load moved to a card in another envelope",
		before: |books| books.move_money("m", CHK, "a", DAY, 5_000),
		in_actual: |books| {
			update(
				"m",
				json!({"payee": {"transferTo": books.acct("gas").as_str()}}),
			)
		},
		here: |books| {
			let payee = books.to("gas");
			books.edit("m", |row| row.payee = Some(payee.clone()));
		},
		steps: &["gift-cards > fuel 5000"],
		then: &[(GIFT, 14_000), ("fuel", 11_000)],
	},
	Case {
		what: "deleted after its card got another envelope",
		before: |books| {
			purchase(books);
			change_card(books, "a", "fuel", true);
		},
		in_actual: |_| vec![json!({"op": "deleteTransaction", "id": "p"})],
		here: |books| books.delete("p"),
		steps: &["dining > fuel 4000"],
		then: &[(GIFT, 4_000), ("fuel", 16_000), ("dining", 20_000)],
	},
];

#[test]
fn following_the_summary_gives_the_budget_the_same_edit_gives_here() {
	std::thread::scope(|threads| {
		for case in CASES {
			threads.spawn(move || check(case));
		}
	});
}

fn check(case: &Case) {
	let what = case.what;
	let mut books = cards();
	(case.before)(&mut books);
	let before = books.data().budget_cells.clone();
	let ops = (case.in_actual)(&books);
	let Some(mut returned) = edited(&mut books, &ops) else {
		return;
	};
	assert_eq!(
		returned.data().budget_cells,
		before,
		"{what}: an import moves no budget"
	);
	assert_eq!(steps(&returned), case.steps, "{what}");
	follow(&mut returned);
	for (envelope, holds) in case.then {
		assert_eq!(
			returned.available(MARCH, envelope),
			*holds,
			"{what}: {envelope}"
		);
	}
	check_card_envelopes(&returned, what);
	(case.here)(&mut books);
	assert_eq!(
		read_as(returned.data()).budget_cells,
		read_as(books.data()).budget_cells,
		"{what}: as if edited here"
	);
}

/// One line went and another took over its amount. Nothing in the file says
/// how much of that line is new, so there is no step to give.
#[test]
fn a_split_whose_lines_cannot_be_told_apart_gets_no_steps() {
	let mut books = cards();
	let lines = vec![line(-1_000, Some("dining")), line(-3_000, Some("fun"))];
	books.split("a", "p", DAY, lines);
	let (dining, fun) = (
		line_filed_in(&books, "dining"),
		line_filed_in(&books, "fun"),
	);
	let mut ops = vec![json!({"op": "deleteTransaction", "id": fun})];
	ops.extend(update(&dining, json!({"amount": -4_000})));
	let Some(returned) = edited(&mut books, &ops) else {
		return;
	};
	assert_eq!(returned.recorded(&fun), None);
	assert_eq!(steps(&returned), [""; 0]);
}

/// Deleting the load on its card cleared both links, so nothing says the line
/// that pays for the new one is the line that paid for the old one.
#[test]
fn a_load_deleted_on_its_card_and_paid_for_again_gets_no_steps() {
	for card in ["a", "b", "gas"] {
		let mut books = cards();
		paid_with_a_fee(&mut books);
		let paying = books
			.data()
			.transactions
			.values()
			.find(|row| row.account.as_str() == CHK && row.amount == cents(-5_000))
			.unwrap()
			.id
			.to_string();
		let mut ops = vec![json!({"op": "deleteTransaction", "id": loaded_row(&books, "a")})];
		let to = json!({"transferTo": books.acct(card).as_str()});
		ops.extend(update(&paying, json!({"payee": to})));
		let Some(returned) = edited(&mut books, &ops) else {
			return;
		};
		assert_eq!(steps(&returned), [""; 0], "{card}");
		if card != "gas" {
			check_card_envelopes(&returned, card);
		}
	}
}

/// Within one envelope the record is 0, so the amount that follows a card to
/// its new envelope is only on the row, and Actual may have changed it.
#[test]
fn a_transfer_in_an_envelope_its_card_left_gets_no_steps() {
	let mut books = cards();
	books.move_money("m", "a", "b", DAY, 2_000);
	change_card(&mut books, "b", "fuel", true);
	let mut ops = update("m", json!({"amount": -500}));
	ops.push(json!({"op": "deleteTransaction", "id": "m"}));
	let Some(returned) = edited(&mut books, &ops) else {
		return;
	};
	assert_eq!(steps(&returned), [""; 0]);
}

/// GC-2.6: these keep their record, so nothing is dropped and nothing said.
#[test]
fn a_row_changed_where_it_is_gets_no_steps() {
	for fields in [
		json!({"amount": -3_000}),
		json!({"category": "fun"}),
		json!({"date": "2027-03-20"}),
	] {
		let mut books = cards();
		purchase(&mut books);
		let Some(returned) = edited(&mut books, &update("p", fields)) else {
			return;
		};
		assert_eq!(returned.recorded("p"), Some(-4_000));
		assert_eq!(steps(&returned), [""; 0]);
	}
}

/// EB-15: the way back goes through the envelope the record names, and the
/// rest of the move is in the month of the import.
#[test]
fn a_card_that_changed_envelopes_since_gets_a_step_in_each_month() {
	let mut books = cards();
	purchase(&mut books);
	change_card(&mut books, "a", "fuel", true);
	books.write(|data| {
		let hidden = Category {
			hidden: true,
			..data.categories[&cat("dining")].clone()
		};
		Ok(vec![Row::Category(hidden)])
	});
	let gone = [json!({"op": "deleteTransaction", "id": "p"})];
	let Some(mut returned) = edited_on("2027-05-04", &mut books, &gone) else {
		return;
	};
	let said: Vec<_> = returned
		.session
		.card_rows_edited_in_actual()
		.iter()
		.map(|edit| {
			assert_eq!(edit.change, CardRowChange::Gone);
			(
				edit.to_move.month.to_string(),
				edit.follows_another,
				edit.hidden.clone(),
			)
		})
		.collect();
	assert_eq!(
		said,
		[
			(MARCH.to_owned(), false, vec![cat("dining")]),
			("2027-05".to_owned(), true, vec![])
		]
	);
	assert_eq!(
		steps(&returned),
		["dining > gift-cards 4000", "gift-cards > fuel 4000"]
	);
	follow(&mut returned);
	assert_eq!(returned.available("2027-05", "fuel"), 16_000);
	assert_eq!(returned.available("2027-05", GIFT), 4_000);
	assert_eq!(returned.available(MARCH, "dining"), 20_000);
}

#[test]
fn each_step_says_where_the_row_went() {
	let mut books = cards();
	for id in ["gone", "off", "split", "moved"] {
		books.enter("a", id, DAY, -1_000, Some("dining"));
	}
	let gas = books.acct("gas");
	let halves =
		json!([{"amount": -400, "category": "dining"}, {"amount": -600, "category": "fun"}]);
	let mut ops = vec![json!({"op": "deleteTransaction", "id": "gone"})];
	ops.extend(update("off", json!({"account": CHK})));
	ops.extend(update("split", json!({"subtransactions": halves})));
	ops.extend(update("moved", json!({"account": gas.as_str()})));
	let Some(returned) = edited(&mut books, &ops) else {
		return;
	};
	let said: Vec<_> = returned
		.session
		.card_rows_edited_in_actual()
		.iter()
		.map(|edit| (edit.change.clone(), edit.to_move.amount.minor()))
		.collect();
	assert_eq!(
		said,
		[
			(CardRowChange::Gone, 1_000),
			(CardRowChange::MovedTo(gas), 1_000),
			(CardRowChange::Gone, 1_000),
			(CardRowChange::Changed, 600),
		]
	);
}

#[test]
fn a_budget_that_now_tracks_has_nothing_to_move() {
	let mut books = cards();
	purchase(&mut books);
	let ops = [
		json!({"op": "deleteTransaction", "id": "p"}),
		json!({"op": "setPreference", "id": "budgetType", "value": "tracking"}),
	];
	let Some(returned) = edited(&mut books, &ops) else {
		return;
	};
	assert_eq!(returned.data().budget_type, BudgetType::Tracking);
	assert_eq!(steps(&returned), [""; 0]);
}

/// The summary is advice, so a sum it can't work out never costs the import.
#[test]
fn an_amount_too_large_to_add_up_still_imports() {
	let mut books = cards();
	books.move_money("m", CHK, "a", DAY, 5_000);
	let to_gas = json!({"transferTo": books.acct("gas").as_str()});
	let huge = update(
		"m",
		json!({"amount": -2_251_799_813_600_000_i64, "payee": to_gas}),
	);
	if let Some(returned) = edited(&mut books, &huge) {
		assert_eq!(returned.data().budget_cells, books.data().budget_cells);
	}
}

/// It was a transfer once, and Actual's deleted other side still says so.
#[test]
fn a_purchase_that_was_a_transfer_long_ago_is_a_purchase() {
	let mut books = cards();
	books.move_money("p", "a", CHK, DAY, 4_000);
	books.edit("p", |row| {
		row.payee = None;
		row.category = Some(cat("dining"));
	});
	change_card(&mut books, "a", GIFT, false);
	let split = update("p", json!({"subtransactions": two_lines()}));
	let Some(returned) = edited(&mut books, &split) else {
		return;
	};
	split_in_two(&mut books);
	assert_eq!(steps(&returned), ["dining > fun 3000"]);
	assert_eq!(
		books.moved(),
		[
			"dining > gift-cards 4000",
			"gift-cards > dining 1000",
			"gift-cards > fun 3000"
		]
	);
}

/// The reload is as it was, so what was budgeted by hand since stays put.
#[test]
fn a_reload_left_alone_in_its_split_gets_no_step() {
	let mut books = cards();
	books.stored(CardKind::Transit, "bus", 2_000, "2027-03-01", "transit");
	let reload = Line {
		payee: Some(books.to(CHK)),
		..line(5_000, None)
	};
	books.split("bus", "s", DAY, vec![line(-1_000, Some("dining")), reload]);
	let by_hand = books.budgeted(MARCH, "transit") + 3_000;
	books.budget(MARCH, "transit", by_hand);
	let gone = json!({"op": "deleteTransaction", "id": line_filed_in(&books, "dining")});
	let mut ops = vec![gone];
	ops.extend(update("s", json!({"amount": 5_000})));
	let Some(mut returned) = edited(&mut books, &ops) else {
		return;
	};
	assert_eq!(steps(&returned), ["dining > transit 1000"]);
	follow(&mut returned);
	books.edit("s", |row| {
		row.splits.retain(|line| line.category.is_none());
		row.amount = cents(5_000);
	});
	assert_eq!(
		read_as(returned.data()).budget_cells,
		read_as(books.data()).budget_cells
	);
	assert_eq!(returned.available(MARCH, "transit"), 10_000);
}

/// Two cards in one envelope, paid for together. All of it is still on them,
/// and taking the deleted load back would leave the envelope short.
#[test]
fn a_load_another_card_took_over_gets_no_steps() {
	let mut books = cards();
	let load = |books: &Books, card: &str, amount| Line {
		payee: Some(books.to(card)),
		..line(amount, None)
	};
	let lines = vec![load(&books, "a", -5_000), load(&books, "b", -1_000)];
	books.split(CHK, "m", DAY, lines);
	let of = |amount: i64| {
		let row = books
			.data()
			.transactions
			.values()
			.find(|row| row.account.as_str() == CHK && row.amount == cents(amount));
		row.unwrap().id.to_string()
	};
	let mut ops = vec![json!({"op": "deleteTransaction", "id": of(-5_000)})];
	ops.extend(update(&of(-1_000), json!({"amount": -6_000})));
	let Some(returned) = edited(&mut books, &ops) else {
		return;
	};
	assert_eq!(steps(&returned), [""; 0]);
	check_card_envelopes(&returned, "one load took over the other");
}
