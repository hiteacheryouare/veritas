import SwiftUI
import VeritasDesign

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
