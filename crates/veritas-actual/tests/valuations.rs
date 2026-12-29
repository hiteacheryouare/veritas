//! docs/finance/valuations.md VAL-11 through a native document: a brokerage
//! account with three values exports its value-update rows and the side
//! table, and imports back to the same values. VT-15 to VT-19, VT-31, and
//! VT-16 against the oracle when it is installed.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod common;

use std::collections::BTreeSet;
use std::path::{Path, PathBuf};

use common::{Scratch, actual_opens, assert_same_dump, fixture, oracle_raw_dump, pack, unpack};
use rusqlite::Connection;
use veritas_actual::{
	Check, DocumentExport, DocumentImport, ImportedDocument, canonical_dump_of_actual_tables,
	canonical_dump_to_vec, export_document_to_actual_zip, import_actual_zip_as_document,
	plan_new_account,
};
use veritas_domain::*;
use veritas_store::WorkingCopy;

const V1: &str = "0a1b2c3d-0000-4000-8000-000000000001";
const V2: &str = "0a1b2c3d-0000-4000-8000-000000000002";
const V3: &str = "0a1b2c3d-0000-4000-8000-000000000003";

fn day(year: i32, month: u32, day: u32) -> CivilDate {
	CivilDate::new(year, month, day).unwrap()
}

fn today() -> CivilDate {
	day(2027, 6, 30)
}

fn imported(zip: &Path, working_copy: &Path) -> ImportedDocument {
	match import_actual_zip_as_document(zip, working_copy, today()).unwrap() {
		DocumentImport::Imported(imported) => *imported,
		DocumentImport::Refused(audit) => panic!("import refused: {audit:?}"),
	}
}

fn exported(copy: &WorkingCopy, to: &Path) {
	match export_document_to_actual_zip(copy, to).unwrap() {
		DocumentExport::Exported(_) => {}
		other => panic!("export refused: {other:?}"),
	}
}

fn commit(copy: &mut WorkingCopy, data: &mut BudgetData, rows: Vec<Row>) {
	for row in rows {
		let change = Change::put(data, row);
		let mut tx = copy.begin().unwrap();
		tx.apply(&change).unwrap();
		tx.commit().unwrap();
		change.apply(data);
	}
}

fn valuation(id: &str, account: &AccountId, on: CivilDate, value: i64) -> Row {
	Row::AssetValuation(AssetValuationRow {
		id: ValuationId::new(id),
		value: Some(AssetValuation {
			id: ValuationId::new(id),
			account: account.clone(),
			date: on,
			value: Money::from_minor(value),
			source: ValuationSource::Manual,
			note: (id == V3).then(|| "Statement".to_owned()),
			needs_review: false,
			previous_value: None,
			release: 0,
			created_at: 1_800_000_000_000 + i64::from(on.year_month().month()),
		}),
	})
}

struct Valued {
	_scratch: Scratch,
	dir: PathBuf,
	copy: WorkingCopy,
	data: BudgetData,
	account: AccountId,
}

impl Valued {
	fn join(&self, name: &str) -> PathBuf {
		self.dir.join(name)
	}
}

/// VAL-15's Master BRK, with a typed inflow instead of a transfer: opening
/// 1000000 on 2026-12-31, +20000 on 2027-01-12, values 1050000 on
/// 2027-01-31, 1000000 on 2027-02-28, and 1000000 again on 2027-03-31, a
/// confirmation with no change.
fn valued(label: &str) -> Valued {
	let scratch = Scratch::new(label);
	let dir = scratch.path().to_path_buf();
	let ImportedDocument {
		working_copy: mut copy,
		mut data,
		..
	} = imported(&fixture("small"), &scratch.join("wc"));
	let new = NewAccount {
		name: "Brokerage".to_owned(),
		kind: NewAccountKind::Investment,
		starting_balance: Money::from_minor(1_000_000),
		loan: None,
	};
	let rows = plan_new_account(&data, &new, day(2026, 12, 31), 1_700_000_000_000.0).unwrap();
	let account = rows
		.iter()
		.find_map(|row| match row {
			Row::Account(account) => Some(account.id.clone()),
			_ => None,
		})
		.unwrap();
	commit(&mut copy, &mut data, rows);
	let inflow = Transaction {
		id: TransactionId::new("0a1b2c3d-0000-4000-8000-0000000000aa"),
		account: account.clone(),
		date: day(2027, 1, 12),
		amount: Money::from_minor(20_000),
		payee: None,
		imported_payee: None,
		category: None,
		notes: Some("Contribution".to_owned()),
		cleared: true,
		reconciled: false,
		split: SplitRole::None,
		transfer: None,
		schedule: None,
		starting_balance: false,
		sort_order: 1_700_000_000_001.0,
		tombstone: false,
		split_error: None,
	};
	commit(
		&mut copy,
		&mut data,
		vec![
			Row::Transaction(inflow),
			valuation(V1, &account, day(2027, 1, 31), 1_050_000),
			valuation(V2, &account, day(2027, 2, 28), 1_000_000),
			valuation(V3, &account, day(2027, 3, 31), 1_000_000),
		],
	);
	Valued {
		_scratch: scratch,
		dir,
		copy,
		data,
		account,
	}
}

#[derive(Debug, PartialEq)]
struct FileRow {
	id: String,
	date: i64,
	amount: i64,
	payee: Option<String>,
	category: Option<String>,
	cleared: i64,
	reconciled: i64,
	starting: i64,
	tombstone: i64,
}

fn db_of(zip: &Path, into: &Path) -> PathBuf {
	std::fs::create_dir_all(into).unwrap();
	unpack(zip, into).0
}

fn marker_rows(db: &Path) -> Vec<FileRow> {
	let conn = Connection::open(db).unwrap();
	let mut statement = conn
		.prepare(
			"SELECT id, date, amount, description, category, cleared, reconciled,
			        starting_balance_flag, tombstone
			 FROM transactions WHERE notes = 'Veritas value update' ORDER BY date, id",
		)
		.unwrap();
	statement
		.query_map([], |row| {
			Ok(FileRow {
				id: row.get(0)?,
				date: row.get(1)?,
				amount: row.get(2)?,
				payee: row.get(3)?,
				category: row.get(4)?,
				cleared: row.get(5)?,
				reconciled: row.get(6)?,
				starting: row.get(7)?,
				tombstone: row.get(8)?,
			})
		})
		.unwrap()
		.collect::<Result<_, _>>()
		.unwrap()
}

fn side_table(db: &Path) -> Vec<(String, i64, i64, i64, String)> {
	let conn = Connection::open(db).unwrap();
	let mut statement = conn
		.prepare(
			"SELECT id, date, value, release, exported_id FROM veritas_asset_valuation ORDER BY date",
		)
		.unwrap();
	statement
		.query_map([], |row| {
			Ok((
				row.get(0)?,
				row.get(1)?,
				row.get(2)?,
				row.get(3)?,
				row.get(4)?,
			))
		})
		.unwrap()
		.collect::<Result<_, _>>()
		.unwrap()
}

fn edited(valued: &Valued, from: &Path, name: &str, sql: &str) -> PathBuf {
	let dir = valued.join(&format!("{name}-edit"));
	std::fs::create_dir_all(&dir).unwrap();
	let (db, metadata) = unpack(from, &dir);
	Connection::open(&db).unwrap().execute_batch(sql).unwrap();
	let zip = valued.join(&format!("{name}.zip"));
	pack(&db, &metadata, &zip);
	zip
}

fn values(data: &BudgetData) -> Vec<(String, i64, bool, Option<i64>, u32)> {
	data.asset_valuations
		.values()
		.map(|valuation| {
			(
				valuation.id.to_string(),
				valuation.value.minor(),
				valuation.needs_review,
				valuation.previous_value.map(Money::minor),
				valuation.release,
			)
		})
		.collect()
}

fn checks(audit: &veritas_actual::AuditReport) -> Vec<(Check, Option<String>)> {
	audit
		.violations
		.iter()
		.map(|violation| (violation.check.clone(), violation.id.clone()))
		.collect()
}

/// VT-15: each derived row with a change is a plain off-budget row with the
/// marker note and the valuation's id; the zero change has no row but is in
/// the side table; two exports write the same file.
#[test]
fn the_export_writes_value_update_rows_and_the_side_table_vt15() {
	let valued = valued("valuations-export");
	let first = valued.join("first.zip");
	exported(&valued.copy, &first);
	let db = db_of(&first, &valued.join("first"));
	let shape = |id: &str, date, amount| FileRow {
		id: id.to_owned(),
		date,
		amount,
		payee: None,
		category: None,
		cleared: 1,
		reconciled: 0,
		starting: 0,
		tombstone: 0,
	};
	assert_eq!(
		marker_rows(&db),
		[shape(V1, 20270131, 30_000), shape(V2, 20270228, -50_000)]
	);
	assert_eq!(
		side_table(&db),
		[
			(V1.to_owned(), 20270131, 1_050_000, 0, V1.to_owned()),
			(V2.to_owned(), 20270228, 1_000_000, 0, V2.to_owned()),
			(V3.to_owned(), 20270331, 1_000_000, 0, V3.to_owned()),
		]
	);
	let second = valued.join("second.zip");
	exported(&valued.copy, &second);
	assert_same_dump(
		&canonical_dump_to_vec(&second).unwrap(),
		&canonical_dump_to_vec(&first).unwrap(),
		"two exports",
	);
	assert!(
		!valued
			.data
			.transactions
			.keys()
			.any(|id| id.as_str() == V1 || id.as_str() == V2),
		"the native budget holds no derived row"
	);
}

/// VT-16 and VAL-11.7: export, import, export gives the same file, and the
/// values come back as they were.
#[test]
fn export_import_export_is_lossless_vt16() {
	let valued = valued("valuations-lossless");
	let first = valued.join("first.zip");
	exported(&valued.copy, &first);
	let back = imported(&first, &valued.join("back-wc"));
	assert_eq!(back.data.asset_valuations, valued.data.asset_valuations);
	assert!(back.data.transactions.keys().all(|id| id.as_str() != V1));
	assert_eq!(
		back.data.account_meta[&valued.account].kind,
		Some(AccountKind::Asset)
	);
	assert!(
		!checks(&back.audit).iter().any(|(check, _)| matches!(
			check,
			Check::ValueNeedsReview | Check::UnrecognizedValueUpdate | Check::ValuationNotApplied
		)),
		"{:?}",
		back.audit
	);
	let again = valued.join("again.zip");
	exported(&back.working_copy, &again);
	assert_same_dump(
		&canonical_dump_to_vec(&again).unwrap(),
		&canonical_dump_to_vec(&first).unwrap(),
		"export, import, export",
	);
	if let Some(opened) = actual_opens(&first) {
		opened.unwrap();
	}
	if let Some(oracle) = oracle_raw_dump(&first) {
		assert_same_dump(
			&canonical_dump_to_vec(&first).unwrap(),
			&oracle,
			"the oracle's dump of the export",
		);
	}
}

/// VT-17 and V-11: a value-update row edited in Actual moves its value and
/// every later one, flags them, and the next export reproduces the file.
#[test]
fn a_row_edited_in_actual_sets_the_value_from_the_file_vt17() {
	let valued = valued("valuations-edited");
	let first = valued.join("first.zip");
	exported(&valued.copy, &first);
	let zip = edited(
		&valued,
		&first,
		"amount",
		&format!("UPDATE transactions SET amount = 35000 WHERE id = '{V1}'"),
	);
	let back = imported(&zip, &valued.join("amount-wc"));
	assert_eq!(
		values(&back.data),
		[
			(V1.to_owned(), 1_055_000, true, Some(1_050_000), 0),
			(V2.to_owned(), 1_005_000, true, Some(1_000_000), 0),
			(V3.to_owned(), 1_005_000, true, Some(1_000_000), 0),
		]
	);
	let review: BTreeSet<String> = checks(&back.audit)
		.into_iter()
		.filter(|(check, _)| *check == Check::ValueNeedsReview)
		.filter_map(|(_, id)| id)
		.collect();
	assert_eq!(review.len(), 3);
	let again = valued.join("amount-again.zip");
	exported(&back.working_copy, &again);
	assert_same_dump(
		&canonical_dump_of_actual_tables(&again).unwrap(),
		&canonical_dump_of_actual_tables(&zip).unwrap(),
		"a re-export of an edited row",
	);
}

/// VT-17 and VT-31: a row moved to another date, to another account, or
/// deleted in Actual is no longer the value's row. It stays as the file has
/// it, the value's id is released, and no two rows ever share an id.
#[test]
fn a_moved_or_deleted_row_releases_the_id_vt17_vt31() {
	let valued = valued("valuations-moved");
	let first = valued.join("first.zip");
	exported(&valued.copy, &first);
	let other = valued
		.data
		.accounts
		.values()
		.find(|account| !account.tombstone && account.id != valued.account)
		.map(|account| account.id.to_string())
		.unwrap();
	for (name, sql) in [
		(
			"date",
			format!("UPDATE transactions SET date = 20270205 WHERE id = '{V1}'"),
		),
		(
			"account",
			format!("UPDATE transactions SET acct = '{other}' WHERE id = '{V1}'"),
		),
		(
			"deleted",
			format!("UPDATE transactions SET tombstone = 1 WHERE id = '{V1}'"),
		),
	] {
		let zip = edited(&valued, &first, name, &sql);
		let mut back = imported(&zip, &valued.join(&format!("{name}-wc")));
		let v1 = back.data.asset_valuations[&ValuationId::new(V1)].clone();
		assert_eq!(v1.release, 1, "{name}");
		assert!(
			back.data.transactions.contains_key(&TransactionId::new(V1)),
			"{name}: the moved row stays an ordinary row"
		);
		let again = valued.join(&format!("{name}-again.zip"));
		exported(&back.working_copy, &again);
		assert_same_dump(
			&canonical_dump_of_actual_tables(&again).unwrap(),
			&canonical_dump_of_actual_tables(&zip).unwrap(),
			&format!("{name}: a re-export"),
		);

		let mut data = back.data.clone();
		commit(
			&mut back.working_copy,
			&mut data,
			vec![Row::AssetValuation(AssetValuationRow {
				id: ValuationId::new(V1),
				value: Some(AssetValuation {
					value: Money::from_minor(1_070_000),
					needs_review: false,
					previous_value: None,
					..v1.clone()
				}),
			})],
		);
		let moved_on = valued.join(&format!("{name}-new-value.zip"));
		exported(&back.working_copy, &moved_on);
		let db = db_of(&moved_on, &valued.join(&format!("{name}-new-value")));
		let rows = marker_rows(&db);
		let released = exported_id(&ValuationId::new(V1), 1);
		assert!(
			rows.iter().any(|row| row.id == released.as_str()),
			"{name}: the value's new row takes the released id"
		);
		let ids: BTreeSet<&str> = rows.iter().map(|row| row.id.as_str()).collect();
		assert_eq!(ids.len(), rows.len(), "{name}: no two rows share an id");
	}
}

/// VT-18 and VAL-11.9: without the side table, rows with the note, no payee
/// and no category become values with source `import`; a row with the note
/// and a payee stays ordinary.
#[test]
fn a_file_without_the_side_table_recovers_values_from_rows_vt18() {
	let valued = valued("valuations-recovered");
	let first = valued.join("first.zip");
	exported(&valued.copy, &first);
	let payee = valued
		.data
		.payees
		.values()
		.find(|payee| !payee.tombstone && payee.transfer_account.is_none())
		.map(|payee| payee.id.to_string())
		.unwrap();
	let account = valued.account.to_string();
	let zip = edited(
		&valued,
		&first,
		"dropped",
		&format!(
			"DROP TABLE veritas_asset_valuation;
			 INSERT INTO transactions (id, acct, date, amount, description, notes, cleared, tombstone, isParent, isChild, sort_order)
			 VALUES ('0a1b2c3d-0000-4000-8000-0000000000bb', '{account}', 20270315, 700, '{payee}',
			         'Veritas value update', 1, 0, 0, 0, 1700000000002);"
		),
	);
	let back = imported(&zip, &valued.join("dropped-wc"));
	let found: Vec<(String, i64, ValuationSource)> = back
		.data
		.asset_valuations
		.values()
		.map(|valuation| {
			(
				valuation.id.to_string(),
				valuation.value.minor(),
				valuation.source,
			)
		})
		.collect();
	assert_eq!(
		found,
		[
			(V1.to_owned(), 1_050_000, ValuationSource::Import),
			(V2.to_owned(), 1_000_000, ValuationSource::Import),
		]
	);
	assert!(
		back.data
			.transactions
			.contains_key(&TransactionId::new("0a1b2c3d-0000-4000-8000-0000000000bb"))
	);
	let found = checks(&back.audit);
	assert!(found.contains(&(Check::ValueUpdateRecovered, Some(V1.to_owned()))));
	let saved_since = veritas_actual::audit(&veritas_actual::Loaded {
		data: back.data.clone(),
		report: veritas_actual::LoadReport {
			valuation_table: true,
			..veritas_actual::LoadReport::default()
		},
	});
	assert!(
		!checks(&saved_since)
			.iter()
			.any(|(check, _)| *check == Check::ValueUpdateRecovered),
		"listed once, for the file that lacked the side table, not for as long as the source is import"
	);
	assert!(found.contains(&(
		Check::UnrecognizedValueUpdate,
		Some("0a1b2c3d-0000-4000-8000-0000000000bb".to_owned())
	)));
}

/// VT-19 and VAL-11.6: an account that is on budget in the file keeps its
/// values unapplied and its rows ordinary. Nothing is dropped.
#[test]
fn an_account_on_budget_in_the_file_keeps_its_values_unapplied_vt19() {
	let valued = valued("valuations-on-budget");
	let first = valued.join("first.zip");
	exported(&valued.copy, &first);
	let zip = edited(
		&valued,
		&first,
		"on-budget",
		&format!(
			"UPDATE accounts SET offbudget = 0 WHERE id = '{}'",
			valued.account
		),
	);
	let back = imported(&zip, &valued.join("on-budget-wc"));
	assert_eq!(back.data.asset_valuations.len(), 3);
	assert!(back.data.transactions.contains_key(&TransactionId::new(V1)));
	assert!(back.data.transactions.contains_key(&TransactionId::new(V2)));
	let found = checks(&back.audit);
	assert!(found.contains(&(Check::ValuationNotApplied, Some(V1.to_owned()))));
	assert!(found.contains(&(Check::UnrecognizedValueUpdate, Some(V1.to_owned()))));
	let again = valued.join("on-budget-again.zip");
	exported(&back.working_copy, &again);
	assert_same_dump(
		&canonical_dump_of_actual_tables(&again).unwrap(),
		&canonical_dump_of_actual_tables(&zip).unwrap(),
		"a re-export of the on-budget account",
	);
}

/// VAL-11.3 and VT-32: an eligible account whose kind is unset in the file
/// gets kind Asset when its balance today is 0 or more; with a balance below
/// 0 its values are kept unapplied and the audit asks for the type.
#[test]
fn a_kind_unset_account_is_pinned_to_asset_only_when_not_negative_vt32() {
	let valued = valued("valuations-kind-unset");
	let first = valued.join("first.zip");
	exported(&valued.copy, &first);
	let account = valued.account.to_string();
	let unset = format!(
		"UPDATE veritas_account_meta SET kind = NULL, label = NULL WHERE account_id = '{account}';"
	);
	let zip = edited(&valued, &first, "unset", &unset);
	let back = imported(&zip, &valued.join("unset-wc"));
	assert_eq!(
		back.data.account_meta[&valued.account].kind,
		Some(AccountKind::Asset)
	);
	assert!(!back.data.transactions.contains_key(&TransactionId::new(V1)));

	let negative = format!(
		"{unset}
		 INSERT INTO transactions (id, acct, date, amount, cleared, tombstone, isParent, isChild, sort_order)
		 VALUES ('0a1b2c3d-0000-4000-8000-0000000000cc', '{account}', 20270601, -2000000, 1, 0, 0, 0, 1700000000003);"
	);
	let zip = edited(&valued, &first, "negative", &negative);
	let back = imported(&zip, &valued.join("negative-wc"));
	assert_eq!(back.data.account_meta[&valued.account].kind, None);
	assert!(back.data.transactions.contains_key(&TransactionId::new(V1)));
	assert!(checks(&back.audit).contains(&(Check::ValuationNeedsAccountType, Some(V1.to_owned()))));
}

/// INT-2.3: a loan an older version kept at a rate over 100% stays a loan,
/// without the rate.
#[test]
fn a_loan_with_an_old_rate_over_100_percent_stays_a_loan() {
	let valued = valued("valuations-old-rate");
	let first = valued.join("first.zip");
	exported(&valued.copy, &first);
	let account = &valued.account;
	for (bps, kept) in [(39_000, None), (625, Some(6_250_000))] {
		let old = format!(
			"UPDATE veritas_account_meta SET kind = NULL, label = NULL, loan_rate_bps = {bps}
			 WHERE account_id = '{account}';"
		);
		let zip = edited(&valued, &first, &format!("rate-{bps}"), &old);
		let back = imported(&zip, &valued.join(&format!("rate-{bps}-wc")));
		assert_eq!(
			back.data.account_meta[account].kind,
			Some(AccountKind::Liability)
		);
		let rates = back.data.rates_of(account).map(|rate| rate.rate_e8);
		assert_eq!(rates.collect::<Vec<_>>(), Vec::from_iter(kept));
	}
}

/// VT-21 and CLS-5: a reconcile row Actual wrote in the off-budget account is
/// an ordinary row, with and without the side table. It is never recovered as
/// a value, and a re-export keeps it as the row it was.
#[test]
fn an_actual_reconcile_row_stays_a_row_and_never_becomes_a_value_vt21() {
	let valued = valued("valuations-reconcile-row");
	let first = valued.join("first.zip");
	exported(&valued.copy, &first);
	let account = valued.account.to_string();
	let reconcile = "0a1b2c3d-0000-4000-8000-0000000000dd";
	let insert = format!(
		"INSERT INTO transactions (id, acct, date, amount, notes, cleared, tombstone, isParent, isChild, sort_order)
		 VALUES ('{reconcile}', '{account}', 20270410, 500, 'Reconciliation balance adjustment', 1, 0, 0, 0, 1700000000004);"
	);
	let original: Vec<String> = [V1, V2, V3].iter().map(|id| (*id).to_owned()).collect();
	let ids = |back: &ImportedDocument| -> Vec<String> {
		back.data
			.asset_valuations
			.values()
			.map(|valuation| valuation.id.to_string())
			.collect()
	};
	for (name, sql, expected) in [
		("with-table", insert.clone(), original.clone()),
		(
			"without-table",
			format!("DROP TABLE veritas_asset_valuation; {insert}"),
			vec![V1.to_owned(), V2.to_owned()],
		),
	] {
		let zip = edited(&valued, &first, name, &sql);
		let back = imported(&zip, &valued.join(&format!("{name}-wc")));
		assert_eq!(ids(&back), expected, "{name}");
		assert!(
			back.data
				.asset_valuations
				.values()
				.all(|valuation| valuation.date != day(2027, 4, 10)),
			"{name}: the reconcile row is not a valuation"
		);
		let row = back
			.data
			.transactions
			.get(&TransactionId::new(reconcile))
			.unwrap_or_else(|| panic!("{name}: the reconcile row is still a row"));
		assert_eq!(
			(row.amount.minor(), row.notes.as_deref(), row.tombstone),
			(500, Some("Reconciliation balance adjustment"), false)
		);
		let again = valued.join(&format!("{name}-again.zip"));
		exported(&back.working_copy, &again);
		let db = db_of(&again, &valued.join(&format!("{name}-again-unpacked")));
		assert!(
			marker_rows(&db).iter().all(|file| file.id != reconcile),
			"{name}: a re-export never gives it the value-update note"
		);
	}
}
