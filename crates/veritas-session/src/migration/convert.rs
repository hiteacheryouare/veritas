//! docs/finance/debt.md GOAL-11 and GOAL-12: turn one envelope into a goal
//! and a goal back into an envelope, outside the wizard.

use veritas_domain::{
	BudgetData, CategoryGroupId, CategoryId, CategoryKind, CivilDate, CoreError, GoalId,
	GoalRemoval, GoalStatus, Money, Row, is_goal_icon,
};
use veritas_engine::EnvelopeSheet;
use veritas_reports::Decision;

use super::apply::{Edits, goal_rows};
use super::goal::{Source, goals_group, preview, s1};
use super::revert::{RevertPlan, prior, revert_goal};
use super::{Conversion, GoalPreview, Inputs, Suggestion, kind};
use crate::categories;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct GoalOffer {
	pub name: String,
	/// GOAL-11.1's sentence. Nothing is written while it is set.
	pub refusal: Option<String>,
	/// GOAL-11.2: the first S1 source, prefilled.
	pub target: Option<Money>,
	pub target_date: Option<CivilDate>,
	/// The other sources, with their figures, when they disagree.
	pub other_sources: Vec<(String, Money, Option<CivilDate>)>,
	/// `available` for the current month: "Holds {available} now."
	pub available: Money,
	/// Primary on-to-off transfers out of the envelope in the last 12 months.
	pub moved_off_budget: Money,
	/// Actual already holds the target (`#goal` line or long-term goal).
	pub target_in_actual: bool,
	/// A new "Goals" group is made after the others.
	pub makes_goals_group: bool,
	/// The Goals group is hidden: its name, for the consent question.
	pub hidden_goals_group: Option<String>,
	pub preview: Option<GoalPreview>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct GoalRequest {
	pub category: CategoryId,
	pub target: Money,
	pub target_date: Option<CivilDate>,
	pub icon: Option<String>,
	pub color: Option<String>,
	pub write_note_in_actual: bool,
	pub consent_show_goals_group: bool,
}

fn refuse(message: impl Into<String>) -> CoreError {
	CoreError::Invalid(message.into())
}

/// GOAL-11.1, in its table's order. `None` means the envelope may be turned.
fn refusal(data: &BudgetData, id: &CategoryId) -> Result<Option<String>, CoreError> {
	let category = data
		.categories
		.get(id)
		.filter(|category| !category.tombstone)
		.ok_or_else(|| refuse("That envelope no longer exists."))?;
	if data.goals.values().any(|goal| &goal.category == id) {
		return Err(refuse(format!("{} is already a goal.", category.name)));
	}
	let income_group = data
		.category_groups
		.get(&category.group)
		.is_some_and(|group| group.is_income);
	if category.is_income || income_group {
		return Ok(Some("An income envelope can't be a goal.".to_owned()));
	}
	let kind = match data.category_kind(id) {
		CategoryKind::DebtPrincipal => Some("debt paydown"),
		CategoryKind::Savings => Some("savings"),
		CategoryKind::Income => return Ok(Some("An income envelope can't be a goal.".to_owned())),
		CategoryKind::Expense => None,
	};
	if let Some(kind) = kind {
		return Ok(Some(format!(
			"{} counts as {kind}, and only a spending envelope can be a goal.",
			category.name
		)));
	}
	let archived = data
		.category_meta
		.get(id)
		.is_some_and(|meta| meta.archived_on.is_some());
	if archived {
		return Ok(Some(format!(
			"{} is archived, so bring it back before turning it into a goal.",
			category.name
		)));
	}
	if category.hidden {
		return Ok(Some(format!(
			"Show {} before turning it into a goal.",
			category.name
		)));
	}
	let clash = goals_group(data).is_some_and(|goals| {
		goals.id != category.group
			&& categories::ensure_free_name(data, &goals.id, &category.name, Some(id)).is_err()
	});
	Ok(clash.then(|| {
		format!(
			"The Goals group already has an envelope named {}. Rename one of them first.",
			category.name
		)
	}))
}

/// What the Turn into Goal sheet shows for one envelope (GOAL-11.2).
pub fn goal_offer(inputs: &Inputs<'_>, category: &CategoryId) -> Result<GoalOffer, CoreError> {
	let data = inputs.data;
	let refusal = refusal(data, category)?;
	let name = data
		.categories
		.get(category)
		.map(|category| category.name.clone())
		.unwrap_or_default();
	let targets = s1(data, category);
	let first = targets.first();
	let other_sources = targets
		.iter()
		.skip(1)
		.filter(|other| {
			first.is_some_and(|first| other.amount != first.amount || other.date != first.date)
		})
		.map(|other| (other.source.words().to_owned(), other.amount, other.date))
		.collect();
	let month = inputs.today.year_month();
	let available = inputs
		.sheet
		.category(month, category)
		.map_or(Money::ZERO, |cell| cell.balance);
	let window = kind::window(inputs.today)?;
	let moved = inputs
		.classification
		.rows()
		.iter()
		.filter(|row| {
			row.is_primary()
				&& row.decision == Decision::CapitalizedExpense
				&& row.category.as_ref() == Some(category)
				&& window.contains(row.date)
		})
		.try_fold(Money::ZERO, |sum, row| sum.checked_sub(row.amount))?;
	let goals = goals_group(data);
	let target = first.map(|first| first.amount);
	let target_date = first.and_then(|first| first.date);
	Ok(GoalOffer {
		name,
		refusal,
		target,
		target_date,
		other_sources,
		available,
		moved_off_budget: moved,
		target_in_actual: first
			.is_some_and(|first| matches!(first.source, Source::Note | Source::LongGoal)),
		makes_goals_group: goals.is_none(),
		hidden_goals_group: goals
			.filter(|goals| goals.hidden)
			.map(|goals| goals.name.clone()),
		preview: preview(inputs, category, target, target_date)?,
	})
}

/// GOAL-11.3: the Goals group, the move, the goal row and the record, as one
/// command. Needs only the budget and its sheet.
pub fn turn_into_goal(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	request: &GoalRequest,
) -> Result<Vec<Row>, CoreError> {
	if let Some(reason) = refusal(data, &request.category)? {
		return Err(refuse(reason));
	}
	if request.target <= Money::ZERO {
		return Err(refuse("Enter a target above 0."));
	}
	if let Some(icon) = &request.icon
		&& !is_goal_icon(icon)
	{
		return Err(refuse("Choose a symbol or one emoji."));
	}
	let name = data
		.categories
		.get(&request.category)
		.map(|category| category.name.clone())
		.unwrap_or_default();
	let mut suggestion = Suggestion::new(Conversion::Goal, request.category.as_str(), &name);
	suggestion.proposed.target = Some(request.target);
	suggestion.target_in_actual = s1(data, &request.category)
		.first()
		.is_some_and(|first| matches!(first.source, Source::Note | Source::LongGoal));
	let edits = Edits {
		target: Some(request.target),
		target_date: request.target_date,
		write_note_in_actual: request.write_note_in_actual,
		..Edits::default()
	};
	let mut rows = goal_rows(
		data,
		sheet,
		&[(&suggestion, &edits)],
		request.consent_show_goals_group,
	)?;
	for row in &mut rows {
		if let Row::Goal(goal) = row {
			goal.icon = request.icon.clone();
			goal.color = request.color.clone();
		}
	}
	Ok(rows)
}

/// What the Turn into Envelope confirm says (GOAL-12.4), as facts.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct EnvelopeOffer {
	pub name: String,
	pub refusal: Option<String>,
	pub target: Money,
	/// The group it moves back to, when its record names one that exists.
	pub group_name: Option<String>,
	pub reached_year: Option<i32>,
	pub note_removed: bool,
	pub note_stays: bool,
}

fn goal_and_name<'a>(
	data: &'a BudgetData,
	id: &GoalId,
) -> Result<(&'a veritas_domain::Goal, String), CoreError> {
	let goal = data
		.goals
		.get(id)
		.ok_or_else(|| refuse("That goal no longer exists."))?;
	let name = data
		.categories
		.get(&goal.category)
		.map(|category| category.name.clone())
		.unwrap_or_default();
	Ok((goal, name))
}

pub fn envelope_offer(inputs: &Inputs<'_>, id: &GoalId) -> Result<EnvelopeOffer, CoreError> {
	let data = inputs.data;
	let (goal, name) = goal_and_name(data, id)?;
	let key = Conversion::Goal.key(goal.category.as_str());
	let recorded = data.migration_applied.contains_key(&key);
	let refusal = (goal.status == GoalStatus::Closed)
		.then(|| format!("{name} is closed. Reopen it before turning it back into an envelope."));
	let group_name = recorded
		.then(|| prior(inputs, &key).ok())
		.flatten()
		.and_then(|(_, _, prior)| {
			prior
				.get("group")
				.and_then(serde_json::Value::as_str)
				.map(CategoryGroupId::new)
		})
		.and_then(|group| data.category_groups.get(&group))
		.filter(|group| !group.tombstone && !group.is_income)
		.map(|group| group.name.clone());
	let has_line = |text: Option<&str>| {
		text.is_some_and(|text| {
			text.lines().any(|line| {
				line.find('#')
					.is_some_and(|at| line[at..].starts_with("#goal"))
			})
		})
	};
	let before = data
		.notes
		.get(goal.category.as_str())
		.and_then(|note| note.as_deref());
	let after_rows = match turn_into_envelope(inputs, id, None) {
		Ok(RevertPlan::Rows { rows, .. }) => rows,
		_ => Vec::new(),
	};
	let after = after_rows
		.iter()
		.find_map(|row| match row {
			Row::Note(note) if note.id == goal.category.as_str() => Some(note.text.as_deref()),
			_ => None,
		})
		.unwrap_or(before);
	Ok(EnvelopeOffer {
		name,
		refusal,
		target: goal.target,
		group_name,
		reached_year: goal.reached_month.map(|month| month.year()),
		note_removed: has_line(before) && !has_line(after),
		note_stays: has_line(after),
	})
}

/// GOAL-12.2. A goal with a record goes back as MIG-4.7's Revert does. One
/// made with New goal loses its row and stays in the Goals group.
pub fn turn_into_envelope(
	inputs: &Inputs<'_>,
	id: &GoalId,
	group: Option<&CategoryGroupId>,
) -> Result<RevertPlan, CoreError> {
	let data = inputs.data;
	let (goal, name) = goal_and_name(data, id)?;
	if goal.status == GoalStatus::Closed {
		return Err(refuse(format!(
			"{name} is closed. Reopen it before turning it back into an envelope."
		)));
	}
	let key = Conversion::Goal.key(goal.category.as_str());
	if data.migration_applied.contains_key(&key) {
		let (_, _, prior) = prior(inputs, &key)?;
		return revert_goal(inputs, &key, &goal.category, &prior, group);
	}
	Ok(RevertPlan::Rows {
		rows: vec![Row::GoalRemoval(GoalRemoval {
			id: id.clone(),
			goal: None,
		})],
		notes: Vec::new(),
	})
}
