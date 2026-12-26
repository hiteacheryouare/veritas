import AppKit

/// A double-click's second click. The first can write a change, or bring the next row under
/// the pointer, and nobody has read that one yet. A key or VoiceOver press is never one.
enum RepeatClick {
	@MainActor static var isNow: Bool { matches(NSApp.currentEvent) }

	static func matches(_ event: NSEvent?, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
		guard let event, event.type == .leftMouseDown || event.type == .leftMouseUp else { return false }
		return event.clickCount > 1 && now - event.timestamp < NSEvent.doubleClickInterval
	}
}
