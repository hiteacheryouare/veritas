import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Bills in the minimum window, laid out whole the way WorkspaceWindow lays it
/// out with the sidebar open. On macOS 27.3 the page's pane spans the window
/// under the sidebar; on 27.0.1 it sits beside it. Either way a Bills page too
/// wide for what's left runs its pane past the window's edge, which a person
/// sees as the amounts cut off.
@MainActor
@Suite(.serialized)
struct BillsMinimumWindowTests {
	private final class FixedSizeWindow: NSWindow {
		override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
	}

	@Test func billsFitsTheMinimumWindowWithTheSidebarOpen() async throws {
		_ = NSApplication.shared
		let minimum = WorkspaceWindow.minimumSize
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		workspace.go(to: .screen(.bills))
		let suite = "veritas-cowboy-bills-minimum-\(UUID().uuidString)"
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let window = FixedSizeWindow(contentRect: NSRect(origin: .zero, size: minimum), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
		window.animationBehavior = .none
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		defer { window.close() }
		let hosting = NSHostingController(rootView: WorkspaceView(model: workspace, tour: GuidedTour(defaults: defaults))
			.frame(minWidth: minimum.width, minHeight: minimum.height))
		hosting.sizingOptions = [.minSize]
		window.contentViewController = hosting
		window.setContentSize(minimum)
		window.orderFront(nil)

		let toolbar = try #require(window.toolbar)
		var settled = 0
		var last = ""
		for _ in 0..<200 where settled < 10 {
			try await Task.sleep(for: .milliseconds(20))
			window.layoutIfNeeded()
			let now = "\(window.frame.width) \(toolbar.items.map(\.label)) \(panes(of: window).map(\.frame.width))"
			settled = now == last ? settled + 1 : 0
			last = now
		}
		try #require(settled >= 10, "the window settles: \(last)")

		let split = panes(of: window)
		let described = split.map { "\(Int($0.frame.width)) (fits \(Int($0.fittingSize.width)))" }
		#expect(window.frame.width == minimum.width, "the window is \(Int(window.frame.width)) wide; panes \(described)")
		let sidebar = try #require(split.first, "the window has a sidebar")
		let page = try #require(split.last, "and a page")
		#expect(sidebar.frame.width >= Size.sidebar, "the sidebar is open: \(described)")
		#expect(page.frame.maxX <= window.frame.width, "the page ends at the window's edge: \(described)")
		#expect(page.fittingSize.width <= page.frame.width, "Bills fits its pane: \(described)")
	}

	private func panes(of window: NSWindow) -> [NSView] {
		window.contentView.flatMap(firstSplitView)?.arrangedSubviews ?? []
	}

	private func firstSplitView(in view: NSView) -> NSSplitView? {
		if let split = view as? NSSplitView { return split }
		return view.subviews.lazy.compactMap(firstSplitView).first
	}
}
