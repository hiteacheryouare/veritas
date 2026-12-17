//! The assistant's category and group name matching (R-AI-1, AI-3.6 and
//! AI-3.7) as the app calls it. The key itself lives in `veritas_bridge`.

pub(crate) use veritas_bridge::names::{fold, name_key};

use crate::{FfiError, guard};

/// A category or group a question may name.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct NameCandidate {
	pub id: String,
	pub name: String,
	pub is_group: bool,
	/// A category's group, which tells two categories of one name apart.
	pub group: Option<String>,
}

/// What `matchCategoryName` found (AI-3.6, AI-3.7).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum NameMatch {
	/// Exactly one exact key match.
	Found { candidate: NameCandidate },
	/// Several exact matches, categories first: no figure, ask which one.
	Several { candidates: Vec<NameCandidate> },
	/// No exact match: at most 3 closest names, possibly none.
	NotFound { closest: Vec<String> },
}

fn shared(candidate: &NameCandidate) -> veritas_bridge::names::NameCandidate {
	veritas_bridge::names::NameCandidate {
		id: candidate.id.clone(),
		name: candidate.name.clone(),
		is_group: candidate.is_group,
		group: candidate.group.clone(),
	}
}

fn own(candidate: veritas_bridge::names::NameCandidate) -> NameCandidate {
	NameCandidate {
		id: candidate.id,
		name: candidate.name,
		is_group: candidate.is_group,
		group: candidate.group,
	}
}

/// v21, R-AI-1 (AI-3.6, AI-3.7): resolves a category or group name the user
/// typed against the tool's candidates.
#[uniffi::export]
pub fn match_category_name(
	wanted: String,
	candidates: Vec<NameCandidate>,
) -> Result<NameMatch, FfiError> {
	use veritas_bridge::names::{NameMatch as Shared, match_name};
	guard(|| {
		let all: Vec<_> = candidates.iter().map(shared).collect();
		Ok(match match_name(&wanted, &all) {
			Shared::Found { candidate } => NameMatch::Found {
				candidate: own(candidate),
			},
			Shared::Several { candidates } => NameMatch::Several {
				candidates: candidates.into_iter().map(own).collect(),
			},
			Shared::NotFound { closest } => NameMatch::NotFound { closest },
		})
	})
}

/// v21: AI-3.6's name key, for telling two shown names apart.
#[uniffi::export]
pub fn category_name_key(name: String) -> Result<String, FfiError> {
	guard(|| Ok(name_key(&name)))
}
