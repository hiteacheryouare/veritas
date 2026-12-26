import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Where the budget goes when its file can't be saved: the place a person chooses always wins,
/// a place that can't be used says why, and an emptied Trash is noticed.
struct SaveElsewhereTests {
	private let scratch: URL
	private let trash: URL
	private let library: CoreBudgetLibrary

	init() throws {
		let made = URL.temporaryDirectory.appending(path: "veritas-elsewhere-\(UUID().uuidString)", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
		let real = try #require(realpath(made.path(percentEncoded: false), nil))
		defer { free(real) }
		scratch = URL(filePath: String(cString: real), directoryHint: .isDirectory)
		trash = scratch.appending(path: ".Trash", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
		library = CoreBudgetLibrary(workingCopies: scratch.appending(path: "WorkingCopies", directoryHint: .isDirectory), files: SystemDocumentFiles(), device: "Test Mac")
	}

	private static let household = NewBudget(
		name: "Household", currencyCode: "USD", numberStyle: .commaDot,
		accounts: [StartingAccount(name: "Checking", type: .checking, balance: 120_000)],
		hasRetirementPlan: false, hasHealthSavingsAccount: false
	)

	private func document(_ name: String) -> URL { scratch.appending(path: "\(name).veritas") }

	@Test func aSaveAlreadyUnderWayNeverTakesThePlaceAPersonChose() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household"), chosen = document("Household, moved")
		let session = try #require(try await library.createBudget(Self.household, saveAs: file) as? CoreBudgetSession)
		let binding = try #require(await session.document?.saver.binding)
		let copy = HeldWrite(session)
		let bindings = scratch.appending(path: "Bindings", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: bindings.appending(path: binding.id), withIntermediateDirectories: true)
		let saver = DocumentSaver(binding: binding, store: BindingStore(root: bindings), files: SystemDocumentFiles(), copy: copy)

		copy.holds = true
		let quiet = Task { await saver.save() }
		await eventually { copy.isHeld }
		let choosing = Task { await saver.move(to: chosen) }
		try await Task.sleep(for: .milliseconds(50))
		copy.release()
		guard case .saved = await quiet.value else { Issue.record("the drive was back, so the quiet save landed"); return }
		await choosing.value

		guard case .saved = await saver.save() else { Issue.record("the save goes to the chosen place"); return }
		#expect(FileManager.default.fileExists(atPath: chosen.path(percentEncoded: false)))
		#expect(DocumentOpening.sameFile(await saver.documentURL, chosen), "and later saves follow it there")
		await session.close()
	}

	@MainActor
	@Test func savingIntoTheTrashSaysWhyAndLeavesTheBudgetWhereItWas() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let (model, panels, _) = try await budgetInTheTrash()
		let binned = trash.appending(path: "Household, again.veritas")
		panels.savesElsewhereAt = binned
		await model.saveElsewhere()
		#expect(model.alert?.message == DocumentWords.saveAsInTrash)
		#expect(!FileManager.default.fileExists(atPath: binned.path(percentEncoded: false)))
		#expect(model.trouble?.notice == .inTrash(name: "Household"), "the question stays, about the same file")
		#expect(model.trouble?.state?.canPutBack == true)
		model.alert = nil

		let chosen = document("Household, moved")
		panels.savesElsewhereAt = chosen
		await model.saveElsewhere()
		#expect(model.alert == nil && model.trouble == nil)
		#expect(model.overview.map { DocumentOpening.sameFile($0.document, chosen) } == true)
		await model.closeBudget()
	}

	@MainActor
	@Test func emptyingTheTrashDuringTheTakeoverChangesWhatItSays() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let (model, panels, binned) = try await budgetInTheTrash()
		try FileManager.default.removeItem(at: binned)
		await model.retrySave(quietly: true)
		#expect(model.trouble?.notice == .deleted(name: "Household"))
		#expect(model.trouble?.state?.canPutBack == false, "there's nothing to put back")
		#expect(model.trouble?.asksBeforeClosing == true)

		let chosen = document("Household, moved")
		panels.savesElsewhereAt = chosen
		await model.saveElsewhere()
		#expect(model.alert == nil && model.trouble == nil)
		await model.closeBudget()
		let saved = try await library.open(document: chosen, mode: .readOnly)
		#expect(try await saved.accounts().accounts.map(\.name).contains("Rainy day"), "nothing was lost")
		await saved.close()
	}

	@MainActor
	@Test func putBackAfterTheTrashWasEmptiedNoticesItAtOnce() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let (model, _, binned) = try await budgetInTheTrash()
		try FileManager.default.removeItem(at: binned)
		await model.putBackDocument()
		#expect(model.alert != nil)
		#expect(model.trouble?.notice == .deleted(name: "Household"))
		await model.closeBudget()
	}

	@MainActor
	private func budgetInTheTrash() async throws -> (model: WorkspaceModel, panels: ScratchPanels, binned: URL) {
		let file = document("Household"), binned = trash.appending(path: "Household.veritas")
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		let panels = ScratchPanels(folder: scratch)
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: panels)
		await model.openDocument(file)
		let session = try #require(model.session as? CoreBudgetSession)
		_ = try await session.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 0), loan: nil)
		try FileManager.default.moveItem(at: file, to: binned)
		_ = await session.saveDocument()
		await model.refresh()
		#expect(model.trouble?.notice == .inTrash(name: "Household"))
		return (model, panels, binned)
	}
}

/// The real core's working copy, whose next write waits until the test lets it go.
private final class HeldWrite: DocumentWorkingCopy, @unchecked Sendable {
	private let core: any DocumentWorkingCopy
	private let held = Locked<CheckedContinuation<Void, Never>?>(nil)
	private let holding = Locked(false)

	init(_ core: any DocumentWorkingCopy) { self.core = core }

	var holds: Bool {
		get { holding.value }
		set { holding.set(newValue) }
	}
	var isHeld: Bool { held.value != nil }

	func release() {
		holding.set(false)
		held.value?.resume()
		held.set(nil)
	}

	func writeDocument(to url: URL, device: String) async throws -> DocumentHeader {
		if holds { await withCheckedContinuation { held.set($0) } }
		return try await core.writeDocument(to: url, device: device)
	}
	func recordSaved(_ header: DocumentHeader) async throws { try await core.recordSaved(header) }
	func renamed(to name: String) async throws { try await core.renamed(to: name) }
}
