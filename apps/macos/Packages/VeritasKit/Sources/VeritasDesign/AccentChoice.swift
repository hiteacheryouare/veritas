import Foundation
import Observation
import os

/// The sixteen named accents (design/system.md §8), vivid first and then deep
/// and muted, each row in hue order. Amethyst is Ryan's primary and pinned to
/// the approved brand values; the rest are the derivation's output for their
/// seed, so `ink` and `fill` here are what Settings shows.
public enum AccentPreset: String, CaseIterable, Sendable, Identifiable {
	case amethyst
	case cobalt
	case harbor
	case lagoon
	case seaFoam = "seafoam"
	case matcha
	case marigold
	case bubblegum
	case pine
	case moss
	case cinnamon
	case rose
	case sage
	case slate
	case latte
	case graphite

	public var id: String { rawValue }

	public var title: String {
		switch self {
		case .amethyst: "Amethyst"
		case .cobalt: "Cobalt"
		case .harbor: "Harbor"
		case .lagoon: "Lagoon"
		case .seaFoam: "Sea Foam"
		case .matcha: "Matcha"
		case .marigold: "Marigold"
		case .bubblegum: "Bubblegum"
		case .pine: "Pine"
		case .moss: "Moss"
		case .cinnamon: "Cinnamon"
		case .rose: "Rosé"
		case .sage: "Sage"
		case .slate: "Slate"
		case .latte: "Latte"
		case .graphite: "Graphite"
		}
	}

	/// Ink light, ink dark, fill light, fill dark.
	var values: (UInt32, UInt32, UInt32, UInt32) {
		switch self {
		case .amethyst: (0x23169c, 0x98acff, 0x23169c, 0x3b2fc0)
		case .cobalt: (0x0257d0, 0x8ab7ff, 0x0559d2, 0x0559d2)
		case .harbor: (0x006789, 0x5fc0ec, 0x00769d, 0x00769d)
		case .lagoon: (0x006972, 0x61c4d0, 0x007983, 0x007983)
		case .seaFoam: (0x006c5c, 0x61c6b1, 0x007c6a, 0x007c6a)
		case .matcha: (0x446a00, 0x96c265, 0x517817, 0x517817)
		case .marigold: (0x954b00, 0xff9e57, 0xac5700, 0xac5700)
		case .bubblegum: (0xb4136c, 0xff93bf, 0xc82e7c, 0xc82e7c)
		case .pine: (0x2b6241, 0x89c29c, 0x2b6241, 0x2b6241)
		case .moss: (0x62631e, 0xb7ba76, 0x666723, 0x666723)
		case .cinnamon: (0x874c30, 0xe8a587, 0x874c30, 0x874c30)
		case .rose: (0x884e5c, 0xe5a3b1, 0x905563, 0x905563)
		case .sage: (0x4b6550, 0x9fbba4, 0x516b56, 0x516b56)
		case .slate: (0x505f71, 0xa5b6ca, 0x505f71, 0x505f71)
		case .latte: (0x6c5c4a, 0xc4b39f, 0x70604e, 0x70604e)
		case .graphite: (0x4b4b55, 0xb4b4c0, 0x4b4b55, 0x51515c)
		}
	}

	public var palette: AccentPalette {
		if self == .amethyst { return .amethyst }
		let (inkLight, inkDark, fillLight, fillDark) = values
		return AccentPalette(
			fill: ColorToken(light: RGBA(fillLight), dark: RGBA(fillDark)),
			ink: ColorToken(light: RGBA(inkLight), dark: RGBA(inkDark))
		)
	}
}

/// What the person picked: a preset, or any color from the system picker.
public enum AccentChoice: Hashable, Sendable {
	case preset(AccentPreset)
	case custom(RGBA)

	public static let `default` = AccentChoice.preset(.amethyst)

	public var palette: AccentPalette {
		switch self {
		case .preset(let preset): preset.palette
		case .custom(let color): AccentDerivation.palette(for: color)
		}
	}

	public var title: String {
		switch self {
		case .preset(let preset): preset.title
		case .custom: "Custom"
		}
	}

	/// A stable name for files and identifiers: the preset's key, or `custom-` and the hex.
	public var id: String {
		switch self {
		case .preset(let preset): preset.rawValue
		case .custom(let color): "custom-\(color.hexString.dropFirst())"
		}
	}

	/// Every preset, then a light yellow and a deep teal picked as custom colors.
	public static let samples: [AccentChoice] = AccentPreset.allCases.map(AccentChoice.preset) + [.custom(RGBA(0xfff3a0)), .custom(RGBA(0x0b4f4a))]

	public var ink: ColorToken { palette.ink }
	public var fill: ColorToken { palette.fill }
	public var soft: ColorToken { palette.soft }
}

/// Every accent slot in both appearances. Text on `fill` is always #f5f5f7.
public struct AccentPalette: Hashable, Sendable {
	public let fill: ColorToken
	/// The tint for a `.glassProminent` primary: `fill`, darkened where the glass would lift it under 4.65:1.
	public let glassFill: ColorToken
	public let ink: ColorToken
	public let inkStrong: ColorToken
	public let wash: ColorToken
	public let washStrong: ColorToken
	public let edge: ColorToken
	public let soft: ColorToken

	public static let onFill = ColorToken(light: RGBA(0xf5f5f7), dark: RGBA(0xf5f5f7))

	public init(fill: ColorToken, ink: ColorToken, inkStrong: ColorToken, wash: ColorToken, washStrong: ColorToken, edge: ColorToken, soft: ColorToken) {
		self.fill = fill
		glassFill = fill.underGlass
		self.ink = ColorToken(light: ink.light, dark: ink.dark, increasedContrast: inkStrong)
		self.inkStrong = inkStrong
		self.wash = wash
		self.washStrong = washStrong
		self.edge = ColorToken(light: edge.light, dark: edge.dark, increasedContrast: ink)
		self.soft = soft
	}

	/// The slots that follow from a fill and an ink (design/system.md §8, steps 5 to 9).
	public init(fill: ColorToken, ink: ColorToken) {
		let window = ColorToken.surfaceWindow
		self.init(
			fill: fill,
			ink: ink,
			inkStrong: ColorToken(
				light: AccentDerivation.strengthened(ink.light, dark: false),
				dark: AccentDerivation.strengthened(ink.dark, dark: true)
			),
			wash: ColorToken(
				light: AccentDerivation.wash(fill.light, into: window.light, 0.12, ink: ink.light, dark: false),
				dark: AccentDerivation.wash(ink.dark, into: window.dark, 0.16, ink: ink.dark, dark: true)
			),
			washStrong: ColorToken(
				light: AccentDerivation.wash(fill.light, into: window.light, 0.18, ink: ink.light, dark: false),
				dark: AccentDerivation.wash(ink.dark, into: window.dark, 0.22, ink: ink.dark, dark: true)
			),
			edge: ColorToken(light: fill.light.mixed(into: window.light, 0.4), dark: ink.dark.mixed(into: window.dark, 0.4)),
			soft: ColorToken(light: ink.light.with(alpha: AccentDerivation.softLight), dark: ink.dark.with(alpha: AccentDerivation.softDark))
		)
	}

	/// Amethyst, pinned to design/tokens.css.
	public static let amethyst = AccentPalette(
		fill: ColorToken(light: RGBA(0x23169c), dark: RGBA(0x3b2fc0)),
		ink: ColorToken(light: RGBA(0x23169c), dark: RGBA(0x98acff)),
		inkStrong: ColorToken(light: RGBA(0x23169c), dark: RGBA(0xd2dcff)),
		wash: ColorToken(light: RGBA(0xdad8eb), dark: RGBA(0x323545)),
		washStrong: ColorToken(light: RGBA(0xd8d6ea), dark: RGBA(0x393d53)),
		edge: ColorToken(light: RGBA(0xa09bd2), dark: RGBA(0x4f577a)),
		soft: ColorToken(light: RGBA(0x23169c, alpha: 0.1), dark: RGBA(0x98acff, alpha: 0.14))
	)

	public var slots: ToneSlots {
		ToneSlots(fill: fill, onFill: Self.onFill, ink: ink, inkStrong: inkStrong, wash: wash, washStrong: washStrong, edge: edge, ring: ink, mark: ink)
	}
}

public extension ColorToken {
	/// This fill as a `.glassProminent` tint, so its on-fill label still reads once the glass lifts it.
	var underGlass: ColorToken {
		ColorToken(light: AccentDerivation.underGlass(light), dark: AccentDerivation.underGlass(dark))
	}
}

/// Turns one picked color into a full accent (design/system.md §8). Every
/// slot keeps the pick's OKLCH hue; lightness moves only as far as contrast needs.
public enum AccentDerivation {
	public static let target = 4.65
	public static let strongTarget = 7.0
	public static let softLight = 0.1
	public static let softDark = 0.14
	static let step = 0.005
	/// Below this chroma a pick is a grey and its hue is ignored.
	public static let neutralChroma = 0.02

	public static func palette(for pick: RGBA) -> AccentPalette {
		var seed = OKLCH(pick.with(alpha: 1))
		if seed.chroma < neutralChroma { seed.chroma = 0 }
		let onFill = AccentPalette.onFill.light

		var fillLight = seed
		while Contrast.ratio(onFill, fillLight.rgba) < target, fillLight.lightness > 0 {
			fillLight.lightness -= step
		}
		var fillDark = seed
		fillDark.lightness = max(seed.lightness, 0.44)
		while Contrast.ratio(onFill, fillDark.rgba) < target, fillDark.lightness > 0 {
			fillDark.lightness -= step
		}

		var inkLight = seed
		while worst(inkLight.rgba, dark: false) < target, inkLight.lightness > 0 {
			inkLight.lightness -= step
		}
		var inkDark = seed
		inkDark.lightness = max(seed.lightness, 0.5)
		while worst(inkDark.rgba, dark: true) < target, inkDark.lightness < 1 {
			inkDark.lightness += step
		}

		return AccentPalette(
			fill: ColorToken(light: fillLight.rgba, dark: fillDark.rgba),
			ink: ColorToken(light: inkLight.rgba, dark: inkDark.rgba)
		)
	}

	/// What a `.glassProminent` capsule adds to each sRGB channel of its tint: 17 to 20 on
	/// most presets on macOS 27, measured in both appearances.
	public static let glassLift = 20.0 / 255

	/// `fill` darkened along its own hue until `onFill` reaches the target on it once glass lifts it.
	public static func underGlass(_ fill: RGBA, onFill: RGBA = AccentPalette.onFill.light) -> RGBA {
		var color = OKLCH(fill)
		var result = fill
		while Contrast.ratio(onFill, result.lifted(by: glassLift)) < target, color.lightness > 0 {
			color.lightness -= step
			result = color.rgba
		}
		return result
	}

	/// `base` mixed into the window at `amount`, or less where a very dark or very light
	/// accent would take text on the wash under 4.65:1.
	static func wash(_ base: RGBA, into window: RGBA, _ amount: Double, ink: RGBA, dark: Bool) -> RGBA {
		let texts = [ColorToken.textPrimary, .textSecondary, .textTertiary].map { $0.value(dark: dark) } + [ink]
		var amount = amount
		var wash = base.mixed(into: window, amount)
		while amount > 0.02, texts.contains(where: { Contrast.ratio($0, wash) < target }) {
			amount -= 0.01
			wash = base.mixed(into: window, amount)
		}
		return wash
	}

	/// `ink` moved further the same way until it reaches 7:1 on every surface.
	/// A selected row is tinted with the regular ink's soft, not the strong ink's, so that's the tint it's measured on.
	static func strengthened(_ ink: RGBA, dark: Bool) -> RGBA {
		let selection = ink.with(alpha: dark ? softDark : softLight)
		var color = OKLCH(ink)
		var result = ink
		while worst(result, dark: dark, selection: selection) < strongTarget, color.lightness > 0, color.lightness < 1 {
			color.lightness += dark ? step : -step
			result = color.rgba
		}
		return result
	}

	/// The lowest contrast `ink` reaches on the surfaces it is drawn on, with its own soft tint for selected rows
	/// unless `selection` gives the tint.
	public static func worst(_ ink: RGBA, dark: Bool, selection: RGBA? = nil) -> Double {
		let soft = selection ?? ink.with(alpha: dark ? softDark : softLight)
		return ContrastSurfaces.all(dark: dark, soft: soft).map { Contrast.ratio(ink, $0.color) }.min() ?? 0
	}

	/// The hue bands no accent should sit in, for the notes under the picker.
	public enum Caution: Sendable {
		case nearDanger
		case nearWarning
	}

	public static func caution(for pick: RGBA) -> Caution? {
		let color = OKLCH(pick)
		guard color.chroma > 0.08 else { return nil }
		switch color.degrees {
		case 10...40: return .nearDanger
		case 70...95: return .nearWarning
		default: return nil
		}
	}
}

/// The surfaces ink is measured on (design/system.md §7): window, grouped,
/// raised and field, each plain, hovered and selected, and the sidebar with its selected row.
public enum ContrastSurfaces {
	public static let opaque: [(name: String, token: ColorToken)] = [
		("window", .surfaceWindow), ("grouped", .surfaceGrouped), ("raised", .surfaceRaised), ("field", .surfaceField)
	]

	public static func sidebar(dark: Bool) -> RGBA {
		Contrast.over(ColorToken.surfaceSidebar.value(dark: dark), dark ? ColorToken.surfaceWindow.dark : RGBA(0xffffff))
	}

	public static func all(dark: Bool, soft: RGBA) -> [(name: String, color: RGBA)] {
		var result: [(name: String, color: RGBA)] = []
		for (name, token) in opaque {
			let surface = token.value(dark: dark)
			result.append((name, surface))
			result.append(("\(name) hover", Contrast.over(ColorToken.surfaceHover.value(dark: dark), surface)))
			result.append(("\(name) selected", Contrast.over(soft, surface)))
		}
		let side = sidebar(dark: dark)
		result.append(("sidebar", side))
		result.append(("sidebar selected", Contrast.over(ColorToken.surfaceSelected.value(dark: dark), side)))
		return result
	}
}

/// The person's accent, kept as an app preference (never in a budget file).
/// Reading `palette` inside a view's body registers with Observation, so every
/// view that draws with an accent token redraws when it changes. `preview`
/// shows another accent while the pointer rests on its swatch.
public final class AccentSelection: Observable, @unchecked Sendable {
	public static let storageKey = "accent"
	public static let customStorageKey = "accentCustom"
	public static let shared = AccentSelection(defaults: sharedDefaults)
	nonisolated(unsafe) static let sharedDefaults = sharedStore()

	#if DEBUG
	private static let testFolder = FileManager.default.temporaryDirectory.appending(path: "veritas-unit-test-accent-\(getpid())", directoryHint: .isDirectory)
	#endif

	/// The standard defaults, except in a unit test process, which starts from an empty
	/// suite of its own so no other run's choice reaches it (as `AppPreferences` does).
	private static func sharedStore() -> UserDefaults {
		#if DEBUG
		if ["swiftpm-testing-helper", "xctest"].contains(ProcessInfo.processInfo.processName) {
			try? FileManager.default.removeItem(at: testFolder)
			try? FileManager.default.createDirectory(at: testFolder, withIntermediateDirectories: true)
			atexit { try? FileManager.default.removeItem(at: AccentSelection.testFolder) }
			if let defaults = UserDefaults(suiteName: testFolder.appending(path: "accent").path(percentEncoded: false)) { return defaults }
		}
		#endif
		return .standard
	}

	private struct State {
		var choice: AccentChoice
		var preview: AccentChoice?
		var palette: AccentPalette
	}

	private let registrar = ObservationRegistrar()
	private let state: OSAllocatedUnfairLock<State>
	private let defaults: UserDefaults

	public init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
		let stored = Self.read(defaults)
		state = OSAllocatedUnfairLock(initialState: State(choice: stored, preview: nil, palette: stored.palette))
	}

	public var choice: AccentChoice {
		get {
			registrar.access(self, keyPath: \.choice)
			return state.withLock { $0.choice }
		}
		set {
			registrar.withMutation(of: self, keyPath: \.choice) {
				registrar.withMutation(of: self, keyPath: \.palette) {
					state.withLock {
						$0.choice = newValue
						$0.palette = ($0.preview ?? newValue).palette
					}
				}
			}
			write(newValue)
		}
	}

	public var preview: AccentChoice? {
		get {
			registrar.access(self, keyPath: \.preview)
			return state.withLock { $0.preview }
		}
		set {
			registrar.withMutation(of: self, keyPath: \.preview) {
				registrar.withMutation(of: self, keyPath: \.palette) {
					state.withLock {
						$0.preview = newValue
						$0.palette = (newValue ?? $0.choice).palette
					}
				}
			}
		}
	}

	/// What every accent token draws: the preview while there is one, else the choice.
	public var palette: AccentPalette {
		registrar.access(self, keyPath: \.palette)
		return state.withLock { $0.palette }
	}

	private func write(_ choice: AccentChoice) {
		switch choice {
		case .preset(let preset):
			defaults.set(preset.rawValue, forKey: Self.storageKey)
		case .custom(let color):
			defaults.set("custom", forKey: Self.storageKey)
			defaults.set(color.hexString, forKey: Self.customStorageKey)
		}
	}

	private static func read(_ defaults: UserDefaults) -> AccentChoice {
		guard let stored = defaults.string(forKey: storageKey) else { return .default }
		if stored == "custom" {
			return defaults.string(forKey: customStorageKey).flatMap(RGBA.init(hexString:)).map(AccentChoice.custom) ?? .default
		}
		if stored == "indigo" { return .default }
		return AccentPreset(rawValue: stored).map(AccentChoice.preset) ?? .default
	}
}
