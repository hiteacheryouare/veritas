import Foundation
import VeritasCore
import VeritasKit

/// A new budget as the core makes one: starter envelopes, a month with money in it, and writes that stick.
final class OnboardingSession: BudgetSession, @unchecked Sendable {
	static let income: Int64 = 300_000
	static let month = Month(year: 2026, month: 12)

	private struct Envelope {
		let id: String
		let name: String
		let kind: CategoryKind
		var hidden = false
	}

	private struct Group {
		let id: String
		let name: String
		var hidden = false
		var envelopes: [Envelope]
	}

	let name: String
	let canExport = false
	@Guarded var canUndo = false
	@Guarded private(set) var undone = 0
	@Guarded private(set) var redone = 0
	@Guarded var accountRows: [(id: String, name: String)] = [("checking", "Checking"), ("savings-account", "Savings")]
	@Guarded var closedAccounts: Set<String> = []
	@Guarded var billRows: [BillSummary] = []
	@Guarded private(set) var isClosed = false
	/// What's wrong with the budget's file, and what the next try at saving finds once its gate opens.
	@Guarded var notice: DocumentNotice?
	@Guarded var noticeAfterRetry: DocumentNotice?
	@Guarded var retryGate: ImportGate?
	/// Holds the next list of accounts until it's let go.
	@Guarded var accountsGate: ImportGate?
	@Guarded private(set) var commands: [Command] = []
	/// MIG-1.1: whether the core would say the upgrade offer is due.
	@Guarded var offerDue = false
	@Guarded var actualEdits: [ActualEdit] = []
	@Guarded var ynabPairs: [CsvTransferPair] = []
	/// Holds the workspace after the budget is open and before whoever asked for it has taken it.
	@Guarded var maintainGate: ImportGate?
	@Guarded private var budgets: [String: Int64] = [:]
	@Guarded private var groups: [Group] = [
		Group(id: "g-usual", name: "Usual Bills", envelopes: [
			Envelope(id: "rent", name: "Rent", kind: .expense),
			Envelope(id: "groceries", name: "Groceries", kind: .expense)
		]),
		Group(id: "g-fun", name: "Fun", envelopes: [
			Envelope(id: "dining", name: "Dining Out", kind: .expense),
			Envelope(id: "hobbies", name: "Hobbies", kind: .expense),
			Envelope(id: "misc", name: "Miscellaneous", kind: .expense)
		]),
		Group(id: "g-save", name: "Saving", envelopes: [
			Envelope(id: "savings", name: "Savings", kind: .savings),
			Envelope(id: "vacation", name: "Vacation Fund", kind: .savings),
			Envelope(id: "principal", name: "Loan Principal", kind: .debtPrincipal),
			Envelope(id: "interest", name: "Interest and Fees", kind: .expense)
		]),
		Group(id: "g-deductions", name: "Paycheck Deductions", envelopes: [
			Envelope(id: "tax", name: "Income Tax", kind: .expense)
		])
	]

	init(name: String = "My Budget") {
		self.name = name
	}

	var toBudget: Int64 { Self.income - budgets.values.reduce(0, +) }

	func hidden(_ id: String) -> Bool {
		groups.flatMap(\.envelopes).first { $0.id == id }?.hidden ?? false
	}

	func groupHidden(_ id: String) -> Bool {
		groups.first { $0.id == id }?.hidden ?? false
	}

	func overview() async throws -> BudgetOverview {
		let accounts = accountRows.map { SidebarAccount(id: $0.id, name: $0.name, balance: 0, isInactive: closedAccounts.contains($0.id)) }
		return BudgetOverview(name: name, document: URL(filePath: "/tmp/budgets/\(name)"), readOnly: nil, documentNotice: notice, canUndo: canUndo, canRedo: canUndo, accountGroups: [SidebarGroup(name: "Cash", accounts: accounts)])
	}

	func retrySave() async {
		guard let gate = retryGate else { return }
		retryGate = nil
		await gate.wait()
		notice = noticeAfterRetry
	}

	func accounts() async throws -> AccountList {
		if let gate = accountsGate {
			accountsGate = nil
			await gate.wait()
		}
		return AccountList(accounts: accountRows.map {
			AccountDetail(id: $0.id, name: $0.name, offBudget: false, closed: false, groupId: nil, cleared: 0, uncleared: 0, total: 0, note: nil, lastReconciled: nil)
		}, groups: [])
	}

	func budgetMonth(_ month: Month, today: String) async throws -> BudgetMonth {
		var sheetGroups = groups.map { group in
			EnvelopeGroup(id: group.id, name: group.name, isIncome: false, hidden: group.hidden, budgeted: 0, spent: 0, available: 0, envelopes: group.envelopes.map { envelope in
				var row = EnvelopeRow(id: envelope.id, name: envelope.name, hidden: envelope.hidden, budgeted: budgets[envelope.id] ?? 0, spent: 0, available: 0, carryover: false, tone: .neutral, fill: 0, note: nil)
				row.kind = envelope.kind
				return row
			})
		}
		let salary = EnvelopeRow(id: "salary", name: "Salary", hidden: false, budgeted: 0, spent: 0, available: 0, carryover: false, tone: .income, fill: 0, note: nil)
		sheetGroups.append(EnvelopeGroup(id: "income", name: "Income", isIncome: true, hidden: false, budgeted: 0, spent: 0, available: 0, envelopes: [salary]))
		var sheet = BudgetMonth(
			month: month, firstMonth: month, lastMonth: month,
			toBudget: toBudget, toBudgetTone: .neutral, income: Self.income, fromLastMonth: 0, overspentLastMonth: 0, budgeted: 0, forNextMonth: 0, spent: 0, available: 0,
			groups: sheetGroups, oldScaleNotice: nil
		)
		sheet.allAssigned = toBudget == 0
		return sheet
	}

	func perform(_ command: Command) async throws {
		commands.append(command)
		switch command {
		case .setCategoryHidden(let id, let hidden):
			update(envelope: id) { $0.hidden = hidden }
		case .setCategoryGroupHidden(let id, let hidden):
			if let index = groups.firstIndex(where: { $0.id == id }) { groups[index].hidden = hidden }
		case .setBudget(_, let id, let amount):
			budgets[id] = amount
		case .moveBudget(_, let amount, let from, let to):
			if let from { budgets[from, default: 0] -= amount }
			if let to { budgets[to, default: 0] += amount }
		case .createCategory(let groupID, let name):
			guard let index = groups.firstIndex(where: { $0.id == groupID }) else { return }
			groups[index].envelopes.append(Envelope(id: "new-\(name)", name: name, kind: .expense))
		default:
			break
		}
	}

	private func update(envelope id: String, _ change: (inout Envelope) -> Void) {
		for groupIndex in groups.indices {
			guard let index = groups[groupIndex].envelopes.firstIndex(where: { $0.id == id }) else { continue }
			change(&groups[groupIndex].envelopes[index])
		}
	}

	func bills(today: String) async throws -> [BillSummary] { billRows }

	func importPreview(_ request: ImportRequest) async throws -> ImportPreview {
		let row = ImportPreviewRow(
			index: 0, date: "2026-01-05", amount: -4_599, payee: "Fernwood Market", notes: nil, splitLines: 0,
			status: .new, defaultAction: .add, allowedActions: [.skip, .add]
		)
		return ImportPreview(
			provider: "ofx", statements: [ImportStatement(index: 0, label: "Checking", rows: 1)], statement: 0, rows: [row],
			losses: [], warnings: [], dateOrderAssumed: nil, ledgerBalance: nil, currencyMismatch: nil, startingBalanceDate: nil
		)
	}
	func migrationOfferDue(today: String) async throws -> Bool { offerDue }
	func migrationSuggestions(today: String, accountTypes: [PendingAccountType]) async throws -> [MigrationSuggestion] {
		offerDue ? [suggestion("goal:trip", .goal, name: "Trip", confidence: .preTicked, target: 100_000)] : []
	}
	func ynabTransferPairs() async throws -> [CsvTransferPair] { ynabPairs }
	func undo() async throws { undone += 1 }
	func redo() async throws { redone += 1 }
	func maintain() async throws {
		if let gate = maintainGate {
			maintainGate = nil
			await gate.wait()
		}
	}
	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async { isClosed = true }
}

final class OnboardingLibrary: BudgetLibrary, @unchecked Sendable {
	@Guarded private(set) var created: [NewBudget] = []
	@Guarded private(set) var imported: [URL] = []
	@Guarded private(set) var createdFromYnab: [String] = []
	@Guarded var ynabError: FfiError?
	/// What the core says about a budget the YNAB import just made.
	@Guarded var ynabOfferDue = false
	@Guarded var ynabPairs: [CsvTransferPair] = []
	/// What Actual changed in the next file imported, and whether the core offers the upgrade for it.
	@Guarded var importedEdits: [ActualEdit] = []
	@Guarded var importedOfferDue = false
	/// What each import read, and what the first saves of the next one throw.
	@Guarded private(set) var drafts: [ReadyDraft] = []
	@Guarded var saveErrors: [any Error] = []
	@Guarded private(set) var trashed: [URL] = []
	@Guarded var trashError: FfiError?
	@Guarded var session = OnboardingSession()
	@Guarded var stored: [StoredBudget] = []
	@Guarded var removalError: FfiError?
	@Guarded private(set) var removed: [String] = []
	@Guarded var importError: FfiError?
	/// Fails the import once `importGate` opens.
	@Guarded var importErrorAfterGate: FfiError?
	@Guarded var openError: FfiError?
	/// Holds the next import until it is opened, so a test can act while the workspace is mid-open.
	@Guarded var importGate: ImportGate?
	/// What the next budget it reads has in it.
	@Guarded var prepare: (@Sendable (OnboardingSession) -> Void)?
	/// Holds the next draft's save.
	@Guarded var saveGate: ImportGate?
	/// Handed to the next budget this library opens, so a test can act while it is open but not yet taken.
	@Guarded var openedGate: ImportGate?
	@Guarded var ynabGate: ImportGate?
	/// Holds the next file opened until it's let go.
	@Guarded var openGate: ImportGate?
	@Guarded var createError: FfiError?
	@Guarded var accountRows: [(id: String, name: String)]?

	func newBudgetDirectory() -> URL {
		URL(filePath: "/tmp/budgets/\(UUID().uuidString)", directoryHint: .isDirectory)
	}

	func open(document: URL) async throws -> any BudgetSession {
		if let gate = openGate {
			openGate = nil
			await gate.wait()
		}
		if let openError { throw openError }
		return session
	}

	func readActualZip(_ zip: URL) async throws -> any BudgetDraft {
		if let importError { throw importError }
		if let gate = importGate {
			importGate = nil
			await gate.wait()
		}
		if let importErrorAfterGate { throw importErrorAfterGate }
		imported.append(zip)
		let session = OnboardingSession(name: "Imported")
		session.actualEdits = importedEdits
		session.offerDue = importedOfferDue
		return draft(of: session)
	}

	func draftBudget(_ budget: NewBudget) async throws -> any BudgetDraft { draft(of: OnboardingSession(name: budget.name)) }

	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession {
		if let createError { throw createError }
		created.append(budget)
		session = OnboardingSession(name: budget.name)
		if let accountRows { session.accountRows = accountRows }
		prepare?(session)
		return session
	}

	func ynabPreview(_ request: YnabRequest) async throws -> YnabPreview { Self.cleanYnabPreview }

	private func draft(of session: OnboardingSession) -> ReadyDraft {
		session.maintainGate = openedGate
		openedGate = nil
		let draft = ReadyDraft(session)
		draft.saveErrors = saveErrors
		draft.saveGate = saveGate
		saveGate = nil
		prepare?(session)
		saveErrors = []
		drafts.append(draft)
		self.session = session
		return draft
	}

	func readYnab(name: String, request: YnabRequest) async throws -> any BudgetDraft {
		if let gate = ynabGate {
			ynabGate = nil
			await gate.wait()
		}
		if let ynabError { throw ynabError }
		createdFromYnab.append(name)
		let session = OnboardingSession(name: name)
		session.offerDue = ynabOfferDue
		session.ynabPairs = ynabPairs
		return draft(of: session)
	}

	func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }

	func storedBudgets() async -> [StoredBudget] { stored }

	func removeFromThisMac(id: String, settings: any LocalBudgetSettings) async throws {
		if let removalError { throw removalError }
		removed.append(id)
		stored.removeAll { $0.id == id }
	}

	func trashBudget(document: URL, settings: any LocalBudgetSettings) async throws {
		if let trashError { throw trashError }
		trashed.append(document)
		settings.forget(document)
	}
}

@MainActor
final class ImportGate {
	private var continuation: CheckedContinuation<Void, Never>?

	func wait() async {
		await withCheckedContinuation { continuation = $0 }
	}

	var isWaiting: Bool { continuation != nil }

	func open() {
		continuation?.resume()
		continuation = nil
	}
}

extension OnboardingLibrary {
	/// A YNAB export with nothing left to ask, so the sheet walks straight to Create.
	static var cleanYnabPreview: YnabPreview {
		YnabPreview(
			blockers: [],
			summary: YnabSummary(
				registerRecords: 6, imported: 6, refused: 0, accounts: 2, categories: 3,
				moneyIn: 250_000, moneyOut: 91_450, firstMonth: Month(year: 2026, month: 10), lastMonth: Month(year: 2026, month: 11)
			),
			losses: [], accounts: [], categories: [], incomeQuestion: nil, incomeGroup: "Income", incomeCategory: "Income", pickedIncome: nil,
			incomeCategories: ["Starting Balances", "Income"], groups: [], dateProof: .proven(format: .yearMonthDay), dateSamples: [],
			dateOrderUsed: .yearMonthDay, symbol: "$", findings: [], findingCount: 0, paymentReview: [], paymentTotal: 0, paymentText: "", refused: []
		)
	}
}

/// One of the budget's schedules, as the core lists it.
func filedBill(_ id: String, _ filing: BillFiling, isEnded: Bool = false) -> BillSummary {
	let isIncome = filing == .paycheck
	return BillSummary(
		id: id, name: id, payeeId: nil, payeeName: nil, accountId: nil, accountName: nil, categoryId: nil,
		scheduledAmount: isIncome ? 200_000 : -4_000, isIncome: isIncome, flow: isIncome ? .in : .out, autoPost: false, nextDate: "2027-02-01",
		state: isEnded ? .ended : .active, status: isEnded ? .completed : .upcoming, isEnded: isEnded, draft: nil, customRule: false, filing: filing, allowedFilings: [filing]
	)
}
