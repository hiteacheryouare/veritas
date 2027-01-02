import SwiftUI

/// The drawing for a full-page wait: one line that draws a rosette as far as the work has gone. Without a `fraction`
/// the rosette stays faint and a short stretch of it travels, so it never reads as an amount. It holds still with
/// Reduce Motion, and while the window is inactive.
public struct WaitRosette: View {
	public static let size: CGFloat = 72
	nonisolated static let travel = 0.07
	nonisolated static let faint = 0.18

	let fraction: Double?
	let label: String
	@State private var start = Date.now
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@Environment(\.controlActiveState) private var activeState

	public init(fraction: Double?, label: String) {
		self.label = label
		self.fraction = fraction.map { min(max($0, 0), 1) }
	}

	public var body: some View {
		ZStack {
			RosetteLine().stroke(.accent.opacity(Self.faint), lineWidth: 0.8)
			if let fraction {
				RosetteLine()
					.trim(from: 0, to: fraction)
					.stroke(.accent, style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
					.motion(.settle, value: fraction)
			} else if Self.travels(fraction, reduceMotion: reduceMotion) {
				TimelineView(.animation(minimumInterval: 1.0 / 30, paused: activeState == .inactive)) { timeline in
					RosetteTravel(from: Self.place(at: timeline.date.timeIntervalSince(start) / Motion.timeScale))
						.stroke(.accent, style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
				}
			}
		}
		.frame(width: Self.size, height: Self.size)
		.accessibilityRepresentation {
			if let fraction { ProgressView(label, value: fraction) } else { ProgressView(label) }
		}
	}

	static func travels(_ fraction: Double?, reduceMotion: Bool) -> Bool { fraction == nil && !reduceMotion }

	static func place(at time: Double) -> Double {
		(max(time, 0) / Motion.Duration.waitRosette).truncatingRemainder(dividingBy: 1)
	}
}

/// One closed line of seven turns with eighteen petals.
struct RosetteLine: Shape {
	private static let unit: [CGPoint] = (0..<1200).map { step in
		let angle = Double(step) / 1200 * 2 * .pi * 7
		let reach = 0.56 + 0.44 * cos(angle * 18 / 7)
		return CGPoint(x: reach * cos(angle), y: reach * sin(angle))
	}

	func path(in rect: CGRect) -> Path {
		let radius = min(rect.width, rect.height) / 2
		var path = Path()
		path.addLines(Self.unit.map { CGPoint(x: rect.midX + $0.x * radius, y: rect.midY + $0.y * radius) })
		path.closeSubpath()
		return path
	}
}

struct RosetteTravel: Shape {
	let from: Double

	func path(in rect: CGRect) -> Path {
		let whole = RosetteLine().path(in: rect)
		let end = from + WaitRosette.travel
		var path = whole.trimmedPath(from: from, to: min(end, 1))
		if end > 1 { path.addPath(whole.trimmedPath(from: 0, to: end - 1)) }
		return path
	}
}
