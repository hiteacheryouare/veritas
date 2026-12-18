import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// D1: a window's model goes away with its window, and so does the folder
/// its stand-in panels made for new budgets.
@MainActor
struct WorkspaceLifetimeTests {
	private var smallZip: URL {
		URL(filePath: #filePath)
			.deletingLastPathComponent()
			.appending(path: "../../../../../../fixtures/synthetic/small.zip")
			.standardizedFileURL
	}

	@Test func aClosedWindowsModelGoesAwayWithItsScratchFolder() async throws {
		let scratch = URL.temporaryDirectory.appending(path: "lifetime-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: scratch) }
		let library = CoreBudgetLibrary(
			workingCopies: scratch.appending(path: "WorkingCopies", directoryHint: .isDirectory),
			device: "Test Mac",
			clock: ManualSaveClock().save
		)
		weak var gone: WorkspaceModel?
		let folder: URL
		do {
			let model = WorkspaceModel(
				library: library, recents: RecentBudgets(defaults: nil, locate: { _ in .here }), format: MoneyFormat(), bridgeRoot: nil
			)
			gone = model
			folder = try #require((model.panels as? ScratchPanels)?.folder)
			await model.importActualZip(smallZip)
			#expect(model.phase == .open)
			#expect(FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)))
			let account = try #require(model.overview?.accounts.first)
			#expect(await model.perform(.renameAccount(accountId: account.id, name: "Everyday")))
			model.csvMappings = CsvMappingsModel(workspace: model)
			await model.closeWindow()
		}
		for _ in 0..<50 where gone != nil {
			try await Task.sleep(for: .milliseconds(20))
		}
		#expect(gone == nil)
		#expect(!FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)))
	}
}

struct ScratchSweepTests {
	@Test func launchRemovesOnlyStandInFoldersLeftForADay() throws {
		let temporary = URL.temporaryDirectory.appending(path: "sweep-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: temporary) }
		let files = FileManager.default
		let old = temporary.appending(path: "veritas-documents-old", directoryHint: .isDirectory)
		let recent = temporary.appending(path: "veritas-documents-recent", directoryHint: .isDirectory)
		let other = temporary.appending(path: "export-old", directoryHint: .isDirectory)
		for folder in [old, recent, other] { try files.createDirectory(at: folder, withIntermediateDirectories: true) }
		let now = Date.now
		let twoDaysAgo = now.addingTimeInterval(-2 * 24 * 60 * 60)
		try files.setAttributes([.modificationDate: twoDaysAgo], ofItemAtPath: old.path(percentEncoded: false))
		try files.setAttributes([.modificationDate: twoDaysAgo], ofItemAtPath: other.path(percentEncoded: false))

		ScratchPanels.sweepLeftovers(in: temporary, now: now)

		#expect(!files.fileExists(atPath: old.path(percentEncoded: false)))
		#expect(files.fileExists(atPath: recent.path(percentEncoded: false)))
		#expect(files.fileExists(atPath: other.path(percentEncoded: false)))
	}

	/// A window open for days keeps writing its budgets inside its stand-in
	/// folder; only files in it change, so the folder's own date stays old.
	@Test func theLaunchSweepLeavesAFolderAWindowIsStillWritingIn() throws {
		let temporary = URL.temporaryDirectory.appending(path: "sweep-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: temporary) }
		let files = FileManager.default
		let live = temporary.appending(path: "veritas-documents-live", directoryHint: .isDirectory)
		try files.createDirectory(at: live, withIntermediateDirectories: true)
		let budget = live.appending(path: "Household.veritas")
		try Data("v1".utf8).write(to: budget)
		let twoDaysAgo = Date.now.addingTimeInterval(-2 * 24 * 60 * 60)
		try files.setAttributes([.modificationDate: twoDaysAgo], ofItemAtPath: live.path(percentEncoded: false))
		let handle = try FileHandle(forWritingTo: budget)
		try handle.write(contentsOf: Data("v2".utf8))
		try handle.close()
		try files.setAttributes([.modificationDate: twoDaysAgo], ofItemAtPath: live.path(percentEncoded: false))

		ScratchPanels.sweepLeftovers(in: temporary, now: .now)

		#expect(files.fileExists(atPath: budget.path(percentEncoded: false)), "the window saved into it a moment ago")
	}
}
