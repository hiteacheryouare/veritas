//! CLS-12.20: amounts an older Actual or Veritas saved at a 0-place
//! currency's own scale. Veritas never guesses which are old and never
//! rewrites them. It counts what could be old, shows a one-time notice and
//! lists an informational audit finding.

use veritas_domain::{BudgetData, Money, Row, Setting, SettingKey};

const ONE_SCALE: &str = SettingKey::ONE_SCALE;

/// What could hold an old-scale amount: non-zero `zero_budgets.amount`,
/// `zero_budgets.goal`, `zero_budget_months.buffered` and
/// `veritas_goal.target_cents`.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct OldScaleCounts {
	pub budget_amounts: u64,
	pub holds: u64,
	pub stored_goals: u64,
	pub veritas_goals: u64,
}

impl OldScaleCounts {
	/// The audit finding's words: "{n} budget amounts, {n} holds, {n} stored
	/// goals, {n} Veritas goals".
	pub fn summary(&self) -> String {
		format!(
			"{} budget amounts, {} holds, {} stored goals, {} Veritas goals",
			self.budget_amounts, self.holds, self.stored_goals, self.veritas_goals
		)
	}
}

/// The counts for a budget that may hold old-scale amounts: its currency
/// doesn't have 2 places, it wasn't created under the one-scale rule, and at
/// least one value could be old. `None` otherwise.
pub fn old_scale_counts(data: &BudgetData) -> Option<OldScaleCounts> {
	if data.format.decimal_places() == 2
		|| data
			.settings
			.get(&SettingKey::AmountScale)
			.map(String::as_str)
			== Some(ONE_SCALE)
	{
		return None;
	}
	let non_zero = |amount: &Money| *amount != Money::ZERO;
	let count = |n: usize| u64::try_from(n).unwrap_or(u64::MAX);
	let counts = OldScaleCounts {
		budget_amounts: count(
			data.budget_cells
				.values()
				.filter(|cell| non_zero(&cell.budgeted))
				.count(),
		),
		holds: count(
			data.holds
				.values()
				.flatten()
				.filter(|hold| non_zero(hold))
				.count(),
		),
		stored_goals: count(
			data.budget_cells
				.values()
				.filter(|cell| cell.goal.as_ref().is_some_and(non_zero))
				.count(),
		),
		veritas_goals: count(
			data.goals
				.values()
				.filter(|goal| non_zero(&goal.target))
				.count(),
		),
	};
	(counts != OldScaleCounts::default()).then_some(counts)
}

/// The Budget and Goals screens' notice, until the user dismisses it.
pub fn old_scale_notice(data: &BudgetData) -> Option<String> {
	old_scale_counts(data)?;
	if data
		.settings
		.contains_key(&SettingKey::AmountScaleNoticeDismissed)
	{
		return None;
	}
	let currency = data.format.currency_code.as_deref().unwrap_or_default();
	Some(format!(
		"Amounts in this budget are read at 2 decimals in every currency, as Actual 26.12 reads them. Amounts that Actual 26.11 or an older Veritas saved at {currency}'s own scale read 100 times too small. Enter them again to correct them."
	))
}

/// Dismissing the notice, a settings write outside undo.
pub fn dismiss_notice_rows(data: &BudgetData) -> Vec<Row> {
	if data
		.settings
		.contains_key(&SettingKey::AmountScaleNoticeDismissed)
	{
		return Vec::new();
	}
	vec![Row::Setting(Setting {
		key: SettingKey::AmountScaleNoticeDismissed,
		value: Some("1".to_owned()),
	})]
}

#[cfg(test)]
mod tests {
	use veritas_domain::{BudgetCell, BudgetType, CategoryId, YearMonth};

	use super::*;

	fn yen() -> BudgetData {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		data.format.currency_code = Some("JPY".to_owned());
		data
	}

	fn cell(data: &mut BudgetData, month: &str, budgeted: i64, goal: Option<i64>) {
		let month = YearMonth::parse(month).unwrap();
		let category = CategoryId::new("food");
		data.budget_cells.insert(
			(month, category.clone()),
			BudgetCell {
				month,
				category,
				budgeted: Money::from_minor(budgeted),
				carryover: false,
				goal: goal.map(Money::from_minor),
				long_goal: false,
			},
		);
	}

	#[test]
	fn cls_12_20_counts_what_could_be_old_in_a_yen_budget_without_the_stamp() {
		let mut data = yen();
		assert_eq!(old_scale_counts(&data), None, "nothing to count");
		cell(&mut data, "2026-11", 30_000, Some(30_000));
		cell(&mut data, "2026-12", 0, None);
		data.holds.insert(
			YearMonth::parse("2026-11").unwrap(),
			Some(Money::from_minor(5)),
		);
		let counts = old_scale_counts(&data).unwrap();
		assert_eq!(
			counts.summary(),
			"1 budget amounts, 1 holds, 1 stored goals, 0 Veritas goals"
		);
		assert!(
			old_scale_notice(&data)
				.unwrap()
				.contains("saved at JPY's own scale")
		);
	}

	#[test]
	fn cls_12_20_the_stamp_or_two_places_mean_no_notice_and_dismissal_keeps_the_finding() {
		let mut data = yen();
		cell(&mut data, "2026-11", 30_000, None);
		data.settings
			.insert(SettingKey::AmountScaleNoticeDismissed, "1".to_owned());
		assert_eq!(old_scale_notice(&data), None, "dismissed");
		assert!(
			old_scale_counts(&data).is_some(),
			"the audit still lists it"
		);
		assert!(dismiss_notice_rows(&data).is_empty());
		data.settings
			.insert(SettingKey::AmountScale, ONE_SCALE.to_owned());
		assert_eq!(old_scale_counts(&data), None, "created under one scale");
		let mut usd = data.clone();
		usd.settings.clear();
		usd.format.currency_code = Some("USD".to_owned());
		assert_eq!(
			old_scale_counts(&usd),
			None,
			"2 places never had two scales"
		);
	}
}
