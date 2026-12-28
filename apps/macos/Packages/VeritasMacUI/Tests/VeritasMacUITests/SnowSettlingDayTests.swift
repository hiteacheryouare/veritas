import Foundation
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
import VeritasTestSupport
@testable import VeritasMacUI

/// The settling snow keeps one clock per day of the person's own calendar,
/// read from what `SeasonalState.resolve` makes of the real clock and the
/// stored settings, so the cap built up in the evening survives a reopened
/// window and a fresh one starts the next morning.
struct SnowSettlingDayTests {
	private static let newYork: Calendar = {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = TimeZone(identifier: "America/New_York")!
		return calendar
	}()

	private static func snowMarker(at iso: String, settings: [String: Any] = [:]) throws -> String? {
		let defaults = try #require(UserDefaults(suiteName: TestDefaults.suite("snow-settling")))
		defaults.set(true, forKey: SeasonalLayer.snow.storageKey)
		for (key, value) in settings { defaults.set(value, forKey: key) }
		let now = try #require(ISO8601DateFormatter().date(from: iso))
		return SeasonalState.resolve(now: now, calendar: newYork, budgetAge: nil, defaults: defaults, argument: nil, region: "US").marker(for: .snow)
	}

	@Test func theClockStartedOnChristmasEveHoldsUntilLocalMidnightNotUTCMidnight() throws {
		let evening = try #require(try Self.snowMarker(at: "2026-12-24T23:00:00Z"))
		#expect(evening == "2026-12-24")
		let start = Date(timeIntervalSinceReferenceDate: 788_000_000)
		let saved = SnowSettling.saved(marker: evening, start: start)

		let pastUTCMidnight = try #require(try Self.snowMarker(at: "2026-12-25T04:59:00Z"))
		#expect(SnowSettling.start(in: saved, marker: pastUTCMidnight) == start, "11:59 pm in New York is still Christmas Eve, so the cap stays settled")

		let pastLocalMidnight = try #require(try Self.snowMarker(at: "2026-12-25T05:01:00Z"))
		#expect(pastLocalMidnight == "2026-12-25")
		#expect(SnowSettling.start(in: saved, marker: pastLocalMidnight) == nil, "Christmas morning settles afresh")
	}

	@Test func snowAndItsSettlingEndWithDecember() throws {
		#expect(try Self.snowMarker(at: "2027-01-01T17:00:00Z") == nil)
		#expect(try Self.snowMarker(at: "2026-11-30T17:00:00Z") == nil)
		#expect(try Self.snowMarker(at: "2026-12-01T05:30:00Z") == "2026-12-01")
	}

	@Test func previewingDecemberNeverUsesUpTheRealDaysSettling() throws {
		let real = try #require(try Self.snowMarker(at: "2026-12-15T17:00:00Z"))
		let preview = try #require(try Self.snowMarker(at: "2026-12-15T17:00:00Z", settings: [PretendDay.storageKey: PretendDay.december.rawValue]))
		#expect(real != preview)
		let start = Date(timeIntervalSinceReferenceDate: 787_000_000)
		#expect(SnowSettling.start(in: SnowSettling.saved(marker: preview, start: start), marker: real) == nil)
		#expect(SnowSettling.start(in: SnowSettling.saved(marker: real, start: start), marker: preview) == nil)
	}

	@Test(arguments: ["", "2026-12-24", "2026-12-24 ", "2026-12-24 soon", "2026-12-240 788000000", "2026-12-2 788000000"])
	func aDamagedSavedClockStartsFresh(saved: String) {
		#expect(SnowSettling.start(in: saved, marker: "2026-12-24") == nil)
	}

	@Test func aClockSavedAheadOfNowStartsFromTheThinnestCapNeverANegativeOne() {
		#expect(SnowSettling.depth(after: -90, reduceMotion: false) == 0)
		let coin = CGRect(x: 20, y: 10, width: 14, height: 14)
		let thinnest = SnowSettling.cap(on: coin, depth: SnowSettling.depth(after: -90, reduceMotion: false)).boundingRect
		#expect(thinnest.minY < coin.minY && thinnest.minY >= coin.minY - SnowSettling.capThickness.lowerBound - 0.01, "a thin line of snow sits on top of the coin, not inside it")
		#expect(SnowSettling.drift(width: 252, bottom: 80, depth: 0).boundingRect.minY >= 80 - 1e-9, "no drift yet")
	}
}
