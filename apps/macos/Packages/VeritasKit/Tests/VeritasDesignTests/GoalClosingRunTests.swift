import Testing
@testable import VeritasDesign

struct GoalClosingRunTests {
	@Test func theBrightPointRunsTheLastStretchAndTheRingClosesOnce() {
		let start = GoalClosingRun.frame(at: 0, from: 0.82)
		#expect(start.fraction == 0.82 && start.head == 1 && start.check == 0)
		var last = start.fraction
		for time in stride(from: 0.0, through: GoalClosingRun.run, by: 0.02) {
			let frame = GoalClosingRun.frame(at: time, from: 0.82)
			#expect(frame.fraction >= last && frame.fraction <= 1, "the ring only closes, and never past full")
			#expect(frame.head == 1 && frame.ripple == nil && frame.swell == 0)
			last = frame.fraction
		}
		#expect(GoalClosingRun.frame(at: GoalClosingRun.run, from: 0.82).fraction == 1)
	}

	@Test func onceClosedTheRingSwellsOnceRipplesOnceAndTheCheckDrawsItself() {
		let swells = stride(from: GoalClosingRun.run, to: GoalClosingRun.duration, by: 0.01).map { GoalClosingRun.frame(at: $0, from: 0.5) }
		let peak = swells.map(\.swell).max() ?? 0
		#expect(peak > 0.95 && peak <= 1)
		#expect(swells.last?.swell == 0, "the swell settles back")
		let ripples = swells.compactMap(\.ripple)
		#expect(!ripples.isEmpty)
		#expect(zip(ripples, ripples.dropFirst()).allSatisfy { $1.spread >= $0.spread && $1.opacity <= $0.opacity }, "one ripple, spreading and fading")
		let checks = swells.map(\.check)
		#expect(zip(checks, checks.dropFirst()).allSatisfy { $1 >= $0 })
		#expect(checks.last == 1)
	}

	@Test func everythingHasSettledByTheEnd() {
		let end = GoalClosingRun.frame(at: GoalClosingRun.duration, from: 0.3)
		#expect(end == GoalClosingRun.Frame(fraction: 1, head: 0, swell: 0, ripple: nil, check: 1))
		#expect(GoalClosingRun.run + GoalClosingRun.rippleLength <= GoalClosingRun.duration)
		#expect(GoalClosingRun.run + GoalClosingRun.checkLength <= GoalClosingRun.duration)
	}
}
