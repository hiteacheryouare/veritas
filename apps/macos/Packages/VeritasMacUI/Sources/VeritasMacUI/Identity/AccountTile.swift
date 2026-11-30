import AppKit
import SwiftUI
import VeritasCore
import VeritasDesign

/// A bundled bank logo, drawn from the SVG the app ships. Nothing is fetched.
@MainActor
enum BankLogoImages {
	private static let cache = NSCache<NSString, NSImage>()

	static func image(_ id: String) -> NSImage? {
		if let hit = cache.object(forKey: id as NSString) { return hit }
		guard let url = ["svg", "png"].lazy.compactMap({ Bundle.module.url(forResource: id, withExtension: $0, subdirectory: "BankLogos") }).first,
			let image = NSImage(contentsOf: url)
		else { return nil }
		cache.setObject(image, forKey: id as NSString)
		return image
	}
}

@MainActor
private enum UploadedImages {
	private static let cache = NSCache<NSNumber, NSImage>()

	static func image(_ png: Data) -> NSImage? {
		let key = NSNumber(value: png.hashValue)
		if let hit = cache.object(forKey: key) { return hit }
		guard let image = NSImage(data: png) else { return nil }
		cache.setObject(image, forKey: key)
		return image
	}
}

/// What an account shows beside its name: its emoji, a bank logo, an uploaded
/// image, or its initials. The core chose which; this only draws it.
struct AccountTile: View {
	let shown: AccountIdentityShown
	var size: CGFloat = 18

	private var corner: CGFloat { size <= 20 ? Radius.bar : Radius.field }

	var body: some View {
		content
			.frame(width: size, height: size)
			.clipShape(.rect(cornerRadius: corner))
			.accessibilityElement()
			.accessibilityLabel("Account picture")
			.accessibilityValue(Self.spoken(shown))
	}

	@ViewBuilder private var content: some View {
		switch shown {
		case .emoji(let emoji):
			Text(emoji)
				.font(.system(size: size * 0.78))
				.minimumScaleFactor(0.5)
		case .logo(let id):
			Group {
				if let image = BankLogoImages.image(id) {
					Image(nsImage: image)
						.resizable()
						.scaledToFit()
						.padding(size * 0.14)
				} else {
					Color.clear
				}
			}
			.background(Color.surfacePaper)
			.overlay(RoundedRectangle(cornerRadius: corner).strokeBorder(Color.edgeControl, lineWidth: 0.5))
		case .image(let png):
			if let image = UploadedImages.image(png) {
				Image(nsImage: image)
					.resizable()
					.scaledToFill()
			} else {
				Color.surfaceSelected
			}
		case .monogram(let initials):
			Text(initials)
				.font(.system(size: size * 0.42, weight: .semibold, design: .rounded))
				.foregroundStyle(Color.textSecondary)
				.frame(width: size, height: size)
				.background(Color.surfaceSelected)
		}
	}

	/// The tile's accessibility value, which UI tests read to tell the four apart.
	static func spoken(_ shown: AccountIdentityShown) -> String {
		switch shown {
		case .emoji(let emoji): "emoji \(emoji)"
		case .logo(let id): "logo \(id)"
		case .image: "image"
		case .monogram(let initials): "monogram \(initials)"
		}
	}

	/// The tile as a menu item's image, where a Picker can't show a view.
	@MainActor
	static func menuImage(_ shown: AccountIdentityShown, size: CGFloat = 16) -> Image {
		let renderer = ImageRenderer(content: AccountTile(shown: shown, size: size))
		renderer.scale = 2
		guard let image = renderer.nsImage else { return Image(systemName: "building.columns") }
		return Image(nsImage: image)
	}
}

/// An account's name with its tile, for menus.
struct AccountMenuLabel: View {
	let name: String
	let shown: AccountIdentityShown

	var body: some View {
		Label {
			Text(name)
		} icon: {
			AccountTile.menuImage(shown)
		}
	}
}

/// A category's emoji beside its name, when it has one.
struct CategoryEmojiMark: View {
	let emoji: String?

	var body: some View {
		if let emoji {
			Text(emoji)
				.accessibilityHidden(true)
		}
	}
}
