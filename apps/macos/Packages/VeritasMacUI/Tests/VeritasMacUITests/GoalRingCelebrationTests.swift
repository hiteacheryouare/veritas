import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

@MainActor
@Observable
private final class RingGoal {
	var goal: GoalSummary
	var arrivedByOwnEdit = false
	var isStill = false
	let log = EffectLog()

	init(_ goal: GoalSummary) {
		self.goal = goal
	}
}

/// A goal's ring plays its closing run when the person's own edit reaches the
/// goal (CEL-3), and closes plainly when undo, redo or a sync reaches it, when
/// the setting is off, under Reduce Motion, or when the screen opens on a goal
/// already reached. Whether the run started is read from `effectStarted`, not
/// the screen, so a runner too busy to catch one second of it still knows it
/// started; one test checks the ripple really draws.
@MainActor
@Suite(.serialized)
struct GoalRingCelebrationTests {
	private static let ring: CGFloat = 40
	private static let canvas = CGSize(width: 200, height: 200)

	private struct Ring: View {
		let model: RingGoal

		var body: some View {
			GoalRing(goal: model.goal, tone: .available, size: GoalRingCelebrationTests.ring, lineWidth: 5, isOwnEdit: { model.arrivedByOwnEdit }, isStill: model.isStill)
				.frame(width: GoalRingCelebrationTests.canvas.width, height: GoalRingCelebrationTests.canvas.height)
				.environment(\.effectStarted) { model.log.started.append($0) }
		}
	}

	private static func goal(_ state: GoalState) -> GoalSummary {
		let reached = state == .reached
		return GoalSummary(
			id: "trip", categoryId: "trip", name: "Trip", target: 120_000, targetDate: "2027-06-01", icon: nil, color: nil,
			state: state, available: reached ? 120_000 : 110_000, spent: 0, tone: .available,
			progressPercent: reached ? 100 : 91, progressAmount: reached ? 120_000 : 110_000,
			suggestedMonthly: reached ? nil : 2_000, monthsLeft: 5,
			pace: nil, reachedMonth: reached ? Month(year: 2026, month: 12) : nil, closedMonth: nil, laterBudget: [], newActivity: false
		)
	}

	@Test func yourOwnEditThatReachesTheGoalPlaysTheClosingRun() async throws {
		try await withRing(.active) { model, host in
			model.arrivedByOwnEdit = true
			model.goal = Self.goal(.reached)
			#expect(await EffectLog.until(host) { model.log.count(.goalReached) == 1 }, "the closing run never starts")
			await EffectLog.letRun(host)
			#expect(model.log.started == [.goalReached], "one edit, one closing run")
		}
	}

	@Test func theClosingRunRipplesOutsideTheRing() async throws {
		var drew = false
		for _ in 0..<5 where !drew {
			try await withRing(.active) { model, host in
				model.arrivedByOwnEdit = true
				model.goal = Self.goal(.reached)
				#expect(await EffectLog.until(host) { model.log.count(.goalReached) == 1 })
				drew = await Self.drawsOutsideWithin(.seconds(Motion.Duration.goalReached), host)
			}
		}
		#expect(drew, "the ripple never drew outside the ring in five tries")
	}

	@Test func undoRedoOrSyncReachingTheGoalClosesTheRingPlainly() async throws {
		#expect(!Celebrations.goalReachedPlays(from: .active, to: .reached, isOn: true, reduceMotion: false, isOwnEdit: false))
		try await withRing(.active) { model, host in
			model.arrivedByOwnEdit = false
			model.goal = Self.goal(.reached)
			await EffectLog.letRun(host)
			#expect(model.log.started.isEmpty)
			#expect(Self.inkInsideRing(host) > 0, "the ring still closes")
		}
	}

	@Test func withCelebrationsOffYourOwnEditClosesTheRingPlainly() async throws {
		#expect(!Celebrations.goalReachedPlays(from: .active, to: .reached, isOn: false, reduceMotion: false, isOwnEdit: true))
		AppPreferences.store.set(false, forKey: Celebrations.goalReachedKey)
		defer { AppPreferences.store.removeObject(forKey: Celebrations.goalReachedKey) }
		try await withRing(.active) { model, host in
			model.arrivedByOwnEdit = true
			model.goal = Self.goal(.reached)
			await EffectLog.letRun(host)
			#expect(model.log.started.isEmpty)
		}
	}

	@Test func underReduceMotionYourOwnEditClosesTheRingPlainly() async throws {
		#expect(!Celebrations.goalReachedPlays(from: .active, to: .reached, isOn: true, reduceMotion: true, isOwnEdit: true))
		try await withRing(.active, isStill: true) { model, host in
			model.arrivedByOwnEdit = true
			model.goal = Self.goal(.reached)
			await EffectLog.letRun(host)
			#expect(model.log.started.isEmpty)
		}
	}

	@Test func aRingThatOpensAlreadyReachedNeverPlaysTheRun() async throws {
		#expect(!Celebrations.goalReachedPlays(from: .reached, to: .reached, isOn: true, reduceMotion: false, isOwnEdit: true))
		try await withRing(.reached) { model, host in
			model.arrivedByOwnEdit = true
			await EffectLog.letRun(host)
			#expect(model.log.started.isEmpty)
			model.goal = Self.goal(.reached)
			await EffectLog.letRun(host)
			#expect(model.log.started.isEmpty, "a reload into the same state isn't a new event")
		}
	}

	private func withRing(_ state: GoalState, isStill: Bool = false, _ body: (RingGoal, NSHostingView<Ring>) async throws -> Void) async throws {
		let model = RingGoal(Self.goal(state))
		model.isStill = isStill
		let host = NSHostingView(rootView: Ring(model: model))
		host.frame = CGRect(origin: .zero, size: Self.canvas)
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		window.contentView = host
		window.orderFrontRegardless()
		defer { window.orderOut(nil); window.close() }
		EffectLog.settle(host)
		try await Task.sleep(for: .milliseconds(200))
		try await body(model, host)
	}

	private static var ringFrame: CGRect {
		let side = ring + 5 + 4
		return CGRect(x: (canvas.width - side) / 2, y: (canvas.height - side) / 2, width: side, height: side)
	}

	/// Paint outside the ring itself, where only the ripple draws.
	private static func drawsOutsideWithin(_ limit: Duration, _ host: NSView) async -> Bool {
		let clock = ContinuousClock()
		let end = clock.now + limit
		while clock.now < end {
			EffectLog.settle(host)
			if ink(host, outside: true) > 0 { return true }
			try? await Task.sleep(for: .milliseconds(40))
		}
		return false
	}

	private static func inkInsideRing(_ host: NSView) -> Int {
		EffectLog.settle(host)
		return ink(host, outside: false)
	}

	private static func ink(_ host: NSView, outside: Bool) -> Int {
		guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return 0 }
		host.cacheDisplay(in: host.bounds, to: rep)
		let scale = CGFloat(rep.pixelsWide) / host.bounds.width
		let frame = ringFrame
		var count = 0
		for y in 0..<rep.pixelsHigh {
			for x in 0..<rep.pixelsWide {
				let point = CGPoint(x: CGFloat(x) / scale, y: CGFloat(y) / scale)
				guard frame.contains(point) != outside else { continue }
				if (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.3 { count += 1 }
			}
		}
		return count
	}
}
