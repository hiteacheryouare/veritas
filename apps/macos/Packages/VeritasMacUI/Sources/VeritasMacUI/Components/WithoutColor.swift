import SwiftUI
import VeritasDesign

extension EnvironmentValues {
	/// Stands in for Differentiate Without Color, which a test or a screenshot can't set.
	@Entry var withoutColorOverride: Bool?
}

/// Differentiate Without Color, or the override when one is set.
@propertyWrapper
struct WithoutColor: DynamicProperty {
	@Environment(\.accessibilityDifferentiateWithoutColor) private var system
	@Environment(\.withoutColorOverride) private var override

	var wrappedValue: Bool { override ?? system }
}

/// The goal card's 2 pt ring on a selected or highlighted row, drawn only with Differentiate Without Color on.
private struct SelectionOutline: ViewModifier {
	let isSelected: Bool
	let cornerRadius: CGFloat
	@WithoutColor private var withoutColor

	func body(content: Content) -> some View {
		content.overlay {
			if withoutColor {
				RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(Color.focusRing, lineWidth: 2).opacity(isSelected ? 1 : 0)
			}
		}
	}
}

extension View {
	func selectionOutline(_ isSelected: Bool, cornerRadius: CGFloat = 0) -> some View {
		modifier(SelectionOutline(isSelected: isSelected, cornerRadius: cornerRadius))
	}
}
