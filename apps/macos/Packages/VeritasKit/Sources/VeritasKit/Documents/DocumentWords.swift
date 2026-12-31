import Foundation

/// What the window says about a budget's `.veritas` file.
public enum DocumentWords {
	public static func copyPrompt(_ name: String) -> String {
		"This is a copy of \(name), so it opens as a separate budget."
	}

	public static func earlierFilePrompt(_ name: String, folder: String) -> String {
		"This is a copy of \(name) without the latest changes, so it opens as a separate budget. The up-to-date file is in \(endWithPeriod(folder))"
	}

	public static let copyAccept = "Open as a Separate Budget"

	public static func changedOnDisk(_ name: String) -> String {
		"Something else changed \(name).veritas, so we stopped saving to it."
	}

	public static func diverged(_ copy: String, name: String) -> String {
		"\(copy).veritas has changes saved on another Mac, so we stopped saving to \(name).veritas."
	}

	public static func cloudConflict(_ name: String) -> String {
		"iCloud kept another version of \(name).veritas, so we stopped saving to it."
	}

	public static func damagedImport(_ name: String) -> String {
		"We didn't save \(name) because the file you're importing is damaged. Export it again from the app it came from, then import the new file."
	}

	public static func notTrashed(_ name: String) -> String {
		"We can't find \(name).veritas, so we didn't move it to the Trash. If it's on a drive that isn't connected, connect it and try again."
	}

	public static func inTrash(_ name: String) -> String {
		"\(name).veritas is in the Trash, so we stopped saving to it."
	}

	public static func notPutBack(_ name: String) -> String {
		"We couldn't put \(name).veritas back where it was. Drag it out of the Trash in Finder, or save the budget somewhere else."
	}

	public static func openInTrash(_ name: String) -> String {
		"\(name).veritas is in the Trash. Move it out of the Trash to open it."
	}

	public static func notDownloaded(_ name: String) -> String {
		"\(name) hasn't finished downloading. Open it again once it has."
	}

	public static func refused(_ name: String, reason: String) -> String {
		"We can't open \(name) because \(reason)."
	}

	public static func missing(_ name: String) -> String {
		"We can't find \(name).veritas. It may have been moved or deleted. If it's on a drive that isn't connected, connect it and open the budget again."
	}

	public static func missingWhileOpen(_ name: String) -> String {
		"\(name).veritas and its folder are gone, so we can't save it there."
	}

	public static func saveFailed(_ name: String, problem: String) -> String {
		"We couldn't save \(name). \(problem)"
	}

	public static func cannotRead(_ file: String) -> String { "We couldn't read \(file)" }
	public static let cannotReadAdvice = "Check that it opens in Finder and has finished downloading, then choose it again."
	static let copyNotMade = "We couldn't set up this budget on this Mac. If the drive is full, free up some space and try again."
	static let copyNotUpdated = "We couldn't update the copy of this budget we keep on this Mac. If the drive is full, free up some space and try again."
	static let copyNotReady = "We couldn't get this budget ready to open. If your Mac's drive is full, free up some space and open it again."

	static func exportNotSaved(_ name: String) -> String {
		"We couldn't save \(name) in that folder. Export again to a folder you can save in."
	}

	/// A new budget's first save, on the step that asks where it goes.
	static func notSavedThere(_ name: String) -> String {
		"We couldn't save \(name) there. If the drive is full, free up some space, or choose another place."
	}

	static let notWritten = "We couldn't write the file. If its drive is full, free up some space and try again."

	/// The full-window takeover for a problem that can lose work (design/layouts.md §12).
	public enum Trouble {
		public static let budgetFile = "Budget file"

		public static func title(_ notice: DocumentNotice) -> String {
			switch notice {
			case .inTrash(let name): "\(name) is in the Trash"
			case .missing(let name): "We can't find \(name)"
			case .deleted(let name): "\(name) was deleted"
			case .replaced(let name): "\(name)'s file was replaced"
			default: "We can't save this budget"
			}
		}

		public static func message(_ notice: DocumentNotice) -> String {
			switch notice {
			case .inTrash(let name): "We stopped saving to \(name).veritas when it went to the Trash. Put it back, or save the budget somewhere else."
			case .missing(let name): "The folder \(name).veritas was in is missing too, so it may be on a drive that isn't connected. Connect the drive and try again, or save the budget somewhere else."
			case .deleted(let name): "The Trash was emptied with \(name).veritas in it, so there's no file to put back. Save the budget somewhere else to keep working on it."
			case .replaced(let name): "The file named \(name).veritas is now a different budget, so we didn't save over it. Put this budget's own file back and try again, or save the budget somewhere else."
			case .saveFailed(_, let problem): problem
			default: notice.message
			}
		}

		public static let safe = "Every change you've made is in the copy we keep on this Mac."

		/// `lastSaved` is nil when nothing was saved yet, `changes` when the count isn't known.
		public static func risk(notice: DocumentNotice, lastSaved: Date?, changes: Int?, now: Date = Date()) -> String {
			if case .deleted = notice { return "There's no file anymore, so this window is the only way to save the budget somewhere else." }
			if case .replaced = notice { return replacedRisk(lastSaved: lastSaved.map { moment($0, now: now) }, changes: changes) }
			let since = lastSaved.map { " made since \(moment($0, now: now))" } ?? ""
			guard let changes else { return "The file may be missing changes\(since)." }
			if changes == 0 { return "The file has everything so far, but we can't save anything new to it." }
			return changes == 1 ? "The file is missing 1 change\(since)." : "The file is missing \(changes.formatted()) changes\(since)."
		}

		private static func replacedRisk(lastSaved: String?, changes: Int?) -> String {
			switch (changes, lastSaved) {
			case (0?, _): "This budget's file had every change so far, but it isn't there anymore."
			case (1?, let since?): "The change made since \(since) isn't in any file."
			case (1?, nil): "The last change isn't in any file."
			case (let changes?, let since?): "The \(changes.formatted()) changes made since \(since) aren't in any file."
			case (let changes?, nil): "The last \(changes.formatted()) changes aren't in any file."
			case (nil, let since?): "Changes made since \(since) may not be in any file."
			case (nil, nil): "Recent changes may not be in any file."
			}
		}

		public static let tryAgain = "Try Again"
		public static func triedAgain(_ date: Date) -> String { "We tried again at \(date.formatted(date: .omitted, time: .shortened)) and still couldn't save." }
		public static let putBack = "Put Back"
		public static let saveElsewhere = "Save Somewhere Else…"
		public static let close = "Close Budget"
		public static func closeTitle(_ notice: DocumentNotice) -> String {
			if case .deleted = notice { return "Close this budget without saving it somewhere else?" }
			return "Close this budget with unsaved changes?"
		}
		public static func closeMessage(_ notice: DocumentNotice) -> String {
			if case .deleted = notice { return "Once this budget closes, we can't open it again, because its file is gone. A backup in your backup folder will still open, without the changes made after it." }
			if case .replaced(let name) = notice { return "Your changes stay in the copy we keep on this Mac, and opening \(name).veritas from the same folder brings you back here until you save the budget somewhere else or put its own file back." }
			return "Your changes stay in the copy we keep on this Mac, and we'll save them to the file the next time you open this budget. If the file is missing or in the Trash, you'll need to bring it back first."
		}
		public static let clearedTitle = "Saving works again"
		public static let clearedMessage = "The file has every change you've made."
		public static let carryOn = "Continue"
	}

	public static let stillOpen = "You can remove this budget once you close its window."

	public static func saveAsOverAVersion(_ file: String, name: String) -> String {
		"\(file) holds a version of \(name), so we won't save over it. Choose another name."
	}

	public static func saveAsOverUnreadable(_ file: String, name: String) -> String {
		"We can't read \(file), and it may be a version of \(name) that hasn't finished syncing, so we won't save over it. Choose another name."
	}

	public static func saveAsChanged(_ file: String) -> String {
		"\(file) changed while we were saving, so we didn't save over it. Save it again, or choose another name."
	}

	public static let saveAsInTrash = "That folder is in the Trash, so we can't save the budget there. Choose another place."

	public static func deletedWhileOpen(_ name: String) -> String {
		"\(name).veritas was deleted when the Trash was emptied, so we can't save to it."
	}

	public static func replacedWhileOpen(_ name: String) -> String {
		"Another budget's file replaced \(name).veritas, so we didn't save over it."
	}

	public static let backupWhileOpenElsewhere = "This budget is open on another Mac, so back it up from there."

	public static func unsavedWork(_ name: String) -> String {
		"Open the budget before you remove it, because this Mac's copy has changes that aren't in \(name).veritas yet."
	}

	public static let refusedTitle = "We can't open this budget"

	public static let folderAllow = "Allow"
	public static let watchFolderMenu = "Watch Budget Folder…"

	public static let renameMenu = "Rename…"
	public static let renameBudgetMenu = "Rename Budget…"
	public static let renameNameMissing = "Enter a name for the budget."
	public static let renameSlash = "A budget name can't contain a slash or a colon."
	public static let renamePeriod = "A budget name can't start with a period."
	public static let renameReadOnly = "This budget is read-only in this window, so it can't be renamed."

	public static func renameTaken(_ name: String) -> String {
		"There's already a file named \"\(name).veritas\" in this folder. Choose another name."
	}

	public static func renameNotWritten(_ name: String) -> String {
		"We couldn't rename \(name), so its file keeps the old name."
	}

	/// The reason only when the system named one we know.
	static func renameFailed(_ name: String, _ error: any Error) -> String {
		switch FileTrouble(error) {
		case .noPermission: "\(renameNotWritten(name)) We don't have permission to change files in its folder."
		case .readOnlyDrive: "\(renameNotWritten(name)) The drive it's on is read-only."
		case .fullDrive: "\(renameNotWritten(name)) Its drive is full, so free up some space and try again."
		case .notThere: "We couldn't rename \(name), because its file isn't there anymore."
		case nil: renameNotWritten(name)
		}
	}

	public static let renameUnfinishedTitle = "We couldn't finish renaming the budget"

	public static func renameFileOnly(_ name: String) -> String {
		"The file is now named \(name), but the budget inside it still has its old name. We'll try again the next time we save."
	}

	public static func renameFolderMessage(_ name: String) -> String {
		"To rename \(name), we need access to the folder it's in. Choose that folder and click Allow."
	}

	public static func folderMismatch(_ name: String) -> String {
		"That folder doesn't contain \(endWithPeriod(name))"
	}

	public static func leasePrompt(device: String, since: Date, now: Date = Date()) -> String {
		"Open on \(device) since \(moment(since, now: now))"
	}

	public static func leaseQuestion(device: String) -> String {
		"Open this budget while it's open on \(device)?"
	}

	public static func leaseDetail(since: Date, now: Date = Date()) -> String {
		"It's been open there since \(moment(since, now: now)), and if you edit it in both places, you'll have two versions to choose between."
	}

	public static let openReadOnly = "Open Read-Only"
	public static let openAnyway = "Open Anyway"

	public static func renamed(_ old: String, to new: String, by service: String) -> String {
		"\(old) was renamed to \(new) by \(service), probably because of a conflict."
	}

	public static func writtenAgain(_ name: String, in folder: String) -> String {
		"\(name).veritas was gone from \(folder) when we went to save, so we saved it there again with all your changes. If you moved it to another drive, the one you moved is out of date."
	}

	public static func conflictTitle(_ name: String) -> String {
		"Which version of \(name) do you want to keep?"
	}

	public static func conflictDetail(setAside: String) -> String {
		"The version you don't keep is saved as \(setAside)."
	}

	public static let conflictDetailAsking = "We'll ask where to save the version you don't keep."

	public static let keepThisOne = "Keep This One"
	public static let thisMac = "This Mac"

	public static func saved(_ date: Date?, now: Date = Date()) -> String {
		date.map { "Saved \(moment($0, now: now))" } ?? "Not saved yet"
	}

	public static func transactions(_ count: UInt64?) -> String {
		guard let count else { return "Can't be read" }
		return count == 1 ? "1 transaction" : "\(count.formatted()) transactions"
	}

	public static let otherVersionGone = "The other version is gone, so only this Mac's can be kept."

	public static func otherVersionUnreadable(_ file: String) -> String {
		"\(file) can't be read, so only this Mac's version can be kept."
	}

	public static func setAsideOverAVersion(_ file: String) -> String {
		"\(file) holds one of the two versions. Choose another name for the version you don't keep."
	}

	public static func notTrashedAfterChoice(_ file: String, setAside: String) -> String {
		"We saved the other version as \(setAside) but couldn't move \(file) to the Trash, so move it there yourself."
	}

	/// A time today, else the day and time.
	static func moment(_ date: Date, now: Date) -> String {
		Calendar.current.isDate(date, inSameDayAs: now)
			? date.formatted(date: .omitted, time: .shortened)
			: date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
	}

	/// Ryan, 2026-12-14: `{name} (not kept, {Mon d}).veritas`, then " 2", " 3"
	/// when that name is taken.
	public static func setAsideName(_ name: String, on date: Date, attempt: Int = 1) -> String {
		let day = setAsideDay.string(from: date)
		let suffix = attempt > 1 ? " \(attempt)" : ""
		return "\(name) (not kept, \(day))\(suffix).\(DocumentNames.fileExtension)"
	}

	private static let setAsideDay: DateFormatter = {
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.dateFormat = "MMM d"
		return formatter
	}()
}
