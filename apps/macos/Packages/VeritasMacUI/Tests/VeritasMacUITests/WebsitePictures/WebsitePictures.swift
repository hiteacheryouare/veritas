import Foundation
import Testing
@testable import VeritasMacUI

/// One picture the website shows, and how to draw it.
struct WebsitePicture: Sendable, CustomTestStringConvertible {
	let name: String
	let appearances: [Picture.Appearance]
	/// An accent button or a switch draws gray unless its window is key in the active app.
	var drawsOnScreen = false
	let take: @MainActor @Sendable () async throws -> Void

	var testDescription: String { name }
}

/// Every picture in apps/docs/src/data/screenshots.ts. Each is drawn here, by the on-screen step, or not yet.
enum WebsitePictures {
	static let views: [WebsitePicture] = PagePictures.all + PagePictures.accounts + SheetPictures.all
	static let drawnHere = views.filter { !$0.drawsOnScreen }
	static let drawnOnScreen = views.filter(\.drawsOnScreen)

	/// Drawn by the on-screen step: the real app in a real window, or a view in a window made key.
	static let onScreen: [String: [Picture.Appearance]] = Dictionary(uniqueKeysWithValues:
		WebsiteWindowPictureTests.windows.map { ($0.name, $0.appearances) } + drawnOnScreen.map { ($0.name, $0.appearances) }
	)

	/// Listed on the website with no way to draw them yet. This only shrinks.
	static let notYetDrawn: Set<String> = [
		"onboarding-source",
		"onboarding-lesson",
		"onboarding-envelopes",
		"onboarding-assign",
		"cover-overspending",
		"close-envelope",
		"bill-editor",
		"forecast",
		"statements",
		"magic-money-suggestions",
		"import-actual",
		"import-ynab",
		"import-bank-file",
		"settings-accent",
	]
}

/// `VERITAS_PICTURES=all swift test --filter WebsitePictureTests`, or a comma-separated list of names in place of `all`.
@MainActor
@Suite(.serialized, .processGlobals)
struct WebsitePictureTests {
	@Test(arguments: WebsitePictures.drawnHere)
	func picture(_ picture: WebsitePicture) async throws {
		guard Picture.isAsked(picture.name) else { return }
		try await picture.take()
	}
}

struct WebsitePictureListTests {
	static let manifest = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../docs/src/data/screenshots.ts")
		.standardizedFileURL

	static func listed() throws -> [String: [Picture.Appearance]] {
		let text = try String(contentsOf: manifest, encoding: .utf8)
		let entry = /\{ name: "([^"]+)",[^{}]*?appearances: \[([^\]]*)\] \}/
		var listed: [String: [Picture.Appearance]] = [:]
		for match in text.matches(of: entry) {
			listed[String(match.1)] = match.2.split(separator: ",").compactMap {
				Picture.Appearance(rawValue: $0.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")))
			}
		}
		return listed
	}

	@Test func theManifestReads() throws {
		let text = try String(contentsOf: Self.manifest, encoding: .utf8)
		#expect(try Self.listed().count == text.matches(of: /\{ name: "/).count, "every entry reads")
	}

	@Test func everyPictureOnTheWebsiteHasOneWayToBeDrawn() throws {
		let listed = try Self.listed()
		let here = Dictionary(uniqueKeysWithValues: WebsitePictures.drawnHere.map { ($0.name, $0.appearances) })
		let ways = [Set(here.keys), Set(WebsitePictures.onScreen.keys), WebsitePictures.notYetDrawn]
		let all = ways.reduce(into: Set<String>()) { $0.formUnion($1) }
		#expect(ways.map(\.count).reduce(0, +) == all.count, "no picture is drawn two ways")
		#expect(all.subtracting(listed.keys).sorted() == [], "every picture drawn is on the website")
		#expect(Set(listed.keys).subtracting(all).sorted() == [], "every picture on the website is drawn, or waits in notYetDrawn")
		let drawn = here.merging(WebsitePictures.onScreen) { first, _ in first }
		let mismatched = drawn.filter { name, appearances in listed[name].map { $0 != appearances } ?? false }.keys.sorted()
		#expect(mismatched == [], "each is drawn in the appearances the website lists")
	}
}
