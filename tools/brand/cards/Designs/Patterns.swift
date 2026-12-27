import CoreGraphics

/// Lines only, in five colors each. These have no subject, so they suit any card.
enum PatternCards {
	static let all = [rosette, waves, rays, contours, spiral, scales, weave, stars]

	static let inks = [
		CardColorway("Ink", ground: 0x25365a, shade: 0x2f4470, line: 0x7f9bd0, ink: 0x101a32, light: 0xf6f4ea, main: 0xc9d6ef, second: 0x4a66a0, third: 0xf0c566, glow: 0x7df0ff, spark: 0xffd66b),
		CardColorway("Persimmon", ground: 0xe8693f, shade: 0xdc5a30, line: 0xf8b795, ink: 0x3f1510, light: 0xfff6e8, main: 0xffe0c4, second: 0xb93f20, third: 0xffd26b, glow: 0x7dfcff, spark: 0xffb35a),
		CardColorway("Moss", ground: 0x4c6b4a, shade: 0x587955, line: 0xa9c79f, ink: 0x172a1a, light: 0xfafbea, main: 0xdcebcd, second: 0x33502f, third: 0xf0cf72, glow: 0xb9ff7a, spark: 0xffb35a),
		CardColorway("Bone", ground: 0xf0e8d8, shade: 0xe4d9c3, line: 0xa8957a, ink: 0x3a3028, light: 0xfffdf6, main: 0x7a6750, second: 0xd3c3a6, third: 0xc4553a, glow: 0xffd98a, spark: 0xff8fb0),
		CardColorway("Fig", ground: 0x6a3a5f, shade: 0x79466d, line: 0xcf9fc2, ink: 0x260f24, light: 0xfff6f8, main: 0xf3d6e6, second: 0x4c2645, third: 0xf0a86a, glow: 0xff9ad8, spark: 0x9dffd0)
	]

	static let rosette = CardDesign("rosette", "Rosette", .patterns, focus: (428, 190, 1.4), inks) { p, c in
		p.paper(c.ground)
		p.engrave(box(0, 0, 856, 540), c.shade, gap: 9, angle: 45, 1, step: 16, weight: { _ in 0.5 })
		for (r, swing, petals, turns, w) in [(330, 60, 36, 6, 1.4), (232, 44, 28, 7, 1.5), (146, 40, 20, 7, 1.6), (70, 34, 12, 7, 1.7)] as [(CGFloat, CGFloat, Int, Int, CGFloat)] { p.rosette(428, 190, radius: r, swing: swing, petals: petals, turns: turns, r == 232 ? c.main : c.line, w, 0.95) }
		for r in [390, 281, 189, 107] as [CGFloat] { p.ring(428, 190, r, c.main, 2.2, 0.9); p.ring(428, 190, r + 7, c.main, 1, 0.8); p.glowLine(oval(428, 190, r, r), r == 189 ? c.spark : c.glow, 2) }
		p.disc(428, 190, 30, c.ground); p.ring(428, 190, 30, c.main, 3); p.fill(star(428, 190, 19, points: 8, waist: 0.5), c.third); p.glowFill(star(428, 190, 19, points: 8, waist: 0.5), c.spark, reach: 20)
	}

	static let waves = CardDesign("waves", "Waves", .patterns, focus: (300, 200, 1.4), inks) { p, c in
		p.paper(c.ground)
		for (i, base) in stride(from: CGFloat(-30), to: 560, by: 46).enumerated() {
			let shift = CGFloat(i) * 0.95, top: (CGFloat) -> CGFloat = { x in base + 24 * sin(x / 86 + shift) + 9 * sin(x / 41 - shift) }
			let body = land(top)
			p.fill(body, i % 3 == 0 ? c.shade : i % 3 == 1 ? c.ground : c.second)
			let cuts = CGMutablePath()
			for k in 0..<7 { let d = CGFloat(k); cuts.addPath(graph(from: -20, to: 876, step: 8) { x in top(x) + 5 + d * 6.6 + d * 1.1 * sin(x / 60) }) }
			p.line(cuts, c.line, 1.7, 0.75)
			p.line(graph(from: -20, to: 876, step: 8, top), c.main, 3.6)
			if i % 2 == 0 { p.glowLine(graph(from: -20, to: 876, step: 8, top), i % 4 == 0 ? c.glow : c.spark, 2.4) }
		}
		p.disc(640, 86, 40, c.third); p.engraveBall(640, 86, 40, c.second, gap: 6, 0.6); p.glowFill(oval(640, 86, 40, 40), c.spark, reach: 24)
	}

	static let rays = CardDesign("rays", "Sunrise", .patterns, focus: (428, 280, 1.2), inks) { p, c in
		p.paper(c.ground)
		let x: CGFloat = 428, y: CGFloat = 392
		p.rays(x, y, count: 48, c.shade)
		let cuts = CGMutablePath()
		for i in 0..<48 { for k in 1..<6 { let a = (CGFloat(i) + CGFloat(k) / 12) / 48 * 2 * .pi; cuts.move(to: CGPoint(x: x + 150 * cos(a), y: y + 150 * sin(a))); cuts.addLine(to: CGPoint(x: x + 900 * cos(a), y: y + 900 * sin(a))) } }
		p.line(cuts, c.line, 1.5, 0.7)
		for (i, r) in ([150, 214, 290, 380] as [CGFloat]).enumerated() {
			p.line(polar(x, y, steps: 720) { r + 10 * abs(sin($0 * 24)) }, c.main, 2.6); p.line(polar(x, y, steps: 720) { r + 18 - 10 * abs(sin($0 * 24)) }, c.main, 1.4, 0.8)
			p.glowLine(polar(x, y, steps: 720) { r + 10 * abs(sin($0 * 24)) }, i % 2 == 0 ? c.glow : c.spark, 1.9)
		}
		p.disc(x, y, 138, c.third); p.engraveBall(x, y, 138, c.second, gap: 7, angle: 0, 0.7); p.ring(x, y, 138, c.main, 3); p.glowFill(oval(x, y, 138, 138), c.spark, reach: 34)
	}

	static let contours = CardDesign("contours", "Contours", .patterns, focus: (330, 180, 1.3), inks) { p, c in
		p.paper(c.ground)
		let peaks: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(250, 170, 1, 0.4), (640, 120, 0.86, 2.2), (560, 440, 0.9, 4), (60, 470, 0.7, 1.2), (850, 380, 0.7, 5)]
		for (n, peak) in peaks.enumerated() {
			for i in stride(from: 15, through: 1, by: -1) {
				let r = CGFloat(i) * 16 * peak.2 + 4, shape = polar(peak.0, peak.1, steps: 120) { a in r * (1 + 0.16 * sin(a * 2 + peak.3) + 0.1 * sin(a * 3 - peak.3) + 0.05 * sin(a * 5 + CGFloat(i) * 0.14)) }
				if i == 15 { p.fill(shape, c.ground) }
				if i % 4 == 0 { p.fill(shape, i % 8 == 0 ? c.shade : c.ground) }
				p.line(shape, i % 4 == 0 ? c.main : c.line, i % 4 == 0 ? 3 : 1.6, i % 4 == 0 ? 0.95 : 0.85)
				if i % 4 == 0 { p.glowLine(shape, (i / 4 + n) % 2 == 0 ? c.glow : c.spark, 2) }
			}
			p.disc(peak.0, peak.1, 6, c.third); p.glowFill(oval(peak.0, peak.1, 6, 6), c.spark, reach: 14)
		}
	}

	static let spiral = CardDesign("spiral", "Spiral", .patterns, focus: (330, 200, 1.4), inks) { p, c in
		p.paper(c.ground)
		func gear(_ x: CGFloat, _ y: CGFloat, big: CGFloat, small: CGFloat, pen: CGFloat, loops: Int, _ ink: CardInk, _ width: CGFloat) -> CGPath {
			let path = CGMutablePath()
			path.addLines(between: (0...loops * 90).map { i in let t = CGFloat(i) / 90 * 2 * .pi, d = big - small; return CGPoint(x: x + d * cos(t) + pen * cos(d / small * t), y: y + d * sin(t) - pen * sin(d / small * t)) })
			p.line(path, ink, width, 0.95)
			return path
		}
		p.disc(330, 196, 214, c.shade)
		p.engrave(box(0, 0, 856, 540), c.shade, gap: 10, 1, step: 18, weight: { _ in 0.35 })
		let a = gear(330, 196, big: 210, small: 80, pen: 74, loops: 8, c.main, 2)
		_ = gear(330, 196, big: 150, small: 63, pen: 40, loops: 21, c.line, 1.5)
		let b = gear(700, 290, big: 130, small: 49, pen: 44, loops: 49, c.line, 1.1)
		let d = gear(690, 60, big: 90, small: 35, pen: 30, loops: 7, c.main, 1.7)
		p.glowLine(a, c.glow, 1.7); p.glowLine(d, c.spark, 1.5); _ = b
		p.ring(330, 196, 214, c.main, 2.6); p.disc(330, 196, 17, c.third); p.glowFill(oval(330, 196, 17, 17), c.spark, reach: 22)
	}

	static let scales = CardDesign("scales", "Scallops", .patterns, focus: (428, 190, 2), inks) { p, c in
		p.paper(c.ground)
		let r: CGFloat = 54
		for row in stride(from: 21, through: 0, by: -1) {
			let y = CGFloat(row) * 27 - 6
			for i in -1..<10 {
				let x = CGFloat(i) * r * 2 + (row % 2 == 0 ? 0 : r), pick = abs(i * 7 + row * 3) % 11
				p.disc(x, y, r, pick == 0 ? c.third : pick % 3 == 0 ? c.second : c.ground)
				let rings = CGMutablePath()
				for k in 1..<7 { let q = r - CGFloat(k) * 7.6; if q > 3 { rings.addEllipse(in: CGRect(x: x - q, y: y - q, width: q * 2, height: q * 2)) } }
				p.line(rings, pick == 0 ? c.ink : c.line, 1.9, 0.85); p.ring(x, y, r, c.main, 3)
				if pick == 0 { p.glowLine(oval(x, y, r - 7.6, r - 7.6), c.spark, 2.4); p.glowLine(oval(x, y, r - 22.8, r - 22.8), c.spark, 2) } else if pick == 5 { p.glowLine(oval(x, y, r - 7.6, r - 7.6), c.glow, 2) }
			}
		}
	}

	static let weave = CardDesign("weave", "Basket", .patterns, focus: (428, 190, 2), inks) { p, c in
		p.paper(c.second)
		let cell: CGFloat = 61.2
		for row in 0..<10 { for column in 0..<15 {
			let x = CGFloat(column) * cell - 6, y = CGFloat(row) * cell - 6, over = (row + column) % 2 == 0, bright = (column * 5 + row * 3) % 13 == 0
			let strap = over ? box(x - 7, y + 5, cell + 14, cell - 10, 9) : box(x + 5, y - 7, cell - 10, cell + 14, 9)
			p.fill(strap, bright ? c.third : over ? c.ground : c.shade)
			p.engrave(strap, bright ? c.ink : c.main, gap: 7, angle: over ? 0 : 90, 0.8, step: 6, weight: { q in let d = over ? abs(q.x - x - cell / 2) : abs(q.y - y - cell / 2); return max(0, 0.46 - d / 74) + 0.08 })
			p.engrave(strap, c.ink, gap: 7, angle: over ? 0 : 90, 0.6, step: 6, weight: { q in let d = over ? abs(q.x - x - cell / 2) : abs(q.y - y - cell / 2); return max(0, d - 22) / 26 })
			p.line(strap, c.ink, 2.6)
			if bright { p.glowLine(strap, c.spark, 2.2) } else if (column + row * 2) % 5 == 0 { p.glowLine(over ? "M\(x + 6) \(y + cell / 2)H\(x + cell - 6)" : "M\(x + cell / 2) \(y + 6)V\(y + cell - 6)", c.glow, 2.4) }
		} }
	}

	/// Eight-pointed stars and crosses, the tiling you find on old courtyard walls.
	static let stars = CardDesign("tiles", "Tiles", .patterns, focus: (428, 190, 1.8), inks) { p, c in
		p.paper(c.ground)
		let size: CGFloat = 122.3, r = size / 2
		for row in 0..<6 { for column in 0..<9 {
			let x = CGFloat(column) * size - 61, y = CGFloat(row) * size - 54, odd = (row + column) % 2 == 0
			let tile = star(x, y, r, points: 8, waist: 0.765)
			p.fill(tile, odd ? c.shade : c.second); p.engrave(tile, c.line, gap: 7, angle: odd ? 45 : -45, 0.7, step: 14, weight: { _ in 0.2 }); p.line(tile, c.main, 3)
			p.line(star(x, y, r * 0.8, points: 8, waist: 0.765), c.main, 1.4, 0.8)
			p.rosette(x, y, radius: r * 0.42, swing: r * 0.17, petals: 8, turns: 4, c.main, 1.5, 0.95)
			p.disc(x, y, 9, c.third)
			p.glowLine(tile, odd ? c.glow : c.spark, 1.7); p.glowFill(oval(x, y, 7, 7), odd ? c.spark : c.glow, reach: 14)
			p.at(x + r, y + r, turn: 45) { p.rect(-9, -9, 18, 18, c.third); p.line(box(-16, -16, 32, 32), c.main, 1.6, 0.9) }
		} }
	}
}
