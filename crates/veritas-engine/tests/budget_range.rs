//! docs/finance/parity-26-12.md PAR-1: which budget months exist and how far
//! carryover reaches. Today is 2027-03-10 and the first transaction is in
//! 2027-01, so the range starts in 2026-10, the 12-month end is 2028-03 and
//! the cap is 2032-03.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod common;

use common::*;
use veritas_domain::BudgetType;
use veritas_engine::{
	BudgetEditor, BudgetRange, EnvelopeSheet, SheetChange, latest_allocated_month,
};

const TODAY_P1: &str = "2027-03-10";

fn book() -> Budget {
	let mut budget = Budget::actual_seed();
	budget.account("a", false);
	budget.txn("first", "a", "2027-01-15", -100, Some("general"));
	budget
}

fn range(budget: &Budget) -> (String, String) {
	let sheet = budget.sheet(TODAY_P1);
	(
		sheet.months().first().unwrap().to_string(),
		sheet.months().last().unwrap().to_string(),
	)
}

fn ends_at(budget: &Budget, last: &str) {
	assert_eq!(range(budget), ("2026-10".to_owned(), last.to_owned()));
}

#[test]
fn p1_1_nothing_past_the_year_keeps_twelve_months() {
	let mut budget = book();
	ends_at(&budget, "2028-03");
	budget.budget("2027-06", "food", 5_000);
	ends_at(&budget, "2028-03");
}

#[test]
fn p1_2_and_p1_3_an_allocation_past_the_year_adds_three_months() {
	let mut budget = book();
	budget.budget("2028-09", "food", 5_000);
	ends_at(&budget, "2028-12");

	let mut budget = book();
	budget.budget("2028-01", "food", 5_000);
	ends_at(&budget, "2028-04");
}

#[test]
fn p1_4_the_range_is_held_to_sixty_months() {
	let mut budget = book();
	budget.budget("2033-06", "food", 5_000);
	ends_at(&budget, "2032-03");
	assert!(
		budget.sheet(TODAY_P1).month(ym("2033-06")).is_none(),
		"the row outside feeds nothing"
	);
}

#[test]
fn p1_5_only_an_amount_counts() {
	let mut budget = book();
	let cell = budget.cell("2029-01", "food");
	cell.carryover = true;
	cell.goal = Some(cents(50_000));
	budget.hold("2029-01", 10_000);
	ends_at(&budget, "2028-03");
}

#[test]
fn p1_6_a_negative_amount_counts_and_so_does_a_hidden_or_income_category() {
	let mut budget = book();
	budget.budget("2028-09", "food", -500);
	ends_at(&budget, "2028-12");

	let mut budget = book();
	budget.0.categories.get_mut(&cat("food")).unwrap().hidden = true;
	budget.budget("2028-09", "food", 500);
	ends_at(&budget, "2028-12");

	let mut budget = book();
	budget.budget("2028-09", "income", 500);
	ends_at(&budget, "2028-12");
}

#[test]
fn p1_7_a_deleted_category_does_not_extend() {
	let mut budget = book();
	budget.category("old", "usual", false).tombstone = true;
	budget.budget("2028-09", "old", 5_000);
	ends_at(&budget, "2028-03");
	assert_eq!(latest_allocated_month(&budget.0), None);
}

#[test]
fn a_tracking_budget_reads_its_own_amounts() {
	let mut budget = book();
	budget.0.budget_type = BudgetType::Tracking;
	budget.budget("2028-09", "food", 5_000);
	assert_eq!(
		BudgetRange::of(&budget.0, day(TODAY_P1)).unwrap().last,
		ym("2028-12")
	);
}

#[test]
fn p1_8_the_range_grows_after_each_change_and_shrinks_only_on_the_next_open() {
	let mut budget = book();
	let mut sheet = budget.sheet(TODAY_P1);
	budget.budget("2028-09", "food", 5_000);
	sheet
		.apply(&budget.0, SheetChange::Month(ym("2028-09")))
		.unwrap();
	assert_eq!(
		sheet.months().last(),
		Some(&ym("2028-12")),
		"Actual 26.12's desktop asks for the bounds again after the write"
	);
	assert!(
		!sheet.extend_range(&budget.0).unwrap(),
		"opening the screen adds nothing more"
	);
	assert_eq!(
		sheet.recomputed(&budget.0).unwrap().months(),
		sheet.months()
	);

	budget.budget("2028-09", "food", 0);
	sheet
		.apply(&budget.0, SheetChange::Month(ym("2028-09")))
		.unwrap();
	assert!(!sheet.extend_range(&budget.0).unwrap());
	sheet.apply(&budget.0, SheetChange::Structure).unwrap();
	assert_eq!(
		sheet.months().last(),
		Some(&ym("2028-12")),
		"the session keeps every month it created"
	);
	ends_at(&budget, "2028-03");
	assert!(
		budget
			.0
			.budget_cells
			.contains_key(&(ym("2028-09"), cat("food"))),
		"the row stays in the file"
	);
}

/// P1-9's state: the range runs to 2028-12, and Car (`food`) is budgeted
/// 100.00 in 2028-02 against a 130.00 purchase.
fn car() -> Budget {
	let mut budget = book();
	budget.budget("2028-09", "general", 5_000);
	budget.budget("2028-02", "food", 10_000);
	budget.txn("car", "a", "2028-02-10", -13_000, Some("food"));
	budget
}

#[test]
fn p1_9_carryover_is_written_through_the_latest_created_month() {
	let mut budget = car();
	let sheet = budget.sheet(TODAY_P1);
	let without = sheet.category(ym("2028-03"), &cat("food")).unwrap().balance;
	assert_eq!(without, cents(0));
	assert_eq!(
		sheet.summary(ym("2028-03")).unwrap().last_month_overspent,
		cents(-3_000)
	);
	let writes = BudgetEditor::new(&budget.0, &sheet)
		.set_carryover(ym("2028-02"), &cat("food"), true)
		.unwrap();
	let months: Vec<String> = writes.cells.iter().map(|c| c.month.to_string()).collect();
	assert_eq!(months.len(), 11);
	assert_eq!(months.first().map(String::as_str), Some("2028-02"));
	assert_eq!(months.last().map(String::as_str), Some("2028-12"));
	assert!(writes.cells.iter().all(|c| c.carryover == Some(true)));
	writes.apply_to(&mut budget.0);

	let sheet = budget.sheet(TODAY_P1);
	for month in ["2028-03", "2028-06", "2028-12"] {
		assert_eq!(
			sheet.category(ym(month), &cat("food")).unwrap().balance,
			cents(-3_000),
			"{month}"
		);
	}
}

#[test]
fn p1_10_a_flag_does_not_cover_months_created_later() {
	let mut budget = car();
	let sheet = budget.sheet(TODAY_P1);
	BudgetEditor::new(&budget.0, &sheet)
		.set_carryover(ym("2028-02"), &cat("food"), true)
		.unwrap()
		.apply_to(&mut budget.0);
	budget.budget("2029-06", "general", 100);
	ends_at(&budget, "2029-09");
	let sheet = EnvelopeSheet::compute(&budget.0, day(TODAY_P1)).unwrap();
	let balance = |month: &str| sheet.category(ym(month), &cat("food")).unwrap().balance;
	assert_eq!(
		balance("2029-01"),
		cents(-3_000),
		"2028-12's flag carries in"
	);
	assert_eq!(balance("2029-02"), cents(0), "2029-01 has no flag row");
	assert!(
		!budget
			.0
			.budget_cells
			.contains_key(&(ym("2029-01"), cat("food")))
	);
}

#[test]
fn copy_to_the_end_of_the_year_reaches_every_created_month_of_that_year() {
	let budget = car();
	let sheet = budget.sheet(TODAY_P1);
	let writes = BudgetEditor::new(&budget.0, &sheet)
		.copy_until_year_end(ym("2028-02"), &cat("food"))
		.unwrap();
	let months: Vec<String> = writes.cells.iter().map(|c| c.month.to_string()).collect();
	assert_eq!(months.len(), 10, "2028-03 through 2028-12: {months:?}");

	let short = book();
	let sheet = short.sheet(TODAY_P1);
	let writes = BudgetEditor::new(&short.0, &sheet)
		.copy_until_year_end(ym("2028-02"), &cat("food"))
		.unwrap();
	assert_eq!(writes.cells.len(), 1, "only 2028-03 is created");
}

/// Fred's P1-11: with the Budget screen open, allocating past the end and
/// then turning on rollover reaches the months the allocation created, as
/// Actual 26.12's desktop does after re-asking for the bounds.
#[test]
fn p1_11_a_carryover_after_an_allocation_past_the_end_reaches_the_new_months() {
	let mut budget = book();
	budget.budget("2028-02", "food", 10_000);
	budget.txn("car", "a", "2028-02-10", -13_000, Some("food"));
	let mut sheet = budget.sheet(TODAY_P1);
	assert_eq!(sheet.months().last(), Some(&ym("2028-05")));

	let allocation = BudgetEditor::new(&budget.0, &sheet)
		.set_budget(ym("2028-09"), &cat("general"), cents(5_000))
		.unwrap();
	allocation.apply_to(&mut budget.0);
	sheet
		.apply(&budget.0, SheetChange::Month(ym("2028-09")))
		.unwrap();
	assert_eq!(sheet.months().last(), Some(&ym("2028-12")));

	let carryover = |budget: &Budget, sheet: &EnvelopeSheet| {
		BudgetEditor::new(&budget.0, sheet)
			.set_carryover(ym("2028-02"), &cat("food"), true)
			.unwrap()
	};
	let writes = carryover(&budget, &sheet);
	assert_eq!(writes.cells.len(), 11, "2028-02 through 2028-12");
	assert_eq!(writes.cells.last().unwrap().month, ym("2028-12"));
	writes.apply_to(&mut budget.0);
	sheet
		.apply(&budget.0, SheetChange::Month(ym("2028-02")))
		.unwrap();
	assert_eq!(
		sheet.category(ym("2028-03"), &cat("food")).unwrap().balance,
		cents(-3_000)
	);

	budget
		.0
		.budget_cells
		.remove(&(ym("2028-09"), cat("general")));
	sheet
		.apply(&budget.0, SheetChange::Month(ym("2028-09")))
		.unwrap();
	assert_eq!(
		sheet.months().last(),
		Some(&ym("2028-12")),
		"undoing the allocation doesn't shrink the range"
	);
	assert_eq!(carryover(&budget, &sheet).cells.len(), 11);
}
