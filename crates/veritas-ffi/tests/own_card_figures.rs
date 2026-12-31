#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! Everything Veritas's own cards show, over the synthetic budgets, kept as
//! one digest per card in `golden/own_card_figures.txt`. Work on their speed
//! mustn't move one. When a figure changes on purpose, run this with
//! `VERITAS_BLESS=1` and read the diff: each line names its card.

use std::fmt::Write as _;
use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;

use veritas_ffi::{
	BillAmount, BillDate, BillDraft, BillFrequency, BillRepeat, BillRepeatEnd, CancelToken,
	CardPeriod, Command, RegisterFilter, RegisterScope, RegisterSort, RegisterSortKey, Session,
	TransactionDraft, WidgetConfig,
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

impl Drop for Scratch {
	fn drop(&mut self) {
		let _ = std::fs::remove_dir_all(&self.0);
	}
}

/// FNV-1a, which gives the same digest on every machine.
fn digest(shown: &str) -> u64 {
	shown.bytes().fold(0xcbf2_9ce4_8422_2325, |hash, byte| {
		(hash ^ u64::from(byte)).wrapping_mul(0x0100_0000_01b3)
	})
}

struct Book {
	name: &'static str,
	session: Arc<Session>,
	today: String,
	lines: String,
}

impl Book {
	/// Every card of ours on the dashboards, then each kind over `periods`.
	fn write(&mut self, when: &str, periods: &[CardPeriod]) {
		let (name, today) = (self.name, &self.today);
		let pages = block_on(
			self.session
				.dashboards(today.clone(), 1, CancelToken::new()),
		)
		.unwrap();
		let own = pages
			.iter()
			.flat_map(|page| &page.widgets)
			.filter(|widget| widget.kind.starts_with("veritas/"));
		let mut kinds = Vec::new();
		for widget in own {
			let digest = digest(&format!("{:?}", widget.view));
			writeln!(self.lines, "{name}, {when}, {}: {digest:016x}", widget.kind).unwrap();
			kinds.push((widget.kind.clone(), widget.config.clone()));
		}
		assert_eq!(kinds.len(), 5, "{name} shows all five of ours");
		for (period, year_start) in periods.iter().flat_map(|period| [(period, 1), (period, 7)]) {
			for (kind, config) in kinds.iter().filter(|(_, config)| config.period.is_some()) {
				let widget = block_on(self.session.widget_preview(
					None,
					kind.clone(),
					Some(WidgetConfig {
						period: Some(*period),
						..config.clone()
					}),
					today.clone(),
					year_start,
					CancelToken::new(),
				))
				.unwrap();
				let digest = digest(&format!("{:?}", widget.view));
				writeln!(
					self.lines,
					"{name}, {when}, {kind}, {period:?} from {year_start}: {digest:016x}"
				)
				.unwrap();
			}
		}
	}

	fn perform(&self, command: Command) {
		self.session.perform(command).unwrap();
	}
}

fn figures(name: &'static str, today: Option<&str>, periods: &[CardPeriod]) -> String {
	let scratch = Scratch(Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!(
		"ffi-own-card-figures-{name}-{}",
		std::process::id()
	)));
	let _ = std::fs::remove_dir_all(&scratch.0);
	std::fs::create_dir_all(&scratch.0).unwrap();
	let zip =
		Path::new(env!("CARGO_MANIFEST_DIR")).join(format!("../../fixtures/synthetic/{name}.zip"));
	let session = block_on(Session::import_actual_zip(
		zip.display().to_string(),
		scratch.0.join("budget").display().to_string(),
		"2026-11-18".to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	let rows = session
		.register(
			RegisterScope::All,
			RegisterFilter::default(),
			RegisterSort {
				key: RegisterSortKey::Date,
				ascending: false,
			},
			0,
			40,
		)
		.unwrap()
		.rows;
	let mut book = Book {
		name,
		session,
		today: today.map_or_else(|| rows[0].date.clone(), str::to_owned),
		lines: String::new(),
	};
	book.write("opened", periods);

	let account = book.session.accounts().unwrap().accounts[0].id.clone();
	let spent = rows
		.iter()
		.find(|row| row.category_id.is_some() && row.amount < 0)
		.unwrap();
	let (category, payee) = (spent.category_id.clone().unwrap(), spent.payee_id.clone());
	let year: i32 = book.today[..4].parse().unwrap();
	for (id, date) in [
		("card-figures-1", book.today.clone()),
		("card-figures-2", format!("{}-03-09", year - 1)),
	] {
		book.perform(Command::AddTransaction {
			transaction: TransactionDraft {
				id: Some(id.to_owned()),
				account_id: account.clone(),
				date,
				amount: -4_321,
				payee_id: payee.clone(),
				payee_name: None,
				category_id: Some(category.clone()),
				notes: None,
				cleared: false,
				splits: Vec::new(),
			},
		});
	}
	book.perform(Command::DeleteTransactions {
		transaction_ids: vec![spent.id.clone()],
	});
	book.write("after transaction edits", periods);

	book.perform(Command::RenameCategory {
		category_id: category.clone(),
		name: "Renamed".to_owned(),
	});
	for (id, date) in [
		(
			"card-figures-monthly",
			BillDate::Repeat {
				repeat: BillRepeat {
					start: book.today.clone(),
					interval: 1,
					frequency: BillFrequency::Monthly,
					patterns: Vec::new(),
					weekend: None,
					end: BillRepeatEnd::Never,
				},
			},
		),
		(
			"card-figures-once",
			BillDate::Once {
				date: book.today.clone(),
			},
		),
	] {
		book.perform(Command::CreateBill {
			bill_id: Some(id.to_owned()),
			bill: BillDraft {
				name: Some(id.to_owned()),
				payee_id: payee.clone(),
				account_id: Some(account.clone()),
				amount: BillAmount::Exact { amount: -7_700 },
				date,
				category_id: Some(category.clone()),
				auto_post: false,
				extras: None,
				filed_as: None,
				icon: None,
				lines: None,
				parties: None,
			},
		});
	}
	book.write("after a rename and two bills", periods);
	book.session.close().unwrap();
	book.lines
}

#[test]
fn every_figure_on_our_cards_is_as_it_was() {
	let long = [
		CardPeriod::ThisMonth,
		CardPeriod::LastMonths { count: 12 },
		CardPeriod::ThisYear,
	];
	let shown = [
		figures("small", None, &long),
		figures("all-features", Some("2026-11-13"), &long),
		figures("perf-100k", None, &long[1..2]),
	]
	.concat();
	let kept = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/golden/own_card_figures.txt");
	if std::env::var_os("VERITAS_BLESS").is_some() {
		std::fs::write(&kept, &shown).unwrap();
	}
	let kept = std::fs::read_to_string(kept).unwrap().replace("\r\n", "\n");
	let changed: Vec<_> = shown
		.lines()
		.zip(kept.lines())
		.filter(|(shown, kept)| shown != kept)
		.collect();
	assert!(changed.is_empty(), "these cards changed: {changed:#?}");
	assert_eq!(shown, kept);
}
