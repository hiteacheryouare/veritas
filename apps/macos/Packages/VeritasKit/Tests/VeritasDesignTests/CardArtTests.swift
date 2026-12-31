import CoreGraphics
import Foundation
import Synchronization
import Testing
@testable import VeritasDesign

struct CardArtTests {
	static let repository = (0..<7).reduce(URL(filePath: #filePath)) { url, _ in url.deletingLastPathComponent() }

	/// Every word is content-writer's, so the app says exactly what design/card-words.md does.
	@Test func everyDesignSaysWhatCardWordsSays() throws {
		let text = try String(contentsOf: Self.repository.appending(path: "design/card-words.md"), encoding: .utf8)
		var written: [String: (name: String, words: CardDesignWords)] = [:]
		for match in text.matches(of: /\| `([a-z0-9-]+)` \| (.+?) \| (.+?) \| (.+?) \| (.+?) \|/) {
			let search = match.5.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
			written[String(match.1)] = (String(match.2), CardDesignWords(night: String(match.3), day: String(match.4), search: search))
		}
		written["id"] = nil
		#expect(Set(written.keys) == Set(CardDesigns.all.map(\.id)))
		for design in CardDesigns.all {
			#expect(written[design.id]?.name == design.name)
			#expect(written[design.id]?.words == design.words)
		}
	}

	@Test func aDesignThisVersionDoesNotKnowDrawsAsRosetteInInk() {
		let unknown = CardArtCache.Key(design: "from-a-newer-veritas", colorway: 4, isDark: false, width: 240, scale: 2)
		#expect(unknown == CardArtCache.Key(design: "rosette", colorway: 0, isDark: false, width: 240, scale: 2))
		#expect(CardArt.design("rosette").colorways[0].name == "Ink")
	}

	@Test func aColorwayPastTheEndDrawsTheLastOne() {
		let last = CardArt.design("coffee").colorways.count - 1
		#expect(CardArtCache.Key(design: "coffee", colorway: 99, isDark: true, width: 240, scale: 2) == CardArtCache.Key(design: "coffee", colorway: last, isDark: true, width: 240, scale: 2))
	}

	/// A thumbnail that is one flat block says nothing about its card, as Rosette's was when its lines
	/// were too fine to draw there (design/card-art.md, rule 6).
	@Test(arguments: [false, true]) func everyThumbnailShowsSomething(isDark: Bool) throws {
		for design in CardDesigns.all {
			for colorway in design.colorways.indices {
				let mini = try #require(CardArtCache.image(CardArtCache.Key(design: design.id, colorway: colorway, isDark: isDark, width: Size.cardMini, scale: 2, isMini: true)))
				let spread = try Self.tonalSpread(mini)
				#expect(spread >= 12, "\(design.id) \(colorway) \(isDark ? "dark" : "light") has a spread of \(spread)")
			}
		}
	}

	/// The standard deviation of the picture's luminance, from 0 to 255.
	private static func tonalSpread(_ image: CGImage) throws -> Double {
		var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
		let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
		try pixels.withUnsafeMutableBytes { bytes in
			let context = try #require(CGContext(
				data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
				space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
			))
			context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
		}
		let light = stride(from: 0, to: pixels.count, by: 4).map { 0.2126 * Double(pixels[$0]) + 0.7152 * Double(pixels[$0 + 1]) + 0.0722 * Double(pixels[$0 + 2]) }
		let mean = light.reduce(0, +) / Double(light.count)
		return (light.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(light.count)).squareRoot()
	}

	@Test func aSmallWindowResizeKeepsThePicture() {
		func key(_ width: CGFloat) -> CardArtCache.Key { CardArtCache.Key(design: "coffee", colorway: 0, isDark: false, width: width, scale: 2) }
		#expect(key(305) == key(320))
		#expect(key(320) != key(321))
	}

	@Test func aCardDrawnEarlyStandsInAtAnySizeUntilItsOwnIsDrawn() async throws {
		let cache = CardArtCache(pictures: KeptCardArt())
		func key(_ width: CGFloat, isDark: Bool = false) -> CardArtCache.Key { CardArtCache.Key(design: "coffee", colorway: 0, isDark: isDark, width: width, scale: 2) }
		await cache.drawEarly([.design(id: "coffee", colorway: 0)], isDark: false)
		let early = try #require(cache.nearest(key(240)))
		#expect(cache.nearest(key(410)) === early)
		#expect(cache.nearest(key(240, isDark: true)) == nil)
		let own = try #require(await cache.picture(key(240)))
		#expect(cache.nearest(key(240)) === own && own.width == 480)
	}

	@Test func drawingEarlyStopsWhenItsBudgetCloses() async throws {
		let cache = CardArtCache(pictures: KeptCardArt())
		let ids = CardDesigns.all.map(\.id)
		let early = Task { await cache.drawEarly(ids.map { .design(id: $0, colorway: 0) }, isDark: false) }
		_ = await cache.picture(CardArtCache.Key(design: ids[0], colorway: 0, isDark: false, width: CardArtCache.earlyWidth, scale: 1))
		early.cancel()
		await early.value
		let drawn = ids.filter { cache.ready(CardArtCache.Key(design: $0, colorway: 0, isDark: false, width: CardArtCache.earlyWidth, scale: 1)) != nil }
		#expect(drawn.count < ids.count, "\(drawn.count) of \(ids.count) were drawn")
	}

	@Test func eachCardIsDrawnOnceHoweverManyAskForIt() async throws {
		let cache = CardArtCache(pictures: KeptCardArt())
		let key = CardArtCache.Key(design: "coffee", colorway: 0, isDark: false, width: 60, scale: 1)
		#expect(cache.ready(key) == nil)
		let pictures = await withTaskGroup(of: ObjectIdentifier?.self) { group in
			for _ in 0..<8 { group.addTask { await cache.picture(key).map { ObjectIdentifier($0) } } }
			return await group.reduce(into: []) { $0.append($1) }
		}
		let ready = try #require(cache.ready(key))
		#expect(ready.width == 64)
		#expect(Set(pictures) == [ObjectIdentifier(ready)])
	}

	@Test func aPictureDroppedForMemoryIsDrawnAgain() async throws {
		let store = KeptCardArt()
		let cache = CardArtCache(pictures: store)
		let key = CardArtCache.Key(design: "coffee", colorway: 0, isDark: false, width: 60, scale: 1)
		let first = try #require(await cache.picture(key))
		store.dropAll()
		#expect(cache.ready(key) == nil)
		let again = try #require(await cache.picture(key))
		#expect(again !== first && again.dataProvider?.data == first.dataProvider?.data)
		#expect(cache.ready(key) === again)
	}

	@Test func aPictureIsHandedOverEvenWhenNothingCanBeKept() async throws {
		let store = KeptCardArt(keeps: false)
		let cache = CardArtCache(pictures: store)
		let key = CardArtCache.Key(design: "coffee", colorway: 0, isDark: false, width: 60, scale: 1)
		for _ in 0..<2 { #expect(try #require(await cache.picture(key)).width == 64) }
	}

	@Test func aCardScrolledAwayStopsWaitingForItsPicture() async {
		let cache = CardArtCache()
		let designs = CardDesigns.all.prefix(30).map(\.id)
		let asking = Task {
			await withTaskGroup(of: Bool.self) { group in
				for id in designs {
					group.addTask { await cache.picture(CardArtCache.Key(design: id, colorway: 0, isDark: true, width: 240, scale: 2)) != nil }
				}
				return await group.reduce(into: 0) { $0 += $1 ? 1 : 0 }
			}
		}
		asking.cancel()
		#expect(await asking.value < designs.count)
	}
}

/// Drops a picture only when told to. The app's own store drops them whenever memory is short.
private final class KeptCardArt: CardArtStore {
	private let pictures = Mutex<[CardArtCache.Key: CGImage]>([:])
	private let keeps: Bool

	init(keeps: Bool = true) {
		self.keeps = keeps
	}

	func picture(for key: CardArtCache.Key) -> CGImage? {
		pictures.withLock { $0[key] }
	}

	func keep(_ image: CGImage, for key: CardArtCache.Key) {
		guard keeps else { return }
		pictures.withLock { $0[key] = image }
	}

	func dropAll() {
		pictures.withLock { $0.removeAll() }
	}
}
