import SwiftUI

/// What an undo toast says happened (design/system.md §5, Toasts).
public enum ToastIcon: CaseIterable, Sendable {
	case deleted
	/// Taken off a page, or turned down.
	case removed
	/// Put out of the way with its history kept: archived, closed, ended or put away.
	case archived
	/// Posted, marked paid, approved or saved.
	case done
	case moved
	case budgetMoved
	/// Added, or back again.
	case added
	case changed
	case copied

	var symbol: String {
		switch self {
		case .deleted: "trash"
		case .removed: "minus.circle"
		case .archived: "archivebox"
		case .done: "checkmark.circle"
		case .moved: "arrow.right"
		case .budgetMoved: "arrow.left.arrow.right"
		case .added: "plus.circle"
		case .changed: "pencil"
		case .copied: "doc.on.doc"
		}
	}

	/// The ones with no tone are drawn in the secondary text color.
	var tone: Tone? {
		switch self {
		case .deleted: .danger
		case .done: .success
		case .moved, .budgetMoved, .added, .changed: .accent
		case .removed, .archived, .copied: nil
		}
	}
}
