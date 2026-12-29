//! docs/finance/to-budget.md's worked examples: CE-1 to CE-12 for closing an
//! envelope and CV-1 to CV-16 for covering one from several places, then the
//! same rules over budgets nobody wrote by hand.
#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "each test fails by panicking"
)]

use proptest::prelude::*;
use veritas_domain::{
	BudgetType, CategoryKind, CategoryMeta, ConditionsOp, CoreError, Goal, GoalId, GoalStatus,
	Money, Row, Rule, RuleId, RuleStage, Schedule, ScheduleId, ScheduleMeta, YearMonth,
};
use veritas_engine::split::{SplitRow, split_evenly};
use veritas_engine::{BudgetEditor, Envelope, EnvelopeSheet};
use veritas_session::closing::{
	ClosePreview, DraftRow, LaterShortfall, archived_holding_money, close_envelope, close_preview,
	cover_from_several, cover_preview,
};
use veritas_session::goals::close_goal;
use veritas_session::writes::applied;

#[path = "../../veritas-engine/tests/common/mod.rs"]
mod common;

use common::{Budget, cat, cents, day, ym};

const TODAY: &str = "2026-12-20";
const NOV: &str = "2026-11";
const DEC: &str = "2026-12";
const JAN: &str = "2027-01";
const FEB: &str = "2027-02";

/// Every figure here is made up.
fn household() -> Budget {
	let mut budget = Budget::actual_seed();
	budget.account("checking", false);
	for id in ["hobbies", "groceries", "gifts", "dining", "household"] {
		budget.category(id, "usual", false);
	}
	budget
}

/// CE-1's Hobbies: 9000 carried in, 5000 budgeted, 2000 spent.
fn hobbies() -> Budget {
	let mut budget = household();
	budget.txn("pay", "checking", "2026-11-01", 100_000, Some("income"));
	budget.budget(NOV, "hobbies", 9_000);
	budget.budget(DEC, "hobbies", 5_000);
	budget.txn("strings", "checking", "2026-12-03", -2_000, Some("hobbies"));
	budget
}

/// CE-2's Hobbies: 2000 budgeted, 8500 spent, with 1000 left to budget and
/// 9000 in Dining.
fn short() -> Budget {
	let mut budget = household();
	budget.txn("pay", "checking", "2026-12-01", 12_000, Some("income"));
	budget.budget(DEC, "hobbies", 2_000);
	budget.budget(DEC, "dining", 9_000);
	budget.txn("amp", "checking", "2026-12-03", -8_500, Some("hobbies"));
	budget
}

fn to(place: &str) -> Envelope {
	match place {
		"To Budget" => Envelope::ToBudget,
		id => Envelope::Category(cat(id)),
	}
}

fn rows(rows: &[(&str, i64)]) -> Vec<SplitRow> {
	rows.iter()
		.map(|(place, amount)| SplitRow {
			place: to(place),
			amount: cents(*amount),
		})
		.collect()
}

fn drafts(rows: &[(&str, Option<i64>)]) -> Vec<DraftRow> {
	rows.iter()
		.map(|(place, amount)| DraftRow {
			place: Some(to(place)),
			amount: amount.map(cents),
		})
		.collect()
}

fn close(
	budget: &Budget,
	category: &str,
	split: &[(&str, i64)],
	later: Option<&str>,
) -> Result<Vec<Row>, CoreError> {
	let later = later.map(to);
	close_envelope(
		&budget.0,
		&budget.sheet(TODAY),
		&cat(category),
		cents(cell(budget, DEC, category).1),
		&rows(split),
		later.as_ref(),
	)
}

fn after(budget: &Budget, planned: &[Row]) -> Budget {
	Budget(applied(&budget.0, planned))
}

fn preview(
	budget: &Budget,
	category: &str,
	split: &[(&str, Option<i64>)],
	later: Option<&str>,
) -> ClosePreview {
	let later = later.map(to);
	close_preview(
		&budget.0,
		&budget.sheet(TODAY),
		&cat(category),
		&drafts(split),
		later.as_ref(),
	)
	.unwrap()
}

/// `(budgeted, available)`.
fn cell(budget: &Budget, month: &str, category: &str) -> (i64, i64) {
	let sheet = budget.sheet(TODAY);
	let cell = sheet.category(ym(month), &cat(category)).unwrap();
	(cell.budgeted.minor(), cell.balance.minor())
}

fn to_budget(sheet: &EnvelopeSheet, month: &str) -> i64 {
	sheet.summary(ym(month)).unwrap().to_budget.minor()
}

fn left(budget: &Budget, month: &str) -> i64 {
	to_budget(&budget.sheet(TODAY), month)
}

fn notes(budget: &Budget, month: &str) -> Vec<String> {
	budget
		.0
		.notes
		.get(&format!("budget-{month}"))
		.cloned()
		.flatten()
		.map(|note| note.lines().map(str::to_owned).collect())
		.unwrap_or_default()
}

fn refused(result: Result<Vec<Row>, CoreError>) {
	assert!(matches!(result, Err(CoreError::Invalid(_))), "{result:?}");
}

const THREE: [(&str, i64); 3] = [("groceries", 7_000), ("gifts", 3_000), ("To Budget", 2_000)];

#[test]
fn ce_1_a_leftover_goes_to_three_places() {
	let before = hobbies();
	let opened = preview(&before, "hobbies", &[("To Budget", None)], None);
	assert_eq!(opened.split.balance, cents(12_000));
	assert_eq!(opened.split.rows[0].amount, cents(12_000));
	assert!(opened.split.ready(), "it opens ready to close");

	let planned = close(&before, "hobbies", &THREE, None).unwrap();
	let closed = after(&before, &planned);
	assert_eq!(cell(&closed, DEC, "hobbies"), (-7_000, 0));
	assert_eq!(cell(&closed, DEC, "groceries"), (7_000, 7_000));
	assert_eq!(cell(&closed, DEC, "gifts"), (3_000, 3_000));
	assert_eq!(left(&closed, DEC), left(&before, DEC) + 2_000);
	let notes = notes(&closed, DEC);
	assert_eq!(notes.len(), 3);
	assert!(
		notes[0].contains("70.00 from hobbies → groceries"),
		"{notes:?}"
	);
	assert!(
		notes[2].contains("20.00 from hobbies → To Budget"),
		"{notes:?}"
	);

	assert_eq!(closed.0.transactions, before.0.transactions);
	assert_eq!(cell(&closed, NOV, "hobbies"), cell(&before, NOV, "hobbies"));
	assert!(closed.0.categories[&cat("hobbies")].hidden);
	assert_eq!(
		closed.0.category_meta[&cat("hobbies")].archived_on,
		Some(day(TODAY))
	);
}

#[test]
fn ce_2_a_shortfall_is_covered_from_two_places() {
	let before = short();
	let opened = preview(&before, "hobbies", &[("To Budget", None)], None);
	assert_eq!(opened.split.balance, cents(-6_500));
	let change = opened.split.rows[0].place.clone().unwrap();
	assert_eq!((change.before, change.after), (cents(1_000), cents(-5_500)));
	assert!(change.warns());

	let split = preview(
		&before,
		"hobbies",
		&[("To Budget", None), ("dining", Some(4_000))],
		None,
	);
	assert_eq!(split.split.rows[0].amount, cents(2_500));
	assert_eq!(
		split.split.rows[1].place.clone().unwrap().after,
		cents(5_000)
	);
	assert!(!split.split.rows[1].place.clone().unwrap().warns());
	let planned = close(
		&before,
		"hobbies",
		&[("dining", 4_000), ("To Budget", 2_500)],
		None,
	);
	let closed = after(&before, &planned.unwrap());
	assert_eq!(cell(&closed, DEC, "hobbies"), (8_500, 0));
	assert_eq!(cell(&closed, DEC, "dining"), (5_000, 5_000));
	assert_eq!(left(&closed, DEC), -1_500);
}

#[test]
fn ce_3_splitting_evenly_gives_the_first_rows_the_odd_cents() {
	let shares = |amount, count| -> Vec<i64> {
		split_evenly(cents(amount), count)
			.into_iter()
			.map(Money::minor)
			.collect()
	};
	assert_eq!(shares(10_000, 3), [3_334, 3_333, 3_333]);
	assert_eq!(shares(-6_500, 3), [2_167, 2_167, 2_166], "CV-3");
	assert!(shares(10_000, 0).is_empty());
}

#[test]
fn ce_4_rows_that_dont_add_up_are_refused() {
	let mut budget = hobbies();
	refused(close(
		&budget,
		"hobbies",
		&[("groceries", 7_000), ("gifts", 3_000)],
		None,
	));
	budget.txn("picks", "checking", "2026-12-04", -500, Some("hobbies"));
	refused(close(&budget, "hobbies", &THREE, None));
	let over = preview(
		&budget,
		"hobbies",
		&[("To Budget", None), ("groceries", Some(12_000))],
		None,
	);
	assert_eq!(over.split.unassigned, cents(-500));
	assert_eq!(over.split.rows[0].amount, Money::ZERO);
	assert!(!over.split.ready());
}

#[test]
fn ce_5_overspending_that_carries_is_read_through_the_leftover() {
	for (carries, leftover) in [(true, -2_500), (false, 500)] {
		let mut budget = household();
		budget.txn("pay", "checking", "2026-11-01", 50_000, Some("income"));
		budget.txn("gig", "checking", "2026-11-03", -3_000, Some("hobbies"));
		budget.budget(DEC, "hobbies", 1_000);
		budget.txn("reeds", "checking", "2026-12-03", -500, Some("hobbies"));
		if carries {
			budget.roll_over(NOV, DEC, "hobbies");
		}
		let opened = preview(&budget, "hobbies", &[("To Budget", None)], None);
		assert_eq!(opened.split.balance, cents(leftover), "carries: {carries}");
		let planned = close(&budget, "hobbies", &[("To Budget", leftover.abs())], None).unwrap();
		let closed = after(&budget, &planned);
		assert_eq!(cell(&closed, DEC, "hobbies").1, 0);
		assert_eq!(
			closed.0.budget_cells[&(ym(DEC), cat("hobbies"))].carryover,
			budget.0.budget_cells[&(ym(DEC), cat("hobbies"))].carryover,
			"the switch stays as it was"
		);
	}
}

#[test]
fn ce_6_later_months_stay_unless_they_are_moved() {
	let mut before = hobbies();
	before.budget(JAN, "hobbies", 5_000);
	before.budget(FEB, "hobbies", 5_000);
	assert_eq!(cell(&before, JAN, "hobbies"), (5_000, 17_000));
	let one = preview(&before, "hobbies", &[("groceries", None)], None);
	assert_eq!(one.later_total, cents(10_000));
	assert_eq!(one.later_budget.len(), 2);
	assert_eq!(one.later_default, to("groceries"), "one row's own place");
	let two = [("groceries", None), ("gifts", Some(3_000))];
	assert_eq!(
		preview(&before, "hobbies", &two, None).later_default,
		Envelope::ToBudget
	);

	let stays = after(&before, &close(&before, "hobbies", &THREE, None).unwrap());
	assert_eq!(cell(&stays, JAN, "hobbies"), (5_000, 5_000));
	assert_eq!(cell(&stays, FEB, "hobbies"), (5_000, 10_000));

	let planned = close(&before, "hobbies", &THREE, Some("To Budget")).unwrap();
	let moved = after(&before, &planned);
	assert_eq!(cell(&moved, JAN, "hobbies"), (0, 0));
	assert_eq!(cell(&moved, FEB, "hobbies"), (0, 0));
	assert_eq!(left(&moved, JAN), left(&before, JAN) + 7_000);
	assert_eq!(left(&moved, FEB), left(&before, FEB) + 12_000);
	assert_eq!(notes(&moved, JAN).len(), 1);
}

#[test]
fn ce_7_spending_dated_later_is_named() {
	let mut budget = hobbies();
	budget.txn("concert", "checking", "2027-01-10", -4_000, Some("hobbies"));
	assert_eq!(cell(&budget, JAN, "hobbies").1, 8_000);
	let opened = preview(&budget, "hobbies", &[("To Budget", None)], None);
	assert_eq!(opened.below_zero, Some((ym(JAN), cents(-4_000))));
}

fn laptop(budget: &mut Budget) -> GoalId {
	let id = GoalId::new("laptop-goal");
	budget.0.goals.insert(
		id.clone(),
		Goal {
			id: id.clone(),
			category: cat("household"),
			target: cents(150_000),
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
		},
	);
	id
}

#[test]
fn ce_8_a_goal_closes_into_two_places() {
	let mut budget = household();
	budget.budget(NOV, "household", 150_000);
	budget.txn(
		"laptop",
		"checking",
		"2026-12-02",
		-148_000,
		Some("household"),
	);
	let id = laptop(&mut budget);
	refused(close(&budget, "household", &[("To Budget", 2_000)], None));
	let split = rows(&[("savings", 1_500), ("To Budget", 500)]);
	let planned = close_goal(
		&budget.0,
		&budget.sheet(TODAY),
		&id,
		cents(2_000),
		&split,
		None,
	)
	.unwrap();
	let closed = after(&budget, &planned);
	assert_eq!(cell(&closed, DEC, "household"), (-2_000, 0));
	assert_eq!(cell(&closed, DEC, "savings").0, 1_500);
	assert_eq!(left(&closed, DEC), left(&budget, DEC) + 500);
	let goal = &closed.0.goals[&id];
	assert_eq!(goal.status, GoalStatus::Closed);
	assert_eq!(
		(goal.released, &goal.released_to),
		(Some(cents(2_000)), &None)
	);

	let one = rows(&[("savings", 2_000)]);
	let planned = close_goal(
		&budget.0,
		&budget.sheet(TODAY),
		&id,
		cents(2_000),
		&one,
		None,
	)
	.unwrap();
	let closed = after(&budget, &planned);
	assert_eq!(closed.0.goals[&id].released_to, Some(cat("savings")));
}

#[test]
fn ce_9_an_empty_envelope_is_only_archived() {
	let mut budget = household();
	budget.budget(DEC, "hobbies", 0);
	assert!(preview(&budget, "hobbies", &[], None).holds_nothing());
	let planned = close(&budget, "hobbies", &[], None).unwrap();
	assert!(
		planned
			.iter()
			.all(|row| matches!(row, Row::Category(_) | Row::CategoryMeta(_))),
		"{planned:?}"
	);
}

#[test]
fn ce_10_an_archived_envelope_that_moves_again_is_listed_and_closes_again() {
	let before = hobbies();
	let planned = close(&before, "hobbies", &[("To Budget", 12_000)], None).unwrap();
	let mut closed = after(&before, &planned);
	assert!(archived_holding_money(&closed.0, &closed.sheet(TODAY)).is_empty());
	closed.txn("late", "checking", "2026-12-29", -1_000, Some("hobbies"));
	assert_eq!(
		archived_holding_money(&closed.0, &closed.sheet(TODAY)),
		[(cat("hobbies"), cents(-1_000))]
	);
	let planned = close(&closed, "hobbies", &[("groceries", 1_000)], None).unwrap();
	let again = after(&closed, &planned);
	assert_eq!(cell(&again, DEC, "hobbies").1, 0);
	assert!(again.0.categories[&cat("hobbies")].hidden);
	assert!(archived_holding_money(&again.0, &again.sheet(TODAY)).is_empty());
}

#[test]
fn ce_11_nothing_now_but_budget_later_still_opens_the_sheet() {
	let mut budget = household();
	budget.budget(JAN, "hobbies", 5_000);
	budget.budget(FEB, "hobbies", 5_000);
	let opened = preview(&budget, "hobbies", &[], None);
	assert!(!opened.holds_nothing());
	assert!(opened.split.ready());
	assert_eq!(opened.later_default, Envelope::ToBudget);

	let stays = after(&budget, &close(&budget, "hobbies", &[], None).unwrap());
	assert_eq!(cell(&stays, FEB, "hobbies"), (5_000, 10_000));
	let planned = close(&budget, "hobbies", &[], Some("To Budget")).unwrap();
	let moved = after(&budget, &planned);
	assert_eq!(left(&moved, DEC), left(&budget, DEC));
	assert_eq!(left(&moved, JAN), left(&budget, JAN) + 5_000);
	assert_eq!(left(&moved, FEB), left(&budget, FEB) + 10_000);
	assert_eq!((notes(&moved, JAN).len(), notes(&moved, FEB).len()), (1, 1));

	budget.budget(FEB, "hobbies", -5_000);
	let cancels = preview(&budget, "hobbies", &[], None);
	assert_eq!(cancels.later_total, Money::ZERO);
	assert!(
		!cancels.holds_nothing(),
		"TB-13.13: even when they add up to 0"
	);
}

#[test]
fn ce_12_closing_as_it_opens() {
	let before = hobbies();
	let planned = close(&before, "hobbies", &[("To Budget", 12_000)], None).unwrap();
	let closed = after(&before, &planned);
	assert_eq!(cell(&closed, DEC, "hobbies"), (-7_000, 0));
	assert_eq!(left(&closed, DEC), left(&before, DEC) + 12_000);
	assert_eq!(notes(&closed, DEC).len(), 1);

	let before = short();
	let planned = close(&before, "hobbies", &[("To Budget", 6_500)], None).unwrap();
	let closed = after(&before, &planned);
	assert_eq!(cell(&closed, DEC, "hobbies"), (8_500, 0));
	assert_eq!(left(&closed, DEC), -5_500);
}

#[test]
fn only_live_visible_spending_envelopes_are_places() {
	let mut budget = hobbies();
	for place in ["hobbies", "income"] {
		refused(close(&budget, "hobbies", &[(place, 12_000)], None));
	}
	let twice = [("gifts", 6_000), ("gifts", 6_000)];
	refused(close(&budget, "hobbies", &twice, None));
	let nothing = [("gifts", 12_000), ("groceries", 0)];
	refused(close(&budget, "hobbies", &nothing, None));
	budget.0.categories.get_mut(&cat("gifts")).unwrap().hidden = true;
	refused(close(&budget, "hobbies", &[("gifts", 12_000)], None));
	refused(close(&budget, "hobbies", &THREE, Some("gifts")));
	refused(close(&budget, "income", &[], None));
	budget.0.budget_type = BudgetType::Tracking;
	refused(close(&budget, "groceries", &[], None));
}

#[test]
fn what_still_files_into_it_is_counted_once() {
	let mut budget = hobbies();
	let rule = |id: &str, category: &str, tombstone: bool| Rule {
		id: RuleId::new(id),
		stage: RuleStage::Default,
		conditions_op: ConditionsOp::And,
		conditions_json: "[]".to_owned(),
		actions_json: format!(
			r#"[{{"op":"set","field":"category","value":"{category}","type":"id"}}]"#
		),
		tombstone,
	};
	for rule in [
		rule("files", "hobbies", false),
		rule("elsewhere", "gifts", false),
		rule("deleted", "hobbies", true),
		rule("lessons-rule", "hobbies", false),
		rule("ended-rule", "hobbies", false),
	] {
		budget.0.rules.insert(rule.id.clone(), rule);
	}
	for (id, rule, completed) in [
		("lessons", "lessons-rule", false),
		("ended", "ended-rule", true),
	] {
		let id = ScheduleId::new(id);
		budget.0.schedules.insert(
			id.clone(),
			Schedule {
				id,
				name: Some("Lessons".to_owned()),
				rule: RuleId::new(rule),
				posts_transaction: false,
				completed,
				next_date: None,
				tombstone: false,
			},
		);
	}
	let opened = preview(&budget, "hobbies", &[("To Budget", None)], None);
	assert_eq!(opened.rules, [RuleId::new("files")]);
	assert_eq!(
		opened.schedules,
		[(ScheduleId::new("lessons"), Some("Lessons".to_owned()))]
	);
	let lessons = ScheduleId::new("lessons");
	budget.0.schedule_meta.insert(
		lessons.clone(),
		ScheduleMeta {
			display_name: Some("Piano".to_owned()),
			..ScheduleMeta::default()
		},
	);
	let renamed = preview(&budget, "hobbies", &[("To Budget", None)], None);
	assert_eq!(
		renamed.schedules,
		[(lessons, Some("Piano".to_owned()))],
		"the name the Bills page shows"
	);
}

/// CV-1's November, seen from December.
fn dining() -> Budget {
	let mut budget = household();
	budget.txn("pay", "checking", "2026-11-01", 22_500, Some("income"));
	budget.budget(NOV, "dining", 10_000);
	budget.budget(NOV, "gifts", 2_500);
	budget.budget(NOV, "household", 9_000);
	budget.txn("party", "checking", "2026-11-14", -16_500, Some("dining"));
	budget
}

fn cover(budget: &Budget, split: &[(&str, i64)]) -> Result<Vec<Row>, CoreError> {
	cover_from_several(
		&budget.0,
		&budget.sheet(TODAY),
		&cat("dining"),
		ym(NOV),
		&rows(split),
	)
}

const COVER: [(&str, i64); 3] = [("gifts", 2_500), ("household", 3_000), ("To Budget", 1_000)];

#[test]
fn cv_1_a_past_month_is_covered_from_three_places() {
	let before = dining();
	let opened = cover_preview(
		&before.0,
		&before.sheet(TODAY),
		&cat("dining"),
		ym(NOV),
		&drafts(&[("To Budget", None)]),
	)
	.unwrap();
	assert_eq!(opened.split.balance, cents(-6_500));
	assert_eq!(
		opened.split.rows[0].place.clone().unwrap().after,
		cents(-5_500)
	);

	let planned = cover(&before, &COVER).unwrap();
	assert!(
		planned
			.iter()
			.all(|row| !matches!(row, Row::Category(_) | Row::CategoryMeta(_))),
		"nothing is archived"
	);
	let covered = after(&before, &planned);
	assert_eq!(cell(&covered, NOV, "dining"), (16_500, 0));
	assert_eq!(cell(&covered, NOV, "gifts"), (0, 0));
	assert_eq!(cell(&covered, NOV, "household"), (6_000, 6_000));
	assert_eq!(left(&covered, NOV), 0);
	assert_eq!(notes(&covered, NOV).len(), 3);
	assert_eq!(left(&covered, DEC), left(&before, DEC) + 5_500);
	assert_eq!(cell(&covered, DEC, "household"), (0, 6_000));
}

#[test]
fn cv_2_a_source_isnt_clamped() {
	let before = dining();
	let covered = after(&before, &cover(&before, &[("gifts", 6_500)]).unwrap());
	assert_eq!(cell(&covered, NOV, "gifts"), (-4_000, -4_000));
	assert_eq!(cell(&covered, NOV, "dining").1, 0);
}

#[test]
fn cv_4_and_5_a_shortfall_that_changed_is_refused() {
	for amount in [-700, 500, 6_500, 13_000] {
		let mut budget = dining();
		budget.txn("later", "checking", "2026-11-20", amount, Some("dining"));
		refused(cover(&budget, &COVER));
	}
	refused(cover(&dining(), &[]));
}

#[test]
fn cv_6_what_carried_in_is_part_of_the_shortfall() {
	let mut before = household();
	before.txn("pay", "checking", "2026-10-01", 50_000, Some("income"));
	before.txn("out", "checking", "2026-10-03", -3_000, Some("dining"));
	before.budget(NOV, "dining", 1_000);
	before.txn("cafe", "checking", "2026-11-03", -500, Some("dining"));
	before.roll_over("2026-10", NOV, "dining");
	let covered = after(&before, &cover(&before, &[("To Budget", 2_500)]).unwrap());
	assert_eq!(cell(&covered, NOV, "dining"), (3_500, 0));
	assert_eq!(
		cell(&covered, "2026-10", "dining"),
		cell(&before, "2026-10", "dining")
	);
	assert!(covered.0.budget_cells[&(ym(NOV), cat("dining"))].carryover);
}

#[test]
fn a_merely_hidden_envelope_isnt_listed_as_archived() {
	let mut budget = hobbies();
	budget.0.categories.get_mut(&cat("hobbies")).unwrap().hidden = true;
	assert!(archived_holding_money(&budget.0, &budget.sheet(TODAY)).is_empty());
	budget.0.category_meta.insert(
		cat("hobbies"),
		CategoryMeta {
			kind: None,
			tax_bucket: None,
			archived_on: Some(day(TODAY)),
		},
	);
	assert_eq!(
		archived_holding_money(&budget.0, &budget.sheet(TODAY)),
		[(cat("hobbies"), cents(12_000))],
		"archived before this rule, with money still in it"
	);
}

#[test]
fn a_cover_uses_only_the_places_closing_allows() {
	let mut budget = dining();
	for place in ["dining", "income"] {
		refused(cover(&budget, &[(place, 6_500)]));
	}
	refused(cover(&budget, &[("gifts", 3_000), ("gifts", 3_500)]));
	refused(cover(&budget, &[("gifts", 6_500), ("household", 0)]));
	budget.0.categories.get_mut(&cat("gifts")).unwrap().hidden = true;
	refused(cover(&budget, &COVER));
	budget.0.budget_type = BudgetType::Tracking;
	refused(cover(&budget, &[("To Budget", 6_500)]));
	let income = cover_from_several(
		&dining().0,
		&dining().sheet(TODAY),
		&cat("income"),
		ym(NOV),
		&rows(&[("To Budget", 6_500)]),
	);
	refused(income);
}

#[test]
fn any_overspent_spending_envelope_is_covered_as_it_is() {
	for kind in [
		None,
		Some(CategoryKind::DebtPrincipal),
		Some(CategoryKind::Savings),
	] {
		let mut before = dining();
		let meta = CategoryMeta {
			kind,
			tax_bucket: None,
			archived_on: None,
		};
		before.0.category_meta.insert(cat("dining"), meta);
		before.0.categories.get_mut(&cat("dining")).unwrap().hidden = true;
		let covered = after(&before, &cover(&before, &COVER).unwrap());
		assert_eq!(cell(&covered, NOV, "dining").1, 0, "{kind:?}");
		assert!(
			covered.0.categories[&cat("dining")].hidden,
			"it stays hidden"
		);
	}

	let mut before = household();
	before.txn("pay", "checking", "2026-11-01", 9_000, Some("income"));
	before.txn("bag", "checking", "2026-11-09", -4_000, Some("household"));
	let goal = laptop(&mut before);
	let planned = cover_from_several(
		&before.0,
		&before.sheet(TODAY),
		&cat("household"),
		ym(NOV),
		&rows(&[("To Budget", 4_000)]),
	)
	.unwrap();
	let covered = after(&before, &planned);
	assert_eq!(cell(&covered, NOV, "household"), (4_000, 0));
	assert_eq!(covered.0.goals[&goal], before.0.goals[&goal]);
}

/// The later months' base: 30000 in and Dining 6500 short in October.
fn october(income: i64, dining_rolls: bool) -> Budget {
	let mut budget = household();
	budget.txn("pay", "checking", OCT_1, income, Some("income"));
	budget.budget(OCT, "dining", 10_000);
	budget.txn("party", "checking", OCT_1, -16_500, Some("dining"));
	if dining_rolls {
		budget.roll_over(OCT, DEC, "dining");
	}
	budget
}

const OCT: &str = "2026-10";
const OCT_1: &str = "2026-10-01";

/// The place, month and figure the preview names, and To Budget from October
/// to December before and after the cover is made.
fn covering_october(
	budget: &Budget,
	split: &[(&str, i64)],
) -> (Option<LaterShortfall>, [i64; 3], [i64; 3]) {
	let typed: Vec<_> = split
		.iter()
		.map(|(place, amount)| (*place, Some(*amount)))
		.collect();
	let found = cover_preview(
		&budget.0,
		&budget.sheet(TODAY),
		&cat("dining"),
		ym(OCT),
		&drafts(&typed),
	)
	.unwrap()
	.later_shortfall;
	let planned = cover_from_several(
		&budget.0,
		&budget.sheet(TODAY),
		&cat("dining"),
		ym(OCT),
		&rows(split),
	)
	.unwrap();
	let covered = after(budget, &planned);
	let months = |budget: &Budget| [OCT, NOV, DEC].map(|month| left(budget, month));
	(found, months(budget), months(&covered))
}

fn named(place: &str, month: &str, amount: i64) -> Option<LaterShortfall> {
	Some(LaterShortfall {
		place: to(place),
		month: ym(month),
		amount: cents(amount),
	})
}

const FROM_TO_BUDGET: [(&str, i64); 1] = [("To Budget", 6_500)];

#[test]
fn cv_7_and_8_to_budget_is_named_only_when_the_overspending_carried() {
	let household_later = |rolls| {
		let mut budget = october(30_000, rolls);
		budget.budget(NOV, "household", 9_000);
		budget.budget(DEC, "household", 8_000);
		budget
	};
	assert_eq!(
		covering_october(&household_later(true), &FROM_TO_BUDGET),
		(
			named("To Budget", DEC, -3_500),
			[20_000, 11_000, 3_000],
			[13_500, 4_500, -3_500]
		)
	);
	assert_eq!(
		covering_october(&household_later(false), &FROM_TO_BUDGET),
		(None, [20_000, 4_500, -3_500], [13_500, 4_500, -3_500])
	);
}

#[test]
fn cv_9_a_month_already_below_zero_is_not_named() {
	let mut budget = october(30_000, true);
	budget.budget(NOV, "household", 21_000);
	assert_eq!(
		covering_october(&budget, &FROM_TO_BUDGET),
		(None, [20_000, -1_000, -1_000], [13_500, -7_500, -7_500])
	);
	budget.txn("bonus", "checking", "2026-12-01", 5_000, Some("income"));
	assert_eq!(
		covering_october(&budget, &FROM_TO_BUDGET),
		(
			named("To Budget", DEC, -2_500),
			[20_000, -1_000, 4_000],
			[13_500, -7_500, -2_500]
		)
	);
}

#[test]
fn cv_10_an_envelope_that_spent_the_money_later_is_named() {
	let mut budget = october(30_000, false);
	budget.budget(OCT, "gifts", 8_000);
	budget.txn("present", "checking", "2026-11-05", -5_000, Some("gifts"));
	assert_eq!(
		covering_october(&budget, &[("gifts", 6_500)]),
		(
			named("gifts", NOV, -3_500),
			[12_000, 5_500, 5_500],
			[12_000, 12_000, 8_500]
		)
	);
}

#[test]
fn cv_11_a_sources_new_overspending_reaches_to_budget_unless_it_carries() {
	let mut budget = october(30_000, true);
	budget.budget(OCT, "gifts", 8_000);
	budget.txn("present", "checking", "2026-10-05", -5_000, Some("gifts"));
	budget.budget(NOV, "household", 10_000);
	assert_eq!(
		covering_october(&budget, &[("gifts", 6_500)]),
		(
			named("To Budget", NOV, -1_500),
			[12_000, 2_000, 2_000],
			[12_000, -1_500, -1_500]
		)
	);
	budget.roll_over(OCT, DEC, "gifts");
	assert_eq!(
		covering_october(&budget, &[("gifts", 6_500)]),
		(
			named("gifts", NOV, -3_500),
			[12_000, 2_000, 2_000],
			[12_000, 2_000, 2_000]
		)
	);
}

#[test]
fn cv_12_covering_this_month_names_no_later_month() {
	let mut budget = household();
	budget.txn("pay", "checking", OCT_1, 30_000, Some("income"));
	budget.budget(DEC, "dining", 10_000);
	budget.txn("party", "checking", "2026-12-05", -16_500, Some("dining"));
	budget.roll_over(DEC, JAN, "dining");
	budget.budget(DEC, "household", 19_000);
	budget.budget(JAN, "household", 5_000);
	assert_eq!((left(&budget, DEC), left(&budget, JAN)), (1_000, -4_000));
	let opened = cover_preview(
		&budget.0,
		&budget.sheet(TODAY),
		&cat("dining"),
		ym(DEC),
		&drafts(&[("To Budget", None)]),
	)
	.unwrap();
	assert_eq!(opened.later_shortfall, None);
	assert_eq!(
		opened.split.rows[0].place.clone().unwrap().after,
		cents(-5_500)
	);
}

#[test]
fn cv_13_and_14_the_earliest_month_is_named_then_the_first_row() {
	let spent = |household_in: &str| {
		let mut budget = october(40_000, false);
		budget.budget(OCT, "gifts", 8_000);
		budget.txn("present", "checking", "2026-11-05", -5_000, Some("gifts"));
		budget.budget(OCT, "household", 9_000);
		budget.txn(
			"repair",
			"checking",
			household_in,
			-7_000,
			Some("household"),
		);
		budget
	};
	let split = [("household", 2_500), ("gifts", 4_000)];
	let reversed = [("gifts", 4_000), ("household", 2_500)];
	assert_eq!(
		covering_october(&spent("2026-12-05"), &split).0,
		named("gifts", NOV, -1_000)
	);
	assert_eq!(
		covering_october(&spent("2026-11-05"), &split).0,
		named("household", NOV, -500)
	);
	assert_eq!(
		covering_october(&spent("2026-11-05"), &reversed).0,
		named("gifts", NOV, -1_000)
	);
}

#[test]
fn cv_15_to_budget_is_named_before_an_envelope_in_the_same_month() {
	let mut budget = october(30_000, true);
	budget.budget(OCT, "gifts", 8_000);
	budget.txn("present", "checking", "2026-11-05", -5_000, Some("gifts"));
	budget.roll_over(OCT, DEC, "gifts");
	budget.budget(NOV, "household", 10_000);
	assert_eq!(
		covering_october(&budget, &[("gifts", 4_000), ("To Budget", 2_500)]),
		(
			named("To Budget", NOV, -500),
			[12_000, 2_000, 2_000],
			[9_500, -500, -500]
		)
	);
}

#[test]
fn cv_16_a_month_after_this_one_is_not_named() {
	let mut budget = october(30_000, true);
	budget.roll_over(OCT, JAN, "dining");
	budget.budget(JAN, "household", 15_000);
	assert_eq!(
		covering_october(&budget, &FROM_TO_BUDGET),
		(None, [20_000; 3], [13_500; 3])
	);
	let planned = cover_from_several(
		&budget.0,
		&budget.sheet(TODAY),
		&cat("dining"),
		ym(OCT),
		&rows(&FROM_TO_BUDGET),
	)
	.unwrap();
	let covered = after(&budget, &planned);
	assert_eq!((left(&budget, JAN), left(&covered, JAN)), (5_000, -1_500));
}

/// The rows' sizes still add up, but what was left over is now a shortfall.
#[test]
fn a_leftover_that_became_a_shortfall_of_the_same_size_is_refused() {
	let mut budget = hobbies();
	let split = rows(&THREE);
	budget.txn("amp", "checking", "2026-12-04", -24_000, Some("hobbies"));
	assert_eq!(cell(&budget, DEC, "hobbies").1, -12_000);
	refused(close_envelope(
		&budget.0,
		&budget.sheet(TODAY),
		&cat("hobbies"),
		cents(12_000),
		&split,
		None,
	));
	assert!(close(&budget, "hobbies", &THREE, None).is_ok());

	let mut budget = household();
	budget.budget(NOV, "household", 150_000);
	let id = laptop(&mut budget);
	let split = rows(&[("savings", 150_000)]);
	refused(close_goal(
		&budget.0,
		&budget.sheet(TODAY),
		&id,
		cents(-150_000),
		&split,
		None,
	));
}

const PLACES: [&str; 5] = ["To Budget", "groceries", "gifts", "dining", "household"];
const MONTHS: [&str; 5] = [OCT, NOV, DEC, JAN, FEB];

/// Five months of five envelopes, any of them over or under, carrying or not.
/// Round amounts leave plenty of them at exactly 0.
fn any_household() -> impl Strategy<Value = Budget> {
	let envelope = proptest::collection::vec((-8..8_i64, -8..3_i64, any::<bool>()), MONTHS.len());
	(
		proptest::collection::vec(envelope, 5),
		proptest::collection::vec(0..16_i64, MONTHS.len()),
		proptest::option::of(0..9_000_i64),
	)
		.prop_map(|(envelopes, income, held)| {
			let mut budget = household();
			for (month, income) in MONTHS.iter().zip(income) {
				let id = format!("pay-{month}");
				budget.txn(
					&id,
					"checking",
					&format!("{month}-01"),
					income * 2_500,
					Some("income"),
				);
			}
			for (id, months) in ["hobbies", "groceries", "gifts", "dining", "household"]
				.iter()
				.zip(envelopes)
			{
				for (month, (budgeted, spent, carries)) in MONTHS.iter().zip(months) {
					budget.budget(month, id, budgeted * 2_500);
					budget.cell(month, id).carryover = carries;
					let row = format!("{id}-{month}");
					let day = format!("{month}-02");
					budget.txn(&row, "checking", &day, spent * 2_500, Some(id));
				}
			}
			if let Some(held) = held {
				budget.hold(NOV, held);
			}
			budget
		})
}

/// Changes what Hobbies budgets in `month` so it ends there at `available`.
fn ending_at(mut budget: Budget, month: &str, available: i64) -> Budget {
	let (budgeted, now) = cell(&budget, month, "hobbies");
	budget.budget(month, "hobbies", budgeted - now + available);
	budget
}

/// `size` cut into at most `cuts.len() + 1` rows, each with its own place.
fn any_split(size: i64, order: &[&'static str], cuts: &[f64]) -> Vec<(&'static str, i64)> {
	let mut left = size;
	let mut split = Vec::new();
	for (place, cut) in order.iter().zip(cuts) {
		let part = (left as f64 * cut) as i64;
		if part > 0 {
			split.push((*place, part));
			left -= part;
		}
	}
	if left > 0 {
		split.push((order[cuts.len()], left));
	}
	split
}

/// The same rows as one Actual move after another.
fn one_at_a_time(before: &Budget, moves: &[(&str, &str, &str, i64)]) -> Budget {
	let mut budget = Budget(before.0.clone());
	for (month, from, to_place, amount) in moves {
		let sheet = budget.sheet(TODAY);
		let editor = BudgetEditor::new(&budget.0, &sheet);
		let writes = match *from {
			"To Budget" => editor.fund_from_to_budget(ym(month), cents(*amount), &cat(to_place)),
			from => editor.move_budget(ym(month), cents(*amount), &cat(from), &to(to_place)),
		}
		.unwrap();
		writes.apply_to(&mut budget.0);
	}
	budget
}

/// All the money the budget covers in `month`, wherever it sits.
fn everything(sheet: &EnvelopeSheet, month: YearMonth) -> i64 {
	let summary = sheet.summary(month).unwrap();
	let envelopes: i64 = ["hobbies", "groceries", "gifts", "dining", "household"]
		.iter()
		.map(|id| sheet.category(month, &cat(id)).unwrap().balance.minor())
		.sum();
	envelopes + summary.to_budget.minor() - summary.for_next_month.minor()
}

fn nothing_was_made_or_lost(before: &Budget, moved: &Budget, from: &str) {
	let (old, new) = (before.sheet(TODAY), moved.sheet(TODAY));
	assert_eq!(moved.0.transactions, before.0.transactions);
	for month in old.months() {
		assert_eq!(
			everything(&new, *month),
			everything(&old, *month),
			"{month}"
		);
		if *month < ym(from) {
			assert_eq!(new.summary(*month), old.summary(*month), "{month}");
		}
	}
}

proptest! {
	#[test]
	fn any_close_moves_the_money_and_neither_makes_nor_loses_any(
		household in any_household(),
		balance in -30_000..30_000_i64,
		order in Just(PLACES.to_vec()).prop_shuffle(),
		cuts in proptest::collection::vec(0.0..1.0_f64, 0..4),
		later in proptest::option::of(proptest::sample::select(PLACES.to_vec())),
	) {
		let before = ending_at(household, DEC, balance);
		let split = any_split(balance.abs(), &order, &cuts);
		let typed: Vec<_> = split.iter().map(|(place, amount)| (*place, Some(*amount))).collect();
		let shown = preview(&before, "hobbies", &typed, later);
		let closed = after(&before, &close(&before, "hobbies", &split, later).unwrap());

		nothing_was_made_or_lost(&before, &closed, DEC);
		prop_assert_eq!(cell(&closed, DEC, "hobbies").1, 0);
		let sheet = closed.sheet(TODAY);
		for row in &shown.split.rows {
			let place = row.place.as_ref().unwrap();
			let ended = match &place.place {
				Envelope::Category(id) => sheet.category(ym(DEC), id).unwrap().balance,
				Envelope::ToBudget => sheet.summary(ym(DEC)).unwrap().to_budget,
			};
			prop_assert_eq!(place.after, ended);
		}
		let below = [JAN, FEB]
			.map(|month| (ym(month), cents(cell(&closed, month, "hobbies").1)))
			.into_iter()
			.find(|(_, balance)| *balance < Money::ZERO);
		prop_assert_eq!(shown.below_zero, below);

		let mut moves: Vec<_> = split
			.iter()
			.map(|(place, amount)| match balance > 0 {
				true => (DEC, "hobbies", *place, *amount),
				false => (DEC, *place, "hobbies", *amount),
			})
			.collect();
		for month in [JAN, FEB] {
			let budgeted = cell(&before, month, "hobbies").0;
			if let Some(later) = later.filter(|_| budgeted != 0) {
				moves.push((month, "hobbies", later, budgeted));
			}
		}
		let by_hand = one_at_a_time(&before, &moves);
		prop_assert_eq!(&closed.0.budget_cells, &by_hand.0.budget_cells);
		prop_assert_eq!(&closed.0.notes, &by_hand.0.notes);
	}

	#[test]
	fn any_cover_ends_at_zero_and_names_the_first_month_it_would_newly_break(
		household in any_household(),
		short in 1..30_000_i64,
		month in proptest::sample::select(MONTHS.to_vec()),
		order in Just(PLACES.to_vec()).prop_shuffle(),
		cuts in proptest::collection::vec(0.0..1.0_f64, 0..4),
	) {
		let before = ending_at(household, month, -short);
		let split = any_split(short, &order, &cuts);
		let typed: Vec<_> = split.iter().map(|(place, amount)| (*place, Some(*amount))).collect();
		let shown = cover_preview(&before.0, &before.sheet(TODAY), &cat("hobbies"), ym(month), &drafts(&typed)).unwrap();
		let planned = cover_from_several(&before.0, &before.sheet(TODAY), &cat("hobbies"), ym(month), &rows(&split)).unwrap();
		let covered = after(&before, &planned);

		nothing_was_made_or_lost(&before, &covered, month);
		prop_assert_eq!(cell(&covered, month, "hobbies").1, 0);

		let figure = |budget: &Budget, month: &str, place: &str| match place {
			"To Budget" => left(budget, month),
			id => cell(budget, month, id).1,
		};
		let mut watched = vec!["To Budget"];
		watched.extend(split.iter().map(|(place, _)| *place).filter(|place| *place != "To Budget"));
		let broken = MONTHS
			.iter()
			.filter(|later| **later > month && **later <= DEC)
			.flat_map(|later| watched.iter().map(move |place| (*later, *place)))
			.find(|(later, place)| figure(&before, later, place) >= 0 && figure(&covered, later, place) < 0);
		let expected = broken.and_then(|(later, place)| named(place, later, figure(&covered, later, place)));
		prop_assert_eq!(shown.later_shortfall, expected);
	}
}
