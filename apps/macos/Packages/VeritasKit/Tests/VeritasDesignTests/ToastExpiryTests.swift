import Foundation
import Testing
@testable import VeritasDesign

/// design/system.md §5, Toasts: the undo toast leaves on its own after its
/// time, and a pointer resting on it keeps it until the pointer moves off.
/// Time here is a clock the test moves by hand, so a loaded runner can't stretch it.
@MainActor
struct ToastExpiryTests {
	private let time = Duration.seconds(Motion.Duration.toast)
	private let tick = Duration.milliseconds(1)

	@Test func aToastNobodyPointsAtLeavesAndAPointedAtOneWaitsForThePointer() async throws {
		let clock = ManualClock()
		let untouched = ToastCenter(clock: clock)
		let pointedAt = ToastCenter(clock: clock)
		var undone = 0
		untouched.show("Deleted 1 transaction") { undone += 1 }
		pointedAt.show("Deleted 2 transactions") { undone += 1 }
		pointedAt.isHovered = true
		try #require(await clock.untilSleeping(2))

		clock.advance(by: time - tick)
		#expect(untouched.current != nil, "it stays for all of its \(Motion.Duration.toast) seconds")
		clock.advance(by: tick)
		await untouched.expiry?.value
		await pointedAt.expiry?.value
		#expect(untouched.current == nil, "the toast left after \(Motion.Duration.toast) seconds")
		#expect(pointedAt.current?.message == "Deleted 2 transactions", "the pointer kept it")

		pointedAt.isHovered = false
		try #require(await clock.untilSleeping(1))
		clock.advance(by: time - tick)
		#expect(pointedAt.current != nil, "moving the pointer off starts its time over")
		clock.advance(by: tick)
		await pointedAt.expiry?.value
		#expect(pointedAt.current == nil, "then it leaves")
		#expect(undone == 0, "leaving on its own undoes nothing")
	}

	@Test func aToastBehindADialogWaitsForItToClose() async throws {
		let clock = ManualClock()
		let toasts = ToastCenter(clock: clock)
		toasts.isCovered = true
		toasts.show("Deleted the rate") {}
		try #require(await clock.untilSleeping(1))
		clock.advance(by: time)
		await toasts.expiry?.value
		#expect(toasts.current != nil, "nobody could reach its Undo")

		toasts.isCovered = false
		try #require(await clock.untilSleeping(1))
		clock.advance(by: time - tick)
		#expect(toasts.current != nil, "its time starts when the dialog closes")
		clock.advance(by: tick)
		await toasts.expiry?.value
		#expect(toasts.current == nil)
	}

	@Test func aToastThatHoldsItsPlaceHoldsItForItsOwnChangeOnly() {
		let toasts = ToastCenter()
		toasts.show("Deleted the rate and turned off interest for Savings", tag: 4, holdsPlace: true) {}
		#expect(toasts.isHeld(for: 4) && !toasts.isHeld(for: 5))
		toasts.clear(unlessTagged: 5)
		#expect(!toasts.isHeld(for: 4))
		toasts.show("Deleted the rate", tag: 4) {}
		#expect(!toasts.isHeld(for: 4))
	}

	@Test func aNewToastStartsItsOwnTime() async throws {
		let clock = ManualClock()
		let toasts = ToastCenter(clock: clock)
		toasts.show("Deleted 1 transaction") {}
		try #require(await clock.untilSleeping(1))
		clock.advance(by: time - .seconds(2))

		let first = toasts.expiry
		toasts.show("Archived Groceries") {}
		try #require(await clock.untilSleeping(1))
		clock.advance(by: .seconds(3))
		await first?.value
		#expect(toasts.current?.message == "Archived Groceries", "the first toast's time doesn't end the second")

		clock.advance(by: time - .seconds(3))
		await toasts.expiry?.value
		#expect(toasts.current == nil)
	}
}

/// A clock that moves only when `advance(by:)` says so.
private final class ManualClock: Clock, @unchecked Sendable {
	struct Instant: InstantProtocol {
		let offset: Duration

		func advanced(by duration: Duration) -> Self { Self(offset: offset + duration) }
		func duration(to other: Self) -> Duration { other.offset - offset }
		static func < (lhs: Self, rhs: Self) -> Bool { lhs.offset < rhs.offset }
	}

	private let lock = NSLock()
	private var current = Instant(offset: .zero)
	private var sleepers: [UUID: (deadline: Instant, wake: CheckedContinuation<Void, any Error>)] = [:]

	var now: Instant { lock.withLock { current } }
	var minimumResolution: Duration { .zero }

	func sleep(until deadline: Instant, tolerance: Duration?) async throws {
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

	func advance(by duration: Duration) {
		let due = lock.withLock {
			current = current.advanced(by: duration)
			let due = sleepers.filter { $0.value.deadline <= current }
			for id in due.keys { sleepers.removeValue(forKey: id) }
			return due.values.map(\.wake)
		}
		for wake in due { wake.resume() }
	}

	/// Waits for `count` tasks to be asleep on this clock, so an advance reaches them.
	func untilSleeping(_ count: Int) async -> Bool {
		let end = ContinuousClock.now + .seconds(60)
		while lock.withLock({ sleepers.count }) < count, ContinuousClock.now < end {
			try? await Task.sleep(for: .milliseconds(1))
		}
		return lock.withLock { sleepers.count } >= count
	}
}
