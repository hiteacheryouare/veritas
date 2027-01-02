import SwiftUI

/// Window frost: crystals that sweep in from the edges of an area. Each is a curved spine with plumes
/// down both sides, and each plume has needles of its own, so it branches the same way at every size
/// and thins toward its tips. It's worked out once per size from a fixed seed, so every window and
/// every launch shows the same pane.
public struct Frost: Sendable {
	struct Needle: Sendable {
		let from: CGPoint
		let to: CGPoint
		let width: CGFloat
		let opacity: Double
		/// When it grows, as a share of the whole.
		let birth: Double
	}

	let needles: [Needle]

	public init(in size: CGSize, seed: UInt64 = 20_261_201) {
		var growth = Growth(seed: seed, unit: min(max(size.height / 96, 0.75), 1.5))
		growth.fill(size)
		let last = growth.needles.map(\.birth).max() ?? 1
		needles = growth.needles.map { Needle(from: $0.from, to: $0.to, width: $0.width, opacity: $0.opacity, birth: $0.birth / last) }
	}

	private struct Growth {
		var noise: SplitMix64
		var needles: [Needle] = []
		let unit: CGFloat

		init(seed: UInt64, unit: CGFloat) {
			noise = SplitMix64(seed: seed)
			self.unit = unit
		}

		mutating func spread(_ around: Double, _ by: Double) -> Double { around + by * (2 * noise.next() - 1) }

		/// A spine and its plumes. `level` 0 is a whole crystal, 1 a plume on it, 2 a plume on that.
		mutating func crystal(from root: CGPoint, heading start: Double, length: CGFloat, sweep: Double, strength: Double, birth: Double, level: Int) {
			let gap: CGFloat = 1.25
			let steps = Int(length / gap)
			guard steps > 1 else { return }
			var point = root, heading = start
			var nextPlume = level == 0 ? 2 : 3
			var side: Double = noise.next() < 0.5 ? -1 : 1
			for step in 0..<steps {
				let share = Double(step) / Double(steps)
				heading += sweep / Double(steps) + spread(0, 0.045)
				let next = Engraving.at(point, gap, heading)
				let born = birth + share * Double(length) / 90
				let fade = strength * (1 - 0.62 * share)
				needles.append(Needle(from: point, to: next, width: [0.75, 0.5, 0.4][level] * (1 - 0.5 * share), opacity: fade, birth: born))
				for edge in [-1.0, 1.0] where noise.next() < 0.86 {
					let reach = [1.9, 2.3, 1.5][level] * (1 - 0.55 * share) * (0.35 + 0.95 * noise.next())
					needles.append(Needle(from: next, to: Engraving.at(next, reach, heading + edge * spread(0.98, 0.16)), width: 0.3, opacity: fade * 0.72, birth: born + 0.02))
				}
				if level < 2, step >= nextPlume, share < 0.9 {
					let envelope = pow(1 - share, 0.7) * min(share * 7 + 0.35, 1)
					let plume = length * (level == 0 ? 0.42 : 0.36) * envelope * (0.35 + 0.85 * noise.next())
					if plume > 3 {
						crystal(from: next, heading: heading + side * spread(0.95, 0.12), length: plume, sweep: -side * spread(0.32, 0.25), strength: fade * 0.88, birth: born + 0.03, level: level + 1)
					}
					side = noise.next() < 0.85 ? -side : side
					nextPlume = step + 2 + Int(2.4 * noise.next())
				}
				point = next
			}
		}

		mutating func fill(_ size: CGSize) {
			let width = size.width, height = size.height
			let roots: [(x: CGFloat, y: CGFloat, heading: Double, length: CGFloat, sweep: Double)] = [
				(width + 3, height + 3, -2.5, 88, 0.55), (width + 2, height - 12, -2.85, 76, 0.95), (width - 12, height + 3, -2.15, 58, 0.7),
				(width - 30, height + 2, -2.75, 66, 0.5), (width + 2, height * 0.64, -2.5, 52, -0.75), (width + 2, height * 0.4, -2.3, 36, -0.5),
				(width + 2, height * 0.2, -2.6, 22, 0.5), (width - 58, height + 2, -2.5, 40, -0.5),
				(-3, height + 3, -0.42, 78, -0.45), (-2, height - 14, -0.75, 44, 0.8), (14, height + 2, -0.75, 40, 0.7), (-2, height * 0.58, -0.9, 28, 0.6), (40, height + 2, -0.5, 42, 0.35)
			]
			for (index, root) in roots.enumerated() {
				crystal(from: CGPoint(x: root.x, y: root.y), heading: spread(root.heading, 0.08), length: root.length * unit, sweep: root.sweep, strength: 0.95, birth: 0.04 * Double(index % 8), level: 0)
			}
			// Along the sill it's low and uneven, and every crystal leans.
			var x = 20 * unit
			while x < width - 16 {
				let share = x / width
				let tall = 0.3 + 0.7 * pow(abs(share - 0.42) / 0.58, 1.4)
				let goesRight = noise.next() < 0.5
				let lean = spread(0.62, 0.34)
				crystal(
					from: CGPoint(x: x, y: height + 1), heading: goesRight ? -lean : lean - .pi, length: (14 + 20 * noise.next()) * tall * unit + 4,
					sweep: spread(0, 0.7), strength: spread(0.78, 0.16), birth: 0.25 + 0.3 * noise.next(), level: 1
				)
				x += 2.5 + 4.5 * noise.next()
			}
			for isRight in [true, false] {
				var y = height - 6
				while y > height * (isRight ? 0.08 : 0.42) {
					let inward = isRight ? Double.pi : 0
					crystal(
						from: CGPoint(x: isRight ? width + 1 : -1, y: y), heading: inward + (isRight ? 1 : -1) * spread(0.5, 0.45), length: (7 + 13 * noise.next()) * unit,
						sweep: spread(0, 0.7), strength: spread(0.72, 0.16), birth: 0.3 + 0.4 * (1 - y / height), level: 1
					)
					y -= 3 + 4 * noise.next()
				}
			}
		}
	}

	/// The ice at `growth`, 0 to 1, in a few layers of even weight so the whole pane is a handful of strokes.
	func strokes(at growth: Double) -> [(path: Path, width: CGFloat, opacity: Double)] {
		struct Key: Hashable { let width: Int, opacity: Int }
		var layers: [Key: Path] = [:]
		for needle in needles where needle.birth <= growth {
			let key = Key(width: Int((needle.width * 8).rounded(.up)), opacity: Int((needle.opacity * 8).rounded()))
			layers[key, default: Path()].move(to: needle.from)
			layers[key, default: Path()].addLine(to: needle.to)
		}
		return layers.sorted { ($0.key.width, $0.key.opacity) < ($1.key.width, $1.key.opacity) }
			.map { ($0.value, CGFloat($0.key.width) / 8, Double($0.key.opacity) / 8) }
	}
}

/// Frost over the area it fills. It grows once from `start`, then stays still. It thins out behind `clearOf`.
public struct FrostPane: View {
	public static let length = Motion.Duration.frost

	private let start: Date?
	private let clearOf: [CGRect]
	private let time: Double?

	public init(growingFrom start: Date? = nil, clearOf: [CGRect] = []) {
		self.start = start
		self.clearOf = clearOf
		time = nil
	}

	/// One moment of it, for a picture.
	public init(at time: Double, clearOf: [CGRect] = []) {
		start = nil
		self.clearOf = clearOf
		self.time = time
	}

	public var body: some View {
		GeometryReader { area in
			let frost = Self.frost(in: area.size)
			PlayedOnce(from: start, length: Self.length) { elapsed in
				let clock = time ?? elapsed
				pane(frost, growth: clock.map { Engraving.share($0, from: 0, over: Self.length) } ?? 1)
			}
		}
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}

	private func pane(_ frost: Frost, growth: Double) -> some View {
		Canvas { context, size in
			context.drawLayer { layer in
				for stroke in frost.strokes(at: growth) {
					layer.stroke(stroke.path, with: .color(.seasonalFrost.opacity(stroke.opacity)), style: StrokeStyle(lineWidth: stroke.width, lineCap: .round))
				}
				guard !clearOf.isEmpty else { return }
				var thaw = layer
				thaw.blendMode = .destinationOut
				thaw.addFilter(.blur(radius: 3))
				for frame in clearOf {
					thaw.fill(Path(roundedRect: frame.insetBy(dx: -3, dy: -1), cornerRadius: 4), with: .color(.textPrimary.opacity(0.85)))
				}
			}
		}
	}

	@MainActor private static var grown: (size: CGSize, frost: Frost)?

	@MainActor private static func frost(in size: CGSize) -> Frost {
		if let grown, grown.size == size { return grown.frost }
		let frost = Frost(in: size)
		grown = (size, frost)
		return frost
	}
}
