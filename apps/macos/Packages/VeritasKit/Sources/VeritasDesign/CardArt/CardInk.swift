import Foundation

/// An sRGB color. Card art picks its own colors, the way the bank note icons do:
/// they are the picture's, never the app's, so none of them is a design token.
public struct CardInk: Hashable, Sendable, ExpressibleByIntegerLiteral {
	public let red: Double, green: Double, blue: Double

	public init(red: Double, green: Double, blue: Double) {
		self.red = min(max(red, 0), 1)
		self.green = min(max(green, 0), 1)
		self.blue = min(max(blue, 0), 1)
	}

	public init(integerLiteral hex: UInt32) {
		self.init(red: Double(hex >> 16 & 0xff) / 255, green: Double(hex >> 8 & 0xff) / 255, blue: Double(hex & 0xff) / 255)
	}

	public var hex: String {
		String(format: "#%02x%02x%02x", Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()))
	}

	public var luminance: Double {
		func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
		return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
	}

	public func contrast(with other: CardInk) -> Double {
		let (a, b) = (luminance, other.luminance)
		return (max(a, b) + 0.05) / (min(a, b) + 0.05)
	}

	/// Lightness 0 to 1, chroma and hue in degrees. VeritasDesign has its own OKLCH; use that one in the app.
	public var oklch: (l: Double, c: Double, h: Double) {
		func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
		let r = linear(red), g = linear(green), b = linear(blue)
		let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
		let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
		let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
		let lightness = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
		let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
		let bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
		let hue = atan2(bb, a) * 180 / .pi
		return (lightness, hypot(a, bb), hue < 0 ? hue + 360 : hue)
	}

	public init(l: Double, c: Double, h: Double) {
		func attempt(_ c: Double) -> [Double] {
			let a = c * cos(h * .pi / 180), b = c * sin(h * .pi / 180)
			let ll = pow(l + 0.3963377774 * a + 0.2158037573 * b, 3)
			let mm = pow(l - 0.1055613458 * a - 0.0638541728 * b, 3)
			let ss = pow(l - 0.0894841775 * a - 1.2914855480 * b, 3)
			func gamma(_ v: Double) -> Double { v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055 }
			let red = 4.0767416621 * ll - 3.3077115913 * mm + 0.2309699292 * ss
			let green = -1.2684380046 * ll + 2.6097574011 * mm - 0.3413193965 * ss
			let blue = -0.0041960863 * ll - 0.7034186147 * mm + 1.7076147010 * ss
			return [gamma(red), gamma(green), gamma(blue)]
		}
		var chroma = c
		var rgb = attempt(chroma)
		while chroma > 0.001, rgb.contains(where: { $0 < -0.0005 || $0 > 1.0005 }) {
			chroma -= 0.004
			rgb = attempt(max(chroma, 0))
		}
		self.init(red: rgb[0], green: rgb[1], blue: rgb[2])
	}

	/// This color at `share`, the other for the rest.
	public func mixed(_ share: Double, into other: CardInk) -> CardInk {
		CardInk(red: other.red + (red - other.red) * share, green: other.green + (green - other.green) * share, blue: other.blue + (blue - other.blue) * share)
	}
}

/// The colors one design comes in, named for their job in the picture.
public struct CardColorway: Sendable {
	public let name: String
	public let ground: CardInk, shade: CardInk, line: CardInk, ink: CardInk, light: CardInk
	public let main: CardInk, second: CardInk, third: CardInk
	/// What lights up under the lamp.
	public let glow: CardInk, spark: CardInk

	public init(_ name: String, ground: CardInk, shade: CardInk, line: CardInk, ink: CardInk, light: CardInk = 0xfbf6e8, main: CardInk, second: CardInk, third: CardInk, glow: CardInk = 0xd8ff5a, spark: CardInk = 0xff9a3d) {
		self.name = name
		self.ground = ground
		self.shade = shade
		self.line = line
		self.ink = ink
		self.light = light
		self.main = main
		self.second = second
		self.third = third
		self.glow = glow
		self.spark = spark
	}
}

/// A colorway in one appearance. The dark one is worked out from the light one,
/// so a new colorway is ten values and never twenty.
public struct CardTints: Sendable {
	public let isDark: Bool
	public let ground: CardInk, shade: CardInk, line: CardInk, ink: CardInk, light: CardInk
	public let main: CardInk, second: CardInk, third: CardInk
	public let glow: CardInk, spark: CardInk
	/// The strip along the bottom that the name and the figure sit on.
	public let strip: CardInk, stripText: CardInk, stripSecondary: CardInk

	public init(_ way: CardColorway, isDark: Bool) {
		self.isDark = isDark
		glow = way.glow
		spark = way.spark
		let tone = way.ground.oklch
		let hue = tone.c < 0.012 ? 285 : tone.h
		guard isDark else {
			ground = way.ground
			shade = way.shade
			line = way.line
			ink = way.ink
			light = way.light
			main = way.main
			second = way.second
			third = way.third
			strip = CardInk(l: 0.972, c: 0.012, h: hue)
			stripText = CardInk(l: 0.24, c: 0.02, h: hue)
			stripSecondary = CardInk(l: 0.44, c: 0.025, h: hue)
			return
		}
		/// A lamp pulls every hue toward blue-violet.
		func pull(_ color: CardInk, _ share: Double, _ l: (Double) -> Double, _ c: (Double) -> Double) -> CardInk {
			let from = color.oklch
			guard from.c > 0.015 else { return CardInk(l: l(from.l), c: c(0.03), h: 285) }
			var turn = (285 - from.h).truncatingRemainder(dividingBy: 360)
			if turn > 180 { turn -= 360 }
			if turn < -180 { turn += 360 }
			return CardInk(l: l(from.l), c: c(from.c), h: from.h + turn * share)
		}
		/// Straw and peach stop at plum. A smaller pull would leave them blood red.
		func paper(_ color: CardInk) -> Double { (10...118).contains(color.oklch.h) ? 0.78 : 0.4 }
		ground = pull(way.ground, paper(way.ground), { 0.215 + 0.09 * $0 }, { min(0.105, 0.05 + 0.5 * $0) })
		shade = pull(way.shade, paper(way.shade) - 0.04, { 0.27 + 0.1 * $0 }, { min(0.12, 0.06 + 0.5 * $0) })
		line = pull(way.line, 0.3, { 0.52 + 0.16 * $0 }, { min(0.13, max($0, 0.075)) })
		ink = pull(way.ink, 0.7, { _ in 0.155 }, { _ in 0.045 })
		light = pull(way.light, 0.6, { 0.86 * $0 }, { max(0.03, $0) })
		main = pull(way.main, 0.2, { 0.3 + 0.36 * $0 }, { $0 * 0.82 })
		second = pull(way.second, 0.2, { 0.3 + 0.36 * $0 }, { $0 * 0.82 })
		third = pull(way.third, 0.2, { 0.3 + 0.36 * $0 }, { $0 * 0.82 })
		strip = pull(way.ground, paper(way.ground), { _ in 0.225 }, { min(0.05, 0.025 + 0.3 * $0) })
		stripText = CardInk(l: 0.95, c: 0.012, h: 285)
		stripSecondary = CardInk(l: 0.78, c: 0.025, h: 285)
	}
}
