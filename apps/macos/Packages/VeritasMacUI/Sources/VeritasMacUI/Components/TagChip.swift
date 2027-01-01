import AppKit
import SwiftUI
import VeritasDesign
import VeritasKit

/// The colors of one tag chip. A tag with no color of its own takes the
/// theme's soft accent; one with a color takes it, and its label turns black
/// or white, whichever contrasts, as in Actual.
struct TagChipPaint {
	let background: NSColor
	let label: NSColor

	init(color: String?) {
		if let color, let (red, green, blue) = TagColor.components(color) {
			background = NSColor(srgbRed: red / 255, green: green / 255, blue: blue / 255, alpha: 1)
			label = TagColor.prefersDarkText(on: color) ? .black : .white
		} else {
			background = NSColor(Color(ColorToken.accentSoft))
			label = NSColor(Color(ColorToken.accent))
		}
	}
}

/// A tag as a rounded chip, drawn the same for SwiftUI and for AppKit text.
@MainActor
enum TagChipImage {
	private struct Key: Hashable {
		let name: String
		let color: String?
		let hidden: Bool
		let pointSize: CGFloat
		let accent: ColorToken
	}

	private static var cache: [Key: NSImage] = [:]
	private static let padding = CGSize(width: 7, height: 1)

	static func image(name: String, color: String?, hidden: Bool, font: NSFont) -> NSImage {
		let key = Key(name: name, color: color, hidden: hidden, pointSize: font.pointSize, accent: .accent)
		if let hit = cache[key] { return hit }
		let paint = TagChipPaint(color: color)
		let text = NSAttributedString(string: "#" + name, attributes: [.font: font, .foregroundColor: paint.label])
		let textSize = text.size()
		let size = CGSize(width: ceil(textSize.width) + padding.width * 2, height: ceil(font.ascender - font.descender) + padding.height * 2)
		let image = NSImage(size: size, flipped: false) { rect in
			NSGraphicsContext.current?.cgContext.setAlpha(hidden ? 0.5 : 1)
			paint.background.setFill()
			NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
			text.draw(at: NSPoint(x: padding.width, y: (rect.height - textSize.height) / 2))
			return true
		}
		cache[key] = image
		return image
	}

	/// The chip as one character of an attributed string, sitting on the text's baseline.
	static func attachment(name: String, color: String?, hidden: Bool, font: NSFont) -> NSAttributedString {
		let image = image(name: name, color: color, hidden: hidden, font: font)
		let attachment = NSTextAttachment()
		attachment.image = image
		attachment.bounds = CGRect(x: 0, y: font.descender - padding.height, width: image.size.width, height: image.size.height)
		return NSAttributedString(attachment: attachment)
	}
}

/// A tag's chip as a view, for lists and the tag manager.
struct TagChip: View {
	let name: String
	var color: String?
	var hidden = false
	var font: Font = .text(.body)

	var body: some View {
		let paint = TagChipPaint(color: color)
		Text("#" + name)
			.font(font)
			.foregroundStyle(Color(nsColor: paint.label))
			.padding(.horizontal, 7)
			.padding(.vertical, 1)
			.background(Color(nsColor: paint.background), in: .capsule)
			.opacity(hidden ? 0.5 : 1)
			.accessibilityElement(children: .ignore)
			.accessibilityLabel("Tag \(name)")
	}
}
