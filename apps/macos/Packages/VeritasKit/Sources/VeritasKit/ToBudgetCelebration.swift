import Foundation
import VeritasCore

/// When the Budget screen celebrates To Budget reaching $0. The state is the
/// core's `ToBudgetState`; nothing here looks at an amount.
public enum ToBudgetCelebration {
	/// The app preference that turns the burst off. The card still changes.
	public static let storageKey = "celebrateToBudgetZero"

	public struct Reading: Equatable, Sendable {
		public let month: Month
		public let state: ToBudgetState

		public init(month: Month, state: ToBudgetState) {
			self.month = month
			self.state = state
		}
	}

	/// True when the month on screen goes from owing money to $0. Opening a
	/// month that is already at $0, or moving to another month, is not reaching it.
	public static func plays(from old: Reading, to new: Reading) -> Bool {
		old.month == new.month && old.state != .zero && new.state == .zero
	}
}
