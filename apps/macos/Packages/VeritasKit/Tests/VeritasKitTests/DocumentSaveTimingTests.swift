import Foundation
import Testing
@testable import VeritasKit

/// The two file-system steps a save adds after the core writes the document
/// (docs/acceptance.md, "D85 swap" and "D85 bookmark"), timed apart so a slow
/// save says which one it was. The swap is a rename, so a 40 MB file stands
/// in for the document; its contents never matter to it.
struct DocumentSaveTimingTests {
	static let documentSize = 40 * 1_024 * 1_024
	static let runs = 30

	@Test func theCoordinatedSwapAndTheBookmarkRefreshEachTakeMilliseconds() throws {
		let files = SystemDocumentFiles()
		let scratch = URL.temporaryDirectory.appending(path: "veritas-timing-\(UUID().uuidString)", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: scratch) }
		let document = scratch.appending(path: "Household.veritas")
		let bytes = Data(count: Self.documentSize)
		try bytes.write(to: document)

		var swaps: [Duration] = []
		var bookmarks: [Duration] = []
		let clock = ContinuousClock()
		for _ in 0..<Self.runs {
			let directory = try files.replacementDirectory(for: document)
			let temp = directory.appending(path: document.lastPathComponent)
			try bytes.write(to: temp)
			swaps.append(try clock.measure { try files.replace(document, with: temp) { _, _ in } })
			files.remove(directory)
			bookmarks.append(try clock.measure { _ = try files.bookmark(for: document) })
		}
		let swap = Self.median(swaps)
		let bookmark = Self.median(bookmarks)
		print("D85 swap median \(swap.formatted(.units(allowed: [.milliseconds], fractionalPart: .show(length: 2)))), bookmark refresh median \(bookmark.formatted(.units(allowed: [.milliseconds], fractionalPart: .show(length: 2)))), \(Self.runs) runs, \(Self.documentSize / 1_048_576) MB")
		#expect(swap < .milliseconds(100))
		#expect(bookmark < .milliseconds(50))
	}

	static func median(_ values: [Duration]) -> Duration {
		values.sorted()[values.count / 2]
	}
}
