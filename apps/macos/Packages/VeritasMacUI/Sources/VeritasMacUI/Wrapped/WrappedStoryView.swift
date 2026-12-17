import SwiftUI
import VeritasDesign
import VeritasKit

/// One year's Wrapped as a full-screen story (design/wrapped-story.md): a
/// moment per screen, advanced by a click, the arrows or Space, left with Esc.
/// It fills the window over the sidebar and the page.
struct WrappedStoryView: View {
	let workspace: WorkspaceModel
	@State private var model: WrappedModel
	@State private var shareCard: WrappedShareCard?
	@State private var isChoosingPDF = false
	@State private var isGoingBack = false
	/// Moments already seen this session show complete; a first view arrives in order.
	@State private var seen: Set<String> = []
	@FocusState private var hasKeyFocus: Bool

	init(workspace: WorkspaceModel, year: Int32) {
		self.workspace = workspace
		_model = State(initialValue: WrappedModel(workspace: workspace, year: year))
	}

	private var theme: WrappedTheme { .of(model.moment?.kind ?? .opening) }

	var body: some View {
		ZStack {
			theme.background.ignoresSafeArea()
			if let moment = model.moment {
				GeometryReader { proxy in
					WrappedMomentView(moment: moment, style: .story)
						.environment(\.wrappedEntrance, !seen.contains(moment.id))
						.onAppear { seen.insert(moment.id) }
						.contentShape(Rectangle())
						.gesture(SpatialTapGesture().onEnded { tap in
							step(tap.location.x < proxy.size.width * 0.3 ? -1 : 1)
						})
				}
				.id(moment.id)
				.motionTransition(isGoingBack ? .turnBack : .turnForward)
			} else {
				ScreenState(kind: .loading)
			}
		}
		.overlay(alignment: .top) { topBar }
		.overlay(alignment: .bottomTrailing) { stepper }
		.focusable()
		.focusEffectDisabled()
		.focused($hasKeyFocus)
		.restoresKeyFocus($hasKeyFocus)
		.defaultFocus($hasKeyFocus, true)
		.onAppear { Task { @MainActor in hasKeyFocus = true } }
		.onKeyPress(keys: [.leftArrow, .rightArrow, .space, .escape, .home, .end]) { press in
			switch press.key {
			case .escape: close()
			case .leftArrow: step(-1)
			case .rightArrow: step(1)
			case .space: step(press.modifiers.contains(.shift) ? -1 : 1)
			case .home: turn(to: 0)
			default: turn(to: model.moments.count - 1)
			}
			return .handled
		}
		.onExitCommand { close() }
		.onChange(of: model.isFinished) { _, finished in
			if finished { close() }
		}
		.onChange(of: model.moment?.id) {
			if let announcement = model.announcement { AccessibilityNotification.Announcement(announcement).post() }
		}
		.onChange(of: shareCard == nil && !isChoosingPDF) { _, isClosed in
			if isClosed { hasKeyFocus = true }
		}
		.sheet(item: $shareCard) { card in
			WrappedShareSheet(card: card, workspace: workspace)
		}
		.sheet(isPresented: $isChoosingPDF) {
			WrappedPDFSheet(workspace: workspace, year: model.year)
		}
		.task(id: workspace.changeCount) { await model.load() }
		.environment(\.colorScheme, .dark)
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("wrapped.story")
	}

	private func close() {
		workspace.closeWrappedStory()
	}

	private func step(_ direction: Int) {
		isGoingBack = direction < 0
		if direction < 0 { model.previous() } else { model.advance() }
	}

	private func turn(to index: Int) {
		guard index != model.index, model.moments.indices.contains(index) else { return }
		isGoingBack = index < model.index
		model.show(index)
	}

	private var topBar: some View {
		HStack(spacing: Spacing.s3) {
			HStack(spacing: 4) {
				ForEach(Array(model.moments.enumerated()), id: \.element.id) { index, moment in
					Capsule()
						.fill(theme.ink.opacity(index <= model.index ? 1 : 0.28))
						.frame(height: 3)
						.accessibilityHidden(true)
						.onTapGesture { turn(to: index) }
				}
			}
			.motion(.fast, value: model.index)
			.accessibilityElement(children: .ignore)
			.accessibilityLabel("Moment \(model.index + 1) of \(model.moments.count)")
			.accessibilityIdentifier("wrapped.progress")
			Button { model.hidesAmounts.toggle() } label: {
				Image(systemName: model.hidesAmounts ? "eye.slash" : "eye")
			}
			.buttonStyle(WrappedIconStyle(theme: theme))
			.help(model.hidesAmounts ? "Show amounts" : "Hide amounts")
			.accessibilityLabel(model.hidesAmounts ? "Show amounts" : "Hide amounts")
			.accessibilityIdentifier("wrapped.hideAmounts")
			Button { shareCard = model.shareCard() } label: {
				Image(systemName: "square.and.arrow.up")
			}
			.buttonStyle(WrappedIconStyle(theme: theme))
			.disabled(model.moment == nil)
			.help("Share this card")
			.accessibilityLabel("Share this card")
			.accessibilityIdentifier("wrapped.share")
			Button { isChoosingPDF = true } label: {
				Image(systemName: "doc.richtext")
			}
			.buttonStyle(WrappedIconStyle(theme: theme))
			.help("Save as PDF")
			.accessibilityLabel("Save as PDF")
			.accessibilityIdentifier("wrapped.pdf")
			Button(action: close) {
				Image(systemName: "xmark")
			}
			.buttonStyle(WrappedIconStyle(theme: theme))
			.help("Leave Wrapped (Esc)")
			.accessibilityLabel("Close Wrapped")
			.accessibilityIdentifier("wrapped.close")
		}
		.padding(.horizontal, Spacing.s5)
		.padding(.top, Spacing.s4)
	}

	private var stepper: some View {
		HStack(spacing: Spacing.s2) {
			Button { step(-1) } label: { Image(systemName: "chevron.left") }
				.buttonStyle(WrappedIconStyle(theme: theme, size: 40))
				.disabled(!model.canGoBack)
				.accessibilityLabel("Previous moment")
				.accessibilityIdentifier("wrapped.previous")
			Button { step(1) } label: { Image(systemName: model.canGoForward ? "chevron.right" : "checkmark") }
				.buttonStyle(WrappedIconStyle(theme: theme, size: 40))
				.accessibilityLabel(model.canGoForward ? "Next moment" : "Close Wrapped")
				.accessibilityIdentifier("wrapped.next")
		}
		.padding(Spacing.s5)
	}

}

/// A pill on a moment's surface: ink filled with the surface's color on top,
/// or ink on a faint tint of itself.
struct WrappedActionStyle: ButtonStyle {
	let theme: WrappedTheme
	let isProminent: Bool
	@Environment(\.isEnabled) private var isEnabled

	func makeBody(configuration: Configuration) -> some View {
		configuration.label
			.font(.text(.body, weight: .semibold))
			.foregroundStyle(isProminent ? theme.background : theme.ink)
			.padding(.horizontal, Spacing.s4)
			.frame(minHeight: 36)
			.background(Capsule().fill(isProminent ? theme.ink : theme.ink.opacity(0.16)))
			.opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
			.contentShape(Capsule())
	}
}

/// A round control on a moment's surface: ink on a faint tint of itself.
struct WrappedIconStyle: ButtonStyle {
	let theme: WrappedTheme
	var size: CGFloat = 32
	@Environment(\.isEnabled) private var isEnabled

	func makeBody(configuration: Configuration) -> some View {
		configuration.label
			.font(.system(size: size * 0.4, weight: .semibold))
			.foregroundStyle(theme.ink)
			.frame(width: size, height: size)
			.background(Circle().fill(theme.ink.opacity(configuration.isPressed ? 0.3 : 0.16)))
			.opacity(isEnabled ? 1 : 0.4)
			.contentShape(Circle())
	}
}
