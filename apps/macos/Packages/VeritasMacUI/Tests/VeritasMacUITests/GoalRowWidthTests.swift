import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The goal cards under To Budget span the card's width and share its edges,
/// with the sidebar shown or collapsed (the hand check found them centred and
/// narrower once the sidebar collapsed).
@MainActor
@Suite(.serialized)
struct GoalRowWidthTests {
	@MainActor final class Frames {
		var byID: [String: CGRect] = [:]
	}

	@Test(arguments: [1470.0, 1028.0, 760.0])
	func theGoalsLineUpWithTheToBudgetCard(page: Double) async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		workspace.chooseMonthCount(1)
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let screen = BudgetScreenModel(workspace: workspace, month: StubBudget.month)
		await screen.load()
		try #require(screen.goals.count >= 2, "the stub budget has two goals to show")
		let frames = Frames()
		let host = NSHostingView(rootView: BudgetScreen(workspace: workspace, screen: screen)
			.environment(\.frameReported) { id, frame in frames.byID[id] = frame }
			.frame(width: page, height: 900))
		let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: page, height: 900), styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.contentView = host
		defer { window.close() }
		for _ in 0..<150 where frames.byID["budget.goals"] == nil || frames.byID["budget.toBudget"] == nil {
			host.layoutSubtreeIfNeeded()
			try await Task.sleep(for: .milliseconds(20))
		}
		host.layoutSubtreeIfNeeded()
		try await Task.sleep(for: .milliseconds(100))

		let card = try #require(frames.byID["budget.toBudget"], "the To Budget card laid out")
		let goals = try #require(frames.byID["budget.goals"], "the goal row laid out")
		#expect(abs(goals.minX - card.minX) < 0.5, "at \(Int(page)) the goals start at \(goals.minX), the card at \(card.minX)")
		#expect(abs(goals.width - card.width) < 0.5, "at \(Int(page)) the goals span \(goals.width) of the card's \(card.width)")
	}
}
