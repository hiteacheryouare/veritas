import AppKit
import SwiftUI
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

	@Test func voiceOverHearsWhatTheFieldComesToOnceTypingPauses() async throws {
		var heard: [String] = []
		let post = SelectionSpeech.post
		SelectionSpeech.post = { heard.append($0) }
		defer { SelectionSpeech.post = post }
		let field = AmountFieldModel(amount: 14_000, style: .commaDot, reader: CoreAmountReader(isBudgetField: true, currency: "USD"))
		let format = MoneyFormat(currencySymbol: "")
		let host = NSHostingView(rootView: EditPreview(field: field, format: format).frame(width: 240, height: 30))
		host.frame.size = CGSize(width: 240, height: 30)
		let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.contentView = host
		defer { window.close() }
		for typed in ["140.00+", "140.00+4", "140.00+40"] {
			field.type(typed)
			try await Task.sleep(for: .milliseconds(150))
		}
		#expect(heard.isEmpty, "nothing while the keys are still coming")
		try await Task.sleep(for: EditPreview.pause + .milliseconds(800))
		let preview = try #require(field.preview)
		#expect(heard == [EditPreview.spoken(preview, format: format)], "one announcement, of the last value")
	}
}
