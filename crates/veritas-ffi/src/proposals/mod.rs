//! D87 phase 2: Veritas Proposals an outside AI wrote, imported by paste or
//! file or left by another AI app, reviewed change by change, and applied
//! only on a click on that change (docs/finance/proposals.md).

mod card;
mod commands;
mod group;
mod inbox;
mod summary;
mod vocabulary;
pub(crate) use vocabulary::vocabulary;

#[cfg(test)]
mod tests;

use veritas_domain::{CivilDate, CoreError, ProposalChangeKey, ProposalId};

pub(crate) use group::KeptGroups;
pub(crate) use inbox::pending_from_bridge;

use crate::budget::{MoneyTone, civil_date, year_month};
use crate::records::Change;
use crate::rules::RuleDraft;
use crate::session::Session;
use crate::{FfiError, Month};

/// v62. How a proposal reached the inbox.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ProposalSource {
	Paste,
	File,
	/// Another AI app, through the bridge's inbox folder (D87 section 3).
	OtherApp,
}

/// v62. One proposal in the inbox list.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ProposalSummary {
	pub id: String,
	pub title: String,
	pub source: ProposalSource,
	/// When Veritas took it in, a UTC time like `2026-12-05T14:02:11Z`.
	pub received_at: String,
	/// `basedOn.asOf`: when the snapshot the AI read was made.
	pub as_of: String,
	pub total: u32,
	pub pending: u32,
	pub approved: u32,
	pub rejected: u32,
}

/// v62. What `importProposal` took in.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ProposalImported {
	pub proposal_id: String,
	pub title: String,
	pub changes: u32,
	pub change: Change,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ProposalChangeState {
	Pending,
	Approved,
	Rejected,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ProposalRefKind {
	Category,
	Goal,
	Payee,
	Account,
}

/// v62. The person's answer to an ambiguous reference: `slot` names the
/// place in the change (`category`, `from`, `to`, `goal`, `conditions.0`,
/// `conditions.0.1`, `actions.0`), `id` the pick.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ProposalPick {
	pub change_id: String,
	pub slot: String,
	pub id: String,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ProposalChoice {
	pub id: String,
	/// "Misc in Fun": the name and, for a category, its group.
	pub label: String,
}

/// v62. A reference that needs the person: several items share the name,
/// or none has it.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ProposalUnresolved {
	pub slot: String,
	pub kind: ProposalRefKind,
	/// The name the AI gave, else its id.
	pub asked: String,
	/// Every item with that exact name. Empty when none has it.
	pub choices: Vec<ProposalChoice>,
	/// Up to 3 close names when none matched (CLS-13.2).
	pub closest: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum ProposalCardStatus {
	/// Figures are shown and the change can be approved.
	Ready,
	/// A reference needs a pick before the card can be computed.
	NeedsPick { unresolved: Vec<ProposalUnresolved> },
	/// The change can't be applied: the command's own message, or why the
	/// change is invalid. Reject still works (PROP-2.4).
	Refused { message: String },
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum ProposalValue {
	Nothing,
	Amount { amount: i64 },
	Text { text: String },
}

/// v62. One figure, before and after the change (PROP-3).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ProposalFigure {
	/// An envelope, a goal or the transaction the figure belongs to.
	pub subject: String,
	pub label: String,
	pub before: ProposalValue,
	pub after: ProposalValue,
	/// v77. How `after` reads on screen, for an envelope's Available.
	pub after_tone: Option<MoneyTone>,
}

/// v62. To Budget for one month, before and after (PROP-2.6).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ProposalToBudget {
	pub month: Month,
	pub before: i64,
	pub after: i64,
	/// v77.
	pub after_tone: MoneyTone,
}

/// v62. The transaction a categorize card is about (PROP-3).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ProposalTransaction {
	pub id: String,
	/// v77. "February 10", with the year when it isn't today's.
	pub day: String,
	/// As the register shows it: a transfer's is the other account, and a
	/// split line with none has its parent's.
	pub payee: Option<String>,
	pub account: String,
	pub amount: i64,
}

/// v62. One change as the inbox shows it.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct ProposalCard {
	pub change_id: String,
	/// The change's `op`, such as `budget.move`.
	pub op: String,
	/// v77. What approving does, in one sentence (PROP-9.1). A refused,
	/// unsettled or decided change is restated as it was asked.
	pub summary: String,
	/// The AI's own words, word for word (PROP-9.7).
	pub reason: String,
	/// The month the change is in, when it has one (PROP-0).
	pub month: Option<Month>,
	pub state: ProposalChangeState,
	pub status: ProposalCardStatus,
	pub figures: Vec<ProposalFigure>,
	/// Only the months whose To Budget changes; `notes` says when none does.
	pub to_budget: Vec<ProposalToBudget>,
	/// Fixed lines from docs/finance/proposals.md, in order, for Details
	/// (PROP-9.5).
	pub notes: Vec<String>,
	/// Warnings that do not block (PROP-3.4).
	pub warnings: Vec<String>,
	/// `{what} was {x} when the AI app looked, and it's {y} now.` lines. When
	/// any is present, approving needs `applyAnyway` (PROP-4.3).
	pub stale: Vec<String>,
	/// Why this is a large change, for Details. Empty when it isn't (PROP-5).
	pub large: Vec<String>,
	/// False when the card shows figures but the change must not be applied.
	pub approvable: bool,
	pub rule: Option<RuleDraft>,
	/// How many transactions the rule matches today, and that adding it won't
	/// change them.
	pub rule_matches: Option<String>,
	pub transaction: Option<ProposalTransaction>,
	/// v77. How the transaction counted before, when the change alters it
	/// (PROP-9.6). `summary` has how it counts after.
	pub counted_before: Option<String>,
	/// Pass back to `approveProposalChange`: a different value at the click
	/// means a figure moved since the card was shown (PROP-2.5).
	pub fingerprint: String,
}

/// v91, PROP-11. Two or more clean budget changes for one month that share a
/// card. Each one's row shows its own [`ProposalCard`]'s figures and reason.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct ProposalGroup {
	/// One group a month, so it names the group.
	pub month: Month,
	/// "7 budget changes for December".
	pub title: String,
	/// Its changes, in the AI's order.
	pub change_ids: Vec<String>,
	/// To Budget with the checked changes applied, for each month where it
	/// changes. Empty when none does.
	pub to_budget: Vec<ProposalToBudget>,
	/// What the checked changes do together. They don't block.
	pub warnings: Vec<String>,
	/// Every line under Details, in order.
	pub details: Vec<String>,
	/// Pass back to `approveProposalGroup` with the same checked changes.
	pub fingerprint: String,
}

/// v91. What approving a group did.
#[derive(Debug, Clone, PartialEq, uniffi::Enum)]
pub enum ProposalGroupApproval {
	/// Every checked change was applied, as one undo step.
	Applied { change: Change },
	/// Something in the group moved since it was shown. Nothing was applied,
	/// and `message` says so.
	Changed { message: String },
}

/// v62. A proposal with a card for each change, in the AI's order.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct ProposalDetail {
	pub id: String,
	pub title: String,
	pub source: ProposalSource,
	pub received_at: String,
	pub as_of: String,
	pub cards: Vec<ProposalCard>,
	/// v91. The changes that share a card, with every one of them checked.
	pub groups: Vec<ProposalGroup>,
}

/// v62. What one approve click did.
#[derive(Debug, Clone, PartialEq, uniffi::Enum)]
pub enum ProposalApproval {
	/// Applied as one undo step.
	Applied { change: Change },
	/// A figure on the card moved since it was shown. Nothing was applied;
	/// the card is fresh and `message` says why (PROP-2.5).
	Changed { card: ProposalCard, message: String },
	/// The AI saw other figures. Nothing was applied until the person
	/// confirms with `applyAnyway` (PROP-4.3).
	NeedsConfirmation { card: ProposalCard },
}

/// v62. What a pass over the bridge's inbox folder did.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BridgeIngest {
	pub taken: u32,
	pub refused: u32,
	pub change: Change,
}

/// v62. The prompt that teaches an AI the Veritas Proposal format, the text
/// of docs/ai/veritas-proposal.md.
#[uniffi::export]
pub fn proposal_instructions() -> String {
	veritas_bridge::proposal::instructions()
}

fn pid(text: &str) -> ProposalId {
	ProposalId::new(text)
}

fn key(proposal: &str, change: &str) -> ProposalChangeKey {
	ProposalChangeKey {
		proposal: pid(proposal),
		change: change.to_owned(),
	}
}

fn day(today: &str) -> Result<CivilDate, CoreError> {
	civil_date(today)
}

#[uniffi::export]
impl Session {
	/// v62. Reads a proposal from pasted text or an opened file: the whole
	/// text, or the one fenced JSON block in it. A proposal for another
	/// budget, or one that isn't valid, is refused with a message for the
	/// person. One undo step, "Add Suggestion".
	pub fn import_proposal(
		&self,
		text: String,
		source: ProposalSource,
	) -> Result<ProposalImported, FfiError> {
		self.core
			.call(|session| inbox::import(session, &text, source, inbox::now_ms()))
	}

	/// v62. Every proposal in the inbox, newest first.
	pub fn proposals(&self) -> Result<Vec<ProposalSummary>, FfiError> {
		self.core.call(|session| inbox::summaries(session.data()?))
	}

	/// v62. Changes waiting for a decision, across the inbox: the sidebar's
	/// count.
	pub fn proposal_pending_changes(&self) -> Result<u32, FfiError> {
		self.core
			.call(|session| inbox::pending_changes(session.data()?))
	}

	/// v62. A proposal's cards as of `today` (`YYYY-MM-DD`, local), with the
	/// person's picks for ambiguous references.
	pub fn proposal(
		&self,
		proposal_id: String,
		today: String,
		picks: Vec<ProposalPick>,
	) -> Result<ProposalDetail, FfiError> {
		self.core.call(|session| {
			let today = day(&today)?;
			let mut kept = self.core.kept_groups();
			card::detail(session, &proposal_id, today, &picks, &mut kept)
		})
	}

	/// v62. Applies one change through the normal command path as one undo
	/// step, "Approve Suggestion", after a snapshot when it is the first change
	/// applied from this proposal. The card is rebuilt first: when
	/// `fingerprint` no longer matches, or the AI saw other figures and
	/// `applyAnyway` is false, nothing is applied.
	pub fn approve_proposal_change(
		&self,
		proposal_id: String,
		change_id: String,
		picks: Vec<ProposalPick>,
		fingerprint: String,
		apply_anyway: bool,
		today: String,
	) -> Result<ProposalApproval, FfiError> {
		self.core.call(|session| {
			let today = day(&today)?;
			commands::approve(
				session,
				&key(&proposal_id, &change_id),
				&picks,
				&fingerprint,
				apply_anyway,
				today,
			)
		})
	}

	/// v91, PROP-11.5. `month`'s group with only `checked` applied to its To
	/// Budget. `nil` when there is no group for it now.
	pub fn proposal_group(
		&self,
		proposal_id: String,
		month: Month,
		checked: Vec<String>,
		picks: Vec<ProposalPick>,
		today: String,
	) -> Result<Option<ProposalGroup>, FfiError> {
		self.core.call(|session| {
			let (today, id, month) = (day(&today)?, pid(&proposal_id), year_month(month)?);
			let mut kept = self.core.kept_groups();
			kept.members(session, &id, month, today, &picks)?
				.map(|members| group::group(session, &id, members, month, Some(&checked), today))
				.transpose()
		})
	}

	/// v91, PROP-11.10 to 11.12. Applies the checked changes of `month`'s
	/// group, all or none, as one undo step, "Approve Suggestions". The group
	/// is rebuilt first, and nothing is applied when anything on it moved.
	pub fn approve_proposal_group(
		&self,
		proposal_id: String,
		month: Month,
		checked: Vec<String>,
		picks: Vec<ProposalPick>,
		fingerprint: String,
		today: String,
	) -> Result<ProposalGroupApproval, FfiError> {
		self.core.call(|session| {
			let (today, month) = (day(&today)?, year_month(month)?);
			commands::approve_group(
				session,
				&pid(&proposal_id),
				month,
				&checked,
				&picks,
				&fingerprint,
				today,
			)
		})
	}

	/// v91, PROP-11.14. Marks these changes rejected, in one undo step,
	/// "Dismiss Suggestions".
	pub fn reject_proposal_changes(
		&self,
		proposal_id: String,
		change_ids: Vec<String>,
	) -> Result<Change, FfiError> {
		self.core
			.call(|session| commands::reject_several(session, &pid(&proposal_id), &change_ids))
			.map(|changed| Change::from(&changed))
	}

	/// v62. Marks one change rejected. One undo step, "Dismiss Suggestion".
	pub fn reject_proposal_change(
		&self,
		proposal_id: String,
		change_id: String,
	) -> Result<Change, FfiError> {
		self.core
			.call(|session| commands::reject(session, &key(&proposal_id, &change_id)))
			.map(|changed| Change::from(&changed))
	}

	/// v77. Marks every change still waiting in a proposal rejected. One undo
	/// step, "Dismiss Suggestions". With none waiting it writes nothing.
	pub fn reject_waiting_changes(&self, proposal_id: String) -> Result<Change, FfiError> {
		self.core
			.call(|session| commands::reject_waiting(session, &pid(&proposal_id)))
			.map(|changed| Change::from(&changed))
	}

	/// v62. Takes a proposal and its decisions out of the inbox. What was
	/// applied stays applied. One undo step, "Remove Suggestion".
	pub fn remove_proposal(&self, proposal_id: String) -> Result<Change, FfiError> {
		self.core
			.call(|session| commands::remove(session, &pid(&proposal_id)))
			.map(|changed| Change::from(&changed))
	}

	/// v62. Takes in every `*.json` file in `inbox_folder`, checking each
	/// from scratch as a paste is checked. A file that passes becomes a
	/// proposal from another AI app, written outside undo, and is deleted. A
	/// file that fails moves to `refused_folder` with a `.reason` file
	/// beside it.
	pub fn ingest_bridge_inbox(
		&self,
		inbox_folder: String,
		refused_folder: String,
	) -> Result<BridgeIngest, FfiError> {
		self.core.call(|session| {
			inbox::ingest_folder(
				session,
				std::path::Path::new(&inbox_folder),
				std::path::Path::new(&refused_folder),
				inbox::now_ms(),
			)
		})
	}
}
