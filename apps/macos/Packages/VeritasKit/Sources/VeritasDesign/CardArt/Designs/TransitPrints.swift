import CoreGraphics

enum TransitPrintCards {
	static let all = [skyline, elevated, platform, kite]

	/// The skyline cut in inline lines on black, over a river of barcode stripes. After dark, dinner is on its way home.
	static let skyline = CardDesign("skyline", "Omnibus", .transit, focus: (240, 190, 1.7), [
		CardColorway("Tap", ground: 0x0c0c0f, shade: 0x1b1b21, line: 0x77777f, ink: 0x050507, light: 0xf8f8f4, main: 0xf8f8f4, second: 0xb9b9bd, third: 0xf0b323, glow: 0xffd84d, spark: 0x7df0ff),
		CardColorway("Express", ground: 0x12316e, shade: 0x1b4290, line: 0x7fa5e0, ink: 0x08193e, light: 0xf6f8ff, main: 0xf6f8ff, second: 0xb9cbee, third: 0xf6b73c, glow: 0xffd84d, spark: 0x7dffd8),
		CardColorway("Stoop", ground: 0x7c2f24, shade: 0x93402f, line: 0xd99a80, ink: 0x33100c, light: 0xfff4e6, main: 0xfff4e6, second: 0xf0c4a4, third: 0xf6c453, glow: 0xffe27a, spark: 0x8ff0d0)
	]) { p, c in
		p.paper(c.ground, lamp: 0.7)
		let ground = c.ground, w: CGFloat = 11
		p.disc(716, 74, 36, c.third); p.glowFill(oval(716, 74, 36, 36), c.glow, reach: 26)
		func block(_ d: String, _ width: CGFloat = 11) { p.fill(d, ground); p.inline(d, c.main, ground, width) }
		/// Rows of lit panes inside a building.
		func panes(_ x: CGFloat, _ y: CGFloat, _ columns: Int, _ rows: Int, _ dx: CGFloat, _ dy: CGFloat, _ seed: UInt64) {
			var dice = CardDice(seed)
			let dull = CGMutablePath(), lit = CGMutablePath()
			for row in 0..<rows { for column in 0..<columns {
				let pane = CGRect(x: x + CGFloat(column) * dx, y: y + CGFloat(row) * dy, width: 5, height: 9)
				if dice.roll() < 0.4 { lit.addRect(pane) } else { dull.addRect(pane) }
			} }
			p.fill(dull, c.second, p.isDark ? 0.3 : 0.55); p.fill(lit, c.third); p.glowFill(lit, c.glow, reach: 7)
		}
		block("M604 306V150H672V306"); panes(622, 172, 3, 6, 14, 22, 5)
		block("M786 306V128H880V306"); panes(806, 150, 4, 7, 16, 22, 8)
		// The tower with the needle of steel arches.
		block("M690 306V168H704V126C704 92 716 74 728 56C740 74 752 92 752 126V168H766V306")
		p.line("M728 56V16", c.main, 4)
		for i in 0..<4 { let r = 26 - CGFloat(i) * 5.5, y = 122 - CGFloat(i) * 13; p.line("M\(728 - r * 0.62) \(y)A\(r * 0.62) \(r * 0.7) 0 0 1 \(728 + r * 0.62) \(y)", c.main, 2.4) }
		panes(712, 186, 3, 5, 14, 22, 3)
		// The tower with the stepped top and the mast.
		block("M446 306V142H466V104H482V74H494V58H514V74H526V104H542V142H562V306")
		p.line("M504 58V8", c.main, 5); p.line("M504 26V8", c.main, 2)
		p.line("M496 66V300M512 66V300", c.main, 2.4, 0.9)
		panes(464, 162, 2, 6, 14, 22, 11); panes(526, 162, 2, 6, 14, 22, 12)
		// A walk-up with a water tank on the roof.
		block("M572 306V226H640V306"); panes(588, 242, 3, 3, 16, 20, 21)
		p.line("M588 220L594 190M624 220L618 190M590 208H622", c.main, 3.4)
		p.fill("M584 190V152H628V190Z", ground); p.line("M584 190V152H628V190Z", c.main, 3.4); p.fill("M580 152L606 130L632 152Z", c.main)
		p.line("M584 164H628M584 178H628", c.main, 2)
		// The stone bridge, two pointed arches to a tower.
		let deck: CGFloat = 270
		func cable(_ sag: String) { p.inline(sag, c.main, ground, 9) }
		let main = "M208 72C262 190 330 250 372 250C404 250 430 226 446 196", side = "M114 72C84 150 40 208 -20 236"
		let hang = CGMutablePath()
		for i in 0..<14 { let t = CGFloat(i + 1) / 15, x = 208 + 240 * t; hang.move(to: CGPoint(x: x, y: 60)); hang.addLine(to: CGPoint(x: x, y: deck)) }
		for i in 0..<9 { let t = CGFloat(i + 1) / 10, x = 114 - 134 * t; hang.move(to: CGPoint(x: x, y: 60)); hang.addLine(to: CGPoint(x: x, y: deck)) }
		for i in 0..<12 { let t = CGFloat(i + 1) / 12; hang.move(to: CGPoint(x: 208, y: 78)); hang.addLine(to: CGPoint(x: 208 + 220 * t, y: deck)); if i < 8 { hang.move(to: CGPoint(x: 114, y: 78)); hang.addLine(to: CGPoint(x: 114 - 150 * t, y: deck)) } }
		p.clip("\(main)V270H114V72\(side.dropFirst(7))V270H208Z") { p.line(hang, c.main, 1.7, 0.8) }
		cable(main)
		cable(side)
		let tower = "M104 306V86H96V62H226V86H218V306Z"
		p.fill(tower, ground)
		p.inline("M104 306V84H98V64H224V84H218V306", c.main, ground, w)
		for x in [122, 170] as [CGFloat] { p.inline("M\(x) 262V148C\(x) 130 \(x + 10) 118 \(x + 15) 108C\(x + 20) 118 \(x + 30) 130 \(x + 30) 148V262", c.main, ground, 7) }
		p.line("M112 92H210", c.main, 3)
		p.rect(-10, deck - 5, 460, 12, ground); p.inline("M-10 \(deck)H448", c.main, ground, 11)
		// The stripes along the foot of the card, which are also the river.
		p.rect(0, 306, 856, 240, c.light)
		var dice = CardDice(77), y: CGFloat = 314
		let bars = CGMutablePath()
		while y < 540 { let h = [3, 3, 5, 8, 13][Int(dice.roll() * 5)] as Int; bars.addRect(CGRect(x: 0, y: y, width: 856, height: CGFloat(h))); y += CGFloat(h) + [3, 4, 6, 9][Int(dice.roll() * 4)] }
		p.fill(bars, p.isDark ? c.ink : ground)
		if p.isDark {
			p.at(372, 303, scale: 1.12) {
				let rat = "M-54 0C-58 -20 -44 -34 -22 -36C-2 -38 12 -30 22 -20C34 -20 46 -12 52 -4C46 0 36 1 28 0Z"
				p.fill(rat, c.ink)
				p.glowLine(rat, c.spark, 2.6); p.glowLine("M-54 -4C-74 -2 -84 -14 -98 -8", c.spark, 2.4)
				p.fill(oval(18, -25, 8, 8), c.ink); p.glowLine(oval(18, -25, 7, 7), c.spark, 2.2); p.glowFill(oval(35, -11, 1.8, 1.8), c.spark, reach: 5)
				p.fill("M50 -10L104 -34L98 6Z", c.third); p.glowLine("M50 -10L104 -34L98 6Z", c.glow, 2.6)
				for (x, y) in [(82, -18), (88, -6), (70, -10)] as [(CGFloat, CGFloat)] { p.disc(x, y, 3.8, 0xff5d4d) }
			}
		}
	}

	/// Two inks on card stock, blue printed a hair off the gold. A train over the avenue, water tanks and a fire escape.
	static let elevated = CardDesign("elevated", "Swipe again", .transit, focus: (330, 200, 1.6), [
		CardColorway("Token", ground: 0xf7b718, shade: 0xe99f0c, line: 0xc07a08, ink: 0x142f7a, light: 0xfff6d8, main: 0x1f47a8, second: 0x5f7fc6, third: 0xe2542f, glow: 0xffd84d, spark: 0x7de0ff),
		CardColorway("Bubblegum", ground: 0xf4b9c2, shade: 0xe79aa8, line: 0xc26a80, ink: 0x1c3a4a, light: 0xfff6f2, main: 0x1f6072, second: 0x5b96a2, third: 0xf0b323, glow: 0xffe27a, spark: 0x8ff5e2),
		CardColorway("Overnight", ground: 0x9fd4c8, shade: 0x82c0b3, line: 0x4c9386, ink: 0x4a1d2c, light: 0xfbfff2, main: 0xa2333f, second: 0xcf7a72, third: 0xf2c14a, glow: 0xff9a7d, spark: 0xd8ff8a)
	]) { p, c in
		p.paper(c.ground, lamp: 0.3)
		let off = (x: CGFloat(-5), y: CGFloat(4))
		let ink = p.isDark ? c.main.mixed(0.62, into: c.ink) : c.main
		p.halftone(box(0, 0, 856, 540), c.shade, gap: 11, angle: 18, 0.9) { q in max(0, (q.y - 40) / 420) * 0.8 }
		// The sun. After dark it turns out to be an old token.
		p.disc(196, 104, 74, c.light); p.halftone(oval(196, 104, 74, 74), c.third, gap: 8, angle: 40, p.isDark ? 0.5 : 0.9) { q in 0.15 + max(0, (q.y - 50) / 130) * 0.75 }
		if p.isDark {
			// Brass, milled at the edge, with the five-sided hole of the last tokens ever struck.
			let brass = c.glow.mixed(0.78, into: c.ink), hole = poly((0..<5).map { spoke(196, 104, 27, (CGFloat($0) / 5 * 2 - 0.5) * .pi) })
			p.disc(196, 104, 74, brass); p.clip(oval(196, 104, 74, 74)) { p.haze(166, 66, 90, c.light, 0.55) }
			p.line(oval(196, 104, 69, 69), c.ink, 9, 0.5, dash: [2.4, 3], round: false); p.ring(196, 104, 61, c.ink, 2, 0.6)
			p.glowLine(oval(196, 104, 74, 74), c.glow, 4)
			for k in 0..<5 { let at = spoke(196, 104, 45, (CGFloat(k) / 5 * 2 - 0.3) * .pi); p.fill(star(at.x, at.y, 9), c.ink, 0.62) }
			p.fill(hole, c.ground); p.glowLine(hole, c.spark, 3)
		}
		/// A shape in both inks: the light one where it belongs, the blue one a little off.
		func print(_ shape: some CardShape, _ under: CardInk, _ over: CardInk, _ weight: CGFloat = 1, tone: ((CGPoint) -> CGFloat)? = nil) {
			p.fill(shape, under)
			p.at(off.x, off.y) { if let tone { p.halftone(shape, over, gap: 7, angle: 45, weight, tone: tone) } else { p.fill(shape, over, weight) } }
		}
		func tank(_ x: CGFloat, _ y: CGFloat, _ s: CGFloat) {
			p.at(x, y, scale: s) {
				p.line("M-30 0L-24 -46M30 0L24 -46M-28 -6L25 -40M28 -6L-25 -40M0 0V-46", ink, 4.5)
				print("M-34 -46V-104H34V-46Z", c.light, ink) { q in 0.22 + max(0, (q.x + 10) / 60) * 0.7 }
				p.line("M-34 -46V-104H34V-46ZM-34 -62H34M-34 -88H34", ink, 3.6)
				p.fill("M-41 -103L0 -138L41 -103Z", ink)
			}
		}
		// Far roofs.
		let far = "M-10 400V196H70V168H128V214H250V186H318V232H420V176H452V160H500V176H548V560H-10Z"
		p.fill(far, c.second, p.isDark ? 0.5 : 0.75)
		p.halftone(far, ink, gap: 8, angle: 45, 0.8) { q in 0.1 + max(0, (q.y - 170) / 240) * 0.5 }
		tank(96, 170, 0.62); tank(300, 188, 0.8); tank(478, 162, 0.7)
		// The brick walk-up with the fire escape.
		let house = "M596 560V70H880V560Z"
		print(house, c.light, c.third, 0.92)
		let bricks = CGMutablePath()
		for row in 0..<44 { let y = 82 + CGFloat(row) * 11; bricks.addRect(CGRect(x: 596, y: y, width: 270, height: 1.6)); for column in 0..<12 { bricks.addRect(CGRect(x: 596 + CGFloat(column) * 24 + (row % 2 == 0 ? 0 : 12), y: y, width: 1.6, height: 11)) } }
		p.at(off.x, off.y) { p.fill(bricks, p.isDark ? c.ink : c.light, 0.5) }
		print("M584 92V62H884V92Z", c.light, ink); p.line("M592 78H870", c.light, 2, 0.8, dash: [9, 9], round: false)
		for x in [622, 690, 786] as [CGFloat] { for y in [112, 190, 268] as [CGFloat] {
			let pane = box(x, y, 40, 54)
			p.fill(pane, c.light); p.at(off.x * 0.5, off.y * 0.5) { p.halftone(pane, ink, gap: 6, angle: 45) { q in 0.75 - (q.y - y) / 110 } }
			if (x + y).truncatingRemainder(dividingBy: 4) == 2 { p.glowFill(pane, c.glow, reach: 12) }
			p.line(pane, ink, 3.4); p.line("M\(x) \(y + 27)h40", ink, 3); p.rect(x - 5, y + 54, 50, 7, ink)
		} }
		for (i, y) in ([168, 246, 324] as [CGFloat]).enumerated() {
			p.line("M612 \(y)H740M612 \(y - 24)H740", ink, 4)
			p.line(joined((0..<11).map { "M\(614 + CGFloat($0) * 12.4) \(y)v-24".cardPath }), ink, 2)
			if i < 2 { let s: CGFloat = i == 0 ? 1 : -1; p.line("M\(676 - 34 * s) \(y)L\(676 + 34 * s) \(y + 78)M\(690 - 34 * s) \(y)L\(690 + 34 * s) \(y + 78)", ink, 3); p.line(joined((1..<8).map { k in let t = CGFloat(k) / 8; return "M\(676 - 34 * s + 68 * s * t) \(y + 78 * t)h14".cardPath }), ink, 2) }
		}
		// The structure: columns, brackets, girder, ties, and the train standing on the rails.
		let rail: CGFloat = 288
		for x in [70, 300, 530] as [CGFloat] {
			print("M\(x - 13) 540V\(rail + 40)H\(x + 13)V540Z", c.light, ink)
			p.at(off.x, off.y) { p.line("M\(x) \(rail + 118)Q\(x) \(rail + 46) \(x + 66) \(rail + 40)M\(x) \(rail + 118)Q\(x) \(rail + 46) \(x - 66) \(rail + 40)", ink, 8) }
		}
		print(box(-10, rail + 8, 884, 36), c.light, ink)
		p.at(off.x, off.y) {
			p.line(joined((0..<30).map { i in let x = CGFloat(i) * 30 - 10; return "M\(x) \(rail + 40)L\(x + 15) \(rail + 14)L\(x + 30) \(rail + 40)".cardPath }), p.isDark ? c.second : c.ground, 3)
			p.rect(-10, rail + 1, 884, 5, ink)
			p.fill(joined((0..<46).map { box(CGFloat($0) * 19.4 - 6, rail + 5, 11, 8) }), ink)
		}
		for (n, x) in ([-236, 28, 292] as [CGFloat]).enumerated() {
			let front = n == 2, w: CGFloat = 254
			let body = front ? "M\(x) \(rail - 22)V\(rail - 112)Q\(x) \(rail - 124) \(x + 12) \(rail - 124)H\(x + w - 26)Q\(x + w - 4) \(rail - 122) \(x + w) \(rail - 96)V\(rail - 22)Z" : "M\(x) \(rail - 22)V\(rail - 112)Q\(x) \(rail - 124) \(x + 12) \(rail - 124)H\(x + w - 12)Q\(x + w) \(rail - 124) \(x + w) \(rail - 112)V\(rail - 22)Z"
			for wheel in [34, 66, w - 66, w - 34] as [CGFloat] { p.disc(x + wheel, rail - 10, 11.5, ink); p.disc(x + wheel, rail - 10, 4, c.light) }
			p.rect(x + 14, rail - 24, w - 28, 12, ink)
			p.fill(body, c.light)
			p.clip(body) {
				p.at(off.x, off.y) {
					p.halftone(body, ink, gap: 6, angle: 45, 0.8) { q in 0.05 + max(0, (q.y - (rail - 70)) / 60) * 0.4 }
					for i in 0..<4 { p.line("M\(x - 4) \(rail - 46 + CGFloat(i) * 6)H\(x + w + 10)", ink, 2) }
					p.rect(x - 6, rail - 124, w + 12, 9, ink)
				}
				for k in 0..<3 {
					let d = x + 24 + CGFloat(k) * (front ? 72 : 80)
					let door = box(d, rail - 106, 36, 84)
					p.fill(door, c.light); p.line(door, ink, 3); p.line("M\(d + 18) \(rail - 106)v84", ink, 2.4)
					for dx in [4, 21] as [CGFloat] { p.rect(d + dx, rail - 98, 11, 30, ink, corner: 2); p.glowFill(box(d + dx, rail - 98, 11, 30, 2), c.glow, reach: 6) }
					if k < 2 || !front { let g = box(d + 42, rail - 98, k == 2 ? 24 : (front ? 26 : 34), 32, 4); p.fill(g, ink); p.glowFill(g, c.glow, reach: 8) }
				}
				if front { p.fill("M\(x + w - 28) \(rail - 100)H\(x + w - 6)Q\(x + w) \(rail - 92) \(x + w) \(rail - 66)H\(x + w - 28)Z", ink); p.fill(box(x + w - 14, rail - 54, 10, 10, 3), c.third); p.glowFill(box(x + w - 14, rail - 54, 10, 10, 3), c.glow, reach: 24) }
			}
			p.line(body, ink, 4)
			if n < 2 { p.rect(x + w, rail - 100, 10, 78, ink) }
		}
		if p.isDark { p.fill("M542 \(rail - 50)L700 \(rail - 86)V\(rail - 8)Z", c.glow, 0.16) }
	}

	/// Hand-set tiles, like the pictures on the station walls. A new train pulls in, doors about to open.
	static let platform = CardDesign("platform", "Stand clear", .transit, focus: (428, 200, 1.9), [
		CardColorway("Express", ground: 0xdfe5e4, shade: 0xc3cccc, line: 0x93a1a3, ink: 0x10151d, light: 0xf7f7f1, main: 0x2450a8, second: 0xb7c0c6, third: 0xf2b632, glow: 0xffe27a, spark: 0x7df0ff),
		CardColorway("Local", ground: 0xe7e4d6, shade: 0xccc8b4, line: 0xa09a80, ink: 0x15140f, light: 0xfbf8ec, main: 0xc23a2a, second: 0xb9bcb6, third: 0xf0b62e, glow: 0xffd66b, spark: 0x9dffb0),
		CardColorway("Crosstown", ground: 0xdfe8dc, shade: 0xc2d0be, line: 0x90a48c, ink: 0x101a14, light: 0xf6faf0, main: 0x2f7f4f, second: 0xb4c0b8, third: 0xf2bd3c, glow: 0xffe27a, spark: 0xff9ad0)
	]) { p, c in
		let dark = p.isDark
		p.paper(dark ? c.ink : c.line)
		let wall = dark ? c.ground.mixed(0.8, into: c.line) : c.light, band = dark ? c.main : c.main, gold = c.third
		let cx: CGFloat = 428
		// The front of the train: a wide body with a blue mask and two slanted lights.
		let body = "M262 392V120C262 76 300 44 356 38H500C556 44 594 76 594 120V392Z".cardPath
		let mask = "M288 330V126C290 92 316 70 360 64H496C540 70 566 92 568 126V330L520 356H336Z".cardPath
		let left = "M306 226V136C308 112 324 98 352 92H366V226Z".cardPath, right = "M550 226V136C548 112 532 98 504 92H490V226Z".cardPath
		let door = box(382, 92, 92, 206), glass = box(396, 128, 64, 96), sign = box(376, 46, 104, 30)
		let slantL = "M302 262L340 322L352 314L316 254Z".cardPath, slantR = "M554 262L516 322L504 314L540 254Z".cardPath
		let tunnel = "M214 392V130C214 60 280 10 360 10H496C576 10 642 60 642 130V392Z".cardPath
		p.mosaic(CGRect(x: 0, y: 0, width: 856, height: 540), tile: 12.4, seed: 21) { q in
			if q.y > 350 {
				let track = abs(q.x - cx)
				if track < 176 { return abs(track - 96 - (q.y - 350) * 0.3) < 7 ? c.second : c.ink }
				if q.y < 388 { return gold }
				return (Int(q.x / 25) + Int(q.y / 25)) % 2 == 0 ? c.shade : c.second
			}
			if sign.contains(q) { return dark ? c.ink : c.ink }
			if slantL.contains(q) || slantR.contains(q) { return dark ? c.glow : c.light }
			if glass.contains(q) || left.contains(q) || right.contains(q) { return dark ? c.glow.mixed(0.82, into: c.main) : c.ink }
			if door.contains(q) { return c.main.mixed(0.78, into: c.light) }
			if mask.contains(q) { return c.main }
			if body.contains(q) { return abs(q.x - cx) > 150 ? c.second : c.light }
			if tunnel.contains(q) { return c.ink }
			// The wall: a border of colored tiles over white ones, and a plaque on each side.
			let side = abs(q.x - cx)
			if q.y < 88 {
				if q.y < 13 || q.y > 75 { return c.ink.mixed(0.55, into: band) }
				if q.y < 25 || q.y > 63 { return gold }
				let step = (Int((side + 6) / 12.4) + (q.y > 44 ? 1 : 0) + Int(q.y / 12.4)) % 4
				return step == 0 ? c.light : step == 2 ? gold : band
			}
			let frame = CGRect(x: 250, y: 150, width: 150, height: 112)
			let at = CGPoint(x: side, y: q.y)
			if frame.contains(at) {
				if !frame.insetBy(dx: 12.4, dy: 12.4).contains(at) { return gold }
				if !frame.insetBy(dx: 25, dy: 25).contains(at) { return band }
				let u = (side - 325) / 37, v = (q.y - 206) / 31
				if abs(u) + abs(v) < 0.42 { return gold }
				return abs(u) + abs(v) < 1.02 ? c.light : band
			}
			return wall
		}
		p.fill(joined((0..<9).map { i in box(390 + CGFloat(i) * 9, 56, 5.4, 10, 1) }), c.third); p.glowFill(joined((0..<9).map { i in box(390 + CGFloat(i) * 9, 56, 5.4, 10, 1) }), c.glow, reach: 8)
		p.glowFill(slantL, c.glow, reach: 26); p.glowFill(slantR, c.glow, reach: 26)
		if dark {
			p.glowLine("M-10 350H252M604 350H866", c.spark, 3)
		}
		p.line("M382 310V350M474 310V350M396 338H460", c.ink, 6)
	}

	/// Cut in linoleum: a green trolley, brick rowhouses and the tower with a hat on. A storm comes in after dark.
	static let kite = CardDesign("kite", "Kite and key", .transit, focus: (512, 270, 1.6), [
		CardColorway("Fare teal", ground: 0x17b3a6, shade: 0x0f978d, line: 0x9fe6dc, ink: 0x10262c, light: 0xfdf3dc, main: 0x2f7d46, second: 0xb8472f, third: 0xe7b04a, glow: 0xffe14d, spark: 0x8ff0ff),
		CardColorway("Brick", ground: 0xe9b994, shade: 0xdb9f77, line: 0xfbe5cf, ink: 0x2c1a1a, light: 0xfff6e6, main: 0x3b7a55, second: 0xa8402f, third: 0xe2a63c, glow: 0xffe27a, spark: 0x9dffe0),
		CardColorway("Schuylkill", ground: 0x3c6b94, shade: 0x2f5a80, line: 0xa9cbe4, ink: 0x101c2c, light: 0xfbf4e2, main: 0x2f8058, second: 0xc0533a, third: 0xefbf55, glow: 0xffe14d, spark: 0x7dfcff)
	]) { p, c in
		p.paper(c.ground, lamp: 0.36)
		p.raise(13) {
			let sky = box(0, -20, 856, 372), tx: CGFloat = 268
			p.gouges(sky, c.line, seed: 5, gap: 13, length: 46, width: 3.6, p.isDark ? 0.55 : 0.75, angle: { q in atan2(q.y - 150, q.x - tx) }, keep: { q in min(0.95, 0.25 + hypot(q.x - tx, q.y - 150) / 700) })
			let key = c.ink
			// City Hall's tower: shaft, clock, columns, dome, and the founder on top.
			func tower() {
				let stone = c.light
				p.fill("M206 360V178H330V360Z", stone); p.line("M206 360V178H330V360Z", key, 5)
				p.fill("M198 180L206 166H330L338 180Z", key)
				p.fill("M216 168V96H320V168Z", stone); p.line("M216 168V96H320V168", key, 5)
				p.disc(tx, 132, 27, stone); p.glowFill(oval(tx, 132, 26, 26), c.glow, reach: 22); p.line(oval(tx, 132, 27, 27), key, 5); p.line("M268 132V114M268 132L280 139", key, 4)
				p.line("M226 104V160M310 104V160", key, 4)
				p.fill("M208 98L216 86H320L328 98Z", key)
				p.fill("M226 88V66H310V88Z", stone); p.line("M226 88V66H310V88", key, 4.5); p.line("M238 86V70M250 86V70M262 86V70M274 86V70M286 86V70M298 86V70", key, 4)
				p.fill("M228 66C230 48 250 42 254 34H282C286 42 306 48 308 66Z", c.shade.mixed(0.4, into: c.light)); p.line("M228 66C230 48 250 42 254 34H282C286 42 306 48 308 66Z", key, 4.5)
				p.line("M246 62C248 52 256 46 260 38M268 62V38M290 62C288 52 280 46 276 38", key, 2.8)
				p.fill("M258 35L261 14C261 9 264 7 268 7C272 7 275 9 275 14L279 35Z", key); p.disc(268, 3, 4.4, key); p.rect(260, 0, 16, 2.6, key); p.line("M274 15L285 22", key, 3.4)
				for (y, h) in [(196, 44), (256, 52)] as [(CGFloat, CGFloat)] { for x in [222, 254, 286] as [CGFloat] {
					let arch = "M\(x) \(y + h)V\(y + 14)A14 14 0 0 1 \(x + 28) \(y + 14)V\(y + h)Z"
					p.fill(arch, key); if x != 254 || y < 200 { p.glowFill("M\(x + 5) \(y + h)V\(y + 15)A9 9 0 0 1 \(x + 23) \(y + 15)V\(y + h)Z", c.glow, reach: 8) }
					p.line("M\(x + 14) \(y)V\(y + h)", stone, 2.4)
				} }
				p.gouges("M206 360V178H330V360Z", key, seed: 9, gap: 9, length: 18, width: 2, 0.7, angle: { _ in 0 }, keep: { q in q.x > 300 ? 0.7 : 0.05 })
			}
			p.at(tx, 360, scale: 0.955) { p.at(-tx, -360) { tower() } }
			/// One rowhouse: cornice, two floors of windows, a door up a marble stoop.
			func house(_ x: CGFloat, _ w: CGFloat, _ top: CGFloat, _ brick: CardInk, door: CardInk, right: Bool, seed: UInt64) {
				let front = box(x, top, w, 352 - top)
				p.fill(front, brick)
				let courses = CGMutablePath(); var row = 0; var y = top + 10
				while y < 352 { courses.addRect(CGRect(x: x, y: y, width: w, height: 1.7)); var bx = x + (row % 2 == 0 ? 0 : 9); while bx < x + w { courses.addRect(CGRect(x: bx, y: y, width: 1.7, height: 9)); bx += 18 }; y += 9; row += 1 }
				p.clip(front) { p.fill(courses, p.isDark ? key : c.light, 0.5) }
				p.line(front, key, 5)
				p.fill("M\(x - 5) \(top + 16)L\(x - 10) \(top - 8)H\(x + w + 10)L\(x + w + 5) \(top + 16)Z", key)
				p.line("M\(x) \(top + 5)H\(x + w)", c.light, 4, dash: [6, 6], round: false)
				var dice = CardDice(seed)
				let columns = w > 110 ? 3 : 2, pitch = w / CGFloat(columns)
				for floor in 0..<3 { for column in 0..<columns {
					let wx = x + pitch * (CGFloat(column) + 0.5) - 12, wy = top + 34 + CGFloat(floor) * 68
					let isDoor = floor == 2 && column == (right ? columns - 1 : 0)
					if wy + 40 > 352 { continue }
					if isDoor || wy > 290 { continue }
					p.rect(wx - 4, wy - 7, 32, 6, c.light); p.rect(wx - 4, wy + 42, 32, 5, c.light)
					p.rect(wx, wy, 24, 42, key); if dice.roll() < 0.62 { p.glowFill(box(wx + 3, wy + 3, 18, 36), c.glow, reach: 8) }
					p.line("M\(wx + 12) \(wy + 3)V\(wy + 40)M\(wx + 2) \(wy + 21)H\(wx + 22)", p.isDark ? key : c.light, 2.4)
					p.rect(wx - 13, wy, 8, 42, door); p.rect(wx + 29, wy, 8, 42, door)
				} }
				let dx = right ? x + w - pitch / 2 - 14 : x + pitch / 2 - 14
				p.rect(dx - 5, 270, 38, 60, c.light); p.rect(dx, 275, 28, 55, door); p.disc(dx + 22, 304, 2.6, c.third)
				for s in 0..<3 { p.rect(dx - 8 - CGFloat(s) * 5, 328 + CGFloat(s) * 8, 44 + CGFloat(s) * 10, 8.4, c.light); p.line("M\(dx - 8 - CGFloat(s) * 5) \(328 + CGFloat(s) * 8)h\(44 + CGFloat(s) * 10)", key, 2.4) }
			}
			house(-14, 102, 94, c.second, door: c.main, right: true, seed: 2)
			house(88, 96, 118, c.second.mixed(0.72, into: c.third), door: c.shade, right: false, seed: 3)
			house(664, 104, 82, c.second.mixed(0.72, into: c.third), door: c.shade, right: false, seed: 4)
			house(768, 104, 104, c.second, door: c.main, right: true, seed: 6)
			// The street, with the rails the trolley stands on.
			p.rect(0, 352, 856, 210, key)
			p.gouges(box(0, 360, 856, 200), c.shade, seed: 14, gap: 13, length: 60, width: 3, 0.7, angle: { _ in 0 }, keep: { _ in 0.7 })
			p.rect(0, 351, 856, 5, c.light)
			p.line("M-10 178H880", key, 3)
			trolley(p, c)
			if p.isDark {
				// The secret: a kite, a string, a key, and the sky deciding to help.
				let bolt = "M560 -6L532 44H554L526 96L586 34H562L590 -6Z"
				p.glowFill(bolt, c.glow, reach: 18)
				p.at(438, 70, turn: 24) { let kite = "M0 -44L30 -8L0 50L-30 -8Z"; p.fill(kite, c.ink); p.glowLine(kite, c.spark, 3.4); p.glowLine("M0 -44V50M-30 -8H30", c.spark, 2); }
				p.glowLine("M418 116C408 140 446 150 432 176C424 192 404 192 400 204", c.spark, 2)
				p.at(400, 206) { p.glowLine(oval(0, 9, 9, 9), c.glow, 4); p.glowLine("M0 18V48M0 36H11M0 46H11", c.glow, 4) }
			}
		}
	}

	private static func trolley(_ p: CardPen, _ c: CardTints) {
		let key = c.ink
		p.at(512, 352) {
			p.line("M44 -122L118 -174M56 -122L124 -173", key, 4)
			for x in [-96, -58, 62, 100] as [CGFloat] { p.disc(x, -13, 13, key); p.disc(x, -13, 5, c.light) }
			let body = "M-142 -22V-74C-142 -98 -130 -116 -106 -118H102C130 -116 146 -96 148 -70V-22C148 -17 145 -14 140 -14H-134C-139 -14 -142 -17 -142 -22Z"
			p.fill(body, c.light)
			p.clip(body) {
				p.rect(-150, -56, 310, 50, c.main)
				p.gouges(box(-150, -48, 310, 40), c.light, seed: 31, gap: 9, length: 40, width: 1.7, 0.6, angle: { _ in 0 }, keep: { q in q.y > -30 ? 0.65 : 0.15 })
				p.rect(-150, -61, 310, 6, c.second); p.rect(-150, -122, 310, 13, c.shade.mixed(0.35, into: c.light))
			}
			p.fill("M-70 -118C-66 -130 -56 -132 -48 -132H70C78 -132 86 -128 90 -118Z", c.shade.mixed(0.35, into: c.light)); p.line("M-70 -118C-66 -130 -56 -132 -48 -132H70C78 -132 86 -128 90 -118Z", key, 4)
			for i in 0..<7 { let x = -128 + CGFloat(i) * 27; if i == 3 { continue }; let g = box(x, -100, 20, 32, 4); p.fill(g, key); p.glowFill(g, c.glow, reach: 8) }
			let front = "M112 -102H124C134 -96 139 -84 140 -68H112Z"; p.fill(front, key); p.glowFill(front, c.glow, reach: 8)
			for x in [-50, 82] as [CGFloat] { let d = box(x, -102, 25, 86, 3); p.fill(d, c.light); p.line(d, key, 3.6); p.line("M\(x + 12.5) -102V-16", key, 3); for dx in [3, 15] as [CGFloat] { p.rect(x + dx, -96, 7, 60, key); p.glowFill(box(x + dx, -96, 7, 60), c.glow, reach: 5) } }
			for (x, hat) in [(-118, false), (-91, true), (-10, false), (44, true)] as [(CGFloat, Bool)] { p.disc(x, -82, 6, p.isDark ? key : c.light); p.fill("M\(x - 9) -68C\(x - 9) -76 \(x + 9) -76 \(x + 9) -68Z", p.isDark ? key : c.light); if hat { p.rect(x - 9, -89, 18, 3, c.third); p.rect(x - 5, -95, 10, 7, c.third) } }
			p.line(body, key, 5)
			p.disc(141, -40, 8, c.third); p.line(oval(141, -40, 8, 8), key, 3); p.glowFill(oval(141, -40, 7, 7), c.glow, reach: 32)
			p.fill("M136 -14H158L152 -5H136Z", key)
		}
	}
}
