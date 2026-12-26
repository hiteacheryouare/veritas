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
			.environment(\.isShortPane, !isWide && proxy.size.height < OnboardingLayout.shortPane)
		}
	}
}

extension EnvironmentValues {
	/// The window is too narrow for the right side, so what only shows there has to fit in the question.
	@Entry var showsOnePane = false
	/// The one pane is so short that its outer margins shrink to leave room for the answers.
	@Entry var isShortPane = false
	/// The preview's top margin. It grows where the × would otherwise sit on the preview.
	@Entry var previewTop = Spacing.s6
	/// Scrolls a step just far enough to show the view with this id.
	@Entry var stepReveal: @MainActor (AnyHashable) -> Void = { _ in }
}

extension View {
	/// The × over onboarding and the lesson: level with the window's own
	/// buttons, or in the corner in full screen, where there is no title bar.
	func closes(isOnBrand: Bool = false, isDisabled: Bool = false, action: @escaping () -> Void) -> some View {
		modifier(ClosesFromCorner(isOnBrand: isOnBrand, isDisabled: isDisabled, action: action))
	}
}

private struct PreviewInset: ViewModifier {
	@Environment(\.previewTop) private var top

	func body(content: Content) -> some View {
		content
			.padding(.top, top)
			.padding([.horizontal, .bottom], Spacing.s6)
	}
}

extension View {
	/// The margin around what the right side shows.
	func previewInset() -> some View { modifier(PreviewInset()) }
}

private struct ClosesFromCorner: ViewModifier {
	let isOnBrand: Bool
	let isDisabled: Bool
	let action: () -> Void
	@Environment(\.colorScheme) private var colorScheme
	@State private var titleBarHeight: CGFloat = 0
	@State private var isWide = false

	private var hasTitleBar: Bool { titleBarHeight >= Size.control }

	func body(content: Content) -> some View {
		content
			.environment(\.previewTop, hasTitleBar ? Spacing.s6 : Spacing.s4 + Size.control + Spacing.s3)
			.onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { titleBarHeight = $0 }
			.onGeometryChange(for: Bool.self) { $0.size.width >= OnboardingLayout.twoPaneMinimum } action: { isWide = $0 }
			.overlay(alignment: .topTrailing) {
				CloseButton(action: action)
					.disabled(isDisabled)
					.environment(\.colorScheme, isOnBrand && isWide ? .dark : colorScheme)
					.padding(.top, hasTitleBar ? (titleBarHeight - Size.control) / 2 : Spacing.s4)
					.padding(.trailing, Spacing.s4)
					.ignoresSafeArea(edges: .top)
			}
	}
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
	@Environment(\.isShortPane) private var isShort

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
		.padding(.top, isShort ? Spacing.s5 : Spacing.s7)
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
							.fill(index < steps.done ? Color.tone(.accent, .mark) : Color.track)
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
					.fill(Color.tone(.accent, .mark))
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
