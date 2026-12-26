/// The workspace banner for a failed snapshot. An open or hourly snapshot's
/// problem clears with the next good snapshot. The import
/// snapshot's lasts the session, so it names that copy instead.
public enum SnapshotWords {
	public static func banner(problem: String, fromImport: Bool) -> String {
		fromImport
			? "We couldn't take a snapshot of this budget as it was imported. Keep the file you imported in case you want to go back to it."
			: "We couldn't take a snapshot of this budget. Check that this Mac has free space, and we'll try again after your next change."
	}
}
