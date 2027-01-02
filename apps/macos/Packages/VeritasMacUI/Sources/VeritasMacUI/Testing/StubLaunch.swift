#if DEBUG
import Foundation
import VeritasCore
import VeritasKit

/// UI tests launch the app with `-VeritasStub empty` or `-VeritasStub open`, plus
/// optionally `-VeritasStubReadOnly <kind>`, `-VeritasStubImportError <kind>`,
/// `-VeritasStubFindings YES`, `-VeritasStubBackupProblem YES` or
/// `-VeritasStubHideDecimals YES`, or `-VeritasStubYnabRegister YES` (the CSV
/// mapper says the file is a YNAB register). `-VeritasStubConflict YES` opens
/// the budget with the conflict sheet up, `-VeritasStubLease <device>` has
/// another Mac's lease on it, and `-VeritasStubFolderGrant YES` lets
/// its folder be watched (`-VeritasStubWrongFolder YES` picks another folder
/// first). `-VeritasStubOtherMacSaves YES` lets the test save the budget
/// from another Mac (`StubOtherMac`). `StubTroubles` has the failures. The stub keeps
/// the UI tests independent of fixtures, file panels and the sandbox.
/// `-VeritasToday YYYY-MM-DD` pins the app's clock to that day, and only on a stub launch.
struct StubLaunch {
	static let budgetDocument = URL(filePath: "/Users/Shared/Budgets/Household.veritas")
	static let zip = URL(filePath: "/Users/Shared/Budgets/Budget.zip")
	static let backupFolder = URL(filePath: "/Users/Shared/Budgets/Backups", directoryHint: .isDirectory)

	static let current: StubLaunch? = launch(defaults: .standard, arguments: ProcessInfo.processInfo.arguments, pin: AppClock.pin)

	static func launch(defaults: UserDefaults, arguments: [String], pin: (String) -> Void) -> StubLaunch? {
		let launch = StubLaunch(defaults: defaults, arguments: arguments)
		if let day = launch?.pinnedDay { pin(day) }
		return launch
	}

	let opensBudgetOnLaunch: Bool
	let library: StubLibrary
	let pinnedDay: String?

	init?(defaults: UserDefaults, arguments: [String]) {
		guard let mode = defaults.string(forKey: "VeritasStub") else { return nil }
		opensBudgetOnLaunch = mode == "open"
		pinnedDay = arguments.firstIndex(of: "-VeritasToday").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
		library = StubLibrary(
			readOnly: defaults.string(forKey: "VeritasStubReadOnly").flatMap(Self.readOnlyKind),
			importError: defaults.string(forKey: "VeritasStubImportError").flatMap(Self.error),
			hasFindings: defaults.bool(forKey: "VeritasStubFindings"),
			backupFails: defaults.bool(forKey: "VeritasStubBackupProblem"),
			hidesDecimals: defaults.bool(forKey: "VeritasStubHideDecimals"),
			hasConflict: defaults.bool(forKey: "VeritasStubConflict"),
			leasedBy: defaults.string(forKey: "VeritasStubLease"),
			folders: defaults.bool(forKey: "VeritasStubFolderGrant") ? StubFolders() : nil,
			otherMac: defaults.bool(forKey: "VeritasStubOtherMacSaves") ? StubOtherMac() : nil,
			troubles: StubTroubles(defaults: defaults),
			interest: defaults.string(forKey: "VeritasStubInterest").flatMap(StubInterest.Scene.init) ?? .plain
		)
	}

	private static func readOnlyKind(_ name: String) -> ReadOnlyKind? {
		switch name {
		case "newerActualVersion": .newerActualVersion
		case "trackingBudget": .trackingBudget
		case "openElsewhere": .openElsewhere
		case "auditFailed": .auditFailed
		case "newerVeritasSchema": .newerVeritasSchema
		default: nil
		}
	}

	private static func error(_ name: String) -> FfiError? {
		switch name {
		case "upgradeInActualFirst": .UpgradeInActualFirst(required: "26.12.0")
		case "notAnActualBudget": .NotAnActualBudget(message: "The zip has no db.sqlite.")
		case "storage": .Storage(message: "disk I/O error")
		case "io": .Io(message: "Can't read /Users/Shared/Budgets/Budget.zip. Check that the file still exists.")
		case "internal": .Internal(message: "stub bug")
		case "auditFailed": .AuditFailed(violations: 2)
		default: nil
		}
	}
}

/// The working copies Settings › Backups › Budgets on this Mac lists: clean ones whose file is there or isn't, ones holding changes the file lacks, and one a window has open.
final class StubStorage: @unchecked Sendable {
	private let lock = NSLock()
	private var list = [
		StoredBudget(id: "stub-cabin", name: "Cabin", documentPath: "/Users/Shared/Budgets/Cabin.veritas", fileExists: true, lastSaved: Date(timeIntervalSince1970: 1_790_000_000), bytes: 2_400_000, isOpen: false),
		StoredBudget(id: "stub-archive", name: "Archive", documentPath: "/Volumes/Backup Drive/Archive.veritas", fileExists: false, lastSaved: Date(timeIntervalSince1970: 1_780_000_000), bytes: 18_000_000, isOpen: false),
		StoredBudget(id: "stub-boat", name: "Boat", documentPath: "/Volumes/Backup Drive/Boat.veritas", fileExists: false, lastSaved: Date(timeIntervalSince1970: 1_785_000_000), bytes: 3_100_000, isOpen: false, hasUnsavedWork: true),
		StoredBudget(id: "stub-lake", name: "Lake", documentPath: "/Users/Shared/Budgets/Lake.veritas", fileExists: true, lastSaved: Date(timeIntervalSince1970: 1_786_000_000), bytes: 1_200_000, isOpen: false, hasUnsavedWork: true),
		StoredBudget(id: "stub-garden", name: "Garden", documentPath: "/Users/Shared/Budgets/Garden.veritas", fileExists: true, lastSaved: Date(timeIntervalSince1970: 1_787_000_000), bytes: 900_000, isOpen: true)
	]

	var budgets: [StoredBudget] { lock.withLock { list } }

	func remove(_ id: String) {
		lock.withLock { list.removeAll { $0.id == id } }
	}
}

struct StubLibrary: BudgetLibrary {
	let readOnly: ReadOnlyKind?
	let importError: FfiError?
	var hasFindings = false
	var backupFails = false
	var hidesDecimals = false
	var hasConflict = false
	var leasedBy: String?
	var folders: StubFolders?
	var otherMac: StubOtherMac?
	var troubles = StubTroubles()
	var interest = StubInterest.Scene.plain
	var hasLongNames = false

	static let leaseSince = Date().addingTimeInterval(-3_600)
	let storage = StubStorage()

	func storedBudgets() async -> [StoredBudget] { storage.budgets }

	func removeFromThisMac(id: String, settings: any LocalBudgetSettings) async throws { storage.remove(id) }

	func trashBudget(document: URL, settings: any LocalBudgetSettings) async throws { settings.forget(document) }

	func open(document: URL) async throws -> any BudgetSession {
		if let leasedBy { throw DocumentError.leasedElsewhere(device: leasedBy, since: Self.leaseSince) }
		return session()
	}

	func open(document: URL, mode: OpenMode) async throws -> any BudgetSession {
		switch mode {
		case .normal: try await open(document: document)
		case .readOnly: StubSession(readOnly: .openOnAnotherMac)
		case .anyway, .asCopy: session()
		}
	}

	private func session() -> StubSession {
		let session = StubSession(readOnly: readOnly, hasFindings: hasFindings, backupFails: backupFails, hidesDecimals: hidesDecimals)
		session.troubles = troubles
		session.interestStore.scene = interest
		session.upgradeStore.hasLongNames = hasLongNames
		session.interestStore.payment = session.lastLoanPayment
		if let booked = interest.bookedUnpaid { session.accountStore.addLoanInterest(booked, on: StubInterest.unpaidDate, notes: "Unpaid interest to match Loan details", cleared: interest == .unpaidBooked) }
		if let charge = interest.bankCharge { session.accountStore.addLoanCharge(charge, on: "2026-10-14") }
		if let october = interest.octoberAdded { session.accountStore.addLoanInterest(october, on: "2026-10-31") }
		if let later = interest.laterPayment { session.accountStore.addLoanPayment(41_200, on: later, notes: "Debt paydown 383.35, interest 28.65") }
		if hasConflict { session.raiseConflict() }
		if let otherMac {
			session.otherMac = otherMac
			if otherMac.hasSaved { session.receiveOtherMacsSave() }
		}
		return session
	}

	func folderWatchState(for document: URL) -> FolderWatchState {
		folders?.state ?? .unavailable
	}

	func grantFolder(_ folder: URL, for document: URL) async throws {
		guard FolderGrants.holds(folder, document) else { throw DocumentError.folderMismatch(name: document.lastPathComponent) }
		folders?.state = .watching
	}

	func renameBudget(_ session: any BudgetSession, to name: String) async throws -> URL {
		if let problem = DocumentNames.renameProblem(name) { throw DocumentError.refused(problem) }
		guard let stub = session as? StubSession else { throw FfiError.Invalid(message: "Not the stub's budget.") }
		if stub.readOnly != nil { throw DocumentError.refused(DocumentWords.renameReadOnly) }
		return stub.rename(to: DocumentNames.renameTarget(name))
	}

	func saveElsewhere(_ session: any BudgetSession, at document: URL) async throws {
		(session as? StubSession)?.troubles.solve()
	}

	func resolveConflict(in session: any BudgetSession, keeping side: ConflictSide, setAsideAt: URL?) async throws -> ConflictResolution {
		guard let stub = session as? StubSession else { throw FfiError.Invalid(message: "Not the stub's budget.") }
		stub.keep(side)
		return ConflictResolution(session: stub)
	}

	func readActualZip(_ zip: URL) async throws -> any BudgetDraft {
		if let importError { throw importError }
		let session = StubSession(readOnly: readOnly, hasFindings: hasFindings, backupFails: backupFails, hidesDecimals: hidesDecimals)
		session.upgradeStore.hasLongNames = hasLongNames
		return StubDraft(session: session)
	}

	func draftBudget(_ budget: NewBudget) async throws -> any BudgetDraft {
		StubDraft(session: StubSession(readOnly: readOnly, name: budget.name, groups: []))
	}

	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession {
		let accounts = budget.accounts.enumerated().map { index, account in
			(account.type.group, SidebarAccount(id: "new-\(index)", name: account.name, balance: account.isOwedBalance))
		}
		let groups = VeritasCore.AccountGroup.allCases.compactMap { group -> SidebarGroup? in
			let members = accounts.filter { $0.0 == group }.map(\.1)
			return members.isEmpty ? nil : SidebarGroup(name: group.title, accounts: members, isLiability: group == .credit || group == .loans, isLoans: group == .loans)
		}
		return StubSession(readOnly: readOnly, name: budget.name, groups: groups)
	}

	func ynabPreview(_ request: YnabRequest) async throws -> YnabPreview { StubYnab.preview(request) }

	func readYnab(name: String, request: YnabRequest) async throws -> any BudgetDraft {
		StubDraft(session: StubSession(readOnly: readOnly, name: name, groups: StubYnab.sidebar(request)))
	}

	func currencies() async throws -> [CurrencyOption] {
		[
			CurrencyOption(code: "USD", name: "US Dollar", symbol: "$", numberStyle: .commaDot),
			CurrencyOption(code: "EUR", name: "Euro", symbol: "€", numberStyle: .dotComma),
			CurrencyOption(code: "CHF", name: "Swiss Franc", symbol: "Fr.", numberStyle: .apostropheDot)
		]
	}

	/// Plain decimals only. The real reader is the core's.
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 {
		let plain = text.replacing(",", with: "").trimmingCharacters(in: .whitespaces)
		guard plain.wholeMatch(of: /-?\d+(\.\d+)?/) != nil, let value = Decimal(string: plain) else {
			throw FfiError.Invalid(message: "Can't read \(text) as an amount. Fix it or clear it.")
		}
		return NSDecimalNumber(decimal: value * 100).int64Value
	}
}

/// A budget the stub read and hasn't saved.
final class StubDraft: BudgetDraft {
	let session: any BudgetSession

	init(session: any BudgetSession) { self.session = session }

	func save(to document: URL) async throws -> any BudgetSession { session }
	func discard() async {}
}

/// Whether the stub's folder is watched, across the windows of one launch.
final class StubFolders: @unchecked Sendable {
	private let lock = NSLock()
	private var stored = FolderWatchState.notWatching

	var state: FolderWatchState {
		get { lock.withLock { stored } }
		set { lock.withLock { stored = newValue } }
	}
}

/// The four preferences the Settings controls change on their own (CLS-12.24). A nil field is whatever the stub's budget already has. Choosing a currency with a code clears them (CLS-12.23); None keeps them.
private struct StubFormatChoices {
	var style: NumberStyle?
	var hideDecimals: Bool?
	var symbolFirst: Bool?
	var symbolSpace: Bool?

	var isSet: Bool { style != nil || hideDecimals != nil || symbolFirst != nil || symbolSpace != nil }

	func applied(to base: NumberFormat) -> NumberFormat {
		NumberFormat(
			currency: base.currency, style: style ?? base.style, hideDecimals: hideDecimals ?? base.hideDecimals,
			symbolFirst: symbolFirst ?? base.symbolFirst, symbolSpace: symbolSpace ?? base.symbolSpace
		)
	}
}

final class StubSession: BudgetSession, @unchecked Sendable {
	let readOnly: ReadOnlyKind?
	let name: String
	/// The sample household, as against a budget a test created or imported, which keeps its own accounts.
	let isSample: Bool
	let accountGroups: [SidebarGroup]
	let hasFindings: Bool
	let backupFails: Bool
	let hidesDecimals: Bool
	/// What an account waits for before it's added, for a test that holds one open.
	var beforeAccountAdded: (@Sendable () async -> Void)?
	private let lock = NSLock()
	private var renamedTo: String?
	private var backup = BackupStatus.none
	private var snapshotList = [
		SnapshotInfo(id: "hourly", takenAt: "2026-11-11T15:00:00Z", reason: .hourly),
		SnapshotInfo(id: "open", takenAt: "2026-11-11T14:00:00Z", reason: .open)
	]
	private var keep = Retention(hourly: 48, daily: 30, monthly: 12, operationDays: 30)
	/// What Settings, Currency chose; until then the stub is the US dollar budget it always was.
	private var chosenCurrency: Currency?
	/// What Settings, Number format and the symbol controls set since.
	private var formatChoices = StubFormatChoices()
	/// The steps `perform` took, so UI tests can read the Edit menu. Undo and Redo move a
	/// step between them and put back its rules and tax setup; the rest of the stub's data stays as it is.
	private var undoSteps: [Step] = []
	private var redoSteps: [Step] = []

	private struct Step {
		let name: String
		/// The rules and tax setup from the other side of the step.
		let rules: [RuleSentence]
		let tax: StubTaxSetup.State
		let packetsAndPins: PacketsAndPins
	}
	private var conflict: DocumentConflict?
	/// Which version the conflict sheet kept, so UI tests can read it back.
	private(set) var kept: ConflictSide?
	var otherMac: StubOtherMac?
	private var hasOtherMacsSave = false
	var troubles = StubTroubles()
	let budget = StubBudget()
	private let reports = StubReports()
	fileprivate let accountStore = StubAccounts()
	private lazy var valueStore = StubValuations { [accountStore] id in accountStore.accounts.first { $0.id == id }?.name }
	private lazy var dashboardStore = StubDashboards(reports: reports, own: StubOwnCards(
		kind: { [accountStore] in accountStore.storedKind(of: $0) }, bills: { [billStore] in billStore.overview() },
		automations: { [billStore] in billStore.automations() }, goals: { [budget] in budget.goals }
	))
	private let billStore = StubBills()
	private let ruleStore = StubRules()
	private let forecastStore = StubForecast()
	fileprivate let upgradeStore = StubUpgrade()
	private let identityStore = StubIdentity()
	private let csvStore = StubCsv()
	private let proposalStore = StubProposals()
	private let taxSetupStore = StubTaxSetup()
	let interestStore = StubInterest()
	private var arranged = PacketsAndPins()

	init(readOnly: ReadOnlyKind?, hasFindings: Bool = false, backupFails: Bool = false, hidesDecimals: Bool = false) {
		self.readOnly = readOnly
		self.hasFindings = hasFindings
		self.backupFails = backupFails
		self.hidesDecimals = hidesDecimals
		name = "Household"
		isSample = true
		accountGroups = [
			SidebarGroup(name: "Cash", accounts: [SidebarAccount(id: "checking", name: "Checking", balance: 0)]),
			SidebarGroup(name: "Credit", accounts: [SidebarAccount(id: "visa", name: "Credit card", balance: 0)], isLiability: true)
		]
	}

	init(readOnly: ReadOnlyKind?, name: String, groups: [SidebarGroup]) {
		self.readOnly = readOnly
		self.name = name
		isSample = false
		accountGroups = groups
		hasFindings = false
		backupFails = false
		hidesDecimals = false
	}

	let canExport = true

	/// What the budget shows now. None keeps the other four preferences as they were, as the core does (CLS-12.23).
	private static func shownFormat(chosen: Currency?, choices: StubFormatChoices, hidingDecimals: Bool) -> NumberFormat {
		choices.applied(to: chosen.map(numberFormat(of:)) ?? defaultFormat(hidingDecimals: hidingDecimals))
	}

	static let hiddenDecimals = defaultFormat(hidingDecimals: true)
	static func defaultFormat(hidingDecimals: Bool) -> NumberFormat {
		NumberFormat(currency: "USD", style: .commaDot, hideDecimals: hidingDecimals, symbolFirst: true, symbolSpace: false)
	}
	static let dollar = Currency(code: "USD", name: "US Dollar", symbol: "$", decimalPlaces: 2, numberFormat: .commaDot, symbolFirst: true)

	func raiseConflict() {
		let folder = StubLaunch.budgetDocument.deletingLastPathComponent()
		let conflict = DocumentConflict(
			name: "Household",
			thisMac: ConflictVersion(side: .thisMac, device: "Studio", fileName: nil, savedAt: Date().addingTimeInterval(-600), transactions: 412),
			other: ConflictVersion(
				side: .other, device: "MacBook Air", fileName: "Household (MacBook Air's conflicted copy).veritas",
				savedAt: Date().addingTimeInterval(-1_800), transactions: 409
			),
			folder: folder, setAsideName: "Household (not kept, Dec 14).veritas", watchesFolder: true
		)
		lock.withLock { self.conflict = conflict }
	}

	func receiveOtherMacsSave() {
		accountStore.receive(StubOtherMac.account)
		lock.withLock { hasOtherMacsSave = true }
	}

	private func reloadNeeded() -> Bool {
		guard let otherMac, otherMac.hasSaved, !lock.withLock({ hasOtherMacsSave }) else { return false }
		otherMac.askedForReload()
		return true
	}

	func keep(_ side: ConflictSide) {
		lock.withLock {
			conflict = nil
			kept = side
		}
	}

	/// Rename… in the sidebar: the stub's file has no folder, so only the name changes.
	func rename(to name: String) -> URL {
		lock.withLock { renamedTo = name }
		return document
	}

	private var shownName: String { lock.withLock { renamedTo } ?? name }

	private var document: URL {
		lock.withLock { renamedTo }.map { StubLaunch.budgetDocument.deletingLastPathComponent().appending(path: "\($0).veritas") } ?? StubLaunch.budgetDocument
	}

	func overview() async throws -> BudgetOverview {
		let (undoName, redoName, chosen, choices) = lock.withLock { (undoSteps.last?.name, redoSteps.last?.name, chosenCurrency, formatChoices) }
		let conflict = lock.withLock { conflict }
		let reloadNeeded = reloadNeeded()
		if chosen != nil || choices.isSet {
			let currency = chosen ?? Self.dollar
			let format = Self.shownFormat(chosen: chosen, choices: choices, hidingDecimals: hidesDecimals)
			return BudgetOverview(
				name: shownName, document: document, readOnly: readOnly, documentNotice: troubles.documentNotice, saveState: troubles.saveState, conflict: conflict, reloadNeeded: reloadNeeded,
				canUndo: undoName != nil, canRedo: redoName != nil, undoName: undoName, redoName: redoName,
				accountGroups: isSample ? accountStore.sidebar() : accountGroups,
				format: MoneyFormat(format, currency: currency),
				currencyCode: currency.code.isEmpty ? nil : currency.code,
				numberStyle: format.style, scheduleProblem: troubles.scheduleProblem, interestProblem: troubles.interestProblem, snapshotProblem: troubles.snapshotProblem
			)
		}
		return BudgetOverview(
			name: shownName, document: document, readOnly: readOnly, documentNotice: troubles.documentNotice, saveState: troubles.saveState, conflict: conflict, reloadNeeded: reloadNeeded,
			canUndo: undoName != nil, canRedo: redoName != nil, undoName: undoName, redoName: redoName,
			accountGroups: isSample ? accountStore.sidebar() : accountGroups,
			format: hidesDecimals ? MoneyFormat(Self.hiddenDecimals, currency: Self.dollar) : nil,
			currencyCode: Self.dollar.code, scheduleProblem: troubles.scheduleProblem, interestProblem: troubles.interestProblem, snapshotProblem: troubles.snapshotProblem
		)
	}

	func putBackDocument() async throws { troubles.solve() }

	/// The preferences Actual's Settings, Currency writes for a currency.
	static func numberFormat(of currency: Currency) -> NumberFormat {
		NumberFormat(
			currency: currency.code, style: currency.numberFormat, hideDecimals: currency.decimalPlaces == 0,
			symbolFirst: currency.symbolFirst, symbolSpace: !currency.symbolFirst || currency.symbol == currency.code
		)
	}

	func undo() async throws {
		guard let step = lock.withLock({ undoSteps.popLast() }) else { return }
		let now = stepAsNow(named: step.name)
		restore(step)
		lock.withLock { redoSteps.append(now) }
	}

	func redo() async throws {
		guard let step = lock.withLock({ redoSteps.popLast() }) else { return }
		let now = stepAsNow(named: step.name)
		restore(step)
		lock.withLock { undoSteps.append(now) }
	}

	private func stepAsNow(named name: String) -> Step {
		Step(name: name, rules: ruleStore.rules(), tax: taxSetupStore.state, packetsAndPins: lock.withLock { arranged })
	}

	private func restore(_ step: Step) {
		ruleStore.restore(step.rules)
		taxSetupStore.state = step.tax
		lock.withLock { arranged = step.packetsAndPins }
	}

	func maintain() async throws {}

	func packetsAndPins() async throws -> PacketsAndPins { lock.withLock { arranged } }

	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }

	func actualExportReview(hasStatementPages: Bool) async throws -> ActualExportReview {
		let rest = [
			"Actual counts money you move off budget through a savings or debt paydown envelope as spending.",
			"Actual shows a bill, paycheck or scheduled transaction you've paused as completed, as if it had ended. It comes back paused when you import the file into Veritas.",
			"We skip a transfer that posts by itself while the account on its other side is closed or deleted, but Actual doesn't. It adds both sides when that account is closed and only one side when it's deleted, on the transfer's date, or as soon as it opens the file if that date has passed.",
			"Anyone you give this file to also gets 2 suggestions from your AI app, 1 picture you uploaded, your saved CSV mappings and the earlier versions that Revert Upgrade can put back. If your Actual syncs to a server, importing the file sends it there too.",
		]
		return ActualExportReview(
			withNoteLines: [
				"Actual won't show goal icons, colors and history, which tags count toward a tax bucket, loan payment parts like interest and escrow, account types, what-ifs, Veritas's own report cards, bill names and icons, what you chose under File As, emoji and bank logos, and the name on your statements. All of it stays in the file and comes back when you import it into Veritas.",
				"We add a line starting with \"Veritas:\" to the notes on goals, savings and debt paydown envelopes, envelopes in a tax bucket, and loans, so you can read those details in Actual. If the file comes back to Veritas untouched, we take the line out again, and if you edit it in Actual, it becomes your own text and we stop adding one to that note.",
			] + rest,
			withoutNoteLines: [
				"Actual won't show goal targets, dates, icons, colors and history, tax buckets, which envelopes are for savings or debt paydown, loan details, account types, what-ifs, Veritas's own report cards, bill names and icons, what you chose under File As, emoji and bank logos, and the name on your statements. All of it stays in the file and comes back when you import it into Veritas.",
			] + rest,
			hasNoteLines: true
		)
	}

	func importPreview(_ request: ImportRequest) async throws -> ImportPreview {
		request.accountId == "brokerage" ? StubImports.statement : StubImports.preview
	}

	func csvMapper(_ request: CsvMapperRequest) async throws -> CsvMapperView { csvStore.mapper(request) }
	func csvImportPreview(_ request: CsvImportRequest, choices: [ImportChoice]) async throws -> CsvImportPreview { csvStore.preview(request) }
	func csvTransferPairs(_ request: CsvPairsRequest) async throws -> [CsvTransferPair] { csvStore.pairs(request) }
	func csvSavedMappings() async throws -> [CsvSavedMapping] { csvStore.savedMappings() }
	func saveCsvMapping(_ request: CsvSaveMappingRequest) async throws { csvStore.save(request) }
	func deleteCsvMapping(id: String) async throws { csvStore.delete(id) }
	func csvMappingsUnreadable() async throws -> Bool { false }
	func discardUnreadableCsvMappings() async throws {}

	func exportJson() async throws -> ExportedFile {
		ExportedFile(fileName: "veritas-export.json", bytes: Data("{}".utf8), losses: [])
	}

	func exportCsv(today: String) async throws -> ExportedFile {
		ExportedFile(
			fileName: "veritas-csv.zip",
			bytes: Data(),
			losses: ["A CSV export leaves out rules, bills and paychecks, scheduled transactions, goals, what-ifs, report pages and saved reports, and suggestions from your AI app. It also leaves out which envelopes roll over overspending, money held for next month, which envelopes are for savings or debt paydown, tax buckets, account groups, account types, loan details, tag colors, emoji and pictures, and notes on envelopes, accounts and months. An Actual export doesn't."]
		)
	}

	func exportYnabCsv(today: String) async throws -> ExportedFile {
		ExportedFile(
			fileName: "veritas-ynab.zip",
			bytes: Data(),
			losses: ["Only each transaction's date, payee, memo and amount can go into YNAB by file, so envelopes, splits, budgets, flags and cleared marks stay out."]
		)
	}

	func exportOfx(now: Int64) async throws -> ExportedFile {
		ExportedFile(
			fileName: "Checking.ofx",
			bytes: Data("<?xml version=\"1.0\"?>".utf8),
			losses: ["Envelopes, splits, budgets, cleared and reconciled marks and transfer links can't go into an OFX file."]
		)
	}

	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {
		otherMac?.observe(changed)
	}

	func close() async {}

	func backupStatus() async throws -> BackupStatus {
		lock.withLock { backup }
	}

	func setBackupFolder(_ folder: URL?) async throws {
		lock.withLock { backup = BackupStatus(folder: folder, lastAt: backup.lastAt, lastFile: backup.lastFile, lastProblem: backup.lastProblem) }
	}

	func backUpNow(today: String) async throws {
		let fails = backupFails
		lock.withLock {
			backup = BackupStatus(
				folder: backup.folder,
				lastAt: AppClock.shared.now,
				lastFile: fails ? nil : "2026-11-11-Household.zip",
				lastProblem: fails ? "Can't write to /Users/Shared/Budgets/Backups. Check that the folder exists." : nil
			)
		}
		if fails { throw FfiError.Storage(message: "Can't write to /Users/Shared/Budgets/Backups. Check that the folder exists.") }
	}

	func backUpIfDue(today: String, weekly: Bool) async throws -> BackupOutcome { .notDue }

	func integrityFindings() async throws -> [AuditFinding]? {
		hasFindings ? [AuditFinding(check: .unpairedTransfer, detail: nil, table: "transactions", id: "t1", related: nil)] : []
	}

	func snapshots() async throws -> [SnapshotInfo] {
		lock.withLock { snapshotList }
	}

	func restoreSnapshot(id: String) async throws {
		lock.withLock { snapshotList.insert(SnapshotInfo(id: "restore", takenAt: "2026-11-11T16:00:00Z", reason: .restore), at: 0) }
	}

	func retention() async throws -> Retention {
		lock.withLock { keep }
	}

	func setRetention(_ retention: Retention) async throws {
		lock.withLock { keep = retention }
	}

	func budgetMonth(_ month: Month, today: String) async throws -> BudgetMonth {
		try troubles.read("budget")
		return budget.month(month)
	}

	func budgetMonths(from first: Month, count: Int, today: String) async throws -> [BudgetMonth] {
		try troubles.read("budgetMonths")
		return budget.months(from: first, count: count)
	}

	func toBudgetActions(_ month: Month, today: String) async throws -> ToBudgetActions {
		budget.toBudgetActions(month)
	}

	func holdPreview(_ month: Month, amount: Int64, today: String) async throws -> HoldPreview? {
		budget.holdPreview(month, amount: amount)
	}

	func withholdingOffer(transactionID: String, today: String) async throws -> WithholdingOffer? {
		budget.withholdingOffer(for: transactionID, kinds: accountStore.kind(of:))
	}

	func goals(today: String) async throws -> GoalList {
		try troubles.read("goals")
		return GoalList(goals: budget.goals, oldScaleNotice: nil)
	}

	func closePreview(_ categoryID: String, rows: [SplitDraft], moveLaterTo: BudgetPlace?, today: String) async throws -> ClosePreview {
		try budget.closePreview(categoryID, rows: rows, moveLaterTo: moveLaterTo)
	}

	func coverPreview(_ categoryID: String, month: Month, rows: [SplitDraft], today: String) async throws -> CoverPreview {
		CoverPreview(split: try budget.splitPreview(categoryID, month: month, rows: rows), laterShortfall: nil)
	}

	func archivedBalances(today: String) async throws -> [ArchivedBalance] {
		budget.archivedBalances
	}

	func categoryHistory(_ categoryID: String) async throws -> CategoryHistory {
		budget.history(categoryID)
	}

	func migrationSuggestions(today: String, accountTypes: [PendingAccountType]) async throws -> [MigrationSuggestion] {
		upgradeStore.suggestions()
	}

	func migrationAccounts(today: String, pending: [PendingAccountType]) async throws -> [MigrationAccount] {
		upgradeStore.lengthening(try accountStore.migrationAccounts(pending: pending))
	}

	func accountType(_ accountID: String, today: String) async throws -> AccountTypeInfo {
		try accountStore.typeInfo(accountID)
	}

	func offBudgetFlipPreview(_ accountID: String, today: String) async throws -> OffBudgetFlipPreview {
		try accountStore.flipPreview(accountID)
	}

	func goalOffer(categoryID: String, today: String) async throws -> GoalOffer {
		StubUpgrade.goalOffer(name: budget.categoryNames().first { $0.0 == categoryID }?.1 ?? categoryID)
	}

	func turnIntoGoal(_ request: GoalRequest) async throws {
		if let readOnly { throw FfiError.ReadOnly(reason: readOnly) }
	}

	func envelopeOffer(goalID: String, today: String) async throws -> EnvelopeOffer {
		EnvelopeOffer(name: "Vacation", refusal: nil, target: 300_000, groupName: "Fun", reachedYear: nil, noteRemoved: false, noteStays: false)
	}

	func turnIntoEnvelope(goalID: String, groupID: String?, today: String) async throws -> MigrationRevert {
		if let readOnly { throw FfiError.ReadOnly(reason: readOnly) }
		return .reverted(change: Change(entities: [], everything: true), notes: [])
	}

	func migrationPreview(_ selection: MigrationSelection, today: String) async throws -> [MigrationSuggestion] {
		upgradeStore.preview(selection)
	}

	func applyMigration(_ selection: MigrationSelection, today: String) async throws {
		if let readOnly { throw FfiError.ReadOnly(reason: readOnly) }
		upgradeStore.apply(selection)
	}

	func revertMigration(key: String, groupID: String?, confirmed: Bool, today: String) async throws -> MigrationRevert {
		if let readOnly { throw FfiError.ReadOnly(reason: readOnly) }
		return upgradeStore.revert(key, confirmed: confirmed)
	}

	func accountIdentities() async throws -> [AccountIdentityView] {
		identityStore.accounts(accountStore.accounts.map { ($0.id, $0.name) })
	}

	func categoryEmojis() async throws -> [CategoryEmojiView] {
		identityStore.categories(budget.categoryNames())
	}

	func aiSnapshot(_ options: AiSnapshotOptions, today: String, asOf: String) async throws -> AiSnapshotExport {
		let payee = options.hidePayees ? "Payee 1" : "Corner Cafe"
		let listed: UInt32 = options.transactionMonths == nil ? 0 : 1
		return AiSnapshotExport(
			json: "{\"payee\": \"\(payee)\"}",
			markdown: "# Snapshot as of \(today)\n\n- \(payee)",
			transactionsListed: listed,
			transactionsInRange: listed
		)
	}

	func budgetId() async throws -> String? { StubProposals.budgetId }

	func writeBridgeView(folder: URL, options: AiSnapshotOptions, today: String, asOf: String) async throws {}

	func importProposal(text: String, source: ProposalSource) async throws -> ProposalImported {
		let imported = try proposalStore.importText(text, source: source)
		recordStep("Add Suggestion")
		return imported
	}

	func proposals() async throws -> [ProposalSummary] { proposalStore.summaries() }

	func proposalPendingChanges() async throws -> UInt32 { proposalStore.pendingChanges }

	func proposal(id: String, today: String, picks: [ProposalPick]) async throws -> ProposalDetail {
		try proposalStore.detail(id: id)
	}

	func approveProposalChange(proposalId: String, changeId: String, picks: [ProposalPick], fingerprint: String, applyAnyway: Bool, today: String) async throws -> ProposalApproval {
		let answer = try proposalStore.approve(proposalId: proposalId, changeId: changeId, applyAnyway: applyAnyway)
		if case .applied = answer { recordStep("Approve Suggestion") }
		return answer
	}

	func rejectProposalChange(proposalId: String, changeId: String) async throws {
		proposalStore.decide(proposalId: proposalId, changeIds: [changeId], .rejected)
		recordStep("Dismiss Suggestion")
	}

	func proposalGroup(proposalId: String, month: Month, checked: [String], picks: [ProposalPick], today: String) async throws -> ProposalGroup? {
		proposalStore.group(proposalId: proposalId, checked: checked)
	}

	func approveProposalGroup(proposalId: String, month: Month, checked: [String], picks: [ProposalPick], fingerprint: String, today: String) async throws -> ProposalGroupApproval {
		proposalStore.decide(proposalId: proposalId, changeIds: checked, .approved)
		recordStep(checked.count > 1 ? "Approve Suggestions" : "Approve Suggestion")
		return .applied(change: Change(entities: [], everything: false))
	}

	func rejectProposalChanges(proposalId: String, changeIds: [String]) async throws {
		proposalStore.decide(proposalId: proposalId, changeIds: changeIds, .rejected)
		recordStep("Dismiss Suggestions")
	}

	func rejectWaitingChanges(proposalId: String) async throws {
		proposalStore.dismissWaiting(in: proposalId)
		recordStep("Dismiss Suggestions")
	}

	func removeProposal(id: String) async throws {
		proposalStore.remove(id)
		recordStep("Remove Suggestion")
	}

	private func recordStep(_ name: String) {
		let step = stepAsNow(named: name)
		lock.withLock {
			undoSteps.append(step)
			redoSteps.removeAll()
		}
	}

	func appliedMigrations() async throws -> [AppliedMigration] {
		upgradeStore.appliedItems()
	}

	/// As the core: never on a read-only budget.
	func migrationOfferDue(today: String) async throws -> Bool {
		readOnly == nil && upgradeStore.isOfferDue()
	}

	func markMigrationOffered() async throws {
		upgradeStore.markOffered()
	}

	func dismissOldScaleNotice() async throws {}

	func setMigrationDismissed(_ key: String, dismissed: Bool) async throws {
		upgradeStore.setDismissed(key, dismissed)
	}

	func perform(_ command: Command) async throws {
		let before = stepAsNow(named: "")
		try await apply(command)
		try record(command, before: before)
	}

	/// Names each step as the core does, through the core's own `undoName`.
	private func record(_ command: Command, before: Step) throws {
		let transferPayees = accountStore.payeeList().filter { $0.transferAccountId != nil }.map(\.id)
		let name = try undoName(command: command, transferPayeeIds: transferPayees)
		lock.withLock {
			undoSteps.append(Step(name: name, rules: before.rules, tax: before.tax, packetsAndPins: before.packetsAndPins))
			redoSteps.removeAll()
		}
	}

	private func apply(_ command: Command) async throws {
		if let readOnly { throw FfiError.ReadOnly(reason: readOnly) }
		if let refusal = interestStore.refusal { throw FfiError.Invalid(message: refusal) }
		if try billStore.perform(command) || ruleStore.perform(command) || forecastStore.perform(command) || identityStore.perform(command) || valueStore.perform(command) || taxSetupStore.perform(command) || interestStore.perform(command) { return }
		if case .closeValuedAccount(let account, let date, let value, let today) = command {
			_ = try valueStore.perform(.setAssetValue(accountId: account, date: date, value: value, note: nil, today: today))
			_ = try accountStore.perform(.closeAccount(accountId: account, transferToAccountId: nil, categoryId: nil))
			return
		}
		switch command {
		case .setPins(let pins):
			lock.withLock { arranged.pins = pins.compactMap(Pin.init(rawValue:)) }
		case .setStatementPacket(let year, let content, _):
			let row = content.map { StatementPacketText(year: year, content: $0) }
			lock.withLock { arranged.packets[Int(year)] = PacketsAndPins(packets: row.map { [$0] } ?? [], pins: []).packets[Int(year)] }
		case .importTransactions(let request, _, _, _, let value?):
			_ = try valueStore.perform(.setAssetValue(accountId: request.accountId, date: value.date, value: value.value, note: nil, today: request.today))
		case .importTransactions, .importCsv, .makeTransfers: break
		case .setCurrency(let code):
			let table = try VeritasCore.currencies()
			guard let currency = table.first(where: { $0.code.caseInsensitiveCompare(code) == .orderedSame }) else {
				throw FfiError.Invalid(message: "\(code) isn't one of the currencies Veritas lists.")
			}
			lock.withLock {
				if currency.code.isEmpty {
					let kept = Self.shownFormat(chosen: chosenCurrency, choices: formatChoices, hidingDecimals: hidesDecimals)
					formatChoices = StubFormatChoices(style: kept.style, hideDecimals: kept.hideDecimals, symbolFirst: kept.symbolFirst, symbolSpace: kept.symbolSpace)
				} else {
					formatChoices = StubFormatChoices()
				}
				chosenCurrency = currency
			}
		case .setNumberFormat(let style): lock.withLock { formatChoices.style = style }
		case .setHideFraction(let hidden): lock.withLock { formatChoices.hideDecimals = hidden }
		case .setSymbolPosition(let symbolFirst): lock.withLock { formatChoices.symbolFirst = symbolFirst }
		case .setSymbolSpace(let space): lock.withLock { formatChoices.symbolSpace = space }
		case .addTransaction(let draft) where !draft.splits.isEmpty:
			_ = try accountStore.perform(command)
			if let id = draft.id { budget.book(id, lines: draft.splits.map { ($0.categoryId, $0.amount) }) }
		case .saveCustomReport(let settings): try reports.save(settings)
		case .placeWidget(let id, let x, let y, let width, let height): try dashboardStore.place(id, x: x, y: y, width: width, height: height)
		case .saveTransactionWithEnvelope(let envelope, let transactionID, let draft):
			var filed = draft
			filed.categoryId = try await envelopeID(envelope)
			try await apply(transactionID.map { .editTransaction(transactionId: $0, transaction: filed) } ?? .addTransaction(transaction: filed))
		case .makeTransfer(let ids, let envelope?):
			_ = try accountStore.perform(.makeTransfer(transactionIds: ids, envelope: .existing(categoryId: try await envelopeID(envelope))))
		case .saveBillWithEnvelope(let envelope, let billID, let draft):
			var filed = draft
			filed.categoryId = try await envelopeID(envelope)
			try await apply(billID.map { Command.editBill(billId: $0, bill: filed) } ?? .createBill(billId: nil, bill: filed))
		case .fileTransaction(let id, let envelope):
			let row = try accountStore.registerRow(id)
			let filed = TransactionDraft(
				id: nil, accountId: row.accountId, date: row.date, amount: row.amount, payeeId: row.payeeId, payeeName: nil,
				categoryId: try await envelopeID(envelope), notes: row.notes, cleared: row.cleared, splits: []
			)
			try await apply(.editTransaction(transactionId: id, transaction: filed))
		default:
			if try !accountStore.perform(command) { try budget.perform(command, kinds: accountStore.kind(of:)) }
		}
	}

	/// The stub has no hidden or archived envelope of any kind, so a revive is refused as the core would refuse it.
	private func envelopeID(_ change: EnvelopeChange) async throws -> String {
		switch change {
		case .existing(let categoryID):
			return categoryID
		case .setKind(let categoryID, let kind):
			try await setCategoryKind(categoryID, kind: kind)
			return categoryID
		case .createKind(let kind, let name, let unhideGroup):
			return try await createKindCategory(kind: kind, name: name, unhideGroup: unhideGroup)
		case .revive:
			throw FfiError.Invalid(message: "That envelope isn't a hidden or archived one of this kind, so pick another.")
		}
	}

	func accounts() async throws -> AccountList {
		try troubles.read("accounts")
		return accountStore.list()
	}
	var lastLoanPayment: String? { accountStore.txns.filter { $0.account == "carloan" }.max { $0.date < $1.date }?.id }
	private func owed(_ id: String) -> Int64 { max(0, -(accountStore.accounts.first { $0.id == id }?.total ?? 0)) }
	func accountInterest(_ accountID: String, today: String) async throws -> AccountInterest {
		try interestStore.account(accountID, owed: owed(accountID), isLoan: accountStore.isLoan(accountID))
	}
	func interestOverview(today: String) async throws -> InterestOverview { try interestStore.overview(owed: owed("carloan")) }
	func interestRates(_ accountID: String) async throws -> InterestRates { interestStore.rates(isLoan: accountStore.isLoan(accountID)) }
	func loanDetails(_ accountID: String, today: String) async throws -> LoanDetailsForm { interestStore.loanDetails() }
	func loanDetailsPreview(_ accountID: String, details: LoanDetails, today: String) async throws -> LoanDetailsPreview { try interestStore.preview(of: details) }
	func interestChanges(_ command: InterestCommand, today: String) async throws -> InterestChanges? { try interestStore.changes(command) }
	func interestToAdd(_ command: InterestCommand, today: String) async throws -> LoanInterestToAdd? { try interestStore.adds(command) }
	func loanStretchOverlap(_ accountID: String, old: String?, stretch: LoanStretch?, today: String) async throws -> LoanStretchOverlap? { interestStore.overlap }
	func interestCountedElsewhere(_ draft: TransactionDraft, editing id: String?) async throws -> InterestCountedElsewhere? { interestStore.countedElsewhere(draft) }
	func canFindInterestRate(_ accountID: String, today: String) async throws -> Bool { true }
	func interestAskDate(_ accountID: String, from: String, today: String) async throws -> String { "2026-12-01" }
	func findInterestRate(_ accountID: String, reading: InterestReading, today: String) async throws -> InterestAnswer { interestStore.answer(reading) }
	func accountTotals(today: String) async throws -> AccountTotals { accountStore.totals(today: today) }
	func register(_ scope: RegisterScope, filter: RegisterFilter, sort: RegisterSort, offset: UInt64, limit: UInt64) async throws -> RegisterPage {
		try troubles.read("register")
		return accountStore.register(scope, filter: filter, sort: sort, offset: offset, limit: limit)
	}
	/// A row the Accounts stub doesn't hold may be one of the Rules stub's preview rows; any other id is NotFound.
	func registerRow(_ id: String) async throws -> RegisterRow {
		try accountStore.registerRow(id)
	}
	func registerTotals(_ scope: RegisterScope, filter: RegisterFilter) async throws -> RegisterTotals {
		accountStore.registerTotals(scope, filter: filter)
	}
	func registerBalanceHistory(_ scope: RegisterScope, from: String, to: String) async throws -> BalanceHistory {
		guard case .account(let accountID) = scope else { return accountStore.registerBalanceHistory(scope, from: from, to: to) }
		return accountStore.balanceHistory(accountID, from: from, to: to)
	}
	func registerFirstDate(_ scope: RegisterScope, today: String) async throws -> String? {
		accountStore.registerFirstDate(scope, today: today)
	}
	func canMakeTransfer(_ ids: [String]) async throws -> Bool { accountStore.canMakeTransfer(ids) }
	/// The Accounts stub's payees, then the Bills stub's own; one they share, such as `to-carloan`, is listed once.
	func payees() async throws -> [PayeeDetail] {
		let payees = accountStore.payeeList()
		let known = Set(payees.map(\.id))
		return payees + StubBills.payees.filter { !known.contains($0.id) }
	}
	func payeeMemory(_ payeeID: String) async throws -> PayeeMemory? { accountStore.memory(payeeID) }
	func reconciliation(_ accountID: String, statementBalance: Int64) async throws -> Reconciliation {
		accountStore.reconciliation(accountID, statement: statementBalance, isValued: !valueStore.history(accountID).isEmpty)
	}

	let canPlanTransfers = true
	func transferPreview(from: String, to: String, amount: Int64) async throws -> TransferPreview {
		try accountStore.transferPreview(from: from, to: to, amount: amount)
	}
	func transferQuestion(from: String, to: String, categoryID: String?, isTransfer: Bool) async throws -> TransferQuestion? {
		accountStore.transferQuestion(from: from, to: to)
	}
	func linkingQuestion(_ transactionIDs: [String]) async throws -> TransferQuestion? { accountStore.linkingQuestion(transactionIDs) }
	func kindTarget(_ kind: CategoryKind) async throws -> KindTarget { accountStore.kindTarget(kind) }
	func kindChangePreview(_ categoryID: String, kind: CategoryKind) async throws -> UInt64 { accountStore.kindChangePreview(categoryID) }
	func setCategoryKind(_ categoryID: String, kind: CategoryKind) async throws {
		try writable()
		try accountStore.setKind(categoryID, kind)
	}
	func kindCategoryPlan(_ kind: CategoryKind) async throws -> KindCategoryPlan {
		KindCategoryPlan(groupName: "Savings and debt", groupIsHidden: false)
	}
	func balanceHistory(_ accountID: String, from: String, to: String) async throws -> BalanceHistory {
		accountStore.balanceHistory(accountID, from: from, to: to)
	}
	func assetValues(_ accountID: String) async throws -> [AssetValue] { valueStore.history(accountID) }
	func assetValueStatus(_ accountID: String, today: String) async throws -> AssetValueStatus { valueStore.status(accountID, today: today) }
	func overdueAssetValues(today: String) async throws -> [AssetValueStatus] { valueStore.overdue(today: today) }
	func valueBelowZero(_ transactionID: String) async throws -> [ValueBelowZero] {
		accountStore.legs(transactionID).sorted { $0.amount < $1.amount }.compactMap { valueStore.belowZero($0.account, date: $0.date, amount: $0.amount) }
	}
	func assetValuePreview(_ accountID: String, date: String, value: Int64, editing: String?, today: String) async throws -> AssetValuePreview {
		try valueStore.preview(accountID, date: date, value: value, editing: editing, today: today)
	}
	func assetValueDeletePreview(_ valueID: String, today: String) async throws -> AssetValueDelete { valueStore.deletion(valueID) }
	func tags() async throws -> [TagSummary] { accountStore.tagSummaries() }
	func tagList(search: String, withHidden: Bool) async throws -> TagList { accountStore.tagList(search: search, withHidden: withHidden) }
	func suggestTags(text: String, cursor: UInt32) async throws -> TagCompletion? { accountStore.suggestTags(text: text, cursor: cursor) }
	func createKindCategory(kind: CategoryKind, name: String, unhideGroup: Bool) async throws -> String {
		try writable()
		let id = try budget.createEnvelope(in: "savingsdebt", name: name)
		accountStore.named(id, name, kind: kind)
		return id
	}
	func loanTerms(_ accountID: String) async throws -> LoanTerms? { accountStore.loanTerms(accountID) }
	func setLoanTerms(_ accountID: String, _ terms: LoanTerms) async throws {
		try writable()
		accountStore.setLoanTerms(accountID, terms)
	}
	func createAccount(_ account: NewAccount, loan: LoanTerms?) async throws -> String {
		try writable()
		await beforeAccountAdded?()
		let before = Set(accountStore.list().accounts.map(\.id))
		_ = try accountStore.perform(.createAccount(account: account))
		guard let id = accountStore.list().accounts.map(\.id).first(where: { !before.contains($0) }) else { return "" }
		if let loan { accountStore.setLoanTerms(id, loan) }
		return id
	}
	/// A mortgage and its envelope, paid by the same bill as the car loan.
	func addSecondLoan() async throws {
		let name = "Mortgage"
		let loan = try await createAccount(NewAccount(name: name, kind: .mortgage, startingBalance: 18_400_000), loan: LoanTerms(rateE8: 6_100_000, payment: nil, paymentDay: nil, lender: nil))
		interestStore.secondLoan = (loan, try await createKindCategory(kind: .debtPrincipal, name: name, unhideGroup: false), name)
	}
	func loanPaymentDefaults(_ loanAccountID: String, today: String) async throws -> LoanPaymentDefaults { accountStore.loanDefaults(loanAccountID) }
	func loanPaymentPreview(_ payment: LoanPaymentDraft) async throws -> LoanPaymentPreview {
		interestStore.due(accountStore.loanPreview(payment.loanAccountId, total: payment.total, interest: payment.interest, escrow: payment.escrow, fees: payment.fees), interest: payment.interest)
	}
	func recordLoanPayment(_ payment: LoanPaymentDraft) async throws -> InterestEffect? {
		try writable()
		if let refusal = interestStore.refusal { throw FfiError.Invalid(message: refusal) }
		try accountStore.recordLoanPayment(payment)
		try record(.recordLoanPayment(payment: payment), before: stepAsNow(named: ""))
		return nil
	}
	func evaluateRate(_ text: String, style: NumberStyle) async throws -> Int64 {
		let digits = text.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
		guard let value = Decimal(string: digits), value >= 0 else { throw FfiError.Invalid(message: "Can't read \(text) as a rate.") }
		return NSDecimalNumber(decimal: value * 100).int64Value
	}

	func netProfit(first: Month, last: Month) async throws -> NetProfitReport { reports.netProfit(first: first, last: last) }
	func netWorth(first: Month, last: Month) async throws -> [NetWorthMonth] { reports.netWorth(first: first, last: last) }
	func cashFlow(first: Month, last: Month) async throws -> [CashFlowColumn] { reports.cashFlow(first: first, last: last) }
	func cashFlowStatement(first: String, last: String) async throws -> CashFlowColumn { reports.cashFlowStatement(first: first, last: last) }
	func sankey(first: String, last: String) async throws -> SankeyReport { reports.sankey(first: first, last: last) }
	func reportTransactions(_ drill: ReportDrill) async throws -> [ReportTransaction] { reports.transactions(drill) }
	func customReports() async throws -> [CustomReportItem] { reports.customReports() }
	func customReport(_ id: String, today: String) async throws -> CustomReportView { try reports.customReport(id) }
	func previewCustomReport(_ settings: CustomReportSettings, today: String) async throws -> CustomReportView { StubReports.view(settings) }
	func dashboards(today: String, fiscalYearStart: Int) async throws -> [DashboardPage] { [] }
	let canEditDashboards = true
	func dashboardSheets(today: String) async throws -> [DashboardSheet] { dashboardStore.all() }
	func addWidget(page: String, kind: WidgetKind, x: Int64, y: Int64, width: Int64, height: Int64, config: WidgetConfig) async throws -> String {
		try writable()
		return try dashboardStore.add(page: page, kind: kind, frame: (x, y, width, height), config: config)
	}
	func removeWidget(_ id: String) async throws {
		try writable()
		try dashboardStore.remove(id)
	}
	func setWidgetConfig(_ id: String, _ config: WidgetConfig) async throws {
		try writable()
		try dashboardStore.configure(id, config)
	}
	func widgetPreview(_ id: String?, kind: WidgetKind, config: WidgetConfig?, today: String) async throws -> DashboardCard {
		dashboardStore.preview(id, kind, config)
	}
	func duplicateWidget(_ id: String) async throws -> String {
		try writable()
		return try dashboardStore.duplicate(id)
	}
	func moveWidget(_ id: String, toPage page: String) async throws {
		try writable()
		try dashboardStore.move(id, toPage: page)
	}
	func cardDates(_ period: CardPeriod, today: String) async throws -> CardDates { dashboardStore.own.dates(period) }
	func envelopeSorting(_ categoryID: String) async throws -> EnvelopeSorting { dashboardStore.own.sorting(categoryID) }
	func monteCarloRun(_ widgetID: String, percentile: Double) async throws -> MonteCarloRun {
		try StubDashboards.run(widgetID, percentile: percentile)
	}
	func monteCarloRunAt(_ widgetID: String, simulationIndex: UInt32) async throws -> MonteCarloRun {
		try StubDashboards.run(widgetID, percentile: Double(simulationIndex) / 4_999)
	}
	func monteCarloReport(_ widgetID: String) async throws -> MonteCarloReport {
		try StubDashboards.report(widgetID)
	}
	func createDashboard(named name: String) async throws -> String {
		try writable()
		return dashboardStore.createDashboard(name)
	}
	func renameDashboard(_ id: String, to name: String) async throws {
		try writable()
		dashboardStore.renameDashboard(id, name)
	}
	func moveDashboard(_ id: String, before: String?) async throws {
		try writable()
		try dashboardStore.moveDashboard(id, before: before)
	}
	func deleteDashboard(_ id: String) async throws {
		try writable()
		dashboardStore.deleteDashboard(id)
	}
	func reportDraft(_ id: String) async throws -> ReportDraft { try reports.draft(id) }
	func previewReport(_ draft: ReportDraft, today: String) async throws -> CustomReportView { StubReports.view(draft.settings) }
	func saveReport(_ draft: ReportDraft) async throws {
		try writable()
		try reports.save(draft)
	}
	func createReport(_ draft: ReportDraft) async throws -> String {
		try writable()
		return try reports.create(draft)
	}

	func bills(today: String) async throws -> [BillSummary] { billStore.bills() }
	func bill(_ id: String, today: String) async throws -> BillDetail { try billStore.detail(id) }
	func upcoming(days: UInt32, today: String) async throws -> [UpcomingBill] { billStore.upcoming(days: days) }
	func billsOverview(today: String) async throws -> BillsOverview { billStore.overview() }
	func automationsOverview(today: String) async throws -> AutomationsOverview { billStore.automations() }
	func billsCalendar(_ month: Month, today: String) async throws -> BillsCalendar { billStore.calendar(month) }
	func billPaymentPreview(_ payment: BillPayment, today: String) async throws -> BillPaymentPreview {
		interestStore.due(try billStore.paymentPreview(payment), isTyped: payment.lines != nil)
	}
	func billPictures() async throws -> [BillPicture] { billStore.billPictures() }
	func billForm(_ billID: String?, _ bill: BillDraft, today: String) async throws -> BillForm { billStore.form(billID, bill) }
	func rules() async throws -> [RuleSentence] {
		try troubles.read("rules")
		return ruleStore.rules()
	}
	func rulePreview(_ source: RuleSource) async throws -> [RuleMatch] { try ruleStore.preview(source) }
	func statementEntity() async throws -> StatementEntity { StatementEntity(name: shownName, customName: nil) }
	func incomeStatement(first: String, last: String) async throws -> IncomeStatement { try StubStatements.incomeStatement(first: first, last: last) }
	func wrapped(year: Int32, today: String) async throws -> WrappedReport { try StubWrapped.report(year: year, today: today) }
	func wrappedYears(today: String) async throws -> [Int32] { StubWrapped.years }
	func balanceSheet(asOf: String) async throws -> BalanceSheet { try StubStatements.balanceSheet(asOf: asOf) }
	func ownersEquity(first: String, last: String) async throws -> OwnersEquity { try StubStatements.ownersEquity(first: first, last: last) }
	func taxSummary(year: Int32) async throws -> TaxSummary {
		var summary = try StubTax.summary(year: year)
		if year == 2026 {
			summary.waitingInterest = interestStore.waitingInTax()
			if interestStore.scene == .several {
				summary.offBudgetInterest = [OffBudgetInterest(accountId: "brokerage", accountName: "Brokerage", total: 9_236, count: 3)]
				summary.offBudgetEstimated = 3_123
			}
		}
		return summary
	}
	func taxSetup() async throws -> TaxSetup { taxSetupStore.setup() }
	func forecast(today: String, scenarioIDs: [String]) async throws -> Forecast { try forecastStore.forecast(today: today, scenarioIDs: scenarioIDs) }
	func scenarios(today: String) async throws -> [ScenarioSummary] { forecastStore.scenarios(today: today) }
	func createScenario(named name: String, firstEvent: ScenarioChange?, today: String) async throws -> String {
		try writable()
		return try forecastStore.create(named: name, firstEvent: firstEvent, today: today)
	}

	private func writable() throws {
		if let readOnly { throw FfiError.ReadOnly(reason: readOnly) }
	}
}
#endif

#if DEBUG
private extension StartingAccount {
	/// Liabilities are negative, as the core stores them.
	var isOwedBalance: Int64 {
		type.isOwed ? -balance : balance
	}
}
#endif
