import Testing
import VeritasCore
@testable import VeritasKit

struct ToBudgetCelebrationTests {
	private let november = Month(year: 2026, month: 11)
	private let december = Month(year: 2026, month: 12)

	private func reading(_ month: Month, _ allAssigned: Bool) -> ToBudgetCelebration.Reading {
		ToBudgetCelebration.Reading(month: month, allAssigned: allAssigned)
	}

	@Test func reachingZeroFromMoneyLeftPlays() {
		#expect(ToBudgetCelebration.plays(from: reading(november, false), to: reading(november, true)))
	}

	@Test func reachingZeroFromOverbudgetedPlays() {
		#expect(ToBudgetCelebration.plays(from: reading(november, false), to: reading(november, true)))
	}

	@Test func itPlaysEveryTimeZeroIsReached() {
		let positive = reading(november, false)
		let zero = reading(november, true)
		#expect(ToBudgetCelebration.plays(from: positive, to: zero))
		#expect(!ToBudgetCelebration.plays(from: zero, to: positive))
		#expect(ToBudgetCelebration.plays(from: positive, to: zero), "the second time too")
	}

	@Test func stayingAtZeroDoesNotPlay() {
		#expect(!ToBudgetCelebration.plays(from: reading(november, true), to: reading(november, true)))
	}

	@Test func movingToAMonthThatIsAlreadyAtZeroDoesNotPlay() {
		#expect(!ToBudgetCelebration.plays(from: reading(november, false), to: reading(december, true)))
	}

	@Test func leavingAllAssignedDoesNotPlay() {
		#expect(!ToBudgetCelebration.plays(from: reading(november, true), to: reading(november, false)))
	}
}
