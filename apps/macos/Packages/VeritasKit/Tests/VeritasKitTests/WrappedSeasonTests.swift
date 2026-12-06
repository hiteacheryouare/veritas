import Testing
@testable import VeritasKit

/// Wrapped is on offer only in December (a pinned `AppClock` stands in for
/// the date); every other time the archive lists finished years.
struct WrappedSeasonTests {
	static let years: [Int32] = [2026, 2025, 2024]

	@Test(arguments: ["2026-12-01", "2026-12-05", "2026-12-31"])
	func decemberOffersTheCurrentYear(today: String) {
		let season = WrappedSeason(today: today)
		#expect(season.isDecember)
		#expect(season.offered(Self.years) == [2026, 2025, 2024])
		#expect(season.openYear(in: season.offered(Self.years)) == 2026)
	}

	@Test(arguments: ["2026-01-01", "2026-06-15", "2026-11-30"])
	func everyOtherMonthOffersOnlyFinishedYears(today: String) {
		let season = WrappedSeason(today: today)
		#expect(!season.isDecember)
		#expect(season.offered(Self.years) == [2025, 2024])
		#expect(season.openYear(in: season.offered(Self.years)) == nil)
	}

	@Test func theNewYearArchivesTheYearJustEnded() {
		let season = WrappedSeason(today: "2027-01-01")
		#expect(season.offered(Self.years) == [2026, 2025, 2024])
		#expect(season.openYear(in: season.offered(Self.years)) == nil)
		#expect(season.isArchived(2026))
	}

	@Test func theCurrentYearIsOpenOnlyWhenTheCoreHasDataForIt() {
		let season = WrappedSeason(today: "2026-12-05")
		#expect(season.openYear(in: season.offered([2025])) == nil)
	}

	@Test func theListComesBackNewestFirst() {
		#expect(WrappedSeason(today: "2026-12-05").offered([2024, 2026, 2025]) == [2026, 2025, 2024])
	}

	@Test func aDayThatIsNotADateOffersNothingCurrent() {
		let season = WrappedSeason(today: "soon")
		#expect(!season.isDecember)
		#expect(season.offered([2026, 2025]).isEmpty || season.offered([2026, 2025]) == [])
	}

	@Test func theClockDecidesTheSeason() {
		let december = AppClock.$override.withValue(AppClock(day: "2026-12-14")) { WrappedSeason.current }
		let june = AppClock.$override.withValue(AppClock(day: "2026-06-14")) { WrappedSeason.current }
		#expect(december.isDecember && december.thisYear == 2026)
		#expect(!june.isDecember)
	}
}
