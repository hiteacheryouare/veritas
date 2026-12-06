import SwiftUI
import VeritasDesign

/// The accent choices as a row of swatches. Choosing one recolors everything
/// that draws with the accent, the To Budget card included.
struct AccentPicker: View {
	private var selection: AccentSelection { .shared }

	var body: some View {
		HStack(spacing: Spacing.s3) {
			ForEach(AccentChoice.allCases) { choice in
				swatch(choice, isSelected: selection.choice == choice)
			}
		}
		.accessibilityElement(children: .contain)
		.accessibilityLabel("Accent color")
	}

	private func swatch(_ choice: AccentChoice, isSelected: Bool) -> some View {
		Button {
			selection.choice = choice
		} label: {
			Circle()
				.fill(Color(choice.fill))
				.frame(width: 22, height: 22)
				.overlay { Circle().strokeBorder(Color.edgeControl) }
				.padding(3)
				.overlay {
					Circle()
						.strokeBorder(Color.focusRing, lineWidth: 2)
						.opacity(isSelected ? 1 : 0)
				}
				.motion(.instant, value: isSelected)
		}
		.buttonStyle(.plain)
		.help(choice.title)
		.accessibilityLabel(choice.title)
		.accessibilityAddTraits(isSelected ? .isSelected : [])
		.accessibilityIdentifier("settings.accent.\(choice.rawValue)")
	}
}
