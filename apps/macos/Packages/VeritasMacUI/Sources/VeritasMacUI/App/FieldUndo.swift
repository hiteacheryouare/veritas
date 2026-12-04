import AppKit
import Observation

/// While a text field is editing and has typing to undo, ⌘Z belongs to it,
/// so the Edit menu shows its own titles ("Undo Typing") instead of the
/// budget's. Checked after every event, the way AppKit validates menus.
@MainActor
@Observable
final class FieldUndo {
	static let shared = FieldUndo()

	private(set) var undoTitle: String?
	private(set) var redoTitle: String?
	@ObservationIgnored private var observer: NSObjectProtocol?

	private init() {
		observer = NotificationCenter.default.addObserver(forName: NSApplication.didUpdateNotification, object: nil, queue: .main) { _ in
			MainActor.assumeIsolated { FieldUndo.shared.refresh() }
		}
	}

	/// The editing field's undo manager when it can step the way asked.
	static func manager(redo: Bool) -> UndoManager? {
		guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView, let manager = editor.undoManager else { return nil }
		return (redo ? manager.canRedo : manager.canUndo) ? manager : nil
	}

	private func refresh() {
		let undo = Self.manager(redo: false)?.undoMenuItemTitle
		let redo = Self.manager(redo: true)?.redoMenuItemTitle
		if undo != undoTitle { undoTitle = undo }
		if redo != redoTitle { redoTitle = redo }
	}
}
