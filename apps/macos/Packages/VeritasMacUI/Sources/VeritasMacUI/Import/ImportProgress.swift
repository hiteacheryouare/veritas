import SwiftUI
import VeritasDesign
import VeritasKit

/// An import being written, in its sheet's footer: a spinner until the core has counted the rows, then a bar.
struct ImportProgress: View {
	let isApplying: Bool
	let meter: WorkMeter

	var body: some View {
		WhenBusy(isApplying) {
			if let fraction = meter.amount?.fraction {
				ProgressBar(fraction)
					.frame(width: Size.ringLarge)
					.accessibilityLabel(WorkingWords.importing)
					.accessibilityIdentifier("import.progress")
			} else {
				WorkingMark(WorkingWords.importing)
			}
		}
	}
}
