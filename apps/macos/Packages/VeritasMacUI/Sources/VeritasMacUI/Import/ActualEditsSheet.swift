import SwiftUI
import VeritasDesign
import VeritasKit

/// EXP-6: what Actual changed in the file just imported, and what we did about each change.
struct ActualEditsSheet: View {
	let lines: [String]
	@Environment(\.dismissTakeover) private var dismiss

	var body: some View {
		TakeoverDialog(ActualEditWords.title) {
			GroupedRows {
				ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
					if index > 0 {
						Divider()
							.overlay(Color.separator)
							.padding(.leading, Spacing.s4)
					}
					Text(line)
						.font(.text(.body))
						.foregroundStyle(.textPrimary)
						.fixedSize(horizontal: false, vertical: true)
						.padding(.horizontal, Spacing.s4)
						.padding(.vertical, Spacing.s2)
						.frame(maxWidth: .infinity, minHeight: Size.row, alignment: .leading)
				}
			}
		} footer: {
			Button(ActualEditWords.done) { dismiss() }
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
		}
		.containerIdentifier("sheet.actualEdits")
	}
}
