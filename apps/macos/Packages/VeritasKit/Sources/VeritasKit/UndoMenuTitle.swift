import Foundation

/// The Edit menu's Undo and Redo titles, worded by Foundation's `UndoManager`
/// as every Mac app's are: "Undo Set Budget", or plain "Undo" with no name.
@MainActor
public enum UndoMenuTitle {
	/// Never given an action, so its own titles are the plain ones.
	private static let wording = UndoManager()

	public static func undo(_ name: String?) -> String {
		guard let name, !name.isEmpty else { return wording.undoMenuItemTitle }
		return wording.undoMenuTitle(forUndoActionName: name)
	}

	public static func redo(_ name: String?) -> String {
		guard let name, !name.isEmpty else { return wording.redoMenuItemTitle }
		return wording.redoMenuTitle(forUndoActionName: name)
	}
}
