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

/// What autosave's timer reads and waits on. Tests pass one they move by hand.
public struct SaveClock: Sendable {
	public let now: @Sendable () -> ContinuousClock.Instant
	public let sleep: @Sendable (ContinuousClock.Instant) async throws -> Void

	public init(now: @escaping @Sendable () -> ContinuousClock.Instant, sleep: @escaping @Sendable (ContinuousClock.Instant) async throws -> Void) {
		self.now = now
		self.sleep = sleep
	}

	public static let system = SaveClock(now: { ContinuousClock.now }, sleep: { try await Task.sleep(until: $0, clock: .continuous) })
}

/// Runs a document's saves on the schedule, off the main thread: after
/// commits, and at once on close, quit and before an export.
public actor Autosave {
	private let saver: DocumentSaver
	private let clock: SaveClock
	private var schedule = SaveSchedule()
	private(set) var timer: Task<Void, Never>?
	/// The save running now. Only one runs at a time.
	private var running: Task<SaveOutcome, Never>?
	private let reported: @Sendable (SaveOutcome, DocumentNotice?) -> Void
	/// Counted on the thread that committed, so a flush right after a commit
	/// never misses it.
	private let commits = Locked(0)
	private var commitsSeen = 0
	private var commitsSaved = 0
	/// The working copy came with commits the file lacked, which nothing counted.
	private var carriesUncounted = false
	private var finished = false

	public init(saver: DocumentSaver, clock: SaveClock = .system, reported: @escaping @Sendable (SaveOutcome, DocumentNotice?) -> Void = { _, _ in }) {
		self.saver = saver
		self.clock = clock
		self.reported = reported
	}

	public var hasUnsaved: Bool { schedule.hasUnsaved }

	/// How many changes the file lacks, `nil` when some were made before this window opened.
	public var unsavedChanges: Int? { carriesUncounted ? nil : max(commits.value - commitsSaved, 0) }

	/// Whether the working copy may hold anything the file lacks: a commit
	/// not yet counted, one not yet saved, or a save under way.
	public func holdsUnsavedWork() -> Bool {
		catchUp()
		return schedule.hasUnsaved || running != nil
	}

	/// Called from the core's change listener, on whichever thread committed.
	public nonisolated func noteCommit() {
		commits.update { $0 += 1 }
		Task { await catchUp() }
	}

	public func committed() {
		schedule.committed(at: clock.now())
		reschedule()
	}

	/// The working copy holds commits from before this window that the file
	/// lacks, as a crash or a stopped save leaves it.
	public func carryUnsaved(uncounted: Bool = true) {
		if uncounted { carriesUncounted = true }
		schedule.committed(at: clock.now())
	}

	private func catchUp() {
		let counted = commits.value
		guard counted > commitsSeen else { return }
		commitsSeen = counted
		committed()
	}

	/// Waits for a save already running, then saves again if anything is
	/// still unsaved: on close, quit and before an export.
	@discardableResult
	public func flush() async -> SaveOutcome? {
		catchUp()
		timer?.cancel()
		timer = nil
		var outcome = await running?.value
		catchUp()
		timer?.cancel()
		timer = nil
		if schedule.hasUnsaved {
			outcome = await saveNow()
		}
		return outcome
	}

	/// Saves now whatever the schedule says, as the first save after a crash
	/// does, once any save already running is done.
	@discardableResult
	public func saveNow() async -> SaveOutcome {
		while let running {
			_ = await running.value
		}
		let save = Task { await saveAlone() }
		running = save
		return await save.value
	}

	private func saveAlone() async -> SaveOutcome {
		let started = clock.now()
		let counted = commits.value
		let outcome = await saver.save()
		let notice = await saver.notice
		running = nil
		if case .saved = outcome {
			schedule.saved(startedAt: started)
			commitsSaved = counted
			carriesUncounted = false
			reschedule()
		}
		reported(outcome, notice)
		return outcome
	}

	/// Called once the window refuses commands, so no commit can come after
	/// it: whether the file lacks anything the working copy holds. Nothing
	/// is saved or scheduled again.
	public func closeOut() -> Bool {
		finished = true
		let counted = commits.value
		if counted > commitsSeen {
			commitsSeen = counted
			schedule.committed(at: clock.now())
		}
		timer?.cancel()
		timer = nil
		return schedule.hasUnsaved || running != nil
	}

	private func reschedule() {
		timer?.cancel()
		guard !finished, let due = schedule.due else {
			timer = nil
			return
		}
		let clock = clock
		timer = Task { [weak self] in
			try? await clock.sleep(due)
			await self?.fire()
		}
	}

	/// A save already running reschedules once it lands, so the timer never
	/// starts a second one beside it. The timer may be cancelled between its
	/// sleep and this call, by a reschedule or by `closeOut`; both run on
	/// this actor, so asking here can't miss one.
	private func fire() async {
		guard !Task.isCancelled else { return }
		timer = nil
		guard schedule.hasUnsaved, running == nil else { return }
		await saveNow()
	}
}
