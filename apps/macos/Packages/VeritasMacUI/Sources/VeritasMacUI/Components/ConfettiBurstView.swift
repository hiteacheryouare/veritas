import SwiftUI
import VeritasDesign

/// Draws a `ConfettiBurst` each time `trigger` changes, rising from the top
/// middle of whatever it overlays. It draws nothing with Reduce Motion on, and
/// never takes a click.
struct ConfettiBurstView: View {
	let trigger: Int
	var originY: CGFloat = 150
	var count = ConfettiBurst.count
	@State private var burst: ConfettiBurst?
	@State private var start: Date?
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		ZStack {
			if let burst, let start, !reduceMotion {
				TimelineView(.animation) { timeline in
					let time = timeline.date.timeIntervalSince(start)
					Canvas { context, size in
						for frame in burst.frames(at: time / Motion.timeScale) {
							var piece = context
							piece.opacity = frame.opacity
							piece.translateBy(x: size.width / 2 + frame.x, y: originY + frame.y)
							piece.rotate(by: .radians(frame.rotation))
							let width = frame.piece.width
							let height = frame.piece.height
							let color = Color(ConfettiBurst.colors[frame.piece.color])
							if frame.piece.isRound {
								let radius = height / 1.4
								piece.fill(Path(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2)), with: .color(color))
							} else {
								piece.fill(Path(CGRect(x: -width / 2, y: -height / 2, width: width, height: height)), with: .color(color))
							}
						}
					}
				}
			}
		}
		.allowsHitTesting(false)
		.accessibilityHidden(true)
		.onChange(of: trigger) {
			guard !reduceMotion else { return }
			burst = ConfettiBurst(seed: UInt64.random(in: .min ... .max), count: count)
			start = .now
		}
		.task(id: start) {
			guard start != nil else { return }
			try? await Task.sleep(for: .seconds(Motion.Duration.confetti * Motion.timeScale))
			burst = nil
			start = nil
		}
	}
}
