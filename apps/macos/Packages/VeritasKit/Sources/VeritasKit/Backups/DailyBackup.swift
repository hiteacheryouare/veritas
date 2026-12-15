import Foundation

/// Decides when the daily backup runs: the first time a budget is opened or
/// saved on a local day (D85 section 5, Ryan 2026-12-14). Nothing runs while
/// Veritas is closed, and nothing waits for it: a trigger starts the run and
/// returns, so editing and saving never block on a backup.
public actor DailyBackup {
	private let today: @Sendable () -> String
	private let run: @Sendable (String) async -> Bool
	private var settledDay: String?
	private var running: Task<Void, Never>?

	/// `run` gets the local day the trigger saw and answers whether the day
	/// is settled: the backup ran, or was already there. An answer of
	/// `false` (no folder yet, the drive isn't connected) leaves the day
	/// open, so the next open or save tries again.
	public init(
		today: @escaping @Sendable () -> String = { WorkspaceModel.today() },
		run: @escaping @Sendable (String) async -> Bool
	) {
		self.today = today
		self.run = run
	}

	/// Called after a save and when a budget opens, from any thread.
	public nonisolated func noteOpenOrSave() {
		Task { await fire() }
	}

	/// Starts the day's run unless it's settled or already running. Returns
	/// the run so a test can wait for it.
	@discardableResult
	public func fire() -> Task<Void, Never>? {
		let day = today()
		guard settledDay != day, running == nil else { return running }
		let task = Task { [run] in
			let settled = await run(day)
			self.finished(day, settled: settled)
		}
		running = task
		return task
	}

	private func finished(_ day: String, settled: Bool) {
		running = nil
		if settled { settledDay = day }
	}
}
