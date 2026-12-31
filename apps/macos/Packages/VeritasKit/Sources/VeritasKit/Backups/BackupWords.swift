/// What the window says about backups and the working copies on this Mac.
public enum BackupWords {
	public static let folderBanner = "Backups can't run until you choose a folder for them."
	public static let folderBannerAction = "Choose Folder"
	public static let folderUnavailable = "We can't reach the backup folder. If it's on a drive that isn't connected, connect it, or choose another folder."
	public static let defaultFolderName = "Veritas Backups"
	public static let showSettings = "Show Settings"
	/// EXA-13: said once, where backups are set up, because a backup runs without asking.
	public static let contents = "Each backup is a .veritas copy of the budget and an Actual export of it, and both include any suggestions from your AI app, pictures you uploaded, saved CSV mappings, statement packets and the cards in your Wallet. Gift and transit card numbers, PINs and card pictures go only into the .veritas copy, where the numbers and PINs are encrypted. Settings kept on this Mac aren't backed up."

	public static func lastBackupFailed(_ problem: String) -> String {
		"We couldn't back up this budget. \(ErrorPresentation.sentence(problem))"
	}

	public enum Storage {
		public static let title = "Budgets on this Mac"
		public static let empty = "No budgets on this Mac yet"
		public static let notFound = "Can't be found"
		public static let showInFinder = "Show in Finder"
		public static let remove = "Remove from This Mac"
		public static let removeConfirm = "Remove"
		public static let watchTitle = "Watch the budget's folder"
		public static let watchDetail = "For a budget you open on more than one Mac. We can then tell when it's open on another Mac, pick up changes saved there and find the copies made when two Macs save at once."
		public static let watchChoose = "Choose Folder…"

		public static func watching(_ folder: String) -> String {
			"Watching \(folder) for changes from your other Macs."
		}

		public static func removeTitle(_ name: String) -> String {
			"Remove \(name) from this Mac?"
		}

		public static func removeUnsavedMessage(_ name: String) -> String {
			"\(name).veritas can't be found, and this Mac's copy has changes that were never saved to it. Removing the copy deletes those changes for good."
		}

		public static func removeMessage(_ name: String) -> String {
			"This deletes this Mac's copy of \(name) and its snapshots. \(name).veritas stays where it is."
		}
	}
}
