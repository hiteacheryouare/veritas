/// What the window says about backups and the working copies on this Mac.
public enum BackupWords {
	public static let folderBanner = "Backups are off until you choose a folder."
	public static let folderBannerAction = "Choose folder"
	public static let folderUnavailable = "The backup folder isn't available. Connect it, or choose another folder."
	public static let defaultFolderName = "Veritas Backups"
	public static let showSettings = "Show settings"

	public static func lastBackupFailed(_ problem: String) -> String {
		"The last backup failed. \(problem)"
	}

	public enum Storage {
		public static let title = "Working copies on this Mac"
		public static let empty = "No working copies yet"
		public static let notFound = "Can't be found"
		public static let showInFinder = "Show in Finder"
		public static let remove = "Remove from this Mac"
		public static let removeConfirm = "Remove"

		public static func removeTitle(_ name: String) -> String {
			"Remove \(name) from this Mac?"
		}

		public static func removeUnsavedMessage(_ name: String) -> String {
			"\(name).veritas can't be found, and this Mac's copy has changes that were never saved to it. Removing the copy deletes those changes for good."
		}

		public static func removeMessage(_ name: String) -> String {
			"\(name).veritas stays where it is. This Mac's working copy and its snapshots are deleted."
		}
	}
}
