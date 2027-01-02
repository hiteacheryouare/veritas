//! The import loss list of docs/finance/ynab-import-export.md YNAB-10, one
//! function per line. The wording is exact so tests can assert it.

use super::files::PlanRefusal;
use crate::plan::{Loss, LossKind};

pub use crate::csv_import::loss::{categories_left_off, columns_not_imported};

fn pick(n: usize, one: String, many: String) -> String {
	if n == 1 { one } else { many }
}

fn months(m: usize) -> String {
	if m == 1 {
		"1 month".to_owned()
	} else {
		format!("{m} months")
	}
}

/// YL1.
pub fn no_plan_file() -> Loss {
	Loss::new(
		LossKind::YnabNoPlanFile,
		1,
		"No plan file was chosen, so no assigned amounts were imported.",
	)
}

/// The sentence YL2 always carries.
pub fn no_targets() -> Loss {
	Loss::new(
		LossKind::YnabNoTargets,
		1,
		"Targets and category notes aren't in a YNAB export. Set goals now lists envelopes that look like savings goals.",
	)
}

/// YL3. `assigned` is the formatted total.
pub fn payment_categories(n: usize, assigned: &str, m: usize) -> Loss {
	let (one, many) = if m == 0 {
		(
			"1 card payment category wasn't imported.".to_owned(),
			format!("{n} card payment categories weren't imported."),
		)
	} else {
		let months = months(m);
		(
			format!(
				"1 card payment category wasn't imported. {assigned} was assigned to it in {months}."
			),
			format!(
				"{n} card payment categories weren't imported. {assigned} was assigned to them in {months}."
			),
		)
	};
	Loss::new(LossKind::YnabPaymentCategories, n, pick(n, one, many))
}

/// YL4.
pub fn category_cleared(n: usize) -> Loss {
	Loss::new(
		LossKind::YnabCategoryCleared,
		n,
		pick(
			n,
			"1 row carried a card payment category, or a category on a transfer that can't keep it. The category was cleared.".to_owned(),
			format!("{n} rows carried a card payment category, or a category on a transfer that can't keep it. The category was cleared."),
		),
	)
}

/// YL5.
pub fn overspent(n: usize) -> Loss {
	Loss::new(
		LossKind::YnabOverspent,
		n,
		pick(
			n,
			"1 category month was overspent. We take overspending out of next month's To Budget, whether it was spent in cash or on a card.".to_owned(),
			format!("{n} category months were overspent. We take overspending out of next month's To Budget, whether it was spent in cash or on a card."),
		),
	)
}

/// YL6.
pub fn unpaired_transfers(n: usize) -> Loss {
	Loss::new(
		LossKind::YnabUnpairedTransfers,
		n,
		pick(
			n,
			"1 transfer couldn't be paired, so it's imported without a link to its other side. To link them, select both sides and choose Mark as Move Money.".to_owned(),
			format!("{n} transfers couldn't be paired, so they're imported without links to their other sides. To link a pair, select both sides and choose Mark as Move Money."),
		),
	)
}

/// YL7.
pub fn split_parts(n: usize) -> Loss {
	Loss::new(
		LossKind::YnabSplitParts,
		n,
		pick(
			n,
			"1 row looks like part of a split transaction. It's imported as a separate row."
				.to_owned(),
			format!(
				"{n} rows look like parts of split transactions. They're imported as separate rows."
			),
		),
	)
}

/// YL8, flags that were left out.
pub fn flags_unrecognized(n: usize) -> Loss {
	Loss::new(
		LossKind::YnabFlagsUnrecognized,
		n,
		pick(
			n,
			"1 flag wasn't recognized and was left out.".to_owned(),
			format!("{n} flags weren't recognized and were left out."),
		),
	)
}

/// YL8, flags that became tags.
pub fn flags_kept(n: usize) -> Loss {
	Loss::new(
		LossKind::YnabFlagsKept,
		n,
		pick(
			n,
			"1 flag was kept as a tag.".to_owned(),
			format!("{n} flags were kept as tags."),
		),
	)
}

/// YL9.
pub fn spending_transfers(n: usize) -> Loss {
	Loss::new(
		LossKind::YnabSpendingTransfers,
		n,
		pick(
			n,
			"1 transfer between an on-budget and an off-budget account carries a spending category. Money out counts as spending and money in reduces it until you assign category types.".to_owned(),
			format!("{n} transfers between on-budget and off-budget accounts carry a spending category. Money out counts as spending and money in reduces it until you assign category types."),
		),
	)
}

/// YL10, the closed accounts line.
pub fn accounts_open(n: usize) -> Loss {
	Loss::new(
		LossKind::YnabAccountsOpen,
		n,
		pick(
			n,
			"The file doesn't say which accounts YNAB had closed, so the account is open."
				.to_owned(),
			format!(
				"The file doesn't say which accounts YNAB had closed, so all {n} accounts are open."
			),
		),
	)
}

/// YL10, the starting balance line.
pub fn no_starting_row(n: usize) -> Loss {
	Loss::new(
		LossKind::YnabNoStartingRow,
		n,
		pick(
			n,
			"1 account has no starting balance row. Its balance is the sum of its rows.".to_owned(),
			format!(
				"{n} accounts have no starting balance row. Their balance is the sum of their rows."
			),
		),
	)
}

/// YL11.
pub fn hidden_state(n: usize) -> Loss {
	Loss::new(
		LossKind::YnabHiddenState,
		n,
		pick(
			n,
			"1 category is shown as visible because YNAB's hidden state isn't in the file."
				.to_owned(),
			format!(
				"{n} categories are shown as visible because YNAB's hidden state isn't in the file."
			),
		),
	)
}

/// YL12.
pub fn not_in_plan(n: usize) -> Loss {
	Loss::new(
		LossKind::YnabNotInPlan,
		n,
		pick(
			n,
			"1 category wasn't in the plan file and was created from your rows.".to_owned(),
			format!("{n} categories weren't in the plan file and were created from your rows."),
		),
	)
}

/// YL13.
pub fn figures_differ(n: usize) -> Loss {
	Loss::new(
		LossKind::YnabFiguresDiffer,
		n,
		pick(
			n,
			"1 month figure doesn't match YNAB's Activity or Available column.".to_owned(),
			format!("{n} month figures don't match YNAB's Activity or Available column."),
		),
	)
}

/// YL14.
pub fn starting_category(n: usize) -> Loss {
	Loss::new(
		LossKind::YnabStartingCategory,
		n,
		pick(
			n,
			"1 starting row had a category other than Ready to Assign. The category was replaced: Starting Balances in an on-budget account, none in an off-budget account.".to_owned(),
			format!("{n} starting rows had a category other than Ready to Assign. The category was replaced: Starting Balances in an on-budget account, none in an off-budget account."),
		),
	)
}

/// YL23.
pub fn category_without_group(n: usize) -> Loss {
	Loss::new(
		LossKind::YnabCategoryWithoutGroup,
		n,
		pick(
			n,
			"1 row had a category but no category group. It's imported with no category."
				.to_owned(),
			format!(
				"{n} rows had a category but no category group. They're imported with no category."
			),
		),
	)
}

/// YL15.
pub fn cleared_unrecognized(n: usize) -> Loss {
	Loss::new(
		LossKind::YnabClearedUnrecognized,
		n,
		pick(
			n,
			"1 row had a cleared value that wasn't recognized. It's imported as uncleared."
				.to_owned(),
			format!(
				"{n} rows had a cleared value that wasn't recognized. They're imported as uncleared."
			),
		),
	)
}

/// YL16.
pub fn reconciled(n: usize) -> Loss {
	Loss::new(
		LossKind::YnabReconciled,
		n,
		pick(
			n,
			"1 row came over as reconciled.".to_owned(),
			format!("{n} rows came over as reconciled."),
		),
	)
}

/// YL18.
pub fn no_activity(n: usize) -> Loss {
	Loss::new(
		LossKind::YnabNoActivity,
		n,
		pick(
			n,
			"1 category has no assigned money and no rows. You can hide it on the category step."
				.to_owned(),
			format!(
				"{n} categories have no assigned money and no rows. You can hide them on the category step."
			),
		),
	)
}

/// YL19, one line per category.
pub fn rows_reduce_spending(n: usize, category: &str) -> Loss {
	Loss::new(
		LossKind::YnabRowsReduceSpending,
		n,
		pick(
			n,
			format!(
				"1 row enters an account and will reduce spending in {category}. If it's income, choose an income envelope."
			),
			format!(
				"{n} rows enter an account and will reduce spending in {category}. If it's income, choose an income envelope."
			),
		),
	)
}

/// YL20.
pub fn plan_records_unreadable(n: usize) -> Loss {
	Loss::new(
		LossKind::YnabPlanRecordsUnreadable,
		n,
		pick(
			n,
			"1 plan record couldn't be read and was left out.".to_owned(),
			format!("{n} plan records couldn't be read and were left out."),
		),
	)
}

/// YL21, one line per category. `amount` is the signed sum, formatted.
pub fn income_assigned(amount: &str, category: &str, m: usize) -> Loss {
	Loss::new(
		LossKind::YnabIncomeAssigned,
		m,
		format!(
			"{amount} was assigned to {category}, an income category, in {}. Income categories have no budget cells, so it wasn't imported.",
			months(m)
		),
	)
}

/// YL22.
pub fn plan_refused(reason: &PlanRefusal) -> Loss {
	let message = match reason {
		PlanRefusal::MissingColumns(names) => format!(
			"We couldn't use the plan file because it's missing a column it needs ({}), so no assigned amounts were imported.",
			names.join(", ")
		),
		PlanRefusal::NoMonths => {
			"We couldn't read any month in the plan file, so no assigned amounts were imported."
				.to_owned()
		}
	};
	Loss::new(LossKind::YnabPlanRefused, 1, message)
}

#[cfg(test)]
mod tests {
	use super::*;

	#[test]
	fn singular_and_plural_forms_follow_the_spec() {
		assert_eq!(
			payment_categories(1, "$50.00", 1).message,
			"1 card payment category wasn't imported. $50.00 was assigned to it in 1 month."
		);
		assert_eq!(
			payment_categories(2, "$50.00", 3).message,
			"2 card payment categories weren't imported. $50.00 was assigned to them in 3 months."
		);
		assert_eq!(
			payment_categories(1, "$0.00", 0).message,
			"1 card payment category wasn't imported."
		);
		assert_eq!(
			payment_categories(2, "$0.00", 0).message,
			"2 card payment categories weren't imported."
		);
		assert_eq!(
			overspent(1).message,
			"1 category month was overspent. We take overspending out of next month's To Budget, whether it was spent in cash or on a card."
		);
		assert_eq!(
			split_parts(2).message,
			"2 rows look like parts of split transactions. They're imported as separate rows."
		);
		assert_eq!(
			income_assigned("$30.00", "Paycheck", 2).message,
			"$30.00 was assigned to Paycheck, an income category, in 2 months. Income categories have no budget cells, so it wasn't imported."
		);
		assert_eq!(
			plan_refused(&PlanRefusal::MissingColumns(vec!["available".to_owned()])).message,
			"We couldn't use the plan file because it's missing a column it needs (available), so no assigned amounts were imported."
		);
		assert_eq!(
			rows_reduce_spending(1, "Side jobs").message,
			"1 row enters an account and will reduce spending in Side jobs. If it's income, choose an income envelope."
		);
		assert_eq!(
			accounts_open(1).message,
			"The file doesn't say which accounts YNAB had closed, so the account is open."
		);
	}
}
