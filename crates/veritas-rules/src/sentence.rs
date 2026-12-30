//! A rule as the sentence editor shows it (R-RULE-2), read from the stored
//! JSON, and drafts written back the way Actual serializes a rule
//! (`Condition.serialize`, condition.ts:453-460; `Action.serialize`,
//! action.ts:403-410). An item the draft leaves unchanged keeps its stored
//! text byte for byte.

use serde_json::Value as Json;
use veritas_domain::{
	BudgetData, CategoryId, ConditionsOp, CoreError, PayeeId, Rule, RuleId, RuleStage, ScheduleId,
};

use crate::condition::{AmountSign, Field, FieldKind, Op};
use crate::js;
use crate::jsontext::{array_items, object_members, string, write_array, write_object};
use crate::rule::{ParsedRule, RuleSupport, rank};

#[derive(Clone, Debug, PartialEq)]
pub enum Value {
	Id(Option<String>),
	Ids(Vec<String>),
	Text(String),
	Texts(Vec<String>),
	/// Minor units.
	Amount(i64),
	/// `isbetween`'s `num1` and `num2`, in the order stored.
	AmountRange(i64, i64),
	/// `YYYY-MM-DD`.
	Date(String),
	/// A date `isbetween`'s `num1` and `num2`, each `YYYY-MM-DD`, in the order stored.
	DateRange(String, String),
	/// `YYYY-MM`.
	Month(String),
	Year(i32),
	Bool(bool),
	/// A split line's share of what the fixed amounts leave.
	Percent(f64),
	/// `onBudget`, `offBudget`, `delete-transaction` and a remainder split.
	Nothing,
	/// A `set` action's Handlebars text (`options.template`). Actual runs it;
	/// Veritas keeps and edits it but doesn't run it.
	Template(String),
	/// A `set` action's or a split amount's HyperFormula text
	/// (`options.formula`). Actual runs it; Veritas keeps and edits it.
	Formula(String),
	/// Stored JSON the editor can't show, such as a repeating date or a template.
	Raw(String),
}

#[derive(Clone, Debug, PartialEq)]
pub struct SentenceCondition {
	pub field: Field,
	pub op: Op,
	/// Inflow and outflow are `amount` with `options` (`shared/rules.ts:120-128`).
	pub sign: AmountSign,
	pub value: Value,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ActionOp {
	Set,
	PrependNotes,
	AppendNotes,
	LinkSchedule,
	DeleteTransaction,
	SetSplitAmount,
}

#[derive(Clone, Debug, PartialEq)]
pub struct SentenceAction {
	pub op: ActionOp,
	/// Only `set` has one; `None` for `set saved` too.
	pub field: Option<Field>,
	pub value: Value,
	/// `options.splitIndex`; 0 is the transaction itself.
	pub split: u32,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Access {
	Editable,
	/// A bill's rule: it is edited through the bill.
	Bill(ScheduleId),
	/// Kept exactly as stored; edit it in Actual (R-RULE-3).
	EditInActual(Vec<String>),
}

#[derive(Clone, Debug, PartialEq)]
pub struct Sentence {
	pub id: RuleId,
	pub stage: RuleStage,
	pub conditions_op: ConditionsOp,
	pub conditions: Vec<SentenceCondition>,
	pub actions: Vec<SentenceAction>,
	pub access: Access,
	/// Veritas evaluates and applies every condition and action.
	pub runs_in_veritas: bool,
}

/// What the editor saves.
#[derive(Clone, Debug, PartialEq)]
pub struct Draft {
	pub stage: RuleStage,
	pub conditions_op: ConditionsOp,
	pub conditions: Vec<SentenceCondition>,
	pub actions: Vec<SentenceAction>,
}

const ITEM_KEYS: [&str; 5] = ["op", "field", "value", "type", "options"];
/// Options the editor writes itself; any other option an item holds is kept.
const KNOWN_OPTIONS: [&str; 6] = [
	"inflow",
	"outflow",
	"splitIndex",
	"method",
	"template",
	"formula",
];
/// What a bill's rule holds besides the bill's own payee, account, amount
/// and date conditions, its link and its plain category.
#[derive(Clone, Debug, PartialEq)]
pub struct BillExtras {
	pub conditions: Vec<SentenceCondition>,
	pub actions: Vec<SentenceAction>,
	/// The sentence editor shows every one of them.
	pub editable: bool,
}

/// Fred's wording, 2026-12-17, for a rule or bill that keeps parts Veritas can't edit.
pub const CANT_EDIT: &str =
	"Some of its settings can only be changed in Actual, and the export keeps them.";
const SPLIT_SHAPE: &str = "split lines the sentence editor can't build";
const UNSHOWN: &str = "a value the sentence editor can't show";

fn invalid<T>(message: impl Into<String>) -> Result<T, CoreError> {
	Err(CoreError::Invalid(message.into()))
}

/// The id a merged payee or category now reads as, as `migrateIds` maps it
/// when Actual loads rules.
fn mapped(budget: &BudgetData, id: &str) -> String {
	budget
		.category_mapping
		.get(&CategoryId::new(id))
		.map(CategoryId::as_str)
		.or_else(|| {
			budget
				.payee_mapping
				.get(&PayeeId::new(id))
				.map(PayeeId::as_str)
		})
		.filter(|target| !target.is_empty())
		.unwrap_or(id)
		.to_owned()
}

fn text_of(value: Option<&Json>) -> Option<String> {
	value.and_then(Json::as_str).map(str::to_owned)
}

fn raw(value: Option<&Json>) -> Value {
	Value::Raw(value.map_or_else(|| "null".to_owned(), Json::to_string))
}

fn condition_value(
	budget: &BudgetData,
	field: Field,
	op: Op,
	value: Option<&Json>,
) -> Option<Value> {
	let ids = |budget: &BudgetData| -> Option<Vec<String>> {
		value?
			.as_array()?
			.iter()
			.map(|entry| entry.as_str().map(|id| mapped(budget, id)))
			.collect()
	};
	let texts = || -> Option<Vec<String>> {
		value?
			.as_array()?
			.iter()
			.map(|entry| entry.as_str().map(str::to_owned))
			.collect()
	};
	Some(match (field.kind(), op) {
		(_, Op::OnBudget | Op::OffBudget) => Value::Nothing,
		(_, Op::And) => return None,
		(FieldKind::Id, Op::Is | Op::IsNot) => match value? {
			Json::Null => Value::Id(None),
			Json::String(id) => Value::Id(Some(mapped(budget, id))),
			_ => return None,
		},
		(FieldKind::Id, Op::OneOf | Op::NotOneOf) => Value::Ids(ids(budget)?),
		(FieldKind::Text, Op::OneOf | Op::NotOneOf) => Value::Texts(texts()?),
		(FieldKind::Id | FieldKind::Text, _) => Value::Text(text_of(value)?),
		(FieldKind::Number, Op::IsBetween) => {
			let range = value?;
			Value::AmountRange(
				js::integer(range.get("num1")?)?,
				js::integer(range.get("num2")?)?,
			)
		}
		(FieldKind::Number, _) => Value::Amount(js::integer(value?)?),
		(FieldKind::Date, Op::IsBetween) => {
			let range = value?;
			let day = |key: &str| {
				let text = range.get(key)?.as_str()?;
				js::strict_date(text).map(|_| text.to_owned())
			};
			Value::DateRange(day("num1")?, day("num2")?)
		}
		(FieldKind::Date, _) => date_value(value?.as_str()?)?,
		(FieldKind::Boolean, _) => Value::Bool(value?.as_bool()?),
	})
}

fn date_value(text: &str) -> Option<Value> {
	let digits =
		|part: &str, len: usize| part.len() == len && part.bytes().all(|b| b.is_ascii_digit());
	let parts: Vec<&str> = text.split('-').collect();
	match parts.as_slice() {
		[year, month, day] if digits(year, 4) && digits(month, 2) && digits(day, 2) => {
			js::strict_date(text).map(|_| Value::Date(text.to_owned()))
		}
		[year, month] if digits(year, 4) && digits(month, 2) => {
			veritas_domain::YearMonth::parse(text)
				.ok()
				.map(|_| Value::Month(text.to_owned()))
		}
		[year] if digits(year, 4) => year.parse().ok().map(Value::Year),
		_ => None,
	}
}

/// One stored condition, and why the editor can't take it as it is.
fn read_condition(
	budget: &BudgetData,
	item: &Json,
) -> Option<(SentenceCondition, Option<&'static str>)> {
	let field = Field::from_stored(item.get("field")?.as_str()?)?;
	let op = Op::from_stored(item.get("op")?.as_str()?)?;
	let sign = match item.get("options") {
		Some(Json::Object(options)) if js::truthy(options.get("outflow")) => AmountSign::Outflow,
		Some(Json::Object(options)) if js::truthy(options.get("inflow")) => AmountSign::Inflow,
		_ => AmountSign::Any,
	};
	let value = condition_value(budget, field, op, item.get("value"));
	let problem = value.is_none().then_some(UNSHOWN);
	let condition = SentenceCondition {
		field,
		op,
		sign: if field == Field::Amount {
			sign
		} else {
			AmountSign::Any
		},
		value: value.unwrap_or_else(|| raw(item.get("value"))),
	};
	Some((condition, problem))
}

/// A report or dashboard filter, which Actual stores as a rule condition
/// (`FiltersMenu.tsx` `onValidateAndApply`). `None` when Actual defines no
/// such field or op. A month or year date is told by its value's length, as
/// `subfieldFromFilter` tells it.
pub fn filter_condition(budget: &BudgetData, item: &Json) -> Option<SentenceCondition> {
	read_condition(budget, item).map(|(condition, _)| condition)
}

/// A condition or action value as Actual stores it, in JSON.
pub fn stored_value(value: &Value) -> String {
	value_json(value)
}

fn read_action(budget: &BudgetData, item: &Json) -> Option<(SentenceAction, Option<&'static str>)> {
	let option = |key: &str| item.get("options").and_then(|options| options.get(key));
	let split = match option("splitIndex") {
		index if !js::truthy(index) => 0,
		Some(index) => js::integer(index).and_then(|n| u32::try_from(n).ok())?,
		None => 0,
	};
	let value = item.get("value");
	let id = |value: Option<&Json>| match value {
		Some(Json::Null) => Some(Value::Id(None)),
		Some(Json::String(id)) => Some(Value::Id(Some(mapped(budget, id)))),
		_ => None,
	};
	let (op, field, value) = match item.get("op")?.as_str()? {
		"set" => {
			let field = Field::from_stored(item.get("field")?.as_str()?);
			let value = if js::truthy(option("formula")) {
				text_of(option("formula")).map(Value::Formula)
			} else if js::truthy(option("template")) {
				text_of(option("template")).map(Value::Template)
			} else {
				match field {
					Some(Field::Payee | Field::Category | Field::Account) => id(value),
					Some(Field::Notes | Field::ImportedPayee | Field::PayeeName) => {
						text_of(value).map(Value::Text)
					}
					Some(Field::Amount) => value.and_then(js::integer).map(Value::Amount),
					Some(Field::Date) => value
						.and_then(Json::as_str)
						.and_then(js::strict_date)
						.map(|date| Value::Date(date.to_string())),
					Some(Field::Cleared | Field::Reconciled) => {
						value.and_then(Json::as_bool).map(Value::Bool)
					}
					_ => None,
				}
			};
			(ActionOp::Set, field, value)
		}
		"prepend-notes" => (
			ActionOp::PrependNotes,
			None,
			text_of(value).map(Value::Text),
		),
		"append-notes" => (ActionOp::AppendNotes, None, text_of(value).map(Value::Text)),
		"link-schedule" => (
			ActionOp::LinkSchedule,
			None,
			text_of(value).map(|id| Value::Id(Some(id))),
		),
		"delete-transaction" => (ActionOp::DeleteTransaction, None, Some(Value::Nothing)),
		"set-split-amount" => {
			let value = match option("method").and_then(Json::as_str) {
				Some("fixed-amount") => value.and_then(js::integer).map(Value::Amount),
				Some("fixed-percent") => value.and_then(Json::as_f64).map(Value::Percent),
				Some("remainder") => Some(Value::Nothing),
				Some("formula") => text_of(option("formula")).map(Value::Formula),
				_ => None,
			};
			(ActionOp::SetSplitAmount, None, value)
		}
		_ => return None,
	};
	let problem = if op == ActionOp::SetSplitAmount && split == 0 {
		Some(SPLIT_SHAPE)
	} else if value.is_none() || (field.is_none() && op == ActionOp::Set) {
		Some(UNSHOWN)
	} else {
		None
	};
	let action = SentenceAction {
		op,
		field,
		value: value.unwrap_or_else(|| Value::Raw(item.to_string())),
		split,
	};
	Some((action, problem))
}

type Read<T> = Vec<(String, T, Option<&'static str>)>;

/// Each stored item's text, model and editor problem. `None` when the text
/// isn't an array or holds an item Actual itself would refuse.
fn read_items<T>(
	text: &str,
	read: impl Fn(&Json) -> Option<(T, Option<&'static str>)>,
) -> Option<Read<T>> {
	array_items(text)?
		.into_iter()
		.map(|item| {
			let value: Json = serde_json::from_str(item).ok()?;
			let (model, problem) = read(&value)?;
			Some((item.to_owned(), model, problem))
		})
		.collect()
}

/// The bill a rule belongs to: the schedule it links, or a schedule that
/// names it.
fn owner(budget: &BudgetData, rule: &Rule, actions: &[SentenceAction]) -> Option<ScheduleId> {
	actions
		.iter()
		.find(|action| action.op == ActionOp::LinkSchedule)
		.and_then(|action| match &action.value {
			Value::Id(Some(id)) => Some(ScheduleId::new(id.as_str())),
			_ => None,
		})
		.or_else(|| {
			budget
				.schedules
				.values()
				.find(|schedule| !schedule.tombstone && schedule.rule == rule.id)
				.map(|schedule| schedule.id.clone())
		})
}

/// One live rule as the editor sees it. `None` for a rule Actual drops when
/// it loads rules, which its rules page never shows.
pub fn sentence(budget: &BudgetData, rule: &Rule) -> Option<Sentence> {
	let support = ParsedRule::parse(rule).support();
	if matches!(support, RuleSupport::IgnoredByActual(_)) {
		return None;
	}
	let conditions = read_items(&rule.conditions_json, |item| read_condition(budget, item))?;
	let actions = read_items(&rule.actions_json, |item| read_action(budget, item))?;
	let mut problems: Vec<String> = Vec::new();
	for problem in conditions
		.iter()
		.map(|(_, _, problem)| problem)
		.chain(actions.iter().map(|(_, _, problem)| problem))
		.flatten()
	{
		if !problems.iter().any(|known| known == problem) {
			problems.push((*problem).to_owned());
		}
	}
	let actions: Vec<SentenceAction> = actions.into_iter().map(|(_, model, _)| model).collect();
	if split_shape(&actions).is_err() && !problems.iter().any(|known| known == SPLIT_SHAPE) {
		problems.push(SPLIT_SHAPE.to_owned());
	}
	let access = match owner(budget, rule, &actions) {
		Some(schedule) => Access::Bill(schedule),
		None if !problems.is_empty() => Access::EditInActual(problems),
		None => Access::Editable,
	};
	Some(Sentence {
		id: rule.id.clone(),
		stage: rule.stage,
		conditions_op: rule.conditions_op,
		conditions: conditions.into_iter().map(|(_, model, _)| model).collect(),
		actions,
		access,
		runs_in_veritas: support == RuleSupport::Full,
	})
}

/// The rules page's list (`ManageRules.tsx:145-160`): `rules-get`, which is
/// `rankRules` over the loaded rules (`rules/app.ts:186-188`), without the
/// rules of completed bills.
pub fn sentences(budget: &BudgetData) -> Vec<Sentence> {
	let completed = |id: &RuleId| {
		budget
			.schedules
			.values()
			.any(|schedule| !schedule.tombstone && schedule.completed && &schedule.rule == id)
	};
	let parsed: Vec<ParsedRule> = budget
		.rules
		.values()
		.filter(|rule| !rule.tombstone && !completed(&rule.id))
		.map(ParsedRule::parse)
		.collect();
	rank(&parsed)
		.into_iter()
		.filter_map(|parsed| budget.rules.get(&parsed.id))
		.filter_map(|rule| sentence(budget, rule))
		.collect()
}

fn field_label(field: Field) -> &'static str {
	match field {
		Field::ImportedPayee => "imported payee",
		Field::Payee => "payee",
		Field::PayeeName => "payee name",
		Field::Account => "account",
		Field::Category => "envelope",
		Field::CategoryGroup => "envelope group",
		Field::Notes => "notes",
		Field::Amount => "amount",
		Field::Date => "date",
		Field::Cleared => "cleared",
		Field::Reconciled => "reconciled",
		Field::Transfer => "transfer",
		Field::Parent => "parent",
	}
}

fn live(budget: &BudgetData, field: Field, id: &str) -> Result<(), CoreError> {
	let found = match field {
		Field::Payee => budget
			.payees
			.get(&PayeeId::new(id))
			.is_some_and(|payee| !payee.tombstone),
		Field::Category => budget
			.categories
			.get(&CategoryId::new(id))
			.is_some_and(|category| !category.tombstone),
		Field::CategoryGroup => budget
			.category_groups
			.get(&veritas_domain::CategoryGroupId::new(id))
			.is_some_and(|group| !group.tombstone),
		Field::Account => budget
			.accounts
			.get(&veritas_domain::AccountId::new(id))
			.is_some_and(|account| !account.tombstone),
		_ => true,
	};
	if found {
		Ok(())
	} else {
		Err(CoreError::NotFound {
			entity: match field {
				Field::Payee => "payee",
				Field::Category => "category",
				Field::CategoryGroup => "category group",
				_ => "account",
			},
			id: id.to_owned(),
		})
	}
}

fn check_condition(budget: &BudgetData, condition: &SentenceCondition) -> Result<(), CoreError> {
	let SentenceCondition {
		field,
		op,
		sign,
		value,
	} = condition;
	let label = field_label(*field);
	if *op == Op::And || !op.valid_for(*field) {
		return invalid(format!("“{}” doesn't work with {label}.", op.stored()));
	}
	if *sign != AmountSign::Any && (*field != Field::Amount || *op == Op::IsBetween) {
		return invalid("Inflow and outflow need an amount compared to a single number.");
	}
	let texts: &[String] = match value {
		Value::Text(text) => std::slice::from_ref(text),
		Value::Texts(texts) => texts,
		_ => &[],
	};
	// Actual's rule search builds SQL from condition text and breaks on a NUL
	// ("Apply to existing" and the oracle's rule-matches), so no control
	// character goes in.
	if texts.iter().any(|text| text.chars().any(char::is_control)) {
		return invalid(
			"Text in a condition can't hold a line break, a tab or another control character.",
		);
	}
	let needs_text = matches!(
		op,
		Op::Contains | Op::DoesNotContain | Op::Matches | Op::HasTags | Op::HasAnyTag
	);
	let fits = match (field.kind(), op, value) {
		(_, Op::OnBudget | Op::OffBudget, Value::Nothing) => true,
		(FieldKind::Id, Op::Is | Op::IsNot, Value::Id(id)) => {
			if let Some(id) = id {
				live(budget, *field, id)?;
			}
			true
		}
		(FieldKind::Id, Op::OneOf | Op::NotOneOf, Value::Ids(ids)) => {
			if ids.is_empty() {
				return invalid(format!("Choose at least one {label}."));
			}
			for id in ids {
				live(budget, *field, id)?;
			}
			true
		}
		(FieldKind::Text, Op::OneOf | Op::NotOneOf, Value::Texts(texts)) => {
			if texts.is_empty() || texts.iter().any(String::is_empty) {
				return invalid(format!("Enter at least one {label}, and leave none blank."));
			}
			true
		}
		(FieldKind::Id | FieldKind::Text, _, Value::Text(text)) if needs_text => {
			if text.is_empty() {
				return invalid(format!("Enter the text to look for in {label}."));
			}
			true
		}
		(FieldKind::Text, Op::Is | Op::IsNot, Value::Text(_)) => true,
		(FieldKind::Number, Op::IsBetween, Value::AmountRange(..)) => true,
		(FieldKind::Number, op, Value::Amount(_)) => *op != Op::IsBetween,
		(FieldKind::Date, Op::Is, Value::Date(text) | Value::Month(text)) => {
			in_actuals_range(text)?;
			date_value(text).is_some()
		}
		(FieldKind::Date, Op::Is, Value::Year(year)) => {
			in_actuals_range(&year.to_string())?;
			true
		}
		(FieldKind::Date, Op::IsBetween, Value::DateRange(num1, num2)) => {
			in_actuals_range(num1)?;
			in_actuals_range(num2)?;
			js::strict_date(num1).is_some() && js::strict_date(num2).is_some()
		}
		(FieldKind::Date, op, Value::Date(text)) if *op != Op::IsBetween => {
			// condition.ts:59-73: every other operator takes an exact day only.
			in_actuals_range(text)?;
			js::strict_date(text).is_some()
		}
		(FieldKind::Boolean, Op::Is, Value::Bool(_)) => true,
		_ => false,
	};
	if fits {
		Ok(())
	} else {
		invalid(format!("That value doesn't fit “{label} {}”.", op.stored()))
	}
}

fn check_action(budget: &BudgetData, action: &SentenceAction) -> Result<(), CoreError> {
	if action.op == ActionOp::LinkSchedule {
		return invalid("Only a bill can link its own rule, so edit the bill instead.");
	}
	if action.split > 0 {
		return check_split_action(budget, action);
	}
	let fits = match (action.op, action.field, &action.value) {
		(ActionOp::Set, Some(field @ (Field::Payee | Field::Category)), Value::Id(id)) => {
			if let Some(id) = id {
				live(budget, field, id)?;
			}
			true
		}
		(ActionOp::Set, Some(Field::Account), Value::Id(Some(id))) => {
			live(budget, Field::Account, id)?;
			true
		}
		(
			ActionOp::Set,
			Some(Field::Notes | Field::ImportedPayee | Field::PayeeName),
			Value::Text(_),
		)
		| (ActionOp::Set, Some(Field::Amount), Value::Amount(_))
		| (ActionOp::Set, Some(Field::Cleared | Field::Reconciled), Value::Bool(_)) => true,
		(ActionOp::Set, Some(Field::Date), Value::Date(text)) => {
			in_actuals_range(text)?;
			js::strict_date(text).is_some()
		}
		(
			ActionOp::PrependNotes | ActionOp::AppendNotes,
			None | Some(Field::Notes),
			Value::Text(text),
		) => {
			if text.is_empty() {
				return invalid("Enter the text to add to the notes.");
			}
			true
		}
		(ActionOp::DeleteTransaction, None, Value::Nothing) => true,
		(ActionOp::Set, Some(field), Value::Template(text)) => {
			computed_on(field)?;
			check_template(text)?;
			true
		}
		(ActionOp::Set, Some(field), Value::Formula(text)) => {
			computed_on(field)?;
			check_formula(text)?;
			true
		}
		_ => false,
	};
	if fits {
		Ok(())
	} else {
		invalid(match action.field {
			Some(field) => format!("That value can't be set on {}.", field_label(field)),
			None => "That action needs a different value.".to_owned(),
		})
	}
}

/// A split line's actions, as Actual's editor offers them (`RuleEditor.tsx:442-458`):
/// its amount, and setting its payee, category or notes.
fn check_split_action(budget: &BudgetData, action: &SentenceAction) -> Result<(), CoreError> {
	match (action.op, action.field, &action.value) {
		(ActionOp::SetSplitAmount, None, Value::Amount(_) | Value::Nothing) => Ok(()),
		(ActionOp::SetSplitAmount, None, Value::Formula(_)) => invalid(
			"We save a split line's amount only as a fixed amount, a percentage or the remainder, so edit this formula in Actual.",
		),
		(ActionOp::SetSplitAmount, None, Value::Percent(percent)) => {
			if percent.is_finite() && *percent > 0.0 && *percent <= 100.0 {
				Ok(())
			} else {
				invalid("Enter a split percentage above 0 and up to 100.")
			}
		}
		(ActionOp::SetSplitAmount, ..) => {
			invalid("A split line's amount is a fixed amount, a percentage or the remainder.")
		}
		(ActionOp::Set, Some(field @ (Field::Payee | Field::Category)), Value::Id(id)) => {
			if let Some(id) = id {
				live(budget, field, id)?;
			}
			Ok(())
		}
		(ActionOp::Set, Some(Field::Notes), Value::Text(_)) => Ok(()),
		(ActionOp::Set, Some(Field::Notes), Value::Template(text)) => check_template(text),
		(ActionOp::Set, Some(Field::Notes), Value::Formula(text)) => check_formula(text),
		_ => invalid("A split line can set only its amount, payee, envelope or notes."),
	}
}

/// Lines numbered from 1 with no gaps, each with one amount: what Actual's
/// editor builds. A line past the end makes Actual's `runRules` throw.
fn split_shape(actions: &[SentenceAction]) -> Result<(), CoreError> {
	let lines = actions.iter().map(|action| action.split).max().unwrap_or(0);
	if lines == 0 {
		return Ok(());
	}
	for line in 1..=lines {
		let amounts = actions
			.iter()
			.filter(|action| action.split == line && action.op == ActionOp::SetSplitAmount)
			.count();
		if amounts != 1 {
			return invalid(
				"Number the split lines from 1 with no gaps, and give each line one amount.",
			);
		}
	}
	let names_payee = actions
		.iter()
		.any(|action| action.op == ActionOp::Set && action.field == Some(Field::PayeeName));
	if names_payee {
		return invalid(
			"A rule that splits can't also name a new payee. Choose an existing payee.",
		);
	}
	Ok(())
}

fn id_json(id: &Option<String>) -> String {
	id.as_deref().map_or_else(|| "null".to_owned(), string)
}

fn list_json(items: &[String]) -> String {
	write_array(items.iter().map(|item| string(item)))
}

fn value_json(value: &Value) -> String {
	match value {
		Value::Id(id) => id_json(id),
		Value::Ids(items) | Value::Texts(items) => list_json(items),
		Value::Text(text) | Value::Date(text) | Value::Month(text) => string(text),
		Value::Amount(amount) => amount.to_string(),
		Value::AmountRange(num1, num2) => write_object([
			("num1", num1.to_string().as_str()),
			("num2", num2.to_string().as_str()),
		]),
		Value::DateRange(num1, num2) => write_object([
			("num1", string(num1).as_str()),
			("num2", string(num2).as_str()),
		]),
		Value::Year(year) => string(&year.to_string()),
		Value::Bool(flag) => flag.to_string(),
		// Rust's shortest round-trip form matches JS's for 0 to 100.
		Value::Percent(percent) => percent.to_string(),
		Value::Nothing | Value::Template(_) | Value::Formula(_) => "null".to_owned(),
		Value::Raw(json) => json.clone(),
	}
}

fn write_condition(condition: &SentenceCondition) -> String {
	let value = value_json(&condition.value);
	let mut members = vec![
		("op", string(condition.op.stored())),
		("field", string(condition.field.stored())),
		("value", value),
		("type", string(condition.field.type_name())),
	];
	match condition.sign {
		AmountSign::Inflow => members.push(("options", r#"{"inflow":true}"#.to_owned())),
		AmountSign::Outflow => members.push(("options", r#"{"outflow":true}"#.to_owned())),
		AmountSign::Any => {}
	}
	write_object(members.iter().map(|(key, value)| (*key, value.as_str())))
}

/// `Action.serialize`: `prepend-notes` and `append-notes` get the field
/// `notes` and type `id` from the constructor, `delete-transaction` a null
/// field and no type, and `set-split-amount` a null field and type `number`
/// (action.ts:53-87). A split line's options are what Actual's editor gives
/// them (`RuleEditor.tsx:1110-1140`): `method` then `splitIndex` for its
/// amount, `splitIndex` for its other actions.
fn write_action(action: &SentenceAction) -> String {
	let value = match (&action.value, action.field) {
		(Value::Template(_) | Value::Formula(_), Some(field)) if field.type_name() == "string" => {
			string("")
		}
		(value, _) => value_json(value),
	};
	let split = |options: &mut Vec<(&str, String)>| {
		if action.split > 0 {
			options.push(("splitIndex", action.split.to_string()));
		}
	};
	let mut options: Vec<(&str, String)> = Vec::new();
	match (action.op, &action.value) {
		(ActionOp::SetSplitAmount, value) => {
			let method = match value {
				Value::Amount(_) => "fixed-amount",
				Value::Percent(_) => "fixed-percent",
				Value::Formula(_) => "formula",
				_ => "remainder",
			};
			options.push(("method", string(method)));
			split(&mut options);
			if let Value::Formula(text) = value {
				options.push(("formula", string(text)));
			}
		}
		(_, Value::Template(text)) => {
			split(&mut options);
			options.push(("template", string(text)));
		}
		(_, Value::Formula(text)) => {
			split(&mut options);
			options.push(("formula", string(text)));
		}
		_ => split(&mut options),
	}
	let options = (!options.is_empty())
		.then(|| write_object(options.iter().map(|(key, value)| (*key, value.as_str()))));
	let (op, field, kind) = match (action.op, action.field) {
		(ActionOp::SetSplitAmount, _) => ("set-split-amount", "null".to_owned(), Some("number")),
		(ActionOp::PrependNotes, _) => ("prepend-notes", string("notes"), Some("id")),
		(ActionOp::AppendNotes, _) => ("append-notes", string("notes"), Some("id")),
		(ActionOp::DeleteTransaction, _) => ("delete-transaction", "null".to_owned(), None),
		(_, Some(field)) => ("set", string(field.stored()), Some(field.type_name())),
		(_, None) => ("set", "null".to_owned(), None),
	};
	let kind = kind.map(string);
	let mut members = vec![("op", string(op)), ("field", field), ("value", value)];
	if let Some(kind) = kind {
		members.push(("type", kind));
	}
	if let Some(options) = options {
		members.push(("options", options));
	}
	write_object(members.iter().map(|(key, value)| (*key, value.as_str())))
}

/// The draft's items as stored text: an item equal to one already stored
/// keeps that item's text, and a new or changed one is checked and written
/// fresh. A changed item that takes the place of a stored one of the same
/// kind keeps whatever else that one stored. The whole text is kept when
/// nothing changed.
fn written_items<T: PartialEq>(
	draft: &[T],
	stored: Option<(&str, Read<T>)>,
	check: impl Fn(&T) -> Result<(), CoreError>,
	write: impl Fn(&T) -> String,
	same_kind: impl Fn(&T, &T) -> bool,
) -> Result<String, CoreError> {
	let (text, stored) = stored.unwrap_or_default();
	let items = written_texts(draft, &stored, check, write, same_kind)?;
	let same = items.len() == stored.len() && items.iter().zip(&stored).all(|(a, (b, ..))| a == b);
	Ok(if same && !text.is_empty() {
		text.to_owned()
	} else {
		write_array(items)
	})
}

fn written_texts<T: PartialEq>(
	draft: &[T],
	stored: &Read<T>,
	check: impl Fn(&T) -> Result<(), CoreError>,
	write: impl Fn(&T) -> String,
	same_kind: impl Fn(&T, &T) -> bool,
) -> Result<Vec<String>, CoreError> {
	let mut used = vec![false; stored.len()];
	let kept: Vec<Option<usize>> = draft
		.iter()
		.map(|model| {
			let index = stored
				.iter()
				.enumerate()
				.find(|(index, (_, old, _))| !used[*index] && old == model)
				.map(|(index, _)| index);
			if let Some(index) = index {
				used[index] = true;
			}
			index
		})
		.collect();
	let replaced = edited_pairs(draft, stored, &kept, &used, &same_kind);
	let mut items = Vec::new();
	for (position, model) in draft.iter().enumerate() {
		if let Some(index) = kept[position] {
			items.push(stored[index].0.clone());
			continue;
		}
		check(model)?;
		let fresh = write(model);
		match replaced[position] {
			Some(index) => items.push(merged(&stored[index].0, &fresh).unwrap_or(fresh)),
			None => items.push(fresh),
		}
	}
	Ok(items)
}

/// Which stored item each edited draft item replaces, so it keeps that
/// item's members the editor doesn't write. The edited items of a kind pair
/// with the unmatched stored items of that kind, in order, only when there
/// are as many of each; after an add or a delete among them no pairing is
/// sure, and an edited item starts fresh rather than take another's members.
fn edited_pairs<T>(
	draft: &[T],
	stored: &Read<T>,
	kept: &[Option<usize>],
	used: &[bool],
	same_kind: &impl Fn(&T, &T) -> bool,
) -> Vec<Option<usize>> {
	let edited: Vec<usize> = (0..draft.len())
		.filter(|position| kept[*position].is_none())
		.collect();
	let free: Vec<usize> = (0..stored.len()).filter(|index| !used[*index]).collect();
	let mut pairs = vec![None; draft.len()];
	for &position in &edited {
		let candidates: Vec<usize> = free
			.iter()
			.copied()
			.filter(|index| same_kind(&stored[*index].1, &draft[position]))
			.collect();
		let Some(&first) = candidates.first() else {
			continue;
		};
		let peers: Vec<usize> = edited
			.iter()
			.copied()
			.filter(|other| same_kind(&stored[first].1, &draft[*other]))
			.collect();
		if peers.len() == candidates.len()
			&& let Some(rank) = peers.iter().position(|other| *other == position)
		{
			pairs[position] = Some(candidates[rank]);
		}
	}
	pairs
}

/// `fresh` followed by the members and options of `old` the editor doesn't
/// write, or `None` when `old` holds nothing else. A template or formula
/// keeps the stored `value`, which Actual's editor leaves alone while either
/// is on.
fn merged(old: &str, fresh: &str) -> Option<String> {
	let old_members = object_members(old)?;
	let mut members: Vec<(String, String)> = object_members(fresh)?
		.into_iter()
		.map(|(key, value)| (key, value.to_owned()))
		.collect();
	let kept_options: Vec<(String, &str)> = old_members
		.iter()
		.find(|(key, _)| key == "options")
		.and_then(|(_, options)| object_members(options))
		.unwrap_or_default()
		.into_iter()
		.filter(|(name, _)| !KNOWN_OPTIONS.contains(&name.as_str()))
		.collect();
	let kept: Vec<&(String, &str)> = old_members
		.iter()
		.filter(|(key, _)| !ITEM_KEYS.contains(&key.as_str()))
		.collect();
	if kept.is_empty() && kept_options.is_empty() {
		return None;
	}
	let options_at = members.iter().position(|(key, _)| key == "options");
	let mut options: Vec<(String, String)> = options_at
		.and_then(|at| object_members(&members[at].1))
		.unwrap_or_default()
		.into_iter()
		.map(|(name, value)| (name, value.to_owned()))
		.collect();
	let computed = options
		.iter()
		.any(|(name, _)| name == "template" || name == "formula");
	options.extend(
		kept_options
			.iter()
			.map(|(name, value)| (name.clone(), (*value).to_owned())),
	);
	if !options.is_empty() {
		let written = write_object(
			options
				.iter()
				.map(|(name, value)| (name.as_str(), value.as_str())),
		);
		match options_at {
			Some(at) => members[at].1 = written,
			None => members.push(("options".to_owned(), written)),
		}
	}
	if computed
		&& let Some((_, value)) = old_members.iter().find(|(key, _)| key == "value")
		&& let Some(member) = members.iter_mut().find(|(key, _)| key == "value")
	{
		member.1 = (*value).to_owned();
	}
	members.extend(
		kept.iter()
			.map(|(key, value)| (key.clone(), (*value).to_owned())),
	);
	Some(write_object(
		members
			.iter()
			.map(|(key, value)| (key.as_str(), value.as_str())),
	))
}

/// The rule a draft saves as: a new rule with `id`, or `existing` edited.
/// Bills' rules and rules the editor can't show are refused.
pub fn written(
	budget: &BudgetData,
	id: RuleId,
	draft: &Draft,
	existing: Option<&Rule>,
) -> Result<Rule, CoreError> {
	if let Some(rule) = existing {
		match sentence(budget, rule).map(|sentence| sentence.access) {
			Some(Access::Editable) => {}
			Some(Access::Bill(_)) => {
				return invalid("This rule belongs to a bill. Edit the bill instead.");
			}
			Some(Access::EditInActual(_)) => {
				return invalid(CANT_EDIT);
			}
			None => {
				return invalid(
					"Actual can't read this rule, so it never runs. Fix or delete it in Actual.",
				);
			}
		}
	}
	if draft.conditions.is_empty() {
		return invalid("Add at least one condition.");
	}
	if draft.actions.is_empty() {
		return invalid("Add at least one action.");
	}
	split_shape(&draft.actions)?;
	let stored_conditions = existing.and_then(|rule| {
		read_items(&rule.conditions_json, |item| read_condition(budget, item))
			.map(|items| (rule.conditions_json.as_str(), items))
	});
	let stored_actions = existing.and_then(|rule| {
		read_items(&rule.actions_json, |item| read_action(budget, item))
			.map(|items| (rule.actions_json.as_str(), items))
	});
	let rule = Rule {
		id,
		stage: draft.stage,
		conditions_op: draft.conditions_op,
		conditions_json: written_items(
			&draft.conditions,
			stored_conditions,
			|condition| check_condition(budget, condition),
			write_condition,
			|old, new| old.field == new.field,
		)?,
		actions_json: written_items(
			&draft.actions,
			stored_actions,
			|action| check_action(budget, action),
			write_action,
			|old, new| old.op == new.op && old.field == new.field && old.split == new.split,
		)?,
		tombstone: false,
	};
	actual_loads(&rule)?;
	Ok(rule)
}

/// Actual drops a rule it can't load, and with a bill's rule the bill's
/// payments stop linking. Every save that writes a rule passes through this,
/// the command bus included.
pub fn actual_loads(rule: &Rule) -> Result<(), CoreError> {
	match ParsedRule::parse(rule).support() {
		RuleSupport::Full | RuleSupport::ReadOnly(_) => Ok(()),
		RuleSupport::IgnoredByActual(_) => invalid("Actual wouldn't accept this rule."),
	}
}

/// Actual's database refuses a date before 1995-01-01
/// (`schema-helpers.ts:25-31`), so a `set date` before it fails
/// `addTransactions`, and an auto-post bill due before it fails Actual's
/// schedule run. Past 2099 nothing refuses the date, but every month up to it
/// becomes part of the budget's range, which takes minutes to walk. Dates in
/// conditions keep to the same range. `text` is a day, a month or a year.
pub(crate) fn in_actuals_range(text: &str) -> Result<(), CoreError> {
	if in_actuals_years(text) {
		Ok(())
	} else {
		invalid("Choose a date from Jan 1, 1995 to Dec 31, 2099.")
	}
}

pub(crate) fn in_actuals_years(text: &str) -> bool {
	text.get(..4)
		.is_some_and(|year| ("1995"..="2099").contains(&year))
}

/// The upper end of [`in_actuals_years`] alone, for a repeating bill's start:
/// a loan can have started in 1992.
pub(crate) fn by_actuals_last_year(text: &str) -> bool {
	text.get(..4).is_some_and(|year| year <= "2099")
}

/// The fields Veritas saves a new or edited template or formula on: the
/// ones that hold plain text. Actual's editor also offers amount, date,
/// cleared and reconciled (`RuleEditor.tsx:631-633`, `:664-665`), but it
/// stores what a template or formula gives there as it is, and its database
/// refuses a fraction in an amount and a date before 1995, so
/// `addTransactions` fails on every row the rule matches
/// (`schema-helpers.ts:25-50`).
fn computed_on(field: Field) -> Result<(), CoreError> {
	if matches!(
		field,
		Field::Notes | Field::ImportedPayee | Field::PayeeName
	) {
		Ok(())
	} else {
		invalid(
			"We save a template or formula only on notes, imported payee or payee name, so edit this one in Actual.",
		)
	}
}

/// The fields Actual's rule templates read (`rule-templating.md`), by what
/// a transaction holds in them. `today` is added as the rule runs.
const TEMPLATE_FIELDS: [(&str, Shape); 18] = [
	("today", Shape::Day),
	("date", Shape::Day),
	("amount", Shape::Number),
	("balance", Shape::Number),
	("account", Shape::Other),
	("payee", Shape::Other),
	("payee_name", Shape::Other),
	("imported_payee", Shape::Other),
	("notes", Shape::Other),
	("cleared", Shape::Other),
	("reconciled", Shape::Other),
	("imported_id", Shape::Other),
	("is_child", Shape::Other),
	("is_parent", Shape::Other),
	("parent_id", Shape::Other),
	("schedule", Shape::Other),
	("starting_balance_flag", Shape::Other),
	("transfer_id", Shape::Other),
];

#[derive(Clone, Copy, PartialEq)]
enum Shape {
	Day,
	Number,
	Other,
}

/// What a helper takes in one place.
#[derive(Clone, Copy)]
enum Takes {
	/// A field, a number or quoted text.
	Anything,
	/// `amount`, `balance` or a number.
	Number,
	/// `date` or `today`.
	Day,
	/// A whole number from -10000 to 10000, which keeps a date in range.
	Count,
	/// A whole number from 0 to 100, as `toFixed` takes.
	Places,
	Pattern,
	Text,
	DateFormat,
}

/// Actual's helpers (`handlebars-helpers.ts:50-121`) and what Veritas lets
/// each take. `concat` takes one or more of anything; every other helper
/// takes exactly what's listed. Handlebars' own `lookup`, `log` and block
/// helpers are refused.
fn helper_takes(helper: &str) -> Option<&'static [Takes]> {
	use Takes::{Anything, Count, DateFormat, Day, Number, Pattern, Places, Text};
	Some(match helper {
		"regex" | "replace" | "replaceAll" => &[Anything, Pattern, Text],
		"add" | "sub" | "div" | "mul" | "mod" | "min" | "max" => &[Number, Number],
		"floor" | "ceil" | "round" | "abs" => &[Number],
		"fixed" => &[Number, Places],
		"day" | "month" | "year" => &[Day],
		"format" => &[Day, DateFormat],
		"addDays" | "subDays" | "addMonths" | "subMonths" | "addWeeks" | "subWeeks"
		| "addYears" | "subYears" | "setDay" => &[Day, Count],
		"debug" | "concat" => &[Anything],
		_ => return None,
	})
}

const TEMPLATE_PROBLEM: &str = "We can check only templates made of {{field}} and Actual's helpers, such as {{concat imported_payee \" \" notes}}.";

/// `new Action` compiles the template and runs it on an empty transaction,
/// and Actual drops a rule whose template throws (`action.ts:67-77`); then
/// it runs it on every row the rule matches, with no `try` (`action.ts:159`).
/// Veritas can't run Handlebars, so it saves only templates in a small
/// grammar it can show runs both times: plain text, and mustaches holding a
/// field, or one of Actual's helpers with the arguments `helper_takes` lists,
/// separated by spaces.
fn check_template(text: &str) -> Result<(), CoreError> {
	if text.is_empty() {
		return invalid("Enter the template.");
	}
	if text.chars().any(|ch| ch.is_control() || is_line_break(ch)) {
		return invalid("A template can't hold a line break, a tab or another control character.");
	}
	let mut rest = text;
	while let Some(start) = rest.find("{{") {
		if rest[..start].ends_with('\\') {
			return invalid(TEMPLATE_PROBLEM);
		}
		let after = &rest[start + 2..];
		let Some(end) = after.find("}}") else {
			return invalid("A {{ in the template has no }} to close it.");
		};
		rest = &after[end + 2..];
		if rest.starts_with('}') {
			return invalid("The template has a } too many after }}.");
		}
		mustache_runs(&after[..end])?;
	}
	Ok(())
}

enum Arg {
	Field(Shape),
	Number(String),
	Text(String),
}

fn template_arg(token: &str) -> Option<Arg> {
	if is_number(token) {
		return Some(Arg::Number(token.to_owned()));
	}
	if is_quoted(token) {
		return Some(Arg::Text(token[1..token.len() - 1].to_owned()));
	}
	TEMPLATE_FIELDS
		.iter()
		.find(|(name, _)| *name == token)
		.map(|(_, shape)| Arg::Field(*shape))
}

fn mustache_runs(body: &str) -> Result<(), CoreError> {
	let Some(tokens) = template_tokens(body) else {
		return invalid(TEMPLATE_PROBLEM);
	};
	let Some((head, arguments)) = tokens.split_first() else {
		return invalid(TEMPLATE_PROBLEM);
	};
	if arguments.is_empty() && matches!(template_arg(head), Some(Arg::Field(_))) {
		return Ok(());
	}
	let Some(takes) = helper_takes(head) else {
		return invalid(TEMPLATE_PROBLEM);
	};
	let variadic = head == "concat";
	let count_fits = if variadic {
		!arguments.is_empty()
	} else {
		arguments.len() == takes.len()
	};
	if !count_fits {
		return invalid(match takes.len() {
			_ if variadic => format!("{head} needs at least one value."),
			1 => format!("{head} takes one value."),
			count => format!("{head} takes {count} values."),
		});
	}
	for (index, token) in arguments.iter().enumerate() {
		let Some(argument) = template_arg(token) else {
			return invalid(TEMPLATE_PROBLEM);
		};
		let place = if variadic { takes[0] } else { takes[index] };
		argument_fits(head, place, &argument)?;
	}
	Ok(())
}

fn argument_fits(helper: &str, place: Takes, argument: &Arg) -> Result<(), CoreError> {
	let whole = |text: &str, most: u32| {
		let digits = text.strip_prefix('-').unwrap_or(text);
		digits.bytes().all(|b| b.is_ascii_digit())
			&& digits.parse::<u32>().is_ok_and(|value| value <= most)
	};
	let fits = match (place, argument) {
		(Takes::Anything, _) => true,
		(Takes::Number, Arg::Field(Shape::Number) | Arg::Number(_)) => true,
		(Takes::Number, _) => {
			return invalid(format!(
				"{helper} works only on numbers, amount and balance."
			));
		}
		(Takes::Day, Arg::Field(Shape::Day)) => true,
		(Takes::Day, _) => return invalid(format!("{helper} works only on date or today.")),
		(Takes::Count, Arg::Number(text)) if whole(text, 10_000) => true,
		(Takes::Count, _) => {
			return invalid(format!(
				"{helper} needs a whole number from -10000 to 10000."
			));
		}
		(Takes::Places, Arg::Number(text)) if !text.starts_with('-') && whole(text, 100) => true,
		(Takes::Places, _) => {
			return invalid("fixed takes 0 to 100 decimal places, as a whole number.");
		}
		(Takes::Pattern, Arg::Text(pattern)) => pattern_runs(helper, pattern),
		(Takes::Pattern, _) => {
			return invalid(format!("Give the pattern in {helper} as quoted text."));
		}
		(Takes::Text, Arg::Text(_)) => true,
		(Takes::Text, _) => {
			return invalid(format!("Give the replacement in {helper} as quoted text."));
		}
		(Takes::DateFormat, Arg::Text(pattern)) => date_format_runs(pattern),
		(Takes::DateFormat, _) => return invalid("Give the date format as quoted text."),
	};
	match place {
		_ if fits => Ok(()),
		Takes::Pattern => invalid(format!("Actual can't read the pattern in {helper}.")),
		_ => invalid("Actual can't read that date format."),
	}
}

/// `regexHelper`: `/pattern/flags` becomes a `RegExp`; otherwise `regex`
/// makes a `RegExp` of the text and the replace helpers use it as text.
/// `replaceAll` throws for a `RegExp` without `g`. Veritas can't run
/// JavaScript's regex engine, so it saves only patterns in a small subset
/// every engine reads: see `PatternReader`.
fn pattern_runs(helper: &str, text: &str) -> bool {
	let slashed = text.starts_with('/').then(|| {
		text.char_indices()
			.skip(1)
			.filter(|(_, ch)| *ch == '/')
			.map(|(at, _)| at)
			.collect::<Vec<_>>()
			.into_iter()
			.rev()
			.find(|at| text[at + 1..].chars().all(|ch| "gimuy".contains(ch)))
			.map(|at| (&text[1..at], &text[at + 1..]))
	});
	if slashed.is_some() && text.chars().any(is_line_break) {
		return false;
	}
	let (pattern, flags) = match slashed.flatten() {
		Some(found) => found,
		None if helper == "regex" => (text, ""),
		None => return true,
	};
	let mut seen = String::new();
	for flag in flags.chars() {
		if seen.contains(flag) || !"gim".contains(flag) {
			return false;
		}
		seen.push(flag);
	}
	if helper == "replaceAll" && !flags.contains('g') {
		return false;
	}
	PatternReader::reads(pattern)
}

fn is_line_break(ch: char) -> bool {
	matches!(ch, '\n' | '\r' | '\u{2028}' | '\u{2029}')
}

/// The regex subset Veritas saves: literal characters, `.`, `^`, `$`,
/// classes with at least one member and ranges in order, `( )` and `(?: )`
/// groups, `|`, and one `*`, `+` or `?`, optionally lazy, right after a
/// character, class or group. Quoted template text can't hold a backslash
/// or a brace, so there are no escapes or counts. Anything else is refused,
/// even where JavaScript would read it. There are at most two `*` or `+`,
/// none on a group holding a quantifier or `|`, and at most four `?` or `|`,
/// so a match on a row of n characters tries at most about 16·n³ paths.
struct PatternReader {
	chars: Vec<char>,
	at: usize,
	unbounded: usize,
	choices: usize,
}

impl PatternReader {
	const MAX_DEPTH: usize = 16;
	const MAX_UNBOUNDED: usize = 2;
	const MAX_CHOICES: usize = 4;

	fn reads(pattern: &str) -> bool {
		let mut reader = PatternReader {
			chars: pattern.chars().collect(),
			at: 0,
			unbounded: 0,
			choices: 0,
		};
		reader.alternation(0).is_some()
			&& reader.at == reader.chars.len()
			&& reader.unbounded <= Self::MAX_UNBOUNDED
			&& reader.choices <= Self::MAX_CHOICES
	}

	fn peek(&self) -> Option<char> {
		self.chars.get(self.at).copied()
	}

	fn quantifier_next(&self) -> bool {
		self.peek().is_some_and(|next| "*+?{".contains(next))
	}

	/// Whether the alternation repeats or branches inside, or `None` when
	/// Veritas refuses it.
	fn alternation(&mut self, depth: usize) -> Option<bool> {
		let mut varies = self.sequence(depth)?;
		while self.peek() == Some('|') {
			self.at += 1;
			self.choices += 1;
			self.sequence(depth)?;
			varies = true;
		}
		Some(varies)
	}

	fn sequence(&mut self, depth: usize) -> Option<bool> {
		let mut varies = false;
		while self.peek().is_some_and(|ch| !matches!(ch, '|' | ')')) {
			varies |= self.term(depth)?;
		}
		Some(varies)
	}

	fn term(&mut self, depth: usize) -> Option<bool> {
		let ch = self.peek()?;
		self.at += 1;
		let group_varies = match ch {
			'^' | '$' => return (!self.quantifier_next()).then_some(false),
			'(' => self.group(depth)?,
			'[' => {
				self.class()?;
				false
			}
			'*' | '+' | '?' | '{' | '}' | ']' | '\\' => return None,
			ch if ch.is_control() || is_line_break(ch) => return None,
			_ => false,
		};
		let quantifier = match self.peek() {
			Some(quantifier @ ('*' | '+' | '?')) => quantifier,
			_ => return Some(group_varies),
		};
		if quantifier == '?' {
			self.choices += 1;
		} else if group_varies {
			return None;
		} else {
			self.unbounded += 1;
		}
		self.at += 1;
		if self.peek() == Some('?') {
			self.at += 1;
		}
		(!self.quantifier_next()).then_some(true)
	}

	fn group(&mut self, depth: usize) -> Option<bool> {
		if depth >= Self::MAX_DEPTH {
			return None;
		}
		if self.peek() == Some('?') {
			if self.chars.get(self.at + 1) != Some(&':') {
				return None;
			}
			self.at += 2;
		}
		if self.peek() == Some(')') {
			return None;
		}
		let varies = self.alternation(depth + 1)?;
		(self.peek() == Some(')')).then(|| {
			self.at += 1;
			varies
		})
	}

	fn class(&mut self) -> Option<()> {
		let member = |ch: char| {
			!matches!(ch, '\\' | '[' | ']' | '&' | '~' | '-')
				&& !ch.is_control()
				&& !is_line_break(ch)
				&& u32::from(ch) <= 0xFFFF
		};
		if self.peek() == Some('^') {
			self.at += 1;
		}
		let mut first = true;
		loop {
			let ch = self.peek()?;
			self.at += 1;
			match ch {
				']' if !first => return Some(()),
				'-' if first || self.peek() == Some(']') => {}
				ch if member(ch) => {
					let ranged = self.peek() == Some('-')
						&& self.chars.get(self.at + 1).is_some_and(|next| *next != ']');
					if ranged {
						let high = *self.chars.get(self.at + 1)?;
						if !member(high) || high < ch {
							return None;
						}
						self.at += 2;
					}
				}
				_ => return None,
			}
			first = false;
		}
	}
}

/// The date-fns `format` tokens Veritas saves, each one date-fns formats
/// without throwing. The rest, among them `Y` and `D` (refused unless told
/// otherwise), `P` and `p` (rewritten before the rest) and the time zone and
/// timestamp tokens, are refused.
const DATE_TOKENS: &[&str] = &[
	"G", "GG", "GGG", "GGGG", "GGGGG", "y", "yo", "yy", "yyy", "yyyy", "Q", "Qo", "QQ", "QQQ",
	"QQQQ", "QQQQQ", "q", "qo", "qq", "qqq", "qqqq", "qqqqq", "M", "Mo", "MM", "MMM", "MMMM",
	"MMMMM", "L", "Lo", "LL", "LLL", "LLLL", "LLLLL", "w", "wo", "ww", "I", "Io", "II", "d", "do",
	"dd", "E", "EE", "EEE", "EEEE", "EEEEE", "EEEEEE", "i", "io", "ii", "iii", "iiii", "iiiii",
	"iiiiii", "e", "eo", "ee", "eee", "eeee", "eeeee", "eeeeee", "c", "co", "cc", "ccc", "cccc",
	"ccccc", "cccccc", "a", "aa", "aaa", "aaaa", "aaaaa", "b", "bb", "bbb", "bbbb", "bbbbb", "B",
	"BB", "BBB", "BBBB", "BBBBB", "h", "ho", "hh", "H", "Ho", "HH", "K", "Ko", "KK", "k", "ko",
	"kk", "m", "mo", "mm", "s", "so", "ss", "S", "SS", "SSS", "SSSS",
];

/// Splits the format as date-fns does (`formattingTokensRegExp` in
/// `format.js`) and accepts it when every unquoted letter run is one of
/// `DATE_TOKENS`.
fn date_format_runs(pattern: &str) -> bool {
	const ORDINAL_FIRST: &str = "yYQqMLwIdDecihHKkms";
	let chars: Vec<char> = pattern.chars().collect();
	if chars.iter().any(|ch| ch.is_control() || is_line_break(*ch)) {
		return false;
	}
	let mut at = 0;
	while at < chars.len() {
		let ch = chars[at];
		if ch == '\'' {
			at += 1;
			while at < chars.len() {
				if chars[at] != '\'' {
					at += 1;
				} else if chars.get(at + 1) == Some(&'\'') {
					at += 2;
				} else {
					at += 1;
					break;
				}
			}
			continue;
		}
		let length = if ORDINAL_FIRST.contains(ch) && chars.get(at + 1) == Some(&'o') {
			2
		} else if ch.is_ascii_alphanumeric() || ch == '_' {
			chars[at..].iter().take_while(|next| **next == ch).count()
		} else {
			1
		};
		let token: String = chars[at..at + length].iter().collect();
		if ch.is_ascii_alphabetic() && !DATE_TOKENS.contains(&token.as_str()) {
			return false;
		}
		at += length;
	}
	true
}

/// Splits on spaces outside quotes. `None` for any other
/// whitespace between tokens, an unclosed quote, a quote opened inside a
/// token, or quoted text holding a backslash, a brace, a control character,
/// a line separator or a byte order mark.
fn template_tokens(body: &str) -> Option<Vec<String>> {
	let mut tokens = Vec::new();
	let mut current = String::new();
	let mut quote: Option<char> = None;
	for ch in body.chars() {
		match quote {
			Some(open) => {
				let unreadable = matches!(ch, '\\' | '{' | '}' | '\u{FEFF}')
					|| ch.is_control()
					|| is_line_break(ch);
				if unreadable {
					return None;
				}
				current.push(ch);
				if ch == open {
					quote = None;
				}
			}
			None if ch == ' ' => {
				if !current.is_empty() {
					tokens.push(std::mem::take(&mut current));
				}
			}
			None if ch.is_whitespace() || ch.is_control() || ch == '\u{FEFF}' => return None,
			None => {
				if matches!(ch, '"' | '\'') {
					if !current.is_empty() {
						return None;
					}
					quote = Some(ch);
				}
				current.push(ch);
			}
		}
	}
	if quote.is_some() {
		return None;
	}
	if !current.is_empty() {
		tokens.push(current);
	}
	Some(tokens)
}

/// Handlebars' number literal, ASCII decimal only: `-?[0-9]+(\.[0-9]+)?`.
fn is_number(token: &str) -> bool {
	let digits = token.strip_prefix('-').unwrap_or(token);
	let mut parts = digits.splitn(2, '.');
	let whole = parts.next().unwrap_or_default();
	!whole.is_empty()
		&& whole.bytes().all(|b| b.is_ascii_digit())
		&& parts.next().is_none_or(|fraction| {
			!fraction.is_empty() && fraction.bytes().all(|b| b.is_ascii_digit())
		})
}

fn is_quoted(token: &str) -> bool {
	token.len() >= 2
		&& ((token.starts_with('"') && token.ends_with('"'))
			|| (token.starts_with('\'') && token.ends_with('\'')))
}

/// Actual runs a formula only as rules run, and an error there leaves the
/// field as it was (`action.ts:102-170`), so any text Actual's editor would
/// keep is saved. Its editor starts a formula with "=".
fn check_formula(text: &str) -> Result<(), CoreError> {
	if text.trim().is_empty() || text.trim() == "=" {
		return invalid("Enter the formula.");
	}
	Ok(())
}

/// Which stored conditions and actions of a bill's rule are extras, as
/// `read_bill` tells them apart: conditions outside the four
/// `extractScheduleConds` slots, and actions besides `link-schedule`, the
/// first plain `set category` and the plain `set amount`s that
/// `Bill::edit_rule` keeps equal to the bill's amount (bills.md BL-2 rule 5).
fn extra_positions(conditions: &[Json], actions: &[Json]) -> (Vec<usize>, Vec<usize>) {
	let slots = crate::bill::schedule_slots(conditions);
	let taken = [slots.payee, slots.account, slots.amount, slots.date];
	let extra_conditions = (0..conditions.len())
		.filter(|index| !taken.contains(&Some(*index)))
		.collect();
	let mut category_seen = false;
	let mut extra_actions = Vec::new();
	for (index, action) in actions.iter().enumerate() {
		let kept_equal_to_amount = action["op"] == "set"
			&& action["field"] == "amount"
			&& !js::truthy(action.pointer("/options/template"))
			&& !js::truthy(action.pointer("/options/formula"));
		if action["op"] == "link-schedule" || kept_equal_to_amount {
			continue;
		} else if crate::bill::is_own_category(action) && !category_seen {
			category_seen = true;
		} else {
			extra_actions.push(index);
		}
	}
	(extra_conditions, extra_actions)
}

fn parsed_items(text: &str) -> Option<Vec<Json>> {
	array_items(text)?
		.into_iter()
		.map(|item| serde_json::from_str(item).ok())
		.collect()
}

/// A bill's extras, for the bill editor. `None` when the rule's text can't
/// be read as items.
pub fn bill_extras(budget: &BudgetData, rule: &Rule) -> Option<BillExtras> {
	let conditions = read_items(&rule.conditions_json, |item| read_condition(budget, item))?;
	let actions = read_items(&rule.actions_json, |item| read_action(budget, item))?;
	let (extra_conditions, extra_actions) = extra_positions(
		&parsed_items(&rule.conditions_json)?,
		&parsed_items(&rule.actions_json)?,
	);
	let conditions: Vec<_> = extra_conditions
		.iter()
		.map(|index| conditions[*index].clone())
		.collect();
	let actions: Vec<_> = extra_actions
		.iter()
		.map(|index| actions[*index].clone())
		.collect();
	let models: Vec<SentenceAction> = actions.iter().map(|(_, model, _)| model.clone()).collect();
	let editable = conditions.iter().all(|(_, _, problem)| problem.is_none())
		&& actions.iter().all(|(_, _, problem)| problem.is_none())
		&& split_shape(&models).is_ok();
	Some(BillExtras {
		conditions: conditions.into_iter().map(|(_, model, _)| model).collect(),
		actions: models,
		editable,
	})
}

/// Fred's BL-2 rule 4 warning. Saving still goes ahead.
pub const NEVER_LINKS: &str = "No payment can match both the bill's amount and this condition, so Actual won't link payments to this bill.";

/// BL-2 rule 4: the extra amount condition and the bill's own amount share no
/// value, in integer cents, so Actual never links a payment to the bill.
pub fn never_links(amount: crate::bill::BillAmount, condition: &SentenceCondition) -> bool {
	if condition.field != Field::Amount {
		return false;
	}
	let (low, high) = match amount {
		crate::bill::BillAmount::Exact(amount) => (amount.minor(), amount.minor()),
		crate::bill::BillAmount::About(amount) => approx(amount.minor()),
		crate::bill::BillAmount::Between(a, b) => {
			(a.minor().min(b.minor()), a.minor().max(b.minor()))
		}
	};
	let (low, high) = match condition.sign {
		AmountSign::Any => (low, high),
		AmountSign::Inflow => (low.max(0), high),
		AmountSign::Outflow => (high.saturating_neg().max(0), low.saturating_neg()),
	};
	if low > high {
		return true;
	}
	let (from, to) = match (condition.op, &condition.value) {
		(Op::IsNot, Value::Amount(value)) => return low == high && low == *value,
		(Op::Is, Value::Amount(value)) => (*value, *value),
		(Op::IsApprox, Value::Amount(value)) => approx(*value),
		(Op::IsBetween, Value::AmountRange(a, b)) => (*a.min(b), *a.max(b)),
		(Op::Gt, Value::Amount(value)) => (value.saturating_add(1), i64::MAX),
		(Op::Gte, Value::Amount(value)) => (*value, i64::MAX),
		(Op::Lt, Value::Amount(value)) => (i64::MIN, value.saturating_sub(1)),
		(Op::Lte, Value::Amount(value)) => (i64::MIN, *value),
		_ => return false,
	};
	to < low || high < from
}

/// `isapprox`'s band: `Math.round(|n| × 0.075)` either side (`shared/rules.ts:234`).
fn approx(value: i64) -> (i64, i64) {
	let threshold = js::math_round((value as f64).abs() * 0.075) as i64;
	(
		value.saturating_sub(threshold),
		value.saturating_add(threshold),
	)
}

/// A bill's rule text with its extras replaced by the bill editor's. The
/// bill's own conditions come first, in their stored order, then the extras;
/// the link and the bill's category lead the actions. Unchanged extras keep
/// their text, and when none changed the rule is returned as it was.
pub fn with_bill_extras(
	budget: &BudgetData,
	rule: &Rule,
	conditions: &[SentenceCondition],
	actions: &[SentenceAction],
) -> Result<(String, String), CoreError> {
	let unreadable = || CoreError::Invalid(CANT_EDIT.to_owned());
	let current = bill_extras(budget, rule).ok_or_else(unreadable)?;
	if current.conditions == conditions && current.actions == actions {
		return Ok((rule.conditions_json.clone(), rule.actions_json.clone()));
	}
	if !current.editable {
		return Err(unreadable());
	}
	for condition in conditions
		.iter()
		.filter(|condition| !current.conditions.contains(condition))
	{
		let slot = match condition.field {
			Field::Payee | Field::Account => condition.op == Op::Is,
			Field::Amount => {
				condition.sign == AmountSign::Any
					&& matches!(condition.op, Op::Is | Op::IsApprox | Op::IsBetween)
			}
			Field::Date => matches!(condition.op, Op::Is | Op::IsApprox),
			_ => false,
		};
		if slot {
			return invalid(
				"Set the bill's payee, account, amount and date with the bill's own fields.",
			);
		}
	}
	for action in actions
		.iter()
		.filter(|action| action.split == 0 && action.op == ActionOp::Set)
		.filter(|action| !current.actions.contains(action))
	{
		match (action.field, &action.value) {
			(Some(Field::Category), Value::Id(_)) => {
				return invalid("Set the bill's envelope with the bill's own field.");
			}
			(Some(Field::Amount), Value::Amount(_)) => {
				return invalid("Set the bill's amount with the bill's own field.");
			}
			_ => {}
		}
	}
	split_shape(actions)?;
	let condition_items = read_items(&rule.conditions_json, |item| read_condition(budget, item))
		.ok_or_else(unreadable)?;
	let action_items =
		read_items(&rule.actions_json, |item| read_action(budget, item)).ok_or_else(unreadable)?;
	let (extra_conditions, extra_actions) = extra_positions(
		&parsed_items(&rule.conditions_json).ok_or_else(unreadable)?,
		&parsed_items(&rule.actions_json).ok_or_else(unreadable)?,
	);
	let split_off = |items: Read<SentenceCondition>, extras: &[usize]| {
		let mut own = Vec::new();
		let mut other = Vec::new();
		for (index, item) in items.into_iter().enumerate() {
			if extras.contains(&index) {
				other.push(item);
			} else {
				own.push(item.0);
			}
		}
		(own, other)
	};
	let (mut condition_texts, stored_conditions) = split_off(condition_items, &extra_conditions);
	condition_texts.extend(written_texts(
		conditions,
		&stored_conditions,
		|condition| check_condition(budget, condition),
		write_condition,
		|old, new| old.field == new.field,
	)?);
	let mut action_texts = Vec::new();
	let mut stored_actions = Vec::new();
	for (index, item) in action_items.into_iter().enumerate() {
		if extra_actions.contains(&index) {
			stored_actions.push(item);
		} else {
			action_texts.push(item.0);
		}
	}
	action_texts.extend(written_texts(
		actions,
		&stored_actions,
		|action| check_action(budget, action),
		write_action,
		|old, new| old.op == new.op && old.field == new.field && old.split == new.split,
	)?);
	Ok((write_array(condition_texts), write_array(action_texts)))
}

#[cfg(test)]
mod tests {
	use serde_json::json;
	use veritas_domain::{
		Account, AccountId, BudgetType, Category, CategoryGroup, CategoryGroupId, Payee, Schedule,
	};

	use super::*;

	fn budget() -> BudgetData {
		let mut budget = BudgetData::empty(BudgetType::Envelope);
		budget.accounts.insert(
			AccountId::new("checking"),
			Account {
				id: AccountId::new("checking"),
				name: "Checking".into(),
				off_budget: false,
				closed: false,
				group: None,
				sort_order: 0.0,
				tombstone: false,
				last_reconciled: None,
			},
		);
		budget.category_groups.insert(
			CategoryGroupId::new("food"),
			CategoryGroup {
				id: CategoryGroupId::new("food"),
				name: "Food".into(),
				is_income: false,
				hidden: false,
				sort_order: 0.0,
				tombstone: false,
			},
		);
		for id in ["shopping", "groceries"] {
			budget.categories.insert(
				CategoryId::new(id),
				Category {
					id: CategoryId::new(id),
					name: id.into(),
					group: CategoryGroupId::new("food"),
					is_income: false,
					hidden: false,
					sort_order: 0.0,
					tombstone: false,
				},
			);
			budget
				.category_mapping
				.insert(CategoryId::new(id), CategoryId::new(id));
		}
		budget.payees.insert(
			PayeeId::new("amazon"),
			Payee {
				id: PayeeId::new("amazon"),
				name: "Amazon".into(),
				transfer_account: None,
				favorite: false,
				learn_categories: true,
				tombstone: false,
			},
		);
		budget
	}

	#[test]
	fn a_rule_actual_would_drop_is_refused_in_one_plain_sentence() {
		let set_notes = json!([{"op": "set", "field": "notes", "value": "x", "type": "string"}]);
		for conditions in [
			json!([{"op": "oneOf", "field": "notes", "value": "lunch", "type": "string"}]),
			json!({"op": "is"}),
		] {
			let refused = actual_loads(&stored("dropped", conditions.clone(), set_notes.clone()));
			assert!(
				matches!(&refused, Err(CoreError::Invalid(message)) if message == "Actual wouldn't accept this rule."),
				"{conditions}: {refused:?}"
			);
		}
		assert!(actual_loads(&stored("kept", json!([]), set_notes)).is_ok());
	}

	fn stored(id: &str, conditions: Json, actions: Json) -> Rule {
		Rule {
			id: RuleId::new(id),
			stage: RuleStage::Default,
			conditions_op: ConditionsOp::And,
			conditions_json: conditions.to_string(),
			actions_json: actions.to_string(),
			tombstone: false,
		}
	}

	fn amzn() -> Draft {
		Draft {
			stage: RuleStage::Pre,
			conditions_op: ConditionsOp::And,
			conditions: vec![SentenceCondition {
				field: Field::ImportedPayee,
				op: Op::Contains,
				sign: AmountSign::Any,
				value: Value::Text("AMZN".into()),
			}],
			actions: vec![
				SentenceAction {
					op: ActionOp::Set,
					field: Some(Field::Payee),
					value: Value::Id(Some("amazon".into())),
					split: 0,
				},
				SentenceAction {
					op: ActionOp::Set,
					field: Some(Field::Category),
					value: Value::Id(Some("shopping".into())),
					split: 0,
				},
			],
		}
	}

	#[test]
	fn a_draft_is_written_as_actual_serializes_a_rule() {
		let rule = written(&budget(), RuleId::new("r"), &amzn(), None).unwrap();
		assert_eq!(
			rule.conditions_json,
			r#"[{"op":"contains","field":"imported_description","value":"AMZN","type":"string"}]"#
		);
		assert_eq!(
			rule.actions_json,
			r#"[{"op":"set","field":"description","value":"amazon","type":"id"},{"op":"set","field":"category","value":"shopping","type":"id"}]"#
		);
		let read = sentence(&budget(), &rule).unwrap();
		assert_eq!(read.access, Access::Editable);
		assert_eq!(read.conditions, amzn().conditions);
		assert_eq!(read.actions, amzn().actions);
	}

	#[test]
	fn inflow_notes_and_delete_are_written_with_actuals_shapes() {
		let mut draft = amzn();
		draft.conditions = vec![SentenceCondition {
			field: Field::Amount,
			op: Op::Gt,
			sign: AmountSign::Outflow,
			value: Value::Amount(5000),
		}];
		draft.actions = vec![
			SentenceAction {
				op: ActionOp::AppendNotes,
				field: None,
				value: Value::Text(" #big".into()),
				split: 0,
			},
			SentenceAction {
				op: ActionOp::DeleteTransaction,
				field: None,
				value: Value::Nothing,
				split: 0,
			},
		];
		let rule = written(&budget(), RuleId::new("r"), &draft, None).unwrap();
		assert_eq!(
			rule.conditions_json,
			r#"[{"op":"gt","field":"amount","value":5000,"type":"number","options":{"outflow":true}}]"#
		);
		assert_eq!(
			rule.actions_json,
			r#"[{"op":"append-notes","field":"notes","value":" #big","type":"id"},{"op":"delete-transaction","field":null,"value":null}]"#
		);
	}

	// Actual 26.12's editor saves a date range as `{num1, num2}`, both
	// `YYYY-MM-DD` (`normalizeDateRange`, dc/components/util/betweenRange.ts;
	// `Condition.serialize` keeps the value as given).
	#[test]
	fn a_date_range_is_written_and_read_as_actual_stores_it() {
		let mut draft = amzn();
		draft.conditions = vec![SentenceCondition {
			field: Field::Date,
			op: Op::IsBetween,
			sign: AmountSign::Any,
			value: Value::DateRange("2026-12-31".into(), "2026-12-01".into()),
		}];
		let rule = written(&budget(), RuleId::new("r"), &draft, None).unwrap();
		assert_eq!(
			rule.conditions_json,
			r#"[{"op":"isbetween","field":"date","value":{"num1":"2026-12-31","num2":"2026-12-01"},"type":"date"}]"#
		);
		let read = sentence(&budget(), &rule).unwrap();
		assert_eq!(read.access, Access::Editable);
		assert_eq!(read.conditions, draft.conditions);

		// A range saved by Actual keeps its exact text through an unrelated edit.
		let stored = stored(
			"r",
			json!([{"field": "date", "op": "isbetween", "value": {"num2": "2026-12-31", "num1": "2026-12-01"}}]),
			json!([{"op": "set", "field": "category", "value": "shopping"}]),
		);
		let budget = budget();
		let read = sentence(&budget, &stored).unwrap();
		assert_eq!(read.access, Access::Editable);
		assert_eq!(
			read.conditions[0].value,
			Value::DateRange("2026-12-01".into(), "2026-12-31".into())
		);
		let mut draft = Draft {
			stage: RuleStage::Default,
			conditions_op: ConditionsOp::And,
			conditions: read.conditions,
			actions: read.actions,
		};
		draft.actions[0].value = Value::Id(Some("groceries".into()));
		let edited = written(&budget, stored.id.clone(), &draft, Some(&stored)).unwrap();
		assert_eq!(edited.conditions_json, stored.conditions_json);
	}

	#[test]
	fn a_date_range_needs_two_days() {
		let budget = budget();
		let refuse = |op: Op, value: Value| {
			let mut draft = amzn();
			draft.conditions = vec![SentenceCondition {
				field: Field::Date,
				op,
				sign: AmountSign::Any,
				value,
			}];
			written(&budget, RuleId::new("r"), &draft, None).unwrap_err()
		};
		for value in [
			Value::DateRange("2026-12".into(), "2026-12-31".into()),
			Value::DateRange("2026-12-01".into(), "2026-02-30".into()),
			Value::Date("2026-12-01".into()),
			Value::AmountRange(1, 2),
		] {
			assert!(matches!(
				refuse(Op::IsBetween, value),
				CoreError::Invalid(_)
			));
		}
		assert!(matches!(
			refuse(
				Op::Is,
				Value::DateRange("2026-12-01".into(), "2026-12-31".into())
			),
			CoreError::Invalid(_)
		));
	}

	#[test]
	fn an_edit_keeps_the_text_of_what_it_didnt_change() {
		// The key order and the `splitIndex: 0` Actual's editor writes stay as stored.
		let rule = stored(
			"r",
			json!([{"type": "string", "field": "imported_payee", "op": "contains", "value": "AMZN"}]),
			json!([{"type": "id", "field": "category", "op": "set", "value": "shopping", "options": {"splitIndex": 0}}]),
		);
		let budget = budget();
		let mut draft = Draft {
			stage: RuleStage::Default,
			conditions_op: ConditionsOp::And,
			conditions: sentence(&budget, &rule).unwrap().conditions,
			actions: sentence(&budget, &rule).unwrap().actions,
		};
		let same = written(&budget, rule.id.clone(), &draft, Some(&rule)).unwrap();
		assert_eq!(same, rule);
		draft.actions[0].value = Value::Id(Some("groceries".into()));
		let edited = written(&budget, rule.id.clone(), &draft, Some(&rule)).unwrap();
		assert_eq!(edited.conditions_json, rule.conditions_json);
		assert_eq!(
			edited.actions_json,
			r#"[{"op":"set","field":"category","value":"groceries","type":"id"}]"#
		);
	}

	#[test]
	fn only_bills_and_parts_the_editor_cant_show_are_read_only() {
		let mut budget = budget();
		budget.schedules.insert(
			ScheduleId::new("rent"),
			Schedule {
				id: ScheduleId::new("rent"),
				name: None,
				rule: RuleId::new("bill"),
				posts_transaction: false,
				completed: false,
				next_date: None,
				tombstone: false,
			},
		);
		let payee_is = json!([{"op": "is", "field": "description", "value": "amazon"}]);
		let bill = stored(
			"bill",
			payee_is.clone(),
			json!([{"op": "link-schedule", "value": "rent"}]),
		);
		let template = stored(
			"template",
			payee_is.clone(),
			json!([{"op": "set", "field": "notes", "value": "", "options": {"template": "{{imported_payee}}"}}]),
		);
		let named = stored(
			"named",
			json!([{"op": "is", "field": "description", "value": "amazon", "customName": "x"}]),
			json!([{"op": "set", "field": "category", "value": "shopping"}]),
		);
		let split = stored(
			"split",
			payee_is.clone(),
			json!([{"op": "set-split-amount", "value": null, "options": {"splitIndex": 2, "method": "remainder"}}]),
		);
		let repeating = stored(
			"repeating",
			json!([{"op": "is", "field": "date", "value": {"start": "2026-08-01", "frequency": "monthly"}}]),
			json!([{"op": "set", "field": "cleared", "value": true}]),
		);
		let access = |rule: &Rule| sentence(&budget, rule).unwrap().access;
		assert_eq!(access(&bill), Access::Bill(ScheduleId::new("rent")));
		assert_eq!(access(&template), Access::Editable);
		assert_eq!(access(&named), Access::Editable);
		assert_eq!(
			access(&split),
			Access::EditInActual(vec![SPLIT_SHAPE.into()])
		);
		assert_eq!(
			access(&repeating),
			Access::EditInActual(vec![UNSHOWN.into()])
		);
		let shown = sentence(&budget, &template).unwrap();
		assert!(!shown.runs_in_veritas);
		assert_eq!(
			shown.actions[0].value,
			Value::Template("{{imported_payee}}".into())
		);
		let draft = amzn();
		for rule in [&bill, &split, &repeating] {
			let expected = if rule.id.as_str() == "bill" {
				"This rule belongs to a bill. Edit the bill instead."
			} else {
				CANT_EDIT
			};
			assert!(matches!(
				written(&budget, rule.id.clone(), &draft, Some(rule)),
				Err(CoreError::Invalid(message)) if message == expected
			));
		}
	}

	#[test]
	fn a_template_edit_keeps_the_stored_value_and_saves_only_templates_actual_loads() {
		let budget = budget();
		let rule = stored(
			"template",
			json!([{"op": "is", "field": "description", "value": "amazon", "type": "id"}]),
			json!([{"op": "set", "field": "notes", "value": "old", "type": "string",
				"options": {"template": "{{imported_payee}}", "keep": 1}}]),
		);
		let mut draft = Draft {
			stage: rule.stage,
			conditions_op: rule.conditions_op,
			..sentence(&budget, &rule)
				.map(|s| Draft {
					stage: s.stage,
					conditions_op: s.conditions_op,
					conditions: s.conditions,
					actions: s.actions,
				})
				.unwrap()
		};
		draft.actions[0].value =
			Value::Template("{{concat imported_payee \" via \" notes}}".into());
		let saved = written(&budget, rule.id.clone(), &draft, Some(&rule)).unwrap();
		assert_eq!(saved.conditions_json, rule.conditions_json);
		assert_eq!(
			saved.actions_json,
			r#"[{"op":"set","field":"notes","value":"old","type":"string","options":{"template":"{{concat imported_payee \" via \" notes}}","keep":1}}]"#
		);
		assert_eq!(
			ParsedRule::parse(&saved).support(),
			RuleSupport::ReadOnly(vec!["an action that fills in text from a template".into()])
		);

		for refused in [
			"{{imported_payee",
			"{{#if notes}}x{{/if}}",
			"{{unknown notes}}",
			"{{> partial}}",
			"{{concat notes key=1}}",
			"\\{{notes}}",
			"",
			"{{imported_payee}}}",
			"{{else}}",
			"{{concat else}}",
			"{{notes.this}}",
			"{{true.x}}",
			"{{if}}",
			"{{lookup}}",
			"{{lookup notes}}",
			"{{regex \"PAYPAL\" \"(\" \"\"}}",
			"{{regex imported_payee \"(\" \"\"}}",
			"{{regex imported_payee \"a**\" \"\"}}",
			"{{regex imported_payee \"(?i)paypal\" \"\"}}",
			"{{regex imported_payee notes \"\"}}",
			"{{replace imported_payee \"/a/gg\" \"\"}}",
			"{{replaceAll imported_payee \"/a/i\" \"\"}}",
			"{{fixed 1 101}}",
			"{{fixed amount 101}}",
			"{{fixed amount -1}}",
			"{{fixed amount '101'}}",
			"{{fixed amount amount}}",
			"{{day \"not a date\"}}",
			"{{day \"2026-01-01\"}}",
			"{{day notes}}",
			"{{day this}}",
			"{{format date 'yyyy-nn'}}",
			"{{format date 'YYYY'}}",
			"{{format date notes}}",
			"{{addDays date notes}}",
			"{{addDays date 1000000}}",
			"{{addMonths \"2026-01-01\" 1}}",
			"{{setDay date 'x'}}",
			"{{regex imported_payee \"^*\" \"\"}}",
			"{{regex imported_payee \"$+\" \"\"}}",
			"{{regex imported_payee \"(?:)*x\" \"\"}}",
			"{{regex imported_payee \"(?=P)\" \"\"}}",
			"{{regex imported_payee \"[]\" \"\"}}",
			"{{regex imported_payee \"[^]\" \"\"}}",
			"{{regex imported_payee \"]\" \"\"}}",
			"{{regex imported_payee \"{\" \"\"}}",
			"{{regex imported_payee \"a{,3}\" \"\"}}",
			"{{regex imported_payee \"x{2,1}\" \"\"}}",
			"{{regex imported_payee \"[z-a]\" \"\"}}",
			"{{regex imported_payee \"[a-c-e]\" \"\"}}",
			"{{regex imported_payee \"a{2}{3}\" \"\"}}",
			"{{regex imported_payee \"a{1000000}\" \"\"}}",
			"{{regex imported_payee \"[[:alpha:]]\" \"\"}}",
			"{{regex imported_payee \"[a&&b]\" \"\"}}",
			"{{regex imported_payee \"(a+)+\" \"\"}}",
			"{{regex imported_payee \"(a|aa)*\" \"\"}}",
			"{{regex imported_payee \"(\" \"\"}}",
			"{{regex imported_payee \"a)\" \"\"}}",
			"{{regex imported_payee \"/a/u\" \"\"}}",
			"{{replaceAll imported_payee \"/P/gy\" \"\"}}",
			"{{format date \"yyo\"}}",
			"{{format date \"MMo\"}}",
			"{{format date \"ddo\"}}",
			"{{format date \"PPPP\"}}",
			"{{format date \"Do\"}}",
			"{{format date \"t\"}}",
			"{{fixed amount}}",
			"{{fixed amount 2.9}}",
			"{{regex imported_payee 1 \"\"}}",
			"{{lookup notes 'x'}}",
			"{{concat this}}",
			"{{true}}",
			"{{concat}}",
			"{{day}}",
			"{{notes.true}}",
			"{{date.false}}",
			"{{concat notes.null}}",
			"{{true.notes}}",
			"{{this.notes}}",
			"{{notes.length}}",
			"{{this}}",
			"{{concat true}}",
			"{{concat null}}",
			"{{unknown_field}}",
			"{{concat\u{0085}\"x\"}}",
			"{{concat\u{00A0}notes}}",
			"{{\u{FEFF}notes}}",
			"{{concat\nnotes}}",
			"{{concat \"a\u{2028}b\"}}",
			"{{concat \"\u{FEFF}x\"}}",
			"{{fixed amount \"\u{FEFF}101\"}}",
			"{{fixed amount \"0x10000000000000000\"}}",
			"{{fixed amount \"2\"}}",
			"{{fixed amount 1e2}}",
			"{{fixed amount +2}}",
			"{{fixed notes 2}}",
			"{{lookup \"abc\" 0 1}}",
			"{{lookup notes 0 1}}",
			"{{lookup notes 0}}",
			"{{log notes}}",
			"{{add amount}}",
			"{{add amount 1 2}}",
			"{{add notes 1}}",
			"{{floor amount 1}}",
			"{{debug}}",
			"{{debug notes amount}}",
			"{{addDays date 1.5}}",
			"{{addDays date \"3\"}}",
			"{{addDays date 10001}}",
			"{{format date}}",
			"{{regex imported_payee \".*.*.*\" \"\"}}",
			"{{regex imported_payee \"a+b*c+\" \"\"}}",
			"{{regex imported_payee \"a?b?c?d?e?\" \"\"}}",
			"{{regex imported_payee \"(a|b)(c|d)(e|f)?x?\" \"\"}}",
			"{{regex imported_payee notes}}",
			"{{regex imported_payee \"x\" notes}}",
			"{{concat\tnotes}}",
			"Shop\u{0}",
			"{{imported_payee}}\u{0}",
			"line one\nline two",
			"tab\there",
			"{{notes}}\u{7F}",
			"{{notes}}\u{85}",
		] {
			draft.actions[0].value = Value::Template(refused.into());
			assert!(
				matches!(
					written(&budget, rule.id.clone(), &draft, Some(&rule)),
					Err(CoreError::Invalid(_))
				),
				"{refused}"
			);
		}
		for taken in [
			"plain text",
			"{{notes}} and {{ amount }}",
			"{{fixed amount 2}}",
			"{{format date 'yyyy'}}",
			"}} alone",
			"{{fixed amount 100}}",
			"{{regex imported_payee \"PAY(PAL)?\" \"\"}}",
			"{{regex imported_payee \"/pay+?/gi\" \"x\"}}",
			"{{replace imported_payee \"(\" \"\"}}",
			"{{replaceAll imported_payee \"/a/g\" \"b\"}}",
			"{{day date}}",
			"{{month today}}",
			"{{format date \"do 'of' MMMM\"}}",
			"{{addDays date 3}}",
			"{{subMonths today -2}}",
			"{{setDay date 1}}",
			"{{regex imported_payee \"^PAYPAL [*] \" \"\"}}",
			"{{regex imported_payee \"/(Inc|LLC)?$/i\" \"\"}}",
			"{{regex imported_payee \"[-a-z0-9]+\" \"\"}}",
			"{{regex imported_payee \"[^a-z-]+?\" \"\"}}",
			"{{regex imported_payee \"(?:ab)+x??(a|b)?\" \"\"}}",
			"{{regex imported_payee \"a^b$\" \"\"}}",
			"{{replaceAll imported_payee \"/ +/gm\" \" \"}}",
			"{{format date \"yyyy-MM-dd\"}}",
			"{{format date \"EEEE, do MMMM yyyy HH:mm\"}}",
			"{{format date \"Qo 'quarter' ''yy\"}}",
			"{{concat imported_payee \" \" 12 \"\u{00E9}\u{00A0}\u{1F600}\"}}",
			"{{add balance -1.25}}",
			"{{debug cleared}}",
			"{{subYears date -10000}}",
			"{{setDay today 31}}",
			"{{regex amount \".*x+\" \"\"}}",
			"{{regex imported_payee \"(a|b)?c?d?\" \"\"}}",
			"{{ fixed  amount 0 }}",
		] {
			draft.actions[0].value = Value::Template(taken.into());
			assert!(
				written(&budget, rule.id.clone(), &draft, Some(&rule)).is_ok(),
				"{taken}"
			);
		}
	}

	#[test]
	fn a_formula_is_read_and_kept_and_edited_only_on_a_text_field() {
		let budget = budget();
		let rule = stored(
			"formula",
			json!([{"op": "is", "field": "description", "value": "amazon", "type": "id"}]),
			json!([
				{"op": "set", "field": "amount", "value": null, "type": "number", "options": {"formula": "=amount*2"}},
				{"op": "set", "field": "notes", "value": "", "type": "string", "options": {"formula": "=notes"}},
				{"op": "set-split-amount", "value": null, "type": "number", "options": {"method": "formula", "splitIndex": 1, "formula": "=amount/2"}},
				{"op": "set-split-amount", "value": null, "type": "number", "options": {"method": "remainder", "splitIndex": 2}}
			]),
		);
		let shown = sentence(&budget, &rule).unwrap();
		assert_eq!(shown.access, Access::Editable);
		assert_eq!(shown.actions[0].value, Value::Formula("=amount*2".into()));
		assert_eq!(shown.actions[2].value, Value::Formula("=amount/2".into()));
		let mut draft = Draft {
			stage: shown.stage,
			conditions_op: shown.conditions_op,
			conditions: shown.conditions,
			actions: shown.actions,
		};
		draft.actions[1].value = Value::Formula("=UPPER(notes)".into());
		let saved = written(&budget, rule.id.clone(), &draft, Some(&rule)).unwrap();
		let items: Vec<Json> = serde_json::from_str(&saved.actions_json).unwrap();
		let stored: Vec<Json> = serde_json::from_str(&rule.actions_json).unwrap();
		assert_eq!(items[0], stored[0], "the amount formula is kept as stored");
		assert_eq!(items[2], stored[2], "the split formula is kept as stored");
		assert_eq!(items[1]["options"], json!({"formula": "=UPPER(notes)"}));

		draft.actions[1].value = Value::Formula("=".into());
		assert!(written(&budget, rule.id.clone(), &draft, Some(&rule)).is_err());
		draft.actions[1].value = Value::Formula("=notes".into());
		for (index, edit) in [(0, "=amount*3"), (2, "=amount/3")] {
			let mut edited = draft.clone();
			edited.actions[index].value = Value::Formula(edit.into());
			assert!(
				matches!(
					written(&budget, rule.id.clone(), &edited, Some(&rule)),
					Err(CoreError::Invalid(_))
				),
				"{edit}"
			);
		}
		for field in [Field::Date, Field::Cleared, Field::Reconciled, Field::Payee] {
			let mut edited = draft.clone();
			edited.actions[1].field = Some(field);
			assert!(
				written(&budget, rule.id.clone(), &edited, Some(&rule)).is_err(),
				"{field:?}"
			);
			edited.actions[1].value = Value::Template("{{notes}}".into());
			assert!(
				written(&budget, rule.id.clone(), &edited, Some(&rule)).is_err(),
				"{field:?}"
			);
		}
		let mut edited = draft.clone();
		edited.actions[1].field = Some(Field::ImportedPayee);
		edited.actions[1].value = Value::Template("{{notes}}".into());
		let result = written(&budget, rule.id.clone(), &edited, Some(&rule));
		assert!(result.is_ok(), "{result:?}");
	}

	#[test]
	fn after_a_delete_an_edited_item_never_takes_another_items_kept_members() {
		let budget = budget();
		let rule = stored(
			"two",
			json!([
				{"op": "contains", "field": "imported_description", "value": "AMZN", "customName": "first"},
				{"op": "contains", "field": "imported_description", "value": "PAYPAL"}
			]),
			json!([{"op": "set", "field": "category", "value": "shopping", "type": "id"}]),
		);
		let shown = sentence(&budget, &rule).unwrap();
		let mut draft = Draft {
			stage: shown.stage,
			conditions_op: shown.conditions_op,
			conditions: shown.conditions,
			actions: shown.actions,
		};
		draft.conditions.remove(0);
		draft.conditions[0].value = Value::Text("PAYPAL INC".into());
		let saved = written(&budget, rule.id.clone(), &draft, Some(&rule)).unwrap();
		assert_eq!(
			saved.conditions_json,
			r#"[{"op":"contains","field":"imported_description","value":"PAYPAL INC","type":"string"}]"#
		);

		let shown = sentence(&budget, &rule).unwrap();
		let mut draft = Draft {
			stage: shown.stage,
			conditions_op: shown.conditions_op,
			conditions: shown.conditions,
			actions: shown.actions,
		};
		draft.conditions[0].value = Value::Text("AMAZON".into());
		draft.conditions[1].value = Value::Text("PAYPAL INC".into());
		let saved = written(&budget, rule.id.clone(), &draft, Some(&rule)).unwrap();
		assert_eq!(
			saved.conditions_json,
			r#"[{"op":"contains","field":"imported_description","value":"AMAZON","type":"string","customName":"first"},{"op":"contains","field":"imported_description","value":"PAYPAL INC","type":"string"}]"#,
			"edits in place keep each item's own members"
		);
	}

	#[test]
	fn an_edited_item_keeps_what_else_it_stored_and_a_new_field_starts_clean() {
		let budget = budget();
		let rule = stored(
			"named",
			json!([{"op": "contains", "field": "imported_description", "value": "AMZN", "customName": "x", "options": {"inflow": false, "future": "y"}}]),
			json!([{"op": "set", "field": "category", "value": "shopping", "type": "id"}]),
		);
		let shown = sentence(&budget, &rule).unwrap();
		assert_eq!(shown.access, Access::Editable);
		let mut draft = Draft {
			stage: shown.stage,
			conditions_op: shown.conditions_op,
			conditions: shown.conditions,
			actions: shown.actions,
		};
		draft.conditions[0].value = Value::Text("AMAZON".into());
		let saved = written(&budget, rule.id.clone(), &draft, Some(&rule)).unwrap();
		assert_eq!(
			saved.conditions_json,
			r#"[{"op":"contains","field":"imported_description","value":"AMAZON","type":"string","options":{"future":"y"},"customName":"x"}]"#
		);
		draft.conditions[0] = SentenceCondition {
			field: Field::Notes,
			op: Op::Contains,
			sign: AmountSign::Any,
			value: Value::Text("gift".into()),
		};
		let saved = written(&budget, rule.id.clone(), &draft, Some(&rule)).unwrap();
		assert_eq!(
			saved.conditions_json,
			r#"[{"op":"contains","field":"notes","value":"gift","type":"string"}]"#
		);
	}

	#[test]
	fn a_split_is_written_as_actuals_editor_builds_it() {
		let mut draft = amzn();
		let line = |split, op, field, value| SentenceAction {
			op,
			field,
			value,
			split,
		};
		draft.actions = vec![
			line(1, ActionOp::SetSplitAmount, None, Value::Amount(-2500)),
			line(
				1,
				ActionOp::Set,
				Some(Field::Category),
				Value::Id(Some("shopping".into())),
			),
			line(2, ActionOp::SetSplitAmount, None, Value::Percent(50.0)),
			line(3, ActionOp::SetSplitAmount, None, Value::Nothing),
			line(
				3,
				ActionOp::Set,
				Some(Field::Notes),
				Value::Text("rest".into()),
			),
		];
		let budget = budget();
		let rule = written(&budget, RuleId::new("r"), &draft, None).unwrap();
		assert_eq!(
			rule.actions_json,
			concat!(
				r#"[{"op":"set-split-amount","field":null,"value":-2500,"type":"number","options":{"method":"fixed-amount","splitIndex":1}},"#,
				r#"{"op":"set","field":"category","value":"shopping","type":"id","options":{"splitIndex":1}},"#,
				r#"{"op":"set-split-amount","field":null,"value":50,"type":"number","options":{"method":"fixed-percent","splitIndex":2}},"#,
				r#"{"op":"set-split-amount","field":null,"value":null,"type":"number","options":{"method":"remainder","splitIndex":3}},"#,
				r#"{"op":"set","field":"notes","value":"rest","type":"string","options":{"splitIndex":3}}]"#
			)
		);
		let read = sentence(&budget, &rule).unwrap();
		assert_eq!(read.access, Access::Editable);
		assert_eq!(read.actions, draft.actions);
		draft.actions.remove(2);
		assert!(written(&budget, RuleId::new("r"), &draft, None).is_err());
	}

	#[test]
	fn literal_dates_keep_to_actuals_range_and_a_month_goes_only_with_is() {
		let budget = budget();
		let date = |op: Op, value: Value| {
			check_condition(
				&budget,
				&SentenceCondition {
					field: Field::Date,
					op,
					sign: AmountSign::Any,
					value,
				},
			)
		};
		let day = |text: &str| Value::Date(text.into());
		assert!(date(Op::Gt, day("2026-10-01")).is_ok());
		assert!(date(Op::Is, Value::Month("2026-10".into())).is_ok());
		assert!(date(Op::Is, day("2026-10")).is_ok());
		assert!(date(Op::Is, Value::Year(1995)).is_ok());
		assert!(date(Op::Lte, day("2099-12-31")).is_ok());
		for (op, value) in [
			(Op::Gt, day("2026-10")),
			(Op::Gte, day("2026")),
			(Op::IsApprox, day("2026-10")),
			(Op::Lt, day("1994-12-31")),
			(Op::Lte, day("2100-01-01")),
			(Op::Is, Value::Year(2100)),
			(Op::Is, day("0026-11-20")),
			(Op::Is, Value::Month("1990-01".into())),
			(Op::Is, Value::Year(1994)),
			(
				Op::IsBetween,
				Value::DateRange("1990-01-01".into(), "2026-01-01".into()),
			),
		] {
			assert!(
				matches!(date(op, value.clone()), Err(CoreError::Invalid(_))),
				"{op:?} {value:?}"
			);
		}
		let set_date = |text: &str| {
			check_action(
				&budget,
				&SentenceAction {
					op: ActionOp::Set,
					field: Some(Field::Date),
					value: Value::Date(text.into()),
					split: 0,
				},
			)
		};
		assert!(set_date("1995-01-01").is_ok());
		assert!(set_date("2099-12-31").is_ok());
		assert!(set_date("2100-01-01").is_err());
		assert!(set_date("9999-12-31").is_err());
		assert!(set_date("1990-01-01").is_err());
		assert!(set_date("0026-11-20").is_err());
	}

	#[test]
	fn drafts_are_checked() {
		let budget = budget();
		let refuse = |change: &dyn Fn(&mut Draft)| {
			let mut draft = amzn();
			change(&mut draft);
			written(&budget, RuleId::new("r"), &draft, None).unwrap_err()
		};
		assert!(matches!(
			refuse(&|d| d.conditions.clear()),
			CoreError::Invalid(_)
		));
		assert!(matches!(
			refuse(&|d| d.actions.clear()),
			CoreError::Invalid(_)
		));
		assert!(matches!(
			refuse(&|d| d.conditions[0].op = Op::Gt),
			CoreError::Invalid(_)
		));
		assert!(matches!(
			refuse(&|d| d.conditions[0].value = Value::Text(String::new())),
			CoreError::Invalid(_)
		));
		assert!(matches!(
			refuse(&|d| d.actions[1].value = Value::Id(Some("nope".into()))),
			CoreError::NotFound {
				entity: "category",
				..
			}
		));
		assert!(matches!(
			refuse(&|d| d.actions[0].split = 1),
			CoreError::Invalid(_)
		));
		// Actual runs a regex Veritas can't read the JS way, so it saves and
		// Veritas leaves running it to Actual.
		let mut lookbehind = amzn();
		lookbehind.conditions[0].op = Op::Matches;
		lookbehind.conditions[0].value = Value::Text("(?<=a)b".into());
		let saved = written(&budget, RuleId::new("r"), &lookbehind, None).unwrap();
		assert!(matches!(
			ParsedRule::parse(&saved).support(),
			RuleSupport::ReadOnly(_)
		));
	}

	#[test]
	fn the_list_follows_the_rules_page() {
		let mut budget = budget();
		for (id, stage, op) in [
			("b", RuleStage::Default, "is"),
			("a", RuleStage::Default, "contains"),
			("c", RuleStage::Pre, "is"),
			("done", RuleStage::Default, "is"),
		] {
			let mut rule = stored(
				id,
				json!([{"op": op, "field": "notes", "value": "x"}]),
				json!([{"op": "set", "field": "cleared", "value": true}]),
			);
			rule.stage = stage;
			budget.rules.insert(rule.id.clone(), rule);
		}
		budget.schedules.insert(
			ScheduleId::new("s"),
			Schedule {
				id: ScheduleId::new("s"),
				name: None,
				rule: RuleId::new("done"),
				posts_transaction: false,
				completed: true,
				next_date: None,
				tombstone: false,
			},
		);
		let ignored = stored(
			"ignored",
			json!([{"op": "oneOf", "field": "notes", "value": ["x"]}]),
			json!([]),
		);
		budget.rules.insert(ignored.id.clone(), ignored);
		let order: Vec<String> = sentences(&budget)
			.iter()
			.map(|s| s.id.as_str().to_owned())
			.collect();
		assert_eq!(order, ["c", "a", "b"]);
	}

	#[test]
	fn an_extra_amount_condition_that_shares_no_value_with_the_bill_warns() {
		use crate::bill::BillAmount::{About, Between, Exact};
		let money = veritas_domain::Money::from_minor;
		let amount = |op, sign, value| SentenceCondition {
			field: Field::Amount,
			op,
			sign,
			value,
		};
		// docs/finance/bills.md BL-2, worked examples 1 to 3.
		let above = amount(Op::Gt, AmountSign::Any, Value::Amount(-2000));
		assert!(never_links(Exact(money(-150_000)), &above));
		let below = amount(Op::Lt, AmountSign::Any, Value::Amount(-140_000));
		assert!(!never_links(About(money(-150_000)), &below));
		let outflow = amount(Op::Gte, AmountSign::Outflow, Value::Amount(0));
		let inflow = amount(Op::Gte, AmountSign::Inflow, Value::Amount(0));
		assert!(!never_links(Exact(money(-150_000)), &outflow));
		assert!(never_links(Exact(money(-150_000)), &inflow));

		// About -150000 reaches -161250 to -138750: the edges meet, one past doesn't.
		let at_most = |value| amount(Op::Lte, AmountSign::Any, Value::Amount(value));
		assert!(!never_links(About(money(-150_000)), &at_most(-161_250)));
		assert!(never_links(About(money(-150_000)), &at_most(-161_251)));
		let outflow_is = |value| amount(Op::Is, AmountSign::Outflow, Value::Amount(value));
		assert!(!never_links(
			Between(money(-200), money(-100)),
			&outflow_is(150)
		));
		assert!(never_links(
			Between(money(-200), money(-100)),
			&outflow_is(250)
		));
		let not = amount(Op::IsNot, AmountSign::Any, Value::Amount(-150_000));
		assert!(never_links(Exact(money(-150_000)), &not));
		assert!(!never_links(About(money(-150_000)), &not));
		let notes = SentenceCondition {
			field: Field::Notes,
			op: Op::Contains,
			sign: AmountSign::Any,
			value: Value::Text("rent".into()),
		};
		assert!(!never_links(Exact(money(-150_000)), &notes));
	}
}
