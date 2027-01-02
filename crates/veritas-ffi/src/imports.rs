//! v45. Import and export of transactions and whole budgets (D86): a preview
//! of a bank file against one account, the apply command, and the two export
//! files. Everything a screen shows comes from here; the shell only draws it.

use std::sync::Arc;

use veritas_domain::{
	AccountId, BudgetData, CivilDate, CoreError, Money, Transaction, TransactionId,
};
use veritas_engine::EnvelopeSheet;
use veritas_providers::{
	CsvExport, DateOrder, DuplicateKind, ExportOptions, ExportProvider, ExportScope, HoldReason,
	ImportOptions, InterestFigure, JsonExport, OfxExport, OpenDecision, PlanFigure, ProviderId,
	ReviewRow, RowAction, RowStatus, StagedTransactions, UtcInstant, YnabCsvExport,
	normalize_payee,
};
use veritas_rules::{AccountProblem, Entry, InterestBook, LinkedRows};
use veritas_session::bill_offers::{self, BillOffer};
use veritas_session::import::{self, Choice, Preview, Source, TransactionImport};
use veritas_session::valuations::StatementReview;

use crate::FfiError;
use crate::bill_tools::{ImportBillOffer, TowardBill, import_offer};
use crate::blocking::{CancelToken as CancelHandle, run};
use crate::budget::civil_date;
use crate::from_actual::ActualExportReview;
use crate::money::LoanSideChoice;
use crate::session::{Core, Session};

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ImportRowAction {
	Skip,
	Add,
	/// Link the file's row to the matching row, and change
	/// nothing else about it except filling what it left empty.
	Attach,
	/// v87. The row is the period's interest, at the bank's amount and date.
	AsInterest,
}

impl From<ImportRowAction> for RowAction {
	fn from(action: ImportRowAction) -> Self {
		match action {
			ImportRowAction::Skip => RowAction::Skip,
			ImportRowAction::Add => RowAction::Add,
			ImportRowAction::Attach => RowAction::Attach,
			ImportRowAction::AsInterest => RowAction::AsInterest,
		}
	}
}

impl From<RowAction> for ImportRowAction {
	fn from(action: RowAction) -> Self {
		match action {
			RowAction::Skip => ImportRowAction::Skip,
			RowAction::Add => ImportRowAction::Add,
			RowAction::Attach => ImportRowAction::Attach,
			RowAction::AsInterest => ImportRowAction::AsInterest,
		}
	}
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ImportDateOrder {
	MonthFirst,
	DayFirst,
}

impl From<ImportDateOrder> for DateOrder {
	fn from(order: ImportDateOrder) -> Self {
		match order {
			ImportDateOrder::MonthFirst => DateOrder::MonthFirst,
			ImportDateOrder::DayFirst => DateOrder::DayFirst,
		}
	}
}

impl From<DateOrder> for ImportDateOrder {
	fn from(order: DateOrder) -> Self {
		match order {
			DateOrder::MonthFirst => ImportDateOrder::MonthFirst,
			DateOrder::DayFirst => ImportDateOrder::DayFirst,
		}
	}
}

/// Which file, which account, and how to read it.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ImportRequest {
	pub file: Vec<u8>,
	pub file_name: String,
	pub account_id: String,
	/// Which statement of the file. A file with one has index 0.
	#[uniffi(default = 0)]
	pub statement: u32,
	/// For a QIF file whose dates read both ways. `None` takes the file's
	/// own best reading and says so in `date_order_assumed`.
	#[uniffi(default = None)]
	pub date_order: Option<ImportDateOrder>,
	/// `YYYY-MM-DD`, the shell's local date.
	pub today: String,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ImportChoice {
	pub row: u32,
	pub action: ImportRowAction,
	/// For `Attach`: the id of the matching row that the review showed.
	/// Apply refuses the choice if the budget now matches a different row.
	#[uniffi(default = None)]
	pub existing: Option<String>,
	/// v86, LN-5.8. For `Add`: the row's `billOffer`, taken.
	#[uniffi(default = None)]
	pub toward: Option<TowardBill>,
}

impl ImportChoice {
	pub(crate) fn core(&self) -> Result<Choice, CoreError> {
		Ok(Choice {
			row: self.row as usize,
			action: self.action.into(),
			existing: self.existing.as_deref().map(TransactionId::new),
			toward: self.toward.as_ref().map(TowardBill::core).transpose()?,
		})
	}
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ImportDuplicateKind {
	/// The bank's id for this row was imported into this account before.
	AlreadyImported,
	/// A row with the same date, amount and payee was imported before.
	SameAsImported,
	/// The file lists this row twice.
	RepeatedInFile,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ImportHoldReason {
	/// A transfer to this same account, which is how QIF writes an opening balance.
	OpeningBalance,
	BeforeStartingBalance,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum ImportRowStatus {
	New,
	Duplicate {
		kind: ImportDuplicateKind,
	},
	/// Looks like a row already here. `others` counts the other rows that fit.
	Matched {
		existing: ImportExistingRow,
		others: u32,
	},
	HeldBack {
		reason: ImportHoldReason,
	},
	/// A correction record. It never edits a row you already have.
	NotApplied,
	/// v87, INT-7. The interest of a period Veritas works out.
	Interest {
		interest: ImportInterest,
	},
	/// v87, INT-7.7. This loan's interest comes from its payments.
	InterestInPayments,
}

/// v87. The entry a file row is the interest of.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ImportInterest {
	/// `YYYY-MM-DD`.
	pub start: String,
	pub end: String,
	pub figure: ImportInterestFigure,
	/// Our figure for the period when it is `Missing`, signed as a row's is.
	pub estimate: Option<i64>,
	/// The row that has it now.
	pub existing: Option<ImportExistingRow>,
	/// Only the amounts are close. The import is refused until there is a
	/// choice for the row.
	pub asks: bool,
	/// v89. As `InterestEntry.unpaid_id`. `start` and `end` are its date.
	#[uniffi(default = None)]
	pub unpaid_id: Option<String>,
}

/// v87. What the period has before the import.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ImportInterestFigure {
	Missing,
	Estimate,
	/// You typed it or kept it.
	Own,
	/// Reconciled or split, so it can only be linked.
	Locked,
	/// A bank's row has it already. This one is added beside it.
	Banks,
}

/// The row already here that a file row looks like.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ImportExistingRow {
	pub transaction_id: String,
	pub date: String,
	pub amount: i64,
	pub payee: Option<String>,
	pub notes: Option<String>,
	pub reconciled: bool,
	/// v90, IMP-6.3. An earlier file brought it in, and you didn't enter it.
	#[uniffi(default = false)]
	pub imported: bool,
	/// v90. What that file called the payee, when it's not the payee now.
	#[uniffi(default = None)]
	pub imported_payee: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ImportPreviewRow {
	/// The row's place in the file's statement. Choices name rows by it.
	pub index: u32,
	pub date: String,
	pub amount: i64,
	pub payee: Option<String>,
	pub notes: Option<String>,
	pub split_lines: u32,
	pub status: ImportRowStatus,
	pub default_action: ImportRowAction,
	pub allowed_actions: Vec<ImportRowAction>,
	/// v86, LN-5.8. The bill's date this row could pay, if any.
	#[uniffi(default = None)]
	pub bill_offer: Option<ImportBillOffer>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ImportStatement {
	pub index: u32,
	pub label: String,
	pub rows: u32,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ImportLedgerBalance {
	pub amount: i64,
	pub as_of: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ImportCurrencyMismatch {
	pub file: String,
	pub budget: String,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ImportPreview {
	/// `ofx` or `qif`.
	pub provider: String,
	pub statements: Vec<ImportStatement>,
	pub statement: u32,
	pub rows: Vec<ImportPreviewRow>,
	/// What the file holds that this import can't carry, one sentence each.
	pub losses: Vec<String>,
	/// Said about the account, not the file. The import still runs.
	pub warnings: Vec<String>,
	/// Set when the file's dates read both ways: what the preview assumed.
	pub date_order_assumed: Option<ImportDateOrder>,
	pub ledger_balance: Option<ImportLedgerBalance>,
	pub currency_mismatch: Option<ImportCurrencyMismatch>,
	/// `YYYY-MM-DD`, when the account has a starting balance.
	pub starting_balance_date: Option<String>,
	/// v63. What an investment statement says the account is worth (VAL-10).
	/// Shown as an editable field; send it back as `ImportValue`.
	#[uniffi(default = None)]
	pub statement_value: Option<ImportStatementValue>,
	/// v65. Set when the file adds nothing: "This file is already imported. …"
	#[uniffi(default = None)]
	pub already_imported: Option<String>,
}

/// v63, VAL-10.1 to VAL-10.5.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ImportStatementValue {
	/// `YYYY-MM-DD`. `None` when the file has no date: the user types one.
	pub date: Option<String>,
	/// `None` when the file has rows but states no value.
	pub value: Option<i64>,
	/// "Value on {date} changes from {old} to {new}."
	pub replaces_line: Option<String>,
	/// The account already has this value from a statement on that date.
	pub unchanged: bool,
	/// "Money in minus money out is {amount} on the statement, and {amount} for the transfers already recorded in this account on those dates."
	pub moved_line: Option<String>,
	/// CSV-4.12: how many position values were summed, for "the sum of {n} rows".
	pub summed_rows: Option<u32>,
	/// v65, VAL-10.1: the file's value is below 0, so `value` is `None` and
	/// the field starts empty. "This statement's value is {amount}, which is below 0, …"
	#[uniffi(default = None)]
	pub below_zero_line: Option<String>,
}

/// v63. The statement value as the user left it in the review.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ImportValue {
	/// `YYYY-MM-DD`.
	pub date: String,
	pub value: i64,
}

pub(crate) fn statement_value_of(review: &StatementReview) -> ImportStatementValue {
	ImportStatementValue {
		date: review.date.map(|on| on.to_string()),
		value: review.value.map(Money::minor),
		replaces_line: review.replaces_line.clone(),
		unchanged: review.unchanged,
		moved_line: review.moved_line.clone(),
		summed_rows: review
			.summed_rows
			.map(|rows| u32::try_from(rows).unwrap_or(u32::MAX)),
		below_zero_line: review.below_zero_line.clone(),
	}
}

pub(crate) fn value_of(
	value: Option<&ImportValue>,
) -> Result<Option<(CivilDate, Money)>, CoreError> {
	value
		.map(|value| Ok((civil_date(&value.date)?, Money::from_minor(value.value))))
		.transpose()
}

fn account_id(text: &str) -> AccountId {
	AccountId::new(text)
}

fn options_of(order: Option<ImportDateOrder>) -> ImportOptions {
	ImportOptions {
		date_order: order.map(DateOrder::from),
	}
}

/// The command that applies a reviewed import, built from what the shell sent.
pub(crate) fn transaction_import(
	request: &ImportRequest,
	choices: &[ImportChoice],
	mark_cleared: bool,
	confirm_currency: bool,
	value: Option<&ImportValue>,
	cancel: &veritas_session::CancelToken,
) -> Result<TransactionImport, CoreError> {
	Ok(TransactionImport {
		bytes: request.file.clone(),
		file_name: request.file_name.clone(),
		account: account_id(&request.account_id),
		statement: request.statement as usize,
		options: options_of(request.date_order),
		choices: choices
			.iter()
			.map(ImportChoice::core)
			.collect::<Result<_, _>>()?,
		mark_cleared,
		confirm_currency,
		today: civil_date(&request.today)?,
		now_ms: crate::commands::now_ms(),
		batch: veritas_actual::new_id(),
		value: value_of(value)?,
		cancel: cancel.clone(),
	})
}

fn existing_row(data: &BudgetData, id: &TransactionId) -> Option<ImportExistingRow> {
	let row: &Transaction = data.transactions.get(id)?;
	let payee = row
		.payee
		.as_ref()
		.map(|id| data.resolve_payee(id).unwrap_or(id))
		.and_then(|id| data.payees.get(id))
		.map(|payee| payee.name.clone());
	let imported = data.imported_from(id).is_some();
	let imported_payee = row
		.imported_payee
		.clone()
		.filter(|_| imported)
		.filter(|name| {
			normalize_payee(name) != normalize_payee(payee.as_deref().unwrap_or_default())
		});
	Some(ImportExistingRow {
		transaction_id: id.to_string(),
		date: row.date.to_string(),
		amount: row.amount.minor(),
		payee,
		notes: row.notes.clone(),
		reconciled: row.reconciled,
		imported,
		imported_payee,
	})
}

fn status_of(data: &BudgetData, status: &RowStatus) -> Option<ImportRowStatus> {
	Some(match status {
		RowStatus::New => ImportRowStatus::New,
		RowStatus::Duplicate(kind) => ImportRowStatus::Duplicate {
			kind: match kind {
				DuplicateKind::ExternalId => ImportDuplicateKind::AlreadyImported,
				DuplicateKind::Fingerprint => ImportDuplicateKind::SameAsImported,
				DuplicateKind::RepeatedInFile => ImportDuplicateKind::RepeatedInFile,
			},
		},
		RowStatus::Matched {
			existing, others, ..
		} => ImportRowStatus::Matched {
			existing: existing_row(data, existing)?,
			others: u32::try_from(*others).unwrap_or(u32::MAX),
		},
		RowStatus::HeldBack(reason) => ImportRowStatus::HeldBack {
			reason: match reason {
				HoldReason::TransferToSameAccount => ImportHoldReason::OpeningBalance,
				HoldReason::BeforeStartingBalance => ImportHoldReason::BeforeStartingBalance,
			},
		},
		RowStatus::CorrectionNotApplied => ImportRowStatus::NotApplied,
		RowStatus::InterestInPayments => ImportRowStatus::InterestInPayments,
		RowStatus::Interest(row) => ImportRowStatus::Interest {
			interest: ImportInterest {
				start: row.start.to_string(),
				end: row.end.to_string(),
				figure: match row.now {
					InterestFigure::Missing => ImportInterestFigure::Missing,
					InterestFigure::Estimate(_) => ImportInterestFigure::Estimate,
					InterestFigure::Own { .. } => ImportInterestFigure::Own,
					InterestFigure::Locked(_) => ImportInterestFigure::Locked,
					InterestFigure::Banks(_) => ImportInterestFigure::Banks,
				},
				estimate: (row.now == InterestFigure::Missing).then(|| row.ours.minor()),
				existing: row.now.row().and_then(|id| existing_row(data, id)),
				asks: row.asks,
				unpaid_id: row.unpaid.as_ref().map(ToString::to_string),
			},
		},
	})
}

const ACTIONS: [RowAction; 4] = [
	RowAction::Skip,
	RowAction::Add,
	RowAction::Attach,
	RowAction::AsInterest,
];

pub(crate) fn preview_row(
	data: &BudgetData,
	staged: &StagedTransactions,
	reviewed: &ReviewRow,
	offers: &[BillOffer],
) -> Result<Option<ImportPreviewRow>, CoreError> {
	let staged_row = staged
		.transactions
		.get(reviewed.index)
		.ok_or_else(|| CoreError::Internal("A reviewed row isn't in the file.".to_owned()))?;
	let Some(status) = status_of(data, &reviewed.status) else {
		return Ok(None);
	};
	let in_file = |id: &TransactionId| {
		let Some(index) = bill_offers::file_row_index(id) else {
			return crate::money::entered_side(data, id);
		};
		let row = staged.transactions.get(index)?;
		Some(LoanSideChoice {
			id: id.to_string(),
			date: row.date.to_string(),
			payee: row.payee.clone(),
			amount: row.amount.minor(),
		})
	};
	let bill_offer = offers
		.iter()
		.find(|offer| offer.row == reviewed.index)
		.map(|offer| import_offer(data, offer, in_file));
	let allowed_actions = ACTIONS
		.into_iter()
		.filter(|action| reviewed.status.allows(*action))
		.map(ImportRowAction::from)
		.collect();
	Ok(Some(ImportPreviewRow {
		index: u32::try_from(reviewed.index).unwrap_or(u32::MAX),
		date: staged_row.date.to_string(),
		amount: staged_row.amount.minor(),
		payee: staged_row.payee.clone(),
		notes: staged_row.memo.clone().or_else(|| {
			staged_row
				.check_number
				.as_ref()
				.map(|n| format!("Check {n}"))
		}),
		split_lines: u32::try_from(staged_row.splits.len()).unwrap_or(u32::MAX),
		status,
		default_action: reviewed.status.default_action().into(),
		allowed_actions,
		bill_offer,
	}))
}

fn preview_of(data: &BudgetData, shown: &Preview) -> Result<ImportPreview, CoreError> {
	let staged = shown.staged()?;
	let mut rows = Vec::with_capacity(shown.review.rows.len());
	for reviewed in &shown.review.rows {
		rows.extend(preview_row(data, staged, reviewed, &shown.offers)?);
	}
	let mut row_counts = vec![0usize; staged.accounts.len()];
	for row in &staged.transactions {
		if let Some(count) = row_counts.get_mut(row.account) {
			*count += 1;
		}
	}
	let statements = staged
		.accounts
		.iter()
		.zip(&row_counts)
		.enumerate()
		.map(|(index, (account, count))| ImportStatement {
			index: u32::try_from(index).unwrap_or(u32::MAX),
			label: account.label.clone(),
			rows: u32::try_from(*count).unwrap_or(u32::MAX),
		})
		.collect();
	Ok(ImportPreview {
		provider: ProviderId::as_str(shown.plan.provider).to_owned(),
		statements,
		statement: u32::try_from(shown.statement).unwrap_or(0),
		rows,
		losses: shown
			.plan
			.losses
			.iter()
			.chain(&shown.review.losses)
			.map(|loss| loss.message.clone())
			.collect(),
		warnings: shown.warnings.clone(),
		date_order_assumed: shown.plan.open.iter().find_map(|decision| match decision {
			OpenDecision::DateOrder { assumed } => Some((*assumed).into()),
			OpenDecision::ChooseAccount => None,
		}),
		ledger_balance: shown
			.review
			.ledger_balance
			.as_ref()
			.map(|balance| ImportLedgerBalance {
				amount: balance.amount.minor(),
				as_of: balance.as_of.map(|date| date.to_string()),
			}),
		currency_mismatch: shown.review.currency_mismatch.as_ref().map(|mismatch| {
			ImportCurrencyMismatch {
				file: mismatch.file.clone(),
				budget: mismatch.budget.clone(),
			}
		}),
		starting_balance_date: shown
			.review
			.starting_balance_date
			.map(|date| date.to_string()),
		statement_value: shown.value.as_ref().map(statement_value_of),
		already_imported: shown.already_imported().map(str::to_owned),
	})
}

/// A file Veritas wrote, for the shell to save where the user chooses.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ExportedFile {
	pub file_name: String,
	pub bytes: Vec<u8>,
	/// What the file leaves out, and for JSON what goes along with it, one
	/// line each, to show before saving.
	pub losses: Vec<String>,
}

/// Every interest entry that waits for the person. Nothing is read for a
/// budget that tracks no interest.
pub(crate) fn waiting_interest(
	data: &BudgetData,
	today: CivilDate,
) -> Result<Vec<Entry>, CoreError> {
	if !data
		.account_interest
		.values()
		.any(|settings| settings.active)
	{
		return Ok(Vec::new());
	}
	InterestBook::new(&LinkedRows::new(data), today)?.all_waiting()
}

/// Files the budget's schedules, for the lines about what's left out.
pub(crate) fn options_on(data: &BudgetData, today: CivilDate) -> Result<ExportOptions, CoreError> {
	Ok(ExportOptions {
		filings: veritas_session::filing::filings_in_use(data, today)?,
		waiting_interest: waiting_interest(data, today)?.len(),
		..ExportOptions::default()
	})
}

pub(crate) fn outside_the_budget(
	data: &BudgetData,
	has_statement_pages: bool,
	today: CivilDate,
) -> veritas_providers::OutsideTheBudget {
	let linked = LinkedRows::new(data);
	let by_actual: Vec<_> = data
		.schedules
		.keys()
		.filter_map(|id| veritas_rules::posted_only_by_actual(data, &linked, id))
		.collect();
	let differs = veritas_rules::read_differently(data, &linked, today);
	veritas_providers::OutsideTheBudget {
		loan_bills: differs.loan_bills,
		part_paid_dates: differs.part_paid,
		own_amount_dates: differs.own_amounts,
		actual_posts_to_closed: by_actual.contains(&AccountProblem::OtherClosed),
		actual_posts_to_deleted: by_actual.contains(&AccountProblem::OtherDeleted),
		has_statement_pages,
		can_revert: veritas_session::migration::can_revert(data),
	}
}

pub(crate) fn exported(
	provider: &dyn ExportProvider,
	data: &BudgetData,
	options: &ExportOptions,
	cancel: &veritas_session::CancelToken,
) -> Result<ExportedFile, CoreError> {
	let artifact = provider.export_until(data, &ExportScope::default(), options, cancel)?;
	Ok(ExportedFile {
		file_name: artifact.file_name,
		bytes: artifact.bytes,
		losses: artifact
			.losses
			.into_iter()
			.map(|loss| loss.message)
			.collect(),
	})
}

/// Every non-income category's figures for every month of the sheet, as the
/// Budget screen shows them. Nothing is computed here.
fn plan_figures(data: &BudgetData, sheet: &EnvelopeSheet) -> Vec<PlanFigure> {
	let mut figures = Vec::new();
	for &month in sheet.months() {
		for category in data.categories.values().filter(|c| !c.tombstone) {
			if let Some(cell) = sheet.category(month, &category.id)
				&& !cell.is_income
			{
				figures.push(PlanFigure {
					month,
					category: category.id.clone(),
					assigned: cell.budgeted,
					activity: cell.spent,
					available: cell.balance,
				});
			}
		}
	}
	figures
}

impl<B: veritas_session::Backend> Core<B> {
	pub(crate) fn import_preview(
		&self,
		request: &ImportRequest,
		cancel: &veritas_session::CancelToken,
	) -> Result<ImportPreview, FfiError> {
		if cancel.is_cancelled() {
			return Err(FfiError::Cancelled);
		}
		self.call(|session| {
			let data = session.data()?;
			let shown = import::preview(
				data,
				Source {
					bytes: &request.file,
					file_name: &request.file_name,
				},
				&account_id(&request.account_id),
				request.statement as usize,
				&options_of(request.date_order),
				civil_date(&request.today)?,
			)?;
			preview_of(data, &shown)
		})
	}

	fn export_with(
		&self,
		provider: &dyn ExportProvider,
		options: impl FnOnce(&BudgetData) -> Result<ExportOptions, CoreError>,
		cancel: &veritas_session::CancelToken,
	) -> Result<ExportedFile, FfiError> {
		if cancel.is_cancelled() {
			return Err(FfiError::Cancelled);
		}
		self.call(|session| {
			let data = session.data()?;
			exported(provider, data, &options(data)?, cancel)
		})
	}

	/// YEX-D2, option A: the plan file's figures are the Budget screen's own,
	/// read from the same envelope sheet `budget_month` reads.
	pub(crate) fn export_ynab_csv(
		&self,
		today: &str,
		cancel: &veritas_session::CancelToken,
	) -> Result<ExportedFile, FfiError> {
		if cancel.is_cancelled() {
			return Err(FfiError::Cancelled);
		}
		self.call(|session| {
			let today = civil_date(today)?;
			session.with_sheet(today, |data, sheet| {
				let provider = YnabCsvExport {
					plan: Some(plan_figures(data, sheet)),
				};
				exported(&provider, data, &options_on(data, today)?, cancel)
			})
		})
	}

	pub(crate) fn export_ofx(
		&self,
		now: i64,
		today: &str,
		cancel: &veritas_session::CancelToken,
	) -> Result<ExportedFile, FfiError> {
		let today = civil_date(today)?;
		let provider = OfxExport {
			now: UtcInstant::from_unix_seconds(now),
			today,
		};
		self.export_with(&provider, |data| options_on(data, today), cancel)
	}

	pub(crate) fn actual_export_review(
		&self,
		has_statement_pages: bool,
	) -> Result<ActualExportReview, FfiError> {
		self.call(|session| {
			let data = session.data()?;
			let outside = outside_the_budget(data, has_statement_pages, session.today());
			let mut note_lines = veritas_providers::note_lines(data, session.today());
			if !note_lines.is_empty() {
				let declined = session.declined_note_lines()?;
				note_lines.retain(|note, _| !declined.contains(note));
			}
			let review = |lines: &veritas_providers::NoteLines| {
				veritas_providers::actual_export_review(data, outside, lines)
					.into_iter()
					.map(|line| line.message)
					.collect()
			};
			Ok(ActualExportReview {
				with_note_lines: review(&note_lines),
				without_note_lines: review(&veritas_providers::NoteLines::new()),
				has_note_lines: !note_lines.is_empty(),
			})
		})
	}

	pub(crate) fn export_json(
		&self,
		cancel: &veritas_session::CancelToken,
	) -> Result<ExportedFile, FfiError> {
		if cancel.is_cancelled() {
			return Err(FfiError::Cancelled);
		}
		self.call(|session| {
			let data = session.data()?;
			let options = ExportOptions {
				actual_origin: session.actual_origin()?,
				can_revert: veritas_session::migration::can_revert(data),
				..ExportOptions::default()
			};
			exported(&JsonExport, data, &options, cancel)
		})
	}

	pub(crate) fn export_csv(
		&self,
		today: &str,
		cancel: &veritas_session::CancelToken,
	) -> Result<ExportedFile, FfiError> {
		let today = civil_date(today)?;
		self.export_with(&CsvExport, |data| options_on(data, today), cancel)
	}
}

#[uniffi::export]
impl Session {
	/// What importing one statement of a bank file (OFX, QFX or QIF) into
	/// `account_id` would do, with nothing written. Rows the user entered
	/// that match a row of the file come with the row, so the user can
	/// attach the two. `Command::ImportTransactions` applies it.
	pub async fn import_preview(
		&self,
		request: ImportRequest,
		cancel: Arc<CancelHandle>,
	) -> Result<ImportPreview, FfiError> {
		let core = self.core.clone();
		run(&cancel, move |cancel| core.import_preview(&request, cancel)).await
	}

	/// v82, EXA-13. What to show before the save panel of an Actual export: what's
	/// in the file but Actual doesn't show or reads another way, what goes along to
	/// whoever gets the file, and what stays on this Mac. Empty when there's nothing to say.
	/// `has_statement_pages` is whether the app keeps statement pages for this
	/// budget, which the core can't see.
	/// v83: said with the `Veritas:` note lines and without them, for the switch.
	pub fn actual_export_review(
		&self,
		has_statement_pages: bool,
	) -> Result<ActualExportReview, FfiError> {
		self.core.actual_export_review(has_statement_pages)
	}

	/// The whole budget as a Veritas JSON file (`veritas.export/1`,
	/// docs/schemas/export-1.md).
	pub async fn export_json(&self, cancel: Arc<CancelHandle>) -> Result<ExportedFile, FfiError> {
		let core = self.core.clone();
		run(&cancel, move |cancel| core.export_json(cancel)).await
	}

	/// The budget as a zip of CSV files and a README that defines the columns.
	/// v82: `today` is the app's local date (`YYYY-MM-DD`). It only decides
	/// where a schedule is filed, for the line about what's left out.
	pub async fn export_csv(
		&self,
		today: String,
		cancel: Arc<CancelHandle>,
	) -> Result<ExportedFile, FfiError> {
		let core = self.core.clone();
		run(&cancel, move |cancel| core.export_csv(&today, cancel)).await
	}

	/// v50, YEX. A zip of one file per account in the columns YNAB's file
	/// import reads, `Veritas Plan.csv` with the Budget screen's figures, and a
	/// README. `today` is the app's local date (`YYYY-MM-DD`), as `budget_month` takes it.
	pub async fn export_ynab_csv(
		&self,
		today: String,
		cancel: Arc<CancelHandle>,
	) -> Result<ExportedFile, FfiError> {
		let core = self.core.clone();
		run(&cancel, move |cancel| core.export_ynab_csv(&today, cancel)).await
	}

	/// v50, OEX. OFX 2.2 XML: one `.ofx` for a budget with one account, else a
	/// zip of them. `now` is the current instant in Unix seconds, UTC; it
	/// writes `DTSERVER`, and `today`, the local date, bounds a statement with
	/// no end date.
	pub async fn export_ofx(
		&self,
		now: i64,
		today: String,
		cancel: Arc<CancelHandle>,
	) -> Result<ExportedFile, FfiError> {
		let core = self.core.clone();
		run(&cancel, move |cancel| core.export_ofx(now, &today, cancel)).await
	}
}

#[cfg(test)]
mod tests {
	use veritas_domain::SplitRole;

	use super::*;
	use crate::Month;
	use crate::commands::Command;
	use crate::records::EntityKind;
	use crate::test_support::imported;

	const TODAY: &str = "2026-02-01";

	fn fixture(relative: &str) -> Vec<u8> {
		std::fs::read(
			std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
				.join("../../fixtures/synthetic/providers")
				.join(relative),
		)
		.unwrap()
	}

	fn token() -> veritas_session::CancelToken {
		veritas_session::CancelToken::default()
	}

	fn request(core: &Core<crate::session::NativeStore>, relative: &str) -> ImportRequest {
		let account = core
			.call(|session| {
				Ok(session
					.data()?
					.accounts
					.values()
					.find(|a| !a.tombstone && !a.closed && !a.off_budget)
					.map(|a| a.id.to_string())
					.unwrap_or_default())
			})
			.unwrap();
		ImportRequest {
			file: fixture(relative),
			file_name: relative.to_owned(),
			account_id: account,
			statement: 0,
			date_order: None,
			today: TODAY.to_owned(),
		}
	}

	fn apply(
		core: &Core<crate::session::NativeStore>,
		request: &ImportRequest,
		choices: Vec<ImportChoice>,
	) -> Result<crate::Change, FfiError> {
		core.perform(Command::ImportTransactions {
			request: request.clone(),
			choices,
			mark_cleared: true,
			confirm_currency: true,
			value: None,
		})
	}

	fn live_rows(core: &Core<crate::session::NativeStore>, account: &str) -> usize {
		core.call(|session| {
			Ok(session
				.data()?
				.transactions
				.values()
				.filter(|t| !t.tombstone && t.account.as_str() == account)
				.count())
		})
		.unwrap()
	}

	#[test]
	fn an_ofx_file_previews_imports_once_and_undoes_as_one_step() {
		let (_scratch, core) = imported("small");
		let request = request(&core, "ofx/checking-sgml-1252.ofx");
		let before = live_rows(&core, &request.account_id);
		let shown = core.import_preview(&request, &token()).unwrap();
		assert_eq!(shown.provider, "ofx");
		let new: Vec<_> = shown
			.rows
			.iter()
			.filter(|r| r.status == ImportRowStatus::New)
			.collect();
		assert!(!new.is_empty());
		assert!(new.iter().all(|r| r.default_action == ImportRowAction::Add));
		assert!(shown.losses.iter().any(|l| l.contains("pending")));
		assert_eq!(shown.ledger_balance.as_ref().unwrap().amount, 123_456);

		let change = apply(&core, &request, Vec::new()).unwrap();
		assert!(
			change
				.entities
				.iter()
				.any(|e| e.kind == EntityKind::ImportSource)
		);
		assert_eq!(live_rows(&core, &request.account_id), before + new.len());
		assert_eq!(
			core.state().unwrap().undo_name.as_deref(),
			Some("Import Transactions")
		);

		let again = core.import_preview(&request, &token()).unwrap();
		assert!(
			again
				.rows
				.iter()
				.all(|r| matches!(r.status, ImportRowStatus::Duplicate { .. })),
			"{:?}",
			again.rows.iter().map(|r| &r.status).collect::<Vec<_>>()
		);
		assert!(
			apply(&core, &request, Vec::new()).is_err(),
			"nothing is left to import"
		);

		core.undo().unwrap();
		assert_eq!(live_rows(&core, &request.account_id), before);
		let after_undo = core.import_preview(&request, &token()).unwrap();
		assert_eq!(
			after_undo
				.rows
				.iter()
				.filter(|r| r.status == ImportRowStatus::New)
				.count(),
			new.len(),
			"undo forgets what was imported, so the file is new again"
		);
	}

	#[test]
	fn imported_rows_are_uncategorized_uncleared_by_choice_and_keep_the_bank_text() {
		let (_scratch, core) = imported("small");
		let request = request(&core, "ofx/checking-sgml-1252.ofx");
		apply(&core, &request, Vec::new()).unwrap();
		core.call(|session| {
			let data = session.data()?;
			let sourced: Vec<&Transaction> = data
				.import_sources
				.keys()
				.filter_map(|id| data.transactions.get(id))
				.collect();
			assert!(!sourced.is_empty());
			for row in sourced {
				assert!(row.category.is_none() || row.split == SplitRole::None);
				assert!(row.cleared && !row.reconciled && !row.starting_balance);
				assert!(row.transfer.is_none());
				assert_eq!(
					row.imported_payee.is_some(),
					row.payee.is_some(),
					"the bank's payee text is kept beside the payee"
				);
			}
			let cafe = data
				.transactions
				.values()
				.find(|t| t.imported_payee.as_deref() == Some("Caf\u{e9} du Monde"))
				.expect("the Windows-1252 payee decodes");
			assert_eq!(cafe.amount.minor(), -4_599);
			assert_eq!(cafe.notes.as_deref(), Some("Latte & croissant"));
			Ok(())
		})
		.unwrap();
	}

	#[test]
	fn a_stale_review_or_an_impossible_choice_is_refused_and_writes_nothing() {
		let (_scratch, core) = imported("small");
		let request = request(&core, "ofx/checking-sgml-1252.ofx");
		let before = live_rows(&core, &request.account_id);
		let attach = |row| ImportChoice {
			row,
			action: ImportRowAction::Attach,
			existing: None,
			toward: None,
		};
		assert!(
			apply(&core, &request, vec![attach(0)]).is_err(),
			"nothing matches row 0"
		);
		assert!(apply(&core, &request, vec![attach(9_999)]).is_err());
		assert_eq!(live_rows(&core, &request.account_id), before);
		assert!(!core.state().unwrap().can_undo);
	}

	#[test]
	fn a_row_you_typed_is_offered_and_attaching_it_adds_nothing() {
		let (_scratch, core) = imported("small");
		let request = request(&core, "ofx/checking-sgml-1252.ofx");
		core.perform(Command::AddTransaction {
			transaction: crate::TransactionDraft {
				id: Some("typed".to_owned()),
				account_id: request.account_id.clone(),
				date: "2026-01-06".to_owned(),
				amount: -4_599,
				payee_id: None,
				payee_name: None,
				category_id: None,
				notes: Some("my note".to_owned()),
				cleared: false,
				splits: Vec::new(),
			},
		})
		.unwrap();
		let before = live_rows(&core, &request.account_id);
		let shown = core.import_preview(&request, &token()).unwrap();
		let matched = shown
			.rows
			.iter()
			.find(|r| matches!(&r.status, ImportRowStatus::Matched { existing, .. } if existing.transaction_id == "typed"))
			.expect("the typed row is offered");
		assert_eq!(matched.default_action, ImportRowAction::Skip);
		assert_eq!(
			matched.allowed_actions,
			vec![
				ImportRowAction::Skip,
				ImportRowAction::Add,
				ImportRowAction::Attach
			]
		);
		let index = matched.index;
		let attach = |existing: &str| ImportChoice {
			row: index,
			action: ImportRowAction::Attach,
			existing: Some(existing.to_owned()),
			toward: None,
		};
		assert!(
			apply(&core, &request, vec![attach("someone-else")]).is_err(),
			"the row the user saw is pinned, so a different match is refused"
		);
		assert_eq!(live_rows(&core, &request.account_id), before);
		apply(&core, &request, vec![attach("typed")]).unwrap();
		core.call(|session| {
			let data = session.data()?;
			let typed = &data.transactions[&TransactionId::new("typed")];
			assert_eq!(
				typed.date.to_string(),
				"2026-01-06",
				"the date you typed stays"
			);
			assert_eq!(typed.notes.as_deref(), Some("my note"));
			assert!(typed.cleared, "marked cleared by the import");
			assert_eq!(typed.imported_payee.as_deref(), Some("Caf\u{e9} du Monde"));
			assert!(
				data.import_sources
					.contains_key(&TransactionId::new("typed"))
			);
			Ok(())
		})
		.unwrap();
		let others = shown
			.rows
			.iter()
			.filter(|r| r.status == ImportRowStatus::New)
			.count();
		assert_eq!(live_rows(&core, &request.account_id), before + others);
	}

	#[test]
	fn a_row_an_earlier_file_brought_says_so_and_what_that_file_called_it() {
		let (_scratch, core) = imported("small");
		let qif = |payee: &str| {
			let mut request = request(&core, "ofx/checking-sgml-1252.ofx");
			request.file = format!("!Type:Bank\nD01/20/2026\nT-42.50\nP{payee}\n^\n").into_bytes();
			request.file_name = "jan.qif".to_owned();
			request
		};
		apply(&core, &qif("CARD PURCHASE FERNWOOD"), Vec::new()).unwrap();
		let existing = |request: &ImportRequest| {
			let shown = core.import_preview(request, &token()).unwrap();
			let ImportRowStatus::Matched { existing, .. } = shown.rows[0].status.clone() else {
				panic!("the earlier row is offered: {:?}", shown.rows[0]);
			};
			assert_eq!(shown.rows[0].default_action, ImportRowAction::Skip);
			existing
		};
		let first = existing(&qif("Fernwood Market"));
		assert!(first.imported);
		assert_eq!(first.imported_payee, None, "it still has that name");
		core.perform(Command::EditTransaction {
			transaction_id: first.transaction_id.clone(),
			transaction: crate::TransactionDraft {
				id: None,
				account_id: request(&core, "ofx/checking-sgml-1252.ofx").account_id,
				date: first.date.clone(),
				amount: first.amount,
				payee_id: None,
				payee_name: Some("Fernwood".to_owned()),
				category_id: None,
				notes: None,
				cleared: true,
				splits: Vec::new(),
			},
		})
		.unwrap();
		assert_eq!(
			existing(&qif("Fernwood Market")).imported_payee.as_deref(),
			Some("CARD PURCHASE FERNWOOD")
		);
	}

	#[test]
	fn a_file_that_is_not_a_bank_file_is_refused_in_plain_words() {
		let (_scratch, core) = imported("small");
		let mut request = request(&core, "ofx/checking-sgml-1252.ofx");
		request.file = b"just some notes".to_vec();
		request.file_name = "notes.txt".to_owned();
		let error = core.import_preview(&request, &token()).unwrap_err();
		assert!(matches!(error, FfiError::Invalid { .. }), "{error:?}");
		request.file = fixture("ofx/other-encoding.ofx");
		let error = core.import_preview(&request, &token()).unwrap_err();
		assert!(format!("{error:?}").contains("932"), "{error:?}");
	}

	#[test]
	fn make_transfer_links_two_rows_in_one_undoable_step() {
		let (_scratch, core) = imported("small");
		let accounts: Vec<String> = core
			.call(|session| {
				Ok(session
					.data()?
					.accounts
					.values()
					.filter(|a| !a.tombstone && !a.closed)
					.map(|a| a.id.to_string())
					.take(2)
					.collect())
			})
			.unwrap();
		assert_eq!(accounts.len(), 2, "the fixture has two open accounts");
		for (id, account, amount) in [("ta", &accounts[0], 12_345), ("tb", &accounts[1], -12_345)] {
			core.perform(Command::AddTransaction {
				transaction: crate::TransactionDraft {
					id: Some(id.to_owned()),
					account_id: account.clone(),
					date: "2026-01-06".to_owned(),
					amount,
					payee_id: None,
					payee_name: None,
					category_id: None,
					notes: None,
					cleared: false,
					splits: Vec::new(),
				},
			})
			.unwrap();
		}
		let rows = |core: &Core<crate::session::NativeStore>| {
			core.call(|session| {
				let data = session.data()?;
				Ok((
					data.transactions[&TransactionId::new("ta")].clone(),
					data.transactions[&TransactionId::new("tb")].clone(),
				))
			})
			.unwrap()
		};
		let before = rows(&core);
		let both = vec!["ta".to_owned(), "tb".to_owned()];
		assert!(core.can_make_transfer(&both).unwrap());
		assert!(!core.can_make_transfer(&both[..1]).unwrap());

		assert!(
			core.perform(Command::MakeTransfer {
				transaction_ids: both[..1].to_vec(),
				envelope: None,
			})
			.is_err()
		);
		assert_eq!(rows(&core), before, "a refused link writes nothing");

		core.perform(Command::MakeTransfer {
			transaction_ids: both.clone(),
			envelope: None,
		})
		.unwrap();
		let (a, b) = rows(&core);
		assert_eq!(a.transfer, Some(TransactionId::new("tb")));
		assert_eq!(b.transfer, Some(TransactionId::new("ta")));
		assert!(a.payee.is_some() && b.payee.is_some());
		assert_eq!((a.amount, b.amount), (before.0.amount, before.1.amount));
		assert!(!core.can_make_transfer(&both).unwrap(), "already linked");
		assert_eq!(
			core.state().unwrap().undo_name.as_deref(),
			Some("Make Transfer")
		);

		core.undo().unwrap();
		assert_eq!(rows(&core), before, "one undo restores both rows exactly");
	}

	/// RFC 4180 records: quoted cells, doubled quotes and line breaks inside quotes.
	fn csv_records(text: &str) -> Vec<Vec<String>> {
		let (mut records, mut record, mut cell) = (Vec::new(), Vec::new(), String::new());
		let (mut quoted, mut chars) = (false, text.chars().peekable());
		while let Some(c) = chars.next() {
			match (quoted, c) {
				(true, '"') if chars.peek() == Some(&'"') => {
					cell.push('"');
					chars.next();
				}
				(true, '"') => quoted = false,
				(false, '"') => quoted = true,
				(false, ',') => record.push(std::mem::take(&mut cell)),
				(false, '\n') => {
					record.push(std::mem::take(&mut cell));
					records.push(std::mem::take(&mut record));
				}
				_ => cell.push(c),
			}
		}
		assert!(!quoted, "a quote was left open");
		records
	}

	#[test]
	fn the_ynab_plan_file_carries_the_budget_screens_own_figures() {
		let (_scratch, core) = imported("all-features");
		let file = core.export_ynab_csv(TODAY, &token()).unwrap();
		assert_eq!(file.file_name, "veritas-ynab.zip");
		assert!(
			file.losses
				.iter()
				.any(|l| l.contains("YNAB can't import a plan file"))
		);
		let plan = core
			.call(|session| {
				let today = civil_date(TODAY)?;
				session.with_sheet(today, |data, sheet| {
					let provider = YnabCsvExport {
						plan: Some(plan_figures(data, sheet)),
					};
					Ok(String::from_utf8(provider.plan_csv(data)?.unwrap()).unwrap())
				})
			})
			.unwrap();
		let records: Vec<Vec<String>> = csv_records(&plan).into_iter().skip(1).collect();
		assert!(!records.is_empty(), "the fixture budgets something");
		let labels = [
			"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
		];
		let minor = |text: &str| -> i64 { text.replace('.', "").parse().unwrap() };
		let mut month = core
			.budget_month(
				Month {
					year: 2026,
					month: 1,
				},
				TODAY,
			)
			.unwrap()
			.first_month;
		let (mut checked, mut months, mut carried, mut overspent) = (0, 0, 0, 0);
		loop {
			months += 1;
			let screen = core.budget_month(month, TODAY).unwrap();
			let label = format!(
				"{} {:04}",
				labels[screen.month.month as usize - 1],
				screen.month.year
			);
			for group in screen.groups.iter().filter(|g| !g.is_income) {
				for envelope in &group.envelopes {
					let figures = [envelope.budgeted, envelope.spent, envelope.available];
					let record = records
						.iter()
						.find(|r| r[0] == label && r[2] == group.name && r[3] == envelope.name);
					if figures.iter().all(|f| *f == 0) {
						assert!(record.is_none(), "{label} {}", envelope.name);
					} else {
						let Some(record) = record else {
							panic!(
								"{label} {} has {figures:?} and no plan record",
								envelope.name
							);
						};
						assert_eq!(
							[minor(&record[4]), minor(&record[5]), minor(&record[6])],
							figures,
							"{label} {}",
							envelope.name
						);
						checked += 1;
						carried +=
							i32::from(envelope.available != envelope.budgeted + envelope.spent);
						overspent += i32::from(envelope.available < 0);
					}
				}
			}
			if (screen.month.year, screen.month.month)
				>= (screen.last_month.year, screen.last_month.month)
			{
				break;
			}
			month = if screen.month.month == 12 {
				Month {
					year: screen.month.year + 1,
					month: 1,
				}
			} else {
				Month {
					year: screen.month.year,
					month: screen.month.month + 1,
				}
			};
		}
		assert!(checked > 0, "at least one envelope was compared");
		assert!(months > 1, "more than one month was compared");
		assert!(
			carried > 0,
			"an envelope that carries money over was compared"
		);
		assert!(overspent > 0, "an overspent envelope was compared");
	}

	#[test]
	fn a_malformed_today_is_refused_for_the_ynab_export() {
		let (_scratch, core) = imported("small");
		assert!(matches!(
			core.export_ynab_csv("tomorrow", &token()),
			Err(FfiError::Invalid { message }) if message == "tomorrow isn't a date."
		));
	}

	#[test]
	fn ofx_export_is_stamped_with_the_instant_it_is_given() {
		use crate::{NewAccount, NewAccountKind, NewBudgetOptions, NumberFormat, NumberStyle};
		let scratch = crate::test_support::Scratch::new("ofx-export");
		let options = NewBudgetOptions {
			retirement_401k: false,
			hsa: false,
			accounts: vec![NewAccount {
				name: "Checking".to_owned(),
				kind: NewAccountKind::Checking,
				starting_balance: 250_000,
				loan: None,
				savings_rate: None,
			}],
		};
		let format = NumberFormat {
			currency: Some("USD".to_owned()),
			style: NumberStyle::CommaDot,
			hide_decimals: false,
			symbol_first: None,
			symbol_space: None,
		};
		let core = Core::<crate::session::NativeStore>::create_budget(
			"Household",
			&scratch.budget(),
			&format,
			&options,
			TODAY,
			&token(),
		)
		.unwrap();
		let file = core.export_ofx(1_769_947_200, TODAY, &token()).unwrap();
		assert_eq!(file.file_name, "Checking.ofx");
		let text = String::from_utf8(file.bytes).unwrap();
		assert!(text.starts_with("<?xml"));
		assert!(text.contains("<DTSERVER>20260201120000[0:GMT]</DTSERVER>"));
		assert!(text.contains("<CURDEF>USD</CURDEF>"));
		assert!(text.contains("<TRNAMT>2500.00</TRNAMT>"));
		assert!(text.contains("<BALAMT>2500.00</BALAMT>"));
		assert!(file.losses.iter().any(|l| l.contains("OFX file")));
	}

	#[test]
	fn a_budget_with_no_currency_is_refused_for_ofx_and_not_defaulted() {
		let (_scratch, core) = imported("small");
		let error = core.export_ofx(0, TODAY, &token()).unwrap_err();
		assert!(matches!(
			&error,
			FfiError::Invalid { message } if message == "Choose the budget's currency in Settings before exporting to OFX."
		));
	}

	#[test]
	fn choosing_a_currency_in_settings_lets_ofx_export_with_that_curdef() {
		// OEX-3.1, CLS-12.23
		use crate::{NewAccount, NewAccountKind, NewBudgetOptions, NumberFormat, NumberStyle};
		let scratch = crate::test_support::Scratch::new("ofx-after-currency");
		let options = NewBudgetOptions {
			retirement_401k: false,
			hsa: false,
			accounts: vec![NewAccount {
				name: "Checking".to_owned(),
				kind: NewAccountKind::Checking,
				starting_balance: 250_000,
				loan: None,
				savings_rate: None,
			}],
		};
		let format = NumberFormat {
			currency: None,
			style: NumberStyle::CommaDot,
			hide_decimals: false,
			symbol_first: None,
			symbol_space: None,
		};
		let core = Core::<crate::session::NativeStore>::create_budget(
			"Household",
			&scratch.budget(),
			&format,
			&options,
			TODAY,
			&token(),
		)
		.unwrap();
		assert!(core.export_ofx(1_769_947_200, TODAY, &token()).is_err());
		core.perform(crate::Command::SetCurrency {
			code: "JPY".to_owned(),
		})
		.unwrap();
		let file = core.export_ofx(1_769_947_200, TODAY, &token()).unwrap();
		let text = String::from_utf8(file.bytes).unwrap();
		assert!(text.contains("<CURDEF>JPY</CURDEF>"));
		assert!(
			text.contains("<TRNAMT>2500.00</TRNAMT>"),
			"the stored 250000 is written as 2500.00 in every currency (XPR-1.5)"
		);
	}

	#[test]
	fn a_cancelled_export_writes_nothing_and_says_so() {
		let (_scratch, core) = imported("small");
		let cancelled = veritas_session::CancelToken::default();
		cancelled.cancel();
		assert!(matches!(
			core.export_ofx(0, TODAY, &cancelled),
			Err(FfiError::Cancelled)
		));
		assert!(matches!(
			core.export_ynab_csv(TODAY, &cancelled),
			Err(FfiError::Cancelled)
		));
	}
}
