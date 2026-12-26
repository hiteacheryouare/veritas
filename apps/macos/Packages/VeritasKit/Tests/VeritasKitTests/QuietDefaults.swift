import Foundation
import VeritasCore
import VeritasKit

/// Test queries that don't exercise AI-6.17 let every question through.
extension ReadOnlyBudgetQueries {
	func periodGuard(question: String) async throws -> PeriodGuard { .clear }
	func assistantRoute(question: String, today: String) async throws -> AssistantRoute { .unrouted }
	func readOnlyKind() async throws -> ReadOnlyKind? { nil }
	func upcoming(days: UInt32, today: String) async throws -> [UpcomingBill] { [] }
	func bills(today: String) async throws -> [BillSummary] { [] }
}

/// No-op settings calls for test sessions that don't exercise them.
extension BudgetSession {
	func periodGuard(question: String) async throws -> PeriodGuard { .clear }
	func assistantRoute(question: String, today: String) async throws -> AssistantRoute { .unrouted }
	func backupStatus() async throws -> BackupStatus { .none }
	func setBackupFolder(_ folder: URL?) async throws {}
	func backUpNow(today: String) async throws {}
	func backUpIfDue(today: String, weekly: Bool) async throws -> BackupOutcome { .notDue }
	func integrityFindings() async throws -> [AuditFinding]? { [] }
	func snapshots() async throws -> [SnapshotInfo] { [] }
	func restoreSnapshot(id: String) async throws {}
	func retention() async throws -> Retention { Retention(hourly: 48, daily: 30, monthly: 12, operationDays: 30) }
	func setRetention(_ retention: Retention) async throws {}
	func budgetMonth(_ month: Month, today: String) async throws -> BudgetMonth { throw FfiError.Cancelled }
	/// One month at a time through the session's own `budgetMonth`, for sessions that only answer that.
	func budgetMonths(from first: Month, count: Int, today: String) async throws -> [BudgetMonth] {
		var months: [BudgetMonth] = []
		for offset in 0..<max(count, 1) {
			let sheet = try await budgetMonth(first.adding(months: offset), today: today)
			if !months.contains(where: { $0.month == sheet.month }) { months.append(sheet) }
		}
		return months
	}
	func perform(_ command: Command) async throws {}
	func importPreview(_ request: ImportRequest) async throws -> ImportPreview { throw FfiError.Cancelled }
	func csvMapper(_ request: CsvMapperRequest) async throws -> CsvMapperView { throw FfiError.Cancelled }
	func csvImportPreview(_ request: CsvImportRequest, choices: [ImportChoice]) async throws -> CsvImportPreview { throw FfiError.Cancelled }
	func csvTransferPairs(_ request: CsvPairsRequest) async throws -> [CsvTransferPair] { [] }
	func csvSavedMappings() async throws -> [CsvSavedMapping] { [] }
	func saveCsvMapping(_ request: CsvSaveMappingRequest) async throws {}
	func deleteCsvMapping(id: String) async throws {}
	func csvMappingsUnreadable() async throws -> Bool { false }
	func discardUnreadableCsvMappings() async throws {}
	func exportJson() async throws -> ExportedFile { throw FfiError.Cancelled }
	func exportCsv() async throws -> ExportedFile { throw FfiError.Cancelled }
	func exportYnabCsv(today: String) async throws -> ExportedFile { throw FfiError.Cancelled }
	func exportOfx(now: Int64) async throws -> ExportedFile { throw FfiError.Cancelled }
	func migrationSuggestions(today: String, accountTypes: [PendingAccountType]) async throws -> [MigrationSuggestion] { [] }
	func migrationAccounts(today: String, pending: [PendingAccountType]) async throws -> [MigrationAccount] { [] }
	func accountType(_ accountID: String, today: String) async throws -> AccountTypeInfo { throw FfiError.Cancelled }
	func offBudgetFlipPreview(_ accountID: String, today: String) async throws -> OffBudgetFlipPreview { throw FfiError.Cancelled }
	func goalOffer(categoryID: String, today: String) async throws -> GoalOffer { throw FfiError.Cancelled }
	func turnIntoGoal(_ request: GoalRequest) async throws { throw FfiError.Cancelled }
	func envelopeOffer(goalID: String, today: String) async throws -> EnvelopeOffer { throw FfiError.Cancelled }
	func turnIntoEnvelope(goalID: String, groupID: String?, today: String) async throws -> MigrationRevert { throw FfiError.Cancelled }
	func applyMigration(_ selection: MigrationSelection, today: String) async throws {}
	func migrationPreview(_ selection: MigrationSelection, today: String) async throws -> [MigrationSuggestion] { [] }
	func revertMigration(key: String, groupID: String?, confirmed: Bool, today: String) async throws -> MigrationRevert {
		.reverted(change: Change(entities: [], everything: false), notes: [])
	}
	func appliedMigrations() async throws -> [AppliedMigration] { [] }
	func migrationOfferDue(today: String) async throws -> Bool { false }
	func markMigrationOffered() async throws {}
	func dismissOldScaleNotice() async throws {}
	func setMigrationDismissed(_ key: String, dismissed: Bool) async throws {}
	func goals(today: String) async throws -> GoalList { GoalList(goals: [], oldScaleNotice: nil) }
	func closePreview(_ categoryID: String, rows: [SplitDraft], moveLaterTo: BudgetPlace?, today: String) async throws -> ClosePreview {
		ClosePreview(
			split: SplitPreview(balance: 0, unassigned: 0, rows: [], ready: true), laterBudget: [], laterTotal: 0,
			laterDefault: BudgetPlace(categoryId: nil), belowZero: nil, schedules: [], rules: [], holdsNothing: true
		)
	}
	func coverPreview(_ categoryID: String, month: Month, rows: [SplitDraft], today: String) async throws -> CoverPreview {
		CoverPreview(split: SplitPreview(balance: 0, unassigned: 0, rows: [], ready: true), laterShortfall: nil)
	}
	func archivedBalances(today: String) async throws -> [ArchivedBalance] { [] }
	func categoryHistory(_ categoryID: String) async throws -> CategoryHistory {
		CategoryHistory(transactions: 0, budgetedMonths: 0, taxBucket: nil)
	}
	func netProfit(first: Month, last: Month) async throws -> NetProfitReport { throw FfiError.Cancelled }
	func netProfitPeriod(first: String, last: String) async throws -> NetProfitPeriod { throw FfiError.Cancelled }
	func budgetHabits(today: String) async throws -> BudgetHabits { throw FfiError.Cancelled }
	func adviceFigures(today: String) async throws -> AdviceFigures { throw FfiError.Cancelled }
	func spendingByCategory(first: String, last: String) async throws -> CategoryBreakdown { throw FfiError.Cancelled }
	func netWorth(first: Month, last: Month) async throws -> [NetWorthMonth] { [] }
	func cashFlow(first: Month, last: Month) async throws -> [CashFlowColumn] { [] }
	func cashFlowStatement(first: String, last: String) async throws -> CashFlowColumn { throw FfiError.Cancelled }
	func sankey(first: String, last: String) async throws -> SankeyReport { throw FfiError.Cancelled }
	func reportTransactions(_ drill: ReportDrill) async throws -> [ReportTransaction] { [] }
	func customReports() async throws -> [CustomReportItem] { [] }
	func customReport(_ id: String, today: String) async throws -> CustomReportView { throw FfiError.Cancelled }
	func previewCustomReport(_ settings: CustomReportSettings, today: String) async throws -> CustomReportView { throw FfiError.Cancelled }
	func dashboards(today: String) async throws -> [DashboardPage] { [] }
	var canEditDashboards: Bool { false }
	func accounts() async throws -> AccountList { AccountList(accounts: [], groups: []) }
	func accountTotals(today: String) async throws -> AccountTotals { AccountTotals(onBudget: 0, offBudget: 0, netWorth: 0, gap: nil) }
	func register(_ scope: RegisterScope, filter: RegisterFilter, sort: RegisterSort, offset: UInt64, limit: UInt64) async throws -> RegisterPage { RegisterPage(total: 0, rows: []) }
	func registerTotals(_ scope: RegisterScope, filter: RegisterFilter) async throws -> RegisterTotals { RegisterTotals(balance: 0, cleared: 0, uncleared: 0, filtered: nil) }
	func registerRow(_ id: String) async throws -> RegisterRow { throw FfiError.NotFound(entity: "transaction", id: id) }
	func canMakeTransfer(_ ids: [String]) async throws -> Bool { false }
	func payees() async throws -> [PayeeDetail] { [] }
	func payeeMemory(_ payeeID: String) async throws -> PayeeMemory? { nil }
	func reconciliation(_ accountID: String, statementBalance: Int64) async throws -> Reconciliation { Reconciliation(cleared: 0, difference: statementBalance, offersAdjustment: true) }
	func dashboardSheets(today: String) async throws -> [DashboardSheet] { try await dashboards(today: today).map(DashboardSheet.init) }
	func addWidget(page: String, kind: WidgetKind, x: Int64, y: Int64, width: Int64, height: Int64, config: WidgetConfig) async throws -> String { "" }
	func removeWidget(_ id: String) async throws {}
	func setWidgetConfig(_ id: String, _ config: WidgetConfig) async throws {}
	func createDashboard(named name: String) async throws -> String { "" }
	func renameDashboard(_ id: String, to name: String) async throws {}
	func moveDashboard(_ id: String, before: String?) async throws {}
	func deleteDashboard(_ id: String) async throws {}
	func reportDraft(_ id: String) async throws -> ReportDraft { ReportDraft(settings: try await customReport(id, today: "").settings) }
	func previewReport(_ draft: ReportDraft, today: String) async throws -> CustomReportView { try await previewCustomReport(draft.settings, today: today) }
	func saveReport(_ draft: ReportDraft) async throws { try await perform(.saveCustomReport(settings: draft.settings)) }
	func createReport(_ draft: ReportDraft) async throws -> String { "" }
	func bills(today: String) async throws -> [BillSummary] { [] }
	func bill(_ id: String, today: String) async throws -> BillDetail { throw FfiError.NotFound(entity: "schedule", id: id) }
	func upcoming(days: UInt32, today: String) async throws -> [UpcomingBill] { [] }
	func rules() async throws -> [RuleSentence] { [] }
	func rulePreview(_ source: RuleSource) async throws -> [RuleMatch] { [] }
	func statementEntity() async throws -> StatementEntity { StatementEntity(name: "Home", customName: nil) }
	func incomeStatement(first: String, last: String) async throws -> IncomeStatement { throw FfiError.Invalid(message: "no income statement in this fake") }
	func wrapped(year: Int32, today: String) async throws -> WrappedReport { throw FfiError.Invalid(message: "no Wrapped in this fake") }
	func wrappedYears(today: String) async throws -> [Int32] { [] }
	func balanceSheet(asOf: String) async throws -> BalanceSheet { throw FfiError.Invalid(message: "no balance sheet in this fake") }
	func ownersEquity(first: String, last: String) async throws -> OwnersEquity { throw FfiError.Invalid(message: "no owner's equity in this fake") }
	func taxSummary(year: Int32) async throws -> TaxSummary { throw FfiError.Invalid(message: "no tax summary in this fake") }
	func forecast(today: String, scenarioIDs: [String]) async throws -> Forecast { throw FfiError.Invalid(message: "no forecast in this fake") }
	func budgetSuggestions(today: String) async throws -> SuggestionList { throw FfiError.Invalid(message: "no suggestions in this fake") }
	func scenarios(today: String) async throws -> [ScenarioSummary] { [] }
	func createScenario(named name: String, firstEvent: ScenarioChange?, today: String) async throws -> String { "" }
	var canPlanTransfers: Bool { false }
	func transferPreview(from: String, to: String, amount: Int64) async throws -> TransferPreview { throw FfiError.Cancelled }
	func kindTarget(_ kind: CategoryKind) async throws -> KindTarget { .none }
	func kindChangePreview(_ categoryID: String, kind: CategoryKind) async throws -> UInt64 { 0 }
	func setCategoryKind(_ categoryID: String, kind: CategoryKind) async throws {}
	func kindCategoryPlan(_ kind: CategoryKind) async throws -> KindCategoryPlan { KindCategoryPlan(groupName: "Debt", groupIsHidden: false) }
	func createKindCategory(kind: CategoryKind, name: String, unhideGroup: Bool) async throws -> String { "" }
	func balanceHistory(_ accountID: String, from: String, to: String) async throws -> BalanceHistory { BalanceHistory(points: [], change: nil) }
	func tags() async throws -> [TagSummary] { [] }
	func suggestTags(text: String, cursor: UInt32) async throws -> TagCompletion? { nil }
	func loanTerms(_ accountID: String) async throws -> LoanTerms? { nil }
	func setLoanTerms(_ accountID: String, _ terms: LoanTerms) async throws {}
	func createAccount(_ account: NewAccount, loan: LoanTerms?) async throws -> String { "" }
	func loanPaymentDefaults(_ loanAccountID: String, today: String) async throws -> LoanPaymentDefaults { LoanPaymentDefaults.filled() }
	func loanPaymentPreview(_ loanAccountID: String, date: String, total: Int64, interest: Int64, escrow: Int64, fees: Int64) async throws -> LoanPaymentPreview {
		throw FfiError.Cancelled
	}
	func recordLoanPayment(_ payment: LoanPaymentDraft) async throws {}
	func evaluateRate(_ text: String, style: NumberStyle) async throws -> Int64 { 0 }
}

extension LoanPaymentDefaults {
	static func filled(
		fromAccountId: String? = nil, total: Int64? = nil, interest: Int64? = nil, escrow: Int64? = nil,
		principalCategoryId: String? = nil, interestCategoryId: String? = nil, escrowCategoryId: String? = nil
	) -> LoanPaymentDefaults {
		LoanPaymentDefaults(
			fromAccountId: fromAccountId, total: total, interest: interest, escrow: escrow,
			principalCategoryId: principalCategoryId, interestCategoryId: interestCategoryId, escrowCategoryId: escrowCategoryId
		)
	}
}
