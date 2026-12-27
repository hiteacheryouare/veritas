#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! The multi-month Budget screen's one read (`Session::budget_months`) driven
//! the way the screen drives it: every column must be exactly the month a
//! single-month read gives, across a new year and through overspending that
//! rolls over and overspending that doesn't, and every figure must be what
//! Actual computes for the exported file.

#[path = "support/children.rs"]
mod children;

use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;
use std::time::{Duration, Instant};

use serde_json::Value;
use veritas_ffi::{BudgetMonth, CancelToken, Command, Month, Session, TransactionDraft};

const TODAY: &str = "2026-12-15";
const CHECKING: &str = "0a1c000f-c328-42b8-8966-a4be59a2504b";
const GROCERIES: &str = "fc093a41-2d11-4d98-a211-e5db92205f23";
const DINING_OUT: &str = "fffcd498-80e7-4984-b378-87cee6b5625c";
const HOUSEHOLD: &str = "e2dcc389-9fe5-4b1f-93d6-0099cd592c17";
const GIFTS: &str = "30470428-ba0a-4bfc-8c4a-ba901a52c302";
const OLD_HOBBY: &str = "311c8af5-f171-410c-81a8-59b7372dc0a4";
const INTEREST: &str = "dd4b07d1-4a06-4aef-8eea-6ce1176bc565";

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
	fn new(label: &str) -> Self {
		static NEXT: AtomicUsize = AtomicUsize::new(0);
		let path = Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!(
			"ffi-budget-months-{label}-{}-{}",
			std::process::id(),
			NEXT.fetch_add(1, Ordering::Relaxed)
		));
		let _ = std::fs::remove_dir_all(&path);
		std::fs::create_dir_all(&path).unwrap();
		Scratch(path)
	}

	fn join(&self, name: &str) -> PathBuf {
		self.0.join(name)
	}
}

impl Drop for Scratch {
	fn drop(&mut self) {
		let _ = std::fs::remove_dir_all(&self.0);
	}
}

fn text(path: &Path) -> String {
	path.display().to_string()
}

fn fixture(name: &str) -> PathBuf {
	Path::new(env!("CARGO_MANIFEST_DIR")).join(format!("../../fixtures/synthetic/{name}.zip"))
}

fn import(scratch: &Scratch, name: &str) -> Arc<Session> {
	let session = block_on(Session::import_actual_zip(
		text(&fixture(name)),
		text(&scratch.join("budget")),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	session.refresh_budget_range(TODAY.to_owned()).unwrap();
	session
}

fn ym(year: i32, month: u32) -> Month {
	Month { year, month }
}

fn add_months(month: Month, step: i32) -> Month {
	let index = month.year * 12 + i32::try_from(month.month).unwrap() - 1 + step;
	Month {
		year: index.div_euclid(12),
		month: u32::try_from(index.rem_euclid(12)).unwrap() + 1,
	}
}

fn key(month: Month) -> String {
	format!("{:04}-{:02}", month.year, month.month)
}

fn window(session: &Session, first: Month, count: u32) -> Vec<BudgetMonth> {
	session
		.budget_months(first, count, TODAY.to_owned())
		.unwrap()
}

fn single(session: &Session, month: Month) -> BudgetMonth {
	session.budget_month(month, TODAY.to_owned()).unwrap()
}

fn perform(session: &Session, command: Command) {
	session.perform(command).unwrap();
}

fn spend(session: &Session, id: &str, date: &str, amount: i64, category: &str) {
	perform(
		session,
		Command::AddTransaction {
			transaction: TransactionDraft {
				id: Some(id.to_owned()),
				account_id: CHECKING.to_owned(),
				date: date.to_owned(),
				amount,
				payee_id: None,
				payee_name: Some("Cowboy Probe".to_owned()),
				category_id: Some(category.to_owned()),
				notes: None,
				cleared: false,
				splits: Vec::new(),
			},
		},
	);
}

fn set_budget(session: &Session, month: Month, category: &str, amount: i64) {
	perform(
		session,
		Command::SetBudget {
			month,
			category_id: category.to_owned(),
			amount,
		},
	);
}

fn row<'a>(sheet: &'a BudgetMonth, id: &str) -> &'a veritas_ffi::EnvelopeRow {
	sheet
		.groups
		.iter()
		.flat_map(|group| &group.envelopes)
		.find(|envelope| envelope.id == id)
		.unwrap_or_else(|| panic!("no envelope {id} in {}", key(sheet.month)))
}

/// A December that overspends one envelope without rollover (Groceries), one
/// with rollover (Dining Out, flagged since the fixture's first month), budgets
/// a hidden envelope in January and plans February, so a window from October
/// crosses the new year with both kinds of overspending in it.
fn overspent_december(session: &Session) {
	spend(
		session,
		"cowboy-dec-groceries",
		"2026-12-10",
		-60_000,
		GROCERIES,
	);
	spend(
		session,
		"cowboy-dec-dining",
		"2026-12-11",
		-80_000,
		DINING_OUT,
	);
	spend(
		session,
		"cowboy-jan-dining",
		"2027-01-05",
		-1_000,
		DINING_OUT,
	);
	spend(
		session,
		"cowboy-jan-household",
		"2027-01-20",
		-9_999,
		HOUSEHOLD,
	);
	set_budget(session, ym(2027, 1), GROCERIES, 50_000);
	set_budget(session, ym(2027, 1), GIFTS, 1_234);
	set_budget(session, ym(2027, 2), DINING_OUT, 70_000);
	perform(
		session,
		Command::SetCarryover {
			month: ym(2027, 1),
			category_id: HOUSEHOLD.to_owned(),
			carryover: true,
		},
	);
}

fn expect_singles(session: &Session, shown: &[BudgetMonth]) {
	for sheet in shown {
		assert_eq!(
			*sheet,
			single(session, sheet.month),
			"{} side by side differs from {} on its own",
			key(sheet.month),
			key(sheet.month)
		);
	}
}

fn oracle() -> Option<PathBuf> {
	let oracle = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tools/actual-oracle");
	if oracle.join("node_modules").exists() {
		return Some(oracle);
	}
	assert!(
		std::env::var_os("VERITAS_REQUIRE_ORACLE").is_none(),
		"VERITAS_REQUIRE_ORACLE is set but tools/actual-oracle/node_modules is missing"
	);
	eprintln!("skipping the Actual side: run `cargo xtask oracle setup`");
	None
}

/// What Actual computes for Veritas's export of `session`, as of `TODAY`.
fn actual_months(oracle: &Path, session: &Session, scratch: &Scratch, label: &str) -> Value {
	let zip = scratch.join(&format!("{label}.zip"));
	block_on(session.export_actual_zip(
		text(&zip),
		veritas_ffi::ActualExportOptions::default(),
		CancelToken::new(),
	))
	.unwrap();
	let output = children::output(
		std::process::Command::new("node")
			.current_dir(oracle)
			.arg("src/main.ts")
			.arg("dump")
			.arg(&zip)
			.args(["--today", TODAY]),
	)
	.expect("node runs");
	assert!(
		output.status.success(),
		"Actual couldn't read {}: {}",
		zip.display(),
		String::from_utf8_lossy(&output.stderr)
	);
	let dump: Value = serde_json::from_slice(&output.stdout).unwrap();
	dump["computed"]["months"].clone()
}

/// Every figure a column shows against Actual's own budget sheet for that
/// month. Returns how many columns Actual had a month for.
fn expect_actual(shown: &[BudgetMonth], actual: &Value) -> usize {
	let mut compared = 0;
	for sheet in shown {
		let month = key(sheet.month);
		let Some(theirs) = actual.get(&month) else {
			continue;
		};
		compared += 1;
		let summary = [
			("toBudget", sheet.to_budget),
			("forNextMonth", sheet.for_next_month),
			("fromLastMonth", sheet.from_last_month),
			("lastMonthOverspent", sheet.overspent_last_month),
			("totalIncome", sheet.income),
			("totalBudgeted", sheet.budgeted),
			("totalSpent", sheet.spent),
			("totalBalance", sheet.available),
		];
		for (name, ours) in summary {
			assert_eq!(
				Some(ours),
				theirs[name].as_i64(),
				"{month} {name}: the column shows {ours}, Actual computes {}",
				theirs[name]
			);
		}
		for group in &sheet.groups {
			let their_group = &theirs["groups"][&group.id];
			if group.is_income {
				assert_eq!(
					Some(group.spent),
					their_group["received"].as_i64(),
					"{month} income group {}",
					group.name
				);
			} else {
				assert_eq!(
					(
						Some(group.budgeted),
						Some(group.spent),
						Some(group.available)
					),
					(
						their_group["budgeted"].as_i64(),
						their_group["spent"].as_i64(),
						their_group["balance"].as_i64()
					),
					"{month} group {}",
					group.name
				);
			}
			for envelope in &group.envelopes {
				let their_row = &theirs["categories"][&envelope.id];
				if group.is_income {
					assert_eq!(
						Some(envelope.spent),
						their_row["received"].as_i64(),
						"{month} income {}",
						envelope.name
					);
				} else {
					assert_eq!(
						(
							Some(envelope.budgeted),
							Some(envelope.spent),
							Some(envelope.available),
							Some(envelope.carryover)
						),
						(
							their_row["budgeted"].as_i64(),
							their_row["spent"].as_i64(),
							their_row["balance"].as_i64(),
							their_row["carryover"].as_bool()
						),
						"{month} {}",
						envelope.name
					);
				}
			}
		}
	}
	compared
}

#[test]
fn six_months_across_the_new_year_are_six_single_months_and_what_actual_computes() {
	let scratch = Scratch::new("year");
	let session = import(&scratch, "all-features");
	overspent_december(&session);
	let shown = window(&session, ym(2026, 10), 6);
	assert_eq!(
		shown
			.iter()
			.map(|sheet| key(sheet.month))
			.collect::<Vec<_>>(),
		[
			"2026-10", "2026-11", "2026-12", "2027-01", "2027-02", "2027-03"
		]
	);
	expect_singles(&session, &shown);

	let (december, january) = (&shown[2], &shown[3]);
	assert!(
		row(december, GROCERIES).available < 0,
		"December's groceries are overspent"
	);
	assert_eq!(
		row(january, GROCERIES).available,
		50_000,
		"overspending without rollover leaves January's envelope at its budget"
	);
	assert_eq!(
		january.overspent_last_month,
		row(december, GROCERIES).available,
		"and comes out of January's To Budget instead"
	);
	assert_eq!(
		row(january, DINING_OUT).available,
		row(december, DINING_OUT).available + row(january, DINING_OUT).budgeted - 1_000,
		"rolled-over overspending carries into January's envelope"
	);
	assert!(
		row(january, GIFTS).budgeted == 1_234,
		"a hidden envelope's budget is in its column"
	);
	assert!(
		shown.iter().all(
			|sheet| sheet.groups.iter().any(|g| g.is_income) && row(sheet, INTEREST).spent >= 0
		),
		"every column has the income group"
	);
	assert!(
		shown
			.iter()
			.all(|sheet| row(sheet, OLD_HOBBY).id == OLD_HOBBY),
		"a hidden group's envelopes are in every column"
	);

	let Some(oracle) = oracle() else {
		return;
	};
	let actual = actual_months(&oracle, &session, &scratch, "year");
	assert_eq!(
		expect_actual(&shown, &actual),
		6,
		"Actual has all six months"
	);
}

#[test]
fn an_edit_in_the_third_column_reaches_every_later_column_and_undo_puts_them_back() {
	let scratch = Scratch::new("edit");
	let session = import(&scratch, "all-features");
	overspent_december(&session);
	let first = ym(2026, 10);
	let before = window(&session, first, 6);
	let december = ym(2026, 12);
	let covered = row(&before[2], GROCERIES).budgeted + 70_000;
	set_budget(&session, december, GROCERIES, covered);

	let after = window(&session, first, 6);
	expect_singles(&session, &after);
	assert_eq!(
		after[..2],
		before[..2],
		"months before the edit don't change"
	);
	assert_eq!(row(&after[2], GROCERIES).budgeted, covered);
	assert_eq!(
		row(&after[2], GROCERIES).available,
		row(&before[2], GROCERIES).available + 70_000
	);
	let over_before = row(&before[2], GROCERIES).available.min(0);
	let over_after = row(&after[2], GROCERIES).available.min(0);
	for (old, new) in before[3..].iter().zip(&after[3..]) {
		assert_eq!(
			new.to_budget,
			old.to_budget - 70_000 + (over_after - over_before),
			"{}: To Budget pays for December's 70,000 once, less the overspending it no longer covers",
			key(new.month)
		);
	}
	assert_eq!(
		after[3].overspent_last_month, over_after,
		"January's 'overspent last month' follows December"
	);

	if let Some(oracle) = oracle() {
		let actual = actual_months(&oracle, &session, &scratch, "edited");
		assert_eq!(expect_actual(&after, &actual), 6);
	}

	session.undo().unwrap();
	assert_eq!(
		window(&session, first, 6),
		before,
		"undo restores every column"
	);
	session.redo().unwrap();
	assert_eq!(
		window(&session, first, 6),
		after,
		"redo brings the edit back"
	);
}

fn carryover(sheet: &BudgetMonth, id: &str) -> bool {
	row(sheet, id).carryover
}

/// Each step must leave every column equal to its single-month read and to
/// what Actual computes, so this checks both after every one.
fn expect_window(
	session: &Session,
	scratch: &Scratch,
	first: Month,
	label: &str,
) -> Vec<BudgetMonth> {
	let shown = window(session, first, 6);
	expect_singles(session, &shown);
	if let Some(oracle) = oracle() {
		let actual = actual_months(&oracle, session, scratch, label);
		assert_eq!(
			expect_actual(&shown, &actual),
			6,
			"{label}: Actual has all six months"
		);
	}
	shown
}

#[test]
fn move_budget_rollover_and_cover_in_december_reach_every_later_column_as_actual_computes() {
	let scratch = Scratch::new("cross");
	let session = import(&scratch, "all-features");
	overspent_december(&session);
	let first = ym(2026, 11);
	let december = ym(2026, 12);
	let january = ym(2027, 1);
	let before = expect_window(&session, &scratch, first, "before");
	assert_eq!(
		before
			.iter()
			.map(|sheet| key(sheet.month))
			.collect::<Vec<_>>(),
		[
			"2026-11", "2026-12", "2027-01", "2027-02", "2027-03", "2027-04"
		]
	);
	let groceries_december = row(&before[1], GROCERIES).available;
	assert!(
		groceries_december < 0,
		"December's groceries start overspent"
	);
	assert!(!carryover(&before[1], GROCERIES));

	perform(
		&session,
		Command::MoveBudget {
			month: december,
			amount: 10_000,
			from_category_id: Some(HOUSEHOLD.to_owned()),
			to_category_id: Some(GROCERIES.to_owned()),
		},
	);
	let moved = expect_window(&session, &scratch, first, "moved");
	assert_eq!(moved[0], before[0], "November doesn't change");
	assert_eq!(
		row(&moved[1], GROCERIES).available,
		groceries_december + 10_000
	);
	assert_eq!(
		row(&moved[1], HOUSEHOLD).available,
		row(&before[1], HOUSEHOLD).available - 10_000
	);
	assert_eq!(
		moved[1].to_budget, before[1].to_budget,
		"moving budget isn't income"
	);
	assert_eq!(moved[1].budgeted, before[1].budgeted);

	perform(
		&session,
		Command::SetCarryover {
			month: december,
			category_id: GROCERIES.to_owned(),
			carryover: true,
		},
	);
	let rolled = expect_window(&session, &scratch, first, "rolled");
	assert!(
		!carryover(&rolled[0], GROCERIES),
		"November keeps its own flag"
	);
	for sheet in &rolled[1..] {
		assert!(
			carryover(sheet, GROCERIES),
			"{}: rolling over from December holds in every later month",
			key(sheet.month)
		);
	}
	let groceries_rolled = row(&rolled[1], GROCERIES).available;
	assert_eq!(
		row(&rolled[2], GROCERIES).available,
		groceries_rolled + row(&rolled[2], GROCERIES).budgeted + row(&rolled[2], GROCERIES).spent,
		"January's groceries start from December's overspending"
	);
	assert_eq!(
		rolled[2].overspent_last_month,
		moved[2].overspent_last_month - groceries_rolled,
		"and it no longer comes out of January's To Budget"
	);

	perform(
		&session,
		Command::SetCarryover {
			month: january,
			category_id: DINING_OUT.to_owned(),
			carryover: false,
		},
	);
	let stopped = expect_window(&session, &scratch, first, "stopped");
	assert!(
		carryover(&stopped[1], DINING_OUT),
		"turning rollover off in January leaves December rolling into it"
	);
	assert_eq!(
		row(&stopped[2], DINING_OUT).available,
		row(&rolled[2], DINING_OUT).available
	);
	for sheet in &stopped[2..] {
		assert!(
			!carryover(sheet, DINING_OUT),
			"{}: off from January on",
			key(sheet.month)
		);
	}

	perform(
		&session,
		Command::CoverOverspending {
			month: december,
			category_id: GROCERIES.to_owned(),
			from_category_id: None,
			amount: None,
		},
	);
	let covered = expect_window(&session, &scratch, first, "covered");
	assert_eq!(
		row(&covered[1], GROCERIES).available,
		0,
		"December's groceries are covered"
	);
	assert_eq!(
		covered[1].to_budget,
		stopped[1].to_budget + groceries_rolled
	);
	assert_eq!(
		row(&covered[2], GROCERIES).available,
		row(&stopped[2], GROCERIES).available - groceries_rolled,
		"January no longer starts in the hole"
	);

	for _ in 0..4 {
		session.undo().unwrap();
	}
	assert_eq!(
		window(&session, first, 6),
		before,
		"four undos restore every column"
	);
	for _ in 0..4 {
		session.redo().unwrap();
	}
	assert_eq!(
		window(&session, first, 6),
		covered,
		"four redos bring every step back"
	);
}

#[test]
fn every_window_is_the_run_of_single_months_it_covers() {
	let scratch = Scratch::new("sweep");
	let session = import(&scratch, "all-features");
	overspent_december(&session);
	let any = single(&session, ym(2026, 12));
	let (first, last) = (any.first_month, any.last_month);
	let mut months = Vec::new();
	let mut month = first;
	while months.len() < 120 {
		months.push(single(&session, month));
		if month == last {
			break;
		}
		month = add_months(month, 1);
	}
	assert_eq!(months.last().unwrap().month, last);
	let total = months.len();
	let mut checked = 0;
	for offset in -3..=i32::try_from(total).unwrap() + 3 {
		let start = add_months(first, offset);
		for count in 0..=8u32 {
			let shown = window(&session, start, count);
			let length = usize::try_from(count).unwrap().clamp(1, total);
			let at = usize::try_from(offset.max(0)).unwrap().min(total - length);
			assert_eq!(
				shown.len(),
				length,
				"{} × {count}: a window holds the count asked for while there are that many months",
				key(start)
			);
			assert!(
				shown[..] == months[at..at + length],
				"{} × {count}: the window is months {at}..{} of the budget",
				key(start),
				at + length
			);
			checked += 1;
		}
	}
	assert!(checked > 200, "{checked} windows");
}

#[test]
fn the_last_month_is_the_end_of_actuals_budget_bounds() {
	let scratch = Scratch::new("bounds");
	let session = import(&scratch, "all-features");
	let shown = window(&session, ym(2999, 1), 6);
	let last = shown.last().unwrap().month;
	let Some(oracle) = oracle() else {
		return;
	};
	let actual = actual_months(&oracle, &session, &scratch, "bounds");
	let newest = actual.as_object().unwrap().keys().max().unwrap().clone();
	// api/budget-months leaves out the bounds' end month (docs/oracle.md, `months`).
	assert_eq!(
		key(add_months(last, -1)),
		newest,
		"⌘→ stops at the month after the newest one Actual lists"
	);
	assert_eq!(expect_actual(&shown, &actual), 5);
}

#[test]
fn a_month_that_does_not_exist_is_refused_not_read() {
	let scratch = Scratch::new("bad");
	let session = import(&scratch, "all-features");
	for month in [ym(2026, 0), ym(2026, 13)] {
		assert!(
			session.budget_months(month, 3, TODAY.to_owned()).is_err(),
			"month {} is refused",
			month.month
		);
	}
	assert!(
		session
			.budget_months(ym(2026, 12), 3, "not a date".to_owned())
			.is_err()
	);
}

/// What the Budget screen reads after each edit with six months on screen
/// (`BudgetScreenModel.commitEditing` then `load`), on perf-100k after the
/// sheet has been invalidated by the edit, against the screen budget.
#[test]
#[cfg_attr(
	debug_assertions,
	ignore = "perf budgets are for release builds: cargo test --release -p veritas-ffi --test budget_months_journeys"
)]
fn six_months_after_an_edit_on_perf_100k_reload_within_the_screen_budget() {
	const SCREEN: Duration = Duration::from_millis(50);
	const PERF_TODAY: &str = "2026-11-15";
	let scratch = Scratch::new("perf");
	let session = block_on(Session::import_actual_zip(
		text(&fixture("perf-100k")),
		text(&scratch.join("budget")),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	let opened = Instant::now();
	while session.state().unwrap().checking {
		assert!(opened.elapsed() < Duration::from_secs(120));
		std::thread::sleep(Duration::from_millis(20));
	}
	session.refresh_budget_range(PERF_TODAY.to_owned()).unwrap();
	let november = ym(2026, 11);
	let category = session
		.budget_month(november, PERF_TODAY.to_owned())
		.unwrap()
		.groups
		.into_iter()
		.filter(|group| !group.is_income)
		.flat_map(|group| group.envelopes)
		.next()
		.unwrap()
		.id;
	let first = ym(2026, 9);
	let mut runs = Vec::new();
	let mut single_runs = Vec::new();
	for run in 0..7i64 {
		set_budget(&session, november, &category, 10_000 + run);
		let started = Instant::now();
		let shown = session
			.budget_months(first, 6, PERF_TODAY.to_owned())
			.unwrap();
		session.goals(PERF_TODAY.to_owned()).unwrap();
		session
			.to_budget_actions(november, PERF_TODAY.to_owned())
			.unwrap();
		runs.push(started.elapsed());
		assert_eq!(row(&shown[2], &category).budgeted, 10_000 + run);

		set_budget(&session, november, &category, 20_000 + run);
		let started = Instant::now();
		session
			.budget_month(november, PERF_TODAY.to_owned())
			.unwrap();
		session.goals(PERF_TODAY.to_owned()).unwrap();
		session
			.to_budget_actions(november, PERF_TODAY.to_owned())
			.unwrap();
		single_runs.push(started.elapsed());
	}
	let best = *runs.iter().min().unwrap();
	let best_single = *single_runs.iter().min().unwrap();
	eprintln!(
		"six months after an edit: best of 7 {:.2} ms; one month after an edit: {:.2} ms; budget {} ms",
		best.as_secs_f64() * 1000.0,
		best_single.as_secs_f64() * 1000.0,
		SCREEN.as_millis()
	);
	assert!(best <= SCREEN, "six months reloaded in {best:?}");
	session.close().unwrap();
}
