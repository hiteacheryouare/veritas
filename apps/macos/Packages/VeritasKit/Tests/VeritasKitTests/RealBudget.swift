import Foundation
import SQLite3
import Testing
import VeritasCore
@testable import VeritasKit

/// A fixture budget opened the way the app opens it: imported through
/// `WorkspaceModel` and `CoreBudgetLibrary`, saved as a `.veritas` file in a
/// scratch folder, with its working copy in another.
@MainActor
final class RealBudget {
	let budgets: URL
	let workspace: WorkspaceModel
	let library: CoreBudgetLibrary

	private init(budgets: URL, workspace: WorkspaceModel, library: CoreBudgetLibrary) {
		self.budgets = budgets
		self.workspace = workspace
		self.library = library
	}

	/// A library and panels that keep everything inside `scratch`.
	static func library(in scratch: URL) -> (library: CoreBudgetLibrary, panels: ScratchPanels) {
		(
			CoreBudgetLibrary(workingCopies: scratch.appending(path: "WorkingCopies", directoryHint: .isDirectory), device: "Test Mac"),
			ScratchPanels(folder: scratch.appending(path: "Documents", directoryHint: .isDirectory))
		)
	}

	static func fixture(_ name: String) -> URL {
		URL(filePath: #filePath)
			.deletingLastPathComponent()
			.appending(path: "../../../../../../fixtures/synthetic/\(name).zip")
			.standardizedFileURL
	}

	/// Imports the fixture, runs `body`, then closes the budget and deletes the scratch
	/// folder whether or not `body` throws. It's December 15, 2026 unless the caller pinned a day.
	static func with(_ fixture: String = "all-features", _ body: (RealBudget) async throws -> Void) async throws {
		try await AppClock.$override.withValue(AppClock.override ?? AppClock(day: "2026-12-15")) {
			let budgets = URL.temporaryDirectory.appending(path: "veritas-real-\(UUID().uuidString)", directoryHint: .isDirectory)
			let (library, panels) = Self.library(in: budgets)
			let workspace = WorkspaceModel(library: library, format: MoneyFormat(), panels: panels, preferences: InMemoryDefaults())
			let budget = RealBudget(budgets: budgets, workspace: workspace, library: library)
			defer { try? FileManager.default.removeItem(at: budgets) }
			await workspace.importActualZip(Self.fixture(fixture))
			do {
				try #require(workspace.phase == .open, "the import opened: \(String(describing: workspace.alert))")
				try await body(budget)
			} catch {
				await workspace.closeBudget()
				throw error
			}
			await workspace.closeBudget()
		}
	}

	/// The budget's `.veritas` file.
	var document: URL {
		get throws { try #require(workspace.overview?.document) }
	}

	/// The working copy's folder in the container, where the core edits the budget.
	var directory: URL {
		get throws { try Self.workingCopy(of: document, in: library) }
	}

	/// The working copy folder bound to `document` in `library`.
	static func workingCopy(of document: URL, in library: CoreBudgetLibrary) throws -> URL {
		let binding = try #require(library.workingCopies.all().first { DocumentOpening.sameFile($0.documentURL, document) })
		return library.workingCopies.folder(for: binding.id)
	}

	func screen(_ month: Month) async -> BudgetScreenModel {
		let screen = BudgetScreenModel(workspace: workspace, month: month
		)
		await screen.load()
		return screen
	}

	func goalsScreen() async -> GoalsScreenModel {
		let goals = GoalsScreenModel(workspace: workspace)
		await goals.load()
		return goals
	}

	/// What a second window would read from disk right now: a fresh, read-only
	/// session on the same folder, with none of the open session's caches.
	func fromDisk<T>(_ read: (Session) throws -> T) async throws -> T {
		let session = try await Session.open(directory: try directory.path(percentEncoded: false), today: "2026-11-18", cancel: CancelToken())
		defer { try? session.close() }
		#expect(try session.state().readOnly == .openElsewhere)
		return try read(session)
	}

	func monthFromDisk(_ month: Month) async throws -> BudgetMonth {
		try await fromDisk { try $0.budgetMonth(month: month, today: WorkspaceModel.today()) }
	}

	func goalsFromDisk() async throws -> [GoalSummary] {
		try await fromDisk { try $0.goals(today: WorkspaceModel.today()).goals }
	}

	/// Rows from the budget as Actual will read it: exported to an Actual
	/// zip, unpacked, and read with SQLite directly.
	func sqlite(_ sql: String) async throws -> [[String]] {
		try await Self.sqlite(of: workspace, scratch: budgets, sql)
	}

	static func sqlite(of workspace: WorkspaceModel, scratch: URL, _ sql: String) async throws -> [[String]] {
		let export = scratch.appending(path: "actual-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: export) }
		try FileManager.default.createDirectory(at: export, withIntermediateDirectories: true)
		let zip = export.appending(path: "budget.zip")
		_ = try await workspace.quietly { try await $0.exportActualZip(to: zip) }
		try #require(FileManager.default.fileExists(atPath: zip.path(percentEncoded: false)), "the export wrote the zip")
		try ActualDatabase.unzip(zip, into: export)
		return try ActualDatabase.rows(export.appending(path: "db.sqlite"), sql)
	}

	/// An Actual zip of the budget with `sql` run on the Actual file inside it:
	/// rows as an Actual that wrote them would hand them over.
	func actualZip(editedWith sql: String) async throws -> URL {
		let folder = budgets.appending(path: "edited-\(UUID().uuidString)", directoryHint: .isDirectory)
		let files = folder.appending(path: "files", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
		let exported = folder.appending(path: "exported.zip")
		_ = try await workspace.quietly { try await $0.exportActualZip(to: exported) }
		try ActualDatabase.unzip(exported, into: files)
		try ActualDatabase.execute(files.appending(path: "db.sqlite"), sql)
		let edited = folder.appending(path: "\(workspace.overview?.name ?? "budget").zip")
		try ActualDatabase.zip(files, into: edited)
		return edited
	}

	/// Replaces the open budget with itself re-imported from an Actual zip that `sql` was run on.
	func reimport(editedWith sql: String) async throws {
		let zip = try await actualZip(editedWith: sql)
		await workspace.importActualZip(zip)
		try #require(workspace.phase == .open, "the edited budget imported: \(String(describing: workspace.alert))")
	}

	/// Every live and deleted transaction, as Actual stores it, for "no
	/// transaction was touched" checks.
	func transactionRows() async throws -> [[String]] {
		try await sqlite("SELECT id, acct, category, amount, date, tombstone, notes FROM transactions ORDER BY id")
	}

	/// Waits for the change listener's refresh, the signal every open screen reloads on.
	func changeAnnounced(after count: Int) async -> Bool {
		for _ in 0..<500 {
			if workspace.changeCount > count { return true }
			try? await Task.sleep(for: .milliseconds(10))
		}
		return false
	}
}

enum ActualDatabase {
	/// `zip` with `sql` run on the Actual file inside it, written under `scratch`.
	static func edited(_ zip: URL, in scratch: URL, _ sql: String) throws -> URL {
		let folder = scratch.appending(path: "edited-\(UUID().uuidString)", directoryHint: .isDirectory)
		let files = folder.appending(path: "files", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
		try unzip(zip, into: files)
		try execute(files.appending(path: "db.sqlite"), sql)
		let edited = folder.appending(path: zip.lastPathComponent)
		try self.zip(files, into: edited)
		return edited
	}

	static func unzip(_ zip: URL, into folder: URL) throws {
		let unzip = Process()
		unzip.executableURL = URL(filePath: "/usr/bin/unzip")
		unzip.arguments = ["-q", "-o", zip.path(percentEncoded: false), "-d", folder.path(percentEncoded: false)]
		try unzip.run()
		unzip.waitUntilExit()
		guard unzip.terminationStatus == 0 else { throw DatabaseError(message: "unzip exited \(unzip.terminationStatus)") }
	}

	static func zip(_ folder: URL, into zip: URL) throws {
		let archive = Process()
		archive.executableURL = URL(filePath: "/usr/bin/zip")
		archive.currentDirectoryURL = folder
		let names = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).sorted()
		archive.arguments = ["-q", zip.path(percentEncoded: false)] + names
		try archive.run()
		archive.waitUntilExit()
		guard archive.terminationStatus == 0 else { throw DatabaseError(message: "zip exited \(archive.terminationStatus)") }
	}

	static func rows(_ file: URL, _ sql: String) throws -> [[String]] {
		var db: OpaquePointer?
		guard sqlite3_open_v2(file.path(percentEncoded: false), &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
			defer { sqlite3_close(db) }
			throw DatabaseError(message: String(cString: sqlite3_errmsg(db)))
		}
		defer { sqlite3_close(db) }
		var statement: OpaquePointer?
		guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
			throw DatabaseError(message: String(cString: sqlite3_errmsg(db)))
		}
		defer { sqlite3_finalize(statement) }
		var rows: [[String]] = []
		while sqlite3_step(statement) == SQLITE_ROW {
			rows.append((0..<sqlite3_column_count(statement)).map { column in
				sqlite3_column_text(statement, column).map { String(cString: $0) } ?? "NULL"
			})
		}
		return rows
	}

	/// Waits out a lock the way Actual's SQLite does, since a budget's
	/// background check can still be finishing just after it closes.
	static func execute(_ file: URL, _ sql: String) throws {
		var db: OpaquePointer?
		defer { sqlite3_close(db) }
		guard sqlite3_open(file.path(percentEncoded: false), &db) == SQLITE_OK,
			sqlite3_busy_timeout(db, 5_000) == SQLITE_OK,
			sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
		else {
			throw DatabaseError(message: String(cString: sqlite3_errmsg(db)))
		}
	}

	/// Runs native-schema SQL on a closed budget's working copy.
	static func executeNative(_ workingCopy: URL, _ sql: String) throws {
		try execute(workingCopy.appending(path: "db.sqlite"), sql)
	}

	/// The working copy refuses every row `table` doesn't hold already, until `acceptWrites`. Triggers
	/// never run in the core, so this is a check on a column of its own.
	static func refuseWrites(to table: String, in workingCopy: URL) throws {
		let file = workingCopy.appending(path: "db.sqlite")
		let row = try rows(file, "SELECT name FROM pragma_table_info('\(table)')").map { "quote(\"\($0[0])\")" }.joined(separator: " || '|' || ")
		let held = try rows(file, "SELECT quote(\(row)) FROM \"\(table)\"").map { $0[0] }.joined(separator: ", ")
		try execute(file, "ALTER TABLE \"\(table)\" ADD COLUMN full_disk INTEGER CONSTRAINT \"disk I/O error\" CHECK (\(row) IN (\(held)))")
	}

	static func acceptWrites(to table: String, in workingCopy: URL) throws {
		try executeNative(workingCopy, "ALTER TABLE \"\(table)\" DROP COLUMN full_disk")
	}

	struct DatabaseError: Error {
		let message: String
	}
}

/// fixtures/synthetic/all-features: an envelope budget from Aug 2025, with
/// transactions through Nov 2026.
enum AllFeatures {
	static let september = Month(year: 2026, month: 9)
	static let october = Month(year: 2026, month: 10)
	static let november = Month(year: 2026, month: 11)
	static let december = Month(year: 2026, month: 12)

	static let checking = "0a1c000f-c328-42b8-8966-a4be59a2504b"
	static let rent = "63f26a17-4832-430e-b385-2a693a684509"
	static let funMoney = "b07b454d-836a-4659-877c-e69391584e6b"
	static let household = "e2dcc389-9fe5-4b1f-93d6-0099cd592c17"
	static let diningOut = "fffcd498-80e7-4984-b378-87cee6b5625c"
	static let groceries = "fc093a41-2d11-4d98-a211-e5db92205f23"
	static let gifts = "30470428-ba0a-4bfc-8c4a-ba901a52c302"
	static let emergencyFund = "b8070040-5368-407b-b9e7-f6dabe59b7a8"
	static let vacation = "0c2998b7-d4f3-42d6-aca6-ef72ed399ca8"
	static let oldHobby = "311c8af5-f171-410c-81a8-59b7372dc0a4"
	static let everydayGroup = "b850ef40-801c-488b-9843-186722e75add"
	static let interest = "dd4b07d1-4a06-4aef-8eea-6ce1176bc565"
}

extension BudgetMonth {
	func row(_ id: String) throws -> EnvelopeRow {
		try #require(groups.lazy.flatMap(\.envelopes).first { $0.id == id }, "envelope \(id) in \(month)")
	}
}

extension BudgetSession {
	func exportActualZip(to destination: URL) async throws -> [AuditFinding] {
		try await exportActualZip(to: destination, options: ActualExportOptions(noteLines: true))
	}
}
