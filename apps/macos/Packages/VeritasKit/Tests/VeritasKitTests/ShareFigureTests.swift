import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

struct ShareFigureTests {
	@Test func aShareWithNothingToDivideByIsBlank() {
		// Never "NaN%" or "∞%".
		#expect(SummaryCardFigure(summary: .nan, percentage: true) == .undefined)
		#expect(SummaryCardFigure(summary: .infinity, percentage: true) == .undefined)
		#expect(SummaryCardFigure(summary: 18.4, percentage: true) == .percent(18.4))
		#expect(SummaryCardFigure(summary: -12_345.6, percentage: false) == .money(-12_346))
	}
}
