import SwiftUI

// MARK: Card

/// The surface every grouped block sits on: a hairline edge and a soft shadow.
/// Increase Contrast draws a stronger edge; Reduce Transparency drops the shadow.
public struct CardSurface: ViewModifier {
	let fill: Color
	let radius: CGFloat
	@Environment(\.colorSchemeContrast) private var contrast
	@Environment(\.accessibilityReduceTransparency) private var reduceTransparency

	public func body(content: Content) -> some View {
		let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
		content
			.background {
				shape.fill(fill)
					.shadow(color: reduceTransparency ? .clear : Color.shadowSoft, radius: 6, y: 2)
			}
			.overlay { shape.strokeBorder(contrast == .increased ? Color.textTertiary : Color.edgeGrouped) }
	}
}

public extension View {
	/// The card look without padding, for blocks that lay out their own rows.
	func cardSurface(_ fill: Color = .surfaceGrouped, radius: CGFloat = Radius.section) -> some View {
		modifier(CardSurface(fill: fill, radius: radius))
	}

	/// A padded card.
	func card(padding: CGFloat = Spacing.s4, fill: Color = .surfaceGrouped) -> some View {
		self.padding(padding).cardSurface(fill)
	}
}

/// A titled card: a section header over padded content.
public struct Card<Content: View, Accessory: View>: View {
	let title: String?
	let subtitle: String?
	let accessory: Accessory
	let content: Content

	public init(_ title: String? = nil, subtitle: String? = nil, @ViewBuilder content: () -> Content, @ViewBuilder accessory: () -> Accessory) {
		self.title = title
		self.subtitle = subtitle
		self.content = content()
		self.accessory = accessory()
	}

	public var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			if let title {
				SectionHeader(title, subtitle: subtitle) { accessory }
			}
			content
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.card()
	}
}

public extension Card where Accessory == EmptyView {
	init(_ title: String? = nil, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
		self.init(title, subtitle: subtitle, content: content) { EmptyView() }
	}
}

// MARK: Section header

/// A section's title, an optional line under it, and an optional trailing control.
public struct SectionHeader<Accessory: View>: View {
	let title: String
	let subtitle: String?
	let accessory: Accessory

	public init(_ title: String, subtitle: String? = nil, @ViewBuilder accessory: () -> Accessory) {
		self.title = title
		self.subtitle = subtitle
		self.accessory = accessory()
	}

	public var body: some View {
		HStack(alignment: .firstTextBaseline, spacing: Spacing.s3) {
			VStack(alignment: .leading, spacing: 2) {
				Text(title)
					.font(.text(.heading, weight: .semibold))
					.foregroundStyle(.textPrimary)
					.accessibilityAddTraits(.isHeader)
				if let subtitle {
					Text(subtitle)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
						.fixedSize(horizontal: false, vertical: true)
				}
			}
			Spacer(minLength: 0)
			accessory
		}
	}
}

public extension SectionHeader where Accessory == EmptyView {
	init(_ title: String, subtitle: String? = nil) {
		self.init(title, subtitle: subtitle) { EmptyView() }
	}
}

// MARK: Fields

/// Text fields: the field surface, a hairline edge and the accent's focus ring.
/// The ring follows the field's own focus, so callers' `.focused` bindings work
/// unchanged on the outside.
public extension View {
	func veritasField() -> some View {
		FieldChrome { self.textFieldStyle(.plain) }
	}
}

/// The chrome `veritasField()` draws, for any single-line input.
public struct FieldChrome<Content: View>: View {
	let content: Content
	@FocusState private var isFocused: Bool
	@Environment(\.isEnabled) private var isEnabled
	@Environment(\.controlSize) private var controlSize
	@Environment(\.colorSchemeContrast) private var contrast

	public init(@ViewBuilder content: () -> Content) {
		self.content = content()
	}

	public var body: some View {
		let shape = RoundedRectangle(cornerRadius: Radius.field, style: .continuous)
		content
			.focused($isFocused)
			.font(.text(.body))
			.padding(.horizontal, Spacing.s2)
			.frame(minHeight: controlSize == .large ? Size.control : Size.controlSmall - 2)
			.background(Color.surfaceField, in: shape)
			.overlay { shape.strokeBorder(contrast == .increased ? Color.textTertiary : Color.edgeControl) }
			.overlay {
				shape.inset(by: -2)
					.strokeBorder(Color.focusRing, lineWidth: 2)
					.opacity(isFocused ? 1 : 0)
			}
			.opacity(isEnabled ? 1 : 0.55)
			.motion(.fast, value: isFocused)
	}
}

public extension View {
	/// Segmented pickers: the system control, tinted with the accent and sized
	/// to its content, so every segmented choice in the app reads the same.
	func segmentedChoice() -> some View {
		pickerStyle(.segmented)
			.labelsHidden()
			.fixedSize()
			.tint(.accentFill)
	}
}

// MARK: Empty state

/// What a screen shows when it has nothing yet: a symbol in a soft accent
/// circle, a short title, a line saying what fills it, and up to two actions.
public struct EmptyState<Actions: View>: View {
	let symbol: String
	let title: String
	let emoji: String?
	let message: String?
	let actions: Actions
	@State private var hasAppeared = false

	/// `emoji` is drawn after the title and never spoken (design/interaction.md, Emoji).
	public init(_ title: String, emoji: String? = nil, symbol: String, message: String? = nil, @ViewBuilder actions: () -> Actions) {
		self.title = title
		self.emoji = emoji
		self.symbol = symbol
		self.message = message
		self.actions = actions()
	}

	public var body: some View {
		VStack(spacing: Spacing.s3) {
			Image(systemName: symbol)
				.font(.system(size: 26, weight: .medium))
				.foregroundStyle(.accent)
				.frame(width: 64, height: 64)
				.background(Color.accentSoft, in: .circle)
				.scaleEffect(hasAppeared ? 1 : 0.85)
				.accessibilityHidden(true)
			Text(emoji.map { "\(title) \($0)" } ?? title)
				.font(.text(.heading, weight: .semibold))
				.foregroundStyle(.textPrimary)
				.multilineTextAlignment(.center)
				.accessibilityLabel(title)
			if let message {
				Text(message)
					.font(.text(.body))
					.foregroundStyle(.textSecondary)
					.multilineTextAlignment(.center)
					.frame(maxWidth: 360)
					.fixedSize(horizontal: false, vertical: true)
			}
			HStack(spacing: Spacing.s2) { actions }
				.padding(.top, Spacing.s1)
		}
		.padding(Spacing.s6)
		.frame(maxWidth: .infinity)
		.opacity(hasAppeared ? 1 : 0)
		.motion(.sheet, value: hasAppeared)
		.onAppear { hasAppeared = true }
		.accessibilityElement(children: .contain)
	}
}

public extension EmptyState where Actions == EmptyView {
	init(_ title: String, symbol: String, message: String? = nil) {
		self.init(title, symbol: symbol, message: message) { EmptyView() }
	}
}

// MARK: More menu

/// The `…` menu that holds a screen's or a row's less common actions, so they
/// stay one click away without taking room. Pass the screen's name in
/// `identifier`, such as `budget.more`.
public struct MoreMenu<Content: View>: View {
	let label: String
	let identifier: String
	let content: Content

	public init(_ label: String = "More", identifier: String, @ViewBuilder content: () -> Content) {
		self.label = label
		self.identifier = identifier
		self.content = content()
	}

	public var body: some View {
		Menu {
			content
		} label: {
			Label(label, systemImage: "ellipsis.circle")
		}
		.menuIndicator(.hidden)
		.help(label)
		.accessibilityLabel(label)
		.accessibilityIdentifier(identifier)
	}
}

// MARK: Disclosure

/// A collapsed "More options" block for controls most people never change.
/// It starts closed unless `isExpanded` says otherwise.
public struct MoreOptions<Content: View>: View {
	let title: String
	let identifier: String
	@Binding var isExpanded: Bool
	let content: Content

	public init(_ title: String = "More options", identifier: String, isExpanded: Binding<Bool>, @ViewBuilder content: () -> Content) {
		self.title = title
		self.identifier = identifier
		_isExpanded = isExpanded
		self.content = content()
	}

	public var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			Button {
				Motion.perform(.settle) { isExpanded.toggle() }
			} label: {
				HStack(spacing: Spacing.s1) {
					Image(systemName: "chevron.right")
						.font(.system(size: 10, weight: .semibold))
						.rotationEffect(.degrees(isExpanded ? 90 : 0))
						.accessibilityHidden(true)
					Text(title)
				}
			}
			.buttonStyle(.ghost)
			.accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
			.accessibilityIdentifier(identifier)
			if isExpanded {
				content
					.motionTransition(.fade)
			}
		}
	}
}
