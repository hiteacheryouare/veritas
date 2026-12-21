import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// The shared bridge folder's presence lock: only a window that really holds
/// it reads as "another window", and every other failure says what it is.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct BridgeSharedFolderJourneyTests {
	let root = URL.temporaryDirectory.appending(path: "veritas-bridge-journey-\(UUID().uuidString)", directoryHint: .isDirectory).appending(path: "bridge", directoryHint: .isDirectory)
	let defaults = UserDefaults(suiteName: "veritas-bridge-journey-\(UUID().uuidString)")!

	private func model(_ session: BridgeFakeSession) -> BridgeModel {
		BridgeModel(session: session, root: root, defaults: defaults, debounce: .milliseconds(60), inboxPoll: .milliseconds(40))
	}

	private func cleanUp() {
		try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
	}

	@Test func aPresenceFileLeftByAWindowThatCrashedDoesNotBlockTheNextOne() async throws {
		defer { cleanUp() }
		let folder = root.appending(path: "budget-1", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		do {
			let crashed = try holdBridgePresence(folder: folder.path(percentEncoded: false))
			_ = crashed
		}
		let left = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
		#expect(!left.isEmpty, "the crashed window's presence file is still on disk: \(left)")

		let model = model(BridgeFakeSession())
		await model.start()
		await model.turnOn()
		#expect(model.isOn && model.isEngaged)
		#expect(model.problem == nil)
	}

	@Test func whenTheOtherWindowLetsGoThisOneCanTurnOn() async throws {
		defer { cleanUp() }
		let folder = root.appending(path: "budget-1", directoryHint: .isDirectory)
		var other: BridgePresence? = try holdBridgePresence(folder: folder.path(percentEncoded: false))
		let model = model(BridgeFakeSession())
		await model.start()
		await model.turnOn()
		#expect(!model.isOn)
		#expect(model.problem == BridgeModel.sharedElsewhereProblem)

		other = nil
		_ = other
		await model.turnOn()
		#expect(model.isOn && model.isEngaged)
		#expect(model.problem == nil, "the old problem doesn't linger")
	}

	@Test func twoBudgetsShareTheFolderWithoutBlockingEachOther() async throws {
		defer { cleanUp() }
		let household = BridgeFakeSession()
		let cabin = BridgeFakeSession()
		cabin.id = "budget-2"
		let first = model(household)
		let second = model(cabin)
		await first.start()
		await second.start()
		await first.turnOn()
		await second.turnOn()
		#expect(first.isEngaged && second.isEngaged, "\(String(describing: first.problem)) \(String(describing: second.problem))")
	}

	@Test func aFileWhereTheBudgetsFolderGoesIsNotBlamedOnAnotherWindow() async throws {
		defer { cleanUp() }
		try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
		try Data("not a folder".utf8).write(to: root.appending(path: "budget-1"))
		let model = model(BridgeFakeSession())
		await model.start()
		await model.turnOn()
		#expect(!model.isOn)
		let problem = try #require(model.problem)
		#expect(problem != BridgeModel.sharedElsewhereProblem)
		withKnownIssue("a Cocoa error reaches the person as its debug description") {
			#expect(!problem.contains("Error Domain="), "\(problem)")
		}
	}
}
