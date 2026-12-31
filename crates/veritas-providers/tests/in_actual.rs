//! The `Veritas:` note lines and the bill names an Actual export fills in, as
//! docs/finance/import-export.md EXP-6.5 to EXP-6.7 and migration.md MIG-6.5
//! word them. Figures here are made up.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

use veritas_domain::AccountRate;
use veritas_domain::*;
use veritas_providers::{note_lines, schedule_names};

const NO_META: CategoryMeta = CategoryMeta {
	kind: None,
	tax_bucket: None,
	archived_on: None,
};

fn envelope(id: &str) -> Category {
	Category {
		id: CategoryId::new(id),
		name: id.to_owned(),
		is_income: false,
		group: CategoryGroupId::new("group"),
		sort_order: 0.0,
		hidden: false,
		tombstone: false,
	}
}

fn with_envelope() -> BudgetData {
	let mut data = BudgetData::empty(BudgetType::Envelope);
	data.categories
		.insert(CategoryId::new("trip"), envelope("trip"));
	data
}

fn goal(target_date: Option<CivilDate>) -> Goal {
	Goal {
		id: GoalId::new("goal"),
		category: CategoryId::new("trip"),
		target: Money::from_minor(500_000),
		target_date,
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

fn june() -> Option<CivilDate> {
	CivilDate::new(2028, 6, 15).ok()
}

fn line(data: &BudgetData, note: &str) -> Option<String> {
	note_lines(data, CivilDate::new(2026, 12, 23).unwrap())
		.get(note)
		.cloned()
}

/// Data with the goal, and what Actual already has about it.
fn with_goal(goal: Goal, note: Option<&str>, cells: &[(&str, bool, i64)]) -> BudgetData {
	let mut data = with_envelope();
	data.goals.insert(goal.id.clone(), goal);
	if let Some(note) = note {
		data.notes.insert("trip".to_owned(), Some(note.to_owned()));
	}
	for (month, long_goal, amount) in cells {
		let month = YearMonth::parse(month).unwrap();
		let category = CategoryId::new("trip");
		data.budget_cells.insert(
			(month, category.clone()),
			BudgetCell {
				month,
				category,
				budgeted: Money::ZERO,
				carryover: false,
				goal: Some(Money::from_minor(*amount)),
				long_goal: *long_goal,
			},
		);
	}
	data
}

#[test]
fn goal_words_depend_on_what_actual_already_shows_exp_6_6() {
	let shown = Some("#goal 5000");
	for (date, note, cells, expected) in [
		(
			june(),
			None,
			&[][..],
			Some("Veritas: goal of 5000.00 by June 2028"),
		),
		(None, None, &[], Some("Veritas: goal of 5000.00")),
		(june(), shown, &[], Some("Veritas: goal date June 2028")),
		(None, shown, &[], None),
		(
			None,
			Some("#goal 4000"),
			&[],
			Some("Veritas: goal of 5000.00"),
		),
		(
			None,
			Some("#goal 5000\n#goal 5000"),
			&[],
			Some("Veritas: goal of 5000.00"),
		),
		(
			None,
			Some("#goal soon"),
			&[("2026-10", true, 500_000)],
			Some("Veritas: goal of 5000.00"),
		),
		(
			None,
			None,
			&[("2026-09", true, 1), ("2026-10", true, 500_000)],
			None,
		),
		(
			None,
			None,
			&[("2026-09", true, 500_000), ("2026-10", true, 1)],
			Some("Veritas: goal of 5000.00"),
		),
		(
			None,
			None,
			&[("2026-10", false, 500_000)],
			Some("Veritas: goal of 5000.00"),
		),
	] {
		let data = with_goal(goal(date), note, cells);
		assert_eq!(
			line(&data, "trip").as_deref(),
			expected,
			"{note:?} {cells:?}"
		);
	}
	let reached = Goal {
		status: GoalStatus::Reached,
		..goal(None)
	};
	assert!(line(&with_goal(reached, None, &[]), "trip").is_some());
	let closed = Goal {
		status: GoalStatus::Closed,
		..goal(june())
	};
	assert_eq!(line(&with_goal(closed, None, &[]), "trip"), None);
}

#[test]
fn only_live_envelopes_get_a_line_and_only_for_known_words_exp_6_5() {
	let with_meta = |category: Category, meta: CategoryMeta| {
		let mut data = with_envelope();
		data.category_meta.insert(category.id.clone(), meta);
		data.categories.insert(category.id.clone(), category);
		line(&data, "trip")
	};
	let kind = |kind| CategoryMeta {
		kind: Some(kind),
		..NO_META
	};
	let bucket = |bucket: &str| CategoryMeta {
		tax_bucket: Some(bucket.to_owned()),
		..NO_META
	};
	let hidden = Category {
		hidden: true,
		..envelope("trip")
	};
	let deleted = Category {
		tombstone: true,
		..envelope("trip")
	};
	let income = Category {
		is_income: true,
		..envelope("trip")
	};
	for (category, meta, expected) in [
		(
			envelope("trip"),
			kind(CategoryKind::Savings),
			Some("Veritas: savings"),
		),
		(
			hidden,
			kind(CategoryKind::DebtPrincipal),
			Some("Veritas: debt paydown"),
		),
		(envelope("trip"), kind(CategoryKind::Expense), None),
		(income, kind(CategoryKind::Savings), None),
		(deleted, kind(CategoryKind::Savings), None),
		(
			envelope("trip"),
			bucket("hsa"),
			Some("Veritas: tax bucket HSA contributions"),
		),
		(envelope("trip"), bucket("a_later_one"), None),
		(
			envelope("trip"),
			CategoryMeta {
				kind: Some(CategoryKind::Savings),
				..bucket("education")
			},
			Some("Veritas: savings; tax bucket Education"),
		),
	] {
		assert_eq!(
			with_meta(category.clone(), meta.clone()).as_deref(),
			expected,
			"{category:?} {meta:?}"
		);
	}
}

fn loan(off_budget: bool, tombstone: bool) -> Account {
	Account {
		id: AccountId::new("loan"),
		name: "Car".to_owned(),
		off_budget,
		closed: false,
		group: None,
		sort_order: 0.0,
		tombstone,
		last_reconciled: None,
	}
}

#[test]
fn loan_words_are_the_parts_that_are_set_exp_6_7() {
	let at = |rate_e8, account: Account, meta: AccountMeta| {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		data.accounts.insert(account.id.clone(), account);
		data.account_meta.insert(AccountId::new("loan"), meta);
		let rate = AccountRate::first(AccountId::new("loan"), rate_e8);
		data.account_rates.insert(rate.key(), rate);
		line(&data, "account-loan")
	};
	let words = |account, meta| at(6_250_000, account, meta);
	let all = AccountMeta {
		kind: Some(AccountKind::Liability),
		loan_payment: Some(Money::from_minor(41_000)),
		loan_payment_day: Some(5),
		lender: Some(" Harbor Bank ".to_owned()),
		..Default::default()
	};
	assert_eq!(
		words(loan(true, false), all.clone()).as_deref(),
		Some("Veritas: loan, rate 6.25%, lender Harbor Bank, payment 410.00, payment day 5")
	);
	for lender in ["Bank #1", "Harbor\nBank"] {
		let meta = AccountMeta {
			lender: Some(lender.to_owned()),
			..all.clone()
		};
		assert_eq!(
			at(50_000, loan(true, false), meta).as_deref(),
			Some("Veritas: loan, rate 0.05%, payment 410.00, payment day 5"),
			"{lender:?}"
		);
	}
	let asset = AccountMeta {
		kind: Some(AccountKind::Asset),
		..all.clone()
	};
	assert_eq!(words(loan(true, false), asset), None);
	assert_eq!(words(loan(false, false), all.clone()), None);
	assert_eq!(words(loan(true, true), all), None);
	assert_eq!(words(loan(true, false), AccountMeta::default()), None);
}

fn schedules(rows: &[(&str, Option<&str>, Option<&str>)]) -> BudgetData {
	let mut data = with_envelope();
	for (id, name, shown) in rows {
		let id = ScheduleId::new(*id);
		data.schedules.insert(
			id.clone(),
			Schedule {
				id: id.clone(),
				name: name.map(str::to_owned),
				rule: RuleId::new("rule"),
				posts_transaction: false,
				completed: false,
				next_date: None,
				tombstone: false,
			},
		);
		data.schedule_meta.insert(
			id,
			ScheduleMeta {
				display_name: shown.map(str::to_owned),
				..Default::default()
			},
		);
	}
	data
}

fn filled(data: &BudgetData) -> Vec<(String, String)> {
	schedule_names(data)
		.filled
		.into_iter()
		.map(|(id, name)| (id.to_string(), name))
		.collect()
}

#[test]
fn a_bill_name_fills_only_an_empty_one_nobody_else_has_mig_6_5() {
	let data = schedules(&[
		("a", None, Some(" Rent ")),
		("b", Some("Water bill"), Some("Water")),
		("c", None, Some("  ")),
		("d", None, None),
		("e", None, Some("Gym")),
		("f", Some(" Gym"), None),
		("g", None, Some("Phone")),
		("h", None, Some("Phone")),
	]);
	assert_eq!(filled(&data), [("a".to_owned(), "Rent".to_owned())]);
	assert_eq!(
		schedule_names(&data).kept_back,
		["e", "g", "h"].map(ScheduleId::new).into()
	);

	let mut deleted = data;
	for id in ["f", "h"] {
		deleted
			.schedules
			.get_mut(&ScheduleId::new(id))
			.unwrap()
			.tombstone = true;
	}
	assert_eq!(
		filled(&deleted).len(),
		3,
		"a deleted schedule frees its name"
	);
}

#[test]
fn a_name_a_template_asks_for_stays_out_mig_6_5() {
	let bills = || schedules(&[("a", None, Some("Rent"))]);
	let mut in_note = bills();
	in_note.notes.insert(
		"trip".to_owned(),
		Some("Pay on time\n#template-2 schedule full Rent".to_owned()),
	);
	let mut stored = bills();
	stored.category_templates.insert(
		CategoryId::new("trip"),
		CategoryTemplates {
			goal_def: Some(r#"[{"type":"schedule","name":"Rent","full":false}]"#.to_owned()),
			..Default::default()
		},
	);
	for data in [in_note, stored] {
		assert_eq!(filled(&data), []);
		assert_eq!(schedule_names(&data).kept_back.len(), 1);
	}
	let mut unrelated = bills();
	unrelated.notes.insert(
		"trip".to_owned(),
		Some("Rent goes here\n#template schedule Water".to_owned()),
	);
	assert_eq!(filled(&unrelated).len(), 1);
}
