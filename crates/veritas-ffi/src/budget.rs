use veritas_domain::{BudgetData, CategoryId, CivilDate, CoreError, Money, Row, YearMonth};
use veritas_engine::{BudgetEditor, BudgetWrites, CategoryMonth, Envelope, EnvelopeSheet};

use crate::Month;
use crate::money::CategoryKind;

/// How an amount reads on screen. The app picks the colour, icon and word.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum MoneyTone {
	Available,
	/// 20% or less of the envelope is left.
	Low,
	Overspent,
	Income,
	/// Exactly zero.
	Neutral,
}

/// One envelope in one month.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct EnvelopeRow {
	pub id: String,
	pub name: String,
	pub hidden: bool,
	pub budgeted: i64,
	pub spent: i64,
	pub available: i64,
	/// Rolls an overspent balance into next month instead of To Budget.
	pub carryover: bool,
	pub tone: MoneyTone,
	/// How full the drain bar is: available ÷ (carried in + budgeted), 0 to 1.
	pub fill: f64,
	pub note: Option<String>,
	/// v20. The category's effective kind (CLS-3, CLS-3.1): Actual's income
	/// flag wins, else the Veritas kind, else `expense`. Hidden and archived
	/// categories keep their kind (CLS-3.2). uniffi has no enum default, so
	/// Swift written before v20 uses an initializer without `kind` that gives
	/// `.expense` (`Sources/VeritasCore/EnvelopeRowDefaults.swift`).
	pub kind: CategoryKind,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct EnvelopeGroup {
	pub id: String,
	pub name: String,
	pub is_income: bool,
	pub hidden: bool,
	pub budgeted: i64,
	pub spent: i64,
	pub available: i64,
	pub envelopes: Vec<EnvelopeRow>,
	/// v40. The group's note, from `notes` under the group's id.
	#[uniffi(default = None)]
	pub note: Option<String>,
}

/// What one stretch of the To Budget card's allocation bar stands for (TB-11).
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum AllocationKind {
	/// An expense group's budgeted amount.
	Group,
	/// Held for next month.
	Held,
	/// Money still to budget. The hatched stretch.
	ToBudget,
	/// What negative groups took back out of the budgeted total ("Reduced
	/// by"). A legend entry only: it has no width.
	Reduced,
	/// Budgeted beyond what there is. A legend entry only: it has no width.
	Over,
}

/// One entry of the allocation bar and its legend, in drawing order (TB-11.2).
/// The legend shows `amount`; the bar draws `weight`. The app shows no percentage.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct AllocationSegment {
	pub kind: AllocationKind,
	pub group_id: Option<String>,
	pub label: String,
	/// The true figure. Always above zero.
	pub amount: i64,
	/// v43, TB-11.2. The width the bar gives it: `amount` cut so the weights
	/// never add up to more than the money there was to budget. Zero for
	/// `Reduced` and `Over`, and for anything past the cut.
	#[uniffi(default = 0)]
	pub weight: i64,
}

/// The Budget screen for one month (R-BUD-1). Groups and envelopes are in
/// Actual's order, income last.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct BudgetMonth {
	pub month: Month,
	/// The months Actual has created, oldest and newest.
	pub first_month: Month,
	pub last_month: Month,
	pub to_budget: i64,
	/// `overspent` below zero (budgeted more than there is), `neutral` at
	/// zero, `income` with money left to budget.
	pub to_budget_tone: MoneyTone,
	pub income: i64,
	pub from_last_month: i64,
	pub overspent_last_month: i64,
	pub budgeted: i64,
	/// Held for next month.
	pub for_next_month: i64,
	pub spent: i64,
	pub available: i64,
	pub groups: Vec<EnvelopeGroup>,
	/// v31, CLS-12.20: the one-time notice for a budget that may hold
	/// amounts saved at a 0-place currency's own scale, until dismissed.
	pub old_scale_notice: Option<String>,
	/// v43, TB-11.1. Actual's `available-funds`: income plus carried in.
	#[uniffi(default = 0)]
	pub available_funds: i64,
	/// v43, TB-11.1. What the expense groups budgeted, as a positive figure
	/// (`budgeted` is Actual's negated total).
	#[uniffi(default = 0)]
	pub budgeted_total: i64,
	/// v43, TB-11.2. Where this month's money went. Empty when nothing is
	/// budgeted, held, left or over.
	#[uniffi(default = [])]
	pub allocation: Vec<AllocationSegment>,
	/// v43, TB-1.1. To Budget is $0 because money was assigned or held, not
	/// because the month is empty. The card says "All assigned" only then.
	#[uniffi(default = false)]
	pub all_assigned: bool,
}

/// TB-11.2: the expense groups' budgeted amounts, then what is held, then what
/// is left (hatched), then "Reduced by" what negative groups took out and, when
/// overbudgeted, the amount over. A group at or below zero draws nothing.
/// `money` is what there was to budget, available funds plus last month's
/// overspending, never below zero; the weights are cut to it in drawing order.
pub(crate) fn allocation(
	groups: &[EnvelopeGroup],
	held: i64,
	to_budget: i64,
	money: i64,
) -> Result<Vec<AllocationSegment>, CoreError> {
	let mut segments: Vec<AllocationSegment> = Vec::new();
	let mut reduced = 0i64;
	for group in groups.iter().filter(|group| !group.is_income) {
		if group.budgeted > 0 {
			segments.push(AllocationSegment {
				kind: AllocationKind::Group,
				group_id: Some(group.id.clone()),
				label: if group.hidden {
					format!("{} (hidden)", group.name)
				} else {
					group.name.clone()
				},
				amount: group.budgeted,
				weight: 0,
			});
		} else if group.budgeted < 0 {
			let taken = group.budgeted.checked_neg().ok_or(CoreError::Overflow)?;
			reduced = reduced.checked_add(taken).ok_or(CoreError::Overflow)?;
		}
	}
	for (kind, label, amount) in [
		(AllocationKind::Held, "Held for next month", held),
		(AllocationKind::ToBudget, "To Budget", to_budget),
	] {
		if amount > 0 {
			segments.push(AllocationSegment {
				kind,
				group_id: None,
				label: label.to_owned(),
				amount,
				weight: 0,
			});
		}
	}
	let mut remaining = money.max(0);
	for segment in &mut segments {
		segment.weight = segment.amount.min(remaining);
		remaining -= segment.weight;
	}
	if reduced > 0 {
		segments.push(AllocationSegment {
			kind: AllocationKind::Reduced,
			group_id: None,
			label: "Reduced by".to_owned(),
			amount: reduced,
			weight: 0,
		});
	}
	if to_budget < 0 {
		segments.push(AllocationSegment {
			kind: AllocationKind::Over,
			group_id: None,
			label: "Overbudgeted".to_owned(),
			amount: to_budget.checked_neg().ok_or(CoreError::Overflow)?,
			weight: 0,
		});
	}
	Ok(segments)
}

/// TB-1.1: To Budget is $0 because money was assigned or held. An empty month
/// is $0 too, but nothing was assigned in it.
pub(crate) fn all_assigned(to_budget: i64, budgeted_total: i64, held: i64) -> bool {
	to_budget == 0 && (budgeted_total > 0 || held > 0)
}

/// CLS-12.18 rule 7: a tone Actual draws compares the number as displayed,
/// rounded half away from zero to the unit the budget shows, so a yen
/// balance of -49, shown as ¥0, is not overspent.
pub(crate) fn as_shown(amount: Money, data: &BudgetData) -> i64 {
	let unit: i64 = match (data.format.hide_fraction, data.format.decimal_places()) {
		(true, _) | (false, 0) => 100,
		(false, 1) => 10,
		_ => return amount.minor(),
	};
	let units =
		(i128::from(amount.minor().unsigned_abs()) + i128::from(unit / 2)) / i128::from(unit);
	let shown = i64::try_from(units * i128::from(unit)).unwrap_or(i64::MAX);
	if amount.is_negative() { -shown } else { shown }
}

fn to_budget_tone(to_budget: i64) -> MoneyTone {
	match to_budget {
		..0 => MoneyTone::Overspent,
		0 => MoneyTone::Neutral,
		_ => MoneyTone::Income,
	}
}

/// `YYYY-MM-DD`, the local civil date the app passes as today.
pub(crate) fn civil_date(text: &str) -> Result<CivilDate, CoreError> {
	let invalid = || CoreError::Invalid(format!("{text} isn't a date."));
	let mut parts = text.splitn(3, '-').map(str::parse::<u32>);
	match (parts.next(), parts.next(), parts.next()) {
		(Some(Ok(year)), Some(Ok(month)), Some(Ok(day))) => {
			CivilDate::new(i32::try_from(year).map_err(|_| invalid())?, month, day)
		}
		_ => Err(invalid()),
	}
}

pub(crate) fn year_month(month: Month) -> Result<YearMonth, CoreError> {
	YearMonth::new(month.year, month.month)
}

pub(crate) fn budget_month(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	month: Month,
) -> Result<BudgetMonth, CoreError> {
	let month = year_month(month)?;
	let (Some(&first), Some(&last)) = (sheet.months().first(), sheet.months().last()) else {
		return Err(CoreError::Invalid(
			"This budget has no months yet.".to_owned(),
		));
	};
	let month = month.clamp(first, last);
	let summary = sheet
		.summary(month)
		.ok_or_else(|| CoreError::Invalid(format!("{month} isn't in this budget.")))?;
	let mut groups = Vec::new();
	for (group_id, categories) in sheet.group_order() {
		let (Some(group), Some(totals)) = (
			data.category_groups.get(group_id),
			sheet.group(month, group_id),
		) else {
			continue;
		};
		let envelopes = categories
			.into_iter()
			.filter_map(|id| {
				let category = data.categories.get(id)?;
				let cell = sheet.category(month, id)?;
				let (tone, fill) = tone_and_fill(cell, as_shown(cell.balance, data));
				Some(EnvelopeRow {
					id: id.to_string(),
					name: category.name.clone(),
					hidden: category.hidden,
					budgeted: cell.budgeted.minor(),
					spent: cell.spent.minor(),
					available: cell.balance.minor(),
					carryover: cell.carryover,
					tone,
					fill,
					note: data.notes.get(id.as_str()).cloned().flatten(),
					kind: data.category_kind(id).into(),
				})
			})
			.collect();
		groups.push(EnvelopeGroup {
			id: group_id.to_string(),
			name: group.name.clone(),
			is_income: group.is_income,
			hidden: group.hidden,
			budgeted: totals.budgeted.minor(),
			spent: totals.spent.minor(),
			available: totals.balance.minor(),
			envelopes,
			note: data.notes.get(group_id.as_str()).cloned().flatten(),
		});
	}
	let budgeted_total = summary
		.total_budgeted
		.minor()
		.checked_neg()
		.ok_or(CoreError::Overflow)?;
	let money = summary
		.available_funds
		.minor()
		.checked_add(summary.last_month_overspent.minor())
		.ok_or(CoreError::Overflow)?;
	let allocation = allocation(
		&groups,
		summary.for_next_month.minor(),
		summary.to_budget.minor(),
		money,
	)?;
	let all_assigned = all_assigned(
		summary.to_budget.minor(),
		budgeted_total,
		summary.for_next_month.minor(),
	);
	Ok(BudgetMonth {
		month: month.into(),
		first_month: first.into(),
		last_month: last.into(),
		to_budget: summary.to_budget.minor(),
		to_budget_tone: to_budget_tone(as_shown(summary.to_budget, data)),
		income: summary.total_income.minor(),
		from_last_month: summary.from_last_month.minor(),
		overspent_last_month: summary.last_month_overspent.minor(),
		budgeted: summary.total_budgeted.minor(),
		for_next_month: summary.for_next_month.minor(),
		spent: summary.total_spent.minor(),
		available: summary.total_balance.minor(),
		groups,
		old_scale_notice: veritas_session::amount_scale::old_scale_notice(data),
		available_funds: summary.available_funds.minor(),
		budgeted_total,
		allocation,
		all_assigned,
	})
}

/// The Budget screen's months side by side, oldest first: `count` months from
/// `first`, moved back so the last is still a month Actual has created
/// (DynamicBudgetTable.tsx `latestStartMonth`), and never more months than
/// there are.
pub(crate) fn budget_months(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	first: Month,
	count: u32,
) -> Result<Vec<BudgetMonth>, CoreError> {
	let months = sheet.months();
	if months.is_empty() {
		return Err(CoreError::Invalid(
			"This budget has no months yet.".to_owned(),
		));
	}
	let count = usize::try_from(count)
		.unwrap_or(usize::MAX)
		.clamp(1, months.len());
	let first = year_month(first)?;
	let start = months
		.partition_point(|month| *month < first)
		.min(months.len() - count);
	months[start..start + count]
		.iter()
		.map(|&month| budget_month(data, sheet, month.into()))
		.collect()
}

/// design/tokens.md, drain bars: what's left of carried-in plus budgeted.
/// Spending is negative, so carried in + budgeted is available − spent.
/// Overspent and zero read from `shown`, the balance as displayed.
fn tone_and_fill(cell: &CategoryMonth, shown: i64) -> (MoneyTone, f64) {
	let available = cell.balance.minor();
	if cell.is_income {
		return (MoneyTone::Income, 0.0);
	}
	if shown < 0 {
		return (MoneyTone::Overspent, 0.0);
	}
	if shown == 0 {
		return (MoneyTone::Neutral, 0.0);
	}
	let start = available - cell.spent.minor();
	let fill = if start <= 0 {
		1.0
	} else {
		(available as f64 / start as f64).clamp(0.0, 1.0)
	};
	let tone = if fill <= 0.2 {
		MoneyTone::Low
	} else {
		MoneyTone::Available
	};
	(tone, fill)
}

/// Where budget moves to or from: an envelope, or To Budget when `None`.
pub(crate) fn envelope(id: &Option<String>) -> Envelope {
	match id {
		Some(id) => Envelope::Category(CategoryId::new(id)),
		None => Envelope::ToBudget,
	}
}

/// Runs a budget edit against a sheet that covers `month`. Values in a month
/// don't depend on later ones, so the sheet stops there.
/// Plans a budget action against the session's cached sheet. A month the
/// sheet doesn't cover, beyond the months Actual has created as of today, gets
/// a sheet of its own.
pub(crate) fn edit(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	month: Month,
	write: impl FnOnce(&BudgetEditor<'_>, YearMonth) -> Result<BudgetWrites, CoreError>,
) -> Result<Vec<Row>, CoreError> {
	let month = year_month(month)?;
	let own;
	let sheet = if sheet.months().contains(&month) {
		sheet
	} else {
		own = EnvelopeSheet::compute(data, month.first_day())?;
		&own
	};
	let editor = BudgetEditor::new(data, sheet);
	let writes = write(&editor, month)?;
	Ok(veritas_session::writes::rows(data, &writes))
}

pub(crate) fn money(minor: i64) -> Money {
	Money::from_minor(minor)
}

#[cfg(test)]
mod tests {
	use super::*;

	fn cell(budgeted: i64, spent: i64, balance: i64) -> CategoryMonth {
		CategoryMonth {
			budgeted: Money::from_minor(budgeted),
			spent: Money::from_minor(spent),
			balance: Money::from_minor(balance),
			..CategoryMonth::default()
		}
	}

	fn tone_and_fill_exact(cell: &CategoryMonth) -> (MoneyTone, f64) {
		tone_and_fill(cell, cell.balance.minor())
	}

	#[test]
	fn the_drain_bar_shows_what_is_left_of_carried_in_plus_budgeted() {
		// design/mockups/budget.html: Gas has 43.90 of 140.00 left.
		let (tone, fill) = tone_and_fill_exact(&cell(14_000, -9_610, 4_390));
		assert_eq!(tone, MoneyTone::Available);
		assert!((fill - 0.3136).abs() < 0.001);
	}

	#[test]
	fn twenty_percent_or_less_left_is_low() {
		assert_eq!(
			tone_and_fill_exact(&cell(6_000, -5_120, 880)).0,
			MoneyTone::Low
		);
		assert_eq!(
			tone_and_fill_exact(&cell(10_000, -8_000, 2_000)).0,
			MoneyTone::Low
		);
		assert_eq!(
			tone_and_fill_exact(&cell(10_000, -7_999, 2_001)).0,
			MoneyTone::Available
		);
	}

	#[test]
	fn overspent_zero_and_income_have_their_own_tones() {
		assert_eq!(
			tone_and_fill_exact(&cell(18_000, -21_475, -3_475)),
			(MoneyTone::Overspent, 0.0)
		);
		assert_eq!(
			tone_and_fill_exact(&cell(165_000, -165_000, 0)),
			(MoneyTone::Neutral, 0.0)
		);
		let income = CategoryMonth {
			is_income: true,
			..cell(0, 400_000, 0)
		};
		assert_eq!(tone_and_fill_exact(&income).0, MoneyTone::Income);
	}

	#[test]
	fn carried_in_money_counts_toward_a_full_bar() {
		// Gifts: 40.00 budgeted, 80.00 carried in, nothing spent: a full bar.
		assert_eq!(
			tone_and_fill_exact(&cell(4_000, 0, 12_000)),
			(MoneyTone::Available, 1.0)
		);
		// A refund bigger than the budget still reads as full, not over 100%.
		assert_eq!(tone_and_fill_exact(&cell(1_000, 500, 1_500)).1, 1.0);
	}

	#[test]
	fn to_budget_reads_overspent_below_zero_and_income_above() {
		assert_eq!(to_budget_tone(-1), MoneyTone::Overspent);
		assert_eq!(to_budget_tone(0), MoneyTone::Neutral);
		assert_eq!(to_budget_tone(1), MoneyTone::Income);
	}

	#[test]
	fn cls_12_18_tones_compare_the_number_as_displayed() {
		let mut data = BudgetData::empty(veritas_domain::BudgetType::Envelope);
		let shown = |minor, data: &BudgetData| as_shown(Money::from_minor(minor), data);
		assert_eq!(shown(-49, &data), -49, "no currency: 2 places, exact");
		data.format.currency_code = Some("JPY".to_owned());
		assert_eq!(shown(-49, &data), 0, "a yen balance of -49 reads ¥0");
		assert_eq!(shown(-50, &data), -100);
		assert_eq!(shown(150_050, &data), 150_100);
		assert_eq!(
			tone_and_fill(&cell(0, -49, -49), shown(-49, &data)),
			(MoneyTone::Neutral, 0.0),
			"not drawn as overspent"
		);
		data.format.currency_code = Some("USD".to_owned());
		data.format.hide_fraction = true;
		assert_eq!(shown(-49, &data), 0, "hidden fractions show whole dollars");
	}

	#[test]
	fn dates_must_be_whole() {
		assert!(civil_date("2026-11-15").is_ok());
		assert!(civil_date("2026-11").is_err());
		assert!(civil_date("tomorrow").is_err());
	}
	fn group(id: &str, name: &str, budgeted: i64, hidden: bool, is_income: bool) -> EnvelopeGroup {
		EnvelopeGroup {
			id: id.to_owned(),
			name: name.to_owned(),
			is_income,
			hidden,
			budgeted,
			spent: 0,
			available: 0,
			envelopes: Vec::new(),
			note: None,
		}
	}

	fn drawn(segments: &[AllocationSegment]) -> i64 {
		segments.iter().map(|segment| segment.weight).sum()
	}

	fn weights(segments: &[AllocationSegment]) -> Vec<(&str, i64)> {
		segments
			.iter()
			.map(|segment| (segment.label.as_str(), segment.weight))
			.collect()
	}

	/// TB-11 example A: a hold, a hidden group and last month's overspending.
	/// The bar closes to the money there was to budget.
	#[test]
	fn the_allocation_closes_to_what_there_was_to_budget() {
		let groups = [
			group("bills", "Bills", 250_000, false, false),
			group("everyday", "Everyday", 150_000, false, false),
			group("fun", "Fun", 30_000, false, false),
			group("old", "Old", 10_000, true, false),
			group("income", "Income", 0, false, true),
		];
		// income 500000 + from last month 100000 - overspent 20000
		let segments = allocation(&groups, 40_000, 100_000, 580_000).unwrap();
		let labels: Vec<&str> = segments.iter().map(|s| s.label.as_str()).collect();
		assert_eq!(
			labels,
			[
				"Bills",
				"Everyday",
				"Fun",
				"Old (hidden)",
				"Held for next month",
				"To Budget"
			]
		);
		assert_eq!(drawn(&segments), 580_000);
		assert!(segments.iter().all(|s| s.weight == s.amount));
		assert_eq!(segments[3].group_id.as_deref(), Some("old"));
		assert_eq!(segments[5].kind, AllocationKind::ToBudget);
	}

	/// TB-11 example B: budgeted more than there is. The weights stop at the
	/// money there was, no hatched stretch, and the amount over ends the legend.
	#[test]
	fn overbudgeted_cuts_the_weights_and_ends_with_the_amount_over() {
		let groups = [
			group("bills", "Bills", 250_000, false, false),
			group("fun", "Fun", 100_000, false, false),
		];
		let segments = allocation(&groups, 0, -50_000, 300_000).unwrap();
		assert!(segments.iter().all(|s| s.kind != AllocationKind::ToBudget));
		assert_eq!(
			weights(&segments),
			[("Bills", 250_000), ("Fun", 50_000), ("Overbudgeted", 0)]
		);
		assert_eq!(
			segments[1].amount, 100_000,
			"the legend keeps the true amount"
		);
		let last = segments.last().expect("a bar");
		assert_eq!((last.kind, last.amount), (AllocationKind::Over, 50_000));
	}

	/// The amount over shows even when nothing is budgeted or held: income
	/// 100000, overspent last month -150000.
	#[test]
	fn the_amount_over_shows_with_nothing_budgeted_or_held() {
		let segments =
			allocation(&[group("bills", "Bills", 0, false, false)], 0, -50_000, 0).unwrap();
		assert_eq!(segments.len(), 1);
		assert_eq!(
			(segments[0].kind, segments[0].amount, segments[0].weight),
			(AllocationKind::Over, 50_000, 0)
		);
	}

	/// TB-11 example C: all assigned, so no hatched stretch, not even an empty one.
	#[test]
	fn at_zero_there_is_no_left_over_stretch() {
		let groups = [group("bills", "Bills", 300_000, false, false)];
		let segments = allocation(&groups, 0, 0, 300_000).unwrap();
		assert_eq!(segments.len(), 1);
		assert_eq!(segments[0].kind, AllocationKind::Group);
	}

	/// TB-11 example D: no income, money carried in and nothing budgeted is one hatched stretch.
	#[test]
	fn carried_in_money_alone_is_one_hatched_stretch() {
		let segments = allocation(
			&[group("income", "Income", 0, false, true)],
			0,
			80_000,
			80_000,
		)
		.unwrap();
		assert_eq!(segments.len(), 1);
		assert_eq!(
			(segments[0].kind, segments[0].amount, segments[0].weight),
			(AllocationKind::ToBudget, 80_000, 80_000)
		);
	}

	/// TB-11 example E: nothing to draw.
	#[test]
	fn an_empty_month_has_no_bar() {
		assert!(
			allocation(&[group("bills", "Bills", 0, false, false)], 0, 0, 0)
				.unwrap()
				.is_empty()
		);
	}

	/// A negative group draws nothing and adds "Reduced by", so the legend
	/// reconciles with a bar that is never wider than the money.
	#[test]
	fn a_negative_group_is_a_reduced_by_line_and_the_bar_stays_within_the_money() {
		let groups = [
			group("bills", "Bills", 20_000, false, false),
			group("refund", "Refund", -5_000, false, false),
		];
		// 16000 to budget: 16000 - 20000 + 5000 leaves 1000
		let segments = allocation(&groups, 0, 1_000, 16_000).unwrap();
		assert_eq!(
			weights(&segments),
			[("Bills", 16_000), ("To Budget", 0), ("Reduced by", 0)]
		);
		let reduced = segments.last().unwrap();
		assert_eq!(
			(reduced.kind, reduced.amount),
			(AllocationKind::Reduced, 5_000)
		);
		assert!(drawn(&segments) <= 16_000);
	}

	/// TB-1.1: $0 means all assigned only when something was budgeted or held.
	#[test]
	fn an_empty_month_is_not_all_assigned() {
		assert!(!all_assigned(0, 0, 0), "nothing budgeted or held");
		assert!(all_assigned(0, 300_000, 0));
		assert!(all_assigned(0, 0, 20_000), "all of it held");
		assert!(!all_assigned(10_000, 300_000, 0), "money left");
		assert!(!all_assigned(-10_000, 300_000, 0), "overbudgeted");
	}

	#[test]
	fn amounts_that_cannot_be_negated_are_an_overflow_not_a_clamp() {
		let groups = [group("refund", "Refund", i64::MIN, false, false)];
		assert!(matches!(
			allocation(&groups, 0, 0, 0),
			Err(CoreError::Overflow)
		));
		assert!(matches!(
			allocation(&[], 0, i64::MIN, 0),
			Err(CoreError::Overflow)
		));
	}
}
