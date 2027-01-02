//! v48. CSV import (D86 phase 3, docs/finance/csv-import.md): the column
//! mapper, the review with its category and account steps, the apply command,
//! saved mappings and the transfer pairs offered after an import. Every call
//! sends the file and the user's choices again and the core answers from them,
//! so the shell holds no import state of its own.

use std::sync::Arc;

use veritas_domain::{
	AccountId, BudgetData, CategoryGroupId, CategoryId, CoreError, TransactionId,
};
use veritas_providers::csv_import::{
	self as csv, Analysis, DateProof, Layout, MapperInput, MapperPreview, Mapping, MappingProblem,
	Notice, Options, Proposal, SavedMapping,
};
use veritas_providers::{DecimalMark, RowStatus};
use veritas_session::csv_import::{
	self as csv_core, AccountChoice, CategoryChoice, CsvImport, GroupChoice, Spec,
};
use veritas_session::import::Choice;

use crate::FfiError;
use crate::blocking::{CancelToken as CancelHandle, run};
use crate::budget::civil_date;
use crate::imports::{ImportChoice, ImportLedgerBalance, ImportPreviewRow, preview_row};
use crate::records::{Change, NewAccountKind};
use crate::session::{Core, Session};

macro_rules! mirror {
	($(#[$meta:meta])* $ffi:ident <-> $core:ty { $($variant:ident),+ $(,)? }) => {
		$(#[$meta])*
		#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
		pub enum $ffi { $($variant),+ }

		impl From<$core> for $ffi {
			fn from(value: $core) -> Self {
				match value { $(<$core>::$variant => $ffi::$variant),+ }
			}
		}

		impl From<$ffi> for $core {
			fn from(value: $ffi) -> Self {
				match value { $($ffi::$variant => <$core>::$variant),+ }
			}
		}
	};
}

mirror!(CsvDelimiter <-> csv::Delimiter { Comma, Semicolon, Tab, Pipe });
mirror!(CsvDateFormat <-> csv::DateFormat { YearMonthDay, MonthDayYear, DayMonthYear });
mirror!(CsvDecimalMark <-> DecimalMark { Automatic, Point, Comma });
mirror!(CsvTagSeparator <-> csv::TagSeparator { Comma, Semicolon, Pipe, Space, Whole });
mirror!(CsvPreset <-> csv::Preset { Mint, Monarch, Copilot, Ynab });
mirror!(
	/// What a column is. The last eight are the app exports' columns, set by
	/// their presets and never offered in the generic mapper.
	CsvRole <-> csv::Role {
		Date, Amount, Debit, Credit, Payee, OriginalPayee, Memo, Category, Balance, Tags,
		Account, Id, Direction, Status, Excluded, Recurring, Kind, AccountMask,
		ParentCategory, Owner, AccountValue, PositionValue,
	}
);

/// How a file is read and what its columns mean (CSV-1). Nothing from a row is in it.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CsvMapping {
	/// `nil` until the user, or the proposal, picks one (CSV-2.2).
	pub delimiter: Option<CsvDelimiter>,
	pub has_header: bool,
	pub skip_first: u32,
	pub skip_last: u32,
	/// The role of each column, by position.
	pub roles: Vec<Option<CsvRole>>,
	/// `nil` until chosen. Never defaulted from the first row (CSV-4.1).
	pub date_format: Option<CsvDateFormat>,
	pub decimal_mark: CsvDecimalMark,
	pub reverse_signs: bool,
	pub tag_separator: CsvTagSeparator,
	pub preset: Option<CsvPreset>,
}

impl From<&Mapping> for CsvMapping {
	fn from(mapping: &Mapping) -> Self {
		CsvMapping {
			delimiter: mapping.delimiter.map(Into::into),
			has_header: mapping.has_header,
			skip_first: u32::try_from(mapping.skip_first).unwrap_or(u32::MAX),
			skip_last: u32::try_from(mapping.skip_last).unwrap_or(u32::MAX),
			roles: mapping
				.roles
				.iter()
				.map(|role| role.map(Into::into))
				.collect(),
			date_format: mapping.date_format.map(Into::into),
			decimal_mark: mapping.decimal_mark.into(),
			reverse_signs: mapping.reverse_signs,
			tag_separator: mapping.tag_separator.into(),
			preset: mapping.preset.map(Into::into),
		}
	}
}

impl From<&CsvMapping> for Mapping {
	fn from(mapping: &CsvMapping) -> Self {
		let mut out = Mapping {
			delimiter: mapping.delimiter.map(Into::into),
			has_header: mapping.has_header,
			skip_first: mapping.skip_first as usize,
			skip_last: mapping.skip_last as usize,
			roles: mapping
				.roles
				.iter()
				.map(|role| role.map(Into::into))
				.collect(),
			date_format: mapping.date_format.map(Into::into),
			decimal_mark: mapping.decimal_mark.into(),
			reverse_signs: mapping.reverse_signs,
			tag_separator: mapping.tag_separator.into(),
			preset: mapping.preset.map(Into::into),
		};
		out.reverse_signs &= out.layout() == Layout::Signed;
		out
	}
}

/// The mapper's state for a file. `mapping` nil asks for a proposal: a saved
/// mapping that matches the header, then a preset, then exact header names.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CsvMapperRequest {
	pub file: Vec<u8>,
	#[uniffi(default = None)]
	pub mapping: Option<CsvMapping>,
	/// "Start from…" (CSV-6.2): the roles of the columns whose header text a
	/// saved mapping also has. Used with a mapping that has no roles yet.
	#[uniffi(default = None)]
	pub start_from_saved_id: Option<String>,
	/// The app the user chose in the import dialog (CSV-9.4).
	#[uniffi(default = None)]
	pub expected_preset: Option<CsvPreset>,
	/// The account the rows go into, which narrows several matching saved mappings.
	#[uniffi(default = None)]
	pub target_account_id: Option<String>,
	/// CSV-D1.
	#[uniffi(default = true)]
	pub tag_excluded: bool,
	/// `YYYY-MM-DD`, the shell's local date.
	pub today: String,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum CsvProposal {
	None,
	Saved { id: String, name: String },
	Preset { preset: CsvPreset },
	Generic,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CsvSavedRef {
	pub id: String,
	pub name: String,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum CsvProblem {
	NoDate,
	NoAmount,
	AmountAndDebitCredit,
	DebitWithoutCredit,
	RoleUsedTwice {
		role: CsvRole,
	},
	NoDateFormat,
	NoAccount,
	DirectionWithoutAmount,
	/// v63. Both value roles are set; a file has one value column.
	TwoValueColumns,
	/// v63. A value column with an account column: an app export has no one value.
	ValueWithAccounts,
}

impl From<MappingProblem> for CsvProblem {
	fn from(problem: MappingProblem) -> Self {
		match problem {
			MappingProblem::NoDate => CsvProblem::NoDate,
			MappingProblem::NoAmount => CsvProblem::NoAmount,
			MappingProblem::AmountAndDebitCredit => CsvProblem::AmountAndDebitCredit,
			MappingProblem::DebitWithoutCredit => CsvProblem::DebitWithoutCredit,
			MappingProblem::RoleUsedTwice(role) => CsvProblem::RoleUsedTwice { role: role.into() },
			MappingProblem::NoDateFormat => CsvProblem::NoDateFormat,
			MappingProblem::NoAccount => CsvProblem::NoAccount,
			MappingProblem::DirectionWithoutAmount => CsvProblem::DirectionWithoutAmount,
			MappingProblem::TwoValueColumns => CsvProblem::TwoValueColumns,
			MappingProblem::ValueWithAccounts => CsvProblem::ValueWithAccounts,
		}
	}
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CsvDateReading {
	pub format: CsvDateFormat,
	pub date: String,
}

/// A date the file writes that two orders read differently: "01/02/2026 is
/// 2026-01-02 or 2026-02-01" (CSV-4.2).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CsvDateSample {
	pub text: String,
	pub readings: Vec<CsvDateReading>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum CsvDateProof {
	/// No date column, or no date in it.
	Unknown,
	/// "Every date in this file fits {format} only."
	Proven { format: CsvDateFormat },
	/// More than one order fits. Nothing is chosen and the import is blocked.
	Ambiguous { formats: Vec<CsvDateFormat> },
	/// No order fits every date: the rows that don't parse are refused.
	NoneFit,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CsvDatePreview {
	pub candidates: Vec<CsvDateFormat>,
	pub proof: CsvDateProof,
	pub samples: Vec<CsvDateSample>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum CsvNotice {
	/// "Every amount in this file is positive (or negative). If the amounts
	/// are shown as money spent, turn on Reverse the signs."
	AllOneSign,
	/// "The balance column suggests the signs of the amounts are reversed."
	BalanceSuggestsReversed,
	/// "This is a YNAB register. Import from YNAB keeps starting balances,
	/// transfers and splits." The shell offers File > Import from YNAB.
	YnabRegister,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CsvSampleRow {
	pub number: u32,
	pub date: String,
	/// The final signed amount, after the sign switch.
	pub amount: i64,
	pub payee: Option<String>,
	pub notes: Option<String>,
	pub category: Option<String>,
	pub account: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CsvRefusal {
	pub number: u32,
	pub reason: String,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CsvTagSample {
	pub cell: String,
	pub tags: Vec<String>,
}

/// CSV-4.8: the balance column's agreement check.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CsvBalance {
	pub offered: Option<ImportLedgerBalance>,
	pub checked: u32,
	pub disagreeing: u32,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CsvMapperView {
	/// No delimiter could be proposed: show `rawLines` and ask.
	pub needs_delimiter: bool,
	pub raw_lines: Vec<String>,
	/// What the shell sends back next, with the proposal filled in.
	pub mapping: CsvMapping,
	pub columns: Vec<String>,
	/// The first records' cells, for the column headers' samples.
	pub sample_cells: Vec<Vec<String>>,
	pub records: u32,
	pub proposal: CsvProposal,
	pub preset: Option<CsvPreset>,
	/// Set when the user chose an app and the file isn't its export: what it
	/// looks like instead, which is `nil` when it matches no app.
	pub expected_mismatch: Option<CsvExpectedMismatch>,
	/// Saved mappings with this file's header (CSV-6.2). More than one means the user picks.
	pub saved_matches: Vec<CsvSavedRef>,
	/// What keeps Continue off until it is set (CSV-3.2).
	pub problems: Vec<CsvProblem>,
	pub date: CsvDatePreview,
	/// The first 10 readable rows with the final date and amount.
	pub sample: Vec<CsvSampleRow>,
	pub unreadable: u32,
	pub refusal_samples: Vec<CsvRefusal>,
	/// Stored integers for the whole file.
	pub money_in: i64,
	/// A positive amount: the money that went out, not a negative one.
	pub money_out: i64,
	pub notices: Vec<CsvNotice>,
	pub balance: Option<CsvBalance>,
	pub tag_samples: Vec<CsvTagSample>,
	/// Some amounts could be read two ways: "Choose the decimal mark to read these."
	pub choose_decimal_mark: bool,
	/// A mapper with every required role set and a date format chosen.
	pub ready: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CsvExpectedMismatch {
	pub looks_like: Option<CsvPreset>,
}

fn count(value: usize) -> u32 {
	u32::try_from(value).unwrap_or(u32::MAX)
}

fn balance_of(analysis: &Analysis) -> Option<CsvBalance> {
	if !analysis.has_balance_column {
		return None;
	}
	let balance = analysis.balance();
	Some(CsvBalance {
		offered: balance.offered.as_ref().map(|offered| ImportLedgerBalance {
			amount: offered.amount.minor(),
			as_of: offered.as_of.map(|date| date.to_string()),
		}),
		checked: count(balance.checked),
		disagreeing: count(balance.disagreeing),
	})
}

fn view_of(shown: &MapperPreview) -> CsvMapperView {
	let account_label = |at: Option<usize>| {
		at.and_then(|at| shown.analysis.as_ref()?.accounts.get(at))
			.map(csv::SourceAccount::label)
	};
	let two_ways = shown.analysis.as_ref().is_some_and(|analysis| {
		analysis
			.refusals()
			.any(|refusal| refusal.kind == csv::RefusalKind::AmountTwoWays)
	});
	CsvMapperView {
		needs_delimiter: shown.needs_delimiter,
		raw_lines: shown.raw_lines.clone(),
		mapping: CsvMapping::from(&shown.mapping),
		columns: shown.columns.clone(),
		sample_cells: shown.sample_cells.clone(),
		records: count(shown.records),
		proposal: match &shown.proposal {
			Proposal::None => CsvProposal::None,
			Proposal::Saved { id, name } => CsvProposal::Saved {
				id: id.clone(),
				name: name.clone(),
			},
			Proposal::Preset(preset) => CsvProposal::Preset {
				preset: (*preset).into(),
			},
			Proposal::Generic => CsvProposal::Generic,
		},
		preset: shown.preset.map(Into::into),
		expected_mismatch: shown
			.expected_mismatch
			.map(|looks_like| CsvExpectedMismatch {
				looks_like: looks_like.map(Into::into),
			}),
		saved_matches: shown
			.saved_matches
			.iter()
			.map(|(id, name)| CsvSavedRef {
				id: id.clone(),
				name: name.clone(),
			})
			.collect(),
		problems: shown.problems.iter().copied().map(Into::into).collect(),
		date: CsvDatePreview {
			candidates: shown
				.date
				.candidates
				.iter()
				.copied()
				.map(Into::into)
				.collect(),
			proof: match &shown.date.proof {
				None => CsvDateProof::Unknown,
				Some(DateProof::Proven(format)) => CsvDateProof::Proven {
					format: (*format).into(),
				},
				Some(DateProof::Ambiguous(formats)) => CsvDateProof::Ambiguous {
					formats: formats.iter().copied().map(Into::into).collect(),
				},
				Some(DateProof::NoneFit) => CsvDateProof::NoneFit,
			},
			samples: shown
				.date
				.samples
				.iter()
				.map(|sample| CsvDateSample {
					text: sample.text.clone(),
					readings: sample
						.readings
						.iter()
						.map(|(format, date)| CsvDateReading {
							format: (*format).into(),
							date: date.to_string(),
						})
						.collect(),
				})
				.collect(),
		},
		sample: shown
			.sample
			.iter()
			.map(|row| CsvSampleRow {
				number: count(row.number),
				date: row.date.to_string(),
				amount: row.amount,
				payee: row.payee.clone(),
				notes: row.notes.clone(),
				category: row.category.clone(),
				account: account_label(row.account),
			})
			.collect(),
		unreadable: count(
			shown
				.analysis
				.as_ref()
				.map_or(0, |analysis| analysis.refusals().count()),
		),
		refusal_samples: shown
			.refusal_samples
			.iter()
			.map(|(number, reason)| CsvRefusal {
				number: count(*number),
				reason: reason.clone(),
			})
			.collect(),
		money_in: shown.money_in,
		money_out: shown.money_out,
		notices: shown
			.notices
			.iter()
			.map(|notice| match notice {
				Notice::AllOneSign => CsvNotice::AllOneSign,
				Notice::BalanceSuggestsReversed => CsvNotice::BalanceSuggestsReversed,
				Notice::YnabRegister => CsvNotice::YnabRegister,
			})
			.collect(),
		balance: shown.analysis.as_ref().and_then(balance_of),
		tag_samples: shown
			.tag_samples
			.iter()
			.map(|(cell, tags)| CsvTagSample {
				cell: cell.clone(),
				tags: tags.clone(),
			})
			.collect(),
		choose_decimal_mark: two_ways,
		ready: shown.problems.is_empty(),
	}
}

/// What the user chose for one source account of an app export (CSV-9.5).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum CsvAccountChoice {
	/// Its rows are left out and counted.
	LeaveOut,
	Existing {
		account_id: String,
	},
	/// The type has no default: the shell makes the user pick it (CSV-D4).
	Create {
		name: String,
		kind: NewAccountKind,
	},
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum CsvGroupChoice {
	Existing { group_id: String },
	New { name: String },
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum CsvCategoryChoice {
	Uncategorized,
	Existing { category_id: String },
	Create { name: String, group: CsvGroupChoice },
}

/// One line of the category step, named by the source category's text.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CsvCategoryEntry {
	pub text: String,
	pub choice: CsvCategoryChoice,
}

/// Everything the review and the apply command need besides the row choices.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CsvImportRequest {
	pub file: Vec<u8>,
	pub file_name: String,
	pub mapping: CsvMapping,
	#[uniffi(default = true)]
	pub tag_excluded: bool,
	/// The one account of a file with no account column.
	#[uniffi(default = None)]
	pub target_account_id: Option<String>,
	/// By the order `CsvImportPreview.accounts` lists the file's accounts.
	#[uniffi(default = [])]
	pub accounts: Vec<CsvAccountChoice>,
	#[uniffi(default = [])]
	pub categories: Vec<CsvCategoryEntry>,
	/// `YYYY-MM-DD`, the shell's local date.
	pub today: String,
}

fn spec_of(request: &CsvImportRequest) -> Spec {
	Spec {
		mapping: Mapping::from(&request.mapping),
		tag_excluded: request.tag_excluded,
		target: request.target_account_id.as_deref().map(AccountId::new),
		accounts: request
			.accounts
			.iter()
			.map(|choice| match choice {
				CsvAccountChoice::LeaveOut => AccountChoice::LeaveOut,
				CsvAccountChoice::Existing { account_id } => {
					AccountChoice::Existing(AccountId::new(account_id.as_str()))
				}
				CsvAccountChoice::Create { name, kind } => AccountChoice::Create {
					name: name.clone(),
					kind: core_kind(*kind),
				},
			})
			.collect(),
		categories: request
			.categories
			.iter()
			.map(|entry| {
				(
					entry.text.clone(),
					match &entry.choice {
						CsvCategoryChoice::Uncategorized => CategoryChoice::Uncategorized,
						CsvCategoryChoice::Existing { category_id } => {
							CategoryChoice::Existing(CategoryId::new(category_id.as_str()))
						}
						CsvCategoryChoice::Create { name, group } => CategoryChoice::Create {
							name: name.clone(),
							group: match group {
								CsvGroupChoice::Existing { group_id } => {
									GroupChoice::Existing(CategoryGroupId::new(group_id.as_str()))
								}
								CsvGroupChoice::New { name } => GroupChoice::New(name.clone()),
							},
						},
					},
				)
			})
			.collect(),
	}
}

fn core_kind(kind: NewAccountKind) -> veritas_domain::NewAccountKind {
	veritas_domain::NewAccount::from(&crate::records::NewAccount {
		name: String::new(),
		kind,
		starting_balance: 0,
		loan: None,
		savings_rate: None,
	})
	.kind
}

fn choices_of(choices: &[ImportChoice]) -> Result<Vec<Choice>, CoreError> {
	choices.iter().map(ImportChoice::core).collect()
}

pub(crate) fn csv_import(
	request: &CsvImportRequest,
	choices: &[ImportChoice],
	mark_cleared: bool,
	batch: &str,
	value: Option<&crate::ImportValue>,
	cancel: &veritas_session::CancelToken,
) -> Result<CsvImport, CoreError> {
	if batch.trim().is_empty() {
		return Err(CoreError::Invalid(
			"The import has no batch name.".to_owned(),
		));
	}
	Ok(CsvImport {
		bytes: request.file.clone(),
		file_name: request.file_name.clone(),
		spec: spec_of(request),
		choices: choices_of(choices)?,
		mark_cleared,
		today: civil_date(&request.today)?,
		now_ms: crate::commands::now_ms(),
		batch: batch.to_owned(),
		value: crate::imports::value_of(value)?,
		cancel: cancel.clone(),
	})
}

/// A one-click proposal in the account step: an existing, open account with
/// the same name (CSV-9.5). Never chosen for the user.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CsvAccountProposal {
	pub account_id: String,
	pub name: String,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CsvAccountLine {
	/// "Checking …1234": a mask is cut to its last four characters.
	pub label: String,
	/// The source account's name alone, to prefill the new account's name.
	pub name: String,
	pub rows: u32,
	pub money_in: i64,
	/// A positive amount: the money that went out, not a negative one.
	pub money_out: i64,
	pub proposed: Option<CsvAccountProposal>,
	/// Rows that carry a category the user mapped in the category step and will
	/// be added. While the line is left out, every such row of the file, so the
	/// count shows what an off-budget type would leave off.
	pub categorized_rows: u32,
	/// Of those, rows whose category is left off because the account chosen
	/// for this line is off budget (CL17). Always 0 while it is left out.
	pub categories_left_off: u32,
}

/// A one-click proposal in the category step (CSV-7.1.3): "Use {Group} › {Category}".
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CsvCategoryProposal {
	pub category_id: String,
	pub category_name: String,
	pub group_name: String,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CsvCategoryLine {
	pub text: String,
	pub rows: u32,
	pub money_in: i64,
	/// A positive amount: the money that went out, not a negative one.
	pub money_out: i64,
	/// Copilot's parent category: a proposed group name, never taken silently (CSV-7.1.4).
	pub parent: Option<String>,
	pub proposed: Option<CsvCategoryProposal>,
	/// Rows going into on-budget accounts, which keep a mapped category.
	pub on_budget_rows: u32,
	/// Rows going into off-budget accounts, which get none (CL17). Rows of an
	/// account that is left out are in neither count.
	pub off_budget_rows: u32,
}

/// CSV-12's plan summary: every row of the file is in exactly one of the terms
/// from `added` to `notImported`.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CsvSummary {
	pub rows_in_file: u32,
	pub added: u32,
	pub imported_before: u32,
	pub repeated_ids: u32,
	/// Rows left out for matching one you entered.
	pub matched_left_out: u32,
	pub linked: u32,
	pub not_selected: u32,
	pub not_imported: u32,
	/// Of the rows that will be added.
	pub money_in: i64,
	/// A positive amount: the money that went out, not a negative one.
	pub money_out: i64,
	/// v90, IMP-9. Rows left out for matching one an earlier file brought in.
	#[uniffi(default = 0)]
	pub imported_left_out: u32,
	/// v90. How many of `linked` are to a row an earlier file brought in.
	#[uniffi(default = 0)]
	pub linked_to_imported: u32,
}

/// A row that needs the user's say: one that looks like a row already here,
/// or one held back. `account` is the index into `CsvImportPreview.accounts`.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CsvPreviewRow {
	pub account: u32,
	pub row: ImportPreviewRow,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CsvImportPreview {
	/// `csv`, `mint`, `monarch`, `copilot` or `ynab-csv`.
	pub provider: String,
	pub summary: CsvSummary,
	pub losses: Vec<String>,
	pub warnings: Vec<String>,
	/// Empty for a file with no account column.
	pub accounts: Vec<CsvAccountLine>,
	/// Empty unless a category column is mapped (CSV-5.4).
	pub categories: Vec<CsvCategoryLine>,
	pub rows: Vec<CsvPreviewRow>,
	/// For a file with one target account: what pre-fills the reconcile prompt (CSV-4.8).
	pub ledger_balance: Option<ImportLedgerBalance>,
	/// Bank CSV only: set when the one target account is off budget and a
	/// category column is mapped (CSV-7.1.7), so the category step can say so first.
	pub categories_note: Option<String>,
	/// v63. What a value column says the account is worth (CSV-4.12). Send it
	/// back as `ImportValue`.
	#[uniffi(default = None)]
	pub statement_value: Option<crate::ImportStatementValue>,
	/// v65. Set when the file adds nothing: "This file is already imported. …"
	#[uniffi(default = None)]
	pub already_imported: Option<String>,
}

fn name_key(text: &str) -> String {
	text.trim().to_lowercase()
}

fn account_proposal(data: &BudgetData, name: &str) -> Option<CsvAccountProposal> {
	let key = name_key(name);
	let mut found = data
		.accounts
		.values()
		.filter(|account| !account.tombstone && !account.closed && name_key(&account.name) == key);
	let first = found.next()?;
	found.next().is_none().then(|| CsvAccountProposal {
		account_id: first.id.to_string(),
		name: first.name.clone(),
	})
}

fn category_proposal(data: &BudgetData, text: &str) -> Option<CsvCategoryProposal> {
	let key = name_key(text);
	let mut found = data.categories.values().filter(|category| {
		!category.tombstone
			&& !category.hidden
			&& name_key(&category.name) == key
			&& !name_key(&category.name).eq("starting balances")
			&& data
				.category_groups
				.get(&category.group)
				.is_some_and(|group| !group.tombstone && !group.hidden)
	});
	let first = found.next()?;
	found.next().is_none().then(|| CsvCategoryProposal {
		category_id: first.id.to_string(),
		category_name: first.name.clone(),
		group_name: data
			.category_groups
			.get(&first.group)
			.map(|group| group.name.clone())
			.unwrap_or_default(),
	})
}

fn preview_of(
	data: &BudgetData,
	prepared: &csv_core::Prepared,
	summary: &csv_core::Summary,
) -> Result<CsvImportPreview, CoreError> {
	let analysis = &prepared.analysis;
	let accounts = if analysis.has_accounts {
		analysis
			.account_lines()
			.into_iter()
			.zip(&analysis.accounts)
			.zip(&prepared.account_categories)
			.map(|((line, source), categories)| CsvAccountLine {
				categorized_rows: count(categories.categorized),
				categories_left_off: count(categories.left_off),
				label: line.text,
				name: source.name.clone(),
				rows: count(line.rows),
				money_in: line.money_in,
				money_out: line.money_out,
				proposed: account_proposal(data, &source.name),
			})
			.collect()
	} else {
		Vec::new()
	};
	let categories: Vec<CsvCategoryLine> = analysis
		.category_lines()
		.into_iter()
		.map(|line| CsvCategoryLine {
			on_budget_rows: count(
				prepared
					.category_rows
					.get(&line.text)
					.map_or(0, |rows| rows.on_budget),
			),
			off_budget_rows: count(
				prepared
					.category_rows
					.get(&line.text)
					.map_or(0, |rows| rows.off_budget),
			),
			proposed: category_proposal(data, &line.text),
			text: line.text,
			rows: count(line.rows),
			money_in: line.money_in,
			money_out: line.money_out,
			parent: line.parent,
		})
		.collect();
	let mut rows = Vec::new();
	for (at, reviewed) in prepared.reviews.iter().enumerate() {
		let Some(reviewed) = reviewed else { continue };
		for row in &reviewed.rows {
			if !matches!(
				row.status,
				RowStatus::Matched { .. }
					| RowStatus::HeldBack(_)
					| RowStatus::Interest(_)
					| RowStatus::InterestInPayments
			) && prepared.offers.iter().all(|offer| offer.row != row.index)
			{
				continue;
			}
			rows.extend(
				preview_row(&prepared.work, &prepared.staged, row, &prepared.offers)?.map(|row| {
					CsvPreviewRow {
						account: count(at),
						row,
					}
				}),
			);
		}
	}
	let present: Vec<_> = prepared.reviews.iter().flatten().collect();
	let ledger_balance = match present.as_slice() {
		[only] => only
			.ledger_balance
			.as_ref()
			.map(|balance| ImportLedgerBalance {
				amount: balance.amount.minor(),
				as_of: balance.as_of.map(|date| date.to_string()),
			}),
		_ => None,
	};
	let categories_note = if analysis.has_accounts || categories.is_empty() {
		None
	} else {
		prepared
			.targets
			.first()
			.and_then(Option::as_ref)
			.and_then(|id| prepared.work.accounts.get(id))
			.filter(|account| account.off_budget)
			.map(|account| {
				format!(
					"{} is off budget, so it doesn't use envelopes, and any envelope you choose here is left off.",
					account.name
				)
			})
	};
	Ok(CsvImportPreview {
		provider: prepared.plan.provider.as_str().to_owned(),
		summary: CsvSummary {
			rows_in_file: count(summary.rows_in_file),
			added: count(summary.added),
			imported_before: count(summary.imported_before),
			repeated_ids: count(summary.repeated_ids),
			matched_left_out: count(summary.matched_left_out),
			linked: count(summary.linked),
			not_selected: count(summary.not_selected),
			not_imported: count(summary.not_imported),
			money_in: summary.money_in,
			money_out: summary.money_out,
			imported_left_out: count(summary.imported_left_out),
			linked_to_imported: count(summary.linked_to_imported),
		},
		losses: prepared
			.losses
			.iter()
			.map(|loss| loss.message.clone())
			.collect(),
		warnings: prepared.warnings.clone(),
		accounts,
		categories,
		rows,
		ledger_balance,
		categories_note,
		statement_value: prepared
			.value
			.as_ref()
			.map(crate::imports::statement_value_of),
		already_imported: prepared.already_imported().map(str::to_owned),
	})
}

fn options_of(today: &str, tag_excluded: bool) -> Result<Options, CoreError> {
	Ok(Options {
		today: civil_date(today)?,
		tag_excluded,
	})
}

fn mapping_summary(saved: &SavedMapping) -> Vec<String> {
	let mapping = &saved.mapping;
	let mut out = Vec::new();
	if let Some(delimiter) = mapping.delimiter {
		out.push(
			match delimiter {
				csv::Delimiter::Comma => "Comma",
				csv::Delimiter::Semicolon => "Semicolon",
				csv::Delimiter::Tab => "Tab",
				csv::Delimiter::Pipe => "Pipe",
			}
			.to_owned(),
		);
	}
	if let Some(format) = mapping.date_format {
		out.push(format!("Dates {}", format.label()));
	}
	match mapping.decimal_mark {
		DecimalMark::Automatic => {}
		DecimalMark::Point => out.push("Decimal point".to_owned()),
		DecimalMark::Comma => out.push("Decimal comma".to_owned()),
	}
	if mapping.reverse_signs {
		out.push("Signs reversed".to_owned());
	}
	if !mapping.has_header {
		out.push("No header row".to_owned());
	}
	out
}

/// One saved mapping, for the list under File › Import (CSV-6.5).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CsvSavedMapping {
	pub id: String,
	pub name: String,
	pub column_count: u32,
	/// One short fact each: the delimiter, the date format, "Signs reversed".
	pub summary: Vec<String>,
	pub preset: Option<CsvPreset>,
	/// The account it was last used with, when that account still exists.
	pub account_id: Option<String>,
	pub mapping: CsvMapping,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CsvSaveMappingRequest {
	/// `nil` is "Save as new"; an id is "Update {name}".
	#[uniffi(default = None)]
	pub replace_id: Option<String>,
	pub name: String,
	/// The file the mapping was made for, which gives its header signature
	/// and the header text of each role. `nil` only when updating a mapping:
	/// then its roles stay as saved and the other settings come from `mapping`.
	#[uniffi(default = None)]
	pub file: Option<Vec<u8>>,
	pub mapping: CsvMapping,
	#[uniffi(default = None)]
	pub account_id: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CsvPairsRequest {
	/// The `batch` the import command was given.
	pub batch: String,
	pub file: Vec<u8>,
	pub mapping: CsvMapping,
	#[uniffi(default = true)]
	pub tag_excluded: bool,
	pub today: String,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CsvPairRow {
	pub transaction_id: String,
	pub account_id: String,
	pub account_name: String,
	pub date: String,
}

/// Two imported rows that look like the halves of a transfer (CSV-10). The
/// shell ticks nothing for the user.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CsvTransferPair {
	pub first: CsvPairRow,
	pub second: CsvPairRow,
	/// The amount that left one account and entered the other.
	pub amount: i64,
	/// What linking changes about categories (CSV-10.4); `None` when it changes none.
	pub message: Option<String>,
	/// The file marked both rows as transfers: listed first, as supporting text only.
	pub marked: bool,
}

/// The two row ids of one pair, for `Command.makeTransfers`.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct TransferPairIds {
	pub first: String,
	pub second: String,
}

pub(crate) fn pair_row(data: &BudgetData, id: &TransactionId) -> Result<CsvPairRow, CoreError> {
	let row = data
		.transactions
		.get(id)
		.ok_or_else(|| CoreError::NotFound {
			entity: "transaction",
			id: id.to_string(),
		})?;
	Ok(CsvPairRow {
		transaction_id: id.to_string(),
		account_id: row.account.to_string(),
		account_name: data
			.accounts
			.get(&row.account)
			.map(|account| account.name.clone())
			.unwrap_or_default(),
		date: row.date.to_string(),
	})
}

pub(crate) fn make_transfers(
	data: &BudgetData,
	pairs: &[TransferPairIds],
	today: veritas_domain::CivilDate,
) -> Result<Vec<veritas_domain::Row>, CoreError> {
	let pairs: Vec<[TransactionId; 2]> = pairs
		.iter()
		.map(|pair| {
			[
				TransactionId::new(pair.first.as_str()),
				TransactionId::new(pair.second.as_str()),
			]
		})
		.collect();
	veritas_session::make_transfer::make_transfers(data, &pairs, today)
}

impl<B: veritas_session::Backend> Core<B> {
	pub(crate) fn csv_mapper(
		&self,
		request: &CsvMapperRequest,
		cancel: &veritas_session::CancelToken,
	) -> Result<CsvMapperView, FfiError> {
		if cancel.is_cancelled() {
			return Err(FfiError::Cancelled);
		}
		self.call(|session| {
			let data = session.data()?;
			let saved = csv_core::readable_saved_mappings(data);
			let options = options_of(&request.today, request.tag_excluded)?;
			let mut mapping = request.mapping.as_ref().map(Mapping::from);
			let input = |mapping: Option<Mapping>| MapperInput {
				bytes: &request.file,
				mapping,
				saved: &saved,
				expected: request.expected_preset.map(Into::into),
				target_account: request.target_account_id.as_deref(),
				options,
			};
			if let Some(id) = &request.start_from_saved_id {
				let from = saved
					.iter()
					.find(|candidate| &candidate.id == id)
					.ok_or_else(|| CoreError::NotFound {
						entity: "saved mapping",
						id: id.clone(),
					})?;
				let mut base = csv::preview(input(mapping.clone()))?.mapping;
				if let Some(signature) = csv::open(&request.file, &base)
					.ok()
					.and_then(|opened| opened.signature())
				{
					base.roles = from.roles_for_headers(&signature);
				}
				mapping = Some(base);
			}
			Ok(view_of(&csv::preview(input(mapping))?))
		})
	}

	pub(crate) fn csv_import_preview(
		&self,
		request: &CsvImportRequest,
		choices: &[ImportChoice],
		cancel: &veritas_session::CancelToken,
	) -> Result<CsvImportPreview, FfiError> {
		if cancel.is_cancelled() {
			return Err(FfiError::Cancelled);
		}
		self.call(|session| {
			let data = session.data()?;
			let prepared = csv_core::prepare(
				data,
				&request.file,
				&request.file_name,
				&spec_of(request),
				civil_date(&request.today)?,
				crate::commands::now_ms(),
			)?;
			let summary = csv_core::summary(&prepared, &choices_of(choices)?)?;
			preview_of(data, &prepared, &summary)
		})
	}

	pub(crate) fn csv_transfer_pairs(
		&self,
		request: &CsvPairsRequest,
		cancel: &veritas_session::CancelToken,
	) -> Result<Vec<CsvTransferPair>, FfiError> {
		if cancel.is_cancelled() {
			return Err(FfiError::Cancelled);
		}
		self.call(|session| {
			let data = session.data()?;
			let mapping = Mapping::from(&request.mapping);
			let opened = csv::open(&request.file, &mapping)?;
			let analysis = csv::analyze(
				&opened,
				&mapping,
				&options_of(&request.today, request.tag_excluded)?,
			)?;
			let marked = csv_core::marked_rows(&analysis);
			csv_core::transfer_pairs(data, &request.batch, &marked, session.today())?
				.into_iter()
				.map(|pair| {
					let first = pair_row(data, &pair.first)?;
					let second = pair_row(data, &pair.second)?;
					let amount = data
						.transactions
						.get(&pair.first)
						.map_or(0, |row| row.amount.minor().abs());
					Ok(CsvTransferPair {
						first,
						second,
						amount,
						message: pair.message,
						marked: pair.marked,
					})
				})
				.collect()
		})
	}

	pub(crate) fn csv_saved_mappings(&self) -> Result<Vec<CsvSavedMapping>, FfiError> {
		self.call(|session| {
			let data = session.data()?;
			Ok(csv_core::readable_saved_mappings(data)
				.iter()
				.map(|saved| CsvSavedMapping {
					id: saved.id.clone(),
					name: saved.name.clone(),
					column_count: count(saved.mapping.roles.len()),
					summary: mapping_summary(saved),
					preset: saved.mapping.preset.map(Into::into),
					account_id: saved.account_id.clone().filter(|id| {
						data.accounts
							.get(&AccountId::new(id.as_str()))
							.is_some_and(|account| !account.tombstone)
					}),
					mapping: CsvMapping::from(&saved.mapping),
				})
				.collect())
		})
	}

	pub(crate) fn csv_mappings_unreadable(&self) -> Result<bool, FfiError> {
		self.call(|session| Ok(csv_core::saved_mappings_unreadable(session.data()?)))
	}

	pub(crate) fn discard_unreadable_csv_mappings(&self) -> Result<Change, FfiError> {
		self.call(|session| {
			let rows = csv_core::discard_unreadable_mappings(session.data()?)?;
			session.write_outside_undo(rows)
		})
		.map(|changes| Change::from(&changes))
	}

	pub(crate) fn save_csv_mapping(
		&self,
		request: &CsvSaveMappingRequest,
	) -> Result<Change, FfiError> {
		self.call(|session| {
			let data = session.data()?;
			let mapping = Mapping::from(&request.mapping);
			let saved = match (&request.file, &request.replace_id) {
				(Some(file), _) => {
					let opened = csv::open(file, &mapping)?;
					SavedMapping::new(
						veritas_actual::new_id(),
						request.name.clone(),
						opened.signature().unwrap_or_default(),
						mapping,
						request.account_id.clone(),
					)
				}
				(None, Some(id)) => {
					let existing = csv_core::saved_mappings(data)?
						.into_iter()
						.find(|candidate| &candidate.id == id)
						.ok_or_else(|| CoreError::NotFound {
							entity: "saved mapping",
							id: id.clone(),
						})?;
					SavedMapping {
						name: request.name.clone(),
						account_id: request.account_id.clone(),
						mapping: Mapping {
							roles: existing.mapping.roles.clone(),
							preset: existing.mapping.preset,
							..mapping
						},
						..existing
					}
				}
				(None, None) => {
					return Err(CoreError::Invalid(
						"Open a file to save a new mapping.".to_owned(),
					));
				}
			};
			let rows = csv_core::save_mapping(data, request.replace_id.as_deref(), saved)?;
			session.write_outside_undo(rows)
		})
		.map(|changes| Change::from(&changes))
	}

	pub(crate) fn delete_csv_mapping(&self, id: &str) -> Result<Change, FfiError> {
		self.call(|session| {
			let rows = csv_core::delete_mapping(session.data()?, id)?;
			session.write_outside_undo(rows)
		})
		.map(|changes| Change::from(&changes))
	}
}

#[uniffi::export]
impl Session {
	/// v48. The column mapper's state for a file: delimiter, columns, the
	/// proposal (a saved mapping, a preset or exact header names), the date
	/// proof, the first 10 readable rows with their final signs, the money in
	/// and out totals, notices and the balance column's check. Writes nothing.
	/// Send it again after every change to `mapping`.
	pub async fn csv_mapper(
		&self,
		request: CsvMapperRequest,
		cancel: Arc<CancelHandle>,
	) -> Result<CsvMapperView, FfiError> {
		let core = self.core.clone();
		run(&cancel, move |cancel| core.csv_mapper(&request, cancel)).await
	}

	/// v48. What importing the file would do, after the mapper: the plan
	/// summary, the loss lines, one line per source account and per source
	/// category with the core's proposals, and the rows that need a choice.
	/// Writes nothing. `Command.importCsv` applies the same request.
	pub async fn csv_import_preview(
		&self,
		request: CsvImportRequest,
		choices: Vec<ImportChoice>,
		cancel: Arc<CancelHandle>,
	) -> Result<CsvImportPreview, FfiError> {
		let core = self.core.clone();
		run(&cancel, move |cancel| {
			core.csv_import_preview(&request, &choices, cancel)
		})
		.await
	}

	/// v48. After `Command.importCsv`: pairs of its rows that look like the
	/// two halves of a transfer, marked ones first. `Command.makeTransfers`
	/// links the ones the user ticks.
	pub async fn csv_transfer_pairs(
		&self,
		request: CsvPairsRequest,
		cancel: Arc<CancelHandle>,
	) -> Result<Vec<CsvTransferPair>, FfiError> {
		let core = self.core.clone();
		run(&cancel, move |cancel| {
			core.csv_transfer_pairs(&request, cancel)
		})
		.await
	}

	/// v48. The saved mappings, in the order they were saved.
	pub fn csv_saved_mappings(&self) -> Result<Vec<CsvSavedMapping>, FfiError> {
		self.core.csv_saved_mappings()
	}

	/// v48. True when the saved mappings are stored but can't be read, as a
	/// value from a newer version or a damaged one. They then read as none
	/// (CSV-6.1) and the Mappings sheet offers to discard them.
	pub fn csv_mappings_unreadable(&self) -> Result<bool, FfiError> {
		self.core.csv_mappings_unreadable()
	}

	/// v48. Drops an unreadable saved-mappings value. Does nothing when the
	/// value reads fine. A settings write outside the undo stack.
	pub fn discard_unreadable_csv_mappings(&self) -> Result<Change, FfiError> {
		self.core.discard_unreadable_csv_mappings()
	}

	/// v48. Saves a mapping, or updates one. A settings write outside the undo
	/// stack (CSV-6.4): undoing an import never removes a mapping.
	pub fn save_csv_mapping(&self, request: CsvSaveMappingRequest) -> Result<Change, FfiError> {
		self.core.save_csv_mapping(&request)
	}

	/// v48. Removes one saved mapping. No imported row changes.
	pub fn delete_csv_mapping(&self, id: String) -> Result<Change, FfiError> {
		self.core.delete_csv_mapping(&id)
	}
}
