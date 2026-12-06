import Foundation
import VeritasCore

/// How the app points out the calendar month it is now, wherever months are listed or stepped through.
public enum MonthMarker {
	public static let words = "this month"
	public static let todayTitle = "Today"

	public static func isCurrent(_ month: Month, now: Date = AppClock.shared.now, calendar: Calendar = .current) -> Bool {
		month == CivilDate.month(now, calendar: calendar)
	}

	/// What VoiceOver reads for a month's name: "December 2026, this month".
	public static func spoken(_ title: String, isCurrent: Bool) -> String {
		isCurrent ? "\(title), \(words)" : title
	}

	/// A month's name in a menu: "December 2026 (this month)".
	public static func choice(_ title: String, isCurrent: Bool) -> String {
		isCurrent ? "\(title) (\(words))" : title
	}
}
