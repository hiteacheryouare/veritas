import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// The lease while the core writes a rename's new name. The core is held at
/// that moment, so folder events and the core's answer land in a known order
/// instead of racing a real core that fails in microseconds.
struct DocumentWatchRenameTests {
	@Test func aLeaseMovedMidRenameGoesBackBesideTheFileWhenTheRenameIsUndone() async throws {
		let world = try await HeldRenameWorld.open()
		defer { world.remove() }
		let renaming = Task { try await world.saver.rename(to: "Our money") }
		await eventually { world.copy.isHeld }

		world.watching.send(.moved(from: world.document("Household"), to: world.document("Our money")))
		await world.watch.idle()
		#expect(try world.leaseFiles() == [".Our money.veritas.lease"], "a folder event mid-rename moves the lease beside the file")

		world.copy.finish(failing: true)
		await #expect(throws: DocumentError.io(DocumentWords.renameNotWritten("Household"))) { try await renaming.value }
		await eventually { (try? world.leaseFiles()) == [".Household.veritas.lease"] }
		#expect(try world.leaseFiles() == [".Household.veritas.lease"], "the file went back, so another Mac finds the lease beside it")
		#expect(try world.names() == ["Household.veritas"])
		await world.watch.stop()
		#expect(try world.leaseFiles().isEmpty)
	}

	@Test func whenTheFileCantGoBackTheLeaseFollowsItWithoutAFolderEvent() async throws {
		let world = try await HeldRenameWorld.open()
		defer { world.remove() }
		let renaming = Task { try await world.saver.rename(to: "Our money") }
		await eventually { world.copy.isHeld }
		#expect(try world.leaseFiles() == [".Household.veritas.lease"])

		try Data("a sync service's last copy".utf8).write(to: world.document("Household"))
		world.copy.finish(failing: true)
		do {
			_ = try await renaming.value
			Issue.record("the rename says the budget's name wasn't written")
		} catch DocumentError.renamedFileOnly(let name, let document) {
			#expect(name == "Our money")
			#expect(DocumentOpening.sameFile(document, world.document("Our money")))
		}
		await eventually { (try? world.leaseFiles()) == [".Our money.veritas.lease"] }
		#expect(try world.leaseFiles() == [".Our money.veritas.lease"], "the lease sits beside the file this window writes, not the sync copy")
		#expect(await world.saver.unwrittenName == "Our money")
		await world.watch.stop()
		#expect(try world.leaseFiles().isEmpty)
	}
}

private struct HeldRenameWorld {
	let root: URL
	let folder: URL
	let copy: HeldRename
	let saver: DocumentSaver
	let watch: DocumentWatch
	let watching: ManualFolderWatching

	static func open() async throws -> HeldRenameWorld {
		let root = URL.temporaryDirectory.appending(path: "veritas-held-rename-\(UUID().uuidString)", directoryHint: .isDirectory)
		let folder = root.appending(path: "Documents", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		try FileManager.default.createDirectory(at: root.appending(path: "Bindings/w"), withIntermediateDirectories: true)
		let real = try #require(realpath(folder.path(percentEncoded: false), nil))
		let canonical = URL(filePath: String(cString: real), directoryHint: .isDirectory)
		free(real)
		let household = canonical.appending(path: "Household.veritas")
		try Data("budget".utf8).write(to: household)
		let files = SystemDocumentFiles()
		let binding = DocumentBinding(
			id: "w", budgetID: "b", bookmark: try files.bookmark(for: household), documentPath: household.path(percentEncoded: false),
			lastGeneration: "g0", closedCleanly: false
		)
		let copy = HeldRename()
		let saver = DocumentSaver(binding: binding, store: BindingStore(root: root.appending(path: "Bindings", directoryHint: .isDirectory)), files: files, copy: copy)
		let watching = ManualFolderWatching()
		let watch = DocumentWatch(
			saver: saver, autosave: Autosave(saver: saver), files: files, watching: watching, clock: ManualLeaseClock().lease,
			device: "Test Mac", deviceID: "test-mac"
		) { _ in }
		await watch.start(folder: canonical)
		return HeldRenameWorld(root: root, folder: canonical, copy: copy, saver: saver, watch: watch, watching: watching)
	}

	func document(_ name: String) -> URL { folder.appending(path: "\(name).veritas") }

	func names() throws -> [String] {
		try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).filter { !$0.hasPrefix(".") }.sorted()
	}

	func leaseFiles() throws -> [String] {
		try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).filter { $0.hasSuffix(".lease") }.sorted()
	}

	func remove() {
		try? FileManager.default.removeItem(at: root)
	}
}

/// A working copy whose rename waits until the test says how it ends.
private final class HeldRename: DocumentWorkingCopy, @unchecked Sendable {
	private let held = Locked<CheckedContinuation<Bool, Never>?>(nil)

	var isHeld: Bool { held.value != nil }

	func writeDocument(to url: URL, device: String) async throws -> DocumentHeader {
		throw DocumentError.io("not written in this test")
	}

	func recordSaved(_ header: DocumentHeader) async throws {}

	func renamed(to name: String) async throws {
		let fails = await withCheckedContinuation { held.set($0) }
		if fails { throw DocumentError.io("the core couldn't take \(name)") }
	}

	func finish(failing: Bool) {
		var waiting: CheckedContinuation<Bool, Never>?
		held.update { held in
			waiting = held
			held = nil
		}
		waiting?.resume(returning: failing)
	}
}
