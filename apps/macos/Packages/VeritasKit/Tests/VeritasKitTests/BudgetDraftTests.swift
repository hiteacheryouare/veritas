import Foundation
import Testing
import VeritasCore
import VeritasTestSupport
@testable import VeritasKit

/// Budgets read from another app's file by the real core, before and after their first save.
struct BudgetDraftTests {
	private let scratch: URL
	private let documents: URL
	private let library: CoreBudgetLibrary

	init() throws {
		scratch = URL.temporaryDirectory.appending(path: "veritas-draft-\(UUID().uuidString)", directoryHint: .isDirectory)
		documents = scratch.appending(path: "Documents", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
		library = CoreBudgetLibrary(workingCopies: scratch.appending(path: "WorkingCopies", directoryHint: .isDirectory), device: "Test Mac", clock: ManualSaveClock().save)
	}

	private var smallZip: URL {
		URL(filePath: #filePath)
			.deletingLastPathComponent()
			.appending(path: "../../../../../../fixtures/synthetic/small.zip")
			.standardizedFileURL
	}

	private var trackingZip: URL {
		get throws {
			try ActualDatabase.edited(smallZip, in: scratch, "INSERT INTO preferences (id, value) VALUES ('budgetType', 'tracking') ON CONFLICT (id) DO UPDATE SET value = excluded.value")
		}
	}

	private var workingCopies: [String] {
		get throws {
			try FileManager.default.contentsOfDirectory(at: library.workingCopies.root, includingPropertiesForKeys: [.isDirectoryKey])
				.filter { try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true }.map(\.lastPathComponent)
		}
	}

	private var saved: [String] {
		get throws { try FileManager.default.contentsOfDirectory(atPath: documents.path(percentEncoded: false)).filter { $0.hasSuffix(".veritas") } }
	}

	private func locked() throws -> URL {
		let folder = documents.appending(path: "Locked", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o500])
		return folder
	}

	private func cleanUp() {
		try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: documents.appending(path: "Locked").path(percentEncoded: false))
		try? FileManager.default.removeItem(at: scratch)
	}

	@Test func aDraftCanBeLookedAtAndDiscardingItLeavesNothing() async throws {
		defer { cleanUp() }
		let draft = try await library.readActualZip(smallZip)
		#expect(try await !draft.session.overview().accounts.isEmpty)
		#expect(try saved.isEmpty && library.workingCopies.all().isEmpty)
		#expect(try workingCopies.count == 1)
		await draft.discard()
		#expect(try workingCopies.isEmpty)
	}

	@Test func aSaveThatFailsCanGoSomewhereElseWithNothingLost() async throws {
		defer { cleanUp() }
		for zip in [smallZip, try trackingZip] {
			let draft = try await library.readActualZip(zip)
			let accounts = try await draft.session.overview().accounts.map(\.name)
			let refused = try locked().appending(path: "Small.veritas")
			await #expect(throws: DocumentError.io(DocumentWords.notSavedThere("Small"))) { try await draft.save(to: refused) }
			#expect(library.workingCopies.all().isEmpty, "bound to nothing")
			let session = try await draft.save(to: documents.appending(path: "Household.veritas"))
			let overview = try await session.overview()
			#expect(overview.accounts.map(\.name) == accounts && overview.name == "Household")
			#expect(try saved == ["Household.veritas"] && library.workingCopies.all().count == 1)
			await draft.discard()
			#expect(try await session.overview().accounts.count == accounts.count, "once it's saved, there's nothing to discard")
			await session.close()
			try FileManager.default.removeItem(at: documents.appending(path: "Household.veritas"))
			library.workingCopies.all().forEach { library.workingCopies.remove(id: $0.id) }
		}
	}

	@Test func aDraftGivenUpAfterAFailedSaveLeavesNothing() async throws {
		defer { cleanUp() }
		let draft = try await library.readActualZip(smallZip)
		let refused = try locked().appending(path: "Small.veritas")
		_ = try? await draft.save(to: refused)
		await draft.discard()
		#expect(try workingCopies.isEmpty && saved.isEmpty)
	}

	@Test func theNextLaunchTakesAwayADraftAQuitLeftAndKeepsWhatWasSaved() async throws {
		defer { cleanUp() }
		let kept = documents.appending(path: "Kept.veritas")
		await (try await library.importActualZip(smallZip, saveAs: kept)).close()
		let left = try await library.readActualZip(smallZip)
		await left.session.close()
		#expect(try workingCopies.count == 2)
		await library.recoverUnsavedWork()
		#expect(try workingCopies == library.workingCopies.all().map(\.id), "only the saved budget's")
		let reopened = try await library.open(document: kept)
		#expect(try await !reopened.overview().accounts.isEmpty)
		await reopened.close()
	}

	@Test func aDraftThatsOpenIsNotTakenAway() async throws {
		defer { cleanUp() }
		let draft = try await library.readActualZip(smallZip)
		library.workingCopies.removeDrafts()
		#expect(try workingCopies.count == 1)
		await draft.discard()
	}
}
