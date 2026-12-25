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
		}
	}
}

/// Settings › Appearance › App icon: a tile for each icon in the rows of
/// `AppIconChoice.rows`, ringed like the accent swatches when chosen, with the
/// chosen (or hovered) name under them. Tiles show the light or dark form the
/// Dock would, which follows the system's appearance.
struct AppIconPicker: View {
	@AppStorage(AppIconChoice.storageKey, store: AppPreferences.store) private var stored = AppIconChoice.standard.rawValue
	@State private var hovered: AppIconChoice?
	private var dock: AppIconDock { .shared }
	private var accent: AccentChoice { AccentSelection.shared.choice }

	static let tile: CGFloat = 40

	private var chosen: AppIconChoice { AppIconChoice(rawValue: stored) ?? .standard }

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			VStack(alignment: .leading, spacing: Spacing.s3) {
				ForEach(AppIconChoice.rows.indices, id: \.self) { row in
					HStack(spacing: Spacing.s3) {
						ForEach(AppIconChoice.rows[row]) { choice in
							tile(choice)
						}
					}
				}
			}
			.onHover { if !$0 { hovered = nil } }
			Text(AppIconWords.name(hovered ?? chosen))
				.font(.text(.body))
				.foregroundStyle(.textPrimary)
				.accessibilityIdentifier("settings.appIcon.name")
				.padding(.top, Spacing.s2)
			Text(AppIconWords.note)
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
				.fixedSize(horizontal: false, vertical: true)
				.padding(.top, Spacing.s1)
		}
		.accessibilityElement(children: .contain)
		.accessibilityLabel(AppIconWords.title)
		.onChange(of: stored) { dock.apply() }
	}

	private func tile(_ choice: AppIconChoice) -> some View {
		let isSelected = chosen == choice
		let art = AppIconRenderer.tile(for: .tile(choice, accent: accent, isDark: dock.systemIsDark))
		return Button {
			stored = choice.rawValue
		} label: {
			Group {
				if let art {
					Image(nsImage: art).resizable().interpolation(.high)
				} else {
					RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(Color.surfaceField)
				}
			}
			.frame(width: Self.tile, height: Self.tile)
			.padding(Spacing.s0)
			.overlay {
				RoundedRectangle(cornerRadius: Self.tile * 0.225 + Spacing.s0 * 2, style: .continuous)
					.strokeBorder(Color.focusRing, lineWidth: Spacing.s0)
					.padding(-Spacing.s0)
					.opacity(isSelected ? 1 : 0)
			}
			.contentShape(.rect)
			.motion(.instant, value: isSelected)
		}
		.buttonStyle(.plain)
		.onHover { inside in if inside { hovered = choice } }
		.help(AppIconWords.name(choice))
		.accessibilityLabel(AppIconWords.name(choice))
		.accessibilityAddTraits(isSelected ? .isSelected : [])
		.accessibilityIdentifier("settings.appIcon.\(choice.rawValue)")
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
