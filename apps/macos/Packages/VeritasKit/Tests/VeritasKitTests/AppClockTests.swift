import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

@Suite(.serialized) struct AppClockTests {
	@Test func aPinnedDayIsNoonOnThatDay() {
		let clock = AppClock(day: "2026-11-15")
		#expect(WorkspaceModel.today(clock.now) == "2026-11-15")
		#expect(CivilDate.month(clock.now) == Month(year: 2026, month: 11))
	}

	@Test func withoutADayItIsTheRealClock() {
		let before = Date()
		let now = AppClock(day: nil).now
		#expect(now >= before && now <= Date())
	}

	@Test func aMalformedDayFallsBackToTheRealClock() {
		let before = Date()
		#expect(AppClock(day: "soon").now >= before)
	}

	@Test func todayWithNoArgumentsFollowsTheClock() {
		AppClock.pin(day: "2026-11-15")
		defer { AppClock.pin(day: nil) }
		#expect(WorkspaceModel.today() == "2026-11-15")
	}
}
