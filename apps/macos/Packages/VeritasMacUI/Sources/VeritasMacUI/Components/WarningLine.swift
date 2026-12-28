import SwiftUI
import VeritasDesign

/// Something to look at before going on, in words and a symbol.
struct WarningLine: View {
	let text: String
	let tone: Tone

	init(_ text: String, tone: Tone = .warning) {
		self.text = text
		self.tone = tone
	}

	var body: some View {
		HStack(alignment: .firstTextBaseline, spacing: Spacing.s2) {
			Image(systemName: tone == .danger ? "xmark.octagon.fill" : "exclamationmark.triangle")
				.imageScale(.small)
				.accessibilityHidden(true)
			Text(text)
				.fixedSize(horizontal: false, vertical: true)
		}
		.font(.text(.body))
		.foregroundStyle(Color.tone(tone, .ink))
		.accessibilityElement(children: .combine)
	}
}
