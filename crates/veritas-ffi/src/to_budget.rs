//! The To Budget card's popover (docs/finance/to-budget.md): one read with
//! everything the popover shows, and the refusals the two commands share
//! with it, so a row the read disables is a command the core refuses.

use veritas_domain::{BudgetData, CategoryId, CoreError, Money, YearMonth};
use veritas_engine::{BudgetEditor, EnvelopeSheet, FillReason, Skip, ToBudgetPlan};

use crate::budget::year_month;
use crate::session::Session;
use crate::{FfiError, Month};

/// TB-1.1: Actual's label follows it, `To Budget:` or `Overbudgeted:`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ToBudgetState {
	Positive,
	Zero,
	Overbudgeted,
}

/// Why a row can't act (TB-1.3, TB-1.4). The shell writes the
/// subtitle from it.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum ToBudgetBlock {
	/// "To Budget is $0.00".
	Zero,
	/// "Overbudgeted by {amount}. Move budget from an envelope to cover it."
	/// `amount` is the overbudgeted figure as a positive number.
	Overbudgeted { amount: i64 },
	/// "Nothing is underfunded".
	NothingUnderfunded,
	/// "No active goal needs funding".
	NoGoalNeedsFunding,
	/// "Goals are funded for the current month only."
	NotCurrentMonth,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ToBudgetFillReason {
	/// TB-3.2: covers the envelope's overspending.
	Overspent,
	/// TB-3.3: up to Actual's stored monthly goal.
	GoalShortfall,
	/// TB-4.2: a Veritas goal's monthly suggestion.
	GoalMonthly,
}

/// One envelope a plan writes: what it needs and what it gets, less when To
/// Budget runs out (TB-2.2), shown "$100.00 of $137.50".
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ToBudgetFill {
	pub category_id: String,
	pub name: String,
	pub reason: ToBudgetFillReason,
	pub goal_id: Option<String>,
	/// TB-3.3: the goal Actual stored for the month, which the plan line
	/// names as its source. `nil` for every other reason.
	#[uniffi(default = None)]
	pub stored_goal: Option<i64>,
	pub need: i64,
	pub amount: i64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ToBudgetSkipReason {
	NoTargetDate,
}

/// A goal Fund goals' monthly leaves out (TB-4.3).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ToBudgetSkip {
	pub goal_id: String,
	pub name: String,
	pub reason: ToBudgetSkipReason,
}

/// What Assign to underfunded or Fund goals' monthly would do now.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ToBudgetPlanView {
	/// `nil` when the row can act.
	pub block: Option<ToBudgetBlock>,
	/// In order of writing; empty when blocked.
	pub fills: Vec<ToBudgetFill>,
	/// Envelopes written, each counted once ("{n} envelopes").
	pub envelopes: u32,
	pub total: i64,
	/// Hidden envelopes that would otherwise qualify (TB-2.3).
	pub hidden_left_out: u32,
	pub skipped: Vec<ToBudgetSkip>,
	/// v31, TB-2.7: while the CLS-12.20 notice stands, show the plan and ask
	/// before running the command.
	pub requires_confirm: bool,
}

/// Hold for next month… (TB-5) and the hold rows Actual shows beside it.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ToBudgetHold {
	/// Offered when nothing is auto-held, as Actual's menu offers it.
	pub offered: bool,
	pub block: Option<ToBudgetBlock>,
	/// The field's default, the whole To Budget.
	pub default_amount: i64,
	/// The month's manual hold (`buffered`).
	pub held: i64,
	/// Income held by auto hold this month.
	pub auto_held: i64,
	/// "Reset next month's buffer": something is manually held.
	pub can_reset: bool,
	/// v31, TB-2.7: show the amount to hold and the To Budget left after it,
	/// and ask before holding.
	pub requires_confirm: bool,
}

/// v31, TB-2.7: what Hold for next month… would write for a typed amount,
/// from the same TB-5.2 clamp the command uses.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct HoldPreview {
	/// The change to the month's hold; negative releases part of it.
	pub change: i64,
	pub held_after: i64,
	pub to_budget_after: i64,
}

/// The hold preview for `month`, or `None` when Hold would write nothing
/// because To Budget is 0 or below. A month the sheet doesn't cover gets a
/// sheet of its own, as the command does.
pub(crate) fn hold_preview(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	month: Month,
	amount: i64,
) -> Result<Option<HoldPreview>, CoreError> {
	let month = year_month(month)?;
	let own;
	let sheet = if sheet.months().contains(&month) {
		sheet
	} else {
		own = EnvelopeSheet::compute(data, month.first_day())?;
		&own
	};
	Ok(BudgetEditor::new(data, sheet)
		.plan_hold(month, Money::from_minor(amount))?
		.map(|plan| HoldPreview {
			change: plan.change.minor(),
			held_after: plan.held_after.minor(),
			to_budget_after: plan.to_budget_after.minor(),
		}))
}

/// Everything the To Budget card and its popover show (TB-10.1).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ToBudgetActions {
	pub month: Month,
	pub to_budget: i64,
	pub state: ToBudgetState,
	pub assign: ToBudgetPlanView,
	pub fund_goals: ToBudgetPlanView,
	pub hold: ToBudgetHold,
}

/// TB-1.3: nothing to spend.
fn empty(to_budget: i64) -> Option<ToBudgetBlock> {
	match to_budget {
		..0 => Some(ToBudgetBlock::Overbudgeted {
			amount: to_budget.saturating_neg(),
		}),
		0 => Some(ToBudgetBlock::Zero),
		_ => None,
	}
}

/// A quick action's plan and, when it can't act, why. A plan that writes
/// nothing keeps its hidden count and skipped goals, so the row can still
/// say what was left out (TB-2.3, TB-4.3).
pub(crate) struct Planned {
	pub(crate) block: Option<ToBudgetBlock>,
	pub(crate) plan: ToBudgetPlan,
}

impl Planned {
	fn blocked(block: ToBudgetBlock) -> Self {
		Planned {
			block: Some(block),
			plan: ToBudgetPlan::default(),
		}
	}

	fn from(plan: ToBudgetPlan, nothing: ToBudgetBlock) -> Self {
		Planned {
			block: plan.fills.is_empty().then_some(nothing),
			plan,
		}
	}

	/// The command's writes, or its refusal.
	pub(crate) fn writes(self) -> Result<veritas_engine::BudgetWrites, CoreError> {
		match self.block {
			Some(block) => Err(refusal(&block)),
			None => Ok(self.plan.writes),
		}
	}
}

/// Assign to underfunded's plan for `month`, or why it can't act.
pub(crate) fn plan_assign(
	editor: &BudgetEditor<'_>,
	month: YearMonth,
) -> Result<Planned, CoreError> {
	if let Some(block) = empty(editor.to_budget(month)) {
		return Ok(Planned::blocked(block));
	}
	Ok(Planned::from(
		editor.assign_to_underfunded(month)?,
		ToBudgetBlock::NothingUnderfunded,
	))
}

/// Fund goals' monthly's plan for `month`, or why it can't act. `current` is
/// the month of the session's today (TB-4.1).
pub(crate) fn plan_fund_goals(
	editor: &BudgetEditor<'_>,
	month: YearMonth,
	current: YearMonth,
) -> Result<Planned, CoreError> {
	let not_current = (month != current).then_some(ToBudgetBlock::NotCurrentMonth);
	if let Some(block) = not_current.or_else(|| empty(editor.to_budget(month))) {
		return Ok(Planned::blocked(block));
	}
	Ok(Planned::from(
		editor.fund_goals_monthly(month)?,
		ToBudgetBlock::NoGoalNeedsFunding,
	))
}

/// The command's refusal for a blocked row, in words without figures: the
/// popover has already shown the figures.
pub(crate) fn refusal(block: &ToBudgetBlock) -> CoreError {
	CoreError::Invalid(match block {
		ToBudgetBlock::Zero => "There's nothing in To Budget to assign.".to_owned(),
		ToBudgetBlock::Overbudgeted { .. } => {
			"To Budget is overbudgeted. Move budget from an envelope to cover it.".to_owned()
		}
		ToBudgetBlock::NothingUnderfunded => "Nothing is underfunded.".to_owned(),
		ToBudgetBlock::NoGoalNeedsFunding => "No active goal needs funding.".to_owned(),
		ToBudgetBlock::NotCurrentMonth => "Goals are funded for the current month only.".to_owned(),
	})
}

fn view(data: &BudgetData, planned: Planned) -> Result<ToBudgetPlanView, CoreError> {
	let name = |category: &CategoryId| {
		data.categories
			.get(category)
			.map(|c| c.name.clone())
			.unwrap_or_default()
	};
	let Planned { block, plan } = planned;
	let acts = block.is_none();
	Ok(ToBudgetPlanView {
		requires_confirm: veritas_session::amount_scale::old_scale_counts(data).is_some(),
		envelopes: if acts {
			u32::try_from(plan.envelopes()).unwrap_or(u32::MAX)
		} else {
			0
		},
		total: if acts { plan.total()?.minor() } else { 0 },
		hidden_left_out: plan.hidden_left_out,
		skipped: plan
			.skipped
			.iter()
			.map(|(goal, Skip::NoTargetDate)| ToBudgetSkip {
				goal_id: goal.to_string(),
				name: data
					.goals
					.get(goal)
					.map(|g| name(&g.category))
					.unwrap_or_default(),
				reason: ToBudgetSkipReason::NoTargetDate,
			})
			.collect(),
		fills: if acts {
			plan.fills
				.iter()
				.map(|fill| {
					let (reason, goal_id, stored_goal) = match &fill.reason {
						FillReason::Overspent => (ToBudgetFillReason::Overspent, None, None),
						FillReason::GoalShortfall(goal) => {
							(ToBudgetFillReason::GoalShortfall, None, Some(goal.minor()))
						}
						FillReason::GoalMonthly(goal) => (
							ToBudgetFillReason::GoalMonthly,
							Some(goal.to_string()),
							None,
						),
					};
					ToBudgetFill {
						category_id: fill.category.to_string(),
						name: name(&fill.category),
						reason,
						goal_id,
						stored_goal,
						need: fill.need.minor(),
						amount: fill.amount.minor(),
					}
				})
				.collect()
		} else {
			Vec::new()
		},
		block,
	})
}

/// The popover for `month`, clamped to the months Actual has created as the
/// Budget screen clamps it. Writes nothing (TB-1.3).
pub(crate) fn actions(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	month: Month,
) -> Result<ToBudgetActions, CoreError> {
	let (Some(&first), Some(&last)) = (sheet.months().first(), sheet.months().last()) else {
		return Err(CoreError::Invalid(
			"This budget has no months yet.".to_owned(),
		));
	};
	let month = year_month(month)?.clamp(first, last);
	let summary = sheet
		.summary(month)
		.ok_or_else(|| CoreError::Invalid(format!("{month} isn't in this budget.")))?;
	let editor = BudgetEditor::new(data, sheet);
	let to_budget = summary.to_budget.minor();
	let assign = view(data, plan_assign(&editor, month)?)?;
	let fund_goals = view(
		data,
		plan_fund_goals(&editor, month, sheet.today().year_month())?,
	)?;
	let held = summary.manual_hold.minor();
	let auto_held = summary.auto_hold.minor();
	Ok(ToBudgetActions {
		month: month.into(),
		to_budget,
		state: match to_budget {
			..0 => ToBudgetState::Overbudgeted,
			0 => ToBudgetState::Zero,
			_ => ToBudgetState::Positive,
		},
		assign,
		fund_goals,
		hold: ToBudgetHold {
			offered: auto_held == 0,
			block: empty(to_budget),
			default_amount: to_budget.max(0),
			held,
			auto_held,
			can_reset: held != 0,
			requires_confirm: veritas_session::amount_scale::old_scale_counts(data).is_some(),
		},
	})
}

#[uniffi::export]
impl Session {
	/// v25, docs/finance/to-budget.md TB-10.1: everything the To Budget card's
	/// popover shows for `month`, with each quick action's plan or the reason
	/// it can't act. `today` is the local civil date, `YYYY-MM-DD`. Writes nothing.
	pub fn to_budget_actions(
		&self,
		month: Month,
		today: String,
	) -> Result<ToBudgetActions, FfiError> {
		self.core.call(|session| {
			let today = crate::budget::civil_date(&today)?;
			session.with_sheet(today, |data, sheet| actions(data, sheet, month))
		})
	}

	/// v31, TB-2.7: what `holdForNextMonth(month:amount:)` would write now,
	/// for the confirm step: the change, the hold after it and To Budget after
	/// it. `nil` when the hold would write nothing (To Budget is 0 or below).
	/// Writes nothing.
	pub fn hold_preview(
		&self,
		month: Month,
		amount: i64,
		today: String,
	) -> Result<Option<HoldPreview>, FfiError> {
		self.core.call(|session| {
			let today = crate::budget::civil_date(&today)?;
			session.with_sheet(today, |data, sheet| {
				hold_preview(data, sheet, month, amount)
			})
		})
	}
}

#[cfg(test)]
mod tests {
	#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

	use veritas_domain::CategoryId;

	use super::*;
	use crate::accounts::TransactionDraft;
	use crate::commands::Command;
	use crate::test_support::imported;

	const TODAY: &str = "2026-11-15";
	const NOVEMBER: Month = Month {
		year: 2026,
		month: 11,
	};

	/// The first two expense envelopes on the Budget screen, and the first
	/// on-budget account.
	fn places(
		core: &crate::session::Core<crate::session::NativeStore>,
	) -> (String, String, String) {
		core.call(|session| {
			let data = session.data()?;
			let sheet = EnvelopeSheet::compute(data, crate::budget::civil_date(TODAY)?)?;
			let envelopes: Vec<String> = sheet
				.group_order()
				.filter(|(group, _)| {
					data.category_groups
						.get(*group)
						.is_some_and(|g| !g.is_income && !g.hidden)
				})
				.flat_map(|(_, categories)| categories)
				.filter(|id| {
					data.categories
						.get(*id)
						.is_some_and(|c| !c.hidden && !c.is_income)
				})
				.map(ToString::to_string)
				.collect();
			let account = data
				.accounts
				.values()
				.find(|a| !a.off_budget && !a.closed && !a.tombstone)
				.unwrap()
				.id
				.to_string();
			Ok((envelopes[0].clone(), envelopes[1].clone(), account))
		})
		.unwrap()
	}

	fn spend(
		core: &crate::session::Core<crate::session::NativeStore>,
		id: &str,
		account: &str,
		category: &str,
		amount: i64,
	) {
		let draft = TransactionDraft {
			id: Some(id.to_owned()),
			account_id: account.to_owned(),
			date: "2026-11-10".to_owned(),
			amount,
			payee_id: None,
			payee_name: None,
			category_id: Some(category.to_owned()),
			notes: None,
			cleared: false,
			splits: Vec::new(),
		};
		core.call(|session| session.perform(&Command::AddTransaction { transaction: draft }))
			.unwrap();
	}

	fn read(core: &crate::session::Core<crate::session::NativeStore>) -> ToBudgetActions {
		core.call(|session| {
			session.with_sheet(crate::budget::civil_date(TODAY)?, |data, sheet| {
				actions(data, sheet, NOVEMBER)
			})
		})
		.unwrap()
	}

	fn budgeted(core: &crate::session::Core<crate::session::NativeStore>, category: &str) -> i64 {
		core.call(|session| {
			Ok(session
				.data()?
				.budget_cells
				.get(&(YearMonth::new(2026, 11)?, CategoryId::new(category)))
				.map_or(0, |cell| cell.budgeted.minor()))
		})
		.unwrap()
	}

	fn month_note(core: &crate::session::Core<crate::session::NativeStore>) -> Option<String> {
		core.call(|session| {
			Ok(session
				.data()?
				.notes
				.get("budget-2026-11")
				.cloned()
				.flatten())
		})
		.unwrap()
	}

	#[test]
	fn tb_8_example_9_assign_to_underfunded_is_one_undo_step() {
		let (_scratch, core) = imported("small");
		core.pin_today(TODAY).unwrap();
		let (first, second, account) = places(&core);
		spend(&core, "tb-over-1", &account, &first, -1_000_000);
		spend(&core, "tb-over-2", &account, &second, -1_000_000);
		let before = read(&core);
		assert!(
			before.to_budget > 0,
			"small.zip has money to budget in November"
		);
		assert_eq!(before.state, ToBudgetState::Positive);
		assert_eq!(before.assign.block, None);
		assert!(
			before
				.assign
				.fills
				.iter()
				.any(|fill| fill.category_id == first
					&& fill.reason == ToBudgetFillReason::Overspent)
		);
		let (first_before, second_before, note_before) = (
			budgeted(&core, &first),
			budgeted(&core, &second),
			month_note(&core),
		);
		assert_eq!(read(&core), before, "TB-1.3: the read writes nothing");

		core.call(|session| session.perform(&Command::AssignToUnderfunded { month: NOVEMBER }))
			.unwrap();
		let after = read(&core);
		assert_eq!(
			after.to_budget,
			before.to_budget - before.assign.total,
			"TB-2.2: To Budget falls by exactly what was written"
		);
		assert!(after.to_budget >= 0);
		assert!(budgeted(&core, &first) > first_before);
		let note = month_note(&core).unwrap();
		let added = note
			.strip_prefix(note_before.as_deref().unwrap_or(""))
			.unwrap()
			.trim_start_matches('\n');
		let covered = before
			.assign
			.fills
			.iter()
			.filter(|fill| fill.reason == ToBudgetFillReason::Overspent)
			.count();
		assert_eq!(
			added.lines().count(),
			covered,
			"TB-10.3: a movement note per covered envelope, appended"
		);

		core.call(|session| session.undo()).unwrap();
		assert_eq!(budgeted(&core, &first), first_before, "TB-8 example 9");
		assert_eq!(budgeted(&core, &second), second_before);
		assert_eq!(month_note(&core), note_before, "the notes return exactly");
		assert_eq!(
			read(&core).to_budget,
			before.to_budget,
			"one undo step undoes the whole action"
		);
	}

	/// The popover for `month` after Actual 26.12 stored `goal` for `first`
	/// in November when its automations were saved (TB-8 example 10).
	fn with_stored_goal(
		core: &crate::session::Core<crate::session::NativeStore>,
		first: &str,
		goal: i64,
		long_goal: bool,
		month: Month,
	) -> (ToBudgetActions, i64) {
		core.call(|session| {
			let mut data = session.data()?.clone();
			let november = YearMonth::new(2026, 11)?;
			let category = CategoryId::new(first);
			let cell = data
				.budget_cells
				.entry((november, category.clone()))
				.or_insert(veritas_domain::BudgetCell {
					month: november,
					category,
					budgeted: Money::ZERO,
					carryover: false,
					goal: None,
					long_goal: false,
				});
			cell.goal = Some(Money::from_minor(goal));
			cell.long_goal = long_goal;
			let budgeted = cell.budgeted.minor();
			let sheet = EnvelopeSheet::compute(&data, crate::budget::civil_date(TODAY)?)?;
			Ok((actions(&data, &sheet, month)?, budgeted))
		})
		.unwrap()
	}

	#[test]
	fn tb_8_example_10_the_plan_names_the_stored_goal_it_tops_up_to() {
		let (_scratch, core) = imported("small");
		core.pin_today(TODAY).unwrap();
		let (first, _, _) = places(&core);
		let (november, budgeted) = with_stored_goal(&core, &first, 20_000_000, false, NOVEMBER);
		let fill = november
			.assign
			.fills
			.iter()
			.find(|fill| fill.category_id == first)
			.unwrap();
		assert_eq!(fill.reason, ToBudgetFillReason::GoalShortfall);
		assert_eq!(fill.stored_goal, Some(20_000_000));
		assert_eq!(fill.need, 20_000_000 - budgeted);
		assert!(
			november
				.assign
				.fills
				.iter()
				.filter(|fill| fill.reason != ToBudgetFillReason::GoalShortfall)
				.all(|fill| fill.stored_goal.is_none()),
			"only a goal line names a stored goal"
		);

		let december = Month {
			year: 2026,
			month: 12,
		};
		let (december, _) = with_stored_goal(&core, &first, 20_000_000, false, december);
		assert!(
			december
				.assign
				.fills
				.iter()
				.all(|fill| fill.category_id != first),
			"the goal is November's only"
		);
	}

	#[test]
	fn tb_8_example_11_a_goal_target_is_not_topped_up() {
		let (_scratch, core) = imported("small");
		core.pin_today(TODAY).unwrap();
		let (first, _, _) = places(&core);
		let (november, _) = with_stored_goal(&core, &first, 20_000_000, true, NOVEMBER);
		assert!(
			november
				.assign
				.fills
				.iter()
				.all(|fill| fill.reason != ToBudgetFillReason::GoalShortfall)
		);
	}

	#[test]
	fn a_blocked_row_is_a_command_the_core_refuses() {
		let (_scratch, core) = imported("small");
		core.pin_today(TODAY).unwrap();
		let november = read(&core);
		if november.assign.block == Some(ToBudgetBlock::NothingUnderfunded) {
			let refused = core
				.call(|session| session.perform(&Command::AssignToUnderfunded { month: NOVEMBER }));
			assert!(refused.is_err(), "Nothing is underfunded");
		}
		let october = Month {
			year: 2026,
			month: 10,
		};
		let refused =
			core.call(|session| session.perform(&Command::FundGoalsMonthly { month: october }));
		assert!(
			matches!(refused, Err(FfiError::Invalid { message }) if message == "Goals are funded for the current month only."),
			"TB-8 example 8"
		);
		let other = core
			.call(|session| {
				session.with_sheet(crate::budget::civil_date(TODAY)?, |data, sheet| {
					actions(data, sheet, october)
				})
			})
			.unwrap();
		assert_eq!(other.fund_goals.block, Some(ToBudgetBlock::NotCurrentMonth));
		assert_ne!(
			other.assign.block,
			Some(ToBudgetBlock::NotCurrentMonth),
			"Assign to underfunded stays available in another month"
		);
	}

	#[test]
	fn tb_8_example_7_a_currency_without_two_places_runs_all_three() {
		// TB-2.6 retired (D83): the same stored amounts plan the same way in
		// yen as in dollars, and Hold is planned, not refused.
		let (_scratch, core) = imported("small");
		core.pin_today(TODAY).unwrap();
		let read_in = |code: &str| {
			core.call(|session| {
				let mut data = session.data()?.clone();
				data.format.currency_code = Some(code.to_owned());
				let sheet = EnvelopeSheet::compute(&data, crate::budget::civil_date(TODAY)?)?;
				let read = actions(&data, &sheet, NOVEMBER)?;
				let hold = veritas_session::Command::plan_with_sheet(
					&Command::HoldForNextMonth {
						month: NOVEMBER,
						amount: 1_000,
					},
					&data,
					&sheet,
				)
				.map(|_| ())
				.map_err(|refused| refused.to_string());
				Ok((
					(read.assign.block, read.fund_goals.block, read.hold.block),
					(read.assign.total, read.fund_goals.total, read.to_budget),
					hold,
				))
			})
			.unwrap()
		};
		assert_eq!(
			read_in("JPY"),
			read_in("USD"),
			"one scale: the plan doesn't depend on places"
		);
		let confirm = |code: &str, stamped: bool| {
			core.call(|session| {
				let mut data = session.data()?.clone();
				data.format.currency_code = Some(code.to_owned());
				if stamped {
					data.settings.insert(
						veritas_domain::SettingKey::AmountScale,
						veritas_domain::SettingKey::ONE_SCALE.to_owned(),
					);
				}
				let sheet = EnvelopeSheet::compute(&data, crate::budget::civil_date(TODAY)?)?;
				let read = actions(&data, &sheet, NOVEMBER)?;
				Ok((
					read.assign.requires_confirm,
					read.fund_goals.requires_confirm,
					read.hold.requires_confirm,
				))
			})
			.unwrap()
		};
		assert_eq!(
			confirm("JPY", false),
			(true, true, true),
			"TB-2.7: an unstamped yen budget with budget amounts previews first"
		);
		assert_eq!(confirm("JPY", true), (false, false, false), "stamped");
		assert_eq!(confirm("USD", false), (false, false, false), "2 places");
	}

	#[test]
	fn tb_2_7_the_hold_preview_is_the_clamp_the_command_writes() {
		// TB-5.2 through one engine function: the preview and the command
		// can't disagree, and To Budget of 0 or below previews nothing.
		let (_scratch, core) = imported("small");
		core.pin_today(TODAY).unwrap();
		let preview = |amount: i64| {
			core.call(|session| {
				session.with_sheet(crate::budget::civil_date(TODAY)?, |data, sheet| {
					hold_preview(data, sheet, NOVEMBER, amount)
				})
			})
			.unwrap()
		};
		let to_budget = || {
			core.call(|session| {
				session.with_sheet(crate::budget::civil_date(TODAY)?, |data, sheet| {
					actions(data, sheet, NOVEMBER).map(|read| read.to_budget)
				})
			})
			.unwrap()
		};
		let start = to_budget();
		assert!(start > 1_000, "{start}");
		assert_eq!(
			preview(1_000),
			Some(HoldPreview {
				change: 1_000,
				held_after: 1_000,
				to_budget_after: start - 1_000,
			})
		);
		assert_eq!(
			preview(start + 5_000).map(|p| (p.change, p.to_budget_after)),
			Some((start, 0)),
			"nothing above To Budget is held"
		);
		core.call(|session| {
			session.perform(&Command::HoldForNextMonth {
				month: NOVEMBER,
				amount: 1_000,
			})
		})
		.unwrap();
		assert_eq!(
			to_budget(),
			start - 1_000,
			"the command wrote what was previewed"
		);
		assert_eq!(
			preview(-5_000),
			Some(HoldPreview {
				change: -1_000,
				held_after: 0,
				to_budget_after: start,
			}),
			"a release stops at what is held"
		);
		core.call(|session| {
			session.perform(&Command::HoldForNextMonth {
				month: NOVEMBER,
				amount: start - 1_000,
			})
		})
		.unwrap();
		assert_eq!(to_budget(), 0);
		assert_eq!(preview(500), None, "To Budget 0: Hold writes nothing");
		assert_eq!(preview(-500), None, "and releases nothing; Reset does");
	}

	#[test]
	fn tb_2_3_a_row_with_only_hidden_envelopes_still_counts_them() {
		let (_scratch, core) = imported("small");
		core.pin_today(TODAY).unwrap();
		let (first, _, account) = places(&core);
		spend(&core, "tb-hidden-1", &account, &first, -1_000_000);
		let assign = core
			.call(|session| {
				let mut data = session.data()?.clone();
				for category in data.categories.values_mut() {
					category.hidden = true;
				}
				let sheet = EnvelopeSheet::compute(&data, crate::budget::civil_date(TODAY)?)?;
				Ok(actions(&data, &sheet, NOVEMBER)?.assign)
			})
			.unwrap();
		assert_eq!(assign.block, Some(ToBudgetBlock::NothingUnderfunded));
		assert!(assign.fills.is_empty());
		assert_eq!((assign.envelopes, assign.total), (0, 0));
		assert!(
			assign.hidden_left_out >= 1,
			"the overspent hidden envelope is counted, not filled"
		);
	}

	/// TB-11: the hero's figures come from the core and agree with each other,
	/// with and without a hold.
	#[test]
	fn tb_11_the_hero_figures_agree_and_the_allocation_closes() {
		let (_scratch, core) = imported("small");
		core.pin_today(TODAY).unwrap();
		let month = |core: &crate::session::Core<crate::session::NativeStore>| {
			core.budget_month(NOVEMBER, TODAY).unwrap()
		};
		for hold in [0, 20_000] {
			if hold > 0 {
				core.call(|session| {
					session.perform(&Command::HoldForNextMonth {
						month: NOVEMBER,
						amount: hold,
					})
				})
				.unwrap();
			}
			let sheet = month(&core);
			assert_eq!(sheet.available_funds, sheet.income + sheet.from_last_month);
			assert_eq!(sheet.budgeted_total, -sheet.budgeted, "a positive figure");
			assert_eq!(sheet.for_next_month, hold);
			assert!(sheet.to_budget >= 0);
			let drawn: i64 = sheet.allocation.iter().map(|segment| segment.weight).sum();
			assert_eq!(
				drawn,
				sheet.available_funds + sheet.overspent_last_month,
				"hold {hold}: the bar closes to the money there was to budget"
			);
			assert_bar_within_the_money(&sheet);
			assert!(sheet.allocation.iter().all(|segment| segment.amount > 0));
			assert_eq!(
				sheet
					.allocation
					.iter()
					.any(|segment| segment.kind == crate::budget::AllocationKind::Held),
				hold > 0
			);
		}
	}

	fn assert_bar_within_the_money(sheet: &crate::budget::BudgetMonth) {
		let money = (sheet.available_funds + sheet.overspent_last_month).max(0);
		let weights: i64 = sheet.allocation.iter().map(|segment| segment.weight).sum();
		assert!(
			weights <= money,
			"the bar draws {weights} of {money} there was to budget"
		);
		assert!(sheet.allocation.iter().all(|segment| segment.weight >= 0));
		assert!(
			sheet
				.allocation
				.iter()
				.all(|segment| segment.weight <= segment.amount)
		);
	}

	/// TB-11.2 on the engine: budgeting more than there is cuts the weights at
	/// the money there was and ends the legend with the amount over.
	#[test]
	fn tb_11_overbudgeting_keeps_the_bar_within_the_money() {
		let (_scratch, core) = imported("small");
		core.pin_today(TODAY).unwrap();
		let (first, _, _) = places(&core);
		let start = core.budget_month(NOVEMBER, TODAY).unwrap();
		let current = start
			.groups
			.iter()
			.flat_map(|group| &group.envelopes)
			.find(|envelope| envelope.id == first)
			.unwrap()
			.budgeted;
		core.call(|session| {
			session.perform(&Command::SetBudget {
				month: NOVEMBER,
				category_id: first.clone(),
				amount: current + start.to_budget + 50_000,
			})
		})
		.unwrap();
		let sheet = core.budget_month(NOVEMBER, TODAY).unwrap();
		assert_eq!(sheet.to_budget, -50_000);
		assert!(!sheet.all_assigned);
		assert_bar_within_the_money(&sheet);
		let last = sheet.allocation.last().unwrap();
		assert_eq!(
			(last.kind, last.amount, last.weight),
			(crate::budget::AllocationKind::Over, 50_000, 0)
		);
		assert!(
			sheet
				.allocation
				.iter()
				.any(|segment| segment.weight < segment.amount),
			"something was cut"
		);
	}

	/// TB-11.2 on the engine: a group below zero is a "Reduced by" line, not width.
	#[test]
	fn tb_11_a_negative_group_keeps_the_bar_within_the_money() {
		let (_scratch, core) = imported("small");
		core.pin_today(TODAY).unwrap();
		let (first, _, _) = places(&core);
		let before = core.budget_month(NOVEMBER, TODAY).unwrap();
		let group = before
			.groups
			.iter()
			.find(|group| group.envelopes.iter().any(|envelope| envelope.id == first))
			.unwrap();
		for envelope in &group.envelopes {
			core.call(|session| {
				session.perform(&Command::SetBudget {
					month: NOVEMBER,
					category_id: envelope.id.clone(),
					amount: if envelope.id == first { -5_000 } else { 0 },
				})
			})
			.unwrap();
		}
		let sheet = core.budget_month(NOVEMBER, TODAY).unwrap();
		let taken: i64 = sheet
			.groups
			.iter()
			.filter(|group| !group.is_income && group.budgeted < 0)
			.map(|group| -group.budgeted)
			.sum();
		assert!(taken >= 5_000);
		assert_bar_within_the_money(&sheet);
		let reduced = sheet
			.allocation
			.iter()
			.find(|segment| segment.kind == crate::budget::AllocationKind::Reduced)
			.expect("a Reduced by line");
		assert_eq!((reduced.amount, reduced.weight), (taken, 0));
		assert_eq!(sheet.budgeted_total, -sheet.budgeted);
	}

	/// TB-1.1 on the engine: holding all of To Budget is all assigned; leaving
	/// money is not.
	#[test]
	fn tb_1_1_all_assigned_follows_holding_everything() {
		let (_scratch, core) = imported("small");
		core.pin_today(TODAY).unwrap();
		let start = core.budget_month(NOVEMBER, TODAY).unwrap();
		assert!(!start.all_assigned, "money left to budget");
		core.call(|session| {
			session.perform(&Command::HoldForNextMonth {
				month: NOVEMBER,
				amount: start.to_budget,
			})
		})
		.unwrap();
		let held = core.budget_month(NOVEMBER, TODAY).unwrap();
		assert_eq!(held.to_budget, 0);
		assert!(held.all_assigned);
	}

	#[test]
	fn tb_5_a_hold_made_from_the_popover_can_be_reset_from_it() {
		let (_scratch, core) = imported("small");
		core.pin_today(TODAY).unwrap();
		let before = read(&core);
		assert!(before.to_budget > 20_000);
		assert!(before.hold.offered && before.hold.block.is_none());
		assert_eq!(
			before.hold.default_amount, before.to_budget,
			"TB-5.1: the field defaults to the whole To Budget"
		);
		assert_eq!(before.hold.held, 0);
		assert!(!before.hold.can_reset, "nothing held, so no Reset row");

		let hold = |amount: i64| {
			core.call(|session| {
				session.perform(&Command::HoldForNextMonth {
					month: NOVEMBER,
					amount,
				})
			})
			.unwrap();
		};
		hold(20_000);
		let part = read(&core);
		assert_eq!(part.to_budget, before.to_budget - 20_000);
		assert_eq!(part.hold.held, 20_000);
		assert!(
			part.hold.can_reset,
			"the Reset row appears once money is held"
		);
		assert_eq!(part.hold.default_amount, part.to_budget);

		hold(i64::from(i32::MAX));
		let all = read(&core);
		assert_eq!(all.to_budget, 0, "TB-5.2: nothing above To Budget is held");
		assert_eq!(all.hold.held, before.to_budget);
		assert_eq!(all.hold.block, Some(ToBudgetBlock::Zero));
		assert!(
			all.hold.can_reset,
			"TB-5.2: with To Budget at 0, Reset is the only way to release the hold"
		);

		core.call(|session| session.perform(&Command::ResetHold { month: NOVEMBER }))
			.unwrap();
		assert_eq!(read(&core), before, "TB-5.3: Reset gives it all back");
	}

	#[test]
	fn tb_5_1_auto_held_income_takes_away_the_hold_row() {
		let (_scratch, core) = imported("small");
		core.pin_today(TODAY).unwrap();
		let (_, _, account) = places(&core);
		let income = core
			.call(|session| {
				Ok(session
					.data()?
					.categories
					.values()
					.find(|c| c.is_income && !c.hidden && !c.tombstone)
					.unwrap()
					.id
					.to_string())
			})
			.unwrap();
		spend(&core, "tb-paycheck", &account, &income, 250_000);
		assert!(read(&core).hold.offered);

		core.call(|session| {
			session.perform(&Command::SetCarryover {
				month: NOVEMBER,
				category_id: income.clone(),
				carryover: true,
			})
		})
		.unwrap();
		let auto = read(&core);
		assert!(auto.hold.auto_held >= 250_000);
		assert!(
			!auto.hold.offered,
			"Actual's menu leaves out Hold while income is auto-held"
		);
	}

	#[test]
	fn tb_1_3_an_empty_to_budget_names_its_state() {
		assert_eq!(empty(0), Some(ToBudgetBlock::Zero));
		assert_eq!(
			empty(-5_000),
			Some(ToBudgetBlock::Overbudgeted { amount: 5_000 })
		);
		assert_eq!(empty(1), None);
	}
}
