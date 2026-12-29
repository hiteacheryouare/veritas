import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
import VeritasTestSupport
@testable import VeritasMacUI

/// Each page in the minimum window, laid out whole the way WorkspaceWindow lays
/// it out with the sidebar open. On macOS 27.3 the page's pane spans the window
/// under the sidebar; on 27.0.1 it sits beside it. Either way a page too wide
/// for what's left runs its pane past the window's edge, which a person sees as
/// the amounts cut off. The pane's own minimum already counts the
/// sidebar it spans under, and 27.0.1 adds the sidebar again beside it, so
/// that minimum has to leave room for a second sidebar.
@MainActor
@Suite(.serialized)
struct PageInMinimumWindowTests {
	private final class FixedSizeWindow: NSWindow {
		override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
	}

	@Test(arguments: ToolbarFitEveryPageTests.pages)
	func aPageFitsTheMinimumWindowWithTheSidebarOpen(destination: Destination) async throws {
		_ = NSApplication.shared
		let minimum = WorkspaceWindow.minimumSize
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		workspace.go(to: destination)
		let suite = TestDefaults.suite("veritas-page-in-minimum-window")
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
		var logged = ""
		for tick in 0..<200 where settled < 10 {
			try await Task.sleep(for: .milliseconds(20))
			let start = ContinuousClock.now
			window.layoutIfNeeded()
			let now = "\(window.frame.width) \(toolbar.items.map(\.label)) \(panes(of: window).map(\.frame.width))"
			settled = now == last ? settled + 1 : 0
			last = now
			// A layout loop on macOS 27.0.1 aborts the process, and buffered output dies with it.
			let state = "\(panes(of: window).map { "\(Int($0.frame.width))×\(Int($0.frame.height)) fits \(Int($0.fittingSize.width))×\(Int($0.fittingSize.height))" }) visible \(toolbar.visibleItems?.count ?? -1)/\(toolbar.items.count) contentMin \(Int(window.contentMinSize.width))×\(Int(window.contentMinSize.height))"
			if state != logged {
				FileHandle.standardError.write(Data("page in minimum window: \(destination) tick \(tick) layout \(ContinuousClock.now - start) \(state)\n".utf8))
				logged = state
			}
		}
		try #require(settled >= 10, "the window settles: \(last)")

		let split = panes(of: window)
		let panes = split.map { "\(Int($0.frame.width)) (fits \(Int($0.fittingSize.width)))" }
		let room = minimum.width - Size.sidebar - 1
		let alone = NSHostingController(rootView: WorkspaceView(model: workspace, tour: GuidedTour(defaults: defaults)).page).sizeThatFits(in: CGSize(width: 1, height: 800)).width
		let items = toolbar.items.map { "\($0.label.isEmpty ? $0.itemIdentifier.rawValue : $0.label) \(Int($0.view?.fittingSize.width ?? 0))" }
		let wide = split.last.map { wider(than: room, in: $0, depth: 0) } ?? []
		let described = "\(panes); the page alone needs \(Int(alone)); toolbar \(items); views wider than \(Int(room)): \(wide)"
		#expect(window.frame.width == minimum.width, "the window is \(Int(window.frame.width)) wide; panes \(described)")
		let sidebar = try #require(split.first, "the window has a sidebar")
		let page = try #require(split.last, "and a page")
		#expect(sidebar.frame.width >= Size.sidebar, "the sidebar is open: \(described)")
		#expect(page.frame.maxX <= window.frame.width, "the page ends at the window's edge: \(described)")
		#expect(page.fittingSize.width <= page.frame.width, "\(destination) fits its pane: \(described)")
		#expect(page.fittingSize.width + sidebar.frame.width <= window.frame.width, "\(destination) fits beside a sidebar as on macOS 27.0.1: \(described)")
		let content = try #require(window.contentView).frame.height
		#expect(page.frame.height <= content, "\(destination) ends at the window's bottom edge: \(Int(page.frame.height)) of \(Int(content))")
		#expect(page.fittingSize.height <= content, "\(destination) asks for no more height than the window has: \(Int(page.fittingSize.height)) of \(Int(content))")
	}

	private func wider(than room: CGFloat, in view: NSView, depth: Int) -> [String] {
		guard depth < 16 else { return [] }
		let here = view.fittingSize.width > room ? ["\(depth) \(String(describing: type(of: view)).prefix(60)) \(Int(view.frame.width)) fits \(Int(view.fittingSize.width))"] : []
		return here + view.subviews.flatMap { wider(than: room, in: $0, depth: depth + 1) }
	}

	private func panes(of window: NSWindow) -> [NSView] {
		window.contentView.flatMap(firstSplitView)?.arrangedSubviews ?? []
	}

	private func firstSplitView(in view: NSView) -> NSSplitView? {
		if let split = view as? NSSplitView { return split }
		return view.subviews.lazy.compactMap(firstSplitView).first
	}
}
