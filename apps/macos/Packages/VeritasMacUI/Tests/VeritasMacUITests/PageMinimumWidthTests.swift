import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
import VeritasTestSupport
@testable import VeritasMacUI

/// A page's own minimum width, measured alone so the answer doesn't depend on
/// whether the sidebar sits beside the page (macOS 27.0.1) or under it (27.3).
/// The minimum window less a 252 pt sidebar and its divider is what a page gets.
@MainActor
@Suite(.serialized)
struct PageMinimumWidthTests {
	static let available = WorkspaceWindow.minimumSize.width - Size.sidebar - 1

	@Test(arguments: ToolbarFitEveryPageTests.pages)
	func aPageFitsTheMinimumWindowBesideTheSidebar(destination: Destination) async throws {
		let width = try await Self.minimumWidth(of: destination)
		#expect(width <= Self.available, "\(destination) needs \(Int(width)) of \(Int(Self.available))")
	}

	/// The Budget page reads its month count from the width its pane gives and
	/// never widens the pane, so its months have to fit inside that width or
	/// their edge is cut off. A page starts with the drain bar shown, so it is
	/// measured squeezed and at the width it gets. A legacy scroller, as on CI's
	/// image, takes its width out of the page.
	@Test(arguments: [1, 2])
	func theBudgetsMonthsAskForNoMoreThanTheMinimumWindowGives(months: Int) async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		workspace.chooseMonthCount(nil)
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let screen = BudgetScreenModel(workspace: workspace)
		screen.setFittingMonthCount(months)
		await screen.load()
		try #require(screen.sheets.count == months)
		let page = NSHostingController(rootView: BudgetScreen(workspace: workspace, screen: screen).months)
		let scroller = NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
		for offered in [1, Self.available - scroller] {
			let needs = page.sizeThatFits(in: CGSize(width: offered, height: 800)).width
			#expect(needs + scroller <= Self.available, "offered \(Int(offered)), \(months) months need \(Int(needs)) and a scroller \(Int(scroller)) of \(Int(Self.available))")
		}
	}

	static func minimumWidth(of destination: Destination) async throws -> CGFloat {
		_ = NSApplication.shared
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		workspace.go(to: destination)
		let suite = TestDefaults.suite("veritas-page-minimum")
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let page = WorkspaceView(model: workspace, tour: GuidedTour(defaults: defaults)).page
		let hosting = NSHostingController(rootView: page)
		hosting.sizingOptions = [.minSize]
		let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 800), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
		window.animationBehavior = .none
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		defer { window.close() }
		window.contentViewController = hosting
		window.orderFront(nil)
		var last: CGFloat = -1
		var settled = 0
		for _ in 0..<150 where settled < 25 {
			try await Task.sleep(for: .milliseconds(20))
			window.layoutIfNeeded()
			let width = window.contentMinSize.width
			settled = width == last ? settled + 1 : 0
			last = width
		}
		return last
	}
}
