import CoreGraphics
import Foundation
import Testing
import VeritasDesign
@testable import VeritasMacUI

/// Every seasonal loop holds still under Reduce Motion and stops while its
/// window is inactive or idle (design/motion.md, Loops).
struct SeasonalMotionTests {
	private let header = CGSize(width: 252, height: 80)
	private let tall = CGSize(width: 252, height: 2_000)

	@Test func theLayersRunOnlyInAnActiveWindowWithRecentInputAndMotionOn() {
		#expect(SeasonalMotion.isRunning(reduceMotion: false, isWindowActive: true, isIdle: false))
		#expect(!SeasonalMotion.isRunning(reduceMotion: true, isWindowActive: true, isIdle: false))
		#expect(!SeasonalMotion.isRunning(reduceMotion: false, isWindowActive: false, isIdle: false))
		#expect(!SeasonalMotion.isRunning(reduceMotion: false, isWindowActive: true, isIdle: true))
	}

	@Test func snowFallsThirtyFlakesInThreeDepthsWithTheNearOnesAboutTwiceAsFast() {
		let all = Snow.flakes(at: 100, in: header, reduceMotion: false)
		#expect(Snow.Depth.allCases.map { Snow.count($0, in: header) } == [16, 10, 4])
		#expect(all.count <= 30 && all.count >= 20, "thirty flakes, a few of them above or below the header")
		for depth in Snow.Depth.allCases {
			let mine = all.filter { $0.depth == depth }
			#expect(mine.allSatisfy { depth.radius.contains($0.radius / ($0.isCrystal ? Snow.crystalScale : 1)) })
			#expect(mine.allSatisfy { $0.isCrystal == (depth == .near) }, "only the near flakes are crystals")
		}
		#expect(Snow.Depth.near.period * 1.8 < Snow.Depth.far.period && Snow.Depth.near.period * 2.6 > Snow.Depth.far.period)
		let far = Snow.Depth.far, near = Snow.Depth.near
		#expect(far.radius.upperBound < near.radius.lowerBound && far.opacity.upperBound < near.opacity.lowerBound, "far flakes are smaller and softer")
	}

	@Test func eachFlakeFallsAtItsOwnSpeedSoTheFieldNeverMovesAsOneSheet() {
		let now = Dictionary(uniqueKeysWithValues: Snow.flakes(at: 200, in: tall, reduceMotion: false).map { ($0.index, $0) })
		let later = Snow.flakes(at: 200.5, in: tall, reduceMotion: false)
		var drops = Set<Int>()
		for flake in later {
			guard let before = now[flake.index], flake.point.y > before.point.y else { continue }
			drops.insert(Int(((flake.point.y - before.point.y) * 100).rounded()))
		}
		#expect(drops.count > 20, "flakes fall at many speeds, not one")
	}

	@Test func snowIsAPureFunctionOfTime() {
		let text = [CGRect(x: 16, y: 8, width: 70, height: 26)]
		#expect(Snow.flakes(at: 123.4, in: header, reduceMotion: false, clearOf: text) == Snow.flakes(at: 123.4, in: header, reduceMotion: false, clearOf: text))
		#expect(Snow.flakes(at: 123.4, in: header, reduceMotion: false) != Snow.flakes(at: 124.4, in: header, reduceMotion: false))
	}

	@Test func flakesFallInFromAboveAndFadeAcrossTheLowerHalf() {
		var aboveTop = 0
		for step in 0..<400 {
			for flake in Snow.flakes(at: 300 + Double(step) * 0.25, in: header, reduceMotion: false) {
				#expect(flake.point.y >= -Snow.margin && flake.point.y <= header.height + Snow.margin)
				if flake.point.y < -3 {
					aboveTop += 1
					#expect(flake.opacity < 0.6, "a flake arrives faint, never popping in at full strength")
				}
				if flake.point.y > header.height * 0.9 { #expect(flake.opacity < 0.15) }
				if flake.point.y < header.height * 0.5, flake.point.y > 4 {
					#expect(flake.opacity >= flake.depth.opacity.lowerBound - 1e-9)
				}
			}
		}
		#expect(aboveTop > 0, "flakes enter from above the header")
	}

	@Test func snowPassesBehindTheHeadersTextFaintlyAndNowhereElseChanges() {
		let lockup = CGRect(x: 16, y: 8, width: 70, height: 26)
		let name = CGRect(x: 16, y: 42, width: 120, height: 20)
		var behind = 0
		for step in 0..<600 {
			let time = 100 + Double(step) * 0.1
			let everywhere = Dictionary(uniqueKeysWithValues: Snow.flakes(at: time, in: header, reduceMotion: false).map { ($0.index, $0) })
			let clear = Snow.flakes(at: time, in: header, reduceMotion: false, clearOf: [lockup, name])
			for flake in clear {
				let same = everywhere[flake.index]
				#expect(same?.point == flake.point && same?.radius == flake.radius, "the text never moves a flake")
				let bounds = CGRect(x: flake.point.x - flake.radius, y: flake.point.y - flake.radius, width: 2 * flake.radius, height: 2 * flake.radius)
				if bounds.intersects(lockup) || bounds.intersects(name) {
					behind += 1
					#expect(abs(flake.opacity - (same?.opacity ?? 0) * Snow.behindText) < 1e-9, "behind text a flake keeps 15%")
				}
				let band = bounds.insetBy(dx: -Snow.fadeBand, dy: -Snow.fadeBand)
				if !band.intersects(lockup), !band.intersects(name) {
					#expect(flake.opacity == same?.opacity, "a flake away from the text falls as before")
				}
			}
		}
		#expect(behind > 0, "flakes pass behind the text rather than vanishing")
	}

	@Test func largerAreasGetMoreFarFlakesUpToSixty() {
		let wrapped = CGSize(width: 640, height: 520)
		#expect(Snow.Depth.allCases.map { Snow.count($0, in: wrapped) }.reduce(0, +) == 60)
		#expect(Snow.maximum == 60)
		#expect(Snow.count(.far, in: wrapped) > Snow.count(.far, in: header))
		#expect(Snow.flakes(at: 50, in: wrapped, reduceMotion: false).count <= 60)
	}

	@Test func snowUnderReduceMotionDrawsNoFallingFlakesAndTheSettledScene() {
		#expect(Snow.flakes(at: 0, in: header, reduceMotion: true).isEmpty)
		#expect(Snow.flakes(at: 42, in: header, reduceMotion: true).isEmpty)
		#expect(SnowSettling.depth(after: 0, reduceMotion: true) == 1)
	}

	@Test func snowSettlesOverAboutTwoMinutesThenHolds() {
		#expect(SnowSettling.depth(after: 0, reduceMotion: false) == 0)
		#expect(SnowSettling.depth(after: 45, reduceMotion: false) > 0.6)
		#expect(SnowSettling.depth(after: 120, reduceMotion: false) > 0.9)
		#expect(SnowSettling.depth(after: 3_600, reduceMotion: false) <= 1)
		let drift = SnowSettling.drift(width: header.width, bottom: header.height, depth: 1).boundingRect
		#expect(header.height - drift.minY <= SnowSettling.driftHeight + 1e-9, "the drift stays a thin line at the header's edge")
		let coin = CGRect(x: 20, y: 10, width: 14, height: 14)
		let cap = SnowSettling.cap(on: coin, depth: 1).boundingRect
		#expect(cap.maxY < coin.midY && cap.minY >= coin.minY - SnowSettling.capThickness.upperBound - 0.01, "the cap rests on the coin's top")
	}

	@Test func theSettlingClockStartsOncePerDay() {
		let start = Date(timeIntervalSinceReferenceDate: 1_000)
		let saved = SnowSettling.saved(marker: "2026-12-24", start: start)
		#expect(SnowSettling.start(in: saved, marker: "2026-12-24") == start)
		#expect(SnowSettling.start(in: saved, marker: "2026-12-25") == nil, "a new day settles again")
		#expect(SnowSettling.start(in: saved, marker: "pretend 2026-12-24") == nil, "a preview keeps its own clock")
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

	@Test func fireworksBurstOnceWithTrailedSparksAndDrawNothingUnderReduceMotion() {
		let center = CGPoint(x: 60, y: 20)
		let mid = Fireworks.sparks(at: 0.5, around: center, reduceMotion: false)
		#expect(!mid.sparks.isEmpty)
		#expect(mid.sparks.allSatisfy { $0.head != $0.tail }, "every spark has a trail")
		#expect(Fireworks.sparks(at: 0.5, around: center, reduceMotion: true).sparks.isEmpty)
		#expect(Fireworks.duration(of: Fireworks.newYear) <= Motion.Duration.fireworks)
		let after = Fireworks.sparks(at: Motion.Duration.fireworks, around: center, reduceMotion: false)
		#expect(after.sparks.isEmpty && after.flashes.isEmpty)
		#expect(!Fireworks.sparks(at: 0.02, around: center, reduceMotion: false).flashes.isEmpty, "a flash marks the burst")
	}

	@Test func sparksAreUnevenAndFallUnderGravity() {
		let center = CGPoint(x: 60, y: 20)
		let shell = [Fireworks.newYear[0]]
		let origin = CGPoint(x: center.x + shell[0].offset.x, y: center.y + shell[0].offset.y)
		let early = Fireworks.sparks(at: 0.3, around: center, shells: shell, reduceMotion: false).sparks
		let reaches = Set(early.map { Int((hypot($0.head.x - origin.x, $0.head.y - origin.y) * 10).rounded()) })
		#expect(reaches.count > 5, "sparks fly at uneven speeds, not in a perfect ring")
		let late = Fireworks.sparks(at: 1.4, around: center, shells: shell, reduceMotion: false).sparks
		let meanEarly = early.map(\.head.y).reduce(0, +) / Double(early.count)
		let meanLate = late.map(\.head.y).reduce(0, +) / Double(late.count)
		#expect(meanLate > meanEarly, "gravity pulls the sparks down")
		#expect(Set(late.map { ($0.opacity * 100).rounded() }).count > 5, "fading sparks twinkle")
	}

	@Test(arguments: [Fireworks.newYear, Fireworks.birthday])
	func sparksStayInsideTheHeaderAndClearOfItsText(shells: [Fireworks.Shell]) {
		let header = CGSize(width: Size.sidebar, height: 96)
		let center = Fireworks.center(in: header, lockupY: Spacing.s2 + SidebarLockup.capHeight)
		let textEdge = Spacing.s4 + VeritasLockup.width(capHeight: SidebarLockup.capHeight) + Spacing.s4
		for step in 0...Int(Fireworks.duration(of: shells) * 60) {
			let frame = Fireworks.sparks(at: Double(step) / 60, around: center, shells: shells, reduceMotion: false)
			let points = frame.sparks.flatMap { [$0.head, $0.tail] }
			#expect(points.allSatisfy { $0.y >= 0 && $0.y <= header.height && $0.x <= header.width }, "a spark at \(step) / 60 s is cut off by the header's clip")
			#expect(points.allSatisfy { $0.x >= textEdge }, "a spark at \(step) / 60 s crosses the wordmark")
			#expect(frame.flashes.allSatisfy { $0.center.y - $0.radius >= 0 })
		}
	}

	@Test func theBirthdayIsOneShellInTheBrandColors() {
		#expect(Fireworks.birthday.count == 1)
		let sparks = Fireworks.sparks(at: 0.4, around: CGPoint(x: 60, y: 20), shells: Fireworks.birthday, reduceMotion: false).sparks
		#expect(Set(sparks.map(\.color)) == Set(0..<Fireworks.colorCount))
		#expect(Fireworks.sparks(at: Fireworks.duration(of: Fireworks.birthday), around: .zero, shells: Fireworks.birthday, reduceMotion: false).sparks.isEmpty)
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
