import SwiftUI

/// What the lockup's coin shows when a day turns it over.
public enum CoinBack: Hashable, Sendable {
	/// A year, by its last two digits.
	case year(Int)
	case pumpkin, snowflake, firework
	case tree, dreidel, crescent
	case blossom, sun, leaf

	/// The device on the 64-unit coin, cut out of its disc.
	var device: Path {
		switch self {
		case .year(let year): Self.digits(year)
		case .pumpkin: Self.face
		case .snowflake: Self.crystal
		case .firework: Self.burst
		case .tree: Path(svg: "M32 8L44 24H38L48 36H41L52 49H35.5V56H28.5V49H12L23 36H16L26 24H20Z")
		case .dreidel: Self.dreidelShape
		case .crescent: Self.crescentShape
		case .blossom: Self.blossomShape
		case .sun: Self.sunShape
		case .leaf: Self.leafShape
		}
	}

	private static let center = CGPoint(x: 32, y: 32)

	private static func digits(_ year: Int) -> Path {
		let text = (year % 100).formatted(.number.precision(.integerLength(2)).grouping(.never))
		let size: CGFloat = 35
		let base = NSFont.systemFont(ofSize: size, weight: .heavy)
		let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? base
		let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .kern: -1]))
		let outline = CGMutablePath()
		for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
			for index in 0..<CTRunGetGlyphCount(run) {
				var glyph = CGGlyph(), position = CGPoint.zero
				CTRunGetGlyphs(run, CFRange(location: index, length: 1), &glyph)
				CTRunGetPositions(run, CFRange(location: index, length: 1), &position)
				guard let letter = CTFontCreatePathForGlyph(font, glyph, nil) else { continue }
				outline.addPath(letter, transform: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: position.x, ty: 0))
			}
		}
		let box = outline.boundingBoxOfPath
		return Path(outline).applying(CGAffineTransform(translationX: 32 - box.midX, y: 32 - box.midY))
	}

	private static let face = Path(svg: "M13 29L21.5 16L30 29ZM34 29L42.5 16L51 29ZM11 36L18 43.5L25 37.5L32 44.5L39 37.5L46 43.5L53 36C50 48 42.5 54.5 32 54.5C21.5 54.5 14 48 11 36Z")

	private static let crystal: Path = {
		var lines = Path()
		for arm in 0..<6 {
			let angle = Double(arm) * .pi / 3 - .pi / 2
			lines.move(to: center)
			lines.addLine(to: Engraving.at(center, 23.5, angle))
			let fork = Engraving.at(center, 12.5, angle)
			for side in [-1.0, 1.0] {
				lines.move(to: fork)
				lines.addLine(to: Engraving.at(fork, 9, angle + side * .pi / 3.4))
			}
		}
		return lines.strokedPath(StrokeStyle(lineWidth: 4.4, lineCap: .round, lineJoin: .round)).normalized(eoFill: false)
	}()

	/// Three rings of sparks, each leaning a little further, with none of them touching.
	private static let burst: Path = {
		var path = Path()
		for (ring, count) in [(0, 8), (1, 8)] {
			for spark in 0..<count {
				let angle = (Double(spark) + (ring == 0 ? 0 : 0.5)) / Double(count) * 2 * .pi - .pi / 2
				let inner: CGFloat = ring == 0 ? 8 : 14, outer: CGFloat = ring == 0 ? 20 : 21.5
				var line = Path()
				line.move(to: Engraving.at(center, inner, angle))
				line.addLine(to: Engraving.at(center, outer, angle))
				path.addPath(line.strokedPath(StrokeStyle(lineWidth: ring == 0 ? 4.2 : 3.2, lineCap: .round)))
				if ring == 0 { path.addPath(Engraving.circle(Engraving.at(center, 25.5, angle), 2)) }
			}
		}
		return path
	}()

	private static let dreidelShape: Path = {
		var path = Path(svg: "M29 8H35V18H29ZM18 21H46V38L32 55L18 38Z")
		path = path.subtracting(Path(svg: "M24.5 27H39.5V31H37V39H33V31H24.5Z"))
		return path
	}()

	private static let crescentShape: Path = Engraving.circle(CGPoint(x: 30, y: 32), 21)
		.subtracting(Engraving.circle(CGPoint(x: 39, y: 27.5), 17))

	private static let blossomShape: Path = {
		var petals = Path()
		for petal in 0..<5 {
			petals = petals.union(Engraving.circle(Engraving.at(center, 12.5, Double(petal) * 2 * .pi / 5 - .pi / 2), 8.8))
		}
		return petals.subtracting(Engraving.circle(center, 5))
	}()

	private static let sunShape: Path = {
		var path = Engraving.circle(center, 10.5)
		for ray in 0..<8 {
			let angle = Double(ray) * .pi / 4
			var line = Path()
			line.move(to: Engraving.at(center, 17, angle))
			line.addLine(to: Engraving.at(center, 23, angle))
			path.addPath(line.strokedPath(StrokeStyle(lineWidth: 4.6, lineCap: .round)))
		}
		return path
	}()

	private static let leafShape: Path = {
		let blade = Path(svg: "M34 8C53 20 52 41 35 47.5L36 57H31L31 47.5C12 42 13 21 34 8Z")
		var veins = Path()
		veins.move(to: CGPoint(x: 33.4, y: 19))
		veins.addLine(to: CGPoint(x: 33.2, y: 47))
		for (y, reach) in [(29.0, 7.0), (37.5, 8.5)] {
			veins.move(to: CGPoint(x: 33.3, y: y + 5))
			veins.addLine(to: CGPoint(x: 33.3 - reach, y: y))
			veins.move(to: CGPoint(x: 33.3, y: y + 5))
			veins.addLine(to: CGPoint(x: 33.3 + reach, y: y))
		}
		return blade.subtracting(veins.strokedPath(StrokeStyle(lineWidth: 2.2, lineCap: .round)))
	}()
}

/// The coin turned over: a disc with the day's device cut out of it.
public struct CoinBackMark: View {
	private let back: CoinBack
	private let size: CGFloat

	public init(_ back: CoinBack, size: CGFloat) {
		self.back = back
		self.size = size
	}

	public var body: some View {
		Canvas { context, canvas in
			let grid = context.onGrid(canvas)
			let center = CGPoint(x: 32, y: 32)
			if back == .pumpkin {
				grid.fill(Engraving.circle(center, 32), with: .color(.seasonalPumpkin))
				if size >= 40 {
					var ribs = Path()
					for reach in [11.0, 22.0] {
						ribs.addEllipse(in: CGRect(x: 32 - reach, y: 1, width: 2 * reach, height: 62))
					}
					grid.stroke(ribs, with: .color(.seasonalPumpkinFace.opacity(0.14)), lineWidth: 1.6)
				}
				grid.fill(back.device, with: .color(.seasonalPumpkinFace))
			} else {
				var disc = Engraving.circle(center, 32)
				disc.addPath(back.device)
				grid.fill(disc, with: .foreground, style: FillStyle(eoFill: true))
				if size >= 40 {
					var knock = grid
					knock.blendMode = .destinationOut
					knock.stroke(Engraving.circle(center, 29.3), with: .color(.textPrimary), lineWidth: 0.9)
				}
			}
		}
		.frame(width: size, height: size)
	}
}

/// The lockup with its coin turned over to `back`, or the plain lockup when there is none.
public struct TurnedLockup: View {
	private let capHeight: CGFloat
	private let back: CoinBack?
	private let start: Date?

	/// The coin turns from `start`; with none it already shows its back.
	public init(capHeight: CGFloat, back: CoinBack?, turningFrom start: Date? = nil) {
		self.capHeight = capHeight
		self.back = back
		self.start = start
	}

	public var body: some View {
		LockupFrame(capHeight: capHeight) { diameter in
			if let back {
				PlayedOnce(from: start, length: Motion.Duration.coinTurn) { time in
					CoinTurn(back: back, size: diameter, time: time)
				}
			} else {
				CoinMark(small: diameter < 33)
			}
		} wordmark: {
			Wordmark()
		}
	}
}

/// The coin turning once from its $ to its back.
public struct CoinTurn: View {
	let back: CoinBack
	let size: CGFloat
	let time: Double?

	public init(back: CoinBack, size: CGFloat, time: Double? = nil) {
		self.back = back
		self.size = size
		self.time = time
	}

	public var body: some View {
		let turned = time.map { Engraving.share($0, from: 0, over: Motion.Duration.coinTurn) } ?? 1
		ZStack {
			if turned < 0.5 {
				CoinMark(small: size < 33)
			} else {
				CoinBackMark(back, size: size)
			}
		}
		.frame(width: size, height: size)
		.scaleEffect(x: max(abs(cos(.pi * turned)), 0.02))
	}
}
