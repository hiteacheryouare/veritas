import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// A report's toolbar fits a 1280 by 800 window with the sidebar and Ask
/// showing, so nothing, New report and Pin included, goes into the » menu.
/// It's checked at 1200: an offscreen window lays its toolbar out a little
/// roomier than one on screen, where Sankey's Pin went at 1280 and here didn't.
@MainActor
@Suite(.serialized)
struct ToolbarFitTests {
	nonisolated static let reports: [Destination] = [.screen(.customReports), .screen(.sankey), .screen(.netProfit), .report(.standard(StandardReport.allCases[0]))]

	@Test(arguments: reports)
	func aReportsToolbarFitsWithAskShowing(destination: Destination) async throws {
		let hidden = try await hiddenItems(on: destination, width: 1200)
		#expect(hidden.isEmpty, "in the » menu: \(hidden)")
	}

	private func hiddenItems(on destination: Destination, width: CGFloat) async throws -> [String] {
		_ = NSApplication.shared
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		workspace.go(to: destination)
		let suite = "veritas-toolbar-fit-\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suite)!
		defer { defaults.removePersistentDomain(forName: suite) }
		let assistant = AssistantSettings(defaults: defaults, availability: FixedAvailability(.available))
		assistant.isOn = true
		let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 800), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		defer { window.close() }
		window.contentViewController = NSHostingController(rootView: WorkspaceView(model: workspace, tour: GuidedTour(defaults: defaults)).environment(assistant))
		window.setContentSize(NSSize(width: width, height: 800))
		window.orderFront(nil)
		let toolbar = try #require(window.toolbar)
		let asked = Set(["Ask", "Reports"])
		var settled = 0
		for _ in 0..<100 where settled < 5 {
			try await Task.sleep(for: .milliseconds(20))
			window.layoutIfNeeded()
			settled = asked.isSubset(of: toolbar.items.map(\.label)) ? settled + 1 : 0
		}
		try #require(settled >= 5, "the workspace's and the report's items are in: \(toolbar.items.map(\.label))")
		let visible = Set((toolbar.visibleItems ?? []).map(\.itemIdentifier))
		return toolbar.items
			.filter { $0.view != nil && !visible.contains($0.itemIdentifier) }
			.map { $0.label.isEmpty ? $0.itemIdentifier.rawValue : $0.label }
	}
}
