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
				"It's imported like any other transaction."
			},
		)
	} else {
		(
			format!("{n} rows were marked excluded"),
			if tagged {
				"They're imported with the tag #excluded."
			} else {
				"They're imported like any other transaction."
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
			"1 row is marked as a transfer in the file. It's imported without a link to its other side. After the import, you can link the two with Mark as Move Money."
				.to_owned(),
			format!(
				"{n} rows are marked as transfers in the file. They're imported without links to their other sides. After the import, you can link each pair with Mark as Move Money."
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
			"1 row has the payee Starting Balance. It won't become the account's starting balance, so money in lowers your spending, or counts as income in an income envelope."
				.to_owned(),
			format!(
				"{n} rows have the payee Starting Balance. They won't become starting balances, so money in lowers your spending, or counts as income in an income envelope."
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
			"{} found.",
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
			"We'll add 1 account. Until you reconcile it, its balance is the total of the imported transactions."
				.to_owned(),
			format!(
				"We'll add {n} accounts. Until you reconcile them, their balances are the totals of the imported transactions."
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
		format!("We'll add {}.", plural(n, "envelope", "envelopes")),
	)
}

pub fn refunds_reduce_spending(n: usize, category: &str) -> Loss {
	Loss::new(
		LossKind::RefundsReduceSpending,
		n,
		format!(
			"{} the account and will reduce spending in {category}. If it's income, choose an income envelope.",
			plural(n, "row enters", "rows enter")
		),
	)
}

/// CL17: a mapped category on a row that goes into an off-budget account.
/// `account` names it when every such row goes into the same one.
pub fn categories_left_off(n: usize, account: Option<&str>) -> Loss {
	let (one, many) = match account {
		Some(name) => (
			format!("1 row goes into {name}, which is off budget, so its envelope was left off."),
			format!(
				"{n} rows go into {name}, which is off budget, so their envelopes were left off."
			),
		),
		None => (
			"1 row goes into an off-budget account, so its envelope was left off.".to_owned(),
			format!("{n} rows go into off-budget accounts, so their envelopes were left off."),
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
