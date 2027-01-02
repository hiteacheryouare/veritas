import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The sidebar header's text tells the leaves and the frost where it draws: the lockup, and the
/// budget's name inside the switcher's menu label, at the name's own width
/// rather than the label's full row.
@MainActor
struct SeasonalHeaderTextTests {
	@MainActor final class Frames {
		var byID: [String: CGRect] = [:]
	}

	@Test func theLockupAndTheBudgetNameReportWhereTheyDraw() async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let frames = Frames()
		let header = VStack(alignment: .leading, spacing: Spacing.s2) {
			SidebarLockup().keepsClear("lockup")
			BudgetSwitcher(model: workspace)
		}
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s2)
		.frame(width: Size.sidebar, alignment: .leading)
		.coordinateSpace(.named(Clearing.space))
		.environment(\.clearingMoved) { id, frame in frames.byID[id] = frame }

		let host = NSHostingView(rootView: header)
		host.frame.size = host.fittingSize
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.contentView = host
		defer { window.close() }
		for _ in 0..<50 where frames.byID.count < 2 {
			host.layoutSubtreeIfNeeded()
			try await Task.sleep(for: .milliseconds(20))
		}

		let lockup = try #require(frames.byID["lockup"])
		let name = try #require(frames.byID["budget.name"], "the name inside the menu label reports its frame")
		#expect(abs(lockup.minX - Spacing.s4) < 1 && abs(name.minX - Spacing.s4) < 1, "lockup \(lockup), name \(name)")
		#expect(name.minY >= lockup.maxY, "the name sits under the lockup: lockup \(lockup), name \(name)")
		#expect(name.width > 0 && name.maxX < Size.sidebar - Spacing.s4 - 1, "the name's own width, not the row's: \(name)")
	}
}
