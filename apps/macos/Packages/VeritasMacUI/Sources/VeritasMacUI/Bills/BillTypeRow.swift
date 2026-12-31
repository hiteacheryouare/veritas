import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// What the editor saves. Three choices don't fit beside their label, so they go under it. It is one picker either way,
/// so it keeps the keyboard focus when a choice changes how many there are.
struct BillTypeRow: View {
	let filings: [BillFiling]
	@Binding var selection: BillFiling

	private var stacks: Bool { filings.count > 2 }

	var body: some View {
		let layout = stacks ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.s2)) : AnyLayout(HStackLayout(spacing: Spacing.s4))
		layout {
			Text("Type")
				.fixedSize()
				.reportsFrame("billEditor.filing.label")
				.frame(maxWidth: .infinity, alignment: .leading)
			Picker("Type", selection: $selection) {
				ForEach(filings, id: \.self) { Text(BillWords.filing($0)).tag($0) }
			}
			.segmentedChoice(fills: stacks)
			.accessibilityIdentifier("billEditor.filing")
		}
		.font(.text(.body))
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, stacks ? Spacing.s3 : 0)
		.frame(minHeight: Size.row)
	}
}
