import SwiftUI
import VeritasDesign
import VeritasKit

/// Picks a tag's chip color: Actual's swatches, a typed hex, or the theme's own.
struct TagColorPicker: View {
	let tag: String
	let current: String?
	let pick: (String?) -> Void
	@State private var hex: String

	init(tag: String, current: String?, pick: @escaping (String?) -> Void) {
		self.tag = tag
		self.current = current
		self.pick = pick
		_hex = State(initialValue: current ?? "")
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			HStack {
				TagChip(name: tag, color: TagColor.parse(hex) ?? current)
				Spacer()
				TextField("Hex color", text: $hex, prompt: Text("#RRGGBB"))
					.textFieldStyle(.roundedBorder)
					.frame(width: 96)
					.onSubmit {
						if let color = TagColor.parse(hex) { pick(color) }
					}
					.accessibilityIdentifier("tagColor.hex")
			}
			LazyVGrid(columns: Array(repeating: GridItem(.fixed(22), spacing: Spacing.s2), count: 8), spacing: Spacing.s2) {
				ForEach(TagColor.swatches, id: \.self) { swatch in
					Button { pick(swatch) } label: {
						Circle()
							.fill(Color(nsColor: TagChipPaint(color: swatch).background))
							.frame(width: 18, height: 18)
							.overlay { Circle().strokeBorder(Color.edgeControl) }
							.overlay { if swatch == current?.uppercased() { Circle().strokeBorder(Color.textPrimary, lineWidth: 2).padding(-3) } }
					}
					.buttonStyle(.plain)
					.accessibilityLabel(swatch)
					.accessibilityAddTraits(swatch == current?.uppercased() ? .isSelected : [])
				}
			}
			Button("Use Theme Color") { pick(nil) }
				.disabled(current == nil)
				.accessibilityIdentifier("tagColor.theme")
		}
		.padding(Spacing.s4)
		.frame(width: 260)
		.accessibilityIdentifier("tagColor.picker")
	}
}
