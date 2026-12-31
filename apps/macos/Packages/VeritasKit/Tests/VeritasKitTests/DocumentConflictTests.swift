import Foundation
import Observation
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
		try await save(from: start, on: otherMac, adding: "From the other Mac")
	}

	private func save(from start: Data, on mac: CoreBudgetLibrary, adding account: String) async throws -> Data {
		let elsewhere = scratch.appending(path: "Elsewhere", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
		let file = elsewhere.appending(path: "Household.veritas")
		try start.write(to: file)
		let other = try await mac.open(document: file)
		try await add(account, to: other)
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
		#expect(library.folderWatchState(for: file) == .notWatching)
		#expect(!FileManager.default.fileExists(atPath: Lease.url(for: file).path(percentEncoded: false)))
		#expect(watching.folders.isEmpty)
		await session.close()
	}

	@Test func anotherMacsFreshLeaseAsksBeforeOpeningAndEachAnswerDoesWhatItSays() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let since = leaseClock.now.addingTimeInterval(-3_600)
		let theirs = Lease(device: "Other Mac", deviceID: "other-mac", budgetID: try header(of: file).budgetId, since: since, heartbeat: leaseClock.now.addingTimeInterval(-30))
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
		let stale = Lease(device: "Other Mac", deviceID: "other-mac", budgetID: try header(of: file).budgetId, since: gone, heartbeat: gone)
		try Lease.encoder.encode(stale).write(to: Lease.url(for: file))

		let session = try await library.open(document: file)
		#expect(try await session.overview().readOnly == nil)
		#expect(try lease(of: file).device == "Test Mac")
		await session.close()
	}

	@Test func aLeaseIsStaleTenMinutesAfterItsLastHeartbeat() {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let beat = Date(timeIntervalSince1970: 1_797_249_600)
		let lease = Lease(device: "Other Mac", deviceID: "other-mac", budgetID: "b", since: beat, heartbeat: beat)
		#expect(!lease.isStale(at: beat.addingTimeInterval(599)))
		#expect(lease.isStale(at: beat.addingTimeInterval(600)))
	}

	@Test func onlyAnotherMacsLeaseOnTheSameBudgetBlocks() throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let now = leaseClock.now
		let mine = Lease(device: "Test Mac", deviceID: "test-mac", budgetID: "b", since: now, heartbeat: now)
		try Lease.encoder.encode(mine).write(to: Lease.url(for: file))
		#expect(Lease.blocking(at: file, budgetID: "b", deviceID: "test-mac", now: now, files: files) == nil, "a lease this Mac left behind")
		#expect(Lease.blocking(at: file, budgetID: "b", deviceID: "other-mac", now: now, files: files) == mine)
		#expect(Lease.blocking(at: file, budgetID: "another budget", deviceID: "other-mac", now: now, files: files) == nil)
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

	// MARK: With the daily backup (part 2c)

	private var backups: URL { scratch.appending(path: "Backups", directoryHint: .isDirectory) }

	private func backupCopy(on day: String) -> URL {
		backups.appending(path: "Household/\(day)-Household.veritas")
	}

	@Test func aBackupCopyRestoredBesideTheBudgetIsNoConflictForTheFolderScan() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let session = try await library.open(document: file)
		try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
		try await session.setBackupFolder(backups)
		try await session.backUpNow(today: "2026-12-14")
		try await add("After the backup", to: session)
		guard case .saved = await saved(session) else {
			Issue.record("the file moves on past the backup")
			return
		}

		let restored = document("Household (restored)")
		try FileManager.default.copyItem(at: backupCopy(on: "2026-12-14"), to: restored)
		watching.send(.changed(restored))
		try await watch(session).idle()
		try await add("Holiday", to: session)
		guard case .saved = await saved(session) else {
			Issue.record("a restored backup holds nothing this Mac never saw")
			return
		}
		#expect(try await session.overview().conflict == nil)
		await session.close()
	}

	@Test func keepingThisMacsVersionKeepsTheBackupsAReadOnlyWindowRememberedMeanwhile() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		_ = try await otherMacsCopy(of: file, named: "Household (Other Mac's conflicted copy)")
		let session = try await library.open(document: file)
		#expect(try await session.overview().conflict != nil)
		let reader = try await library.open(document: file)
		#expect(try await reader.overview().readOnly != nil)
		try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
		try await reader.setBackupFolder(backups)
		try await reader.backUpNow(today: "2026-12-14")
		let remembered = try header(of: backupCopy(on: "2026-12-14")).generation
		#expect(bindings.first?.backups?.map(\.generation) == [remembered])

		_ = try await library.resolveConflict(in: session, keeping: .thisMac, setAsideAt: nil)
		#expect(bindings.map(\.stopped) == [nil])
		#expect(bindings.first?.backups?.map(\.generation) == [remembered], "the choice keeps what the other window remembered")
		await reader.close()
		await session.close()
	}

	@MainActor
	@Test func backUpNowInAWindowLookingAtAnotherMacsOpenFileSaysWhyNot() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let theirs = Lease(
			device: "Other Mac", deviceID: "other-mac", budgetID: try header(of: file).budgetId,
			since: leaseClock.now.addingTimeInterval(-3_600), heartbeat: leaseClock.now.addingTimeInterval(-30)
		)
		try Lease.encoder.encode(theirs).write(to: Lease.url(for: file))
		let looking = try await library.open(document: file, mode: .readOnly)
		try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
		try await looking.setBackupFolder(backups)
		let reported = Locked<[DocumentError]>([])
		let settings = BudgetSettingsModel(session: looking, local: InMemoryBudgetSettings(), budget: file) { error in
			reported.set(reported.value + [error as? DocumentError].compactMap { $0 })
		}
		#expect(await settings.refreshBackup())

		_ = await settings.backUpNow(today: "2026-12-14")
		#expect(reported.value == [.io(DocumentWords.backupWhileOpenElsewhere)], "the person hears why nothing was backed up")
		await looking.close()
	}

	@Test func aWindowLookingAtAnotherMacsOpenFileWritesNoBackup() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let theirs = Lease(
			device: "Other Mac", deviceID: "other-mac", budgetID: try header(of: file).budgetId,
			since: leaseClock.now.addingTimeInterval(-3_600), heartbeat: leaseClock.now.addingTimeInterval(-30)
		)
		try Lease.encoder.encode(theirs).write(to: Lease.url(for: file))
		let looking = try await library.open(document: file, mode: .readOnly)
		try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
		try await looking.setBackupFolder(backups)

		#expect(try await looking.backUpIfDue(today: "2026-12-14", weekly: false) == .notDue)
		await #expect(throws: DocumentError.io(DocumentWords.backupWhileOpenElsewhere)) {
			try await looking.backUpNow(today: "2026-12-14")
		}
		#expect(!FileManager.default.fileExists(atPath: backups.appending(path: "Household").path(percentEncoded: false)))
		await looking.close()
	}

	// MARK: Conflicts and backups together, in real journeys

	@Test func aDailyBackupDuringAConflictRestoresAsACopyOnceThisMacsVersionIsKept() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		_ = try await otherMacsCopy(of: file, named: "Household (Other Mac's conflicted copy)")
		let session = try await library.open(document: file)
		#expect(try await session.overview().conflict != nil)
		try await add("Typed during the conflict", to: session)
		try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
		try await session.setBackupFolder(backups)
		#expect(try await session.backUpIfDue(today: "2026-12-14", weekly: false) == .backedUp)
		let backedUp = try header(of: backupCopy(on: "2026-12-14")).generation
		#expect(bindings.first?.backups?.map(\.generation) == [backedUp])

		_ = try await library.resolveConflict(in: session, keeping: .thisMac, setAsideAt: nil)
		#expect(bindings.map(\.stopped) == [nil])
		#expect(bindings.first?.backups?.map(\.generation) == [backedUp], "keeping this Mac's version keeps the backup's mark")
		try await add("After the choice", to: session)
		guard case .saved = await saved(session) else {
			Issue.record("the budget saves once this Mac's version is kept")
			return
		}
		await session.close()

		let restored = document("Household (restored)")
		try FileManager.default.copyItem(at: backupCopy(on: "2026-12-14"), to: restored)
		await #expect {
			_ = try await library.open(document: restored)
		} throws: { $0.isCopy(of: "Household") }
		let copy = try await library.openCopy(document: restored)
		let inTheBackup = try await accounts(copy)
		#expect(inTheBackup.contains("Typed during the conflict") && !inTheBackup.contains("After the choice"))
		await copy.close()

		let budget = try await library.open(document: file)
		#expect(try await budget.overview().conflict == nil)
		try await add("After the restore", to: budget)
		guard case .saved = await saved(budget) else {
			Issue.record("the budget keeps saving after its backup was restored as a copy")
			return
		}
		await budget.close()
		let inTheFile = try await accounts(in: file)
		#expect(["Typed during the conflict", "After the choice", "After the restore"].allSatisfy(inTheFile.contains))
	}

	@Test func aBackupRestoredBesideItsBudgetInAWatchedFolderOpensAsACopyAndSavesThere() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let session = try await library.open(document: file)
		try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
		try await session.setBackupFolder(backups)
		#expect(try await session.backUpIfDue(today: "2026-12-14", weekly: false) == .backedUp)
		try await add("After the backup", to: session)
		_ = await saved(session)
		await session.close()

		let restored = document("Household (restored)")
		try FileManager.default.copyItem(at: backupCopy(on: "2026-12-14"), to: restored)
		let copy = try await library.openCopy(document: restored)
		#expect(try await copy.overview().documentNotice == nil)
		try await add("In the copy", to: copy)
		guard case .saved = await saved(copy) else {
			Issue.record("the copy saves to the restored file")
			return
		}
		await copy.close()
		#expect(try header(of: restored).budgetId != header(of: file).budgetId, "the copy is a budget of its own")

		let budget = try await library.open(document: file)
		#expect(try await budget.overview().conflict == nil)
		try await add("After the restore", to: budget)
		guard case .saved = await saved(budget) else {
			Issue.record("the budget keeps saving beside its restored copy")
			return
		}
		await budget.close()
	}

	@Test func anOlderCopyBesideTheBudgetInAWatchedFolderOpensAsACopy() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let older = document("Household copy")
		try FileManager.default.copyItem(at: file, to: older)
		let session = try await library.open(document: file)
		try await add("After the copy was made", to: session)
		_ = await saved(session)
		await session.close()

		let copy = try await library.openCopy(document: older)
		#expect(try await copy.overview().documentNotice == nil)
		#expect(try await !accounts(copy).contains("After the copy was made"))
		await copy.close()
	}

	@Test func aReadOnlyWindowRecordingABackupAsTheWriterKeepsItsVersionNeverPutsTheStopBack() async throws {
		// The read-only window hands its mark to the writer's saver, so the
		// mark and the choice take turns on one actor, and only the window
		// holding the lock writes the binding.
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		_ = try await otherMacsCopy(of: file, named: "Household (Other Mac's conflicted copy)")
		let session = try await library.open(document: file)
		#expect(try await session.overview().conflict != nil)
		#expect(bindings.first?.stopped != nil)
		let reader = try await library.open(document: file)
		#expect(try await reader.overview().readOnly != nil)
		try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
		try await reader.setBackupFolder(backups)
		let writer = try #require((session as? CoreBudgetSession)?.document?.saver)

		let library = library
		async let backedUp: Void = reader.backUpNow(today: "2026-12-14")
		async let chosen = library.resolveConflict(in: session, keeping: .thisMac, setAsideAt: nil)
		_ = try await (backedUp, chosen)

		let generation = try header(of: backupCopy(on: "2026-12-14")).generation
		#expect(await writer.binding.backups?.map(\.generation) == [generation])
		#expect(bindings.map(\.stopped) == [nil], "the choice lifted the stop and the read-only window didn't write it back")
		#expect(bindings.first?.backups?.map(\.generation) == [generation], "the read-only window's backup is remembered")
		try await add("After the choice", to: session)
		guard case .saved = await saved(session) else {
			Issue.record("the writer keeps saving after the choice")
			return
		}
		#expect(try await session.overview().conflict == nil)
		await reader.close()
		await session.close()
	}

	@Test func aReadOnlyWindowsBackupIsWrittenToTheBindingByTheWritersSaver() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let session = try await library.open(document: file)
		let reader = try await library.open(document: file)
		#expect(try await reader.overview().readOnly != nil)
		try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
		try await reader.setBackupFolder(backups)
		let writer = try #require((session as? CoreBudgetSession)?.document?.saver)

		try await reader.backUpNow(today: "2026-12-14")

		let generation = try header(of: backupCopy(on: "2026-12-14")).generation
		#expect(await writer.binding.backups?.map(\.generation) == [generation], "the writer's saver recorded it, with no save since")
		#expect(bindings.first?.backups?.map(\.generation) == [generation])
		await session.close()
		#expect(bindings.first?.backups?.map(\.generation) == [generation], "the writer's closing write keeps it")

		try await reader.backUpNow(today: "2026-12-15")
		let later = try header(of: backupCopy(on: "2026-12-15")).generation
		#expect(Set(bindings.first?.backups?.map(\.generation) ?? []) == [generation, later], "with the writer gone, the read-only window writes it itself")
		await reader.close()
	}

	@Test func aHandOffThatReachesTheWriterAfterItClosedNeverWritesItsOldBindingOverANewWindows() async throws {
		// A read-only window looked the writer's saver up just before that
		// window closed; its backup arrives after another window opened.
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let session = try await library.open(document: file)
		let old = try #require((session as? CoreBudgetSession)?.document?.saver)
		await session.close()
		#expect(bindings.map(\.closedCleanly) == [true])
		let again = try await library.open(document: file)
		#expect(bindings.map(\.closedCleanly) == [false], "the new window has it open")

		let accepted = await old.rememberBackup(generation: "late", day: "2026-12-14", folder: backups.path(percentEncoded: false), pruned: [])

		#expect(!accepted, "the caller writes the mark to the binding on disk instead")
		#expect(bindings.map(\.closedCleanly) == [false], "the old window's binding never lands over the open one")
		await again.close()
	}

	@Test func aMarkForgottenInTheBindingBehindTheSaversBackStaysForgottenAtItsNextSave() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let session = try await library.open(document: file)
		try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
		try await session.setBackupFolder(backups)
		try await session.backUpNow(today: "2026-12-14")
		let writer = try #require((session as? CoreBudgetSession)?.document?.saver)
		let mark = try #require(bindings.first?.backups?.first)
		let id = try #require(bindings.first).id
		#expect(await writer.binding.backups == [mark])

		library.workingCopies.leaveWriter(id: id, writer)
		library.workingCopies.rememberBackup(id: id, generation: "later", day: "2026-12-21", folder: mark.folder, renamedFrom: nil, pruned: [mark.day])
		library.workingCopies.enterWriter(id: id, writer)
		try await add("After the prune", to: session)
		guard case .saved = await saved(session) else {
			Issue.record("the writer saves")
			return
		}
		#expect(bindings.first?.backups?.map(\.generation) == ["later"], "the pruned mark isn't written back, and the new one is kept")
		#expect(await writer.binding.backups?.map(\.generation) == ["later"])
		await session.close()
	}

	@Test func aBackupCopyBesideTheBudgetIsNoConflictAtOpenAndNeverStandsInForAnotherMacsCopy() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let session = try await library.open(document: file)
		try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
		try await session.setBackupFolder(backups)
		#expect(try await session.backUpIfDue(today: "2026-12-14", weekly: false) == .backedUp)
		try await add("After the backup", to: session)
		guard case .saved = await saved(session) else {
			Issue.record("the file moves on past the backup")
			return
		}
		await session.close()

		try FileManager.default.copyItem(at: backupCopy(on: "2026-12-14"), to: document("2026-12-14-Household"))
		let reopened = try await library.open(document: file)
		#expect(try await reopened.overview().conflict == nil)
		#expect(bindings.map(\.stopped) == [nil])
		try await add("Holiday", to: reopened)
		guard case .saved = await saved(reopened) else {
			Issue.record("a backup copy beside the budget never stops its saves")
			return
		}
		await reopened.close()

		_ = try await otherMacsCopy(of: file, named: "Household (Other Mac's conflicted copy)")
		let again = try await library.open(document: file)
		let conflict = try #require(try await again.overview().conflict)
		#expect(conflict.other.fileName == "Household (Other Mac's conflicted copy).veritas", "the other Mac's copy, not the backup")
		await again.close()
	}

	@MainActor
	@Test func removingThisMacsCopyOfABudgetWithAConflictOpenIsRefused() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		_ = try await otherMacsCopy(of: file, named: "Household (Other Mac's conflicted copy)")
		let session = try await library.open(document: file)
		#expect(try await session.overview().conflict != nil)
		try await add("Typed during the conflict", to: session)
		let id = try #require(bindings.first).id
		await #expect(throws: DocumentError.io(DocumentWords.stillOpen)) {
			try await library.removeFromThisMac(id: id)
		}
		await session.close()

		let storage = StorageModel(library: library, localSettings: InMemoryBudgetSettings())
		await storage.load()
		let stored = try #require(storage.budgets.first)
		#expect(stored.hasUnsavedWork && stored.fileExists && !stored.isOpen)
		#expect(storage.removalBlock(stored) == DocumentWords.unsavedWork("Household"))
		await storage.remove(stored)
		#expect(storage.problem == DocumentWords.unsavedWork("Household"))
		#expect(storage.budgets.map(\.id) == [id], "the working copy is still there")

		let reopened = try await library.open(document: file)
		#expect(try await reopened.overview().conflict != nil, "the choice is still waiting")
		#expect(try await accounts(reopened).contains("Typed during the conflict"))
		await reopened.close()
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

	/// Go › Back and Forward after another Mac's save: the reload puts the
	/// person back on the page they were on, and the pages behind and ahead of
	/// it are still where they were.
	@MainActor
	@Test func aReloadFromAnotherMacsSaveKeepsBackAndForward() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: ScratchPanels(folder: documents))
		await model.openDocument(file)
		let checking = try #require(model.overview?.accounts.first { $0.name == "Checking" })
		model.go(to: .screen(.budget))
		model.go(to: .account(id: checking.id))
		model.go(to: .screen(.bills))
		model.go(to: .screen(.goals))
		model.goBack()
		#expect(model.destination == .screen(.bills))
		let back = model.backHistory
		let forward = model.forwardHistory

		let session = try #require(model.session)
		let other = try await otherMac.open(document: file)
		try await add("From the other Mac", to: other)
		await other.close()
		watching.send(.changed(file))
		try await watch(session).idle()
		await model.refresh()
		await model.reloadSettled()
		try #require(model.session !== session, "loaded again")

		#expect(model.destination == .screen(.bills), "the reload keeps the page")
		#expect(model.backHistory == back)
		#expect(model.forwardHistory == forward)
		model.goBack()
		#expect(model.destination == .account(id: checking.id))
		await model.closeBudget()
	}

	/// A window opens on the page it showed last (WorkspaceWindow's `.task`
	/// shows the stored page, then restores the budget). The person has seen
	/// one page this launch, so there's nothing to go back to.
	@MainActor
	@Test func aWindowRestoredOnItsLastPageHasNothingToGoBackTo() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: ScratchPanels(folder: documents))
		let stored: Destination = Destination.start == .screen(.bills) ? .screen(.goals) : .screen(.bills)
		model.go(to: stored)
		#expect(await model.restore(document: file))
		#expect(model.destination == stored)
		#expect(!model.canGoBack, "Back would show \(model.backHistory)")
		await model.closeBudget()
	}

	/// An edit sent once the window started closing is refused out loud:
	/// never taken in after the closing save and then lost.
	/// The hook only sends the edit: blocking it until the edit finished
	/// would hold a thread of the pool the edit itself needs.
	private func expectRefusedWhileClosing(_ sent: Task<Bool, Never>, file: URL, sent name: String) async throws {
		#expect(await sent.value, "the edit was refused")
		#expect(bindings.map(\.closedCleanly) == [true], "the file holds everything committed")
		let other = try await otherMac.open(document: file)
		try await add("From the other Mac", to: other)
		await other.close()
		let reopened = try await library.open(document: file)
		let names = try await accounts(reopened)
		#expect(names.contains("Before closing") && names.contains("From the other Mac") && !names.contains(name))
		await reopened.close()
	}

	@Test func anEditSentWhileTheClosingSaveRunsIsRefused() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let session = try await library.open(document: file)
		try await add("Before closing", to: session)
		let sent = Locked<Task<Bool, Never>?>(nil)
		files.faultsLeft = 1
		files.afterSwap = {
			sent.set(Task { (try? await self.add("Sent during the save", to: session)) == nil })
		}
		await session.close()
		files.afterSwap = nil
		try await expectRefusedWhileClosing(try #require(sent.value), file: file, sent: "Sent during the save")
	}

	@Test func anEditSentAsTheLeaseGoesIsRefused() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let session = try await library.open(document: file)
		try await add("Before closing", to: session)
		let sent = Locked<Task<Bool, Never>?>(nil)
		let lease = Lease.url(for: file)
		files.beforeReading = { url in
			guard DocumentOpening.sameFile(url, lease), sent.value == nil else { return }
			sent.set(Task { (try? await self.add("Sent as the window closed", to: session)) == nil })
		}
		await session.close()
		files.beforeReading = nil
		try await expectRefusedWhileClosing(try #require(sent.value), file: file, sent: "Sent as the window closed")
	}

	@Test func closingWaitsForACommandAlreadyUnderWay() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let gate = CommandGate()
		try gate.enter()
		let closed = Locked(false)
		let closing = Task {
			await gate.close()
			closed.set(true)
		}
		try await Task.sleep(for: .milliseconds(200))
		#expect(!closed.value, "a command under way finishes before the window closes")
		#expect(throws: (any Error).self, "no new command starts") { try gate.enter() }
		gate.leave()
		await closing.value
		#expect(closed.value)
	}

	@Test func aSecondWindowOpeningAsTheFirstLetsItsLockGoKeepsItsBinding() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let session = try await library.open(document: file)
		try await add("From the first window", to: session)
		let second = Locked<(any BudgetSession)?>(nil)
		let core = try #require(session as? CoreBudgetSession)
		core.afterCoreCloses.set {
			guard let opened = try? await self.library.open(document: file) else { return }
			try? await self.add("From the second window", to: opened)
			second.set(opened)
		}
		await session.close()
		let window = try #require(second.value, "the second window opened once the lock was free")
		#expect(bindings.map(\.closedCleanly) == [false], "the second window's unsaved edit keeps the binding unclean")

		let other = try await otherMac.open(document: file)
		try await add("From the other Mac", to: other)
		await other.close()
		await window.close()
		let reopened = try await library.open(document: file)
		let names = try await accounts(reopened)
		#expect(names.contains("From the second window"), "its edit is never reloaded over")
		await reopened.close()
	}

	@Test func anEditSentOnceTheCoreHasClosedIsRefusedOutLoud() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let session = try await library.open(document: file)
		try await add("Before closing", to: session)
		await session.close()
		await #expect(throws: (any Error).self, "never taken in and then dropped") {
			try await add("Too late", to: session)
		}
		#expect(bindings.map(\.closedCleanly) == [true])
		#expect(try await accounts(in: file).contains("Before closing"))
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
	@Test func pickingAnotherFolderSaysSoAndLeavesThisOneUnwatched() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		let wrong = scratch.appending(path: "Elsewhere", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: wrong, withIntermediateDirectories: true)
		let panels = ScratchPanels(folder: documents)
		panels.foldersToWatch = [wrong]
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: panels)
		await model.openDocument(file)
		#expect(model.canWatchFolder && model.watchedFolderName == nil)

		await model.chooseFolderToWatch()
		#expect(model.alert?.title == "That folder doesn't contain Household.veritas.")
		#expect(library.folderWatchState(for: file) == .notWatching)
		#expect(watching.folders.isEmpty)
		#expect(model.canWatchFolder, "it can be chosen again")
		model.alert = nil

		let redrawn = Locked(false)
		withObservationTracking { _ = model.canWatchFolder } onChange: { redrawn.set(true) }
		await model.chooseFolderToWatch()
		#expect(model.alert == nil)
		#expect(panels.foldersAsked.map(FolderGrants.key) == [documents, documents].map(FolderGrants.key), "the panel starts on the budget's folder")
		#expect(library.folderWatchState(for: file) == .watching)
		#expect(redrawn.value && !model.canWatchFolder, "the menu item and Settings follow")
		#expect(model.watchedFolderName == documents.lastPathComponent)
		#expect(watching.folders.count == 1)
		#expect(try lease(of: file).device == "Test Mac")
		await model.closeBudget()

		await model.openDocument(file)
		#expect(!model.canWatchFolder && watching.folders.count == 1, "a folder that was chosen once is watched from then on")
		await model.closeBudget()
		#expect(!model.canWatchFolder && model.watchedFolderName == nil, "no budget, no folder")
	}

	@MainActor
	@Test func cancellingTheFolderPanelChangesNothing() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		let panels = ScratchPanels(folder: documents)
		panels.declinesFolder = true
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: panels)
		await model.openDocument(file)
		await model.chooseFolderToWatch()
		#expect(panels.foldersAsked.count == 1 && model.alert == nil)
		#expect(model.canWatchFolder && library.folderWatchState(for: file) == .notWatching)
		await model.closeBudget()
	}

	/// Watching is offered in Settings, the File menu and the palette, and never comes up by itself.
	@MainActor
	@Test func openingImportingAndCreatingNeverAskForTheFolder() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let panels = ScratchPanels(folder: documents)
		let settings = InMemoryBudgetSettings()
		try settings.rememberBackupFolder(scratch.appending(path: "Backups", directoryHint: .isDirectory))
		let model = WorkspaceModel(library: library, localSettings: settings, format: MoneyFormat(), panels: panels)
		func neverAsked(_ step: String) throws {
			let file = try #require(model.overview?.document, Comment(rawValue: step))
			#expect(panels.foldersAsked.isEmpty && model.alert == nil, Comment(rawValue: step))
			#expect(model.canWatchFolder && library.folderWatchState(for: file) == .notWatching, "\(step): it can still be chosen")
		}

		model.startNewBudget()
		let flow = try #require(model.onboarding)
		await flow.loadCurrencies()
		var steps = 0
		while flow.step != .assign, steps < 20 {
			await flow.advance()
			steps += 1
		}
		try #require(flow.step == .assign)
		await flow.skipAssignment()
		try neverAsked("creating")
		let made = try #require(model.overview?.document)
		await model.closeBudget()

		await model.openDocument(made)
		try neverAsked("opening")
		await model.closeBudget()

		await model.importActualZip(URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../../../fixtures/synthetic/small.zip").standardizedFileURL)
		try neverAsked("importing")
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
		#expect(overview.documentNotice?.message == "iCloud kept another version of Household.veritas, so we stopped saving to it.")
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
		// Rebinding finds the file that carries the working copy's own last save, after another budget's took its name.
		#expect(Set(clearing) == ["DocumentSaver.swift: lifted.stopped = nil", "CoreBudgetLibrary.swift: if stored.stopped == .changedOnDisk { stored.stopped = nil }"])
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

	// MARK: Two Macs choosing, end to end

	/// Every account name held by `file` and by each set-aside version of the
	/// budget in the folder.
	private func accounts(inFileAndSetAside file: URL) async throws -> Set<String> {
		var names = Set(try await accounts(in: file))
		for version in try setAsideVersions() {
			names.formUnion(try await accounts(in: version))
		}
		return names
	}

	@Test func whenBothMacsKeepTheirOwnVersionTheSecondChoiceStopsInsteadOfSavingOverTheFirst() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		try await otherMac.grantFolder(documents, for: file)
		let start = try Data(contentsOf: file)
		await (try await otherMac.open(document: file)).close()

		let mine = try await library.open(document: file)
		try await add("From this Mac", to: mine)
		await mine.close()
		let mySave = try Data(contentsOf: file)

		try start.write(to: file)
		let theirs = try await otherMac.open(document: file)
		try await add("From the other Mac", to: theirs)
		guard case .saved = await saved(theirs) else {
			Issue.record("the other Mac's first save lands")
			return
		}
		let renamed = document("Household (Test Mac's conflicted copy)")
		try mySave.write(to: renamed)
		otherWatching.send(.changed(renamed))
		try await watch(theirs).idle()
		try await add("Unsaved on the other Mac", to: theirs)
		#expect(try await theirs.overview().conflict?.other.fileName == renamed.lastPathComponent)

		let opened = try await library.open(document: renamed)
		_ = try await library.resolveConflict(in: opened, keeping: .thisMac, setAsideAt: nil)
		try await add("After this Mac chose", to: opened)
		guard case .saved = await saved(opened) else {
			Issue.record("this Mac's choice saves")
			return
		}
		await opened.close()
		let chosen = try Data(contentsOf: file)

		_ = try await otherMac.resolveConflict(in: theirs, keeping: .thisMac, setAsideAt: nil)
		#expect(try Data(contentsOf: file) == chosen, "the second choice never saves over a version it didn't see")
		let again = try await theirs.overview()
		#expect(again.documentNotice == .changedOnDisk(name: "Household"))
		#expect(again.conflict?.other.fileName == "Household.veritas", "the cards show the version the next choice acts on")
		#expect(again.conflict?.other.device == "Test Mac")

		_ = try await otherMac.resolveConflict(in: theirs, keeping: .thisMac, setAsideAt: nil)
		#expect(try await theirs.overview().conflict == nil)
		await theirs.close()
		let everywhere = try await accounts(inFileAndSetAside: file)
		#expect(everywhere.isSuperset(of: ["From this Mac", "After this Mac chose", "From the other Mac", "Unsaved on the other Mac"]), "no save from either Mac is lost")
		#expect(try await accounts(in: file).contains("Unsaved on the other Mac"), "the last choice is the file")
	}

	@Test func aSetAsideLocationThatIsTheKeptFileNeverWritesOverTheVersionKept() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		let theirs = try await otherMacsSave(from: try Data(contentsOf: file))
		let mine = try await library.open(document: file)
		try await add("From this Mac", to: mine)
		await mine.close()
		try theirs.write(to: file)
		let session = try await library.open(document: file)
		#expect(try await session.overview().conflict?.watchesFolder == false, "without the grant a save panel picks the place")

		// In the save panel the person clicks the budget's own file and confirms Replace.
		do {
			let resolution = try await library.resolveConflict(in: session, keeping: .other, setAsideAt: file)
			let kept = try await accounts(resolution.session)
			#expect(kept.contains("From the other Mac"), "keeping the other Mac's version keeps it")
			await resolution.session.close()
		} catch {
			await session.close()
			#expect(try Data(contentsOf: file) == theirs, "a refused choice leaves the other Mac's save where it was")
		}
		let onDisk = try await accounts(inFileAndSetAside: file)
		#expect(onDisk.contains("From the other Mac"), "the version kept is on disk")
	}

	@Test func aCopySavedAgainWhileTheChoiceRunsStaysOutOfTheTrashAndComesBackAsAConflict() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let copy = try await otherMacsCopy(of: file, named: "Household (Other Mac's conflicted copy)")
		let firstSave = try Data(contentsOf: copy)
		let theirs = try await otherMac.open(document: copy)
		try await add("Later on the other Mac", to: theirs)
		await theirs.close()
		let laterSave = try Data(contentsOf: copy)
		try firstSave.write(to: copy)

		let session = try await library.open(document: file)
		#expect(try await session.overview().conflict?.other.fileName == copy.lastPathComponent)
		// Sync brings the other Mac's next save in just as the set-aside copy lands.
		files.faultsLeft = 1
		files.afterSwap = { try laterSave.write(to: copy) }
		let resolution = try await library.resolveConflict(in: session, keeping: .thisMac, setAsideAt: nil)
		files.afterSwap = nil
		#expect(resolution.warning == nil)
		#expect(files.trashed.isEmpty, "a copy holding a save that wasn't set aside stays put")
		#expect(try await accounts(in: copy).contains("Later on the other Mac"))
		#expect(try await accounts(in: document("Household (not kept, Dec 14)")).contains("From the other Mac"))

		watching.send(.changed(copy))
		try await watch(session).idle()
		let overview = try await session.overview()
		#expect(overview.documentNotice == .diverged(copy: "Household (Other Mac's conflicted copy)", name: "Household"))
		#expect(overview.conflict?.other.fileName == copy.lastPathComponent)
		await session.close()
	}

	@Test func keepingTheOtherVersionBringsThisMacsSnapshotsAlong() async throws {
		// R-REL-3
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let session = try await library.open(document: file)
		try await add("Before the export", to: session)
		_ = try await session.exportActualZip(to: scratch.appending(path: "export.zip"))
		let taken = try #require(try await session.snapshots().first { $0.reason == .export })
		try await add("From this Mac", to: session)
		let other = try await otherMac.open(document: file)
		try await add("From the other Mac", to: other)
		await other.close()
		watching.send(.changed(file))
		try await watch(session).idle()

		let kept = try await library.resolveConflict(in: session, keeping: .other, setAsideAt: nil).session
		#expect(try await kept.snapshots().map(\.id).contains(taken.id), "this Mac's snapshots came with the budget")
		try await kept.restoreSnapshot(id: taken.id)
		let restored = try await accounts(kept)
		#expect(restored.contains("Before the export"))
		#expect(!restored.contains("From the other Mac"))
		guard case .saved = await saved(kept) else {
			Issue.record("a restore on the kept file saves to it")
			return
		}
		await kept.close()
		#expect(try await accounts(in: file) == restored)
	}

	@Test func aChoiceCutOffAfterTheSetAsideLandedIsAskedAgainAfterRelaunchAndLosesNothing() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let copy = try await otherMacsCopy(of: file, named: "Household (Other Mac's conflicted copy)")
		let session = try await library.open(document: file)
		try await add("From this Mac", to: session)

		files.faultsLeft = 1
		files.afterSwap = { throw CocoaError(.fileWriteUnknown) }
		await #expect(throws: (any Error).self) {
			_ = try await library.resolveConflict(in: session, keeping: .thisMac, setAsideAt: nil)
		}
		files.afterSwap = nil
		let firstAside = document("Household (not kept, Dec 14)")
		#expect(try await accounts(in: firstAside).contains("From the other Mac"), "the set-aside landed")
		#expect(bindings.map(\.stopped?.copyPath) == [copy.path(percentEncoded: false)], "the binding never heard about it")
		#expect(files.trashed.isEmpty)
		await session.close()

		let relaunched = Self.mac("Test Mac", in: scratch, files: files, watching: watching, clock: clock, leaseClock: leaseClock)
		await relaunched.recoverUnsavedWork()
		let reopened = try await relaunched.open(document: file)
		let conflict = try #require(try await reopened.overview().conflict, "the choice is asked again")
		#expect(conflict.other.fileName == copy.lastPathComponent, "the set-aside file is a separate budget, not a copy")
		#expect(conflict.setAsideName == "Household (not kept, Dec 14) 2.veritas")
		_ = try await relaunched.resolveConflict(in: reopened, keeping: .thisMac, setAsideAt: nil)
		await reopened.close()

		let ids = try [file, firstAside, document("Household (not kept, Dec 14) 2")].map { try header(of: $0).budgetId }
		#expect(Set(ids).count == 3)
		#expect(try await accounts(in: file).contains("From this Mac"))
		#expect(files.trashed == [copy])
	}

	/// A Dropbox folder where this Mac saved "From this Mac" and the other
	/// Mac's save from the same start is ready to land.
	private func dropboxWithBothSaves() async throws -> (DocumentConflictTests, URL, any BudgetSession, Data) {
		let dropbox = try DocumentConflictTests(folder: "Dropbox/Budgets")
		let file = try await dropbox.householdInGrantedFolder()
		let theirs = try await dropbox.otherMacsSave(from: try Data(contentsOf: file))
		let session = try await dropbox.library.open(document: file)
		try await dropbox.add("From this Mac", to: session)
		guard case .saved = await dropbox.saved(session) else { throw DocumentError.io("nothing has moved on yet") }
		return (dropbox, file, session, theirs)
	}

	private func setAsideVersions() throws -> [URL] {
		try FileManager.default.contentsOfDirectory(at: documents, includingPropertiesForKeys: nil)
			.filter { $0.lastPathComponent.contains("(not kept,") }
	}

	@Test func aSyncRenameSeenWhileOpenThenTheOtherMacsSaveUnderTheOldNameIsAConflictAndTheChoiceLosesNothing() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let (dropbox, file, session, theirs) = try await dropboxWithBothSaves()
		defer { try? FileManager.default.removeItem(at: dropbox.scratch) }
		let renamed = dropbox.document("Household (Test Mac's conflicted copy)")
		try FileManager.default.moveItem(at: file, to: renamed)
		dropbox.watching.send(.moved(from: file, to: renamed))
		try await dropbox.watch(session).idle()
		try theirs.write(to: file)
		dropbox.watching.send(.changed(file))
		try await dropbox.watch(session).idle()

		let overview = try await session.overview()
		#expect(overview.document == renamed, "editing goes on in the renamed file")
		#expect(overview.documentNotice == .diverged(copy: "Household", name: "Household (Test Mac's conflicted copy)"))
		let conflict = try #require(overview.conflict)
		#expect(conflict.other.fileName == "Household.veritas")
		#expect(conflict.other.device == "Other Mac")

		_ = try await dropbox.library.resolveConflict(in: session, keeping: .thisMac, setAsideAt: nil)
		try await dropbox.add("After the choice", to: session)
		guard case .saved = await dropbox.saved(session) else {
			Issue.record("saving resumes on the renamed file")
			return
		}
		await session.close()
		#expect(dropbox.files.trashed == [file], "the other file, once its version is set aside")
		#expect(Set(try await dropbox.accounts(in: renamed)).isSuperset(of: ["From this Mac", "After the choice"]))
		let aside = try dropbox.setAsideVersions()
		#expect(aside.count == 1)
		#expect(try await dropbox.accounts(in: try #require(aside.first)).contains("From the other Mac"))
	}

	@Test func aSyncThatPutsTheOtherMacsSaveUnderTheNameBeforeThisMacLooksIsAConflictAndTheChoiceLosesNothing() async throws {
		// The bookmark resolves to the new file at the old path, not to the
		// renamed one, so this is the bookmarked file changing on disk.
		defer { try? FileManager.default.removeItem(at: scratch) }
		let (dropbox, file, session, theirs) = try await dropboxWithBothSaves()
		defer { try? FileManager.default.removeItem(at: dropbox.scratch) }
		let renamed = dropbox.document("Household (Test Mac's conflicted copy)")
		try FileManager.default.moveItem(at: file, to: renamed)
		try theirs.write(to: file)
		dropbox.watching.send(.moved(from: file, to: renamed))
		dropbox.watching.send(.changed(file))
		try await dropbox.watch(session).idle()

		let overview = try await session.overview()
		let conflict = try #require(overview.conflict)
		#expect(conflict.other.device == "Other Mac")
		_ = try await dropbox.library.resolveConflict(in: session, keeping: .thisMac, setAsideAt: nil)
		try await dropbox.add("After the choice", to: session)
		guard case .saved = await dropbox.saved(session) else {
			Issue.record("saving resumes")
			return
		}
		let here = try await session.overview().document
		await session.close()
		#expect(Set(try await dropbox.accounts(in: here)).isSuperset(of: ["From this Mac", "After the choice"]))
		let aside = try dropbox.setAsideVersions()
		#expect(aside.count == 1)
		#expect(try await dropbox.accounts(in: try #require(aside.first)).contains("From the other Mac"))
	}

	@Test func lookingAtALeasedFileReadOnlyLeavesNoWorkingCopyInTheTemporaryFolder() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let name = "Household \(UUID().uuidString)"
		let file = document(name)
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		try await library.grantFolder(documents, for: file)
		let now = leaseClock.now
		let theirs = Lease(device: "Other Mac", deviceID: "other-mac", budgetID: try header(of: file).budgetId, since: now, heartbeat: now)
		try Lease.encoder.encode(theirs).write(to: Lease.url(for: file))

		func workingFolders() throws -> [URL] {
			try FileManager.default.contentsOfDirectory(at: FileManager.default.temporaryDirectory, includingPropertiesForKeys: nil)
				.filter { $0.lastPathComponent.hasPrefix("read-only-") }
				.filter { folder in
					let metadata = folder.appending(path: "budget/metadata.json")
					return (try? String(contentsOf: metadata, encoding: .utf8))?.contains(name) == true
				}
		}
		let looking = try await library.open(document: file, mode: .readOnly)
		#expect(try workingFolders().count == 1)
		await looking.close()
		#expect(try workingFolders().isEmpty, "closing the window removes its working copy")
		#expect(try lease(of: file) == theirs)
	}

	@Test func openAnywayOverADeadMacsLeaseLeavesNoLeaseOnceThisMacCloses() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let beat = leaseClock.now.addingTimeInterval(-(Lease.staleAfter - 1))
		let dead = Lease(device: "Other Mac", deviceID: "other-mac", budgetID: try header(of: file).budgetId, since: beat, heartbeat: beat)
		try Lease.encoder.encode(dead).write(to: Lease.url(for: file))
		await #expect(throws: DocumentError.leasedElsewhere(device: "Other Mac", since: beat)) {
			_ = try await library.open(document: file)
		}

		let anyway = try await library.open(document: file, mode: .anyway)
		#expect(try lease(of: file).device == "Test Mac")
		await anyway.close()
		#expect(!FileManager.default.fileExists(atPath: Lease.url(for: file).path(percentEncoded: false)))
		let next = try await library.open(document: file)
		#expect(try await next.overview().readOnly == nil, "nothing is left to ask about")
		await next.close()
	}
	// MARK: #228's first review

	/// The budget saved apart on both Macs, with the other Mac's save in the
	/// file: the next open stops, with nothing unsaved.
	private func editedApartWithTheirsInTheFile() async throws -> (file: URL, theirs: Data) {
		let file = document("Household")
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		let theirs = try await otherMacsSave(from: try Data(contentsOf: file))
		let mine = try await library.open(document: file)
		try await add("From this Mac", to: mine)
		await mine.close()
		try theirs.write(to: file)
		return (file, theirs)
	}

	@Test func aSaveThatFailsAfterKeepingThisMacsVersionIsTriedAgainAndNeverMarkedClean() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let (file, theirs) = try await editedApartWithTheirsInTheFile()
		let session = try await library.open(document: file)
		let swaps = Locked(0)
		files.beforeSwap = {
			swaps.update { $0 += 1 }
			if swaps.value > 1 { throw CocoaError(.fileWriteOutOfSpace) }
		}
		_ = try await library.resolveConflict(in: session, keeping: .thisMac, setAsideAt: document("Theirs"))
		#expect(try Data(contentsOf: file) == theirs, "the save after the choice failed")
		await session.close()
		#expect(bindings.map(\.closedCleanly) == [false], "the file lacks this Mac's version")

		files.beforeSwap = nil
		let reopened = try await library.open(document: file)
		await reopened.close()
		#expect(try await accounts(in: file).contains("From this Mac"), "saved first on the next open")
		#expect(try await accounts(in: document("Theirs")).contains("From the other Mac"))
	}

	@Test func keepingThisMacsVersionOverTheBookmarkedFileSavesOverItAndSavingGoesOn() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let (file, _) = try await editedApartWithTheirsInTheFile()
		let session = try await library.open(document: file)
		#expect(bindings.map(\.stopped) == [.changedOnDisk])

		_ = try await library.resolveConflict(in: session, keeping: .thisMac, setAsideAt: document("Theirs"))
		#expect(bindings.map(\.stopped) == [nil])
		let kept = try await accounts(in: file)
		#expect(kept.contains("From this Mac") && !kept.contains("From the other Mac"), "saved over the file at once")
		#expect(try await accounts(in: document("Theirs")).contains("From the other Mac"))
		try await add("Holiday", to: session)
		guard case .saved = await saved(session) else {
			Issue.record("saving goes on")
			return
		}
		await session.close()
	}

	@Test func aSetAsideLocationThatIsEitherVersionsFileIsRefusedHoweverItIsSpelled() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let original = document("Household")
		await (try await library.createBudget(Self.household, saveAs: original)).close()
		let copy = try await otherMacsCopy(of: original, named: "Household 2")
		let session = try await library.open(document: copy)
		let mine = try Data(contentsOf: original)
		let theirs = try Data(contentsOf: copy)
		let linked = documents.appending(path: "Household linked.veritas")
		try FileManager.default.linkItem(at: original, to: linked)

		for place in [copy, documents.appending(path: "household 2.veritas"), original, documents.appending(path: "HOUSEHOLD.veritas"), linked] {
			for side in [ConflictSide.thisMac, .other] {
				await #expect(throws: DocumentError.io(DocumentWords.setAsideOverAVersion(place.lastPathComponent)), "\(place.lastPathComponent)") {
					_ = try await library.resolveConflict(in: session, keeping: side, setAsideAt: place)
				}
			}
		}
		#expect(try Data(contentsOf: original) == mine)
		#expect(try Data(contentsOf: copy) == theirs)
		#expect(bindings.first?.stopped != nil)
		await session.close()
	}

	@Test func aStopWhoseOtherVersionWasDeletedIsLiftedByKeepingThisMacs() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let original = document("Household")
		await (try await library.createBudget(Self.household, saveAs: original)).close()
		let copy = try await otherMacsCopy(of: original, named: "Household 2")
		let session = try await library.open(document: copy)
		try FileManager.default.removeItem(at: copy)

		await #expect(throws: DocumentError.io(DocumentWords.otherVersionGone)) {
			_ = try await library.resolveConflict(in: session, keeping: .other, setAsideAt: nil)
		}
		_ = try await library.resolveConflict(in: session, keeping: .thisMac, setAsideAt: nil)
		#expect(bindings.map(\.stopped) == [nil])
		#expect(try await session.overview().conflict == nil)
		try await add("Holiday", to: session)
		guard case .saved = await saved(session) else {
			Issue.record("saving goes on")
			return
		}
		await session.close()
		#expect(try FileManager.default.contentsOfDirectory(atPath: documents.path(percentEncoded: false)).filter { $0.hasSuffix(".veritas") } == ["Household.veritas"], "nothing set aside")
	}

	@Test func aStopWhoseICloudVersionWasResolvedElsewhereIsLiftedByKeepingThisMacs() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		let version = scratch.appending(path: "Household version.veritas")
		try (try await otherMacsSave(from: try Data(contentsOf: file))).write(to: version)
		files.cloudVersions = [version]
		let session = try await library.open(document: file)
		#expect(bindings.map(\.stopped) == [.cloudConflict])

		files.cloudVersions = []
		_ = try await library.resolveConflict(in: session, keeping: .thisMac, setAsideAt: nil)
		#expect(bindings.map(\.stopped) == [nil])
		await session.close()
	}

	@Test func onlyTheICloudVersionSetAsideIsMarkedResolved() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		let start = try Data(contentsOf: file)
		let first = scratch.appending(path: "First version.veritas")
		let second = scratch.appending(path: "Second version.veritas")
		try (try await otherMacsSave(from: start)).write(to: first)
		let third = Self.mac("Third Mac", in: scratch, files: FaultyFiles(), watching: ManualFolderWatching(), clock: clock, leaseClock: leaseClock)
		try (try await save(from: start, on: third, adding: "From the third Mac")).write(to: second)
		files.cloudVersions = [first, second]

		let session = try await library.open(document: file)
		_ = try await library.resolveConflict(in: session, keeping: .thisMac, setAsideAt: document("First"))
		#expect(files.cloudVersions == [second])
		await session.close()

		let again = try await library.open(document: file)
		#expect(bindings.map(\.stopped) == [.cloudConflict], "the version not handled yet")
		#expect(try await again.overview().conflict?.other.device == "Third Mac")
		await again.close()
	}

	@Test func whenTheSaveAfterAChoiceStopsAgainTheCardsShowTheNewVersion() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let (file, theirs) = try await editedApartWithTheirsInTheFile()
		let third = Self.mac("Third Mac", in: scratch, files: FaultyFiles(), watching: ManualFolderWatching(), clock: clock, leaseClock: leaseClock)
		let thirdSave = try await save(from: theirs, on: third, adding: "From the third Mac")
		let session = try await library.open(document: file)
		#expect(try await session.overview().conflict?.other.device == "Other Mac")

		let swaps = Locked(0)
		files.afterSwap = {
			swaps.update { $0 += 1 }
			if swaps.value == 1 { try thirdSave.write(to: file) }
		}
		_ = try await library.resolveConflict(in: session, keeping: .thisMac, setAsideAt: document("Theirs"))
		files.afterSwap = nil
		let overview = try await session.overview()
		#expect(overview.documentNotice == .changedOnDisk(name: "Household"))
		#expect(overview.conflict?.other.device == "Third Mac", "the version the next choice acts on")
		#expect(try Data(contentsOf: file) == thirdSave)
		await session.close()
	}

	@Test func aCopyLeftBehindAfterTheChoiceIsNeverAskedAboutAgain() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let copy = try await otherMacsCopy(of: file, named: "Household (Other Mac's conflicted copy)")
		let session = try await library.open(document: file)
		files.refusesTrash = true

		let resolution = try await library.resolveConflict(in: session, keeping: .thisMac, setAsideAt: nil)
		#expect(resolution.warning == DocumentWords.notTrashedAfterChoice(copy.lastPathComponent, setAside: Self.setAside))
		watching.send(.changed(copy))
		watching.send(.changed(document("Household (not kept, Dec 14)")))
		try await watch(session).idle()
		#expect(bindings.map(\.stopped) == [nil])
		try await add("Holiday", to: session)
		guard case .saved = await saved(session) else {
			Issue.record("the copy just set aside never stops saving again")
			return
		}
		await session.close()
	}

	@Test func thisMacsOwnSaveLandingAfterTheWatchReadTheFileNeverStopsIt() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let session = try await library.open(document: file)
		let beforeTheSave = try Data(contentsOf: file)
		try await add("Rainy day", to: session)
		guard case .saved = await saved(session) else {
			Issue.record("this Mac's save lands")
			return
		}

		files.headerAsOf = (file, beforeTheSave)
		watching.send(.changed(file))
		try await watch(session).idle()
		#expect(bindings.map(\.stopped) == [nil], "an older generation of its own file is no change from elsewhere")
		#expect(try await session.overview().reloadNeeded == false)
		await session.close()
	}

	@Test func anOlderSaveOfTheFileRestoredOverItStopsSavingAtOnce() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let older = try Data(contentsOf: file)
		let session = try await library.open(document: file)
		try await add("Newer", to: session)
		guard case .saved = await saved(session) else {
			Issue.record("this Mac's save lands")
			return
		}

		try older.write(to: file)
		watching.send(.changed(file))
		try await watch(session).idle()

		#expect(bindings.map(\.stopped) == [.changedOnDisk])
		#expect(try await session.overview().documentNotice == .changedOnDisk(name: "Household"))
		try await add("Next edit", to: session)
		#expect(await saved(session) == .stopped(.changedOnDisk(name: "Household")))
		await session.close()
		#expect(try Data(contentsOf: file) == older, "the restored file is left as it was put back")
	}

	@Test func thisMacsOwnSaveSwappedInButNotYetRecordedNeverStopsIt() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let session = try await library.open(document: file)
		try await add("Rainy day", to: session)
		files.afterSwap = { throw CocoaError(.fileWriteUnknown) }
		guard case .failed = await saved(session) else {
			Issue.record("the save stops after its swap, before it's recorded")
			return
		}
		files.afterSwap = nil
		let pending = try #require(bindings.first?.pendingGeneration)
		#expect(try header(of: file).generation == pending)

		watching.send(.changed(file))
		try await watch(session).idle()
		#expect(bindings.map(\.stopped) == [nil], "its own save is no change from elsewhere")
		#expect(try await session.overview().reloadNeeded == false)
		guard case .saved = await saved(session) else {
			Issue.record("the next save adopts the one that landed")
			return
		}
		await session.close()
	}

	@Test func folderGrantsMadeInOneWindowSurviveAnotherWindowsChange() throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = scratch.appending(path: "Grants.json")
		let first = FolderGrants(file: file)
		let second = FolderGrants(file: file)
		let mine = scratch.appending(path: "Mine", directoryHint: .isDirectory)
		let theirs = scratch.appending(path: "Theirs", directoryHint: .isDirectory)
		#expect(second.state(of: mine) == .notWatching)

		try first.grant(mine, bookmark: Data("bookmark".utf8))
		try second.grant(theirs, bookmark: Data("another".utf8))
		#expect(second.state(of: mine) == .watching)
		#expect(first.state(of: theirs) == .watching)
		let relaunched = FolderGrants(file: file)
		#expect(relaunched.state(of: mine) == .watching && relaunched.state(of: theirs) == .watching)
	}

	@Test func aMacWithTheSameNameIsStillAnotherMac() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let root = scratch.appending(path: "Twin", directoryHint: .isDirectory)
		let twin = CoreBudgetLibrary(
			workingCopies: root.appending(path: "WorkingCopies", directoryHint: .isDirectory), files: otherFiles, device: "Test Mac",
			clock: clock.save, grants: FolderGrants(file: root.appending(path: "FolderGrants.json")), watching: otherWatching,
			leaseClock: leaseClock.lease
		)
		try await twin.grantFolder(documents, for: file)
		let session = try await library.open(document: file)
		await #expect(throws: DocumentError.leasedElsewhere(device: "Test Mac", since: leaseClock.now)) {
			_ = try await twin.open(document: file)
		}
		await session.close()
		await (try await twin.open(document: file)).close()
	}

	// MARK: Fix round 1, in real journeys

	@Test func twoWindowsGrantingAtTheSameMomentLoseNothing() throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = scratch.appending(path: "FolderGrants.json")
		let windows = [FolderGrants(file: file), FolderGrants(file: file)]
		let folders = (0..<80).map { scratch.appending(path: "Folder \($0)", directoryHint: .isDirectory) }
		DispatchQueue.concurrentPerform(iterations: folders.count) { index in
			try? windows[index % 2].grant(folders[index], bookmark: Data("bookmark \(index)".utf8))
		}
		let relaunched = FolderGrants(file: file)
		#expect(folders.allSatisfy { relaunched.state(of: $0) == .watching }, "every window's folder is kept")
	}

	@Test func whenTwoMacsWithOneNameBothHaveTheFileOpenNeitherRemovesTheOthersLease() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let root = scratch.appending(path: "Twin", directoryHint: .isDirectory)
		let twin = CoreBudgetLibrary(
			workingCopies: root.appending(path: "WorkingCopies", directoryHint: .isDirectory), files: otherFiles, device: "Test Mac",
			clock: clock.save, grants: FolderGrants(file: root.appending(path: "FolderGrants.json")), watching: otherWatching,
			leaseClock: leaseClock.lease
		)
		try await twin.grantFolder(documents, for: file)
		let mine = try await library.open(document: file)
		let myLease = try lease(of: file)
		let theirs = try await twin.open(document: file, mode: .anyway)
		let twinLease = try lease(of: file)
		#expect(twinLease.device == myLease.device && twinLease.deviceID != myLease.deviceID)

		await mine.close()
		#expect(try lease(of: file) == twinLease, "the twin still has it open")
		await theirs.close()
		#expect(!FileManager.default.fileExists(atPath: Lease.url(for: file).path(percentEncoded: false)))
	}

	@Test func aMacsDeviceIDIsMadeOnceAndEveryWindowStartingAtOnceAgreesOnIt() throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let folder = scratch.appending(path: "Fresh Mac", directoryHint: .isDirectory)
		let ids = Locked<[String]>([])
		DispatchQueue.concurrentPerform(iterations: 16) { _ in
			let id = DeviceID.stored(in: folder)
			ids.update { $0.append(id) }
		}
		#expect(Set(ids.value).count == 1)
		#expect(DeviceID.stored(in: folder) == ids.value.first, "the same after a relaunch")
		#expect(DeviceID.stored(in: scratch.appending(path: "Another Mac", directoryHint: .isDirectory)) != ids.value.first)
		#expect(try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)) == ["DeviceID"], "no temporary files left")
	}

	@MainActor
	@Test func aCopyDeletedAfterTheSheetShowedItCanOnlyBeAnsweredByKeepingThisMacs() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let original = document("Household")
		await (try await library.createBudget(Self.household, saveAs: original)).close()
		let copy = try await otherMacsCopy(of: original, named: "Household 2")
		let panels = ScratchPanels(folder: documents)
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: panels)
		await model.openDocument(copy)
		#expect(model.conflict?.other.isReadable == true, "the sheet read the copy")
		try FileManager.default.removeItem(at: copy)

		await model.keep(.other)
		#expect(model.alert != nil, "the window says the other version is gone")
		#expect(model.conflict != nil)
		#expect(bindings.map(\.stopped) != [nil])

		await model.keep(.thisMac)
		#expect(model.conflict == nil)
		#expect(bindings.map(\.stopped) == [nil])
		#expect(try setAsideVersions().isEmpty, "there was nothing to set aside")
		let session = try #require(model.session)
		try await add("Holiday", to: session)
		guard case .saved = await saved(session) else {
			Issue.record("saving goes on")
			return
		}
		await model.closeBudget()
		let kept = try await accounts(in: original)
		#expect(kept.contains("Holiday") && !kept.contains("From the other Mac"), "this Mac's version, saved where it always was")
	}

	@MainActor
	@Test(arguments: [ConflictSide.other, .thisMac])
	func keepingEitherVersionKeepsThisMacsSettings(side: ConflictSide) async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let original = document("Household")
		await (try await library.createBudget(Self.household, saveAs: original)).close()
		let settings = InMemoryBudgetSettings()
		let model = WorkspaceModel(library: library, localSettings: settings, format: MoneyFormat(), panels: ScratchPanels(folder: documents))
		await model.openDocument(original)
		let packet = StatementPacket(pages: [PacketPage(content: .custom(title: "Plan", text: "Paint the fence"))])
		settings.mark("g", for: try #require(model.overview?.document))
		settings.setStatementPacket(packet, for: try #require(model.overview?.document), year: 2031)
		await model.closeBudget()
		let copy = try await otherMacsCopy(of: original, named: "Household 2")

		await model.openDocument(copy)
		try #require(model.conflict != nil)
		#expect(model.pins == [.goal(id: "g")], "shown while the person chooses")
		await model.keep(side)

		#expect(model.alert == nil && model.conflict == nil, "\(String(describing: model.alert))")
		let kept = try #require(model.overview?.document)
		#expect(settings.mark(for: kept) == "g" && model.pins == [.goal(id: "g")], "kept at \(kept.lastPathComponent)")
		#expect(model.statementPacket(year: 2031)?.pages.map(\.content) == packet.pages.map(\.content))
		#expect(settings.pins(for: kept).isEmpty && settings.statementPackets(for: kept).isEmpty, "moved into the version that was kept")
		#expect(try await accounts(try #require(model.session)).contains("From the other Mac") == (side == .other))
		await model.closeBudget()
	}

	/// They went into this Mac's version as it opened, and that's the one set aside.
	@MainActor
	@Test(arguments: ["", "quit during it", "found by the closing save", "found by the closing save, closed twice"]) func keepingTheOtherVersionStillMovesInWhatThisMacKept(conflict: String) async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		let theirs = try await otherMacsSave(from: try Data(contentsOf: file))
		let settings = InMemoryBudgetSettings()
		settings.setPins([.goal(id: "g"), .goal(id: "off")], for: file)
		var packet = StatementPacket.standard()
		packet.setNote("Old words", for: .balanceSheet)
		settings.setStatementPacket(packet, for: file, year: 2031)
		var model = WorkspaceModel(library: library, localSettings: settings, format: MoneyFormat(), panels: ScratchPanels(folder: documents))
		await model.openDocument(file)
		#expect(settings.pins(for: file).isEmpty && model.pins.count == 2)
		model.togglePin(.goal(id: "off"))
		let sheet = StatementPacketModel(workspace: model, year: 2031, first: "2031-01-01", last: "2031-12-31", periodTitle: "2031")
		sheet.packet.setNote("New words", for: .balanceSheet)
		await sheet.finish()
		try theirs.write(to: file)
		let foundAsItCloses = conflict.hasPrefix("found")
		if foundAsItCloses {
			sheet.packet.setNote("Last words", for: .cashFlow)
			await sheet.finish()
			try #require(model.conflict == nil)
		} else {
			_ = await saved(try #require(model.session))
			await model.refresh()
			try #require(model.conflict != nil)
		}

		if !conflict.isEmpty {
			for words in ["Newer words", "New words"] {
				let window = Task { [model] in if conflict.hasSuffix("twice") { await model.closeWindow() } }
				await Task.yield()
				await model.closeBudget()
				await window.value
				model = WorkspaceModel(library: library, localSettings: settings, format: MoneyFormat(), panels: ScratchPanels(folder: documents))
				await model.openDocument(file)
				try #require(model.conflict != nil)
				let sheet = StatementPacketModel(workspace: model, year: 2031, first: "2031-01-01", last: "2031-12-31", periodTitle: "2031")
				sheet.packet.setNote(words, for: .balanceSheet)
				await sheet.finish()
				#expect(model.statementPacket(year: 2031)?.note(.balanceSheet) == words && model.pins == [.goal(id: "g")])
			}
		}

		await model.keep(.other)
		#expect(model.alert == nil && model.pins == [.goal(id: "g")])
		let session = try #require(model.session)
		#expect(try await accounts(session).contains("From the other Mac"))
		let kept = try await session.packetsAndPins()
		#expect(kept.pins == [.goal(id: "g")] && kept.packets[2031]?.note(.balanceSheet) == "New words")
		#expect(kept.packets[2031]?.note(.cashFlow) == (foundAsItCloses ? "Last words" : ""))
		await model.closeBudget()
	}

	/// The move was saved, and then a version from before it took the file's place.
	@MainActor
	@Test(arguments: ["while it's closed", "while it's open", "after a reload", "after a reload, while it's closed"])
	func anOlderVersionKeptInPlaceOfTheMoveGetsWhatThisMacMoved(replaced: String) async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let thirdMac = Self.mac("Third Mac", in: scratch, files: otherFiles, watching: otherWatching, clock: clock, leaseClock: leaseClock)
		let theirs = try await save(from: try Data(contentsOf: file), on: thirdMac, adding: "From the third Mac")
		let settings = InMemoryBudgetSettings()
		settings.setPins([.goal(id: "g"), .goal(id: "off")], for: file)
		var packet = StatementPacket.standard()
		packet.setNote("The boat isn't counted.", for: .balanceSheet)
		settings.setStatementPacket(packet, for: file, year: 2031)
		var model = WorkspaceModel(library: library, localSettings: settings, format: MoneyFormat(), panels: ScratchPanels(folder: documents))
		await model.openDocument(file)
		_ = await saved(try #require(model.session))
		#expect(settings.packetsAndPins(for: file).isEmpty)
		if replaced.hasPrefix("after a reload") {
			try await save(from: try Data(contentsOf: file), on: otherMac, adding: "Before that").write(to: file)
			let first = try #require(model.session)
			watching.send(.changed(file))
			try await watch(first).idle()
			await model.refresh()
			await model.reloadSettled()
			try #require(model.session !== first && model.conflict == nil)
		}
		model.togglePin(.goal(id: "off"))
		await model.finishKeptWrites()
		_ = await saved(try #require(model.session))
		if replaced.hasSuffix("closed") {
			await model.closeBudget()
			try theirs.write(to: file)
			model = WorkspaceModel(library: library, localSettings: settings, format: MoneyFormat(), panels: ScratchPanels(folder: documents))
			await model.openDocument(file)
		} else {
			try theirs.write(to: file)
			watching.send(.changed(file))
			try await watch(try #require(model.session)).idle()
			await model.refresh()
		}
		try #require(model.conflict != nil)

		await model.keep(.other)
		#expect(model.alert == nil && model.pins == [.goal(id: "g")] && model.statementPacket(year: 2031) == packet)
		let session = try #require(model.session)
		#expect(try await accounts(session).contains("From the third Mac"))
		#expect(try await session.packetsAndPins() == PacketsAndPins(packets: [2031: packet], pins: [.goal(id: "g")]))
		await model.closeBudget()
	}

	/// Another Mac moved the same ones first, so there was nothing left to move. An older version can still replace the file.
	@MainActor
	@Test func anOlderVersionKeptGetsWhatTheFileAlreadyHad() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let older = try await otherMacsSave(from: try Data(contentsOf: file))
		let first = try await library.open(document: file)
		try await first.perform(.setPins(pins: [Pin.goal(id: "g").rawValue]))
		await first.close()
		let settings = InMemoryBudgetSettings()
		settings.setPins([.goal(id: "g")], for: file)
		let model = WorkspaceModel(library: library, localSettings: settings, format: MoneyFormat(), panels: ScratchPanels(folder: documents))
		await model.openDocument(file)
		#expect(settings.packetsAndPins(for: file).isEmpty)
		try older.write(to: file)
		watching.send(.changed(file))
		try await add("From this Mac", to: try #require(model.session))
		_ = await saved(try #require(model.session))
		await model.refresh()
		try #require(model.conflict != nil)

		await model.keep(.other)
		#expect(model.alert == nil && model.pins == [.goal(id: "g")])
		await model.closeBudget()
	}

	/// A save being written when the packets moved can stop in a conflict and never land.
	@Test func aSaveThatNeverLandedDoesntMakeEverySaveLookNewerThanTheMove() {
		func conflict(other: [String]) -> DocumentConflict {
			DocumentConflict(
				name: "Household", thisMac: ConflictVersion(side: .thisMac, device: "This Mac", fileName: nil, savedAt: nil, transactions: 1),
				other: ConflictVersion(side: .other, device: "Other Mac", fileName: "Household.veritas", savedAt: nil, transactions: 1), folder: documents, setAsideName: "Household 2", watchesFolder: true,
				generations: ["d", "c", "b", "a"], otherGenerations: other
			)
		}
		#expect(!conflict(other: ["x", "b", "a"]).otherHasSaves(after: ["dropped", "c"]), "it branched before the move")
		#expect(conflict(other: ["x", "d", "c"]).otherHasSaves(after: ["dropped", "c"]))
		#expect(!conflict(other: ["x", "c", "b"]).otherHasSaves(after: ["d", "c"]), "the one being written landed, and the other branched before it")
		#expect(!conflict(other: ["x", "d"]).otherHasSaves(after: []))
	}

	/// The other Mac had the move, so what its version lacks was deleted there.
	@MainActor
	@Test(arguments: ["while it's open", "while it's closed", "found by the closing save"])
	func whatTheOtherMacDeletedAfterTheMoveStaysDeletedWhenItsVersionIsKept(replaced: String) async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let thirdMac = Self.mac("Third Mac", in: scratch, files: otherFiles, watching: otherWatching, clock: clock, leaseClock: leaseClock)
		let older = try await save(from: try Data(contentsOf: file), on: thirdMac, adding: "From the third Mac")
		let settings = InMemoryBudgetSettings()
		settings.setPins([.goal(id: "g"), .goal(id: "off")], for: file)
		var model = WorkspaceModel(library: library, localSettings: settings, format: MoneyFormat(), panels: ScratchPanels(folder: documents))
		await model.openDocument(file)
		_ = await saved(try #require(model.session))
		let elsewhere = scratch.appending(path: "Household.veritas")
		try FileManager.default.copyItem(at: file, to: elsewhere)
		let other = try await otherMac.open(document: elsewhere)
		try await other.perform(.setPins(pins: [Pin.goal(id: "g").rawValue]))
		await other.close()
		try await add("From this Mac", to: try #require(model.session))
		_ = await saved(try #require(model.session))
		if replaced == "while it's closed" { await model.closeBudget() }
		try Data(contentsOf: elsewhere).write(to: file)
		if replaced == "found by the closing save" {
			try await add("Just before closing", to: try #require(model.session))
			try #require(model.conflict == nil)
			await model.closeBudget()
		}
		if model.session == nil {
			model = WorkspaceModel(library: library, localSettings: settings, format: MoneyFormat(), panels: ScratchPanels(folder: documents))
			await model.openDocument(file)
		} else {
			watching.send(.changed(file))
			try await watch(try #require(model.session)).idle()
			await model.refresh()
		}
		try #require(model.conflict != nil)
		await model.keep(.other)
		#expect(model.pins == [.goal(id: "g")] && settings.packetsAndPins(for: file).isEmpty)

		try older.write(to: file)
		watching.send(.changed(file))
		try await add("From this Mac again", to: try #require(model.session))
		_ = await saved(try #require(model.session))
		await model.refresh()
		try #require(model.conflict != nil)
		await model.keep(.other)
		#expect(model.pins == [.goal(id: "g")], "a version from before the move, kept later, still gets what's left of it")
		await model.closeBudget()
	}

	@Test func whenTheBudgetsOwnFileIsDeletedDuringAConflictKeepingThisMacsLosesNothing() async throws {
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
		try FileManager.default.removeItem(at: file)

		_ = try await library.resolveConflict(in: session, keeping: .thisMac, setAsideAt: nil)
		#expect(try await session.overview().documentNotice == nil)
		try await add("Holiday", to: session)
		guard case .saved = await saved(session) else {
			Issue.record("saving goes on")
			return
		}
		await session.close()
		let kept = try await accounts(in: file)
		#expect(kept.contains("From this Mac") && kept.contains("Holiday"), "this Mac's version, written again where it was")
	}

	@MainActor
	@Test func whenTheBudgetsFolderIsGoneDuringAConflictASavePanelAsksWhereItGoes() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let trip = documents.appending(path: "Trip", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: trip, withIntermediateDirectories: true)
		let file = trip.appending(path: "Household.veritas")
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		let theirs = try await otherMacsSave(from: try Data(contentsOf: file))
		let mine = try await library.open(document: file)
		try await add("From this Mac", to: mine)
		await mine.close()
		try theirs.write(to: file)
		let panels = ScratchPanels(folder: documents)
		let settings = InMemoryBudgetSettings()
		let model = WorkspaceModel(library: library, localSettings: settings, format: MoneyFormat(), panels: panels)
		await model.openDocument(file)
		settings.mark("g", for: try #require(model.overview?.document))
		#expect(model.conflict != nil)
		try FileManager.default.removeItem(at: trip)

		panels.declinesSaveElsewhere = true
		await model.keep(.thisMac)
		#expect(model.conflict == nil)
		#expect(panels.saveElsewhereAsked == ["Household.veritas"], "the save panel opens at once")
		let notice = model.overview?.documentNotice
		#expect(notice == .missing(name: "Household"), "the window says where things stand, in its own words")
		#expect(notice?.message.contains("os error") == false)

		// The person picks a file that's there and agrees to replace it.
		let moved = document("Old household")
		await (try await library.createBudget(Self.household, saveAs: moved)).close()
		panels.declinesSaveElsewhere = false
		panels.savesElsewhereAt = moved
		try await library.grantFolder(documents, for: moved)
		#expect(model.folderWatchState == .notWatching)
		await model.saveElsewhere()
		#expect(model.overview?.documentNotice == nil)
		#expect(model.folderWatchState == .watching, "the menu item reads the folder the budget is in now")
		#expect(model.alert == nil)
		#expect(settings.mark(for: try #require(model.overview?.document)) == "g" && model.pins == [.goal(id: "g")], "it's the same budget, so its settings go with it")
		try await add("Holiday", to: try #require(model.session))
		await model.closeBudget()
		#expect(bindings.allSatisfy { $0.closedCleanly })
		let kept = try await accounts(in: moved)
		#expect(kept.contains("From this Mac") && kept.contains("Holiday"), "this Mac's version, where the person chose")
	}

	@Test func aCopyThatCantBeReadIsLeftAloneAndOnlyThisMacsVersionCanBeKept() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let original = document("Household")
		await (try await library.createBudget(Self.household, saveAs: original)).close()
		let copy = try await otherMacsCopy(of: original, named: "Household 2")
		let session = try await library.open(document: copy)
		#expect(bindings.first?.stopped != nil)
		let damaged = Data(try Data(contentsOf: copy).prefix(512))
		try damaged.write(to: copy)

		await #expect(throws: DocumentError.io(DocumentWords.otherVersionUnreadable("Household 2.veritas"))) {
			_ = try await library.resolveConflict(in: session, keeping: .other, setAsideAt: nil)
		}
		_ = try await library.resolveConflict(in: session, keeping: .thisMac, setAsideAt: nil)
		#expect(bindings.map(\.stopped) == [nil])
		#expect(try Data(contentsOf: copy) == damaged, "the copy is left where it was, untouched")
		#expect(files.trashed.isEmpty)
		try await add("Holiday", to: session)
		guard case .saved = await saved(session) else {
			Issue.record("saving goes on")
			return
		}
		await session.close()
	}

	@MainActor
	@Test func aCopyDamagedAfterTheSheetReadItIsLeftAloneWhenKeepingThisMacs() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let original = document("Household")
		await (try await library.createBudget(Self.household, saveAs: original)).close()
		let copy = try await otherMacsCopy(of: original, named: "Household 2")
		let panels = ScratchPanels(folder: documents)
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: panels)
		await model.openDocument(copy)
		#expect(model.conflict?.other.isReadable == true, "the sheet read the copy")
		let damaged = Data(try Data(contentsOf: copy).prefix(512))
		try damaged.write(to: copy)

		await model.keep(.thisMac)
		#expect(model.alert == nil)
		#expect(model.conflict == nil)
		#expect(bindings.map(\.stopped) == [nil])
		#expect(try setAsideVersions().isEmpty, "nothing readable to set aside")
		#expect(try Data(contentsOf: copy) == damaged)
		await model.closeBudget()
	}

	// MARK: Fix round 2, in real journeys

	@MainActor
	@Test func aReloadFromAnotherMacsSaveNeverClosesASheetThePersonIsTypingIn() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: ScratchPanels(folder: documents))
		await model.openDocument(file)
		let session = try #require(model.session)
		model.sheet = .addTransaction
		let other = try await otherMac.open(document: file)
		try await add("From the other Mac", to: other)
		await other.close()

		watching.send(.changed(file))
		try await watch(session).idle()
		await model.refresh()
		await model.reloadSettled()
		#expect(model.phase == .open)
		#expect(model.sheet == .addTransaction, "closing the sheet is how Add says it's done, so the half-typed transaction would look added")
		await model.closeBudget()
	}

	@MainActor
	@Test func anEditCommittedFromASheetWhileTheReloadWaitsStopsAndShowsTheConflict() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: ScratchPanels(folder: documents))
		await model.openDocument(file)
		let session = try #require(model.session)
		model.sheet = .addTransaction
		let other = try await otherMac.open(document: file)
		try await add("From the other Mac", to: other)
		await other.close()
		let theirs = try Data(contentsOf: file)
		watching.send(.changed(file))
		try await watch(session).idle()
		await model.refresh()
		await model.reloadSettled()
		#expect(model.sheet == .addTransaction, "the reload waits")

		try await add("Typed in the sheet", to: session)
		model.sheet = nil
		await model.editingEnded()
		await model.reloadSettled()
		#expect(model.session === session, "no reload over the edit")
		_ = await saved(session)
		await model.refresh()
		#expect(model.conflict != nil, "the save after the edit met the other Mac's and stopped")
		#expect(try await accounts(session).contains("Typed in the sheet"))
		#expect(try Data(contentsOf: file) == theirs, "the other Mac's save is untouched")
		await model.closeBudget()
		#expect(bindings.map(\.closedCleanly) == [false], "the edit waits in this Mac's working copy for the choice")
	}

	@MainActor
	@Test func keepingThisMacsVersionAfterAHeldReloadClosesTheConflictSheet() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: ScratchPanels(folder: documents))
		await model.openDocument(file)
		let session = try #require(model.session)
		model.sheet = .addTransaction
		let other = try await otherMac.open(document: file)
		try await add("From the other Mac", to: other)
		await other.close()
		watching.send(.changed(file))
		try await watch(session).idle()
		await model.refresh()
		await model.reloadSettled()
		try await add("Typed in the sheet", to: session)
		model.sheet = nil
		await model.editingEnded()
		_ = await saved(session)
		await model.refresh()
		#expect(model.conflict != nil)

		// The conflict sheet is itself a sheet on the window.
		model.isEditingElsewhere = { model.conflict != nil }
		await model.keep(.thisMac)
		#expect(model.alert == nil)
		#expect(model.conflict == nil, "the choice closes the conflict sheet")
		model.isEditingElsewhere = { false }
		await model.refresh()
		await model.reloadSettled()
		#expect(model.session === session, "no second reload over this Mac's version")
		let names = try await accounts(session)
		#expect(names.contains("Typed in the sheet") && !names.contains("From the other Mac"))
		await model.closeBudget()
	}

	/// A card's form is a dialog over the page and no sheet of the window's.
	@MainActor
	@Test func aReloadHeldForADialogRunsOnceItCloses() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: ScratchPanels(folder: documents))
		await model.openDocument(file)
		let session = try #require(model.session)
		model.isTakeoverShown = true
		let other = try await otherMac.open(document: file)
		try await add("From the other Mac", to: other)
		await other.close()
		watching.send(.changed(file))
		try await watch(session).idle()
		await model.refresh()
		await model.reloadSettled()
		#expect(model.session === session && model.overview?.reloadNeeded == true)

		model.isTakeoverShown = false
		for _ in 0..<3_000 where model.session === session || model.phase != .open { try await Task.sleep(for: .milliseconds(10)) }
		await model.reloadSettled()
		let reloaded = try #require(model.session)
		#expect(reloaded !== session)
		#expect(try await accounts(reloaded).contains("From the other Mac"))
		await model.closeBudget()
	}

	/// A window that never checks its budget by itself. With `observeNotices {}` on its session as well, it
	/// learns of the other Mac's change in the refresh a test asks for, not in one the change starts first.
	@MainActor
	private func refreshingOnlyWhenAsked() -> WorkspaceModel {
		WorkspaceModel(
			library: library, format: MoneyFormat(),
			maintenanceInterval: .seconds(3600), checkingInterval: .seconds(3600), panels: ScratchPanels(folder: documents)
		)
	}

	enum Holding: CaseIterable, Sendable {
		case dialog, packetSheet
	}

	/// What held it closes after the refresh has looked for it, just before the window learns there's something to load.
	@MainActor
	@Test(arguments: Holding.allCases)
	func aReloadHeldForSomethingThatClosesDuringTheRefreshStillRuns(holding: Holding) async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let model = refreshingOnlyWhenAsked()
		await model.openDocument(file)
		let session = try #require(model.session)
		await session.observeNotices {}
		await model.refresh()
		let hold: @MainActor @Sendable (Bool) -> Void = { holds in
			switch holding {
			case .dialog: model.isTakeoverShown = holds
			case .packetSheet: model.isPacketSheetOpen = holds
			}
		}
		hold(true)
		let other = try await otherMac.open(document: file)
		try await add("From the other Mac", to: other)
		await other.close()
		watching.send(.changed(file))
		try await watch(session).idle()
		try #require(model.session === session && model.overview?.reloadNeeded == false)
		let change = try #require((session as? CoreBudgetSession)?.document?.reload)
		var closedWithAChangeToLoad = false
		withObservationTracking { _ = model.overview } onChange: {
			MainActor.assumeIsolated {
				closedWithAChangeToLoad = change.value
				hold(false)
				if holding == .packetSheet { Task { await model.editingEnded() } }
			}
		}

		await model.refresh()

		#expect(closedWithAChangeToLoad, "it closed during this refresh, which had found the change")
		#expect(!model.holdsReload)
		await model.reloadSettled()
		let reloaded = try #require(model.session)
		#expect(reloaded !== session, "the other Mac's change shows without anything else happening")
		#expect(try await accounts(reloaded).contains("From the other Mac"))
		await model.closeBudget()
	}

	@MainActor
	@Test func aReloadHeldForASheetRunsOnceItClosesWithNothingTyped() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let model = refreshingOnlyWhenAsked()
		await model.openDocument(file)
		let session = try #require(model.session)
		await session.observeNotices {}
		await model.refresh()
		model.sheet = .addTransaction
		let other = try await otherMac.open(document: file)
		try await add("From the other Mac", to: other)
		await other.close()
		watching.send(.changed(file))
		try await watch(session).idle()
		#expect(model.overview?.reloadNeeded == false)
		await model.refresh()
		await model.reloadSettled()
		#expect(model.overview?.reloadNeeded == true, "a held reload still leaves the window current")

		model.sheet = nil
		await model.editingEnded()
		await model.reloadSettled()
		let reloaded = try #require(model.session)
		#expect(reloaded !== session)
		#expect(try await accounts(reloaded).contains("From the other Mac"))
		await model.closeBudget()
	}

	/// This Mac's library as it is after quitting and launching again.
	private func relaunched() -> CoreBudgetLibrary {
		Self.mac("Test Mac", in: scratch, files: files, watching: watching, clock: clock, leaseClock: leaseClock)
	}

	@Test func aBudgetFileRewrittenAfterItWasDeletedMidConflictOpensCleanAfterRelaunch() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		let theirs = try await otherMacsSave(from: try Data(contentsOf: file))
		let mine = try await library.open(document: file)
		try await add("From this Mac", to: mine)
		await mine.close()
		try theirs.write(to: file)
		let session = try await library.open(document: file)
		try FileManager.default.removeItem(at: file)
		_ = try await library.resolveConflict(in: session, keeping: .thisMac, setAsideAt: nil)
		try await add("Holiday", to: session)
		await session.close()

		let again = relaunched()
		await again.recoverUnsavedWork()
		let reopened = try await again.open(document: file)
		let overview = try await reopened.overview()
		#expect(overview.conflict == nil && overview.documentNotice == nil)
		#expect(Set(overview.accounts.map(\.name)).isSuperset(of: ["From this Mac", "Holiday"]))
		await reopened.close()
		#expect(bindings.count == 1 && bindings.allSatisfy { $0.closedCleanly && $0.stopped == nil })
	}

	@MainActor
	@Test func aBudgetSavedElsewhereAfterItsFolderWentOpensThereAfterRelaunch() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let trip = documents.appending(path: "Trip", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: trip, withIntermediateDirectories: true)
		let file = trip.appending(path: "Household.veritas")
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		let theirs = try await otherMacsSave(from: try Data(contentsOf: file))
		let mine = try await library.open(document: file)
		try await add("From this Mac", to: mine)
		await mine.close()
		try theirs.write(to: file)
		let panels = ScratchPanels(folder: documents)
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: panels)
		await model.openDocument(file)
		try FileManager.default.removeItem(at: trip)
		let chosen = document("Household, moved")
		panels.savesElsewhereAt = chosen
		await model.keep(.thisMac)
		#expect(model.overview?.documentNotice == nil)
		try await add("Holiday", to: try #require(model.session))
		await model.closeBudget()

		let again = relaunched()
		await again.recoverUnsavedWork()
		let reopened = try await again.open(document: chosen)
		let overview = try await reopened.overview()
		#expect(overview.conflict == nil && overview.documentNotice == nil)
		#expect(Set(overview.accounts.map(\.name)).isSuperset(of: ["From this Mac", "Holiday"]))
		await reopened.close()
		#expect(!FileManager.default.fileExists(atPath: trip.path(percentEncoded: false)), "the gone folder isn't made again")
	}

	@MainActor
	@Test func decliningToSaveElsewhereKeepsTheWorkForTheNextOpen() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let trip = documents.appending(path: "Trip", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: trip, withIntermediateDirectories: true)
		let file = trip.appending(path: "Household.veritas")
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		let theirs = try await otherMacsSave(from: try Data(contentsOf: file))
		let mine = try await library.open(document: file)
		try await add("From this Mac", to: mine)
		await mine.close()
		try theirs.write(to: file)
		let panels = ScratchPanels(folder: documents)
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: panels)
		await model.openDocument(file)
		try FileManager.default.removeItem(at: trip)
		panels.declinesSaveElsewhere = true
		await model.keep(.thisMac)
		await model.closeBudget()
		#expect(bindings.map(\.closedCleanly) == [false], "the working copy still holds work no file has")
	}

	/// A conflict between this Mac's working copy and "Household 2", edited
	/// on the other Mac and then damaged by `damage`.
	private func conflictWithDamagedCopy(_ damage: (Data) -> Data) async throws -> (session: any BudgetSession, copy: URL, damaged: Data) {
		let original = document("Household")
		await (try await library.createBudget(Self.household, saveAs: original)).close()
		let copy = try await otherMacsCopy(of: original, named: "Household 2")
		let session = try await library.open(document: copy)
		#expect(bindings.first?.stopped != nil)
		let damaged = damage(try Data(contentsOf: copy))
		try damaged.write(to: copy)
		return (session, copy, damaged)
	}

	@Test func aZeroByteCopyIsLeftAloneAndOnlyThisMacsVersionCanBeKept() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let (session, copy, damaged) = try await conflictWithDamagedCopy { _ in Data() }
		await #expect(throws: (any Error).self) {
			_ = try await library.resolveConflict(in: session, keeping: .other, setAsideAt: nil)
		}
		_ = try await library.resolveConflict(in: session, keeping: .thisMac, setAsideAt: nil)
		#expect(bindings.map(\.stopped) == [nil])
		#expect(try Data(contentsOf: copy) == damaged && files.trashed.isEmpty)
		try await add("Holiday", to: session)
		guard case .saved = await saved(session) else {
			Issue.record("saving goes on")
			return
		}
		await session.close()
	}

	@Test func aCopyCutShortPastItsFirstPagesIsLeftAloneAndOnlyThisMacsVersionCanBeKept() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let (session, copy, damaged) = try await conflictWithDamagedCopy { $0.prefix($0.count / 2) }
		await #expect(throws: (any Error).self) {
			_ = try await library.resolveConflict(in: session, keeping: .other, setAsideAt: nil)
		}
		_ = try await library.resolveConflict(in: session, keeping: .thisMac, setAsideAt: nil)
		#expect(bindings.map(\.stopped) == [nil], "a half-synced copy never leaves the budget unable to save")
		#expect(try Data(contentsOf: copy) == damaged && files.trashed.isEmpty)
		try await add("Holiday", to: session)
		guard case .saved = await saved(session) else {
			Issue.record("saving goes on")
			return
		}
		await session.close()
	}

	@Test(.timeLimit(.minutes(3)))
	func manyWindowsEditingSavingAndClosingAtOnceKeepEveryAcceptedEditAndNoRefusedOne() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let budgets = (0..<8).map { document("Budget \($0)") }
		for file in budgets {
			await (try await library.createBudget(Self.household, saveAs: file)).close()
		}
		let accepted = Locked<[String: Set<String>]>([:])
		for round in 0..<3 {
			try await withThrowingTaskGroup(of: Void.self) { group in
				for (index, file) in budgets.enumerated() {
					group.addTask {
						let session = try await self.library.open(document: file)
						let editing = Task {
							for edit in 0..<30 {
								let name = "Budget \(index) round \(round) edit \(edit)"
								do {
									try await self.add(name, to: session)
								} catch {
									return
								}
								accepted.update { $0[file.lastPathComponent, default: []].insert(name) }
								if edit % 4 == 3 { _ = await self.saved(session) }
							}
						}
						let looking = try await self.library.open(document: file)
						_ = try await looking.overview()
						while (accepted.value[file.lastPathComponent]?.filter { $0.contains("round \(round) ") }.count ?? 0) < 3 {
							await Task.yield()
						}
						await session.close()
						await looking.close()
						await editing.value
					}
				}
				try await group.waitForAll()
			}
		}
		for file in budgets {
			let onDisk = Set(try await accounts(in: file)).subtracting(["Checking"])
			#expect(onDisk == accepted.value[file.lastPathComponent] ?? [], "\(file.lastPathComponent): every accepted edit, and nothing refused")
		}
		#expect(bindings.count == budgets.count && bindings.allSatisfy(\.closedCleanly))
	}

	// MARK: #228's and #229's follow-ups

	/// A budget in `Trip`, kept as this Mac's version after a conflict with
	/// its other version set aside in `Trip`, which then goes, so the next
	/// save asks where the budget goes.
	@MainActor
	private func budgetWhoseFolderWentAfterAChoice() async throws -> (model: WorkspaceModel, panels: ScratchPanels, setAside: URL, older: URL) {
		let trip = documents.appending(path: "Trip", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: trip, withIntermediateDirectories: true)
		let file = trip.appending(path: "Household.veritas")
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		let older = document("Household copy")
		try FileManager.default.copyItem(at: file, to: older)
		let theirs = try await otherMacsSave(from: try Data(contentsOf: file))
		let mine = try await library.open(document: file)
		try await add("From this Mac", to: mine)
		await mine.close()
		try theirs.write(to: file)
		let panels = ScratchPanels(folder: documents)
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: panels)
		await model.openDocument(file)
		await model.keep(.thisMac)
		let setAside = document("Kept aside")
		try FileManager.default.moveItem(at: trip.appending(path: Self.setAside), to: setAside)
		try FileManager.default.removeItem(at: trip)
		try await add("Holiday", to: try #require(model.session))
		_ = await saved(try #require(model.session))
		await model.refresh()
		#expect(model.overview?.documentNotice == .missing(name: "Household"))
		return (model, panels, setAside, older)
	}

	@MainActor
	@Test func saveAsNeverWritesOverTheVersionSetAsideOrAnOlderCopyOfTheBudget() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let (model, panels, setAside, older) = try await budgetWhoseFolderWentAfterAChoice()
		let setAsideBytes = try Data(contentsOf: setAside)
		let olderBytes = try Data(contentsOf: older)

		for (target, bytes) in [(setAside, setAsideBytes), (older, olderBytes)] {
			panels.savesElsewhereAt = target
			await model.saveElsewhere()
			#expect(model.alert?.message == "\(target.lastPathComponent) holds a version of Household, so we won't save over it. Choose another name.")
			#expect(try Data(contentsOf: target) == bytes, "\(target.lastPathComponent) is untouched")
			#expect(model.overview?.documentNotice == .missing(name: "Household"))
			model.alert = nil
		}

		let chosen = document("Household, moved")
		panels.savesElsewhereAt = chosen
		await model.saveElsewhere()
		#expect(model.alert == nil)
		#expect(model.overview?.documentNotice == nil)
		#expect(Set(try await accounts(in: chosen)).isSuperset(of: ["From this Mac", "Holiday"]))
		#expect(Set(try await accounts(in: setAside)).contains("From the other Mac"), "the other version is still set aside")
		await model.closeBudget()
	}

	@MainActor
	@Test func saveAsNeverWritesOverAFileVeritasCantRead() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let (model, panels, setAside, _) = try await budgetWhoseFolderWentAfterAChoice()
		let halfSynced = Data(try Data(contentsOf: setAside).prefix(200))

		let there = document("Household, synced")
		try halfSynced.write(to: there)
		panels.savesElsewhereAt = there
		await model.saveElsewhere()
		#expect(model.alert?.message == "We can't read Household, synced.veritas, and it may be a version of Household that hasn't finished syncing, so we won't save over it. Choose another name.")
		#expect(try Data(contentsOf: there) == halfSynced)
		#expect(model.overview?.documentNotice == .missing(name: "Household"))
		model.alert = nil

		let arriving = document("Household, arriving")
		panels.savesElsewhereAt = arriving
		files.beforeSwap = { [files] in
			files.beforeSwap = nil
			try halfSynced.write(to: arriving)
		}
		await model.saveElsewhere()
		#expect(model.alert?.message == "We can't read Household, arriving.veritas, and it may be a version of Household that hasn't finished syncing, so we won't save over it. Choose another name.")
		#expect(try Data(contentsOf: arriving) == halfSynced)
		#expect(model.overview?.documentNotice == .missing(name: "Household"))
		model.alert = nil

		let chosen = document("Household, kept")
		panels.savesElsewhereAt = chosen
		await model.saveElsewhere()
		#expect(model.alert == nil)
		#expect(Set(try await accounts(in: chosen)).isSuperset(of: ["From this Mac", "Holiday"]))
		await model.closeBudget()
	}

	@MainActor
	@Test func saveAsRefusesAFileThatChangedBetweenTheChoiceAndTheSave() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let (model, panels, setAside, _) = try await budgetWhoseFolderWentAfterAChoice()
		let setAsideBytes = try Data(contentsOf: setAside)

		let empty = document("Household, moved")
		panels.savesElsewhereAt = empty
		files.beforeSwap = { [files] in
			files.beforeSwap = nil
			try setAsideBytes.write(to: empty)
		}
		await model.saveElsewhere()
		#expect(model.alert?.message == "Household, moved.veritas holds a version of Household, so we won't save over it. Choose another name.")
		#expect(try Data(contentsOf: empty) == setAsideBytes, "the version that arrived is untouched")
		#expect(model.overview?.documentNotice == .missing(name: "Household"), "the budget stays where it was")
		model.alert = nil

		let groceries = document("Groceries")
		await (try await library.createBudget(Self.household, saveAs: groceries)).close()
		let lists = document("Lists")
		await (try await library.createBudget(Self.household, saveAs: lists)).close()
		let listsBytes = try Data(contentsOf: lists)
		panels.savesElsewhereAt = groceries
		files.beforeSwap = { [files] in
			files.beforeSwap = nil
			try listsBytes.write(to: groceries)
		}
		await model.saveElsewhere()
		#expect(model.alert?.message == "Groceries.veritas changed while we were saving, so we didn't save over it. Save it again, or choose another name.")
		#expect(try Data(contentsOf: groceries) == listsBytes)
		#expect(model.overview?.documentNotice == .missing(name: "Household"))
		model.alert = nil

		let chosen = document("Household, kept")
		panels.savesElsewhereAt = chosen
		await model.saveElsewhere()
		#expect(model.alert == nil)
		#expect(Set(try await accounts(in: chosen)).isSuperset(of: ["From this Mac", "Holiday"]))
		await model.closeBudget()
	}

	@Test func aFileThatArrivesAfterTheSaveCheckedIsNeverReplaced() async throws {
		// The file was deleted, so the save writes it again where it was; a
		// sync client brings the other Mac's in after the check, before the move.
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		let theirs = try await otherMacsSave(from: try Data(contentsOf: file))
		let session = try await library.open(document: file)
		try FileManager.default.removeItem(at: file)
		files.afterCheck = { [files] in
			files.afterCheck = nil
			try theirs.write(to: file)
		}
		try await add("From this Mac", to: session)

		let outcome = await saved(session)

		#expect(outcome == .stopped(.changedOnDisk(name: "Household")))
		#expect(try Data(contentsOf: file) == theirs, "the file that arrived is never written over")
		await session.close()
	}

	@MainActor
	@Test func afterSaveAsTheLeaseAndTheWatchFollowTheFileToItsNewFolder() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let trip = documents.appending(path: "Trip", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: trip, withIntermediateDirectories: true)
		let file = trip.appending(path: "Household.veritas")
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		try await library.grantFolder(trip, for: file)
		let moved = scratch.appending(path: "Moved", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: moved, withIntermediateDirectories: true)
		let chosen = moved.appending(path: "Household.veritas")
		try await library.grantFolder(moved, for: chosen)
		let panels = ScratchPanels(folder: documents)
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: panels)
		await model.openDocument(file)
		let session = try #require(model.session)
		#expect(try lease(of: file).device == "Test Mac")
		try FileManager.default.removeItem(at: trip)
		try await add("Holiday", to: session)
		_ = await saved(session)
		await model.refresh()
		#expect(model.overview?.documentNotice == .missing(name: "Household"))

		panels.savesElsewhereAt = chosen
		await model.saveElsewhere()
		#expect(model.overview?.documentNotice == nil)
		#expect(try lease(of: chosen).device == "Test Mac", "the lease sits beside the file where it is now")
		#expect(watching.folders.map(\.standardizedFileURL) == [moved.standardizedFileURL])

		let copy = moved.appending(path: "Household (Other Mac's conflicted copy).veritas")
		try FileManager.default.copyItem(at: chosen, to: copy)
		let other = try await otherMac.open(document: copy)
		try await add("From the other Mac", to: other)
		await other.close()
		watching.send(.changed(copy))
		try await watch(session).idle()
		await model.refresh()
		#expect(model.conflict != nil, "the new folder's scan finds the other Mac's copy")
		await model.closeBudget()
		#expect(!FileManager.default.fileExists(atPath: Lease.url(for: chosen).path(percentEncoded: false)))
	}

	@Test func aFileDeletedAndPutBackJustAfterThisMacRewroteItStopsAtOnce() async throws {
		// A sync client that doesn't coordinate deletes the file, then brings
		// the other Mac's in just after this Mac wrote its own where it was.
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		let theirs = try await otherMacsSave(from: try Data(contentsOf: file))
		let session = try await library.open(document: file)
		try FileManager.default.removeItem(at: file)
		files.afterSwap = { [files] in
			files.afterSwap = nil
			try theirs.write(to: file)
		}
		try await add("From this Mac", to: session)

		let outcome = await saved(session)

		#expect(outcome == .stopped(.changedOnDisk(name: "Household")))
		#expect(bindings.map(\.stopped) == [.changedOnDisk])
		let overview = try await session.overview()
		#expect(overview.documentNotice == .changedOnDisk(name: "Household"))
		#expect(overview.conflict?.other.device == "Other Mac")
		#expect(try Data(contentsOf: file) == theirs, "theirs stays where the sync client put it")
		await session.close()
	}

	@Test func aBackupRestoredOverTheOpenFileIsSeenByTheWatchAtOnce() async throws {
		// The person restores an older backup copy over the budget's own file
		// while it's open: the window shows the choice, not only at the next edit.
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let session = try await library.open(document: file)
		try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
		try await session.setBackupFolder(backups)
		#expect(try await session.backUpIfDue(today: "2026-12-14", weekly: false) == .backedUp)
		try await add("After the backup", to: session)
		guard case .saved = await saved(session) else {
			Issue.record("the file moves on past the backup")
			return
		}

		try FileManager.default.removeItem(at: file)
		try FileManager.default.copyItem(at: backupCopy(on: "2026-12-14"), to: file)
		watching.send(.changed(file))
		try await watch(session).idle()

		#expect(bindings.map(\.stopped) == [.changedOnDisk])
		#expect(try await session.overview().conflict != nil)
		await session.close()
	}

	@Test func aBackupStillRunningWhenTheWindowClosesIsRememberedBeforeTheCoreLetsGo() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let session = try await library.open(document: file)
		let core = try #require(session as? CoreBudgetSession)
		try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
		try await session.setBackupFolder(backups)
		let held = Held()
		core.beforeRememberingBackup.set { await held.hold() }
		let store = library.workingCopies
		let atCoreClose = Locked<(stillHeld: Bool, marks: Int)?>(nil)
		core.afterCoreCloses.set {
			atCoreClose.set((await held.isHolding, store.all().first?.backups?.count ?? 0))
		}

		let backup = Task { try await session.backUpIfDue(today: "2026-12-14", weekly: false) }
		await held.untilHolding()
		let closing = Task { await session.close() }
		while !core.gate.isDraining, atCoreClose.value == nil {
			try await Task.sleep(for: .milliseconds(1))
		}
		await held.release()
		#expect(try await backup.value == .backedUp)
		await closing.value

		#expect(atCoreClose.value?.stillHeld == false, "the close waited for the backup")
		#expect(atCoreClose.value?.marks == 1, "and its mark was written while the lock was held")
		let closedCleanly = bindings.map(\.closedCleanly)
		#expect(closedCleanly == [true])
	}
}

/// Holds a hooked step until the test lets it go.
private actor Held {
	private var waiting: CheckedContinuation<Void, Never>?
	private var watcher: CheckedContinuation<Void, Never>?
	private(set) var isHolding = false

	func hold() async {
		isHolding = true
		watcher?.resume()
		watcher = nil
		await withCheckedContinuation { waiting = $0 }
		isHolding = false
	}

	func untilHolding() async {
		guard !isHolding else { return }
		await withCheckedContinuation { watcher = $0 }
	}

	func release() {
		waiting?.resume()
		waiting = nil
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

	/// Waits until `count` sleeps have begun since the clock was made.
	func waitForSleeps(_ count: Int) async {
		await eventually(every: .milliseconds(1)) { lock.withLock { started } >= count }
		let seen = lock.withLock { started }
		if seen < count { Issue.record("waited for \(count) sleeps, saw \(seen)") }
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

/// The other Mac saves again and again while this window refreshes from
/// every direction, so reloads run inside refreshes and the reopen calls
/// refresh() from inside one. A refresh that waited on itself hung here.
/// That wait never ends, so the limit only has to be longer than a crowded Mac needs.
extension DocumentConflictTests {
	@MainActor
	@Test(.serialized, .timeLimit(.minutes(10)), arguments: 1...8)
	func aReloadStormShowsEveryOtherMacSaveAndNeverHangs(seed: UInt64) async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = try await householdInGrantedFolder()
		let model = WorkspaceModel(library: library, format: MoneyFormat(), maintenanceInterval: .milliseconds(3), panels: ScratchPanels(folder: documents), bridgeRoot: nil)
		await model.openDocument(file)
		try #require(model.phase == .open)
		var random = StormRandom(seed: seed)
		var saved: [String] = []
		for round in 0..<6 {
			let other = try await otherMac.open(document: file)
			let name = "Other \(seed)-\(round)"
			try await add(name, to: other)
			await other.close()
			saved.append(name)
			var running: [Task<Void, Never>] = []
			for _ in 0..<12 {
				switch random.next() % 4 {
				case 0: watching.send(.changed(file))
				case 1: running.append(Task { await model.refresh() })
				case 2: running.append(Task { await model.editingEnded() })
				default: await Task.yield()
				}
			}
			for task in running { await task.value }
		}
		watching.send(.changed(file))
		for _ in 0..<20 {
			if let session = model.session { try await watch(session).idle() }
			await model.refresh()
			await model.reloadSettled()
			if Set(saved).isSubset(of: Set(model.overview?.accounts.map(\.name) ?? [])) { break }
			try await Task.sleep(for: .milliseconds(20))
		}
		#expect(model.phase == .open)
		#expect(model.conflict == nil)
		let shown = Set(model.overview?.accounts.map(\.name) ?? [])
		#expect(Set(saved).isSubset(of: shown), "seed \(seed): shown \(shown.sorted())")
		let session = try #require(model.session)
		#expect(try await accounts(session).sorted() == shown.sorted(), "the window shows a fresh read")
		#expect(try await accounts(in: file).sorted() == shown.sorted(), "and that is the file")
		await model.closeBudget()
	}
}

/// The other Mac saves again and again, and while this Mac loads each save
/// the sync service keeps swapping the file in, at no fixed point in the
/// reload. Made mid-swap, the file's bookmark failed as if the file couldn't
/// be opened, and the reload left the window with no budget open.
extension DocumentConflictTests {
	@MainActor
	@Test(.timeLimit(.minutes(3)))
	func aReloadWhileASyncServiceSwapsTheOtherMacsSaveInKeepsTheBudgetOpen() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		defer { files.beforeBookmark = nil }
		let file = try await householdInGrantedFolder()
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: ScratchPanels(folder: documents))
		await model.openDocument(file)
		try #require(model.phase == .open)
		let bookmarks = Locked(0)
		files.beforeBookmark = { url in
			guard DocumentOpening.sameFile(url, file) else { return }
			var made = 0
			bookmarks.update { $0 += 1; made = $0 }
			// The sync service's writes aren't timed to this Mac's reads, so
			// each bookmark lands at a different point in a swap.
			usleep(useconds_t(made * 397 % 5_000))
		}
		for round in 1...8 {
			let session = try #require(model.session)
			let name = "Other \(round)"
			let other = try await otherMac.open(document: file)
			try await add(name, to: other)
			await other.close()
			let sync = SyncDelivery(of: try Data(contentsOf: file), to: file)
			defer { sync.halt() }
			await sync.swapped(atLeast: 1)
			let before = sync.swaps
			watching.send(.changed(file))
			try await watch(session).idle()
			await model.refresh()
			await model.reloadSettled()
			let during = sync.swaps - before
			await sync.stop()
			#expect(model.alert == nil, "round \(round): \(model.alert?.message ?? "")")
			try #require(model.phase == .open, "round \(round): the window has no budget open")
			try #require(model.session !== session, "round \(round): loaded again")
			#expect(during > 0, "round \(round): the reload ran while the file was being swapped in")
			let shown = model.overview?.accounts.map(\.name) ?? []
			#expect(shown.contains(name), "round \(round): shown \(shown)")
		}
		#expect(bookmarks.value >= 8, "every reload made the file's bookmark")
		#expect(model.conflict == nil)
		let shown = try await accounts(try #require(model.session)).sorted()
		#expect(try await accounts(in: file).sorted() == shown, "the window shows the file")
		await model.closeBudget()
	}
}

/// Swaps the same bytes in at `file` inside a coordinated write, over and
/// over until stopped, as a sync service writes a file it is delivering.
private final class SyncDelivery: Sendable {
	private let running = Locked(true)
	private let done = DispatchGroup()
	private let count = Locked(0)

	var swaps: Int { count.value }

	init(of bytes: Data, to file: URL) {
		let (running, done, count) = (running, done, count)
		done.enter()
		Thread {
			defer { done.leave() }
			let files = SystemDocumentFiles()
			while running.value {
				guard let temp = try? files.replacementDirectory(for: file) else { return }
				let incoming = temp.appending(path: file.lastPathComponent)
				if (try? bytes.write(to: incoming)) != nil, (try? files.replace(file, with: incoming) { _, _ in }) != nil {
					count.update { $0 += 1 }
				}
				try? FileManager.default.removeItem(at: temp)
			}
		}.start()
	}

	func swapped(atLeast swaps: Int) async {
		await eventually(every: .milliseconds(1)) { self.swaps >= swaps }
	}

	func halt() {
		running.set(false)
	}

	func stop() async {
		halt()
		await withCheckedContinuation { wake in done.notify(queue: .global()) { wake.resume() } }
	}
}

/// splitmix64, so each seed replays the same storm.
private struct StormRandom {
	private var state: UInt64
	init(seed: UInt64) { state = seed }
	mutating func next() -> UInt64 {
		state &+= 0x9E37_79B9_7F4A_7C15
		var z = state
		z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
		z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
		return z ^ (z >> 31)
	}
}
