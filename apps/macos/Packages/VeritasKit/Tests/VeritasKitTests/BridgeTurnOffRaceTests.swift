import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// A session whose read-model write can be held mid-flight. Like the core's
/// `write_bridge_view`, a write creates the bridge folder when it isn't there
/// and leaves `ai-view.sqlite` in it.
final class HeldWriteSession: BudgetSession, @unchecked Sendable {
	let canExport = true
	@Guarded var hold = false
	@Guarded var writing = false
	@Guarded var finished = 0

	func overview() async throws -> BudgetOverview {
		BudgetOverview(name: "Household", document: URL(filePath: "/tmp/budget"), readOnly: nil, accountGroups: [])
	}
	func undo() async throws {}
	func redo() async throws {}
	func maintain() async throws {}
	func exportActualZip(to destination: URL) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}
	func budgetId() async throws -> String? { "budget-1" }

	func writeBridgeView(folder: URL, options: AiSnapshotOptions, today: String, asOf: String) async throws {
		writing = true
		while hold { try await Task.sleep(for: .milliseconds(5)) }
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		try Data("redacted budget".utf8).write(to: folder.appending(path: "ai-view.sqlite"))
		writing = false
		finished += 1
	}

	func ingestBridgeInbox(inbox: URL, refused: URL) async throws -> BridgeIngest {
		BridgeIngest(taken: 0, refused: 0, change: Change(entities: [], everything: false))
	}
}

@MainActor
struct BridgeTurnOffRaceTests {
	let root = URL.temporaryDirectory.appending(path: "veritas-bridge-race-\(UUID().uuidString)", directoryHint: .isDirectory).appending(path: "bridge", directoryHint: .isDirectory)
	let defaults = UserDefaults(suiteName: "veritas-bridge-race-\(UUID().uuidString)")!

	func settle(_ condition: @MainActor () -> Bool) async {
		for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
	}

	@Test(.disabled("BUG: turnOff deletes bridge/<id>/ without waiting for a read-model write already in flight; the write then recreates the folder and ai-view.sqlite, so a configured AI app can read the budget after the bridge was turned off"))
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
}
