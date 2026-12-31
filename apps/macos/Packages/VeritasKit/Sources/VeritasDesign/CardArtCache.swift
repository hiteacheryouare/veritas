import CoreGraphics
import Foundation
import Synchronization

/// What a wallet card shows: one of our designs, or a picture its owner added.
public enum CardArt: Hashable, Sendable {
	case design(id: String, colorway: Int)
	/// `key` names one version of one card's picture. It is what the cache and views compare.
	case picture(key: String, image: CardPicture)

	/// A design this version doesn't know draws as Rosette in Ink and keeps what is stored.
	static let unknown = CardDesigns.all.first { $0.id == "rosette" }!

	public static func design(_ id: String) -> CardDesign {
		CardDesigns.byID[id] ?? unknown
	}

	/// The strip's colors, or `nil` for a picture, which takes the app's own.
	public func tints(isDark: Bool) -> CardTints? {
		guard case .design(let id, let colorway) = self else { return nil }
		let (design, way) = Self.resolved(id, colorway)
		return CardTints(design.colorways[way], isDark: isDark)
	}

	/// A colorway past the end draws the last one.
	static func resolved(_ id: String, _ colorway: Int) -> (design: CardDesign, colorway: Int) {
		guard let design = CardDesigns.byID[id] else { return (unknown, 0) }
		return (design, max(0, min(colorway, design.colorways.count - 1)))
	}
}

/// A decoded picture. Two are equal when they are the same image, so comparing never reads pixels.
public struct CardPicture: Hashable, @unchecked Sendable {
	public let image: CGImage

	public init(_ image: CGImage) {
		self.image = image
	}

	public static func == (a: CardPicture, b: CardPicture) -> Bool { a.image === b.image }

	public func hash(into hasher: inout Hasher) {
		hasher.combine(ObjectIdentifier(image))
	}
}

extension CardDesigns {
	static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
}

/// Card designs as pictures. A design takes from 5 to 50 ms to draw, too slow for a scroll, so each
/// one is drawn once, off the main thread, and kept while memory allows (design/card-art.md, In the app).
public final class CardArtCache: Sendable {
	public static let shared = CardArtCache()

	public struct Key: Hashable, Sendable {
		let design: String
		let colorway: Int
		let isDark: Bool
		let pixelWidth: Int
		/// The sidebar's card shows the design's focus, since a whole card at that size is noise.
		let isMini: Bool

		public init(design id: String, colorway: Int, isDark: Bool, width: CGFloat, scale: CGFloat, isMini: Bool = false) {
			let resolved = CardArt.resolved(id, colorway)
			design = resolved.design.id
			self.colorway = resolved.colorway
			self.isDark = isDark
			self.isMini = isMini
			let pixels = Int((width * scale).rounded(.up))
			pixelWidth = isMini ? pixels : (pixels + 31) / 32 * 32
		}

		/// The same card at another size or in its other form.
		func isSameCard(as other: Key) -> Bool {
			design == other.design && colorway == other.colorway && isMini == other.isMini
		}

		/// This card at the one size that is drawn before a page asks for it.
		var early: Key {
			Key(design: design, colorway: colorway, isDark: isDark, width: CardArtCache.earlyWidth, scale: 1)
		}

		var pixelHeight: Int {
			Int((CGFloat(pixelWidth) * CardPen.size.height / CardPen.size.width).rounded())
		}
	}

	private struct Drawing {
		var waiting: [UUID: CheckedContinuation<CGImage?, Never>] = [:]
		let operation: BlockOperation
	}

	/// About seventy cards of a full window's width.
	static let limit = 96 << 20

	/// A tile's width in a common window on a 2x display, in pixels.
	static let earlyWidth: CGFloat = 576

	private let pictures: any CardArtStore
	private let drawings = Mutex<[Key: Drawing]>([:])
	private let queue = OperationQueue()

	public convenience init() {
		self.init(pictures: MemoryCardArt(limit: Self.limit))
	}

	init(pictures: any CardArtStore) {
		self.pictures = pictures
		queue.maxConcurrentOperationCount = 4
		queue.qualityOfService = .userInitiated
	}

	/// The picture if it is already drawn.
	public func ready(_ key: Key) -> CGImage? {
		pictures.picture(for: key)
	}

	/// The picture, or the early one to show until this size is drawn.
	public func nearest(_ key: Key) -> CGImage? {
		ready(key) ?? (key.isMini ? nil : ready(key.early))
	}

	/// Draws cards one at a time, behind everything else, before their page is opened. Stops
	/// when its task does, which a closed budget's is.
	func drawEarly(_ arts: [CardArt], isDark: Bool) async {
		for case .design(let id, let colorway) in arts {
			guard !Task.isCancelled else { return }
			_ = await picture(Key(design: id, colorway: colorway, isDark: isDark, width: Self.earlyWidth, scale: 1), isEarly: true)
		}
	}

	/// The picture, drawn first when it isn't there. `nil` when the caller stopped waiting.
	public func picture(_ key: Key) async -> CGImage? { await picture(key, isEarly: false) }

	private func picture(_ key: Key, isEarly: Bool) async -> CGImage? {
		if let ready = ready(key) { return ready }
		let id = UUID()
		return await withTaskCancellationHandler {
			await withCheckedContinuation { continuation in
				wait(for: key, id: id, isEarly: isEarly, continuation)
			}
		} onCancel: {
			stopWaiting(for: key, id: id)
		}
	}

	private func wait(for key: Key, id: UUID, isEarly: Bool, _ continuation: CheckedContinuation<CGImage?, Never>) {
		let answer: CGImage?? = drawings.withLock { drawings in
			if Task.isCancelled { return .some(nil) }
			if let ready = ready(key) { return ready }
			if drawings[key] == nil {
				let operation = BlockOperation { [weak self] in self?.draw(key) }
				operation.qualityOfService = isEarly ? .utility : .userInitiated
				drawings[key] = Drawing(operation: operation)
				queue.addOperation(operation)
			} else if !isEarly {
				drawings[key]?.operation.qualityOfService = .userInitiated
			}
			drawings[key]?.waiting[id] = continuation
			return nil
		}
		if let answer { continuation.resume(returning: answer) }
	}

	/// A card scrolled away before its turn isn't drawn.
	private func stopWaiting(for key: Key, id: UUID) {
		let left = drawings.withLock { drawings in
			let left = drawings[key]?.waiting.removeValue(forKey: id)
			if left != nil, drawings[key]?.waiting.isEmpty == true {
				drawings.removeValue(forKey: key)?.operation.cancel()
			}
			return left
		}
		left?.resume(returning: nil)
	}

	private func draw(_ key: Key) {
		let image = Self.image(key)
		if let image { pictures.keep(image, for: key) }
		let waiting = drawings.withLock { $0.removeValue(forKey: key)?.waiting.values.map(\.self) ?? [] }
		for continuation in waiting { continuation.resume(returning: image) }
	}

	static func image(_ key: Key) -> CGImage? {
		let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
		guard let design = CardDesigns.byID[key.design], let space = CGColorSpace(name: CGColorSpace.sRGB),
			let context = CGContext(data: nil, width: key.pixelWidth, height: key.pixelHeight, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)
		else { return nil }
		let zoom = key.isMini ? design.focus.zoom : 1
		let unit = CGFloat(key.pixelWidth) / CardPen.size.width * zoom
		context.translateBy(x: 0, y: CGFloat(key.pixelHeight))
		context.scaleBy(x: unit, y: -unit)
		if key.isMini {
			let shown = CGSize(width: CardPen.size.width / zoom, height: CardPen.size.height / zoom)
			context.translateBy(
				x: -min(max(design.focus.x - shown.width / 2, 0), CardPen.size.width - shown.width),
				y: -min(max(design.focus.y - shown.height / 2, 0), CardPen.size.height - shown.height)
			)
		}
		CardCanvas.draw(design.marks(key.colorway, isDark: key.isDark), in: context, pixelsPerUnit: unit)
		return context.makeImage()
	}
}

/// Where drawn pictures are kept. A store may drop one at any time, and the cache draws it again.
protocol CardArtStore: Sendable {
	func picture(for key: CardArtCache.Key) -> CGImage?
	func keep(_ image: CGImage, for key: CardArtCache.Key)
}

/// macOS empties this one when memory runs short.
private final class MemoryCardArt: CardArtStore {
	/// `NSCache` locks itself.
	private nonisolated(unsafe) let pictures = NSCache<KeyObject, CGImage>()

	init(limit: Int) {
		pictures.totalCostLimit = limit
	}

	func picture(for key: CardArtCache.Key) -> CGImage? {
		pictures.object(forKey: KeyObject(key))
	}

	func keep(_ image: CGImage, for key: CardArtCache.Key) {
		pictures.setObject(image, forKey: KeyObject(key), cost: image.bytesPerRow * image.height)
	}
}

private final class KeyObject: NSObject {
	let key: CardArtCache.Key

	init(_ key: CardArtCache.Key) {
		self.key = key
	}

	override func isEqual(_ object: Any?) -> Bool { (object as? KeyObject)?.key == key }
	override var hash: Int { key.hashValue }
}
