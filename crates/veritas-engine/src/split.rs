//! Sharing one envelope's balance among several places in one month
//! (docs/finance/to-budget.md TB-13): what is left goes out, and a shortfall
//! is gathered in.

use std::collections::BTreeSet;

use veritas_domain::{BudgetData, BudgetType, CategoryId, CoreError, Money, YearMonth};

use crate::budget_edits::{BudgetEditor, BudgetWrites, Envelope};

/// One line of a split: a place and an amount above 0.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SplitRow {
	pub place: Envelope,
	pub amount: Money,
}

/// `amount` in `count` parts, the first ones a cent larger when it doesn't
/// divide (TB-13.7).
pub fn split_evenly(amount: Money, count: usize) -> Vec<Money> {
	let Ok(parts) = u64::try_from(count) else {
		return Vec::new();
	};
	if parts == 0 {
		return Vec::new();
	}
	let total = amount.minor().unsigned_abs();
	(0..parts)
		.map(|part| {
			let share = total / parts + u64::from(part < total % parts);
			Money::from_minor(i64::try_from(share).unwrap_or(i64::MAX))
		})
		.collect()
}

/// What `rows` add up to.
pub fn assigned(rows: &[SplitRow]) -> Result<Money, CoreError> {
	Money::checked_sum(rows.iter().map(|row| row.amount))
}

/// TB-13's places: To Budget, or a live, visible, non-income envelope other
/// than `category`.
pub fn check_place(
	budget: &BudgetData,
	category: &CategoryId,
	place: &Envelope,
) -> Result<(), CoreError> {
	let Envelope::Category(id) = place else {
		return Ok(());
	};
	let Some(envelope) = budget.categories.get(id).filter(|c| !c.tombstone) else {
		return Err(CoreError::NotFound {
			entity: "category",
			id: id.to_string(),
		});
	};
	let group_hidden = budget
		.category_groups
		.get(&envelope.group)
		.is_none_or(|group| group.hidden);
	if id == category || envelope.is_income || envelope.hidden || group_hidden {
		return Err(CoreError::Invalid(
			"One of the envelopes you chose is hidden or used for income, so it can't be used here. Choose To Budget or another envelope.".to_owned(),
		));
	}
	Ok(())
}

/// TB-13.16: only an expense envelope of an envelope budget has a balance to share.
pub fn check_shareable(budget: &BudgetData, category: &CategoryId) -> Result<(), CoreError> {
	let Some(envelope) = budget.categories.get(category).filter(|c| !c.tombstone) else {
		return Err(CoreError::NotFound {
			entity: "category",
			id: category.to_string(),
		});
	};
	if envelope.is_income || budget.budget_type != BudgetType::Envelope {
		return Err(CoreError::Invalid(
			"Income envelopes, and every envelope in a tracking budget, have no balance to share out, so archive this one instead.".to_owned(),
		));
	}
	Ok(())
}

/// Each place is one TB-13 allows, used once, with an amount above 0.
pub fn check_rows(
	budget: &BudgetData,
	category: &CategoryId,
	rows: &[SplitRow],
) -> Result<(), CoreError> {
	check_places(budget, category, rows)?;
	if rows.iter().any(|row| row.amount <= Money::ZERO) {
		return Err(rows_unusable());
	}
	Ok(())
}

/// `check_rows` for a split still being typed, whose amounts can be 0.
pub fn check_places(
	budget: &BudgetData,
	category: &CategoryId,
	rows: &[SplitRow],
) -> Result<(), CoreError> {
	let mut seen = BTreeSet::new();
	for row in rows {
		check_place(budget, category, &row.place)?;
		let place = match &row.place {
			Envelope::Category(id) => Some(id),
			Envelope::ToBudget => None,
		};
		if !seen.insert(place) || row.amount < Money::ZERO {
			return Err(rows_unusable());
		}
	}
	Ok(())
}

fn rows_unusable() -> CoreError {
	CoreError::Invalid("Every row needs an amount above zero, and each envelope or To Budget can be in only one row.".to_owned())
}

/// TB-13.1: the rows are exactly the balance as it is now.
pub fn check_sum(balance: Money, rows: &[SplitRow]) -> Result<(), CoreError> {
	if assigned(rows)?.minor().unsigned_abs() == balance.minor().unsigned_abs() {
		return Ok(());
	}
	Err(balance_moved())
}

/// TB-13.1: the balance is still the one the rows were chosen for. Their sizes
/// alone can't tell a leftover from a shortfall of the same amount.
pub fn check_seen(seen: Money, balance: Money) -> Result<(), CoreError> {
	if seen == balance {
		return Ok(());
	}
	Err(balance_moved())
}

fn balance_moved() -> CoreError {
	CoreError::Invalid(
		"This envelope's balance changed while the dialog was open, and the amounts no longer matched it. The figures are up to date now, so check them and try again."
			.to_owned(),
	)
}

/// TB-13.2 and TB-13.3: `rows` as moves out of `category` when `balance` is
/// above 0, and into it when it is below. Whether they add up is the caller's
/// check, so a preview can show a split that isn't finished.
pub fn split_writes(
	editor: &BudgetEditor<'_>,
	month: YearMonth,
	category: &CategoryId,
	balance: Money,
	rows: &[SplitRow],
) -> Result<BudgetWrites, CoreError> {
	if balance > Money::ZERO {
		editor.share_out(month, category, rows)
	} else {
		editor.gather_in(month, category, rows)
	}
}
