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

	var id: String { rawValue }

	static func stored(_ defaults: UserDefaults) -> AppIconChoice {
		defaults.string(forKey: storageKey).flatMap(AppIconChoice.init(rawValue:)) ?? .standard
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

/// What the Dock should show for a choice. Only Standard
/// hands the tile back to macOS, which keeps its glass, dark, clear and tinted forms.
enum AppIconImage: Equatable, Sendable {
	case system
	/// A bundled render, `AppIcons/<name>.heic`.
	case bundled(art: String, isDark: Bool)
	/// A custom accent's icon, drawn at runtime from the same art.
	case accent(RGBA, isDark: Bool)

	static func resolve(_ choice: AppIconChoice, accent: AccentChoice, isDark: Bool) -> AppIconImage {
		switch choice {
		case .standard:
			return .system
		case .matchAccent:
			switch accent {
			case .preset(.amethyst): return resolve(.standard, accent: accent, isDark: isDark)
			case .preset(let preset): return .bundled(art: "accent-\(preset.rawValue)", isDark: isDark)
			case .custom(let color): return .accent(color, isDark: isDark)
			}
		default:
			return .bundled(art: choice.rawValue, isDark: isDark)
		}
	}

	/// What a choice's tile in Settings shows: its art, and for
	/// Standard its bundled render rather than the Dock's own icon.
	static func tile(_ choice: AppIconChoice, accent: AccentChoice, isDark: Bool) -> AppIconImage {
		let icon = resolve(choice, accent: accent, isDark: isDark)
		return icon == .system ? .bundled(art: "standard", isDark: isDark) : icon
	}

	/// The bundled file's name, such as `ledger-dark`.
	var resource: String? {
		guard case .bundled(let art, let isDark) = self else { return nil }
		return "\(art)-\(isDark ? "dark" : "light")"
	}

	var isDark: Bool {
		switch self {
		case .system: false
		case .bundled(_, let isDark), .accent(_, let isDark): isDark
		}
	}
}
