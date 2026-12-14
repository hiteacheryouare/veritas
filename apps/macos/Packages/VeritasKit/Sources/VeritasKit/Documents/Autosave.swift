import Foundation

/// When the next save is due (D85 section 1): about 2 seconds after the last
/// commit, and never more than 30 seconds after the first one it hasn't saved.
public struct SaveSchedule: Hashable, Sendable {
	public static let quiet = Duration.seconds(2)
	public static let longest = Duration.seconds(30)

	public private(set) var firstUnsaved: ContinuousClock.Instant?
	public private(set) var lastCommit: ContinuousClock.Instant?

	public init() {}

	public var hasUnsaved: Bool { firstUnsaved != nil }

	public mutating func committed(at instant: ContinuousClock.Instant) {
		if firstUnsaved == nil { firstUnsaved = instant }
		lastCommit = instant
	}

	public var due: ContinuousClock.Instant? {
		guard let firstUnsaved, let lastCommit else { return nil }
		return min(lastCommit + Self.quiet, firstUnsaved + Self.longest)
	}

	/// A save that wrote the working copy as it was at `started` landed.
	/// Commits after that moment are still unsaved, and the 30 seconds for
	/// them run from then.
	public mutating func saved(startedAt started: ContinuousClock.Instant) {
		guard let lastCommit, lastCommit > started else {
			firstUnsaved = nil
			lastCommit = nil
			return
		}
		firstUnsaved = started
	}
}

/// Runs a document's saves on the schedule, off the main thread: after
/// commits, and at once on close, quit and before an export.
public actor Autosave {
	private let saver: DocumentSaver
	private let clock = ContinuousClock()
	private var schedule = SaveSchedule()
	private var timer: Task<Void, Never>?
	private let reported: @Sendable (SaveOutcome, DocumentNotice?) -> Void
	/// Counted on the thread that committed, so a flush right after a commit
	/// never misses it.
	private let commits = Locked(0)
	private var commitsSeen = 0

	public init(saver: DocumentSaver, reported: @escaping @Sendable (SaveOutcome, DocumentNotice?) -> Void = { _, _ in }) {
		self.saver = saver
		self.reported = reported
	}

	public var hasUnsaved: Bool { schedule.hasUnsaved }

	/// Called from the core's change listener, on whichever thread committed.
	public nonisolated func noteCommit() {
		commits.update { $0 += 1 }
		Task { await catchUp() }
	}

	public func committed() {
		schedule.committed(at: clock.now)
		reschedule()
	}

	private func catchUp() {
		let counted = commits.value
		guard counted > commitsSeen else { return }
		commitsSeen = counted
		committed()
	}

	/// Saves now if anything is unsaved, waiting for a save already running.
	@discardableResult
	public func flush() async -> SaveOutcome? {
		catchUp()
		timer?.cancel()
		timer = nil
		guard schedule.hasUnsaved else { return nil }
		return await saveNow()
	}

	/// Saves now whatever the schedule says, as the first save after a crash does.
	@discardableResult
	public func saveNow() async -> SaveOutcome {
		let started = clock.now
		let outcome = await saver.save()
		if case .saved = outcome {
			schedule.saved(startedAt: started)
			reschedule()
		}
		reported(outcome, await saver.notice)
		return outcome
	}

	private func reschedule() {
		timer?.cancel()
		guard let due = schedule.due else {
			timer = nil
			return
		}
		let clock = clock
		timer = Task { [weak self] in
			try? await Task.sleep(until: due, clock: clock)
			guard !Task.isCancelled else { return }
			await self?.fire()
		}
	}

	private func fire() async {
		timer = nil
		guard schedule.hasUnsaved else { return }
		await saveNow()
	}
}
