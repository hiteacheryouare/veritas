//! veritas-actual as the command bus's Store: after any list of changes,
//! reloading the file gives exactly the memory the changes produced.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod common;

use common::{Scratch, fixture_db};
use veritas_actual::{Access, Store};
use veritas_domain::{
	Account, AccountId, BudgetCell, BudgetData, Category, CategoryId, CategoryMapping, Change,
	CivilDate, CoreError, Goal, GoalId, GoalStatus, Hold, Money, Note, Payee, PayeeId,
	PayeeMapping, Row, SplitRole, Store as _, StoreTransaction, Transaction, TransactionId,
	TransactionMeta, TransactionMetaRow, YearMonth,
};
use veritas_domain::{
	Cadence, IncomeDelta, Scenario, ScenarioChange, ScenarioEvent, ScenarioEventId, ScenarioId,
	ScenarioRow,
};

#[path = "../../veritas-domain/tests/support/interest_rows.rs"]
mod interest_rows;
use interest_rows::interest_rows;

fn perform(store: &mut Store, data: &mut BudgetData, rows: Vec<Row>) -> Result<(), CoreError> {
	let mut tx = store.begin()?;
	let mut changes: Vec<Change> = Vec::new();
	let mut planned = data.clone();
	for row in rows {
		let change = Change::put(&planned, row);
		tx.apply(&change)?;
		change.apply(&mut planned);
		changes.push(change);
	}
	tx.commit()?;
	*data = planned;
	Ok(())
}

#[test]
fn reloading_after_every_kind_of_change_matches_memory_r_rel_1() {
	let scratch = Scratch::new("trait-memory");
	let db = fixture_db("small", &scratch);
	let mut store = Store::open(&db, Access::ReadWrite).unwrap();
	store.adopt().unwrap();
	let mut data = store.load().unwrap().data;

	let account = Account {
		last_reconciled: None,
		id: AccountId::new("acct-cu"),
		name: "Credit union".to_owned(),
		off_budget: false,
		closed: false,
		group: None,
		sort_order: 9000.0,
		tombstone: false,
	};
	let transfer_payee = Payee {
		id: PayeeId::new("payee-cu"),
		name: String::new(),
		transfer_account: Some(account.id.clone()),
		favorite: false,
		learn_categories: true,
		tombstone: false,
	};
	let group = data
		.categories
		.values()
		.find(|c| !c.is_income)
		.unwrap()
		.group
		.clone();
	let category = Category {
		id: CategoryId::new("cat-pets"),
		name: "Pets".to_owned(),
		group,
		is_income: false,
		hidden: false,
		sort_order: 9000.0,
		tombstone: false,
	};
	perform(
		&mut store,
		&mut data,
		vec![
			Row::Account(account.clone()),
			Row::Payee(transfer_payee.clone()),
			Row::PayeeMapping(PayeeMapping {
				from: transfer_payee.id.clone(),
				to: transfer_payee.id.clone(),
			}),
			Row::Category(category.clone()),
			Row::CategoryMapping(CategoryMapping {
				from: category.id.clone(),
				to: category.id.clone(),
			}),
		],
	)
	.unwrap();

	let purchase = Transaction {
		id: TransactionId::new("txn-vet"),
		account: account.id.clone(),
		date: CivilDate::new(2026, 11, 3).unwrap(),
		amount: Money::from_minor(-8_500),
		payee: None,
		imported_payee: None,
		category: Some(category.id.clone()),
		notes: Some("Annual checkup".to_owned()),
		cleared: false,
		reconciled: false,
		split: SplitRole::None,
		transfer: None,
		schedule: None,
		starting_balance: false,
		sort_order: 1_794_225_600_001.0,
		tombstone: false,
		split_error: None,
	};
	let november = YearMonth::parse("2026-11").unwrap();
	perform(
		&mut store,
		&mut data,
		vec![
			Row::Transaction(purchase.clone()),
			Row::BudgetCell(BudgetCell {
				month: november,
				category: category.id.clone(),
				budgeted: Money::from_minor(10_000),
				carryover: false,
				goal: None,
				long_goal: false,
			}),
			Row::Hold(Hold {
				month: november,
				amount: Some(Money::from_minor(2_500)),
			}),
			Row::Note(Note {
				id: format!("budget-{november}"),
				text: Some("Vet visit".to_owned()),
			}),
			Row::TransactionMeta(TransactionMetaRow {
				transaction: purchase.id.clone(),
				meta: TransactionMeta {
					adjustment: false,
					needs_actual: Some("a rule set notes with a template".to_owned()),
				},
			}),
			Row::Goal(Goal {
				id: GoalId::new("goal-pets"),
				category: category.id.clone(),
				target: Money::from_minor(50_000),
				target_date: Some(CivilDate::new(2027, 6, 1).unwrap()),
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
			}),
		],
	)
	.unwrap();

	perform(
		&mut store,
		&mut data,
		vec![
			Row::Transaction(Transaction {
				amount: Money::from_minor(-9_250),
				cleared: true,
				..purchase.clone()
			}),
			Row::Hold(Hold {
				month: november,
				amount: None,
			}),
			Row::Account(Account {
				name: "Credit union checking".to_owned(),
				..account.clone()
			}),
		],
	)
	.unwrap();
	let deleted = Transaction {
		tombstone: true,
		..data.transactions[&purchase.id].clone()
	};
	perform(&mut store, &mut data, vec![Row::Transaction(deleted)]).unwrap();

	assert_eq!(store.load().unwrap().data, data);
	let (_, report) = store.open_audit().unwrap();
	assert!(report.is_clean(), "{report:?}");
}

#[test]
fn a_failed_change_leaves_nothing_behind_r_rel_1() {
	let scratch = Scratch::new("trait-rollback");
	let db = fixture_db("small", &scratch);
	let mut store = Store::open(&db, Access::ReadWrite).unwrap();
	let mut data = store.load().unwrap().data;
	let original = data.clone();
	let group = data.categories.values().next().unwrap().group.clone();
	let orphan = Category {
		id: CategoryId::new("cat-orphan"),
		name: "No mapping".to_owned(),
		group,
		is_income: false,
		hidden: false,
		sort_order: 1.0,
		tombstone: false,
	};
	let edited = Transaction {
		amount: Money::from_minor(1),
		..data.transactions.values().next().unwrap().clone()
	};
	let result = perform(
		&mut store,
		&mut data,
		vec![Row::Transaction(edited), Row::Category(orphan)],
	);
	assert!(matches!(result, Err(CoreError::Invalid(_))));
	assert_eq!(data, original);
	assert_eq!(store.load().unwrap().data, original);
}

#[test]
fn dropping_a_transaction_without_committing_rolls_it_back() {
	let scratch = Scratch::new("trait-drop");
	let db = fixture_db("small", &scratch);
	let mut store = Store::open(&db, Access::ReadWrite).unwrap();
	let data = store.load().unwrap().data;
	let edited = Transaction {
		amount: Money::from_minor(1),
		..data.transactions.values().next().unwrap().clone()
	};
	{
		let mut tx = store.begin().unwrap();
		tx.apply(&Change::put(&data, Row::Transaction(edited)))
			.unwrap();
	}
	assert_eq!(store.load().unwrap().data, data);
}

/// Names every Change variant, so a new one fails to compile here until the
/// test below writes it too.
fn variant(change: &Change) -> &'static str {
	match change {
		Change::Account(_) => "Account",
		Change::AccountGroup(_) => "AccountGroup",
		Change::CategoryGroup(_) => "CategoryGroup",
		Change::Category(_) => "Category",
		Change::Payee(_) => "Payee",
		Change::Transaction(_) => "Transaction",
		Change::Rule(_) => "Rule",
		Change::Schedule(_) => "Schedule",
		Change::NextDateReset(_) => "NextDateReset",
		Change::ScheduleJsonPaths(_) => "ScheduleJsonPaths",
		Change::ScheduleMeta(_) => "ScheduleMeta",
		Change::Tag(_) => "Tag",
		Change::BudgetCell(_) => "BudgetCell",
		Change::Hold(_) => "Hold",
		Change::Note(_) => "Note",
		Change::CategoryMapping(_) => "CategoryMapping",
		Change::PayeeMapping(_) => "PayeeMapping",
		Change::CategoryMeta(_) => "CategoryMeta",
		Change::AccountMeta(_) => "AccountMeta",
		Change::TransactionMeta(_) => "TransactionMeta",
		Change::LoanPaymentPart(_) => "LoanPaymentPart",
		Change::TaxTag(_) => "TaxTag",
		Change::Setting(_) => "Setting",
		Change::Goal(_) => "Goal",
		Change::CustomReport(_) => "CustomReport",
		Change::DashboardPage(_) => "DashboardPage",
		Change::Widget(_) => "Widget",
		Change::Scenario(_) => "Scenario",
		Change::WidgetOverride(_) => "WidgetOverride",
		Change::MigrationApplied(_) => "MigrationApplied",
		Change::GoalRemoval(_) => "GoalRemoval",
		Change::AccountIdentity(_) => "AccountIdentity",
		Change::CategoryEmoji(_) => "CategoryEmoji",
		Change::ImportSource(_) => "ImportSource",
		Change::AssetValuation(_) => "AssetValuation",
		Change::Card(_) => "Card",
		Change::CardMove(_) => "CardMove",
		Change::AiProposal(_) => "AiProposal",
		Change::AiDecision(_) => "AiDecision",
		Change::ReportCard(_) => "ReportCard",
		Change::StatementPacket(_) => "StatementPacket",
		Change::Pin(_) => "Pin",
		Change::BillOccurrence(_) => "BillOccurrence",
		Change::BillPayment(_) => "BillPayment",
		Change::AccountInterest(_) => "AccountInterest",
		Change::AccountRate(_) => "AccountRate",
		Change::InterestSpan(_) => "InterestSpan",
		Change::InterestPeriod(_) => "InterestPeriod",
		Change::UnpaidFigure(_) => "UnpaidFigure",
		Change::Format(_) => "Format",
	}
}

const EVERY_VARIANT: [&str; 50] = [
	"UnpaidFigure",
	"AccountInterest",
	"AccountRate",
	"InterestSpan",
	"InterestPeriod",
	"Account",
	"AccountGroup",
	"CategoryGroup",
	"Category",
	"Payee",
	"Transaction",
	"Rule",
	"Schedule",
	"NextDateReset",
	"ScheduleJsonPaths",
	"ScheduleMeta",
	"Tag",
	"BudgetCell",
	"Hold",
	"Note",
	"CategoryMapping",
	"PayeeMapping",
	"CategoryMeta",
	"AccountMeta",
	"TransactionMeta",
	"LoanPaymentPart",
	"TaxTag",
	"Setting",
	"Goal",
	"CustomReport",
	"DashboardPage",
	"Widget",
	"Scenario",
	"WidgetOverride",
	"MigrationApplied",
	"GoalRemoval",
	"AccountIdentity",
	"CategoryEmoji",
	"ImportSource",
	"AssetValuation",
	"Card",
	"CardMove",
	"AiProposal",
	"AiDecision",
	"ReportCard",
	"StatementPacket",
	"Pin",
	"BillOccurrence",
	"BillPayment",
	"Format",
];

/// One event of every kind the schema stores (R-FC-2).
fn every_scenario_event(account: &AccountId, category: &CategoryId) -> Vec<ScenarioEvent> {
	let month = YearMonth::parse("2027-01").unwrap();
	let event = |id: &str, change| ScenarioEvent {
		id: ScenarioEventId::new(id),
		change,
	};
	vec![
		event(
			"e1",
			ScenarioChange::OneTime {
				date: CivilDate::new(2027, 8, 10).unwrap(),
				account: account.clone(),
				category: Some(category.clone()),
				amount: Money::from_minor(-200_000),
			},
		),
		event(
			"e2",
			ScenarioChange::Recurring {
				start: CivilDate::new(2027, 6, 1).unwrap(),
				end_month: Some(YearMonth::parse("2027-12").unwrap()),
				cadence: Cadence::EveryWeeks(2),
				account: account.clone(),
				category: None,
				amount: Money::from_minor(-30_000),
			},
		),
		event(
			"e3",
			ScenarioChange::CategoryPercent {
				category: category.clone(),
				percent_bp: -1_000,
				start_month: month,
				end_month: None,
			},
		),
		event(
			"e4",
			ScenarioChange::IncomeChange {
				account: account.clone(),
				category: None,
				change: IncomeDelta::Percent(500),
				start_month: month,
				end_month: None,
			},
		),
		event(
			"e5",
			ScenarioChange::GoalContribution {
				goal: GoalId::new("v-goal"),
				amount: Money::from_minor(25_000),
				start_month: month,
				end_month: Some(month),
			},
		),
	]
}

#[test]
fn every_change_variant_is_created_then_edited_and_reloads_as_memory() {
	use veritas_domain::{
		AccountGroup, AccountGroupId, AccountKind, AccountMeta, AccountMetaRow, CategoryGroup,
		CategoryGroupId, CategoryKind, CategoryMeta, CategoryMetaRow, ConditionsOp, CustomReportId,
		CustomReportRow, DashboardPage, DashboardPageId, Rule, RuleId, RuleStage, Schedule,
		ScheduleId, Tag, TagId, Widget, WidgetId,
	};
	let scratch = Scratch::new("trait-every-variant");
	let db = fixture_db("small", &scratch);
	let mut store = Store::open(&db, Access::ReadWrite).unwrap();
	store.adopt().unwrap();
	let mut data = store.load().unwrap().data;
	let month = YearMonth::parse("2026-11").unwrap();

	let account = Account {
		last_reconciled: None,
		id: AccountId::new("v-acct"),
		name: "Brokerage".to_owned(),
		off_budget: true,
		closed: false,
		group: Some(AccountGroupId::new("v-group")),
		sort_order: 1.0,
		tombstone: false,
	};
	let payee = Payee {
		id: PayeeId::new("v-payee"),
		name: String::new(),
		transfer_account: Some(account.id.clone()),
		favorite: false,
		learn_categories: true,
		tombstone: false,
	};
	let group = CategoryGroup {
		id: CategoryGroupId::new("v-cat-group"),
		name: "Goals".to_owned(),
		is_income: false,
		hidden: false,
		sort_order: 1.0,
		tombstone: false,
	};
	let category = Category {
		id: CategoryId::new("v-cat"),
		name: "Car".to_owned(),
		group: group.id.clone(),
		is_income: false,
		hidden: false,
		sort_order: 1.0,
		tombstone: false,
	};
	let rule = Rule {
		id: RuleId::new("v-rule"),
		stage: RuleStage::Pre,
		conditions_op: ConditionsOp::And,
		conditions_json: "[]".to_owned(),
		actions_json: "[]".to_owned(),
		tombstone: false,
	};
	let schedule = Schedule {
		id: ScheduleId::new("v-schedule"),
		name: Some("Insurance".to_owned()),
		rule: rule.id.clone(),
		posts_transaction: false,
		completed: false,
		next_date: Some(CivilDate::new(2026, 12, 1).unwrap()),
		tombstone: false,
	};
	let transaction = Transaction {
		id: TransactionId::new("v-txn"),
		account: account.id.clone(),
		date: CivilDate::new(2026, 11, 5).unwrap(),
		amount: Money::from_minor(-1_000),
		payee: None,
		imported_payee: Some("ACME".to_owned()),
		category: None,
		notes: None,
		cleared: true,
		reconciled: false,
		split: SplitRole::None,
		transfer: None,
		schedule: Some(schedule.id.clone()),
		starting_balance: false,
		sort_order: 2.0,
		tombstone: false,
		split_error: None,
	};
	let created = vec![
		Row::AccountGroup(AccountGroup {
			id: AccountGroupId::new("v-group"),
			name: "Investments".to_owned(),
			sort_order: 1.0,
			tombstone: false,
		}),
		Row::Account(account.clone()),
		Row::Payee(payee.clone()),
		Row::PayeeMapping(PayeeMapping {
			from: payee.id.clone(),
			to: payee.id.clone(),
		}),
		Row::CategoryGroup(group.clone()),
		Row::Category(category.clone()),
		Row::CategoryMapping(CategoryMapping {
			from: category.id.clone(),
			to: category.id.clone(),
		}),
		Row::Rule(rule.clone()),
		Row::Schedule(schedule.clone()),
		Row::NextDateReset(veritas_domain::NextDateReset {
			schedule: schedule.id.clone(),
			date: Some(CivilDate::new(2027, 1, 1).unwrap()),
		}),
		Row::ScheduleJsonPaths(veritas_domain::ScheduleJsonPathsRow {
			schedule: schedule.id.clone(),
			paths: veritas_domain::ScheduleJsonPaths {
				payee: Some("$[0]".to_owned()),
				account: None,
				amount: Some("$[2]".to_owned()),
				date: Some("$[1]".to_owned()),
			},
		}),
		Row::ScheduleMeta(veritas_domain::ScheduleMetaRow {
			schedule: schedule.id.clone(),
			meta: veritas_domain::ScheduleMeta {
				paused: true,
				display_name: Some("Rent, flat".to_owned()),
				icon: Some("house".to_owned()),
				image: Some(vec![0x89, 0x50, 0]),
				filed_as: Some(veritas_domain::Filing::Scheduled),
			},
		}),
		Row::Transaction(transaction.clone()),
		Row::LoanPaymentPart(veritas_domain::LoanPaymentPart {
			id: veritas_domain::LoanPaymentPartId::new("v-part"),
			payment: transaction.id.clone(),
			line: transaction.id.clone(),
			part: veritas_domain::LoanPart::Interest,
			loan: Some(veritas_domain::AccountId::new("part-loan")),
			computed: None,
			tombstone: false,
		}),
		Row::Tag(Tag {
			id: TagId::new("v-tag"),
			name: "car".to_owned(),
			color: None,
			description: None,
			hidden: false,
			tombstone: false,
		}),
		Row::BudgetCell(BudgetCell {
			month,
			category: category.id.clone(),
			budgeted: Money::from_minor(5_000),
			carryover: false,
			goal: None,
			long_goal: false,
		}),
		Row::Hold(Hold {
			month,
			amount: Some(Money::from_minor(100)),
		}),
		Row::Note(Note {
			id: "v-note".to_owned(),
			text: Some("Renew in May".to_owned()),
		}),
		Row::CategoryMeta(CategoryMetaRow {
			category: category.id.clone(),
			meta: CategoryMeta {
				kind: Some(CategoryKind::Savings),
				tax_bucket: None,
				archived_on: None,
			},
		}),
		Row::AccountMeta(AccountMetaRow {
			account: account.id.clone(),
			meta: AccountMeta {
				kind: Some(AccountKind::Asset),
				..AccountMeta::default()
			},
		}),
		Row::TransactionMeta(TransactionMetaRow {
			transaction: transaction.id.clone(),
			meta: TransactionMeta {
				adjustment: true,
				needs_actual: None,
			},
		}),
		Row::TaxTag(veritas_domain::TaxTag {
			tag: "giving".to_owned(),
			bucket: Some("charitable".to_owned()),
		}),
		Row::Setting(veritas_domain::Setting {
			key: veritas_domain::SettingKey::EntityName,
			value: Some("The Household".to_owned()),
		}),
		Row::Goal(Goal {
			id: GoalId::new("v-goal"),
			category: category.id.clone(),
			target: Money::from_minor(100_000),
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
		}),
		Row::CustomReport(CustomReportRow {
			id: CustomReportId::new("v-report"),
			name: Some("Spending".to_owned()),
			start_date: Some("2026-01".to_owned()),
			end_date: Some("2026-06".to_owned()),
			date_static: Some(1),
			date_range: None,
			mode: Some("total".to_owned()),
			group_by: Some("Category".to_owned()),
			balance_type: Some("Payment".to_owned()),
			show_empty: Some(0),
			show_offbudget: Some(0),
			show_hidden: Some(0),
			show_uncategorized: Some(0),
			selected_categories: None,
			graph_type: Some("BarGraph".to_owned()),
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
		}),
		Row::DashboardPage(DashboardPage {
			id: DashboardPageId::new("v-page"),
			name: Some("Overview".to_owned()),
			tombstone: false,
			sort_order: data
				.dashboard_pages
				.values()
				.map(|page| page.sort_order)
				.fold(0.0, f64::max)
				+ 16384.0,
		}),
		Row::Scenario(ScenarioRow {
			id: ScenarioId::new("v-scenario"),
			scenario: Some(Scenario {
				id: ScenarioId::new("v-scenario"),
				name: "Vacation".to_owned(),
				sort_order: 1.0,
				created_at: 1_790_000_000_000,
				events: every_scenario_event(&account.id, &category.id),
			}),
		}),
		Row::Widget(Widget {
			id: WidgetId::new("v-widget"),
			kind: Some("net-worth-card".to_owned()),
			width: Some(4),
			height: Some(2),
			x: Some(0),
			y: Some(0),
			meta: Some("{\"name\":\"Net worth\"}".to_owned()),
			page: Some(DashboardPageId::new("v-page")),
			tombstone: false,
		}),
		Row::WidgetOverride(veritas_domain::WidgetOverrideRow {
			widget: WidgetId::new("v-widget"),
			value: Some(veritas_domain::WidgetOverride {
				widget: WidgetId::new("v-widget"),
				native_type: "net-worth-card".to_owned(),
				native_meta: "{\"name\":\"Net worth\"}".to_owned(),
				fingerprint: "ab".repeat(32),
			}),
		}),
		Row::ReportCard(veritas_domain::ReportCardRow {
			id: veritas_domain::ReportCardId::new("v-card"),
			value: Some(veritas_domain::ReportCard {
				id: veritas_domain::ReportCardId::new("v-card"),
				page: DashboardPageId::new("v-page"),
				kind: veritas_domain::ReportCardKind::NetProfit,
				x: 4,
				y: -7,
				width: 4,
				height: 4,
				name: Some("Left over".to_owned()),
				period: Some("last-months:6".to_owned()),
				tombstone: false,
			}),
		}),
		Row::StatementPacket(veritas_domain::StatementPacketRow {
			year: 2027,
			content: Some(r#"{"pages":[]}"#.to_owned()),
		}),
		Row::Pin(veritas_domain::PinRow {
			pin: "report:netProfit".to_owned(),
			position: Some(0),
		}),
		Row::BillOccurrence(
			veritas_domain::BillOccurrence {
				bill: ScheduleId::new("v-bill"),
				date: CivilDate::new(2026, 1, 5).unwrap(),
				amount: Money::from_minor(-150_000),
				paid_from: Money::from_minor(-138_750),
			}
			.into(),
		),
		Row::BillPayment(
			veritas_domain::BillPayment {
				transaction: transaction.id.clone(),
				bill: ScheduleId::new("v-bill"),
				date: CivilDate::new(2026, 1, 5).unwrap(),
				through: None,
				undivided: false,
			}
			.into(),
		),
		Row::MigrationApplied(veritas_domain::MigrationAppliedRow {
			key: "kind:v-category".to_owned(),
			value: Some(veritas_domain::MigrationApplied {
				key: "kind:v-category".to_owned(),
				prior: "{\"meta\":null}".to_owned(),
			}),
		}),
		Row::AccountIdentity(veritas_domain::AccountIdentityRow {
			account: account.id.clone(),
			value: Some(veritas_domain::AccountIdentity {
				emoji: Some("🏦".to_owned()),
				logo: None,
				image: None,
			}),
		}),
		Row::CategoryEmoji(veritas_domain::CategoryEmojiRow {
			category: category.id.clone(),
			value: Some(veritas_domain::CategoryEmoji {
				emoji: Some("🛒".to_owned()),
			}),
		}),
		Row::ImportSource(veritas_domain::ImportSourceRow {
			transaction: transaction.id.clone(),
			value: Some(veritas_domain::ImportSource {
				provider: "ofx".to_owned(),
				account: account.id.clone(),
				external_id: Some("FIT-1".to_owned()),
				fingerprint: None,
				batch: "batch-1".to_owned(),
			}),
		}),
		Row::AssetValuation(veritas_domain::AssetValuationRow {
			id: veritas_domain::ValuationId::new("v-value"),
			value: Some(veritas_domain::AssetValuation {
				id: veritas_domain::ValuationId::new("v-value"),
				account: account.id.clone(),
				date: CivilDate::new(2026, 3, 31).unwrap(),
				value: Money::from_minor(1_250_000),
				source: veritas_domain::ValuationSource::Statement,
				note: Some("Q1 statement".to_owned()),
				needs_review: false,
				previous_value: None,
				release: 0,
				created_at: 1_767_000_000_000,
			}),
		}),
		Row::Card(veritas_domain::CardRow {
			id: veritas_domain::CardId::new("card-1"),
			value: Some(veritas_domain::Card {
				id: veritas_domain::CardId::new("card-1"),
				kind: veritas_domain::CardKind::Credit,
				account: Some(account.id.clone()),
				name: Some("Travel card".to_owned()),
				design: "rosette".to_owned(),
				colorway: 1,
				picture: None,
				expiry: veritas_domain::CardExpiry::from_stored("2029-06"),
				sort_order: 2.5,
				envelope: None,
				follows_purchases: true,
				last_four: Some("0042".to_owned()),
				name_on_card: Some("ROWAN PIKE".to_owned()),
				put_away_on: None,
			}),
		}),
		Row::CardMove(veritas_domain::CardMoveRow {
			transaction: transaction.id.clone(),
			value: Some(veritas_domain::CardMove {
				transaction: transaction.id.clone(),
				account: account.id.clone(),
				other_account: None,
				envelope: category.id.clone(),
				other: None,
				month: YearMonth::parse("2026-01").unwrap(),
				amount: Money::from_minor(4000),
				owed: Money::from_minor(250),
			}),
		}),
		Row::AiProposal(veritas_domain::AiProposalRow {
			id: veritas_domain::ProposalId::new("proposal-1"),
			value: Some(veritas_domain::AiProposal {
				id: veritas_domain::ProposalId::new("proposal-1"),
				source: veritas_domain::ProposalSource::Paste,
				received_at: 1_760_000_000_000,
				text: "{}".to_owned(),
			}),
		}),
		Row::AiDecision(veritas_domain::AiDecisionRow {
			key: veritas_domain::ProposalChangeKey {
				proposal: veritas_domain::ProposalId::new("proposal-1"),
				change: "c1".to_owned(),
			},
			value: Some(veritas_domain::ProposalDecision::Approved),
		}),
		Row::Format(veritas_domain::FormatPrefs {
			number_format: Some("dot-comma".to_owned()),
			hide_fraction: true,
			hide_fraction_pref: Some("true".to_owned()),
			currency_code: Some("EUR".to_owned()),
			symbol_position: Some("after".to_owned()),
			symbol_space: Some("true".to_owned()),
		}),
	];
	let created: Vec<Row> = created
		.into_iter()
		.chain(interest_rows(
			&AccountId::new("v-savings"),
			&account.id,
			&category.id,
			&transaction.id,
		))
		.collect();
	let mut seen = std::collections::BTreeSet::new();
	let mut run = |data: &mut BudgetData, rows: Vec<Row>| {
		let mut tx = store.begin().unwrap();
		let mut planned = data.clone();
		for row in rows {
			let change = Change::put(&planned, row);
			seen.insert(variant(&change));
			tx.apply(&change).unwrap();
			change.apply(&mut planned);
		}
		tx.commit().unwrap();
		*data = planned;
	};
	run(&mut data, created.clone());

	// Every row again with a field changed, so each one takes the update path.
	// The mappings are repointed, as a merge would.
	let other_category = data
		.categories
		.keys()
		.find(|id| **id != category.id)
		.unwrap()
		.clone();
	let other_payee = data
		.payees
		.keys()
		.find(|id| **id != payee.id)
		.unwrap()
		.clone();
	let edited: Vec<Row> = created
		.into_iter()
		.map(|row| match row {
			Row::NextDateReset(row) => Row::NextDateReset(veritas_domain::NextDateReset {
				date: Some(CivilDate::new(2027, 2, 1).unwrap()),
				..row
			}),
			Row::ScheduleJsonPaths(mut row) => {
				row.paths.account = Some("$[3]".to_owned());
				Row::ScheduleJsonPaths(row)
			}
			Row::ScheduleMeta(row) => Row::ScheduleMeta(veritas_domain::ScheduleMetaRow {
				meta: veritas_domain::ScheduleMeta {
					paused: false,
					display_name: None,
					icon: Some("🏠".to_owned()),
					image: None,
					filed_as: Some(veritas_domain::Filing::Bill),
				},
				..row
			}),
			Row::LoanPaymentPart(row) => Row::LoanPaymentPart(veritas_domain::LoanPaymentPart {
				part: veritas_domain::LoanPart::Escrow,
				..row
			}),
			Row::AccountGroup(row) => Row::AccountGroup(AccountGroup {
				name: "Brokerage".to_owned(),
				..row
			}),
			Row::Account(row) => Row::Account(Account {
				closed: true,
				..row
			}),
			Row::Payee(row) => Row::Payee(Payee {
				favorite: true,
				..row
			}),
			Row::CategoryGroup(row) => Row::CategoryGroup(CategoryGroup {
				hidden: true,
				..row
			}),
			Row::Category(row) => Row::Category(Category {
				name: "Car fund".to_owned(),
				..row
			}),
			Row::CategoryMapping(row) => Row::CategoryMapping(CategoryMapping {
				to: other_category.clone(),
				..row
			}),
			Row::PayeeMapping(row) => Row::PayeeMapping(PayeeMapping {
				to: other_payee.clone(),
				..row
			}),
			Row::Rule(row) => Row::Rule(Rule {
				conditions_op: ConditionsOp::Or,
				..row
			}),
			Row::Schedule(row) => Row::Schedule(Schedule {
				next_date: Some(CivilDate::new(2027, 1, 1).unwrap()),
				completed: true,
				..row
			}),
			Row::Transaction(row) => Row::Transaction(Transaction {
				notes: Some("Six months".to_owned()),
				..row
			}),
			Row::Tag(row) => Row::Tag(Tag {
				color: Some("#336699".to_owned()),
				..row
			}),
			Row::BudgetCell(row) => Row::BudgetCell(BudgetCell {
				carryover: true,
				long_goal: true,
				..row
			}),
			Row::Hold(row) => Row::Hold(Hold {
				amount: None,
				..row
			}),
			Row::Note(row) => Row::Note(Note { text: None, ..row }),
			Row::CategoryMeta(row) => Row::CategoryMeta(CategoryMetaRow {
				meta: CategoryMeta {
					tax_bucket: Some("hsa".to_owned()),
					..row.meta
				},
				..row
			}),
			Row::AccountMeta(row) => Row::AccountMeta(AccountMetaRow {
				meta: AccountMeta {
					lender: Some("Credit union".to_owned()),
					..row.meta
				},
				..row
			}),
			Row::TransactionMeta(row) => Row::TransactionMeta(TransactionMetaRow {
				meta: TransactionMeta {
					adjustment: true,
					needs_actual: Some("formula action".to_owned()),
				},
				..row
			}),
			Row::TaxTag(row) => Row::TaxTag(veritas_domain::TaxTag {
				bucket: Some("medical".to_owned()),
				..row
			}),
			Row::Setting(row) => Row::Setting(veritas_domain::Setting {
				value: Some("Household, LLC".to_owned()),
				..row
			}),
			Row::Goal(row) => Row::Goal(Goal {
				status: GoalStatus::Reached,
				reached_month: Some(month),
				..row
			}),
			Row::CustomReport(row) => Row::CustomReport(CustomReportRow {
				name: Some("Spending this year".to_owned()),
				group_by: Some("Group".to_owned()),
				..row
			}),
			Row::DashboardPage(row) => Row::DashboardPage(DashboardPage {
				name: Some("Money".to_owned()),
				..row
			}),
			Row::Scenario(row) => {
				let mut scenario = row.scenario.clone().unwrap();
				scenario.name = "Vacation, later".to_owned();
				scenario.events.remove(0);
				scenario.events[0].change = ScenarioChange::IncomeChange {
					account: account.id.clone(),
					category: None,
					change: IncomeDelta::Amount(Money::from_minor(50_000)),
					start_month: month,
					end_month: None,
				};
				scenario.events.push(ScenarioEvent {
					id: ScenarioEventId::new("e6"),
					change: ScenarioChange::Recurring {
						start: CivilDate::new(2027, 2, 1).unwrap(),
						end_month: None,
						cadence: Cadence::EveryMonths(1),
						account: account.id.clone(),
						category: Some(category.id.clone()),
						amount: Money::from_minor(-9_000),
					},
				});
				Row::Scenario(ScenarioRow {
					scenario: Some(scenario),
					..row
				})
			}
			Row::Widget(row) => Row::Widget(Widget {
				x: Some(6),
				width: Some(6),
				..row
			}),
			Row::WidgetOverride(row) => Row::WidgetOverride(veritas_domain::WidgetOverrideRow {
				value: row.value.map(|value| veritas_domain::WidgetOverride {
					fingerprint: "cd".repeat(32),
					..value
				}),
				..row
			}),
			Row::MigrationApplied(row) => {
				Row::MigrationApplied(veritas_domain::MigrationAppliedRow { value: None, ..row })
			}
			Row::GoalRemoval(row) => Row::GoalRemoval(row),
			Row::AccountIdentity(row) => Row::AccountIdentity(veritas_domain::AccountIdentityRow {
				value: Some(veritas_domain::AccountIdentity {
					emoji: None,
					logo: None,
					image: Some(vec![0, 1, 2, 255]),
				}),
				..row
			}),
			Row::CategoryEmoji(row) => Row::CategoryEmoji(veritas_domain::CategoryEmojiRow {
				value: Some(veritas_domain::CategoryEmoji { emoji: None }),
				..row
			}),
			Row::ImportSource(row) => Row::ImportSource(veritas_domain::ImportSourceRow {
				value: row.value.map(|value| veritas_domain::ImportSource {
					external_id: None,
					fingerprint: Some("v1|a|2026-01-05|-450|cafe|0".to_owned()),
					..value
				}),
				..row
			}),
			Row::AssetValuation(row) => Row::AssetValuation(veritas_domain::AssetValuationRow {
				value: row.value.map(|value| veritas_domain::AssetValuation {
					value: Money::from_minor(1_300_000),
					needs_review: true,
					previous_value: Some(Money::from_minor(1_250_000)),
					release: 1,
					..value
				}),
				..row
			}),
			Row::Card(row) => Row::Card(veritas_domain::CardRow {
				value: row.value.map(|value| veritas_domain::Card {
					design: "ripple".to_owned(),
					expiry: None,
					last_four: None,
					..value
				}),
				..row
			}),
			Row::CardMove(row) => Row::CardMove(veritas_domain::CardMoveRow {
				value: row.value.map(|value| veritas_domain::CardMove {
					other: Some(value.envelope.clone()),
					amount: Money::from_minor(-2500),
					owed: Money::from_minor(7),
					..value
				}),
				..row
			}),
			Row::AiProposal(row) => Row::AiProposal(veritas_domain::AiProposalRow {
				value: row.value.map(|value| veritas_domain::AiProposal {
					text: r#"{"changes":[]}"#.to_owned(),
					..value
				}),
				..row
			}),
			Row::AiDecision(row) => Row::AiDecision(veritas_domain::AiDecisionRow {
				value: Some(veritas_domain::ProposalDecision::Rejected),
				..row
			}),
			Row::ReportCard(row) => Row::ReportCard(veritas_domain::ReportCardRow {
				value: row.value.map(|value| veritas_domain::ReportCard {
					period: None,
					tombstone: true,
					..value
				}),
				..row
			}),
			Row::BillOccurrence(row) => Row::BillOccurrence(veritas_domain::BillOccurrenceRow {
				value: row.value.map(|value| veritas_domain::BillOccurrence {
					amount: Money::from_minor(-90_000),
					paid_from: Money::from_minor(-90_000),
					..value
				}),
				..row
			}),
			Row::AccountInterest(mut row) => {
				let settings = row.value.as_mut().unwrap();
				settings.interest_day = 7;
				settings.active = !settings.active;
				Row::AccountInterest(row)
			}
			Row::AccountRate(mut row) => {
				row.value.as_mut().unwrap().rate_e8 = 0;
				Row::AccountRate(row)
			}
			Row::InterestSpan(mut row) => {
				row.value.as_mut().unwrap().until = None;
				Row::InterestSpan(row)
			}
			Row::InterestPeriod(mut row) => {
				row.value.as_mut().unwrap().computed = Some(Money::from_minor(-9));
				Row::InterestPeriod(row)
			}
			Row::UnpaidFigure(mut row) => {
				row.value.as_mut().unwrap().computed = Some(Money::from_minor(-9));
				Row::UnpaidFigure(row)
			}
			Row::BillPayment(row) => Row::BillPayment(veritas_domain::BillPaymentRow {
				value: row.value.map(|value| veritas_domain::BillPayment {
					date: CivilDate::new(2026, 2, 5).unwrap(),
					through: Some(CivilDate::new(2026, 3, 5).unwrap()),
					undivided: true,
					..value
				}),
				..row
			}),
			Row::StatementPacket(row) => Row::StatementPacket(veritas_domain::StatementPacketRow {
				content: Some(r#"{"pages":[],"notes":{}}"#.to_owned()),
				..row
			}),
			Row::Pin(row) => Row::Pin(veritas_domain::PinRow {
				position: Some(3),
				..row
			}),
			Row::Format(row) => Row::Format(veritas_domain::FormatPrefs {
				hide_fraction: false,
				hide_fraction_pref: Some("false".to_owned()),
				symbol_space: None,
				..row
			}),
		})
		.chain([Row::GoalRemoval(veritas_domain::GoalRemoval {
			id: GoalId::new("v-goal"),
			goal: None,
		})])
		.collect();
	run(&mut data, edited);

	assert_eq!(seen.into_iter().collect::<Vec<_>>(), {
		let mut all = EVERY_VARIANT.to_vec();
		all.sort_unstable();
		all
	});
	assert_eq!(store.load().unwrap().data, data);

	// Deleting the scenario removes its rows from both tables.
	perform(
		&mut store,
		&mut data,
		vec![Row::Scenario(ScenarioRow {
			id: ScenarioId::new("v-scenario"),
			scenario: None,
		})],
	)
	.unwrap();
	assert!(data.scenarios.is_empty());
	assert_eq!(store.load().unwrap().data, data);
}

#[test]
fn a_scenario_event_the_store_cant_read_is_skipped_and_reported_d50() {
	let scratch = Scratch::new("trait-scenario-skip");
	let db = fixture_db("small", &scratch);
	let mut store = Store::open(&db, Access::ReadWrite).unwrap();
	store.adopt().unwrap();
	drop(store);
	let conn = rusqlite::Connection::open(&db).unwrap();
	conn.execute_batch(
		"INSERT INTO veritas_scenario (id, name, created_at) VALUES ('s', 'Raise', 1);
		 INSERT INTO veritas_scenario_event (id, scenario_id, kind, amount, start_month)
		 VALUES ('bad', 's', 'one_time', 100, '2027-01');
		 INSERT INTO veritas_scenario_event (id, scenario_id, kind, goal_id, amount, start_month)
		 VALUES ('orphan', 'gone', 'goal_contribution', 'g', 100, '2027-01');
		 INSERT INTO veritas_scenario_event (id, scenario_id, kind, category_id, percent_bp, start_month)
		 VALUES ('ok', 's', 'category_percent', 'c', 500, '2027-01');",
	)
	.unwrap();
	drop(conn);
	let loaded = Store::open(&db, Access::ReadWrite).unwrap().load().unwrap();
	let scenario = &loaded.data.scenarios[&ScenarioId::new("s")];
	assert_eq!(scenario.events.len(), 1);
	assert_eq!(scenario.events[0].id, ScenarioEventId::new("ok"));
	let skipped: Vec<_> = loaded
		.report
		.skipped
		.iter()
		.filter(|row| row.table == "veritas_scenario_event")
		.map(|row| row.id.as_deref().unwrap())
		.collect();
	assert_eq!(skipped, ["bad", "orphan"]);
}
