use veritas_bridge::proposal::{
	ResolvedAction, ResolvedCondition, ResolvedOp, ResolvedRuleValue, RuleActionField, RuleField,
	RuleOp,
};
use veritas_domain::{
	AiDecisionRow, AiProposalRow, BudgetData, CategoryId, CivilDate, CoreError, ProposalChangeKey,
	ProposalDecision, ProposalId, Row, SplitRole, Transaction, TransactionId, YearMonth,
};
use veritas_engine::EnvelopeSheet;
use veritas_session::{Backend, ChangeSet, PlannedRows, Session as CoreSession, Trial, UndoName};

use super::{
	ProposalApproval, ProposalCardStatus, ProposalGroupApproval, ProposalPick, card, group,
};
use crate::Command;
use crate::accounts::{SplitLineDraft, TransactionDraft};
use crate::records::Change;
use crate::rules::{
	RuleAction, RuleActionOp, RuleCondition, RuleConditionOp, RuleConditionsOp, RuleDraft,
	RuleField as Field, RuleStage, RuleValue,
};

pub(super) use veritas_bridge::proposal::SPLIT_PARENT;
use veritas_bridge::proposal::category_refusal;

/// The live envelope the register shows for `row`, through Actual's category
/// mapping. A merged envelope's transactions keep its old id.
pub(super) fn filed_in<'a>(data: &'a BudgetData, row: &Transaction) -> Option<&'a CategoryId> {
	data.resolve_category(row.category.as_ref()?)
		.filter(|id| data.categories.get(*id).is_some_and(|c| !c.tombstone))
}

pub(super) fn takes_no_category(data: &BudgetData, row: &Transaction) -> Option<&'static str> {
	category_refusal(
		row.split == SplitRole::Parent,
		veritas_session::derived_value_update(data, &row.id).is_some(),
		data.accounts
			.get(&row.account)
			.is_some_and(|account| account.off_budget),
	)
}
pub(super) const FIGURES_CHANGED: &str = "These figures changed after you opened this card, so we haven't approved it yet. If they still look right, approve it again.";
pub(super) const GROUP_CHANGED: &str = "These figures changed after you opened this card, so we didn't approve any of them. If they still look right, approve them again.";

fn rule_value(value: &ResolvedRuleValue) -> RuleValue {
	match value {
		ResolvedRuleValue::Id(id) => RuleValue::Id {
			id: Some(id.clone()),
		},
		ResolvedRuleValue::Ids(ids) => RuleValue::Ids { ids: ids.clone() },
		ResolvedRuleValue::Text(text) => RuleValue::Text { text: text.clone() },
		ResolvedRuleValue::Texts(texts) => RuleValue::Texts {
			texts: texts.clone(),
		},
		ResolvedRuleValue::Amount(amount) => RuleValue::Amount { amount: *amount },
		ResolvedRuleValue::Between(low, high) => RuleValue::AmountRange {
			num1: *low,
			num2: *high,
		},
	}
}

fn condition(condition: &ResolvedCondition) -> RuleCondition {
	RuleCondition {
		field: match condition.field {
			RuleField::Payee => Field::Payee,
			RuleField::ImportedPayee => Field::ImportedPayee,
			RuleField::Notes => Field::Notes,
			RuleField::Amount => Field::Amount,
			RuleField::Account => Field::Account,
		},
		op: match condition.op {
			RuleOp::Is => RuleConditionOp::Is,
			RuleOp::IsNot => RuleConditionOp::IsNot,
			RuleOp::Contains => RuleConditionOp::Contains,
			RuleOp::DoesNotContain => RuleConditionOp::DoesNotContain,
			RuleOp::OneOf => RuleConditionOp::OneOf,
			RuleOp::Gt => RuleConditionOp::Gt,
			RuleOp::Gte => RuleConditionOp::Gte,
			RuleOp::Lt => RuleConditionOp::Lt,
			RuleOp::Lte => RuleConditionOp::Lte,
			RuleOp::IsBetween => RuleConditionOp::IsBetween,
		},
		value: rule_value(&condition.value),
	}
}

fn action(action: &ResolvedAction) -> RuleAction {
	RuleAction {
		op: RuleActionOp::Set,
		field: Some(match action.field {
			RuleActionField::Category => Field::Category,
			RuleActionField::Payee => Field::Payee,
			RuleActionField::Notes => Field::Notes,
		}),
		value: rule_value(&action.value),
		split_index: 0,
	}
}

pub(super) fn rule_draft(
	all: bool,
	conditions: &[ResolvedCondition],
	actions: &[ResolvedAction],
) -> RuleDraft {
	RuleDraft {
		stage: RuleStage::Default,
		conditions_op: if all {
			RuleConditionsOp::And
		} else {
			RuleConditionsOp::Or
		},
		conditions: conditions.iter().map(condition).collect(),
		actions: actions.iter().map(action).collect(),
	}
}

fn draft(data: &BudgetData, id: &TransactionId) -> Result<TransactionDraft, CoreError> {
	let draft = veritas_session::transactions::draft_of(data, id)?;
	Ok(TransactionDraft {
		id: None,
		account_id: draft.account.to_string(),
		date: draft.date.to_string(),
		amount: draft.amount.minor(),
		payee_id: draft.payee.as_ref().map(ToString::to_string),
		payee_name: None,
		category_id: draft.category.as_ref().map(ToString::to_string),
		notes: draft.notes,
		cleared: draft.cleared,
		splits: draft
			.splits
			.into_iter()
			.map(|line| SplitLineDraft {
				id: line.id.as_ref().map(ToString::to_string),
				amount: line.amount.minor(),
				payee_id: line.payee.as_ref().map(ToString::to_string),
				payee_name: None,
				category_id: line.category.as_ref().map(ToString::to_string),
				notes: line.notes,
			})
			.collect(),
	})
}

/// The edit the register would make to put one row in a category: the
/// row itself, or for a split line its parent with that line changed.
fn categorize(data: &BudgetData, id: &str, category: &str) -> Result<Command, CoreError> {
	let id = TransactionId::new(id);
	let row = data
		.transactions
		.get(&id)
		.filter(|row| !row.tombstone)
		.ok_or_else(|| {
			CoreError::Invalid(
				"We couldn't find that transaction in this budget, so it may have been deleted."
					.to_owned(),
			)
		})?;
	if let Some(refusal) = takes_no_category(data, row) {
		return Err(CoreError::Invalid(refusal.to_owned()));
	}
	match &row.split {
		SplitRole::Parent => Err(CoreError::Invalid(SPLIT_PARENT.to_owned())),
		SplitRole::Child { parent } => {
			let mut transaction = draft(data, parent)?;
			for line in &mut transaction.splits {
				if line.id.as_deref() == Some(id.as_str()) {
					line.category_id = Some(category.to_owned());
				}
			}
			Ok(Command::EditTransaction {
				transaction_id: parent.to_string(),
				transaction,
			})
		}
		SplitRole::None => {
			let mut transaction = draft(data, &id)?;
			transaction.category_id = Some(category.to_owned());
			Ok(Command::EditTransaction {
				transaction_id: id.to_string(),
				transaction,
			})
		}
	}
}

/// The session command a resolved change runs: the same one a click on the
/// Budget, Goals, Rules or register screen runs (PROP-1.2).
pub(super) fn command(data: &BudgetData, op: &ResolvedOp) -> Result<Command, CoreError> {
	Ok(match op {
		ResolvedOp::BudgetSet {
			month,
			category_id,
			amount,
		} => Command::SetBudget {
			month: crate::Month::from(*month),
			category_id: category_id.clone(),
			amount: *amount,
		},
		ResolvedOp::BudgetMove {
			month,
			from,
			to,
			amount,
		} => Command::MoveBudget {
			month: crate::Month::from(*month),
			amount: *amount,
			from_category_id: from.clone(),
			to_category_id: to.clone(),
		},
		ResolvedOp::GoalCreate {
			name,
			target,
			target_date,
		} => Command::CreateGoal {
			name: name.clone(),
			target: *target,
			target_date: target_date.map(|date| date.to_string()),
			icon: None,
			color: None,
		},
		ResolvedOp::GoalUpdate {
			goal_id,
			target,
			target_date,
		} => Command::RetargetGoal {
			goal_id: goal_id.clone(),
			target: *target,
			target_date: target_date.map(|date| date.to_string()),
		},
		ResolvedOp::RuleCreate {
			all,
			conditions,
			actions,
		} => Command::CreateRule {
			draft: rule_draft(*all, conditions, actions),
		},
		ResolvedOp::TransactionCategorize {
			transaction_id,
			category_id,
		} => categorize(data, transaction_id, category_id)?,
	})
}

/// Approved changes of one proposal: each one's command, planned on the ones
/// before it, and its decision. They are one undo step, so undoing it puts
/// them all back to pending.
pub(super) struct Approve {
	pub proposal: ProposalId,
	pub changes: Vec<(ProposalChangeKey, Command)>,
}

fn decided(key: &ProposalChangeKey, decision: ProposalDecision) -> Row {
	Row::AiDecision(AiDecisionRow {
		key: key.clone(),
		value: Some(decision),
	})
}

impl veritas_session::Command for Approve {
	fn plan(&self, data: &BudgetData) -> Result<Vec<Row>, CoreError> {
		let mut rows = Vec::new();
		for (key, inner) in &self.changes {
			rows.extend(veritas_session::Command::plan(inner, data)?);
			rows.push(decided(key, ProposalDecision::Approved));
		}
		Ok(rows)
	}

	fn reads_sheet(&self) -> bool {
		self.changes.len() > 1
			|| self
				.changes
				.iter()
				.any(|(_, inner)| veritas_session::Command::reads_sheet(inner))
	}

	fn plan_with_sheet(
		&self,
		data: &BudgetData,
		sheet: &EnvelopeSheet,
	) -> Result<Vec<Row>, CoreError> {
		let mut rows: Vec<Row> = Vec::new();
		let mut trial = (self.changes.len() > 1).then(|| Trial::new(data, sheet));
		for (key, inner) in &self.changes {
			let mut next = match &mut trial {
				Some(trial) => {
					let (so_far, after) = trial.read(sheet.today())?;
					veritas_session::Command::plan_with_sheet(inner, so_far, after)?
				}
				None => veritas_session::Command::plan_with_sheet(inner, data, sheet)?,
			};
			next.push(decided(key, ProposalDecision::Approved));
			if let Some(trial) = &mut trial {
				trial.apply(&next);
			}
			rows.extend(next);
		}
		Ok(rows)
	}

	/// D87: a snapshot before the first change applied from a proposal.
	fn snapshot_first_in(&self, data: &BudgetData) -> Option<veritas_session::SnapshotReason> {
		let first = !data.ai_decisions.values().any(|row| {
			row.key.proposal == self.proposal && row.decision == ProposalDecision::Approved
		});
		if first {
			Some(veritas_session::SnapshotReason::BulkEdit)
		} else {
			self.changes
				.iter()
				.find_map(|(_, inner)| veritas_session::Command::snapshot_first(inner))
		}
	}

	fn undo_name(&self, _: &BudgetData) -> Option<UndoName> {
		Some(if self.changes.len() > 1 {
			UndoName::ApproveChanges
		} else {
			UndoName::ApproveChange
		})
	}
}

fn pending(data: &BudgetData, key: &ProposalChangeKey) -> Result<(), CoreError> {
	if !data.ai_proposals.contains_key(&key.proposal) {
		return Err(CoreError::NotFound {
			entity: "proposal",
			id: key.proposal.to_string(),
		});
	}
	match data.ai_decisions.get(key).map(|row| row.decision) {
		Some(ProposalDecision::Approved) => Err(CoreError::Invalid(
			"You already approved this suggestion.".to_owned(),
		)),
		Some(ProposalDecision::Rejected) => Err(CoreError::Invalid(
			"You already dismissed this suggestion.".to_owned(),
		)),
		None => Ok(()),
	}
}

pub(super) fn approve<B: Backend>(
	session: &mut CoreSession<B>,
	key: &ProposalChangeKey,
	picks: &[ProposalPick],
	fingerprint: &str,
	apply_anyway: bool,
	today: CivilDate,
) -> Result<ProposalApproval, CoreError> {
	pending(session.data()?, key)?;
	let built = card::build(session, &key.proposal, &key.change, today, picks)?;
	let card = built.card;
	if card.fingerprint != fingerprint {
		return Ok(ProposalApproval::Changed {
			card,
			message: FIGURES_CHANGED.to_owned(),
		});
	}
	let (ProposalCardStatus::Ready, true, Some(op)) = (&card.status, card.approvable, built.op)
	else {
		return Err(CoreError::Invalid(match &card.status {
			ProposalCardStatus::Refused { message } => message.clone(),
			ProposalCardStatus::NeedsPick { .. } => {
				"Choose what the AI app meant before you approve this.".to_owned()
			}
			ProposalCardStatus::Ready => {
				"We can't approve this change, because its figures don't add up.".to_owned()
			}
		}));
	};
	if !card.stale.is_empty() && !apply_anyway {
		return Ok(ProposalApproval::NeedsConfirmation { card });
	}
	let inner = command(session.data()?, &op)?;
	let changed = session.perform(&Approve {
		proposal: key.proposal.clone(),
		changes: vec![(key.clone(), inner)],
	})?;
	Ok(ProposalApproval::Applied {
		change: Change::from(&changed),
	})
}

pub(super) fn approve_group<B: Backend>(
	session: &mut CoreSession<B>,
	proposal: &ProposalId,
	month: YearMonth,
	checked: &[String],
	picks: &[ProposalPick],
	fingerprint: &str,
	today: CivilDate,
) -> Result<ProposalGroupApproval, CoreError> {
	for change in checked {
		pending(session.data()?, &super::key(proposal.as_str(), change))?;
	}
	let changed = ProposalGroupApproval::Changed {
		message: GROUP_CHANGED.to_owned(),
	};
	let Some(members) = group::rebuilt(session, proposal, month, today, picks)? else {
		return Ok(changed);
	};
	let now = group::group(session, proposal, &members, month, Some(checked), today)?;
	let is_member = |change: &String| now.change_ids.contains(change);
	if checked.is_empty() || !checked.iter().all(is_member) || now.fingerprint != fingerprint {
		return Ok(changed);
	}
	let approve = group::approval(session, proposal, &members, checked)?;
	Ok(ProposalGroupApproval::Applied {
		change: Change::from(&session.perform(&approve)?),
	})
}

pub(super) fn reject<B: Backend>(
	session: &mut CoreSession<B>,
	key: &ProposalChangeKey,
) -> Result<ChangeSet, CoreError> {
	pending(session.data()?, key)?;
	let (_, parsed) = super::inbox::load(session.data()?, &key.proposal)?;
	if parsed.change(&key.change).is_none() {
		return Err(CoreError::NotFound {
			entity: "change",
			id: key.change.clone(),
		});
	}
	session.perform(&PlannedRows {
		name: UndoName::RejectChange,
		rows: vec![decided(key, ProposalDecision::Rejected)],
	})
}

pub(super) fn reject_several<B: Backend>(
	session: &mut CoreSession<B>,
	id: &ProposalId,
	changes: &[String],
) -> Result<ChangeSet, CoreError> {
	let data = session.data()?;
	let (_, parsed) = super::inbox::load(data, id)?;
	let mut rows = Vec::new();
	for change in changes {
		let key = super::key(id.as_str(), change);
		pending(data, &key)?;
		if parsed.change(change).is_none() {
			return Err(CoreError::NotFound {
				entity: "change",
				id: change.clone(),
			});
		}
		rows.push(decided(&key, ProposalDecision::Rejected));
	}
	session.perform(&PlannedRows {
		name: UndoName::RejectChanges,
		rows,
	})
}

pub(super) fn reject_waiting<B: Backend>(
	session: &mut CoreSession<B>,
	id: &ProposalId,
) -> Result<ChangeSet, CoreError> {
	let data = session.data()?;
	let (_, parsed) = super::inbox::load(data, id)?;
	let rows = parsed
		.changes
		.iter()
		.map(|change| ProposalChangeKey {
			proposal: id.clone(),
			change: change.id.clone(),
		})
		.filter(|key| !data.ai_decisions.contains_key(key))
		.map(|key| decided(&key, ProposalDecision::Rejected))
		.collect();
	session.perform(&PlannedRows {
		name: UndoName::RejectChanges,
		rows,
	})
}

pub(super) fn remove<B: Backend>(
	session: &mut CoreSession<B>,
	id: &ProposalId,
) -> Result<ChangeSet, CoreError> {
	let data = session.data()?;
	if !data.ai_proposals.contains_key(id) {
		return Err(CoreError::NotFound {
			entity: "proposal",
			id: id.to_string(),
		});
	}
	let mut rows: Vec<Row> = data
		.ai_decisions
		.keys()
		.filter(|key| &key.proposal == id)
		.map(|key| {
			Row::AiDecision(AiDecisionRow {
				key: key.clone(),
				value: None,
			})
		})
		.collect();
	rows.push(Row::AiProposal(AiProposalRow {
		id: id.clone(),
		value: None,
	}));
	session.perform(&PlannedRows {
		name: UndoName::RemoveProposal,
		rows,
	})
}
