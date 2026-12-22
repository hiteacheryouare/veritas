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

	/// The default window and the widths layouts.md names. The minimum window has tests of its own below.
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

	/// A window held at the minimum by WorkspaceWindow's frame, narrowed from
	/// three months, never settles on macOS 27.3: one month leaves the page 675,
	/// then two months widen the detail pane to 1026 (page 774) past the window,
	/// which narrows it back. Recorded so a fix shows up here.
	@Test func narrowingToTheMinimumWindowShowsOneMonth() async throws {
		let minimum = WorkspaceWindow.minimumSize.width
		await withKnownIssue("narrowed to the minimum, the Budget page flips between one and two months") {
			let shown = try await MonthsWindowProbe.monthCount(width: 1280, height: 800, narrowedTo: minimum)
			#expect(shown.width == minimum, "the window stopped at \(shown.why)")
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

	/// The minimum window is the sidebar at its width plus the one-month page,
	/// so the page fits it without the window growing. On the macOS 27.0.1 CI
	/// image the window settles at the minimum with one month, then something
	/// widens it to the three-month page's 1295; the failure names the callers.
	@Test func theBudgetPageFitsTheMinimumWindow() async throws {
		let minimum = WorkspaceWindow.minimumSize
		let shown = try await MonthsWindowProbe.monthCount(width: minimum.width, height: minimum.height)
		withKnownIssue("macOS before 27.3 widens the minimum Budget window to three months", isIntermittent: true) {
			#expect(shown.width == minimum.width, "the window settled at \(shown.why)")
			#expect(shown.label == BudgetMonthsWords.count(1), "it shows \(shown.label)")
		} when: {
			!ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0))
		}
	}

	/// A window asked for a little less than the minimum opens at it and shows one month.
	@Test(arguments: [-1.0, -17.0])
	func aWindowAskedForLessThanTheMinimumOpensAtItWithOneMonth(under: Double) async throws {
		let minimum = WorkspaceWindow.minimumSize
		let shown = try await MonthsWindowProbe.monthCount(width: minimum.width + under, height: minimum.height)
		#expect(shown.width == minimum.width, "the window settled at \(shown.why)")
		#expect(shown.label == BudgetMonthsWords.count(1), "it shows \(shown.label)")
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
}

@MainActor
enum MonthsWindowProbe {
	/// Records who changed its width, so a failure says what grew the window.
	private final class FixedSizeWindow: NSWindow {
		var resizes: [String] = []

		override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

		override func setFrame(_ frameRect: NSRect, display flag: Bool) {
			if frameRect.width != frame.width {
				let callers = Thread.callStackSymbols.dropFirst().prefix(12).map { $0.split(separator: " ", omittingEmptySubsequences: true).dropFirst(3).joined(separator: " ") }
				resizes.append("\(Int(frame.width)) → \(Int(frameRect.width)) from [\(callers.joined(separator: " | "))]")
			}
			super.setFrame(frameRect, display: flag)
		}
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
		let view = WorkspaceView(model: workspace, tour: GuidedTour(defaults: defaults))
			.frame(minWidth: WorkspaceWindow.minimumSize.width, minHeight: WorkspaceWindow.minimumSize.height)
		let hosting = NSHostingController(rootView: view)
		// The app's WindowGroup takes only a minimum size from its content. The controller's
		// default also feeds the content's ideal size to the window, which on macOS 27.0.1 grew
		// a 900 window to the three-month page's ideal 1295.
		hosting.sizingOptions = [.minSize]
		window.contentViewController = hosting
		window.setContentSize(NSSize(width: width, height: height))
		window.orderFront(nil)
		var path: [String] = []
		var shown = try await settle(window, workspace, &path)
		if let narrow {
			window.setContentSize(NSSize(width: narrow, height: height))
			shown = try await settle(window, workspace, &path)
		}
		return Shown(label: shown, width: window.frame.width, why: "\(path.joined(separator: " → ")); \(describe(window)); resizes \(window.resizes)")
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
		try #require(settled >= 8, "the month count menu settles: \(path.prefix(4)) … \(path.suffix(4)); \(describe(window))")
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
