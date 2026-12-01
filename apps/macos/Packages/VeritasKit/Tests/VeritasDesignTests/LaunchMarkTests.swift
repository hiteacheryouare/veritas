import SwiftUI
import Testing
@testable import VeritasDesign

/// The launch logo's geometry and clocks (design/motion.md, launch).
struct LaunchMarkTests {
	@Test func theWordmarkSplitsIntoItsSevenLettersFromTheV() {
		let glyphs = BrandPath.glyphs
		#expect(glyphs.count == 7, "V e r i t a s")
		let lefts = glyphs.map(\.boundingRect.minX)
		#expect(lefts == lefts.sorted(), "in reading order")
		#expect(glyphs[0].boundingRect.minX < 1, "the V first")
		let union = glyphs.dropFirst().reduce(glyphs[0].boundingRect) { $0.union($1.boundingRect) }
		let whole = BrandPath.wordmark.boundingRect
		#expect(abs(union.minX - whole.minX) < 0.01 && abs(union.maxX - whole.maxX) < 0.01, "nothing is left out")
		#expect(abs(union.minY - whole.minY) < 0.01 && abs(union.maxY - whole.maxY) < 0.01)
		let subpaths = glyphs.map(\.subpaths.count)
		#expect(subpaths == [1, 2, 1, 2, 1, 2, 1], "the e and a keep their counters, the i its dot")
	}

	@Test func theLettersWipeInOneAfterAnotherAndFinishTheClock() {
		let count = BrandPath.glyphs.count
		let stretches = (0..<count).map { LaunchClock.letter($0, of: count) }
		#expect(stretches.first?.lowerBound == 0.5, "the V starts once the coin is mostly drawn")
		#expect(zip(stretches, stretches.dropFirst()).allSatisfy { $0.lowerBound < $1.lowerBound })
		#expect(abs((stretches.last?.upperBound ?? 0) - 1) < 1e-9, "the s ends the clock")
		#expect(LaunchClock.stage(LaunchClock.dollarFill.upperBound, LaunchClock.dollarFill) == 1)
		#expect(LaunchClock.outerRing.upperBound < LaunchClock.dollarFill.upperBound, "the rings draw before the $ fills")
	}

	@Test func everyPartHasArrivedAtTheEndOfTheClock() {
		let parts = [LaunchClock.outerRing, LaunchClock.innerRing, LaunchClock.dollarLine, LaunchClock.dollarFill, LaunchClock.appear]
			+ (0..<7).map { LaunchClock.letter($0, of: 7) }
		#expect(parts.allSatisfy { LaunchClock.stage(1, $0) == 1 })
		#expect(parts.allSatisfy { LaunchClock.stage(0, $0) == 0 })
	}

	@Test func theLaunchClocksAreBrandClocksThatFadeWithReduceMotion() {
		#expect(Motion.launch.duration == 1.2)
		#expect(Motion.launchDrawOn.duration > Motion.launch.duration)
		for motion in [Motion.launch, .launchDrawOn] {
			#expect(motion.duration(reduceMotion: true) <= Motion.Duration.fast, "\(motion.name): Reduce Motion gives a short fade")
			if case .linear = motion.curve {} else { Issue.record("\(motion.name) is an even clock") }
		}
	}
}
