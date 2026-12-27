import Foundation
import Observation
import VeritasCore

/// One gift or tracked transit card's page, around its account's register (design/layouts.md §22).
@MainActor
@Observable
public final class CardModel {
	public struct EnvelopeLine: Equatable, Sendable {
		public let before: String
		/// The envelope's name, which opens it in the budget. `nil` when nothing is set aside, and the line opens Edit Card.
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
	private var envelopes: [String: String] = [:]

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

	public var envelopeLine: EnvelopeLine? {
		guard let card else { return nil }
		guard let id = card.envelopeId else { return EnvelopeLine(before: WalletWords.noEnvelope, envelope: nil) }
		guard card.envelopeWorks else { return EnvelopeLine(before: WalletWords.envelopeHidden, envelope: nil) }
		guard card.followsPurchases, let name = envelopes[id] else { return nil }
		return EnvelopeLine(before: WalletWords.takesBudgetFrom(name, card.kind).before, envelope: (id, name))
	}

	public var expiry: String? { card?.expiry.map { WalletCardWords.expiryText($0) } }

	public var notice: Notice? {
		guard let card else { return nil }
		if let putAway = card.putAway {
			return Notice(text: WalletWords.putAwayNotice(putAway.on.map { DatePreferences.text(civil: $0) }), warns: false)
		}
		return switch card.expiryState {
		case .none: nil
		case .soon: expiry.map { Notice(text: WalletWords.runsOutNotice($0), warns: true) }
		case .passed: card.kind == .gift ? Notice(text: WalletWords.datePassedNotice, warns: true) : expiry.map { Notice(text: WalletWords.datePassed($0), warns: true) }
		}
	}

	/// What the budget did with a row (GC-2.2). Nothing moved, no line.
	public func setAside(_ row: RegisterRow) -> String? {
		guard let moved = row.setAside, moved.amount != 0 else { return nil }
		let row = Int64(clamping: row.amount.magnitude)
		return WalletWords.setAside(
			amount: format.amount(moved.amount), from: name(moved.from), to: name(moved.to),
			ofRow: moved.amount < row ? format.amount(row) : nil
		)
	}

	private func name(_ place: BudgetPlace) -> String {
		guard let id = place.categoryId else { return SplitWords.toBudget }
		return envelopes[id] ?? WalletWords.goneEnvelope
	}
}
