import SwiftUI

#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

public struct RGBA: Hashable, Sendable {
	public let red: Double
	public let green: Double
	public let blue: Double
	public let alpha: Double

	public init(_ hex: UInt32, alpha: Double = 1) {
		red = Double((hex >> 16) & 0xff) / 255
		green = Double((hex >> 8) & 0xff) / 255
		blue = Double(hex & 0xff) / 255
		self.alpha = alpha
	}

	private init(red: Double, green: Double, blue: Double, alpha: Double) {
		self.red = red
		self.green = green
		self.blue = blue
		self.alpha = alpha
	}

	public func with(alpha: Double) -> RGBA {
		RGBA(red: red, green: green, blue: blue, alpha: alpha)
	}
}

public struct ColorToken: Hashable, Sendable {
	public let light: RGBA
	public let dark: RGBA
	/// What Increase Contrast draws instead: a tone's `ink-strong` for its ink,
	/// its ink for its edge. `nil` keeps the same color.
	public let lightIncreased: RGBA?
	public let darkIncreased: RGBA?

	public init(light: RGBA, dark: RGBA) {
		self.light = light
		self.dark = dark
		lightIncreased = nil
		darkIncreased = nil
	}

	public init(light: RGBA, dark: RGBA, increasedContrast: ColorToken) {
		self.light = light
		self.dark = dark
		lightIncreased = increasedContrast.light
		darkIncreased = increasedContrast.dark
	}

	public func value(dark isDark: Bool, increasedContrast: Bool = false) -> RGBA {
		if increasedContrast {
			return (isDark ? darkIncreased : lightIncreased) ?? (isDark ? dark : light)
		}
		return isDark ? dark : light
	}
}

public extension Color {
	init(_ token: ColorToken) {
		#if canImport(AppKit)
		self.init(nsColor: token.nsColor)
		#elseif canImport(UIKit)
		self.init(uiColor: UIColor { traits in
			UIColor(traits.userInterfaceStyle == .dark ? token.dark : token.light)
		})
		#endif
	}
}

#if canImport(AppKit)
public extension ColorToken {
	/// For AppKit views, such as the register's table, that can't take a SwiftUI `Color`.
	var nsColor: NSColor {
		NSColor(name: nil) { appearance in
			let match = appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
			let isDark = match == .darkAqua || match == .accessibilityHighContrastDarkAqua
			let increased = match == .accessibilityHighContrastAqua || match == .accessibilityHighContrastDarkAqua
			return NSColor(value(dark: isDark, increasedContrast: increased))
		}
	}
}

extension NSColor {
	convenience init(_ rgba: RGBA) {
		self.init(srgbRed: rgba.red, green: rgba.green, blue: rgba.blue, alpha: rgba.alpha)
	}
}
#elseif canImport(UIKit)
extension UIColor {
	convenience init(_ rgba: RGBA) {
		self.init(red: rgba.red, green: rgba.green, blue: rgba.blue, alpha: rgba.alpha)
	}
}
#endif
