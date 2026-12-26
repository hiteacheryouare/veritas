//! The one sentence a card leads with (PROP-9.1 to PROP-9.3): what approving
//! does, built from the resolved change and the figures the card read. A
//! change that can't be computed is restated from what was asked, with no
//! before or after figure (PROP-9.4).

use veritas_bridge::names::name_key;
use veritas_bridge::proposal::{
	DateChange, Endpoint, Op, Ref, ResolvedOp, ResolvedRuleValue, RuleActionField, RuleField,
	RuleOp, RuleValue, Vocabulary,
};
use veritas_domain::{
	AccountId, BudgetData, CategoryId, CivilDate, PayeeId, SplitRole, Transaction, TransactionId,
	TransactionKind, YearMonth,
};
use veritas_reports::{ClassifiedRow, Decision};
use veritas_session::csv_import::money_text;

/// How many conditions, actions or listed values are named before the rest
/// are counted.
const NAMED: usize = 2;
const TO_BUDGET: &str = "To Budget";
pub(super) const UNREADABLE: &str = "The AI app asked for a change we can't read.";
const LOST_ENVELOPE: &str = "an envelope we couldn't find";
const LOST_GOAL: &str = "a goal we couldn't find";
const LOST_PAYEE: &str = "a payee we couldn't find";
const LOST_ACCOUNT: &str = "an account we couldn't find";
const LOST_TRANSACTION: &str = "a transaction";

/// PROP-9.6: how a transaction counts, never as a classification kind.
pub(super) fn counts_as(row: &ClassifiedRow) -> &'static str {
	match row.kind() {
		TransactionKind::Income => "income",
		TransactionKind::Expense => "spending",
		TransactionKind::DebtPrincipal => "debt paydown",
		TransactionKind::SavingsContribution => "savings",
		TransactionKind::InternalTransfer if row.decision == Decision::UncategorizedTransfer => {
			"not counted in spending, debt paydown or savings until it has an envelope"
		}
		TransactionKind::InternalTransfer => "a transfer between your own accounts",
		TransactionKind::StartingBalance => "a starting balance",
		TransactionKind::Adjustment => "a balance adjustment",
	}
}

/// What changed in how a transaction counts and where it was filed.
pub(super) struct Filing<'a> {
	pub old_category: Option<&'a str>,
	/// Set only when it changes (PROP-5.4).
	pub now_counts_as: Option<&'static str>,
}

/// A goal as it is before a change to it.
pub(super) struct GoalBefore<'a> {
	pub name: &'a str,
	pub target: i64,
	pub target_date: Option<CivilDate>,
}

pub(super) struct Writer<'a> {
	pub data: &'a BudgetData,
	pub today: CivilDate,
}

impl Writer<'_> {
	fn money(&self, minor: i64) -> String {
		money_text(self.data, minor)
	}

	/// "February", or "February 2028" when it isn't this year.
	pub fn month(&self, month: YearMonth) -> String {
		let full = veritas_forecast::month_name(month);
		if month.year() == self.today.year() {
			full.split(' ').next().unwrap_or(&full).to_owned()
		} else {
			full
		}
	}

	/// "June 1", or "June 1, 2028" when it isn't this year.
	pub fn day(&self, date: CivilDate) -> String {
		let full = veritas_forecast::month_name(date.year_month());
		let month = full.split(' ').next().unwrap_or(&full);
		if date.year() == self.today.year() {
			format!("{month} {}", date.day())
		} else {
			format!("{month} {}, {}", date.day(), date.year())
		}
	}

	/// The envelope's name, with its group when another envelope shares it.
	pub fn envelope(&self, id: &str) -> String {
		let Some(category) = self.data.categories.get(&CategoryId::new(id)) else {
			return LOST_ENVELOPE.to_owned();
		};
		let shared = self.data.categories.values().any(|other| {
			!other.tombstone && other.id != category.id && other.name == category.name
		});
		match self.data.category_groups.get(&category.group) {
			Some(group) if shared => format!("{} ({})", category.name, group.name),
			_ => category.name.clone(),
		}
	}

	fn end(&self, id: Option<&str>) -> String {
		id.map_or_else(|| TO_BUDGET.to_owned(), |id| self.envelope(id))
	}

	fn account(&self, id: &str) -> String {
		self.data
			.accounts
			.get(&AccountId::new(id))
			.map_or_else(|| LOST_ACCOUNT.to_owned(), |account| account.name.clone())
	}

	/// The payee as the register shows it: a transfer's is the other account.
	pub fn payee(&self, id: &PayeeId) -> Option<String> {
		let payee = self.data.payees.get(id)?;
		match &payee.transfer_account {
			Some(account) => Some(self.account(account.as_str())),
			None => Some(payee.name.clone()).filter(|name| !name.is_empty()),
		}
	}

	pub fn row_payee(&self, row: &Transaction) -> Option<String> {
		let own = row.payee.as_ref().and_then(|id| self.payee(id));
		own.or_else(|| {
			let SplitRole::Child { parent } = &row.split else {
				return None;
			};
			let parent = self.data.transactions.get(parent)?;
			self.payee(parent.payee.as_ref()?)
		})
	}

	/// "the $40.00 payment to Corner Market on February 10".
	fn transaction(&self, id: &str) -> String {
		let Some(row) = self.data.transactions.get(&TransactionId::new(id)) else {
			return LOST_TRANSACTION.to_owned();
		};
		let amount = self.money(row.amount.minor().saturating_abs());
		let line = if matches!(row.split, SplitRole::Child { .. }) {
			" line of the split"
		} else {
			""
		};
		let out = row.amount.minor() < 0;
		let what = if out { "payment" } else { "deposit" };
		let who = self.row_payee(row).map_or_else(String::new, |name| {
			format!(" {} {name}", if out { "to" } else { "from" })
		});
		format!("the {amount}{line} {what}{who} on {}", self.day(row.date))
	}

	/// PROP-9.3, for a change the card could compute.
	pub fn ready(
		&self,
		op: &ResolvedOp,
		budgeted_before: Option<i64>,
		goal: Option<&GoalBefore<'_>>,
		filing: &Filing<'_>,
	) -> String {
		match op {
			ResolvedOp::BudgetSet {
				month,
				category_id,
				amount,
			} => {
				let (envelope, month, after) = (
					self.envelope(category_id),
					self.month(*month),
					self.money(*amount),
				);
				match budgeted_before {
					Some(before) if before == *amount => {
						format!(
							"The {month} budget for {envelope} is already {after}, so approving this changes nothing."
						)
					}
					Some(before) => format!(
						"{} the {month} budget for {envelope} from {} to {after}.",
						direction(before, *amount),
						self.money(before)
					),
					None => set_budget(&envelope, &month, &after),
				}
			}
			ResolvedOp::BudgetMove {
				month,
				from,
				to,
				amount,
			} => move_budget(
				&self.money(*amount),
				&self.end(from.as_deref()),
				&self.end(to.as_deref()),
				&self.month(*month),
			),
			ResolvedOp::GoalCreate {
				name,
				target,
				target_date,
			} => self.add_goal(name, *target, *target_date),
			ResolvedOp::GoalUpdate {
				target,
				target_date,
				..
			} => match goal {
				Some(goal) => self.change_goal(goal, *target, *target_date),
				None => format!("Change the target for {LOST_GOAL}."),
			},
			ResolvedOp::RuleCreate {
				all,
				conditions,
				actions,
			} => {
				let conditions = conditions
					.iter()
					.map(|c| condition(c.field, c.op, &self.resolved_values(c.field, &c.value)))
					.collect();
				let actions = actions
					.iter()
					.enumerate()
					.map(|(at, a)| action(at, a.field, &self.resolved_action(a.field, &a.value)))
					.collect();
				rule(*all, conditions, actions)
			}
			ResolvedOp::TransactionCategorize {
				transaction_id,
				category_id,
			} => {
				let (row, envelope) =
					(self.transaction(transaction_id), self.envelope(category_id));
				let change = match filing.old_category {
					Some(old) if old == category_id => {
						return format!(
							"{} is already in {}, so approving this changes nothing.",
							capitalized(&row),
							the_envelope(&envelope)
						);
					}
					Some(old) => format!(
						"Change the envelope for {row} from {} to {envelope}",
						self.envelope(old)
					),
					None => format!("Put {row} in {}", the_envelope(&envelope)),
				};
				match filing.now_counts_as {
					Some(counts) => format!("{change}, so it will count as {counts}."),
					None => format!("{change}."),
				}
			}
		}
	}

	/// What a refused, unsettled or decided change asked for.
	pub fn asked(&self, op: &Op, words: &Vocabulary) -> String {
		match op {
			Op::BudgetSet {
				month,
				category,
				amount,
				..
			} => set_budget(
				&self.asked_envelope(category, words),
				&self.month(*month),
				&self.money(amount.cents),
			),
			Op::BudgetMove {
				month,
				from,
				to,
				amount,
				..
			} => {
				let end = |end: &Endpoint| match end {
					Endpoint::ToBudget => TO_BUDGET.to_owned(),
					Endpoint::Category(reference) => self.asked_envelope(reference, words),
				};
				move_budget(
					&self.money(amount.cents),
					&end(from),
					&end(to),
					&self.month(*month),
				)
			}
			Op::GoalCreate {
				name,
				target,
				target_date,
			} => self.add_goal(name, target.cents, *target_date),
			Op::GoalUpdate {
				goal,
				target,
				target_date,
				..
			} => {
				let goal = named(
					goal,
					words
						.goals
						.iter()
						.map(|entry| (entry.id.as_str(), entry.name.as_str())),
					LOST_GOAL,
				);
				let target = target.as_ref().map(|target| {
					format!(
						"Change the target for {goal} to {}",
						self.money(target.cents)
					)
				});
				match (target, target_date) {
					(Some(target), DateChange::Keep) => format!("{target}."),
					(Some(target), DateChange::Clear) => {
						format!("{target} and remove its target date.")
					}
					(Some(target), DateChange::Set(date)) => {
						format!("{target} and its target date to {}.", self.day(*date))
					}
					(None, DateChange::Set(date)) => {
						format!("Change the target date for {goal} to {}.", self.day(*date))
					}
					(None, DateChange::Clear | DateChange::Keep) => {
						format!("Remove the target date from {goal}.")
					}
				}
			}
			Op::RuleCreate {
				all,
				conditions,
				actions,
			} => {
				let conditions = conditions
					.iter()
					.map(|c| condition(c.field, c.op, &self.asked_values(c.field, &c.value, words)))
					.collect();
				let actions = actions
					.iter()
					.enumerate()
					.map(|(at, a)| {
						action(at, a.field, &self.asked_action(a.field, &a.value, words))
					})
					.collect();
				rule(*all, conditions, actions)
			}
			Op::TransactionCategorize {
				transaction,
				category,
				..
			} => format!(
				"Put {} in {}.",
				self.transaction(transaction),
				the_envelope(&self.asked_envelope(category, words))
			),
		}
	}

	fn add_goal(&self, name: &str, target: i64, date: Option<CivilDate>) -> String {
		let target = self.money(target);
		match date {
			Some(date) => format!(
				"Add a goal called {name}, with a target of {target} by {}.",
				self.day(date)
			),
			None => format!(
				"Add a goal called {name}, with a target of {target} and no date to reach it by."
			),
		}
	}

	fn change_goal(&self, goal: &GoalBefore<'_>, target: i64, date: Option<CivilDate>) -> String {
		let name = goal.name;
		let target_part = (target != goal.target).then(|| {
			format!(
				"{} the target for {name} from {} to {}",
				direction(goal.target, target),
				self.money(goal.target),
				self.money(target)
			)
		});
		let whose = if target_part.is_some() {
			"its target date".to_owned()
		} else {
			format!("the target date for {name}")
		};
		let date_part = match (goal.target_date, date) {
			(before, after) if before == after => None,
			(Some(before), Some(after)) => Some(format!(
				"change {whose} from {} to {}",
				self.day(before),
				self.day(after)
			)),
			(None, Some(after)) => Some(format!("set {whose} to {}", self.day(after))),
			(Some(before), None) if target_part.is_some() => {
				Some(format!("remove its {} target date", self.day(before)))
			}
			(Some(before), None) => Some(format!(
				"remove the {} target date from {name}",
				self.day(before)
			)),
			(None, None) => None,
		};
		match (target_part, date_part) {
			(Some(target), Some(date)) => format!("{target} and {date}."),
			(Some(only), None) => format!("{only}."),
			(None, Some(only)) => format!("{}.", capitalized(&only)),
			(None, None) => format!(
				"{name} already has this target and date, so approving this changes nothing."
			),
		}
	}

	fn asked_envelope(&self, reference: &Ref, words: &Vocabulary) -> String {
		if let Some(id) = &reference.id
			&& words.categories.iter().any(|entry| &entry.id == id)
		{
			return self.envelope(id);
		}
		named(
			reference,
			words
				.categories
				.iter()
				.map(|entry| (entry.id.as_str(), entry.name.as_str())),
			LOST_ENVELOPE,
		)
	}

	fn asked_ref(&self, field: RuleField, reference: &Ref, words: &Vocabulary) -> String {
		if field == RuleField::Account {
			named(
				reference,
				words
					.accounts
					.iter()
					.map(|entry| (entry.id.as_str(), entry.name.as_str())),
				LOST_ACCOUNT,
			)
		} else {
			self.asked_payee(reference, words)
		}
	}

	fn asked_payee(&self, reference: &Ref, words: &Vocabulary) -> String {
		if let Some(name) = reference
			.id
			.as_deref()
			.and_then(|id| self.payee(&PayeeId::new(id)))
		{
			return name;
		}
		named(
			reference,
			words
				.payees
				.iter()
				.map(|entry| (entry.id.as_str(), entry.name.as_str())),
			LOST_PAYEE,
		)
	}

	fn asked_values(&self, field: RuleField, value: &RuleValue, words: &Vocabulary) -> Vec<String> {
		match value {
			RuleValue::Ref(reference) => vec![self.asked_ref(field, reference, words)],
			RuleValue::Refs(list) => list
				.iter()
				.map(|reference| self.asked_ref(field, reference, words))
				.collect(),
			RuleValue::Text(text) => vec![quoted(text)],
			RuleValue::Texts(texts) => texts.iter().map(|text| quoted(text)).collect(),
			RuleValue::Amount(amount) => vec![self.money(amount.cents)],
			RuleValue::Between(low, high) => vec![self.money(low.cents), self.money(high.cents)],
		}
	}

	fn asked_action(
		&self,
		field: RuleActionField,
		value: &RuleValue,
		words: &Vocabulary,
	) -> String {
		match (field, value) {
			(RuleActionField::Category, RuleValue::Ref(reference)) => {
				self.asked_envelope(reference, words)
			}
			(_, value) => self.asked_values(RuleField::Payee, value, words).join(", "),
		}
	}

	fn id_name(&self, field: RuleField, id: &str) -> String {
		if field == RuleField::Account {
			self.account(id)
		} else {
			self.payee(&PayeeId::new(id))
				.unwrap_or_else(|| LOST_PAYEE.to_owned())
		}
	}

	fn resolved_values(&self, field: RuleField, value: &ResolvedRuleValue) -> Vec<String> {
		match value {
			ResolvedRuleValue::Id(id) => vec![self.id_name(field, id)],
			ResolvedRuleValue::Ids(ids) => ids.iter().map(|id| self.id_name(field, id)).collect(),
			ResolvedRuleValue::Text(text) => vec![quoted(text)],
			ResolvedRuleValue::Texts(texts) => texts.iter().map(|text| quoted(text)).collect(),
			ResolvedRuleValue::Amount(amount) => vec![self.money(*amount)],
			ResolvedRuleValue::Between(low, high) => vec![self.money(*low), self.money(*high)],
		}
	}

	fn resolved_action(&self, field: RuleActionField, value: &ResolvedRuleValue) -> String {
		match (field, value) {
			(RuleActionField::Category, ResolvedRuleValue::Id(id)) => self.envelope(id),
			(_, value) => self.resolved_values(RuleField::Payee, value).join(", "),
		}
	}
}

fn set_budget(envelope: &str, month: &str, amount: &str) -> String {
	format!("Set the {month} budget for {envelope} to {amount}.")
}

fn move_budget(amount: &str, from: &str, to: &str, month: &str) -> String {
	format!("Move {amount} from {from} to {to} in the {month} budget.")
}

fn direction(before: i64, after: i64) -> &'static str {
	if after > before { "Raise" } else { "Lower" }
}

/// "the Groceries envelope", unless the name is already a description.
fn the_envelope(name: &str) -> String {
	if name == LOST_ENVELOPE {
		name.to_owned()
	} else {
		format!("the {name} envelope")
	}
}

fn quoted(text: &str) -> String {
	format!("“{text}”")
}

fn capitalized(text: &str) -> String {
	let mut letters = text.chars();
	letters.next().map_or_else(String::new, |first| {
		first.to_uppercase().chain(letters).collect()
	})
}

/// The budget's own name for a reference, else what the AI app called it.
fn named<'a>(
	reference: &Ref,
	entries: impl Iterator<Item = (&'a str, &'a str)> + Clone,
	lost: &str,
) -> String {
	let by_id = reference.id.as_deref().and_then(|id| {
		entries
			.clone()
			.find(|(known, _)| *known == id)
			.map(|(_, name)| name.to_owned())
	});
	by_id
		.or_else(|| {
			let asked = reference.name.as_deref()?;
			let key = name_key(asked);
			let mut same = entries.filter(|(_, name)| name_key(name) == key);
			match (same.next(), same.next()) {
				(Some((_, name)), None) => Some(name.to_owned()),
				_ => Some(quoted(asked)),
			}
		})
		.unwrap_or_else(|| lost.to_owned())
}

/// "A, B or 3 others": what is left out is always counted (PROP-9.3).
fn any_of(values: &[String]) -> String {
	match values {
		[] => String::new(),
		[one] => one.clone(),
		[first, second] => format!("{first} or {second}"),
		[first, second, third] => format!("{first}, {second} or {third}"),
		[first, second, rest @ ..] => format!("{first}, {second} or {} others", rest.len()),
	}
}

fn condition(field: RuleField, op: RuleOp, values: &[String]) -> String {
	let subject = match field {
		RuleField::Payee => "the payee",
		RuleField::ImportedPayee => "the bank's name for the payee",
		RuleField::Notes => "the note",
		RuleField::Amount => "the amount",
		RuleField::Account => "the account",
	};
	let list = any_of(values);
	match op {
		RuleOp::Is | RuleOp::OneOf => format!("{subject} is {list}"),
		RuleOp::IsNot => format!("{subject} isn't {list}"),
		RuleOp::Contains => format!("{subject} contains {list}"),
		RuleOp::DoesNotContain => format!("{subject} doesn't contain {list}"),
		RuleOp::Gt => format!("{subject} is more than {list}"),
		RuleOp::Gte => format!("{subject} is at least {list}"),
		RuleOp::Lt => format!("{subject} is less than {list}"),
		RuleOp::Lte => format!("{subject} is at most {list}"),
		RuleOp::IsBetween => format!("{subject} is between {}", values.join(" and ")),
	}
}

/// The first action names the new transactions, and the rest say "them".
fn action(at: usize, field: RuleActionField, value: &str) -> String {
	match (field, at) {
		(RuleActionField::Category, 0) => {
			format!("puts new transactions in {}", the_envelope(value))
		}
		(RuleActionField::Category, _) => format!("puts them in {}", the_envelope(value)),
		(RuleActionField::Payee, 0) => format!("changes the payee on new transactions to {value}"),
		(RuleActionField::Payee, _) => format!("changes their payee to {value}"),
		(RuleActionField::Notes, 0) => format!("changes the note on new transactions to {value}"),
		(RuleActionField::Notes, _) => format!("changes their note to {value}"),
	}
}

fn rule(all: bool, conditions: Vec<String>, actions: Vec<String>) -> String {
	let more = conditions.len().saturating_sub(NAMED);
	let joiner = if all { " and " } else { " or " };
	let mut when = conditions;
	when.truncate(NAMED);
	if more > 0 {
		when.push(match (all, more) {
			(_, 1) => "1 more condition is met".to_owned(),
			(true, more) => format!("{more} more conditions are met"),
			(false, more) => format!("any of {more} more conditions is met"),
		});
	}
	let more = actions.len().saturating_sub(NAMED);
	let mut then = actions;
	then.truncate(NAMED);
	if more > 0 {
		then.push(if more == 1 {
			"makes 1 more change to them".to_owned()
		} else {
			format!("makes {more} more changes to them")
		});
	}
	format!(
		"Add a rule that {} when {}.",
		then.join(" and "),
		when.join(joiner)
	)
}
