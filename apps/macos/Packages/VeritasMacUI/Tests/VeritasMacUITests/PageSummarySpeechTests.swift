import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// VoiceOver reads a summary's figures with their amounts.
@MainActor
@Suite(.serialized, .processGlobals)
struct PageSummarySpeechTests {
	@Test func everyFigureIsReadWithItsAmount() async throws {
		let window = TakeoverWindow {
			PageSummary("Balance", .lead(
				SummaryFigure(id: "lead", label: "Balance", value: .figure("$8,420.00")),
				supporting: [
					SummaryFigure(id: "plain", label: "Cleared", value: .figure("8,300.00")),
					SummaryFigure(id: "pressed", label: "Rate", value: .figure("4.4%"), action: {}),
					SummaryFigure(id: "said", label: "Including interest", value: .figure("8,451.00", qualifier: "about"), spoken: "about 8,451.00, estimate"),
					SummaryFigure(id: "none", label: "Uncleared", value: .none("Nothing yet"))
				]
			))
		}
		defer { window.close() }
		let read = ["lead": ("Balance", "$8,420.00"), "plain": ("Cleared", "8,300.00"), "pressed": ("Rate", "4.4%"), "said": ("Including interest", "about 8,451.00, estimate"), "none": ("Uncleared", "Nothing yet")]
		for (id, (label, value)) in read {
			let said = ConfirmButtonPressTests.spoken(in: try await ConfirmButtonPressTests.find(id, in: window))
			#expect(said == [value, label], "\(id) reads \(said)")
		}
	}

	/// ST-10.12: opened, Monthly spending draws its difference once and VoiceOver still hears the sentence.
	@Test func anOpenedSpendingCardDrawsItsDifferenceOnce() async throws {
		let december = Month(year: 2026, month: 12)
		let november = Month(year: 2026, month: 11)
		let card = DashboardCard(
			id: "s", kind: .spending, rawKind: "spending-card", x: 0, y: 0, width: 4, height: 2, config: .empty,
			content: .spending(mode: .singleMonth, compare: december, compareTo: november, averageFirst: nil, averageLast: nil, days: [], headlineDay: 26, difference: 3_475)
		)
		let lead = try #require(WidgetLead(card, format: MoneyFormat(currencySymbol: "")))
		let summary = PageSummary("Monthly spending", .lead(CardDetail.leadFigure(lead, kind: card.kind)))
		let drawn = try DrawnText.texts(in: summary, size: CGSize(width: 600, height: 200)).joined(separator: "|")
		#expect(drawn.contains("+34.75"), "\(drawn)")
		#expect(!drawn.contains("more than"), "the sentence would say the difference a second time: \(drawn)")

		let window = TakeoverWindow { summary }
		defer { window.close() }
		let said = ConfirmButtonPressTests.spoken(in: try await ConfirmButtonPressTests.find("cardDetail.lead", in: window))
		#expect(said == ["+34.75", lead.label], "VoiceOver reads \(said)")
		#expect(lead.label.contains("34.75 more than"))
	}
}
