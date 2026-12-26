import CoreGraphics

enum ShoppingCards {
	static let all = [tailor, scent, armchair, parcel]

	/// One good button on tweed, half sewn on.
	static let tailor = CardDesign("tailor", "Clothes", .shopping, focus: (380, 194, 1.7), [
		CardColorway("Navy tweed", ground: 0x2c3c5c, shade: 0x35486c, line: 0x7a92bd, ink: 0x101a2e, light: 0xf8f2e2, main: 0xd9a35a, second: 0xd4503f, third: 0xf3dcae, glow: 0xffd66b, spark: 0xff7a8a),
		CardColorway("Oatmeal", ground: 0xe3d5ba, shade: 0xd5c4a3, line: 0x9c875f, ink: 0x30261f, light: 0xfffbf0, main: 0x4a7a72, second: 0xc9563f, third: 0xbfe0d2, glow: 0x8affd8, spark: 0xffb35a),
		CardColorway("Heather", ground: 0x8c6f8f, shade: 0x7d6181, line: 0xc6aac6, ink: 0x2a1830, light: 0xfdf5f3, main: 0xf0e2cf, second: 0xf0b24a, third: 0xffffff, glow: 0xffc0f0, spark: 0xffe27a)
	]) { p, c in
		p.paper(c.ground)
		let teeth = CGMutablePath()
		for column in 0..<20 {
			for row in -2..<28 {
				let x = CGFloat(column) * 46 - 20, y = CGFloat(row) * 22
				for k in 0..<2 { let o = CGFloat(k) * 11; teeth.move(to: CGPoint(x: x, y: y + o)); teeth.addLine(to: CGPoint(x: x + 23, y: y + o + 23)); teeth.addLine(to: CGPoint(x: x + 46, y: y + o)) }
			}
		}
		p.line(teeth, c.shade, 6.5); p.line(teeth, c.line, 1.7, 0.6)
		let x: CGFloat = 380, y: CGFloat = 194
		p.fade(0.4) { p.disc(x + 12, y + 18, 158, c.ink) }
		p.disc(x, y, 158, c.main)
		p.engrave(oval(x, y, 158, 158), c.ink, gap: 6, angle: 30, 0.7, step: 7, bend: { q in 14 * sin(q.x / 60 + q.y / 90) }, weight: { q in 0.12 + max(0, (q.x - x) + (q.y - y)) / 420 })
		p.ring(x, y, 158, c.ink, 4); p.ring(x, y, 128, c.ink, 3); p.ring(x, y, 122, c.third, 5, 0.85); p.ring(x, y, 143, c.third, 2, 0.6)
		p.glowLine(oval(x, y, 122, 122), c.glow, 3)
		p.disc(x, y, 116, c.main.mixed(0.86, into: c.ink))
		p.engrave(oval(x, y, 116, 116), c.third, gap: 7, angle: 30, 0.6, step: 7, weight: { q in max(0, 0.5 - hypot(q.x - x + 50, q.y - y + 50) / 180) })
		for s in [-1, 1] as [CGFloat] { for t in [-1, 1] as [CGFloat] { p.disc(x + s * 36, y + t * 36, 17, c.ink); p.ring(x + s * 36, y + t * 36, 19, c.third, 2, 0.7) } }
		let stitch = CGMutablePath()
		for i in -2...2 { let o = CGFloat(i) * 4.4; stitch.addPath("M\(x - 36 + o) \(y - 36 - o)L\(x + 36 + o) \(y + 36 - o)".cardPath) }
		p.line(stitch, c.ink, 6.4); p.line(stitch, c.second, 4.4); p.line(stitch, c.light, 1, 0.6)
		p.glowLine(stitch, c.spark, 2.2)
		let thread = "M\(x + 36) \(y - 36)C470 60 560 30 610 92C660 154 560 210 590 268C612 312 690 300 742 214"
		p.fade(0.35) { p.at(7, 12) { p.line(thread, c.ink, 7) } }
		p.line(thread, c.ink, 8.4); p.line(thread, c.second, 5.6); p.line(thread, c.light, 1.8, 0.7, dash: [5, 6])
		p.glowLine(thread, c.spark, 4)
		p.at(742, 214, turn: 118) {
			let needle = "M0 -9C-22 -9 -26 9 0 9C60 8 170 3 236 0C170 -3 60 -8 0 -9ZM-10 -2.6H22V2.6H-10Z"
			p.fade(0.35) { p.at(4, -16) { p.fill(needle, c.ink) } }
			p.fill(needle, c.light, 1, evenOdd: true); p.engrave("M0 0H236L0 9C-14 9 -16 4 -16 0Z", c.line, gap: 3.6, 0.8, step: 14, weight: { _ in 0.6 }); p.line(needle, c.ink, 2.6)
		}
	}

	/// A round bottle. The flower it smells of is inside.
	static let scent = CardDesign("scent", "Beauty", .shopping, focus: (428, 220, 1.7), [
		CardColorway("Blush", ground: 0xf4d3d0, shade: 0xecc1be, line: 0xc98a8c, ink: 0x3d1d30, light: 0xfffaf7, main: 0xe08a96, second: 0xb8455f, third: 0xf3cd8c, glow: 0xff9ac8, spark: 0xffe27a),
		CardColorway("Vetiver", ground: 0xbcd3b4, shade: 0xa9c5a2, line: 0x6d9470, ink: 0x1b3226, light: 0xfcfef6, main: 0xe9d58a, second: 0x4c8a63, third: 0xf4e7b8, glow: 0xd8ff7a, spark: 0xffb35a),
		CardColorway("Iris", ground: 0x443a78, shade: 0x514789, line: 0x9a8fd6, ink: 0x18123a, light: 0xfaf7ff, main: 0x8fa9ec, second: 0xd6b4f2, third: 0xf0c878, glow: 0xc99aff, spark: 0x7dfcff)
	]) { p, c in
		p.paper(c.ground)
		for i in 0..<9 { p.lace(-20, 30 + CGFloat(i) * 62, length: 900, swing: 24, period: 124, strands: 4, c.line, 1.5, 0.45) }
		let x: CGFloat = 428, y: CGFloat = 234
		p.disc(x, y - 12, 226, c.shade); p.ring(x, y - 12, 226, c.line, 2.4); p.rosette(x, y - 12, radius: 204, swing: 18, petals: 48, turns: 3, c.line, 1.3, 0.8)
		p.fade(0.28) { p.fill(oval(x + 14, y + 128, 150, 16), c.ink) }
		p.disc(x, y, 138, c.light); if p.isDark { p.disc(x, y, 138, c.ground); p.disc(x, y, 138, c.main, 0.24) }
		p.clip(oval(x, y, 126, 126)) {
			p.fill(graph(from: 290, to: 570, step: 6) { yy in y - 34 + 7 * sin(yy / 26) }.mutableCopy().map { m -> CGPath in m.addLine(to: CGPoint(x: 570, y: 380)); m.addLine(to: CGPoint(x: 290, y: 380)); m.closeSubpath(); return m }!, c.main, p.isDark ? 0.6 : 0.75)
			p.engrave(box(290, y - 40, 280, 180), c.second, gap: 7, 0.6, step: 7, bend: { q in 7 * sin(q.x / 26) }, weight: { q in 0.12 + max(0, q.y - y) / 260 })
		}
		p.at(x, y + 22) {
			for layer in 0..<3 {
				let r = [86, 60, 36][layer] as CGFloat, n = [8, 7, 5][layer]
				for i in 0..<n {
					p.at(0, 0, turn: CGFloat(i) / CGFloat(n) * 360 + CGFloat(layer) * 23) {
						let petal = "M0 0C\(r * 0.34) \(-r * 0.28) \(r * 0.42) \(-r * 0.8) 0 \(-r)C\(-r * 0.42) \(-r * 0.8) \(-r * 0.34) \(-r * 0.28) 0 0Z"
						p.fill(petal, layer == 1 ? c.light : c.second.mixed(layer == 0 ? 0.75 : 1, into: c.light))
						p.engrave(petal, layer == 1 ? c.second : c.ink, gap: 5, angle: 90, 0.6, step: 6, weight: { q in 0.12 + max(0, q.y + r * 0.6) / (r * 1.5) })
						p.line(petal, c.ink, 2.2); p.glowLine(petal, layer == 1 ? c.spark : c.glow, 1.7)
					}
				}
			}
			p.disc(0, 0, 11, c.third); p.glowFill(oval(0, 0, 11, 11), c.spark, reach: 20)
		}
		p.ring(x, y, 138, c.ink, 4.4); p.ring(x, y, 126, c.ink, 2, 0.7)
		p.line("M\(x - 112) \(y - 40)A118 118 0 0 1 \(x - 58) \(y - 102)", c.light, 8, 0.95); p.line("M\(x - 118) \(y - 16)A118 118 0 0 1 \(x - 117) \(y - 24)", c.light, 8, 0.95)
		p.rect(x - 34, 78, 68, 26, c.third, corner: 3); p.engrave(box(x - 34, 78, 68, 26, 3), c.ink, gap: 5, angle: 90, 0.6, weight: { q in 0.15 + max(0, q.x - x) / 50 }); p.line(box(x - 34, 78, 68, 26, 3), c.ink, 3.4)
		p.rect(x - 46, 12, 92, 68, c.third, corner: 12); p.engrave(box(x - 46, 12, 92, 68, 12), c.ink, gap: 7, angle: 90, 0.7, weight: { q in 0.12 + max(0, q.x - x + 8) / 80 }); p.line(box(x - 46, 12, 92, 68, 12), c.ink, 4); p.line("M\(x - 30) 24V66", c.light, 5, 0.9)
		var dice = CardDice(15)
		for i in 0..<16 {
			let a = dice.roll(0, 6.28), r = dice.roll(250, 400), px = x + r * cos(a), py = y - 20 + r * 0.6 * sin(a)
			guard abs(px - x) > 170 else { continue }
			p.at(px, py, turn: dice.roll(0, 360)) { p.fill("M0 0C10 -8 12 -24 0 -30C-12 -24 -10 -8 0 0Z", i % 3 == 0 ? c.second : c.main); p.line("M0 0V-24", c.ink, 1.4, 0.5); p.glowLine("M0 0C10 -8 12 -24 0 -30C-12 -24 -10 -8 0 0Z", i % 2 == 0 ? c.glow : c.spark, 1.8) }
		}
	}

	/// The good chair, the lamp and the book you meant to finish.
	static let armchair = CardDesign("armchair", "Home", .shopping, focus: (400, 220, 1.6), [
		CardColorway("Teal room", ground: 0x2f6f70, shade: 0x398081, line: 0x7fc0b9, ink: 0x102b30, light: 0xfdf8ea, main: 0xe0963c, second: 0xc4533c, third: 0xf6dc9a, glow: 0xffe27a, spark: 0x8affe0),
		CardColorway("Plaster", ground: 0xf2ddc9, shade: 0xe9cdb3, line: 0xc89d7c, ink: 0x33252b, light: 0xfffaf2, main: 0x4f7d6b, second: 0xd06a48, third: 0xf6cf78, glow: 0xffd66b, spark: 0x9dffb0),
		CardColorway("Attic blue", ground: 0xb9d0e2, shade: 0xa5c1d8, line: 0x6b92b3, ink: 0x1b2c44, light: 0xfcfdfd, main: 0xb5495a, second: 0x3b6c9e, third: 0xf5d88a, glow: 0xffe08a, spark: 0xff9ac0)
	]) { p, c in
		p.paper(c.ground, lamp: 0.7)
		let motif = CGMutablePath(), dots = CGMutablePath()
		for row in 0..<5 { for i in 0..<12 { let mx = CGFloat(i) * 78 + (row % 2 == 0 ? 0 : 39), my = CGFloat(row) * 68 + 10
			motif.addPath("M\(mx) \(my + 24)C\(mx - 26) \(my + 6) \(mx - 18) \(my - 20) \(mx) \(my - 26)C\(mx + 18) \(my - 20) \(mx + 26) \(my + 6) \(mx) \(my + 24)M\(mx) \(my + 24)V\(my - 8)M\(mx) \(my + 8)L\(mx - 9) \(my - 2)M\(mx) \(my + 8)L\(mx + 9) \(my - 2)".cardPath); dots.addEllipse(in: CGRect(x: mx + 36, y: my - 3, width: 6, height: 6)) } }
		p.line(motif, c.line, 2.4, 0.6); p.fill(dots, c.line, 0.6)
		p.glowLine(motif, c.spark, 0.7)
		let floor = box(-10, 326, 876, 240)
		p.fill(floor, c.ink.mixed(0.72, into: c.second))
		p.engrave(floor, c.ink, gap: 9, 0.8, step: 14, bend: { q in 3 * sin(q.x / 60 + q.y / 9) }, weight: { q in 0.2 + 0.14 * sin(q.x / 80 + q.y / 14) })
		p.rect(-10, 316, 876, 12, c.light); p.line("M-10 316H866M-10 328H866", c.ink, 2.4)
		p.fill(oval(410, 366, 300, 26), c.second); p.line(oval(410, 366, 284, 21), c.third, 4, dash: [9, 8], round: false); p.line(oval(410, 366, 262, 17), c.light, 2.4)
		p.at(134, 0) {
			p.rect(-62, 62, 124, 152, c.light, corner: 3); p.line(box(-62, 62, 124, 152, 3), c.ink, 4); p.rect(-48, 76, 96, 124, c.third)
			p.clip(box(-48, 76, 96, 124)) { p.disc(12, 118, 22, c.second); p.fill("M-50 200V168C-20 146 0 156 20 166S44 160 50 154V200Z", c.main); p.fill("M-50 200V184C-20 172 20 184 50 176V200Z", c.ink); p.glowFill(oval(12, 118, 22, 22), c.glow, reach: 18) }
			p.line(box(-48, 76, 96, 124), c.ink, 2.4)
		}
		p.at(400, 0) {
			for s in [-1, 1] as [CGFloat] { p.fill("M\(s * 96) 330L\(s * 112) 368H\(s * 100)L\(s * 80) 330Z", c.ink) }
			let back = "M-104 300V130C-104 70 -60 46 0 46S104 70 104 130V300Z"
			p.fill(back, c.main); p.engrave(back, c.ink, gap: 7, angle: 90, 0.55, weight: { q in 0.1 + abs(q.x) / 260 }); p.line(back, c.ink, 4)
			for (bx, by) in [(-52, 108), (0, 100), (52, 108), (-26, 152), (26, 152), (-52, 196), (0, 196), (52, 196)] as [(CGFloat, CGFloat)] { for t in [-1, 1] as [CGFloat] { p.line("M\(bx) \(by)Q\(bx + t * 14) \(by + 16) \(bx + t * 26) \(by + 44)", c.ink, 2.2, 0.55) }; p.disc(bx, by, 5, c.third); p.disc(bx, by, 2, c.ink) }
			p.rect(-86, 238, 172, 62, c.main.mixed(0.85, into: c.light), corner: 18); p.engrave(box(-86, 238, 172, 62, 18), c.ink, gap: 6, 0.6, step: 20, weight: { q in max(0, q.y - 262) / 60 }); p.line(box(-86, 238, 172, 62, 18), c.ink, 4)
			p.rect(-92, 296, 184, 40, c.main, corner: 6); p.line(box(-92, 296, 184, 40, 6), c.ink, 4)
			for s in [-1, 1] as [CGFloat] {
				let arm = "M\(s * 84) 338V210C\(s * 84) 178 \(s * 146) 178 \(s * 146) 210C\(s * 146) 224 \(s * 136) 232 \(s * 134) 240V338Z"
				p.fill(arm, c.main); p.engrave(arm, c.ink, gap: 6, angle: 90, 0.7, weight: { q in s > 0 ? 0.14 + max(0, q.x - 106) / 60 : 0.12 }); p.line(arm, c.ink, 4)
				p.line("M\(s * 115) 206A9 9 0 1 1 \(s * 114) 206", c.ink, 3)
			}
			p.at(-34, 226, turn: -12) { p.rect(-42, -40, 84, 78, c.third, corner: 12); p.engrave(box(-42, -40, 84, 78, 12), c.second, gap: 13, angle: 45, 0.95, weight: { _ in 0.55 }); p.line(box(-42, -40, 84, 78, 12), c.ink, 3.6) }
			p.at(50, 240, turn: 6) { p.fill("M-44 0C-28 -10 -12 -8 0 0C12 -8 28 -10 44 0V-10C28 -20 12 -18 0 -9C-12 -18 -28 -20 -44 -10Z", c.light); p.line("M-44 0C-28 -10 -12 -8 0 0C12 -8 28 -10 44 0V-10C28 -20 12 -18 0 -9C-12 -18 -28 -20 -44 -10ZM0 0V-9", c.ink, 3) }
		}
		p.at(660, 0) {
			if p.isDark { p.fill("M-52 132L-190 326H190L52 132Z", c.glow, 0.16); p.fill("M-52 132L-120 326H120L52 132Z", c.glow, 0.12) }
			p.rect(-4, 130, 8, 230, c.ink); p.fill("M-40 366C-40 350 40 350 40 366Z", c.ink)
			let shade = "M-36 40H36L68 132H-68Z"
			p.fill(shade, c.third); p.glowFill(shade, c.glow, reach: 22); p.engrave(shade, c.second, gap: 9, angle: 90, 0.7, weight: { q in 0.14 + abs(q.x) / 160 }); p.line(shade, c.ink, 4)
			p.line("M22 132V168", c.ink, 2.4); p.disc(22, 172, 4.5, c.second)
		}
		p.at(778, 0) {
			p.fill("M-34 300H34L26 356H-26Z", c.light); p.engrave("M-34 300H34L26 356H-26Z", c.ink, gap: 6, angle: 90, 0.6, weight: { q in max(0, q.x) / 50 }); p.line("M-34 300H34L26 356H-26Z", c.ink, 3.6)
			for (t, s) in [(-58, 0.9), (-28, 1.15), (0, 1.3), (28, 1.15), (58, 0.9)] as [(CGFloat, CGFloat)] { p.at(0, 300, turn: t, scale: s) { let l = "M0 0C-20 -30 -20 -74 0 -104C20 -74 20 -30 0 0Z"; p.fill(l, c.main.mixed(0.4, into: 0x3f8a5a)); p.engrave("M0 0C20 -30 20 -74 0 -104Z", c.ink, gap: 6, angle: -40, 0.7, weight: { _ in 0.5 }); p.line(l, c.ink, 2.8); p.line("M0 0V-96", c.ink, 2) } }
		}
	}

	/// Whatever is in it, it came by pigeon.
	static let parcel = CardDesign("parcel", "Online shopping", .shopping, focus: (430, 220, 1.5), [
		CardColorway("Kraft", ground: 0x8fc3c9, shade: 0x7db5bc, line: 0x4a8790, ink: 0x23262f, light: 0xfdfaf0, main: 0xd9a566, second: 0xcf4a3a, third: 0xf1cf98, glow: 0xffe27a, spark: 0xff8fb0),
		CardColorway("Night post", ground: 0x2c3a66, shade: 0x354676, line: 0x7c92cf, ink: 0x111934, light: 0xf9f6ec, main: 0xc98f5c, second: 0xf0b24a, third: 0xeec08a, glow: 0xffd66b, spark: 0x7dfcff),
		CardColorway("Butter", ground: 0xf7dc86, shade: 0xf1cd66, line: 0xc79a34, ink: 0x33251f, light: 0xfffcf0, main: 0xc98a5a, second: 0x2f7f8c, third: 0xe9bd8c, glow: 0xffb35a, spark: 0x8affe0)
	]) { p, c in
		p.paper(c.ground)
		p.engrave(box(0, 0, 856, 540), c.line, gap: 10, 0.55, step: 12, bend: { q in 7 * sin(q.x / 90 + q.y / 40) }, weight: { q in 0.13 + 0.07 * sin(q.x / 60) })
		p.cloud(142, 108, 1, c.light, c.line); p.cloud(724, 84, 0.86, c.light, c.line); p.cloud(76, 296, 0.62, c.light, c.line); p.cloud(792, 300, 0.7, c.light, c.line)
				p.at(428, 232) {
			let top = "M-168 0L-26 -46L168 -8L22 48Z", left = "M-168 0L22 48V160L-168 102Z", right = "M22 48L168 -8V92L22 160Z"
			p.fill(top, c.third); p.fill(left, c.main); p.fill(right, c.main.mixed(0.74, into: c.ink))
			p.engrave(left, c.ink, gap: 6, angle: 14, 0.5, step: 12, weight: { q in 0.12 + max(0, q.y) / 420 }); p.engrave(right, c.ink, gap: 6, angle: -20, 0.7, step: 12, weight: { _ in 0.36 }); p.engrave(top, c.main, gap: 6, angle: 14, 0.7, step: 12, weight: { _ in 0.2 })
			p.fill("M-84 -27L-54 -37L108 14L74 27Z", c.second, 0); p.fill("M-90 20L-54 29V141L-90 128Z", c.second); p.fill("M-90 20L62 -29L96 -22L-54 29Z", c.second)
			p.line(joined([top.cardPath, left.cardPath, right.cardPath]), c.ink, 4)
			p.at(-24, 92, turn: 14) { p.rect(-6, -22, 62, 38, c.light, corner: 3); p.line(box(-6, -22, 62, 38, 3), c.ink, 2.6); p.line("M2 -10H34M2 0H44M2 9H26", c.ink, 2.6); p.rect(42, -18, 10, 12, c.second) }
			p.at(94, 74, turn: -20) { p.glowLine("M0 10C-20 -6 -14 -22 0 -12C14 -22 20 -6 0 10Z", c.spark, 3.4) }
		}
		func bird(_ x: CGFloat, _ y: CGFloat, flip: Bool, _ body: CardInk) {
			p.at(x, y, flip: flip) {
				let wing = "M-10 -8C-34 -52 -84 -70 -128 -62C-114 -52 -112 -46 -120 -42C-102 -38 -98 -30 -104 -26C-86 -22 -80 -14 -84 -8C-56 6 -26 8 -10 -8Z"
				p.at(26, -6, turn: 34) { p.fill(wing, body.mixed(0.7, into: c.ink)); p.line(wing, c.ink, 3) }
				let shape = "M-96 22L-128 38L-88 40C-50 56 6 48 26 16C34 4 40 -4 54 -8L70 -2L56 6C52 -28 14 -32 4 -10C-12 6 -50 2 -96 22Z"
				p.fill(shape, body); p.engrave(shape, c.ink, gap: 6, angle: 20, 0.6, step: 7, weight: { q in max(0, q.y) / 90 }); p.line(shape, c.ink, 3.6)
				p.fill("M50 -10L74 -2L52 6Z", c.second); p.disc(36, -14, 4, c.ink); p.disc(37, -15, 1.4, c.light)
				p.fill("M14 14C24 14 32 4 34 -2C24 -2 12 4 14 14Z", c.second, 0.9)
				p.fill(wing, body); p.engrave(wing, c.ink, gap: 7, angle: 24, 0.7, step: 7, weight: { q in 0.16 + max(0, -q.x - 40) / 200 }); p.line(wing, c.ink, 3.6)
				p.glowLine(wing, c.glow, 2)
				p.fill("M14 -28C16 -44 44 -44 48 -28L62 -26H12Z", c.ink); p.line("M16 -30H46", c.second, 4)
			}
		}
		bird(330, 104, flip: false, c.light); bird(536, 112, flip: true, c.light)
		p.line("M405 103C404 146 414 172 430 196M462 111C462 150 450 176 430 196", c.ink, 3.4)
		p.fill("M430 198C408 176 386 180 388 194C390 208 412 206 430 198C448 176 474 178 472 192C470 206 448 206 430 198Z", c.second); p.line("M430 198C408 176 386 180 388 194C390 208 412 206 430 198C448 176 474 178 472 192C470 206 448 206 430 198Z", c.ink, 3)
		p.disc(430, 198, 7, c.second); p.ring(430, 198, 7, c.ink, 3)
		p.disc(428, 66, 24, c.third); p.engraveBall(428, 66, 24, c.second, gap: 5, 0.6); p.glowFill(oval(428, 66, 24, 24), c.glow, reach: 20)
	}
}

enum OccasionCards {
	static let all = [birthday, holidays, thankYou, rings]

	/// Three tiers and a slice already gone.
	static let birthday = CardDesign("birthday", "Birthday", .occasions, focus: (428, 200, 1.5), [
		CardColorway("Confetti", ground: 0xf7c4b4, shade: 0xf1ae9c, line: 0xd07a6a, ink: 0x3a1b36, light: 0xfffaf2, main: 0x3f9fa8, second: 0xe2566b, third: 0xf6c850, glow: 0xffe27a, spark: 0x7dfcff),
		CardColorway("Mint chip", ground: 0xbfe3d0, shade: 0xa9d6bf, line: 0x64a487, ink: 0x2a1c1e, light: 0xfffcf4, main: 0x7a4a34, second: 0xe58a5a, third: 0xf5d36a, glow: 0xffd66b, spark: 0xff9ad0),
		CardColorway("Midnight", ground: 0x3a2f68, shade: 0x463a7a, line: 0x9285d2, ink: 0x150f33, light: 0xfdf8ff, main: 0xe07aa8, second: 0xf0b24a, third: 0x8fd6e0, glow: 0xffe98a, spark: 0x9dffb0)
	]) { p, c in
		p.paper(c.ground)
		p.rays(428, 226, count: 28, c.shade, turn: 4)
		var dice = CardDice(44)
		let inks = [c.main, c.second, c.third, c.light]
		for i in 0..<86 {
			let x = dice.roll(0, 856), y = dice.roll(0, 400), t = dice.roll(0, 180)
			guard abs(x - 428) > 214 || y < 26 else { continue }
			p.at(x, y, turn: t) {
				if i % 3 == 0 { p.disc(0, 0, 5.5, inks[i % 4]) } else if i % 3 == 1 { p.rect(-3, -10, 6, 20, inks[i % 4], corner: 2) } else { p.line("M-12 4Q-6 -8 0 0T12 -4", inks[i % 4], 4) }
				if i % 5 == 0 { p.glowFill(oval(0, 0, 5, 5), i % 2 == 0 ? c.glow : c.spark, reach: 9) }
			}
		}
		p.fade(0.25) { p.fill(oval(428, 372, 250, 18), c.ink) }
		p.fill(oval(428, 358, 226, 20), c.light); p.line(oval(428, 358, 226, 20), c.ink, 3.6); p.fill("M390 366H466L486 392H370Z", c.light); p.line("M390 372L370 392", c.ink, 3.6); p.line("M466 372L486 392", c.ink, 3.6)
		func tier(_ y: CGFloat, _ h: CGFloat, _ w: CGFloat, _ body: CardInk, _ icing: CardInk, drips: Int) {
			let side = "M\(428 - w) \(y)V\(y + h)C\(428 - w) \(y + h + 16) \(428 + w) \(y + h + 16) \(428 + w) \(y + h)V\(y)Z"
			p.fill(side, body); p.engrave(side, c.ink, gap: 7, angle: 90, 0.6, weight: { q in 0.06 + max(0, q.x - 428 + w * 0.2) / (w * 2.6) })
			p.lace(428 - w, y + h - 14, length: w * 2, swing: 7, period: 30, strands: 2, c.light, 2.6, 0.95)
			let edge = CGMutablePath(); edge.move(to: CGPoint(x: 428 - w, y: y))
			let step = w * 2 / CGFloat(drips)
			for i in 0..<drips { let x = 428 - w + CGFloat(i) * step, d = 20 + 12 * sin(CGFloat(i) * 2.4 + w); edge.addCurve(to: CGPoint(x: x + step, y: y + 10), control1: CGPoint(x: x + step * 0.1, y: y + d + 14), control2: CGPoint(x: x + step * 0.9, y: y + d + 14)) }
			edge.addLine(to: CGPoint(x: 428 + w, y: y)); edge.closeSubpath()
			p.fill(edge, icing); p.line(edge, c.ink, 3)
			p.fill(oval(428, y, w, 12), icing); p.line(oval(428, y, w, 12), c.ink, 3.4)
			p.line(side, c.ink, 4)
			for i in 0..<Int(w / 13) { let a = CGFloat(i) * 2.4; let px = 428 + (w - 16) * cos(a) * 0.95, py = y + h * 0.62 + 8 * sin(a * 3); p.disc(px, py, 4.4, inks[(i + 1) % 4] ); if i % 2 == 0 { p.glowFill(oval(px, py, 4, 4), i % 4 == 0 ? c.glow : c.spark, reach: 8) } }
		}
		tier(272, 72, 186, c.main, c.light, drips: 11)
		tier(200, 64, 132, c.second, c.light, drips: 8)
		tier(138, 54, 80, c.main, c.light, drips: 5)
		for (i, x) in ([376, 402, 428, 454, 480] as [CGFloat]).enumerated() {
			let y: CGFloat = 138 + 5 - abs(CGFloat(i) - 2) * 2.4
			p.rect(x - 5, y - 54, 10, 54, i % 2 == 0 ? c.third : c.light, corner: 2); p.engrave(box(x - 5, y - 54, 10, 54, 2), c.second, gap: 11, angle: -32, 0.95, weight: { _ in 0.6 }); p.line(box(x - 5, y - 54, 10, 54, 2), c.ink, 2.6)
			let flame = "M\(x) \(y - 90)C\(x + 14) \(y - 74) \(x + 9) \(y - 60) \(x) \(y - 60)C\(x - 9) \(y - 60) \(x - 14) \(y - 74) \(x) \(y - 90)Z"
			p.fill(flame, c.third); p.line(flame, c.ink, 2.4); p.glowFill(flame, c.glow, reach: 26); p.fill("M\(x) \(y - 76)C\(x + 6) \(y - 68) \(x + 4) \(y - 62) \(x) \(y - 62)C\(x - 4) \(y - 62) \(x - 6) \(y - 68) \(x) \(y - 76)Z", c.light)
		}
	}

	/// One glass ornament with the whole street reflected in it.
	static let holidays = CardDesign("holidays", "Holidays", .occasions, focus: (400, 220, 1.6), [
		CardColorway("Pine", ground: 0x1f4f42, shade: 0x28604f, line: 0x6aa88e, ink: 0x0c241e, light: 0xfdfaf0, main: 0xc23a3a, second: 0x3f8a68, third: 0xf0c566, glow: 0xffe27a, spark: 0xff7a6a),
		CardColorway("First snow", ground: 0xdbe7ee, shade: 0xc9dae5, line: 0x86a8bd, ink: 0x1f2f40, light: 0xffffff, main: 0x2f6fa3, second: 0x4c8a78, third: 0xe6bf6a, glow: 0x8ae6ff, spark: 0xffe08a),
		CardColorway("Mulled", ground: 0x6f2036, shade: 0x812a42, line: 0xcb7f8c, ink: 0x2b0a18, light: 0xfff6ec, main: 0xe3a23f, second: 0x4c7a5c, third: 0xf5d08a, glow: 0xffd06b, spark: 0x9dffc0)
	]) { p, c in
		p.paper(c.ground)
		p.engrave(box(0, 0, 856, 540), c.line, gap: 11, angle: 0, 0.4, step: 14, bend: { q in 8 * sin(q.x / 110 + q.y / 60) }, weight: { _ in 0.12 })
		var dice = CardDice(61)
		for i in 0..<34 {
			let x = dice.roll(0, 856), y = dice.roll(60, 400), r = dice.roll(4, 12)
			guard hypot(x - 400, y - 236) > 178 else { continue }
			if i % 3 == 0 { p.at(x, y, turn: dice.roll(0, 60)) { let flake = CGMutablePath(); for k in 0..<6 { let a = CGFloat(k) * .pi / 3; flake.addPath("M0 0L\(r * 1.7 * cos(a)) \(r * 1.7 * sin(a))M\(r * cos(a)) \(r * sin(a))L\(r * 1.4 * cos(a + 0.4)) \(r * 1.4 * sin(a + 0.4))M\(r * cos(a)) \(r * sin(a))L\(r * 1.4 * cos(a - 0.4)) \(r * 1.4 * sin(a - 0.4))".cardPath) }; p.line(flake, c.light, 2.2, 0.9); p.glowLine(flake, c.glow, 1.5) } } else { p.disc(x, y, r * 0.38, c.light, 0.85) }
		}
		func bough(_ from: CGPoint, _ to: CGPoint, _ dip: CGFloat, _ n: Int, _ long: CGFloat) {
			let q: (CGFloat) -> CGPoint = { t in CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t + dip * 4 * t * (1 - t)) }
			let dark = CGMutablePath(), light = CGMutablePath()
			for i in 0..<n {
				let t = CGFloat(i) / CGFloat(n), at = q(t), next = q(t + 0.01), a = atan2(next.y - at.y, next.x - at.x), l = long * (1.05 - 0.55 * t)
				for (s, o) in [(1, 0.62), (-1, 0.62), (1, 0.28), (-1, 0.28), (1, 1), (-1, 1)] as [(CGFloat, CGFloat)] { let path = (i + (o < 0.5 ? 1 : 0)) % 2 == 0 ? dark : light; path.move(to: at); path.addLine(to: CGPoint(x: at.x + l * cos(a + s * o), y: at.y + l * sin(a + s * o))) }
			}
			p.line(dark, c.ink, 5.4); p.line(light, c.second, 4.4)
			let stem = CGMutablePath(); stem.addLines(between: (0...30).map { q(CGFloat($0) / 30) }); p.line(stem, c.ink, 7)
		}
		bough(CGPoint(x: -30, y: -10), CGPoint(x: 380, y: 74), 26, 62, 62)
		bough(CGPoint(x: 890, y: -20), CGPoint(x: 430, y: 72), 34, 66, 64)
		bough(CGPoint(x: -30, y: 90), CGPoint(x: 196, y: 214), 14, 40, 50)
		bough(CGPoint(x: 890, y: 110), CGPoint(x: 664, y: 250), 12, 40, 50)
		let bulbs: [(CGFloat, CGFloat)] = [(60, 58), (156, 84), (252, 100), (560, 104), (662, 92), (770, 58), (96, 194), (764, 216), (170, 246), (690, 276)]
		for (i, b) in bulbs.enumerated() { let ink = [c.third, c.main, c.light][i % 3]; p.fill("M\(b.0) \(b.1)C\(b.0 + 12) \(b.1 + 8) \(b.0 + 9) \(b.1 + 26) \(b.0) \(b.1 + 32)C\(b.0 - 9) \(b.1 + 26) \(b.0 - 12) \(b.1 + 8) \(b.0) \(b.1)Z", ink); p.line("M\(b.0 - 4) \(b.1 + 1)H\(b.0 + 4)", c.ink, 6); p.glowFill(oval(b.0, b.1 + 17, 8, 12), i % 2 == 0 ? c.glow : c.spark, reach: 22) }
		let x: CGFloat = 400, y: CGFloat = 238, r: CGFloat = 142
		p.line("M400 64C396 74 398 80 400 92", c.ink, 3.4)
		p.rect(x - 17, 84, 34, 20, c.third, corner: 3); p.engrave(box(x - 17, 84, 34, 20, 3), c.ink, gap: 5, angle: 90, 0.7, weight: { _ in 0.4 }); p.line(box(x - 17, 84, 34, 20, 3), c.ink, 3); p.ring(x, 78, 8, c.ink, 3.4)
		p.disc(x, y, r, c.main)
		p.clip(oval(x, y, r, r)) {
			p.engraveBall(x, y, r, c.ink, gap: 7, 0.85)
			p.fill(oval(x, y + 104, 160, 70), c.light); p.engrave(oval(x, y + 104, 160, 70), c.line, gap: 7, 0.7, weight: { q in max(0, q.y - y - 40) / 160 })
			for (i, h) in ([(-104, 40, 34), (-66, 62, 38), (-24, 84, 42), (24, 70, 42), (66, 58, 36), (102, 40, 32)] as [(CGFloat, CGFloat, CGFloat)]).enumerated() {
				let top = y + 44 - h.1 + abs(h.0) * 0.06, foot = y + 44 + (h.0 * h.0) / 900
				p.at(x + h.0, foot, turn: h.0 * 0.13) {
					let tall = foot - top
					p.rect(-h.2 / 2, -tall, h.2, tall, i % 2 == 0 ? c.ink : c.third.mixed(0.8, into: c.ink)); p.fill("M\(-h.2 / 2 - 4) \(-tall)L0 \(-tall - h.2 * 0.62)L\(h.2 / 2 + 4) \(-tall)Z", c.light)
					for k in 0..<2 { p.rect(-10 + CGFloat(k) * 13, -tall + 12, 8, 11, c.third); p.glowFill(box(-10 + CGFloat(k) * 13, -tall + 12, 8, 11), c.glow, reach: 8) }
				}
			}
			p.disc(x + 58, y - 70, 17, c.light); p.glowFill(oval(x + 58, y - 70, 17, 17), c.glow, reach: 18)
			p.rosette(x, y - 108, radius: 40, swing: 14, petals: 14, turns: 3, c.third, 1.6, 0.8)
		}
		p.ring(x, y, r, c.ink, 4.4)
		p.line("M\(x - 118) \(y - 34)A122 122 0 0 1 \(x - 62) \(y - 104)", c.light, 9, 0.9); p.line("M\(x - 122) \(y - 6)A122 122 0 0 1 \(x - 121) \(y - 14)", c.light, 9, 0.9)
	}

	/// A letter sealed in wax.
	static let thankYou = CardDesign("thank-you", "Thank you", .occasions, focus: (428, 220, 1.5), [
		CardColorway("Rose", ground: 0xe9a9a4, shade: 0xe09690, line: 0xb8625f, ink: 0x3f1624, light: 0xfffaf2, main: 0xf8e8d6, second: 0xb8323f, third: 0xf2c26a, glow: 0xff8f9a, spark: 0xffe27a),
		CardColorway("Sage", ground: 0xa9c0a0, shade: 0x97b18e, line: 0x5f8260, ink: 0x1f3026, light: 0xfffdf2, main: 0xf7efdc, second: 0xc0703a, third: 0xf0cf7a, glow: 0xffc36d, spark: 0x9dffc0),
		CardColorway("Ink", ground: 0x2f3f5e, shade: 0x394b6d, line: 0x8098c4, ink: 0x101a2f, light: 0xfdfbf4, main: 0xf0e4cd, second: 0x2f8a7a, third: 0xeec06a, glow: 0x7dffd8, spark: 0xffb0d0)
	]) { p, c in
		p.paper(c.ground)
		var dice = CardDice(52)
		for row in 0..<7 { for i in 0..<12 {
			let x = CGFloat(i) * 80 + (row % 2 == 0 ? 0 : 40), y = CGFloat(row) * 76 + 14
			p.at(x, y, turn: dice.roll(-30, 30)) { p.line("M0 26V-4M0 12C-12 10 -16 2 -16 -4C-6 -4 0 2 0 12M0 4C10 2 14 -6 14 -12C4 -12 0 -6 0 4", c.line, 2.4, 0.75); p.disc(0, -14, 7, c.shade); p.ring(0, -14, 7, c.line, 2.2, 0.85); if (i + row) % 3 == 0 { p.glowLine(oval(0, -14, 7, 7), c.spark, 1.8) } }
		} }
		p.at(428, 202, turn: -3) {
			p.fade(0.32) { p.at(12, 20) { p.rect(-262, -152, 524, 304, c.ink, corner: 8) } }
			p.rect(-262, -152, 524, 304, c.main, corner: 8)
			p.engrave("M-262 152V-150L-30 26L0 6L30 26L262 -150V152Z", c.third, gap: 8, angle: 0, 0.7, step: 14, weight: { q in 0.1 + max(0, q.y) / 900 })
			p.fill("M-262 -152L0 40L262 -152Z", c.light)
			p.engrave("M-262 -152L0 40L262 -152Z", c.line, gap: 7, angle: 0, 0.55, step: 12, bend: { q in abs(q.x) * -0.08 }, weight: { q in 0.08 + max(0, q.y + 60) / 260 })
			p.line("M-262 152L-52 2M262 152L52 2", c.ink, 3, 0.8)
			p.line("M-262 -152L0 40L262 -152", c.ink, 4); p.line(box(-262, -152, 524, 304, 8), c.ink, 4.4)
			p.line(box(-250, -140, 500, 280, 4), c.second, 5, 0.9, dash: [16, 12], round: false)
			let wax = polar(0, 14, steps: 90) { 70 + 5 * sin($0 * 5 + 1) + 4 * sin($0 * 8) + 2 * sin($0 * 13) }
			p.fade(0.35) { p.at(5, 9) { p.fill(wax, c.ink) } }
			p.fill(wax, c.second); p.engrave(wax, c.ink, gap: 6, angle: 42, 0.8, step: 6, weight: { q in max(0, (q.x + q.y - 14) / 150) + 0.05 }); p.line(wax, c.ink, 3.6)
			p.ring(0, 14, 50, c.ink, 3, 0.8); p.ring(0, 14, 46, c.light, 2, 0.6)
			p.line("M-46 -18A58 58 0 0 1 -18 -42", c.light, 5, 0.85)
			let heart = "M0 42C-40 16 -36 -16 -14 -16C-4 -16 0 -8 0 -2C0 -8 4 -16 14 -16C36 -16 40 16 0 42Z"
			p.fill(heart, c.second.mixed(0.72, into: c.light)); p.engrave(heart, c.ink, gap: 5, angle: 42, 0.7, step: 5, weight: { q in max(0, (q.x + q.y) / 110) }); p.line(heart, c.ink, 3); p.glowFill(heart, c.glow, reach: 20)
			if p.isDark { p.glowLine("M-206 96C-196 76 -186 76 -182 92C-178 104 -168 100 -162 88C-154 74 -146 82 -146 94C-146 104 -134 102 -126 90M-112 88C-100 78 -92 90 -100 98C-108 106 -92 108 -84 96", c.spark, 2.6) }
		}
	}

	/// Two rings and everything that grew around them.
	static let rings = CardDesign("rings", "Wedding", .occasions, focus: (428, 200, 1.5), [
		CardColorway("Ivory", ground: 0xf5eddd, shade: 0xe9ddc6, line: 0xbda983, ink: 0x33312a, light: 0xffffff, main: 0xe0ae4c, second: 0x6f8f6c, third: 0xf0b5a4, glow: 0xffe27a, spark: 0x9dffc8),
		CardColorway("Dusty blue", ground: 0xc3d3e0, shade: 0xb1c5d6, line: 0x7793ad, ink: 0x1f2e42, light: 0xfdfeff, main: 0xe5c37a, second: 0x4f7f88, third: 0xf6e4de, glow: 0xfff0a8, spark: 0x8ad8ff),
		CardColorway("Plum", ground: 0x4a2a4c, shade: 0x5a375c, line: 0xb08ab0, ink: 0x1d0d22, light: 0xfff8f8, main: 0xecbd62, second: 0x7f9f7a, third: 0xe79aa8, glow: 0xffd98a, spark: 0xffa0d8)
	]) { p, c in
		p.paper(c.ground)
		p.engrave(box(0, 0, 856, 540), c.shade, gap: 12, angle: 45, 1, step: 16, weight: { _ in 0.42 }); p.engrave(box(0, 0, 856, 540), c.shade, gap: 12, angle: -45, 1, step: 16, weight: { _ in 0.42 })
		let x: CGFloat = 428, y: CGFloat = 200
		for i in 0..<44 {
			let a = CGFloat(i) / 44 * 2 * .pi, px = x + 280 * cos(a), py = y + 158 * sin(a), t = atan2(158 * cos(a), -280 * sin(a)) * 180 / .pi
			for s in [-1, 1] as [CGFloat] {
				p.at(px, py, turn: t + s * 44) {
					let leaf = "M0 0C10 -14 34 -15 50 0C34 13 10 12 0 0Z"
					p.fill(leaf, i % 2 == 0 ? c.second : c.second.mixed(0.72, into: c.ink)); p.engrave("M0 0C10 12 34 13 50 0Z", c.ink, gap: 4.4, angle: 60, 0.6, step: 6, weight: { _ in 0.45 }); p.line("M0 0H42", c.ink, 1.8, 0.7)
					if i % 4 == 0 { p.glowLine(leaf, c.spark, 1.6) }
				}
			}
		}
		for (k, a) in ([0.35, 0.62, 2.5, 2.8, 3.6, 5.8, 1.57] as [CGFloat]).enumerated() {
			p.at(x + 280 * cos(a), y + 158 * sin(a), scale: k % 2 == 0 ? 1.15 : 0.85) {
				for l in 0..<3 { let r = 34 - CGFloat(l) * 10; let rose = polar(0, 0, steps: 60) { r + 3.4 * sin($0 * 5 + CGFloat(l) * 2) }; p.fill(rose, l % 2 == 0 ? c.third : c.light); p.engrave(rose, c.ink, gap: 5, angle: 40 + CGFloat(l) * 50, 0.45, weight: { _ in 0.24 }); p.line(rose, c.ink, 2.4) }
				p.line("M-4 2C-6 -8 8 -8 6 2C4 8 -6 8 -8 2", c.ink, 2.2); p.glowFill(oval(0, 0, 6, 6), c.glow, reach: 14)
			}
		}
		func ring(_ rx: CGFloat, front: CGPath?) {
			func draw() {
				p.ring(rx, y, 88, c.ink, 31); p.ring(rx, y, 88, c.main, 24)
				let cuts = CGMutablePath()
				for i in 0..<120 { let a = CGFloat(i) / 120 * 2 * .pi, w = 5 + 6 * max(0, sin(a + 0.6)); cuts.move(to: CGPoint(x: rx + (88 - w) * cos(a), y: y + (88 - w) * sin(a))); cuts.addLine(to: CGPoint(x: rx + (88 + w) * cos(a), y: y + (88 + w) * sin(a))) }
				p.line(cuts, c.ink, 1.6, 0.6); p.ring(rx, y, 82, c.light, 3, 0.9); p.ring(rx, y, 95, c.ink, 1.4, 0.7)
				p.glowLine(oval(rx, y, 88, 88), c.glow, 4)
			}
			if let front { p.clip(front) { draw() } } else { draw() }
		}
		ring(x - 58, front: nil); ring(x + 58, front: nil); ring(x - 58, front: box(x - 20, y - 100, 90, 96))
		p.at(x + 58, y - 108) {
			let gem = "M-26 -8L-14 -26H14L26 -8L0 20Z"
			p.fill(gem, c.light); p.engrave(gem, c.line, gap: 5, angle: 60, 0.8, step: 5, weight: { q in q.x > 0 ? 0.6 : 0.16 }); p.line(gem, c.ink, 3.4); p.line("M-26 -8H26M-14 -26L-8 -8L0 20L8 -8L14 -26M-8 -8L0 -26L8 -8", c.ink, 2); p.glowLine(gem, 0xffffff, 2.4)
			for (t, l) in [(-60, 22), (-30, 28), (0, 32), (30, 28), (60, 22)] as [(CGFloat, CGFloat)] { p.at(0, -8, turn: t) { p.line("M0 -30V\(-30 - l * 0.6)", c.main, 3.4); p.glowLine("M0 -30V\(-30 - l * 0.6)", c.glow, 2.6) } }
		}
	}
}
