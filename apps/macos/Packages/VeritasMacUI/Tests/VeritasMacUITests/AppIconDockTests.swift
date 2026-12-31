import AppKit
import Foundation
import Testing
import VeritasDesign
import VeritasKit
import VeritasTestSupport
@testable import VeritasMacUI

/// What the Dock is handed for what a person stored in Settings: the icon they
/// picked, the accent they chose, and the seasonal switches, read through
/// `AppIconDock.current` and drawn by `AppIconRenderer` the way `apply()` does.
@MainActor
@Suite(.serialized, .processGlobals)
struct AppIconDockTests {
	private static let pine = RGBA(0x0b4f4a)
	private static let paleYellow = RGBA(0xfff3a0)

	private static func dock(_ settings: [String: Any]) throws -> (AppIconDock, UserDefaults) {
		let defaults = try #require(UserDefaults(suiteName: TestDefaults.suite("app-icon-dock")))
		defaults.set(true, forKey: SeasonalLayer.snow.storageKey)
		for (key, value) in settings { defaults.set(value, forKey: key) }
		let dock = AppIconDock()
		dock.defaults = defaults
		return (dock, defaults)
	}

	private static let october: [String: Any] = [PretendDay.storageKey: PretendDay.halloween.rawValue]
	private static let december: [String: Any] = [PretendDay.storageKey: PretendDay.december.rawValue]

	@Test func aFreshInstallOutsideDecemberLeavesTheDockToMacOS() throws {
		let (dock, _) = try Self.dock(Self.october)
		#expect(dock.current == .system)
		#expect(AppIconRenderer.dockImage(for: dock.current) == nil, "nil hands the tile back to the bundle's own icon")
	}

	@Test func aPickedIconReachesTheDockInTheSystemsAppearance() throws {
		let (dock, defaults) = try Self.dock(Self.october)
		defaults.set(AppIconChoice.pixel.rawValue, forKey: AppIconChoice.storageKey)
		#expect(dock.current == .bundled(art: "pixel", isDark: dock.systemIsDark, snowCap: false))
		let image = try #require(AppIconRenderer.dockImage(for: dock.current), "the Dock gets a picture, not the bundle's icon")
		try Self.expectBitmap(image, pixels: AppIconArt.canvas)
	}

	@Test func inDecemberThePickedIconWearsTheSnowCapUntilAnyOfItsSwitchesIsOff() throws {
		let (dock, defaults) = try Self.dock(Self.december)
		defaults.set(AppIconChoice.quarter.rawValue, forKey: AppIconChoice.storageKey)
		#expect(dock.current == .bundled(art: "quarter", isDark: dock.systemIsDark, snowCap: true))

		defaults.set(false, forKey: AppIconChoice.snowCapKey)
		#expect(!dock.current.hasSnowCap, "the cap's own switch")
		defaults.removeObject(forKey: AppIconChoice.snowCapKey)

		defaults.set(false, forKey: SeasonalLayer.snow.storageKey)
		#expect(!dock.current.hasSnowCap, "no snow in the sidebar, no snow on the icon")
		defaults.set(true, forKey: SeasonalLayer.snow.storageKey)

		defaults.set(false, forKey: SeasonalSettings.enabledKey)
		#expect(!dock.current.hasSnowCap, "Seasonal touches off turns the cap off with the rest")
		defaults.set(true, forKey: SeasonalSettings.enabledKey)

		#expect(dock.current.hasSnowCap)
		#expect(dock.current == .bundled(art: "quarter", isDark: dock.systemIsDark, snowCap: true))
	}

	@Test func theStandardIconTakesTheDockOnlyWhileItWearsTheCap() throws {
		let (dock, defaults) = try Self.dock(Self.december)
		#expect(dock.current == .bundled(art: "standard", isDark: dock.systemIsDark, snowCap: true))
		#expect(AppIconRenderer.dockImage(for: dock.current) != nil)
		defaults.set(false, forKey: AppIconChoice.snowCapKey)
		#expect(dock.current == .system, "with the cap off, macOS keeps its own icon")
	}

	@Test func matchAccentFollowsTheAccentChosenInSettings() throws {
		defer { AccentSelection.shared.choice = .default }
		let (dock, defaults) = try Self.dock(Self.october)
		defaults.set(AppIconChoice.matchAccent.rawValue, forKey: AppIconChoice.storageKey)

		AccentSelection.shared.choice = .default
		#expect(dock.current == .system, "Amethyst is the standard icon")

		AccentSelection.shared.choice = .preset(.marigold)
		#expect(dock.current == .bundled(art: "accent-marigold", isDark: dock.systemIsDark, snowCap: false))
		#expect(AppIconRenderer.dockImage(for: dock.current) != nil)

		AccentSelection.shared.choice = .custom(Self.pine)
		#expect(dock.current == .accent(Self.pine, isDark: dock.systemIsDark, snowCap: false))
		#expect(AppIconRenderer.dockImage(for: dock.current) != nil)
	}

	@Test(arguments: [RGBA(0x0b4f4a), RGBA(0xfff3a0), RGBA(0xffffff), RGBA(0x000000)])
	func aCustomAccentIconIsPaintedInThatAccentWithACoinThatStandsOut(pick: RGBA) throws {
		// On GitHub's hosted Mac, a process's first full-size drawing comes back empty when its graphics driver fails to load.
		_ = try Self.pixels(try #require(AppIconRenderer.art(for: .accent(RGBA(0x336699), isDark: false, snowCap: false))))

		let palette = AccentChoice.custom(pick).palette
		let coin = AppIconArt.standardCoin
		let rim = (x: Int(coin.center.x), y: Int(coin.center.y - coin.radius * 0.93))
		let groundSpot = (x: 150, y: Int(coin.center.y))

		let light = try Self.pixels(try #require(AppIconRenderer.art(for: .accent(pick, isDark: false, snowCap: false))))
		let fill = palette.fill.light
		let ground = light(groundSpot.x, groundSpot.y)
		for (channel, value) in zip([fill.red, fill.green, fill.blue], ground) {
			let low = Int((channel * 255).rounded()), high = Int((min(channel * 1.11, 1) * 255).rounded())
			#expect((low - 3...high + 3).contains(value), "the light icon's ground is the accent's fill, \(fill.hexString), not \(ground)")
		}
		#expect(Contrast.ratio(Self.rgba(light(rim.x, rim.y)), Self.rgba(ground)) >= 3, "the coin reads on \(pick.hexString)'s light ground")

		let dark = try Self.pixels(try #require(AppIconRenderer.art(for: .accent(pick, isDark: true, snowCap: false))))
		let darkGround = dark(groundSpot.x, groundSpot.y)
		#expect(darkGround.allSatisfy { (0x0e - 3...0x20 + 3).contains($0) }, "the dark icon sits on graphite")
		#expect(Contrast.ratio(Self.rgba(dark(rim.x, rim.y)), Self.rgba(darkGround)) >= 3, "the coin reads on graphite for \(pick.hexString)")
	}

	@Test func aCustomAccentsArtIsDrawnOncePerColorAndAppearance() throws {
		let first = try #require(AppIconRenderer.art(for: .accent(Self.pine, isDark: false, snowCap: false)))
		let again = try #require(AppIconRenderer.art(for: .accent(Self.pine, isDark: false, snowCap: true)))
		#expect(first === again, "the cap is drawn over the art, so capped and bare share one drawing")

		let dark = try #require(AppIconRenderer.art(for: .accent(Self.pine, isDark: true, snowCap: false)))
		let other = try #require(AppIconRenderer.art(for: .accent(Self.paleYellow, isDark: false, snowCap: false)))
		#expect(first !== dark && first !== other)
		let ground = { (image: NSImage) in try Self.pixels(image)(150, 512) }
		#expect(try ground(first) != ground(dark), "a flip to dark never reuses the light drawing")
		#expect(try ground(first) != ground(other), "a new custom accent never reuses the last one's drawing")
	}

	@Test func settingsTilesAreSmallAndADraggedCustomColorKeepsOnlyItsLatestTile() throws {
		let tile = try #require(AppIconRenderer.tile(for: .bundled(art: "quarter", isDark: false, snowCap: false)))
		try Self.expectBitmap(tile, pixels: AppIconRenderer.tilePixels)
		#expect(AppIconRenderer.tile(for: .bundled(art: "quarter", isDark: false, snowCap: false)) === tile)

		let first = try #require(AppIconRenderer.tile(for: .accent(Self.pine, isDark: false, snowCap: false)))
		try Self.expectBitmap(first, pixels: AppIconRenderer.tilePixels)
		for step in 0..<40 { _ = AppIconRenderer.tile(for: .accent(RGBA(0x0b4f00 + UInt32(step)), isDark: false, snowCap: false)) }
		let dark = try #require(AppIconRenderer.tile(for: .accent(Self.pine, isDark: true, snowCap: false)))
		#expect(AppIconRenderer.tile(for: .accent(Self.pine, isDark: true, snowCap: false)) === dark, "the latest color is kept per appearance")
		#expect(AppIconRenderer.tile(for: .accent(Self.pine, isDark: false, snowCap: false)) !== first, "an earlier color of the drag was let go")
	}

	private static func rgba(_ pixel: [Int]) -> RGBA {
		RGBA(UInt32(pixel[0]) << 16 | UInt32(pixel[1]) << 8 | UInt32(pixel[2]))
	}

	/// One bitmap rep at 2x, so the Dock and Settings get the whole drawing on any screen.
	private static func expectBitmap(_ image: NSImage, pixels: CGFloat, sourceLocation: SourceLocation = #_sourceLocation) throws {
		#expect(image.representations.count == 1, sourceLocation: sourceLocation)
		let rep = try #require(image.representations.first as? NSBitmapImageRep, sourceLocation: sourceLocation)
		#expect(rep.pixelsWide == Int(pixels) && rep.pixelsHigh == Int(pixels), sourceLocation: sourceLocation)
		#expect(rep.size == NSSize(width: pixels / 2, height: pixels / 2), sourceLocation: sourceLocation)
	}

	private static func pixels(_ image: NSImage) throws -> (Int, Int) -> [Int] {
		let size = Int(AppIconArt.canvas)
		var rect = CGRect(x: 0, y: 0, width: size, height: size)
		let cgImage = try #require(image.cgImage(forProposedRect: &rect, context: nil, hints: nil))
		var buffer = [UInt8](repeating: 0, count: size * size * 4)
		let context = try #require(CGContext(data: &buffer, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
		context.draw(cgImage, in: rect)
		return { x, y in
			let index = (y * size + x) * 4
			return buffer[index..<index + 3].map(Int.init)
		}
	}
}
