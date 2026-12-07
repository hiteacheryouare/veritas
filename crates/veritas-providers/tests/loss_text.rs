//! The loss lines in docs/finance/import-export.md (IMP-9) and the ones the
//! review writes are one text. Each line the review can write for a count of
//! several rows must appear in the spec with `{n}` for the count.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

use veritas_domain::{
	Account, AccountId, BudgetData, BudgetType, CivilDate, Money, SplitRole, Transaction,
	TransactionId,
};
use veritas_providers::{
	Correction, CorrectionAction, ImportInput, ImportOptions, ImportProvider, LossKind, OfxImport,
	PlanContent, ProviderId, QifImport, ReviewContext, StagedAccount, StagedAccountKind,
	StagedTransaction, StagedTransactions, review,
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
}
