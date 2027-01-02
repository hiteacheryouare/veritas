import Foundation
import VeritasCore

public struct SidebarAccount: Hashable, Identifiable, Sendable {
	public let id: String
	public let name: String
	public let balance: Int64
	/// Closed, or deleted but kept for its history (ST-9.4).
	public let isInactive: Bool

	public init(id: String, name: String, balance: Int64, isInactive: Bool = false) {
		self.id = id
		self.name = name
		self.balance = balance
		self.isInactive = isInactive
	}
}

public struct SidebarGroup: Hashable, Identifiable, Sendable {
	public let name: String
	public let accounts: [SidebarAccount]
	/// The core placed these accounts as liabilities (ST-9.1): Credit and Loans.
	public let isLiability: Bool
	/// The core lists these accounts under Loans (ST-9.2).
	public let isLoans: Bool

	public var id: String { name }

	public init(name: String, accounts: [SidebarAccount], isLiability: Bool = false, isLoans: Bool = false) {
		self.name = name
		self.accounts = accounts
		self.isLiability = isLiability
		self.isLoans = isLoans
	}
}

public struct SidebarDrop: Equatable, Sendable {
	public let after: String?
	public let before: String?
}

extension SidebarGroup {
	/// Where an open account dropped at `offset` among this group's rows lands,
	/// between the open accounts either side. `nil` when it would stay put.
	public func drop(_ id: String, at offset: Int) -> SidebarDrop? {
		let open = accounts.filter { !$0.isInactive }
		guard let index = open.firstIndex(where: { $0.id == id }), (0...accounts.count).contains(offset) else { return nil }
		let others = { (rows: ArraySlice<SidebarAccount>) in rows.filter { !$0.isInactive && $0.id != id } }
		let drop = SidebarDrop(after: others(accounts[..<offset]).last?.id, before: others(accounts[offset...]).first?.id)
		let current = SidebarDrop(after: index > 0 ? open[index - 1].id : nil, before: index + 1 < open.count ? open[index + 1].id : nil)
		return drop == current ? nil : drop
	}
}

/// What the window frame needs from an open budget. Screens fetch their own models.
public struct BudgetOverview: Hashable, Sendable {
	public let name: String?
	/// The budget's `.veritas` file.
	public let document: URL
	public let readOnly: ReadOnlyKind?
	/// What the window says about the file: saving stopped, or the last save failed.
	public let documentNotice: DocumentNotice?
	/// `nil` for a budget with no file of its own.
	public let saveState: SaveState?
	/// Two versions of the file where neither holds the other: the window
	/// asks which to keep before anything else.
	public let conflict: DocumentConflict?
	/// The file moved on from elsewhere and nothing here was unsaved: the
	/// window loads it again.
	public let reloadNeeded: Bool
	public let canUndo: Bool
	public let canRedo: Bool
	/// What Undo and Redo will do, "Set Budget" for "Undo Set Budget" (contract v28).
	/// `nil` when there's nothing to undo or redo, or the step has no name.
	public let undoName: String?
	public let redoName: String?
	/// The full integrity check still runs in the background. The budget is usable meanwhile.
	public let isChecking: Bool
	public let accountGroups: [SidebarGroup]
	/// The budget's number format and its currency's symbol and places, read
	/// with the overview so they are set before any screen shows the budget.
	/// `nil` until the core reads the budget's own format.
	public let format: MoneyFormat?
	/// The budget currency's ISO 4217 code, `nil` when it has none.
	public let currencyCode: String?
	/// How amount fields read what's typed: the budget's separators.
	public let numberStyle: NumberStyle
	/// Why the last daily bill run failed, until one works.
	public let scheduleProblem: String?
	/// What kept the last check from adding interest, until one adds it all.
	public let interestProblem: InterestProblem?
	/// Why the last snapshot failed.
	public let snapshotProblem: String?
	/// The problem is the import snapshot's, which stays for the session.
	public let snapshotProblemIsImport: Bool

	public init(
		name: String?,
		document: URL,
		readOnly: ReadOnlyKind?,
		documentNotice: DocumentNotice? = nil,
		saveState: SaveState? = nil,
		conflict: DocumentConflict? = nil,
		reloadNeeded: Bool = false,
		canUndo: Bool = false,
		canRedo: Bool = false,
		undoName: String? = nil,
		redoName: String? = nil,
		isChecking: Bool = false,
		accountGroups: [SidebarGroup],
		format: MoneyFormat? = nil,
		currencyCode: String? = nil,
		numberStyle: NumberStyle = .commaDot,
		scheduleProblem: String? = nil,
		interestProblem: InterestProblem? = nil,
		snapshotProblem: String? = nil,
		snapshotProblemIsImport: Bool = false
	) {
		self.name = name
		self.document = document
		self.readOnly = readOnly
		self.documentNotice = documentNotice
		self.saveState = saveState
		self.conflict = conflict
		self.reloadNeeded = reloadNeeded
		self.canUndo = canUndo
		self.canRedo = canRedo
		self.undoName = undoName
		self.redoName = redoName
		self.isChecking = isChecking
		self.accountGroups = accountGroups
		self.format = format
		self.currencyCode = currencyCode
		self.numberStyle = numberStyle
		self.scheduleProblem = scheduleProblem
		self.interestProblem = interestProblem
		self.snapshotProblem = snapshotProblem
		self.snapshotProblemIsImport = snapshotProblemIsImport
	}

	public var accounts: [SidebarAccount] {
		accountGroups.flatMap(\.accounts)
	}
}

public extension BudgetOverview {
	/// Whether the core places this account as a liability (ST-9.1), as the sidebar groups it.
	func isLiability(_ accountID: String) -> Bool {
		group(of: accountID)?.isLiability ?? false
	}

	func isLoan(_ accountID: String) -> Bool {
		group(of: accountID)?.isLoans ?? false
	}

	private func group(of accountID: String) -> SidebarGroup? {
		accountGroups.first { $0.accounts.contains { $0.id == accountID } }
	}
}

/// One open budget. Every call throws `FfiError`.
/// What `backUpIfDue` found.
public enum BackupOutcome: Sendable, Equatable {
	case notDue
	/// The `.veritas` copy was written. The zip may still have failed; the reason is in `backupStatus().lastProblem`.
	case backedUp
	/// The run wrote neither file.
	case wroteNothing
}

public protocol BudgetSession: AnyObject, Sendable {
	/// False until the core can export, so Export to Actual stays disabled.
	var canExport: Bool { get }
	/// The folder was just granted: the lease and the folder watch start.
	func startWatchingFolder() async
	/// Saves the file again after a save that failed.
	func retrySave() async
	/// The window has `notice` on screen.
	func noticeShown(_ notice: DocumentNotice) async
	/// The window closes this session only to load the file again, so what it's saying is said again.
	func willReload() async
	/// Takes the file out of the Trash, back to where it was, and saves it there.
	func putBackDocument() async throws

	/// The last save, as the budget closed, may have been the one that found another version of the file.
	var closedInConflict: Bool { get }
	/// The save its file is at, or is about to be at.
	func savedGenerations() async -> Set<String>

	func overview() async throws -> BudgetOverview
	func undo() async throws
	func redo() async throws
	/// The same, saying which step it took.
	func undoStep() async throws -> String?
	func redoStep() async throws -> String?
	/// Collects the background integrity check and takes the hourly snapshot when one is due.
	func maintain() async throws
	/// `maintain()`, saying what interest it added by itself.
	func maintainAddingInterest() async throws -> InterestAdded?
	/// Everything an account's page shows about interest (docs/finance/interest.md).
	func accountInterest(_ accountID: String, today: String) async throws -> AccountInterest
	/// Every account with interest to answer or a rate to check.
	func interestOverview(today: String) async throws -> InterestOverview
	func interestRates(_ accountID: String) async throws -> InterestRates
	func loanDetails(_ accountID: String, today: String) async throws -> LoanDetailsForm
	/// What saving Loan details would add and remove. Writes nothing.
	func loanDetailsPreview(_ accountID: String, details: LoanDetails, today: String) async throws -> LoanDetailsPreview
	/// What a change to a loan's setup does to interest already on it, or `nil` when there's nothing to show first. Writes nothing.
	func interestChanges(_ command: InterestCommand, today: String) async throws -> InterestChanges?
	/// The interest a change to a loan's setup would add, or `nil` for none. Writes nothing.
	func interestToAdd(_ command: InterestCommand, today: String) async throws -> LoanInterestToAdd?
	/// A payment whose interest a stretch would count twice. Writes nothing.
	func loanStretchOverlap(_ accountID: String, old: String?, stretch: LoanStretch?, today: String) async throws -> LoanStretchOverlap?
	/// Whether saving the draft would count a loan's interest a second time (INT-4.1b). Writes nothing.
	func interestCountedElsewhere(_ draft: TransactionDraft, editing id: String?) async throws -> InterestCountedElsewhere?
	func canFindInterestRate(_ accountID: String, today: String) async throws -> Bool
	/// The day to ask for the next balance.
	func interestAskDate(_ accountID: String, from: String, today: String) async throws -> String
	func findInterestRate(_ accountID: String, reading: InterestReading, today: String) async throws -> InterestAnswer
	/// How many entries look like interest added to a loan whose records an import lost (INT-13).
	func lostLoanInterest() async throws -> UInt32
	/// The core snapshots, audits and writes the zip. Findings that don't stop the export come back.
	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding]
	/// EXA-13: what to show before that zip is saved, or nothing.
	func actualExportReview(hasStatementPages: Bool) async throws -> ActualExportReview
	/// The statement packets and sidebar pins kept in the budget.
	func packetsAndPins() async throws -> PacketsAndPins
	/// EXP-6: what Actual changed in the file this budget was just imported from.
	var actualEdits: [ActualEdit] { get }
	/// D86: what importing one statement of a bank file into an account would
	/// do. Writes nothing; `Command.importTransactions` applies it.
	func importPreview(_ request: ImportRequest) async throws -> ImportPreview
	/// CSV-3: the column mapper's view of a file under a mapping, or the core's proposal when there is none.
	func csvMapper(_ request: CsvMapperRequest) async throws -> CsvMapperView
	/// CSV-7 to CSV-9: the plan and the account and category steps, from the file and the choices so far. Writes nothing.
	func csvImportPreview(_ request: CsvImportRequest, choices: [ImportChoice]) async throws -> CsvImportPreview
	/// CSV-10: the rows of an applied import that look like the two halves of a transfer.
	func csvTransferPairs(_ request: CsvPairsRequest) async throws -> [CsvTransferPair]
	/// The rows a YNAB import left unlinked that look like the two halves of a transfer.
	func ynabTransferPairs() async throws -> [CsvTransferPair]
	func csvSavedMappings() async throws -> [CsvSavedMapping]
	func saveCsvMapping(_ request: CsvSaveMappingRequest) async throws
	func deleteCsvMapping(id: String) async throws
	/// CSV-6.1: the stored mappings are there and can't be read. They read as none, and the Mappings sheet can discard them.
	func csvMappingsUnreadable() async throws -> Bool
	func discardUnreadableCsvMappings() async throws
	/// The whole budget as a Veritas JSON file, for the shell to save.
	func exportJson() async throws -> ExportedFile
	/// The budget as a zip of CSV files and a README, for the shell to save.
	func exportCsv(today: String) async throws -> ExportedFile
	/// v50, D86 phase 5: a zip of one file per account in the columns YNAB's
	/// file import reads, a plan reference file and a README. `today` is the
	/// local date, as `budgetMonth` takes it.
	func exportYnabCsv(today: String) async throws -> ExportedFile
	/// v50, D86 phase 5: OFX 2.2 XML, one file for one account or a zip of
	/// them. `now` is the current instant in Unix seconds, UTC.
	func exportOfx(now: Int64) async throws -> ExportedFile
	/// Calls `changed` after every commit, undo, redo or restore, from any thread.
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws
	/// Calls `noticed` when the window's notice may have changed with no
	/// commit: a save's outcome, or something found about the file.
	func observeNotices(_ noticed: @escaping @Sendable () -> Void) async
	func close() async

	func backupStatus() async throws -> BackupStatus
	/// Swift holds the folder's sandbox access; the core only writes into it.
	func setBackupFolder(_ folder: URL?) async throws
	/// Writes the Actual zip and a copy of the `.veritas` file into the
	/// backup folder, then prunes (D85 section 5). `today` is the local date.
	/// A failure also lands in `backupStatus().lastProblem`.
	func backUpNow(today: String) async throws
	/// `backUpNow` when the budget's folder has no copy yet for today, or for
	/// today's ISO week when `weekly`. Throws when the folder can't be reached
	/// or the run can't start.
	func backUpIfDue(today: String, weekly: Bool) async throws -> BackupOutcome
	/// Calls `saved` after every save that lands in the `.veritas` file, from any thread.
	func observeSaves(_ saved: @escaping @Sendable () -> Void) async
	/// `nil` while the background check still runs.
	func integrityFindings() async throws -> [AuditFinding]?
	/// Newest first.
	func snapshots() async throws -> [SnapshotInfo]
	/// Snapshots the budget as it is first, so a restore can itself be undone (R-REL-3).
	func restoreSnapshot(id: String) async throws
	func retention() async throws -> Retention
	func setRetention(_ retention: Retention) async throws

	/// The Budget screen opened: the months reach 3 past the latest budget
	/// allocation, up to 60 after today's, and never shrink while the budget
	/// stays open (Actual 26.12, PAR-1).
	func refreshBudgetRange(today: String) async throws
	/// The Budget screen for `month`. `today` is the local civil date, `YYYY-MM-DD`.
	func budgetMonth(_ month: Month, today: String) async throws -> BudgetMonth
	/// The multi-month Budget screen: `count` months from `first`, oldest
	/// first, in one read. The core moves the window back so its last month
	/// is one Actual has created.
	func budgetMonths(from first: Month, count: Int, today: String) async throws -> [BudgetMonth]
	/// The To Budget card's popover for `month` (docs/finance/to-budget.md
	/// TB-10.1): each quick action's plan or why it can't act. Writes nothing.
	func toBudgetActions(_ month: Month, today: String) async throws -> ToBudgetActions
	/// What Hold would write for `amount`, from the core's TB-5.2 clamp; `nil` when it writes nothing (TB-2.7).
	func holdPreview(_ month: Month, amount: Int64, today: String) async throws -> HoldPreview?
	/// What assigning the withholding of a paycheck just added would do
	/// (docs/finance/to-budget.md TB-12.10); `nil` when there is nothing to offer. Writes nothing.
	func withholdingOffer(transactionID: String, today: String) async throws -> WithholdingOffer?
	/// One user action: one transaction and one undo step.
	func perform(_ command: Command) async throws
	/// `perform(_:)`, saying what the change did to an account's interest in the same step, for the toast.
	func performAddingInterest(_ command: Command) async throws -> InterestEffect?
	/// Every card in the Wallet and what its figures are today (docs/finance/wallet.md, WAL-2).
	func wallet(today: String) async throws -> WalletPage
	/// A card's own picture, apart so the page never carries them.
	func walletPicture(_ cardID: String) async throws -> Data?
	/// Which cards have a number or PIN saved, and whether they can be read now.
	func cardDetails() async throws -> CardDetails
	func lockCards() async throws
	/// One number or PIN. Keep it no longer than it is on screen.
	func cardDetail(_ cardID: String, field: CardDetailField) async throws -> String
	func setCardPassword(_ password: CardPassword) async throws -> Change
	func unlockCards(_ password: CardPassword) async throws
	func changeCardPassword(from old: CardPassword, to new: CardPassword) async throws -> Change
	/// Every number and PIN, and the password with them. Undo can't bring them back.
	func eraseCardDetails() async throws -> Change
	/// A card's form with its number and PIN, as one undo step.
	func perform(_ command: WalletCommand, number: CardDetailEdit, pin: CardDetailEdit, today: String) async throws -> Change
	/// The envelopes and accounts the card forms can offer.
	func cardChoices() async throws -> CardChoices
	/// Where the budget for money put on a card would come from, or `nil` when the person has to say (GC-2.4).
	func cardLoadSource(cardID: String?, kind: CardKind, envelopeID: String?, amount: Int64, date: String, today: String) async throws -> BudgetPlace?
	/// The budget that would move with a card to another envelope, or `nil` when none would (GC-2.8).
	func cardEnvelopeChange(cardID: String, envelopeID: String?, today: String) async throws -> CardSetAside?
	/// What the last write did to cards beyond its own rows.
	func cardEffects() async throws -> CardEffects
	/// What a card command would write and move, refused as the save would be. Writes nothing.
	func cardPreview(_ command: WalletCommand, today: String) async throws -> CardPreview
	/// How much of a purchase the card can't pay (GC-4.5).
	func cardShortfall(cardID: String, amount: Int64, today: String) async throws -> Int64
	/// The account that last put money on the card.
	func cardLastPaidFrom(cardID: String) async throws -> String?
	/// Every goal, closed ones included, in the core's order.
	func goals(today: String) async throws -> GoalList
	/// What closing a goal would move, this month and later (D66).
	func closePreview(_ categoryID: String, rows: [SplitDraft], moveLaterTo: BudgetPlace?, today: String) async throws -> ClosePreview
	func coverPreview(_ categoryID: String, month: Month, rows: [SplitDraft], today: String) async throws -> CoverPreview
	func archivedBalances(today: String) async throws -> [ArchivedBalance]
	/// Whether a category has history, which turns delete into Archive (R-BUD-5).
	func categoryHistory(_ categoryID: String) async throws -> CategoryHistory

	/// Net Profit for each month in the range and for the whole range (R-REP-2).
	func netProfit(first: Month, last: Month) async throws -> NetProfitReport
	/// Assets, liabilities and net worth at each month's end (R-REP-5).
	func netWorth(first: Month, last: Month) async throws -> [NetWorthMonth]
	/// One cash flow statement per month (R-REP-5).
	func cashFlow(first: Month, last: Month) async throws -> [CashFlowColumn]
	/// One cash flow statement for an inclusive date range (R-REP-7).
	func cashFlowStatement(first: String, last: String) async throws -> CashFlowColumn
	/// Inclusive `YYYY-MM-DD` dates (R-REP-6).
	func sankey(first: String, last: String) async throws -> SankeyReport
	/// The rows behind one report number.
	func reportTransactions(_ drill: ReportDrill) async throws -> [ReportTransaction]
	func customReports() async throws -> [CustomReportItem]
	func customReport(_ id: String, today: String) async throws -> CustomReportView
	/// What edited settings would show, without saving.
	func previewCustomReport(_ settings: CustomReportSettings, today: String) async throws -> CustomReportView
	/// `fiscalYearStart` is the month Veritas's own cards start their years in.
	func dashboards(today: String, fiscalYearStart: Int) async throws -> [DashboardPage]

	/// Every account with its balances, and the account groups (R-ACC-1).
	func accounts() async throws -> AccountList
	/// The open accounts on and off budget, and net worth on `today` (ST-12.2, ST-2).
	func accountTotals(today: String) async throws -> AccountTotals
	/// One page of a register, in the session's order (R-ACC-2, R-PERF-3).
	func register(_ scope: RegisterScope, filter: RegisterFilter, sort: RegisterSort, offset: UInt64, limit: UInt64) async throws -> RegisterPage
	/// The register header's Balance, Cleared and Uncleared for a scope, and the filter's sum while one is set (ST-12).
	func registerTotals(_ scope: RegisterScope, filter: RegisterFilter) async throws -> RegisterTotals
	func registerRow(_ id: String) async throws -> RegisterRow
	/// Whether Make transfer accepts these rows. The core decides; the app only asks.
	func canMakeTransfer(_ ids: [String]) async throws -> Bool
	func deletePreview(_ ids: [String]) async throws -> DeletePreview
	/// Every payee by name (R-ACC-5).
	func payees() async throws -> [PayeeDetail]
	/// The payee's last category and amount, for quick entry (R-ACC-4).
	func payeeMemory(_ payeeID: String) async throws -> PayeeMemory?
	/// What's cleared and how far it is from the statement (R-ACC-3).
	func reconciliation(_ accountID: String, statementBalance: Int64) async throws -> Reconciliation

	/// Whether the core has the transfer, category-kind and loan calls below.
	/// Until it does, Move money is a plain transfer with no previews.
	var canPlanTransfers: Bool { get }
	/// Both balances before and after a move, and whether Veritas asks what it's for (R-XFER-1, R-XFER-4).
	func transferPreview(from: String, to: String, amount: Int64) async throws -> TransferPreview
	func kindTarget(_ kind: CategoryKind) async throws -> KindTarget
	/// How many transactions a kind change reclassifies (CLS-3.3).
	func kindChangePreview(_ categoryID: String, kind: CategoryKind) async throws -> UInt64
	func setCategoryKind(_ categoryID: String, kind: CategoryKind) async throws
	/// Where a new envelope of the kind would go, and whether its group is hidden (CLS-4.1).
	func kindCategoryPlan(_ kind: CategoryKind) async throws -> KindCategoryPlan
	/// Returns the new envelope's id. `unhideGroup` is the user's yes to showing a hidden group again.
	@discardableResult
	func createKindCategory(kind: CategoryKind, name: String, unhideGroup: Bool) async throws -> String
	/// `nil` when the account isn't a loan.
	func loanTerms(_ accountID: String) async throws -> LoanTerms?
	func setLoanTerms(_ accountID: String, _ terms: LoanTerms) async throws
	/// Returns the new account's id.
	@discardableResult
	func createAccount(_ account: NewAccount, loan: LoanTerms?) async throws -> String
	func loanPaymentDefaults(_ loanAccountID: String, today: String) async throws -> LoanPaymentDefaults
	func loanPaymentPreview(_ payment: LoanPaymentDraft) async throws -> LoanPaymentPreview
	/// LN-17: what to ask about a move between two accounts, `nil` when both are on the same side of the budget.
	func transferQuestion(from: String, to: String, categoryID: String?, isTransfer: Bool) async throws -> TransferQuestion?
	/// The same before Mark as Move Money links two rows.
	func linkingQuestion(_ transactionIDs: [String]) async throws -> TransferQuestion?
	/// LN-5.4: what Mark Paid would do. Writes nothing.
	func billPaymentPreview(_ payment: BillPayment, today: String) async throws -> BillPaymentPreview
	@discardableResult
	func recordLoanPayment(_ payment: LoanPaymentDraft) async throws -> InterestEffect?
	/// Basis points: "9.80%" is 980.
	func evaluateRate(_ text: String, style: NumberStyle) async throws -> Int64
	/// End-of-day balances for the register's chart, and the change over the range.
	func balanceHistory(_ accountID: String, from: String, to: String) async throws -> BalanceHistory
	/// A combined register's chart: the summed balance of every account in `scope` (ST-12.8).
	func registerBalanceHistory(_ scope: RegisterScope, from: String, to: String) async throws -> BalanceHistory
	/// Where the graph starts with All dates chosen, `nil` when nothing is dated today or earlier (ST-9.8).
	func registerFirstDate(_ scope: RegisterScope, today: String) async throws -> String?
	/// VAL-6.2: the account's stated values, oldest first.
	func assetValues(_ accountID: String) async throws -> [AssetValue]
	/// VAL-12: whether the account takes a value, its cadence and its badge.
	func assetValueStatus(_ accountID: String, today: String) async throws -> AssetValueStatus
	/// VAL-12.4: the accounts past their update date. Writes nothing.
	func overdueAssetValues(today: String) async throws -> [AssetValueStatus]
	/// VAL-8.4: the valued accounts a saved row leaves below 0, one prompt each, source first.
	func valueBelowZero(_ transactionID: String) async throws -> [ValueBelowZero]
	/// VAL-8.4 after an import: the prompts an import command would leave, in date order. Writes nothing.
	func valueBelowZeroForImport(_ command: Command) async throws -> [ValueBelowZero]
	/// VAL-8.3 and VAL-2.7: what saving a value would do. Refuses as saving would.
	func assetValuePreview(_ accountID: String, date: String, value: Int64, editing: String?, today: String) async throws -> AssetValuePreview
	func assetValueDeletePreview(_ valueID: String, today: String) async throws -> AssetValueDelete
	/// VAL-10: an OFX investment statement's value for the account. Writes nothing.
	func assetStatementValue(_ accountID: String, file: Data, today: String) async throws -> AssetStatementValue
	/// VAL-5.7's footnote and VAL-7.2's forecast note.
	func assetValueNotes(today: String) async throws -> AssetValueNotes
	/// Every tag, most used first.
	func tags() async throws -> [TagSummary]
	func suggestTags(text: String, cursor: UInt32) async throws -> TagCompletion?

	/// Whether the core can add, remove and configure widgets and dashboards,
	/// and save report filters. Until it can, those actions stay hidden.
	var canEditDashboards: Bool { get }
	/// Every dashboard with each card's numbers as of `today`.
	func dashboardSheets(today: String) async throws -> [DashboardSheet]
	/// Returns the new widget's id.
	@discardableResult
	func addWidget(page: String, kind: WidgetKind, x: Int64, y: Int64, width: Int64, height: Int64, config: WidgetConfig) async throws -> String
	func removeWidget(_ id: String) async throws
	func setWidgetConfig(_ id: String, _ config: WidgetConfig) async throws
	/// Returns the copy's id.
	@discardableResult
	func duplicateWidget(_ id: String) async throws -> String
	func moveWidget(_ id: String, toPage page: String) async throws
	/// A card as it would draw with `config`, writing nothing. `id` is the saved
	/// card being edited, `nil` for one that isn't on a page yet, and a `nil`
	/// config takes the kind's defaults.
	func widgetPreview(_ id: String?, kind: WidgetKind, config: WidgetConfig?, today: String) async throws -> DashboardCard
	/// The dates a period covers and what it's compared with (RC-1.2, RC-1.3).
	func cardDates(_ period: CardPeriod, today: String) async throws -> CardDates
	/// What a card's fix needs to know about an envelope before it asks (RC-4).
	func envelopeSorting(_ categoryID: String) async throws -> EnvelopeSorting
	/// A Monte Carlo card's run at `percentile` of the worst-first ranking, year by year.
	func monteCarloRun(_ widgetID: String, percentile: Double) async throws -> MonteCarloRun
	/// The run a runs-list row names, by its 0-based index.
	func monteCarloRunAt(_ widgetID: String, simulationIndex: UInt32) async throws -> MonteCarloRun
	/// A Monte Carlo card's runs, worst outcome first, and its depletion histogram.
	func monteCarloReport(_ widgetID: String) async throws -> MonteCarloReport
	/// Returns the new dashboard's id.
	@discardableResult
	func createDashboard(named name: String) async throws -> String
	func renameDashboard(_ id: String, to name: String) async throws
	/// Puts the dashboard before `before`, or last when it's `nil`.
	func moveDashboard(_ id: String, before: String?) async throws
	func deleteDashboard(_ id: String) async throws
	/// A saved report's settings with its filters.
	func reportDraft(_ id: String) async throws -> ReportDraft
	func previewReport(_ draft: ReportDraft, today: String) async throws -> CustomReportView
	func saveReport(_ draft: ReportDraft) async throws
	/// Returns the new report's id.
	@discardableResult
	func createReport(_ draft: ReportDraft) async throws -> String
	/// Active bills by next date, then paused and ended ones (R-BILL-1).
	func bills(today: String) async throws -> [BillSummary]
	/// How many years old the budget turns on `today`, or nil on any other day (CEL-2).
	func budgetAge(today: String) async throws -> UInt32?
	/// One bill for the editor, with its next dates.
	func bill(_ id: String, today: String) async throws -> BillDetail
	/// Unpaid occurrences of active bills through `today + days`, oldest first (R-BILL-3).
	func upcoming(days: UInt32, today: String) async throws -> [UpcomingBill]
	/// The Bills page's three figures and its cards (BL-6).
	func billsOverview(today: String) async throws -> BillsOverview
	/// The scheduled transactions on the Automations page (BL-7).
	func automationsOverview(today: String) async throws -> AutomationsOverview
	/// One month's payments and unpaid dates, by day (BL-8).
	func billsCalendar(_ month: Month, today: String) async throws -> BillsCalendar
	/// Uploaded bill icons, apart from the cards so a page never carries them.
	func billPictures() async throws -> [BillPicture]
	/// What the bill editor shows for a draft as it stands (BL-9). Nil `billID` for a new one.
	func billForm(_ billID: String?, _ bill: BillDraft, today: String) async throws -> BillForm
	/// Live rules in the order Actual runs them (R-RULE-2).
	func rules() async throws -> [RuleSentence]
	/// The rows "Apply to existing" would change, newest first.
	func rulePreview(_ source: RuleSource) async throws -> [RuleMatch]
	/// The name on every statement's header and on the tax summary (ST-3).
	func statementEntity() async throws -> StatementEntity
	/// Revenue and expenses by category group over inclusive `YYYY-MM-DD` dates (R-REP-7, ST-3).
	func incomeStatement(first: String, last: String) async throws -> IncomeStatement
	/// One year's Wrapped, or this year's to `today` (R-WRAP-1, FC-8).
	func wrapped(year: Int32, today: String) async throws -> WrappedReport
	/// The years whose Wrapped has data, newest first (FC-8, v18).
	func wrappedYears(today: String) async throws -> [Int32]
	/// The balance sheet at the end of `asOf`, `YYYY-MM-DD` (R-REP-7).
	func balanceSheet(asOf: String) async throws -> BalanceSheet
	/// Owner's equity over inclusive `YYYY-MM-DD` dates (R-REP-7).
	func ownersEquity(first: String, last: String) async throws -> OwnersEquity
	/// One tax year's buckets, detail, conflicts and CSVs (R-REP-8).
	func taxSummary(year: Int32) async throws -> TaxSummary
	/// Every envelope's tax bucket and every tag's meaning (TAX-9).
	func taxSetup() async throws -> TaxSetup
	/// The baseline and up to 3 what-ifs as of `today` (R-FC-1, R-FC-2, R-FC-4).
	func forecast(today: String, scenarioIDs: [String]) async throws -> Forecast
	/// Every what-if in the order it was made, with its events (R-FC-2).
	func scenarios(today: String) async throws -> [ScenarioSummary]
	/// Returns the new what-if's id. With `firstEvent`, the what-if and its
	/// first line are one undo step, and a refused line makes nothing (v17).
	@discardableResult
	func createScenario(named name: String, firstEvent: ScenarioChange?, today: String) async throws -> String
	/// Upgrade to Veritas features (docs/finance/migration.md): every
	/// suggestion, recomputed now. Writes nothing.
	/// `accountTypes` are the Accounts step's pending changes, applied to a copy
	/// before the suggestions are worked out (MIG-11).
	func migrationSuggestions(today: String, accountTypes: [PendingAccountType]) async throws -> [MigrationSuggestion]
	/// MIG-11.1: every open account's detected and chosen type. Writes nothing.
	func migrationAccounts(today: String, pending: [PendingAccountType]) async throws -> [MigrationAccount]
	/// ST-11.2: how Veritas counts one account.
	func accountType(_ accountID: String, today: String) async throws -> AccountTypeInfo
	/// ST-11.6: what moving the account to the other side of the budget would
	/// change. Writes nothing.
	func offBudgetFlipPreview(_ accountID: String, today: String) async throws -> OffBudgetFlipPreview
	/// GOAL-11.2: the Turn into Goal sheet's prefill, or its refusal.
	func goalOffer(categoryID: String, today: String) async throws -> GoalOffer
	func turnIntoGoal(_ request: GoalRequest) async throws
	/// GOAL-12.4: what turning a goal back into an envelope does.
	func envelopeOffer(goalID: String, today: String) async throws -> EnvelopeOffer
	func turnIntoEnvelope(goalID: String, groupID: String?, today: String) async throws -> MigrationRevert
	/// The ticked items with the Confirm figures for the user's edits (MIG-2.4).
	func migrationPreview(_ selection: MigrationSelection, today: String) async throws -> [MigrationSuggestion]
	/// The ticked items as one command and one undo step (MIG-1.5).
	func applyMigration(_ selection: MigrationSelection, today: String) async throws
	/// One item's Revert (MIG-2.3), or what the user must answer first.
	func revertMigration(key: String, groupID: String?, confirmed: Bool, today: String) async throws -> MigrationRevert
	func appliedMigrations() async throws -> [AppliedMigration]
	/// MIG-1.1 (#128): whether the sheet should offer itself now.
	func migrationOfferDue(today: String) async throws -> Bool
	/// Not an undo step (MIG-1.8).
	func markMigrationOffered() async throws
	/// "Don't suggest again", or bringing one back. Not an undo step.
	func setMigrationDismissed(_ key: String, dismissed: Bool) async throws
	/// Hides the one-time old-scale notice (CLS-12.20). Not an undo step.
	func dismissOldScaleNotice() async throws
	/// What every account shows beside its name (R-ACC, v27).
	func accountIdentities() async throws -> [AccountIdentityView]
	/// The emoji beside every category's name (R-ACC, v27).
	func categoryEmojis() async throws -> [CategoryEmojiView]
	/// D87: a redacted snapshot of the budget as JSON and Markdown (v44). Writes nothing.
	func aiSnapshot(_ options: AiSnapshotOptions, today: String, asOf: String) async throws -> AiSnapshotExport
	/// The id that names the budget's bridge folder; `nil` until the budget is saved.
	func budgetId() async throws -> String?
	/// Writes the read model an AI app's helper serves into the budget's bridge folder. Not an undo step.
	func writeBridgeView(folder: URL, options: AiSnapshotOptions, today: String, asOf: String) async throws
	/// Takes in the proposals other AI apps left in the inbox folder; refused files move to `refused`.
	func ingestBridgeInbox(inbox: URL, refused: URL) async throws -> BridgeIngest
	/// One undo step, "Add Suggestion".
	func importProposal(text: String, source: ProposalSource) async throws -> ProposalImported
	/// Newest first.
	func proposals() async throws -> [ProposalSummary]
	func proposalPendingChanges() async throws -> UInt32
	func proposal(id: String, today: String, picks: [ProposalPick]) async throws -> ProposalDetail
	/// One undo step, "Approve Suggestion", unless the card changed or needs the person's word first.
	func approveProposalChange(proposalId: String, changeId: String, picks: [ProposalPick], fingerprint: String, applyAnyway: Bool, today: String) async throws -> ProposalApproval
	/// One undo step, "Dismiss Suggestion".
	func rejectProposalChange(proposalId: String, changeId: String) async throws
	/// PROP-11: a month's group with only `checked` applied to its To Budget. `nil` when there's no group now.
	func proposalGroup(proposalId: String, month: Month, checked: [String], picks: [ProposalPick], today: String) async throws -> ProposalGroup?
	/// The checked changes of a group, all or none. One undo step, "Approve Suggestions".
	func approveProposalGroup(proposalId: String, month: Month, checked: [String], picks: [ProposalPick], fingerprint: String, today: String) async throws -> ProposalGroupApproval
	/// One undo step, "Dismiss Suggestions".
	func rejectProposalChanges(proposalId: String, changeIds: [String]) async throws
	/// Every change still waiting in a proposal. One undo step, "Dismiss Suggestions".
	func rejectWaitingChanges(proposalId: String) async throws
	/// One undo step, "Remove Suggestion".
	func removeProposal(id: String) async throws
}

/// Budgets as `.veritas` files (D85): new ones, imports, and files opened
/// from Finder, the open panel or the recent list.
public protocol BudgetLibrary: Sendable {
	/// Throws `DocumentError.copyOf` for a Finder copy or restored backup of a
	/// budget this Mac has: `openCopy` opens it once the person agrees.
	func open(document: URL) async throws -> any BudgetSession
	/// Opens a copy as a separate budget with an id of its own.
	func openCopy(document: URL) async throws -> any BudgetSession
	/// Reads an export into a budget that isn't saved yet.
	func readActualZip(_ zip: URL) async throws -> any BudgetDraft
	/// Makes a budget that isn't saved yet, for an import to fill.
	func draftBudget(_ budget: NewBudget) async throws -> any BudgetDraft
	/// Saves the new budget to `document` before returning.
	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession
	func currencies() async throws -> [CurrencyOption]
	/// Reads an amount the way every amount field does, arithmetic included.
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64
	/// Moves the file to the Trash, where it can be put back, forgets its
	/// settings on this Mac and removes the working copy of it.
	func trashBudget(document: URL, settings: any LocalBudgetSettings) async throws
	/// What a YNAB export would become, under the choices so far. There is no budget yet, so this isn't a session call.
	func ynabPreview(_ request: YnabRequest) async throws -> YnabPreview
	func readYnab(name: String, request: YnabRequest) async throws -> any BudgetDraft
	/// Hands over every budget whose file moved while no window had it open,
	/// all together, so two budgets that swapped names swap settings too.
	func followMoves(_ move: @escaping @Sendable ([BudgetMove]) -> Void) async
	/// Brings the settings of the budget `session` has open to `document`,
	/// where its file is now, and says where they are. Another budget's
	/// settings still under that path are set aside first, and while another
	/// budget's file or none is there, or it's in the Trash, these stay where they were.
	/// `last` is where the window last had them.
	func settleSettings(of session: any BudgetSession, at document: URL, from last: URL?, _ move: @escaping @Sendable ([BudgetMove]) -> Void) async -> URL
	/// Saves every working copy a crash left with unsaved commits, before
	/// any window opens one.
	func recoverUnsavedWork() async
	/// Throws `DocumentError.leasedElsewhere` when another Mac's lease says
	/// it has the file open; `.readOnly` and `.anyway` answer it.
	func open(document: URL, mode: OpenMode) async throws -> any BudgetSession
	func folderWatchState(for document: URL) -> FolderWatchState
	/// Throws `DocumentError.folderMismatch` when `folder` doesn't hold `document`.
	func grantFolder(_ folder: URL, for document: URL) async throws
	/// Renames the budget's file in its folder, and the budget with it.
	/// Throws `DocumentError.folderNeeded` when the sandbox needs the folder
	/// granted first, and `.refused` for a name that can't be used or is taken.
	func renameBudget(_ session: any BudgetSession, to name: String) async throws -> URL
	/// The person kept one version of a conflict. The other is written to
	/// `setAsideAt`, or to the next free set-aside name in the folder when
	/// `nil`, as a separate budget. Keeping this Mac's returns `session`,
	/// saving again; keeping the other closes `session` and returns one on
	/// the kept file.
	func resolveConflict(in session: any BudgetSession, keeping side: ConflictSide, setAsideAt: URL?) async throws -> ConflictResolution
	/// The budget's file and its folder are gone: saves go to `url` now.
	func saveElsewhere(_ session: any BudgetSession, at url: URL) async throws
	/// The working copies this Mac holds, one per bound file, for Settings › Backups › Budgets on this Mac.
	func storedBudgets() async -> [StoredBudget]
	/// Deletes a working copy, its binding, lock and snapshots. The `.veritas`
	/// file is never touched. A working copy a window has open is refused.
	/// `settings` keeps this Mac's settings for it while its file may be
	/// opened again, and drops them once the file is gone.
	func removeFromThisMac(id: String, settings: any LocalBudgetSettings) async throws
}

public enum OpenMode: Hashable, Sendable {
	case normal
	case asCopy
	/// Another Mac has it open: look without changing anything.
	case readOnly
	/// Another Mac has it open: edit anyway.
	case anyway
}

public struct ConflictResolution: Sendable {
	public let session: any BudgetSession
	/// Something the person should hear about after the choice went through.
	public let warning: String?

	public init(session: any BudgetSession, warning: String? = nil) {
		self.session = session
		self.warning = warning
	}
}

public extension BudgetLibrary {
	/// A library with no working copies of its own lists none.
	func storedBudgets() async -> [StoredBudget] { [] }

	func followMoves(_ move: @escaping @Sendable ([BudgetMove]) -> Void) async {}

	func settleSettings(of session: any BudgetSession, at document: URL, from last: URL?, _ move: @escaping @Sendable ([BudgetMove]) -> Void) async -> URL {
		if let last, BudgetMove(from: last, to: document).changesPath { move([BudgetMove(from: last, to: document)]) }
		return document
	}

	func removeFromThisMac(id: String, settings: any LocalBudgetSettings) async throws {
		throw FfiError.Io(message: "This library can't remove working copies.")
	}

	func ynabPreview(_ request: YnabRequest) async throws -> YnabPreview {
		throw FfiError.Invalid(message: "This library can't read a YNAB export.")
	}

	func draftBudget(_ budget: NewBudget) async throws -> any BudgetDraft {
		throw FfiError.Invalid(message: "This library can't make a budget to import into.")
	}

	func readActualZip(_ zip: URL) async throws -> any BudgetDraft {
		throw FfiError.Invalid(message: "This library can't import an Actual export.")
	}

	func readYnab(name: String, request: YnabRequest) async throws -> any BudgetDraft {
		throw FfiError.Invalid(message: "This library can't import a YNAB export.")
	}

	/// A library that doesn't say how to trash its budgets trashes nothing.
	func trashBudget(document: URL, settings: any LocalBudgetSettings) async throws {
		throw FfiError.Io(message: "We couldn't move \(document.lastPathComponent) to the Trash, so it's still in its folder. Drag it to the Trash in Finder instead.")
	}

	func openCopy(document: URL) async throws -> any BudgetSession {
		try await open(document: document)
	}

	func open(document: URL, mode: OpenMode) async throws -> any BudgetSession {
		mode == .asCopy ? try await openCopy(document: document) : try await open(document: document)
	}

	func folderWatchState(for document: URL) -> FolderWatchState { .unavailable }

	func grantFolder(_ folder: URL, for document: URL) async throws {}

	func renameBudget(_ session: any BudgetSession, to name: String) async throws -> URL {
		throw FfiError.Invalid(message: "This library can't rename budgets.")
	}

	func resolveConflict(in session: any BudgetSession, keeping side: ConflictSide, setAsideAt: URL?) async throws -> ConflictResolution {
		throw FfiError.Invalid(message: "This library has no conflicts to resolve.")
	}

	func saveElsewhere(_ session: any BudgetSession, at url: URL) async throws {
		throw FfiError.Invalid(message: "This library can't save budgets elsewhere.")
	}

	func recoverUnsavedWork() async {}
}

public extension BudgetSession {
	var closedInConflict: Bool { false }
	func savedGenerations() async -> Set<String> { [] }

	func maintainAddingInterest() async throws -> InterestAdded? {
		try await maintain()
		return nil
	}

	func performAddingInterest(_ command: Command) async throws -> InterestEffect? {
		try await perform(command)
		return nil
	}

	/// Test sessions keep no interest.
	func accountInterest(_ accountID: String, today: String) async throws -> AccountInterest {
		AccountInterest(home: .none, isOn: false, rate: nil, nextRate: nil, finding: nil, waiting: [], canAdd: InterestAdded(entries: 0, months: 0, month: nil), revised: [], comparison: nil, savings: nil, loan: nil)
	}

	func interestOverview(today: String) async throws -> InterestOverview {
		InterestOverview(accounts: [], waiting: 0, canAdd: InterestAdded(entries: 0, months: 0, month: nil))
	}

	func interestRates(_ accountID: String) async throws -> InterestRates { throw FfiError.Cancelled }
	func loanDetails(_ accountID: String, today: String) async throws -> LoanDetailsForm { throw FfiError.Cancelled }
	func loanDetailsPreview(_ accountID: String, details: LoanDetails, today: String) async throws -> LoanDetailsPreview { throw FfiError.Cancelled }
	func interestChanges(_ command: InterestCommand, today: String) async throws -> InterestChanges? { nil }
	func interestToAdd(_ command: InterestCommand, today: String) async throws -> LoanInterestToAdd? { nil }
	func loanStretchOverlap(_ accountID: String, old: String?, stretch: LoanStretch?, today: String) async throws -> LoanStretchOverlap? { nil }
	func interestCountedElsewhere(_ draft: TransactionDraft, editing id: String?) async throws -> InterestCountedElsewhere? { nil }
	func canFindInterestRate(_ accountID: String, today: String) async throws -> Bool { false }
	func interestAskDate(_ accountID: String, from: String, today: String) async throws -> String { throw FfiError.Cancelled }
	func findInterestRate(_ accountID: String, reading: InterestReading, today: String) async throws -> InterestAnswer { throw FfiError.Cancelled }
	func lostLoanInterest() async throws -> UInt32 { 0 }

	func undoStep() async throws -> String? {
		try await undo()
		return nil
	}

	func redoStep() async throws -> String? {
		try await redo()
		return nil
	}

	func actualExportReview(hasStatementPages: Bool) async throws -> ActualExportReview {
		ActualExportReview(withNoteLines: [], withoutNoteLines: [], hasNoteLines: false)
	}

	var actualEdits: [ActualEdit] { [] }

	func packetsAndPins() async throws -> PacketsAndPins { PacketsAndPins() }

	func retrySave() async {}
	func noticeShown(_ notice: DocumentNotice) async {}
	func willReload() async {}
	func putBackDocument() async throws {}

	func observeNotices(_ noticed: @escaping @Sendable () -> Void) async {}

	func budgetAge(today: String) async throws -> UInt32? { nil }

	/// Test sessions with no cards have an empty Wallet.
	func wallet(today: String) async throws -> WalletPage {
		WalletPage(leftOnGiftCards: nil, onTransitCards: nil, owedOnCreditCards: nil, cards: [])
	}

	func walletPicture(_ cardID: String) async throws -> Data? { nil }
	func cardDetails() async throws -> CardDetails {
		CardDetails(hasPassword: false, unlocked: false, locksAt: nil, saved: [])
	}

	func lockCards() async throws {}
	func cardDetail(_ cardID: String, field: CardDetailField) async throws -> String { throw CardDetailsError.NothingSaved }
	func setCardPassword(_ password: CardPassword) async throws -> Change { throw CardDetailsError.Unsupported }
	func unlockCards(_ password: CardPassword) async throws { throw CardDetailsError.NoPassword }
	func changeCardPassword(from old: CardPassword, to new: CardPassword) async throws -> Change { throw CardDetailsError.NoPassword }
	func eraseCardDetails() async throws -> Change { throw CardDetailsError.NoPassword }
	func perform(_ command: WalletCommand, number: CardDetailEdit, pin: CardDetailEdit, today: String) async throws -> Change { throw CardDetailsError.NoPassword }
	func cardChoices() async throws -> CardChoices {
		CardChoices(giftCards: .missing, envelopeIds: [], canBecomeCard: [], canHaveCredit: [], canHaveDebit: [])
	}

	func cardLoadSource(cardID: String?, kind: CardKind, envelopeID: String?, amount: Int64, date: String, today: String) async throws -> BudgetPlace? { nil }
	func cardEnvelopeChange(cardID: String, envelopeID: String?, today: String) async throws -> CardSetAside? { nil }
	func cardEffects() async throws -> CardEffects { CardEffects(setAsides: [], broughtBack: [], removedFaces: []) }
	func cardPreview(_ command: WalletCommand, today: String) async throws -> CardPreview { throw CancellationError() }
	func cardShortfall(cardID: String, amount: Int64, today: String) async throws -> Int64 { 0 }
	func cardLastPaidFrom(cardID: String) async throws -> String? { nil }

	/// Test sessions with no bills have nothing to count.
	func billsOverview(today: String) async throws -> BillsOverview {
		let none = BillFigure(low: 0, high: 0, about: false, noAmountCount: 0)
		let nothing = ScheduledPart(figure: none, count: 0, missedCount: 0, noAmountDates: 0)
		return BillsOverview(
			month: String(today.prefix(7)), through: today, leftToPay: none, comingIn: none, missedIncomeCount: 0, paid: 0,
			leftScheduled: nothing, comingInScheduled: nothing, paidScheduled: ScheduledPaid(amount: 0, count: 0),
			needsYou: [], comingUp: [], paychecks: [], paidCards: [], undated: [], paused: [], ended: [], endedPaychecks: []
		)
	}

	func automationsOverview(today: String) async throws -> AutomationsOverview {
		AutomationsOverview(through: today, needsYou: [], comingUp: [], undated: [], paused: [], finished: [])
	}

	func billsCalendar(_ month: Month, today: String) async throws -> BillsCalendar { BillsCalendar(month: month, days: []) }
	func billPictures() async throws -> [BillPicture] { [] }
	func billForm(_ billID: String?, _ bill: BillDraft, today: String) async throws -> BillForm {
		throw FfiError.Cancelled
	}

	/// Test sessions that never show tax buckets have none set.
	func taxSetup() async throws -> TaxSetup { TaxSetup(categories: [], tags: []) }

	func registerBalanceHistory(_ scope: RegisterScope, from: String, to: String) async throws -> BalanceHistory {
		guard case .account(let accountID) = scope else { throw FfiError.Invalid(message: "This session can't chart a combined register.") }
		return try await balanceHistory(accountID, from: from, to: to)
	}

	/// Test sessions chart every register from the start of the year before.
	func registerFirstDate(_ scope: RegisterScope, today: String) async throws -> String? {
		Month(date: today).map { "\($0.year - 1)-01-01" }
	}

	func startWatchingFolder() async {}

	func observeSaves(_ saved: @escaping @Sendable () -> Void) async {}

	func ynabTransferPairs() async throws -> [CsvTransferPair] { [] }

	/// Test sessions that never show the To Budget popover needn't answer it.
	func toBudgetActions(_ month: Month, today: String) async throws -> ToBudgetActions {
		throw FfiError.Invalid(message: "This session has no To Budget actions.")
	}

	/// Test sessions keep the range computed when the budget opened.
	func refreshBudgetRange(today: String) async throws {}

	func holdPreview(_ month: Month, amount: Int64, today: String) async throws -> HoldPreview? {
		throw FfiError.Invalid(message: "This session has no To Budget actions.")
	}

	/// Test sessions that add no gross paychecks have nothing to offer.
	func withholdingOffer(transactionID: String, today: String) async throws -> WithholdingOffer? { nil }

	/// Test sessions that edit no cards needn't answer these.
	func duplicateWidget(_ id: String) async throws -> String {
		throw FfiError.Invalid(message: "This session has no cards.")
	}

	func moveWidget(_ id: String, toPage page: String) async throws {
		throw FfiError.Invalid(message: "This session has no cards.")
	}

	func widgetPreview(_ id: String?, kind: WidgetKind, config: WidgetConfig?, today: String) async throws -> DashboardCard {
		throw FfiError.Invalid(message: "This session has no cards.")
	}

	func cardDates(_ period: CardPeriod, today: String) async throws -> CardDates {
		throw FfiError.Invalid(message: "This session has no cards.")
	}

	func envelopeSorting(_ categoryID: String) async throws -> EnvelopeSorting {
		throw FfiError.Invalid(message: "This session has no cards.")
	}

	/// Test sessions that open no Monte Carlo card needn't answer it.
	func monteCarloRun(_ widgetID: String, percentile: Double) async throws -> MonteCarloRun {
		throw FfiError.Invalid(message: "This session has no Monte Carlo runs.")
	}

	func monteCarloRunAt(_ widgetID: String, simulationIndex: UInt32) async throws -> MonteCarloRun {
		throw FfiError.Invalid(message: "This session has no Monte Carlo runs.")
	}

	func monteCarloReport(_ widgetID: String) async throws -> MonteCarloReport {
		throw FfiError.Invalid(message: "This session has no Monte Carlo runs.")
	}

	/// Test sessions that draw no account pictures needn't answer these.
	func accountIdentities() async throws -> [AccountIdentityView] { [] }
	func categoryEmojis() async throws -> [CategoryEmojiView] { [] }

	func aiSnapshot(_ options: AiSnapshotOptions, today: String, asOf: String) async throws -> AiSnapshotExport {
		throw FfiError.Invalid(message: "This session has no snapshot.")
	}

	func deletePreview(_ ids: [String]) async throws -> DeletePreview {
		DeletePreview(also: nil, reconciledAccounts: [])
	}

	/// Test sessions with no valued accounts value nothing.
	func assetValues(_ accountID: String) async throws -> [AssetValue] { [] }

	func assetValueStatus(_ accountID: String, today: String) async throws -> AssetValueStatus {
		AssetValueStatus(accountId: accountID, accountName: "", eligible: false, cadence: .off, latestValue: nil, latestDate: nil, dueDate: nil, overdue: false, badge: nil)
	}

	func overdueAssetValues(today: String) async throws -> [AssetValueStatus] { [] }

	func valueBelowZero(_ transactionID: String) async throws -> [ValueBelowZero] { [] }

	func valueBelowZeroForImport(_ command: Command) async throws -> [ValueBelowZero] { [] }

	func assetValuePreview(_ accountID: String, date: String, value: Int64, editing: String?, today: String) async throws -> AssetValuePreview {
		throw FfiError.Invalid(message: "This session has no asset values.")
	}

	func assetValueDeletePreview(_ valueID: String, today: String) async throws -> AssetValueDelete {
		AssetValueDelete(startingBalance: nil, effect: nil)
	}

	func assetValueNotes(today: String) async throws -> AssetValueNotes {
		AssetValueNotes(netWorthFootnote: nil, forecastNote: nil)
	}

	func assetStatementValue(_ accountID: String, file: Data, today: String) async throws -> AssetStatementValue {
		throw FfiError.Invalid(message: "This session reads no statements.")
	}

	func budgetId() async throws -> String? { nil }

	func writeBridgeView(folder: URL, options: AiSnapshotOptions, today: String, asOf: String) async throws {
		throw FfiError.Invalid(message: "This session has no bridge.")
	}

	func ingestBridgeInbox(inbox: URL, refused: URL) async throws -> BridgeIngest {
		throw FfiError.Invalid(message: "This session has no bridge.")
	}

	func importProposal(text: String, source: ProposalSource) async throws -> ProposalImported {
		throw FfiError.Invalid(message: "This session takes no proposals.")
	}

	func proposals() async throws -> [ProposalSummary] { [] }

	func proposalPendingChanges() async throws -> UInt32 { 0 }

	func proposal(id: String, today: String, picks: [ProposalPick]) async throws -> ProposalDetail {
		throw FfiError.Invalid(message: "This session takes no proposals.")
	}

	func approveProposalChange(proposalId: String, changeId: String, picks: [ProposalPick], fingerprint: String, applyAnyway: Bool, today: String) async throws -> ProposalApproval {
		throw FfiError.Invalid(message: "This session takes no proposals.")
	}

	func proposalGroup(proposalId: String, month: Month, checked: [String], picks: [ProposalPick], today: String) async throws -> ProposalGroup? { nil }

	func approveProposalGroup(proposalId: String, month: Month, checked: [String], picks: [ProposalPick], fingerprint: String, today: String) async throws -> ProposalGroupApproval {
		throw FfiError.Invalid(message: "This session takes no proposals.")
	}

	func rejectProposalChanges(proposalId: String, changeIds: [String]) async throws { throw FfiError.Invalid(message: "This session takes no proposals.") }

	func rejectWaitingChanges(proposalId: String) async throws { throw FfiError.Invalid(message: "This session takes no proposals.") }
	func rejectProposalChange(proposalId: String, changeId: String) async throws {
		throw FfiError.Invalid(message: "This session takes no proposals.")
	}

	func removeProposal(id: String) async throws {
		throw FfiError.Invalid(message: "This session takes no proposals.")
	}
}

extension ValueBelowZero: Identifiable {
	public var id: String { "\(accountId) \(date) \(message)" }
}
