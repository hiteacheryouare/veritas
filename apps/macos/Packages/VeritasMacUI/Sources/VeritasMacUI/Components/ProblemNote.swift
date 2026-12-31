import SwiftUI
import VeritasDesign

/// What to fix in a form, under the field it belongs to, in the danger ink.
struct ProblemNote: View {
	let text: String?
	/// What went wrong, when `text` says more about it.
	var title: String?

	var body: some View {
		Label {
			VStack(alignment: .leading, spacing: Spacing.s0) {
				if let title {
					Text(title).font(.text(.caption, weight: .semibold))
				}
				if let text { Text(text) }
			}
		} icon: {
			Image(systemName: "exclamationmark.circle.fill")
				.imageScale(.small)
		}
		.font(.text(.caption))
		.foregroundStyle(.danger)
		.fixedSize(horizontal: false, vertical: true)
	}
}
