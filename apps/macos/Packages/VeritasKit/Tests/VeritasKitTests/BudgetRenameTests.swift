import Foundation
import Testing
import VeritasCore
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
	let suite = "veritas-rename-tests-\(UUID().uuidString)"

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
	private func openWindow(on name: String, recents: RecentBudgets) async throws -> WorkspaceModel {
		for other in ["Cabin", name] {
			await (try await library.createBudget(Self.household, saveAs: document(other))).close()
			recents.opened(name: other, document: document(other))
		}
		let model = WorkspaceModel(library: library, recents: recents, format: MoneyFormat(), panels: ScratchPanels(folder: documents, toOpen: document(name)), bridgeRoot: nil)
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
}
