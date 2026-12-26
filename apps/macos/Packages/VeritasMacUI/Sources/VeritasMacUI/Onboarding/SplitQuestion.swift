import SwiftUI
import VeritasDesign
import VeritasKit

/// The frame the first screen and onboarding share (design/layouts.md §2 and
/// §19): the question at 520 on the left, and what it leads to on the right.
/// Below 1100 the right side hides and the question centers at 560.
struct SplitQuestion<Question: View, Preview: View>: View {
	@ViewBuilder let question: Question
	@ViewBuilder let preview: Preview

	var body: some View {
		GeometryReader { proxy in
			let isWide = proxy.size.width >= OnboardingLayout.twoPaneMinimum
			HStack(spacing: 0) {
				question
					.background(Color.surfaceWindow)
					.frame(width: isWide ? Size.onboardingPane : nil)
					.frame(maxWidth: isWide ? nil : OnboardingLayout.narrowColumn)
					.frame(maxWidth: isWide ? nil : .infinity)
				if isWide {
					ZStack {
						PreviewBackdrop()
						preview
					}
					.frame(maxWidth: .infinity, maxHeight: .infinity)
				}
			}
			.environment(\.showsOnePane, !isWide)
		}
	}
}

extension EnvironmentValues {
	/// The window is too narrow for the right side, so what only shows there has to fit in the question.
	@Entry var showsOnePane = false
}

struct PreviewBackdrop: View {
	var body: some View {
		ZStack {
			Color.surfaceWindow
			Color.tone(.neutral, .wash)
		}
		.ignoresSafeArea()
	}
}

/// The top of the question: how far along, then the lockup where the screen
/// has one. The first screen, hello and the source question put it in the
/// same place, so going from one to the next changes the words and not the frame.
struct StartHeader: View {
	/// `nil` before there's anything to be along in.
	let progress: Double?
	/// The lesson's line has a segment for each step instead.
	var steps: Steps?
	var showsLockup = true
	var isCovered = false
	var lockupMoved: (CGRect) -> Void = { _ in }

	struct Steps: Equatable {
		let done: Int
		let count: Int
	}

	static let lockupCapHeight: CGFloat = 36

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s5) {
			ProgressLine(value: progress ?? 0, steps: steps)
				.opacity(progress == nil ? 0 : 1)
				.accessibilityHidden(progress == nil)
			if showsLockup {
				VeritasLockup(capHeight: Self.lockupCapHeight)
					.foregroundStyle(Color.accent)
					.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { lockupMoved($0) }
					.opacity(isCovered ? 0 : 1)
					.accessibilityHidden(true)
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.padding(.horizontal, Spacing.s7)
		.padding(.top, Spacing.s7)
	}
}

/// How far along the conversation is: 3 tall, the question pane's width.
private struct ProgressLine: View {
	let value: Double
	let steps: StartHeader.Steps?

	var body: some View {
		Group {
			if let steps {
				HStack(spacing: Spacing.s1) {
					ForEach(0..<steps.count, id: \.self) { index in
						Capsule()
							.fill(index < steps.done ? Color.accentFill : Color.track)
							.motion(.settle, value: steps.done)
					}
				}
			} else {
				line
			}
		}
		.frame(height: 3)
		.accessibilityRepresentation {
			ProgressView("Progress", value: steps.map { Double($0.done) / Double($0.count) } ?? value)
		}
		.accessibilityIdentifier("onboarding.progress")
	}

	private var line: some View {
		GeometryReader { proxy in
			ZStack(alignment: .leading) {
				Capsule().fill(Color.track)
				Capsule()
					.fill(Color.accentFill)
					.frame(width: max(proxy.size.width * value, Size.bar))
					.motion(.settle, value: value)
			}
		}
	}
}

extension View {
	/// Waits under the launch logo, then rises into place once the logo has landed.
	func arrives(isCovered: Bool) -> some View {
		self
			.offset(y: isCovered ? Spacing.s3 : 0)
			.opacity(isCovered ? 0 : 1)
			.accessibilityHidden(isCovered)
			.motion(.sheet, value: isCovered)
	}
}
