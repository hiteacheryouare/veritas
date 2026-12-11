//! The loss lines in docs/finance/import-export.md (IMP-9) and the ones the
//! review writes are one text. Each line the review can write for a count of
//! several rows must appear in the spec with `{n}` for the count.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

use veritas_domain::{
	Account, AccountId, BudgetData, BudgetType, CivilDate, Money, SplitRole, Transaction,
	TransactionId,
};
use veritas_providers::{
	Correction, CorrectionAction, ImportInput, ImportOptions, ImportProvider, LossKind,
	MAX_REJECTED_SAMPLE, OfxImport, PlanContent, ProviderId, QifImport, RejectedRow, ReviewContext,
	StagedAccount, StagedAccountKind, StagedTransaction, StagedTransactions, review,
};

type Flag = fn(&mut StagedTransaction);

fn day(d: u32) -> CivilDate {
	CivilDate::new(2026, 1, d).unwrap()
}

fn row(n: u32, change: impl Fn(&mut StagedTransaction)) -> StagedTransaction {
	let mut staged = StagedTransaction {
		account: 0,
		external_id: Some(format!("id-{n}")),
		date: day(n),
		amount: Money::from_minor(-100 * i64::from(n)),
		payee: Some(format!("Shop {n}")),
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
	};
	change(&mut staged);
	staged
}

fn spec() -> String {
	std::fs::read_to_string(
		std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
			.join("../../docs/finance/import-export.md"),
	)
	.unwrap()
	.replace("\r\n", "\n")
}

fn checking_budget() -> BudgetData {
	let mut data = BudgetData::empty(BudgetType::Envelope);
	data.accounts.insert(
		AccountId::new("checking"),
		Account {
			id: AccountId::new("checking"),
			name: "Checking".to_owned(),
			off_budget: false,
			closed: false,
			group: None,
			sort_order: 0.0,
			tombstone: false,
			last_reconciled: None,
		},
	);
	data
}

#[test]
fn every_review_loss_line_is_in_the_spec_word_for_word() {
	let data = checking_budget();
	let flags: [(&str, Flag); 8] = [
		("type mismatch", |r| r.type_mismatch = true),
		("category", |r| r.category_hint = Some("Food".to_owned())),
		("transfer", |r| r.transfer_hint = Some("Savings".to_owned())),
		("split", |r| r.split_mismatch = true),
		("future", |r| r.date = CivilDate::new(2027, 1, 1).unwrap()),
		("currency", |r| r.original_currency = true),
		("other type", |r| r.other_type = true),
		("extra fields", |r| r.extra_fields = true),
	];
	let text = spec();
	for (name, flag) in flags {
		let plan = StagedTransactions {
			accounts: vec![StagedAccount::new(
				"Checking".to_owned(),
				StagedAccountKind::Bank,
			)],
			transactions: (1..=3).map(|n| row(n, flag)).collect(),
		};
		let shown = review(
			&ReviewContext {
				data: &data,
				target: &AccountId::new("checking"),
				provider: ProviderId::OFX,
				today: day(31),
			},
			&plan,
			0,
		);
		assert_eq!(shown.losses.len(), 1, "{name}: {:?}", shown.losses);
		let line = shown.losses[0].message.replacen("3 ", "{n} ", 1);
		assert!(
			text.contains(&format!("\"{line}\"")),
			"{name}: the spec has no line `{line}`"
		);
	}
}

type Line = (LossKind, usize, String);

fn lines_of(losses: &[veritas_providers::Loss]) -> Vec<Line> {
	losses
		.iter()
		.map(|l| (l.kind, l.count, l.message.clone()))
		.collect()
}

fn reviewed_lines(data: &BudgetData, plan: &StagedTransactions) -> Vec<Line> {
	let shown = review(
		&ReviewContext {
			data,
			target: &AccountId::new("checking"),
			provider: ProviderId::OFX,
			today: day(31),
		},
		plan,
		0,
	);
	lines_of(&shown.losses)
}

fn one_statement(rows: Vec<StagedTransaction>) -> StagedTransactions {
	StagedTransactions {
		accounts: vec![StagedAccount::new(
			"Checking".to_owned(),
			StagedAccountKind::Bank,
		)],
		transactions: rows,
	}
}

fn assert_line(kind: LossKind, n: usize, expected: &str, actual: &[Line]) {
	assert_eq!(
		actual,
		[(kind, n, expected.to_owned())],
		"for a count of {n}"
	);
}

#[test]
fn l1_unreadable_rows() {
	for (n, expected) in [
		(1, "1 row couldn't be read and left out."),
		(2, "2 rows couldn't be read and left out."),
	] {
		let mut plan = one_statement(Vec::new());
		plan.accounts[0].unreadable = n;
		let actual = reviewed_lines(&checking_budget(), &plan);
		assert_line(LossKind::Unreadable, n, expected, &actual);
	}
}

#[test]
fn l5_transfers_to_this_same_account() {
	for (n, expected) in [
		(
			1,
			"1 row is marked as a transfer to this same account. It's not selected.",
		),
		(
			2,
			"2 rows are marked as a transfer to this same account. They're not selected.",
		),
	] {
		let rows = (1..=n as u32)
			.map(|d| {
				row(d, |r| {
					r.transfer_hint = Some("Checking".to_owned());
				})
			})
			.collect();
		let actual = reviewed_lines(&checking_budget(), &one_statement(rows));
		assert_line(LossKind::SameAccountTransfer, n, expected, &actual);
	}
}

#[test]
fn l7_rows_dated_before_the_starting_balance() {
	let mut data = checking_budget();
	data.transactions.insert(
		TransactionId::new("start"),
		Transaction {
			id: TransactionId::new("start"),
			account: AccountId::new("checking"),
			date: day(10),
			amount: Money::from_minor(100_000),
			payee: None,
			imported_payee: None,
			category: None,
			notes: None,
			cleared: false,
			reconciled: false,
			split: SplitRole::None,
			transfer: None,
			schedule: None,
			starting_balance: true,
			sort_order: 0.0,
			tombstone: false,
			split_error: None,
		},
	);
	for (n, expected) in [
		(
			1,
			"1 row is dated before this account's starting balance on 2026-01-10. The starting balance may already include it. It's not selected.",
		),
		(
			2,
			"2 rows are dated before this account's starting balance on 2026-01-10. The starting balance may already include them. They're not selected.",
		),
	] {
		let rows = (1..=n as u32).map(|d| row(d, |_| {})).collect();
		let actual = reviewed_lines(&data, &one_statement(rows));
		assert_line(LossKind::BeforeStartingBalance, n, expected, &actual);
	}
}

#[test]
fn l8_pending_transactions() {
	for (n, expected) in [
		(1, "1 pending transaction was left out."),
		(2, "2 pending transactions were left out."),
	] {
		let mut plan = one_statement(Vec::new());
		plan.accounts[0].pending = n;
		let actual = reviewed_lines(&checking_budget(), &plan);
		assert_line(LossKind::PendingLeftOut, n, expected, &actual);
	}
}

#[test]
fn l10_rows_that_share_an_id() {
	for (n, expected) in [
		(2, "2 rows share an id with another row in this file."),
		(3, "3 rows share an id with another row in this file."),
	] {
		let rows = (1..=n as u32)
			.map(|d| row(d, |r| r.external_id = Some("same".to_owned())))
			.collect();
		let actual = reviewed_lines(&checking_budget(), &one_statement(rows));
		assert_line(LossKind::SharedIds, n, expected, &actual);
	}
}

#[test]
fn l11_correction_records() {
	for (n, expected) in [
		(1, "1 correction record was not applied."),
		(2, "2 correction records were not applied."),
	] {
		let rows = (1..=n as u32)
			.map(|d| {
				row(d, |r| {
					r.correction = Some(Correction {
						target_id: "gone".to_owned(),
						action: CorrectionAction::Delete,
					});
				})
			})
			.collect();
		let actual = reviewed_lines(&checking_budget(), &one_statement(rows));
		assert_line(LossKind::CorrectionsNotApplied, n, expected, &actual);
	}
}

#[test]
fn l12_other_statements_in_the_file() {
	for (n, expected) in [
		(1, "1 other statement in this file wasn't imported."),
		(2, "2 other statements in this file weren't imported."),
	] {
		let mut plan = one_statement(Vec::new());
		for _ in 0..n {
			plan.accounts.push(StagedAccount::new(
				"Other".to_owned(),
				StagedAccountKind::Bank,
			));
		}
		let actual = reviewed_lines(&checking_budget(), &plan);
		assert_line(LossKind::OtherStatements, n, expected, &actual);
	}
}

#[test]
fn l16_memorized_transactions() {
	for (n, expected) in [
		(1, "1 memorized transaction was left out."),
		(2, "2 memorized transactions were left out."),
	] {
		let text = format!(
			"!Type:Bank\nD1/5/26\nT-5.00\n^\n{}",
			"!Type:Memorized\nT-1.00\n^\n".repeat(n)
		);
		let plan = QifImport
			.parse(
				&ImportInput {
					bytes: text.as_bytes(),
					file_name: "x.qif",
				},
				&ImportOptions::default(),
			)
			.unwrap();
		assert!(matches!(plan.content, PlanContent::Transactions(_)));
		assert_line(
			LossKind::MemorizedTransactions,
			n,
			expected,
			&lines_of(&plan.losses),
		);
	}
}

#[test]
fn l17_investment_and_loan_statements() {
	let file = |investments: usize, loans: usize| {
		format!(
			"<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>USD</CURDEF>\
			<BANKACCTFROM><BANKID>1</BANKID><ACCTID>1234</ACCTID><ACCTTYPE>CHECKING</ACCTTYPE></BANKACCTFROM>\
			<BANKTRANLIST><STMTTRN><TRNTYPE>DEBIT</TRNTYPE><DTPOSTED>20260105</DTPOSTED><TRNAMT>-5.00</TRNAMT><FITID>1</FITID><NAME>Shop</NAME></STMTTRN></BANKTRANLIST>\
			</STMTRS></STMTTRNRS></BANKMSGSRSV1>{}{}</OFX>",
			"<INVSTMTMSGSRSV1><INVSTMTTRNRS><INVSTMTRS><CURDEF>USD</CURDEF></INVSTMTRS></INVSTMTTRNRS></INVSTMTMSGSRSV1>"
				.repeat(investments),
			"<LOANMSGSRSV1><LOANTRNRS><LOANSTMTRS><CURDEF>USD</CURDEF></LOANSTMTRS></LOANTRNRS></LOANMSGSRSV1>"
				.repeat(loans),
		)
	};
	let parse = |text: String| {
		OfxImport
			.parse(
				&ImportInput {
					bytes: text.as_bytes(),
					file_name: "x.ofx",
				},
				&ImportOptions::default(),
			)
			.unwrap()
			.losses
	};
	let tail = "Veritas imports bank and credit-card statements only.";
	for (investments, loans, n, what) in [
		(1, 0, 1, "1 investment statement was"),
		(2, 0, 2, "2 investment statements were"),
		(0, 1, 1, "1 loan statement was"),
		(0, 2, 2, "2 loan statements were"),
	] {
		assert_line(
			LossKind::RefusedStatements,
			n,
			&format!("{what} left out. {tail}"),
			&lines_of(&parse(file(investments, loans))),
		);
	}
	for (investments, loans, first, second) in [
		(1, 1, "1 investment statement was", "1 loan statement was"),
		(
			2,
			3,
			"2 investment statements were",
			"3 loan statements were",
		),
	] {
		assert_eq!(
			lines_of(&parse(file(investments, loans))),
			[
				(
					LossKind::RefusedStatements,
					investments,
					format!("{first} left out. {tail}")
				),
				(
					LossKind::RefusedStatements,
					loans,
					format!("{second} left out. {tail}")
				),
			],
			"a file with both kinds says each on its own line, investments first"
		);
	}
}

fn assert_forms(kind: LossKind, flag: Flag, forms: [(usize, &str); 2]) {
	for (n, expected) in forms {
		let rows = (1..=n as u32).map(|d| row(d, flag)).collect();
		let actual = reviewed_lines(&checking_budget(), &one_statement(rows));
		assert_line(kind, n, expected, &actual);
	}
}

#[test]
fn l2_a_type_that_disagrees_with_the_sign() {
	assert_forms(
		LossKind::TypeDisagreesWithSign,
		|r| r.type_mismatch = true,
		[
			(
				1,
				"1 row has a type that doesn't match the sign of the amount. It's imported with the amount as given.",
			),
			(
				2,
				"2 rows have a type that doesn't match the sign of the amount. They're imported with the amount as given.",
			),
		],
	);
}

#[test]
fn l3_categories_in_the_file() {
	assert_forms(
		LossKind::CategoriesNotImported,
		|r| r.category_hint = Some("Food".to_owned()),
		[
			(1, "1 row had a category in the file that wasn't imported."),
			(2, "2 rows had a category in the file that wasn't imported."),
		],
	);
}

#[test]
fn l4_transfers_marked_in_the_file() {
	assert_forms(
		LossKind::TransfersAsOrdinary,
		|r| r.transfer_hint = Some("Savings".to_owned()),
		[
			(
				1,
				"1 row is marked as a transfer in the file. It's imported as an ordinary row. Select both legs and choose Make transfer to link them.",
			),
			(
				2,
				"2 rows are marked as transfers in the file. They're imported as ordinary rows. Select both legs and choose Make transfer to link them.",
			),
		],
	);
}

#[test]
fn l6_split_rows_that_dont_add_up() {
	assert_forms(
		LossKind::SplitMismatch,
		|r| r.split_mismatch = true,
		[
			(
				1,
				"1 split row didn't add up to its total and is imported as one row.",
			),
			(
				2,
				"2 split rows didn't add up to their total and are imported as one row.",
			),
		],
	);
}

#[test]
fn l9_rows_dated_after_today() {
	assert_forms(
		LossKind::FutureDated,
		|r| r.date = CivilDate::new(2027, 1, 1).unwrap(),
		[
			(1, "1 row is dated after today."),
			(2, "2 rows are dated after today."),
		],
	);
}

#[test]
fn l13_an_original_currency() {
	assert_forms(
		LossKind::OriginalCurrency,
		|r| r.original_currency = true,
		[
			(
				1,
				"1 row carries an original currency. It wasn't converted.",
			),
			(
				2,
				"2 rows carry an original currency. They weren't converted.",
			),
		],
	);
}

#[test]
fn l14_a_transaction_type_that_was_not_kept() {
	assert_forms(
		LossKind::TransactionTypeNotKept,
		|r| r.other_type = true,
		[
			(
				1,
				"1 row had a transaction type (such as interest, fee or transfer) that was not kept.",
			),
			(
				2,
				"2 rows had a transaction type (such as interest, fee or transfer) that was not kept.",
			),
		],
	);
}

#[test]
fn l15_bank_fields_that_are_not_kept() {
	assert_forms(
		LossKind::ExtraFields,
		|r| r.extra_fields = true,
		[
			(
				1,
				"1 row has bank fields (merchant codes, payee addresses) that Veritas doesn't keep.",
			),
			(
				2,
				"2 rows have bank fields (merchant codes, payee addresses) that Veritas doesn't keep.",
			),
		],
	);
}

fn rejected(position: String, reason: &str) -> RejectedRow {
	RejectedRow {
		account: 0,
		position,
		reason: reason.to_owned(),
	}
}

#[test]
fn l1_names_the_first_rows_it_could_not_read_by_position_and_reason() {
	let mut text = "!Type:Bank\nD1/5/26\nT-5.00\n^\n".to_owned();
	for n in 0..MAX_REJECTED_SAMPLE + 5 {
		text.push_str(if n % 2 == 0 {
			"T-1.00\n^\n"
		} else {
			"D1/6/26\n^\n"
		});
	}
	let plan = QifImport
		.parse(
			&ImportInput {
				bytes: text.as_bytes(),
				file_name: "x.qif",
			},
			&ImportOptions::default(),
		)
		.unwrap();
	let expected: Vec<RejectedRow> = (0..MAX_REJECTED_SAMPLE)
		.map(|n| {
			let reason = if n % 2 == 0 {
				"it has no date"
			} else {
				"it has no amount"
			};
			rejected(format!("line {}", 5 + 2 * n), reason)
		})
		.collect();
	assert_eq!(
		plan.rejected,
		expected,
		"the first {MAX_REJECTED_SAMPLE} of {}, in file order",
		MAX_REJECTED_SAMPLE + 5
	);
	let PlanContent::Transactions(staged) = &plan.content else {
		panic!("expected transactions");
	};
	assert_line(
		LossKind::Unreadable,
		MAX_REJECTED_SAMPLE + 5,
		"25 rows couldn't be read and left out.",
		&reviewed_lines(&checking_budget(), staged),
	);
}

#[test]
fn l1_names_an_unreadable_ofx_row_by_its_number_in_the_statement() {
	let text = "<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>USD</CURDEF>\
		<BANKACCTFROM><BANKID>1</BANKID><ACCTID>1234</ACCTID><ACCTTYPE>CHECKING</ACCTTYPE></BANKACCTFROM>\
		<BANKTRANLIST>\
		<STMTTRN><TRNTYPE>DEBIT</TRNTYPE><DTPOSTED>20260105</DTPOSTED><TRNAMT>-5.00</TRNAMT><FITID>1</FITID><NAME>Shop</NAME></STMTTRN>\
		<STMTTRN><TRNTYPE>DEBIT</TRNTYPE><DTPOSTED>20260106</DTPOSTED><TRNAMT>abc</TRNAMT><FITID>2</FITID><NAME>Shop</NAME></STMTTRN>\
		<STMTTRN><TRNTYPE>DEBIT</TRNTYPE><DTPOSTED>20260107</DTPOSTED><TRNAMT>-1.234</TRNAMT><FITID>3</FITID><NAME>Shop</NAME></STMTTRN>\
		</BANKTRANLIST></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>";
	let plan = OfxImport
		.parse(
			&ImportInput {
				bytes: text.as_bytes(),
				file_name: "x.ofx",
			},
			&ImportOptions::default(),
		)
		.unwrap();
	assert_eq!(
		plan.rejected,
		[
			rejected("transaction 2".to_owned(), "its amount isn't a number"),
			rejected(
				"transaction 3".to_owned(),
				"its amount has a fraction of a cent"
			),
		]
	);
}
