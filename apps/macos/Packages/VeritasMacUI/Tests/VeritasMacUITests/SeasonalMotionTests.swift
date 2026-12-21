import CoreGraphics
import Testing
@testable import VeritasMacUI

/// Every seasonal loop holds still under Reduce Motion and stops while its
/// window is inactive or idle (design/motion.md, Loops).
struct SeasonalMotionTests {
	private let header = CGSize(width: 252, height: 80)

	@Test func theLayersRunOnlyInAnActiveWindowWithRecentInputAndMotionOn() {
		#expect(SeasonalMotion.isRunning(reduceMotion: false, isWindowActive: true, isIdle: false))
		#expect(!SeasonalMotion.isRunning(reduceMotion: true, isWindowActive: true, isIdle: false))
		#expect(!SeasonalMotion.isRunning(reduceMotion: false, isWindowActive: false, isIdle: false))
		#expect(!SeasonalMotion.isRunning(reduceMotion: false, isWindowActive: true, isIdle: true))
	}

	@Test func snowFallsAboutTwentyFlakesThroughTheHeaderAndFadesNearItsBottom() {
		let now = Snow.flakes(at: 100, in: header, reduceMotion: false)
		let later = Snow.flakes(at: 101, in: header, reduceMotion: false)
		#expect(now.count == 20)
		#expect(zip(now, later).contains { $0.point != $1.point })
		for flake in now {
			#expect((2...5).contains(flake.size))
			#expect(flake.point.y >= 0 && flake.point.y <= header.height)
			if flake.point.y < header.height * 0.85 { #expect(flake.opacity == 1) }
		}
	}

	@Test func snowUnderReduceMotionDrawsNoFallingFlakes() {
		#expect(Snow.flakes(at: 0, in: header, reduceMotion: true).isEmpty)
		#expect(Snow.flakes(at: 42, in: header, reduceMotion: true).isEmpty)
	}

	@Test func leavesUnderReduceMotionRestOnTheBottomEdgeAndNeverMove() {
		let start = Leaves.leaves(at: 0, in: header, reduceMotion: true, hasFallen: false)
		let later = Leaves.leaves(at: 4, in: header, reduceMotion: true, hasFallen: false)
		#expect(start.map(\.point) == later.map(\.point))
		#expect(start.allSatisfy { abs($0.point.y - (header.height - Leaves.size / 2 - Leaves.size)) < 0.01 || $0.point.y > header.height - Leaves.size * 2 })
	}

	@Test func leavesFallOnceThenStayWhereTheyLanded() {
		let falling = Leaves.leaves(at: 3, in: header, reduceMotion: false, hasFallen: false)
		let landed = Leaves.leaves(at: 0, in: header, reduceMotion: false, hasFallen: true)
		let rested = Leaves.leaves(at: 1_000, in: header, reduceMotion: false, hasFallen: false)
		#expect(falling.map(\.point) != landed.map(\.point))
		#expect(landed.map(\.point) == rested.map(\.point))
		#expect(Leaves.hasLanded(at: 1_000))
	}

	@Test func fireworksBurstOnceAndDrawNothingUnderReduceMotion() {
		let center = CGPoint(x: 60, y: 20)
		#expect(!Fireworks.sparks(at: 0.5, around: center, reduceMotion: false).isEmpty)
		#expect(Fireworks.sparks(at: 0.5, around: center, reduceMotion: true).isEmpty)
		#expect(Fireworks.sparks(at: 2.5, around: center, reduceMotion: false).isEmpty)
	}

	@Test func januarysSparkleTwinklesOnceAndDrawsNothingUnderReduceMotion() {
		let title = CGSize(width: 160, height: 28)
		#expect(!Sparkle.marks(at: 0.4, in: title, reduceMotion: false).isEmpty)
		#expect(Sparkle.marks(at: 0.4, in: title, reduceMotion: true).isEmpty)
		#expect(Sparkle.marks(at: Sparkle.duration, in: title, reduceMotion: false).isEmpty)
		for time in stride(from: 0.0, to: Sparkle.duration, by: 0.05) {
			for mark in Sparkle.marks(at: time, in: title, reduceMotion: false) {
				#expect(CGRect(origin: .zero, size: title).contains(mark.point), "a spark stays over the title")
			}
		}
	}
}
