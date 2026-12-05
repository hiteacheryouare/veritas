import Foundation

/// A tag's chip color as Actual stores it: `#RRGGBB`, or none for the theme default.
public enum TagColor {
	/// Actual's swatches (`DEFAULT_COLOR_SET`), in its order, so imported tag colors match.
	public static let swatches = [
		"#690CB0", "#D32F2F", "#C2185B", "#7B1FA2", "#512DA8", "#303F9F", "#1976D2", "#0288D1", "#0097A7", "#00796B",
		"#388E3C", "#689F38", "#AFB42B", "#FBC02D", "#FFA000", "#F57C00", "#E64A19", "#5D4037", "#616161", "#455A64",
		"#FF6666", "#FF99FF", "#C39DDF", "#6666FF", "#B2FFFF", "#99CB99", "#FFFF7F", "#FFAB66", "#D4B89C", "#BFBFBF",
		"#FFAEAE", "#FFCCFF", "#E4D4FF", "#B0B0FF", "#D8FFFF", "#CFE5CF", "#FFFFB2", "#FFD5B3", "#E4D3C3", "#DADADA"
	]

	/// What a typed hex color means: Actual's `parseHexColor`, six digits with or without the `#`.
	public static func parse(_ typed: String) -> String? {
		let trimmed = typed.trimmingCharacters(in: .whitespaces)
		let digits = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
		guard digits.count == 6, digits.allSatisfy(\.isHexDigit) else { return nil }
		return "#" + digits.uppercased()
	}

	/// Actual draws a custom-colored chip's label black or white, whichever the
	/// W3C brightness formula says contrasts with the background.
	public static func prefersDarkText(on hex: String) -> Bool {
		guard let (red, green, blue) = components(hex) else { return false }
		return (red * 299 + green * 587 + blue * 114) / 1000 >= 125
	}

	public static func components(_ hex: String) -> (red: Double, green: Double, blue: Double)? {
		guard hex.count == 7, hex.hasPrefix("#"), let value = Int(hex.dropFirst(), radix: 16) else { return nil }
		return (Double((value >> 16) & 0xFF), Double((value >> 8) & 0xFF), Double(value & 0xFF))
	}
}
