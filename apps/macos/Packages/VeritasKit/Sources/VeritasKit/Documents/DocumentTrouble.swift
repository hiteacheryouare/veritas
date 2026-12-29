import Foundation

/// A problem with the budget's file that can lose work. The window asks about it before
/// anything else (design/layouts.md §12). Two versions of one file are a `DocumentConflict`.
public struct DocumentTrouble: Identifiable, Hashable, Sendable {
	public let id: UUID
	public var notice: DocumentNotice
	public var state: SaveState?
	/// Saving works again by itself, such as when a drive comes back.
	public var isCleared = false
	/// The last time the person asked to save again and it failed.
	public var triedAt: Date?

	public init(id: UUID = UUID(), notice: DocumentNotice, state: SaveState?) {
		self.id = id
		self.notice = notice
		self.state = state
	}

	public var title: String { isCleared ? DocumentWords.Trouble.clearedTitle : DocumentWords.Trouble.title(notice) }
	public var message: String { isCleared ? DocumentWords.Trouble.clearedMessage : DocumentWords.Trouble.message(notice) }

	/// Closing now would leave work behind: changes the file lacks, or the whole budget once its file is deleted.
	public var asksBeforeClosing: Bool { isDeleted || state?.unsavedChanges != 0 }

	/// Nothing opens the budget again once its window closes, so only Close Budget closes it, after asking.
	public var isDeleted: Bool {
		if case .deleted = notice { !isCleared } else { false }
	}

	/// The file name a save panel suggests.
	public var name: String {
		switch notice {
		case .changedOnDisk(let name), .diverged(_, let name), .cloudConflict(let name), .inTrash(let name), .saveFailed(let name, _), .missing(let name), .deleted(let name), .replaced(let name), .writtenAgain(let name, _, _): name
		case .renamed(_, let new, _): new
		}
	}
}
