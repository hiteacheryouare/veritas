import AppKit
import SwiftUI
import Testing
import VeritasDesign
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
}
