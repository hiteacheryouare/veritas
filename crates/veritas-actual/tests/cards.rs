//! Cards coming back from an Actual file that was edited there
//! (docs/finance/wallet.md WAL-8, import-export.md EXP-6.4).

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod common;

use std::path::Path;

use common::{Scratch, fixture, pack, unpack};
use veritas_actual::{
	Check, DocumentExport, DocumentImport, ImportedDocument, export_document_to_actual_zip,
	import_actual_zip_as_document,
};
use veritas_domain::{
	AccountId, BudgetData, Card, CardId, CardKind, CardMove, CardMoveRow, CardRow, CategoryId,
	Change, CivilDate, Money, Row, SplitRole, Store, StoreTransaction, Transaction, YearMonth,
};
use veritas_store::WorkingCopy;

fn imported(zip: &Path, copy: &Path) -> ImportedDocument {
	match import_actual_zip_as_document(zip, copy, CivilDate::new(2026, 12, 16).unwrap()).unwrap() {
		DocumentImport::Imported(imported) => *imported,
		DocumentImport::Refused(audit) => panic!("import refused: {audit:?}"),
	}
}

fn gift(id: &str, account: &AccountId, envelope: &CategoryId) -> Row {
	let id = CardId::new(id);
	Row::Card(CardRow {
		id: id.clone(),
		value: Some(Card {
			id,
			kind: CardKind::Gift,
			account: Some(account.clone()),
			name: None,
			design: "coffee".to_owned(),
			colorway: 0,
			picture: None,
			expiry: None,
			sort_order: 0.0,
			envelope: Some(envelope.clone()),
			follows_purchases: true,
			last_four: None,
			name_on_card: None,
			put_away_on: None,
		}),
	})
}

fn record(row: &Transaction, envelope: &CategoryId) -> Row {
	Row::CardMove(CardMoveRow {
		transaction: row.id.clone(),
		value: Some(CardMove {
			transaction: row.id.clone(),
			account: row.account.clone(),
			other_account: None,
			envelope: envelope.clone(),
			other: None,
			month: YearMonth::parse("2026-10").unwrap(),
			amount: Money::from_minor(-100),
			owed: Money::ZERO,
		}),
	})
}

fn write(copy: &mut WorkingCopy, data: &BudgetData, rows: Vec<Row>) {
	let mut writing = copy.begin().unwrap();
	for row in rows {
		writing.apply(&Change::put(data, row)).unwrap();
	}
	writing.commit().unwrap();
}

/// all-features with a card on the account that has a split, exported.
struct Exported {
	scratch: Scratch,
	data: BudgetData,
	card: AccountId,
	other: AccountId,
	child: Transaction,
	plain: Vec<Transaction>,
}

fn exported(label: &str) -> Exported {
	let scratch = Scratch::new(label);
	let mut document = imported(&fixture("all-features"), &scratch.join("wc"));
	let data = document.data.clone();
	let live = |row: &&Transaction| {
		!row.tombstone
			&& data
				.accounts
				.get(&row.account)
				.is_some_and(|account| !account.off_budget && !account.closed && !account.tombstone)
	};
	let child = data
		.transactions
		.values()
		.filter(live)
		.find(|row| matches!(row.split, SplitRole::Child { .. }) && row.transfer.is_none())
		.unwrap()
		.clone();
	let card = child.account.clone();
	let plain: Vec<Transaction> = data
		.transactions
		.values()
		.filter(live)
		.filter(|row| row.account == card && row.split == SplitRole::None && row.transfer.is_none())
		.take(3)
		.cloned()
		.collect();
	assert_eq!(plain.len(), 3);
	let other = data
		.accounts
		.values()
		.find(|account| {
			account.id != card && !account.off_budget && !account.closed && !account.tombstone
		})
		.unwrap()
		.id
		.clone();
	let envelope = data
		.categories
		.values()
		.find(|category| !category.is_income && !category.hidden && !category.tombstone)
		.unwrap()
		.id
		.clone();
	let mut rows = vec![gift("card", &card, &envelope), record(&child, &envelope)];
	rows.extend(plain.iter().map(|row| record(row, &envelope)));
	write(&mut document.working_copy, &data, rows);
	match export_document_to_actual_zip(&document.working_copy, &scratch.join("out.zip")).unwrap() {
		DocumentExport::Exported(_) => {}
		other => panic!("export refused: {other:?}"),
	}
	Exported {
		scratch,
		data,
		card,
		other,
		child,
		plain,
	}
}

impl Exported {
	/// Imports the export again after `sql` changed its database.
	fn back(&self, sql: &str) -> ImportedDocument {
		let inside = self.scratch.join("inside");
		std::fs::create_dir(&inside).unwrap();
		let (db, metadata) = unpack(&self.scratch.join("out.zip"), &inside);
		rusqlite::Connection::open(&db)
			.unwrap()
			.execute_batch(sql)
			.unwrap();
		let zip = self.scratch.join("edited.zip");
		pack(&db, &metadata, &zip);
		imported(&zip, &self.scratch.join("back"))
	}
}

#[test]
fn an_unedited_card_comes_back_with_every_record() {
	let exported = exported("cards-plain");
	let back = exported.back("");
	assert_eq!(back.data.card_moves.len(), 4);
	assert_eq!(back.dropped_set_asides, []);
	assert!(back.data.stored_value_card(&exported.card).is_some());
	assert_eq!(back.working_copy.load().unwrap().cards, back.data.cards);
	assert!(
		back.audit
			.violations
			.iter()
			.all(|found| found.check != Check::CardNotApplied)
	);
}

#[test]
fn a_row_deleted_or_moved_off_its_card_in_actual_loses_its_record_and_moves_no_budget() {
	let exported = exported("cards-dropped");
	let [deleted, moved, kept] = &exported.plain[..] else {
		panic!("three rows");
	};
	let SplitRole::Child { parent } = &exported.child.split else {
		panic!("a split line");
	};
	let back = exported.back(&format!(
		"UPDATE transactions SET tombstone = 1 WHERE id IN ('{}', '{parent}');
		UPDATE transactions SET acct = '{}' WHERE id = '{}';",
		deleted.id, exported.other, moved.id,
	));
	let left: Vec<_> = back.data.card_moves.keys().collect();
	assert_eq!(left, [&kept.id]);
	let mut dropped: Vec<_> = back
		.dropped_set_asides
		.iter()
		.map(|record| record.transaction.clone())
		.collect();
	dropped.sort();
	let mut expected = vec![
		deleted.id.clone(),
		moved.id.clone(),
		exported.child.id.clone(),
	];
	expected.sort();
	assert_eq!(dropped, expected);
	assert_eq!(back.data.budget_cells, exported.data.budget_cells);
	assert_eq!(back.working_copy.load().unwrap(), back.data);
}

/// WAL-5.1: the date a card was put away goes when its account comes back
/// open, and stays when it comes back closed.
#[test]
fn a_card_reopened_in_actual_is_not_put_away() {
	for (label, closed, date) in [
		("cards-reopened", 0, None),
		("cards-closed", 1, CivilDate::new(2027, 5, 2).ok()),
	] {
		let exported = exported(label);
		let back = exported.back(&format!(
			"UPDATE veritas_card SET put_away_on = 20270502;
			UPDATE accounts SET closed = {closed} WHERE id = '{}';",
			exported.card
		));
		assert_eq!(back.data.cards[&CardId::new("card")].put_away_on, date);
		assert_eq!(back.working_copy.load().unwrap().cards, back.data.cards);
	}
}

#[test]
fn a_record_that_moved_nothing_goes_without_a_line() {
	let exported = exported("cards-nothing-moved");
	let row = &exported.plain[0];
	let back = exported.back(&format!(
		"UPDATE veritas_card_move SET amount = 0 WHERE transaction_id = '{0}';
		UPDATE transactions SET tombstone = 1 WHERE id = '{0}';",
		row.id,
	));
	assert!(!back.data.card_moves.contains_key(&row.id));
	assert_eq!(back.data.card_moves.len(), 3);
	assert_eq!(back.dropped_set_asides, []);
}

#[test]
fn a_row_split_in_actual_loses_its_record() {
	let exported = exported("cards-split");
	let row = &exported.plain[0];
	let back = exported.back(&format!(
		"INSERT INTO transactions (id, isParent, isChild, parent_id, acct, category, amount, date, sort_order)
			SELECT id || '/half', 0, 1, id, acct, category, amount, date, -1 FROM transactions WHERE id = '{0}';
		UPDATE transactions SET isParent = 1, category = NULL WHERE id = '{0}';",
		row.id,
	));
	assert_eq!(back.data.transactions[&row.id].split, SplitRole::Parent);
	let dropped: Vec<_> = back
		.dropped_set_asides
		.iter()
		.map(|record| &record.transaction)
		.collect();
	assert_eq!(dropped, [&row.id]);
	assert_eq!(back.data.card_moves.len(), 3);
	assert_eq!(back.data.budget_cells, exported.data.budget_cells);
}

#[test]
fn a_card_whose_account_left_the_budget_is_kept_not_applied_and_listed() {
	for (label, sql) in [
		("off-budget", "UPDATE accounts SET offbudget = 1"),
		("deleted", "UPDATE accounts SET tombstone = 1"),
	] {
		let exported = exported(&format!("cards-{label}"));
		let back = exported.back(&format!("{sql} WHERE id = '{}'", exported.card));
		assert!(
			back.data.cards.contains_key(&CardId::new("card")),
			"{label}"
		);
		assert!(back.data.stored_value_card(&exported.card).is_none());
		let listed: Vec<_> = back
			.audit
			.violations
			.iter()
			.filter(|found| found.check == Check::CardNotApplied)
			.map(|found| (found.id.clone(), found.related.clone()))
			.collect();
		assert_eq!(
			listed,
			[(Some("card".to_owned()), Some(exported.card.to_string()))],
			"{label}"
		);
	}
}
