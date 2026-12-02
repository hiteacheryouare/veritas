import Testing
@testable import VeritasDesign

@MainActor
struct StepHeightHoldTests {
	@Test func aShorterStepHoldsTheOutgoingHeightThenReleases() async {
		let hold = StepHeightHold()
		hold.stepChanged(from: 400, to: 250, holdingFor: .milliseconds(60))
		#expect(hold.floor == 400)
		await hold.release?.value
		#expect(hold.floor == nil)
	}

	@Test func aTallerStepIsNotHeld() {
		let hold = StepHeightHold()
		hold.stepChanged(from: 250, to: 400, holdingFor: .seconds(5))
		#expect(hold.floor == nil)
	}

	@Test func aZeroLengthHoldIsSkipped() {
		let hold = StepHeightHold()
		hold.stepChanged(from: 400, to: 250, holdingFor: .zero)
		#expect(hold.floor == nil)
	}

	@Test func aSecondChangeMidHoldKeepsTheTallerHeightAndExtendsTheHold() async {
		let gates = Gates()
		let hold = StepHeightHold(wait: { _ in await gates.next() })
		hold.stepChanged(from: 400, to: 250, holdingFor: .milliseconds(120))
		let first = hold.release
		hold.stepChanged(from: 250, to: 100, holdingFor: .milliseconds(120))
		#expect(hold.floor == 400)
		await gates.open(0)
		await first?.value
		#expect(hold.floor == 400)
		await gates.open(1)
		await hold.release?.value
		#expect(hold.floor == nil)
	}

	@Test func theHoldLastsAsLongAsLeaveTakes() {
		#expect(Motion.leave.duration(reduceMotion: false) == Motion.Duration.instant)
		#expect(Motion.leave.duration(reduceMotion: true) == 0)
	}
}

/// Hands each hold's wait a gate the test opens, so the order is the test's, not the clock's.
private actor Gates {
	private var waiting: [CheckedContinuation<Void, Never>?] = []
	private var opened: Set<Int> = []

	func next() async {
		let index = waiting.count
		waiting.append(nil)
		if opened.contains(index) { return }
		await withCheckedContinuation { waiting[index] = $0 }
	}

	func open(_ index: Int) {
		opened.insert(index)
		if index < waiting.count, let continuation = waiting[index] {
			waiting[index] = nil
			continuation.resume()
		}
	}
}
