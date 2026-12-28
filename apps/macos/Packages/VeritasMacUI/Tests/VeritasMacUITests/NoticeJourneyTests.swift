import Foundation
import Testing
import VeritasCore
@testable import VeritasDesign
@testable import VeritasKit
@testable import VeritasMacUI

/// The notices one open window shows as its problems come, go and come back
/// (design/layouts.md §9), on the real core.
@MainActor
struct NoticeJourneyTests {
	private func opened(_ body: (WorkspaceModel, URL) async throws -> Void) async throws {
		let scratch = URL.temporaryDirectory.appending(path: "veritas-notices-\(UUID().uuidString)", directoryHint: .isDirectory)
		let backups = scratch.appending(path: "Backups", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
		defer {
			try? locked(backups) { setWritable($0, true) }
			try? FileManager.default.removeItem(at: scratch)
		}
		let local = InMemoryBudgetSettings()
		try local.rememberBackupFolder(backups)
		let (library, panels) = RealBudgets.library(in: scratch)
		let workspace = WorkspaceModel(library: library, localSettings: local, format: MoneyFormat(), panels: panels)
		await workspace.importActualZip(RealBudgets.fixture("all-features"))
		try #require(workspace.phase == .open)
		await workspace.settings?.daily.fire()?.value
		do {
			try await body(workspace, backups)
		} catch {
			await workspace.closeBudget()
			throw error
		}
		await workspace.closeBudget()
	}

	private func setWritable(_ folder: URL, _ writable: Bool) {
		try? FileManager.default.setAttributes([.posixPermissions: writable ? 0o755 : 0o555], ofItemAtPath: folder.path(percentEncoded: false))
	}

	private func notice(_ id: String, in workspace: WorkspaceModel) -> NoticeItem? {
		WorkspaceView(model: workspace, tour: GuidedTour(defaults: InMemoryDefaults())).notices.first { $0.id == id }
	}

	@Test func aFailedBackupsNoticeStaysClosedUntilABackupWorksAndThenFailsAgain() async throws {
		try await opened { workspace, backups in
			let id = NoticeDismissals.backup
			let settings = try #require(workspace.settings)
			_ = await settings.backUpNow()
			try #require(settings.backup.lastProblem == nil)
			#expect(notice(id, in: workspace) == nil)

			try locked(backups) { setWritable($0, false) }
			_ = await settings.backUpNow()
			let failed = try #require(notice(id, in: workspace))
			#expect(failed.kind == .error)
			failed.dismiss()
			#expect(notice(id, in: workspace) == nil)
			await workspace.refresh()
			await settings.refreshBackup()
			#expect(notice(id, in: workspace) == nil, "the same failure stays closed")

			try locked(backups) { setWritable($0, true) }
			_ = await settings.backUpNow()
			try #require(settings.backup.lastProblem == nil)
			#expect(notice(id, in: workspace) == nil)
			try locked(backups) { setWritable($0, false) }
			_ = await settings.backUpNow()
			#expect(notice(id, in: workspace)?.message == failed.message, "it failed again after working, in the same words")
		}
	}

	@Test func closingEveryNoticeNeverHidesTheFileGoingToTheTrash() async throws {
		try await opened { workspace, backups in
			let settings = try #require(workspace.settings)
			try locked(backups) { setWritable($0, false) }
			_ = await settings.backUpNow()
			let view = WorkspaceView(model: workspace, tour: GuidedTour(defaults: InMemoryDefaults()))
			for notice in view.notices { notice.dismiss() }
			#expect(view.notices.isEmpty)

			let file = try #require(workspace.overview?.document)
			let trash = backups.deletingLastPathComponent().appending(path: ".Trash", directoryHint: .isDirectory)
			try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
			let binned = trash.appending(path: file.lastPathComponent)
			for _ in 1...2 {
				try FileManager.default.moveItem(at: file, to: binned)
				#expect(await workspace.perform(.setBudget(month: Month(year: 2026, month: 11), categoryId: TakeoverJourneyTests.groceries, amount: 12_300)))
				await workspace.session?.retrySave()
				await workspace.refresh()
				#expect(workspace.trouble?.isCleared == false, "it takes over the window, closed notices or not")
				#expect(view.notices.isEmpty, "and is never one more notice to close")
				await workspace.putBackDocument()
				#expect(workspace.trouble == nil && workspace.alert == nil)
			}
		}
	}

	@Test func aFileWrittenAgainASecondTimeSaysSoAfterTheFirstNoticeWasClosed() async throws {
		try await opened { workspace, _ in
			let file = try #require(workspace.overview?.document)
			for (time, amount) in [("first", 12_300), ("second", 4_500)] as [(String, Int64)] {
				try FileManager.default.removeItem(at: file)
				#expect(await workspace.perform(.setBudget(month: Month(year: 2026, month: 11), categoryId: TakeoverJourneyTests.groceries, amount: amount)))
				await workspace.session?.retrySave()
				await workspace.refresh()
				let shown = try #require(notice("documentBanner", in: workspace), "the \(time) time")
				#expect(shown.kind == .info)
				shown.dismiss()
				await workspace.refresh()
				#expect(notice("documentBanner", in: workspace) == nil, "closed, it stays closed")
			}
		}
	}

	/// Every folder a backup writes into, so none is left it could use.
	private func locked(_ backups: URL, _ change: (URL) -> Void) throws {
		let inside = FileManager.default.enumerator(at: backups, includingPropertiesForKeys: [.isDirectoryKey])?.compactMap { $0 as? URL } ?? []
		for folder in inside + [backups] where (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { change(folder) }
	}
}
