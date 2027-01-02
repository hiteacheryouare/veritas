import AppKit
import SwiftUI

/// The widths a takeover dialog comes in (design/system.md §5).
public enum TakeoverSize: Sendable {
	/// 400 wide, hugs its content: confirmations and alerts.
	case confirm
	/// 440 wide: one task with a few fields.
	case small
	/// 560 wide: a task with a list or a preview.
	case medium
	/// 800 × 540: two-pane tools. Shrinks with the window.
	case large
	/// The whole window, for a problem that needs an answer before anything else (`CriticalTakeover`).
	case window

	public var width: CGFloat {
		switch self {
		case .confirm: Size.dialogConfirm
		case .small: Size.dialogSmall
		case .medium: Size.dialogMedium
		case .large: Size.dialogLarge
		case .window: Size.dialogMedium
		}
	}
}

/// Every dialog showing in one window. The window mounts one `TakeoverHost`,
/// so the blur covers the sidebar and the page together; any view can present
/// into it with `.takeover` or `.takeoverConfirm`.
@MainActor @Observable
public final class TakeoverCenter {
	public struct Entry: Identifiable {
		public let id: UUID
		let size: TakeoverSize
		let content: () -> AnyView
		let close: () -> Void
		let onDismiss: (() -> Void)?
		let environment: EnvironmentValues
	}

	public private(set) var entries: [Entry] = []
	@ObservationIgnored private var closeActions: [UUID: () -> Void] = [:]
	@ObservationIgnored private var withUnsavedEdits: Set<UUID> = []
	@ObservationIgnored private var answered: Set<UUID> = []
	@ObservationIgnored private var leaving: [UUID: Leaving] = [:]

	public init() {}

	public var isActive: Bool { !entries.isEmpty }

	func present(_ entry: Entry) {
		if let index = entries.firstIndex(where: { $0.id == entry.id }) {
			entries[index] = entry
		} else {
			entries.append(entry)
		}
	}

	func remove(_ id: UUID) {
		guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
		let entry = entries.remove(at: index)
		closeActions[id] = nil
		withUnsavedEdits.remove(id)
		answered.remove(id)
		_ = leaving.removeValue(forKey: id)?.isAllowed()
		entry.onDismiss?()
	}

	/// Closes the top dialog the way its × does, so a dialog whose close does more still does it.
	public func closeTop() {
		if let top = entries.last { requestClose(top) }
	}

	func requestClose(_ entry: Entry) {
		if let action = closeActions[entry.id] { action() } else { dismiss(entry.id) }
	}

	func leaving(_ id: UUID) -> Leaving {
		if let known = leaving[id] { return known }
		let new = Leaving()
		if entries.contains(where: { $0.id == id }) { leaving[id] = new }
		return new
	}

	/// A dialog that finishes work after it was closed has nothing left to close, and what's showing by then is another's.
	func dismiss(_ id: UUID) {
		guard let entry = entries.first(where: { $0.id == id }), leaving[id]?.isAllowed() != false else { return }
		entry.close()
	}

	func takesAnswer(_ id: UUID) -> Bool {
		!answered.contains(id) && entries.contains { $0.id == id }
	}

	func answer(_ id: UUID) {
		guard answered.insert(id).inserted else { return }
		Task { [weak self] in
			// A confirm its action opened again never left, and has to take an answer again.
			try? await Task.sleep(for: .seconds(1))
			self?.answered.remove(id)
		}
	}

	func setCloseAction(_ action: TakeoverCloseAction?, for id: UUID) {
		closeActions[id] = action?.run
	}

	/// A click outside the card: a form holding edits stays open, anything else closes as its × would.
	func closeFromOutside(_ entry: Entry) {
		if !withUnsavedEdits.contains(entry.id) { requestClose(entry) }
	}

	func setHasUnsavedEdits(_ hasEdits: Bool, for id: UUID) {
		if hasEdits { withUnsavedEdits.insert(id) } else { withUnsavedEdits.remove(id) }
	}

	/// A dialog opened from a dialog replaces it; a confirm stacks over its dialog.
	/// A covered dialog stays mounted, so a dialog it opened keeps its presenter.
	func isShown(_ entry: Entry) -> Bool {
		guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return false }
		let later = entries[(index + 1)...]
		return !later.contains { $0.size != .confirm }
	}
}

// MARK: Leaving

/// What a dialog or a popover asks before it closes. A save that's still being checked is taken back,
/// and one that's writing keeps it open, because closing would look as if it had been undone.
@MainActor
public final class Leaving {
	private var asks: [ObjectIdentifier: () -> Bool] = [:]

	public func ask(_ owner: AnyObject, _ isAllowed: @escaping () -> Bool) { asks[ObjectIdentifier(owner)] = isAllowed }
	public func forget(_ owner: AnyObject) { asks[ObjectIdentifier(owner)] = nil }

	func isAllowed() -> Bool { asks.values.map { $0() }.allSatisfy(\.self) }
}

// MARK: Answering

/// A confirm takes one answer. Its buttons stay on screen while it fades out, so a second
/// Return can still reach them.
struct TakeoverAnswer: Sendable {
	var isTaken: @MainActor @Sendable () -> Bool = { false }
	var take: @MainActor @Sendable () -> Void = {}
}

// MARK: Dismissing

public struct TakeoverDismissAction: Sendable {
	let action: @MainActor @Sendable () -> Void

	@MainActor public func callAsFunction() {
		action()
	}
}

public extension EnvironmentValues {
	/// Closes the takeover this view sits in. Replaces `\.dismiss`, which only knows about system sheets.
	@Entry var dismissTakeover = TakeoverDismissAction {}
	@Entry var leaving: Leaving?
	/// A line over a dialog's footer, which stays in view while the body scrolls.
	@Entry var takeoverNote: AnyView?
	/// The tallest a dialog's card may be in this window.
	@Entry internal var takeoverMaxHeight: CGFloat = .infinity
	/// Whether a dialog's body takes all the height its title and footer leave, for a card that doesn't hug.
	@Entry internal var takeoverFillsHeight = false
	@Entry internal var isSecondaryConfirmAction = false
	@Entry internal var takeoverAnswer = TakeoverAnswer()
}

private struct UnsavedEditsKey: PreferenceKey {
	static let defaultValue = false
	static func reduce(value: inout Bool, nextValue: () -> Bool) {
		value = value || nextValue()
	}
}

/// What a dialog runs when it's closed from outside, when that's more than a plain close.
struct TakeoverCloseAction: Equatable {
	let id: UUID
	let run: () -> Void

	static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

private struct CloseActionKey: PreferenceKey {
	static var defaultValue: TakeoverCloseAction? { nil }
	static func reduce(value: inout TakeoverCloseAction?, nextValue: () -> TakeoverCloseAction?) {
		value = value ?? nextValue()
	}
}

extension View {
	func takeoverCloseAction(_ action: TakeoverCloseAction?) -> some View {
		preference(key: CloseActionKey.self, value: action)
	}
}

/// The window-wide values a dialog has to follow while it's up. The dialog draws
/// with its presenter's environment, so the presenter hands over a fresh copy
/// whenever one of these changes.
private struct WindowTraits: Equatable {
	let colorScheme: ColorScheme
	let appearsActive: Bool
	let controlActiveState: ControlActiveState
	let reduceMotion: Bool
	let reduceTransparency: Bool
	let differentiateWithoutColor: Bool
	let contrast: ColorSchemeContrast
	let displayScale: CGFloat
	let accent: AccentChoice

	@MainActor init(_ environment: EnvironmentValues) {
		colorScheme = environment.colorScheme
		appearsActive = environment.appearsActive
		controlActiveState = environment.controlActiveState
		reduceMotion = environment.accessibilityReduceMotion
		reduceTransparency = environment.accessibilityReduceTransparency
		differentiateWithoutColor = environment.accessibilityDifferentiateWithoutColor
		contrast = environment.colorSchemeContrast
		displayScale = environment.displayScale
		accent = AccentSelection.shared.choice
	}
}

public extension View {
	/// A confirm action that isn't the one the confirm is for: drawn secondary, still closing the confirm.
	func confirmSecondary() -> some View {
		environment(\.isSecondaryConfirmAction, true)
	}

	/// While true, a click on the scrim doesn't close the dialog, so a stray click can't lose a form.
	func takeoverHasUnsavedEdits(_ hasEdits: Bool) -> some View {
		preference(key: UnsavedEditsKey.self, value: hasEdits)
	}
}

// MARK: Presenting

public extension View {
	/// Shows `content` as a takeover dialog while `isPresented` is true. Replaces `.sheet`.
	func takeover<Content: View>(isPresented: Binding<Bool>, size: TakeoverSize = .small, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> Content) -> some View {
		modifier(TakeoverPresentation(isPresented: isPresented, size: size, onDismiss: onDismiss, snapshot: { () }, build: { _ in content() }))
	}

	/// Shows a takeover dialog for `item` while it isn't nil. Replaces `.sheet(item:)`.
	func takeover<Item: Identifiable, Content: View>(item: Binding<Item?>, size: TakeoverSize = .small, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping (Item) -> Content) -> some View {
		modifier(TakeoverItemPresentation(item: item, size: size, onDismiss: onDismiss, build: content))
	}

	/// A confirmation or an alert as a takeover confirm (design/components.md). Replaces
	/// `.alert` and `.confirmationDialog`. `actions` are the confirming buttons: a
	/// `role: .destructive` button draws as `destructiveProminent`, any other as `primary`;
	/// mark the others `.confirmSecondary()` so the confirm keeps one. The last action takes Return. Cancel comes first and is added for you; pass
	/// `cancelTitle: nil` for an alert whose only way out is one of `actions`.
	/// `cancelTakesReturn` is for an irreversible destructive confirm.
	func takeoverConfirm<Actions: View>(
		_ title: String,
		isPresented: Binding<Bool>,
		message: String? = nil,
		cancelTitle: String? = "Cancel",
		cancelTakesReturn: Bool = false,
		onCancel: (() -> Void)? = nil,
		@ViewBuilder actions: @escaping () -> Actions
	) -> some View {
		takeover(isPresented: isPresented, size: .confirm) {
			TakeoverConfirm(title: title, message: message, cancelTitle: cancelTitle, cancelTakesReturn: cancelTakesReturn, onCancel: onCancel, actions: actions)
		}
	}

	/// The same for a value, like `.alert(_:isPresented:presenting:)`. `ignoresOpeningPress` is for one that
	/// opens again with new figures, which the press that answered the last one mustn't answer too.
	func takeoverConfirm<Item, Actions: View>(
		item: Binding<Item?>,
		title: @escaping (Item) -> String,
		message: @escaping (Item) -> String? = { _ in nil },
		cancelTitle: String? = "Cancel",
		cancelTakesReturn: Bool = false,
		ignoresOpeningPress: Bool = false,
		option: @escaping (Item) -> ConfirmOption? = { _ in nil },
		@ViewBuilder actions: @escaping (Item) -> Actions
	) -> some View {
		let isPresented = Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
		return modifier(TakeoverPresentation(isPresented: isPresented, size: .confirm, onDismiss: nil, snapshot: { item.wrappedValue }) { captured in
			let value = item.wrappedValue ?? captured
			TakeoverConfirm(title: title(value), message: message(value), option: option(value), cancelTitle: cancelTitle, cancelTakesReturn: cancelTakesReturn, ignoresOpeningPress: ignoresOpeningPress, onCancel: nil) { actions(value) }
		})
	}
}

/// `snapshot` is taken when the dialog opens, so its last frame still draws while it fades out.
private struct TakeoverPresentation<Snapshot, Body: View>: ViewModifier {
	@Binding var isPresented: Bool
	let size: TakeoverSize
	let onDismiss: (() -> Void)?
	let snapshot: () -> Snapshot?
	@ViewBuilder let build: (Snapshot) -> Body
	@Environment(TakeoverCenter.self) private var center: TakeoverCenter?
	@Environment(\.self) private var environment
	@State private var id = UUID()

	func body(content: Content) -> some View {
		content
			.onChange(of: isPresented, initial: true) { _, shown in
				if shown {
					// One opened again while the last still fades out is a new dialog, not that one with what it held.
					id = UUID()
					present()
				} else {
					center?.remove(id)
				}
			}
			.onChange(of: WindowTraits(environment)) {
				if isPresented { present() }
			}
			.onDisappear { center?.remove(id) }
	}

	private func present() {
		guard let center else { return }
		guard let captured = snapshot() else {
			center.remove(id)
			return
		}
		let binding = $isPresented
		let build = build
		center.present(.init(id: id, size: size, content: { AnyView(build(captured)) }, close: { binding.wrappedValue = false }, onDismiss: onDismiss, environment: environment))
	}
}

private struct TakeoverItemPresentation<Item: Identifiable, Body: View>: ViewModifier {
	@Binding var item: Item?
	let size: TakeoverSize
	let onDismiss: (() -> Void)?
	let build: (Item) -> Body
	@Environment(TakeoverCenter.self) private var center: TakeoverCenter?
	@Environment(\.self) private var environment
	@State private var id = UUID()

	func body(content: Content) -> some View {
		content
			.onChange(of: item?.id, initial: true) { old, new in
				if old != nil, old != new {
					center?.remove(id)
					id = UUID()
				}
				present()
			}
			.onChange(of: WindowTraits(environment)) {
				if item != nil { present() }
			}
			.onDisappear { center?.remove(id) }
	}

	private func present() {
		guard let center else { return }
		guard let current = item else {
			center.remove(id)
			return
		}
		let binding = $item
		let build = build
		center.present(.init(id: id, size: size, content: { AnyView(build(binding.wrappedValue ?? current)) }, close: { binding.wrappedValue = nil }, onDismiss: onDismiss, environment: environment))
	}
}

// MARK: Host

/// Mounted once per window around everything the window shows. While a dialog is
/// up, the content behind blurs, darkens, ignores input and is hidden from VoiceOver.
public struct TakeoverHost<Content: View>: View {
	let center: TakeoverCenter
	let bottomRoom: CGFloat
	let content: Content
	@State private var height: CGFloat = .infinity
	@Environment(\.accessibilityReduceTransparency) private var reduceTransparency

	/// `bottomRoom` is what the working strip takes at the bottom of the window, which no dialog reaches into.
	public init(center: TakeoverCenter, bottomRoom: CGFloat = 0, @ViewBuilder content: () -> Content) {
		self.center = center
		self.bottomRoom = bottomRoom
		self.content = content()
	}

	public var body: some View {
		ZStack {
			content
				.disabled(center.isActive)
				.accessibilityHidden(center.isActive)
				.blur(radius: center.isActive && !reduceTransparency ? Blur.scrim : 0)
				.motion(.overlay, value: center.isActive)
			ForEach(center.entries) { entry in
				let isShown = center.isShown(entry)
				TakeoverLayer(entry: entry, center: center, isTop: entry.id == center.entries.last?.id)
					.opacity(isShown ? 1 : 0)
					.allowsHitTesting(isShown)
					.accessibilityHidden(!isShown)
					.zIndex(Double(center.entries.firstIndex { $0.id == entry.id } ?? 0) + 1)
			}
		}
		.environment(\.takeoverMaxHeight, height - 2 * (Spacing.s5 + bottomRoom))
		.motion(.settle, value: bottomRoom)
		.environment(center)
		.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
		.motion(.overlay, value: center.entries.map(\.id))
	}
}

private struct TakeoverLayer: View {
	let entry: TakeoverCenter.Entry
	let center: TakeoverCenter
	let isTop: Bool
	@Environment(\.takeoverMaxHeight) private var maxHeight
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceTransparency) private var reduceTransparency

	var body: some View {
		if entry.size == .window {
			entry.content()
				.veritasRootTint()
				.environment(\.self, environment)
				.frame(maxWidth: .infinity, maxHeight: .infinity)
				.background { Color.surfaceWindow.ignoresSafeArea() }
				.focusSection()
				.accessibilityAddTraits(.isModal)
				.accessibilityElement(children: .contain)
				.motionTransition(.scrim)
		} else {
			overScrim
		}
	}

	private var overScrim: some View {
		ZStack {
			Rectangle()
				.fill(reduceTransparency ? Color.surfaceScrimOpaque : Color.surfaceScrim)
				.contentShape(.rect)
				.onTapGesture { center.closeFromOutside(entry) }
				.motionTransition(.scrim)
				.accessibilityHidden(true)
			card
				.motionTransition(.dialog)
		}
	}

	/// The dialog is drawn at the window root, so it gets the environment of the view that
	/// presented it, except the window's color scheme: a brand surface that forces dark
	/// mustn't turn the dialog's text light on a light card. The card sets the root tint
	/// and toggle style inside that copy, so a dialog has them whoever presented it.
	private var environment: EnvironmentValues {
		var values = entry.environment
		let (center, id) = (center, entry.id)
		values.colorScheme = colorScheme
		values.dismissTakeover = TakeoverDismissAction { center.dismiss(id) }
		values.leaving = center.leaving(id)
		values.takeoverNote = nil
		values.takeoverAnswer = TakeoverAnswer(isTaken: { !center.takesAnswer(id) }, take: { center.answer(id) })
		values.isEnabled = isTop
		values.takeoverMaxHeight = height ?? maxHeight
		values.takeoverFillsHeight = entry.size == .large
		return values
	}

	private var height: CGFloat? {
		entry.size == .large ? min(Size.dialogLargeHeight, maxHeight) : nil
	}

	private var card: some View {
		entry.content()
			.veritasRootTint()
			.environment(\.self, environment)
			.onPreferenceChange(UnsavedEditsKey.self) { center.setHasUnsavedEdits($0, for: entry.id) }
			.onPreferenceChange(CloseActionKey.self) { center.setCloseAction($0, for: entry.id) }
			.frame(width: entry.size.width)
			.frame(height: height)
			.fixedSize(horizontal: false, vertical: entry.size != .large)
			.background(.surfaceRaised, in: .rect(cornerRadius: Radius.dialog))
			.clipShape(.rect(cornerRadius: Radius.dialog))
			.overlay { RaisedEdge(cornerRadius: Radius.dialog) }
			.shadow(.dialog)
			.focusSection()
			.accessibilityAddTraits(.isModal)
			.accessibilityElement(children: .contain)
	}
}

/// The hairline around a solid card that floats over content: a dialog, the undo toast.
struct RaisedEdge: View {
	let cornerRadius: CGFloat
	@Environment(\.colorSchemeContrast) private var contrast

	var body: some View {
		RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
			.strokeBorder(contrast == .increased ? Color.textTertiary : Color.edgeGrouped)
	}
}

// MARK: Dialog anatomy

/// A titled dialog: a 56 pt title row with ×, a body padded `space-5` that
/// scrolls when it is taller than the window allows, and a 64 pt footer with the
/// buttons trailing. Esc and × close it; Return is whichever footer button takes `.defaultAction`.
/// With a `tone` the title sits on the tone's band with its symbol, and can take two lines.
public struct TakeoverDialog<Content: View, Footer: View>: View {
	let title: String
	let tone: TakeoverTone?
	let scrolls: Bool
	let scrollsWithKeys: Bool
	let onClose: (() -> Void)?
	let content: Content
	let footer: Footer
	@Environment(\.dismissTakeover) private var dismiss
	@Environment(\.takeoverMaxHeight) private var maxHeight
	@Environment(\.takeoverFillsHeight) private var fillsHeight
	@Environment(\.takeoverNote) private var note
	@Environment(\.rendersOffscreen) private var rendersOffscreen
	@Environment(\.colorSchemeContrast) private var contrast
	@State private var bandHeight: CGFloat = 0
	@State private var bodyHeight: CGFloat?
	@State private var isOverflowing = false
	@State private var titleRowHeight = Self.titleHeight
	@State private var noteHeight: CGFloat = 0
	@State private var closeID = UUID()
	@State private var revealed: [Revealed] = []
	@State private var lastRevealed: String?
	@State private var position = ScrollPosition()
	@State private var typing = DialogTyping()
	@State private var reach = DialogReach()

	static var titleHeight: CGFloat { 56 }
	static var footerHeight: CGFloat { 64 }

	/// `scrolls: false` for a body that scrolls on its own (a list or a table) or lays out two panes.
	/// `scrollsWithKeys` for a long list with nothing in it to focus: the arrows and Page Up and Page Down scroll it, and its scroll bar shows as it opens.
	/// `onClose` runs instead of a plain close when × or Esc is used, for a dialog whose Cancel does more.
	public init(_ title: String, tone: TakeoverTone? = nil, scrolls: Bool = true, scrollsWithKeys: Bool = false, onClose: (() -> Void)? = nil, @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
		self.title = title
		self.tone = tone
		self.scrolls = scrolls
		self.scrollsWithKeys = scrollsWithKeys
		self.onClose = onClose
		self.content = content()
		self.footer = footer()
	}

	public var body: some View {
		VStack(spacing: 0) {
			if let tone { band(tone) } else { titleRow }
			if scrolls && !rendersOffscreen {
				scrollingBody
			} else {
				content
					.padding(Spacing.s5)
					.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
			}
			VStack(spacing: 0) {
				if let note {
					note
						.frame(maxWidth: .infinity, alignment: .leading)
						.padding(.horizontal, Spacing.s5)
						.padding(.top, Spacing.s3)
						.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { noteHeight = $0 }
				}
				if Footer.self != EmptyView.self {
					footerRow
				}
			}
			.overlay(alignment: .top) {
				Rectangle()
					.fill(Color.separator)
					.frame(height: 1)
					.opacity(isOverflowing && Footer.self != EmptyView.self ? 1 : 0)
			}
		}
		.modifier(ScrollsWithKeys(isOn: scrollsWithKeys, position: $position, reach: reach))
		.takeoverCloseAction(onClose.map { TakeoverCloseAction(id: closeID, run: $0) })
	}

	private var titleRow: some View {
		HStack(spacing: Spacing.s3) {
			Text(title)
				.font(.text(.title, weight: .semibold))
				.foregroundStyle(.textPrimary)
				.lineLimit(2)
				.fixedSize(horizontal: false, vertical: true)
				.padding(.vertical, Spacing.s2)
				.accessibilityAddTraits(.isHeader)
			Spacer(minLength: 0)
			closeButton
		}
		.padding(.leading, Spacing.s5)
		.padding(.trailing, Spacing.s4)
		.padding(.vertical, Spacing.s2)
		.frame(minHeight: Self.titleHeight)
		.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { titleRowHeight = $0 }
	}

	private func band(_ tone: TakeoverTone) -> some View {
		HStack(alignment: .firstTextBaseline, spacing: Spacing.s3) {
			Image(systemName: tone.symbol)
				.font(.text(.title, weight: .medium))
				.foregroundStyle(Color.tone(tone.tone, contrast == .increased ? .inkStrong : .ink))
				.accessibilityHidden(true)
			Text(title)
				.font(.text(.title, weight: .semibold))
				.foregroundStyle(.textPrimary)
				.fixedSize(horizontal: false, vertical: true)
				.accessibilityLabel("\(tone.spoken): \(title)")
				.accessibilityAddTraits(.isHeader)
			Spacer(minLength: 0)
			closeButton
		}
		.padding(.leading, Spacing.s5)
		.padding(.trailing, Spacing.s4)
		.padding(.vertical, Spacing.s4)
		.background { Rectangle().fill(Color.tone(tone.tone, .wash)) }
		.overlay(alignment: .bottom) {
			Rectangle()
				.fill(Color.tone(tone.tone, .edge))
				.frame(height: 1)
		}
		.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bandHeight = $0 }
	}

	private var closeButton: some View {
		Button {
			if let onClose { onClose() } else { dismiss() }
		} label: {
			Image(systemName: "xmark")
				.imageScale(.medium)
		}
		.buttonStyle(.icon)
		.keyboardShortcut(.cancelAction)
		.help("Close (Esc)")
		.accessibilityLabel("Close")
		.accessibilityIdentifier("takeover.close")
	}

	private var scrollingBody: some View {
		let chrome = (tone == nil ? titleRowHeight : bandHeight) + (Footer.self == EmptyView.self ? 0 : Self.footerHeight) + (note == nil ? 0 : noteHeight)
		let available: CGFloat? = maxHeight.isFinite ? max(maxHeight - chrome, 0) : nil
		return ScrollViewReader { scroller in
			ScrollView {
				content
					.padding(Spacing.s5)
					.frame(maxWidth: .infinity, alignment: .topLeading)
					.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bodyHeight = $0 }
					.coordinateSpace(.named(DialogReveal.space))
					.background { DialogTypingProbe(typing: typing) }
			}
			.scrollPosition($position)
			.onPreferenceChange(RevealedKey.self) { [$revealed] in $revealed.wrappedValue = $0 }
			.onChange(of: revealed.map(\.id)) { old, new in
				guard let first = new.first(where: { !old.contains($0) }) else { return }
				lastRevealed = first
				Task { Motion.perform(.fast) { reveal(first, with: scroller) } }
			}
			// The line over the footer takes its room from the body, which can hide what it's about.
			.onScrollGeometryChange(for: CGFloat.self, of: \.containerSize.height) { before, now in
				guard note != nil, now < before, let lastRevealed, revealed.contains(where: { $0.id == lastRevealed }) else { return }
				Task { Motion.perform(.fast) { reveal(lastRevealed, with: scroller) } }
			}
		}
		.scrollBounceBehavior(.basedOnSize)
		.scrollIndicatorsFlash(onAppear: scrollsWithKeys)
		.onScrollGeometryChange(for: CGRect.self, of: \.visibleRect) { _, visible in reach.visible = visible }
		.onScrollGeometryChange(for: CGFloat.self, of: \.contentSize.height) { _, height in reach.height = height }
		.onScrollGeometryChange(for: Bool.self) { geometry in
			geometry.contentSize.height > geometry.containerSize.height + 1
				&& geometry.contentOffset.y + geometry.containerSize.height < geometry.contentSize.height - 1
		} action: { _, overflowing in
			isOverflowing = overflowing
		}
		.frame(height: fillsHeight ? available : bodyHeight.map { height in available.map { min(height, $0) } ?? height } ?? available)
	}

	private func reveal(_ id: String, with scroller: ScrollViewProxy) {
		guard let warning = revealed.first(where: { $0.id == id })?.frame, let (field, visible) = typing.place() else {
			scroller.scrollTo(id)
			return
		}
		position.scrollTo(y: DialogReveal.offset(of: warning, from: visible, keeping: field))
	}

	private var footerRow: some View {
		HStack(spacing: Spacing.s3) {
			footer
		}
		.frame(maxWidth: .infinity, alignment: .trailing)
		.controlSize(.large)
		.padding(.horizontal, Spacing.s5)
		.frame(height: Self.footerHeight)
	}
}

/// How far a dialog's body reaches, for the keys that scroll it.
@MainActor
private final class DialogReach {
	var visible = CGRect.zero
	var height: CGFloat = 0
}

private struct ScrollsWithKeys: ViewModifier {
	let isOn: Bool
	@Binding var position: ScrollPosition
	let reach: DialogReach
	@FocusState private var hasKeys: Bool

	func body(content: Content) -> some View {
		if isOn {
			content
				.focusable()
				.focusEffectDisabled()
				.focused($hasKeys)
				.onAppear { Task { hasKeys = true } }
				.onKeyPress(keys: [.upArrow, .downArrow, .pageUp, .pageDown, .home, .end], action: scroll)
		} else {
			content
		}
	}

	private func scroll(_ press: KeyPress) -> KeyPress.Result {
		guard press.modifiers.isDisjoint(with: [.command, .option, .control, .shift]) else { return .ignored }
		let top = reach.visible.minY, page = max(Size.row, reach.visible.height - Size.row)
		let end = max(0, reach.height - reach.visible.height)
		let next = switch press.key {
		case .upArrow: top - Size.row
		case .downArrow: top + Size.row
		case .pageUp: top - page
		case .pageDown: top + page
		case .home: 0.0
		default: end
		}
		position.scrollTo(y: min(max(0, next), end))
		return .handled
	}
}

private struct Revealed: Equatable, Sendable {
	let id: String
	/// Where it is in the dialog's body.
	let frame: CGRect
}

private struct RevealedKey: PreferenceKey {
	static let defaultValue: [Revealed] = []
	static func reduce(value: inout [Revealed], nextValue: () -> [Revealed]) {
		value += nextValue()
	}
}

public extension View {
	/// For a warning or a refusal in a dialog, which can be below what a small window shows. The dialog
	/// scrolls to it when it first appears, and not again when its words change. Of two at once it shows the first.
	/// While someone types, the dialog goes only as far as leaves their field in view.
	func revealsInDialog(_ id: String) -> some View {
		self.id(id).background {
			GeometryReader { proxy in
				Color.clear.preference(key: RevealedKey.self, value: [Revealed(id: id, frame: proxy.frame(in: .named(DialogReveal.space)))])
			}
		}
	}
}

enum DialogReveal {
	static let space = "takeover.body"

	/// The least scrolling that shows `warning` clear of the footer, stopped where it would take `field` out of view.
	static func offset(of warning: CGRect, from visible: CGRect, keeping field: CGRect?) -> CGFloat {
		let end = warning.maxY + Spacing.s3
		var top = visible.minY
		if end > visible.maxY { top = min(end - visible.height, warning.minY) }
		if warning.minY < top { top = warning.minY }
		guard let field else { return top }
		return min(max(top, field.maxY - visible.height), field.minY)
	}
}

/// The field being typed in inside a dialog's body. A field that only has the keys isn't one: AppKit says
/// editing begins with the first character.
@MainActor
private final class DialogTyping {
	weak var body: NSView?
	private weak var editor: NSText?

	func began(in editor: NSText?) {
		if editor?.window === body?.window { self.editor = editor }
	}

	func ended(in editor: NSText?) {
		if editor === self.editor { self.editor = nil }
	}

	/// The row of the field being typed in, if there is one, and what the dialog shows, both in the body's own coordinates.
	func place() -> (field: CGRect?, visible: CGRect)? {
		guard let body, let scroll = body.enclosingScrollView else { return nil }
		let visible = scroll.contentView.convert(scroll.contentView.bounds, to: body)
		guard let editor else { return (nil, visible) }
		let field = editor.delegate as? NSView ?? editor
		guard field.isDescendant(of: scroll) else { return (nil, visible) }
		return (field.convert(field.bounds, to: body).insetBy(dx: 0, dy: -Spacing.s3), visible)
	}
}

private struct DialogTypingProbe: NSViewRepresentable {
	let typing: DialogTyping

	func makeNSView(context: Context) -> NSView {
		let view = Probe()
		typing.body = view
		let center = NotificationCenter.default
		center.addObserver(view, selector: #selector(Probe.began), name: NSText.didBeginEditingNotification, object: nil)
		center.addObserver(view, selector: #selector(Probe.ended), name: NSText.didEndEditingNotification, object: nil)
		view.typing = typing
		return view
	}

	func updateNSView(_ view: NSView, context: Context) {}

	final class Probe: NSView {
		var typing: DialogTyping?
		override var isFlipped: Bool { true }
		override func hitTest(_ point: NSPoint) -> NSView? { nil }

		@objc func began(_ note: Notification) { typing?.began(in: note.object as? NSText) }
		@objc func ended(_ note: Notification) { typing?.ended(in: note.object as? NSText) }
	}
}

public extension TakeoverDialog where Footer == EmptyView {
	init(_ title: String, scrolls: Bool = true, onClose: (() -> Void)? = nil, @ViewBuilder content: () -> Content) {
		self.init(title, scrolls: scrolls, onClose: onClose, content: content) { EmptyView() }
	}
}

/// The tones a dialog can take (design/components.md, Tone): what it asks can
/// have a consequence, or something went wrong.
public enum TakeoverTone: Sendable {
	case warning
	case danger

	var tone: Tone {
		switch self {
		case .warning: .warning
		case .danger: .danger
		}
	}

	var symbol: String {
		switch self {
		case .warning: "exclamationmark.triangle.fill"
		case .danger: "xmark.octagon.fill"
		}
	}

	var spoken: String {
		switch self {
		case .warning: "Warning"
		case .danger: "Error"
		}
	}
}

/// A consequence to weigh on its own in a toned dialog. Three at most.
public struct TakeoverFact: View {
	let text: String
	let symbol: String

	public init(_ text: String, symbol: String) {
		self.text = text
		self.symbol = symbol
	}

	public var body: some View {
		HStack(alignment: .firstTextBaseline, spacing: Spacing.s3) {
			Image(systemName: symbol)
				.font(.text(.heading))
				.foregroundStyle(.textSecondary)
				.frame(width: Size.symbol)
				.accessibilityHidden(true)
			Text(text)
				.font(.text(.body))
				.foregroundStyle(.textPrimary)
				.fixedSize(horizontal: false, vertical: true)
		}
		.accessibilityElement(children: .combine)
	}
}

/// The one switch a confirm can have, above its buttons, for a choice the message is about.
public struct ConfirmOption {
	let title: String
	let isOn: Binding<Bool>
	/// What the message says the other way round. The card is sized for the
	/// taller one, so flipping the switch never moves the buttons.
	let otherMessage: String?
	let identifier: String

	public init(_ title: String, isOn: Binding<Bool>, otherMessage: String? = nil, identifier: String) {
		self.title = title
		self.isOn = isOn
		self.otherMessage = otherMessage
		self.identifier = identifier
	}
}

/// The confirm variant: no title row and no ×. The title asks the question,
/// one sentence says what happens, then Cancel and the confirming buttons.
struct TakeoverConfirm<Actions: View>: View {
	let title: String
	let message: String?
	var option: ConfirmOption?
	let cancelTitle: String?
	let cancelTakesReturn: Bool
	var ignoresOpeningPress = false
	let onCancel: (() -> Void)?
	@ViewBuilder let actions: () -> Actions
	@State private var opening = OpeningPress()
	@Environment(\.dismissTakeover) private var dismiss
	@Environment(\.takeoverAnswer) private var answer
	@Environment(\.takeoverMaxHeight) private var maxHeight
	@State private var closeID = UUID()
	@State private var titleHeight: CGFloat = 0
	@State private var messageHeight: CGFloat = 0
	@State private var actionsHeight: CGFloat = 0
	@State private var optionHeight: CGFloat = 0

	private var actionAnswer: TakeoverAnswer {
		guard ignoresOpeningPress else { return answer }
		let (answer, opening) = (answer, $opening)
		return TakeoverAnswer(isTaken: { answer.isTaken() || opening.wrappedValue.isStillArriving() }, take: answer.take)
	}

	private var messageRoom: CGFloat {
		let optionRoom = option == nil ? 0 : optionHeight + Spacing.s3
		return max(maxHeight - titleHeight - actionsHeight - optionRoom - 2 * Spacing.s3 - 2 * Spacing.s5, 0)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			Text(title)
				.font(.text(.title, weight: .semibold))
				.foregroundStyle(.textPrimary)
				.fixedSize(horizontal: false, vertical: true)
				.accessibilityAddTraits(.isHeader)
				.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { titleHeight = $0 }
			if let message {
				if messageHeight > messageRoom {
					ScrollView { messageText(message).padding(.trailing, Spacing.s5) }
						.scrollIndicatorsFlash(onAppear: true)
						.frame(height: messageRoom)
						.padding(.trailing, -Spacing.s5)
						.overlay(alignment: .bottom) {
							Rectangle().fill(Color.separator).frame(height: 1)
						}
				} else {
					messageText(message)
				}
			}
			if let option {
				Toggle(option.title, isOn: option.isOn)
					.toggleStyle(.switch)
					.veritasToggle()
					.font(.text(.body))
					.foregroundStyle(.textPrimary)
					.frame(maxWidth: .infinity, alignment: .leading)
					.padding(.top, Spacing.s3)
					.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { optionHeight = $0 }
					.accessibilityIdentifier(option.identifier)
			}
			HStack(spacing: Spacing.s3) {
				Spacer(minLength: 0)
				if let cancelTitle {
					cancelButton(cancelTitle)
				}
				Group(subviews: actions()) { subviews in
					ForEach(subviews) { action in
						if !cancelTakesReturn, action.id == subviews.last?.id {
							action.keyboardShortcut(.defaultAction)
						} else {
							action
						}
					}
				}
				.buttonStyle(ConfirmActionStyle())
				.environment(\.takeoverAnswer, actionAnswer)
			}
			.controlSize(.large)
			.padding(.top, Spacing.s3)
			.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { actionsHeight = $0 }
		}
		.padding(Spacing.s5)
		.frame(maxWidth: .infinity, alignment: .leading)
		.background {
			if cancelTakesReturn || cancelTitle == nil {
				Button("Cancel") { cancel() }
					.keyboardShortcut(.cancelAction)
					.opacity(0)
					.accessibilityHidden(true)
			}
		}
		.onAppear { opening.shown() }
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("takeover.confirm")
		.takeoverCloseAction(onCancel == nil ? nil : TakeoverCloseAction(id: closeID) { cancel() })
	}

	private func messageText(_ message: String) -> some View {
		ZStack(alignment: .topLeading) {
			if let other = option?.otherMessage { Text(other).hidden() }
			Text(message)
		}
		.font(.text(.body))
		.foregroundStyle(.textSecondary)
		.fixedSize(horizontal: false, vertical: true)
		.frame(maxWidth: .infinity, alignment: .leading)
		.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { messageHeight = $0 }
	}

	@ViewBuilder private func cancelButton(_ title: String) -> some View {
		let button = Button(title, role: .cancel) { cancel() }
			.buttonStyle(.secondary)
			.accessibilityIdentifier("takeover.cancel")
		if cancelTakesReturn {
			button.keyboardShortcut(.defaultAction)
		} else {
			button.keyboardShortcut(.cancelAction)
		}
	}

	private func cancel() {
		guard !answer.isTaken() else { return }
		answer.take()
		onCancel?()
		dismiss()
	}
}

/// A confirm's action, which closes the confirm once it runs. The style closes
/// it too after a click, but an accessibility press, as VoiceOver makes, runs
/// only the button's own action and skips the style.
public struct ConfirmButton: View {
	let title: String
	let role: ButtonRole?
	let action: () -> Void
	private var finishes: (@MainActor () async -> Void)?
	@State private var isWorking = false
	@Environment(\.dismissTakeover) private var dismiss
	@Environment(\.takeoverAnswer) private var answer

	public init(_ title: String, role: ButtonRole? = nil, action: @escaping () -> Void = {}) {
		self.title = title
		self.role = role
		self.action = action
	}

	public init(_ title: String, role: ButtonRole? = nil, waitingFor work: @escaping @MainActor () async -> Void) {
		self.init(title, role: role)
		finishes = work
	}

	public var body: some View {
		if let finishes {
			BusyButton(title, role: role, isBusy: isWorking) {
				guard !answer.isTaken() else { return }
				answer.take()
				isWorking = true
				Task {
					await finishes()
					dismiss()
				}
			}
			.buttonStyle(VeritasButtonStyle(role == .destructive ? .destructiveProminent : .primary))
		} else {
			immediate
		}
	}

	private var immediate: some View {
		Button(title, role: role) {
			guard !answer.isTaken() else { return }
			answer.take()
			action()
			dismiss()
		}
	}
}

/// Confirm buttons styled by their role, so an alert's actions migrate as they
/// are, and closing the confirm once they run, as a system alert does.
/// An action marked `confirmSecondary()` draws as secondary, so a confirm keeps one primary.
private struct ConfirmActionStyle: PrimitiveButtonStyle {
	func makeBody(configuration: Configuration) -> some View {
		ConfirmActionButton(configuration: configuration)
	}
}

private struct ConfirmActionButton: View {
	let configuration: PrimitiveButtonStyleConfiguration
	@Environment(\.dismissTakeover) private var dismiss
	@Environment(\.takeoverAnswer) private var answer
	@Environment(\.isSecondaryConfirmAction) private var isSecondary

	var body: some View {
		let kind: VeritasButtonStyle.Kind = switch (configuration.role, isSecondary) {
		case (.cancel?, _): .secondary
		case (.destructive?, false): .destructiveProminent
		case (.destructive?, true): .destructive
		case (_, false): .primary
		case (_, true): .secondary
		}
		Button(role: configuration.role) {
			guard !answer.isTaken() else { return }
			configuration.trigger()
			answer.take()
			dismiss()
		} label: {
			configuration.label
		}
		.buttonStyle(VeritasButtonStyle(kind))
	}
}
