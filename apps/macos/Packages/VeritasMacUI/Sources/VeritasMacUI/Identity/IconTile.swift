import AppKit
import SwiftUI
import VeritasDesign
import VeritasKit

/// Decoded uploads, keyed by their bytes.
@MainActor
private enum TilePictures {
	private static let cache = NSCache<NSData, NSImage>()

	static func image(_ png: Data) -> NSImage? {
		if let hit = cache.object(forKey: png as NSData) { return hit }
		guard let image = NSImage(data: png) else { return nil }
		cache.setObject(image, forKey: png as NSData)
		return image
	}
}

/// A bill's symbol, emoji, picture or first letter (design/components.md, `IconTile`).
/// Decoration to VoiceOver: the name is always beside it.
struct IconTile: View {
	let icon: IconChoice
	let name: String
	var size: CGFloat = Size.iconTile

	static func shape(_ size: CGFloat) -> RoundedRectangle {
		RoundedRectangle(cornerRadius: size >= Size.iconTileLarge ? Radius.control : Radius.field, style: .continuous)
	}

	private var shape: RoundedRectangle { Self.shape(size) }

	var body: some View {
		content
			.frame(width: size, height: size)
			.clipShape(shape)
			.accessibilityHidden(true)
	}

	@ViewBuilder private var content: some View {
		switch icon {
		case .image(let png):
			if let image = TilePictures.image(png) {
				Image(nsImage: image)
					.resizable()
					.scaledToFill()
					.overlay { shape.strokeBorder(Color.edgeGrouped) }
			} else {
				letter
			}
		case .icon(let stored):
			switch GoalIcon(stored) {
			case .symbol(let symbol) where GoalIcon.isDrawable(symbol):
				Image(systemName: GoalIcon.systemName(symbol) ?? "")
					.font(.system(size: size * (Self.wideSymbols.contains(symbol) ? 0.46 : 0.56), weight: .medium))
					.foregroundStyle(.textSecondary)
					.frame(width: size, height: size)
					.background(.surfaceSelected)
			case .emoji(let emoji):
				Text(emoji).font(.system(size: size * 0.78)).fixedSize()
			default: letter
			}
		case .letter: letter
		}
	}

	private static let wideSymbols: Set = ["bicycle", "game-controller", "sofa"]

	private var letter: some View {
		Text(name.first.map { String($0).uppercased() } ?? "")
			.font(.system(size: size * 0.42, weight: .semibold))
			.foregroundStyle(.textSecondary)
			.frame(width: size, height: size)
			.background(.surfaceSelected)
	}
}

/// A tile that opens the icon picker.
struct IconTileButton: View {
	let icon: IconChoice
	let name: String
	var size: CGFloat = Size.iconTile
	let identifier: String
	let action: () -> Void
	@State private var isHovering = false

	var body: some View {
		Button(action: action) {
			IconTile(icon: icon, name: name, size: size)
				.overlay {
					IconTile.shape(size)
						.strokeBorder(isHovering ? Color.edgeControl : .clear)
				}
				.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.onHover { isHovering = $0 }
		.help(IconWords.changeSpoken)
		.accessibilityLabel(IconWords.changeSpoken)
		.accessibilityIdentifier(identifier)
	}
}
