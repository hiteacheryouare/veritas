import Foundation

/// What the window says about a budget's `.veritas` file.
public enum DocumentWords {
	public static func copyPrompt(_ name: String) -> String {
		"This is a copy of \(name). It becomes a separate budget."
	}

	public static let copyAccept = "Open as a Separate Budget"

	public static func changedOnDisk(_ name: String) -> String {
		"\(name).veritas changed on disk, so Veritas stopped saving to it."
	}

	public static func diverged(_ copy: String, name: String) -> String {
		"\(copy).veritas has changes saved on another Mac, so Veritas stopped saving to \(name).veritas."
	}

	public static func cloudConflict(_ name: String) -> String {
		"iCloud kept another version of \(name).veritas, so Veritas stopped saving to it."
	}

	public static func damagedImport(_ name: String) -> String {
		"Veritas can't save \(name) because the imported budget failed its integrity check. Nothing was saved."
	}

	public static func notTrashed(_ name: String) -> String {
		"\(name).veritas can't be found, so it wasn't moved to the Trash."
	}

	public static func inTrash(_ name: String) -> String {
		"\(name).veritas is in the Trash, so Veritas stopped saving to it."
	}

	public static func openInTrash(_ name: String) -> String {
		"\(name).veritas is in the Trash. Move it out of the Trash to open it."
	}

	public static func notDownloaded(_ name: String) -> String {
		"\(name) hasn't finished downloading."
	}

	public static func refused(_ name: String, reason: String) -> String {
		"Veritas can't open \(name) because \(reason)."
	}

	public static func missing(_ name: String) -> String {
		"Veritas can't find \(name).veritas. It may have been moved or deleted."
	}

	public static func missingWhileOpen(_ name: String) -> String {
		"\(name).veritas and its folder are gone, so Veritas can't save it there."
	}

	public static let saveElsewhere = "Save As…"

	public static func saveFailed(_ name: String, problem: String) -> String {
		"Veritas couldn't save \(name). \(problem)"
	}

	public static let stillOpen = "This budget is open in a window. Close it first."

	public static func saveAsOverAVersion(_ file: String, name: String) -> String {
		"\(file) holds a version of \(name), so Veritas won't save over it. Choose another name."
	}

	public static func saveAsOverUnreadable(_ file: String, name: String) -> String {
		"Veritas can't read \(file). It may be a version of \(name) that hasn't finished syncing, so Veritas won't save over it. Choose another name."
	}

	public static func saveAsChanged(_ file: String) -> String {
		"\(file) changed while Veritas was saving, so it wasn't saved over. Choose Save As again."
	}

	public static let backupWhileOpenElsewhere = "Another Mac has this budget open. Back it up from that Mac."

	public static func unsavedWork(_ name: String) -> String {
		"This Mac's copy has changes that aren't in \(name).veritas yet. Open it to deal with them first."
	}

	public static let refusedTitle = "Can't open this budget"

	public static let folderQuestion = "Let Veritas watch this folder for copies made on your other Macs?"
	public static let folderAllow = "Allow"
	public static let folderDecline = "Don't Allow"
	public static let watchFolderMenu = "Watch Folder for Copies…"

	public static let renameMenu = "Rename…"
	public static let renameBudgetMenu = "Rename Budget…"
	public static let renameNameMissing = "Give the budget a name."
	public static let renameSlash = "A budget name can't contain a slash or a colon."
	public static let renamePeriod = "A budget name can't start with a period."
	public static let renameReadOnly = "This budget is read-only in this window, so it can't be renamed."

	public static func renameTaken(_ name: String) -> String {
		"There's already a file named \"\(name).veritas\" in this folder. Choose another name."
	}

	public static func renameNotWritten(_ name: String) -> String {
		"We couldn't rename \(name). Its file keeps the old name, and nothing in the budget changed."
	}

	public static let renameUnfinishedTitle = "Couldn't finish the rename"

	public static func renameFileOnly(_ name: String) -> String {
		"The file is now named \(name), but we couldn't write the new name inside the budget. We'll try again the next time we save it."
	}

	public static func renameFolderMessage(_ name: String) -> String {
		"To rename \(name), Veritas needs to use the folder it's in. Choose that folder and click Allow."
	}

	public static func folderMismatch(_ name: String) -> String {
		"That folder doesn't contain \(name)."
	}

	public static func leasePrompt(device: String, since: Date, now: Date = Date()) -> String {
		"Open on \(device) since \(moment(since, now: now))"
	}

	public static func leaseQuestion(device: String) -> String {
		"Open the budget that's open on \(device)?"
	}

	public static func leaseDetail(since: Date, now: Date = Date()) -> String {
		"It's been open there since \(moment(since, now: now)), and editing it here can leave two versions to choose between."
	}

	public static let openReadOnly = "Open Read-Only"
	public static let openAnyway = "Open Anyway"

	public static func renamed(_ old: String, to new: String, by service: String) -> String {
		"\(old) was renamed to \(new) by \(service), probably because of a conflict."
	}

	public static func conflictTitle(_ name: String) -> String {
		"Choose which version of \(name) to keep"
	}

	public static func conflictDetail(setAside: String) -> String {
		"The version you don't keep is saved as \(setAside)."
	}

	public static let conflictDetailAsking = "Veritas asks where to save the version you don't keep."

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
		"Veritas saved the other version as \(setAside), but couldn't move \(file) to the Trash. Move it there yourself."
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
