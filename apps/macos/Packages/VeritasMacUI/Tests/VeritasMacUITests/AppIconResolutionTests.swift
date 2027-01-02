import AppKit
import Foundation
import Testing
import VeritasDesign
import VeritasKit
import VeritasTestSupport
@testable import VeritasMacUI

/// Which icon the Dock shows, for every choice, in light and dark, for every
/// accent. Only Standard hands the tile back to macOS, so its glass and its clear and tinted forms stay.
struct AppIconResolutionTests {
	static let accents: [AccentChoice] = AccentChoice.samples

	@Test(arguments: [false, true])
	func standardHandsTheDockBackToMacOS(isDark: Bool) {
		for accent in Self.accents {
			#expect(AppIconImage.resolve(.standard, accent: accent, isDark: isDark) == .system)
		}
	}

	@Test(arguments: [false, true])
	func matchAccentOnAmethystIsTheStandardIcon(isDark: Bool) {
		#expect(AppIconImage.resolve(.matchAccent, accent: .default, isDark: isDark) == .system)
	}

	@Test(arguments: AccentPreset.allCases.filter { $0 != .amethyst })
	func matchAccentUsesEachPresetsOwnRender(preset: AccentPreset) {
		for isDark in [false, true] {
			let icon = AppIconImage.resolve(.matchAccent, accent: .preset(preset), isDark: isDark)
			#expect(icon == .bundled(art: "accent-\(preset.rawValue)", isDark: isDark))
			#expect(icon.resource == "accent-\(preset.rawValue)-\(isDark ? "dark" : "light")")
		}
	}

	@Test func aCustomAccentIsDrawnAtRuntimeInTheSystemsAppearance() {
		let pick = RGBA(0x0b4f4a)
		#expect(AppIconImage.resolve(.matchAccent, accent: .custom(pick), isDark: true) == .accent(pick, isDark: true))
		#expect(AppIconImage.resolve(.matchAccent, accent: .custom(pick), isDark: false).resource == nil)
	}

	@Test func everyFunIconIgnoresTheAccentAndFollowsTheAppearance() {
		let fun = AppIconChoice.allCases.filter { $0 != .standard && $0 != .matchAccent }
		#expect(fun.count == 24)
		for choice in fun {
			for accent in Self.accents {
				for isDark in [false, true] {
					#expect(AppIconImage.resolve(choice, accent: accent, isDark: isDark) == .bundled(art: choice.rawValue, isDark: isDark))
				}
			}
		}
	}

	@Test func everyBundledIconHasItsRenders() {
		var names: Set<String> = ["standard"]
		for choice in AppIconChoice.allCases where choice != .standard && choice != .matchAccent { names.insert(choice.rawValue) }
		for preset in AccentPreset.allCases where preset != .amethyst { names.insert("accent-\(preset.rawValue)") }
		for name in names {
			for form in ["light", "dark"] {
				#expect(Bundle.module.url(forResource: "\(name)-\(form)", withExtension: "heic", subdirectory: "AppIcons") != nil, "\(name)-\(form).heic is bundled")
			}
		}
	}

	@Test func theChoiceIsAnAppPreference() throws {
		let defaults = try #require(UserDefaults(suiteName: TestDefaults.suite("app-icon")))
		#expect(AppIconChoice.stored(defaults) == .standard, "Standard is the default")
		defaults.set("pixel", forKey: AppIconChoice.storageKey)
		#expect(AppIconChoice.stored(defaults) == .pixel)
		defaults.set("gone", forKey: AppIconChoice.storageKey)
		#expect(AppIconChoice.stored(defaults) == .standard, "an unknown icon falls back to Standard")
	}

	@Test(arguments: [false, true])
	func aStandardTileShowsItsRenderNotTheDocksIcon(isDark: Bool) {
		#expect(AppIconImage.tile(.standard, accent: .default, isDark: isDark) == .bundled(art: "standard", isDark: isDark))
		#expect(AppIconImage.tile(.ledger, accent: .default, isDark: isDark) == .bundled(art: "ledger", isDark: isDark))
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
}
