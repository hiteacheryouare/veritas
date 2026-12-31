import SwiftUI
import VeritasDesign
import VeritasKit

/// The question a step asks (design/layouts.md §2): headline, at most two lines.
struct SaysText: View {
	let text: String

	init(_ text: String) {
		self.text = text
	}

	var body: some View {
		Text(text)
			.font(.text(.headline, weight: .semibold))
			.foregroundStyle(.textPrimary)
			.lineSpacing(Spacing.s0)
			.fixedSize(horizontal: false, vertical: true)
			.accessibilityAddTraits(.isHeader)
	}
}

/// The one sentence under a question.
struct SaysLine: View {
	let text: String

	init(_ text: String) {
		self.text = text
	}

	var body: some View {
		Text(text)
			.font(.text(.body))
			.foregroundStyle(.textSecondary)
			.lineSpacing(Spacing.s0)
			.fixedSize(horizontal: false, vertical: true)
	}
}

/// One answer the person can pick. It stays selected until Continue; it never advances on its own.
/// A choice tile is 88 tall; a compact one, for long lists like envelopes, is a control's height.
struct AnswerTile: View {
	let title: String
	let line: String?
	let symbol: String?
	let isSelected: Bool
	let identifier: String
	var isCompact = false
	var height = OnboardingLayout.tileHeight
	let action: () -> Void

	init(_ title: String, line: String? = nil, symbol: String? = nil, isSelected: Bool, identifier: String, isCompact: Bool = false, height: CGFloat = OnboardingLayout.tileHeight, action: @escaping () -> Void) {
		self.title = title
		self.line = line
		self.symbol = symbol
		self.isSelected = isSelected
		self.identifier = identifier
		self.isCompact = isCompact
		self.height = height
		self.action = action
	}

	@Environment(\.colorSchemeContrast) private var contrast
	@State private var isHovering = false

	var body: some View {
		Button(action: action) {
			VStack(alignment: .leading, spacing: Spacing.s1) {
				Text(title)
					.foregroundStyle(.textPrimary)
					.lineLimit(2)
					.padding(.leading, symbol == nil ? 0 : Spacing.s5 + Spacing.s2)
					.overlay(alignment: .leadingFirstTextBaseline) {
						if let symbol {
							Image(systemName: symbol)
								.foregroundStyle(isSelected ? Color.accent : Color.textSecondary)
								.accessibilityHidden(true)
						}
					}
				.font(.text(isCompact ? .body : .heading, weight: isCompact ? .medium : .semibold))
				if let line {
					Text(line)
						.font(.text(.body))
						.foregroundStyle(.textSecondary)
						.lineLimit(2)
				}
			}
			.padding(.horizontal, isCompact ? Spacing.s3 : Spacing.s4)
			.padding(.vertical, isCompact ? Spacing.s1 : Spacing.s3)
			.frame(maxWidth: .infinity, minHeight: isCompact ? Size.controlLarge : height, alignment: isCompact || height < OnboardingLayout.tileHeight ? .leading : .topLeading)
			.background(isSelected ? Color.accentSoft : isHovering ? Color.surfaceHover : Color.surfaceGrouped, in: .rect(cornerRadius: Radius.section))
			.overlay {
				RoundedRectangle(cornerRadius: Radius.section)
					.strokeBorder(isSelected ? Color.focusRing : contrast == .increased ? Color.textTertiary : Color.edgeGrouped, lineWidth: isSelected ? 2 : 1)
			}
			.contentShape(.rect(cornerRadius: Radius.section))
			.motion(.fast, value: isSelected)
			.motion(.instant, value: isHovering)
		}
		.buttonStyle(.plain)
		.onHover { isHovering = $0 }
		.accessibilityAddTraits(isSelected ? .isSelected : [])
		.accessibilityIdentifier(identifier)
	}
}

/// Measurements from design/layouts.md §2 that aren't tokens.
enum OnboardingLayout {
	/// Below this window width the preview hides and the question centers.
	static let twoPaneMinimum: CGFloat = 1100
	/// The question column when it's alone.
	static let narrowColumn: CGFloat = 560
	/// The window at or near its shortest.
	static let shortPane: CGFloat = 640
	static let tileHeight: CGFloat = 88
	/// A choice in the lesson, across the whole column.
	static let choiceHeight: CGFloat = 56
}

/// Choice tiles: two columns, `space-3` apart.
let answerColumns = [GridItem(.flexible(), spacing: Spacing.s3), GridItem(.flexible(), spacing: Spacing.s3)]

/// Back, for the footer every step shares.
struct OnboardingBack {
	let isEnabled: Bool
	let action: () -> Void
}

extension EnvironmentValues {
	@Entry var onboardingBack: OnboardingBack? = nil
}

/// One step's question pane: the content scrolls, and the footer with Back
/// and the step's own buttons stays pinned to the bottom, so Continue never
/// leaves the window however short it is.
struct StepScroll<Content: View, Accessory: View, Actions: View>: View {
	@ViewBuilder let content: Content
	/// Stays above the footer when the content scrolls.
	@ViewBuilder let accessory: Accessory
	@ViewBuilder let actions: Actions
	@Environment(\.isShortPane) private var isShort
	@State private var isUnderFooter = false

	var body: some View {
		VStack(spacing: 0) {
			GeometryReader { pane in
				ScrollViewReader { scroll in
					ScrollView {
						VStack(alignment: .leading, spacing: Spacing.s6) {
							content
						}
						.frame(width: max(0, pane.size.width - 2 * Spacing.s7), alignment: .leading)
						.padding(.leading, Spacing.s7)
						.padding(.top, isShort ? Spacing.s4 : Spacing.s6)
						.padding(.bottom, Spacing.s5)
						.frame(maxWidth: .infinity, alignment: .leading)
					}
					.environment(\.stepReveal) { id in Motion.perform(.fast) { scroll.scrollTo(id) } }
					.scrollBounceBehavior(.basedOnSize)
					.onScrollGeometryChange(for: Bool.self) { geometry in
						geometry.contentSize.height > geometry.containerSize.height + 1
							&& geometry.contentOffset.y + geometry.containerSize.height < geometry.contentSize.height - Spacing.s5 - 1
					} action: { _, under in
						isUnderFooter = under
					}
					.scrollIndicatorsFlash(onAppear: true)
				}
			}
			VStack(alignment: .leading, spacing: 0) {
				accessory
					.padding(.horizontal, Spacing.s7)
					.padding(.top, Spacing.s3)
				StepFooter { actions }
			}
				.overlay(alignment: .top) {
					Rectangle()
						.fill(Color.separator)
						.frame(height: 1)
						.padding(.horizontal, Spacing.s7)
						.opacity(isUnderFooter ? 1 : 0)
						.accessibilityHidden(true)
				}
		}
	}
}

extension StepScroll where Accessory == EmptyView {
	init(@ViewBuilder content: () -> Content, @ViewBuilder actions: () -> Actions) {
		self.init(content: content, accessory: { EmptyView() }, actions: actions)
	}
}

/// The question and its sentence, `space-3` apart, as one block above the controls.
struct StepHeading: View {
	let title: String
	var line: String?

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			SaysText(title)
			if let line {
				SaysLine(line)
			}
		}
	}
}

struct StepFooter<Actions: View>: View {
	@ViewBuilder let actions: Actions
	@Environment(\.onboardingBack) private var back
	@Environment(\.isShortPane) private var isShort

	var body: some View {
		HStack(spacing: Spacing.s3) {
			if let back {
				Button(OnboardingWords.Chrome.back, action: back.action)
					.buttonStyle(.secondary)
					.controlSize(.large)
					.keyboardShortcut("[", modifiers: .command)
					.opacity(back.isEnabled ? 1 : 0)
					.disabled(!back.isEnabled)
					.accessibilityHidden(!back.isEnabled)
					.accessibilityIdentifier("onboarding.back")
			}
			Spacer(minLength: 0)
			actions
		}
		.padding(.horizontal, Spacing.s7)
		.padding(.top, Spacing.s3)
		.padding(.bottom, isShort ? Spacing.s5 : Spacing.s7)
		.containerIdentifier("onboarding.actions")
	}
}

extension View {
	/// The step's primary button: Continue, or what it is called there.
	func primaryAction(takesReturn: Bool = true) -> some View {
		self
			.buttonStyle(.primary)
			.controlSize(.extraLarge)
			.keyboardShortcut(takesReturn ? .defaultAction : nil)
	}

	/// Every other button in a step's footer.
	func secondaryAction() -> some View {
		self
			.buttonStyle(.secondary)
			.controlSize(.large)
	}
}
