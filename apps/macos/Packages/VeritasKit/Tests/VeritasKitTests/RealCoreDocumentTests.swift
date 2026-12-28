import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// D85 section 6, family 6, and the R-REL-3 and R-REL-6 promises of a budget
/// kept as a `.veritas` file, run against the real core.
struct RealCoreDocumentTests {
	let scratch: URL
	let documents: URL
	let library: CoreBudgetLibrary
	/// No timed save happens unless a test moves this clock.
	let clock = ManualSaveClock()

	init() throws {
		scratch = URL.temporaryDirectory.appending(path: "veritas-documents-\(UUID().uuidString)", directoryHint: .isDirectory)
		documents = scratch.appending(path: "Documents", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
		library = CoreBudgetLibrary(workingCopies: scratch.appending(path: "WorkingCopies", directoryHint: .isDirectory), device: "Test Mac", clock: clock.save)
	}

	private var root: URL {
		scratch.appending(path: "WorkingCopies", directoryHint: .isDirectory)
	}

	private var smallZip: URL {
		URL(filePath: #filePath)
			.deletingLastPathComponent()
			.appending(path: "../../../../../../fixtures/synthetic/small.zip")
			.standardizedFileURL
	}

	private static let household = NewBudget(
		name: "Household", currencyCode: "USD", numberStyle: .commaDot,
		accounts: [StartingAccount(name: "Checking", type: .checking, balance: 214_018)],
		hasRetirementPlan: false, hasHealthSavingsAccount: false
	)

	private static let permissionError = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)

	private func document(_ name: String) -> URL {
		documents.appending(path: "\(name).veritas")
	}

	private var bindings: [DocumentBinding] {
		library.workingCopies.all()
	}

	/// Another Mac, with working copies of its own.
	private func mac(_ name: String) -> CoreBudgetLibrary {
		CoreBudgetLibrary(workingCopies: scratch.appending(path: name, directoryHint: .isDirectory), device: name, clock: clock.save)
	}

	private func header(of url: URL) throws -> DocumentHeader {
		guard case .valid(let header) = try readDocumentHeader(path: url.path(percentEncoded: false)) else {
			throw DocumentError.refused("\(url.lastPathComponent) isn't a Veritas document")
		}
		return header
	}

	private func add(_ name: String, to session: any BudgetSession) async throws {
		_ = try await session.createAccount(NewAccount(name: name, kind: .checking, startingBalance: 0), loan: nil)
	}

	private func accounts(_ session: any BudgetSession) async throws -> Set<String> {
		Set(try await session.overview().accounts.map(\.name))
	}

	private func accounts(in file: URL, on mac: CoreBudgetLibrary) async throws -> Set<String> {
		let session = try await mac.open(document: file)
		let names = try await accounts(session)
		await session.close()
		return names
	}

	private func core(_ session: any BudgetSession) throws -> CoreBudgetSession {
		try #require(session as? CoreBudgetSession)
	}

	@Test func aCopyTakenAtAnyMomentWhileEditingIsOneWholeSavedGeneration() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let session = try core(try await library.createBudget(Self.household, saveAs: file))
		let copies = scratch.appending(path: "Copies", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
		let copier = Copier(file, into: copies)
		copier.start()

		for envelope in 0..<24 {
			try await add("Envelope \(envelope)", to: session)
			switch await session.saveDocument() {
			case .saved?, nil: continue
			case let outcome?:
				Issue.record("save \(envelope): \(outcome)")
			}
			break
		}
		await session.close()
		let log = try await copier.stop()
		let saved = try await accounts(in: file, on: mac("Final Check")).filter { $0.hasPrefix("Envelope ") }
		#expect(saved == Set((0..<24).map { "Envelope \($0)" }), "the file holds every envelope once the window closes")

		#expect(log.problems.isEmpty, "\(log.problems.prefix(5))")
		#expect(log.kept.count > 1, "the copies caught the file at \(log.kept.count) generation(s) in \(log.taken) copies")
		let lineage = try header(of: file).lineage
		for (generation, copy) in log.kept {
			#expect(lineage.contains(generation), "\(copy.lastPathComponent) carries a generation this Mac saved")
			let opened = try await mac("Check \(copy.lastPathComponent)").open(document: copy)
			#expect(try await opened.overview().readOnly == nil, "\(copy.lastPathComponent) opens and passes its checks")
			let envelopes = try await accounts(opened).filter { $0.hasPrefix("Envelope ") }
			#expect(envelopes == Set((0..<envelopes.count).map { "Envelope \($0)" }), "\(copy.lastPathComponent) is the budget as one save left it: \(envelopes.sorted())")
			await opened.close()
		}
	}

	@Test func aCrashAfterTheCoreRecordedASaveButBeforeTheBindingDidIsNoConflict() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let files = FaultyFiles()
		let crashing = CoreBudgetLibrary(workingCopies: root, files: files, device: "Test Mac", clock: clock.save)
		let session = try await crashing.createBudget(Self.household, saveAs: file)
		files.afterSwap = { throw SimulatedCrash() }
		try await add("Rainy day", to: session)
		await session.close()
		let landed = try header(of: file)
		let stranded = try #require(bindings.first)
		try #require(stranded.pendingGeneration == landed.generation)
		let workingCopy = try await Session.open(directory: library.workingCopies.folder(for: stranded.id).path(percentEncoded: false), today: "2026-11-18", cancel: CancelToken())
		try workingCopy.recordSaved(header: landed)
		try workingCopy.close()

		let relaunched = try await library.open(document: file)
		#expect(try await relaunched.overview().documentNotice == nil, "the core and the file agree; only the binding lagged")
		#expect(try await relaunched.overview().readOnly == nil)
		#expect(bindings.first?.pendingGeneration == nil)
		try await add("Holiday", to: relaunched)
		await relaunched.close()
		let saved = try header(of: file)
		#expect(saved.generation != landed.generation, "the next save went through")
		#expect(saved.lineage.contains(landed.generation))
		#expect(try await accounts(in: file, on: mac("Other Mac")).isSuperset(of: ["Rainy day", "Holiday"]))
	}

	@Test func a513WhileSyncBringsInAnotherMacsSaveIsNeverTakenForOurs() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let files = FaultyFiles()
		let library = CoreBudgetLibrary(workingCopies: root, files: files, device: "Test Mac", clock: clock.save)
		let session = try core(try await library.createBudget(Self.household, saveAs: file))
		let synced = scratch.appending(path: "Synced", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: synced, withIntermediateDirectories: true)
		let theirsFile = synced.appending(path: "Household.veritas")
		try FileManager.default.copyItem(at: file, to: theirsFile)
		let other = try await mac("Other Mac").open(document: theirsFile)
		try await add("From the other Mac", to: other)
		await other.close()
		let theirs = try Data(contentsOf: theirsFile)

		files.afterSwap = {
			try theirs.write(to: file, options: .atomic)
			throw Self.permissionError
		}
		files.faultsLeft = 1
		try await add("From this Mac", to: session)
		#expect(await session.saveDocument() == .stopped(.changedOnDisk(name: "Household")))
		await session.close()
		#expect(try Data(contentsOf: file) == theirs, "the other Mac's save is still there, byte for byte")
		#expect(library.workingCopies.all().map(\.stopped) == [.changedOnDisk])
		#expect(library.workingCopies.all().first?.closedCleanly == false, "this Mac's edit is only in the working copy")
	}

	@Test func a513OnTheRetryTooFailsTheSaveAndTheNextSaveStillLands() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let files = FaultyFiles()
		let library = CoreBudgetLibrary(workingCopies: root, files: files, device: "Test Mac", clock: clock.save)
		let session = try core(try await library.createBudget(Self.household, saveAs: file))
		let before = try Data(contentsOf: file)
		files.beforeSwap = { throw Self.permissionError }
		files.faultsLeft = 2
		try await add("Rainy day", to: session)
		let failed = await session.saveDocument()
		guard case .failed? = failed else {
			Issue.record("two 513s before the swap: \(String(describing: failed))")
			return
		}
		#expect(files.swaps == 1, "only the create's save swapped")
		#expect(try Data(contentsOf: file) == before)
		let binding = try #require(library.workingCopies.all().first)
		#expect(binding.pendingGeneration == nil)
		#expect(binding.stopped == nil)

		let retried = await session.saveDocument()
		#expect(retried == .saved(generation: try header(of: file).generation))
		await session.close()
		#expect(try await accounts(in: file, on: mac("Other Mac")).contains("Rainy day"))
	}

	@Test func editingAFinderCopyOfAnOpenBudgetNeverReachesTheOriginal() async throws {
		// R-REL-6: the lock is per binding, so the copy isn't locked out and the original keeps saving.
		defer { try? FileManager.default.removeItem(at: scratch) }
		let original = document("Household")
		let open = try core(try await library.createBudget(Self.household, saveAs: original))
		try await add("Before the copy", to: open)
		_ = await open.saveDocument()
		let copy = document("Household copy")
		try FileManager.default.copyItem(at: original, to: copy)

		let separate = try await library.openCopy(document: copy)
		#expect(try await separate.overview().readOnly == nil, "the original's lock isn't the copy's")
		try await add("Only in the copy", to: separate)
		await separate.close()
		#expect(try header(of: copy).budgetId != (try header(of: original)).budgetId)

		try await add("Only in the original", to: open)
		guard case .saved? = await open.saveDocument() else {
			Issue.record("the copy's saves stopped the original's")
			return
		}
		await open.close()

		let reopened = try await library.open(document: original)
		#expect(try await reopened.overview().documentNotice == nil)
		let inOriginal = try await accounts(reopened)
		await reopened.close()
		#expect(inOriginal.isSuperset(of: ["Before the copy", "Only in the original"]))
		#expect(!inOriginal.contains("Only in the copy"))
		let inCopy = try await accounts(in: copy, on: mac("Third Mac"))
		#expect(inCopy.isSuperset(of: ["Before the copy", "Only in the copy"]))
		#expect(!inCopy.contains("Only in the original"))
	}

	@Test func theSameZipImportedTwiceIsTwoBudgetsOpenAndEditedApart() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let first = try await library.importActualZip(smallZip, saveAs: document("Small"))
		let second = try await library.importActualZip(smallZip, saveAs: document("Small 2"))
		#expect(try await first.overview().readOnly == nil)
		#expect(try await second.overview().readOnly == nil, "each import has a lock of its own")
		#expect(try header(of: document("Small")).budgetId != (try header(of: document("Small 2"))).budgetId)
		#expect(Set(bindings.map(\.budgetID)).count == 2)
		try await add("Only in the second", to: second)
		await second.close()
		await first.close()
		#expect(try await accounts(in: document("Small"), on: library).contains("Only in the second") == false)
		#expect(try await accounts(in: document("Small 2"), on: mac("Other Mac")).contains("Only in the second"))
	}

	@Test func aReadOnlySecondWindowLeavesTheFirstWindowsLockAndUnsavedWorkAlone() async throws {
		// R-REL-6
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let files = FaultyFiles()
		let library = CoreBudgetLibrary(workingCopies: root, files: files, device: "Test Mac", clock: clock.save)
		let first = try core(try await library.createBudget(Self.household, saveAs: file))
		files.beforeSwap = { throw SimulatedCrash() }
		try await add("Rainy day", to: first)
		_ = await first.saveDocument()
		let before = try Data(contentsOf: file)

		let attempts = files.writes
		let second = try await library.open(document: file)
		#expect(try await second.overview().readOnly == .openElsewhere)
		#expect(try await second.overview().documentNotice == nil, "a read-only window has no save to fail")
		await second.close()
		#expect(files.writes == attempts, "the read-only window never tried to save")
		#expect(library.workingCopies.all().first?.closedCleanly == false, "the first window's edit still isn't in the file")
		#expect(try Data(contentsOf: file) == before, "the read-only window wrote nothing")

		let third = try await library.open(document: file)
		#expect(try await third.overview().readOnly == .openElsewhere, "closing the second window didn't let the lock go")
		await third.close()

		files.beforeSwap = nil
		#expect(await first.saveDocument() == .saved(generation: try header(of: file).generation))
		await first.close()
		#expect(library.workingCopies.all().first?.closedCleanly == true)
		#expect(try await accounts(in: file, on: mac("Other Mac")).contains("Rainy day"))
	}

	@Test func snapshotsFollowTheBudgetWhenItsFileIsReloadedAndARestoreIsSaved() async throws {
		// R-REL-3
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let here = try await library.createBudget(Self.household, saveAs: file)
		try await add("Before the export", to: here)
		_ = try await here.exportActualZip(to: scratch.appending(path: "export.zip"))
		let taken = try #require(try await here.snapshots().first { $0.reason == .export })
		try await add("After the export", to: here)
		await here.close()
		let firstFolder = library.workingCopies.folder(for: try #require(bindings.first).id)

		let other = try await mac("Other Mac").open(document: file)
		try await add("From the other Mac", to: other)
		await other.close()

		let reloaded = try await library.open(document: file)
		#expect(try await accounts(reloaded).contains("From the other Mac"), "the file moved on, so it was loaded afresh")
		#expect(bindings.count == 1)
		#expect(!FileManager.default.fileExists(atPath: firstFolder.path(percentEncoded: false)))
		#expect(try await reloaded.snapshots().map(\.id).contains(taken.id), "the snapshot came along with the budget")
		try await reloaded.restoreSnapshot(id: taken.id)
		let restored = try await accounts(reloaded)
		#expect(restored.contains("Before the export"))
		#expect(!restored.contains("After the export"))
		#expect(!restored.contains("From the other Mac"))
		await reloaded.close()
		#expect(bindings.first?.stopped == nil, "a restore saves onto the file's generation")
		#expect(try await accounts(in: file, on: mac("Third Mac")) == restored, "the restore reached the file")
	}

	@Test func exportingSavesTheDocumentFirst() async throws {
		// R-IO-2, D85 section 1: always save before an export.
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let session = try await library.createBudget(Self.household, saveAs: file)
		let created = try header(of: file)
		try await add("Rainy day", to: session)
		let zip = scratch.appending(path: "export.zip")
		_ = try await session.exportActualZip(to: zip)
		#expect(try header(of: file).generation != created.generation, "saved before the export, not on the 2 second timer")
		#expect(try await accounts(in: file, on: mac("Other Mac")).contains("Rainy day"))
		await session.close()
		let reimported = try await mac("Third Mac").importActualZip(zip, saveAs: document("Reimported"))
		#expect(try await accounts(reimported).contains("Rainy day"))
		await reimported.close()
	}
}

private struct SimulatedCrash: Error {}

/// Takes the copies on a thread of its own, so a loop of file copies never
/// holds one of the few threads Swift's tasks share.
private final class Copier: Thread, @unchecked Sendable {
	private let file: URL
	private let folder: URL
	private let log = Locked<CopyLog?>(nil)

	init(_ file: URL, into folder: URL) {
		self.file = file
		self.folder = folder
	}

	override func main() {
		log.set(CopyLog.copying(file, into: folder, until: { self.isCancelled }))
	}

	func stop() async throws -> CopyLog {
		cancel()
		while log.value == nil {
			try await Task.sleep(for: .milliseconds(10))
		}
		return try #require(log.value)
	}
}

/// Copies of one document taken back to back, as a sync client or a backup
/// might take them. Each copy is kept only if it's the first of its generation.
private struct CopyLog: Sendable {
	var kept: [String: URL] = [:]
	var problems: [String] = []
	var taken = 0

	static func copying(_ file: URL, into folder: URL, until done: () -> Bool) -> CopyLog {
		var log = CopyLog()
		for attempt in 0..<50_000 where !done() {
			let copy = folder.appending(path: "\(attempt).veritas")
			do {
				try FileManager.default.copyItem(at: file, to: copy)
			} catch {
				log.problems.append("copy \(attempt) failed: \(error.localizedDescription)")
				continue
			}
			log.taken += 1
			guard case .valid(let header)? = try? readDocumentHeader(path: copy.path(percentEncoded: false)) else {
				log.problems.append("copy \(attempt) isn't a whole document")
				continue
			}
			guard let first = log.kept[header.generation] else {
				log.kept[header.generation] = copy
				continue
			}
			if (try? Data(contentsOf: copy)) != (try? Data(contentsOf: first)) {
				log.problems.append("copy \(attempt) differs from \(first.lastPathComponent) at the same generation")
			}
			try? FileManager.default.removeItem(at: copy)
		}
		return log
	}
}
