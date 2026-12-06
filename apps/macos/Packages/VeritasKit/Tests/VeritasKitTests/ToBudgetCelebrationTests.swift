import Testing
import VeritasCore
@testable import VeritasKit

struct ToBudgetCelebrationTests {
	private let november = Month(year: 2026, month: 11)
	private let december = Month(year: 2026, month: 12)

	private func reading(_ month: Month, _ state: ToBudgetState) -> ToBudgetCelebration.Reading {
		ToBudgetCelebration.Reading(month: month, state: state)
	}

	@Test func reachingZeroFromMoneyLeftPlays() {
		#expect(ToBudgetCelebration.plays(from: reading(november, .positive), to: reading(november, .zero)))
	}

	@Test func reachingZeroFromOverbudgetedPlays() {
		#expect(ToBudgetCelebration.plays(from: reading(november, .overbudgeted), to: reading(november, .zero)))
	}

	@Test func itPlaysEveryTimeZeroIsReached() {
		let positive = reading(november, .positive)
		let zero = reading(november, .zero)
		#expect(ToBudgetCelebration.plays(from: positive, to: zero))
		#expect(!ToBudgetCelebration.plays(from: zero, to: positive))
		#expect(ToBudgetCelebration.plays(from: positive, to: zero), "the second time too")
	}

	@Test func stayingAtZeroDoesNotPlay() {
		#expect(!ToBudgetCelebration.plays(from: reading(november, .zero), to: reading(november, .zero)))
	}

	@Test func movingToAMonthThatIsAlreadyAtZeroDoesNotPlay() {
		#expect(!ToBudgetCelebration.plays(from: reading(november, .positive), to: reading(december, .zero)))
	}

	@Test func leavingZeroDoesNotPlay() {
		#expect(!ToBudgetCelebration.plays(from: reading(november, .zero), to: reading(november, .overbudgeted)))
	}
}
