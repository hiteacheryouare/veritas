import Testing
@testable import VeritasDesign

/// design/system.md §5, Toasts: the undo toast leaves on its own after its
/// time, and a pointer resting on it keeps it until the pointer moves off.
@MainActor
struct ToastExpiryTests {
	@Test func aToastNobodyPointsAtLeavesAndAPointedAtOneWaitsForThePointer() async throws {
		let untouched = ToastCenter()
		let pointedAt = ToastCenter()
		var undone = 0
		untouched.show("Deleted 1 transaction") { undone += 1 }
		pointedAt.show("Deleted 2 transactions") { undone += 1 }
		pointedAt.isHovered = true

		try await Task.sleep(for: .seconds(Motion.Duration.toast + 1))
		#expect(untouched.current == nil, "the toast left after \(Motion.Duration.toast) seconds")
		#expect(pointedAt.current?.message == "Deleted 2 transactions", "the pointer kept it")

		pointedAt.isHovered = false
		try await Task.sleep(for: .seconds(Motion.Duration.toast - 1.5))
		#expect(pointedAt.current != nil, "moving the pointer off starts its time over")
		try await Task.sleep(for: .seconds(2.5))
		#expect(pointedAt.current == nil, "then it leaves")
		#expect(undone == 0, "leaving on its own undoes nothing")
	}

	@Test func aNewToastStartsItsOwnTime() async throws {
		let toasts = ToastCenter()
		toasts.show("Deleted 1 transaction") {}
		try await Task.sleep(for: .seconds(Motion.Duration.toast - 2))
		toasts.show("Archived Groceries") {}
		try await Task.sleep(for: .seconds(3))
		#expect(toasts.current?.message == "Archived Groceries", "the first toast's time doesn't end the second")
		try await Task.sleep(for: .seconds(Motion.Duration.toast - 1))
		#expect(toasts.current == nil)
	}
}
