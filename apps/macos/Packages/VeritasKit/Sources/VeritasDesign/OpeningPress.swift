import AppKit

/// Keeps the press that opened a dialog from answering it too: a key still held, a second Return,
/// or a double-click's second click, which land on the default button before anyone has read what it does.
/// Call `shown()` when what the button does is on screen, and ask `isStillArriving()` before doing it.
public struct OpeningPress: Sendable {
	/// A window test sets this, so how busy the machine is doesn't matter.
	@MainActor static var clock: @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
	/// The Mac's slowest double-click is several seconds, which is too long for Return to do nothing.
	private static let longestWait: TimeInterval = 1

	private var shownAt: TimeInterval?

	public init() {}

	@MainActor
	public mutating func shown() { shown(at: Self.clock()) }

	/// What the button does is another thing now, so a press from before mustn't answer it.
	@MainActor
	public mutating func shownAgain() {
		self = OpeningPress()
		shown()
	}

	mutating func shown(at now: TimeInterval) {
		if shownAt == nil { shownAt = now }
	}

	@MainActor
	public func isStillArriving() -> Bool {
		isStillArriving(NSApp.currentEvent, now: Self.clock(), doubleClick: NSEvent.doubleClickInterval)
	}

	func isStillArriving(_ event: NSEvent?, now: TimeInterval, doubleClick: TimeInterval) -> Bool {
		guard let event else { return false }
		let interval = min(doubleClick, Self.longestWait)
		switch event.type {
		case .leftMouseDown, .leftMouseUp:
			return event.clickCount > 1 && now - event.timestamp < doubleClick
		case .keyDown, .keyUp:
			guard let shownAt else { return false }
			// A VoiceOver press sends no event, so the last key pressed is still the current one long after.
			guard now - max(event.timestamp, shownAt) < interval else { return false }
			return event.isARepeat || event.timestamp - shownAt < interval
		default:
			return false
		}
	}
}
