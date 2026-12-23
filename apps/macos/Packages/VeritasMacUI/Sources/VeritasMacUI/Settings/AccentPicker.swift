import AppKit
import SwiftUI
import VeritasDesign

/// Settings › Appearance › Accent (design/components.md, Accent picker): sixteen
/// named swatches in two rows of eight, vivid then deep, and Custom, which opens
/// the system color panel. Hovering a swatch previews the whole window in it.
struct AccentPicker: View {
	private var selection: AccentSelection { .shared }
	@State private var panel = AccentColorPanel()

	private static let rows: [[AccentPreset]] = [
		Array(AccentPreset.allCases.prefix(8)),
		Array(AccentPreset.allCases.dropFirst(8))
	]

	private var shownName: String {
		(selection.preview ?? selection.choice).title
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			VStack(alignment: .leading, spacing: Spacing.s3) {
				ForEach(Self.rows.indices, id: \.self) { index in
					HStack(spacing: Spacing.s3) {
						ForEach(Self.rows[index]) { preset in
							swatch(.preset(preset), fill: preset.palette.fill, identifier: preset.rawValue)
						}
						if index == Self.rows.count - 1 {
							customSwatch
								.padding(.leading, Spacing.s5 - Spacing.s3)
						}
					}
				}
			}
			.onHover { if !$0 { selection.preview = nil } }
			Text(shownName)
				.font(.text(.body))
				.foregroundStyle(.textPrimary)
				.accessibilityIdentifier("settings.accent.name")
				.padding(.top, Spacing.s2)
			if case .custom(let pick) = selection.choice {
				CustomAccentPreview(pick: pick)
					.padding(.top, Spacing.s3)
			}
		}
		.accessibilityElement(children: .contain)
		.accessibilityLabel("Accent color")
		.onDisappear { selection.preview = nil }
	}

	private func swatch(_ choice: AccentChoice, fill: ColorToken, identifier: String) -> some View {
		let isSelected = selection.choice == choice
		return Button {
			selection.preview = nil
			selection.choice = choice
		} label: {
			Circle()
				.fill(Color(fill))
				.frame(width: Size.control, height: Size.control)
				.overlay { Circle().strokeBorder(Color.edgeControl) }
				.padding(Spacing.s0)
				.overlay {
					Circle()
						.strokeBorder(Color.focusRing, lineWidth: Spacing.s0)
						.padding(-Spacing.s0)
						.opacity(isSelected ? 1 : 0)
				}
				.contentShape(.circle)
				.motion(.instant, value: isSelected)
		}
		.buttonStyle(.plain)
		.onHover { inside in if inside { selection.preview = choice } }
		.help(choice.title)
		.accessibilityLabel(choice.title)
		.accessibilityAddTraits(isSelected ? .isSelected : [])
		.accessibilityIdentifier("settings.accent.\(identifier)")
	}

	private var customSwatch: some View {
		let isSelected: Bool = if case .custom = selection.choice { true } else { false }
		return Button {
			selection.preview = nil
			panel.open(starting: selection.choice) { pick in
				selection.choice = .custom(pick)
			}
		} label: {
			Group {
				if case .custom(let pick) = selection.choice {
					Circle().fill(Color(AccentDerivation.palette(for: pick).fill))
				} else {
					Circle().fill(Color.surfaceField)
						.overlay {
							Image(systemName: "eyedropper")
								.imageScale(.small)
								.foregroundStyle(.textSecondary)
						}
				}
			}
			.frame(width: Size.control, height: Size.control)
			.overlay { Circle().strokeBorder(Color.edgeControl) }
			.padding(Spacing.s0)
			.overlay {
				Circle()
					.strokeBorder(Color.focusRing, lineWidth: Spacing.s0)
					.padding(-Spacing.s0)
					.opacity(isSelected ? 1 : 0)
			}
			.contentShape(.circle)
		}
		.buttonStyle(.plain)
		.help("Pick any color")
		.accessibilityLabel("Custom color")
		.accessibilityAddTraits(isSelected ? .isSelected : [])
		.accessibilityIdentifier("settings.accent.custom")
	}
}

/// What a picked color became: the real buttons and a link in light and dark,
/// and a note when the pick sits near the colors Veritas keeps for errors and warnings.
private struct CustomAccentPreview: View {
	let pick: RGBA

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			HStack(spacing: Spacing.s3) {
				sample(.light, title: "Light")
				sample(.dark, title: "Dark")
			}
			if let caution = AccentDerivation.caution(for: pick) {
				Text(caution == .nearDanger ? "This color is close to the red we use for errors." : "This color is close to the yellow we use for warnings.")
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.accessibilityIdentifier("settings.accent.caution")
			}
		}
	}

	private func sample(_ scheme: ColorScheme, title: String) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Text(title)
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
			HStack(spacing: Spacing.s2) {
				Button("Save") {}
					.buttonStyle(.primary)
				Button("Show All") {}
					.buttonStyle(.ghost)
			}
			Button("View Details") {}
				.buttonStyle(.accentLink)
		}
		.padding(Spacing.s3)
		.frame(maxWidth: .infinity, alignment: .leading)
		.background(.surfaceWindow, in: .rect(cornerRadius: Radius.control))
		.environment(\.colorScheme, scheme)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel("\(title) preview")
	}
}

/// The system color panel, opacity off, reporting each color the person picks.
@MainActor
final class AccentColorPanel: NSObject {
	private var onPick: ((RGBA) -> Void)?

	func open(starting choice: AccentChoice, onPick: @escaping (RGBA) -> Void) {
		self.onPick = onPick
		let panel = NSColorPanel.shared
		panel.showsAlpha = false
		panel.setTarget(self)
		panel.setAction(#selector(colorChanged(_:)))
		panel.color = choice.fill.nsColor
		panel.orderFront(nil)
	}

	@objc private func colorChanged(_ panel: NSColorPanel) {
		guard let color = panel.color.usingColorSpace(.sRGB) else { return }
		let channels = [color.redComponent, color.greenComponent, color.blueComponent].map { UInt32(min(max(($0 * 255).rounded(), 0), 255)) }
		onPick?(RGBA(channels[0] << 16 | channels[1] << 8 | channels[2]))
	}
}
