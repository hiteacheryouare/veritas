import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// CLS-12.21's JPY examples as the Budget and Goals screens word them.
@MainActor
struct ZeroPlaceScreenTextTests {
	let yen = MoneyFormat(currencySymbol: "¥", decimalPlaces: 0)

	@Test func voiceOverReadsTheStateWordAtTheTrueYenAmount() {
		let food = EnvelopeRow(
			id: "food", name: "Food", hidden: false, budgeted: 3_000_000, spent: -5_000_000, available: -2_000_000,
			carryover: false, tone: .overspent, fill: 0, note: nil
		)
		#expect(EnvelopeRowView.spoken(food, isIncome: false, format: yen) == "Food, budgeted 30,000, spent 50,000, overspent by 20,000")
	}

	@Test func anOverspentYenGoalReadsOverAtItsTrueAmount() {
		let bike = StubBudget.goal("bike", "Bike", target: 15_000_000, available: -2_000_000, date: nil, state: .reachedSpent, spent: 5_000_000)
		let words = GoalWords(bike, format: yen)
		#expect(words.note == "Reached, then overspent")
		#expect(words.tone == .overspent)
		#expect(words.detail == "¥50,000 spent, \u{2212}¥20,000 over")
	}

	@Test func aSpentGoalWithMoneyStillInItReadsLeft() {
		let bike = StubBudget.goal("bike", "Bike", target: 10_000_000, available: 9_950_000, date: nil, state: .reachedSpent, spent: 50_000)
		let words = GoalWords(bike, format: yen)
		#expect(words.detail == "¥500 spent, ¥99,500 left")
	}

	@Test func aSuggestionShowsAtTheYenPlaces() {
		let laptop = StubBudget.goal("laptop", "Laptop", target: 15_000_000, available: 0, date: "2027-03-01", state: .active, monthly: 708_900, pace: .behind(neededMonthly: 708_900))
		#expect(GoalWords(laptop, format: yen).note == "Not on track, needs ¥7,089 a month")
	}
}
