import Foundation
import SQLite3
import Testing
import VeritasKit

/// Budgets for the tests that run the real core: every folder lives inside one scratch folder.
@MainActor
enum RealBudgets {
	static func library(in scratch: URL) -> (library: CoreBudgetLibrary, panels: ScratchPanels) {
		(
			CoreBudgetLibrary(workingCopies: scratch.appending(path: "WorkingCopies", directoryHint: .isDirectory), device: "Test Mac"),
			ScratchPanels(folder: scratch.appending(path: "Documents", directoryHint: .isDirectory))
		)
	}

	static func fixture(_ name: String, filePath: String = #filePath) -> URL {
		URL(filePath: filePath)
			.deletingLastPathComponent()
			.appending(path: "../../../../../../fixtures/synthetic/\(name).zip")
			.standardizedFileURL
	}

	/// A copy of an Actual zip, in `scratch`, with `sql` run on the Actual file inside it. It keeps the zip's name, which names the budget.
	static func actualZip(_ zip: URL, editedWith sql: String, in scratch: URL) throws -> URL {
		let folder = scratch.appending(path: "edited-\(UUID().uuidString)", directoryHint: .isDirectory)
		let files = folder.appending(path: "files", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
		try run("/usr/bin/unzip", ["-q", zip.path(percentEncoded: false), "-d", files.path(percentEncoded: false)], in: nil)

		var db: OpaquePointer?
		defer { sqlite3_close(db) }
		try #require(sqlite3_open(files.appending(path: "db.sqlite").path(percentEncoded: false), &db) == SQLITE_OK)
		sqlite3_busy_timeout(db, 5_000)
		try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK, "\(String(cString: sqlite3_errmsg(db)))")
		sqlite3_close(db)
		db = nil

		let edited = folder.appending(path: zip.lastPathComponent)
		let names = try FileManager.default.contentsOfDirectory(atPath: files.path(percentEncoded: false)).sorted()
		try run("/usr/bin/zip", ["-q", edited.path(percentEncoded: false)] + names, in: files)
		return edited
	}

	private static func run(_ tool: String, _ arguments: [String], in folder: URL?) throws {
		let process = Process()
		process.executableURL = URL(filePath: tool)
		process.arguments = arguments
		process.currentDirectoryURL = folder
		try process.run()
		process.waitUntilExit()
		try #require(process.terminationStatus == 0, "\(tool) exited \(process.terminationStatus)")
	}
}
