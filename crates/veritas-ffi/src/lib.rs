//! The only surface the apps see: commands, queries and the change-event stream, exported through UniFFI.

mod account_type;
mod accounts;
mod ai_snapshot;
mod bill_editor;
mod bill_tools;
mod bills;
mod bills_calendar;
#[cfg(test)]
mod bills_filing_tests;
mod bills_page;
mod blocking;
mod bridge;
mod budget;
mod budget_age;
mod closing;
mod commands;
mod csv_imports;
mod custom_reports;
mod dashboards;
mod documents;
mod forecast;
mod from_actual;
mod goals;
mod identity;
mod imports;
mod interest;
mod migration;
mod money;
mod monte_carlo;
mod off_budget_flip;
mod own_cards;
mod packets;
mod paycheck_bill;
mod proposals;
mod records;
mod reports;
mod rules;
mod session;
mod statements;
#[cfg(test)]
mod tag_tests;
mod tax_setup;
#[cfg(test)]
mod test_support;
mod to_budget;
mod undo;
mod valuations;
mod wallet;
mod withholding;
mod wrapped;
mod ynab_imports;

use std::panic::{AssertUnwindSafe, catch_unwind};

use veritas_domain::{CoreError, YearMonth};

pub use account_type::{
	AccountLabelChoice, AccountType, AccountTypeInfo, MigrationAccount, MovedIntoLine,
	PendingAccountType,
};
pub use accounts::{
	AccountDetail, AccountGroupDetail, AccountList, ClearedStatus, PayeeDetail, PayeeMemory,
	Reconciliation, RegisterFilter, RegisterLine, RegisterPage, RegisterRow, RegisterScope,
	RegisterSort, RegisterSortKey, RegisterTotals, SplitLineDraft, TransactionDraft,
};
pub use ai_snapshot::{
	AiSnapshotAmounts, AiSnapshotExport, AiSnapshotOptions, MAX_TRANSACTION_MONTHS,
	MAX_TRANSACTIONS, ai_snapshot_defaults,
};
pub use bill_editor::{
	BillEnvelopes, BillForm, BillHappens, BillNextSplit, BillParties, BillParty, BillSplitOffer,
	switch_bill,
};
pub use bill_tools::{
	BillInterestTwice, BillLine, BillLineChange, BillLoan, BillPaidDate, BillPayment,
	BillPaymentLine, BillPaymentPreview, BillRest, BillWait, ImportBillOffer, LoanPaymentPart,
	MoneyPurpose, PrincipalFunding, TowardBill, TransferQuestion, change_bill_line,
};
pub use bills::{
	BillAccountProblem, BillAmount, BillAmountKind, BillCustomPart, BillDate, BillDetail,
	BillDraft, BillExtras, BillFiling, BillFinish, BillFrequency, BillIconPick, BillPicture,
	BillReadOnlyReason, BillRepeat, BillRepeatEnd, BillRepeatPattern, BillState, BillStatus,
	BillSummary, BillWeekday, BillWeekend, UpcomingBill, bill_extra_warning, preview_bill_dates,
};
pub use bills_calendar::{BillsCalendar, CalendarDay, CalendarEntry, CalendarState};
pub use bills_page::{
	AutomationsOverview, BillCard, BillFigure, BillFlow, BillPartPaid, BillsOverview, PaidBillCard,
	ScheduledPaid, ScheduledPart,
};
pub use blocking::CancelToken;
pub use bridge::{
	BridgeAccessEntry, BridgePresence, bridge_access, bridge_config_snippet, hold_bridge_presence,
	remove_bridge_folder, remove_bridge_view,
};
pub use budget::{BudgetMonth, EnvelopeGroup, EnvelopeRow, MoneyTone};
pub use closing::{
	ArchivedBalance, BudgetPlace, ClosePreview, CoverPreview, FilingItem, LaterShortfall,
	PlaceChange, SplitDraft, SplitPreview, SplitRow, SplitRowPreview, split_evenly,
};
pub use commands::{Command, EnvelopeChange};
pub use csv_imports::{
	CsvAccountChoice, CsvAccountLine, CsvAccountProposal, CsvBalance, CsvCategoryChoice,
	CsvCategoryEntry, CsvCategoryLine, CsvCategoryProposal, CsvDateFormat, CsvDatePreview,
	CsvDateProof, CsvDateReading, CsvDateSample, CsvDecimalMark, CsvDelimiter, CsvExpectedMismatch,
	CsvGroupChoice, CsvImportPreview, CsvImportRequest, CsvMapperRequest, CsvMapperView,
	CsvMapping, CsvNotice, CsvPairRow, CsvPairsRequest, CsvPreset, CsvPreviewRow, CsvProblem,
	CsvProposal, CsvRefusal, CsvRole, CsvSampleRow, CsvSaveMappingRequest, CsvSavedMapping,
	CsvSavedRef, CsvSummary, CsvTagSample, CsvTagSeparator, CsvTransferPair, TransferPairIds,
};
pub use custom_reports::{
	CustomReportBalances, CustomReportCell, CustomReportData, CustomReportGroup,
	CustomReportInterval, CustomReportItem, CustomReportSettings, CustomReportView,
	ReportBalanceKind, ReportGrouping, ReportIntervalUnit, ReportSortOrder, StackedAmount,
	UncategorizedKind,
};
pub use dashboards::{
	AgeGranularity, AgePoint, AgeTrend, BudgetAnalysisPoint, CalendarCardMonth, CalendarDayCell,
	CardFilters, CrossoverCardPoint, DashboardPage, DashboardWidget, ForecastCardContributor,
	ForecastCardContributorRest, ForecastCardContributorSide, ForecastCardContributors,
	ForecastCardGranularity, ForecastCardLine, ForecastCardPoint, ForecastCardSource,
	ForecastLineConfig, FormulaError, FormulaErrorKind, FormulaFontSize, FormulaValue,
	MonteCarloCardPoint, MonteCarloLumpSum, MonteCarloLumpSumWarning, MonteCarloPotChoice,
	MonteCarloSettings, NetWorthCardInterval, NetWorthCardPoint, NetWorthCardSeries,
	SankeyCardColor, SankeyCardLink, SankeyCardMode, SankeyCardNode, SankeyFolded, SankeyLabel,
	SpendingAverage, SpendingCardDay, SpendingCardMode, SpendingSettings, WidgetConfig,
	WidgetControls, WidgetRange, WidgetTimeFrame, WidgetView, monte_carlo_lump_sum_warning,
};
pub use documents::{
	DocumentCheck, DocumentHeader, document_transaction_count, read_document_header,
	set_aside_document,
};
pub use forecast::{
	FlowCertainty, Forecast, ForecastAccount, ForecastBandMethod, ForecastBaseline,
	ForecastCategory, ForecastFlow, ForecastFlowKind, ForecastHorizon, ForecastMonth,
	ForecastProjection, ForecastShortfall, GoalEtaItem, GoalEtaStatus, IncomeChangeAmount,
	LoanCountedTwice, LoanForecast, ScenarioCadence, ScenarioChange, ScenarioEventItem,
	ScenarioSummary, UnforecastItem,
};
pub use from_actual::{ActualEdit, ActualExportOptions, ActualExportReview};
pub use goals::{GoalList, GoalPace, GoalState, GoalSummary, MonthAmount};
pub use identity::{
	AccountIdentityPick, AccountIdentityShown, AccountIdentityView, BankLogoKind, BankLogoView,
	CategoryEmojiPick, CategoryEmojiSource, CategoryEmojiView, account_monogram, icon_names,
	search_bank_logos_by_name, suggested_category_emoji,
};
pub use imports::{
	ExportedFile, ImportChoice, ImportCurrencyMismatch, ImportDateOrder, ImportDuplicateKind,
	ImportExistingRow, ImportHoldReason, ImportInterest, ImportInterestFigure, ImportLedgerBalance,
	ImportPreview, ImportPreviewRow, ImportRequest, ImportRowAction, ImportRowStatus,
	ImportStatement, ImportStatementValue, ImportValue,
};
pub use interest::{
	AccountInterest, AccountInterestWaiting, AccountRateAnswer, FoundInterestRate, InterestAdded,
	InterestAnswer, InterestArrives, InterestBalance, InterestBasis, InterestCandidate,
	InterestChange, InterestChanges, InterestCommand, InterestComparison, InterestCompounds,
	InterestCountedElsewhere, InterestDays, InterestEntry, InterestFigure, InterestFinding,
	InterestHidden, InterestHiddenRevisions, InterestHome, InterestKept, InterestKeptReason,
	InterestMayBePaid, InterestOverview, InterestPayment, InterestPosting, InterestPreview,
	InterestRate, InterestRateDays, InterestRateDraft, InterestRateText, InterestRateUsed,
	InterestRates, InterestReading, InterestRevision, InterestToPrincipal, LoanBillSwitch,
	LoanChargedOnAdded, LoanDetails, LoanDetailsBill, LoanDetailsForm, LoanDetailsPreview,
	LoanInterest, LoanInterestMethod, LoanInterestToAdd, LoanNotPaying, LoanPaying, LoanQuestion,
	LoanRateAnswer, LoanRateCheck, LoanStretch, LoanStretchOverlap, LoanStretchReason,
	LoanUnpaidInBalance, LoanUnpaidShort, LoanWholePayment, SavingsInterest, SavingsInterestForm,
	SavingsPosting, interest_rate_apy, interest_rate_text, loan_rate_needs_confirming,
	read_interest_rate, read_loan_rate,
};
pub use migration::{
	AppliedMigration, EnvelopeOffer, GoalOffer, GoalOfferSource, GoalRequest, MigrationConfidence,
	MigrationConversion, MigrationEdits, MigrationEffect, MigrationFigure, MigrationGoalPreview,
	MigrationItem, MigrationKindChange, MigrationProposal, MigrationRevert, MigrationSelection,
	MigrationSignal, MigrationSuggestion,
};
pub use money::{
	BalanceAfter, BalanceChange, BalanceHistory, BalancePoint, CategoryKind, DebtChange, DebtWay,
	HiddenCategoryMatch, KindCategoryPlan, KindTarget, LaterInterest, LoanInterestBlank,
	LoanInterestTwice, LoanPaymentDefaults, LoanPaymentDraft, LoanPaymentDue, LoanPaymentPreview,
	LoanPaymentProblem, LoanSide, LoanSideChoice, LoanSideQuestion, LoanTerms, NoteSegment,
	TagCompletion, TagEdit, TagSummary, TransferPreview, apply_tag_completion, evaluate_rate,
	parse_notes,
};
pub use monte_carlo::{
	MonteCarloAllocation, MonteCarloBound, MonteCarloCashflow, MonteCarloCashflowGroup,
	MonteCarloCashflowGroupKind, MonteCarloCashflowPoint, MonteCarloDepletionBin,
	MonteCarloFactorRule, MonteCarloFanLine, MonteCarloFanPoint, MonteCarloFanView,
	MonteCarloPotBalancesPoint, MonteCarloReport, MonteCarloReturnModel, MonteCarloRuleAction,
	MonteCarloRuleExplanation, MonteCarloRuleSettings, MonteCarloRun, MonteCarloRunSummary,
	MonteCarloSeries, MonteCarloSeriesColor, MonteCarloSeriesKind, MonteCarloWeights,
	MonteCarloYear,
};
pub use off_budget_flip::{
	FlipOutcome, FlipReport, OffBudgetFlipChange, OffBudgetFlipEffect, OffBudgetFlipPreview,
};
pub use own_cards::{
	BillsMonthCard, CardAccount, CardChange, CardDates, CardEnvelope, CardFigure, CardLine,
	CardLoan, CardPeriod, CardUncounted, DebtPaydownCard, EnvelopeSorting, GoalsProgressCard,
	MoneyWentCard, NetProfitCard,
};
pub use packets::{
	PacketStatement, StatementPackets, StoredNote, StoredPacket, StoredPage, StoredPageContent,
	YearPacket,
};
pub use paycheck_bill::{DepositCadence, PaycheckDates, paycheck_dates};
pub use proposals::{
	BridgeIngest, ProposalApproval, ProposalCard, ProposalCardStatus, ProposalChangeState,
	ProposalChoice, ProposalDetail, ProposalFigure, ProposalGroup, ProposalGroupApproval,
	ProposalImported, ProposalPick, ProposalRefKind, ProposalSource, ProposalSummary,
	ProposalToBudget, ProposalTransaction, ProposalUnresolved, ProposalValue,
	proposal_instructions,
};
pub use records::{
	AccountGroup, AccountGroupSummary, AccountSummary, AuditCheck, AuditFinding, BackupInfo,
	CategoryHistory, Change, Currency, EntityKind, EntityRef, InterestProblem, NewAccount,
	NewAccountKind, NewBudgetOptions, NumberFormat, NumberStyle, Overview, Retention, SessionState,
	SnapshotInfo, SnapshotKind,
};
pub use reports::{
	AccountTotals, BalanceSheet, CashFlowColumn, DrillCategory, EquityLine, NetProfitColumn,
	NetProfitLine, NetProfitReport, NetWorthMonth, OwnersEquity, ReportCategory, ReportDrill,
	ReportLabels, ReportLine, ReportSection, ReportTransaction, SankeyFlow, SankeyNode,
	SankeyNodeKey, SankeyNodeKind, SankeyReport, SheetAccount, SheetSection, TaxBucket,
	TaxBucketTotal, TaxDetailRow, TaxSummary,
};
pub use rules::{
	RuleAccess, RuleAction, RuleActionFieldChoice, RuleActionOp, RuleActionOpChoice,
	RuleChangedField, RuleChoices, RuleCondition, RuleConditionChoice, RuleConditionOp,
	RuleConditionsOp, RuleDraft, RuleField, RuleFieldChange, RuleMatch, RuleOpChoice, RuleSentence,
	RuleSource, RuleSplitLine, RuleStage, RuleValue, RuleValueKind, rule_choices,
};
pub use session::{ChangeListener, Maintained, Session, TimeZoneOffset};
pub use statements::{IncomeStatement, StatementEntity, StatementGroup};
pub use tax_setup::{
	TaxBucketChange, TaxCategoryBucket, TaxSetup, TaxTagChange, TaxTagMapping, TaxTagMeaning,
};
pub use to_budget::{
	HoldPreview, ToBudgetActions, ToBudgetBlock, ToBudgetFill, ToBudgetFillReason, ToBudgetHold,
	ToBudgetPlanView, ToBudgetSkip, ToBudgetSkipReason, ToBudgetState,
};
pub use valuations::{
	AccountValue, AssetStatementValue, AssetValue, AssetValueDelete, AssetValueNotes,
	AssetValuePreview, AssetValueStatus, ValueBelowZero, ValueCadence, ValueSource,
};
pub use wallet::{
	CardChoices, CardDetailEdit, CardDetailField, CardDetails, CardDetailsError, CardEdit,
	CardEffect, CardEffects, CardExpiryState, CardFee, CardKind, CardLoad, CardLoadSource,
	CardLook, CardPayee, CardPreview, CardPrint, CardPurchase, CardPutAway, CardReload,
	CardSetAside, GiftCardsEnvelope, MovedTo, NewCard, PaidAnotherWay, RemovedFace,
	SavedCardDetail, ToBudgetShort, WalletCard, WalletCardAccount, WalletCommand, WalletEnvelope,
	WalletPage, WrittenRow,
};
pub use withholding::{WithholdingOffer, WithholdingRow};
pub use wrapped::{
	WrappedCategory, WrappedFact, WrappedGroup, WrappedMeasure, WrappedMonth, WrappedMonthEnd,
	WrappedNoSpend, WrappedPayee, WrappedPriorYear, WrappedReachedGoal, WrappedReport,
	WrappedShares, WrappedStreak, YearChange,
};
pub use ynab_imports::{
	YnabAccountEvidence, YnabAccountLine, YnabAccountType, YnabBlocker, YnabCategoryLine,
	YnabCreatedGroup, YnabDateProof, YnabDateReading, YnabDateSample, YnabFile, YnabFinding,
	YnabFindingKind, YnabIncomeAnswer, YnabIncomeQuestion, YnabMonthAmount, YnabPaymentChoice,
	YnabPaymentReview, YnabPlacement, YnabPreview, YnabRequest, YnabSource, YnabSummary,
	ynab_preview,
};

uniffi::setup_scaffolding!();

/// contracts/errors.md maps each variant to what the apps show.
#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum FfiError {
	#[error("{entity} {id} doesn't exist")]
	NotFound { entity: String, id: String },
	#[error("{message}")]
	Invalid { message: String },
	#[error("read-only: {reason:?}")]
	ReadOnly { reason: ReadOnlyKind },
	#[error("open it in Actual {required} or newer first")]
	UpgradeInActualFirst { required: String },
	#[error("integrity audit found {violations} problems")]
	AuditFailed { violations: u64 },
	#[error("{message}")]
	NotAnActualBudget { message: String },
	#[error("{message}")]
	Storage { message: String },
	#[error("{message}")]
	Io { message: String },
	#[error("the amount is too large")]
	Overflow,
	#[error("cancelled")]
	Cancelled,
	#[error("{message}")]
	Internal { message: String },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ReadOnlyKind {
	NewerActualVersion,
	TrackingBudget,
	OpenElsewhere,
	OpenOnAnotherMac,
	AuditFailed,
	NewerVeritasSchema,
}

impl From<CoreError> for FfiError {
	fn from(error: CoreError) -> Self {
		match error {
			CoreError::NotFound { entity, id } => FfiError::NotFound {
				entity: entity.to_owned(),
				id,
			},
			CoreError::Invalid(message) => FfiError::Invalid { message },
			CoreError::ReadOnly(reason) => FfiError::ReadOnly {
				reason: reason.into(),
			},
			CoreError::UpgradeInActualFirst { required } => {
				FfiError::UpgradeInActualFirst { required }
			}
			CoreError::AuditFailed { violations } => FfiError::AuditFailed {
				violations: violations as u64,
			},
			CoreError::NotAnActualBudget(message) => FfiError::NotAnActualBudget { message },
			CoreError::Storage(message) => FfiError::Storage { message },
			CoreError::Io(message) => FfiError::Io { message },
			CoreError::Overflow => FfiError::Overflow,
			CoreError::Cancelled => FfiError::Cancelled,
			CoreError::Internal(message) => FfiError::Internal { message },
		}
	}
}

/// Every export runs through here, so a bug in the core becomes an
/// `Internal` error the app can show instead of a crash (R-REL-7).
pub(crate) fn guard<T>(call: impl FnOnce() -> Result<T, CoreError>) -> Result<T, FfiError> {
	match catch_unwind(AssertUnwindSafe(call)) {
		Ok(result) => result.map_err(FfiError::from),
		Err(payload) => {
			let detail = payload
				.downcast_ref::<&str>()
				.map(|text| (*text).to_owned())
				.or_else(|| payload.downcast_ref::<String>().cloned())
				.unwrap_or_else(|| "unknown panic".to_owned());
			Err(FfiError::Internal {
				message: format!("the core hit a bug: {detail}"),
			})
		}
	}
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct Month {
	pub year: i32,
	pub month: u32,
}

#[uniffi::export]
pub fn core_version() -> Result<String, FfiError> {
	guard(|| Ok(env!("CARGO_PKG_VERSION").to_owned()))
}

/// Actual's currencies, in its order, for setup's currency picker.
#[uniffi::export]
pub fn currencies() -> Result<Vec<Currency>, FfiError> {
	guard(|| {
		Ok(veritas_domain::CURRENCIES
			.iter()
			.map(Currency::from)
			.collect())
	})
}

/// The text a register amount field shows when it opens (R-BUD-3): grouping
/// separators, no currency symbol, a hyphen for negatives, so typing `+12.34`
/// after it adds to the value. With `hide_decimals` a whole amount drops its
/// `.00`, and cents that aren't zero stay, as Actual's register keeps them
/// (`integerToCurrencyWithDecimal`), so reopening never rounds a value away.
#[uniffi::export(default(hide_decimals = false))]
pub fn amount_edit_text(
	amount: i64,
	style: NumberStyle,
	hide_decimals: bool,
) -> Result<String, FfiError> {
	guard(|| {
		Ok(veritas_engine::register_edit_text(
			veritas_domain::Money::from_minor(amount),
			engine_format(style),
			hide_decimals,
		))
	})
}

/// What a budget cell, hold or goal amount field shows when it opens:
/// Actual's budget `forEdit` (CLS-12.17). The stored amount over 100 with
/// the places of `currency` (an ISO code, 2 when unset or unlisted), a
/// stored fraction always with both decimals, and with `hide_decimals` no
/// decimals at all. Commit an untouched field as the stored integer, never
/// by reading this text back (CLS-12.17).
#[uniffi::export(default(hide_decimals = false))]
pub fn budget_amount_edit_text(
	amount: i64,
	style: NumberStyle,
	currency: Option<String>,
	hide_decimals: bool,
) -> Result<String, FfiError> {
	guard(|| {
		let places = currency
			.as_deref()
			.and_then(veritas_domain::currency)
			.map_or(2, |currency| currency.decimal_places);
		Ok(veritas_engine::budget_edit_text(
			veritas_domain::Money::from_minor(amount),
			engine_format(style),
			hide_decimals,
			places,
		))
	})
}

/// Actual's single-operator rule, for every keystroke in an amount field: when
/// the whole text is one operator typed over the selected value, it becomes
/// `original` followed by that operator, so `+40` adds 40.
#[uniffi::export]
pub fn amount_field_text(original: String, typed: String) -> Result<String, FfiError> {
	guard(|| Ok(veritas_engine::single_operator_rule(&original, &typed)))
}

/// Evaluates what was typed in any amount field, arithmetic included
/// (R-BUD-3): `12.50+3` is 1550 cents, stored at 2 implied decimals in every
/// currency, so yen `1500` is 150000 (CLS-12.17). `style` decides which
/// separator is the decimal point. Only a clean number or a formula that
/// evaluates is read: `1,500.50` and `¥ 3000` are, while `1/0`, `(5`, `5+`,
/// `1.5.5` and `12abc` come back as `Invalid` with a message to show beside
/// the field, and the field keeps its old value (FIN-7, D37). Unlike Actual
/// 26.12 the digits are never read on their own.
#[uniffi::export]
pub fn evaluate_amount(text: String, style: NumberStyle) -> Result<i64, FfiError> {
	use veritas_engine::commit_amount;
	guard(|| {
		let edit = commit_amount(veritas_domain::Money::ZERO, &text, engine_format(style));
		match edit.rejection {
			None => Ok(edit.amount.minor()),
			Some(rejection) => Err(rejected(rejection)),
		}
	})
}

/// v31, FIN-7: why `evaluateAmount` refused `text`, when the core can say
/// more than "not an amount": text that reads in another number format,
/// such as `1,500.50` in a dot-comma budget, gives "This budget writes
/// amounts like 1.234,56." `nil` otherwise.
#[uniffi::export]
pub fn amount_format_hint(text: String, style: NumberStyle) -> Result<Option<String>, FfiError> {
	guard(|| {
		Ok(veritas_engine::other_format_hint(
			&text,
			engine_format(style),
		))
	})
}

fn engine_format(style: NumberStyle) -> veritas_engine::NumberFormat {
	veritas_engine::NumberFormat::from_preference(
		veritas_domain::NumberStyle::from(style).actual_value(),
	)
}

fn rejected(rejection: veritas_engine::Rejection) -> CoreError {
	use veritas_engine::Rejection;
	match rejection {
		Rejection::Empty => CoreError::Invalid("Enter an amount.".to_owned()),
		Rejection::NotAnAmount => {
			CoreError::Invalid("That isn't an amount. Use numbers and + - * /.".to_owned())
		}
		Rejection::NotFinite => CoreError::Invalid(
			"That doesn't work out to an amount. Check for a division by zero.".to_owned(),
		),
		Rejection::TooLarge => CoreError::Overflow,
	}
}

#[uniffi::export]
pub fn parse_month(text: String) -> Result<Month, FfiError> {
	guard(|| {
		YearMonth::parse(&text).map(|month| Month {
			year: month.year(),
			month: month.month(),
		})
	})
}

#[cfg(test)]
mod tests {
	use super::*;

	#[test]
	fn a_panic_inside_the_core_becomes_an_internal_error() {
		let result: Result<(), FfiError> = guard(|| panic!("index out of bounds"));
		match result {
			Err(FfiError::Internal { message }) => assert!(message.contains("index out of bounds")),
			other => panic!("expected an internal error, got {other:?}"),
		}
	}

	#[test]
	fn the_currency_list_is_actuals() {
		let all = currencies().unwrap();
		assert_eq!(all.len(), 55);
		let usd = all.iter().find(|currency| currency.code == "USD").unwrap();
		assert_eq!((usd.symbol.as_str(), usd.decimal_places), ("$", 2));
		assert!(usd.symbol_first);
		let rupee = all.iter().find(|currency| currency.code == "INR").unwrap();
		assert_eq!(rupee.number_format, NumberStyle::CommaDotIn);
	}

	#[test]
	fn amount_fields_evaluate_arithmetic_like_actual() {
		// R-BUD-3
		let evaluate = |text: &str, style| evaluate_amount(text.to_owned(), style);
		assert_eq!(evaluate("12.50+3", NumberStyle::CommaDot).unwrap(), 1_550);
		assert_eq!(evaluate("1,234.5", NumberStyle::CommaDot).unwrap(), 123_450);
		assert_eq!(evaluate("1.234,5", NumberStyle::DotComma).unwrap(), 123_450);
		assert_eq!(evaluate("-20*3", NumberStyle::CommaDot).unwrap(), -6_000);
		for bad in ["", "   ", "abc", "1/0"] {
			assert!(
				matches!(
					evaluate(bad, NumberStyle::CommaDot),
					Err(FfiError::Invalid { .. })
				),
				"{bad:?}"
			);
		}
		assert!(matches!(
			evaluate("99999999999999999999", NumberStyle::CommaDot),
			Err(FfiError::Overflow)
		));
	}

	#[test]
	fn budget_amounts_are_read_at_two_places_in_every_currency() {
		// CLS-12.17, CLS-12.21 item 3: yen 1500 is 150000.
		let evaluate = |text: &str| evaluate_amount(text.to_owned(), NumberStyle::CommaDot);
		assert_eq!(evaluate("1500").unwrap(), 150_000);
		assert_eq!(evaluate("1500.5").unwrap(), 150_050);
		assert_eq!(evaluate("0.004").unwrap(), 0);
		assert_eq!(evaluate("1.005").unwrap(), 100, "1.005 * 100 is 100.4999…");
		assert_eq!(evaluate("-0.005").unwrap(), 0, "Math.round(-0.5) is -0");
		assert_eq!(evaluate("12.50+3").unwrap(), 1_550);
		assert_eq!(evaluate("¥5,000").unwrap(), 500_000);
		assert_eq!(evaluate("1,500.50").unwrap(), 150_050);
		assert_eq!(evaluate("¥ 3000").unwrap(), 300_000);
		assert_eq!(evaluate("\u{200E}40").unwrap(), 4_000);
		assert_eq!(
			evaluate_amount("1.234,5".to_owned(), NumberStyle::DotComma).unwrap(),
			123_450
		);
		// FIN-7 (Ryan): never the digits Actual 26.12 falls back to.
		for bad in [
			"", "  ", "abc", "¥", "1/0", "-1/0", "0/0", "10^400", "(5", "5+", "5)", "5++5",
			"1.5.5", "12abc", "5000 JPY",
		] {
			assert!(
				matches!(evaluate(bad), Err(FfiError::Invalid { .. })),
				"{bad:?}"
			);
		}
		assert!(matches!(
			evaluate("99999999999999999"),
			Err(FfiError::Overflow)
		));
	}

	#[test]
	fn a_budget_amount_round_trips_through_its_edit_text() {
		// CLS-12.17: open the field, commit it unchanged, get the same integer back.
		for (amount, currency, style, shown) in [
			(500_000, Some("JPY"), NumberStyle::CommaDot, "5,000"),
			(150_050, Some("JPY"), NumberStyle::CommaDot, "1,500.50"),
			(
				-123_456_700,
				Some("JPY"),
				NumberStyle::DotComma,
				"-1.234.567",
			),
			(123_450, None, NumberStyle::SpaceComma, "1\u{202f}234,50"),
			(123_400, Some("XYZ"), NumberStyle::CommaDot, "1,234.00"),
		] {
			let text =
				budget_amount_edit_text(amount, style, currency.map(str::to_owned), false).unwrap();
			assert_eq!(text, shown);
			assert_eq!(evaluate_amount(text, style).unwrap(), amount);
		}
	}

	#[test]
	fn a_budget_that_hides_decimals_opens_fields_without_them() {
		// Budget cells follow Actual's forEdit: no fraction, rounded half away
		// from zero. The register drops only a fraction of .00, as Actual's
		// integerToCurrencyWithDecimal does, so cents are never rounded away.
		let budget = |amount, currency: &str| {
			budget_amount_edit_text(
				amount,
				NumberStyle::CommaDot,
				Some(currency.to_owned()),
				true,
			)
			.unwrap()
		};
		assert_eq!(budget(123_450, "USD"), "1,235");
		assert_eq!(budget(-123_449, "USD"), "-1,234");
		assert_eq!(budget(500_000, "JPY"), "5,000");
		assert_eq!(budget(150_050, "JPY"), "1,501", "CLS-12.21 item 5");
		let register = |amount| amount_edit_text(amount, NumberStyle::DotComma, true).unwrap();
		assert_eq!(register(123_400), "1.234");
		assert_eq!(register(123_456), "1.234,56");
		assert_eq!(
			amount_edit_text(123_400, NumberStyle::DotComma, false).unwrap(),
			"1.234,00"
		);
	}

	#[test]
	fn core_errors_cross_the_boundary_with_their_details() {
		assert!(matches!(
			parse_month("2027-13".to_owned()),
			Err(FfiError::Invalid { message }) if message.contains("2027-13")
		));
		assert_eq!(
			parse_month("2027-03".to_owned()).ok(),
			Some(Month {
				year: 2027,
				month: 3
			})
		);
	}
}
