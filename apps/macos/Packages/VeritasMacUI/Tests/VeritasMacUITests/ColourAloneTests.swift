import SwiftUI
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// Where colour was the only way to tell two things apart, something else now says it too.
@MainActor
struct ColourAloneTests {
	@Test func everyForecastLineHasItsOwnDash() {
		let dashes = (0...3).map(ForecastColors.dash)
		#expect(Set(dashes).count == 4, "the baseline and three what-ifs: \(dashes)")
		#expect(ForecastColors.dash(4) == ForecastColors.dash(1), "a fourth what-if repeats the first, as its colour does")
	}

	@Test func crossoversReturnAndProjectedExpensesDrawDifferentLines() {
		let lines: Set<[CGFloat]> = [[], ChartDash.crossoverReturn, ChartDash.crossoverProjected]
		#expect(lines.count == 3, "expenses solid, the return and projected expenses each dashed their own way")
	}

	@Test func theCalendarCardSaysWhichHalfIsMoneyIn() throws {
		let drawn = try DrawnText.texts(in: CalendarCardLegend.row, size: CGSize(width: 320, height: 40)).joined(separator: " ")
		let moneyIn = try #require(drawn.range(of: CardWords.moneyIn), "\(drawn)")
		let moneyOut = try #require(drawn.range(of: CardWords.moneyOut), "\(drawn)")
		#expect(moneyIn.lowerBound < moneyOut.lowerBound, "in first, as the left half")
	}

	@Test func aStackedNetWorthLegendNamesEachAccountInItsColour() {
		let accounts = [
			NetWorthCardSeries(accountId: "checking", name: "Checking", points: [100_000], color: 0),
			NetWorthCardSeries(accountId: "savings", name: "Savings", points: [250_000], color: 1)
		]
		let legend = ReportLegend(accounts: accounts)
		#expect(legend.series.map(\.name) == ["Checking", "Savings"])
		#expect(legend.series.map(\.color) == [0, 1], "the legend's colours are the stacked areas' colours")
	}

	@Test func aGoalBehindSaysSoOnTheGoalsCard() {
		let goal = GoalSummary(
			id: "trip", categoryId: "trip", name: "Trip", target: 120_000, targetDate: "2027-06-01", icon: nil, color: nil,
			state: .active, available: 30_000, spent: 0, tone: .low,
			progressPercent: 25, progressAmount: 30_000, suggestedMonthly: 15_000, monthsLeft: 6,
			pace: nil, reachedMonth: nil, closedMonth: nil, laterBudget: [], newActivity: false
		)
		let format = MoneyFormat(currencySymbol: "")
		let note = GoalWords(goal, format: format).note
		#expect(GoalMark.spoken(goal, format: format).hasSuffix(note), "VoiceOver hears where the goal stands")
	}
}
