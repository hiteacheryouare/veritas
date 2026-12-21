import Foundation
import Testing
import VeritasCore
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
	let suite = "veritas-rename-journey-\(UUID().uuidString)"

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
}
