#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! The YNAB import journey as the Mac app walks it (docs/finance/ynab-import-export.md,
//! contract v49): preview, answer what blocks, import into a new budget, undo.

use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;

use veritas_ffi::{
	CancelToken, FfiError, NewAccountKind, NumberFormat, NumberStyle, Session, YnabAccountType,
	YnabBlocker, YnabFile, YnabIncomeAnswer, YnabPlacement, YnabRequest, ynab_preview,
};

struct Unpark(Thread);

impl Wake for Unpark {
	fn wake(self: Arc<Self>) {
		self.0.unpark();
	}
}

fn block_on<F: Future>(future: F) -> F::Output {
	let waker = Waker::from(Arc::new(Unpark(std::thread::current())));
	let mut context = Context::from_waker(&waker);
	let mut future = pin!(future);
	loop {
		if let Poll::Ready(output) = future.as_mut().poll(&mut context) {
			return output;
		}
		std::thread::park();
	}
}

struct Scratch(PathBuf);

impl Scratch {
	fn new() -> Self {
		static NEXT: AtomicUsize = AtomicUsize::new(0);
		let path = Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!(
			"ffi-ynab-{}-{}",
			std::process::id(),
			NEXT.fetch_add(1, Ordering::Relaxed)
		));
		let _ = std::fs::remove_dir_all(&path);
		std::fs::create_dir_all(&path).unwrap();
		Scratch(path)
	}
}

impl Drop for Scratch {
	fn drop(&mut self) {
		let _ = std::fs::remove_dir_all(&self.0);
	}
}

fn fixture(name: &str) -> Vec<u8> {
	std::fs::read(
		Path::new(env!("CARGO_MANIFEST_DIR"))
			.join("../../fixtures/synthetic/providers/ynab")
			.join(name),
	)
	.unwrap()
}

fn usd() -> NumberFormat {
	NumberFormat {
		currency: Some("USD".to_owned()),
		style: NumberStyle::CommaDot,
		hide_decimals: false,
		symbol_first: None,
		symbol_space: None,
	}
}

fn request(files: Vec<YnabFile>, types: &[(&str, NewAccountKind)]) -> YnabRequest {
	YnabRequest {
		files,
		format: usd(),
		date_order: None,
		confirm_currency: false,
		account_types: types
			.iter()
			.map(|(account, kind)| YnabAccountType {
				account: (*account).to_owned(),
				kind: *kind,
			})
			.collect(),
		income: YnabIncomeAnswer::Unanswered,
		payment: Vec::new(),
		hidden: Vec::new(),
		income_group_name: None,
		income_category_name: None,
		today: "2026-12-07".to_owned(),
	}
}

fn pair() -> Vec<YnabFile> {
	vec![
		YnabFile {
			name: "My Budget-Register.csv".to_owned(),
			bytes: fixture("checking-Register.csv"),
		},
		YnabFile {
			name: "My Budget-Plan.csv".to_owned(),
			bytes: fixture("checking-Plan.csv"),
		},
	]
}

#[test]
fn the_review_blocks_until_every_account_has_a_type_and_then_imports() {
	let scratch = Scratch::new();
	let untyped = block_on(ynab_preview(request(pair(), &[]), CancelToken::new())).unwrap();
	assert!(untyped.blockers.iter().any(
		|blocker| matches!(blocker, YnabBlocker::AccountTypes { accounts } if accounts.len() == 2)
	));
	assert_eq!(untyped.summary.register_records, 6);
	assert_eq!(untyped.summary.imported, 6);
	assert!(untyped.accounts.iter().all(|line| line.proposed.is_none()));

	let types = [
		("Checking", NewAccountKind::Checking),
		("Savings", NewAccountKind::Savings),
	];
	let ready = block_on(ynab_preview(request(pair(), &types), CancelToken::new())).unwrap();
	assert!(ready.blockers.is_empty(), "{:?}", ready.blockers);
	assert_eq!(ready.summary.accounts, 2);
	assert!(
		ready
			.categories
			.iter()
			.all(|line| line.placement == YnabPlacement::Expense)
	);
	assert_eq!(ready.groups.len(), 2);

	let path = scratch.0.join("Imported");
	let session = block_on(Session::create_ynab_budget(
		"Imported".to_owned(),
		path.display().to_string(),
		request(pair(), &types),
		CancelToken::new(),
	))
	.unwrap();
	let accounts = session.accounts().unwrap().accounts;
	assert_eq!(accounts.len(), 2);
	let checking = accounts
		.iter()
		.find(|account| account.name == "Checking")
		.unwrap();
	assert_eq!(checking.total, 250_000 + 320_000 - 8_412 - 30_000 - 120_000);

	assert_eq!(
		session.state().unwrap().undo_name.as_deref(),
		Some("Import from YNAB")
	);
	session.undo().unwrap();
	assert!(session.accounts().unwrap().accounts.is_empty());
	assert_eq!(
		session.state().unwrap().redo_name.as_deref(),
		Some("Import from YNAB")
	);
	session.redo().unwrap();
	let restored = session.accounts().unwrap().accounts;
	assert_eq!(restored.len(), 2);
	assert_eq!(
		restored
			.iter()
			.find(|account| account.name == "Checking")
			.unwrap()
			.total,
		checking.total
	);
}

#[test]
fn a_file_with_no_readable_row_names_the_refused_rows_and_why() {
	let register = "Account,Flag,Date,Payee,Category Group/Category,Category Group,Category,Memo,Outflow,Inflow,Cleared\nCHK,,01/20/2026,A,,,,,abc,,Cleared\nCHK,,01/21/2026,B,,,,,,xyz,Cleared\n";
	let files = vec![YnabFile {
		name: "Budget-Register.csv".to_owned(),
		bytes: register.as_bytes().to_vec(),
	}];
	let preview = block_on(ynab_preview(request(files, &[]), CancelToken::new())).unwrap();
	assert!(preview.blockers.contains(&YnabBlocker::NothingReadable));
	assert_eq!(preview.summary.refused, 2);
	let named: Vec<(u32, &str)> = preview
		.refused
		.iter()
		.map(|refusal| (refusal.number, refusal.reason.as_str()))
		.collect();
	assert_eq!(
		named,
		[
			(2, "its amount isn't a number"),
			(3, "its amount isn't a number")
		]
	);
}

#[test]
fn a_different_currency_comes_with_the_sentence_the_user_confirms() {
	let register = "Account,Flag,Date,Payee,Category Group/Category,Category Group,Category,Memo,Outflow,Inflow,Cleared\nCHK,,01/20/2026,A,,,,,\u{20ac}5.00,,Cleared\n";
	let files = vec![YnabFile {
		name: "Budget-Register.csv".to_owned(),
		bytes: register.as_bytes().to_vec(),
	}];
	let preview = block_on(ynab_preview(request(files, &[]), CancelToken::new())).unwrap();
	let message = preview.blockers.iter().find_map(|blocker| match blocker {
		YnabBlocker::Currency { message, .. } => Some(message.as_str()),
		_ => None,
	});
	assert_eq!(
		message,
		Some(
			"This file's amounts use \u{20ac} and this budget is in USD. Amounts are imported as written, without conversion."
		)
	);
}

#[test]
fn a_blocked_request_makes_no_budget() {
	let scratch = Scratch::new();
	let path = scratch.0.join("Imported");
	let refused = block_on(Session::create_ynab_budget(
		"Imported".to_owned(),
		path.display().to_string(),
		request(pair(), &[]),
		CancelToken::new(),
	));
	assert!(matches!(refused, Err(FfiError::Invalid { .. })));
	assert!(!path.exists());
}

#[test]
fn a_ynab_four_register_is_refused_with_its_name() {
	let files = vec![YnabFile {
		name: "ynab4-Register.csv".to_owned(),
		bytes: fixture("ynab4-Register.csv"),
	}];
	match block_on(ynab_preview(request(files, &[]), CancelToken::new())) {
		Err(FfiError::Invalid { message }) => assert!(message.contains("YNAB 4"), "{message}"),
		other => panic!("{other:?}"),
	}
}

#[test]
fn a_cancelled_preview_is_cancelled() {
	let cancel = CancelToken::new();
	cancel.cancel();
	assert!(matches!(
		block_on(ynab_preview(request(pair(), &[]), cancel)),
		Err(FfiError::Cancelled)
	));
}

#[test]
fn a_chosen_off_budget_or_loan_type_carries_the_import_warnings() {
	let register = "Account,Flag,Date,Payee,Category Group/Category,Category Group,Category,Memo,Outflow,Inflow,Cleared\nHome loan,,01/20/2026,A,,,,,,10.00,Cleared\nChecking,,01/21/2026,B,,,,,5.00,,Cleared\n";
	let files = vec![YnabFile {
		name: "Budget-Register.csv".to_owned(),
		bytes: register.as_bytes().to_vec(),
	}];
	let asking = request(
		files,
		&[
			("Home loan", NewAccountKind::Mortgage),
			("Checking", NewAccountKind::Checking),
		],
	);
	let preview = block_on(ynab_preview(asking, CancelToken::new())).unwrap();
	let warnings = |name: &str| {
		preview
			.accounts
			.iter()
			.find(|line| line.name == name)
			.unwrap()
			.warnings
			.clone()
	};
	assert!(warnings("Checking").is_empty());
	let loan = warnings("Home loan");
	assert_eq!(loan.len(), 2);
	assert_eq!(
		loan[0],
		"Rows imported into an off-budget account count as changes in its value, not as income or spending."
	);
	assert!(loan[1].starts_with("This account is a loan."));
}

#[test]
fn a_blank_income_group_name_blocks_and_the_income_group_is_listed() {
	let typed = [
		("Checking", NewAccountKind::Checking),
		("Savings", NewAccountKind::Savings),
	];
	let preview = block_on(ynab_preview(request(pair(), &typed), CancelToken::new())).unwrap();
	assert_eq!(preview.income_group, "Income");
	assert_eq!(
		preview.income_categories.first().map(String::as_str),
		Some("Starting Balances")
	);

	let mut blank = request(pair(), &typed);
	blank.income_group_name = Some(String::new());
	let blocked = block_on(ynab_preview(blank, CancelToken::new())).unwrap();
	assert!(blocked.blockers.iter().any(|blocker| matches!(
		blocker,
		YnabBlocker::Names { problems } if problems.iter().any(|text| text == "Name the income group.")
	)));
}

#[test]
fn a_cancelled_preview_answers_cancelled() {
	let cancel = CancelToken::new();
	cancel.cancel();
	let outcome = block_on(ynab_preview(request(pair(), &[]), cancel));
	assert!(matches!(outcome, Err(FfiError::Cancelled)));
}
