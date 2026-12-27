import CoreGraphics
import Foundation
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

	@Test func aSmallWindowResizeKeepsThePicture() {
		func key(_ width: CGFloat) -> CardArtCache.Key { CardArtCache.Key(design: "coffee", colorway: 0, isDark: false, width: width, scale: 2) }
		#expect(key(305) == key(320))
		#expect(key(320) != key(321))
	}

	@Test func eachCardIsDrawnOnceHoweverManyAskForIt() async throws {
		let cache = CardArtCache()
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
