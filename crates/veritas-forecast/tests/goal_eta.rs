//! R-FC-4 / R-GOAL-1 goal ETAs (FC-6, DEBT-8.1).

#![allow(clippy::unwrap_used, clippy::panic)]

mod support;

use support::*;
use veritas_domain::{CategoryId, GoalId, Scenario, ScenarioChange};
use veritas_engine::EnvelopeSheet;
use veritas_forecast::{Certainty, EtaStatus, Reach, ScheduleAmount, goal_eta, goal_etas};
use veritas_rules::{Ledger, LinkedRows};

#[test]
fn fc_2_an_approximate_bill_uses_the_median_of_its_payments() {
	let mut book = Book::household();
	for (month, amount) in [
		("2026-07", -9000),
		("2026-08", -9100),
		("2026-09", -9000),
		("2026-10", -9100),
		("2026-11", -9000),
		("2026-12", -9100),
	] {
		book.spend("Electric", &format!("{month}-02"), amount)
			.bill("Electric");
	}
	let (amount, certainty) = ScheduleAmount::IsApprox(cents(-8500))
		.per_occurrence(
			&book.budget,
			&Ledger::new(
				&book.budget,
				&LinkedRows::new(&book.budget),
				&veritas_domain::ScheduleId::new("Electric"),
			),
			&veritas_domain::ScheduleId::new("Electric"),
		)
		.unwrap();
	assert_eq!((amount, certainty), (cents(-9050), Certainty::Estimate));
}

fn laptop_book(contributions: &[(&str, i64)]) -> Book {
	let mut book = Book::household();
	book.category("New laptop", "Goals");
	book.goal("laptop", "New laptop", 150000, Some("2027-06-15"));
	for (month, amount) in contributions {
		book.budgeted(month, "New laptop", *amount);
	}
	book
}

fn eta(book: &Book, available: i64, scenario: Option<&Scenario>) -> veritas_forecast::GoalEta {
	goal_eta(
		&book.budget,
		&GoalId::new("laptop"),
		ym("2027-01"),
		cents(available),
		scenario,
	)
	.unwrap()
}

#[test]
fn fc_6_e_1_eta_from_the_median_pace() {
	let book = laptop_book(&[("2026-10", 25000), ("2026-11", 25000), ("2026-12", 20000)]);
	let result = eta(&book, 112000, None);
	assert_eq!(result.remaining, cents(38000));
	assert_eq!(result.pace.unwrap().0, cents(25000));
	assert!(matches!(result.status, EtaStatus::Eta { month, .. } if month == ym("2027-03")));
	assert_eq!(result.on_track, Some(true));
}

#[test]
fn fc_6_e_2_range_from_optimistic_to_pessimistic() {
	let book = laptop_book(&[("2026-10", 30000), ("2026-11", 20000), ("2026-12", 10000)]);
	let result = eta(&book, 112000, None);
	assert_eq!(
		result.status,
		EtaStatus::Eta {
			month: ym("2027-03"),
			optimistic: ym("2027-03"),
			pessimistic: Reach::At(ym("2027-05")),
		}
	);
	assert_eq!(
		result.text(),
		"Around March 2027, somewhere between March 2027 and May 2027"
	);
}

#[test]
fn fc_6_e_19_a_range_of_one_month_is_one_month() {
	let book = laptop_book(&[("2026-10", 20000), ("2026-11", 20000), ("2026-12", 20000)]);
	assert_eq!(eta(&book, 112000, None).text(), "Around March 2027");
}

#[test]
fn fc_6_e_3_nothing_being_added() {
	let book = laptop_book(&[("2026-10", 0), ("2026-11", 0), ("2026-12", 0)]);
	let result = eta(&book, 112000, None);
	assert_eq!(result.status, EtaStatus::NotAdding);
	assert_eq!(
		result.text(),
		"Nothing is being added, so there's no date yet"
	);
}

#[test]
fn fc_6_e_4_reached() {
	let book = laptop_book(&[("2026-12", 25000)]);
	let result = eta(&book, 150000, None);
	assert_eq!(result.text(), "Reached");
}

#[test]
fn fc_6_e_5_one_month_of_history() {
	let book = laptop_book(&[("2026-12", 25000)]);
	let result = eta(&book, 112000, None);
	assert_eq!(
		result.pace,
		Some((cents(25000), cents(25000), cents(25000)))
	);
	assert_eq!(result.history_label(), "1 month of history");
}

#[test]
fn fc_6_e_6_agrees_with_debt_8_1() {
	let book = laptop_book(&[("2026-12", 25000), ("2027-01", 25000)]);
	let result = eta(&book, 25000, None);
	assert_eq!(result.remaining, cents(125000));
	assert!(matches!(result.status, EtaStatus::Eta { month, .. } if month == ym("2027-06")));
	assert_eq!(result.on_track, Some(true));
}

#[test]
fn fc_6_no_history_and_slowest_pace() {
	let book = laptop_book(&[]);
	assert_eq!(eta(&book, 0, None).text(), "Too soon to say when");
	let stalled = laptop_book(&[("2026-10", 30000), ("2026-11", 20000), ("2026-12", 0)]);
	let result = eta(&stalled, 112000, None);
	assert_eq!(
		result.text(),
		"Around March 2027, but never at the slowest pace"
	);
}

#[test]
fn fc_6_off_track_when_the_eta_passes_the_target() {
	let book = laptop_book(&[("2026-12", 10000)]);
	let result = eta(&book, 0, None);
	assert!(matches!(result.status, EtaStatus::Eta { month, .. } if month == ym("2028-04")));
	assert_eq!(result.on_track, Some(false));
}

#[test]
fn r_fc_2_goal_contribution_scenario_moves_the_eta() {
	let book = laptop_book(&[("2026-12", 10000)]);
	let bounded = scenario(
		"Bonus",
		vec![ScenarioChange::GoalContribution {
			goal: GoalId::new("laptop"),
			amount: cents(40000),
			start_month: ym("2027-02"),
			end_month: Some(ym("2027-03")),
		}],
	);
	let result = eta(&book, 0, Some(&bounded));
	assert!(matches!(result.status, EtaStatus::Eta { month, .. } if month == ym("2027-08")));

	let open = scenario(
		"Steady",
		vec![ScenarioChange::GoalContribution {
			goal: GoalId::new("laptop"),
			amount: cents(15000),
			start_month: ym("2027-02"),
			end_month: None,
		}],
	);
	let result = eta(&book, 0, Some(&open));
	assert!(matches!(result.status, EtaStatus::Eta { month, .. } if month == ym("2027-07")));
}

#[test]
fn fc_6_a_pace_slower_than_100_years_has_no_eta() {
	let book = laptop_book(&[("2026-12", 1)]);
	let result = eta(&book, 0, None);
	assert_eq!(result.status, EtaStatus::TooSlow, "FC-6 cap");
	assert_eq!(result.text(), "More than 100 years away at this pace");
}

#[test]
fn fc_6_five_dollars_a_month_toward_ten_thousand_is_past_the_cap_not_nothing() {
	let mut book = Book::household();
	book.category("Boat", "Goals");
	book.goal("laptop", "Boat", 1_000_000, None);
	for month in ["2026-10", "2026-11", "2026-12"] {
		book.budgeted(month, "Boat", 500);
	}
	let result = eta(&book, 0, None);
	assert_eq!(result.pace.unwrap().0, cents(500));
	assert_eq!(result.status, EtaStatus::TooSlow);
	assert_eq!(result.text(), "More than 100 years away at this pace");
}

#[test]
fn fc_6_a_slowest_pace_past_the_cap_is_not_never() {
	let book = laptop_book(&[("2026-10", 30000), ("2026-11", 20000), ("2026-12", 1)]);
	let result = eta(&book, 112000, None);
	assert!(matches!(
		result.status,
		EtaStatus::Eta { month, pessimistic: Reach::TooSlow, .. } if month == ym("2027-03")
	));
	assert_eq!(
		result.text(),
		"Around March 2027, but more than 100 years away at the slowest pace"
	);
}

#[test]
fn fc_6_a_contribution_ending_past_100_years_is_capped() {
	let book = laptop_book(&[("2026-12", 0)]);
	let long = scenario(
		"Drip",
		vec![ScenarioChange::GoalContribution {
			goal: GoalId::new("laptop"),
			amount: cents(100),
			start_month: ym("2027-02"),
			end_month: Some(ym("2200-01")),
		}],
	);
	assert_eq!(
		eta(&book, 0, Some(&long)).status,
		EtaStatus::TooSlow,
		"FC-6 cap: the what-if still adds 100 a month"
	);
}

#[test]
fn fc_6_e_8_a_gap_inside_the_history_counts_as_zero() {
	let book = laptop_book(&[("2026-10", 25000), ("2026-12", 20000)]);
	let result = eta(&book, 112000, None);
	assert_eq!(result.pace, Some((cents(20000), cents(25000), cents(0))));
	assert_eq!(
		result.text(),
		"Around March 2027, but never at the slowest pace"
	);
}

#[test]
fn fc_6_e_9_and_e_10_history_starts_at_the_first_cell() {
	let book = laptop_book(&[("2026-12", 25000)]);
	assert_eq!(eta(&book, 112000, None).history_months, 1, "E-9");
	let this_month = laptop_book(&[("2027-01", 25000)]);
	assert_eq!(
		eta(&this_month, 25000, None).text(),
		"Too soon to say when",
		"E-10"
	);
	assert_eq!(eta(&this_month, 150000, None).text(), "Reached", "E-10");
}

#[test]
fn fc_6_goal_etas_read_available_from_the_sheet() {
	let mut book = laptop_book(&[
		("2026-10", 25000),
		("2026-11", 25000),
		("2026-12", 20000),
		("2027-01", 42000),
	]);
	book.category("Old goal", "Goals");
	book.goal("old", "Old goal", 1000, None).status = veritas_domain::GoalStatus::Closed;
	let today = date("2027-01-20");
	let sheet = EnvelopeSheet::compute(&book.budget, today).unwrap();
	let etas = goal_etas(&book.budget, &sheet, today, None).unwrap();
	assert_eq!(etas.len(), 1);
	assert_eq!(etas[0].remaining, cents(38000));
	assert!(
		matches!(etas[0].status, EtaStatus::Eta { month, .. } if month == ym("2027-03")),
		"E-1"
	);
}

#[test]
fn goal_etas_are_in_budget_order() {
	let mut book = Book::household();
	for (id, category, order) in [
		("a", "Third", 3.0),
		("b", "First", 1.0),
		("c", "Second", 2.0),
	] {
		book.category(category, "Goals");
		let row = book.budget.categories.get_mut(&CategoryId::new(category));
		row.unwrap().sort_order = order;
		book.goal(id, category, 1000, None);
	}
	let today = date("2027-01-20");
	let sheet = EnvelopeSheet::compute(&book.budget, today).unwrap();
	let etas = goal_etas(&book.budget, &sheet, today, None).unwrap();
	let ids: Vec<&str> = etas.iter().map(|eta| eta.goal.as_str()).collect();
	assert_eq!(ids, ["b", "c", "a"]);
}

#[test]
fn goal_10_a_spent_goal_is_not_nagged() {
	let mut book = laptop_book(&[("2026-12", 25000)]);
	book.budgeted("2027-02", "New laptop", 4000);
	book.goal("laptop", "New laptop", 150000, Some("2027-06-15"))
		.status = veritas_domain::GoalStatus::Reached;
	let spent = eta(&book, 2000, None);
	assert_eq!(spent.status, EtaStatus::Spent);
	assert_eq!(spent.text(), "Reached and spent");
	assert_eq!(eta(&book, 150000, None).text(), "Reached");
}
