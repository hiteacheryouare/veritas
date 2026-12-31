import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasKit
import VeritasTestSupport
@testable import VeritasMacUI

/// A page's toolbar fits a 1280 by 800 window with the sidebar
/// showing, so nothing, Add Card and Export PDF included, goes into
/// the » menu. It's checked at 1200: an offscreen window lays its toolbar out
/// a little roomier than one on screen, where Sankey's Pin went at 1280 and
/// here didn't.
@MainActor
@Suite(.serialized, .processGlobals)
struct ToolbarFitTests {
	nonisolated static let pages: [Destination] = [
		.screen(.sankey), .screen(.netProfit), .report(.standard(StandardReport.allCases[0])),
		.screen(.reports), .screen(.statements), .screen(.tax), .screen(.wrapped), .screen(.forecast), .screen(.whatIfs), .screen(.budget)
	]

	@Test(arguments: pages)
	func aPagesToolbarFits(destination: Destination) async throws {
		let toolbar = try await ToolbarProbe.toolbar(on: destination, width: 1200)
		#expect(toolbar.hidden.isEmpty, "in the » menu: \(toolbar.hidden)")
	}

	@Test func theBudgetToolbarStillFitsOnceTodayShows() async throws {
		let toolbar = try await ToolbarProbe.toolbar(on: .screen(.budget), width: 1200, stepsBack: true)
		#expect(toolbar.hidden.isEmpty, "in the » menu: \(toolbar.hidden)")
	}

	/// A page's primary action is the last thing to leave a crowded toolbar: at the
	/// minimum window, Go To and More go into the » menu before it does.
	@Test(arguments: [Destination.account(id: "checking"), .account(id: "brokerage"), .combined(.all), .screen(.budget)])
	func addTransactionStaysAtTheMinimumWidth(destination: Destination) async throws {
		let toolbar = try await ToolbarProbe.toolbar(on: destination, width: WorkspaceWindow.minimumSize.width)
		#expect(toolbar.labels.contains("Add Transaction"), "\(toolbar.labels)")
		#expect(!toolbar.hidden.contains("Add Transaction"), "in the » menu: \(toolbar.hidden), shown: \(toolbar.labels)")
	}

	@Test(arguments: pages.prefix(3))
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

	/// A window that stays the size it's given, even past the edge of a CI
	/// runner's smaller screen.
	private final class FixedSizeWindow: NSWindow {
		override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
	}

	static func toolbar(on destination: Destination, width: CGFloat, stepsBack: Bool = false) async throws -> Result {
		_ = NSApplication.shared
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		workspace.go(to: destination)
		let suite = TestDefaults.suite("veritas-toolbar-fit")
		let defaults = UserDefaults(suiteName: suite)!
		defer { defaults.removePersistentDomain(forName: suite) }
		let window = FixedSizeWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 800), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
		window.animationBehavior = .none
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		defer { window.close() }
		window.contentViewController = NSHostingController(rootView: WorkspaceView(model: workspace, tour: GuidedTour(defaults: defaults)))
		window.setContentSize(NSSize(width: width, height: 800))
		window.orderFront(nil)
		try #require(window.frame.width == width, "the window is \(window.frame.width) wide")
		let toolbar = try #require(window.toolbar)
		func settle() async throws {
			var settled = 0
			var last: [String] = []
			for _ in 0..<150 where settled < 8 {
				try await Task.sleep(for: .milliseconds(20))
				window.layoutIfNeeded()
				let labels = toolbar.items.map(\.label)
				settled = !labels.isEmpty && labels == last ? settled + 1 : 0
				last = labels
			}
			try #require(settled >= 8, "the toolbar settles: \(toolbar.items.map(\.label))")
		}
		try await settle()
		if stepsBack {
			let reader = ToolbarAccessibility(window: window)
			defer { reader.close() }
			await reader.arrowsAppear()
			reader.press("budget.previousMonth")
			try await settle()
			try #require(await reader.until { reader.labels()["budget.today"] != nil }, "Today shows a month back: \(reader.labels())")
		}
		let widths = toolbar.items.map { "\($0.label.isEmpty ? $0.itemIdentifier.rawValue : $0.label) \(Int($0.view?.fittingSize.width ?? 0))" }
		try #require(window.frame.width == width, "the window is \(window.frame.width) wide, its content needs \(window.contentView?.fittingSize.width ?? 0), its toolbar items \(widths)")
		let items = toolbar.items.filter { $0.view != nil }
		let visible = Set((toolbar.visibleItems ?? []).map(\.itemIdentifier))
		let name = { (item: NSToolbarItem) in item.label.isEmpty ? item.itemIdentifier.rawValue : item.label }
		return Result(
			hidden: items.filter { !visible.contains($0.itemIdentifier) }.map(name),
			labels: items.map(\.label)
		)
	}
}
