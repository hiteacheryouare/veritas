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
			LazyVGrid(columns: Array(repeating: GridItem(.fixed(22), spacing: Spacing.s2), count: 10), spacing: Spacing.s2) {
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
		.frame(width: 300)
		.accessibilityIdentifier("tagColor.picker")
	}
}

/// A tag's color as a submenu of swatches, for places a popover can't open.
struct TagColorMenu: View {
	let tag: String
	let current: String?
	let pick: (String?) -> Void

	var body: some View {
		Menu("#" + tag) {
			Button("Use Theme Color") { pick(nil) }
				.disabled(current == nil)
			Divider()
			ForEach(TagColor.swatches, id: \.self) { swatch in
				Button { pick(swatch) } label: {
					Label { Text(swatch) } icon: { Image(nsImage: Self.dot(swatch)) }
				}
			}
		}
	}

	private static func dot(_ hex: String) -> NSImage {
		let fill = TagChipPaint(color: hex).background
		let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
			fill.setFill()
			NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).fill()
			return true
		}
		image.isTemplate = false
		return image
	}
}
