import CoreGraphics

enum CreditCards {
	static let all = [truth, facets, nightFlight, mended, feather, aurora, copper]

	/// Veritas, with the mirror she never needed. After dark she is where the old story puts her: at the bottom of a well.
	static let truth = CardDesign("truth", "Truth", .credit, focus: (426, 170, 2.6), [
		CardColorway("Silver", ground: 0xd3d7da, shade: 0xc2c8cc, line: 0x838d95, ink: 0x2a3138, light: 0xf8fafa, main: 0x5d6a75, second: 0xe6e9ea, third: 0xb4bcc2, glow: 0xb9f4ff, spark: 0xffd98a),
		CardColorway("Gold", ground: 0xdfc27c, shade: 0xd0b065, line: 0x94732c, ink: 0x3a2a10, light: 0xfdf6df, main: 0x7d5e24, second: 0xf0dda8, third: 0xc49e4a, glow: 0xffe27a, spark: 0x8af6e6),
		CardColorway("Rose gold", ground: 0xe3bdaa, shade: 0xd6a993, line: 0xa06a55, ink: 0x41231f, light: 0xfdf3ec, main: 0x8a4f42, second: 0xf2d9cb, third: 0xc98e78, glow: 0xffc0a8, spark: 0x9dffe0)
	]) { p, c in
		p.paper(c.ground)
		p.engrave(box(0, 0, 856, 540), c.line, gap: 7, 0.8, step: 8, bend: { q in 9 * sin(q.x / 34) * sin(q.y / 60) + 5 * sin(q.x / 17 + q.y / 40) }, weight: { q in 0.2 + 0.12 * sin(q.x / 80 + q.y / 50) })
		let cut = p.isDark ? c.line : c.ink
		let frame = box(22, 22, 812, 352, 20), inner = box(64, 64, 728, 268, 10)
		let ringed = joined([frame, inner])
		p.fill(ringed, c.shade, 1, evenOdd: true)
		for y in [43, 353] as [CGFloat] {
			p.lace(64, y, length: 728, swing: 13, period: 45.5, strands: 5, cut, 1.5, 0.85)
			p.lace(64, y, length: 728, swing: 5, period: 22.75, strands: 2, cut, 1.2, 0.7)
		}
		for x in [43, 813] as [CGFloat] {
			p.at(x, 64, turn: 90) {
				p.lace(0, 0, length: 268, swing: 13, period: 44.7, strands: 5, cut, 1.5, 0.85)
				p.lace(0, 0, length: 268, swing: 5, period: 22.35, strands: 2, cut, 1.2, 0.7)
			}
		}
		p.line(frame, c.ink, 3); p.line(box(28, 28, 800, 340, 16), c.ink, 1.2)
		p.line(inner, c.ink, 2.4)
		p.glowLine(frame, c.glow, 2)
		for (x, y) in [(62, 62), (794, 62), (62, 334), (794, 334)] as [(CGFloat, CGFloat)] {
			p.disc(x, y, 37, c.second); p.ring(x, y, 37, c.ink, 2.6)
			p.rosette(x, y, radius: 21, swing: 11, petals: 9, turns: 6, c.ink, 1.1, 0.9)
			p.disc(x, y, 7, c.ink); p.glowFill(oval(x, y, 6, 6), c.spark, reach: 12)
		}
		for s in [-1, 1] as [CGFloat] {
			p.rosette(428 + s * 236, 198, radius: 56, swing: 30, petals: 12, turns: 8, cut, 1.1, 0.75)
			p.rosette(428 + s * 236, 198, radius: 24, swing: 12, petals: 8, turns: 5, cut, 1.2, 0.9)
			p.glowLine(oval(428 + s * 236, 198, 88, 88), c.glow, 1.6)
		}
		let plate = oval(428, 198, 122, 154)
		p.fill(oval(428, 198, 138, 170), c.second); p.line(oval(428, 198, 138, 170), c.ink, 2.6)
		p.line(oval(428, 198, 130, 162), c.ink, 8, 0.8, dash: [2, 3.4], round: false)
		p.fill(plate, c.light)
		if p.isDark { p.fill(plate, c.ground) }
		p.clip(plate) {
			veritas(p, c, plate)
		}
		p.line(plate, c.ink, 3.4)
	}

	private static func veritas(_ p: CardPen, _ c: CardTints, _ plate: CGPath) {
		let sky = CGPoint(x: 405, y: 155), night = p.isDark
		if night {
			// Looking up the well: rings of stone, and a coin of sky.
			p.fill(plate, c.ink)
			for ring in 0..<7 {
				let near = 88 + CGFloat(ring) * 24, count = 14 + ring * 3
				for k in 0..<count {
					let a = (CGFloat(k) + (ring % 2 == 0 ? 0 : 0.5)) / CGFloat(count) * 2 * .pi, b = a + 2 * .pi / CGFloat(count) * 0.93
					let stone = CGMutablePath()
					stone.addArc(center: sky, radius: near + 21, startAngle: a, endAngle: b, clockwise: false)
					stone.addArc(center: sky, radius: near, startAngle: b, endAngle: a, clockwise: true)
					stone.closeSubpath()
					p.fill(stone, c.line.mixed(0.34, into: c.shade).mixed(max(0.3, 1 - Double(ring) * 0.12), into: c.ink))
				}
			}
			p.disc(sky.x, sky.y, 84, c.ground); p.glowLine(oval(sky.x, sky.y, 84, 84), c.glow, 2.4)
			for (x, y, r) in [(442, 86, 1.5), (464, 108, 1.7), (473, 126, 1.3), (469, 148, 1.6), (480, 164, 1.3), (426, 80, 1.2)] as [(CGFloat, CGFloat, CGFloat)] { p.disc(x, y, r, c.light) }
			p.glowFill(star(449, 98, 5, points: 4, waist: 0.24), c.spark, reach: 4)
		} else {
			p.engrave(plate, c.main, gap: 6, 0.8, step: 8, weight: { q in 0.52 - (q.y - 44) / 560 })
			p.disc(sky.x, sky.y, 84, c.light)
			p.rays(sky.x, sky.y, count: 36, c.main, 0.55, share: 0.3, from: 66, to: 82)
			p.ring(sky.x, sky.y, 84, c.ink, 2)
		}
		// Drawn at two and a half times the size, with her face 300 tall and her eye level with the glass.
		p.at(372, 116, scale: 0.4) { bust(p, c); mirror(p, c); face(p, c); hair(p, c) }
	}

	private static func bust(_ p: CardPen, _ c: CardTints) {
		let skin = c.light, cut = c.ink
		let neck = "M156 300C154 330 148 366 152 400C154 424 168 440 194 450C236 464 268 486 284 530L300 640H-200L-186 540C-172 490 -138 462 -88 448C-32 432 4 404 14 352L20 180L120 180Z"
		p.fill(neck, skin)
		// Shade under the jaw and round the back of the neck.
		p.strands("M154 322C120 330 60 300 16 250", "M150 424C110 420 50 408 -6 402", count: 15, cut, 5.4, 0.9) { s, t in min(1, (1 - t) * 0.75 + max(0, s - 0.45) * 0.9) * (0.25 + 0.75 * s) }
		p.strands("M-30 436C40 452 110 456 176 446", "M-60 500C40 520 150 520 262 500", count: 6, cut, 3.4, 0.7) { s, _ in 0.7 * sin(.pi * s) }
		p.line("M156 306C154 332 148 366 152 400C154 424 168 440 194 450C236 464 268 486 284 530", cut, 5)
		p.line("M14 352C4 404 -32 432 -88 448", cut, 5)
		// The gown hangs from both shoulders.
		let gown = "M-96 446C-60 500 0 540 70 548C130 540 186 506 218 458C258 470 278 500 288 540L306 660H-220L-190 540C-176 490 -146 460 -96 446Z"
		p.fill(gown, c.second)
		p.strands("M-96 446C-60 500 0 540 70 548C130 540 186 506 218 458", "M-196 600C-120 660 0 700 70 700C150 700 240 660 300 600", count: 9, cut, 7, 0.9) { s, _ in 0.35 + 0.65 * abs(sin(3 * .pi * s)) }
		p.line("M-96 446C-60 500 0 540 70 548C130 540 186 506 218 458", cut, 12); p.line("M-96 446C-60 500 0 540 70 548C130 540 186 506 218 458", c.light, 5)
		p.line("M218 458C258 470 278 500 288 540L306 660", cut, 5)
		p.disc(212, 466, 19, c.third); p.ring(212, 466, 19, cut, 5); p.disc(212, 466, 6, cut)
	}

	private static func mirror(_ p: CardPen, _ c: CardTints) {
		let skin = c.light, cut = c.ink, night = p.isDark
		p.at(362, 116, turn: 7) {
			let stem = "M-9 84C-6 100 -13 108 -12 122L-9 210C-8 222 -14 226 -14 236C-14 248 14 248 14 236C14 226 8 222 9 210L12 122C13 108 6 100 9 84Z"
			p.fill(stem, c.third); p.line(stem, cut, 5); p.line("M-12 116H12", cut, 4)
			p.fill(oval(0, 0, 62, 88), c.third); p.line(oval(0, 0, 62, 88), cut, 5.5)
			p.line(oval(0, 0, 54, 80), cut, 7, 0.75, dash: [4, 7], round: false)
			let glass = oval(0, 0, 45, 71)
			p.fill(glass, night ? c.ground : c.light)
			if night {
				p.fill(glass, c.glow, 0.3); p.glowLine(glass, c.glow, 4)
				p.glowFill(star(0, 0, 40, points: 4, waist: 0.17), c.spark, reach: 16); p.at(0, 0, turn: 45) { p.glowFill(star(0, 0, 17, points: 4, waist: 0.3), c.spark, reach: 8) }
			} else {
				p.clip(glass) {
					p.strands("M-60 -34C-30 -50 10 -72 40 -96", "M-60 100C-20 80 30 40 62 0", count: 17, c.main, 5, 0.85) { s, t in 0.75 * max(0, abs(t - 0.42) - 0.12) + 0.12 }
				}
				p.line(glass, cut, 4)
			}
		}
		// Her hand round the stem, and the forearm up to it.
		let arm = "M262 660C290 560 312 470 322 396C318 372 320 350 330 334L388 322C392 346 392 376 382 400C376 480 380 580 384 660Z"
		p.fill(arm, skin)
		p.strands("M384 356C376 430 374 540 380 650", "M352 380C344 440 336 540 330 650", count: 7, cut, 5, 0.85) { s, t in (1 - t) * min(1, s * 3) }
		p.line("M262 660C290 560 312 470 322 396C318 372 322 352 332 340M384 660C380 580 376 480 382 400C392 376 390 350 386 328", cut, 5)
		for (i, y) in ([262, 284, 306, 327] as [CGFloat]).enumerated() {
			let long: CGFloat = [40, 44, 43, 36][i]
			p.at(331 - CGFloat(i) * 1.5, y, turn: -8) { p.fill(box(0, 0, long, 24, 12), skin); p.line(box(0, 0, long, 24, 12), cut, 4.6) }
		}
		let thumb = "M384 330C392 300 386 272 366 250C356 240 342 246 348 258C358 276 362 296 356 318Z"
		p.fill(thumb, skin); p.line("M386 330C394 300 386 272 366 250C356 240 342 246 348 258C356 272 360 284 359 298", cut, 4.6)
	}

	private static func face(_ p: CardPen, _ c: CardTints) {
		let skin = c.light, cut = c.ink
		let front = "M192 -6C202 20 207 48 208 74C209 88 210 97 213 106C220 126 231 150 240 170C243 177 240 184 233 186C225 188 218 191 214 195C213 201 215 206 219 211C225 215 226 221 221 226C218 228 216 229 215 230C219 232 223 236 221 242C219 248 212 250 210 255C209 262 213 267 213 275C212 290 202 301 186 305"
		let head = front + "C166 309 140 304 120 288C104 274 94 254 88 232L40 200L60 20L150 -40Z"
		p.fill(head, skin)
		p.clip(head) {
			// Along the jaw, under the cheekbone, down from the temple and beside the nose.
			p.strands("M206 298C178 312 140 308 114 284C96 264 90 240 86 212", "M186 276C166 280 148 268 133 247C122 229 117 210 115 188", count: 8, cut, 4.4, 0.85) { s, t in pow(1 - t, 1.2) * min(1, s * 4) * 0.9 }
			p.strands("M108 168C116 196 134 220 164 236", "M120 160C132 184 148 204 176 218", count: 4, cut, 3.4, 0.75) { s, t in (1 - t * 0.6) * sin(.pi * s) * 0.8 }
			p.strands("M192 8C168 22 146 50 136 84C130 112 124 140 118 166", "M202 34C182 44 166 66 158 92C150 118 142 142 134 164", count: 5, cut, 3.8, 0.8) { s, t in (1 - t) * min(1, s * 3) * 0.95 }
			p.strands("M203 102C204 120 210 146 218 166", "M193 110C196 127 201 147 207 162", count: 4, cut, 3, 0.75) { s, t in sin(.pi * min(1, s * 1.1)) * (0.9 - t * 0.4) }
		}
		p.line(front + "C166 309 140 304 120 288", cut, 5)
		// The eye is a wedge seen from the side: a heavy lid, the ball bulging in front, and an iris that is nearly a line.
		p.fill("M190 118C176 113 160 118 148 132C160 141 176 143 187 139C191 132 192 125 190 118Z", 0xffffff, p.isDark ? 0.35 : 0.8)
		p.fill("M190.5 117C182 117 177 123 177.4 130C178 137 182 141 187 140C191 133 192 125 190.5 117Z", cut)
		p.fill(oval(185.4, 124.6, 2, 2.8), skin)
		p.fill("M196 116C184 106 164 109 142 134C160 119 176 115 191 120.5Z", cut)
		p.line("M187 139.6C176 143.5 162 141.5 150 134", cut, 2.6)
		p.line("M190 105C178 98 162 102 148 118", cut, 2.4, 0.85)
		p.fill("M204 82C188 70 164 72 142 90C164 80 186 80 202 87Z", c.main); p.line("M204 82C188 70 164 72 142 90", cut, 2, 0.7)
		// Nostril, lips and the corner of a smile that hasn't happened yet.
		p.fill("M220 185C218 179 212 177 208 181C211 182.5 216 184.5 220 185Z", cut)
		p.line("M209 191C201 188 200 177 205 169", cut, 2.6)
		p.fill("M215 230C206 228 198 229.6 189 228C197 223.6 205 220 211 219.4C216 218 222 220.6 220 226Z", c.third, 0.7)
		p.fill("M215 230C208 232 200 232 191 230.6C197 239 205 245 212 246C219 245 222 237 215 230Z", c.third, 0.45)
		p.line("M215.6 230C207 228.6 197 232 185 225.6", cut, 2.6)
	}

	private static func hair(_ p: CardPen, _ c: CardTints) {
		let cut = c.ink, pale = c.second
		// A lock that got away.
		p.fill("M-26 200C-40 246 -10 270 -22 308C-34 340 -10 356 -26 392C10 372 24 348 16 318C10 290 38 270 20 206Z", c.main)
		p.strands("M-26 204C-40 246 -10 270 -22 308C-34 340 -10 356 -26 392", "M20 206C38 270 10 290 16 318C24 348 10 372 -26 392", count: 5, pale, 5) { s, _ in 0.35 + 0.5 * sin(.pi * s) }
		p.line("M-26 200C-40 246 -10 270 -22 308C-34 340 -10 356 -26 392C10 372 24 348 16 318C10 290 38 270 20 206", cut, 4.6)
		// The ear, half under the hair.
		p.fill(oval(94, 196, 15, 24), c.light); p.line("M106 184C112 202 106 220 94 221C84 221 78 210 78 198", cut, 4.4); p.line("M98 192C101 202 98 210 92 212", cut, 2.6)
		p.disc(93, 236, 9, c.third); p.ring(93, 236, 9, cut, 3.6); p.glowFill(oval(93, 236, 7, 7), c.spark, reach: 12)
		// The knot at the back.
		p.disc(-92, 176, 52, c.main)
		p.strands("M-46 146C-86 104 -158 142 -136 196C-120 236 -58 228 -50 190", "M-66 168C-88 146 -122 166 -112 190C-104 208 -76 206 -76 188", count: 5, pale, 4.6) { s, _ in 0.3 + 0.6 * sin(.pi * s) }
		p.ring(-92, 176, 52, cut, 5)
		let cap = "M196 -2C196 -24 178 -46 150 -60C108 -84 48 -92 0 -74C-60 -52 -98 4 -96 64C-95 100 -88 124 -74 146C-60 172 -34 200 0 212C70 212 98 180 108 160C124 140 118 116 130 100C144 82 138 62 148 44C160 22 182 18 196 -2Z"
		p.fill(cap, c.main)
		p.clip(cap) {
			p.strands("M130 -66C70 -100 -110 -90 -96 64C-92 110 -80 134 -66 156", "M12 160C0 176 -20 184 -36 186C-48 186 -56 182 -62 178", count: 15, pale, 7) { s, t in 0.25 + 0.55 * abs(sin(3.1 * .pi * s + t * 5)) }
			p.strands("M194 0C182 18 160 22 148 44C138 62 144 82 130 100C118 116 124 140 108 160C98 180 70 212 8 212", "M190 -16C178 -36 160 -52 142 -60C118 -50 104 -18 84 10C68 38 62 64 46 94C32 130 24 176 12 206", count: 12, pale, 6.4) { s, t in 0.28 + 0.6 * abs(sin(2.6 * .pi * s + t * 4)) }
			p.strands("M194 0C182 18 160 22 148 44C138 62 144 82 130 100C118 116 124 140 108 160C98 180 70 212 8 212", "M190 -16C178 -36 160 -52 142 -60C118 -50 104 -18 84 10C68 38 62 64 46 94C32 130 24 176 12 206", count: 5, cut, 4, 0.9) { s, _ in sin(.pi * s) }
			p.strands("M130 -66C70 -100 -110 -90 -96 64C-92 110 -80 134 -66 156", "M12 160C0 176 -20 184 -36 186C-48 186 -56 182 -62 178", count: 5, cut, 4, 0.9) { s, _ in sin(.pi * s) }
			let band = "M140 -70C100 -42 54 16 32 76C16 122 8 168 6 216"
			p.line(band, cut, 24); p.line(band, c.light, 16); p.line(band, cut, 2.4, 0.8)
		}
		p.line(cap, cut, 5)
	}

	/// A cut stone seen from straight above, too big for the card.
	static let facets = CardDesign("facets", "September stone", .credit, focus: (428, 190, 1.5), [
		CardColorway("Deep blue", ground: 0x0f2a5c, shade: 0x163a7c, line: 0x5f97dc, ink: 0x06112c, light: 0xeaf5ff, main: 0x1f57b0, second: 0x3f86dc, third: 0x9dcbf5, glow: 0x7df0ff, spark: 0xc99aff),
		CardColorway("Green", ground: 0x0c3f35, shade: 0x125446, line: 0x5bb89a, ink: 0x04201a, light: 0xeefcf4, main: 0x1b7a62, second: 0x3ba685, third: 0xa5e0c4, glow: 0x9dffb0, spark: 0x7dd8ff),
		CardColorway("Pink", ground: 0x9c2f68, shade: 0xb8447e, line: 0xf0a4c8, ink: 0x430e2b, light: 0xfff0f7, main: 0xd45596, second: 0xea82b4, third: 0xffc6e0, glow: 0xff9ed4, spark: 0xffd66b)
	]) { p, c in
		p.paper(c.ground)
		let x: CGFloat = 428, y: CGFloat = 192, n = 12
		p.engrave(box(0, 0, 856, 540), c.line, gap: 8, angle: 32, 0.4, step: 14, weight: { q in 0.12 + 0.1 * sin(q.x / 70) })
		func at(_ r: CGFloat, _ step: CGFloat) -> CGPoint { let a = (step / CGFloat(n) * 2 - 0.5) * .pi; return CGPoint(x: x + r * cos(a), y: y + r * sin(a)) }
		let tones = [c.ink, c.shade, c.main, c.second, c.third]
		let light: CGFloat = -2.2
		func facet(_ points: [CGPoint], _ lift: CGFloat, _ seed: Int) {
			let shape = poly(points), mx = points.map(\.x).reduce(0, +) / CGFloat(points.count), my = points.map(\.y).reduce(0, +) / CGFloat(points.count)
			let a = atan2(my - y, mx - x)
			let glint: [CGFloat] = [0, 0.32, -0.18, 0.14, -0.3, 0.22, -0.08]
			let bright = min(max(0.42 + 0.34 * cos(a - light) + glint[seed % 7] + lift, 0), 0.99)
			p.fill(shape, tones[Int(bright * 5)])
			p.engrave(shape, bright > 0.6 ? c.main : c.third, gap: 6, angle: a * 180 / .pi + (seed % 2 == 0 ? 90 : 28), 0.62, step: 9, weight: { q in 0.1 + 0.34 * abs(sin((q.x + q.y) / 90 + CGFloat(seed))) })
		}
		for i in 0..<n {
			let s = CGFloat(i)
			facet([at(470, s), at(470, s + 0.5), at(286, s)], -0.12, i * 3)
			facet([at(470, s + 0.5), at(470, s + 1), at(286, s + 1)], -0.02, i * 5 + 1)
			facet([at(286, s), at(470, s + 0.5), at(286, s + 1), at(196, s + 0.5)], 0.04, i * 2 + 3)
			facet([at(286, s), at(196, s + 0.5), at(124, s), at(196, s - 0.5)], 0.1, i * 4 + 2)
			facet([at(196, s + 0.5), at(124, s), at(124, s + 1)], 0.02, i * 3 + 4)
		}
		let table = poly((0..<n).map { at(124, CGFloat($0)) })
		p.fill(table, c.second)
		p.clip(table) {
			for i in 0..<n where i % 2 == 0 { p.fill(poly([CGPoint(x: x, y: y), at(140, CGFloat(i)), at(140, CGFloat(i) + 1)]), i % 4 == 0 ? c.third : c.main, 0.8) }
			p.engrave(table, c.light, gap: 7, angle: -32, 0.5, step: 9, weight: { q in max(0, 0.6 - hypot(q.x - 380, q.y - 140) / 130) })
			p.rosette(x, y, radius: 48, swing: 22, petals: 12, turns: 5, c.light, 1.2, 0.7)
		}
		let edges = CGMutablePath()
		for i in 0..<n {
			let s = CGFloat(i)
			edges.addLines(between: [at(124, s), at(124, s + 1), at(196, s + 0.5), at(124, s), at(196, s - 0.5)])
			edges.addLines(between: [at(196, s + 0.5), at(286, s), at(196, s - 0.5)])
			edges.addLines(between: [at(286, s), at(470, s + 0.5), at(286, s + 1)])
			edges.move(to: at(286, s)); edges.addLine(to: at(470, s))
		}
		p.line(edges, c.light, 1.7, 0.75)
		p.glowLine(poly((0..<n).map { at(124, CGFloat($0)) }), c.spark, 2.4)
		if p.isDark {
			for i in stride(from: 0, to: n, by: 2) { p.glowLine("M\(at(124, CGFloat(i)).x) \(at(124, CGFloat(i)).y)L\(at(286, CGFloat(i)).x) \(at(286, CGFloat(i)).y)L\(at(470, CGFloat(i) + 0.5).x) \(at(470, CGFloat(i) + 0.5).y)", i % 4 == 0 ? c.glow : c.spark, 2) }
		}
		for (sx, sy, r) in [(286, 74, 26), (600, 96, 16), (548, 308, 12)] as [(CGFloat, CGFloat, CGFloat)] {
			p.fill(star(sx, sy, r, points: 4, waist: 0.16), c.light); p.glowFill(star(sx, sy, r, points: 4, waist: 0.16), 0xffffff, reach: 9)
		}
	}

	/// The edge of the world from a window seat, and one small plane across the moon.
	static let nightFlight = CardDesign("night-flight", "Red-eye", .credit, focus: (560, 150, 1.8), [
		CardColorway("Midnight blue", ground: 0x14365c, shade: 0x1b4470, line: 0x4f82b4, ink: 0x081a30, light: 0xf1f7fb, main: 0x2a6a9e, second: 0xe5ecf0, third: 0xf2c879, glow: 0xffe27a, spark: 0x7df0ff),
		CardColorway("Graphite", ground: 0x33363c, shade: 0x3f434a, line: 0x858b95, ink: 0x15171b, light: 0xf6f5f1, main: 0x6b717c, second: 0xe9e7e0, third: 0xe3b56a, glow: 0xffd66b, spark: 0x9dd8ff),
		CardColorway("Dusk", ground: 0x5a3a6e, shade: 0x6a477e, line: 0xb48bc4, ink: 0x25143a, light: 0xfff5ee, main: 0xd9756a, second: 0xf8e4d6, third: 0xf6b967, glow: 0xffd98a, spark: 0x8affe0)
	]) { p, c in
		p.paper(c.ground, lamp: 0.65)
		p.engrave(box(0, 0, 856, 540), c.line, gap: 4.6, angle: 90, 0.42, step: 26, weight: { q in 0.16 + 0.1 * sin(q.x / 31) + 0.08 * sin(q.x / 7.3) })
		p.disc(576, 146, 104, c.second)
		p.engraveBall(576, 146, 104, c.line, gap: 6, 0.75)
		for (x, y, r) in [(546, 110, 17), (600, 172, 24), (616, 104, 10), (538, 184, 11), (570, 214, 7)] as [(CGFloat, CGFloat, CGFloat)] { p.disc(x, y, r, c.line, 0.32); p.line("M\(x - r) \(y)A\(r) \(r) 0 0 1 \(x + r) \(y)", c.line, 2, 0.6) }
		p.glowFill(oval(576, 146, 104, 104), c.glow.mixed(0.5, into: 0xffffff), reach: 34)
		if p.isDark { p.engraveBall(576, 146, 104, c.third, gap: 6, 0.5) }
		p.stars(CGRect(x: 20, y: 14, width: 820, height: 250), count: 60, seed: 21, c.second, glow: c.spark, size: 8) { x, y in hypot(x - 576, y - 146) > 122 }
		let core = CGPoint(x: 300, y: 1290)
		for (i, r) in ([1040, 1020, 1002, 988] as [CGFloat]).enumerated() { p.disc(core.x, core.y, r, c.main, 0.18 + 0.1 * CGFloat(i)) }
		p.glowLine(oval(core.x, core.y, 988, 988), c.spark, 3)
		p.disc(core.x, core.y, 978, c.ink)
		let world = oval(core.x, core.y, 978, 978)
		p.clip(box(0, 0, 856, 540)) {
			let lines = CGMutablePath()
			var r: CGFloat = 970
			var step: CGFloat = 3.4
			while r > 720 { lines.addEllipse(in: CGRect(x: core.x - r, y: core.y - r, width: r * 2, height: r * 2)); r -= step; step *= 1.09 }
			p.line(lines, c.main, 1.7, 0.75)
			for i in 0..<21 { let a = -CGFloat.pi / 2 + (CGFloat(i) - 10) * 0.055; p.line("M\(core.x + 978 * cos(a)) \(core.y + 978 * sin(a))L\(core.x + 700 * cos(a)) \(core.y + 700 * sin(a))", c.main, 1.4, 0.5) }
		}
		var dice = CardDice(8)
		p.clip(world) {
			for (tx, ty, spread) in [(170, 352, 74), (420, 366, 96), (650, 392, 70)] as [(CGFloat, CGFloat, CGFloat)] {
				for _ in 0..<34 {
					let a = dice.roll(0, 6.28), r = dice.roll() * dice.roll() * spread
					let q = oval(tx + r * cos(a) * 1.5, ty + r * sin(a) * 0.34, 2.4, 1.7)
					p.fill(q, c.third); p.glowFill(q, c.glow, reach: 5)
				}
			}
		}
		p.fill("M-10 172L480 128L480 136L-10 196Z", c.light, 0.26)
		p.fill("M-10 192L476 138L476 142L-10 206Z", c.light, 0.4)
		p.at(560, 124, turn: -6) {
			let plane = "M-86 2C-86 -6 -70 -10 -50 -10H40C66 -10 84 -4 86 2C84 8 66 12 40 12H-50C-70 12 -86 8 -86 2Z"
			p.fill("M-14 4L-46 56H-24L34 6Z", c.ink); p.fill("M-10 -6L-26 -40H-10L30 -8Z", c.ink)
			p.fill("M-84 0L-96 -34H-76L-52 -6Z", c.ink)
			p.fill(plane, c.ink)
			p.line("M-56 -1H54", c.third, 3.4, dash: [4, 5], round: false); p.glowLine("M-56 -1H54", c.glow, 3.4, dash: [4, 5])
			p.disc(-40, 52, 2.4, c.third); p.glowFill(oval(-40, 53, 3, 3), 0xff6a6a, reach: 12)
			p.glowFill(oval(-22, -38, 3, 3), 0x7dffa0, reach: 12)
		}
	}

	/// A black bowl put back together with gold. The repair is the best part of it.
	static let mended = CardDesign("mended", "Golden repair", .credit, focus: (428, 194, 1.9), [
		CardColorway("Black", ground: 0x24262b, shade: 0x2e3137, line: 0x6d737e, ink: 0x0d0e11, light: 0xf4f1e8, main: 0x3a3e46, second: 0xe2b34d, third: 0xf6d98c, glow: 0xffd45a, spark: 0x7df0ff),
		CardColorway("Celadon", ground: 0xb9d3c4, shade: 0xa6c5b4, line: 0x6d9883, ink: 0x1d332a, light: 0xf8fbf3, main: 0x7fae98, second: 0xb8862b, third: 0xe6c267, glow: 0xffe27a, spark: 0xff9ad0),
		CardColorway("Cobalt", ground: 0xe9e4d8, shade: 0xdbd4c4, line: 0xa39b87, ink: 0x1a2148, light: 0xfdfbf5, main: 0x2c4a9e, second: 0xbf8d2f, third: 0xe9c569, glow: 0xffdf6b, spark: 0x9dffe0)
	]) { p, c in
		let x: CGFloat = 428, y: CGFloat = 194
		p.paper(c.ground)
		p.engrave(box(0, 0, 856, 540), c.line, gap: 9, angle: 0, 0.55, step: 9, bend: { q in 26 * exp(-pow((q.x - 428) / 260, 2)) * sin(q.y / 52) + 5 * sin(q.x / 66) }, weight: { q in 0.12 + 0.07 * sin(q.x / 90 + q.y / 37) })
		p.fade(0.4) { p.disc(x + 13, y + 20, 178, c.ink) }
		p.disc(x, y, 178, c.main)
		let rings = CGMutablePath()
		for r in stride(from: CGFloat(20), to: 150, by: 6.4) { rings.addPath(polar(x, y, steps: 160) { r + 1.6 * sin($0 * 5 + r / 9) + 1.2 * sin($0 * 9 - r / 14) }) }
		p.engrave(oval(x, y, 178, 178), c.ink, gap: 6, angle: 38, 0.9, step: 7, bend: { q in 0.0009 * (pow(q.x - x, 2) + pow(q.y - y, 2)) }, weight: { q in max(0, ((x - q.x) + (y - q.y)) / 260 + 0.32) })
		p.line(rings, c.line, 1.6, 0.8)
		p.ring(x, y, 170, c.ink, 16); p.ring(x, y, 171, c.line, 2.2, 0.9)
		p.line("M296 118A152 152 0 0 1 398 45", c.light, 7, 0.85); p.line("M288 134A156 156 0 0 1 290 130", c.light, 7, 0.85)
		p.ring(x, y, 60, c.ink, 3); p.disc(x, y, 34, c.ink); p.rosette(x, y, radius: 19, swing: 9, petals: 8, turns: 4, c.line, 1.3)
		let seams = "M-20 92L74 118L138 96L206 142L262 138L330 176L372 164L424 206L466 172L524 184L566 132L640 110L700 128L776 82L880 96M424 206L410 262L440 318L424 372L446 440L430 560M330 176L304 232L322 290L280 336L296 420L250 560M524 184L560 238L548 296L600 344L640 420L700 560M262 138L276 86L252 40L270 -20M566 132L556 76L584 30L576 -20M206 142L170 210L188 262L120 330L-20 372M640 110L690 178L676 236L760 286L880 300M410 262L356 282L322 290M560 238L608 230L676 236"
		p.line(seams, c.ink, 13, 0.55)
		p.line(seams, c.second, 7.5)
		p.line(seams, c.third, 2.6)
		p.glowLine(seams, c.glow, 4)
		for (sx, sy, r) in [(424, 206, 12), (330, 176, 9), (524, 184, 9), (566, 132, 10), (206, 142, 9), (640, 110, 9), (410, 262, 8), (560, 238, 8), (322, 290, 8), (676, 236, 8)] as [(CGFloat, CGFloat, CGFloat)] {
			p.fill(polar(sx, sy, steps: 24) { r + 2.4 * sin($0 * 3 + sx) }, c.second); p.disc(sx - 2, sy - 2, r * 0.4, c.third)
			p.glowFill(oval(sx, sy, r * 0.8, r * 0.8), c.glow, reach: 13)
		}
		p.clip(oval(x, y, 160, 160)) {
			for (kx, ky, turn, ink) in [(372, 118, 30, c.spark), (498, 262, 205, c.glow)] as [(CGFloat, CGFloat, CGFloat, CardInk)] {
				p.at(kx, ky, turn: turn) { p.glowLine("M-34 0C-18 -16 10 -15 26 -2C34 -12 42 -14 48 -12C44 -4 44 4 48 12C40 12 34 8 26 2C10 15 -18 16 -34 0ZM-8 -11C-6 -20 4 -22 10 -20L8 -10M-10 11C-8 18 0 20 6 19", ink, 2.4) }
			}
		}
	}

	/// A plain white card with one feather on it.
	static let feather = CardDesign("feather", "Featherweight", .credit, focus: (450, 180, 1.9), [
		CardColorway("White", ground: 0xf4f4f2, shade: 0xe8e8e5, line: 0xbfc1c2, ink: 0x33373b, light: 0xffffff, main: 0x6f7a83, second: 0xd9dcdd, third: 0xe1734f, glow: 0x7df0ff, spark: 0xff8fc8),
		CardColorway("Jay", ground: 0xeef3f6, shade: 0xdfe8ed, line: 0xafc3cf, ink: 0x182a44, light: 0xffffff, main: 0x2c6fb2, second: 0xbcd8ea, third: 0x163a6b, glow: 0x7dd8ff, spark: 0xfff08a),
		CardColorway("Flamingo", ground: 0xf9efec, shade: 0xf3e0db, line: 0xdcb8b0, ink: 0x4a1f2c, light: 0xffffff, main: 0xe0697a, second: 0xf6c6c0, third: 0xb23a56, glow: 0xff9ab8, spark: 0x9dffe0)
	]) { p, c in
		p.paper(c.ground)
		p.engrave(box(0, 0, 856, 540), c.line, gap: 4.4, angle: 90, 0.5, step: 30, weight: { q in 0.14 + 0.08 * sin(q.x / 27) + 0.06 * sin(q.x / 6.1) })
		let spine: (CGFloat) -> CGPoint = { t in
			let u = 1 - t, a = CGPoint(x: 196, y: 372), b = CGPoint(x: 330, y: 300), d = CGPoint(x: 520, y: 210), e = CGPoint(x: 668, y: 44)
			return CGPoint(x: u * u * u * a.x + 3 * u * u * t * b.x + 3 * u * t * t * d.x + t * t * t * e.x, y: u * u * u * a.y + 3 * u * u * t * b.y + 3 * u * t * t * d.y + t * t * t * e.y)
		}
		func barbs(_ side: CGFloat, count: Int) -> [(CGPath, CGFloat)] {
			(0..<count).map { i in
				let t = 0.17 + 0.83 * CGFloat(i) / CGFloat(count - 1), at = spine(t), next = spine(min(t + 0.01, 1)), back = spine(t - 0.01)
				let a = atan2(next.y - back.y, next.x - back.x)
				let swell = sin(pow((t - 0.12) / 0.9, 0.72) * .pi)
				let reach = (side < 0 ? 92 : 124) * max(0.06, swell) + (i % 9 == 0 ? -14 : 0)
				let lean = a + side * (0.86 - 0.42 * t)
				let tip = CGPoint(x: at.x + reach * cos(lean), y: at.y + reach * sin(lean))
				let mid = CGPoint(x: at.x + reach * 0.55 * cos(lean + side * 0.3), y: at.y + reach * 0.55 * sin(lean + side * 0.3))
				return ("M\(at.x) \(at.y)Q\(mid.x) \(mid.y) \(tip.x) \(tip.y)".cardPath, t)
			}
		}
		p.fade(0.16) { p.at(14, 22) { p.fill(poly((barbs(-1, count: 60) + barbs(1, count: 60).reversed()).map(\.0.currentPoint)), c.ink) } }
		for side in [-1, 1] as [CGFloat] {
			for (path, _) in barbs(side, count: 90) { p.line(path, c.second, 7) }
			for (i, barb) in barbs(side, count: 120).enumerated() {
				let banded = sin(barb.1 * 34) > 0.35
				p.line(barb.0, banded ? c.ink : c.main, i % 3 == 0 ? 2.4 : 1.7, 0.95)
			}
		}
		if p.isDark {
			let rainbow: [CardInk] = [0xff6a8a, 0xffa04d, 0xffe14d, 0x7dff9a, 0x5df0ff, 0x9d9aff, 0xff8ff0]
			for side in [-1, 1] as [CGFloat] {
				for (i, barb) in barbs(side, count: 46).enumerated() { p.glowLine(barb.0, rainbow[min(i * 7 / 46, 6)], 1.9) }
			}
		}
		for k in 0..<16 {
			let at = spine(0.1 + CGFloat(k) * 0.008), s: CGFloat = k % 2 == 0 ? 1 : -1
			p.line("M\(at.x) \(at.y)q\(s * 6 - 8) \(s * 16) \(s * 14 - 22) \(s * 26)", c.main, 1.5, 0.8)
		}
		let quill = CGMutablePath()
		quill.addLines(between: (0...50).map { spine(CGFloat($0) / 50) })
		p.line(quill, c.ink, 6.5); p.line(quill, c.light, 2.6)
		p.disc(196, 372, 4, c.ink)
	}

	/// Ribbons of light over a frozen lake. Someone with antlers has stopped to look.
	static let aurora = CardDesign("aurora", "Wide open", .credit, focus: (428, 170, 1.3), [
		CardColorway("Violet", ground: 0x1d2459, shade: 0x2a3377, line: 0x6d78cf, ink: 0x0c1030, light: 0xf4f3ff, main: 0x3f7fd6, second: 0x8a5fd6, third: 0x57d0c4, glow: 0x7dffc0, spark: 0xd79aff),
		CardColorway("Emerald", ground: 0x113a44, shade: 0x194c57, line: 0x5aa3a6, ink: 0x061b22, light: 0xf1fdf8, main: 0x2f9e78, second: 0x8ed07a, third: 0xe9e27f, glow: 0xb9ff6b, spark: 0x6df6ff),
		CardColorway("Ember", ground: 0x4a1d44, shade: 0x5e2855, line: 0xb8699d, ink: 0x200a22, light: 0xfff3f0, main: 0xe0605e, second: 0xf09a4f, third: 0xf6cf74, glow: 0xffb35a, spark: 0xff8fd0)
	]) { p, c in
		p.paper(c.ground)
		p.stars(CGRect(x: 14, y: 10, width: 830, height: 220), count: 70, seed: 33, c.light, glow: c.glow, size: 7)
		func veil(_ y: @escaping (CGFloat) -> CGFloat, _ height: CGFloat, _ ink: CardInk, _ shift: CGFloat) {
			let shape = CGMutablePath()
			let foot = (0...150).map { CGPoint(x: CGFloat($0) * 6 - 20, y: y(CGFloat($0) * 6 - 20)) }
			shape.addLines(between: foot)
			for q in foot.reversed() { shape.addLine(to: CGPoint(x: q.x + 26, y: q.y - height * (0.72 + 0.28 * sin(q.x / 58 + shift)))) }
			shape.closeSubpath()
			p.engrave(shape, ink, gap: 6, angle: 97, 0.95, step: 6, weight: { q in
				let up = (y(q.x) - q.y) / height
				return max(0, 1 - up) * (0.62 + 0.3 * sin(q.x / 23 + shift)) + 0.04
			})
			let line = graph(from: -20, to: 880, y)
			p.line(line, ink.mixed(0.6, into: c.light), 4, 0.95)
			p.glowLine(line, ink.mixed(0.5, into: c.glow), 3.4)
		}
		veil({ 128 + 30 * sin($0 / 120 + 0.6) - $0 * 0.06 }, 120, c.second, 0)
		veil({ 196 + 40 * sin($0 / 142 + 2.4) - $0 * 0.05 }, 150, c.main, 1.7)
		veil({ 252 + 24 * sin($0 / 96 + 4.2) - $0 * 0.04 }, 110, c.third, 3.1)
		func range(_ base: CGFloat, _ peaks: [(CGFloat, CGFloat)], _ ink: CardInk, snow: Bool) {
			for (x, h) in peaks {
				let w = h * 1.35, top = CGPoint(x: x, y: base - h)
				let whole = "M\(x - w) \(base)L\(x - w * 0.42) \(base - h * 0.52)L\(x - w * 0.3) \(base - h * 0.56)L\(top.x) \(top.y)L\(x + w * 0.34) \(base - h * 0.6)L\(x + w * 0.46) \(base - h * 0.56)L\(x + w) \(base)Z"
				p.fill(whole, ink)
				p.engrave("M\(top.x) \(top.y)L\(x + w * 0.34) \(base - h * 0.6)L\(x + w * 0.46) \(base - h * 0.56)L\(x + w) \(base)H\(x + w * 0.12)L\(x - w * 0.06) \(base - h * 0.5)Z", c.ink, gap: 6, angle: 52, 0.85, step: 8, weight: { _ in 0.6 })
				if snow {
					p.fill("M\(top.x) \(top.y)L\(x + w * 0.2) \(base - h * 0.76)L\(x + w * 0.1) \(base - h * 0.72)L\(x + w * 0.02) \(base - h * 0.8)L\(x - w * 0.08) \(base - h * 0.68)L\(x - w * 0.13) \(base - h * 0.76)L\(x - w * 0.24) \(base - h * 0.66)Z", c.light, p.isDark ? 0.75 : 0.95)
				}
			}
		}
		range(316, [(90, 128), (300, 96), (520, 150), (742, 118)], c.line, snow: true)
		range(322, [(196, 92), (420, 74), (640, 88), (850, 104)], c.shade, snow: true)
		let lake = box(-10, 318, 876, 240)
		p.fill(lake, c.shade)
		p.engrave(lake, c.third, gap: 8, 0.7, step: 10, weight: { q in max(0, 0.5 * sin(q.x / 70 + q.y / 26) * (1 - (q.y - 318) / 240)) })
		p.engrave(lake, c.second, gap: 8, 0.6, step: 10, weight: { q in max(0, 0.42 * sin(q.x / 55 + 2 + q.y / 20)) })
		for (x, h) in [(18, 96), (52, 124), (92, 84), (764, 92), (806, 132), (844, 104)] as [(CGFloat, CGFloat)] {
			p.fill("M\(x) \(338 - h)L\(x + 14) \(338 - h * 0.62)H\(x + 7)L\(x + 21) \(338 - h * 0.3)H\(x + 10)L\(x + 26) 340H\(x - 26)L\(x - 10) \(338 - h * 0.3)H\(x - 21)L\(x - 7) \(338 - h * 0.62)H\(x - 14)Z", c.ink)
		}
		p.fill("M430 352C500 332 590 336 660 352C740 366 800 360 866 350V560H-10V376C120 392 300 380 430 352Z", c.ink)
		p.at(560, 340, scale: 0.92) {
			p.fill("M-46 -56C-40 -66 -16 -66 8 -66C18 -66 26 -76 32 -92L46 -106C50 -110 58 -108 62 -102L78 -92C80 -88 76 -84 70 -84L58 -82C52 -66 46 -52 36 -40L32 4H24L22 -34L16 -32H-24L-30 -20L-28 4H-36L-40 -24C-48 -34 -50 -48 -46 -56Z", c.ink)
			p.line("M-30 -30L-22 4M20 -36L14 4", c.ink, 6)
			let antlers = "M50 -104C44 -124 28 -128 20 -146M38 -120L24 -118M30 -130L38 -146M56 -106C60 -126 78 -128 84 -148M68 -122L82 -120M78 -134L68 -150"
			p.line(antlers, c.ink, 5); p.glowLine(antlers, c.glow, 3)
			p.disc(61, -96, 2, c.light); p.glowFill(oval(61, -96, 2, 2), c.glow, reach: 6)
		}
	}

	/// A copper pan from above. In the dark the burner under it is lit.
	static let copper = CardDesign("copper", "Season to taste", .credit, focus: (400, 194, 1.7), [
		CardColorway("Burnt orange", ground: 0xb4492a, shade: 0xa23d22, line: 0xdd8a5a, ink: 0x3a130c, light: 0xfdf1dd, main: 0xe39a5e, second: 0x5d8a55, third: 0xf6d58a, glow: 0x5dc8ff, spark: 0xffd45a),
		CardColorway("Slate", ground: 0x3f4b57, shade: 0x374250, line: 0x8291a0, ink: 0x151c24, light: 0xfaf4e8, main: 0xd98a58, second: 0x7fa06a, third: 0xf3cf84, glow: 0x6dd0ff, spark: 0xffb35a),
		CardColorway("Olive", ground: 0xd6d3a2, shade: 0xc7c48c, line: 0x92904f, ink: 0x2b2c14, light: 0xfffbea, main: 0xd07f4c, second: 0x5b7f3f, third: 0xf0c25e, glow: 0x7ddcff, spark: 0xffc35a)
	]) { p, c in
		let x: CGFloat = 400, y: CGFloat = 194
		p.paper(c.ground)
		p.engrave(box(0, 0, 856, 540), c.line, gap: 5, 0.4, step: 30, weight: { q in 0.16 + 0.09 * sin(q.y / 23) + 0.07 * sin(q.y / 5.7) })
		if p.isDark {
			for i in 0..<40 { p.at(x, y, turn: CGFloat(i) * 9) { p.glowLine("M176 -4Q196 0 \(i % 2 == 0 ? 208 : 200) 0Q196 2 176 4", c.glow, 3) } }
		} else { p.fade(0.32) { p.disc(x + 14, y + 20, 178, c.ink) } }
		let handle = "M548 158L640 172L842 160C872 160 872 226 842 226L640 216L548 230Z"
		p.fill(handle, c.ink)
		p.engrave(handle, c.line, gap: 5, angle: 1, 0.7, step: 20, weight: { q in 0.35 - abs(q.y - 184) / 80 })
		p.disc(826, 193, 11, c.ground)
		p.disc(574, 182, 5, c.main); p.disc(574, 206, 5, c.main)
		p.disc(x, y, 180, c.main)
		p.ring(x, y, 180, c.ink, 4)
		p.ring(x, y, 171, c.third, 5)
		p.disc(x, y, 162, c.main)
		let spun = CGMutablePath()
		for r in stride(from: CGFloat(12), to: 160, by: 5) { spun.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)) }
		p.line(spun, c.ink, 1.5, 0.34)
		for (turn, half) in [(-48, 20), (132, 20), (28, 9), (208, 9)] as [(CGFloat, CGFloat)] {
			p.at(x, y, turn: turn) {
				let wedge = poly([.zero] + (0...10).map { i in let a = (CGFloat(i) / 5 - 1) * half * .pi / 180; return CGPoint(x: 160 * cos(a), y: 160 * sin(a)) })
				p.engrave(wedge, c.light, gap: 5, angle: 90, 0.8, step: 5, bend: { q in -q.y * q.y / (2 * max(q.x, 30)) }, weight: { q in max(0, 0.7 - abs(atan2(q.y, max(q.x, 1))) * 180 / .pi / half * 0.7) })
			}
		}
		p.ring(x, y, 162, c.ink, 2.6)
		p.at(x - 30, y + 14) {
			let egg = "M-62 -8C-72 -44 -30 -66 2 -56C34 -68 72 -42 64 -10C84 16 58 52 24 46C2 66 -44 58 -52 34C-76 30 -76 4 -62 -8Z"
			p.fade(0.3) { p.at(5, 8) { p.fill(egg, c.ink) } }
			p.fill(egg, c.light); p.engrave(egg, c.line, gap: 6, angle: 40, 0.7, step: 6, weight: { q in max(0, (q.x + q.y) / 130) })
			p.disc(2, -4, 27, c.third); p.engraveBall(2, -4, 27, c.ground, gap: 5, 0.7)
			p.glowFill(oval(2, -4, 27, 27), c.spark, reach: 22)
			p.fill(oval(-8, -14, 6, 4), c.light)
			for (px, py) in [(-34, -22), (36, -30), (-28, 26), (34, 24), (-4, 38), (-46, 6), (12, -42)] as [(CGFloat, CGFloat)] { p.disc(px, py, 2.2, c.ink) }
		}
		for (lx, ly, turn) in [(478, 104, 30), (500, 252, -50), (300, 100, 150)] as [(CGFloat, CGFloat, CGFloat)] {
			p.at(lx, ly, turn: turn) {
				for s in [-1, 1] as [CGFloat] {
					for k in 0..<3 {
						p.at(CGFloat(k) * 17 - 16, 0, turn: s * 48) { p.fill("M0 0C8 -11 24 -11 34 0C24 11 8 11 0 0Z", c.second); p.line("M2 0H28", c.ink, 1.4, 0.6) }
					}
				}
				p.fill("M34 0C44 -9 58 -7 66 0C58 7 44 9 34 0Z", c.second)
				p.line("M-34 0H56", c.ink, 2.4)
			}
		}
		for (bx, by, r) in [(118, 104, 40), (92, 262, 30), (164, 330, 21), (190, 44, 18)] as [(CGFloat, CGFloat, CGFloat)] {
			p.fade(0.3) { p.disc(bx + 6, by + 9, r, c.ink) }
			let red: CardInk = c.ground.mixed(0.35, into: 0xe0402c)
			p.disc(bx, by, r, red); p.engraveBall(bx, by, r, c.ink, gap: 5, 0.8)
			p.line("M\(bx - r * 0.5) \(by - r * 0.3)Q\(bx - r * 0.3) \(by - r * 0.62) \(bx) \(by - r * 0.66)", c.light, 3.4, 0.85)
			p.fill(star(bx + r * 0.1, by - r * 0.1, r * 0.46, points: 5, waist: 0.3), c.second)
			p.glowLine(oval(bx, by, r, r), c.spark, 1.6)
		}
	}
}
