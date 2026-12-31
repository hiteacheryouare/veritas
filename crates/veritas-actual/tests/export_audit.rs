//! docs/export-audit.md, held against the schemas: every stored column has a
//! line saying what an export does with it, and every `veritas_*` column comes
//! back from an Actual export, with and without Actual opening it in between.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod common;

use std::collections::BTreeSet;
use std::path::Path;

use common::{Scratch, actual_reexport, fixture, pack, repo_root, unpack};
use rusqlite::Connection;
use veritas_actual::{
	ActualAdditions, DocumentExport, DocumentImport, ImportedDocument,
	export_document_to_actual_zip_with, import_actual_zip_as_document, plan_new_account,
};
use veritas_domain::AccountRate;
use veritas_domain::*;
use veritas_store::WorkingCopy;

#[path = "../../veritas-domain/tests/support/interest_rows.rs"]
mod interest_rows;
use interest_rows::interest_rows;

const AUDIT: &str = "docs/export-audit.md";
const CONTRACT: &str = "contracts/veritas-schema-v1.sql";
const STORE_SCHEMA: &str = "crates/veritas-store/src/schema";

/// `table.column`, or `settings.<id>` for a setting.
type Names = BTreeSet<String>;

fn columns(conn: &Connection) -> Names {
	conn.prepare(
		"SELECT m.name || '.' || c.name FROM sqlite_master m, pragma_table_info(m.name) c
		 WHERE m.type = 'table' AND m.name NOT LIKE 'sqlite_%'",
	)
	.unwrap()
	.query_map([], |row| row.get(0))
	.unwrap()
	.collect::<Result<_, _>>()
	.unwrap()
}

fn stored_columns() -> Names {
	let root = repo_root();
	let contract = Connection::open_in_memory().unwrap();
	contract
		.execute_batch(&std::fs::read_to_string(root.join(CONTRACT)).unwrap())
		.unwrap();

	let mut files: Vec<_> = std::fs::read_dir(root.join(STORE_SCHEMA))
		.unwrap()
		.map(|entry| entry.unwrap().path())
		.collect();
	files.sort_by_key(|path| {
		let stem = path.file_stem().unwrap().to_str().unwrap();
		stem.trim_start_matches('v').parse::<u32>().unwrap()
	});
	let store = Connection::open_in_memory().unwrap();
	for file in files {
		store
			.execute_batch(&std::fs::read_to_string(&file).unwrap())
			.unwrap_or_else(|error| panic!("{}: {error}", file.display()));
	}

	let mut names = columns(&contract);
	names.extend(columns(&store));
	names
}

fn setting_names() -> Names {
	SettingKey::ALL
		.into_iter()
		.map(SettingKey::id)
		.chain(SettingKey::RETIRED)
		.map(|id| format!("settings.{id}"))
		.collect()
}

/// The backticked names at the start of `text`, and whatever follows them.
fn leading_names(text: &str) -> (Vec<&str>, &str) {
	let mut names = Vec::new();
	let mut rest = text.trim_start();
	while let Some((name, after)) = rest.strip_prefix('`').and_then(|open| open.split_once('`')) {
		names.push(name);
		let after = after.trim_start();
		match after.strip_prefix(',') {
			Some(next) => rest = next.trim_start(),
			None => return (names, after),
		}
	}
	(names, rest)
}

/// What section 12 lists, and what is wrong with the list itself.
#[derive(Default)]
struct Audit {
	listed: Names,
	to_add: Names,
	problems: Vec<String>,
}

fn read_audit(text: &str, sections: &[&str]) -> Audit {
	let mut audit = Audit::default();
	let mut wanted = false;
	for line in text.lines() {
		if let Some(heading) = line.strip_prefix('#') {
			let heading = heading.trim_start_matches('#').trim_start();
			wanted = sections
				.iter()
				.any(|section| heading.starts_with(&format!("{section} ")));
			continue;
		}
		let Some(entry) = line.strip_prefix("- ").filter(|_| wanted) else {
			continue;
		};
		let parsed = entry
			.strip_prefix('`')
			.and_then(|open| open.split_once("`:"))
			.map(|(table, rest)| (table, leading_names(rest)));
		let Some((table, (names, after))) = parsed.filter(|(_, (names, _))| !names.is_empty())
		else {
			audit.problems.push(format!(
				"{AUDIT} has a line this test can't read: \"{line}\". Write it as - `table`: `column`, `column` → answer"
			));
			continue;
		};
		let (after, to_add) = match after.strip_prefix("(to add)") {
			Some(after) => (after.trim_start(), true),
			None => (after, false),
		};
		let answered = after
			.strip_prefix('→')
			.is_some_and(|answer| !answer.trim().is_empty());
		for name in names {
			let name = format!("{table}.{name}");
			if !answered {
				audit.problems.push(format!(
					"`{name}` is in {AUDIT} without an answer. Say what happens to it on export, after →."
				));
			}
			if to_add {
				audit.to_add.insert(name.clone());
			}
			if !audit.listed.insert(name.clone()) {
				audit
					.problems
					.push(format!("`{name}` is in {AUDIT} twice. Keep one line."));
			}
		}
	}
	audit
}

fn compare(stored: &Names, audit: Audit) -> Vec<String> {
	let mut problems = audit.problems;
	problems.extend(stored.difference(&audit.listed).map(|name| {
		format!("`{name}` isn't in {AUDIT}. Say what happens to it on export, in section 12.")
	}));
	problems.extend(
		audit
			.listed
			.difference(stored)
			.filter(|name| !audit.to_add.contains(*name))
			.map(|name| {
				format!(
					"`{name}` is in {AUDIT} but nothing stores it. Take the line out, or mark it (to add)."
				)
			}),
	);
	problems.extend(audit.to_add.intersection(stored).map(|name| {
		format!(
			"`{name}` is marked (to add) in {AUDIT} but it's stored now. Take the mark off, and check that every export's list names it."
		)
	}));
	problems
}

fn assert_no_problems(problems: &[String]) {
	assert!(problems.is_empty(), "\n{}\n", problems.join("\n"));
}

#[test]
fn every_stored_column_says_what_an_export_does_with_it() {
	let text = std::fs::read_to_string(repo_root().join(AUDIT)).unwrap();
	assert_no_problems(&compare(
		&stored_columns(),
		read_audit(&text, &["12.1", "12.2"]),
	));
	assert_no_problems(&compare(&setting_names(), read_audit(&text, &["12.3"])));
}

#[test]
fn the_guard_names_what_is_wrong() {
	let stored: Names = ["a.id", "a.photo", "a.kept", "a.merged"]
		.map(str::to_owned)
		.into();
	let text = "### 12.1 In\r\n- `a`: `id` → key\r\n- `a`: `id`, `gone` → comes back\r\n\
		- `a`: `later`, `merged` (to add) → a branch\r\n- `a`: `kept`\r\n- prose\r\n### 12.4 Not read\r\n- `a`: `no` → x\r\n";
	let problems = compare(&stored, read_audit(text, &["12.1"]));
	for expected in [
		"`a.photo` isn't in",
		"`a.id` is in docs/export-audit.md twice",
		"`a.gone` is in docs/export-audit.md but nothing stores it",
		"`a.merged` is marked (to add)",
		"`a.kept` is in docs/export-audit.md without an answer",
		"can't read: \"- prose\"",
	] {
		assert_eq!(
			problems.iter().filter(|p| p.contains(expected)).count(),
			1,
			"{expected}: {problems:#?}"
		);
	}
	assert_eq!(problems.len(), 6, "{problems:#?}");
}

fn day(year: i32, month: u32, day: u32) -> CivilDate {
	CivilDate::new(year, month, day).unwrap()
}

fn month(text: &str) -> YearMonth {
	YearMonth::parse(text).unwrap()
}

fn imported(zip: &Path, working_copy: &Path) -> ImportedDocument {
	match import_actual_zip_as_document(zip, working_copy, day(2027, 6, 30)).unwrap() {
		DocumentImport::Imported(imported) => *imported,
		DocumentImport::Refused(audit) => panic!("import refused: {audit:?}"),
	}
}

/// The export with a line in a note and a name on a schedule that had none.
fn exported(copy: &WorkingCopy, data: &BudgetData, to: &Path) {
	let note = data.categories.keys().next().unwrap().to_string();
	let unnamed = data.schedules.values().find(|row| row.name.is_none());
	let mut detailed = data.account_meta.keys();
	let rated = detailed.find(|account| data.rates_of(account).next().is_some());
	let additions = ActualAdditions {
		note_lines: [(note, "Veritas: savings".to_owned())].into(),
		schedule_names: [(unnamed.unwrap().id.clone(), "Rent".to_owned())].into(),
		loan_rates_bps: [(rated.unwrap().clone(), 455)].into(),
		..Default::default()
	};
	match export_document_to_actual_zip_with(copy, to, &additions).unwrap() {
		DocumentExport::Exported(_) => {}
		other => panic!("export refused: {other:?}"),
	}
}

fn commit(copy: &mut WorkingCopy, data: &mut BudgetData, rows: Vec<Row>) {
	let mut tx = copy.begin().unwrap();
	for row in rows {
		let change = Change::put(data, row);
		tx.apply(&change).unwrap();
		change.apply(data);
	}
	tx.commit().unwrap();
}

fn png() -> Vec<u8> {
	let mut bytes = vec![0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13];
	bytes.extend_from_slice(b"IHDR");
	bytes.extend_from_slice(&128u32.to_be_bytes());
	bytes.extend_from_slice(&128u32.to_be_bytes());
	bytes.extend((0..=255u8).cycle().take(600));
	bytes
}

/// The fixture, back from an Actual where a note's `Veritas:` line was deleted.
fn declined_fixture(scratch: &Scratch) -> std::path::PathBuf {
	let dir = scratch.join("fixture");
	std::fs::create_dir_all(&dir).unwrap();
	let (db, metadata) = unpack(&fixture("all-features"), &dir);
	let contract = std::fs::read_to_string(repo_root().join(CONTRACT)).unwrap();
	let (_, table) = contract
		.split_once("CREATE TABLE IF NOT EXISTS veritas_export_note")
		.unwrap();
	let (columns, _) = table.split_once(";").unwrap();
	let conn = Connection::open(&db).unwrap();
	conn.execute_batch(&format!(
		"CREATE TABLE veritas_export_note{columns};
		 INSERT INTO veritas_export_note (note_id, declined) VALUES ('budget-2026-02', 1);"
	))
	.unwrap();
	drop(conn);
	let zip = scratch.join("fixture.zip");
	pack(&db, &metadata, &zip);
	zip
}

struct Picks {
	accounts: Vec<AccountId>,
	categories: Vec<CategoryId>,
	transactions: Vec<TransactionId>,
	schedule: Schedule,
	widget: WidgetId,
	page: DashboardPageId,
	asset: AccountId,
}

fn picks(data: &BudgetData, asset: AccountId) -> Picks {
	Picks {
		accounts: data
			.accounts
			.values()
			.filter(|row| !row.tombstone && row.id != asset)
			.map(|row| row.id.clone())
			.collect(),
		categories: data
			.categories
			.values()
			.filter(|row| !row.tombstone && !row.is_income)
			.map(|row| row.id.clone())
			.collect(),
		transactions: data
			.transactions
			.values()
			.filter(|row| !row.tombstone)
			.map(|row| row.id.clone())
			.collect(),
		schedule: data
			.schedules
			.values()
			.find(|row| !row.tombstone)
			.unwrap()
			.clone(),
		widget: data
			.widgets
			.values()
			.find(|row| !row.tombstone)
			.unwrap()
			.id
			.clone(),
		page: data
			.dashboard_pages
			.values()
			.find(|row| !row.tombstone)
			.unwrap()
			.id
			.clone(),
		asset,
	}
}

fn budget_rows(at: &Picks) -> Vec<Row> {
	let [first, second, third, ..] = at.accounts.as_slice() else {
		panic!("the fixture needs three accounts")
	};
	let identity = |account: &AccountId, value| {
		Row::AccountIdentity(AccountIdentityRow {
			account: account.clone(),
			value: Some(value),
		})
	};
	vec![
		Row::CategoryMeta(CategoryMetaRow {
			category: at.categories[0].clone(),
			meta: CategoryMeta {
				kind: Some(CategoryKind::Savings),
				tax_bucket: Some("hsa".to_owned()),
				archived_on: Some(day(2026, 10, 9)),
			},
		}),
		Row::CategoryEmoji(CategoryEmojiRow {
			category: at.categories[1].clone(),
			value: Some(CategoryEmoji {
				emoji: Some("🥕".to_owned()),
			}),
		}),
		Row::AccountRate(AccountRate::first(first.clone(), 4_550_000).into()),
		Row::AccountMeta(AccountMetaRow {
			account: first.clone(),
			meta: AccountMeta {
				kind: Some(AccountKind::Liability),
				loan_payment: Some(Money::from_minor(123_400)),
				loan_payment_day: Some(17),
				lender: Some("Example Lending".to_owned()),
				label: Some("mortgage".to_owned()),
				valuation_cadence: ValuationCadence::Quarterly,
			},
		}),
		identity(
			first,
			AccountIdentity {
				emoji: Some("🏦".to_owned()),
				..Default::default()
			},
		),
		identity(
			second,
			AccountIdentity {
				logo: Some("chase".to_owned()),
				..Default::default()
			},
		),
		identity(
			third,
			AccountIdentity {
				image: Some(png()),
				..Default::default()
			},
		),
		Row::Note(Note {
			id: at.categories[2].to_string(),
			text: Some("#goal 1500".to_owned()),
		}),
		Row::Goal(Goal {
			id: GoalId::new("audit-goal"),
			category: at.categories[2].clone(),
			target: Money::from_minor(150_000),
			target_date: Some(day(2027, 6, 1)),
			icon: Some("star".to_owned()),
			color: Some("#336699".to_owned()),
			status: GoalStatus::Closed,
			reached_month: Some(month("2026-09")),
			closed_month: Some(month("2026-10")),
			released_to: Some(at.categories[3].clone()),
			released: Some(Money::from_minor(2_500)),
			activity_seen_through: Some(month("2026-11")),
			activity_seen_total: Some(Money::from_minor(-700)),
			close_month_dismissed_available: Some(Money::from_minor(300)),
		}),
	]
}

fn activity_rows(at: &Picks) -> Vec<Row> {
	vec![
		Row::TransactionMeta(TransactionMetaRow {
			transaction: at.transactions[0].clone(),
			meta: TransactionMeta {
				adjustment: true,
				needs_actual: Some("a rule action".to_owned()),
			},
		}),
		Row::LoanPaymentPart(LoanPaymentPart {
			id: LoanPaymentPartId::new("audit-part"),
			payment: at.transactions[1].clone(),
			line: at.transactions[2].clone(),
			part: LoanPart::Escrow,
			loan: Some(veritas_domain::AccountId::new("part-loan")),
			computed: Some(Money::from_minor(12_315)),
			tombstone: true,
		}),
		Row::BillOccurrence(BillOccurrenceRow {
			bill: at.schedule.id.clone(),
			date: day(2027, 2, 1),
			value: Some(BillOccurrence {
				bill: at.schedule.id.clone(),
				date: day(2027, 2, 1),
				amount: Money::from_minor(-90_000),
				paid_from: Money::from_minor(-83_250),
			}),
		}),
		Row::BillPayment(BillPaymentRow {
			transaction: at.transactions[4].clone(),
			value: Some(BillPayment {
				transaction: at.transactions[4].clone(),
				bill: at.schedule.id.clone(),
				date: day(2027, 2, 1),
				through: Some(day(2027, 3, 1)),
				undivided: true,
			}),
		}),
		Row::TaxTag(TaxTag {
			tag: "audit-tag".to_owned(),
			bucket: Some("charitable".to_owned()),
		}),
		Row::ImportSource(ImportSourceRow {
			transaction: at.transactions[3].clone(),
			value: Some(ImportSource {
				provider: "ofx".to_owned(),
				account: at.accounts[0].clone(),
				external_id: Some("audit-bank-id".to_owned()),
				fingerprint: Some("audit-fingerprint".to_owned()),
				batch: "audit-batch".to_owned(),
			}),
		}),
		Row::AssetValuation(AssetValuationRow {
			id: ValuationId::new("0a1b2c3d-0000-4000-8000-000000000001"),
			value: Some(AssetValuation {
				id: ValuationId::new("0a1b2c3d-0000-4000-8000-000000000001"),
				account: at.asset.clone(),
				date: day(2027, 1, 31),
				value: Money::from_minor(1_050_000),
				source: ValuationSource::Statement,
				note: Some("January statement".to_owned()),
				needs_review: true,
				previous_value: Some(Money::from_minor(1_040_000)),
				release: 1,
				created_at: 1_800_000_000_000,
			}),
		}),
		Row::Schedule(Schedule {
			name: None,
			..at.schedule.clone()
		}),
		Row::Tag(Tag {
			id: TagId::new("audit-tag-row"),
			name: "audit-tag".to_owned(),
			color: None,
			description: None,
			hidden: false,
			tombstone: false,
		}),
		Row::ScheduleMeta(ScheduleMetaRow {
			schedule: at.schedule.id.clone(),
			meta: ScheduleMeta {
				paused: true,
				display_name: Some("Rent, in Veritas".to_owned()),
				icon: Some("house".to_owned()),
				image: Some(png()),
				filed_as: Some(Filing::Scheduled),
			},
		}),
	]
}

fn planning_rows(at: &Picks) -> Vec<Row> {
	let event = |id: &str, change| ScenarioEvent {
		id: ScenarioEventId::new(id),
		change,
	};
	let scenario = Scenario {
		id: ScenarioId::new("audit-scenario"),
		name: "A raise".to_owned(),
		sort_order: 2.0,
		created_at: 1_794_000_000_000,
		events: vec![
			event(
				"audit-event-1",
				ScenarioChange::Recurring {
					start: day(2027, 1, 1),
					end_month: Some(month("2027-12")),
					cadence: Cadence::EveryMonths(2),
					account: at.accounts[0].clone(),
					category: Some(at.categories[0].clone()),
					amount: Money::from_minor(25_000),
				},
			),
			event(
				"audit-event-2",
				ScenarioChange::Recurring {
					start: day(2027, 1, 8),
					end_month: None,
					cadence: Cadence::EveryWeeks(2),
					account: at.accounts[0].clone(),
					category: None,
					amount: Money::from_minor(-4_000),
				},
			),
			event(
				"audit-event-3",
				ScenarioChange::CategoryPercent {
					category: at.categories[1].clone(),
					percent_bp: -500,
					start_month: month("2027-02"),
					end_month: None,
				},
			),
			event(
				"audit-event-4",
				ScenarioChange::GoalContribution {
					goal: GoalId::new("audit-goal"),
					amount: Money::from_minor(7_500),
					start_month: month("2027-03"),
					end_month: None,
				},
			),
		],
	};
	let card = |kind: ReportCardKind, tombstone| {
		let id = ReportCardId::new(format!("audit-{}", kind.stored()));
		Row::ReportCard(ReportCardRow {
			id: id.clone(),
			value: Some(ReportCard {
				id,
				page: at.page.clone(),
				kind,
				x: 4,
				y: -7,
				width: 5,
				height: 3,
				name: Some("What we kept".to_owned()),
				period: kind.has_period().then(|| "last-months:6".to_owned()),
				tombstone,
			}),
		})
	};
	vec![
		Row::Scenario(ScenarioRow {
			id: scenario.id.clone(),
			scenario: Some(scenario),
		}),
		Row::WidgetOverride(WidgetOverrideRow {
			widget: at.widget.clone(),
			value: Some(WidgetOverride {
				widget: at.widget.clone(),
				native_type: "net-worth".to_owned(),
				native_meta: r#"{"months":6}"#.to_owned(),
				fingerprint: "audit-fingerprint".to_owned(),
			}),
		}),
		card(ReportCardKind::NetProfit, false),
		card(ReportCardKind::Goals, true),
		Row::StatementPacket(veritas_domain::StatementPacketRow {
			year: 2027,
			content: Some(
				r#"{"pages":[],"notes":{"balance-sheet":"The boat isn't counted."}}"#.to_owned(),
			),
		}),
		Row::Pin(veritas_domain::PinRow {
			pin: "report:netProfit".to_owned(),
			position: Some(2),
		}),
		Row::MigrationApplied(MigrationAppliedRow {
			key: "audit-item".to_owned(),
			value: Some(MigrationApplied {
				key: "audit-item".to_owned(),
				prior: r#"{"name":"before"}"#.to_owned(),
			}),
		}),
	]
}

/// A 1 x 1 JPEG with nothing in it to clean.
fn jpeg() -> Vec<u8> {
	vec![
		0xFF, 0xD8, 0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x00, 0x01, 0x00, 0x01, 0x01, 0x01, 0x11, 0x00,
		0xFF, 0xDA, 0x00, 0x08, 0x01, 0x01, 0x00, 0x00, 0x3F, 0x00, 0x00, 0xFF, 0xD9,
	]
}

/// A gift card on `gift`, a debit card, and a counted transit card that was
/// put away. No gift or transit card has a picture, which never comes back.
fn card_rows(at: &Picks, gift: &AccountId, load: &TransactionId) -> Vec<Row> {
	let card = |id: &str, kind, account: Option<&AccountId>, order| Card {
		id: CardId::new(id),
		kind,
		account: account.cloned(),
		name: None,
		design: "coffee".to_owned(),
		colorway: 2,
		picture: None,
		expiry: Some(CardExpiry::Month(month("2028-06"))),
		sort_order: order,
		envelope: None,
		follows_purchases: true,
		last_four: None,
		name_on_card: None,
		put_away_on: None,
	};
	let cards = [
		Card {
			envelope: Some(at.categories[0].clone()),
			follows_purchases: false,
			..card("audit-gift", CardKind::Gift, Some(gift), 1.0)
		},
		Card {
			name: Some("Everyday".to_owned()),
			picture: Some(jpeg()),
			last_four: Some("4242".to_owned()),
			name_on_card: Some("J Example".to_owned()),
			..card("audit-debit", CardKind::Debit, Some(gift), 2.0)
		},
		Card {
			name: Some("Bay card".to_owned()),
			put_away_on: Some(day(2027, 5, 2)),
			..card("audit-transit", CardKind::Transit, None, 3.0)
		},
	];
	let mut rows: Vec<Row> = cards
		.map(|card| {
			Row::Card(CardRow {
				id: card.id.clone(),
				value: Some(card),
			})
		})
		.into();
	rows.push(Row::CardMove(CardMoveRow {
		transaction: load.clone(),
		value: Some(CardMove {
			transaction: load.clone(),
			account: gift.clone(),
			other_account: Some(at.accounts[0].clone()),
			envelope: at.categories[0].clone(),
			other: Some(at.categories[1].clone()),
			month: month("2026-12"),
			amount: Money::from_minor(4_800),
			owed: Money::from_minor(200),
		}),
	}));
	rows
}

fn inbox_and_setting_rows() -> Vec<Row> {
	let proposal = AiProposal {
		id: ProposalId::new("audit-proposal"),
		source: ProposalSource::Bridge,
		received_at: 1_790_000_000_000,
		text: r#"{"changes":[{"id":"c1"}]}"#.to_owned(),
	};
	let mut rows = vec![
		Row::AiProposal(AiProposalRow {
			id: proposal.id.clone(),
			value: Some(proposal.clone()),
		}),
		Row::AiDecision(AiDecisionRow {
			key: ProposalChangeKey {
				proposal: proposal.id,
				change: "c1".to_owned(),
			},
			value: Some(ProposalDecision::Rejected),
		}),
	];
	rows.extend(SettingKey::ALL.map(|key| {
		Row::Setting(Setting {
			key,
			value: Some(match key {
				SettingKey::EntityName => "The Example Household".to_owned(),
				SettingKey::MigrationOffered => "1".to_owned(),
				SettingKey::MigrationDismissed => r#"["audit-item"]"#.to_owned(),
				SettingKey::AmountScale => SettingKey::ONE_SCALE.to_owned(),
				SettingKey::CsvMappings => "[]".to_owned(),
			}),
		})
	}));
	rows
}

/// The fixture with every `veritas_*` column set.
fn everything(scratch: &Scratch) -> (WorkingCopy, BudgetData) {
	let ImportedDocument {
		working_copy: mut copy,
		mut data,
		..
	} = imported(&declined_fixture(scratch), &scratch.join("wc"));
	let account = NewAccount {
		name: "Audit brokerage".to_owned(),
		kind: NewAccountKind::Investment,
		starting_balance: Money::from_minor(1_000_000),
		loan: None,
	};
	let rows = plan_new_account(&data, &account, day(2026, 12, 31), 1_700_000_000_000.0).unwrap();
	let asset = rows
		.iter()
		.find_map(|row| match row {
			Row::Account(account) => Some(account.id.clone()),
			_ => None,
		})
		.unwrap();
	commit(&mut copy, &mut data, rows);
	let account = NewAccount {
		name: "Audit gift card".to_owned(),
		kind: NewAccountKind::Checking,
		starting_balance: Money::from_minor(5_000),
		loan: None,
	};
	let rows = plan_new_account(&data, &account, day(2026, 12, 31), 1_700_000_000_000.0).unwrap();
	let load = rows
		.iter()
		.find_map(|row| match row {
			Row::Transaction(row) => Some(row.clone()),
			_ => None,
		})
		.unwrap();
	let at = picks(&data, asset);
	commit(&mut copy, &mut data, rows);
	for rows in [
		card_rows(&at, &load.account, &load.id),
		budget_rows(&at),
		activity_rows(&at),
		planning_rows(&at),
		inbox_and_setting_rows(),
		interest_rows(
			&at.accounts[1],
			&at.accounts[0],
			&at.categories[0],
			&at.transactions[0],
		),
	] {
		commit(&mut copy, &mut data, rows);
	}
	(copy, data)
}

/// The `veritas_*` columns no row of the file sets to anything but NULL or the
/// column's default.
fn unset_columns(zip: &Path, scratch: &Scratch) -> Vec<String> {
	let dir = scratch.join("unpacked");
	std::fs::create_dir_all(&dir).unwrap();
	let file = Connection::open(unpack(zip, &dir).0).unwrap();
	let contract = Connection::open_in_memory().unwrap();
	contract
		.execute_batch(&std::fs::read_to_string(repo_root().join(CONTRACT)).unwrap())
		.unwrap();
	let columns: Vec<(String, String, Option<String>)> = contract
		.prepare(
			"SELECT m.name, c.name, c.dflt_value FROM sqlite_master m, pragma_table_info(m.name) c
			 WHERE m.type = 'table' AND m.name LIKE 'veritas\\_%' ESCAPE '\\'",
		)
		.unwrap()
		.query_map([], |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)))
		.unwrap()
		.collect::<Result<_, _>>()
		.unwrap();
	assert!(!columns.is_empty());
	columns
		.into_iter()
		.filter(|(table, column, default)| {
			let default = default.as_deref().unwrap_or("NULL");
			let set: bool = file
				.query_row(
					&format!(
						"SELECT EXISTS (SELECT 1 FROM \"{table}\"
						 WHERE \"{column}\" IS NOT NULL AND \"{column}\" IS NOT {default})"
					),
					[],
					|row| row.get(0),
				)
				.unwrap();
			!set
		})
		.map(|(table, column, _)| format!("{table}.{column}"))
		.collect()
}

/// The veritas rows of both budgets, one map at a time, so a failure names the
/// kind of row that changed.
fn assert_same_veritas_rows(before: &BudgetData, after: &BudgetData) {
	macro_rules! same {
		($($field:ident),* $(,)?) => {
			$(assert_eq!(before.$field, after.$field, stringify!($field));)*
		};
	}
	same!(
		category_meta,
		account_meta,
		transaction_meta,
		loan_payment_parts,
		bill_occurrences,
		bill_payments,
		account_interest,
		account_rates,
		interest_spans,
		interest_periods,
		unpaid_figures,
		tax_tags,
		settings,
		schedule_meta,
		goals,
		scenarios,
		widget_overrides,
		report_cards,
		statement_packets,
		pins,
		cards,
		card_moves,
		migration_applied,
		account_identities,
		category_emoji,
		import_sources,
		ai_proposals,
		ai_decisions,
		asset_valuations,
	);
}

#[test]
fn every_veritas_column_comes_back_from_an_export() {
	let scratch = Scratch::new("audit-every-column");
	let (copy, data) = everything(&scratch);
	let zip = scratch.join("exported.zip");
	exported(&copy, &data, &zip);

	let unset = unset_columns(&zip, &scratch);
	assert!(
		unset.is_empty(),
		"`everything` leaves these columns at their default, so nothing proves they survive an export. \
		 Set them there: {}",
		unset.join(", ")
	);
	let back = imported(&zip, &scratch.join("again")).data;
	assert_same_veritas_rows(&data, &back);
	assert_eq!(data, back, "the rest of the budget");
}

#[test]
fn every_veritas_column_comes_back_after_actual_opens_the_export() {
	let scratch = Scratch::new("audit-through-actual");
	let (copy, data) = everything(&scratch);
	let zip = scratch.join("exported.zip");
	exported(&copy, &data, &zip);
	let Some(reexported) = actual_reexport(&zip, &scratch) else {
		return;
	};
	assert_eq!(unset_columns(&reexported, &scratch), Vec::<String>::new());
	assert_same_veritas_rows(&data, &imported(&reexported, &scratch.join("again")).data);
}

#[test]
fn a_saved_document_keeps_every_column() {
	let scratch = Scratch::new("audit-document");
	let (copy, data) = everything(&scratch);
	let document = scratch.join("Household.veritas");
	veritas_store::write_document(&copy, &document, "Mac").unwrap();
	match veritas_store::load_document(&document, &scratch.join("loaded")).unwrap() {
		veritas_store::Checked::Valid(loaded) => assert_eq!(loaded.data, data),
		veritas_store::Checked::Refused(refusal) => panic!("{refusal}"),
	}
}
