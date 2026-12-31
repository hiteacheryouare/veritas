//! The loss list of docs/finance/csv-import.md CSV-12, one function per line.
//! The wording is exact so tests can assert it.

use crate::plan::{Loss, LossKind, plural};

fn one_or(count: usize, one: String, many: String) -> String {
	if count == 1 { one } else { many }
}

pub fn unreadable(n: usize) -> Loss {
	Loss::new(
		LossKind::Unreadable,
		n,
		format!(
			"{} couldn't be read and left out.",
			plural(n, "row", "rows")
		),
	)
}

pub fn date_format_mismatch(n: usize, format: &str) -> Loss {
	Loss::new(
		LossKind::DateFormatMismatch,
		n,
		format!(
			"{} the date format {format}. Change the format if this file uses another.",
			plural(n, "row doesn't match", "rows don't match")
		),
	)
}

pub fn choose_decimal_mark(n: usize) -> Loss {
	Loss::new(
		LossKind::ChooseDecimalMark,
		n,
		"Choose the decimal mark to read these.".to_owned(),
	)
}

pub fn pending(n: usize) -> Loss {
	Loss::new(
		LossKind::PendingLeftOut,
		n,
		format!(
			"{} left out.",
			plural(n, "pending transaction was", "pending transactions were")
		),
	)
}

pub fn tags_changed(n: usize) -> Loss {
	Loss::new(
		LossKind::TagsChanged,
		n,
		one_or(
			n,
			"1 tag was changed to fit a Veritas tag name.".to_owned(),
			format!("{n} tags were changed to fit Veritas tag names."),
		),
	)
}

pub fn tags_dropped(n: usize) -> Loss {
	Loss::new(
		LossKind::TagsDropped,
		n,
		one_or(
			n,
			"1 tag couldn't be used and was left out.".to_owned(),
			format!("{n} tags couldn't be used and were left out."),
		),
	)
}

pub fn columns_not_imported(names: &[String]) -> Loss {
	let n = names.len();
	let joined = names.join(", ");
	Loss::new(
		LossKind::ColumnsNotImported,
		n,
		one_or(
			n,
			format!("1 column wasn't imported: {joined}."),
			format!("{n} columns weren't imported: {joined}."),
		),
	)
}

pub fn balance_disagrees(n: usize) -> Loss {
	Loss::new(
		LossKind::BalanceDisagrees,
		n,
		format!(
			"The balance column doesn't agree with the amounts on {} of rows, so we don't offer it as the statement balance.",
			plural(n, "pair", "pairs")
		),
	)
}

/// `amount` and `account` are already formatted: the balance column's positive
/// balance as money, and the liability's name.
pub fn balance_wrong_side(amount: &str, account: &str) -> Loss {
	Loss::new(
		LossKind::BalanceWrongSide,
		1,
		format!(
			"The balance column shows {amount} as a positive balance on {account}, which owes money, so we don't offer it as the statement balance."
		),
	)
}

/// `going_out` is the total of the excluded rows' negative amounts, already
/// formatted as money, or `None` when none of them goes out.
pub fn excluded(n: usize, going_out: Option<&str>, tagged: bool) -> Loss {
	let clause = going_out.map_or_else(String::new, |amount| format!(", with {amount} going out"));
	let (subject, imported) = if n == 1 {
		(
			"1 row was marked excluded".to_owned(),
			if tagged {
				"It's imported with the tag #excluded."
			} else {
				"It's imported as an ordinary row."
			},
		)
	} else {
		(
			format!("{n} rows were marked excluded"),
			if tagged {
				"They're imported with the tag #excluded."
			} else {
				"They're imported as ordinary rows."
			},
		)
	};
	Loss::new(
		LossKind::ExcludedMarked,
		n,
		format!("{subject}{clause}. {imported}"),
	)
}

pub fn recurring(n: usize) -> Loss {
	Loss::new(
		LossKind::RecurringMarked,
		n,
		format!(
			"{} marked as recurring. The marker wasn't kept.",
			plural(n, "row was", "rows were")
		),
	)
}

pub fn parent_category(n: usize) -> Loss {
	Loss::new(
		LossKind::ParentCategory,
		n,
		format!(
			"{} a parent category that wasn't used as a group.",
			plural(n, "row had", "rows had")
		),
	)
}

pub fn owner(n: usize) -> Loss {
	Loss::new(
		LossKind::OwnerNotKept,
		n,
		format!(
			"{} an owner that wasn't kept.",
			plural(n, "row had", "rows had")
		),
	)
}

pub fn marked_transfers(n: usize) -> Loss {
	Loss::new(
		LossKind::MarkedTransfers,
		n,
		one_or(
			n,
			"1 row is marked as a transfer in the file. It's imported as an ordinary row. After the import you can link obvious pairs with Make transfer."
				.to_owned(),
			format!(
				"{n} rows are marked as transfers in the file. They're imported as ordinary rows. After the import you can link obvious pairs with Make transfer."
			),
		),
	)
}

/// CL18: a YNAB register's `Starting Balance` rows (CSV-9.7).
pub fn starting_balance_rows(n: usize) -> Loss {
	Loss::new(
		LossKind::StartingBalanceRows,
		n,
		one_or(
			n,
			"1 row has the payee Starting Balance. It's imported as an ordinary row, not as a starting balance, so it counts in Spending, or in Income under an income category."
				.to_owned(),
			format!(
				"{n} rows have the payee Starting Balance. They're imported as ordinary rows, not as starting balances, so they count in Spending, or in Income under an income category."
			),
		),
	)
}

/// CL19: a YNAB register's split parts (CSV-9.7), worded as YNAB's YL7.
pub fn split_part_rows(n: usize) -> Loss {
	Loss::new(
		LossKind::SplitPartRows,
		n,
		one_or(
			n,
			"1 row looks like part of a split transaction. It's imported as a separate row."
				.to_owned(),
			format!(
				"{n} rows look like parts of split transactions. They're imported as separate rows."
			),
		),
	)
}

pub fn possible_transfer_pairs(n: usize) -> Loss {
	Loss::new(
		LossKind::PossibleTransferPairs,
		n,
		format!(
			"{} found. Nothing is linked until you choose.",
			plural(n, "possible transfer pair", "possible transfer pairs")
		),
	)
}

pub fn accounts_created(n: usize) -> Loss {
	Loss::new(
		LossKind::AccountsCreated,
		n,
		one_or(
			n,
			"1 account will be created. Its balance is the sum of the imported rows until you reconcile it."
				.to_owned(),
			format!(
				"{n} accounts will be created. Their balances are the sum of the imported rows until you reconcile them."
			),
		),
	)
}

pub fn account_rows_left_out(n: usize) -> Loss {
	Loss::new(
		LossKind::AccountRowsLeftOut,
		n,
		one_or(
			n,
			"1 row belongs to an account you chose not to import and was left out.".to_owned(),
			format!("{n} rows belong to accounts you chose not to import and were left out."),
		),
	)
}

pub fn categories_created(n: usize) -> Loss {
	Loss::new(
		LossKind::CategoriesCreated,
		n,
		format!("{} will be created.", plural(n, "category", "categories")),
	)
}

pub fn refunds_reduce_spending(n: usize, category: &str) -> Loss {
	Loss::new(
		LossKind::RefundsReduceSpending,
		n,
		format!(
			"{} the account and will reduce spending in {category}. Choose an income category if this is income.",
			plural(n, "row enters", "rows enter")
		),
	)
}

/// CL17: a mapped category on a row that goes into an off-budget account.
/// `account` names it when every such row goes into the same one.
pub fn categories_left_off(n: usize, account: Option<&str>) -> Loss {
	let (one, many) = match account {
		Some(name) => (
			format!(
				"1 row goes into {name}, which is off budget and doesn't use categories. Its category was left off."
			),
			format!(
				"{n} rows go into {name}, which is off budget and doesn't use categories. Their categories were left off."
			),
		),
		None => (
			"1 row goes into an off-budget account, which doesn't use categories. Its category was left off."
				.to_owned(),
			format!(
				"{n} rows go into off-budget accounts, which don't use categories. Their categories were left off."
			),
		),
	};
	Loss::new(LossKind::CategoriesLeftOff, n, one_or(n, one, many))
}

/// IMP-9's L3 in CSV's use of it (CSV-5.4, CSV-7.1.6).
pub fn categories_not_imported(n: usize) -> Loss {
	Loss::new(
		LossKind::CategoriesNotImported,
		n,
		format!(
			"{} had a category in the file that wasn't imported.",
			plural(n, "row", "rows")
		),
	)
}
