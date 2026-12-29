import AppKit

/// Keeps the press that opened a dialog from answering it too: a key still held, a second Return,
/// or a double-click's second click, which land on the default button before anyone has read what it does.
/// Call `shown()` when what the button does is on screen, and ask `isStillArriving()` before doing it.
public struct OpeningPress: Sendable {
	private var shownAt: TimeInterval?

	public init() {}

	public mutating func shown(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
		if shownAt == nil { shownAt = now }
	}

	@MainActor
	public func isStillArriving(
		_ event: NSEvent? = NSApp.currentEvent,
		now: TimeInterval = ProcessInfo.processInfo.systemUptime,
		within interval: TimeInterval = NSEvent.doubleClickInterval
	) -> Bool {
		guard let event else { return false }
		switch event.type {
		case .leftMouseDown, .leftMouseUp:
			return event.clickCount > 1 && now - event.timestamp < interval
		case .keyDown, .keyUp:
			guard let shownAt else { return true }
			// A VoiceOver press sends no event, so the last key pressed is still the current one long after.
			guard now - max(event.timestamp, shownAt) < interval else { return false }
			return event.isARepeat || event.timestamp - shownAt < interval
		default:
			return false
		}
	}
}
