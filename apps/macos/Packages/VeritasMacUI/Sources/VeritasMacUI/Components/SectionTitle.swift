import SwiftUI
import VeritasDesign

struct SectionTitle: View {
	let text: String

	init(_ text: String) {
		self.text = text
	}

	var body: some View {
		SectionHeader(text)
			.padding(.leading, Spacing.s1)
	}
}
