import Foundation
import Observation
import VeritasCore

public struct WalletSection: Identifiable, Equatable, Sendable {
	public let kind: CardKind
	public let cards: [WalletCard]

	public var id: CardKind { kind }
	public var title: String { WalletWords.section(kind) }
}

/// The Wallet's page (design/layouts.md §22): the cards by kind, the ones used up, which card
/// has the focus ring, and what can be done to one without a form.
@MainActor
@Observable
public final class WalletModel {
	public struct Figure: Identifiable, Equatable, Sendable {
		public let id: String
		public let label: String
		public let amount: Int64
	}

	public static let sectionOrder: [CardKind] = [.gift, .credit, .debit, .transit]

	/// The card the arrow keys and the Card menu act on.
	public var selection: String?
	public var showsUsedUp = false
	/// Put Away's switch, which starts off each time it's asked (GC-7.3).
	public var erasesDetails = false

	@ObservationIgnored public let workspace: WorkspaceModel

	public init(workspace: WorkspaceModel) {
		self.workspace = workspace
	}

	public var page: WalletPage? { workspace.cards.page }
	public var failure: LoadFailure? { workspace.cards.failure }
	public var format: MoneyFormat { workspace.format }
	public var isReadOnly: Bool { workspace.readOnly != nil }
	public var isEmpty: Bool { page?.cards.isEmpty == true }

	public var sections: [WalletSection] { page.map(Self.sections) ?? [] }

	public static func sections(of page: WalletPage) -> [WalletSection] {
		let open = page.cards.filter { $0.putAway == nil }
		return sectionOrder.compactMap { kind in
			let cards = open.filter { $0.kind == kind }
			return cards.isEmpty ? nil : WalletSection(kind: kind, cards: cards)
		}
	}

	/// Newcomers learn what a gift card's envelope is for once they have one.
	public var explainsSetAsides: Bool { sections.contains { $0.kind == .gift } }

	public var usedUp: [WalletCard] { page?.cards.filter { $0.putAway != nil } ?? [] }

	/// Only the figures with a card behind them (WAL-2.2).
	public var figures: [Figure] {
		guard let page else { return [] }
		return [
			page.leftOnGiftCards.map { Figure(id: "wallet.left", label: WalletWords.leftOnGiftCards, amount: $0) },
			page.onTransitCards.map { Figure(id: "wallet.transit", label: WalletWords.onTransitCards, amount: $0) },
			page.owedOnCreditCards.map { Figure(id: "wallet.owed", label: WalletWords.owedOnCreditCards, amount: $0) }
		].compactMap(\.self)
	}

	public func words(_ card: WalletCard) -> WalletCardWords {
		WalletCardWords(card, sharingWith: workspace.cards.names(sharingWith: card), format: format)
	}

	public var selectedCard: WalletCard? { selection.flatMap { workspace.cards.card($0) } }

	/// Where opening a card goes, or `nil` for a transit card with no account, which has no register.
	public func destination(of card: WalletCard) -> Destination? {
		card.account.map { .account(id: $0.id) }
	}

	public func reload() async {
		await workspace.refreshCards()
	}

	// MARK: Keyboard

	public enum Move: Hashable, Sendable {
		case left, right, up, down
	}

	/// How many cards of at least `minimum` fit side by side.
	public nonisolated static func columns(in width: Double, minimum: Double, spacing: Double) -> Int {
		max(Int((width + spacing) / (minimum + spacing)), 1)
	}

	/// Left and right follow the order on the page. Up and down go by position, across the
	/// sections and into an open Used Up lane.
	public func moveSelection(_ move: Move, columns: Int) {
		let lanes = sections.map { $0.cards.map(\.id) } + (showsUsedUp ? [usedUp.map(\.id)] : [])
		let rows = lanes.flatMap { lane in
			stride(from: 0, to: lane.count, by: columns).map { Array(lane[$0..<min($0 + columns, lane.count)]) }
		}
		let all = rows.flatMap(\.self)
		guard let first = all.first, let last = all.last else { return }
		guard let selection, let row = rows.firstIndex(where: { $0.contains(selection) }), let column = rows[row].firstIndex(of: selection),
			let index = all.firstIndex(of: selection)
		else {
			selection = move == .left || move == .up ? last : first
			return
		}
		switch move {
		case .left: self.selection = all[max(index - 1, 0)]
		case .right: self.selection = all[min(index + 1, all.count - 1)]
		case .up, .down:
			let next = row + (move == .up ? -1 : 1)
			guard rows.indices.contains(next) else { return }
			self.selection = rows[next][min(column, rows[next].count - 1)]
		}
	}

	// MARK: Order

	private func siblings(of card: WalletCard) -> [WalletCard] {
		sections.first { $0.kind == card.kind }?.cards ?? []
	}

	public func canMove(_ card: WalletCard, by step: Int) -> Bool {
		guard !isReadOnly, card.putAway == nil else { return false }
		let siblings = siblings(of: card)
		return siblings.firstIndex { $0.id == card.id }.map { siblings.indices.contains($0 + step) } ?? false
	}

	public func move(_ card: WalletCard, by step: Int) async {
		let siblings = siblings(of: card)
		guard canMove(card, by: step), let index = siblings.firstIndex(where: { $0.id == card.id }) else { return }
		let next = index + step + (step > 0 ? 1 : 0)
		await perform(.moveCard(cardId: card.id, beforeCardId: siblings.indices.contains(next) ? siblings[next].id : nil))
	}

	/// Drops a card where another of its kind is. A card can't be dropped on another kind.
	@discardableResult
	public func drop(_ id: String, on target: WalletCard) async -> Bool {
		guard let card = workspace.cards.card(id), card.id != target.id, card.kind == target.kind, card.putAway == nil, target.putAway == nil, !isReadOnly else { return false }
		let siblings = siblings(of: card)
		guard let from = siblings.firstIndex(where: { $0.id == card.id }), let to = siblings.firstIndex(where: { $0.id == target.id }) else { return false }
		return await perform(.moveCard(cardId: id, beforeCardId: from < to ? (siblings.indices.contains(to + 1) ? siblings[to + 1].id : nil) : target.id))
	}

	/// Drops a card's sidebar row between two others. The group lists gift cards and then transit
	/// cards, so one dropped among the other kind goes to that end of its own.
	public func place(account: String, before next: String?) async {
		guard let card = workspace.cards.card(forAccount: account), card.putAway == nil, !isReadOnly else { return }
		let siblings = siblings(of: card)
		let target = next.flatMap(workspace.cards.card(forAccount:))
		let before = target.flatMap { $0.kind == card.kind ? $0 : card.kind == .transit ? siblings.first { $0.id != card.id } : nil }
		await perform(.moveCard(cardId: card.id, beforeCardId: before?.id))
	}

	// MARK: Commands

	/// Move Money as it starts for a card: a payment on a credit card, and money leaving any other.
	public func moveMoney(_ card: WalletCard) -> MoveMoneyModel? {
		guard let account = card.account else { return nil }
		return card.kind == .credit ? MoveMoneyModel(workspace: workspace, paying: account.id) : MoveMoneyModel(workspace: workspace, fromID: account.id)
	}

	/// What a card draws now, with its picture's own bytes, so saving it changes nothing.
	public func look(of card: WalletCard) -> CardLook { workspace.cards.look(of: card) }

	public func changeDesign(of card: WalletCard, to look: CardLook) async -> Bool {
		guard look != self.look(of: card) else { return false }
		return await perform(.changeDesign(cardId: card.id, look: look))
	}

	public func putAway(_ card: WalletCard) async -> Bool {
		guard erasesDetails, !card.isDeletedWhenPutAway else { return await perform(.putAway(cardId: card.id)) }
		let edit = { (field: CardDetailField) in self.workspace.cardSecrets.has(field, on: card.id) ? CardDetailEdit.erase : .keep }
		let (number, pin, today) = (edit(.number), edit(.pin), WorkspaceModel.today())
		return await workspace.change { try await $0.perform(.putAway(cardId: card.id), number: number, pin: pin, today: today) } != nil
	}

	public enum PuttingAway: Equatable, Sendable {
		case ready
		/// Its money has to go somewhere first (GC-7.2).
		case holdsMoney(String)
	}

	public func puttingAway(_ card: WalletCard) -> PuttingAway {
		guard let balance = card.account?.balance, balance != 0 else { return .ready }
		let amount = format.amount(Int64(clamping: balance.magnitude))
		return .holdsMoney(balance > 0 ? WalletFormWords.putAwayLeft(card.name, amount: amount) : WalletFormWords.putAwayShort(card.name, amount: amount))
	}

	public func asksToPutAway(_ card: WalletCard) -> Bool {
		!card.isDeletedWhenPutAway || puttingAway(card) != .ready
	}

	/// What the switch would erase, or `nil` when nothing is saved.
	public func erasedWhenPutAway(_ card: WalletCard) -> String? {
		let secrets = workspace.cardSecrets
		let (number, pin) = (secrets.has(.number, on: card.id), secrets.has(.pin, on: card.id))
		guard number || pin, !card.isDeletedWhenPutAway, puttingAway(card) == .ready else { return nil }
		return WalletFormWords.alsoErase(number: number, pin: pin)
	}
	public func bringBack(_ card: WalletCard) async -> Bool { await perform(.bringBack(cardId: card.id)) }
	public func remove(_ card: WalletCard) async -> Bool { await perform(.removeCard(cardId: card.id)) }

	@discardableResult
	private func perform(_ command: WalletCommand) async -> Bool {
		await workspace.perform(.wallet(command: command, today: WorkspaceModel.today()))
	}
}
