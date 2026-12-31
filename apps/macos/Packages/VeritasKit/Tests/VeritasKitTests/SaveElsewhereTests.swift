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
	@Test func savingInANewFolderNeverAsksToWatchIt() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let (model, panels, _) = try await budgetInTheTrash()
		let away = scratch.appending(path: "Away", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: away, withIntermediateDirectories: true)
		panels.savesElsewhereAt = away.appending(path: "Household.veritas")
		await model.saveElsewhere()
		#expect(model.trouble == nil && model.alert == nil)
		#expect(model.overview.map { FolderGrants.holds(away, $0.document) } == true)
		#expect(panels.foldersAsked.isEmpty && model.canWatchFolder, "it can still be chosen")

		await model.chooseFolderToWatch()
		#expect(model.watchedFolderName == "Away")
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
	@Test func puttingBackNeverReplacesAFileThatTookItsPlace() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let (model, panels, binned) = try await budgetInTheTrash()
		let home = document("Household")
		await (try await library.createBudget(Self.named("Cabin"), saveAs: home)).close()
		let theirs = try Data(contentsOf: home)

		await model.putBackDocument()
		#expect(model.alert != nil)
		#expect(model.trouble?.notice == .inTrash(name: "Household"), "the question stays")
		#expect(try Data(contentsOf: home) == theirs)
		#expect(FileManager.default.fileExists(atPath: binned.path(percentEncoded: false)))
		model.alert = nil

		let chosen = document("Household, moved")
		panels.savesElsewhereAt = chosen
		await model.saveElsewhere()
		#expect(model.alert == nil && model.trouble == nil)
		await model.closeBudget()
		#expect(try Data(contentsOf: home) == theirs)
		#expect(try await accounts(in: chosen).contains("Rainy day"))
	}

	@MainActor
	@Test func anotherBudgetsFilePutInPlaceOfThisOneIsNeverWrittenOver() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household"), cabin = document("Cabin")
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		await (try await library.createBudget(Self.named("Cabin"), saveAs: cabin)).close()
		let theirs = try Data(contentsOf: cabin)
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: ScratchPanels(folder: scratch))
		await model.openDocument(file)
		let session = try #require(model.session as? CoreBudgetSession)

		try FileManager.default.removeItem(at: file)
		try FileManager.default.moveItem(at: cabin, to: file)
		_ = try await session.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 0), loan: nil)
		_ = await session.saveDocument()
		await model.refresh()
		#expect(model.conflict != nil || model.trouble != nil, "the window asks before anything else")
		await model.retrySave()
		_ = await session.saveDocument()
		#expect(try Data(contentsOf: file) == theirs, "Try Again doesn't write over it either")
		await model.closeBudget()
		#expect(try Data(contentsOf: file) == theirs)

		await model.openDocument(file)
		#expect(model.trouble?.notice == .replaced(name: "Household"))
		#expect(try await model.session?.accounts().accounts.map(\.name).contains("Rainy day") == true, "its changes are in no file yet")
		await model.closeBudget()
		#expect(try Data(contentsOf: file) == theirs)
	}

	/// The other budget comes from another Mac, so this one has no working copy of it.
	@MainActor
	@Test func aBudgetThisMacNeverOpenedInPlaceOfThisOneIsNotAVersionOfIt() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household"), kept = document("Household, kept")
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		let otherMac = CoreBudgetLibrary(workingCopies: scratch.appending(path: "Other Mac", directoryHint: .isDirectory), device: "Other Mac")
		let theirs = document("Cabin")
		await (try await otherMac.createBudget(Self.named("Cabin"), saveAs: theirs)).close()
		let bytes = try Data(contentsOf: theirs)
		let panels = ScratchPanels(folder: scratch)
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: panels)
		await model.openDocument(file)
		let session = try #require(model.session as? CoreBudgetSession)
		_ = try await session.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 0), loan: nil)
		try FileManager.default.removeItem(at: file)
		try FileManager.default.moveItem(at: theirs, to: file)
		_ = await session.saveDocument()
		await model.refresh()
		#expect(model.trouble?.notice == .replaced(name: "Household") && model.conflict == nil)
		await model.closeBudget()

		await model.openDocument(file)
		#expect(model.trouble?.notice == .replaced(name: "Household") && model.conflict == nil, "its changes are in no file yet")
		panels.savesElsewhereAt = kept
		await model.saveElsewhere()
		#expect(model.alert == nil && model.trouble == nil)
		await model.closeBudget()
		#expect(try await accounts(in: kept).contains("Rainy day"))
		#expect(try Data(contentsOf: file) == bytes)

		await model.openDocument(file)
		#expect(model.trouble == nil && model.conflict == nil && model.pendingCopy == nil)
		#expect(try await model.session?.accounts().accounts.map(\.name).contains("Rainy day") == false, "the file opens as the budget it is")
		await model.closeBudget()
	}

	@MainActor
	@Test func aSaveSomewhereElseThatFailsKeepsAskingAndLosesNothing() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let files = FaultyFiles()
		let library = CoreBudgetLibrary(workingCopies: scratch.appending(path: "Faulty", directoryHint: .isDirectory), files: files, device: "Test Mac")
		let (model, panels, binned) = try await budgetInTheTrash(library: library)
		try FileManager.default.removeItem(at: binned)
		await model.retrySave(quietly: true)
		let chosen = document("Household, moved")
		panels.savesElsewhereAt = chosen
		files.beforeSwap = { throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError) }

		await model.saveElsewhere()
		#expect(model.alert != nil)
		#expect(model.trouble?.notice == .deleted(name: "Household") && model.trouble?.isCleared == false)
		#expect(!FileManager.default.fileExists(atPath: chosen.path(percentEncoded: false)))

		model.alert = nil
		files.beforeSwap = nil
		await model.saveElsewhere()
		#expect(model.alert == nil && model.trouble == nil)
		await model.closeBudget()
		#expect(try await accounts(in: chosen, on: library).contains("Rainy day"))
	}

	@MainActor
	@Test func openingAnotherBudgetNeverClosesADeletedOneWithoutAsking() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let cabin = document("Cabin")
		await (try await library.createBudget(Self.named("Cabin"), saveAs: cabin)).close()
		let (model, _, binned) = try await budgetInTheTrash()
		try FileManager.default.removeItem(at: binned)
		await model.retrySave(quietly: true)
		try #require(model.trouble?.isDeleted == true)

		let ways: [(String, @MainActor @Sendable () async -> Void)] = [
			("Finder and Open Other", { await model.openDocument(cabin) }),
			("Open Budget and Open Recent", { await model.openListedBudget(RecentBudgets.Entry(name: "Cabin", document: cabin)) }),
			("the switcher", { await model.switchTo(RecentBudgets.Entry(name: "Cabin", document: cabin)) }),
			("a copy", { await model.openAsCopy(PendingCopy(document: cabin, original: "Cabin", settings: cabin)) }),
			("one another Mac has open", { await model.openLeased(PendingLease(document: cabin, device: "Test Mac 2", since: .now), mode: .readOnly) }),
			("an import", {
				await model.importActualZip(RealBudget.fixture("small"))
				#expect(model.onboarding?.step == .save && model.onboarding?.saveFailure == nil, "the import is still there to save")
				model.onboarding?.close()
			}),
			("a new budget", { await model.createBudget(Self.named("Cabin 3")) })
		]
		for (way, open) in ways {
			let opening = Task { await open() }
			await eventually { model.isAskingToReplaceDeleted }
			#expect(model.isAskingToReplaceDeleted, "\(way) asks first")
			model.answerReplacingDeleted(false)
			await opening.value
			let names = try await model.session?.accounts().accounts.map(\.name) ?? []
			#expect(names.contains("Rainy day"), "\(way): Cancel keeps it open")
			#expect(model.trouble?.isDeleted == true && model.phase == .open && model.alert == nil, "\(way)")
		}

		let opening = Task { await model.openDocument(cabin) }
		await eventually { model.isAskingToReplaceDeleted }
		model.answerReplacingDeleted(true)
		await opening.value
		#expect(try await model.session?.accounts().accounts.map(\.name) == ["Cottage fund"], "Close Budget opens the other one")
		#expect(model.trouble == nil && !model.isAskingToReplaceDeleted)
		await model.closeBudget()
	}

	@MainActor
	@Test func agreeingOnceIsEnoughForANewBudgetAndTheNextDeletedOneAsksAgain() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let (model, _, binned) = try await budgetInTheTrash()
		// The window hasn't looked since the Trash was emptied.
		try FileManager.default.removeItem(at: binned)
		for name in ["Cabin", "Boat"] {
			let making = Task { await model.createBudget(Self.named(name)) }
			await eventually { model.isAskingToReplaceDeleted }
			#expect(model.isAskingToReplaceDeleted, "\(name)")
			model.answerReplacingDeleted(true)
			await making.value
			#expect(!model.isAskingToReplaceDeleted && model.trouble == nil && model.overview?.name == name)
			let file = try #require(model.overview?.document), gone = trash.appending(path: "\(name).veritas")
			let session = try #require(model.session as? CoreBudgetSession)
			try FileManager.default.moveItem(at: file, to: gone)
			_ = try await session.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 0), loan: nil)
			_ = await session.saveDocument()
			await model.refresh()
			#expect(model.trouble != nil)
			try FileManager.default.removeItem(at: gone)
		}
		await model.closeBudget()
	}

	@MainActor
	@Test func quittingAsksAboutADeletedBudgetEveryTime() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let (model, _, binned) = try await budgetInTheTrash()
		#expect(await model.agreesToQuit() && !model.isAskingToReplaceDeleted, "the Trash still has it, so nothing is lost")
		#expect(model.wasInTrash && !model.asksBeforeQuitting, "so a logout isn't called off to ask")
		try FileManager.default.removeItem(at: binned)
		await model.retrySave(quietly: true)
		#expect(!model.wasInTrash && model.asksBeforeQuitting, "the Trash was emptied")
		for agrees in [false, true, true] {
			let quitting = Task { await model.agreesToQuit() }
			await eventually { model.isAskingToReplaceDeleted }
			#expect(model.isAskingToReplaceDeleted)
			model.answerReplacingDeleted(agrees)
			#expect(await quitting.value == agrees)
			#expect(model.phase == .open && model.trouble?.isDeleted == true, "another window may keep Veritas open")
		}
		await model.closeBudget()
		#expect(!model.asksBeforeQuitting)
	}

	private static func named(_ name: String) -> NewBudget {
		NewBudget(
			name: name, currencyCode: "USD", numberStyle: .commaDot,
			accounts: [StartingAccount(name: "Cottage fund", type: .checking, balance: 5_000)],
			hasRetirementPlan: false, hasHealthSavingsAccount: false
		)
	}

	private func accounts(in file: URL, on library: CoreBudgetLibrary? = nil) async throws -> [String] {
		let saved = try await (library ?? self.library).open(document: file, mode: .readOnly)
		let names = try await saved.accounts().accounts.map(\.name)
		await saved.close()
		return names
	}

	@MainActor
	private func budgetInTheTrash(library: CoreBudgetLibrary? = nil) async throws -> (model: WorkspaceModel, panels: ScratchPanels, binned: URL) {
		let library = library ?? self.library
		let file = document("Household"), binned = trash.appending(path: "Household.veritas")
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		let panels = ScratchPanels(folder: scratch)
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: panels)
		await model.openDocument(file)
		try FileManager.default.moveItem(at: file, to: binned)
		let session = try #require(model.session as? CoreBudgetSession)
		_ = try await session.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 0), loan: nil)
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
