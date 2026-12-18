import Foundation

/// How one trigger's run ended.
public enum DailyOutcome: Sendable, Equatable {
	/// The backup ran or was already there: nothing more for this day and folder.
	case settled
	/// Nothing was tried (no folder, backups off, another run going), so the next open or save asks again.
	case notAttempted
	/// A run that wrote nothing, or couldn't start. It's tried again on a later open or save, but not
	/// sooner than `retryAfter`, so a full disk or a read-only folder isn't re-run at every save.
	case failed
}

/// Decides when a scheduled backup runs: the first time a budget is opened or
/// saved on a local day (D85 section 5, Ryan 2026-12-14). Nothing runs while
/// Veritas is closed, and nothing waits for it: a trigger starts the run and
/// returns, so editing and saving never block on a backup. A new folder or
/// schedule is a new thing to settle, so it runs at the next open or save
/// even when the old one ran today.
public actor DailyBackup {
	private let today: @Sendable () -> String
	private let now: @Sendable () -> Date
	private let retryAfter: TimeInterval
	private let run: @Sendable (String) async -> DailyOutcome
	/// What a run depends on besides the day: the folder and the schedule,
	/// read at each trigger, so a default folder another window changed is
	/// seen at this window's next open or save.
	private let scope: @Sendable () -> String
	private var settledKey: String?
	private var failure: (key: String, at: Date)?
	private var running: Task<Void, Never>?

	public init(
		today: @escaping @Sendable () -> String = { WorkspaceModel.today() },
		now: @escaping @Sendable () -> Date = { Date() },
		retryAfter: TimeInterval = 30 * 60,
		scope: @escaping @Sendable () -> String = { "" },
		run: @escaping @Sendable (String) async -> DailyOutcome
	) {
		self.today = today
		self.now = now
		self.retryAfter = retryAfter
		self.scope = scope
		self.run = run
	}

	/// Called after a save and when a budget opens, from any thread.
	public nonisolated func noteOpenOrSave() {
		Task { await fire() }
	}

	/// Starts the run unless this day and folder are settled, it's already
	/// running, or it failed too recently. Returns the run so a test can wait for it.
	@discardableResult
	public func fire() -> Task<Void, Never>? {
		let day = today()
		let key = "\(day)|\(scope())"
		guard settledKey != key, running == nil else { return running }
		if let failure, failure.key == key, now().timeIntervalSince(failure.at) < retryAfter { return nil }
		let task = Task { [run] in
			let outcome = await run(day)
			self.finished(key, outcome)
		}
		running = task
		return task
	}

	private func finished(_ key: String, _ outcome: DailyOutcome) {
		running = nil
		switch outcome {
		case .settled:
			settledKey = key
			failure = nil
		case .failed:
			failure = (key, now())
		case .notAttempted:
			break
		}
	}
}
