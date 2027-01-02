import VeritasCore

public struct CardNews: Equatable, Sendable {
	public enum Kind: Equatable, Sendable {
		case broughtBack, leftTheWallet
	}

	public let step: Int
	public let kind: Kind
	public let message: String
}

public enum CardRequest: Equatable, Sendable {
	case add
	case money(cardID: String, CardMoneyModel.Action)
}

extension WalletCard {
	/// What its money dialogs can do: none for a face, which moves money as its account does.
	public var moneyActions: Set<CardMoneyModel.Action> {
		guard putAway == nil else { return [] }
		return switch kind {
		case .gift: [.spend, .load, .updateBalance]
		case .transit: account == nil ? [.load] : [.spend, .load, .updateBalance]
		case .credit, .debit: []
		}
	}

	/// The one its page leads with.
	public var mainAction: CardMoneyModel.Action? {
		moneyActions.isEmpty ? nil : kind == .transit ? .load : .spend
	}
}

extension CardMoneyModel.Action {
	/// One name for one thing: a gift card is topped up with Add Money, and a transit card's purchase is a ride.
	public func menuTitle(for kind: CardKind?) -> String {
		switch self {
		case .spend: kind == .transit ? WalletFormWords.recordRide : WalletWords.recordPurchase
		case .load: kind == .gift ? WalletWords.addMoney : WalletWords.reload
		case .updateBalance: WalletWords.updateBalance
		}
	}
}
