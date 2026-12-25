import Foundation

/// A goal's ring closing on the person's own edit: a bright point runs the last
/// stretch, the ring swells once as it closes, one ripple leaves it and the
/// check draws itself. Every part is a pure function of the time since it began.
public enum GoalClosingRun {
	public struct Frame: Sendable, Equatable {
		/// How much of the ring is drawn.
		public let fraction: Double
		/// The bright point at the ring's end and its tail, 0 to 1.
		public let head: Double
		/// How far the ring has swollen, 0 to 1 and back.
		public let swell: Double
		public let ripple: Ripple?
		/// How much of the check has drawn.
		public let check: Double
	}

	public struct Ripple: Sendable, Equatable {
		/// How far out it has spread, 0 to 1.
		public let spread: Double
		public let opacity: Double
		/// Its stroke, as a share of its starting width.
		public let weight: Double
	}

	/// The run to the top of the ring.
	public static let run = 0.32
	public static let headFade = 0.08
	public static let swellLength = 0.3
	public static let rippleLength = 0.65
	public static let checkLength = 0.3
	public static var duration: Double { Motion.Duration.goalReached }

	public static func frame(at time: Double, from start: Double) -> Frame {
		let start = min(max(start, 0), 1)
		let closing = ease(time / run, power: 3)
		let since = time - run
		let head = time < run ? 1 : max(0, 1 - since / headFade)
		let swell = since > 0 && since < swellLength ? sin(.pi * since / swellLength) : 0
		var ripple: Ripple?
		if since > 0, since < rippleLength {
			let share = since / rippleLength
			ripple = Ripple(spread: ease(share, power: 2), opacity: 0.5 * (1 - share), weight: 1 - share)
		}
		return Frame(
			fraction: start + (1 - start) * closing,
			head: time < 0 ? 0 : head,
			swell: swell,
			ripple: ripple,
			check: since > 0 ? ease(since / checkLength, power: 2) : 0
		)
	}

	static func ease(_ share: Double, power: Double) -> Double {
		1 - pow(1 - min(max(share, 0), 1), power)
	}
}
