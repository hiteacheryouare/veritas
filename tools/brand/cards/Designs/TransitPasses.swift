import CoreGraphics

/// Three passes drawn as the plastic in your pocket, where the other transit cards draw the city.
enum TransitPassCards {
	static let all = [slant, airbrush, pleats]

	/// A city's worth of things, set in a slant like the lettering on an old pass, over the stripe that opened the gates.
	static let slant = CardDesign("slant", "Unlimited ride", .transit, focus: (200, 180, 1.5), [
		CardColorway("Gold", ground: 0xf9b91a, shade: 0xef9a0a, line: 0xc67c06, ink: 0x15161c, light: 0xfff3cf, main: 0x1a4fa8, second: 0xffd96b, third: 0xe2542f, glow: 0xffd84d, spark: 0x7de0ff),
		CardColorway("First issue", ground: 0x1f55b4, shade: 0x17439a, line: 0x5f8fdc, ink: 0x0c1226, light: 0xdce9ff, main: 0xffc72e, second: 0x4a7fd6, third: 0xf2694a, glow: 0xffd84d, spark: 0x7de0ff),
		CardColorway("Last train", ground: 0xf08a5a, shade: 0xe0603f, line: 0xb8452c, ink: 0x1d1226, light: 0xffeedd, main: 0x4b2a86, second: 0xffbe7a, third: 0xffd45a, glow: 0xffb35a, spark: 0x8ff0ff)
	]) { p, c in
		// The back of another card lies underneath. It shows through the hole and past the clipped corner.
		p.paper(p.isDark ? c.ink : 0xf7f5f0)
		if !p.isDark { p.engrave(box(700, 0, 156, 120), c.line, gap: 8, angle: 42, 0.4, weight: { _ in 0.22 }) }
		let card = CGMutablePath()
		card.addPath("M-10 -10H764L866 92V550H-10Z".cardPath); card.addPath(oval(44, 214, 14, 14))
		for step in [1, 0.6, 0.3] as [CGFloat] { p.at(3 * step, 8 * step) { p.fill(card, 0x0b0d18, 0.14, evenOdd: true) } }
		p.fill(card, c.ground, evenOdd: true)
		if p.isDark { p.clip("M-10 -10H764L866 92V550H-10Z") { p.haze(430, -60, 560, c.shade, 0.9) } }
		p.clip("M-10 -10H764L866 92V262H-10Z") {
			p.haze(20, 20, 330, c.shade, 0.75); p.haze(720, 250, 380, c.light, p.isDark ? 0.12 : 0.62); p.haze(330, 300, 260, c.second, p.isDark ? 0.3 : 0.7)
			// Tall on the left and small on the right, on a line that climbs.
			let tall: CGFloat = 206, fall: CGFloat = 0.162, narrow: CGFloat = 0.87
			func height(_ x: CGFloat) -> CGFloat { tall - fall * x }
			func foot(_ x: CGFloat) -> CGFloat { 250 - 0.176 * x }
			func across(_ u: CGFloat) -> CGFloat { tall / fall * (1 - exp(-fall * u / 100)) + 8 }
			let word = CGMutablePath(), shadow = CGMutablePath()
			var u: CGFloat = 0
			for (shape, wide) in letters {
				let path = shape.cardPath, start = u
				word.addPath(path.bent { q in let x = across(start + q.x * narrow); return CGPoint(x: x, y: foot(x) - (100 - q.y) / 100 * height(x)) })
				shadow.addPath(path.bent { q in let x = across(start + q.x * narrow), up = (100 - q.y) / 100 * height(x); return CGPoint(x: x + up * 0.5, y: foot(x) + 3 + up * 0.62) })
				u += wide * narrow + 9
			}
			p.fill(shadow, p.isDark ? c.ink : c.line, p.isDark ? 0.4 : 0.34, evenOdd: true)
			if p.isDark { p.line(word, c.spark, 5, 0.16); p.line(word, c.spark, 2.2, 0.75) }
			p.fill(word, c.main, evenOdd: true)
			p.clip("M0 0H856V60L0 130Z") { p.fill(word, c.light, p.isDark ? 0.06 : 0.12, evenOdd: true) }
		}
		p.ring(44, 214, 15.5, p.isDark ? c.spark : c.ink, 2.4, 0.55)
		p.disc(44, 214, 14, p.isDark ? c.ink : 0xf7f5f0)
		// The stripe. After dark there is a train in it.
		let top: CGFloat = 262, deep: CGFloat = 80
		p.rect(-10, top, 880, deep, c.ink)
		var dice = CardDice(5)
		let hairs = CGMutablePath()
		for _ in 0..<220 { hairs.addRect(CGRect(x: dice.roll(-80, 820), y: top + dice.roll(1, deep - 1), width: dice.roll(40, 260), height: dice.roll(0.4, 1))) }
		p.fill(hairs, c.light, p.isDark ? 0.08 : 0.15)
		p.rect(-10, top, 880, 1.6, c.light, 0.3)
		if p.isDark {
			p.clip(box(0, top, 856, deep)) {
				p.haze(150, top + 40, 190, c.glow, 0.34)
				for n in 0..<4 {
					let x = 168 + CGFloat(n) * 232
					let body = n == 0 ? "M\(x + 34) \(top + 12)H\(x + 224)V\(top + 64)H\(x + 4)Q\(x - 2) \(top + 30) \(x + 34) \(top + 12)Z" : "M\(x) \(top + 12)H\(x + 224)V\(top + 64)H\(x)Z"
					p.fill(body, c.light.mixed(0.62, into: c.ink)); p.rect(x + (n == 0 ? 6 : 0), top + 52, n == 0 ? 218 : 224, 4, c.spark, 0.8)
					for k in 0..<3 {
						let d = x + 56 + CGFloat(k) * 62
						p.glowFill(box(d, top + 21, 34, 22, 3), c.glow, reach: 7)
						if (n * 3 + k) % 4 != 1 { p.disc(d + 11 + CGFloat((n + k) % 3) * 5, top + 36, 5.4, c.ink); p.fill(box(d + 5 + CGFloat((n + k) % 3) * 5, top + 40, 12, 6, 3), c.ink) }
					}
					p.line("M\(x + 46) \(top + 14)V\(top + 62)M\(x + 108) \(top + 14)V\(top + 62)M\(x + 170) \(top + 14)V\(top + 62)", c.ink, 2.4)
					for w in [44, 78, 160, 194] as [CGFloat] { p.disc(x + w, top + 67, 7, c.shade) }
				}
				p.glowFill(oval(182, top + 47, 5, 5), c.light, reach: 12)
				p.fill("M178 \(top + 42)L-20 \(top + 14)V\(top + 84)L178 \(top + 52)Z", c.glow, 0.2)
				p.rect(-10, top + 74, 880, 2.4, c.line)
			}
		}
		// Which way in.
		for (i, x) in ([54, 146, 246] as [CGFloat]).enumerated() {
			let s: CGFloat = 1 + CGFloat(i) * 0.08
			p.at(x, 436, scale: s) { p.fill("M-26 0L30 -26L16 0L30 26Z", c.light) }
		}
		p.line("M262 436H800", c.light, 9, round: false)
		p.line("M54 494H800", p.isDark ? c.line : c.light, 2.4, 0.8, dash: [3, 9], round: false)
	}

	/// The letters of the slant: 100 tall, standing on their feet, each with its width.
	private static let letters: [(String, CGFloat)] = [
		// A bridge that would like to be an M.
		("M0 100V8H5V0H43V8H48C55 34 66 50 80 54C94 50 105 34 112 8H117V0H155V8H160V100H112V76H48V100ZM12 62V36C12 27 14 22 17 18C20 22 22 27 22 36V62ZM27 62V36C27 27 29 22 32 18C35 22 37 27 37 36V62ZM123 62V36C123 27 125 22 128 18C131 22 133 27 133 36V62ZM138 62V36C138 27 140 22 143 18C146 22 148 27 148 36V62ZM55 64H58V46L55 38ZM64 64H67V55L64 52ZM93 64H96V52L93 55ZM102 64H105V38L102 46ZM12 100V76H37V100ZM123 100V76H148V100Z", 160),
		// A bagel.
		("M44 32C70 32 88 47 88 66C88 85 70 100 44 100C18 100 0 85 0 66C0 47 18 32 44 32ZM44 54C34 54 27 59 27 66C27 73 34 78 44 78C54 78 61 73 61 66C61 59 54 54 44 54ZM20 46L26 42L28 45L22 49ZM40 39H47V43H40ZM64 45L70 49L68 52L62 48ZM12 66H15V73H12ZM72 72H76V79H72ZM30 86L36 89L34 92L28 89ZM54 87L60 84L62 87L56 90Z", 88),
		// Coffee to go.
		("M8 26H12L15 16H53L56 26H60V37H56L50 100H18L12 37H8ZM15 52L17 72L23 64L28.500 72L34 64L39.500 72L45 64L51 72L53 52L47 60L41.500 52L36 60L30.500 52L25 60Z", 68),
		// A hydrant.
		("M26 10H34V16C44 18 49 25 50 34H54V43H50V50H57V46H62V66H57V62H50V88H56V100H4V88H10V62H3V66H-2V46H3V50H10V43H6V34H10C11 25 16 18 26 16ZM30 49C24 49 21 53 21 57C21 61 24 65 30 65C36 65 39 61 39 57C39 53 36 49 30 49Z", 60),
		// A water tank.
		("M34 0L66 22V26H62V62H58L64 100H54L50 70L36 84L52 100H40L34 92L28 100H16L32 84L18 70L14 100H4L10 62H6V26H2V22ZM12 34V39H56V34ZM12 48V53H56V48ZM24 66L34 77L44 66Z", 68),

		// A pigeon, unmoved.
		("M20 30C32 28 40 36 41 48C50 56 66 60 80 66L108 80L106 88L82 86C76 92 66 94 58 94V100H46V94H42V100H30V93C16 88 10 76 14 62C16 54 17 50 13 47L2 45L8 40C9 34 13 31 20 30ZM22 38C20 38 18.500 39.500 18.500 41.500C18.500 43.500 20 45 22 45C24 45 25.500 43.500 25.500 41.500C25.500 39.500 24 38 22 38Z", 110),
		// The tallest one, for the last letter.
		("M29 -8H33V8H38V18H44V32H50V54H56V100H6V54H12V32H18V18H24V8H29ZM22 38V48H27V38ZM35 38V48H40V38ZM18 60V72H24V60ZM28 60V72H34V60ZM38 60V72H44V60ZM18 80V92H24V80ZM28 80V92H34V80ZM38 80V92H44V80Z", 62)
	]

	/// Two inks and an airbrush: a dome, a needle and a train that comes up for air between the hills.
	static let airbrush = CardDesign("airbrush", "Stand on the right", .transit, focus: (300, 200, 1.5), [
		CardColorway("Blue and green", ground: 0xbfcbef, shade: 0x8fa0dc, line: 0x6b7fc8, ink: 0x25306e, light: 0xffffff, main: 0x4257b0, second: 0x4f9a45, third: 0x26642f, glow: 0xffa6cf, spark: 0xffe08a),
		CardColorway("Late October", ground: 0xf3d5b4, shade: 0xe0a878, line: 0xb87850, ink: 0x4a2438, light: 0xfffaf0, main: 0x9a4560, second: 0xd98a2e, third: 0x94481f, glow: 0xffb35a, spark: 0xffe6a0),
		CardColorway("Marble", ground: 0xd9dde4, shade: 0xb0b8c6, line: 0x8792a6, ink: 0x2b3344, light: 0xffffff, main: 0x5a667e, second: 0x9aa6b4, third: 0x4a5668, glow: 0xffa6cf, spark: 0xffe08a)
	]) { p, c in
		p.paper(c.ground)
		let night = p.isDark
		let lit = night ? c.light.mixed(0.72, into: c.main) : c.light, blue = c.main, soft = c.main.mixed(night ? 0.55 : 0.34, into: night ? c.ground : c.light)
		p.haze(120, 0, 420, c.shade, 0.7); p.haze(860, 20, 360, c.shade, 0.75); p.haze(430, 280, 360, c.light, night ? 0.1 : 0.85)
		for (x, y, r) in [(690, 84, 44), (744, 66, 56), (806, 88, 48), (640, 98, 26), (30, 92, 38), (78, 74, 46), (126, 96, 30)] as [(CGFloat, CGFloat, CGFloat)] {
			p.clip(box(x - r, y - r, r * 2, r + (118 - y))) { p.disc(x, y, r, c.light, night ? 0.1 : 0.95); p.haze(x + r * 0.4, y + r * 0.6, r * 1.1, c.shade, night ? 0.3 : 0.55) }
		}
		func hill(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ rim: Double = 1) {
			let shape = oval(x, y, rx, ry)
			p.fill(shape, c.second)
			p.clip(shape) {
				p.at(x - rx * 0.24, y - ry * 0.98) { p.haze(0, 0, rx * 0.62, night ? c.second.mixed(0.6, into: c.light) : c.second.mixed(0.42, into: c.light), rim) }
				p.haze(x + rx * 0.62, y - ry * 0.1, rx * 0.85, c.third, 0.95); p.haze(x, y + ry, rx * 0.9, c.third, 0.8)
			}
		}
		func tree(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
			p.disc(x, y, r, c.third); p.clip(oval(x, y, r, r)) { p.haze(x - r * 0.4, y - r * 0.5, r * 1.15, night ? c.second : c.second.mixed(0.6, into: c.light), 1) }
		}
		hill(360, 330, 250, 66, 0.8); hill(800, 330, 190, 78, 0.8)
		// The dome, in slices like an orange.
		let x: CGFloat = 264, y: CGFloat = 236, r: CGFloat = 134
		p.sprayed("M\(x - 9) 74V46H\(x + 9)V74Z", lit, soft, blue); p.sprayed("M\(x - 13) 48C\(x - 12) 34 \(x - 3) 32 \(x) 14C\(x + 3) 32 \(x + 12) 34 \(x + 13) 48Z", lit, soft, blue)
		p.glowFill(box(x - 5, 54, 10, 14, 4), c.spark, reach: 16)
		p.sprayed("M\(x - 24) 108V74H\(x + 24)V108Z", lit, soft, blue); p.rect(x - 29, 70, 58, 7, lit, corner: 3.5)
		let ribs = 9
		for i in 0..<ribs {
			let a = sin((CGFloat(i) / CGFloat(ribs) - 0.5) * .pi) * r, b = sin((CGFloat(i + 1) / CGFloat(ribs) - 0.5) * .pi) * r
			func arc(_ w: CGFloat) -> [CGPoint] { (0...24).map { k in let t = CGFloat(k) / 24 * .pi / 2; return CGPoint(x: x + w * cos(t), y: y - r * sin(t)) } }
			p.sprayed(poly(arc(a) + arc(b).reversed()), lit, soft, blue, turn: 0.3)
		}
		p.sprayed(box(x - r - 12, y - 4, r * 2 + 24, 14, 5), lit, soft, blue); p.sprayed(box(x - r + 2, y + 10, r * 2 - 4, 90), soft, blue, blue)
		for i in 0..<11 { let at = x - r + 8 + CGFloat(i) * 24.2; p.sprayed(box(at, y + 12, 12, 88), lit, soft, blue) }
		// The needle, and its shadow down the hill.
		hill(470, 372, 210, 76, 0.9)
		p.clip(oval(470, 372, 210, 76)) { p.fill("M566 322L614 322L760 420H640Z", c.third, 0.75) }
		p.fill("M559 330L568 46L586 14V330Z", lit); p.sprayed("M586 14L604 46L614 330H586Z", soft, blue, c.ink.mixed(0.5, into: blue))
		p.clip("M559 330L568 46L586 14V330Z") { p.haze(566, 330, 130, soft, 0.9) }
		// The train, up for air.
		func arch(_ off: CGFloat, _ from: CGFloat, _ to: CGFloat) -> [CGPoint] { (0...30).map { k in let a = from + (to - from) * CGFloat(k) / 30; return CGPoint(x: 460 + (620 + off) * sin(a), y: 912 - (620 + off) * cos(a)) } }
		func band(_ low: CGFloat, _ high: CGFloat, _ from: CGFloat = -0.62, _ to: CGFloat = 0.62) -> CGPath { poly(arch(high, from, to) + arch(low, from, to).reversed()) }
		for i in 0..<16 { let t = CGFloat(i) / 15; let ink = t < 0.45 ? lit.mixed(Double(1 - t / 0.45), into: soft) : soft.mixed(Double(1 - (t - 0.45) / 0.55), into: blue); p.fill(band(0, 60 - CGFloat(i) * 3.7), ink) }
		p.fill(band(6, 10), c.second); p.fill(band(-6, 0), c.ink, 0.5)
		for i in 0..<15 {
			let a = -0.60 + CGFloat(i) * 0.082
			if i % 5 == 2 { p.fill(band(8, 48, a, a + 0.026), lit); p.line(band(8, 48, a, a + 0.026), blue, 2.4); p.line(band(8, 48, a + 0.03, a + 0.056), blue, 2.4); p.glowFill(band(24, 42, a + 0.006, a + 0.02), c.spark, reach: 6); continue }
			let pane = band(23, 43, a, a + 0.058)
			p.fill(pane, blue); p.fill(band(33, 43, a, a + 0.058), c.ink, 0.45); p.glowFill(pane, c.spark, reach: 8)
		}
		// The hills it goes back into.
		for (x, y, r) in [(-6, 262, 44), (44, 276, 34), (846, 250, 48), (792, 270, 36)] as [(CGFloat, CGFloat, CGFloat)] { tree(x, y, r) }
		hill(20, 476, 330, 196); hill(880, 484, 330, 204); hill(450, 560, 420, 170)
		for (x, y, r) in [(250, 372, 22), (282, 384, 17), (640, 384, 21), (612, 396, 15)] as [(CGFloat, CGFloat, CGFloat)] { tree(x, y, r) }
		guard night else { return }
		// The week everybody comes for.
		p.line("M876 34C800 30 740 52 676 36C650 30 632 40 612 58M770 40C752 66 744 92 716 112M700 40C690 24 672 16 652 8", c.ink, 9)
		p.line("M876 34C800 30 740 52 676 36C650 30 632 40 612 58M770 40C752 66 744 92 716 112M700 40C690 24 672 16 652 8", c.line, 3.4)
		for (i, (x, y, s)) in ([(828, 34, 1.2), (782, 58, 1), (742, 34, 1.15), (736, 92, 1), (694, 52, 0.95), (662, 26, 1.05), (622, 58, 0.8), (708, 122, 0.75), (846, 78, 0.85), (704, 12, 0.7)] as [(CGFloat, CGFloat, CGFloat)]).enumerated() {
			p.at(x, y, turn: CGFloat(i) * 41, scale: s) {
				for k in 0..<5 { p.at(0, 0, turn: CGFloat(k) * 72) { p.glowFill("M0 -3C-11 -8 -12 -20 -4 -25L0 -21L4 -25C12 -20 11 -8 0 -3Z", c.glow, reach: 5) } }
				p.disc(0, 0, 4, c.spark)
			}
		}
		for (x, y, turn) in [(600, 118, 20), (654, 160, 70), (530, 74, 130), (486, 150, 10), (760, 176, 95), (420, 60, 50), (812, 142, 160)] as [(CGFloat, CGFloat, CGFloat)] { p.at(x, y, turn: turn, scale: 0.7) { p.glowFill("M0 -3C-11 -8 -12 -20 -4 -25L0 -21L4 -25C12 -20 11 -8 0 -3Z", c.glow, reach: 5) } }
	}

	/// One sheet of paper folded a few hundred times. By day some of the folds are a key. By night they are something else.
	static let pleats = CardDesign("pleats", "Jawn", .transit, focus: (330, 185, 1.35), [
		CardColorway("Teal", ground: 0x12998f, shade: 0x0d8379, line: 0x4cc4b8, ink: 0x06403c, light: 0xfdfffb, main: 0x1cb0a5, second: 0x0a6e66, third: 0xef5a2e, glow: 0xffc65a, spark: 0x7dfff0),
		CardColorway("Rowhouse", ground: 0xb8503a, shade: 0x9f402c, line: 0xe08a70, ink: 0x451a12, light: 0xfff8ee, main: 0xcc6349, second: 0x863322, third: 0x1f8f86, glow: 0xffc65a, spark: 0xffa98a),
		CardColorway("Slate", ground: 0x3d4f78, shade: 0x334468, line: 0x7f93c0, ink: 0x141c30, light: 0xf6f8ff, main: 0x4d6190, second: 0x2a3857, third: 0xf5b52a, glow: 0xffc65a, spark: 0x8fd0ff)
	]) { p, c in
		p.paper(c.ground)
		let w: CGFloat = 28.6, h: CGFloat = 23.6, lean: CGFloat = 12
		func corner(_ i: Int, _ j: Int) -> CGPoint { CGPoint(x: CGFloat(i) * w + (j % 2 == 0 ? 0 : lean) - 20, y: CGFloat(j) * h - 4) }
		func key(_ q: CGPoint) -> Int {
			let across = q.x - 200.8, down = q.y - 184.8, bow = hypot(across, down)
			if bow < 112 { return bow < 46 ? 0 : 1 }
			if across > 0, across < 520, abs(down) < 24 { return 1 }
			if down > 20, down < 94, (across > 372 && across < 428) || (across > 458 && across < 520) { return 2 }
			return 0
		}
		func bell(_ q: CGPoint) -> Int {
			// How many folds wide it is, from the beam it hangs on down to the clapper.
			let rows = [13, 9, 5, 7, 9, 9, 9, 9, 9, 11, 11, 13, 15, 3], row = Int(((q.y + 4) / h).rounded(.down)) - 1
			guard rows.indices.contains(row), abs(q.x - 429.8) < CGFloat(rows[row]) * w / 2 else { return 0 }
			return row < 2 || row == rows.count - 1 ? 2 : 1
		}
		var plain: [Int: CGMutablePath] = [:]
		func add(_ kind: Int, _ path: CGPath) { if plain[kind] == nil { plain[kind] = CGMutablePath() }; plain[kind]!.addPath(path) }
		let raised = CGMutablePath(), up = CGMutablePath(), down = CGMutablePath()
		for i in 0..<32 {
			for j in 0..<24 {
				let tile = poly([corner(i, j), corner(i + 1, j), corner(i + 1, j + 1), corner(i, j + 1)])
				let a = corner(i, j), b = corner(i + 1, j + 1), middle = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
				let what = p.isDark ? bell(middle) : key(middle)
				add(what * 4 + (i % 2) * 2 + j % 2, tile)
				if what > 0 { raised.addPath(tile) }
			}
		}
		for i in 0...32 { (i % 2 == 0 ? up : down).addLines(between: (0...24).map { corner(i, $0) }) }
		let light = c.light, gold = c.glow.mixed(0.86, into: c.third)
		func tones(_ kind: Int) -> [CardInk] {
			switch (kind, p.isDark) {
			case (0, false): [c.main, c.ground, c.shade, c.second.mixed(0.6, into: c.shade)]
			case (0, true): [c.main.mixed(0.45, into: c.ground), c.ground, c.shade.mixed(0.7, into: c.ink), c.ink.mixed(0.45, into: c.ground)]
			case (1, false): [light, light.mixed(0.93, into: c.ground), light.mixed(0.86, into: c.ground), light.mixed(0.76, into: c.ground)]
			case (1, true): [gold, gold.mixed(0.86, into: c.ink), gold.mixed(0.72, into: c.ink), gold.mixed(0.6, into: c.ink)]
			case (_, false): [c.third, c.third.mixed(0.92, into: c.ink), c.third.mixed(0.86, into: c.ink), c.third.mixed(0.76, into: c.ink)]
			case (_, true): [c.third, c.third.mixed(0.86, into: c.ink), c.third.mixed(0.74, into: c.ink), c.third.mixed(0.62, into: c.ink)]
			}
		}
		func lay(_ kind: Int) { for k in 0..<4 { if let path = plain[kind * 4 + k] { let ink = tones(kind)[k]; p.fill(path, ink); p.line(path, ink, 0.8) } } }
		lay(0)
		if p.isDark { p.haze(428, 190, 250, c.glow, 0.32) }
		else { for step in [1, 0.66, 0.33] as [CGFloat] { p.at(7 * step, 12 * step) { p.fill(raised, c.ink, 0.17) } } }
		lay(1); lay(2)
		p.line(up, c.light, 1.5, p.isDark ? 0.14 : 0.42, round: false); p.line(down, c.ink, 1.7, p.isDark ? 0.6 : 0.3, round: false)
		guard p.isDark else { return }
		// The most famous crack in the country already runs along a fold.
		let crack = CGMutablePath()
		crack.addLines(between: (8...14).reversed().map { corner(18, $0) })
		p.line(crack, c.ink, 8); p.glowLine(crack, c.spark, 3.2)
	}
}
