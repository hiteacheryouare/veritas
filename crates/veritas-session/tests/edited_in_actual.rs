#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! A budget exported to Actual, edited or only opened there by Actual's own
//! code, and imported again (docs/finance/import-export.md EXP-6,
//! docs/export-audit.md 9).

mod support;

use std::path::{Path, PathBuf};
use std::process::Command;

use serde_json::{Value, json};
use support::TempDir;
use veritas_domain::AccountRate;
use veritas_domain::*;
use veritas_providers::{
	ExportOptions, ExportProvider, ExportScope, ImportInput, ImportOptions, ImportProvider,
	JsonExport, JsonImport, PlanContent,
};
use veritas_session::interest;
use veritas_session::{ActualEdit, ActualExportChoices, CancelToken, Session, SessionOptions};
use veritas_store::WorkingCopy;

type NativeSession = Session<WorkingCopy>;

const NO_META: CategoryMeta = CategoryMeta {
	kind: None,
	tax_bucket: None,
	archived_on: None,
};

fn repo_root() -> PathBuf {
	Path::new(env!("CARGO_MANIFEST_DIR")).join("../..")
}

/// CI sets VERITAS_REQUIRE_ORACLE, so there a missing oracle is a failure.
fn oracle(args: &[&str]) -> Option<Vec<u8>> {
	let dir = repo_root().join("tools/actual-oracle");
	if !dir.join("node_modules").exists() {
		assert!(std::env::var_os("VERITAS_REQUIRE_ORACLE").is_none());
		eprintln!("skipping the Actual side: run `cargo xtask oracle setup`");
		return None;
	}
	let output = Command::new("node")
		.current_dir(dir)
		.arg("src/main.ts")
		.args(args)
		.output()
		.unwrap();
	assert!(
		output.status.success(),
		"{}",
		String::from_utf8_lossy(&output.stderr)
	);
	Some(output.stdout)
}

/// Actual imports `zip`, makes the edits and exports it.
fn in_actual(root: &TempDir, zip: &Path, edits: Value) -> Option<PathBuf> {
	let ops = root.path().join("ops.json");
	std::fs::write(&ops, json!({"version": 1, "ops": edits}).to_string()).unwrap();
	let out = zip.with_extension("edited.zip");
	oracle(&[
		"apply",
		zip.to_str().unwrap(),
		ops.to_str().unwrap(),
		"--out",
		out.to_str().unwrap(),
	])?;
	Some(out)
}

fn imported(root: &TempDir, zip: &Path, folder: &str) -> NativeSession {
	NativeSession::import_actual_zip(zip, &root.path().join(folder), SessionOptions::default())
		.unwrap()
}

fn household(root: &TempDir) -> NativeSession {
	let zip = repo_root().join("fixtures/synthetic/all-features.zip");
	imported(root, &zip, "household")
}

fn exported(root: &TempDir, session: &mut NativeSession, name: &str) -> PathBuf {
	let to = root.path().join(name);
	let choices = ActualExportChoices {
		note_lines: true,
		..Default::default()
	};
	let findings = session
		.export_actual_zip_until(&to, &choices, &CancelToken::default())
		.unwrap();
	assert!(findings.is_clean(), "{findings:?}");
	to
}

fn put(session: &mut NativeSession, rows: Vec<Row>) {
	session
		.perform(&move |_: &BudgetData| Ok(rows.clone()))
		.unwrap();
}

fn envelope(data: &BudgetData, name: &str) -> Category {
	let mut found = data
		.categories
		.values()
		.filter(|row| !row.tombstone && row.name == name);
	let row = found.next().unwrap().clone();
	assert!(found.next().is_none(), "two envelopes named {name}");
	row
}

fn bill(data: &BudgetData, name: &str) -> Schedule {
	data.schedules
		.values()
		.find(|row| !row.tombstone && row.name.as_deref() == Some(name))
		.unwrap()
		.clone()
}

fn goal(id: &str, category: &Category, target: i64) -> Goal {
	Goal {
		id: GoalId::new(id),
		category: category.id.clone(),
		target: Money::from_minor(target),
		target_date: None,
		icon: None,
		color: None,
		status: GoalStatus::Active,
		reached_month: None,
		closed_month: None,
		released_to: None,
		released: None,
		activity_seen_through: None,
		activity_seen_total: None,
		close_month_dismissed_available: None,
	}
}

fn note(category: &Category, text: &str) -> Row {
	Row::Note(Note {
		id: category.id.to_string(),
		text: Some(text.to_owned()),
	})
}

fn meta(category: &Category, meta: CategoryMeta) -> Row {
	Row::CategoryMeta(CategoryMetaRow {
		category: category.id.clone(),
		meta,
	})
}

fn tax_tag(tag: &str, bucket: &str) -> Row {
	Row::TaxTag(TaxTag {
		tag: tag.to_owned(),
		bucket: Some(bucket.to_owned()),
	})
}

fn day(year: i32, month: u32, day: u32) -> CivilDate {
	CivilDate::new(year, month, day).unwrap()
}

fn month(text: &str) -> YearMonth {
	YearMonth::parse(text).unwrap()
}

fn hidden(category: Category) -> Category {
	Category {
		hidden: true,
		..category
	}
}

/// Every kind of note line, a schedule Actual shows without a name, and rows
/// of both kinds that get neither.
fn set_up(session: &mut NativeSession) {
	let data = session.data().unwrap().clone();
	let vacation = envelope(&data, "Vacation");
	let fund = envelope(&data, "Emergency Fund");
	let groceries = envelope(&data, "Groceries");
	let loan = data
		.accounts
		.values()
		.find(|row| row.name == "Car Loan")
		.unwrap()
		.id
		.clone();
	let gym = bill(&data, "Gym");
	put(
		session,
		vec![
			Row::Goal(Goal {
				target_date: Some(day(2028, 6, 1)),
				..goal("trip", &vacation, 500_000)
			}),
			meta(
				&fund,
				CategoryMeta {
					kind: Some(CategoryKind::Savings),
					tax_bucket: Some("hsa".to_owned()),
					archived_on: None,
				},
			),
			meta(
				&groceries,
				CategoryMeta {
					tax_bucket: Some("medical".to_owned()),
					..NO_META
				},
			),
			Row::AccountRate(AccountRate::first(loan.clone(), 6_250_000).into()),
			Row::AccountMeta(AccountMetaRow {
				account: loan,
				meta: AccountMeta {
					kind: Some(AccountKind::Liability),
					loan_payment: Some(Money::from_minor(41_000)),
					loan_payment_day: Some(5),
					lender: Some("Harbor Bank".to_owned()),
					..Default::default()
				},
			}),
			Row::Schedule(Schedule {
				name: None,
				..gym.clone()
			}),
			Row::ScheduleMeta(ScheduleMetaRow {
				schedule: gym.id,
				meta: ScheduleMeta {
					display_name: Some("Climbing gym".to_owned()),
					..Default::default()
				},
			}),
		],
	);
}

fn notes_in(root: &TempDir, zip: &Path) -> Vec<(String, Option<String>)> {
	let dir = root.path().join("unzipped");
	std::fs::create_dir_all(&dir).unwrap();
	let status = Command::new("unzip")
		.args(["-qo", zip.to_str().unwrap(), "db.sqlite", "-d"])
		.arg(&dir)
		.status()
		.unwrap();
	assert!(status.success());
	let conn = rusqlite::Connection::open(dir.join("db.sqlite")).unwrap();
	let mut statement = conn
		.prepare("SELECT id, note FROM notes ORDER BY id")
		.unwrap();
	statement
		.query_map([], |row| Ok((row.get(0)?, row.get(1)?)))
		.unwrap()
		.collect::<Result<_, _>>()
		.unwrap()
}

fn note_in(notes: &[(String, Option<String>)], id: &str) -> Option<String> {
	notes
		.iter()
		.find(|(note, _)| note == id)
		.and_then(|(_, text)| text.clone())
}

#[test]
fn a_file_only_opened_in_actual_comes_back_as_it_left() {
	let root = TempDir::new("actual-untouched");
	let mut session = household(&root);
	set_up(&mut session);
	let before = session.data().unwrap().clone();
	let zip = exported(&root, &mut session, "first.zip");
	assert_eq!(
		*session.data().unwrap(),
		before,
		"the export changed the budget"
	);

	let notes = notes_in(&root, &zip);
	let vacation = envelope(&before, "Vacation").id.to_string();
	let fund = envelope(&before, "Emergency Fund").id.to_string();
	let loan = before
		.accounts
		.values()
		.find(|row| row.name == "Car Loan")
		.unwrap();
	assert_eq!(
		note_in(&notes, &vacation).as_deref(),
		Some("#template 200 up to 1500\n\nVeritas: goal of 5000.00 by June 2028")
	);
	assert_eq!(
		note_in(&notes, &fund).as_deref(),
		Some("Veritas: savings; tax bucket HSA contributions")
	);
	assert_eq!(
		note_in(&notes, &format!("account-{}", loan.id)).as_deref(),
		Some("Veritas: loan, rate 6.25%, lender Harbor Bank, payment 410.00, payment day 5")
	);

	let Some(opened) = in_actual(&root, &zip, json!([])) else {
		return;
	};
	for (file, folder) in [(&zip, "straight-back"), (&opened, "through-actual")] {
		let mut back = imported(&root, file, folder);
		assert_eq!(back.actual_edits(), [], "{folder}");
		assert_eq!(back.data().unwrap().notes, before.notes, "{folder}");
		assert_eq!(back.data().unwrap().schedules, before.schedules, "{folder}");
		assert_eq!(*back.data().unwrap(), before, "{folder}");
		let again = exported(&root, &mut back, &format!("{folder}.zip"));
		assert_eq!(notes_in(&root, &again), notes, "{folder}, exported twice");
	}
}

#[test]
fn what_actual_changed_is_applied_and_named() {
	let root = TempDir::new("actual-edited");
	let mut session = household(&root);
	let data = session.data().unwrap().clone();
	let vacation = envelope(&data, "Vacation");
	let fund = envelope(&data, "Emergency Fund");
	let gifts = envelope(&data, "Gifts");
	let hobby = envelope(&data, "Old Hobby");
	let household_things = hidden(envelope(&data, "Household"));
	let fun = envelope(&data, "Fun Money");
	let dining = envelope(&data, "Dining Out");
	let internet = envelope(&data, "Internet");
	let (gym, insurance, concert) = (
		bill(&data, "Gym"),
		bill(&data, "Car Insurance"),
		bill(&data, "Concert Tickets"),
	);
	let closed = |id: &str, category: &Category| Goal {
		status: GoalStatus::Closed,
		closed_month: Some(month("2026-10")),
		..goal(id, category, 90_000_000)
	};
	put(
		&mut session,
		vec![
			Row::Goal(goal("trip", &vacation, 9_000_000)),
			note(&vacation, "Pool first\n#goal 90000"),
			Row::Goal(goal("removed", &fund, 7_000_000)),
			note(&fund, "#goal 70000"),
			Row::Goal(closed("reopened", &gifts)),
			Row::Goal(closed("saved", &hobby)),
			meta(
				&hobby,
				CategoryMeta {
					kind: Some(CategoryKind::Savings),
					..NO_META
				},
			),
			Row::Category(household_things.clone()),
			meta(
				&household_things,
				CategoryMeta {
					archived_on: Some(day(2026, 10, 9)),
					..NO_META
				},
			),
			Row::Goal(goal("unreadable", &fun, 30_000)),
			note(&fun, "#goal 300"),
			Row::Goal(goal("several", &dining, 40_000)),
			note(&dining, "#goal 400"),
			Row::Goal(goal("zero", &internet, 50_000)),
			note(&internet, "#goal 500"),
			tax_tag("vacation", "charitable"),
			tax_tag("reimbursable", "medical"),
			Row::Tag(Tag {
				id: TagId::new("tag-clinic"),
				name: "clinic".to_owned(),
				color: None,
				description: None,
				hidden: false,
				tombstone: false,
			}),
			Row::Schedule(Schedule {
				name: None,
				..gym.clone()
			}),
			Row::ScheduleMeta(ScheduleMetaRow {
				schedule: gym.id.clone(),
				meta: ScheduleMeta {
					display_name: Some("Climbing gym".to_owned()),
					..Default::default()
				},
			}),
			Row::Schedule(Schedule {
				completed: true,
				..insurance.clone()
			}),
			Row::ScheduleMeta(ScheduleMetaRow {
				schedule: insurance.id.clone(),
				meta: ScheduleMeta {
					paused: true,
					..Default::default()
				},
			}),
			Row::Schedule(Schedule {
				completed: true,
				..concert.clone()
			}),
			Row::ScheduleMeta(ScheduleMetaRow {
				schedule: concert.id.clone(),
				meta: ScheduleMeta {
					paused: true,
					..Default::default()
				},
			}),
		],
	);
	let zip = exported(&root, &mut session, "out.zip");
	let tag = |name: &str| {
		data.tags
			.values()
			.find(|row| row.name == name)
			.unwrap()
			.id
			.to_string()
	};
	let show = |category: &Category| json!({"op": "updateCategory", "id": category.id.as_str(), "fields": {"hidden": false}});
	let write = |category: &Category, text: &str| json!({"op": "setNote", "id": category.id.as_str(), "note": text});
	let Some(edited) = in_actual(
		&root,
		&zip,
		json!([
			write(&vacation, "Pool first\n#goal 95000"),
			write(&fund, "Still saving"),
			show(&gifts),
			show(&hobby),
			show(&household_things),
			write(&fun, "#goal lots"),
			write(&dining, "#goal 400\n#goal 450"),
			write(&internet, "#goal 0"),
			{"op": "updateTag", "id": tag("vacation"), "fields": {"tag": "trips"}},
			{"op": "updateTag", "id": tag("reimbursable"), "fields": {"tag": "work"}},
			{"op": "updateSchedule", "id": gym.id.as_str(), "fields": {"name": "Bouldering"}},
			{"op": "updateSchedule", "id": insurance.id.as_str(), "fields": {"completed": false}},
		]),
	) else {
		return;
	};
	let back = imported(&root, &edited, "back");
	let cents = Money::from_minor;
	let text = str::to_owned;
	let expected = [
		ActualEdit::TargetChanged {
			goal: text("Vacation"),
			from: cents(9_000_000),
			to: cents(9_500_000),
		},
		ActualEdit::GoalReopened {
			goal: text("Gifts"),
		},
		ActualEdit::GoalStaysClosed {
			goal: text("Old Hobby"),
			kind: CategoryKind::Savings,
		},
		ActualEdit::GoalLineUnreadable {
			goal: text("Fun Money"),
			target: cents(30_000),
		},
		ActualEdit::SeveralGoalLines {
			goal: text("Dining Out"),
			target: cents(40_000),
		},
		ActualEdit::GoalLineNotPositive {
			goal: text("Internet"),
			target: cents(50_000),
		},
		ActualEdit::EnvelopeUnarchived {
			envelope: text("Household"),
		},
		ActualEdit::BillRenamed {
			from: text("Climbing gym"),
			to: text("Bouldering"),
		},
		ActualEdit::BillRestarted {
			bill: Some(text("Car Insurance")),
			filing: Filing::Bill,
			account: Some(text("Checking")),
		},
		ActualEdit::TagRenamed {
			from: text("reimbursable"),
			to: text("work"),
			bucket: text("medical"),
		},
		ActualEdit::TagRenamed {
			from: text("vacation"),
			to: text("trips"),
			bucket: text("charitable"),
		},
	];
	for edit in &expected {
		assert!(
			back.actual_edits().contains(edit),
			"{edit:?} isn't in {:#?}",
			back.actual_edits()
		);
	}
	assert_eq!(
		back.actual_edits().len(),
		expected.len(),
		"{:#?}",
		back.actual_edits()
	);

	let now = back.data().unwrap();
	let goal = |id: &str| now.goals[&GoalId::new(id)].clone();
	assert_eq!(goal("trip").target, cents(9_500_000));
	assert_eq!(goal("removed").target, cents(7_000_000));
	assert_eq!(goal("reopened").status, GoalStatus::Active);
	assert_eq!(goal("saved").status, GoalStatus::Closed);
	for (id, target) in [
		("unreadable", 30_000),
		("several", 40_000),
		("zero", 50_000),
	] {
		assert_eq!(goal(id).target, cents(target), "{id}");
	}
	assert_eq!(now.category_meta[&household_things.id].archived_on, None);
	assert_eq!(now.schedules[&gym.id].name.as_deref(), Some("Bouldering"));
	assert_eq!(
		now.schedule_meta[&gym.id].display_name.as_deref(),
		Some("Bouldering")
	);
	assert!(!now.schedule_meta[&insurance.id].paused);
	assert!(now.schedule_meta[&concert.id].paused);
	assert_eq!(
		now.tax_tags,
		[("trips", "charitable"), ("work", "medical")]
			.map(|(tag, bucket)| (text(tag), text(bucket)))
			.into()
	);
}

#[test]
fn a_veritas_line_changed_in_actual_is_left_to_the_person() {
	let root = TempDir::new("actual-note-lines");
	let mut session = household(&root);
	set_up(&mut session);
	let data = session.data().unwrap().clone();
	let vacation = envelope(&data, "Vacation");
	let fund = envelope(&data, "Emergency Fund");
	let groceries = envelope(&data, "Groceries");
	let zip = exported(&root, &mut session, "out.zip");
	let edited_line = "#template 200 up to 1500\n\nVeritas: goal of 5000.00, maybe";
	let Some(edited) = in_actual(
		&root,
		&zip,
		json!([
			{"op": "setNote", "id": vacation.id.as_str(), "note": edited_line},
			{"op": "setNote", "id": fund.id.as_str(), "note": ""},
			{"op": "setNote", "id": groceries.id.as_str(),
				"note": "Includes household basics.\n#template 140\n\nVeritas: tax bucket Medical\nMore below"},
		]),
	) else {
		return;
	};
	let mut back = imported(&root, &edited, "back");
	let text = |session: &NativeSession, category: &Category| {
		session.data().unwrap().notes[category.id.as_str()].clone()
	};
	assert_eq!(text(&back, &vacation).as_deref(), Some(edited_line));
	assert_eq!(text(&back, &fund).unwrap_or_default(), "");
	assert_eq!(
		back.declined_note_lines().unwrap(),
		[&vacation, &fund].map(|row| row.id.to_string()).into()
	);
	assert_eq!(
		text(&back, &groceries).as_deref(),
		Some("Includes household basics.\n#template 140\nMore below")
	);

	for trip in ["second", "third"] {
		let zip = exported(&root, &mut back, &format!("{trip}.zip"));
		let notes = notes_in(&root, &zip);
		assert_eq!(
			note_in(&notes, vacation.id.as_str()).as_deref(),
			Some(edited_line),
			"{trip}"
		);
		assert_eq!(
			note_in(&notes, fund.id.as_str()).unwrap_or_default(),
			"",
			"{trip}"
		);
		back = imported(&root, &zip, trip);
	}
}

/// The bill's name is ours to take back only while nothing in Actual uses it.
#[test]
fn a_bill_name_a_template_uses_stays_and_a_line_ending_isnt_an_edit() {
	let root = TempDir::new("actual-named-by-template");
	let mut session = household(&root);
	set_up(&mut session);
	let data = session.data().unwrap().clone();
	let gym = data
		.schedule_meta
		.iter()
		.find(|(_, meta)| meta.display_name.as_deref() == Some("Climbing gym"))
		.unwrap()
		.0
		.clone();
	let (vacation, groceries) = (envelope(&data, "Vacation"), envelope(&data, "Groceries"));
	let zip = exported(&root, &mut session, "out.zip");
	let line = note_in(&notes_in(&root, &zip), vacation.id.as_str())
		.unwrap()
		.lines()
		.find(|line| line.starts_with("Veritas:"))
		.unwrap()
		.to_owned();
	let Some(edited) = in_actual(
		&root,
		&zip,
		json!([
			{"op": "setNote", "id": vacation.id.as_str(), "note": format!("Beach\r\n\r\n{line}\r")},
			{"op": "setNote", "id": groceries.id.as_str(), "note": "#template schedule Climbing gym"},
		]),
	) else {
		return;
	};
	let mut back = imported(&root, &edited, "back");
	for trip in ["second", "third"] {
		let data = back.data().unwrap();
		assert_eq!(
			data.schedules[&gym].name.as_deref(),
			Some("Climbing gym"),
			"{trip}"
		);
		assert_eq!(
			data.notes[vacation.id.as_str()].as_deref(),
			Some("Beach"),
			"{trip}"
		);
		assert!(
			!back
				.declined_note_lines()
				.unwrap()
				.contains(vacation.id.as_str())
		);
		let zip = exported(&root, &mut back, &format!("{trip}.zip"));
		back = imported(&root, &zip, trip);
	}
}

fn computed(zip: &Path) -> Option<Value> {
	let dump: Value = serde_json::from_slice(&oracle(&["dump", zip.to_str().unwrap()])?).unwrap();
	Some(dump["computed"].clone())
}

/// EXA-1: what an export adds for a person to read never moves a figure in
/// Actual, before or after it runs its own templates.
#[test]
fn what_an_export_adds_moves_no_figure_in_actual() {
	let root = TempDir::new("actual-figures");
	let mut session = household(&root);
	set_up(&mut session);
	let with = exported(&root, &mut session, "with.zip");
	drop(session);
	let copy = WorkingCopy::open(&root.path().join("household/db.sqlite")).unwrap();
	let without = root.path().join("without.zip");
	assert!(matches!(
		veritas_actual::export_document_to_actual_zip(&copy, &without).unwrap(),
		veritas_actual::DocumentExport::Exported(_)
	));
	assert_ne!(notes_in(&root, &with), notes_in(&root, &without));

	let templates = json!([
		{"op": "applyTemplates", "month": "2026-11"},
		{"op": "applyTemplates", "month": "2026-12"},
		{"op": "storeNoteCleanups"},
	]);
	let (Some(with_figures), Some(without_figures)) = (computed(&with), computed(&without)) else {
		return;
	};
	assert!(
		with_figures["months"]
			.as_object()
			.is_some_and(|months| !months.is_empty())
	);
	assert_eq!(with_figures, without_figures);
	let with = in_actual(&root, &with, templates.clone()).unwrap();
	let without = in_actual(&root, &without, templates).unwrap();
	let applied = computed(&with).unwrap();
	assert_ne!(applied, with_figures, "no template did anything");
	assert_eq!(applied, computed(&without).unwrap());
}

/// Three months of interest added to the car loan, two of them still our own
/// figure, and a rate history. INT-13.
fn with_loan_interest(session: &mut NativeSession) -> AccountId {
	let data = session.data().unwrap().clone();
	let loan = data
		.accounts
		.values()
		.find(|row| row.name == "Car Loan")
		.unwrap()
		.id
		.clone();
	let blank = data
		.transactions
		.values()
		.find(|row| row.account == loan && !row.tombstone)
		.unwrap()
		.clone();
	let mut rows = vec![
		Row::AccountRate(AccountRate::first(loan.clone(), 6_250_000).into()),
		Row::AccountRate(
			AccountRate {
				from: Some(day(2026, 11, 1)),
				..AccountRate::first(loan.clone(), 7_000_000)
			}
			.into(),
		),
		Row::AccountInterest(
			AccountInterest {
				account: loan.clone(),
				active: true,
				kind: InterestKind::Loan {
					method: LoanMethod::Daily365,
					added: AddedInterest::Simple,
				},
				interest_day: 31,
				accrue_from: day(2026, 9, 1),
				periods_from: day(2026, 9, 1),
				unpaid_at_start: None,
				unpaid_asked_on: None,
				rate_check_months: Some(12),
				rate_confirmed_on: None,
				remind_on: None,
				known_balance: None,
				earlier_balance: None,
				last_paid: None,
				first_due: None,
				included_through: None,
				set_up_paid: None,
				left_unpaid: None,
			}
			.into(),
		),
		Row::InterestSpan(
			InterestSpan {
				account: loan.clone(),
				from: day(2026, 9, 1),
				until: None,
				capitalizes_on: None,
				reason: SpanReason::NotPaying,
				asked_paying: false,
			}
			.into(),
		),
	];
	for (month, last, amount, notes) in [
		(9, 30, 8_100, None),
		(10, 31, 8_370, Some("Statement 4")),
		(11, 30, 8_655, Some("")),
	] {
		let id = TransactionId::new(format!("added-{month}"));
		rows.push(Row::Transaction(Transaction {
			id: id.clone(),
			date: day(2026, month, last),
			amount: Money::from_minor(-amount),
			payee: None,
			category: None,
			notes: notes.map(str::to_owned),
			cleared: false,
			reconciled: false,
			split: SplitRole::None,
			transfer: None,
			schedule: None,
			starting_balance: false,
			imported_payee: None,
			..blank.clone()
		}));
		rows.push(Row::InterestPeriod(
			InterestPeriod {
				account: loan.clone(),
				start: day(2026, month, 1),
				end: day(2026, month, last),
				status: PeriodStatus::Booked,
				transaction: Some(id),
				computed: (month != 10).then_some(Money::from_minor(-amount)),
				holds: None,
				took_unpaid: None,
			}
			.into(),
		));
	}
	put(session, rows);
	loan
}

fn database(root: &TempDir, zip: &Path) -> rusqlite::Connection {
	notes_in(root, zip);
	rusqlite::Connection::open(root.path().join("unzipped/db.sqlite")).unwrap()
}

fn added_notes(root: &TempDir, zip: &Path) -> Vec<Option<String>> {
	["added-9", "added-10", "added-11"]
		.map(|id| {
			database(root, zip)
				.query_row(
					"SELECT notes FROM transactions WHERE id = ?1",
					[id],
					|row| row.get(0),
				)
				.unwrap()
		})
		.to_vec()
}

fn counted(data: &BudgetData) -> i64 {
	veritas_reports::classify(data)
		.rows()
		.iter()
		.filter(|row| row.decision == veritas_reports::Decision::AddedInterest)
		.map(|row| row.amount.minor())
		.sum()
}

#[test]
fn interest_goes_to_actual_and_comes_back() {
	let root = TempDir::new("actual-interest");
	let mut session = household(&root);
	let loan = with_loan_interest(&mut session);
	let before = session.data().unwrap().clone();
	assert_eq!(counted(&before), -25_125);
	let zip = exported(&root, &mut session, "out.zip");
	assert_eq!(*session.data().unwrap(), before);
	assert_eq!(
		added_notes(&root, &zip),
		[
			Some("Veritas loan interest".to_owned()),
			Some("Statement 4 Veritas loan interest".to_owned()),
			Some(" Veritas loan interest".to_owned()),
		]
	);
	assert_eq!(
		*imported(&root, &zip, "straight-back").data().unwrap(),
		before
	);
	let Some(opened) = in_actual(&root, &zip, json!([])) else {
		return;
	};
	let mut back = imported(&root, &opened, "through-actual");
	assert_eq!(*back.data().unwrap(), before);
	let again = exported(&root, &mut back, "again.zip");
	assert_eq!(added_notes(&root, &again), added_notes(&root, &zip));

	let edited = in_actual(
		&root,
		&zip,
		json!([
			{"op": "deleteTransaction", "id": "added-9"},
			{"op": "updateTransaction", "id": "added-11", "fields": {"amount": -9_000}},
		]),
	)
	.unwrap();
	let mut back = imported(&root, &edited, "edited");
	assert_eq!(back.actual_edits(), []);
	let now = back.data().unwrap().clone();
	let period = |end| &now.interest_periods[&(loan.clone(), end)];
	assert_eq!(period(day(2026, 9, 30)).status, PeriodStatus::Rejected);
	assert_eq!(period(day(2026, 9, 30)).transaction, None);
	assert_eq!(period(day(2026, 11, 30)).status, PeriodStatus::Booked);
	assert_eq!(
		now.transactions[&TransactionId::new("added-11")].amount,
		Money::from_minor(-9_000)
	);
	assert_eq!(now.estimated_interest().len(), 0);
	assert_eq!(counted(&now), -17_370);
	assert_eq!(interest::lost_loan_interest(&now).len(), 0);
	let again = exported(&root, &mut back, "after-the-edit.zip");
	assert_eq!(*imported(&root, &again, "last").data().unwrap(), now);

	let moved = in_actual(
		&root,
		&zip,
		json!([
			{"op": "updateTransaction", "id": "added-9", "fields": {"date": "2026-10-02"}},
		]),
	)
	.unwrap();
	let back = imported(&root, &moved, "moved");
	let now = back.data().unwrap();
	assert_eq!(
		now.transactions[&TransactionId::new("added-9")].date,
		day(2026, 10, 2)
	);
	let september = (loan.clone(), day(2026, 9, 30));
	let period = &now.interest_periods[&september];
	assert_eq!(period.status, PeriodStatus::Booked);
	assert_eq!(period.computed, None, "a date the person chose is theirs");
	assert_eq!(now.estimated_interest().len(), 1);

	let other = before
		.accounts
		.values()
		.find(|row| row.id != loan && row.off_budget && !row.closed && !row.tombstone)
		.unwrap();
	let elsewhere = in_actual(
		&root,
		&zip,
		json!([
			{"op": "updateTransaction", "id": "added-9", "fields": {"account": other.id.as_str()}},
		]),
	)
	.unwrap();
	let back = imported(&root, &elsewhere, "elsewhere");
	let now = back.data().unwrap();
	assert_eq!(
		now.transactions[&TransactionId::new("added-9")].account,
		other.id
	);
	let period = &now.interest_periods[&september];
	assert_eq!(period.status, PeriodStatus::Rejected);
	assert_eq!(counted(now), -17_025);
}

/// INT-13: unpaid interest the person typed travels with its entries. One
/// deleted in Actual is skipped, and one changed there is the person's own.
#[test]
fn typed_unpaid_interest_goes_to_actual_and_comes_back() {
	let root = TempDir::new("actual-unpaid");
	let mut session = household(&root);
	let loan = with_loan_interest(&mut session);
	let entry = session.data().unwrap().transactions[&TransactionId::new("added-9")].clone();
	let figure = |id: &str, month, computed: Option<i64>| UnpaidFigure {
		id: UnpaidFigureId::new(id),
		account: loan.clone(),
		never_paid: false,
		day: day(2026, month, 16),
		figure: Money::from_minor(9_000),
		status: PeriodStatus::Booked,
		computed: computed.map(Money::from_minor),
		transaction: (computed != Some(0)).then(|| TransactionId::new(id)),
	};
	let mut rows = vec![Row::UnpaidFigure(figure("typed-12", 12, Some(0)).into())];
	for (id, month, computed) in [
		("typed-9", 9, Some(-940)),
		("typed-10", 10, Some(-752)),
		("typed-11", 11, None),
	] {
		rows.push(Row::Transaction(Transaction {
			id: TransactionId::new(id),
			date: day(2026, month, 16),
			amount: Money::from_minor(computed.unwrap_or(-800)),
			notes: Some("From your statement".to_owned()),
			..entry.clone()
		}));
		rows.push(Row::UnpaidFigure(figure(id, month, computed).into()));
	}
	put(&mut session, rows);
	let before = session.data().unwrap().clone();
	assert_eq!(counted(&before), -25_125 - 940 - 752 - 800);
	assert_eq!(before.estimated_interest().len(), 4);

	let zip = exported(&root, &mut session, "out.zip");
	let note: String = database(&root, &zip)
		.query_row(
			"SELECT notes FROM transactions WHERE id = 'typed-9'",
			[],
			|row| row.get(0),
		)
		.unwrap();
	assert_eq!(note, "From your statement Veritas loan interest");
	assert_eq!(
		*imported(&root, &zip, "straight-back").data().unwrap(),
		before
	);
	let edits = json!([
		{"op": "deleteTransaction", "id": "typed-9"},
		{"op": "updateTransaction", "id": "typed-10", "fields": {"amount": -700}},
	]);
	let Some(edited) = in_actual(&root, &zip, edits) else {
		return;
	};
	let mut back = imported(&root, &edited, "edited");
	assert_eq!(back.actual_edits(), []);
	let now = back.data().unwrap().clone();
	let read = |id: &str| &now.unpaid_figures[&(loan.clone(), UnpaidFigureId::new(id))];
	assert_eq!(
		*read("typed-9"),
		UnpaidFigure {
			status: PeriodStatus::Rejected,
			transaction: None,
			..figure("typed-9", 9, None)
		}
	);
	assert_eq!(*read("typed-10"), figure("typed-10", 10, None));
	assert_eq!(*read("typed-11"), figure("typed-11", 11, None));
	assert_eq!(*read("typed-12"), figure("typed-12", 12, Some(0)));
	assert_eq!(counted(&now), -25_125 - 700 - 800);
	assert_eq!(interest::lost_loan_interest(&now).len(), 0);
	let again = exported(&root, &mut back, "after-the-edit.zip");
	assert_eq!(*imported(&root, &again, "last").data().unwrap(), now);
}

fn zipped_again(root: &TempDir, zip: &Path) {
	let status = Command::new("zip")
		.current_dir(root.path().join("unzipped"))
		.arg("-q")
		.arg(zip)
		.arg("db.sqlite")
		.status()
		.unwrap();
	assert!(status.success());
}

/// INT-11: the payment a loan was set up with travels, so a stretch deleted
/// after the trip still gives its start back.
#[test]
fn a_stretch_can_be_deleted_after_a_trip() {
	let root = TempDir::new("stretch-trip");
	let mut session = household(&root);
	let data = session.data().unwrap().clone();
	let mut accounts = data.accounts.values();
	let loan = accounts.find(|row| row.name == "Car Loan").unwrap();
	let loan = loan.id.clone();
	let today = day(2026, 12, 9);
	let mut wanted = interest::loan_form(&data, &loan, today).unwrap().details;
	let paid = wanted.last_payment.unwrap();
	let due = day_after(day_after(paid).unwrap()).unwrap();
	wanted.rate_e8 = Some(6_250_000);
	wanted.method = LoanMethod::Monthly;
	wanted.payment_day = u8::try_from(due.day()).ok();
	let saved = interest::save_loan(&data, &loan, &wanted, today).unwrap();
	put(&mut session, saved.rows);
	let set_up = session.data().unwrap().account_interest[&loan].clone();
	assert_eq!(set_up.last_paid, Some(paid));

	let stretch = interest::SpanEntry {
		from: paid,
		until: None,
		capitalizes_on: None,
		reason: SpanReason::NotPaying,
	};
	let set = |data: &BudgetData, old, new| {
		let change = interest::set_span(data, &loan, old, new, today);
		change.unwrap().rows
	};
	let rows = set(session.data().unwrap(), None, Some(stretch));
	put(&mut session, rows);
	let before = session.data().unwrap().clone();
	let moved = before.account_interest[&loan].clone();
	assert_eq!(moved.set_up_paid, Some(paid));
	assert!(moved.accrue_from < set_up.accrue_from);
	let deleted = |session: &mut NativeSession| {
		let rows = set(session.data().unwrap(), Some(paid), None);
		put(session, rows);
		session.data().unwrap().account_interest[&loan].clone()
	};

	let zip = exported(&root, &mut session, "out.zip");
	let mut back = imported(&root, &zip, "straight-back");
	assert_eq!(*back.data().unwrap(), before);
	assert_eq!(deleted(&mut back), set_up);
	if let Some(opened) = in_actual(&root, &zip, json!([])) {
		let mut back = imported(&root, &opened, "through-actual");
		assert_eq!(*back.data().unwrap(), before);
		assert_eq!(deleted(&mut back), set_up);
	}

	let conn = database(&root, &zip);
	conn.execute_batch(
		"ALTER TABLE veritas_account_interest DROP COLUMN set_up_paid_on; \
		 PRAGMA journal_mode = DELETE",
	)
	.unwrap();
	drop(conn);
	zipped_again(&root, &zip);
	let mut back = imported(&root, &zip, "without-it");
	let known = back.data().unwrap().account_interest[&loan].clone();
	let without = AccountInterest {
		set_up_paid: None,
		..moved
	};
	assert_eq!(known, without);
	assert_eq!(
		deleted(&mut back),
		without,
		"its start stays where the stretch left it"
	);

	let options = ExportOptions::default();
	let scope = ExportScope::default();
	let json = JsonExport.export(&before, &scope, &options).unwrap().bytes;
	assert_eq!(from_json(&json), before);
	let rows = set(&from_json(&json), Some(paid), None);
	put(&mut session, rows);
	assert_eq!(session.data().unwrap().account_interest[&loan], set_up);
	let key = r#""set_up_paid_on""#;
	let text = String::from_utf8(json).unwrap();
	assert!(text.contains(key));
	let lines = text.lines().filter(|line| !line.contains(key));
	let older = lines.collect::<Vec<_>>().join("\n");
	assert_eq!(from_json(older.as_bytes()).account_interest[&loan], without);
}

fn from_json(bytes: &[u8]) -> BudgetData {
	let input = ImportInput {
		bytes,
		file_name: "veritas-export.json",
	};
	let plan = JsonImport.parse(&input, &ImportOptions::default()).unwrap();
	match plan.content {
		PlanContent::Budget { data, .. } => *data,
		PlanContent::Transactions(_) => panic!("a budget was expected"),
	}
}

#[test]
fn interest_whose_records_were_lost_can_be_counted_again() {
	let root = TempDir::new("actual-interest-lost");
	let mut session = household(&root);
	let loan = with_loan_interest(&mut session);
	let zip = exported(&root, &mut session, "out.zip");
	let conn = database(&root, &zip);
	let tables: Vec<String> = conn
		.prepare("SELECT name FROM sqlite_master WHERE type = 'table' AND name LIKE 'veritas_%'")
		.unwrap()
		.query_map([], |row| row.get(0))
		.unwrap()
		.collect::<Result<_, _>>()
		.unwrap();
	for table in tables {
		conn.execute_batch(&format!("DROP TABLE {table}")).unwrap();
	}
	conn.execute_batch("PRAGMA journal_mode = DELETE").unwrap();
	drop(conn);
	zipped_again(&root, &zip);

	let mut back = imported(&root, &zip, "back");
	let data = back.data().unwrap().clone();
	assert!(data.account_rates.is_empty() && data.interest_periods.is_empty());
	assert_eq!(counted(&data), 0);
	let lost = interest::lost_loan_interest(&data);
	assert_eq!(
		lost.iter().map(|row| row.id.as_str()).collect::<Vec<_>>(),
		["added-9", "added-10", "added-11"]
	);

	let today = day(2026, 12, 9);
	put(
		&mut back,
		interest::count_lost_interest(&data, today).unwrap(),
	);
	let now = back.data().unwrap().clone();
	assert_eq!(counted(&now), -25_125);
	assert!(interest::lost_loan_interest(&now).is_empty());
	assert!(interest::count_lost_interest(&now, today).is_err());
	assert_eq!(now.tracked_interest(&loan), None);
	assert_eq!(now.estimated_interest().len(), 0);
	let covered = now.periods_of(&loan);
	assert_eq!(
		covered
			.map(|period| (period.start, period.end))
			.collect::<Vec<_>>(),
		[
			(day(2026, 9, 1), day(2026, 9, 30)),
			(day(2026, 10, 1), day(2026, 10, 31)),
			(day(2026, 11, 1), day(2026, 11, 30)),
		]
	);
	let notes = ["added-9", "added-10", "added-11"]
		.map(|id| now.transactions[&TransactionId::new(id)].notes.clone());
	assert_eq!(
		notes,
		[None, Some("Statement 4".to_owned()), Some(String::new())]
	);
	back.undo().unwrap();
	assert_eq!(*back.data().unwrap(), data);
}
