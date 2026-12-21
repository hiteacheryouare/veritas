#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! D1: the core's share of opening a budget and of switching screens, on
//! perf-100k in a release build. Each screen is timed as the app loads it on
//! arrival: the same calls in the same order (VeritasKit's screen models).
//! The budgets keep a switch well inside the page transition (about 300 ms)
//! and an open inside R-PERF-1's 400 ms, with room for a shared CI runner.
//! Each takes the fastest of seven runs. A shared runner only ever adds time,
//! so the fastest run is the one closest to what the code costs. Taking the
//! middle run went over on CI half the time with no change to the code.

use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;
use std::time::{Duration, Instant};

use veritas_ffi::{
	CancelToken, Command, Month, RegisterFilter, RegisterScope, RegisterSort, RegisterSortKey,
	Session,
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

/// The fixture's clock (`fixtures/synthetic/perf-100k`).
const TODAY: &str = "2026-11-15";
const THIS_MONTH: Month = Month {
	year: 2026,
	month: 11,
};
const OPEN: Duration = Duration::from_millis(400);
const SCREEN: Duration = Duration::from_millis(50);
const REFRESH: Duration = Duration::from_millis(30);
/// The register's page size (`RegisterModel.pageSize`).
const PAGE: u64 = 250;

/// The fastest of seven runs.
fn best(mut load: impl FnMut()) -> Duration {
	let runs: Vec<Duration> = (0..7)
		.map(|_| {
			let started = Instant::now();
			load();
			started.elapsed()
		})
		.collect();
	runs.into_iter().min().unwrap()
}

/// The fastest of seven runs, each timed after an untimed `prepare`.
fn best_after(mut prepare: impl FnMut(usize), mut load: impl FnMut()) -> Duration {
	let runs: Vec<Duration> = (0..7)
		.map(|run| {
			prepare(run);
			let started = Instant::now();
			load();
			started.elapsed()
		})
		.collect();
	runs.into_iter().min().unwrap()
}

fn wait_for_open_check(session: &Session) {
	let opened = Instant::now();
	while session.state().unwrap().checking {
		assert!(
			opened.elapsed() < Duration::from_secs(120),
			"the open check never finished"
		);
		std::thread::sleep(Duration::from_millis(20));
	}
}

/// What the Budget screen reads on arrival (`BudgetScreenModel.open`).
fn budget_screen(session: &Session) {
	session.refresh_budget_range(TODAY.to_owned()).unwrap();
	session.budget_month(THIS_MONTH, TODAY.to_owned()).unwrap();
	session.goals(TODAY.to_owned()).unwrap();
	session
		.to_budget_actions(THIS_MONTH, TODAY.to_owned())
		.unwrap();
}

/// The Budget screen showing six months, the most a wide window fits
/// (`BudgetScreenModel.open` with six months).
fn budget_screen_six_months(session: &Session) {
	session.refresh_budget_range(TODAY.to_owned()).unwrap();
	let first = Month {
		year: THIS_MONTH.year,
		month: THIS_MONTH.month - 2,
	};
	let months = session.budget_months(first, 6, TODAY.to_owned()).unwrap();
	assert_eq!(months.len(), 6);
	session.goals(TODAY.to_owned()).unwrap();
	session
		.to_budget_actions(THIS_MONTH, TODAY.to_owned())
		.unwrap();
}

/// The names Bills, Rules and the reports load (`BudgetNames.load`).
fn names(session: &Session) {
	session.payees().unwrap();
	session.accounts().unwrap();
	session.budget_month(THIS_MONTH, TODAY.to_owned()).unwrap();
}

/// A register's first page and what it shows beside it (`RegisterModel.load`).
fn register(session: &Session, scope: RegisterScope) {
	let sort = RegisterSort {
		key: RegisterSortKey::Date,
		ascending: false,
	};
	session
		.register(scope.clone(), RegisterFilter::default(), sort, 0, PAGE)
		.unwrap();
	session
		.register_totals(scope.clone(), RegisterFilter::default())
		.unwrap();
	session.tags().unwrap();
	if let RegisterScope::Account { account_id } = scope {
		session
			.balance_history(account_id, "2025-11-01".to_owned(), TODAY.to_owned())
			.unwrap();
	}
}

#[test]
#[cfg_attr(
	debug_assertions,
	ignore = "D1 screen budgets are for release builds: cargo test --release -p veritas-ffi --test screens_perf"
)]
fn opening_perf_100k_and_switching_screens_stay_within_their_budgets() {
	let scratch = Scratch(
		Path::new(env!("CARGO_TARGET_TMPDIR"))
			.join(format!("ffi-screens-perf-{}", std::process::id())),
	);
	let _ = std::fs::remove_dir_all(&scratch.0);
	std::fs::create_dir_all(&scratch.0).unwrap();
	let zip = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/perf-100k.zip");
	let budget = scratch.0.join("budget").display().to_string();
	let imported = block_on(Session::import_actual_zip(
		zip.display().to_string(),
		budget.clone(),
		CancelToken::new(),
	))
	.unwrap();
	wait_for_open_check(&imported);
	imported.close().unwrap();

	let mut over = Vec::new();
	let mut check = |what: &str, took: Duration, most: Duration| {
		let verdict = if took <= most { "ok" } else { "OVER" };
		eprintln!(
			"{verdict:>4}  {what}: best of 7 {:.2} ms, budget {} ms",
			took.as_secs_f64() * 1000.0,
			most.as_millis()
		);
		if took > most {
			over.push(what.to_owned());
		}
	};

	// Opening until the Budget screen has its month, as WorkspaceModel.open
	// and the Budget screen's first load do it. The open check then finishes
	// outside the timing, so each run starts from a closed budget.
	let runs: Vec<Duration> = (0..7)
		.map(|_| {
			let started = Instant::now();
			let session = block_on(Session::open(budget.clone(), CancelToken::new())).unwrap();
			session.overview().unwrap();
			budget_screen(&session);
			let took = started.elapsed();
			wait_for_open_check(&session);
			session.close().unwrap();
			took
		})
		.collect();
	let open = runs.into_iter().min().unwrap();
	check("open until the Budget screen reads", open, OPEN);

	let session = block_on(Session::open(budget.clone(), CancelToken::new())).unwrap();
	wait_for_open_check(&session);
	session.maintain(TODAY.to_owned()).unwrap();
	let accounts = session.accounts().unwrap().accounts;
	let sort = RegisterSort {
		key: RegisterSortKey::Date,
		ascending: false,
	};
	let biggest = accounts
		.iter()
		.filter(|account| !account.closed)
		.max_by_key(|account| {
			session
				.register(
					RegisterScope::Account {
						account_id: account.id.clone(),
					},
					RegisterFilter::default(),
					sort,
					0,
					1,
				)
				.map(|page| page.total)
				.unwrap_or_default()
		})
		.unwrap()
		.id
		.clone();

	check("Budget", best(|| budget_screen(&session)), SCREEN);
	check(
		"Budget, six months",
		best(|| budget_screen_six_months(&session)),
		SCREEN,
	);
	check(
		"Accounts",
		best(|| {
			let list = session.accounts().unwrap();
			for account in list.accounts.iter().filter(|a| a.off_budget) {
				session.loan_terms(account.id.clone()).unwrap();
			}
			session.overdue_asset_values(TODAY.to_owned()).unwrap();
		}),
		SCREEN,
	);
	check(
		"an account's register",
		best(|| {
			session.accounts().unwrap();
			register(
				&session,
				RegisterScope::Account {
					account_id: biggest.clone(),
				},
			);
		}),
		SCREEN,
	);
	check(
		"All accounts register",
		best(|| register(&session, RegisterScope::All)),
		SCREEN,
	);
	check(
		"Bills",
		best(|| {
			session.bills(TODAY.to_owned()).unwrap();
			session.upcoming(7, TODAY.to_owned()).unwrap();
			names(&session);
		}),
		SCREEN,
	);
	check(
		"Rules",
		best(|| {
			session.rules().unwrap();
			names(&session);
		}),
		SCREEN,
	);
	check(
		"Goals",
		best(|| {
			session.goals(TODAY.to_owned()).unwrap();
		}),
		SCREEN,
	);
	let envelope = session
		.budget_month(THIS_MONTH, TODAY.to_owned())
		.unwrap()
		.groups
		.into_iter()
		.find(|group| !group.is_income)
		.and_then(|group| group.envelopes.into_iter().next())
		.expect("perf-100k has an expense envelope");
	check(
		"the window's refresh after a change",
		best_after(
			|run| {
				session
					.perform(Command::SetBudget {
						month: THIS_MONTH,
						category_id: envelope.id.clone(),
						amount: 10_000 + run as i64,
					})
					.unwrap();
			},
			|| {
				session.overview().unwrap();
				session.account_identities().unwrap();
				session.category_emojis().unwrap();
				session.tags().unwrap();
			},
		),
		REFRESH,
	);
	session.close().unwrap();
	assert!(over.is_empty(), "over budget: {over:?}");
}
