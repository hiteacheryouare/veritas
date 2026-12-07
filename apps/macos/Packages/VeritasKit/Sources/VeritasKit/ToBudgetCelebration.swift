import Foundation
import VeritasCore

/// When the Budget screen celebrates To Budget reaching $0. The flag is the
/// core's `allAssigned`; nothing here looks at an amount.
public enum ToBudgetCelebration {
	/// The app preference that turns the burst off. The card still changes.
	public static let storageKey = "celebrateToBudgetZero"

	public struct Reading: Equatable, Sendable {
		public let month: Month
		public let allAssigned: Bool

		public init(month: Month, allAssigned: Bool) {
			self.month = month
			self.allAssigned = allAssigned
		}
	}

	/// True when the month on screen goes from having money to assign (or being
	/// over) to all assigned. An empty month at $0 is not all assigned. Opening a
	/// month that is already all assigned, or moving to another month, is not reaching it.
	public static func plays(from old: Reading, to new: Reading) -> Bool {
		old.month == new.month && !old.allAssigned && new.allAssigned
	}
}
