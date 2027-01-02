#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! v96. What the Mac app hears while a file is imported or exported, and what
//! a cancel half way leaves behind.

use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;

use veritas_ffi::{
	ActualExportOptions, CancelToken, Command, FfiError, ImportRequest, NewAccountKind,
	NumberFormat, NumberStyle, ProgressListener, Session, YnabAccountType, YnabFile,
	YnabIncomeAnswer, YnabRequest,
};

const TODAY: &str = "2026-02-01";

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
			"ffi-progress-{}-{}",
			std::process::id(),
			NEXT.fetch_add(1, Ordering::Relaxed)
		));
		let _ = std::fs::remove_dir_all(&path);
		std::fs::create_dir_all(&path).unwrap();
		Scratch(path)
	}

	fn at(&self, name: &str) -> String {
		self.0.join(name).display().to_string()
	}

	fn names(&self) -> Vec<String> {
		let mut names: Vec<String> = std::fs::read_dir(&self.0)
			.unwrap()
			.map(|entry| entry.unwrap().file_name().to_string_lossy().into_owned())
			.collect();
		names.sort();
		names
	}
}

impl Drop for Scratch {
	fn drop(&mut self) {
		let _ = std::fs::remove_dir_all(&self.0);
	}
}

fn fixture(name: &str) -> PathBuf {
	Path::new(env!("CARGO_MANIFEST_DIR"))
		.join("../../fixtures/synthetic")
		.join(name)
}

/// Keeps what it hears, and cancels the work once it is `stop_at` percent done.
struct Ear {
	heard: Mutex<Vec<(u64, u64)>>,
	stop: Option<(u64, Arc<CancelToken>)>,
}

impl ProgressListener for Ear {
	fn moved(&self, done: u64, total: u64) {
		self.heard.lock().unwrap().push((done, total));
		if let Some((percent, token)) = &self.stop
			&& done * 100 >= total * percent
		{
			token.cancel();
		}
	}
}

fn ear(stop_at: Option<u64>) -> (Arc<CancelToken>, Arc<Ear>) {
	let token = CancelToken::new();
	let ear = Arc::new(Ear {
		heard: Mutex::default(),
		stop: stop_at.map(|percent| (percent, token.clone())),
	});
	token.report_to(ear.clone());
	(token, ear)
}

impl Ear {
	/// The total, once everything heard makes sense as one bar filling up.
	fn total(&self, what: &str) -> u64 {
		let heard = self.heard.lock().unwrap();
		let &(first, total) = heard
			.first()
			.unwrap_or_else(|| panic!("{what}: nothing heard"));
		assert_eq!(first, 0, "{what} starts empty");
		assert!(heard.len() > 3, "{what} moves on the way: {heard:?}");
		assert!(
			heard.iter().all(|(_, each)| *each == total),
			"{what} has one total"
		);
		assert!(
			heard.windows(2).all(|pair| pair[0].0 < pair[1].0),
			"{what} only goes forward: {heard:?}"
		);
		assert_eq!(heard.last(), Some(&(total, total)), "{what} ends full");
		total
	}
}

fn open(scratch: &Scratch, name: &str) -> Arc<Session> {
	block_on(Session::import_actual_zip(
		fixture(name).display().to_string(),
		scratch.at("budget"),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap()
}

fn json(session: &Session) -> Vec<u8> {
	block_on(session.export_json(CancelToken::new()))
		.unwrap()
		.bytes
}

fn rows_in(json: &[u8]) -> u64 {
	let document: serde_json::Value = serde_json::from_slice(json).unwrap();
	document["budget"]
		.as_object()
		.unwrap()
		.values()
		.filter_map(|table| table.as_array())
		.map(|rows| rows.len() as u64)
		.sum()
}

type Export = fn(&Session, Arc<CancelToken>) -> Result<Vec<u8>, FfiError>;

const FILES: [(&str, Export); 4] = [
	("JSON", |session, cancel| {
		block_on(session.export_json(cancel)).map(|file| file.bytes)
	}),
	("CSV", |session, cancel| {
		block_on(session.export_csv(TODAY.to_owned(), cancel)).map(|file| file.bytes)
	}),
	("YNAB", |session, cancel| {
		block_on(session.export_ynab_csv(TODAY.to_owned(), cancel)).map(|file| file.bytes)
	}),
	("OFX", |session, cancel| {
		block_on(session.export_ofx(1_769_947_200, TODAY.to_owned(), cancel)).map(|file| file.bytes)
	}),
];

/// OFX needs a currency, which the fixtures don't have.
fn with_currency(session: &Session) {
	session
		.perform(Command::SetCurrency {
			code: "USD".to_owned(),
		})
		.unwrap();
}

#[test]
fn every_export_says_how_many_rows_it_has_gone_over() {
	let scratch = Scratch::new();
	let session = open(&scratch, "small.zip");
	with_currency(&session);
	for (what, export) in FILES {
		let quiet = export(&session, CancelToken::new()).unwrap();
		let (token, ear) = ear(None);
		let heard = export(&session, token).unwrap();
		let total = ear.total(what);
		if what == "JSON" {
			assert_eq!(total, rows_in(&quiet) * 2, "each row is built and written");
		}
		assert_eq!(heard.len(), quiet.len(), "{what} is the same file");
	}
	let (token, ear) = ear(None);
	block_on(session.export_actual_zip(
		scratch.at("out.zip"),
		ActualExportOptions::default(),
		token,
	))
	.unwrap();
	ear.total("Actual");
}

#[test]
fn an_export_cancelled_part_way_leaves_no_file_and_the_budget_as_it_was() {
	let scratch = Scratch::new();
	let session = open(&scratch, "small.zip");
	with_currency(&session);
	let before = json(&session);
	for (what, export) in FILES {
		for percent in [1, 50, 100] {
			let (token, _) = ear(Some(percent));
			let stopped = export(&session, token);
			assert!(
				percent == 100 || matches!(stopped, Err(FfiError::Cancelled)),
				"{what} at {percent}"
			);
		}
	}
	for percent in [1, 30, 60, 99] {
		let (token, _) = ear(Some(percent));
		let stopped = block_on(session.export_actual_zip(
			scratch.at("out.zip"),
			ActualExportOptions::default(),
			token,
		));
		assert!(
			matches!(stopped, Err(FfiError::Cancelled)),
			"{percent}: {stopped:?}"
		);
		assert_eq!(scratch.names(), ["budget"], "{percent}");
	}
	assert!(json(&session) == before);
}

#[test]
fn an_actual_export_cancelled_part_way_keeps_the_file_it_would_replace() {
	let scratch = Scratch::new();
	let session = open(&scratch, "small.zip");
	std::fs::write(scratch.at("out.zip"), b"the old one").unwrap();
	let (token, _) = ear(Some(50));
	let stopped = block_on(session.export_actual_zip(
		scratch.at("out.zip"),
		ActualExportOptions::default(),
		token,
	));
	assert!(matches!(stopped, Err(FfiError::Cancelled)));
	assert_eq!(
		std::fs::read(scratch.at("out.zip")).unwrap(),
		b"the old one"
	);
	assert_eq!(scratch.names(), ["budget", "out.zip"]);
}

#[test]
fn opening_an_actual_file_says_how_far_it_is_and_a_cancel_leaves_no_budget() {
	let scratch = Scratch::new();
	let start = |cancel| {
		block_on(Session::import_actual_zip(
			fixture("small.zip").display().to_string(),
			scratch.at("budget"),
			TODAY.to_owned(),
			cancel,
		))
	};
	for percent in [1, 50, 90] {
		let (token, _) = ear(Some(percent));
		assert!(
			matches!(start(token), Err(FfiError::Cancelled)),
			"{percent}"
		);
		assert!(
			scratch.names().is_empty(),
			"{percent}: {:?}",
			scratch.names()
		);
	}
	let (token, ear) = ear(None);
	start(token).unwrap();
	ear.total("the import");
}

fn bank_file(session: &Session) -> Command {
	let account = session
		.accounts()
		.unwrap()
		.accounts
		.into_iter()
		.find(|account| !account.closed && !account.off_budget)
		.unwrap();
	Command::ImportTransactions {
		request: ImportRequest {
			file: std::fs::read(fixture("providers/ofx/checking-sgml-1252.ofx")).unwrap(),
			file_name: "checking.ofx".to_owned(),
			account_id: account.id,
			statement: 0,
			date_order: None,
			today: TODAY.to_owned(),
		},
		choices: Vec::new(),
		mark_cleared: true,
		confirm_currency: true,
		value: None,
	}
}

#[test]
fn a_bank_file_says_how_far_it_is_and_a_cancel_leaves_the_budget_as_it_was() {
	let scratch = Scratch::new();
	let session = open(&scratch, "small.zip");
	let before = json(&session);
	for percent in [1, 40, 60, 90] {
		let (token, _) = ear(Some(percent));
		let stopped = block_on(session.perform_import(bank_file(&session), token));
		assert!(
			matches!(stopped, Err(FfiError::Cancelled)),
			"{percent}: {stopped:?}"
		);
		assert!(json(&session) == before, "{percent}");
		assert!(!session.state().unwrap().can_undo, "{percent}");
	}
	let (token, ear) = ear(None);
	block_on(session.perform_import(bank_file(&session), token)).unwrap();
	ear.total("the bank file");
	assert!(json(&session) != before);
}

#[test]
fn a_ynab_import_says_how_far_it_is_and_a_cancel_leaves_no_budget() {
	let scratch = Scratch::new();
	let file = |name: &str| YnabFile {
		name: format!("My Budget-{name}"),
		bytes: std::fs::read(fixture(&format!("providers/ynab/checking-{name}"))).unwrap(),
	};
	let start = |cancel| {
		block_on(Session::create_ynab_budget(
			"Imported".to_owned(),
			scratch.at("Imported"),
			YnabRequest {
				files: vec![file("Register.csv"), file("Plan.csv")],
				format: NumberFormat {
					currency: Some("USD".to_owned()),
					style: NumberStyle::CommaDot,
					hide_decimals: false,
					symbol_first: None,
					symbol_space: None,
				},
				date_order: None,
				confirm_currency: false,
				account_types: [
					("Checking", NewAccountKind::Checking),
					("Savings", NewAccountKind::Savings),
				]
				.map(|(account, kind)| YnabAccountType {
					account: account.to_owned(),
					kind,
				})
				.to_vec(),
				income: YnabIncomeAnswer::Unanswered,
				payment: Vec::new(),
				hidden: Vec::new(),
				income_group_name: None,
				income_category_name: None,
				today: "2026-12-07".to_owned(),
			},
			cancel,
		))
	};
	for percent in [1, 50, 99] {
		let (token, _) = ear(Some(percent));
		assert!(
			matches!(start(token), Err(FfiError::Cancelled)),
			"{percent}"
		);
		assert!(
			scratch.names().is_empty(),
			"{percent}: {:?}",
			scratch.names()
		);
	}
	let (token, ear) = ear(None);
	start(token).unwrap();
	ear.total("the YNAB import");
}
