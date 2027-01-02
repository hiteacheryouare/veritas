#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! Wrapped, the statements' header and income statement, and tax setup
//! through the exported API (R-WRAP-1, R-WRAP-2, R-REP-7, R-REP-8). Wrapped's
//! net-worth change and category totals are checked against Actual's own
//! summary card code; the header name and tax mappings against a reopen, undo
//! and Actual reading the exported file.

#[path = "support/actual_file.rs"]
mod actual_file;
#[path = "support/children.rs"]
mod children;
#[path = "support/closing.rs"]
mod closing;

use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;

use serde_json::{Value, json};
use veritas_ffi::{
	CancelToken, Command, DepositCadence, EntityKind, FfiError, Month, NumberStyle, Session,
	TaxBucket, TaxBucketChange, TaxSummary, TaxTagChange, TaxTagMeaning, TransactionDraft,
	WrappedFact, WrappedReport,
};

const TODAY: &str = "2026-11-13";
const NOVEMBER: Month = Month {
	year: 2026,
	month: 11,
};

const CHECKING: &str = "0a1c000f-c328-42b8-8966-a4be59a2504b";
const INCOME: &str = "3c1699a5-522a-435e-86dc-93d900a14f0e";
const GROCERIES: &str = "fc093a41-2d11-4d98-a211-e5db92205f23";
const HOUSEHOLD: &str = "e2dcc389-9fe5-4b1f-93d6-0099cd592c17";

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
			"ffi-insights-{label}-{}-{}",
			std::process::id(),
			NEXT.fetch_add(1, Ordering::Relaxed)
		));
		let _ = std::fs::remove_dir_all(&path);
		std::fs::create_dir_all(&path).unwrap();
		Scratch(path)
	}

	fn budget(&self) -> String {
		self.0.join("budget").display().to_string()
	}

	fn join(&self, name: &str) -> String {
		self.0.join(name).display().to_string()
	}
}

impl Drop for Scratch {
	fn drop(&mut self) {
		let _ = std::fs::remove_dir_all(&self.0);
	}
}

fn fixture(name: &str) -> String {
	Path::new(env!("CARGO_MANIFEST_DIR"))
		.join(format!("../../fixtures/synthetic/{name}.zip"))
		.display()
		.to_string()
}

fn import(scratch: &Scratch) -> Arc<Session> {
	let session = block_on(Session::import_actual_zip(
		fixture("all-features"),
		scratch.budget(),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	session.budget_month(NOVEMBER, TODAY.to_owned()).unwrap();
	session
}

fn reopen(scratch: &Scratch, session: Arc<Session>) -> Arc<Session> {
	session.close().unwrap();
	let session = children::while_no_child_starts(|| {
		block_on(Session::open(
			scratch.budget(),
			TODAY.to_owned(),
			CancelToken::new(),
		))
		.unwrap()
	});
	session.budget_month(NOVEMBER, TODAY.to_owned()).unwrap();
	session
}

fn export(session: &Session, zip: &str) {
	block_on(session.export_actual_zip(
		zip.to_owned(),
		veritas_ffi::ActualExportOptions::default(),
		CancelToken::new(),
	))
	.unwrap();
}

fn perform(session: &Session, command: Command) {
	session.perform(command).unwrap();
}

fn refused(session: &Session, command: Command) {
	assert!(
		matches!(session.perform(command), Err(FfiError::Invalid { .. })),
		"expected Invalid"
	);
}

fn entry(account: &str, date: &str, amount: i64, category: &str, notes: &str) -> Command {
	Command::AddTransaction {
		transaction: TransactionDraft {
			id: None,
			account_id: account.to_owned(),
			date: date.to_owned(),
			amount,
			payee_id: None,
			payee_name: None,
			category_id: Some(category.to_owned()),
			notes: (!notes.is_empty()).then(|| notes.to_owned()),
			cleared: true,
			splits: Vec::new(),
		},
	}
}

fn wrapped(session: &Session, year: i32) -> WrappedReport {
	block_on(session.wrapped(year, TODAY.to_owned(), CancelToken::new())).unwrap()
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

fn node(oracle: &Path, args: &[&str]) -> Value {
	let output = children::output(
		std::process::Command::new("node")
			.current_dir(oracle)
			.arg("src/main.ts")
			.args(args)
			.args(["--today", TODAY]),
	)
	.expect("node runs");
	assert!(
		output.status.success(),
		"the oracle failed on {args:?}: {}",
		String::from_utf8_lossy(&output.stderr)
	);
	serde_json::from_slice(&output.stdout).unwrap()
}

fn veritas_rows(dump: &Value, table: &str, key: &str) -> Vec<(String, String)> {
	let mut rows: Vec<(String, String)> = dump["tables"][table]["rows"]
		.as_array()
		.unwrap()
		.iter()
		.map(|row| {
			let mut columns = row.as_object().unwrap().iter();
			let value = columns
				.find(|(name, _)| name.as_str() != key)
				.map(|(_, value)| value.as_str().unwrap_or_default().to_owned())
				.unwrap_or_default();
			(row[key].as_str().unwrap().to_owned(), value)
		})
		.collect();
	rows.sort();
	rows
}

/// A summary card summing every row from `first`'s month to `last`, narrowed
/// by `conditions`, as Actual's dashboard would compute it.
fn summary_request(id: &str, first: &str, last: &str, conditions: Value) -> Value {
	json!({
		"id": id,
		"type": "summary-card",
		"meta": {
			"timeFrame": {"mode": "static", "start": first, "end": last},
			"conditions": conditions,
		},
		"firstDayOfWeekIdx": "0",
	})
}

#[test]
fn wrapped_agrees_with_the_statements_and_with_actuals_own_sums() {
	let scratch = Scratch::new("wrapped");
	let session = import(&scratch);
	perform(&session, entry(CHECKING, "2026-03-05", 1500, GROCERIES, ""));
	perform(
		&session,
		entry(CHECKING, "2026-04-09", -2500, HOUSEHOLD, "lamp"),
	);

	let years = [(2025, "2025-12-31"), (2026, TODAY)];
	let mut requests = Vec::new();
	let mut expected = Vec::new();
	for (year, last) in years {
		let first = format!("{year}-01-01");
		let report = wrapped(&session, year);
		assert_eq!(
			(report.first.as_str(), report.last.as_str()),
			(first.as_str(), last)
		);
		assert!(report.has_data, "{year}");

		let statement =
			block_on(session.income_statement(first.clone(), last.to_owned(), CancelToken::new()))
				.unwrap();
		assert_eq!(statement.total_revenue.total, report.total_in, "{year}");
		assert_eq!(statement.total_expenses.total, report.total_out, "{year}");
		assert_eq!(statement.net_income.total, report.net, "{year}");
		for groups in [&statement.revenue, &statement.expenses] {
			for group in groups {
				let categories: i64 = group.categories.iter().map(|line| line.total).sum();
				assert_eq!(categories, group.total);
			}
		}
		assert!(
			statement
				.expenses
				.iter()
				.rev()
				.skip(1)
				.all(|group| group.group_id.is_some()),
			"uncategorized spending comes last"
		);

		let closing = block_on(session.balance_sheet(last.to_owned(), CancelToken::new())).unwrap();
		assert_eq!(closing.net_worth, report.net_worth_end, "{year}");
		let equity =
			block_on(session.owners_equity(first.clone(), last.to_owned(), CancelToken::new()))
				.unwrap();
		assert_eq!(equity.opening, report.net_worth_start, "{year}");
		assert_eq!(equity.closing - equity.opening, report.net_worth_change);
		assert_eq!(equity.unexplained, 0);

		let shares: i64 = report
			.top_categories
			.iter()
			.map(|category| category.share)
			.sum::<i64>()
			+ report.shares.other_categories.unwrap_or(0);
		assert_eq!(shares, 1000, "{year}: categories and Everything else");
		let group_shares: i64 = report
			.top_groups
			.iter()
			.map(|group| group.share)
			.sum::<i64>()
			+ report.shares.other_groups.unwrap_or(0);
		assert_eq!(group_shares, 1000, "{year}: groups and Everything else");
		assert_eq!(
			report
				.shares
				.out_vs_in
				.zip(report.shares.net)
				.map(|(out, net)| out + net),
			(report.total_in > 0).then_some(1000)
		);
		assert!(report.fun_facts.iter().all(|fact| match fact {
			WrappedFact::TopCategoryShare {
				category_id,
				tenths,
			} =>
				*category_id == report.top_categories[0].category_id
					&& *tenths == report.top_categories[0].share,
			WrappedFact::NoSpendShare {
				days,
				evaluated_days,
				..
			} => days <= evaluated_days,
			_ => true,
		}));

		requests.push(summary_request(
			&format!("worth-{year}"),
			&first,
			last,
			json!([]),
		));
		expected.push((format!("worth-{year}"), report.net_worth_change));
		for category in &report.top_categories {
			let id = format!("category-{year}-{}", category.category_id);
			requests.push(summary_request(
				&id,
				&first,
				last,
				json!([{"field": "category", "op": "is", "value": category.category_id, "type": "id"}]),
			));
			expected.push((id, -category.total));
		}
	}
	assert!(wrapped(&session, 2026).no_spend.current.is_some());
	assert!(matches!(
		block_on(session.wrapped(2027, TODAY.to_owned(), CancelToken::new())),
		Err(FfiError::Invalid { .. })
	));

	let Some(oracle) = oracle() else {
		return;
	};
	let zip = scratch.join("wrapped.zip");
	export(&session, &zip);
	let file = scratch.join("summaries.json");
	std::fs::write(&file, Value::Array(requests).to_string()).unwrap();
	let theirs = node(&oracle, &["widgets", &zip, &file]);
	for (id, ours) in expected {
		let result = &theirs[id.as_str()];
		assert!(result.get("error").is_none(), "{id}: {result}");
		assert_eq!(result["data"]["total"], json!(ours), "{id}");
	}
}

fn month_after(month: &Month) -> Month {
	if month.month == 12 {
		Month {
			year: month.year + 1,
			month: 1,
		}
	} else {
		Month {
			year: month.year,
			month: month.month + 1,
		}
	}
}

#[test]
fn wrapped_monthly_spending_is_each_months_expenses_and_its_share_of_out() {
	// v18, FC-8's monthly series: one bar per month of the period, each the
	// income statement's expenses for that month (CLS-6 expense_total), with
	// its share of total out rounded on its own.
	let scratch = Scratch::new("wrapped-months");
	let session = import(&scratch);
	perform(
		&session,
		entry(CHECKING, "2026-03-05", 1500, GROCERIES, "refund"),
	);
	for year in [2025, 2026] {
		let report = wrapped(&session, year);
		assert!(!report.months.is_empty(), "{year}");
		let last = &report.months.last().unwrap().month;
		assert_eq!(
			format!("{}-{:02}", last.year, last.month),
			report.last[..7],
			"{year} runs to the period's last month"
		);
		for pair in report.months.windows(2) {
			assert_eq!(
				pair[1].month,
				month_after(&pair[0].month),
				"{year}: no gaps"
			);
		}
		for bar in &report.months {
			let first = format!("{}-{:02}-01", bar.month.year, bar.month.month);
			let end = {
				let next = month_after(&bar.month);
				let next_first = chrono::NaiveDate::from_ymd_opt(next.year, next.month, 1).unwrap();
				let month_end = next_first
					.pred_opt()
					.unwrap()
					.format("%Y-%m-%d")
					.to_string();
				month_end.min(report.last.clone())
			};
			let statement =
				block_on(session.income_statement(first.clone(), end, CancelToken::new())).unwrap();
			assert_eq!(bar.total, statement.total_expenses.total, "{year} {first}");
			let expected_share = (report.total_out > 0).then(|| {
				let scaled = i128::from(bar.total) * 1000;
				let whole = i128::from(report.total_out);
				let rounded = (scaled.abs() * 2 + whole) / (whole * 2);
				i64::try_from(if scaled < 0 { -rounded } else { rounded }).unwrap()
			});
			assert_eq!(bar.share, expected_share, "{year} {first}");
		}
		if report.months.len() == 12 {
			let sum: i64 = report.months.iter().map(|bar| bar.total).sum();
			assert_eq!(sum, report.total_out, "{year}: a whole year adds up to out");
		}
		let biggest = report.biggest_month.as_ref().unwrap();
		assert!(
			report
				.months
				.iter()
				.any(|bar| bar.month == biggest.month && bar.total == biggest.total),
			"{year}: the biggest month is one of the bars"
		);
	}
}

#[test]
fn wrapped_editorial_figures_keep_fc_8s_identities() {
	// v24, FC-8 N1 to N4 on a real import: each figure agrees with the report
	// figures it restates, so the editorial pages and the old cards can't drift.
	let scratch = Scratch::new("wrapped-editorial");
	let session = import(&scratch);
	for year in [2025, 2026] {
		let report = wrapped(&session, year);
		assert!(!report.budget_name.is_empty(), "{year}: the cover's name");
		let months: Vec<_> = report.months.iter().map(|bar| bar.month).collect();
		let ends: Vec<_> = report.month_ends.iter().map(|end| end.month).collect();
		assert_eq!(ends, months, "{year}: N1 has the monthly series' months");
		let last = report.month_ends.last().unwrap();
		assert_eq!(last.net_worth, report.net_worth_end, "{year}");
		assert_eq!(last.date, report.last, "{year}");
		let lowest = report.lowest_month_end.as_ref().unwrap();
		let highest = report.highest_month_end.as_ref().unwrap();
		for end in &report.month_ends {
			assert!(
				lowest.net_worth <= end.net_worth && end.net_worth <= highest.net_worth,
				"{year}"
			);
		}
		let first_lowest = report
			.month_ends
			.iter()
			.find(|end| end.net_worth == lowest.net_worth)
			.unwrap();
		assert_eq!(
			first_lowest.month, lowest.month,
			"{year}: ties to the earliest"
		);
		if report.net_worth_start <= 0 {
			assert!(
				report.month_ends.iter().all(|end| end.share.is_none()),
				"{year}"
			);
		}
		assert_eq!(
			report.no_spend.dates.len(),
			report.no_spend.days as usize,
			"{year}: N3"
		);
		assert!(
			report
				.no_spend
				.dates
				.windows(2)
				.all(|pair| pair[0] < pair[1]),
			"{year}"
		);
		if let (Some(first), Some(last)) = (&report.no_spend.first, &report.no_spend.last) {
			assert!(
				report
					.no_spend
					.dates
					.iter()
					.all(|day| first <= day && day <= last),
				"{year}"
			);
		}
		let reached: Vec<_> = report
			.reached_goals
			.iter()
			.map(|goal| goal.goal_id.clone())
			.collect();
		let mut completed = report.completed_goal_ids.clone();
		completed.sort();
		let mut sorted = reached.clone();
		sorted.sort();
		assert_eq!(sorted, completed, "{year}: N4 is the goals completed");
		if let (Some(typical), true) = (report.typical_month, report.total_out > 0) {
			let scaled = i128::from(typical) * 1000;
			let whole = i128::from(report.total_out);
			let rounded = (scaled.abs() * 2 + whole) / (whole * 2);
			let expected = i64::try_from(if scaled < 0 { -rounded } else { rounded }).unwrap();
			assert_eq!(
				report.shares.typical_month,
				Some(expected),
				"{year}: N2's share"
			);
		}
	}
}

#[test]
fn wrapped_years_lists_exactly_the_years_with_data_and_pins_today() {
	let (_scratch, session) = fresh("wrapped-years", "USD");
	let years = |today: &str| {
		block_on(session.wrapped_years(today.to_owned(), CancelToken::new())).unwrap()
	};
	assert_eq!(years(TODAY), Vec::<i32>::new(), "a new budget has no rows");
	let checking = new_account(
		&session,
		"Checking",
		veritas_ffi::NewAccountKind::Checking,
		10_000,
		None,
	);
	let category = session
		.budget_month(NOVEMBER, TODAY.to_owned())
		.unwrap()
		.groups
		.into_iter()
		.find(|group| !group.is_income)
		.and_then(|group| group.envelopes.into_iter().next())
		.unwrap()
		.id;
	perform(
		&session,
		entry(&checking, "2024-03-05", -2500, &category, ""),
	);
	perform(
		&session,
		entry(&checking, "2026-12-20", -2500, &category, "later"),
	);
	assert_eq!(years(TODAY), [2026, 2024]);
	for year in 2024..=2026 {
		assert_eq!(
			years(TODAY).contains(&year),
			wrapped(&session, year).has_data,
			"{year}: the picker and No data agree"
		);
	}

	assert_eq!(years("2027-06-01"), [2026, 2024], "2027 has nothing yet");
	let savings = new_account(
		&session,
		"Savings",
		veritas_ffi::NewAccountKind::Savings,
		5_000,
		None,
	);
	assert_eq!(
		years("2027-06-01"),
		[2027, 2026, 2024],
		"the new account's starting balance is dated the pinned day, in 2027"
	);
	assert!(!savings.is_empty());
}

#[test]
fn a_goal_icon_is_one_of_ours_or_one_emoji_in_create_and_in_set() {
	let (_scratch, session) = fresh("goal-icon-kinds", "USD");
	let create = |name: &str, icon: Option<&str>| {
		session.perform(Command::CreateGoal {
			name: name.to_owned(),
			target: 50_000,
			target_date: None,
			icon: icon.map(str::to_owned),
			color: None,
		})
	};
	let goals = || session.goals(TODAY.to_owned()).unwrap().goals;
	let icon_of = |id: &str| goals().into_iter().find(|goal| goal.id == id).unwrap().icon;

	let laptop = create("New laptop", Some("laptop"))
		.unwrap()
		.entities
		.into_iter()
		.find(|entity| entity.kind == veritas_ffi::EntityKind::Goal)
		.and_then(|entity| entity.id)
		.unwrap();
	assert_eq!(
		icon_of(&laptop).as_deref(),
		Some("laptop"),
		"one of icon_names()"
	);
	for refused in ["Laptop", "car.fill", "spaceship", "🎯🎯"] {
		assert!(
			matches!(
				create("Refused", Some(refused)),
				Err(FfiError::Invalid { .. })
			),
			"{refused:?}"
		);
	}
	assert_eq!(
		goals().len(),
		1,
		"a refused icon makes no goal and no envelope"
	);
	assert!(
		session
			.budget_month(NOVEMBER, TODAY.to_owned())
			.unwrap()
			.groups
			.iter()
			.flat_map(|group| &group.envelopes)
			.all(|envelope| envelope.name != "Refused")
	);
	let blank = create("Bike", Some(""))
		.unwrap()
		.entities
		.into_iter()
		.find(|entity| entity.kind == veritas_ffi::EntityKind::Goal)
		.and_then(|entity| entity.id)
		.unwrap();
	assert_eq!(icon_of(&blank), None, "empty is no icon");

	let family_of_three = "👨‍👩‍👧";
	let england = "🏴\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}";
	assert_eq!((family_of_three.len(), england.len()), (18, 28));
	for accepted in ["car", family_of_three, england, "👩🏻‍❤️‍💋‍👨🏼"] {
		perform(
			&session,
			Command::SetGoalIcon {
				goal_id: laptop.clone(),
				icon: Some(accepted.to_owned()),
			},
		);
		assert_eq!(icon_of(&laptop).as_deref(), Some(accepted));
	}
	for refused in [
		"airplane.circle".to_owned(),
		"🧑‍🧑‍🧑‍🧑‍🧑‍🧑".to_owned(),
		"car.".to_owned(),
		"Car".to_owned(),
	] {
		assert!(
			matches!(
				session.perform(Command::SetGoalIcon {
					goal_id: laptop.clone(),
					icon: Some(refused.clone()),
				}),
				Err(FfiError::Invalid { .. })
			),
			"{refused:?}"
		);
	}
	assert_eq!(icon_of(&laptop).as_deref(), Some("👩🏻‍❤️‍💋‍👨🏼"));
}

fn actual_tables(dump: &Value) -> Value {
	let mut dump = dump.clone();
	if let Some(tables) = dump["tables"].as_object_mut() {
		tables.retain(|name, _| !name.starts_with("veritas_"));
	}
	dump
}

/// EXP-6.3: mapping a tag that only notes used adds it to Actual's list, plain, and changes nothing else there.
fn actual_tables_without_the_new_tag(after: &Value, before: &Value, tag: &str) -> Value {
	let mut tables = actual_tables(after);
	let rows = tables["tables"]["tags"]["rows"].as_array_mut().unwrap();
	let old = before["tables"]["tags"]["rows"].as_array().unwrap();
	let new: Vec<Value> = rows
		.iter()
		.filter(|row| !old.contains(row))
		.cloned()
		.collect();
	let [row] = new.as_slice() else {
		panic!("one new tag: {new:?}");
	};
	assert_eq!(
		(&row["tag"], &row["tombstone"], &row["hidden"]),
		(&Value::from(tag), &Value::from(0), &Value::from(0))
	);
	assert!(row["color"].is_null() && row["description"].is_null());
	rows.retain(|row| old.contains(row));
	tables
}

#[test]
fn a_goal_icon_is_one_undo_step_and_never_reaches_actuals_tables() {
	let (scratch, session) = fresh("goal-icon", "USD");
	let goal = created_id(
		&session,
		Command::CreateGoal {
			name: "Trip".to_owned(),
			target: 50_000,
			target_date: None,
			icon: None,
			color: None,
		},
		veritas_ffi::EntityKind::Goal,
	);
	let icon = |session: &Session| {
		session
			.goals(TODAY.to_owned())
			.unwrap()
			.goals
			.into_iter()
			.find(|summary| summary.id == goal)
			.unwrap()
			.icon
	};
	let set = |session: &Session, icon: Option<&str>| {
		session.perform(Command::SetGoalIcon {
			goal_id: goal.clone(),
			icon: icon.map(str::to_owned),
		})
	};
	let before_zip = scratch.join("before.zip");
	export(&session, &before_zip);
	let month_before = session.budget_month(NOVEMBER, TODAY.to_owned()).unwrap();

	let change = set(&session, Some("✈️")).unwrap();
	assert!(
		change
			.entities
			.iter()
			.any(|entity| entity.kind == veritas_ffi::EntityKind::Goal
				&& entity.id.as_deref() == Some(goal.as_str()))
	);
	assert_eq!(icon(&session).as_deref(), Some("✈️"));
	assert_eq!(
		session.budget_month(NOVEMBER, TODAY.to_owned()).unwrap(),
		month_before,
		"an icon moves no money"
	);
	for refused in [
		"ab🎯", "🎯🎯", "✈️ ", "Laptop", ".car", "car.", "car fill", "🇯",
	] {
		assert!(
			matches!(set(&session, Some(refused)), Err(FfiError::Invalid { .. })),
			"{refused:?}"
		);
	}
	assert_eq!(
		icon(&session).as_deref(),
		Some("✈️"),
		"a refusal changes nothing"
	);
	assert!(
		set(&session, Some("✈️")).unwrap().entities.is_empty(),
		"the same icon writes nothing"
	);

	set(&session, Some("👩🏽‍💻")).unwrap();
	session.undo().unwrap();
	assert_eq!(icon(&session).as_deref(), Some("✈️"), "one undo step");
	session.undo().unwrap();
	assert_eq!(icon(&session), None);
	session.redo().unwrap();
	assert_eq!(icon(&session).as_deref(), Some("✈️"));

	perform(
		&session,
		closing::close_goal(&session, TODAY, &goal, None, false),
	);
	assert_eq!(icon(&session).as_deref(), Some("✈️"), "closing keeps it");
	set(&session, Some("🇯🇵")).unwrap();
	assert_eq!(
		icon(&session).as_deref(),
		Some("🇯🇵"),
		"a closed goal can change it"
	);
	let session = reopen(&scratch, session);
	assert_eq!(icon(&session).as_deref(), Some("🇯🇵"));
	set(&session, Some("")).unwrap();
	assert_eq!(icon(&session), None, "empty clears, like nil");
	set(&session, Some("🎯")).unwrap();
	set(&session, None).unwrap();
	assert_eq!(icon(&session), None);
	assert!(matches!(
		session.perform(Command::SetGoalIcon {
			goal_id: "no-such-goal".to_owned(),
			icon: Some("🎯".to_owned()),
		}),
		Err(FfiError::NotFound { .. })
	));

	let Some(oracle) = oracle() else {
		return;
	};
	session.undo().unwrap();
	assert_eq!(icon(&session).as_deref(), Some("🎯"));
	let after_zip = scratch.join("after.zip");
	export(&session, &after_zip);
	let before = node(&oracle, &["dump", &before_zip]);
	let after = node(&oracle, &["dump", &after_zip]);
	assert!(
		after["tables"]["veritas_goal"].to_string().contains("🎯"),
		"the icon is in veritas_goal"
	);
	let holds_icon = |dump: &Value| dump.to_string().contains("🎯");
	assert!(
		!holds_icon(&actual_tables(&after)),
		"no Actual table holds the icon"
	);
	assert!(!holds_icon(&before));
}

fn preference_rows(scratch: &Scratch, session: &Session) -> Vec<(String, String)> {
	let zip = scratch.join("preferences.zip");
	export(session, &zip);
	actual_file::open(Path::new(&zip))
		.prepare(
			"SELECT id, value FROM preferences WHERE id IN ('defaultCurrencyCode', 'numberFormat', \
			 'hideFraction', 'currencySymbolPosition', 'currencySpaceBetweenAmountAndSymbol') ORDER BY id",
		)
		.unwrap()
		.query_map([], |row| Ok((row.get(0)?, row.get(1)?)))
		.unwrap()
		.collect::<Result<_, _>>()
		.unwrap()
}

fn stored_amounts(scratch: &Scratch) -> Vec<i64> {
	let db = rusqlite::Connection::open(scratch.0.join("budget").join("db.sqlite")).unwrap();
	let mut amounts: Vec<i64> = db
		.prepare("SELECT amount FROM transactions ORDER BY id")
		.unwrap()
		.query_map([], |row| row.get(0))
		.unwrap()
		.collect::<Result<_, _>>()
		.unwrap();
	amounts.extend(
		db.prepare("SELECT budgeted FROM budget_cells ORDER BY month, category_id")
			.unwrap()
			.query_map([], |row| row.get::<_, i64>(0))
			.unwrap()
			.map(Result::unwrap),
	);
	amounts
}

fn ofx(session: &Session) -> Result<(), FfiError> {
	block_on(session.export_ofx(1_769_947_200, TODAY.to_owned(), CancelToken::new())).map(|_| ())
}

#[test]
fn a_currency_chosen_in_settings_unblocks_ofx_changes_only_display_and_is_one_undo_step() {
	let scratch = Scratch::new("currency");
	let session = block_on(Session::import_actual_zip(
		fixture("small"),
		scratch.budget(),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	assert_eq!(
		session
			.overview(TODAY.to_owned())
			.unwrap()
			.number_format
			.unwrap()
			.currency,
		None
	);
	let baseline = preference_rows(&scratch, &session);
	assert!(baseline.iter().all(|(id, _)| id != "defaultCurrencyCode"));
	let amounts = stored_amounts(&scratch);
	assert!(matches!(
		ofx(&session),
		Err(FfiError::Invalid { message }) if message == "Choose the budget's currency in Settings before exporting to OFX."
	));

	refused(
		&session,
		Command::SetCurrency {
			code: "XXX".to_owned(),
		},
	);
	assert_eq!(
		preference_rows(&scratch, &session),
		baseline,
		"an unknown code writes nothing"
	);

	perform(
		&session,
		Command::SetCurrency {
			code: "EUR".to_owned(),
		},
	);
	let shown = session
		.overview(TODAY.to_owned())
		.unwrap()
		.number_format
		.unwrap();
	assert_eq!(shown.currency.as_deref(), Some("EUR"));
	assert_eq!(
		preference_rows(&scratch, &session).len(),
		5,
		"Actual writes hideFraction too, as false for EUR"
	);
	assert!(
		preference_rows(&scratch, &session)
			.contains(&("hideFraction".to_owned(), "false".to_owned()))
	);
	ofx(&session).unwrap();
	assert_eq!(
		stored_amounts(&scratch),
		amounts,
		"no stored integer changes"
	);

	perform(
		&session,
		Command::SetCurrency {
			code: "JPY".to_owned(),
		},
	);
	assert_eq!(
		preference_rows(&scratch, &session),
		[
			(
				"currencySpaceBetweenAmountAndSymbol".to_owned(),
				"false".to_owned()
			),
			("currencySymbolPosition".to_owned(), "before".to_owned()),
			("defaultCurrencyCode".to_owned(), "JPY".to_owned()),
			("hideFraction".to_owned(), "true".to_owned()),
			("numberFormat".to_owned(), "comma-dot".to_owned()),
		]
	);
	assert!(
		session
			.overview(TODAY.to_owned())
			.unwrap()
			.number_format
			.unwrap()
			.hide_decimals
	);
	ofx(&session).unwrap();
	assert_eq!(stored_amounts(&scratch), amounts);

	assert_eq!(
		session.state().unwrap().undo_name.as_deref(),
		Some("Change Currency")
	);
	session.undo().unwrap();
	assert_eq!(
		session
			.overview(TODAY.to_owned())
			.unwrap()
			.number_format
			.unwrap()
			.currency
			.as_deref(),
		Some("EUR")
	);
	session.undo().unwrap();
	assert_eq!(
		preference_rows(&scratch, &session),
		baseline,
		"undo restores the absence"
	);
	assert!(matches!(ofx(&session), Err(FfiError::Invalid { .. })));
	session.redo().unwrap();

	let before = session.state().unwrap().can_undo;
	perform(
		&session,
		Command::SetCurrency {
			code: "EUR".to_owned(),
		},
	);
	session.undo().unwrap();
	assert_eq!(
		preference_rows(&scratch, &session),
		baseline,
		"choosing the budget's own code made no undo step, so this undid the first one"
	);
	assert!(before);

	let second = block_on(Session::open(
		scratch.budget(),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	assert!(matches!(
		second.perform(Command::SetCurrency {
			code: "USD".to_owned()
		}),
		Err(FfiError::ReadOnly { .. })
	));
}

#[test]
fn undoing_a_currency_puts_the_hide_fraction_row_back_exactly_as_it_was() {
	for (seed, choose, other) in [
		(None, "JPY", "true"),
		(Some("false"), "JPY", "true"),
		(Some("true"), "USD", "false"),
	] {
		let scratch = Scratch::new("currency-hide");
		let session = block_on(Session::import_actual_zip(
			fixture("small"),
			scratch.budget(),
			TODAY.to_owned(),
			CancelToken::new(),
		))
		.unwrap();
		session.close().unwrap();
		if let Some(seed) = seed {
			rusqlite::Connection::open(scratch.0.join("budget").join("db.sqlite"))
				.unwrap()
				.execute(
					"UPDATE budget SET hide_fraction_pref = ?1, hide_fraction = (?1 = 'true')",
					[seed],
				)
				.unwrap();
		}
		let session = block_on(Session::open(
			scratch.budget(),
			TODAY.to_owned(),
			CancelToken::new(),
		))
		.unwrap();
		let baseline = preference_rows(&scratch, &session);
		let hidden = |rows: &[(String, String)]| {
			rows.iter()
				.find(|(id, _)| id == "hideFraction")
				.map(|(_, value)| value.clone())
		};
		assert_eq!(hidden(&baseline).as_deref(), seed);

		perform(
			&session,
			Command::SetCurrency {
				code: choose.to_owned(),
			},
		);
		assert_eq!(
			hidden(&preference_rows(&scratch, &session)).as_deref(),
			Some(other)
		);
		session.undo().unwrap();
		assert_eq!(
			preference_rows(&scratch, &session),
			baseline,
			"seeded {seed:?}"
		);
		session.redo().unwrap();
		assert_eq!(
			hidden(&preference_rows(&scratch, &session)).as_deref(),
			Some(other)
		);
	}
}

#[test]
fn choosing_the_own_code_again_rewrites_a_customised_format_as_actual_does() {
	let scratch = Scratch::new("currency-own");
	let session = block_on(Session::import_actual_zip(
		fixture("small"),
		scratch.budget(),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	perform(
		&session,
		Command::SetCurrency {
			code: "USD".to_owned(),
		},
	);
	session.close().unwrap();
	rusqlite::Connection::open(scratch.0.join("budget").join("db.sqlite"))
		.unwrap()
		.execute("UPDATE budget SET symbol_position = 'after'", [])
		.unwrap();
	let session = block_on(Session::open(
		scratch.budget(),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	perform(
		&session,
		Command::SetCurrency {
			code: "USD".to_owned(),
		},
	);
	assert!(
		preference_rows(&scratch, &session)
			.contains(&("currencySymbolPosition".to_owned(), "before".to_owned()))
	);
	assert_eq!(
		session.state().unwrap().undo_name.as_deref(),
		Some("Change Currency"),
		"a customised format makes it a change"
	);
	session.undo().unwrap();
	assert!(
		preference_rows(&scratch, &session)
			.contains(&("currencySymbolPosition".to_owned(), "after".to_owned()))
	);
}

fn pref(scratch: &Scratch, session: &Session, id: &str) -> Option<String> {
	preference_rows(scratch, session)
		.into_iter()
		.find(|(key, _)| key == id)
		.map(|(_, value)| value)
}

#[test]
fn each_format_control_writes_one_preference_as_one_named_undo_step() {
	let scratch = Scratch::new("format-controls");
	let session = block_on(Session::import_actual_zip(
		fixture("small"),
		scratch.budget(),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	let baseline = preference_rows(&scratch, &session);
	let amounts = stored_amounts(&scratch);
	assert!(
		baseline
			.iter()
			.all(|(id, _)| id != "hideFraction" && id != "currencySymbolPosition"),
		"the import carries none of them: undo has to bring the absence back"
	);

	let steps: [(Command, &str, &str, &str); 4] = [
		(
			Command::SetNumberFormat {
				style: NumberStyle::DotComma,
			},
			"Change Number Format",
			"numberFormat",
			"dot-comma",
		),
		(
			Command::SetHideFraction { hidden: true },
			"Change Decimal Places",
			"hideFraction",
			"true",
		),
		(
			Command::SetSymbolPosition {
				symbol_first: false,
			},
			"Change Symbol Position",
			"currencySymbolPosition",
			"after",
		),
		(
			Command::SetSymbolSpace { space: true },
			"Change Symbol Spacing",
			"currencySpaceBetweenAmountAndSymbol",
			"true",
		),
	];
	for (command, undo_name, id, value) in steps {
		let before = preference_rows(&scratch, &session);
		let change = session.perform(command).unwrap();
		assert!(
			change
				.entities
				.iter()
				.any(|entity| entity.kind == EntityKind::Format && entity.id.is_none()),
			"{id}: the shell re-reads the format"
		);
		let after = preference_rows(&scratch, &session);
		let changed: Vec<_> = after
			.iter()
			.filter(|row| !before.contains(row))
			.cloned()
			.collect();
		assert_eq!(changed, [(id.to_owned(), value.to_owned())], "{id} alone");
		assert_eq!(
			session.state().unwrap().undo_name.as_deref(),
			Some(undo_name)
		);
		assert_eq!(stored_amounts(&scratch), amounts, "display only");
	}
	let shown = session
		.overview(TODAY.to_owned())
		.unwrap()
		.number_format
		.unwrap();
	assert_eq!(shown.style, NumberStyle::DotComma);
	assert!(shown.hide_decimals);
	assert_eq!(shown.symbol_first, Some(false));
	assert_eq!(shown.symbol_space, Some(true));
	assert_eq!(shown.currency, None, "the currency is not one of them");

	for _ in 0..4 {
		session.undo().unwrap();
	}
	assert_eq!(
		preference_rows(&scratch, &session),
		baseline,
		"four undos bring back the absent rows"
	);
	for _ in 0..4 {
		session.redo().unwrap();
	}
	assert_eq!(
		pref(&scratch, &session, "numberFormat").as_deref(),
		Some("dot-comma")
	);
}

#[test]
fn undoing_a_format_control_puts_back_the_exact_text_it_replaced() {
	let scratch = Scratch::new("format-undo-text");
	let session = block_on(Session::import_actual_zip(
		fixture("small"),
		scratch.budget(),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	perform(
		&session,
		Command::SetCurrency {
			code: "USD".to_owned(),
		},
	);
	let usd = preference_rows(&scratch, &session);
	assert_eq!(
		pref(&scratch, &session, "hideFraction").as_deref(),
		Some("false")
	);

	perform(&session, Command::SetHideFraction { hidden: true });
	assert_eq!(
		pref(&scratch, &session, "hideFraction").as_deref(),
		Some("true")
	);
	perform(&session, Command::SetHideFraction { hidden: false });
	assert_eq!(
		pref(&scratch, &session, "hideFraction").as_deref(),
		Some("false")
	);
	session.undo().unwrap();
	assert_eq!(
		pref(&scratch, &session, "hideFraction").as_deref(),
		Some("true")
	);
	session.undo().unwrap();
	assert_eq!(
		preference_rows(&scratch, &session),
		usd,
		"back to the written false"
	);
}

#[test]
fn choosing_the_value_already_stored_in_a_format_control_is_no_undo_step() {
	let scratch = Scratch::new("format-no-change");
	let session = block_on(Session::import_actual_zip(
		fixture("small"),
		scratch.budget(),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	perform(
		&session,
		Command::SetCurrency {
			code: "USD".to_owned(),
		},
	);
	let usd = preference_rows(&scratch, &session);
	for same in [
		Command::SetNumberFormat {
			style: NumberStyle::CommaDot,
		},
		Command::SetHideFraction { hidden: false },
		Command::SetSymbolPosition { symbol_first: true },
		Command::SetSymbolSpace { space: false },
	] {
		let change = session.perform(same).unwrap();
		assert!(change.entities.is_empty(), "nothing changed");
		assert_eq!(preference_rows(&scratch, &session), usd);
		assert_eq!(
			session.state().unwrap().undo_name.as_deref(),
			Some("Change Currency"),
			"still the currency's step"
		);
	}
}

#[test]
fn a_currency_chosen_after_the_format_controls_overwrites_them() {
	let scratch = Scratch::new("format-then-currency");
	let session = block_on(Session::import_actual_zip(
		fixture("small"),
		scratch.budget(),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	perform(
		&session,
		Command::SetCurrency {
			code: "USD".to_owned(),
		},
	);
	let usd = preference_rows(&scratch, &session);
	perform(
		&session,
		Command::SetNumberFormat {
			style: NumberStyle::ApostropheDot,
		},
	);
	perform(&session, Command::SetHideFraction { hidden: true });
	perform(
		&session,
		Command::SetSymbolPosition {
			symbol_first: false,
		},
	);
	perform(&session, Command::SetSymbolSpace { space: true });
	assert_ne!(preference_rows(&scratch, &session), usd);
	perform(
		&session,
		Command::SetCurrency {
			code: "USD".to_owned(),
		},
	);
	assert_eq!(
		preference_rows(&scratch, &session),
		usd,
		"the same code rewrites all five, as CLS-12.23 says"
	);
}

#[test]
fn the_format_controls_are_refused_on_a_read_only_budget() {
	let scratch = Scratch::new("format-read-only");
	let first = block_on(Session::import_actual_zip(
		fixture("small"),
		scratch.budget(),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	let baseline = preference_rows(&scratch, &first);
	let second = block_on(Session::open(
		scratch.budget(),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	for command in [
		Command::SetNumberFormat {
			style: NumberStyle::DotComma,
		},
		Command::SetHideFraction { hidden: true },
		Command::SetSymbolPosition {
			symbol_first: false,
		},
		Command::SetSymbolSpace { space: true },
	] {
		assert!(matches!(
			second.perform(command),
			Err(FfiError::ReadOnly { .. })
		));
	}
	assert_eq!(preference_rows(&scratch, &first), baseline);
	drop(first);
}

#[test]
fn the_entity_name_is_one_undo_step_survives_a_reopen_and_actual_reads_the_file() {
	let scratch = Scratch::new("entity");
	let session = import(&scratch);
	let budget_name = session
		.overview(TODAY.to_owned())
		.unwrap()
		.budget_name
		.unwrap_or_default();
	let entity = session.statement_entity().unwrap();
	assert_eq!(
		(entity.name, entity.custom_name),
		(budget_name.clone(), None)
	);

	perform(
		&session,
		Command::SetEntityName {
			name: "  Household, LLC ".to_owned(),
		},
	);
	let entity = session.statement_entity().unwrap();
	assert_eq!(entity.name, "Household, LLC");
	assert_eq!(entity.custom_name.as_deref(), Some("Household, LLC"));
	refused(
		&session,
		Command::SetEntityName {
			name: "x".repeat(101),
		},
	);
	refused(
		&session,
		Command::SetEntityName {
			name: "Household\nLLC".to_owned(),
		},
	);
	perform(
		&session,
		Command::SetEntityName {
			name: "é".repeat(100),
		},
	);
	session.undo().unwrap();
	assert_eq!(session.statement_entity().unwrap().name, "Household, LLC");
	session.undo().unwrap();
	assert_eq!(session.statement_entity().unwrap().name, budget_name);
	session.redo().unwrap();

	let session = reopen(&scratch, session);
	assert_eq!(session.statement_entity().unwrap().name, "Household, LLC");

	let Some(oracle) = oracle() else {
		return;
	};
	let zip = scratch.join("named.zip");
	export(&session, &zip);
	let dump = node(&oracle, &["dump", &zip]);
	assert_eq!(
		veritas_rows(&dump, "veritas_meta", "key"),
		[
			("entity_name".to_owned(), "Household, LLC".to_owned()),
			// MIG-1.1: an Actual import makes the upgrade offer due.
			("migration.offered".to_owned(), "0".to_owned()),
			("schema_version".to_owned(), "1".to_owned()),
		]
	);

	perform(
		&session,
		Command::SetEntityName {
			name: "   ".to_owned(),
		},
	);
	let entity = session.statement_entity().unwrap();
	assert_eq!((entity.name, entity.custom_name), (budget_name, None));
	let cleared = scratch.join("cleared.zip");
	export(&session, &cleared);
	let dump = node(&oracle, &["dump", &cleared]);
	assert_eq!(
		veritas_rows(&dump, "veritas_meta", "key"),
		[
			("migration.offered".to_owned(), "0".to_owned()),
			("schema_version".to_owned(), "1".to_owned()),
		]
	);
}

fn tax_summary(session: &Session) -> TaxSummary {
	block_on(session.tax_summary(2027, CancelToken::new())).unwrap()
}

fn total(summary: &TaxSummary, bucket: TaxBucket) -> Option<(i64, u64, bool)> {
	summary
		.buckets
		.iter()
		.find(|total| total.bucket == bucket)
		.map(|total| (total.total, total.count, total.negative))
}

#[test]
fn tax_setup_drives_the_tax_summary_and_survives_undo_a_reopen_and_actual() {
	let scratch = Scratch::new("tax");
	let session = import(&scratch);
	let bucket = |bucket| Some(TaxTagMeaning::Bucket { bucket });
	perform(
		&session,
		Command::SetCategoryTaxBucket {
			category_id: HOUSEHOLD.to_owned(),
			bucket: Some(TaxBucket::Charitable),
		},
	);
	for (tag, meaning) in [
		("#medical", bucket(TaxBucket::Medical)),
		("school", bucket(TaxBucket::Education)),
		("notax", Some(TaxTagMeaning::Exclude)),
	] {
		perform(
			&session,
			Command::SetTaxTag {
				tag: tag.to_owned(),
				meaning,
			},
		);
	}
	for tag in ["", "#", "##medical", "rx refill", "med#rx"] {
		refused(
			&session,
			Command::SetTaxTag {
				tag: tag.to_owned(),
				meaning: bucket(TaxBucket::Medical),
			},
		);
	}
	for (amount, category, notes) in [
		(-10000, HOUSEHOLD, ""),
		(-5000, HOUSEHOLD, ""),
		(2000, HOUSEHOLD, "refund"),
		(-3000, GROCERIES, "pharmacy #medical"),
		(-4000, HOUSEHOLD, "#notax"),
		(-2500, GROCERIES, "#medical #school"),
		(6500, GROCERIES, "#medical"),
	] {
		perform(
			&session,
			entry(CHECKING, "2027-01-10", amount, category, notes),
		);
	}

	let summary = tax_summary(&session);
	assert_eq!(
		total(&summary, TaxBucket::Charitable),
		Some((13000, 3, false)),
		"T-1, and T-3's #notax row is out"
	);
	assert_eq!(
		total(&summary, TaxBucket::Medical),
		Some((-3500, 2, true)),
		"T-2 and a bigger refund (TAX-4)"
	);
	assert_eq!(total(&summary, TaxBucket::Education), None);
	assert_eq!(summary.conflicts, 1);
	let conflict = summary
		.detail
		.iter()
		.find(|row| row.bucket.is_none())
		.unwrap();
	assert_eq!(
		conflict.conflicting,
		[TaxBucket::Education, TaxBucket::Medical]
	);
	assert_eq!(conflict.notes, "#medical #school");
	let checking = session
		.accounts()
		.unwrap()
		.accounts
		.into_iter()
		.find(|account| account.id == CHECKING)
		.unwrap()
		.name;
	assert!(
		summary
			.detail
			.iter()
			.all(|row| row.account_name == checking)
	);
	assert!(
		summary
			.detail
			.iter()
			.all(|row| row.category_labels.is_some())
	);
	for total in &summary.buckets {
		let counted: i64 = summary
			.detail
			.iter()
			.filter(|row| row.bucket == Some(total.bucket))
			.filter_map(|row| row.counted)
			.sum();
		assert_eq!(counted, total.total, "TAX-6.1 for {:?}", total.bucket);
	}

	perform(
		&session,
		Command::SetCategoryTaxBucket {
			category_id: INCOME.to_owned(),
			bucket: Some(TaxBucket::Charitable),
		},
	);
	let opposite = |session: &Session| {
		session
			.tax_setup()
			.unwrap()
			.categories
			.into_iter()
			.find(|line| line.category_id == INCOME)
			.map(|line| (line.bucket, line.opposite_direction))
	};
	assert_eq!(
		opposite(&session),
		Some((Some(TaxBucket::Charitable), true))
	);
	perform(
		&session,
		Command::SetCategoryTaxBucket {
			category_id: INCOME.to_owned(),
			bucket: Some(TaxBucket::W2Income),
		},
	);
	assert_eq!(opposite(&session), Some((Some(TaxBucket::W2Income), false)));
	perform(
		&session,
		Command::SetCategoryTaxBucket {
			category_id: INCOME.to_owned(),
			bucket: None,
		},
	);
	assert_eq!(opposite(&session), None);

	perform(
		&session,
		Command::SetTaxTag {
			tag: "medical".to_owned(),
			meaning: None,
		},
	);
	let unmapped = tax_summary(&session);
	assert_eq!(total(&unmapped, TaxBucket::Medical), None);
	assert_eq!(
		total(&unmapped, TaxBucket::Education),
		Some((2500, 1, false)),
		"with #medical unmapped, #school alone decides the row"
	);
	session.undo().unwrap();
	assert_eq!(tax_summary(&session), summary);

	let session = reopen(&scratch, session);
	assert_eq!(tax_summary(&session), summary);
	let tags: Vec<(String, Option<TaxTagMeaning>)> = session
		.tax_setup()
		.unwrap()
		.tags
		.into_iter()
		.map(|mapping| (mapping.tag, mapping.meaning))
		.collect();
	assert_eq!(
		tags,
		[
			("medical".to_owned(), bucket(TaxBucket::Medical)),
			("notax".to_owned(), Some(TaxTagMeaning::Exclude)),
			("school".to_owned(), bucket(TaxBucket::Education)),
		]
	);

	let Some(oracle) = oracle() else {
		return;
	};
	let zip = scratch.join("tax.zip");
	export(&session, &zip);
	let dump = node(&oracle, &["dump", &zip]);
	assert_eq!(
		veritas_rows(&dump, "veritas_tax_tag", "tag"),
		[
			("medical".to_owned(), "medical".to_owned()),
			("notax".to_owned(), "none".to_owned()),
			("school".to_owned(), "education".to_owned()),
		]
	);
}

fn buckets(session: &Session) -> Vec<(String, TaxBucket)> {
	let mut set: Vec<(String, TaxBucket)> = session
		.tax_setup()
		.unwrap()
		.categories
		.into_iter()
		.filter_map(|line| Some((line.category_id, line.bucket?)))
		.collect();
	set.sort_by(|a, b| a.0.cmp(&b.0));
	set
}

fn tag_meanings(session: &Session) -> Vec<(String, Option<TaxTagMeaning>)> {
	session
		.tax_setup()
		.unwrap()
		.tags
		.into_iter()
		.map(|mapping| (mapping.tag, mapping.meaning))
		.collect()
}

fn changes(
	categories: &[(&str, Option<TaxBucket>)],
	tags: &[(&str, Option<TaxTagMeaning>)],
) -> Command {
	Command::SetTaxBuckets {
		categories: categories
			.iter()
			.map(|(category, bucket)| TaxBucketChange {
				category_id: (*category).to_owned(),
				bucket: *bucket,
			})
			.collect(),
		tags: tags
			.iter()
			.map(|(tag, meaning)| TaxTagChange {
				tag: (*tag).to_owned(),
				meaning: *meaning,
			})
			.collect(),
	}
}

#[test]
fn a_batch_of_tax_buckets_and_tags_is_one_change_that_undoes_whole_and_reaches_the_summary() {
	let scratch = Scratch::new("tax-batch");
	let session = import(&scratch);
	let medical = Some(TaxTagMeaning::Bucket {
		bucket: TaxBucket::Medical,
	});
	perform(
		&session,
		Command::SetCategoryTaxBucket {
			category_id: GROCERIES.to_owned(),
			bucket: Some(TaxBucket::Medical),
		},
	);
	perform(
		&session,
		Command::SetTaxTag {
			tag: "notax".to_owned(),
			meaning: Some(TaxTagMeaning::Exclude),
		},
	);
	for (amount, category, notes) in [
		(-10000, HOUSEHOLD, ""),
		(-5000, HOUSEHOLD, ""),
		(2000, HOUSEHOLD, ""),
		(-3000, GROCERIES, ""),
		(-1500, HOUSEHOLD, "pharmacy #rx"),
	] {
		perform(
			&session,
			entry(CHECKING, "2027-01-10", amount, category, notes),
		);
	}
	let before = (buckets(&session), tag_meanings(&session));
	let summary_before = tax_summary(&session);
	let undo_before = session.state().unwrap().undo_name;

	let unknown = "00000000-0000-0000-0000-000000000000";
	assert!(matches!(
		session.perform(changes(
			&[
				(HOUSEHOLD, Some(TaxBucket::Charitable)),
				(unknown, Some(TaxBucket::Medical))
			],
			&[("rx", medical)]
		)),
		Err(FfiError::NotFound { .. })
	));
	assert!(
		matches!(
			session.perform(changes(
				&[(HOUSEHOLD, Some(TaxBucket::Charitable))],
				&[("rx", medical), ("#rx refill", medical)]
			)),
			Err(FfiError::Invalid { message })
				if message == "We can't map #rx refill. A tag is one word with no spaces or # inside it."
		),
		"the refusal names the tag it couldn't read"
	);
	assert_eq!(
		(buckets(&session), tag_meanings(&session)),
		before,
		"a refused entry leaves everything as it was"
	);
	assert_eq!(session.state().unwrap().undo_name, undo_before);

	let same = session
		.perform(changes(
			&[
				(GROCERIES, Some(TaxBucket::Medical)),
				(HOUSEHOLD, None),
				(INCOME, None),
			],
			&[("notax", Some(TaxTagMeaning::Exclude)), ("#rx", None)],
		))
		.unwrap();
	assert!(
		same.entities.is_empty(),
		"keeping everything is no change: {same:?}"
	);
	assert_eq!(
		session.state().unwrap().undo_name,
		undo_before,
		"and no undo step"
	);

	perform(
		&session,
		changes(
			&[
				(HOUSEHOLD, Some(TaxBucket::Charitable)),
				(GROCERIES, None),
				(INCOME, Some(TaxBucket::W2Income)),
			],
			&[("#rx", medical), ("notax", None)],
		),
	);
	let mut expected = vec![
		(HOUSEHOLD.to_owned(), TaxBucket::Charitable),
		(INCOME.to_owned(), TaxBucket::W2Income),
	];
	expected.sort_by(|a, b| a.0.cmp(&b.0));
	let after = (buckets(&session), tag_meanings(&session));
	assert_eq!(after, (expected, vec![("rx".to_owned(), medical)]));
	assert_eq!(
		session.state().unwrap().undo_name.as_deref(),
		Some("Change Tax Buckets")
	);
	let summary = tax_summary(&session);
	assert_eq!(
		total(&summary, TaxBucket::Charitable),
		Some((13000, 3, false)),
		"T-1, and the #rx row left it"
	);
	assert_eq!(
		total(&summary, TaxBucket::Medical),
		Some((1500, 1, false)),
		"the tag beats Household's bucket (TAX-3.3.5)"
	);

	session.undo().unwrap();
	assert_eq!(
		(buckets(&session), tag_meanings(&session)),
		before,
		"one undo restores every bucket and tag"
	);
	assert_eq!(tax_summary(&session), summary_before);
	session.redo().unwrap();
	assert_eq!(
		(buckets(&session), tag_meanings(&session)),
		after,
		"one redo sets them all again"
	);
	assert_eq!(tax_summary(&session), summary);

	let session = reopen(&scratch, session);
	assert_eq!((buckets(&session), tag_meanings(&session)), after);

	let Some(oracle) = oracle() else {
		return;
	};
	let zip = scratch.join("tax-batch.zip");
	export(&session, &zip);
	let dump = node(&oracle, &["dump", &zip]);
	let mut stored: Vec<(String, String)> = dump["tables"]["veritas_category_meta"]["rows"]
		.as_array()
		.unwrap()
		.iter()
		.filter_map(|row| {
			Some((
				row["category_id"].as_str()?.to_owned(),
				row["tax_bucket"].as_str()?.to_owned(),
			))
		})
		.collect();
	stored.sort();
	let mut written = vec![
		(HOUSEHOLD.to_owned(), "charitable".to_owned()),
		(INCOME.to_owned(), "w2_income".to_owned()),
	];
	written.sort();
	assert_eq!(
		stored, written,
		"Actual reads the buckets back as the single command writes them"
	);
	assert_eq!(
		veritas_rows(&dump, "veritas_tax_tag", "tag"),
		[("rx".to_owned(), "medical".to_owned())]
	);
}

fn fresh(label: &str, currency: &str) -> (Scratch, Arc<Session>) {
	let scratch = Scratch::new(label);
	let session = block_on(Session::create_budget(
		label.to_owned(),
		scratch.budget(),
		veritas_ffi::NumberFormat {
			currency: Some(currency.to_owned()),
			style: veritas_ffi::NumberStyle::CommaDot,
			hide_decimals: false,
			symbol_first: None,
			symbol_space: None,
		},
		veritas_ffi::NewBudgetOptions {
			retirement_401k: false,
			hsa: false,
			accounts: Vec::new(),
		},
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	session.budget_month(NOVEMBER, TODAY.to_owned()).unwrap();
	(scratch, session)
}

fn created_id(session: &Session, command: Command, kind: veritas_ffi::EntityKind) -> String {
	session
		.perform(command)
		.unwrap()
		.entities
		.into_iter()
		.find(|e| e.kind == kind && e.id.is_some())
		.and_then(|e| e.id)
		.unwrap()
}

fn new_account(
	session: &Session,
	name: &str,
	kind: veritas_ffi::NewAccountKind,
	starting: i64,
	loan: Option<veritas_ffi::LoanTerms>,
) -> String {
	created_id(
		session,
		Command::CreateAccount {
			account: veritas_ffi::NewAccount {
				name: name.to_owned(),
				kind,
				starting_balance: starting,
				loan,
				savings_rate: None,
			},
		},
		veritas_ffi::EntityKind::Account,
	)
}

#[test]
fn debt_8_1_a_yen_goal_with_spending_gets_the_same_monthly_amount_as_a_dollar_goal_d83() {
	// A goal "New laptop" (target 150000, due 2027-06-15) budgeted 10000 this
	// month and next, with one purchase of -500 in it. On the one scale the
	// same stored integers give the same monthly amount, ETA and pace, in yen
	// as in dollars, whether the purchase is dated before today or later.
	use veritas_ffi::EntityKind;
	let december = Month {
		year: 2026,
		month: 12,
	};
	let mut read = std::collections::BTreeMap::new();
	for (currency, date) in [
		("JPY", "2026-11-10"),
		("JPY", "2026-11-28"),
		("USD", "2026-11-10"),
		("USD", "2026-11-28"),
	] {
		let purchase = -500;
		let what = format!("{currency} purchase on {date}");
		let (_scratch, session) = fresh(&format!("sg8-{currency}-{date}"), currency);
		let account = new_account(
			&session,
			"Checking",
			veritas_ffi::NewAccountKind::Checking,
			50_000_000,
			None,
		);
		let goal = created_id(
			&session,
			Command::CreateGoal {
				name: "New laptop".to_owned(),
				target: 150_000,
				target_date: Some("2027-06-15".to_owned()),
				icon: None,
				color: None,
			},
			EntityKind::Goal,
		);
		let goals = || session.goals(TODAY.to_owned()).unwrap();
		let category = goals()
			.goals
			.into_iter()
			.find(|g| g.id == goal)
			.unwrap()
			.category_id;
		for month in [NOVEMBER, december] {
			perform(
				&session,
				Command::SetBudget {
					month,
					category_id: category.clone(),
					amount: 10_000,
				},
			);
		}
		perform(
			&session,
			entry(&account, date, purchase, &category, "laptop bag"),
		);

		let summary = goals().goals.into_iter().find(|g| g.id == goal).unwrap();
		let forecast =
			block_on(session.forecast(TODAY.to_owned(), Vec::new(), CancelToken::new())).unwrap();
		let eta = forecast
			.baseline
			.goal_etas
			.iter()
			.find(|eta| eta.goal_id == goal)
			.unwrap()
			.clone();
		assert!(summary.pace.is_some(), "{what}");
		assert!(summary.suggested_monthly.is_some(), "{what}");
		read.entry(date).or_insert_with(Vec::new).push((
			summary.suggested_monthly,
			eta.remaining,
			eta.status,
		));
	}
	for (date, runs) in read {
		assert_eq!(runs[0], runs[1], "{date}: yen and dollars read alike");
	}
}

#[test]
fn wrapped_shares_always_add_up_to_1000() {
	// R-WRAP-2: with amounts hidden, each top-five list and its "Everything
	// else" add up to exactly 1000 tenths, and total out with net does too,
	// on all-features' years and on a year built to land on awkward thirds,
	// with a refund-heavy category and more than five payees.
	fn check(report: &WrappedReport, what: &str) {
		if !report.has_data {
			return;
		}
		let lists = [
			(
				report
					.top_categories
					.iter()
					.map(|c| c.share)
					.collect::<Vec<_>>(),
				report.shares.other_categories,
				"categories",
			),
			(
				report
					.top_groups
					.iter()
					.map(|g| g.share)
					.collect::<Vec<_>>(),
				report.shares.other_groups,
				"groups",
			),
			(
				report
					.top_payees
					.iter()
					.map(|p| p.share)
					.collect::<Vec<_>>(),
				report.shares.other_payees,
				"payees",
			),
		];
		for (shares, other, list) in lists {
			if shares.is_empty() {
				continue;
			}
			let sum: i64 = shares.iter().sum::<i64>() + other.unwrap_or(0);
			assert_eq!(sum, 1000, "{what} {list}: {shares:?} + {other:?}");
		}
		if let (Some(out), Some(net)) = (report.shares.out_vs_in, report.shares.net) {
			assert_eq!(out + net, 1000, "{what}: total out and net");
		}
	}
	let scratch = Scratch::new("wrapped-shares");
	let session = import(&scratch);
	for year in [2025, 2026] {
		check(&wrapped(&session, year), &format!("all-features {year}"));
	}
	let (_fresh, fresh) = fresh("wrapped-thirds", "USD");
	let account = new_account(
		&fresh,
		"Checking",
		veritas_ffi::NewAccountKind::Checking,
		0,
		None,
	);
	let month = fresh.budget_month(NOVEMBER, TODAY.to_owned()).unwrap();
	let income = month.groups.iter().find(|g| g.is_income).unwrap().envelopes[0]
		.id
		.clone();
	let spending: Vec<String> = month
		.groups
		.iter()
		.filter(|g| !g.is_income)
		.flat_map(|g| g.envelopes.iter().map(|e| e.id.clone()))
		.take(8)
		.collect();
	perform(&fresh, entry(&account, "2025-01-05", 999_999, &income, ""));
	for (n, category) in spending.iter().take(3).enumerate() {
		let mut draft = TransactionDraft {
			id: None,
			account_id: account.clone(),
			date: format!("2025-0{}-10", n + 2),
			amount: -10_000,
			payee_id: None,
			payee_name: Some(format!("Shop {n}")),
			category_id: Some(category.clone()),
			notes: None,
			cleared: true,
			splits: Vec::new(),
		};
		perform(
			&fresh,
			Command::AddTransaction {
				transaction: draft.clone(),
			},
		);
		draft.payee_name = Some(format!("Kiosk {n}"));
		draft.amount = -1;
		perform(&fresh, Command::AddTransaction { transaction: draft });
	}
	perform(
		&fresh,
		entry(&account, "2025-06-01", -700, &spending[3], "refunded later"),
	);
	perform(
		&fresh,
		entry(&account, "2025-06-20", 2_100, &spending[3], "refund"),
	);
	for (n, category) in spending.iter().enumerate().skip(4) {
		perform(
			&fresh,
			entry(
				&account,
				&format!("2025-07-{:02}", 10 + n),
				-(333 + n as i64),
				category,
				"",
			),
		);
	}
	check(&wrapped(&fresh, 2025), "built year");
	assert!(
		wrapped(&fresh, 2025).top_payees.len() == 5,
		"more than five payees"
	);
}

#[test]
fn the_income_statement_is_net_profit_for_every_range() {
	// R-REP-7 ST-3: net income always equals Net Profit for the same range,
	// and revenue and expenses carry Net Profit's income and expense totals
	// and categories, for a month, a quarter, a year to date and twelve
	// months across a new year.
	let scratch = Scratch::new("income-statement");
	let session = import(&scratch);
	let month = |year: i32, month: u32| Month { year, month };
	for (first, last) in [
		(month(2026, 10), month(2026, 10)),
		(month(2026, 7), month(2026, 9)),
		(month(2026, 1), month(2026, 11)),
		(month(2025, 11), month(2026, 10)),
	] {
		let report = block_on(session.net_profit(first, last, CancelToken::new())).unwrap();
		let first_day = format!("{}-{:02}-01", first.year, first.month);
		let last_day = report.total.last.clone();
		let statement = block_on(session.income_statement(
			first_day.clone(),
			last_day.clone(),
			CancelToken::new(),
		))
		.unwrap();
		let what = format!("{first_day} to {last_day}");
		assert_eq!(
			statement.net_income.total, report.total.net_profit.total,
			"{what}"
		);
		assert_eq!(
			statement.total_revenue.total, report.total.income.total,
			"{what}"
		);
		assert_eq!(
			statement.total_expenses.total, report.total.expenses.total,
			"{what}"
		);
		let lines = |groups: &[veritas_ffi::StatementGroup]| -> std::collections::BTreeMap<Option<String>, i64> {
			groups
				.iter()
				.flat_map(|g| &g.categories)
				.filter(|c| c.total != 0)
				.map(|c| (c.category_id.clone(), c.total))
				.collect()
		};
		let net_profit_lines = |section: &veritas_ffi::ReportSection| -> std::collections::BTreeMap<Option<String>, i64> {
			section
				.categories
				.iter()
				.filter(|c| c.total != 0)
				.map(|c| (c.category_id.clone(), c.total))
				.collect()
		};
		assert_eq!(
			lines(&statement.revenue),
			net_profit_lines(&report.total.income),
			"{what} revenue"
		);
		assert_eq!(
			lines(&statement.expenses),
			net_profit_lines(&report.total.expenses),
			"{what} expenses"
		);
		for group in statement.revenue.iter().chain(&statement.expenses) {
			assert_eq!(
				group.total,
				group.categories.iter().map(|c| c.total).sum::<i64>(),
				"{what} {:?}",
				group.group_name
			);
		}
	}
}

#[test]
fn a_what_if_moves_its_horizons_by_its_amount_and_every_horizon_adds_up() {
	// R-FC-1 and R-FC-2 through the FFI on all-features: horizons at 3, 6,
	// 10 and 12 months whose account balances add up to their net worth
	// inside the band, and a one-time what-if (a $1,000.00 repair in March)
	// that lowers each horizon from March on by exactly its amount, leaves
	// the earlier ones alone, shifts the band without widening it, and is
	// one undo step.
	use veritas_ffi::{EntityKind, ScenarioChange};
	let scratch = Scratch::new("what-if-horizons");
	let session = import(&scratch);
	let scenario = created_id(
		&session,
		Command::CreateScenario {
			name: "Roof repair".to_owned(),
			first_event: None,
			today: None,
		},
		EntityKind::Scenario,
	);
	perform(
		&session,
		Command::AddScenarioEvent {
			scenario_id: scenario.clone(),
			change: ScenarioChange::OneTime {
				date: "2027-03-15".to_owned(),
				account_id: CHECKING.to_owned(),
				category_id: Some(HOUSEHOLD.to_owned()),
				amount: -100_000,
			},
			today: TODAY.to_owned(),
		},
	);
	let forecast =
		block_on(session.forecast(TODAY.to_owned(), vec![scenario.clone()], CancelToken::new()))
			.unwrap();
	let horizons = |projection: &veritas_ffi::ForecastProjection| -> Vec<(u32, Month, i64)> {
		projection
			.horizons
			.iter()
			.map(|h| (h.months, h.month, h.net_worth))
			.collect()
	};
	let base = horizons(&forecast.baseline);
	assert_eq!(base.iter().map(|h| h.0).collect::<Vec<_>>(), [3, 6, 10, 12]);
	for horizon in &forecast.baseline.horizons {
		assert_eq!(
			horizon.accounts.iter().map(|a| a.balance).sum::<i64>(),
			horizon.net_worth,
			"{} months: the accounts add up to net worth",
			horizon.months
		);
		if let (Some(low), Some(high)) = (horizon.band_low, horizon.band_high) {
			assert!(
				low <= horizon.net_worth && horizon.net_worth <= high,
				"{} months: inside the band",
				horizon.months
			);
		}
	}
	let what_if = &forecast.scenarios[0];
	for (base_horizon, scenario_horizon) in forecast.baseline.horizons.iter().zip(&what_if.horizons)
	{
		let shift = if (base_horizon.month.year, base_horizon.month.month) >= (2027, 3) {
			100_000
		} else {
			0
		};
		assert_eq!(
			scenario_horizon.net_worth,
			base_horizon.net_worth - shift,
			"{} months",
			base_horizon.months
		);
		assert_eq!(
			(scenario_horizon.band_low, scenario_horizon.band_high),
			(
				base_horizon.band_low.map(|l| l - shift),
				base_horizon.band_high.map(|h| h - shift)
			),
			"{} months: the band's width never changes",
			base_horizon.months
		);
	}
	// v18: each horizon carries the what-if's difference from the baseline,
	// in net worth and per account (FC-3); the baseline's is nil.
	for (base_horizon, scenario_horizon) in forecast.baseline.horizons.iter().zip(&what_if.horizons)
	{
		let shift = base_horizon.net_worth - scenario_horizon.net_worth;
		assert_eq!(scenario_horizon.net_worth_difference, Some(-shift));
		assert_eq!(base_horizon.net_worth_difference, None);
		assert!(
			base_horizon
				.accounts
				.iter()
				.all(|account| account.difference.is_none())
		);
		for account in &scenario_horizon.accounts {
			let expected = if account.account_id == CHECKING {
				-shift
			} else {
				0
			};
			assert_eq!(account.difference, Some(expected), "{}", account.name);
		}
	}
	assert!(
		forecast
			.accounts_today
			.iter()
			.all(|account| account.difference.is_none())
	);
	// v18: the band at every projected month (FC-4.2 step 5), none for the
	// current month's remainder, and the horizons are points of that series.
	for projection in [&forecast.baseline, what_if] {
		assert_eq!(
			(
				projection.months[0].band_low,
				projection.months[0].band_high
			),
			(None, None)
		);
		assert!(
			projection
				.months
				.iter()
				.skip(1)
				.all(|month| month.band_low.is_some())
		);
		for horizon in &projection.horizons {
			let month = &projection.months[horizon.months as usize];
			assert_eq!(month.month, horizon.month);
			assert_eq!(
				(month.band_low, month.band_high),
				(horizon.band_low, horizon.band_high)
			);
		}
		for (base_month, month) in forecast.baseline.months.iter().zip(&projection.months) {
			assert_eq!(
				month
					.band_high
					.zip(month.band_low)
					.map(|(high, low)| high - low),
				base_month
					.band_high
					.zip(base_month.band_low)
					.map(|(high, low)| high - low),
				"a what-if never widens the band"
			);
		}
	}
	// v18: net worth before today is the net worth report's, to the cent.
	assert_eq!(forecast.history.len(), 12);
	let report = block_on(session.net_worth(
		forecast.history[0].month,
		forecast.history[11].month,
		CancelToken::new(),
	))
	.unwrap();
	assert_eq!(forecast.history, report);
	assert_eq!(
		forecast.history[11].month,
		Month {
			year: 2026,
			month: 10
		},
		"the last complete month before today's"
	);

	session.undo().unwrap();
	let undone =
		block_on(session.forecast(TODAY.to_owned(), vec![scenario.clone()], CancelToken::new()))
			.unwrap();
	assert!(
		undone.scenarios[0]
			.horizons
			.iter()
			.all(|horizon| horizon.net_worth_difference == Some(0)),
		"an empty what-if differs by nothing"
	);
	assert_eq!(
		horizons(&undone.scenarios[0]),
		base,
		"undoing the event leaves the what-if at the baseline"
	);
}

#[test]
fn v17_add_what_if_with_its_first_event_is_one_undo_step_and_a_refusal_leaves_nothing() {
	// "Add what-if" makes the what-if and its first line in one command, so
	// one undo removes both, and a refused line refuses the what-if too:
	// nothing is written and the undo stack doesn't move.
	use veritas_ffi::{EntityKind, ScenarioChange};
	let scratch = Scratch::new("what-if-first-event");
	let session = import(&scratch);
	let repair = ScenarioChange::OneTime {
		date: "2027-03-15".to_owned(),
		account_id: CHECKING.to_owned(),
		category_id: Some(HOUSEHOLD.to_owned()),
		amount: -100_000,
	};
	let id = created_id(
		&session,
		Command::CreateScenario {
			name: "Roof repair".to_owned(),
			first_event: Some(repair.clone()),
			today: Some(TODAY.to_owned()),
		},
		EntityKind::Scenario,
	);
	let listed = session.scenarios(TODAY.to_owned()).unwrap();
	assert_eq!(listed.len(), 1);
	assert_eq!(listed[0].id, id);
	assert_eq!(listed[0].events.len(), 1);
	assert_eq!(listed[0].events[0].change, repair);
	let forecast =
		block_on(session.forecast(TODAY.to_owned(), vec![id.clone()], CancelToken::new())).unwrap();
	assert_ne!(
		forecast.scenarios[0].horizons.last().map(|h| h.net_worth),
		forecast.baseline.horizons.last().map(|h| h.net_worth),
		"the first line is in the projection"
	);

	session.undo().unwrap();
	assert!(
		session.scenarios(TODAY.to_owned()).unwrap().is_empty(),
		"one undo removes the what-if and its line together"
	);
	session.redo().unwrap();
	assert_eq!(session.scenarios(TODAY.to_owned()).unwrap().len(), 1);

	refused(
		&session,
		Command::CreateScenario {
			name: "Last month".to_owned(),
			first_event: Some(ScenarioChange::OneTime {
				date: "2026-10-01".to_owned(),
				account_id: CHECKING.to_owned(),
				category_id: None,
				amount: -100,
			}),
			today: Some(TODAY.to_owned()),
		},
	);
	refused(
		&session,
		Command::CreateScenario {
			name: "No date".to_owned(),
			first_event: Some(repair),
			today: None,
		},
	);
	assert!(
		matches!(
			session.perform(Command::CreateScenario {
				name: "Gone account".to_owned(),
				first_event: Some(ScenarioChange::OneTime {
					date: "2027-01-10".to_owned(),
					account_id: "no-such-account".to_owned(),
					category_id: None,
					amount: -100,
				}),
				today: Some(TODAY.to_owned()),
			}),
			Err(FfiError::NotFound { .. })
		),
		"an unknown account refuses the what-if too"
	);
	let names: Vec<String> = session
		.scenarios(TODAY.to_owned())
		.unwrap()
		.into_iter()
		.map(|scenario| scenario.name)
		.collect();
	assert_eq!(
		names,
		["Roof repair"],
		"a refused line leaves no what-if behind"
	);
	session.undo().unwrap();
	assert!(
		session.scenarios(TODAY.to_owned()).unwrap().is_empty(),
		"the refusals added no undo steps"
	);
}

#[test]
fn a_car_loan_built_in_the_app_is_forecast_payment_by_payment_as_fc_2_and_actual_say() {
	// The loan gap: a car loan made through the FFI with its terms (6.00%,
	// $300 a month), one recorded payment split by the wizard ($60 interest,
	// $20 escrow, a $5 late fee, $215 principal), and its monthly bill to
	// the loan from November. The forecast lists the loan with a known split
	// and FL-5d's "Not repeated" note for the fee, and each
	// payment splits FC-2's way: interest on the balance at the start of the
	// month at 6.00% / 12 rounded half up, the last escrow repeated, the rest
	// principal into the loan. Each payment adds back up to the bill, as
	// Actual's own forecast/generate has it on the same dates, and the loan's
	// balance at each horizon is today's less the principal paid by then.
	use veritas_ffi::{
		BillAmount, BillDate, BillDraft, BillFrequency, BillRepeat, BillRepeatEnd, CategoryKind,
		ForecastFlowKind, LoanPaymentDraft, LoanTerms,
	};
	let (scratch, session) = fresh("loan-forecast", "USD");
	let checking = new_account(
		&session,
		"Checking",
		veritas_ffi::NewAccountKind::Checking,
		5_000_000,
		None,
	);
	let loan = new_account(
		&session,
		"Car loan",
		veritas_ffi::NewAccountKind::Loan,
		1_200_000,
		Some(LoanTerms {
			rate_e8: Some(6_000_000),
			payment: Some(30_000),
			payment_day: Some(15),
			lender: Some("Credit union".to_owned()),
		}),
	);
	let veritas_ffi::KindTarget::One {
		category_id: principal,
	} = session.kind_target(CategoryKind::DebtPrincipal).unwrap()
	else {
		panic!("the starter set has one principal category");
	};
	let month = session.budget_month(NOVEMBER, TODAY.to_owned()).unwrap();
	let envelope = |name: &str| {
		month
			.groups
			.iter()
			.flat_map(|g| &g.envelopes)
			.find(|e| e.name == name)
			.unwrap_or_else(|| panic!("no starter envelope {name}"))
			.id
			.clone()
	};
	let (interest, escrow, fees) = (
		envelope("Miscellaneous"),
		envelope("Car Insurance"),
		envelope("Gifts"),
	);
	perform(
		&session,
		Command::RecordLoanPayment {
			payment: LoanPaymentDraft {
				id: Some("october".to_owned()),
				from_account_id: checking.clone(),
				loan_account_id: loan.clone(),
				date: "2026-10-15".to_owned(),
				total: 30_000,
				interest: 6_000,
				escrow: 2_000,
				fees: 500,
				principal_category_id: principal.clone(),
				interest_category_id: Some(interest.clone()),
				escrow_category_id: Some(escrow.clone()),
				fees_category_id: Some(fees.clone()),
				notes: None,
				cleared: true,
				fund_principal: false,
				sides: Vec::new(),
			},
		},
	);
	let loan_payee = session
		.payees()
		.unwrap()
		.into_iter()
		.find(|p| p.transfer_account_id.as_deref() == Some(loan.as_str()))
		.unwrap()
		.id;
	perform(
		&session,
		Command::CreateBill {
			bill_id: Some("car-payment".to_owned()),
			bill: BillDraft {
				name: Some("Car payment".to_owned()),
				payee_id: Some(loan_payee),
				account_id: Some(checking.clone()),
				amount: BillAmount::Exact { amount: -30_000 },
				date: BillDate::Repeat {
					repeat: BillRepeat {
						start: "2026-11-15".to_owned(),
						interval: 1,
						frequency: BillFrequency::Monthly,
						patterns: Vec::new(),
						weekend: None,
						end: BillRepeatEnd::Never,
					},
				},
				category_id: None,
				auto_post: false,
				extras: None,
				filed_as: None,
				icon: None,
				lines: None,
				parties: None,
			},
		},
	);

	let forecast =
		block_on(session.forecast(TODAY.to_owned(), Vec::new(), CancelToken::new())).unwrap();
	let listed = forecast
		.loans
		.iter()
		.find(|l| l.account_id == loan)
		.unwrap_or_else(|| {
			panic!(
				"the car loan is forecast, so it is listed: {:?}",
				forecast.loans
			)
		});
	assert!(
		!listed.estimated_from_amounts && !listed.interest_assumed_zero,
		"a mapped split is known: {listed:?}"
	);
	assert_eq!(listed.notes.len(), 1, "{:?}", listed.notes);
	assert!(
		listed.notes[0].starts_with("Not repeated: Gifts"),
		"FL-5d: the mapped fee isn't repeated, and the screen says so: {:?}",
		listed.notes
	);

	let mut by_date: std::collections::BTreeMap<String, Vec<&veritas_ffi::ForecastFlow>> =
		std::collections::BTreeMap::new();
	for flow in forecast
		.known_flows
		.iter()
		.filter(|f| f.bill_id.as_deref() == Some("car-payment"))
	{
		by_date.entry(flow.date.clone()).or_default().push(flow);
	}
	assert!(by_date.len() >= 12, "a year of payments: {}", by_date.len());
	let mut owed = 1_200_000 - 21_500;
	let mut paid_principal = std::collections::BTreeMap::new();
	for (date, flows) in &by_date {
		let part = |kind: ForecastFlowKind, category: Option<&str>| -> i64 {
			flows
				.iter()
				.filter(|f| {
					f.account_id == checking
						&& f.kind == kind && f.category_id.as_deref() == category
				})
				.map(|f| f.amount)
				.sum()
		};
		let month_interest = (owed * 600 + 60_000) / 120_000;
		let expected_principal = (30_000 - month_interest - 2_000).min(owed);
		assert_eq!(
			part(ForecastFlowKind::Expense, Some(&interest)),
			-month_interest,
			"{date}: interest on {owed} at 6.00%"
		);
		assert_eq!(
			part(ForecastFlowKind::Expense, Some(&escrow)),
			-2_000,
			"{date}: the last escrow, repeated"
		);
		let into_loan: i64 = flows
			.iter()
			.filter(|f| {
				f.account_id == checking
					&& f.kind == ForecastFlowKind::Transfer
					&& f.counterpart_account_id.as_deref() == Some(loan.as_str())
			})
			.map(|f| f.amount)
			.sum();
		assert_eq!(
			into_loan, -expected_principal,
			"{date}: the rest is principal into the loan"
		);
		assert_eq!(
			flows
				.iter()
				.filter(|f| f.account_id == checking)
				.map(|f| f.amount)
				.sum::<i64>(),
			-(month_interest + 2_000 + expected_principal),
			"{date}: the parts add back up to the payment"
		);
		owed -= expected_principal;
		paid_principal.insert(date.clone(), expected_principal);
	}
	for horizon in &forecast.baseline.horizons {
		let end = format!("{}-{:02}-31", horizon.month.year, horizon.month.month);
		let principal_by_then: i64 = paid_principal
			.iter()
			.filter(|(date, _)| date.as_str() <= end.as_str())
			.map(|(_, p)| p)
			.sum();
		let balance = horizon
			.accounts
			.iter()
			.find(|a| a.account_id == loan)
			.unwrap()
			.balance;
		assert_eq!(
			balance,
			-(1_178_500 - principal_by_then),
			"{} months: the loan's balance",
			horizon.months
		);
	}

	let zip = scratch.0.join("loan.zip").display().to_string();
	export(&session, &zip);
	let Some(oracle) = oracle() else {
		return;
	};
	let last = by_date.keys().last().unwrap().clone();
	let actual = node(&oracle, &["forecast-occurrences", &zip, &last]);
	let theirs: std::collections::BTreeMap<String, i64> = actual
		.as_array()
		.unwrap()
		.iter()
		.filter(|o| o["schedule"] == "car-payment" && o["account"] == checking.as_str())
		.map(|o| {
			(
				o["date"].as_str().unwrap().to_owned(),
				o["amount"].as_i64().unwrap(),
			)
		})
		.collect();
	let ours: std::collections::BTreeMap<String, i64> = by_date
		.iter()
		.map(|(date, flows)| {
			(
				date.clone(),
				flows
					.iter()
					.filter(|f| f.account_id == checking)
					.map(|f| f.amount)
					.sum(),
			)
		})
		.collect();
	assert_eq!(
		ours, theirs,
		"the same payment dates and amounts as Actual's forecast"
	);
}

#[test]
fn a_loan_and_the_bill_to_its_lender_are_listed_until_the_bill_pays_the_loan() {
	use veritas_ffi::{
		BillAmount, BillDate, BillDraft, BillFiling, BillFrequency, BillRepeat, BillRepeatEnd,
		CategoryKind, LoanCountedTwice, LoanPaymentDraft, LoanTerms, NewAccountKind,
	};
	let (_scratch, session) = fresh("counted-twice", "USD");
	let checking = new_account(
		&session,
		"Checking",
		NewAccountKind::Checking,
		5_000_000,
		None,
	);
	let terms = LoanTerms {
		rate_e8: Some(6_000_000),
		payment: Some(30_000),
		payment_day: Some(15),
		lender: Some("Credit union".to_owned()),
	};
	let loan = new_account(
		&session,
		"Car loan",
		NewAccountKind::Loan,
		1_200_000,
		Some(terms),
	);
	let veritas_ffi::KindTarget::One {
		category_id: principal,
	} = session.kind_target(CategoryKind::DebtPrincipal).unwrap()
	else {
		panic!("the starter set has one principal category");
	};
	let month = session.budget_month(NOVEMBER, TODAY.to_owned()).unwrap();
	let mut envelopes = month.groups.iter().flat_map(|group| &group.envelopes);
	let interest = envelopes.find(|one| one.name == "Miscellaneous").unwrap();
	let paid = LoanPaymentDraft {
		id: Some("october".to_owned()),
		from_account_id: checking.clone(),
		loan_account_id: loan.clone(),
		date: "2026-10-15".to_owned(),
		total: 30_000,
		interest: 6_000,
		escrow: 0,
		fees: 0,
		principal_category_id: principal,
		interest_category_id: Some(interest.id.clone()),
		escrow_category_id: None,
		fees_category_id: None,
		notes: None,
		cleared: true,
		fund_principal: false,
		sides: Vec::new(),
	};
	perform(&session, Command::RecordLoanPayment { payment: paid });
	let mut shop = entry(&checking, "2026-10-20", -500, &interest.id, "");
	if let Command::AddTransaction { transaction } = &mut shop {
		transaction.payee_name = Some("CREDIT Union".to_owned());
	}
	perform(&session, shop);
	let payees = session.payees().unwrap();
	let lender = payees
		.iter()
		.find(|one| one.name.to_lowercase() == "credit union");
	let the_loan = payees
		.iter()
		.find(|one| one.transfer_account_id.as_ref() == Some(&loan));
	let the_loan = the_loan.unwrap().id.clone();
	let bill = |payee: &str, category: Option<&String>| BillDraft {
		name: Some("Auto".to_owned()),
		payee_id: Some(payee.to_owned()),
		account_id: Some(checking.clone()),
		amount: BillAmount::Exact { amount: -30_000 },
		date: BillDate::Repeat {
			repeat: BillRepeat {
				start: "2026-12-15".to_owned(),
				interval: 1,
				frequency: BillFrequency::Monthly,
				patterns: Vec::new(),
				weekend: None,
				end: BillRepeatEnd::Never,
			},
		},
		category_id: category.cloned(),
		auto_post: false,
		extras: None,
		filed_as: None,
		icon: None,
		lines: None,
		parties: None,
	};
	let ahead = || {
		let forecast = session.forecast(TODAY.to_owned(), Vec::new(), CancelToken::new());
		let forecast = block_on(forecast).unwrap();
		let flows = forecast.known_flows.iter();
		let january = flows.filter(|flow| flow.date == "2027-01-15" && flow.account_id == checking);
		let taken: i64 = january.map(|flow| flow.amount).sum();
		(forecast.loans_counted_twice, taken)
	};
	assert_eq!(ahead(), (Vec::new(), -30_000));

	perform(
		&session,
		Command::CreateBill {
			bill_id: Some("auto".to_owned()),
			bill: bill(&lender.unwrap().id, Some(&interest.id)),
		},
	);
	let twice = LoanCountedTwice {
		loan_account_id: loan.clone(),
		loan_name: "Car loan".to_owned(),
		bill_id: "auto".to_owned(),
		bill_name: "Auto".to_owned(),
		filing: BillFiling::Bill,
		is_split: false,
	};
	assert_eq!(ahead(), (vec![twice.clone()], -60_000));
	let file = |filing| Command::FileBill {
		bill_id: "auto".to_owned(),
		filing,
	};
	perform(&session, file(BillFiling::Scheduled));
	let scheduled = LoanCountedTwice {
		filing: BillFiling::Scheduled,
		..twice
	};
	assert_eq!(ahead(), (vec![scheduled], -60_000));
	perform(&session, file(BillFiling::Bill));

	perform(
		&session,
		Command::EditBill {
			bill_id: "auto".to_owned(),
			bill: bill(&the_loan, None),
		},
	);
	assert_eq!(ahead(), (Vec::new(), -30_000), "the bill pays the loan");
}

#[test]
fn every_forecast_loan_is_listed_and_a_clean_one_has_no_notes() {
	// Architect, #83: forecast.loans lists every loan the forecast splits,
	// in Actual's account order, so the screen can show which loans are
	// forecast. Two loans with terms and a last payment the wizard mapped
	// with interest and principal only, no escrow and no fee, carry no
	// notes and neither flag. A loan with no payment to read from stays in
	// unforecast.
	use veritas_ffi::{CategoryKind, LoanPaymentDraft, LoanTerms};
	let (_scratch, session) = fresh("clean-loans", "USD");
	let checking = new_account(
		&session,
		"Checking",
		veritas_ffi::NewAccountKind::Checking,
		5_000_000,
		None,
	);
	let terms = || {
		Some(LoanTerms {
			rate_e8: Some(6_000_000),
			payment: Some(30_000),
			payment_day: Some(15),
			lender: None,
		})
	};
	let car = new_account(
		&session,
		"Car loan",
		veritas_ffi::NewAccountKind::Loan,
		1_200_000,
		terms(),
	);
	let boat = new_account(
		&session,
		"Boat loan",
		veritas_ffi::NewAccountKind::Loan,
		1_200_000,
		terms(),
	);
	let unpaid = new_account(
		&session,
		"Unpaid loan",
		veritas_ffi::NewAccountKind::Loan,
		1_200_000,
		terms(),
	);
	let veritas_ffi::KindTarget::One {
		category_id: principal,
	} = session.kind_target(CategoryKind::DebtPrincipal).unwrap()
	else {
		panic!("the starter set has one principal category");
	};
	let interest = session
		.budget_month(NOVEMBER, TODAY.to_owned())
		.unwrap()
		.groups
		.iter()
		.flat_map(|g| &g.envelopes)
		.find(|e| e.name == "Miscellaneous")
		.unwrap()
		.id
		.clone();
	for loan in [&car, &boat] {
		perform(
			&session,
			Command::RecordLoanPayment {
				payment: LoanPaymentDraft {
					id: Some(format!("october-{loan}")),
					from_account_id: checking.clone(),
					loan_account_id: loan.clone(),
					date: "2026-10-15".to_owned(),
					total: 30_000,
					interest: 6_000,
					escrow: 0,
					fees: 0,
					principal_category_id: principal.clone(),
					interest_category_id: Some(interest.clone()),
					escrow_category_id: None,
					fees_category_id: None,
					notes: None,
					cleared: true,
					fund_principal: false,
					sides: Vec::new(),
				},
			},
		);
	}

	let forecast =
		block_on(session.forecast(TODAY.to_owned(), Vec::new(), CancelToken::new())).unwrap();
	let listed: Vec<(&str, &str, bool, bool, usize)> = forecast
		.loans
		.iter()
		.map(|l| {
			(
				l.account_id.as_str(),
				l.name.as_str(),
				l.estimated_from_amounts,
				l.interest_assumed_zero,
				l.notes.len(),
			)
		})
		.collect();
	assert_eq!(
		listed,
		[
			(car.as_str(), "Car loan", false, false, 0),
			(boat.as_str(), "Boat loan", false, false, 0),
		],
		"both clean loans, in account order, with no notes"
	);
	assert!(
		forecast
			.unforecast
			.iter()
			.any(|item| item.loan_account_id.as_deref() == Some(unpaid.as_str())),
		"a loan the forecast can't use stays in unforecast: {:?}",
		forecast.unforecast
	);
}

#[test]
fn st3_a_budget_with_no_account_groups_sends_the_type_heading_ids() {
	// fixtures/synthetic/small has no account_groups rows, so every section is
	// an ST-3 type heading with its documented id (contracts/ffi.md, balanceSheet).
	let scratch = Scratch::new("type-headings");
	let session = block_on(Session::import_actual_zip(
		fixture("small"),
		scratch.budget(),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	let sheet = block_on(session.balance_sheet(TODAY.to_owned(), CancelToken::new())).unwrap();
	let expected = [
		("type.cash", "Cash"),
		("type.credit", "Credit"),
		("type.investments", "Investments & other assets"),
		("type.loans", "Loans"),
	];
	let sections: Vec<_> = sheet.assets.iter().chain(&sheet.liabilities).collect();
	assert!(!sections.is_empty());
	for section in sections {
		let pair = (
			section.group_id.as_deref().unwrap_or_default(),
			section.group_name.as_deref().unwrap_or_default(),
		);
		assert!(expected.contains(&pair), "{pair:?}");
		assert_eq!(
			section.total,
			section.accounts.iter().map(|line| line.amount).sum::<i64>()
		);
	}
	assert_eq!(
		sheet.total_assets - sheet.total_liabilities,
		sheet.net_worth
	);
	session.close().unwrap();
}

fn categories(session: &Session) -> Vec<String> {
	session
		.budget_month(NOVEMBER, TODAY.to_owned())
		.unwrap()
		.groups
		.into_iter()
		.flat_map(|group| group.envelopes)
		.map(|envelope| envelope.id)
		.collect()
}

fn stored_meta(
	scratch: &Scratch,
	category: &str,
) -> Option<(Option<String>, Option<String>, Option<i64>)> {
	let db = Path::new(&scratch.budget()).join(veritas_session::DB_FILE);
	let conn =
		rusqlite::Connection::open_with_flags(&db, rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY)
			.unwrap();
	conn.query_row(
		"SELECT kind, tax_bucket, archived_on FROM category_meta WHERE category_id = ?1",
		[category],
		|row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
	)
	.ok()
}

fn with_unknown_bucket(scratch: &Scratch, session: Arc<Session>, category: &str) -> Arc<Session> {
	session.close().unwrap();
	let db = Path::new(&scratch.budget()).join(veritas_session::DB_FILE);
	rusqlite::Connection::open(&db)
		.unwrap()
		.execute_batch(&format!(
			"INSERT INTO category_meta (category_id, tax_bucket) VALUES ('{category}', 'schedule_c')
			 ON CONFLICT (category_id) DO UPDATE SET tax_bucket = 'schedule_c';"
		))
		.unwrap();
	let session = children::while_no_child_starts(|| {
		block_on(Session::open(
			scratch.budget(),
			TODAY.to_owned(),
			CancelToken::new(),
		))
		.unwrap()
	});
	session.budget_month(NOVEMBER, TODAY.to_owned()).unwrap();
	session
}

#[test]
fn a_goal_keeps_an_icon_this_version_does_not_know() {
	let (scratch, session) = fresh("goal-icon-newer", "USD");
	session
		.perform(Command::CreateGoal {
			name: "New laptop".to_owned(),
			target: 50_000,
			target_date: None,
			icon: Some("laptop".to_owned()),
			color: None,
		})
		.unwrap();
	session.close().unwrap();
	rusqlite::Connection::open(Path::new(&scratch.budget()).join(veritas_session::DB_FILE))
		.unwrap()
		.execute("UPDATE goals SET icon = 'hologram'", [])
		.unwrap();
	let session = children::while_no_child_starts(|| {
		block_on(Session::open(
			scratch.budget(),
			TODAY.to_owned(),
			CancelToken::new(),
		))
		.unwrap()
	});
	let goal = || session.goals(TODAY.to_owned()).unwrap().goals.remove(0);
	let set = |icon: &str| {
		session.perform(Command::SetGoalIcon {
			goal_id: goal().id,
			icon: Some(icon.to_owned()),
		})
	};
	set("hologram").unwrap();
	assert!(matches!(set("spaceship"), Err(FfiError::Invalid { .. })));
	session
		.perform(Command::RetargetGoal {
			goal_id: goal().id,
			target: 60_000,
			target_date: None,
		})
		.unwrap();
	assert_eq!(goal().target, 60_000);
	assert_eq!(goal().icon.as_deref(), Some("hologram"));
}

#[test]
fn a_category_named_twice_in_one_batch_takes_its_last_entry() {
	// contracts/ffi.md v68: "A category or tag named twice takes its last entry."
	let scratch = Scratch::new("tax-batch-twice");
	let session = import(&scratch);

	perform(
		&session,
		changes(
			&[(HOUSEHOLD, Some(TaxBucket::Medical)), (HOUSEHOLD, None)],
			&[],
		),
	);
	assert_eq!(
		buckets(&session),
		[],
		"Household was cleared by its last entry"
	);
}

#[test]
fn a_category_given_two_buckets_in_one_batch_keeps_the_second() {
	let scratch = Scratch::new("tax-batch-two-buckets");
	let session = import(&scratch);
	session
		.perform(changes(
			&[
				(GROCERIES, Some(TaxBucket::Medical)),
				(GROCERIES, Some(TaxBucket::Charitable)),
			],
			&[],
		))
		.expect("two different buckets for one category is still one batch");
	assert_eq!(
		buckets(&session),
		[(GROCERIES.to_owned(), TaxBucket::Charitable)]
	);
}

#[test]
fn a_tag_named_twice_in_one_batch_takes_its_last_entry_however_it_is_typed() {
	let scratch = Scratch::new("tax-tag-twice");
	let session = import(&scratch);
	let medical = Some(TaxTagMeaning::Bucket {
		bucket: TaxBucket::Medical,
	});
	perform(
		&session,
		Command::SetTaxTag {
			tag: "rx".to_owned(),
			meaning: medical,
		},
	);

	perform(&session, changes(&[], &[("rx", None), ("#rx", medical)]));
	assert_eq!(
		tag_meanings(&session),
		[("rx".to_owned(), medical)],
		"#rx is rx, and its last entry keeps Medical"
	);
}

#[test]
fn a_tag_given_two_meanings_in_one_batch_keeps_the_second() {
	let scratch = Scratch::new("tax-tag-two-meanings");
	let session = import(&scratch);
	let medical = Some(TaxTagMeaning::Bucket {
		bucket: TaxBucket::Medical,
	});
	let education = Some(TaxTagMeaning::Bucket {
		bucket: TaxBucket::Education,
	});
	session
		.perform(changes(&[], &[("school", medical), ("#school", education)]))
		.expect("two meanings for one tag is still one batch");
	assert_eq!(tag_meanings(&session), [("school".to_owned(), education)]);
}

#[test]
fn a_batch_changes_only_the_bucket_and_keeps_the_envelopes_kind_and_archive() {
	let scratch = Scratch::new("tax-batch-meta");
	let session = import(&scratch);
	perform(
		&session,
		Command::SetCategoryKind {
			category_id: HOUSEHOLD.to_owned(),
			kind: veritas_ffi::CategoryKind::Savings,
		},
	);
	perform(
		&session,
		Command::ArchiveCategory {
			category_id: HOUSEHOLD.to_owned(),
		},
	);
	let (kind, bucket, archived_on) = stored_meta(&scratch, HOUSEHOLD).unwrap();
	assert_eq!(kind.as_deref(), Some("savings"));
	assert_eq!(bucket, None);
	assert!(archived_on.is_some());

	perform(&session, changes(&[(HOUSEHOLD, Some(TaxBucket::Hsa))], &[]));
	assert_eq!(
		stored_meta(&scratch, HOUSEHOLD),
		Some((kind.clone(), Some("hsa".to_owned()), archived_on)),
		"TAX-9: every bucket on a savings envelope, and the archive stays"
	);
	assert_eq!(
		buckets(&session),
		[(HOUSEHOLD.to_owned(), TaxBucket::Hsa)],
		"an archived envelope's bucket is still listed (TAX-10)"
	);

	perform(&session, changes(&[(HOUSEHOLD, None)], &[]));
	assert_eq!(
		stored_meta(&scratch, HOUSEHOLD),
		Some((kind.clone(), None, archived_on)),
		"clearing the bucket leaves the kind and the archive"
	);
	session.undo().unwrap();
	session.undo().unwrap();
	assert_eq!(
		stored_meta(&scratch, HOUSEHOLD),
		Some((kind, None, archived_on)),
		"undoing both steps puts back exactly what was there"
	);
}

#[test]
fn a_renamed_or_archived_envelope_keeps_counting_in_its_bucket() {
	// TAX-3.7 and TAX-5: history in a hidden or archived category still
	// counts, and the detail file names it as it is now.
	let scratch = Scratch::new("tax-rename");
	let session = import(&scratch);
	perform(
		&session,
		changes(&[(HOUSEHOLD, Some(TaxBucket::Charitable))], &[]),
	);
	for amount in [-10000, -5000, 2000] {
		perform(
			&session,
			entry(CHECKING, "2027-01-10", amount, HOUSEHOLD, ""),
		);
	}
	let counted = total(&tax_summary(&session), TaxBucket::Charitable);
	assert_eq!(counted, Some((13000, 3, false)));

	perform(
		&session,
		Command::RenameCategory {
			category_id: HOUSEHOLD.to_owned(),
			name: "Donations".to_owned(),
		},
	);
	perform(
		&session,
		Command::ArchiveCategory {
			category_id: HOUSEHOLD.to_owned(),
		},
	);
	let session = reopen(&scratch, session);
	assert_eq!(
		buckets(&session),
		[(HOUSEHOLD.to_owned(), TaxBucket::Charitable)]
	);
	let summary = tax_summary(&session);
	assert_eq!(total(&summary, TaxBucket::Charitable), counted);
	let household_rows: Vec<&str> = summary
		.detail_csv
		.lines()
		.filter(|line| line.contains(",charitable,"))
		.collect();
	assert_eq!(household_rows.len(), 3, "{}", summary.detail_csv);
	assert!(
		household_rows
			.iter()
			.all(|line| line.contains(",Donations,archived,")),
		"{household_rows:?}"
	);
}

#[test]
fn a_deleted_envelope_refuses_the_batch_and_its_moved_history_counts_under_the_target() {
	let scratch = Scratch::new("tax-delete");
	let session = import(&scratch);
	perform(
		&session,
		changes(&[(HOUSEHOLD, Some(TaxBucket::Charitable))], &[]),
	);
	for amount in [-10000, -5000] {
		perform(
			&session,
			entry(CHECKING, "2027-01-10", amount, HOUSEHOLD, ""),
		);
	}
	perform(
		&session,
		Command::DeleteCategoryMovingHistory {
			category_id: HOUSEHOLD.to_owned(),
			to_category_id: GROCERIES.to_owned(),
		},
	);
	assert_eq!(buckets(&session), [], "a deleted envelope isn't listed");
	assert_eq!(
		total(&tax_summary(&session), TaxBucket::Charitable),
		None,
		"TAX-3.7: the rows follow Groceries, which has no bucket"
	);

	let undo_before = session.state().unwrap().undo_name;
	assert!(matches!(
		session.perform(changes(
			&[
				(GROCERIES, Some(TaxBucket::Medical)),
				(HOUSEHOLD, Some(TaxBucket::Medical))
			],
			&[]
		)),
		Err(FfiError::NotFound { .. })
	));
	assert_eq!(buckets(&session), [], "nothing written");
	assert_eq!(session.state().unwrap().undo_name, undo_before);

	perform(
		&session,
		changes(&[(GROCERIES, Some(TaxBucket::Charitable))], &[]),
	);
	assert_eq!(
		total(&tax_summary(&session), TaxBucket::Charitable),
		Some((15000, 2, false)),
		"the moved rows count under Groceries' bucket"
	);
	session.undo().unwrap();
	session.undo().unwrap();
	assert_eq!(
		buckets(&session),
		[(HOUSEHOLD.to_owned(), TaxBucket::Charitable)],
		"undoing the delete brings back Household and its bucket"
	);
	assert_eq!(
		total(&tax_summary(&session), TaxBucket::Charitable),
		Some((15000, 2, false))
	);
}

#[test]
fn one_batch_over_every_envelope_and_many_tags_undoes_and_reopens_whole() {
	let scratch = Scratch::new("tax-many");
	let session = import(&scratch);
	let all = [
		TaxBucket::W2Income,
		TaxBucket::InterestIncome,
		TaxBucket::BusinessIncome,
		TaxBucket::BusinessExpense,
		TaxBucket::Charitable,
		TaxBucket::Medical,
		TaxBucket::Education,
		TaxBucket::Hsa,
		TaxBucket::RetirementContribution,
		TaxBucket::TaxesWithheld,
	];
	let envelopes = categories(&session);
	assert!(envelopes.len() > all.len(), "{} envelopes", envelopes.len());
	let tag_names: Vec<String> = (0..60).map(|n| format!("tag{n:02}")).collect();
	let command = Command::SetTaxBuckets {
		categories: envelopes
			.iter()
			.enumerate()
			.map(|(n, id)| TaxBucketChange {
				category_id: id.clone(),
				bucket: Some(all[n % all.len()]),
			})
			.collect(),
		tags: tag_names
			.iter()
			.enumerate()
			.map(|(n, tag)| TaxTagChange {
				tag: tag.clone(),
				meaning: if n % 11 == 10 {
					Some(TaxTagMeaning::Exclude)
				} else {
					Some(TaxTagMeaning::Bucket {
						bucket: all[n % 11],
					})
				},
			})
			.collect(),
	};
	let before = (buckets(&session), tag_meanings(&session));
	let undo_before = session.state().unwrap().undo_name;
	perform(&session, command);
	let after = (buckets(&session), tag_meanings(&session));
	assert_eq!(after.0.len(), envelopes.len());
	assert_eq!(after.1.len(), tag_names.len());

	session.undo().unwrap();
	assert_eq!((buckets(&session), tag_meanings(&session)), before);
	assert_eq!(
		session.state().unwrap().undo_name,
		undo_before,
		"it was one step"
	);
	session.redo().unwrap();
	let session = reopen(&scratch, session);
	assert_eq!((buckets(&session), tag_meanings(&session)), after);
}

#[test]
fn an_envelope_with_an_unknown_stored_bucket_is_listed_so_the_app_can_say_unknown_bucket() {
	// TAX-10: a bucket id not in TAX-2 "is shown as Unknown bucket, checks
	// nothing, and can be replaced". The app can only show that if the
	// setup lists the envelope.
	let scratch = Scratch::new("tax-unknown-listed");
	let session = import(&scratch);
	let session = with_unknown_bucket(&scratch, session, HOUSEHOLD);
	assert!(
		session
			.tax_setup()
			.unwrap()
			.categories
			.iter()
			.any(|line| line.category_id == HOUSEHOLD),
		"Household's unknown bucket is listed"
	);
}

#[test]
fn a_batch_replaces_or_clears_an_unknown_stored_bucket() {
	let scratch = Scratch::new("tax-unknown-replaced");
	let session = import(&scratch);
	let session = with_unknown_bucket(&scratch, session, HOUSEHOLD);
	perform(
		&session,
		entry(CHECKING, "2027-01-10", -4000, HOUSEHOLD, ""),
	);
	assert_eq!(
		tax_summary(&session).buckets,
		[],
		"TAX-3.6: the unknown id counts nowhere"
	);

	perform(&session, changes(&[(HOUSEHOLD, None)], &[]));
	assert_eq!(
		stored_meta(&scratch, HOUSEHOLD).and_then(|meta| meta.1),
		None
	);
	session.undo().unwrap();
	assert_eq!(
		stored_meta(&scratch, HOUSEHOLD)
			.and_then(|meta| meta.1)
			.as_deref(),
		Some("schedule_c"),
		"undo puts the unknown id back as it was"
	);

	perform(
		&session,
		changes(&[(HOUSEHOLD, Some(TaxBucket::Medical))], &[]),
	);
	assert_eq!(
		total(&tax_summary(&session), TaxBucket::Medical),
		Some((4000, 1, false))
	);
}

#[test]
fn actual_reads_every_one_of_its_own_tables_the_same_after_a_batch() {
	let scratch = Scratch::new("tax-actual-untouched");
	let session = import(&scratch);
	perform(
		&session,
		entry(CHECKING, "2027-01-10", -1500, GROCERIES, "#rx"),
	);
	let Some(oracle) = oracle() else {
		return;
	};
	let before_zip = scratch.join("before.zip");
	export(&session, &before_zip);
	let before = node(&oracle, &["dump", &before_zip]);

	perform(
		&session,
		changes(
			&[
				(HOUSEHOLD, Some(TaxBucket::Charitable)),
				(INCOME, Some(TaxBucket::W2Income)),
			],
			&[(
				"rx",
				Some(TaxTagMeaning::Bucket {
					bucket: TaxBucket::Medical,
				}),
			)],
		),
	);
	let after_zip = scratch.join("after.zip");
	export(&session, &after_zip);
	let after = node(&oracle, &["dump", &after_zip]);
	assert_eq!(
		actual_tables_without_the_new_tag(&after, &before, "rx"),
		actual_tables(&before),
		"Actual opens the file and every table and budget figure it owns is as it was, but for the tag now listed"
	);
	assert_eq!(
		veritas_rows(&after, "veritas_tax_tag", "tag"),
		[("rx".to_owned(), "medical".to_owned())]
	);
}

#[test]
fn the_setup_says_which_envelopes_are_archived_and_which_buckets_it_doesnt_know() {
	// TAX-10: an archived envelope is labelled "Archived" from the core's flag,
	// and an unknown id is listed with no bucket so the app can say "Unknown bucket".
	let scratch = Scratch::new("tax-setup-flags");
	let session = import(&scratch);
	perform(
		&session,
		changes(
			&[
				(HOUSEHOLD, Some(TaxBucket::Charitable)),
				(GROCERIES, Some(TaxBucket::Medical)),
			],
			&[],
		),
	);
	perform(
		&session,
		Command::ArchiveCategory {
			category_id: HOUSEHOLD.to_owned(),
		},
	);
	let lines = session.tax_setup().unwrap().categories;
	let line = |id: &str| {
		lines
			.iter()
			.find(|line| line.category_id == id)
			.cloned()
			.unwrap()
	};
	assert!(line(HOUSEHOLD).archived);
	assert!(!line(GROCERIES).archived);
	assert!(!line(HOUSEHOLD).unknown_bucket);

	let session = with_unknown_bucket(&scratch, session, GROCERIES);
	let unknown = session
		.tax_setup()
		.unwrap()
		.categories
		.into_iter()
		.find(|line| line.category_id == GROCERIES)
		.unwrap();
	assert_eq!((unknown.bucket, unknown.unknown_bucket), (None, true));
}

#[test]
fn setting_the_bucket_an_envelope_already_has_is_no_change() {
	// TAX-10: re-picking the checked bucket, or None on an envelope with no
	// bucket, writes nothing and adds no undo step.
	let scratch = Scratch::new("tax-same-bucket");
	let session = import(&scratch);
	let set = |bucket: Option<TaxBucket>| Command::SetCategoryTaxBucket {
		category_id: HOUSEHOLD.to_owned(),
		bucket,
	};
	let untouched = session.state().unwrap().undo_name;
	perform(&session, set(None));
	assert_eq!(session.state().unwrap().undo_name, untouched);
	assert_eq!(
		stored_meta(&scratch, HOUSEHOLD),
		None,
		"no empty row is written"
	);

	perform(&session, set(Some(TaxBucket::Medical)));
	let once = session.state().unwrap().undo_name;
	perform(&session, set(Some(TaxBucket::Medical)));
	assert_eq!(session.state().unwrap().undo_name, once);
	session.undo().unwrap();
	assert_eq!(buckets(&session), []);
}

#[test]
fn a_mixed_batch_takes_every_envelopes_and_tags_last_entry_and_actual_reads_it_unchanged() {
	// contracts/ffi.md v68: "A category or tag named twice takes its last
	// entry." Tags are case-sensitive (TAX-1), so `RX` is its own tag while
	// `#rx` is `rx`.
	let scratch = Scratch::new("tax-batch-mixed");
	let session = import(&scratch);
	let medical = Some(TaxTagMeaning::Bucket {
		bucket: TaxBucket::Medical,
	});
	let education = Some(TaxTagMeaning::Bucket {
		bucket: TaxBucket::Education,
	});
	let charitable = Some(TaxTagMeaning::Bucket {
		bucket: TaxBucket::Charitable,
	});
	perform(
		&session,
		changes(&[(GROCERIES, Some(TaxBucket::Medical))], &[("rx", medical)]),
	);
	perform(
		&session,
		entry(CHECKING, "2027-01-10", -1500, GROCERIES, "#rx"),
	);
	perform(
		&session,
		entry(CHECKING, "2027-01-11", -700, GROCERIES, "#RX"),
	);
	perform(
		&session,
		entry(CHECKING, "2027-01-12", -4000, HOUSEHOLD, ""),
	);
	let oracle = oracle();
	let before = oracle.as_ref().map(|oracle| {
		let zip = scratch.join("mixed-before.zip");
		export(&session, &zip);
		node(oracle, &["dump", &zip])
	});

	perform(
		&session,
		changes(
			&[
				(HOUSEHOLD, Some(TaxBucket::Medical)),
				(GROCERIES, None),
				(HOUSEHOLD, None),
				(GROCERIES, Some(TaxBucket::Education)),
				(HOUSEHOLD, Some(TaxBucket::Charitable)),
				(GROCERIES, Some(TaxBucket::Medical)),
			],
			&[
				("rx", None),
				("RX", charitable),
				("#rx", education),
				("#RX", None),
				("rx", Some(TaxTagMeaning::Exclude)),
				("RX", education),
			],
		),
	);
	let changed = |session: &Session| {
		assert_eq!(
			buckets(session),
			[
				(HOUSEHOLD.to_owned(), TaxBucket::Charitable),
				(GROCERIES.to_owned(), TaxBucket::Medical),
			],
			"each envelope's third entry wins, and Groceries' matches what was stored"
		);
		assert_eq!(
			tag_meanings(session),
			[
				("RX".to_owned(), education),
				("rx".to_owned(), Some(TaxTagMeaning::Exclude)),
			],
			"rx and #rx are one tag; RX and #RX are another"
		);
		let summary = tax_summary(session);
		assert_eq!(
			total(&summary, TaxBucket::Charitable),
			Some((4000, 1, false))
		);
		assert_eq!(
			total(&summary, TaxBucket::Education),
			Some((700, 1, false)),
			"#RX counts under RX's bucket, not rx's"
		);
		assert_eq!(
			total(&summary, TaxBucket::Medical),
			None,
			"rx now leaves its row out, so Groceries' bucket counts nothing"
		);
	};
	changed(&session);
	assert_eq!(
		session.state().unwrap().undo_name.as_deref(),
		Some("Change Tax Buckets")
	);

	session.undo().unwrap();
	assert_eq!(
		buckets(&session),
		[(GROCERIES.to_owned(), TaxBucket::Medical)]
	);
	assert_eq!(tag_meanings(&session), [("rx".to_owned(), medical)]);
	assert_eq!(
		total(&tax_summary(&session), TaxBucket::Medical),
		Some((2200, 2, false)),
		"undone whole: RX was never mapped, so its row counts under Groceries' bucket"
	);
	session.redo().unwrap();
	changed(&session);
	let session = reopen(&scratch, session);
	changed(&session);

	let (Some(oracle), Some(before)) = (oracle, before) else {
		return;
	};
	let zip = scratch.join("mixed-after.zip");
	export(&session, &zip);
	let after = node(&oracle, &["dump", &zip]);
	assert_eq!(
		actual_tables_without_the_new_tag(&after, &before, "RX"),
		actual_tables(&before),
		"Actual opens the file and every table and budget figure it owns is as it was"
	);
	assert_eq!(
		veritas_rows(&after, "veritas_tax_tag", "tag"),
		[
			("RX".to_owned(), "education".to_owned()),
			("rx".to_owned(), "none".to_owned()),
		]
	);
}

#[test]
fn a_batch_whose_last_entries_all_keep_whats_stored_writes_nothing_and_takes_no_undo_step() {
	let scratch = Scratch::new("tax-batch-noop");
	let session = import(&scratch);
	let medical = Some(TaxTagMeaning::Bucket {
		bucket: TaxBucket::Medical,
	});
	perform(
		&session,
		changes(&[(GROCERIES, Some(TaxBucket::Medical))], &[("rx", medical)]),
	);

	perform(
		&session,
		changes(
			&[
				(GROCERIES, None),
				(GROCERIES, Some(TaxBucket::Charitable)),
				(GROCERIES, Some(TaxBucket::Medical)),
				(HOUSEHOLD, Some(TaxBucket::Medical)),
				(HOUSEHOLD, Some(TaxBucket::Education)),
				(HOUSEHOLD, None),
			],
			&[
				("#rx", None),
				("rx", Some(TaxTagMeaning::Exclude)),
				("#rx", medical),
				("RX", medical),
				("#RX", None),
			],
		),
	);
	assert_eq!(
		stored_meta(&scratch, HOUSEHOLD),
		None,
		"None after two buckets on an envelope with none writes no empty row"
	);
	assert_eq!(tag_meanings(&session), [("rx".to_owned(), medical)]);
	session.undo().unwrap();
	assert_eq!(
		(buckets(&session), tag_meanings(&session)),
		(Vec::new(), Vec::new()),
		"the one undo takes back the first batch, so the second took no step"
	);
	assert!(!session.state().unwrap().can_undo);
}

#[test]
fn an_unknown_bucket_counts_in_no_known_total_and_comes_back_on_undo_after_the_menus_none() {
	// TAX-3.6: an unknown id counts nowhere. TAX-10: it can be replaced,
	// and undo puts back exactly what was stored.
	let scratch = Scratch::new("tax-unknown-total");
	let session = import(&scratch);
	perform(
		&session,
		changes(
			&[
				(GROCERIES, Some(TaxBucket::Medical)),
				(INCOME, Some(TaxBucket::W2Income)),
			],
			&[],
		),
	);
	let session = with_unknown_bucket(&scratch, session, HOUSEHOLD);
	perform(
		&session,
		entry(CHECKING, "2027-01-10", -1500, GROCERIES, ""),
	);
	perform(
		&session,
		entry(CHECKING, "2027-01-11", -4000, HOUSEHOLD, ""),
	);
	perform(
		&session,
		entry(CHECKING, "2027-01-12", 90000, HOUSEHOLD, ""),
	);
	let only_known = |session: &Session| {
		let summary = tax_summary(session);
		assert_eq!(
			summary
				.buckets
				.iter()
				.map(|total| (total.bucket, total.total, total.count))
				.collect::<Vec<_>>(),
			[(TaxBucket::Medical, 1500, 1)],
			"Household's rows reach neither Medical nor W-2 income"
		);
		assert_eq!(summary.detail.len(), 1);
		assert!(!summary.detail_csv.contains("Household"));
	};
	only_known(&session);
	let unknown = |session: &Session| {
		session
			.tax_setup()
			.unwrap()
			.categories
			.into_iter()
			.find(|line| line.category_id == HOUSEHOLD)
			.map(|line| (line.bucket, line.unknown_bucket))
	};
	assert_eq!(unknown(&session), Some((None, true)));

	perform(
		&session,
		Command::SetCategoryTaxBucket {
			category_id: HOUSEHOLD.to_owned(),
			bucket: None,
		},
	);
	assert_eq!(
		stored_meta(&scratch, HOUSEHOLD).and_then(|meta| meta.1),
		None,
		"the menu's None clears the unknown id"
	);
	assert_eq!(
		unknown(&session),
		None,
		"with no bucket left, the setup no longer lists it"
	);
	only_known(&session);

	session.undo().unwrap();
	assert_eq!(
		stored_meta(&scratch, HOUSEHOLD)
			.and_then(|meta| meta.1)
			.as_deref(),
		Some("schedule_c")
	);
	assert_eq!(unknown(&session), Some((None, true)));
	only_known(&session);
	let session = reopen(&scratch, session);
	assert_eq!(unknown(&session), Some((None, true)));
	only_known(&session);
}

#[test]
fn bl5_the_paycheck_answer_becomes_one_income_bill_that_waits_for_paid_and_leaves_to_budget_alone()
{
	let scratch = Scratch::new("paycheck-bill");
	let session = block_on(Session::create_budget(
		"Paycheck".to_owned(),
		scratch.budget(),
		veritas_ffi::NumberFormat {
			currency: Some("USD".to_owned()),
			style: NumberStyle::CommaDot,
			hide_decimals: false,
			symbol_first: None,
			symbol_space: None,
		},
		veritas_ffi::NewBudgetOptions {
			retirement_401k: false,
			hsa: false,
			accounts: vec![veritas_ffi::NewAccount {
				name: "Main".to_owned(),
				kind: veritas_ffi::NewAccountKind::Checking,
				starting_balance: 150_000,
				loan: None,
				savings_rate: None,
			}],
		},
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	let main = session.overview(TODAY.to_owned()).unwrap().groups[0].accounts[0]
		.id
		.clone();
	let to_budget = || {
		session
			.budget_month(NOVEMBER, TODAY.to_owned())
			.unwrap()
			.to_budget
	};
	let before = to_budget();
	let paychecks = || {
		session
			.bills(TODAY.to_owned())
			.unwrap()
			.into_iter()
			.filter(|bill| bill.name.as_deref() == Some("Paycheck"))
			.collect::<Vec<_>>()
	};
	assert!(paychecks().is_empty());

	refused(
		&session,
		Command::CreatePaycheckBill {
			amount: 0,
			cadence: DepositCadence::Monthly,
			account_id: Some(main.clone()),
			next_payday: None,
		},
	);
	perform(
		&session,
		Command::CreatePaycheckBill {
			amount: 240_000,
			cadence: DepositCadence::Varies,
			account_id: Some(main.clone()),
			next_payday: None,
		},
	);
	perform(
		&session,
		Command::CreatePaycheckBill {
			amount: 240_000,
			cadence: DepositCadence::EveryTwoWeeks,
			account_id: None,
			next_payday: None,
		},
	);
	assert!(paychecks().is_empty());

	let paycheck = Command::CreatePaycheckBill {
		amount: 240_050,
		cadence: DepositCadence::EveryTwoWeeks,
		account_id: Some(main.clone()),
		next_payday: None,
	};
	perform(&session, paycheck.clone());
	perform(&session, paycheck);
	let made = paychecks();
	assert_eq!(made.len(), 1);
	let bill = &made[0];
	assert!(bill.is_income);
	assert!(!bill.auto_post);
	assert_eq!(bill.scheduled_amount, Some(240_050));
	assert_eq!(bill.account_id.as_deref(), Some(main.as_str()));
	assert_eq!(bill.payee_id, None);
	assert_eq!(bill.next_date.as_deref(), Some("2026-11-27"));
	assert_eq!(to_budget(), before);

	session.undo().unwrap();
	assert!(paychecks().is_empty());
}

#[test]
fn a_loan_with_a_bill_and_no_payment_yet_says_how_it_is_counted() {
	use veritas_ffi::{
		BillAmount, BillDate, BillDraft, BillFrequency, BillRepeat, BillRepeatEnd, LoanTerms,
		NewAccountKind,
	};
	let (_scratch, session) = fresh("never-paid-loans", "USD");
	let account = |name, kind, amount, terms| new_account(&session, name, kind, amount, terms);
	let checking = account("Checking", NewAccountKind::Checking, 5_000_000, None);
	let rate = LoanTerms {
		rate_e8: Some(6_000_000),
		payment: None,
		payment_day: None,
		lender: None,
	};
	for (name, kind, terms) in [
		("House", NewAccountKind::Mortgage, Some(rate)),
		("Camper loan", NewAccountKind::Loan, None),
	] {
		let loan = account(name, kind, 1_200_000, terms);
		let payees = session.payees().unwrap().into_iter();
		let mut payees = payees.filter(|payee| payee.transfer_account_id.as_ref() == Some(&loan));
		let bill = BillDraft {
			name: Some(format!("{name} payment")),
			payee_id: Some(payees.next().unwrap().id),
			account_id: Some(checking.clone()),
			amount: BillAmount::Exact { amount: -30_000 },
			date: BillDate::Repeat {
				repeat: BillRepeat {
					start: "2026-12-15".to_owned(),
					interval: 1,
					frequency: BillFrequency::Monthly,
					patterns: Vec::new(),
					weekend: None,
					end: BillRepeatEnd::Never,
				},
			},
			category_id: None,
			auto_post: false,
			extras: None,
			filed_as: None,
			icon: None,
			lines: None,
			parties: None,
		};
		let bill_id = Some(name.to_owned());
		perform(&session, Command::CreateBill { bill_id, bill });
	}

	let forecast =
		block_on(session.forecast(TODAY.to_owned(), Vec::new(), CancelToken::new())).unwrap();
	assert!(forecast.unforecast.is_empty(), "{:?}", forecast.unforecast);
	let escrow = "No escrow is counted until a recorded payment includes some, so any escrow in the bill leaves less for the loan than shown";
	let notes = |notes: &[&str]| notes.iter().map(|&note| note.to_owned()).collect();
	let listed: Vec<(String, bool, Vec<String>)> = forecast
		.loans
		.into_iter()
		.map(|loan| {
			assert!(!loan.estimated_from_amounts);
			(loan.name, loan.interest_assumed_zero, loan.notes)
		})
		.collect();
	assert_eq!(
		listed,
		[
			(
				"House".to_owned(),
				false,
				notes(&[
					"Interest comes from its rate, since no payment is recorded yet",
					escrow
				])
			),
			(
				"Camper loan".to_owned(),
				true,
				notes(&[
					"Interest counts as 0 until you add a rate, since no payment is recorded yet"
				])
			),
		]
	);
}

/// Two paychecks and the rent, each set up after months of typing them by hand.
#[test]
fn bills_set_up_after_months_of_payments_count_once_in_the_forecast() {
	use veritas_ffi::{
		BillAmount, BillDate, BillDraft, BillFrequency, BillRepeat, BillRepeatEnd,
		ForecastFlowKind, NewAccountKind,
	};
	let (_scratch, session) = fresh("set-up-later", "USD");
	let checking = new_account(
		&session,
		"Checking",
		NewAccountKind::Checking,
		100_000,
		None,
	);
	let month = session.budget_month(NOVEMBER, TODAY.to_owned()).unwrap();
	let first = |is_income: bool| {
		let mut groups = month.groups.iter();
		let group = groups.find(|group| group.is_income == is_income).unwrap();
		group.envelopes[0].id.clone()
	};
	let (income, spending) = (first(true), first(false));
	for (payee, amount, day, months, envelope) in [
		("Day job", 238_500, "05", 5..=11, &income),
		("Night job", 90_000, "20", 5..=10, &income),
		("Landlord", -165_000, "01", 5..=11, &spending),
	] {
		for month in months {
			let mut paid = entry(
				&checking,
				&format!("2026-{month:02}-{day}"),
				amount,
				envelope,
				"",
			);
			if let Command::AddTransaction { transaction } = &mut paid {
				transaction.payee_name = Some(payee.to_owned());
			}
			perform(&session, paid);
		}
		let payees = session.payees().unwrap();
		let next = if day == "20" { "2026-11" } else { "2026-12" };
		let bill = BillDraft {
			name: Some(payee.to_owned()),
			payee_id: payees
				.iter()
				.find(|one| one.name == payee)
				.map(|one| one.id.clone()),
			account_id: Some(checking.clone()),
			amount: BillAmount::Exact { amount },
			date: BillDate::Repeat {
				repeat: BillRepeat {
					start: format!("{next}-{day}"),
					interval: 1,
					frequency: BillFrequency::Monthly,
					patterns: Vec::new(),
					weekend: None,
					end: BillRepeatEnd::Never,
				},
			},
			category_id: None,
			auto_post: false,
			extras: None,
			filed_as: None,
			icon: None,
			lines: None,
			parties: None,
		};
		perform(
			&session,
			Command::CreateBill {
				bill_id: None,
				bill,
			},
		);
	}
	let forecast =
		block_on(session.forecast(TODAY.to_owned(), Vec::new(), CancelToken::new())).unwrap();
	for flow in &forecast.known_flows {
		let is_rent = flow.name == "Landlord";
		let kind = if is_rent {
			ForecastFlowKind::Expense
		} else {
			ForecastFlowKind::Income
		};
		assert_eq!(flow.kind, kind, "{}", flow.name);
	}
	assert_eq!(forecast.net_worth_today, 1_154_500);
	let year = &forecast.baseline.horizons[3];
	assert_eq!(year.months, 12);
	let to_come = 12 * 238_500 + 13 * 90_000 - 12 * 165_000;
	assert_eq!(to_come, 2_052_000);
	assert_eq!(year.net_worth, 1_154_500 + to_come);
	assert!(forecast.possible_double_counts.is_empty());
}

/// Payments typed to a mortgage company, some before its bill is set up and some
/// after, which link to it. Then the bill is set to pay the loan. How many rows
/// list the two, and what checking loses a month, before and after.
fn set_to_pay_its_loan(
	lender: Option<&str>,
	is_recorded: bool,
	typed: std::ops::RangeInclusive<u32>,
	linked: std::ops::Range<u32>,
) -> [(usize, i64); 2] {
	use veritas_ffi::{
		BillAmount, BillDate, BillDraft, BillFrequency, BillRepeat, BillRepeatEnd, CategoryKind,
		LoanPaymentDraft, LoanTerms, NewAccountKind,
	};
	let (_scratch, session) = fresh("lender-to-loan", "USD");
	let checking = new_account(
		&session,
		"Checking",
		NewAccountKind::Checking,
		9_000_000,
		None,
	);
	let terms = LoanTerms {
		rate_e8: Some(6_000_000),
		payment: Some(150_000),
		payment_day: Some(15),
		lender: lender.map(str::to_owned),
	};
	let loan = new_account(
		&session,
		"Home loan",
		NewAccountKind::Loan,
		12_000_000,
		Some(terms),
	);
	let veritas_ffi::KindTarget::One {
		category_id: principal,
	} = session.kind_target(CategoryKind::DebtPrincipal).unwrap()
	else {
		panic!("the starter set has one principal category");
	};
	let month = session.budget_month(NOVEMBER, TODAY.to_owned()).unwrap();
	let envelopes: Vec<_> = month
		.groups
		.iter()
		.flat_map(|group| &group.envelopes)
		.collect();
	let id = |name: &str| {
		envelopes
			.iter()
			.find(|one| one.name == name)
			.unwrap()
			.id
			.clone()
	};
	let (interest, housing) = (id("Miscellaneous"), id("Home Maintenance"));
	let paid = LoanPaymentDraft {
		id: None,
		from_account_id: checking.clone(),
		loan_account_id: loan.clone(),
		date: "2026-05-15".to_owned(),
		total: 150_000,
		interest: 60_000,
		escrow: 0,
		fees: 0,
		principal_category_id: principal.clone(),
		interest_category_id: Some(interest),
		escrow_category_id: None,
		fees_category_id: None,
		notes: None,
		cleared: true,
		fund_principal: false,
		sides: Vec::new(),
	};
	if is_recorded {
		perform(&session, Command::RecordLoanPayment { payment: paid });
	}
	let pay = |month: u32| {
		let mut typed = entry(
			&checking,
			&format!("2026-{month:02}-15"),
			-150_000,
			&housing,
			"",
		);
		if let Command::AddTransaction { transaction } = &mut typed {
			transaction.payee_name = Some("HB Mortgage".to_owned());
		}
		perform(&session, typed);
	};
	typed.for_each(pay);
	let payees = session.payees().unwrap();
	let company = payees
		.iter()
		.find(|one| one.name.to_lowercase() == "hb mortgage")
		.unwrap();
	let the_loan = payees
		.iter()
		.find(|one| one.transfer_account_id.as_ref() == Some(&loan))
		.unwrap();
	let first = linked.clone().next().unwrap_or(12);
	let bill = |payee: &str, category: &str| BillDraft {
		name: Some("House payment".to_owned()),
		payee_id: Some(payee.to_owned()),
		account_id: Some(checking.clone()),
		amount: BillAmount::Exact { amount: -150_000 },
		date: BillDate::Repeat {
			repeat: BillRepeat {
				start: format!("2026-{first:02}-15"),
				interval: 1,
				frequency: BillFrequency::Monthly,
				patterns: Vec::new(),
				weekend: None,
				end: BillRepeatEnd::Never,
			},
		},
		category_id: Some(category.to_owned()),
		auto_post: false,
		extras: None,
		filed_as: None,
		icon: None,
		lines: None,
		parties: None,
	};
	let read = || {
		let forecast =
			block_on(session.forecast(TODAY.to_owned(), Vec::new(), CancelToken::new())).unwrap();
		let at = |horizon: usize| {
			let accounts = &forecast.baseline.horizons[horizon].accounts;
			accounts
				.iter()
				.find(|one| one.account_id == checking)
				.unwrap()
				.balance
		};
		let a_month = (at(0) - at(1)) / 3;
		(forecast.loans_counted_twice.len(), a_month)
	};
	let bill_id = "house".to_owned();
	let to_the_lender = bill(&company.id, &housing);
	perform(
		&session,
		Command::CreateBill {
			bill_id: Some(bill_id.clone()),
			bill: to_the_lender,
		},
	);
	linked.for_each(pay);
	let before = read();
	perform(
		&session,
		Command::EditBill {
			bill_id,
			bill: bill(&the_loan.id, &principal),
		},
	);
	[before, read()]
}

#[test]
fn a_bill_set_to_pay_its_loan_keeps_the_payments_typed_to_the_lender() {
	let done = set_to_pay_its_loan(Some("hb mortgage"), true, 6..=10, 12..12);
	assert_eq!(done, [(1, 300_000), (0, 150_000)]);
}

#[test]
fn a_bill_set_to_pay_its_loan_keeps_the_payments_to_who_it_paid_before() {
	let [_, after] = set_to_pay_its_loan(None, false, 5..=8, 9..11);
	assert_eq!(after, (0, 150_000));
}

/// A forecast is read from the budget and none of it is written back.
#[test]
fn a_forecast_writes_nothing_to_the_budget() {
	let scratch = Scratch::new("forecast-reads");
	let session = import(&scratch);
	let read = || {
		let exported = block_on(session.export_json(CancelToken::new())).unwrap();
		let file = String::from_utf8(exported.bytes).unwrap();
		let state = session.state().unwrap();
		(file, state.can_undo, state.undo_name)
	};
	let before = read();
	block_on(session.forecast(TODAY.to_owned(), Vec::new(), CancelToken::new())).unwrap();
	assert_eq!(read(), before);
}

/// The Budget screen keeps Actual's figures and the reports don't, on purpose:
/// a starting balance is budget income but not report income, and principal is
/// activity in its envelope but not spending.
#[test]
fn the_budget_screen_and_the_reports_differ_only_where_they_mean_to() {
	let (_scratch, session) = fresh("two-screens", "USD");
	let checking = new_account(
		&session,
		"Checking",
		veritas_ffi::NewAccountKind::Checking,
		500_000,
		None,
	);
	let loan = new_account(
		&session,
		"Car loan",
		veritas_ffi::NewAccountKind::AutoLoan,
		1_000_000,
		None,
	);
	let shown = || session.budget_month(NOVEMBER, TODAY.to_owned()).unwrap();
	let principal = veritas_ffi::CategoryKind::DebtPrincipal;
	let mut rows = shown().groups.into_iter().flat_map(|group| group.envelopes);
	let envelope = rows.find(|row| row.kind == principal).unwrap().id;
	let to_loan = session
		.payees()
		.unwrap()
		.into_iter()
		.find(|payee| payee.transfer_account_id.as_deref() == Some(loan.as_str()))
		.unwrap()
		.id;
	perform(
		&session,
		Command::AddTransaction {
			transaction: TransactionDraft {
				id: None,
				account_id: checking,
				date: "2026-11-10".to_owned(),
				amount: -40_000,
				payee_id: Some(to_loan),
				payee_name: None,
				category_id: Some(envelope.clone()),
				notes: None,
				cleared: true,
				splits: Vec::new(),
			},
		},
	);

	let budget = shown();
	let report = block_on(session.net_profit(NOVEMBER, NOVEMBER, CancelToken::new())).unwrap();
	let mut envelopes = budget.groups.iter().flat_map(|group| &group.envelopes);
	let activity = envelopes.find(|row| row.id == envelope).unwrap().spent;
	assert_eq!((budget.income, activity), (500_000, -40_000));
	let total = &report.total;
	assert_eq!(
		(
			total.income.total,
			total.expenses.total,
			total.debt_paydown.total
		),
		(0, 0, 40_000)
	);
}
