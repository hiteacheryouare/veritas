import SwiftUI

// MARK: Card

/// The surface every grouped block sits on: a hairline edge and a soft shadow.
/// Increase Contrast draws a stronger edge; Reduce Transparency drops the shadow.
public struct CardSurface: ViewModifier {
	let fill: Color
	let radius: CGFloat
	@Environment(\.colorSchemeContrast) private var contrast

	public func body(content: Content) -> some View {
		let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
		content
			.background {
				shape.fill(fill)
					.shadow(.card)
			}
			.overlay { shape.strokeBorder(contrast == .increased ? Color.textTertiary : Color.edgeGrouped) }
	}
}

/// A content card on its tone's wash and edge: a toned block (design/system.md §5,
/// Cards). The edge is the tone's, which Increase Contrast already draws as its ink.
public struct TonedCardSurface: ViewModifier {
	let tone: Tone
	let radius: CGFloat

	public func body(content: Content) -> some View {
		let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
		content
			.background {
				shape.fill(Color.tone(tone, .wash))
					.shadow(.card)
			}
			.overlay { shape.strokeBorder(Color.tone(tone, .edge)) }
	}
}

public extension View {
	/// The card look without padding, for blocks that lay out their own rows.
	func cardSurface(_ fill: Color = .surfaceGrouped, radius: CGFloat = Radius.section) -> some View {
		modifier(CardSurface(fill: fill, radius: radius))
	}

	/// A card on `tone`'s wash, for content that needs the reader now. `nil` is the plain card.
	@ViewBuilder
	func cardSurface(tone: Tone?, radius: CGFloat = Radius.section) -> some View {
		if let tone {
			modifier(TonedCardSurface(tone: tone, radius: radius))
		} else {
			modifier(CardSurface(fill: .surfaceGrouped, radius: radius))
		}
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
			VStack(alignment: .leading, spacing: Spacing.s0) {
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
	func veritasField(hasProblem: Bool = false) -> some View {
		FieldChrome(hasProblem: hasProblem) { self.textFieldStyle(.plain) }
	}
}

/// The chrome `veritasField()` draws, for any single-line input.
public struct FieldChrome<Content: View>: View {
	let hasProblem: Bool
	let content: Content
	@FocusState private var isFocused: Bool

	public init(hasProblem: Bool = false, @ViewBuilder content: () -> Content) {
		self.hasProblem = hasProblem
		self.content = content()
	}

	public var body: some View {
		content
			.focused($isFocused)
			.modifier(FieldSurface(isFocused: isFocused, hasProblem: hasProblem))
	}
}

private struct FieldSurface: ViewModifier {
	let isFocused: Bool
	var hasProblem = false
	@Environment(\.isEnabled) private var isEnabled
	@Environment(\.controlSize) private var controlSize
	@Environment(\.colorSchemeContrast) private var contrast

	func body(content: Content) -> some View {
		let shape = RoundedRectangle(cornerRadius: Radius.field, style: .continuous)
		content
			.font(.text(.body))
			.padding(.horizontal, Spacing.s2)
			.frame(minHeight: controlSize == .large ? Size.control : Size.controlSmall - 2)
			.background(Color.surfaceField, in: shape)
			.overlay { shape.strokeBorder(hasProblem ? Color.danger : contrast == .increased ? .textTertiary : .edgeControl, lineWidth: hasProblem ? 1.5 : 1) }
			.overlay {
				shape.inset(by: -2)
					.strokeBorder(Color.focusRing, lineWidth: 2)
					.opacity(isFocused ? 1 : 0)
			}
			.opacity(isEnabled ? 1 : 0.55)
			.motion(.fast, value: isFocused)
	}
}

public extension EnvironmentValues {
	/// The width a dialog's control column has (design/components.md, Form rows).
	@Entry var formColumn: CGFloat = 300
}

private struct FormPicker: ViewModifier {
	let limit: CGFloat?
	@Environment(\.formColumn) private var column

	func body(content: Content) -> some View {
		HugLayout(limit: limit ?? column) { content.labelsHidden() }
	}
}

/// As wide as its content wants to be, up to `limit` and the room it's given.
/// A picker sized with `.fixedSize()` runs off its card when a name is long; this one shortens the name.
public struct HugLayout: Layout {
	let limit: CGFloat
	private static let least: CGFloat = 96

	public init(limit: CGFloat) {
		self.limit = limit
	}

	public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		guard let subview = subviews.first else { return .zero }
		let wanted = min(subview.sizeThatFits(.unspecified).width, limit)
		let width = min(wanted, max(proposal.width ?? limit, Self.least))
		return CGSize(width: width, height: subview.sizeThatFits(ProposedViewSize(width: width, height: proposal.height)).height)
	}

	public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
	}
}

/// The one search box: a magnifier, the prompt, and a way to clear what's typed.
/// A screen that moves focus here passes `isFocused` rather than using `.focused`,
/// so the text field, its ring and the screen share one focus state.
public struct SearchField: View {
	let prompt: String
	@Binding var text: String
	let identifier: String
	private let focus: FocusState<Bool>.Binding?
	@FocusState private var ownFocus: Bool
	@State private var isOnClear = false

	private let isSearching: Bool
	@State private var showsSearching = false

	public init(_ prompt: String, text: Binding<String>, identifier: String, isFocused: FocusState<Bool>.Binding? = nil, isSearching: Bool = false) {
		self.prompt = prompt
		_text = text
		self.identifier = identifier
		focus = isFocused
		self.isSearching = isSearching
	}

	public var body: some View {
		let isTyping = focus ?? $ownFocus
		HStack(spacing: Spacing.s1) {
			Image(systemName: "magnifyingglass")
				.foregroundStyle(.textTertiary)
				.opacity(showsSearching ? 0 : 1)
				.overlay { if showsSearching { WorkingMark("Searching") } }
				.busyGate(isSearching, shows: $showsSearching)
				.accessibilityElement(children: .contain)
			TextField(prompt, text: $text)
				.textFieldStyle(.plain)
				.focused(isTyping)
				.accessibilityIdentifier(identifier)
				.onKeyPress(.escape) {
					guard !text.isEmpty else { return .ignored }
					text = ""
					return .handled
				}
			if !text.isEmpty {
				Button {
					text = ""
					isTyping.wrappedValue = true
				} label: {
					Image(systemName: "xmark.circle.fill")
						.foregroundStyle(isOnClear ? Color.textSecondary : Color.textTertiary)
						.frame(width: Size.controlSmall, height: Size.controlSmall)
						.contentShape(.rect)
				}
				.buttonStyle(.plain)
				.focusable(false)
				.onHover { isOnClear = $0 }
				.padding(.trailing, -Spacing.s1)
				.help("Clear Search")
				.accessibilityLabel("Clear Search")
				.accessibilityIdentifier("\(identifier).clear")
			}
		}
		.contentShape(.rect)
		.onTapGesture { isTyping.wrappedValue = true }
		.modifier(FieldSurface(isFocused: isTyping.wrappedValue))
	}
}

public extension View {
	/// A menu picker, or a menu, in a form row: as wide as its longest choice, so it never
	/// moves when the choice does, and a long name shortens at the end instead of running off the card.
	func formPicker(upTo limit: CGFloat? = nil) -> some View {
		modifier(FormPicker(limit: limit))
	}

	/// Segmented pickers: the system control, tinted with the accent and sized
	/// to its content, so every segmented choice in the app reads the same. `fills` takes the
	/// width it's given, in equal segments.
	func segmentedChoice(fills: Bool = false) -> some View {
		pickerStyle(.segmented)
			.labelsHidden()
			.buttonSizing(fills ? .flexible : .automatic)
			.fixedSize(horizontal: !fills, vertical: true)
			.tint(Color.accentFill)
	}
}

/// The segmented choice in a toolbar. The system draws a toolbar's selected
/// segment in neutral glass whatever its tint, so this draws its own: the
/// selected segment on `accent.fill` with its `on-fill` label, on the glass the
/// toolbar item already has. Each segment is its own button to VoiceOver, so
/// its frame is the one drawn, and the control is one keyboard stop that the
/// arrow keys move along, like the system's.
public struct ToolbarSegments<Value: Hashable>: View {
	let title: String
	@Binding var selection: Value
	let options: [(value: Value, title: String)]

	public init(_ title: String, selection: Binding<Value>, options: [(value: Value, title: String)]) {
		self.title = title
		_selection = selection
		self.options = options
	}

	public var body: some View {
		HStack(spacing: 0) {
			ForEach(options, id: \.value) { option in
				segment(option.value, option.title)
			}
		}
		.padding(Spacing.s0)
		.fixedSize()
		.background { overflowMenu }
		.motion(.fast, value: selection)
		.focusable(interactions: .activate)
		.onMoveCommand { direction in
			if let next = Self.value(after: selection, moving: direction, in: options.map(\.value)) {
				selection = next
			}
		}
		.accessibilityElement(children: .contain)
		.accessibilityLabel(title)
		.accessibilityAddTraits(.isTabBar)
	}

	static func value(after selection: Value, moving direction: MoveCommandDirection, in values: [Value]) -> Value? {
		let offset = switch direction {
		case .left: -1
		case .right: 1
		default: 0
		}
		guard offset != 0, let index = values.firstIndex(of: selection), values.indices.contains(index + offset) else { return nil }
		return values[index + offset]
	}

	/// What the toolbar's » menu lists when the window is too narrow for the segments. The system reads the item's first
	/// control for it, which would be the first segment alone. Nothing draws, speaks or takes a click or a key here.
	private var overflowMenu: some View {
		Menu(title) {
			ForEach(options, id: \.value) { option in
				Toggle(option.title, isOn: Binding(get: { option.value == selection }, set: { _ in selection = option.value }))
			}
		}
		.focusable(false)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
		.opacity(0)
		.frame(width: 0, height: 0)
		.clipped()
	}

	private func segment(_ value: Value, _ title: String) -> some View {
		let isSelected = value == selection
		return Button {
			selection = value
		} label: {
			Text(title)
				.font(.text(.body, weight: .medium))
				.foregroundStyle(isSelected ? Color.textOnAccent : Color.textPrimary)
				.padding(.horizontal, Spacing.s3)
				.frame(height: Size.controlSmall)
				.background(isSelected ? Color.accentFill : Color.clear, in: .capsule)
				.contentShape(.capsule)
		}
		.buttonStyle(.plain)
		.focusable(false)
		.accessibilityAddTraits(isSelected ? .isSelected : [])
	}
}

// MARK: Empty state

/// What a screen shows when it has nothing yet: a symbol in a soft accent
/// circle, a short title, a line saying what fills it, and up to two actions.
/// `titles` is a pool: one is picked per visit, and the message and actions never change.
public struct EmptyState<Actions: View>: View {
	let symbol: String
	let titles: [String]
	let message: String?
	let isFullWindow: Bool
	let actions: Actions
	@State private var pick = 0
	@State private var hasAppeared = false

	public init(titles: [String], symbol: String, message: String? = nil, fullWindow: Bool = false, @ViewBuilder actions: () -> Actions) {
		self.titles = titles.isEmpty ? [""] : titles
		self.symbol = symbol
		self.message = message
		isFullWindow = fullWindow
		self.actions = actions()
		_pick = State(initialValue: Int.random(in: 0..<max(titles.count, 1)))
	}

	/// `emoji` is drawn after the title and never spoken (design/interaction.md, Emoji).
	public init(_ title: String, emoji: String? = nil, symbol: String, message: String? = nil, @ViewBuilder actions: () -> Actions) {
		self.init(titles: [emoji.map { "\(title) \($0)" } ?? title], symbol: symbol, message: message, actions: actions)
	}

	private var title: String { titles[min(pick, titles.count - 1)] }

	public var body: some View {
		VStack(spacing: Spacing.s3) {
			Image(systemName: symbol)
				.font(.text(isFullWindow ? .headline : .title, weight: .medium))
				.foregroundStyle(.accent)
				.frame(width: Spacing.s8, height: Spacing.s8)
				.background(Color.accentSoft, in: .circle)
				.scaleEffect(hasAppeared ? 1 : 0.85)
				.accessibilityHidden(true)
			Text(title)
				.font(.text(isFullWindow ? .headline : .heading, weight: .semibold))
				.foregroundStyle(.textPrimary)
				.multilineTextAlignment(.center)
				.accessibilityLabel(EmojiText.spoken(title))
			if let message {
				Text(message)
					.font(.text(.body))
					.foregroundStyle(.textSecondary)
					.multilineTextAlignment(.center)
					.frame(maxWidth: 360)
					.fixedSize(horizontal: false, vertical: true)
			}
			if Actions.self != EmptyView.self {
				HStack(spacing: Spacing.s2) { actions }
					.controlSize(.large)
					.padding(.top, Spacing.s1)
			}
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

	init(titles: [String], symbol: String, message: String? = nil, fullWindow: Bool = false) {
		self.init(titles: titles, symbol: symbol, message: message, fullWindow: fullWindow) { EmptyView() }
	}
}

/// Emoji are drawn, never spoken.
public enum EmojiText {
	public static func spoken(_ text: String) -> String {
		String(text.filter { character in
			!character.unicodeScalars.contains { $0.properties.isEmojiPresentation || ($0.properties.isEmoji && $0.value > 0x238c) }
		}).trimmingCharacters(in: .whitespaces)
	}
}

// MARK: Loading line

/// The line under a spinner once loading runs long: it fades in after
/// `delay-loading-line` and changes every `period-loading-line`. With Reduce
/// Motion the line swaps at once. It pauses while the window is inactive.
public struct LoadingLine: View {
	let pool: [String]
	@State private var line: String?
	@Environment(\.controlActiveState) private var activeState

	public init(pool: [String]) {
		self.pool = pool
	}

	public var body: some View {
		Text(line ?? " ")
			.font(.text(.caption))
			.foregroundStyle(.textSecondary)
			.id(line)
			.motionTransition(.fade)
			.shown(line != nil)
			.accessibilityHidden(true)
			.task(id: activeState == .inactive) {
				guard activeState != .inactive, !pool.isEmpty else { return }
				if line == nil {
					try? await Task.sleep(for: .seconds(Motion.Duration.loadingLineDelay))
				}
				while !Task.isCancelled {
					guard !Task.isCancelled else { return }
					Motion.perform(.fast) { line = pool.filter { $0 != line }.randomElement() ?? pool[0] }
					try? await Task.sleep(for: .seconds(Motion.Duration.loadingLinePeriod))
				}
			}
	}
}

// MARK: More menu

/// The `…` menu that holds a screen's or a row's less common actions, so they
/// stay one click away without taking room. Pass the screen's name in
/// `identifier`, such as `budget.more`. It draws only the symbol; `label` is
/// what VoiceOver and the tooltip say. A menu whose name is its point, such
/// as a register's Filters, passes `showsTitle: true`. In a row of glass
/// buttons on a page, `isGlass: true` draws it in their glass, as the toolbar
/// does for its own `…` menus.
public struct MoreMenu<Content: View>: View {
	let label: String
	let identifier: String
	let showsTitle: Bool
	let isGlass: Bool
	let content: Content

	public init(_ label: String = "More", identifier: String, showsTitle: Bool = false, isGlass: Bool = false, @ViewBuilder content: () -> Content) {
		self.label = label
		self.identifier = identifier
		self.showsTitle = showsTitle
		self.isGlass = isGlass
		self.content = content()
	}

	public var body: some View {
		Group {
			if isGlass {
				Menu {
					content
				} label: {
					GlassMenuLabel(label: label)
				}
				.menuStyle(.button)
				.buttonStyle(.plain)
				.menuIndicator(.hidden)
				.fixedSize()
			} else if showsTitle {
				menu.labelStyle(.titleAndIcon)
			} else {
				menu.labelStyle(.iconOnly).fixedSize()
			}
		}
		.help(label)
		.accessibilityLabel(label)
		.accessibilityIdentifier(identifier)
	}

	private var menu: some View {
		Menu {
			content
		} label: {
			Label(label, systemImage: "ellipsis.circle")
		}
		.menuIndicator(.hidden)
	}
}

/// A `…` menu's symbol in the clear glass capsule of a `.secondary` button, at its
/// height, so it sits level with the glass buttons beside it. A menu's button style
/// doesn't reach its label, so the glass is drawn here.
private struct GlassMenuLabel: View {
	let label: String
	@Environment(\.controlSize) private var controlSize
	@Environment(\.isEnabled) private var isEnabled
	@Environment(\.rendersOffscreen) private var rendersOffscreen

	var body: some View {
		let metrics = InactiveProminent.metrics(controlSize)
		let symbol = Label(label, systemImage: "ellipsis.circle")
			.labelStyle(.iconOnly)
			.foregroundStyle(.textPrimary)
			.opacity(isEnabled ? 1 : 0.45)
			.padding(.horizontal, metrics.padding)
			.frame(minHeight: metrics.height)
			.contentShape(.capsule)
		if rendersOffscreen {
			symbol.background(Color.surfaceControl, in: .capsule)
		} else {
			symbol.glassEffect(.regular.interactive(), in: .capsule)
		}
	}
}

// MARK: Disclosure

/// A collapsed "More Options" block for controls most people never change.
/// It starts closed unless `isExpanded` says otherwise.
public struct MoreOptions<Content: View, Trailing: View>: View {
	let title: String
	let identifier: String
	@Binding var isExpanded: Bool
	let content: Content
	let trailing: Trailing

	/// `trailing` shares the button's row, as a card's own actions do in its footer.
	public init(_ title: String = "More Options", identifier: String, isExpanded: Binding<Bool>, @ViewBuilder content: () -> Content, @ViewBuilder trailing: () -> Trailing) {
		self.title = title
		self.identifier = identifier
		_isExpanded = isExpanded
		self.content = content()
		self.trailing = trailing()
	}

	public var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			HStack(spacing: Spacing.s2) {
				Button {
					Motion.perform(isExpanded ? .leave : .settle) { isExpanded.toggle() }
				} label: {
					HStack(spacing: Spacing.s1) {
						Image(systemName: "chevron.right")
							.imageScale(.small)
							.rotationEffect(.degrees(isExpanded ? 90 : 0))
							.accessibilityHidden(true)
						Text(title)
					}
				}
				.buttonStyle(.ghost)
				.padding(.leading, -Spacing.s2)
				.accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
				.accessibilityIdentifier(identifier)
				if Trailing.self != EmptyView.self {
					Spacer(minLength: Spacing.s2)
					trailing
				}
			}
			if isExpanded {
				content
					.motionTransition(.fade)
			}
		}
	}
}

public extension MoreOptions where Trailing == EmptyView {
	init(_ title: String = "More Options", identifier: String, isExpanded: Binding<Bool>, @ViewBuilder content: () -> Content) {
		self.init(title, identifier: identifier, isExpanded: isExpanded, content: content) { EmptyView() }
	}
}
