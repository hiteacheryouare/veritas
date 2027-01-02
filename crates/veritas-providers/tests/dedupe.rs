//! D86 section 3 and docs/finance/import-export.md IMP-4 to IMP-7: what a
//! review says is new, already imported, held back or matching a row already here.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod support;

use support::{parse_ofx, parse_qif, staged};
use veritas_domain::{
	Account, AccountId, BudgetData, BudgetType, CivilDate, ImportSource, Money, SplitRole,
	Transaction, TransactionId, TransactionMeta,
};
use veritas_providers::{
	CorrectionAction, DuplicateKind, HoldReason, ImportOptions, LossKind, MatchedFrom, ProviderId,
	Review, ReviewContext, RowAction, RowStatus, StagedAccount, StagedAccountKind,
	StagedTransaction, StagedTransactions, review, review_together,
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
		interest: false,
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

/// Bank ids Actual has for rows no Veritas import brought in.
#[test]
fn a_bank_id_from_actual_counts_once_and_only_for_its_kind_of_file_imp_6_9() {
	let file = || {
		vec![
			row(Some("F1"), 5, -4250, "Cafe"),
			row(Some("F2"), 6, -4250, "Cafe"),
		]
	};
	let with_id = |id: &str| {
		let mut data = budget();
		let typed = entered("t1", 5, -4250);
		data.transactions.insert(typed.id.clone(), typed);
		source(&mut data, "t1", ImportSource::ACTUAL, Some(id), None);
		data
	};
	assert_eq!(
		statuses(&run(&with_id("F1"), ProviderId::OFX, file())),
		vec![
			RowStatus::Duplicate(DuplicateKind::ExternalId),
			RowStatus::New
		]
	);
	for (data, provider) in [
		(with_id("S-9"), ProviderId::OFX),
		(with_id("F1"), ProviderId::QIF),
	] {
		let statuses = statuses(&run(&data, provider, file()));
		let matches = statuses
			.iter()
			.filter(|status| matches!(status, RowStatus::Matched { .. }))
			.count();
		assert_eq!(matches, 1, "{statuses:?}");
		assert!(statuses.contains(&RowStatus::New), "{statuses:?}");
	}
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
fn a_row_the_bank_gave_another_id_and_rows_no_one_entered_are_not_candidates_imp_6_3() {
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
fn matches_never_attach_on_their_own_and_only_one_outside_the_files_dates_is_added() {
	for (from, default) in [
		(MatchedFrom::Entered, RowAction::Skip),
		(
			MatchedFrom::Imported {
				in_file_dates: true,
			},
			RowAction::Skip,
		),
		(
			MatchedFrom::Imported {
				in_file_dates: false,
			},
			RowAction::Add,
		),
	] {
		let status = RowStatus::Matched {
			existing: TransactionId::new("a"),
			from,
			others: 0,
		};
		assert_eq!(status.default_action(), default, "{from:?}");
		assert_eq!(status.is_new(), default == RowAction::Add, "{from:?}");
		assert!(status.allows(RowAction::Attach) && status.allows(RowAction::Add));
	}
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
		"1 row is dated before this account's starting balance on 2026-01-10, which may already include it, so it isn't selected."
	);
	assert_eq!(
		message(LossKind::SameAccountTransfer).unwrap(),
		"1 row is marked as a transfer to this same account. It's not selected."
	);
	assert_eq!(
		message(LossKind::TransfersAsOrdinary).unwrap(),
		"1 row is marked as a transfer in the file. It's imported without a link to its other side. To link a pair, select both and choose Mark as Move Money."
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
			== "1 row has a type that doesn't match the sign of the amount. It's imported with the amount as given."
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

fn typed_rows_all_alike(count: usize) -> BudgetData {
	let mut data = budget();
	for n in 0..count {
		let r = entered(&format!("t{n:06}"), 10, -450);
		data.transactions.insert(r.id.clone(), r);
	}
	data
}

/// `count` typed rows and `count` file rows, each spread over `groups` amounts.
/// Within one amount every row is alike, and half the typed rows share the
/// file's payee, so the same-payee and the any-payee lookups are both used. A
/// third came from a CSV and a third from an OFX, half of them outside the
/// file's dates.
fn alike_within_each_amount(count: usize, groups: usize) -> (BudgetData, StagedTransactions) {
	let amount = |n: usize| -450 - (n % groups) as i64;
	let mut data = typed_rows_all_alike(count);
	for (id, name) in [("p-cafe", "Corner Cafe"), ("p-other", "Other Place")] {
		data.payees.insert(
			veritas_domain::PayeeId::new(id),
			veritas_domain::Payee {
				id: veritas_domain::PayeeId::new(id),
				name: name.to_owned(),
				transfer_account: None,
				favorite: false,
				learn_categories: false,
				tombstone: false,
			},
		);
	}
	for (n, typed) in data.transactions.values_mut().enumerate() {
		typed.amount = Money::from_minor(amount(n));
		typed.payee = Some(veritas_domain::PayeeId::new(if n % 2 == 0 {
			"p-cafe"
		} else {
			"p-other"
		}));
		typed.date = day(if n % 6 < 3 { 10 } else { 9 });
	}
	for n in 0..count {
		let id = format!("t{n:06}");
		match n % 3 {
			1 => source(&mut data, &id, "csv", None, Some(id.clone())),
			2 => source(&mut data, &id, "ofx", Some(&id), None),
			_ => {}
		}
	}
	let plan = plan_of(
		(0..count)
			.map(|n| row(None, 10, amount(n), "Corner Cafe"))
			.collect(),
	);
	(data, plan)
}

fn review_time(data: &BudgetData, plan: &StagedTransactions) -> std::time::Duration {
	let context = ReviewContext {
		data,
		target: &AccountId::new("checking"),
		provider: ProviderId::OFX,
		today: day(31),
	};
	let started = std::time::Instant::now();
	let _ = review(&context, plan, 0);
	started.elapsed()
}

/// One review of 4,000 alike rows against eight reviews of 500, summed. When
/// matching is linear in the rows the two cost the same; anything that grows
/// with the rows per amount or with the whole budget makes the single review
/// slower. Both are timed in turns, so a busy machine slows them alike.
#[test]
fn matching_time_grows_linearly_with_the_rows_imp_6_4() {
	let (whole, whole_plan) = alike_within_each_amount(4_000, 1);
	let pieces: Vec<_> = (0..8).map(|_| alike_within_each_amount(500, 1)).collect();
	let (mut one, mut eight) = (std::time::Duration::MAX, std::time::Duration::MAX);
	for _ in 0..15 {
		one = one.min(review_time(&whole, &whole_plan));
		eight = eight.min(
			pieces
				.iter()
				.map(|(data, plan)| review_time(data, plan))
				.sum(),
		);
	}
	let ratio = one.as_secs_f64() / eight.as_secs_f64();
	assert!(
		ratio < 2.0,
		"one review of 4,000 rows took {ratio:.1}x as long as eight of 500 ({one:?} against {eight:?})"
	);
}

#[test]
fn identical_rows_are_paired_in_id_order_and_the_rest_stay_new_imp_6_4() {
	let data = typed_rows_all_alike(3);
	let plan = plan_of((0..5).map(|_| row(None, 10, -450, "Corner Cafe")).collect());
	let result = review(
		&ReviewContext {
			data: &data,
			target: &AccountId::new("checking"),
			provider: ProviderId::OFX,
			today: day(31),
		},
		&plan,
		0,
	);
	let found: Vec<(String, usize)> = statuses(&result)
		.into_iter()
		.filter_map(|s| match s {
			RowStatus::Matched {
				existing, others, ..
			} => Some((existing.to_string(), others)),
			_ => None,
		})
		.collect();
	assert_eq!(
		found,
		vec![
			("t000000".to_owned(), 2),
			("t000001".to_owned(), 2),
			("t000002".to_owned(), 2)
		]
	);
	assert_eq!(
		statuses(&result)
			.iter()
			.filter(|s| **s == RowStatus::New)
			.count(),
		2
	);
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Origin {
	Typed,
	Csv,
	/// From this file's own bank, so with an id.
	Ofx,
}

#[derive(Clone, Debug)]
struct Here {
	id: String,
	day: u32,
	amount: i64,
	payee: &'static str,
	origin: Origin,
}

#[derive(Clone, Debug)]
struct Line {
	day: u32,
	amount: i64,
	payee: &'static str,
	has_id: bool,
}

const PAYEES: [&str; 4] = ["", "Corner Cafe", "Gas", "corner  cafe"];

struct Dice(u64);

impl Dice {
	fn roll(&mut self, bound: u64) -> u64 {
		self.0 ^= self.0 << 13;
		self.0 ^= self.0 >> 7;
		self.0 ^= self.0 << 17;
		self.0 % bound
	}

	fn payee(&mut self) -> &'static str {
		PAYEES[self.roll(4) as usize]
	}

	fn here(&mut self) -> Vec<Here> {
		let mut out: Vec<Here> = (0..self.roll(14))
			.map(|n| Here {
				id: format!("t{:02}", self.roll(40) * 100 + n),
				day: 8 + self.roll(12) as u32,
				amount: -100 * (1 + self.roll(2) as i64),
				payee: self.payee(),
				origin: [Origin::Typed, Origin::Csv, Origin::Ofx][self.roll(3) as usize],
			})
			.collect();
		out.sort_by(|a, b| a.id.cmp(&b.id));
		out.dedup_by(|a, b| a.id == b.id);
		out
	}

	fn file(&mut self) -> Vec<Line> {
		(0..self.roll(14))
			.map(|_| Line {
				day: 10 + self.roll(8) as u32,
				amount: -100 * (1 + self.roll(2) as i64),
				payee: self.payee(),
				has_id: self.roll(2) == 0,
			})
			.collect()
	}
}

fn budget_with(here: &[Here]) -> BudgetData {
	let mut data = budget();
	for of in here {
		let mut r = entered(&of.id, of.day, of.amount);
		if !of.payee.is_empty() {
			let payee_id = veritas_domain::PayeeId::new(format!("p{}", of.payee));
			data.payees.insert(
				payee_id.clone(),
				veritas_domain::Payee {
					id: payee_id.clone(),
					name: of.payee.to_owned(),
					transfer_account: None,
					favorite: false,
					learn_categories: false,
					tombstone: false,
				},
			);
			r.payee = Some(payee_id);
		}
		data.transactions.insert(r.id.clone(), r);
		match of.origin {
			Origin::Typed => {}
			Origin::Csv => source(&mut data, &of.id, "csv", None, Some(of.id.clone())),
			Origin::Ofx => source(&mut data, &of.id, "ofx", Some(&of.id), None),
		}
	}
	data
}

fn run_lines(data: &BudgetData, file: &[Line]) -> Vec<RowStatus> {
	let rows = file
		.iter()
		.enumerate()
		.map(|(n, line)| {
			let id = format!("F{n}");
			row(
				line.has_id.then_some(id.as_str()),
				line.day,
				line.amount,
				line.payee,
			)
		})
		.collect();
	statuses(&run(data, ProviderId::OFX, rows))
}

/// IMP-6.4 written the slow, obvious way: every pair of a pass, sorted by
/// distance, file order, entered first, same payee, then id, and taken greedily.
fn reference_matches(here: &[Here], file: &[Line]) -> Vec<Option<(String, MatchedFrom, usize)>> {
	let same = |a: &str, b: &str| {
		!a.is_empty()
			&& veritas_providers::normalize_payee(a) == veritas_providers::normalize_payee(b)
	};
	let fits = |line: &Line, of: &Here| {
		line.amount == of.amount
			&& line.day.abs_diff(of.day) <= 4
			&& !(line.has_id && of.origin == Origin::Ofx)
	};
	let first = file.iter().map(|line| line.day).min().unwrap_or(0);
	let last = file.iter().map(|line| line.day).max().unwrap_or(0);
	let mut out: Vec<Option<(String, MatchedFrom, usize)>> = vec![None; file.len()];
	let mut taken = std::collections::HashSet::new();
	for in_first_pass in [true, false] {
		let mut pairs = Vec::new();
		for (at, line) in file.iter().enumerate() {
			for of in here.iter().filter(|of| fits(line, of)) {
				let is_typed = of.origin == Origin::Typed;
				let inside = (first..=last).contains(&of.day);
				if (is_typed || inside) == in_first_pass {
					pairs.push((
						line.day.abs_diff(of.day),
						at,
						!is_typed,
						!same(line.payee, of.payee),
						of.id.clone(),
					));
				}
			}
		}
		pairs.sort();
		for (_, at, is_imported, _, id) in pairs {
			if out[at].is_some() || taken.contains(&id) {
				continue;
			}
			taken.insert(id.clone());
			let from = if is_imported {
				MatchedFrom::Imported {
					in_file_dates: in_first_pass,
				}
			} else {
				MatchedFrom::Entered
			};
			let others = here.iter().filter(|of| fits(&file[at], of)).count() - 1;
			out[at] = Some((id, from, others));
		}
	}
	out
}

#[test]
fn the_pairing_agrees_with_the_slow_reference_on_crowded_inputs_imp_6_4() {
	let mut dice = Dice(0x2545_f491_4f6c_dd1d);
	for round in 0..600 {
		let (here, file) = (dice.here(), dice.file());
		let got: Vec<_> = run_lines(&budget_with(&here), &file)
			.into_iter()
			.map(|status| match status {
				RowStatus::Matched {
					existing,
					from,
					others,
				} => Some((existing.to_string(), from, others)),
				_ => None,
			})
			.collect();
		assert_eq!(
			got,
			reference_matches(&here, &file),
			"round {round}: here {here:?}, file {file:?}"
		);
	}
}

#[test]
fn imported_rows_never_make_a_row_that_was_left_out_added_by_default_imp_6_4() {
	let mut dice = Dice(0x9e37_79b9_7f4a_7c15);
	let mut held = 0;
	for round in 0..600 {
		let (here, file) = (dice.here(), dice.file());
		let typed: Vec<Here> = here
			.iter()
			.filter(|of| of.origin == Origin::Typed)
			.cloned()
			.collect();
		let before = run_lines(&budget_with(&typed), &file);
		let after = run_lines(&budget_with(&here), &file);
		for (at, (before, after)) in before.iter().zip(&after).enumerate() {
			if before.default_action() == RowAction::Skip {
				held += 1;
				assert_eq!(
					after.default_action(),
					RowAction::Skip,
					"round {round}, row {at}: here {here:?}, file {file:?}"
				);
			}
		}
	}
	assert!(held > 500, "only {held} rows were left out");
}

fn imported_at(data: &mut BudgetData, id: &str, d: u32, minor: i64) {
	data.transactions
		.insert(TransactionId::new(id), entered(id, d, minor));
	source(data, id, "csv", None, Some(format!("print of {id}")));
}

fn matched(existing: &str, from: MatchedFrom, others: usize) -> RowStatus {
	RowStatus::Matched {
		existing: TransactionId::new(existing),
		from,
		others,
	}
}

const INSIDE: MatchedFrom = MatchedFrom::Imported {
	in_file_dates: true,
};
const OUTSIDE: MatchedFrom = MatchedFrom::Imported {
	in_file_dates: false,
};

#[test]
fn imp_e15_a_row_from_before_the_file_is_offered_and_the_new_one_still_added() {
	let mut data = budget();
	imported_at(&mut data, "last", 10, -450);
	let file = |first: u32| {
		vec![
			row(Some("A"), 12, -450, "Coffee Co"),
			row(Some("B"), first, -9_900, "Books"),
		]
	};
	let at = |first| statuses(&run(&data, ProviderId::OFX, file(first)))[0].clone();
	assert_eq!(at(12), matched("last", OUTSIDE, 0));
	assert_eq!(at(11), matched("last", OUTSIDE, 0));
	assert_eq!(at(10), matched("last", INSIDE, 0), "the first date counts");
}

#[test]
fn held_back_and_duplicate_rows_count_toward_the_files_dates_imp_6_4() {
	let mut data = budget();
	imported_at(&mut data, "last", 10, -450);
	source(&mut data, "gone", "ofx", Some("SEEN"), None);
	let duplicate = run(
		&data,
		ProviderId::OFX,
		vec![
			row(Some("SEEN"), 5, -100, "Old"),
			row(Some("A"), 12, -450, "Coffee Co"),
		],
	);
	assert_eq!(statuses(&duplicate)[1], matched("last", INSIDE, 0));
	let mut opening = row(Some("O"), 5, 70_000, "Opening");
	opening.transfer_hint = Some("Checking".to_owned());
	let held = run(
		&data,
		ProviderId::OFX,
		vec![opening, row(Some("A"), 12, -450, "Coffee Co")],
	);
	assert_eq!(
		statuses(&held),
		vec![
			RowStatus::HeldBack(HoldReason::TransferToSameAccount),
			matched("last", INSIDE, 0)
		]
	);
}

#[test]
fn imp_e16_one_imported_row_answers_for_one_of_two() {
	let mut data = budget();
	imported_at(&mut data, "one", 12, -800);
	let result = run(
		&data,
		ProviderId::OFX,
		vec![
			row(Some("X2"), 13, -800, "X2"),
			row(Some("X1"), 12, -800, "X1"),
		],
	);
	assert_eq!(
		statuses(&result),
		vec![RowStatus::New, matched("one", INSIDE, 0)]
	);
}

#[test]
fn imp_e18_a_typed_row_beats_a_nearer_imported_one_outside_the_file() {
	let mut data = budget();
	let typed = entered("typed", 9, -450);
	data.transactions.insert(typed.id.clone(), typed);
	imported_at(&mut data, "last", 10, -450);
	let file = vec![row(Some("A"), 11, -450, "Coffee Co")];
	assert_eq!(
		statuses(&run(&data, ProviderId::OFX, file)),
		vec![matched("typed", MatchedFrom::Entered, 1)]
	);
}

#[test]
fn an_entered_row_is_offered_before_an_imported_one_as_near_imp_6_4() {
	let mut data = budget();
	imported_at(&mut data, "a", 10, -450);
	let typed = entered("b", 12, -450);
	data.transactions.insert(typed.id.clone(), typed);
	let file = vec![
		row(None, 11, -450, "Coffee Co"),
		row(None, 10, -99, "x"),
		row(None, 12, -98, "x"),
	];
	assert_eq!(
		statuses(&run(&data, ProviderId::QIF, file))[0],
		matched("b", MatchedFrom::Entered, 1)
	);
}

#[test]
fn imp_e14_a_row_the_file_already_counts_is_not_offered_again() {
	let mut data = budget();
	let file = || {
		vec![
			row(None, 15, -450, "Coffee Co"),
			row(None, 15, -450, "Coffee Co"),
		]
	};
	let first = run(&data, ProviderId::CSV, file());
	let here = entered("one", 15, -450);
	data.transactions.insert(here.id.clone(), here);
	source(
		&mut data,
		"one",
		"csv",
		None,
		Some(first.rows[0].fingerprint.clone()),
	);
	assert_eq!(
		statuses(&run(&data, ProviderId::CSV, file())),
		vec![
			RowStatus::Duplicate(DuplicateKind::Fingerprint),
			RowStatus::New
		]
	);
}

#[test]
fn imp_e17_and_e22_two_ids_from_one_bank_are_two_rows_but_a_shared_id_is_not_an_id() {
	let mut data = budget();
	let here = entered("one", 10, -4_250);
	data.transactions.insert(here.id.clone(), here);
	source(
		&mut data,
		"one",
		"ofx",
		Some("S1"),
		Some("other wording".to_owned()),
	);
	assert_eq!(
		statuses(&run(
			&data,
			ProviderId::OFX,
			vec![row(Some("S2"), 10, -4_250, "Shop")]
		)),
		vec![RowStatus::New]
	);
	assert_eq!(
		statuses(&run(
			&data,
			ProviderId::MONARCH,
			vec![row(Some("S1"), 10, -4_250, "Shop")]
		)),
		vec![matched("one", INSIDE, 0)],
		"another source's id says nothing about this one"
	);
	assert_eq!(
		statuses(&run(
			&data,
			ProviderId::OFX,
			vec![
				row(Some("S1"), 10, -4_250, "Shop"),
				row(Some("S1"), 10, -1_000, "Fee")
			]
		)),
		vec![matched("one", INSIDE, 0), RowStatus::New]
	);
}

#[test]
fn imp_e25_two_of_the_files_accounts_going_into_one_share_its_rows() {
	let mut data = budget();
	let typed = entered("typed", 15, -450);
	data.transactions.insert(typed.id.clone(), typed);
	let mut plan = plan_of(vec![
		row(None, 15, -450, "Coffee Co"),
		row(None, 15, -450, "Coffee Co"),
	]);
	plan.accounts.push(plan.accounts[0].clone());
	plan.transactions[1].account = 1;
	let reviews = review_together(
		&ReviewContext {
			data: &data,
			target: &AccountId::new("checking"),
			provider: ProviderId::CSV,
			today: day(31),
		},
		&plan,
		&[0, 1],
	);
	assert_eq!(
		reviews.iter().flat_map(statuses).collect::<Vec<_>>(),
		vec![matched("typed", MatchedFrom::Entered, 0), RowStatus::New]
	);
}
