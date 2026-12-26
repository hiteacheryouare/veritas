import SwiftUI

/// A problem that fills the window until it's answered (design/layouts.md §12): what happened,
/// what is safe, what is at risk, then the ways out. It has no × and Esc does nothing, so
/// `ways` must hold every way out, the safest first.
public struct CriticalTakeover<Facts: View, Ways: View, Details: View>: View {
	let tone: Tone
	let symbol: String
	let title: String
	let message: String
	let facts: Facts
	let ways: Ways
	let details: Details

	public init(tone: Tone = .danger, symbol: String = "xmark.octagon.fill", title: String, message: String, @ViewBuilder facts: () -> Facts, @ViewBuilder ways: () -> Ways, @ViewBuilder details: () -> Details = { EmptyView() }) {
		self.tone = tone
		self.symbol = symbol
		self.title = title
		self.message = message
		self.facts = facts()
		self.ways = ways()
		self.details = details()
	}

	public var body: some View {
		ViewThatFits(in: .vertical) {
			// Two parts above and three below: the column sits a little high.
			VStack(spacing: 0) {
				Spacer(minLength: Spacing.s5)
				Spacer(minLength: 0)
				VStack(spacing: Spacing.s5) {
					story
					buttons
					details
				}
				Spacer(minLength: Spacing.s5)
				Spacer(minLength: 0)
				Spacer(minLength: 0)
			}
			VStack(spacing: 0) {
				ScrollView {
					VStack(spacing: Spacing.s5) {
						story
						details
					}
					.padding(.vertical, Spacing.s5)
					.frame(maxWidth: .infinity)
				}
				buttons
					.padding(.vertical, Spacing.s4)
			}
		}
		.frame(width: Size.dialogMedium)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.motion(.fast, value: tone)
		.onAppear { AccessibilityNotification.Announcement(title).post() }
		.onChange(of: title) { AccessibilityNotification.Announcement(title).post() }
	}

	private var story: some View {
		VStack(spacing: Spacing.s5) {
			VStack(spacing: Spacing.s3) {
				ProblemMark(symbol, tone: tone)
				Text(title)
					.font(.text(.headline, weight: .semibold))
					.foregroundStyle(.textPrimary)
					.accessibilityAddTraits(.isHeader)
				Text(message)
					.font(.text(.heading))
					.foregroundStyle(.textSecondary)
			}
			.multilineTextAlignment(.center)
			.fixedSize(horizontal: false, vertical: true)
			facts
		}
	}

	private var buttons: some View {
		VStack(spacing: Spacing.s2) { ways }
			.controlSize(.large)
	}
}

/// One thing that is safe, or at risk, in a `CriticalTakeover`.
public struct CriticalFact: View {
	let tone: Tone
	let text: String

	public init(safe text: String) {
		self.init(.success, text)
	}

	public init(atRisk text: String) {
		self.init(.warning, text)
	}

	private init(_ tone: Tone, _ text: String) {
		self.tone = tone
		self.text = text
	}

	public var body: some View {
		HStack(alignment: .firstTextBaseline, spacing: Spacing.s3) {
			Image(systemName: tone == .success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
				.foregroundStyle(Color.tone(tone, .ink))
				.frame(width: Size.symbol)
				.accessibilityHidden(true)
			Text(text)
				.font(.text(.body))
				.foregroundStyle(.textPrimary)
				.fixedSize(horizontal: false, vertical: true)
			Spacer(minLength: 0)
		}
	}
}
