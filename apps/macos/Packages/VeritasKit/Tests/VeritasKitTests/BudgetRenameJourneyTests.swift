import Foundation
import Testing
import VeritasCore
import VeritasTestSupport
@testable import VeritasKit

/// Rename… the way a person uses it on a real budget file: next to other
/// budgets, with backups running, in a read-only window, mid-save, and when
/// the core can't finish what the file system started.
@MainActor
struct BudgetRenameJourneyTests {
	let scratch: URL
	let documents: URL
	let backups: URL
	let library: CoreBudgetLibrary
	let defaults: UserDefaults
	let suite = TestDefaults.suite("veritas-rename-journey")

	init() throws {
		scratch = URL.temporaryDirectory.appending(path: "veritas-rename-journey-\(UUID().uuidString)", directoryHint: .isDirectory)
		documents = scratch.appending(path: "Documents", directoryHint: .isDirectory)
		backups = scratch.appending(path: "Backups", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
		try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
		library = CoreBudgetLibrary(workingCopies: scratch.appending(path: "WorkingCopies", directoryHint: .isDirectory), device: "Test Mac")
		defaults = try #require(UserDefaults(suiteName: suite))
	}

	private func cleanUp() {
		defaults.removePersistentDomain(forName: suite)
		if let found = FileManager.default.enumerator(at: scratch, includingPropertiesForKeys: nil) {
			for case let url as URL in found {
				try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path(percentEncoded: false))
			}
		}
		try? FileManager.default.removeItem(at: scratch)
	}

	private func document(_ name: String) -> URL {
		documents.appending(path: "\(name).veritas")
	}

	private func exists(_ url: URL) -> Bool {
		FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
	}

	private func names(in folder: URL) throws -> [String] {
		try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).filter { !$0.hasPrefix(".") }.sorted()
	}

	private static func budget(_ name: String) -> NewBudget {
		NewBudget(
			name: name, currencyCode: "USD", numberStyle: .commaDot,
			accounts: [StartingAccount(name: "Checking", type: .checking, balance: 214_018)],
			hasRetirementPlan: false, hasHealthSavingsAccount: false
		)
	}

	private func create(_ names: [String], recents: RecentBudgets) async throws {
		for name in names {
			await (try await library.createBudget(Self.budget(name), saveAs: document(name))).close()
			recents.opened(name: name, document: document(name))
		}
	}

	private func window(on name: String, recents: RecentBudgets) async throws -> WorkspaceModel {
		let model = WorkspaceModel(library: library, recents: recents, format: MoneyFormat(), panels: ScratchPanels(folder: documents, toOpen: document(name)), bridgeRoot: nil)
		await model.openOther()
		try #require(model.phase == .open)
		return model
	}

	@Test func aNameOnlyDifferingInCaseFromAnotherBudgetIsTakenAndNothingMoves() async throws {
		defer { cleanUp() }
		let recents = RecentBudgets(defaults: defaults)
		try await create(["Cabin", "Household"], recents: recents)
		let model = try await window(on: "Household", recents: recents)

		#expect(!(await model.renameBudget(to: "cabin")))
		#expect(try names(in: documents) == ["Cabin.veritas", "Household.veritas"], "Cabin was never replaced and Household never moved")
		#expect(model.overview?.name == "Household")
		#expect(model.alert != nil, "the person hears why: \(String(describing: model.alert))")
		await model.closeBudget()
	}

	@Test func theRenamedBudgetKeepsItsPlaceInTheMiddleOfTheRecentList() async throws {
		defer { cleanUp() }
		let recents = RecentBudgets(defaults: defaults)
		try await create(["Cabin", "Household"], recents: recents)
		let model = try await window(on: "Household", recents: recents)
		try await create(["Lake"], recents: recents)
		#expect(recents.entries.map(\.name) == ["Lake", "Household", "Cabin"])

		#expect(await model.renameBudget(to: "Our money"))
		#expect(recents.entries.map(\.name) == ["Lake", "Our money", "Cabin"])
		#expect(recents.entries.map(\.document.lastPathComponent) == ["Lake.veritas", "Our money.veritas", "Cabin.veritas"])
		#expect(recents.entries.allSatisfy { exists($0.document) }, "no entry points at a file that's gone")

		let reread = RecentBudgets(defaults: defaults)
		#expect(reread.entries.map(\.name) == ["Lake", "Our money", "Cabin"], "the order survives a relaunch")
		await model.closeBudget()
	}

	@Test func renamingAwayAndBackKeepsOneBackupFolderAndPrunesNothing() async throws {
		defer { cleanUp() }
		let recents = RecentBudgets(defaults: defaults)
		try await create(["Household"], recents: recents)
		let model = try await window(on: "Household", recents: recents)
		let session = try #require(model.session)
		try await session.setBackupFolder(backups)
		try await session.backUpNow(today: "2026-12-14")
		let household = backups.appending(path: "Household", directoryHint: .isDirectory)
		let keptBoth = backups.appending(path: "Household 2", directoryHint: .isDirectory)
		try FileManager.default.copyItem(at: household, to: keptBoth)
		let copyBefore = try names(in: keptBoth)

		var days = ["2026-12-14"]
		for (name, day) in [("Our money", "2026-12-15"), ("Household", "2026-12-16"), ("household", "2026-12-17"), ("Household", "2026-12-18")] {
			#expect(await model.renameBudget(to: name), "\(name)")
			try await session.backUpNow(today: day)
			days.append(day)
		}

		let folders = try names(in: backups)
		#expect(folders.count == 2, "one folder for the budget and the person's Keep Both copy: \(folders)")
		#expect(folders.contains("Household"), "\(folders)")
		#expect(try names(in: keptBoth) == copyBefore, "the Keep Both copy was neither written into nor pruned")
		let kept = try names(in: household)
		#expect(Set(kept.map { String($0.prefix(10)) }) == Set(days), "every day's backup is still there: \(kept)")
		await model.closeBudget()
	}

	@Test func aReadOnlyWindowNeverStartsARenameFromTheMenuOrTheSidebar() async throws {
		defer { cleanUp() }
		let recents = RecentBudgets(defaults: defaults)
		try await create(["Household"], recents: recents)
		let first = try await window(on: "Household", recents: recents)
		let second = try await window(on: "Household", recents: recents)
		#expect(second.readOnly != nil)
		#expect(!second.canRenameBudget)

		second.perform(.renameBudget)
		#expect(!second.isRenamingBudget)
		second.startRenamingBudget()
		#expect(!second.isRenamingBudget)
		#expect(!(await second.renameBudget(to: "Elsewhere")))
		#expect(try names(in: documents) == ["Household.veritas"])
		#expect(first.overview?.name == "Household")

		await second.closeBudget()
		await first.closeBudget()
	}

	@Test func anEditMadeWhileTheRenameRunsIsSavedIntoTheRenamedFile() async throws {
		defer { cleanUp() }
		let recents = RecentBudgets(defaults: defaults)
		try await create(["Household"], recents: recents)
		let model = try await window(on: "Household", recents: recents)
		let session = try #require(model.session)

		async let edit = session.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 5_000), loan: nil)
		async let renamed = model.renameBudget(to: "Our money")
		_ = try await edit
		#expect(await renamed)
		await model.closeBudget()

		#expect(try names(in: documents) == ["Our money.veritas"], "no old name came back and no temporary file was left")
		let reopened = try await library.open(document: document("Our money"))
		#expect(try await reopened.overview().accounts.map(\.name).contains("Rainy day"))
		await reopened.close()
	}

	@Test func typingTheFileExtensionDoesNotDoubleIt() async throws {
		defer { cleanUp() }
		let recents = RecentBudgets(defaults: defaults)
		try await create(["Household"], recents: recents)
		let model = try await window(on: "Household", recents: recents)
		let renamed = await model.renameBudget(to: "Our money.veritas")
		let onDisk = try names(in: documents)
		#expect(renamed)
		#expect(onDisk == ["Our money.veritas"])
		#expect(model.overview?.name == "Our money")
		await model.closeBudget()
	}

	/// The file moves first, then the core writes the new name into the
	/// working copy. When that write fails, the window and the file must still
	/// agree on which name the budget has.
	@Test func whenTheCoreCantTakeTheNewNameTheFileAndTheWindowStillAgree() async throws {
		defer { cleanUp() }
		let recents = RecentBudgets(defaults: defaults)
		try await create(["Household"], recents: recents)
		let model = try await window(on: "Household", recents: recents)
		let workingCopy = try RealBudget.workingCopy(of: document("Household"), in: library)
		let metadata = try #require(FileManager.default.enumerator(at: workingCopy, includingPropertiesForKeys: nil)?
			.compactMap { $0 as? URL }
			.first { $0.lastPathComponent == "metadata.json" })
		let locked = metadata.deletingLastPathComponent()
		try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: locked.path(percentEncoded: false))

		let renamed = await model.renameBudget(to: "Our money")
		try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path(percentEncoded: false))

		#expect(!renamed)
		let alert = try #require(model.alert, "the person is told the rename failed")
		let onDisk = try names(in: documents)
		let shownName = model.overview?.name
		#expect(onDisk == ["\(shownName ?? "?").veritas"], "the window calls it \(shownName ?? "nothing") while the folder holds \(onDisk); alert: \(alert.title) \(alert.message ?? "")")
		#expect(onDisk == ["Household.veritas"], "the file goes back to the name the budget kept")
		#expect(recents.entries.allSatisfy { exists($0.document) }, "recents: \(recents.entries.map(\.document.lastPathComponent))")
		#expect(alert.message == DocumentWords.renameNotWritten("Household"), "no raw path or system error reaches the person")

		await model.closeBudget()
		let file = try #require(try names(in: documents).first.map { documents.appending(path: $0) })
		let reopened = try await library.open(document: file)
		#expect(try await reopened.overview().accounts.map(\.name) == ["Checking"], "nothing in the budget was lost")
		await reopened.close()
	}

	@Test func aRenameInAWatchedFolderIsNotTakenForACopyAndTheLeaseFollowsTheFile() async throws {
		defer { cleanUp() }
		let real = try #require(realpath(documents.path(percentEncoded: false), nil))
		let folder = URL(filePath: String(cString: real), directoryHint: .isDirectory)
		free(real)
		let watching = ManualFolderWatching()
		let leaseClock = ManualLeaseClock()
		let watched = CoreBudgetLibrary(
			workingCopies: scratch.appending(path: "Watched/WorkingCopies", directoryHint: .isDirectory),
			files: FaultyFiles(trash: scratch.appending(path: "Trash", directoryHint: .isDirectory)),
			device: "Test Mac",
			clock: ManualSaveClock().save,
			grants: FolderGrants(file: scratch.appending(path: "Watched/FolderGrants.json")),
			watching: watching,
			leaseClock: leaseClock.lease
		)
		let household = folder.appending(path: "Household.veritas")
		let renamed = folder.appending(path: "Our money.veritas")
		await (try await watched.createBudget(Self.budget("Household"), saveAs: household)).close()
		try FileManager.default.copyItem(at: household, to: folder.appending(path: "Household 2.veritas"))
		try await watched.grantFolder(folder, for: household)
		let session = try await watched.open(document: household)
		let core = try #require(session as? CoreBudgetSession)
		await session.startWatchingFolder()
		#expect(FileManager.default.fileExists(atPath: Lease.url(for: household).path(percentEncoded: false)))

		#expect(try await watched.renameBudget(session, to: "Our money") == renamed)
		watching.send(.moved(from: household, to: renamed))
		watching.send(.changed(renamed))
		try await #require(core.document?.watch).idle()
		_ = try await session.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 0), loan: nil)
		guard case .saved? = await core.saveDocument() else {
			Issue.record("a save after the rename stopped")
			await session.close()
			return
		}
		let overview = try await session.overview()
		#expect(overview.conflict == nil, "the renamed file is this budget, not a copy of it")
		#expect(overview.documentNotice == nil, "no sync-service rename notice for the person's own rename")

		#expect(FileManager.default.fileExists(atPath: Lease.url(for: renamed).path(percentEncoded: false)), "another Mac opening the renamed file finds the lease straight away")
		#expect(!FileManager.default.fileExists(atPath: Lease.url(for: household).path(percentEncoded: false)), "and none is left on the old name")
		leaseClock.advance(by: Lease.heartbeatInterval + 1)
		try await #require(core.document?.watch).idle()
		for _ in 0..<100 where !FileManager.default.fileExists(atPath: Lease.url(for: renamed).path(percentEncoded: false)) {
			try await Task.sleep(for: .milliseconds(20))
		}
		#expect(FileManager.default.fileExists(atPath: Lease.url(for: renamed).path(percentEncoded: false)), "the heartbeat keeps it on the new name")
		#expect(!FileManager.default.fileExists(atPath: Lease.url(for: household).path(percentEncoded: false)), "and the old name's lease goes")
		await session.close()
	}

	private struct Watched {
		let library: CoreBudgetLibrary
		let files: FaultyFiles
		let watching: ManualFolderWatching
		let leaseClock: ManualLeaseClock
		let folder: URL

		func document(_ name: String) -> URL { folder.appending(path: "\(name).veritas") }

		func leaseFiles() throws -> [String] {
			try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).filter { $0.hasSuffix(".lease") }.sorted()
		}

		func lease(at document: URL) throws -> Lease {
			try Lease.decoder.decode(Lease.self, from: Data(contentsOf: Lease.url(for: document)))
		}
	}

	private func eventually(_ condition: () -> Bool) async throws {
		for _ in 0..<100 where !condition() {
			try await Task.sleep(for: .milliseconds(20))
		}
	}

	/// A library on a granted, watched folder, as a budget in a synced folder opens.
	private func watched(_ names: [String], in place: URL? = nil) async throws -> Watched {
		let place = place ?? documents
		try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
		let real = try #require(realpath(place.path(percentEncoded: false), nil))
		let folder = URL(filePath: String(cString: real), directoryHint: .isDirectory)
		free(real)
		let files = FaultyFiles(trash: scratch.appending(path: "Trash", directoryHint: .isDirectory))
		let watching = ManualFolderWatching()
		let leaseClock = ManualLeaseClock()
		let library = CoreBudgetLibrary(
			workingCopies: scratch.appending(path: "Watched/WorkingCopies", directoryHint: .isDirectory),
			files: files,
			device: "Test Mac",
			clock: ManualSaveClock().save,
			grants: FolderGrants(file: scratch.appending(path: "Watched/FolderGrants.json")),
			watching: watching,
			leaseClock: leaseClock.lease
		)
		let setUp = Watched(library: library, files: files, watching: watching, leaseClock: leaseClock, folder: folder)
		for name in names {
			await (try await library.createBudget(Self.budget(name), saveAs: setUp.document(name))).close()
		}
		if let first = names.first { try await library.grantFolder(folder, for: setUp.document(first)) }
		return setUp
	}

	private func window(on document: URL, in library: CoreBudgetLibrary, recents: RecentBudgets) async throws -> WorkspaceModel {
		let model = WorkspaceModel(library: library, recents: recents, format: MoneyFormat(), panels: ScratchPanels(folder: documents, toOpen: document), bridgeRoot: nil)
		await model.openOther()
		try #require(model.phase == .open)
		return model
	}

	/// The core can't take the new name, and before the file can go back a
	/// sync service puts its last copy of the old name back in the folder.
	/// Wherever the budget ends up, the window, the recent list and the file
	/// agree, and the next save lands in the file the window shows.
	@Test func whenTheFileCantGoBackEitherTheWindowRecentsAndFileStillAgree() async throws {
		defer { cleanUp() }
		let recents = RecentBudgets(defaults: defaults)
		let files = FaultyFiles()
		let faulty = CoreBudgetLibrary(workingCopies: scratch.appending(path: "Faulty/WorkingCopies", directoryHint: .isDirectory), files: files, device: "Test Mac")
		let household = document("Household")
		await (try await faulty.createBudget(Self.budget("Household"), saveAs: household)).close()
		recents.opened(name: "Household", document: household)
		let model = try await window(on: household, in: faulty, recents: recents)
		let synced = try Data(contentsOf: household)
		files.beforeMove = { _, destination in
			guard destination.lastPathComponent == "Household.veritas" else { return }
			try? synced.write(to: destination)
		}
		let locked = try lockMetadata(of: household, in: faulty)
		#expect(await model.renameBudget(to: "Our money"), "the file has the new name")
		try unlock(locked)
		files.beforeMove = nil

		#expect(try names(in: documents) == ["Household.veritas", "Our money.veritas"], "the sync service's copy is left alone")
		let overview = try #require(model.overview)
		let bound = DocumentNames.name(of: overview.document)
		#expect(bound == "Our money")
		#expect(overview.name == bound, "the window says \(overview.name) for \(overview.document.lastPathComponent)")
		let alert = try #require(model.alert, "the person is told the rename didn't finish")
		#expect(alert.title == DocumentWords.renameUnfinishedTitle)
		#expect(alert.message == DocumentWords.renameFileOnly("Our money"))
		let entry = try #require(recents.entries.first { RecentBudgets.key($0.document) == RecentBudgets.key(overview.document) }, "the window's file is in the recent list")
		#expect(exists(entry.document))
		#expect(entry.name == overview.name, "recents: \(entry.name ?? "nil"), window: \(overview.name)")

		let session = try #require(model.session)
		_ = try await session.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 5_000), loan: nil)
		await model.closeBudget()
		let saved = try await faulty.open(document: overview.document)
		#expect(try await saved.overview().accounts.map(\.name).contains("Rainy day"), "the edit is in \(overview.document.lastPathComponent), the file the window showed")
		await saved.close()
		let theirs = try await faulty.open(document: household, mode: .readOnly)
		#expect(!(try await theirs.overview().accounts.map(\.name).contains("Rainy day")), "and not written into the sync service's copy")
		await theirs.close()
	}

	/// The same two faults in Dropbox. The person renamed the file, so no
	/// notice says Dropbox did, and the budget takes the name at the next save.
	@Test func whenTheFileCantGoBackInDropboxTheNameFollowsAtTheNextSaveWithNoSyncNotice() async throws {
		defer { cleanUp() }
		let dropbox = scratch.appending(path: "Dropbox", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: dropbox, withIntermediateDirectories: true)
		let recents = RecentBudgets(defaults: defaults)
		let files = FaultyFiles()
		let faulty = CoreBudgetLibrary(workingCopies: scratch.appending(path: "Faulty/WorkingCopies", directoryHint: .isDirectory), files: files, device: "Test Mac")
		let household = dropbox.appending(path: "Household.veritas")
		await (try await faulty.createBudget(Self.budget("Household"), saveAs: household)).close()
		let model = try await window(on: household, in: faulty, recents: recents)
		let synced = try Data(contentsOf: household)
		files.beforeMove = { _, destination in
			guard destination.lastPathComponent == "Household.veritas" else { return }
			try? synced.write(to: destination)
		}
		let locked = try lockMetadata(of: household, in: faulty)
		#expect(await model.renameBudget(to: "Our money"))
		try unlock(locked)
		files.beforeMove = nil
		#expect(model.alert?.message == DocumentWords.renameFileOnly("Our money"))
		model.alert = nil

		let session = try #require(model.session as? CoreBudgetSession)
		_ = try await session.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 5_000), loan: nil)
		_ = await session.saveDocument()
		await model.refresh()
		let overview = try #require(model.overview)
		#expect(overview.name == "Our money")
		#expect(overview.documentNotice == nil, "the person's own rename isn't put down to Dropbox: \(overview.documentNotice?.message ?? "")")
		#expect(await session.document?.saver.unwrittenName == nil, "the core took the new name once it could")
		#expect(model.alert == nil)
		await model.closeBudget()
	}

	@Test func aFolderThatCantBeWrittenIsNeverPutDownToAFullDrive() async throws {
		defer { cleanUp() }
		let setUp = try await watched(["Household"])
		let session = try await setUp.library.open(document: setUp.document("Household"))
		let folder = setUp.folder.path(percentEncoded: false)
		try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
		defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder) }
		await #expect(throws: DocumentError.io("\(DocumentWords.renameNotWritten("Household")) We don't have permission to change files in its folder.")) {
			try await setUp.library.renameBudget(session, to: "Our money")
		}
		try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
		#expect(exists(setUp.document("Household")))
		await session.close()
	}

	@Test func aRenameNamesTheReasonOnlyWhenTheSystemDoes() {
		func said(_ error: any Error) -> String { DocumentWords.renameFailed("Household", error) }
		func posix(_ code: Int32) -> NSError { NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }
		let refused = CocoaError(.fileWriteNoPermission)
		let onAReadOnlyDrive = CocoaError(.fileWriteNoPermission, userInfo: [NSUnderlyingErrorKey: posix(EROFS)])
		let start = DocumentWords.renameNotWritten("Household")
		#expect(said(refused) == "\(start) We don't have permission to change files in its folder.")
		for error: any Error in [CocoaError(.fileWriteVolumeReadOnly), onAReadOnlyDrive] {
			#expect(said(error) == "\(start) The drive it's on is read-only.")
		}
		for error: any Error in [CocoaError(.fileWriteOutOfSpace), CocoaError(.fileWriteUnknown, userInfo: [NSUnderlyingErrorKey: posix(ENOSPC)])] {
			#expect(said(error) == "\(start) Its drive is full, so free up some space and try again.")
		}
		#expect(said(CocoaError(.fileNoSuchFile)) == "We couldn't rename Household, because its file isn't there anymore.")
		#expect(said(CocoaError(.fileWriteUnknown)) == start)
	}

	/// A folder event while the core writes the new name moves the lease to
	/// it. When the core can't and the file goes back, the lease goes back too.
	@Test func whenARenameIsUndoneTheLeaseGoesBackBesideTheFile() async throws {
		defer { cleanUp() }
		let setUp = try await watched(["Household"])
		let household = setUp.document("Household")
		let renamed = setUp.document("Our money")
		let session = try await setUp.library.open(document: household)
		#expect(try setUp.leaseFiles() == [".Household.veritas.lease"])
		let watching = setUp.watching
		setUp.files.beforeMove = { _, destination in
			guard destination.lastPathComponent == "Our money.veritas" else { return }
			watching.send(.moved(from: household, to: renamed))
		}
		let locked = try lockMetadata(of: household, in: setUp.library)
		await #expect(throws: DocumentError.io(DocumentWords.renameNotWritten("Household"))) {
			try await setUp.library.renameBudget(session, to: "Our money")
		}
		try unlock(locked)
		setUp.files.beforeMove = nil
		try await #require((session as? CoreBudgetSession)?.document?.watch).idle()

		try await eventually { (try? setUp.leaseFiles()) == [".Household.veritas.lease"] }
		#expect(try names(in: documents) == ["Household.veritas"])
		#expect(try setUp.leaseFiles() == [".Household.veritas.lease"], "another Mac opening Household.veritas finds the lease beside it")
		#expect(try setUp.lease(at: household).device == "Test Mac")
		await session.close()
		#expect(try setUp.leaseFiles().isEmpty)
	}

	/// The folder holding the working copy's metadata, made read-only so the core can't write the budget's name.
	private func lockMetadata(of document: URL, in library: CoreBudgetLibrary) throws -> URL {
		let workingCopy = try RealBudget.workingCopy(of: document, in: library)
		let metadata = try #require(FileManager.default.enumerator(at: workingCopy, includingPropertiesForKeys: nil)?
			.compactMap { $0 as? URL }
			.first { $0.lastPathComponent == "metadata.json" })
		let locked = metadata.deletingLastPathComponent()
		try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: locked.path(percentEncoded: false))
		return locked
	}

	private func unlock(_ folder: URL) throws {
		try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path(percentEncoded: false))
	}

	@Test func aRenameThatOnlyChangesCaseOrTheExtensionKeepsOneFileAndEveryNameInStep() async throws {
		defer { cleanUp() }
		let recents = RecentBudgets(defaults: defaults)
		try await create(["Household"], recents: recents)
		let model = try await window(on: "Household", recents: recents)

		#expect(await model.renameBudget(to: "Household.VERITAS"))
		#expect(model.alert == nil)
		#expect(try names(in: documents) == ["Household.veritas"], "the same name with the extension typed is no rename at all")

		#expect(await model.renameBudget(to: " household.Veritas "))
		#expect(model.alert == nil, "\(String(describing: model.alert))")
		#expect(try names(in: documents) == ["household.veritas"], "one file, spelled the new way")
		#expect(model.overview?.name == "household")
		#expect(recents.entries.map(\.name) == ["household"])
		#expect(recents.entries.map(\.document.lastPathComponent) == ["household.veritas"])

		let session = try #require(model.session)
		_ = try await session.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 5_000), loan: nil)
		await model.closeBudget()
		let reopened = try await library.open(document: document("household"))
		let after = try await reopened.overview()
		#expect(after.name == "household")
		#expect(after.accounts.map(\.name).sorted() == ["Checking", "Rainy day"])
		await reopened.close()
	}

	@Test func aCaseOnlyRenameInAWatchedFolderKeepsOneLeaseAnotherMacFindsBesideTheNewName() async throws {
		defer { cleanUp() }
		let setUp = try await watched(["Household"])
		let session = try await setUp.library.open(document: setUp.document("Household"))
		#expect(try setUp.leaseFiles() == [".Household.veritas.lease"])

		_ = try await setUp.library.renameBudget(session, to: "household")
		#expect(try names(in: documents) == ["household.veritas"])
		setUp.watching.send(.moved(from: setUp.document("Household"), to: setUp.document("household")))
		try await #require((session as? CoreBudgetSession)?.document?.watch).idle()
		let leases = try setUp.leaseFiles()
		#expect(leases.count == 1, "one lease, not one per spelling: \(leases)")
		#expect(try setUp.lease(at: setUp.document("household")).device == "Test Mac", "another Mac opening household.veritas finds this Mac's lease")

		await session.close()
		#expect(try setUp.leaseFiles().isEmpty, "closing takes the lease with it")
	}

	/// Window A has the budget and its lease; window B opened it too and is
	/// read-only. A renames.
	@Test func aRenameWithASecondWindowOpenMovesTheLeaseAndLeavesNothingHeldOnceBothClose() async throws {
		defer { cleanUp() }
		let recents = RecentBudgets(defaults: defaults)
		let setUp = try await watched(["Household"])
		let household = setUp.document("Household")
		let renamed = setUp.document("Our money")
		recents.opened(name: "Household", document: household)
		let a = try await window(on: household, in: setUp.library, recents: recents)
		let b = try await window(on: household, in: setUp.library, recents: recents)
		#expect(a.readOnly == nil)
		#expect(b.readOnly != nil)
		#expect(try setUp.leaseFiles() == [".Household.veritas.lease"])

		#expect(await a.renameBudget(to: "Our money"))
		try await eventually { (try? setUp.leaseFiles()) == [".Our money.veritas.lease"] }
		#expect(try setUp.leaseFiles() == [".Our money.veritas.lease"], "the lease moved with the file, with no folder event needed")
		#expect(!b.canRenameBudget)
		#expect(!(await b.renameBudget(to: "Elsewhere")))
		#expect(try names(in: documents) == ["Our money.veritas"])

		await b.closeBudget()
		#expect(try setUp.leaseFiles() == [".Our money.veritas.lease"], "closing the read-only window leaves A's lease")
		await a.closeBudget()
		#expect(try setUp.leaseFiles().isEmpty)
		#expect(recents.entries.map(\.name) == ["Our money"])

		let comingBack = WorkspaceModel(library: setUp.library, recents: recents, format: MoneyFormat(), panels: ScratchPanels(folder: documents, toOpen: renamed), bridgeRoot: nil)
		#expect(!recents.isHeld(renamed), "no window holds Our money once both have closed: \(recents.holderCount(renamed))")
		await comingBack.reopenMostRecent()
		#expect(comingBack.overview?.name == "Our money", "a window from the Dock brings the renamed budget back")
		await comingBack.closeBudget()
	}

	/// Another Mac has the budget open and keeps its lease fresh; this Mac
	/// chose Open Anyway and renames.
	@Test func renamingOverAnotherMacsLeaseNeverRemovesTheirLease() async throws {
		defer { cleanUp() }
		let setUp = try await watched(["Household"])
		let household = setUp.document("Household")
		let renamed = setUp.document("Our money")
		guard case .valid(let header) = try SystemDocumentFiles().uncoordinatedHeader(at: household) else {
			Issue.record("the budget has a header")
			return
		}
		let now = setUp.leaseClock.now
		let theirs = Lease(device: "Other Mac", deviceID: "other-mac", budgetID: header.budgetId, since: now.addingTimeInterval(-600), heartbeat: now)
		try Lease.encoder.encode(theirs).write(to: Lease.url(for: household))
		let session = try await setUp.library.open(document: household, mode: .anyway)
		try Lease.encoder.encode(theirs).write(to: Lease.url(for: household))

		#expect(try await setUp.library.renameBudget(session, to: "Our money") == renamed)
		setUp.watching.send(.moved(from: household, to: renamed))
		try await #require((session as? CoreBudgetSession)?.document?.watch).idle()
		try await eventually { FileManager.default.fileExists(atPath: Lease.url(for: renamed).path(percentEncoded: false)) }

		#expect(try setUp.lease(at: household) == theirs, "the other Mac's lease is theirs to remove")
		#expect(try setUp.lease(at: renamed).device == "Test Mac", "this Mac's lease went with the file it renamed")
		await session.close()
		#expect(try setUp.lease(at: household) == theirs)
		#expect(try setUp.leaseFiles() == [".Household.veritas.lease"])
	}

	/// The two faults in a folder Veritas watches: the sync service's copy
	/// lands at the old name while the file keeps the new one.
	@Test func aDoubleFaultInAWatchedFolderKeepsOneLeaseBesideTheRenamedFileAndTheNameFollowsAtTheNextSave() async throws {
		defer { cleanUp() }
		let recents = RecentBudgets(defaults: defaults)
		let setUp = try await watched(["Household"])
		let household = setUp.document("Household")
		let renamed = setUp.document("Our money")
		let model = try await window(on: household, in: setUp.library, recents: recents)
		let session = try #require(model.session as? CoreBudgetSession)
		let link = try #require(session.document)
		let watch = try #require(link.watch)
		#expect(try setUp.leaseFiles() == [".Household.veritas.lease"])
		let synced = try Data(contentsOf: household)
		let watching = setUp.watching
		setUp.files.beforeMove = { _, destination in
			guard destination.lastPathComponent == "Household.veritas" else { return }
			try? synced.write(to: destination)
			watching.send(.changed(destination))
		}
		let locked = try lockMetadata(of: household, in: setUp.library)
		#expect(await model.renameBudget(to: "Our money"))
		try unlock(locked)
		setUp.files.beforeMove = nil
		watching.send(.moved(from: household, to: renamed))
		await watch.idle()

		try await eventually { (try? setUp.leaseFiles()) == [".Our money.veritas.lease"] }
		#expect(try setUp.leaseFiles() == [".Our money.veritas.lease"], "one lease, beside the file this window writes, and none beside the sync service's copy")
		#expect(try setUp.lease(at: renamed).device == "Test Mac")
		#expect(model.alert?.message == DocumentWords.renameFileOnly("Our money"))
		#expect(!(await link.saver.isStopped), "the sync service's copy is an older save of this budget, not a conflict")

		await setUp.leaseClock.waitForSleeps(1)
		let before = try setUp.lease(at: renamed).heartbeat
		setUp.leaseClock.advance(by: Lease.heartbeatInterval)
		try await eventually { ((try? setUp.lease(at: renamed))?.heartbeat ?? before) > before }
		#expect(try setUp.lease(at: renamed).heartbeat > before, "the heartbeat keeps the lease beside the renamed file fresh")
		#expect(try setUp.leaseFiles() == [".Our money.veritas.lease"])

		model.alert = nil
		_ = try await session.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 5_000), loan: nil)
		_ = await session.saveDocument()
		await watch.idle()
		await model.refresh()
		#expect(model.overview?.name == "Our money")
		#expect(model.overview?.documentNotice == nil)
		#expect(await link.saver.unwrittenName == nil, "the save wrote the name into the budget")
		await model.closeBudget()
		#expect(try setUp.leaseFiles().isEmpty)
		#expect(try names(in: documents) == ["Household.veritas", "Our money.veritas"])

		let reopened = try await setUp.library.open(document: renamed)
		let after = try await reopened.overview()
		#expect(after.name == "Our money")
		#expect(after.accounts.map(\.name).sorted() == ["Checking", "Rainy day"])
		await reopened.close()
		let theirs = try await setUp.library.open(document: household, mode: .readOnly)
		#expect(try await theirs.overview().accounts.map(\.name) == ["Checking"], "the sync service's copy is left as it came")
		await theirs.close()
	}

	/// Another Mac holds the budget's lease and this Mac chose Open Anyway.
	/// The two faults strike the rename.
	@Test func aDoubleFaultOverAnotherMacsLeaseMovesOnlyThisMacsLease() async throws {
		defer { cleanUp() }
		let setUp = try await watched(["Household"])
		let household = setUp.document("Household")
		let renamed = setUp.document("Our money")
		guard case .valid(let header) = try SystemDocumentFiles().uncoordinatedHeader(at: household) else {
			Issue.record("the budget has a header")
			return
		}
		let now = setUp.leaseClock.now
		let theirs = Lease(device: "Other Mac", deviceID: "other-mac", budgetID: header.budgetId, since: now.addingTimeInterval(-600), heartbeat: now)
		try Lease.encoder.encode(theirs).write(to: Lease.url(for: household))
		let session = try await setUp.library.open(document: household, mode: .anyway)
		try Lease.encoder.encode(theirs).write(to: Lease.url(for: household))
		let watch = try #require((session as? CoreBudgetSession)?.document?.watch)
		let synced = try Data(contentsOf: household)
		setUp.files.beforeMove = { _, destination in
			guard destination.lastPathComponent == "Household.veritas" else { return }
			try? synced.write(to: destination)
		}
		let locked = try lockMetadata(of: household, in: setUp.library)
		do {
			_ = try await setUp.library.renameBudget(session, to: "Our money")
			Issue.record("the rename reports the name it couldn't write")
		} catch DocumentError.renamedFileOnly(let name, let document) {
			#expect(name == "Our money")
			#expect(DocumentOpening.sameFile(document, renamed))
		}
		try unlock(locked)
		setUp.files.beforeMove = nil
		setUp.watching.send(.moved(from: household, to: renamed))
		setUp.watching.send(.changed(household))
		await watch.idle()
		try await eventually { FileManager.default.fileExists(atPath: Lease.url(for: renamed).path(percentEncoded: false)) }

		#expect(try setUp.lease(at: household) == theirs, "the other Mac's lease is theirs to remove")
		#expect(try setUp.lease(at: renamed).device == "Test Mac")
		await setUp.leaseClock.waitForSleeps(1)
		setUp.leaseClock.advance(by: Lease.heartbeatInterval)
		try await eventually { ((try? setUp.lease(at: renamed))?.heartbeat ?? now) > now }
		#expect(try setUp.lease(at: household) == theirs, "a heartbeat never writes over the other Mac's lease")
		await session.close()
		#expect(try setUp.leaseFiles() == [".Household.veritas.lease"])
		#expect(try setUp.lease(at: household) == theirs)
	}

	/// Renames, rolled-back renames, folder events and heartbeats at once.
	/// However they interleave, the lease ends up beside the file, alone.
	@Test func renamesAndRollbacksUnderABusyHeartbeatEndWithOneLeaseBesideTheFile() async throws {
		defer { cleanUp() }
		let setUp = try await watched(["Household"])
		let session = try await setUp.library.open(document: setUp.document("Household"))
		let watch = try #require((session as? CoreBudgetSession)?.document?.watch)
		await setUp.leaseClock.waitForSleeps(1)
		let clock = setUp.leaseClock
		let beating = Task.detached {
			for _ in 0..<400 {
				clock.advance(by: Lease.heartbeatInterval)
				await Task.yield()
			}
		}
		let watching = setUp.watching
		setUp.files.beforeMove = { from, destination in watching.send(.moved(from: from, to: destination)) }
		var current = "Household"
		for round in 0..<12 {
			let next = current == "Household" ? "Our money" : "Household"
			if round % 3 == 2 {
				let locked = try lockMetadata(of: setUp.document(current), in: setUp.library)
				await #expect(throws: DocumentError.io(DocumentWords.renameNotWritten(current))) {
					try await setUp.library.renameBudget(session, to: next)
				}
				try unlock(locked)
			} else {
				_ = try await setUp.library.renameBudget(session, to: next)
				current = next
			}
		}
		setUp.files.beforeMove = nil
		await beating.value
		await watch.idle()

		let expected = [".\(current).veritas.lease"]
		try await eventually { (try? setUp.leaseFiles()) == expected }
		#expect(try setUp.leaseFiles() == expected, "the file is \(current).veritas")
		#expect(try setUp.lease(at: setUp.document(current)).device == "Test Mac")
		#expect(try names(in: documents) == ["\(current).veritas"])
		await session.close()
		#expect(try setUp.leaseFiles().isEmpty)
	}

	/// A plain rename, one the core can't finish, and one where the file
	/// can't go back either, in a watched Dropbox folder with folder events
	/// arriving mid-rename. The person did every one, so none is Dropbox's.
	@Test func aPersonsOwnRenamesInAWatchedDropboxFolderAreNeverPutDownToDropbox() async throws {
		defer { cleanUp() }
		let recents = RecentBudgets(defaults: defaults)
		let setUp = try await watched(["Household"], in: scratch.appending(path: "Dropbox", directoryHint: .isDirectory))
		let model = try await window(on: setUp.document("Household"), in: setUp.library, recents: recents)
		let session = try #require(model.session as? CoreBudgetSession)
		let watch = try #require(session.document?.watch)
		let watching = setUp.watching
		setUp.files.beforeMove = { from, destination in watching.send(.moved(from: from, to: destination)) }

		#expect(await model.renameBudget(to: "Our money"))
		await watch.idle()
		await model.refresh()
		#expect(model.overview?.documentNotice == nil, "a plain rename: \(model.overview?.documentNotice?.message ?? "")")

		var locked = try lockMetadata(of: setUp.document("Our money"), in: setUp.library)
		#expect(!(await model.renameBudget(to: "Cabin")))
		try unlock(locked)
		await watch.idle()
		await model.refresh()
		#expect(model.overview?.name == "Our money")
		#expect(model.overview?.documentNotice == nil, "a rename put back: \(model.overview?.documentNotice?.message ?? "")")
		model.alert = nil

		let synced = try Data(contentsOf: setUp.document("Our money"))
		setUp.files.beforeMove = { from, destination in
			watching.send(.moved(from: from, to: destination))
			guard destination.lastPathComponent == "Our money.veritas" else { return }
			try? synced.write(to: destination)
		}
		locked = try lockMetadata(of: setUp.document("Our money"), in: setUp.library)
		#expect(await model.renameBudget(to: "Cabin"))
		try unlock(locked)
		setUp.files.beforeMove = nil
		await watch.idle()
		_ = await session.saveDocument()
		await watch.idle()
		await model.refresh()
		#expect(model.overview?.name == "Cabin")
		#expect(model.overview?.documentNotice == nil, "a rename whose file couldn't go back: \(model.overview?.documentNotice?.message ?? "")")
		#expect(try names(in: setUp.folder) == ["Cabin.veritas", "Our money.veritas"])
		await model.closeBudget()
	}
}
