import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// The report editor is 340pt wide with 16pt padding, so a filter row has 308pt. Measured in
/// hosting views with no window.
@MainActor
struct ConditionsEditorFitTests {
	static let row: CGFloat = 308

	private func height(_ field: RuleField, width: CGFloat) throws -> CGFloat {
		let choice = try #require(FilterChoices.choice(for: field)?.ops.first)
		let condition = RuleCondition(field: field, op: choice.op, value: FilterChoices.blank(choice.value, today: "2026-12-23"))
		let editor = VStack(alignment: .leading) {
			ConditionsEditor(conditions: .constant([condition]), matchAny: .constant(false), names: .empty)
		}
		.frame(width: width, alignment: .leading)
		return NSHostingView(rootView: editor).fittingSize.height
	}

	@Test func everyOperatorMenuFitsTheRowWithoutClipping() {
		for choice in FilterChoices.all {
			let menu = Picker("Operator", selection: .constant(choice.ops.first?.op)) {
				ForEach(choice.ops, id: \.op) { Text(FilterWords.op($0.op, on: choice.field)).tag(Optional($0.op)) }
			}
			.labelsHidden()
			.fixedSize()
			let width = NSHostingView(rootView: menu).fittingSize.width
			#expect(width <= Self.row, "\(choice.field): \(width)pt")
		}
	}

	@Test func theOperatorMovesUnderTheFieldOnlyWhenItWontFitBeside() throws {
		let wide: CGFloat = 640
		#expect(try height(.amount, width: Self.row) > height(.amount, width: wide), "\"is greater than or equals\" moves under the field in the report editor")
		#expect(try height(.cleared, width: Self.row) == height(.cleared, width: wide), "Yes and No fit beside the field")
	}
}
