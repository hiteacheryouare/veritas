use chrono::{DateTime, Utc};
use veritas_actual::{Check, Violation};
use veritas_domain::{
	Currency as CoreCurrency, Money, NewAccount as CoreNewAccount,
	NewAccountKind as CoreNewAccountKind, NumberFormat as CoreNumberFormat,
	NumberStyle as CoreNumberStyle,
};
use veritas_domain::{EntityRef as CoreEntity, ReadOnlyReason, YearMonth};
use veritas_session::{
	AccountGroupKind, BackupResult, ChangeSet, Overview as CoreOverview, OverviewGroup,
	RetentionPolicy, Snapshot, SnapshotReason,
};

use crate::{Month, ReadOnlyKind};

impl From<ReadOnlyReason> for ReadOnlyKind {
	fn from(reason: ReadOnlyReason) -> Self {
		match reason {
			ReadOnlyReason::NewerActualVersion => ReadOnlyKind::NewerActualVersion,
			ReadOnlyReason::TrackingBudget => ReadOnlyKind::TrackingBudget,
			ReadOnlyReason::OpenElsewhere => ReadOnlyKind::OpenElsewhere,
			ReadOnlyReason::OpenOnAnotherMac => ReadOnlyKind::OpenOnAnotherMac,
			ReadOnlyReason::AuditFailed => ReadOnlyKind::AuditFailed,
			ReadOnlyReason::NewerVeritasSchema => ReadOnlyKind::NewerVeritasSchema,
		}
	}
}

impl From<YearMonth> for Month {
	fn from(month: YearMonth) -> Self {
		Month {
			year: month.year(),
			month: month.month(),
		}
	}
}

/// What one commit changed. View models refetch the screens that show these
/// rows, or everything when `everything` is set (after a restore or reload).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct Change {
	pub entities: Vec<EntityRef>,
	pub everything: bool,
	/// v88. The interest a change to an account's rate, setup or stretches
	/// added in the same step, for the toast. `nil` when it added none.
	#[uniffi(default = None)]
	pub interest_added: Option<crate::interest::InterestAdded>,
	/// v89. The interest already there that the change moved, refigured or took
	/// out, when it added none.
	#[uniffi(default = None)]
	pub interest_changed: Option<crate::interest::InterestAdded>,
	/// v89. The date the unpaid interest entry moved to, because the payment it
	/// is about moved.
	#[uniffi(default = None)]
	pub unpaid_moved_to: Option<String>,
	/// v95, docs/finance/celebrations.md CEL-1. The loans a payment the person
	/// recorded brought to exactly 0. Never set by an import, a delete, an
	/// undo, a redo or `maintain`.
	#[uniffi(default = [])]
	pub paid_off: Vec<String>,
}

/// The step an undo or a redo took, named in the same call that took it.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct StepTaken {
	pub name: Option<String>,
	pub change: Change,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum EntityKind {
	Account,
	AccountGroup,
	CategoryGroup,
	Category,
	Payee,
	Transaction,
	BudgetCell,
	Hold,
	Rule,
	Schedule,
	Tag,
	Note,
	CategoryMapping,
	PayeeMapping,
	CategoryMeta,
	AccountMeta,
	TransactionMeta,
	/// v13. Which expense line of a loan payment is interest, escrow or fees
	/// (D76). It changes together with its payment's transaction.
	LoanPaymentPart,
	TaxTag,
	/// v16. A Veritas setting, such as the statements' entity name; `id` is
	/// its key.
	Setting,
	Goal,
	CustomReport,
	DashboardPage,
	Widget,
	/// v16. A what-if scenario with its events (R-FC-2).
	Scenario,
	/// v26. A dashboard widget Veritas shows as a native card (MIG-3.4);
	/// `id` is the widget's id.
	WidgetOverride,
	/// v26. An upgraded item's Revert record (MIG-7.1); `id` is its key.
	MigrationRecord,
	/// v27. An account's emoji, logo or image; `id` is the account's id.
	AccountIdentity,
	/// v27. A category's own emoji; `id` is the category's id.
	CategoryEmoji,
	/// v45. Where an imported transaction came from; `id` is the transaction's id.
	ImportSource,
	/// An AI proposal or the decision on one of its changes; `id` is the proposal's id.
	AiProposal,
	/// v53. The budget's number-format preferences, currency included: one
	/// row, with no `id`.
	Format,
	/// v63. A value stated for an asset (D88); `id` is the valuation's id.
	AssetValuation,
	/// v80. One of Veritas's own dashboard cards; `id` is the card's id.
	ReportCard,
	/// v83. The statement packet of a statement year; `id` is the year.
	StatementPacket,
	/// v83. Something pinned to the sidebar; `id` is the pin.
	Pin,
	/// v81. A card in the Wallet (D94); `id` is the card's id.
	Card,
	/// v81. The budget a gift or transit card's row moved (GC-2); `id` is the
	/// transaction's id.
	CardMove,
}

/// One changed row. `id` is the row's id, absent for a month's hold;
/// `month` is set for budget cells and holds.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct EntityRef {
	pub kind: EntityKind,
	pub id: Option<String>,
	pub month: Option<Month>,
}

impl From<&CoreEntity> for EntityRef {
	fn from(entity: &CoreEntity) -> Self {
		let row = |kind, id: &dyn ToString| EntityRef {
			kind,
			id: Some(id.to_string()),
			month: None,
		};
		match entity {
			CoreEntity::Account(id)
			| CoreEntity::AccountInterest(id)
			| CoreEntity::AccountRate(id, _)
			| CoreEntity::InterestSpan(id, _)
			| CoreEntity::InterestPeriod(id, _)
			| CoreEntity::UnpaidFigure(id, _) => row(EntityKind::Account, id),
			CoreEntity::AccountGroup(id) => row(EntityKind::AccountGroup, id),
			CoreEntity::CategoryGroup(id) => row(EntityKind::CategoryGroup, id),
			CoreEntity::Category(id) => row(EntityKind::Category, id),
			CoreEntity::Payee(id) => row(EntityKind::Payee, id),
			CoreEntity::Transaction(id) | CoreEntity::BillPayment(id) => {
				row(EntityKind::Transaction, id)
			}
			CoreEntity::BudgetCell(month, category) => EntityRef {
				kind: EntityKind::BudgetCell,
				id: Some(category.to_string()),
				month: Some((*month).into()),
			},
			CoreEntity::Hold(month) => EntityRef {
				kind: EntityKind::Hold,
				id: None,
				month: Some((*month).into()),
			},
			CoreEntity::Rule(id) => row(EntityKind::Rule, id),
			CoreEntity::Schedule(id) | CoreEntity::BillOccurrence(id, _) => {
				row(EntityKind::Schedule, id)
			}
			CoreEntity::Tag(id) => row(EntityKind::Tag, id),
			CoreEntity::Note(id) => row(EntityKind::Note, id),
			CoreEntity::CategoryMapping(id) => row(EntityKind::CategoryMapping, id),
			CoreEntity::PayeeMapping(id) => row(EntityKind::PayeeMapping, id),
			CoreEntity::CategoryMeta(id) => row(EntityKind::CategoryMeta, id),
			CoreEntity::AccountMeta(id) => row(EntityKind::AccountMeta, id),
			CoreEntity::TransactionMeta(id) => row(EntityKind::TransactionMeta, id),
			CoreEntity::LoanPaymentPart(id) => row(EntityKind::LoanPaymentPart, id),
			CoreEntity::TaxTag(tag) => row(EntityKind::TaxTag, tag),
			CoreEntity::Setting(key) => row(EntityKind::Setting, &key.id()),
			CoreEntity::Format => EntityRef {
				kind: EntityKind::Format,
				id: None,
				month: None,
			},
			CoreEntity::Goal(id) => row(EntityKind::Goal, id),
			CoreEntity::CustomReport(id) => row(EntityKind::CustomReport, id),
			CoreEntity::DashboardPage(id) => row(EntityKind::DashboardPage, id),
			CoreEntity::Widget(id) => row(EntityKind::Widget, id),
			CoreEntity::Scenario(id) => row(EntityKind::Scenario, id),
			CoreEntity::WidgetOverride(id) => row(EntityKind::WidgetOverride, id),
			CoreEntity::MigrationApplied(key) => row(EntityKind::MigrationRecord, key),
			CoreEntity::ReportCard(id) => row(EntityKind::ReportCard, id),
			CoreEntity::StatementPacket(year) => row(EntityKind::StatementPacket, year),
			CoreEntity::Pin(pin) => row(EntityKind::Pin, pin),
			CoreEntity::AssetValuation(id) => row(EntityKind::AssetValuation, id),
			CoreEntity::AccountIdentity(id) => row(EntityKind::AccountIdentity, id),
			CoreEntity::CategoryEmoji(id) => row(EntityKind::CategoryEmoji, id),
			CoreEntity::ImportSource(id) => row(EntityKind::ImportSource, id),
			CoreEntity::Card(id) => row(EntityKind::Card, id),
			CoreEntity::CardMove(id) => row(EntityKind::CardMove, id),
			CoreEntity::AiProposal(id) => row(EntityKind::AiProposal, id),
			CoreEntity::AiDecision(key) => row(EntityKind::AiProposal, &key.proposal),
		}
	}
}

impl From<&ChangeSet> for Change {
	fn from(changes: &ChangeSet) -> Self {
		Change {
			entities: changes.entities.iter().map(EntityRef::from).collect(),
			everything: changes.everything,
			interest_added: None,
			interest_changed: None,
			unpaid_moved_to: None,
			paid_off: Vec::new(),
		}
	}
}

/// Everything the app shell shows about an open budget: the read-only banner,
/// the Undo and Redo menu items, and whether a snapshot is failing.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct SessionState {
	pub directory: String,
	pub read_only: Option<ReadOnlyKind>,
	pub can_undo: bool,
	pub can_redo: bool,
	/// v28. What the Edit menu's Undo names, "Set Budget" for "Undo Set
	/// Budget". `None` when there is nothing to undo or the step has no name;
	/// the menu then reads plain "Undo".
	#[uniffi(default = None)]
	pub undo_name: Option<String>,
	/// v28. The same for Redo.
	#[uniffi(default = None)]
	pub redo_name: Option<String>,
	/// True while the full integrity check and the open snapshot still run.
	/// The budget is usable meanwhile.
	pub checking: bool,
	pub snapshot_problem: Option<String>,
	/// v22. True when `snapshot_problem` is the import snapshot's. It lasts
	/// the session, since no later snapshot holds the budget as it arrived,
	/// so the banner names that copy instead of "the last snapshot".
	#[uniffi(default = false)]
	pub snapshot_problem_is_import: bool,
	/// Why the last daily schedule service run failed, until one works. It
	/// never fails `maintain`; the service tries again on the next call.
	pub schedule_problem: Option<String>,
	/// v89. What the last daily interest run couldn't add, until one adds it
	/// all.
	#[uniffi(default = None)]
	pub interest_problem: Option<InterestProblem>,
	/// Rows the loader couldn't represent. They stay in the file untouched.
	pub skipped_rows: u64,
	/// What the invariant audit found, once the background check is done.
	/// `audit_report` lists the findings.
	pub audit_findings: Option<u64>,
	pub backup_folder: Option<String>,
	pub last_backup: Option<BackupInfo>,
}

/// v89. Interest that is due and wasn't added.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum InterestProblem {
	/// The run failed, so none was. It tries again on the next `maintain`.
	Failed { message: String },
	/// An amount in the account is too large for its interest to be worked
	/// out. The other accounts' interest is added.
	Skipped {
		account_id: String,
		account_name: String,
	},
}

/// UTC as `"YYYY-MM-DDTHH:MM:SSZ"`.
pub(crate) fn utc(at: DateTime<Utc>) -> String {
	at.format("%Y-%m-%dT%H:%M:%SZ").to_string()
}

/// How the last backup went. A failure never blocks editing; the shell
/// shows `problem` and offers to choose another folder. A run writes two
/// files, and one can fail while the other lands: a zip that fails the
/// export's self-check isn't written, and the `.veritas` copy still is.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BackupInfo {
	pub at: String,
	/// The Actual zip, when it was written.
	pub file: Option<String>,
	/// The first thing that failed, in words for Ryan.
	pub problem: Option<String>,
	/// v59. The copy of the `.veritas` file, when it was written.
	#[uniffi(default = None)]
	pub document: Option<String>,
	/// v59. The generation that copy carries. The shell remembers it, so a
	/// backup restored next to its budget is a copy, not a conflict.
	#[uniffi(default = None)]
	pub document_generation: Option<String>,
	/// v59. The days (`YYYY-MM-DD`) of the `.veritas` copies this run's
	/// pruning deleted. The shell forgets the generations they held.
	#[uniffi(default = [])]
	pub pruned_document_days: Vec<String>,
	/// v66. The budget's backup folder this run used, when it found or made
	/// one, whether or not a file landed.
	#[uniffi(default = None)]
	pub folder: Option<String>,
	/// v66. Where that folder was before this run followed the budget's
	/// rename. The shell moves the copies it remembers from there to `folder`.
	#[uniffi(default = None)]
	pub renamed_from: Option<String>,
	/// v66. Something to tell the person about a run that went through:
	/// several folders hold the budget's backups, so it deleted nothing.
	#[uniffi(default = None)]
	pub note: Option<String>,
}

impl From<&BackupResult> for BackupInfo {
	fn from(result: &BackupResult) -> Self {
		let path = |path: &std::path::PathBuf| path.display().to_string();
		BackupInfo {
			at: utc(result.at),
			file: result.actual.as_ref().map(path),
			problem: result.problem.clone(),
			document: result.document.as_ref().map(path),
			document_generation: result.document_generation.clone(),
			pruned_document_days: result
				.pruned_document_days
				.iter()
				.map(|day| day.format("%Y-%m-%d").to_string())
				.collect(),
			folder: result.folder.as_ref().map(path),
			renamed_from: result.renamed_from.as_ref().map(path),
			note: result.note.clone(),
		}
	}
}

/// docs/finance/statements.md ST-9. The shell labels `Investments` as
/// "Investments & other assets" (D61), since property lands there too.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum AccountGroup {
	Cash,
	Credit,
	/// v81. Open gift cards and tracked transit cards (WAL-2.3), listed once
	/// there is one.
	GiftAndTransit,
	Investments,
	Loans,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct AccountSummary {
	pub id: String,
	pub name: String,
	/// Cents as of today. Liabilities are negative, as in Actual.
	pub balance: i64,
	pub closed: bool,
	/// Deleted, but kept because it still has transactions.
	pub deleted: bool,
	/// Only a negative balance put it here, so offer "Set account type".
	pub placed_by_balance: bool,
	/// v95, CEL-1. The day a loan was paid off, while it owes exactly
	/// nothing. `nil` for anything else.
	#[uniffi(default = None)]
	pub paid_off_on: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct AccountGroupSummary {
	pub group: AccountGroup,
	pub accounts: Vec<AccountSummary>,
	pub total: i64,
}

/// The shell's first screen. A `Change` naming an account or transaction
/// means refetch it.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct Overview {
	pub budget_name: Option<String>,
	/// The budget's format, with Actual's defaults for what it doesn't store.
	/// Always set.
	pub number_format: Option<NumberFormat>,
	pub groups: Vec<AccountGroupSummary>,
}

/// What new-budget setup asks besides the name and number format.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct NewBudgetOptions {
	/// Create off-budget 401(k) and HSA accounts, so gross-paycheck
	/// contributions classify as savings (D56).
	pub retirement_401k: bool,
	pub hsa: bool,
	/// The accounts setup creates, each with its balance today.
	pub accounts: Vec<NewAccount>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct NewAccount {
	pub name: String,
	pub kind: NewAccountKind,
	/// Cents as typed. For a credit card, line of credit, loan or mortgage,
	/// what is owed, as a positive amount; the core stores it negative.
	pub starting_balance: i64,
	/// v9. A loan's or a mortgage's terms, saved with it (R-DEBT-1).
	#[uniffi(default = None)]
	pub loan: Option<crate::money::LoanTerms>,
	/// v87. Turns interest on with the account, for one that earns it.
	#[uniffi(default = None)]
	pub savings_rate: Option<crate::InterestRateDraft>,
}

/// What setup offers. The core decides each one's budget flag and side
/// (D8, docs/finance/statements.md ST-9.2): checking, savings, cash, credit
/// cards and lines of credit are on budget; the rest are off budget.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum NewAccountKind {
	Checking,
	Savings,
	Cash,
	CreditCard,
	LineOfCredit,
	Investment,
	Retirement,
	Property,
	Loan,
	Mortgage,
	StudentLoan,
	AutoLoan,
	PersonalLoan,
	Vehicle,
	OtherAsset,
}

impl From<&NewAccount> for CoreNewAccount {
	fn from(account: &NewAccount) -> Self {
		CoreNewAccount {
			name: account.name.clone(),
			kind: match account.kind {
				NewAccountKind::Checking => CoreNewAccountKind::Checking,
				NewAccountKind::Savings => CoreNewAccountKind::Savings,
				NewAccountKind::Cash => CoreNewAccountKind::Cash,
				NewAccountKind::CreditCard => CoreNewAccountKind::CreditCard,
				NewAccountKind::LineOfCredit => CoreNewAccountKind::LineOfCredit,
				NewAccountKind::Investment => CoreNewAccountKind::Investment,
				NewAccountKind::Retirement => CoreNewAccountKind::Retirement,
				NewAccountKind::Property => CoreNewAccountKind::Property,
				NewAccountKind::Loan => CoreNewAccountKind::Loan,
				NewAccountKind::Mortgage => CoreNewAccountKind::Mortgage,
				NewAccountKind::StudentLoan => CoreNewAccountKind::StudentLoan,
				NewAccountKind::AutoLoan => CoreNewAccountKind::AutoLoan,
				NewAccountKind::PersonalLoan => CoreNewAccountKind::PersonalLoan,
				NewAccountKind::Vehicle => CoreNewAccountKind::Vehicle,
				NewAccountKind::OtherAsset => CoreNewAccountKind::OtherAsset,
			},
			starting_balance: Money::from_minor(account.starting_balance),
			loan: account.loan.as_ref().map(Into::into),
		}
	}
}

/// One of Actual's currencies, for setup's currency picker.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct Currency {
	/// ISO 4217, or empty for "None".
	pub code: String,
	pub name: String,
	pub symbol: String,
	pub decimal_places: u8,
	/// The number format Actual suggests with this currency.
	pub number_format: NumberStyle,
	pub symbol_first: bool,
}

impl From<&CoreCurrency> for Currency {
	fn from(currency: &CoreCurrency) -> Self {
		Currency {
			code: currency.code.to_owned(),
			name: currency.name.to_owned(),
			symbol: currency.symbol.to_owned(),
			decimal_places: currency.decimal_places,
			number_format: currency.number_format.into(),
			symbol_first: currency.symbol_first,
		}
	}
}

/// Actual's number format preferences.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct NumberFormat {
	/// An ISO 4217 code such as `"USD"`, or `None` for no currency symbol.
	pub currency: Option<String>,
	pub style: NumberStyle,
	pub hide_decimals: bool,
	/// The symbol goes before the amount. Always set by `overview()`, from
	/// the budget's preferences (before when unset, as Actual). `None` in
	/// `createBudget` seeds the preference from the currency table.
	#[uniffi(default = None)]
	pub symbol_first: Option<bool>,
	/// A narrow no-break space (U+202F) between amount and symbol. Set and
	/// defaulted like `symbol_first`.
	#[uniffi(default = None)]
	pub symbol_space: Option<bool>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum NumberStyle {
	/// `1,000.33`
	CommaDot,
	/// `1.000,33`
	DotComma,
	/// `1 000,33`
	SpaceComma,
	/// `1'000.33`
	ApostropheDot,
	/// `1,00,000.33`
	CommaDotIn,
}

impl From<NumberStyle> for CoreNumberStyle {
	fn from(style: NumberStyle) -> Self {
		match style {
			NumberStyle::CommaDot => CoreNumberStyle::CommaDot,
			NumberStyle::DotComma => CoreNumberStyle::DotComma,
			NumberStyle::SpaceComma => CoreNumberStyle::SpaceComma,
			NumberStyle::ApostropheDot => CoreNumberStyle::ApostropheDot,
			NumberStyle::CommaDotIn => CoreNumberStyle::CommaDotIn,
		}
	}
}

impl From<CoreNumberStyle> for NumberStyle {
	fn from(style: CoreNumberStyle) -> Self {
		match style {
			CoreNumberStyle::CommaDot => NumberStyle::CommaDot,
			CoreNumberStyle::DotComma => NumberStyle::DotComma,
			CoreNumberStyle::SpaceComma => NumberStyle::SpaceComma,
			CoreNumberStyle::ApostropheDot => NumberStyle::ApostropheDot,
			CoreNumberStyle::CommaDotIn => NumberStyle::CommaDotIn,
		}
	}
}

impl From<&NumberFormat> for CoreNumberFormat {
	fn from(format: &NumberFormat) -> Self {
		let (table_first, table_space) =
			CoreNumberFormat::currency_symbol_placement(format.currency.as_deref());
		CoreNumberFormat {
			currency: format.currency.clone(),
			style: format.style.into(),
			hide_decimals: format.hide_decimals,
			symbol_first: format.symbol_first.unwrap_or(table_first),
			symbol_space: format.symbol_space.unwrap_or(table_space),
		}
	}
}

impl From<&CoreNumberFormat> for NumberFormat {
	fn from(format: &CoreNumberFormat) -> Self {
		NumberFormat {
			currency: format.currency.clone(),
			style: format.style.into(),
			hide_decimals: format.hide_decimals,
			symbol_first: Some(format.symbol_first),
			symbol_space: Some(format.symbol_space),
		}
	}
}

impl From<&OverviewGroup> for AccountGroupSummary {
	fn from(group: &OverviewGroup) -> Self {
		AccountGroupSummary {
			group: match group.kind {
				AccountGroupKind::Cash => AccountGroup::Cash,
				AccountGroupKind::Credit => AccountGroup::Credit,
				AccountGroupKind::GiftAndTransit => AccountGroup::GiftAndTransit,
				AccountGroupKind::Investments => AccountGroup::Investments,
				AccountGroupKind::Loans => AccountGroup::Loans,
			},
			accounts: group
				.accounts
				.iter()
				.map(|account| AccountSummary {
					id: account.id.to_string(),
					name: account.name.clone(),
					balance: account.balance.minor(),
					closed: account.closed,
					deleted: account.deleted,
					placed_by_balance: account.placed_by_balance,
					paid_off_on: account.paid_off_on.map(|date| date.to_string()),
				})
				.collect(),
			total: group.total.minor(),
		}
	}
}

impl From<&CoreOverview> for Overview {
	fn from(overview: &CoreOverview) -> Self {
		Overview {
			budget_name: overview.budget_name.clone(),
			number_format: overview.number_format.as_ref().map(NumberFormat::from),
			groups: overview
				.groups
				.iter()
				.map(AccountGroupSummary::from)
				.collect(),
		}
	}
}

/// One problem the integrity check or invariant audit found. It names rows
/// by id only, never by amount, name or note.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct AuditFinding {
	pub check: AuditCheck,
	/// SQLite's own words for damage, or why a row couldn't be loaded.
	pub detail: Option<String>,
	pub table: String,
	pub id: Option<String>,
	/// The other row involved, such as the missing one a row points at.
	pub related: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum AuditCheck {
	Damage,
	Unrepresentable,
	UnpairedTransfer,
	StrayTransferLink,
	TransferAmountMismatch,
	SplitSumMismatch,
	EmptySplit,
	ChildOfNonParent,
	MissingReference,
	DeletedReference,
	MappingChain,
	MappingCycle,
	DuplicateBudgetCell,
	UnknownTaxBucket,
	/// v31, CLS-12.20: informational. Amounts that an older Actual or
	/// Veritas may have saved at a 0-place currency's own scale. `detail`
	/// holds the counts. Never makes the budget read-only, and goes once
	/// `dismissOldScaleNotice` stamps the budget.
	OldScaleAmounts,
	/// v63, VAL-11.4: an Actual import set this value from the file's
	/// balance. `id` is the valuation, `related` its account.
	ValueNeedsReview,
	/// v63, VAL-11.6: a value on an account that can't be valued.
	ValuationNotApplied,
	/// v63, VAL-11.3: "Value on an account with no type."
	ValuationNeedsAccountType,
	/// v63, VAL-11.9: a value recovered from its row.
	ValueUpdateRecovered,
	/// v63, VAL-11.5: a row with the value-update note that no value owns.
	UnrecognizedValueUpdate,
	/// v81, WAL-8: a card whose account is off budget, deleted or missing.
	/// `id` is the card, `related` its account.
	CardNotApplied,
}

impl AuditFinding {
	/// CLS-12.20's finding, listed until the budget is stamped.
	pub(crate) fn old_scale(data: &veritas_domain::BudgetData) -> Option<AuditFinding> {
		veritas_session::amount_scale::old_scale_counts(data).map(|counts| AuditFinding {
			check: AuditCheck::OldScaleAmounts,
			detail: Some(counts.summary()),
			table: "zero_budgets".to_owned(),
			id: None,
			related: None,
		})
	}
}

impl From<&Violation> for AuditFinding {
	fn from(violation: &Violation) -> Self {
		let (check, detail) = match &violation.check {
			Check::Integrity(text) => (AuditCheck::Damage, Some(text.clone())),
			Check::Unrepresentable(reason) => {
				(AuditCheck::Unrepresentable, Some((*reason).to_owned()))
			}
			Check::UnpairedTransfer => (AuditCheck::UnpairedTransfer, None),
			Check::StrayTransferLink => (AuditCheck::StrayTransferLink, None),
			Check::TransferAmountMismatch => (AuditCheck::TransferAmountMismatch, None),
			Check::SplitSumMismatch => (AuditCheck::SplitSumMismatch, None),
			Check::EmptySplit => (AuditCheck::EmptySplit, None),
			Check::ChildOfNonParent => (AuditCheck::ChildOfNonParent, None),
			Check::MissingReference(what) => {
				(AuditCheck::MissingReference, Some((*what).to_owned()))
			}
			Check::DeletedReference(what) => {
				(AuditCheck::DeletedReference, Some((*what).to_owned()))
			}
			Check::MappingChain => (AuditCheck::MappingChain, None),
			Check::MappingCycle => (AuditCheck::MappingCycle, None),
			Check::DuplicateBudgetCell => (AuditCheck::DuplicateBudgetCell, None),
			Check::UnknownTaxBucket => (AuditCheck::UnknownTaxBucket, None),
			Check::ValueNeedsReview => (AuditCheck::ValueNeedsReview, None),
			Check::ValuationNotApplied => (AuditCheck::ValuationNotApplied, None),
			Check::ValuationNeedsAccountType => (AuditCheck::ValuationNeedsAccountType, None),
			Check::ValueUpdateRecovered => (AuditCheck::ValueUpdateRecovered, None),
			Check::UnrecognizedValueUpdate => (AuditCheck::UnrecognizedValueUpdate, None),
			Check::CardNotApplied => (AuditCheck::CardNotApplied, None),
		};
		AuditFinding {
			check,
			detail,
			table: violation.table.to_owned(),
			id: violation.id.clone(),
			related: violation.related.clone(),
		}
	}
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum SnapshotKind {
	Open,
	Import,
	Export,
	VersionChange,
	BulkEdit,
	RuleApply,
	Hourly,
	Restore,
}

impl From<SnapshotReason> for SnapshotKind {
	fn from(reason: SnapshotReason) -> Self {
		match reason {
			SnapshotReason::Open => SnapshotKind::Open,
			SnapshotReason::Import => SnapshotKind::Import,
			SnapshotReason::Export => SnapshotKind::Export,
			SnapshotReason::VersionChange => SnapshotKind::VersionChange,
			SnapshotReason::BulkEdit => SnapshotKind::BulkEdit,
			SnapshotReason::RuleApply => SnapshotKind::RuleApply,
			SnapshotReason::Hourly => SnapshotKind::Hourly,
			SnapshotReason::Restore => SnapshotKind::Restore,
		}
	}
}

/// One restorable snapshot. `id` is what `restore_snapshot` takes, and
/// `taken_at` is UTC as `"YYYY-MM-DDTHH:MM:SSZ"`.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct SnapshotInfo {
	pub id: String,
	pub taken_at: String,
	pub reason: SnapshotKind,
}

impl From<&Snapshot> for SnapshotInfo {
	fn from(snapshot: &Snapshot) -> Self {
		SnapshotInfo {
			id: snapshot
				.path
				.file_name()
				.map(|name| name.to_string_lossy().into_owned())
				.unwrap_or_default(),
			taken_at: utc(snapshot.taken_at),
			reason: snapshot.reason.into(),
		}
	}
}

/// How many hourly, daily and monthly snapshots to keep, and for how many
/// days to keep the ones taken before an import, export or bulk edit.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct Retention {
	pub hourly: u32,
	pub daily: u32,
	pub monthly: u32,
	pub operation_days: u32,
}

impl From<RetentionPolicy> for Retention {
	fn from(policy: RetentionPolicy) -> Self {
		let count = |n: usize| u32::try_from(n).unwrap_or(u32::MAX);
		Retention {
			hourly: count(policy.hourly),
			daily: count(policy.daily),
			monthly: count(policy.monthly),
			operation_days: u32::try_from(policy.operation_days).unwrap_or(0),
		}
	}
}

impl From<Retention> for RetentionPolicy {
	fn from(retention: Retention) -> Self {
		let count = |n: u32| usize::try_from(n).unwrap_or(usize::MAX);
		RetentionPolicy {
			hourly: count(retention.hourly),
			daily: count(retention.daily),
			monthly: count(retention.monthly),
			operation_days: i64::from(retention.operation_days),
		}
	}
}

/// What deleting a category would lose. Empty means a plain delete is safe;
/// otherwise the app offers Archive, or delete with the history moved.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CategoryHistory {
	pub transactions: u64,
	pub budgeted_months: u64,
	/// The category's tax bucket, for the TAX-8 warning before its history
	/// moves to a category with a different one.
	pub tax_bucket: Option<String>,
}
