import Foundation
import Testing
@testable import VeritasKit

/// Each change is made on its own, after a dialog's first check, and then saved. A press may stop only for a line that's
/// new, and the next one saves. What's written has to be different from what the untouched dialog writes.
@MainActor
func savesEachChange<Dialog>(
	_ changes: KeyValuePairs<String, @MainActor @Sendable (Dialog) async throws -> Void>, open: @MainActor () async throws -> Dialog,
	lines: @MainActor (Dialog) -> LinesToRead, save: @MainActor (Dialog, LinesToRead) async -> Bool, written: () -> [String]
) async throws {
	func press(_ dialog: Dialog, _ name: String) async -> String? {
		let count = written().count
		for _ in 1...2 {
			let read = lines(dialog)
			if await save(dialog, read) { break }
			#expect(lines(dialog).hasNew(since: read), "\(name): Save did nothing and said nothing")
		}
		#expect(written().count == count + 1, "\(name) is saved once")
		return written().count == count + 1 ? written().last.map(withoutIDs) : nil
	}
	let untouched = try #require(await press(try await open(), "untouched"))
	for (name, change) in changes {
		let dialog = try await open()
		try await change(dialog)
		if let saved = await press(dialog, name) { #expect(saved != untouched, "\(name) isn't in what was saved") }
	}
}

/// New rows get an id of their own each time.
private func withoutIDs(_ text: String) -> String {
	text.replacing(/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/, with: "id")
}

func day(_ text: String) throws -> Date { try #require(CivilDate.date(text)) }
