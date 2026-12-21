import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// design/layouts.md §5: with Auto chosen, the Budget page shows as many
/// months as fit its own width. The whole window is laid out offscreen,
/// sidebar and toolbar included, and the count is the one the month count
/// menu names: what the page's width fits, up to the chosen count.
@MainActor
@Suite(.serialized)
struct MultiMonthWindowFitTests {
	@Test(arguments: [
		(747.0, 1), (748.0, 2), (987.0, 2), (988.0, 3), (1227.0, 3), (1228.0, 4),
		(1467.0, 4), (1468.0, 5), (1707.0, 5), (1708.0, 6), (4000.0, 6), (0.0, 1)
	])
	func aPageFitsAMonthForEvery240PointsPastTheNamesAndGutters(page: Double, months: Int) {
		#expect(MonthsLayout.fitting(pageWidth: page) == months)
	}

	/// The default window and the widths layouts.md names. The 900 minimum
	/// doesn't hold its width, so it's checked with that known issue below.
	@Test(arguments: [(1280.0, 800.0, "3 Months"), (1680.0, 800.0, "4 Months"), (1959.0, 900.0, "5 Months"), (1960.0, 900.0, "6 Months")])
	func autoShowsWhatTheWindowFits(width: Double, height: Double, months: String) async throws {
		let shown = try await MonthsWindowProbe.monthCount(width: width, height: height)
		#expect(shown.label == months)
		#expect(Double(shown.width) == width, "the page fits the window it was given: \(shown.why)")
	}

	/// A person narrows a window that shows several months: Auto follows the width down.
	@Test(arguments: [(1960.0, 1680.0, "4 Months"), (1680.0, 1280.0, "3 Months"), (1280.0, 1100.0, "2 Months")])
	func narrowingTheWindowShowsFewerMonths(from: Double, to: Double, months: String) async throws {
		let shown = try await MonthsWindowProbe.monthCount(width: from, height: 800, narrowedTo: to)
		#expect(shown.label == months, "narrowed from \(from) to \(to)")
		#expect(Double(shown.width) == to, "the window narrowed: \(shown.why)")
	}

	/// Pre-existing on dev at 80e74b8f, measured with the same probe: a Budget
	/// window narrowed from a wider one stops at 1043, held by its toolbar, at
	/// one month and at several. At 1043 the page fits two months, so Auto
	/// shows two. Recorded so a fix shows up here.
	@Test func narrowingToTheMinimumWindowShowsOneMonth() async throws {
		let shown = try await MonthsWindowProbe.monthCount(width: 1280, height: 800, narrowedTo: 900)
		withKnownIssue("a narrowed Budget window stops at 1043 and shows two months") {
			#expect(shown.width <= 927, "the window stopped at \(shown.why)")
			#expect(shown.label == BudgetMonthsWords.count(1), "it shows \(shown.label)")
		}
	}

	/// ToolbarFitTests checks 1200; the default window is 1280. Both have the
	/// Magic Money wand and, with Auto, several months on the page.
	@Test(arguments: [1200.0, 1280.0])
	func theBudgetToolbarFitsWithTheWand(width: Double) async throws {
		let toolbar = try await ToolbarProbe.toolbar(on: .screen(.budget), width: width)
		#expect(toolbar.hidden.isEmpty, "in the » menu at \(width): \(toolbar.hidden)")
		#expect(toolbar.labels.contains(MagicMoneyWords.title))
	}

	/// Pre-existing on dev at 8d066512 and 80e74b8f, measured with the same
	/// probe: the one-month Budget page needs 910 to 927 points, so a 900
	/// window grows (Bills needs 989). Several months ask for no more than
	/// one, so what's left is the one-month page's own minimum. The failure
	/// names each width the window passed through. Recorded so a fix shows up here.
	@Test func theBudgetPageFitsTheMinimumWindow() async throws {
		let shown = try await MonthsWindowProbe.monthCount(width: 900, height: 560)
		withKnownIssue("the Budget page widens a 900 window") {
			#expect(shown.width == 900, "the window settled at \(shown.why)")
			#expect(shown.label == BudgetMonthsWords.count(1), "it shows \(shown.label)")
		}
	}
}

/// The Budget page opened the way the window opens it: the model is created
/// with no months, then the view's first layout reports the width while its
/// first read is under way. The months that fit must be the months shown.
@MainActor
@Suite(.serialized)
struct MultiMonthFirstOpenTests {
	private final class FixedSizeWindow: NSWindow {
		override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
	}

	@Test(arguments: [(748.0, 2), (1028.0, 3), (1428.0, 4), (1708.0, 6)])
	func theFirstOpenShowsEveryMonthThatFits(page: Double, months: Int) async throws {
		_ = NSApplication.shared
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		workspace.chooseMonthCount(nil)
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let screen = BudgetScreenModel(workspace: workspace, month: StubBudget.month)
		let window = FixedSizeWindow(contentRect: NSRect(x: 0, y: 0, width: page, height: 700), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		defer { window.close() }
		window.contentViewController = NSHostingController(rootView: BudgetScreen(workspace: workspace, screen: screen))
		window.setContentSize(NSSize(width: page, height: 700))
		window.orderFront(nil)
		var settled = 0
		var last = -1
		for _ in 0..<150 where settled < 10 {
			try await Task.sleep(for: .milliseconds(20))
			window.layoutIfNeeded()
			settled = !screen.sheets.isEmpty && screen.sheets.count == last ? settled + 1 : 0
			last = screen.sheets.count
		}
		try #require(settled >= 10, "the page settles")
		#expect(screen.fittingMonthCount == months)
		#expect(screen.monthCount == months, "the menu says \(BudgetMonthsWords.count(screen.monthCount))")
		#expect(screen.sheets.count == months, "the page shows \(screen.sheets.count) of the \(months) months that fit")
		await screen.load()
		#expect(screen.sheets.count == months, "a later read shows the same months")
	}

	/// The window's minimum follows the one-month page: showing more months never asks for more width.
	@Test func severalMonthsAskForNoMoreWidthThanOne() async throws {
		_ = NSApplication.shared
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		workspace.chooseMonthCount(nil)
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let screen = BudgetScreenModel(workspace: workspace, month: StubBudget.month)
		let window = FixedSizeWindow(contentRect: NSRect(x: 0, y: 0, width: 1708, height: 700), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		defer { window.close() }
		window.contentViewController = NSHostingController(rootView: BudgetScreen(workspace: workspace, screen: screen))
		window.setContentSize(NSSize(width: 1708, height: 700))
		window.orderFront(nil)
		let needs = { (count: Int) async throws -> CGFloat in
			for _ in 0..<150 where screen.sheets.count != count {
				try await Task.sleep(for: .milliseconds(20))
				window.layoutIfNeeded()
			}
			try #require(screen.sheets.count == count)
			window.layoutIfNeeded()
			return window.contentMinSize.width
		}
		let six = try await needs(6)
		await screen.chooseMonthCount(1)
		let one = try await needs(1)
		#expect(six <= one, "six months ask for \(six), one for \(one)")
	}
}

@MainActor
enum MonthsWindowProbe {
	private final class FixedSizeWindow: NSWindow {
		override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
	}

	struct Shown {
		let label: String
		let width: CGFloat
		/// Where the width went, for failure messages: each label and width the
		/// window passed through, then what its content, toolbar and split view ask for.
		let why: String
	}

	/// The month count menu's label once the Budget page has settled at this
	/// window size, and how wide the window settled.
	/// With `narrowedTo`, the window settles at `width` first and is then
	/// narrowed, as a person drags its edge.
	static func monthCount(width: CGFloat, height: CGFloat, narrowedTo narrow: CGFloat? = nil) async throws -> Shown {
		_ = NSApplication.shared
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		workspace.chooseMonthCount(nil)
		await workspace.reopen(document: StubLaunch.budgetDocument)
		workspace.go(to: .screen(.budget))
		let suite = "veritas-cowboy-months-fit-\(UUID().uuidString)"
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let window = FixedSizeWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		defer { window.close() }
		window.contentViewController = NSHostingController(rootView: WorkspaceView(model: workspace, tour: GuidedTour(defaults: defaults)))
		window.setContentSize(NSSize(width: width, height: height))
		window.orderFront(nil)
		var path: [String] = []
		var shown = try await settle(window, workspace, &path)
		if let narrow {
			window.setContentSize(NSSize(width: narrow, height: height))
			shown = try await settle(window, workspace, &path)
		}
		return Shown(label: shown, width: window.frame.width, why: "\(path.joined(separator: " → ")); \(describe(window))")
	}

	private static func settle(_ window: NSWindow, _ workspace: WorkspaceModel, _ path: inout [String]) async throws -> String {
		var last: String?
		var settled = 0
		for _ in 0..<200 where settled < 8 {
			try await Task.sleep(for: .milliseconds(20))
			window.layoutIfNeeded()
			let label = BudgetMonthsWords.count(BudgetMonthCount.shown(fitting: workspace.fittingMonthCount, chosen: workspace.chosenMonthCount))
			let step = "\(Int(window.frame.width)) \(label)"
			if path.last != step { path.append(step) }
			settled = label == last ? settled + 1 : 0
			last = label
		}
		try #require(settled >= 8, "the month count menu settles: \(path)")
		return try #require(last)
	}

	private static func describe(_ window: NSWindow) -> String {
		let toolbar = (window.toolbar?.items ?? []).map { "\($0.label.isEmpty ? $0.itemIdentifier.rawValue : $0.label) \(Int($0.view?.fittingSize.width ?? 0))" }
		let split = window.contentView.flatMap(firstSplitView)
		let panes = (split?.arrangedSubviews ?? []).map { "\(Int($0.frame.width)) (fits \(Int($0.fittingSize.width)))" }
		return [
			"content needs \(Int(window.contentView?.fittingSize.width ?? 0))",
			"contentMinSize \(Int(window.contentMinSize.width)), minSize \(Int(window.minSize.width))",
			"toolbar items \(toolbar)",
			"split panes \(panes)"
		].joined(separator: "; ")
	}

	private static func firstSplitView(in view: NSView) -> NSSplitView? {
		if let split = view as? NSSplitView { return split }
		return view.subviews.lazy.compactMap(firstSplitView).first
	}
}
