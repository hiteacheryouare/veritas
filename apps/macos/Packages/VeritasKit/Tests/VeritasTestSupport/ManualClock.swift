import Foundation

/// A clock that moves only when `advance(by:)` says so.
public final class ManualClock: Clock, @unchecked Sendable {
	public struct Instant: InstantProtocol {
		let offset: Duration

		public func advanced(by duration: Duration) -> Self { Self(offset: offset + duration) }
		public func duration(to other: Self) -> Duration { other.offset - offset }
		public static func < (lhs: Self, rhs: Self) -> Bool { lhs.offset < rhs.offset }
	}

	private let lock = NSLock()
	private var current = Instant(offset: .zero)
	private var sleepers: [UUID: (deadline: Instant, wake: CheckedContinuation<Void, any Error>)] = [:]

	public init() {}

	public var now: Instant { lock.withLock { current } }
	public var minimumResolution: Duration { .zero }

	public func sleep(until deadline: Instant, tolerance: Duration?) async throws {
		let id = UUID()
		try await withTaskCancellationHandler {
			try await withCheckedThrowingContinuation { (wake: CheckedContinuation<Void, any Error>) in
				let result: Result<Void, any Error>? = lock.withLock {
					if Task.isCancelled { return .failure(CancellationError()) }
					if deadline <= current { return .success(()) }
					sleepers[id] = (deadline, wake)
					return nil
				}
				if let result { wake.resume(with: result) }
			}
		} onCancel: {
			lock.withLock { sleepers.removeValue(forKey: id) }?.wake.resume(throwing: CancellationError())
		}
	}

	public func advance(by duration: Duration) {
		let due = lock.withLock {
			current = current.advanced(by: duration)
			let due = sleepers.filter { $0.value.deadline <= current }
			for id in due.keys { sleepers.removeValue(forKey: id) }
			return due.values.map(\.wake)
		}
		for wake in due { wake.resume() }
	}

	/// How many tasks are asleep on this clock.
	public var sleeping: Int { lock.withLock { sleepers.count } }

	/// Waits for `count` tasks to be asleep on this clock, so an advance reaches them.
	public func untilSleeping(_ count: Int) async -> Bool {
		let end = ContinuousClock.now + .seconds(60)
		while sleeping < count, ContinuousClock.now < end {
			try? await Task.sleep(for: .milliseconds(1))
		}
		return sleeping >= count
	}
}
