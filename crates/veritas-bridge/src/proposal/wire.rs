//! Version 1 on the wire. Every object is a strict serde type
//! (`deny_unknown_fields`), so a misspelled field is an error, never a field
//! quietly dropped. The format and version are read before anything else, so
//! a newer proposal is refused as newer rather than as malformed.

use std::collections::BTreeSet;

use serde::Deserialize;
use serde::de::DeserializeOwned;
use serde_json::Value;

use super::amount::{self, Amount};
use super::{
	BasedOn, BudgetMoveExpect, BudgetSetExpect, CHANGE_ID_CHARS, CategorizeExpect, Change,
	DateChange, Endpoint, FORMAT, GoalUpdateExpect, MAX_CHANGES, Op, Problem, Proposal,
	REASON_CHARS, RULE_PARTS, Ref, Refusal, RuleAction, RuleActionField, RuleCondition, RuleField,
	RuleOp, RuleValue, TITLE_CHARS, VERSION, civil_date, year_month,
};
use crate::text::{NAME_CHARS, NOTE_CHARS, PAYEE_CHARS, clean};

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct ProposalWire {
	#[serde(rename = "format")]
	_format: String,
	#[serde(rename = "version")]
	_version: Value,
	based_on: BasedOnWire,
	title: String,
	changes: Vec<Value>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct BasedOnWire {
	budget_id: String,
	as_of: String,
}

#[derive(Deserialize)]
#[serde(transparent)]
struct AmountWire(String);

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct CategoryRefWire {
	category_id: Option<String>,
	name: Option<String>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct GoalRefWire {
	goal_id: Option<String>,
	name: Option<String>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct PayeeRefWire {
	payee_id: Option<String>,
	name: Option<String>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct AccountRefWire {
	account_id: Option<String>,
	name: Option<String>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct TransactionRefWire {
	transaction_id: String,
	#[serde(rename = "name")]
	_name: Option<String>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct EndpointWire {
	category_id: Option<String>,
	name: Option<String>,
	to_budget: Option<bool>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct BudgetSetWire {
	#[serde(rename = "id")]
	_id: String,
	#[serde(rename = "op")]
	_op: String,
	month: String,
	category: CategoryRefWire,
	amount: AmountWire,
	expect: Option<BudgetSetExpectWire>,
	#[serde(rename = "reason")]
	_reason: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct BudgetSetExpectWire {
	budgeted: Option<AmountWire>,
	available: Option<AmountWire>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct BudgetMoveWire {
	#[serde(rename = "id")]
	_id: String,
	#[serde(rename = "op")]
	_op: String,
	month: String,
	from: EndpointWire,
	to: EndpointWire,
	amount: AmountWire,
	expect: Option<BudgetMoveExpectWire>,
	#[serde(rename = "reason")]
	_reason: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct BudgetMoveExpectWire {
	from_available: Option<AmountWire>,
	to_available: Option<AmountWire>,
	to_budget: Option<AmountWire>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct GoalCreateWire {
	#[serde(rename = "id")]
	_id: String,
	#[serde(rename = "op")]
	_op: String,
	name: String,
	target: AmountWire,
	target_date: Option<String>,
	#[serde(rename = "reason")]
	_reason: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct GoalUpdateWire {
	#[serde(rename = "id")]
	_id: String,
	#[serde(rename = "op")]
	_op: String,
	goal: GoalRefWire,
	target: Option<AmountWire>,
	#[serde(default, deserialize_with = "present")]
	target_date: Option<Option<String>>,
	expect: Option<GoalUpdateExpectWire>,
	#[serde(rename = "reason")]
	_reason: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct GoalUpdateExpectWire {
	target: Option<AmountWire>,
	#[serde(default, deserialize_with = "present")]
	target_date: Option<Option<String>>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct RuleCreateWire {
	#[serde(rename = "id")]
	_id: String,
	#[serde(rename = "op")]
	_op: String,
	#[serde(rename = "match")]
	matching: Option<String>,
	conditions: Vec<RuleConditionWire>,
	actions: Vec<RuleActionWire>,
	#[serde(rename = "reason")]
	_reason: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct RuleConditionWire {
	field: String,
	op: String,
	value: Value,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct RuleActionWire {
	field: String,
	value: Value,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct CategorizeWire {
	#[serde(rename = "id")]
	_id: String,
	#[serde(rename = "op")]
	_op: String,
	transaction: TransactionRefWire,
	category: CategoryRefWire,
	expect: Option<CategorizeExpectWire>,
	#[serde(rename = "reason")]
	_reason: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct CategorizeExpectWire {
	#[serde(default, deserialize_with = "present")]
	category_id: Option<Option<String>>,
	amount: Option<AmountWire>,
}

/// Tells a key given as `null` (`Some(None)`) from a key left out (`None`).
fn present<'de, D>(deserializer: D) -> Result<Option<Option<String>>, D::Error>
where
	D: serde::Deserializer<'de>,
{
	Option::<String>::deserialize(deserializer).map(Some)
}

pub(super) fn parse(json: &str) -> Result<Proposal, Refusal> {
	let value: Value =
		serde_json::from_str(json).map_err(|error| Refusal::NotJson(error.to_string()))?;
	let object = value
		.as_object()
		.ok_or_else(|| Refusal::Malformed("it should be a JSON object.".to_owned()))?;
	if object.get("format").and_then(Value::as_str) != Some(FORMAT) {
		return Err(Refusal::NotAProposal);
	}
	match object.get("version").and_then(Value::as_u64) {
		Some(VERSION) => {}
		Some(newer) if newer > VERSION => return Err(Refusal::NewerVersion(newer)),
		_ => return Err(Refusal::UnknownVersion),
	}
	let wire: ProposalWire = serde_json::from_value(value.clone())
		.map_err(|error| Refusal::Malformed(sentence(&error.to_string())))?;
	let based_on = based_on(wire.based_on)?;
	if wire.changes.is_empty() {
		return Err(Refusal::NoChanges);
	}
	if wire.changes.len() > MAX_CHANGES {
		return Err(Refusal::TooManyChanges(wire.changes.len()));
	}
	let mut seen = BTreeSet::new();
	let mut changes = Vec::with_capacity(wire.changes.len());
	for (at, raw) in wire.changes.iter().enumerate() {
		let change = change(at, raw)?;
		if !seen.insert(change.id.clone()) {
			return Err(Refusal::DuplicateChangeId(change.id));
		}
		changes.push(change);
	}
	Ok(Proposal {
		based_on,
		title: clean(&wire.title, TITLE_CHARS),
		changes,
		json: json.to_owned(),
	})
}

fn sentence(text: &str) -> String {
	let mut text = text.trim().to_owned();
	if !text.ends_with('.') {
		text.push('.');
	}
	text
}

fn based_on(wire: BasedOnWire) -> Result<BasedOn, Refusal> {
	let id_ok = (1..=64).contains(&wire.budget_id.len())
		&& wire
			.budget_id
			.bytes()
			.all(|b| b.is_ascii_alphanumeric() || b == b'-');
	if !id_ok {
		return Err(Refusal::Malformed(
			"basedOn.budgetId should be the budget id from the snapshot.".to_owned(),
		));
	}
	if !is_utc_time(&wire.as_of) {
		return Err(Refusal::Malformed(
			"basedOn.asOf should be the snapshot's asOf, a UTC time like 2026-12-05T14:02:11Z."
				.to_owned(),
		));
	}
	Ok(BasedOn {
		budget_id: wire.budget_id,
		as_of: wire.as_of,
	})
}

fn is_utc_time(text: &str) -> bool {
	let Some((date, time)) = text.split_once('T') else {
		return false;
	};
	let time = time.as_bytes();
	civil_date(date).is_some()
		&& time.len() == 9
		&& time[2] == b':'
		&& time[5] == b':'
		&& time[8] == b'Z'
		&& [0, 1, 3, 4, 6, 7]
			.iter()
			.all(|at| time[*at].is_ascii_digit())
}

/// The id and op every change must have, so it can be listed and decided.
/// Everything else is checked by `body`, and a problem there marks only this
/// change.
fn change(at: usize, raw: &Value) -> Result<Change, Refusal> {
	let number = at + 1;
	let object = raw
		.as_object()
		.ok_or_else(|| Refusal::Malformed(format!("change {number} should be an object.")))?;
	let id = object
		.get("id")
		.and_then(Value::as_str)
		.ok_or_else(|| Refusal::Malformed(format!("change {number} has no id.")))?;
	let id_ok = (1..=CHANGE_ID_CHARS).contains(&id.len())
		&& id
			.bytes()
			.all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.'));
	if !id_ok {
		return Err(Refusal::Malformed(format!(
			"change {number}'s id should be up to {CHANGE_ID_CHARS} letters, digits, dots, dashes or underscores."
		)));
	}
	let op = object
		.get("op")
		.and_then(Value::as_str)
		.ok_or_else(|| Refusal::Malformed(format!("change {id} has no op.")))?;
	let reason = object
		.get("reason")
		.and_then(Value::as_str)
		.map(|text| clean(text, REASON_CHARS))
		.unwrap_or_default();
	Ok(Change {
		id: id.to_owned(),
		op: clean(op, CHANGE_ID_CHARS),
		reason,
		body: body(op, raw),
	})
}

fn strict<T: DeserializeOwned>(raw: &Value) -> Result<T, Problem> {
	serde_json::from_value(raw.clone())
		.map_err(|error| Problem::Invalid(sentence(&error.to_string())))
}

fn invalid<T>(text: impl Into<String>) -> Result<T, Problem> {
	Err(Problem::Invalid(text.into()))
}

fn body(op: &str, raw: &Value) -> Result<Op, Problem> {
	match op {
		"budget.set" => {
			let wire: BudgetSetWire = strict(raw)?;
			let expect = wire.expect.unwrap_or(BudgetSetExpectWire {
				budgeted: None,
				available: None,
			});
			Ok(Op::BudgetSet {
				month: month(&wire.month)?,
				category: category_ref(wire.category, "category")?,
				amount: amount(&wire.amount, "amount")?,
				expect: BudgetSetExpect {
					budgeted: optional_amount(expect.budgeted.as_ref(), "expect.budgeted")?,
					available: optional_amount(expect.available.as_ref(), "expect.available")?,
				},
			})
		}
		"budget.move" => {
			let wire: BudgetMoveWire = strict(raw)?;
			let from = endpoint(wire.from, "from")?;
			let to = endpoint(wire.to, "to")?;
			if from == Endpoint::ToBudget && to == Endpoint::ToBudget {
				return invalid("from and to can't both be To Budget.");
			}
			let amount = amount(&wire.amount, "amount")?;
			if amount.cents <= 0 {
				return invalid("A move's amount should be more than 0.");
			}
			let expect = wire.expect.unwrap_or(BudgetMoveExpectWire {
				from_available: None,
				to_available: None,
				to_budget: None,
			});
			Ok(Op::BudgetMove {
				month: month(&wire.month)?,
				from,
				to,
				amount,
				expect: BudgetMoveExpect {
					from_available: optional_amount(
						expect.from_available.as_ref(),
						"expect.fromAvailable",
					)?,
					to_available: optional_amount(
						expect.to_available.as_ref(),
						"expect.toAvailable",
					)?,
					to_budget: optional_amount(expect.to_budget.as_ref(), "expect.toBudget")?,
				},
			})
		}
		"goal.create" => {
			let wire: GoalCreateWire = strict(raw)?;
			let name = clean(&wire.name, NAME_CHARS);
			if name.is_empty() {
				return invalid("A new goal needs a name.");
			}
			let target = amount(&wire.target, "target")?;
			if target.cents <= 0 {
				return invalid("A goal's target should be more than 0.");
			}
			Ok(Op::GoalCreate {
				name,
				target,
				target_date: wire.target_date.as_deref().map(date).transpose()?,
			})
		}
		"goal.update" => {
			let wire: GoalUpdateWire = strict(raw)?;
			let target = optional_amount(wire.target.as_ref(), "target")?;
			if target.as_ref().is_some_and(|target| target.cents <= 0) {
				return invalid("A goal's target should be more than 0.");
			}
			let target_date = match wire.target_date {
				None => DateChange::Keep,
				Some(None) => DateChange::Clear,
				Some(Some(text)) => DateChange::Set(date(&text)?),
			};
			if target.is_none() && target_date == DateChange::Keep {
				return Err(Problem::Worded {
					card: "A goal change needs a new target, a new date, or both.",
					ai: "A goal update needs a new target, a new targetDate, or both.",
				});
			}
			let expect = wire.expect.unwrap_or(GoalUpdateExpectWire {
				target: None,
				target_date: None,
			});
			Ok(Op::GoalUpdate {
				goal: reference(wire.goal.goal_id, wire.goal.name, "goal")?,
				target,
				target_date,
				expect: GoalUpdateExpect {
					target: optional_amount(expect.target.as_ref(), "expect.target")?,
					target_date: match expect.target_date {
						None => None,
						Some(None) => Some(None),
						Some(Some(text)) => Some(Some(date(&text)?)),
					},
				},
			})
		}
		"rule.create" => rule(strict(raw)?),
		"transaction.categorize" => {
			let wire: CategorizeWire = strict(raw)?;
			let expect = wire.expect.unwrap_or(CategorizeExpectWire {
				category_id: None,
				amount: None,
			});
			if wire.transaction.transaction_id.trim().is_empty() {
				return invalid("transaction.transactionId is empty.");
			}
			Ok(Op::TransactionCategorize {
				transaction: wire.transaction.transaction_id,
				category: category_ref(wire.category, "category")?,
				expect: CategorizeExpect {
					category_id: expect.category_id,
					amount: optional_amount(expect.amount.as_ref(), "expect.amount")?,
				},
			})
		}
		_ => Err(Problem::Unsupported),
	}
}

fn month(text: &str) -> Result<veritas_domain::YearMonth, Problem> {
	year_month(text).ok_or_else(|| Problem::Invalid(format!("month {text:?} should be YYYY-MM.")))
}

fn date(text: &str) -> Result<veritas_domain::CivilDate, Problem> {
	civil_date(text)
		.ok_or_else(|| Problem::Invalid(format!("{text:?} should be a date like 2027-06-30.")))
}

fn amount(wire: &AmountWire, field: &str) -> Result<Amount, Problem> {
	amount::parse(&wire.0).map_err(|reason| Problem::Invalid(format!("{field}: {reason}")))
}

fn optional_amount(wire: Option<&AmountWire>, field: &str) -> Result<Option<Amount>, Problem> {
	wire.map(|wire| amount(wire, field)).transpose()
}

fn reference(id: Option<String>, name: Option<String>, field: &str) -> Result<Ref, Problem> {
	let id = id
		.map(|id| id.trim().to_owned())
		.filter(|id| !id.is_empty());
	let name = name
		.map(|name| clean(&name, NAME_CHARS))
		.filter(|name| !name.is_empty());
	if id.is_none() && name.is_none() {
		return invalid(format!("{field} needs an id or a name."));
	}
	if id.as_ref().is_some_and(|id| id.len() > 64) {
		return invalid(format!("{field}'s id is too long."));
	}
	Ok(Ref { id, name })
}

fn category_ref(wire: CategoryRefWire, field: &str) -> Result<Ref, Problem> {
	reference(wire.category_id, wire.name, field)
}

fn endpoint(wire: EndpointWire, field: &str) -> Result<Endpoint, Problem> {
	let names_category = wire.category_id.is_some() || wire.name.is_some();
	match (wire.to_budget, names_category) {
		(Some(true), false) => Ok(Endpoint::ToBudget),
		(Some(true), true) => invalid(format!(
			"{field} names a category and To Budget. Give one or the other."
		)),
		(Some(false), _) => invalid(format!(
			"{field}.toBudget can only be true. Leave it out to name a category."
		)),
		(None, _) => Ok(Endpoint::Category(reference(
			wire.category_id,
			wire.name,
			field,
		)?)),
	}
}

fn rule(wire: RuleCreateWire) -> Result<Op, Problem> {
	let all = match wire.matching.as_deref() {
		None | Some("all") => true,
		Some("any") => false,
		Some(other) => return invalid(format!("match {other:?} should be \"all\" or \"any\".")),
	};
	if wire.conditions.is_empty() || wire.actions.is_empty() {
		return invalid("A rule needs at least one condition and one action.");
	}
	if wire.conditions.len() > RULE_PARTS || wire.actions.len() > RULE_PARTS {
		return invalid(format!(
			"A rule takes at most {RULE_PARTS} conditions and {RULE_PARTS} actions."
		));
	}
	let conditions = wire
		.conditions
		.iter()
		.enumerate()
		.map(|(at, condition)| rule_condition(at, condition))
		.collect::<Result<Vec<_>, _>>()?;
	let actions = wire
		.actions
		.iter()
		.enumerate()
		.map(|(at, action)| rule_action(at, action))
		.collect::<Result<Vec<_>, _>>()?;
	Ok(Op::RuleCreate {
		all,
		conditions,
		actions,
	})
}

fn value_as<T: DeserializeOwned>(value: &Value, path: &str) -> Result<T, Problem> {
	serde_json::from_value(value.clone())
		.map_err(|error| Problem::Invalid(format!("{path}: {}", sentence(&error.to_string()))))
}

fn payee_value(value: &Value, path: &str) -> Result<Ref, Problem> {
	let wire: PayeeRefWire = value_as(value, path)?;
	reference(wire.payee_id, wire.name, path)
}

fn account_value(value: &Value, path: &str) -> Result<Ref, Problem> {
	let wire: AccountRefWire = value_as(value, path)?;
	reference(wire.account_id, wire.name, path)
}

fn text_value(value: &Value, path: &str, cap: usize) -> Result<String, Problem> {
	let text: String = value_as(value, path)?;
	let text = clean(&text, cap);
	if text.is_empty() {
		return invalid(format!("{path} is empty."));
	}
	Ok(text)
}

fn list(value: &Value, path: &str) -> Result<Vec<Value>, Problem> {
	let items: Vec<Value> = value_as(value, path)?;
	if items.is_empty() || items.len() > 50 {
		return invalid(format!("{path} should list 1 to 50 values."));
	}
	Ok(items)
}

fn amount_value(value: &Value, path: &str) -> Result<Amount, Problem> {
	let wire: AmountWire = value_as(value, path)?;
	amount(&wire, path)
}

fn rule_condition(at: usize, wire: &RuleConditionWire) -> Result<RuleCondition, Problem> {
	let path = format!("conditions[{at}].value");
	let field = match wire.field.as_str() {
		"payee" => RuleField::Payee,
		"importedPayee" => RuleField::ImportedPayee,
		"notes" => RuleField::Notes,
		"amount" => RuleField::Amount,
		"account" => RuleField::Account,
		other => {
			return invalid(format!(
				"conditions[{at}]: a suggested rule can't test {other:?}. Use payee, importedPayee, notes, amount or account."
			));
		}
	};
	let op = match wire.op.as_str() {
		"is" => RuleOp::Is,
		"isNot" => RuleOp::IsNot,
		"contains" => RuleOp::Contains,
		"doesNotContain" => RuleOp::DoesNotContain,
		"oneOf" => RuleOp::OneOf,
		"gt" => RuleOp::Gt,
		"gte" => RuleOp::Gte,
		"lt" => RuleOp::Lt,
		"lte" => RuleOp::Lte,
		"isBetween" => RuleOp::IsBetween,
		other => {
			return invalid(format!(
				"conditions[{at}]: op {other:?} isn't one Veritas knows."
			));
		}
	};
	let value = match (field, op) {
		(RuleField::Payee, RuleOp::Is | RuleOp::IsNot) => {
			RuleValue::Ref(payee_value(&wire.value, &path)?)
		}
		(RuleField::Payee, RuleOp::OneOf) => RuleValue::Refs(
			list(&wire.value, &path)?
				.iter()
				.map(|item| payee_value(item, &path))
				.collect::<Result<_, _>>()?,
		),
		(RuleField::Account, RuleOp::Is | RuleOp::IsNot) => {
			RuleValue::Ref(account_value(&wire.value, &path)?)
		}
		(RuleField::ImportedPayee, RuleOp::Is | RuleOp::Contains | RuleOp::DoesNotContain) => {
			RuleValue::Text(text_value(&wire.value, &path, PAYEE_CHARS)?)
		}
		(RuleField::ImportedPayee, RuleOp::OneOf) => RuleValue::Texts(
			list(&wire.value, &path)?
				.iter()
				.map(|item| text_value(item, &path, PAYEE_CHARS))
				.collect::<Result<_, _>>()?,
		),
		(RuleField::Notes, RuleOp::Is | RuleOp::Contains | RuleOp::DoesNotContain) => {
			RuleValue::Text(text_value(&wire.value, &path, NOTE_CHARS)?)
		}
		(RuleField::Amount, RuleOp::Is | RuleOp::Gt | RuleOp::Gte | RuleOp::Lt | RuleOp::Lte) => {
			RuleValue::Amount(amount_value(&wire.value, &path)?)
		}
		(RuleField::Amount, RuleOp::IsBetween) => {
			let bounds: Vec<AmountWire> = value_as(&wire.value, &path)?;
			let [low, high] = bounds.as_slice() else {
				return invalid(format!("{path} should be two amounts, low then high."));
			};
			let (low, high) = (amount(low, &path)?, amount(high, &path)?);
			if low.cents > high.cents {
				return invalid(format!("{path} should be two amounts, low then high."));
			}
			RuleValue::Between(low, high)
		}
		_ => {
			return invalid(format!(
				"conditions[{at}]: {} can't be used with {}.",
				wire.op, wire.field
			));
		}
	};
	Ok(RuleCondition { field, op, value })
}

fn rule_action(at: usize, wire: &RuleActionWire) -> Result<RuleAction, Problem> {
	let path = format!("actions[{at}].value");
	let (field, value) = match wire.field.as_str() {
		"category" => {
			let wire: CategoryRefWire = value_as(&wire.value, &path)?;
			(
				RuleActionField::Category,
				RuleValue::Ref(category_ref(wire, &path)?),
			)
		}
		"payee" => (
			RuleActionField::Payee,
			RuleValue::Ref(payee_value(&wire.value, &path)?),
		),
		"notes" => (
			RuleActionField::Notes,
			RuleValue::Text(text_value(&wire.value, &path, NOTE_CHARS)?),
		),
		other => {
			return invalid(format!(
				"actions[{at}]: a suggested rule can only set category, payee or notes, not {other:?}."
			));
		}
	};
	Ok(RuleAction { field, value })
}
