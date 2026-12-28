import Foundation
import Observation
import VeritasCore

/// One gift or tracked transit card's page, around its account's register (design/layouts.md §22).
@MainActor
@Observable
public final class CardModel {
	public struct EnvelopeLine: Equatable, Sendable {
		public let before: String
		/// The envelope's name, which opens it in the budget. `nil` when purchases don't draw on one, and the line opens Edit Card.
		public let envelope: (id: String, name: String)?

		public static func == (a: EnvelopeLine, b: EnvelopeLine) -> Bool {
			a.before == b.before && a.envelope?.id == b.envelope?.id && a.envelope?.name == b.envelope?.name
		}
	}

	public struct Notice: Equatable, Sendable {
		public let text: String
		public let warns: Bool
	}

	public let accountID: String
	/// Every envelope's name, hidden ones included, for the lines that say where budget came from.
	private var envelopes: [String: String]?

	@ObservationIgnored public let workspace: WorkspaceModel

	public init(workspace: WorkspaceModel, accountID: String) {
		self.workspace = workspace
		self.accountID = accountID
	}

	public var card: WalletCard? { workspace.cards.card(forAccount: accountID) }
	public var format: MoneyFormat { workspace.format }

	public func load() async {
		guard let month = Month(date: WorkspaceModel.today()), let budget = await workspace.budgetMonth(month) else { return }
		envelopes = Dictionary(budget.groups.flatMap(\.envelopes).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
	}

	public var figure: (label: String, text: String)? {
		guard let card, let balance = card.account?.balance else { return nil }
		let label = balance < 0 ? WalletWords.shortOnThisCard : card.kind == .gift ? WalletWords.leftOnThisCard : WalletWords.onThisCard
		return (label, format.amount(Int64(clamping: balance.magnitude)))
	}

	/// The figure with its word, so a card that is short never reads as having money on it.
	public var subtitle: String? {
		guard let card, card.account != nil else { return nil }
		let words = WalletCardWords(card, sharingWith: workspace.cards.names(sharingWith: card), format: format)
		return [words.figure, words.figureWord].compactMap(\.self).joined(separator: " ")
	}

	public var followsPurchases: Bool {
		guard let card, card.putAway == nil, card.envelopeId != nil, card.envelopeWorks else { return false }
		return card.followsPurchases
	}

	public var envelopeLine: EnvelopeLine? {
		guard let card, card.putAway == nil else { return nil }
		guard let id = card.envelopeId else { return EnvelopeLine(before: WalletWords.noEnvelope(card.kind), envelope: nil) }
		guard card.envelopeWorks else { return EnvelopeLine(before: WalletWords.envelopeHidden, envelope: nil) }
		guard card.followsPurchases else { return EnvelopeLine(before: WalletWords.followsNothing(card.kind), envelope: nil) }
		guard let name = envelopes?[id] else { return nil }
		return EnvelopeLine(before: WalletWords.takesBudgetFrom(name, card.kind).before, envelope: (id, name))
	}

	public var expiry: String? { card?.expiry.map { WalletCardWords.expiryText($0) } }

	/// About to pass, or passed, which the card's face says too. A put-away card says neither.
	public var expiryWarns: Bool { card.map { $0.putAway == nil && $0.expiryState != .none } ?? false }

	public var notice: Notice? {
		guard let card else { return nil }
		if let putAway = card.putAway {
			return Notice(text: WalletWords.putAwayNotice(putAway.on.map { DatePreferences.text(civil: $0) }), warns: false)
		}
		return switch card.expiryState {
		case .none: nil
		case .soon: expiry.map { Notice(text: WalletWords.runsOutNotice($0), warns: true) }
		case .passed: card.kind == .gift ? Notice(text: WalletWords.datePassedNotice, warns: true) : expiry.map { Notice(text: WalletWords.datePassedNotice($0), warns: true) }
		}
	}

	/// What the budget did with a row, or with each line of a split (GC-2.2). Nothing moved, no line.
	public func setAside(_ row: RegisterRow) -> String? {
		guard let envelopes else { return nil }
		let parts = [(row.setAside, row.amount)] + row.lines.map { ($0.setAside, $0.amount) }
		let said = parts.compactMap { moved, amount -> String? in
			guard let moved, moved.amount != 0 else { return nil }
			let whole = Int64(clamping: amount.magnitude)
			return WalletWords.setAside(
				amount: format.amount(moved.amount), from: name(moved.from, in: envelopes), to: name(moved.to, in: envelopes),
				ofRow: moved.amount < whole ? format.amount(whole) : nil
			)
		}
		return said.isEmpty ? nil : said.formatted(.list(type: .and))
	}

	private func name(_ place: BudgetPlace, in envelopes: [String: String]) -> String {
		guard let id = place.categoryId else { return SplitWords.toBudget }
		return envelopes[id] ?? WalletWords.goneEnvelope
	}
}
