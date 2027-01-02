import SwiftUI

/// App icon art drawn at runtime: the Dock tile's frame around a bundled
/// render, and the accent icon for a custom color, which has no Icon Composer render. All of it works on a 1024 px canvas.
public enum AppIconArt {
	public static let canvas: CGFloat = 1024
	/// macOS draws an icon's body 824 px wide, 100 px in from the canvas edge.
	public static let body: CGFloat = 824
	/// Where the Standard icon's coin sits in an edge-to-edge render.
	public static let standardCoin = (center: CGPoint(x: 512, y: 512), radius: CGFloat(310))

	/// Icon Composer's dark ground, measured from its Standard render.
	public static let darkGround = (top: RGBA(0x202020), bottom: RGBA(0x0e0e0e))
}

/// An edge-to-edge icon render framed the way the Dock frames a bundled icon.
public struct DockIconArt: View {
	let art: Image

	public init(art: Image) {
		self.art = art
	}

	public var body: some View {
		art.resizable().interpolation(.high)
			.frame(width: AppIconArt.canvas, height: AppIconArt.canvas)
			.scaleEffect(AppIconArt.body / AppIconArt.canvas)
			.shadow(color: Color(rgba: RGBA(0x000000, alpha: 0.3)), radius: 12, y: 10)
			.frame(width: AppIconArt.canvas, height: AppIconArt.canvas)
	}
}

/// The accent icon for a custom color, edge to edge like an Icon Composer
/// render: the Standard recipe (the accent's fill under a light coin, or the
/// accent's dark ink on graphite) with a drawn stand-in for the glass.
public struct AccentIconArt: View {
	let palette: AccentPalette
	let isDark: Bool

	public init(palette: AccentPalette, isDark: Bool) {
		self.palette = palette
		self.isDark = isDark
	}

	private let white = RGBA(0xffffff)

	private var ground: (top: RGBA, bottom: RGBA) {
		if isDark { return AppIconArt.darkGround }
		let fill = palette.fill.light
		return (fill.scaled(by: 1.11), fill)
	}

	private var glyph: (top: RGBA, bottom: RGBA) {
		if isDark {
			let ink = palette.ink.dark
			return (ink, ink.scaled(by: 0.8))
		}
		return (white, palette.fill.light.mixed(into: white, 0.22))
	}

	public var body: some View {
		let canvas = AppIconArt.canvas
		let coin = AppIconArt.standardCoin
		let coinBox = CGRect(x: coin.center.x - coin.radius, y: coin.center.y - coin.radius, width: 2 * coin.radius, height: 2 * coin.radius)
		let mark = BrandPath.fullCoin.fitted(BrandArtwork.coinViewBox, in: coinBox)
		let shape = RoundedRectangle(cornerRadius: canvas * 0.225, style: .continuous)
		ZStack {
			LinearGradient(colors: [Color(rgba: ground.top), Color(rgba: ground.bottom)], startPoint: .top, endPoint: .bottom)
			mark.fill(LinearGradient(colors: [Color(rgba: glyph.top), Color(rgba: glyph.bottom)], startPoint: UnitPoint(x: 0.5, y: coinBox.minY / canvas), endPoint: UnitPoint(x: 0.5, y: coinBox.maxY / canvas)))
				.shadow(color: Color(rgba: RGBA(0x000000, alpha: isDark ? 0.4 : 0.25)), radius: 16, y: 12)
		}
		.frame(width: canvas, height: canvas)
		.clipShape(shape)
		.overlay {
			shape.strokeBorder(Color(rgba: RGBA(0x000000, alpha: isDark ? 0.7 : 0.05)), lineWidth: 6)
		}
	}
}

private extension RGBA {
	func scaled(by factor: Double) -> RGBA {
		RGBA([red, green, blue].map { UInt32((min($0 * factor, 1) * 255).rounded()) }.reduce(0) { $0 << 8 | $1 }, alpha: alpha)
	}
}

extension Color {
	init(rgba: RGBA) {
		self.init(.sRGB, red: rgba.red, green: rgba.green, blue: rgba.blue, opacity: rgba.alpha)
	}
}
