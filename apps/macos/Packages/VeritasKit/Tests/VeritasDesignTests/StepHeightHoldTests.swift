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
		let hold = StepHeightHold()
		hold.stepChanged(from: 400, to: 250, holdingFor: .milliseconds(120))
		let first = hold.release
		hold.stepChanged(from: 250, to: 100, holdingFor: .milliseconds(120))
		#expect(hold.floor == 400)
		await first?.value
		#expect(hold.floor == 400)
		await hold.release?.value
		#expect(hold.floor == nil)
	}

	@Test func theHoldLastsAsLongAsLeaveTakes() {
		#expect(Motion.leave.duration(reduceMotion: false) == Motion.Duration.instant)
		#expect(Motion.leave.duration(reduceMotion: true) == 0)
	}
}
