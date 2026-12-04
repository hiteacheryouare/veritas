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
		let stretches = (0..<count).map(LaunchClock.letter)
		#expect(stretches.first?.lowerBound == 0.5, "the V starts once the coin is mostly drawn")
		#expect(zip(stretches, stretches.dropFirst()).allSatisfy { $0.lowerBound < $1.lowerBound })
		#expect(abs((stretches.last?.upperBound ?? 0) - 1) < 1e-9, "the s ends the clock")
		#expect(LaunchClock.stage(LaunchClock.dollarFill.upperBound, LaunchClock.dollarFill) == 1)
		#expect(LaunchClock.outerRing.upperBound < LaunchClock.dollarFill.upperBound, "the rings draw before the $ fills")
	}

	/// Ryan saw the wordmark stutter: each letter used to start fast on its own
	/// eased stretch, so the wipe sped up again at every letter, 11 times a second.
	@Test func theWipeSlowsSmoothlyAndNeverSpeedsUpAgainAtALetter() {
		let frames = Int(Motion.Duration.launchDrawOn * 60)
		let edges = (0...frames).map { LaunchClock.wipeEdge(Double($0) / Double(frames)) }
		let letters = BrandPath.wordmark.boundingRect
		#expect(edges.first == letters.minX, "it waits at the V's left edge")
		#expect(abs((edges.last ?? 0) - letters.maxX) < 1e-6, "and ends at the s's right edge")
		let steps = zip(edges, edges.dropFirst()).map { $1 - $0 }.drop { $0 == 0 }
		#expect(steps.allSatisfy { $0 >= 0 }, "it never moves back")
		#expect(zip(steps, steps.dropFirst()).allSatisfy { $1 <= $0 * 1.05 }, "it starts at full pace and only slows, give or take the curve's own peak")
		#expect((steps.max() ?? .infinity) < letters.width / Double(BrandPath.glyphs.count) / 2, "no frame jumps half a letter")
	}

	@Test func everyPartHasArrivedAtTheEndOfTheClock() {
		let parts = [LaunchClock.outerRing, LaunchClock.innerRing, LaunchClock.dollarLine, LaunchClock.dollarFill, LaunchClock.appear]
			+ (0..<7).map(LaunchClock.letter)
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
