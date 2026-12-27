import SwiftUI
import VeritasDesign

/// Something to know before saving, which doesn't stop it.
struct WarningNote: View {
	let text: String

	var body: some View {
		Label {
			Text(text)
		} icon: {
			Image(systemName: "exclamationmark.triangle")
				.imageScale(.small)
		}
		.font(.text(.body))
		.foregroundStyle(Color.tone(.warning, .ink))
		.fixedSize(horizontal: false, vertical: true)
	}
}

/// What to fix in a form, under the field it belongs to, in the danger ink.
struct ProblemNote: View {
	let text: String

	var body: some View {
		Label {
			Text(text)
		} icon: {
			Image(systemName: "exclamationmark.circle.fill")
				.imageScale(.small)
		}
		.font(.text(.caption))
		.foregroundStyle(.danger)
		.fixedSize(horizontal: false, vertical: true)
	}
}
