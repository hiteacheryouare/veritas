import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

@MainActor
struct WidgetLeadTests {
	private func lead(_ averageFirst: Month?) throws -> WidgetLead {
		let december = Month(year: 2026, month: 12)
		let card = DashboardCard(
			id: "s", kind: .spending, rawKind: "spending-card", x: 0, y: 0, width: 4, height: 2, config: .empty,
			content: .spending(mode: .average, compare: december, compareTo: december, averageFirst: averageFirst, averageLast: averageFirst, days: [], headlineDay: 26, difference: 4_200)
		)
		return try #require(WidgetLead(card, format: MoneyFormat(currencySymbol: "")))
	}

	@Test func anAverageWithNoMonthsBehindItShowsNoDifference() throws {
		let empty = try lead(nil)
		#expect(empty.text == CardWords.noFigure && empty.note == CardWords.nothingToAverage)
		let november = try lead(Month(year: 2026, month: 11))
		#expect(november.text == "+42.00")
	}
}
