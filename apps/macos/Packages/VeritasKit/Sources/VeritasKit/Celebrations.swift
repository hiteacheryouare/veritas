import Foundation
import VeritasCore

/// Settings › Celebrations & nudges keeps one switch per celebration
/// (design/system.md §9). All assigned keeps its older key.
public enum Celebrations {
	public static let loanPaidOffKey = "celebrate.loanPaidOff"
	public static let loanPaidOffTitle = "Loan paid off"
	public static let giftCardSpentKey = "celebrate.giftCardSpent"
	public static let giftCardSpentTitle = "Gift card spent"
	public static var postmarksGiftCards: Bool { AppPreferences.store.object(forKey: giftCardSpentKey) as? Bool ?? true }
	public static let monthCoveredKey = "celebrate.monthCovered"
	public static let monthCoveredTitle = "Glow when an overspent envelope is covered"
	public static let goalReachedKey = "celebrate.goalReached"
	public static let goalReachedTitle = "Celebrate when a goal is reached"

	/// CEL-3: only the change from active into reached, never a card that opens already reached.
	public static func goalReached(from old: GoalState, to new: GoalState) -> Bool {
		old == .active && new == .reached
	}

	/// The one decision behind the ring closing and turning over (`GoalStrike`):
	/// it plays whole, or the medal is simply there.
	public static func goalReachedPlays(
		from old: GoalState,
		to new: GoalState,
		isOn: Bool,
		reduceMotion: Bool,
		isOwnEdit: @autoclosure () -> Bool
	) -> Bool {
		goalReached(from: old, to: new) && isOn && !reduceMotion && isOwnEdit()
	}

	/// CEL-3: the person's own actions that can reach a goal. Undo, redo,
	/// imports, sync, reconciling, deleting and the daily run never celebrate.
	public static func mayReachGoal(after command: Command) -> Bool {
		switch command {
		case .setBudget, .moveBudget, .coverOverspending, .assignToUnderfunded, .fundGoalsMonthly,
			.addTransaction, .editTransaction, .saveTransactionWithEnvelope, .fileTransaction, .duplicateTransaction, .makeTransfer, .payBill, .postBillNow, .recordLoanPayment:
			true
		default:
			false
		}
	}
}

/// What a command did besides what was asked of it.
public struct CommandNews: Sendable {
	public var interest: InterestEffect?
	/// Loans it brought to exactly 0 owed (CEL-1).
	public var paidOff: [String] = []

	public init(interest: InterestEffect? = nil, paidOff: [String] = []) {
		self.interest = interest
		self.paidOff = paidOff
	}
}

public enum LoanPayoffWords {
	public static let paidOff = "Paid off."
	public static let postmark = "PAID OFF"

	/// The day around the postmark: "Jan 1, 2027".
	public static func day(_ date: String) -> String {
		CivilDate.date(date).map { $0.formatted(.dateTime.month(.abbreviated).day().year()) } ?? ""
	}
}
