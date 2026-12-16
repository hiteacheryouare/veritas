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

	public static func saveFailed(_ name: String, problem: String) -> String {
		"Veritas couldn't save \(name). \(problem)"
	}

	public static let stillOpen = "This budget is open in a window. Close it first."

	public static func unsavedWork(_ name: String) -> String {
		"This Mac's copy has changes that aren't in \(name).veritas yet. Open it to deal with them first."
	}

	public static let refusedTitle = "Can't open this budget"
}
