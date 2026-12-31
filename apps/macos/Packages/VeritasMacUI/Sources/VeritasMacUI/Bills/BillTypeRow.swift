import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// What the editor saves. Three choices don't fit beside their label, so they go under it.
struct BillTypeRow: View {
	let filings: [BillFiling]
	@Binding var selection: BillFiling

	var body: some View {
		if filings.count > 2 {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				Text("Type").reportsFrame("billEditor.filing.label")
				picker.segmentedChoice(fills: true).accessibilityIdentifier("billEditor.filing")
			}
			.font(.text(.body))
			.padding(.horizontal, Spacing.s4)
			.padding(.vertical, Spacing.s3)
		} else {
			LabeledRow("Type") { picker.segmentedChoice().accessibilityIdentifier("billEditor.filing") }
		}
	}

	private var picker: some View {
		Picker("Type", selection: $selection) {
			ForEach(filings, id: \.self) { Text(BillWords.filing($0)).tag($0) }
		}
	}
}
