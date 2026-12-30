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
	/// The click goes on to whatever is under it, so the keys end up there when it takes them.
	fileprivate static func clicked(_ event: NSEvent) {
		guard let picker = event.window?.firstResponder as? NSDatePicker, !picker.bounds.contains(picker.convert(event.locationInWindow, from: nil)) else { return }
		handOver(picker)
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

/// Watches for clicks while any date field is in a window. All of them share one watch, and only the field with the keys reacts.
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
					Self.clicks = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
						MainActor.assumeIsolated { DateTyping.clicked(event) }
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
