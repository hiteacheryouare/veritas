import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// A page's toolbar fits a 1280 by 800 window with the sidebar and Ask
/// showing, Magic Money's button included, so nothing, New report, Pin and Export PDF included, goes into
/// the » menu. It's checked at 1200: an offscreen window lays its toolbar out
/// a little roomier than one on screen, where Sankey's Pin went at 1280 and
/// here didn't.
@MainActor
@Suite(.serialized)
struct ToolbarFitTests {
	nonisolated static let pages: [Destination] = [
		.screen(.customReports), .screen(.sankey), .screen(.netProfit), .report(.standard(StandardReport.allCases[0])),
		.screen(.statements), .screen(.insights), .screen(.forecast), .screen(.budget)
	]

	@Test(arguments: pages)
	func aPagesToolbarFitsWithAskShowing(destination: Destination) async throws {
		let toolbar = try await ToolbarProbe.toolbar(on: destination, width: 1200)
		#expect(toolbar.hidden.isEmpty, "in the » menu: \(toolbar.hidden)")
	}

	@Test(arguments: pages.prefix(4))
	func aReportsRangeIsNamedInTheToolbar(destination: Destination) async throws {
		let toolbar = try await ToolbarProbe.toolbar(on: destination, width: 1600)
		let ranges = Set(MonthSpan.allCases.map(\.title) + SankeySpan.allCases.map(\.title))
		#expect(toolbar.labels.contains { ranges.contains($0) }, "a » menu entry needs a name: \(toolbar.labels)")
	}
}

@MainActor
enum ToolbarProbe {
	struct Result {
		let hidden: [String]
		let labels: [String]
	}

	/// Marks a too-wide window whose sidebar sits beside the page instead of sliding under it.
	nonisolated static let sidebarBeside = "the sidebar sits beside the page"

	private static func splitView(in view: NSView) -> NSSplitView? {
		if let split = view as? NSSplitView { return split }
		return view.subviews.lazy.compactMap(splitView).first
	}

	/// A window that stays the size it's given, even past the edge of a CI
	/// runner's smaller screen.
	private final class FixedSizeWindow: NSWindow {
		override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
	}

	static func toolbar(on destination: Destination, width: CGFloat) async throws -> Result {
		_ = NSApplication.shared
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		workspace.go(to: destination)
		let suite = "veritas-toolbar-fit-\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suite)!
		defer { defaults.removePersistentDomain(forName: suite) }
		let assistant = AssistantSettings(defaults: defaults, availability: FixedAvailability(.available))
		assistant.isOn = true
		let window = FixedSizeWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 800), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		defer { window.close() }
		window.contentViewController = NSHostingController(rootView: WorkspaceView(model: workspace, tour: GuidedTour(defaults: defaults)).environment(assistant))
		window.setContentSize(NSSize(width: width, height: 800))
		window.orderFront(nil)
		try #require(window.frame.width == width, "the window is \(window.frame.width) wide")
		let toolbar = try #require(window.toolbar)
		var settled = 0
		var last: [String] = []
		for _ in 0..<150 where settled < 8 {
			try await Task.sleep(for: .milliseconds(20))
			window.layoutIfNeeded()
			let labels = toolbar.items.map(\.label)
			settled = labels.contains(MagicMoneyWords.title) && labels == last ? settled + 1 : 0
			last = labels
		}
		try #require(settled >= 8, "the toolbar settles: \(toolbar.items.map(\.label))")
		let widths = toolbar.items.map { "\($0.label.isEmpty ? $0.itemIdentifier.rawValue : $0.label) \(Int($0.view?.fittingSize.width ?? 0))" }
		let panes = window.contentView.flatMap(splitView)?.arrangedSubviews.map(\.frame.width) ?? []
		let layout = panes.count > 1 && panes.reduce(0, +) <= window.frame.width + 0.5 ? "\(sidebarBeside), " : ""
		try #require(window.frame.width == width, "\(layout)the window is \(window.frame.width) wide, its content needs \(window.contentView?.fittingSize.width ?? 0), its toolbar items \(widths)")
		let items = toolbar.items.filter { $0.view != nil }
		let visible = Set((toolbar.visibleItems ?? []).map(\.itemIdentifier))
		let name = { (item: NSToolbarItem) in item.label.isEmpty ? item.itemIdentifier.rawValue : item.label }
		return Result(
			hidden: items.filter { !visible.contains($0.itemIdentifier) }.map(name),
			labels: items.map(\.label)
		)
	}
}
