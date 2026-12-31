use std::collections::BTreeMap;

use serde_json::{Value, json};
use veritas_domain::YearMonth;

use super::*;

const BUDGET: &str = "4b9c3f1e-0000-4000-8000-000000000001";

fn proposal(changes: Value) -> String {
	json!({
		"format": "veritas.proposal",
		"version": 1,
		"basedOn": { "budgetId": BUDGET, "asOf": "2026-12-05T14:02:11Z" },
		"title": "Cover December dining",
		"changes": changes,
	})
	.to_string()
}

fn one(change: Value) -> Change {
	let mut read = parse_json(&proposal(json!([change]))).unwrap();
	read.changes.remove(0)
}

fn problem(change: Value) -> String {
	match one(change).body {
		Err(Problem::Invalid(reason)) => reason,
		other => panic!("expected an invalid change, got {other:?}"),
	}
}

fn month(text: &str) -> YearMonth {
	YearMonth::parse(text).unwrap()
}

#[test]
fn the_adr_example_reads() {
	let change = one(json!({
		"id": "c1",
		"op": "budget.move",
		"month": "2026-12",
		"from": { "categoryId": "fun", "name": "Fun money" },
		"to": { "categoryId": "dining", "name": "Dining out" },
		"amount": "40.00",
		"expect": { "fromAvailable": "120.00" },
		"reason": "Dining is 38.20 over; Fun money has 120.00 left."
	}));
	assert_eq!(change.id, "c1");
	assert_eq!(
		change.reason,
		"Dining is 38.20 over; Fun money has 120.00 left."
	);
	let Ok(Op::BudgetMove {
		month: m,
		from,
		to,
		amount,
		expect,
	}) = change.body
	else {
		panic!("not a move");
	};
	assert_eq!(m, month("2026-12"));
	assert_eq!(
		from,
		Endpoint::Category(Ref {
			id: Some("fun".into()),
			name: Some("Fun money".into())
		})
	);
	assert!(matches!(to, Endpoint::Category(_)));
	assert_eq!(amount.cents, 4000);
	assert_eq!(expect.from_available.unwrap().cents, 12_000);
}

#[test]
fn a_proposal_is_found_in_a_chat_answer() {
	let text = format!(
		"Here is what I'd change:\n\n```json\n{}\n```\n\nApprove what you like.",
		proposal(json!([{
			"id": "c1", "op": "budget.set", "month": "2026-12",
			"category": { "name": "Groceries" }, "amount": "500.00", "reason": "Typical month."
		}]))
	);
	let read = read(&text).unwrap();
	assert_eq!(read.title, "Cover December dining");
	assert_eq!(read.changes.len(), 1);
	assert!(read.json.starts_with('{'));
}

#[test]
fn whole_proposal_refusals() {
	let cases: [(String, Refusal); 7] = [
		("not json".to_owned(), Refusal::NoProposal),
		("{".to_owned(), Refusal::NotJson(String::new())),
		(
			json!({"format": "veritas.export", "version": 1}).to_string(),
			Refusal::NotAProposal,
		),
		(
			json!({"format": "veritas.proposal", "version": 2, "anything": true}).to_string(),
			Refusal::NewerVersion(2),
		),
		(
			json!({"format": "veritas.proposal", "version": "1"}).to_string(),
			Refusal::UnknownVersion,
		),
		(proposal(json!([])), Refusal::NoChanges),
		(
			proposal(json!([
				{"id": "c1", "op": "goal.create", "name": "A", "target": "1.00", "reason": "r"},
				{"id": "c1", "op": "goal.create", "name": "B", "target": "1.00", "reason": "r"}
			])),
			Refusal::DuplicateChangeId("c1".to_owned()),
		),
	];
	for (text, expected) in cases {
		let refused = read(&text).unwrap_err();
		match (&refused, &expected) {
			(Refusal::NotJson(_), Refusal::NotJson(_)) => {}
			_ => assert_eq!(refused, expected, "{text}"),
		}
		assert!(!refused.message().is_empty());
	}
}

#[test]
fn a_newer_version_says_so() {
	let text = json!({"format": "veritas.proposal", "version": 7}).to_string();
	assert_eq!(
		read(&text).unwrap_err().message(),
		"These suggestions were written for a newer version of Veritas. Give the AI app the text from Copy Instructions, and ask it again."
	);
}

#[test]
fn an_unknown_top_level_field_is_refused() {
	let mut value: Value = serde_json::from_str(&proposal(json!([
		{"id": "c1", "op": "goal.create", "name": "A", "target": "1.00", "reason": "r"}
	])))
	.unwrap();
	value["titel"] = json!("typo");
	let refused = parse_json(&value.to_string()).unwrap_err();
	let Refusal::Malformed(reason) = refused else {
		panic!("{refused:?}");
	};
	assert!(reason.contains("titel"), "{reason}");
}

#[test]
fn size_and_count_limits() {
	let big = "x".repeat(MAX_BYTES + 1);
	assert_eq!(read(&big).unwrap_err(), Refusal::TooLarge);
	let changes: Vec<Value> = (0..=MAX_CHANGES)
		.map(|at| json!({"id": format!("c{at}"), "op": "goal.create", "name": "A", "target": "1.00", "reason": "r"}))
		.collect();
	assert_eq!(
		read(&proposal(Value::Array(changes))).unwrap_err(),
		Refusal::TooManyChanges(MAX_CHANGES + 1)
	);
}

#[test]
fn based_on_must_name_a_budget_and_a_time() {
	for based_on in [
		json!({"budgetId": "../etc", "asOf": "2026-12-05T14:02:11Z"}),
		json!({"budgetId": BUDGET, "asOf": "yesterday"}),
		json!({"budgetId": BUDGET, "asOf": "2026-13-05T14:02:11Z"}),
	] {
		let text = json!({
			"format": "veritas.proposal", "version": 1, "basedOn": based_on, "title": "t",
			"changes": [{"id": "c1", "op": "goal.create", "name": "A", "target": "1.00", "reason": "r"}]
		})
		.to_string();
		assert!(matches!(read(&text), Err(Refusal::Malformed(_))), "{text}");
	}
}

#[test]
fn a_change_without_an_id_or_op_refuses_the_proposal() {
	assert!(matches!(
		read(&proposal(json!([{"op": "goal.create"}]))),
		Err(Refusal::Malformed(_))
	));
	assert!(matches!(
		read(&proposal(json!([{"id": "c1"}]))),
		Err(Refusal::Malformed(_))
	));
	assert!(matches!(
		read(&proposal(json!([{"id": "has space", "op": "goal.create"}]))),
		Err(Refusal::Malformed(_))
	));
}

#[test]
fn an_unknown_op_is_unsupported_and_the_rest_still_reads() {
	let read = read(&proposal(json!([
		{"id": "c1", "op": "account.close", "accountId": "x", "reason": "r"},
		{"id": "c2", "op": "goal.create", "name": "Trip", "target": "900.00", "reason": "r"}
	])))
	.unwrap();
	assert_eq!(read.changes[0].body, Err(Problem::Unsupported));
	assert_eq!(
		Problem::Unsupported.ai_message("account.close"),
		"We can't make this kind of change (account.close)."
	);
	assert_eq!(
		Problem::Unsupported.message(),
		"We can't make this kind of change."
	);
	assert!(read.changes[1].body.is_ok());
}

#[test]
fn a_float_amount_is_refused_on_its_change() {
	let reason = problem(json!({
		"id": "c1", "op": "budget.set", "month": "2026-12",
		"category": {"name": "Groceries"}, "amount": 40.5, "reason": "r"
	}));
	assert!(reason.contains("string"), "{reason}");
}

#[test]
fn a_misspelled_field_is_refused_on_its_change() {
	let reason = problem(json!({
		"id": "c1", "op": "budget.set", "month": "2026-12",
		"category": {"name": "Groceries"}, "amout": "40.00", "reason": "r"
	}));
	assert!(reason.contains("amout"), "{reason}");
}

#[test]
fn a_reason_is_required() {
	let reason = problem(json!({
		"id": "c1", "op": "goal.create", "name": "Trip", "target": "900.00"
	}));
	assert!(reason.contains("reason"), "{reason}");
}

#[test]
fn a_huge_number_never_reaches_a_change() {
	let text = proposal(json!([])).replace(
		"[]",
		"[{\"id\":\"c1\",\"op\":\"budget.set\",\"amount\":1e309}]",
	);
	assert!(matches!(read(&text), Err(Refusal::NotJson(_))));
}

#[test]
fn moves_can_name_to_budget() {
	let change = one(json!({
		"id": "c1", "op": "budget.move", "month": "2026-12",
		"from": {"toBudget": true}, "to": {"name": "Dining out"},
		"amount": "40.00", "reason": "r"
	}));
	let Ok(Op::BudgetMove { from, .. }) = change.body else {
		panic!()
	};
	assert_eq!(from, Endpoint::ToBudget);
	for (from, to) in [
		(json!({"toBudget": true}), json!({"toBudget": true})),
		(json!({"toBudget": false}), json!({"name": "A"})),
		(json!({"toBudget": true, "name": "A"}), json!({"name": "B"})),
		(json!({}), json!({"name": "B"})),
	] {
		problem(json!({
			"id": "c1", "op": "budget.move", "month": "2026-12",
			"from": from, "to": to, "amount": "40.00", "reason": "r"
		}));
	}
	let reason = problem(json!({
		"id": "c1", "op": "budget.move", "month": "2026-12",
		"from": {"name": "A"}, "to": {"name": "B"}, "amount": "-5.00", "reason": "r"
	}));
	assert_eq!(reason, "A move's amount should be more than 0.");
}

#[test]
fn goal_update_tells_null_from_absent() {
	let clear = one(json!({
		"id": "c1", "op": "goal.update", "goal": {"name": "Trip"}, "targetDate": null, "reason": "r"
	}));
	assert!(matches!(
		clear.body,
		Ok(Op::GoalUpdate {
			target_date: DateChange::Clear,
			..
		})
	));
	let keep = one(json!({
		"id": "c1", "op": "goal.update", "goal": {"name": "Trip"}, "target": "1000.00", "reason": "r"
	}));
	assert!(matches!(
		keep.body,
		Ok(Op::GoalUpdate {
			target_date: DateChange::Keep,
			..
		})
	));
	let neither =
		one(json!({"id": "c1", "op": "goal.update", "goal": {"name": "Trip"}, "reason": "r"}))
			.body
			.unwrap_err();
	assert_eq!(
		neither.message(),
		"A goal change needs a new target, a new date, or both."
	);
	assert_eq!(
		neither.ai_message("goal.update"),
		"A goal update needs a new target, a new targetDate, or both."
	);
}

#[test]
fn rule_conditions_are_limited_to_what_the_sentence_editor_supports() {
	let change = one(json!({
		"id": "c1", "op": "rule.create", "match": "any",
		"conditions": [
			{"field": "payee", "op": "oneOf", "value": [{"payeeId": "p1"}, {"name": "Corner Cafe"}]},
			{"field": "amount", "op": "isBetween", "value": ["-20.00", "-1.00"]},
			{"field": "importedPayee", "op": "contains", "value": "STARBUCKS"}
		],
		"actions": [{"field": "category", "value": {"name": "Coffee"}}],
		"reason": "r"
	}));
	let Ok(Op::RuleCreate {
		all,
		conditions,
		actions,
	}) = change.body
	else {
		panic!()
	};
	assert!(!all);
	assert_eq!(conditions.len(), 3);
	assert_eq!(actions[0].field, RuleActionField::Category);
	for condition in [
		json!({"field": "date", "op": "is", "value": "2026-12-01"}),
		json!({"field": "payee", "op": "contains", "value": "x"}),
		json!({"field": "amount", "op": "isBetween", "value": ["5.00", "1.00"]}),
		json!({"field": "amount", "op": "is", "value": 5}),
	] {
		problem(json!({
			"id": "c1", "op": "rule.create", "conditions": [condition],
			"actions": [{"field": "category", "value": {"name": "Coffee"}}], "reason": "r"
		}));
	}
	problem(json!({
		"id": "c1", "op": "rule.create",
		"conditions": [{"field": "notes", "op": "is", "value": "x"}],
		"actions": [{"field": "deleteTransaction", "value": true}], "reason": "r"
	}));
}

#[test]
fn text_from_the_ai_is_cleaned() {
	let change = one(json!({
		"id": "c1", "op": "goal.create",
		"name": "Trip\u{202E}evil\u{200B}",
		"target": "900.00",
		"reason": format!("Line one\nline two{}", "y".repeat(400))
	}));
	let Ok(Op::GoalCreate { name, .. }) = change.body else {
		panic!()
	};
	assert_eq!(name, "Tripevil");
	assert!(!change.reason.contains('\n'));
	assert_eq!(change.reason.chars().count(), REASON_CHARS + 1);
}

fn vocabulary() -> Vocabulary {
	let category = |id: &str, name: &str, group: &str| CategoryEntry {
		id: id.into(),
		name: name.into(),
		group_name: group.into(),
		is_income: false,
	};
	let mut months = BTreeMap::new();
	months.insert(
		month("2026-12"),
		MonthFigures {
			to_budget: 5_000,
			envelopes: [
				("fun".to_owned(), (10_000, 12_000)),
				("dining".to_owned(), (20_000, -3_820)),
			]
			.into_iter()
			.collect(),
		},
	);
	Vocabulary {
		categories: vec![
			category("fun", "Fun money", "Fun"),
			category("dining", "Dining out", "Food"),
			category("misc-a", "Misc", "Everyday"),
			category("misc-b", "Misc", "Fun"),
		],
		goals: vec![GoalEntry {
			id: "trip".into(),
			name: "Trip".into(),
			category_id: "trip-cat".into(),
			target: 90_000,
			target_date: veritas_domain::CivilDate::new(2027, 6, 30).ok(),
			closed: false,
		}],
		accounts: vec![AccountEntry {
			id: "chk".into(),
			name: "Checking".into(),
		}],
		payees: vec![PayeeEntry {
			id: "p1".into(),
			name: "Corner Cafe".into(),
		}],
		transactions: [(
			"t1".to_owned(),
			TransactionEntry {
				id: "t1".into(),
				amount: -450,
				category_id: None,
				takes_no_category: None,
			},
		)]
		.into_iter()
		.collect(),
		months,
	}
}

fn op(change: Value) -> Op {
	one(change).body.unwrap()
}

#[test]
fn the_id_wins_over_the_name() {
	let check = resolve(
		&op(json!({
			"id": "c1", "op": "budget.set", "month": "2026-12",
			"category": {"categoryId": "fun", "name": "Dining out"}, "amount": "1.00", "reason": "r"
		})),
		&vocabulary(),
		&[],
		&(),
	);
	assert_eq!(
		check,
		Check::Ready {
			op: ResolvedOp::BudgetSet {
				month: month("2026-12"),
				category_id: "fun".into(),
				amount: 100
			},
			stale: vec![]
		}
	);
}

#[test]
fn an_unknown_id_falls_back_to_the_name() {
	let check = resolve(
		&op(json!({
			"id": "c1", "op": "budget.set", "month": "2026-12",
			"category": {"categoryId": "made-up", "name": "dining OUT"}, "amount": "1.00", "reason": "r"
		})),
		&vocabulary(),
		&[],
		&(),
	);
	assert!(
		matches!(check, Check::Ready { op: ResolvedOp::BudgetSet { ref category_id, .. }, .. } if category_id == "dining")
	);
}

#[test]
fn an_ambiguous_name_waits_for_a_pick() {
	let change = op(json!({
		"id": "c1", "op": "budget.set", "month": "2026-12",
		"category": {"name": "Misc"}, "amount": "1.00", "reason": "r"
	}));
	let Check::Unresolved(open) = resolve(&change, &vocabulary(), &[], &()) else {
		panic!()
	};
	assert_eq!(open[0].slot, Slot::Category);
	assert_eq!(open[0].candidates.len(), 2);
	assert_eq!(open[0].candidates[0].1, "Misc in Everyday");
	let picked = resolve(
		&change,
		&vocabulary(),
		&[Pick {
			slot: Slot::Category,
			id: "misc-b".into(),
		}],
		&(),
	);
	assert!(
		matches!(picked, Check::Ready { op: ResolvedOp::BudgetSet { ref category_id, .. }, .. } if category_id == "misc-b")
	);
	let bad_pick = resolve(
		&change,
		&vocabulary(),
		&[Pick {
			slot: Slot::Category,
			id: "nope".into(),
		}],
		&(),
	);
	assert!(matches!(bad_pick, Check::Unresolved(_)));
}

#[test]
fn a_missing_name_suggests_the_closest() {
	let Check::Unresolved(open) = resolve(
		&op(json!({
			"id": "c1", "op": "budget.set", "month": "2026-12",
			"category": {"name": "Dining"}, "amount": "1.00", "reason": "r"
		})),
		&vocabulary(),
		&[],
		&(),
	) else {
		panic!()
	};
	assert_eq!(open[0].closest, vec!["Dining out".to_owned()]);
	assert!(open[0].candidates.is_empty());
}

#[test]
fn expect_mismatches_are_stale() {
	let check = resolve(
		&op(json!({
			"id": "c1", "op": "budget.move", "month": "2026-12",
			"from": {"categoryId": "fun"}, "to": {"categoryId": "dining"}, "amount": "40.00",
			"expect": {"fromAvailable": "100.00", "toAvailable": "-38.20", "toBudget": "50.00"},
			"reason": "r"
		})),
		&vocabulary(),
		&[],
		&(),
	);
	let Check::Ready { stale, .. } = check else {
		panic!()
	};
	assert_eq!(stale.len(), 1);
	assert!(matches!(
		&stale[0],
		Stale::Money {
			field: "fromAvailable",
			now: 12_000,
			..
		}
	));
}

#[test]
fn a_move_to_itself_is_invalid() {
	let check = resolve(
		&op(json!({
			"id": "c1", "op": "budget.move", "month": "2026-12",
			"from": {"categoryId": "fun"}, "to": {"name": "fun money"}, "amount": "1.00", "reason": "r"
		})),
		&vocabulary(),
		&[],
		&(),
	);
	assert!(matches!(check, Check::Invalid(_)));
}

#[test]
fn goal_update_keeps_what_it_does_not_change() {
	let check = resolve(
		&op(json!({
			"id": "c1", "op": "goal.update", "goal": {"name": "trip"}, "target": "1200.00",
			"expect": {"target": "800.00"}, "reason": "r"
		})),
		&vocabulary(),
		&[],
		&(),
	);
	let Check::Ready { op, stale } = check else {
		panic!()
	};
	assert_eq!(
		op,
		ResolvedOp::GoalUpdate {
			goal_id: "trip".into(),
			target: 120_000,
			target_date: veritas_domain::CivilDate::new(2027, 6, 30).ok(),
		}
	);
	assert_eq!(stale.len(), 1);
}

#[test]
fn categorizing_checks_the_transaction_and_what_the_ai_saw() {
	let change = op(json!({
		"id": "c1", "op": "transaction.categorize", "transaction": {"transactionId": "t1"},
		"category": {"name": "Dining out"},
		"expect": {"categoryId": null, "amount": "-4.50"}, "reason": "r"
	}));
	assert!(matches!(
		resolve(&change, &vocabulary(), &[], &()),
		Check::Ready { ref stale, .. } if stale.is_empty()
	));
	let mut moved = vocabulary();
	moved.transactions.get_mut("t1").unwrap().category_id = Some("fun".into());
	let Check::Ready { stale, .. } = resolve(&change, &moved, &[], &()) else {
		panic!()
	};
	assert_eq!(
		stale,
		vec![Stale::Category {
			expected: None,
			now: Some("fun".into())
		}]
	);
	let gone = op(json!({
		"id": "c1", "op": "transaction.categorize", "transaction": {"transactionId": "zzz"},
		"category": {"name": "Dining out"}, "reason": "r"
	}));
	assert!(matches!(
		resolve(&gone, &vocabulary(), &[], &()),
		Check::Invalid(_)
	));
}

#[test]
fn rule_references_resolve_each_value() {
	let check = resolve(
		&op(json!({
			"id": "c1", "op": "rule.create",
			"conditions": [
				{"field": "payee", "op": "oneOf", "value": [{"payeeId": "p1"}, {"name": "Nobody"}]},
				{"field": "account", "op": "is", "value": {"name": "checking"}}
			],
			"actions": [{"field": "category", "value": {"name": "Dining out"}}],
			"reason": "r"
		})),
		&vocabulary(),
		&[],
		&(),
	);
	let Check::Unresolved(open) = check else {
		panic!()
	};
	assert_eq!(open.len(), 1);
	assert_eq!(open[0].slot, Slot::ConditionItem(0, 1));
	assert_eq!(open[0].kind, Kind::Payee);
}

#[test]
fn slots_round_trip_as_text() {
	for slot in [
		Slot::Category,
		Slot::From,
		Slot::To,
		Slot::Goal,
		Slot::Condition(2),
		Slot::ConditionItem(1, 3),
		Slot::Action(0),
	] {
		assert_eq!(slot.to_string().parse::<Slot>(), Ok(slot));
	}
	assert!("conditions.x".parse::<Slot>().is_err());
}

#[test]
fn the_skill_file_is_the_prompt_with_frontmatter() {
	let skill =
		include_str!("../../../../docs/ai/skills/veritas-proposal/SKILL.md").replace("\r\n", "\n");
	let body = skill
		.strip_prefix("---\n")
		.and_then(|rest| rest.split_once("\n---\n\n"))
		.map(|(front, body)| {
			assert!(front.contains("name: veritas-proposal\n"));
			assert!(front.contains("description: "));
			body
		})
		.expect("SKILL.md starts with name and description frontmatter");
	assert_eq!(body, instructions());
}

#[test]
fn every_example_in_the_prompt_reads() {
	let text = instructions();
	let examples: Vec<&str> = text
		.split("```json\n")
		.skip(1)
		.map(|part| part.split("\n```").next().unwrap())
		.collect();
	assert!(examples.len() >= 7);
	for example in &examples[1..] {
		let change: Value = serde_json::from_str(&example.replace('…', "x")).unwrap();
		let read = parse_json(&proposal(json!([change]))).unwrap();
		assert!(
			read.changes[0].body.is_ok(),
			"{example}: {:?}",
			read.changes[0].body
		);
	}
	let whole = examples[0]
		.replace(
			"<from the snapshot>\", \"asOf\": \"<from the snapshot>",
			&format!("{BUDGET}\", \"asOf\": \"2026-12-05T14:02:11Z"),
		)
		.replace("<id>", "x");
	assert!(parse_json(&whole).unwrap().changes[0].body.is_ok());
}

#[test]
fn the_prompt_carries_the_rounded_expect_line_word_for_word() {
	let spec = include_str!("../../../../docs/finance/proposals.md");
	let line = "If the snapshot says its amounts are rounded or shown as percentages, leave out every expect field that holds an amount. Keep the others.";
	assert!(spec.contains(line));
	assert!(instructions().contains(line));
}

fn refused_with(change: Value, vocabulary: &Vocabulary) -> String {
	match resolve(&op(change), vocabulary, &[], &()) {
		Check::Invalid(message) => message,
		Check::Worded { card, ai } => {
			assert_eq!(card, TO_BUDGET_EXPECT_CARD);
			ai.to_owned()
		}
		other => panic!("expected a refusal, got {other:?}"),
	}
}

#[test]
fn an_expect_on_a_to_budget_end_is_refused_not_skipped() {
	let spec = include_str!("../../../../docs/finance/proposals.md");
	for message in [
		TO_BUDGET_EXPECT_CARD,
		FROM_TO_BUDGET_EXPECT,
		TO_TO_BUDGET_EXPECT,
	] {
		assert!(spec.contains(&format!("`{message}`")), "{message}");
	}
	let vocabulary = vocabulary();
	assert_eq!(
		refused_with(
			json!({ "id": "m", "op": "budget.move", "month": "2026-12", "from": { "toBudget": true }, "to": { "categoryId": "fun" }, "amount": "10.00", "expect": { "fromAvailable": "50.00" }, "reason": "r" }),
			&vocabulary
		),
		FROM_TO_BUDGET_EXPECT
	);
	assert_eq!(
		refused_with(
			json!({ "id": "m", "op": "budget.move", "month": "2026-12", "from": { "categoryId": "fun" }, "to": { "toBudget": true }, "amount": "10.00", "expect": { "toAvailable": "50.00" }, "reason": "r" }),
			&vocabulary
		),
		TO_TO_BUDGET_EXPECT
	);
	let accepted = op(
		json!({ "id": "m", "op": "budget.move", "month": "2026-12", "from": { "toBudget": true }, "to": { "categoryId": "fun" }, "amount": "10.00", "expect": { "toBudget": "50.00", "toAvailable": "120.00" }, "reason": "r" }),
	);
	assert!(matches!(
		resolve(&accepted, &vocabulary, &[], &()),
		Check::Ready { .. }
	));
}

#[test]
fn setting_an_income_category_is_refused() {
	let spec = include_str!("../../../../docs/finance/proposals.md");
	assert!(spec.contains(&format!("`{INCOME_SET}`")));
	let mut vocabulary = vocabulary();
	vocabulary.categories.push(CategoryEntry {
		id: "salary".into(),
		name: "Salary".into(),
		group_name: "Income".into(),
		is_income: true,
	});
	assert_eq!(
		refused_with(
			json!({ "id": "s", "op": "budget.set", "month": "2026-12", "category": { "name": "Salary" }, "amount": "100.00", "reason": "r" }),
			&vocabulary
		),
		INCOME_SET
	);
}
