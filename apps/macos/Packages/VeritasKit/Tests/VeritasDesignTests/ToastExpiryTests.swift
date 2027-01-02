import Foundation
import Testing
import VeritasTestSupport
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
		untouched.show("Deleted 1 transaction", icon: .deleted) { undone += 1 }
		pointedAt.show("Deleted 2 transactions", icon: .deleted) { undone += 1 }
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
		toasts.show("Deleted the rate", icon: .deleted) {}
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
		toasts.show("Deleted the rate and turned off interest for Savings", icon: .deleted, tag: 4, holdsPlace: true) {}
		#expect(toasts.isHeld(for: 4) && !toasts.isHeld(for: 5))
		toasts.clear(unlessTagged: 5)
		#expect(!toasts.isHeld(for: 4))
		toasts.show("Deleted the rate", icon: .deleted, tag: 4) {}
		#expect(!toasts.isHeld(for: 4))
	}

	@Test func aNewToastStartsItsOwnTime() async throws {
		let clock = ManualClock()
		let toasts = ToastCenter(clock: clock)
		toasts.show("Deleted 1 transaction", icon: .deleted) {}
		try #require(await clock.untilSleeping(1))
		clock.advance(by: time - .seconds(2))

		let first = toasts.expiry
		toasts.show("Archived Groceries", icon: .archived) {}
		try #require(await clock.untilSleeping(1))
		clock.advance(by: .seconds(3))
		await first?.value
		#expect(toasts.current?.message == "Archived Groceries", "the first toast's time doesn't end the second")

		clock.advance(by: time - .seconds(3))
		await toasts.expiry?.value
		#expect(toasts.current == nil)
	}
}
