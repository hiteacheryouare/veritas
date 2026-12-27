import Foundation
import Observation
import VeritasCore

/// Card details (design/layouts.md §22): what is known about a card that has no register of its own.
@MainActor
@Observable
public final class CardDetailsModel {
	public struct Row: Identifiable, Equatable, Sendable {
		public enum Opens: Equatable, Sendable {
			case envelope(String), account(String)
		}

		public let id: String
		public let label: String
		public let value: String
		public var spoken: String?
		/// Its date is about to pass, or has.
		public var warns = false
		public var opens: Opens?
	}

	private let opened: WalletCard
	private var envelopes: [String: String]?
	@ObservationIgnored public let workspace: WorkspaceModel

	public init(workspace: WorkspaceModel, card: WalletCard) {
		self.workspace = workspace
		opened = card
	}

	public var card: WalletCard { workspace.cards.card(opened.id) ?? opened }
	public var words: WalletCardWords { WalletCardWords(card, sharingWith: workspace.cards.names(sharingWith: card), format: workspace.format) }

	public func load() async {
		guard card.envelopeId != nil, let month = Month(date: WorkspaceModel.today()), let budget = await workspace.budgetMonth(month) else { return }
		envelopes = Dictionary(budget.groups.flatMap(\.envelopes).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
	}

	public var rows: [Row] {
		let card = card
		let expires = card.expiry.map { Row(id: "expires", label: WalletWords.expires, value: WalletCardWords.expiryText($0), warns: card.expiryState != .none) }
		guard let account = card.account else { return [envelope(of: card), expires].compactMap(\.self) }
		return [
			card.print.lastFour.map { Row(id: "lastFour", label: WalletFormWords.lastFourDigits, value: WalletWords.lastFour($0), spoken: WalletWords.spokenLastFour($0)) },
			card.print.nameOnCard.map { Row(id: "nameOnCard", label: WalletFormWords.nameOnCard, value: $0) },
			expires,
			Row(id: "account", label: WalletFormWords.account, value: account.name, opens: .account(account.id))
		].compactMap(\.self)
	}

	/// A hidden or archived envelope isn't on the Budget page, so it isn't a link.
	private func envelope(of card: WalletCard) -> Row? {
		guard let id = card.envelopeId, let envelopes else { return nil }
		return Row(id: "envelope", label: WalletFormWords.reloadEnvelope, value: envelopes[id] ?? WalletWords.deletedEnvelope, opens: card.envelopeWorks ? .envelope(id) : nil)
	}
}
