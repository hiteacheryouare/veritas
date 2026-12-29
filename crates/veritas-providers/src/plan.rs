//! What a provider hands back before anything is written: the staged rows the
//! user reviews, what the format can't carry, and what is still open.

use veritas_domain::{BudgetData, CivilDate, Money};

use crate::ProviderId;

#[derive(Clone, Debug, PartialEq)]
pub struct ImportPlan {
	pub provider: ProviderId,
	pub content: PlanContent,
	pub losses: Vec<Loss>,
	/// Decisions the file leaves to the user.
	pub open: Vec<OpenDecision>,
	/// A sample of rows that couldn't be read, at most [`MAX_REJECTED_SAMPLE`].
	pub rejected: Vec<RejectedRow>,
}

pub const MAX_REJECTED_SAMPLE: usize = 20;

#[derive(Clone, Debug, PartialEq)]
pub enum PlanContent {
	/// A whole-budget import (Veritas JSON): a new budget, with the Actual
	/// origin the file carried, if any.
	Budget {
		data: Box<BudgetData>,
		actual_origin: Option<Vec<u8>>,
	},
	/// A transaction import (OFX, QFX, QIF): rows to add to an existing account.
	Transactions(StagedTransactions),
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct StagedTransactions {
	pub accounts: Vec<StagedAccount>,
	/// Every account's rows, in file order. Each names its account by index.
	pub transactions: Vec<StagedTransaction>,
}

impl StagedTransactions {
	pub fn rows_of(&self, account: usize) -> impl Iterator<Item = (usize, &StagedTransaction)> {
		self.transactions
			.iter()
			.enumerate()
			.filter(move |(_, row)| row.account == account)
	}
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StagedAccountKind {
	Bank,
	CreditCard,
	Investment,
	Other,
}

#[derive(Clone, Debug, PartialEq)]
pub struct StagedAccount {
	/// How the app names this statement: "Checking …1234".
	pub label: String,
	pub kind: StagedAccountKind,
	pub currency: Option<String>,
	pub ledger_balance: Option<LedgerBalance>,
	/// Rows of this statement that couldn't be read (docs/finance/import-export.md L1).
	pub unreadable: usize,
	/// Pending transactions left out (IMP-5.3, L8).
	pub pending: usize,
	/// The name the file gives its own account, when it has one (a QIF `!Account` `N` line).
	pub declared_name: Option<String>,
	/// What an investment statement or a CSV value column says the account is
	/// worth (VAL-10).
	pub value: Option<StagedValue>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct StagedValue {
	/// `None` when the file gives no date: the user types one (VAL-10.1).
	pub date: Option<CivilDate>,
	/// `None` when the file has rows but nothing that states a value.
	pub value: Option<Money>,
	/// The file's transaction list runs from `start` to `end` (VAL-10.5).
	pub start: Option<CivilDate>,
	pub end: Option<CivilDate>,
	/// Entries inside the account that are not imported (VAL-10.5).
	pub inside: usize,
	/// Transfers of securities in or out, which have no cash amount.
	pub securities_transfers: usize,
	/// Positions of type SHORT subtracted from the value (VAL-10.8).
	pub shorts: usize,
	/// For a CSV position value column: how many rows were summed.
	pub summed_rows: Option<usize>,
}

impl StagedAccount {
	pub fn new(label: String, kind: StagedAccountKind) -> Self {
		StagedAccount {
			label,
			kind,
			currency: None,
			ledger_balance: None,
			unreadable: 0,
			pending: 0,
			declared_name: None,
			value: None,
		}
	}
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct LedgerBalance {
	pub amount: Money,
	pub as_of: Option<CivilDate>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CorrectionAction {
	Replace,
	Delete,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Correction {
	pub target_id: String,
	pub action: CorrectionAction,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StagedSplit {
	pub amount: Money,
	pub memo: Option<String>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct StagedTransaction {
	pub account: usize,
	/// The source's own id for the row (an OFX `FITID`).
	pub external_id: Option<String>,
	pub date: CivilDate,
	/// From the account's point of view: negative leaves it (IMP-2.1).
	pub amount: Money,
	/// The payee text, which is also the row's imported payee (IMP-3.7).
	pub payee: Option<String>,
	pub memo: Option<String>,
	pub check_number: Option<String>,
	/// A QIF `L` category name. Categories aren't imported (IMP-3.2).
	pub category_hint: Option<String>,
	/// A QIF `L[Account]` transfer. It imports as an ordinary row (IMP-3.4).
	pub transfer_hint: Option<String>,
	/// Lines that add up to `amount`, from a QIF split (IMP-3.6). Empty otherwise.
	pub splits: Vec<StagedSplit>,
	/// A QIF split whose lines didn't add up, imported as one row (L6).
	pub split_mismatch: bool,
	/// The type says debit or credit and the sign says the other (IMP-2.2, L2).
	pub type_mismatch: bool,
	/// The row's type is something other than debit or credit, and the plan doesn't keep it (L14).
	pub other_type: bool,
	/// The row's type is interest (an OFX `INT`).
	pub interest: bool,
	/// A merchant code or payee address the plan doesn't keep.
	pub extra_fields: bool,
	/// The row names a currency of its own (IMP-8.3, L13).
	pub original_currency: bool,
	pub correction: Option<Correction>,
	/// What only a CSV row carries (docs/finance/csv-import.md).
	pub csv: Option<CsvRowMeta>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct CsvRowMeta {
	/// The record's number in the file, after the skipped lines.
	pub number: usize,
	/// The payee text kept as the row's imported payee (CSV-5.1).
	pub imported_payee: Option<String>,
	/// The source category's text, for the category step (CSV-7).
	pub source_category: Option<String>,
	/// Copilot's parent category (CSV-7.5).
	pub parent_category: Option<String>,
	pub excluded: bool,
	pub recurring: bool,
	pub marked_transfer: bool,
	/// A YNAB register row with the payee `Starting Balance` (CSV-9.7, CL18).
	pub starting_balance: bool,
	/// A YNAB register row whose memo marks it as a split part (CSV-9.7, CL19).
	pub split_part: bool,
	pub owner: bool,
	pub tags_changed: usize,
	pub tags_dropped: usize,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LossKind {
	Unreadable,
	TypeDisagreesWithSign,
	CategoriesNotImported,
	CategoriesLeftOff,
	TransfersAsOrdinary,
	TransactionTypeNotKept,
	SameAccountTransfer,
	SplitMismatch,
	BeforeStartingBalance,
	PendingLeftOut,
	FutureDated,
	SharedIds,
	CorrectionsNotApplied,
	OtherStatements,
	OriginalCurrency,
	RefusedStatements,
	ExtraFields,
	/// VAL-10.5: entries inside an investment account, not imported.
	InsideEntries,
	/// VAL-10.5: securities moved in or out, with no cash amount.
	SecuritiesTransfers,
	/// VAL-10.8: short positions subtracted from the value.
	ShortPositions,
	MemorizedTransactions,
	ActualOnlyData,
	/// Things the budget has that the format has no place for (docs/export-audit.md 6.2).
	LeftOut,
	/// EXA-13: in an Actual file, but only Veritas shows it.
	NotShownInActual,
	/// EXA-13: written into the notes of an Actual file for a person to read there.
	AddedForActual,
	/// EXA-13: in an Actual file, where it reads differently than in Veritas.
	ReadsDifferentlyInActual,
	/// EXA-13: in an Actual or JSON file, and worth knowing before sharing it.
	GoesAlong,
	/// EXA-13: kept by the app on this Mac, never in a file.
	StaysOnThisMac,
	/// The Veritas JSON file, until Veritas can open one.
	CannotComeBack,
	/// XL1 and XL8: what the format can't carry at all.
	ExportCannotCarry,
	/// XL2: a split written as its total.
	SplitsAsTotal,
	/// XL3: a transfer written as an ordinary row.
	TransferLinkLost,
	/// XL4: an opening-balance row written as an ordinary row.
	OpeningRowsOrdinary,
	/// XL5: text that got a leading apostrophe.
	GuardedText,
	/// XL6: text cut to OFX's limits.
	TextShortened,
	/// XL7: characters XML can't hold.
	CharactersReplaced,
	/// XL9: what the plan file covers.
	PlanFileScope,
	/// XL10: a reconciliation row written as an ordinary row.
	ReconciliationRowsOrdinary,
	/// XL11: a valuation row written as an ordinary row.
	ValuationRowsOrdinary,
	/// XL12: what an unlinked transfer row may become in YNAB.
	TransferInYnab,
	DateFormatMismatch,
	ChooseDecimalMark,
	TagsChanged,
	TagsDropped,
	ColumnsNotImported,
	BalanceDisagrees,
	BalanceWrongSide,
	ExcludedMarked,
	RecurringMarked,
	ParentCategory,
	OwnerNotKept,
	MarkedTransfers,
	StartingBalanceRows,
	SplitPartRows,
	PossibleTransferPairs,
	AccountsCreated,
	AccountRowsLeftOut,
	CategoriesCreated,
	RefundsReduceSpending,
	YnabNoPlanFile,
	YnabNoTargets,
	YnabPaymentCategories,
	YnabCategoryCleared,
	YnabOverspent,
	YnabUnpairedTransfers,
	YnabSplitParts,
	YnabFlagsKept,
	YnabFlagsUnrecognized,
	YnabSpendingTransfers,
	YnabAccountsOpen,
	YnabNoStartingRow,
	YnabHiddenState,
	YnabNotInPlan,
	YnabFiguresDiffer,
	YnabStartingCategory,
	YnabCategoryWithoutGroup,
	YnabClearedUnrecognized,
	YnabReconciled,
	YnabNoActivity,
	YnabRowsReduceSpending,
	YnabPlanRecordsUnreadable,
	YnabIncomeAssigned,
	YnabPlanRefused,
}

/// One thing the format or this import can't carry, in counts.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Loss {
	pub kind: LossKind,
	pub count: usize,
	pub message: String,
}

impl Loss {
	pub fn new(kind: LossKind, count: usize, message: impl Into<String>) -> Self {
		Loss {
			kind,
			count,
			message: message.into(),
		}
	}
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DateOrder {
	MonthFirst,
	DayFirst,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum OpenDecision {
	/// The file's dates read both ways. `assumed` is what the plan used.
	DateOrder { assumed: DateOrder },
	/// The file holds more than one account; the user picks which to import.
	ChooseAccount,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RejectedRow {
	pub account: usize,
	pub position: String,
	pub reason: String,
}

pub(crate) fn plural(count: usize, one: &str, many: &str) -> String {
	if count == 1 {
		format!("1 {one}")
	} else {
		format!("{count} {many}")
	}
}
