use std::collections::{BTreeMap, BTreeSet};
use std::str::FromStr;

use veritas_bridge::proposal::{Check, Kind, Op, Pick, ResolvedOp, Slot, Stale, resolve};
use veritas_domain::{
	BudgetData, CategoryId, CivilDate, CoreError, PayeeId, ProposalDecision, ProposalId,
	TransactionId, TransactionKind, YearMonth,
};
use veritas_engine::EnvelopeSheet;
use veritas_reports::Classification;
use veritas_session::csv_import::money_text;
use veritas_session::{Backend, Session as CoreSession};

use super::commands::{command, rule_draft};
use super::inbox::{self, decision, load, source, time_text};
use super::vocabulary::{transaction_month, vocabulary};
use super::{
	ProposalCard, ProposalCardStatus, ProposalChangeState, ProposalChoice, ProposalDetail,
	ProposalFigure, ProposalPick, ProposalRefKind, ProposalToBudget, ProposalTransaction,
	ProposalUnresolved, ProposalValue,
};
use crate::budget::budget_month;
use crate::goals::{GoalSummary, goal_list};
use crate::rules::RuleSource;

pub(super) const NOT_IN_BUDGET: &str = "That month is not in the budget.";
pub(super) const LATER_MONTHS: &str = "Later months start from this month's result.";
pub(super) const PAST_MONTH: &str = "This changes a past month.";
pub(super) const NO_EFFECT: &str = "No effect on To Budget.";
pub(super) const NO_EFFECT_GOAL: &str = "No effect on To Budget. A goal does not assign money.";
pub(super) const NO_EFFECT_RULE: &str =
	"No effect on To Budget now. A rule only acts on transactions that come in later.";
pub(super) const NO_GOAL_BEFORE: &str = "No goal on this category.";
pub(super) const OVERSPENT: &str = "Leaves {name} overspent by {amount}.";
pub(super) const OVERBUDGETED: &str = "Leaves To Budget overbudgeted by {amount} in {month}.";
pub(super) const STALE: &str = "Changed since the AI looked: it saw {x}, now {y}.";
pub(super) const UNCHECKED: &str = "The AI didn't say what these amounts were when it looked, so we couldn't check whether they've changed.";
pub(super) const LARGE_SHARE: &str = "At least 5% of this month's budget income.";
pub(super) const LARGE_NO_INCOME: &str = "This month has no budget income to compare with.";
pub(super) const LARGE_KIND: &str = "Changes how this transaction counts.";
pub(super) const RULE_MATCHES: &str = "Matches {n} existing transactions. They are not changed.";

pub(super) struct Built {
	pub card: ProposalCard,
	pub op: Option<ResolvedOp>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
struct Envelope {
	name: String,
	is_income: bool,
	budgeted: i64,
	activity: i64,
	available: i64,
}

#[derive(Clone, Debug, PartialEq, Eq)]
struct MonthRead {
	to_budget: i64,
	budget_income: i64,
	envelopes: BTreeMap<String, Envelope>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
struct Row {
	category_id: Option<String>,
	kind: Option<&'static str>,
}

#[derive(Clone, Debug)]
struct Reading {
	months: BTreeMap<YearMonth, MonthRead>,
	last_month: Option<YearMonth>,
	goals: Vec<GoalSummary>,
	row: Option<Row>,
}

fn kind_word(kind: TransactionKind) -> &'static str {
	match kind {
		TransactionKind::Income => "income",
		TransactionKind::Expense => "expense",
		TransactionKind::InternalTransfer => "internal transfer",
		TransactionKind::DebtPrincipal => "debt paydown",
		TransactionKind::SavingsContribution => "savings contribution",
		TransactionKind::StartingBalance => "starting balance",
		TransactionKind::Adjustment => "adjustment",
	}
}

fn read(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	classification: &Classification,
	months: &BTreeSet<YearMonth>,
	goals: bool,
	row: Option<&str>,
) -> Result<Reading, CoreError> {
	let mut read_months = BTreeMap::new();
	for month in months {
		if !sheet.months().contains(month) {
			continue;
		}
		let read = budget_month(data, sheet, crate::Month::from(*month))?;
		let envelopes = read
			.groups
			.iter()
			.flat_map(|group| {
				group.envelopes.iter().map(move |envelope| {
					(
						envelope.id.clone(),
						Envelope {
							name: envelope.name.clone(),
							is_income: group.is_income,
							budgeted: envelope.budgeted,
							activity: envelope.spent,
							available: envelope.available,
						},
					)
				})
			})
			.collect();
		read_months.insert(
			*month,
			MonthRead {
				to_budget: read.to_budget,
				budget_income: read.income,
				envelopes,
			},
		);
	}
	Ok(Reading {
		months: read_months,
		last_month: sheet.months().last().copied(),
		goals: if goals {
			goal_list(data, sheet, classification)?.goals
		} else {
			Vec::new()
		},
		row: row.map(|id| {
			let id = TransactionId::new(id);
			Row {
				category_id: data
					.transactions
					.get(&id)
					.and_then(|row| row.category.as_ref())
					.map(ToString::to_string),
				kind: classification.get(&id).map(|row| kind_word(row.kind())),
			}
		}),
	})
}

fn amount(amount: i64) -> ProposalValue {
	ProposalValue::Amount { amount }
}

fn text(text: impl Into<String>) -> ProposalValue {
	ProposalValue::Text { text: text.into() }
}

fn optional<T>(value: Option<T>, map: impl Fn(T) -> ProposalValue) -> ProposalValue {
	value.map_or(ProposalValue::Nothing, map)
}

fn figure(
	subject: &str,
	label: &str,
	before: ProposalValue,
	after: ProposalValue,
) -> ProposalFigure {
	ProposalFigure {
		subject: subject.to_owned(),
		label: label.to_owned(),
		before,
		after,
	}
}

fn category_name(data: &BudgetData, id: Option<&str>) -> String {
	match id {
		None => "No category".to_owned(),
		Some(id) => data
			.categories
			.get(&CategoryId::new(id))
			.map_or_else(|| id.to_owned(), |category| category.name.clone()),
	}
}

fn stale_line(data: &BudgetData, stale: &Stale) -> String {
	let (x, y) = match stale {
		Stale::Money { expected, now, .. } => {
			(money_text(data, expected.cents), money_text(data, *now))
		}
		Stale::Category { expected, now } => (
			category_name(data, expected.as_deref()),
			category_name(data, now.as_deref()),
		),
		Stale::TargetDate { expected, now } => {
			let date = |date: &Option<CivilDate>| {
				date.map_or_else(|| "no date".to_owned(), |date| date.to_string())
			};
			(date(expected), date(now))
		}
	};
	STALE.replace("{x}", &x).replace("{y}", &y)
}

fn ref_kind(kind: Kind) -> ProposalRefKind {
	match kind {
		Kind::Category => ProposalRefKind::Category,
		Kind::Goal => ProposalRefKind::Goal,
		Kind::Payee => ProposalRefKind::Payee,
		Kind::Account => ProposalRefKind::Account,
	}
}

/// PROP-4.5: an op with an amount `expect` key that carries none.
fn amounts_unchecked(op: &Op) -> bool {
	match op {
		Op::BudgetSet { expect, .. } => expect.budgeted.is_none() && expect.available.is_none(),
		Op::BudgetMove { expect, .. } => {
			expect.from_available.is_none()
				&& expect.to_available.is_none()
				&& expect.to_budget.is_none()
		}
		Op::GoalUpdate { expect, .. } => expect.target.is_none(),
		Op::TransactionCategorize { expect, .. } => expect.amount.is_none(),
		Op::GoalCreate { .. } | Op::RuleCreate { .. } => false,
	}
}

fn fingerprint(card: &ProposalCard) -> String {
	let text = format!(
		"{:?}|{:?}|{:?}|{:?}|{:?}|{:?}",
		card.status, card.figures, card.to_budget, card.stale, card.warnings, card.transaction
	);
	let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
	for byte in text.bytes() {
		hash ^= u64::from(byte);
		hash = hash.wrapping_mul(0x0100_0000_01b3);
	}
	format!("{hash:016x}")
}

fn blank(change_id: &str, op: &str, reason: &str, state: ProposalChangeState) -> ProposalCard {
	ProposalCard {
		change_id: change_id.to_owned(),
		op: op.to_owned(),
		reason: reason.to_owned(),
		month: None,
		state,
		status: ProposalCardStatus::Ready,
		figures: Vec::new(),
		to_budget: Vec::new(),
		notes: Vec::new(),
		warnings: Vec::new(),
		stale: Vec::new(),
		large: Vec::new(),
		approvable: false,
		rule: None,
		rule_matches: None,
		transaction: None,
		fingerprint: String::new(),
	}
}

fn refused(mut card: ProposalCard, message: impl Into<String>) -> Built {
	card.stale.clear();
	card.status = ProposalCardStatus::Refused {
		message: message.into(),
	};
	card.approvable = false;
	card.fingerprint = fingerprint(&card);
	Built { card, op: None }
}

fn error_text(error: &CoreError) -> String {
	match error {
		CoreError::Invalid(message) => message.clone(),
		other => other.to_string(),
	}
}

pub(super) fn detail<B: Backend>(
	session: &mut CoreSession<B>,
	proposal_id: &str,
	today: CivilDate,
	picks: &[ProposalPick],
) -> Result<ProposalDetail, CoreError> {
	let id = ProposalId::new(proposal_id);
	let (stored, parsed) = load(session.data()?, &id)?;
	let header = (stored.source, stored.received_at);
	let mut cards = Vec::new();
	for change in &parsed.changes {
		cards.push(build(session, &id, &change.id, today, picks)?.card);
	}
	Ok(ProposalDetail {
		id: proposal_id.to_owned(),
		title: parsed.title.clone(),
		source: source(header.0),
		received_at: time_text(header.1),
		as_of: parsed.based_on.as_of.clone(),
		cards,
	})
}

/// One change's card, recomputed from the budget as it is now (PROP-2).
pub(super) fn build<B: Backend>(
	session: &mut CoreSession<B>,
	proposal: &ProposalId,
	change_id: &str,
	today: CivilDate,
	picks: &[ProposalPick],
) -> Result<Built, CoreError> {
	let (_, parsed) = inbox::load(session.data()?, proposal)?;
	let change = parsed
		.change(change_id)
		.ok_or_else(|| CoreError::NotFound {
			entity: "change",
			id: change_id.to_owned(),
		})?
		.clone();
	let state = match decision(session.data()?, proposal, change_id) {
		Some(ProposalDecision::Approved) => ProposalChangeState::Approved,
		Some(ProposalDecision::Rejected) => ProposalChangeState::Rejected,
		None => ProposalChangeState::Pending,
	};
	let mut card = blank(&change.id, &change.op, &change.reason, state);
	let op = match &change.body {
		Ok(op) => op.clone(),
		Err(problem) => return Ok(refused(card, problem.message(&change.op))),
	};
	if state != ProposalChangeState::Pending {
		return Ok(Built { card, op: None });
	}
	let picks: Vec<Pick> = picks
		.iter()
		.filter(|pick| pick.change_id == change.id)
		.filter_map(|pick| {
			Slot::from_str(&pick.slot).ok().map(|slot| Pick {
				slot,
				id: pick.id.clone(),
			})
		})
		.collect();
	let words = session.with_sheet_and_classification(today, |data, sheet, classification| {
		vocabulary(data, sheet, classification, &parsed)
	})?;
	let (resolved, stale) = match resolve(&op, &words, &picks, &()) {
		Check::Ready { op, stale } => (op, stale),
		Check::Invalid(message) => return Ok(refused(card, message)),
		Check::Unresolved(list) => {
			card.status = ProposalCardStatus::NeedsPick {
				unresolved: list
					.into_iter()
					.map(|item| ProposalUnresolved {
						slot: item.slot.to_string(),
						kind: ref_kind(item.kind),
						asked: item.asked,
						choices: item
							.candidates
							.into_iter()
							.map(|(id, label)| ProposalChoice { id, label })
							.collect(),
						closest: item.closest,
					})
					.collect(),
			};
			card.fingerprint = fingerprint(&card);
			return Ok(Built { card, op: None });
		}
	};
	let data = session.data()?;
	card.stale = stale.iter().map(|item| stale_line(data, item)).collect();
	let current = today.year_month();
	let month = match &resolved {
		ResolvedOp::BudgetSet { month, .. } | ResolvedOp::BudgetMove { month, .. } => Some(*month),
		ResolvedOp::TransactionCategorize { transaction_id, .. } => {
			transaction_month(data, transaction_id)
		}
		ResolvedOp::GoalCreate { .. }
		| ResolvedOp::GoalUpdate { .. }
		| ResolvedOp::RuleCreate { .. } => None,
	};
	card.month = month.map(crate::Month::from);
	let inner = match command(data, &resolved) {
		Ok(inner) => inner,
		Err(error) => return Ok(refused(card, error_text(&error))),
	};
	let in_sheet = session.with_sheet(today, |_, sheet| Ok(sheet.months().to_vec()))?;
	if month.is_some_and(|month| !in_sheet.contains(&month)) {
		return Ok(refused(card, NOT_IN_BUDGET));
	}
	let months: BTreeSet<YearMonth> = month.into_iter().chain([current]).collect();
	let goals = matches!(
		resolved,
		ResolvedOp::GoalCreate { .. } | ResolvedOp::GoalUpdate { .. }
	);
	let row = match &resolved {
		ResolvedOp::TransactionCategorize { transaction_id, .. } => Some(transaction_id.clone()),
		_ => None,
	};
	let (before, after) = session.on_a_copy(&inner, today, |data, sheet, classification| {
		read(data, sheet, classification, &months, goals, row.as_deref())
	})?;
	let after = match after {
		Ok(after) => after,
		Err(error) => return Ok(refused(card, error_text(&error))),
	};
	let data = session.data()?;
	let shown: Vec<YearMonth> = match month {
		Some(month) if month < current => vec![month, current],
		Some(month) => vec![month],
		None => Vec::new(),
	};
	let mut envelopes_shown: Vec<String> = Vec::new();
	match &resolved {
		ResolvedOp::BudgetSet { category_id, .. } => envelopes_shown.push(category_id.clone()),
		ResolvedOp::BudgetMove { from, to, .. } => {
			envelopes_shown.extend(from.iter().cloned());
			envelopes_shown.extend(to.iter().cloned());
		}
		ResolvedOp::TransactionCategorize { category_id, .. } => {
			if let Some(old) = before.row.as_ref().and_then(|row| row.category_id.clone()) {
				envelopes_shown.push(old);
			}
			if !envelopes_shown.contains(category_id) {
				envelopes_shown.push(category_id.clone());
			}
		}
		_ => {}
	}

	if let ResolvedOp::TransactionCategorize { transaction_id, .. } = &resolved {
		card.transaction = transaction(data, transaction_id);
		let (old, new) = (
			before.row.as_ref().and_then(|row| row.category_id.clone()),
			after.row.as_ref().and_then(|row| row.category_id.clone()),
		);
		card.figures.push(figure(
			"",
			"Category",
			text(category_name(data, old.as_deref())),
			text(category_name(data, new.as_deref())),
		));
		card.figures.push(figure(
			"",
			"Kind",
			optional(before.row.as_ref().and_then(|row| row.kind), text),
			optional(after.row.as_ref().and_then(|row| row.kind), text),
		));
	}
	if let Some(month) = month {
		let (Some(was), Some(now)) = (before.months.get(&month), after.months.get(&month)) else {
			return Ok(refused(card, NOT_IN_BUDGET));
		};
		let categorize = matches!(resolved, ResolvedOp::TransactionCategorize { .. });
		for id in &envelopes_shown {
			let (Some(a), Some(b)) = (was.envelopes.get(id), now.envelopes.get(id)) else {
				continue;
			};
			if categorize {
				card.figures.push(figure(
					&a.name,
					"Activity",
					amount(a.activity),
					amount(b.activity),
				));
			} else {
				card.figures.push(figure(
					&a.name,
					"Budgeted",
					amount(a.budgeted),
					amount(b.budgeted),
				));
			}
			if !a.is_income {
				card.figures.push(figure(
					&a.name,
					"Available",
					amount(a.available),
					amount(b.available),
				));
				let deepens = b.available < a.available;
				if b.available < 0 && (a.available >= 0 || deepens) {
					card.warnings.push(
						OVERSPENT
							.replace("{name}", &a.name)
							.replace("{amount}", &money_text(data, -b.available)),
					);
				}
			}
		}
		let mut changed = false;
		for shown_month in &shown {
			let (Some(a), Some(b)) = (
				before.months.get(shown_month),
				after.months.get(shown_month),
			) else {
				continue;
			};
			changed |= a.to_budget != b.to_budget;
			card.to_budget.push(ProposalToBudget {
				month: crate::Month::from(*shown_month),
				before: a.to_budget,
				after: b.to_budget,
			});
			if b.to_budget < 0 && (a.to_budget >= 0 || b.to_budget < a.to_budget) {
				card.warnings.push(
					OVERBUDGETED
						.replace("{amount}", &money_text(data, -b.to_budget))
						.replace("{month}", &crate::periods::month_year(*shown_month)),
				);
			}
		}
		let cross_envelope = matches!(
			resolved,
			ResolvedOp::BudgetMove {
				from: Some(_),
				to: Some(_),
				..
			}
		);
		card.approvable = !(cross_envelope && changed);
		if !changed {
			card.to_budget.clear();
			card.notes.push(NO_EFFECT.to_owned());
		}
		if month < current {
			card.notes.push(PAST_MONTH.to_owned());
		}
		let last_shown = shown.last().copied().unwrap_or(month);
		if after.last_month.is_some_and(|last| last > last_shown) {
			card.notes.push(LATER_MONTHS.to_owned());
		}
	} else {
		card.approvable = true;
	}

	match &resolved {
		ResolvedOp::GoalCreate { .. } => {
			let known: BTreeSet<&str> = before.goals.iter().map(|goal| goal.id.as_str()).collect();
			card.notes.push(NO_GOAL_BEFORE.to_owned());
			if let Some(goal) = after
				.goals
				.iter()
				.find(|goal| !known.contains(goal.id.as_str()))
			{
				goal_figures(&mut card, None, Some(goal));
			}
			card.notes.push(NO_EFFECT_GOAL.to_owned());
		}
		ResolvedOp::GoalUpdate { goal_id, .. } => {
			let find = |reading: &Reading| {
				reading
					.goals
					.iter()
					.find(|goal| &goal.id == goal_id)
					.cloned()
			};
			goal_figures(&mut card, find(&before).as_ref(), find(&after).as_ref());
			card.notes.push(NO_EFFECT_GOAL.to_owned());
		}
		ResolvedOp::RuleCreate {
			all,
			conditions,
			actions,
		} => {
			let draft = rule_draft(*all, conditions, actions);
			card.rule_matches = crate::rules::preview(
				data,
				&RuleSource::Draft {
					draft: draft.clone(),
				},
			)
			.ok()
			.map(|found| RULE_MATCHES.replace("{n}", &found.len().to_string()));
			card.rule = Some(draft);
			card.notes.push(NO_EFFECT_RULE.to_owned());
		}
		_ => {}
	}
	if amounts_unchecked(&op) {
		card.notes.push(UNCHECKED.to_owned());
	}
	card.large = large(&resolved, &before, &after, month.unwrap_or(current), data);
	card.fingerprint = fingerprint(&card);
	Ok(Built {
		card,
		op: Some(resolved),
	})
}

fn goal_value(label: &str, goal: &GoalSummary) -> ProposalValue {
	match label {
		"Target" => amount(goal.target),
		"Target date" => optional(goal.target_date.clone(), text),
		"Suggested monthly" => optional(goal.suggested_monthly, amount),
		"Months left" => optional(goal.months_left, |months| text(months.to_string())),
		_ => text(format!("{}%", goal.progress_percent)),
	}
}

/// DEBT-8's figures, each only when it exists before or after (PROP-3). A
/// new goal has no progress to compare.
fn goal_figures(
	card: &mut ProposalCard,
	before: Option<&GoalSummary>,
	after: Option<&GoalSummary>,
) {
	let subject = after
		.or(before)
		.map(|goal| goal.name.clone())
		.unwrap_or_default();
	for label in [
		"Target",
		"Target date",
		"Suggested monthly",
		"Months left",
		"Progress",
	] {
		if label == "Progress" && before.is_none() {
			continue;
		}
		let was = before.map_or(ProposalValue::Nothing, |goal| goal_value(label, goal));
		let now = after.map_or(ProposalValue::Nothing, |goal| goal_value(label, goal));
		if was == ProposalValue::Nothing && now == ProposalValue::Nothing {
			continue;
		}
		card.figures.push(figure(&subject, label, was, now));
	}
}

fn transaction(data: &BudgetData, id: &str) -> Option<ProposalTransaction> {
	let row = data.transactions.get(&TransactionId::new(id))?;
	let parent_date = match &row.split {
		veritas_domain::SplitRole::Child { parent } => data
			.transactions
			.get(parent)
			.map(|parent| parent.date.to_string()),
		_ => None,
	};
	Some(ProposalTransaction {
		id: id.to_owned(),
		date: row.date.to_string(),
		parent_date,
		payee: row
			.payee
			.as_ref()
			.and_then(|payee| data.payees.get(&PayeeId::new(payee.as_str())))
			.map(|payee| payee.name.clone()),
		account: data
			.accounts
			.get(&row.account)
			.map(|account| account.name.clone())
			.unwrap_or_default(),
		amount: row.amount.minor(),
	})
}

/// PROP-5: large when the measure is at least 5% of the month's budget
/// income, tested without division.
fn large(
	op: &ResolvedOp,
	before: &Reading,
	after: &Reading,
	month: YearMonth,
	data: &BudgetData,
) -> Vec<String> {
	let mut reasons = Vec::new();
	let measure: i128 = match op {
		ResolvedOp::BudgetSet { category_id, .. } => {
			let budgeted = |reading: &Reading| {
				reading
					.months
					.get(&month)
					.and_then(|read| read.envelopes.get(category_id))
					.map_or(0, |envelope| i128::from(envelope.budgeted))
			};
			(budgeted(after) - budgeted(before)).abs()
		}
		ResolvedOp::BudgetMove { amount, .. } => i128::from(*amount).abs(),
		ResolvedOp::GoalCreate { target, .. } => i128::from(*target).abs(),
		ResolvedOp::GoalUpdate {
			goal_id, target, ..
		} => {
			let old = before
				.goals
				.iter()
				.find(|goal| &goal.id == goal_id)
				.map_or(0, |goal| i128::from(goal.target));
			(i128::from(*target) - old).abs()
		}
		ResolvedOp::TransactionCategorize { transaction_id, .. } => data
			.transactions
			.get(&TransactionId::new(transaction_id.as_str()))
			.map_or(0, |row| i128::from(row.amount.minor()).abs()),
		ResolvedOp::RuleCreate { .. } => 0,
	};
	if measure > 0 {
		let income = before
			.months
			.get(&month)
			.map_or(0, |read| i128::from(read.budget_income));
		if income <= 0 {
			reasons.push(LARGE_NO_INCOME.to_owned());
		} else if 100 * measure >= 5 * income {
			reasons.push(LARGE_SHARE.to_owned());
		}
	}
	if matches!(op, ResolvedOp::TransactionCategorize { .. })
		&& before.row.as_ref().map(|row| row.kind) != after.row.as_ref().map(|row| row.kind)
	{
		reasons.push(LARGE_KIND.to_owned());
	}
	reasons
}

#[cfg(test)]
mod tests {
	use super::*;

	fn reading(income: i64) -> Reading {
		Reading {
			months: BTreeMap::from([(
				YearMonth::new(2027, 2).unwrap(),
				MonthRead {
					to_budget: 27_000,
					budget_income: income,
					envelopes: BTreeMap::new(),
				},
			)]),
			last_month: None,
			goals: Vec::new(),
			row: None,
		}
	}

	fn moved(amount: i64, income: i64) -> Vec<String> {
		let op = ResolvedOp::BudgetMove {
			month: YearMonth::new(2027, 2).unwrap(),
			from: None,
			to: Some("dining".to_owned()),
			amount,
		};
		let data = BudgetData::empty(veritas_domain::BudgetType::Envelope);
		large(
			&op,
			&reading(income),
			&reading(income),
			YearMonth::new(2027, 2).unwrap(),
			&data,
		)
	}

	#[test]
	fn e_6_the_large_boundary_is_five_percent_inclusive() {
		assert_eq!(moved(25_000, 500_000), vec![LARGE_SHARE.to_owned()]);
		assert!(moved(24_999, 500_000).is_empty());
		assert!(moved(3_820, 500_000).is_empty(), "E-1");
		assert_eq!(moved(30_000, 500_000), vec![LARGE_SHARE.to_owned()], "E-3");
	}

	#[test]
	fn e_12_no_income_makes_every_change_large() {
		assert_eq!(moved(100, 0), vec![LARGE_NO_INCOME.to_owned()]);
		assert_eq!(moved(100, -5), vec![LARGE_NO_INCOME.to_owned()]);
	}
}
