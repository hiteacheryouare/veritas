import SwiftUI
import VeritasDesign

/// Draws a `ConfettiBurst` of paper each time `trigger` changes, rising from
/// the top middle of whatever it overlays. It draws nothing with Reduce Motion on, and
/// never takes a click.
struct ConfettiBurstView: View {
	let trigger: Int
	var originY: CGFloat = 150
	var count = ConfettiBurst.count
	/// Tests set this to pin Reduce Motion on or off.
	var isStill: Bool?
	@State private var burst: ConfettiBurst?
	@State private var start: Date?
	@Environment(\.accessibilityReduceMotion) private var systemReduceMotion
	@Environment(\.effectStarted) private var effectStarted

	private var reduceMotion: Bool { isStill ?? systemReduceMotion }

	var body: some View {
		ZStack {
			if let burst, let start, !reduceMotion {
				TimelineView(.animation) { timeline in
					let time = timeline.date.timeIntervalSince(start)
					Canvas { context, size in
						let colors = ConfettiBurst.colors.map(Color.init)
						for frame in burst.frames(at: time / Motion.timeScale) {
							var piece = context
							piece.opacity = frame.opacity * (frame.flip < 0 ? ConfettiBurst.backShade : 1)
							piece.translateBy(x: size.width / 2 + frame.x, y: originY + frame.y)
							piece.rotate(by: .radians(frame.rotation))
							piece.scaleBy(x: 1, y: frame.flip)
							let width = frame.piece.width
							let height = frame.piece.height
							piece.fill(Path(CGRect(x: -width / 2, y: -height / 2, width: width, height: height)), with: .color(colors[frame.piece.color]))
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
			effectStarted?(.confetti)
		}
		.task(id: start) {
			guard start != nil else { return }
			try? await Task.sleep(for: .seconds(Motion.Duration.confetti * Motion.timeScale))
			burst = nil
			start = nil
		}
	}
}

/// A one-time effect: the confetti burst, a goal's closing run, the New
/// Year's fireworks and sparkle, the birthday's shell and Thanksgiving week's leaves.
enum OneTimeEffect {
	case confetti, goalReached, fireworks, birthday, sparkle, leaves
}

extension EnvironmentValues {
	/// Told the moment a one-time effect starts. Tests watch it because a
	/// burst this short can start and end between two looks at the screen.
	@Entry var effectStarted: (@MainActor (OneTimeEffect) -> Void)? = nil
}
