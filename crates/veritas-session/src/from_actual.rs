//! Edits made in Actual to facts only Veritas stores, applied when the file
//! comes back (docs/finance/import-export.md EXP-6). Each writes `veritas_*`
//! facts only, never a transaction, budget amount, `goal` cell or note, and
//! an untouched file changes nothing.

use std::cell::OnceCell;
use std::collections::{BTreeMap, BTreeSet};

use veritas_actual::ExportMarks;
use veritas_domain::{
	BudgetData, CategoryKind, CategoryMeta, CategoryMetaRow, CivilDate, CoreError, Filing, Goal,
	GoalNote, GoalStatus, InterestPeriod, Money, PeriodStatus, Row, ScheduleId, ScheduleMeta,
	ScheduleMetaRow, SplitRole, TaxTag, UnpaidFigure, goal_note,
};
use veritas_engine::EnvelopeSheet;
use veritas_engine::goals as engine;
use veritas_rules::{InterestBook, LinkedRows};

use crate::filing::filing;
use crate::wallet::CardRowEdit;

/// One line of the import summary, by name (EXA-5).
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ActualEdit {
	TargetChanged {
		goal: String,
		from: Money,
		to: Money,
	},
	GoalReopened {
		goal: String,
	},
	GoalStaysClosed {
		goal: String,
		kind: CategoryKind,
	},
	GoalLineUnreadable {
		goal: String,
		target: Money,
	},
	SeveralGoalLines {
		goal: String,
		target: Money,
	},
	GoalLineNotPositive {
		goal: String,
		target: Money,
	},
	EnvelopeUnarchived {
		envelope: String,
	},
	BillRestarted {
		/// `None` for one with neither a name nor a payee, which goes by where
		/// it's filed and its account.
		bill: Option<String>,
		filing: Filing,
		account: Option<String>,
	},
	BillRenamed {
		from: String,
		to: String,
	},
	TagRenamed {
		from: String,
		to: String,
		bucket: String,
	},
	/// The new name already had a mapping of its own, which stays.
	TagKeepsItsBucket {
		from: String,
		to: String,
		stays: String,
		dropped: String,
	},
}

/// What an import from Actual did beyond reading the file.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct FromActual {
	/// What was changed in Actual to facts only Veritas stores, now applied.
	pub edits: Vec<ActualEdit>,
	/// The budget to move for card rows Actual deleted, split or moved
	/// (EXP-6.4).
	pub card_rows: Vec<CardRowEdit>,
}

/// The rows EXP-6 writes for what Actual changed, and what to say about it.
pub fn apply_actual_edits(
	data: &BudgetData,
	marks: &ExportMarks,
	today: CivilDate,
) -> Result<(Vec<Row>, Vec<ActualEdit>), CoreError> {
	let mut rows = Vec::new();
	let mut edits = Vec::new();
	goals(data, marks, today, &mut rows, &mut edits)?;
	archived(data, &mut rows, &mut edits);
	bills(data, marks, today, &mut rows, &mut edits)?;
	tags(data, marks, &mut rows, &mut edits);
	interest(data, today, &mut rows)?;
	Ok((rows, edits))
}

/// Interest deleted in Actual, or moved to another account, is a skipped
/// period, so it isn't added again. One changed or split there is the person's
/// own figure (docs/finance/interest.md INT-13).
fn interest(data: &BudgetData, today: CivilDate, rows: &mut Vec<Row>) -> Result<(), CoreError> {
	let loans: BTreeSet<_> = data
		.unpaid_figures
		.values()
		.map(|figure| &figure.account)
		.collect();
	let linked = LinkedRows::new(data);
	let (book, _) = InterestBook::read(&linked, today, |account| loans.contains(account));
	let mut dates = BTreeMap::new();
	for loan in book.accounts() {
		// One that can't be worked out keeps the entries it has.
		for entry in book.entries(loan).unwrap_or_default() {
			dates.extend(entry.unpaid.map(|id| (id, entry.end)));
		}
	}
	for figure in data.unpaid_figures.values() {
		if figure.transaction.is_none() {
			continue;
		}
		let answer = match data.unpaid_row(figure) {
			None => UnpaidFigure {
				status: PeriodStatus::Rejected,
				transaction: None,
				computed: None,
				..figure.clone()
			},
			Some(row) => {
				let is_dated = dates.get(&figure.id).is_none_or(|on| *on == row.date);
				let ours = figure.computed == Some(row.amount)
					&& is_dated && row.split != SplitRole::Parent;
				if figure.computed.is_none() || row.cleared || ours {
					continue;
				}
				UnpaidFigure {
					computed: None,
					..figure.clone()
				}
			}
		};
		rows.push(Row::UnpaidFigure(answer.into()));
	}
	let deleted = data.interest_periods.values().filter(|period| {
		period.status == PeriodStatus::Booked && data.interest_row(period).is_none()
	});
	// Ours is dated the period's last day until the bank's own line clears it.
	let changed = data.interest_periods.values().filter(|period| {
		data.interest_row(period).is_some_and(|row| {
			let ours = period.computed == Some(row.amount)
				&& row.date == data.last_day(period)
				&& row.split != SplitRole::Parent;
			period.computed.is_some() && !row.cleared && !ours
		})
	});
	rows.extend(changed.map(|period| {
		Row::InterestPeriod(
			InterestPeriod {
				computed: None,
				..period.clone()
			}
			.into(),
		)
	}));
	rows.extend(deleted.map(|period| {
		Row::InterestPeriod(
			InterestPeriod {
				status: PeriodStatus::Rejected,
				transaction: None,
				computed: None,
				..period.clone()
			}
			.into(),
		)
	}));
	Ok(())
}

fn goals(
	data: &BudgetData,
	marks: &ExportMarks,
	today: CivilDate,
	rows: &mut Vec<Row>,
	edits: &mut Vec<ActualEdit>,
) -> Result<(), CoreError> {
	let mut sheet: Option<EnvelopeSheet> = None;
	for stored in data.goals.values() {
		let Some(mark) = marks.goals.get(&stored.id) else {
			continue;
		};
		let Some(category) = data
			.categories
			.get(&stored.category)
			.filter(|row| !row.tombstone)
		else {
			continue;
		};
		let name = category.name.clone();
		let shown_again = mark.hidden == Some(true) && !category.hidden;
		let note = data
			.notes
			.get(stored.category.as_str())
			.and_then(Option::as_deref);
		let line = mark
			.lines
			.and_then(|lines| changed_line(lines, mark.line, goal_note(note)));
		if !(shown_again && stored.status == GoalStatus::Closed) && line.is_none() {
			continue;
		}
		if sheet.is_none() {
			sheet = Some(EnvelopeSheet::compute(data, today)?);
		}
		let Some(sheet) = &sheet else { continue };
		let month = today.year_month();
		let available = sheet
			.category(month, &stored.category)
			.map_or(Money::ZERO, |cell| cell.balance);
		let mut goal = stored.clone();
		if shown_again && goal.status == GoalStatus::Closed {
			match data.category_kind(&goal.category) {
				CategoryKind::Expense => {
					goal = engine::reopen(&goal, available);
					edits.push(ActualEdit::GoalReopened { goal: name.clone() });
				}
				kind => edits.push(ActualEdit::GoalStaysClosed {
					goal: name.clone(),
					kind,
				}),
			}
		}
		if goal.status != GoalStatus::Closed
			&& let Some(line) = line
		{
			let target = goal.target;
			match line {
				GoalNote::Amount(to) if to == target => {}
				GoalNote::Amount(to) if to > Money::ZERO => {
					let active = Goal {
						target: to,
						status: GoalStatus::Active,
						..goal
					};
					goal = engine::check_reached(sheet, &active, month).unwrap_or(active);
					edits.push(ActualEdit::TargetChanged {
						goal: name,
						from: target,
						to,
					});
				}
				GoalNote::Amount(_) => {
					edits.push(ActualEdit::GoalLineNotPositive { goal: name, target });
				}
				GoalNote::Unreadable => {
					edits.push(ActualEdit::GoalLineUnreadable { goal: name, target });
				}
				GoalNote::Several => {
					edits.push(ActualEdit::SeveralGoalLines { goal: name, target });
				}
				GoalNote::None => {}
			}
		}
		if goal != *stored {
			rows.push(Row::Goal(goal));
		}
	}
	Ok(())
}

/// What the note says now, when that isn't what it said at export. A removed
/// line isn't a new target, so it's no change.
fn changed_line(lines: i64, amount: Option<Money>, now: GoalNote) -> Option<GoalNote> {
	let is_same = match now {
		GoalNote::None => true,
		GoalNote::Amount(now) => amount == Some(now),
		GoalNote::Unreadable => lines == 1 && amount.is_none(),
		GoalNote::Several => lines > 1,
	};
	(!is_same).then_some(now)
}

/// Showing an archived envelope unarchives it, in Actual as in Veritas.
fn archived(data: &BudgetData, rows: &mut Vec<Row>, edits: &mut Vec<ActualEdit>) {
	for (id, meta) in &data.category_meta {
		let shown = data
			.categories
			.get(id)
			.filter(|row| !row.tombstone && !row.hidden);
		if let (Some(category), Some(_)) = (shown, meta.archived_on) {
			rows.push(Row::CategoryMeta(CategoryMetaRow {
				category: id.clone(),
				meta: CategoryMeta {
					archived_on: None,
					..meta.clone()
				},
			}));
			edits.push(ActualEdit::EnvelopeUnarchived {
				envelope: category.name.clone(),
			});
		}
	}
}

fn bills(
	data: &BudgetData,
	marks: &ExportMarks,
	today: CivilDate,
	rows: &mut Vec<Row>,
	edits: &mut Vec<ActualEdit>,
) -> Result<(), CoreError> {
	let linked = OnceCell::new();
	for (id, meta) in &data.schedule_meta {
		let Some(schedule) = data.schedules.get(id).filter(|row| !row.tombstone) else {
			continue;
		};
		let mut now: ScheduleMeta = meta.clone();
		let renamed = marks
			.schedule_names
			.get(id)
			.zip(schedule.name.as_deref().map(str::trim))
			.filter(|(exported, name)| !name.is_empty() && exported.as_str() != *name);
		if let Some((exported, name)) = renamed {
			now.display_name = Some(name.to_owned());
			edits.push(ActualEdit::BillRenamed {
				from: exported.clone(),
				to: name.to_owned(),
			});
		}
		if meta.paused && !schedule.completed {
			now.paused = false;
			edits.push(ActualEdit::BillRestarted {
				bill: now.display_name.clone().or_else(|| shown_name(data, id)),
				filing: filing(
					data,
					linked.get_or_init(|| LinkedRows::new(data)),
					id,
					today,
				)?,
				account: veritas_rules::schedule_parts(data, id)
					.and_then(|(_, account, _)| data.accounts.get(&account?))
					.map(|account| account.name.clone()),
			});
		}
		if now != *meta {
			rows.push(Row::ScheduleMeta(ScheduleMetaRow {
				schedule: id.clone(),
				meta: now,
			}));
		}
	}
	Ok(())
}

/// The name Bills shows: the schedule's own, else its payee's.
fn shown_name(data: &BudgetData, id: &ScheduleId) -> Option<String> {
	let own = data.schedules.get(id)?.name.as_deref().map(str::trim);
	if let Some(name) = own.filter(|name| !name.is_empty()) {
		return Some(name.to_owned());
	}
	let (payee, ..) = veritas_rules::schedule_parts(data, id)?;
	let payee = data.payees.get(&payee?)?;
	match &payee.transfer_account {
		Some(account) => data.accounts.get(account).map(|row| row.name.clone()),
		None => Some(payee.name.clone()),
	}
}

/// EXP-6.3. Every move is worked out before any is made, so two tags that
/// swapped names swap their buckets.
fn tags(data: &BudgetData, marks: &ExportMarks, rows: &mut Vec<Row>, edits: &mut Vec<ActualEdit>) {
	let mut moves: BTreeMap<&str, (&str, &str)> = BTreeMap::new();
	for (tag, bucket) in &data.tax_tags {
		if let Some(row) = marks.tag_ids.get(tag).and_then(|id| data.tags.get(id))
			&& !row.tombstone
			&& row.name != *tag
		{
			moves.insert(tag, (&row.name, bucket));
		}
	}
	let mut now = data.tax_tags.clone();
	for (from, (to, bucket)) in &moves {
		match data.tax_tags.get(*to).filter(|_| !moves.contains_key(to)) {
			Some(stays) => {
				if stays != bucket {
					edits.push(ActualEdit::TagKeepsItsBucket {
						from: (*from).to_owned(),
						to: (*to).to_owned(),
						stays: stays.clone(),
						dropped: (*bucket).to_owned(),
					});
				}
			}
			None => {
				if !moves.values().any(|(name, _)| name == from) {
					now.remove(*from);
				}
				now.insert((*to).to_owned(), (*bucket).to_owned());
				edits.push(ActualEdit::TagRenamed {
					from: (*from).to_owned(),
					to: (*to).to_owned(),
					bucket: (*bucket).to_owned(),
				});
			}
		}
	}
	for tag in data.tax_tags.keys().chain(now.keys()) {
		let bucket = now.get(tag);
		if bucket != data.tax_tags.get(tag)
			&& !rows
				.iter()
				.any(|row| matches!(row, Row::TaxTag(done) if done.tag == *tag))
		{
			rows.push(Row::TaxTag(TaxTag {
				tag: tag.clone(),
				bucket: bucket.cloned(),
			}));
		}
	}
}

/// The worked examples in docs/finance/import-export.md EXP-6. EB-5 to EB-7 also
/// run through Actual in tests/edited_in_actual.rs.
#[cfg(test)]
mod tests {
	use veritas_actual::GoalMark;
	use veritas_domain::{
		Account, AccountId, BudgetCell, BudgetType, Category, CategoryGroup, CategoryGroupId,
		CategoryId, GoalId, SplitRole, Tag, TagId, Transaction, TransactionId, YearMonth,
	};

	use super::*;

	fn today() -> CivilDate {
		CivilDate::new(2027, 3, 10).unwrap()
	}

	fn february() -> Option<YearMonth> {
		YearMonth::parse("2027-02").ok()
	}

	/// One envelope holding `available`, with a goal of 5000.00 on it.
	fn budget(available: i64, status: GoalStatus) -> BudgetData {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		let group = CategoryGroupId::new("g");
		let category = CategoryId::new("trip");
		data.category_groups.insert(
			group.clone(),
			CategoryGroup {
				id: group.clone(),
				name: "Goals".to_owned(),
				is_income: false,
				hidden: false,
				sort_order: 0.0,
				tombstone: false,
			},
		);
		data.categories.insert(
			category.clone(),
			Category {
				id: category.clone(),
				name: "Trip".to_owned(),
				group,
				is_income: false,
				hidden: false,
				sort_order: 0.0,
				tombstone: false,
			},
		);
		let month = today().year_month();
		data.budget_cells.insert(
			(month, category.clone()),
			BudgetCell {
				month,
				category: category.clone(),
				budgeted: Money::from_minor(available),
				carryover: false,
				goal: None,
				long_goal: false,
			},
		);
		data.goals.insert(
			GoalId::new("goal"),
			Goal {
				id: GoalId::new("goal"),
				category,
				target: Money::from_minor(500_000),
				target_date: None,
				icon: None,
				color: None,
				status,
				reached_month: february().filter(|_| status == GoalStatus::Reached),
				closed_month: february().filter(|_| status == GoalStatus::Closed),
				released_to: None,
				released: None,
				activity_seen_through: None,
				activity_seen_total: None,
				close_month_dismissed_available: None,
			},
		);
		data
	}

	fn mark(hidden: bool, lines: i64, line: Option<i64>) -> ExportMarks {
		let mark = GoalMark {
			hidden: Some(hidden),
			lines: Some(lines),
			line: line.map(Money::from_minor),
		};
		ExportMarks {
			goals: [(GoalId::new("goal"), mark)].into(),
			..Default::default()
		}
	}

	fn noted(mut data: BudgetData, note: &str) -> BudgetData {
		data.notes.insert("trip".to_owned(), Some(note.to_owned()));
		data
	}

	/// The goal as the import leaves it, and what it says.
	fn back(data: &BudgetData, marks: &ExportMarks) -> (Goal, Vec<ActualEdit>) {
		let (rows, edits) = apply_actual_edits(data, marks, today()).unwrap();
		let goal = match rows.as_slice() {
			[] => data.goals[&GoalId::new("goal")].clone(),
			[Row::Goal(goal)] => goal.clone(),
			other => panic!("only the goal may change: {other:?}"),
		};
		(goal, edits)
	}

	#[test]
	fn a_changed_goal_line_is_a_new_target_eb_1_and_eb_2() {
		let exported = mark(false, 1, Some(500_000));
		for (line, target, status) in [
			("#goal 6000", 600_000, GoalStatus::Active),
			("#goal 4000", 400_000, GoalStatus::Reached),
		] {
			let data = noted(budget(500_000, GoalStatus::Reached), line);
			let (goal, edits) = back(&data, &exported);
			assert_eq!(goal.target, Money::from_minor(target));
			assert_eq!(goal.status, status, "{line}");
			assert_eq!(goal.reached_month, february(), "{line}");
			assert_eq!(edits.len(), 1);
		}
	}

	#[test]
	fn nothing_changes_when_the_line_didnt_or_is_gone_eb_3_and_eb_4() {
		let old_line = mark(false, 1, Some(300_000));
		let kept = noted(budget(0, GoalStatus::Active), "#goal 3000.00");
		let removed = budget(0, GoalStatus::Active);
		let to_the_target = noted(budget(0, GoalStatus::Active), "#goal 5000");
		let unreadable_before = noted(budget(0, GoalStatus::Active), "#goal soon");
		let two_before = noted(budget(0, GoalStatus::Active), "#goal 1\n#goal 2");
		let from_an_older_export = ExportMarks {
			goals: [(
				GoalId::new("goal"),
				GoalMark {
					hidden: None,
					lines: None,
					line: None,
				},
			)]
			.into(),
			..Default::default()
		};
		let changed = noted(budget(0, GoalStatus::Active), "#goal 9");
		for (data, marks) in [
			(&kept, &old_line),
			(&removed, &old_line),
			(&to_the_target, &old_line),
			(&unreadable_before, &mark(false, 1, None)),
			(&two_before, &mark(false, 2, None)),
			(&changed, &from_an_older_export),
			(&changed, &ExportMarks::default()),
		] {
			let (rows, edits) = apply_actual_edits(data, marks, today()).unwrap();
			assert_eq!((rows, edits), (vec![], vec![]), "{:?}", data.notes);
		}
	}

	#[test]
	fn a_line_added_in_actual_sets_the_target() {
		let data = noted(budget(0, GoalStatus::Active), "#goal 70");
		let (goal, _) = back(&data, &mark(false, 0, None));
		assert_eq!(goal.target, Money::from_minor(7_000));
	}

	#[test]
	fn only_an_envelope_hidden_at_export_reopens_its_goal_eb_5_and_eb_6() {
		let data = budget(0, GoalStatus::Closed);
		let (goal, edits) = back(&data, &mark(true, 0, None));
		assert_eq!(goal.status, GoalStatus::Active);
		assert_eq!(
			edits,
			[ActualEdit::GoalReopened {
				goal: "Trip".to_owned()
			}]
		);
		let (goal, edits) = back(&data, &mark(false, 0, None));
		assert_eq!(goal.status, GoalStatus::Closed);
		assert_eq!(edits, []);

		let retargeted = noted(data, "#goal 60");
		let (goal, edits) = back(&retargeted, &mark(true, 0, None));
		assert_eq!(goal.target, Money::from_minor(6_000));
		assert_eq!(edits.len(), 2, "{edits:?}");
		let (goal, edits) = back(&retargeted, &mark(false, 0, None));
		assert_eq!(
			goal.target,
			Money::from_minor(500_000),
			"a closed goal is history"
		);
		assert_eq!(edits, []);
	}

	/// What tags and mappings say after the ones in `renamed` got new names.
	fn tagged(mapped: &[(&str, &str)], renamed: &[(&str, &str)]) -> (Vec<(String, String)>, usize) {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		let mut marks = ExportMarks::default();
		for (tag, bucket) in mapped {
			data.tax_tags
				.insert((*tag).to_owned(), (*bucket).to_owned());
			let id = TagId::new(format!("id-{tag}"));
			marks.tag_ids.insert((*tag).to_owned(), id.clone());
			let name = renamed
				.iter()
				.find(|(from, _)| from == tag)
				.map_or(*tag, |(_, to)| *to);
			data.tags.insert(
				id.clone(),
				Tag {
					id,
					name: name.to_owned(),
					color: None,
					description: None,
					hidden: false,
					tombstone: false,
				},
			);
		}
		let (rows, edits) = apply_actual_edits(&data, &marks, today()).unwrap();
		for row in rows {
			let Row::TaxTag(TaxTag { tag, bucket }) = row else {
				panic!("only a mapping may change: {row:?}")
			};
			match bucket {
				Some(bucket) => data.tax_tags.insert(tag, bucket),
				None => data.tax_tags.remove(&tag),
			};
		}
		(data.tax_tags.into_iter().collect(), edits.len())
	}

	#[test]
	fn a_bucket_follows_its_tag_exp_6_3() {
		let (medical, none) = (("med", "medical"), ("gift", "none"));
		let hsa = ("health", "hsa");
		let pairs = |rows: &[(&str, &str)]| {
			rows.iter()
				.map(|(tag, bucket)| ((*tag).to_owned(), (*bucket).to_owned()))
				.collect::<Vec<_>>()
		};
		for (mapped, renamed, expected, said) in [
			(
				&[medical][..],
				&[("med", "care")][..],
				&[("care", "medical")][..],
				1,
			),
			(&[none], &[("gift", "given")], &[("given", "none")], 1),
			(
				&[medical, hsa],
				&[("med", "health"), ("health", "med")],
				&[("health", "medical"), ("med", "hsa")],
				2,
			),
			(
				&[medical, hsa],
				&[("med", "health")],
				&[("health", "hsa"), ("med", "medical")],
				1,
			),
			(
				&[medical, ("health", "medical")],
				&[("med", "health")],
				&[("health", "medical"), ("med", "medical")],
				0,
			),
			(&[medical], &[], &[medical], 0),
		] {
			assert_eq!(
				tagged(mapped, renamed),
				(pairs(expected), said),
				"{renamed:?}"
			);
		}
	}

	#[test]
	fn a_rename_moves_no_row_out_of_its_total_eb_7() {
		let mut data = budget(0, GoalStatus::Active);
		let account = AccountId::new("a");
		data.accounts.insert(
			account.clone(),
			Account {
				id: account.clone(),
				name: "Checking".to_owned(),
				off_budget: false,
				closed: false,
				group: None,
				sort_order: 0.0,
				tombstone: false,
				last_reconciled: None,
			},
		);
		let id = TransactionId::new("t");
		data.transactions.insert(
			id.clone(),
			Transaction {
				id,
				account,
				date: today(),
				amount: Money::from_minor(-3_000),
				payee: None,
				imported_payee: None,
				category: Some(CategoryId::new("trip")),
				notes: Some("Checkup #health".to_owned()),
				cleared: true,
				reconciled: false,
				split: SplitRole::None,
				transfer: None,
				schedule: None,
				starting_balance: false,
				sort_order: 0.0,
				tombstone: false,
				split_error: None,
			},
		);
		let tag = TagId::new("tag");
		data.tags.insert(
			tag.clone(),
			Tag {
				id: tag.clone(),
				name: "health".to_owned(),
				color: None,
				description: None,
				hidden: false,
				tombstone: false,
			},
		);
		data.tax_tags.insert("med".to_owned(), "medical".to_owned());
		let marks = ExportMarks {
			tag_ids: [("med".to_owned(), tag)].into(),
			..Default::default()
		};
		let medical = |data: &BudgetData| {
			let rows = veritas_reports::classify(data);
			let summary = veritas_reports::tax_summary(data, &rows, 2027).unwrap();
			summary
				.bucket(veritas_reports::Bucket::Medical)
				.map(|total| total.total.minor())
		};
		assert_eq!(medical(&data), None, "the old name counts nothing");
		let (rows, _) = apply_actual_edits(&data, &marks, today()).unwrap();
		for row in rows {
			let change = veritas_domain::Change::put(&data, row);
			change.apply(&mut data);
		}
		assert_eq!(medical(&data), Some(3_000));
		assert_eq!(data.tax_tags.len(), 1);
	}
}
