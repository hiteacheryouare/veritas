/// The workspace banner for a failed snapshot. An open or hourly snapshot's
/// problem clears with the next good snapshot, so "the last" stays true; the
/// import snapshot's lasts the session, so it names that copy instead.
public enum SnapshotWords {
	public static func banner(problem: String, fromImport: Bool) -> String {
		fromImport
			? "We couldn't save the snapshot taken when you imported this budget. \(problem)"
			: "We couldn't take the latest snapshot of this budget. \(problem)"
	}
}
