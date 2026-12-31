import AppKit
import Testing
@testable import VeritasKit
@testable import VeritasMacUI
import VeritasTestSupport

/// Quitting with a deleted budget open, through the app delegate macOS asks.
@MainActor
@Suite(.serialized)
struct QuitQuestionTests {
	@Test func aYesToAQuitThatNeverHappensIsAskedForAgain() async throws {
		let suite = TestDefaults.suite("veritas-quit-question")
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		defaults.set("deleted", forKey: "VeritasStubTrouble")
		var library = StubLibrary(readOnly: nil, importError: nil)
		library.troubles = StubTroubles(defaults: defaults)
		let workspace = WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		try #require(workspace.asksBeforeQuitting)
		OpenWorkspaces.shared.add(workspace, in: WindowBox())

		let delegate = VeritasAppDelegate()
		var ignored = 0
		delegate.terminate = { _ in ignored += 1 }
		for quit in 1...2 {
			try #require(delegate.applicationShouldTerminate(.shared) == .terminateCancel, "quit \(quit) asks first")
			try #require(await until { workspace.isAskingToReplaceDeleted }, "quit \(quit) shows the question")
			workspace.answerReplacingDeleted(true)
			try #require(await until { ignored == quit }, "the yes starts quit \(quit) again")
		}
		await workspace.closeBudget()
	}

	private func until(_ condition: () -> Bool) async -> Bool {
		let deadline = ContinuousClock.now + .seconds(30)
		while !condition(), ContinuousClock.now < deadline {
			turnRunLoop()
			try? await Task.sleep(for: .milliseconds(10))
		}
		return condition()
	}

	private func turnRunLoop() { RunLoop.main.run(until: .now.addingTimeInterval(0.01)) }
}
