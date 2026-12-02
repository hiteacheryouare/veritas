import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

@Suite struct AppClockTests {
	private func defaults(today: String?) -> UserDefaults {
		let name = "veritas-clock-test-\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: name)!
		defaults.removePersistentDomain(forName: name)
		if let today { defaults.set(today, forKey: AppClock.launchKey) }
		return defaults
	}

	@Test func theLaunchFlagPinsToday() {
		let clock = AppClock(defaults: defaults(today: "2026-11-15"))
		#expect(WorkspaceModel.today(clock.now) == "2026-11-15")
		#expect(CivilDate.month(clock.now) == Month(year: 2026, month: 11))
	}

	@Test func withoutTheFlagItIsTheRealClock() {
		let before = Date()
		let now = AppClock(defaults: defaults(today: nil)).now
		#expect(now >= before && now <= Date())
		#expect(AppClock(defaults: nil).now >= before)
	}

	@Test func aMalformedDayFallsBackToTheRealClock() {
		let before = Date()
		#expect(AppClock(defaults: defaults(today: "soon")).now >= before)
	}
}
