import Foundation
import VeritasCore

/// How many months the Budget screen shows side by side, as Actual's
/// DynamicBudgetTable.tsx and MonthCountSelector.tsx decide it: Auto shows as
/// many as fit the window, up to six, and a chosen count stays fixed where it
/// fits (design/layouts.md, multi-month budget).
public enum BudgetMonthCount {
	public static let most = 6
	public static let key = "budget.monthCount"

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

	/// `nil` is Auto.
	public static func chosen(defaults: UserDefaults = AppPreferences.store) -> Int? {
		let count = defaults.integer(forKey: key)
		return (1...most).contains(count) ? count : nil
	}

	/// `nil` is Auto.
	public static func choose(_ count: Int?, defaults: UserDefaults = AppPreferences.store) {
		if let count {
			defaults.set(min(max(count, 1), most), forKey: key)
		} else {
			defaults.removeObject(forKey: key)
		}
	}
}
