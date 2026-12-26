import SwiftUI

/// The symbol over a page or window that says what went wrong.
public struct ProblemMark: View {
	let symbol: String
	let tone: Tone
	@Environment(\.colorSchemeContrast) private var contrast

	public init(_ symbol: String, tone: Tone) {
		self.symbol = symbol
		self.tone = tone
	}

	public var body: some View {
		Image(systemName: symbol)
			.font(.text(.headline))
			.foregroundStyle(Color.tone(tone, contrast == .increased ? .inkStrong : .ink))
			.frame(width: 56, height: 56)
			.background(Color.tone(tone, .wash), in: .circle)
			.accessibilityHidden(true)
	}
}
