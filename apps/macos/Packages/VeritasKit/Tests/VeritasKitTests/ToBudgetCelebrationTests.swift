import Foundation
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

	@Test func theRingWeavesOncePerMonthAndBudget() {
		let defaults = InMemoryDefaults()
		#expect(ToBudgetCelebration.isFirst(november, budget: "/home", in: defaults))
		#expect(!ToBudgetCelebration.isFirst(november, budget: "/home", in: defaults), "the second time in a month is quiet")
		#expect(ToBudgetCelebration.isFirst(december, budget: "/home", in: defaults))
		#expect(ToBudgetCelebration.isFirst(november, budget: "/cabin", in: defaults), "another budget keeps its own months")
		#expect(!ToBudgetCelebration.isFirst(november, budget: "/home", in: defaults))
	}

	@Test func onlyTheLatestMonthsAreKept() {
		let defaults = InMemoryDefaults()
		for index in 0..<(ToBudgetCelebration.keptMonths + 5) {
			#expect(ToBudgetCelebration.isFirst(Month(year: Int32(2020 + index / 12), month: UInt32(index % 12 + 1)), budget: "/home", in: defaults))
		}
		let kept = defaults.dictionary(forKey: ToBudgetCelebration.playedKey) as? [String: [String]]
		#expect(kept?["/home"]?.count == ToBudgetCelebration.keptMonths)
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
