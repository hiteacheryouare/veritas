import AppKit
import Foundation
import Testing
import VeritasDesign
import VeritasKit
import VeritasTestSupport
@testable import VeritasMacUI

/// Which icon the Dock shows, for every choice, in light and dark, for every
/// accent, in and out of December. Only Standard with no snow cap hands the
/// tile back to macOS, so its glass and its clear and tinted forms stay.
struct AppIconResolutionTests {
	static let accents: [AccentChoice] = AccentChoice.samples

	@Test(arguments: [false, true])
	func standardHandsTheDockBackToMacOSUnlessItWearsTheSnowCap(isDark: Bool) {
		for accent in Self.accents {
			#expect(AppIconImage.resolve(.standard, accent: accent, isDark: isDark, snowCap: false) == .system)
			#expect(AppIconImage.resolve(.standard, accent: accent, isDark: isDark, snowCap: true) == .bundled(art: "standard", isDark: isDark, snowCap: true))
		}
	}

	@Test(arguments: [false, true])
	func matchAccentOnAmethystIsTheStandardIcon(isDark: Bool) {
		for snowCap in [false, true] {
			#expect(AppIconImage.resolve(.matchAccent, accent: .default, isDark: isDark, snowCap: snowCap) == AppIconImage.resolve(.standard, accent: .default, isDark: isDark, snowCap: snowCap))
		}
	}

	@Test(arguments: AccentPreset.allCases.filter { $0 != .amethyst })
	func matchAccentUsesEachPresetsOwnRender(preset: AccentPreset) {
		for isDark in [false, true] {
			let icon = AppIconImage.resolve(.matchAccent, accent: .preset(preset), isDark: isDark, snowCap: false)
			#expect(icon == .bundled(art: "accent-\(preset.rawValue)", isDark: isDark, snowCap: false))
			#expect(icon.resource == "accent-\(preset.rawValue)-\(isDark ? "dark" : "light")")
		}
	}

	@Test func aCustomAccentIsDrawnAtRuntimeInTheSystemsAppearance() {
		let pick = RGBA(0x0b4f4a)
		#expect(AppIconImage.resolve(.matchAccent, accent: .custom(pick), isDark: true, snowCap: true) == .accent(pick, isDark: true, snowCap: true))
		#expect(AppIconImage.resolve(.matchAccent, accent: .custom(pick), isDark: false, snowCap: false).resource == nil)
	}

	@Test func everyFunIconIgnoresTheAccentAndFollowsTheAppearance() {
		let fun = AppIconChoice.allCases.filter { $0 != .standard && $0 != .matchAccent }
		#expect(fun.count == 24)
		for choice in fun {
			for accent in Self.accents {
				for isDark in [false, true] {
					for snowCap in [false, true] {
						let icon = AppIconImage.resolve(choice, accent: accent, isDark: isDark, snowCap: snowCap)
						#expect(icon == .bundled(art: choice.rawValue, isDark: isDark, snowCap: snowCap))
						#expect(icon.hasSnowCap == snowCap)
					}
				}
			}
		}
	}

	@Test func everyBundledIconHasItsRendersAndItsCoin() throws {
		var names: Set<String> = ["standard"]
		for choice in AppIconChoice.allCases where choice != .standard && choice != .matchAccent { names.insert(choice.rawValue) }
		for preset in AccentPreset.allCases where preset != .amethyst { names.insert("accent-\(preset.rawValue)") }
		for name in names {
			for form in ["light", "dark"] {
				#expect(Bundle.module.url(forResource: "\(name)-\(form)", withExtension: "heic", subdirectory: "AppIcons") != nil, "\(name)-\(form).heic is bundled")
			}
			let coin = try #require(AppIconArtwork.coins[name], "\(name) says where its coin is")
			#expect(coin.radius > 100 && coin.radius < AppIconArt.canvas / 2)
			#expect(coin.center.x > coin.radius * 0.5 && coin.center.y - coin.radius > 0, "\(name)'s cap has room above the coin")
		}
	}

	@Test func theSnowCapComesWithSnowAndItsOwnToggle() {
		let december = SeasonalState(layers: [.snow], budgetAge: nil)
		#expect(december.capsAppIcon(toggle: true))
		#expect(!december.capsAppIcon(toggle: false))
		#expect(!SeasonalState(layers: [.halloween], budgetAge: nil).capsAppIcon(toggle: true))
		#expect(!SeasonalState.none.capsAppIcon(toggle: true))
	}

	@Test func theChoiceAndTheCapToggleAreAppPreferences() throws {
		let defaults = try #require(UserDefaults(suiteName: TestDefaults.suite("app-icon")))
		#expect(AppIconChoice.stored(defaults) == .standard, "Standard is the default")
		#expect(AppIconChoice.snowCapIsOn(defaults), "the cap is on unless turned off")
		defaults.set("pixel", forKey: AppIconChoice.storageKey)
		defaults.set(false, forKey: AppIconChoice.snowCapKey)
		#expect(AppIconChoice.stored(defaults) == .pixel)
		#expect(!AppIconChoice.snowCapIsOn(defaults))
		defaults.set("gone", forKey: AppIconChoice.storageKey)
		#expect(AppIconChoice.stored(defaults) == .standard, "an unknown icon falls back to Standard")
	}

	@Test(arguments: [false, true])
	func aStandardTileShowsItsRenderNotTheDocksIcon(isDark: Bool) {
		#expect(AppIconImage.tile(.standard, accent: .default, isDark: isDark) == .bundled(art: "standard", isDark: isDark, snowCap: false))
		#expect(AppIconImage.tile(.ledger, accent: .default, isDark: isDark) == .bundled(art: "ledger", isDark: isDark, snowCap: false))
	}

	@Test func everyChoiceIsInExactlyOneCategory() {
		let shown = AppIconCategory.allCases.flatMap(\.icons)
		#expect(Set(shown) == Set(AppIconChoice.allCases))
		#expect(shown.count == AppIconChoice.allCases.count)
		#expect(shown.first == .standard, "Standard is always the first tile")
		#expect(AppIconCategory.allCases.allSatisfy { $0.icons.count >= 2 })
	}

	/// A person's pick is stored under these names, so renaming one would reset it.
	@Test func theIconsShippedBeforeTheBankNotesKeepTheirNames() {
		let shipped = ["standard", "match-accent", "ledger", "night-deposit", "envelope", "pixel", "receipt", "copper", "nickel", "dime", "quarter", "half-dollar", "golden-dollar"]
		#expect(shipped.allSatisfy { AppIconChoice(rawValue: $0) != nil })
	}

	@Test func arrowsRunThroughEveryIconAndCrossHeadings() {
		func from(_ icon: AppIconChoice, _ direction: AppIconCategory.Direction) -> AppIconChoice { AppIconCategory.neighbor(of: icon, toward: direction, columns: 8) }
		#expect(from(.matchAccent, .right) == .ledger && from(.ledger, .left) == .matchAccent)
		#expect(from(.standard, .left) == .standard && from(.australian50, .right) == .australian50)
		#expect(from(.pixel, .up) == .matchAccent, "the nearest tile when the row above is shorter")
		#expect(from(.goldenDollar, .down) == .euroRivers && from(.dollar1, .down) == .franc50, "eight across, so the ninth note starts the second row")
		#expect(from(.standard, .up) == .standard && from(.rupee500, .down) == .rupee500)
		#expect(from(.dime, .first) == .standard && from(.dime, .last) == .australian50)
	}

	@Test func theNextEuroSaysItIsNotANoteYetAndOnlyBankNotesSayWhatTheyAreBasedOn() {
		for choice in AppIconChoice.allCases {
			let isNote = AppIconCategory.bankNotes.icons.contains(choice)
			#expect((AppIconWords.basis(choice) != nil) == isNote, "\(choice)")
		}
	}

	@MainActor
	@Test(arguments: [false, true])
	func theSnowCapRestsOnEachIconsCoinAndLeavesTheCoinBe(isDark: Bool) throws {
		let scale = AppIconArt.body / AppIconArt.canvas
		let inset = (AppIconArt.canvas - AppIconArt.body) / 2
		for choice in AppIconChoice.allCases where choice != .matchAccent {
			let capped = AppIconImage.resolve(choice, accent: .default, isDark: isDark, snowCap: true)
			let bare = AppIconImage.bundled(art: choice.rawValue, isDark: isDark, snowCap: false)
			let coin = try #require(capped.coin)
			let withCap = try Self.pixels(try #require(AppIconRenderer.dockImage(for: capped)))
			let without = try Self.pixels(try #require(AppIconRenderer.dockImage(for: bare)))
			let x = Int(inset + coin.center.x * scale)
			let crown = Int(inset + (coin.center.y - coin.radius * 1.08) * scale)
			let face = Int(inset + (coin.center.y - coin.radius * 0.55) * scale)
			#expect(withCap(x, crown).allSatisfy { $0 > 225 }, "\(choice) wears snow on its crown in \(isDark ? "dark" : "light")")
			#expect(zip(withCap(x, face), without(x, face)).allSatisfy { abs($0 - $1) <= 6 }, "\(choice)'s coin face is untouched")
		}
	}

	@MainActor
	@Test(arguments: [false, true])
	func theSnowCapRestsOnTheCoinOfEveryAccentIcon(isDark: Bool) throws {
		let scale = AppIconArt.body / AppIconArt.canvas
		let inset = (AppIconArt.canvas - AppIconArt.body) / 2
		for accent in Self.accents where accent != .default {
			let capped = AppIconImage.resolve(.matchAccent, accent: accent, isDark: isDark, snowCap: true)
			let bare = AppIconImage.resolve(.matchAccent, accent: accent, isDark: isDark, snowCap: false)
			let coin = try #require(capped.coin)
			let withCap = try Self.pixels(try #require(AppIconRenderer.dockImage(for: capped)))
			let without = try Self.pixels(try #require(AppIconRenderer.dockImage(for: bare)))
			let x = Int(inset + coin.center.x * scale)
			let crown = Int(inset + (coin.center.y - coin.radius * 1.08) * scale)
			let face = Int(inset + (coin.center.y - coin.radius * 0.55) * scale)
			#expect(withCap(x, crown).allSatisfy { $0 > 225 }, "\(accent)'s icon wears snow on its crown in \(isDark ? "dark" : "light")")
			#expect(zip(withCap(x, face), without(x, face)).allSatisfy { abs($0 - $1) <= 6 }, "\(accent)'s coin face is untouched")
		}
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
