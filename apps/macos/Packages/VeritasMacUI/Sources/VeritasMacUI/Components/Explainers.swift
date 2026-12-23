import SwiftUI
import VeritasDesign
import VeritasKit

extension EnvironmentValues {
	/// How much plain-English help shows (`ExperienceLevel`), read once at the window's root.
	@Entry var experienceLevel = ExperienceLevel.default
}

/// A short plain-English line under a part of a screen. Only people who said
/// they're new to budgeting see it; everyone else has the tooltips.
struct Explainer: View {
	let text: String
	@Environment(\.experienceLevel) private var level

	init(_ text: String) {
		self.text = text
	}

	var body: some View {
		if level.showsExplainers {
			HStack(alignment: .firstTextBaseline, spacing: Spacing.s2) {
				Image(systemName: "lightbulb")
					.font(.text(.caption, weight: .medium))
					.foregroundStyle(.accent)
					.accessibilityHidden(true)
				Text(text)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
			}
			.accessibilityElement(children: .combine)
			.accessibilityIdentifier("explainer")
		}
	}
}

/// A small ⓘ next to a term that opens a sentence or two about it. Hidden for
/// people who said they're experienced.
struct WhatsThis: View {
	let term: String
	let text: String
	@Environment(\.experienceLevel) private var level
	@State private var isShown = false

	init(_ term: String, _ text: String) {
		self.term = term
		self.text = text
	}

	var body: some View {
		if level.showsWhatsThis {
			Button {
				isShown.toggle()
			} label: {
				Image(systemName: "info.circle")
					.font(.text(.caption, weight: .medium))
			}
			.buttonStyle(.icon)
			.controlSize(.small)
			.help("What's \(term)?")
			.accessibilityLabel("What's \(term)?")
			.accessibilityIdentifier("whatsThis.\(term)")
			.veritasPopover(isPresented: $isShown, arrowEdge: .bottom) {
				VStack(alignment: .leading, spacing: Spacing.s2) {
					Text(term).font(.text(.body, weight: .semibold))
					Text(text)
						.font(.text(.body))
						.foregroundStyle(.textSecondary)
						.fixedSize(horizontal: false, vertical: true)
				}
				.padding(Spacing.s4)
				.frame(width: 280, alignment: .leading)
			}
		}
	}
}
