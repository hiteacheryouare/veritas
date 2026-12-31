#![allow(dead_code)]

use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

use veritas_domain::AccountRate;
use veritas_domain::*;
use veritas_store::{OriginFile, WorkingCopy};

#[path = "../../../veritas-domain/tests/support/interest_rows.rs"]
mod interest_rows;
use interest_rows::interest_rows;

pub struct Scratch(pub PathBuf);

static NEXT: AtomicU64 = AtomicU64::new(0);

impl Scratch {
	pub fn new(label: &str) -> Scratch {
		let path = Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!(
			"store-{label}-{}-{}",
			std::process::id(),
			NEXT.fetch_add(1, Ordering::Relaxed)
		));
		let _ = std::fs::remove_dir_all(&path);
		std::fs::create_dir_all(&path).unwrap();
		Scratch(path)
	}

	pub fn join(&self, name: &str) -> PathBuf {
		self.0.join(name)
	}

	/// Every name in the folder, sorted.
	pub fn listing(&self) -> Vec<String> {
		let mut names: Vec<String> = std::fs::read_dir(&self.0)
			.unwrap()
			.map(|entry| entry.unwrap().file_name().into_string().unwrap())
			.collect();
		names.sort();
		names
	}
}

impl Drop for Scratch {
	fn drop(&mut self) {
		let _ = std::fs::remove_dir_all(&self.0);
	}
}

pub fn date(y: i32, m: u32, d: u32) -> CivilDate {
	CivilDate::new(y, m, d).unwrap()
}

pub fn month(y: i32, m: u32) -> YearMonth {
	YearMonth::new(y, m).unwrap()
}

pub fn money(minor: i64) -> Money {
	Money::from_minor(minor)
}

/// A budget with at least one row in every map, and the values a codec gets
/// wrong first: NULLs, extremes, negative and fractional sort orders,
/// non-ASCII text, an empty string and a blob.
pub fn every_map() -> BudgetData {
	let mut data = BudgetData::empty(BudgetType::Envelope);
	let account = AccountId::new("acct-1");
	let group = CategoryGroupId::new("group-1");
	let category = CategoryId::new("cat-1");
	let payee = PayeeId::new("payee-1");
	let schedule = ScheduleId::new("sched-1");
	let rule = RuleId::new("rule-1");
	data.format = FormatPrefs {
		number_format: Some("dot-comma".to_owned()),
		hide_fraction: true,
		hide_fraction_pref: Some("true".to_owned()),
		currency_code: Some("EUR".to_owned()),
		symbol_position: Some("after".to_owned()),
		symbol_space: None,
	};
	data.accounts.insert(
		account.clone(),
		Account {
			id: account.clone(),
			name: "Girokonto — Haushalt 🏠".to_owned(),
			off_budget: false,
			closed: false,
			group: Some(AccountGroupId::new("ag-1")),
			sort_order: -1.5e-7,
			tombstone: false,
			last_reconciled: Some("1765584000000".to_owned()),
		},
	);
	data.accounts.insert(
		AccountId::new("acct-2"),
		Account {
			id: AccountId::new("acct-2"),
			name: String::new(),
			off_budget: true,
			closed: true,
			group: None,
			sort_order: f64::INFINITY,
			tombstone: true,
			last_reconciled: None,
		},
	);
	data.account_groups.insert(
		AccountGroupId::new("ag-1"),
		AccountGroup {
			id: AccountGroupId::new("ag-1"),
			name: "Cash".to_owned(),
			sort_order: 16384.0,
			tombstone: false,
		},
	);
	data.category_groups.insert(
		group.clone(),
		CategoryGroup {
			id: group.clone(),
			name: "Bills".to_owned(),
			is_income: false,
			hidden: true,
			sort_order: 1.0,
			tombstone: false,
		},
	);
	data.categories.insert(
		category.clone(),
		Category {
			id: category.clone(),
			name: "Rent".to_owned(),
			group: group.clone(),
			is_income: false,
			hidden: false,
			sort_order: 2.25,
			tombstone: false,
		},
	);
	data.payees.insert(
		payee.clone(),
		Payee {
			id: payee.clone(),
			name: "Landlord \"Quoted\" 'n' \\slash".to_owned(),
			transfer_account: Some(account.clone()),
			favorite: true,
			learn_categories: false,
			tombstone: false,
		},
	);
	let parent = Transaction {
		id: TransactionId::new("tx-parent"),
		account: account.clone(),
		date: date(2026, 10, 31),
		amount: money(i64::MIN),
		payee: Some(payee.clone()),
		imported_payee: Some("LANDLORD*123".to_owned()),
		category: None,
		notes: Some("line one\nline two".to_owned()),
		cleared: true,
		reconciled: true,
		split: SplitRole::Parent,
		transfer: None,
		schedule: Some(schedule.clone()),
		starting_balance: false,
		sort_order: 1_794_000_000_000.5,
		tombstone: false,
		split_error: Some(
			r#"{"type":"SplitTransactionError","version":1,"difference":5}"#.to_owned(),
		),
	};
	let child = Transaction {
		id: TransactionId::new("tx-child"),
		amount: money(i64::MAX),
		split: SplitRole::Child {
			parent: parent.id.clone(),
		},
		category: Some(category.clone()),
		transfer: Some(TransactionId::new("tx-gone")),
		schedule: None,
		payee: None,
		imported_payee: None,
		notes: None,
		cleared: false,
		reconciled: false,
		starting_balance: true,
		tombstone: true,
		split_error: None,
		date: date(1, 1, 1),
		..parent.clone()
	};
	data.transactions.insert(parent.id.clone(), parent);
	data.transactions.insert(child.id.clone(), child);
	data.budget_cells.insert(
		(month(2026, 10), category.clone()),
		BudgetCell {
			month: month(2026, 10),
			category: category.clone(),
			budgeted: money(-12_345),
			carryover: true,
			goal: Some(money(50_000)),
			long_goal: true,
		},
	);
	data.budget_cells.insert(
		(month(2026, 11), category.clone()),
		BudgetCell {
			month: month(2026, 11),
			category: category.clone(),
			budgeted: Money::ZERO,
			carryover: false,
			goal: None,
			long_goal: false,
		},
	);
	data.holds.insert(month(2026, 10), Some(money(2500)));
	data.holds.insert(month(2026, 11), None);
	data.rules.insert(
		rule.clone(),
		Rule {
			id: rule.clone(),
			stage: RuleStage::Pre,
			conditions_op: ConditionsOp::Or,
			conditions_json: r#"[{"op":"is","field":"payee","value":"payee-1"}]"#.to_owned(),
			actions_json: "[]".to_owned(),
			tombstone: false,
		},
	);
	data.schedules.insert(
		schedule.clone(),
		Schedule {
			id: schedule.clone(),
			name: None,
			rule: rule.clone(),
			posts_transaction: true,
			completed: false,
			next_date: Some(date(2026, 12, 3)),
			tombstone: false,
		},
	);
	data.tags.insert(
		TagId::new("tag-1"),
		Tag {
			id: TagId::new("tag-1"),
			name: "vacation".to_owned(),
			color: Some("#ff0000".to_owned()),
			description: None,
			hidden: true,
			tombstone: false,
		},
	);
	data.notes
		.insert("account-acct-1".to_owned(), Some("note ✍️".to_owned()));
	data.notes.insert("budget-202610".to_owned(), None);
	data.category_mapping
		.insert(category.clone(), category.clone());
	data.category_mapping
		.insert(CategoryId::new("cat-merged"), category.clone());
	data.payee_mapping.insert(payee.clone(), payee.clone());
	data.category_meta.insert(
		category.clone(),
		CategoryMeta {
			kind: Some(CategoryKind::DebtPrincipal),
			tax_bucket: Some("medical".to_owned()),
			archived_on: Some(date(2026, 1, 2)),
		},
	);
	data.category_meta.insert(
		CategoryId::new("cat-plain"),
		CategoryMeta {
			kind: None,
			tax_bucket: None,
			archived_on: None,
		},
	);
	let rate = AccountRate::first(account.clone(), 6_750_000);
	data.account_rates.insert(rate.key(), rate);
	data.account_meta.insert(
		account.clone(),
		AccountMeta {
			kind: Some(AccountKind::Liability),
			loan_payment: Some(money(150_000)),
			loan_payment_day: Some(255),
			lender: Some("Bank".to_owned()),
			label: Some("future-code".to_owned()),
			..Default::default()
		},
	);
	data.transaction_meta.insert(
		TransactionId::new("tx-parent"),
		TransactionMeta {
			adjustment: true,
			needs_actual: Some("formula action".to_owned()),
		},
	);
	data.loan_payment_parts.insert(
		LoanPaymentPartId::new("lpp-1"),
		LoanPaymentPart {
			id: LoanPaymentPartId::new("lpp-1"),
			payment: TransactionId::new("tx-parent"),
			line: TransactionId::new("tx-child"),
			part: LoanPart::Escrow,
			loan: Some(veritas_domain::AccountId::new("part-loan")),
			computed: None,
			tombstone: true,
		},
	);
	data.tax_tags
		.insert("donation".to_owned(), "charitable".to_owned());
	for key in SettingKey::ALL {
		data.settings.insert(key, format!("value of {}", key.id()));
	}
	data.schedule_json_paths.insert(
		schedule.clone(),
		ScheduleJsonPaths {
			payee: Some("$[0]".to_owned()),
			account: None,
			amount: Some("$[2]".to_owned()),
			date: Some("$[1]".to_owned()),
		},
	);
	data.schedule_meta.insert(
		schedule.clone(),
		ScheduleMeta {
			paused: true,
			display_name: Some("Rent".to_owned()),
			icon: Some("house.fill".to_owned()),
			image: Some(vec![0x89, 0x50, 0]),
			filed_as: Some(veritas_domain::Filing::Scheduled),
		},
	);
	data.goals.insert(
		GoalId::new("goal-1"),
		Goal {
			id: GoalId::new("goal-1"),
			category: category.clone(),
			target: money(1_000_000),
			target_date: Some(date(2027, 6, 30)),
			icon: Some("🏖️".to_owned()),
			color: None,
			status: GoalStatus::Closed,
			reached_month: Some(month(2026, 9)),
			closed_month: Some(month(2026, 10)),
			released_to: Some(CategoryId::new("cat-merged")),
			released: Some(money(-1)),
			activity_seen_through: Some(month(2026, 10)),
			activity_seen_total: Some(Money::ZERO),
			close_month_dismissed_available: None,
		},
	);
	data.custom_reports.insert(
		CustomReportId::new("report-1"),
		CustomReportRow {
			id: CustomReportId::new("report-1"),
			name: Some("Spending".to_owned()),
			start_date: Some("2026-01-01".to_owned()),
			end_date: None,
			date_static: Some(0),
			date_range: Some("Last 6 months".to_owned()),
			mode: Some("total".to_owned()),
			group_by: Some("Category".to_owned()),
			balance_type: Some("Payment".to_owned()),
			show_empty: Some(0),
			show_offbudget: Some(1),
			show_hidden: None,
			show_uncategorized: Some(-7),
			selected_categories: None,
			graph_type: Some("BarGraph".to_owned()),
			conditions: Some("[]".to_owned()),
			conditions_op: Some("and".to_owned()),
			metadata: None,
			interval: Some("Monthly".to_owned()),
			color_scheme: None,
			tombstone: false,
			include_current: Some(1),
			sort_by: Some("desc".to_owned()),
			trim_intervals: None,
			show_trend_lines: Some(0),
		},
	);
	data.dashboard_pages.insert(
		DashboardPageId::new("page-1"),
		DashboardPage {
			id: DashboardPageId::new("page-1"),
			name: None,
			tombstone: false,
			sort_order: 0.0,
		},
	);
	data.widgets.insert(
		WidgetId::new("widget-1"),
		Widget {
			id: WidgetId::new("widget-1"),
			kind: Some("future-card".to_owned()),
			width: Some(4),
			height: None,
			x: Some(-1),
			y: Some(0),
			meta: Some(r#"{"a":1}"#.to_owned()),
			page: Some(DashboardPageId::new("page-1")),
			tombstone: false,
		},
	);
	let goal = GoalId::new("goal-1");
	data.scenarios.insert(
		ScenarioId::new("scenario-1"),
		Scenario {
			id: ScenarioId::new("scenario-1"),
			name: "Raise".to_owned(),
			sort_order: 1.0,
			created_at: 1_765_584_000_000,
			events: vec![
				ScenarioEvent {
					id: ScenarioEventId::new("ev-z"),
					change: ScenarioChange::IncomeChange {
						account: account.clone(),
						category: None,
						change: IncomeDelta::Percent(-250),
						start_month: month(2027, 1),
						end_month: None,
					},
				},
				ScenarioEvent {
					id: ScenarioEventId::new("ev-a"),
					change: ScenarioChange::OneTime {
						date: date(2027, 2, 1),
						account: account.clone(),
						category: Some(category.clone()),
						amount: money(-99_999),
					},
				},
				ScenarioEvent {
					id: ScenarioEventId::new("ev-m"),
					change: ScenarioChange::Recurring {
						start: date(2027, 1, 15),
						end_month: Some(month(2027, 12)),
						cadence: Cadence::EveryWeeks(2),
						account: account.clone(),
						category: None,
						amount: money(240_000),
					},
				},
				ScenarioEvent {
					id: ScenarioEventId::new("ev-b"),
					change: ScenarioChange::CategoryPercent {
						category: category.clone(),
						percent_bp: 1000,
						start_month: month(2027, 3),
						end_month: Some(month(2027, 4)),
					},
				},
				ScenarioEvent {
					id: ScenarioEventId::new("ev-c"),
					change: ScenarioChange::IncomeChange {
						account: account.clone(),
						category: Some(category.clone()),
						change: IncomeDelta::Amount(money(10_000)),
						start_month: month(2027, 5),
						end_month: None,
					},
				},
				ScenarioEvent {
					id: ScenarioEventId::new("ev-d"),
					change: ScenarioChange::GoalContribution {
						goal,
						amount: money(5000),
						start_month: month(2027, 1),
						end_month: None,
					},
				},
				ScenarioEvent {
					id: ScenarioEventId::new("ev-e"),
					change: ScenarioChange::Recurring {
						start: date(2027, 1, 31),
						end_month: None,
						cadence: Cadence::EveryMonths(1),
						account: account.clone(),
						category: Some(category.clone()),
						amount: money(-1),
					},
				},
			],
		},
	);
	data.scenarios.insert(
		ScenarioId::new("scenario-empty"),
		Scenario {
			id: ScenarioId::new("scenario-empty"),
			name: String::new(),
			sort_order: -3.0,
			created_at: 0,
			events: Vec::new(),
		},
	);
	data.widget_overrides.insert(
		WidgetId::new("widget-1"),
		WidgetOverride {
			widget: WidgetId::new("widget-1"),
			native_type: "net-worth".to_owned(),
			native_meta: "{}".to_owned(),
			fingerprint: "abc".to_owned(),
		},
	);
	data.statement_packets
		.insert(2027, r#"{"pages":[]}"#.to_owned());
	data.pins.insert("goal:goal-1".to_owned(), 2);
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
		bill: ScheduleId::new("sched-1"),
		date: date(2027, 3, 1),
		amount: Money::from_minor(-150_000),
		paid_from: Money::from_minor(-138_750),
	};
	data.bill_occurrences
		.insert((part_paid.bill.clone(), part_paid.date), part_paid);
	let part = veritas_domain::BillPayment {
		transaction: TransactionId::new("tx-parent"),
		bill: ScheduleId::new("sched-1"),
		date: date(2027, 3, 1),
		through: Some(date(2027, 3, 8)),
		undivided: true,
	};
	data.bill_payments.insert(part.transaction.clone(), part);
	let savings = AccountId::new("acct-rates");
	for row in interest_rows(
		&savings,
		&account,
		&category,
		&TransactionId::new("tx-parent"),
	) {
		Change::put(&data, row).apply(&mut data);
	}
	data.migration_applied.insert(
		"goal:cat-1".to_owned(),
		MigrationApplied {
			key: "goal:cat-1".to_owned(),
			prior: r##"{"note":"#goal 100"}"##.to_owned(),
		},
	);
	data.account_types
		.insert(account.clone(), "checking".to_owned());
	data.category_templates.insert(
		category.clone(),
		CategoryTemplates {
			goal_def: Some(r#"[{"type":"simple"}]"#.to_owned()),
			template_settings: None,
		},
	);
	data.account_identities.insert(
		account.clone(),
		AccountIdentity {
			emoji: Some("🏦".to_owned()),
			logo: Some("chase".to_owned()),
			image: Some(vec![0x89, b'P', b'N', b'G', 0, 255]),
		},
	);
	data.category_emoji
		.insert(category.clone(), CategoryEmoji { emoji: None });
	let card_account = account.clone();
	data.import_sources.insert(
		TransactionId::new("tx-parent"),
		ImportSource {
			provider: "ofx".to_owned(),
			account,
			external_id: Some("FITID-1".to_owned()),
			fingerprint: None,
			batch: "batch-1".to_owned(),
		},
	);
	for card in [
		Card {
			id: CardId::new("card-gift"),
			kind: CardKind::Gift,
			account: Some(card_account.clone()),
			name: None,
			design: "ripple".to_owned(),
			colorway: 2,
			picture: Some(CARD_PICTURE.to_vec()),
			expiry: CardExpiry::from_stored("2029-06"),
			sort_order: 1.5,
			envelope: Some(category.clone()),
			follows_purchases: false,
			last_four: None,
			name_on_card: None,
			put_away_on: Some(date(2027, 4, 2)),
		},
		Card {
			id: CardId::new("card-credit"),
			kind: CardKind::Credit,
			account: Some(card_account.clone()),
			name: Some("Travel card".to_owned()),
			design: "rosette".to_owned(),
			colorway: 0,
			picture: None,
			expiry: CardExpiry::from_stored("2029-06-14"),
			sort_order: 2.0,
			envelope: None,
			follows_purchases: true,
			last_four: Some("0042".to_owned()),
			name_on_card: Some("ROWAN PIKE".to_owned()),
			put_away_on: None,
		},
	] {
		data.cards.insert(card.id.clone(), card);
	}
	let set_aside = CardMove {
		transaction: TransactionId::new("tx-parent"),
		account: card_account,
		other_account: Some(AccountId::new("another-card")),
		envelope: category.clone(),
		other: None,
		month: month(2027, 3),
		amount: money(-4000),
		owed: money(250),
	};
	data.card_moves
		.insert(set_aside.transaction.clone(), set_aside);
	let proposal = AiProposal {
		id: ProposalId::new("proposal-1"),
		source: ProposalSource::File,
		received_at: 1_760_000_000_000,
		text: r#"{"changes":[{"id":"c1"},{"id":"c2"}]}"#.to_owned(),
	};
	for (change, decision) in [
		("c1", ProposalDecision::Approved),
		("c2", ProposalDecision::Rejected),
	] {
		let key = ProposalChangeKey {
			proposal: proposal.id.clone(),
			change: change.to_owned(),
		};
		data.ai_decisions
			.insert(key.clone(), AiProposalDecision { key, decision });
	}
	data.ai_proposals.insert(proposal.id.clone(), proposal);
	data
}

/// The smallest JPEG [`clean_card_picture`] passes unchanged: 2 by 1 pixels.
pub const CARD_PICTURE: &[u8] = &[
	0xFF, 0xD8, 0xFF, 0xC0, 0, 11, 8, 0, 1, 0, 2, 1, 1, 0x11, 0, 0xFF, 0xDA, 0, 8, 1, 1, 0, 0,
	0x3F, 0, 0x55, 0xFF, 0xD9,
];

pub const ORIGIN_DB: &[u8] = b"pretend this is an Actual db.sqlite";
pub const ORIGIN_METADATA: &[u8] = br#"{"id":"My-Budget-abc","budgetName":"My Budget"}"#;

pub fn working_copy(scratch: &Scratch, data: &BudgetData) -> WorkingCopy {
	WorkingCopy::create(
		&scratch.join("working.veritas-wc"),
		data,
		&[
			(OriginFile::Db, ORIGIN_DB),
			(OriginFile::Metadata, ORIGIN_METADATA),
		],
	)
	.unwrap()
}

/// Names the first differing field instead of printing two whole budgets.
pub fn assert_same(left: &BudgetData, right: &BudgetData, label: &str) {
	if left == right {
		return;
	}
	let (left, right) = (format!("{left:#?}"), format!("{right:#?}"));
	let line = left
		.lines()
		.zip(right.lines())
		.position(|(a, b)| a != b)
		.unwrap_or(0);
	panic!(
		"{label}: budgets differ near line {line}\n  left:  {}\n  right: {}",
		left.lines().nth(line).unwrap_or_default(),
		right.lines().nth(line).unwrap_or_default()
	);
}
