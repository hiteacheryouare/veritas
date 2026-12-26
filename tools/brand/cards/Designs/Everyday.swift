import CoreGraphics

enum EverydayCards {
	static let all = [kingfisher, openRoad, furrows, mainStreet, tortoise, windowsill, paperPlane]

	/// Bold blue, and the bird that matches it.
	static let kingfisher = CardDesign("kingfisher", "Halcyon days", .everyday, focus: (330, 170, 1.9), [
		CardColorway("Blue", ground: 0x1c5fa8, shade: 0x2a72bd, line: 0x6fb0e4, ink: 0x0b2344, light: 0xf8fbfd, main: 0x1fa3cf, second: 0xee7f3b, third: 0xf8d9a0, glow: 0x5df0ff, spark: 0xffb35a),
		CardColorway("Reed", ground: 0x9fc6a0, shade: 0x8ab98f, line: 0x4f8a63, ink: 0x18332a, light: 0xfbfdf4, main: 0x1f7fa8, second: 0xe8743a, third: 0xf7e0a8, glow: 0x7dfff0, spark: 0xffc35a),
		CardColorway("Sunrise", ground: 0xf7cfa3, shade: 0xf2bd8a, line: 0xd48f5c, ink: 0x2c2440, light: 0xfffaf0, main: 0x2a7fb5, second: 0xdd5b38, third: 0xfdf0d2, glow: 0x6dd8ff, spark: 0xff9a7d)
	]) { p, c in
		p.paper(c.ground, lamp: 0.4)
		p.engrave(box(0, 0, 856, 540), c.line, gap: 10, 0.6, step: 10, bend: { q in 5 * sin(q.x / 70 + q.y / 30) }, weight: { q in 0.1 + max(0, q.y - 200) / 900 })
		for (i, r) in ([42, 80, 124, 176, 236] as [CGFloat]).enumerated() {
			let ring = oval(634, 336, r * 1.5, r * 0.34)
			p.line(ring, c.light, 5 - CGFloat(i) * 0.8, 0.85 - CGFloat(i) * 0.12)
			p.glowLine(ring, c.glow, 3 - CGFloat(i) * 0.4)
		}
		p.fill("M622 334C626 320 630 312 634 296C638 312 642 320 646 334Z", c.light); p.disc(660, 304, 5, c.light); p.disc(612, 312, 3.6, c.light)
		for (x, lean, top) in [(780, -18, 60), (806, 10, 20), (740, 22, 130), (832, -10, 104), (762, -40, 190)] as [(CGFloat, CGFloat, CGFloat)] {
			p.line("M\(x) 560Q\(x + lean * 0.3) \(top + 180) \(x + lean) \(top)", c.ink, 6)
			p.at(x + lean, top, turn: lean * 0.6) { p.rect(-8, -12, 16, 66, c.third.mixed(0.4, into: c.ink), corner: 8); p.line("M0 -12V-34", c.ink, 3) }
		}
		let branch = "M-20 292C90 276 210 292 330 280C410 272 460 252 520 262"
		p.line(branch, c.ink, 19); p.line("M-20 288C90 272 210 288 330 276C410 268 460 250 516 260", c.third.mixed(0.45, into: c.ink), 6)
		p.line("M92 282C120 250 130 226 126 196M420 266C440 240 462 226 488 220", c.ink, 7)
		for (x, y, t) in [(126, 196, -70), (130, 220, 200), (488, 220, -20), (456, 232, -80), (522, 262, 20)] as [(CGFloat, CGFloat, CGFloat)] {
			p.at(x, y, turn: t) { p.fill("M0 0C14 -18 40 -20 58 0C40 16 14 14 0 0Z", c.third.mixed(0.5, into: c.main)); p.line("M0 0H50", c.ink, 2, 0.6) }
		}
		p.at(300, 170) {
			let tail = "M-66 66L-128 118L-114 128L-96 124L-90 134L-40 92Z"
			p.fill(tail, c.main); p.engrave(tail, c.ink, gap: 6, angle: 140, 0.9, step: 6, weight: { _ in 0.5 }); p.line(tail, c.ink, 3)
			let body = "M-2 -86C52 -96 84 -62 78 -22C74 8 72 44 40 78C10 108 -36 104 -66 78C-76 40 -58 -40 -2 -86Z"
			p.fill(body, c.second)
			p.engrave(body, c.ink, gap: 6, angle: 62, 0.7, step: 6, weight: { q in max(0, 0.75 - hypot(q.x - 30, q.y + 6) / 110) < 0.05 ? 0.42 : 0.1 })
			let wing = "M-4 -40C-52 -26 -86 30 -92 104C-56 104 -8 76 14 36C24 14 20 -24 -4 -40Z"
			p.fill(wing, c.main)
			for (k, r) in ([1, 0.78, 0.56, 0.36] as [CGFloat]).enumerated() { p.at(-6 - CGFloat(k) * 4, -30 + CGFloat(k) * 5, scale: r) { p.line("M0 -10C-46 4 -80 60 -86 134C-50 134 -2 106 20 66", k % 2 == 0 ? c.ink : c.light, 3.4 / r, 0.85) } }
			p.engrave(wing, c.ink, gap: 6, angle: 122, 0.75, step: 6, weight: { q in 0.16 + max(0, q.y) / 210 })
			p.line(wing, c.ink, 3.4)
			let head = "M-40 -58C-40 -104 -8 -126 34 -120C64 -116 82 -98 84 -76C66 -66 30 -62 4 -46C-14 -36 -34 -38 -40 -58Z"
			p.fill(head, c.main); p.engrave(head, c.light, gap: 7, angle: -26, 0.75, step: 5, weight: { q in 0.24 + 0.24 * sin(q.x / 5) })
			p.line(head, c.ink, 3.4)
			p.fill("M78 -92L212 -70L80 -62C74 -72 74 -84 78 -92Z", c.ink); p.line("M84 -74L192 -70", c.third, 2.4, 0.8)
			p.fill("M10 -52C24 -60 44 -64 62 -64C52 -46 24 -36 4 -42Z", c.second)
			p.fill("M-14 -46C0 -52 6 -46 2 -34C-8 -26 -22 -30 -24 -38Z", c.light)
			p.fill("M58 -58C74 -58 80 -48 76 -34C62 -38 50 -48 58 -58Z", c.light)
			p.disc(48, -86, 11, c.ink); p.disc(51, -89, 3.6, c.light); p.glowLine(oval(48, -86, 11, 11), c.spark, 3)
			p.line(body, c.ink, 3.4)
			p.line("M4 96L0 112M22 90L22 110M0 112L-12 116M0 112L10 116M22 110L12 115M22 110L34 114", c.ink, 5)
			for (x, y) in [(-52, 40), (-34, 14), (-14, -8), (-62, 72), (-40, 58), (-22, 34), (-2, 14)] as [(CGFloat, CGFloat)] { p.glowFill(oval(x, y, 4, 4), c.glow, reach: 8) }
		}
		p.glowLine("M560 372C580 360 612 360 630 372L648 362V382L630 372C612 384 580 384 560 372ZM700 366C714 358 736 358 748 366L762 358V374L748 366C736 374 714 374 700 366Z", c.spark, 2.4)
	}

	/// A red pickup on a county road with the sun going down behind the wheat.
	static let openRoad = CardDesign("open-road", "Old stage road", .everyday, focus: (470, 240, 1.6), [
		CardColorway("Harvest", ground: 0xf6cf57, shade: 0xf0bd36, line: 0xd1932a, ink: 0x3a1418, light: 0xfff9e8, main: 0xc62f2f, second: 0xe07a2c, third: 0xfbe7a3, glow: 0xffe14d, spark: 0xff7a5d),
		CardColorway("Blue hour", ground: 0x4a86a8, shade: 0x3d7596, line: 0x8fc0d6, ink: 0x14283a, light: 0xfbf8ee, main: 0xe2a23a, second: 0x2d5c78, third: 0xf6e3b5, glow: 0xffe27a, spark: 0x7dfcff),
		CardColorway("Clover", ground: 0xcfe2a6, shade: 0xbcd58a, line: 0x86a854, ink: 0x1f3320, light: 0xfdfef2, main: 0x2f7f8a, second: 0x6f9a48, third: 0xf6ebb8, glow: 0xfff08a, spark: 0xff9ad0)
	]) { p, c in
		p.paper(c.ground, lamp: 0.35)
		p.rays(286, 236, count: 36, c.shade, turn: 2)
		p.engrave(box(0, 0, 856, 250), c.line, gap: 9, 0.5, step: 14, weight: { q in 0.1 + max(0, hypot(q.x - 286, q.y - 236) - 200) / 1500 })
		p.disc(286, 236, 118, c.third); p.engraveBall(286, 236, 118, c.second, gap: 7, angle: 0, 0.7)
		p.glowFill(oval(286, 236, 118, 118), c.spark, reach: 30)
		p.cloud(640, 92, 0.86, c.light, c.line); p.cloud(96, 76, 0.6, c.light, c.line)
		let far = land { x in 236 - 8 * sin(x / 90) }
		p.fill(far, c.second); p.engrave(far, c.ink, gap: 6, 0.4, step: 14, weight: { q in 0.4 - (q.y - 230) / 200 })
		p.at(704, 238) {
			p.fill("M-52 0V-46L-30 -76H22L44 -46V0Z", c.main); p.engrave(box(-52, -76, 100, 76), c.ink, gap: 6, angle: 90, 0.0, weight: { _ in 0 })
			p.fill("M-58 -44L-32 -80H24L50 -44L40 -40L20 -68H-28L-50 -40Z", c.ink)
			p.rect(-18, -34, 30, 34, c.light); p.line("M-18 -34L12 0M12 -34L-18 0", c.main, 3); p.line(box(-18, -34, 30, 34), c.ink, 2.4)
			p.rect(-12, -62, 18, 13, c.ink); p.glowFill(box(-12, -62, 18, 13), c.glow, reach: 10)
			p.rect(56, -96, 28, 96, c.light); p.engrave(box(56, -96, 28, 96), c.ink, gap: 5, angle: 90, 0.6, weight: { q in q.x > 70 ? 0.5 : 0.1 }); p.fill("M56 -96C56 -116 84 -116 84 -96Z", c.ink)
		}
		let wheat = box(-10, 250, 876, 70)
		p.fill(wheat, c.shade.mixed(0.6, into: c.line))
		p.engrave(wheat, c.ink, gap: 7, angle: 90, 0.45, step: 5, bend: { q in 6 * sin(q.y / 14 + q.x / 60) }, weight: { q in 0.14 + (q.y - 250) / 160 })
		for i in 0..<58 {
			let x = CGFloat(i) * 15.4 - 8, h = 26 + 9 * sin(CGFloat(i) * 1.7)
			p.line("M\(x) 316Q\(x + 3) \(300 - h * 0.4) \(x + 7) \(300 - h)", c.third, 3)
			p.at(x + 7, 300 - h, turn: 14) { p.fill("M0 -15C6 -9 6 1 0 7C-6 1 -6 -9 0 -15Z", c.third); p.line("M0 -13V-22", c.third, 1.8) }
		}
		p.rect(-10, 314, 876, 250, c.ink)
		p.engrave(box(-10, 314, 876, 250), c.line, gap: 9, 0.5, step: 20, weight: { _ in 0.14 })
		p.line("M-10 384H866", c.third, 5, dash: [52, 34], round: false); p.glowLine("M-10 384H866", c.glow, 4, dash: [52, 34])
		for x in stride(from: CGFloat(40), to: 860, by: 172) { p.rect(x - 5, 276, 10, 52, c.light); p.rect(x - 5, 284, 10, 7, c.main); p.glowFill(box(x - 5, 284, 10, 7), c.spark, reach: 9) }
		p.at(474, 336) {
			p.fade(0.5) { p.fill(oval(0, 10, 196, 12), c.ink.mixed(0.4, into: 0x000000)) }
			p.fill("M-168 -66C-176 -104 -150 -112 -138 -96C-128 -122 -98 -118 -92 -100C-80 -120 -52 -112 -50 -92C-38 -96 -30 -84 -34 -66Z", c.third)
			p.engrave("M-168 -66C-176 -104 -150 -112 -138 -96C-128 -122 -98 -118 -92 -100C-80 -120 -52 -112 -50 -92C-38 -96 -30 -84 -34 -66Z", c.second, gap: 6, angle: -24, 0.9, step: 6, weight: { _ in 0.42 })
			let truck = "M-186 -8V-70H-22L-16 -128C-14 -138 -8 -142 2 -142H58C72 -142 80 -136 86 -124L106 -80L166 -72C182 -70 188 -60 188 -46V-8Z"
			p.fill(truck, c.main)
			p.engrave(truck, c.ink, gap: 6, 0.65, step: 14, weight: { q in q.y > -34 ? 0.5 : (q.y > -70 ? 0.08 : 0.2) })
			p.line("M-186 -66H-24M-184 -40H180", c.light, 4)
			p.fill("M-6 -124C-5 -128 -2 -130 2 -130H30V-84H-10Z", c.third); p.fill("M38 -130H56C66 -130 70 -126 74 -118L88 -84H38Z", c.third)
			p.glowFill("M-6 -124C-5 -128 -2 -130 2 -130H30V-84H-10Z", c.glow, reach: 10); p.glowFill("M38 -130H56C66 -130 70 -126 74 -118L88 -84H38Z", c.glow, reach: 10)
			p.fill("M44 -84C44 -106 70 -106 72 -84Z", c.ink); p.disc(58, -110, 10, c.ink); p.fill("M40 -112Q58 -120 78 -112L68 -116L66 -126H50L48 -116Z", c.ink)
			p.fill("M-6 -84V-98C-6 -110 6 -114 12 -104L22 -98L14 -94V-84Z", c.ink)
			p.line(truck, c.ink, 4)
			p.line("M34 -134V-14M-20 -70V-14", c.ink, 3); p.rect(8, -62, 16, 5, c.ink)
			p.disc(180, -52, 10, c.light); p.glowFill(oval(180, -52, 10, 10), c.glow, reach: 34)
			p.rect(-192, -16, 390, 12, c.ink, corner: 5)
			for x in [-112, 118] as [CGFloat] { p.disc(x, -8, 36, c.ink); p.disc(x, -8, 20, c.light); p.engraveBall(x, -8, 20, c.line, gap: 5, 0.8); p.disc(x, -8, 7, c.ink) }
			p.glowFill(box(-190, -50, 8, 16, 2), 0xff5d5d, reach: 14)
		}
		if p.isDark { for (x, y) in [(90, 200), (160, 176), (420, 150), (560, 196), (610, 170), (790, 206), (520, 118)] as [(CGFloat, CGFloat)] { p.glowFill(oval(x, y, 3.4, 3.4), 0xd8ff5a, reach: 11) } }
	}

	/// Plowed rows roll up to the barn. The seedlings come up glowing.
	static let furrows = CardDesign("furrows", "Furrows", .everyday, focus: (520, 200, 1.4), [
		CardColorway("Spring", ground: 0xf3f0d8, shade: 0xe4e2bd, line: 0xb0b07c, ink: 0x1f3324, light: 0xfffef2, main: 0x5f9a4a, second: 0x2c6b52, third: 0xf0a24c, glow: 0xc8ff6b, spark: 0x7dfff0),
		CardColorway("Lavender", ground: 0xf6ecea, shade: 0xe8d8da, line: 0xc0a6b2, ink: 0x2c1f42, light: 0xfffbfa, main: 0x8a6bbd, second: 0x54408c, third: 0xf0b562, glow: 0xd79aff, spark: 0xffc36d),
		CardColorway("Rust", ground: 0xf7e8d0, shade: 0xecd6b4, line: 0xc4a374, ink: 0x35202a, light: 0xfffaf0, main: 0xcb6a3c, second: 0x8f4a35, third: 0xf0b84c, glow: 0xffb35a, spark: 0x8affd0)
	]) { p, c in
		p.paper(c.ground)
		p.engrave(box(0, 0, 856, 240), c.line, gap: 9, 0.6, step: 14, weight: { q in 0.1 + max(0, 0.24 - q.y / 700) })
		p.disc(662, 92, 60, c.third); p.engraveBall(662, 92, 60, c.main, gap: 6, 0.5); p.glowFill(oval(662, 92, 60, 60), 0xffe27a, reach: 26)
		p.cloud(420, 74, 0.7, c.light, c.line)
		let eye = CGPoint(x: 660, y: 120)
		func edge(_ k: CGFloat, _ s: CGFloat) -> CGPoint {
			let x = 880 - s * 940
			let fan = pow(s, 1.15)
			return CGPoint(x: x, y: eye.y + 44 + k * (22 + 60 * fan) + 34 * sin(s * 5.6 + 0.5 + k * 0.1) * (0.35 + s) - 20 * s)
		}
		let rows = 13
		for i in 0..<rows {
			let k = CGFloat(i) * 0.86
			let top = (0...60).map { edge(k, CGFloat($0) / 60) }, foot = (0...60).map { edge(k + 0.86, CGFloat($0) / 60) }
			let shape = poly(top + foot.reversed())
			let ink = i % 3 == 0 ? c.main : i % 3 == 1 ? c.light : c.second
			p.fill(shape, ink)
			let cuts = CGMutablePath(), sprouts = CGMutablePath()
			for lane in [0.2, 0.4, 0.6, 0.8] as [CGFloat] { cuts.addLines(between: (0...60).map { edge(k + 0.86 * lane, CGFloat($0) / 60) }) }
			for n in 0..<46 {
				let s = pow(CGFloat(n) / 46, 1.3), a = edge(k + 0.43, s), h = 4 + 15 * s
				sprouts.move(to: a); sprouts.addQuadCurve(to: CGPoint(x: a.x - h * 0.6, y: a.y - h), control: CGPoint(x: a.x, y: a.y - h * 0.6))
				sprouts.move(to: a); sprouts.addQuadCurve(to: CGPoint(x: a.x + h * 0.6, y: a.y - h), control: CGPoint(x: a.x, y: a.y - h * 0.6))
			}
			p.line(cuts, i % 3 == 1 ? c.line : c.ink, 1.6, i % 3 == 1 ? 0.8 : 0.5)
			if i % 3 == 1 { p.line(sprouts, c.second, 2.4, 0.9); p.glowLine(sprouts, i % 2 == 0 ? c.glow : c.spark, 1.6) }
			let ridge = CGMutablePath(); ridge.addLines(between: top)
			p.line(ridge, c.ink, 2.6)
			if i % 3 != 1 { p.glowLine(ridge, i % 3 == 0 ? c.glow : c.spark, 1.8) }
		}
		p.at(176, 154) {
			p.fill("M-60 26V-24L-34 -54H22L48 -24V26Z", c.main); p.engrave("M-60 26V-24L-34 -54H22L48 -24V26Z", c.ink, gap: 6, angle: 90, 0.6, weight: { q in q.x > 10 ? 0.45 : 0.1 })
			p.fill("M-68 -20L-36 -60H24L56 -20L46 -16L20 -46H-32L-58 -16Z", c.ink)
			p.rect(-22, -12, 34, 40, c.light); p.line("M-22 -12L12 28M12 -12L-22 28", c.main, 3.4); p.line(box(-22, -12, 34, 40), c.ink, 2.6)
			p.rect(-14, -40, 18, 14, c.ink); p.glowFill(box(-14, -40, 18, 14), 0xffe27a, reach: 10)
			p.rect(64, -66, 30, 92, c.light); p.engrave(box(64, -66, 30, 92), c.ink, gap: 5, angle: 90, 0.6, weight: { q in q.x > 80 ? 0.5 : 0.1 }); p.fill("M64 -66C64 -88 94 -88 94 -66Z", c.second)
			p.line("M-60 26H98", c.ink, 3)
		}
		p.at(470, 236, turn: 4) {
			p.fill("M-44 -8V-30H6L10 -58H48L52 -8Z", c.third); p.rect(16, -52, 26, 20, c.light); p.glowFill(box(16, -52, 26, 20), 0xffe27a, reach: 8)
			p.line("M-44 -8V-30H6L10 -58H48L52 -8ZM-28 -30V-52", c.ink, 3.4); p.engrave(box(-44, -30, 50, 22), c.ink, gap: 5, 0.7, weight: { _ in 0.4 })
			p.disc(34, -8, 24, c.ink); p.disc(34, -8, 12, c.third); p.disc(-32, 2, 14, c.ink); p.disc(-32, 2, 6, c.third)
			for i in 0..<3 { p.disc(-30 - CGFloat(i) * 9, -62 - CGFloat(i) * 13, 5 + CGFloat(i) * 2.4, c.line, 0.7) }
		}
		let bird = "M0 0C14 -14 26 -12 32 -2C40 -14 54 -14 66 -2C54 -6 42 -2 34 8C28 -2 14 -6 0 0Z"
		for (x, y, s) in [(290, 60, 0.7), (346, 44, 0.5), (238, 40, 0.5)] as [(CGFloat, CGFloat, CGFloat)] { p.at(x, y, scale: s) { p.fill(bird, c.ink); p.glowLine(bird, c.spark, 2.4) } }
	}

	/// Five shops and the people who live over them. The moon is somebody's cat's idea.
	static let mainStreet = CardDesign("main-street", "Main street", .everyday, focus: (430, 230, 1.5), [
		CardColorway("Sky", ground: 0xa9d3ec, shade: 0x8fc4e4, line: 0x5c9cc6, ink: 0x14304e, light: 0xfdfbf3, main: 0x1f62a8, second: 0xd9593f, third: 0xf3c25a, glow: 0xffe27a, spark: 0x7dfcff),
		CardColorway("Peach", ground: 0xf9d3b2, shade: 0xf4c096, line: 0xd48f62, ink: 0x37203a, light: 0xfffaf0, main: 0x2f7f82, second: 0xbf4a56, third: 0xf2b34a, glow: 0xffd66b, spark: 0xff9ad0),
		CardColorway("Snow day", ground: 0xe6edf2, shade: 0xd5e0e8, line: 0x9db3c2, ink: 0x22313e, light: 0xffffff, main: 0x3f7a5c, second: 0xb3403c, third: 0xe6b85a, glow: 0xffe08a, spark: 0x9dffd8)
	]) { p, c in
		p.paper(c.ground)
		p.engrave(box(0, 0, 856, 300), c.line, gap: 9, 0.55, step: 14, weight: { q in 0.1 + max(0, 0.26 - q.y / 600) })
		p.raise(9) {
			p.disc(770, 70, 38, c.third); p.engraveBall(770, 70, 38, c.second, gap: 5, 0.5); p.glowFill(oval(770, 70, 38, 38), c.glow, reach: 26)
			p.cloud(104, 62, 0.62, c.light, c.line); p.cloud(560, 48, 0.6, c.light, c.line)
			let ground: CGFloat = 352
			func house(_ x: CGFloat, _ w: CGFloat, _ top: CGFloat, _ body: CardInk, roof: Int, brick: Bool, awning: CardInk, _ seed: Int) {
				p.rect(x, top, w, ground - top, body)
				if brick {
					let courses = CGMutablePath()
					for (r, y) in stride(from: top + 8, to: 268, by: 9).enumerated() {
						courses.addPath("M\(x) \(y)H\(x + w)".cardPath)
						for bx in stride(from: x + (r % 2 == 0 ? 6 : 15), to: x + w, by: 18) { courses.addPath("M\(bx) \(y)V\(y + 9)".cardPath) }
					}
					p.line(courses, c.ink, 1.1, 0.3)
				} else { p.engrave(box(x, top, w, 268 - top), c.ink, gap: 7, 0.5, step: 30, weight: { _ in 0.13 }) }
				p.engrave(box(x + w - 16, top, 16, ground - top), c.ink, gap: 5, angle: 90, 0.6, weight: { _ in 0.42 })
				switch roof {
				case 0: p.fill("M\(x - 8) \(top)L\(x + w / 2) \(top - w * 0.46)L\(x + w + 8) \(top)Z", c.ink); p.disc(x + w / 2, top - w * 0.18, 9, c.light); p.glowFill(oval(x + w / 2, top - w * 0.18, 9, 9), c.glow, reach: 12)
				case 1: p.fill("M\(x - 4) \(top)L\(x + 12) \(top - 34)H\(x + w - 12)L\(x + w + 4) \(top)Z", c.ink); for dx in [0.32, 0.68] as [CGFloat] { p.rect(x + w * dx - 9, top - 27, 18, 21, c.light, corner: 8); p.glowFill(box(x + w * dx - 9, top - 27, 18, 21, 8), c.glow, reach: 7) }
				default: p.rect(x - 6, top - 12, w + 12, 14, c.ink); for bx in stride(from: x + 4, to: x + w - 6, by: 14) { p.rect(bx, top - 2, 6, 8, c.ink) }
				}
				let columns = w > 130 ? 3 : 2, cell = w / CGFloat(columns)
				for (r, y) in stride(from: top + 18, to: 226, by: 56).enumerated() {
					for i in 0..<columns {
						let wx = x + cell * (CGFloat(i) + 0.5) - 13, on = (i + r + seed) % 3 != 0
						p.rect(wx - 3, y - 3, 32, 43, c.ink, corner: 3)
						p.rect(wx, y, 26, 37, c.light, corner: 2)
						if p.isDark { if on { p.glowFill(box(wx, y, 26, 37, 2), c.glow, reach: 9) } else { p.rect(wx, y, 26, 37, c.ink) } }
						p.line("M\(wx + 13) \(y)V\(y + 37)M\(wx) \(y + 17)H\(wx + 26)", c.ink, 2)
						p.rect(wx - 6, y + 38, 38, 6, c.light)
						if (i * 2 + r + seed) % 4 == 1 { for k in 0..<4 { p.disc(wx + CGFloat(k) * 8 + 1, y + 34, 5, k % 2 == 0 ? c.second : c.third) }; p.rect(wx - 3, y + 36, 32, 7, c.ink) }
					}
				}
				p.rect(x, 268, w, ground - 268, c.ink)
				p.rect(x + 8, 290, w - 50, 46, c.light, corner: 2); p.glowFill(box(x + 8, 290, w - 50, 46, 2), c.glow, reach: 9)
				p.rect(x + w - 36, 286, 28, 66, awning, corner: 2); p.rect(x + w - 31, 292, 18, 26, c.light); p.glowFill(box(x + w - 31, 292, 18, 26), c.glow, reach: 6); p.disc(x + w - 14, 324, 2.4, c.light)
				let n = Int(w / 15), step = w / CGFloat(n)
				for i in 0..<n {
					let ax = x + CGFloat(i) * step
					p.fill("M\(ax) 266H\(ax + step)V288A\(step / 2) 7 0 0 1 \(ax) 288Z", i % 2 == 0 ? awning : c.light)
				}
				p.line("M\(x) 266H\(x + w)", c.ink, 4)
			}
			house(-14, 122, 120, c.second, roof: 2, brick: true, awning: c.main, 0)
			house(108, 136, 156, c.light, roof: 0, brick: false, awning: c.second, 1)
			house(244, 168, 88, c.main, roof: 1, brick: false, awning: c.third, 2)
			house(412, 124, 138, c.third, roof: 0, brick: false, awning: c.main, 1)
			house(536, 146, 104, c.second, roof: 2, brick: true, awning: c.main, 0)
			house(682, 190, 152, c.light, roof: 1, brick: false, awning: c.second, 2)
			p.at(300, 324) { p.fill("M-22 8C-22 -10 22 -10 22 8Z", c.second); p.line("M-14 -2L-8 6M0 -5V6M14 -2L8 6", c.ink, 2) }
			p.at(446, 324) { p.rect(-24, -4, 14, 14, c.second); p.rect(-6, -14, 12, 24, c.main); p.rect(10, -8, 14, 18, c.ink) }
			p.at(570, 326) { p.fill("M-20 8L-14 -16H-4L2 8Z", c.main); p.disc(18, -4, 11, c.third); p.disc(18, -4, 4, c.ink) }
			p.rect(-10, ground, 876, 20, c.shade.mixed(0.6, into: c.light)); p.line("M-10 \(ground)H866M-10 372H866", c.ink, 3)
			for x in stride(from: CGFloat(20), to: 860, by: 62) { p.line("M\(x) \(ground)L\(x - 10) 372", c.ink, 1.8, 0.6) }
			p.rect(-10, 374, 876, 210, c.ink.mixed(0.85, into: c.line))
			for x in [230, 640] as [CGFloat] {
				p.line("M\(x) 366V252", c.ink, 6); p.rect(x - 10, 360, 20, 8, c.ink)
				p.disc(x, 242, 13, c.light); p.line(oval(x, 242, 13, 13), c.ink, 3); p.glowFill(oval(x, 242, 11, 11), c.glow, reach: 40)
			}
			p.at(506, 368) {
				p.disc(0, -66, 8.5, c.ink); p.fill("M-11 -26V-46C-11 -60 11 -60 11 -46V-26L8 0H1L0 -20L-1 0H-8Z", c.ink); p.fill("M-10 -70C-10 -84 10 -84 10 -70Z", c.second)
				p.line("M10 -40L36 -14", c.ink, 2); p.fill("M36 -20C44 -26 62 -24 66 -18L74 -26L74 -14L66 -8V2H62V-6H46V2H42V-8Z", c.second)
			}
			p.at(182, 368) { p.disc(0, -62, 8, c.ink); p.fill("M-12 -24C-12 -58 12 -58 12 -24L8 0H2L0 -18L-2 0H-8Z", c.main); p.fill("M10 -40L24 -28V-14H12Z", c.third) }
			p.at(330, 53) {
				let cat = "M-16 0C-20 -14 -12 -22 -6 -24L-8 -36L-1 -31H7L14 -36L12 -24C22 -18 22 -6 18 0C30 0 34 -10 32 -20L37 -20C40 -4 32 6 18 5H-14Z"
				p.fill(cat, c.ink); p.glowLine(cat, c.spark, 2); p.glowFill(oval(-1, -26, 1.6, 1.6), c.glow, reach: 4); p.glowFill(oval(7, -26, 1.6, 1.6), c.glow, reach: 4)
			}
		}
	}

	/// Tortoiseshell, with the tortoise still in it.
	static let tortoise = CardDesign("tortoise", "Slow and steady", .everyday, focus: (420, 196, 1.7), [
		CardColorway("Amber", ground: 0xe9a24a, shade: 0xdb8a30, line: 0xa85a1c, ink: 0x2c1710, light: 0xfdf0d2, main: 0x7a3a1a, second: 0x7f9a52, third: 0xf6c976, glow: 0xffc24d, spark: 0x9dff7a),
		CardColorway("Moss", ground: 0xb9c58a, shade: 0xa6b572, line: 0x6d7f45, ink: 0x1e2a18, light: 0xfbfbe8, main: 0x4c6330, second: 0xd08a48, third: 0xe6e2a6, glow: 0xd8ff5a, spark: 0xffb35a),
		CardColorway("Tide", ground: 0x8fcfcb, shade: 0x77c0bd, line: 0x3f8a90, ink: 0x12313c, light: 0xf6fdf8, main: 0x22627a, second: 0xe9a36a, third: 0xcfeee0, glow: 0x6dfff0, spark: 0xffc36d)
	]) { p, c in
		let x: CGFloat = 420, y: CGFloat = 196
		p.paper(c.ground)
		var dice = CardDice(19)
		for _ in 0..<74 {
			let bx = dice.roll(-20, 876), by = dice.roll(-20, 560), r = dice.roll(10, 42), t = dice.roll(0, 180), wob = dice.roll(0, 6)
			let blot = polar(0, 0, steps: 30) { r * (1 + 0.24 * sin($0 * 3 + wob) + 0.14 * sin($0 * 5 - wob)) }
			p.at(bx, by, turn: t) { p.at(0, 0, scale: 1) { p.fill(blot.copy(using: [CGAffineTransform(scaleX: 1.7, y: 0.8)])!, r > 27 ? c.main : c.line, r > 27 ? 0.85 : 0.75) } }
		}
		p.engrave(box(0, 0, 856, 540), c.third, gap: 8, angle: 24, 0.35, step: 12, bend: { q in 7 * sin(q.x / 50 + q.y / 80) }, weight: { _ in 0.16 })
		p.fill(oval(x, y, 262, 200), c.ground, 0.72)
		p.engrave(oval(x, y, 262, 200), c.line, gap: 9, angle: 0, 0.4, weight: { q in max(0, hypot((q.x - x) / 262, (q.y - y) / 200) - 0.6) * 0.5 })
		p.fade(0.35) { p.fill(oval(x + 8, y + 20, 188, 138), c.ink) }
		func skin(_ shape: String) { p.fill(shape, c.second); p.engrave(shape, c.ink, gap: 6, angle: 40, 0.75, step: 6, bend: { q in 3 * sin(q.x / 6) }, weight: { _ in 0.3 }); p.line(shape, c.ink, 4) }
		for (lx, ly, t, f) in [(x + 112, y - 100, -50, false), (x + 112, y + 100, 50, true), (x - 118, y - 98, -130, true), (x - 118, y + 98, 130, false)] as [(CGFloat, CGFloat, CGFloat, Bool)] {
			p.at(lx, ly, turn: t) { p.at(0, 0, scale: 1, flip: false) {
				skin(f ? "M-20 -24C20 -34 62 -30 78 -8C84 8 70 22 50 20C26 20 0 28 -20 26Z" : "M-20 -26C0 -28 26 -20 50 -20C70 -22 84 -8 78 8C62 30 20 34 -20 24Z")
				for k in [-10, 2, 13] as [CGFloat] { p.fill(oval(76, k, 6, 3.6), c.light) }
			} }
		}
		skin("M\(x - 168) \(y - 8)L\(x - 206) \(y + 2)L\(x - 168) \(y + 10)Z")
		p.at(x + 206, y) {
			skin("M-44 -24C-14 -28 0 -38 24 -34C52 -30 64 -12 62 2C60 20 46 34 22 34C0 36 -14 26 -44 24Z")
			p.disc(34, -17, 6, c.ink); p.disc(36, -19, 2, c.light); p.disc(34, 18, 6, c.ink); p.glowFill(oval(34, -17, 4, 4), c.spark, reach: 9); p.glowFill(oval(34, 18, 4, 4), c.spark, reach: 9)
			p.line("M58 -8Q64 1 58 10", c.ink, 3)
		}
		let shell = oval(x, y, 178, 136)
		p.fill(shell, c.main); p.line(shell, c.ink, 5)
		let rim = oval(x, y, 146, 106)
		let marks = CGMutablePath()
		for i in 0..<22 { let a = CGFloat(i) / 22 * 2 * .pi; marks.move(to: CGPoint(x: x + 146 * cos(a), y: y + 106 * sin(a))); marks.addLine(to: CGPoint(x: x + 178 * cos(a), y: y + 136 * sin(a))) }
		p.line(marks, c.ink, 4)
		for i in 0..<22 { let a = (CGFloat(i) + 0.5) / 22 * 2 * .pi; p.at(x + 162 * cos(a), y + 121 * sin(a), turn: atan2(121 * sin(a), 162 * cos(a)) * 180 / .pi) { p.fill(oval(0, 0, 7, 11), c.third) } }
		p.fill(rim, c.ink)
		func scute(_ sx: CGFloat, _ sy: CGFloat, _ r: CGFloat, _ sides: Int, _ turn: CGFloat, stretch: CGFloat = 1) {
			func ring(_ s: CGFloat) -> CGPath { poly((0..<sides).map { i in let a = (CGFloat(i) / CGFloat(sides)) * 2 * .pi + turn; return CGPoint(x: sx + r * s * stretch * cos(a), y: sy + r * s * sin(a)) }) }
			p.fill(ring(1), c.shade); p.fill(ring(0.8), c.main); p.fill(ring(0.62), c.shade); p.fill(ring(0.42), c.third)
			let growth = CGMutablePath()
			for s in stride(from: CGFloat(0.12), to: 1, by: 0.11) { growth.addPath(ring(s)) }
			p.line(growth, c.ink, 1.8, 0.7)
			p.glowLine(ring(0.94), c.glow, 2.4); p.glowFill(ring(0.2), c.spark, reach: 9)
		}
		p.clip(rim) {
			for i in 0..<3 { scute(x + (CGFloat(i) - 1) * 78, y, 46, 6, 0, stretch: 0.98) }
			for s in [-1, 1] as [CGFloat] { for i in 0..<4 { scute(x + (CGFloat(i) - 1.5) * 78, y + s * 72, 47, 6, 0, stretch: 0.98) } }
			scute(x - 156, y, 46, 6, 0); scute(x + 156, y, 46, 6, 0)
		}
		p.line(rim, c.ink, 5)
	}

	/// A few plants doing well in a good window.
	static let windowsill = CardDesign("windowsill", "Windowsill", .everyday, focus: (320, 220, 1.6), [
		CardColorway("Evergreen", ground: 0x1f5a45, shade: 0x2a6b54, line: 0x6fb08f, ink: 0x0e2a20, light: 0xfbfaee, main: 0x58a86a, second: 0xd9744a, third: 0xf6dfa0, glow: 0x9dff7a, spark: 0xffd45a),
		CardColorway("Linen", ground: 0xf1e8d8, shade: 0xe6dac4, line: 0xbdab8a, ink: 0x2b2a24, light: 0xfffdf5, main: 0x5d8f5a, second: 0xc96a4a, third: 0xf5d58c, glow: 0xb9ff6b, spark: 0xffc35a),
		CardColorway("Clay pink", ground: 0xe9b3a0, shade: 0xe0a08b, line: 0xb06a58, ink: 0x3a1f26, light: 0xfff8ee, main: 0x3f7f64, second: 0x8c3f4a, third: 0xfbe3b0, glow: 0x8affb0, spark: 0xffe27a)
	]) { p, c in
		p.paper(c.ground)
		p.engrave(box(0, 0, 856, 540), c.shade, gap: 26, angle: 90, 1, step: 40, weight: { _ in 0.9 })
		p.rect(136, 14, 584, 306, c.light, corner: 8); p.line(box(136, 14, 584, 306, 8), c.ink, 4)
		let glass = box(158, 36, 540, 270)
		p.fill(glass, c.third)
		if p.isDark { p.fill(glass, c.ink); p.fill(glass, c.shade, 0.7) }
		p.engrave(glass, p.isDark ? c.line : c.light, gap: 9, 0.8, step: 14, weight: { q in 0.5 - q.y / 760 })
		p.clip(glass) {
			p.disc(562, 120, 58, c.light); p.engraveBall(562, 120, 58, c.second, gap: 6, 0.5); p.glowFill(oval(562, 120, 58, 58), c.spark, reach: 30)
			p.fill("M150 320V252C220 214 300 226 380 250S560 222 710 256V320Z", c.main, 0.75)
			p.engrave("M150 320V252C220 214 300 226 380 250S560 222 710 256V320Z", c.ink, gap: 7, angle: 30, 0.4, weight: { _ in 0.35 })
		}
		p.rect(420, 36, 16, 270, c.light); p.rect(158, 160, 540, 14, c.light)
		p.line("M420 36V160M436 36V160M420 174V306M436 174V306M158 160H420M436 160H698M158 174H420M436 174H698", c.ink, 2.4); p.line(glass, c.ink, 3)
		func leaf(_ lx: CGFloat, _ ly: CGFloat, _ turn: CGFloat, _ s: CGFloat, _ ink: CardInk) {
			p.at(lx, ly, turn: turn, scale: s) {
				let shape = "M0 0C16 -24 52 -28 82 0C52 26 16 22 0 0Z"
				p.fill(shape, ink); p.engrave("M0 0C16 24 52 26 82 0Z", c.ink, gap: 5, angle: 58, 0.7, step: 5, weight: { _ in 0.5 }); p.line(shape, c.ink, 2.6 / s); p.line("M0 0H74", c.ink, 2.2 / s)
				p.glowLine("M4 0H70", c.glow, 2.2 / s)
			}
		}
		func pot(_ x: CGFloat, _ top: CGFloat, _ w: CGFloat, _ ink: CardInk, band: Bool) {
			let shape = "M\(x - w * 0.42) \(top + 18)H\(x + w * 0.42)L\(x + w * 0.32) 330H\(x - w * 0.32)Z"
			p.fill(shape, ink); p.engrave(shape, c.ink, gap: 6, angle: 90, 0.7, weight: { q in max(0, (q.x - x) / w + 0.1) })
			if band { p.line("M\(x - w * 0.39) \(top + 44)H\(x + w * 0.39)", c.light, 9, dash: [7, 7], round: false) }
			p.line(shape, c.ink, 3.4)
			p.rect(x - w * 0.5, top, w, 20, ink, corner: 4); p.line(box(x - w * 0.5, top, w, 20, 4), c.ink, 3.4)
		}
		p.line("M300 236C296 180 292 130 300 78M300 190C270 170 250 150 238 122M300 170C330 150 350 130 356 104M300 130C284 108 274 92 270 66", c.ink, 5)
		for (lx, ly, t, s) in [(300, 212, 200, 1.05), (300, 206, -22, 1.05), (292, 180, 222, 1), (302, 168, -40, 1.02), (238, 124, 236, 0.86), (246, 140, 186, 0.8), (356, 106, -64, 0.86), (346, 126, -6, 0.8), (298, 124, 236, 0.9), (300, 112, -58, 0.9), (300, 80, -96, 0.86), (270, 70, 250, 0.7)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] { leaf(lx, ly, t, s, c.main) }
		pot(300, 236, 116, c.second, band: true)
		p.at(520, 0) {
			let cactus = "M-26 250V150C-26 112 26 112 26 150V170C30 170 34 168 34 160V142C34 128 54 128 54 142V166C54 188 40 194 26 194V250ZM-26 214C-44 214 -54 204 -54 188V172C-54 158 -36 158 -36 172V184C-36 190 -32 192 -26 192Z"
			p.fill(cactus, c.main); p.engrave(cactus, c.ink, gap: 9, angle: 90, 0.85, weight: { q in 0.3 + max(0, q.x) / 90 }); p.line(cactus, c.ink, 3.4)
			for i in 0..<5 { p.at(0, 118, turn: CGFloat(i) * 36 - 72) { p.fill("M0 0C8 -8 8 -20 0 -26C-8 -20 -8 -8 0 0Z", c.second); p.line("M0 0C8 -8 8 -20 0 -26C-8 -20 -8 -8 0 0Z", c.ink, 2) } }
			p.glowFill(oval(0, 116, 6, 6), c.spark, reach: 18)
			for (sx, sy) in [(-14, 150), (6, 164), (-10, 186), (10, 204), (-12, 226), (44, 150), (-46, 180)] as [(CGFloat, CGFloat)] { p.line("M\(sx - 4) \(sy - 4)L\(sx + 4) \(sy + 4)M\(sx + 4) \(sy - 4)L\(sx - 4) \(sy + 4)", c.light, 1.9) }
		}
		pot(520, 246, 96, c.light, band: false)
		for i in 0..<9 { let a = -CGFloat.pi * (0.08 + 0.84 * CGFloat(i) / 8); p.line("M636 270Q\(636 + 40 * cos(a)) \(270 + 74 * sin(a)) \(636 + 86 * cos(a)) \(262 + 66 * sin(a) + 26 * abs(cos(a)))", i % 2 == 0 ? c.main : c.main.mixed(0.6, into: c.ink), 8); p.glowLine("M636 270Q\(636 + 40 * cos(a)) \(270 + 74 * sin(a)) \(636 + 86 * cos(a)) \(262 + 66 * sin(a) + 26 * abs(cos(a)))", c.glow, 1.8) }
		pot(636, 262, 84, c.second, band: false)
		p.at(196, 330) {
			p.rect(-34, -56, 58, 56, c.light, corner: 6); p.line(box(-34, -56, 58, 56, 6), c.ink, 3.4); p.line("M24 -44C44 -46 44 -14 24 -14", c.ink, 6)
			p.engrave(box(-34, -56, 58, 56, 6), c.second, gap: 7, 0.9, weight: { q in q.y > -36 && q.y < -18 ? 0.7 : 0 })
			for (i, s) in [-18, 0, 16].enumerated() { let sx = CGFloat(s) - 5; p.line("M\(sx) -66C\(sx - 10) -80 \(sx + 10) -90 \(sx) -106", c.line, 3, 0.7); p.glowLine("M\(sx) -66C\(sx - 10) -80 \(sx + 10) -90 \(sx) -106", i == 1 ? c.spark : c.glow, 2) }
		}
		p.rect(96, 328, 664, 24, c.light, corner: 4); p.engrave(box(96, 328, 664, 24, 4), c.line, gap: 5, 0.8, step: 30, weight: { q in q.y > 338 ? 0.5 : 0.1 }); p.line(box(96, 328, 664, 24, 4), c.ink, 4)
		p.rect(116, 352, 624, 14, c.ink, 0.35)
	}

	/// One loud color and one paper plane.
	static let paperPlane = CardDesign("paper-plane", "Airmail", .everyday, focus: (590, 150, 1.8), [
		CardColorway("Clear sky", ground: 0x3fb2f0, shade: 0x2fa3e4, line: 0xa5e0ff, ink: 0x0c2a4a, light: 0xffffff, main: 0xdaf1ff, second: 0x1c6fb8, third: 0xffc94a, glow: 0xffe27a, spark: 0x7dfcff),
		CardColorway("Lime", ground: 0xc6e94f, shade: 0xb8dd3c, line: 0x86aa22, ink: 0x1f2d12, light: 0xfffff2, main: 0xe9f7b4, second: 0x7fa31c, third: 0xff7d5a, glow: 0xf6ff8a, spark: 0xff9ad8),
		CardColorway("Grape", ground: 0x6d4bd1, shade: 0x6040c2, line: 0xa68ff0, ink: 0x1d1242, light: 0xfdfaff, main: 0xd9cdfb, second: 0x4a2fa6, third: 0xffb84d, glow: 0xffe27a, spark: 0x7dffd0)
	]) { p, c in
		p.paper(c.ground, lamp: 0.7)
		p.engrave(box(0, 0, 856, 540), c.line, gap: 14, angle: -19, 0.6, step: 9, bend: { q in
			let along = q.x - 590, across = q.y - 150
			return 30 * exp(-pow(across / 80, 2)) * tanh(across / 26) * (along < 40 ? exp(-pow((along - 40) / 520, 2)) : exp(-pow((along - 40) / 60, 2)))
		}, weight: { _ in 0.13 })
		let trail = "M-20 330C80 380 190 372 224 300C250 240 176 214 160 268C140 344 330 340 474 214"
		p.line(trail, c.light, 5, 0.95, dash: [3, 17])
		p.glowLine(trail, c.spark, 5, dash: [3, 17])
		p.at(602, 148, turn: -19) {
			p.fade(0.2) { p.at(-26, 74) { p.fill("M168 -6L-146 -84L-84 6L-134 60Z", c.ink) } }
			p.fill("M168 -6L-84 6L-104 74L-52 30Z", c.second)
			p.engrave("M168 -6L-84 6L-104 74L-52 30Z", c.ink, gap: 6, angle: -10, 0.8, step: 8, weight: { q in 0.55 - q.x / 500 })
			p.fill("M168 -6L-146 -84L-84 6Z", c.light)
			p.engrave("M168 -6L-146 -84L-84 6Z", c.line, gap: 7, angle: 12, 0.9, step: 10, weight: { q in 0.12 + max(0, q.y + 30) / 90 })
			p.fill("M168 -6L-52 30L20 92Z", c.main)
			p.engrave("M168 -6L-52 30L20 92Z", c.second, gap: 6, angle: 28, 0.7, step: 8, weight: { q in 0.14 + max(0, q.y) / 190 })
			let folds = "M168 -6L-146 -84L-84 6L-104 74L-52 30L20 92ZM168 -6L-84 6M168 -6L-52 30"
			p.line(folds, c.ink, 4); p.glowLine(folds, c.glow, 2.6)
		}
		p.disc(732, 318, 17, c.third); p.engraveBall(732, 318, 17, c.second, gap: 5, 0.6); p.glowFill(oval(732, 318, 17, 17), c.glow, reach: 20)
	}
}
