import Foundation
import Testing
import VeritasCore
import VeritasTestSupport
@testable import VeritasKit

/// Like HeldWriteSession, but a held write or ingest runs on through a cancel,
/// as the core's synchronous calls do once they have started.
final class CoreLikeHeldSession: BudgetSession, @unchecked Sendable {
	let canExport = true
	let writeGate = HoldGate()
	let ingestGate = HoldGate()
	var holdWrite: Bool {
		get { writeGate.isClosed }
		set { writeGate.isClosed = newValue }
	}
	var holdIngest: Bool {
		get { ingestGate.isClosed }
		set { ingestGate.isClosed = newValue }
	}
	@Guarded var writing = false
	@Guarded var written = 0
	@Guarded var ingesting = false
	@Guarded var ingestsOverlapped = false
	@Guarded var ingested = 0
	@Guarded var ingestFailure: (any Error)?

	func overview() async throws -> BudgetOverview {
		BudgetOverview(name: "Household", document: URL(filePath: "/tmp/budget"), readOnly: nil, accountGroups: [])
	}
	func undo() async throws {}
	func redo() async throws {}
	func maintain() async throws {}
	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}
	func budgetId() async throws -> String? { "budget-1" }

	func writeBridgeView(folder: URL, options: AiSnapshotOptions, today: String, asOf: String) async throws {
		writing = true
		defer { writing = false }
		await writeGate.pass()
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		try Data("redacted budget".utf8).write(to: folder.appending(path: "ai-view.sqlite"))
		written += 1
	}

	func ingestBridgeInbox(inbox: URL, refused: URL) async throws -> BridgeIngest {
		if let ingestFailure { throw ingestFailure }
		if ingesting { ingestsOverlapped = true }
		ingesting = true
		defer { ingesting = false }
		await ingestGate.pass()
		let files = try FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil)
		for file in files { try FileManager.default.removeItem(at: file) }
		ingested += 1
		return BridgeIngest(taken: UInt32(files.count), refused: 0, change: Change(entities: [], everything: false))
	}
}

@MainActor
@Suite(.timeLimit(.minutes(5)))
struct BridgeReadOnlyTransitionTests {
	let session = CoreLikeHeldSession()
	let root = URL.temporaryDirectory.appending(path: "veritas-bridge-ro-\(UUID().uuidString)", directoryHint: .isDirectory).appending(path: "bridge", directoryHint: .isDirectory)
	let defaults = UserDefaults(suiteName: TestDefaults.suite("veritas-bridge-ro"))!

	func model(isWritable: @escaping @MainActor () -> Bool) -> BridgeModel {
		BridgeModel(session: session, root: root, defaults: defaults, debounce: .milliseconds(20), inboxPoll: .seconds(60), isWritable: isWritable)
	}

	func settle(_ condition: @MainActor () -> Bool) async {
		for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
	}

	func presenceIsFree(_ folder: URL) -> Bool {
		(try? holdBridgePresence(folder: folder.path(percentEncoded: false))) != nil
	}

	func viewExists(_ folder: URL) -> Bool {
		FileManager.default.fileExists(atPath: folder.appending(path: "ai-view.sqlite").path(percentEncoded: false))
	}

	func cleanUp() {
		session.writeGate.open()
		session.ingestGate.open()
		try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
	}

	@Test func aWriteInFlightFinishesBeforeTheLockIsReleasedAndTheViewGoes() async throws {
		var writable = true
		let model = model(isWritable: { writable })
		defer { model.stop(); cleanUp() }
		await model.start()
		await model.turnOn()
		let folder = try #require(model.folder)
		let written = session.written

		session.holdWrite = true
		model.noteChange()
		await settle { session.writing }
		try #require(session.writing)
		writable = false
		let stopping = Task { await model.becameReadOnly() }
		try? await Task.sleep(for: .milliseconds(100))
		#expect(!presenceIsFree(folder), "the lock is held while the write is in flight")
		session.holdWrite = false
		await stopping.value

		#expect(session.written == written + 1, "the write in flight finished")
		#expect(presenceIsFree(folder), "then the lock is released for another window")
		#expect(!viewExists(folder), "and AI apps have no view to read")
		#expect(model.isOn)
		#expect(model.problem == "AI apps can't use this budget while it's read-only.")
	}

	@Test func anIngestInFlightFinishesBeforeTheLockIsReleased() async throws {
		var writable = true
		let model = model(isWritable: { writable })
		defer { model.stop(); cleanUp() }
		await model.start()
		await model.turnOn()
		let folder = try #require(model.folder)
		let inbox = folder.appending(path: "inbox", directoryHint: .isDirectory)
		try Data("{}".utf8).write(to: inbox.appending(path: "one.json"))

		session.holdIngest = true
		let taking = Task { await model.takeInInbox() }
		await settle { session.ingesting }
		try #require(session.ingesting)
		writable = false
		let stopping = Task { await model.becameReadOnly() }
		try? await Task.sleep(for: .milliseconds(100))
		#expect(!presenceIsFree(folder), "the lock is held while the ingest is in flight")
		session.holdIngest = false
		await stopping.value
		await taking.value

		#expect(session.ingested == 1, "the ingest in flight finished")
		#expect(presenceIsFree(folder))
		#expect(!model.isEngaged)
	}

	@Test func aSecondInboxPassWaitsForTheOneInFlight() async throws {
		var writable = true
		let model = model(isWritable: { writable })
		defer { model.stop(); cleanUp() }
		await model.start()
		await model.turnOn()
		let folder = try #require(model.folder)
		try Data("{}".utf8).write(to: folder.appending(path: "inbox/one.json"))

		session.holdIngest = true
		let first = Task { await model.takeInInbox() }
		await settle { session.ingesting }
		try #require(session.ingesting)
		let second = Task { await model.takeInInbox() }
		try? await Task.sleep(for: .milliseconds(50))
		writable = false
		let stopping = Task { await model.becameReadOnly() }
		try? await Task.sleep(for: .milliseconds(50))
		session.holdIngest = false
		await stopping.value
		await first.value
		await second.value

		#expect(!session.ingestsOverlapped && session.ingested == 1)
		#expect(presenceIsFree(folder) && !model.isEngaged)
	}

	@Test func writableAgainBeforeTheWriteInFlightEndsRestartsSharing() async throws {
		var writable = true
		let model = model(isWritable: { writable })
		defer { model.stop(); cleanUp() }
		await model.start()
		await model.turnOn()
		let folder = try #require(model.folder)

		session.holdWrite = true
		model.noteChange()
		await settle { session.writing }
		try #require(session.writing)

		writable = false
		let stopping = Task { await model.becameReadOnly() }
		await settle { !model.isEngaged }
		writable = true
		await model.becameWritable()
		session.holdWrite = false
		await stopping.value
		await settle { model.isEngaged }

		#expect(model.isEngaged, "the window can write, so it shares the budget again")
		#expect(model.problem == nil, "problem: \(String(describing: model.problem))")
		#expect(!presenceIsFree(folder), "and it holds the presence lock while it does")
		#expect(viewExists(folder))
	}

	@Test func aReadOnlyWindowCanTurnSharingOff() async throws {
		var writable = true
		let model = model(isWritable: { writable })
		defer { model.stop(); cleanUp() }
		await model.start()
		await model.turnOn()
		let folder = try #require(model.folder)
		writable = false
		await model.becameReadOnly()
		#expect(model.isOn)

		await model.turnOff()
		#expect(!model.isOn)
		#expect(model.problem == nil)
		#expect(!defaults.bool(forKey: BridgeModel.onKey("budget-1")))
		#expect(!FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)), "a client set up earlier finds nothing")
		#expect(presenceIsFree(folder))
	}

	@Test func theCoreSayingReadOnlyStopsSharingAndTellsTheWindow() async throws {
		var told: [ReadOnlyKind] = []
		let model = model(isWritable: { true })
		model.onReadOnly = { told.append($0) }
		defer { model.stop(); cleanUp() }
		await model.start()
		await model.turnOn()
		let folder = try #require(model.folder)
		try Data("{}".utf8).write(to: folder.appending(path: "inbox/one.json"))

		session.ingestFailure = FfiError.ReadOnly(reason: .openElsewhere)
		await model.takeInInbox()
		#expect(told == [.openElsewhere])
		#expect(!model.isEngaged)
		#expect(model.problem == "AI apps can't use this budget while it's read-only.")
		#expect(presenceIsFree(folder))
		#expect(!viewExists(folder))

		session.ingestFailure = nil
		await model.becameWritable()
		#expect(model.isEngaged, "the window said it can write again")
	}
}
