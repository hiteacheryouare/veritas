import Foundation
import VeritasCore

/// ST-11.6's confirm for moving an account on or off budget, worded from
/// the core's figures. Every amount is the budget's `MoneyFormat`.
public struct OffBudgetFlipConfirm: Identifiable, Hashable, Sendable {
	public let accountID: String
	public let toOffBudget: Bool
	public let title: String
	/// "This changes how 7 entries count:", absent when only
	/// categorized entries are affected.
	public let summary: String?
	public let changes: [String]
	public let envelopeLine: String?
	/// Savings' interest entries, which become income going on budget (INT-6.12).
	public let interest: OffBudgetFlipInterest?
	/// Absent when no figure on Net profit moves.
	public let effectsHeading: String?
	public let effects: [String]
	public let action: String
	/// False until interest that waits is answered, since the core says nothing before then.
	public let isWorkedOut: Bool

	public var saysWhatChanges: Bool { summary != nil || envelopeLine != nil || effectsHeading != nil }

	public var id: String { accountID }

	public var linesToRead: LinesToRead {
		let lines = [summary].compactMap(\.self) + changes + [envelopeLine, effectsHeading].compactMap(\.self) + effects
		return LinesToRead(warnings: ["flip": lines.isEmpty ? nil : lines.joined(separator: " ")], notes: ["move": .init(self, says: title)])
	}

	/// The move while interest waits on the account.
	public init(waitingOn account: AccountDetail) {
		accountID = account.id
		toOffBudget = !account.offBudget
		title = OffBudgetFlipWords.title(account.name, toOffBudget: toOffBudget)
		action = OffBudgetFlipWords.action(toOffBudget: toOffBudget)
		(summary, changes, envelopeLine, interest, effectsHeading, effects) = (nil, [], nil, nil, nil, [])
		isWorkedOut = false
	}

	public init(_ preview: OffBudgetFlipPreview, format: MoneyFormat) {
		accountID = preview.accountId
		toOffBudget = preview.toOffBudget
		title = OffBudgetFlipWords.title(preview.accountName, toOffBudget: preview.toOffBudget)
		action = OffBudgetFlipWords.action(toOffBudget: preview.toOffBudget)
		summary = preview.rowsChanged == 0 ? nil : OffBudgetFlipWords.summary(preview.rowsChanged)
		changes = preview.changes.map { OffBudgetFlipWords.change($0, format: format) }
		envelopeLine = OffBudgetFlipWords.envelope(preview, format: format)
		interest = preview.interest
		let month = ReportPeriod.monthYear(preview.month)
		let moved = preview.effects.filter { $0.before != $0.after }
		effectsHeading = moved.isEmpty ? nil : "On Net profit for \(month):"
		effects = moved.map { "\(OffBudgetFlipWords.name($0.report)): \(format.amount($0.before)) → \(format.amount($0.after))" }
		isWorkedOut = true
	}
}

public enum OffBudgetFlipWords {
	static func title(_ account: String, toOffBudget: Bool) -> String { "Move \(account) \(toOffBudget ? "off" : "on") budget?" }
	static func action(toOffBudget: Bool) -> String { toOffBudget ? "Move Off Budget" : "Move On Budget" }

	public static func summary(_ rows: UInt32) -> String {
		rows == 1 ? "This changes how 1 entry counts:" : "This changes how \(rows) entries count:"
	}

	/// "3 moves between accounts, 1,156.50 in all, become Unreviewed transfers."
	public static func change(_ change: OffBudgetFlipChange, format: MoneyFormat) -> String {
		let one = change.rows == 1
		let noun = change.transfer ? (one ? "move between accounts" : "moves between accounts") : (one ? "entry" : "entries")
		let amount = one ? format.amount(change.amount) : "\(format.amount(change.amount)) in all"
		return "\(change.rows) \(noun), \(amount), \(one ? "becomes" : "become") \(outcome(change.outcome, singular: one))."
	}

	/// "1 entry in SL, 90.00, stops counting in its envelope."
	public static func envelope(_ preview: OffBudgetFlipPreview, format: MoneyFormat) -> String? {
		let count = preview.envelopeEntries
		guard count > 0 else { return nil }
		let one = count == 1
		let amount = one ? format.amount(preview.envelopeAmount) : "\(format.amount(preview.envelopeAmount)) in all"
		let verb = preview.toOffBudget ? (one ? "stops" : "stop") : (one ? "starts" : "start")
		return "\(count) \(one ? "entry" : "entries") in \(preview.accountName), \(amount), \(verb) counting in \(one ? "its envelope" : "their envelopes")."
	}

	public static func name(_ report: FlipReport) -> String {
		switch report {
		case .income: "Income"
		case .expenses: "Expenses"
		case .netProfit: "Net profit"
		case .debtPaydown: "Debt paydown"
		case .savings: "Savings"
		case .netCashFlow: "Net cash flow"
		case .unreviewedTransfers: "Unreviewed transfers"
		}
	}

	static func outcome(_ outcome: FlipOutcome, singular: Bool) -> String {
		switch outcome {
		case .income: "Income"
		case .expenses: "Expenses"
		case .debtPaydown: "Debt paydown"
		case .savings: "Savings"
		case .unreviewedTransfers: "Unreviewed transfers"
		case .budgetTransfers: singular ? "a transfer between budget accounts" : "transfers between budget accounts"
		case .offBudgetTransfers: singular ? "a transfer outside the budget" : "transfers outside the budget"
		case .adjustments: singular ? "an adjustment" : "adjustments"
		case .startingBalances: singular ? "a starting balance" : "starting balances"
		}
	}
}
