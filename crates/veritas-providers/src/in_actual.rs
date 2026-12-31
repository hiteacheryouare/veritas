//! What an Actual export writes for a person to read in Actual, where Actual
//! itself has nothing (docs/export-audit.md 4.3 and 7.3).

use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	Account, AccountId, AccountKind, AccountMeta, BudgetData, Category, CategoryKind, CategoryMeta,
	CivilDate, Goal, GoalNote, GoalStatus, ScheduleId, goal_note, note_template_names, rate_text,
	stored_template_names, tax_bucket_name,
};

/// EXP-6.6: Actual shows a goal's target from the note's one readable `#goal`
/// line or, with none, from the latest month's long-term goal. Another amount
/// there isn't this target.
pub(crate) fn is_target_in_actual(data: &BudgetData, goal: &Goal) -> bool {
	let note = data
		.notes
		.get(goal.category.as_str())
		.and_then(Option::as_deref);
	match goal_note(note) {
		GoalNote::Amount(amount) => amount == goal.target,
		GoalNote::Unreadable | GoalNote::Several => false,
		GoalNote::None => data
			.budget_cells
			.values()
			.filter(|cell| cell.category == goal.category && cell.long_goal)
			.max_by_key(|cell| cell.month)
			.is_some_and(|cell| cell.goal == Some(goal.target)),
	}
}

pub(crate) fn account_note_id(account: impl std::fmt::Display) -> String {
	format!("account-{account}")
}

/// "June 2028". A goal's date is a month to a person, whatever its day.
fn month(date: CivilDate) -> String {
	date.naive().format("%B %Y").to_string()
}

/// A closed goal is history, so it gets no words.
pub(crate) fn goal_words(data: &BudgetData, goal: &Goal) -> Option<String> {
	if goal.status == GoalStatus::Closed {
		return None;
	}
	match (is_target_in_actual(data, goal), goal.target_date.map(month)) {
		(false, Some(date)) => Some(format!("goal of {} by {date}", goal.target)),
		(false, None) => Some(format!("goal of {}", goal.target)),
		(true, Some(date)) => Some(format!("goal date {date}")),
		(true, None) => None,
	}
}

pub(crate) fn kind_words(category: &Category, meta: &CategoryMeta) -> Option<&'static str> {
	match CategoryKind::effective(category.is_income, meta.kind).0 {
		CategoryKind::Savings => Some("savings"),
		CategoryKind::DebtPrincipal => Some("debt paydown"),
		CategoryKind::Income | CategoryKind::Expense => None,
	}
}

pub(crate) fn bucket_words(meta: &CategoryMeta) -> Option<String> {
	let name = tax_bucket_name(meta.tax_bucket.as_deref()?)?;
	Some(format!("tax bucket {name}"))
}

/// A `#` would make the line a tag, and a line break would end it.
fn fits_on_a_line(name: &str) -> bool {
	!name.contains(|c: char| c == '#' || c.is_control())
}

/// EXP-6.7: what the person typed, never the lender's own terms.
/// `rate_e8` is today's.
pub(crate) fn loan_words(
	account: &Account,
	meta: &AccountMeta,
	rate_e8: Option<i64>,
) -> Option<String> {
	if account.tombstone || !account.off_budget || meta.kind == Some(AccountKind::Asset) {
		return None;
	}
	let words: Vec<String> = [
		rate_e8.map(|rate| format!("rate {}%", rate_text(rate, '.'))),
		meta.lender
			.as_deref()
			.map(str::trim)
			.filter(|name| !name.is_empty() && fits_on_a_line(name))
			.map(|name| format!("lender {name}")),
		meta.loan_payment.map(|amount| format!("payment {amount}")),
		meta.loan_payment_day
			.map(|day| format!("payment day {day}")),
	]
	.into_iter()
	.flatten()
	.collect();
	(!words.is_empty()).then(|| format!("loan, {}", words.join(", ")))
}

/// A debt's rate on `today`. A savings rate isn't one of its loan details.
pub(crate) fn loan_rate_on(
	data: &BudgetData,
	account: &AccountId,
	today: CivilDate,
) -> Option<i64> {
	let is_debt = data
		.account_meta
		.get(account)
		.is_some_and(|meta| meta.kind == Some(AccountKind::Liability));
	is_debt.then(|| data.rate_on(account, today)).flatten()
}

/// Today's rate of each loan in basis points, for a reader that knows no
/// finer one (INT-13).
pub fn loan_rates_in_bps(data: &BudgetData, today: CivilDate) -> BTreeMap<AccountId, i64> {
	data.account_meta
		.keys()
		.filter_map(|id| {
			let rate = loan_rate_on(data, id, today)?;
			Some((id.clone(), (rate + 5_000) / 10_000))
		})
		.collect()
}

/// Whether [`loan_words`] says everything `meta` has about the loan.
pub(crate) fn loan_words_say_it_all(account: &Account, meta: &AccountMeta) -> bool {
	loan_words(account, meta, None).is_some() && meta.lender.as_deref().is_none_or(fits_on_a_line)
}

/// The `Veritas:` line of each note that gets one, by note id: one line with
/// every fact on it, and never a `#` (EXA-8, EXA-9).
pub fn note_lines(data: &BudgetData, today: CivilDate) -> BTreeMap<String, String> {
	let live = |id| {
		data.categories
			.get(id)
			.filter(|row: &&Category| !row.tombstone)
	};
	let mut parts: BTreeMap<String, Vec<String>> = BTreeMap::new();
	let mut add = |id: String, words: Option<String>| {
		if let Some(words) = words {
			parts.entry(id).or_default().push(words);
		}
	};
	for goal in data.goals.values() {
		if live(&goal.category).is_some() {
			add(goal.category.to_string(), goal_words(data, goal));
		}
	}
	for (id, meta) in &data.category_meta {
		if let Some(category) = live(id) {
			add(
				id.to_string(),
				kind_words(category, meta).map(str::to_owned),
			);
			add(id.to_string(), bucket_words(meta));
		}
	}
	for (id, meta) in &data.account_meta {
		if let Some(account) = data.accounts.get(id) {
			add(
				account_note_id(id),
				loan_words(account, meta, loan_rate_on(data, id, today)),
			);
		}
	}
	parts
		.into_iter()
		.map(|(id, parts)| (id, format!("Veritas: {}", parts.join("; "))))
		.collect()
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ScheduleNames {
	pub filled: BTreeMap<ScheduleId, String>,
	/// Schedules left without a name: another one there has it, or a budget
	/// template asks for it.
	pub kept_back: BTreeSet<ScheduleId>,
}

/// Veritas's names for the schedules Actual shows without one. Actual refuses
/// two live schedules with a name (`lc/server/schedules/app.ts:295-311`), and
/// its templates find a schedule by name (`lc/server/budget/schedule-template.ts:51-73`),
/// so a name a template already asks for could start budgeting money (EXA-1).
pub fn schedule_names(data: &BudgetData) -> ScheduleNames {
	let mut taken: BTreeMap<&str, usize> = BTreeMap::new();
	let mut wanted: Vec<(&ScheduleId, &str)> = Vec::new();
	for (id, schedule) in &data.schedules {
		if schedule.tombstone {
			continue;
		}
		let shown = data
			.schedule_meta
			.get(id)
			.and_then(|meta| meta.display_name.as_deref())
			.map(str::trim)
			.filter(|name| !name.is_empty());
		let name = match (&schedule.name, shown) {
			(Some(name), _) => name.trim(),
			(None, Some(name)) => {
				wanted.push((id, name));
				name
			}
			(None, None) => continue,
		};
		*taken.entry(name).or_default() += 1;
	}
	let mut names = ScheduleNames::default();
	for (id, name) in wanted {
		if taken.get(name).is_some_and(|count| *count > 1) || a_template_names(data, name) {
			names.kept_back.insert(id.clone());
		} else {
			names.filled.insert(id.clone(), name.to_owned());
		}
	}
	names
}

fn a_template_names(data: &BudgetData, name: &str) -> bool {
	data.notes
		.values()
		.flatten()
		.any(|note| note_template_names(note, name))
		|| data
			.category_templates
			.values()
			.filter_map(|templates| templates.goal_def.as_deref())
			.any(|stored| stored_template_names(stored, name))
}
