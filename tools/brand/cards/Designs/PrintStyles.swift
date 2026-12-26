import CoreGraphics

/// The ways a card can be made besides engraving. Each one gathers its marks into a few paths:
/// one path per dot is slow to walk, and one path of ten thousand dots is far slower to fill.
extension CardPen {
	/// Three parallel lines along one path, the way inline letters are cut.
	func inline(_ shape: some CardShape, _ ink: CardInk, _ ground: CardInk, _ width: CGFloat) {
		let path = shape.cardPath
		fill(path.copy(strokingWithWidth: width, lineCap: .butt, lineJoin: .miter, miterLimit: 8), ink)
		fill(path.copy(strokingWithWidth: width * 0.68, lineCap: .butt, lineJoin: .miter, miterLimit: 8), ground)
		fill(path.copy(strokingWithWidth: width * 0.22, lineCap: .butt, lineJoin: .miter, miterLimit: 8), ink)
	}

	/// Round dots on a turned grid. `tone` runs 0 to 1 and sets how big a dot is.
	func halftone(_ shape: some CardShape, _ ink: CardInk, gap: CGFloat = 9, angle: CGFloat = 22, _ opacity: CGFloat = 1, tone: (CGPoint) -> CGFloat) {
		let area = shape.cardPath, box = area.boundingBoxOfPath, turn = angle * .pi / 180
		let reach = Int((hypot(box.width, box.height) / 2 / gap).rounded(.up)) + 1
		var batches: [CGMutablePath] = [], count = 0
		for row in -reach...reach {
			for column in -reach...reach {
				let u = CGFloat(column) * gap, v = CGFloat(row) * gap
				let at = CGPoint(x: box.midX + u * cos(turn) - v * sin(turn), y: box.midY + u * sin(turn) + v * cos(turn))
				guard box.insetBy(dx: -gap, dy: -gap).contains(at) else { continue }
				let r = min(max(tone(at), 0), 1).squareRoot() * gap * 0.66
				guard r > gap * 0.07 else { continue }
				if count % 160 == 0 { batches.append(CGMutablePath()) }
				count += 1
				batches[batches.count - 1].addEllipse(in: CGRect(x: at.x - r, y: at.y - r, width: r * 2, height: r * 2))
			}
		}
		clip(area) { batches.forEach { fill($0, ink, opacity) } }
	}

	/// A sheet of paper lying on whatever is under it, lit from the upper left.
	func paperCut(_ shape: some CardShape, _ ink: CardInk, lift: CGFloat = 10, shadow: CardInk = 0x0b0d18) {
		let path = shape.cardPath
		for step in stride(from: CGFloat(1), to: 0, by: -0.25) {
			at(lift * 0.45 * step, lift * step) { line(path, shadow, lift * 0.5 * step, 0.07); fill(path, shadow, isDark ? 0.17 : 0.075) }
		}
		fill(path, ink)
		clip(path) { at(1.6, 2) { line(path, 0xffffff, 3, isDark ? 0.1 : 0.34) } }
	}

	/// Flat steps from one color to the next. `stops` run 0 to 1 down the area.
	func steps(_ area: CGRect, _ stops: [(CGFloat, CardInk)], count: Int, _ opacity: CGFloat = 1, across: Bool = false) {
		let size = (across ? area.width : area.height) / CGFloat(count)
		for i in 0..<count {
			let share = (CGFloat(i) + 0.5) / CGFloat(count)
			let next = stops.firstIndex { $0.0 >= share } ?? stops.count - 1, last = max(next - 1, 0)
			let span = stops[next].0 - stops[last].0
			let ink = span <= 0 ? stops[next].1 : stops[next].1.mixed(Double((share - stops[last].0) / span), into: stops[last].1)
			let start = CGFloat(i) * size, long = size + (i == count - 1 || opacity < 1 ? 0 : 1)
			if across { rect(area.minX + start, area.minY, long, area.height, ink, opacity) } else { rect(area.minX, area.minY + start, area.width, long, ink, opacity) }
		}
	}

	/// Small hand-set tiles. `color` says what a tile is, or nil to leave the grout.
	func mosaic(_ area: CGRect, tile: CGFloat, seed: UInt64, grout: CGFloat = 0.13, color: (CGPoint) -> CardInk?) {
		var dice = CardDice(seed), sets: [CardInk: CGMutablePath] = [:], order: [CardInk] = []
		let columns = Int((area.width / tile).rounded(.up)), rows = Int((area.height / tile).rounded(.up))
		for row in 0..<rows {
			for column in 0..<columns {
				let x = area.minX + CGFloat(column) * tile, y = area.minY + CGFloat(row) * tile
				let glaze = Int(dice.roll() * 3)
				func nudge() -> CGFloat { dice.roll(-0.05, 0.05) * tile }
				let g = grout / 2 * tile
				let corners = [CGPoint(x: x + g + nudge(), y: y + g + nudge()), CGPoint(x: x + tile - g + nudge(), y: y + g + nudge()), CGPoint(x: x + tile - g + nudge(), y: y + tile - g + nudge()), CGPoint(x: x + g + nudge(), y: y + tile - g + nudge())]
				guard let base = color(CGPoint(x: x + tile / 2, y: y + tile / 2)) else { continue }
				let ink = glaze == 0 ? base : base.mixed(0.9, into: glaze == 1 ? 0xffffff : 0x000000)
				if sets[ink] == nil { sets[ink] = CGMutablePath(); order.append(ink) }
				sets[ink]!.addLines(between: corners)
				sets[ink]!.closeSubpath()
			}
		}
		for ink in order { fill(sets[ink]!, ink) }
	}

	/// The whole card in square pixels, one color each, or nil for whatever is behind.
	func grid(_ size: CGFloat, _ color: (Int, Int) -> CardInk?) {
		var sets: [CardInk: CGMutablePath] = [:], order: [CardInk] = []
		for y in 0..<Int((Self.size.height / size).rounded(.up)) {
			var x = 0
			while x < Int(Self.size.width / size) {
				let ink = color(x, y), start = x
				while x < Int(Self.size.width / size), color(x, y) == ink { x += 1 }
				guard let ink else { continue }
				if sets[ink] == nil { sets[ink] = CGMutablePath(); order.append(ink) }
				sets[ink]!.addRect(CGRect(x: CGFloat(start) * size, y: CGFloat(y) * size, width: CGFloat(x - start) * size + 0.4, height: size + 0.4))
			}
		}
		for ink in order { fill(sets[ink]!, ink) }
	}

	/// Square pixels from rows of letters. A space is left empty.
	func pixels(_ rows: [String], x: CGFloat, y: CGFloat, size: CGFloat, _ inks: [Character: CardInk]) {
		var sets: [Character: CGMutablePath] = [:]
		for (row, text) in rows.enumerated() {
			for (column, letter) in text.enumerated() where inks[letter] != nil {
				if sets[letter] == nil { sets[letter] = CGMutablePath() }
				sets[letter]!.addRect(CGRect(x: x + CGFloat(column) * size, y: y + CGFloat(row) * size, width: size + 0.4, height: size + 0.4))
			}
		}
		for letter in sets.keys.sorted() { fill(sets[letter]!, inks[letter]!) }
	}

	/// The short tapering cuts a gouge leaves when it clears a linoleum block.
	func gouges(_ shape: some CardShape, _ ink: CardInk, seed: UInt64, gap: CGFloat = 16, length: CGFloat = 34, width: CGFloat = 4, _ opacity: CGFloat = 1, angle: (CGPoint) -> CGFloat, keep: (CGPoint) -> CGFloat = { _ in 0.8 }) {
		let area = shape.cardPath, box = area.boundingBoxOfPath
		var dice = CardDice(seed)
		let cuts = CGMutablePath()
		var y = box.minY
		while y < box.maxY + gap {
			var x = box.minX + dice.roll(-length, 0)
			while x < box.maxX + length {
				let at = CGPoint(x: x, y: y + dice.roll(-0.25, 0.25) * gap), wants = dice.roll()
				let long = length * dice.roll(0.55, 1.1), wide = width * dice.roll(0.6, 1.2)
				if wants < keep(at) {
					let a = angle(at), along = CGVector(dx: cos(a), dy: sin(a))
					let tip = CGPoint(x: at.x - along.dx * long / 2, y: at.y - along.dy * long / 2), end = CGPoint(x: at.x + along.dx * long / 2, y: at.y + along.dy * long / 2)
					cuts.move(to: tip)
					cuts.addQuadCurve(to: end, control: CGPoint(x: at.x + along.dx * long * 0.2 - along.dy * wide, y: at.y + along.dy * long * 0.2 + along.dx * wide))
					cuts.addQuadCurve(to: tip, control: CGPoint(x: at.x + along.dx * long * 0.2 + along.dy * wide, y: at.y + along.dy * long * 0.2 - along.dx * wide))
				}
				x += length * dice.roll(0.9, 1.35)
			}
			y += gap
		}
		clip(area) { fill(cuts, ink, opacity) }
	}

	/// Dots thrown at a surface. `odds` runs 0 to 1 at a point.
	func stipple(_ area: CGRect, count: Int, seed: UInt64, sizes: ClosedRange<CGFloat>, _ ink: CardInk, _ opacity: CGFloat = 1, odds: (CGPoint) -> CGFloat) {
		var dice = CardDice(seed)
		let dots = CGMutablePath()
		for _ in 0..<count {
			let at = CGPoint(x: dice.roll(area.minX, area.maxX), y: dice.roll(area.minY, area.maxY)), wants = dice.roll(), size = dice.roll(sizes.lowerBound, sizes.upperBound)
			if wants < odds(at) { dots.addRect(CGRect(x: at.x - size / 2, y: at.y - size / 2, width: size, height: size)) }
		}
		fill(dots, ink, opacity)
	}
}
