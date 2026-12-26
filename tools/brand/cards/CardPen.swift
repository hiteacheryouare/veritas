import CoreGraphics
import Foundation

/// A piece of card art, as data. A port draws the same list with its own canvas.
public indirect enum CardMark {
	case fill(CGPath, CardInk, opacity: CGFloat, evenOdd: Bool)
	case line(CGPath, CardInk, width: CGFloat, opacity: CGFloat, dash: [CGFloat], round: Bool)
	/// The soft violet light from the top of a card in the dark.
	case lamp(center: CGPoint, radius: CGFloat)
	/// One color fading to nothing from the middle out. Metal, mist and color fields are built from these.
	case haze(center: CGPoint, radius: CGFloat, CardInk, opacity: CGFloat)
	case group([CardMark], place: CGAffineTransform, clip: CGPath?, opacity: CGFloat)
}

public protocol CardShape {
	var cardPath: CGPath { get }
}

extension CGPath: CardShape {
	public var cardPath: CGPath { self }
}

extension String: CardShape {
	public var cardPath: CGPath { CardPathText.path(self) }
}

/// Draws on a canvas of 856 by 540, a tenth of a millimeter to a unit, with y down.
public final class CardPen {
	public static let size = CGSize(width: 856, height: 540)
	public static let corner: CGFloat = 31.8
	/// Where the strip starts on the narrowest card, 240 points wide. A design keeps its subject above it.
	public static let stripTop: CGFloat = 354

	public private(set) var marks: [CardMark] = []
	public let tints: CardTints
	public var isDark: Bool { tints.isDark }

	public init(_ tints: CardTints) {
		self.tints = tints
	}

	// MARK: Basics

	public func fill(_ shape: some CardShape, _ ink: CardInk, _ opacity: CGFloat = 1, evenOdd: Bool = false) {
		marks.append(.fill(shape.cardPath, ink, opacity: opacity, evenOdd: evenOdd))
	}

	public func line(_ shape: some CardShape, _ ink: CardInk, _ width: CGFloat, _ opacity: CGFloat = 1, dash: [CGFloat] = [], round: Bool = true) {
		marks.append(.line(shape.cardPath, ink, width: width, opacity: opacity, dash: dash, round: round))
	}

	public func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ ink: CardInk, _ opacity: CGFloat = 1, corner: CGFloat = 0) {
		fill(box(x, y, w, h, corner), ink, opacity)
	}

	public func disc(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ ink: CardInk, _ opacity: CGFloat = 1) {
		fill(oval(x, y, r, r), ink, opacity)
	}

	public func ring(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ ink: CardInk, _ width: CGFloat, _ opacity: CGFloat = 1, dash: [CGFloat] = []) {
		line(oval(x, y, r, r), ink, width, opacity, dash: dash, round: false)
	}

	/// The whole card in one color, with the lamp over it in the dark.
	public func paper(_ ink: CardInk, lamp x: CGFloat = 0.5) {
		rect(0, 0, Self.size.width, Self.size.height, ink)
		if isDark { marks.append(.lamp(center: CGPoint(x: x * Self.size.width, y: -70), radius: 640)) }
	}

	/// A soft patch of color. Squash or turn it with `at`.
	public func haze(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ ink: CardInk, _ opacity: CGFloat = 1) {
		marks.append(.haze(center: CGPoint(x: x, y: y), radius: r, ink, opacity: opacity))
	}

	// MARK: Grouping

	private func collect(_ draw: () -> Void) -> [CardMark] {
		let kept = marks
		marks = []
		draw()
		defer { marks = kept }
		return marks
	}

	public func at(_ x: CGFloat, _ y: CGFloat, turn: CGFloat = 0, scale: CGFloat = 1, flip: Bool = false, _ draw: () -> Void) {
		let inner = collect(draw)
		let place = CGAffineTransform(translationX: x, y: y).rotated(by: turn * .pi / 180).scaledBy(x: flip ? -scale : scale, y: scale)
		marks.append(.group(inner, place: place, clip: nil, opacity: 1))
	}

	/// Moves a whole scene up. Draw its ground deep enough to still reach the bottom edge.
	public func raise(_ by: CGFloat, _ draw: () -> Void) { at(0, -by, draw) }

	public func clip(_ shape: some CardShape, _ draw: () -> Void) {
		let inner = collect(draw)
		marks.append(.group(inner, place: .identity, clip: shape.cardPath, opacity: 1))
	}

	public func fade(_ opacity: CGFloat, _ draw: () -> Void) {
		let inner = collect(draw)
		marks.append(.group(inner, place: .identity, clip: nil, opacity: opacity))
	}

	// MARK: Engraving

	/// Parallel cuts that swell and thin, the way an engraver shades a form.
	/// `weight` runs 0 to 1 at a point; a full cut closes to 0.86 of the gap.
	/// `bend` pushes a cut off its line, for a rounded or rippled surface.
	public func engrave(_ shape: some CardShape, _ ink: CardInk, gap: CGFloat = 8, angle: CGFloat = 0, _ opacity: CGFloat = 1, step: CGFloat = 7, bend: (CGPoint) -> CGFloat = { _ in 0 }, weight: (CGPoint) -> CGFloat) {
		let area = shape.cardPath
		let box = area.boundingBoxOfPath
		let turn = angle * .pi / 180
		let along = CGVector(dx: cos(turn), dy: sin(turn)), across = CGVector(dx: -sin(turn), dy: cos(turn))
		let center = CGPoint(x: box.midX, y: box.midY)
		let reach = hypot(box.width, box.height) / 2 + gap * 2
		let cuts = CGMutablePath()
		var offset = -(reach / gap).rounded() * gap
		while offset <= reach {
			var upper: [CGPoint] = [], lower: [CGPoint] = []
			func close() {
				defer { upper = []; lower = [] }
				guard upper.count > 1 else { return }
				cuts.move(to: upper[0])
				upper.dropFirst().forEach { cuts.addLine(to: $0) }
				lower.reversed().forEach { cuts.addLine(to: $0) }
				cuts.closeSubpath()
			}
			var t = -reach
			while t <= reach {
				let flat = CGPoint(x: center.x + along.dx * t + across.dx * offset, y: center.y + along.dy * t + across.dy * offset)
				let slack = gap * 5
				if flat.x < box.minX - slack || flat.x > box.maxX + slack || flat.y < box.minY - slack || flat.y > box.maxY + slack {
					close()
				} else {
					let push = bend(flat)
					let half = min(max(weight(flat), 0), 1) * gap * 0.43
					if half < 0.12 { close() } else {
						upper.append(CGPoint(x: flat.x + across.dx * (push - half), y: flat.y + across.dy * (push - half)))
						lower.append(CGPoint(x: flat.x + across.dx * (push + half), y: flat.y + across.dy * (push + half)))
					}
				}
				t += step
			}
			close()
			offset += gap
		}
		clip(area) { fill(cuts, ink, opacity) }
	}

	/// A ball lit from the upper left.
	public func engraveBall(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ ink: CardInk, gap: CGFloat = 8, angle: CGFloat = 45, _ opacity: CGFloat = 1) {
		engrave(oval(x, y, r, r), ink, gap: gap, angle: angle, opacity, bend: { p in
			let u = (p.x - x) / r, v = (p.y - y) / r
			return (u * u + v * v) * r * 0.1
		}, weight: { p in
			let u = (p.x - x) / r, v = (p.y - y) / r
			return max(0, hypot(u + 0.35, v + 0.4) - 0.42) * 0.85
		})
	}

	/// Overlapping wheels of petals, the figure at the heart of a bank note.
	public func rosette(_ x: CGFloat, _ y: CGFloat, radius: CGFloat, swing: CGFloat, petals: Int, turns: Int, _ ink: CardInk, _ width: CGFloat, _ opacity: CGFloat = 1) {
		let path = CGMutablePath()
		for turn in 0..<turns {
			let shift = CGFloat(turn) / CGFloat(turns) * 2 * .pi
			path.addPath(polar(x, y, steps: petals * 20) { radius + swing * cos(CGFloat(petals) * $0 + shift) })
		}
		line(path, ink, width, opacity)
	}

	/// A woven band running right from a point.
	public func lace(_ x: CGFloat, _ y: CGFloat, length: CGFloat, swing: CGFloat, period: CGFloat, strands: Int, _ ink: CardInk, _ width: CGFloat, _ opacity: CGFloat = 1) {
		let path = CGMutablePath()
		for strand in 0..<strands {
			let shift = CGFloat(strand) / CGFloat(strands)
			path.addPath(graph(from: x, to: x + length, step: 7) { y + swing * sin((($0 - x) / period + shift) * 2 * .pi) })
		}
		line(path, ink, width, opacity)
	}

	/// Wedges from a point, out past the card's edges.
	public func rays(_ x: CGFloat, _ y: CGFloat, count: Int, _ ink: CardInk, _ opacity: CGFloat = 1, share: CGFloat = 0.5, from inner: CGFloat = 0, to outer: CGFloat = 1100, turn: CGFloat = 0) {
		let path = CGMutablePath()
		let slice = 2 * .pi / CGFloat(count)
		for i in 0..<count {
			let a = CGFloat(i) * slice + turn * .pi / 180, b = a + slice * share
			path.move(to: CGPoint(x: x + inner * cos(a), y: y + inner * sin(a)))
			path.addLine(to: CGPoint(x: x + outer * cos(a), y: y + outer * sin(a)))
			path.addLine(to: CGPoint(x: x + outer * cos(b), y: y + outer * sin(b)))
			path.addLine(to: CGPoint(x: x + inner * cos(b), y: y + inner * sin(b)))
			path.closeSubpath()
		}
		fill(path, ink, opacity)
	}

	// MARK: Under the lamp

	/// A glow without a blur: wide faint copies under the solid one. Draws only in the dark.
	public func glowLine(_ shape: some CardShape, _ ink: CardInk, _ width: CGFloat, dash: [CGFloat] = []) {
		guard isDark else { return }
		let passes: [(CGFloat, CGFloat)] = [(4.6, 0.1), (3, 0.16), (1.9, 0.3), (1, 1)]
		for (share, opacity) in passes { line(shape, ink, width * share, opacity, dash: dash) }
	}

	public func glowFill(_ shape: some CardShape, _ ink: CardInk, reach: CGFloat = 16) {
		guard isDark else { return }
		let passes: [(CGFloat, CGFloat)] = [(2, 0.1), (1.2, 0.16), (0.6, 0.28)]
		for (share, opacity) in passes { line(shape, ink, reach * share, opacity) }
		fill(shape, ink)
	}

	/// Loose fibers in the paper.
	public func fibers(_ places: [(x: CGFloat, y: CGFloat, turn: CGFloat)], _ inks: [CardInk]) {
		guard isDark else { return }
		for (i, place) in places.enumerated() {
			at(place.x, place.y, turn: place.turn) { glowLine("M-20 4Q-8 -10 3 0T22 -3", inks[i % inks.count], 4.5) }
		}
	}
}

// MARK: - Shapes

public func oval(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> CGPath {
	CGPath(ellipseIn: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2), transform: nil)
}

public func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ corner: CGFloat = 0) -> CGPath {
	let r = min(corner, w / 2, h / 2)
	return CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil)
}

public func joined(_ paths: [CGPath]) -> CGPath {
	let all = CGMutablePath()
	paths.forEach { all.addPath($0) }
	return all
}

public func poly(_ points: [CGPoint]) -> CGPath {
	let path = CGMutablePath()
	path.addLines(between: points)
	path.closeSubpath()
	return path
}

public func spoke(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ a: CGFloat) -> CGPoint {
	CGPoint(x: x + r * cos(a), y: y + r * sin(a))
}

public func polar(_ x: CGFloat, _ y: CGFloat, steps: Int = 240, from start: CGFloat = 0, _ reach: (CGFloat) -> CGFloat) -> CGPath {
	poly((0..<steps).map { i in
		let a = start + CGFloat(i) / CGFloat(steps) * 2 * .pi
		let r = reach(a)
		return CGPoint(x: x + r * cos(a), y: y + r * sin(a))
	})
}

public func graph(from start: CGFloat, to end: CGFloat, step: CGFloat = 6, _ y: (CGFloat) -> CGFloat) -> CGPath {
	let path = CGMutablePath()
	let count = max(Int(((end - start) / step).rounded(.up)), 1)
	path.addLines(between: (0...count).map { i in
		let x = start + (end - start) * CGFloat(i) / CGFloat(count)
		return CGPoint(x: x, y: y(x))
	})
	return path
}

/// Everything under a graph, down to the card's bottom edge.
public func land(step: CGFloat = 6, _ y: (CGFloat) -> CGFloat) -> CGPath {
	let path = graph(from: -20, to: 876, step: step, y).mutableCopy()!
	path.addLine(to: CGPoint(x: 876, y: 560))
	path.addLine(to: CGPoint(x: -20, y: 560))
	path.closeSubpath()
	return path
}

public func star(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, points: Int = 5, waist: CGFloat = 0.42) -> CGPath {
	poly((0..<points * 2).map { i in
		let a = -CGFloat.pi / 2 + CGFloat(i) * .pi / CGFloat(points)
		let reach = i % 2 == 0 ? r : r * waist
		return CGPoint(x: x + reach * cos(a), y: y + reach * sin(a))
	})
}

/// The same numbers every time, so a card never changes between two draws.
public struct CardDice {
	private var state: UInt64
	public init(_ seed: UInt64) { state = seed &* 0x9e3779b97f4a7c15 | 1 }
	public mutating func roll() -> CGFloat {
		state ^= state << 13
		state ^= state >> 7
		state ^= state << 17
		return CGFloat(state % 100_000) / 100_000
	}
	public mutating func roll(_ low: CGFloat, _ high: CGFloat) -> CGFloat { low + (high - low) * roll() }
}
