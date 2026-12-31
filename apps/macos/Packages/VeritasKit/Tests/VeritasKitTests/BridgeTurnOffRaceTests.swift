import Foundation
import Testing
import VeritasCore
import VeritasTestSupport
@testable import VeritasKit

/// A session whose read-model write and ingest can be held mid-flight. Both
/// create the bridge folder when it isn't there, the worst case for a turn-off
/// that doesn't wait for them.
final class HeldWriteSession: BudgetSession, @unchecked Sendable {
	let canExport = true
	@Guarded var hold = false
	@Guarded var writing = false
	@Guarded var finished = 0
	let ingestGate = HoldGate()
	var holdIngest: Bool {
		get { ingestGate.isClosed }
		set { ingestGate.isClosed = newValue }
	}
	@Guarded var ingesting = false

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
		while hold { try await Task.sleep(for: .milliseconds(5)) }
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		try Data("redacted budget".utf8).write(to: folder.appending(path: "ai-view.sqlite"))
		finished += 1
	}

	func ingestBridgeInbox(inbox: URL, refused: URL) async throws -> BridgeIngest {
		ingesting = true
		defer { ingesting = false }
		await ingestGate.pass()
		try FileManager.default.createDirectory(at: refused, withIntermediateDirectories: true)
		return BridgeIngest(taken: 0, refused: 0, change: Change(entities: [], everything: false))
	}
}

@MainActor
@Suite(.timeLimit(.minutes(5)))
struct BridgeTurnOffRaceTests {
	let root = URL.temporaryDirectory.appending(path: "veritas-bridge-race-\(UUID().uuidString)", directoryHint: .isDirectory).appending(path: "bridge", directoryHint: .isDirectory)
	let defaults = UserDefaults(suiteName: TestDefaults.suite("veritas-bridge-race"))!

	func settle(_ condition: @MainActor () -> Bool) async {
		for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
	}

	@Test
	func turningOffDuringAWriteLeavesNoReadModelBehind() async throws {
		let session = HeldWriteSession()
		let model = BridgeModel(session: session, root: root, defaults: defaults, debounce: .milliseconds(20), inboxPoll: .seconds(60))
		defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
		await model.start()
		await model.turnOn()
		let folder = try #require(model.folder)
		#expect(session.finished == 1)

		session.hold = true
		model.noteChange()
		await settle { session.writing }
		#expect(session.writing, "a write is in flight")

		await model.turnOff()
		#expect(!FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)), "turning off removes the folder")
		session.hold = false
		await settle { !session.writing }
		try? await Task.sleep(for: .milliseconds(50))

		#expect(!model.isOn)
		#expect(
			!FileManager.default.fileExists(atPath: folder.appending(path: "ai-view.sqlite").path(percentEncoded: false)),
			"the bridge is off, yet a read model is back on disk for AI apps to read"
		)
	}

	@Test func turningOffDuringAnIngestLeavesNoFolderBehind() async throws {
		let session = HeldWriteSession()
		let model = BridgeModel(session: session, root: root, defaults: defaults, debounce: .milliseconds(20), inboxPoll: .milliseconds(30))
		defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
		await model.start()
		await model.turnOn()
		let folder = try #require(model.folder)

		session.holdIngest = true
		try Data("{}".utf8).write(to: folder.appending(path: "inbox/one.json"))
		await settle { session.ingesting }
		#expect(session.ingesting, "an ingest is in flight")

		Task {
			try? await Task.sleep(for: .milliseconds(50))
			session.holdIngest = false
		}
		await model.turnOff()
		try? await Task.sleep(for: .milliseconds(100))
		#expect(!session.ingesting)
		#expect(!FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)), "the ingest finished before the folder went, and nothing brought it back")
		#expect(!model.isOn)
		#expect(model.problem == nil)
	}
}

/// The same races against the real core, which writes the read model off the
/// main actor. Each round starts a write and an ingest and turns the bridge off
/// at once. Whichever finishes first, the folder must be gone afterwards and
/// stay gone, so the outcome doesn't depend on how the rounds interleave.
@MainActor
@Suite(.timeLimit(.minutes(5)))
struct BridgeTurnOffRealCoreTests {
	@Test func turningOffWhileTheCoreWritesAndTakesInLeavesNothingBehind() async throws {
		try await RealBudget.with { budget in
			let session = try #require(try await budget.workspace.quietly { $0 })
			let root = budget.budgets.appending(path: "bridge", directoryHint: .isDirectory)
			let defaults = UserDefaults(suiteName: TestDefaults.suite("veritas-bridge-real-race"))!
			for round in 0..<8 {
				let model = BridgeModel(session: session, root: root, defaults: defaults, debounce: .zero, inboxPoll: .seconds(60))
				await model.start()
				await model.turnOn()
				let folder = try #require(model.folder)
				try #require(model.isEngaged, "round \(round): \(String(describing: model.problem))")
				try Data("not a proposal".utf8).write(to: folder.appending(path: "inbox/round.json"))

				let write = Task { await model.writeView() }
				let ingest = Task { await model.takeInInbox() }
				await Task.yield()
				await model.turnOff()
				await write.value
				await ingest.value
				try? await Task.sleep(for: .milliseconds(20))

				#expect(!model.isOn)
				#expect(!FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)), "round \(round): the folder came back")
				#expect(model.problem == nil, "round \(round): \(String(describing: model.problem))")
			}
		}
	}
}
