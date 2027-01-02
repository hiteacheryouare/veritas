//! Make transfer (IMP-3.4, IMP-D4, IMP-E4, IMP-E5) and the import rules that
//! decide what lands in the books: attaching to a reconciled row (IMP-6.6),
//! a starting balance left alone (IMP-E6) and QIF splits (IMP-3.6).

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

use veritas_domain::{
	Account, AccountId, BudgetData, BudgetType, Category, CategoryGroupId, CategoryId, Change,
	CivilDate, ImportSource, Money, Payee, PayeeId, Row, SplitRole, Transaction, TransactionId,
	YearMonth,
};
use veritas_domain::{AccountKind, AccountMeta, AssetValuation, ValuationId, ValuationSource};
use veritas_providers::RowAction;
use veritas_reports::{Period, classify, net_profit};
use veritas_session::Command;
use veritas_session::import::{ALREADY_IMPORTED, Choice, Source, TransactionImport, preview};
use veritas_session::make_transfer::{can_make_transfer, make_transfer};
use veritas_session::valuations::below_zero_after_import;

fn date(text: &str) -> CivilDate {
	let parts: Vec<u32> = text.split('-').map(|p| p.parse().unwrap()).collect();
	CivilDate::new(i32::try_from(parts[0]).unwrap(), parts[1], parts[2]).unwrap()
}

fn world() -> BudgetData {
	let mut data = BudgetData::empty(BudgetType::Envelope);
	for (id, name, off_budget) in [
		("chk", "Checking", false),
		("chk2", "Everyday", false),
		("sav", "Savings", true),
	] {
		data.accounts.insert(
			AccountId::new(id),
			Account {
				id: AccountId::new(id),
				name: name.to_owned(),
				off_budget,
				closed: false,
				group: None,
				sort_order: 0.0,
				tombstone: false,
				last_reconciled: None,
			},
		);
		let payee = PayeeId::new(format!("to-{id}"));
		data.payee_mapping.insert(payee.clone(), payee.clone());
		data.payees.insert(
			payee.clone(),
			Payee {
				id: payee,
				name: name.to_owned(),
				transfer_account: Some(AccountId::new(id)),
				favorite: false,
				learn_categories: false,
				tombstone: false,
			},
		);
	}
	data.category_groups.insert(
		CategoryGroupId::new("g"),
		veritas_domain::CategoryGroup {
			id: CategoryGroupId::new("g"),
			name: "Bills".to_owned(),
			is_income: false,
			hidden: false,
			sort_order: 0.0,
			tombstone: false,
		},
	);
	data.categories.insert(
		CategoryId::new("rent"),
		Category {
			id: CategoryId::new("rent"),
			name: "Rent".to_owned(),
			group: CategoryGroupId::new("g"),
			is_income: false,
			hidden: false,
			sort_order: 0.0,
			tombstone: false,
		},
	);
	data
}

fn row(id: &str, account: &str, day: &str, minor: i64) -> Transaction {
	Transaction {
		id: TransactionId::new(id),
		account: AccountId::new(account),
		date: date(day),
		amount: Money::from_minor(minor),
		payee: None,
		imported_payee: None,
		category: None,
		notes: None,
		cleared: false,
		reconciled: false,
		split: SplitRole::None,
		transfer: None,
		schedule: None,
		starting_balance: false,
		sort_order: 0.0,
		tombstone: false,
		split_error: None,
	}
}

fn put(data: &mut BudgetData, rows: impl IntoIterator<Item = Row>) {
	for row in rows {
		Change::put(data, row).apply(data);
	}
}

fn add(data: &mut BudgetData, transaction: Transaction) {
	put(data, [Row::Transaction(transaction)]);
}

fn ids(list: &[&str]) -> Vec<TransactionId> {
	list.iter().map(|id| TransactionId::new(*id)).collect()
}

fn live(data: &BudgetData, id: &str) -> Transaction {
	data.transactions[&TransactionId::new(id)].clone()
}

fn month_report(data: &BudgetData, month: &str) -> (i64, i64) {
	let classification = classify(data);
	let report = net_profit(
		data,
		&classification,
		Period::month(YearMonth::parse(month).unwrap()),
	)
	.unwrap();
	(
		report.expenses.total.minor(),
		report.net_profit.total.minor(),
	)
}

#[test]
fn only_two_unlinked_rows_of_different_accounts_that_cancel_can_be_linked() {
	let mut data = world();
	add(&mut data, row("a", "chk", "2026-01-31", 50_000));
	add(&mut data, row("b", "sav", "2026-01-31", -50_000));
	add(&mut data, row("same-account", "chk", "2026-01-31", -50_000));
	add(&mut data, row("off", "sav", "2026-01-31", -49_999));
	let mut linked = row("linked", "chk2", "2026-01-31", -50_000);
	linked.transfer = Some(TransactionId::new("elsewhere"));
	add(&mut data, linked);
	let mut parent = row("parent", "chk2", "2026-01-31", -50_000);
	parent.split = SplitRole::Parent;
	add(&mut data, parent);

	assert!(can_make_transfer(&data, &ids(&["a", "b"])));
	assert!(can_make_transfer(&data, &ids(&["b", "a"])), "either order");
	assert!(!can_make_transfer(&data, &ids(&["a"])), "one row");
	assert!(!can_make_transfer(&data, &ids(&["a", "b", "off"])), "three");
	assert!(!can_make_transfer(&data, &ids(&["a", "a"])), "the same row");
	assert!(!can_make_transfer(&data, &ids(&["a", "same-account"])));
	assert!(
		!can_make_transfer(&data, &ids(&["a", "off"])),
		"1 cent apart"
	);
	assert!(!can_make_transfer(&data, &ids(&["a", "linked"])));
	assert!(
		!can_make_transfer(&data, &ids(&["a", "parent"])),
		"a split's total"
	);
	assert!(!can_make_transfer(&data, &ids(&["a", "missing"])));
	for refused in [
		ids(&["a", "same-account"]),
		ids(&["a", "off"]),
		ids(&["a", "linked"]),
		ids(&["a", "parent"]),
		ids(&["a"]),
	] {
		assert!(make_transfer(&data, &refused, None, date("2026-12-01")).is_err());
	}
}

#[test]
fn a_deleted_row_cannot_be_linked() {
	let mut data = world();
	add(&mut data, row("a", "chk", "2026-01-31", 50_000));
	let mut gone = row("b", "chk2", "2026-01-31", -50_000);
	gone.tombstone = true;
	add(&mut data, gone);
	assert!(!can_make_transfer(&data, &ids(&["a", "b"])));
}

#[test]
fn linking_changes_only_payee_transfer_and_category_imp_d4() {
	let mut data = world();
	let mut a = row("a", "chk", "2026-01-31", 50_000);
	a.category = Some(CategoryId::new("rent"));
	a.notes = Some("from the bank".to_owned());
	a.imported_payee = Some("TRANSFER IN".to_owned());
	a.cleared = true;
	let mut b = row("b", "chk2", "2026-02-02", -50_000);
	b.category = Some(CategoryId::new("rent"));
	add(&mut data, a.clone());
	add(&mut data, b.clone());
	let planned = make_transfer(&data, &ids(&["a", "b"]), None, date("2026-12-01")).unwrap();
	put(&mut data, planned);

	let (a_after, b_after) = (live(&data, "a"), live(&data, "b"));
	assert_eq!(a_after.payee, Some(PayeeId::new("to-chk2")));
	assert_eq!(b_after.payee, Some(PayeeId::new("to-chk")));
	assert_eq!(a_after.transfer, Some(TransactionId::new("b")));
	assert_eq!(b_after.transfer, Some(TransactionId::new("a")));
	assert_eq!(
		a_after.category, None,
		"two on-budget accounts: no category"
	);
	assert_eq!(b_after.category, None);
	assert_eq!(
		Transaction {
			payee: None,
			transfer: None,
			category: a.category.clone(),
			..a_after
		},
		a,
		"nothing else on the row changes, dates included"
	);
	assert_eq!(
		Transaction {
			payee: None,
			transfer: None,
			category: b.category.clone(),
			..b_after
		},
		b
	);
}

#[test]
fn between_on_and_off_budget_the_on_budget_row_keeps_its_category() {
	let mut data = world();
	let mut leaves = row("a", "chk", "2026-01-31", -50_000);
	leaves.category = Some(CategoryId::new("rent"));
	add(&mut data, leaves);
	let mut arrives = row("b", "sav", "2026-01-31", 50_000);
	arrives.category = Some(CategoryId::new("rent"));
	add(&mut data, arrives);
	let planned = make_transfer(&data, &ids(&["b", "a"]), None, date("2026-12-01")).unwrap();
	put(&mut data, planned);
	assert_eq!(live(&data, "a").category, Some(CategoryId::new("rent")));
	assert_eq!(
		live(&data, "b").category,
		None,
		"an off-budget row has none"
	);
	assert_eq!(live(&data, "a").payee, Some(PayeeId::new("to-sav")));
}

#[test]
fn a_reconciled_row_is_linked_and_stays_reconciled() {
	let mut data = world();
	let mut locked = row("a", "chk", "2026-01-31", 50_000);
	locked.reconciled = true;
	locked.cleared = true;
	add(&mut data, locked);
	add(&mut data, row("b", "chk2", "2026-01-31", -50_000));
	let planned = make_transfer(&data, &ids(&["a", "b"]), None, date("2026-12-01")).unwrap();
	put(&mut data, planned);
	let after = live(&data, "a");
	assert!(after.reconciled && after.cleared);
	assert_eq!(after.transfer, Some(TransactionId::new("b")));
}

#[test]
fn imp_e4_linking_a_budget_to_off_budget_pair_zeroes_net_profit_and_asks_for_review() {
	let mut data = world();
	add(&mut data, row("a", "chk", "2026-01-31", 50_000));
	add(&mut data, row("b", "sav", "2026-01-31", -50_000));
	let (expenses, profit) = month_report(&data, "2026-01");
	assert_eq!(
		(expenses, profit),
		(-50_000, 50_000),
		"unlinked, CHK's +50000 counts as income-sized spending, row 15"
	);
	let planned = make_transfer(&data, &ids(&["a", "b"]), None, date("2026-12-01")).unwrap();
	put(&mut data, planned);
	assert_eq!(month_report(&data, "2026-01"), (0, 0));
	let row = classify(&data)
		.get(&TransactionId::new("a"))
		.cloned()
		.unwrap();
	assert_eq!(row.decision.table_row(), 10, "an uncategorized transfer");
	assert!(row.flags.needs_review);
}

#[test]
fn imp_e4_linking_two_on_budget_legs_in_two_months_zeroes_both() {
	let mut data = world();
	add(&mut data, row("out", "chk2", "2026-01-31", -50_000));
	add(&mut data, row("in", "chk", "2026-02-02", 50_000));
	assert_eq!(month_report(&data, "2026-01"), (50_000, -50_000));
	assert_eq!(month_report(&data, "2026-02"), (-50_000, 50_000));
	let planned = make_transfer(&data, &ids(&["out", "in"]), None, date("2026-12-01")).unwrap();
	put(&mut data, planned);
	assert_eq!(month_report(&data, "2026-01"), (0, 0));
	assert_eq!(month_report(&data, "2026-02"), (0, 0));
	let row = classify(&data)
		.get(&TransactionId::new("out"))
		.cloned()
		.unwrap();
	assert_eq!(row.decision.table_row(), 4, "an on-budget transfer");
}

fn import_of(
	bytes: &str,
	name: &str,
	account: &str,
	choices: Vec<Choice>,
	mark_cleared: bool,
) -> TransactionImport {
	TransactionImport {
		bytes: bytes.as_bytes().to_vec(),
		file_name: name.to_owned(),
		account: AccountId::new(account),
		statement: 0,
		options: veritas_providers::ImportOptions::default(),
		choices,
		mark_cleared,
		confirm_currency: false,
		today: date("2026-12-01"),
		now_ms: 1_800_000_000_000.0,
		batch: "batch".to_owned(),
		value: None,
		cancel: veritas_session::CancelToken::default(),
	}
}

fn ofx(rows: &[(&str, &str, &str)]) -> String {
	let body: String = rows
		.iter()
		.map(|(id, posted, amount)| {
			format!(
				"<STMTTRN><TRNTYPE>DEBIT<DTPOSTED>{posted}<TRNAMT>{amount}<FITID>{id}<NAME>Shop</STMTTRN>\n"
			)
		})
		.collect();
	format!(
		"OFXHEADER:100\nDATA:OFXSGML\nVERSION:102\nSECURITY:NONE\nENCODING:USASCII\nCHARSET:1252\nCOMPRESSION:NONE\nOLDFILEUID:NONE\nNEWFILEUID:NONE\n\n<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>USD<BANKACCTFROM><BANKID>1<ACCTID>2<ACCTTYPE>CHECKING</BANKACCTFROM><BANKTRANLIST>\n{body}</BANKTRANLIST></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>\n"
	)
}

#[test]
fn imp_6_6_attaching_to_a_reconciled_row_stores_only_the_link() {
	let mut data = world();
	let mut typed = row("typed", "chk", "2026-01-06", -4_599);
	typed.reconciled = true;
	typed.cleared = true;
	add(&mut data, typed.clone());
	let file = ofx(&[("F1", "20260105", "-45.99")]);
	let import = import_of(
		&file,
		"jan.ofx",
		"chk",
		vec![Choice {
			row: 0,
			action: RowAction::Attach,
			existing: Some(TransactionId::new("typed")),
			toward: None,
		}],
		true,
	);
	let planned = import.plan(&data).unwrap();
	assert_eq!(planned.len(), 1, "{planned:#?}");
	let Row::ImportSource(link) = &planned[0] else {
		panic!("only the link is written: {planned:#?}");
	};
	assert_eq!(link.transaction, TransactionId::new("typed"));
	put(&mut data, planned);
	assert_eq!(
		live(&data, "typed"),
		typed,
		"payee, notes, cleared and imported_payee stay"
	);
}

#[test]
fn imp_6_9_a_qif_link_keeps_the_bank_id_actual_has_and_an_ofx_link_replaces_it() {
	let mut data = world();
	let id = TransactionId::new("typed");
	add(&mut data, row("typed", "chk", "2026-01-05", -4_250));
	let from_actual = ImportSource {
		provider: ImportSource::ACTUAL.to_owned(),
		account: AccountId::new("chk"),
		external_id: Some("F1".to_owned()),
		fingerprint: None,
		batch: ImportSource::ACTUAL.to_owned(),
	};
	data.import_sources.insert(id.clone(), from_actual.clone());
	let link = || {
		vec![Choice {
			row: 0,
			action: RowAction::Attach,
			existing: Some(id.clone()),
			toward: None,
		}]
	};

	let mut linked = data.clone();
	let qif = "!Type:Bank\nD01/05/2026\nT-42.50\nPShop\n^\n";
	let import = import_of(qif, "jan.qif", "chk", link(), false);
	put(&mut linked, import.plan(&data).unwrap());
	assert_eq!(linked.import_sources[&id], from_actual);
	let file = ofx(&[("F1", "20260105", "-42.50")]);
	let shown = preview(
		&linked,
		Source {
			bytes: file.as_bytes(),
			file_name: "jan.ofx",
		},
		&AccountId::new("chk"),
		0,
		&veritas_providers::ImportOptions::default(),
		date("2026-12-01"),
	)
	.unwrap();
	assert_eq!(shown.already_imported(), Some(ALREADY_IMPORTED));

	let other = import_of(
		&ofx(&[("S-9", "20260105", "-42.50")]),
		"jan.ofx",
		"chk",
		link(),
		false,
	);
	let mut moved = data.clone();
	let from_savings = ImportSource {
		account: AccountId::new("sav"),
		..from_actual
	};
	moved
		.import_sources
		.insert(id.clone(), from_savings.clone());
	let planned = other.plan(&moved).unwrap();
	put(&mut moved, planned);
	assert_eq!(
		moved.import_sources[&id], from_savings,
		"moved from savings"
	);

	let planned = other.plan(&data).unwrap();
	put(&mut data, planned);
	assert_eq!(data.import_sources[&id].external_id.as_deref(), Some("S-9"));
	assert_eq!(data.import_sources[&id].provider, ImportSource::OFX);
}

#[test]
fn imp_e6_a_default_import_leaves_the_starting_balance_alone() {
	let mut data = world();
	let mut start = row("start", "sav", "2026-06-01", 100_000);
	start.starting_balance = true;
	add(&mut data, start.clone());
	let file = ofx(&[
		("S1", "20260520", "-25.00"),
		("S2", "20260601", "-10.00"),
		("S3", "20260610", "30.00"),
	]);
	let import = import_of(&file, "jun.ofx", "sav", Vec::new(), false);
	let planned = import.plan(&data).unwrap();
	put(&mut data, planned);
	let balance: i64 = data
		.transactions
		.values()
		.filter(|t| !t.tombstone && t.account == AccountId::new("sav"))
		.map(|t| t.amount.minor())
		.sum();
	assert_eq!(balance, 102_000, "100000 - 1000 + 3000");
	assert_eq!(live(&data, "start"), start);
	assert_eq!(
		data.transactions
			.values()
			.filter(|t| t.starting_balance)
			.count(),
		1,
		"no starting-balance row is made"
	);
}

fn qif_split(second_line: &str) -> String {
	format!("!Type:Bank\nD1/15/26\nT-30.00\nPStore\nSFood\n$-20.00\nSGas\n{second_line}\n^\n")
}

#[test]
fn imp_3_6_a_split_that_sums_exactly_imports_as_a_parent_and_its_lines() {
	let data = world();
	let import = import_of(&qif_split("$-10.00"), "s.qif", "chk", Vec::new(), false);
	let rows = import.plan(&data).unwrap();
	let transactions: Vec<&Transaction> = rows
		.iter()
		.filter_map(|row| match row {
			Row::Transaction(t) => Some(t),
			_ => None,
		})
		.collect();
	assert_eq!(transactions.len(), 3, "{transactions:#?}");
	assert_eq!(
		transactions
			.iter()
			.filter(|t| t.split == SplitRole::Parent)
			.count(),
		1
	);
	let lines: Vec<i64> = transactions
		.iter()
		.filter(|t| matches!(t.split, SplitRole::Child { .. }))
		.map(|t| t.amount.minor())
		.collect();
	assert_eq!(lines, vec![-2_000, -1_000]);
}

#[test]
fn imp_3_6_a_split_one_cent_off_imports_one_row_with_the_total() {
	let data = world();
	let import = import_of(&qif_split("$-9.99"), "s.qif", "chk", Vec::new(), false);
	let rows = import.plan(&data).unwrap();
	let transactions: Vec<&Transaction> = rows
		.iter()
		.filter_map(|row| match row {
			Row::Transaction(t) => Some(t),
			_ => None,
		})
		.collect();
	assert_eq!(transactions.len(), 1, "{transactions:#?}");
	assert_eq!(transactions[0].amount.minor(), -3_000);
	assert_eq!(transactions[0].split, SplitRole::None);
}

/// The same file twice: the review says it is already imported instead of
/// ending at "Nothing is selected to import." One new row clears the line.
#[test]
fn importing_the_same_file_again_says_it_is_already_imported() {
	fn shown(data: &BudgetData, file: &str) -> Option<&'static str> {
		let source = Source {
			bytes: file.as_bytes(),
			file_name: "may.ofx",
		};
		let options = veritas_providers::ImportOptions::default();
		preview(
			data,
			source,
			&AccountId::new("chk"),
			0,
			&options,
			date("2026-12-01"),
		)
		.unwrap()
		.already_imported()
	}
	let mut data = world();
	let file = ofx(&[("A1", "20260505", "-12.00"), ("A2", "20260506", "-8.00")]);
	assert_eq!(shown(&data, &file), None);
	let planned = import_of(&file, "may.ofx", "chk", Vec::new(), false)
		.plan(&data)
		.unwrap();
	put(&mut data, planned);

	assert_eq!(shown(&data, &file), Some(ALREADY_IMPORTED));
	assert_eq!(
		ALREADY_IMPORTED,
		"This file is already imported. Every row in it is in the budget."
	);
	let again = import_of(&file, "may.ofx", "chk", Vec::new(), false).plan(&data);
	assert!(again.is_err(), "nothing is written the second time");

	let more = ofx(&[
		("A1", "20260505", "-12.00"),
		("A2", "20260506", "-8.00"),
		("A3", "20260507", "-3.00"),
	]);
	assert_eq!(shown(&data, &more), None);
}

/// Savings opens at 1,000.00 and is valued at 1,000.00 on 2026-01-31.
fn valued_savings() -> BudgetData {
	let mut data = world();
	add(&mut data, row("open", "sav", "2026-01-02", 100_000));
	data.asset_valuations.insert(
		ValuationId::new("v1"),
		AssetValuation {
			id: ValuationId::new("v1"),
			account: AccountId::new("sav"),
			date: date("2026-01-31"),
			value: Money::from_minor(100_000),
			source: ValuationSource::Manual,
			note: None,
			needs_review: false,
			previous_value: None,
			release: 0,
			created_at: 0,
		},
	);
	data.account_meta.insert(
		AccountId::new("sav"),
		AccountMeta {
			kind: Some(AccountKind::Asset),
			..AccountMeta::default()
		},
	);
	veritas_domain::materialize(data).unwrap()
}

fn prompt_days(data: &BudgetData, planned: &[Row]) -> Vec<(AccountId, CivilDate)> {
	below_zero_after_import(data, planned)
		.unwrap()
		.into_iter()
		.map(|found| (found.account, found.date))
		.collect()
}

/// VAL-8.4 after an import, VT-39: a transfer leg the import lands in a
/// valued account is tested there, though the file was for another account.
#[test]
fn an_imported_transfer_leg_is_tested_in_the_valued_account_it_lands_in() {
	let data = valued_savings();
	let mut into = row("in", "chk", "2026-03-12", 120_000);
	into.payee = Some(PayeeId::new("to-sav"));
	into.transfer = Some(TransactionId::new("out"));
	let mut out = row("out", "sav", "2026-03-12", -120_000);
	out.payee = Some(PayeeId::new("to-chk"));
	out.transfer = Some(TransactionId::new("in"));
	let planned = [Row::Transaction(into), Row::Transaction(out)];

	let prompts = below_zero_after_import(&data, &planned).unwrap();
	assert_eq!(
		prompts
			.iter()
			.map(|found| (found.account.clone(), found.date, found.message.as_str()))
			.collect::<Vec<_>>(),
		vec![(
			AccountId::new("sav"),
			date("2026-03-12"),
			"This leaves Savings below 0. What is it worth after this move? Enter 0 if it's gone."
		)]
	);

	let mut existing = data.clone();
	put(&mut existing, planned.clone());
	assert!(
		below_zero_after_import(&existing, &planned)
			.unwrap()
			.is_empty(),
		"rows already in the budget weren't added by this import"
	);
}

/// V-17 (d): the 01-31 value absorbs the imported deposit before it, so
/// without the import Savings holds 1,000.00 after 01-31, and with it -200.00
/// from 03-12.
#[test]
fn an_imported_deposit_before_a_value_does_not_hide_an_overdraw_after_it() {
	let data = valued_savings();
	let withdrawal = Row::Transaction(row("w", "sav", "2026-03-12", -120_000));
	let deposit = Row::Transaction(row("d", "sav", "2026-01-10", 150_000));
	let expected = vec![(AccountId::new("sav"), date("2026-03-12"))];

	assert_eq!(
		prompt_days(&data, std::slice::from_ref(&withdrawal)),
		expected
	);
	assert_eq!(
		prompt_days(&data, &[deposit.clone(), withdrawal.clone()]),
		expected
	);

	let mut after = data.clone();
	put(&mut after, vec![deposit, withdrawal]);
	let after = veritas_domain::materialize(after).unwrap();
	let balance: i64 = after
		.transactions
		.values()
		.filter(|found| found.account == AccountId::new("sav") && !found.tombstone)
		.map(|found| found.amount.minor())
		.sum();
	assert_eq!(balance, -20_000, "Savings really is below 0");
}

/// A withdrawal before the value is absorbed by it too, so it can't raise a
/// prompt in the stretch after the value.
#[test]
fn an_imported_withdrawal_before_a_value_raises_no_prompt_after_it() {
	let data = valued_savings();
	let mut spent = data.clone();
	put(
		&mut spent,
		vec![Row::Transaction(row("s", "sav", "2026-02-03", -150_000))],
	);
	let spent = veritas_domain::materialize(spent).unwrap();
	let planned = [
		Row::Transaction(row("early", "sav", "2026-01-20", -50_000)),
		Row::Transaction(row("late", "sav", "2026-02-10", 10_000)),
	];
	assert_eq!(prompt_days(&spent, &planned), vec![]);
}
