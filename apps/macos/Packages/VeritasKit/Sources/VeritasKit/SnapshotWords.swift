/// The workspace banner for a failed snapshot. An open or hourly snapshot's
/// problem clears with the next good snapshot. The import
/// snapshot's lasts the session, so it names that copy instead.
public enum SnapshotWords {
	public static let restoreMessage = "The budget goes back to how it was then. To undo it, restore “Before a restore” from this list."
	public static func banner(problem: String, fromImport: Bool) -> String {
		fromImport
			? "We couldn't take a snapshot of this budget as it was imported. Keep the file you imported in case you want to go back to it."
			: "We couldn't take a snapshot of this budget, and we'll try again after your next change. If this Mac's drive is full, free up some space."
	}
}
