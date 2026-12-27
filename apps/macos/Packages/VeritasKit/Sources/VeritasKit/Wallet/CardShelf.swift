import Foundation
import Observation
import VeritasCore

/// A picture someone put on a card. `version` goes up when its bytes change, so a view
/// compares two pictures without reading them.
public struct StoredCardPicture: Hashable, Sendable {
	public let cardID: String
	public let version: Int
	public let data: Data

	public static func == (a: StoredCardPicture, b: StoredCardPicture) -> Bool {
		a.cardID == b.cardID && a.version == b.version
	}

	public func hash(into hasher: inout Hasher) {
		hasher.combine(cardID)
		hasher.combine(version)
	}
}

/// The open budget's cards, read again with every change. The Wallet's page, the sidebar's
/// small cards, a card's register and ⌘K all show this one reading.
@MainActor
@Observable
public final class CardShelf {
	public private(set) var page: WalletPage?
	/// Why the cards couldn't be read, until a read works.
	public private(set) var failure: LoadFailure?
	public private(set) var pictures: [String: StoredCardPicture] = [:]

	@ObservationIgnored private var generation = 0
	@ObservationIgnored private var versions = 0

	init() {}

	public var cards: [WalletCard] { page?.cards ?? [] }

	public func card(_ id: String) -> WalletCard? {
		cards.first { $0.id == id }
	}

	/// The gift or transit card this account is. Its register is the card's page.
	public func card(forAccount id: String) -> WalletCard? {
		cards.first { $0.account?.id == id && ($0.kind == .gift || $0.kind == .transit) }
	}

	/// The card an account's row draws in place of its tile. Never a debit card, because one
	/// account can have several.
	public func face(forAccount id: String) -> WalletCard? {
		card(forAccount: id) ?? cards.first { $0.account?.id == id && $0.kind == .credit }
	}

	func look(of card: WalletCard) -> CardLook {
		CardLook(design: card.design, colorway: card.colorway, picture: pictures[card.id]?.data)
	}

	/// The other cards on this card's account, which show the same balance.
	func names(sharingWith card: WalletCard) -> [String] {
		guard let account = card.account else { return [] }
		return cards.filter { $0.id != card.id && $0.account?.id == account.id }.map(\.name)
	}

	func refresh(from session: any BudgetSession, today: String = WorkspaceModel.today()) async {
		generation += 1
		let generation = generation
		do {
			let page = try await session.wallet(today: today)
			var read: [String: Data] = [:]
			for card in page.cards where card.hasPicture {
				read[card.id] = try await session.walletPicture(card.id)
			}
			guard generation == self.generation else { return }
			show(read)
			failure = nil
			if self.page != page { self.page = page }
		} catch FfiError.Cancelled {
			return
		} catch {
			guard generation == self.generation else { return }
			failure = LoadFailure(error, loading: .wallet, after: failure)
		}
	}

	func clear() {
		generation += 1
		page = nil
		failure = nil
		pictures = [:]
	}

	private func show(_ read: [String: Data]) {
		let next = Dictionary(uniqueKeysWithValues: read.map { id, data in
			if let kept = pictures[id], kept.data == data { return (id, kept) }
			versions += 1
			return (id, StoredCardPicture(cardID: id, version: versions, data: data))
		})
		if next != pictures { pictures = next }
	}
}
