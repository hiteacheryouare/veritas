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
	@State private var seasonal = SeasonalState.none
	@FocusState private var hasKeyFocus: Bool

	init(workspace: WorkspaceModel, year: Int32) {
		self.init(workspace: workspace, model: WrappedModel(workspace: workspace, year: year))
	}

	init(workspace: WorkspaceModel, model: WrappedModel) {
		self.workspace = workspace
		_model = State(initialValue: model)
	}

	private var theme: WrappedTheme { .of(model.moment?.kind ?? .opening) }

	var body: some View {
		ZStack {
			(model.isOnWall ? WrappedTheme.of(.opening) : theme).background
				.ignoresSafeArea()
				.backgroundExtensionEffect()
			if let failure = model.failure {
				LoadFailureView(failure: failure, identifier: "wrapped.story.failure") { await model.load() }
					.background(.surfaceWindow)
			} else if model.isOnWall {
				WrappedWall(moments: model.moments, year: model.year, open: { turn(to: $0) })
					.motionTransition(.turnForward)
			} else if let moment = model.moment {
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
				ScreenState(kind: .loading, isFullPage: true)
			}
		}
		.environment(\.wrappedSnow, seasonal.layers.contains(.snow))
		.overlay(alignment: .top) { topBar }
		.overlay(alignment: .bottom) { footer }
		.background { SeasonalReader(model: workspace) { state in Color.clear.onChange(of: state, initial: true) { _, new in seasonal = new } } }
		.focusable()
		.focusEffectDisabled()
		.focused($hasKeyFocus)
		.restoresKeyFocus($hasKeyFocus)
		.defaultFocus($hasKeyFocus, true)
		.onAppear { Task { @MainActor in hasKeyFocus = true } }
		.pageKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .space, .escape, .home, .end]) { press in
			switch press.key {
			case .upArrow, .downArrow: break
			case .escape: close()
			case .leftArrow: step(-1)
			case .rightArrow: step(1)
			case .space: step(press.modifiers.contains(.shift) ? -1 : 1)
			case .home: turn(to: 0)
			default: model.showWall()
			}
			return .handled
		}
		.onExitCommand { close() }
		.onChange(of: model.isFinished) { _, finished in
			if finished { close() }
		}
		.onChange(of: model.announcement) {
			if let announcement = model.announcement { AccessibilityNotification.Announcement(announcement).post() }
		}
		.onChange(of: shareCard == nil && !isChoosingPDF) { _, isClosed in
			if isClosed { hasKeyFocus = true }
		}
		.takeover(item: $shareCard, size: .small) { card in
			WrappedShareSheet(card: card, workspace: workspace)
		}
		.takeover(isPresented: $isChoosingPDF, size: .small) {
			WrappedPDFSheet(workspace: workspace, year: model.year)
		}
		.task(id: workspace.changeCount) { await model.load() }
		.toolbar(.hidden, for: .windowToolbar)
		.environment(\.colorScheme, .dark)
		.containerIdentifier("wrapped.story")
	}

	private func close() {
		workspace.closeWrappedStory()
	}

	private func step(_ direction: Int) {
		isGoingBack = direction < 0
		if direction < 0 { model.previous() } else { model.advance() }
	}

	private func turn(to index: Int) {
		guard index != model.index || model.isOnWall, model.moments.indices.contains(index) else { return }
		isGoingBack = index < model.index && !model.isOnWall
		model.show(index)
	}

	private var ink: Color { (model.isOnWall ? WrappedTheme.of(.opening) : theme).ink }

	private var topBar: some View {
		HStack(alignment: .center, spacing: Spacing.s5) {
			HStack(spacing: Spacing.s1) {
				ForEach(Array(model.moments.enumerated()), id: \.element.id) { index, _ in
					Capsule()
						.fill(ink.opacity(model.isOnWall || index <= model.index ? 1 : 0.28))
						.frame(height: 3)
						.accessibilityHidden(true)
						.onTapGesture { turn(to: index) }
				}
			}
			.motion(.fast, value: model.index)
			.accessibilityElement(children: .ignore)
			.accessibilityLabel(model.isOnWall ? WrappedWords.wallTitle(model.year) : "Moment \(model.index + 1) of \(model.moments.count)")
			.accessibilityIdentifier("wrapped.progress")
			GlassEffectContainer {
				HStack(spacing: Spacing.s1) {
					controlButton(model.hidesAmounts ? "eye.slash" : "eye", label: model.hidesAmounts ? "Show amounts" : "Hide amounts", id: "wrapped.hideAmounts") {
						model.hidesAmounts.toggle()
					}
					controlButton("square.and.arrow.up", label: model.isOnWall ? "Share the year" : "Share this card", id: "wrapped.share") {
						shareCard = model.shareCard()
					}
					.disabled(model.moment == nil && !model.isOnWall)
					controlButton("doc.richtext", label: "Save as PDF", id: "wrapped.pdf") {
						isChoosingPDF = true
					}
					controlButton("xmark", label: "Close Wrapped", id: "wrapped.close", help: "Leave Wrapped (Esc)", action: close)
				}
				.padding(.horizontal, Spacing.s2)
				.frame(height: Size.controlXL)
				.glassEffect(.clear, in: .capsule)
			}
		}
		.padding(.horizontal, WrappedGrid.margin)
		.padding(.top, Spacing.s5)
	}

	private func controlButton(_ symbol: String, label: String, id: String, help: String? = nil, action: @escaping () -> Void) -> some View {
		Button(action: action) {
			Image(systemName: symbol)
				.foregroundStyle(ink)
		}
		.buttonStyle(.icon)
		.help(help ?? label)
		.accessibilityLabel(label)
		.accessibilityIdentifier(id)
	}

	private var footer: some View {
		HStack(alignment: .center, spacing: Spacing.s3) {
			Text(WrappedWords.credit(budget: workspace.overview?.name ?? RecentBudgetItems.untitled, year: model.year))
				.font(.text(.caption, weight: .medium))
				.foregroundStyle(ink.opacity(0.9))
				.accessibilityIdentifier("wrapped.credit")
			Spacer(minLength: Spacing.s3)
			if !model.isOnWall {
				GlassEffectContainer {
					HStack(spacing: Spacing.s2) {
						stepButton("chevron.left", label: "Previous moment", id: "wrapped.previous") { step(-1) }
							.disabled(!model.canGoBack)
						stepButton("chevron.right", label: model.canGoForward ? "Next moment" : WrappedWords.showTheWholeYear, id: "wrapped.next") { step(1) }
					}
				}
			} else {
				Button(WrappedWords.saveAsPDF) { isChoosingPDF = true }
					.buttonStyle(.secondary)
					.controlSize(.extraLarge)
					.accessibilityIdentifier("wrapped.wall.pdf")
				stepButton("chevron.left", label: "Previous moment", id: "wrapped.previous") { step(-1) }
			}
		}
		.padding(.horizontal, WrappedGrid.margin)
		.padding(.bottom, Spacing.s6)
	}

	private func stepButton(_ symbol: String, label: String, id: String, action: @escaping () -> Void) -> some View {
		Button(action: action) {
			Image(systemName: symbol)
				.font(.text(.heading, weight: .semibold))
				.foregroundStyle(ink)
				.frame(width: Size.controlXL, height: Size.controlXL)
				.contentShape(.circle)
		}
		.buttonStyle(.plain)
		.glassEffect(.clear.interactive(), in: .circle)
		.accessibilityLabel(label)
		.accessibilityIdentifier(id)
	}
}
