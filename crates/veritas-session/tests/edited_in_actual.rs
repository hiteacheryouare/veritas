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
