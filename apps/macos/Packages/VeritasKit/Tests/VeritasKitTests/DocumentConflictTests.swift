import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// D85 Phase B part 2b: two Macs on one budget. The real core saves every
/// budget as a `.veritas` file in a scratch folder; "Other Mac" is a second
/// library with working copies of its own.
struct DocumentConflictTests {
	let scratch: URL
	let documents: URL
	let clock = ManualSaveClock()
	let leaseClock = ManualLeaseClock()
	let watching = ManualFolderWatching()
	let otherWatching = ManualFolderWatching()
	let files: FaultyFiles
	let otherFiles: FaultyFiles
	let library: CoreBudgetLibrary
	let otherMac: CoreBudgetLibrary

	init() throws {
		try self.init(folder: "Documents")
	}

	init(folder: String) throws {
		let made = URL.temporaryDirectory.appending(path: "veritas-conflict-\(UUID().uuidString)", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
		// The real path, as bookmarks resolve to it: /private/var, not /var.
		let real = try #require(realpath(made.path(percentEncoded: false), nil))
		defer { free(real) }
		scratch = URL(filePath: String(cString: real), directoryHint: .isDirectory)
		documents = scratch.appending(path: folder, directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
		files = FaultyFiles(trash: scratch.appending(path: "Trash", directoryHint: .isDirectory))
		otherFiles = FaultyFiles(trash: scratch.appending(path: "Other Trash", directoryHint: .isDirectory))
		library = Self.mac("Test Mac", in: scratch, files: files, watching: watching, clock: clock, leaseClock: leaseClock)
		otherMac = Self.mac("Other Mac", in: scratch, files: otherFiles, watching: otherWatching, clock: clock, leaseClock: leaseClock)
	}

	private static func mac(
		_ device: String, in scratch: URL, files: FaultyFiles, watching: ManualFolderWatching, clock: ManualSaveClock, leaseClock: ManualLeaseClock
	) -> CoreBudgetLibrary {
		let root = scratch.appending(path: device, directoryHint: .isDirectory)
		return CoreBudgetLibrary(
			workingCopies: root.appending(path: "WorkingCopies", directoryHint: .isDirectory),
			files: files,
			device: device,
			clock: clock.save,
			grants: FolderGrants(file: root.appending(path: "FolderGrants.json")),
			watching: watching,
			leaseClock: leaseClock.lease
		)
	}

	private static let household = NewBudget(
		name: "Household", currencyCode: "USD", numberStyle: .commaDot,
		accounts: [StartingAccount(name: "Checking", type: .checking, balance: 214_018)],
		hasRetirementPlan: false, hasHealthSavingsAccount: false
	)

	private static let setAside = "Household (not kept, Dec 14).veritas"

	private func document(_ name: String) -> URL {
		documents.appending(path: "\(name).veritas")
	}

	private var bindings: [DocumentBinding] {
		library.workingCopies.all()
	}

	private func header(of url: URL) throws -> DocumentHeader {
		guard case .valid(let header) = try readDocumentHeader(path: url.path(percentEncoded: false)) else {
			throw DocumentError.refused("\(url.lastPathComponent) isn't a Veritas document")
		}
		return header
	}

	private func accounts(_ session: any BudgetSession) async throws -> [String] {
		try await session.overview().accounts.map(\.name)
	}

	/// What a file holds, looked at read-only so no working copy is involved.
	private func accounts(in file: URL) async throws -> [String] {
		let looking = try await library.open(document: file, mode: .readOnly)
		let names = try await accounts(looking)
		await looking.close()
		return names
	}

	private func add(_ name: String, to session: any BudgetSession) async throws {
		_ = try await session.createAccount(NewAccount(name: name, kind: .checking, startingBalance: 0), loan: nil)
	}

	private func saved(_ session: any BudgetSession) async -> SaveOutcome? {
		await (session as? CoreBudgetSession)?.saveDocument()
	}

	private func lease(of document: URL) throws -> Lease {
		try Lease.decoder.decode(Lease.self, from: Data(contentsOf: Lease.url(for: document)))
	}

	private func watch(_ session: any BudgetSession) throws -> DocumentWatch {
		try #require((session as? CoreBudgetSession)?.document?.watch)
	}

	/// The budget as this Mac last saved it, closed, with the folder granted.
	private func householdInGrantedFolder() async throws -> URL {
		let file = document("Household")
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		try await library.grantFolder(documents, for: file)
		return file
	}

	/// What a sync service leaves when two Macs saved apart: a second file of
	/// the same budget holding a save from the other Mac.
	private func otherMacsCopy(of file: URL, named name: String) async throws -> URL {
		let copy = document(name)
		try FileManager.default.copyItem(at: file, to: copy)
		let other = try await otherMac.open(document: copy)
		try await add("From the other Mac", to: other)
		await other.close()
		return copy
	}

	/// The file's bytes as the other Mac saves them from `start`, without
	/// ever seeing what this Mac saved since.
	private func otherMacsSave(from start: Data) async throws -> Data {
		let elsewhere = scratch.appending(path: "Elsewhere", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
		let file = elsewhere.appending(path: "Household.veritas")
		try start.write(to: file)
		let other = try await otherMac.open(document: file)
		try await add("From the other Mac", to: other)
		await other.close()
		defer { try? FileManager.default.removeItem(at: elsewhere) }
		return try Data(contentsOf: file)
	}

	// MARK: The lease

	@Test func withTheGrantALeaseSitsBesideTheDocumentBeatsAndGoesOnClose() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let opened = leaseClock.now
		let session = try await library.open(document: file)
		let first = try lease(of: file)
		#expect(first.device == "Test Mac")
		#expect(first.budgetID == (try header(of: file)).budgetId)
		#expect(first.since == opened && first.heartbeat == opened)
		#expect(Lease.url(for: file).lastPathComponent == ".Household.veritas.lease")

		await leaseClock.waitForSleeps(1)
		leaseClock.advance(by: 60)
		await leaseClock.waitForSleeps(2)
		let beat = try lease(of: file)
		#expect(beat.heartbeat == opened.addingTimeInterval(60))
		#expect(beat.since == opened)

		await session.close()
		#expect(!FileManager.default.fileExists(atPath: Lease.url(for: file).path(percentEncoded: false)))
	}

	@Test func withoutTheGrantThereIsNoLeaseAndNoWatch() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let session = try await library.createBudget(Self.household, saveAs: file)
		#expect(library.folderWatchState(for: file) == .unasked)
		#expect(!FileManager.default.fileExists(atPath: Lease.url(for: file).path(percentEncoded: false)))
		#expect(watching.folders.isEmpty)
		await session.close()
	}

	@Test func anotherMacsFreshLeaseAsksBeforeOpeningAndEachAnswerDoesWhatItSays() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let since = leaseClock.now.addingTimeInterval(-3_600)
		let theirs = Lease(device: "Other Mac", budgetID: try header(of: file).budgetId, since: since, heartbeat: leaseClock.now.addingTimeInterval(-30))
		try Lease.encoder.encode(theirs).write(to: Lease.url(for: file))

		await #expect(throws: DocumentError.leasedElsewhere(device: "Other Mac", since: since)) {
			_ = try await library.open(document: file)
		}
		#expect(bindings.map(\.closedCleanly) == [true], "asking first leaves the working copy alone")

		let before = try Data(contentsOf: file)
		let looking = try await library.open(document: file, mode: .readOnly)
		#expect(try await looking.overview().readOnly == .openOnAnotherMac)
		await #expect(throws: (any Error).self) { try await add("Not allowed", to: looking) }
		await looking.close()
		#expect(try Data(contentsOf: file) == before)
		#expect(bindings.count == 1, "looking makes no working copy of its own")
		#expect(try lease(of: file) == theirs, "the other Mac's lease is theirs to remove")

		let anyway = try await library.open(document: file, mode: .anyway)
		#expect(try await anyway.overview().readOnly == nil)
		try await add("Rainy day", to: anyway)
		guard case .saved = await saved(anyway) else {
			Issue.record("Open Anyway saves")
			return
		}
		await anyway.close()
	}

	@Test func aStaleLeaseIsRemovedByTheNextOpen() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let gone = leaseClock.now.addingTimeInterval(-Lease.staleAfter)
		let stale = Lease(device: "Other Mac", budgetID: try header(of: file).budgetId, since: gone, heartbeat: gone)
		try Lease.encoder.encode(stale).write(to: Lease.url(for: file))

		let session = try await library.open(document: file)
		#expect(try await session.overview().readOnly == nil)
		#expect(try lease(of: file).device == "Test Mac")
		await session.close()
	}

	@Test func aLeaseIsStaleTenMinutesAfterItsLastHeartbeat() {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let beat = Date(timeIntervalSince1970: 1_797_249_600)
		let lease = Lease(device: "Other Mac", budgetID: "b", since: beat, heartbeat: beat)
		#expect(!lease.isStale(at: beat.addingTimeInterval(599)))
		#expect(lease.isStale(at: beat.addingTimeInterval(600)))
	}

	@Test func onlyAnotherMacsLeaseOnTheSameBudgetBlocks() throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let now = leaseClock.now
		let mine = Lease(device: "Test Mac", budgetID: "b", since: now, heartbeat: now)
		try Lease.encoder.encode(mine).write(to: Lease.url(for: file))
		#expect(Lease.blocking(at: file, budgetID: "b", device: "Test Mac", now: now, files: files) == nil, "a lease this Mac left behind")
		#expect(Lease.blocking(at: file, budgetID: "b", device: "Other Mac", now: now, files: files) == mine)
		#expect(Lease.blocking(at: file, budgetID: "another budget", device: "Other Mac", now: now, files: files) == nil)
		#expect(FileManager.default.fileExists(atPath: Lease.url(for: file).path(percentEncoded: false)), "only a stale lease is removed")
	}

	// MARK: The scan

	@Test func withTheGrantACopyEditedOnAnotherMacIsAConflictOnOpen() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let copy = try await otherMacsCopy(of: file, named: "Household (Other Mac's conflicted copy)")

		let session = try await library.open(document: file)
		let overview = try await session.overview()
		#expect(overview.documentNotice == .diverged(copy: "Household (Other Mac's conflicted copy)", name: "Household"))
		#expect(bindings.map(\.stopped?.copyPath) == [copy.path(percentEncoded: false)])
		let conflict = try #require(overview.conflict)
		#expect(conflict.name == "Household")
		#expect(conflict.thisMac.device == "Test Mac")
		#expect(conflict.other.device == "Other Mac")
		#expect(conflict.other.fileName == copy.lastPathComponent)
		#expect(conflict.thisMac.transactions == 1 && conflict.other.transactions == 1, "the starting balance in each")
		#expect(conflict.setAsideName == Self.setAside)
		#expect(conflict.watchesFolder)
		await session.close()
	}

	@Test func aCopyHoldingNothingThisMacHasntSeenIsNoConflict() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		try FileManager.default.copyItem(at: file, to: document("Household copy"))
		await (try await library.createBudget(Self.household, saveAs: document("Another budget"))).close()

		let session = try await library.open(document: file)
		try await add("Rainy day", to: session)
		guard case .saved = await saved(session) else {
			Issue.record("an older copy never stops saving")
			return
		}
		watching.send(.changed(document("Household copy")))
		try await watch(session).idle()
		let overview = try await session.overview()
		#expect(overview.conflict == nil)
		#expect(overview.documentNotice == nil)
		await session.close()
	}

	@Test func aCopyArrivingWhileTheBudgetIsOpenStopsTheNextSave() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let session = try await library.open(document: file)
		let other = otherMac
		let copy = document("Household (Other Mac's conflicted copy)")
		try FileManager.default.copyItem(at: file, to: copy)
		let theirs = try await other.open(document: copy)
		try await add("From the other Mac", to: theirs)
		await theirs.close()

		watching.send(.changed(copy))
		try await watch(session).idle()
		try await add("From this Mac", to: session)
		#expect(await saved(session) == .stopped(.diverged(copy: "Household (Other Mac's conflicted copy)", name: "Household")))
		#expect(try await session.overview().conflict != nil)
		await session.close()
	}

	// MARK: Reload on external change

	@MainActor
	@Test func aFileThatMovedOnReloadsWhenNothingIsUnsaved() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: ScratchPanels(folder: documents))
		await model.openDocument(file)
		let session = try #require(model.session)
		let elsewhere = otherMac
		let other = try await elsewhere.open(document: file)
		try await add("From the other Mac", to: other)
		await other.close()

		watching.send(.changed(file))
		try await watch(session).idle()
		await model.refresh()
		await model.reloadSettled()
		#expect(model.phase == .open)
		#expect(model.session !== session, "loaded again")
		#expect(model.overview?.accounts.map(\.name).contains("From the other Mac") == true)
		#expect(model.conflict == nil)
		#expect(bindings.map(\.lastGeneration) == [try header(of: file).generation])
		await model.closeBudget()
	}

	@Test func aFileThatMovedOnWhileWorkIsUnsavedIsAConflict() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let session = try await library.open(document: file)
		try await add("From this Mac", to: session)
		let other = try await otherMac.open(document: file)
		try await add("From the other Mac", to: other)
		await other.close()
		let theirs = try Data(contentsOf: file)

		watching.send(.changed(file))
		try await watch(session).idle()
		let overview = try await session.overview()
		#expect(!overview.reloadNeeded)
		#expect(overview.documentNotice == .changedOnDisk(name: "Household"))
		#expect(bindings.map(\.stopped) == [.changedOnDisk])
		#expect(overview.conflict?.other.device == "Other Mac")
		#expect(await saved(session) == .stopped(.changedOnDisk(name: "Household")))
		await session.close()
		#expect(try Data(contentsOf: file) == theirs)
	}

	@Test func aFileThatDoesntDescendIsAConflictWithNothingUnsaved() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let theirs = try await otherMacsSave(from: try Data(contentsOf: file))
		let session = try await library.open(document: file)
		try await add("From this Mac", to: session)
		guard case .saved = await saved(session) else {
			Issue.record("nothing has moved on yet")
			return
		}
		try theirs.write(to: file)

		watching.send(.changed(file))
		try await watch(session).idle()
		let overview = try await session.overview()
		#expect(!overview.reloadNeeded)
		#expect(bindings.map(\.stopped) == [.changedOnDisk])
		#expect(overview.conflict != nil)
		await session.close()
	}

	// MARK: The rename notice

	@Test func aRenameBySyncShowsTheNoticeAndEditingGoesOnInTheRenamedFile() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let dropbox = try DocumentConflictTests(folder: "Dropbox/Budgets")
		defer { try? FileManager.default.removeItem(at: dropbox.scratch) }
		let file = try await dropbox.householdInGrantedFolder()
		let session = try await dropbox.library.open(document: file)
		let renamed = dropbox.document("Household (Test Mac's conflicted copy)")
		try FileManager.default.moveItem(at: file, to: renamed)

		dropbox.watching.send(.moved(from: file, to: renamed))
		try await dropbox.watch(session).idle()
		let overview = try await session.overview()
		let notice = DocumentNotice.renamed(old: "Household.veritas", new: "Household (Test Mac's conflicted copy).veritas", service: "Dropbox")
		#expect(overview.documentNotice == notice)
		#expect(notice.message == "Household.veritas was renamed to Household (Test Mac's conflicted copy).veritas by Dropbox, probably because of a conflict.")
		#expect(overview.conflict == nil, "the scan found nothing else of this budget")
		#expect(overview.document == renamed)

		try await dropbox.add("Rainy day", to: session)
		guard case .saved(let generation) = await saved(session) else {
			Issue.record("editing goes on in the renamed file")
			return
		}
		#expect(try dropbox.header(of: renamed).generation == generation)
		await session.close()
	}

	@Test func withoutTheGrantTheNextSaveNoticesTheRename() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let dropbox = try DocumentConflictTests(folder: "Dropbox/Budgets")
		defer { try? FileManager.default.removeItem(at: dropbox.scratch) }
		let file = dropbox.document("Household")
		let session = try await dropbox.library.createBudget(Self.household, saveAs: file)
		let renamed = dropbox.document("Household (Test Mac's conflicted copy)")
		try FileManager.default.moveItem(at: file, to: renamed)
		try await dropbox.add("Rainy day", to: session)
		guard case .saved = await saved(session) else {
			Issue.record("a rename isn't a reason to stop")
			return
		}
		#expect(try await session.overview().documentNotice == .renamed(old: "Household.veritas", new: "Household (Test Mac's conflicted copy).veritas", service: "Dropbox"))
		await session.close()
	}

	@Test func theSyncServiceIsToldFromWhereTheFileIs() {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let home = "/Users/someone"
		#expect(SyncService.name(of: URL(filePath: "\(home)/Library/Mobile Documents/com~apple~CloudDocs/Household.veritas"), ubiquitous: true) == "iCloud Drive")
		#expect(SyncService.name(of: URL(filePath: "\(home)/Library/CloudStorage/GoogleDrive-someone@example.com/My Drive/Household.veritas"), ubiquitous: false) == "Google Drive")
		#expect(SyncService.name(of: URL(filePath: "\(home)/Library/CloudStorage/OneDrive-Personal/Household.veritas"), ubiquitous: false) == "OneDrive")
		#expect(SyncService.name(of: URL(filePath: "\(home)/Dropbox/Household.veritas"), ubiquitous: false) == "Dropbox")
		#expect(SyncService.name(of: URL(filePath: "\(home)/Documents/Household.veritas"), ubiquitous: false) == nil)
	}

	// MARK: The folder grant

	@MainActor
	@Test func allowingWithAnotherFolderSaysSoAndAsksAgain() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		let wrong = scratch.appending(path: "Elsewhere", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: wrong, withIntermediateDirectories: true)
		let panels = ScratchPanels(folder: documents)
		panels.foldersToWatch = [wrong]
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: panels)
		await model.openDocument(file)
		let asked = try #require(model.folderQuestion)
		#expect(asked.document == file && !asked.mismatch)
		#expect(asked.title == "Let Veritas watch this folder for copies made on your other Macs?")

		await model.allowFolder(asked)
		let again = try #require(model.folderQuestion)
		#expect(again.mismatch)
		#expect(again.message == "That folder doesn't contain Household.veritas.")
		#expect(library.folderWatchState(for: file) == .unasked)
		#expect(watching.folders.isEmpty)

		await model.allowFolder(again)
		#expect(model.folderQuestion == nil)
		#expect(library.folderWatchState(for: file) == .watching)
		#expect(watching.folders.count == 1)
		#expect(try lease(of: file).device == "Test Mac")
		await model.closeBudget()
	}

	@MainActor
	@Test func dontAllowIsRememberedForTheFolderAndTheMenuItemAsksAgain() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: ScratchPanels(folder: documents))
		await model.openDocument(file)
		model.declineFolder(try #require(model.folderQuestion))
		#expect(library.folderWatchState(for: file) == .declined)
		await model.closeBudget()

		await model.openDocument(file)
		#expect(model.folderQuestion == nil, "not asked again")
		#expect(model.canWatchFolder)
		model.askToWatchFolder()
		await model.allowFolder(try #require(model.folderQuestion))
		#expect(library.folderWatchState(for: file) == .watching)
		#expect(!model.canWatchFolder)
		await model.closeBudget()
	}

	// MARK: The conflict choice

	@Test func keepingThisMacsVersionSetsTheOtherAsideAndSavingResumes() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let copy = try await otherMacsCopy(of: file, named: "Household (Other Mac's conflicted copy)")
		let ids = Set([try header(of: file).budgetId, try header(of: copy).budgetId])
		let session = try await library.open(document: file)
		try await add("From this Mac", to: session)

		let resolution = try await library.resolveConflict(in: session, keeping: .thisMac, setAsideAt: nil)
		#expect(resolution.session === session, "editing goes on in the same window")
		#expect(resolution.warning == nil)
		let overview = try await session.overview()
		#expect(overview.conflict == nil && overview.documentNotice == nil)
		#expect(bindings.map(\.stopped) == [nil])
		#expect(files.trashed == [copy], "the other file, now that its version is set aside")

		let setAside = document("Household (not kept, Dec 14)")
		let aside = try header(of: setAside)
		#expect(!ids.contains(aside.budgetId), "a separate budget")
		#expect(ids.count == 1)
		let mine = try header(of: file)
		#expect(mine.lineage.first == mine.generation && bindings.map(\.lastGeneration) == [mine.generation], "saved over the file at once")
		try await add("Holiday", to: session)
		guard case .saved = await saved(session) else {
			Issue.record("saving resumes on the kept file")
			return
		}
		await session.close()

		let kept = try await accounts(in: file)
		#expect(Set(kept).isSuperset(of: ["From this Mac", "Holiday"]))
		#expect(!kept.contains("From the other Mac"))
		#expect(try await accounts(in: setAside).contains("From the other Mac"))
	}

	@Test func keepingTheOtherVersionOpensItAndSetsThisMacsAside() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let session = try await library.open(document: file)
		try await add("From this Mac", to: session)
		let other = try await otherMac.open(document: file)
		try await add("From the other Mac", to: other)
		await other.close()
		watching.send(.changed(file))
		try await watch(session).idle()
		let theirs = try header(of: file)

		let resolution = try await library.resolveConflict(in: session, keeping: .other, setAsideAt: nil)
		let kept = resolution.session
		#expect(kept !== session)
		#expect(try await accounts(kept).contains("From the other Mac"))
		#expect(!(try await accounts(kept)).contains("From this Mac"))
		#expect(try await kept.overview().conflict == nil)
		#expect(bindings.count == 1)
		#expect(bindings.map(\.stopped) == [nil])
		#expect(bindings.map(\.lastGeneration) == [theirs.generation])
		try await add("Holiday", to: kept)
		guard case .saved = await saved(kept) else {
			Issue.record("saving resumes on the kept file")
			return
		}
		await kept.close()

		let setAside = document("Household (not kept, Dec 14)")
		#expect(try header(of: setAside).budgetId != theirs.budgetId)
		#expect(try await accounts(in: setAside).contains("From this Mac"))
	}

	@Test func aSetAsideNameThatsTakenGetsTheNextNumber() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let day = leaseClock.now
		#expect(DocumentWords.setAsideName("Household", on: day, attempt: 1) == Self.setAside)
		#expect(DocumentWords.setAsideName("Household", on: day, attempt: 2) == "Household (not kept, Dec 14) 2.veritas")
		let file = try await householdInGrantedFolder()
		let copy = try await otherMacsCopy(of: file, named: "Household (Other Mac's conflicted copy)")
		try Data("taken".utf8).write(to: document("Household (not kept, Dec 14)"))
		try Data("taken".utf8).write(to: document("Household (not kept, Dec 14) 2"))

		let session = try await library.open(document: file)
		#expect(try await session.overview().conflict?.setAsideName == "Household (not kept, Dec 14) 3.veritas")
		_ = try await library.resolveConflict(in: session, keeping: .thisMac, setAsideAt: nil)
		#expect(try Data(contentsOf: document("Household (not kept, Dec 14)")) == Data("taken".utf8), "never written over")
		#expect(try header(of: document("Household (not kept, Dec 14) 3")).budgetId != (try header(of: file)).budgetId)
		#expect(files.trashed == [copy])
		await session.close()
	}

	@MainActor
	@Test func withoutTheGrantASavePanelAsksWhereTheOtherVersionGoes() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let original = document("Household")
		await (try await library.createBudget(Self.household, saveAs: original)).close()
		let copy = try await otherMacsCopy(of: original, named: "Household 2")
		let panels = ScratchPanels(folder: documents)
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: panels)
		await model.openDocument(copy)
		let conflict = try #require(model.conflict, "the diverged open offers the choice")
		#expect(!conflict.watchesFolder)
		#expect(conflict.other.fileName == "Household 2.veritas")

		await model.keep(.thisMac)
		#expect(panels.setAsideAsked == [Self.setAside])
		#expect(model.conflict == nil)
		#expect(model.alert == nil)
		#expect(try header(of: document("Household (not kept, Dec 14)")).budgetId != (try header(of: original)).budgetId)
		#expect(bindings.map(\.stopped) == [nil])
		await model.closeBudget()
	}

	@Test func iCloudsOwnConflictVersionStopsSavingAndIsResolvedByTheChoice() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		let versions = scratch.appending(path: "Versions", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: versions, withIntermediateDirectories: true)
		let version = versions.appending(path: "Household.veritas")
		try (try await otherMacsSave(from: try Data(contentsOf: file))).write(to: version)
		files.cloudVersions = [version]

		let session = try await library.open(document: file)
		let overview = try await session.overview()
		#expect(overview.documentNotice == .cloudConflict(name: "Household"))
		#expect(overview.documentNotice?.message == "iCloud kept another version of Household.veritas, so Veritas stopped saving to it.")
		#expect(overview.conflict?.other.device == "Other Mac")
		try await add("From this Mac", to: session)
		#expect(await saved(session) == .stopped(.cloudConflict(name: "Household")))

		let setAside = document("Household (not kept, Dec 14)")
		_ = try await library.resolveConflict(in: session, keeping: .thisMac, setAsideAt: setAside)
		#expect(files.resolvedCloudVersions == 1)
		#expect(bindings.map(\.stopped) == [nil])
		try await add("Holiday", to: session)
		guard case .saved = await saved(session) else {
			Issue.record("saving resumes")
			return
		}
		await session.close()
		#expect(try await accounts(in: setAside).contains("From the other Mac"))
	}

	@Test func onlyTheChoiceLiftsAStop() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		_ = try await otherMacsCopy(of: file, named: "Household (Other Mac's conflicted copy)")
		var session = try await library.open(document: file)
		let stop = try #require(bindings.first?.stopped)

		try await add("From this Mac", to: session)
		#expect(await saved(session) == .stopped(.diverged(copy: "Household (Other Mac's conflicted copy)", name: "Household")))
		clock.advance(by: .seconds(600))
		watching.send(.changed(file))
		watching.send(.changed(document("Unrelated")))
		try await watch(session).idle()
		#expect(bindings.map(\.stopped) == [stop])
		await session.close()
		#expect(bindings.map(\.stopped) == [stop], "closing keeps it")

		session = try await library.open(document: file)
		#expect(bindings.map(\.stopped) == [stop], "opening again keeps it")
		#expect(try await session.overview().conflict != nil)
		_ = try await library.resolveConflict(in: session, keeping: .thisMac, setAsideAt: nil)
		#expect(bindings.map(\.stopped) == [nil])
		await session.close()
	}

	@Test func theChoiceIsTheOnlyCodeThatClearsAStop() throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let sources = URL(filePath: #filePath)
			.deletingLastPathComponent()
			.appending(path: "../../Sources/VeritasKit")
			.standardizedFileURL
		let clearing = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
			.compactMap { $0 as? URL }
			.filter { $0.pathExtension == "swift" }
			.flatMap { file in
				(try String(contentsOf: file, encoding: .utf8)).split(whereSeparator: \.isNewline)
					.filter { $0.range(of: #"stopped\s*=\s*nil"#, options: .regularExpression) != nil }
					.map { "\(file.lastPathComponent): \($0.trimmingCharacters(in: .whitespaces))" }
			}
		#expect(clearing == ["DocumentSaver.swift: lifted.stopped = nil"])
	}

	// MARK: #227's follow-ups

	@Test func anOpenThatSawAnOlderFileKeepsNoStopOnceTheLockedReadAgrees() async throws {
		// 7a: the plan's conflict came from a read taken before the writer lock.
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let session = try await library.createBudget(Self.household, saveAs: file)
		let older = try Data(contentsOf: file)
		try await add("Rainy day", to: session)
		await session.close()
		#expect(try header(of: file).generation == bindings.first?.lastGeneration)

		files.servedCopy = older
		let reopened = try await library.open(document: file)
		files.servedCopy = nil
		#expect(bindings.map(\.stopped) == [nil])
		#expect(try await reopened.overview().documentNotice == nil)
		try await add("Holiday", to: reopened)
		guard case .saved = await saved(reopened) else {
			Issue.record("the file never moved on")
			return
		}
		await reopened.close()
	}

	@Test func twoCopiesEditedApartShowTheStopAndNoticeBeforeAnyEdit() async throws {
		// 7b, and D85 section 6 family 6: two copies edited apart are a conflict.
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		let theirs = try await otherMacsSave(from: try Data(contentsOf: file))
		let mine = try await library.open(document: file)
		try await add("From this Mac", to: mine)
		await mine.close()
		try theirs.write(to: file)

		let session = try await library.open(document: file)
		#expect(bindings.map(\.stopped) == [.changedOnDisk])
		let overview = try await session.overview()
		#expect(overview.documentNotice == .changedOnDisk(name: "Household"))
		#expect(overview.conflict?.other.device == "Other Mac")
		#expect(try await accounts(session).contains("From this Mac"), "this Mac's version, in the working copy")
		await session.close()
		#expect(try Data(contentsOf: file) == theirs)
	}

	// MARK: D85 section 6, family 6

	@Test func aConflictedCopyStopsTheNextSaveOnEitherMacAndOpeningItRunsTheConflictFlow() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		try await otherMac.grantFolder(documents, for: file)
		let start = try Data(contentsOf: file)
		let atStart = try await otherMac.open(document: file)
		await atStart.close()

		let mine = try await library.open(document: file)
		try await add("From this Mac", to: mine)
		await mine.close()
		let mySave = try Data(contentsOf: file)

		try start.write(to: file)
		let theirs = try await otherMac.open(document: file)
		try await add("From the other Mac", to: theirs)
		guard case .saved = await saved(theirs) else {
			Issue.record("the other Mac's file still holds the generation it saw")
			return
		}

		// The sync service keeps the other Mac's save under the name and renames this Mac's.
		let renamed = document("Household (Test Mac's conflicted copy)")
		try mySave.write(to: renamed)
		otherWatching.send(.changed(renamed))
		try await watch(theirs).idle()
		try await add("Holiday", to: theirs)
		#expect(await saved(theirs) == .stopped(.diverged(copy: "Household (Test Mac's conflicted copy)", name: "Household")))
		await theirs.close()

		let opened = try await library.open(document: renamed)
		let overview = try await opened.overview()
		#expect(overview.document == file, "the conflict is with the file this Mac saves to")
		#expect(overview.documentNotice == .changedOnDisk(name: "Household"))
		let conflict = try #require(overview.conflict)
		#expect(conflict.other.device == "Other Mac")
		#expect(try await accounts(opened).contains("From this Mac"))
		try await add("Rainy day", to: opened)
		#expect(await saved(opened) == .stopped(.changedOnDisk(name: "Household")))
		await opened.close()
	}
}

/// Folder events by hand, in place of an `NSFilePresenter`.
final class ManualFolderWatching: FolderWatching {
	private struct Watcher: FolderWatch {
		let stop: @Sendable () -> Void
		func cancel() { stop() }
	}

	private let watchers = Locked<[UUID: Watched]>([:])

	private struct Watched: Sendable {
		let folder: URL
		let report: @Sendable (FolderEvent) -> Void
	}

	func watch(_ folder: URL, _ report: @escaping @Sendable (FolderEvent) -> Void) -> any FolderWatch {
		let id = UUID()
		let watchers = watchers
		watchers.update { $0[id] = Watched(folder: folder, report: report) }
		return Watcher { watchers.update { $0[id] = nil } }
	}

	var folders: [URL] { watchers.value.values.map(\.folder) }

	func send(_ event: FolderEvent) {
		for watched in watchers.value.values { watched.report(event) }
	}
}

/// A lease clock that only moves when a test moves it. Sleepers wake when
/// it passes the time they asked for.
final class ManualLeaseClock: @unchecked Sendable {
	private let lock = NSLock()
	private var current = Date(timeIntervalSince1970: 1_797_249_600)
	private var sleepers: [UUID: (due: Date, wake: CheckedContinuation<Void, any Error>)] = [:]
	private var started = 0

	var now: Date { lock.withLock { current } }

	var lease: LeaseClock {
		LeaseClock(now: { self.now }, sleep: { due in try await self.sleep(until: due) })
	}

	func advance(by seconds: TimeInterval) {
		let woken: [CheckedContinuation<Void, any Error>] = lock.withLock {
			current = current.addingTimeInterval(seconds)
			let due = sleepers.filter { $0.value.due <= current }
			due.keys.forEach { sleepers[$0] = nil }
			return due.values.map(\.wake)
		}
		woken.forEach { $0.resume() }
	}

	/// Waits until `count` sleeps have begun since the clock was made, or
	/// records an issue after ten seconds of real time.
	func waitForSleeps(_ count: Int) async {
		let deadline = ContinuousClock.now + .seconds(10)
		while lock.withLock({ started }) < count {
			guard ContinuousClock.now < deadline else {
				Issue.record("waited for \(count) sleeps, saw \(lock.withLock { started })")
				return
			}
			await Task.yield()
		}
	}

	private func sleep(until due: Date) async throws {
		let id = UUID()
		try await withTaskCancellationHandler {
			try await withCheckedThrowingContinuation { (wake: CheckedContinuation<Void, any Error>) in
				let now: Bool = lock.withLock {
					started += 1
					if Task.isCancelled || current >= due { return true }
					sleepers[id] = (due, wake)
					return false
				}
				if now { wake.resume() }
			}
		} onCancel: {
			let wake = lock.withLock { sleepers.removeValue(forKey: id)?.wake }
			wake?.resume(throwing: CancellationError())
		}
		try Task.checkCancellation()
	}
}
