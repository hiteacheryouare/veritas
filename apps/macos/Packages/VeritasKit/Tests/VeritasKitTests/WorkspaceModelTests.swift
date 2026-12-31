import Foundation
import Testing
import VeritasCore
import VeritasKit
import VeritasTestSupport

@MainActor
struct WorkspaceModelTests {
	@Test func importingABudgetOpensItWithItsAccounts() async {
		let library = FakeLibrary()
		let model = WorkspaceModel(library: library, format: MoneyFormat())
		#expect(model.phase == .empty)
		await model.importActualZip(URL(filePath: "/tmp/My Finances.zip"))
		#expect(model.phase == .open)
		#expect(model.overview?.name == "Household")
		#expect(model.paletteIndex.results(for: "check").first?.detail == "2,140.18")
	}

	@Test func aFailedImportStaysOnTheEmptyStateAndExplains() async {
		let library = FakeLibrary(importError: .UpgradeInActualFirst(required: "26.12.0"))
		let model = WorkspaceModel(library: library, format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/old.zip"))
		#expect(model.phase == .empty)
		#expect(model.alert?.title == "This budget needs a newer version of Actual")
	}

	@Test func aBudgetOpenedReadOnlyShowsItsReason() async {
		let library = FakeLibrary(readOnly: .trackingBudget)
		let model = WorkspaceModel(library: library, format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/tracking.zip"))
		#expect(model.readOnly == .trackingBudget)
	}

	@Test func aReadOnlyErrorFromAWriteRaisesTheBanner() async {
		let model = WorkspaceModel(library: FakeLibrary(exportError: .ReadOnly(reason: .openElsewhere)), format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		await model.exportActualZip(to: URL(filePath: "/tmp/out.zip"))
		#expect(model.readOnly == .openElsewhere)
		#expect(model.alert == nil)
	}

	@Test func retryRunsTheFailedExportAgain() async {
		let library = FakeLibrary(exportError: .Storage(message: "disk I/O error"))
		let model = WorkspaceModel(library: library, format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		await model.exportActualZip(to: URL(filePath: "/tmp/out.zip"))
		#expect(model.alert?.offersRetry == true)
		await model.retryFailedAction()
		#expect(library.session.exports == 2)
	}

	@Test func aJsonOrCsvExportIsPreparedWithItsLossesAndNothingIsShown() async {
		let library = FakeLibrary()
		let model = WorkspaceModel(library: library, format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		let json = await model.prepareJsonExport()
		let csv = await model.prepareCsvExport()
		#expect(json == library.session.exportedFile)
		#expect(csv == library.session.exportedFile)
		#expect(json?.losses == ["Rules are not in the file."], "the shell shows these before the save panel")
		#expect(library.session.preparedExports == ["json", "csv"])
		#expect(model.alert == nil, "the losses are the shell's to show, not an alert after the save")
	}

	@Test func tryAgainOnAnImportGoesOnToTheSaveStep() async {
		let library = FakeLibrary()
		library.importErrors = [.Storage(message: "disk I/O error"), .Storage(message: "disk I/O error")]
		let model = WorkspaceModel(library: library, format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		#expect(model.alert?.offersRetry == true)
		await model.retryFailedAction()
		#expect(model.alert?.offersRetry == true && model.onboarding == nil, "Try Again is offered again")
		await model.retryFailedAction()
		#expect(model.onboarding?.step == .save && model.alert == nil)
		await model.saveImport()
		#expect(model.phase == .open)
	}

	@Test func theYnabNoticeClosesTheCsvSheetAndOpensTheYnabPicker() async throws {
		let folder = TestFolder("window")
		let model = WorkspaceModel(library: FakeLibrary(), format: MoneyFormat(), panels: folder.panels)
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		model.reviewAppCsv(Data("Date,Amount\n".utf8), named: "Register.csv")
		let sheet = try #require(model.csvImport)
		sheet.importFromYnabInstead()
		#expect(model.csvImport == nil)
		#expect(!model.isYnabPickerShown, "the picker waits for the sheet to be gone")
		model.csvSheetDismissed()
		#expect(model.isYnabPickerShown)
		model.isYnabPickerShown = false
		model.csvSheetDismissed()
		#expect(!model.isYnabPickerShown, "a later dismissal of a CSV sheet opens nothing")
		model.reviewAppCsv(Data("Date,Amount\n".utf8), named: "Register.csv")
		model.csvImport?.importFromYnabInstead()
		model.reviewAppCsv(Data("Date,Amount\n".utf8), named: "Another.csv")
		model.csvSheetDismissed()
		#expect(!model.isYnabPickerShown, "opening another CSV review withdraws the request")
		#expect(CsvWords.notice(.ynabRegister) == "This is a YNAB register, and importing it with File › Import › From YNAB… keeps its starting balances, splits and money moved between accounts.")
	}

	@Test func aFailedJsonOrCsvExportIsShownAndGivesNoFile() async {
		let model = WorkspaceModel(library: FakeLibrary(exportError: .Storage(message: "disk I/O error")), format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		#expect(await model.prepareJsonExport() == nil)
		#expect(model.alert != nil)
		model.alert = nil
		#expect(await model.prepareCsvExport() == nil)
		#expect(model.alert != nil)
	}

	@Test func aReadOnlyErrorFromAJsonExportRaisesTheBanner() async {
		let model = WorkspaceModel(library: FakeLibrary(exportError: .ReadOnly(reason: .openElsewhere)), format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		#expect(await model.prepareJsonExport() == nil)
		#expect(model.readOnly == .openElsewhere)
		#expect(model.alert == nil)
	}

	@Test func withNoBudgetOpenAJsonOrCsvExportGivesNothingAndShowsNothing() async {
		let library = FakeLibrary()
		let model = WorkspaceModel(library: library, format: MoneyFormat())
		#expect(await model.prepareJsonExport() == nil)
		#expect(await model.prepareCsvExport() == nil)
		#expect(model.alert == nil)
		#expect(library.session.preparedExports.isEmpty)
	}

	@Test func aFailedAuditOpensTheIntegrityReport() async {
		let model = WorkspaceModel(library: FakeLibrary(exportError: .AuditFailed(violations: 2)), format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		await model.exportActualZip(to: URL(filePath: "/tmp/out.zip"))
		#expect(model.sheet == .integrityReport)
	}

	@Test func closingReturnsToTheEmptyState() async {
		let library = FakeLibrary()
		let model = WorkspaceModel(library: library, format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		model.go(to: .screen(.bills))
		await model.closeBudget()
		#expect(model.phase == .empty)
		#expect(model.overview == nil)
		#expect(model.destination == .start)
		#expect(library.session.closed)
	}

	@Test func aRestoredAccountThatNoLongerExistsFallsBackToAccounts() async {
		let model = WorkspaceModel(library: FakeLibrary(), format: MoneyFormat())
		model.destination = .account(id: "gone")
		await model.reopen(document: URL(filePath: "/tmp/budget"))
		#expect(model.destination == .screen(.accounts))
	}

	@Test func paletteItemsNavigateOrOpenTheirSheet() async {
		let model = WorkspaceModel(library: FakeLibrary(), format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		model.isPaletteShown = true
		model.activate(model.paletteIndex.results(for: "net").first!)
		#expect(model.destination == .screen(.netProfit))
		#expect(!model.isPaletteShown)
		model.activate(model.paletteIndex.results(for: "move").first!)
		#expect(model.sheet == .moveMoney)
	}

	@Test func denseOnlyTogglesOnBudget() async {
		let model = WorkspaceModel(library: FakeLibrary(), format: MoneyFormat(), preferences: InMemoryDefaults())
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		model.toggleDense()
		#expect(model.isDense)
		model.go(to: .screen(.bills))
		model.toggleDense()
		#expect(model.isDense)
		#expect(!model.canToggleDense)
	}

	@Test func aFailedAuditDuringImportOpensTheIntegrityReport() async {
		let model = WorkspaceModel(library: FakeLibrary(importError: .AuditFailed(violations: 4)), format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		#expect(model.phase == .empty)
		#expect(model.sheet == .integrityReport)
	}

	@Test func aSessionThatCantDescribeItselfIsClosedSoItsLockIsFreed() async {
		// R-REL-6
		let library = FakeLibrary()
		library.session.overviewErrors = [.Storage(message: "disk I/O error")]
		let model = WorkspaceModel(library: library, format: MoneyFormat())
		await model.reopen(document: URL(filePath: "/tmp/budget"))
		#expect(model.phase == .empty)
		#expect(library.session.closed)
		#expect(model.alert?.title == "We couldn't open this budget")
	}

	@Test func aFailedImportCanBeTriedAgain() async {
		let library = FakeLibrary(importError: .Storage(message: "disk I/O error"))
		let model = WorkspaceModel(library: library, format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		#expect(model.alert?.title == "We couldn't import that budget")
		await model.retryFailedAction()
		#expect(library.importDirectories.isEmpty, "read, and not saved yet")
		await model.saveImport()
		#expect(model.phase == .open)
		#expect(library.importDirectories.count == 1)
	}

	@Test func aMissingRowDuringARefreshDoesntRefreshForever() async throws {
		let library = FakeLibrary()
		let model = WorkspaceModel(library: library, format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		library.session.overviewErrors = Array(repeating: .NotFound(entity: "account", id: "a"), count: 50)
		let before = library.session.overviews
		await model.refresh()
		try await Task.sleep(for: .milliseconds(50))
		#expect(library.session.overviews == before + 1)
	}

	@Test func aChangeNoticeThatLandsWhileTheBudgetClosesRaisesNoAlert() async {
		let library = FakeLibrary()
		let folder = TestFolder("window")
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: folder.panels)
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		library.session.whileClosing = {
			library.session.overviewErrors = [.Io(message: "this budget is closed")]
			await model.refresh()
		}
		await model.closeBudget()
		#expect(model.alert == nil, "\(String(describing: model.alert))")
		#expect(model.phase == .empty)
	}

	@Test func undoAndRedoFollowTheCoresState() async {
		let library = FakeLibrary()
		library.session.undoable = 1
		let model = WorkspaceModel(library: library, format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		#expect(model.canUndo && !model.canRedo)
		await model.undo()
		#expect(!model.canUndo && model.canRedo)
		await model.redo()
		#expect(model.canUndo && !model.canRedo)
	}

	/// CEL-3: a goal can celebrate right after the person's own budget edit,
	/// and never after undo, redo or an edit that can't reach a goal.
	@Test func onlyTheOwnEditJustMadeCanCelebrateAGoal() async {
		let library = FakeLibrary()
		library.session.undoable = 1
		let model = WorkspaceModel(library: library, format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		#expect(!model.isRightAfterOwnEdit, "opening a budget is no edit")
		_ = await model.perform(.setBudget(month: Month(year: 2026, month: 12), categoryId: "c", amount: 100))
		#expect(model.isRightAfterOwnEdit)
		await model.undo()
		#expect(!model.isRightAfterOwnEdit)
		await model.redo()
		#expect(!model.isRightAfterOwnEdit)
		_ = await model.perform(.deleteTransaction(transactionId: "t"))
		#expect(!model.isRightAfterOwnEdit)
	}

	@Test func theEditMenuNamesWhatUndoAndRedoWillDo() async {
		let library = FakeLibrary()
		library.session.undoable = 1
		library.session.stepName = "Set Budget"
		let model = WorkspaceModel(library: library, format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		#expect(model.undoMenuTitle == "Undo Set Budget")
		#expect(model.redoMenuTitle == "Redo")
		await model.undo()
		#expect(model.undoMenuTitle == "Undo")
		#expect(model.redoMenuTitle == "Redo Set Budget")
		await model.closeBudget()
		#expect(model.undoMenuTitle == "Undo", "a closed budget names nothing")
		#expect(model.redoMenuTitle == "Redo")
	}

	@Test func aStepWithNoNameReadsPlainUndo() async {
		let library = FakeLibrary()
		library.session.undoable = 1
		let model = WorkspaceModel(library: library, format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		#expect(model.canUndo)
		#expect(model.undoMenuTitle == "Undo")
	}

	@Test func aChangeFromTheCoreRefreshesTheWindow() async throws {
		let library = FakeLibrary()
		let folder = TestFolder("window")
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: folder.panels)
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		library.session.readOnly = .openElsewhere
		let changed = try #require(library.session.changed)
		changed()
		var turns = 0
		while model.readOnly == nil, turns < 100 {
			await Task.yield()
			turns += 1
		}
		#expect(model.readOnly == .openElsewhere)
	}

	@Test func maintenanceCollectsTheOpenCheckWhileItRuns() async throws {
		let library = FakeLibrary()
		library.session.checking = true
		library.session.checkFinishesOnMaintain = 2
		let model = WorkspaceModel(library: library, format: MoneyFormat(), maintenanceInterval: .seconds(60), checkingInterval: .milliseconds(5))
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		var turns = 0
		while model.readOnly == nil, turns < 200 {
			try await Task.sleep(for: .milliseconds(5))
			turns += 1
		}
		#expect(model.readOnly == .auditFailed)
		#expect(library.session.maintained == 2, "once on open, so due bills post right away, then once on the timer")
		await model.closeBudget()
	}

	@Test func aMaintenanceCallCutShortByClosingTheBudgetShowsNoAlert() async throws {
		// The race behind RealCoreBillsScreenTests' flake: while the open check runs,
		// the timer's maintain() is in flight when the budget closes, and it fails
		// because the session it was asked on is gone.
		let library = FakeLibrary()
		library.session.checking = true
		library.session.checkFinishesOnMaintain = .max
		library.session.holdsTimerMaintain = true
		let model = WorkspaceModel(library: library, format: MoneyFormat(), maintenanceInterval: .seconds(60), checkingInterval: .milliseconds(5))
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		var turns = 0
		while !library.session.isHoldingMaintain, turns < 400 {
			try await Task.sleep(for: .milliseconds(5))
			turns += 1
		}
		try #require(library.session.isHoldingMaintain, "the timer's maintain() is in flight")
		await model.closeBudget()
		turns = 0
		while !library.session.heldMaintainFailed, turns < 400 {
			try await Task.sleep(for: .milliseconds(5))
			turns += 1
		}
		try #require(library.session.heldMaintainFailed)
		try await Task.sleep(for: .milliseconds(20))
		#expect(model.alert == nil, "a failure from a session the workspace no longer holds isn't the user's: \(String(describing: model.alert))")
		await model.reopen(document: URL(filePath: "/tmp/budget"))
		#expect(model.alert == nil)
		await model.closeBudget()
	}

	@Test func exportStaysOffUntilTheCoreCanExport() async {
		let library = FakeLibrary(canExport: false)
		let model = WorkspaceModel(library: library, format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		#expect(!model.canExport)
		await model.exportActualZip(to: URL(filePath: "/tmp/out.zip"))
		#expect(library.session.exports == 0)
	}
}

@MainActor
struct LaunchSplashOpenTests {
	@Test func slowMaintenanceAfterTheOpenDoesNotHoldTheLogo() async throws {
		let suite = TestDefaults.suite("veritas-launch-open-tests")
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let library = FakeLibrary()
		library.session.holdsFirstMaintain = true
		let model = WorkspaceModel(library: library, format: MoneyFormat())
		let splash = LaunchSplash(defaults: defaults, reduceMotion: false)
		splash.animationFinished()
		let reopening = Task { await model.reopen(document: URL(filePath: "/tmp/budget")) }
		var turns = 0
		while !library.session.isHoldingFirstMaintain, turns < 10_000 {
			await Task.yield()
			turns += 1
		}
		#expect(library.session.isHoldingFirstMaintain, "the reopen is still inside maintain()")
		#expect(model.phase == .open)
		splash.phaseChanged(to: model.phase)
		#expect(splash.stage == .handingOff, "the budget is usable, so the logo hands off")
		library.session.releaseFirstMaintain()
		await reopening.value
	}

	@Test func theLogoStaysWhileTheBudgetIsStillOpening() throws {
		let suite = TestDefaults.suite("veritas-launch-open-tests")
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let splash = LaunchSplash(defaults: defaults, reduceMotion: false)
		splash.animationFinished()
		splash.phaseChanged(to: .working)
		#expect(splash.stage == .holding)
		splash.phaseChanged(to: .empty)
		#expect(splash.stage == .handingOff, "a failed open hands off to the empty state")
	}
}

private final class FakeSession: BudgetSession, @unchecked Sendable {
	let exportError: FfiError?
	let canExport: Bool
	@Guarded var readOnly: ReadOnlyKind?
	@Guarded var overviewErrors: [FfiError] = []
	@Guarded var overviews = 0
	@Guarded var document = URL(filePath: "/tmp/budget.veritas")
	@Guarded var undoable = 0
	@Guarded var redoable = 0
	@Guarded var stepName: String?
	@Guarded var checking = false
	/// Which maintain() call finishes the open check.
	@Guarded var checkFinishesOnMaintain = 1
	@Guarded var exports = 0
	@Guarded var maintained = 0
	@Guarded var closed = false
	/// Holds the timer's maintain() until the session closes, then fails it as a closed core session does.
	@Guarded var holdsTimerMaintain = false
	/// Holds the open's own maintain(), as a slow schedule run or snapshot would.
	@Guarded var holdsFirstMaintain = false
	@Guarded private(set) var isHoldingFirstMaintain = false
	@Guarded private var firstHeld: CheckedContinuation<Void, Never>?
	@Guarded private(set) var isHoldingMaintain = false
	@Guarded private(set) var heldMaintainFailed = false
	@Guarded private var held: CheckedContinuation<Void, Never>?
	@Guarded var changed: (@Sendable () -> Void)?

	init(readOnly: ReadOnlyKind?, exportError: FfiError?, canExport: Bool) {
		self.readOnly = readOnly
		self.exportError = exportError
		self.canExport = canExport
	}

	func overview() async throws -> BudgetOverview {
		overviews += 1
		if !overviewErrors.isEmpty { throw overviewErrors.removeFirst() }
		return BudgetOverview(
			name: "Household",
			document: document,
			readOnly: readOnly,
			canUndo: undoable > 0,
			canRedo: redoable > 0,
			undoName: undoable > 0 ? stepName : nil,
			redoName: redoable > 0 ? stepName : nil,
			isChecking: checking,
			accountGroups: [SidebarGroup(name: "Cash", accounts: [SidebarAccount(id: "chk", name: "Checking", balance: 214_018)])]
		)
	}

	func undo() async throws {
		undoable -= 1
		redoable += 1
	}

	func redo() async throws {
		redoable -= 1
		undoable += 1
	}

	func maintain() async throws {
		maintained += 1
		if holdsFirstMaintain, maintained == 1 {
			await withCheckedContinuation { firstHeld = $0; isHoldingFirstMaintain = true }
		}
		if holdsTimerMaintain, maintained > 1, !closed {
			await withCheckedContinuation { held = $0; isHoldingMaintain = true }
			heldMaintainFailed = true
			throw FfiError.Storage(message: "the budget couldn't be reopened. Close it and open it again")
		}
		if checking, maintained >= checkFinishesOnMaintain {
			checking = false
			readOnly = .auditFailed
		}
	}

	func releaseFirstMaintain() {
		firstHeld?.resume()
		firstHeld = nil
	}

	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] {
		exports += 1
		if let exportError { throw exportError }
		return []
	}

	@Guarded var exportedFile = ExportedFile(fileName: "budget.json", bytes: Data("{}".utf8), losses: ["Rules are not in the file."])
	@Guarded private(set) var preparedExports: [String] = []

	func exportJson() async throws -> ExportedFile {
		preparedExports.append("json")
		if let exportError { throw exportError }
		return exportedFile
	}

	func exportCsv(today: String) async throws -> ExportedFile {
		preparedExports.append("csv")
		if let exportError { throw exportError }
		return exportedFile
	}

	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {
		self.changed = changed
	}

	@Guarded var whileClosing: (@MainActor () async -> Void)?

	func close() async {
		closed = true
		held?.resume()
		held = nil
		await whileClosing?()
	}
}

private final class FakeLibrary: BudgetLibrary, @unchecked Sendable {
	let session: FakeSession
	@Guarded var importErrors: [FfiError]
	@Guarded var drafts: [ReadyDraft] = []
	var importDirectories: [URL] { drafts.flatMap(\.triedToSaveTo) }
	@Guarded var created: [NewBudget] = []

	init(readOnly: ReadOnlyKind? = nil, importError: FfiError? = nil, exportError: FfiError? = nil, canExport: Bool = true) {
		session = FakeSession(readOnly: readOnly, exportError: exportError, canExport: canExport)
		importErrors = importError.map { [$0] } ?? []
	}

	func newBudgetDirectory() -> URL {
		URL(filePath: "/tmp/budgets/\(UUID().uuidString)", directoryHint: .isDirectory)
	}

	func open(document: URL) async throws -> any BudgetSession {
		session
	}

	func readActualZip(_ zip: URL) async throws -> any BudgetDraft {
		if !importErrors.isEmpty { throw importErrors.removeFirst() }
		let draft = ReadyDraft(session)
		drafts.append(draft)
		return draft
	}

	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession {
		created.append(budget)
		return session
	}

	func currencies() async throws -> [CurrencyOption] {
		FakeAmounts.currencies
	}

	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 {
		try FakeAmounts.evaluate(text)
	}
}

/// Go › Back and Forward (design/layouts.md §7): every page `go(to:)` shows is
/// remembered, as a browser does.
@MainActor
struct PageHistoryTests {
	private func opened() async -> WorkspaceModel {
		let model = WorkspaceModel(library: FakeLibrary(), format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/My Finances.zip"))
		return model
	}

	@Test func backAndForwardRetraceThePagesShown() async {
		let model = await opened()
		let start = model.destination
		#expect(!model.canGoBack)
		model.go(to: .screen(.bills))
		model.go(to: .screen(.goals))
		model.goBack()
		#expect(model.destination == .screen(.bills))
		#expect(model.arrival == .back)
		model.goBack()
		#expect(model.destination == start)
		#expect(!model.canGoBack)
		model.goForward()
		model.goForward()
		#expect(model.destination == .screen(.goals))
		#expect(!model.canGoForward)
	}

	@Test func goingSomewhereNewDropsWhatForwardHeld() async {
		let model = await opened()
		model.go(to: .screen(.bills))
		model.go(to: .screen(.goals))
		model.goBack()
		#expect(model.canGoForward)
		model.go(to: .screen(.reports))
		#expect(!model.canGoForward)
		model.goBack()
		#expect(model.destination == .screen(.bills))
	}

	@Test func showingThePageAlreadyShownAddsNoStep() async {
		let model = await opened()
		model.go(to: .screen(.forecast))
		model.go(to: .screen(.forecast))
		#expect(model.backHistory.count == 1)
	}

	@Test func settingsIsntAPageInTheHistory() async {
		let model = await opened()
		model.go(to: .screen(.bills))
		model.go(to: .screen(.settings))
		#expect(model.backHistory.count == 1)
		model.goBack()
		#expect(!model.isSettingsShown, "Back leaves Settings for the page before")
	}

	@Test func anAccountThatsGoneIsSkipped() async {
		let model = await opened()
		model.go(to: .screen(.bills))
		model.go(to: .account(id: "an-account-deleted-since"))
		model.go(to: .screen(.goals))
		model.goBack()
		#expect(model.destination == .screen(.bills))
	}

	@Test func aStepBackToThePageShowingIsSkipped() async {
		let model = await opened()
		let start = model.destination
		model.go(to: .screen(.bills))
		model.go(to: .account(id: "an-account-deleted-since"))
		model.go(to: .screen(.bills))
		model.goBack()
		#expect(model.destination == start, "Bills is showing, so Back goes past it")
	}

	@Test func pagesShownBeforeABudgetOpensArentInTheHistory() async {
		let model = WorkspaceModel(library: FakeLibrary(), format: MoneyFormat())
		model.go(to: .screen(.bills))
		await model.importActualZip(URL(filePath: "/tmp/My Finances.zip"))
		#expect(model.destination == .screen(.bills))
		#expect(!model.canGoBack, "Back would show \(model.backHistory)")
	}

	@Test func anotherBudgetOpeningStartsAFreshHistory() async {
		let library = FakeLibrary()
		let model = WorkspaceModel(library: library, format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/My Finances.zip"))
		model.go(to: .screen(.bills))
		model.go(to: .screen(.goals))
		model.goBack()
		library.session.document = URL(filePath: "/tmp/Other.veritas")
		await model.importActualZip(URL(filePath: "/tmp/Other.zip"))
		#expect(model.overview?.document == URL(filePath: "/tmp/Other.veritas"))
		#expect(!model.canGoBack, "Back would show \(model.backHistory)")
		#expect(!model.canGoForward, "Forward would show \(model.forwardHistory)")
	}

	@Test func theHistoryKeepsTheLatestPagesAndEndsWithTheBudget() async {
		let model = await opened()
		for index in 0..<(WorkspaceModel.historyLimit + 10) {
			model.go(to: index.isMultiple(of: 2) ? .screen(.bills) : .screen(.goals))
		}
		#expect(model.backHistory.count == WorkspaceModel.historyLimit)
		await model.closeBudget()
		#expect(!model.canGoBack)
		#expect(!model.canGoForward)
	}
}
