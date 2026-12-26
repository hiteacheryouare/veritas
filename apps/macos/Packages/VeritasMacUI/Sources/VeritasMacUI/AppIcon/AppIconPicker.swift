import SwiftUI
import VeritasDesign
import VeritasKit

enum AppIconWords {
	static let title = "App icon"
	static let note = "The Dock shows this icon while Veritas is open. Finder always shows the standard one, and so does the Dock once you quit."
	static let snowCapTitle = "A snow cap on the Dock icon"

	static func name(_ choice: AppIconChoice) -> String {
		switch choice {
		case .standard: "Standard"
		case .matchAccent: "Match accent"
		case .ledger: "Ledger"
		case .nightDeposit: "Night deposit"
		case .envelope: "Envelope"
		case .pixel: "Pixel"
		case .receipt: "Receipt"
		case .copper: "Penny"
		case .nickel: "Nickel"
		case .dime: "Dime"
		case .quarter: "Quarter"
		case .halfDollar: "Half dollar"
		case .goldenDollar: "Golden dollar"
		case .dollar1: "1 US dollar"
		case .dollar10: "10 US dollars"
		case .dollar20: "20 US dollars"
		case .dollar100: "100 US dollars"
		case .euro50: "50 euros"
		case .euroRivers: "10 euros, next series"
		case .pound20: "20 British pounds"
		case .franc10: "10 Swiss francs"
		case .franc50: "50 Swiss francs"
		case .yen1000: "1,000 yen"
		case .yen10000: "10,000 yen"
		case .rupee500: "500 Indian rupees"
		case .australian50: "50 Australian dollars"
		}
	}

	static func title(_ category: AppIconCategory) -> String {
		switch category {
		case .veritas: "Veritas"
		case .pictures: "Pictures"
		case .coins: "Coins"
		case .bankNotes: "Bank notes"
		}
	}

	/// What a Settings search result for one category is called.
	static func searchTitle(_ category: AppIconCategory) -> String { "App icon: \(title(category))" }

	/// What a bank note icon is based on: one line under its name, and VoiceOver's hint.
	static func basis(_ choice: AppIconChoice) -> String? {
		switch choice {
		case .dollar1: "Based on the $1 bill's corner badges, laurel and dark engraving."
		case .dollar10: "Based on the $10 bill's torch and warm colors."
		case .dollar20: "Based on the $20 bill's green edges and the wing of its blue eagle."
		case .dollar100: "Based on the $100 bill's blue ribbon, quill and inkwell."
		case .euro50: "Our own arch and river in the €50 note's orange."
		case .euroRivers: "A kingfisher we drew from its theme. The note isn't in circulation yet."
		case .pound20: "Our own ship at dusk in the £20 note's purple, with a nod to Turner."
		case .franc10: "Based on the 10-franc note's theme of time, with our own watch wheels."
		case .franc50: "Our own dandelion gone to seed, in the 50-franc note's green."
		case .yen1000: "Our own wave in the ¥1,000 note's blue, after Hokusai's print."
		case .yen10000: "Based on the ¥10,000 note's cherry blossom and Tokyo Station."
		case .rupee500: "Based on the ₹500 note's stone gray and its Red Fort."
		case .australian50: "Our own black swan and wattle in the Australian $50 note's gold."
		default: nil
		}
	}

	/// A tile's place in its category, for VoiceOver.
	static func place(_ position: Int, of count: Int) -> String { "\(position) of \(count)" }
}

/// Settings › Appearance › App icon: every icon in its category, ringed like
/// the accent swatches when chosen, with the chosen, hovered or focused name
/// under them. Tiles show the light or dark form the Dock would, which follows
/// the system's appearance.
///
/// The picker is one Tab stop. Arrows point at a tile and Space or Return
/// chooses it, since choosing changes the Dock.
struct AppIconPicker: View {
	/// The form the tiles show. `nil` follows the system, as the Dock does.
	var isDark: Bool?
	@AppStorage(AppIconChoice.storageKey, store: AppPreferences.store) private var stored = AppIconChoice.standard.rawValue
	@Environment(\.colorSchemeContrast) private var contrast
	@Environment(\.settingsReveal) private var reveal
	@State private var hovered: AppIconChoice?
	@State private var pointedAt: AppIconChoice?
	@State private var columns = 8
	@FocusState private var isFocused: Bool
	private var dock: AppIconDock { .shared }
	private var accent: AccentChoice { AccentSelection.shared.choice }

	static let tile: CGFloat = 40
	/// The tile and room for its ring.
	private static let cell = tile + 2 * Spacing.s0

	private var chosen: AppIconChoice { AppIconChoice(rawValue: stored) ?? .standard }
	private var focused: AppIconChoice? { isFocused ? pointedAt ?? chosen : nil }
	private var shown: AppIconChoice { hovered ?? focused ?? chosen }

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			Text(AppIconWords.note)
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
				.fixedSize(horizontal: false, vertical: true)
				.padding(.bottom, Spacing.s4)
			VStack(alignment: .leading, spacing: Spacing.s4) {
				ForEach(AppIconCategory.allCases) { category in
					section(category)
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			.onGeometryChange(for: Int.self) { Self.columns(in: $0.size.width) } action: { columns = $0 }
			.onHover { if !$0 { hovered = nil } }
			.focusable(interactions: .edit)
			.focused($isFocused)
			.focusEffectDisabled()
			.onChange(of: isFocused) { pointedAt = nil }
			.onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end]) { press in
				guard let direction = Self.direction(of: press.key) else { return .ignored }
				let next = AppIconCategory.neighbor(of: focused ?? chosen, toward: direction, columns: columns)
				pointedAt = next
				reveal(Self.scrollID(next))
				return .handled
			}
			.onKeyPress(keys: [.space, .return]) { _ in
				guard let focused else { return .ignored }
				stored = focused.rawValue
				return .handled
			}
			Text(AppIconWords.name(shown))
				.font(.text(.body))
				.foregroundStyle(.textPrimary)
				.accessibilityIdentifier("settings.appIcon.name")
				.padding(.top, Spacing.s5)
			Text(AppIconWords.basis(shown) ?? "")
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
				.lineLimit(1, reservesSpace: true)
				.accessibilityIdentifier("settings.appIcon.basis")
				.accessibilityHidden(AppIconWords.basis(shown) == nil)
				.padding(.top, Spacing.s1)
		}
		.accessibilityElement(children: .contain)
		.accessibilityLabel(AppIconWords.title)
		.onChange(of: stored) {
			pointedAt = nil
			dock.apply()
		}
	}

	/// As many whole cells as fit. A row is never stretched to fill.
	static func columns(in width: CGFloat) -> Int { max(1, Int((width + Spacing.s3) / (cell + Spacing.s3))) }

	private static func direction(of key: KeyEquivalent) -> AppIconCategory.Direction? {
		switch key {
		case .leftArrow: .left
		case .rightArrow: .right
		case .upArrow: .up
		case .downArrow: .down
		case .home: .first
		case .end: .last
		default: nil
		}
	}

	private static func scrollID(_ choice: AppIconChoice) -> String { "appIcon.\(choice.rawValue)" }

	private func section(_ category: AppIconCategory) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Text(AppIconWords.title(category))
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
				.accessibilityAddTraits(.isHeader)
			LazyVGrid(columns: Array(repeating: GridItem(.fixed(Self.cell), spacing: Spacing.s3), count: columns), alignment: .leading, spacing: Spacing.s3) {
				ForEach(Array(category.icons.enumerated()), id: \.element) { index, choice in
					tile(choice, place: AppIconWords.place(index + 1, of: category.icons.count))
						.id(Self.scrollID(choice))
				}
			}
			.fixedSize(horizontal: true, vertical: false)
			// The ring's room, so the tiles line up with their heading.
			.padding(.leading, -Spacing.s0)
		}
		.settingsTarget(category.settingsTarget)
		.accessibilityElement(children: .contain)
		.accessibilityLabel(AppIconWords.title(category))
		.accessibilityIdentifier("settings.appIcon.category.\(category.rawValue)")
	}

	private func tile(_ choice: AppIconChoice, place: String) -> some View {
		let isSelected = chosen == choice
		let art = AppIconRenderer.tile(for: .tile(choice, accent: accent, isDark: isDark ?? dock.systemIsDark))
		return Button {
			stored = choice.rawValue
			pointedAt = nil
		} label: {
			Group {
				if let art {
					Image(nsImage: art).resizable().interpolation(.high)
				} else {
					RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(Color.surfaceField)
				}
			}
			.frame(width: Self.tile, height: Self.tile)
			.overlay {
				if contrast == .increased { Self.outline(outset: 0).strokeBorder(Color.edgeControl) }
			}
			.padding(Spacing.s0)
			.overlay { ring(Color.focusRing, outset: Spacing.s0, isShown: isSelected) }
			.overlay { ring(Color(nsColor: .keyboardFocusIndicatorColor), outset: Spacing.s0 * 2, isShown: focused == choice) }
			.contentShape(.rect)
			.motion(.instant, value: isSelected)
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { inside in if inside { hovered = choice } }
		.help(AppIconWords.name(choice))
		.accessibilityLabel(AppIconWords.name(choice))
		.accessibilityValue(place)
		.accessibilityHint(AppIconWords.basis(choice) ?? "")
		.accessibilityAddTraits(isSelected ? .isSelected : [])
		.accessibilityIdentifier("settings.appIcon.\(choice.rawValue)")
	}

	private static func outline(outset: CGFloat) -> RoundedRectangle {
		RoundedRectangle(cornerRadius: tile * 0.225 + outset, style: .continuous)
	}

	private func ring(_ color: Color, outset: CGFloat, isShown: Bool) -> some View {
		Self.outline(outset: Spacing.s0 + outset)
			.strokeBorder(color, lineWidth: Spacing.s0)
			.padding(-outset)
			.opacity(isShown ? 1 : 0)
			.allowsHitTesting(false)
	}
}

/// Appearance › Seasonal touches: the Dock icon's snow cap, under the snow.
struct AppIconSnowCapRow: View {
	@AppStorage(AppIconChoice.snowCapKey, store: AppPreferences.store) private var isOn = true

	var body: some View {
		LabeledRow(AppIconWords.snowCapTitle) {
			Toggle(AppIconWords.snowCapTitle, isOn: $isOn)
				.toggleStyle(.checkbox).veritasToggle()
				.labelsHidden()
				.accessibilityIdentifier("settings.seasonal.iconSnowCap")
		}
		.onChange(of: isOn) { AppIconDock.shared.apply() }
	}
}
