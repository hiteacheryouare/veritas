//! The native working copy: every `BudgetData` map survives it, and every
//! `Change` lands as `Record::write` lands it in memory, one SQLite
//! transaction per command (R-REL-1).

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod common;

use common::*;
use rusqlite::Connection;
use veritas_domain::*;
use veritas_store::{DateWriteKind, OriginFile, ScheduleDateWrite, WorkingCopy};

#[test]
fn every_map_reads_back_exactly() {
	let scratch = Scratch::new("every-map");
	let data = every_map();
	let copy = working_copy(&scratch, &data);
	assert_same(&copy.load().unwrap(), &data, "fresh working copy");
	drop(copy);
	let reopened = WorkingCopy::open(&scratch.join("working.veritas-wc")).unwrap();
	assert_same(&reopened.load().unwrap(), &data, "reopened working copy");
	assert!(reopened.integrity_check().unwrap().is_empty());
}

#[test]
fn an_empty_budget_reads_back_exactly() {
	let scratch = Scratch::new("empty");
	let data = BudgetData::empty(BudgetType::Tracking);
	let copy = WorkingCopy::create(&scratch.join("wc"), &data, &[]).unwrap();
	assert_same(&copy.load().unwrap(), &data, "empty budget");
	assert_eq!(copy.origin(OriginFile::Db).unwrap(), None);
}

#[test]
fn origin_files_come_back_checked_against_their_sha256() {
	let scratch = Scratch::new("origin");
	let copy = working_copy(&scratch, &every_map());
	assert_eq!(copy.origin(OriginFile::Db).unwrap().unwrap(), ORIGIN_DB);
	assert_eq!(
		copy.origin(OriginFile::Metadata).unwrap().unwrap(),
		ORIGIN_METADATA
	);
	drop(copy);
	let path = scratch.join("working.veritas-wc");
	Connection::open(&path)
		.unwrap()
		.execute(
			"UPDATE origin SET bytes = X'00' WHERE file = 'db.sqlite'",
			[],
		)
		.unwrap();
	let copy = WorkingCopy::open(&path).unwrap();
	assert!(matches!(
		copy.origin(OriginFile::Db),
		Err(CoreError::Storage(_))
	));
}

#[test]
fn create_refuses_an_existing_path_and_leaves_nothing_when_it_fails() {
	let scratch = Scratch::new("create-fails");
	let taken = scratch.join("taken");
	std::fs::write(&taken, b"keep me").unwrap();
	assert!(WorkingCopy::create(&taken, &every_map(), &[]).is_err());
	assert_eq!(std::fs::read(&taken).unwrap(), b"keep me");

	let mut bad = every_map();
	let (key, mut account) = bad.accounts.pop_first().unwrap();
	account.id = AccountId::new("filed-under-another-key");
	bad.accounts.insert(key, account);
	let path = scratch.join("wc");
	assert!(matches!(
		WorkingCopy::create(&path, &bad, &[]),
		Err(CoreError::Internal(_))
	));
	assert_eq!(scratch.listing(), ["taken"]);
}

/// Applies `changes` as one command, to the working copy and to memory.
fn command(copy: &mut WorkingCopy, memory: &mut BudgetData, rows: Vec<Row>) -> Vec<Change> {
	let mut tx = Store::begin(copy).unwrap();
	let mut applied = Vec::new();
	for row in rows {
		let change = Change::put(memory, row);
		tx.apply(&change).unwrap();
		change.apply(memory);
		applied.push(change);
	}
	tx.commit().unwrap();
	applied
}

/// Undo writes what the bus writes: each change's undo, newest first.
fn undo(copy: &mut WorkingCopy, memory: &mut BudgetData, applied: &[Change]) {
	let mut tx = Store::begin(copy).unwrap();
	for change in applied.iter().rev() {
		if let Some(back) = change.undo(memory) {
			tx.apply(&back).unwrap();
			back.apply(memory);
		}
	}
	tx.commit().unwrap();
}

fn edits(data: &BudgetData) -> Vec<Row> {
	let account = data.accounts[&AccountId::new("acct-1")].clone();
	let schedule = data.schedules[&ScheduleId::new("sched-1")].clone();
	let category = CategoryId::new("cat-1");
	let mut scenario = data.scenarios[&ScenarioId::new("scenario-1")].clone();
	scenario.events.reverse();
	scenario.events.pop();
	vec![
		Row::Account(Account {
			name: "Renamed".to_owned(),
			closed: true,
			group: None,
			..account.clone()
		}),
		Row::Account(Account {
			id: AccountId::new("acct-new"),
			name: "New".to_owned(),
			..account
		}),
		Row::Transaction(Transaction {
			split: SplitRole::None,
			amount: money(-4512),
			..data.transactions[&TransactionId::new("tx-child")].clone()
		}),
		Row::Schedule(Schedule {
			next_date: Some(date(2027, 1, 3)),
			..schedule.clone()
		}),
		Row::NextDateReset(NextDateReset {
			schedule: schedule.id.clone(),
			date: Some(date(2027, 2, 3)),
		}),
		Row::NextDateReset(NextDateReset {
			schedule: schedule.id.clone(),
			date: Some(date(2027, 2, 3)),
		}),
		Row::ScheduleJsonPaths(ScheduleJsonPathsRow {
			schedule: schedule.id.clone(),
			paths: ScheduleJsonPaths::default(),
		}),
		Row::ScheduleMeta(ScheduleMetaRow {
			schedule: ScheduleId::new("sched-new"),
			meta: ScheduleMeta::default(),
		}),
		Row::BudgetCell(BudgetCell {
			month: month(2027, 1),
			category: category.clone(),
			budgeted: money(1),
			carryover: false,
			goal: None,
			long_goal: false,
		}),
		Row::Hold(Hold {
			month: month(2026, 11),
			amount: Some(money(7)),
		}),
		Row::Note(Note {
			id: "account-acct-1".to_owned(),
			text: None,
		}),
		Row::CategoryMapping(CategoryMapping {
			from: CategoryId::new("cat-merged"),
			to: CategoryId::new("cat-other"),
		}),
		Row::PayeeMapping(PayeeMapping {
			from: PayeeId::new("payee-merged"),
			to: PayeeId::new("payee-1"),
		}),
		Row::CategoryMeta(CategoryMetaRow {
			category: category.clone(),
			meta: CategoryMeta {
				kind: Some(CategoryKind::Savings),
				tax_bucket: None,
				archived_on: None,
			},
		}),
		Row::AccountMeta(AccountMetaRow {
			account: AccountId::new("acct-new"),
			meta: AccountMeta::default(),
		}),
		Row::TransactionMeta(TransactionMetaRow {
			transaction: TransactionId::new("tx-child"),
			meta: TransactionMeta::default(),
		}),
		Row::TaxTag(TaxTag {
			tag: "donation".to_owned(),
			bucket: None,
		}),
		Row::TaxTag(TaxTag {
			tag: "work".to_owned(),
			bucket: Some("business_expense".to_owned()),
		}),
		Row::Setting(Setting {
			key: SettingKey::EntityName,
			value: None,
		}),
		Row::Format(FormatPrefs::default()),
		Row::Goal(Goal {
			status: GoalStatus::Active,
			closed_month: None,
			..data.goals[&GoalId::new("goal-1")].clone()
		}),
		Row::Scenario(ScenarioRow {
			id: scenario.id.clone(),
			scenario: Some(scenario),
		}),
		Row::Scenario(ScenarioRow {
			id: ScenarioId::new("scenario-empty"),
			scenario: None,
		}),
		Row::WidgetOverride(WidgetOverrideRow {
			widget: WidgetId::new("widget-1"),
			value: None,
		}),
		Row::StatementPacket(veritas_domain::StatementPacketRow {
			year: 2027,
			content: Some("{}".to_owned()),
		}),
		Row::Pin(veritas_domain::PinRow {
			pin: "report:sankey".to_owned(),
			position: Some(0),
		}),
		Row::ReportCard(ReportCardRow {
			id: ReportCardId::new("card-1"),
			value: None,
		}),
		Row::MigrationApplied(MigrationAppliedRow {
			key: "goal:cat-2".to_owned(),
			value: Some(MigrationApplied {
				key: "goal:cat-2".to_owned(),
				prior: "{}".to_owned(),
			}),
		}),
		Row::AccountIdentity(AccountIdentityRow {
			account: AccountId::new("acct-1"),
			value: None,
		}),
		Row::CategoryEmoji(CategoryEmojiRow {
			category: category.clone(),
			value: Some(CategoryEmoji {
				emoji: Some("🏠".to_owned()),
			}),
		}),
		Row::ImportSource(ImportSourceRow {
			transaction: TransactionId::new("tx-child"),
			value: Some(ImportSource {
				provider: "csv".to_owned(),
				account: AccountId::new("acct-1"),
				external_id: None,
				fingerprint: Some("fp".to_owned()),
				batch: "b2".to_owned(),
			}),
		}),
		Row::AiProposal(AiProposalRow {
			id: ProposalId::new("proposal-2"),
			value: Some(AiProposal {
				id: ProposalId::new("proposal-2"),
				source: ProposalSource::Paste,
				received_at: 1_760_000_100_000,
				text: "{}".to_owned(),
			}),
		}),
		Row::AiDecision(AiDecisionRow {
			key: ProposalChangeKey {
				proposal: ProposalId::new("proposal-2"),
				change: "c9".to_owned(),
			},
			value: Some(ProposalDecision::Rejected),
		}),
		Row::AiDecision(AiDecisionRow {
			key: ProposalChangeKey {
				proposal: ProposalId::new("proposal-1"),
				change: "c1".to_owned(),
			},
			value: None,
		}),
		Row::AiDecision(AiDecisionRow {
			key: ProposalChangeKey {
				proposal: ProposalId::new("proposal-1"),
				change: "c2".to_owned(),
			},
			value: Some(ProposalDecision::Approved),
		}),
		Row::GoalRemoval(GoalRemoval {
			id: GoalId::new("goal-1"),
			goal: None,
		}),
		Row::LoanPaymentPart(LoanPaymentPart {
			tombstone: false,
			..data.loan_payment_parts[&LoanPaymentPartId::new("lpp-1")].clone()
		}),
		Row::Tag(Tag {
			id: TagId::new("tag-new"),
			name: "new".to_owned(),
			color: None,
			description: Some("d".to_owned()),
			hidden: false,
			tombstone: false,
		}),
		Row::Rule(Rule {
			stage: RuleStage::Post,
			..data.rules[&RuleId::new("rule-1")].clone()
		}),
		Row::CustomReport(CustomReportRow {
			tombstone: true,
			..data.custom_reports[&CustomReportId::new("report-1")].clone()
		}),
		Row::DashboardPage(DashboardPage {
			id: DashboardPageId::new("page-2"),
			name: Some("Second".to_owned()),
			tombstone: false,
			sort_order: 2.0,
		}),
		Row::Widget(Widget {
			page: None,
			..data.widgets[&WidgetId::new("widget-1")].clone()
		}),
		Row::Payee(Payee {
			tombstone: true,
			..data.payees[&PayeeId::new("payee-1")].clone()
		}),
		Row::Category(Category {
			hidden: true,
			..data.categories[&category].clone()
		}),
		Row::CategoryGroup(CategoryGroup {
			id: CategoryGroupId::new("group-new"),
			name: "Income".to_owned(),
			is_income: true,
			hidden: false,
			sort_order: 0.5,
			tombstone: false,
		}),
		Row::AccountGroup(AccountGroup {
			tombstone: true,
			..data.account_groups[&AccountGroupId::new("ag-1")].clone()
		}),
	]
}

#[test]
fn every_change_kind_lands_as_it_does_in_memory_and_undoes() {
	let scratch = Scratch::new("changes");
	let mut memory = every_map();
	let original = memory.clone();
	let mut copy = working_copy(&scratch, &memory);
	let applied = command(&mut copy, &mut memory, edits(&original));
	assert_ne!(memory, original);
	assert_same(&copy.load().unwrap(), &memory, "after the edits");

	undo(&mut copy, &mut memory, &applied);
	assert_same(&copy.load().unwrap(), &memory, "after undo");
	let redo: Vec<Change> = applied.iter().map(|change| change.redo(&memory)).collect();
	let mut tx = Store::begin(&mut copy).unwrap();
	for change in &redo {
		tx.apply(change).unwrap();
		change.apply(&mut memory);
	}
	tx.commit().unwrap();
	assert_same(&copy.load().unwrap(), &memory, "after redo");
	assert!(copy.integrity_check().unwrap().is_empty());
}

#[test]
fn a_command_that_isnt_committed_leaves_no_trace_r_rel_1() {
	let scratch = Scratch::new("rollback");
	let data = every_map();
	let mut copy = working_copy(&scratch, &data);
	let mut memory = data.clone();
	let rows = edits(&data);

	let mut tx = Store::begin(&mut copy).unwrap();
	for row in rows.clone() {
		tx.apply(&Change::put(&memory, row)).unwrap();
	}
	drop(tx);
	assert_same(&copy.load().unwrap(), &data, "after a dropped transaction");

	let mut tx = Store::begin(&mut copy).unwrap();
	for row in rows {
		tx.apply(&Change::put(&memory, row)).unwrap();
	}
	tx.rollback().unwrap();
	assert_same(&copy.load().unwrap(), &data, "after a rollback");

	let mut tx = Store::begin(&mut copy).unwrap();
	let good = Change::put(
		&memory,
		Row::Hold(Hold {
			month: month(2030, 1),
			amount: None,
		}),
	);
	tx.apply(&good).unwrap();
	let transfer = Scenario {
		id: ScenarioId::new("scenario-transfer"),
		name: "Buy a car".to_owned(),
		sort_order: 0.0,
		created_at: 0,
		events: vec![ScenarioEvent {
			id: ScenarioEventId::new("ev-car"),
			change: ScenarioChange::OneTimeTransfer {
				date: date(2027, 1, 1),
				from: AccountId::new("acct-1"),
				to: AccountId::new("acct-2"),
				amount: money(100),
			},
		}],
	};
	let refused = Change::put(
		&memory,
		Row::Scenario(ScenarioRow {
			id: transfer.id.clone(),
			scenario: Some(transfer),
		}),
	);
	assert!(matches!(tx.apply(&refused), Err(CoreError::Invalid(_))));
	drop(tx);
	assert_same(&copy.load().unwrap(), &data, "after a failed apply");
	good.apply(&mut memory);
}

#[test]
fn a_change_filed_under_another_key_is_refused() {
	let scratch = Scratch::new("wrong-key");
	let data = every_map();
	let mut copy = working_copy(&scratch, &data);
	let account = data.accounts[&AccountId::new("acct-1")].clone();
	let change = Change::Account(Delta {
		key: AccountId::new("acct-2"),
		before: data.accounts.get(&AccountId::new("acct-2")).cloned(),
		after: Some(account),
	});
	let mut tx = Store::begin(&mut copy).unwrap();
	assert!(matches!(tx.apply(&change), Err(CoreError::Internal(_))));
}

#[test]
fn schedule_date_writes_are_logged_in_order_for_replay() {
	let scratch = Scratch::new("date-log");
	let mut memory = every_map();
	let mut copy = working_copy(&scratch, &memory);
	let schedule = memory.schedules[&ScheduleId::new("sched-1")].clone();
	command(
		&mut copy,
		&mut memory,
		vec![
			Row::Schedule(Schedule {
				name: Some("unchanged date".to_owned()),
				..schedule.clone()
			}),
			Row::Schedule(Schedule {
				next_date: Some(date(2027, 1, 3)),
				..schedule.clone()
			}),
			Row::NextDateReset(NextDateReset {
				schedule: schedule.id.clone(),
				date: Some(date(2027, 2, 3)),
			}),
			Row::NextDateReset(NextDateReset {
				schedule: schedule.id.clone(),
				date: Some(date(2027, 2, 3)),
			}),
			Row::Schedule(Schedule {
				id: ScheduleId::new("sched-new"),
				next_date: None,
				..schedule.clone()
			}),
		],
	);
	let write = |id: &str, kind, next_date| ScheduleDateWrite {
		schedule: ScheduleId::new(id),
		kind,
		next_date,
	};
	assert_eq!(
		copy.schedule_date_writes().unwrap(),
		[
			write("sched-1", DateWriteKind::Local, Some(date(2027, 1, 3))),
			write("sched-1", DateWriteKind::Reset, Some(date(2027, 2, 3))),
			write("sched-new", DateWriteKind::Local, None),
		]
	);
	assert_same(&copy.load().unwrap(), &memory, "after the date writes");
}

#[test]
fn a_reset_on_a_schedule_the_budget_lacks_changes_nothing_like_memory() {
	let scratch = Scratch::new("reset-missing");
	let mut memory = every_map();
	let mut copy = working_copy(&scratch, &memory);
	command(
		&mut copy,
		&mut memory,
		vec![Row::NextDateReset(NextDateReset {
			schedule: ScheduleId::new("no-such-schedule"),
			date: Some(date(2027, 2, 3)),
		})],
	);
	assert_same(&copy.load().unwrap(), &memory, "after a reset of nothing");
}
