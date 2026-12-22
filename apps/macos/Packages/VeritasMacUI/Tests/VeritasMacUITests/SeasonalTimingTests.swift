import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

@MainActor
@Observable
private final class HeaderSeason {
	var state = SeasonalState.none
	var isWindowActive = true
}

/// A one-time seasonal effect plays from the moment its layer turns on, not
/// from when the sidebar header first appeared: a window open since the
/// afternoon still sees the New Year's fireworks at six, and Thanksgiving
/// week's leaves still fall when the week starts with the window open.
@MainActor
@Suite(.serialized)
struct SeasonalTimingTests {
	private static let size = CGSize(width: 252, height: 80)
	private static let lockup = CGPoint(x: 60, y: 30)
	private static let markers = ["seasonal.fireworksShown", "seasonal.leavesFell"]
	/// Longer than the fireworks' whole burst.
	private static let headerUpFor: Duration = .seconds(Motion.Duration.fireworks + 0.6)

	private struct Header: View {
		let season: HeaderSeason

		var body: some View {
			SeasonalHeaderLayer(state: season.state, lockupCenter: SeasonalTimingTests.lockup, isStill: false)
				.environment(\.controlActiveState, season.isWindowActive ? .key : .inactive)
				.frame(width: SeasonalTimingTests.size.width, height: SeasonalTimingTests.size.height)
		}
	}

	@Test func fireworksDrawWhenTheNewYearStartsInAHeaderThatOpenedEarlier() async throws {
		try await withHeader(.none) { season, host in
			try await Task.sleep(for: Self.headerUpFor)
			season.state = SeasonalState(layers: [.newYear], budgetAge: nil, newYear: 2027)
			#expect(await Self.inksWithin(.seconds(1.2), host), "the burst never draws")
		}
	}

	@Test func fireworksDrawInAHeaderThatOpensOnTheNewYear() async throws {
		try await withHeader(SeasonalState(layers: [.newYear], budgetAge: nil, newYear: 2027)) { _, host in
			#expect(await Self.inksWithin(.seconds(1.2), host), "the probe can see a burst")
		}
	}

	@Test func leavesStartAboveTheHeaderWhenThanksgivingWeekStartsInAHeaderThatOpenedEarlier() async throws {
		try await withHeader(.none) { season, host in
			try await Task.sleep(for: Self.headerUpFor)
			season.state = SeasonalState(layers: [.autumnLeaves], budgetAge: nil)
			Self.settle(host)
			#expect(Self.inked(host) == 0, "the leaves are already partway down the header the moment the week starts")
		}
	}

	@Test func leavesStartAboveAHeaderThatOpensInThanksgivingWeek() async throws {
		try await withHeader(SeasonalState(layers: [.autumnLeaves], budgetAge: nil)) { _, host in
			#expect(Self.inked(host) == 0)
		}
	}

	@Test func aBurstWaitingInAnInactiveWindowIsNotMarkedShownUntilItPlays() async throws {
		let newYear = SeasonalState(layers: [.newYear], budgetAge: nil, newYear: 2027, day: "2027-01-01")
		try await withHeader(newYear, isWindowActive: false) { season, host in
			try await Task.sleep(for: Self.headerUpFor)
			#expect(Self.inked(host) == 0)
			#expect(AppPreferences.store.string(forKey: "seasonal.fireworksShown") == nil, "a launch in the background never uses up the burst")
			InputIdle.shared.touch()
			season.isWindowActive = true
			#expect(await Self.inksWithin(.seconds(1.2), host), "the burst plays once the window is active")
			try await Task.sleep(for: Self.headerUpFor)
			#expect(AppPreferences.store.string(forKey: "seasonal.fireworksShown") == "2027")
			Self.settle(host)
			#expect(Self.inked(host) == 0, "nothing keeps drawing once the burst is done")
		}
	}

	@Test func aNewYearShownOnTheEveningOfDecember31IsNotShownAgainOnJanuary1() async throws {
		let januaryFirst = SeasonalState(layers: [.newYear], budgetAge: nil, newYear: 2027, day: "2027-01-01")
		try await withHeader(januaryFirst, planted: ["seasonal.fireworksShown": "2027"]) { _, host in
			#expect(await Self.inksWithin(.seconds(1.2), host) == false)
		}
	}

	private func withHeader(
		_ state: SeasonalState,
		isWindowActive: Bool = true,
		planted: [String: String] = [:],
		_ body: (HeaderSeason, NSHostingView<Header>) async throws -> Void
	) async throws {
		for key in Self.markers { AppPreferences.store.removeObject(forKey: key) }
		defer { for key in Self.markers { AppPreferences.store.removeObject(forKey: key) } }
		for (key, value) in planted { AppPreferences.store.set(value, forKey: key) }
		InputIdle.shared.touch()
		let season = HeaderSeason()
		season.state = state
		season.isWindowActive = isWindowActive
		let host = NSHostingView(rootView: Header(season: season))
		host.frame = CGRect(origin: .zero, size: Self.size)
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		window.contentView = host
		window.orderFrontRegardless()
		window.makeKey()
		defer { window.orderOut(nil); window.close() }
		Self.settle(host)
		try await body(season, host)
	}

	private static func settle(_ host: NSView) {
		host.layoutSubtreeIfNeeded()
		host.display()
	}

	/// Whether anything draws in the header before `limit` runs out.
	private static func inksWithin(_ limit: Duration, _ host: NSView) async -> Bool {
		let clock = ContinuousClock()
		let end = clock.now + limit
		while clock.now < end {
			settle(host)
			if inked(host) > 0 { return true }
			try? await Task.sleep(for: .milliseconds(40))
		}
		return false
	}

	/// How many of the header's pixels hold paint.
	private static func inked(_ host: NSView) -> Int {
		guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return 0 }
		host.cacheDisplay(in: host.bounds, to: rep)
		var count = 0
		for y in 0..<rep.pixelsHigh {
			for x in 0..<rep.pixelsWide where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.3 {
				count += 1
			}
		}
		return count
	}
}
