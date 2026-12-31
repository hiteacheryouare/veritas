use std::collections::{BTreeMap, BTreeSet};
use std::str::FromStr;

use veritas_bridge::proposal::{Check, Kind, Op, Pick, Problem, ResolvedOp, Slot, Stale, resolve};
use veritas_domain::{
	BudgetData, CivilDate, CoreError, Money, ProposalDecision, ProposalId, TransactionId,
	TransactionKind, YearMonth,
};
use veritas_engine::EnvelopeSheet;
use veritas_reports::{Classification, ClassifiedRow};
use veritas_session::csv_import::money_text;
use veritas_session::{Backend, Session as CoreSession};

use super::commands::{command, rule_draft};
use super::group::KeptGroups;
use super::inbox::{self, decision, load, source, time_text};
use super::summary::{Filing, GoalBefore, UNREADABLE, Writer, counts_as};
use super::vocabulary::{transaction_month, vocabulary};
use super::{
	ProposalCard, ProposalCardStatus, ProposalChangeState, ProposalChoice, ProposalDetail,
	ProposalFigure, ProposalPick, ProposalRefKind, ProposalToBudget, ProposalTransaction,
	ProposalUnresolved, ProposalValue,
};
use crate::budget::{MoneyTone, budget_month, civil_date};
use crate::goals::{GoalSummary, goal_list};
use crate::rules::RuleSource;

pub(super) const NOT_IN_BUDGET: &str = "That month isn't in this budget.";
pub(super) const LATER_MONTHS: &str =
	"Later months build on this one, so their figures can change too.";
pub(super) const PAST_MONTH: &str = "This changes a month that's already over.";
pub(super) const NO_EFFECT: &str = "To Budget stays the same.";
pub(super) const NO_EFFECT_GOAL: &str = NO_EFFECT;
pub(super) const NO_EFFECT_RULE: &str = "To Budget stays the same for now.";
pub(super) const NO_GOAL_BEFORE: &str = "This is a new goal, and it gets its own envelope.";
pub(super) const OVERSPENT: &str = "This leaves {name} overspent by {amount} in {month}.";
pub(super) const OVERBUDGETED: &str =
	"This leaves To Budget {amount} below zero in {month}, so more is budgeted than you have.";
pub(super) const STALE: &str = "{what} was {x} when the AI app looked, and it's {y} now.";
pub(super) const UNCHECKED: &str = "The AI app didn't say which amounts it saw, so we couldn't check whether they've changed since.";
pub(super) const LARGE_SHARE: &str =
	"This is a large change, worth at least 5% of the income in the month's budget.";
pub(super) const LARGE_NO_INCOME: &str = "We count this as a large change because the month has no income in its budget to compare it with.";
pub(super) const LARGE_KIND: &str = "This changes how the transaction counts in your reports.";
pub(super) const RULE_MATCHES: &str =
	"{n} transactions you already have match this rule, and adding it won't change them.";
pub(super) const RULE_MATCHES_ONE: &str =
	"1 transaction you already have matches this rule, and adding it won't change it.";
pub(super) const RULE_MATCHES_NONE: &str =
	"None of the transactions you already have match this rule.";
/// A change the AI app wrote wrongly. What follows is the reason, for the app.
const MISWRITTEN: &str =
	"The AI app made a mistake in this change. Ask it to try again, and tell it this: ";

pub(super) const NO_ENVELOPE: &str = "Uncategorized";
pub(super) const NO_DATE: &str = "not set";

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
	tone: MoneyTone,
}

#[derive(Clone, Debug, PartialEq, Eq)]
struct MonthRead {
	to_budget: i64,
	to_budget_tone: MoneyTone,
	budget_income: i64,
	envelopes: BTreeMap<String, Envelope>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
struct Row {
	category_id: Option<String>,
	kind: Option<TransactionKind>,
	counts_as: Option<&'static str>,
}

#[derive(Clone, Debug)]
struct Reading {
	months: BTreeMap<YearMonth, MonthRead>,
	last_month: Option<YearMonth>,
	goals: Vec<GoalSummary>,
	row: Option<Row>,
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
							tone: envelope.tone,
						},
					)
				})
			})
			.collect();
		read_months.insert(
			*month,
			MonthRead {
				to_budget: read.to_budget,
				to_budget_tone: read.to_budget_tone,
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
					.and_then(|row| super::commands::filed_in(data, row))
					.map(ToString::to_string),
				kind: classification.get(&id).map(ClassifiedRow::kind),
				counts_as: classification.get(&id).map(counts_as),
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
		after_tone: None,
	}
}

fn filed(writer: &Writer<'_>, category: Option<&str>) -> String {
	category.map_or_else(|| NO_ENVELOPE.to_owned(), |id| writer.envelope(id))
}

/// Money out, positive, as the Budget screen shows it (PROP-2.3).
fn spent(activity: i64) -> Result<i64, CoreError> {
	Ok(Money::from_minor(activity).checked_neg()?.minor())
}

/// Which figure moved, by the name the card gives it.
fn moved(writer: &Writer<'_>, op: &ResolvedOp, stale: &Stale) -> String {
	let end = |id: Option<&str>| id.map_or_else(String::new, |id| writer.envelope(id));
	match (stale, op) {
		(Stale::Category { .. }, _) => "The envelope".to_owned(),
		(_, ResolvedOp::BudgetSet { category_id, .. }) => match stale {
			Stale::Money {
				field: "budgeted", ..
			} => format!("What's budgeted for {}", end(Some(category_id))),
			_ => format!("What's available in {}", end(Some(category_id))),
		},
		(
			Stale::Money {
				field: "toBudget", ..
			},
			_,
		) => "To Budget".to_owned(),
		(Stale::Money { field, .. }, ResolvedOp::BudgetMove { from, to, .. }) => {
			let id = if *field == "fromAvailable" { from } else { to };
			format!("What's available in {}", end(id.as_deref()))
		}
		(_, ResolvedOp::GoalUpdate { goal_id, .. }) => {
			let name = writer
				.goal(goal_id)
				.unwrap_or_else(|| "this goal".to_owned());
			if matches!(stale, Stale::TargetDate { .. }) {
				format!("The target date for {name}")
			} else {
				format!("The target for {name}")
			}
		}
		_ => "The transaction's amount".to_owned(),
	}
}

fn stale_line(writer: &Writer<'_>, op: &ResolvedOp, stale: &Stale) -> String {
	let data = writer.data;
	let (x, y) = match stale {
		Stale::Money { expected, now, .. } => {
			(money_text(data, expected.cents), money_text(data, *now))
		}
		Stale::Category { expected, now } => (
			filed(writer, expected.as_deref()),
			filed(writer, now.as_deref()),
		),
		Stale::TargetDate { expected, now } => {
			let date = |date: &Option<CivilDate>| {
				date.map_or_else(|| NO_DATE.to_owned(), |date| writer.day(date))
			};
			(date(expected), date(now))
		}
	};
	STALE
		.replace("{what}", &moved(writer, op, stale))
		.replace("{x}", &x)
		.replace("{y}", &y)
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
		"{}|{:?}|{:?}|{:?}|{:?}|{:?}|{:?}",
		card.summary,
		card.status,
		card.figures,
		card.to_budget,
		card.stale,
		card.warnings,
		card.transaction
	);
	hash(&text)
}

pub(super) fn hash(text: &str) -> String {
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
		summary: UNREADABLE.to_owned(),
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
		counted_before: None,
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
	kept: &mut KeptGroups,
) -> Result<ProposalDetail, CoreError> {
	let id = ProposalId::new(proposal_id);
	let (stored, parsed) = load(session.data()?, &id)?;
	let header = (stored.source, stored.received_at);
	let mut built = Vec::new();
	for change in &parsed.changes {
		built.push(build(session, &id, &change.id, today, picks)?);
	}
	let groups = super::group::groups(session, &id, &built, today, picks, kept)?;
	Ok(ProposalDetail {
		id: proposal_id.to_owned(),
		title: parsed.title.clone(),
		source: source(header.0),
		received_at: time_text(header.1),
		as_of: parsed.based_on.as_of.clone(),
		cards: built.into_iter().map(|built| built.card).collect(),
		groups,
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
		Err(Problem::Invalid(reason)) => return Ok(refused(card, format!("{MISWRITTEN}{reason}"))),
		Err(Problem::Worded { card: plain, .. }) => {
			return Ok(refused(card, format!("{MISWRITTEN}{plain}")));
		}
		Err(problem) => return Ok(refused(card, problem.message())),
	};
	let words = session.with_sheet_and_classification(today, |data, sheet, classification| {
		vocabulary(data, sheet, classification, &parsed)
	})?;
	card.summary = Writer {
		data: session.data()?,
		today,
	}
	.asked(&op, &words);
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
	let (resolved, stale) = match resolve(&op, &words, &picks, &()) {
		Check::Ready { op, stale } => (op, stale),
		Check::Invalid(message) => return Ok(refused(card, message)),
		Check::Worded { card: plain, .. } => return Ok(refused(card, plain.to_owned())),
		Check::Unresolved(list) => {
			let writer = Writer {
				data: session.data()?,
				today,
			};
			let title = |kind: Kind, id: String, label: String| {
				let label = match kind {
					Kind::Goal => writer.goal(&id).unwrap_or(label),
					Kind::Account => writer.account(&id),
					Kind::Category | Kind::Payee => label,
				};
				ProposalChoice { id, label }
			};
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
							.map(|(id, label)| title(item.kind, id, label))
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
	let writer = Writer { data, today };
	card.stale = stale
		.iter()
		.map(|item| stale_line(&writer, &resolved, item))
		.collect();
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
	let writer = Writer { data, today };
	let shown = month.map_or_else(Vec::new, |month| to_budget_months(month, current));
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
		card.transaction = transaction(&writer, transaction_id);
		let kinds = (
			before.row.as_ref().and_then(|row| row.kind),
			after.row.as_ref().and_then(|row| row.kind),
		);
		if kinds.0 != kinds.1 {
			card.counted_before = before
				.row
				.as_ref()
				.and_then(|row| row.counts_as)
				.map(str::to_owned);
		}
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
			let name = writer.envelope(id);
			if categorize && b.is_income {
				card.figures.push(figure(
					&name,
					"Received",
					amount(a.activity),
					amount(b.activity),
				));
			} else if categorize {
				card.figures.push(figure(
					&name,
					"Spent",
					amount(spent(a.activity)?),
					amount(spent(b.activity)?),
				));
			} else {
				card.figures.push(figure(
					&name,
					"Budgeted",
					amount(a.budgeted),
					amount(b.budgeted),
				));
			}
			if !a.is_income {
				card.figures.push(ProposalFigure {
					after_tone: Some(b.tone),
					..figure(&name, "Available", amount(a.available), amount(b.available))
				});
				let deepens = b.available < a.available;
				if b.available < 0 && (a.available >= 0 || deepens) {
					card.warnings.push(
						OVERSPENT
							.replace("{name}", &name)
							.replace("{amount}", &money_text(data, -b.available))
							.replace("{month}", &veritas_forecast::month_name(month)),
					);
				}
			}
		}
		let (to_budget, below_zero) = to_budget_change(&before, &after, &shown, data, OVERBUDGETED);
		let changed = !to_budget.is_empty();
		card.to_budget = to_budget;
		card.warnings.extend(below_zero);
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
				goal_figures(&writer, &mut card, None, Some(goal));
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
			goal_figures(
				&writer,
				&mut card,
				find(&before).as_ref(),
				find(&after).as_ref(),
			);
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
			.map(|found| match found.len() {
				0 => RULE_MATCHES_NONE.to_owned(),
				1 => RULE_MATCHES_ONE.to_owned(),
				n => RULE_MATCHES.replace("{n}", &n.to_string()),
			});
			card.rule = Some(draft);
			card.notes.push(NO_EFFECT_RULE.to_owned());
		}
		_ => {}
	}
	if amounts_unchecked(&op) {
		card.notes.push(UNCHECKED.to_owned());
	}
	card.summary = summary(&writer, &resolved, &before, &after, month);
	card.large = large(&resolved, &before, &after, month.unwrap_or(current), data);
	card.fingerprint = fingerprint(&card);
	Ok(Built {
		card,
		op: Some(resolved),
	})
}

/// PROP-2.6: the months whose To Budget a change in `month` is compared for.
fn to_budget_months(month: YearMonth, current: YearMonth) -> Vec<YearMonth> {
	if month < current {
		vec![month, current]
	} else {
		vec![month]
	}
}

/// To Budget where it changes, and `below_zero` for each month it takes below
/// zero or further below (PROP-3.4).
fn to_budget_change(
	before: &Reading,
	after: &Reading,
	shown: &[YearMonth],
	data: &BudgetData,
	below_zero: &str,
) -> (Vec<ProposalToBudget>, Vec<String>) {
	let (mut pairs, mut warnings) = (Vec::new(), Vec::new());
	for month in shown {
		let (Some(a), Some(b)) = (before.months.get(month), after.months.get(month)) else {
			continue;
		};
		if a.to_budget != b.to_budget {
			pairs.push(ProposalToBudget {
				month: crate::Month::from(*month),
				before: a.to_budget,
				after: b.to_budget,
				after_tone: b.to_budget_tone,
			});
		}
		if b.to_budget < 0 && b.to_budget < a.to_budget {
			warnings.push(
				below_zero
					.replace("{amount}", &money_text(data, -b.to_budget))
					.replace("{month}", &veritas_forecast::month_name(*month)),
			);
		}
	}
	(pairs, warnings)
}

/// PROP-11.5: To Budget with all of `command` applied to a scratch copy.
pub(super) fn to_budget_together<B: Backend>(
	session: &mut CoreSession<B>,
	command: &impl veritas_session::Command,
	month: YearMonth,
	today: CivilDate,
	below_zero: &str,
) -> Result<(Vec<ProposalToBudget>, Vec<String>), CoreError> {
	let shown = to_budget_months(month, today.year_month());
	let months: BTreeSet<YearMonth> = shown.iter().copied().collect();
	let (before, after) = session.on_a_copy(command, today, |data, sheet, classification| {
		read(data, sheet, classification, &months, false, None)
	})?;
	Ok(to_budget_change(
		&before,
		&after?,
		&shown,
		session.data()?,
		below_zero,
	))
}

/// PROP-9.3's sentence, from the same two reads the figures come from.
fn summary(
	writer: &Writer<'_>,
	op: &ResolvedOp,
	before: &Reading,
	after: &Reading,
	month: Option<YearMonth>,
) -> String {
	let budgeted = match op {
		ResolvedOp::BudgetSet { category_id, .. } => month
			.and_then(|month| before.months.get(&month))
			.and_then(|read| read.envelopes.get(category_id))
			.map(|envelope| envelope.budgeted),
		_ => None,
	};
	let goal = match op {
		ResolvedOp::GoalUpdate { goal_id, .. } => {
			before.goals.iter().find(|goal| &goal.id == goal_id)
		}
		_ => None,
	};
	let goal = goal.map(|goal| GoalBefore {
		name: writer.goal(&goal.id).unwrap_or_else(|| goal.name.clone()),
		target: goal.target,
		target_date: goal_date(goal),
	});
	let kind = |reading: &Reading| reading.row.as_ref().and_then(|row| row.kind);
	let filing = Filing {
		old_category: before
			.row
			.as_ref()
			.and_then(|row| row.category_id.as_deref()),
		now_counts_as: after
			.row
			.as_ref()
			.and_then(|row| row.counts_as)
			.filter(|_| kind(before) != kind(after)),
	};
	writer.ready(op, budgeted, goal.as_ref(), &filing)
}

fn goal_date(goal: &GoalSummary) -> Option<CivilDate> {
	goal.target_date
		.as_deref()
		.and_then(|text| civil_date(text).ok())
}

fn goal_value(writer: &Writer<'_>, label: &str, goal: &GoalSummary) -> ProposalValue {
	match label {
		"Target" => amount(goal.target),
		"Target date" => optional(goal_date(goal), |date| text(writer.day(date))),
		"Needed this month" => optional(goal.suggested_monthly, amount),
		"Months left" => optional(goal.months_left, |months| text(months.to_string())),
		_ => text(format!("{}%", goal.progress_percent)),
	}
}

/// DEBT-8's figures, each only when it exists before or after (PROP-3). A
/// new goal has no progress to compare.
fn goal_figures(
	writer: &Writer<'_>,
	card: &mut ProposalCard,
	before: Option<&GoalSummary>,
	after: Option<&GoalSummary>,
) {
	let subject = after
		.or(before)
		.map(|goal| writer.goal(&goal.id).unwrap_or_else(|| goal.name.clone()))
		.unwrap_or_default();
	for label in [
		"Target",
		"Target date",
		"Needed this month",
		"Months left",
		"Progress",
	] {
		if label == "Progress" && before.is_none() {
			continue;
		}
		let was = before.map_or(ProposalValue::Nothing, |goal| {
			goal_value(writer, label, goal)
		});
		let now = after.map_or(ProposalValue::Nothing, |goal| {
			goal_value(writer, label, goal)
		});
		if was == ProposalValue::Nothing && now == ProposalValue::Nothing {
			continue;
		}
		card.figures.push(figure(&subject, label, was, now));
	}
}

fn transaction(writer: &Writer<'_>, id: &str) -> Option<ProposalTransaction> {
	let data = writer.data;
	let row = data.transactions.get(&TransactionId::new(id))?;
	Some(ProposalTransaction {
		id: id.to_owned(),
		day: writer.day(row.date),
		payee: writer.row_payee(row),
		account: writer.account(row.account.as_str()),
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
					to_budget_tone: MoneyTone::Available,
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
