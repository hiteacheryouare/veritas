import SwiftUI

/// Says what an arrow key moved a screen's selection to, or what a field comes to.
/// VoiceOver follows keyboard focus, but not a selection a screen keeps for itself.
@MainActor
enum SelectionSpeech {
	static var post: (String) -> Void = { AccessibilityNotification.Announcement($0).post() }

	static func say(_ spoken: String?) {
		guard let spoken, !spoken.isEmpty else { return }
		post(spoken)
	}
}
