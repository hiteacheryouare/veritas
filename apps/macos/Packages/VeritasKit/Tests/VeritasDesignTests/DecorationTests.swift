import AppKit
import SwiftUI
import Testing
@testable import VeritasDesign

@MainActor
struct DecorationTests {
	@Test func aGoalsRingClosesThenTurnsOverToItsMedal() {
		let start = GoalStrike.frame(at: 0, from: 0.82)
		#expect(start == GoalStrike.Frame(fraction: 0.82, width: 1, showsMedal: false))
		let frames = stride(from: 0.0, through: GoalStrike.length, by: 0.01).map { GoalStrike.frame(at: $0, from: 0.82) }
		#expect(zip(frames, frames.dropFirst()).allSatisfy { $1.fraction >= $0.fraction && $1.fraction <= 1 }, "the ring only closes")
		#expect(frames.filter { $0.width < 0.999 }.allSatisfy { $0.fraction == 1 }, "it turns only once it's closed")
		let flip = frames.firstIndex(where: \.showsMedal)
		#expect(flip.map { frames[$0].width < 0.1 } == true, "the face changes edge on")
		let end = GoalStrike.frame(at: GoalStrike.length, from: 0.82)
		#expect(end.showsMedal && end.fraction == 1 && abs(end.width - 1) < 0.001)
	}

	@Test func onlyTheDigitsThatChangeRoll() {
		let january = YearRoll.changing(in: "January 2027", year: 2027)
		#expect(january?.old == "January 2026" && january?.range == 11..<12)
		#expect(YearRoll.changing(in: "January 2030", year: 2030)?.range == 10..<12)
		#expect(YearRoll.changing(in: "January ٢٠٢٧", year: 2027) == nil)
	}

	@Test func leavesComeDownAndComeToRest() {
		let area = CGSize(width: 252, height: 80)
		for leaf in 0..<LeafFall.count {
			let poses = stride(from: 0.0, through: 1, by: 0.01).map { LeafFall.falling(leaf, at: $0, in: area) }
			#expect(poses[0].opacity == 0 && poses[100].opacity < 0.001, "it's gone where the fall starts over")
			#expect(poses[0].point.y < 0)
			#expect(poses[85].point == poses[94].point && poses[85].turn == poses[94].turn, "it lies still before it fades")
			#expect(poses.allSatisfy { $0.point.y <= area.height })
		}
	}

	@Test func leavesStopWhileNobodySeesThem() {
		let leaves = LeafView(frame: NSRect(x: 0, y: 0, width: 252, height: 80))
		let window = NSWindow(contentRect: leaves.frame, styleMask: [.borderless], backing: .buffered, defer: true)
		window.isReleasedWhenClosed = false
		window.contentView = leaves
		leaves.show(isRunning: true, isStill: false, moment: nil)
		leaves.layoutSubtreeIfNeeded()
		#expect(!window.isVisible && !leaves.isFalling, "a window that isn't on screen")

		leaves.isSeen = { true }
		leaves.show(isRunning: true, isStill: false, moment: nil)
		leaves.layoutSubtreeIfNeeded()
		#expect(leaves.isFalling)
		leaves.show(isRunning: false, isStill: false, moment: nil)
		leaves.layoutSubtreeIfNeeded()
		#expect(!leaves.isFalling, "the app went to the back")
		leaves.show(isRunning: true, isStill: true, moment: nil)
		leaves.layoutSubtreeIfNeeded()
		#expect(!leaves.isFalling, "Reduce Motion")
	}

	@Test func frostOnlyGrowsAndLeavesTheMiddleClear() {
		let area = CGSize(width: 252, height: 80)
		let frost = Frost(in: area)
		#expect(frost.needles.count == Frost(in: area).needles.count, "the same pane every time")
		let grown = [0, 0.25, 0.5, 1].map { growth in frost.needles.filter { $0.birth <= growth }.count }
		#expect(grown == grown.sorted() && grown.last == frost.needles.count)
		let name = CGRect(x: 60, y: 12, width: 90, height: 22)
		#expect(!frost.needles.contains { name.contains($0.to) }, "the budget's name stays clear")
	}
}

extension DecorationTests {
	/// Thinning the frost behind the budget's name once cleared the whole pane.
	@Test func frostStillDrawsAroundTheText() throws {
		let text = CGRect(x: 16, y: 40, width: 90, height: 18)
		func ink(_ clearOf: [CGRect]) throws -> (pane: Int, behind: Int) {
			let host = NSHostingView(rootView: FrostPane(at: FrostPane.length, clearOf: clearOf))
			host.frame = CGRect(x: 0, y: 0, width: 252, height: 80)
			host.layoutSubtreeIfNeeded()
			let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
			host.cacheDisplay(in: host.bounds, to: rep)
			let scale = CGFloat(rep.pixelsWide) / 252
			var (pane, behind) = (0, 0)
			for y in 0..<rep.pixelsHigh {
				for x in 0..<rep.pixelsWide where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.3 {
					pane += 1
					if text.contains(CGPoint(x: CGFloat(x) / scale, y: CGFloat(y) / scale)) { behind += 1 }
				}
			}
			return (pane, behind)
		}
		let whole = try ink([]), thinned = try ink([text])
		#expect(whole.pane > 1_000 && thinned.pane > whole.pane / 2)
		#expect(thinned.behind < max(whole.behind, 1))
	}
}
