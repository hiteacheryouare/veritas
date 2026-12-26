import Testing
import VeritasKit

struct DashboardDeleteConfirmTests {
	@Test func anEmptyDashboardSaysNothingAboutCards() {
		#expect(ReportCardWords.deletePageMessage(cards: 0) == nil)
	}

	@Test func oneCardIsSingular() {
		#expect(ReportCardWords.deletePageMessage(cards: 1) == "Its 1 card goes with it.")
	}

	@Test func severalCardsArePlural() {
		#expect(ReportCardWords.deletePageMessage(cards: 2) == "Its 2 cards go with it.")
	}
}
