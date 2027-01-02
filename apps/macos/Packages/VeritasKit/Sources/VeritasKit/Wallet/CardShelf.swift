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
	/// Gift cards the person just spent to 0, until they close the notice or the card has money again (GC-7.1).
	public private(set) var justUsedUp: Set<String> = []

	@ObservationIgnored private var generation = 0
	@ObservationIgnored private var versions = 0
	/// Stays true until a read works, so a read that fails or is overtaken leaves nothing stale.
	@ObservationIgnored private var picturesMayHaveChanged = true
	/// Cards a saved command may have emptied, each with that command's number. Only a read that
	/// began after the command can settle one.
	@ObservationIgnored private var spentFrom: [String: Int] = [:]
	@ObservationIgnored private var spends = 0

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

	/// The credit and debit cards on an account, for its register.
	public func paymentCards(forAccount id: String) -> [WalletCard] {
		cards.filter { $0.account?.id == id && ($0.kind == .credit || $0.kind == .debit) }
	}

	func look(of card: WalletCard) -> CardLook {
		CardLook(design: card.design, colorway: card.colorway, picture: pictures[card.id]?.data)
	}

	/// The other cards on this card's account, which show the same balance.
	func names(sharingWith card: WalletCard) -> [String] {
		guard let account = card.account else { return [] }
		return cards.filter { $0.id != card.id && $0.account?.id == account.id }.map(\.name)
	}

	/// Each picture can be hundreds of kilobytes, so they're read again only when one may have changed.
	func refresh(from session: any BudgetSession, today: String = WorkspaceModel.today(), rereadsPictures: Bool = true) async {
		picturesMayHaveChanged = picturesMayHaveChanged || rereadsPictures
		let rereads = picturesMayHaveChanged
		let spentFrom = spentFrom
		generation += 1
		let generation = generation
		do {
			let page = try await session.wallet(today: today)
			var read: [String: Data] = [:]
			for card in page.cards where card.hasPicture {
				if !rereads, let kept = pictures[card.id] {
					read[card.id] = kept.data
				} else {
					read[card.id] = try await session.walletPicture(card.id)
				}
			}
			guard generation == self.generation else { return }
			picturesMayHaveChanged = false
			show(read)
			failure = nil
			if self.page != page { self.page = page }
			let empty = Set(page.cards.filter(\.offerPutAway).map(\.id))
			justUsedUp = justUsedUp.union(spentFrom.keys).intersection(empty)
			self.spentFrom = self.spentFrom.filter { spentFrom[$0.key] != $0.value }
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
		picturesMayHaveChanged = true
		justUsedUp = []
		spentFrom = [:]
	}

	/// Cards with money on them now, for `spent(from:)` once a command is saved.
	var holdingMoney: Set<String> {
		Set(cards.filter { $0.kind == .gift && $0.putAway == nil && !$0.offerPutAway }.map(\.id))
	}

	func spent(from holding: Set<String>) {
		spends += 1
		for id in holding { spentFrom[id] = spends }
	}

	func news(of effects: CardEffects, accounts: [SidebarAccount], step: Int) -> CardNews? {
		if let face = effects.removedFaces.first {
			let name = face.name ?? accounts.first { $0.id == face.accountId }?.name
			guard effects.removedFaces.count == 1, let name else { return CardNews(step: step, kind: .leftTheWallet, message: WalletWords.leftTheWallet(count: effects.removedFaces.count)) }
			return CardNews(step: step, kind: .leftTheWallet, message: WalletWords.leftTheWallet(name))
		}
		guard let back = effects.broughtBack.first else { return nil }
		guard effects.broughtBack.count == 1, let card = card(forAccount: back) else { return CardNews(step: step, kind: .broughtBack, message: WalletWords.broughtBack(count: effects.broughtBack.count)) }
		return CardNews(step: step, kind: .broughtBack, message: WalletWords.broughtBack(card.name))
	}

	public func closeUsedUpNotice(_ id: String) {
		justUsedUp.remove(id)
	}

	/// Only what someone does themselves: never an import, sync, undo, delete or a bill Veritas posted.
	static func mayUseUp(_ command: Command) -> Bool {
		if case .wallet(let command, _) = command {
			switch command {
			case .recordPurchase, .updateBalance: return true
			default: return false
			}
		}
		return Celebrations.mayReachGoal(after: command)
	}

	/// Undo, a restore and anything else that isn't a command reads the pictures again.
	static func mayChangePicture(_ command: Command) -> Bool {
		guard case .wallet(let command, _) = command else { return false }
		return switch command {
		case .addCard, .editCard, .changeDesign, .removeCard: true
		default: false
		}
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
