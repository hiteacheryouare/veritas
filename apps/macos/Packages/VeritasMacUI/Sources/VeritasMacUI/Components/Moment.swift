import SwiftUI

/// Short copy with an emoji after it. The emoji is drawn but never spoken:
/// VoiceOver would read its Unicode name ("bullseye", "check mark button").
struct Moment: View {
	let text: String
	let emoji: String?

	init(_ text: String, emoji: String?) {
		self.text = text
		self.emoji = emoji
	}

	var body: some View {
		Text(emoji.map { "\(text) \($0)" } ?? text)
			.accessibilityLabel(text)
	}
}
