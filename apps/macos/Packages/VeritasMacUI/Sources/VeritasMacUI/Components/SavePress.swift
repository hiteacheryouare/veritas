import SwiftUI
import VeritasDesign
import VeritasKit

/// A press of Save, and the lines that were on screen for it. A line can be known before it's drawn, and a press can
/// land in between.
@MainActor
struct SavePress {
	private var drawn = LinesToRead()
	private var opening = OpeningPress()

	/// What had been read when it was pressed, or `nil` for a press from before there was time to.
	func lines() -> LinesToRead? { opening.isStillArriving() ? nil : drawn }

	mutating func drew(_ lines: LinesToRead) {
		if !lines.newWarnings(since: drawn).isEmpty { opening.shownAgain() }
		drawn = lines
	}

	mutating func shown() { opening.shown() }
	mutating func shownAgain() { opening.shownAgain() }

	/// Save didn't go ahead. The warnings it stopped for are said, because the press did nothing else.
	mutating func held(by now: LinesToRead, since read: LinesToRead) {
		opening.shownAgain()
		let news = now.newWarnings(since: read)
		if !news.isEmpty { AccessibilityNotification.Announcement(news.joined(separator: " ")).post() }
	}
}

extension View {
	func readsBeforeSaving(_ lines: LinesToRead, _ press: Binding<SavePress>) -> some View {
		onChange(of: lines, initial: true) { press.wrappedValue.drew($1) }
	}
}
