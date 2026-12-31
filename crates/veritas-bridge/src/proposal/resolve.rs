//! Turning a change's references into ids, and checking what the AI said it
//! saw (`expect`) against the budget now. The app builds the vocabulary from
//! the open budget; the helper builds it from the read model, so its checks
//! are advisory and the app checks again from scratch.

use std::collections::BTreeMap;
use std::fmt;
use std::str::FromStr;

use veritas_domain::{CivilDate, YearMonth};

use super::{Amount, DateChange, Endpoint, Op, Ref, RuleActionField, RuleField, RuleOp, RuleValue};
use crate::names::{NameCandidate, NameMatch, match_name};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CategoryEntry {
	pub id: String,
	pub name: String,
	pub group_name: String,
	pub is_income: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct GoalEntry {
	pub id: String,
	pub name: String,
	pub category_id: String,
	pub target: i64,
	pub target_date: Option<CivilDate>,
	pub closed: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AccountEntry {
	pub id: String,
	pub name: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PayeeEntry {
	pub id: String,
	pub name: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TransactionEntry {
	pub id: String,
	pub amount: i64,
	pub category_id: Option<String>,
	/// PROP-3.9: why this row takes no category, when it doesn't.
	pub takes_no_category: Option<String>,
}

/// A budget month's figures as the envelope sheet has them.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct MonthFigures {
	pub to_budget: i64,
	/// Category id to (budgeted, available).
	pub envelopes: BTreeMap<String, (i64, i64)>,
}

/// What resolving and checking a proposal may look at.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Vocabulary {
	pub categories: Vec<CategoryEntry>,
	pub goals: Vec<GoalEntry>,
	pub accounts: Vec<AccountEntry>,
	pub payees: Vec<PayeeEntry>,
	pub transactions: BTreeMap<String, TransactionEntry>,
	pub months: BTreeMap<YearMonth, MonthFigures>,
}

/// Where in a change a reference sits.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Slot {
	Category,
	From,
	To,
	Goal,
	Condition(usize),
	/// One value of a `oneOf` condition.
	ConditionItem(usize, usize),
	Action(usize),
}

impl fmt::Display for Slot {
	fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
		match self {
			Slot::Category => f.write_str("category"),
			Slot::From => f.write_str("from"),
			Slot::To => f.write_str("to"),
			Slot::Goal => f.write_str("goal"),
			Slot::Condition(at) => write!(f, "conditions.{at}"),
			Slot::ConditionItem(at, item) => write!(f, "conditions.{at}.{item}"),
			Slot::Action(at) => write!(f, "actions.{at}"),
		}
	}
}

impl FromStr for Slot {
	type Err = ();

	fn from_str(text: &str) -> Result<Self, ()> {
		let number = |part: &str| part.parse::<usize>().map_err(|_| ());
		let parts: Vec<&str> = text.split('.').collect();
		match parts.as_slice() {
			["category"] => Ok(Slot::Category),
			["from"] => Ok(Slot::From),
			["to"] => Ok(Slot::To),
			["goal"] => Ok(Slot::Goal),
			["conditions", at] => Ok(Slot::Condition(number(at)?)),
			["conditions", at, item] => Ok(Slot::ConditionItem(number(at)?, number(item)?)),
			["actions", at] => Ok(Slot::Action(number(at)?)),
			_ => Err(()),
		}
	}
}

/// PROP-3.7.
pub const INCOME_SET: &str = "Income envelopes don't have a budget, so there's nothing to set.";
/// PROP-3.8.
pub const INCOME_MOVE: &str = "Income envelopes don't have a budget, so there's nothing to move.";
/// PROP-3.5.
pub const SPLIT_PARENT: &str =
	"This transaction is split, so the envelope has to go on one of its lines.";
/// PROP-3.9.
pub const OUTSIDE_BUDGET: &str =
	"This transaction is in an off-budget account, so it can't have an envelope.";

/// PROP-3.9, in the spec's order: why a categorize aimed at a row is
/// refused. The app's card and the AI helper both ask this.
pub fn category_refusal(
	split_parent: bool,
	value_update: bool,
	off_budget: bool,
) -> Option<&'static str> {
	if split_parent {
		Some(SPLIT_PARENT)
	} else if value_update {
		Some(veritas_domain::VALUE_UPDATE_IS_DERIVED)
	} else if off_budget {
		Some(OUTSIDE_BUDGET)
	} else {
		None
	}
}
/// PROP-4.1.1: the card's line, then the AI app's for each end.
pub const TO_BUDGET_EXPECT_CARD: &str = "To Budget isn't an envelope, so the AI app has to send this change again with the To Budget figure it saw.";
pub const FROM_TO_BUDGET_EXPECT: &str = "To Budget isn't an envelope, so send this change again with toBudget instead of fromAvailable.";
pub const TO_TO_BUDGET_EXPECT: &str =
	"To Budget isn't an envelope, so send this change again with toBudget instead of toAvailable.";

/// What a reference names.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
	Category,
	Goal,
	Payee,
	Account,
}

/// The person's choice for a reference Veritas couldn't settle.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Pick {
	pub slot: Slot,
	pub id: String,
}

/// A reference that matched no id and either no name or several.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Unresolved {
	pub slot: Slot,
	pub kind: Kind,
	/// The name the AI gave, else its id.
	pub asked: String,
	/// Several exact name matches, as (id, label).
	pub candidates: Vec<(String, String)>,
	/// No exact match: up to 3 close names (CLS-13.2).
	pub closest: Vec<String>,
}

/// A figure that isn't what the AI saw.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Stale {
	Money {
		field: &'static str,
		expected: Amount,
		now: i64,
	},
	Category {
		expected: Option<String>,
		now: Option<String>,
	},
	TargetDate {
		expected: Option<CivilDate>,
		now: Option<CivilDate>,
	},
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ResolvedRuleValue {
	Id(String),
	Ids(Vec<String>),
	Text(String),
	Texts(Vec<String>),
	Amount(i64),
	Between(i64, i64),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ResolvedCondition {
	pub field: RuleField,
	pub op: RuleOp,
	pub value: ResolvedRuleValue,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ResolvedAction {
	pub field: RuleActionField,
	pub value: ResolvedRuleValue,
}

/// A change with every reference an id, ready to become a session command.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ResolvedOp {
	BudgetSet {
		month: YearMonth,
		category_id: String,
		amount: i64,
	},
	/// `None` is To Budget.
	BudgetMove {
		month: YearMonth,
		from: Option<String>,
		to: Option<String>,
		amount: i64,
	},
	GoalCreate {
		name: String,
		target: i64,
		target_date: Option<CivilDate>,
	},
	/// The goal's target and date after the change, unchanged parts kept.
	GoalUpdate {
		goal_id: String,
		target: i64,
		target_date: Option<CivilDate>,
	},
	RuleCreate {
		all: bool,
		conditions: Vec<ResolvedCondition>,
		actions: Vec<ResolvedAction>,
	},
	TransactionCategorize {
		transaction_id: String,
		category_id: String,
	},
}

/// What resolving one change found.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Check {
	Ready {
		op: ResolvedOp,
		/// Empty when everything is as the AI saw it.
		stale: Vec<Stale>,
	},
	Unresolved(Vec<Unresolved>),
	/// Something the change needs is gone or can't take it.
	Invalid(String),
	/// A refusal worded plainly for the card and with field names for the
	/// AI app.
	Worded {
		card: &'static str,
		ai: &'static str,
	},
}

/// How `expect` amounts compare with the budget now.
pub trait Resolution {
	fn same(&self, expected: &Amount, now: i64) -> bool;
}

/// Exact comparison, in cents.
impl Resolution for () {
	fn same(&self, expected: &Amount, now: i64) -> bool {
		expected.cents == now
	}
}

struct Resolver<'a> {
	vocabulary: &'a Vocabulary,
	picks: &'a [Pick],
	unresolved: Vec<Unresolved>,
}

impl Resolver<'_> {
	fn pick(&self, slot: Slot) -> Option<&str> {
		self.picks
			.iter()
			.find(|pick| pick.slot == slot)
			.map(|pick| pick.id.as_str())
	}

	fn entries(&self, kind: Kind) -> Vec<(String, String, Option<String>)> {
		let v = self.vocabulary;
		match kind {
			Kind::Category => v
				.categories
				.iter()
				.map(|c| (c.id.clone(), c.name.clone(), Some(c.group_name.clone())))
				.collect(),
			Kind::Goal => v
				.goals
				.iter()
				.filter(|g| !g.closed)
				.map(|g| (g.id.clone(), g.name.clone(), None))
				.collect(),
			Kind::Payee => v
				.payees
				.iter()
				.map(|p| (p.id.clone(), p.name.clone(), None))
				.collect(),
			Kind::Account => v
				.accounts
				.iter()
				.map(|a| (a.id.clone(), a.name.clone(), None))
				.collect(),
		}
	}

	fn known(&self, kind: Kind, id: &str) -> bool {
		self.entries(kind).iter().any(|(known, _, _)| known == id)
	}

	/// The id wins; a missing or unknown id falls back to the name (CLS-13.1).
	/// A pick settles what neither could.
	fn reference(&mut self, slot: Slot, kind: Kind, reference: &Ref) -> Option<String> {
		if let Some(id) = reference.id.as_deref()
			&& self.known(kind, id)
		{
			return Some(id.to_owned());
		}
		if let Some(id) = self.pick(slot)
			&& self.known(kind, id)
		{
			return Some(id.to_owned());
		}
		let asked = reference
			.name
			.clone()
			.or_else(|| reference.id.clone())
			.unwrap_or_default();
		let candidates: Vec<NameCandidate> = self
			.entries(kind)
			.into_iter()
			.map(|(id, name, group)| NameCandidate {
				id,
				name,
				is_group: false,
				group,
			})
			.collect();
		let found = match reference.name.as_deref() {
			Some(name) => match_name(name, &candidates),
			None => NameMatch::NotFound {
				closest: Vec::new(),
			},
		};
		match found {
			NameMatch::Found { candidate } => Some(candidate.id),
			NameMatch::Several { candidates } => {
				let labels = candidates
					.into_iter()
					.map(|c| {
						let label = match &c.group {
							Some(group) => format!("{} in {group}", c.name),
							None => c.name.clone(),
						};
						(c.id, label)
					})
					.collect();
				self.unresolved.push(Unresolved {
					slot,
					kind,
					asked,
					candidates: labels,
					closest: Vec::new(),
				});
				None
			}
			NameMatch::NotFound { closest } => {
				self.unresolved.push(Unresolved {
					slot,
					kind,
					asked,
					candidates: Vec::new(),
					closest,
				});
				None
			}
		}
	}

	fn endpoint(&mut self, slot: Slot, endpoint: &Endpoint) -> Option<Option<String>> {
		match endpoint {
			Endpoint::ToBudget => Some(None),
			Endpoint::Category(reference) => {
				self.reference(slot, Kind::Category, reference).map(Some)
			}
		}
	}

	fn rule_value(
		&mut self,
		slot: Slot,
		kind: Kind,
		value: &RuleValue,
	) -> Option<ResolvedRuleValue> {
		Some(match value {
			RuleValue::Ref(reference) => {
				ResolvedRuleValue::Id(self.reference(slot, kind, reference)?)
			}
			RuleValue::Refs(references) => {
				let Slot::Condition(at) = slot else {
					return None;
				};
				let ids: Vec<Option<String>> = references
					.iter()
					.enumerate()
					.map(|(item, reference)| {
						self.reference(Slot::ConditionItem(at, item), kind, reference)
					})
					.collect();
				ResolvedRuleValue::Ids(ids.into_iter().collect::<Option<Vec<_>>>()?)
			}
			RuleValue::Text(text) => ResolvedRuleValue::Text(text.clone()),
			RuleValue::Texts(texts) => ResolvedRuleValue::Texts(texts.clone()),
			RuleValue::Amount(amount) => ResolvedRuleValue::Amount(amount.cents),
			RuleValue::Between(low, high) => ResolvedRuleValue::Between(low.cents, high.cents),
		})
	}
}

fn field_kind(field: RuleField) -> Kind {
	match field {
		RuleField::Account => Kind::Account,
		_ => Kind::Payee,
	}
}

fn action_kind(field: RuleActionField) -> Kind {
	match field {
		RuleActionField::Category => Kind::Category,
		_ => Kind::Payee,
	}
}

/// Resolves one change against `vocabulary`, with the person's picks, and
/// checks its `expect` with `compare`.
pub fn resolve(
	op: &Op,
	vocabulary: &Vocabulary,
	picks: &[Pick],
	compare: &dyn Resolution,
) -> Check {
	let mut resolver = Resolver {
		vocabulary,
		picks,
		unresolved: Vec::new(),
	};
	let resolved = match op {
		Op::BudgetSet {
			month,
			category,
			amount,
			..
		} => match resolver.reference(Slot::Category, Kind::Category, category) {
			Some(category_id)
				if vocabulary
					.categories
					.iter()
					.any(|entry| entry.id == category_id && entry.is_income) =>
			{
				return Check::Invalid(INCOME_SET.to_owned());
			}
			found => found.map(|category_id| ResolvedOp::BudgetSet {
				month: *month,
				category_id,
				amount: amount.cents,
			}),
		},
		Op::BudgetMove {
			month,
			from,
			to,
			amount,
			expect,
		} => {
			let from = resolver.endpoint(Slot::From, from);
			let to = resolver.endpoint(Slot::To, to);
			let is_income = |end: &Option<Option<String>>| {
				end.as_ref().and_then(Option::as_ref).is_some_and(|id| {
					vocabulary
						.categories
						.iter()
						.any(|entry| &entry.id == id && entry.is_income)
				})
			};
			match (from, to) {
				(Some(from), Some(to)) if from.is_some() && from == to => {
					return Check::Invalid(
						"This moves budget from an envelope to itself, so nothing would change."
							.to_owned(),
					);
				}
				(from, to) if is_income(&from) || is_income(&to) => {
					if resolver.unresolved.is_empty() {
						return Check::Invalid(INCOME_MOVE.to_owned());
					}
					None
				}
				(Some(None), Some(_)) if expect.from_available.is_some() => {
					return Check::Worded {
						card: TO_BUDGET_EXPECT_CARD,
						ai: FROM_TO_BUDGET_EXPECT,
					};
				}
				(Some(_), Some(None)) if expect.to_available.is_some() => {
					return Check::Worded {
						card: TO_BUDGET_EXPECT_CARD,
						ai: TO_TO_BUDGET_EXPECT,
					};
				}
				(Some(from), Some(to)) => Some(ResolvedOp::BudgetMove {
					month: *month,
					from,
					to,
					amount: amount.cents,
				}),
				_ => None,
			}
		}
		Op::GoalCreate {
			name,
			target,
			target_date,
		} => Some(ResolvedOp::GoalCreate {
			name: name.clone(),
			target: target.cents,
			target_date: *target_date,
		}),
		Op::GoalUpdate {
			goal,
			target,
			target_date,
			..
		} => match resolver.reference(Slot::Goal, Kind::Goal, goal) {
			Some(goal_id) => {
				let Some(current) = vocabulary.goals.iter().find(|g| g.id == goal_id) else {
					return Check::Invalid("That goal isn't in this budget anymore.".to_owned());
				};
				Some(ResolvedOp::GoalUpdate {
					goal_id,
					target: target
						.as_ref()
						.map_or(current.target, |target| target.cents),
					target_date: match target_date {
						DateChange::Keep => current.target_date,
						DateChange::Clear => None,
						DateChange::Set(date) => Some(*date),
					},
				})
			}
			None => None,
		},
		Op::RuleCreate {
			all,
			conditions,
			actions,
		} => {
			let conditions: Vec<Option<ResolvedCondition>> = conditions
				.iter()
				.enumerate()
				.map(|(at, condition)| {
					resolver
						.rule_value(
							Slot::Condition(at),
							field_kind(condition.field),
							&condition.value,
						)
						.map(|value| ResolvedCondition {
							field: condition.field,
							op: condition.op,
							value,
						})
				})
				.collect();
			let actions: Vec<Option<ResolvedAction>> = actions
				.iter()
				.enumerate()
				.map(|(at, action)| {
					resolver
						.rule_value(Slot::Action(at), action_kind(action.field), &action.value)
						.map(|value| ResolvedAction {
							field: action.field,
							value,
						})
				})
				.collect();
			match (
				conditions.into_iter().collect::<Option<Vec<_>>>(),
				actions.into_iter().collect::<Option<Vec<_>>>(),
			) {
				(Some(conditions), Some(actions)) => Some(ResolvedOp::RuleCreate {
					all: *all,
					conditions,
					actions,
				}),
				_ => None,
			}
		}
		Op::TransactionCategorize {
			transaction,
			category,
			..
		} => {
			let Some(entry) = vocabulary.transactions.get(transaction) else {
				return Check::Invalid(
					"We couldn't find that transaction in this budget, so it may have been deleted."
						.to_owned(),
				);
			};
			let resolved = resolver
				.reference(Slot::Category, Kind::Category, category)
				.map(|category_id| ResolvedOp::TransactionCategorize {
					transaction_id: transaction.clone(),
					category_id,
				});
			if let (Some(_), true, Some(refusal)) = (
				&resolved,
				resolver.unresolved.is_empty(),
				&entry.takes_no_category,
			) {
				return Check::Invalid(refusal.clone());
			}
			resolved
		}
	};
	match resolved {
		Some(op_resolved) if resolver.unresolved.is_empty() => {
			let stale = stale(op, &op_resolved, vocabulary, compare);
			Check::Ready {
				op: op_resolved,
				stale,
			}
		}
		_ => Check::Unresolved(resolver.unresolved),
	}
}

fn stale(
	op: &Op,
	resolved: &ResolvedOp,
	vocabulary: &Vocabulary,
	compare: &dyn Resolution,
) -> Vec<Stale> {
	let mut out = Vec::new();
	let mut check = |field: &'static str, expected: &Option<Amount>, now: Option<i64>| {
		if let (Some(expected), Some(now)) = (expected, now)
			&& !compare.same(expected, now)
		{
			out.push(Stale::Money {
				field,
				expected: expected.clone(),
				now,
			});
		}
	};
	let envelope = |month: &YearMonth, id: &str| {
		vocabulary
			.months
			.get(month)
			.map(|figures| figures.envelopes.get(id).copied().unwrap_or((0, 0)))
	};
	match (op, resolved) {
		(
			Op::BudgetSet { expect, .. },
			ResolvedOp::BudgetSet {
				month, category_id, ..
			},
		) => {
			let figures = envelope(month, category_id);
			check("budgeted", &expect.budgeted, figures.map(|f| f.0));
			check("available", &expect.available, figures.map(|f| f.1));
		}
		(
			Op::BudgetMove { expect, .. },
			ResolvedOp::BudgetMove {
				month, from, to, ..
			},
		) => {
			if let Some(from) = from {
				check(
					"fromAvailable",
					&expect.from_available,
					envelope(month, from).map(|f| f.1),
				);
			}
			if let Some(to) = to {
				check(
					"toAvailable",
					&expect.to_available,
					envelope(month, to).map(|f| f.1),
				);
			}
			check(
				"toBudget",
				&expect.to_budget,
				vocabulary.months.get(month).map(|f| f.to_budget),
			);
		}
		(Op::GoalUpdate { expect, .. }, ResolvedOp::GoalUpdate { goal_id, .. }) => {
			let goal = vocabulary.goals.iter().find(|goal| &goal.id == goal_id);
			check("target", &expect.target, goal.map(|goal| goal.target));
			if let (Some(expected), Some(goal)) = (&expect.target_date, goal)
				&& *expected != goal.target_date
			{
				out.push(Stale::TargetDate {
					expected: *expected,
					now: goal.target_date,
				});
			}
		}
		(
			Op::TransactionCategorize { expect, .. },
			ResolvedOp::TransactionCategorize { transaction_id, .. },
		) => {
			if let Some(row) = vocabulary.transactions.get(transaction_id) {
				check("amount", &expect.amount, Some(row.amount));
				if let Some(expected) = &expect.category_id
					&& expected != &row.category_id
				{
					out.push(Stale::Category {
						expected: expected.clone(),
						now: row.category_id.clone(),
					});
				}
			}
		}
		_ => {}
	}
	out
}
