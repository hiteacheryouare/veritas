#![allow(dead_code)]

use std::path::{Path, PathBuf};

use veritas_actual::{Access, ImportOutcome, Store, import_actual_zip};
use veritas_domain::{AccountId, AccountRate, Change};
use veritas_domain::{
	AccountIdentity, AccountKind, AccountMeta, BudgetData, Cadence, CategoryEmoji, CivilDate, Goal,
	GoalId, GoalStatus, ImportSource, IncomeDelta, LoanPart, LoanPaymentPart, LoanPaymentPartId,
	MigrationApplied, Money, Scenario, ScenarioChange, ScenarioEvent, ScenarioEventId, ScenarioId,
	ScheduleId, ScheduleMeta, TransactionId, TransactionMeta, WidgetId, WidgetOverride, YearMonth,
};
use veritas_domain::{
	AiProposal, AiProposalDecision, ProposalChangeKey, ProposalDecision, ProposalId, ProposalSource,
};
use veritas_domain::{DashboardPageId, ReportCard, ReportCardId, ReportCardKind};
use veritas_providers::{
	ImportError, ImportInput, ImportOptions, ImportPlan, ImportProvider, OfxImport, PlanContent,
	QifImport, StagedTransactions,
};

#[path = "../../../veritas-domain/tests/support/interest_rows.rs"]
mod interest_rows;
use interest_rows::interest_rows;

pub fn fixture_path(relative: &str) -> PathBuf {
	Path::new(env!("CARGO_MANIFEST_DIR"))
		.join("../../fixtures/synthetic")
		.join(relative)
}

pub fn fixture_bytes(relative: &str) -> Vec<u8> {
	std::fs::read(fixture_path(relative)).unwrap()
}

pub fn parse_ofx(relative: &str) -> Result<ImportPlan, ImportError> {
	let bytes = fixture_bytes(relative);
	OfxImport.parse(
		&ImportInput {
			bytes: &bytes,
			file_name: relative,
		},
		&ImportOptions::default(),
	)
}

pub fn parse_qif(relative: &str, options: ImportOptions) -> Result<ImportPlan, ImportError> {
	let bytes = fixture_bytes(relative);
	QifImport.parse(
		&ImportInput {
			bytes: &bytes,
			file_name: relative,
		},
		&options,
	)
}

pub fn staged(plan: &ImportPlan) -> &StagedTransactions {
	match &plan.content {
		PlanContent::Transactions(staged) => staged,
		PlanContent::Budget { .. } => panic!("a transaction plan was expected"),
	}
}

/// A fixture budget, imported and loaded the way the app would.
pub fn load_fixture(name: &str) -> BudgetData {
	let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!(
		"providers-{name}-{}-{:?}",
		std::process::id(),
		std::thread::current().id()
	));
	let _ = std::fs::remove_dir_all(&dir);
	std::fs::create_dir_all(&dir).unwrap();
	let outcome = import_actual_zip(&fixture_path(&format!("{name}.zip")), &dir.join("budget"));
	let data = match outcome.unwrap() {
		ImportOutcome::Imported(budget) => {
			let mut store = Store::open(&budget.db_path, Access::ReadWrite).unwrap();
			store.adopt().unwrap();
			store.load().unwrap().data
		}
		other => panic!("the fixture should import, got {other:?}"),
	};
	let _ = std::fs::remove_dir_all(&dir);
	data
}

/// The same budget with one of each Veritas-only row, so a test reaches them.
pub fn with_veritas_rows(mut data: BudgetData) -> BudgetData {
	let account = data.accounts.keys().next().unwrap().clone();
	let category = data.categories.keys().next().unwrap().clone();
	let transaction = data.transactions.keys().next().unwrap().clone();
	data.account_identities.insert(
		account.clone(),
		AccountIdentity {
			emoji: Some("\u{1F3E6}".to_owned()),
			logo: None,
			image: Some((0..=255u8).collect()),
		},
	);
	data.category_emoji.insert(
		category.clone(),
		CategoryEmoji {
			emoji: Some("\u{1F955}".to_owned()),
		},
	);
	add_goal_scenario_and_meta(&mut data, &account, &category, &transaction);
	add_suggestion(&mut data);
	data.import_sources.insert(
		transaction,
		ImportSource {
			provider: "ofx".to_owned(),
			account,
			external_id: Some("20260105-1".to_owned()),
			fingerprint: Some("v1|a|2026-01-05|-450|cafe|0".to_owned()),
			batch: "batch-1".to_owned(),
		},
	);
	data
}

fn add_suggestion(data: &mut BudgetData) {
	let id = ProposalId::new("proposal-1");
	data.ai_proposals.insert(
		id.clone(),
		AiProposal {
			id: id.clone(),
			source: ProposalSource::Bridge,
			received_at: 1_794_225_600_002,
			text: r#"{"changes":[{"id":"c1"}]}"#.to_owned(),
		},
	);
	let key = ProposalChangeKey {
		proposal: id,
		change: "c1".to_owned(),
	};
	data.ai_decisions.insert(
		key.clone(),
		AiProposalDecision {
			key,
			decision: ProposalDecision::Rejected,
		},
	);
}

fn add_goal_scenario_and_meta(
	data: &mut BudgetData,
	account: &veritas_domain::AccountId,
	category: &veritas_domain::CategoryId,
	transaction: &veritas_domain::TransactionId,
) {
	let month = |year, month| YearMonth::new(year, month).unwrap();
	let goal = GoalId::new("goal-1");
	data.goals.insert(
		goal.clone(),
		Goal {
			id: goal.clone(),
			category: category.clone(),
			target: Money::from_minor(120_000),
			target_date: Some(CivilDate::new(2027, 6, 30).unwrap()),
			icon: Some("airplane".to_owned()),
			color: Some("#23169C".to_owned()),
			status: GoalStatus::Closed,
			reached_month: Some(month(2026, 3)),
			closed_month: Some(month(2026, 4)),
			released_to: Some(category.clone()),
			released: Some(Money::from_minor(-5)),
			activity_seen_through: Some(month(2026, 4)),
			activity_seen_total: Some(Money::from_minor(7_700)),
			close_month_dismissed_available: Some(Money::from_minor(1)),
		},
	);
	let date = CivilDate::new(2026, 2, 3).unwrap();
	let changes = [
		ScenarioChange::OneTime {
			date,
			account: account.clone(),
			category: Some(category.clone()),
			amount: Money::from_minor(-2_500),
		},
		ScenarioChange::OneTimeTransfer {
			date,
			from: account.clone(),
			to: account.clone(),
			amount: Money::from_minor(10_000),
		},
		ScenarioChange::Recurring {
			start: date,
			end_month: Some(month(2027, 1)),
			cadence: Cadence::EveryMonths(3),
			account: account.clone(),
			category: None,
			amount: Money::from_minor(-900),
		},
		ScenarioChange::Recurring {
			start: date,
			end_month: None,
			cadence: Cadence::EveryWeeks(2),
			account: account.clone(),
			category: Some(category.clone()),
			amount: Money::from_minor(450),
		},
		ScenarioChange::CategoryPercent {
			category: category.clone(),
			percent_bp: -1_250,
			start_month: month(2026, 5),
			end_month: Some(month(2026, 9)),
		},
		ScenarioChange::IncomeChange {
			account: account.clone(),
			category: None,
			change: IncomeDelta::Amount(Money::from_minor(30_000)),
			start_month: month(2026, 6),
			end_month: None,
		},
		ScenarioChange::IncomeChange {
			account: account.clone(),
			category: Some(category.clone()),
			change: IncomeDelta::Percent(-300),
			start_month: month(2026, 6),
			end_month: Some(month(2026, 12)),
		},
		ScenarioChange::GoalContribution {
			goal,
			amount: Money::from_minor(5_000),
			start_month: month(2026, 7),
			end_month: None,
		},
	];
	data.scenarios.insert(
		ScenarioId::new("scenario-1"),
		Scenario {
			id: ScenarioId::new("scenario-1"),
			name: "Raise and a trip".to_owned(),
			sort_order: 1_794_225_600_001.123_5,
			created_at: 1_794_225_600_001,
			events: changes
				.into_iter()
				.enumerate()
				.map(|(n, change)| ScenarioEvent {
					id: ScenarioEventId::new(format!("event-{n}")),
					change,
				})
				.collect(),
		},
	);
	let rate = AccountRate::first(account.clone(), 6_490_000);
	data.account_rates.insert(rate.key(), rate);
	data.account_meta.insert(
		account.clone(),
		AccountMeta {
			kind: Some(AccountKind::Liability),
			loan_payment: Some(Money::from_minor(123_456)),
			loan_payment_day: Some(15),
			lender: Some("Fernwood Credit Union".to_owned()),
			label: Some("mortgage".to_owned()),
			..Default::default()
		},
	);
	data.transaction_meta.insert(
		transaction.clone(),
		TransactionMeta {
			adjustment: true,
			needs_actual: Some("A rule action Veritas can't run.".to_owned()),
		},
	);
	let part = LoanPaymentPartId::new("part-1");
	data.loan_payment_parts.insert(
		part.clone(),
		LoanPaymentPart {
			id: part,
			payment: transaction.clone(),
			line: transaction.clone(),
			part: LoanPart::Escrow,
			loan: Some(veritas_domain::AccountId::new("part-loan")),
			computed: None,
			tombstone: false,
		},
	);
	data.schedule_meta.insert(
		ScheduleId::new("schedule-1"),
		ScheduleMeta {
			paused: true,
			display_name: Some("Rent".to_owned()),
			icon: Some("house".to_owned()),
			image: Some(vec![0x89, 0x50, 0]),
			filed_as: Some(veritas_domain::Filing::Scheduled),
		},
	);
	data.widget_overrides.insert(
		WidgetId::new("widget-1"),
		WidgetOverride {
			widget: WidgetId::new("widget-1"),
			native_type: "net-worth".to_owned(),
			native_meta: "{\"months\":12}".to_owned(),
			fingerprint: "abc123".to_owned(),
		},
	);
	data.statement_packets
		.insert(2027, r#"{"pages":[]}"#.to_owned());
	data.pins.insert("report:netProfit".to_owned(), 0);
	data.report_cards.insert(
		ReportCardId::new("card-1"),
		ReportCard {
			id: ReportCardId::new("card-1"),
			page: DashboardPageId::new("page-1"),
			kind: ReportCardKind::NetProfit,
			x: 4,
			y: -7,
			width: 4,
			height: 4,
			name: Some("Left over".to_owned()),
			period: Some("last-months:6".to_owned()),
			tombstone: false,
		},
	);
	let part_paid = veritas_domain::BillOccurrence {
		bill: ScheduleId::new("schedule-1"),
		date: CivilDate::new(2027, 3, 1).unwrap(),
		amount: Money::from_minor(-150_000),
		paid_from: Money::from_minor(-138_750),
	};
	data.bill_occurrences
		.insert((part_paid.bill.clone(), part_paid.date), part_paid);
	let part = veritas_domain::BillPayment {
		transaction: TransactionId::new("groceries"),
		bill: ScheduleId::new("schedule-1"),
		date: CivilDate::new(2027, 3, 1).unwrap(),
		through: Some(CivilDate::new(2027, 3, 8).unwrap()),
		undivided: true,
	};
	data.bill_payments.insert(part.transaction.clone(), part);
	let savings = AccountId::new("rates-savings");
	for row in interest_rows(&savings, account, category, transaction) {
		Change::put(data, row).apply(data);
	}
	data.migration_applied.insert(
		"goal:groceries".to_owned(),
		MigrationApplied {
			key: "goal:groceries".to_owned(),
			prior: "{\"template\":null}".to_owned(),
		},
	);
}
