import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The Budget page with Ask open beside it. A page's minimum never reaches the
/// split view (WorkspaceView.detailColumn), so the window's own minimum makes
/// room for Ask: opening it in a window too narrow for the page grows the
/// window, as Mail does, and the page keeps its 674. On macOS 27.3 the page
/// spans the window under the sidebar and Ask, inset by both; on 27.0.1 it sits
/// between them. Either way it must fit what's left.
@MainActor
@Suite(.serialized)
struct InspectorFitTests {
	static let pageMinimum = WorkspaceWindow.minimumSize.width - Size.sidebar - 1

	@Test(arguments: [1240.0, 1000.0, 927.0])
	func openingAskGrowsAWindowTooNarrowForThePage(width: Double) async throws {
		let probe = try await InspectorProbe(width: width)
		defer { probe.close() }
		let before = try await probe.settle()
		try #require(before.inspector == nil, "Ask starts closed: \(before)")
		probe.workspace.isAssistantShown = true
		let after = try await probe.settle()
		let inspector = try #require(after.inspector, "Ask opened: \(after)")
		#expect(after.window == WorkspaceWindow.minimumSize.width + inspector, "the window grew just enough for Ask beside the page: \(after)")
		try await expectThePageFits(after, probe)
	}

	@Test func aWindowWideEnoughForAskKeepsItsWidth() async throws {
		let probe = try await InspectorProbe(width: 1400)
		defer { probe.close() }
		_ = try await probe.settle()
		probe.workspace.isAssistantShown = true
		let after = try await probe.settle()
		#expect(after.window == 1400, "\(after)")
		try await expectThePageFits(after, probe)
	}

	/// The months that fit are read from the width the page has beside Ask, to the point:
	/// two months need 748 (MultiMonthWindowFitTests).
	@Test(arguments: [(747.0, 1), (748.0, 2), (988.0, 3)])
	func withAskOpenThePageCountsTheMonthsOfTheWidthItHas(page: Double, months: Int) async throws {
		let probe = try await InspectorProbe(width: page + Size.sidebar + Size.inspector)
		defer { probe.close() }
		probe.workspace.isAssistantShown = true
		let shown = try await probe.settle()
		let inspector = try #require(shown.inspector)
		#expect(abs(shown.window - Size.sidebar - inspector - page) < 0.5, "\(shown)")
		#expect(probe.workspace.fittingMonthCount == months, "\(Int(page)) beside Ask fits \(months): \(shown)")
		try await expectThePageFits(shown, probe)
	}

	/// The drain bar shows beside a readable name once the table is EnvelopeLayout.widthWithBar wide,
	/// and the page with Ask open is measured inside its gutters the same way as without it.
	@Test(arguments: [(674.0, false), (749.0, false), (750.0, true), (900.0, true)])
	func theDrainBarRuleReadsThePagesWidth(page: Double, shows: Bool) {
		#expect(EnvelopeLayout.showsBar(pageWidth: page) == shows)
	}

	@Test func wideningAskGrowsTheWindowAtItsMinimum() async throws {
		let probe = try await InspectorProbe(width: WorkspaceWindow.minimumSize.width)
		defer { probe.close() }
		probe.workspace.isAssistantShown = true
		let opened = try await probe.settle()
		let inner = try #require(probe.innerSplit)
		inner.setPosition(opened.window - 420, ofDividerAt: 0)
		let widened = try await probe.settle()
		let inspector = try #require(widened.inspector)
		#expect(inspector > Size.inspector, "Ask widened: \(widened)")
		#expect(widened.window >= WorkspaceWindow.minimumSize.width + inspector, "the window grew with Ask: \(widened)")
		try await expectThePageFits(widened, probe)
	}

	@Test func closingAskGivesTheWindowItsMinimumBack() async throws {
		let probe = try await InspectorProbe(width: WorkspaceWindow.minimumSize.width)
		defer { probe.close() }
		probe.workspace.isAssistantShown = true
		_ = try await probe.settle()
		probe.workspace.isAssistantShown = false
		let closed = try await probe.settle()
		#expect(probe.window.contentMinSize.width == WorkspaceWindow.minimumSize.width, "\(closed)")
		probe.window.setContentSize(WorkspaceWindow.minimumSize)
		let narrowed = try await probe.settle()
		#expect(narrowed.window == WorkspaceWindow.minimumSize.width, "\(narrowed)")
	}

	/// Nothing slides under the sidebar or Ask (27.3), and the page's own minimum
	/// fits between them (27.0.1).
	private func expectThePageFits(_ shown: InspectorProbe.Shown, _ probe: InspectorProbe) async throws {
		let inspector = try #require(shown.inspector)
		let room = shown.window - shown.sidebar - inspector
		#expect(room >= Self.pageMinimum, "the page has its \(Int(Self.pageMinimum)): \(shown)")
		#expect(shown.insets == (shown.sidebar, inspector), "the page is inset by exactly the sidebar and Ask, so nothing runs under them: \(shown)")
		let alone = try await PageMinimumWidthTests.minimumWidth(of: .screen(.budget))
		#expect(alone + shown.sidebar + inspector + 2 <= shown.window, "the page's own \(Int(alone)) fits between the sidebar and Ask as on macOS 27.0.1: \(shown)")
	}
}

@MainActor
final class InspectorProbe {
	private final class FixedSizeWindow: NSWindow {
		override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
	}

	struct Shown: CustomStringConvertible {
		let window: CGFloat
		let sidebar: CGFloat
		let inspector: CGFloat?
		let insets: (CGFloat, CGFloat)
		let months: Int

		var description: String {
			"window \(Int(window)), sidebar \(Int(sidebar)), Ask \(inspector.map { "\(Int($0))" } ?? "closed"), page insets \(Int(insets.0))/\(Int(insets.1)), \(months) months"
		}
	}

	let workspace: WorkspaceModel
	let window: NSWindow
	private let suite: String

	init(width: CGFloat) async throws {
		_ = NSApplication.shared
		workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		workspace.chooseMonthCount(nil)
		await workspace.reopen(document: StubLaunch.budgetDocument)
		workspace.go(to: .screen(.budget))
		suite = "veritas-inspector-fit-\(UUID().uuidString)"
		let defaults = try #require(UserDefaults(suiteName: suite))
		let size = CGSize(width: width, height: 800)
		window = FixedSizeWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
		window.animationBehavior = .none
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		let hosting = NSHostingController(rootView: WorkspaceView(model: workspace, tour: GuidedTour(defaults: defaults)).workspaceMinimumSize())
		hosting.sizingOptions = [.minSize]
		window.contentViewController = hosting
		window.setContentSize(size)
		window.orderFront(nil)
	}

	func close() {
		window.close()
		UserDefaults.standard.removePersistentDomain(forName: suite)
	}

	/// Settled once the window, both panes and the page's insets hold still for long
	/// enough to outlast Ask's slide and the window's wait for it to rest.
	func settle() async throws -> Shown {
		var last = ""
		var settled = 0
		var shown = read()
		for _ in 0..<300 where settled < 20 {
			try await Task.sleep(for: .milliseconds(20))
			window.layoutIfNeeded()
			shown = read()
			settled = shown.description == last ? settled + 1 : 0
			last = shown.description
		}
		try #require(settled >= 20, "the window settles: \(shown)")
		return shown
	}

	var innerSplit: NSSplitView? {
		splits(in: window.contentView).dropFirst().first
	}

	private func read() -> Shown {
		let all = splits(in: window.contentView)
		let sidebar = all.first?.arrangedSubviews.first?.frame.width ?? 0
		let inner = all.dropFirst().first?.arrangedSubviews ?? []
		let inspector = inner.count > 1 && workspace.isAssistantShown ? inner.last?.frame.width : nil
		let page = inner.first.flatMap(scrollView)
		return Shown(
			window: window.frame.width,
			sidebar: sidebar,
			inspector: inspector,
			insets: (page?.contentInsets.left ?? -1, page?.contentInsets.right ?? -1),
			months: workspace.fittingMonthCount
		)
	}

	private func splits(in view: NSView?) -> [NSSplitView] {
		guard let view else { return [] }
		return ((view as? NSSplitView).map { [$0] } ?? []) + view.subviews.flatMap { splits(in: $0) }
	}

	private func scrollView(in view: NSView) -> NSScrollView? {
		if let scroll = view as? NSScrollView, scroll.frame.width > Size.sidebar { return scroll }
		return view.subviews.lazy.compactMap { self.scrollView(in: $0) }.first
	}
}
