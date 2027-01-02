import Accessibility
import CoreGraphics
import Foundation
import VeritasCore

/// The long jobs a window has going, and the last file it saved, for the strip at the bottom of the window.
@MainActor @Observable
public final class WorkingJobs {
	@MainActor @Observable
	public final class Job: Identifiable {
		public nonisolated let id = UUID()
		public let line: String
		public let canCancel: Bool
		public let meter = WorkMeter()
		public fileprivate(set) var isShown = false
		/// Set once the job has saved a file, which is then all it shows.
		public fileprivate(set) var saved: Saved?
		fileprivate var isOver = false
		@ObservationIgnored fileprivate var timer: Task<Void, Never>?
		@ObservationIgnored fileprivate var shownAt: ContinuousClock.Instant?

		fileprivate init(_ line: String, canCancel: Bool) {
			self.line = line
			self.canCancel = canCancel
		}

		/// Nothing left to cancel, though the job may still show for a moment.
		public var isStopping: Bool { isOver || meter.isStopped }

		public func cancel() {
			if canCancel, !isStopping { meter.stop() }
		}
	}

	public struct Saved: Equatable {
		public let line: String
		public let file: URL
		public let page: SavedPage?

		public init(_ file: URL, page: SavedPage? = nil) {
			line = WorkingWords.saved(file.lastPathComponent)
			self.file = file
			self.page = page
		}
	}

	/// The first page of a saved statement, and what its seal says.
	public struct SavedPage: Equatable {
		public let picture: CGImage?
		public let budget: String
		public let year: String

		public init(picture: CGImage?, budget: String, year: String) {
			self.picture = picture
			self.budget = budget
			self.year = year
		}
	}

	public struct Timing: Sendable {
		/// A job shorter than this never shows.
		let noticeable: Duration
		/// Once shown, a job stays this long.
		let minimum: Duration
		/// A job longer than this is said aloud as well.
		let spoken: Duration
		/// How long a saved file stays when the pointer isn't over it.
		let saved: Duration

		public init(noticeable: Duration = .milliseconds(400), minimum: Duration = .milliseconds(400), spoken: Duration = .milliseconds(1_200), saved: Duration = .seconds(6)) {
			self.noticeable = noticeable
			self.minimum = minimum
			self.spoken = spoken
			self.saved = saved
		}
	}

	private(set) var jobs: [Job] = []
	@ObservationIgnored private let timing: Timing
	@ObservationIgnored private let say: (String) -> Void

	public var shown: [Job] { jobs.filter(\.isShown) }

	/// The pointer is over the strip, so a saved file stays.
	public var isHovered = false {
		didSet { if oldValue, !isHovered { jobs.filter { $0.saved != nil }.forEach(expire) } }
	}

	/// `say` is what VoiceOver hears.
	public init(timing: Timing = Timing(), say: @escaping (String) -> Void = { AccessibilityNotification.Announcement($0).post() }) {
		self.timing = timing
		self.say = say
	}

	/// Runs `work` as a job. A file it gives to `saving` stays on the strip with Show in Finder.
	public func run<T>(
		_ line: String, canCancel: Bool = true, saving: (T) -> Saved? = { _ in nil }, _ work: @MainActor (WorkMeter) async throws -> T
	) async throws -> T {
		let job = begin(line, canCancel: canCancel)
		do {
			let value = try await job.meter.measure { try await work(job.meter) }
			if let saved = saving(value) { show(saved, by: job) } else { end(job) }
			return value
		} catch {
			end(job, saying: job.meter.isStopped ? WorkingWords.cancelled : nil)
			throw error
		}
	}

	/// For work that has to finish once it starts. Pair it with `end`.
	public func begin(_ line: String, canCancel: Bool = false) -> Job {
		let job = Job(line, canCancel: canCancel)
		jobs.append(job)
		let (wait, spoken, say) = (timing.noticeable, timing.spoken, say)
		job.timer = Task { [weak job] in
			guard (try? await Task.sleep(for: wait)) != nil else { return }
			job?.shownAt = .now
			job?.isShown = true
			guard (try? await Task.sleep(for: max(spoken - wait, .zero))) != nil else { return }
			say(line)
		}
		return job
	}

	/// `outcome` is what VoiceOver hears of a job that showed. A failure says so itself.
	public func end(_ job: Job, saying outcome: String? = WorkingWords.finished) {
		job.timer?.cancel()
		job.isOver = true
		if job.shownAt != nil, let outcome { say(outcome) }
		let left = job.shownAt.map { timing.minimum - (.now - $0) } ?? .zero
		guard left > .zero else { return remove(job) }
		job.timer = Task { [weak self, weak job] in
			guard (try? await Task.sleep(for: left)) != nil, let job else { return }
			self?.remove(job)
		}
	}

	/// A file saved by something too quick to be a job.
	public func show(_ saved: Saved) {
		let job = Job(saved.line, canCancel: false)
		jobs.append(job)
		show(saved, by: job)
	}

	public func dismiss(_ job: Job) {
		if job.saved != nil { remove(job) }
	}

	private func show(_ saved: Saved, by job: Job) {
		jobs.filter { $0.saved != nil }.forEach(remove)
		job.isOver = true
		job.saved = saved
		job.isShown = true
		say(saved.line)
		expire(job)
	}

	private func expire(_ job: Job) {
		job.timer?.cancel()
		let stay = timing.saved
		job.timer = Task { [weak self, weak job] in
			guard (try? await Task.sleep(for: stay)) != nil, let self, let job, !isHovered else { return }
			remove(job)
		}
	}

	private func remove(_ job: Job) {
		job.timer?.cancel()
		jobs.removeAll { $0 === job }
		if shown.isEmpty { isHovered = false }
	}
}

public enum WorkingWords {
	public static let cancel = "Cancel"
	public static let showInFinder = BackupWords.Storage.showInFinder
	public static let undoing = "Undoing the last change"
	public static let redoing = "Redoing the last change"
	public static let importing = "Importing"
	public static let finished = "Finished"
	public static let cancelled = "Cancelled"
	public static let checkingBudget = "Checking the budget"

	public static func exporting(_ name: String) -> String { "Exporting \(name)" }
	public static func deleting(_ name: String) -> String { "Deleting \(name)" }
	public static func saved(_ file: String) -> String { "Saved \(file)" }
	public static func opened(_ name: String) -> String { "\(name) is open" }
}
