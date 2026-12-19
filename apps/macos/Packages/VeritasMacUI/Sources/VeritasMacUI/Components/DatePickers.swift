import SwiftUI
import VeritasKit

extension View {
	/// A DatePicker in the Dates format and week start (Settings, Dates & numbers).
	/// SwiftUI's DatePicker takes no date format, only a locale, so each format
	/// borrows an English locale that writes dates that way.
	func veritasDatePicker() -> some View {
		modifier(VeritasDatePicker())
	}
}

struct VeritasDatePicker: ViewModifier {
	@AppStorage(DatePreferences.formatKey, store: AppPreferences.store) private var format = DatePreferences.Format.system
	@AppStorage(DatePreferences.weekStartKey, store: AppPreferences.store) private var weekStart = DatePreferences.WeekStart.system
	@Environment(\.locale) private var locale
	@Environment(\.calendar) private var calendar

	func body(content: Content) -> some View {
		var weeks = calendar
		weeks.firstWeekday = weekStart.firstWeekday(system: calendar.firstWeekday)
		return content
			.environment(\.locale, Self.locale(for: format) ?? locale)
			.environment(\.calendar, weeks)
	}

	static func locale(for format: DatePreferences.Format) -> Locale? {
		switch format {
		case .system: nil
		case .monthDayYear: Locale(identifier: "en_US")
		case .dayMonthYear: Locale(identifier: "en_GB")
		case .yearMonthDay: Locale(identifier: "en_SE")
		}
	}
}
