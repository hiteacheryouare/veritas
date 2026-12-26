import Foundation
import Testing
@testable import VeritasKit

@MainActor
struct NoticeDismissalsTests {
	private final class Store {
		var kept: [String: String] = [:]
	}

	private func opened(_ store: Store) -> NoticeDismissals {
		NoticeDismissals(kept: store.kept) { store.kept = $0 }
	}

	@Test func aNoticeClosedForThisOpeningIsBackTheNextTime() {
		let store = Store()
		let first = opened(store)
		first.dismiss("readOnly", saying: "It's read-only.", lasts: .thisOpening)
		#expect(first.hides("readOnly", saying: "It's read-only."))
		#expect(!opened(store).hides("readOnly", saying: "It's read-only."))
	}

	@Test func aClosedNoticeStaysGoneUntilItHasSomethingNewToSay() {
		let store = Store()
		opened(store).dismiss("backup", saying: "The disk is full.|2026-11-10", lasts: .untilItChanges)
		let later = opened(store)
		#expect(later.hides("backup", saying: "The disk is full.|2026-11-10"))
		#expect(!later.hides("backup", saying: "The disk is full.|2026-11-11"), "it failed again the next day")
		#expect(!later.hides("schedule", saying: "The disk is full.|2026-11-10"), "another notice saying the same is its own")
	}

	@Test func theThirdCloseIsForGoodAndSolvingItStartsOver() {
		let store = Store()
		for opening in 1...3 {
			let dismissals = opened(store)
			#expect(!dismissals.hides("folder", saying: "Choose a folder."), "opening \(opening)")
			dismissals.dismiss("folder", saying: "Choose a folder.", lasts: .openings(3))
			#expect(dismissals.hides("folder", saying: "Choose a folder."))
		}
		#expect(opened(store).hides("folder", saying: "Choose a folder."))
		opened(store).restore("folder")
		#expect(!opened(store).hides("folder", saying: "Choose a folder."))
		#expect(store.kept.isEmpty)
	}

	@Test func whatIsStoredNeverHoldsTheMessage() {
		let store = Store()
		opened(store).dismiss("backup", saying: "Can't write to /Volumes/Cedar.", lasts: .untilItChanges)
		#expect(!store.kept.description.contains("Cedar"))
	}

	/// The drive with the backup folder comes back and is pulled out again in one opening.
	@Test func anUnreachableBackupFolderIsNewsAgainOnceItWasBack() async throws {
		let scratch = URL.temporaryDirectory.appending(path: "veritas-notices-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: scratch) }
		let (library, panels) = RealBudget.library(in: scratch)
		let local = InMemoryBudgetSettings()
		try local.rememberBackupFolder(scratch.appending(path: "Backups", directoryHint: .isDirectory))
		local.setFoldersReachable(false)
		let workspace = WorkspaceModel(library: library, localSettings: local, format: MoneyFormat(), panels: panels, preferences: InMemoryDefaults())
		await workspace.importActualZip(RealBudget.fixture("small"))
		let settings = try #require(workspace.settings)
		let notice = NoticeDismissals.backupFolderUnavailable, words = BackupWords.folderUnavailable
		#expect(settings.folderIsUnavailable)
		workspace.dismissals.dismiss(notice, saying: words, lasts: .thisOpening)
		await settings.connectBackupFolder()
		#expect(workspace.dismissals.hides(notice, saying: words), "still the same problem")

		local.setFoldersReachable(true)
		await settings.connectBackupFolder()
		local.setFoldersReachable(false)
		await settings.connectBackupFolder()
		#expect(settings.folderIsUnavailable)
		#expect(!workspace.dismissals.hides(notice, saying: words), "it was solved, so this is a new one")
		await workspace.closeBudget()
	}
}
