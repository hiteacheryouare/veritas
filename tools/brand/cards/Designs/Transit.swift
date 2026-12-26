import CoreGraphics

enum TransitCards {
	static let all = [harbor, lakefront, crossing, wheel, morning, hill, vault, nightBus]

	/// Five lines weave in from the left. Two of them turn into a bridge, and a streetcar runs over it
	/// with someone waving from the window. After dark the lines are neon and a cod swims under the arches.
	static let harbor = CardDesign("harbor", "One more nickel", .transit, focus: (236, 190, 1.7), [
		CardColorway("Daylight", ground: 0xfaf8f2, shade: 0xe9ece8, line: 0x9fb2bb, ink: 0x22303c, light: 0xfffdf6, main: 0x2f8a63, second: 0xb8604c, third: 0xf1d9a5, glow: 0xffe27a, spark: 0x7dfcff),
		CardColorway("First light", ground: 0xfbe3cf, shade: 0xf3cfb6, line: 0xc98f7c, ink: 0x33283a, light: 0xfff7ea, main: 0x2f7f78, second: 0x9c4c56, third: 0xf7c777, glow: 0xffd66b, spark: 0x9dffc9),
		CardColorway("Night game", ground: 0x24365a, shade: 0x2c4270, line: 0x6d88b8, ink: 0x101a30, light: 0xfdf3dc, main: 0x3f9c74, second: 0xa65a5c, third: 0xe9c178, glow: 0xffe98a, spark: 0xff9ad0)
	]) { p, c in
		let bold: [CardInk] = p.isDark ? [0xff6a3d, 0xffd23d, 0x35c6ff, 0x4be08a, 0xc987ff] : [0xe4572e, 0xf5b82e, 0x2b8fb8, 0x3fa66b, 0x7b4a94]
		let (orange, yellow, blue, green, purple) = (bold[0], bold[1], bold[2], bold[3], bold[4])
		p.paper(c.ground, lamp: 0.62)
		p.engrave(box(300, 0, 556, 262), c.line, gap: 8, 0.55, step: 12, bend: { q in 3 * sin(q.x / 60 + q.y / 30) }, weight: { q in max(0, 0.42 - q.y / 420) * min(1, max(0, (q.x - 330) / 160)) })

		p.disc(556, 106, 66, c.third)
		p.glowFill(oval(556, 106, 66, 66), c.glow, reach: 26)
		p.engraveBall(556, 106, 66, c.second, gap: 6, 0.55)

		let far = c.shade.mixed(0.55, into: c.line)
		p.tower(652, 34, 46, to: 253, far, c.ground, columns: 4, rows: 17, glow: c.glow, seed: 4)
		p.fill("M720 253V66L768 50V253Z", far)
		p.engrave("M720 253V66L768 50V253Z", c.ground, gap: 6, 0.8, weight: { _ in 0.4 })
		p.tower(784, 112, 56, to: 253, far, c.ground, columns: 5, rows: 10, glow: c.glow, seed: 9)
		p.tower(612, 128, 36, to: 253, far, c.ground, columns: 3, rows: 9, glow: c.glow, seed: 2)
		p.tower(470, 160, 44, to: 253, far, c.ground, columns: 4, rows: 7, glow: c.glow, seed: 7)
		p.tower(478, 196, 40, to: 253, far, c.ground, columns: 4, rows: 5, glow: c.glow, seed: 12)

		// The bridge with the fanned cables and the two leaning legs.
		let mast = p.isDark ? c.line : c.ink.mixed(0.72, into: c.shade)
		let cables = CGMutablePath()
		for i in 0..<9 {
			let t = CGFloat(i), top = 54 + t * 7.5
			for s in [-1, 1] as [CGFloat] { cables.move(to: CGPoint(x: 440 + s * 2, y: top)); cables.addLine(to: CGPoint(x: 440 + s * (112 - t * 10.5), y: 250)) }
		}
		p.line(cables, mast, 1.9, 0.9); p.glowLine(cables, c.spark, 1.2)
		p.fill("M436 134L434 44L440 26L446 44L444 134L470 253H459L440 150L421 253H410Z", c.light); p.line("M436 134L434 44L440 26L446 44L444 134L470 253H459L440 150L421 253H410Z", mast, 2.6)

		let water = box(-10, 316, 876, 240)
		p.fill(water, c.shade)
		p.engrave(water, blue, gap: 9, p.isDark ? 0.5 : 0.62, step: 7, bend: { q in 4 * sin(q.x / 19 + q.y / 7) }, weight: { q in 0.18 + 0.24 * (0.5 + 0.5 * sin(q.x / 63 + q.y / 23)) + max(0, q.y - 330) / 500 })
		if p.isDark {
			for (i, ink) in [orange, yellow, green, purple].enumerated() {
				for step in 0..<5 {
					let y = 336 + CGFloat(step) * 11, half = 26 - CGFloat(step) * 4
					p.glowLine("M\(520 + CGFloat(i) * 92 - half) \(y)h\(half * 2)", ink, 2.4)
				}
			}
		}

		let stone = c.third.mixed(0.6, into: c.line)
		let arches = CGMutablePath()
		arches.addRect(CGRect(x: 356, y: 312, width: 520, height: 112))
		for x in stride(from: CGFloat(384), to: 880, by: 164) { arches.addPath("M\(x) 424V398C\(x + 14) 322 \(x + 124) 322 \(x + 138) 398V424Z".cardPath) }
		p.fill(arches, stone, evenOdd: true)
		for x in stride(from: CGFloat(384), to: 880, by: 164) {
			p.line("M\(x) 400C\(x + 14) 322 \(x + 124) 322 \(x + 138) 400", c.ink, 3)
			for a in 0..<9 {
				let t = CGFloat(a) / 8, u = 1 - t
				let px = u * u * u * x + 3 * u * u * t * (x + 14) + 3 * u * t * t * (x + 124) + t * t * t * (x + 138)
				let py = u * u * u * 398 + 3 * u * u * t * 322 + 3 * u * t * t * 322 + t * t * t * 398
				p.line("M\(px) \(py)L\(px + (px - x - 69) * 0.13) \(py - 13)", c.ink, 1.6, 0.7)
			}
		}
		p.sail(452, 384, 0.62, hull: c.ink, c.light, orange)
		p.sail(790, 386, 0.56, hull: c.ink, c.light, green, flip: true)
		p.at(618, 377) {
			let cod = "M-46 0C-30 -18 6 -20 26 -4L44 -16C40 -4 40 6 46 16L26 5C8 18 -28 18 -46 0Z"
			p.glowLine(cod, c.spark, 2.6)
			p.glowLine("M-14 -14L-4 -24L8 -14M-24 -7C-20 -2 -20 4 -24 8M-10 0H22", c.spark, 2)
			if p.isDark { p.disc(-34, -3, 2.6, c.spark) }
		}

		for x in [392, 838] as [CGFloat] {
			p.rect(x - 24, 176, 48, 77, stone)
			p.engrave(box(x - 24, 176, 48, 77), c.ink, gap: 7, angle: 90, 0.6, weight: { q in max(0, (q.x - x) / 40) + 0.08 })
			p.rect(x - 29, 170, 58, 9, c.ink)
			p.fill("M\(x - 22) 170C\(x - 22) 136 \(x + 22) 136 \(x + 22) 170Z", stone)
			p.line("M\(x - 22) 170C\(x - 22) 136 \(x + 22) 136 \(x + 22) 170", c.ink, 2.6)
			p.line("M\(x) 144V126", c.ink, 3)
			p.fill("M\(x - 7) 232V206A7 7 0 0 1 \(x + 7) 206V232Z", c.ink)
			p.glowFill("M\(x - 7) 232V206A7 7 0 0 1 \(x + 7) 206V232Z", c.glow, reach: 8)
		}

		func band(_ path: CGPath, _ ink: CardInk) {
			if p.isDark {
				p.line(path, ink, 50, 0.08); p.line(path, ink, 40, 0.12)
				p.line(path, ink, 27, 0.34)
				p.line(outline(path, 27), ink, 3)
				p.line(path, ink, 2.2, 0.9)
			} else {
				p.line(path, ink, 30, 0.84, round: false)
				p.line(outline(path, 20), c.light, 1.3, 0.5)
				p.line(path, c.light, 1.3, 0.5)
			}
		}
		band(route([(-20, 232), (322, 232), (322, -20)]), blue)
		band(route([(52, -20), (52, 344), (-20, 344)]), purple)
		band(route([(-20, 66), (170, 66), (170, 300), (890, 300)]), yellow)
		band(route([(-20, 152), (110, 152), (110, 360), (246, 360), (246, 570)]), green)
		band(route([(246, -20), (246, 268), (890, 268)]), orange)
		p.line("M350 251H876", c.ink, 3.4)
		p.line("M350 317H876", c.ink, 2.4)

		let wire = "M392 126C500 116 640 112 880 100"
		p.line(wire, c.ink, 1.8, 0.8)
		p.glowLine(wire, c.spark, 1.4)
		func car(_ x: CGFloat, nose: Bool) {
			p.at(x, 0) {
				let body = nose ? "M0 236V184C0 160 14 150 36 150H232V236Z" : "M0 236V150H232V236Z"
				for wheel in [44, 78, 156, 190] as [CGFloat] { p.disc(wheel, 240, 10, c.ink); p.disc(wheel, 240, 4, c.third) }
				p.fill(body, c.main)
				p.engrave(body, c.ink, gap: 6, 0.6, weight: { q in max(0, (q.y - 206) / 50) })
				p.rect(20, 141, 212, 10, c.ink, corner: 5)
				p.rect(0, 207, 232, 7, c.light)
				p.line("M10 226H222", c.third, 2)
				p.line(body, c.ink, 3)
				let panes = nose ? [44, 92, 184] : [20, 68, 116, 164] as [CGFloat]
				if nose { p.fill("M8 200V186C8 170 14 162 34 160V200Z", c.third); p.glowFill("M8 200V186C8 170 14 162 34 160V200Z", c.glow, reach: 8) }
				for pane in panes {
					p.rect(pane, 160, 40, 40, c.third, corner: 5)
					p.glowFill(box(pane, 160, 40, 40, 5), c.glow, reach: 9)
				}
				if nose {
					p.rect(140, 160, 36, 70, c.light, corner: 3); p.line("M158 160V230", c.ink, 2.4); p.line(box(140, 160, 36, 70, 3), c.ink, 2.4)
					p.disc(8, 218, 7, c.light); p.glowFill(oval(8, 218, 7, 7), c.glow, reach: 18)
				}
			}
		}
		car(520, nose: true)
		car(764, nose: false)
		p.rect(750, 162, 16, 72, c.ink)
		p.line("M664 141L640 110H676", c.ink, 3)
		p.clip(box(564, 150, 40, 50)) {
			p.fill("M566 204C566 188 574 184 584 184S602 188 602 204Z", orange)
			p.disc(584, 176, 9, c.second.mixed(0.45, into: c.light))
			p.fill("M574 174C574 160 594 160 594 174Z", blue)
			p.disc(584, 162, 3.4, c.light)
			p.line("M599 194L600 176", orange, 5)
			p.disc(600, 172, 4, c.second.mixed(0.45, into: c.light))
		}
		p.clip(box(612, 150, 40, 50)) {
			p.fill("M616 204C616 186 622 180 632 180S648 188 648 204Z", c.ink)
			p.fill("M620 178L617 164L626 169H638L647 164L644 178C644 188 620 188 620 178Z", c.ink)
			p.disc(628, 176, 2, c.glow); p.disc(637, 176, 2, c.glow)
		}
		p.clip(box(704, 160, 40, 40, 5)) {
			p.fill("M708 204C708 190 716 186 724 186S740 190 740 204Z", purple)
			p.disc(724, 177, 9, c.ink)
			p.disc(724, 166, 5, c.ink)
		}
	}

	/// Everything is cut from one triangle: the lake, the city and the trestle the train runs on.
	static let lakefront = CardDesign("lakefront", "Wind off the lake", .transit, focus: (420, 200, 1.6), [
		CardColorway("Lake", ground: 0x9ad2ec, shade: 0x2f8fd0, line: 0x1b6fb4, ink: 0x0f2c4a, light: 0xf4fbff, main: 0x1f63a8, second: 0xd9f0fa, third: 0xf6c95a, glow: 0xffe27a, spark: 0x6dfff0),
		CardColorway("Brick", ground: 0xf2c7a4, shade: 0xd9764f, line: 0xb4553a, ink: 0x3a1f26, light: 0xfff6ea, main: 0xa8433a, second: 0xfae6d2, third: 0xf6c95a, glow: 0xffd66b, spark: 0xff9ad8),
		CardColorway("Prairie", ground: 0xc9dfae, shade: 0x6fae7c, line: 0x3f8662, ink: 0x18352f, light: 0xfbfdf0, main: 0x2f7a63, second: 0xeaf3d6, third: 0xf2b34a, glow: 0xfff08a, spark: 0x8ad8ff)
	]) { p, c in
		p.paper(c.ground)
		p.disc(214, 118, 74, c.third)
		p.glowFill(oval(214, 118, 74, 74), c.glow, reach: 26)
		let side: CGFloat = 62, tall = side * 0.866
		var dice = CardDice(31)
		let tones = [c.second, c.ground, c.shade, c.line, c.main]
		for row in 0..<Int(560 / tall) + 1 {
			for i in -1..<30 {
				let up = i % 2 == 0, x = CGFloat(i) * side / 2 - (row % 2 == 0 ? 0 : side / 2), y = CGFloat(row) * tall
				let shape = up ? poly([CGPoint(x: x, y: y + tall), CGPoint(x: x + side / 2, y: y), CGPoint(x: x + side, y: y + tall)]) : poly([CGPoint(x: x, y: y), CGPoint(x: x + side, y: y), CGPoint(x: x + side / 2, y: y + tall)])
				let depth = min(max(Double(y) / 440, 0), 1), roll = Double(dice.roll()), cut = dice.roll()
				let tone = min(max(depth * 3.6 + roll * 1.7 - 0.5, 0), 4)
				let near = hypot(x + side / 2 - 214, y + tall / 2 - 118) < 104
				p.fill(shape, tones[Int(tone)], near ? 0.34 : (p.isDark ? 0.62 : 0.94))
				if cut < 0.5, !near { p.engrave(shape, up ? c.light : c.ink, gap: 6, angle: cut < 0.17 ? 0 : cut < 0.34 ? 60 : -60, p.isDark ? 0.2 : 0.34, step: 20, weight: { _ in 0.34 }) }
			}
		}
		let city = c.ink
		for (i, b) in ([(330, 86, 52), (388, 142, 46), (500, 52, 64), (570, 118, 48), (626, 74, 40), (704, 132, 58), (770, 98, 48)] as [(CGFloat, CGFloat, CGFloat)]).enumerated() {
			p.tower(b.0, b.1, b.2, to: 262, city, c.second, columns: Int(b.2 / 11), rows: Int((262 - b.1) / 15), glow: c.glow, seed: UInt64(40 + i), paneOpacity: 0.8)
			if i != 1, i != 5 { p.fill("M\(b.0) \(b.1 + 1)L\(b.0 + b.2 / 2) \(b.1 - b.2 * 0.6)L\(b.0 + b.2) \(b.1 + 1)Z", city) }
		}
		p.line("M532 20V-6M646 52V30", city, 4)
		p.rect(-10, 262, 876, 18, c.ink)
		p.rect(-10, 266, 876, 3, c.third)
		let truss = CGMutablePath()
		for i in 0..<15 { truss.addPath("M\(i * 62 - 10) 280L\(i * 62 + 21) 332L\(i * 62 + 52) 280".cardPath) }
		p.line(truss, c.ink, 6)
		p.glowLine(truss, c.spark, 2)
		p.rect(-10, 328, 876, 9, c.ink)
		for x in stride(from: CGFloat(21), to: 860, by: 124) { p.fill("M\(x - 9) 334H\(x + 9)L\(x + 13) 560H\(x - 13)Z", c.ink) }
		for i in 0..<3 {
			let x = 96 + CGFloat(i) * 214
			p.at(x, 0) {
				p.rect(0, 194, 206, 60, c.light, corner: 9)
				p.engrave(box(0, 194, 206, 60, 9), c.line, gap: 5, 0.7, step: 30, weight: { q in q.y > 236 ? 0.45 : 0.12 })
				p.rect(6, 188, 194, 9, c.ink, corner: 4)
				p.rect(0, 238, 206, 6, c.main)
				p.line(box(0, 194, 206, 60, 9), c.ink, 3)
				for w in [14, 48, 124, 158] as [CGFloat] {
					p.rect(w, 203, 28, 26, p.isDark ? c.glow : c.ink, corner: 3)
					p.glowFill(box(w, 203, 28, 26, 3), c.glow, reach: 8)
				}
				p.rect(86, 201, 30, 50, c.third, corner: 2); p.line("M101 201V251", c.ink, 2)
				for w in [32, 60, 146, 174] as [CGFloat] { p.disc(w, 256, 7, c.ink) }
				if i > 0 { p.rect(-10, 212, 12, 34, c.ink) }
			}
		}
		p.disc(100, 244, 6, c.third); p.glowFill(oval(100, 244, 6, 6), c.glow, reach: 22)
		for (x, y) in [(300, 366), (548, 372), (714, 362)] as [(CGFloat, CGFloat)] {
			p.glowLine("M\(x) \(y)L\(x + 20) \(y - 14)L\(x + 48) \(y)L\(x + 20) \(y + 14)ZM\(x + 48) \(y)L\(x + 66) \(y - 13)L\(x + 60) \(y)L\(x + 66) \(y + 13)Z", c.spark, 2.6)
			p.glowFill(oval(x + 15, y - 2, 2.6, 2.6), c.spark, reach: 4)
		}
	}

	/// The big bridge over the bay with the fog coming in under it. A whale is down there after dark.
	static let crossing = CardDesign("crossing", "Above the fog", .transit, focus: (560, 190, 1.5), [
		CardColorway("Deep blue", ground: 0x1f3f86, shade: 0x2a57a5, line: 0x6fa3dd, ink: 0x0d1c44, light: 0xf5fafe, main: 0x0f6fae, second: 0xeaf4fb, third: 0xf3d58d, glow: 0xffe27a, spark: 0x6dfff0),
		CardColorway("International orange", ground: 0xf4d9b8, shade: 0xf0c69c, line: 0xd1986a, ink: 0x41201f, light: 0xfffaf0, main: 0x4f93a5, second: 0xcf4a30, third: 0xf7b955, glow: 0xffd66b, spark: 0x9dffd8),
		CardColorway("Fog", ground: 0xc7d6dc, shade: 0xb2c6ce, line: 0x7d9aa6, ink: 0x23343d, light: 0xfbfdfd, main: 0x5a8595, second: 0x35505c, third: 0xf6efd8, glow: 0xf6ffb0, spark: 0xffa0c8)
	]) { p, c in
		p.paper(c.ground, lamp: 0.3)
		p.engrave(box(0, 0, 856, 290), c.line, gap: 9, 0.55, step: 14, weight: { q in 0.08 + pow(max(0, q.y) / 290, 2) * 0.5 })
		p.disc(214, 124, 76, c.third)
		p.engraveBall(214, 124, 76, c.line, gap: 6, 0.6)
		p.glowFill(oval(214, 124, 76, 76), c.glow, reach: 26)
		p.stars(CGRect(x: 20, y: 14, width: 820, height: 170), count: 26, seed: 5, c.second, glow: c.spark, size: 7) { x, y in hypot(x - 214, y - 124) > 100 }
		let far = land { x in 262 - 40 * exp(-pow((x - 40) / 130, 2)) - 62 * exp(-pow((x - 800) / 150, 2)) - 12 * sin(x / 50) }
		p.fill(far, c.shade)
		p.engrave(far, c.ink, gap: 8, angle: 24, 0.35, step: 14, weight: { q in 0.3 + 0.2 * sin(q.x / 40) })
		let bay = box(-10, 286, 876, 270)
		p.fill(bay, c.main)
		p.engrave(bay, c.light, gap: 9, p.isDark ? 0.3 : 0.5, step: 8, bend: { q in 4 * sin(q.x / 24 + q.y / 8) }, weight: { q in max(0, 0.42 * sin(q.x / 58 - q.y / 15) + 0.12) })
		let deck: (CGFloat) -> CGFloat = { x in 236 + (x - 560) * (x - 560) / 9000 }
		func cable(_ a: (CGFloat, CGFloat), _ b: (CGFloat, CGFloat), dip: CGFloat) {
			let q: (CGFloat) -> CGPoint = { t in CGPoint(x: a.0 + (b.0 - a.0) * t, y: a.1 + (b.1 - a.1) * t + dip * 4 * t * (1 - t)) }
			let line = CGMutablePath(), rods = CGMutablePath()
			line.addLines(between: (0...40).map { q(CGFloat($0) / 40) })
			for i in 1..<24 { let at = q(CGFloat(i) / 24); if at.y < deck(at.x) { rods.move(to: at); rods.addLine(to: CGPoint(x: at.x, y: deck(at.x))) } }
			p.line(rods, c.second, 1.7, 0.85)
			p.line(line, c.second, 6)
			p.glowLine(line, c.glow, 3, dash: [1, 13])
		}
		cable((-60, 170), (250, 66), dip: 30)
		cable((250, 66), (640, 20), dip: 172)
		cable((640, 20), (900, 214), dip: 52)
		func pylon(_ x: CGFloat, _ top: CGFloat, _ w: CGFloat, _ foot: CGFloat) {
			for s in [-1, 1] as [CGFloat] {
				let leg = "M\(x + s * w - w * 0.26) \(top)H\(x + s * w + w * 0.26)L\(x + s * w * 1.14 + w * 0.34) \(foot)H\(x + s * w * 1.14 - w * 0.34)Z"
				p.fill(leg, c.second)
				p.engrave(leg, c.ink, gap: 5, angle: 90, 0.6, weight: { q in q.x > x + s * w ? 0.55 : 0.08 })
			}
			for (i, share) in ([0.03, 0.2, 0.42, 0.68] as [CGFloat]).enumerated() {
				let y = top + (foot - top) * share * 0.92
				p.rect(x - w, y, w * 2, 9 + CGFloat(i) * 3, c.second)
				p.line("M\(x - w * 0.7) \(y + 14 + CGFloat(i) * 3)H\(x + w * 0.7)", c.ink, 2, 0.6)
			}
			p.rect(x - w * 1.6, foot - 8, w * 3.2, 18, c.ink, corner: 4)
			p.disc(x, top - 8, 5, c.third); p.glowFill(oval(x, top - 8, 5, 5), 0xff6a5d, reach: 16)
		}
		pylon(250, 66, 20, 306)
		pylon(640, 20, 34, 350)
		let road = graph(from: -20, to: 880, deck)
		p.line(road, c.ink, 17, round: false)
		p.line(road, c.second, 10, round: false)
		p.line(road, c.ink, 3, dash: [2, 9], round: false)
		for (x, ink) in [(120, c.third), (352, c.light), (446, c.third), (510, c.light), (748, c.third)] as [(CGFloat, CardInk)] {
			p.rect(x, deck(x) - 16, 24, 9, ink, corner: 3)
			p.disc(x, deck(x) - 11, 2.6, c.light); p.glowFill(oval(x, deck(x) - 11, 2.6, 2.6), c.glow, reach: 12)
		}
		p.at(424, 330) {
			p.fill("M-94 0H88L70 26H-78Z", c.ink)
			p.rect(-76, -22, 146, 22, c.light, corner: 3); p.rect(-50, -42, 96, 20, c.light, corner: 3); p.rect(-20, -58, 38, 16, c.light, corner: 3)
			p.rect(20, -70, 15, 30, c.third); p.rect(20, -70, 15, 7, c.ink)
			for x in stride(from: CGFloat(-66), to: 62, by: 16) { p.rect(x, -15, 9, 9, c.ink); p.glowFill(box(x, -15, 9, 9), c.glow, reach: 6) }
			for x in stride(from: CGFloat(-42), to: 40, by: 15) { p.rect(x, -36, 8, 8, c.ink); p.glowFill(box(x, -36, 8, 8), c.glow, reach: 6) }
			p.line("M-94 26C-130 28 -150 32 -190 30M88 26C110 30 126 30 150 28", c.light, 3.4)
		}
		for (x, y, s) in [(690, 312, 1.5), (120, 300, 1.25), (836, 270, 1.1)] as [(CGFloat, CGFloat, CGFloat)] { p.cloud(x, y, s, c.light, c.line, p.isDark ? 0.42 : 0.94) }
		p.glowLine("M150 372C168 336 226 330 262 352C276 360 288 358 296 346C300 356 298 364 292 370C300 372 306 378 306 386C292 384 282 378 274 376C240 388 180 390 150 372M172 366h.1M196 380C208 380 218 376 224 370", c.spark, 2.6)
	}

	/// Day on one side of the great wheel, night on the other. One of its pods is a pearl.
	static let wheel = CardDesign("wheel", "String of pearls", .transit, focus: (560, 210, 1.5), [
		CardColorway("Two blues", ground: 0x3aa8e6, shade: 0x5dbbee, line: 0x1c7cc0, ink: 0x0c1c5a, light: 0xffffff, main: 0x14299a, second: 0xf2f8fd, third: 0xf6cf6e, glow: 0xffe27a, spark: 0xffb0dc),
		CardColorway("Ferry green", ground: 0x7cc7a2, shade: 0x95d5b5, line: 0x3c9470, ink: 0x0e2f34, light: 0xfdfef6, main: 0x14555a, second: 0xf3f8ee, third: 0xf2c25e, glow: 0xfff08a, spark: 0x9dd8ff),
		CardColorway("Rose", ground: 0xf0a6a2, shade: 0xf6bbb5, line: 0xcb6a70, ink: 0x3a1430, light: 0xfffaf4, main: 0x7a2456, second: 0xfdf0ea, third: 0xf7cf82, glow: 0xffd98a, spark: 0x8affd8)
	]) { p, c in
		let hub = CGPoint(x: 96, y: 330), r: CGFloat = 540
		p.paper(c.ground, lamp: 0.3)
		p.engrave(box(0, 0, 856, 540), c.shade, gap: 10, 0.9, step: 14, weight: { q in max(0, 0.75 - q.y / 420) })
		let night = CGMutablePath()
		night.addRect(CGRect(x: 0, y: 0, width: 856, height: 540))
		night.addEllipse(in: CGRect(x: hub.x - r, y: hub.y - r, width: r * 2, height: r * 2))
		p.fill(night, c.main, evenOdd: true)
		p.clip(box(560, 0, 296, 540)) {
			for i in 0..<9 { p.ring(hub.x, hub.y, r + 52 + CGFloat(i) * 26, c.line, 1.8, 0.55) }
			p.stars(CGRect(x: 600, y: 10, width: 250, height: 370), count: 40, seed: 14, c.second, glow: c.glow, size: 9) { x, y in hypot(x - hub.x, y - hub.y) > r + 58 }
		}
		p.cloud(262, 116, 0.9, c.light, c.line); p.cloud(92, 72, 0.62, c.light, c.line)
		let spokes = CGMutablePath()
		for i in 0..<34 {
			let a = CGFloat(i) / 34 * .pi - .pi / 2 + 0.02
			spokes.move(to: CGPoint(x: hub.x + 40 * cos(a + 0.4), y: hub.y + 40 * sin(a + 0.4)))
			spokes.addLine(to: CGPoint(x: hub.x + (r - 14) * cos(a), y: hub.y + (r - 14) * sin(a)))
		}
		p.line(spokes, c.light, 1.8, 0.75)
		p.glowLine(spokes, c.spark, 0.5)
		p.ring(hub.x, hub.y, r - 60, c.light, 3, 0.8)
		p.clip(oval(hub.x, hub.y, r - 18, r - 18)) {
			let river = box(-10, 322, 700, 240)
			p.fill(river, c.line)
			p.engrave(river, c.light, gap: 9, p.isDark ? 0.4 : 0.6, step: 8, bend: { q in 4 * sin(q.x / 21 + q.y / 9) }, weight: { q in max(0, 0.4 * sin(q.x / 52 + q.y / 18) + 0.1) })
			p.tower(24, 238, 46, to: 300, c.ink, c.second, columns: 4, rows: 4, glow: c.glow, seed: 3)
			p.fill("M96 300V240C96 196 164 196 164 240V300Z", c.ink); p.line("M130 208V180", c.ink, 5); p.disc(130, 178, 5, c.third)
			for x in stride(from: CGFloat(104), to: 160, by: 13) { p.rect(x, 256, 6, 34, c.second, p.isDark ? 0.3 : 0.8) }
			p.tower(186, 252, 70, to: 300, c.ink, c.second, columns: 6, rows: 3, glow: c.glow, seed: 8)
			p.fill("M276 300V204L292 172L308 204V300Z", c.ink); p.disc(292, 218, 10, c.second); p.line("M292 218V211M292 218L297 221", c.ink, 2); p.glowFill(oval(292, 218, 10, 10), c.glow, reach: 12)
			let span = CGMutablePath()
			span.addRect(CGRect(x: -10, y: 300, width: 700, height: 62))
			for x in stride(from: CGFloat(-60), to: 640, by: 118) { span.addPath("M\(x) 362C\(x + 8) 306 \(x + 92) 306 \(x + 100) 362Z".cardPath) }
			p.fill(span, c.second, evenOdd: true)
			p.line("M-10 300H690", c.ink, 6)
			for x in stride(from: CGFloat(-60), to: 640, by: 118) { p.line("M\(x) 362C\(x + 8) 306 \(x + 92) 306 \(x + 100) 362", c.ink, 3) }
			p.at(392, 296) {
				let red: CardInk = p.isDark ? 0xc73a45 : 0xd8343a
				p.rect(-66, -84, 132, 76, red, corner: 9)
				p.engrave(box(-66, -84, 132, 76, 9), c.ink, gap: 6, 0.5, weight: { q in q.y > -24 ? 0.5 : 0.08 })
				for x in stride(from: CGFloat(-58), to: 50, by: 24) {
					p.rect(x, -76, 19, 20, c.second, corner: 2); p.glowFill(box(x, -76, 19, 20, 2), c.glow, reach: 6)
					if x < 30 { p.rect(x, -45, 19, 20, c.second, corner: 2); p.glowFill(box(x, -45, 19, 20, 2), c.glow, reach: 6) }
				}
				p.rect(40, -46, 20, 38, c.ink, corner: 2)
				p.line("M-66 -51H66", c.light, 3)
				p.line(box(-66, -84, 132, 76, 9), c.ink, 3)
				for x in [-38, 36] as [CGFloat] { p.disc(x, -8, 13, c.ink); p.disc(x, -8, 5.5, c.second) }
			}
		}
		p.ring(hub.x, hub.y, r, c.light, 34)
		p.ring(hub.x, hub.y, r + 17, c.ink, 2.4); p.ring(hub.x, hub.y, r - 17, c.ink, 2.4)
		let lattice = CGMutablePath()
		for i in 0..<150 {
			let a = CGFloat(i) / 150 * .pi - .pi / 2, b = a + .pi / 300
			lattice.addLines(between: [CGPoint(x: hub.x + (r - 15) * cos(a), y: hub.y + (r - 15) * sin(a)), CGPoint(x: hub.x + (r + 15) * cos(b), y: hub.y + (r + 15) * sin(b)), CGPoint(x: hub.x + (r - 15) * cos(b + .pi / 300), y: hub.y + (r - 15) * sin(b + .pi / 300))])
		}
		p.line(lattice, c.line, 2.2)
		p.glowLine(oval(hub.x, hub.y, r, r), c.glow, 2.4, dash: [1, 16])
		for (i, a) in ([-0.62, -0.42, -0.22, -0.02, 0.18] as [CGFloat]).enumerated() {
			let x = hub.x + (r + 50) * cos(a), y = hub.y + (r + 50) * sin(a), pearl = i == 2
			p.line("M\(hub.x + (r + 16) * cos(a)) \(hub.y + (r + 16) * sin(a))L\(x) \(y)", c.ink, 7)
			p.at(x, y) {
				p.fill(oval(0, 0, 40, 27), c.ink)
				p.fill(oval(0, 0, 36, 23), p.isDark && !pearl ? c.glow : c.second)
				if pearl { p.engraveBall(0, 0, 23, c.line, gap: 5, 0.4); p.glowFill(oval(0, 0, 36, 23), c.spark, reach: 34); p.glowFill(oval(-10, -8, 8, 4), 0xffffff, reach: 4) }
				else if p.isDark { p.line(oval(0, 0, 40, 27), c.glow, 14, 0.16) }
				if !pearl {
					for (k, px) in ([-19, -4, 12] as [CGFloat]).enumerated() where (k + i) % 3 != 1 {
						p.disc(px, -4, 5, c.main); p.fill("M\(px - 7) 15C\(px - 7) 0 \(px + 7) 0 \(px + 7) 15Z", k == 0 ? c.main : c.ink)
					}
				}
				p.line("M-30 12H30", c.ink, 3)
				p.line("M-14 -22V20M14 -22V20", c.ink, 1.8, 0.7)
			}
		}
	}

	/// The first fast train past the mountain, over flooded fields.
	static let morning = CardDesign("morning", "Watermelon", .transit, focus: (330, 270, 1.7), [
		CardColorway("Silver", ground: 0xe6eaea, shade: 0xd2dada, line: 0x93a5a8, ink: 0x1f2f33, light: 0xfdfefe, main: 0x38a35a, second: 0x6f8fa6, third: 0xef6a4c, glow: 0x9dff7a, spark: 0xff8a6d),
		CardColorway("Blossom", ground: 0xf9dfe2, shade: 0xf2c6cd, line: 0xc98796, ink: 0x3a2233, light: 0xfffafa, main: 0xd8567c, second: 0x9b83a8, third: 0xf08a5a, glow: 0xff9ad0, spark: 0xffe27a),
		CardColorway("Deep green", ground: 0x2f6a52, shade: 0x3a7c61, line: 0x86bda3, ink: 0x10291f, light: 0xf8fbf2, main: 0xf0c04c, second: 0x1f4d3d, third: 0xf07a52, glow: 0xffe27a, spark: 0xff9a7a)
	]) { p, c in
		p.paper(c.ground, lamp: 0.7)
		p.engrave(box(0, 0, 856, 240), c.line, gap: 9, 0.6, step: 14, weight: { q in 0.12 + max(0, 0.3 - q.y / 500) })
		p.disc(610, 118, 92, c.third)
		p.glowFill(oval(610, 118, 92, 92), c.spark, reach: 26)
		p.engraveBall(610, 118, 92, c.light, gap: 7, angle: 0, 0.4)
		if p.isDark {
			// Cut in half, the rising sun is a watermelon.
			p.ring(610, 118, 87, c.main.mixed(0.8, into: c.ink), 11); p.ring(610, 118, 79, c.light, 5)
			for (r, count, turn) in [(56, 11, 0.2), (31, 6, 0.5)] as [(CGFloat, Int, CGFloat)] {
				for n in 0..<count { let a = turn + CGFloat(n) / CGFloat(count) * 2 * .pi; p.at(610 + r * cos(a), 118 + r * sin(a), turn: a * 180 / .pi + 90) { p.fill("M0 -7C5 -1 5 5 0 6C-5 5 -5 -1 0 -7Z", c.ink) } }
			}
		}
		let peak = "M60 262C170 220 228 118 282 58C292 48 330 46 342 58C404 124 470 224 610 262Z"
		p.fill(peak, c.second)
		p.engrave(peak, c.ink, gap: 7, angle: 62, 0.55, step: 9, weight: { q in q.x > 312 ? 0.55 : 0.12 })
		let snow = "M282 58C292 48 330 46 342 58C360 78 378 98 392 116L372 108L360 130L338 106L322 138L304 108L284 128L272 104L238 118C252 98 268 74 282 58Z"
		p.fill(snow, c.light)
		p.engrave(snow, c.second, gap: 6, angle: 62, 0.8, weight: { q in q.x > 318 ? 0.45 : 0 })
		p.cloud(150, 196, 0.8, c.light, c.line, 0.95); p.cloud(756, 178, 0.9, c.light, c.line, 0.95)
		let field = box(-10, 258, 876, 300)
		p.fill(field, c.shade)
		p.engrave(field, c.main, gap: 10, 0.75, step: 12, weight: { q in 0.2 + 0.2 * sin(q.x / 90 + q.y / 16) })
		for x in stride(from: CGFloat(-500), to: 1400, by: 118) { p.line("M\(428 + (x - 428) * 0.34) 258L\(x) 560", c.ink, 2.4, 0.4) }
		for x in stride(from: CGFloat(30), to: 860, by: 132) { p.fill("M\(x - 7) 356H\(x + 7)L\(x + 9) 560H\(x - 9)Z", c.ink) }
		p.rect(-10, 338, 876, 20, c.light); p.engrave(box(-10, 338, 876, 20), c.ink, gap: 5, 0.6, step: 40, weight: { q in q.y > 348 ? 0.5 : 0.1 })
		p.line("M-10 338H866", c.ink, 3.4)
		p.line("M-10 184H866M-10 206H866", c.ink, 1.7, 0.7)
		for x in [96, 420, 744] as [CGFloat] { p.line("M\(x) 338V174M\(x) 184H\(x + 34)", c.ink, 4.5) }
		p.rect(96, 322, 790, 10, c.ink)
		for x in [150, 212, 470, 532, 676, 738] as [CGFloat] { p.disc(x, 329, 9, c.ink) }
		let body = "M54 330C40 330 40 316 56 306C112 268 178 238 268 232C300 230 330 230 360 230H880V330Z"
		p.fill(body, c.light)
		p.engrave(body, c.line, gap: 6, 0.8, step: 14, weight: { q in max(0, q.y - 296) / 36 + 0.05 })
		p.fill("M46 316C90 310 210 292 300 288H880V304H300C220 304 120 318 48 326Z", c.main)
		p.glowFill("M46 316C90 310 210 292 300 288H880V304H300C220 304 120 318 48 326Z", c.glow, reach: 12)
		p.fill("M176 262C206 246 236 240 262 238L254 262C226 264 200 268 176 274Z", c.ink)
		p.line(body, c.ink, 3.4)
		p.line("M86 312L122 294", c.ink, 6); p.glowLine("M86 312L122 294", 0xffffff, 6)
		p.rect(300, 244, 26, 70, c.light, corner: 8); p.line(box(300, 244, 26, 70, 8), c.ink, 2.4)
		for x in stride(from: CGFloat(352), to: 860, by: 44) where abs(x - 616) > 10 {
			p.rect(x, 246, 27, 22, p.isDark ? c.glow : c.ink, corner: 6); p.glowFill(box(x, 246, 27, 22, 6), 0xffe9a8, reach: 7)
		}
		p.line("M620 230V330M628 230V330", c.ink, 2.4)
		p.fill("M470 230L482 214H520L532 230Z", c.ink); p.line("M500 214L484 206H520", c.ink, 3)
		p.glowLine("M130 360C170 372 220 372 262 362M330 372C360 380 410 380 440 370M560 366C600 378 660 378 700 364", c.spark, 2.4)
		let bird = "M0 0C14 -14 26 -12 32 -2C40 -14 54 -14 66 -2C54 -6 42 -2 34 8C28 -2 14 -6 0 0Z"
		for (x, y, s) in [(448, 66, 0.8), (500, 44, 0.62), (512, 90, 0.52)] as [(CGFloat, CGFloat, CGFloat)] { p.at(x, y, scale: s) { p.fill(bird, c.ink); p.glowLine(bird, c.glow, 2.4) } }
	}

	/// A double-deck tram climbs a ribbon of color above the harbor.
	static let hill = CardDesign("hill", "Up the Peak", .transit, focus: (430, 190, 1.7), [
		CardColorway("Slate", ground: 0x4a4d54, shade: 0x565a62, line: 0x8b9099, ink: 0x1b1d22, light: 0xfbfaf4, main: 0x2f9b74, second: 0xf29a32, third: 0x3b8fd0, glow: 0xffe27a, spark: 0xff7fb0),
		CardColorway("Jade", ground: 0xbfe0cd, shade: 0xa8d3bb, line: 0x6aa78a, ink: 0x15352c, light: 0xfdfff6, main: 0xc7443e, second: 0xf2a03c, third: 0x2f8a7a, glow: 0xffd66b, spark: 0x7dfcff),
		CardColorway("Harbor dusk", ground: 0xf3b79a, shade: 0xeea283, line: 0xc36c58, ink: 0x371f35, light: 0xfff8ea, main: 0x7a3f86, second: 0xf6cf5f, third: 0xd4545a, glow: 0xfff08a, spark: 0x9dffe0)
	]) { p, c in
		p.paper(c.ground, lamp: 0.45)
		p.disc(168, 112, 62, c.light, 0.95)
		p.engraveBall(168, 112, 62, c.line, gap: 6, 0.7)
		p.glowFill(oval(168, 112, 62, 62), c.glow, reach: 26)
		p.engrave(box(0, 0, 856, 540), c.line, gap: 11, angle: -14, 0.55, step: 14, bend: { q in 10 * sin(q.x / 120) }, weight: { q in 0.12 + 0.1 * sin(q.x / 70 + q.y / 40) })
		let ridge = land { x in 330 - 0.22 * x - 26 * sin(x / 96) - 12 * sin(x / 37) }
		p.fill(ridge, c.shade)
		p.engrave(ridge, c.ink, gap: 9, angle: 40, 0.4, step: 14, weight: { q in 0.35 + 0.2 * sin(q.x / 60) })
		for (i, b) in ([(20, 236, 30), (56, 206, 34), (98, 228, 28), (556, 74, 34), (596, 34, 40), (642, 88, 32), (684, 20, 38), (730, 62, 44), (782, 6, 38), (826, 50, 40)] as [(CGFloat, CGFloat, CGFloat)]).enumerated() {
			p.tower(b.0, b.1, b.2, to: 400, c.ink, c.light, columns: 3, rows: Int((400 - b.1) / 17), glow: i % 3 == 0 ? c.spark : c.glow, seed: UInt64(70 + i), paneOpacity: 0.5)
		}
		func ribbon(_ shift: CGFloat, _ ink: CardInk) {
			let path = "M-30 \(432 + shift)C130 \(430 + shift) 250 \(372 + shift) 420 \(300 + shift)S700 \(156 + shift) 890 \(120 + shift)"
			p.line(path, ink, 25, round: false)
			p.line(outline(path.cardPath, 13), c.light, 1.5, 0.5)
			p.glowLine(path, ink.mixed(0.6, into: 0xffffff), 3)
		}
		p.fill("M-30 480C130 478 250 420 420 348S700 204 890 168V560H-30Z", c.ink)
		p.engrave("M-30 480C130 478 250 420 420 348S700 204 890 168V560H-30Z", c.line, gap: 10, angle: -23, 0.5, step: 14, weight: { _ in 0.16 })
		ribbon(0, c.second); ribbon(26, c.main); ribbon(52, c.third)
		p.at(412, 290, turn: -23.5) {
			for x in [-70, -34, 34, 70] as [CGFloat] { p.disc(x, -4, 12, c.ink); p.disc(x, -4, 5, c.light) }
			let car = box(-112, -152, 224, 142, 16)
			p.fill(car, c.main)
			p.engrave(car, c.ink, gap: 6, 0.6, step: 40, weight: { q in q.y > -34 ? 0.55 : (q.y > -94 && q.y < -78 ? 0.4 : 0.04) })
			p.rect(-112, -86, 224, 8, c.light); p.rect(-112, -22, 224, 6, c.second)
			p.line(car, c.ink, 4)
			p.rect(-104, -160, 208, 11, c.ink, corner: 5)
			for (row, y) in ([-140, -72] as [CGFloat]).enumerated() {
				for i in 0..<5 {
					let x = -98 + CGFloat(i) * 40
					if row == 1, i == 4 { p.rect(x, y, 32, 60, c.ink, corner: 4); continue }
					p.rect(x, y, 32, 42, c.light, corner: 5)
					p.glowFill(box(x, y, 32, 42, 5), c.glow, reach: 9)
					if (i + row * 2) % 3 == 0 {
						p.disc(x + 16, y + 22, 7, c.ink)
						p.fill("M\(x + 5) \(y + 42)C\(x + 5) \(y + 30) \(x + 27) \(y + 30) \(x + 27) \(y + 42)Z", i == 0 ? c.third : c.second)
					}
				}
			}
			p.disc(112, -44, 9, c.light); p.glowFill(oval(112, -44, 9, 9), c.glow, reach: 28)
			p.line("M-20 -160L30 -196", c.ink, 4)
		}
		let wire = "M-30 268C130 258 250 200 430 124S700 -16 890 -60"
		p.line(wire, c.ink, 2.4, 0.9)
		p.glowLine(wire, c.spark, 1.8, dash: [1, 22])
		p.at(214, 350, scale: 0.9) {
			p.glowLine("M-70 0H70L52 22H-48ZM0 0V-74M-40 -8C-50 -30 -44 -56 -8 -72V-8ZM10 -8V-60C36 -52 48 -30 46 -8Z", c.spark, 3)
		}
	}

	/// Under the great coffered ceiling, with the platform lights coming up.
	static let vault = CardDesign("vault", "Waffle ceiling", .transit, focus: (330, 232, 1.6), [
		CardColorway("Concrete", ground: 0xcfc6b4, shade: 0xb7ac97, line: 0x857a66, ink: 0x2c2622, light: 0xfaf6ea, main: 0x8c5a35, second: 0xd9d1c0, third: 0xb5482f, glow: 0xffd66b, spark: 0xff8a5a),
		CardColorway("Gold leaf", ground: 0xe6bd5c, shade: 0xd4a540, line: 0x96701f, ink: 0x33230f, light: 0xfff8e0, main: 0x2f5e8a, second: 0xf1d489, third: 0xa83a35, glow: 0xffe98a, spark: 0x7dd8ff),
		CardColorway("Blueprint", ground: 0x3d6ea3, shade: 0x325c8c, line: 0xa3c4e4, ink: 0x0f2340, light: 0xf5faff, main: 0xe8eef4, second: 0x5587bd, third: 0xe06a4a, glow: 0x8af0ff, spark: 0xffc36d)
	]) { p, c in
		let eye = CGPoint(x: 470, y: 236)
		p.paper(c.shade)
		p.raise(22) {
			let radii: [CGFloat] = [74, 100, 136, 184, 248, 334, 450, 606, 816], wedges = 11
			for ring in 0..<radii.count - 1 {
				for i in 0..<wedges {
					let a0 = CGFloat.pi + CGFloat(i) / CGFloat(wedges) * .pi, a1 = a0 + .pi / CGFloat(wedges)
					let near = radii[ring + 1], far = radii[ring], band = near - far
					let pad = (a1 - a0) * 0.1
					func at(_ r: CGFloat, _ a: CGFloat) -> CGPoint { CGPoint(x: eye.x + r * cos(a), y: eye.y + r * sin(a)) }
					func cell(_ inset: CGFloat) -> CGPath {
						let path = CGMutablePath(), b = band * 0.1 * inset, q = pad * inset
						path.addArc(center: eye, radius: far + b, startAngle: a0 + q, endAngle: a1 - q, clockwise: false)
						path.addArc(center: eye, radius: near - b, startAngle: a1 - q, endAngle: a0 + q, clockwise: true)
						path.closeSubpath()
						return path
					}
					let mid = (a0 + a1) / 2, lit = max(0, -sin(mid))
					p.fill(cell(0.75), c.ground)
					p.fill(cell(1.9), c.line.mixed(0.55 - 0.3 * lit, into: c.ground))
					p.fill(cell(3.2), c.second)
					p.engrave(cell(3.2), c.line, gap: max(3.4, band / 14), angle: mid * 180 / .pi + 90, 0.85, step: max(6, band / 8), weight: { q in 0.62 - 0.5 * (hypot(q.x - eye.x, q.y - eye.y) - far) / band })
					if p.isDark, ring >= 1 { p.glowLine("M\(at(far + band * 0.3, a0 + pad * 3.2).x) \(at(far + band * 0.3, a0 + pad * 3.2).y)L\(at(far + band * 0.3, a1 - pad * 3.2).x) \(at(far + band * 0.3, a1 - pad * 3.2).y)", ring % 2 == 0 ? c.glow : c.spark, 1 + band / 70) }
				}
			}
			/// Everything on the ground runs to one point. `s` is how near it is: 1 at the train's face.
			func near(_ x: CGFloat, _ y: CGFloat, _ s: CGFloat) -> CGPoint { CGPoint(x: eye.x + (x - eye.x) * s, y: eye.y + (y - eye.y) * s) }
			func strip(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ from: CGFloat, _ to: CGFloat) -> CGPath {
				poly([near(x0, y0, from), near(x0, y0, to), near(x1, y1, to), near(x1, y1, from)])
			}
			let deep: CGFloat = 0.2, here: CGFloat = 6, low: CGFloat = 356, edge: CGFloat = 292
			p.fill("M396 236A74 74 0 0 1 544 236Z", c.ink)
			p.disc(470, 214, 13, c.light); p.glowFill(oval(470, 214, 13, 13), c.glow, reach: 34)
			p.rect(-10, 236, 876, 340, c.ink)
			p.fill(strip(150, low, 790, low, 0, here), c.ink.mixed(0.82, into: c.line))
			for k in 0..<13 {
				let s = 0.3 * pow(1.22, CGFloat(k))
				for x in [190, 580] as [CGFloat] { p.fill(strip(x, low, x + 170, low, s, s * 1.07), c.ink) }
			}
			for x in [210, 340, 600, 730] as [CGFloat] { p.fill(strip(x - 5, low, x + 5, low, 0.05, here), c.light.mixed(0.8, into: c.line)); p.glowLine("M\(near(x, low, 0.3).x) \(near(x, low, 0.3).y)L\(near(x, low, 2).x) \(near(x, low, 2).y)", c.spark, 1.6) }
			for s in [-1, 1] as [CGFloat] {
				let x = 470 + s * 320, out = 470 + s * 1500
				p.fill(strip(x, edge, x, low, 0, here), c.shade.mixed(0.6, into: c.ink))
				p.fill(strip(x, edge, out, edge, 0, here), c.main)
				for k in 0..<9 { let r = 0.42 * pow(1.3, CGFloat(k)); p.line("M\(near(x, edge, r).x) \(near(x, edge, r).y)L\(near(out, edge, r).x) \(near(out, edge, r).y)", c.ink, 2.2, 0.5) }
				for k in 1..<7 { let far = x + s * CGFloat(k) * 90; p.line("M\(near(far, edge, 0.1).x) \(near(far, edge, 0.1).y)L\(near(far, edge, here).x) \(near(far, edge, here).y)", c.ink, 2.2, 0.5) }
				p.fill(strip(x, edge, x + s * 34, edge, 0, here), c.second)
				for k in 0..<8 {
					let r = 0.4 * pow(1.26, CGFloat(k)), q = near(x + s * 17, edge, r)
					p.fill(oval(q.x, q.y, 9 * r, 3.2 * r), c.light); p.glowFill(oval(q.x, q.y, 9 * r, 3.2 * r), c.spark, reach: 14 * r)
				}
			}
			// The train: one side running back to the point, and its face square to us, wheels on both rails.
			let roof: CGFloat = 128, floor: CGFloat = 322, l: CGFloat = 184, r: CGFloat = 366
			for x in [210, 340] as [CGFloat] { p.fill("M\(x - 11) \(floor - 4)H\(x + 11)V\(low - 6)Q\(x + 11) \(low) \(x + 5) \(low)H\(x - 5)Q\(x - 11) \(low) \(x - 11) \(low - 6)Z", c.ink); p.rect(x - 11, low - 9, 22, 4, c.line) }
			p.rect(l + 14, floor - 4, r - l - 28, 16, c.ink)
			p.fill(strip(r, floor - 2, r, low - 8, deep, 1), c.ink)
			let flank = strip(r, roof + 10, r, floor, deep, 1)
			p.fill(flank, c.second)
			p.fill(strip(r, 218, r, 262, deep, 1), c.main); p.fill(strip(r, 272, r, 280, deep, 1), c.third)
			p.engrave(flank, c.ink, gap: 6, angle: 90, 0.55, weight: { q in max(0, (q.x - 366) / 90) * 0.7 })
			for (a, b, door) in [(0.97, 0.91, false), (0.885, 0.815, true), (0.79, 0.735, false), (0.71, 0.665, false), (0.645, 0.6, true), (0.58, 0.545, false), (0.525, 0.495, false), (0.48, 0.45, true), (0.435, 0.41, false), (0.395, 0.375, false), (0.36, 0.34, true), (0.325, 0.3, false)] as [(CGFloat, CGFloat, Bool)] {
				if door { p.fill(strip(r, 150, r, floor - 4, b, a), c.light); p.line(strip(r, 150, r, floor - 4, b, a), c.ink, 2.2 * a) }
				let glass = door ? strip(r, 162, r, 226, b + 0.012 * a, a - 0.012 * a) : strip(r, 160, r, 208, b, a)
				p.fill(glass, c.ink); p.glowFill(glass, c.glow, reach: 9 * a)
			}
			let face = "M\(l) \(floor)V\(roof + 26)C\(l) \(roof + 6) \(l + 12) \(roof) \(l + 34) \(roof)H\(r - 34)C\(r - 12) \(roof) \(r) \(roof + 6) \(r) \(roof + 26)V\(floor)Z"
			p.fill(face, c.light)
			p.clip(face) {
				p.engrave(face, c.line, gap: 7, 0.8, weight: { q in 0.1 + max(0, (q.x - 300) / 220) })
				p.rect(l, 226, r - l, 40, c.main); p.rect(l, 272, r - l, 9, c.third)
				let screen = "M\(l + 12) 218V164C\(l + 12) 154 \(l + 20) 150 \(l + 34) 150H\(r - 34)C\(r - 20) 150 \(r - 12) 154 \(r - 12) 164V218Z"
				p.fill(screen, c.ink)
				for g in [box(l + 20, 158, 42, 52, 5), box(r - 62, 158, 42, 52, 5), box(l + 72, 158, 38, 52, 4)] { p.fill(g, c.ink.mixed(0.7, into: c.line)); p.glowFill(g, c.glow, reach: 10) }
				p.line(box(l + 67, 150, 48, 170, 4), c.ink, 3)
				p.fill("M\(l + 24) 210C\(l + 24) 196 \(l + 32) 192 \(l + 41) 192S\(l + 58) 196 \(l + 58) 210Z", c.main); p.disc(l + 41, 182, 8, c.ink); p.rect(l + 31, 174, 20, 4, c.third); p.fill("M\(l + 33) 175C\(l + 33) 166 \(l + 49) 166 \(l + 49) 175Z", c.third)
			}
			p.rect(l + 50, 134, 82, 13, c.ink, corner: 3); p.line("M\(l + 58) 140.5H\(l + 124)", c.light, 6, dash: [6, 4], round: false); p.glowLine("M\(l + 58) 140.5H\(l + 124)", c.glow, 6, dash: [6, 4])
			p.line(face, c.ink, 4)
			for x in [l + 22, l + 44, r - 44, r - 22] { p.disc(x, 300, 8.5, c.ink); p.disc(x, 300, 6, c.light); p.glowFill(oval(x, 300, 6, 6), c.glow, reach: 22) }
			for (x, y, s, bag) in [(772, 277, 1.02, false), (836, 291, 1.4, true), (84, 291, 1.4, false)] as [(CGFloat, CGFloat, CGFloat, Bool)] {
				p.at(x, y, scale: s) {
					p.disc(0, -66, 7.5, c.ink)
					p.fill("M-12 -18V-46C-12 -60 12 -60 12 -46V-18L8 0H-8Z", c.ink)
					if bag { p.fill("M-11 -40L-24 -30V-14H-14Z", c.third) } else { p.fill("M-10 -70C-10 -82 10 -82 10 -70Z", c.third) }
				}
			}
		}
	}

	/// The last bus, in the rain. The rain is every color the street lights are.
	static let nightBus = CardDesign("night-bus", "Liquid sunshine", .transit, focus: (400, 220, 1.6), [
		CardColorway("Wet street", ground: 0x1b1f2a, shade: 0x262c3a, line: 0x53607a, ink: 0x0b0e15, light: 0xf8f5ea, main: 0x2f7fb8, second: 0xf08a3c, third: 0xf6d060, glow: 0xffe27a, spark: 0x5df0ff),
		CardColorway("Umbrella", ground: 0xf4e3c3, shade: 0xecd3a6, line: 0xc7a56a, ink: 0x2b2733, light: 0xfffaf0, main: 0xd4503f, second: 0x2f8a8c, third: 0xf0b03e, glow: 0xffd66b, spark: 0x9dffd0),
		CardColorway("Evergreen", ground: 0x1f4a44, shade: 0x285a52, line: 0x6a9f92, ink: 0x0c211e, light: 0xf9faee, main: 0xe9b949, second: 0xe2694c, third: 0x9fd6c0, glow: 0xfff08a, spark: 0xff9ad0)
	]) { p, c in
		p.paper(c.ground)
		p.raise(16) {
			for (i, b) in ([(-10, 60, 96), (96, 118, 74), (180, 34, 88), (284, 96, 70), (590, 50, 84), (684, 104, 70), (764, 20, 104)] as [(CGFloat, CGFloat, CGFloat)]).enumerated() {
				p.tower(b.0, b.1, b.2, to: 330, c.shade, c.third, columns: Int(b.2 / 18), rows: Int((330 - b.1) / 25), glow: i % 2 == 0 ? c.glow : c.second, seed: UInt64(90 + i), paneOpacity: 0.32)
			}
			p.fill(box(-10, 326, 876, 260), c.ink)
			p.engrave(box(-10, 326, 876, 260), c.line, gap: 8, 0.7, step: 12, weight: { q in max(0, 0.35 * sin(q.x / 44 + q.y / 9) + 0.08) })
			var dice = CardDice(77)
			let inks = [c.main, c.second, c.third, c.light, c.spark]
			func rain(_ count: Int, _ width: CGFloat, _ opacity: CGFloat, clear: Bool) {
				for i in 0..<count {
					let x = dice.roll(-40, 880), y = dice.roll(-20, 330), length = dice.roll(26, 92)
					guard !clear || !(x > 150 && x < 650 && y > 90) else { continue }
					let drop = "M\(x) \(y)L\(x - length * 0.42) \(y + length)"
					if p.isDark { p.glowLine(drop, inks[i % 5], width * 0.7) } else { p.line(drop, inks[i % 4], width, opacity) }
				}
			}
			rain(60, 7, 0.9, clear: true)
			p.at(414, 336) {
				p.fade(0.5) { p.rect(-222, -6, 460, 20, c.ink, corner: 10) }
				let body = "M-224 0V-150C-224 -174 -212 -186 -188 -186H196C218 -186 228 -174 230 -154L236 -60V0Z"
				p.fill(body, c.main)
				p.fill("M-224 -52H236V0H-224Z", c.light)
				p.engrave(body, c.ink, gap: 7, 0.55, step: 40, weight: { q in q.y > -40 ? 0.35 + (q.y + 40) / 90 : (q.y < -170 ? 0.4 : 0.04) })
				p.fill("M-224 -64C-120 -64 -60 -40 20 -40H236V-52H40C-40 -52 -110 -78 -224 -78Z", c.second)
				p.line(body, c.ink, 4.5)
				for i in 0..<6 {
					let x = -208 + CGFloat(i) * 57
					if i == 2 { p.rect(x, -148, 46, 142, c.third, corner: 5); p.glowFill(box(x, -148, 46, 142, 5), c.glow, reach: 8); p.line(box(x, -148, 46, 142, 5), c.ink, 3); p.line("M\(x + 23) -148V-6", c.ink, 3); continue }
					p.rect(x, -148, 48, 60, c.third, corner: 6)
					p.glowFill(box(x, -148, 48, 60, 6), c.glow, reach: 12)
					if i != 4 {
						p.fill("M\(x + 8) -88C\(x + 8) -108 \(x + 40) -108 \(x + 40) -88Z", i == 1 ? c.second : c.ink)
						p.disc(x + 24, -116, 10, c.ink)
						if i == 3 { p.line("M\(x + 13) -116A11 11 0 0 1 \(x + 35) -116", c.second, 4); p.disc(x + 13, -114, 5, c.second); p.disc(x + 35, -114, 5, c.second) }
						if i == 0 { p.disc(x + 24, -129, 5, c.ink) }
					} else { p.fill("M\(x + 8) -88V-104C\(x + 8) -116 \(x + 30) -122 \(x + 34) -112L\(x + 42) -106L\(x + 34) -100V-88ZM\(x + 14) -112L\(x + 10) -98L\(x + 20) -106Z", c.ink) }
				}
				p.fill("M142 -148H206C212 -148 214 -144 215 -140L222 -76H142Z", c.third)
				p.glowFill("M142 -148H206C212 -148 214 -144 215 -140L222 -76H142Z", c.glow, reach: 12)
				p.fill("M150 -76C150 -104 188 -104 188 -76Z", c.ink); p.disc(170, -112, 11, c.ink); p.fill("M157 -114C157 -130 183 -130 184 -116L196 -112H157Z", c.second)
				p.rect(96, -178, 110, 22, c.ink, corner: 5)
				p.line("M108 -167H194", c.third, 7, dash: [9, 5], round: false); p.glowLine("M108 -167H194", c.spark, 6)
				for x in [-138, 138] as [CGFloat] { p.disc(x, -2, 32, c.ink); p.disc(x, -2, 18, c.light); p.engraveBall(x, -2, 18, c.line, gap: 5, 0.8); p.disc(x, -2, 6, c.ink) }
				p.disc(228, -30, 9, c.third)
				if p.isDark { p.fill("M232 -34L470 -66V44L232 -22Z", c.glow, 0.12); p.fill("M232 -32L470 -40V26L232 -24Z", c.glow, 0.14) }
				p.glowFill(oval(228, -30, 9, 9), c.glow, reach: 24)
			}
			for i in 0..<7 {
				let x = 226 + CGFloat(i) * 62
				for k in 0..<4 {
					let half = 20 - CGFloat(k) * 4
					p.line("M\(x - half + CGFloat(k % 2) * 6) \(352 + CGFloat(k) * 11)h\(half * 2)", c.third, 4, p.isDark ? 0.8 : 0.6)
				}
			}
			rain(24, 5, 0.75, clear: false)
		}
	}
}
