import SwiftUI

/// The lines coins, stamps and banknotes are engraved with. Pure geometry.
enum Engraving {
	static func at(_ center: CGPoint, _ radius: CGFloat, _ angle: Double) -> CGPoint {
		CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
	}

	static func circle(_ center: CGPoint, _ radius: CGFloat) -> Path {
		Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
	}

	/// Strands that cross each other around a circle, each starting at the top.
	static func weave(_ center: CGPoint, radius: CGFloat, sway: CGFloat, waves: Int, strands: Int) -> [Path] {
		(0..<strands).map { strand in
			let phase = Double(strand) / Double(strands) * 2 * .pi
			let steps = waves * 16
			return Path { path in
				for step in 0...steps {
					let turn = Double(step) / Double(steps) * 2 * .pi
					let point = at(center, radius + sway * sin(Double(waves) * turn + phase), turn - .pi / 2)
					if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
				}
			}
		}
	}

	/// The same crossing strands laid along a straight band.
	static func band(from start: CGPoint, width: CGFloat, sway: CGFloat, waves: Int, strands: Int) -> [Path] {
		(0..<strands).map { strand in
			let phase = Double(strand) / Double(strands) * 2 * .pi
			let steps = waves * 14
			return Path { path in
				for step in 0...steps {
					let share = Double(step) / Double(steps)
					let point = CGPoint(x: start.x + width * share, y: start.y + sway * sin(share * Double(waves) * 2 * .pi + phase))
					if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
				}
			}
		}
	}

	static func reeds(_ center: CGPoint, from inner: CGFloat, to outer: CGFloat, count: Int) -> Path {
		Path { path in
			for index in 0..<count {
				let angle = Double(index) / Double(count) * 2 * .pi
				path.move(to: at(center, inner, angle))
				path.addLine(to: at(center, outer, angle))
			}
		}
	}

	static func beads(_ center: CGPoint, radius: CGFloat, size: CGFloat, count: Int) -> Path {
		Path { path in
			for index in 0..<count {
				path.addPath(circle(at(center, radius, Double(index) / Double(count) * 2 * .pi), size / 2))
			}
		}
	}

	/// How far a part that starts at `start` and takes `length` has come, 0 to 1, eased in and out.
	static func share(_ time: Double, from start: Double, over length: Double) -> Double {
		let share = min(max((time - start) / length, 0), 1)
		return share * share * (3 - 2 * share)
	}
}

/// Gives a drawing the seconds since `start` while it plays, and `nil` once it rests or under Reduce Motion.
public struct PlayedOnce<Content: View>: View {
	private let start: Date?
	private let length: Double
	private let content: (Double?) -> Content
	@State private var finished: Date?
	@Environment(\.accessibilityReduceMotion) private var systemReduceMotion
	@Environment(\.holdsStill) private var holdsStill

	private var reduceMotion: Bool { holdsStill ?? systemReduceMotion }

	public init(from start: Date?, length: Double, @ViewBuilder content: @escaping (Double?) -> Content) {
		self.start = start
		self.length = length
		self.content = content
	}

	public var body: some View {
		let playing = reduceMotion || finished == start ? nil : start
		TimelineView(.animation(minimumInterval: nil, paused: playing == nil)) { timeline in
			content(playing.flatMap { start in
				let time = timeline.date.timeIntervalSince(start) / Motion.timeScale
				return time < length ? max(time, 0) : nil
			})
		}
		.task(id: start) {
			guard let start else { return }
			let left = length * Motion.timeScale - Date.now.timeIntervalSince(start)
			if left > 0 { try? await Task.sleep(for: .seconds(left)) }
			if !Task.isCancelled { finished = start }
		}
	}
}

extension EnvironmentValues {
	/// Pins Reduce Motion on or off for the decorations, for tests and pictures.
	@Entry public var holdsStill: Bool? = nil
}

extension GraphicsContext {
	/// Draws in the 64-unit square every mark is designed on.
	func onGrid(_ size: CGSize) -> GraphicsContext {
		var context = self
		let scale = min(size.width, size.height) / 64
		context.translateBy(x: (size.width - 64 * scale) / 2, y: (size.height - 64 * scale) / 2)
		context.scaleBy(x: scale, y: scale)
		return context
	}
}
