import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
import VeritasTestSupport
@testable import VeritasMacUI

/// Return in the Close Goal dialog closes the goal, whether Return on the page or the Goal menu opened it.
/// The page can still hold the keys behind the dialog, so the Return goes to what holds them, not straight to the button.
@MainActor
@Suite(.serialized, .processGlobals)
struct GoalsReturnTests {
	@Test func returnInTheCloseDialogClosesAGoalOpenedFromThePage() async throws {
		try await AppClock.$override.withValue(AppClock(day: "2026-11-15")) {
			let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
			await workspace.reopen(document: StubLaunch.budgetDocument)
			let goals = GoalsScreenModel(workspace: workspace)
			await goals.load()
			let tires = try #require(goals.open.first { $0.id == "tires" })
			try #require(tires.isOpen && !tires.canRetarget, "Return on Winter tires opens Close Goal")
			let toasts = ToastCenter.held()
			let window = TakeoverWindow { GoalsScreen(workspace: workspace, goals: goals).environment(toasts) }
			defer { window.close() }
			await window.settle(0.5)
			goals.selection = tires.id

			await window.pressNow(.return)
			try #require(await window.until(10) { window.center.isActive }, "Return on the page opens the goal")
			await window.settle(1)

			await window.pressHeld(.return)
			#expect(await window.until(10) { toasts.current != nil }, "one Return in the dialog closes the goal")
			#expect(await window.until(10) { !window.center.isActive }, "and the dialog goes")
			await goals.load()
			#expect(goals.goals.first { $0.id == tires.id }?.state == .closed)
		}
	}
}

extension GoalsReturnTests {
	@Test func returnClosesAGoalFromTheGoalMenuInTheWholeWorkspace() async throws {
		try await AppClock.$override.withValue(AppClock(day: "2026-11-15")) {
			let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
			await workspace.reopen(document: StubLaunch.budgetDocument)
			workspace.go(to: .screen(.goals))
			let suite = TestDefaults.suite("veritas-goals-return")
			defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
			let defaults = try #require(UserDefaults(suiteName: suite))
			let toasts = ToastCenter.held()
			let menu = GoalMenu()
			let window = TakeoverWindow(size: CGSize(width: 1200, height: 800)) {
				CoveredWorkspace(model: workspace, tour: GuidedTour(defaults: defaults)).environment(toasts)
					.background { GoalMenu.Reader(menu: menu) }
			}
			defer { window.close() }
			try #require(await window.until(20) { menu.actions != nil }, "the Goals page is up")
			await window.settle(1)

			await window.pressNow(.down)
			await window.pressNow(.return)
			try #require(await window.until(10) { window.center.isActive }, "Return on the page changes the target")
			try await window.waitForTextFocus()
			try await window.selectAllAndType("1800")
			await window.press(.return)
			try #require(await window.until(10) { !window.center.isActive }, "Return saves the target")
			await window.settle(1)
			await window.pressNow(.right)
			await window.pressNow(.right)
			await window.settle(0.5)

			let close = try #require(menu.actions?.close, "Close Goal… is in the Goal menu")
			close()
			try #require(await window.until(10) { window.center.isActive }, "Close Goal… opens the dialog")
			await window.settle(1)

			await window.pressHeld(.return)
			#expect(await window.until(10) { toasts.current != nil }, "one Return in the dialog closes the goal")
			#expect(await window.until(10) { !window.center.isActive }, "and the dialog goes")
		}
	}
}

/// The workspace as its window shows it: covered, so disabled, while a dialog is up.
struct CoveredWorkspace: View {
	let model: WorkspaceModel
	let tour: GuidedTour
	@Environment(TakeoverCenter.self) private var center

	var body: some View {
		WorkspaceView(model: model, tour: tour)
			.onChange(of: center.isActive, initial: true) { _, active in model.isTakeoverShown = active }
	}
}

@MainActor
private final class GoalMenu {
	var actions: GoalActions?

	struct Reader: View {
		let menu: GoalMenu
		@FocusedValue(\.goalActions) private var actions

		var body: some View {
			menu.actions = actions
			return Color.clear
		}
	}
}
