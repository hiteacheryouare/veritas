import Foundation

/// The confetti when To Budget reaches $0: where each piece is, at any time
/// after the burst, as a pure function of a seed. A view draws these; with
/// Reduce Motion on it draws none, and the card's state change carries the moment.
public struct ConfettiBurst: Sendable {
	public struct Piece: Sendable, Equatable {
		public let startX: Double
		public let velocityX: Double
		public let velocityY: Double
		public let width: Double
		public let height: Double
		public let rotation: Double
		public let spin: Double
		public let color: Int
		public let isRound: Bool
	}

	/// What one piece looks like at an instant. `y` grows downward from the burst's origin.
	public struct Frame: Sendable, Equatable {
		public let x: Double
		public let y: Double
		public let rotation: Double
		public let opacity: Double
		public let piece: Piece
	}

	/// Colors by index: money's good and warning, three chart series, the secondary, and a light for the dark card.
	public static let colors: [ColorToken] = [.moneyAvailableFill, .moneyLowFill, .chartSeries1, .chartSeries2, .chartSeries5, .brandSecondaryFill, .textOnAccent]

	public static let count = 150
	/// Physics runs in 60 Hz steps, so a burst looks the same at any frame rate.
	static let step = 1.0 / 60
	static let gravity = 0.32
	static let drag = 0.985
	static let fadeStart = 0.9
	static let fadeLength = 0.6

	public let pieces: [Piece]

	public init(seed: UInt64, count: Int = ConfettiBurst.count) {
		var random = SplitMix64(seed: seed)
		pieces = (0..<count).map { _ in
			let angle = -Double.pi / 2 + (random.next() - 0.5) * Double.pi * 1.25
			let speed = 5 + random.next() * 9
			return Piece(
				startX: (random.next() - 0.5) * 60,
				velocityX: cos(angle) * speed,
				velocityY: sin(angle) * speed,
				width: 5 + random.next() * 6,
				height: 3 + random.next() * 4,
				rotation: random.next() * Double.pi,
				spin: (random.next() - 0.5) * 0.35,
				color: Int(random.next() * Double(Self.colors.count)) % Self.colors.count,
				isRound: random.next() < 0.3
			)
		}
	}

	public var duration: Double { Motion.Duration.confetti }

	/// The pieces still visible `time` seconds after the burst; none once it is over.
	public func frames(at time: Double) -> [Frame] {
		guard time >= 0, time < duration else { return [] }
		let opacity = max(0, 1 - max(0, time - Self.fadeStart) / Self.fadeLength)
		guard opacity > 0 else { return [] }
		let steps = Int(time / Self.step)
		return pieces.map { piece in
			var x = piece.startX, y = 0.0, vx = piece.velocityX, vy = piece.velocityY, rotation = piece.rotation
			for _ in 0..<steps {
				vy += Self.gravity
				vx *= Self.drag
				vy *= Self.drag
				x += vx
				y += vy
				rotation += piece.spin
			}
			return Frame(x: x, y: y, rotation: rotation, opacity: opacity, piece: piece)
		}
	}
}

struct SplitMix64 {
	private var state: UInt64

	init(seed: UInt64) { state = seed }

	/// A value in 0 ..< 1.
	mutating func next() -> Double {
		state &+= 0x9E37_79B9_7F4A_7C15
		var z = state
		z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
		z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
		z ^= z >> 31
		return Double(z >> 11) / Double(1 << 53)
	}
}
