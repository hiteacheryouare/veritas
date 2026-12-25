import Foundation

/// A color in OKLCH: perceptual lightness 0–1, chroma, and hue in radians.
/// The math matches `tools/brand/palette.py`, which derived the brand shades.
public struct OKLCH: Hashable, Sendable {
	public var lightness: Double
	public var chroma: Double
	public var hue: Double

	public init(lightness: Double, chroma: Double, hue: Double) {
		self.lightness = lightness
		self.chroma = chroma
		self.hue = hue
	}

	public init(_ color: RGBA) {
		let r = Self.linear(color.red), g = Self.linear(color.green), b = Self.linear(color.blue)
		let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
		let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
		let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
		let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
		let bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
		lightness = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
		chroma = hypot(a, bb)
		hue = atan2(bb, a)
	}

	/// The hue in degrees, 0 to 360.
	public var degrees: Double {
		let value = hue * 180 / .pi
		return value < 0 ? value + 360 : value
	}

	/// The nearest sRGB color, giving up only as much chroma as the gamut needs.
	public var rgba: RGBA {
		var reduced = chroma
		while reduced > 0, !Self.inGamut(Self.linearRGB(lightness, reduced, hue)) {
			reduced -= 0.001
		}
		let rgb = Self.linearRGB(lightness, max(reduced, 0), hue).map { Self.gamma(min(max($0, 0), 1)) }
		let hex = rgb.map { UInt32(min(max(($0 * 255).rounded(), 0), 255)) }
		return RGBA(hex[0] << 16 | hex[1] << 8 | hex[2])
	}

	private static func linearRGB(_ lightness: Double, _ chroma: Double, _ hue: Double) -> [Double] {
		let a = chroma * cos(hue), b = chroma * sin(hue)
		let l = pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3)
		let m = pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3)
		let s = pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3)
		return [
			4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
			-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
			-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
		]
	}

	private static func inGamut(_ rgb: [Double]) -> Bool {
		rgb.allSatisfy { $0 >= -1e-6 && $0 <= 1 + 1e-6 }
	}

	private static func linear(_ c: Double) -> Double {
		c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
	}

	private static func gamma(_ c: Double) -> Double {
		c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055
	}
}

public extension RGBA {
	/// This color mixed into `ground` at `amount`, rounded to a hex value.
	func mixed(into ground: RGBA, _ amount: Double) -> RGBA {
		Contrast.over(with(alpha: amount), ground)
	}

	/// Every channel raised by `amount`, the way a glass capsule lifts its tint, rounded to a hex value.
	func lifted(by amount: Double) -> RGBA {
		RGBA([red, green, blue].map { UInt32((min($0 + amount, 1) * 255).rounded()) }.reduce(0) { $0 << 8 | $1 }, alpha: alpha)
	}

	var hex: UInt32 {
		[red, green, blue].map { UInt32(($0 * 255).rounded()) }.reduce(0) { $0 << 8 | $1 }
	}

	var hexString: String {
		String(format: "#%06x", hex)
	}

	init?(hexString: String) {
		let digits = hexString.hasPrefix("#") ? hexString.dropFirst() : Substring(hexString)
		guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
		self.init(value)
	}
}
