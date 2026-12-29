import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// An account's page in a window too short for everything on it: the title and the table stay, and what is between them scrolls.
@MainActor
@Suite(.serialized, .processGlobals)
struct AccountPageTests {
	private typealias Press = ConfirmButtonPressTests

	/// What scrolls over the table.
	static func middle(of host: NSView) -> NSScrollView? {
		TakeoverWindow.views(in: host, of: NSScrollView.self)
			.filter { !($0.documentView is NSTableView) && $0.frame.width > host.bounds.width / 2 }
			.max { $0.frame.width < $1.frame.width }
	}

	private func withPage(_ scene: StubInterest.Scene, size: CGSize = InterestScreens.smallest, _ body: (TakeoverWindow, WorkspaceModel) async throws -> Void) async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(scene)
			let window = TakeoverWindow(size: size) {
				AccountRegisterScreen(workspace: workspace, accountID: InterestScreens.account(scene))
			}
			defer { window.close() }
			_ = try await Press.find("interest.needsYou", in: window)
			await window.settle(0.5)
			try await body(window, workspace)
		}
	}

	private func onScreen(_ view: NSView) -> CGRect {
		view.window?.convertToScreen(view.convert(view.bounds, to: nil)) ?? .null
	}

	private func frame(_ identifier: String, in window: TakeoverWindow) async throws -> CGRect {
		try #require(try await Press.find(identifier, in: window) as? any NSAccessibilityElementProtocol, "\(identifier) has a frame").accessibilityFrame()
	}

	private func expectTitleAndTable(in window: TakeoverWindow, _ when: String) async throws {
		let page = onScreen(window.host), title = try await frame("account.title", in: window)
		#expect(!title.isEmpty && page.insetBy(dx: -0.5, dy: -0.5).contains(title), "\(when): the title is at \(title) in \(page)")
		let rows = InterestFitTests.wholeRows(in: window.host)
		#expect(rows >= 2, "\(when): \(rows) rows show")
	}

	@Test(arguments: [(StubInterest.Scene.several, "2026-08-31"), (.many, "2026-05-31")])
	func theOldestMonthShowsWhole(scene: StubInterest.Scene, end: String) async throws {
		try await withPage(scene) { window, _ in
			try await expectTitleAndTable(in: window, "\(scene)")
			let shown = onScreen(try #require(Self.middle(of: window.host)))
			for part in ["facts", "add", "skip"] {
				let frame = try await frame("interest.savings.\(end).\(part)", in: window)
				#expect(!frame.isEmpty && shown.contains(frame), "\(part) is at \(frame) in \(shown)")
			}
		}
	}

	@Test func showThemLeavesTheTitleAndTheTable() async throws {
		try await withPage(.many) { window, _ in
			try await Press.press("interest.hidden.show", in: window)
			#expect(await window.until { Press.element("interest.hidden", in: window.host) == nil })
			await window.settle(0.6)
			try await expectTitleAndTable(in: window, "after Show Them")
			let middle = try #require(Self.middle(of: window.host))
			#expect((middle.documentView?.frame.height ?? 0) > middle.contentView.bounds.height + 1, "what waits scrolls")
			#expect(onScreen(middle).maxX <= onScreen(window.host).maxX + 0.5, "its scroll bar is on the page")
		}
	}

	@Test(arguments: [StubInterest.Scene.waiting, .stillPaying])
	func openDetailsLeaveTheTitleAndTheTable(scene: StubInterest.Scene) async throws {
		DetailsKind.forgetChoices()
		defer { DetailsKind.forgetChoices() }
		try await withPage(scene) { window, _ in
			@MainActor func isOpen() -> Bool { Press.element("register.details", in: window.host).map { Press.spoken(in: $0).contains("Expanded") } ?? false }
			_ = try await Press.find("register.details", in: window)
			if !isOpen() { try await Press.press("register.details", in: window) }
			#expect(await window.until { isOpen() }, "Details open")
			await window.settle(0.6)
			try await expectTitleAndTable(in: window, "with Details open")
		}
	}

	/// Rows scrolled away take no clicks over the title or among the filters. Both points are empty there: a click on
	/// the table's header would wait for the mouse for good.
	@Test(.timeLimit(.minutes(1)))
	func rowsScrolledAwayTakeNoClicks() async throws {
		try await withPage(.many, size: CGSize(width: 674, height: 382)) { window, workspace in
			let skip = try await window.middle(of: "interest.savings.2026-05-31.skip"), steps = workspace.stepCount
			let middle = try #require(Self.middle(of: window.host))
			let table = try #require(TakeoverWindow.views(in: window.host, of: NSTableView.self).first?.enclosingScrollView)
			let shown = middle.convert(middle.bounds, to: window.host), rows = table.convert(table.bounds, to: window.host)
			let away = (middle.documentView?.frame.height ?? 0) - middle.contentView.bounds.height
			try #require((shown.maxY..<rows.minY).contains(skip.y), "Skip at \(skip.y) is behind the filters, from \(shown.maxY) to \(rows.minY)")
			try #require((0..<shown.minY).contains(skip.y - away), "scrolled by \(away), Skip is behind the title, which ends at \(shown.minY)")

			window.click(skip)
			await window.settle(0.5)
			#expect(workspace.stepCount == steps, "Skip behind the filters")

			@MainActor func scroll(to offset: CGFloat) async {
				middle.contentView.scroll(to: CGPoint(x: 0, y: offset))
				middle.reflectScrolledClipView(middle.contentView)
				await window.settle(0.3)
			}
			await scroll(to: away)
			window.click(CGPoint(x: skip.x, y: skip.y - away))
			await window.settle(0.5)
			#expect(workspace.stepCount == steps, "Skip behind the title")

			await scroll(to: skip.y - shown.midY)
			window.click(CGPoint(x: skip.x, y: shown.midY))
			#expect(await window.until { workspace.stepCount == steps + 1 }, "Skip where it shows takes the click")
		}
	}

	@Observable final class Opening {
		var isOpen = false
	}

	private struct Opened: View {
		let opening: Opening
		let workspace: WorkspaceModel

		var body: some View {
			Group {
				if opening.isOpen { AccountRegisterScreen(workspace: workspace, accountID: "savings") } else { Color.clear }
			}
			.environment(\.focusRequest, workspace.focusRequest)
		}
	}

	/// The app's window is up before an account opens in it, so the page takes no keys until it is asked to.
	@Test(arguments: [StubInterest.Scene.off, .many])
	func openingAnAccountLeavesTheKeysWhereTheyAre(scene: StubInterest.Scene) async throws {
		try await InterestScreens.on {
			let workspace = try await InterestScreens.workspace(scene)
			let opening = Opening()
			let window = TakeoverWindow(size: InterestScreens.smallest) { Opened(opening: opening, workspace: workspace) }
			defer { window.close() }
			window.window.makeFirstResponder(nil)
			opening.isOpen = true
			_ = try await Press.find("register.search", in: window)
			if scene == .many { _ = try await Press.find("interest.needsYou", in: window) }
			await window.settle(0.6)
			#expect(window.window.firstResponder === window.window, "the keys went to \(String(describing: window.window.firstResponder))")

			workspace.focusRequest += 1
			#expect(await window.until { window.window.firstResponder is RegisterNSTable }, "the table takes them when the page is asked to")
		}
	}

	@Observable final class Tall {
		var focus: Int?
		var table: CGFloat = 0
	}

	private struct TallPage: View {
		let state: Tall
		let rows: Int
		@FocusState private var focused: Int?

		var body: some View {
			AccountPage {
				Text("Savings").frame(height: 60)
			} over: {
				VStack(spacing: 0) {
					ForEach(0..<rows, id: \.self) { row in
						Text("\(row)")
							.frame(maxWidth: .infinity)
							.frame(height: 40)
							.focusable()
							.focused($focused, equals: row)
							.revealsWhenFocused("row.\(row)")
					}
				}
			} filters: {
				Color.clear.frame(height: 40)
			} table: {
				Color.clear.onGeometryChange(for: CGFloat.self, of: \.size.height) { state.table = $0 }
			}
			.onChange(of: state.focus) { focused = state.focus }
		}
	}

	@Test(arguments: [(456.0, 40, 120.0), (748, 40, 164), (456, 2, 268)])
	func theTableGivesWayOnlyToItsLeast(height: Double, rows: Int, table: Double) async throws {
		let state = Tall()
		let window = TakeoverWindow(size: CGSize(width: 674, height: height)) { TallPage(state: state, rows: rows) }
		defer { window.close() }
		#expect(await window.until { abs(state.table - table) < 0.5 }, "the table is \(state.table) tall")
	}

	@Test func theKeysBringTheirRowIntoViewAndScroll() async throws {
		let state = Tall()
		let window = TakeoverWindow(size: CGSize(width: 674, height: 456)) { TallPage(state: state, rows: 20) }
		defer { window.close() }
		let middle = try #require(Self.middle(of: window.host))
		state.focus = 0
		await window.settle(0.3)
		let screen = middle.contentView.bounds.height - Size.row, end = 808 - middle.contentView.bounds.height
		await window.pressNow(.down)
		#expect(middle.contentView.bounds.minY < 5, "↓ is the control's own")
		await window.pressNow(.pageDown)
		#expect(await window.until { abs(middle.contentView.bounds.minY - screen) < 5 }, "Page Down scrolls to \(middle.contentView.bounds.minY)")
		await window.pressNow(.end)
		#expect(await window.until { abs(middle.contentView.bounds.minY - end) < 1 }, "End scrolls to \(middle.contentView.bounds.minY)")
		await window.pressNow(.home)
		#expect(await window.until { middle.contentView.bounds.minY < 1 }, "Home scrolls to \(middle.contentView.bounds.minY)")

		state.focus = 15
		#expect(await window.until {
			let shown = middle.contentView.bounds
			return shown.minY <= 604 && shown.maxY >= 644
		}, "row 15 is in \(middle.contentView.bounds)")
		state.focus = 1
		#expect(await window.until { middle.contentView.bounds.minY <= 44 }, "row 1 is in \(middle.contentView.bounds)")
		await window.pressNow(.home)
		#expect(await window.until { middle.contentView.bounds.minY < 1 }, "Home works again after a row was brought into view")
	}
}
