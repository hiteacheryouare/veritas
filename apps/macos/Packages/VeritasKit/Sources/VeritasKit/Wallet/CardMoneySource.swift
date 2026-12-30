import Foundation
import Observation
import VeritasCore

/// Where the money going on a card came from (GC-3), and what that answer needs beside it.
@MainActor
@Observable
public final class CardMoneySource {
	public enum Kind: CaseIterable, Hashable, Sendable {
		case alreadyHad, gift, employer, promotion, bought, refund, rewards

		/// Only a new card can hold money from before you kept track of it.
		public static let forAnExistingCard = allCases.filter { $0 != .alreadyHad }

		public var title: String {
			switch self {
			case .alreadyHad: WalletFormWords.alreadyHadIt
			case .gift: WalletFormWords.gift
			case .employer: WalletFormWords.employer
			case .promotion: WalletFormWords.promotion
			case .bought: WalletFormWords.bought
			case .refund: WalletFormWords.refund
			case .rewards: WalletFormWords.rewards
			}
		}

		var isIncome: Bool { [.gift, .employer, .promotion].contains(self) }
	}

	/// `nil` until someone says.
	public var kind: Kind?
	public var incomeEnvelopeID: String?
	public var paidFromID: String?
	public let fee: AmountFieldModel
	public var feeEnvelopeID: String?
	public var refundEnvelopeID: String?
	/// The card's own envelope while `nil`.
	public var rewardsEnvelopeID: String?
	/// Where the person said the budget comes from. The core picks while `nil`.
	public var chosenBudget: BudgetPlace?
	public internal(set) var suggestedBudget: BudgetPlace?

	init(_ kind: Kind?, style: NumberStyle, reader: any AmountReader) {
		self.kind = kind
		fee = AmountFieldModel(amount: 0, style: style, reader: reader)
	}

	public var budget: BudgetPlace? { chosenBudget ?? suggestedBudget }
	/// Why the fee can't be used, while the money was bought and the fee is on screen.
	public var feeProblem: String? { kind == .bought ? fee.problem : nil }
	public var hasFee: Bool { !fee.isUntouched && !fee.text.trimmingCharacters(in: .whitespaces).isEmpty }

	/// GC-2.4a: the budget then comes from that card's envelope, so there's nothing to ask.
	func isPaidByCardWithEnvelope(_ cards: CardShelf) -> Bool {
		paidFromID.flatMap(cards.card(forAccount:)).map { $0.envelopeId != nil && $0.envelopeWorks } ?? false
	}

	/// Where the budget comes from when the core picked it.
	func budgetNote(_ name: (BudgetPlace) -> String) -> LinesToRead.Note? {
		chosenBudget == nil ? .filled(suggestedBudget, WalletFormWords.budgetFrom, suggestedBudget.map(name)) : nil
	}

	/// The first thing the answer still needs, in the order of its rows.
	func missing(asksBudget: Bool) -> LinesToRead.Missing? {
		switch kind {
		case nil: return .init(WalletFormWords.chooseWhereItCameFrom)
		case .alreadyHad, .rewards: return nil
		case .gift, .employer, .promotion: return incomeEnvelopeID == nil ? .init(BillWords.chooseEnvelope) : nil
		case .refund: return refundEnvelopeID == nil ? .init(BillWords.chooseEnvelope) : nil
		case .bought:
			if paidFromID == nil { return .init(WalletFormWords.choosePaidFrom) }
			if hasFee, feeEnvelopeID == nil { return .init(BillWords.chooseEnvelope) }
			return asksBudget && budget == nil ? .init(WalletFormWords.chooseBudgetFrom) : nil
		}
	}

	/// The only income envelope is the one, so nobody has to pick it.
	func suggestIncome(from groups: [EnvelopeGroup]) {
		let all = groups.flatMap(\.envelopes).filter { !$0.hidden }
		if incomeEnvelopeID == nil, all.count == 1 { incomeEnvelopeID = all[0].id }
	}

	/// The answer as the core takes it, or `nil` when something is missing or the fee can't be read.
	func answer(_ reading: AmountReading) async -> CardLoadSource? {
		switch kind {
		case nil: return nil
		case .alreadyHad: return .alreadyHad
		case .gift, .employer, .promotion: return incomeEnvelopeID.map { .income(categoryId: $0) }
		case .refund: return refundEnvelopeID.map { .refund(categoryId: $0) }
		case .rewards: return .rewards(categoryId: rewardsEnvelopeID)
		case .bought:
			guard let paidFromID else { return nil }
			var paidFee: CardFee?
			if hasFee {
				guard let amount = await fee.read(reading) else { return nil }
				if amount != 0 {
					guard let feeEnvelopeID else { return nil }
					paidFee = CardFee(amount: amount, categoryId: feeEnvelopeID)
				}
			}
			return .bought(paidFrom: paidFromID, fee: paidFee, budgetFrom: chosenBudget)
		}
	}
}

extension CardLoad {
	/// The core says the same thing of an amount and of a fee.
	var hasRefusedFee: Bool {
		guard case .bought(_, let fee?, _) = source else { return false }
		return amount > 0 && fee.amount <= 0
	}
}

/// Whether an amount is read as it's typed, or to be saved, which marks one that can't be read.
enum AmountReading {
	case typed, saved
}

extension AmountFieldModel {
	func read(_ reading: AmountReading) async -> Int64? {
		reading == .saved ? await commit() : await peek()
	}
}
