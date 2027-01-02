//! docs/finance/migration.md MIG-8's worked examples, on budgets built by
//! hand. Today is 2026-11-22 unless an example says otherwise.

use veritas_domain::{
	Account, AccountId, AccountKind, AccountMeta, BudgetCell, BudgetData, BudgetType, Category,
	CategoryGroup, CategoryGroupId, CategoryId, CategoryKind, CivilDate, CustomReportId,
	CustomReportRow, DashboardPage, DashboardPageId, Money, Payee, PayeeId, Row, Rule, RuleId,
	RuleStage, Schedule, ScheduleId, SplitRole, Transaction, TransactionId, Widget, WidgetId,
	YearMonth,
};
use veritas_engine::EnvelopeSheet;
use veritas_reports::classify;

use super::*;

fn day(text: &str) -> CivilDate {
	CivilDate::from(chrono::NaiveDate::parse_from_str(text, "%Y-%m-%d").unwrap())
}

fn month(text: &str) -> YearMonth {
	YearMonth::parse(text).unwrap()
}

fn key(name: &str) -> String {
	name.trim()
		.to_lowercase()
		.split_whitespace()
		.map(|word| {
			word.strip_suffix('s')
				.filter(|_| word.len() > 3)
				.unwrap_or(word)
				.to_owned()
		})
		.collect::<Vec<_>>()
		.join(" ")
}

struct Budget {
	data: BudgetData,
	next: u32,
}

impl Budget {
	fn new() -> Budget {
		let mut budget = Budget {
			data: BudgetData::empty(BudgetType::Envelope),
			next: 0,
		};
		budget.group("income", "Income", true, 99.0);
		budget.category("salary", "Salary", "income", 1.0);
		budget
	}

	fn id(&mut self) -> String {
		self.next += 1;
		format!("t{:04}", self.next)
	}

	fn account(&mut self, id: &str, name: &str, off_budget: bool) {
		let account = AccountId::new(id);
		self.data.accounts.insert(
			account.clone(),
			Account {
				id: account.clone(),
				name: name.to_owned(),
				off_budget,
				closed: false,
				group: None,
				sort_order: self.data.accounts.len() as f64,
				tombstone: false,
				last_reconciled: None,
			},
		);
		let payee = PayeeId::new(format!("to-{id}"));
		self.data.payees.insert(
			payee.clone(),
			Payee {
				id: payee.clone(),
				name: String::new(),
				transfer_account: Some(account),
				favorite: false,
				learn_categories: false,
				tombstone: false,
			},
		);
		self.data.payee_mapping.insert(payee.clone(), payee);
	}

	fn payee(&mut self, id: &str, name: &str) {
		let payee = PayeeId::new(id);
		self.data.payees.insert(
			payee.clone(),
			Payee {
				id: payee.clone(),
				name: name.to_owned(),
				transfer_account: None,
				favorite: false,
				learn_categories: false,
				tombstone: false,
			},
		);
		self.data.payee_mapping.insert(payee.clone(), payee);
	}

	fn group(&mut self, id: &str, name: &str, is_income: bool, sort_order: f64) {
		let group = CategoryGroupId::new(id);
		self.data.category_groups.insert(
			group.clone(),
			CategoryGroup {
				id: group,
				name: name.to_owned(),
				is_income,
				hidden: false,
				sort_order,
				tombstone: false,
			},
		);
	}

	fn category(&mut self, id: &str, name: &str, group: &str, sort_order: f64) {
		let category = CategoryId::new(id);
		let is_income = self
			.data
			.category_groups
			.get(&CategoryGroupId::new(group))
			.is_some_and(|group| group.is_income);
		self.data.categories.insert(
			category.clone(),
			Category {
				id: category.clone(),
				name: name.to_owned(),
				group: CategoryGroupId::new(group),
				is_income,
				hidden: false,
				sort_order,
				tombstone: false,
			},
		);
		self.data
			.category_mapping
			.insert(category.clone(), category);
	}

	fn row(
		&mut self,
		account: &str,
		date: &str,
		amount: i64,
		category: Option<&str>,
		payee: Option<&str>,
	) -> TransactionId {
		let id = TransactionId::new(self.id());
		self.data.transactions.insert(
			id.clone(),
			Transaction {
				id: id.clone(),
				account: AccountId::new(account),
				date: day(date),
				amount: Money::from_minor(amount),
				payee: payee.map(PayeeId::new),
				imported_payee: None,
				category: category.map(CategoryId::new),
				notes: None,
				cleared: true,
				reconciled: false,
				split: SplitRole::None,
				transfer: None,
				schedule: None,
				starting_balance: false,
				sort_order: 0.0,
				tombstone: false,
				split_error: None,
			},
		);
		id
	}

	fn opening(&mut self, account: &str, amount: i64) {
		let id = self.row(account, "2025-08-01", amount, None, None);
		if let Some(row) = self.data.transactions.get_mut(&id) {
			row.starting_balance = true;
		}
	}

	/// An on-budget payment into an off-budget account, both legs.
	fn transfer(&mut self, from: &str, to: &str, category: &str, date: &str, amount: i64) {
		let out = self.row(
			from,
			date,
			-amount,
			Some(category),
			Some(&format!("to-{to}")),
		);
		let back = self.row(to, date, amount, None, Some(&format!("to-{from}")));
		if let Some(row) = self.data.transactions.get_mut(&out) {
			row.transfer = Some(back.clone());
		}
		if let Some(row) = self.data.transactions.get_mut(&back) {
			row.transfer = Some(out);
		}
	}

	fn budget(&mut self, category: &str, at: &str, amount: i64) {
		let key = (month(at), CategoryId::new(category));
		self.data.budget_cells.insert(
			key,
			BudgetCell {
				month: month(at),
				category: CategoryId::new(category),
				budgeted: Money::from_minor(amount),
				carryover: false,
				goal: None,
				long_goal: false,
			},
		);
	}

	fn note(&mut self, category: &str, text: &str) {
		self.data
			.notes
			.insert(category.to_owned(), Some(text.to_owned()));
	}

	fn suggestions(&self, today: &str) -> Vec<Suggestion> {
		let sheet = EnvelopeSheet::compute(&self.data, day(today)).unwrap();
		let classification = classify(&self.data);
		let inputs = Inputs {
			data: &self.data,
			sheet: &sheet,
			classification: &classification,
			today: day(today),
			name_key: &key,
		};
		suggestions(&inputs).unwrap()
	}

	fn apply(&self, today: &str, selection: &Selection) -> Result<Vec<Row>, CoreError> {
		let sheet = EnvelopeSheet::compute(&self.data, day(today)).unwrap();
		let classification = classify(&self.data);
		let inputs = Inputs {
			data: &self.data,
			sheet: &sheet,
			classification: &classification,
			today: day(today),
			name_key: &key,
		};
		apply(&inputs, &self.data, selection)
	}

	fn revert(
		&self,
		today: &str,
		key: &str,
		group: Option<&CategoryGroupId>,
		confirmed: bool,
	) -> RevertPlan {
		let sheet = EnvelopeSheet::compute(&self.data, day(today)).unwrap();
		let classification = classify(&self.data);
		let inputs = Inputs {
			data: &self.data,
			sheet: &sheet,
			classification: &classification,
			today: day(today),
			name_key: &key_fn,
		};
		revert(&inputs, key, group, confirmed).unwrap()
	}

	fn try_revert(&self, today: &str, key: &str) -> Result<RevertPlan, CoreError> {
		let sheet = EnvelopeSheet::compute(&self.data, day(today)).unwrap();
		let classification = classify(&self.data);
		let inputs = Inputs {
			data: &self.data,
			sheet: &sheet,
			classification: &classification,
			today: day(today),
			name_key: &key_fn,
		};
		revert(&inputs, key, None, false)
	}

	fn preview(&self, today: &str, selection: &Selection) -> Vec<Suggestion> {
		let sheet = EnvelopeSheet::compute(&self.data, day(today)).unwrap();
		let classification = classify(&self.data);
		let inputs = Inputs {
			data: &self.data,
			sheet: &sheet,
			classification: &classification,
			today: day(today),
			name_key: &key_fn,
		};
		preview(&inputs, selection).unwrap()
	}

	fn commit(&mut self, rows: &[Row]) {
		self.data = crate::writes::applied(&self.data, rows);
	}
}

fn key_fn(name: &str) -> String {
	key(name)
}

const TODAY: &str = "2026-11-22";

fn why(suggestion: &Suggestion) -> Vec<String> {
	suggestion
		.signals
		.iter()
		.map(|signal| signal.text.clone())
		.collect()
}

fn find<'a>(all: &'a [Suggestion], wanted: &str) -> Option<&'a Suggestion> {
	all.iter().find(|suggestion| suggestion.key == wanted)
}

fn tick(keys: &[&str]) -> Selection {
	Selection {
		items: keys
			.iter()
			.map(|key| Selected {
				key: (*key).to_owned(),
				edits: Edits::default(),
			})
			.collect(),
		consent_show_goals_group: false,
		account_types: Vec::new(),
	}
}

// (a) MIG-3

fn net_worth_budget() -> Budget {
	let mut budget = Budget::new();
	budget.account("checking", "Checking", false);
	budget.account("savings", "Savings", false);
	budget.account("visa", "Visa", false);
	budget.account("loan", "Car Loan", true);
	budget.account("brokerage", "Brokerage", true);
	budget.opening("checking", 200_000);
	budget.opening("savings", 500_000);
	budget.opening("visa", -30_000);
	budget.opening("loan", -980_000);
	budget.opening("brokerage", 1_000_000);
	let page = DashboardPageId::new("page");
	budget.data.dashboard_pages.insert(
		page.clone(),
		DashboardPage {
			id: page.clone(),
			name: Some("Overview".to_owned()),
			tombstone: false,
			sort_order: 16384.0,
		},
	);
	let report = CustomReportId::new("report");
	budget
		.data
		.custom_reports
		.insert(report.clone(), net_worth_report(&report));
	let widget = WidgetId::new("widget");
	budget.data.widgets.insert(
		widget.clone(),
		Widget {
			id: widget,
			kind: Some("custom-report".to_owned()),
			width: Some(4),
			height: Some(2),
			x: Some(0),
			y: Some(0),
			meta: Some("{\"id\":\"report\"}".to_owned()),
			page: Some(page),
			tombstone: false,
		},
	);
	budget
}

fn net_worth_report(id: &CustomReportId) -> CustomReportRow {
	CustomReportRow {
		id: id.clone(),
		name: Some("Net worth".to_owned()),
		start_date: Some("2025-08-01".to_owned()),
		end_date: Some("2026-11-22".to_owned()),
		date_static: Some(0),
		date_range: Some("All time".to_owned()),
		mode: Some("total".to_owned()),
		group_by: Some("Account".to_owned()),
		balance_type: Some("Net".to_owned()),
		show_empty: Some(0),
		show_offbudget: Some(1),
		show_hidden: Some(0),
		show_uncategorized: Some(1),
		selected_categories: None,
		graph_type: Some("TableGraph".to_owned()),
		conditions: Some("[]".to_owned()),
		conditions_op: Some("and".to_owned()),
		metadata: None,
		interval: Some("Monthly".to_owned()),
		color_scheme: None,
		tombstone: false,
		include_current: Some(0),
		sort_by: Some("desc".to_owned()),
		trim_intervals: Some(0),
		show_trend_lines: Some(0),
	}
}

fn edit_report(budget: &mut Budget, edit: impl FnOnce(&mut CustomReportRow)) {
	if let Some(row) = budget
		.data
		.custom_reports
		.get_mut(&CustomReportId::new("report"))
	{
		edit(row);
	}
}

#[test]
fn example_1_an_equivalent_live_net_worth_report_is_pre_ticked() {
	let budget = net_worth_budget();
	let all = budget.suggestions(TODAY);
	let report = find(&all, "report:widget").expect("suggested");
	assert_eq!(report.confidence, Confidence::PreTicked);
	let equal = report
		.signals
		.iter()
		.find(|signal| signal.code == "equal")
		.unwrap();
	assert!(equal.figures.iter().all(|figure| figure.value == 690_000));
	assert_eq!(report.found_in, "Your report \"Net worth\"");
	assert!(!report.fixed_dates);
	let rows = budget.apply(TODAY, &tick(&["report:widget"])).unwrap();
	assert!(
		matches!(&rows[0], Row::WidgetOverride(row) if row.value.as_ref().is_some_and(|value| value.native_type == "net-worth-card"))
	);
	assert!(
		rows.iter()
			.all(|row| !matches!(row, Row::CustomReport(_) | Row::Widget(_))),
		"Actual's rows are untouched"
	);
}

#[test]
fn example_2_a_report_that_differs_by_a_cent_is_not_suggested() {
	let mut budget = net_worth_budget();
	edit_report(&mut budget, |row| row.show_offbudget = Some(0));
	assert!(find(&budget.suggestions(TODAY), "report:widget").is_none());
	let mut budget = net_worth_budget();
	edit_report(&mut budget, |row| row.show_uncategorized = Some(0));
	budget.row("checking", "2026-10-03", -5_000, None, None);
	assert!(find(&budget.suggestions(TODAY), "report:widget").is_none());
}

#[test]
fn example_3_a_static_range_is_shown_unticked() {
	let mut budget = net_worth_budget();
	edit_report(&mut budget, |row| {
		row.date_static = Some(1);
		row.start_date = Some("2025-08-01".to_owned());
		row.end_date = Some("2026-06-30".to_owned());
	});
	let all = budget.suggestions(TODAY);
	assert_eq!(
		find(&all, "report:widget").map(|s| (s.confidence, s.fixed_dates)),
		Some((Confidence::Shown, true))
	);
	assert_eq!(
		find(&all, "report:widget").map(why),
		Some(vec![
			"It matches your net worth to the cent, account by account, on 3 dates.".to_owned()
		])
	);
}

#[test]
fn example_4_a_report_changed_in_actual_shows_again() {
	let mut budget = net_worth_budget();
	let rows = budget.apply(TODAY, &tick(&["report:widget"])).unwrap();
	budget.commit(&rows);
	let widget = WidgetId::new("widget");
	assert!(matches!(
		override_state(&budget.data, &widget),
		OverrideState::Active(_)
	));
	assert!(overridden_reports(&budget.data).contains(&CustomReportId::new("report")));
	edit_report(&mut budget, |row| {
		row.conditions =
			Some("[{\"field\":\"account\",\"op\":\"is\",\"value\":\"checking\"}]".to_owned());
	});
	assert_eq!(override_state(&budget.data, &widget), OverrideState::Stale);
	assert!(overridden_reports(&budget.data).is_empty());
	assert!(
		budget.data.widget_overrides.contains_key(&widget),
		"the stale row is kept"
	);
}

#[test]
fn renaming_or_moving_a_report_keeps_the_fingerprint() {
	let budget = net_worth_budget();
	let report = budget.data.custom_reports[&CustomReportId::new("report")].clone();
	let widget = budget.data.widgets[&WidgetId::new("widget")].clone();
	let before = fingerprint(&report, &widget);
	let renamed = CustomReportRow {
		name: Some("Everything".to_owned()),
		graph_type: Some("BarGraph".to_owned()),
		..report.clone()
	};
	let moved = Widget {
		x: Some(6),
		width: Some(8),
		meta: Some("{ \"id\" : \"report\" }".to_owned()),
		..widget.clone()
	};
	assert_eq!(fingerprint(&renamed, &moved), before);
	let narrowed = CustomReportRow {
		show_offbudget: Some(0),
		..report
	};
	assert_ne!(fingerprint(&narrowed, &widget), before);
}

#[test]
fn example_24_a_closed_account_the_report_leaves_out_fails_an_earlier_date() {
	let mut budget = net_worth_budget();
	budget.account("old", "Old savings", false);
	budget.row("old", "2026-09-01", 5_000, None, None);
	budget.row("old", "2026-10-31", -5_000, None, None);
	if let Some(account) = budget.data.accounts.get_mut(&AccountId::new("old")) {
		account.closed = true;
	}
	let all = budget.suggestions(TODAY);
	let report = find(&all, "report:widget");
	if let Some(report) = report {
		assert!(
			report.signals.iter().any(|signal| signal.code == "equal"),
			"suggested only when the report counts the closed account too"
		);
	}
}

// (b) MIG-4

fn goal_budget() -> Budget {
	let mut budget = Budget::new();
	budget.account("checking", "Checking", false);
	budget.opening("checking", 1_000_000);
	budget.group("everyday", "Everyday", false, 1.0);
	budget.category("groceries", "Groceries", "everyday", 1.0);
	budget.category("vacation", "Vacation", "everyday", 2.0);
	budget.category("gas", "Gas", "everyday", 3.0);
	budget.row("checking", "2026-11-03", 400_000, Some("salary"), None);
	budget
}

#[test]
fn example_5_a_template_with_a_date_is_pre_ticked() {
	let mut budget = goal_budget();
	budget.note("vacation", "#template 3000 by 2027-06");
	budget.budget("vacation", "2026-10", 120_000);
	let all = budget.suggestions(TODAY);
	let goal = find(&all, "goal:vacation").expect("suggested");
	assert_eq!(goal.confidence, Confidence::PreTicked);
	assert_eq!(goal.proposed.target, Some(Money::from_minor(300_000)));
	assert_eq!(goal.proposed.target_date, Some(day("2027-06-30")));
	assert_eq!(goal.signals[0].date, Some(day("2027-06-30")));
	assert_eq!(goal.found_in, "The envelope's note in Actual");
	assert!(!goal.target_in_actual);
}

#[test]
fn example_6_a_goal_line_is_pre_ticked_and_already_in_actual() {
	let mut budget = goal_budget();
	budget.note("vacation", "Trip money\n#goal 10000");
	let all = budget.suggestions(TODAY);
	let goal = find(&all, "goal:vacation").expect("suggested");
	assert_eq!(goal.confidence, Confidence::PreTicked);
	assert_eq!(goal.proposed.target, Some(Money::from_minor(1_000_000)));
	assert_eq!(goal.proposed.target_date, None);
	assert!(goal.target_in_actual);
}

#[test]
fn example_7_a_steady_accumulation_alone_is_shown_with_no_target() {
	let mut budget = goal_budget();
	for at in ["2026-05", "2026-06", "2026-08", "2026-09", "2026-10"] {
		budget.budget("vacation", at, 5_000);
	}
	let all = budget.suggestions(TODAY);
	let goal = find(&all, "goal:vacation").expect("suggested");
	assert_eq!(goal.confidence, Confidence::Shown);
	assert_eq!(goal.found_in, "Your budget history");
	assert_eq!(goal.proposed.target, None);
	assert!(
		budget.apply(TODAY, &tick(&["goal:vacation"])).is_err(),
		"the target is required"
	);
}

#[test]
fn a_goal_with_no_target_asks_for_one_by_name_and_keeps_the_names_own_mark() {
	let mut budget = goal_budget();
	budget.category("trip", "Trip?", "everyday", 4.0);
	for at in ["2026-05", "2026-06", "2026-08", "2026-09", "2026-10"] {
		budget.budget("vacation", at, 5_000);
		budget.budget("trip", at, 5_000);
	}
	for (key, message) in [
		("goal:vacation", "Enter a target for Vacation."),
		("goal:trip", "Enter a target for Trip?"),
	] {
		match budget.apply(TODAY, &tick(&[key])) {
			Err(CoreError::Invalid(refused)) => assert_eq!(refused, message),
			other => panic!("{key}: {other:?}"),
		}
	}
}

#[test]
fn example_8_a_name_alone_or_regular_spending_is_never_shown() {
	let mut budget = goal_budget();
	budget.category("stuff", "Savings stuff", "everyday", 4.0);
	budget.category("plain", "Stuff", "everyday", 5.0);
	for at in [
		"2026-05", "2026-06", "2026-07", "2026-08", "2026-09", "2026-10",
	] {
		budget.budget("groceries", at, 30_000);
		budget.row(
			"checking",
			&format!("{at}-12"),
			-28_000,
			Some("groceries"),
			None,
		);
	}
	let all = budget.suggestions(TODAY);
	assert!(find(&all, "goal:groceries").is_none());
	assert!(find(&all, "goal:stuff").is_none());
	assert!(find(&all, "goal:plain").is_none());
}

#[test]
fn mig_1_7_two_identical_categories_with_different_names_get_the_same_suggestion() {
	let mut budget = goal_budget();
	budget.category("a", "Emergency fund", "everyday", 4.0);
	budget.category("b", "Kitchen", "everyday", 5.0);
	for category in ["a", "b"] {
		for at in ["2026-05", "2026-06", "2026-08", "2026-09", "2026-10"] {
			budget.budget(category, at, 5_000);
		}
	}
	let all = budget.suggestions(TODAY);
	let (a, b) = (find(&all, "goal:a").unwrap(), find(&all, "goal:b").unwrap());
	assert_eq!(a.confidence, b.confidence);
	assert_eq!(a.proposed, b.proposed);
	assert!(a.signals.iter().any(|signal| signal.code == "s3_name"));
	assert!(!b.signals.iter().any(|signal| signal.code == "s3_name"));
}

#[test]
fn example_9_a_yen_budget_reads_targets_times_100_and_runs_s2_d83() {
	let mut budget = goal_budget();
	budget.data.format.currency_code = Some("JPY".to_owned());
	budget.category("trip", "Trip", "everyday", 4.0);
	budget.category("rice", "Rice fund", "everyday", 5.0);
	budget.note("trip", "#goal 100000");
	for at in ["2026-05", "2026-06", "2026-08", "2026-09", "2026-10"] {
		budget.budget("rice", at, 5_000);
	}
	let all = budget.suggestions(TODAY);
	assert_eq!(
		find(&all, "goal:trip").and_then(|s| s.proposed.target),
		Some(Money::from_minor(10_000_000)),
		"¥100,000"
	);
	assert!(
		find(&all, "goal:rice").is_some(),
		"MIG-4.2: S2 is computed in every currency"
	);
}

#[test]
fn example_22_conflicting_sources_propose_the_first_and_are_shown() {
	let mut budget = goal_budget();
	budget.note("vacation", "#goal 10000");
	budget.data.category_templates.insert(
		CategoryId::new("vacation"),
		veritas_domain::CategoryTemplates {
			goal_def: Some(
				"[{\"type\":\"goal\",\"amount\":20000,\"directive\":\"goal\"}]".to_owned(),
			),
			template_settings: Some("{\"source\":\"ui\"}".to_owned()),
		},
	);
	let all = budget.suggestions(TODAY);
	let goal = find(&all, "goal:vacation").unwrap();
	assert_eq!(goal.proposed.target, Some(Money::from_minor(2_000_000)));
	assert_eq!(goal.confidence, Confidence::Shown);
	assert_eq!(
		goal.conflicts,
		[
			"Actual's goal settings and the envelope's note give different targets, so check this one."
		]
	);
	assert_eq!(
		goal.found_in,
		"Actual's goal settings and the envelope's note in Actual"
	);
	let mut long = goal_budget();
	long.budget("vacation", "2026-10", 0);
	if let Some(cell) = long
		.data
		.budget_cells
		.get_mut(&(month("2026-10"), CategoryId::new("vacation")))
	{
		cell.goal = Some(Money::from_minor(1_000_000));
		cell.long_goal = true;
	}
	let all = long.suggestions(TODAY);
	assert_eq!(
		find(&all, "goal:vacation").and_then(|s| s.proposed.target),
		Some(Money::from_minor(1_000_000)),
		"a long-term goal figure is never multiplied again"
	);
}

#[test]
fn template_lines_follow_actuals_shapes() {
	let line =
		|text: &str| goal::from_line(text).map(|target| (target.amount.minor(), target.date));
	assert_eq!(
		line("#template 3000 by 2027-06"),
		Some((300_000, Some(day("2027-06-30"))))
	);
	assert_eq!(
		line("#template-2 3000.5 by 2027-06"),
		Some((300_050, Some(day("2027-06-30"))))
	);
	assert_eq!(
		line("#template 3000 by 2027-06 spend from 2027-01"),
		Some((300_000, Some(day("2027-06-30"))))
	);
	assert_eq!(line("#template 3000 by 2027-06 repeat every year"), None);
	assert_eq!(
		line("#template 50"),
		None,
		"a monthly template is a budgeting rule"
	);
	assert_eq!(line("#goal 0"), None);
	assert_eq!(
		goal::from_line("#goal 100000").map(|t| t.amount.minor()),
		Some(10_000_000),
		"the same digits times 100 in a yen budget (D83)"
	);
}

#[test]
fn example_18_adopting_moves_to_the_top_of_goals_and_records_the_neighbour() {
	let mut budget = goal_budget();
	budget.group("goals", "Goals", false, 2.0);
	budget.category("laptop", "New laptop", "goals", 1.0);
	budget.category("gift", "Gift fund", "goals", 2.0);
	budget.note("vacation", "#goal 1000");
	let rows = budget.apply(TODAY, &tick(&["goal:vacation"])).unwrap();
	budget.commit(&rows);
	let order = |budget: &Budget, group: &str| {
		let mut members: Vec<&Category> = budget
			.data
			.categories
			.values()
			.filter(|category| category.group.as_str() == group && !category.tombstone)
			.collect();
		members.sort_by(|a, b| a.sort_order.total_cmp(&b.sort_order));
		members
			.into_iter()
			.map(|category| category.name.clone())
			.collect::<Vec<_>>()
	};
	assert_eq!(
		order(&budget, "goals"),
		["Vacation", "New laptop", "Gift fund"]
	);
	assert_eq!(order(&budget, "everyday"), ["Groceries", "Gas"]);
	let record = &budget.data.migration_applied["goal:vacation"];
	let prior: serde_json::Value = serde_json::from_str(&record.prior).unwrap();
	assert_eq!(prior["group"], "everyday");
	assert_eq!(prior["before"], "gas");
	assert!(
		budget
			.data
			.goals
			.values()
			.any(|goal| goal.category.as_str() == "vacation")
	);
	assert!(
		rows.iter()
			.all(|row| !matches!(row, Row::Note(_) | Row::BudgetCell(_))),
		"no Actual note or cell unless ticked"
	);

	match budget.revert(TODAY, "goal:vacation", None, false) {
		RevertPlan::Rows { rows, notes } => {
			assert!(notes.is_empty());
			budget.commit(&rows);
		}
		other => panic!("{other:?}"),
	}
	assert_eq!(order(&budget, "everyday"), ["Groceries", "Vacation", "Gas"]);
	assert!(
		!budget
			.data
			.goals
			.values()
			.any(|goal| goal.category.as_str() == "vacation")
	);
	assert!(budget.data.migration_applied.is_empty());
}

#[test]
fn example_19_no_goals_group_makes_one_and_a_hidden_one_needs_consent() {
	let mut budget = goal_budget();
	budget.category("trip", "Trip", "everyday", 4.0);
	budget.note("vacation", "#goal 1000");
	budget.note("trip", "#goal 2000");
	let all = budget.suggestions(TODAY);
	assert!(find(&all, "goal:trip").is_some_and(|goal| goal.makes_goals_group));
	let rows = budget
		.apply(TODAY, &tick(&["goal:vacation", "goal:trip"]))
		.unwrap();
	let created: Vec<&CategoryGroup> = rows
		.iter()
		.filter_map(|row| match row {
			Row::CategoryGroup(group) => Some(group),
			_ => None,
		})
		.collect();
	assert_eq!(created.len(), 1);
	assert_eq!(created[0].name, "Goals");
	assert_eq!(created[0].sort_order, 99.0 + 16_384.0);
	budget.commit(&rows);
	let goals = goal::goals_group(&budget.data).unwrap().id.clone();
	let mut members: Vec<&Category> = budget
		.data
		.categories
		.values()
		.filter(|c| c.group == goals)
		.collect();
	members.sort_by(|a, b| a.sort_order.total_cmp(&b.sort_order));
	assert_eq!(
		members.iter().map(|c| c.name.as_str()).collect::<Vec<_>>(),
		["Vacation", "Trip"]
	);

	let mut hidden = goal_budget();
	hidden.group("goals", " goals ", false, 2.0);
	if let Some(group) = hidden
		.data
		.category_groups
		.get_mut(&CategoryGroupId::new("goals"))
	{
		group.hidden = true;
	}
	hidden.note("vacation", "#goal 1000");
	let all = hidden.suggestions(TODAY);
	let goal = find(&all, "goal:vacation").unwrap();
	assert_eq!(goal.confidence, Confidence::Shown);
	assert_eq!(goal.hidden_goals_group.as_deref(), Some(" goals "));
	assert!(!goal.makes_goals_group);
	assert!(hidden.apply(TODAY, &tick(&["goal:vacation"])).is_err());
	let mut consent = tick(&["goal:vacation"]);
	consent.consent_show_goals_group = true;
	let rows = hidden.apply(TODAY, &consent).unwrap();
	assert!(rows.iter().any(
		|row| matches!(row, Row::CategoryGroup(group) if group.id.as_str() == "goals" && !group.hidden)
	));
	assert!(
		!rows
			.iter()
			.any(|row| matches!(row, Row::CategoryGroup(group) if group.id.as_str() != "goals")),
		"no second group"
	);
}

#[test]
fn examples_20_and_23_one_name_twice_blocks_the_item() {
	let mut budget = goal_budget();
	budget.group("goals", "Goals", false, 2.0);
	budget.category("other", "vacation", "goals", 1.0);
	budget.note("vacation", "#goal 1000");
	let all = budget.suggestions(TODAY);
	assert_eq!(
		find(&all, "goal:vacation")
			.and_then(|s| s.blocked.clone())
			.as_deref(),
		Some(goal::RENAME_FIRST)
	);
	assert!(budget.apply(TODAY, &tick(&["goal:vacation"])).is_err());

	let mut twice = goal_budget();
	twice.group("fun", "Fun", false, 2.0);
	twice.category("vacation2", "Vacation", "fun", 1.0);
	twice.note("vacation", "#goal 1000");
	twice.note("vacation2", "#goal 2000");
	let all = twice.suggestions(TODAY);
	assert_eq!(
		find(&all, "goal:vacation").and_then(|s| s.blocked_by.clone()),
		None
	);
	let second = find(&all, "goal:vacation2").unwrap();
	assert_eq!(second.blocked_by.as_deref(), Some("goal:vacation"));
	assert_eq!(
		second.confidence,
		Confidence::Shown,
		"one of the two has to be renamed first"
	);
	assert!(
		twice
			.apply(TODAY, &tick(&["goal:vacation", "goal:vacation2"]))
			.is_err()
	);
	assert!(twice.apply(TODAY, &tick(&["goal:vacation2"])).is_ok());
}

#[test]
fn example_21_group_totals_move_with_the_category_and_grand_totals_stay() {
	let mut budget = goal_budget();
	budget.note("vacation", "#goal 100000");
	budget.row("checking", "2026-10-04", -41_200, Some("groceries"), None);
	budget.row("checking", "2026-10-05", -10_000, Some("gas"), None);
	budget.row("checking", "2026-10-06", -5_000, Some("vacation"), None);
	let by_group = |budget: &Budget| {
		let october = [month("2026-10")];
		let spent = goal::expense_by_month(&classify(&budget.data), &october);
		let mut groups = std::collections::BTreeMap::new();
		for (category, amount) in &spent[&october[0]] {
			let group = &budget.data.categories[category].group;
			*groups
				.entry(budget.data.category_groups[group].name.clone())
				.or_insert(0) += amount.minor();
		}
		groups.into_iter().collect::<Vec<_>>()
	};
	assert_eq!(by_group(&budget), [("Everyday".to_owned(), 56_200)]);
	let rows = budget.apply(TODAY, &tick(&["goal:vacation"])).unwrap();
	budget.commit(&rows);
	assert_eq!(
		by_group(&budget),
		[("Everyday".to_owned(), 51_200), ("Goals".to_owned(), 5_000)]
	);
}

#[test]
fn mig_4_6_a_budget_with_old_scale_amounts_starts_its_goals_off() {
	let mut budget = goal_budget();
	budget.note("vacation", "#goal 100000");
	budget.budget("vacation", "2026-10", 5_000);
	budget.data.format.currency_code = Some("JPY".to_owned());
	let confidence = |budget: &Budget| {
		find(&budget.suggestions(TODAY), "goal:vacation").map(|goal| goal.confidence)
	};
	assert_eq!(confidence(&budget), Some(Confidence::Shown));
	budget.commit(&crate::amount_scale::dismiss_notice_rows(&budget.data));
	assert_eq!(confidence(&budget), Some(Confidence::PreTicked));
}

#[test]
fn adjacent_goals_adopted_together_record_the_same_neighbour_mig_7_4() {
	let mut budget = goal_budget();
	budget.category("x", "X", "everyday", 0.5);
	budget.category("a", "A", "everyday", 2.1);
	budget.category("b", "B", "everyday", 2.2);
	budget.category("c", "C", "everyday", 2.3);
	budget.note("a", "#goal 1000");
	budget.note("b", "#goal 1000");
	let rows = budget.apply(TODAY, &tick(&["goal:a", "goal:b"])).unwrap();
	budget.commit(&rows);
	for item in ["goal:a", "goal:b"] {
		let prior: serde_json::Value =
			serde_json::from_str(&budget.data.migration_applied[item].prior).unwrap();
		assert_eq!(prior["before"], "c", "{item}");
	}
	for item in ["goal:b", "goal:a"] {
		if let RevertPlan::Rows { rows, .. } = budget.revert(TODAY, item, None, false) {
			budget.commit(&rows);
		}
	}
	let mut members: Vec<&Category> = budget
		.data
		.categories
		.values()
		.filter(|c| c.group.as_str() == "everyday")
		.collect();
	members.sort_by(|a, b| a.sort_order.total_cmp(&b.sort_order));
	let names: Vec<&str> = members.iter().map(|c| c.name.as_str()).collect();
	let c = names.iter().position(|name| *name == "C").unwrap();
	assert_eq!(&names[c - 2..=c], ["B", "A", "C"], "{names:?}");
}

#[test]
fn a_revert_whose_group_is_gone_writes_nothing_and_asks() {
	let mut budget = goal_budget();
	budget.note("vacation", "#goal 1000");
	let rows = budget.apply(TODAY, &tick(&["goal:vacation"])).unwrap();
	budget.commit(&rows);
	if let Some(group) = budget
		.data
		.category_groups
		.get_mut(&CategoryGroupId::new("everyday"))
	{
		group.tombstone = true;
	}
	match budget.revert(TODAY, "goal:vacation", None, false) {
		RevertPlan::ChooseGroup { message } => {
			assert_eq!(
				message,
				"The group Everyday no longer exists. Choose a group for Vacation."
			);
		}
		other => panic!("{other:?}"),
	}
	budget.group("fun", "Fun", false, 3.0);
	match budget.revert(
		TODAY,
		"goal:vacation",
		Some(&CategoryGroupId::new("fun")),
		false,
	) {
		RevertPlan::Rows { rows, .. } => {
			budget.commit(&rows);
			assert_eq!(
				budget.data.categories[&CategoryId::new("vacation")]
					.group
					.as_str(),
				"fun"
			);
		}
		other => panic!("{other:?}"),
	}
}

#[test]
fn the_opt_in_goal_line_is_written_and_reverted_only_while_unchanged() {
	let mut budget = goal_budget();
	budget.budget("vacation", "2026-11", 0);
	budget.data.category_templates.insert(
		CategoryId::new("vacation"),
		veritas_domain::CategoryTemplates {
			goal_def: Some("[{\"type\":\"goal\",\"amount\":500}]".to_owned()),
			template_settings: Some("{\"source\":\"ui\"}".to_owned()),
		},
	);
	let mut selection = tick(&["goal:vacation"]);
	selection.items[0].edits.write_note_in_actual = true;
	let rows = budget.apply(TODAY, &selection).unwrap();
	assert!(
		rows.iter().any(
			|row| matches!(row, Row::Note(note) if note.text.as_deref() == Some("#goal 500.00"))
		)
	);
	budget.commit(&rows);
	match budget.revert(TODAY, "goal:vacation", None, false) {
		RevertPlan::Rows { rows, notes } => {
			assert!(notes.is_empty());
			assert!(
				rows.iter()
					.any(|row| matches!(row, Row::Note(note) if note.text.is_none()))
			);
		}
		other => panic!("{other:?}"),
	}
	budget.note("vacation", "#goal 600");
	match budget.revert(TODAY, "goal:vacation", None, false) {
		RevertPlan::Rows { rows, notes } => {
			assert_eq!(notes.len(), 1);
			assert!(!rows.iter().any(|row| matches!(row, Row::Note(_))));
		}
		other => panic!("{other:?}"),
	}
}

// (c) MIG-5

fn loan_budget() -> Budget {
	let mut budget = Budget::new();
	budget.account("checking", "Checking", false);
	budget.account("loan", "Car Loan", true);
	budget.opening("checking", 1_000_000);
	budget.opening("loan", -980_000);
	budget.data.account_meta.insert(
		AccountId::new("loan"),
		AccountMeta {
			kind: Some(AccountKind::Liability),
			..AccountMeta::default()
		},
	);
	budget.group("bills", "Bills", false, 1.0);
	budget.category("carloan", "Car Loan", "bills", 1.0);
	budget.category("food", "Food", "bills", 2.0);
	for date in ["2026-08-20", "2026-09-20", "2026-10-20"] {
		budget.transfer("checking", "loan", "carloan", date, 38_550);
	}
	budget.row("checking", "2026-10-02", 310_000, Some("salary"), None);
	budget.row("checking", "2026-10-03", -120_000, Some("food"), None);
	budget
}

#[test]
fn example_10_transfers_to_a_loan_are_pre_ticked_debt_principal() {
	let budget = loan_budget();
	let all = budget.suggestions(TODAY);
	let kind = find(&all, "kind:carloan").expect("suggested");
	assert_eq!(kind.confidence, Confidence::PreTicked);
	assert_eq!(kind.proposed.kind, Some(CategoryKind::DebtPrincipal));
	let change = kind.kind_change.as_ref().unwrap();
	assert_eq!(
		(change.rows, change.transfers, change.amount.minor()),
		(3, 3, 115_650)
	);
	let figure = |name: &str| {
		kind.effects
			.iter()
			.find(|effect| effect.report == name)
			.map(|e| (e.before.minor(), e.after.minor()))
	};
	assert_eq!(figure("Spending"), Some((158_550, 120_000)));
	assert_eq!(figure("Debt paydown"), Some((0, 38_550)));
	assert_eq!(figure("Net profit"), Some((151_450, 190_000)));
	assert_eq!(kind.effects.len(), 3, "only the figures that differ");
	assert_eq!(kind.found_in, "Your moves to Car Loan");
	assert_eq!(
		why(kind),
		["All 3 of its entries in the last 12 months are moves to Car Loan, a debt."]
	);

	let mut older = loan_budget();
	older.transfer("checking", "loan", "carloan", "2025-06-20", 38_550);
	let all = older.suggestions(TODAY);
	let change = find(&all, "kind:carloan")
		.and_then(|s| s.kind_change.clone())
		.unwrap();
	assert_eq!(
		(change.transfers, change.amount.minor()),
		(4, 154_200),
		"the row counts all history"
	);
}

#[test]
fn mig_5_3_debt_starts_on_only_when_nothing_but_its_moves_change() {
	let confidence = |budget: &Budget| {
		find(&budget.suggestions(TODAY), "kind:carloan").map(|kind| kind.confidence)
	};
	assert_eq!(confidence(&loan_budget()), Some(Confidence::PreTicked));

	let mut bought = loan_budget();
	bought.row("checking", "2024-03-02", -4_500, Some("carloan"), None);
	let all = bought.suggestions(TODAY);
	let kind = find(&all, "kind:carloan").unwrap();
	assert_eq!(
		kind.confidence,
		Confidence::Shown,
		"an old purchase would be flagged as misfiled"
	);
	assert_eq!(kind.kind_change.as_ref().unwrap().purchases, 1);

	let mut weak = loan_budget();
	weak.data.account_meta.clear();
	assert_eq!(
		confidence(&weak),
		Some(Confidence::Shown),
		"a balance below zero is all that makes it a debt"
	);
}

#[test]
fn mig_5_4_twelve_moves_change_novembers_spending_by_one_of_them() {
	let mut budget = loan_budget();
	budget.category("student", "Student loan payment", "bills", 3.0);
	for at in [
		"2026-01", "2026-02", "2026-03", "2026-04", "2026-05", "2026-06", "2026-07", "2026-08",
		"2026-09", "2026-10", "2026-11", "2026-12",
	] {
		budget.transfer("checking", "loan", "student", &format!("{at}-03"), 25_000);
	}
	budget.row("checking", "2026-11-09", -269_000, Some("food"), None);
	let all = budget.suggestions("2026-12-14");
	let kind = find(&all, "kind:student").unwrap();
	let change = kind.kind_change.as_ref().unwrap();
	assert_eq!((change.transfers, change.amount.minor()), (12, 300_000));
	let figures: Vec<(&str, i64, i64)> = kind
		.effects
		.iter()
		.map(|effect| {
			assert_eq!(effect.month, Some(month("2026-11")));
			(
				effect.report.as_str(),
				effect.before.minor(),
				effect.after.minor(),
			)
		})
		.collect();
	assert_eq!(figures[0], ("Spending", 294_000, 269_000));
	assert_eq!(figures[1], ("Debt paydown", 0, 25_000));
}

#[test]
fn a_mixed_envelope_says_how_many_of_its_entries_are_moves() {
	let mut budget = loan_budget();
	budget.transfer("checking", "loan", "carloan", "2026-07-20", 38_550);
	budget.row("checking", "2026-10-21", 500, Some("carloan"), None);
	let all = budget.suggestions(TODAY);
	assert_eq!(
		find(&all, "kind:carloan").map(why),
		Some(vec![
			"4 of its 5 entries in the last 12 months are moves to Car Loan, a debt.".to_owned()
		])
	);
}

#[test]
fn example_10_revert_shows_the_reversed_confirm_before_writing() {
	let mut budget = loan_budget();
	let rows = budget.apply(TODAY, &tick(&["kind:carloan"])).unwrap();
	budget.commit(&rows);
	assert_eq!(
		budget.data.category_kind(&CategoryId::new("carloan")),
		CategoryKind::DebtPrincipal
	);
	match budget.revert(TODAY, "kind:carloan", None, false) {
		RevertPlan::ConfirmKind(confirm) => {
			assert_eq!(
				(
					confirm.change.rows,
					confirm.change.transfers,
					confirm.change.amount.minor()
				),
				(3, 3, 115_650)
			);
			assert_eq!(confirm.replaces, None);
		}
		other => panic!("{other:?}"),
	}
	match budget.revert(TODAY, "kind:carloan", None, true) {
		RevertPlan::Rows { rows, .. } => budget.commit(&rows),
		other => panic!("{other:?}"),
	}
	assert_eq!(
		budget.data.category_kind(&CategoryId::new("carloan")),
		CategoryKind::Expense
	);
}

#[test]
fn example_11_transfers_to_an_investment_account_are_savings() {
	let mut budget = Budget::new();
	budget.account("checking", "Checking", false);
	budget.account("brokerage", "Brokerage", true);
	budget.opening("checking", 1_000_000);
	budget.opening("brokerage", 100_000);
	budget.group("bills", "Bills", false, 1.0);
	budget.category("fund", "Emergency Fund", "bills", 1.0);
	for date in ["2026-08-05", "2026-09-05", "2026-10-05"] {
		budget.transfer("checking", "brokerage", "fund", date, 25_000);
	}
	budget
		.data
		.account_types
		.insert(AccountId::new("brokerage"), "investment".to_owned());
	let all = budget.suggestions(TODAY);
	let kind = find(&all, "kind:fund").expect("suggested");
	assert_eq!(
		(kind.confidence, kind.proposed.kind),
		(Confidence::PreTicked, Some(CategoryKind::Savings))
	);
	assert!(
		find(&all, "goal:fund").is_none(),
		"example 13: a (c) candidate is never a goal"
	);
	budget.data.account_types.clear();
	let all = budget.suggestions(TODAY);
	assert_eq!(
		find(&all, "kind:fund").map(|s| s.confidence),
		Some(Confidence::Shown)
	);
}

#[test]
fn example_12_one_transfer_mixed_counterparties_or_a_name_get_nothing() {
	let mut budget = loan_budget();
	budget.account("car", "Car", true);
	budget.opening("car", 1_500_000);
	budget.category("car_cat", "Car", "bills", 3.0);
	budget.transfer("checking", "car", "car_cat", "2026-10-11", 50_000);
	budget.category("principal", "Loan Principal", "bills", 4.0);
	budget.account("savings", "Savings", true);
	budget.opening("savings", 10_000);
	budget.category("mixed", "Mixed", "bills", 5.0);
	for date in ["2026-08-10", "2026-09-10"] {
		budget.transfer("checking", "loan", "mixed", date, 1_000);
		budget.transfer("checking", "savings", "mixed", date, 1_000);
	}
	let all = budget.suggestions(TODAY);
	assert!(find(&all, "kind:car_cat").is_none());
	assert!(find(&all, "kind:principal").is_none());
	assert!(find(&all, "kind:mixed").is_none());
}

// (d) MIG-6

fn bill_budget() -> Budget {
	let mut budget = Budget::new();
	budget.account("checking", "Checking", false);
	budget.account("loan", "Car Loan", true);
	budget.opening("loan", -980_000);
	budget.data.account_meta.insert(
		AccountId::new("loan"),
		AccountMeta {
			loan_payment: Some(Money::from_minor(41_000)),
			..AccountMeta::default()
		},
	);
	budget.group("bills", "Bills", false, 1.0);
	budget.category("fitness", "Fitness", "bills", 1.0);
	budget.category("health", "Health", "bills", 2.0);
	budget.payee("netflix", "Netflix");
	budget.payee("gym", "Gym");
	budget.payee("landlord", "Landlord");
	budget.payee("work", "Work");
	budget
}

fn schedule(
	budget: &mut Budget,
	id: &str,
	name: Option<&str>,
	payee: &str,
	amount: i64,
	category: Option<&str>,
) {
	let rule = RuleId::new(format!("rule-{id}"));
	let conditions = format!(
		"[{{\"op\":\"is\",\"field\":\"payee\",\"value\":\"{payee}\"}},{{\"op\":\"is\",\"field\":\"account\",\"value\":\"checking\"}},{{\"op\":\"isapprox\",\"field\":\"date\",\"value\":{{\"start\":\"2026-01-05\",\"frequency\":\"monthly\",\"interval\":1,\"patterns\":[],\"skipWeekend\":false,\"weekendSolveMode\":\"after\",\"endMode\":\"never\"}}}},{{\"op\":\"isapprox\",\"field\":\"amount\",\"value\":{amount}}}]"
	);
	let actions = match category {
		Some(category) => format!(
			"[{{\"op\":\"link-schedule\",\"value\":\"{id}\"}},{{\"op\":\"set\",\"field\":\"category\",\"value\":\"{category}\"}}]"
		),
		None => format!("[{{\"op\":\"link-schedule\",\"value\":\"{id}\"}}]"),
	};
	budget.data.rules.insert(
		rule.clone(),
		Rule {
			id: rule.clone(),
			stage: RuleStage::Default,
			conditions_op: veritas_domain::ConditionsOp::And,
			conditions_json: conditions,
			actions_json: actions,
			tombstone: false,
		},
	);
	let schedule = ScheduleId::new(id);
	budget.data.schedules.insert(
		schedule.clone(),
		Schedule {
			id: schedule,
			name: name.map(str::to_owned),
			rule,
			posts_transaction: false,
			completed: false,
			next_date: Some(day("2026-12-05")),
			tombstone: false,
		},
	);
}

#[test]
fn example_14_names_come_from_the_payee_and_collisions_get_told_apart() {
	let mut budget = bill_budget();
	schedule(&mut budget, "netflix", None, "netflix", -1_599, None);
	schedule(&mut budget, "g1", None, "gym", -4_000, Some("fitness"));
	schedule(&mut budget, "g2", None, "gym", -4_000, Some("health"));
	schedule(
		&mut budget,
		"rent",
		Some("Rent"),
		"landlord",
		-150_000,
		None,
	);
	let all = budget.suggestions(TODAY);
	let name = |key: &str| find(&all, key).and_then(|s| s.proposed.display_name.clone());
	assert!(
		find(&all, "bill:netflix").is_none(),
		"it already shows its payee's name"
	);
	assert_eq!(name("bill:g1").as_deref(), Some("Gym (Fitness)"));
	assert_eq!(name("bill:g2").as_deref(), Some("Gym (Health)"));
	let gym = find(&all, "bill:g1").unwrap();
	assert_eq!(gym.confidence, Confidence::PreTicked);
	assert_eq!(gym.subject_name, "Gym");
	assert_eq!(why(gym), ["Another bill is also called Gym."]);
	assert!(
		find(&all, "bill:rent").is_none(),
		"a named bill is left alone"
	);

	let mut same = bill_budget();
	schedule(&mut same, "s1", None, "gym", -4_000, Some("fitness"));
	schedule(&mut same, "s2", None, "gym", -4_000, Some("fitness"));
	let all = same.suggestions(TODAY);
	assert_eq!(
		find(&all, "bill:s1")
			.and_then(|s| s.proposed.display_name.clone())
			.as_deref(),
		Some("Gym 1")
	);
	assert_eq!(
		find(&all, "bill:s2")
			.and_then(|s| s.proposed.display_name.clone())
			.as_deref(),
		Some("Gym 2")
	);
}

#[test]
fn each_schedule_carries_its_filing_and_why_names_the_other_ones_kind() {
	let mut budget = bill_budget();
	schedule(&mut budget, "a-out", None, "gym", -4_000, Some("fitness"));
	schedule(&mut budget, "b-in", None, "gym", 90_000, None);
	schedule(&mut budget, "c-once", None, "netflix", -2_000, None);
	schedule(&mut budget, "d-out", None, "netflix", -1_500, None);
	budget.data.schedule_meta.insert(
		ScheduleId::new("c-once"),
		veritas_domain::ScheduleMeta {
			filed_as: Some(Filing::Scheduled),
			..Default::default()
		},
	);
	let all = budget.suggestions(TODAY);
	let read = |key: &str| {
		let item = find(&all, key).unwrap();
		(item.filing, why(item)[0].clone())
	};
	assert_eq!(
		read("bill:a-out"),
		(
			Some(Filing::Bill),
			"Another paycheck is also called Gym.".to_owned()
		)
	);
	assert_eq!(
		read("bill:b-in"),
		(
			Some(Filing::Paycheck),
			"Another bill is also called Gym.".to_owned()
		)
	);
	assert_eq!(
		read("bill:c-once"),
		(
			Some(Filing::Scheduled),
			"Another bill is also called Netflix.".to_owned()
		)
	);
	assert_eq!(
		read("bill:d-out"),
		(
			Some(Filing::Bill),
			"Another scheduled transaction is also called Netflix.".to_owned()
		)
	);

	let rows = budget
		.apply(TODAY, &tick(&["bill:a-out", "bill:b-in", "bill:c-once"]))
		.unwrap();
	budget.commit(&rows);
	let filings: Vec<Option<Filing>> = applied_items(&budget.data, day(TODAY))
		.unwrap()
		.into_iter()
		.map(|item| item.filing)
		.collect();
	assert_eq!(filings, Filing::ALL.map(Some));
}

#[test]
fn a_schedule_with_no_name_and_no_payee_leaves_its_name_empty() {
	let mut budget = bill_budget();
	schedule(&mut budget, "pay", None, "nobody", 90_000, None);
	let all = budget.suggestions(TODAY);
	let pay = find(&all, "bill:pay").unwrap();
	assert_eq!(
		(pay.subject_name.as_str(), pay.filing),
		("", Some(Filing::Paycheck))
	);
}

#[test]
fn a_bill_that_would_look_the_same_writes_nothing() {
	let mut budget = bill_budget();
	schedule(&mut budget, "g1", None, "gym", -4_000, Some("fitness"));
	schedule(&mut budget, "g2", None, "gym", -4_000, Some("health"));
	let mut kept = tick(&["bill:g1", "bill:g2"]);
	kept.items[0].edits.display_name = Some(" Gym ".to_owned());
	let rows = budget.apply(TODAY, &kept).unwrap();
	budget.commit(&rows);
	let items: Vec<(String, Option<String>)> = applied_items(&budget.data, day(TODAY))
		.unwrap()
		.into_iter()
		.map(|item| (item.key, item.subject_name))
		.collect();
	assert_eq!(
		items,
		[("bill:g2".to_owned(), Some("Gym (Health)".to_owned()))]
	);
	assert!(
		!budget
			.data
			.schedule_meta
			.contains_key(&ScheduleId::new("g1"))
	);
}

#[test]
fn example_16_icons_come_only_from_structure() {
	let mut budget = bill_budget();
	schedule(&mut budget, "pay", Some("Paycheck"), "work", 310_000, None);
	schedule(
		&mut budget,
		"car",
		Some("Car payment"),
		"to-loan",
		-38_550,
		None,
	);
	schedule(&mut budget, "gym", Some("Gym"), "gym", -4_000, None);
	let all = budget.suggestions(TODAY);
	assert_eq!(
		find(&all, "bill:pay")
			.and_then(|s| s.proposed.icon.clone())
			.as_deref(),
		Some(bill::INCOME_ICON)
	);
	assert_eq!(
		find(&all, "bill:car")
			.and_then(|s| s.proposed.icon.clone())
			.as_deref(),
		Some(bill::LOAN_ICON)
	);
	assert!(find(&all, "bill:gym").is_none());
}

#[test]
fn a_bill_revert_brings_back_the_replaced_name_and_icon() {
	let mut budget = bill_budget();
	schedule(&mut budget, "pay", Some("Paycheck"), "work", 310_000, None);
	budget.data.schedule_meta.insert(
		ScheduleId::new("pay"),
		veritas_domain::ScheduleMeta {
			paused: false,
			display_name: None,
			icon: Some("💵".to_owned()),
			..Default::default()
		},
	);
	let all = budget.suggestions(TODAY);
	assert_eq!(
		find(&all, "bill:pay").map(|s| s.confidence),
		Some(Confidence::Shown),
		"it replaces an icon"
	);
	let rows = budget.apply(TODAY, &tick(&["bill:pay"])).unwrap();
	assert!(
		rows.iter()
			.all(|row| !matches!(row, Row::Schedule(_) | Row::Rule(_)))
	);
	budget.commit(&rows);
	assert_eq!(
		budget.data.schedule_meta[&ScheduleId::new("pay")]
			.icon
			.as_deref(),
		Some(bill::INCOME_ICON)
	);
	if let RevertPlan::Rows { rows, .. } = budget.revert(TODAY, "bill:pay", None, false) {
		budget.commit(&rows);
	}
	assert_eq!(
		budget.data.schedule_meta[&ScheduleId::new("pay")]
			.icon
			.as_deref(),
		Some("💵")
	);
}

#[test]
fn renaming_a_bill_keeps_an_icon_this_version_does_not_know() {
	let mut budget = bill_budget();
	let gym = ScheduleId::new("g1");
	schedule(&mut budget, "g1", None, "gym", -4_000, Some("fitness"));
	schedule(&mut budget, "g2", None, "gym", -4_000, Some("health"));
	budget.data.schedule_meta.insert(
		gym.clone(),
		veritas_domain::ScheduleMeta {
			icon: Some("arrow.down.circle".to_owned()),
			..Default::default()
		},
	);
	let picked = |icon: &str| {
		let mut picked = tick(&["bill:g1"]);
		picked.items[0].edits.icon = Some(icon.to_owned());
		picked
	};
	assert!(matches!(
		budget.apply(TODAY, &picked("car.fill")),
		Err(CoreError::Invalid(_))
	));
	for selection in [tick(&["bill:g1"]), picked("arrow.down.circle")] {
		let rows = budget.apply(TODAY, &selection).unwrap();
		let meta = rows.iter().find_map(|row| match row {
			Row::ScheduleMeta(row) if row.schedule == gym => Some(&row.meta),
			_ => None,
		});
		assert_eq!(
			meta.map(|meta| (meta.display_name.as_deref(), meta.icon.as_deref())),
			Some((Some("Gym (Fitness)"), Some("arrow.down.circle")))
		);
	}
}

#[test]
fn a_bill_revert_keeps_a_picture_uploaded_since() {
	let mut budget = bill_budget();
	let pay = ScheduleId::new("pay");
	schedule(&mut budget, "pay", Some("Paycheck"), "work", 310_000, None);
	budget.data.schedule_meta.insert(
		pay.clone(),
		veritas_domain::ScheduleMeta {
			icon: Some("💵".to_owned()),
			..Default::default()
		},
	);
	let rows = budget.apply(TODAY, &tick(&["bill:pay"])).unwrap();
	budget.commit(&rows);
	let meta = budget.data.schedule_meta.get_mut(&pay).unwrap();
	(meta.icon, meta.image) = (None, Some(vec![1, 2, 3]));

	let RevertPlan::Rows { rows, .. } = budget.revert(TODAY, "bill:pay", None, false) else {
		panic!("a bill reverts in one step")
	};
	budget.commit(&rows);

	let meta = &budget.data.schedule_meta[&pay];
	assert_eq!(meta.image, Some(vec![1, 2, 3]));
	assert_eq!(
		meta.icon, None,
		"an icon would show in place of the picture"
	);
}

// MIG-1

#[test]
fn dismissing_and_offering_are_settings_rows() {
	let mut budget = goal_budget();
	assert_eq!(offered_rows(&budget.data).len(), 1);
	budget.commit(&offered_rows(&budget.data));
	assert!(offered_rows(&budget.data).is_empty());
	budget.note("vacation", "#goal 1000");
	let rows = dismissal_rows(&budget.data, "goal:vacation", true).unwrap();
	budget.commit(&rows);
	assert!(
		find(&budget.suggestions(TODAY), "goal:vacation")
			.unwrap()
			.dismissed
	);
	let rows = dismissal_rows(&budget.data, "goal:vacation", false).unwrap();
	budget.commit(&rows);
	assert!(
		!find(&budget.suggestions(TODAY), "goal:vacation")
			.unwrap()
			.dismissed
	);
	assert!(
		!budget
			.data
			.settings
			.contains_key(&veritas_domain::SettingKey::MigrationDismissed)
	);
	assert!(dismissal_rows(&budget.data, "nonsense", true).is_err());
}

#[test]
fn detection_is_pure_and_deterministic_mig_7_2() {
	let mut budget = loan_budget();
	budget.note("food", "#goal 1000");
	let before = budget.data.clone();
	assert_eq!(budget.suggestions(TODAY), budget.suggestions(TODAY));
	assert_eq!(budget.data, before);
}

#[test]
fn a_key_that_is_no_longer_suggested_refuses_the_whole_apply() {
	let mut budget = goal_budget();
	budget.note("vacation", "#goal 1000");
	assert!(
		budget
			.apply(TODAY, &tick(&["goal:vacation", "goal:groceries"]))
			.is_err()
	);
	assert!(
		budget
			.apply(TODAY, &tick(&["goal:vacation", "goal:vacation"]))
			.is_err()
	);
}

#[test]
fn example_17_one_apply_holds_every_conversion() {
	let mut budget = loan_budget();
	budget.category("vacation", "Vacation", "bills", 3.0);
	budget.note("vacation", "#template 3000 by 2027-06");
	budget.payee("work", "Work");
	schedule(&mut budget, "pay", None, "work", 310_000, None);
	let rows = budget
		.apply(TODAY, &tick(&["goal:vacation", "kind:carloan", "bill:pay"]))
		.unwrap();
	let records = rows
		.iter()
		.filter(|row| matches!(row, Row::MigrationApplied(_)))
		.count();
	assert_eq!(records, 3);
	budget.commit(&rows);
	let items: Vec<String> = applied_items(&budget.data, day(TODAY))
		.unwrap()
		.into_iter()
		.map(|item| item.key)
		.collect();
	assert_eq!(items, ["bill:pay", "goal:vacation", "kind:carloan"]);
	let named: Vec<(Option<String>, Option<CategoryKind>)> =
		applied_items(&budget.data, day(TODAY))
			.unwrap()
			.into_iter()
			.map(|item| (item.subject_name, item.kind))
			.collect();
	assert_eq!(
		named,
		[
			(Some("Work".to_owned()), None),
			(Some("Vacation".to_owned()), None),
			(
				Some("Car Loan".to_owned()),
				Some(CategoryKind::DebtPrincipal)
			),
		]
	);
	let all = budget.suggestions(TODAY);
	assert!(
		all.iter().all(|s| !items.contains(&s.key)),
		"converted items disappear by themselves"
	);
}

// Fred's rulings on #122 (docs/finance/migration.md as amended in #123)

#[test]
fn example_7a_s2_takes_fc_1s_median_half_away_from_zero() {
	let steady = |spent: i64| {
		let mut budget = goal_budget();
		for (at, amount) in [
			("2026-06", 5_000),
			("2026-07", 5_000),
			("2026-09", 5_001),
			("2026-10", 5_001),
		] {
			budget.budget("vacation", at, amount);
		}
		budget.row("checking", "2026-10-14", -spent, Some("vacation"), None);
		find(&budget.suggestions(TODAY), "goal:vacation").is_some()
	};
	assert!(
		!steady(10_001),
		"the median is 5001, so 10001 left is under the 10002 threshold"
	);
	assert!(steady(10_000), "10002 left meets it");
}

#[test]
fn example_7b_and_mig_4_2_lines_follow_actuals_grammar() {
	let line = |text: &str| goal::from_line(text).map(|target| target.amount.minor());
	assert_eq!(line("#goal 100.5"), Some(10_050), "example 7b");
	assert_eq!(line("#goal 100.49"), Some(10_049));
	assert_eq!(line("#goal ¥ 3000."), Some(300_000));
	assert_eq!(line("#goal¥100.5"), Some(10_050));
	assert_eq!(line("#goal $ 3000"), Some(300_000));
	assert_eq!(
		line("Vacation #goal 3000"),
		Some(300_000),
		"read from the first #"
	);
	assert_eq!(line("#GOAL 3000"), None, "the start is case-sensitive");
	assert_eq!(line("#goal 3,000"), None);
	assert_eq!(line("#goal 3000.123"), None);
	assert_eq!(line("#goal -5"), None);
	let dated = goal::from_line("#template-2 3000.5 BY 2027-06").unwrap();
	assert_eq!(
		(dated.amount.minor(), dated.date),
		(300_050, Some(day("2027-06-30")))
	);
	assert!(goal::from_line("#template 3000 by 2027-06 SPEND FROM 2027-01").is_some());
	assert!(goal::from_line("#template 3000 by 2027-06 repeat every year").is_none());
}

#[test]
fn mig_4_1_the_same_name_is_the_moves_own_upper_case_test() {
	let mut budget = goal_budget();
	budget.group("goals", "Goals", false, 2.0);
	budget.category("street", "STRASSE", "goals", 1.0);
	budget.category("strasse", "Straße", "everyday", 4.0);
	budget.category("spaced", "Vacation ", "goals", 2.0);
	budget.note("strasse", "#goal 100");
	budget.note("vacation", "#goal 100");
	let all = budget.suggestions(TODAY);
	assert_eq!(
		find(&all, "goal:strasse")
			.and_then(|s| s.blocked.clone())
			.as_deref(),
		Some(goal::RENAME_FIRST),
		"Straße upper-cases to STRASSE"
	);
	assert_eq!(
		find(&all, "goal:vacation").and_then(|s| s.blocked.clone()),
		None,
		"\"Vacation \" with a trailing space is a different name"
	);
	assert!(
		budget.apply(TODAY, &tick(&["goal:vacation"])).is_ok(),
		"a name called free never fails Apply"
	);
}

#[test]
fn mig_6_3_an_overdrawn_checking_account_never_gets_the_loan_icon() {
	let mut budget = bill_budget();
	budget.account("joint", "Joint checking", false);
	budget.opening("joint", -5_000);
	schedule(
		&mut budget,
		"top-up",
		Some("Top up"),
		"to-joint",
		-5_000,
		None,
	);
	schedule(
		&mut budget,
		"car",
		Some("Car payment"),
		"to-loan",
		-38_550,
		None,
	);
	let all = budget.suggestions(TODAY);
	assert!(
		find(&all, "bill:top-up").is_none(),
		"a balance below zero is ST-9.1 rule 3, which MIG-6.3 leaves out"
	);
	let car = find(&all, "bill:car").unwrap();
	assert!(
		car.signals
			.iter()
			.any(|signal| signal.text == "It pays Car Loan, a debt.")
	);
}

#[test]
fn mig_3_3_a_deleted_account_with_live_rows_counts_in_the_comparison() {
	let mut budget = net_worth_budget();
	budget.account("old", "Old savings", false);
	budget.row("old", "2026-09-01", 5_000, None, None);
	if let Some(account) = budget.data.accounts.get_mut(&AccountId::new("old")) {
		account.tombstone = true;
	}
	let all = budget.suggestions(TODAY);
	if let Some(report) = find(&all, "report:widget") {
		let equal = report
			.signals
			.iter()
			.find(|signal| signal.code == "equal")
			.unwrap();
		assert!(
			equal.figures.iter().all(|figure| figure.value == 695_000),
			"suggested only when the report counts the deleted account's 5000 too"
		);
	}
}

#[test]
fn mig_4_7_a_closed_goal_is_not_reverted_and_shows_as_closed() {
	let mut budget = goal_budget();
	budget.note("vacation", "#goal 1000");
	assert!(!can_revert(&budget.data));
	let rows = budget.apply(TODAY, &tick(&["goal:vacation"])).unwrap();
	budget.commit(&rows);
	assert!(can_revert(&budget.data));
	for goal in budget.data.goals.values_mut() {
		goal.status = veritas_domain::GoalStatus::Closed;
	}
	assert!(!can_revert(&budget.data));
	assert!(budget.try_revert(TODAY, "goal:vacation").is_err());
	let items = applied_items(&budget.data, day(TODAY)).unwrap();
	assert!(
		items
			.iter()
			.any(|item| item.key == "goal:vacation" && item.closed)
	);
	assert!(
		budget
			.data
			.goals
			.values()
			.any(|goal| goal.category.as_str() == "vacation"),
		"the goal and its history stay"
	);
}

#[test]
fn mig_2_4_example_5_a_goal_says_what_it_suggests_each_month() {
	let mut budget = goal_budget();
	budget.note("vacation", "#template 3000 by 2027-06");
	budget.budget("vacation", "2026-10", 120_000);
	let all = budget.suggestions(TODAY);
	let preview = find(&all, "goal:vacation")
		.and_then(|s| s.goal_preview.clone())
		.unwrap();
	assert_eq!(
		preview.monthly,
		Some(Money::from_minor(22_500)),
		"example 5: ceil(180000 / 8)"
	);
	assert_eq!(preview.months_left, Some(8));
	assert_eq!(preview.reached_month, None);
	let mut edited = tick(&["goal:vacation"]);
	edited.items[0].edits.target = Some(Money::from_minor(100_000));
	let shown = budget.preview(TODAY, &edited);
	assert_eq!(
		shown[0].goal_preview.as_ref().and_then(|p| p.reached_month),
		Some(month("2026-10")),
		"an edited target the envelope already holds is reached, backfilled to its first month (GOAL-9)"
	);
}

#[test]
fn mig_4_4_a_proposed_date_can_be_taken_off() {
	let mut budget = goal_budget();
	budget.note("vacation", "#template 3000 by 2027-06");
	let mut edited = tick(&["goal:vacation"]);
	edited.items[0].edits.no_target_date = true;
	let shown = budget.preview(TODAY, &edited);
	assert_eq!(
		shown[0].goal_preview.as_ref().and_then(|p| p.months_left),
		None
	);
	let rows = budget.apply(TODAY, &edited).unwrap();
	let goal = rows.iter().find_map(|row| match row {
		Row::Goal(goal) => Some(goal),
		_ => None,
	});
	assert_eq!(goal.map(|goal| goal.target_date), Some(None));
}

#[test]
fn mig_2_4_and_5_4_the_figures_follow_the_chosen_kind() {
	let budget = loan_budget();
	let mut selection = tick(&["kind:carloan"]);
	selection.items[0].edits.kind = Some(CategoryKind::Savings);
	let shown = budget.preview(TODAY, &selection);
	let change = shown[0].kind_change.clone().unwrap();
	assert_eq!(change.kind, CategoryKind::Savings);
	assert!(
		shown[0]
			.effects
			.iter()
			.any(|effect| effect.report == "Savings")
	);
	assert!(
		!shown[0]
			.effects
			.iter()
			.any(|effect| effect.report == "Debt paydown")
	);
}

#[test]
fn example_9_a_yen_goal_with_spending_still_gets_its_suggestion() {
	// MIG-4.6 retired with D77 (D83): spending changes nothing here.
	let mut budget = goal_budget();
	budget.data.format.currency_code = Some("JPY".to_owned());
	budget.category("trip", "Trip", "everyday", 4.0);
	budget.note("trip", "#template 100000 by 2027-06");
	budget.row("checking", "2026-11-05", -5_000, Some("trip"), None);
	let preview = find(&budget.suggestions(TODAY), "goal:trip")
		.and_then(|s| s.goal_preview.clone())
		.unwrap();
	assert!(preview.monthly.is_some());
	assert!(preview.months_left.is_some());
}

#[test]
fn mig_6_3_the_loan_icon_follows_st_9_1_rules_1_and_2() {
	let icon_for = |meta: AccountMeta| {
		let mut budget = bill_budget();
		budget.account("debt", "Debt", true);
		budget.opening("debt", 10_000);
		budget
			.data
			.account_meta
			.insert(AccountId::new("debt"), meta);
		schedule(&mut budget, "pay", Some("Pay it"), "to-debt", -1_000, None);
		find(&budget.suggestions(TODAY), "bill:pay").and_then(|s| s.proposed.icon.clone())
	};
	let lender = AccountMeta {
		lender: Some("Credit union".to_owned()),
		..AccountMeta::default()
	};
	assert_eq!(
		icon_for(lender.clone()).as_deref(),
		Some(bill::LOAN_ICON),
		"a lender is a rule 2 loan field"
	);
	assert_eq!(
		icon_for(AccountMeta {
			loan_payment_day: Some(15),
			..AccountMeta::default()
		}),
		None,
		"a payment day alone isn't one of rule 2's fields"
	);
	assert_eq!(
		icon_for(AccountMeta {
			kind: Some(AccountKind::Asset),
			..lender
		}),
		None,
		"rule 1's explicit asset kind comes first"
	);
}

/// MIG-1.1 (#128): `0` after an import makes the offer due, `1` once shown,
/// no row (a budget made in Veritas) never; and it is due only with at least
/// one suggestion to show.
#[test]
fn mig_1_1_the_offer_is_due_only_after_an_import_and_with_something_to_show() {
	let due = |budget: &Budget| {
		let sheet = EnvelopeSheet::compute(&budget.data, day(TODAY)).unwrap();
		let classification = classify(&budget.data);
		offer_due(&Inputs {
			data: &budget.data,
			sheet: &sheet,
			classification: &classification,
			today: day(TODAY),
			name_key: &key_fn,
		})
		.unwrap()
	};
	let mut budget = goal_budget();
	budget.note("vacation", "#goal 1000");
	assert!(
		!due(&budget),
		"a budget made in Veritas has no row and is never offered"
	);
	budget.commit(&offer_due_rows());
	assert!(due(&budget), "an import's 0 makes it due");
	budget.commit(&offered_rows(&budget.data));
	assert!(!due(&budget), "1 once the sheet has shown");

	let mut empty = goal_budget();
	empty.commit(&offer_due_rows());
	assert!(
		!due(&empty),
		"an import with nothing to suggest isn't offered"
	);

	let mut dismissed = goal_budget();
	dismissed.note("vacation", "#goal 1000");
	dismissed.commit(&offer_due_rows());
	let rows = dismissal_rows(&dismissed.data, "goal:vacation", true).unwrap();
	dismissed.commit(&rows);
	assert!(
		!due(&dismissed),
		"a dismissed suggestion is nothing to show"
	);
}

// ST-11.9 and MIG-5.2: three student loans in different states

fn three_loans() -> Budget {
	let mut budget = Budget::new();
	budget.account("checking", "Checking", false);
	budget.opening("checking", 5_000_000);
	budget.group("bills", "Bills", false, 1.0);
	let meta = |kind, payment: Option<i64>, lender: Option<&str>| AccountMeta {
		kind,
		loan_payment: payment.map(Money::from_minor),
		lender: lender.map(str::to_owned),
		..AccountMeta::default()
	};
	let loans = [
		(
			"loan_a",
			"Student Loan A",
			-300_000,
			meta(Some(AccountKind::Liability), None, None),
		),
		(
			"loan_b",
			"Student Loan B",
			-115_650,
			meta(None, Some(38_550), None),
		),
		(
			"loan_c",
			"Student Loan C",
			-100_000,
			meta(None, None, Some("Lender")),
		),
	];
	for (index, (id, name, opening, meta)) in loans.into_iter().enumerate() {
		budget.account(id, name, true);
		budget.opening(id, opening);
		budget.data.account_meta.insert(AccountId::new(id), meta);
		let category = format!("cat_{id}");
		budget.category(&category, name, "bills", index as f64 + 1.0);
		for date in ["2026-08-20", "2026-09-20", "2026-10-20"] {
			budget.transfer("checking", id, &category, date, 38_550);
		}
	}
	budget
}

#[test]
fn each_of_three_loans_is_found_whatever_its_balance() {
	let budget = three_loans();
	let all = budget.suggestions(TODAY);
	for key in ["kind:cat_loan_a", "kind:cat_loan_b", "kind:cat_loan_c"] {
		let found = find(&all, key).unwrap_or_else(|| panic!("{key} is suggested"));
		assert_eq!(
			found.proposed.kind,
			Some(CategoryKind::DebtPrincipal),
			"{key}"
		);
		assert_eq!(found.confidence, Confidence::PreTicked, "{key}");
	}
}

#[test]
fn one_payment_into_a_known_debt_is_shown_but_never_pre_ticked() {
	let mut budget = Budget::new();
	budget.account("checking", "Checking", false);
	budget.opening("checking", 1_000_000);
	budget.account("loan", "Student Loan", true);
	budget.opening("loan", -500_000);
	budget.data.account_meta.insert(
		AccountId::new("loan"),
		AccountMeta {
			kind: Some(AccountKind::Liability),
			..AccountMeta::default()
		},
	);
	budget.group("bills", "Bills", false, 1.0);
	budget.category("student", "Student Loan", "bills", 1.0);
	budget.transfer("checking", "loan", "student", "2026-10-20", 38_550);
	let all = budget.suggestions(TODAY);
	let found = find(&all, "kind:student").expect("one payment is enough for a known debt");
	assert_eq!(found.confidence, Confidence::Shown);

	let mut weak = Budget::new();
	weak.account("checking", "Checking", false);
	weak.opening("checking", 1_000_000);
	weak.account("loan", "Student Loan", true);
	weak.opening("loan", -500_000);
	weak.group("bills", "Bills", false, 1.0);
	weak.category("student", "Student Loan", "bills", 1.0);
	weak.transfer("checking", "loan", "student", "2026-10-20", 38_550);
	assert!(
		find(&weak.suggestions(TODAY), "kind:student").is_none(),
		"a balance alone needs two payments"
	);
}

#[test]
fn moved_into_an_account_sums_its_primary_legs_by_what_they_count_as() {
	let mut budget = Budget::new();
	budget.account("checking", "Checking", false);
	budget.opening("checking", 1_000_000);
	budget.account("loan", "Student Loan", true);
	budget.opening("loan", -500_000);
	budget.group("bills", "Bills", false, 1.0);
	budget.category("student", "Student Loan", "bills", 1.0);
	for date in ["2026-08-20", "2026-09-20", "2026-10-20"] {
		budget.transfer("checking", "loan", "student", date, 38_550);
	}
	budget.transfer("checking", "loan", "student", "2025-09-20", 99_999);
	let loan = AccountId::new("loan");
	let moved =
		crate::account_type::moved_into(&classify(&budget.data), &loan, day(TODAY)).unwrap();
	assert_eq!(
		moved.expenses,
		Money::from_minor(115_650),
		"a payment under an expense category counts as Expenses, and the leg before the 12 months is left out"
	);
	assert_eq!(moved.debt_paydown, Money::ZERO);

	budget.data.category_meta.insert(
		veritas_domain::CategoryId::new("student"),
		veritas_domain::CategoryMeta {
			kind: Some(CategoryKind::DebtPrincipal),
			tax_bucket: None,
			archived_on: None,
		},
	);
	let moved =
		crate::account_type::moved_into(&classify(&budget.data), &loan, day(TODAY)).unwrap();
	assert_eq!(moved.debt_paydown, Money::from_minor(115_650));
	assert_eq!(moved.expenses, Money::ZERO);
}

#[test]
fn a_pending_account_type_changes_what_the_wizard_suggests() {
	let budget = three_loans();
	let pinned = crate::account_type::pinned(
		&budget.data,
		&[(
			AccountId::new("loan_b"),
			veritas_domain::AccountLabel::OtherAsset,
		)],
	);
	let mut changed = budget;
	changed.data = pinned;
	let all = changed.suggestions(TODAY);
	assert!(
		find(&all, "kind:cat_loan_b")
			.is_none_or(|found| found.proposed.kind != Some(CategoryKind::DebtPrincipal)),
		"pinned as an asset, its payments are not debt principal"
	);
	assert!(find(&all, "kind:cat_loan_a").is_some());
}

// MIG-4.2 S2b

fn builds_over_a_year(budget: &mut Budget, category: &str, months: &[&str], amounts: &[i64]) {
	for (at, amount) in months.iter().zip(amounts) {
		budget.budget(category, at, *amount);
	}
}

const YEAR: [&str; 12] = [
	"2025-11", "2025-12", "2026-01", "2026-02", "2026-03", "2026-04", "2026-05", "2026-06",
	"2026-07", "2026-08", "2026-09", "2026-10",
];

#[test]
fn s2b_a_balance_that_builds_unevenly_is_shown_unticked_with_no_target() {
	let mut budget = goal_budget();
	budget.category("trip", "Trip", "everyday", 4.0);
	builds_over_a_year(
		&mut budget,
		"trip",
		&YEAR[..8],
		&[5_000, 5_000, 8_000, 5_000, 5_000, 8_000, 5_000, 5_000],
	);
	let all = budget.suggestions(TODAY);
	let found = find(&all, "goal:trip").expect("looks like a goal");
	assert_eq!(found.confidence, Confidence::Shown);
	assert_eq!(found.proposed.target, None);
	assert!(
		found
			.signals
			.iter()
			.any(|signal| signal.code == "s2b_builds")
	);
	assert!(
		budget.apply(TODAY, &tick(&["goal:trip"])).is_err(),
		"the target is required"
	);
}

fn figure_of(suggestion: &Suggestion, name: &str) -> i64 {
	suggestion
		.signals
		.iter()
		.flat_map(|signal| &signal.figures)
		.find(|figure| figure.name == name)
		.unwrap_or_else(|| panic!("no figure {name}"))
		.value
}

#[test]
fn s2b_states_the_end_of_last_month_and_holds_now_is_a_separate_figure_example_7c() {
	let mut budget = goal_budget();
	budget.category("repairs", "Home repairs", "everyday", 4.0);
	builds_over_a_year(
		&mut budget,
		"repairs",
		&YEAR[4..],
		&[3_000, 3_000, 4_000, 5_000, 5_000, 6_000, 8_000, 10_000],
	);
	budget.row("checking", "2026-08-10", -6_000, Some("repairs"), None);
	budget.budget("repairs", "2026-11", 5_000);
	let all = budget.suggestions(TODAY);
	let found = find(&all, "goal:repairs").expect("S2b holds");
	assert_eq!(found.confidence, Confidence::Shown);
	assert_eq!(found.proposed.target, None);
	for (name, value) in [
		("available_start", 0),
		("available_end", 38_000),
		("budgeted_months", 8),
		("months", 12),
		("spending_months", 1),
		("budgeted_total", 44_000),
		("spent_total", 6_000),
		("available_end_month", 202_610),
	] {
		assert_eq!(figure_of(found, name), value, "{name}");
	}
	assert_eq!(
		found.available_now,
		Some(Money::from_minor(43_000)),
		"H is this month's available, shown beside the target and never tested"
	);
	assert!(
		found
			.signals
			.iter()
			.all(|signal| !signal.text.contains("now")),
		"the signal never says now"
	);

	budget.row("checking", "2026-11-10", -40_000, Some("repairs"), None);
	let all = budget.suggestions(TODAY);
	let found = find(&all, "goal:repairs").expect("a purchase this month does not hide it");
	assert_eq!(found.available_now, Some(Money::from_minor(3_000)));
	assert_eq!(figure_of(found, "available_end"), 38_000);
}

#[test]
fn s2b_is_not_met_by_spending_or_a_balance_that_stays_small() {
	let mut spent = goal_budget();
	spent.category("trip", "Trip", "everyday", 4.0);
	builds_over_a_year(&mut spent, "trip", &YEAR[..8], &[5_000; 8]);
	for date in ["2026-03-10", "2026-05-10", "2026-08-10"] {
		spent.row("checking", date, -2_000, Some("trip"), None);
	}
	assert!(
		find(&spent.suggestions(TODAY), "goal:trip").is_none(),
		"three spending months is not rarely"
	);

	let mut fresh = goal_budget();
	fresh.category("trip", "Trip", "everyday", 4.0);
	builds_over_a_year(&mut fresh, "trip", &YEAR[..5], &[5_000; 5]);
	assert!(
		find(&fresh.suggestions(TODAY), "goal:trip").is_none(),
		"five budgeted months is not a habit"
	);
}

#[test]
fn goals_are_listed_with_explicit_targets_first_and_s2b_last() {
	let mut budget = goal_budget();
	budget.category("trip", "Trip", "everyday", 0.5);
	builds_over_a_year(&mut budget, "trip", &YEAR[..8], &[5_000; 8]);
	budget.note("vacation", "#goal 1000");
	let keys: Vec<String> = budget
		.suggestions(TODAY)
		.into_iter()
		.filter(|suggestion| suggestion.conversion == Conversion::Goal)
		.map(|suggestion| suggestion.key)
		.collect();
	assert_eq!(keys, ["goal:vacation", "goal:trip"]);
}

// GOAL-11 and GOAL-12

impl Budget {
	fn inputs_for<T>(&self, read: impl FnOnce(&Inputs<'_>) -> T) -> T {
		let sheet = EnvelopeSheet::compute(&self.data, day(TODAY)).unwrap();
		let classification = classify(&self.data);
		read(&Inputs {
			data: &self.data,
			sheet: &sheet,
			classification: &classification,
			today: day(TODAY),
			name_key: &key_fn,
		})
	}

	fn turn_into_goal(&self, category: &str, target: i64) -> Result<Vec<Row>, CoreError> {
		let sheet = EnvelopeSheet::compute(&self.data, day(TODAY)).unwrap();
		crate::migration::turn_into_goal(
			&self.data,
			&sheet,
			&crate::migration::GoalRequest {
				category: CategoryId::new(category),
				target: Money::from_minor(target),
				target_date: None,
				icon: None,
				color: None,
				write_note_in_actual: false,
				consent_show_goals_group: false,
			},
		)
	}
}

fn offer(budget: &Budget, category: &str) -> crate::migration::GoalOffer {
	budget
		.inputs_for(|inputs| crate::migration::goal_offer(inputs, &CategoryId::new(category)))
		.unwrap()
}

#[test]
fn any_envelope_turns_into_a_goal_prefilled_from_its_template() {
	let mut budget = goal_budget();
	budget.note("vacation", "#template 3000 by 2027-06");
	budget.budget("vacation", "2026-10", 120_000);
	let found = offer(&budget, "vacation");
	assert_eq!(found.refusal, None);
	assert_eq!(found.target, Some(Money::from_minor(300_000)));
	assert_eq!(found.target_date, Some(day("2027-06-30")));
	assert!(found.makes_goals_group);

	let rows = budget.turn_into_goal("vacation", 300_000).unwrap();
	assert!(
		!rows.iter().any(|row| matches!(row, Row::Transaction(_))),
		"GOAL-1: no transaction is written"
	);
	assert!(
		rows.iter()
			.any(|row| matches!(row, Row::Goal(goal) if goal.target.minor() == 300_000))
	);
	budget.commit(&rows);
	let moved = &budget.data.categories[&CategoryId::new("vacation")];
	assert_eq!(budget.data.category_groups[&moved.group].name, "Goals");
	assert!(budget.data.migration_applied.contains_key("goal:vacation"));
}

#[test]
fn an_envelope_with_no_template_needs_a_target() {
	let budget = goal_budget();
	let found = offer(&budget, "gas");
	assert_eq!(found.target, None);
	assert!(budget.turn_into_goal("gas", 0).is_err());
	assert!(budget.turn_into_goal("gas", 50_000).is_ok());
}

#[test]
fn income_and_kind_envelopes_are_refused_with_the_rulings_words() {
	let mut budget = goal_budget();
	budget.group("income", "Income", true, 0.0);
	budget.category("salary", "Salary", "income", 1.0);
	budget
		.data
		.categories
		.get_mut(&CategoryId::new("salary"))
		.unwrap()
		.is_income = true;
	assert_eq!(
		offer(&budget, "salary").refusal.as_deref(),
		Some("An income envelope can't be a goal.")
	);
	let rows = crate::kinds::set_kind(&budget.data, &CategoryId::new("gas"), CategoryKind::Savings)
		.unwrap();
	budget.commit(&rows);
	assert_eq!(
		offer(&budget, "gas").refusal.as_deref(),
		Some("Gas counts as savings, and only a spending envelope can be a goal.")
	);
	budget
		.data
		.categories
		.get_mut(&CategoryId::new("groceries"))
		.unwrap()
		.hidden = true;
	assert_eq!(
		offer(&budget, "groceries").refusal.as_deref(),
		Some("Show Groceries before turning it into a goal.")
	);
	budget.data.category_meta.insert(
		CategoryId::new("groceries"),
		veritas_domain::CategoryMeta {
			kind: None,
			tax_bucket: None,
			archived_on: Some(day(TODAY)),
		},
	);
	assert_eq!(
		offer(&budget, "groceries").refusal.as_deref(),
		Some("Groceries is archived, so bring it back before turning it into a goal."),
		"an archived envelope is brought back, not shown"
	);
}

#[test]
fn r_20_each_refusal_names_the_envelope_the_sheet_and_the_command_agree() {
	let mut budget = goal_budget();
	budget.group("income", "Income", true, 0.0);
	budget.category("paycheck", "Paycheck", "income", 1.0);
	budget.category("principal", "Loan principal", "everyday", 4.0);
	let rows = crate::kinds::set_kind(
		&budget.data,
		&CategoryId::new("principal"),
		CategoryKind::DebtPrincipal,
	)
	.unwrap();
	budget.commit(&rows);
	budget.category("gym", "Old gym", "everyday", 5.0);
	budget
		.data
		.categories
		.get_mut(&CategoryId::new("gym"))
		.unwrap()
		.hidden = true;
	budget.group("goals", "Goals", false, 2.0);
	budget.category("goal-vacation", "vacation", "goals", 1.0);
	budget.category("gift", "Gift fund", "goals", 2.0);

	let refused = [
		("paycheck", "An income envelope can't be a goal."),
		(
			"principal",
			"Loan principal counts as debt paydown, and only a spending envelope can be a goal.",
		),
		("gym", "Show Old gym before turning it into a goal."),
		(
			"vacation",
			"The Goals group already has an envelope named Vacation. Rename one of them first.",
		),
	];
	for (id, words) in refused {
		assert_eq!(offer(&budget, id).refusal.as_deref(), Some(words), "{id}");
		match budget.turn_into_goal(id, 100_000) {
			Err(CoreError::Invalid(message)) => assert_eq!(message, words, "{id}"),
			other => panic!("{id} was not refused: {other:?}"),
		}
	}

	assert_eq!(offer(&budget, "gift").refusal, None, "no clash with itself");
	let rows = budget.turn_into_goal("gift", 100_000).unwrap();
	budget.commit(&rows);
	assert_eq!(budget.data.goals.len(), 1);
	assert_eq!(
		budget.data.categories[&CategoryId::new("gift")].group,
		CategoryGroupId::new("goals"),
		"stays where it is in Goals"
	);
}

#[test]
fn a_goal_turns_back_into_an_envelope_in_its_old_group_and_loses_only_its_row() {
	let mut budget = goal_budget();
	let rows = budget.turn_into_goal("vacation", 300_000).unwrap();
	budget.commit(&rows);
	let goal = budget
		.data
		.goals
		.values()
		.next()
		.map(|goal| goal.id.clone())
		.unwrap();
	let confirm = budget
		.inputs_for(|inputs| crate::migration::envelope_offer(inputs, &goal))
		.unwrap();
	assert_eq!(confirm.group_name.as_deref(), Some("Everyday"));
	assert_eq!(confirm.refusal, None);
	let plan = budget
		.inputs_for(|inputs| crate::migration::turn_into_envelope(inputs, &goal, None))
		.unwrap();
	let RevertPlan::Rows { rows, .. } = plan else {
		panic!("rows");
	};
	assert!(!rows.iter().any(|row| matches!(row, Row::Transaction(_))));
	budget.commit(&rows);
	assert!(budget.data.goals.is_empty());
	assert!(!budget.data.migration_applied.contains_key("goal:vacation"));
	let back = &budget.data.categories[&CategoryId::new("vacation")];
	assert_eq!(budget.data.category_groups[&back.group].name, "Everyday");
}

#[test]
fn a_closed_goal_is_not_turned_back() {
	let mut budget = goal_budget();
	let rows = budget.turn_into_goal("vacation", 300_000).unwrap();
	budget.commit(&rows);
	let id = budget
		.data
		.goals
		.values()
		.next()
		.map(|goal| goal.id.clone())
		.unwrap();
	budget.data.goals.get_mut(&id).unwrap().status = veritas_domain::GoalStatus::Closed;
	let confirm = budget
		.inputs_for(|inputs| crate::migration::envelope_offer(inputs, &id))
		.unwrap();
	assert!(confirm.refusal.is_some());
	assert!(
		budget
			.inputs_for(|inputs| crate::migration::turn_into_envelope(inputs, &id, None))
			.is_err()
	);
}

// Rulings R-19, R-21 and R-23 (docs/finance/debt.md)

use veritas_domain::{Goal, GoalId, GoalStatus};

impl Budget {
	fn at<T>(&self, today: &str, read: impl FnOnce(&Inputs<'_>) -> T) -> T {
		let sheet = EnvelopeSheet::compute(&self.data, day(today)).unwrap();
		let classification = classify(&self.data);
		read(&Inputs {
			data: &self.data,
			sheet: &sheet,
			classification: &classification,
			today: day(today),
			name_key: &key_fn,
		})
	}

	fn goal_made_at(&self, today: &str, category: &str, target: i64, date: Option<&str>) -> Goal {
		let sheet = EnvelopeSheet::compute(&self.data, day(today)).unwrap();
		let rows = crate::migration::turn_into_goal(
			&self.data,
			&sheet,
			&crate::migration::GoalRequest {
				category: CategoryId::new(category),
				target: Money::from_minor(target),
				target_date: date.map(day),
				icon: None,
				color: None,
				write_note_in_actual: false,
				consent_show_goals_group: false,
			},
		)
		.unwrap();
		rows.into_iter()
			.find_map(|row| match row {
				Row::Goal(goal) => Some(goal),
				_ => None,
			})
			.expect("a goal row")
	}
}

fn repairs_budget() -> Budget {
	let mut budget = goal_budget();
	budget.category("repairs", "Car repairs", "everyday", 4.0);
	for at in [
		"2026-05", "2026-06", "2026-07", "2026-08", "2026-09", "2026-10",
	] {
		budget.budget("repairs", at, 5_000);
	}
	budget.budget("repairs", "2026-11", 0);
	budget.row("checking", "2026-11-05", -5_000, Some("repairs"), None);
	budget
}

#[test]
fn r_19_a_target_decides_reached_by_the_first_month_end_that_held_it() {
	let budget = repairs_budget();
	let found = offer(&budget, "repairs");
	assert_eq!(found.target, None);
	assert_eq!(
		found.available,
		Money::from_minor(25_000),
		"Holds $250.00 now"
	);
	assert!(!found.target_in_actual);

	let reached = budget.goal_made_at(TODAY, "repairs", 20_000, None);
	assert_eq!(reached.status, GoalStatus::Reached);
	assert_eq!(reached.reached_month, Some(month("2026-08")));
	let reached = budget.goal_made_at(TODAY, "repairs", 25_000, None);
	assert_eq!(reached.status, GoalStatus::Reached);
	assert_eq!(reached.reached_month, Some(month("2026-09")));
	let active = budget.goal_made_at(TODAY, "repairs", 28_000, None);
	assert_eq!(active.status, GoalStatus::Active);
	assert_eq!(
		active.reached_month, None,
		"October ended at 30000 but it holds 25000 now"
	);
}

#[test]
fn r_19_the_monthly_suggestion_rounds_up_over_the_months_left() {
	let budget = repairs_budget();
	let monthly = |target: i64| {
		budget
			.at(TODAY, |inputs| {
				super::goal::preview(
					inputs,
					&CategoryId::new("repairs"),
					Some(Money::from_minor(target)),
					Some(day("2027-03-31")),
				)
			})
			.unwrap()
			.and_then(|preview| preview.monthly)
	};
	assert_eq!(monthly(28_000), Some(Money::from_minor(600)));
	assert_eq!(monthly(28_001), Some(Money::from_minor(601)));
}

#[test]
fn r_21_money_moved_off_budget_is_counted_over_twelve_months_and_never_refused() {
	let mut budget = goal_budget();
	budget.account("savings", "Savings", true);
	for at in ["2026-08", "2026-09", "2026-10"] {
		budget.budget("vacation", at, 25_000);
	}
	for date in ["2026-08-20", "2026-09-20", "2026-10-20", "2025-11-30"] {
		budget.transfer("checking", "savings", "vacation", date, 25_000);
	}
	let found = offer(&budget, "vacation");
	assert_eq!(found.refusal, None);
	assert_eq!(found.moved_off_budget, Money::from_minor(75_000));
	assert_eq!(found.available, Money::ZERO, "Holds $0.00 now");
	assert_eq!(found.target, None);
	let goal = budget.goal_made_at(TODAY, "vacation", 300_000, None);
	assert_eq!(goal.status, GoalStatus::Active);
	assert_eq!(goal.reached_month, None);

	let mut inside = goal_budget();
	inside.account("savings", "Savings", true);
	inside.transfer("checking", "savings", "vacation", "2025-12-01", 25_000);
	assert_eq!(
		offer(&inside, "vacation").moved_off_budget,
		Money::from_minor(25_000),
		"the first day of the window is inside it"
	);
	let none = goal_budget();
	assert_eq!(offer(&none, "vacation").moved_off_budget, Money::ZERO);
}

fn wrapped_goal(budget: &mut Budget, id: &str, name: &str, target: i64, reached: &str) -> GoalId {
	budget.group("goals", "Goals", false, 9.0);
	budget.category(id, name, "goals", 1.0);
	let goal = GoalId::new(id);
	budget.data.goals.insert(
		goal.clone(),
		Goal {
			id: goal.clone(),
			category: CategoryId::new(id),
			target: Money::from_minor(target),
			target_date: None,
			icon: None,
			color: None,
			status: GoalStatus::Reached,
			reached_month: Some(month(reached)),
			closed_month: None,
			released_to: None,
			released: None,
			activity_seen_through: None,
			activity_seen_total: None,
			close_month_dismissed_available: None,
		},
	);
	goal
}

fn reached_in(budget: &Budget, year: i32, today: &str) -> Vec<(String, String)> {
	let classification = classify(&budget.data);
	veritas_forecast::wrapped(&budget.data, &classification, year, day(today))
		.unwrap()
		.reached_goals
		.into_iter()
		.map(|goal| (goal.name, goal.month.to_string()))
		.collect()
}

fn laptop_budget() -> (Budget, GoalId) {
	let mut budget = goal_budget();
	let laptop = wrapped_goal(&mut budget, "laptop", "New laptop", 150_000, "2027-02");
	wrapped_goal(&mut budget, "trip", "Trip", 100_000, "2027-09");
	wrapped_goal(&mut budget, "fund", "Old fund", 80_000, "2026-11");
	budget.note("laptop", "#goal 1500.00");
	(budget, laptop)
}

fn turn_back(budget: &mut Budget, today: &str, goal: &GoalId) {
	let plan = budget
		.at(today, |inputs| {
			crate::migration::turn_into_envelope(inputs, goal, None)
		})
		.unwrap();
	let RevertPlan::Rows { rows, .. } = plan else {
		panic!("rows");
	};
	budget.commit(&rows);
}

#[test]
fn r_23_turning_a_reached_goal_back_leaves_wrapped_for_the_year_it_was_reached() {
	let (mut budget, laptop) = laptop_budget();
	let today = "2027-11-22";
	assert_eq!(
		reached_in(&budget, 2027, today),
		[
			("New laptop".to_owned(), "2027-02".to_owned()),
			("Trip".to_owned(), "2027-09".to_owned())
		]
	);
	assert_eq!(reached_in(&budget, 2026, today).len(), 1);
	let confirm = budget
		.at(today, |inputs| {
			crate::migration::envelope_offer(inputs, &laptop)
		})
		.unwrap();
	assert_eq!(confirm.reached_year, Some(2027));
	assert_eq!(
		confirm.group_name, None,
		"made with New goal, so no group to go back to"
	);
	assert!(confirm.note_stays);

	turn_back(&mut budget, today, &laptop);
	assert_eq!(
		reached_in(&budget, 2027, today),
		[("Trip".to_owned(), "2027-09".to_owned())]
	);
	assert_eq!(reached_in(&budget, 2026, today).len(), 1);
}

#[test]
fn r_23_the_year_that_falls_is_the_reached_year_not_the_year_of_turning_back() {
	let (mut budget, laptop) = laptop_budget();
	let today = "2028-01-15";
	assert_eq!(reached_in(&budget, 2027, today).len(), 2);
	assert_eq!(reached_in(&budget, 2028, today).len(), 0);
	turn_back(&mut budget, today, &laptop);
	assert_eq!(reached_in(&budget, 2027, today).len(), 1);
	assert_eq!(reached_in(&budget, 2028, today).len(), 0);
}

#[test]
fn r_23_a_goal_never_reached_changes_no_wrapped_figure_and_the_confirm_has_no_year() {
	let (mut budget, _) = laptop_budget();
	let today = "2027-11-22";
	let pending = wrapped_goal(&mut budget, "boat", "Boat", 900_000, "2027-03");
	let goal = budget.data.goals.get_mut(&pending).unwrap();
	goal.status = GoalStatus::Active;
	goal.reached_month = None;
	let before = reached_in(&budget, 2027, today);
	let confirm = budget
		.at(today, |inputs| {
			crate::migration::envelope_offer(inputs, &pending)
		})
		.unwrap();
	assert_eq!(confirm.reached_year, None);
	turn_back(&mut budget, today, &pending);
	assert_eq!(reached_in(&budget, 2027, today), before);
}

#[test]
fn r_23_turned_into_a_goal_again_is_reached_only_when_it_holds_the_target() {
	let (mut budget, laptop) = laptop_budget();
	let today = "2027-11-22";
	budget.budget("laptop", "2027-02", 150_000);
	turn_back(&mut budget, today, &laptop);
	assert!(budget.data.goals.is_empty() || !budget.data.goals.contains_key(&laptop));
	let again = budget.goal_made_at(today, "laptop", 150_000, None);
	assert_eq!(again.status, GoalStatus::Reached);
	assert_eq!(again.reached_month, Some(month("2027-02")), "GOAL-9's scan");

	let (mut thin, laptop) = laptop_budget();
	thin.budget("laptop", "2027-11", 2_000);
	turn_back(&mut thin, today, &laptop);
	let again = thin.goal_made_at(today, "laptop", 150_000, None);
	assert_eq!(again.status, GoalStatus::Active);
	assert_eq!(again.reached_month, None);
}
