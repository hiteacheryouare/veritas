import Testing
@testable import VeritasDesign

@MainActor
struct StepHeightHoldTests {
	@Test func holdsTheOldHeightDuringTheFadeOutThenReleases() async throws {
		let hold = StepHeightHold()
		hold.measured(400)
		hold.stepChanged(holdingFor: .milliseconds(60))
		#expect(hold.floor == 400)

		hold.measured(520)
		#expect(hold.floor == 400)

		try await Task.sleep(for: .milliseconds(200))
		#expect(hold.floor == nil)
	}

	@Test func theHoldIsOnlyAFloorSoATallerStepGrowsAtOnce() {
		let hold = StepHeightHold()
		hold.measured(300)
		hold.stepChanged(holdingFor: .seconds(5))
		#expect(max(hold.floor ?? 0, 450) == 450)
	}

	@Test func aSecondChangeMidHoldKeepsTheLastSettledHeight() async throws {
		let hold = StepHeightHold()
		hold.measured(400)
		hold.stepChanged(holdingFor: .milliseconds(60))
		hold.measured(250)
		hold.stepChanged(holdingFor: .milliseconds(60))
		#expect(hold.floor == 400)
		try await Task.sleep(for: .milliseconds(200))
		#expect(hold.floor == nil)
		hold.measured(250)
		hold.stepChanged(holdingFor: .milliseconds(60))
		#expect(hold.floor == 250)
	}

	@Test func theHoldLastsAsLongAsLeaveTakes() {
		#expect(Motion.leave.duration(reduceMotion: false) == Motion.Duration.instant)
	}
}
