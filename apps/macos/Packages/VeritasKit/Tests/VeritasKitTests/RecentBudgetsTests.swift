import Foundation
import Testing
import VeritasCore
import VeritasTestSupport
@testable import VeritasKit

@MainActor
struct RecentBudgetsTests {
	nonisolated static func document(_ name: String) -> URL {
		URL(filePath: "/tmp/budgets/\(name).veritas")
	}

	@Test func theMostRecentComesFirstAndEachBudgetOnce() {
		let recents = RecentBudgets(defaults: nil, locate: { _ in .here })
		recents.opened(name: "Household", document: Self.document("a"))
		recents.opened(name: "Business", document: Self.document("b"))
		recents.opened(name: "Household", document: URL(filePath: "/tmp/budgets/../budgets/a.veritas"))
		#expect(recents.entries.map(\.name) == ["Household", "Business"], "the same file, however its path is spelled, is one budget")
		#expect(recents.entries(besides: Self.document("a")).map(\.name) == ["Business"], "the menus leave out the open budget")
		#expect(recents.entries.first?.place == "budgets", "the folder the file is in")
	}

	@Test func aMovedBudgetThatFellOffTheListIsStillHeld() {
		let recents = RecentBudgets(defaults: nil, locate: { _ in .here })
		recents.hold(Self.document("a"))
		recents.moved(from: Self.document("a"), to: Self.document("b"), name: "Household")
		#expect(recents.isHeld(Self.document("b")) && !recents.isHeld(Self.document("a")))
	}

	@Test func itKeepsTheTenMostRecent() {
		let recents = RecentBudgets(defaults: nil, locate: { _ in .here })
		for index in 1...12 {
			recents.opened(name: "Budget \(index)", document: Self.document("\(index)"))
		}
		#expect(recents.entries.count == RecentBudgets.limit)
		#expect(recents.entries.first?.name == "Budget 12")
		#expect(recents.entries.last?.name == "Budget 3")
	}

	@Test func aRenamedBudgetKeepsItsPlace() {
		let recents = RecentBudgets(defaults: nil, locate: { _ in .here })
		recents.opened(name: "Household", document: Self.document("a"))
		recents.opened(name: "Business", document: Self.document("b"))
		recents.renamed("Home", document: Self.document("a"))
		recents.renamed("Never opened", document: Self.document("c"))
		#expect(recents.entries.map(\.name) == ["Business", "Home"])
	}

	@Test func aFolderThatsGoneIsDropped() {
		var gone: Set<URL> = []
		let recents = RecentBudgets(defaults: nil, locate: { gone.contains($0) ? .gone : .here })
		recents.opened(name: "Household", document: Self.document("a"))
		recents.opened(name: "Business", document: Self.document("b"))
		gone.insert(Self.document("a"))
		recents.forgetMissing()
		#expect(recents.entries.map(\.name) == ["Business"])
	}

	@Test func aBudgetOnADisconnectedDriveStaysButIsUnavailable() {
		let places: [URL: RecentBudgets.Location] = [Self.document("drive"): .unmounted, Self.document("deleted"): .gone]
		let recents = RecentBudgets(defaults: nil, locate: { places[$0] ?? .here })
		recents.opened(name: "Deleted", document: Self.document("deleted"))
		recents.opened(name: "On the drive", document: Self.document("drive"))
		recents.opened(name: "Household", document: Self.document("a"))
		recents.forgetMissing()
		#expect(recents.entries.map(\.name) == ["Household", "On the drive"], "a deleted folder goes; an unplugged drive's budget stays")
		#expect(recents.entries.map(recents.isAvailable) == [true, false])
	}

	@Test func aFolderOnAVolumeThatIsntMountedIsUnmountedNotGone() throws {
		let here = FileManager.default.temporaryDirectory
		#expect(RecentBudgets.location(here) == .here)
		#expect(RecentBudgets.location(URL(filePath: "/Volumes/Veritas-\(UUID().uuidString)/budgets/a")) == .unmounted)
		#expect(RecentBudgets.location(here.appending(path: "veritas-\(UUID().uuidString)")) == .gone)
	}

	@Test func theListIsAnAppPreferenceThatOutlivesTheWindow() throws {
		let suite = TestDefaults.suite("veritas-recent-budgets-tests")
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		defaults.removePersistentDomain(forName: suite)
		RecentBudgets(defaults: defaults, locate: { _ in .here }).opened(name: "Household", document: Self.document("a"))
		let later = RecentBudgets(defaults: defaults, locate: { _ in .here })
		#expect(later.entries.map(\.name) == ["Household"])
		let afterADelete = RecentBudgets(defaults: defaults, locate: { _ in .gone })
		#expect(afterADelete.entries.isEmpty, "a folder gone since last launch is dropped on the next")
		later.opened(name: "Household", document: Self.document("a"))
		later.clear()
		#expect(RecentBudgets(defaults: defaults, locate: { _ in .here }).entries.isEmpty)
	}

	@Test func aWindowWithNothingToRestoreReopensTheLastBudgetUnlessItsOpenElsewhere() {
		var unplugged = false
		let recents = RecentBudgets(defaults: nil, locate: { _ in unplugged ? .unmounted : .here })
		recents.opened(name: "Business", document: Self.document("b"))
		recents.opened(name: "Household", document: Self.document("a"))
		recents.hold(Self.document("a"))
		#expect(recents.budgetToReopen == nil, "another window has it open")
		recents.release(Self.document("a"))
		#expect(recents.budgetToReopen?.name == "Household", "the most recent, not the next one down")
		unplugged = true
		#expect(recents.budgetToReopen == nil, "its drive isn't connected")
	}

	@Test func closingTheWindowAndOpeningANewOneReopensTheBudget() async {
		let library = SwitchingLibrary()
		let recents = RecentBudgets(defaults: nil, locate: { _ in .here })
		let first = WorkspaceModel(library: library, recents: recents, format: MoneyFormat())
		await first.reopen(document: Self.document("a"))
		let alongside = WorkspaceModel(library: library, recents: recents, format: MoneyFormat())
		await alongside.reopenMostRecent()
		#expect(alongside.phase == .empty, "a second window doesn't open the same budget")
		await first.closeBudget()
		let later = WorkspaceModel(library: library, recents: recents, format: MoneyFormat())
		await later.reopenMostRecent()
		#expect(later.overview?.name == "a")
	}

	@Test func twoWindowsOpeningAtOnceDontBothPickTheLastBudget() async {
		let library = SwitchingLibrary()
		let recents = RecentBudgets(defaults: nil, locate: { _ in .here })
		recents.opened(name: "a", document: Self.document("a"))
		library.holdsOpen = true
		let first = WorkspaceModel(library: library, recents: recents, format: MoneyFormat())
		let second = WorkspaceModel(library: library, recents: recents, format: MoneyFormat())
		let opening = Task { await first.reopenMostRecent() }
		while !library.isHoldingOpen { await Task.yield() }
		await second.reopenMostRecent()
		#expect(second.phase == .empty, "the first window already holds it, though it hasn't finished opening")
		library.releaseOpen()
		await opening.value
		#expect(first.overview?.name == "a")
		#expect(library.log == ["open a"])
	}

	@Test func aWindowRestoringABudgetHoldsItAgainstAnEmptyWindowAtLaunch() async {
		let library = SwitchingLibrary()
		let recents = RecentBudgets(defaults: nil, locate: { _ in .here })
		recents.opened(name: "a", document: Self.document("a"))
		library.holdsOpen = true
		let restoring = WorkspaceModel(library: library, recents: recents, format: MoneyFormat())
		let empty = WorkspaceModel(library: library, recents: recents, format: MoneyFormat())
		let opening = Task { await restoring.reopen(document: Self.document("a")) }
		while !library.isHoldingOpen { await Task.yield() }
		await empty.reopenMostRecent()
		#expect(empty.phase == .empty, "the restoring window holds it, though it hasn't finished opening")
		library.releaseOpen()
		await opening.value
		#expect(restoring.overview?.name == "a")
		#expect(library.log == ["open a"])
		#expect(recents.budgetToReopen == nil, "held once, by the window that opened it")
		await restoring.closeBudget()
		#expect(recents.budgetToReopen?.name == "a", "and released when it closes")
	}

	@Test func aRestoreThatFailsLeavesTheBudgetFree() async {
		let library = SwitchingLibrary()
		library.missing.insert(Self.document("a"))
		let recents = RecentBudgets(defaults: nil, locate: { _ in .here })
		recents.opened(name: "a", document: Self.document("a"))
		let restoring = WorkspaceModel(library: library, recents: recents, format: MoneyFormat())
		await restoring.reopen(document: Self.document("a"))
		#expect(restoring.phase == .empty)
		#expect(recents.budgetToReopen?.name == "a")
	}

	@Test func aBudgetThatFailsToReopenIsntLeftHeld() async {
		let library = SwitchingLibrary()
		library.missing.insert(Self.document("a"))
		let recents = RecentBudgets(defaults: nil, locate: { _ in .here })
		recents.opened(name: "a", document: Self.document("a"))
		let window = WorkspaceModel(library: library, recents: recents, format: MoneyFormat())
		await window.reopenMostRecent()
		#expect(window.phase == .empty)
		#expect(recents.budgetToReopen?.name == "a", "the next window may try it again")
	}

	@Test func closingOneOfTwoWindowsOnABudgetKeepsItHeld() async {
		let library = SwitchingLibrary()
		let recents = RecentBudgets(defaults: nil, locate: { _ in .here })
		let first = WorkspaceModel(library: library, recents: recents, format: MoneyFormat())
		let second = WorkspaceModel(library: library, recents: recents, format: MoneyFormat())
		await first.reopen(document: Self.document("a"))
		await second.reopen(document: Self.document("a"))
		await first.closeBudget()
		#expect(recents.budgetToReopen == nil, "the second window still has it open")
		await second.closeBudget()
		#expect(recents.budgetToReopen?.name == "a")
	}

	@Test func drawingTheMenusNeverLooksAtTheDisk() {
		var looks = 0
		let recents = RecentBudgets(defaults: nil, locate: { _ in looks += 1; return .here })
		recents.opened(name: "Household", document: Self.document("a"))
		recents.opened(name: "Business", document: Self.document("b"))
		let afterOpening = looks
		for _ in 0..<20 {
			_ = recents.entries.map(recents.isAvailable)
		}
		#expect(looks == afterOpening, "a drive that doesn't answer can't freeze the menu")
	}

	@Test func switchingClosesTheOpenBudgetBeforeOpeningTheNext() async throws {
		let library = SwitchingLibrary()
		let model = WorkspaceModel(library: library, recents: RecentBudgets(defaults: nil, locate: { _ in .here }), format: MoneyFormat())
		await model.reopen(document: Self.document("a"))
		await model.reopen(document: Self.document("b"))
		#expect(model.recents.entries.map(\.name) == ["b", "a"])
		library.log = []

		let offered = model.recents.entries(besides: model.overview?.document)
		let household = try #require(offered.first)
		await model.switchTo(household)
		#expect(library.log == ["close b", "open a"], "the lock and snapshots settle before the next budget opens")
		#expect(model.overview?.name == "a")
		#expect(model.recents.entries.map(\.name) == ["a", "b"])

		library.log = []
		await model.switchTo(RecentBudgets.Entry(name: "a", document: Self.document("a")))
		#expect(library.log.isEmpty, "choosing the open budget does nothing")
	}

	@Test func aSecondSwitchWaitsForTheFirstToFinishClosing() async throws {
		let library = SwitchingLibrary()
		let model = WorkspaceModel(library: library, recents: RecentBudgets(defaults: nil, locate: { _ in .here }), format: MoneyFormat())
		await model.reopen(document: Self.document("c"))
		await model.reopen(document: Self.document("a"))
		await model.reopen(document: Self.document("b"))
		library.log = []
		library.holdsClose = true
		let first = Task { await model.switchTo(RecentBudgets.Entry(name: "a", document: Self.document("a"))) }
		while !library.isHoldingClose { await Task.yield() }
		#expect(model.phase == .working, "the menus are off while the budget closes")
		await model.switchTo(RecentBudgets.Entry(name: "c", document: Self.document("c")))
		library.releaseClose()
		await first.value
		#expect(library.log == ["close b", "open a"], "the second switch never started")
		#expect(model.overview?.name == "a")
		#expect(model.phase == .open)
	}

	@Test func aBudgetThatCantOpenLeavesTheWindowEmptyAndTheListWithoutIt() async {
		let library = SwitchingLibrary()
		var gone: Set<URL> = []
		let model = WorkspaceModel(library: library, recents: RecentBudgets(defaults: nil, locate: { gone.contains($0) ? .gone : .here }), format: MoneyFormat())
		await model.reopen(document: Self.document("a"))
		await model.reopen(document: Self.document("b"))
		gone.insert(Self.document("a"))
		library.missing.insert(Self.document("a"))
		await model.switchTo(RecentBudgets.Entry(name: "a", document: Self.document("a")))
		#expect(model.phase == .empty)
		#expect(model.alert != nil)
		#expect(model.recents.entries.map(\.name) == ["b"])
	}

	@Test func aWindowIsntSettledUntilItKnowsWhetherThereIsABudgetToReopen() async {
		let library = SwitchingLibrary()
		let recents = RecentBudgets(defaults: nil, locate: { _ in .here })
		recents.opened(name: "a", document: Self.document("a"))
		library.holdsOpen = true
		let model = WorkspaceModel(library: library, recents: recents, format: MoneyFormat())
		#expect(!model.hasRestored, "the window shows no empty state before this")
		let restoring = Task { await model.restore(document: nil) }
		while !library.isHoldingOpen { await Task.yield() }
		#expect(!model.hasRestored)
		library.releaseOpen()
		#expect(await restoring.value)
		#expect(model.hasRestored)

		let nothing = WorkspaceModel(library: SwitchingLibrary(), recents: RecentBudgets(defaults: nil, locate: { _ in .here }), format: MoneyFormat())
		#expect(await nothing.restore(document: nil) == false)
		#expect(nothing.hasRestored, "with nothing to reopen, the empty state is the answer")
	}

	@Test func deletingTheOpenBudgetClosesItThenTrashesItsFolder() async {
		let library = SwitchingLibrary()
		let model = WorkspaceModel(library: library, recents: RecentBudgets(defaults: nil, locate: { _ in .here }), format: MoneyFormat())
		await model.reopen(document: Self.document("a"))
		model.askToDelete(name: "a", document: Self.document("a"))
		#expect(model.pendingDeletion?.isOpen == true)
		#expect(model.pendingDeletion?.title == "\"a\"")
		await model.confirmDeletion(model.pendingDeletion!)
		#expect(library.log == ["open a", "close a"])
		#expect(library.trashed == [Self.document("a")])
		#expect(model.phase == .empty)
		#expect(model.pendingDeletion == nil)
		#expect(model.recents.entries.isEmpty)
	}

	@Test func deletingAnotherBudgetLeavesTheOpenOneAlone() async {
		let library = SwitchingLibrary()
		let model = WorkspaceModel(library: library, recents: RecentBudgets(defaults: nil, locate: { _ in .here }), format: MoneyFormat())
		await model.reopen(document: Self.document("a"))
		await model.reopen(document: Self.document("b"))
		model.askToDelete(name: "a", document: Self.document("a"))
		#expect(model.pendingDeletion?.isOpen == false)
		await model.confirmDeletion(model.pendingDeletion!)
		#expect(library.trashed == [Self.document("a")])
		#expect(model.overview?.name == "b")
		#expect(model.recents.entries.map(\.name) == ["b"])
	}

	@Test func deletingABudgetDropsEverythingTheMacKeptForIt() async throws {
		let settings = InMemoryBudgetSettings()
		var packet = StatementPacket.standard()
		packet.addPreface()
		for name in ["a", "b"] {
			let folder = Self.document(name)
			for year in [2025, 2026] { settings.setStatementPacket(packet, for: folder, year: year) }
			settings.setCollapsedGroups(["housing"], for: folder)
			settings.setPins([.goal(id: "g")], for: folder)
		}
		let model = WorkspaceModel(library: SwitchingLibrary(), localSettings: settings, recents: RecentBudgets(defaults: nil, locate: { _ in .here }), format: MoneyFormat())
		model.askToDelete(name: "a", document: Self.document("a"))
		await model.confirmDeletion(model.pendingDeletion!)
		#expect(settings.statementPackets(for: Self.document("a"))[2025] == nil)
		#expect(settings.statementPackets(for: Self.document("a"))[2026] == nil)
		#expect(settings.collapsedGroups(for: Self.document("a")).isEmpty)
		#expect(settings.pins(for: Self.document("a")).isEmpty)
		#expect(settings.statementPackets(for: Self.document("b"))[2026] == packet)
		#expect(settings.collapsedGroups(for: Self.document("b")) == ["housing"])
		#expect(settings.pins(for: Self.document("b")).count == 1)
	}

	@Test func aBudgetOpenInAnotherWindowIsntDeleted() async {
		let library = SwitchingLibrary()
		let recents = RecentBudgets(defaults: nil, locate: { _ in .here })
		let other = WorkspaceModel(library: library, recents: recents, format: MoneyFormat())
		let model = WorkspaceModel(library: library, recents: recents, format: MoneyFormat())
		await other.reopen(document: Self.document("a"))
		model.askToDelete(name: "a", document: Self.document("a"))
		await model.confirmDeletion(model.pendingDeletion!)
		#expect(library.trashed.isEmpty)
		#expect(model.alert != nil)
		#expect(other.overview?.name == "a")
	}

	@Test func aBudgetTwoWindowsHaveOpenIsntDeletedFromEither() async {
		let library = SwitchingLibrary()
		let recents = RecentBudgets(defaults: nil, locate: { _ in .here })
		let first = WorkspaceModel(library: library, recents: recents, format: MoneyFormat())
		let second = WorkspaceModel(library: library, recents: recents, format: MoneyFormat())
		await first.reopen(document: Self.document("a"))
		await second.reopen(document: Self.document("a"))
		second.askToDelete(name: "a", document: Self.document("a"))
		#expect(second.pendingDeletion?.isOpen == true)
		await second.confirmDeletion(second.pendingDeletion!)
		#expect(library.trashed.isEmpty)
		#expect(second.alert != nil)
		#expect(second.overview?.name == "a", "the window that asked still has it open")
		#expect(first.overview?.name == "a")
		#expect(!library.log.contains("close a"))
	}

	@Test func aBudgetAnotherProcessHoldsIsntDeleted() async {
		let library = SwitchingLibrary()
		library.opensReadOnly = .openElsewhere
		let model = WorkspaceModel(library: library, recents: RecentBudgets(defaults: nil, locate: { _ in .here }), format: MoneyFormat())
		await model.reopen(document: Self.document("a"))
		#expect(model.readOnly == .openElsewhere)
		model.askToDelete(name: "a", document: Self.document("a"))
		await model.confirmDeletion(model.pendingDeletion!)
		#expect(library.trashed.isEmpty)
		#expect(model.alert != nil)
		#expect(model.overview?.name == "a", "it stays open")
	}

	@Test func aFailedTrashKeepsTheBudgetListed() async {
		let library = SwitchingLibrary()
		library.trashFails = true
		let model = WorkspaceModel(library: library, recents: RecentBudgets(defaults: nil, locate: { _ in .here }), format: MoneyFormat())
		await model.reopen(document: Self.document("a"))
		await model.reopen(document: Self.document("b"))
		model.askToDelete(name: "a", document: Self.document("a"))
		await model.confirmDeletion(model.pendingDeletion!)
		#expect(model.alert != nil)
		#expect(model.recents.entries.map(\.name).contains("a"))
	}

	@Test func aRecentFileIsLookedForWhereItsBookmarkPointsWithItsAccess() async {
		let moved = URL(filePath: "/tmp/elsewhere/Household.veritas")
		let accessing = Locked<[URL]>([])
		let bookmarks = RecentBookmarks(
			make: { Data($0.path.utf8) },
			resolve: { _ in moved },
			startAccessing: { url in accessing.update { $0.append(url) }; return true },
			stopAccessing: { url in accessing.update { $0.removeAll { $0 == url } } }
		)
		var seenWithAccess: [URL] = []
		let recents = RecentBudgets(defaults: nil, locate: { url in
			seenWithAccess.append(url)
			return url == moved && accessing.value.contains(url) ? .here : .gone
		}, bookmarks: bookmarks)
		recents.opened(name: "Household", document: Self.document("Household"))
		recents.forgetMissing()
		#expect(recents.entries.map(\.name) == ["Household"], "the bookmark followed the file")
		#expect(seenWithAccess.allSatisfy { $0 == moved })
		let opened = await recents.withAccess(to: Self.document("Household")) { url in (url, accessing.value) }
		#expect(opened.0 == moved)
		#expect(opened.1 == [moved], "opened with the access the bookmark grants")
		#expect(accessing.value.isEmpty, "and given back after")
	}

	@Test func aFileNotInTheListOpensAsItIs() async {
		let recents = RecentBudgets(defaults: nil, locate: { _ in .here }, bookmarks: .none)
		let file = Self.document("From Finder")
		#expect(await recents.withAccess(to: file) { $0 } == file)
	}
}

/// Opens one session per file, named after it, and logs opens and closes.
final class SwitchingLibrary: BudgetLibrary, @unchecked Sendable {
	@Guarded var log: [String] = []
	@Guarded var trashed: [URL] = []
	@Guarded var opensReadOnly: ReadOnlyKind?
	@Guarded var opensWithUndo = false
	/// What each budget's file holds, by name.
	@Guarded var kept: [String: PacketsAndPins] = [:]
	@Guarded var refusesPacketsAndPins = false
	/// The open session says once that its file changed elsewhere.
	@Guarded var changedElsewhere = false
	/// Holds the next maintenance until `releaseMaintain`: the end of an open, with the window already usable.
	@Guarded var holdsMaintain = false
	@Guarded private(set) var isHoldingMaintain = false
	@Guarded private var heldMaintain: CheckedContinuation<Void, Never>?

	func maintaining() async {
		guard holdsMaintain else { return }
		holdsMaintain = false
		await withCheckedContinuation { heldMaintain = $0; isHoldingMaintain = true }
	}

	func releaseMaintain() {
		heldMaintain?.resume()
		heldMaintain = nil
	}

	/// Holds the next write until `releaseWrite`, as a slow disk would.
	@Guarded var holdsWrite = false
	@Guarded private(set) var isHoldingWrite = false
	@Guarded private var heldWrite: CheckedContinuation<Void, Never>?

	func writing() async {
		guard holdsWrite else { return await Task.yield() }
		holdsWrite = false
		await withCheckedContinuation { heldWrite = $0; isHoldingWrite = true }
	}

	func releaseWrite() {
		isHoldingWrite = false
		heldWrite?.resume()
		heldWrite = nil
	}
	@Guarded var conflict: DocumentConflict?
	/// The step Undo takes back, and what taking it back does.
	@Guarded var undoName: String?
	@Guarded var undoing: (@Sendable (SwitchingSession) throws -> Void)?
	@Guarded var commands: [Command] = []
	@Guarded private(set) var sessions: [SwitchingSession] = []
	@Guarded var trashFails = false

	func trashBudget(document: URL, settings: any LocalBudgetSettings) async throws {
		if trashFails { throw FfiError.Io(message: "Can't move it to the Trash.") }
		trashed.append(document)
		settings.forget(document)
	}

	@Guarded var missing: Set<URL> = []
	/// Holds the next open until `releaseOpen`, as a slow open would.
	@Guarded var holdsOpen = false
	@Guarded private(set) var isHoldingOpen = false
	@Guarded private var heldOpen: CheckedContinuation<Void, Never>?

	func releaseOpen() {
		heldOpen?.resume()
		heldOpen = nil
	}

	/// Holds the next close until `releaseClose`, as a slow close would.
	@Guarded var holdsClose = false
	@Guarded private(set) var isHoldingClose = false
	@Guarded private var heldClose: CheckedContinuation<Void, Never>?

	func closed(_ name: String) async {
		if holdsClose {
			holdsClose = false
			await withCheckedContinuation { heldClose = $0; isHoldingClose = true }
		}
		log.append("close \(name)")
	}

	func releaseClose() {
		heldClose?.resume()
		heldClose = nil
	}

	func open(document: URL) async throws -> any BudgetSession {
		if missing.contains(document) { throw FfiError.Io(message: "\(document.path) doesn't hold a budget") }
		if holdsOpen {
			holdsOpen = false
			await withCheckedContinuation { heldOpen = $0; isHoldingOpen = true }
		}
		let name = DocumentNames.name(of: document)
		log.append("open \(name)")
		let session = SwitchingSession(name: name, directory: document, readOnly: opensReadOnly, canStep: opensWithUndo) { [weak self] in await self?.closed(name) }
		session.library = self
		sessions.append(session)
		return session
	}

	func importActualZip(_ zip: URL, saveAs document: URL) async throws -> any BudgetSession { try await open(document: document) }
	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession { try await open(document: document) }
	func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
}

final class SwitchingSession: BudgetSession, @unchecked Sendable {
	let name: String
	@Guarded var directory: URL
	let closed: () async -> Void
	@Guarded private var isClosed = false
	let canExport = true

	let readOnly: ReadOnlyKind?
	let canStep: Bool
	@Guarded private var changed: (@Sendable () -> Void)?

	init(name: String, directory: URL, readOnly: ReadOnlyKind? = nil, canStep: Bool = false, closed: @escaping () async -> Void) {
		self.name = name
		self.directory = directory
		self.readOnly = readOnly
		self.canStep = canStep
		self.closed = closed
	}

	func overview() async throws -> BudgetOverview {
		let reloadNeeded = library?.changedElsewhere == true
		if reloadNeeded { library?.changedElsewhere = false }
		return BudgetOverview(name: name, document: directory, readOnly: readOnly, conflict: library?.conflict, reloadNeeded: reloadNeeded, canUndo: canStep, canRedo: canStep, undoName: library?.undoName, accountGroups: [])
	}

	weak var library: SwitchingLibrary?

	func savedGenerations() async -> Set<String> { ["1"] }

	func packetsAndPins() async throws -> PacketsAndPins { library?.kept[name] ?? PacketsAndPins() }

	func perform(_ command: Command) async throws {
		guard let library else { return }
		await library.writing()
		if isClosed { throw FfiError.Io(message: "The budget is closed.") }
		if library.refusesPacketsAndPins { throw FfiError.Storage(message: "The disk is full.") }
		library.commands.append(command)
		var kept = library.kept[name] ?? PacketsAndPins()
		switch command {
		case .setPins(let pins):
			let read = PacketsAndPins(packets: [], pins: pins)
			(kept.pins, kept.otherPins) = (read.pins, read.otherPins)
		case .setStatementPacket(let year, let content, _):
			kept.packets[Int(year)] = content.flatMap(StatementPacket.init(text:))
		case .moveIntoFile(let packets, let pins):
			let moved = PacketsAndPins(packets: packets, pins: pins)
			kept.packets.merge(moved.packets) { $1 }
			kept.pins = moved.pins
		default: break
		}
		library.kept[name] = kept
	}

	func undo() async throws {}
	func redo() async throws {}
	func undoStep() async throws -> String? {
		let name = library?.undoName
		try library?.undoing?(self)
		return name
	}
	func maintain() async throws { await library?.maintaining() }
	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws { self.changed = changed }
	func close() async {
		isClosed = true
		await closed()
	}

	/// A change made outside this window, as another process's write would announce.
	func announceChange() { changed?() }
}
