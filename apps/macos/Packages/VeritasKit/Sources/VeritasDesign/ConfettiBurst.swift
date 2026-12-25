import Foundation

/// The confetti when To Budget reaches $0: about seventy pieces of paper that
/// fly up, flip as they turn, slow to a flutter once they fall, and fade one by
/// one. Each piece's place at any time is a pure function of a seed. A view
/// draws these; with Reduce Motion on it draws none, and the card's state
/// change carries the moment.
public struct ConfettiBurst: Sendable {
	public struct Piece: Sendable, Equatable {
		public let startX: Double
		public let velocityX: Double
		public let velocityY: Double
		public let width: Double
		public let height: Double
		public let rotation: Double
		public let spin: Double
		/// Where the piece starts in its flip, and how fast it flips per step.
		public let phase: Double
		public let flipRate: Double
		/// The fastest it falls once it flutters, per step.
		public let terminalVelocity: Double
		public let flutterRate: Double
		/// When it starts to fade.
		public let fadeStart: Double
		public let color: Int
	}

	/// What one piece looks like at an instant. `y` grows downward from the burst's origin.
	public struct Frame: Sendable, Equatable {
		public let x: Double
		public let y: Double
		public let rotation: Double
		/// The paper's turn toward the viewer, −1 to 1: draw it at this height
		/// scale, a little dimmer while its back shows.
		public let flip: Double
		public let opacity: Double
		public let piece: Piece
	}

	/// Colors by index: the accent, money's good and warning, the brand secondary, and the light on the accent.
	public static var colors: [ColorToken] { [.accentFill, .moneyAvailableFill, .moneyLowFill, brandSecondaryLight, .textOnAccent] }
	/// The brand secondary's light-on-dark form in both appearances, so it shows on the All assigned card's info fill.
	static let brandSecondaryLight = ColorToken(light: ColorToken.brandSecondary.dark, dark: ColorToken.brandSecondary.dark)
	public static let colorCount = 5

	public static let count = 70
	/// Physics runs in 60 Hz steps, so a burst looks the same at any frame rate.
	static let step = 1.0 / 60
	static let gravity = 0.28
	static let riseDrag = 0.985
	static let flutterDrag = 0.95
	static let fallDrag = 0.965
	static let flutterSway = 0.9
	static let fadeLength = 0.35
	/// How much a piece dims while its back faces the viewer.
	public static let backShade = 0.78

	public let pieces: [Piece]

	public init(seed: UInt64, count: Int = ConfettiBurst.count) {
		var random = SplitMix64(seed: seed)
		pieces = (0..<count).map { _ in
			let angle = -Double.pi / 2 + (random.next() - 0.5) * Double.pi * 0.67
			let speed = 6 + random.next() * 6
			return Piece(
				startX: (random.next() - 0.5) * 80,
				velocityX: cos(angle) * speed,
				velocityY: sin(angle) * speed,
				width: 5 + random.next() * 3,
				height: 8 + random.next() * 3,
				rotation: random.next() * 2 * Double.pi,
				spin: (random.next() - 0.5) * 0.12,
				phase: random.next() * 2 * Double.pi,
				flipRate: 0.15 + random.next() * 0.2,
				terminalVelocity: 1.0 + random.next() * 0.8,
				flutterRate: 0.08 + random.next() * 0.08,
				fadeStart: 0.75 + random.next() * 0.4,
				color: Int(random.next() * Double(Self.colorCount)) % Self.colorCount
			)
		}
	}

	public var duration: Double { Motion.Duration.confetti }

	/// The pieces still visible `time` seconds after the burst; none once it is over.
	public func frames(at time: Double) -> [Frame] {
		guard time >= 0, time < duration else { return [] }
		let steps = Int(time / Self.step)
		return pieces.compactMap { piece in
			let opacity = min(max(1 - max(0, time - piece.fadeStart) / Self.fadeLength, 0), 1)
			guard opacity > 0 else { return nil }
			var x = piece.startX, y = 0.0, vx = piece.velocityX, vy = piece.velocityY, rotation = piece.rotation, phase = piece.phase
			for step in 0..<steps {
				vy += Self.gravity
				if vy > 0 {
					vx *= Self.flutterDrag
					vy = min(vy * Self.fallDrag, piece.terminalVelocity)
					x += sin(Double(step) * piece.flutterRate + piece.phase) * Self.flutterSway
				} else {
					vx *= Self.riseDrag
					vy *= Self.riseDrag
				}
				x += vx
				y += vy
				rotation += piece.spin
				phase += piece.flipRate
			}
			return Frame(x: x, y: y, rotation: rotation, flip: cos(phase), opacity: opacity, piece: piece)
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
