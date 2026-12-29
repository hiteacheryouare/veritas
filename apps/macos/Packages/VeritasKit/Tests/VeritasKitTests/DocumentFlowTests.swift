import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

struct SaveScheduleTests {
	let start = ContinuousClock.now

	@Test func aSaveIsDueTwoSecondsAfterTheLastCommit() {
		var schedule = SaveSchedule()
		#expect(schedule.due == nil)
		schedule.committed(at: start)
		#expect(schedule.due == start + .seconds(2))
		schedule.committed(at: start + .seconds(1))
		#expect(schedule.due == start + .seconds(3), "a later commit pushes it back")
	}

	@Test func steadyEditingStillSavesWithin30Seconds() {
		var schedule = SaveSchedule()
		for second in 0..<40 {
			schedule.committed(at: start + .seconds(second))
		}
		#expect(schedule.due == start + .seconds(30))
	}

	@Test func commitsDuringASaveStayUnsavedAndTheir30SecondsStartThen() {
		var schedule = SaveSchedule()
		schedule.committed(at: start)
		let saveStarted = start + .seconds(2)
		schedule.committed(at: start + .seconds(3))
		schedule.saved(startedAt: saveStarted)
		#expect(schedule.hasUnsaved)
		#expect(schedule.due == start + .seconds(5))
		for second in 4..<60 {
			schedule.committed(at: start + .seconds(second))
		}
		#expect(schedule.due == saveStarted + .seconds(30))
	}

	@Test func aSaveThatCoversEveryCommitClearsTheSchedule() {
		var schedule = SaveSchedule()
		schedule.committed(at: start)
		schedule.saved(startedAt: start + .seconds(2))
		#expect(!schedule.hasUnsaved)
		#expect(schedule.due == nil)
	}
}

struct DocumentOpeningTests {
	static let here = URL(filePath: "/Users/me/Documents/Household.veritas")
	static let elsewhere = URL(filePath: "/Users/me/Desktop/Household copy.veritas")

	static func header(_ generation: String, lineage: [String], budget: String = "budget-1") -> DocumentHeader {
		DocumentHeader(budgetId: budget, generation: generation, lineage: [generation] + lineage, savedBy: "Mac", savedAt: nil, schemaVersion: 1)
	}

	static func binding(
		at url: URL = here,
		last: String? = "g2",
		pending: String? = nil,
		lineage: [String] = ["g2", "g1"],
		clean: Bool = true,
		stopped: DocumentStop? = nil
	) -> DocumentBinding {
		DocumentBinding(
			id: UUID().uuidString, budgetID: "budget-1", bookmark: Data(url.path.utf8), documentPath: url.path,
			lastGeneration: last, pendingGeneration: pending, lineage: lineage, closedCleanly: clean, stopped: stopped
		)
	}

	func plan(_ url: URL, _ header: DocumentHeader, _ bindings: [DocumentBinding], open: [DocumentBinding] = []) -> OpenPlan {
		DocumentOpening.plan(for: url, header: header, bindings: bindings, isOpen: open.contains) { URL(filePath: String(decoding: $0.bookmark, as: UTF8.self)) }
	}

	@Test func theFileTheWorkingCopyLastSawResumes() {
		let binding = Self.binding()
		#expect(plan(Self.here, Self.header("g2", lineage: ["g1"]), [binding]) == .resume(binding))
	}

	@Test func aFileCarryingThePendingSaveIsThisMacsOwnSave() {
		let binding = Self.binding(pending: "g3", clean: false)
		#expect(plan(Self.here, Self.header("g3", lineage: ["g2", "g1"]), [binding]) == .resumeLanded(binding))
	}

	@Test func aFileThatMovedOnFromACleanWorkingCopyReloads() {
		let binding = Self.binding()
		#expect(plan(Self.here, Self.header("g9", lineage: ["g2", "g1"]), [binding]) == .reload(replacing: binding))
	}

	@Test func aFileThatMovedOnWhileTheWorkingCopyHadUnsavedWorkIsAConflict() {
		let unsaved = Self.binding(clean: false)
		#expect(plan(Self.here, Self.header("g9", lineage: ["g2", "g1"]), [unsaved]) == .conflict(unsaved))
		let diverged = Self.binding()
		#expect(plan(Self.here, Self.header("g9", lineage: ["x1"]), [diverged]) == .conflict(diverged), "it holds nothing this Mac saved")
		let stopped = Self.binding(stopped: .changedOnDisk)
		#expect(plan(Self.here, Self.header("g9", lineage: ["g2"]), [stopped]) == .conflict(stopped), "a stopped working copy never reloads over itself")
	}

	@Test func aCopyHoldingNothingNewAsksToBecomeASeparateBudget() {
		let original = Self.binding()
		#expect(plan(Self.elsewhere, Self.header("g2", lineage: ["g1"]), [original]) == .copy(of: original))
		#expect(plan(Self.elsewhere, Self.header("g1", lineage: []), [original]) == .copy(of: original), "an older backup")
	}

	@Test func aCopyHoldingSavesThisMacNeverSawIsStopped() {
		let original = Self.binding()
		#expect(plan(Self.elsewhere, Self.header("g9", lineage: ["g2"]), [original]) == .diverged(from: original))
	}

	@Test func anotherBudgetWhereThisOneWasIsNeverAVersionOfIt() {
		let theirs = Self.header("g9", lineage: ["x1"], budget: "other")
		#expect(plan(Self.here, theirs, [Self.binding()]) == .fresh, "its last file had everything")
		for unsaved in [Self.binding(clean: false), Self.binding(stopped: .changedOnDisk)] {
			#expect(plan(Self.here, theirs, [unsaved]) == .replaced(unsaved))
			#expect(plan(Self.here, theirs, [unsaved], open: [unsaved]) == .fresh, "a window has its changes")
		}
	}

	@Test func unsavedChangesComeBeforeAnotherBudgetThisMacKnows() {
		let theirs = Self.header("c2", lineage: ["c1"], budget: "cabin")
		func cabin(at url: URL, clean: Bool = true) -> DocumentBinding {
			var known = Self.binding(at: url, last: "c2", lineage: ["c1"], clean: clean)
			known.budgetID = "cabin"
			return known
		}
		let unsaved = Self.binding(clean: false)
		for clean in [true, false] {
			let moved = cabin(at: Self.here, clean: clean), copied = cabin(at: Self.elsewhere, clean: clean)
			#expect(plan(Self.here, theirs, [moved, unsaved]) == .replaced(unsaved))
			#expect(plan(Self.here, theirs, [copied, unsaved]) == .replaced(unsaved))
			#expect(plan(Self.here, theirs, [moved, Self.binding()]) == .resume(moved), "nothing unsaved to bring back")
			#expect(plan(Self.here, theirs, [copied, Self.binding()]) == .copy(of: copied))
			#expect(plan(Self.here, theirs, [moved, unsaved], open: [unsaved]) == .resume(moved))
		}
		let landed = Self.binding(pending: "c2", clean: false)
		#expect(plan(Self.here, theirs, [landed]) == .resumeLanded(landed), "its own save, not another budget")
	}

	@Test func anUnknownBudgetIsFresh() {
		#expect(plan(Self.here, Self.header("g1", lineage: [], budget: "other"), [Self.binding(at: Self.elsewhere)]) == .fresh)
		#expect(plan(Self.here, Self.header("g1", lineage: []), []) == .fresh)
	}

	@Test func aNewBudgetsFirstSaveHasNoGenerationToCheck() {
		let new = Self.binding(last: nil, lineage: [])
		#expect(plan(Self.here, Self.header("g1", lineage: [], budget: "other"), [new]) == .fresh)
	}

	@Test func theSameFileBySymlinkOrDotsIsTheSameFile() {
		#expect(DocumentOpening.sameFile(URL(filePath: "/Users/me/Documents/../Documents/Household.veritas"), Self.here))
		#expect(!DocumentOpening.sameFile(Self.elsewhere, Self.here))
	}

	@Test func aSymlinkToTheBudgetIsTheBudget() throws {
		let folder = URL.temporaryDirectory.appending(path: "veritas-link-\(UUID().uuidString)", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: folder) }
		let budget = folder.appending(path: "Household.veritas")
		try Data([1]).write(to: budget)
		let link = folder.appending(path: "Budget.veritas")
		try FileManager.default.createSymbolicLink(at: link, withDestinationURL: budget)
		#expect(DocumentOpening.sameFile(link, budget))
		#expect(!DocumentOpening.sameFile(folder.appending(path: "Other.veritas"), budget))
		let relative = folder.appending(path: "Relative.veritas")
		try FileManager.default.createSymbolicLink(atPath: relative.path(percentEncoded: false), withDestinationPath: "Budget.veritas")
		#expect(DocumentOpening.sameFile(relative, budget), "a relative link to a link still reaches the budget")
	}
}

struct BindingStoreTests {
	@Test func aBindingIsWrittenWholeAndReadBack() throws {
		let root = URL.temporaryDirectory.appending(path: "veritas-bindings-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: root) }
		let store = BindingStore(root: root)
		let id = store.newID()
		try FileManager.default.createDirectory(at: store.folder(for: id), withIntermediateDirectories: true)
		var binding = DocumentBinding(id: id, budgetID: "b", bookmark: Data([1, 2]), documentPath: "/tmp/Household.veritas")
		try store.save(binding)
		binding.pendingGeneration = "g1"
		try store.save(binding)
		#expect(store.binding(id: id) == binding)
		#expect(store.all() == [binding])
		let leftovers = try FileManager.default.contentsOfDirectory(atPath: store.folder(for: id).path(percentEncoded: false))
		#expect(leftovers == [BindingStore.fileName], "no partial file is left beside it")
		store.remove(id: id)
		#expect(store.all().isEmpty)
	}

	@Test func aFolderWithoutABindingIsLeftOutAndLeftAlone() throws {
		let root = URL.temporaryDirectory.appending(path: "veritas-bindings-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: root) }
		let stray = root.appending(path: "half-built", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: stray, withIntermediateDirectories: true)
		#expect(BindingStore(root: root).all().isEmpty)
		#expect(FileManager.default.fileExists(atPath: stray.path(percentEncoded: false)))
	}
}

struct BackupMemoryTests {
	@Test func aBackupTheRunPrunedIsForgottenWhileTheOnesItKeptAreStillSeen() {
		var binding = DocumentBinding(id: "w", budgetID: "b", bookmark: Data([1]), documentPath: "/tmp/Home.veritas")
		binding.rememberBackup(generation: "g1", day: "2026-12-01", folder: "/backups/Home", pruned: [])
		binding.rememberBackup(generation: "g2", day: "2026-12-02", folder: "/backups/Home", pruned: [])
		binding.rememberBackup(generation: "other", day: "2026-12-01", folder: "/elsewhere/Home", pruned: [])

		binding.rememberBackup(generation: "g3", day: "2026-12-03", folder: "/backups/Home", pruned: ["2026-12-01"])

		#expect(!binding.hasSeen("g1"), "its file is gone")
		#expect(binding.hasSeen("g2"))
		#expect(binding.hasSeen("g3"))
		#expect(binding.hasSeen("other"), "another folder's copy isn't the run's to forget")
	}

	@Test func marksFromBeforeARenameMoveToTheRenamedFolderInsteadOfPilingUp() {
		var binding = DocumentBinding(id: "w", budgetID: "b", bookmark: Data([1]), documentPath: "/tmp/Home.veritas")
		binding.rememberBackup(generation: "g1", day: "2026-12-01", folder: "/backups/Home", pruned: [])
		binding.rememberBackup(generation: "g2", day: "2026-12-02", folder: "/backups/Home", pruned: [])

		binding.rememberBackup(generation: "g3", day: "2026-12-03", folder: "/backups/House", renamedFrom: "/backups/Home", pruned: ["2026-12-01"])

		#expect(Set(binding.backups?.map(\.folder) ?? []) == ["/backups/House/"])
		#expect(binding.backups?.map(\.day).sorted() == ["2026-12-02", "2026-12-03"])
	}

	@Test func aFinderDuplicateOfTheFolderKeepsItsOwnMarksWhenTheBudgetIsRenamed() {
		// The duplicate carries the marker, so only the folder the core renamed moves.
		var binding = DocumentBinding(id: "w", budgetID: "b", bookmark: Data([1]), documentPath: "/tmp/Home.veritas")
		binding.rememberBackup(generation: "g1", day: "2026-12-01", folder: "/backups/Home", pruned: [])
		binding.rememberBackup(generation: "kept", day: "2026-11-01", folder: "/backups/Archive", pruned: [])

		binding.rememberBackup(generation: "g2", day: "2026-12-02", folder: "/backups/House", renamedFrom: "/backups/Home/", pruned: ["2026-12-01"])

		#expect(!binding.hasSeen("g1"), "pruned under its new folder")
		#expect(binding.hasSeen("kept"), "the duplicate's copy is still in the duplicate")
		#expect(binding.backups?.first { $0.generation == "kept" }?.folder == "/backups/Archive/")
	}

	@Test func aRunThatFollowedARenameButWroteNoCopyStillMovesTheMarks() {
		// A full disk, say: the folder was renamed before the copy failed.
		var binding = DocumentBinding(id: "w", budgetID: "b", bookmark: Data([1]), documentPath: "/tmp/Home.veritas")
		binding.rememberBackup(generation: "g1", day: "2026-12-01", folder: "/backups/Home", pruned: [])

		binding.rememberBackup(generation: nil, day: "2026-12-02", folder: "/backups/House", renamedFrom: "/backups/Home", pruned: [])
		binding.rememberBackup(generation: "g3", day: "2026-12-03", folder: "/backups/House", pruned: ["2026-12-01"])

		#expect(!binding.hasSeen("g1"), "the renamed folder's pruning reaches it")
		#expect(binding.backups?.map(\.generation) == ["g3"])
	}

	@Test func aSecondRunTheSameDayInTheSameFolderReplacesThatDaysGeneration() {
		var binding = DocumentBinding(id: "w", budgetID: "b", bookmark: Data([1]), documentPath: "/tmp/Home.veritas")
		binding.rememberBackup(generation: "first", day: "2026-12-01", folder: "/backups/Home", pruned: [])
		binding.rememberBackup(generation: "second", day: "2026-12-01", folder: "/backups/Home", pruned: [])
		#expect(!binding.hasSeen("first"))
		#expect(binding.hasSeen("second"))
	}
}

struct SystemTrashTests {
	let files = SystemDocumentFiles()

	static let prefix = "veritas-trash-test-"

	/// Files an earlier run trashed and, crashing, never removed.
	private static func removeLeftovers() throws {
		let trash = try FileManager.default.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
		for name in (try? FileManager.default.contentsOfDirectory(atPath: trash.path(percentEncoded: false))) ?? [] where name.hasPrefix(prefix) {
			try? FileManager.default.removeItem(at: trash.appending(path: name))
		}
	}

	@Test func aFileMovedToTheTrashIsSeenThere() throws {
		try Self.removeLeftovers()
		let folder = URL.temporaryDirectory.appending(path: "veritas-trash-\(UUID().uuidString)", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: folder) }
		let file = folder.appending(path: "\(Self.prefix)\(UUID().uuidString).veritas")
		FileManager.default.createFile(atPath: file.path(percentEncoded: false), contents: Data("budget".utf8))
		#expect(!files.isInTrash(file))
		var trashed: NSURL?
		try FileManager.default.trashItem(at: file, resultingItemURL: &trashed)
		let inTrash = try #require(trashed as URL?)
		defer { try? FileManager.default.removeItem(at: inTrash) }
		#expect(files.isInTrash(inTrash))
	}

	@Test func anotherVolumesTrashIsSeenByName() {
		#expect(files.isInTrash(URL(filePath: "/Volumes/Backup/.Trashes/501/Household.veritas")))
		#expect(files.isInTrash(URL(filePath: "/Volumes/Backup/Users/me/.Trash/Household.veritas")))
		#expect(!files.isInTrash(URL(filePath: "/Volumes/Backup/Budgets/Household.veritas")))
	}
}

/// A sync provider swaps a new copy of the file in, inside a coordinated write,
/// while this Mac opens it again. Made outside a coordinated read, about one
/// bookmark in six failed as if the file couldn't be opened, and a reload that
/// hit one left the window with no budget open.
struct BookmarkDuringASwapTests {
	@Test func aBookmarkMadeWhileTheFileIsSwappedInSucceeds() throws {
		let folder = URL.temporaryDirectory.appending(path: "veritas-bookmark-\(UUID().uuidString)", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: folder) }
		let file = folder.appending(path: "Household.veritas")
		try Data(repeating: 0, count: 200_000).write(to: file)
		let files = SystemDocumentFiles()
		let swapping = Locked(true)
		let stopped = DispatchSemaphore(value: 0)
		let swapper = Thread {
			defer { stopped.signal() }
			var round: UInt8 = 0
			while swapping.value {
				round &+= 1
				guard let temp = try? files.replacementDirectory(for: file) else { continue }
				let incoming = temp.appending(path: file.lastPathComponent)
				try? Data(repeating: round, count: 200_000).write(to: incoming)
				try? files.replace(file, with: incoming) { _, _ in }
				try? FileManager.default.removeItem(at: temp)
			}
		}
		swapper.start()
		defer {
			swapping.set(false)
			stopped.wait()
		}
		var failures: [String] = []
		for _ in 0..<600 {
			do {
				_ = try files.bookmark(for: file)
			} catch {
				failures.append(error.localizedDescription)
			}
		}
		#expect(failures.isEmpty, "\(failures.count) of 600 bookmarks failed: \(Set(failures).sorted())")
	}

	/// The open plan and the folder watch tell the document from other files
	/// with `sameFile`. Mid-swap, resolving the file's own path can name the
	/// replacement directory the old copy is moved through, so a reopen took
	/// the document for a diverged copy of itself and opened the stale working copy.
	@Test func aFileIsStillItselfWhileItIsSwappedIn() throws {
		let folder = URL.temporaryDirectory.appending(path: "veritas-identity-\(UUID().uuidString)", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: folder) }
		let file = folder.appending(path: "Household.veritas")
		try Data(repeating: 0, count: 200_000).write(to: file)
		let files = SystemDocumentFiles()
		let swapping = Locked(true)
		let stopped = DispatchSemaphore(value: 0)
		let swapper = Thread {
			defer { stopped.signal() }
			var round: UInt8 = 0
			while swapping.value {
				round &+= 1
				guard let temp = try? files.replacementDirectory(for: file) else { continue }
				let incoming = temp.appending(path: file.lastPathComponent)
				try? Data(repeating: round, count: 200_000).write(to: incoming)
				try? files.replace(file, with: incoming) { _, _ in }
				try? FileManager.default.removeItem(at: temp)
			}
		}
		swapper.start()
		defer {
			swapping.set(false)
			stopped.wait()
		}
		let spelled = URL(filePath: file.path(percentEncoded: false))
		var mistaken = 0
		var keys: Set<String> = []
		for _ in 0..<50_000 {
			let (one, other) = (DocumentOpening.key(spelled), DocumentOpening.key(file))
			if one != other {
				mistaken += 1
				keys.formUnion([one, other])
			}
		}
		#expect(mistaken == 0, "\(mistaken) of 50,000 times the file was not itself: \(keys.sorted())")
	}

	/// The same through a symlink to the budget: the link is read, never
	/// resolved through the file it names, so the swap can't show through.
	@Test func aSymlinkedFileIsStillItselfWhileItsTargetIsSwappedIn() throws {
		let folder = URL.temporaryDirectory.appending(path: "veritas-identity-\(UUID().uuidString)", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: folder) }
		let file = folder.appending(path: "Household.veritas")
		try Data(repeating: 0, count: 200_000).write(to: file)
		let link = folder.appending(path: "Budget.veritas")
		try FileManager.default.createSymbolicLink(atPath: link.path(percentEncoded: false), withDestinationPath: file.lastPathComponent)
		let files = SystemDocumentFiles()
		let swapping = Locked(true)
		let stopped = DispatchSemaphore(value: 0)
		let swapper = Thread {
			defer { stopped.signal() }
			var round: UInt8 = 0
			while swapping.value {
				round &+= 1
				guard let temp = try? files.replacementDirectory(for: file) else { continue }
				let incoming = temp.appending(path: file.lastPathComponent)
				try? Data(repeating: round, count: 200_000).write(to: incoming)
				try? files.replace(file, with: incoming) { _, _ in }
				try? FileManager.default.removeItem(at: temp)
			}
		}
		swapper.start()
		defer {
			swapping.set(false)
			stopped.wait()
		}
		let expected = DocumentOpening.key(file)
		var mistaken = 0
		var keys: Set<String> = []
		for _ in 0..<50_000 {
			let key = DocumentOpening.key(link)
			if key != expected {
				mistaken += 1
				keys.insert(key)
			}
		}
		#expect(mistaken == 0, "\(mistaken) of 50,000 times the link was not the budget: \(keys.sorted())")
	}
}

struct DocumentNamesTests {
	@Test func aSavePanelSuggestsTheBudgetsName() {
		#expect(DocumentNames.suggestedFileName(for: "Household") == "Household.veritas")
		#expect(DocumentNames.suggestedFileName(for: "Rent/Utilities: 2026") == "Rent-Utilities- 2026.veritas")
		#expect(DocumentNames.suggestedFileName(for: "  ") == "Budget.veritas")
		#expect(DocumentNames.suggestedFileName(for: ".hidden") == "hidden.veritas")
	}

	@Test func aBudgetGoesByItsFileName() {
		#expect(DocumentNames.name(of: URL(filePath: "/x/Our money.veritas")) == "Our money")
		#expect(DocumentNames.name(of: URL(filePath: "/x/notes.txt")) == "notes.txt")
	}

	@Test func theWordsArePlain() {
		#expect(DocumentWords.notDownloaded("Household") == "Household hasn't finished downloading. Open it again once it has.")
		#expect(DocumentNotice.inTrash(name: "Household").message == "Household.veritas is in the Trash, so we stopped saving to it.")
		#expect(DocumentNotice.saveFailed(name: "Household", problem: "The disk is full.").stopsSaving == false)
		#expect(ErrorPresentation(DocumentError.refused("Veritas can't open Notes because it's a database, but not one Veritas made.")) == .alert(ErrorAlert(title: "We can't open this budget", message: "Veritas can't open Notes because it's a database, but not one Veritas made.")))
	}
}
