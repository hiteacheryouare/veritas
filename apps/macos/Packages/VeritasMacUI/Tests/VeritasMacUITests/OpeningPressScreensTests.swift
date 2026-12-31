import AppKit
import SwiftUI
import Testing
import VeritasCore
@testable import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The press that opens a plan never answers it, and neither does a quick second one.
@MainActor
@Suite(.serialized, .processGlobals)
struct OpeningPressScreensTests {
	private typealias Press = ConfirmButtonPressTests

	@MainActor
	private final class Closed {
		var isClosed = false
		func close() { isClosed = true }
	}

	private func screen(asksFirst: Bool = true) async throws -> BudgetScreenModel {
		let workspace = try await InterestScreens.workspace(.plain)
		_ = await workspace.report { ($0 as? StubSession)?.budget.asksFirst = asksFirst }
		let screen = BudgetScreenModel(workspace: workspace, month: StubBudget.month)
		await screen.load()
		return screen
	}

	@Test func twoQuickReturnsNeverHoldPastThePlan() async throws {
		try await InterestScreens.on {
			try await PinnedClock.hold { clock in
				let screen = try await screen(), closed = Closed()
				let window = TakeoverWindow { HoldPopover(screen: screen, toBudget: 5_000, close: closed.close) }
				defer { window.close() }
				await window.settle(0.6)
				let steps = screen.workspace.stepCount
				clock.moveOn()
				await clock.press(.return, in: window)
				_ = try await Press.find("toBudget.confirm", in: window)
				await clock.pressAgain(.return, in: window)
				#expect(!closed.isClosed && screen.holdConfirming != nil && screen.workspace.stepCount == steps, "nobody has read the plan yet")

				clock.moveOn()
				await clock.press(.return, in: window)
				#expect(await window.until(20) { closed.isClosed && screen.workspace.stepCount == steps + 1 }, "a Return of its own holds it")
			}
		}
	}

	@Test(arguments: ["toBudget.assign", "toBudget.fundGoals"]) func thePressThatShowsAPlanNeverConfirmsItOrAnotherOne(_ action: String) async throws {
		try await InterestScreens.on {
			try await PinnedClock.hold { clock in
				let screen = try await screen(), closed = Closed()
				let window = TakeoverWindow { ToBudgetActionsPopover(screen: screen, close: closed.close, moveToCategory: {}) }
				defer { window.close() }
				await window.settle(0.6)
				let steps = screen.workspace.stepCount
				clock.moveOn()
				try await clock.press(on: action, in: window)
				_ = try await Press.find("toBudget.confirm", in: window)
				await clock.pressAgain(.return, in: window)
				#expect(!closed.isClosed && screen.workspace.stepCount == steps, "nobody has read the plan yet")

				let shown = try #require(screen.planToConfirm)
				try #require(await screen.workspace.perform(.setBudget(month: StubBudget.month, categoryId: "hobbies", amount: 0)))
				clock.moveOn()
				await clock.press(.return, in: window)
				#expect(await window.until(20) { screen.planToConfirm != nil && screen.planToConfirm != shown }, "the new plan is there to read")
				await clock.pressAgain(.return, in: window)
				#expect(!closed.isClosed && screen.workspace.stepCount == steps + 1, "only the change made meanwhile is written")

				clock.moveOn()
				await clock.press(.return, in: window)
				#expect(await window.until(20) { closed.isClosed && screen.workspace.stepCount == steps + 2 }, "a Return of its own confirms the plan it read")
			}
		}
	}

	@Test func thePressThatOpensApplyRuleNeverAppliesIt() async throws {
		try await InterestScreens.on {
			try await PinnedClock.hold { clock in
				let workspace = try await InterestScreens.workspace(.plain)
				let model = RulesModel(workspace: workspace)
				await model.load()
				await model.preview(.saved(ruleId: "amazon"))
				try #require(model.applying?.selected.isEmpty == false)
				let steps = workspace.stepCount
				let window = TakeoverWindow { PresentedOnce(size: .medium) { RuleApplySheet(model: model) } }
				defer { window.close() }
				_ = try await Press.enabled("applyRule.apply", in: window)
				await clock.pressAgain(.return, in: window)
				#expect(model.applying != nil && workspace.stepCount == steps, "nobody has read the rows yet")

				clock.moveOn()
				await clock.press(.return, in: window)
				#expect(await window.until(20) { model.applying == nil && workspace.stepCount == steps + 1 }, "a Return of its own applies it")
			}
		}
	}
}
