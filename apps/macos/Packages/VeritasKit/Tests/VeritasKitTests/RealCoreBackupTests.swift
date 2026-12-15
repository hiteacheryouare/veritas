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

	@Test func aSaveStartsTheDailyBackupThroughTheRealSessionOnceADay() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let session = try await library.createBudget(Self.household, saveAs: document("Household"))
		let local = InMemoryBudgetSettings()
		try local.rememberBackupFolder(backups)
		let day = Locked("2026-12-14")
		let settings = await BudgetSettingsModel(session: session, local: local, today: { day.value }) { _ in }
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
