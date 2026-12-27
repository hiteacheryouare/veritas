//! WAL-8 and WAL-11.8: the March table in Actual, and back.

use std::ffi::OsStr;
use std::path::{Path, PathBuf};
use std::process::Command;

use serde_json::{Value, json};
use veritas_domain::{CardKind, Row, Setting, SettingKey, SplitRole};
use veritas_session::Session;
use veritas_session::wallet::{CardEnvelope, NewCard, NewCardBody, WalletCommand};

use crate::books::*;
use crate::figures::face;
use crate::gift_examples::{check_march, march};
use crate::support::TempDir;

const MARCH: &str = "2027-03";
const TODAY: &str = "2027-03-31";

/// The March table, with every other kind of card beside it.
fn exported() -> (Books, PathBuf) {
	let mut books = household(TODAY);
	march(&mut books);
	books.put_away("a");
	books.put_away("b");
	books.run(WalletCommand::AddCard(face("debit", CardKind::Debit, CHK)));
	books.run(WalletCommand::AddCard(NewCard {
		id: card("bus"),
		name: "Bay card".to_owned(),
		look: look(),
		expiry: None,
		body: NewCardBody::Counted {
			envelope: CardEnvelope::Existing(cat("transit")),
		},
	}));
	let zip = books.root.path().join("first.zip");
	books.session.export_actual_zip(&zip).unwrap();
	(books, zip)
}

fn back(zip: &Path) -> Books {
	let root = TempDir::new("wallet-back");
	let session =
		Session::import_actual_zip(zip, &root.path().join("budget"), options(TODAY)).unwrap();
	let mut books = Books { session, root };
	// Every import offers the upgrade sheet, which isn't about cards.
	books.write(|_| {
		Ok(vec![Row::Setting(Setting {
			key: SettingKey::MigrationOffered,
			value: None,
		})])
	});
	books
}

#[test]
fn a_budget_comes_back_from_actuals_format_with_its_cards() {
	let (mut books, first) = exported();
	let mut returned = back(&first);
	same(returned.data(), books.data(), "the first import");
	assert_eq!(returned.page(), books.page());
	check_march(&returned);

	let second = returned.root.path().join("second.zip");
	returned.session.export_actual_zip(&second).unwrap();
	let mut again = back(&second);
	assert!(again.data() == returned.data(), "export, import, export");
	let third = again.root.path().join("third.zip");
	again.session.export_actual_zip(&third).unwrap();
	assert!(
		veritas_actual::canonical_dump_to_vec(&second).unwrap()
			== veritas_actual::canonical_dump_to_vec(&third).unwrap(),
		"the files are the same too"
	);

	// The records came back, so a late edit still gives back what it took.
	let before = returned.available(MARCH, GIFT);
	returned.delete("5");
	books.delete("5");
	assert_eq!(returned.available(MARCH, GIFT), before + 4_000);
	assert_eq!(returned.page(), books.page());
}

/// `None` when the oracle isn't installed, which is a failure when
/// `VERITAS_REQUIRE_ORACLE` is set.
fn oracle(args: &[&OsStr]) -> Option<Vec<u8>> {
	let tool = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tools/actual-oracle");
	if !tool.join("node_modules").exists() {
		assert!(
			std::env::var_os("VERITAS_REQUIRE_ORACLE").is_none(),
			"VERITAS_REQUIRE_ORACLE is set but tools/actual-oracle/node_modules is missing"
		);
		eprintln!("skipping the Actual side: run `cargo xtask oracle setup`");
		return None;
	}
	let output = Command::new("node")
		.current_dir(&tool)
		.arg("src/main.ts")
		.args(args)
		.output()
		.unwrap();
	assert!(
		output.status.success(),
		"{}",
		String::from_utf8_lossy(&output.stderr)
	);
	Some(output.stdout)
}

fn computed(zip: &Path) -> Option<Value> {
	let dump = oracle(&[
		"dump".as_ref(),
		zip.as_os_str(),
		"--today".as_ref(),
		TODAY.as_ref(),
	])?;
	let mut dump: Value = serde_json::from_slice(&dump).unwrap();
	Some(dump["computed"].take())
}

/// WAL-8's proof, worked out by Actual itself.
#[test]
fn actual_computes_the_same_march() {
	let (books, zip) = exported();
	let Some(computed) = computed(&zip) else {
		return;
	};
	for (account, balance) in [(CHK, 88_245), ("a", 0), ("b", 0), ("c", 7_200)] {
		let id = books.acct(account);
		assert_eq!(computed["accounts"][id.as_str()]["balance"], balance);
	}
	let month = &computed["months"][MARCH];
	assert_eq!(month["toBudget"], 10_340);
	assert_eq!(month["totalIncome"], 7_500);
	assert_eq!(month["totalBudgeted"], -17_160);
	for (envelope, budgeted, available) in [
		(GIFT, 7_200, 7_200),
		("groceries", 5_000, 57_905),
		("dining", 2_800, 20_000),
		("books", 2_160, 0),
		("bank-fees", 0, 0),
	] {
		let found = &month["categories"][envelope];
		assert_eq!(found["budgeted"], budgeted, "{envelope}");
		assert_eq!(found["balance"], available, "{envelope}");
	}
}

/// EXP-6.4, with the edits made by Actual: a row deleted there loses its
/// record and nothing else moves, and a card reopened there is open.
#[test]
fn edits_made_in_actual_come_back_without_moving_budget() {
	let (books, zip) = exported();
	let scratch = TempDir::new("wallet-edited");
	let (ops, edited) = (
		scratch.path().join("ops.json"),
		scratch.path().join("edited.zip"),
	);
	let in_actual = json!({"version": 1, "ops": [
		{"op": "deleteTransaction", "id": "6"},
		{"op": "updateTransaction", "id": "7", "fields": {"amount": -2_000}},
		{"op": "updateAccount", "id": books.acct("b").as_str(), "fields": {"closed": false}},
	]});
	std::fs::write(&ops, in_actual.to_string()).unwrap();
	let applied = oracle(&[
		"apply".as_ref(),
		zip.as_os_str(),
		ops.as_os_str(),
		"--out".as_ref(),
		edited.as_os_str(),
	]);
	if applied.is_none() {
		return;
	}
	let mut returned = back(&edited);
	assert_eq!(returned.data().cards.len(), books.data().cards.len());
	assert_eq!(returned.recorded("6"), None, "deleted there");
	assert_eq!(returned.recorded("7"), Some(-2_160), "nothing is redone");
	assert_eq!(returned.recorded("5"), Some(-4_000));
	assert_eq!(returned.data().budget_cells, books.data().budget_cells);
	assert_eq!(returned.balance("c"), 6_000);
	assert!(returned.face("b").put_away.is_none());
	assert_eq!(returned.data().cards[&card("b")].put_away_on, None);
	assert_eq!(
		returned.data().cards[&card("a")].put_away_on,
		Some(day(TODAY))
	);
	assert!(returned.face("a").put_away.is_some());

	let before = (
		returned.budgeted(MARCH, GIFT),
		returned.budgeted(MARCH, "books"),
	);
	returned.delete("7");
	assert_eq!(
		(
			returned.budgeted(MARCH, GIFT),
			returned.budgeted(MARCH, "books")
		),
		(before.0 + 2_160, before.1 - 2_160),
		"the record says what to give back"
	);
}

/// EXP-6.4: a purchase split in Actual has no line of its own any more, so
/// its record goes, and deleting what is left moves nothing.
#[test]
fn a_purchase_split_in_actual_loses_its_record_and_is_listed() {
	let (books, zip) = exported();
	let scratch = TempDir::new("wallet-split");
	let (ops, edited) = (
		scratch.path().join("ops.json"),
		scratch.path().join("edited.zip"),
	);
	let in_actual = json!({"version": 1, "ops": [
		{"op": "updateTransaction", "id": "5", "fields": {"subtransactions": [
			{"amount": -1_000, "category": "dining"},
			{"amount": -3_000, "category": "fun"},
		]}},
	]});
	std::fs::write(&ops, in_actual.to_string()).unwrap();
	let applied = oracle(&[
		"apply".as_ref(),
		zip.as_os_str(),
		ops.as_os_str(),
		"--out".as_ref(),
		edited.as_os_str(),
	]);
	if applied.is_none() {
		return;
	}
	let mut returned = back(&edited);
	assert_eq!(returned.row("5").split, SplitRole::Parent);
	let dropped: Vec<_> = returned
		.session
		.dropped_set_asides()
		.iter()
		.map(|record| (record.transaction.as_str(), record.amount.minor()))
		.collect();
	assert_eq!(dropped, [("5", -4_000)]);
	assert_eq!(returned.data().budget_cells, books.data().budget_cells);
	returned.delete("5");
	assert_eq!(returned.data().budget_cells, books.data().budget_cells);
}
