import SwiftUI
import VeritasDesign

struct ProblemNote: View {
	let text: String

	var body: some View {
		Label {
			Text(text)
		} icon: {
			Image(systemName: MoneyTone.overspent.symbol ?? "exclamationmark.triangle")
				.imageScale(.small)
		}
		.font(.text(.caption))
		.foregroundStyle(.moneyOverspent)
	}
}
