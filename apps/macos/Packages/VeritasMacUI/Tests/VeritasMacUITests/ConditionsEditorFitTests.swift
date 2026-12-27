import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// A filter's menus stack in the editor's controls, beside the Remove button. Measured in
/// hosting views with no window.
@MainActor
struct ConditionsEditorFitTests {
	static let row = EditorShell<EmptyView, EmptyView>.controlsWidth - 2 * Spacing.s5 - Spacing.s2 - 28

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
}
