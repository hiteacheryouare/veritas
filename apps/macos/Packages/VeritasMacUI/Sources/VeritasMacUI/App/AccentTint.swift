import AppKit
import Observation
import VeritasDesign

/// Carries the chosen accent to the parts SwiftUI's `.tint` doesn't reach: the
/// selection and caret of every text field. AppKit has no public way to recolor
/// its own controls app-wide (`NSTintConfiguration` only reaches sidebar rows), so
/// views Veritas draws in AppKit read the accent tokens themselves, and the
/// system's alerts and menus keep the system accent.
@MainActor
enum AccentTint {
	private static var didInstall = false

	private static var cache: (fill: ColorToken, ink: ColorToken, selection: NSColor, caret: NSColor)?

	/// The same two objects until the accent changes, so styling a styled view changes nothing.
	private static var colors: (selection: NSColor, caret: NSColor) {
		let fill = ColorToken.accentFill, ink = ColorToken.accent
		if let cache, cache.fill == fill, cache.ink == ink { return (cache.selection, cache.caret) }
		let made = (selection: fill.nsColor.withAlphaComponent(0.4), caret: ink.nsColor)
		cache = (fill, ink, made.selection, made.caret)
		return made
	}

	static func install() {
		guard !didInstall else { return }
		didInstall = true
		NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: .main) { note in
			let window = note.object as? NSWindow
			MainActor.assumeIsolated { (window?.firstResponder as? NSTextView).map(style) }
		}
		observeChoice()
	}

	static func style(_ textView: NSTextView) {
		let (selection, caret) = colors
		guard textView.insertionPointColor !== caret || textView.selectedTextAttributes[.backgroundColor] as? NSColor !== selection else { return }
		textView.selectedTextAttributes = [.backgroundColor: selection]
		textView.insertionPointColor = caret
	}

	private static func restyle(_ view: NSView) {
		if let textView = view as? NSTextView { style(textView) }
		view.subviews.forEach(restyle)
	}

	private static func observeChoice() {
		withObservationTracking {
			_ = AccentSelection.shared.choice
		} onChange: {
			Task { @MainActor in
				for window in NSApp.windows {
					if let editor = window.fieldEditor(false, for: nil) as? NSTextView { style(editor) }
					window.contentView.map(restyle)
				}
				observeChoice()
			}
		}
	}
}
