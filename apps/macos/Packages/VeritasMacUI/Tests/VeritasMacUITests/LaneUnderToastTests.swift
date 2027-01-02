import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
import VeritasTestSupport
@testable import VeritasMacUI

/// A click on Bills' Paid lane opens it even when the undo toast leaves at that moment, and the page stays put under the pointer.
@MainActor
@Suite(.serialized, .processGlobals)
struct LaneUnderToastTests {
	enum Moment: CaseIterable { case beforeThePress, duringThePress, afterTheRelease }
	enum Place: CaseIterable { case end, aboveTheEnd }

	@Test(arguments: Place.allCases, Moment.allCases)
	func aPaidLaneOpensAsTheToastLeaves(place: Place, moment: Moment) async throws {
		try await AppClock.$override.withValue(AppClock(day: "2026-11-15")) {
			let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
			await workspace.reopen(document: StubLaunch.budgetDocument)
			workspace.go(to: .screen(.bills))
			let suite = TestDefaults.suite("veritas-lane-toast")
			defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
			let defaults = try #require(UserDefaults(suiteName: suite))
			let toasts = ToastCenter.held()
			let window = TakeoverWindow(size: CGSize(width: 1200, height: 800)) {
				CoveredWorkspace(model: workspace, tour: GuidedTour(defaults: defaults)).environment(toasts)
			}
			defer { window.close() }
			_ = try await window.middle(of: "bills.paidLane")
			toasts.show("Marked Electric paid", icon: .done) {}
			await window.settle(1)

			let scroll = try #require(window.scrollViews().filter { $0.convert($0.bounds, to: nil).midX > 400 }.max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) })
			let clip = scroll.contentView
			let end = (scroll.documentView?.frame.height ?? 0) + scroll.contentInsets.bottom - clip.bounds.height
			clip.scroll(to: CGPoint(x: 0, y: place == .end ? end : max(0, end - 40)))
			scroll.reflectScrolledClipView(clip)
			await window.settle(0.5)

			let point = try await window.middle(of: "bills.paidLane")
			try #require(CGRect(x: 0, y: 60, width: 1200, height: 740).contains(point), "the lane is on screen at \(point)")
			if moment == .beforeThePress { toasts.clear() }
			window.mouse([.leftMouseDown], at: point)
			if moment == .duringThePress {
				toasts.clear()
				await window.settle(0.1)
			}
			window.mouse([.leftMouseUp], at: point)
			if moment == .afterTheRelease { toasts.clear() }

			#expect(await window.until(5) { ConfirmButtonPressTests.element("paid.rent", in: window.host) != nil }, "\(place), \(moment): the click opens the lane")
		}
	}

	@Test func theLaneStaysPutWhenTheToastLeavesAtTheEndOfThePage() async throws {
		try await AppClock.$override.withValue(AppClock(day: "2026-11-15")) {
			let toasts = ToastCenter.held()
			let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
			await workspace.reopen(document: StubLaunch.budgetDocument)
			workspace.go(to: .screen(.bills))
			let suite = TestDefaults.suite("veritas-lane-toast-still")
			defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
			let defaults = try #require(UserDefaults(suiteName: suite))
			let window = TakeoverWindow(size: CGSize(width: 1200, height: 800)) {
				CoveredWorkspace(model: workspace, tour: GuidedTour(defaults: defaults)).environment(toasts)
			}
			defer { window.close() }
			_ = try await window.middle(of: "bills.paidLane")
			toasts.show("Marked Electric paid", icon: .done) {}
			await window.settle(1)
			for scroll in window.scrollViews() {
				let clip = scroll.contentView
				let end = (scroll.documentView?.frame.height ?? 0) + scroll.contentInsets.bottom - clip.bounds.height
				if end > 0 { clip.scroll(to: CGPoint(x: 0, y: end)) }
				scroll.reflectScrolledClipView(clip)
			}
			await window.settle(0.5)
			let before = try await window.middle(of: "bills.paidLane")
			toasts.clear()
			await window.settle(1)
			let after = try await window.middle(of: "bills.paidLane")
			#expect(abs(after.y - before.y) < 1, "the lane moved from \(before.y) to \(after.y)")
		}
	}
}
