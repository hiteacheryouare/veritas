//! v49. Importing a YNAB export as a new budget (D86 phase 4,
//! docs/finance/ynab-import-export.md). Everything is stateless: the shell
//! sends the files and the user's choices on every call and the core answers
//! from them. There is no budget yet, so the preview is a free function and the
//! import is a `Session` constructor.

use std::collections::HashSet;
use std::path::Path;
use std::sync::Arc;

use veritas_domain::{CoreError, NewAccountKind as CoreKind, YearMonth};
use veritas_session::ynab_import::{
	self as core, Basics, Blocker, Evidence, FindingKind, IncomeAnswer, NamedFile, PaymentChoice,
	Placement, Prepared, Source, Spec, YnabImport,
};
use veritas_session::{CancelToken as CoreCancel, Session as CoreSession, SessionOptions};

use crate::FfiError;
use crate::blocking::{CancelToken as CancelHandle, run};
use crate::budget::civil_date;
use crate::csv_imports::{CsvDateFormat, CsvRefusal, CsvTransferPair, pair_row};
use crate::records::{NewAccountKind, NumberFormat};
use crate::session::{Core, Session};
use crate::{Month, guard};
use veritas_providers::csv_import::DateProof;

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct YnabFile {
	/// As the user's file is named, or the zip's.
	pub name: String,
	pub bytes: Vec<u8>,
}

/// A category as the files name it.
#[derive(Debug, Clone, PartialEq, Eq, Hash, uniffi::Record)]
pub struct YnabSource {
	pub group: String,
	pub category: String,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct YnabAccountType {
	/// The account's name in the register file.
	pub account: String,
	pub kind: NewAccountKind,
}

/// The answer to "Which YNAB category holds your income?" (YNAB-5.2).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum YnabIncomeAnswer {
	Unanswered,
	NoneOfThese,
	Pick { source: YnabSource },
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct YnabPaymentChoice {
	pub source: YnabSource,
	/// `true` leaves the card payment category out, `false` keeps it as an expense category.
	pub not_imported: bool,
}

/// Everything the review and the import need.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct YnabRequest {
	/// The register, the plan, or a zip holding both.
	pub files: Vec<YnabFile>,
	/// The new budget's number format and currency. It decides how amounts are read (YNAB-3.1).
	pub format: NumberFormat,
	/// Chosen when the dates fit more than one order (YNAB-3.5).
	#[uniffi(default = None)]
	pub date_order: Option<CsvDateFormat>,
	/// The file's currency symbol differs from the budget's and the user accepted that.
	#[uniffi(default = false)]
	pub confirm_currency: bool,
	/// Every account needs one before the import can run (YNAB-4.2).
	#[uniffi(default = [])]
	pub account_types: Vec<YnabAccountType>,
	pub income: YnabIncomeAnswer,
	/// Overrides what the core selects for a card payment category (YNAB-5.4).
	#[uniffi(default = [])]
	pub payment: Vec<YnabPaymentChoice>,
	/// Categories the user ticked to hide (YNAB-5.3).
	#[uniffi(default = [])]
	pub hidden: Vec<YnabSource>,
	/// The created income group's name, "Income" when `nil`. A blank text blocks the import (`names`).
	#[uniffi(default = None)]
	pub income_group_name: Option<String>,
	/// The created income category's name, "Income" when `nil`. A blank text blocks the import (`names`).
	#[uniffi(default = None)]
	pub income_category_name: Option<String>,
	/// `YYYY-MM-DD`, the shell's local date.
	pub today: String,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum YnabBlocker {
	DateOrder,
	/// The file's delimiter and the budget's decimal mark disagree. The user can't confirm past it.
	DecimalMark {
		message: String,
	},
	/// Every row of the register file was refused.
	NothingReadable,
	Currency {
		file: String,
		budget: String,
		/// The sentence the user confirms (YNAB-3.1): amounts are imported as written, without conversion.
		message: String,
	},
	AccountTypes {
		accounts: Vec<String>,
	},
	Income,
	Names {
		problems: Vec<String>,
	},
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct YnabSummary {
	/// `R` of YNAB-8.3.
	pub register_records: u32,
	/// `I` of YNAB-8.3.
	pub imported: u32,
	/// `F` of YNAB-8.3.
	pub refused: u32,
	pub accounts: u32,
	pub categories: u32,
	pub money_in: i64,
	/// The size of the money that went out, so never negative.
	pub money_out: i64,
	pub first_month: Option<Month>,
	pub last_month: Option<Month>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum YnabAccountEvidence {
	/// Its name equals a card payment category that passes the structure test.
	CreditCard,
	/// A transfer with it has a category on exactly one leg.
	LooksOffBudget,
	PaymentPayee,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct YnabAccountLine {
	pub name: String,
	pub rows: u32,
	pub money_in: i64,
	/// The size of the money that went out, so never negative.
	pub money_out: i64,
	/// Rows whose category the account would lose if it were typed off budget (YNAB-4.2).
	pub rows_losing_category: u32,
	pub has_starting_row: bool,
	pub evidence: Vec<YnabAccountEvidence>,
	/// What "Accept suggested" sets: credit card, and only from evidence (YNAB-4.3).
	pub proposed: Option<NewAccountKind>,
	pub chosen: Option<NewAccountKind>,
	/// IMP-8.4's warnings for the chosen type, in its exact words. Empty until a type is chosen.
	pub warnings: Vec<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum YnabPlacement {
	/// Created as an expense category.
	Expense,
	/// Created in the income group as the user's income category.
	Income,
	/// A card payment category left out.
	NotImported,
	/// Every row is in an off-budget account and the plan doesn't list it.
	NotCreated,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct YnabCategoryLine {
	pub source: YnabSource,
	pub rows: u32,
	pub in_plan: bool,
	pub placement: YnabPlacement,
	/// Test T of YNAB-5.4 holds: the line starts as not imported.
	pub payment_structure: bool,
	/// The name equals an account's, or the group is `Credit Card Payments`: offered, not selected.
	pub payment_proposal: bool,
	pub group_is_payments: bool,
	/// No assigned money and no rows in any month (YNAB-5.3).
	pub no_activity: bool,
	pub hidden: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct YnabIncomeQuestion {
	pub candidates: Vec<YnabSource>,
	pub answer: YnabIncomeAnswer,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct YnabCreatedGroup {
	pub name: String,
	pub categories: Vec<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum YnabFindingKind {
	Activity,
	Available,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct YnabFinding {
	pub category: String,
	pub month: Month,
	pub kind: YnabFindingKind,
	pub ynab: i64,
	pub veritas: i64,
	/// Veritas's figure minus YNAB's.
	pub difference: i64,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct YnabMonthAmount {
	pub month: Month,
	pub amount: i64,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct YnabPaymentReview {
	pub category: String,
	pub months: Vec<YnabMonthAmount>,
	pub total: i64,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct YnabDateReading {
	pub format: CsvDateFormat,
	pub date: String,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct YnabDateSample {
	pub text: String,
	pub readings: Vec<YnabDateReading>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum YnabDateProof {
	Proven { format: CsvDateFormat },
	Ambiguous { formats: Vec<CsvDateFormat> },
	NoneFit,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct YnabPreview {
	/// Everything that stops the import until the user acts. Empty when it can run.
	pub blockers: Vec<YnabBlocker>,
	pub summary: YnabSummary,
	/// The loss lines in YNAB-10's order, after the plan summary.
	pub losses: Vec<String>,
	pub accounts: Vec<YnabAccountLine>,
	pub categories: Vec<YnabCategoryLine>,
	/// Set when no record matched the income category and there are categories to pick from.
	pub income_question: Option<YnabIncomeQuestion>,
	/// The groups and categories that will be created, in order, after the income group.
	pub income_group: String,
	pub income_category: Option<String>,
	pub picked_income: Option<YnabSource>,
	/// The categories made in the income group, in order: Starting Balances, the income category when there is one, and the one the user picked.
	pub income_categories: Vec<String>,
	pub groups: Vec<YnabCreatedGroup>,
	pub date_proof: YnabDateProof,
	pub date_samples: Vec<YnabDateSample>,
	pub date_order_used: Option<CsvDateFormat>,
	/// The one currency symbol the files use, when any cell has one.
	pub symbol: Option<String>,
	/// At most 20 findings (YNAB-8.4). `finding_count` is the total.
	pub findings: Vec<YnabFinding>,
	pub finding_count: u32,
	pub payment_review: Vec<YnabPaymentReview>,
	pub payment_total: i64,
	pub payment_text: Option<String>,
	/// The first few register rows that couldn't be read, by row number and reason (IMP-9 L1). `summary.refused` is the total.
	pub refused: Vec<CsvRefusal>,
}

const REFUSAL_SAMPLES: usize = 5;

fn count(value: usize) -> u32 {
	u32::try_from(value).unwrap_or(u32::MAX)
}

fn month_of(month: YearMonth) -> Month {
	Month {
		year: month.year(),
		month: month.month(),
	}
}

fn source_of(source: &YnabSource) -> Source {
	Source {
		group: source.group.clone(),
		category: source.category.clone(),
	}
}

fn ffi_source(source: &Source) -> YnabSource {
	YnabSource {
		group: source.group.clone(),
		category: source.category.clone(),
	}
}

fn core_kind(kind: NewAccountKind) -> CoreKind {
	veritas_domain::NewAccount::from(&crate::records::NewAccount {
		name: String::new(),
		kind,
		starting_balance: 0,
		loan: None,
		savings_rate: None,
	})
	.kind
}

fn ffi_kind(kind: CoreKind) -> NewAccountKind {
	[
		NewAccountKind::Checking,
		NewAccountKind::Savings,
		NewAccountKind::Cash,
		NewAccountKind::CreditCard,
		NewAccountKind::LineOfCredit,
		NewAccountKind::Investment,
		NewAccountKind::Retirement,
		NewAccountKind::Property,
		NewAccountKind::Loan,
		NewAccountKind::Mortgage,
		NewAccountKind::StudentLoan,
		NewAccountKind::AutoLoan,
		NewAccountKind::PersonalLoan,
		NewAccountKind::Vehicle,
		NewAccountKind::OtherAsset,
	]
	.into_iter()
	.find(|candidate| core_kind(*candidate) == kind)
	.unwrap_or(NewAccountKind::Checking)
}

fn spec_of(request: &YnabRequest) -> Spec {
	Spec {
		date_order: request.date_order.map(Into::into),
		confirm_currency: request.confirm_currency,
		account_types: request
			.account_types
			.iter()
			.map(|choice| (choice.account.clone(), core_kind(choice.kind)))
			.collect(),
		income: match &request.income {
			YnabIncomeAnswer::Unanswered => IncomeAnswer::Unanswered,
			YnabIncomeAnswer::NoneOfThese => IncomeAnswer::NoneOfThese,
			YnabIncomeAnswer::Pick { source } => IncomeAnswer::Pick(source_of(source)),
		},
		payment: request
			.payment
			.iter()
			.map(|choice| {
				(
					source_of(&choice.source),
					if choice.not_imported {
						PaymentChoice::NotImported
					} else {
						PaymentChoice::Keep
					},
				)
			})
			.collect(),
		hidden: request.hidden.iter().map(source_of).collect(),
		income_group_name: request.income_group_name.clone(),
		income_category_name: request.income_category_name.clone(),
	}
}

fn files_of(request: &YnabRequest) -> Vec<NamedFile> {
	request
		.files
		.iter()
		.map(|file| NamedFile {
			name: file.name.clone(),
			bytes: file.bytes.clone(),
		})
		.collect()
}

fn import_of(request: &YnabRequest, cancel: &CoreCancel) -> Result<YnabImport, CoreError> {
	Ok(YnabImport {
		files: files_of(request),
		spec: spec_of(request),
		today: civil_date(&request.today)?,
		now_ms: crate::commands::now_ms(),
		cancel: cancel.clone(),
	})
}

fn blocker_of(blocker: &Blocker) -> YnabBlocker {
	match blocker {
		Blocker::DateOrder => YnabBlocker::DateOrder,
		Blocker::DecimalMark(message) => YnabBlocker::DecimalMark {
			message: message.clone(),
		},
		Blocker::Currency { file, budget } => YnabBlocker::Currency {
			file: file.clone(),
			budget: budget.clone(),
			message: blocker.message(),
		},
		Blocker::AccountTypes { accounts } => YnabBlocker::AccountTypes {
			accounts: accounts.clone(),
		},
		Blocker::NothingReadable => YnabBlocker::NothingReadable,
		Blocker::Income => YnabBlocker::Income,
		Blocker::Names { problems } => YnabBlocker::Names {
			problems: problems.clone(),
		},
	}
}

fn preview_of(prepared: &Prepared, request: &YnabRequest) -> YnabPreview {
	let analysis = &prepared.analysis;
	let summary = &prepared.summary;
	let sources = &analysis.sources;
	let accounts = analysis
		.accounts
		.iter()
		.map(|account| YnabAccountLine {
			name: account.name.clone(),
			rows: count(account.rows),
			money_in: account.money_in,
			money_out: account.money_out,
			rows_losing_category: count(account.loses_category),
			has_starting_row: account.starting_row,
			evidence: account
				.evidence
				.iter()
				.map(|evidence| match evidence {
					Evidence::CreditCard => YnabAccountEvidence::CreditCard,
					Evidence::LooksOffBudget => YnabAccountEvidence::LooksOffBudget,
					Evidence::PaymentPayee => YnabAccountEvidence::PaymentPayee,
				})
				.collect(),
			proposed: account
				.evidence
				.contains(&Evidence::CreditCard)
				.then_some(NewAccountKind::CreditCard),
			chosen: account.kind.map(ffi_kind),
			warnings: account
				.kind
				.map(veritas_session::import::warnings_for_kind)
				.unwrap_or_default()
				.into_iter()
				.map(str::to_owned)
				.collect(),
		})
		.collect();
	let hidden: HashSet<&YnabSource> = request.hidden.iter().collect();
	let no_activity: HashSet<usize> = analysis.no_activity.iter().copied().collect();
	let categories = sources
		.iter()
		.enumerate()
		.map(|(at, info)| {
			let line = ffi_source(&info.source);
			YnabCategoryLine {
				rows: count(info.rows),
				in_plan: info.in_plan,
				placement: match info.placement {
					Placement::Expense => YnabPlacement::Expense,
					Placement::Picked => YnabPlacement::Income,
					Placement::NotImported => YnabPlacement::NotImported,
					Placement::NotCreated => YnabPlacement::NotCreated,
				},
				payment_structure: info.evidence.structural,
				payment_proposal: info.evidence.proposal,
				group_is_payments: info.evidence.group_text,
				no_activity: no_activity.contains(&at),
				hidden: hidden.contains(&line),
				source: line,
			}
		})
		.collect();
	let income_question = (!analysis.income.candidates.is_empty()).then(|| YnabIncomeQuestion {
		candidates: analysis
			.income
			.candidates
			.iter()
			.map(|at| ffi_source(&sources[*at].source))
			.collect(),
		answer: match analysis.income.answered {
			None => YnabIncomeAnswer::Unanswered,
			Some(None) => YnabIncomeAnswer::NoneOfThese,
			Some(Some(at)) => YnabIncomeAnswer::Pick {
				source: ffi_source(&sources[at].source),
			},
		},
	});
	let dates = &analysis.read.dates;
	YnabPreview {
		blockers: prepared.blockers.iter().map(blocker_of).collect(),
		summary: YnabSummary {
			register_records: count(summary.register_records),
			imported: count(summary.imported),
			refused: count(summary.refused),
			accounts: count(summary.accounts),
			categories: count(summary.categories),
			money_in: summary.money_in,
			money_out: summary.money_out,
			first_month: analysis.first_month.map(month_of),
			last_month: analysis.last_month.map(month_of),
		},
		losses: prepared
			.losses
			.iter()
			.map(|line| line.message.clone())
			.collect(),
		accounts,
		categories,
		income_question,
		income_group: prepared.layout.income_group.clone(),
		income_category: prepared.layout.income_category.clone(),
		income_categories: prepared.layout.income_categories(analysis),
		picked_income: prepared
			.layout
			.picked
			.map(|at| ffi_source(&sources[at].source)),
		groups: prepared
			.layout
			.groups
			.iter()
			.map(|group| YnabCreatedGroup {
				name: group.name.clone(),
				categories: group
					.categories
					.iter()
					.map(|at| sources[*at].source.category.clone())
					.collect(),
			})
			.collect(),
		date_proof: match &dates.proof {
			DateProof::Proven(format) => YnabDateProof::Proven {
				format: (*format).into(),
			},
			DateProof::Ambiguous(formats) => YnabDateProof::Ambiguous {
				formats: formats.iter().map(|format| (*format).into()).collect(),
			},
			DateProof::NoneFit => YnabDateProof::NoneFit,
		},
		date_samples: dates
			.samples
			.iter()
			.map(|sample| YnabDateSample {
				text: sample.text.clone(),
				readings: sample
					.readings
					.iter()
					.map(|(format, date)| YnabDateReading {
						format: (*format).into(),
						date: date.to_string(),
					})
					.collect(),
			})
			.collect(),
		date_order_used: dates.used.map(Into::into),
		symbol: analysis.read.symbol.clone(),
		findings: prepared
			.findings
			.iter()
			.map(|finding| YnabFinding {
				category: finding.category.clone(),
				month: month_of(finding.month),
				kind: match finding.kind {
					FindingKind::Activity => YnabFindingKind::Activity,
					FindingKind::Available => YnabFindingKind::Available,
				},
				ynab: finding.ynab,
				veritas: finding.veritas,
				difference: finding.difference(),
			})
			.collect(),
		finding_count: count(prepared.finding_count),
		payment_review: prepared
			.payment_review
			.iter()
			.map(|review| YnabPaymentReview {
				category: review.category.clone(),
				months: review
					.months
					.iter()
					.map(|(month, amount)| YnabMonthAmount {
						month: month_of(*month),
						amount: *amount,
					})
					.collect(),
				total: review.total,
			})
			.collect(),
		payment_total: prepared.payment_total,
		payment_text: prepared.payment_text.clone(),
		refused: analysis
			.read
			.refused
			.iter()
			.take(REFUSAL_SAMPLES)
			.map(|refusal| CsvRefusal {
				number: count(refusal.number),
				reason: refusal.reason.clone(),
			})
			.collect(),
	}
}

fn preview(request: &YnabRequest, cancel: &CoreCancel) -> Result<YnabPreview, FfiError> {
	if cancel.is_cancelled() {
		return Err(FfiError::Cancelled);
	}
	guard(|| {
		let basics = Basics::from_format(&veritas_domain::NumberFormat::from(&request.format));
		let prepared = core::prepare(
			&files_of(request),
			&spec_of(request),
			&basics,
			civil_date(&request.today)?,
			cancel,
		)?;
		if cancel.is_cancelled() {
			return Err(CoreError::Cancelled);
		}
		Ok(preview_of(&prepared, request))
	})
}

/// v49. What importing a YNAB export would do, under the user's choices so
/// far: blockers, the plan summary, the loss lines, one line per account and
/// category with the core's proposals, the income question and the checks of
/// YNAB-8. Writes nothing, and needs no budget.
#[uniffi::export]
pub async fn ynab_preview(
	request: YnabRequest,
	cancel: Arc<CancelHandle>,
) -> Result<YnabPreview, FfiError> {
	run(&cancel, move |cancel| preview(&request, cancel)).await
}

impl Core<crate::session::NativeStore> {
	pub(crate) fn create_ynab_budget(
		name: &str,
		directory: &str,
		request: &YnabRequest,
		cancel: &CoreCancel,
	) -> Result<Self, FfiError> {
		guard(|| {
			CoreSession::create_ynab_budget_until(
				Path::new(directory),
				name,
				&veritas_domain::NumberFormat::from(&request.format),
				&import_of(request, cancel)?,
				SessionOptions::default(),
				cancel,
			)
		})
		.map(Core::new)
	}
}

impl<B: veritas_session::Backend> Core<B> {
	pub(crate) fn ynab_transfer_pairs(&self) -> Result<Vec<CsvTransferPair>, FfiError> {
		self.call(|session| {
			let data = session.data()?;
			core::transfer_pairs(data, session.today())?
				.into_iter()
				.map(|pair| {
					let amount = data
						.transactions
						.get(&pair.first)
						.map_or(0, |row| row.amount.minor().abs());
					Ok(CsvTransferPair {
						first: pair_row(data, &pair.first)?,
						second: pair_row(data, &pair.second)?,
						amount,
						message: pair.message,
						marked: pair.marked,
					})
				})
				.collect()
		})
	}
}

#[uniffi::export]
impl Session {
	/// v49. Makes a new budget in `directory`, which must not exist yet, from a
	/// YNAB export, and opens it. Everything is checked before the folder is
	/// made: a request with a blocker, or a refused file, is `Invalid` and
	/// leaves nothing behind. The import is one undo step, "Import
	/// from YNAB". v51: it also writes `migration.offered = 0` outside undo,
	/// so the upgrade offer is due (MIG-1.1).
	#[uniffi::constructor]
	pub async fn create_ynab_budget(
		name: String,
		directory: String,
		request: YnabRequest,
		cancel: Arc<CancelHandle>,
	) -> Result<Arc<Session>, FfiError> {
		run(&cancel, move |cancel| {
			Core::create_ynab_budget(&name, &directory, &request, cancel)
		})
		.await
		.map(Session::wrap)
	}

	/// v49, YNAB-7.4. After the import: legs of transfers that couldn't be
	/// paired and sit within a few days of exactly one partner, by structure
	/// only. `Command.makeTransfers` links the ones the user ticks.
	pub fn ynab_transfer_pairs(&self) -> Result<Vec<CsvTransferPair>, FfiError> {
		self.core.ynab_transfer_pairs()
	}
}
