import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// R-REL-4 and D85 section 4 ("Moving to another Mac"), against the real core
/// and real files: what a backup run leaves in the folder, a backup restored
/// beside its budget, and Settings › Storage's list and removal.
struct RealCoreBackupTests {
	let scratch: URL
	let documents: URL
	let backups: URL
	let library: CoreBudgetLibrary
	let clock = ManualSaveClock()

	init() throws {
		scratch = URL.temporaryDirectory.appending(path: "veritas-backups-\(UUID().uuidString)", directoryHint: .isDirectory)
		documents = scratch.appending(path: "Documents", directoryHint: .isDirectory)
		backups = scratch.appending(path: "Backups", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
		try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
		library = CoreBudgetLibrary(workingCopies: scratch.appending(path: "WorkingCopies", directoryHint: .isDirectory), device: "Test Mac", clock: clock.save)
	}

	private static let household = NewBudget(
		name: "Household", currencyCode: "USD", numberStyle: .commaDot,
		accounts: [StartingAccount(name: "Checking", type: .checking, balance: 214_018)],
		hasRetirementPlan: false, hasHealthSavingsAccount: false
	)

	private func document(_ name: String) -> URL {
		documents.appending(path: "\(name).veritas")
	}

	private func names(in folder: URL) -> [String] {
		((try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []).sorted()
	}

	private func core(_ session: any BudgetSession) throws -> CoreBudgetSession {
		try #require(session as? CoreBudgetSession)
	}

	@Test func aRunLeavesTheZipAndACopyInTheBudgetsFolderAndNothingElse() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let session = try await library.createBudget(Self.household, saveAs: document("Household"))
		try await session.setBackupFolder(backups)

		try await session.backUpNow(today: "2026-12-14")

		let folder = backups.appending(path: "Household", directoryHint: .isDirectory)
		#expect(names(in: folder) == [".veritas-budget-id", "2026-12-14-Household.veritas", "2026-12-14-Household.zip"])
		#expect(try await session.backupStatus().lastProblem == nil)
		await session.close()
	}

	@Test func aBackupRestoredNextToItsBudgetOpensAsACopyNotAConflict() async throws {
		// A backup carries a generation this Mac never saved, so the binding must have been told about it.
		defer { try? FileManager.default.removeItem(at: scratch) }
		let original = document("Household")
		let session = try await library.createBudget(Self.household, saveAs: original)
		try await session.setBackupFolder(backups)
		try await session.backUpNow(today: "2026-12-14")
		_ = try await session.createAccount(NewAccount(name: "Savings", kind: .savings, startingBalance: 0), loan: nil)
		_ = await (try core(session)).saveDocument()
		await session.close()

		let restored = documents.appending(path: "Household (restored).veritas")
		try FileManager.default.copyItem(at: backups.appending(path: "Household/2026-12-14-Household.veritas"), to: restored)

		await #expect(throws: DocumentError.copyOf(name: "Household")) {
			_ = try await library.open(document: restored)
		}
		let copy = try await library.openCopy(document: restored)
		#expect(try await copy.overview().documentNotice == nil)
		await copy.close()
		#expect(library.workingCopies.all().count == 2)
	}

	private static func days(from first: String, count: Int) -> [String] {
		var utc = Calendar(identifier: .gregorian)
		utc.timeZone = TimeZone(identifier: "UTC") ?? .gmt
		let parts = first.split(separator: "-").compactMap { Int($0) }
		let start = utc.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))!
		return (0..<count).map { offset in
			let day = utc.dateComponents([.year, .month, .day], from: utc.date(byAdding: .day, value: offset, to: start)!)
			return String(format: "%04d-%02d-%02d", day.year!, day.month!, day.day!)
		}
	}

	@Test func aMonthlyBackupKeptFromMoreThanSixtyFourRunsAgoStillOpensAsACopy() async throws {
		// R-REL-4: the tiers keep the newest backup of each of 12 months, so
		// restoring January's in April is a copy of the budget like any other
		// backup. Taken for another Mac's saves, it would stop saving to the budget.
		defer { try? FileManager.default.removeItem(at: scratch) }
		let original = document("Household")
		let session = try await library.createBudget(Self.household, saveAs: original)
		try await session.setBackupFolder(backups)
		for day in Self.days(from: "2026-01-31", count: 66) {
			try await session.backUpNow(today: day)
		}
		let january = backups.appending(path: "Household/2026-01-31-Household.veritas")
		#expect(FileManager.default.fileExists(atPath: january.path(percentEncoded: false)), "the newest of January is kept")
		await session.close()

		let restored = documents.appending(path: "Household from January.veritas")
		try FileManager.default.copyItem(at: january, to: restored)
		do {
			let opened = try await library.open(document: restored)
			let notice = try await opened.overview().documentNotice
			await opened.close()
			Issue.record("January's backup opened as saves from another Mac: \(String(describing: notice))")
		} catch DocumentError.copyOf(let name) {
			#expect(name == "Household")
		}

		let reopened = try await library.open(document: original)
		#expect(try await reopened.overview().documentNotice == nil, "the budget still saves")
		await reopened.close()
	}

	@Test func twoWindowsOpeningTwoBudgetsOnOneDayEachBackUpIntoTheirOwnFolder() async throws {
		// R-REL-4: the backup folder is the Mac's, shared by every window.
		defer { try? FileManager.default.removeItem(at: scratch) }
		let holiday = NewBudget(
			name: "Holiday Fund", currencyCode: "USD", numberStyle: .commaDot,
			accounts: [StartingAccount(name: "Savings", type: .savings, balance: 50_000)],
			hasRetirementPlan: false, hasHealthSavingsAccount: false
		)
		let sessions = [
			try await library.createBudget(Self.household, saveAs: document("Household")),
			try await library.createBudget(holiday, saveAs: document("Holiday Fund")),
		]
		let local = InMemoryBudgetSettings()
		try local.rememberBackupFolder(backups)
		var windows: [BudgetSettingsModel] = []
		for (session, name) in zip(sessions, ["Household", "Holiday Fund"]) {
			let settings = await BudgetSettingsModel(session: session, local: local, budget: document(name), today: { "2026-12-14" }) { _ in }
			await settings.connectBackupFolder()
			windows.append(settings)
		}

		async let first: Void = windows[0].startDailyBackups()
		async let second: Void = windows[1].startDailyBackups()
		_ = await (first, second)
		for settings in windows {
			await settings.daily.fire()?.value
		}

		#expect(names(in: backups) == ["Holiday Fund", "Household"])
		for name in ["Household", "Holiday Fund"] {
			let folder = backups.appending(path: name, directoryHint: .isDirectory)
			#expect(names(in: folder) == [".veritas-budget-id", "2026-12-14-\(name).veritas", "2026-12-14-\(name).zip"], "\(name)")
		}
		for session in sessions {
			#expect(try await session.backupStatus().lastProblem == nil)
			await session.close()
		}
		for name in ["Household", "Holiday Fund"] {
			let restored = documents.appending(path: "\(name) (restored).veritas")
			try FileManager.default.copyItem(at: backups.appending(path: "\(name)/2026-12-14-\(name).veritas"), to: restored)
			await #expect(throws: DocumentError.copyOf(name: name)) {
				_ = try await library.open(document: restored)
			}
		}
	}

	@Test func aSaveStartsTheDailyBackupThroughTheRealSessionOnceADay() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let session = try await library.createBudget(Self.household, saveAs: document("Household"))
		let local = InMemoryBudgetSettings()
		try local.rememberBackupFolder(backups)
		let day = Locked("2026-12-14")
		let settings = await BudgetSettingsModel(session: session, local: local, budget: document("Household"), today: { day.value }) { _ in }
		await settings.connectBackupFolder()
		await settings.startDailyBackups()
		await settings.daily.fire()?.value
		let folder = backups.appending(path: "Household", directoryHint: .isDirectory)
		#expect(names(in: folder).contains("2026-12-14-Household.veritas"))

		_ = try await session.createAccount(NewAccount(name: "Savings", kind: .savings, startingBalance: 0), loan: nil)
		_ = await (try core(session)).saveDocument()
		await settings.daily.fire()?.value
		#expect(names(in: folder).filter { $0.hasSuffix(".veritas") } == ["2026-12-14-Household.veritas"], "one a day")

		day.set("2026-12-15")
		_ = try await session.createAccount(NewAccount(name: "Holiday", kind: .savings, startingBalance: 0), loan: nil)
		_ = await (try core(session)).saveDocument()
		await settings.daily.fire()?.value
		var turns = 0
		while !names(in: folder).contains("2026-12-15-Household.veritas"), turns < 5_000 {
			await Task.yield()
			turns += 1
		}
		#expect(names(in: folder).contains("2026-12-15-Household.veritas"))
		await session.close()
	}

	@Test func theStorageListShowsEachWorkingCopyWithItsFileSizeAndSaveTime() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let session = try await library.createBudget(Self.household, saveAs: document("Household"))
		await session.close()

		let stored = await library.storedBudgets()

		let budget = try #require(stored.first)
		#expect(stored.count == 1)
		#expect(budget.name == "Household")
		#expect(budget.documentURL.standardizedFileURL.resolvingSymlinksInPath() == document("Household").standardizedFileURL.resolvingSymlinksInPath())
		#expect(budget.fileExists)
		#expect(budget.bytes > 0)
		#expect(budget.lastSaved != nil)
		#expect(!budget.isOpen)
	}

	@Test func aBudgetWhoseFileIsGoneIsListedAsMissing() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let session = try await library.createBudget(Self.household, saveAs: document("Household"))
		await session.close()
		try FileManager.default.removeItem(at: document("Household"))

		let budget = try #require(await library.storedBudgets().first)

		#expect(!budget.fileExists)
		#expect(budget.name == "Household")
	}

	@Test func removingAWorkingCopyDeletesItsFolderAndLeavesTheFileAlone() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let session = try await library.createBudget(Self.household, saveAs: file)
		await session.close()
		let before = try Data(contentsOf: file)
		let budget = try #require(await library.storedBudgets().first)
		let folder = library.workingCopies.folder(for: budget.id)
		#expect(FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)))

		try await library.removeFromThisMac(id: budget.id)

		#expect(!FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)))
		#expect(await library.storedBudgets().isEmpty)
		#expect(try Data(contentsOf: file) == before, "the .veritas file is where it was, byte for byte")
	}

	@Test func aWorkingCopyForAMissingFileCanBeRemoved() async throws {
		// What Delete… leaves behind for a file it couldn't find.
		defer { try? FileManager.default.removeItem(at: scratch) }
		let session = try await library.createBudget(Self.household, saveAs: document("Household"))
		await session.close()
		try FileManager.default.removeItem(at: document("Household"))
		let budget = try #require(await library.storedBudgets().first)

		try await library.removeFromThisMac(id: budget.id)

		#expect(await library.storedBudgets().isEmpty)
	}

	@Test func aWorkingCopyAWindowHasOpenIsNotRemoved() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let session = try await library.createBudget(Self.household, saveAs: document("Household"))
		let budget = try #require(await library.storedBudgets().first)
		#expect(budget.isOpen)

		await #expect(throws: DocumentError.io(DocumentWords.stillOpen)) {
			try await library.removeFromThisMac(id: budget.id)
		}

		#expect(await library.storedBudgets().count == 1)
		await session.close()
	}

	/// A working copy a window left without every commit in the file.
	private func leaveUnsaved(_ id: String, stopped: DocumentStop? = nil) throws {
		var binding = try #require(library.workingCopies.binding(id: id))
		binding.closedCleanly = false
		binding.stopped = stopped
		try library.workingCopies.save(binding)
	}

	@Test func aWorkingCopyWithChangesTheFileLacksIsntRemovedWhileTheFileIsThere() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let session = try await library.createBudget(Self.household, saveAs: document("Household"))
		await session.close()
		let id = try #require(await library.storedBudgets().first).id
		try leaveUnsaved(id)

		let listed = try #require(await library.storedBudgets().first)
		#expect(listed.hasUnsavedWork)
		await #expect(throws: DocumentError.io(DocumentWords.unsavedWork("Household"))) {
			try await library.removeFromThisMac(id: id)
		}
		#expect(library.workingCopies.binding(id: id) != nil, "nothing was deleted")

		try leaveUnsaved(id, stopped: .changedOnDisk)
		await #expect(throws: DocumentError.io(DocumentWords.unsavedWork("Household"))) {
			try await library.removeFromThisMac(id: id)
		}
	}

	@MainActor
	@Test func aCopyWithChangesTheMissingFileLacksCanBeRemovedOnlyAfterTheStrongerConfirmation() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let session = try await library.createBudget(Self.household, saveAs: document("Household"))
		await session.close()
		let id = try #require(await library.storedBudgets().first).id
		try leaveUnsaved(id)
		try FileManager.default.removeItem(at: document("Household"))

		let listed = try #require(await library.storedBudgets().first)
		let storage = StorageModel(library: library)

		#expect(listed.hasUnsavedWork && !listed.fileExists)
		#expect(storage.removalBlock(listed) == nil)
		#expect(storage.needsConfirmation(listed), "it asks even though the file can't be found")
		#expect(storage.confirmationMessage(listed) == BackupWords.Storage.removeUnsavedMessage("Household"))
		#expect(BackupWords.Storage.removeUnsavedMessage("Household").contains("deletes those changes"))
		try await library.removeFromThisMac(id: id)
		#expect(await library.storedBudgets().isEmpty)
	}

	@Test func aReadOnlyWindowKeepsAWorkingCopyFromBeingRemovedAfterTheWriterCloses() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let writer = try await library.createBudget(Self.household, saveAs: file)
		let reader = try await library.open(document: file)
		#expect(try await reader.overview().readOnly != nil, "the second window can't write")
		await writer.close()
		let id = try #require(await library.storedBudgets().first).id

		#expect(await library.storedBudgets().first?.isOpen == true)
		await #expect(throws: DocumentError.io(DocumentWords.stillOpen)) {
			try await library.removeFromThisMac(id: id)
		}

		await reader.close()
		#expect(await library.storedBudgets().first?.isOpen == false)
		try await library.removeFromThisMac(id: id)
	}

	@Test func aBackupFromAReadOnlyWindowIsRememberedSoItRestoresAsACopy() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let writer = try await library.createBudget(Self.household, saveAs: file)
		let reader = try await library.open(document: file)
		try await reader.setBackupFolder(backups)
		try await reader.backUpNow(today: "2026-12-14")
		await reader.close()
		await writer.close()

		let restored = documents.appending(path: "Household (restored).veritas")
		try FileManager.default.copyItem(at: backups.appending(path: "Household/2026-12-14-Household.veritas"), to: restored)

		await #expect(throws: DocumentError.copyOf(name: "Household")) {
			_ = try await library.open(document: restored)
		}
	}

	@Test func theSizeInStorageLeavesOutHalfWrittenBackupFiles() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let session = try await library.createBudget(Self.household, saveAs: document("Household"))
		await session.close()
		let before = try #require(await library.storedBudgets().first)
		let folder = library.workingCopies.folder(for: before.id)

		try Data(count: 5_000_000).write(to: folder.appending(path: ".backup.veritas.4242-0.partial"))

		#expect(try #require(await library.storedBudgets().first).bytes == before.bytes)
	}

	@Test func theOldContainerBudgetsFolderIsNeverLookedAt() async throws {
		// The library only reads its own WorkingCopies root.
		defer { try? FileManager.default.removeItem(at: scratch) }
		let old = scratch.appending(path: "Budgets/Old Budget", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
		try Data("db".utf8).write(to: old.appending(path: "db.sqlite"))

		#expect(await library.storedBudgets().isEmpty)
		try await library.removeFromThisMac(id: "Old Budget")
		#expect(FileManager.default.fileExists(atPath: old.appending(path: "db.sqlite").path(percentEncoded: false)))
	}
}
