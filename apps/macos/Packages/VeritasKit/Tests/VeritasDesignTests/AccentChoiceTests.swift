import Foundation
import Observation
import Testing
import VeritasTestSupport
@testable import VeritasDesign

/// The whole-palette contrast matrix (design/system.md §7) for every accent a
/// person can end up with: the sixteen presets and custom picks run through the
/// derivation, in light and dark, with Increase Contrast's strong ink.
enum AccentMatrix {
	static func failures(_ palette: AccentPalette, named name: String) -> [String] {
		var failures: [String] = []
		func check(_ label: String, _ foreground: RGBA, _ background: RGBA, _ floor: Double) {
			let ratio = Contrast.ratio(foreground, background)
			if ratio < floor { failures.append("\(name) \(label): \(String(format: "%.2f", ratio)) < \(floor)") }
		}
		for dark in [false, true] {
			let mode = dark ? "dark" : "light"
			let ink = palette.ink.value(dark: dark)
			let strong = palette.inkStrong.value(dark: dark)
			let fill = palette.fill.value(dark: dark)
			for surface in ContrastSurfaces.all(dark: dark, soft: palette.soft.value(dark: dark)) {
				check("ink on \(surface.name), \(mode)", ink, surface.color, 4.5)
				check("ink-strong on \(surface.name), \(mode)", strong, surface.color, 7)
				check("ring on \(surface.name), \(mode)", ink, surface.color, 3)
			}
			check("on-fill on fill, \(mode)", AccentPalette.onFill.value(dark: dark), fill, 4.5)
			let wash = palette.wash.value(dark: dark)
			let washStrong = palette.washStrong.value(dark: dark)
			check("text-primary on wash, \(mode)", ColorToken.textPrimary.value(dark: dark), wash, 4.5)
			check("text-secondary on wash, \(mode)", ColorToken.textSecondary.value(dark: dark), wash, 4.5)
			check("ink on wash, \(mode)", ink, wash, 4.5)
			check("text-primary on wash-strong, \(mode)", ColorToken.textPrimary.value(dark: dark), washStrong, 4.5)
			check("text-secondary on wash-strong, \(mode)", ColorToken.textSecondary.value(dark: dark), washStrong, 4.5)
			check("ink on wash-strong (a pressed .ghost button), \(mode)", ink, washStrong, 4.5)
			for (surfaceName, token) in ContrastSurfaces.opaque {
				let field = token.value(dark: dark)
				let selection = Contrast.over(fill.with(alpha: 0.4), field)
				check("selected text on \(surfaceName), \(mode)", ColorToken.textPrimary.value(dark: dark), selection, 4.5)
			}
		}
		return failures
	}

	/// A repeatable stream of picks, so a failure names a color that can be tried again.
	struct Picks: RandomNumberGenerator {
		var state: UInt64
		mutating func next() -> UInt64 {
			state &+= 0x9e3779b97f4a7c15
			var z = state
			z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
			z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
			return z ^ (z >> 31)
		}
	}
}

struct AccentChoiceTests {
	@Test func theDefaultIsAmethystPinnedToTheTokenSheet() throws {
		#expect(AccentChoice.default == .preset(.amethyst))
		let palette = AccentPreset.amethyst.palette
		for slot in ToneSlot.allCases {
			let token = try #require(ColorToken.byName["accent-\(slot.rawValue)"])
			#expect(palette.slots[slot].light == token.light, "light accent-\(slot.rawValue)")
			#expect(palette.slots[slot].dark == token.dark, "dark accent-\(slot.rawValue)")
		}
		#expect(palette.soft == ColorToken.byName["accent-soft"])
	}

	/// The table in design/system.md §8 is the spec; Swift holds the same values.
	@Test func everyPresetMatchesTheDesignSystemTable() throws {
		let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../../../design/system.md").standardizedFileURL
		let text = try String(contentsOf: root, encoding: .utf8)
		var rows: [String: [UInt32]] = [:]
		for match in text.matches(of: /\|\s*\**([A-Za-zé ]+?)\**(?: \([^)]*\))?\s*\|\s*#([0-9a-f]{6})\s*\|\s*#([0-9a-f]{6})\s*\|\s*#([0-9a-f]{6})\s*\|\s*#([0-9a-f]{6})\s*\|/) {
			rows[String(match.1)] = [match.2, match.3, match.4, match.5].compactMap { UInt32($0, radix: 16) }
		}
		#expect(rows.count == AccentPreset.allCases.count)
		for preset in AccentPreset.allCases {
			let row = try #require(rows[preset.title], "\(preset.title) is in the table")
			let palette = preset.palette
			#expect([palette.ink.light, palette.ink.dark, palette.fill.light, palette.fill.dark].map(\.hex) == row, "\(preset.title)")
		}
	}

	@Test func everyPresetPassesTheWholeMatrix() {
		for preset in AccentPreset.allCases {
			let failures = AccentMatrix.failures(preset.palette, named: preset.title)
			#expect(failures.isEmpty, "\(failures.joined(separator: "\n"))")
		}
	}

	@Test func tenThousandCustomColorsPassTheWholeMatrix() {
		var picks = AccentMatrix.Picks(state: 20261220)
		var failures: [String] = []
		for _ in 0..<10_000 {
			let pick = RGBA(UInt32.random(in: 0...0xffffff, using: &picks))
			failures += AccentMatrix.failures(AccentDerivation.palette(for: pick), named: pick.hexString)
		}
		#expect(failures.isEmpty, "\(failures.prefix(20).joined(separator: "\n"))")
	}

	@Test func aCustomColorKeepsItsHue() {
		for pick in [RGBA(0xf7e27c), RGBA(0x2a9d8f), RGBA(0xe76f51), RGBA(0x264653)] {
			let palette = AccentDerivation.palette(for: pick)
			let seed = OKLCH(pick).degrees
			for derived in [palette.ink.light, palette.ink.dark, palette.fill.light, palette.fill.dark] {
				let gap = abs(OKLCH(derived).degrees - seed)
				#expect(min(gap, 360 - gap) < 6, "\(pick.hexString) → \(derived.hexString)")
			}
		}
	}

	@Test func aLightYellowGetsADarkerFillAndInkInLightMode() {
		let palette = AccentDerivation.palette(for: RGBA(0xfff3a0))
		#expect(Contrast.ratio(AccentPalette.onFill.light, palette.fill.light) >= 4.65)
		#expect(OKLCH(palette.ink.light).lightness < OKLCH(RGBA(0xfff3a0)).lightness)
	}

	@Test func aGreyPickIsNeutral() {
		let palette = AccentDerivation.palette(for: RGBA(0x7a7a7c))
		#expect(OKLCH(palette.ink.light).chroma < 0.01)
		#expect(OKLCH(palette.fill.dark).chroma < 0.01)
	}

	@Test func picksNearTheDangerAndWarningHuesGetANote() {
		#expect(AccentDerivation.caution(for: RGBA(0xd9442b)) == .nearDanger)
		#expect(AccentDerivation.caution(for: RGBA(0xe0b400)) == .nearWarning)
		#expect(AccentDerivation.caution(for: RGBA(0x2a6fdb)) == nil)
		#expect(AccentDerivation.caution(for: RGBA(0x8a7f7a)) == nil, "a near-grey is never close to a state color")
	}

	@Test func theChoiceIsKeptAsAnAppPreference() throws {
		let name = TestDefaults.suite("veritas-accent-test")
		let suite = try #require(UserDefaults(suiteName: name))
		defer { suite.removePersistentDomain(forName: name) }
		let selection = AccentSelection(defaults: suite)
		#expect(selection.choice == .default)
		selection.choice = .preset(.seaFoam)
		#expect(suite.string(forKey: AccentSelection.storageKey) == "seafoam")
		#expect(AccentSelection(defaults: suite).choice == .preset(.seaFoam), "the next launch reads it back")
		selection.choice = .custom(RGBA(0xfff3a0))
		#expect(suite.string(forKey: AccentSelection.storageKey) == "custom")
		#expect(suite.string(forKey: AccentSelection.customStorageKey) == "#fff3a0")
		#expect(AccentSelection(defaults: suite).choice == .custom(RGBA(0xfff3a0)))
		suite.set("indigo", forKey: AccentSelection.storageKey)
		#expect(AccentSelection(defaults: suite).choice == .preset(.amethyst), "the old default maps to Amethyst")
		suite.set("not-a-color", forKey: AccentSelection.storageKey)
		#expect(AccentSelection(defaults: suite).choice == .default, "an unknown value falls back to the default")
	}

	@Test func aPreviewRecolorsWithoutChangingTheChoice() throws {
		let name = TestDefaults.suite("veritas-accent-preview")
		let suite = try #require(UserDefaults(suiteName: name))
		defer { suite.removePersistentDomain(forName: name) }
		let selection = AccentSelection(defaults: suite)
		selection.preview = .preset(.marigold)
		#expect(selection.palette == AccentPreset.marigold.palette)
		#expect(selection.choice == .default)
		selection.preview = nil
		#expect(selection.palette == AccentPreset.amethyst.palette)
		#expect(suite.string(forKey: AccentSelection.storageKey) == nil, "hovering never saves")
	}

	@Test func aViewReadingThePaletteIsToldWhenTheChoiceChanges() throws {
		let name = TestDefaults.suite("veritas-accent-observe-test")
		let suite = try #require(UserDefaults(suiteName: name))
		defer { suite.removePersistentDomain(forName: name) }
		let selection = AccentSelection(defaults: suite)
		let changed = Changed()
		withObservationTracking { _ = selection.palette } onChange: { changed.fire() }
		selection.choice = .preset(.cobalt)
		#expect(changed.didFire)
	}

	@Test func increaseContrastDrawsTheStrongInk() {
		let palette = AccentPreset.cobalt.palette
		#expect(palette.ink.value(dark: true, increasedContrast: true) == palette.inkStrong.dark)
		#expect(palette.edge.value(dark: false, increasedContrast: true) == palette.ink.light)
		#expect(ToneSlots.danger.ink.value(dark: true, increasedContrast: true) == RGBA(0xffd2ce))
	}
}

private final class Changed: @unchecked Sendable {
	private let lock = NSLock()
	private var fired = false
	func fire() { lock.withLock { fired = true } }
	var didFire: Bool { lock.withLock { fired } }
}
