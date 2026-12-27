import CoreGraphics

/// A line through these points with every corner rounded.
func route(_ points: [(CGFloat, CGFloat)], radius: CGFloat = 44) -> CGPath {
	let path = CGMutablePath(), at = points.map { CGPoint(x: $0.0, y: $0.1) }
	path.move(to: at[0])
	for i in 1..<at.count - 1 { path.addArc(tangent1End: at[i], tangent2End: at[i + 1], radius: radius) }
	path.addLine(to: at[at.count - 1])
	return path
}

func outline(_ path: CGPath, _ width: CGFloat) -> CGPath {
	path.copy(strokingWithWidth: width, lineCap: .butt, lineJoin: .round, miterLimit: 4)
}

extension CardPen {
	/// Four-point stars scattered over a box. In the dark a few of them light up.
	func stars(_ area: CGRect, count: Int, seed: UInt64, _ ink: CardInk, glow: CardInk, size: CGFloat = 8, clear: (CGFloat, CGFloat) -> Bool = { _, _ in true }) {
		var dice = CardDice(seed)
		for i in 0..<count {
			let x = dice.roll(area.minX, area.maxX), y = dice.roll(area.minY, area.maxY), r = dice.roll()
			guard clear(x, y) else { continue }
			if i % 4 == 0 {
				fill(star(x, y, size * (0.8 + 0.5 * r), points: 4, waist: 0.24), ink)
				glowFill(star(x, y, size * (0.8 + 0.5 * r), points: 4, waist: 0.24), glow, reach: size * 0.7)
			} else { disc(x, y, 1.5 + 1.8 * r, ink) }
		}
	}

	/// A block with a grid of windows. `lit` says which ones glow after dark.
	func tower(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, to bottom: CGFloat, _ body: CardInk, _ pane: CardInk, columns: Int, rows: Int, glow: CardInk, seed: UInt64, paneOpacity: CGFloat = 0.75) {
		rect(x, y, w, bottom - y, body)
		var dice = CardDice(seed)
		let cell = w / (CGFloat(columns) + 0.4), tall = (bottom - y) / (CGFloat(rows) + 0.6)
		let dull = CGMutablePath(), lit = CGMutablePath()
		for row in 0..<rows {
			for column in 0..<columns {
				let pane = CGRect(x: x + cell * (CGFloat(column) + 0.45), y: y + tall * (CGFloat(row) + 0.5), width: cell * 0.5, height: tall * 0.52)
				if isDark, dice.roll() < 0.42 { lit.addRect(pane) } else { dull.addRect(pane) }
			}
		}
		fill(dull, pane, isDark ? 0.3 : paneOpacity)
		if isDark { line(lit, glow, 5, 0.16); fill(lit, glow) }
	}

	func sail(_ x: CGFloat, _ y: CGFloat, _ size: CGFloat, hull: CardInk, _ jib: CardInk, _ main: CardInk, flip: Bool = false) {
		at(x, y, scale: size, flip: flip) {
			fill("M3 -62C30 -42 40 -22 42 -8H3Z", main)
			fill("M-3 -54C-22 -36 -28 -20 -30 -8H-3Z", jib)
			line("M0 -66V0", hull, 3)
			fill("M-36 -4H46L36 12H-26Z", hull)
		}
	}

	/// A cloud of flat-bottomed puffs, shaded with level cuts.
	func cloud(_ x: CGFloat, _ y: CGFloat, _ scale: CGFloat, _ body: CardInk, _ cut: CardInk, _ opacity: CGFloat = 1) {
		at(x, y, scale: scale) {
			let puff = "M-90 0C-108 0 -112 -26 -88 -30C-84 -58 -46 -62 -34 -44C-20 -74 30 -72 36 -40C62 -54 88 -34 80 -22C106 -22 104 0 88 0Z"
			fill(puff, body, opacity)
			engrave(puff, cut, gap: 7, 0.7 * opacity, step: 9, weight: { q in 0.12 + max(0, q.y + 40) / 90 })
		}
	}
}
