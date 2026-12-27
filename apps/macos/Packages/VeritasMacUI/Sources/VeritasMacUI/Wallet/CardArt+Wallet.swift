import CoreGraphics
import Foundation
import ImageIO
import VeritasCore
import VeritasDesign
import VeritasKit

extension CardArt {
	/// What a card draws: the picture its owner put on it, or its design.
	@MainActor init(_ card: WalletCard, in shelf: CardShelf) {
		if let stored = shelf.pictures[card.id], let picture = CardPictures.picture(stored) {
			self = .picture(key: "\(stored.cardID).\(stored.version)", image: picture)
		} else {
			self = .design(id: card.design, colorway: Int(card.colorway))
		}
	}
}

extension CardArt {
	/// What a card would draw before it's saved.
	@MainActor init(_ look: CardLook) {
		if let data = look.picture, let picture = DraftPictures.picture(data) {
			self = picture
		} else {
			self = .design(id: look.design, colorway: Int(look.colorway))
		}
	}
}

extension CardKind {
	/// Where the design picker opens for this kind.
	var designs: CardCategory {
		switch self {
		case .gift: .foodAndDrink
		case .credit: .credit
		case .debit: .everyday
		case .transit: .transit
		}
	}
}

/// The pictures in an open form, each decoded once.
@MainActor
private enum DraftPictures {
	private final class Entry {
		let art: CardArt
		init(_ art: CardArt) { self.art = art }
	}

	private static let cache = NSCache<NSData, Entry>()

	static func picture(_ data: Data) -> CardArt? {
		if let hit = cache.object(forKey: data as NSData) { return hit.art }
		guard let image = try? CardPictureFile.read(data) else { return nil }
		let art = CardArt.picture(key: UUID().uuidString, image: CardPicture(image))
		cache.countLimit = 4
		cache.setObject(Entry(art), forKey: data as NSData)
		return art
	}
}

/// Decoded card pictures. A new version of one is a new entry, so an old picture is never drawn.
@MainActor
private enum CardPictures {
	private static let cache = NSCache<NSString, CGImage>()

	static func picture(_ stored: StoredCardPicture) -> CardPicture? {
		let key = "\(stored.cardID).\(stored.version)" as NSString
		if let hit = cache.object(forKey: key) { return CardPicture(hit) }
		guard let source = CGImageSourceCreateWithData(stored.data as CFData, nil),
			let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
		else { return nil }
		cache.setObject(image, forKey: key)
		return CardPicture(image)
	}
}
