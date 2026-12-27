//! Closing an envelope or a goal, and covering one from several places
//! (docs/finance/to-budget.md TB-13, TB-14).

use veritas_domain::{BudgetData, CategoryId, CoreError, Money};
use veritas_engine::{Envelope, EnvelopeSheet};
use veritas_session::closing;

use crate::Month;
use crate::budget::{envelope, year_month};
use crate::commands::live_category;
use crate::goals::MonthAmount;

/// An envelope, or To Budget when `category_id` is `None`.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BudgetPlace {
	pub category_id: Option<String>,
}

/// One line of a finished split. The amount is above 0 whichever way the money
/// goes, and each place is used once.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct SplitRow {
	pub place: BudgetPlace,
	pub amount: i64,
}

/// A line as it is being filled in. `place` is `None` until one is chosen, and
/// `amount` is `None` for the line that takes whatever the others leave.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct SplitDraft {
	pub place: Option<BudgetPlace>,
	pub amount: Option<i64>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct SplitRowPreview {
	/// What the line comes to: its own amount, or the rest.
	pub amount: i64,
	/// `None` until the line has a place.
	pub change: Option<PlaceChange>,
}

/// An envelope's available, or To Budget's figure, before and after.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct PlaceChange {
	pub before: i64,
	pub after: i64,
	/// It ends below zero, which is warned about and never refused (TB-13.6).
	pub warns: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct SplitPreview {
	/// The envelope's available: above 0 is shared out, below 0 is covered.
	pub balance: i64,
	/// Still to place. Negative when the lines come to more than the balance.
	pub unassigned: i64,
	/// In the order given.
	pub rows: Vec<SplitRowPreview>,
	/// It adds up and every line has a place.
	pub ready: bool,
}

/// A schedule or rule that files into the envelope. A rule has no name.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FilingItem {
	pub id: String,
	pub name: Option<String>,
}

/// What closing an envelope will do, before the person confirms.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ClosePreview {
	pub split: SplitPreview,
	/// Budget already in later months, and its total (TB-13.8).
	pub later_budget: Vec<MonthAmount>,
	pub later_total: i64,
	/// Where it would go when the person hasn't chosen.
	pub later_default: BudgetPlace,
	/// The first later month the closed envelope would end below zero (TB-13.9).
	pub below_zero: Option<MonthAmount>,
	/// Active schedules and rules that keep filing into it (TB-13.14).
	pub schedules: Vec<FilingItem>,
	pub rules: Vec<FilingItem>,
	/// Nothing now and nothing later, so `ArchiveCategory` needs no sheet
	/// (TB-13.13).
	pub holds_nothing: bool,
}

/// What covering from several places would do (TB-14).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CoverPreview {
	pub split: SplitPreview,
	pub later_shortfall: Option<LaterShortfall>,
}

/// The first later month, up to this one, the cover would newly take a place
/// below zero (TB-14.6). `amount` is where it would end, so it is negative.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LaterShortfall {
	pub place: BudgetPlace,
	pub month: Month,
	pub amount: i64,
}

/// An archived envelope whose available isn't zero this month (TB-13.15).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ArchivedBalance {
	pub category_id: String,
	pub name: String,
	pub available: i64,
}

/// `amount`'s size in `count` parts, the first ones a cent larger when it
/// doesn't divide (TB-13.7).
#[uniffi::export]
pub fn split_evenly(amount: i64, count: u32) -> Vec<i64> {
	veritas_engine::split_evenly(Money::from_minor(amount), count as usize)
		.into_iter()
		.map(Money::minor)
		.collect()
}

pub(crate) fn place(place: &BudgetPlace) -> Envelope {
	envelope(&place.category_id)
}

pub(crate) fn budget_place(place: Envelope) -> BudgetPlace {
	BudgetPlace {
		category_id: match place {
			Envelope::Category(id) => Some(id.to_string()),
			Envelope::ToBudget => None,
		},
	}
}

pub(crate) fn rows(rows: &[SplitRow]) -> Vec<veritas_engine::SplitRow> {
	rows.iter()
		.map(|row| veritas_engine::SplitRow {
			place: place(&row.place),
			amount: Money::from_minor(row.amount),
		})
		.collect()
}

fn drafts(rows: &[SplitDraft]) -> Vec<closing::DraftRow> {
	rows.iter()
		.map(|row| closing::DraftRow {
			place: row.place.as_ref().map(place),
			amount: row.amount.map(Money::from_minor),
		})
		.collect()
}

pub(crate) fn close_preview(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	category_id: &str,
	rows: &[SplitDraft],
	move_later_to: Option<&BudgetPlace>,
) -> Result<ClosePreview, CoreError> {
	let preview = closing::close_preview(
		data,
		sheet,
		&live_category(data, category_id)?,
		&drafts(rows),
		move_later_to.map(place).as_ref(),
	)?;
	let holds_nothing = preview.holds_nothing();
	Ok(ClosePreview {
		split: split_preview(preview.split),
		later_budget: crate::goals::month_amounts(preview.later_budget),
		later_total: preview.later_total.minor(),
		later_default: budget_place(preview.later_default),
		below_zero: preview.below_zero.map(|(month, amount)| MonthAmount {
			month: month.into(),
			amount: amount.minor(),
		}),
		schedules: preview
			.schedules
			.into_iter()
			.map(|(id, name)| FilingItem {
				id: id.to_string(),
				name,
			})
			.collect(),
		rules: preview
			.rules
			.into_iter()
			.map(|id| FilingItem {
				id: id.to_string(),
				name: None,
			})
			.collect(),
		holds_nothing,
	})
}

pub(crate) fn cover_preview(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	category_id: &str,
	month: Month,
	rows: &[SplitDraft],
) -> Result<CoverPreview, CoreError> {
	let preview = closing::cover_preview(
		data,
		sheet,
		&live_category(data, category_id)?,
		year_month(month)?,
		&drafts(rows),
	)?;
	Ok(CoverPreview {
		split: split_preview(preview.split),
		later_shortfall: preview.later_shortfall.map(|found| LaterShortfall {
			place: budget_place(found.place),
			month: found.month.into(),
			amount: found.amount.minor(),
		}),
	})
}

pub(crate) fn archived_balances(data: &BudgetData, sheet: &EnvelopeSheet) -> Vec<ArchivedBalance> {
	closing::archived_holding_money(data, sheet)
		.into_iter()
		.map(|(id, available)| ArchivedBalance {
			name: name(data, &id),
			category_id: id.to_string(),
			available: available.minor(),
		})
		.collect()
}

fn name(data: &BudgetData, id: &CategoryId) -> String {
	data.categories
		.get(id)
		.map_or_else(String::new, |category| category.name.clone())
}

fn split_preview(preview: closing::SplitPreview) -> SplitPreview {
	SplitPreview {
		balance: preview.balance.minor(),
		unassigned: preview.unassigned.minor(),
		ready: preview.ready(),
		rows: preview
			.rows
			.into_iter()
			.map(|row| SplitRowPreview {
				amount: row.amount.minor(),
				change: row.place.map(|place| PlaceChange {
					warns: place.warns(),
					before: place.before.minor(),
					after: place.after.minor(),
				}),
			})
			.collect(),
	}
}
