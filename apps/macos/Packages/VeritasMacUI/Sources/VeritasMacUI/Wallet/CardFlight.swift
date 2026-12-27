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
		let account: String
		let art: CardArt
		let strip: CardStrip
	}

	nonisolated static let space = "cardFlight"
	/// How long it waits for the other page to say where the card goes.
	static let patience = 0.3

	private(set) var card: Card?
	private(set) var isGoingBack = false
	private(set) var from = CGRect.zero
	private(set) var to = CGRect.zero
	private(set) var progress = 0.0
	@ObservationIgnored private var isLanding = false
	@ObservationIgnored private var generation = 0
	@ObservationIgnored private var cameFromTheGrid = false
	@ObservationIgnored private var slots: [String: CGRect] = [:]
	/// The card on the page that's open, and where it is there.
	@ObservationIgnored private var page: (card: Card, frame: CGRect)?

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

	func header(_ card: Card, at frame: CGRect) {
		if self.card?.id == card.id {
			guard !isGoingBack else { return }
			land(at: frame)
		}
		page = (card, frame)
	}

	// MARK: Moving

	func open(_ card: Card) {
		guard let slot = slots[card.id] else { return }
		cameFromTheGrid = true
		begin(card, from: slot, isGoingBack: false)
	}

	/// The card whose page was left for the Wallet.
	func left(for destination: Destination, arrival: WorkspaceModel.Arrival) -> String? {
		if let page, destination == .account(id: page.card.account) { return nil }
		if let card, !isGoingBack, destination == .account(id: card.account) { return nil }
		defer { (page, cameFromTheGrid) = (nil, false) }
		guard isReturn(to: destination, arrival: arrival), let page else {
			end()
			return nil
		}
		begin(page.card, from: page.frame, isGoingBack: true)
		return page.card.id
	}

	private func begin(_ card: Card, from frame: CGRect, isGoingBack: Bool) {
		guard !Motion.systemReducesMotion else { return }
		generation += 1
		let generation = generation
		self.card = card
		self.isGoingBack = isGoingBack
		(from, to, progress, isLanding) = (frame, frame, 0, false)
		Task {
			try? await Task.sleep(for: .seconds(Self.patience * Motion.timeScale))
			if generation == self.generation, !isLanding { end() }
		}
	}

	private func land(at frame: CGRect) {
		to = frame
		guard !isLanding else { return }
		isLanding = true
		let generation = generation
		Motion.perform(.morph) { progress = 1 } completion: { [weak self] in
			if generation == self?.generation { self?.end() }
		}
	}

	func end() {
		card = nil
		progress = 0
		isLanding = false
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
				.allowsHitTesting(false)
				.accessibilityHidden(true)
		}
	}
}

/// Drawn at the grid's size and scaled, so the art is one picture the whole way.
private struct FlyingCard: View, Animatable {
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
		let width = from.width + (to.width - from.width) * progress
		ZStack {
			CardFace(card.art, strip: .art)
			CardFace(card.art, strip: .shown(card.strip)).opacity(stripShare)
		}
		.frame(width: max(slot.width, 1))
		.scaleEffect(width / max(slot.width, 1))
		.position(x: from.midX + (to.midX - from.midX) * progress, y: from.midY + (to.midY - from.midY) * progress)
	}
}

extension View {
	func reportsCardFrame(_ report: @escaping @MainActor (CGRect) -> Void) -> some View {
		onGeometryChange(for: CGRect.self) { $0.frame(in: .named(CardFlight.space)) } action: { report($0) }
	}
}
