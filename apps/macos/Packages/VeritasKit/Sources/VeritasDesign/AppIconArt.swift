import SwiftUI

/// App icon art drawn at runtime: the Dock tile's frame around a bundled
/// render, the December snow cap, and the accent icon for a custom color,
/// which has no Icon Composer render. All of it works on a 1024 px canvas.
public enum AppIconArt {
	public static let canvas: CGFloat = 1024
	/// macOS draws an icon's body 824 px wide, 100 px in from the canvas edge.
	public static let body: CGFloat = 824
	/// Where the Standard icon's coin sits in an edge-to-edge render.
	public static let standardCoin = (center: CGPoint(x: 512, y: 512), radius: CGFloat(310))

	/// Icon Composer's dark ground, measured from its Standard render.
	public static let darkGround = (top: RGBA(0x202020), bottom: RGBA(0x0e0e0e))
}

/// An edge-to-edge icon render framed the way the Dock frames a bundled icon,
/// with the snow cap resting on its coin when `cap` is set. A pixel-art icon
/// passes its `pixelCell` so the cap is stepped on the sprite's own grid. On a
/// light icon the cap takes the snow's edge, so it still shows on white.
public struct DockIconArt: View {
	let art: Image
	let cap: (center: CGPoint, radius: CGFloat)?
	let pixelCell: CGFloat?
	let isDark: Bool

	public init(art: Image, cap: (center: CGPoint, radius: CGFloat)?, pixelCell: CGFloat? = nil, isDark: Bool = false) {
		self.art = art
		self.cap = cap
		self.pixelCell = pixelCell
		self.isDark = isDark
	}

	public var body: some View {
		ZStack {
			art.resizable().interpolation(.high)
			if let cap, let pixelCell {
				PixelSnowCap(center: cap.center, radius: cap.radius, cell: pixelCell)
					.fill(Color(rgba: ColorToken.seasonalSnow.light))
					.shadow(color: Color(rgba: RGBA(0x000000, alpha: 0.35)), radius: 0, y: pixelCell / 2)
			} else if let cap {
				IconSnowCap(center: cap.center, radius: cap.radius)
					.fill(Color(rgba: ColorToken.seasonalSnow.light))
					.shadow(color: Color(rgba: RGBA(0x000000, alpha: 0.4)), radius: 5, y: 8)
				IconSnowCap(center: cap.center, radius: cap.radius)
					.stroke(Color(rgba: isDark ? ColorToken.seasonalSnowEdge.dark : ColorToken.seasonalSnowEdge.light), lineWidth: 4)
			}
		}
		.frame(width: AppIconArt.canvas, height: AppIconArt.canvas)
		.scaleEffect(AppIconArt.body / AppIconArt.canvas)
		.shadow(color: Color(rgba: RGBA(0x000000, alpha: 0.3)), radius: 12, y: 10)
		.frame(width: AppIconArt.canvas, height: AppIconArt.canvas)
	}
}

/// Snow on a pixel-art coin, in whole cells: two deep over the crown, one at
/// the shoulders, stopping short of the rim. The coin is the cells whose
/// centers fall within `radius` plus a fifth of a cell, as the sprite is cut.
public struct PixelSnowCap: Shape {
	public let center: CGPoint
	public let radius: CGFloat
	public let cell: CGFloat

	public init(center: CGPoint, radius: CGFloat, cell: CGFloat) {
		self.center = center
		self.radius = radius
		self.cell = cell
	}

	public func path(in rect: CGRect) -> Path {
		let cut = radius / cell + 0.2
		var path = Path()
		for column in -6..<6 {
			let middle = Double(column) + 0.5
			let topRow = (-(cut * cut - middle * middle).squareRoot() - 0.5).rounded(.up)
			let depth: CGFloat = abs(middle) < 4 ? 2 : 1
			let top = center.y + topRow * cell
			path.addRect(CGRect(x: center.x + CGFloat(column) * cell, y: top - depth * cell, width: cell, height: depth * cell))
		}
		return path
	}
}

/// Snow lying on the top of an icon's coin, thickest at the crown.
public struct IconSnowCap: Shape {
	public let center: CGPoint
	public let radius: CGFloat

	public init(center: CGPoint, radius: CGFloat) {
		self.center = center
		self.radius = radius
	}

	public func path(in rect: CGRect) -> Path {
		let from = Double.pi * 1.13, to = Double.pi * 1.87
		let inner = radius * (1 - 4 / 312), depth = min(radius * 52 / 312, max(0, center.y - radius - 40))
		let steps = 30
		var path = Path()
		for step in 0...steps {
			let angle = from + (to - from) * Double(step) / Double(steps)
			let point = CGPoint(x: center.x + cos(angle) * inner, y: center.y + sin(angle) * inner)
			if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
		}
		for step in stride(from: steps, through: 0, by: -1) {
			let share = Double(step) / Double(steps)
			let angle = from + (to - from) * share
			let reach = radius + depth * pow(sin(.pi * share), 0.7) * (1 + 0.15 * sin(share * 19 + 1))
			path.addLine(to: CGPoint(x: center.x + cos(angle) * reach, y: center.y + sin(angle) * reach))
		}
		path.closeSubpath()
		return path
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
