import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// An arrow key that moves a screen's own selection says where it landed, in the words the row already reads.
@MainActor
@Suite(.serialized, .processGlobals)
struct SelectionSpeechTests {
	@Test func aMoveSaysTheRowAndNothingIsSaidForNoRow() {
		var said: [String] = []
		let post = SelectionSpeech.post
		SelectionSpeech.post = { said.append($0) }
		defer { SelectionSpeech.post = post }
		SelectionSpeech.say(nil)
		SelectionSpeech.say("")
		SelectionSpeech.say("Rent, budgeted 1,200.00, spent 0.00, 1,200.00 left")
		#expect(said == ["Rent, budgeted 1,200.00, spent 0.00, 1,200.00 left"])
	}

	@Test func theBudgetSaysTheEnvelopeTheArrowLandedOn() async throws {
		try await withAllFeaturesBudget { workspace in
			let screen = BudgetScreenModel(workspace: workspace, month: BudgetScreenModel.currentMonth())
			await screen.load()
			#expect(BudgetScreen.spokenSelection(screen) == nil, "nothing is selected yet")
			screen.moveSelection(by: 1)
			screen.moveSelection(by: 1)
			let id = try #require(screen.selection)
			let row = try #require(screen.envelope(id))
			let spoken = try #require(BudgetScreen.spokenSelection(screen))
			#expect(spoken == EnvelopeRowView.spoken(row, isIncome: screen.group(of: id)?.isIncome == true, format: screen.format))
			#expect(spoken.hasPrefix(row.name))
		}
	}
}
