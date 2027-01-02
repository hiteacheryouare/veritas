import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// A card on its way from the Wallet's grid to its own page, or back into its slot (design/motion.md,
/// Wallet). The two are separate pages, so the card that moves is drawn once above them both.
@MainActor
@Observable
final class CardFlight {
	struct Card: Equatable {
		let id: String
		let art: CardArt
		let strip: CardStrip
		var isPutAway = false
		var postmark: CardPostmark?

		init(id: String, art: CardArt, strip: CardStrip, isPutAway: Bool = false, postmark: CardPostmark? = nil) {
			(self.id, self.art, self.strip, self.isPutAway, self.postmark) = (id, art, strip, isPutAway, postmark)
		}

		/// As the card is now, so nothing flies with an old balance or design.
		@MainActor
		init(_ card: WalletCard, in workspace: WorkspaceModel) {
			let words = WalletCardWords(card, sharingWith: [], format: workspace.format)
			self.init(id: card.id, art: CardArt(card, in: workspace.cards), strip: words.strip, isPutAway: card.putAway != nil, postmark: Celebrations.postmarksGiftCards ? card.postmark() : nil)
		}
	}

	/// A card's own page, and where the card is on it.
	private struct Page {
		let id: String
		let account: String
		var frame: CGRect
	}

	nonisolated static let space = "cardFlight"

	private(set) var card: Card?
	private(set) var isGoingBack = false
	private(set) var from = CGRect.zero
	private(set) var to = CGRect.zero
	private(set) var progress = 0.0
	private(set) var generation = 0
	@ObservationIgnored private var isDrawn = false
	@ObservationIgnored private var hasGoal = false
	@ObservationIgnored private var cameFromTheGrid = false
	@ObservationIgnored private var slots: [String: CGRect] = [:]
	@ObservationIgnored private var page: Page?
	@ObservationIgnored private var tookOff: Date?
	private let reducesMotion: @MainActor () -> Bool
	private let patience: Double
	private let animate: @MainActor (_ change: () -> Void, _ landed: @escaping () -> Void) -> Void

	/// `patience` is how long it waits for the other page to say where the card goes.
	init(
		reducesMotion: @escaping @MainActor () -> Bool = { Motion.systemReducesMotion }, patience: Double = 0.3,
		animate: @escaping @MainActor (_ change: () -> Void, _ landed: @escaping () -> Void) -> Void = { Motion.perform(.morph, reduceMotion: false, $0, completion: $1) }
	) {
		(self.reducesMotion, self.patience, self.animate) = (reducesMotion, patience, animate)
	}

	/// Neither page draws the card while it's between them.
	func isAway(_ id: String) -> Bool { card?.id == id }

	/// The pages cross-fade in place around a card that flies, and a page opened that way leaves that way.
	func holdsStill(to destination: Destination, arrival: WorkspaceModel.Arrival) -> Bool {
		card != nil || cameFromTheGrid || isReturn(to: destination, arrival: arrival)
	}

	private func isReturn(to destination: Destination, arrival: WorkspaceModel.Arrival) -> Bool {
		arrival == .back && destination == .screen(.wallet) && page != nil
	}

	// MARK: Where the cards are

	func slot(_ id: String, at frame: CGRect) {
		slots[id] = frame
		if card?.id == id, isGoingBack { land(at: frame) }
	}

	func header(_ id: String, account: String, at frame: CGRect) {
		if card?.id == id {
			guard !isGoingBack else { return }
			land(at: frame)
		}
		page = Page(id: id, account: account, frame: frame)
	}

	// MARK: Moving

	func open(_ card: Card) {
		guard let slot = slots[card.id] else { return }
		cameFromTheGrid = true
		begin(card, from: slot, isGoingBack: false)
	}

	/// The card whose page was left for the Wallet, when the Wallet still shows it.
	func left(for destination: Destination, arrival: WorkspaceModel.Arrival, in workspace: WorkspaceModel) -> String? {
		if destination != .screen(.wallet) { slots = [:] }
		if case .account(let account) = destination {
			if page?.account == account { return nil }
			if let card, !isGoingBack, workspace.cards.card(card.id)?.account?.id == account { return nil }
		}
		defer { (page, cameFromTheGrid) = (nil, false) }
		// Used Up is closed whenever the Wallet opens, so a card that was put away has nowhere to land.
		guard isReturn(to: destination, arrival: arrival), let page, let shown = workspace.cards.card(page.id), shown.putAway == nil else {
			end()
			return nil
		}
		begin(Card(shown, in: workspace), from: whereItIs ?? page.frame, isGoingBack: true)
		// The Wallet can be there already.
		if let slot = slots[page.id] { land(at: slot) }
		return page.id
	}

	/// Where a card on its way out has got to, for one that's sent back before it lands.
	private var whereItIs: CGRect? {
		guard card != nil, let tookOff else { return nil }
		return Self.between(from, to, Motion.morph.progress(at: Date.now.timeIntervalSince(tookOff) / Motion.timeScale))
	}

	nonisolated static func between(_ from: CGRect, _ to: CGRect, _ progress: Double) -> CGRect {
		let mix = { (a: CGFloat, b: CGFloat) in a + (b - a) * progress }
		return CGRect(x: mix(from.minX, to.minX), y: mix(from.minY, to.minY), width: mix(from.width, to.width), height: mix(from.height, to.height))
	}

	private func begin(_ card: Card, from frame: CGRect, isGoingBack: Bool) {
		guard !reducesMotion() else { return }
		generation += 1
		let generation = generation
		self.card = card
		self.isGoingBack = isGoingBack
		(from, to, progress, isDrawn, hasGoal, tookOff) = (frame, frame, 0, false, false, nil)
		Task {
			try? await Task.sleep(for: .seconds(patience * Motion.timeScale))
			if generation == self.generation, tookOff == nil { end() }
		}
	}

	private func land(at frame: CGRect) {
		to = frame
		hasGoal = true
		takeOff()
	}

	/// A page that was loaded already says where the card goes before the card is on screen, and a
	/// change made then has nothing to animate and is over at once.
	func drawn(_ generation: Int) {
		guard generation == self.generation, card != nil else { return }
		isDrawn = true
		takeOff()
	}

	private func takeOff() {
		guard isDrawn, hasGoal, tookOff == nil else { return }
		tookOff = .now
		let generation = generation
		let landed = { [weak self] in
			if generation == self?.generation { self?.end() }
		}
		animate({ progress = 1 }, landed)
		// SwiftUI doesn't promise to say an animation finished, and until the card lands neither page draws it.
		Task {
			try? await Task.sleep(for: .seconds((Motion.morph.duration + patience) * Motion.timeScale))
			landed()
		}
	}

	func end() {
		card = nil
		progress = 0
		tookOff = nil
	}
}

extension MotionTransition {
	/// Both pages stay where they are while a card flies between them.
	static let flight = MotionTransition("flight", insertion: Side(.pageIn), removal: MotionTransition.page.removal)
}

extension EnvironmentValues {
	@Entry var cardFlight: CardFlight?
}

/// Over both pages, in the space their cards report their frames in.
struct CardFlightLayer: View {
	let flight: CardFlight

	var body: some View {
		if let card = flight.card {
			FlyingCard(card: card, from: flight.from, to: flight.to, isGoingBack: flight.isGoingBack, progress: flight.progress)
				.onAppear { [generation = flight.generation] in flight.drawn(generation) }
				.id(flight.generation)
				.transition(.identity)
				.allowsHitTesting(false)
				.accessibilityHidden(true)
		}
	}
}

/// Drawn at the grid's size and scaled, so the art is one picture the whole way.
struct FlyingCard: View, Animatable {
	let card: CardFlight.Card
	let from: CGRect
	let to: CGRect
	let isGoingBack: Bool
	var progress: Double

	nonisolated var animatableData: Double {
		get { progress }
		set { progress = newValue }
	}

	/// Gone by halfway to the page, and back from halfway to the grid.
	private var stripShare: Double { min(max(isGoingBack ? progress * 2 - 1 : 1 - progress * 2, 0), 1) }

	var body: some View {
		let slot = isGoingBack ? to : from
		let now = CardFlight.between(from, to, progress)
		CardFace(card.art, strip: .shown(card.strip), stripOpacity: stripShare, isPutAway: card.isPutAway, postmark: card.postmark)
			.frame(width: max(slot.width, 1))
			.scaleEffect(now.width / max(slot.width, 1))
			.position(x: now.midX, y: now.midY)
	}
}

extension View {
	/// A page's first layout doesn't know its width, so its cards aren't where they'll be until it does.
	func reportsCardFrame(when knowsWidth: Bool, _ report: @escaping @MainActor (CGRect) -> Void) -> some View {
		onGeometryChange(for: CGRect?.self) { knowsWidth ? $0.frame(in: .named(CardFlight.space)) : nil } action: { if let frame = $0 { report(frame) } }
	}
}
