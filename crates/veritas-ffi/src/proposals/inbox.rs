use std::path::Path;

use chrono::{DateTime, Utc};
use veritas_bridge::proposal::{self, MAX_BYTES, MAX_PENDING_FROM_BRIDGE, Proposal, Refusal};
use veritas_bridge::set_aside::SetAside;
use veritas_domain::{
	AiProposal, AiProposalRow, BudgetData, CoreError, ProposalDecision, ProposalId,
	ProposalSource as Source, Row,
};
use veritas_session::{Backend, PlannedRows, Session as CoreSession, UndoName};

use super::{ProposalImported, ProposalSource, ProposalSummary};
use crate::records::{Change, utc};

pub(super) fn now_ms() -> i64 {
	std::time::SystemTime::now()
		.duration_since(std::time::UNIX_EPOCH)
		.map_or(0, |since| {
			i64::try_from(since.as_millis()).unwrap_or(i64::MAX)
		})
}

pub(super) fn time_text(ms: i64) -> String {
	DateTime::<Utc>::from_timestamp_millis(ms)
		.map(utc)
		.unwrap_or_default()
}

pub(super) fn source(stored: Source) -> ProposalSource {
	match stored {
		Source::Paste => ProposalSource::Paste,
		Source::File => ProposalSource::File,
		Source::Bridge => ProposalSource::OtherApp,
	}
}

/// A stored proposal, read again. What was stored passed every check, so a
/// failure here means the file was changed by hand.
pub(super) fn load<'a>(
	data: &'a BudgetData,
	id: &ProposalId,
) -> Result<(&'a AiProposal, Proposal), CoreError> {
	let stored = data
		.ai_proposals
		.get(id)
		.ok_or_else(|| CoreError::NotFound {
			entity: "proposal",
			id: id.to_string(),
		})?;
	let parsed = proposal::parse_json(&stored.text)
		.map_err(|refusal| CoreError::Invalid(refusal.message()))?;
	Ok((stored, parsed))
}

pub(super) fn decision(
	data: &BudgetData,
	proposal: &ProposalId,
	change: &str,
) -> Option<ProposalDecision> {
	data.ai_decisions
		.get(&super::key(proposal.as_str(), change))
		.map(|row| row.decision)
}

struct Counts {
	approved: u32,
	rejected: u32,
	total: u32,
}

impl Counts {
	fn pending(&self) -> u32 {
		self.total - self.approved - self.rejected
	}
}

fn counts(data: &BudgetData, id: &ProposalId, parsed: &Proposal) -> Counts {
	let mut counts = Counts {
		approved: 0,
		rejected: 0,
		total: u32::try_from(parsed.changes.len()).unwrap_or(u32::MAX),
	};
	for change in &parsed.changes {
		match decision(data, id, &change.id) {
			Some(ProposalDecision::Approved) => counts.approved += 1,
			Some(ProposalDecision::Rejected) => counts.rejected += 1,
			None => {}
		}
	}
	counts
}

pub(super) fn summaries(data: &BudgetData) -> Result<Vec<ProposalSummary>, CoreError> {
	let mut list = Vec::new();
	for (id, stored) in &data.ai_proposals {
		let Ok(parsed) = proposal::parse_json(&stored.text) else {
			continue;
		};
		let counts = counts(data, id, &parsed);
		list.push((
			stored.received_at,
			ProposalSummary {
				id: id.to_string(),
				title: parsed.title.clone(),
				source: source(stored.source),
				received_at: time_text(stored.received_at),
				as_of: parsed.based_on.as_of.clone(),
				total: counts.total,
				pending: counts.pending(),
				approved: counts.approved,
				rejected: counts.rejected,
			},
		));
	}
	list.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| a.1.id.cmp(&b.1.id)));
	Ok(list.into_iter().map(|(_, summary)| summary).collect())
}

pub(super) fn pending_changes(data: &BudgetData) -> Result<u32, CoreError> {
	Ok(summaries(data)?.iter().map(|summary| summary.pending).sum())
}

/// Proposals from other AI apps with a change still waiting (D87: at most
/// 20).
pub(crate) fn pending_from_bridge(data: &BudgetData) -> usize {
	data.ai_proposals
		.iter()
		.filter(|(_, stored)| stored.source == Source::Bridge)
		.filter(|(id, stored)| {
			proposal::parse_json(&stored.text)
				.is_ok_and(|parsed| counts(data, id, &parsed).pending() > 0)
		})
		.count()
}

/// Why a proposal can't come into the inbox. Pasted text gets the full
/// message; a file from the bridge gets only its fixed `SetAside` reason.
enum Unchecked {
	Proposal(Refusal),
	OtherBudget,
	AlreadyInInbox,
	TooManyWaiting,
}

impl Unchecked {
	fn message(&self) -> String {
		match self {
			Unchecked::Proposal(refusal) => refusal.message(),
			Unchecked::OtherBudget => SetAside::OtherBudget.message(),
			Unchecked::AlreadyInInbox => SetAside::AlreadyInInbox.message(),
			Unchecked::TooManyWaiting => format!(
				"{MAX_PENDING_FROM_BRIDGE} sets of suggestions from AI apps are already waiting, which is as many as we hold. Approve or dismiss some, then ask the AI app to send this one again."
			),
		}
	}

	fn set_aside(&self) -> SetAside {
		match self {
			Unchecked::Proposal(refusal) => SetAside::from(refusal),
			Unchecked::OtherBudget => SetAside::OtherBudget,
			Unchecked::AlreadyInInbox => SetAside::AlreadyInInbox,
			Unchecked::TooManyWaiting => SetAside::TooManyWaiting,
		}
	}
}

/// The checks every way in shares: the format, the budget, and no second
/// copy of one already in the inbox.
fn checked(
	data: &BudgetData,
	budget_id: Option<&str>,
	text: &str,
	source: Source,
	received_at: i64,
	wanted_id: Option<&str>,
) -> Result<(AiProposal, Proposal), Unchecked> {
	let parsed = proposal::read(text).map_err(Unchecked::Proposal)?;
	if budget_id.is_some_and(|id| id != parsed.based_on.budget_id) {
		return Err(Unchecked::OtherBudget);
	}
	if data
		.ai_proposals
		.values()
		.any(|stored| stored.text == parsed.json)
	{
		return Err(Unchecked::AlreadyInInbox);
	}
	if source == Source::Bridge && pending_from_bridge(data) >= MAX_PENDING_FROM_BRIDGE {
		return Err(Unchecked::TooManyWaiting);
	}
	let id = wanted_id
		.filter(|id| veritas_bridge::view::is_budget_id(id))
		.map(ProposalId::new)
		.filter(|id| !data.ai_proposals.contains_key(id))
		.unwrap_or_else(|| ProposalId::new(veritas_actual::new_id()));
	Ok((
		AiProposal {
			id,
			source,
			received_at,
			text: parsed.json.clone(),
		},
		parsed,
	))
}

pub(super) fn import<B: Backend>(
	session: &mut CoreSession<B>,
	text: &str,
	source: ProposalSource,
	received_at: i64,
) -> Result<ProposalImported, CoreError> {
	let stored_source = match source {
		ProposalSource::Paste => Source::Paste,
		ProposalSource::File => Source::File,
		ProposalSource::OtherApp => {
			return Err(CoreError::Invalid(
				"Suggestions from other AI apps come in through their folder.".to_owned(),
			));
		}
	};
	let budget_id = session.budget_id()?;
	let (stored, parsed) = checked(
		session.data()?,
		budget_id.as_deref(),
		text,
		stored_source,
		received_at,
		None,
	)
	.map_err(|unchecked| CoreError::Invalid(unchecked.message()))?;
	let id = stored.id.to_string();
	let changed = session.perform(&PlannedRows {
		name: UndoName::ImportProposal,
		rows: vec![Row::AiProposal(AiProposalRow {
			id: stored.id.clone(),
			value: Some(stored),
		})],
	})?;
	Ok(ProposalImported {
		proposal_id: id,
		title: parsed.title,
		changes: u32::try_from(parsed.changes.len()).unwrap_or(u32::MAX),
		change: Change::from(&changed),
	})
}

/// One file's text from the bridge, checked from scratch. What passes is
/// written outside undo: it arrived on its own and is no step of the user's.
/// The helper names the file after the id `propose` gave the AI, so the
/// proposal keeps it when that id is free. The inner `Err` is the
/// proposal's own fault; the outer one is Veritas's, and sets nothing aside.
pub(crate) fn ingest_bridge_text<B: Backend>(
	session: &mut CoreSession<B>,
	text: &str,
	received_at: i64,
	wanted_id: Option<&str>,
) -> Result<Result<veritas_session::ChangeSet, SetAside>, CoreError> {
	let budget_id = session.budget_id()?;
	let stored = match checked(
		session.data()?,
		budget_id.as_deref(),
		text,
		Source::Bridge,
		received_at,
		wanted_id,
	) {
		Ok((stored, _)) => stored,
		Err(unchecked) => return Ok(Err(unchecked.set_aside())),
	};
	session
		.write_outside_undo(vec![Row::AiProposal(AiProposalRow {
			id: stored.id.clone(),
			value: Some(stored),
		})])
		.map(Ok)
}

/// How many refused files `refused/` keeps, newest first.
pub(crate) const KEEP_REFUSED: usize = 50;

fn refuse(file: &Path, refused: &Path, reason: SetAside) -> Result<(), CoreError> {
	let io = |error: std::io::Error| CoreError::Internal(format!("the inbox folder: {error}"));
	veritas_bridge::view::make_inside(refused).map_err(|error| CoreError::Io(error.0))?;
	let Some(name) = file.file_name() else {
		return Ok(());
	};
	let target = refused.join(name);
	std::fs::rename(file, &target).map_err(io)?;
	let mut reason_name = name.to_os_string();
	reason_name.push(".reason");
	std::fs::write(refused.join(reason_name), format!("{}\n", reason.message())).map_err(io)
}

fn prune_refused(refused: &Path) {
	let Ok(entries) = std::fs::read_dir(refused) else {
		return;
	};
	let mut files: Vec<(std::time::SystemTime, std::path::PathBuf)> = entries
		.filter_map(Result::ok)
		.map(|entry| entry.path())
		.filter(|path| path.extension().is_none_or(|ext| ext != "reason"))
		.map(|path| {
			let modified = std::fs::symlink_metadata(&path)
				.and_then(|meta| meta.modified())
				.unwrap_or(std::time::UNIX_EPOCH);
			(modified, path)
		})
		.collect();
	files.sort_by(|a, b| b.cmp(a));
	for (_, path) in files.into_iter().skip(KEEP_REFUSED) {
		let mut reason = path.clone().into_os_string();
		reason.push(".reason");
		let _ = std::fs::remove_file(&path);
		let _ = std::fs::remove_file(reason);
	}
}

#[cfg(target_os = "macos")]
const NO_FOLLOW_NO_WAIT: i32 = 0x0100 | 0x0004;
#[cfg(target_os = "linux")]
const NO_FOLLOW_NO_WAIT: i32 = 0o400_000 | 0o4_000;
#[cfg(not(any(target_os = "macos", target_os = "linux")))]
const NO_FOLLOW_NO_WAIT: i32 = 0;

/// Reads an inbox file without following a link or waiting on a pipe, and
/// never more than one byte past the size limit.
fn read_inbox_file(file: &Path) -> Result<Vec<u8>, SetAside> {
	use std::io::Read;
	use std::os::unix::fs::OpenOptionsExt;
	let opened = std::fs::OpenOptions::new()
		.read(true)
		.custom_flags(NO_FOLLOW_NO_WAIT)
		.open(file)
		.map_err(|_| SetAside::NotAFile)?;
	if !opened.metadata().is_ok_and(|meta| meta.is_file()) {
		return Err(SetAside::NotAFile);
	}
	let mut bytes = Vec::new();
	opened
		.take(MAX_BYTES as u64 + 1)
		.read_to_end(&mut bytes)
		.map_err(|_| SetAside::Unreadable)?;
	if bytes.len() > MAX_BYTES {
		return Err(SetAside::TooLarge);
	}
	Ok(bytes)
}

pub(super) fn ingest_folder<B: Backend>(
	session: &mut CoreSession<B>,
	inbox: &Path,
	refused: &Path,
	received_at: i64,
) -> Result<super::BridgeIngest, CoreError> {
	let io = |error: std::io::Error| CoreError::Internal(format!("the inbox folder: {error}"));
	if let Some(reason) = session.read_only() {
		return Err(CoreError::ReadOnly(reason));
	}
	let mut files: Vec<std::path::PathBuf> = match std::fs::read_dir(inbox) {
		Ok(entries) => entries
			.filter_map(Result::ok)
			.map(|entry| entry.path())
			.filter(|path| {
				path.extension().is_some_and(|ext| ext == "json")
					&& !path
						.file_name()
						.and_then(|name| name.to_str())
						.is_some_and(|name| name.starts_with('.'))
			})
			.collect(),
		Err(error) if error.kind() == std::io::ErrorKind::NotFound => Vec::new(),
		Err(error) => return Err(io(error)),
	};
	files.sort();
	let mut taken = 0;
	let mut refused_count = 0;
	let mut changed = veritas_session::ChangeSet::default();
	for file in files {
		let mut take = || -> Result<Result<veritas_session::ChangeSet, SetAside>, CoreError> {
			let meta = std::fs::symlink_metadata(&file).map_err(io)?;
			Ok(if !meta.is_file() {
				Err(SetAside::NotAFile)
			} else if meta.len() > MAX_BYTES as u64 {
				Err(SetAside::TooLarge)
			} else {
				match read_inbox_file(&file) {
					Ok(bytes) => match String::from_utf8(bytes) {
						Ok(text) => ingest_bridge_text(
							session,
							&text,
							received_at,
							file.file_stem().and_then(|stem| stem.to_str()),
						)?,
						Err(_) => Err(SetAside::NotText),
					},
					Err(reason) => Err(reason),
				}
			})
		};
		let handled = take().and_then(|outcome| match outcome {
			Ok(written) => {
				std::fs::remove_file(&file).map_err(io)?;
				changed.entities.extend(written.entities);
				taken += 1;
				Ok(())
			}
			Err(reason) => {
				refuse(&file, refused, reason)?;
				refused_count += 1;
				Ok(())
			}
		});
		// Files already handled are reported, so the app shows them; the
		// failing file stays in the inbox and the next pass reports its error.
		if let Err(error) = handled {
			if taken + refused_count == 0 {
				return Err(error);
			}
			break;
		}
	}
	if refused_count > 0 {
		prune_refused(refused);
	}
	Ok(super::BridgeIngest {
		taken,
		refused: refused_count,
		change: Change::from(&changed),
	})
}
