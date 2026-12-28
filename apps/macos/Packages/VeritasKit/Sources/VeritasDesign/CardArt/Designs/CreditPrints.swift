import CoreGraphics

enum CreditPrintCards {
	static let all = [lattice, double, sediment, eureka, beads, canyon, leaded, stardust, exposure, blocks, forest, floorPlan, oneLine, windfall]

	/// Eight ellipses woven into one flower, in foil. Every ribbon goes over one neighbor and under the next.
	static let lattice = CardDesign("lattice", "Lattice", .credit, focus: (428, 182, 1.5), [
		CardColorway("Foil", ground: 0x05201d, shade: 0x0c302b, line: 0x3f7a6e, ink: 0x020d0c, light: 0xfcfaff, main: 0x74e0c8, second: 0x9a8cf5, third: 0xf5c07a, glow: 0x9dffe6, spark: 0xffb8ec),
		CardColorway("Paper", ground: 0xfbf8ff, shade: 0xece8f2, line: 0xb9b3c6, ink: 0x020d0c, light: 0xffffff, main: 0x020d0c, second: 0x24413d, third: 0x3b4a5a, glow: 0x9dffe6, spark: 0xd9b8ff),
		CardColorway("Brass", ground: 0x2b1c12, shade: 0x3a281a, line: 0x8a6a3c, ink: 0x120a05, light: 0xfff6dd, main: 0xe9c46a, second: 0xb8792f, third: 0xfbe7ad, glow: 0xffe27a, spark: 0xffb08a)
	]) { p, c in
		p.paper(c.ground)
		// The house pattern: dashed arcs in overlapping scales, each row tucked behind the next.
		for row in 0..<23 {
			let backs = CGMutablePath(), arcs = CGMutablePath()
			for column in -1..<11 {
				let x = CGFloat(column) * 92 + (row % 2 == 0 ? 0 : 46), y = CGFloat(row) * 26.5
				backs.addEllipse(in: CGRect(x: x - 53, y: y - 53, width: 106, height: 106))
				for r in [48, 37, 26, 15] as [CGFloat] { arcs.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)) }
			}
			p.fill(backs, c.ground); p.line(arcs, c.line, 1.6, 0.42, dash: [5, 4.5], round: false)
		}
		let x0: CGFloat = 428, y0: CGFloat = 182, a: CGFloat = 164, b = a * 95 / 250, wide: CGFloat = 13.5
		p.haze(x0, y0, 330, c.ground, 1); p.haze(x0, y0, 250, c.ground, 1)
		if p.isDark { p.haze(x0, y0, 230, c.glow, 0.13) }
		/// A point on an ellipse at an angle from its own long axis.
		func point(_ n: Int, _ local: CGFloat) -> CGPoint {
			let r = a * b / hypot(b * cos(local), a * sin(local)), at = local + CGFloat(n) * .pi / 8
			return CGPoint(x: x0 + r * cos(at), y: y0 + r * sin(at))
		}
		/// Part of a ribbon. It narrows toward the middle, where its neighbors crowd in.
		func piece(_ n: Int, _ from: CGFloat, _ to: CGFloat, _ steps: Int, _ wide: CGFloat) -> CGPath {
			var outer: [CGPoint] = [], inner: [CGPoint] = []
			for k in 0...steps {
				let t = from + (to - from) * CGFloat(k) / CGFloat(steps), q = point(n, t), back = point(n, t - 0.01), next = point(n, t + 0.01)
				let long = hypot(next.x - back.x, next.y - back.y), near = min(1, max(0.42, hypot(q.x - x0, q.y - y0) / 140))
				let nx = -(next.y - back.y) / long * wide * near / 2, ny = (next.x - back.x) / long * wide * near / 2
				outer.append(CGPoint(x: q.x + nx, y: q.y + ny)); inner.append(CGPoint(x: q.x - nx, y: q.y - ny))
			}
			return poly(outer + inner.reversed())
		}
		let plain = c.main.oklch.c < 0.03
		let hues: [CardInk] = plain && p.isDark ? [c.light, c.glow, c.light, c.spark, c.light, c.second.mixed(0.5, into: c.light)] : plain ? [c.main, c.second, c.main, c.third, c.main, c.second] : [c.main, c.light, c.second, c.spark.mixed(0.6, into: c.second), c.third, c.main.mixed(0.6, into: c.light)]
		func sheen(_ n: Int, _ local: CGFloat) -> CardInk {
			let turn = ((local + CGFloat(n) * .pi / 8) / (2 * .pi) * 2 + CGFloat(n) * 0.14 + 4).truncatingRemainder(dividingBy: 1) * CGFloat(hues.count)
			let k = Int(turn) % hues.count
			return hues[(k + 1) % hues.count].mixed(Double(turn - turn.rounded(.down)), into: hues[k])
		}
		func ribbon(_ n: Int, _ m: Int) {
			let unit = CGFloat.pi / 16, from = CGFloat(m) * unit - unit / 2, casing = p.isDark && plain ? c.ink : c.ground
			p.fill(piece(n, from + unit * 0.06, from + unit * 0.94, 7, wide + 7.5), casing)
			for k in 0..<3 { let s = from + unit * CGFloat(k) / 3; p.fill(piece(n, s - 0.006, s + unit / 3 + 0.006, 3, wide), sheen(n, s)) }
			p.fill(piece(n, from - 0.006, from + unit + 0.006, 7, 1.7), c.light, plain && !p.isDark ? 0.4 : 0.75)
		}
		// Sixteenths of a half turn line up with the crossings, and going over is every other one.
		func over(_ m: Int) -> Bool { m % 8 == 0 || (m - m / 8) % 2 == 0 }
		for n in 0..<8 { for m in 0..<32 where !over(m) { ribbon(n, m) } }
		for n in 0..<8 { for m in 0..<32 where over(m) { ribbon(n, m) } }
		if p.isDark {
			for k in 0..<16 { let t = CGFloat(k) * .pi / 8, r: CGFloat = 40; p.glowFill(oval(x0 + r * cos(t), y0 + r * sin(t), 1.8, 1.8), c.spark, reach: 7) }
			p.glowFill(star(x0, y0, 22, points: 8, waist: 0.4), c.glow, reach: 22)
		}
	}

	/// Two halves and a set of broken rings, once above the line and once below.
	static let double = CardDesign("double", "Twice over", .credit, focus: (428, 196, 1.7), [
		CardColorway("Sky and field", ground: 0x1769b8, shade: 0x0f4f96, line: 0x6fb4ea, ink: 0x06254c, light: 0xf4fbff, main: 0x1b78cc, second: 0x3f9a4c, third: 0x9fdc6c, glow: 0xc8ff8a, spark: 0x8ff0ff),
		CardColorway("Dusk", ground: 0x3c2f86, shade: 0x2c2269, line: 0x9a8be0, ink: 0x140d3a, light: 0xfff6f0, main: 0x4a3a9e, second: 0xd66a4c, third: 0xffc46b, glow: 0xffd98a, spark: 0xb9a4ff),
		CardColorway("Slate", ground: 0x39424c, shade: 0x2b323a, line: 0x8d9aa6, ink: 0x12171c, light: 0xf8fafb, main: 0x46525e, second: 0x8b98a2, third: 0xd6dee3, glow: 0xb9f4ff, spark: 0xffd98a)
	]) { p, c in
		let mid: CGFloat = 196, x0: CGFloat = 428
		p.paper(c.main)
		p.haze(x0, mid, 420, c.line, 0.4)
		p.rect(0, mid, 856, 360, c.second)
		p.clip(box(0, mid, 856, 360)) { p.haze(x0, mid, 420, c.third, 0.5) }
		for (n, half) in [box(0, 0, 856, mid), box(0, mid, 856, 360)].enumerated() {
			var dice = CardDice(n == 0 ? 11 : 5)
			p.clip(half) {
				for k in 0..<34 {
					let r = 44 + CGFloat(k) * 13.5, wide = [2, 3.4, 5.4, 8][Int(dice.roll() * 4)] as CGFloat, arcs = CGMutablePath()
					var a = dice.roll(0, 1)
					while a < 2 * .pi {
						let long = dice.roll(0.12, 0.95)
						arcs.move(to: CGPoint(x: x0 + r * cos(a), y: mid + r * sin(a)))
						arcs.addArc(center: CGPoint(x: x0, y: mid), radius: r, startAngle: a, endAngle: a + long, clockwise: false)
						a += long + dice.roll(0.06, 0.5)
					}
					p.line(arcs, k % 5 == 2 ? (n == 0 ? c.line : c.third) : c.light, wide, 0.24 + 0.5 * dice.roll() * (1 - CGFloat(k) / 44), round: false)
				}
			}
		}
		p.disc(x0, mid, 30, c.light); p.fill("M398 196A30 30 0 0 0 458 196Z", c.third)
		p.rect(0, mid - 1.5, 856, 3, c.light)
		guard p.isDark else { return }
		p.glowFill("M398 196A30 30 0 0 1 458 196Z", c.spark, reach: 30); p.glowFill("M398 196A30 30 0 0 0 458 196Z", c.glow, reach: 30)
		for (r, a) in [(139, -2.4), (247, -0.7), (193, 2.5), (301, 0.45)] as [(CGFloat, CGFloat)] { p.glowFill(oval(x0 + r * cos(a), mid + r * sin(a), 6, 6), a < 0 ? c.spark : c.glow, reach: 18) }
	}

	/// Sheets of fine lines folding over one another, like rock laid down and bent. Something is still in there.
	static let sediment = CardDesign("sediment", "Deep time", .credit, focus: (330, 170, 2.8), [
		CardColorway("Basalt", ground: 0x171a21, shade: 0x2c313d, line: 0x737c8d, ink: 0x05060a, light: 0xf1f3f7, main: 0xb7bfcc, second: 0x7d8798, third: 0xd9b27c, glow: 0xffd98a, spark: 0x8af0ff),
		CardColorway("Sandstone", ground: 0x7a3a22, shade: 0x8e4a2e, line: 0xc98a62, ink: 0x32140a, light: 0xffe9d2, main: 0xf0bd92, second: 0xd98f62, third: 0xffd9a0, glow: 0xffe0a0, spark: 0x9dffe0),
		CardColorway("Blue schist", ground: 0x15304a, shade: 0x1d3f5f, line: 0x5f8fb8, ink: 0x07131f, light: 0xeaf6ff, main: 0xa9cdea, second: 0x6d9dc4, third: 0xd8e9a8, glow: 0xb9f4ff, spark: 0xffc98a)
	]) { p, c in
		p.paper(c.ground)
		func crest(_ x: CGFloat, _ sheet: CGFloat) -> CGFloat {
			30 + sheet * 74 + 58 * sin(x / 152 + sheet * 1.25) + 24 * sin(x / 71 - sheet * 0.9) * cos(x / 330) - x * 0.05 * (sheet - 2)
		}
		for n in 0..<9 {
			let sheet = CGFloat(n), edge = CGMutablePath()
			edge.addLines(between: stride(from: CGFloat(-10), through: 870, by: 8).map { CGPoint(x: $0, y: crest($0, sheet)) })
			let under = edge.mutableCopy()!
			under.addLine(to: CGPoint(x: 870, y: 560)); under.addLine(to: CGPoint(x: -10, y: 560)); under.closeSubpath()
			for k in 0..<5 { p.at(0, -CGFloat(k) * 4) { p.fill(under, c.ink, 0.13) } }
			p.fill(under, c.ground.mixed(0.55 + 0.45 * Double(n % 2), into: c.shade))
			let inks = [c.line, c.second, c.main, c.second, c.line]
			for band in 0..<5 {
				let lines = CGMutablePath()
				for k in 0..<7 {
					let d = CGFloat(band * 7 + k), share = d / 35
					lines.addLines(between: stride(from: CGFloat(-10), through: 870, by: 9).map { x in
						let squeeze = 2.1 + 1.5 * (0.5 + 0.5 * sin(x / 118 + sheet * 1.9))
						return CGPoint(x: x, y: crest(x + share * 46, sheet) + 3 + d * squeeze)
					})
				}
				p.line(lines, inks[(band + n) % 5], 1.15, 0.95 - 0.13 * CGFloat(band), round: false)
			}
			p.line(edge, n == 3 ? c.third : c.light, n == 3 ? 3.4 : 1.9, n == 3 ? 1 : 0.9)
			if n == 3 { p.glowLine(edge, c.glow, 2.6) }
		}
		guard p.isDark else { return }
		let shell = CGMutablePath()
		func coil(_ a: CGFloat) -> CGPoint { let r = 5.2 * exp(0.145 * a); return CGPoint(x: 610 + r * cos(a), y: 222 + r * sin(a)) }
		shell.addLines(between: (0...150).map { coil(CGFloat($0) / 150 * 16.4) })
		for k in 0..<26 { let a = 16.4 - CGFloat(k) * 0.24, q = coil(a), w = coil(a - 2 * .pi); shell.move(to: q); shell.addQuadCurve(to: w, control: CGPoint(x: (q.x + w.x) / 2 + 4 * sin(a), y: (q.y + w.y) / 2 - 4 * cos(a))) }
		p.glowLine(shell, c.spark, 2)
	}

	/// A sheet of brushed metal and a spun dial. The idea arrives after dark.
	static let eureka = CardDesign("eureka", "Eureka", .credit, focus: (590, 190, 1.7), [
		CardColorway("Teal", ground: 0x2f8f94, shade: 0x1f7379, line: 0x8fd8d6, ink: 0x0a3236, light: 0xf2fffd, main: 0xedc85f, second: 0xb0842a, third: 0xfff2c2, glow: 0xffe27a, spark: 0xffe0a0),
		CardColorway("Rosewood", ground: 0xb45f78, shade: 0x964860, line: 0xf0b8c6, ink: 0x3f1422, light: 0xfff6f8, main: 0xd3d8de, second: 0x858f9b, third: 0xffffff, glow: 0xffe27a, spark: 0xffb8d8),
		CardColorway("Steel", ground: 0x8b99a6, shade: 0x71808d, line: 0xd9e4ec, ink: 0x222c35, light: 0xffffff, main: 0x3f7fc0, second: 0x265a92, third: 0xb4dbff, glow: 0xffe27a, spark: 0x8ad8ff)
	]) { p, c in
		p.paper(c.ground)
		p.at(300, 60, turn: -24, scale: 1) { p.haze(0, 0, 420, c.light, 0.36) }
		p.haze(860, 420, 420, c.ink, 0.32); p.haze(40, 480, 320, c.light, 0.22); p.haze(560, -60, 300, c.ink, 0.22)
		func brush(_ ink: CardInk, _ seed: UInt64, _ opacity: CGFloat) {
			var dice = CardDice(seed)
			let hairs = CGMutablePath()
			for _ in 0..<1500 { let x = dice.roll(-160, 856), y = dice.roll(0, 540), long = dice.roll(60, 420); hairs.addRect(CGRect(x: x, y: y, width: long, height: dice.roll(0.5, 1.3))) }
			p.fill(hairs, ink, opacity)
		}
		brush(c.light, 3, 0.24); brush(c.ink, 8, 0.2)
		let x0: CGFloat = 590, y0: CGFloat = 194, r: CGFloat = 150
		for k in 0..<5 { p.disc(x0 + 2, y0 + 4 + CGFloat(k) * 2.4, r + 6 - CGFloat(k), c.ink, 0.11) }
		p.disc(x0, y0, r + 5, c.second); p.ring(x0, y0, r + 4, c.third, 2)
		p.disc(x0, y0, r, c.main)
		p.clip(oval(x0, y0, r, r)) {
			// A spun disc catches the light in four slices.
			for k in 0..<180 {
				let a = CGFloat(k) / 180 * 2 * .pi, shine = cos(2 * (a - 0.9)), wedge = "M\(x0) \(y0)L\(x0 + 170 * cos(a)) \(y0 + 170 * sin(a))L\(x0 + 170 * cos(a + 0.037)) \(y0 + 170 * sin(a + 0.037))Z"
				if shine > 0 { p.fill(wedge, c.third, 0.78 * pow(shine, 5)) } else { p.fill(wedge, c.second, 0.75 * pow(-shine, 2)) }
			}
			let fine = CGMutablePath(), dark = CGMutablePath()
			for k in 0..<48 { let q = 4 + CGFloat(k) * 3.05; (k % 2 == 0 ? fine : dark).addEllipse(in: CGRect(x: x0 - q, y: y0 - q, width: q * 2, height: q * 2)) }
			p.line(fine, c.light, 0.8, 0.3); p.line(dark, c.ink, 0.8, 0.2)
			p.disc(x0, y0, 9, c.second); p.disc(x0 - 1, y0 - 1.6, 6, c.third)
		}
		let marks = CGMutablePath(), long = CGMutablePath()
		for k in 0..<60 { let a = CGFloat(k) / 60 * 2 * .pi, on = k % 5 == 0; let path = on ? long : marks; path.move(to: spoke(x0, y0, r + 16, a)); path.addLine(to: spoke(x0, y0, r + (on ? 32 : 24), a)) }
		p.line(marks, c.ink, 1.8, 0.7); p.line(long, c.ink, 3.4, 0.85); p.glowLine(long, c.spark, 2.2)
		guard p.isDark else { return }
		p.disc(x0, y0, r, c.ink, 0.62)
		let bulb = "M\(x0 - 26) \(y0 + 58)C\(x0 - 26) \(y0 + 34) \(x0 - 62) \(y0 + 14) \(x0 - 62) \(y0 - 30)A62 62 0 0 1 \(x0 + 62) \(y0 - 30)C\(x0 + 62) \(y0 + 14) \(x0 + 26) \(y0 + 34) \(x0 + 26) \(y0 + 58)Z"
		p.haze(x0, y0 - 26, 130, c.glow, 0.5)
		p.glowLine(bulb, c.glow, 4.4)
		p.glowLine("M\(x0 - 26) \(y0 + 72)H\(x0 + 26)M\(x0 - 22) \(y0 + 84)H\(x0 + 22)M\(x0 - 12) \(y0 + 96)H\(x0 + 12)M\(x0 - 12) \(y0 + 56)L\(x0 - 24) \(y0 - 16)L\(x0 - 8) \(y0 - 2)L\(x0) \(y0 - 18)L\(x0 + 8) \(y0 - 2)L\(x0 + 24) \(y0 - 16)L\(x0 + 12) \(y0 + 56)", c.glow, 3.4)
	}

	/// Liquid metal, pulled into beads by its own weight. At night the beads find their orbits.
	static let beads = CardDesign("beads", "Living silver", .credit, focus: (428, 196, 1.6), [
		CardColorway("Bluing", ground: 0x4a6076, shade: 0x3b4f63, line: 0x8fa6bb, ink: 0x0f1b28, light: 0xffffff, main: 0xc4d2de, second: 0x7f94a8, third: 0xe6f0f8, glow: 0xb9f0ff, spark: 0xffcf8a),
		CardColorway("Molten", ground: 0x3a1712, shade: 0x521f17, line: 0xa85238, ink: 0x180605, light: 0xfff6e0, main: 0xffb35c, second: 0xc8502a, third: 0xffe3a6, glow: 0xffd06b, spark: 0xff8a7a),
		CardColorway("Mint", ground: 0xbfe3d6, shade: 0xa6d3c4, line: 0x6fae9b, ink: 0x17352f, light: 0xffffff, main: 0xd9e8e6, second: 0x7fa39c, third: 0xf6fffc, glow: 0x9dffe0, spark: 0xffb8e4)
	]) { p, c in
		p.paper(c.ground)
		p.haze(180, 40, 460, c.line, 0.42); p.haze(780, 460, 400, c.ink, 0.4)
		let x0: CGFloat = 428, y0: CGFloat = 196
		func orbit(_ r: CGFloat, _ from: CGFloat, _ to: CGFloat) -> CGPath {
			let path = CGMutablePath()
			path.addLines(between: (0...80).map { onOrbit(r, from + (to - from) * CGFloat($0) / 80) })
			return path
		}
		func onOrbit(_ r: CGFloat, _ a: CGFloat) -> CGPoint {
			let lean: CGFloat = -0.21, u = r * cos(a), v = r * 0.4 * sin(a)
			return CGPoint(x: x0 + u * cos(lean) - v * sin(lean), y: y0 + u * sin(lean) + v * cos(lean))
		}
		let orbits: [CGFloat] = [208, 296, 388]
		if p.isDark { for r in orbits { p.glowLine(orbit(r, .pi, 2 * .pi), c.glow, 1.6) } }
		/// One bead: a dark rim, a bright sky, a dark horizon and the light that comes back up from below.
		func bead(_ shape: some CardShape, _ size: CGFloat) {
			let path = shape.cardPath, b = path.boundingBoxOfPath, x = b.midX, y = b.midY, w = b.width / 2, h = b.height / 2
			for k in 0..<5 { p.at(size * 0.04, size * (0.05 + 0.028 * CGFloat(k))) { p.fill(path, c.ink, 0.1) } }
			p.fill(path, c.second)
			p.clip(path) {
				p.at(x, y - h * 0.5, scale: 1) { p.haze(0, 0, w * 1.15, c.third, 1); p.haze(-w * 0.25, -h * 0.1, w * 0.7, c.light, 0.9) }
				/// The far edge of the room, bent the way a round mirror bends it.
				func bend(_ low: CGFloat, _ thick: CGFloat, _ ink: CardInk, _ opacity: CGFloat) {
					p.fill("M\(x - w * 1.1) \(y + h * (low - 0.62))Q\(x) \(y + h * (low + 0.5)) \(x + w * 1.1) \(y + h * (low - 0.62))V\(y + h * (low - 0.5))Q\(x) \(y + h * (low + 0.5 + thick * 2)) \(x - w * 1.1) \(y + h * (low - 0.5))Z", ink, opacity)
				}
				bend(0.34, 0.24, c.ink, 0.86); bend(0.2, 0.03, c.ink, 0.5); bend(0.74, 0.03, c.ink, 0.35)
				p.haze(x, y + h * 0.86, w * 0.8, c.main, 1); p.haze(x + w * 0.2, y + h * 0.96, w * 0.42, c.light, 0.9)
				p.line(path, c.ink, size * 0.12, 0.3); p.line(path, c.ink, size * 0.05, 0.45)
			}
			p.at(x - w * 0.42, y - h * 0.56, turn: -28) { p.fill(oval(0, 0, w * 0.2, h * 0.085), c.light) }
			p.disc(x - w * 0.08, y - h * 0.74, size * 0.035, c.light)
			if p.isDark { p.glowLine(path, c.glow, max(1.4, size * 0.018)) }
		}
		let beads: [(Int, CGFloat, CGFloat)] = [(0, 3.75, 20), (1, 4.35, 30), (1, 5.55, 17), (2, 3.6, 34), (2, 5.1, 22), (2, 5.75, 42), (0, 5.9, 13)]
		let front: [(Int, CGFloat, CGFloat)] = [(0, 0.5, 26), (0, 2.35, 34), (1, 0.05, 48), (1, 1.15, 14), (1, 2.75, 23), (2, 0.75, 20), (2, 1.75, 26), (2, 2.65, 16), (2, 3.05, 12)]
		for (k, a, r) in beads { let q = onOrbit(orbits[k], a); bead(oval(q.x, q.y, r, r), r) }
		bead(oval(x0, y0, 124, 122), 124)
		if p.isDark { for r in orbits { p.glowLine(orbit(r, 0, .pi), c.glow, 1.8) } }
		for (k, a, r) in front { let q = onOrbit(orbits[k], a); bead(oval(q.x, q.y, r, r), r) }
	}

	/// A canyon in cut paper: silver mesas, red walls, and one thin bright river at the bottom.
	static let canyon = CardDesign("canyon", "Pay dirt", .credit, focus: (440, 210, 1.4), [
		CardColorway("Red rock", ground: 0xd6d9dc, shade: 0xc0c5c9, line: 0xa3a9ae, ink: 0x3a0d10, light: 0xf6f7f8, main: 0xd3302f, second: 0x8e1a20, third: 0xffcd42, glow: 0xffe27a, spark: 0xff9a7a),
		CardColorway("Blue hour", ground: 0xd9dfee, shade: 0xc2cbe2, line: 0x98a5c8, ink: 0x101a40, light: 0xf8faff, main: 0x3f62c4, second: 0x21367e, third: 0xffc36b, glow: 0xffd98a, spark: 0x9db8ff),
		CardColorway("Moss", ground: 0xe3e2d2, shade: 0xcfcfba, line: 0xa9aa8e, ink: 0x16281c, light: 0xfbfaf0, main: 0x4f8a56, second: 0x24522f, third: 0xf7d65a, glow: 0xffee9a, spark: 0x9dffb0)
	]) { p, c in
		p.paper(c.third)
		if p.isDark { p.rect(0, 0, 856, 540, c.glow) }
		p.haze(430, 210, 260, c.light, 0.8)
		/// The river's middle, running down the card on a slant.
		func river(_ y: CGFloat) -> CGFloat { 548 - y * 0.62 + 34 * sin(y / 58) + 12 * sin(y / 23) }
		let sheets = 6
		for n in 0..<sheets {
			let t = CGFloat(n) / CGFloat(sheets - 1), gap = 5 + 44 * pow(CGFloat(n), 1.32)
			let ink = n < 4 ? c.main.mixed(Double(n) / 3.4 + 0.02, into: c.second) : (n == 4 ? c.shade : c.ground)
			for s in [-1, 1] as [CGFloat] {
				let wall = CGMutablePath(), far: CGFloat = s < 0 ? -40 : 900
				wall.move(to: CGPoint(x: far, y: -30))
				for k in 0...80 {
					let y = -30 + CGFloat(k) * 7.6
					let rough = (9 + 14 * t) * sin(y / (31 + 9 * t) + CGFloat(n) * 2.3 + s) + (4 + 5 * t) * sin(y / 13 + CGFloat(n) * 1.1)
					wall.addLine(to: CGPoint(x: river(y) + s * (gap + rough), y: y))
				}
				wall.addLine(to: CGPoint(x: far, y: 578)); wall.closeSubpath()
				p.paperCut(wall, ink, lift: 7 + 9 * t)
			}
		}
		guard p.isDark else { return }
		// Somebody has made camp on the rim.
		p.at(236, 214) { p.fill("M-34 18L0 -30L34 18Z", c.second); p.glowFill("M-10 18L0 -14L10 18Z", c.glow, reach: 18); p.line("M-34 18L0 -30L34 18", c.ink, 3); p.glowFill("M58 18C50 8 58 2 58 -8C66 0 70 10 64 18Z", c.spark, reach: 20) }
	}

	/// Leaded glass in big slanting panes. Turn the lamp on behind it.
	static let leaded = CardDesign("leaded", "Leaded glass", .credit, focus: (470, 180, 1.5), [
		CardColorway("Ruby", ground: 0xc8242f, shade: 0x9c1524, line: 0xf06a5a, ink: 0x17121a, light: 0xffe9dc, main: 0xe23a3a, second: 0x7d1022, third: 0x2c4f9e, glow: 0xff5a4a, spark: 0x6aa8ff),
		CardColorway("Lapis", ground: 0x2458b4, shade: 0x173f8c, line: 0x6fa2ec, ink: 0x10141f, light: 0xe6f4ff, main: 0x2f6fd6, second: 0x12306e, third: 0xd9a83a, glow: 0x5aa8ff, spark: 0xffd66b),
		CardColorway("Bottle", ground: 0x2f7f56, shade: 0x1f6040, line: 0x86cf9e, ink: 0x111a15, light: 0xf2ffe6, main: 0x46a06a, second: 0x15492f, third: 0xe08a3c, glow: 0x6dffa0, spark: 0xffb86b)
	]) { p, c in
		p.paper(c.ink)
		var panes: [[CGPoint]] = [[CGPoint(x: -20, y: -20), CGPoint(x: 876, y: -20), CGPoint(x: 876, y: 560), CGPoint(x: -20, y: 560)]]
		let cuts: [(CGFloat, CGFloat, CGFloat)] = [(180, 560, -58), (330, 560, -62), (560, 560, -66), (0, 300, -21), (0, 470, -30), (420, 0, 74), (690, 0, 66), (0, 120, -9), (856, 420, 28), (856, 210, 17), (250, 0, 40)]
		for (x, y, turn) in cuts {
			let n = CGVector(dx: -sin(turn * .pi / 180), dy: cos(turn * .pi / 180))
			var next: [[CGPoint]] = []
			for pane in panes {
				var one: [CGPoint] = [], two: [CGPoint] = []
				for i in pane.indices {
					let a = pane[i], b = pane[(i + 1) % pane.count], da = (a.x - x) * n.dx + (a.y - y) * n.dy, db = (b.x - x) * n.dx + (b.y - y) * n.dy
					if da >= 0 { one.append(a) }
					if da <= 0 { two.append(a) }
					if da * db < 0 { let t = da / (da - db), q = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t); one.append(q); two.append(q) }
				}
				for part in [one, two] where part.count > 2 { next.append(part) }
			}
			panes = next
		}
		let inks = [c.main, c.ground, c.second, c.main, c.line, c.shade, c.third, c.ground, c.light, c.shade, c.main]
		var dice = CardDice(19)
		let leads = CGMutablePath()
		for (n, pane) in panes.enumerated() {
			let path = poly(pane), b = path.boundingBoxOfPath, ink = inks[(n * 7 + Int(b.midX / 97)) % inks.count], size = max(b.width, b.height)
			leads.addPath(path)
			p.fill(path, ink, p.isDark ? 0.92 : 1)
			p.clip(path) {
				p.haze(b.midX - b.width * 0.15, b.midY - b.height * 0.2, size * 0.72, p.isDark ? (ink == c.third ? c.spark : c.glow) : c.light, p.isDark ? 0.85 : 0.34)
				p.haze(b.maxX, b.maxY, size * 0.6, c.ink, 0.34)
				let ripple = CGMutablePath(), lean = dice.roll(-0.5, 0.5)
				for k in 0..<4 { let y = b.minY + b.height * dice.roll(0.1, 0.9); ripple.move(to: CGPoint(x: b.minX, y: y)); ripple.addCurve(to: CGPoint(x: b.maxX, y: y + lean * b.width * 0.5), control1: CGPoint(x: b.minX + b.width * 0.3, y: y - 12 - CGFloat(k) * 3), control2: CGPoint(x: b.minX + b.width * 0.7, y: y + 16)) }
				p.line(ripple, c.light, 1.6, 0.2)
			}
		}
		p.line(leads, c.ink, 11); p.at(-1.4, -1.8) { p.line(leads, c.shade.mixed(0.25, into: 0x8a8f98), 2.2, p.isDark ? 0.5 : 0.62) }
	}

	/// A wave made of nothing but specks, thick where it folds.
	static let stardust = CardDesign("stardust", "Stardust", .credit, focus: (430, 200, 1.5), [
		CardColorway("Deep blue", ground: 0x0f2f78, shade: 0x0a2258, line: 0x3f78d8, ink: 0x050f2c, light: 0xf4faff, main: 0x6fb4ff, second: 0x2f62c8, third: 0xffb86b, glow: 0x9fe0ff, spark: 0xffd98a),
		CardColorway("Plum", ground: 0x4a1a5e, shade: 0x371048, line: 0xa85cc8, ink: 0x18061f, light: 0xfff4ff, main: 0xe49aff, second: 0x8a3fb0, third: 0xffd06b, glow: 0xffb0f4, spark: 0x9df0ff),
		CardColorway("Chalk", ground: 0xf4f1ea, shade: 0xe6e1d6, line: 0xb4ad9c, ink: 0x1f2430, light: 0xffffff, main: 0x2f3a58, second: 0x6d7894, third: 0xd8573c, glow: 0xffd98a, spark: 0x9dd8ff)
	]) { p, c in
		p.paper(c.ground)
		p.haze(300, 260, 460, c.second, 0.36); p.haze(760, 20, 300, c.second, 0.3)
		let pale = c.ground.oklch.l > 0.6 && !p.isDark
		func swell(_ x: CGFloat, _ k: CGFloat) -> CGFloat { 212 + (62 + 26 * k) * sin(x / 148 + k * 0.75) + 26 * sin(x / 61 - k * 1.4) - k * 18 }
		var dice = CardDice(27)
		let fine = CGMutablePath(), mid = CGMutablePath(), big = CGMutablePath(), warm = CGMutablePath()
		for n in 0..<7600 {
			let k = dice.roll(-1.5, 1.7), x = dice.roll(-10, 866), slope = abs(cos(x / 148 + k * 0.75))
			let fall = pow(dice.roll(), 3.2) * (28 + 150 * (1 - slope * 0.7)), y = swell(x, k) + (n % 5 == 0 ? -fall * 0.6 : fall)
			let near = max(0.35, 1.5 - fall / 90), r = dice.roll(0.5, 1.5) * near, spot = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
			if n % 61 == 0 { warm.addEllipse(in: spot.insetBy(dx: -1.4, dy: -1.4)) } else if r > 1.5 { big.addEllipse(in: spot) } else if r > 0.85 { mid.addRect(spot) } else { fine.addRect(spot) }
		}
		for k in stride(from: CGFloat(-1.4), through: 1.7, by: 0.2) { p.line(graph(from: -10, to: 866, step: 10) { swell($0, k) }, pale ? c.second : c.main, 1, 0.24, dash: [1.4, 3.2], round: false) }
		p.fill(fine, pale ? c.second : c.main, 0.75); p.fill(mid, c.main, 0.95); p.fill(big, pale ? c.main : c.light); p.fill(warm, c.third)
		guard p.isDark else { return }
		p.at(664, 92, turn: -22) {
			for k in 0..<9 { let w = CGFloat(k) - 4; p.line("M0 \(w * 1.7)Q-90 \(w * 5) \(-190 - abs(w) * -14) \(w * 11)", c.glow, 2, 0.5 - abs(w) * 0.09) }
			p.glowFill(oval(0, 0, 9, 9), c.spark, reach: 26); p.glowFill(oval(0, 0, 5, 5), c.light, reach: 6)
		}
	}

	/// A road at night with the shutter left open. In the dark, you can see whose lights they are.
	static let exposure = CardDesign("exposure", "Long exposure", .credit, focus: (520, 190, 1.4), [
		CardColorway("Midnight", ground: 0x0c1f4a, shade: 0x122c66, line: 0x2f66c8, ink: 0x040b1e, light: 0xf8fcff, main: 0x3fa4ff, second: 0x1f54c0, third: 0xff6a4a, glow: 0x9fe4ff, spark: 0xff8a6b),
		CardColorway("Amber", ground: 0x2a1420, shade: 0x401c2c, line: 0xa04a4a, ink: 0x10060c, light: 0xfff8e6, main: 0xffb24a, second: 0xb4482c, third: 0xff5a78, glow: 0xffe08a, spark: 0xff8ab0),
		CardColorway("Northern", ground: 0x07302f, shade: 0x0c4542, line: 0x2c9a86, ink: 0x021414, light: 0xf0fff8, main: 0x4be0a8, second: 0x137a6c, third: 0xc78aff, glow: 0xa6ffd8, spark: 0xd8b0ff)
	]) { p, c in
		p.paper(c.ground)
		p.haze(700, 60, 360, c.second, 0.7); p.haze(160, 380, 380, c.second, 0.55); p.haze(690, 70, 130, c.main, 0.55)
		/// One lane's sweep: up from the lower left, around the hill, and away.
		func lane(_ d: CGFloat) -> CGPath {
			let path = CGMutablePath()
			path.move(to: CGPoint(x: -40, y: 372 + d * 2.3))
			path.addCurve(to: CGPoint(x: 470, y: 236 + d * 1.05), control1: CGPoint(x: 150, y: 402 + d * 2.1), control2: CGPoint(x: 320, y: 372 + d * 1.6))
			path.addCurve(to: CGPoint(x: 704, y: 74 + d * 0.12), control1: CGPoint(x: 566, y: 149 + d * 0.72), control2: CGPoint(x: 610, y: 86 + d * 0.3))
			return path
		}
		func away(_ d: CGFloat) -> CGPath {
			let path = CGMutablePath()
			path.move(to: CGPoint(x: 704, y: 74 + d * 0.12))
			path.addCurve(to: CGPoint(x: 900, y: 214 + d * 1.5), control1: CGPoint(x: 780, y: 64 + d * 0.06), control2: CGPoint(x: 806, y: 152 + d * 0.8))
			return path
		}
		var dice = CardDice(44)
		for half in [lane, away] {
			for (d, ink) in [(-34, c.third), (30, c.main)] as [(CGFloat, CardInk)] { for k in 0..<5 { p.line(half(d), ink, 66 - CGFloat(k) * 12, 0.05) } }
		}
		for k in 0..<64 {
			let out = k % 2 == 0, d = (out ? -1 : 1) * dice.roll(8, 58), wide = dice.roll(0.7, 3.4), bright = dice.roll()
			let ink = bright > 0.8 ? c.light : out ? c.third.mixed(Double(bright) + 0.2, into: c.light) : c.main.mixed(Double(bright) + 0.2, into: c.light)
			p.line(lane(d), ink, wide, 0.25 + bright * 0.7); p.line(away(d), ink, wide * 0.8, 0.2 + bright * 0.6)
		}
		p.haze(704, 74, 60, c.light, 0.9)
		p.stars(CGRect(x: 20, y: 14, width: 560, height: 130), count: 26, seed: 6, c.light, glow: c.glow, size: 5)
		guard p.isDark else { return }
		p.at(318, 304, turn: -25) {
			p.fill("M-46 0V-14C-46 -20 -38 -22 -28 -23L-14 -40H18L34 -23C46 -22 50 -18 50 -10V0Z", c.ink); p.glowLine("M-46 0V-14C-46 -20 -38 -22 -28 -23L-14 -40H18L34 -23C46 -22 50 -18 50 -10V0Z", c.glow, 2.6)
			p.line("M-22 -23L-11 -35H1V-23ZM7 -35H16L26 -23H7Z", c.glow, 2)
			for x in [-24, 28] as [CGFloat] { p.disc(x, 0, 9, c.ink); p.glowLine(oval(x, 0, 9, 9), c.glow, 2.4) }
			p.glowFill(oval(49, -12, 4, 4), c.light, reach: 22); p.glowFill(oval(-46, -13, 3.4, 3.4), c.spark, reach: 16)
		}
	}

	/// Cubes, until you see them the other way up.
	static let blocks = CardDesign("blocks", "Mix and match", .credit, focus: (428, 190, 1.7), [
		CardColorway("Primary", ground: 0xeceef0, shade: 0xc9ced3, line: 0x9aa2a9, ink: 0x232a33, light: 0xffffff, main: 0xd63a3f, second: 0x2c4f9e, third: 0x8fb8e8, glow: 0xffe27a, spark: 0x8af0ff),
		CardColorway("Terrazzo", ground: 0xf3e3d4, shade: 0xdcc0a8, line: 0xb48e72, ink: 0x3a2a24, light: 0xfffaf2, main: 0x2f8f86, second: 0xd8743c, third: 0xf0c56a, glow: 0xffe27a, spark: 0x9dffe0),
		CardColorway("Graphite", ground: 0x4a5058, shade: 0x343940, line: 0x1f2328, ink: 0x101215, light: 0x7a828c, main: 0xe0b03c, second: 0x8f98a3, third: 0xd9dee4, glow: 0xffd66b, spark: 0x8ad8ff)
	]) { p, c in
		p.paper(c.ground)
		let r: CGFloat = 49, w = r * 0.866
		var faces: [(CGMutablePath, CardInk)] = []
		func face(_ ink: CardInk) -> CGMutablePath {
			if let found = faces.first(where: { $0.1 == ink }) { return found.0 }
			faces.append((CGMutablePath(), ink)); return faces.last!.0
		}
		let red: Set<Int> = [203, 303, 304, 404, 407, 108, 208, 511, 7], blue: Set<Int> = [205, 306, 406, 101, 402, 209, 310, 500], pale: Set<Int> = [104, 204, 302, 308, 501, 9, 409]
		var lit: [(CGFloat, CGFloat, Bool)] = []
		for row in -1..<9 {
			for column in -1..<12 {
				let x = CGFloat(column) * w * 2 + (row % 2 == 0 ? 0 : w), y = CGFloat(row) * r * 1.5 + 6, id = row * 100 + column
				let base = red.contains(id) ? c.main : blue.contains(id) ? c.second : pale.contains(id) ? c.third : c.ground
				let plain = base == c.ground
				let top = plain ? c.light : base.mixed(0.8, into: c.light), left = plain ? c.ground.mixed(0.5, into: c.shade) : base, right = plain ? c.line : base.mixed(0.68, into: c.ink)
				face(top).addPath(poly([CGPoint(x: x, y: y - r), CGPoint(x: x + w, y: y - r / 2), CGPoint(x: x, y: y), CGPoint(x: x - w, y: y - r / 2)]))
				face(left).addPath(poly([CGPoint(x: x - w, y: y - r / 2), CGPoint(x: x, y: y), CGPoint(x: x, y: y + r), CGPoint(x: x - w, y: y + r / 2)]))
				face(right).addPath(poly([CGPoint(x: x + w, y: y - r / 2), CGPoint(x: x, y: y), CGPoint(x: x, y: y + r), CGPoint(x: x + w, y: y + r / 2)]))
				if !plain, (row + column) % 2 == 0 { lit.append((x, y, red.contains(id))) }
			}
		}
		for (path, ink) in faces { p.fill(path, ink); p.line(path, ink, 0.8, round: false) }
		p.haze(180, -20, 420, c.light, p.isDark ? 0.08 : 0.3); p.haze(800, 460, 380, c.ink, 0.2)
		guard p.isDark else { return }
		// Somebody is home in a few of them.
		for (x, y, warm) in lit {
			let ink = warm ? c.glow : c.spark
			for (u, v) in [(0.2, 0.22), (0.58, 0.22), (0.2, 0.6), (0.58, 0.6)] as [(CGFloat, CGFloat)] {
				func at(_ a: CGFloat, _ b: CGFloat) -> CGPoint { CGPoint(x: x - w + w * a, y: y - r / 2 + r / 2 * a + r * b) }
				p.glowFill(poly([at(u, v), at(u + 0.24, v), at(u + 0.24, v + 0.24), at(u, v + 0.24)]), ink, reach: 9)
			}
		}
	}

	/// A gilded forest with an arrow through it. Look between the trees at night.
	static let forest = CardDesign("forest", "Merry men", .credit, focus: (428, 200, 1.4), [
		CardColorway("Gilt", ground: 0x12382a, shade: 0x0b2a1f, line: 0x9c8340, ink: 0x05160f, light: 0xfdf0c0, main: 0xe6c25a, second: 0x1f5a41, third: 0xb8882c, glow: 0xffe27a, spark: 0x9dff8a),
		CardColorway("Solid gold", ground: 0xe3bb54, shade: 0xcfa339, line: 0x8a6516, ink: 0x2f200a, light: 0xfff6d0, main: 0x4a3510, second: 0xf2d684, third: 0x7a5716, glow: 0xffe98a, spark: 0x9dffb0),
		CardColorway("Black tie", ground: 0x17171a, shade: 0x0e0e10, line: 0x7d7460, ink: 0x050506, light: 0xfff4d6, main: 0xdcbf7a, second: 0x2a2a30, third: 0x9a7d3e, glow: 0xffe27a, spark: 0xff9a7a)
	]) { p, c in
		p.paper(c.ground)
		let x0: CGFloat = 428, foot: CGFloat = 336
		let beams = CGMutablePath()
		for k in 0..<33 where k % 2 == 0 { let a = .pi + CGFloat(k) / 33 * .pi, b = a + .pi / 33; beams.addLines(between: [CGPoint(x: x0, y: foot), spoke(x0, foot, 620, a), spoke(x0, foot, 620, b)]); beams.closeSubpath() }
		p.fill(beams, c.second, 0.75)
		for r in [96, 104, 200, 208, 216] as [CGFloat] { p.line("M\(x0 - r) \(foot)A\(r) \(r) 0 0 1 \(x0 + r) \(foot)", c.line, r == 208 ? 3 : 1.6, 0.8) }
		/// A tree the way a cinema door would draw it: fans on a mast.
		func tree(_ x: CGFloat, _ top: CGFloat, _ w: CGFloat, _ leaf: CardInk) {
			let tiers = 4, tall = (foot - 34 - top) / CGFloat(tiers)
			p.rect(x - w * 0.055, top + 20, w * 0.11, foot - top - 20, c.main); p.rect(x - w * 0.012, top + 20, w * 0.024, foot - top - 20, c.ink, 0.6)
			for k in (0..<tiers).reversed() {
				let y = top + tall * CGFloat(k + 1), r = w * (0.24 + 0.27 * CGFloat(k + 1) / CGFloat(tiers)), h = tall * 1.5
				let fan = "M\(x - r) \(y)C\(x - r * 0.92) \(y - h * 0.5) \(x - r * 0.42) \(y - h * 0.86) \(x) \(y - h)C\(x + r * 0.42) \(y - h * 0.86) \(x + r * 0.92) \(y - h * 0.5) \(x + r) \(y)Z"
				p.fill(fan, leaf)
				p.clip(fan) {
					let ribs = CGMutablePath()
					for i in 0...12 { let u = CGFloat(i) / 6 - 1; ribs.move(to: CGPoint(x: x, y: y - h)); ribs.addQuadCurve(to: CGPoint(x: x + u * r * 1.02, y: y), control: CGPoint(x: x + u * r * 0.9, y: y - h * 0.5)) }
					p.line(ribs, c.main, 1.7, 0.85)
				}
				p.line(fan, c.main, 3)
			}
			p.fill(star(x, top - 2, w * 0.07, points: 4, waist: 0.3), c.light)
		}
		for (x, top, w) in [(300, 88, 120), (556, 88, 120), (190, 66, 150), (666, 66, 150)] as [(CGFloat, CGFloat, CGFloat)] { tree(x, top, w, c.shade) }
		for (x, top, w) in [(60, 26, 196), (796, 26, 196), (428, 34, 158)] as [(CGFloat, CGFloat, CGFloat)] { tree(x, top, w, c.ground) }
		p.rect(0, foot, 856, 200, c.ink)
		for (y, h) in [(336, 5), (345, 2), (351, 9), (364, 2)] as [(CGFloat, CGFloat)] { p.rect(0, y, 856, h, c.main) }
		let grass = CGMutablePath()
		for k in 0..<46 { let x = CGFloat(k) * 19 + 2; grass.addPath("M\(x) 540V396A9.5 9.5 0 0 1 \(x + 15) 396V540".cardPath) }
		p.line(grass, c.line, 1.6, 0.6)
		p.at(428, 226, turn: -7) {
			p.rect(-330, -2.6, 640, 5.2, c.light)
			p.fill("M352 0L300 -13L312 0L300 13Z", c.light)
			for k in 0..<5 { let x = -330 + CGFloat(k) * 15; p.fill("M\(x) 0L\(x - 18) -15H\(x - 6)L\(x + 12) 0L\(x - 6) 15H\(x - 18)Z", k % 2 == 0 ? c.light : c.third) }
			p.glowLine("M-330 0H340", c.glow, 2.4)
		}
		guard p.isDark else { return }
		for (x, y, s) in [(246, 312, 1), (614, 314, 0.8), (352, 316, 0.7), (738, 310, 1.1), (128, 314, 0.8)] as [(CGFloat, CGFloat, CGFloat)] { for d in [-8, 8] as [CGFloat] { p.glowFill(oval(x + d * s, y, 4.4 * s, 5.4 * s), c.spark, reach: 9); p.fill(oval(x + d * s, y, 1.5 * s, 4.4 * s), c.ink) } }
	}

	/// A small apartment, drawn to scale. At night you can see who is up.
	static let floorPlan = CardDesign("floor-plan", "First of the month", .credit, focus: (350, 196, 1.5), [
		CardColorway("Blueprint", ground: 0x1d4f94, shade: 0x2a60a8, line: 0x6d9ad4, ink: 0x0b2a58, light: 0xf4f9ff, main: 0xf4f9ff, second: 0xa8c8ee, third: 0xffc94a, glow: 0xffe27a, spark: 0x8af0ff),
		CardColorway("Black line", ground: 0xf6f3ea, shade: 0xe8e3d4, line: 0xb8b09a, ink: 0x1c1e22, light: 0x1c1e22, main: 0x1c1e22, second: 0x6a6c70, third: 0xd8573c, glow: 0xffe27a, spark: 0x8af0ff),
		CardColorway("Sepia", ground: 0x5a3a26, shade: 0x6a4730, line: 0xa88464, ink: 0x2a180e, light: 0xfff2e0, main: 0xfff2e0, second: 0xdcb896, third: 0xf0b050, glow: 0xffe0a0, spark: 0x9dffe0)
	]) { p, c in
		p.paper(c.ground)
		let grid = CGMutablePath(), bold = CGMutablePath()
		for k in 0..<44 { (k % 5 == 0 ? bold : grid).addPath("M\(CGFloat(k) * 20) 0V540".cardPath) }
		for k in 0..<28 { (k % 5 == 0 ? bold : grid).addPath("M0 \(CGFloat(k) * 20)H856".cardPath) }
		p.line(grid, c.line, 0.9, 0.42); p.line(bold, c.line, 1.5, 0.6)
		p.raise(16) {
			let pen: CardInk = p.isDark ? 0xdfe8ff : c.main, thin: CGFloat = 1.9
			let living = box(120, 60, 260, 270), kitchen = box(380, 60, 170, 130), bed = box(550, 60, 200, 170), bath = box(550, 230, 120, 100), hall = box(380, 190, 170, 140)
			if p.isDark {
				for (room, x, y) in [(living, 200, 120), (kitchen, 470, 130)] as [(CGPath, CGFloat, CGFloat)] { p.clip(room) { p.fill(room, c.glow, 0.2); p.haze(x, y, 190, c.glow, 0.75) } }
				p.clip(bed) { p.haze(724, 84, 90, c.glow, 0.7) }
			} else { p.fill(living, c.shade, 0.75); p.fill(bath, c.shade, 0.75) }
			// Walls, with gaps for doors and windows.
			let walls = "M120 60H190M300 60H420M510 60H590M700 60H750V110M750 180V230H670V330H590M560 330H452M396 330H120V240M120 150V60M380 60V96M380 158V330M380 190H396M452 190H550M550 60V84M550 140V252M550 300V330M550 230H670M670 230H750"
			p.line(walls, pen, 9, round: false); p.line(walls, c.ground, 3, round: false)
			p.line("M190 57V63M300 57V63M190 57H300M190 63H300M190 60H300M420 57H510M420 63H510M420 60H510M590 57H700M590 63H700M590 60H700M747 110V180M753 110V180M750 110V180M117 150V240M123 150V240M120 150V240", pen, thin, round: false)
			p.line("M396 330V274M550 84H606M380 158H318M550 300H502M396 190V246", pen, 3)
			p.line("M452 330A56 56 0 0 0 396 274M550 140A56 56 0 0 0 606 84M380 96A62 62 0 0 0 318 158M550 252A48 48 0 0 0 502 300M452 190A56 56 0 0 1 396 246", pen, 1.5, 0.8, dash: [5, 4])
			func draw(_ d: some CardShape) { p.line(d, pen, thin) }
			// Sofa, table, rug, plant, piano.
			draw(joined([box(140, 160, 46, 120, 8), box(140, 172, 34, 48, 5), box(140, 220, 34, 48, 5)]))
			p.line(joined([box(200, 150, 110, 140, 3), box(207, 157, 96, 126, 2)]), pen, 1.3, 0.75, dash: [3, 3]); draw(joined([oval(254, 220, 30, 30), oval(254, 220, 24, 24)]))
			draw(joined([box(204, 78, 86, 30, 2), box(204, 96, 86, 12)])); p.line(joined((0..<11).map { "M\(211.8 + CGFloat($0) * 7.8) 96V108".cardPath }), pen, 1.1)
			let leaves = CGMutablePath(); for k in 0..<9 { let a = CGFloat(k) / 9 * 2 * .pi; leaves.addPath("M352 300Q\(352 + 14 * cos(a - 0.4)) \(300 + 14 * sin(a - 0.4)) \(352 + 21 * cos(a)) \(300 + 21 * sin(a))Q\(352 + 14 * cos(a + 0.4)) \(300 + 14 * sin(a + 0.4)) 352 300".cardPath) }; draw(leaves)
			// Kitchen, hall, bed and bath.
			draw(joined([box(386, 66, 158, 30), box(398, 71, 34, 20, 3), "M415 71V66".cardPath, box(474, 68, 40, 26, 2)])); p.line(joined([oval(484, 75, 4.6, 4.6), oval(504, 75, 4.6, 4.6), oval(484, 87, 4.6, 4.6), oval(504, 87, 4.6, 4.6)]), pen, 1.5)
			draw(joined([oval(452, 144, 22, 22), oval(424, 144, 7, 9), oval(480, 144, 7, 9), box(456, 292, 42, 32, 2), "M477 292V324".cardPath]))
			draw(joined([box(618, 76, 86, 118, 5), box(626, 82, 32, 22, 5), box(664, 82, 32, 22, 5), "M618 118H704M618 128C646 138 676 122 704 134".cardPath, box(712, 72, 24, 24, 2), oval(724, 84, 7, 7), box(566, 164, 30, 58, 2), "M581 164V222".cardPath]))
			draw(joined([box(562, 242, 100, 38, 16), box(570, 248, 84, 26, 12), oval(646, 261, 3, 3), box(606, 312, 28, 14, 3), oval(620, 300, 12, 14), oval(652, 306, 9, 12)]))
			// Dimensions down the side and across the top.
			p.line("M120 34H750M120 26V42M380 26V42M550 26V42M750 26V42M92 60V330M84 60H100M84 330H100M786 60V230M778 60H794M778 230H794", c.second, 1.6)
			p.line("M115 39L125 29M375 39L385 29M545 39L555 29M745 39L755 29M87 65L97 55M87 335L97 325M781 65L791 55M781 235L791 225", c.second, 2.6)
			p.at(790, 312) { p.line(oval(0, 0, 25, 25), pen, 2); p.fill("M0 -34L9 8L0 1L-9 8Z", c.third); p.line("M-33 0H33M0 -33V33", c.second, 1.3) }
			p.line("M120 352H320", pen, 2); p.line("M120 352H160M200 352H240M280 352H320", pen, 6, round: false)
			guard p.isDark else { return }
			// The cat has the good corner of the bed.
			p.at(676, 166) { p.fill(oval(0, 0, 16, 13), c.ink); p.glowLine("M-4 10C-20 12 -20 -10 -4 -12C10 -14 18 -4 14 6C11 13 0 14 -2 6C-3 1 3 -1 6 2M-13 -7L-14 -15L-7 -11", c.spark, 2.2) }
			p.glowFill(oval(724, 84, 6, 6), c.glow, reach: 14)
		}
	}

	/// One line that never lifts: out over the water, past the boat, up the mountain and around the sun.
	static let oneLine = CardDesign("one-line", "Late checkout", .credit, focus: (560, 180, 1.5), [
		CardColorway("Navy", ground: 0x14264a, shade: 0x22396a, line: 0x4a669c, ink: 0x081226, light: 0xffffff, main: 0xff9a76, second: 0x6d8ac0, third: 0xffd98a, glow: 0xffb89a, spark: 0x8af0ff),
		CardColorway("Linen", ground: 0xf3ecdf, shade: 0xe2d8c4, line: 0xbfb296, ink: 0x2b2a33, light: 0xffffff, main: 0x24506e, second: 0x9aa89c, third: 0xe0803c, glow: 0xffe27a, spark: 0x8af0ff),
		CardColorway("Fig", ground: 0x4a2440, shade: 0x5c3050, line: 0x8f5c80, ink: 0x1e0c1a, light: 0xfff4f8, main: 0xf6c9a0, second: 0xa8779a, third: 0xffd98a, glow: 0xffe0b8, spark: 0x9dffe0)
	]) { p, c in
		p.paper(c.ground)
		let dots = CGMutablePath()
		for row in 0..<34 { for column in 0..<54 {
			let x = CGFloat(column) * 16 + 4, y = CGFloat(row) * 16 + 6, r = 0.8 + 1.7 * max(0, sin(x / 160 + y / 90) * cos(y / 120 - x / 300))
			dots.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
		} }
		p.fill(dots, c.line, 0.62)
		p.raise(24) {
			p.disc(664, 104, 52, c.third, p.isDark ? 0.24 : 0.9)
			let line = "M-20 318C10 318 14 296 40 296C66 296 66 318 92 318C118 318 120 298 144 298C160 298 166 306 178 306C190 318 214 326 262 326C296 326 312 314 320 300C290 306 250 306 230 302L230 150C214 214 196 256 178 286C196 290 214 290 230 286C262 288 288 284 306 278C292 232 266 180 230 150M230 150L230 302C216 304 196 304 178 306C200 330 300 336 340 308C366 292 380 318 404 318C420 318 424 306 438 300L520 172L552 214L604 126C616 102 640 82 668 82C692 82 706 100 704 118C702 134 684 142 672 134C662 126 668 112 680 114M604 126L640 192L664 164L742 300C756 318 770 318 788 306C806 294 824 296 836 308C846 316 858 318 880 318"
			p.line(line, c.main, 5); p.glowLine(line, c.glow, 4.4)
			p.line("M584 160L598 172L608 158L622 174", c.main, 3.4)
			p.line("M506 194L518 202L530 192", c.main, 3.4)
			guard p.isDark else { return }
			// Follow it under the water.
			p.glowLine("M60 356C120 344 160 352 196 362C216 340 250 338 268 352C284 344 296 346 304 338C302 350 302 360 306 372C296 366 286 364 270 364C250 378 214 380 196 362M252 354V355", c.spark, 2.8)
		}
	}

	/// Color that has pooled where it fell. There is one piece of fruit in it, if you wait for the light to go.
	static let windfall = CardDesign("windfall", "Windfall", .credit, focus: (428, 190, 1.25), [
		CardColorway("Orchard", ground: 0xf8f7f4, shade: 0xebe9e4, line: 0xcfccc5, ink: 0x2a2a30, light: 0xffffff, main: 0xf46a5a, second: 0x5cb86a, third: 0xffc23c, glow: 0xffe27a, spark: 0xb4ff8a),
		CardColorway("Berry", ground: 0xfaf4f8, shade: 0xeee4ea, line: 0xd4c4ce, ink: 0x2e2030, light: 0xffffff, main: 0xe04a8a, second: 0x5a6ae0, third: 0xff9a6a, glow: 0xffb0d8, spark: 0xa8b8ff),
		CardColorway("Rain", ground: 0xf3f7f9, shade: 0xe0e9ee, line: 0xc0cfd8, ink: 0x1e2a34, light: 0xffffff, main: 0x3f9ad8, second: 0x3fc0a8, third: 0x9ad86a, glow: 0xb0f0ff, spark: 0xc8ffb0)
	]) { p, c in
		p.paper(c.ground)
		let mixed = c.main.mixed(0.5, into: c.third), cool = c.second.mixed(0.4, into: 0x5a8af0)
		for (x, y, rx, turn, ink, o) in [(150, 90, 330, 20, c.main, 0.95), (420, 20, 280, -10, mixed, 0.9), (330, 330, 300, -30, c.third, 0.95), (640, 240, 330, 25, c.second, 0.9), (840, 60, 300, 40, cool, 0.9), (60, 380, 240, 0, c.main, 0.6), (560, 110, 170, 0, c.light, 0.95), (240, 200, 130, 0, c.light, 0.55), (800, 400, 260, 0, c.third, 0.6), (460, 460, 240, 0, c.main, 0.5)] as [(CGFloat, CGFloat, CGFloat, CGFloat, CardInk, CGFloat)] {
			p.at(x, y, turn: turn) { p.haze(0, 0, rx, ink, p.isDark ? o * 0.72 : o) }
		}
		p.stipple(CGRect(x: 0, y: 0, width: 856, height: 540), count: 5200, seed: 9, sizes: 0.7...1.7, c.light, p.isDark ? 0.16 : 0.42) { _ in 1 }
		p.stipple(CGRect(x: 0, y: 0, width: 856, height: 540), count: 3600, seed: 10, sizes: 0.7...1.5, c.ink, p.isDark ? 0.4 : 0.13) { _ in 1 }
		guard p.isDark else { return }
		p.at(432, 216, turn: 12) {
			p.glowLine("M0 -84C22 -84 30 -58 36 -30C44 0 74 18 74 58C74 100 40 118 0 118S-74 100 -74 58C-74 18 -44 0 -36 -30C-30 -58 -22 -84 0 -84Z", c.glow, 4)
			p.glowLine("M0 -84C-2 -100 4 -112 14 -120", c.glow, 5)
			p.glowLine("M-50 60C-50 82 -36 94 -20 98", c.glow, 2.6)
		}
		for (x, top, length) in [(356, 62, 62), (392, 30, 40), (478, 22, 34), (512, 58, 66)] as [(CGFloat, CGFloat, CGFloat)] {
			p.glowLine("M\(x) \(top)V\(top + length)", c.spark, 2.8)
		}
	}
}
