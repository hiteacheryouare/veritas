//! The AI proposal inbox (D87 section 2): proposals received from an outside AI and the person's decision on each change.

use crate::ProposalId;

/// How a proposal reached Veritas. Stored as `paste`, `file` or `bridge`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ProposalSource {
	Paste,
	File,
	Bridge,
}

impl ProposalSource {
	pub fn id(self) -> &'static str {
		match self {
			ProposalSource::Paste => "paste",
			ProposalSource::File => "file",
			ProposalSource::Bridge => "bridge",
		}
	}

	pub fn from_id(id: &str) -> Option<Self> {
		match id {
			"paste" => Some(ProposalSource::Paste),
			"file" => Some(ProposalSource::File),
			"bridge" => Some(ProposalSource::Bridge),
			_ => None,
		}
	}
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AiProposal {
	pub id: ProposalId,
	pub source: ProposalSource,
	/// Unix milliseconds when Veritas took it in.
	pub received_at: i64,
	/// The proposal's JSON exactly as received, at most 256 KiB.
	pub text: String,
}

/// The person's decision on one change. A change with no decision is pending.
/// Stored as `approved` or `rejected`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ProposalDecision {
	Approved,
	Rejected,
}

impl ProposalDecision {
	pub fn id(self) -> &'static str {
		match self {
			ProposalDecision::Approved => "approved",
			ProposalDecision::Rejected => "rejected",
		}
	}

	pub fn from_id(id: &str) -> Option<Self> {
		match id {
			"approved" => Some(ProposalDecision::Approved),
			"rejected" => Some(ProposalDecision::Rejected),
			_ => None,
		}
	}
}

/// The key of one change's decision: a proposal and the change's own id within it.
#[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct ProposalChangeKey {
	pub proposal: ProposalId,
	pub change: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AiProposalDecision {
	pub key: ProposalChangeKey,
	pub decision: ProposalDecision,
}

/// An inbox proposal as a row a command may also delete: `None` is no row.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AiProposalRow {
	pub id: ProposalId,
	pub value: Option<AiProposal>,
}

/// A decision as a row a command may also delete: `None` is no row, so the change is pending again.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AiDecisionRow {
	pub key: ProposalChangeKey,
	pub value: Option<ProposalDecision>,
}
