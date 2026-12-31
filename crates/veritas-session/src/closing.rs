//! Closing an envelope (docs/finance/to-budget.md TB-13) and covering an
//! overspent one from several places (TB-14). The split itself lives in
//! `veritas_engine::split`; this previews it and plans the rows it writes.

use veritas_domain::{
	BudgetData, BudgetType, CategoryId, CoreError, GoalStatus, Money, Row, RuleId, ScheduleId,
	YearMonth,
};
use veritas_engine::split::{self, SplitRow};
use veritas_engine::{BudgetEditor, BudgetWrites, Envelope, EnvelopeSheet};
use veritas_rules::RuleActions;

use crate::categories;
use crate::writes::{applied, rows};

/// A row as the sheet holds it: no place until one is chosen, and no amount
/// when it takes whatever the others leave.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DraftRow {
	pub place: Option<Envelope>,
	pub amount: Option<Money>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RowPreview {
	pub amount: Money,
	/// `None` until the row has a place.
	pub place: Option<PlacePreview>,
}

/// One place's available, or To Budget's figure, before and after its row.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PlacePreview {
	pub place: Envelope,
	pub before: Money,
	pub after: Money,
}

impl PlacePreview {
	/// TB-13.6: still, or newly, below 0 once the row has moved.
	pub fn warns(&self) -> bool {
		self.after < Money::ZERO
	}
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SplitPreview {
	/// The envelope's available: above 0 is shared out, below 0 is covered.
	pub balance: Money,
	/// The balance's size less the rows. Negative when they come to too much.
	pub unassigned: Money,
	/// In the order given.
	pub rows: Vec<RowPreview>,
}

impl SplitPreview {
	/// TB-13.7: it adds up and every row has a place, so it can be saved.
	pub fn ready(&self) -> bool {
		self.unassigned == Money::ZERO && self.rows.iter().all(|row| row.place.is_some())
	}
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ClosePreview {
	pub split: SplitPreview,
	pub later_budget: Vec<(YearMonth, Money)>,
	pub later_total: Money,
	/// Where later months go when nobody chose (TB-13.8).
	pub later_default: Envelope,
	/// The first later month the closed envelope would end below 0 (TB-13.9).
	pub below_zero: Option<(YearMonth, Money)>,
	/// Active schedules and rules that file into the envelope (TB-13.14).
	pub schedules: Vec<(ScheduleId, Option<String>)>,
	pub rules: Vec<RuleId>,
}

impl ClosePreview {
	/// TB-13.13: nothing now and nothing later, so archiving needs no sheet.
	pub fn holds_nothing(&self) -> bool {
		self.split.balance == Money::ZERO && self.later_budget.is_empty()
	}
}

/// TB-13's sheet as it stands. The rows can be unfinished. `later_place` is
/// where budget in later months would move, `None` when it stays.
pub fn close_preview(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	category: &CategoryId,
	rows: &[DraftRow],
	later_place: Option<&Envelope>,
) -> Result<ClosePreview, CoreError> {
	split::check_shareable(data, category)?;
	let month = sheet.today().year_month();
	let later_budget = later_budget(data, sheet, category, month);
	let (split, after) = split_preview(data, sheet, category, month, rows, |writes| {
		extend(
			writes,
			later_writes(data, sheet, category, &later_budget, later_place)?,
		);
		Ok(())
	})?;
	let below_zero = after
		.months()
		.iter()
		.filter(|later| **later > month)
		.map(|later| (*later, available(&after, category, *later)))
		.find(|(_, balance)| *balance < Money::ZERO);
	let (schedules, rules) = filing_into(data, category);
	Ok(ClosePreview {
		split,
		later_total: Money::checked_sum(later_budget.iter().map(|(_, amount)| *amount))?,
		later_budget,
		later_default: match rows {
			[
				DraftRow {
					place: Some(only), ..
				},
			] => only.clone(),
			_ => Envelope::ToBudget,
		},
		below_zero,
		schedules,
		rules,
	})
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CoverPreview {
	pub split: SplitPreview,
	pub later_shortfall: Option<LaterShortfall>,
}

/// The first later month the cover would newly take a place below 0, and where
/// it would end (TB-14.6).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LaterShortfall {
	pub place: Envelope,
	pub month: YearMonth,
	pub amount: Money,
}

/// TB-14's dialog as it stands, for `month` rather than today's.
pub fn cover_preview(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	category: &CategoryId,
	month: YearMonth,
	rows: &[DraftRow],
) -> Result<CoverPreview, CoreError> {
	check_coverable(data, category)?;
	check_overspent(sheet, category, month)?;
	let (split, after) = split_preview(data, sheet, category, month, rows, |_| Ok(()))?;
	Ok(CoverPreview {
		later_shortfall: later_shortfall(sheet, &after, month, rows),
		split,
	})
}

/// TB-14.6: To Budget is watched even when no row uses it, because an
/// envelope's overspending can come out of it a month later.
fn later_shortfall(
	before: &EnvelopeSheet,
	after: &EnvelopeSheet,
	month: YearMonth,
	rows: &[DraftRow],
) -> Option<LaterShortfall> {
	let mut watched = vec![Envelope::ToBudget];
	watched.extend(
		rows.iter()
			.filter_map(|row| row.place.clone())
			.filter(|place| *place != Envelope::ToBudget),
	);
	let current = before.today().year_month();
	after
		.months()
		.iter()
		.filter(|later| **later > month && **later <= current)
		.find_map(|later| {
			watched.iter().find_map(|place| {
				let amount = figure(after, place, *later);
				(amount < Money::ZERO && figure(before, place, *later) >= Money::ZERO).then(|| {
					LaterShortfall {
						place: place.clone(),
						month: *later,
						amount,
					}
				})
			})
		})
}

/// TB-13.12: the split, later months when they move, and the archive. An open
/// goal closes with `goals::close_goal`, which sets its status too. `seen` is
/// the balance `rows` were chosen for.
pub fn close_envelope(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	category: &CategoryId,
	seen: Money,
	rows: &[SplitRow],
	later_place: Option<&Envelope>,
) -> Result<Vec<Row>, CoreError> {
	split::check_shareable(data, category)?;
	if open_goal_envelope(data, category) {
		return Err(CoreError::Invalid(
			"This envelope belongs to an open goal. Close the goal from the Goals page instead."
				.to_owned(),
		));
	}
	split::check_rows(data, category, rows)?;
	let month = sheet.today().year_month();
	let balance = available(sheet, category, month);
	split::check_seen(seen, balance)?;
	split::check_sum(balance, rows)?;
	let editor = BudgetEditor::new(data, sheet);
	let mut writes = split::split_writes(&editor, month, category, balance, rows)?;
	let later = later_budget(data, sheet, category, month);
	extend(
		&mut writes,
		later_writes(data, sheet, category, &later, later_place)?,
	);
	let mut planned = self::rows(data, &writes);
	planned.extend(categories::archive_category(data, category, sheet.today())?);
	Ok(planned)
}

/// TB-14: `rows` move into an envelope overspent in `month`, which ends at 0.
pub fn cover_from_several(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	category: &CategoryId,
	month: YearMonth,
	rows: &[SplitRow],
) -> Result<Vec<Row>, CoreError> {
	check_coverable(data, category)?;
	check_overspent(sheet, category, month)?;
	split::check_rows(data, category, rows)?;
	let balance = available(sheet, category, month);
	split::check_sum(balance, rows)?;
	let editor = BudgetEditor::new(data, sheet);
	let writes = split::split_writes(&editor, month, category, balance, rows)?;
	Ok(self::rows(data, &writes))
}

/// TB-13.8: each later month's budget moved to `place` in its own month.
pub(crate) fn later_writes(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	category: &CategoryId,
	later: &[(YearMonth, Money)],
	place: Option<&Envelope>,
) -> Result<BudgetWrites, CoreError> {
	let mut writes = BudgetWrites::default();
	let Some(place) = place else {
		return Ok(writes);
	};
	split::check_place(data, category, place)?;
	let editor = BudgetEditor::new(data, sheet);
	for (month, amount) in later {
		extend(
			&mut writes,
			editor.move_budget(*month, *amount, category, place)?,
		);
	}
	Ok(writes)
}

/// Archived envelopes holding money or overspent this month, in budget order
/// (TB-13.15).
pub fn archived_holding_money(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
) -> Vec<(CategoryId, Money)> {
	if data.budget_type != BudgetType::Envelope {
		return Vec::new();
	}
	let month = sheet.today().year_month();
	let mut found: Vec<_> = data
		.category_meta
		.iter()
		.filter(|(_, meta)| meta.archived_on.is_some())
		.filter_map(|(id, _)| data.categories.get(id))
		.filter(|category| {
			!category.tombstone
				&& !category.is_income
				&& !data.goals.values().any(|goal| goal.category == category.id)
		})
		.map(|category| (category, available(sheet, &category.id, month)))
		.filter(|(_, balance)| *balance != Money::ZERO)
		.collect();
	let order = |category: &veritas_domain::Category| {
		let group = data
			.category_groups
			.get(&category.group)
			.map_or(f64::MAX, |group| group.sort_order);
		(group, category.sort_order)
	};
	found.sort_by(|(a, _), (b, _)| {
		let (a, b) = (order(a), order(b));
		a.0.total_cmp(&b.0).then(a.1.total_cmp(&b.1))
	});
	found
		.into_iter()
		.map(|(category, balance)| (category.id.clone(), balance))
		.collect()
}

/// Non-zero budget amounts in the months after `after` that the sheet covers.
pub(crate) fn later_budget(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	category: &CategoryId,
	after: YearMonth,
) -> Vec<(YearMonth, Money)> {
	sheet
		.months()
		.iter()
		.filter(|month| **month > after)
		.filter_map(|month| {
			let amount = data.budget_cells.get(&(*month, category.clone()))?.budgeted;
			(amount != Money::ZERO).then_some((*month, amount))
		})
		.collect()
}

pub(crate) fn extend(writes: &mut BudgetWrites, more: BudgetWrites) {
	writes.cells.extend(more.cells);
	writes.holds.extend(more.holds);
	writes.notes.extend(more.notes);
}

fn split_preview(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	category: &CategoryId,
	month: YearMonth,
	rows: &[DraftRow],
	more: impl FnOnce(&mut BudgetWrites) -> Result<(), CoreError>,
) -> Result<(SplitPreview, EnvelopeSheet), CoreError> {
	let balance = available(sheet, category, month);
	let size = Money::from_minor(balance.minor().checked_abs().ok_or(CoreError::Overflow)?);
	let stated = Money::checked_sum(rows.iter().filter_map(|row| row.amount))?;
	let rest = size.checked_sub(stated)?.max(Money::ZERO);
	let amounts: Vec<Money> = rows.iter().map(|row| row.amount.unwrap_or(rest)).collect();
	let placed: Vec<SplitRow> = rows
		.iter()
		.zip(&amounts)
		.filter_map(|(row, amount)| {
			Some(SplitRow {
				place: row.place.clone()?,
				amount: *amount,
			})
		})
		.collect();
	split::check_places(data, category, &placed)?;
	let moving = rows_with_amounts(&placed);
	let editor = BudgetEditor::new(data, sheet);
	let mut writes = split::split_writes(&editor, month, category, balance, &moving)?;
	more(&mut writes)?;
	let after = sheet.recomputed(&applied(data, &self::rows(data, &writes)))?;
	Ok((
		SplitPreview {
			balance,
			unassigned: size.checked_sub(Money::checked_sum(amounts.iter().copied())?)?,
			rows: rows
				.iter()
				.zip(amounts)
				.map(|(row, amount)| RowPreview {
					amount,
					place: row.place.as_ref().map(|place| PlacePreview {
						place: place.clone(),
						before: figure(sheet, place, month),
						after: figure(&after, place, month),
					}),
				})
				.collect(),
		},
		after,
	))
}

fn rows_with_amounts(rows: &[SplitRow]) -> Vec<SplitRow> {
	rows.iter()
		.filter(|row| row.amount != Money::ZERO)
		.cloned()
		.collect()
}

fn check_coverable(data: &BudgetData, category: &CategoryId) -> Result<(), CoreError> {
	split::check_shareable(data, category).map_err(|error| match error {
		CoreError::Invalid(_) => {
			CoreError::Invalid("Only an envelope you spend from can be covered, which rules out income envelopes and tracking budgets.".to_owned())
		}
		other => other,
	})
}

fn check_overspent(
	sheet: &EnvelopeSheet,
	category: &CategoryId,
	month: YearMonth,
) -> Result<(), CoreError> {
	if available(sheet, category, month) < Money::ZERO {
		return Ok(());
	}
	Err(CoreError::Invalid(
		"This envelope isn't overspent anymore, so there's nothing to cover.".to_owned(),
	))
}

fn open_goal_envelope(data: &BudgetData, category: &CategoryId) -> bool {
	data.goals
		.values()
		.any(|goal| goal.category == *category && goal.status != GoalStatus::Closed)
}

/// A schedule's own rule counts once, as the schedule. A rule Veritas can't
/// run still counts when its actions name the envelope.
fn filing_into(
	data: &BudgetData,
	category: &CategoryId,
) -> (Vec<(ScheduleId, Option<String>)>, Vec<RuleId>) {
	let files = |rule: &veritas_domain::Rule| {
		RuleActions::new(data, rule).map_or_else(
			|_| rule.actions_json.contains(&format!("\"{category}\"")),
			|actions| actions.files_into(category),
		)
	};
	let schedules: Vec<_> = data.schedules.values().filter(|s| !s.tombstone).collect();
	let filed = schedules
		.iter()
		.filter(|schedule| !schedule.completed)
		.filter(|schedule| data.rules.get(&schedule.rule).is_some_and(files))
		.map(|schedule| (schedule.id.clone(), schedule_label(data, schedule)))
		.collect();
	let rules = data
		.rules
		.values()
		.filter(|rule| !rule.tombstone)
		.filter(|rule| !schedules.iter().any(|schedule| schedule.rule == rule.id))
		.filter(|rule| files(rule))
		.map(|rule| rule.id.clone())
		.collect();
	(filed, rules)
}

/// The name the person gave it, else Actual's, else its payee's, as the Bills
/// page titles it.
fn schedule_label(data: &BudgetData, schedule: &veritas_domain::Schedule) -> Option<String> {
	let meta = data.schedule_meta.get(&schedule.id);
	let shown = meta.and_then(|meta| meta.display_name.clone());
	shown.or_else(|| schedule.name.clone()).or_else(|| {
		let view = veritas_rules::read_bill(schedule, data.rules.get(&schedule.rule), data).ok()?;
		Some(data.payees.get(&view.bill.payee?)?.name.clone())
	})
}

fn figure(sheet: &EnvelopeSheet, place: &Envelope, month: YearMonth) -> Money {
	match place {
		Envelope::Category(id) => available(sheet, id, month),
		Envelope::ToBudget => sheet
			.summary(month)
			.map_or(Money::ZERO, |summary| summary.to_budget),
	}
}

fn available(sheet: &EnvelopeSheet, category: &CategoryId, month: YearMonth) -> Money {
	sheet
		.category(month, category)
		.map_or(Money::ZERO, |cell| cell.balance)
}
