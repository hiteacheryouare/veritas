import AppKit
import SwiftUI
import VeritasCore
import VeritasDesign

/// A bundled bank logo, drawn from the SVG or PNG the app ships. Nothing is
/// fetched. Each bank has two: its full logo in `BankLogos/`, for the account
/// header and the picker, and its square app icon in `BankLogos/Icons/`, for
/// the small spots.
@MainActor
enum BankLogoImages {
	private static let logos = NSCache<NSString, NSImage>()
	private static let icons = NSCache<NSString, NSImage>()

	static let logoFolder = "BankLogos"
	static let iconFolder = "BankLogos/Icons"

	static let whiteLogos: Set<String> = ["moneylion"]

	static func image(_ id: String) -> NSImage? {
		load(id, folder: logoFolder, cache: logos)
	}

	static func icon(_ id: String) -> NSImage? {
		load(id, folder: iconFolder, cache: icons)
	}

	private static func load(_ id: String, folder: String, cache: NSCache<NSString, NSImage>) -> NSImage? {
		if let hit = cache.object(forKey: id as NSString) { return hit }
		guard let url = ["svg", "png"].lazy.compactMap({ Bundle.module.url(forResource: id, withExtension: $0, subdirectory: folder) }).first,
			let image = NSImage(contentsOf: url)
		else { return nil }
		cache.setObject(image, forKey: id as NSString)
		return image
	}
}

/// Decoded uploads, keyed by the account and the bytes, so one account's
/// picture can never be drawn for another that happens to share a hash.
@MainActor
private enum UploadedImages {
	private static let cache = NSCache<NSString, NSImage>()

	static func image(_ png: Data, account: String) -> NSImage? {
		let key = "\(account)|\(png.count)|\(png.hashValue)" as NSString
		if let hit = cache.object(forKey: key) { return hit }
		guard let image = NSImage(data: png) else { return nil }
		cache.setObject(image, forKey: key)
		return image
	}
}

/// Rendered menu tiles, so a Picker doesn't render every account again on each update.
@MainActor
private enum MenuTiles {
	private static let cache = NSCache<NSString, NSImage>()

	static func image(for shown: AccountIdentityShown, account: String, size: CGFloat, scheme: ColorScheme, render: () -> NSImage?) -> NSImage? {
		let key = "\(scheme)|\(account)|\(size)|\(AccountTile.identifier(shown))|\(AccountTile.contentHash(shown))" as NSString
		if let hit = cache.object(forKey: key) { return hit }
		guard let image = render() else { return nil }
		cache.setObject(image, forKey: key)
		return image
	}
}

/// What an account shows beside its name: its emoji, a bank logo, an uploaded
/// image, or its initials. The core chose which; this only draws it.
///
/// VoiceOver hears the account's name, or the bank's name for a logo. It never
/// hears the emoji, the file name or the word "image".
struct AccountTile: View {
	let shown: AccountIdentityShown
	var size: CGFloat = 18
	/// Keys the image cache.
	var account = ""
	/// The account's name, which the tile is read as.
	var name = ""
	/// A bank logo shows the bank's full logo, as wide as it is, instead of its square icon.
	var fullLogo = false

	private var showsFullLogo: Bool {
		if fullLogo, case .logo = shown { return true }
		return false
	}

	private var corner: CGFloat { size <= 20 ? Radius.bar : Radius.field }

	var body: some View {
		content
			.frame(width: showsFullLogo ? nil : size, height: size)
			.clipShape(.rect(cornerRadius: corner))
			.accessibilityElement()
			.accessibilityLabel(Self.spokenName(shown, accountName: name))
	}

	@ViewBuilder private var content: some View {
		switch shown {
		case .emoji(let emoji):
			Text(emoji)
				.font(.system(size: size * 0.78))
				.minimumScaleFactor(0.5)
		case .logo(let id):
			logo(id)
		case .image(let png):
			if let image = UploadedImages.image(png, account: account) {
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

	@ViewBuilder private func logo(_ id: String) -> some View {
		if showsFullLogo {
			Group {
				if let image = BankLogoImages.image(id) {
					Image(nsImage: image)
						.resizable()
						.scaledToFit()
						.frame(maxWidth: size * 3, maxHeight: size * 0.72)
						.padding(size * 0.14)
				} else {
					Color.clear.frame(width: size)
				}
			}
			.background(BankLogoImages.whiteLogos.contains(id) ? Color.textPaper : Color.surfacePaper)
			.overlay(RoundedRectangle(cornerRadius: corner).strokeBorder(Color.edgeControl, lineWidth: 0.5))
		} else {
			Group {
				if let image = BankLogoImages.icon(id) {
					Image(nsImage: image)
						.resizable()
						.scaledToFill()
				} else {
					Color.clear
				}
			}
			.frame(width: size, height: size)
			.background(Color.surfacePaper)
			.overlay(RoundedRectangle(cornerRadius: corner).strokeBorder(Color.edgeControl, lineWidth: 0.5))
		}
	}

	/// What VoiceOver reads: the bank's name for a logo, else the account's name.
	static func spokenName(_ shown: AccountIdentityShown, accountName: String) -> String {
		if case .logo(let id) = shown, let bank = BankLogoNames.name(id) { return bank }
		return accountName
	}

	/// Which kind of picture it is, for UI tests to read from an identifier.
	/// Never spoken.
	static func identifier(_ shown: AccountIdentityShown) -> String {
		switch shown {
		case .emoji(let emoji): "emoji.\(emoji)"
		case .logo(let id): "logo.\(id)"
		case .image: "image"
		case .monogram(let initials): "monogram.\(initials)"
		}
	}

	static func contentHash(_ shown: AccountIdentityShown) -> Int {
		if case .image(let png) = shown { return png.hashValue }
		return 0
	}

	/// The tile as a menu item's image, where a Picker can't show a view.
	@MainActor
	static func menuImage(_ shown: AccountIdentityShown, account: String, scheme: ColorScheme, size: CGFloat = 16) -> Image {
		let image = MenuTiles.image(for: shown, account: account, size: size, scheme: scheme) {
			let renderer = ImageRenderer(content: AccountTile(shown: shown, size: size, account: account).environment(\.colorScheme, scheme))
			renderer.scale = 2
			return renderer.nsImage
		}
		guard let image else { return Image(systemName: "building.columns") }
		return Image(nsImage: image)
	}
}

/// An account's name with its tile, for menus.
struct AccountMenuLabel: View {
	let name: String
	let shown: AccountIdentityShown
	let account: String
	@Environment(\.colorScheme) private var scheme

	var body: some View {
		Label {
			Text(name)
		} icon: {
			AccountTile.menuImage(shown, account: account, scheme: scheme)
		}
	}
}

/// The bank names behind the logo ids, from the core's catalog.
enum BankLogoNames {
	private static let names: [String: String] = Dictionary(
		((try? searchBankLogosByName(query: "")) ?? []).map { ($0.id, $0.name) },
		uniquingKeysWith: { first, _ in first }
	)

	static func name(_ id: String) -> String? { names[id] }
}

/// A category's emoji beside its name, when it has one. The row folds it into
/// the name's one accessibility element.
struct CategoryEmojiMark: View {
	let emoji: String?

	var body: some View {
		if let emoji {
			Text(emoji)
		}
	}
}
