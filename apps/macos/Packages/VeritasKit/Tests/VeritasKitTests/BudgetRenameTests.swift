import Foundation
import Testing
import VeritasCore
import VeritasTestSupport
@testable import VeritasKit

/// Rename… on the budget's name in the sidebar: the `.veritas` file moves to
/// the new name in its folder, and the budget, the recent list and the
/// backups follow it.
@MainActor
struct BudgetRenameTests {
	let scratch: URL
	let documents: URL
	let library: CoreBudgetLibrary
	let defaults: UserDefaults
	let suite = TestDefaults.suite("veritas-rename-tests")

	init() throws {
		scratch = URL.temporaryDirectory.appending(path: "veritas-rename-\(UUID().uuidString)", directoryHint: .isDirectory)
		documents = scratch.appending(path: "Documents", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
		library = CoreBudgetLibrary(workingCopies: scratch.appending(path: "WorkingCopies", directoryHint: .isDirectory), device: "Test Mac")
		defaults = try #require(UserDefaults(suiteName: suite))
	}

	private func cleanUp() {
		defaults.removePersistentDomain(forName: suite)
		try? FileManager.default.removeItem(at: scratch)
	}

	private func document(_ name: String) -> URL {
		documents.appending(path: "\(name).veritas")
	}

	private func exists(_ url: URL) -> Bool {
		FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
	}

	private static let household = NewBudget(
		name: "Household", currencyCode: "USD", numberStyle: .commaDot,
		accounts: [StartingAccount(name: "Checking", type: .checking, balance: 214_018)],
		hasRetirementPlan: false, hasHealthSavingsAccount: false
	)

	/// A window on `name`, with Household and Cabin both in the recent list.
	private func openWindow(on name: String, recents: RecentBudgets, settings: InMemoryBudgetSettings = InMemoryBudgetSettings()) async throws -> WorkspaceModel {
		for other in ["Cabin", name] {
			await (try await library.createBudget(Self.household, saveAs: document(other))).close()
			recents.opened(name: other, document: document(other))
		}
		let model = WorkspaceModel(library: library, localSettings: settings, recents: recents, format: MoneyFormat(), panels: ScratchPanels(folder: documents, toOpen: document(name)), bridgeRoot: nil)
		await model.openOther()
		try #require(model.phase == .open)
		return model
	}

	@Test func renamingMovesTheFileAndTheBudgetRecentsAndSavesFollowIt() async throws {
		defer { cleanUp() }
		let recents = RecentBudgets(defaults: defaults)
		let model = try await openWindow(on: "Household", recents: recents)
		#expect(model.canRenameBudget)
		model.startRenamingBudget()
		#expect(model.isRenamingBudget)

		#expect(await model.renameBudget(to: "  Our money "))
		#expect(!model.isRenamingBudget)
		#expect(!exists(document("Household")), "the file moved instead of being copied")
		#expect(exists(document("Our money")))
		#expect(model.overview?.name == "Our money", "the budget goes by its new file name")
		#expect(model.overview?.document.lastPathComponent == "Our money.veritas")
		#expect(recents.entries.map(\.name) == ["Our money", "Cabin"], "the entry keeps its place under the new name")
		#expect(recents.isHeld(document("Our money")))
		#expect(!recents.isHeld(document("Household")))

		_ = try await model.session?.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 5_000), loan: nil)
		await model.closeBudget()
		#expect(!exists(document("Household")), "a save after the rename never writes the old name back")
		#expect(library.workingCopies.all().count == 2, "the same working copy, not a new budget")

		let reopened = try await library.open(document: document("Our money"))
		#expect(try await reopened.overview().name == "Our money")
		#expect(try await reopened.overview().accounts.map(\.name).contains("Rainy day"))
		await reopened.close()
	}

	@Test func aNameAnotherFileHasIsRefusedAndNothingMoves() async throws {
		defer { cleanUp() }
		let recents = RecentBudgets(defaults: defaults)
		let model = try await openWindow(on: "Household", recents: recents)
		await #expect(throws: DocumentError.refused(DocumentWords.renameTaken("Cabin"))) {
			_ = try await library.renameBudget(try #require(model.session), to: "Cabin")
		}
		#expect(!(await model.renameBudget(to: "Cabin")))
		#expect(exists(document("Household")) && exists(document("Cabin")))
		#expect(model.overview?.name == "Household")
		#expect(recents.entries.map(\.name) == ["Household", "Cabin"])
		await model.closeBudget()
	}

	@Test func aNameThatOnlyChangesCaseIsARename() async throws {
		defer { cleanUp() }
		let model = try await openWindow(on: "Household", recents: RecentBudgets(defaults: defaults))
		#expect(await model.renameBudget(to: "household"))
		#expect(model.overview?.name == "household")
		let names = try FileManager.default.contentsOfDirectory(atPath: documents.path(percentEncoded: false))
		#expect(names.contains("household.veritas") && !names.contains("Household.veritas"))
		await model.closeBudget()
	}

	@Test(arguments: [
		("", DocumentWords.renameNameMissing),
		("   ", DocumentWords.renameNameMissing),
		("Home/Away", DocumentWords.renameSlash),
		("Home:Away", DocumentWords.renameSlash),
		(".hidden", DocumentWords.renamePeriod)
	])
	func aNameThatCantBeAFileNameSaysWhy(typed: String, problem: String) {
		defer { cleanUp() }
		#expect(DocumentNames.renameProblem(typed) == problem)
	}

	@Test func aReadOnlyWindowCantRename() async throws {
		defer { cleanUp() }
		let model = try await openWindow(on: "Household", recents: RecentBudgets(defaults: defaults))
		let second = try await library.open(document: document("Household"))
		#expect(try await second.overview().readOnly != nil)
		await #expect(throws: DocumentError.refused(DocumentWords.renameReadOnly)) {
			_ = try await library.renameBudget(second, to: "Elsewhere")
		}
		#expect(!exists(document("Elsewhere")))
		await second.close()
		await model.closeBudget()
	}

	@Test func backupsKeepTheirFolderAndFilesUnderTheNewName() async throws {
		defer { cleanUp() }
		let backups = scratch.appending(path: "Backups", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
		let model = try await openWindow(on: "Household", recents: RecentBudgets(defaults: defaults))
		let session = try #require(model.session)
		try await session.setBackupFolder(backups)
		try await session.backUpNow(today: "2026-12-14")
		let before = try FileManager.default.contentsOfDirectory(atPath: backups.path(percentEncoded: false)).filter { !$0.hasPrefix(".") }
		#expect(before == ["Household"])

		#expect(await model.renameBudget(to: "Our money"))
		try await session.backUpNow(today: "2026-12-15")
		let after = try FileManager.default.contentsOfDirectory(atPath: backups.path(percentEncoded: false)).filter { !$0.hasPrefix(".") }
		#expect(after == ["Our money"], "the folder followed the rename instead of a new one starting")
		let files = try FileManager.default.contentsOfDirectory(atPath: backups.appending(path: "Our money").path(percentEncoded: false)).filter { !$0.hasPrefix(".") }.sorted()
		#expect(Set(files.map { $0.prefix(10) }) == ["2026-12-14", "2026-12-15"], "the earlier day's backups were kept: \(files)")
		#expect(files.allSatisfy { $0.dropFirst(11).hasPrefix("Our money.") }, "and renamed with the budget: \(files)")
		await model.closeBudget()
	}

	/// Every setting this Mac keeps for one budget, each set to something that isn't its default.
	private func customize(_ settings: InMemoryBudgetSettings, for budget: URL, folder: URL) throws {
		try settings.rememberBackupFolder(folder, for: budget)
		settings.setBackupSchedule(.weekly, for: budget)
		settings.setSnapshotRetention(Retention(hourly: 6, daily: 5, monthly: 4, operationDays: 3), for: budget)
		settings.setPins([.goal(id: "g")], for: budget)
		settings.setCollapsedGroups(["housing"], for: budget)
		settings.setSetupPending(true, for: budget)
		settings.setDismissedNotices(["banner": "said"], for: budget)
		settings.setRegisterColumnWidths(RegisterColumnWidths(fixed: ["amount": 140]), for: budget, register: "all")
		var packet = StatementPacket.standard()
		packet.addPreface()
		settings.setStatementPacket(packet, for: budget, year: 2026)
	}

	/// `window` is the budget once it's been opened, which takes its packets and pins into the file.
	private func expectCustomized(_ settings: InMemoryBudgetSettings, for budget: URL, folder: URL, in window: WorkspaceModel? = nil, _ comment: Comment) {
		#expect(settings.ownBackupFolder(for: budget) == folder, comment)
		#expect(settings.backupSchedule(for: budget) == .weekly, comment)
		#expect(settings.snapshotRetention(for: budget)?.hourly == 6, comment)
		let (pins, packet) = window.map { ($0.pins, $0.statementPacket(year: 2026)) } ?? (settings.pins(for: budget), settings.statementPackets(for: budget)[2026])
		#expect(pins == [.goal(id: "g")] && packet?.hasPreface == true, comment)
		#expect(window == nil || settings.packetsAndPins(for: budget).isEmpty, comment)
		#expect(settings.collapsedGroups(for: budget) == ["housing"], comment)
		#expect(settings.isSetupPending(for: budget), comment)
		#expect(settings.dismissedNotices(for: budget) == ["banner": "said"], comment)
		#expect(settings.registerColumnWidths(for: budget, register: "all").fixed == ["amount": 140], comment)
	}

	@Test func aRenamedBudgetKeepsItsSettings() async throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		let model = try await openWindow(on: "Household", recents: RecentBudgets(defaults: defaults), settings: settings)
		try customize(settings, for: try #require(model.overview?.document), folder: scratch)

		#expect(await model.renameBudget(to: "Our money"))

		expectCustomized(settings, for: try #require(model.overview?.document), folder: scratch, "after the rename")
		await model.closeBudget()
	}

	private func window(on name: String, settings: InMemoryBudgetSettings) async throws -> WorkspaceModel {
		let model = WorkspaceModel(library: library, localSettings: settings, recents: RecentBudgets(defaults: defaults), format: MoneyFormat(), panels: ScratchPanels(folder: documents, toOpen: document(name)), bridgeRoot: nil)
		await model.openOther()
		return model
	}

	private func path(of model: WorkspaceModel) throws -> URL {
		try #require(model.overview?.document)
	}

	@Test func whateverABudgetThatUsedToBeThereLeftIsReplaced() async throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		let model = try await openWindow(on: "Household", recents: RecentBudgets(defaults: defaults), settings: settings)
		settings.setPins([.goal(id: "mine")], for: try path(of: model))
		let taken = try path(of: model).deletingLastPathComponent().appending(path: "Our money.veritas")
		try customize(settings, for: taken, folder: scratch)

		#expect(await model.renameBudget(to: "Our money"))

		#expect(settings.pins(for: taken) == [.goal(id: "mine")])
		#expect(settings.backupSchedule(for: taken) == .daily, "backups another budget turned down don't stay turned down for this one")
		#expect(settings.statementPackets(for: taken)[2026] == nil)
		await model.closeBudget()
	}

	@Test func whatsChangedAfterTheRenameIsKeptUnderTheNewNameToo() async throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		let model = try await openWindow(on: "Household", recents: RecentBudgets(defaults: defaults), settings: settings)
		let old = try path(of: model)
		#expect(await model.renameBudget(to: "Our money"))

		model.settings?.setSchedule(.off)
		model.setCollapsedGroups(["fun"])

		let new = try path(of: model)
		#expect(settings.backupSchedule(for: new) == .off && settings.backupSchedule(for: old) == .daily)
		#expect(settings.collapsedGroups(for: new) == ["fun"] && settings.collapsedGroups(for: old).isEmpty)
		await model.closeBudget()
	}

	@Test func aFileMovedInFinderWhileItsOpenKeepsItsSettings() async throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		let recents = RecentBudgets(defaults: defaults)
		let model = try await openWindow(on: "Household", recents: recents, settings: settings)
		try customize(settings, for: try path(of: model), folder: scratch)
		let folder = documents.appending(path: "Money", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		let moved = folder.appending(path: "Our money.veritas")
		try FileManager.default.moveItem(at: document("Household"), to: moved)

		_ = try await model.session?.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 5_000), loan: nil)
		_ = await (model.session as? CoreBudgetSession)?.saveDocument()
		await model.refresh()

		#expect(try path(of: model).lastPathComponent == "Our money.veritas")
		expectCustomized(settings, for: try path(of: model), folder: scratch, "after the move")
		#expect(recents.entries.map(\.document.lastPathComponent) == ["Our money.veritas", "Cabin.veritas"])
		await model.closeBudget()
		#expect(!recents.isHeld(moved), "closing the window lets the file go")
	}

	@Test func aFileMovedAndClosedBeforeTheWindowNoticedKeepsItsSettings() async throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		let model = try await openWindow(on: "Household", recents: RecentBudgets(defaults: defaults), settings: settings)
		try customize(settings, for: try path(of: model), folder: scratch)
		_ = try await model.session?.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 5_000), loan: nil)
		try FileManager.default.moveItem(at: document("Household"), to: document("Our money"))
		await model.closeBudget()

		let again = try await window(on: "Our money", settings: settings)
		#expect(again.phase == .open)
		expectCustomized(settings, for: try path(of: again), folder: scratch, in: again, "in the next window")
		#expect(again.pins == [.goal(id: "g")] && again.isSetupPending)
		await again.closeBudget()
	}

	@Test func aFileRenamedInFinderWhileItsClosedKeepsItsSettingsAndOnlyMovesThemOnce() async throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		let model = try await openWindow(on: "Household", recents: RecentBudgets(defaults: defaults), settings: settings)
		try customize(settings, for: try path(of: model), folder: scratch)
		await model.closeBudget()
		try FileManager.default.moveItem(at: document("Household"), to: document("Our money"))

		for time in ["first", "second"] {
			let again = try await window(on: "Our money", settings: settings)
			#expect(again.phase == .open)
			expectCustomized(settings, for: try path(of: again), folder: scratch, in: again, "the \(time) time it's opened")
			await again.closeBudget()
		}
	}

	@Test func twoBudgetsThatTradeNamesInFinderEachKeepTheirOwnSettings() async throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		for (name, pin) in [("Household", "h"), ("Cabin", "c")] {
			await (try await library.createBudget(Self.household, saveAs: document(name))).close()
			let model = try await window(on: name, settings: settings)
			settings.mark(pin, for: try path(of: model))
			await model.closeBudget()
		}
		// Year's end: Household becomes last year's file, and Cabin takes its name.
		try FileManager.default.moveItem(at: document("Household"), to: document("Household 2026"))
		try FileManager.default.moveItem(at: document("Cabin"), to: document("Household"))

		let cabin = try await window(on: "Household", settings: settings)
		#expect(cabin.phase == .open && cabin.pins == [.goal(id: "c")], "\(String(describing: cabin.alert)) \(String(describing: cabin.pendingCopy))")
		await cabin.closeBudget()
		let household = try await window(on: "Household 2026", settings: settings)
		#expect(household.conflict == nil, "the other budget under its old name isn't another version of it")
		#expect(try path(of: household).lastPathComponent == "Household 2026.veritas")
		#expect(household.phase == .open && household.pins == [.goal(id: "h")], "\(String(describing: household.alert)) \(String(describing: household.pendingCopy))")
		await household.closeBudget()
	}

	@Test func takingANameAnotherBudgetHadInFinderLeavesThatBudgetsSettingsAlone() async throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		for (name, pin) in [("Household", "h"), ("Cabin", "c")] {
			await (try await library.createBudget(Self.household, saveAs: document(name))).close()
			let model = try await window(on: name, settings: settings)
			settings.mark(pin, for: try path(of: model))
			await model.closeBudget()
		}
		try FileManager.default.moveItem(at: document("Household"), to: document("Household 2026"))

		let cabin = try await window(on: "Cabin", settings: settings)
		#expect(await cabin.renameBudget(to: "Household"))
		#expect(settings.mark(for: try path(of: cabin)) == "c")
		await cabin.closeBudget()

		let household = try await window(on: "Household 2026", settings: settings)
		#expect(household.pins == [.goal(id: "h")])
		await household.closeBudget()
	}

	/// Two closed budgets, Household and Cabin, each with a pin of its own.
	private func twoBudgets(_ settings: InMemoryBudgetSettings) async throws {
		for (name, pin) in [("Household", "h"), ("Cabin", "c")] {
			await (try await library.createBudget(Self.household, saveAs: document(name))).close()
			let model = try await window(on: name, settings: settings)
			settings.mark(pin, for: try path(of: model))
			await model.closeBudget()
		}
	}

	@Test func whenASettingsMoveCantBeRecordedTryingAgainNeverMixesTwoBudgets() async throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		try await twoBudgets(settings)
		let household = try #require(library.workingCopies.all().first { $0.name == "Household" })
		let folder = library.workingCopies.folder(for: household.id)
		let cabin = try await window(on: "Cabin", settings: settings)
		try move("Household", to: "Household 2026")
		let isolated = CoreBudgetLibrary(workingCopies: library.workingCopies.root, device: "Test Mac")
		let session = try #require(cabin.session)
		let renamed = try await isolated.renameBudget(session, to: "Household")

		try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path(percentEncoded: false))
		for _ in 1...2 { await cabin.refresh() }
		cabin.setCollapsedGroups(["fun"])
		try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path(percentEncoded: false))
		await cabin.refresh()

		#expect(settings.mark(for: renamed) == "c" && settings.collapsedGroups(for: renamed) == ["fun"])
		await cabin.closeBudget()
		let old = try await window(on: "Household 2026", settings: settings)
		#expect(old.pins == [.goal(id: "h")] && old.collapsedGroups.isEmpty)
		await old.closeBudget()
	}

	@Test func twoWindowsThatDisagreeAboutTheFileLeaveItsSettingsWhereItIs() async throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		try await twoBudgets(settings)
		let cabin = try #require(library.workingCopies.all().first { $0.name == "Cabin" })
		try await library.removeFromThisMac(id: cabin.id)
		let first = try await window(on: "Household", settings: settings)
		try move("Household", to: "Household 2026")
		try move("Cabin", to: "Household")
		_ = try await first.session?.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 5_000), loan: nil)
		_ = await (first.session as? CoreBudgetSession)?.saveDocument()
		let second = try await window(on: "Household 2026", settings: settings)
		try #require(second.phase == .open && second.readOnly != nil)
		try FileManager.default.removeItem(at: document("Household"))

		for _ in 1...3 {
			await first.refresh()
			await second.refresh()
			#expect(settings.mark(for: try path(of: second)) == "h")
			#expect(settings.mark(for: document("Household")) == nil)
		}
		await second.closeBudget()
		await first.closeBudget()
	}

	@Test func aBudgetInTheTrashKeepsItsSettingsAndItsPlaceForWhenItsPutBack() async throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		let recents = RecentBudgets(defaults: defaults)
		let files = FaultyFiles()
		let library = CoreBudgetLibrary(workingCopies: scratch.appending(path: "WorkingCopies", directoryHint: .isDirectory), files: files, device: "Test Mac")
		await (try await library.createBudget(Self.household, saveAs: document("Household"))).close()
		let model = WorkspaceModel(library: library, localSettings: settings, recents: recents, format: MoneyFormat(), panels: ScratchPanels(folder: documents, toOpen: document("Household")), bridgeRoot: nil)
		await model.openOther()
		let place = try path(of: model)
		settings.mark("h", for: place)
		let trash = scratch.appending(path: "Trash", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
		try FileManager.default.moveItem(at: document("Household"), to: trash.appending(path: "Household.veritas"))
		files.inTrash = true
		_ = try await model.session?.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 5_000), loan: nil)
		_ = await (model.session as? CoreBudgetSession)?.saveDocument()

		await model.refresh()

		guard case .inTrash? = model.overview?.documentNotice else {
			Issue.record("the window says it's in the Trash: \(String(describing: model.overview?.documentNotice))")
			return
		}
		#expect(settings.mark(for: place) == "h")
		#expect(recents.isHeld(place) && recents.entries.map(\.id) == [RecentBudgets.key(place)])
		await model.closeBudget()
	}

	@Test func aBudgetRemovedFromThisMacFindsItsSettingsWhenItsOpenedAgain() async throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		try await twoBudgets(settings)
		try customize(settings, for: document("Household"), folder: scratch)
		try await removeFromThisMac("Household", settings: settings)
		expectCustomized(settings, for: library.workingCopies.settingsAfterRemoval(of: try budgetID("Household")), folder: scratch, "waiting for it")

		let again = try await window(on: "Household", settings: settings)
		expectCustomized(settings, for: try path(of: again), folder: scratch, in: again, "opened again")
		await again.closeBudget()
	}

	@Test func aRemovalThatCantDeleteTheWorkingCopyLeavesItsSettings() async throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		try await twoBudgets(settings)
		try customize(settings, for: document("Household"), folder: scratch)
		let household = try #require(library.workingCopies.all().first { $0.name == "Household" })
		let folder = library.workingCopies.folder(for: household.id).path(percentEncoded: false)

		try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
		try await removeFromThisMac("Household", settings: settings)
		try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)

		let kept = try #require(library.workingCopies.binding(id: household.id))
		expectCustomized(settings, for: kept.settingsURL, folder: scratch, "still where the budget looks")
	}

	@Test func aBudgetOpenedWhileItsBeingRemovedIsKept() async throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		try await twoBudgets(settings)
		try customize(settings, for: document("Household"), folder: scratch)
		let copies = library.workingCopies
		let id = try #require(copies.all().first { $0.name == "Household" }).id
		let window = NSObject()
		let files = FaultyFiles()
		files.beforeTrashCheck = { copies.enter(id: id, window: ObjectIdentifier(window)) {} }
		defer { copies.leave(id: id, window: ObjectIdentifier(window)) }

		await #expect(throws: DocumentError.io(DocumentWords.stillOpen)) {
			try await CoreBudgetLibrary(workingCopies: copies.root, files: files, device: "Test Mac").removeFromThisMac(id: id, settings: settings)
		}

		#expect(copies.binding(id: id) != nil)
		expectCustomized(settings, for: document("Household"), folder: scratch, "and so are its settings")
	}

	private func budgetID(_ name: String) throws -> String {
		guard case .valid(let header) = try SystemDocumentFiles().readHeader(at: document(name)) else { throw DocumentError.io(name) }
		return header.budgetId
	}

	private func removeFromThisMac(_ name: String, library: CoreBudgetLibrary? = nil, settings: InMemoryBudgetSettings) async throws {
		let storage = StorageModel(library: library ?? self.library, localSettings: settings)
		await storage.load()
		await storage.remove(try #require(storage.budgets.first { $0.name == name }))
		#expect(storage.problem == nil)
	}

	@Test func aNewBudgetNeverStartsWithTheSettingsOfOneThatsGone() async throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		try await twoBudgets(settings)
		try customize(settings, for: document("Household"), folder: scratch)
		try FileManager.default.removeItem(at: document("Household"))
		try await removeFromThisMac("Household", settings: settings)

		let fresh = WorkspaceModel(library: library, localSettings: settings, recents: RecentBudgets(defaults: defaults), format: MoneyFormat(), panels: ScratchPanels(folder: documents), bridgeRoot: nil)
		await fresh.createBudget(Self.household)
		try #require(try fresh.phase == .open && path(of: fresh).lastPathComponent == "Household.veritas")
		#expect(try fresh.pins.isEmpty && settings.ownBackupFolder(for: path(of: fresh)) == nil)
		#expect(settings.backupSchedule(for: try path(of: fresh)) == .daily)
		await fresh.closeBudget()
	}

	@Test func aNewBudgetWhereARemovedOnesFileWasLaterDeletedStartsWithNoneOfItsSettings() async throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		try await twoBudgets(settings)
		try customize(settings, for: document("Household"), folder: scratch)
		try await removeFromThisMac("Household", settings: settings)
		try FileManager.default.removeItem(at: document("Household"))

		let fresh = WorkspaceModel(library: library, localSettings: settings, recents: RecentBudgets(defaults: defaults), format: MoneyFormat(), panels: ScratchPanels(folder: documents), bridgeRoot: nil)
		await fresh.createBudget(Self.household)
		try #require(try fresh.phase == .open && path(of: fresh).lastPathComponent == "Household.veritas")
		#expect(try fresh.pins.isEmpty && settings.ownBackupFolder(for: path(of: fresh)) == nil)
		await fresh.closeBudget()
	}

	@Test func anotherBudgetsFileWhereARemovedOneWasGetsNoneOfItsSettings() async throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		try await twoBudgets(settings)
		try customize(settings, for: document("Household"), folder: scratch)
		for name in ["Household", "Cabin"] { try await removeFromThisMac(name, settings: settings) }
		try move("Household", to: "Household 2026")
		try move("Cabin", to: "Household")

		let cabin = try await window(on: "Household", settings: settings)
		#expect(try cabin.pins == [.goal(id: "c")] && settings.ownBackupFolder(for: path(of: cabin)) == nil)
		await cabin.closeBudget()
		let household = try await window(on: "Household 2026", settings: settings)
		expectCustomized(settings, for: try path(of: household), folder: scratch, in: household, "wherever its file went")
		await household.closeBudget()
	}

	@Test(arguments: [true, false])
	func aBudgetWithNoSettingsRenamedToARemovedOnesNameGetsNone(isDeletedFirst: Bool) async throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		try await twoBudgets(settings)
		settings.forget(document("Cabin"))
		try customize(settings, for: document("Household"), folder: scratch)
		if isDeletedFirst { try FileManager.default.removeItem(at: document("Household")) }
		try await removeFromThisMac("Household", settings: settings)
		if !isDeletedFirst { try FileManager.default.removeItem(at: document("Household")) }

		let cabin = try await window(on: "Cabin", settings: settings)
		#expect(await cabin.renameBudget(to: "Household"))
		#expect(try cabin.pins.isEmpty && settings.ownBackupFolder(for: path(of: cabin)) == nil)
		#expect(settings.backupSchedule(for: try path(of: cabin)) == .daily)
		await cabin.closeBudget()
	}

	@Test func aRemovedBudgetWhoseNameAnotherTookKeepsItsSettingsAndTheOthers() async throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		try await twoBudgets(settings)
		try move("Household", to: "Household 2026")
		// Still syncing, so Household's settings are set aside when Cabin takes its name.
		let files = FaultyFiles()
		files.downloading = true
		let syncing = CoreBudgetLibrary(workingCopies: library.workingCopies.root, files: files, device: "Test Mac")
		let cabin = WorkspaceModel(library: syncing, localSettings: settings, recents: RecentBudgets(defaults: defaults), format: MoneyFormat(), panels: ScratchPanels(folder: documents, toOpen: document("Cabin")), bridgeRoot: nil)
		await cabin.openOther()
		#expect(await cabin.renameBudget(to: "Household"))
		await cabin.closeBudget()
		let household = try #require(library.workingCopies.all().first { settings.mark(for: $0.settingsURL) == "h" })
		try #require(household.settingsURL != document("Household 2026"))

		try await library.removeFromThisMac(id: household.id, settings: settings)

		#expect(settings.mark(for: household.settingsURL) == nil)
		#expect(settings.mark(for: document("Household")) == "c")
		let again = try await window(on: "Household 2026", settings: settings)
		#expect(again.pins == [.goal(id: "h")])
		await again.closeBudget()
	}

	@Test func openingABudgetNeverWaitsForAnothersDownload() async throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		try await twoBudgets(settings)
		try move("Household", to: "Household 2026")
		let files = FaultyFiles()
		files.downloading = true
		let read = Locked<[String]>([])
		files.beforeHeader = { url in read.update { $0.append(url.lastPathComponent) } }
		let library = CoreBudgetLibrary(workingCopies: library.workingCopies.root, files: files, device: "Test Mac")
		await library.followMoves { settings.moved($0) }
		#expect(read.value.isEmpty, "\(read.value)")

		files.downloading = false
		await library.followMoves { settings.moved($0) }
		#expect(settings.mark(for: document("Household 2026")) == "h")
	}

	@Test func theSameMoveTwiceLosesNothing() throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		try customize(settings, for: document("Household"), folder: scratch)
		for _ in 1...2 { settings.moved(from: document("Household"), to: document("Our money")) }
		expectCustomized(settings, for: document("Our money"), folder: scratch, "after a move a crash made run again")
	}

	private func move(_ name: String, to other: String) throws {
		try FileManager.default.moveItem(at: document(name), to: document(other))
	}

	@Test func anOpenBudgetWhoseNameAnotherTakesKeepsItsOwnSettings() async throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		try await twoBudgets(settings)
		let cabin = try await window(on: "Cabin", settings: settings)
		try move("Cabin", to: "Old cabin")
		try move("Household", to: "Cabin")

		let household = try await window(on: "Cabin", settings: settings)
		#expect(household.pins == [.goal(id: "h")], "\(String(describing: household.alert)) \(String(describing: household.conflict))")

		await cabin.refresh()
		cabin.setCollapsedGroups(["fun"])
		_ = try await cabin.session?.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 5_000), loan: nil)
		_ = await (cabin.session as? CoreBudgetSession)?.saveDocument()
		await cabin.refresh()
		#expect(cabin.pins == [.goal(id: "c")])
		await household.refresh()
		#expect(try settings.mark(for: try path(of: household)) == "h" && settings.collapsedGroups(for: try path(of: household)).isEmpty)
		await cabin.closeBudget()
		await household.closeBudget()

		for (name, pin) in [("Old cabin", "c"), ("Cabin", "h")] {
			let again = try await window(on: name, settings: settings)
			#expect(again.phase == .open && again.conflict == nil, "\(name): \(String(describing: again.alert))")
			#expect(again.pins == [.goal(id: pin)] && again.collapsedGroups == (pin == "c" ? ["fun"] : []), "\(name), the next time it's opened")
			#expect((again.overview?.accounts.map(\.name).contains("Rainy day")) == (pin == "c"), "\(name) has its own accounts")
			await again.closeBudget()
		}
	}

	@Test func renamingToANameAnOpenBudgetJustLeftKeepsBothBudgetsSettings() async throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		try await twoBudgets(settings)
		let household = try await window(on: "Household", settings: settings)
		let cabin = try await window(on: "Cabin", settings: settings)
		try move("Household", to: "Household 2026")
		// Its file is found again before the window has looked.
		_ = await (household.session as? CoreBudgetSession)?.document?.saver.locate()

		#expect(await cabin.renameBudget(to: "Household"))
		#expect(settings.mark(for: try path(of: cabin)) == "c")

		await household.refresh()
		#expect(try path(of: household).lastPathComponent == "Household 2026.veritas")
		#expect(settings.mark(for: try path(of: household)) == "h")
		#expect(settings.mark(for: try path(of: cabin)) == "c")
		await cabin.closeBudget()
		await household.closeBudget()
	}

	@Test func aNewBudgetAtATrashedBudgetsNameStartsCleanAndTheOldOneKeepsItsOwn() async throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		try await twoBudgets(settings)
		let trash = scratch.appending(path: "Elsewhere", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
		let away = trash.appending(path: "Household.veritas")
		try FileManager.default.moveItem(at: document("Household"), to: away)
		// The bookmark finds nothing while the drive the file went to is away.
		let hidden = scratch.appending(path: "Unplugged", directoryHint: .isDirectory)
		try FileManager.default.moveItem(at: trash, to: hidden)
		try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: hidden.path(percentEncoded: false))
		await (try await library.createBudget(Self.household, saveAs: document("Household"))).close()
		let fresh = try await window(on: "Household", settings: settings)
		#expect(fresh.pins.isEmpty, "a new budget doesn't start with another's settings")
		settings.mark("new", for: try path(of: fresh))
		await fresh.closeBudget()
		try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hidden.path(percentEncoded: false))

		try FileManager.default.moveItem(at: hidden.appending(path: "Household.veritas"), to: document("Household 2026"))
		let old = try await window(on: "Household 2026", settings: settings)
		#expect(old.phase == .open && old.pins == [.goal(id: "h")], "\(String(describing: old.alert)) \(String(describing: old.pendingCopy))")
		await old.closeBudget()
		let again = try await window(on: "Household", settings: settings)
		#expect(again.pins == [.goal(id: "new")])
		await again.closeBudget()
	}

	@Test(arguments: [["Household", "Cabin"], ["Cabin", "Household"]])
	func twoBudgetsThatSwapNamesOpenAsThemselvesWithTheirOwnSettings(order: [String]) async throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		try await twoBudgets(settings)
		try move("Household", to: "Aside")
		try move("Cabin", to: "Household")
		try move("Aside", to: "Cabin")

		for name in order + order {
			let model = try await window(on: name, settings: settings)
			#expect(model.phase == .open && model.conflict == nil && model.pendingCopy == nil, "\(name) isn't another version of the budget that had its name")
			#expect(model.pins == [.goal(id: name == "Cabin" ? "h" : "c")], "\(name)")
			await model.closeBudget()
		}
	}

	@Test func deletingABudgetMovedInFinderTakesItsSettingsAndNoOtherBudgets() async throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		try await twoBudgets(settings)
		await (try await library.createBudget(Self.household, saveAs: document("Boat"))).close()
		let model = try await window(on: "Boat", settings: settings)
		settings.mark("b", for: try path(of: model))
		let old = try path(of: model)
		await model.closeBudget()
		try move("Boat", to: "Old boat")

		let trashing = CoreBudgetLibrary(workingCopies: library.workingCopies.root, files: FaultyFiles(trash: scratch.appending(path: "Trash", directoryHint: .isDirectory)), device: "Test Mac")
		let window = WorkspaceModel(library: trashing, localSettings: settings, recents: RecentBudgets(defaults: defaults), format: MoneyFormat(), panels: ScratchPanels(folder: documents), bridgeRoot: nil)
		await window.confirmDeletion(BudgetDeletion(name: "Old boat", document: document("Old boat"), isOpen: false))

		#expect(!exists(document("Old boat")), "\(String(describing: window.alert))")
		#expect(settings.mark(for: old) == nil && settings.mark(for: document("Old boat")) == nil)
		#expect(settings.mark(for: document("Household")) == "h")
	}

	@Test func aCopyTakesTheStatementPagesAndLayoutButItsOwnBackups() async throws {
		defer { cleanUp() }
		let settings = InMemoryBudgetSettings()
		let model = try await openWindow(on: "Household", recents: RecentBudgets(defaults: defaults), settings: settings)
		let original = try path(of: model)
		try customize(settings, for: original, folder: scratch)
		await model.closeBudget()
		try FileManager.default.copyItem(at: document("Household"), to: document("Household copy"))

		let window = try await window(on: "Household copy", settings: settings)
		await window.openAsCopy(try #require(window.pendingCopy))

		let copy = try path(of: window)
		#expect(window.pins == [.goal(id: "g")] && window.collapsedGroups == ["housing"])
		#expect(window.statementPacket(year: 2026) == settings.statementPackets(for: original)[2026])
		#expect(settings.registerColumnWidths(for: copy, register: "all").fixed == ["amount": 140])
		#expect(settings.backupSchedule(for: copy) == .daily && settings.ownBackupFolder(for: copy) == nil)
		#expect(settings.snapshotRetention(for: copy) == nil && !settings.isSetupPending(for: copy))
		expectCustomized(settings, for: original, folder: scratch, "the original's are its own")
		await window.closeBudget()
	}
}

extension Error {
	func isCopy(of name: String) -> Bool {
		if case .copyOf(name, _)? = self as? DocumentError { true } else { false }
	}
}

extension InMemoryBudgetSettings {
	/// Tells one budget from another by its pin, which its file takes when it
	/// opens, and by a column width, which stays with this Mac.
	func mark(_ name: String, for budget: URL) {
		setPins([.goal(id: name)], for: budget)
		setRegisterColumnWidths(RegisterColumnWidths(fixed: [name: 100]), for: budget, register: "mark")
	}

	func mark(for budget: URL) -> String? {
		registerColumnWidths(for: budget, register: "mark").fixed.keys.first
	}
}
