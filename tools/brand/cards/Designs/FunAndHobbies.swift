import CoreGraphics

enum FunAndHobbiesCards {
	static let all = [movies, music, games, books, pets, travel, cycling, space]

	/// The back row of an old picture house. The picture on the screen is ours: a moon and a paper boat.
	static let movies = CardDesign("movies", "Movies", .funAndHobbies, focus: (428, 180, 1.25), [
		CardColorway("Red velvet", ground: 0x7d1f2c, shade: 0x6a1825, line: 0xd0685c, ink: 0x2a0f18, main: 0xb23240, second: 0xf3dfb4, third: 0xe3a94c, glow: 0xffe08a, spark: 0x7fe9ff),
		CardColorway("Emerald", ground: 0x1e5548, shade: 0x17463b, line: 0x6fb59b, ink: 0x0d231f, main: 0x2f7d68, second: 0xf5e6c3, third: 0xe6b655, glow: 0xfff08a, spark: 0xff9ad0),
		CardColorway("Midnight", ground: 0x26345f, shade: 0x1f2b52, line: 0x7d92cf, ink: 0x111831, main: 0x3d5192, second: 0xf1e6cf, third: 0xe8b25a, glow: 0xffd98a, spark: 0x8affc8)
	]) { p, c in
		p.paper(c.ground)
		let screen = box(196, 44, 464, 268, 10)
		p.fill(screen, c.second)
		p.clip(screen) {
			if p.isDark { p.fill(screen, c.shade) }
			p.engrave(screen, c.third, gap: 8, angle: 0, 0.55, step: 10, weight: { q in 0.1 + max(0, (150 - q.y) / 130) * 0.5 })
			p.disc(500, 134, 62, p.isDark ? c.glow : c.light)
			p.glowFill(oval(500, 134, 62, 62), c.glow, reach: 26)
			p.engraveBall(500, 134, 62, c.third, gap: 6, 0.7)
			p.disc(482, 118, 9, c.third, 0.5); p.disc(518, 146, 13, c.third, 0.45); p.disc(490, 158, 6, c.third, 0.5)
			p.engrave(box(196, 226, 464, 90), c.main, gap: 11, angle: 0, step: 6, bend: { q in 5 * sin(q.x / 24 + q.y / 9) }, weight: { q in 0.35 + (q.y - 226) / 150 })
			p.at(344, 226, turn: -5) {
				p.fill("M-74 -2L74 -2L44 34L-44 34Z", c.ink)
				p.fill("M-34 -2L4 -72L36 -2Z", c.light)
				p.fill("M4 -72L36 -2H8Z", c.third)
				p.fill("M-74 -2L-44 34H44L20 -2Z", c.main)
				if p.isDark { p.glowLine("M-34 -2L4 -72L36 -2M-74 -2H74L44 34H-44Z", c.spark, 3) }
			}
			for s in [(248, 88, 7), (300, 120, 5), (396, 78, 6), (612, 96, 7), (586, 200, 5), (424, 150, 4)] as [(CGFloat, CGFloat, CGFloat)] {
				p.fill(star(s.0, s.1, s.2, points: 4, waist: 0.3), c.third)
				p.glowFill(star(s.0, s.1, s.2, points: 4, waist: 0.3), c.glow, reach: 6)
			}
		}
		p.line(screen, c.third, 7)
		p.line(box(186, 34, 484, 288, 16), c.third, 2.4)
		func curtain(_ shape: String, sway: CGFloat) {
			p.fill(shape, c.main)
			p.engrave(shape, c.ink, gap: 9, angle: 90, 0.75, step: 9, bend: { q in sway * pow(q.y / 420, 2) * 60 }, weight: { q in
				let folds = sin((q.x - sway * pow(q.y / 420, 2) * 60) / 13.5)
				return 0.32 + 0.42 * folds
			})
		}
		curtain("M-10 -10H214C214 90 196 190 130 236C160 300 168 400 164 560H-10Z", sway: 0.7)
		curtain("M866 -10H642C642 90 660 190 726 236C696 300 688 400 692 560H866Z", sway: -0.7)
		for x in [128, 728] as [CGFloat] {
			p.rect(x - 34, 224, 68, 20, c.third, corner: 10)
			p.line("M\(x - 26) 234H\(x + 26)", c.ink, 2, 0.6, dash: [4, 5])
			p.line("M\(x) 244V284", c.third, 5)
			p.fill("M\(x - 11) 282H\(x + 11)L\(x + 15) 318H\(x - 15)Z", c.third)
		}
		let swags = CGMutablePath(), hem = CGMutablePath()
		for i in 0..<6 {
			let x = CGFloat(i) * 142.7
			swags.addPath("M\(x) -10H\(x + 142.7)V22C\(x + 120) 66 \(x + 22) 66 \(x) 22Z".cardPath)
			hem.addPath("M\(x) 22C\(x + 22) 66 \(x + 120) 66 \(x + 142.7) 22".cardPath)
		}
		p.fill(swags, c.main)
		p.engrave(swags, c.ink, gap: 7, angle: 0, 0.7, step: 6, bend: { q in 26 * pow(abs(sin(.pi * q.x / 142.7)), 0.8) - 14 }, weight: { q in 0.2 + 0.4 * abs(cos(.pi * q.x / 142.7)) })
		p.line(hem, c.third, 5)
		func row(_ y: CGFloat, _ xs: [CGFloat], _ r: CGFloat, _ ink: CardInk, _ hats: [Int: String]) {
			for (i, x) in xs.enumerated() {
				p.disc(x, y, r, ink)
				p.fill("M\(x - r * 1.9) \(y + r * 3.4)C\(x - r * 1.9) \(y + r * 1.4) \(x - r) \(y + r * 1.2) \(x) \(y + r * 1.2)S\(x + r * 1.9) \(y + r * 1.4) \(x + r * 1.9) \(y + r * 3.4)Z", ink)
				switch hats[i] {
				case "bun": p.disc(x, y - r * 1.15, r * 0.42, ink)
				case "ears": p.fill("M\(x - r) \(y - r * 0.2)L\(x - r * 0.95) \(y - r * 1.5)L\(x - r * 0.1) \(y - r * 0.9)ZM\(x + r) \(y - r * 0.2)L\(x + r * 0.95) \(y - r * 1.5)L\(x + r * 0.1) \(y - r * 0.9)Z", ink)
				case "hat": p.fill("M\(x - r * 1.5) \(y - r * 0.5)Q\(x) \(y - r * 0.95) \(x + r * 1.5) \(y - r * 0.5)L\(x + r * 0.9) \(y - r * 0.75)L\(x + r * 0.75) \(y - r * 1.6)H\(x - r * 0.75)L\(x - r * 0.9) \(y - r * 0.75)Z", ink)
				default: break
				}
			}
		}
		row(330, [226, 304, 382, 470, 548, 630], 25, c.shade, [1: "bun", 4: "hat"])
		row(382, [180, 268, 352, 436, 520, 604, 690], 31, c.ink, [2: "ears", 5: "bun"])
		p.rect(0, 462, 856, 100, c.ink)
	}

	/// A record on a sunburst. Its grooves are the engraving.
	static let music = CardDesign("music", "Music", .funAndHobbies, focus: (330, 200, 1.4), [
		CardColorway("Tangerine", ground: 0xf3b74a, shade: 0xe9a432, line: 0xc47a1a, ink: 0x26201f, main: 0xe25b35, second: 0x3d7f86, third: 0xf6dfa6, glow: 0xff8a4d, spark: 0x5df0ff),
		CardColorway("Teal", ground: 0x5fb3ab, shade: 0x4ea39b, line: 0x2c766f, ink: 0x1b2730, main: 0xf0c24a, second: 0xd65a4a, third: 0xf3ecd2, glow: 0x7dffc0, spark: 0xffd84d),
		CardColorway("Rosewood", ground: 0xe8b8b0, shade: 0xdca39b, line: 0xb0675f, ink: 0x2b1a20, main: 0x8c2f45, second: 0x4c6a8c, third: 0xf7e6da, glow: 0xff7fb0, spark: 0xaaff66)
	]) { p, c in
		p.paper(c.ground, lamp: 0.4)
		p.rays(330, 200, count: 32, c.shade, turn: 3)
		p.engrave(box(0, 0, 856, 540), c.line, gap: 9, angle: 0, 0.35, step: 14, weight: { q in max(0, hypot(q.x - 330, q.y - 200) - 330) / 900 })
		p.fade(0.28) { p.disc(342, 222, 184, c.ink) }
		p.disc(330, 200, 184, c.ink)
		let grooves = CGMutablePath()
		var r: CGFloat = 78
		while r < 178 {
			if abs(r - 112) > 3, abs(r - 146) > 3 { grooves.addEllipse(in: CGRect(x: 330 - r, y: 200 - r, width: r * 2, height: r * 2)) }
			r += 4.2
		}
		p.line(grooves, c.third, 0.9, 0.42)
		for (turn, share) in [(-52, 1), (128, 0.8)] as [(CGFloat, CGFloat)] {
			p.at(330, 200, turn: turn) {
				let sheen = "M74 -13L178 -34A181 181 0 0 1 178 34L74 13Z"
				p.engrave(sheen, c.third, gap: 4.2, angle: 90, 0.85 * share, step: 5, bend: { q in q.y * q.y / (2 * max(q.x, 60)) }, weight: { q in 0.75 - abs(q.y) / 40 })
			}
		}
		for (radius, ink) in [(112, c.glow), (146, c.spark), (170, c.glow)] as [(CGFloat, CardInk)] {
			p.glowLine(oval(330, 200, radius, radius), ink, 2.4)
		}
		p.disc(330, 200, 66, c.main)
		p.rosette(330, 200, radius: 52, swing: 8, petals: 24, turns: 3, c.third, 1.5, 0.9)
		p.fill("M264 200A66 66 0 0 0 396 200Z", c.second)
		p.line("M264 200H396", c.third, 3)
		p.ring(330, 200, 30, c.third, 2.4)
		p.line("M292 224H368M300 236H360M310 248H350", c.third, 3)
		p.disc(330, 200, 8, c.third)
		p.disc(330, 200, 4, c.ink)
		p.fade(0.25) { p.line("M676 118C676 230 650 268 516 306", c.ink, 13) }
		p.disc(668, 96, 52, c.third)
		p.engraveBall(668, 96, 52, c.line, gap: 6, 0.8)
		p.ring(668, 96, 52, c.ink, 3)
		p.disc(668, 96, 30, c.ink)
		p.disc(668, 96, 18, c.third)
		p.line("M668 96C672 212 644 252 508 290", c.ink, 13)
		p.line("M668 96C672 212 644 252 508 290", c.third, 6.5)
		p.at(500, 292, turn: -17) {
			p.rect(-32, -14, 60, 28, c.ink, corner: 5)
			p.rect(-26, -8, 34, 5, c.main)
			p.line("M-30 12L-36 24", c.ink, 4)
		}
		p.line("M660 48L650 22", c.ink, 11)
		p.rect(632, 0, 34, 30, c.ink, corner: 5)
		for (i, y) in ([236, 286, 336] as [CGFloat]).enumerated() {
			p.disc(776, y, 17, c.ink)
			p.disc(776, y, 13, i == 1 ? c.main : c.third)
			p.glowFill(oval(776, y, 7, 7), i == 1 ? c.spark : c.glow, reach: 9)
		}
	}

	/// An arcade cabinet's panel. Three pixel prizes show up only in the dark.
	static let games = CardDesign("games", "Games", .funAndHobbies, focus: (250, 170, 1.6), [
		CardColorway("Blue sky", ground: 0x2c6e8f, shade: 0x25607e, line: 0x7dbdd3, ink: 0x152a3a, main: 0xe04848, second: 0xf5c84b, third: 0xf0ead6, glow: 0xff5d8f, spark: 0x6dfff0),
		CardColorway("Sherbet", ground: 0xf2a65e, shade: 0xe89548, line: 0xb8622a, ink: 0x33202a, main: 0x2f8f8a, second: 0xf6e3b0, third: 0xd9486b, glow: 0x5dffd0, spark: 0xffe14d),
		CardColorway("Ink", ground: 0x3c3f4a, shade: 0x33353f, line: 0x9a9fae, ink: 0x17181e, main: 0xf0b63c, second: 0xe2604a, third: 0xe9e6dc, glow: 0xffd24d, spark: 0x7de0ff)
	]) { p, c in
		// Drawn on a grid of 107 by 68, like the machines it comes from.
		let u: CGFloat = 8, night = p.isDark
		p.paper(c.ground)
		let grass = CardInk(integerLiteral: 0x4f9a4a).mixed(night ? 0.45 : 0.8, into: c.shade), earth = c.main.mixed(0.55, into: c.ink)
		func hill(_ x: Int, _ base: CGFloat, _ tall: CGFloat, _ wide: CGFloat, _ slide: CGFloat) -> Int { Int((base - tall * abs(sin((CGFloat(x) + slide) / wide))).rounded()) }
		let sky = night ? [c.ink, c.ground, c.shade, c.ground] : [c.ground, c.line.mixed(0.3, into: c.ground), c.line.mixed(0.6, into: c.ground), c.line]
		p.grid(u) { x, y in
			// Bands of sky, dithered where they meet.
			let band = min(3, (y + ((x + y) % 2 == 0 && y % 9 > 5 ? 3 : 0)) / 9)
			if y < 42 {
				let near = hill(x, 36, 12, 13, 4), far = hill(x, 31, 17, 19, 30)
				if y >= near { return y == near ? c.third.mixed(0.5, into: c.shade) : (x + y) % 2 == 0 && y < near + 4 ? c.shade.mixed(0.6, into: c.third) : c.shade }
				if y >= far { return y < far + 4 && far < 21 ? c.third : c.shade.mixed(0.5, into: c.line) }
				return sky[band]
			}
			// Turf over earth, with stones in it, and a stream cut through.
			if x > 58 && x < 69 { return y < 44 ? nil : y == 44 ? c.light : (x + y * 2) % 7 < 2 && y % 3 == 0 ? c.light : c.line }
			let blade = (x * 7 + 3) % 5
			if y == 42 { return grass.mixed(0.7, into: c.light) }
			if y < 45 + (blade > 2 ? 1 : 0) + (blade == 4 ? 1 : 0) { return grass }
			let stone = (x + (y / 5 % 2) * 6) % 13
			return stone < 3 && y % 5 < 2 ? c.second.mixed(0.7, into: earth) : (x * 5 + y * 11) % 17 == 0 ? c.ink.mixed(0.4, into: earth) : earth
		}
		// Sun by day, moon by night.
		let ball = ["  xxxxxx  ", " xxxxxxxx ", "xxxxxxxxxx", "xxxxxxxxxx", "xxxxxxxxxx", "xxxxxxxxxx", "xxxxxxxxxx", "xxxxxxxxxx", " xxxxxxxx ", "  xxxxxx  "]
		p.pixels(ball, x: 88 * u, y: 5 * u, size: u, ["x": c.second])
		if night { p.haze(93 * u, 10 * u, 110, c.second, 0.35); p.pixels(["xx", "xx"], x: 90 * u, y: 8 * u, size: u, ["x": c.ink.mixed(0.3, into: c.second)]); p.pixels(["x", "x"], x: 95 * u, y: 11 * u, size: u, ["x": c.ink.mixed(0.3, into: c.second)]) }
		let cloud = ["    xxxx     ", "  xxxxxxx x  ", " xxxxxxxxxxx ", "xxxxxxxxxxxxx"]
		p.fade(night ? 0.25 : 1) { p.pixels(cloud, x: 36 * u, y: 4 * u, size: u, ["x": c.light]); p.pixels(cloud, x: 68 * u, y: 9 * u, size: u, ["x": c.light]) }
		if night { var dice = CardDice(3); for _ in 0..<22 { p.rect((dice.roll(0, 106)).rounded() * u, (dice.roll(0, 18)).rounded() * u, u * 0.75, u * 0.75, c.light, dice.roll(0.5, 1)) } }
		// The castle at the end of the level.
		let keep = ["  f          ", "  ff         ", "  fff        ", "  k          ", "k k k   k k k", "kkkkk   kkkkk", "ksksk k ksksk", "kssskkkkksssk", "kswskskskwssk", "kswsssssswssk", "kssssdddssssk", "ksssdddddsssk", "ksssdddddsssk", "ksssdddddsssk"]
		p.pixels(keep, x: 82 * u, y: 28 * u, size: u, ["k": c.ink, "s": c.third.mixed(0.8, into: c.line), "w": night ? c.second : c.ink, "d": c.ink, "f": c.main])
		if night { p.glowFill(joined([box(84 * u, 36 * u, u, 2 * u), box(91 * u, 36 * u, u, u), box(92 * u, 36 * u, u, u)]), c.second, reach: 12) }
		// A ledge, some gems, and a small knight who has seen the castle.
		let ledge = ["gggggggggggggggggggg", "ggegggeggeeggggeggge", " eeeeseeeeeeeeseeee ", "  eeeeeeseeeeeeee   ", "    eesee  eee      "]
		p.pixels(ledge, x: 20 * u, y: 21 * u, size: u, ["g": grass, "e": earth, "s": c.second.mixed(0.7, into: earth)])
		let gem = ["  k  ", " kyk ", "kywyk", "kyyyk", " kyk ", "  k  "]
		for (x, y) in [(22, 13), (28, 10), (34, 13), (61, 26)] as [(CGFloat, CGFloat)] {
			p.pixels(gem, x: x * u, y: y * u, size: u, ["k": c.ink, "y": c.spark.mixed(0.75, into: c.shade), "w": c.light])
			if night { p.haze((x + 2.5) * u, (y + 3) * u, 48, c.spark, 0.55) }
		}
		let knight = ["      rr      ", "     rrr      ", "    kkkkk     ", "   kssssskk   ", "   kskkkksk   ", "   kssssssk  w", "    kkkkkk  ww", " kk kssssk www", "kyyksssssskww ", "kyrksssssskw  ", "kyyk kssk kk  ", " kk  kkkk     ", "     k  k     ", "    kk  kk    "]
		p.pixels(knight, x: 42 * u, y: 28 * u, size: u, ["k": c.ink, "s": c.third, "r": c.main, "y": c.second, "w": c.light])
		let bush = ["  xxx   xx ", " xxxxx xxxx", "xxxxxxxxxxx"]
		for x in [6, 26, 70] as [CGFloat] { p.pixels(bush, x: x * u, y: 39 * u, size: u, ["x": grass.mixed(0.8, into: c.ink)]) }
		// Hearts along the top, where the score used to be.
		let heart = [" x x ", "xxxxx", "xxxxx", " xxx ", "  x  "]
		for k in 0..<3 { p.pixels(heart, x: (4 + CGFloat(k) * 7) * u, y: 4 * u, size: u, ["x": k == 2 ? c.shade : c.main]); if night, k < 2 { p.haze((6.5 + CGFloat(k) * 7) * u, 6.5 * u, 40, c.glow, 0.6) } }
	}

	/// A crowded shelf. Under the lamp the gilt lights up and a bookworm looks out.
	static let books = CardDesign("books", "Books", .funAndHobbies, focus: (300, 200, 1.5), [
		CardColorway("Library", ground: 0x2f4a45, shade: 0x27403b, line: 0x6d8f85, ink: 0x1a201f, main: 0xa03a34, second: 0xd9a24a, third: 0x3e6a8a, glow: 0xffd766, spark: 0x9dff6a),
		CardColorway("Morning", ground: 0xf0dcc0, shade: 0xe5cba6, line: 0xbd9762, ink: 0x33241c, main: 0x3f7470, second: 0xe0793f, third: 0xc9a94a, glow: 0xffb45c, spark: 0x86ff9a),
		CardColorway("Seaside", ground: 0xa9cddb, shade: 0x97bfd0, line: 0x5f93ab, ink: 0x1f2d3b, main: 0xdf6b57, second: 0xf3d58a, third: 0x2e5b84, glow: 0xffe27a, spark: 0xff9adf)
	]) { p, c in
		p.paper(c.ground)
		p.engrave(box(0, 0, 856, 380), c.line, gap: 14, angle: 90, 0.5, step: 16, bend: { 3 * sin($0.y / 40) }, weight: { q in 0.12 + 0.05 * sin(q.x / 9) })
		let dark = c.ink.mixed(0.35, into: c.main), pale = c.light
		let inks: [CardInk] = [c.main, c.third, c.second, pale, dark, c.third, c.main, c.second]
		func spine(_ w: CGFloat, _ h: CGFloat, _ ink: CardInk, _ style: Int) {
			let shape = box(0, -h, w, h, 5)
			p.fill(shape, ink)
			let gilt = ink == pale ? c.main : ink == c.second ? c.ink : c.second
			func band(_ y: CGFloat, _ t: CGFloat) {
				p.rect(0, -h + y, w, t, gilt)
				if p.isDark { p.glowLine("M3 \(-h + y + t / 2)H\(w - 3)", c.glow, max(t * 0.6, 2)) }
			}
			switch style % 5 {
			case 0:
				band(18, 5); band(28, 2.5); band(h - 34, 5); band(h - 24, 2.5)
				p.line(oval(w / 2, -h / 2, w * 0.26, w * 0.38), gilt, 3)
				p.fill(star(w / 2, -h / 2, w * 0.18, points: 4, waist: 0.35), gilt)
				p.glowFill(star(w / 2, -h / 2, w * 0.18, points: 4, waist: 0.35), c.glow, reach: 7)
			case 1:
				for k in 1..<5 { band(h * CGFloat(k) / 5, 4) }
			case 2:
				p.fill(box(w * 0.16, -h * 0.84, w * 0.68, h * 0.34, 3), gilt)
				p.line("M\(w * 0.3) \(-h * 0.76)H\(w * 0.7)M\(w * 0.3) \(-h * 0.7)H\(w * 0.7)M\(w * 0.38) \(-h * 0.64)H\(w * 0.62)", ink, 3)
				band(h - 30, 4)
			case 3:
				p.clip(shape) { p.lace(-4, -h * 0.5, length: w + 8, swing: h * 0.06, period: w * 0.8, strands: 3, gilt, 2.2) }
				band(24, 3); band(h - 28, 3)
			default:
				p.line("M\(w / 2) \(-h + 26)V-26", gilt, 3, dash: [2, 9])
				if p.isDark { p.glowLine("M\(w / 2) \(-h + 26)V-26", c.glow, 2.4, dash: [2, 9]) }
				band(14, 3); band(h - 17, 3)
			}
			p.engrave(shape, c.ink, gap: 5.5, angle: 90, 0.6, step: 10, weight: { q in pow(max(q.x, 0) / w, 2.2) * 0.95 + max(0, 0.16 - q.x / w) })
		}
		let shelf: CGFloat = 368
		let run: [(CGFloat, CGFloat, Int, Int)] = [(46, 268, 0, 1), (34, 300, 3, 4), (58, 244, 1, 0), (28, 276, 4, 1), (44, 312, 2, 2), (62, 258, 6, 3), (30, 286, 5, 4), (40, 232, 3, 1), (52, 296, 4, 0)]
		var x: CGFloat = 26
		for (w, h, tint, style) in run {
			p.at(x, shelf) { spine(w, h, inks[tint], style) }
			x += w + 2.5
		}
		if p.isDark {
			p.at(292, shelf - 258) {
				p.glowLine("M-8 0C-10 -22 10 -22 8 -38C7 -52 -14 -50 -14 -38", c.spark, 9)
				p.disc(-14, -38, 10, c.spark)
				p.ring(-19, -40, 6, c.ink, 2.2); p.ring(-7, -40, 6, c.ink, 2.2)
			}
		}
		p.at(x + 70, shelf, turn: -15) { spine(44, 274, inks[1], 2) }
		p.at(x + 128, shelf) {
			let stack: [(CGFloat, CGFloat, CGFloat, Int)] = [(190, 34, 0, 0), (168, 28, 10, 3), (176, 40, 2, 5)]
			var y: CGFloat = 0
			for (w, h, dx, tint) in stack {
				p.fill(box(dx, y - h, w, h, 5), inks[tint])
				p.rect(dx + 10, y - h + 6, w - 10, h - 12, c.light)
				p.engrave(box(dx + 10, y - h + 6, w - 10, h - 12), c.ink, gap: 4.4, angle: 0, 0.55, step: 20, weight: { _ in 0.28 })
				p.rect(dx, y - h, 12, h, inks[tint], corner: 4)
				y -= h + 1
			}
			let pot = "M40 \(y)H132L122 \(y - 58)H50Z"
			p.fill(pot, c.second)
			p.engrave(pot, c.ink, gap: 6, angle: 90, 0.6, step: 6, weight: { q in max(0, (q.x - 70) / 70) })
			for (turn, s) in [(-58, 0.8), (-30, 1), (-4, 1.2), (24, 1.05), (54, 0.82)] as [(CGFloat, CGFloat)] {
				p.at(86, y - 62, turn: turn, scale: s) {
					let leaf = "M0 0C-20 -34 -20 -76 0 -112C20 -76 20 -34 0 0Z"
					p.fill(leaf, c.line)
					p.engrave(leaf, c.ink, gap: 6, angle: -35, 0.7, step: 4, weight: { q in q.x > 0 ? 0.6 : 0.15 })
					p.line("M0 0V-104", c.ink, 2)
				}
			}
			p.rect(44, y - 70, 84, 15, c.second, corner: 4)
			p.line("M44 \(y - 55)H128", c.ink, 2, 0.6)
		}
		p.rect(0, shelf, 856, 26, c.second)
		p.engrave(box(0, shelf, 856, 26), c.ink, gap: 6, angle: 0, 0.55, step: 12, bend: { 3 * sin($0.x / 50) }, weight: { q in 0.2 + (q.y - shelf) / 40 })
		p.rect(0, shelf + 26, 856, 200, c.shade)
		p.engrave(box(0, shelf + 26, 856, 200), c.ink, gap: 8, angle: 0, 0.5, step: 20, weight: { q in max(0, 0.8 - (q.y - shelf - 26) / 60) })
	}

	/// A cat being good, for now. Its eyes and the wool light up.
	static let pets = CardDesign("pets", "Pets", .funAndHobbies, focus: (330, 200, 1.35), [
		CardColorway("Marmalade", ground: 0x8fc0b4, shade: 0x7fb3a6, line: 0x4c8a7c, ink: 0x2d1d18, main: 0xe58a3c, second: 0xf6d9ae, third: 0xc94f5a, glow: 0xb9ff5a, spark: 0xff7fb8),
		CardColorway("Midnight", ground: 0xf0c4a8, shade: 0xe7b393, line: 0xc58460, ink: 0x15131a, main: 0x34323f, second: 0x8d8a9c, third: 0x4a86a8, glow: 0xffe14d, spark: 0x6fe6ff),
		CardColorway("Snow", ground: 0x7d9fc4, shade: 0x6d90b7, line: 0x41658f, ink: 0x23262f, main: 0xf2ede2, second: 0xfffdf6, third: 0xe6a93e, glow: 0x6dffe0, spark: 0xffc44d)
	]) { p, c in
		p.paper(c.ground)
		p.raise(22) {
			for i in 0..<9 {
				let x = CGFloat(i) * 107
				p.rect(x, 0, 53.5, 350, c.shade)
				p.line("M\(x + 26.7) 0V350", c.line, 1.6, 0.6, dash: [2, 12])
			}
			p.rect(0, 326, 856, 250, c.shade)
			p.engrave(box(0, 326, 856, 250), c.line, gap: 9, angle: 0, 0.8, step: 12, bend: { 4 * sin($0.x / 80) }, weight: { q in 0.2 + (q.y - 326) / 260 })
			p.line("M0 326H856", c.line, 5)
			p.fade(0.28) { p.fill(oval(350, 366, 250, 22), c.ink) }
			let tail = "M560 330C640 340 704 330 706 286C708 254 668 250 664 280"
			p.line(tail, c.ink, 48); p.line(tail, c.main, 41)
			let body = "M150 366C112 366 104 320 124 276C150 214 214 176 300 170C420 160 520 176 566 244C596 290 602 366 560 366Z"
			p.fill(body, c.main)
			p.engrave(body, c.ink, gap: 8, angle: -62, 0.62, step: 6, weight: { q in max(0, (q.y - 250) / 150) * 0.7 + max(0, (q.x - 440) / 230) * 0.5 })
			p.line("M420 176C410 206 412 226 420 244M462 182C454 212 458 238 466 254M506 200C500 228 506 252 514 266", c.ink, 13, 0.72)
			p.fill("M176 366C168 336 196 322 226 334C248 344 250 366 246 366ZM330 366C324 336 352 322 382 334C404 344 406 366 402 366Z", c.second)
			p.line("M196 366V352M214 366V352M350 366V352M368 366V352", c.ink, 3.4, 0.7)
			// Asleep by day. After dark, wide awake with the wool.
			let head = "M158 104C156 74 160 46 170 34C190 40 210 54 224 68C254 58 296 58 326 68C340 54 360 40 380 34C390 46 394 74 392 104C408 132 410 168 394 196C374 232 326 248 275 248C224 248 176 232 156 196C140 168 142 132 158 104Z"
			p.fade(0.26) { p.at(6, 12) { p.fill(head, c.ink) } }
			p.fill(head, c.main)
			p.fill("M172 54C186 60 200 70 208 80C194 86 180 94 172 104C169 86 169 68 172 54ZM378 54C364 60 350 70 342 80C356 86 370 94 378 104C381 86 381 68 378 54Z", c.third.mixed(0.6, into: c.second))
			p.engrave(head, c.ink, gap: 7, angle: 90, 0.4, step: 6, weight: { q in max(0, hypot((q.x - 268) / 132, (q.y - 140) / 112) - 0.78) * 1.5 })
			p.fill("M275 66C270 84 272 98 275 104C278 98 280 84 275 66ZM250 70C248 82 250 92 254 98C257 90 256 80 250 70ZM300 70C302 82 300 92 296 98C293 90 294 80 300 70Z", c.ink, 0.72)
			p.fill("M275 242C238 242 218 226 222 206C226 190 252 184 275 192C298 184 324 190 328 206C332 226 312 242 275 242Z", c.second)
			for x in [198, 352] as [CGFloat] { p.fill(oval(x, 196, 19, 12), c.third, 0.42) }
			for (x, s) in [(216, 1), (334, -1)] as [(CGFloat, CGFloat)] {
				if p.isDark {
					p.disc(x, 160, 23, c.ink); p.glowLine(oval(x, 160, 23, 23), c.glow, 3)
					p.disc(x - 7, 151, 8, c.light); p.disc(x + 8, 168, 4, c.light)
				} else {
					p.line("M\(x - 22) 158C\(x - 14) 174 \(x + 14) 174 \(x + 22) 158", c.ink, 7)
					p.line("M\(x - s * 20) 163L\(x - s * 29) 168", c.ink, 5)
				}
			}
			p.fill("M264 194C268 190 282 190 286 194C286 200 280 205 275 206C270 205 264 200 264 194Z", c.third)
			p.line("M275 206C274 216 262 220 254 214M275 206C276 216 288 220 296 214", c.ink, 4.4)
			p.line("M178 206C160 204 142 206 124 212M180 218C162 220 146 226 132 236M372 206C390 204 408 206 426 212M370 218C388 220 404 226 418 236", p.isDark ? c.light : c.ink, 2.8, 0.85)
			p.fade(0.28) { p.fill(oval(716, 374, 78, 14), c.ink) }
			p.disc(710, 292, 80, c.third)
			p.clip(oval(710, 292, 80, 80)) {
				for (turn, lift) in [(-38, -34), (24, 0), (74, 26), (-8, 38)] as [(CGFloat, CGFloat)] {
					p.at(710, 292, turn: turn) {
						let threads = CGMutablePath()
						for k in 0..<7 {
							let y = lift + CGFloat(k) * 7 - 21
							threads.addPath("M-88 \(y)Q0 \(y - lift * 0.8 - 22) 88 \(y)".cardPath)
						}
						p.line(threads, c.third, 8)
						p.line(threads, c.ink, 2, 0.6)
						if p.isDark { p.line(threads, c.spark, 1.8, 0.9) }
					}
				}
			}
			p.engraveBall(710, 292, 80, c.ink, gap: 7, angle: 60, 0.5)
			let thread = "M644 338C600 392 540 356 500 380C450 408 420 378 400 366"
			p.line(thread, c.ink, 7, 0.35); p.line(thread, c.third, 4.6)
			p.glowLine(thread, c.spark, 3.6)
		}
	}

	/// A chart with a compass rose. The route and north light up.
	static let travel = CardDesign("travel", "Travel", .funAndHobbies, focus: (270, 194, 1.5), [
		CardColorway("Chart", ground: 0xbfd9dc, shade: 0xe9dfbf, line: 0x7ba9b3, ink: 0x243a4a, main: 0xc8503c, second: 0xc9b98a, third: 0x8aa06a, glow: 0xff6f5c, spark: 0xffe45c),
		CardColorway("Desert", ground: 0xf3dcb5, shade: 0xe3ae72, line: 0xcf9a5c, ink: 0x4a2a22, main: 0x2f7f86, second: 0xb8733f, third: 0xd48b4e, glow: 0x5df5ff, spark: 0xffb84d),
		CardColorway("Night chart", ground: 0x24456a, shade: 0x35607f, line: 0x5f8fb8, ink: 0x101f33, main: 0xf0b54a, second: 0x7fb0b8, third: 0x4a8a86, glow: 0xffd24d, spark: 0xff86c8)
	]) { p, c in
		p.paper(c.ground, lamp: 0.35)
		p.engrave(box(0, 0, 856, 540), c.line, gap: 12, angle: 0, 0.75, step: 8, bend: { 3.2 * sin($0.x / 17 + $0.y / 5) }, weight: { _ in 0.13 })
		func isle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ seed: CGFloat, stretch: CGFloat = 1.3) {
			func coast(_ k: CGFloat) -> CGPath {
				var place = CGAffineTransform(translationX: x, y: y).scaledBy(x: stretch, y: 1)
				let edge = polar(0, 0) { a in
					let bays = 0.13 * sin(3 * a + seed) + 0.09 * sin(5 * a + seed * 2.3)
					return k * r * (1 + bays + 0.05 * sin(9 * a + seed))
				}
				return edge.copy(using: &place)!
			}
			for k in [1.34, 1.22, 1.11] as [CGFloat] { p.line(coast(k), c.line, 2, 0.9) }
			p.fill(coast(1), c.shade)
			for k in [0.8, 0.62, 0.45, 0.29, 0.14] as [CGFloat] { p.line(coast(k), c.second, 2.4) }
			p.engrave(coast(1), c.second, gap: 6, angle: 45, 0.75, step: 5, weight: { q in max(0, ((q.x - x) / stretch + (q.y - y)) / r - 0.45) })
			p.line(coast(1), c.ink, 3.4)
		}
		isle(640, 116, 112, 1.2, stretch: 1.5)
		isle(784, 352, 82, 4, stretch: 1.2)
		isle(500, 344, 44, 2.6)
		isle(40, 420, 96, 0.4, stretch: 1.5)
		isle(44, 40, 50, 3.3)
		for tree in [(596, 96), (622, 120), (654, 92), (682, 128), (570, 128), (712, 104), (776, 340), (802, 366), (500, 340)] as [(CGFloat, CGFloat)] {
			p.line("M\(tree.0) \(tree.1 - 16)V\(tree.1 + 12)", c.ink, 3)
			p.fill("M\(tree.0) \(tree.1 - 22)L\(tree.0 + 11) \(tree.1 + 4)H\(tree.0 - 11)Z", c.third)
		}
		let route = "M96 336C160 392 330 398 424 352S560 236 620 196S716 150 742 176S752 260 782 300"
		p.line(route, c.main, 5.5, dash: [15, 12])
		p.glowLine(route, c.spark, 4.4, dash: [15, 12])
		p.at(782, 304) { p.line("M-13 -13L13 13M-13 13L13 -13", c.main, 7.5); p.glowLine("M-13 -13L13 13M-13 13L13 -13", c.glow, 5) }
		p.at(560, 254, turn: 6) {
			p.fill("M-27 0H27L17 15H-17Z", c.ink)
			let sails = "M-2 -4V-42C-20 -34 -24 -18 -22 -4ZM4 -4V-48C24 -36 28 -20 24 -4Z"
			p.fill(sails, c.light)
			p.line(sails, c.ink, 2.4)
		}
		let x: CGFloat = 270, y: CGFloat = 194
		p.disc(x, y, 158, c.shade)
		p.ring(x, y, 156, c.ink, 5)
		p.ring(x, y, 146, c.ink, 1.8)
		p.ring(x, y, 126, c.ink, 1.8)
		let ticks = CGMutablePath()
		for k in 0..<72 {
			let a = CGFloat(k) * 5 * .pi / 180, inner: CGFloat = k % 6 == 0 ? 126 : 136
			ticks.move(to: CGPoint(x: x + inner * cos(a), y: y + inner * sin(a)))
			ticks.addLine(to: CGPoint(x: x + 146 * cos(a), y: y + 146 * sin(a)))
		}
		p.line(ticks, c.ink, 2.4)
		p.rosette(x, y, radius: 90, swing: 34, petals: 16, turns: 3, c.second, 2)
		func point(_ turn: CGFloat, _ length: CGFloat, _ width: CGFloat, _ fill: CardInk) {
			p.at(x, y, turn: turn) {
				p.fill("M0 0L\(width) \(-width)L0 \(-length)Z", fill)
				let pale = "M0 0L\(-width) \(-width)L0 \(-length)Z"
				p.fill(pale, c.light)
				p.engrave(pale, c.ink, gap: 5, angle: 45, 0.7, step: 4, weight: { _ in 0.32 })
				p.line("M0 0L\(width) \(-width)L0 \(-length)L\(-width) \(-width)Z", c.ink, 2.6)
			}
		}
		for k in 0..<4 { point(45 + CGFloat(k) * 90, 92, 18, c.third) }
		for k in 1..<4 { point(CGFloat(k) * 90, 132, 22, c.ink) }
		point(0, 146, 24, c.main)
		if p.isDark { p.at(x, y) { p.glowLine("M0 -10L20 -26L0 -140L-20 -26Z", c.glow, 4) } }
		p.disc(x, y, 13, c.light); p.ring(x, y, 13, c.ink, 3); p.disc(x, y, 4, c.main)
	}

	/// A bicycle over the hills. Two big wheels carry the card; the spokes and the lamp glow.
	static let cycling = CardDesign("cycling", "Outdoors", .funAndHobbies, focus: (428, 210, 1.2), [
		CardColorway("Clay", ground: 0xf5dfbd, shade: 0xf0c890, line: 0xd9a066, ink: 0x2f2a33, main: 0xcf4f3a, second: 0x6d9a7c, third: 0x3f7466, glow: 0xffe066, spark: 0x7dfff0),
		CardColorway("Alpine", ground: 0xcfe5ee, shade: 0xaed2e2, line: 0x7fb0c6, ink: 0x1f2c3a, main: 0xf0a12f, second: 0x7fae86, third: 0x3f7a62, glow: 0xfff07a, spark: 0xff9a7d),
		CardColorway("Lavender", ground: 0xf6dcd4, shade: 0xedbfb8, line: 0xcf9390, ink: 0x2c2636, main: 0x2f7f8c, second: 0x9a92bf, third: 0x5f6a9c, glow: 0xffd97a, spark: 0x7df0ff)
	]) { p, c in
		p.paper(c.ground)
		p.disc(640, 120, 92, c.shade)
		p.engrave(box(0, 0, 856, 330), c.line, gap: 11, angle: 0, 0.8, step: 10, weight: { q in
			hypot(q.x - 640, q.y - 120) < 92 ? 0.42 : 0.1 + q.y / 1900
		})
		let far = land { q in 236 - 46 * sin(q / 128 + 0.7) - 14 * sin(q / 47) }
		p.fill(far, c.second)
		p.engrave(far, c.ink, gap: 8, angle: 62, 0.45, step: 9, weight: { q in 0.18 + 0.32 * sin(q.x / 60 + 1) })
		let near = land { q in 300 + 30 * sin(q / 170 + 2.4) }
		p.fill(near, c.third)
		p.engrave(near, c.ink, gap: 9, angle: 0, 0.5, step: 9, bend: { q in 26 * sin(q.x / 170 + 2.4) }, weight: { q in 0.15 + (q.y - 280) / 330 })
		for x in stride(from: CGFloat(30), to: 860, by: 118) {
			let y = 300 + 30 * sin(x / 170 + 2.4)
			p.fill("M\(x) \(y - 74)C\(x + 26) \(y - 40) \(x + 22) \(y + 4) \(x) \(y + 4)S\(x - 26) \(y - 40) \(x) \(y - 74)Z", c.third.mixed(0.6, into: c.ink))
		}
		p.line("M-10 372C200 352 560 384 866 360", c.shade, 18)
		p.line("M-10 372C200 352 560 384 866 360", c.ink, 2, 0.5, dash: [16, 12])
		func wheel(_ x: CGFloat, _ y: CGFloat) {
			let r: CGFloat = 88
			p.ring(x, y, r, c.ink, 10)
			p.ring(x, y, r - 9, c.light, 4)
			let spokes = CGMutablePath()
			for k in 0..<24 {
				let a = CGFloat(k) * 15 * .pi / 180, b = a + (k % 2 == 0 ? 0.55 : -0.55)
				spokes.move(to: CGPoint(x: x + 10 * cos(b), y: y + 10 * sin(b)))
				spokes.addLine(to: CGPoint(x: x + (r - 11) * cos(a), y: y + (r - 11) * sin(a)))
			}
			p.line(spokes, p.isDark ? c.spark : c.ink, 1.8, 0.9)
			p.disc(x, y, 11, c.ink); p.disc(x, y, 5, c.light)
		}
		wheel(290, 272); wheel(560, 272)
		let frame = "M290 272L352 150L508 150L406 276ZM406 276L338 122M508 150L498 122M508 150C516 200 536 240 560 272M290 272H406"
		p.line(frame, c.ink, 17); p.line(frame, c.main, 11)
		p.line("M352 158L490 158", c.light, 3, 0.8)
		p.fill("M306 108C330 102 356 104 376 112C364 124 340 128 326 124Z", c.ink)
		p.line("M498 122C500 104 514 100 530 102C548 104 552 124 540 134", c.ink, 9)
		p.ring(406, 276, 26, c.ink, 6); p.ring(406, 276, 17, c.light, 3, dash: [5, 5])
		p.line("M406 276L432 314M420 316H446M406 276L382 240M370 238H394", c.ink, 7)
		p.line("M400 252L290 266M400 300L290 280", c.ink, 3, dash: [4, 3])
		p.at(526, 168) {
			if p.isDark {
				p.fill("M0 -8L330 -64V74L0 8Z", c.glow, 0.1); p.fill("M0 -8L330 -34V46L0 8Z", c.glow, 0.14); p.fill("M0 -7L330 -14V26L0 7Z", c.glow, 0.16)
			}
			p.rect(-18, -10, 24, 20, c.ink, corner: 5)
			p.disc(4, 0, 9, c.light); p.glowFill(oval(4, 0, 9, 9), c.glow, reach: 18)
		}
	}

	/// A ringed planet and a small rocket. A bear shows up between the stars after dark.
	static let space = CardDesign("space", "Toys and kids", .funAndHobbies, focus: (330, 200, 1.35), [
		CardColorway("Lagoon", ground: 0x27566b, shade: 0x2f667d, line: 0x6fa8bb, ink: 0x122a38, main: 0xef8a4a, second: 0xf7d086, third: 0xd94f4f, glow: 0xffe14d, spark: 0x6dffe8),
		CardColorway("Mint", ground: 0xc6e6d4, shade: 0xaed9c1, line: 0x6fb092, ink: 0x23323a, main: 0xf4a6a0, second: 0xf9dfb0, third: 0x3f7fa3, glow: 0xff9ad8, spark: 0xffe76a),
		CardColorway("Mustard", ground: 0xf2ca62, shade: 0xe7b944, line: 0xb98a24, ink: 0x2c2430, main: 0x3d8a94, second: 0x9fd0c6, third: 0xd8533f, glow: 0x6dfff2, spark: 0xff8fb0)
	]) { p, c in
		p.paper(c.ground, lamp: 0.4)
		for r in stride(from: CGFloat(230), to: 720, by: 74) { p.ring(330, 200, r, c.shade, 26) }
		p.engrave(box(0, 0, 856, 540), c.line, gap: 10, angle: 0, 0.5, step: 14, bend: { q in 40 * exp(-pow(hypot(q.x - 330, q.y - 200) / 260, 2)) }, weight: { _ in 0.11 })
		var dice = CardDice(12)
		for i in 0..<34 {
			let x = dice.roll(20, 840), y = dice.roll(14, 388), r = dice.roll()
			guard hypot(x - 330, y - 200) > 190, hypot(x - 676, y - 150) > 84 else { continue }
			if i % 4 == 0 { p.fill(star(x, y, 9 + 6 * r, points: 4, waist: 0.24), c.second) } else { p.disc(x, y, 1.6 + 2 * r, c.second) }
		}
		func hoop(_ rx: CGFloat, _ ry: CGFloat) -> CGPath { oval(0, 0, rx, ry) }
		func rings(front: Bool) {
			p.at(330, 200, turn: -18) {
				p.clip(box(-400, front ? 0 : -140, 800, 140)) {
					p.line(hoop(262, 58), c.ink, 36); p.line(hoop(262, 58), c.second, 29); p.line(hoop(262, 58), c.third, 9)
					p.line(hoop(274, 64), c.ink, 2, 0.7)
					p.glowLine(hoop(274, 64), c.spark, 2.6)
					p.glowLine(hoop(248, 51), c.glow, 2.6)
				}
			}
		}
		rings(front: false)
		p.disc(330, 200, 142, c.main)
		p.clip(oval(330, 200, 142, 142)) {
			p.at(330, 200, turn: -18) {
				p.fill("M-160 -86Q0 -58 160 -86V-54Q0 -24 -160 -54Z", c.second)
				p.fill("M-160 20Q0 54 160 20V38Q0 74 -160 38Z", c.third)
				p.fill("M-160 78Q0 112 160 78V120Q0 150 -160 120Z", c.second)
				p.fill(oval(-46, 2, 26, 12), c.second)
			}
		}
		p.engrave(oval(330, 200, 142, 142), c.ink, gap: 7.5, angle: -18, 0.7, step: 6, bend: { q in 20 * (1 - pow((q.x - 330) / 142, 2)) }, weight: { q in
			max(0, hypot((q.x - 330) / 142 + 0.42, (q.y - 200) / 142 + 0.36) - 0.55) * 0.75
		})
		p.ring(330, 200, 142, c.ink, 3.6)
		rings(front: true)
		p.at(682, 146, turn: 32) {
			let flame = "M-15 62C-18 88 -8 104 0 128C8 104 18 88 15 62Z"
			p.fill(flame, c.second); p.glowFill(flame, c.glow, reach: 20)
			p.fill("M-26 22C-52 40 -54 66 -46 84L-18 60ZM26 22C52 40 54 66 46 84L18 60Z", c.third)
			p.engrave("M26 22C52 40 54 66 46 84L18 60Z", c.ink, gap: 5, angle: 60, 0.7, step: 4, weight: { _ in 0.45 })
			let hull = "M0 -92C32 -58 36 6 24 62H-24C-36 6 -32 -58 0 -92Z"
			p.fill(hull, c.light)
			p.clip(hull) { p.rect(-40, -100, 80, 46, c.third); p.rect(-40, 46, 80, 18, c.ink) }
			p.engrave(hull, c.ink, gap: 5, angle: 90, 0.6, step: 6, weight: { q in max(0, q.x / 32) * 0.85 })
			p.line(hull, c.ink, 3.4)
			p.disc(0, -14, 15, c.ink); p.disc(0, -14, 10, c.main); p.glowFill(oval(0, -14, 9, 9), c.spark, reach: 8)
		}
		p.disc(790, 330, 36, c.second); p.engraveBall(790, 330, 36, c.ink, gap: 5.5, 0.6); p.disc(780, 322, 7, c.ink, 0.25); p.disc(800, 338, 5, c.ink, 0.25)
		guard p.isDark else { return }
		p.at(-516, -204) {
			let outline: [(CGFloat, CGFloat)] = [(560, 262), (596, 250), (634, 256), (664, 280), (668, 322), (640, 350), (604, 348), (574, 322)]
			p.line(poly(outline.map { CGPoint(x: $0.0, y: $0.1) }), c.spark, 1.6, 0.55)
			p.line("M596 250L586 228L612 252M634 256L652 238L660 274M604 300L630 304M617 304V320", c.spark, 1.6, 0.55)
			let extra: [(CGFloat, CGFloat)] = [(586, 228), (652, 238), (604, 300), (630, 304), (617, 320)]
			for q in outline + extra { p.glowFill(oval(q.0, q.1, 3.6, 3.6), c.spark, reach: 6) }
		}
	}
}
