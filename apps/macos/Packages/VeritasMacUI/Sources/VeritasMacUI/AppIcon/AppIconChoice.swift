import Foundation
import VeritasDesign
import VeritasKit

/// Settings › Appearance › App icon. Standard is the bundle's adaptive icon;
/// every other choice is a flat render the Dock shows while Veritas is open.
enum AppIconChoice: String, CaseIterable, Identifiable, Sendable {
	case standard
	case matchAccent = "match-accent"
	case ledger
	case nightDeposit = "night-deposit"
	case envelope
	case pixel
	case receipt
	case copper
	case nickel
	case dime
	case quarter
	case halfDollar = "half-dollar"
	case goldenDollar = "golden-dollar"
	case dollar1 = "note-dollar-1"
	case dollar10 = "note-dollar-10"
	case dollar20 = "note-dollar-20"
	case dollar100 = "note-dollar-100"
	case euro50 = "note-euro-50"
	case euroRivers = "note-euro-rivers"
	case pound20 = "note-pound-20"
	case franc10 = "note-franc-10"
	case franc50 = "note-franc-50"
	case yen1000 = "note-yen-1000"
	case yen10000 = "note-yen-10000"
	case rupee500 = "note-rupee-500"
	case australian50 = "note-dollar-au-50"

	static let storageKey = "appIcon"
	/// Appearance › Seasonal touches: the snow cap on the Dock icon in December.
	static let snowCapKey = "seasonal.iconSnowCap"

	var id: String { rawValue }

	static func stored(_ defaults: UserDefaults) -> AppIconChoice {
		defaults.string(forKey: storageKey).flatMap(AppIconChoice.init(rawValue:)) ?? .standard
	}

	static func snowCapIsOn(_ defaults: UserDefaults) -> Bool {
		defaults.object(forKey: snowCapKey) as? Bool ?? true
	}
}

/// The picker's sections. Every choice belongs to one, and a new icon joins the one it fits.
enum AppIconCategory: String, CaseIterable, Identifiable, Sendable {
	case veritas
	case pictures
	case coins
	case bankNotes

	var id: String { rawValue }

	var icons: [AppIconChoice] {
		switch self {
		case .veritas: [.standard, .matchAccent]
		case .pictures: [.ledger, .envelope, .receipt, .nightDeposit, .pixel]
		case .coins: [.copper, .nickel, .dime, .quarter, .halfDollar, .goldenDollar]
		case .bankNotes: [.dollar1, .dollar10, .dollar20, .dollar100, .euro50, .euroRivers, .pound20, .franc10, .franc50, .yen1000, .yen10000, .rupee500, .australian50]
		}
	}

	/// What a Settings search opens.
	var settingsTarget: String { "appearance.appIcon.\(rawValue)" }

	enum Direction { case left, right, up, down, first, last }

	/// The icon an arrow key reaches. Left and right run through every category
	/// in order; up and down take the nearest icon in the next row, across headings.
	static func neighbor(of icon: AppIconChoice, toward direction: Direction, columns: Int) -> AppIconChoice {
		let icons = allCases.flatMap(\.icons)
		let rows = allCases.flatMap { category in
			stride(from: 0, to: category.icons.count, by: max(1, columns)).map { Array(category.icons[$0..<min($0 + max(1, columns), category.icons.count)]) }
		}
		guard let index = icons.firstIndex(of: icon), let row = rows.firstIndex(where: { $0.contains(icon) }), let column = rows[row].firstIndex(of: icon) else { return icon }
		func inRow(_ next: Int) -> AppIconChoice {
			guard rows.indices.contains(next) else { return icon }
			return rows[next][min(column, rows[next].count - 1)]
		}
		return switch direction {
		case .left: icons[max(index - 1, 0)]
		case .right: icons[min(index + 1, icons.count - 1)]
		case .up: inRow(row - 1)
		case .down: inRow(row + 1)
		case .first: icons[0]
		case .last: icons[icons.count - 1]
		}
	}
}

/// What the Dock should show for a choice. Only Standard with no snow cap
/// hands the tile back to macOS, which keeps its glass, dark, clear and tinted forms.
enum AppIconImage: Equatable, Sendable {
	case system
	/// A bundled render, `AppIcons/<name>.heic`, keyed in `AppIconArtwork.coins` without its appearance.
	case bundled(art: String, isDark: Bool, snowCap: Bool)
	/// A custom accent's icon, drawn at runtime from the same art.
	case accent(RGBA, isDark: Bool, snowCap: Bool)

	static func resolve(_ choice: AppIconChoice, accent: AccentChoice, isDark: Bool, snowCap: Bool) -> AppIconImage {
		switch choice {
		case .standard:
			return snowCap ? .bundled(art: "standard", isDark: isDark, snowCap: true) : .system
		case .matchAccent:
			switch accent {
			case .preset(.amethyst): return resolve(.standard, accent: accent, isDark: isDark, snowCap: snowCap)
			case .preset(let preset): return .bundled(art: "accent-\(preset.rawValue)", isDark: isDark, snowCap: snowCap)
			case .custom(let color): return .accent(color, isDark: isDark, snowCap: snowCap)
			}
		default:
			return .bundled(art: choice.rawValue, isDark: isDark, snowCap: snowCap)
		}
	}

	/// What a choice's tile in Settings shows: its art without the snow cap,
	/// and for Standard its bundled render rather than the Dock's own icon.
	static func tile(_ choice: AppIconChoice, accent: AccentChoice, isDark: Bool) -> AppIconImage {
		let icon = resolve(choice, accent: accent, isDark: isDark, snowCap: false)
		return icon == .system ? .bundled(art: "standard", isDark: isDark, snowCap: false) : icon
	}

	/// The bundled file's name, such as `ledger-dark`.
	var resource: String? {
		guard case .bundled(let art, let isDark, _) = self else { return nil }
		return "\(art)-\(isDark ? "dark" : "light")"
	}

	var hasSnowCap: Bool {
		switch self {
		case .system: false
		case .bundled(_, _, let cap), .accent(_, _, let cap): cap
		}
	}

	var isDark: Bool {
		switch self {
		case .system: false
		case .bundled(_, let isDark, _), .accent(_, let isDark, _): isDark
		}
	}

	/// Pixel is a 32-cell sprite, so its cap is stepped in 32 px cells.
	var pixelCell: CGFloat? {
		if case .bundled(AppIconChoice.pixel.rawValue, _, _) = self { AppIconArt.canvas / 32 } else { nil }
	}

	/// Where the coin sits in the edge-to-edge render, for the cap to rest on.
	var coin: (center: CGPoint, radius: CGFloat)? {
		switch self {
		case .system: nil
		case .bundled(let art, _, _): AppIconArtwork.coins[art] ?? AppIconArt.standardCoin
		case .accent: AppIconArt.standardCoin
		}
	}
}

/// The December snow cap is on when snow is falling in the sidebar and its own toggle is on.
extension SeasonalState {
	func capsAppIcon(toggle: Bool) -> Bool {
		toggle && layers.contains(.snow)
	}
}
