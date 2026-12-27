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
