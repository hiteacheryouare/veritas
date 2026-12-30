import AppKit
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

/// A date field shows "1" as January and keeps the old month until a second digit, or until it loses the keys. A click on a
/// button doesn't take them, so the field is made to hand over what it shows.
@MainActor
enum DateTyping {
	/// A click goes on to whatever is under it, so the keys end up there when it takes them.
	fileprivate static func saw(_ event: NSEvent) {
		guard let picker = event.window?.firstResponder as? NSDatePicker else { return }
		if event.type == .keyDown {
			if let typed = event.characters, !typed.isEmpty, typed.allSatisfy(\.isNumber) { DateYears.shared.types(in: picker) }
			return
		}
		let point = picker.convert(event.locationInWindow, from: nil)
		// The stepper changes the part being typed, which handing over would forget.
		let opensCalendar = DateYears.shared.isTyping(in: picker) && !picker.subviews.contains { $0.frame.contains(point) }
		if !picker.bounds.contains(point) || opensCalendar { handOver(picker) }
	}

	/// For a press with no click, such as VoiceOver's.
	static func handOver() {
		for case let picker as NSDatePicker in NSApp.windows.filter(\.isVisible).map(\.firstResponder) { handOver(picker) }
	}

	private static func handOver(_ picker: NSDatePicker) {
		picker.window?.makeFirstResponder(nil)
		picker.window?.makeFirstResponder(picker)
	}
}

/// Reads a year typed as "26" as 2026, and "98" as 1998 where 2098 is too late. AppKit takes it for the year 26, and in a
/// field with an earliest day it hands over that day instead, so the earliest day is off while someone types and kept to here.
@MainActor
private final class DateYears: NSObject, NSDatePickerCellDelegate {
	static let shared = DateYears()
	private let earliest = NSMapTable<NSDatePickerCell, NSDate>.weakToStrongObjects()

	func isTyping(in picker: NSDatePicker) -> Bool { (picker.cell as? NSDatePickerCell).map { earliest.object(forKey: $0) != nil } ?? false }

	func types(in picker: NSDatePicker) {
		picker.delegate = self
		guard let cell = picker.cell as? NSDatePickerCell, let first = cell.minDate else { return }
		earliest.setObject(first as NSDate, forKey: cell)
		cell.minDate = nil
	}

	func datePickerCell(_ cell: NSDatePickerCell, validateProposedDateValue proposed: AutoreleasingUnsafeMutablePointer<NSDate>, timeInterval: UnsafeMutablePointer<TimeInterval>?) {
		if let first = earliest.object(forKey: cell) {
			earliest.removeObject(forKey: cell)
			if cell.minDate == nil { cell.minDate = first as Date }
		}
		var date = DateTyping.withWholeYear(proposed.pointee as Date, from: cell.minDate, to: cell.maxDate)
		if let first = cell.minDate { date = max(date, first) }
		if let last = cell.maxDate { date = min(date, last) }
		proposed.pointee = date as NSDate
	}
}

/// Watches for clicks and keys while any date field is in a window. All of them share one watch, and only the field with the keys reacts.
private struct DateClicks: NSViewRepresentable {
	func makeNSView(context: Context) -> Watcher { Watcher() }
	func updateNSView(_ view: Watcher, context: Context) {}
	static func dismantleNSView(_ view: Watcher, coordinator: ()) { view.isWatching = false }

	final class Watcher: NSView {
		private static var watching = 0
		private static var clicks: Any?
		static var isWatched: Bool { clicks != nil }

		var isWatching = false {
			didSet {
				guard isWatching != oldValue else { return }
				Self.watching += isWatching ? 1 : -1
				if Self.watching == 0, let clicks = Self.clicks {
					NSEvent.removeMonitor(clicks)
					Self.clicks = nil
				} else if Self.watching > 0, Self.clicks == nil {
					Self.clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { event in
						MainActor.assumeIsolated { DateTyping.saw(event) }
						return event
					}
				}
			}
		}

		override func viewDidMoveToWindow() { isWatching = window != nil }
		override func hitTest(_ point: NSPoint) -> NSView? { nil }
	}
}

extension DateTyping {
	nonisolated static func withWholeYear(_ date: Date, from first: Date? = nil, to last: Date? = nil) -> Date {
		let calendar = Calendar(identifier: .gregorian)
		var parts = calendar.dateComponents([.era, .year, .month, .day, .hour, .minute, .second], from: date)
		guard parts.era == 1, let year = parts.year, year < 100 else { return date }
		if let last, year + 2_000 > calendar.component(.year, from: last) {
			parts.year = year + 1_900
			if let earlier = calendar.date(from: parts), earlier <= last, first.map({ earlier >= $0 }) ?? true { return earlier }
		}
		parts.year = year + 2_000
		return calendar.date(from: parts) ?? date
	}

	static var isWatchingClicks: Bool { DateClicks.Watcher.isWatched }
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
			.background { DateClicks() }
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
