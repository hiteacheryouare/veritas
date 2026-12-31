/// The workspace banner for a failed snapshot. An open or hourly snapshot's
/// problem clears with the next good snapshot. The import
/// snapshot's lasts the session, so it names that copy instead.
public enum SnapshotWords {
	public static let restoreMessage = "The budget goes back to how it was then. We take a snapshot of it as it is now first, and it shows in this list as “Before a restore”."
	public static func banner(problem: String, fromImport: Bool) -> String {
		fromImport
			? "We couldn't take a snapshot of this budget as it was imported. Keep the file you imported in case you want to go back to it."
			: "We couldn't take a snapshot of this budget, and we'll try again after your next change. If this Mac's drive is full, free up some space."
	}
}
