//! The Veritas Proposal format, version 1 (D87 section 2;
//! docs/schemas/proposal-1.schema.json). An outside AI suggests changes in
//! it; Veritas reads, checks and shows each one, and the person approves or
//! rejects it. Nothing here writes to a budget.

mod amount;
mod extract;
mod resolve;
mod wire;

pub use amount::{Amount, parse as parse_amount};
pub use resolve::{
	AccountEntry, CategoryEntry, Check, FROM_TO_BUDGET_EXPECT, GoalEntry, INCOME_MOVE, INCOME_SET,
	Kind, MonthFigures, OUTSIDE_BUDGET, PayeeEntry, Pick, Resolution, ResolvedAction,
	ResolvedCondition, ResolvedOp, ResolvedRuleValue, SPLIT_PARENT, Slot, Stale,
	TO_BUDGET_EXPECT_CARD, TO_TO_BUDGET_EXPECT, TransactionEntry, Unresolved, Vocabulary,
	category_refusal, resolve,
};

use veritas_domain::{CivilDate, YearMonth};

pub const FORMAT: &str = "veritas.proposal";
pub const VERSION: u64 = 1;
/// The largest proposal, as pasted text, a file or the helper's argument.
pub const MAX_BYTES: usize = 256 * 1024;
pub const MAX_CHANGES: usize = 100;
/// Proposals from the bridge waiting for the person at once (D87 section 2).
pub const MAX_PENDING_FROM_BRIDGE: usize = 20;
pub const TITLE_CHARS: usize = 120;
pub const REASON_CHARS: usize = 280;
pub const CHANGE_ID_CHARS: usize = 64;
pub const AMOUNT_CHARS: usize = 24;
pub const RULE_PARTS: usize = 10;

const INSTRUCTIONS: &str = include_str!("../../../../docs/ai/veritas-proposal.md");

/// The prompt that tells an AI how to answer in this format: what "Copy
/// instructions" copies and the skill file repeats. A checkout may have
/// turned its line ends into CRLF; the text handed out never has them.
pub fn instructions() -> String {
	INSTRUCTIONS.replace("\r\n", "\n")
}

/// Why a whole proposal can't be read. A problem with one change never
/// refuses the proposal; it marks that change.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Refusal {
	TooLarge,
	NoProposal,
	SeveralProposals(usize),
	NotJson(String),
	NotAProposal,
	NewerVersion(u64),
	UnknownVersion,
	Malformed(String),
	NoChanges,
	TooManyChanges(usize),
	DuplicateChangeId(String),
}

impl Refusal {
	pub fn message(&self) -> String {
		match self {
			Refusal::TooLarge => format!(
				"This reply is over {} KB, which is more than we can read. Ask the AI app to send fewer suggestions at a time.",
				MAX_BYTES / 1024
			),
			Refusal::NoProposal => {
				"We couldn't find any suggestions in this. Paste the AI app's whole reply, because its suggestions are in a block of code inside it."
					.to_owned()
			}
			Refusal::SeveralProposals(count) => {
				format!("This holds {count} sets of suggestions, so paste them one at a time.")
			}
			Refusal::NotJson(reason) => format!("We can't read the code in this reply because it isn't valid JSON ({reason}). Ask the AI app to send it again."),
			Refusal::NotAProposal => {
				"This code isn't a set of Veritas suggestions. Give the AI app the text from Copy Instructions, and ask it again.".to_owned()
			}
			Refusal::NewerVersion(_) => "These suggestions were written for a newer version of Veritas. Give the AI app the text from Copy Instructions, and ask it again.".to_owned(),
			Refusal::UnknownVersion => {
				"We don't know the version these suggestions were written for. Give the AI app the text from Copy Instructions, and ask it again.".to_owned()
			}
			Refusal::Malformed(reason) => format!("We can't read these suggestions, so ask the AI app to send them again. What's wrong: {reason}"),
			Refusal::NoChanges => "The code in this reply has no suggestions in it.".to_owned(),
			Refusal::TooManyChanges(count) => format!(
				"This reply has {count} suggestions, and we read at most {MAX_CHANGES} at a time. Ask the AI app to send fewer."
			),
			Refusal::DuplicateChangeId(id) => {
				format!("Two suggestions in this reply have the same id, \"{id}\", so ask the AI app to send them again.")
			}
		}
	}
}

/// A proposal that passed every whole-proposal check.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Proposal {
	pub based_on: BasedOn,
	pub title: String,
	pub changes: Vec<Change>,
	/// The JSON the proposal was read from: what the inbox keeps.
	pub json: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BasedOn {
	pub budget_id: String,
	pub as_of: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Change {
	pub id: String,
	pub op: String,
	pub reason: String,
	pub body: Result<Op, Problem>,
}

/// Why one change can't be approved as written.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Problem {
	/// An op this Veritas doesn't know, perhaps from a newer one.
	Unsupported,
	Invalid(String),
	/// Worded plainly for the person's card, and with the wire's names for
	/// the AI app.
	Worded {
		card: &'static str,
		ai: &'static str,
	},
	/// What the AI app sent, in a card line that stands on its own and tells
	/// the person what to ask, and in the AI app's own line.
	Sent {
		card: String,
		ai: String,
	},
}

impl Problem {
	/// What the person's suggestion card says.
	pub fn message(&self) -> String {
		match self {
			Problem::Unsupported => "We can't make this kind of change.".to_owned(),
			Problem::Invalid(reason) => reason.clone(),
			Problem::Worded { card, .. } => (*card).to_owned(),
			Problem::Sent { card, .. } => card.clone(),
		}
	}

	/// What the AI app reads, with the op and field names it sent.
	pub fn ai_message(&self, op: &str) -> String {
		match self {
			Problem::Unsupported => format!("We can't make this kind of change ({op})."),
			Problem::Invalid(reason) => reason.clone(),
			Problem::Worded { ai, .. } => (*ai).to_owned(),
			Problem::Sent { ai, .. } => ai.clone(),
		}
	}
}

/// A reference to something in the budget: an id, a name, or both. The id
/// wins; a name is matched only when the id is missing or unknown (CLS-13.1).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Ref {
	pub id: Option<String>,
	pub name: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Endpoint {
	ToBudget,
	Category(Ref),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum DateChange {
	Keep,
	Clear,
	Set(CivilDate),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Op {
	BudgetSet {
		month: YearMonth,
		category: Ref,
		amount: Amount,
		expect: BudgetSetExpect,
	},
	BudgetMove {
		month: YearMonth,
		from: Endpoint,
		to: Endpoint,
		amount: Amount,
		expect: BudgetMoveExpect,
	},
	GoalCreate {
		name: String,
		target: Amount,
		target_date: Option<CivilDate>,
	},
	GoalUpdate {
		goal: Ref,
		target: Option<Amount>,
		target_date: DateChange,
		expect: GoalUpdateExpect,
	},
	RuleCreate {
		all: bool,
		conditions: Vec<RuleCondition>,
		actions: Vec<RuleAction>,
	},
	TransactionCategorize {
		transaction: String,
		category: Ref,
		expect: CategorizeExpect,
	},
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct BudgetSetExpect {
	pub budgeted: Option<Amount>,
	pub available: Option<Amount>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct BudgetMoveExpect {
	pub from_available: Option<Amount>,
	pub to_available: Option<Amount>,
	pub to_budget: Option<Amount>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct GoalUpdateExpect {
	pub target: Option<Amount>,
	/// `Some(None)`: the AI saw the goal with no target date.
	pub target_date: Option<Option<CivilDate>>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct CategorizeExpect {
	/// `Some(None)`: the AI saw the transaction uncategorized.
	pub category_id: Option<Option<String>>,
	pub amount: Option<Amount>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RuleField {
	Payee,
	ImportedPayee,
	Notes,
	Amount,
	Account,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RuleOp {
	Is,
	IsNot,
	Contains,
	DoesNotContain,
	OneOf,
	Gt,
	Gte,
	Lt,
	Lte,
	IsBetween,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum RuleValue {
	Ref(Ref),
	Refs(Vec<Ref>),
	Text(String),
	Texts(Vec<String>),
	Amount(Amount),
	Between(Amount, Amount),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RuleCondition {
	pub field: RuleField,
	pub op: RuleOp,
	pub value: RuleValue,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RuleActionField {
	Category,
	Payee,
	Notes,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RuleAction {
	pub field: RuleActionField,
	pub value: RuleValue,
}

impl Proposal {
	/// Ids of the transactions the changes name, for building a vocabulary.
	pub fn transaction_ids(&self) -> Vec<String> {
		self.changes
			.iter()
			.filter_map(|change| match &change.body {
				Ok(Op::TransactionCategorize { transaction, .. }) => Some(transaction.clone()),
				_ => None,
			})
			.collect()
	}

	/// Months the changes name, for building a vocabulary.
	pub fn months(&self) -> Vec<YearMonth> {
		let mut months: Vec<YearMonth> = self
			.changes
			.iter()
			.filter_map(|change| match &change.body {
				Ok(Op::BudgetSet { month, .. } | Op::BudgetMove { month, .. }) => Some(*month),
				_ => None,
			})
			.collect();
		months.sort();
		months.dedup();
		months
	}

	pub fn change(&self, id: &str) -> Option<&Change> {
		self.changes.iter().find(|change| change.id == id)
	}
}

/// Reads a proposal from what a person pasted or a file held: bare JSON, or
/// an answer with the proposal in one fenced block.
pub fn read(text: &str) -> Result<Proposal, Refusal> {
	if text.len() > MAX_BYTES {
		return Err(Refusal::TooLarge);
	}
	parse_json(extract::json_block(text)?)
}

/// Reads a proposal from its JSON text alone.
pub fn parse_json(json: &str) -> Result<Proposal, Refusal> {
	if json.len() > MAX_BYTES {
		return Err(Refusal::TooLarge);
	}
	wire::parse(json)
}

/// `YYYY-MM-DD`, exactly.
pub fn civil_date(text: &str) -> Option<CivilDate> {
	let bytes = text.as_bytes();
	let shaped = bytes.len() == 10
		&& bytes[4] == b'-'
		&& bytes[7] == b'-'
		&& bytes
			.iter()
			.enumerate()
			.all(|(at, b)| at == 4 || at == 7 || b.is_ascii_digit());
	if !shaped {
		return None;
	}
	let year = text[0..4].parse().ok()?;
	let month = text[5..7].parse().ok()?;
	let day = text[8..10].parse().ok()?;
	CivilDate::new(year, month, day).ok()
}

/// `YYYY-MM`, exactly.
pub fn year_month(text: &str) -> Option<YearMonth> {
	let bytes = text.as_bytes();
	let shaped = bytes.len() == 7
		&& bytes[4] == b'-'
		&& bytes
			.iter()
			.enumerate()
			.all(|(at, b)| at == 4 || b.is_ascii_digit());
	if !shaped {
		return None;
	}
	YearMonth::new(text[0..4].parse().ok()?, text[5..7].parse().ok()?).ok()
}

#[cfg(test)]
mod tests;
