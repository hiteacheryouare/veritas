//! D86 section 3 and docs/finance/import-export.md IMP-4 to IMP-7: what a
//! review says is new, already imported, held back or matching a typed row.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod support;

use support::{parse_ofx, parse_qif, staged};
use veritas_domain::{
	Account, AccountId, BudgetData, BudgetType, CivilDate, ImportSource, Money, SplitRole,
	Transaction, TransactionId, TransactionMeta,
};
use veritas_providers::{
	CorrectionAction, DuplicateKind, HoldReason, ImportOptions, LossKind, ProviderId, Review,
	ReviewContext, RowAction, RowStatus, StagedAccount, StagedAccountKind, StagedTransaction,
	StagedTransactions, review,
};

fn day(d: u32) -> CivilDate {
	CivilDate::new(2026, 1, d).unwrap()
}

fn budget() -> BudgetData {
	let mut data = BudgetData::empty(BudgetType::Envelope);
	for (id, name) in [("checking", "Checking"), ("savings", "Savings")] {
		data.accounts.insert(
			AccountId::new(id),
			Account {
				id: AccountId::new(id),
				name: name.to_owned(),
				off_budget: false,
				closed: false,
				group: None,
				sort_order: 0.0,
				tombstone: false,
				last_reconciled: None,
			},
		);
	}
	data
}

fn entered(id: &str, d: u32, minor: i64) -> Transaction {
	Transaction {
		id: TransactionId::new(id),
		account: AccountId::new("checking"),
		date: day(d),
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

fn row(id: Option<&str>, d: u32, minor: i64, payee: &str) -> StagedTransaction {
	StagedTransaction {
		account: 0,
		external_id: id.map(str::to_owned),
		date: day(d),
		amount: Money::from_minor(minor),
		payee: Some(payee.to_owned()),
		memo: None,
		check_number: None,
		category_hint: None,
		transfer_hint: None,
		splits: Vec::new(),
		split_mismatch: false,
		type_mismatch: false,
		other_type: false,
		extra_fields: false,
		original_currency: false,
		correction: None,
		csv: None,
	}
}

fn plan_of(rows: Vec<StagedTransaction>) -> StagedTransactions {
	StagedTransactions {
		accounts: vec![StagedAccount::new(
			"Checking".to_owned(),
			StagedAccountKind::Bank,
		)],
		transactions: rows,
	}
}

fn run(data: &BudgetData, provider: ProviderId, rows: Vec<StagedTransaction>) -> Review {
	let plan = plan_of(rows);
	review(
		&ReviewContext {
			data,
			target: &AccountId::new("checking"),
			provider,
			today: day(31),
		},
		&plan,
		0,
	)
}

fn statuses(review: &Review) -> Vec<RowStatus> {
	review.rows.iter().map(|r| r.status.clone()).collect()
}

fn source(
	data: &mut BudgetData,
	transaction: &str,
	provider: &str,
	id: Option<&str>,
	print: Option<String>,
) {
	data.import_sources.insert(
		TransactionId::new(transaction),
		ImportSource {
			provider: provider.to_owned(),
			account: AccountId::new("checking"),
			external_id: id.map(str::to_owned),
			fingerprint: print,
			batch: "b".to_owned(),
		},
	);
}

#[test]
fn a_seen_id_is_skipped_even_when_its_row_was_deleted_imp_6_1() {
	let mut data = budget();
	let mut gone = entered("t1", 1, -450);
	gone.tombstone = true;
	data.transactions.insert(gone.id.clone(), gone);
	source(&mut data, "t1", "ofx", Some("F1"), None);
	let result = run(
		&data,
		ProviderId::OFX,
		vec![
			row(Some("F1"), 1, -450, "Cafe"),
			row(Some("F2"), 1, -450, "Cafe"),
		],
	);
	assert_eq!(
		statuses(&result),
		vec![
			RowStatus::Duplicate(DuplicateKind::ExternalId),
			RowStatus::New
		]
	);
}

#[test]
fn ids_are_scoped_to_the_provider_and_the_account_imp_6_1() {
	let mut data = budget();
	source(&mut data, "t1", "qif", Some("F1"), None);
	assert_eq!(
		statuses(&run(
			&data,
			ProviderId::OFX,
			vec![row(Some("F1"), 1, -450, "x")]
		)),
		vec![RowStatus::New]
	);
	let mut elsewhere = budget();
	source(&mut elsewhere, "t1", "ofx", Some("F1"), None);
	elsewhere
		.import_sources
		.get_mut(&TransactionId::new("t1"))
		.unwrap()
		.account = AccountId::new("savings");
	assert_eq!(
		statuses(&run(
			&elsewhere,
			ProviderId::OFX,
			vec![row(Some("F1"), 1, -450, "x")]
		)),
		vec![RowStatus::New]
	);
}

#[test]
fn identical_repeats_in_a_file_are_one_row_and_a_shared_id_keeps_both_imp_6_2() {
	let data = budget();
	let repeated = run(
		&data,
		ProviderId::OFX,
		vec![
			row(Some("F1"), 1, -450, "Cafe"),
			row(Some("F1"), 1, -450, "Cafe"),
		],
	);
	assert_eq!(
		statuses(&repeated),
		vec![
			RowStatus::New,
			RowStatus::Duplicate(DuplicateKind::RepeatedInFile)
		]
	);
	let shared = run(
		&data,
		ProviderId::OFX,
		vec![
			row(Some("F1"), 1, -450, "Cafe"),
			row(Some("F1"), 2, -900, "Bakery"),
		],
	);
	assert_eq!(statuses(&shared), vec![RowStatus::New, RowStatus::New]);
	assert!(
		shared
			.losses
			.iter()
			.any(|l| l.kind == LossKind::SharedIds && l.count == 2)
	);
}

#[test]
fn two_identical_coffees_stay_two_rows_and_a_reimport_adds_none() {
	let mut data = budget();
	let file = || {
		vec![
			row(None, 2, -450, "Blue Bottle"),
			row(None, 2, -450, "  BLUE  bottle "),
		]
	};
	let first = run(&data, ProviderId::QIF, file());
	assert!(statuses(&first).iter().all(|s| *s == RowStatus::New));
	assert_ne!(first.rows[0].fingerprint, first.rows[1].fingerprint);
	for (i, r) in first.rows.iter().enumerate() {
		source(
			&mut data,
			&format!("t{i}"),
			"qif",
			None,
			Some(r.fingerprint.clone()),
		);
	}
	let again = run(&data, ProviderId::QIF, file());
	assert!(
		statuses(&again)
			.iter()
			.all(|s| *s == RowStatus::Duplicate(DuplicateKind::Fingerprint))
	);
	let overlap = run(
		&data,
		ProviderId::QIF,
		vec![
			row(None, 2, -450, "Blue Bottle"),
			row(None, 2, -450, "Blue Bottle"),
			row(None, 2, -450, "Blue Bottle"),
		],
	);
	assert_eq!(
		statuses(&overlap)
			.iter()
			.filter(|s| **s == RowStatus::New)
			.count(),
		1,
		"a third coffee is new"
	);
}

#[test]
fn a_row_with_an_id_is_not_judged_by_its_fingerprint() {
	let mut data = budget();
	let print =
		veritas_providers::fingerprint(&AccountId::new("checking"), day(2), -450, "cafe", 0);
	source(&mut data, "t1", "ofx", Some("F1"), Some(print));
	assert_eq!(
		statuses(&run(
			&data,
			ProviderId::OFX,
			vec![row(Some("F2"), 2, -450, "Cafe")]
		)),
		vec![RowStatus::New]
	);
}

#[test]
fn typed_rows_are_offered_one_to_one_nearest_first_and_never_taken_twice_imp_6_4() {
	let mut data = budget();
	for (id, d, minor) in [
		("a", 10, -1200),
		("b", 13, -1200),
		("c", 20, -1200),
		("d", 10, -999),
	] {
		let r = entered(id, d, minor);
		data.transactions.insert(r.id.clone(), r);
	}
	let result = run(
		&data,
		ProviderId::OFX,
		vec![
			row(Some("F1"), 12, -1200, "Lunch"),
			row(Some("F2"), 12, -1200, "Lunch"),
			row(Some("F3"), 12, -1200, "Lunch"),
			row(Some("F4"), 16, -1200, "Lunch"),
		],
	);
	let existing: Vec<Option<String>> = statuses(&result)
		.into_iter()
		.map(|s| match s {
			RowStatus::Matched { existing, .. } => Some(existing.to_string()),
			RowStatus::New => None,
			other => panic!("unexpected {other:?}"),
		})
		.collect();
	assert_eq!(
		existing,
		vec![
			Some("b".to_owned()),
			Some("a".to_owned()),
			None,
			Some("c".to_owned())
		],
		"nearest first, each typed row once; the third lunch has none left"
	);
}

#[test]
fn nearest_date_wins_over_file_order() {
	let mut data = budget();
	let typed = entered("a", 10, -5000);
	data.transactions.insert(typed.id.clone(), typed);
	let result = run(
		&data,
		ProviderId::OFX,
		vec![
			row(Some("far"), 13, -5000, "x"),
			row(Some("near"), 11, -5000, "x"),
		],
	);
	assert_eq!(statuses(&result)[0], RowStatus::New);
	assert!(matches!(statuses(&result)[1], RowStatus::Matched { .. }));
}

#[test]
fn the_window_is_four_days_inclusive_and_the_amount_must_be_exact() {
	let mut data = budget();
	let typed = entered("a", 10, -1200);
	data.transactions.insert(typed.id.clone(), typed);
	let at = |d, minor| {
		statuses(&run(
			&data,
			ProviderId::OFX,
			vec![row(Some("F"), d, minor, "x")],
		))[0]
			.clone()
	};
	assert!(matches!(at(14, -1200), RowStatus::Matched { .. }));
	assert_eq!(at(15, -1200), RowStatus::New);
	assert_eq!(at(10, -1201), RowStatus::New);
}

#[test]
fn only_rows_the_user_entered_are_candidates_imp_6_3() {
	let mut data = budget();
	let mut deleted = entered("deleted", 10, -500);
	deleted.tombstone = true;
	let mut line = entered("line", 10, -500);
	line.split = SplitRole::Child {
		parent: TransactionId::new("p"),
	};
	let mut opening = entered("opening", 10, -500);
	opening.starting_balance = true;
	let adjusted = entered("adjusted", 10, -500);
	data.transaction_meta.insert(
		adjusted.id.clone(),
		TransactionMeta {
			adjustment: true,
			needs_actual: None,
		},
	);
	let imported = entered("imported", 10, -500);
	source(&mut data, "imported", "ofx", Some("OLD"), None);
	let mut elsewhere = entered("elsewhere", 10, -500);
	elsewhere.account = AccountId::new("savings");
	let mut parent = entered("parent", 10, -500);
	parent.split = SplitRole::Parent;
	let mut reconciled = entered("reconciled", 10, -500);
	reconciled.reconciled = true;
	for r in [
		deleted, line, opening, adjusted, imported, elsewhere, parent, reconciled,
	] {
		data.transactions.insert(r.id.clone(), r);
	}
	let result = run(
		&data,
		ProviderId::OFX,
		vec![row(Some("F"), 10, -500, "x"), row(Some("G"), 10, -500, "x")],
	);
	let existing: Vec<String> = statuses(&result)
		.into_iter()
		.filter_map(|s| match s {
			RowStatus::Matched { existing, .. } => Some(existing.to_string()),
			_ => None,
		})
		.collect();
	assert_eq!(
		existing,
		vec!["parent".to_owned(), "reconciled".to_owned()],
		"a split parent and a reconciled row both count; lower id first"
	);
}

#[test]
fn matches_default_to_leaving_the_row_out_and_never_attach_on_their_own() {
	let status = RowStatus::Matched {
		existing: TransactionId::new("a"),
		others: 0,
	};
	assert_eq!(status.default_action(), RowAction::Skip);
	assert!(status.allows(RowAction::Attach) && status.allows(RowAction::Add));
	assert!(!RowStatus::New.allows(RowAction::Attach));
	assert!(!RowStatus::Duplicate(DuplicateKind::ExternalId).allows(RowAction::Add));
	assert!(!RowStatus::CorrectionNotApplied.allows(RowAction::Add));
	assert!(RowStatus::HeldBack(HoldReason::BeforeStartingBalance).allows(RowAction::Add));
	assert_eq!(
		RowStatus::HeldBack(HoldReason::BeforeStartingBalance).default_action(),
		RowAction::Skip
	);
}

#[test]
fn rows_before_the_starting_balance_and_opening_balances_are_held_back_imp_4_3_imp_3_5() {
	let mut data = budget();
	let mut start = entered("start", 10, 100_000);
	start.starting_balance = true;
	data.transactions.insert(start.id.clone(), start);
	let mut opening = row(None, 12, 500_000, "Opening Balance");
	opening.transfer_hint = Some("checking".to_owned());
	let mut to_savings = row(None, 13, -2000, "Move");
	to_savings.transfer_hint = Some("Savings".to_owned());
	let result = run(
		&data,
		ProviderId::QIF,
		vec![
			row(None, 5, -2500, "Old"),
			row(None, 10, -1000, "On the day"),
			opening,
			to_savings,
		],
	);
	assert_eq!(
		statuses(&result),
		vec![
			RowStatus::HeldBack(HoldReason::BeforeStartingBalance),
			RowStatus::New,
			RowStatus::HeldBack(HoldReason::TransferToSameAccount),
			RowStatus::New,
		]
	);
	let message = |kind| {
		result
			.losses
			.iter()
			.find(|l| l.kind == kind)
			.map(|l| l.message.clone())
	};
	assert_eq!(
		message(LossKind::BeforeStartingBalance).unwrap(),
		"1 row is dated before this account's starting balance on 2026-01-10. The starting balance may already include it. It's not selected."
	);
	assert_eq!(
		message(LossKind::SameAccountTransfer).unwrap(),
		"1 row is marked as a transfer to this same account. It's not selected."
	);
	assert_eq!(
		message(LossKind::TransfersAsOrdinary).unwrap(),
		"1 row is marked as a transfer in the file. It's imported as an ordinary row. Select both legs and choose Make transfer to link them."
	);
}

#[test]
fn corrections_never_edit_an_existing_row_imp_7_1() {
	let mut data = budget();
	source(&mut data, "t7", "ofx", Some("7"), None);
	let mut replace = row(Some("8"), 3, -4500, "Fixed");
	replace.correction = Some(veritas_providers::Correction {
		target_id: "7".to_owned(),
		action: CorrectionAction::Replace,
	});
	let mut replace_unseen = row(Some("9"), 3, -4500, "Fixed");
	replace_unseen.correction = Some(veritas_providers::Correction {
		target_id: "unknown".to_owned(),
		action: CorrectionAction::Replace,
	});
	let mut delete = row(Some("10"), 3, 0, "Gone");
	delete.correction = Some(veritas_providers::Correction {
		target_id: "unknown".to_owned(),
		action: CorrectionAction::Delete,
	});
	let result = run(
		&data,
		ProviderId::OFX,
		vec![replace, replace_unseen, delete],
	);
	assert_eq!(
		statuses(&result),
		vec![
			RowStatus::CorrectionNotApplied,
			RowStatus::New,
			RowStatus::CorrectionNotApplied
		]
	);
	let loss = result
		.losses
		.iter()
		.find(|l| l.kind == LossKind::CorrectionsNotApplied)
		.unwrap();
	assert_eq!(
		(loss.count, loss.message.as_str()),
		(2, "2 correction records were not applied.")
	);
}

#[test]
fn the_ledger_balance_and_a_foreign_currency_come_back_with_the_review() {
	let mut data = budget();
	data.format.currency_code = Some("USD".to_owned());
	let plan = parse_ofx("providers/ofx/checking-sgml-1252.ofx").unwrap();
	let staged = staged(&plan);
	let target = AccountId::new("checking");
	let reviewed = |data: &BudgetData| {
		review(
			&ReviewContext {
				data,
				target: &target,
				provider: ProviderId::OFX,
				today: day(31),
			},
			staged,
			0,
		)
	};
	let result = reviewed(&data);
	assert_eq!(result.ledger_balance.unwrap().amount.minor(), 123_456);
	assert!(result.currency_mismatch.is_none());
	data.format.currency_code = Some("JPY".to_owned());
	let mismatch = reviewed(&data).currency_mismatch.unwrap();
	assert_eq!(
		(mismatch.file.as_str(), mismatch.budget.as_str()),
		("USD", "JPY")
	);
}

#[test]
fn a_real_file_reviewed_twice_after_importing_it_adds_nothing() {
	let plan = parse_ofx("providers/ofx/checking-sgml-1252.ofx").unwrap();
	let staged = staged(&plan);
	let mut data = budget();
	let context = |data: &BudgetData| {
		review(
			&ReviewContext {
				data,
				target: &AccountId::new("checking"),
				provider: ProviderId::OFX,
				today: CivilDate::new(2026, 2, 1).unwrap(),
			},
			staged,
			0,
		)
	};
	let first = context(&data);
	assert!(first.rows.iter().all(|r| r.status == RowStatus::New));
	assert!(
		first
			.losses
			.iter()
			.any(|l| l.message == "2 rows couldn't be read and left out.")
	);
	assert!(
		first
			.losses
			.iter()
			.any(|l| l.message == "1 pending transaction was left out.")
	);
	assert!(first.losses.iter().any(|l| {
		l.message
			.starts_with("1 row has a type that doesn't match the sign")
	}));
	for r in &first.rows {
		let id = staged.transactions[r.index].external_id.clone();
		source(
			&mut data,
			&format!("t{}", r.index),
			"ofx",
			id.as_deref(),
			Some(r.fingerprint.clone()),
		);
	}
	let second = context(&data);
	assert!(
		second
			.rows
			.iter()
			.all(|r| r.status == RowStatus::Duplicate(DuplicateKind::ExternalId))
	);
	let qif = parse_qif("providers/qif/checking.qif", ImportOptions::default()).unwrap();
	let qif_first = review(
		&ReviewContext {
			data: &budget(),
			target: &AccountId::new("checking"),
			provider: ProviderId::QIF,
			today: day(31),
		},
		support::staged(&qif),
		0,
	);
	let held = qif_first
		.rows
		.iter()
		.filter(|r| matches!(r.status, RowStatus::HeldBack(_)))
		.count();
	assert_eq!(held, 1, "the opening balance record");
}

#[test]
fn an_opening_balance_is_held_back_under_the_files_own_account_name_imp_3_5() {
	let mut data = budget();
	if let Some(account) = data.accounts.get_mut(&AccountId::new("checking")) {
		account.name = "Everyday".to_owned();
	}
	let mut opening = row(None, 12, 500_000, "Opening Balance");
	opening.transfer_hint = Some("Checking".to_owned());
	let mut plan = plan_of(vec![opening, row(None, 13, -1000, "Coffee")]);
	plan.accounts[0].declared_name = Some("Checking".to_owned());
	let context = ReviewContext {
		data: &data,
		target: &AccountId::new("checking"),
		provider: ProviderId::QIF,
		today: day(31),
	};
	let result = review(&context, &plan, 0);
	assert_eq!(
		statuses(&result),
		vec![
			RowStatus::HeldBack(HoldReason::TransferToSameAccount),
			RowStatus::New
		]
	);
	plan.accounts[0].declared_name = None;
	let result = review(&context, &plan, 0);
	assert_eq!(
		statuses(&result)[0],
		RowStatus::New,
		"a file with no account name has nothing to compare, so the row stays a plain row"
	);
}

#[test]
fn a_correction_listed_before_its_target_is_not_applied_imp_7_1() {
	let data = budget();
	let mut replace = row(Some("B"), 5, -1500, "Fixed");
	replace.correction = Some(veritas_providers::Correction {
		target_id: "A".to_owned(),
		action: CorrectionAction::Replace,
	});
	let result = run(
		&data,
		ProviderId::OFX,
		vec![replace, row(Some("A"), 5, -1000, "Original")],
	);
	assert_eq!(
		statuses(&result),
		vec![RowStatus::CorrectionNotApplied, RowStatus::New]
	);
}

#[test]
fn a_type_the_plan_doesnt_keep_is_listed_l14() {
	let data = budget();
	let mut interest = row(Some("I"), 5, 107, "Interest");
	interest.other_type = true;
	let mut fee = row(Some("F"), 6, -500, "Fee");
	fee.other_type = true;
	let one = run(&data, ProviderId::OFX, vec![interest.clone()]);
	let two = run(
		&data,
		ProviderId::OFX,
		vec![interest, fee, row(Some("D"), 7, -100, "Plain")],
	);
	let line = |review: &Review| {
		review
			.losses
			.iter()
			.find(|l| l.kind == LossKind::TransactionTypeNotKept)
			.map(|l| l.message.clone())
	};
	assert_eq!(
		line(&one).unwrap(),
		"1 row had a transaction type (such as interest, fee or transfer) that was not kept."
	);
	assert_eq!(
		line(&two).unwrap(),
		"2 rows had a transaction type (such as interest, fee or transfer) that was not kept."
	);
}
