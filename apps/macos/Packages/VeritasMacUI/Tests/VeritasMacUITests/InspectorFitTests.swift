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

	/// The page a number of months needs: its gutters, the names, then a column a month.
	nonisolated static func page(fitting months: Int) -> Double {
		2 * Spacing.s5 + MonthsLayout.nameColumn + Double(months) * MonthsLayout.monthColumn
	}

	/// The months that fit are read from the width the page has beside Ask, to the point.
	@Test(arguments: [(page(fitting: 2) - 1, 1), (page(fitting: 2), 2), (page(fitting: 3), 3)])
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

/// Growing for Ask keeps the window on its screen, Ask never takes more than the
/// screen leaves beside the minimum page, and closing Ask gives back what it added.
/// Some tests turn Reduce Motion on for the whole process.
@MainActor
@Suite(.serialized, .processGlobals)
struct InspectorScreenTests {
	/// A plain window, constrained by AppKit on this Mac's own screen, whatever its
	/// width: one too narrow for the sidebar beside Ask, such as CI's 1024, takes the
	/// hide-the-sidebar path, and the simulated screens below pin each width down.
	@Test func atTheScreensRightEdgeOpeningAndWideningAskGrowLeftward() async throws {
		let start = min(1000, try #require(NSScreen.main).visibleFrame.width)
		let probe = try await InspectorProbe(width: start, placement: .mainScreenRightEdge)
		defer { probe.close() }
		_ = try await probe.settle()
		// With more than one display, AppKit may have put the window on another, and that's the one that counts.
		let screen = try #require(AskRoom.room(of: probe.window))
		let fitsTheSidebar = screen.width >= WorkspaceWindow.minimumSize.width + AskRoom.widths.lowerBound
		let besideAsk = fitsTheSidebar ? WorkspaceWindow.minimumSize.width : WorkspaceWindow.minimumSize.width - Size.sidebar
		probe.workspace.isAssistantShown = true
		let opened = try await probe.settle()
		let asked = try #require(opened.inspector, "\(opened)")
		#expect(opened.sidebarShown == fitsTheSidebar, "screen \(Int(screen.width)): \(opened)")
		#expect(near(asked, min(Size.inspector, screen.width - besideAsk)), "\(opened)")
		#expect(near(opened.window, max(start, besideAsk + asked)), "\(opened)")
		#expect(opened.maxX <= screen.maxX && opened.minX >= screen.minX, "opening Ask kept the window on screen \(screen): \(opened)")
		try await widen(probe, to: 480)
		let widened = try await probe.settle()
		let ask = try #require(widened.inspector)
		#expect(near(ask, min(480, screen.width - besideAsk)), "\(widened)")
		#expect(near(widened.window, max(start, besideAsk + ask)), "\(widened)")
		#expect(widened.maxX <= screen.maxX && widened.minX >= screen.minX, "widening Ask kept the window on screen \(screen): \(widened)")
		if fitsTheSidebar {
			#expect(widened.insets == (widened.sidebar, ask), "\(widened)")
		} else {
			try await expectThePageFitsBesideAskAlone(widened)
		}
	}

	@Test func aWindowTiledToTheRightHalfStaysOnScreenAsAskWidens() async throws {
		let room = NSRect(x: 0, y: 0, width: 2560, height: 1415)
		let probe = try await InspectorProbe(width: 1280, placement: .room(room, frame: NSRect(x: 1280, y: 0, width: 1280, height: 1415)))
		defer { probe.close() }
		_ = try await probe.settle()
		probe.workspace.isAssistantShown = true
		let opened = try await probe.settle()
		#expect(near(opened.window, 1280) && near(opened.maxX, 2560), "a 1280 window has room for Ask already: \(opened)")
		try await widen(probe, to: 420)
		let widened = try await probe.settle()
		#expect(near(widened.inspector ?? 0, 420) && near(widened.window, 1347), "\(widened)")
		#expect(widened.maxX <= room.maxX, "the window grew leftward, inside the screen: \(widened)")
	}

	@Test func onA1280DisplayAskStopsWhereThePageWouldLoseItsMinimum() async throws {
		let room = NSRect(x: 0, y: 0, width: 1280, height: 775)
		let probe = try await InspectorProbe(width: 1280, placement: .room(room, frame: room))
		defer { probe.close() }
		_ = try await probe.settle()
		probe.workspace.isAssistantShown = true
		_ = try await probe.settle()
		try await widen(probe, to: 480)
		let widened = try await probe.settle()
		let ask = try #require(widened.inspector)
		#expect(near(ask, 1280 - 927), "Ask takes only what the screen leaves: \(widened)")
		#expect(near(widened.window, 1280) && near(widened.minX, 0) && near(widened.maxX, 1280), "\(widened)")
		#expect(widened.window - widened.sidebar - ask >= InspectorFitTests.pageMinimum, "\(widened)")
	}

	@Test func closingAskGivesBackTheWidthItAdded() async throws {
		let room = NSRect(x: 0, y: 0, width: 2560, height: 1415)
		let probe = try await InspectorProbe(width: 1000, placement: .room(room, frame: NSRect(x: 1560, y: 0, width: 1000, height: 800)))
		defer { probe.close() }
		let before = try await probe.settle()
		probe.workspace.isAssistantShown = true
		let opened = try await probe.settle()
		#expect(near(opened.window, 1267) && near(opened.maxX, 2560), "\(opened)")
		probe.workspace.isAssistantShown = false
		let closed = try await probe.settle()
		#expect(near(closed.window, before.window) && near(closed.minX, before.minX), "back to \(before): \(closed)")
	}

	/// A width the person chose while Ask was open stays theirs; only Ask's own growth goes.
	@Test func closingAskAfterAResizeTakesBackOnlyAsksGrowth() async throws {
		let probe = try await InspectorProbe(width: 1000)
		defer { probe.close() }
		_ = try await probe.settle()
		probe.workspace.isAssistantShown = true
		_ = try await probe.settle()
		probe.window.setContentSize(CGSize(width: 1400, height: 800))
		_ = try await probe.settle()
		probe.workspace.isAssistantShown = false
		let closed = try await probe.settle()
		#expect(near(closed.window, 1400 - 267), "\(closed)")
	}

	@Test func closingAskAtTheMinimumStopsAtTheWindowsMinimum() async throws {
		let probe = try await InspectorProbe(width: 927)
		defer { probe.close() }
		_ = try await probe.settle()
		probe.workspace.isAssistantShown = true
		_ = try await probe.settle()
		try await widen(probe, to: 420)
		let widened = try await probe.settle()
		#expect(near(widened.window, 1347), "\(widened)")
		probe.workspace.isAssistantShown = false
		let closed = try await probe.settle()
		#expect(near(closed.window, 927), "\(closed)")
	}

	/// A 1024 point display has no room for the sidebar, the page and Ask, so Ask hides the sidebar.
	static let narrow = NSRect(x: 0, y: 0, width: 1024, height: 740)

	/// With Reduce Motion too, as CI's macOS 27.0.1 runner has it: the sidebar still
	/// reaches AppKit animated, in no time, or AppKit widens the window for it.
	@Test(arguments: [false, true])
	func onANarrowDisplayOpeningAskHidesTheSidebarAndClosingBringsItBack(reduceMotion: Bool) async throws {
		let motion = ReduceMotion(reduceMotion)
		defer { motion.end() }
		let probe = try await InspectorProbe(width: 1024, placement: .room(Self.narrow, frame: Self.narrow))
		defer { probe.close() }
		let before = try await probe.settle()
		try #require(before.sidebarShown, "\(before)")
		probe.workspace.isAssistantShown = true
		let opened = try await probe.settle()
		let ask = try #require(opened.inspector)
		#expect(!opened.sidebarShown, "Ask hid the sidebar: \(opened)")
		#expect(opened.minX >= Self.narrow.minX && opened.maxX <= Self.narrow.maxX, "\(opened)")
		#expect(near(ask, Size.inspector), "Ask opens at its usual width, with the sidebar's room: \(opened)")
		try await expectThePageFitsBesideAskAlone(opened)
		probe.workspace.isAssistantShown = false
		let closed = try await probe.settle()
		#expect(closed.sidebarShown, "closing Ask brought the sidebar back: \(closed)")
		#expect(near(closed.window, before.window) && near(closed.minX, before.minX), "\(closed)")
	}

	@Test(arguments: [false, true])
	func onANarrowDisplayAWindowAtItsMinimumGrowsOnScreenForAsk(reduceMotion: Bool) async throws {
		let motion = ReduceMotion(reduceMotion)
		defer { motion.end() }
		let probe = try await InspectorProbe(width: 927, placement: .room(Self.narrow, frame: NSRect(x: 97, y: 0, width: 927, height: 740)))
		defer { probe.close() }
		_ = try await probe.settle()
		probe.workspace.isAssistantShown = true
		let opened = try await probe.settle()
		let ask = try #require(opened.inspector)
		#expect(!opened.sidebarShown, "\(opened)")
		#expect(near(opened.window, 675 + ask) && opened.maxX <= Self.narrow.maxX && opened.minX >= Self.narrow.minX, "\(opened)")
		try await expectThePageFitsBesideAskAlone(opened)
		probe.workspace.isAssistantShown = false
		let closed = try await probe.settle()
		#expect(closed.sidebarShown && near(closed.window, 927) && near(closed.minX, 97), "\(closed)")
	}

	/// Showing the sidebar again is the person's call, and there's no room for both, so Ask closes.
	@Test func onANarrowDisplayShowingTheSidebarAgainClosesAsk() async throws {
		let probe = try await InspectorProbe(width: 1024, placement: .room(Self.narrow, frame: Self.narrow))
		defer { probe.close() }
		_ = try await probe.settle()
		probe.workspace.isAssistantShown = true
		_ = try await probe.settle()
		try probe.toggleSidebar()
		let shown = try await probe.settle()
		#expect(shown.sidebarShown && shown.inspector == nil && !probe.workspace.isAssistantShown, "\(shown)")
		#expect(shown.maxX <= Self.narrow.maxX, "\(shown)")
		probe.workspace.isAssistantShown = true
		let again = try await probe.settle()
		#expect(!again.sidebarShown && again.inspector != nil, "opening Ask again hides it again: \(again)")
	}

	/// A sidebar the person hid stays hidden when Ask closes.
	@Test func aSidebarThePersonHidBeforeAskStaysHidden() async throws {
		let probe = try await InspectorProbe(width: 1024, placement: .room(Self.narrow, frame: Self.narrow))
		defer { probe.close() }
		_ = try await probe.settle()
		try probe.toggleSidebar()
		let hidden = try await probe.settle()
		try #require(!hidden.sidebarShown, "\(hidden)")
		probe.workspace.isAssistantShown = true
		_ = try await probe.settle()
		probe.workspace.isAssistantShown = false
		let closed = try await probe.settle()
		#expect(!closed.sidebarShown, "\(closed)")
	}

	/// On a screen with room for all three, hiding and showing the sidebar leaves Ask open and the window on screen.
	@Test func onAWideDisplayTheSidebarComesAndGoesBesideAsk() async throws {
		let room = NSRect(x: 0, y: 0, width: 1440, height: 875)
		let probe = try await InspectorProbe(width: 1267, placement: .room(room, frame: NSRect(x: 173, y: 0, width: 1267, height: 800)))
		defer { probe.close() }
		_ = try await probe.settle()
		probe.workspace.isAssistantShown = true
		let opened = try await probe.settle()
		#expect(opened.sidebarShown, "\(opened)")
		try probe.toggleSidebar()
		let hidden = try await probe.settle()
		#expect(!hidden.sidebarShown && hidden.inspector != nil, "\(hidden)")
		try probe.toggleSidebar()
		let shown = try await probe.settle()
		#expect(shown.sidebarShown && shown.inspector != nil && shown.maxX <= room.maxX, "\(shown)")
		#expect(near(shown.window, 1267) && near(shown.minX, 173), "showing the sidebar keeps the window where it was: \(shown)")
	}

	/// Whatever widens the window while Ask is open, other than the person dragging
	/// its edge, the window comes back onto its screen.
	@Test func whateverWidensTheWindowWhileAskIsOpenItStaysOnItsScreen() async throws {
		let room = NSRect(x: 0, y: 0, width: 1800, height: 1000)
		let probe = try await InspectorProbe(width: 927, placement: .room(room, frame: NSRect(x: 873, y: 0, width: 927, height: 800)))
		defer { probe.close() }
		_ = try await probe.settle()
		probe.workspace.isAssistantShown = true
		let opened = try await probe.settle()
		try #require(near(opened.window, 927 + Size.inspector) && near(opened.maxX, room.maxX), "\(opened)")
		probe.window.setFrame(NSRect(x: opened.minX, y: 0, width: opened.window + 140, height: 800), display: true)
		let widened = try await probe.settle()
		#expect(near(widened.window, opened.window + 140) && widened.maxX <= room.maxX, "\(widened)")
	}

	/// The app's launch builds a second reader for the window before the first leaves it.
	@Test func whenASecondReaderArrivesBeforeTheFirstLeavesAskStillGrowsOnScreenAndGivesItBack() async throws {
		let room = NSRect(x: 0, y: 0, width: 1800, height: 1071)
		let window = InspectorProbe.screenWindow(room: room)
		defer { window.close() }
		window.setFrame(NSRect(x: 873, y: 0, width: 927, height: 800), display: false)
		let ask = AskRoom()
		let first = NSView()
		let second = NSView()
		ask.attach(window, from: first)
		ask.attach(window, from: second)
		ask.attach(nil, from: first)
		ask.askChanged(to: Size.inspector)
		#expect(near(window.frame.width, 927 + Size.inspector) && near(window.frame.maxX, room.maxX), "\(window.frame)")
		ask.askChanged(to: 0)
		for _ in 0..<100 where !near(window.frame.width, 927) {
			try await Task.sleep(for: .milliseconds(10))
		}
		#expect(near(window.frame.width, 927) && near(window.frame.minX, 873), "\(window.frame)")
	}

	/// A laptop's screen with a wider display to its right, where opening Ask once ran the window off its screen.
	static let sideBySide = [NSRect(x: 0, y: 0, width: 1800, height: 1071), NSRect(x: 1800, y: 0, width: 2560, height: 1440)]

	@Test func withAnotherScreenToTheRightAskOpensOnThisOneAndClosingGivesBackTheWidthAndPlace() async throws {
		let probe = try await InspectorProbe(width: 927, placement: .screens(Self.sideBySide, frame: NSRect(x: 873, y: 0, width: 927, height: 800)))
		defer { probe.close() }
		let before = try await probe.settle()
		probe.workspace.isAssistantShown = true
		let opened = try await probe.settle()
		#expect(near(opened.window, 927 + Size.inspector) && near(opened.maxX, 1800) && opened.minX >= 0, "Ask stayed on the screen the window was on: \(opened)")
		probe.workspace.isAssistantShown = false
		let closed = try await probe.settle()
		#expect(near(closed.window, before.window) && near(closed.minX, before.minX), "back to \(before): \(closed)")
	}

	@Test func carriedToTheOtherScreenWithAskOpenClosingAskGivesBackItsWidthThere() async throws {
		let probe = try await InspectorProbe(width: 927, placement: .screens(Self.sideBySide, frame: NSRect(x: 873, y: 0, width: 927, height: 800)))
		defer { probe.close() }
		_ = try await probe.settle()
		probe.workspace.isAssistantShown = true
		let opened = try await probe.settle()
		try #require(near(opened.window, 927 + Size.inspector), "\(opened)")
		probe.carry(to: NSRect(x: 4360 - opened.window, y: 0, width: opened.window, height: 800))
		let carried = try await probe.settle()
		#expect(near(carried.window, opened.window) && near(carried.maxX, 4360), "\(carried)")
		probe.workspace.isAssistantShown = false
		let closed = try await probe.settle()
		#expect(near(closed.window, 927) && near(closed.maxX, 4360), "\(closed)")
	}

	/// The person may drag the window's edge onto the next screen; only Ask's own width goes when it closes.
	@Test func draggingTheEdgeOntoTheNextScreenWithAskOpenIsLeftWhereThePersonPutIt() async throws {
		let probe = try await InspectorProbe(width: 927, placement: .screens(Self.sideBySide, frame: NSRect(x: 873, y: 0, width: 927, height: 800)))
		defer { probe.close() }
		_ = try await probe.settle()
		probe.workspace.isAssistantShown = true
		let opened = try await probe.settle()
		try #require(near(opened.window, 927 + Size.inspector) && near(opened.maxX, 1800), "\(opened)")
		let dragged = try await probe.drag(to: NSRect(x: opened.minX, y: 0, width: opened.window + 400, height: 800))
		#expect(near(dragged.window, opened.window + 400) && near(dragged.maxX, 2200), "the drag wasn't undone: \(dragged)")
		probe.window.setFrame(NSRect(x: dragged.minX, y: 100, width: dragged.window, height: 700), display: true)
		let shorter = try await probe.settle()
		#expect(near(shorter.maxX, 2200), "a resize that doesn't widen leaves the window where the person put it: \(shorter)")
		probe.workspace.isAssistantShown = false
		let closed = try await probe.settle()
		#expect(near(closed.window, dragged.window - Size.inspector), "\(closed)")
	}

	/// Hiding the sidebar with Ask closed gives Ask the sidebar's room before it opens.
	@Test func hidingTheSidebarWithAskClosedWidensWhatAskMayTake() {
		let window = InspectorProbe.screenWindow(room: NSRect(x: 0, y: 0, width: 1200, height: 800))
		defer { window.close() }
		let room = AskRoom()
		let reader = NSView()
		room.attach(window, from: reader)
		#expect(near(room.limit, 1200 - WorkspaceWindow.minimumSize.width), "\(room.limit)")
		_ = room.sidebarChanged(to: .detailOnly)
		#expect(near(room.limit, AskRoom.widths.upperBound), "\(room.limit)")
	}

	@Test func onAScreenWithLittleRoomBesideTheSidebarAskOpensAtItsWidthOnceTheSidebarIsHidden() async throws {
		let room = NSRect(x: 0, y: 0, width: 1200, height: 800)
		let probe = try await InspectorProbe(width: 1000, placement: .room(room, frame: NSRect(x: 0, y: 0, width: 1000, height: 800)))
		defer { probe.close() }
		_ = try await probe.settle()
		try probe.toggleSidebar()
		let hidden = try await probe.settle()
		try #require(!hidden.sidebarShown, "\(hidden)")
		probe.workspace.isAssistantShown = true
		let opened = try await probe.settle()
		#expect(near(try #require(opened.inspector), Size.inspector), "\(opened)")
		try await widen(probe, to: AskRoom.widths.upperBound)
		let widened = try await probe.settle()
		#expect(near(try #require(widened.inspector), AskRoom.widths.upperBound), "\(widened)")
		#expect(widened.maxX <= room.maxX, "\(widened)")
	}

	/// Narrowed below 927 + Ask while the sidebar was hidden, the window grows for the
	/// sidebar coming back, leftward where the screen's edge is in the way.
	@Test func showingTheSidebarInANarrowedWindowGrowsItOnScreen() async throws {
		let room = NSRect(x: 0, y: 0, width: 1440, height: 875)
		let probe = try await InspectorProbe(width: 1267, placement: .room(room, frame: NSRect(x: 173, y: 0, width: 1267, height: 800)))
		defer { probe.close() }
		_ = try await probe.settle()
		probe.workspace.isAssistantShown = true
		_ = try await probe.settle()
		try probe.toggleSidebar()
		_ = try await probe.settle()
		probe.window.setFrame(NSRect(x: 340, y: 0, width: 1100, height: 800), display: true)
		let narrowed = try await probe.settle()
		try #require(!narrowed.sidebarShown && near(narrowed.window, 1100), "\(narrowed)")
		try probe.toggleSidebar()
		let shown = try await probe.settle()
		#expect(shown.sidebarShown && shown.inspector != nil, "\(shown)")
		#expect(near(shown.window, 1267) && near(shown.minX, 173), "\(shown)")
	}

	/// A budget switch and the lesson replay each build a new split view under the same
	/// window, and the new one shows its sidebar whatever the old one did.
	@Test(arguments: InspectorProbe.Rebuild.allCases)
	func afterTheWorkspaceIsRebuiltTheSidebarComesAndGoesBesideAsk(_ rebuild: InspectorProbe.Rebuild) async throws {
		let room = NSRect(x: 0, y: 0, width: 1440, height: 875)
		let probe = try await InspectorProbe(width: 927, placement: .room(room, frame: NSRect(x: 173, y: 0, width: 927, height: 800)))
		defer { probe.close() }
		_ = try await probe.settle()
		try probe.toggleSidebar()
		_ = try await probe.settle()
		try await probe.rebuild(rebuild)
		probe.workspace.isAssistantShown = true
		let opened = try await probe.settle()
		try #require(opened.sidebarShown && opened.inspector != nil, "\(opened)")
		try probe.toggleSidebar()
		let hidden = try await probe.settle()
		#expect(!hidden.sidebarShown && hidden.inspector != nil && near(hidden.window, 1267) && near(hidden.minX, 173), "\(hidden)")
		try probe.toggleSidebar()
		let shown = try await probe.settle()
		#expect(shown.sidebarShown && shown.inspector != nil && near(shown.window, 1267) && near(shown.minX, 173), "\(shown)")
	}

	@Test(arguments: InspectorProbe.Rebuild.allCases)
	func afterTheWorkspaceIsRebuiltANarrowDisplayKeepsTheWindowWhereItIs(_ rebuild: InspectorProbe.Rebuild) async throws {
		let probe = try await InspectorProbe(width: 1024, placement: .room(Self.narrow, frame: NSRect(x: 0, y: 0, width: 1024, height: 740)))
		defer { probe.close() }
		_ = try await probe.settle()
		try await probe.rebuild(rebuild)
		probe.workspace.isAssistantShown = true
		let opened = try await probe.settle()
		#expect(!opened.sidebarShown && opened.inspector != nil && near(opened.window, 1024) && near(opened.minX, 0), "\(opened)")
		try probe.toggleSidebar()
		let shown = try await probe.settle()
		#expect(shown.sidebarShown && shown.inspector == nil && near(shown.window, 1024) && near(shown.minX, 0), "\(shown)")
		try probe.toggleSidebar()
		let hidden = try await probe.settle()
		#expect(!hidden.sidebarShown && near(hidden.window, 1024) && near(hidden.minX, 0), "\(hidden)")
	}

	/// Moved with Ask open to a screen too narrow for the sidebar beside it, the window hides it there too.
	@Test func movingToANarrowerScreenHidesTheSidebarForAsk() async throws {
		let room = NSRect(x: 0, y: 0, width: 1440, height: 875)
		let probe = try await InspectorProbe(width: 1267, placement: .room(room, frame: NSRect(x: 173, y: 0, width: 1267, height: 800)))
		defer { probe.close() }
		_ = try await probe.settle()
		probe.workspace.isAssistantShown = true
		let opened = try await probe.settle()
		try #require(opened.sidebarShown, "\(opened)")
		probe.move(to: Self.narrow, frame: NSRect(x: 0, y: 0, width: 1024, height: 740))
		let moved = try await probe.settle()
		#expect(!moved.sidebarShown && moved.inspector != nil && moved.maxX <= Self.narrow.maxX, "\(moved)")
		#expect(probe.window.contentMinSize.width <= Self.narrow.width, "minimum \(probe.window.contentMinSize.width): \(moved)")
	}

	/// With the sidebar hidden, the page spans the window on 27.3 (inset by Ask alone)
	/// and sits beside Ask on 27.0.1; either way it keeps its own minimum.
	private func expectThePageFitsBesideAskAlone(_ shown: InspectorProbe.Shown) async throws {
		let ask = try #require(shown.inspector)
		#expect(shown.insets.1 == ask, "\(shown)")
		#expect(shown.window - shown.insets.0 - shown.insets.1 >= InspectorFitTests.pageMinimum, "\(shown)")
		let alone = try await PageMinimumWidthTests.minimumWidth(of: .screen(.budget))
		#expect(alone + ask + 1 <= shown.window, "the page's own \(Int(alone)) fits beside Ask as on macOS 27.0.1: \(shown)")
	}

	private func near(_ a: CGFloat, _ b: CGFloat) -> Bool {
		abs(a - b) < 0.5
	}

	private func widen(_ probe: InspectorProbe, to width: CGFloat) async throws {
		let inner = try #require(probe.innerSplit)
		inner.setPosition(probe.window.frame.width - width, ofDividerAt: 0)
	}
}

/// Reduce Motion as NSWorkspace reports it, on until `end()` when `isOn`.
@MainActor
final class ReduceMotion {
	private let method: Method?
	private let original: IMP?

	init(_ isOn: Bool) {
		guard isOn, let method = class_getInstanceMethod(NSWorkspace.self, #selector(getter: NSWorkspace.accessibilityDisplayShouldReduceMotion)) else {
			method = nil
			original = nil
			return
		}
		let on: @convention(block) (NSWorkspace) -> Bool = { _ in true }
		self.method = method
		original = method_setImplementation(method, imp_implementationWithBlock(on))
		precondition(Motion.systemReducesMotion)
	}

	func end() {
		if let method, let original { method_setImplementation(method, original) }
	}
}

@MainActor
final class InspectorProbe {
	/// Free of any real screen, so a test's widths don't depend on the Mac running it.
	private final class FixedSizeWindow: NSWindow, ScreenRoom {
		var screenRoom: NSRect? { NSRect(x: 0, y: 0, width: 4000, height: 2000) }
		override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
	}

	/// A window on a screen of a given size. AppKit would keep it on this Mac's real
	/// screen instead, and it never keeps a window inside a screen's sides anyway.
	private final class RoomWindow: NSWindow, ScreenRoom {
		var screenRoom: NSRect?
		override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
	}

	/// On whichever of several screens holds most of it, as AppKit picks a window's screen,
	/// and draggable by its edge.
	private final class ScreensWindow: NSWindow, ScreenRoom {
		var screens: [NSRect] = []
		var isDragged = false
		var screenRoom: NSRect? {
			screens.max { overlap($0) < overlap($1) }
		}
		override var inLiveResize: Bool { isDragged }
		override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

		private func overlap(_ screen: NSRect) -> CGFloat {
			let shared = screen.intersection(frame)
			return shared.width * shared.height
		}
	}

	enum Placement {
		/// Anywhere, on a screen wider than any test needs.
		case free
		/// On a screen whose visible frame is `room`, at `frame`.
		case room(NSRect, frame: NSRect)
		/// At `frame`, among screens whose visible frames are `screens`.
		case screens([NSRect], frame: NSRect)
		/// A plain window on the Mac's own main screen, its right edge on the screen's.
		case mainScreenRightEdge
	}

	struct Shown: CustomStringConvertible {
		let window: CGFloat
		let sidebar: CGFloat
		let inspector: CGFloat?
		let insets: (CGFloat, CGFloat)
		let months: Int
		let minX: CGFloat
		let maxX: CGFloat
		let sidebarShown: Bool

		var description: String {
			"window \(Int(window)) from \(Int(minX)) to \(Int(maxX)), sidebar \(sidebarShown ? "\(Int(sidebar))" : "hidden"), Ask \(inspector.map { "\(Int($0))" } ?? "closed"), page insets \(Int(insets.0))/\(Int(insets.1)), \(months) months"
		}
	}

	/// A bare window on a screen of a given size, for AskRoom without any layout.
	static func screenWindow(room: NSRect) -> NSWindow {
		let window = RoomWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled, .resizable], backing: .buffered, defer: true)
		window.screenRoom = room
		window.isReleasedWhenClosed = false
		return window
	}

	enum Rebuild: CaseIterable {
		case budgetSwitch, lessonReplay
	}

	/// What WorkspaceWindow puts under `.workspaceMinimumSize()`, so the workspace can leave and come back.
	private struct Root: View {
		let model: WorkspaceModel
		let tour: GuidedTour

		var body: some View {
			Group {
				if let lesson = model.lessonReplay {
					LessonReplayView(lesson: lesson, close: model.endLessonReplay)
				} else if model.phase == .open {
					WorkspaceView(model: model, tour: tour)
				} else {
					Color.clear
				}
			}
			.workspaceMinimumSize()
		}
	}

	let workspace: WorkspaceModel
	let window: NSWindow
	private let suite: String

	init(width: CGFloat, placement: Placement = .free) async throws {
		_ = NSApplication.shared
		workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		workspace.chooseMonthCount(nil)
		await workspace.reopen(document: StubLaunch.budgetDocument)
		workspace.go(to: .screen(.budget))
		suite = "veritas-inspector-fit-\(UUID().uuidString)"
		let defaults = try #require(UserDefaults(suiteName: suite))
		let size = CGSize(width: width, height: 800)
		let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
		var frame: NSRect?
		switch placement {
		case .free:
			window = FixedSizeWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
		case .room(let room, let placed):
			let window = RoomWindow(contentRect: NSRect(origin: .zero, size: placed.size), styleMask: style, backing: .buffered, defer: false)
			window.screenRoom = room
			self.window = window
			frame = placed
		case .screens(let screens, let placed):
			let window = ScreensWindow(contentRect: NSRect(origin: .zero, size: placed.size), styleMask: style, backing: .buffered, defer: false)
			window.screens = screens
			self.window = window
			frame = placed
		case .mainScreenRightEdge:
			let screen = try #require(NSScreen.main, "a main screen").visibleFrame
			window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
			frame = NSRect(x: screen.maxX - width, y: screen.maxY - 800, width: width, height: 800)
		}
		window.animationBehavior = .none
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		let hosting = NSHostingController(rootView: Root(model: workspace, tour: GuidedTour(defaults: defaults)))
		hosting.sizingOptions = [.minSize]
		window.contentViewController = hosting
		window.setContentSize(size)
		if let frame { window.setFrame(frame, display: false) }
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

	func rebuild(_ rebuild: Rebuild) async throws {
		switch rebuild {
		case .budgetSwitch:
			await workspace.closeBudget()
			_ = try await settle()
			await workspace.reopen(document: StubLaunch.budgetDocument)
			workspace.go(to: .screen(.budget))
		case .lessonReplay:
			workspace.replayLesson()
			_ = try await settle()
			workspace.endLessonReplay()
		}
		_ = try await settle()
		try #require(splits(in: window.contentView).count >= 2, "the workspace is back")
	}

	/// As AppKit does when the window lands on another screen.
	func move(to room: NSRect, frame: NSRect) {
		(window as? RoomWindow)?.screenRoom = room
		window.setFrame(frame, display: true)
		NotificationCenter.default.post(name: NSWindow.didChangeScreenNotification, object: window)
	}

	/// As the person carries the window to `frame`, onto whichever screen holds most of it there.
	func carry(to frame: NSRect) {
		let before = AskRoom.room(of: window)
		window.setFrame(frame, display: true)
		if AskRoom.room(of: window) != before {
			NotificationCenter.default.post(name: NSWindow.didChangeScreenNotification, object: window)
		}
	}

	/// As the person drags the window's edge to `frame`, held there until the window settles.
	func drag(to frame: NSRect) async throws -> Shown {
		let window = try #require(window as? ScreensWindow, "a window among screens")
		window.isDragged = true
		defer { window.isDragged = false }
		window.setFrame(frame, display: true)
		return try await settle()
	}

	/// As the toolbar's sidebar button does it.
	func toggleSidebar() throws {
		let split = try #require(splits(in: window.contentView).first)
		let controller = try #require(split.delegate as? NSSplitViewController, "the sidebar's split view controller")
		controller.toggleSidebar(nil)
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
			months: workspace.fittingMonthCount,
			minX: window.frame.minX,
			maxX: window.frame.maxX,
			sidebarShown: all.first.map { split in split.arrangedSubviews.first.map { !split.isSubviewCollapsed($0) && $0.frame.width > 0 } ?? false } ?? false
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
