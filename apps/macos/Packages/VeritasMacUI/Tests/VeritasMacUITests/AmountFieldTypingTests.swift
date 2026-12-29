import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// Keystrokes into the real AmountTextField in an offscreen window, with the
/// core's amount reader (R-BUD-3, design/interaction.md "Arithmetic fields").
/// Needs no UI automation permission.
@MainActor
struct AmountFieldTypingTests {
	@Test func clickingTheCellThenTypingPlusFortyAppendsToTheValue() async throws {
		let field = AmountFieldModel(amount: 14_000, style: .commaDot, reader: CoreAmountReader(isBudgetField: true, currency: "USD"))
		let typing = try Typing(into: field)
		#expect(typing.view.stringValue == "140.00")
		try await typing.type("+40")
		#expect(field.text == "140.00+40")
		#expect(await field.commit() == 18_000)
	}

	@Test func clickingTheCellThenTypingANumberReplacesTheValue() async throws {
		let field = AmountFieldModel(amount: 14_000, style: .commaDot, reader: CoreAmountReader(isBudgetField: true, currency: "USD"))
		let typing = try Typing(into: field)
		try await typing.type("75")
		#expect(await field.commit() == 7_500)
	}

	/// BudgetScreen's key handler opens the field with the first key already
	/// typed (`beginEditing`, then `editing?.type(press.characters)`), so the
	/// field must open with the caret after it for the next key to append.
	@Test func typingPlusFortyOnASelectedEnvelopeAppendsToItsValue() async throws {
		let field = AmountFieldModel(amount: 14_000, style: .commaDot, reader: CoreAmountReader(isBudgetField: true, currency: "USD"))
		field.type("+")
		let typing = try Typing(into: field)
		try await typing.type("40")
		#expect(field.text == "140.00+40")
		#expect(await field.commit() == 18_000)
	}

	@Test func typingSeventyFiveOnASelectedEnvelopeSetsSeventyFive() async throws {
		let field = AmountFieldModel(amount: 14_000, style: .commaDot, reader: CoreAmountReader(isBudgetField: true, currency: "USD"))
		field.type("7")
		let typing = try Typing(into: field)
		try await typing.type("5")
		#expect(field.text == "75")
		#expect(await field.commit() == 7_500)
	}

	@Test func voiceOverNamesTheFieldAfterItsRowAndSaysWhatItComesTo() throws {
		let reader = CoreAmountReader(isBudgetField: true, currency: "USD")
		func spoken(_ view: some View) throws -> String? {
			let host = NSHostingView(rootView: view.frame(width: 320, height: 40))
			host.frame.size = CGSize(width: 320, height: 40)
			let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
			window.isReleasedWhenClosed = false
			window.animationBehavior = .none
			window.contentView = host
			defer { window.close() }
			host.layoutSubtreeIfNeeded()
			return try #require(Typing.field(in: host)).accessibilityLabel()
		}
		let target = AmountFieldModel(amount: 0, style: .commaDot, reader: reader)
		#expect(try spoken(LabeledRow("Target") { AmountTextField(field: target, takesFocus: false) { _ in } }) == "Target")
		#expect(try spoken(CaptionedRow("Interest the bank paid", caption: "From your statement.") { AmountTextField(field: target, takesFocus: false) { _ in } }) == "Interest the bank paid")
		#expect(try spoken(AmountTextField(field: target, takesFocus: false) { _ in }) == "Amount")
		#expect(try spoken(AmountTextField(field: target, takesFocus: false, label: "Budgeted") { _ in }) == "Budgeted")
		#expect(EditPreview.spoken(45_200, format: MoneyFormat(currencySymbol: "")) == "Comes to 452.00")
	}

	@Test func twoSplitLinesNameTheirAmountsAfterTheirEnvelopes() throws {
		func envelope(_ id: String, _ name: String) -> EnvelopeRow {
			EnvelopeRow(id: id, name: name, hidden: false, budgeted: 0, spent: 0, available: 0, carryover: false, tone: .neutral, fill: 0, note: nil)
		}
		let groups = [EnvelopeGroup(id: "everyday", name: "Everyday", isIncome: false, hidden: false, budgeted: 0, spent: 0, available: 0, envelopes: [envelope("groceries", "Groceries"), envelope("dining", "Dining out")])]
		let reader = CoreAmountReader(isBudgetField: false, currency: "USD")
		let lines = VStack {
			ForEach(["groceries", "dining"], id: \.self) { id in
				SplitLineRow(
					target: .constant(.envelope(id)), envelope: .constant(nil), groups: groups, accounts: [], receives: false, asksEnvelope: false,
					identifier: "line.\(id)", spokenAmount: "", remove: {}
				) {
					AmountTextField(field: AmountFieldModel(amount: 0, style: .commaDot, reader: reader), takesFocus: false) { _ in }
				} notes: {
					EmptyView()
				}
			}
		}
		let host = NSHostingView(rootView: lines.frame(width: 560, height: 120))
		host.frame.size = CGSize(width: 560, height: 120)
		let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.animationBehavior = .none
		window.contentView = host
		defer { window.close() }
		host.layoutSubtreeIfNeeded()
		let spoken = Typing.fields(in: host).compactMap { $0.accessibilityLabel() }
		#expect(spoken.sorted() == ["Dining out", "Groceries"], "each line says its own envelope, not Amount")
	}
}

/// Hosts the field as the Budget screen does and types into its field editor,
/// which is where a key press lands once the field has focus.
@MainActor
private struct Typing {
	let window: NSWindow
	let view: FocusingTextField
	let field: AmountFieldModel

	init(into field: AmountFieldModel) throws {
		self.field = field
		let host = NSHostingView(rootView: AmountTextField(field: field) { _ in }.frame(width: 140, height: 26))
		host.frame.size = CGSize(width: 200, height: 40)
		window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
		window.animationBehavior = .none
		window.contentView = host
		host.layoutSubtreeIfNeeded()
		view = try #require(Self.field(in: host))
		try #require(view.currentEditor() != nil, "the field took focus when it appeared")
	}

	func type(_ keys: String) async throws {
		for key in keys {
			let editor = try #require(view.currentEditor() as? NSTextView)
			editor.insertText(String(key), replacementRange: NSRange(location: NSNotFound, length: 0))
			try await settle()
		}
	}

	/// Waits for SwiftUI to push the model's reshaped text back into the field.
	private func settle() async throws {
		let deadline = ContinuousClock.now + .seconds(120)
		while view.stringValue != field.text, ContinuousClock.now < deadline {
			try await Task.sleep(for: .milliseconds(5))
			window.contentView?.layoutSubtreeIfNeeded()
		}
		try #require(view.stringValue == field.text, "the field shows what the model holds")
	}

	static func fields(in view: NSView) -> [FocusingTextField] {
		(view as? FocusingTextField).map { [$0] } ?? view.subviews.flatMap(fields(in:))
	}

	static func field(in view: NSView) -> FocusingTextField? {
		if let field = view as? FocusingTextField { return field }
		return view.subviews.lazy.compactMap(field(in:)).first
	}
}
