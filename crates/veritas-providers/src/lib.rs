//! Import and export providers (D86). Providers turn bytes into an
//! [`ImportPlan`] for the user to review, or a `BudgetData` into a file. They
//! never touch the filesystem, the network or the session, and nothing here
//! panics on hostile input (R-REL-7).

mod amount;
mod contents;
mod csv_export;
pub mod csv_import;
mod error;
mod export_common;
mod in_actual;
mod json;
mod ofx;
mod ofx_export;
mod plan;
mod qif;
mod review;
mod text;
mod wire;
pub mod ynab;
mod ynab_export;

use std::collections::BTreeSet;

use veritas_domain::{AccountId, BudgetData, CancelToken, CivilDate, CoreError, Filing};

pub use amount::{
	AmountError, DecimalMark, MAX_MINOR, parse_amount, parse_amount_strict, parse_csv_amount,
	parse_csv_parts, parse_exact,
};
pub use contents::{NoteLines, OutsideTheBudget, actual_export_review};
pub use csv_export::CsvExport;
pub use error::ImportError;
pub use export_common::UtcInstant;
pub use in_actual::{ScheduleNames, loan_rates_in_bps, note_lines, schedule_names};
pub use json::{EXPORT_VERSION, JsonExport, JsonImport};
pub use ofx::{OfxImport, StatementValue, budget_currency_check, investment_value};
pub use ofx_export::OfxExport;
pub use plan::{
	Correction, CorrectionAction, CsvRowMeta, DateOrder, ImportPlan, LedgerBalance, Loss, LossKind,
	MAX_REJECTED_SAMPLE, OpenDecision, PlanContent, RejectedRow, StagedAccount, StagedAccountKind,
	StagedSplit, StagedTransaction, StagedTransactions, StagedValue,
};
pub use qif::QifImport;
pub use review::{
	CurrencyMismatch, DuplicateKind, HoldReason, InterestFigure, InterestRow, MatchedFrom, Review,
	ReviewContext, ReviewRow, RowAction, RowStatus, fingerprint, normalize_payee, review,
	review_together,
};
pub use text::{
	Decoded, Encoding, MAX_EXPORT_BYTES, MAX_INPUT_BYTES, decode, decode_csv, decode_up_to,
};
pub use ynab_export::{PlanFigure, YnabCsvExport};

/// Which provider handled a file. Stored in `veritas_import_source.provider`.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct ProviderId(pub &'static str);

impl ProviderId {
	pub const OFX: ProviderId = ProviderId(veritas_domain::ImportSource::OFX);
	pub const QIF: ProviderId = ProviderId("qif");
	pub const VERITAS_JSON: ProviderId = ProviderId("veritas-json");
	pub const CSV: ProviderId = ProviderId("csv");
	pub const MINT: ProviderId = ProviderId("mint");
	pub const MONARCH: ProviderId = ProviderId("monarch");
	pub const COPILOT: ProviderId = ProviderId("copilot");
	pub const YNAB: ProviderId = ProviderId("ynab");
	pub const YNAB_CSV: ProviderId = ProviderId("ynab-csv");

	pub fn as_str(self) -> &'static str {
		self.0
	}
}

/// The bytes of a file the user chose, and its name. A provider reads nothing else.
#[derive(Clone, Copy, Debug)]
pub struct ImportInput<'a> {
	pub bytes: &'a [u8],
	pub file_name: &'a str,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ImportOptions {
	/// How to read an ambiguous date such as 03/04/25. `None` lets the
	/// provider assume one and say so in the plan.
	pub date_order: Option<DateOrder>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Sniff {
	Yes,
	Maybe(String),
	No,
}

pub trait ImportProvider {
	fn id(&self) -> ProviderId;
	fn sniff(&self, input: &ImportInput<'_>) -> Sniff;
	fn parse(
		&self,
		input: &ImportInput<'_>,
		options: &ImportOptions,
	) -> Result<ImportPlan, ImportError>;
}

/// What an export covers. The default is the whole budget.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ExportScope {
	pub accounts: Option<BTreeSet<AccountId>>,
	pub from: Option<CivilDate>,
	pub to: Option<CivilDate>,
}

impl ExportScope {
	pub fn is_whole(&self) -> bool {
		self.accounts.is_none() && self.from.is_none() && self.to.is_none()
	}
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ExportOptions {
	/// Veritas JSON carries the budget's Actual origin by default (D86).
	pub include_actual_origin: bool,
	/// The Actual origin to carry, when the budget has one.
	pub actual_origin: Option<Vec<u8>>,
	/// Where the budget's schedules are filed (bills.md BL-7), for the lines
	/// that say what's left out. The caller works it out, because the default
	/// filing isn't stored.
	pub filings: BTreeSet<Filing>,
	/// Revert Upgrade is offered for at least one item, for the line in a JSON
	/// export that says what goes along.
	pub can_revert: bool,
	/// Interest that is due and not yet answered (XL15).
	pub waiting_interest: usize,
}

impl Default for ExportOptions {
	fn default() -> Self {
		ExportOptions {
			include_actual_origin: true,
			actual_origin: None,
			filings: BTreeSet::new(),
			can_revert: false,
			waiting_interest: 0,
		}
	}
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ExportArtifact {
	/// A suggested file name.
	pub file_name: String,
	pub media_type: &'static str,
	pub bytes: Vec<u8>,
	/// What the file leaves out, stated before the user saves it.
	pub losses: Vec<Loss>,
}

pub trait ExportProvider {
	fn id(&self) -> ProviderId;
	/// Says how far it has got on `cancel`, and stops when it's cancelled.
	fn export_until(
		&self,
		data: &BudgetData,
		scope: &ExportScope,
		options: &ExportOptions,
		cancel: &CancelToken,
	) -> Result<ExportArtifact, CoreError>;

	fn export(
		&self,
		data: &BudgetData,
		scope: &ExportScope,
		options: &ExportOptions,
	) -> Result<ExportArtifact, CoreError> {
		self.export_until(data, scope, options, &CancelToken::default())
	}
}

/// The first import provider whose `sniff` says yes, else the first maybe,
/// among the transaction providers.
pub fn provider_for(input: &ImportInput<'_>) -> Option<Box<dyn ImportProvider>> {
	let candidates: [Box<dyn ImportProvider>; 3] = [
		Box::new(OfxImport),
		Box::new(QifImport),
		Box::new(JsonImport),
	];
	let mut maybe = None;
	for provider in candidates {
		match provider.sniff(input) {
			Sniff::Yes => return Some(provider),
			Sniff::Maybe(_) if maybe.is_none() => maybe = Some(provider),
			Sniff::Maybe(_) | Sniff::No => {}
		}
	}
	maybe
}
