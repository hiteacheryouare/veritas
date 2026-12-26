import Foundation
import VeritasCore

/// How many months the Budget screen shows side by side, as Actual's
/// DynamicBudgetTable.tsx and MonthCountSelector.tsx decide it: a chosen count,
/// one to begin with, stays fixed where it fits, and Auto shows as many as fit
/// the window, up to six (design/layouts.md, multi-month budget).
public enum BudgetMonthCount {
	public static let most = 6
	public static let key = "budget.monthCount"
	private static let autoStored = 0

	/// The months that fit beside the envelope names, one to six.
	public static func fitting(width: Double, nameColumn: Double, monthColumn: Double) -> Int {
		guard monthColumn > 0 else { return 1 }
		let months = Int(((width - nameColumn) / monthColumn).rounded(.down))
		return min(max(months, 1), most)
	}

	public static func shown(fitting: Int, chosen: Int?) -> Int {
		min(max(fitting, 1), chosen ?? most)
	}

	/// Where the focused month sits in the window: the middle, or just left of
	/// it, so next month is in view (Actual's `0` key for envelope budgets).
	public static func focusIndex(count: Int) -> Int {
		max(count - 1, 0) / 2
	}

	/// `nil` is Auto. One month until someone picks otherwise.
	public static func chosen(defaults: UserDefaults = AppPreferences.store) -> Int? {
		let stored = defaults.object(forKey: key)
		let count = stored as? Int ?? (stored as? String).flatMap(Int.init)
		if count == autoStored { return nil }
		return count.flatMap { (1...most).contains($0) ? $0 : nil } ?? 1
	}

	/// `nil` is Auto.
	public static func choose(_ count: Int?, defaults: UserDefaults = AppPreferences.store) {
		defaults.set(count.map { min(max($0, 1), most) } ?? autoStored, forKey: key)
	}
}
