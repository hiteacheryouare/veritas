import Foundation
import Testing
@testable import VeritasMacUI

/// XCUITest kills the app, so the quit-time cleanup never runs: the next
/// stub launch has to clear the stub's folder from the shared bridge.
struct StubBridgeCleanupTests {
	private func sharedRootWithLeftover() throws -> (root: URL, leftover: URL) {
		let root = URL.temporaryDirectory.appending(path: "veritas-stub-bridge-\(UUID().uuidString)", directoryHint: .isDirectory)
		let leftover = root.appending(path: StubProposals.budgetId, directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)
		try Data("{}".utf8).write(to: leftover.appending(path: "model.json"))
		return (root, leftover)
	}

	@Test func aStubLaunchClearsWhatAKilledRunLeftEvenWithoutSharingTheFolder() throws {
		let (root, leftover) = try sharedRootWithLeftover()
		defer { try? FileManager.default.removeItem(at: root) }
		let other = root.appending(path: "a-real-budget", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)

		#expect(LaunchEnvironment.removeLeftoverStubBridge(isStub: true, root: root))
		#expect(!FileManager.default.fileExists(atPath: leftover.path(percentEncoded: false)))
		#expect(FileManager.default.fileExists(atPath: other.path(percentEncoded: false)), "a real budget's folder is never touched")
	}

	@Test func aRealLaunchNeverTouchesTheStubsFolder() throws {
		let (root, leftover) = try sharedRootWithLeftover()
		defer { try? FileManager.default.removeItem(at: root) }

		#expect(!LaunchEnvironment.removeLeftoverStubBridge(isStub: false, root: root))
		#expect(FileManager.default.fileExists(atPath: leftover.path(percentEncoded: false)))
	}
}
