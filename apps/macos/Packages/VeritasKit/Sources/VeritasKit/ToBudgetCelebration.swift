import Foundation
import VeritasCore

/// When the check by "All assigned" weaves its ring. The flag is the core's
/// `allAssigned`; nothing here looks at an amount.
public enum ToBudgetCelebration {
	/// The app preference that turns the weaving off. The card still changes.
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

	static let playedKey = "celebrate.assignedMonths"
	/// Years of months for one budget, so the list can't grow without end.
	static let keptMonths = 36

	/// Whether this is the first time the budget's month was all assigned on this Mac. Asking uses it up.
	public static func isFirst(_ month: Month, budget: String, in defaults: UserDefaults = AppPreferences.store) -> Bool {
		var played = defaults.dictionary(forKey: playedKey) as? [String: [String]] ?? [:]
		let months = played[budget] ?? []
		let name = "\(month.year)-\(month.month)"
		guard !months.contains(name) else { return false }
		played[budget] = Array((months + [name]).suffix(keptMonths))
		defaults.set(played, forKey: playedKey)
		return true
	}
}
