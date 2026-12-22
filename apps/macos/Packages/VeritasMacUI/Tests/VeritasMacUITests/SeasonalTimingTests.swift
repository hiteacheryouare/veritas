import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

@MainActor
@Observable
private final class SparkleTitle {
	var marker: String?
	var isStill = false
}

private struct SparkleHost: View {
	let title: SparkleTitle

	var body: some View {
		NewYearSparkle(marker: title.marker, isStill: title.isStill)
			.frame(width: 160, height: 40)
	}
}

@MainActor
@Observable
private final class HeaderSeason {
	var state = SeasonalState.none
	var isWindowActive = true
	var isStill = false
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
	private static let markers = ["seasonal.fireworksShown", "seasonal.leavesFell", "seasonal.birthdayShown", "seasonal.januarySparkled"]
	/// Longer than the fireworks' whole burst.
	private static let headerUpFor: Duration = .seconds(Motion.Duration.fireworks + 0.6)

	private struct Header: View {
		let season: HeaderSeason

		var body: some View {
			SeasonalHeaderLayer(state: season.state, lockupCenter: SeasonalTimingTests.lockup, isStill: season.isStill)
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

	private static let newYearsEve = SeasonalState(layers: [.newYear], budgetAge: nil, newYear: 2027, day: "2026-12-31")
	private static let newYearsDay = SeasonalState(layers: [.newYear], budgetAge: nil, newYear: 2027, day: "2027-01-01")
	private static let birthday = SeasonalState(layers: [.budgetBirthday], budgetAge: 1, day: "2027-03-10")
	/// Long enough for any effect to play out on a runner busy with other suites.
	private static let plays: Duration = .seconds(2.5)
	private static let patience: Duration = .seconds(15)

	@Test func leavesFallLandAndHoldStillWhenThanksgivingWeekStartsMidSession() async throws {
		try await withHeader(.none) { season, host in
			try await Task.sleep(for: .seconds(0.5))
			season.state = SeasonalState(layers: [.autumnLeaves], budgetAge: nil, day: "2026-11-23")
			#expect(await Self.inksWithin(Self.patience, host), "a leaf comes into the header")
			#expect(Self.string("seasonal.leavesFell") == nil, "the fall isn't recorded before the leaves land")
			#expect(await Self.recorded("seasonal.leavesFell", "2026-11-23", within: .seconds(Leaves.landing) + Self.patience))
			Self.settle(host)
			let rows = Self.inkedRows(host)
			#expect(!rows.isEmpty, "the leaves stay on the header once they land")
			#expect(rows.allSatisfy { $0 >= 0.5 }, "they rest along the bottom edge, rows \(rows)")
			let landed = Self.picture(host)
			try await Task.sleep(for: .milliseconds(400))
			Self.settle(host)
			#expect(Self.picture(host) == landed, "nothing moves once the leaves have landed")
		}
	}

	@Test func leavesThatFellTodayAreAlreadyRestingInAHeaderOpenedLater() async throws {
		let thanksgiving = SeasonalState(layers: [.autumnLeaves], budgetAge: nil, day: "2026-11-26")
		try await withHeader(.none, planted: ["seasonal.leavesFell": "2026-11-26"]) { _, _ in
			try await reopenedHeader(thanksgiving) { host in
				let rows = Self.inkedRows(host)
				#expect(!rows.isEmpty && rows.allSatisfy { $0 >= 0.5 }, "rows \(rows)")
			}
		}
	}

	@Test func theBirthdayBurstPlaysWhenTheBirthdayArrivesMidSessionAndOnlyOnce() async throws {
		try await withHeader(.none) { season, host in
			try await Task.sleep(for: .seconds(0.5))
			season.state = Self.birthday
			#expect(await Self.inksWithin(Self.plays, host), "the burst plays")
			#expect(Self.string("seasonal.birthdayShown") == "2027-03-10")
			#expect(await Self.clears(host, within: Self.patience), "the burst ends")
			try await reopenedHeader(Self.birthday) { again in
				#expect(await Self.inksWithin(.seconds(1.2), again) == false, "a second window the same day stays quiet")
			}
		}
	}

	@Test func aBirthdayInABackgroundWindowWaitsUntilTheWindowIsActive() async throws {
		try await withHeader(Self.birthday, isWindowActive: false) { season, host in
			try await Task.sleep(for: .seconds(1))
			#expect(Self.inked(host) == 0)
			#expect(Self.string("seasonal.birthdayShown") == nil, "a launch in the background never uses up the burst")
			InputIdle.shared.touch()
			season.isWindowActive = true
			#expect(await Self.inksWithin(Self.plays, host), "the burst plays once the window is active")
			#expect(Self.string("seasonal.birthdayShown") == "2027-03-10")
		}
	}

	@Test func underReduceMotionNoBurstPlaysAndNoneIsUsedUp() async throws {
		try await withHeader(.none, isStill: true) { season, host in
			season.state = SeasonalState(layers: [.newYear, .budgetBirthday], budgetAge: 1, newYear: 2027, day: "2027-01-01")
			#expect(await Self.inksWithin(.seconds(1.2), host) == false)
			#expect(Self.string("seasonal.fireworksShown") == nil)
			#expect(Self.string("seasonal.birthdayShown") == nil)
		}
	}

	@Test func theNewYearPlayedOnDecember31sEveningStaysQuietWhenMidnightPasses() async throws {
		try await withHeader(Self.newYearsEve) { season, host in
			#expect(await Self.inksWithin(Self.plays, host))
			#expect(await Self.recorded("seasonal.fireworksShown", "2027", within: Self.patience))
			#expect(await Self.clears(host, within: Self.patience), "the burst has finished drawing")
			season.state = Self.newYearsDay
			#expect(await Self.inksWithin(.seconds(1.2), host) == false, "midnight doesn't start a second burst")
			try await reopenedHeader(Self.newYearsDay) { again in
				#expect(await Self.inksWithin(.seconds(1.2), again) == false, "nor does opening the app on January 1")
			}
		}
	}

	@Test func aPretendNewYearDoesNotUseUpTheRealOne() async throws {
		let pretend = SeasonalState(layers: [.newYear], budgetAge: nil, newYear: 2027, day: "2026-12-31", isPretend: true)
		try await withHeader(pretend) { season, host in
			#expect(await Self.inksWithin(Self.plays, host), "the preview plays")
			#expect(await Self.recorded("seasonal.fireworksShown", "pretend 2027", within: Self.patience))
			#expect(await Self.clears(host, within: Self.patience), "the burst has finished drawing")
			season.state = Self.newYearsEve
			#expect(await Self.inksWithin(Self.plays, host), "the real New Year still plays")
		}
	}

	@Test func aNewYearThatBecomesDueDuringAPreviewPlaysOnceThePreviewEnds() async throws {
		let pretend = SeasonalState(layers: [.newYear], budgetAge: nil, newYear: 2027, day: "2026-12-31", isPretend: true)
		try await withHeader(pretend) { season, host in
			#expect(await Self.inksWithin(Self.plays, host), "the preview plays")
			season.state = Self.newYearsEve
			#expect(await Self.recorded("seasonal.fireworksShown", "pretend 2027", within: Self.patience))
			#expect(await Self.clears(host, within: Self.patience))
			await withKnownIssue("the real New Year turned due while the preview ran, so its start edge was never seen; it waits for the next launch") {
				#expect(await Self.inksWithin(Self.plays, host))
			}
		}
	}

	@Test func aPreviewBetweenTheEveAndTheDayDoesNotReplayTheRealNewYear() async throws {
		let pretend = SeasonalState(layers: [.newYear], budgetAge: nil, newYear: 2027, day: "2026-12-31", isPretend: true)
		try await withHeader(Self.newYearsEve) { season, host in
			#expect(await Self.inksWithin(Self.plays, host))
			#expect(await Self.recorded("seasonal.fireworksShown", "2027", within: Self.patience))
			#expect(await Self.clears(host, within: Self.patience), "the burst has finished drawing")
			season.state = pretend
			#expect(await Self.inksWithin(Self.plays, host), "the preview plays")
			#expect(await Self.recorded("seasonal.fireworksShown", "pretend 2027", within: Self.patience))
			#expect(await Self.clears(host, within: Self.patience), "the burst has finished drawing")
			season.state = Self.newYearsDay
			await withKnownIssue("a preview overwrites the real New Year's marker, so January 1 plays it again") {
				#expect(await Self.inksWithin(.seconds(1.2), host) == false)
			}
		}
	}

	@Test func januarysSparklePlaysOncePerNewYearWhenItsTitleComesUpMidSession() async throws {
		for key in Self.markers { AppPreferences.store.removeObject(forKey: key) }
		defer { for key in Self.markers { AppPreferences.store.removeObject(forKey: key) } }
		let title = SparkleTitle()
		let (window, host) = Self.show(SparkleHost(title: title), size: CGSize(width: 160, height: 40))
		defer { window.orderOut(nil); window.close() }
		try await Task.sleep(for: .seconds(0.5))
		#expect(Self.inked(host) == 0)

		title.marker = "2027"
		#expect(await Self.inksWithin(Self.plays, host), "January's title sparkles when it comes up")
		#expect(Self.string("seasonal.januarySparkled") == "2027")
		#expect(await Self.clears(host, within: Self.patience), "the sparkle ends")

		title.marker = nil
		try await Task.sleep(for: .milliseconds(200))
		title.marker = "2027"
		#expect(await Self.inksWithin(.seconds(1.2), host) == false, "stepping away and back, or midnight passing, doesn't sparkle again")

		title.marker = "pretend 2027"
		#expect(await Self.inksWithin(Self.plays, host), "a preview plays on its own marker")
	}

	@Test func januarysSparkleUnderReduceMotionIsNotUsedUp() async throws {
		for key in Self.markers { AppPreferences.store.removeObject(forKey: key) }
		defer { for key in Self.markers { AppPreferences.store.removeObject(forKey: key) } }
		let title = SparkleTitle()
		title.isStill = true
		let (window, host) = Self.show(SparkleHost(title: title), size: CGSize(width: 160, height: 40))
		defer { window.orderOut(nil); window.close() }
		title.marker = "2027"
		#expect(await Self.inksWithin(.seconds(1.2), host) == false)
		#expect(Self.string("seasonal.januarySparkled") == nil)
	}

	private func withHeader(
		_ state: SeasonalState,
		isWindowActive: Bool = true,
		isStill: Bool = false,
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
		season.isStill = isStill
		let (window, host) = Self.show(Header(season: season), size: Self.size)
		defer { window.orderOut(nil); window.close() }
		try await body(season, host)
	}

	/// A second header opened later in the same run, with whatever the first recorded.
	private func reopenedHeader(_ state: SeasonalState, _ body: (NSHostingView<Header>) async throws -> Void) async throws {
		let season = HeaderSeason()
		season.state = state
		let (window, host) = Self.show(Header(season: season), size: Self.size)
		defer { window.orderOut(nil); window.close() }
		try await body(host)
	}

	private static func show<V: View>(_ view: V, size: CGSize) -> (NSWindow, NSHostingView<V>) {
		let host = NSHostingView(rootView: view)
		host.frame = CGRect(origin: .zero, size: size)
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		window.contentView = host
		window.orderFrontRegardless()
		window.makeKey()
		settle(host)
		return (window, host)
	}

	/// Whether `key` holds `value` before `limit` runs out.
	private static func recorded(_ key: String, _ value: String, within limit: Duration) async -> Bool {
		let clock = ContinuousClock()
		let end = clock.now + limit
		while clock.now < end {
			if string(key) == value { return true }
			try? await Task.sleep(for: .milliseconds(40))
		}
		return string(key) == value
	}

	/// Whether the header is blank again before `limit` runs out.
	private static func clears(_ host: NSView, within limit: Duration) async -> Bool {
		let clock = ContinuousClock()
		let end = clock.now + limit
		while clock.now < end {
			settle(host)
			if inked(host) == 0 { return true }
			try? await Task.sleep(for: .milliseconds(40))
		}
		return false
	}

	private static func string(_ key: String) -> String? {
		AppPreferences.store.string(forKey: key)
	}

	/// How far down the header each row holding paint sits, from 0 at the top to 1 at the bottom.
	private static func inkedRows(_ host: NSView) -> [Double] {
		guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return [] }
		host.cacheDisplay(in: host.bounds, to: rep)
		return (0..<rep.pixelsHigh).filter { y in
			(0..<rep.pixelsWide).contains { x in (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.3 }
		}.map { Double($0) / Double(rep.pixelsHigh) }
	}

	private static func picture(_ host: NSView) -> Data? {
		guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
		host.cacheDisplay(in: host.bounds, to: rep)
		return rep.tiffRepresentation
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
