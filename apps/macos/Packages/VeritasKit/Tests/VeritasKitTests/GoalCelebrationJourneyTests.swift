import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// CEL-3 against the real core, whose commit announcements arrive on their own
/// task: when the person's own budget edit reaches a goal, the Goals screen
/// reloads into "reached" while the window still counts that edit as theirs,
/// so the ring can celebrate. Undo and redo cross the same line and never count.
@MainActor
struct GoalCelebrationJourneyTests {
	@Test func reachingAGoalByHandCountsAsTheOwnEditAndUndoOrRedoNeverDoes() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let goals = await budget.goalsScreen()
			#expect(await goals.create(name: "Bike", target: 90_000, date: nil, icon: "bicycle", color: nil))
			let bike = try #require(goals.open.first { $0.name == "Bike" })
			#expect(bike.state == .active)

			let screen = await budget.screen(BudgetScreenModel.currentMonth())
			screen.beginEditing(bike.categoryId)
			screen.editing?.type("900")
			await screen.commitEditing()
			await goals.load()
			#expect(goals.goals.first { $0.id == bike.id }?.state == .reached)
			#expect(Celebrations.goalReached(from: bike.state, to: .reached))
			#expect(workspace.isRightAfterOwnEdit, "the reload that shows the goal reached still counts as the person's edit")
			try await Task.sleep(for: .milliseconds(300))
			await workspace.refresh()
			#expect(workspace.isRightAfterOwnEdit, "the core's own announcement of that commit doesn't count as someone else's change")

			await workspace.undo()
			await goals.load()
			#expect(goals.goals.first { $0.id == bike.id }?.state == .active)
			#expect(!workspace.isRightAfterOwnEdit)

			await workspace.redo()
			await goals.load()
			#expect(goals.goals.first { $0.id == bike.id }?.state == .reached)
			#expect(!workspace.isRightAfterOwnEdit, "redo reaches the goal again without a celebration")
		}
	}
}
