//! docs/export-audit.md section 6: what each export says about a budget
//! before the file is saved. One thing at a time, so a line that shows for a
//! budget without that thing fails, and so does one that stays quiet.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

use std::collections::BTreeSet;

use veritas_domain::*;
use veritas_providers::{
	CsvExport, ExportOptions, ExportProvider, ExportScope, JsonExport, LossKind, NoteLines,
	OfxExport, OutsideTheBudget, UtcInstant, YnabCsvExport, actual_export_review, note_lines,
};

#[path = "../../veritas-domain/tests/support/interest_rows.rs"]
mod interest_rows;
use interest_rows::interest_rows;

fn budget() -> BudgetData {
	let mut data = BudgetData::empty(BudgetType::Envelope);
	data.format.currency_code = Some("USD".to_owned());
	data.accounts.insert(
		AccountId::new("checking"),
		Account {
			id: AccountId::new("checking"),
			name: "Checking".to_owned(),
			off_budget: false,
			closed: false,
			group: None,
			sort_order: 0.0,
			tombstone: false,
			last_reconciled: None,
		},
	);
	for (id, is_income) in [("c", false), ("trip", false), ("pay", true)] {
		data.categories.insert(
			CategoryId::new(id),
			Category {
				id: CategoryId::new(id),
				name: id.to_owned(),
				group: CategoryGroupId::new("g"),
				is_income,
				hidden: false,
				sort_order: 0.0,
				tombstone: false,
			},
		);
	}
	data
}

fn carry_over(data: &mut BudgetData, category: &str) {
	let month = YearMonth::parse("2026-10").unwrap();
	data.budget_cells.insert(
		(month, CategoryId::new(category)),
		BudgetCell {
			month,
			category: CategoryId::new(category),
			budgeted: Money::ZERO,
			carryover: true,
			goal: None,
			long_goal: false,
		},
	);
}

fn category_meta(kind: Option<CategoryKind>, bucket: Option<&str>) -> CategoryMeta {
	CategoryMeta {
		kind,
		tax_bucket: bucket.map(str::to_owned),
		archived_on: None,
	}
}

fn goal() -> Goal {
	Goal {
		id: GoalId::new("goal"),
		category: CategoryId::new("trip"),
		target: Money::from_minor(50_000),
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
	}
}

fn proposal(id: &str) -> AiProposal {
	AiProposal {
		id: ProposalId::new(id),
		source: ProposalSource::Paste,
		received_at: 1,
		text: "{}".to_owned(),
	}
}

fn schedule(tombstone: bool) -> Schedule {
	Schedule {
		id: ScheduleId::new("rent"),
		name: Some("Rent".to_owned()),
		rule: RuleId::new("rent-rule"),
		posts_transaction: false,
		completed: false,
		next_date: None,
		tombstone,
	}
}

fn rule(id: &str, tombstone: bool) -> Rule {
	Rule {
		id: RuleId::new(id),
		stage: RuleStage::Default,
		conditions_op: ConditionsOp::And,
		conditions_json: "[]".to_owned(),
		actions_json: "[]".to_owned(),
		tombstone,
	}
}

fn with(change: impl FnOnce(&mut BudgetData)) -> BudgetData {
	let mut data = budget();
	change(&mut data);
	data
}

fn left_out(provider: &dyn ExportProvider, data: &BudgetData) -> Option<String> {
	let filings = data
		.schedules
		.values()
		.filter(|row| !row.tombstone)
		.map(|row| data.schedule_meta.get(&row.id).and_then(|m| m.filed_as))
		.map(|chosen| chosen.unwrap_or(Filing::Bill))
		.collect();
	let options = ExportOptions {
		filings,
		..Default::default()
	};
	provider
		.export(data, &ExportScope::default(), &options)
		.unwrap()
		.losses
		.into_iter()
		.find(|loss| loss.kind == LossKind::LeftOut)
		.map(|loss| loss.message)
}

fn everywhere(data: &BudgetData) -> [Option<String>; 3] {
	let ofx = OfxExport {
		now: UtcInstant::from_unix_seconds(1_798_000_000),
		today: CivilDate::new(2026, 12, 23).unwrap(),
	};
	[
		left_out(&CsvExport, data),
		left_out(&YnabCsvExport { plan: None }, data),
		left_out(&ofx, data),
	]
}

fn review(data: &BudgetData) -> Vec<String> {
	reviewed(data, OutsideTheBudget::default())
}

fn reviewed(data: &BudgetData, outside: OutsideTheBudget) -> Vec<String> {
	actual_export_review(data, outside, &NoteLines::new())
		.into_iter()
		.map(|loss| loss.message)
		.collect()
}

/// Every line of a JSON export but the first, which it always has.
fn json(data: &BudgetData, can_revert: bool) -> Vec<String> {
	let options = ExportOptions {
		can_revert,
		..Default::default()
	};
	let losses = JsonExport
		.export(data, &ExportScope::default(), &options)
		.unwrap()
		.losses;
	assert_eq!(losses[0].kind, LossKind::CannotComeBack);
	losses[1..]
		.iter()
		.map(|loss| loss.message.clone())
		.collect()
}

type Fill = fn(&mut BudgetData);

const LEFT_OUT: [(&str, Fill); 19] = [
	("rules", |d| {
		d.rules.insert(RuleId::new("r"), rule("r", false));
	}),
	("bills", |d| {
		d.schedules.insert(ScheduleId::new("rent"), schedule(false));
		d.rules
			.insert(RuleId::new("rent-rule"), rule("rent-rule", false));
	}),
	("goals", |d| {
		d.goals.insert(GoalId::new("goal"), goal());
	}),
	("reports", |d| {
		d.widgets.insert(
			WidgetId::new("w"),
			Widget {
				id: WidgetId::new("w"),
				kind: None,
				width: None,
				height: None,
				x: None,
				y: None,
				meta: None,
				page: None,
				tombstone: false,
			},
		);
	}),
	("what-ifs", |d| {
		d.scenarios.insert(
			ScenarioId::new("s"),
			Scenario {
				id: ScenarioId::new("s"),
				name: "A raise".to_owned(),
				sort_order: 0.0,
				created_at: 1,
				events: Vec::new(),
			},
		);
	}),
	("debt paydown", |d| {
		d.category_meta.insert(
			CategoryId::new("c"),
			category_meta(Some(CategoryKind::Savings), None),
		);
	}),
	("tax buckets", |d| {
		d.tax_tags
			.insert("gift".to_owned(), "charitable".to_owned());
	}),
	("account groups", |d| {
		d.account_groups.insert(
			AccountGroupId::new("g"),
			AccountGroup {
				id: AccountGroupId::new("g"),
				name: "Pots".to_owned(),
				sort_order: 0.0,
				tombstone: false,
			},
		);
	}),
	("account types", |d| {
		d.account_meta.insert(
			AccountId::new("checking"),
			AccountMeta {
				label: Some("cash".to_owned()),
				..Default::default()
			},
		);
	}),
	("loan", |d| {
		d.account_meta.insert(
			AccountId::new("checking"),
			AccountMeta {
				lender: Some("Example Lending".to_owned()),
				..Default::default()
			},
		);
	}),
	("notes", |d| {
		d.notes.insert("c".to_owned(), Some("Ask first".to_owned()));
	}),
	("tag colors", |d| {
		d.tags.insert(
			TagId::new("t"),
			Tag {
				id: TagId::new("t"),
				name: "gift".to_owned(),
				color: Some("#336699".to_owned()),
				description: None,
				hidden: false,
				tombstone: false,
			},
		);
	}),
	("emoji", |d| {
		d.category_emoji.insert(
			CategoryId::new("c"),
			CategoryEmoji {
				emoji: Some("🥕".to_owned()),
			},
		);
	}),
	("suggestions", |d| {
		d.ai_proposals.insert(ProposalId::new("p"), proposal("p"));
	}),
	("paychecks", |d| filed(d, "pay", Filing::Paycheck)),
	("scheduled transactions", |d| {
		filed(d, "savings", Filing::Scheduled);
	}),
	("statement packets", |d| {
		d.statement_packets.insert(2027, "{}".to_owned());
	}),
	("what you pinned", |d| {
		d.pins.insert("goal:trip".to_owned(), 0);
	}),
	("cards in your wallet", |d| {
		add_card(d, "face", CardKind::Credit, |_| {});
	}),
];

fn add_card(data: &mut BudgetData, id: &str, kind: CardKind, change: fn(&mut Card)) {
	let mut card = Card {
		id: CardId::new(id),
		kind,
		account: Some(AccountId::new("checking")),
		name: None,
		design: "coffee".to_owned(),
		colorway: 0,
		picture: None,
		expiry: None,
		sort_order: 0.0,
		envelope: None,
		follows_purchases: true,
		last_four: None,
		name_on_card: None,
		put_away_on: None,
	};
	change(&mut card);
	data.cards.insert(card.id.clone(), card);
}

const NOT_ON_CARDS_IN_JSON: &str =
	"Gift and transit card numbers, PINs and pictures aren't in the file, not even encrypted.";
const NOT_ON_CARDS: &str = "Gift and transit card numbers, PINs and pictures aren't in the file, not even encrypted, so after you import it into Veritas, add back any you'd saved.";

#[test]
fn every_export_says_what_it_leaves_off_gift_and_transit_cards() {
	for kind in [CardKind::Gift, CardKind::Transit] {
		let data = with(|d| add_card(d, "card", kind, |card| card.picture = Some(vec![1])));
		assert_eq!(
			review(&data),
			[
				"Actual won't show cards in your Wallet. All of it stays in the file and comes back when you import it into Veritas.",
				NOT_ON_CARDS,
			]
		);
		assert_eq!(json(&data, false), [NOT_ON_CARDS_IN_JSON]);
		assert_eq!(
			csv(&data),
			"A CSV export leaves out cards in your Wallet. An Actual export doesn't, though gift and transit card numbers, PINs and pictures stay out of it too."
		);
		for line in everywhere(&data) {
			assert!(
				line.unwrap()
					.ends_with("PINs and pictures stay out of it too.")
			);
		}
	}

	let deleted = with(|d| {
		add_card(d, "card", CardKind::Gift, |_| {});
		d.accounts
			.get_mut(&AccountId::new("checking"))
			.unwrap()
			.tombstone = true;
	});
	assert_eq!(review(&deleted), [""; 0]);
	assert_eq!(json(&deleted, false), [""; 0]);
}

#[test]
fn what_is_printed_on_a_credit_or_debit_card_goes_along() {
	let digits = |card: &mut Card| card.last_four = Some("4242".to_owned());
	let name = |card: &mut Card| card.name_on_card = Some("J Example".to_owned());
	let picture = |card: &mut Card| card.picture = Some(vec![1]);
	let line = |changes: &[fn(&mut Card)]| {
		let data = with(|d| {
			for (n, change) in changes.iter().enumerate() {
				add_card(d, &format!("face-{n}"), CardKind::Debit, *change);
			}
		});
		let [_, along] = review(&data).try_into().unwrap();
		let [in_json] = json(&data, false).try_into().unwrap();
		(along, in_json)
	};
	for (changes, words) in [
		(
			&[digits as fn(&mut Card)][..],
			"gets the last four digits of your cards.",
		),
		(&[name], "gets the names printed on your cards."),
		(
			&[digits, name],
			"gets the last four digits and names on your cards.",
		),
		(
			&[picture, digits],
			"gets 1 picture you uploaded and the last four digits of your cards.",
		),
	] {
		let (along, in_json) = line(changes);
		for line in [&along, &in_json] {
			assert!(line.contains(words), "{line}");
			assert!(!line.contains("4242") && !line.contains("Example"));
		}
		assert_eq!(
			in_json,
			format!("Anyone you give this file to also {words}")
		);
	}
}

fn filed(data: &mut BudgetData, id: &str, place: Filing) {
	let id = ScheduleId::new(id);
	data.schedules.insert(
		id.clone(),
		Schedule {
			id: id.clone(),
			..schedule(false)
		},
	);
	data.schedule_meta.entry(id).or_default().filed_as = Some(place);
}

#[test]
fn a_budget_with_none_of_it_has_nothing_to_say() {
	assert_eq!(everywhere(&budget()), [None, None, None]);
	assert_eq!(review(&budget()), Vec::<String>::new());
}

#[test]
fn each_thing_is_named_alone_in_csv_ynab_and_ofx() {
	for (word, fill) in LEFT_OUT {
		for line in everywhere(&with(fill)) {
			let line = line.unwrap_or_else(|| panic!("nothing says {word} is left out"));
			assert!(
				line.to_lowercase().contains(word),
				"{word} isn't named: {line}"
			);
			for (other, _) in LEFT_OUT.iter().filter(|(other, _)| *other != word) {
				assert!(
					!line.to_lowercase().contains(other),
					"only {word} is there, and the line also names {other}: {line}"
				);
			}
		}
	}
}

#[test]
fn what_a_budget_month_holds_is_named_only_where_budgets_go() {
	let carried = with(|d| {
		let month = YearMonth::parse("2026-10").unwrap();
		d.budget_cells.insert(
			(month, CategoryId::new("c")),
			BudgetCell {
				month,
				category: CategoryId::new("c"),
				budgeted: Money::ZERO,
				carryover: true,
				goal: None,
				long_goal: false,
			},
		);
	});
	let held = with(|d| {
		d.holds.insert(
			YearMonth::parse("2026-10").unwrap(),
			Some(Money::from_minor(500)),
		);
	});
	for data in [carried, held] {
		let [csv, ynab, ofx] = everywhere(&data);
		assert!(csv.is_some());
		assert_eq!(
			[ynab, ofx],
			[None, None],
			"their first line says budgets can't go"
		);
	}
}

#[test]
fn deleted_and_empty_things_are_not_named() {
	let gone = with(|d| {
		d.rules.insert(RuleId::new("r"), rule("r", true));
		d.schedules.insert(ScheduleId::new("rent"), schedule(true));
		// The rule of a deleted schedule was never one the person made.
		d.rules
			.insert(RuleId::new("rent-rule"), rule("rent-rule", false));
		d.notes.insert("c".to_owned(), Some("  ".to_owned()));
		d.notes.insert("k".to_owned(), None);
		d.holds
			.insert(YearMonth::parse("2026-10").unwrap(), Some(Money::ZERO));
		d.category_meta
			.insert(CategoryId::new("c"), category_meta(None, None));
		d.category_emoji
			.insert(CategoryId::new("c"), CategoryEmoji { emoji: None });
		d.settings.insert(SettingKey::CsvMappings, "[]".to_owned());
	});
	assert_eq!(everywhere(&gone), [None, None, None]);
	assert_eq!(review(&gone), Vec::<String>::new());
}

fn csv(data: &BudgetData) -> String {
	left_out(&CsvExport, data).unwrap()
}

#[test]
fn income_held_automatically_is_held_money_and_not_rollover() {
	let line = csv(&with(|d| carry_over(d, "pay")));
	assert!(line.contains("money held for next month"), "{line}");
	assert!(!line.contains("roll over"), "{line}");
	let line = csv(&with(|d| carry_over(d, "c")));
	assert!(line.contains("roll over overspending"), "{line}");
	assert!(!line.contains("held"), "{line}");
}

#[test]
fn a_tracking_budget_rolls_over_more_than_overspending() {
	for category in ["c", "pay"] {
		let line = csv(&with(|d| {
			d.budget_type = BudgetType::Tracking;
			carry_over(d, category);
		}));
		assert!(line.contains("roll over"), "{line}");
		assert!(
			!line.contains("overspending") && !line.contains("held"),
			"{line}"
		);
	}
}

#[test]
fn an_income_envelope_with_a_leftover_savings_kind_is_not_savings() {
	let data = with(|d| {
		d.category_meta.insert(
			CategoryId::new("pay"),
			category_meta(Some(CategoryKind::Savings), None),
		);
	});
	assert_eq!(everywhere(&data), [None, None, None]);
	assert_eq!(review(&data), Vec::<String>::new());
}

/// Everything here belongs to one envelope or one account.
fn on_one_envelope_and_account() -> BudgetData {
	with(|d| {
		d.goals.insert(
			GoalId::new("goal"),
			Goal {
				category: CategoryId::new("c"),
				icon: Some("star".to_owned()),
				..goal()
			},
		);
		d.category_meta.insert(
			CategoryId::new("c"),
			category_meta(Some(CategoryKind::Savings), Some("hsa")),
		);
		d.category_emoji.insert(
			CategoryId::new("c"),
			CategoryEmoji {
				emoji: Some("🥕".to_owned()),
			},
		);
		carry_over(d, "c");
		d.notes.insert("c".to_owned(), Some("Ask first".to_owned()));
		d.notes
			.insert("account-checking".to_owned(), Some("Joint".to_owned()));
		d.account_meta.insert(
			AccountId::new("checking"),
			AccountMeta {
				label: Some("cash".to_owned()),
				lender: Some("Example Lending".to_owned()),
				..Default::default()
			},
		);
		d.account_identities.insert(
			AccountId::new("checking"),
			AccountIdentity {
				logo: Some("chase".to_owned()),
				..Default::default()
			},
		);
	})
}

#[test]
fn what_belonged_to_a_deleted_envelope_or_account_is_not_named() {
	let mut data = on_one_envelope_and_account();
	data.categories
		.get_mut(&CategoryId::new("c"))
		.unwrap()
		.tombstone = true;
	data.accounts
		.get_mut(&AccountId::new("checking"))
		.unwrap()
		.tombstone = true;
	assert_eq!(left_out(&CsvExport, &data), None);
	assert_eq!(review(&data), Vec::<String>::new());
}

#[test]
fn what_belongs_to_a_hidden_envelope_or_closed_account_is_named_all_the_same() {
	let shown = on_one_envelope_and_account();
	let mut data = shown.clone();
	data.categories
		.get_mut(&CategoryId::new("c"))
		.unwrap()
		.hidden = true;
	data.accounts
		.get_mut(&AccountId::new("checking"))
		.unwrap()
		.closed = true;
	assert_eq!(csv(&data), csv(&shown));
	assert_eq!(review(&data), review(&shown));
	assert!(!review(&data).is_empty());
}

#[test]
fn a_target_is_named_until_actual_has_it() {
	let plain = with(LEFT_OUT[2].1);
	let [line] = review(&plain).try_into().unwrap();
	assert!(line.contains("goal targets."), "{line}");

	let mut noted = plain.clone();
	noted.notes.insert(
		"trip".to_owned(),
		Some("For June\n #goal 500.00".to_owned()),
	);
	assert_eq!(review(&noted), Vec::<String>::new());

	let mut in_a_month = plain.clone();
	shown_in_actual(&mut in_a_month, "trip");
	assert_eq!(review(&in_a_month), Vec::<String>::new());

	let mut elsewhere = plain.clone();
	shown_in_actual(&mut elsewhere, "c");
	elsewhere
		.notes
		.insert("trip".to_owned(), Some("Our goal is June".to_owned()));
	assert_eq!(review(&elsewhere), review(&plain));

	let mut closed = plain;
	closed.goals.get_mut(&GoalId::new("goal")).unwrap().status = GoalStatus::Closed;
	assert_eq!(review(&closed), Vec::<String>::new());
}

fn shown_in_actual(data: &mut BudgetData, category: &str) {
	let month = YearMonth::parse("2026-10").unwrap();
	data.budget_cells.insert(
		(month, CategoryId::new(category)),
		BudgetCell {
			month,
			category: CategoryId::new(category),
			budgeted: Money::ZERO,
			carryover: false,
			goal: Some(Money::from_minor(50_000)),
			long_goal: true,
		},
	);
}

#[test]
fn a_goal_reached_is_history() {
	let reached = with(|d| {
		shown_in_actual(d, "trip");
		d.goals.insert(
			GoalId::new("goal"),
			Goal {
				status: GoalStatus::Reached,
				reached_month: Some(YearMonth::parse("2026-10").unwrap()),
				..goal()
			},
		);
	});
	let [line] = review(&reached).try_into().unwrap();
	assert!(line.contains("goal history"), "{line}");
}

#[test]
fn savings_and_debt_paydown_are_spending_in_actual() {
	let kinds = |kinds: &[(&str, CategoryKind)]| {
		review(&with(|d| {
			for (id, kind) in kinds {
				d.category_meta
					.insert(CategoryId::new(*id), category_meta(Some(*kind), None));
			}
		}))
		.into_iter()
		.nth(1)
		.unwrap()
	};
	assert!(kinds(&[("c", CategoryKind::Savings)]).contains("through a savings envelope"));
	assert!(
		kinds(&[("c", CategoryKind::DebtPrincipal)]).contains("through a debt paydown envelope")
	);
	assert!(
		kinds(&[
			("c", CategoryKind::Savings),
			("trip", CategoryKind::DebtPrincipal)
		])
		.contains("through a savings or debt paydown envelope")
	);
}

#[test]
fn only_a_paused_bill_reads_as_completed_in_actual() {
	let bill = |paused: bool, completed: bool, tombstone: bool| {
		review(&with(|d| {
			d.schedules.insert(
				ScheduleId::new("rent"),
				Schedule {
					completed,
					..schedule(tombstone)
				},
			);
			d.schedule_meta.insert(
				ScheduleId::new("rent"),
				ScheduleMeta {
					paused,
					..Default::default()
				},
			);
		}))
	};
	let [line] = bill(true, true, false).try_into().unwrap();
	assert!(line.contains("paused as completed"), "{line}");
	for said_nothing in [
		bill(false, true, false),
		bill(true, false, false),
		bill(true, true, true),
	] {
		assert_eq!(said_nothing, Vec::<String>::new());
	}
}

#[test]
fn where_a_person_filed_something_is_named_only_when_they_chose() {
	let rent = |change: fn(&mut BudgetData)| {
		review(&with(|d| {
			d.schedules.insert(ScheduleId::new("rent"), schedule(false));
			change(d);
		}))
	};
	assert_eq!(rent(|_| {}), Vec::<String>::new());
	for place in [Filing::Bill, Filing::Paycheck, Filing::Scheduled] {
		let [line] = review(&with(|d| filed(d, "rent", place)))
			.try_into()
			.unwrap();
		assert!(line.contains("what you chose under File As."), "{line}");
	}
	let deleted = with(|d| {
		filed(d, "rent", Filing::Scheduled);
		d.schedules.insert(ScheduleId::new("rent"), schedule(true));
	});
	assert_eq!(review(&deleted), Vec::<String>::new());
}

#[test]
fn a_transfer_only_actual_posts_says_which_account_takes_it() {
	let line = |closed: bool, deleted: bool| {
		let outside = OutsideTheBudget {
			actual_posts_to_closed: closed,
			actual_posts_to_deleted: deleted,
			..Default::default()
		};
		reviewed(&budget(), outside).concat()
	};
	assert!(line(true, false).contains("in the closed account"));
	assert!(line(false, true).contains("is deleted, but Actual adds only one side"));
	assert!(line(true, true).contains("closed or deleted"));
	assert_eq!(line(false, false), "");
}

#[test]
fn each_way_actual_reads_a_bill_differently_has_its_own_line() {
	let lines = |outside| actual_export_review(&budget(), outside, &NoteLines::new());
	let loans = OutsideTheBudget {
		loan_bills: 2,
		..Default::default()
	};
	let part_paid = OutsideTheBudget {
		part_paid_dates: 1,
		..Default::default()
	};
	let own_amounts = OutsideTheBudget {
		own_amount_dates: 3,
		..Default::default()
	};
	for (outside, count, says) in [
		(loans, 2, "interest"),
		(part_paid, 1, "as finished"),
		(own_amounts, 3, "usual amount"),
	] {
		let [line] = lines(outside).try_into().unwrap();
		assert_eq!(
			(line.kind, line.count),
			(LossKind::ReadsDifferentlyInActual, count)
		);
		assert!(line.message.contains(says), "{}", line.message);
	}
}

#[test]
fn revert_upgrade_is_named_only_when_it_is_offered() {
	let upgraded = with(|d| {
		d.migration_applied.insert(
			"goal:trip".to_owned(),
			MigrationApplied {
				key: "goal:trip".to_owned(),
				prior: "{}".to_owned(),
			},
		);
	});
	assert_eq!(review(&upgraded), Vec::<String>::new());
	let offered = OutsideTheBudget {
		can_revert: true,
		..Default::default()
	};
	let [line] = reviewed(&upgraded, offered).try_into().unwrap();
	assert!(line.contains("Revert Upgrade"), "{line}");
	assert_eq!(json(&upgraded, false), [""; 0]);
	assert_eq!(
		json(&upgraded, true),
		["Anyone you give this file to also gets the earlier versions kept for Revert Upgrade."]
	);
}

#[test]
fn the_actual_review_counts_what_goes_along() {
	let picture = AccountIdentity {
		image: Some(vec![1]),
		..Default::default()
	};
	let one = with(|d| {
		d.ai_proposals.insert(ProposalId::new("p"), proposal("p"));
		d.account_identities
			.insert(AccountId::new("checking"), picture.clone());
	});
	let [line] = review(&one).try_into().unwrap();
	assert!(
		line.contains("1 suggestion ") && line.contains("1 picture "),
		"{line}"
	);

	let more = with(|d| {
		for id in ["p", "q"] {
			d.ai_proposals.insert(ProposalId::new(id), proposal(id));
		}
		d.account_identities
			.insert(AccountId::new("checking"), picture.clone());
		d.schedules.insert(ScheduleId::new("rent"), schedule(false));
		d.schedule_meta
			.entry(ScheduleId::new("rent"))
			.or_default()
			.image = Some(vec![1]);
	});
	let [line] = review(&more).try_into().unwrap();
	assert!(
		line.contains("2 suggestions ") && line.contains("2 pictures "),
		"{line}"
	);
}

/// Everything a list can name, at once.
fn full() -> BudgetData {
	with(|d| {
		for (_, fill) in LEFT_OUT {
			fill(d);
		}
		d.account_meta.insert(
			AccountId::new("checking"),
			AccountMeta {
				label: Some("cash".to_owned()),
				lender: Some("Example Lending".to_owned()),
				..Default::default()
			},
		);
		let month = YearMonth::parse("2026-10").unwrap();
		d.budget_cells.insert(
			(month, CategoryId::new("c")),
			BudgetCell {
				month,
				category: CategoryId::new("c"),
				budgeted: Money::ZERO,
				carryover: true,
				goal: None,
				long_goal: false,
			},
		);
		d.holds.insert(month, Some(Money::from_minor(500)));
		d.goals.insert(
			GoalId::new("goal"),
			Goal {
				target_date: CivilDate::new(2027, 6, 1).ok(),
				icon: Some("airplane".to_owned()),
				color: Some("teal".to_owned()),
				..goal()
			},
		);
		d.schedule_meta.insert(
			ScheduleId::new("rent"),
			ScheduleMeta {
				display_name: Some("Rent".to_owned()),
				icon: Some("house".to_owned()),
				..Default::default()
			},
		);
		d.account_identities.insert(
			AccountId::new("checking"),
			AccountIdentity {
				logo: Some("example-bank".to_owned()),
				..Default::default()
			},
		);
		d.account_identities.insert(
			AccountId::new("savings"),
			AccountIdentity {
				image: Some(vec![1]),
				..Default::default()
			},
		);
		d.ai_proposals.insert(ProposalId::new("q"), proposal("q"));
		add_report_card(d, false);
		add_card(d, "face", CardKind::Credit, |card| {
			card.last_four = Some("4242".to_owned());
			card.name_on_card = Some("J Example".to_owned());
			card.picture = Some(vec![1]);
		});
		add_card(d, "gift", CardKind::Gift, |card| {
			card.picture = Some(vec![1])
		});
		d.settings
			.insert(SettingKey::EntityName, "The Example Household".to_owned());
		d.settings
			.insert(SettingKey::CsvMappings, r#"[{"name":"Bank"}]"#.to_owned());
		d.category_meta.insert(
			CategoryId::new("trip"),
			category_meta(Some(CategoryKind::DebtPrincipal), None),
		);
		d.schedules.insert(
			ScheduleId::new("gym"),
			Schedule {
				id: ScheduleId::new("gym"),
				completed: true,
				..schedule(false)
			},
		);
		d.schedule_meta.insert(
			ScheduleId::new("gym"),
			ScheduleMeta {
				paused: true,
				..Default::default()
			},
		);
	})
}

fn add_report_card(d: &mut BudgetData, tombstone: bool) {
	let id = ReportCardId::new("card");
	d.report_cards.insert(
		id.clone(),
		ReportCard {
			id,
			page: DashboardPageId::new("page"),
			kind: ReportCardKind::Bills,
			x: 0,
			y: -2,
			width: 6,
			height: 2,
			name: None,
			period: None,
			tombstone,
		},
	);
}

#[test]
fn report_cards_are_named_until_theyre_removed() {
	let live = with(|d| add_report_card(d, false));
	assert_eq!(
		review(&live),
		[
			"Actual won't show Veritas's own report cards. All of it stays in the file and comes back when you import it into Veritas."
		]
	);
	for line in everywhere(&live) {
		let line = line.unwrap();
		assert!(
			line.contains("leaves out report pages and saved reports."),
			"{line}"
		);
	}

	let removed = with(|d| add_report_card(d, true));
	assert_eq!(review(&removed), [""; 0]);
	assert_eq!(everywhere(&removed), [None, None, None]);
}

#[test]
fn a_full_list_reads_as_sentences() {
	let [csv, ynab, ofx] = everywhere(&full());
	assert_eq!(
		csv.unwrap(),
		"A CSV export leaves out rules, bills and paychecks, scheduled transactions, goals, what-ifs, report pages and saved reports, statement packets, suggestions from your AI app, and cards in your Wallet. It also leaves out which envelopes roll over overspending, money held for next month, which envelopes are for savings or debt paydown, tax buckets, account groups, account types, loan details, tag colors, emoji and pictures, what you pinned to the sidebar, and notes on envelopes, accounts and months. An Actual export doesn't, though gift and transit card numbers, PINs and pictures stay out of it too."
	);
	assert_eq!(
		ynab.unwrap(),
		"A YNAB export leaves out rules, bills and paychecks, scheduled transactions, goals, what-ifs, report pages and saved reports, statement packets, suggestions from your AI app, and cards in your Wallet. It also leaves out which envelopes are for savings or debt paydown, tax buckets, account groups, account types, loan details, tag colors, emoji and pictures, what you pinned to the sidebar, and notes on envelopes, accounts and months. An Actual export doesn't, though gift and transit card numbers, PINs and pictures stay out of it too."
	);
	assert!(ofx.unwrap().starts_with("An OFX export leaves out rules,"));
	assert_eq!(
		reviewed(
			&full(),
			OutsideTheBudget {
				has_statement_pages: true,
				can_revert: true,
				actual_posts_to_closed: true,
				actual_posts_to_deleted: true,
				loan_bills: 1,
				part_paid_dates: 1,
				own_amount_dates: 1,
			}
		),
		[
			"Actual won't show goal targets, dates, icons and colors, which tags count toward a tax bucket, which envelopes are for savings or debt paydown, loan details, account types, what-ifs, Veritas's own report cards, statement packets, what you pinned to the sidebar, bill icons, what you chose under File As, emoji and bank logos, cards in your Wallet, and the name on your statements. All of it stays in the file and comes back when you import it into Veritas.",
			NOT_ON_CARDS,
			"Actual counts money you move off budget through a savings or debt paydown envelope as spending.",
			"Actual shows a bill, paycheck or scheduled transaction you've paused as completed, as if it had ended. It comes back paused when you import the file into Veritas.",
			"We skip a transfer that posts by itself while the account on its other side is closed or deleted, but Actual doesn't. It adds both sides when that account is closed and only one side when it's deleted, on the transfer's date, or as soon as it opens the file if that date has passed.",
			"When Actual posts a bill that pays a loan, it doesn't split out interest or escrow, so they come off the loan's balance too.",
			"When you've paid part of a bill or received part of a paycheck, Actual counts that date as finished and doesn't show what's left. If another app rebuilds the file, importing it here keeps the payments and next dates but loses what's left, so that date reads as finished in Veritas too.",
			"For a coming date you gave its own amount, Actual shows and posts the usual amount instead.",
			"Anyone you give this file to also gets 2 suggestions from your AI app, 2 pictures you uploaded, your statement packets, the last four digits and names on your cards, your saved CSV mappings, and the earlier versions that Revert Upgrade can put back. If your Actual syncs to a server, importing the file sends it there too.",
			"Your statement packets aren't in the file, and neither are the settings kept on this Mac, like the backup folder and what your AI app can see.",
		]
	);
	assert_eq!(
		json(&full(), true),
		[
			NOT_ON_CARDS_IN_JSON,
			"Anyone you give this file to also gets 2 suggestions from your AI app, 2 pictures you uploaded, your statement packets, the last four digits and names on your cards, your saved CSV mappings, and the earlier versions kept for Revert Upgrade.",
		]
	);
}

#[test]
fn what_a_note_line_tells_isnt_listed_as_unseen() {
	let data = full();
	let lines = note_lines(&data, CivilDate::new(2026, 12, 23).unwrap());
	let said: Vec<String> = actual_export_review(&data, OutsideTheBudget::default(), &lines)
		.into_iter()
		.map(|loss| loss.message)
		.collect();
	assert!(
		said[0].starts_with(
			"Actual won't show goal icons and colors, which tags count toward a tax bucket, loan details,"
		),
		"{}",
		said[0]
	);
	assert_eq!(said[1], NOT_ON_CARDS);
	assert_eq!(
		said[2],
		"We add a line starting with \"Veritas:\" to the notes on goals, and savings and debt paydown envelopes, so you can read those details in Actual. If the file comes back to Veritas untouched, we take the line out again, and if you edit it in Actual, it becomes your own text and we stop adding one to that note."
	);
}

#[test]
fn a_bill_left_without_a_name_is_counted() {
	let data = with(|d| {
		for id in ["a", "b"] {
			let id = ScheduleId::new(id);
			d.schedules.insert(
				id.clone(),
				Schedule {
					id: id.clone(),
					name: None,
					..schedule(false)
				},
			);
			d.schedule_meta.insert(
				id,
				ScheduleMeta {
					display_name: Some("Rent".to_owned()),
					..Default::default()
				},
			);
		}
	});
	assert_eq!(
		review(&data),
		[
			"Actual shows 2 of your bills, paychecks and scheduled transactions without a name, because another one there already has that name or a budget template uses it."
		]
	);
}

#[test]
fn one_thing_reads_as_a_sentence_too() {
	let [csv, _, _] = everywhere(&with(LEFT_OUT[10].1));
	assert_eq!(
		csv.unwrap(),
		"A CSV export leaves out notes on envelopes, accounts and months. An Actual export doesn't."
	);
	let [csv, _, _] = everywhere(&with(LEFT_OUT[0].1));
	assert_eq!(
		csv.unwrap(),
		"A CSV export leaves out rules. An Actual export doesn't."
	);
}

#[test]
fn statement_pages_are_said_to_stay_only_when_there_are_some() {
	let outside = OutsideTheBudget {
		has_statement_pages: true,
		..Default::default()
	};
	let lines = actual_export_review(&budget(), outside, &NoteLines::new());
	assert_eq!(
		lines.iter().map(|loss| loss.kind).collect::<Vec<_>>(),
		[LossKind::StaysOnThisMac]
	);
}

fn fill_interest(data: &mut BudgetData, wanted: fn(&Row) -> bool) {
	let checking = AccountId::new("checking");
	let rows = interest_rows(
		&checking,
		&checking,
		&CategoryId::new("pay"),
		&TransactionId::new("t"),
	);
	for row in rows.into_iter().filter(wanted) {
		Change::put(data, row).apply(data);
	}
}

/// One table filled at a time, by its `veritas_*` name.
const ACTUAL_TABLES: [(&str, Fill); 29] = [
	("veritas_account_interest", |d| {
		fill_interest(d, |row| matches!(row, Row::AccountInterest(_)));
	}),
	("veritas_account_rate", |d| {
		fill_interest(d, |row| matches!(row, Row::AccountRate(_)));
	}),
	("veritas_interest_period", |d| {
		fill_interest(d, |row| matches!(row, Row::InterestPeriod(_)));
	}),
	("veritas_unpaid_figure", |d| {
		fill_interest(d, |row| matches!(row, Row::UnpaidFigure(_)));
	}),
	("veritas_interest_span", |d| {
		fill_interest(d, |row| matches!(row, Row::InterestSpan(_)));
	}),
	("veritas_account_identity", |d| {
		d.account_identities.insert(
			AccountId::new("checking"),
			AccountIdentity {
				logo: Some("chase".to_owned()),
				..Default::default()
			},
		);
	}),
	("veritas_account_meta", LEFT_OUT[9].1),
	("veritas_ai_proposal", LEFT_OUT[13].1),
	("veritas_ai_proposal_decision", |d| {
		d.ai_proposals.insert(ProposalId::new("p"), proposal("p"));
		let key = ProposalChangeKey {
			proposal: ProposalId::new("p"),
			change: "c1".to_owned(),
		};
		d.ai_decisions.insert(
			key.clone(),
			AiProposalDecision {
				key,
				decision: ProposalDecision::Approved,
			},
		);
	}),
	("veritas_asset_valuation", |d| {
		d.asset_valuations.insert(
			ValuationId::new("v"),
			AssetValuation {
				id: ValuationId::new("v"),
				account: AccountId::new("checking"),
				date: CivilDate::new(2026, 10, 31).unwrap(),
				value: Money::from_minor(100),
				source: ValuationSource::Manual,
				note: None,
				needs_review: false,
				previous_value: None,
				release: 0,
				created_at: 1,
			},
		);
	}),
	("veritas_bill_occurrence", |d| {
		let key = (ScheduleId::new("rent"), CivilDate::new(2027, 2, 1).unwrap());
		d.bill_occurrences.insert(
			key.clone(),
			BillOccurrence {
				bill: key.0,
				date: key.1,
				amount: Money::from_minor(-90_000),
				paid_from: Money::from_minor(-90_000),
			},
		);
	}),
	("veritas_bill_payment", |d| {
		d.bill_payments.insert(
			TransactionId::new("t"),
			BillPayment {
				transaction: TransactionId::new("t"),
				bill: ScheduleId::new("rent"),
				date: CivilDate::new(2027, 2, 1).unwrap(),
				through: None,
				undivided: false,
			},
		);
	}),
	("veritas_card", LEFT_OUT[18].1),
	("veritas_card_move", |d| {
		d.card_moves.insert(
			TransactionId::new("t"),
			CardMove {
				transaction: TransactionId::new("t"),
				account: AccountId::new("checking"),
				other_account: None,
				envelope: CategoryId::new("c"),
				other: None,
				month: YearMonth::parse("2026-10").unwrap(),
				amount: Money::from_minor(100),
				owed: Money::ZERO,
			},
		);
	}),
	("veritas_category_emoji", LEFT_OUT[12].1),
	("veritas_category_meta", LEFT_OUT[5].1),
	("veritas_goal", |d| {
		d.goals.insert(
			GoalId::new("goal"),
			Goal {
				icon: Some("star".to_owned()),
				..goal()
			},
		);
	}),
	("veritas_import_source", |d| {
		d.import_sources.insert(
			TransactionId::new("t"),
			ImportSource {
				provider: "ofx".to_owned(),
				account: AccountId::new("checking"),
				external_id: None,
				fingerprint: None,
				batch: "b".to_owned(),
			},
		);
	}),
	("veritas_loan_payment_part", |d| {
		d.loan_payment_parts.insert(
			LoanPaymentPartId::new("p"),
			LoanPaymentPart {
				id: LoanPaymentPartId::new("p"),
				payment: TransactionId::new("t"),
				line: TransactionId::new("l"),
				part: LoanPart::Interest,
				loan: Some(veritas_domain::AccountId::new("part-loan")),
				computed: None,
				tombstone: false,
			},
		);
	}),
	("veritas_meta", |d| {
		d.settings
			.insert(SettingKey::EntityName, "The Example Household".to_owned());
	}),
	("veritas_migration_applied", |d| {
		d.migration_applied.insert(
			"k".to_owned(),
			MigrationApplied {
				key: "k".to_owned(),
				prior: "{}".to_owned(),
			},
		);
	}),
	("veritas_pin", LEFT_OUT[17].1),
	("veritas_report_card", |d| add_report_card(d, false)),
	("veritas_scenario", LEFT_OUT[4].1),
	("veritas_schedule_meta", |d| {
		d.schedules.insert(ScheduleId::new("rent"), schedule(false));
		d.schedule_meta.insert(
			ScheduleId::new("rent"),
			ScheduleMeta {
				icon: Some("house".to_owned()),
				..Default::default()
			},
		);
	}),
	("veritas_statement_packet", LEFT_OUT[16].1),
	("veritas_tax_tag", LEFT_OUT[6].1),
	("veritas_transaction_meta", |d| {
		d.transaction_meta.insert(
			TransactionId::new("t"),
			TransactionMeta {
				adjustment: true,
				needs_actual: Some("a rule action".to_owned()),
			},
		);
	}),
	("veritas_widget_override", |d| {
		d.widget_overrides.insert(
			WidgetId::new("w"),
			WidgetOverride {
				widget: WidgetId::new("w"),
				native_type: "net-worth".to_owned(),
				native_meta: "{}".to_owned(),
				fingerprint: "f".to_owned(),
			},
		);
	}),
];

fn repo_file(path: &str) -> String {
	std::fs::read_to_string(
		std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
			.join("../..")
			.join(path),
	)
	.unwrap()
	.replace("\r\n", "\n")
}

/// The tables whose lines in section 12.1 promise the review a mention. Tables
/// still marked `(to add)` aren't stored yet.
fn promised(audit: &str) -> BTreeSet<&str> {
	let section = audit.split_once("### 12.1 ").unwrap().1;
	section
		.split_once("### 12.2 ")
		.unwrap()
		.0
		.lines()
		.filter(|line| !line.contains("(to add)"))
		.filter_map(|line| line.strip_prefix("- `")?.split_once("`:"))
		.filter(|(_, line)| {
			["List only", "List says", "Note line", "Same line", "12.3"]
				.iter()
				.any(|said| line.contains(said))
		})
		.map(|(table, _)| table)
		.collect()
}

#[test]
fn the_actual_review_is_as_complete_as_the_audit_says() {
	let schema = repo_file("contracts/veritas-schema-v1.sql");
	let filled: BTreeSet<&str> = ACTUAL_TABLES.iter().map(|(table, _)| *table).collect();
	let missing: Vec<&str> = schema
		.lines()
		.filter_map(|line| {
			line.strip_prefix("CREATE TABLE IF NOT EXISTS ")?
				.split_once(' ')
		})
		.map(|(table, _)| table)
		// An event only comes with its scenario, and an export's own record of
		// its note lines isn't the budget's.
		.filter(|table| {
			!["veritas_scenario_event", "veritas_export_note"].contains(table)
				&& !filled.contains(table)
		})
		.collect();
	assert!(
		missing.is_empty(),
		"fill {missing:?} in ACTUAL_TABLES, and say in docs/export-audit.md 12.1 whether the review names it"
	);

	let audit = repo_file("docs/export-audit.md");
	let promised = promised(&audit);
	for (table, fill) in ACTUAL_TABLES {
		let data = with(fill);
		let outside = OutsideTheBudget {
			can_revert: !data.migration_applied.is_empty(),
			own_amount_dates: data.bill_occurrences.len(),
			..Default::default()
		};
		let lines = reviewed(&data, outside);
		assert_eq!(
			!lines.is_empty(),
			promised.contains(table),
			"docs/export-audit.md 12.1 and the review disagree on {table}: {lines:?}"
		);
	}
}

#[test]
fn a_json_export_says_it_holds_the_original_actual_file_only_when_it_does() {
	let said = |origin: Option<Vec<u8>>, include| {
		let options = ExportOptions {
			actual_origin: origin,
			include_actual_origin: include,
			..Default::default()
		};
		JsonExport
			.export(&budget(), &ExportScope::default(), &options)
			.unwrap()
			.losses
			.into_iter()
			.filter(|loss| loss.kind == LossKind::GoesAlong)
			.map(|loss| loss.message)
			.collect::<Vec<_>>()
	};
	assert_eq!(
		said(Some(vec![1]), true),
		["Anyone you give this file to also gets a copy of the Actual file this budget came from."]
	);
	assert_eq!(said(Some(vec![1]), false), [""; 0]);
	assert_eq!(said(None, true), [""; 0]);
}
