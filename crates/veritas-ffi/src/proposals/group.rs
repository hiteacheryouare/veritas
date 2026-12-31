//! PROP-11: the clean budget changes of one reply that share a card.

use std::collections::{BTreeMap, BTreeSet};

use veritas_bridge::proposal::{Op, ResolvedOp};
use veritas_domain::{CivilDate, CoreError, ProposalId, YearMonth};
use veritas_session::{Backend, Session as CoreSession};

use super::card::{self, Built, LATER_MONTHS, NO_EFFECT, PAST_MONTH, UNCHECKED};
use super::commands::{Approve, command};
use super::summary::Writer;
use super::{ProposalCardStatus, ProposalChangeState, ProposalGroup, ProposalPick, inbox, key};

pub(super) const CHECKED_OVERBUDGETED: &str = "The checked changes leave To Budget {amount} below zero in {month}, so more is budgeted than you have.";
pub(super) const UNCHECKED_FOR: &str = "The AI app didn't say which amounts it saw for {names}, so we couldn't check whether they've changed since.";

/// A change on a group's card. Its own card is what its row shows.
pub(super) struct Member {
	card: super::ProposalCard,
	op: ResolvedOp,
}

/// The members the last read worked out, for the ticks that follow it. A
/// change to the budget or a new day starts it over.
#[derive(Default)]
pub(crate) struct KeptGroups {
	as_of: Option<(u64, CivilDate)>,
	groups: BTreeMap<(ProposalId, YearMonth), KeptGroup>,
}

struct KeptGroup {
	picks: Vec<ProposalPick>,
	members: Option<Vec<Member>>,
}

impl KeptGroups {
	fn keep<B: Backend>(
		&mut self,
		session: &CoreSession<B>,
		today: CivilDate,
		at: (ProposalId, YearMonth),
		group: KeptGroup,
	) {
		let as_of = Some((session.version(), today));
		if self.as_of != as_of {
			self.groups.clear();
			self.as_of = as_of;
		}
		self.groups.insert(at, group);
	}

	/// A month's members as they are now.
	pub(super) fn members<B: Backend>(
		&mut self,
		session: &mut CoreSession<B>,
		proposal: &ProposalId,
		month: YearMonth,
		today: CivilDate,
		picks: &[ProposalPick],
	) -> Result<Option<&[Member]>, CoreError> {
		let at = (proposal.clone(), month);
		let is_kept = self.as_of == Some((session.version(), today))
			&& self.groups.get(&at).is_some_and(|kept| kept.picks == picks);
		if !is_kept {
			let group = KeptGroup {
				picks: picks.to_vec(),
				members: rebuilt(session, proposal, month, today, picks)?,
			};
			self.keep(session, today, at.clone(), group);
		}
		Ok(self
			.groups
			.get(&at)
			.and_then(|kept| kept.members.as_deref()))
	}
}

/// Rule 1's month, and the envelopes the change puts in the table.
fn place(op: &ResolvedOp) -> Option<(YearMonth, Vec<&String>)> {
	match op {
		ResolvedOp::BudgetSet {
			month, category_id, ..
		} => Some((*month, vec![category_id])),
		ResolvedOp::BudgetMove {
			month, from, to, ..
		} => Some((*month, from.iter().chain(to).collect())),
		ResolvedOp::GoalCreate { .. }
		| ResolvedOp::GoalUpdate { .. }
		| ResolvedOp::RuleCreate { .. }
		| ResolvedOp::TransactionCategorize { .. } => None,
	}
}

fn is_clean(built: &Built, picks: &[ProposalPick]) -> bool {
	let card = &built.card;
	card.state == ProposalChangeState::Pending
		&& card.status == ProposalCardStatus::Ready
		&& card.approvable
		&& card.warnings.is_empty()
		&& card.stale.is_empty()
		&& card.large.is_empty()
		&& !picks.iter().any(|pick| pick.change_id == card.change_id)
}

/// Rules 1 to 3, for one month. `built` is in the reply's order.
fn members<'a>(
	built: impl Iterator<Item = &'a Built>,
	month: YearMonth,
	picks: &[ProposalPick],
) -> Option<Vec<Member>> {
	let mut taken: BTreeSet<&String> = BTreeSet::new();
	let mut members = Vec::new();
	for built in built.filter(|built| is_clean(built, picks)) {
		let Some(op) = &built.op else { continue };
		let Some((_, envelopes)) = place(op).filter(|(its, _)| *its == month) else {
			continue;
		};
		if envelopes.iter().any(|id| taken.contains(id)) {
			continue;
		}
		taken.extend(envelopes);
		members.push(Member {
			card: built.card.clone(),
			op: op.clone(),
		});
	}
	(members.len() > 1).then_some(members)
}

/// Every group of a reply, all checked, in the order their first changes came.
pub(super) fn groups<B: Backend>(
	session: &mut CoreSession<B>,
	proposal: &ProposalId,
	built: &[Built],
	today: CivilDate,
	picks: &[ProposalPick],
	kept: &mut KeptGroups,
) -> Result<Vec<ProposalGroup>, CoreError> {
	let mut months: Vec<YearMonth> = Vec::new();
	for (month, _) in built.iter().filter_map(|built| place(built.op.as_ref()?)) {
		if !months.contains(&month) {
			months.push(month);
		}
	}
	let mut groups = Vec::new();
	for month in months {
		let members = members(built.iter(), month, picks);
		if let Some(members) = &members {
			groups.push(group(session, proposal, members, month, None, today)?);
		}
		let picks = picks.to_vec();
		let at = (proposal.clone(), month);
		kept.keep(session, today, at, KeptGroup { picks, members });
	}
	let first = |group: &ProposalGroup| {
		built
			.iter()
			.position(|built| Some(&built.card.change_id) == group.change_ids.first())
	};
	groups.sort_by_key(first);
	Ok(groups)
}

/// A month's members as they are now. Other changes can't be in it, so they
/// aren't worked out again.
pub(super) fn rebuilt<B: Backend>(
	session: &mut CoreSession<B>,
	proposal: &ProposalId,
	month: YearMonth,
	today: CivilDate,
	picks: &[ProposalPick],
) -> Result<Option<Vec<Member>>, CoreError> {
	let (_, parsed) = inbox::load(session.data()?, proposal)?;
	let ids: Vec<String> = parsed
		.changes
		.iter()
		.filter(|change| {
			matches!(
				&change.body,
				Ok(Op::BudgetSet { month: its, .. } | Op::BudgetMove { month: its, .. })
					if *its == month
			)
		})
		.map(|change| change.id.clone())
		.collect();
	let mut built = Vec::new();
	for id in &ids {
		built.push(card::build(session, proposal, id, today, picks)?);
	}
	Ok(members(built.iter(), month, picks))
}

/// The checked members as one command, each planned on the one before
/// (rule 11).
pub(super) fn approval<B: Backend>(
	session: &CoreSession<B>,
	proposal: &ProposalId,
	members: &[Member],
	checked: &[String],
) -> Result<Approve, CoreError> {
	let data = session.data()?;
	let changes = members
		.iter()
		.filter(|member| checked.contains(&member.card.change_id))
		.map(|member| {
			Ok((
				key(proposal.as_str(), &member.card.change_id),
				command(data, &member.op)?,
			))
		})
		.collect::<Result<_, CoreError>>()?;
	Ok(Approve {
		proposal: proposal.clone(),
		changes,
	})
}

/// PROP-4.5's line, with the envelopes named because a group has several.
fn unchecked(writer: &Writer<'_>, member: &Member) -> Option<String> {
	if !member.card.notes.iter().any(|note| note == UNCHECKED) {
		return None;
	}
	let names: Vec<String> = place(&member.op)?
		.1
		.into_iter()
		.map(|id| writer.envelope(id))
		.collect();
	Some(UNCHECKED_FOR.replace("{names}", &names.join(" and ")))
}

/// The card, with To Budget and its warnings for the checked members. `None`
/// checks them all.
pub(super) fn group<B: Backend>(
	session: &mut CoreSession<B>,
	proposal: &ProposalId,
	members: &[Member],
	month: YearMonth,
	checked: Option<&[String]>,
	today: CivilDate,
) -> Result<ProposalGroup, CoreError> {
	let change_ids: Vec<String> = members
		.iter()
		.map(|member| member.card.change_id.clone())
		.collect();
	let checked: Vec<String> = change_ids
		.iter()
		.filter(|id| checked.is_none_or(|checked| checked.contains(id)))
		.cloned()
		.collect();
	let (to_budget, warnings) = if checked.is_empty() {
		(Vec::new(), Vec::new())
	} else {
		let approve = approval(session, proposal, members, &checked)?;
		card::to_budget_together(session, &approve, month, today, CHECKED_OVERBUDGETED)?
	};
	let writer = Writer {
		data: session.data()?,
		today,
	};
	let mut details: Vec<String> = members
		.iter()
		.map(|member| member.card.summary.clone())
		.collect();
	let says = |line: &str| {
		members
			.iter()
			.any(|member| member.card.notes.iter().any(|note| note == line))
	};
	details.extend(
		[
			(PAST_MONTH, says(PAST_MONTH)),
			(LATER_MONTHS, says(LATER_MONTHS)),
			(NO_EFFECT, to_budget.is_empty()),
		]
		.into_iter()
		.filter(|(_, shown)| *shown)
		.map(|(line, _)| line.to_owned()),
	);
	details.extend(
		members
			.iter()
			.filter_map(|member| unchecked(&writer, member)),
	);
	let seen: Vec<&str> = members
		.iter()
		.map(|member| member.card.fingerprint.as_str())
		.collect();
	Ok(ProposalGroup {
		month: month.into(),
		title: format!(
			"{} budget changes for {}",
			change_ids.len(),
			writer.month(month)
		),
		fingerprint: card::hash(&format!(
			"{seen:?}|{change_ids:?}|{checked:?}|{to_budget:?}|{warnings:?}"
		)),
		change_ids,
		to_budget,
		warnings,
		details,
	})
}
