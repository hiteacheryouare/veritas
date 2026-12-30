//! Bills (R-BILL-1, R-BILL-4): the friendly model of an Actual schedule and
//! the rule it owns. A new bill's rule is written exactly as Actual's schedule
//! editor writes it (`dc/components/schedules/schedule-edit-utils.ts:45-58`,
//! keys in `RecurringSchedulePicker.tsx:74-95` order); an edit rewrites only
//! the four schedule conditions, as `updateConditions` and `updateActions`
//! do (`lc/server/schedules/app.ts:107-173`), so anything else on the rule
//! survives byte for byte.

use chrono::Weekday;
use serde_json::Value;
use veritas_domain::{
	AccountId, BudgetData, CategoryId, CivilDate, CoreError, Money, PayeeId, Rule, Schedule,
	ScheduleId,
};

use crate::condition::{DateValue, Field, Op, parse_date_value};
use crate::js;
use crate::jsontext::{array_items, string, with_member, write_array, write_object};
use crate::recur::Frequency;
use crate::schedule::{next_date_from, upcoming_dates, validate_schedule_date};
use crate::sentence::{by_actuals_last_year, in_actuals_years};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BillAmount {
	/// `amount is`: exactly this.
	Exact(Money),
	/// `amount isapprox`: about this, within `Math.round(|n| × 0.075)`.
	About(Money),
	/// `amount isbetween`; posts the rounded middle.
	Between(Money, Money),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RepeatPattern {
	/// A day of the month, 1 to 31, or −1 for the last day.
	Day(i8),
	/// The nth weekday of the month, 1 to 5, or −1 for the last one.
	Weekday(Weekday, i8),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum WeekendMove {
	Before,
	After,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RepeatEnd {
	Never,
	AfterOccurrences(u32),
	OnDate(CivilDate),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Repeat {
	pub start: CivilDate,
	pub interval: u32,
	pub frequency: Frequency,
	/// Monthly only; empty means the start's day of the month.
	pub patterns: Vec<RepeatPattern>,
	/// `None` leaves weekends alone.
	pub weekend: Option<WeekendMove>,
	pub end: RepeatEnd,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum BillDate {
	Once(CivilDate),
	Repeat(Repeat),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Bill {
	pub name: Option<String>,
	pub payee: Option<PayeeId>,
	pub account: Option<AccountId>,
	/// Negative for a bill, positive for income such as a paycheck (R-BILL-5).
	pub amount: BillAmount,
	pub date: BillDate,
	/// Kept as a plain `set category` action on the schedule's rule.
	pub category: Option<CategoryId>,
	/// R-BILL-2: auto-post, or confirm first.
	pub posts_transaction: bool,
}

/// A schedule read back as a bill. `custom_rule` says the rule also holds
/// conditions or actions the bill doesn't show; an edit keeps them.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BillView {
	pub id: ScheduleId,
	pub bill: Bill,
	pub completed: bool,
	pub next_date: Option<CivilDate>,
	pub custom_rule: bool,
	/// The rule has conditions besides the four `extractScheduleConds` finds.
	pub extra_conditions: bool,
	/// The rule has actions besides `link-schedule` and one plain `set category`.
	pub extra_actions: bool,
}

/// Why a schedule can't be shown as a bill, so the bill screen lists it
/// read-only ("Edit in Actual").
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NotABill {
	/// No live rule has the schedule's `rule` id.
	MissingRule,
	/// The rule's conditions or actions aren't JSON arrays.
	UnreadableRule,
	/// No `amount` condition with `is`, `isapprox` or `isbetween`
	/// (`extractScheduleConds`, `lc/shared/schedules.ts:255-281`).
	NoAmount,
	/// The amount, or an end of its range, isn't a whole number of cents.
	UnsupportedAmount,
	/// No `date` condition with `is` or `isapprox`.
	NoDate,
	/// The date isn't a `YYYY-MM-DD` day or a RecurConfig the bill editor shows.
	UnsupportedDate,
}

/// How the bill's amount condition matches, as `_amountOp` in `v_schedules`
/// (`ScheduleAmountCell`, `dc/components/schedules/SchedulesTable.tsx:66-147`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AmountKind {
	Exact,
	About,
	Between,
}

/// `schedules_json_paths`: where each schedule condition sits in the rule's
/// conditions. The store upserts these four columns by `schedule_id`, never
/// with `INSERT OR REPLACE` (decision 4).
pub type JsonPaths = veritas_domain::ScheduleJsonPaths;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ScheduleRule {
	pub conditions_json: String,
	pub actions_json: String,
	pub json_paths: JsonPaths,
	/// Clear `lastScheduleRun` so the service runs again today, as Actual's
	/// `createSchedule` does for an auto-post bill (`app.ts:389`).
	pub clears_schedule_run: bool,
}

/// What saving a bill over an existing schedule writes.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct EditedRule {
	pub conditions_json: String,
	/// `None` when the actions don't change.
	pub actions_json: Option<String>,
	pub json_paths: JsonPaths,
	/// The account or date changed, so the next date is recomputed from
	/// today with a reset write (`app.ts:461-477`).
	pub reset_next_date: Option<Option<CivilDate>>,
	/// Clear `lastScheduleRun`, as `updateSchedule` does when the bill
	/// auto-posts (`app.ts:484-489`).
	pub clears_schedule_run: bool,
}

fn invalid(message: impl Into<String>) -> CoreError {
	CoreError::Invalid(message.into())
}

fn weekday_code(weekday: Weekday) -> &'static str {
	match weekday {
		Weekday::Sun => "SU",
		Weekday::Mon => "MO",
		Weekday::Tue => "TU",
		Weekday::Wed => "WE",
		Weekday::Thu => "TH",
		Weekday::Fri => "FR",
		Weekday::Sat => "SA",
	}
}

impl Repeat {
	/// The RecurConfig the schedule editor writes, every key present.
	pub fn to_json(&self) -> String {
		let frequency = match self.frequency {
			Frequency::Daily => "daily",
			Frequency::Weekly => "weekly",
			Frequency::Monthly => "monthly",
			Frequency::Yearly => "yearly",
		};
		let patterns = write_array(self.patterns.iter().map(|pattern| match pattern {
			RepeatPattern::Day(day) => {
				write_object([("value", day.to_string().as_str()), ("type", "\"day\"")])
			}
			RepeatPattern::Weekday(weekday, nth) => {
				let code = string(weekday_code(*weekday));
				write_object([("value", nth.to_string().as_str()), ("type", code.as_str())])
			}
		}));
		let (end_mode, occurrences, end_date) = match self.end {
			RepeatEnd::Never => ("never", 1, self.start),
			RepeatEnd::AfterOccurrences(count) => ("after_n_occurrences", count, self.start),
			RepeatEnd::OnDate(date) => ("on_date", 1, date),
		};
		let mode = match self.weekend {
			Some(WeekendMove::After) => "after",
			_ => "before",
		};
		write_object([
			("start", string(&self.start.to_string()).as_str()),
			("interval", self.interval.to_string().as_str()),
			("frequency", string(frequency).as_str()),
			("patterns", patterns.as_str()),
			(
				"skipWeekend",
				if self.weekend.is_some() {
					"true"
				} else {
					"false"
				},
			),
			("weekendSolveMode", string(mode).as_str()),
			("endMode", string(end_mode).as_str()),
			("endOccurrences", occurrences.to_string().as_str()),
			("endDate", string(&end_date.to_string()).as_str()),
		])
	}

	/// Reads a RecurConfig. Shapes a bill can't show come back as `None`, and
	/// the bill is then shown read-only.
	pub fn from_json(value: &Value) -> Option<Repeat> {
		let config = value.as_object()?;
		let start = config
			.get("start")
			.and_then(Value::as_str)
			.and_then(js::strict_date)?
			.into();
		let frequency = match config.get("frequency")?.as_str()? {
			"daily" => Frequency::Daily,
			"weekly" => Frequency::Weekly,
			"monthly" => Frequency::Monthly,
			"yearly" => Frequency::Yearly,
			_ => return None,
		};
		let interval = match config.get("interval") {
			Some(value) if js::truthy(Some(value)) => u32::try_from(js::integer(value)?)
				.ok()
				.filter(|n| *n >= 1)?,
			_ => 1,
		};
		let mut patterns = Vec::new();
		if frequency == Frequency::Monthly {
			for pattern in config
				.get("patterns")
				.and_then(Value::as_array)
				.into_iter()
				.flatten()
			{
				let value = i8::try_from(pattern.get("value").and_then(js::integer)?).ok()?;
				patterns.push(match pattern.get("type")?.as_str()? {
					"day" => RepeatPattern::Day(value),
					code => RepeatPattern::Weekday(
						["SU", "MO", "TU", "WE", "TH", "FR", "SA"]
							.iter()
							.position(|c| *c == code)
							.and_then(|n| {
								Weekday::try_from(u8::try_from((n + 6) % 7).ok()?).ok()
							})?,
						value,
					),
				});
			}
		}
		let weekend = if js::truthy(config.get("skipWeekend")) {
			match config.get("weekendSolveMode")?.as_str()? {
				"before" => Some(WeekendMove::Before),
				"after" => Some(WeekendMove::After),
				_ => return None,
			}
		} else {
			None
		};
		let end = match config.get("endMode").and_then(Value::as_str) {
			None | Some("never") => RepeatEnd::Never,
			Some("after_n_occurrences") => RepeatEnd::AfterOccurrences(
				u32::try_from(js::integer(config.get("endOccurrences")?)?).ok()?,
			),
			Some("on_date") => {
				RepeatEnd::OnDate(js::strict_date(config.get("endDate")?.as_str()?)?.into())
			}
			Some(_) => return None,
		};
		Some(Repeat {
			start,
			interval,
			frequency,
			patterns,
			weekend,
			end,
		})
	}
}

impl BillDate {
	fn to_json(&self) -> String {
		match self {
			BillDate::Once(date) => string(&date.to_string()),
			BillDate::Repeat(repeat) => repeat.to_json(),
		}
	}
}

impl BillAmount {
	/// `getScheduledAmount`: the amount, or the rounded middle of a range.
	pub fn posted(self) -> Money {
		match self {
			BillAmount::Exact(amount) | BillAmount::About(amount) => amount,
			BillAmount::Between(low, high) => Money::from_minor(js::math_round(
				(low.minor() as f64 + high.minor() as f64) / 2.0,
			) as i64),
		}
	}

	fn op(self) -> &'static str {
		match self {
			BillAmount::Exact(_) => "is",
			BillAmount::About(_) => "isapprox",
			BillAmount::Between(..) => "isbetween",
		}
	}

	fn to_json(self) -> String {
		match self {
			BillAmount::Exact(amount) | BillAmount::About(amount) => amount.minor().to_string(),
			BillAmount::Between(num1, num2) => write_object([
				("num1", num1.minor().to_string().as_str()),
				("num2", num2.minor().to_string().as_str()),
			]),
		}
	}
}

impl Bill {
	/// R-BILL-4: a bill must make a schedule Actual reads exactly as Veritas
	/// does, so it passes Actual's own API checks, has a date to land on,
	/// and avoids the pattern mixes rschedule walks surprisingly.
	pub fn validate(&self, today: CivilDate) -> Result<(), CoreError> {
		let raw: Value = serde_json::from_str(&self.date.to_json())
			.map_err(|error| invalid(error.to_string()))?;
		validate_schedule_date(&raw).map_err(invalid)?;
		match &self.date {
			BillDate::Once(date) if !in_actuals_years(&date.to_string()) => {
				return Err(invalid("Choose a date from Jan 1, 1995 to Dec 31, 2099."));
			}
			BillDate::Once(_) => {}
			BillDate::Repeat(repeat) => {
				if !by_actuals_last_year(&repeat.start.to_string()) {
					return Err(invalid("Choose a start date on or before Dec 31, 2099."));
				}
				if let RepeatEnd::OnDate(end) = &repeat.end
					&& !in_actuals_years(&end.to_string())
				{
					return Err(invalid(
						"Choose an end date from Jan 1, 1995 to Dec 31, 2099.",
					));
				}
			}
		}
		// Actual's editor keeps a range's ends as typed
		// (`BetweenAmountInput`, `dc/components/util/AmountInput.tsx:246-273`)
		// and only orders them when it matches (`sortNumbers`,
		// `lc/server/rules/condition.ts:326-330`); it never swaps or refuses
		// them. Veritas orders a range by size, not sign, so a bill's range
		// reads as Actual's schedule list shows it, "$40 and $45" for
		// (-4000, -4500) (`SchedulesTable.tsx:79-88`).
		if let BillAmount::Between(low, high) = self.amount {
			if low == high {
				return Err(invalid("A range needs two different amounts."));
			}
			if low.minor().unsigned_abs() >= high.minor().unsigned_abs() {
				return Err(invalid("Put the smaller amount first."));
			}
		}
		if let BillDate::Repeat(repeat) = &self.date {
			if repeat.frequency != Frequency::Monthly && !repeat.patterns.is_empty() {
				return Err(invalid("Only monthly bills can repeat on chosen days."));
			}
			let mut weekdays = 0;
			let mut fifth = false;
			for pattern in &repeat.patterns {
				match *pattern {
					RepeatPattern::Day(day) if day == -1 || (1..=31).contains(&day) => {}
					RepeatPattern::Weekday(_, nth) if nth == -1 || (1..=5).contains(&nth) => {
						weekdays += 1;
						fifth |= nth == 5;
					}
					_ => {
						return Err(invalid(
							"Choose a day from 1 to 31 or the last day, and a week from 1 to 5 or the last week.",
						));
					}
				}
			}
			// docs/actual-format.md §6.3 finding 2: a fifth weekday spills into
			// the next month and makes Actual skip that month's other weekdays.
			if fifth && weekdays > 1 {
				return Err(invalid(
					"Choose a fifth weekday on its own, because Actual skips some dates when it's combined with other weekdays.",
				));
			}
		}
		let date = self.date_value()?;
		// What the schedule stores as its next date, and what Actual's
		// schedule run and Veritas's daily run post: weekend moves and both
		// kinds of end included, and the last date once the bill has ended.
		match next_date_from(&date, today) {
			Ok(Some(due)) if !in_actuals_years(&due.to_string()) => Err(invalid(format!(
				"This bill would fall due on {}, and a bill's dates have to be from Jan 1, 1995 to Dec 31, 2099.",
				due.naive().format("%b %-d, %Y")
			))),
			Ok(Some(_)) => Ok(()),
			Ok(None) => Err(invalid(
				"This bill never comes due, because it ends before its first date.",
			)),
			Err(error) => Err(invalid(format!(
				"This bill never comes due, because {error}."
			))),
		}
	}

	/// The first date on or after `today`, as `createSchedule` stores it.
	pub fn next_date(&self, today: CivilDate) -> Result<Option<CivilDate>, CoreError> {
		next_date_from(&self.date_value()?, today).map_err(|error| invalid(error.to_string()))
	}

	/// The dates the schedule editor previews for this date, up to `count`
	/// (`dc/hooks/useScheduleEdit.ts:305-332`): a one-time date when it is
	/// today or later, else nothing; a recurrence through
	/// `schedule/get-upcoming-dates` (`lc/server/schedules/app.ts:513-532`).
	/// `Invalid` where Actual shows "Invalid rule"
	/// (`dc/components/select/RecurringSchedulePicker.tsx:410-418`).
	pub fn upcoming_dates(
		&self,
		today: CivilDate,
		count: usize,
	) -> Result<Vec<CivilDate>, CoreError> {
		let invalid_rule = || invalid("We can't work out this bill's dates from its repeat.");
		let date = self.date_value().map_err(|_| invalid_rule())?;
		upcoming_dates(&date, today, count).map_err(|_| invalid_rule())
	}

	fn date_value(&self) -> Result<DateValue, CoreError> {
		let raw: Value = serde_json::from_str(&self.date.to_json())
			.map_err(|error| invalid(error.to_string()))?;
		parse_date_value(Op::IsApprox, Some(&raw)).map_err(|gap| invalid(format!("{gap:?}")))
	}

	fn id_json(id: Option<&str>) -> String {
		id.map_or_else(|| "null".to_owned(), string)
	}

	/// The editor's four conditions, in its order, with Actual's stored field names.
	fn conditions(&self) -> Vec<String> {
		let item = |op: &str, field: &str, value: String| {
			write_object([
				("op", string(op).as_str()),
				("field", string(field).as_str()),
				("value", value.as_str()),
			])
		};
		let mut conditions = vec![item(
			"is",
			"description",
			Self::id_json(self.payee.as_ref().map(PayeeId::as_str)),
		)];
		if let Some(account) = &self.account {
			conditions.push(item("is", "acct", string(account.as_str())));
		}
		conditions.push(item("isapprox", "date", self.date.to_json()));
		conditions.push(item(self.amount.op(), "amount", self.amount.to_json()));
		conditions
	}

	fn category_action(category: &CategoryId) -> String {
		write_object([
			("op", "\"set\""),
			("field", "\"category\""),
			("value", string(category.as_str()).as_str()),
			("type", "\"id\""),
		])
	}

	/// The rule `createSchedule` inserts for a new bill.
	pub fn new_rule(&self, schedule: &ScheduleId) -> ScheduleRule {
		let conditions_json = write_array(self.conditions());
		let mut actions = vec![write_object([
			("op", "\"link-schedule\""),
			("value", string(schedule.as_str()).as_str()),
		])];
		if let Some(category) = &self.category {
			actions.push(Self::category_action(category));
		}
		ScheduleRule {
			json_paths: json_paths(&conditions_json),
			conditions_json,
			actions_json: write_array(actions),
			clears_schedule_run: self.posts_transaction,
		}
	}

	/// Saving this bill over an existing schedule rule.
	pub fn edit_rule(&self, rule: &Rule, today: CivilDate) -> Result<EditedRule, CoreError> {
		let unreadable = || invalid("We can't read this bill's settings, so edit it in Actual.");
		let old: Vec<&str> = array_items(&rule.conditions_json).ok_or_else(unreadable)?;
		let old_values: Vec<Value> = old
			.iter()
			.map(|item| serde_json::from_str(item).unwrap_or(Value::Null))
			.collect();
		let slots = schedule_slots(&old_values);
		let fresh = self.conditions();
		let fresh_by_field = |field: Field| {
			fresh.iter().find(|item| {
				let value: Value = serde_json::from_str(item).unwrap_or(Value::Null);
				field_of(&value) == Some(field)
			})
		};

		let mut conditions: Vec<String> = old.iter().map(|item| (*item).to_owned()).collect();
		let mut added = Vec::new();
		for (field, slot) in [
			(Field::Payee, slots.payee),
			(Field::Account, slots.account),
			(Field::Amount, slots.amount),
			(Field::Date, slots.date),
		] {
			let replacement = match (field, slot) {
				(_, Some(index)) if self.slot_unchanged(field, &old_values[index]) => {
					Some(old[index].to_owned())
				}
				// The editor overwrites the amount condition outright.
				(Field::Amount, _) => fresh_by_field(Field::Amount).cloned(),
				(_, Some(index)) => {
					let value = self.field_value(field);
					with_member(old[index], "value", &value)
				}
				(_, None) => fresh_by_field(field).cloned(),
			};
			match (slot, replacement) {
				(Some(index), Some(item)) => conditions[index] = item,
				(None, Some(item)) => added.push(item),
				_ => {}
			}
		}
		conditions.extend(added);
		let conditions_json = write_array(conditions.iter().cloned());

		let new_values: Vec<Value> = conditions
			.iter()
			.map(|item| serde_json::from_str(item).unwrap_or(Value::Null))
			.collect();
		let actions_json = self.edit_actions(&rule.actions_json, &new_values);
		// `areScheduleConditionsEqual` (`schedules/app.ts:97-108`, v26.12.0)
		// ignores `type` and the field's spelling, `account` or `acct`.
		let changed = |field: Field| {
			let find = |values: &[Value]| {
				values
					.iter()
					.find(|value| field_of(value) == Some(field))
					.map(|value| {
						let mut value = without_type(value);
						if let Some(object) = value.as_object_mut() {
							object.remove("field");
						}
						value
					})
			};
			find(&old_values) != find(&new_values)
		};
		let reset_next_date = if changed(Field::Account) || changed(Field::Date) {
			Some(
				next_date_from(&self.date_value()?, today)
					.map_err(|error| invalid(error.to_string()))?,
			)
		} else {
			None
		};
		Ok(EditedRule {
			json_paths: json_paths(&conditions_json),
			conditions_json,
			actions_json,
			reset_next_date,
			clears_schedule_run: self.posts_transaction,
		})
	}

	/// The stored condition already says what the bill says, so its text is
	/// kept, along with members such as `weekendSolveMode` that don't apply.
	fn slot_unchanged(&self, field: Field, stored: &Value) -> bool {
		let value = &stored["value"];
		match field {
			Field::Date => stored_date(value).as_ref() == Some(&self.date),
			Field::Amount => {
				stored["op"] == self.amount.op()
					&& serde_json::from_str::<Value>(&self.amount.to_json())
						.ok()
						.as_ref() == Some(value)
			}
			_ => {
				serde_json::from_str::<Value>(&self.field_value(field))
					.ok()
					.as_ref() == Some(value)
			}
		}
	}

	fn field_value(&self, field: Field) -> String {
		match field {
			Field::Payee => Self::id_json(self.payee.as_ref().map(PayeeId::as_str)),
			Field::Account => Self::id_json(self.account.as_ref().map(AccountId::as_str)),
			Field::Date => self.date.to_json(),
			_ => self.amount.to_json(),
		}
	}

	/// `updateActions` keeps plain `set amount` actions equal to the scheduled
	/// amount; Veritas also keeps the bill's category in a plain `set category`.
	fn edit_actions(&self, actions_json: &str, conditions: &[Value]) -> Option<String> {
		let items = array_items(actions_json)?;
		let amount = schedule_slots(conditions)
			.amount
			.and_then(|index| scheduled_amount(conditions[index].get("value")));
		let mut changed = false;
		let mut has_category = false;
		let mut updated = Vec::new();
		for item in items {
			let value: Value = serde_json::from_str(item).unwrap_or(Value::Null);
			let plain = value["op"] == "set"
				&& !js::truthy(value.pointer("/options/template"))
				&& !js::truthy(value.pointer("/options/formula"));
			if plain
				&& value["field"] == "amount"
				&& let Some(amount) = amount
				&& value["value"] != amount
			{
				updated.push(with_member(item, "value", &amount.to_string())?);
				changed = true;
			} else if is_own_category(&value) && !has_category {
				has_category = true;
				match &self.category {
					Some(category) if value["value"] != category.as_str() => {
						updated.push(with_member(item, "value", &string(category.as_str()))?);
						changed = true;
					}
					Some(_) => updated.push(item.to_owned()),
					None => changed = true,
				}
			} else {
				updated.push(item.to_owned());
			}
		}
		if let (false, Some(category)) = (has_category, &self.category) {
			updated.push(Self::category_action(category));
			changed = true;
		}
		changed.then(|| write_array(updated))
	}
}

/// A date condition's value as the bill editor shows it.
fn stored_date(value: &Value) -> Option<BillDate> {
	match value {
		Value::String(text) => Some(BillDate::Once(js::strict_date(text)?.into())),
		config => Repeat::from_json(config).map(BillDate::Repeat),
	}
}

/// The `set category` that holds the bill's own category: not a template,
/// formula or split line. Actual's rule editor stores the actions it adds
/// with `options: {"splitIndex": 0}` (`RuleEditor.tsx:1213`), which is still
/// the transaction itself.
pub fn is_own_category(action: &Value) -> bool {
	action["op"] == "set"
		&& action["field"] == "category"
		&& !js::truthy(action.pointer("/options/template"))
		&& !js::truthy(action.pointer("/options/formula"))
		&& !js::truthy(action.pointer("/options/splitIndex"))
}

/// `getScheduledAmount`: the number, or the rounded middle of a range.
/// `None` for an amount that isn't whole cents, which Actual would post as
/// it is and Veritas can't hold.
pub fn scheduled_amount(value: Option<&Value>) -> Option<i64> {
	match value {
		None | Some(Value::Null) => Some(0),
		Some(Value::Number(number)) => js::integer(&Value::Number(number.clone())),
		Some(Value::Object(range)) => {
			let num1 = range.get("num1").and_then(Value::as_f64)?;
			let num2 = range.get("num2").and_then(Value::as_f64)?;
			let middle = js::math_round((num1 + num2) / 2.0);
			middle.is_finite().then_some(middle as i64)
		}
		_ => None,
	}
}

/// What Actual's schedule service posts for an `isapprox` or `isbetween`
/// bill: `postTransactionForSchedule` writes `getScheduledAmount(_amount)`
/// (`lc/server/schedules/app.ts:588-610`), the number itself for
/// `isapprox` and `Math.round` of the range's middle for `isbetween`
/// (`lc/shared/schedules.ts:356-369`). `None` for an exact bill, a missing
/// rule, or an amount Veritas can't read.
pub fn estimated_amount(schedule: &Schedule, budget: &BudgetData) -> Option<Money> {
	let rule = budget.rules.get(&schedule.rule)?;
	let conditions: Vec<Value> = serde_json::from_str(&rule.conditions_json).ok()?;
	let condition = &conditions[schedule_slots(&conditions).amount?];
	match condition["op"].as_str()? {
		"isapprox" | "isbetween" => scheduled_amount(condition.get("value")).map(Money::from_minor),
		_ => None,
	}
}

fn field_of(condition: &Value) -> Option<Field> {
	condition
		.get("field")
		.and_then(Value::as_str)
		.and_then(Field::from_stored)
}

fn without_type(condition: &Value) -> Value {
	let mut condition = condition.clone();
	if let Some(object) = condition.as_object_mut() {
		object.remove("type");
	}
	condition
}

#[derive(Clone, Copy, Debug, Default)]
pub struct ScheduleSlots {
	pub payee: Option<usize>,
	pub account: Option<usize>,
	pub amount: Option<usize>,
	pub date: Option<usize>,
}

/// `extractScheduleConds` (`lc/shared/schedules.ts:255-281`) as indexes.
pub fn schedule_slots(conditions: &[Value]) -> ScheduleSlots {
	let find = |field: Field, ops: &[&str]| {
		conditions.iter().position(|condition| {
			field_of(condition) == Some(field)
				&& condition["op"].as_str().is_some_and(|op| ops.contains(&op))
		})
	};
	ScheduleSlots {
		payee: find(Field::Payee, &["is"]),
		account: find(Field::Account, &["is"]),
		amount: find(Field::Amount, &["is", "isapprox", "isbetween"]),
		date: find(Field::Date, &["is", "isapprox"]),
	}
}

/// `onRuleUpdate`'s `schedules_json_paths` row for a rule's conditions.
pub fn json_paths(conditions_json: &str) -> JsonPaths {
	let values: Vec<Value> = serde_json::from_str(conditions_json).unwrap_or_default();
	let slots = schedule_slots(&values);
	let path = |slot: Option<usize>| slot.map(|index| format!("$[{index}]"));
	JsonPaths {
		payee: path(slots.payee),
		account: path(slots.account),
		amount: path(slots.amount),
		date: path(slots.date),
	}
}

/// The kind of a schedule's amount condition, `None` when it has none.
pub fn amount_kind(schedule: &Schedule, budget: &BudgetData) -> Option<AmountKind> {
	let rule = budget.rules.get(&schedule.rule)?;
	let conditions: Vec<Value> = serde_json::from_str(&rule.conditions_json).ok()?;
	match conditions[schedule_slots(&conditions).amount?]["op"].as_str()? {
		"isbetween" => Some(AmountKind::Between),
		"isapprox" => Some(AmountKind::About),
		_ => Some(AmountKind::Exact),
	}
}

/// Reads a schedule as a bill. `None` when its date or amount is a shape the
/// bill screen can't show; such a schedule is listed read-only.
pub fn bill_from_schedule(
	schedule: &Schedule,
	rule: &Rule,
	budget: &BudgetData,
) -> Option<BillView> {
	read_bill(schedule, Some(rule), budget).ok()
}

/// Reads a schedule as a bill, or says why the bill screen can't show it.
/// A tombstoned rule counts as missing.
pub fn read_bill(
	schedule: &Schedule,
	rule: Option<&Rule>,
	budget: &BudgetData,
) -> Result<BillView, NotABill> {
	let rule = rule
		.filter(|rule| !rule.tombstone)
		.ok_or(NotABill::MissingRule)?;
	let conditions: Vec<Value> =
		serde_json::from_str(&rule.conditions_json).map_err(|_| NotABill::UnreadableRule)?;
	let actions: Vec<Value> =
		serde_json::from_str(&rule.actions_json).map_err(|_| NotABill::UnreadableRule)?;
	let slots = schedule_slots(&conditions);
	let value = |slot: Option<usize>| slot.map(|index| &conditions[index]["value"]);
	// `v_schedules._payee` is `payee_mapping.targetId`: no row, no payee.
	let payee = value(slots.payee)
		.and_then(Value::as_str)
		.and_then(|id| budget.payee_mapping.get(&PayeeId::new(id)).cloned());
	let account = value(slots.account)
		.and_then(Value::as_str)
		.map(AccountId::new);
	let amount_slot = slots.amount.ok_or(NotABill::NoAmount)?;
	let amount_value = &conditions[amount_slot]["value"];
	let cents = |value: Option<&Value>| {
		value
			.and_then(js::integer)
			.map(Money::from_minor)
			.ok_or(NotABill::UnsupportedAmount)
	};
	let amount = match conditions[amount_slot]["op"].as_str() {
		// A range Actual saved larger amount first reads smaller first, so it
		// stays editable; Actual matches either order (`condition.ts:326-330`).
		Some("isbetween") => {
			let num1 = cents(amount_value.get("num1"))?;
			let num2 = cents(amount_value.get("num2"))?;
			if num1.minor().unsigned_abs() > num2.minor().unsigned_abs() {
				BillAmount::Between(num2, num1)
			} else {
				BillAmount::Between(num1, num2)
			}
		}
		Some("isapprox") => BillAmount::About(cents(Some(amount_value))?),
		_ => BillAmount::Exact(cents(Some(amount_value))?),
	};
	let date = match value(slots.date).ok_or(NotABill::NoDate)? {
		Value::String(text) => BillDate::Once(
			js::strict_date(text)
				.ok_or(NotABill::UnsupportedDate)?
				.into(),
		),
		config => BillDate::Repeat(Repeat::from_json(config).ok_or(NotABill::UnsupportedDate)?),
	};
	let mut category = None;
	let extra_conditions = conditions.len()
		!= [slots.payee, slots.account, slots.amount, slots.date]
			.iter()
			.flatten()
			.count();
	let mut extra_actions = false;
	for action in &actions {
		if action["op"] == "link-schedule" {
			continue;
		} else if is_own_category(action) && category.is_none() {
			category = action["value"].as_str().map(CategoryId::new);
		} else {
			extra_actions = true;
		}
	}
	Ok(BillView {
		id: schedule.id.clone(),
		bill: Bill {
			name: schedule.name.clone(),
			payee,
			account,
			amount,
			date,
			category,
			posts_transaction: schedule.posts_transaction,
		},
		completed: schedule.completed,
		next_date: schedule.next_date,
		custom_rule: extra_conditions || extra_actions,
		extra_conditions,
		extra_actions,
	})
}

/// The name Actual stores: trimmed, and empty becomes no name
/// (`normalizeScheduleName`, `app.ts:299-302`). Live names must be unique.
pub fn schedule_name(
	name: Option<&str>,
	schedule: Option<&ScheduleId>,
	budget: &BudgetData,
) -> Result<Option<String>, CoreError> {
	let Some(name) = name.map(str::trim).filter(|name| !name.is_empty()) else {
		return Ok(None);
	};
	let taken = budget.schedules.values().any(|other| {
		!other.tombstone && other.name.as_deref() == Some(name) && Some(&other.id) != schedule
	});
	if taken {
		return Err(invalid(format!(
			"Another bill is already called {}",
			veritas_domain::end_with_period(name)
		)));
	}
	Ok(Some(name.to_owned()))
}

#[cfg(test)]
mod tests {
	use veritas_domain::{BudgetType, ConditionsOp, RuleId, RuleStage};

	use super::*;

	fn day(text: &str) -> CivilDate {
		CivilDate::from(js::strict_date(text).unwrap())
	}

	fn rent() -> Bill {
		Bill {
			name: Some("Rent".into()),
			payee: Some(PayeeId::new("landlord")),
			account: Some(AccountId::new("checking")),
			amount: BillAmount::About(Money::from_minor(-150_000)),
			date: BillDate::Repeat(Repeat {
				start: day("2026-08-15"),
				interval: 1,
				frequency: Frequency::Monthly,
				patterns: Vec::new(),
				weekend: None,
				end: RepeatEnd::Never,
			}),
			category: Some(CategoryId::new("housing")),
			posts_transaction: true,
		}
	}

	fn stored(bill: &Bill, id: &str) -> (Schedule, Rule) {
		let text = bill.new_rule(&ScheduleId::new(id));
		let rule = Rule {
			id: RuleId::new(format!("rule-{id}")),
			stage: RuleStage::Default,
			conditions_op: ConditionsOp::And,
			conditions_json: text.conditions_json,
			actions_json: text.actions_json,
			tombstone: false,
		};
		let schedule = Schedule {
			id: ScheduleId::new(id),
			name: bill.name.clone(),
			rule: rule.id.clone(),
			posts_transaction: bill.posts_transaction,
			completed: false,
			next_date: None,
			tombstone: false,
		};
		(schedule, rule)
	}

	#[test]
	fn a_new_rule_is_written_like_the_schedule_editor() {
		let text = rent().new_rule(&ScheduleId::new("s1"));
		assert_eq!(
			text.conditions_json,
			r#"[{"op":"is","field":"description","value":"landlord"},{"op":"is","field":"acct","value":"checking"},{"op":"isapprox","field":"date","value":{"start":"2026-08-15","interval":1,"frequency":"monthly","patterns":[],"skipWeekend":false,"weekendSolveMode":"before","endMode":"never","endOccurrences":1,"endDate":"2026-08-15"}},{"op":"isapprox","field":"amount","value":-150000}]"#
		);
		assert_eq!(
			text.actions_json,
			r#"[{"op":"link-schedule","value":"s1"},{"op":"set","field":"category","value":"housing","type":"id"}]"#
		);
		assert_eq!(
			text.json_paths,
			JsonPaths {
				payee: Some("$[0]".into()),
				account: Some("$[1]".into()),
				amount: Some("$[3]".into()),
				date: Some("$[2]".into())
			}
		);
		let mut no_account = rent();
		no_account.account = None;
		no_account.payee = None;
		let text = no_account.new_rule(&ScheduleId::new("s2"));
		assert!(text.conditions_json.starts_with(
			r#"[{"op":"is","field":"description","value":null},{"op":"isapprox","field":"date""#
		));
		assert_eq!(text.json_paths.account, None);
	}

	#[test]
	fn bills_round_trip_through_the_schedule_rule() {
		let budget = BudgetData::empty(BudgetType::Envelope);
		let mut bills = vec![rent()];
		let mut paycheck = rent();
		paycheck.amount = BillAmount::Exact(Money::from_minor(310_000));
		paycheck.category = None;
		paycheck.date = BillDate::Repeat(Repeat {
			start: day("2026-01-01"),
			interval: 2,
			frequency: Frequency::Monthly,
			patterns: vec![
				RepeatPattern::Day(1),
				RepeatPattern::Day(-1),
				RepeatPattern::Weekday(Weekday::Fri, 2),
			],
			weekend: Some(WeekendMove::Before),
			end: RepeatEnd::AfterOccurrences(24),
		});
		bills.push(paycheck);
		let mut gym = rent();
		gym.amount = BillAmount::Between(Money::from_minor(-4000), Money::from_minor(-5000));
		gym.date = BillDate::Once(day("2026-12-05"));
		bills.push(gym);
		for bill in bills {
			let (schedule, rule) = stored(&bill, "s");
			let view = bill_from_schedule(&schedule, &rule, &budget).unwrap();
			assert_eq!(
				view.bill.payee, None,
				"an unknown payee id has no _payee, as in v_schedules"
			);
			assert_eq!(
				Bill {
					payee: bill.payee.clone(),
					..view.bill
				},
				bill
			);
			assert!(!view.custom_rule);
		}
	}

	#[test]
	fn an_edit_rewrites_only_the_schedule_conditions() {
		// A rule customised in Actual: a type key, an extra condition and a
		// template action, all of which must survive.
		let rule = Rule {
			id: RuleId::new("r"),
			stage: RuleStage::Default,
			conditions_op: ConditionsOp::And,
			conditions_json: r#"[{"op":"is","field":"description","value":"landlord","type":"id"},{"op":"contains","field":"notes","value":"rent"},{"op":"isapprox","field":"date","value":{"start":"2026-08-15","frequency":"monthly"}},{"op":"is","field":"amount","value":-100}]"#.into(),
			actions_json: r#"[{"op":"link-schedule","value":"s"},{"op":"set","field":"amount","value":-100},{"op":"set","field":"notes","value":"","options":{"template":"{{payee}}"}}]"#.into(),
			tombstone: false,
		};
		let mut bill = rent();
		bill.category = None;
		bill.payee = Some(PayeeId::new("new-landlord"));
		let edited = bill.edit_rule(&rule, day("2026-11-09")).unwrap();
		let items = array_items(&edited.conditions_json).unwrap();
		assert_eq!(
			items[0],
			r#"{"op":"is","field":"description","value":"new-landlord","type":"id"}"#
		);
		assert_eq!(
			items[1],
			r#"{"op":"contains","field":"notes","value":"rent"}"#
		);
		assert_eq!(
			items[3],
			r#"{"op":"isapprox","field":"amount","value":-150000}"#
		);
		assert_eq!(
			items[4], r#"{"op":"is","field":"acct","value":"checking"}"#,
			"a missing condition is appended"
		);
		assert_eq!(
			edited.actions_json.as_deref(),
			Some(
				r#"[{"op":"link-schedule","value":"s"},{"op":"set","field":"amount","value":-150000},{"op":"set","field":"notes","value":"","options":{"template":"{{payee}}"}}]"#
			)
		);
		assert_eq!(edited.json_paths.account.as_deref(), Some("$[4]"));
		// The account and date changed, so Actual resets the next date from today.
		assert_eq!(edited.reset_next_date, Some(Some(day("2026-11-15"))));
		let budget = BudgetData::empty(BudgetType::Envelope);
		let (schedule, _) = stored(&rent(), "s");
		let view = bill_from_schedule(&schedule, &rule, &budget).unwrap();
		assert!(view.custom_rule);
	}

	#[test]
	fn a_skipped_date_survives_an_edit_whatever_the_account_field_is_called() {
		// preserve-skipped-schedule-date (Actual 26.12): a rule written with
		// the public `account` name and no `type` keeps its next date when
		// only the amount changes, and resets it when the account changes.
		let rule = Rule {
			id: RuleId::new("r"),
			stage: RuleStage::Default,
			conditions_op: ConditionsOp::And,
			conditions_json: r#"[{"op":"is","field":"description","value":"landlord"},{"op":"is","field":"account","value":"checking"},{"op":"isapprox","field":"date","value":{"start":"2026-08-15","interval":1,"frequency":"monthly","patterns":[],"skipWeekend":false,"weekendSolveMode":"before","endMode":"never","endOccurrences":1,"endDate":"2026-08-15"}},{"op":"isapprox","field":"amount","value":-150000}]"#.into(),
			actions_json: r#"[{"op":"link-schedule","value":"s"}]"#.into(),
			tombstone: false,
		};
		let mut cheaper = rent();
		cheaper.amount = BillAmount::About(Money::from_minor(-140_000));
		let edited = cheaper.edit_rule(&rule, day("2026-11-09")).unwrap();
		assert_eq!(edited.reset_next_date, None);
		let items = array_items(&edited.conditions_json).unwrap();
		assert_eq!(
			items[1], r#"{"op":"is","field":"account","value":"checking"}"#,
			"the stored spelling is kept"
		);

		let mut moved = rent();
		moved.account = Some(AccountId::new("savings"));
		let edited = moved.edit_rule(&rule, day("2026-11-09")).unwrap();
		assert!(edited.reset_next_date.is_some());
	}

	#[test]
	fn an_edit_that_keeps_the_date_and_account_keeps_the_next_date() {
		let (_, rule) = stored(&rent(), "s");
		let mut cheaper = rent();
		cheaper.amount = BillAmount::About(Money::from_minor(-140_000));
		let edited = cheaper.edit_rule(&rule, day("2026-11-09")).unwrap();
		assert_eq!(edited.reset_next_date, None);
		assert_eq!(edited.actions_json, None);
		assert!(
			edited.clears_schedule_run,
			"saving an auto-post bill lets the service run again today"
		);
		let mut manual = cheaper.clone();
		manual.posts_transaction = false;
		assert!(
			!manual
				.edit_rule(&rule, day("2026-11-09"))
				.unwrap()
				.clears_schedule_run
		);
		assert!(rent().new_rule(&ScheduleId::new("s")).clears_schedule_run);
	}

	#[test]
	fn a_bills_own_dates_keep_to_actuals_range_except_a_repeats_start() {
		let today = day("2026-11-09");
		let once = |text: &str| {
			let mut bill = rent();
			bill.date = BillDate::Once(day(text));
			bill.validate(today)
		};
		assert!(once("2026-11-01").is_ok());
		assert!(once("1995-01-01").is_ok());
		assert!(once("2099-12-31").is_ok());
		for text in ["1990-05-01", "1994-12-31", "2100-01-01"] {
			assert!(
				matches!(once(text), Err(CoreError::Invalid(message)) if message == "Choose a date from Jan 1, 1995 to Dec 31, 2099."),
				"{text}"
			);
		}
		let repeat = |start: &str, end: RepeatEnd| {
			let mut bill = rent();
			if let BillDate::Repeat(repeat) = &mut bill.date {
				repeat.start = day(start);
				repeat.end = end;
			}
			bill.validate(today)
		};
		assert!(
			repeat("1992-03-01", RepeatEnd::Never).is_ok(),
			"a loan from 1992"
		);
		assert!(repeat("1992-03-01", RepeatEnd::OnDate(day("2099-12-31"))).is_ok());
		assert!(repeat("2100-01-01", RepeatEnd::Never).is_err());
		assert!(repeat("1989-01-15", RepeatEnd::OnDate(day("1990-06-15"))).is_err());
		assert!(repeat("2026-01-01", RepeatEnd::OnDate(day("2100-01-01"))).is_err());
	}

	#[test]
	fn a_repeat_is_refused_when_the_day_it_falls_due_is_outside_actuals_range() {
		let today = day("2026-11-09");
		let due = |start: &str, weekend: Option<WeekendMove>, end: RepeatEnd| {
			let mut bill = rent();
			bill.date = BillDate::Repeat(Repeat {
				start: day(start),
				interval: 1,
				frequency: Frequency::Monthly,
				patterns: Vec::new(),
				weekend,
				end,
			});
			bill.validate(today)
		};
		let falls_due = |text: &str| {
			format!(
				"This bill would fall due on {text}, and a bill's dates have to be from Jan 1, 1995 to Dec 31, 2099."
			)
		};
		assert!(due("1992-01-15", None, RepeatEnd::Never).is_ok());
		assert!(matches!(
			due("1992-01-15", None, RepeatEnd::AfterOccurrences(5)),
			Err(CoreError::Invalid(message)) if message == falls_due("May 15, 1992")
		));
		assert!(matches!(
			due("1995-01-01", Some(WeekendMove::Before), RepeatEnd::AfterOccurrences(1)),
			Err(CoreError::Invalid(message)) if message == falls_due("Dec 30, 1994")
		));
		assert!(matches!(
			due("1994-11-01", Some(WeekendMove::Before), RepeatEnd::OnDate(day("1995-01-01"))),
			Err(CoreError::Invalid(message)) if message == falls_due("Dec 30, 1994")
		));
		assert!(
			due(
				"1995-01-01",
				Some(WeekendMove::After),
				RepeatEnd::AfterOccurrences(1)
			)
			.is_ok()
		);
		assert!(due("1992-01-15", None, RepeatEnd::AfterOccurrences(500)).is_ok());
	}

	#[test]
	fn validation_refuses_what_actual_would_misread() {
		let today = day("2026-11-09");
		assert!(rent().validate(today).is_ok());
		let with = |change: &dyn Fn(&mut Repeat)| {
			let mut bill = rent();
			if let BillDate::Repeat(repeat) = &mut bill.date {
				change(repeat);
			}
			bill.validate(today)
		};
		assert!(with(&|r| r.interval = 0).is_err());
		let range = |low: i64, high: i64| {
			let mut bill = rent();
			bill.amount = BillAmount::Between(Money::from_minor(low), Money::from_minor(high));
			bill.validate(today)
		};
		assert!(range(-4_000, -6_000).is_ok(), "by size, not sign");
		assert!(range(1_000, 2_000).is_ok());
		assert!(range(-100, 100).is_err(), "neither is smaller");
		assert!(matches!(
			range(-6_000, -4_000),
			Err(CoreError::Invalid(message)) if message == "Put the smaller amount first."
		));
		assert!(range(-4_000, -4_000).is_err());
		assert!(with(&|r| r.end = RepeatEnd::AfterOccurrences(0)).is_err());
		assert!(with(&|r| r.patterns = vec![RepeatPattern::Day(32)]).is_err());
		assert!(with(&|r| r.patterns = vec![RepeatPattern::Weekday(Weekday::Mon, 6)]).is_err());
		assert!(
			with(&|r| r.patterns = vec![
				RepeatPattern::Weekday(Weekday::Fri, 5),
				RepeatPattern::Weekday(Weekday::Tue, 1)
			])
			.is_err()
		);
		assert!(
			with(&|r| r.patterns = vec![
				RepeatPattern::Weekday(Weekday::Fri, 5),
				RepeatPattern::Day(3)
			])
			.is_ok()
		);
		assert!(with(&|r| r.end = RepeatEnd::OnDate(day("2026-01-01"))).is_err());
		assert!(
			with(&|r| {
				r.frequency = Frequency::Weekly;
				r.patterns = vec![RepeatPattern::Day(3)];
			})
			.is_err()
		);
		assert!(
			with(&|r| {
				r.interval = 12;
				r.start = day("2026-04-30");
				r.patterns = vec![RepeatPattern::Day(31)];
			})
			.is_err()
		);
	}

	#[test]
	fn a_schedule_the_bill_screen_cant_show_says_why() {
		let budget = BudgetData::empty(BudgetType::Envelope);
		let (schedule, rule) = stored(&rent(), "s");
		let with = |conditions: &str, actions: &str| Rule {
			conditions_json: conditions.into(),
			actions_json: actions.into(),
			..rule.clone()
		};
		let date = r#"{"op":"isapprox","field":"date","value":"2026-12-01"}"#;
		let amount = r#"{"op":"is","field":"amount","value":-100}"#;
		let reason = |rule: Option<&Rule>| read_bill(&schedule, rule, &budget).err();
		assert_eq!(reason(None), Some(NotABill::MissingRule));
		let gone = Rule {
			tombstone: true,
			..rule.clone()
		};
		assert_eq!(reason(Some(&gone)), Some(NotABill::MissingRule));
		assert_eq!(
			reason(Some(&with("{", "[]"))),
			Some(NotABill::UnreadableRule)
		);
		assert_eq!(
			reason(Some(&with(&format!("[{date}]"), "[]"))),
			Some(NotABill::NoAmount)
		);
		assert_eq!(
			reason(Some(&with(
				&format!(r#"[{date},{{"op":"is","field":"amount","value":-12.5}}]"#),
				"[]"
			))),
			Some(NotABill::UnsupportedAmount)
		);
		assert_eq!(
			reason(Some(&with(&format!("[{amount}]"), "[]"))),
			Some(NotABill::NoDate)
		);
		assert_eq!(
			reason(Some(&with(
				&format!(
					r#"[{amount},{{"op":"isapprox","field":"date","value":{{"start":"2026-12-01","frequency":"hourly"}}}}]"#
				),
				"[]"
			))),
			Some(NotABill::UnsupportedDate)
		);
		let custom = read_bill(
			&schedule,
			Some(&with(
				&format!(r#"[{amount},{date},{{"op":"contains","field":"notes","value":"x"}}]"#),
				r#"[{"op":"set","field":"notes","value":"rent"}]"#,
			)),
			&budget,
		)
		.unwrap();
		assert!(custom.custom_rule && custom.extra_conditions && custom.extra_actions);
	}

	#[test]
	fn names_are_trimmed_and_unique() {
		let mut budget = BudgetData::empty(BudgetType::Envelope);
		let (schedule, _) = stored(&rent(), "s");
		budget.schedules.insert(schedule.id.clone(), schedule);
		assert_eq!(schedule_name(Some("  "), None, &budget).unwrap(), None);
		assert!(schedule_name(Some(" Rent "), None, &budget).is_err());
		assert_eq!(
			schedule_name(Some(" Rent "), Some(&ScheduleId::new("s")), &budget)
				.unwrap()
				.as_deref(),
			Some("Rent")
		);
		assert!(matches!(
			schedule_name(Some("Rent"), None, &budget),
			Err(CoreError::Invalid(message)) if message == "Another bill is already called Rent."
		));
		let mut acme = budget.schedules[&ScheduleId::new("s")].clone();
		acme.id = ScheduleId::new("acme");
		acme.name = Some("Acme Inc.".to_owned());
		budget.schedules.insert(acme.id.clone(), acme);
		assert!(matches!(
			schedule_name(Some("Acme Inc."), None, &budget),
			Err(CoreError::Invalid(message)) if message == "Another bill is already called Acme Inc."
		));
	}

	#[test]
	fn scheduled_amount_rounds_ranges_like_math_round() {
		assert_eq!(
			scheduled_amount(Some(&serde_json::json!({"num1": -1000, "num2": -2001}))),
			Some(-1500)
		);
		assert_eq!(
			scheduled_amount(Some(&serde_json::json!(-6999))),
			Some(-6999)
		);
		assert_eq!(scheduled_amount(None), Some(0));
		assert_eq!(
			scheduled_amount(Some(&serde_json::json!(-12.5))),
			None,
			"never truncated"
		);
	}
}
