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

	@Test func snowFallsAroundTheHeadersTextAndNowhereElseChanges() {
		let lockup = CGRect(x: 16, y: 8, width: 70, height: 26)
		let name = CGRect(x: 16, y: 42, width: 120, height: 20)
		var shownBesideText = 0
		for step in 0..<600 {
			let time = 100 + Double(step) * 0.1
			let everywhere = Snow.flakes(at: time, in: header, reduceMotion: false)
			let clear = Snow.flakes(at: time, in: header, reduceMotion: false, clearOf: [lockup, name])
			for flake in clear {
				let kept = flake.frame.insetBy(dx: -Snow.clearance, dy: -Snow.clearance)
				#expect(!kept.intersects(lockup) && !kept.intersects(name), "a flake at \(flake.point) touches the text at \(time)s")
				let same = everywhere.first { $0.point == flake.point }
				#expect(same != nil && flake.size == same?.size && flake.opacity <= same?.opacity ?? 0)
			}
			let far = everywhere.filter { flake in
				let band = flake.frame.insetBy(dx: -(Snow.clearance + Snow.fadeBand), dy: -(Snow.clearance + Snow.fadeBand))
				return !band.intersects(lockup) && !band.intersects(name)
			}
			for flake in far {
				#expect(clear.contains { $0.point == flake.point && $0.opacity == flake.opacity }, "a flake away from the text falls as before")
			}
			shownBesideText += clear.count
		}
		#expect(shownBesideText > 600 * Snow.count / 3, "most of the snow still falls")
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
