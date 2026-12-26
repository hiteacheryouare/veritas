import AppKit

extension NSEvent {
	/// A double-click's second click. The first already did what the button says, or brought
	/// something nobody has read yet under the pointer. A key or VoiceOver press is never one.
	@MainActor
	static func isRepeatClick(_ event: NSEvent? = NSApp.currentEvent, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
		guard let event, event.type == .leftMouseDown || event.type == .leftMouseUp else { return false }
		return event.clickCount > 1 && now - event.timestamp < NSEvent.doubleClickInterval
	}
}
