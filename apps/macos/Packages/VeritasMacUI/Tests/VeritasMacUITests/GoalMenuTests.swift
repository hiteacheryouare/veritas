import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// The Goal menu's items while a goal is selected and the page behind them reads its goals again.
/// Help's search points at a menu item, so the item has to stay the same one, and on.
@MainActor
@Suite(.serialized, .processGlobals)
struct GoalMenuTests {
	private final class Closed {
		var goals: [String] = []
		func hasRun() -> Bool { !goals.isEmpty }
	}

	private struct Items: View {
		let workspace: WorkspaceModel
		let goals: GoalsScreenModel
		let closed: Closed

		var body: some View {
			let _ = workspace.changeCount
			GoalMenuItems(actions: GoalActions(goals, close: { closed.goals.append($0.id) }, changeTarget: { _ in }, changeIcon: { _ in }), isCovered: workspace.isPageCovered)
		}
	}

	private func until(_ condition: () -> Bool) async -> Bool {
		for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
		return condition()
	}

	@Test func closeGoalStaysOnAndTheSameItemWhileThePageReadsAgain() async throws {
		_ = NSApplication.shared
		try await AppClock.$override.withValue(AppClock(day: "2026-11-15")) {
			let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
			await workspace.reopen(document: StubLaunch.budgetDocument)
			let goals = GoalsScreenModel(workspace: workspace), closed = Closed()
			await goals.load()
			let menu = NSHostingMenu(rootView: Items(workspace: workspace, goals: goals, closed: closed))
			let item = { menu.items.first { $0.title == "Close Goal…" } }
			let isOn = { menu.update(); return item()?.isEnabled == true }
			try #require(await until { item() != nil })
			#expect(!isOn(), "nothing is selected yet")

			goals.selection = "laptop"
			try #require(await until(isOn), "a selected goal can be closed")
			goals.selection = "tires"
			try #require(await until(isOn))
			let highlighted = try #require(item())

			for _ in 0..<20 {
				await goals.load()
				#expect(isOn(), "reading the goals again leaves it on")
				try? await Task.sleep(for: .milliseconds(20))
				#expect(isOn() && item() === highlighted, "and it's the item Help pointed at")
			}
			let index = menu.index(of: highlighted)
			try #require(index >= 0)
			menu.performActionForItem(at: index)
			_ = await until(closed.hasRun)
			#expect(closed.goals == ["tires"], "choosing it closes the selected goal")

			workspace.isTakeoverShown = true
			#expect(await until { !isOn() }, "a dialog over the page turns it off")
		}
	}
}
