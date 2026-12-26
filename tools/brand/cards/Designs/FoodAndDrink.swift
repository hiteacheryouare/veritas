import CoreGraphics

enum FoodAndDrinkCards {
	static let all = [coffee, treats, dining, market]

	/// A cup from above on slatted wood. Under the lamp the fern in the milk lights up.
	static let coffee = CardDesign("coffee", "Coffee", .foodAndDrink, focus: (560, 200, 1.5), [
		CardColorway("Espresso", ground: 0xc98f5c, shade: 0xb97d4a, line: 0x8f5a30, ink: 0x3a2116, light: 0xfdf3e2, main: 0x7a4426, second: 0xe6b987, third: 0x2f6f6a, glow: 0xffd166, spark: 0x5ff0d0),
		CardColorway("Blue plate", ground: 0x86b3c9, shade: 0x75a3bb, line: 0x4b7d98, ink: 0x1f3440, light: 0xf8fbf7, main: 0x6d432c, second: 0xe9c79c, third: 0xe07a4b, glow: 0x7df3ff, spark: 0xffb14d),
		CardColorway("Matcha", ground: 0xe9e2c9, shade: 0xdbd2b2, line: 0xb3a878, ink: 0x2c3a22, light: 0xfffdf2, main: 0x7d9a45, second: 0xd5e0a4, third: 0xc4604a, glow: 0xb8ff66, spark: 0xff8f6b)
	]) { p, c in
		p.paper(c.ground, lamp: 0.65)
		for i in 0..<6 {
			let y = CGFloat(i) * 92 - 8
			if i % 2 == 0 { p.rect(0, y, 856, 92, c.shade) }
			p.engrave(box(0, y + 4, 856, 84), c.line, gap: 11, 0.55, step: 12, bend: { q in
				7 * sin(q.x / 95 + CGFloat(i) * 2.1) + 9 * exp(-pow((q.x - 160 - CGFloat(i * 137 % 600)) / 60, 2))
			}, weight: { q in 0.14 + 0.13 * sin(q.x / 140 + CGFloat(i) * 1.7) })
			p.line("M0 \(y)H856", c.line, 3, 0.7)
		}
		p.fade(0.28) { p.disc(566, 224, 196, c.ink) }
		p.disc(560, 204, 190, c.light)
		p.engrave(oval(560, 204, 190, 190), c.line, gap: 7, angle: 45, 0.6, weight: { q in
			let u = (q.x - 560) / 190, v = (q.y - 204) / 190
			return max(0, hypot(u + 0.2, v + 0.25) - 0.78) * 1.5
		})
		p.ring(560, 204, 178, c.third, 7)
		p.ring(560, 204, 166, c.third, 2.4)
		p.line("M676 126C716 84 764 88 768 122C771 150 738 170 704 166", c.ink, 26)
		p.line("M676 126C716 84 764 88 768 122C771 150 738 170 704 166", c.light, 17)
		p.disc(560, 204, 134, c.ink)
		p.disc(560, 204, 128, c.light)
		p.disc(560, 204, 112, c.main)
		p.engrave(oval(560, 204, 112, 112), c.ink, gap: 6.5, angle: -30, 0.55, weight: { q in
			let u = (q.x - 560) / 112, v = (q.y - 204) / 112
			return max(0, hypot(u, v) - 0.62) * 1.6
		})
		let leaves: [(CGFloat, CGFloat)] = [(262, 26), (243, 42), (221, 52), (198, 55), (176, 48), (157, 35), (141, 20)]
		func fern(_ ink: CardInk, lit: Bool) {
			for (y, w) in leaves {
				let d = "M560 \(y + 13)C\(560 - w * 0.5) \(y + 18) \(560 - w * 1.1) \(y + 2) \(560 - w * 1.2) \(y - 14)C\(560 - w * 0.7) \(y - 3) \(560 - w * 0.3) \(y - 6) 560 \(y - 9)C\(560 + w * 0.3) \(y - 6) \(560 + w * 0.7) \(y - 3) \(560 + w * 1.2) \(y - 14)C\(560 + w * 1.1) \(y + 2) \(560 + w * 0.5) \(y + 18) 560 \(y + 13)Z"
				if lit { p.glowFill(d, ink, reach: 9) } else { p.fill(d, ink) }
			}
			let tip = "M560 118C574 132 574 142 560 152C546 142 546 132 560 118Z"
			if lit { p.glowFill(tip, ink, reach: 9) } else { p.fill(tip, ink) }
		}
		fern(c.second, lit: false)
		fern(c.glow, lit: true)
		p.line("M560 130V286", c.main, 5)
		for bean in [(116, 96, 28), (208, 176, -40), (92, 262, 75), (258, 322, 14), (310, 66, -18), (150, 372, -30)] as [(CGFloat, CGFloat, CGFloat)] {
			p.at(bean.0, bean.1, turn: bean.2) {
				p.fill(oval(5, 7, 38, 27), c.ink, 0.25)
				p.fill(oval(0, 0, 38, 27), c.main)
				p.engrave(oval(0, 0, 38, 27), c.ink, gap: 5.5, angle: 0, 0.8, step: 4, bend: { $0.y * 0.05 - abs($0.x) * 0.1 }, weight: { q in max(0, (q.y + 6) / 30) * 0.9 })
				p.line("M-36 2C-20 -12 -10 10 4 -2C16 -12 26 -4 36 2", c.ink, 5)
				if p.isDark { p.line("M-36 2C-20 -12 -10 10 4 -2C16 -12 26 -4 36 2", c.spark, 2.4, 0.9) }
			}
		}
	}

	/// One big doughnut on an engraved lace cloth. The sprinkles are fluorescent.
	static let treats = CardDesign("treats", "Treats", .foodAndDrink, focus: (428, 196, 1.45), [
		CardColorway("Strawberry", ground: 0xbfe0dc, shade: 0xa9d2cd, line: 0x6aa5a0, ink: 0x3d1f2b, main: 0xf2809e, second: 0xd9a05f, third: 0xb36f35, glow: 0xffe14d, spark: 0x4dffd8),
		CardColorway("Chocolate", ground: 0xf4d9c4, shade: 0xeac6aa, line: 0xc4906a, ink: 0x2c1710, main: 0x6d3b26, second: 0xdda968, third: 0xb0703a, glow: 0xff8fd8, spark: 0x7dffa8),
		CardColorway("Lemon", ground: 0xf7cfd0, shade: 0xefbabd, line: 0xc98186, ink: 0x3f2a14, main: 0xf5cf4e, second: 0xdca35e, third: 0xb67537, glow: 0xff7ab8, spark: 0x6fe9ff)
	]) { p, c in
		p.paper(c.ground)
		p.rosette(428, 196, radius: 330, swing: 62, petals: 30, turns: 5, c.shade, 5)
		p.rosette(428, 196, radius: 240, swing: 34, petals: 24, turns: 4, c.line, 2.2, 0.7)
		for i in 0..<30 {
			let a = CGFloat(i) / 30 * 2 * .pi
			p.disc(428 + 420 * cos(a), 196 + 420 * sin(a), 12, c.shade)
		}
		let dough = polar(428, 196, steps: 200) { 172 + 3 * sin(5 * $0) }
		p.fade(0.25) { p.at(8, 18) { p.fill(dough, c.ink) } }
		let hole = oval(428, 196, 50, 50)
		p.fill(joined([dough, hole]), c.second, evenOdd: true)
		p.engrave(joined([dough]), c.third, gap: 7.5, angle: 40, step: 5, weight: { q in
			let d = hypot(q.x - 428, q.y - 196)
			return max(0, (d - 138) / 36) * 0.9 + max(0, (64 - d) / 16) * 0.8
		})
		let icing = polar(428, 196, steps: 260) { a in 143 + 9 * sin(7 * a + 0.6) + 6 * sin(4 * a) + 4 * sin(11 * a) }
		let inner = polar(428, 196, steps: 200) { a in 62 + 5 * sin(6 * a + 1) }
		p.fill(joined([icing, inner]), c.main, evenOdd: true)
		p.clip(joined([icing])) {
			p.engrave(icing, c.ink, gap: 7, angle: 40, 0.32, step: 5, bend: { q in hypot(q.x - 428, q.y - 196) * 0.12 }, weight: { q in
				let u = (q.x - 428) / 145, v = (q.y - 196) / 145
				return max(0, u * 0.55 + v * 0.8 - 0.15) * 0.8
			})
			p.line("M318 140C338 98 378 74 420 70", c.light, 10, 0.85)
			p.line("M306 172C307 166 308 162 310 158", c.light, 10, 0.85)
		}
		p.disc(428, 196, 51.5, c.ground)
		p.clip(oval(428, 196, 51, 51)) {
			p.rosette(428, 196, radius: 24, swing: 20, petals: 12, turns: 3, c.shade, 3)
			p.line(oval(424, 188, 54, 54), c.third, 12, 0.8)
		}
		var dice = CardDice(41)
		var placed: [CGPoint] = []
		var tries = 0
		while placed.count < 46, tries < 3000 {
			tries += 1
			let a = dice.roll(0, 2 * .pi), r = dice.roll(76, 128)
			let q = CGPoint(x: 428 + r * cos(a), y: 196 + r * sin(a))
			guard placed.allSatisfy({ hypot($0.x - q.x, $0.y - q.y) > 21 }) else { continue }
			placed.append(q)
			let tint = [c.light, c.glow, c.spark, c.third][placed.count % 4]
			p.at(q.x, q.y, turn: dice.roll(0, 180)) {
				if p.isDark, placed.count % 4 != 3 { p.glowLine("M-8 0H8", tint, 6.5) } else { p.line("M-8 0H8", tint, 7) }
			}
		}
	}

	/// A whole fish on a plate, on a checked cloth. Its scales catch the lamp.
	static let dining = CardDesign("dining", "Dining out", .foodAndDrink, focus: (428, 196, 1.35), [
		CardColorway("Trattoria", ground: 0xf4ead6, shade: 0xd9604a, line: 0xa83c2c, ink: 0x2a2430, light: 0xfffaf0, main: 0x5f8d9c, second: 0xa9c6c8, third: 0xf0bf4a, glow: 0x66f0ff, spark: 0xffd84d),
		CardColorway("Olive", ground: 0xf3eed9, shade: 0x8f9f5a, line: 0x66753a, ink: 0x2b2a22, light: 0xfffdf3, main: 0xc9764a, second: 0xeab58c, third: 0xf0cf58, glow: 0xffb35c, spark: 0xc8ff5e),
		CardColorway("Harbor", ground: 0xeef1ec, shade: 0x4f7ea6, line: 0x325d84, ink: 0x1c2734, light: 0xfdfefb, main: 0xd8876f, second: 0xf0c0a8, third: 0xf2d066, glow: 0xff9b8a, spark: 0xffe45c)
	]) { p, c in
		p.paper(c.ground)
		let size: CGFloat = 61.2
		p.fade(p.isDark ? 0.3 : 0.5) {
			for i in stride(from: 0, to: 14, by: 2) { p.rect(CGFloat(i) * size, 0, size, 540, p.isDark ? c.line : c.shade) }
			for i in stride(from: 1, to: 9, by: 2) { p.rect(0, CGFloat(i) * size - 18, 856, size, p.isDark ? c.line : c.shade) }
		}
		p.engrave(box(0, 0, 856, 540), c.line, gap: 10.2, angle: 45, 0.35, step: 18, weight: { _ in 0.16 })
		p.fade(0.25) { p.disc(434, 214, 184, c.ink) }
		p.disc(428, 196, 180, c.light)
		p.engrave(oval(428, 196, 180, 180), c.ink, gap: 6, angle: 45, 0.28, weight: { q in max(0, hypot((q.x - 428) / 180 + 0.15, (q.y - 196) / 180 + 0.2) - 0.8) * 1.6 })
		p.ring(428, 196, 168, c.main, 3)
		p.ring(428, 196, 142, c.main, 1.6)
		p.rosette(428, 196, radius: 155, swing: 9, petals: 40, turns: 2, c.main, 1.8)
		let body = "M286 200C316 138 392 122 462 142C500 153 524 172 540 190C528 214 500 236 458 248C390 266 318 258 286 200Z"
		let tail = "M528 190C552 170 566 152 584 148C578 168 576 180 577 194C579 210 584 224 588 238C566 232 548 214 528 190Z"
		p.fade(0.2) { p.at(6, 12) { p.fill(body, c.ink); p.fill(tail, c.ink) } }
		p.fill(tail, c.main)
		p.engrave(tail, c.ink, gap: 6, angle: 4, 0.7, step: 4, bend: { ($0.y - 192) * ($0.x - 528) / 300 }, weight: { q in 0.25 + (q.x - 528) / 160 })
		p.fill("M352 142C372 112 420 104 466 122C456 132 452 138 450 146Z", c.main)
		p.engrave("M352 142C372 112 420 104 466 122C456 132 452 138 450 146Z", c.ink, gap: 6, angle: 68, 0.7, step: 4, weight: { _ in 0.4 })
		p.fill("M400 252C410 272 432 282 456 282C450 270 450 260 454 248Z", c.main)
		p.fill(body, c.second)
		p.clip(body) {
			p.fill("M270 120H560V186C480 196 380 190 270 196Z", c.main)
			let scales = CGMutablePath()
			for row in 0..<11 {
				for column in 0..<17 {
					let x = 352 + CGFloat(column) * 14 + (row % 2 == 0 ? 0 : 7), y = 126 + CGFloat(row) * 12.5
					scales.move(to: CGPoint(x: x + 5, y: y - 8))
					scales.addArc(center: CGPoint(x: x + 5, y: y), radius: 8, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
				}
			}
			p.line(scales, c.ink, 1.8, 0.75)
			if p.isDark { p.line(scales, c.glow, 2.2, 0.9) }
			p.engrave(body, c.ink, gap: 6, angle: 12, 0.5, step: 5, weight: { q in max(0, (q.y - 206) / 60) * 0.9 })
		}
		p.line(body, c.ink, 3.4)
		p.line("M346 146C364 172 364 220 344 250", c.ink, 3.4)
		p.line("M334 158C348 180 348 214 332 240", c.ink, 2, 0.8)
		p.disc(318, 186, 11, c.light)
		p.disc(318, 186, 6, c.ink)
		p.line("M288 204C300 208 310 209 320 206", c.ink, 3)
		p.fill("M372 206C392 200 412 208 420 222C404 230 384 226 372 206Z", c.main)
		p.line("M378 208C392 210 404 214 414 221M376 206C392 204 404 208 416 216", c.ink, 1.6, 0.8)
		for slice in [(500, 278, 30), (456, 302, 25)] as [(CGFloat, CGFloat, CGFloat)] {
			p.disc(slice.0, slice.1, slice.2, c.third)
			p.disc(slice.0, slice.1, slice.2 * 0.84, c.light)
			for k in 0..<8 {
				p.at(slice.0, slice.1, turn: CGFloat(k) * 45 + 10) {
					let wedge = "M\(slice.2 * 0.14) 0L\(slice.2 * 0.7) \(-slice.2 * 0.24)Q\(slice.2 * 0.84) 0 \(slice.2 * 0.7) \(slice.2 * 0.24)Z"
					p.fill(wedge, c.third)
					p.glowFill(wedge, c.spark, reach: 4)
				}
			}
		}
		p.at(168, 196) {
			let fork = "M-26 -132V-74C-26 -50 -9 -40 -9 -40L-12 132Q0 146 12 132L9 -40C9 -40 26 -50 26 -74V-132H17V-78H9.5V-132H0.5V-78H-7V-132H-16V-78Z"
			p.fade(0.22) { p.at(5, 9) { p.fill(fork, c.ink) } }
			p.fill(fork, c.ink)
			p.line("M-4 -30L-6 126", c.light, 2.6, 0.7)
		}
		p.at(688, 196) {
			let knife = "M-10 -134C16 -120 20 -60 16 2L9 6L12 132Q0 146 -12 132L-10 6Z"
			p.fade(0.22) { p.at(5, 9) { p.fill(knife, c.ink) } }
			p.fill(knife, c.ink)
			p.line("M-3 -114C6 -84 8 -40 6 -4M-4 16L-5 126", c.light, 2.6, 0.7)
		}
	}

	/// Halved citrus and leaves, packed edge to edge. The segments glow.
	static let market = CardDesign("market", "Groceries", .foodAndDrink, focus: (300, 190, 1.7), [
		CardColorway("Orange", ground: 0x2f6b56, shade: 0x265a48, line: 0x4f8f78, ink: 0x18332a, main: 0xf08a34, second: 0xffbb62, third: 0x8dbb5a, glow: 0xffa53d, spark: 0xc6ff5a),
		CardColorway("Grapefruit", ground: 0xf4c9a4, shade: 0xecb88c, line: 0xc98a58, ink: 0x3a2418, main: 0xe35d56, second: 0xf79a86, third: 0x5e8f5c, glow: 0xff7a86, spark: 0xaaff7a),
		CardColorway("Lime", ground: 0xf3d766, shade: 0xe9c84a, line: 0xb8962a, ink: 0x2a3318, main: 0x6ba03a, second: 0xb8d86a, third: 0x2f7a5c, glow: 0xb6ff4d, spark: 0x5ff5c8)
	]) { p, c in
		// Three inks on a duplicator, none of them quite lined up.
		p.paper(c.ground)
		p.halftone(box(0, 0, 856, 540), c.shade, gap: 12, angle: 15) { q in 0.12 + 0.5 * (q.x + q.y) / 1400 }
		let off = (x: CGFloat(6), y: CGFloat(-5))
		func leaf(_ x: CGFloat, _ y: CGFloat, _ turn: CGFloat, _ scale: CGFloat) {
			p.at(x, y, turn: turn, scale: scale) {
				let blade = "M0 0C28 -34 34 -92 0 -140C-34 -92 -28 -34 0 0Z"
				p.fill(blade, c.third)
				p.at(5, 4) { p.halftone(blade, c.ink, gap: 8, angle: 45, 0.85) { q in q.x > 0 ? 0.62 : 0.1 }; p.line("M0 12V-126M0 -28L14 -48M0 -58L16 -80M0 -28L-14 -48M0 -58L-16 -80", c.ink, 3) }
				if p.isDark { p.glowLine("M0 0V-120M0 -28L14 -48M0 -58L16 -80M0 -28L-14 -48M0 -58L-16 -80", c.spark, 2.2) }
			}
		}
		func citrus(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ turn: CGFloat) {
			p.halftone(oval(x + r * 0.09, y + r * 0.15, r, r), c.ink, gap: 7, angle: 45, 0.9) { _ in 0.42 }
			p.disc(x, y, r, c.light)
			p.at(off.x, off.y) { p.line(oval(x, y, r * 0.95, r * 0.95), c.main, r * 0.1) }
			let wedges = CGMutablePath(), lit = CGMutablePath()
			for k in 0..<10 {
				let a = r * 0.12, b = r * 0.8, w = r * 0.205
				var place = CGAffineTransform(translationX: x, y: y).rotated(by: (CGFloat(k) * 36 + turn) * .pi / 180)
				let wedge = "M\(a) 0L\(b * 0.86) \(-w)Q\(b * 1.02) \(-w * 0.9) \(b * 1.02) 0Q\(b * 1.02) \(w * 0.9) \(b * 0.86) \(w)Z".cardPath.copy(using: &place)!
				(p.isDark && k % 2 == 0 ? lit : wedges).addPath(wedge)
			}
			p.fill(wedges, c.second); if p.isDark { p.glowFill(lit, c.glow, reach: r * 0.06) }
			p.at(off.x, off.y) { p.halftone(joined([wedges, lit]), c.main, gap: 7.5, angle: 72, 0.95) { q in 0.08 + pow(hypot(q.x - x, q.y - y) / r, 2) * 1.15 } }
		}
		leaf(470, 210, 32, 1.1); leaf(438, 330, 118, 1); leaf(94, 110, -52, 1); leaf(700, 330, -10, 1.15); leaf(560, 60, 78, 0.9); leaf(180, 400, 200, 0.8)
		citrus(296, 186, 146, 12); citrus(622, 130, 108, 0); citrus(806, 300, 96, 20); citrus(72, 330, 104, 8); citrus(534, 372, 92, 4); citrus(70, 30, 66, 18)
		leaf(420, 72, -40, 0.75); leaf(738, 214, 60, 0.8); leaf(190, 330, 40, 0.75)
		for (x, y, r) in [(452, 268, 17), (478, 292, 13), (720, 52, 15), (196, 24, 14), (690, 420, 16)] as [(CGFloat, CGFloat, CGFloat)] {
			p.disc(x, y, r, c.second); p.at(off.x * 0.6, off.y * 0.6) { p.halftone(oval(x, y, r, r), c.main, gap: 6, angle: 72) { q in 0.4 + (q.x - x + q.y - y) / r * 0.3 } }
		}
	}
}
