import Foundation
import Testing
import VeritasCore
import VeritasTestSupport
@testable import VeritasKit

/// Runs the real core against fixtures/synthetic/small.zip, saving each
/// budget as a `.veritas` file in a scratch folder.
struct CoreBudgetLibraryTests {
	let scratch: URL
	let documents: URL
	let library: CoreBudgetLibrary
	/// No timed save happens unless a test moves this clock.
	let clock = ManualSaveClock()

	init() throws {
		scratch = URL.temporaryDirectory.appending(path: "veritas-kit-\(UUID().uuidString)", directoryHint: .isDirectory)
		documents = scratch.appending(path: "Documents", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
		library = CoreBudgetLibrary(workingCopies: scratch.appending(path: "WorkingCopies", directoryHint: .isDirectory), device: "Test Mac", clock: clock.save)
	}

	private var smallZip: URL {
		URL(filePath: #filePath)
			.deletingLastPathComponent()
			.appending(path: "../../../../../../fixtures/synthetic/small.zip")
			.standardizedFileURL
	}

	private func document(_ name: String) -> URL {
		documents.appending(path: "\(name).veritas")
	}

	private var bindings: [DocumentBinding] {
		library.workingCopies.all()
	}

	private func header(of url: URL) throws -> DocumentHeader {
		guard case .valid(let header) = try readDocumentHeader(path: url.path(percentEncoded: false)) else {
			throw DocumentError.refused("\(url.lastPathComponent) isn't a Veritas document")
		}
		return header
	}

	private static let household = NewBudget(
		name: "Household", currencyCode: "USD", numberStyle: .commaDot,
		accounts: [StartingAccount(name: "Checking", type: .checking, balance: 214_018)],
		hasRetirementPlan: false, hasHealthSavingsAccount: false
	)

	@Test func importingAnActualZipSavesTheBudgetToTheChosenFile() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Small")
		let session = try await library.importActualZip(smallZip, saveAs: file)
		let overview = try await session.overview()
		#expect(overview.readOnly == nil)
		#expect(!overview.canUndo && !overview.canRedo)
		#expect(overview.document == file)
		#expect(overview.name == "Small", "the budget goes by its file's name")
		let saved = try header(of: file)
		#expect(bindings.map(\.lastGeneration) == [saved.generation])
		#expect(bindings.map(\.budgetID) == [saved.budgetId])
		await session.close()
		#expect(bindings.map(\.closedCleanly) == [true])
	}

	@MainActor
	@Test func anImportedBudgetIsThereTheNextTimeTheAppOpens() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let suite = TestDefaults.suite("veritas-relaunch-tests")
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		defaults.removePersistentDomain(forName: suite)
		let panels = ScratchPanels(folder: documents)
		let before = WorkspaceModel(library: library, recents: RecentBudgets(defaults: defaults), format: MoneyFormat(), panels: panels)
		await before.importActualZip(smallZip)
		let imported = try #require(before.overview)
		#expect(panels.asked == ["small.veritas"], "the save panel asked first, named after the zip")
		await before.closeBudget()

		let afterRelaunch = WorkspaceModel(library: library, recents: RecentBudgets(defaults: defaults), format: MoneyFormat(), panels: panels)
		await afterRelaunch.reopenMostRecent()
		let reopened = try #require(afterRelaunch.overview, "the budget opens again, without a second import")
		#expect(reopened.document == imported.document)
		#expect(reopened.accounts.map(\.name) == imported.accounts.map(\.name))
		#expect(reopened.readOnly == nil, "the closed window let the budget go")
		#expect(bindings.count == 1, "the same working copy, not a second one")
		await afterRelaunch.closeBudget()
	}

	@MainActor
	@Test func aFileOpenedWithOpenOtherIsInTheRecentList() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		let suite = TestDefaults.suite("veritas-open-other-tests")
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		defaults.removePersistentDomain(forName: suite)
		let recents = RecentBudgets(defaults: defaults)
		let model = WorkspaceModel(library: library, recents: recents, format: MoneyFormat(), panels: ScratchPanels(folder: documents, toOpen: file))
		await model.openOther()
		#expect(model.phase == .open)
		#expect(recents.entries.map(\.name) == ["Household"], "named for the file, as the sheet's row is")
		#expect(recents.entries.map(\.document) == [file])
		await model.closeBudget()
	}

	@MainActor
	@Test func cancellingTheSavePanelMakesNothing() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: Cancelling())
		await model.createBudget(Self.household)
		await model.importActualZip(smallZip)
		#expect(model.phase == .empty)
		#expect(model.alert == nil)
		#expect(bindings.isEmpty)
	}

	@Test func aSecondWindowOnTheSameBudgetIsReadOnly() async throws {
		// R-REL-6
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Small")
		let first = try await library.importActualZip(smallZip, saveAs: file)
		let second = try await library.open(document: file)
		#expect(try await second.overview().readOnly == .openElsewhere)
		await second.close()
		await first.close()
		let reopened = try await library.open(document: file)
		#expect(try await reopened.overview().readOnly == nil)
		await reopened.close()
		#expect(bindings.count == 1)
	}

	@Test func aZipThatIsntABudgetFailsWithTheCoresErrorAndLeavesNothing() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let notABudget = scratch.appending(path: "notes.zip")
		try Data("not a zip".utf8).write(to: notABudget)
		let file = document("Notes")
		await #expect {
			_ = try await library.importActualZip(notABudget, saveAs: file)
		} throws: { error in
			guard let error = error as? FfiError else { return false }
			switch error {
			case .NotAnActualBudget, .Io: return true
			default: return false
			}
		}
		#expect(!FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
		#expect(bindings.isEmpty)
	}

	@Test func theSidebarShowsTheCoresAccountGroups() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let session = try await library.importActualZip(smallZip, saveAs: document("Small"))
		let overview = try await session.overview()
		#expect(!overview.accounts.isEmpty)
		#expect(overview.accountGroups.allSatisfy { !$0.accounts.isEmpty })
		#expect(Set(overview.accountGroups.map(\.name)).isSubset(of: ["Cash", "Credit", "Investments & other assets", "Loans"]))
		for group in overview.accountGroups {
			#expect(group.isLiability == ["Credit", "Loans"].contains(group.name), "\(group.name): ST-9.1 places Credit and Loans as liabilities")
		}
		await session.close()
	}

	@Test func anExportedZipImportsAgainWithTheSameAccounts() async throws {
		// R-IO-2
		defer { try? FileManager.default.removeItem(at: scratch) }
		let session = try await library.importActualZip(smallZip, saveAs: document("Small"))
		#expect(session.canExport)
		let before = try await session.overview().accounts
		let zip = scratch.appending(path: "export.zip")
		_ = try await session.exportActualZip(to: zip)
		await session.close()
		#expect(FileManager.default.fileExists(atPath: zip.path(percentEncoded: false)))
		let again = try await library.importActualZip(zip, saveAs: document("Again"))
		#expect(try await again.overview().accounts == before)
		await again.close()
		#expect(Set(bindings.map(\.budgetID)).count == 2, "an import is a budget of its own")
	}

	@Test func aNewBudgetOpensWithItsAccountsInTheirGroups() async throws {
		// R-IO-0, D56, ST-9.2
		defer { try? FileManager.default.removeItem(at: scratch) }
		let budget = NewBudget(
			name: "Household", currencyCode: "USD", numberStyle: .commaDot,
			accounts: [
				StartingAccount(name: "Checking", type: .checking, balance: 214_018),
				StartingAccount(name: "Visa", type: .creditCard, balance: 61_233),
				StartingAccount(name: "Car loan", type: .loan, balance: 980_000)
			],
			hasRetirementPlan: true, hasHealthSavingsAccount: false
		)
		let session = try await library.createBudget(budget, saveAs: document("Household"))
		let overview = try await session.overview()
		#expect(overview.name == "Household")
		let groups = Dictionary(uniqueKeysWithValues: overview.accountGroups.map { group in (group.name, group.accounts.map(\.name)) })
		#expect(groups["Cash"] == ["Checking"])
		#expect(groups["Credit"] == ["Visa"])
		#expect(groups["Loans"] == ["Car loan"])
		#expect(groups["Investments & other assets"]?.count == 1, "the 401(k)")
		let loan = try #require(overview.accounts.first { $0.name == "Car loan" })
		let card = try #require(overview.accounts.first { $0.name == "Visa" })
		#expect(overview.isLoan(loan.id) && !overview.isLoan(card.id) && !overview.isLoan("gone"), "ST-9.10: only a loan's graph is turned over")
		#expect(overview.accountGroups.filter(\.isLoans).map(\.name) == ["Loans"])
		// ST-9.1: the core places Credit and Loans as liabilities; the balance graph reads this.
		let liability = Dictionary(uniqueKeysWithValues: overview.accountGroups.map { ($0.name, $0.isLiability) })
		#expect(liability["Loans"] == true, "a loan is a liability")
		#expect(liability["Credit"] == true, "a card is a liability")
		#expect(liability["Cash"] == false)
		#expect(liability["Investments & other assets"] == false)
		let balances = Dictionary(uniqueKeysWithValues: overview.accounts.map { ($0.name, $0.balance) })
		#expect(balances["Checking"] == 214_018)
		#expect(balances["Visa"] == -61_233)
		#expect(balances["Car loan"] == -980_000)
		await session.close()
	}

	@Test func aNewBudgetIsNamedForTheFileThePersonChose() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let session = try await library.createBudget(Self.household, saveAs: document("Our money"))
		#expect(try await session.overview().name == "Our money")
		await session.close()
	}

	@Test func aCancelledImportStopsAndLeavesNothingBehind() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let library = library
		let smallZip = smallZip
		let file = document("Small")
		let task = Task {
			while !Task.isCancelled { await Task.yield() }
			return try await library.importActualZip(smallZip, saveAs: file)
		}
		task.cancel()
		await #expect {
			_ = try await task.value
		} throws: { error in
			guard case FfiError.Cancelled = error else { return false }
			return true
		}
		#expect(!FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
		#expect(bindings.isEmpty)
	}

	@Test func anEditIsSavedToTheFileAndAnotherMacLoadsIt() async throws {
		// R-REL-1
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let session = try await library.createBudget(Self.household, saveAs: file)
		let created = try header(of: file)
		_ = try await session.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 5_000), loan: nil)
		await session.close()
		let saved = try header(of: file)
		#expect(saved.generation != created.generation, "closing saved the edit")
		#expect(saved.lineage.contains(created.generation))
		#expect(saved.savedBy == "Test Mac")

		let elsewhere = CoreBudgetLibrary(workingCopies: scratch.appending(path: "OtherMac", directoryHint: .isDirectory), device: "Other Mac", clock: clock.save)
		let opened = try await elsewhere.open(document: file)
		#expect(try await opened.overview().accounts.map(\.name).contains("Rainy day"))
		await opened.close()
		#expect(try header(of: file).generation == saved.generation, "opening and closing with nothing changed writes nothing")
	}

	@Test func autosaveWaitsForAQuietMomentThenSaves() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let session = try #require(try await library.createBudget(Self.household, saveAs: file) as? CoreBudgetSession)
		let created = try header(of: file)
		_ = try await session.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 5_000), loan: nil)
		#expect(try header(of: file).generation == created.generation, "not saved the moment it changed")
		let autosave = try #require(session.document?.autosave)
		await eventually { await autosave.hasUnsaved }
		clock.advance(by: .milliseconds(1_500))
		try await Task.sleep(for: .milliseconds(300))
		#expect(try header(of: file).generation == created.generation, "not before 2 quiet seconds")
		clock.advance(by: .seconds(1))
		try await eventually { try header(of: file).generation != created.generation }
		#expect(try header(of: file).generation != created.generation, "saved once 2 seconds passed after the last commit")
		await session.close()
	}

	@Test func aFinderCopyAsksFirstThenBecomesASeparateBudget() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let original = document("Household")
		let session = try await library.createBudget(Self.household, saveAs: original)
		await session.close()
		let copy = document("Household copy")
		try FileManager.default.copyItem(at: original, to: copy)

		await #expect {
			_ = try await library.open(document: copy)
		} throws: { $0.isCopy(of: "Household") }
		#expect(DocumentError.copyOf(name: "Household", settings: original).message == "This is a copy of Household, so it opens as a separate budget.")
		let separate = try await library.openCopy(document: copy)
		await separate.close()
		let copied = try header(of: copy)
		#expect(copied.budgetId != (try header(of: original)).budgetId, "the copy has an id of its own, written to its file")
		#expect(Set(bindings.map(\.budgetID)) == [try header(of: original).budgetId, copied.budgetId])
	}

	@Test func aFileChangedElsewhereStopsSavingAndIsNeverOverwritten() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let here = try #require(try await library.createBudget(Self.household, saveAs: file) as? CoreBudgetSession)

		let elsewhere = CoreBudgetLibrary(workingCopies: scratch.appending(path: "OtherMac", directoryHint: .isDirectory), device: "Other Mac", clock: clock.save)
		let other = try await elsewhere.open(document: file)
		_ = try await other.createAccount(NewAccount(name: "From the other Mac", kind: .checking, startingBalance: 0), loan: nil)
		await other.close()
		let theirs = try Data(contentsOf: file)

		_ = try await here.createAccount(NewAccount(name: "From this Mac", kind: .checking, startingBalance: 0), loan: nil)
		let outcome = await here.saveDocument()
		#expect(outcome == .stopped(.changedOnDisk(name: "Household")))
		#expect(try await here.overview().documentNotice == .changedOnDisk(name: "Household"))
		#expect(DocumentNotice.changedOnDisk(name: "Household").message == "Something else changed Household.veritas, so we stopped saving to it.")
		await here.close()
		#expect(try Data(contentsOf: file) == theirs, "the other Mac's save is still there, byte for byte")

		let reopened = try await library.open(document: file)
		#expect(try await reopened.overview().documentNotice == .changedOnDisk(name: "Household"), "a relaunch still won't save over it")
		await reopened.close()
		#expect(try Data(contentsOf: file) == theirs)
	}

	@Test func aSaveThatLandedBeforeACrashIsAdoptedOnRelaunch() async throws {
		// The kill between the swap and the binding update, behind the files seam.
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let root = scratch.appending(path: "WorkingCopies", directoryHint: .isDirectory)
		let files = FaultyFiles()
		let crashing = CoreBudgetLibrary(workingCopies: root, files: files, device: "Test Mac", clock: clock.save)
		let session = try #require(try await crashing.createBudget(Self.household, saveAs: file) as? CoreBudgetSession)
		files.afterSwap = { throw Killed() }
		_ = try await session.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 5_000), loan: nil)
		_ = await session.saveDocument()
		await session.close()
		let landed = try header(of: file)
		let stranded = try #require(library.workingCopies.all().first)
		#expect(stranded.pendingGeneration == landed.generation, "the swap landed; the binding never heard")
		#expect(stranded.lastGeneration != landed.generation)
		#expect(!stranded.closedCleanly)

		let relaunched = try await library.open(document: file)
		let binding = try #require(bindings.first)
		#expect(binding.pendingGeneration == nil)
		#expect(try await relaunched.overview().documentNotice == nil, "not taken for a change from elsewhere")
		#expect(try await relaunched.overview().accounts.map(\.name).contains("Rainy day"))
		await relaunched.close()
		let after = try #require(bindings.first)
		#expect(after.lastGeneration == (try header(of: file)).generation)
		#expect(try header(of: file).lineage.contains(landed.generation))
	}

	@Test func a513AfterTheSwapIsTheSaveLanding() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let files = FaultyFiles()
		let library = CoreBudgetLibrary(workingCopies: scratch.appending(path: "WorkingCopies", directoryHint: .isDirectory), files: files, device: "Test Mac", clock: clock.save)
		let session = try #require(try await library.createBudget(Self.household, saveAs: file) as? CoreBudgetSession)
		files.afterSwap = { throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError) }
		files.faultsLeft = 1
		_ = try await session.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 0), loan: nil)
		let outcome = await session.saveDocument()
		let onDisk = try header(of: file)
		#expect(outcome == .saved(generation: onDisk.generation))
		#expect(files.swaps == 2, "the create's save and this one: no retry")
		#expect(library.workingCopies.all().first?.lastGeneration == onDisk.generation)
		await session.close()
	}

	@Test func a513BeforeTheSwapIsRetriedOnceFromAFreshCopy() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let files = FaultyFiles()
		let library = CoreBudgetLibrary(workingCopies: scratch.appending(path: "WorkingCopies", directoryHint: .isDirectory), files: files, device: "Test Mac", clock: clock.save)
		let session = try #require(try await library.createBudget(Self.household, saveAs: file) as? CoreBudgetSession)
		files.beforeSwap = { throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError) }
		files.faultsLeft = 1
		_ = try await session.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 0), loan: nil)
		let outcome = await session.saveDocument()
		let onDisk = try header(of: file)
		#expect(outcome == .saved(generation: onDisk.generation))
		#expect(files.swaps == 2, "the create's save and the retry")
		await session.close()
	}

	@Test func deletingMovesTheFileToTheTrashAndRemovesTheWorkingCopy() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let files = FaultyFiles(trash: scratch.appending(path: "Trash", directoryHint: .isDirectory))
		let library = CoreBudgetLibrary(workingCopies: scratch.appending(path: "WorkingCopies", directoryHint: .isDirectory), files: files, device: "Test Mac", clock: clock.save)
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		try await library.trashBudget(document: file)
		#expect(!FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
		#expect(files.trashed == [file])
		#expect(library.workingCopies.all().isEmpty)
	}

	@Test func deletingForgetsTheSettingsWhileTheWorkingCopyIsStillThere() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let files = FaultyFiles(trash: scratch.appending(path: "Trash", directoryHint: .isDirectory))
		let library = CoreBudgetLibrary(workingCopies: scratch.appending(path: "WorkingCopies", directoryHint: .isDirectory), files: files, device: "Test Mac", clock: clock.save)
		let settings = InMemoryBudgetSettings()
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		settings.setPins([.goal(id: "g")], for: file)
		settings.setBackupSchedule(.weekly, for: file)
		let left = Leftovers()
		settings.onForget = { _ in left.workingCopies.append(library.workingCopies.all().count) }

		try await library.trashBudget(document: file, settings: settings)
		#expect(Set(left.workingCopies) == [1], "a crash here leaves no settings for the next Household")
		#expect(library.workingCopies.all().isEmpty)
		#expect(settings.pins(for: file).isEmpty && settings.backupSchedule(for: file) == .daily)
	}

	@Test func aFileInTheTrashIsntOpenedOrSavedTo() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let files = FaultyFiles()
		let library = CoreBudgetLibrary(workingCopies: scratch.appending(path: "WorkingCopies", directoryHint: .isDirectory), files: files, device: "Test Mac", clock: clock.save)
		let session = try #require(try await library.createBudget(Self.household, saveAs: file) as? CoreBudgetSession)
		let before = try Data(contentsOf: file)
		files.inTrash = true
		_ = try await session.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 0), loan: nil)
		#expect(await session.saveDocument() == .stopped(.inTrash(name: "Household")))
		await session.close()
		#expect(try Data(contentsOf: file) == before)
		await #expect(throws: DocumentError.refused("Household.veritas is in the Trash. Move it out of the Trash to open it.")) {
			_ = try await library.open(document: file)
		}
	}

	@Test func aFileThrownAwayGoesBackWhereItWasAndCatchesUp() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let trash = scratch.appending(path: ".Trash", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
		let session = try #require(try await library.createBudget(Self.household, saveAs: file) as? CoreBudgetSession)
		try FileManager.default.moveItem(at: file, to: trash.appending(path: "Household.veritas"))
		_ = try await session.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 0), loan: nil)
		_ = try await session.createAccount(NewAccount(name: "Travel fund", kind: .checking, startingBalance: 0), loan: nil)
		#expect(await session.saveDocument() == .stopped(.inTrash(name: "Household")))
		let stopped = try await session.overview()
		#expect(stopped.saveState?.canPutBack == true)
		#expect(stopped.saveState?.unsavedChanges == 2)

		try await session.putBackDocument()
		#expect(try await session.overview().documentNotice == nil)
		await session.close()
		let reopened = try await library.open(document: file)
		#expect(Set(try await reopened.overview().accounts.map(\.name)).isSuperset(of: ["Rainy day", "Travel fund"]))
		await reopened.close()
	}

	/// The window clears by itself once saving works, and says so until it's read.
	@Test @MainActor func aSaveThatFailsFillsTheWindowUntilItWorksAgain() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let files = FaultyFiles()
		let library = CoreBudgetLibrary(workingCopies: scratch.appending(path: "WorkingCopies", directoryHint: .isDirectory), files: files, device: "Test Mac", clock: clock.save)
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		let model = WorkspaceModel(library: library, format: MoneyFormat())
		await model.openDocument(file)
		let session = try #require(model.session)
		#expect(model.trouble == nil)

		files.beforeSwap = { throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError) }
		_ = try await session.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 0), loan: nil)
		await session.retrySave()
		await model.refresh()
		let trouble = try #require(model.trouble)
		#expect(trouble.state?.unsavedChanges == 1)
		#expect(trouble.triedAt == nil)

		await model.retrySave()
		#expect(model.trouble?.triedAt != nil, "it says when it last tried")
		#expect(model.trouble?.isCleared == false)

		files.beforeSwap = nil
		await model.retrySave(quietly: true)
		#expect(model.trouble?.isCleared == true, "it worked by itself, so the window says so")
		model.troubleSeen()
		#expect(model.trouble == nil)
		await model.closeBudget()
	}

	@Test func aFileStillDownloadingSaysSo() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		FileManager.default.createFile(atPath: file.path(percentEncoded: false), contents: Data())
		let files = FaultyFiles()
		files.downloading = true
		let downloading = CoreBudgetLibrary(workingCopies: scratch.appending(path: "WorkingCopies", directoryHint: .isDirectory), files: files, clock: clock.save)
		await #expect(throws: DocumentError.refused("Household hasn't finished downloading. Open it again once it has.")) {
			_ = try await downloading.open(document: file)
		}
		await #expect {
			_ = try await library.open(document: file)
		} throws: { error in
			guard case DocumentError.refused(let message) = error else { return false }
			return message.hasPrefix("We can't open Household because ")
		}
		#expect(bindings.isEmpty)
	}

	@Test func aFileFromANewerVeritasOpensReadOnlyAndIsNeverWritten() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		try ActualDatabase.execute(file, "INSERT INTO schema_migrations (version, applied_at) VALUES (9999, 0)")
		let newer = try Data(contentsOf: file)
		let elsewhere = CoreBudgetLibrary(workingCopies: scratch.appending(path: "OtherMac", directoryHint: .isDirectory), clock: clock.save)
		let session = try await elsewhere.open(document: file)
		#expect(try await session.overview().readOnly == .newerVeritasSchema)
		await session.close()
		#expect(try Data(contentsOf: file) == newer)
	}

	private var root: URL {
		scratch.appending(path: "WorkingCopies", directoryHint: .isDirectory)
	}

	private var otherMac: CoreBudgetLibrary {
		CoreBudgetLibrary(workingCopies: scratch.appending(path: "OtherMac", directoryHint: .isDirectory), device: "Other Mac", clock: clock.save)
	}

	private func accounts(_ session: any BudgetSession) async throws -> [String] {
		try await session.overview().accounts.map(\.name)
	}

	@Test func twoSavesAskedForAtOnceAreOneSave() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let files = FaultyFiles()
		let library = CoreBudgetLibrary(workingCopies: root, files: files, device: "Test Mac", clock: clock.save)
		let session = try #require(try await library.createBudget(Self.household, saveAs: file) as? CoreBudgetSession)
		files.beforeSwap = { Thread.sleep(forTimeInterval: 0.3) }
		_ = try await session.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 0), loan: nil)
		async let first = session.saveDocument()
		async let second = session.saveDocument()
		let outcomes = await [first, second]
		#expect(outcomes.allSatisfy { outcome in
			guard let outcome else { return true }
			if case .saved = outcome { return true }
			return false
		}, "\(outcomes)")
		#expect(files.swaps == 2, "the create's save and one more: the second waited for it and found nothing new")
		#expect(try await session.overview().documentNotice == nil)
		await session.close()
		let reopened = try await library.open(document: file)
		#expect(try await reopened.overview().documentNotice == nil, "no stop was kept for the next launch")
		#expect(try await accounts(reopened).contains("Rainy day"))
		await reopened.close()
	}

	@Test func theSaverRunsOneSaveAtATime() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let files = FaultyFiles()
		let library = CoreBudgetLibrary(workingCopies: root, files: files, device: "Test Mac", clock: clock.save)
		let session = try #require(try await library.createBudget(Self.household, saveAs: file) as? CoreBudgetSession)
		let saver = try #require(session.document?.saver)
		files.beforeSwap = { Thread.sleep(forTimeInterval: 0.2) }
		_ = try await session.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 0), loan: nil)
		async let first = saver.save()
		async let second = saver.save()
		let generations = await [first, second].compactMap { outcome -> String? in
			guard case .saved(let generation) = outcome else { return nil }
			return generation
		}
		#expect(generations.count == 2, "both saved: the second waited for the first instead of taking its swap for a change elsewhere")
		#expect(Set(generations).count == 2)
		let lineage = try header(of: file).lineage
		#expect(generations.allSatisfy(lineage.contains), "each extends the one before; a timed save may follow them")
		#expect(await saver.binding.stopped == nil)
		await session.close()
		let reopened = try await library.open(document: file)
		#expect(try await reopened.overview().documentNotice == nil)
		await reopened.close()
	}

	@Test func aBindingReopenedWhileItsFileCantBeSavedStaysUnclean() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let files = FaultyFiles()
		let library = CoreBudgetLibrary(workingCopies: root, files: files, device: "Test Mac", clock: clock.save)
		let session = try await library.createBudget(Self.household, saveAs: file)
		files.beforeSwap = { throw Killed() }
		_ = try await session.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 0), loan: nil)
		await session.close()
		#expect(library.workingCopies.all().first?.closedCleanly == false)

		let reopened = try await library.open(document: file)
		await reopened.close()
		#expect(library.workingCopies.all().first?.closedCleanly == false, "its save-first failed, so the file still lacks the commit")

		files.beforeSwap = nil
		await (try await library.open(document: file)).close()
		let elsewhere = try await otherMac.open(document: file)
		#expect(try await accounts(elsewhere).contains("Rainy day"))
		await elsewhere.close()
	}

	@Test func aStopAnotherWindowKeptInTheBindingWinsOverThisWindowsSaves() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let original = document("Household")
		let open = try #require(try await library.createBudget(Self.household, saveAs: original) as? CoreBudgetSession)
		let copy = document("Household 2")
		try FileManager.default.copyItem(at: original, to: copy)
		let other = try await otherMac.open(document: copy)
		_ = try await other.createAccount(NewAccount(name: "From the other Mac", kind: .checking, startingBalance: 0), loan: nil)
		await other.close()
		let before = try Data(contentsOf: original)

		let second = try await library.open(document: copy)
		#expect(try await second.overview().readOnly == .openElsewhere)
		await second.close()

		_ = try await open.createAccount(NewAccount(name: "From this Mac", kind: .checking, startingBalance: 0), loan: nil)
		#expect(await open.saveDocument() == .stopped(.diverged(copy: "Household 2", name: "Household")))
		await open.close()
		#expect(try Data(contentsOf: original) == before)
		#expect(bindings.map(\.stopped?.copyPath) == [copy.path(percentEncoded: false)], "the first window never cleared it")
	}

	@Test func anImportWhoseCheckFindsDamageIsRefusedAndLeavesNothing() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Small")
		let zip = smallZip.path(percentEncoded: false)
		await #expect(throws: DocumentError.refused("We didn't save Small because the file you're importing is damaged. Export it again from the app it came from, then import the new file.")) {
			_ = try await library.makeNew(at: file) { folder in
				let imported = try await Session.importActualZip(zip: zip, intoDirectory: folder, today: "2026-11-18", cancel: CancelToken())
				try imported.close()
				try ActualDatabase.executeNative(URL(filePath: folder, directoryHint: .isDirectory), """
					UPDATE accounts SET last_reconciled = NULL;
					PRAGMA writable_schema = ON;
					UPDATE sqlite_schema SET sql = replace(sql, 'last_reconciled TEXT', 'last_reconciled TEXT NOT NULL') WHERE name = 'accounts';
					PRAGMA writable_schema = OFF;
					""")
				return try await Session.open(directory: folder, today: "2026-11-18", cancel: CancelToken())
			}
		}
		#expect(!FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
		#expect(bindings.isEmpty)
	}

	@Test func closingDuringATimedSaveWaitsForItThenSavesWhatCameAfter() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let files = FaultyFiles()
		let library = CoreBudgetLibrary(workingCopies: root, files: files, device: "Test Mac", clock: clock.save)
		let session = try #require(try await library.createBudget(Self.household, saveAs: file) as? CoreBudgetSession)
		files.beforeWrite = { Thread.sleep(forTimeInterval: 0.6) }
		_ = try await session.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 0), loan: nil)
		let autosave = try #require(session.document?.autosave)
		await eventually { await autosave.hasUnsaved }
		clock.advance(by: .seconds(3))
		await eventually { files.writes >= 2 }
		try #require(files.writes == 2, "the timed save started")
		_ = try await session.createAccount(NewAccount(name: "Holiday", kind: .checking, startingBalance: 0), loan: nil)
		await session.close()
		#expect(files.swaps == 3, "the timed save, then one for the commit that came during it")
		let binding = try #require(library.workingCopies.all().first)
		#expect(binding.stopped == nil)
		#expect(binding.closedCleanly)
		let elsewhere = try await otherMac.open(document: file)
		#expect(try await accounts(elsewhere).contains("Rainy day"))
		#expect(try await accounts(elsewhere).contains("Holiday"))
		await elsewhere.close()
	}

	@Test func aReadOnlyImportStillSavesItsFile() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let zip = try ActualDatabase.edited(smallZip, in: scratch, "INSERT INTO preferences (id, value) VALUES ('budgetType', 'tracking') ON CONFLICT (id) DO UPDATE SET value = excluded.value")
		let file = document("Small")
		let session = try await library.importActualZip(zip, saveAs: file)
		let overview = try await session.overview()
		#expect(overview.readOnly == .trackingBudget, "\(String(describing: overview.readOnly))")
		#expect(overview.document == file)
		let saved = try header(of: file)
		#expect(bindings.map(\.lastGeneration) == [saved.generation], "one working copy, bound to the file")
		await session.close()
		let reopened = try await library.open(document: file)
		#expect(try await reopened.overview().readOnly == .trackingBudget)
		await reopened.close()
		#expect(try header(of: file) == saved, "never written again")
	}

	@Test func editsMadeWhileTheFileWasInTheTrashAreSavedOnceItsBack() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let files = FaultyFiles()
		let library = CoreBudgetLibrary(workingCopies: root, files: files, device: "Test Mac", clock: clock.save)
		let session = try #require(try await library.createBudget(Self.household, saveAs: file) as? CoreBudgetSession)
		files.inTrash = true
		_ = try await session.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 0), loan: nil)
		#expect(await session.saveDocument() == .stopped(.inTrash(name: "Household")))
		await session.close()
		#expect(library.workingCopies.all().first?.closedCleanly == false, "the file lacks a commit")

		files.inTrash = false
		let reopened = try await library.open(document: file)
		#expect(try await reopened.overview().documentNotice == nil)
		await reopened.close()
		let elsewhere = try await otherMac.open(document: file)
		#expect(try await accounts(elsewhere).contains("Rainy day"), "opening again saved it first")
		await elsewhere.close()
	}

	@Test func aFileThatMovedOnIsNeverReloadedOverUnsavedEdits() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let files = FaultyFiles()
		let library = CoreBudgetLibrary(workingCopies: root, files: files, device: "Test Mac", clock: clock.save)
		let session = try #require(try await library.createBudget(Self.household, saveAs: file) as? CoreBudgetSession)
		files.inTrash = true
		_ = try await session.createAccount(NewAccount(name: "From this Mac", kind: .checking, startingBalance: 0), loan: nil)
		_ = await session.saveDocument()
		await session.close()
		files.inTrash = false

		let other = try await otherMac.open(document: file)
		_ = try await other.createAccount(NewAccount(name: "From the other Mac", kind: .checking, startingBalance: 0), loan: nil)
		await other.close()
		let theirs = try Data(contentsOf: file)

		let reopened = try await library.open(document: file)
		#expect(try await accounts(reopened).contains("From this Mac"), "the working copy kept the edit")
		#expect(try await reopened.overview().documentNotice == .changedOnDisk(name: "Household"))
		await reopened.close()
		#expect(try Data(contentsOf: file) == theirs)
	}

	@Test func deletingAFileThatCantBeFoundKeepsItsWorkingCopy() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let files = FaultyFiles(trash: scratch.appending(path: "Trash", directoryHint: .isDirectory))
		let library = CoreBudgetLibrary(workingCopies: root, files: files, device: "Test Mac", clock: clock.save)
		await (try await library.createBudget(Self.household, saveAs: file)).close()
		try FileManager.default.removeItem(at: file)
		await #expect(throws: DocumentError.io("We can't find Household.veritas, so we didn't move it to the Trash. If it's on a drive that isn't connected, connect it and try again.")) {
			try await library.trashBudget(document: file)
		}
		#expect(library.workingCopies.all().count == 1)
		#expect(files.trashed.isEmpty)
	}

	@Test func aCopyWhoseFirstSaveFailsLeavesNothingOpen() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let original = document("Household")
		let files = FaultyFiles()
		let library = CoreBudgetLibrary(workingCopies: root, files: files, device: "Test Mac", clock: clock.save)
		await (try await library.createBudget(Self.household, saveAs: original)).close()
		let copy = document("Household copy")
		try FileManager.default.copyItem(at: original, to: copy)
		files.beforeSwap = { throw Killed() }
		await #expect(throws: DocumentError.self) {
			_ = try await library.openCopy(document: copy)
		}
		#expect(library.workingCopies.all().count == 1, "only the original's working copy")
		files.beforeSwap = nil
		let separate = try await library.openCopy(document: copy)
		#expect(try await separate.overview().readOnly == nil)
		await separate.close()
	}

	@Test func aFileHoldingAnotherMacsSavesOpensThisMacsBudgetWithSavingStopped() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let original = document("Household")
		await (try await library.createBudget(Self.household, saveAs: original)).close()
		let copy = document("Household 2")
		try FileManager.default.copyItem(at: original, to: copy)
		let other = try await otherMac.open(document: copy)
		_ = try await other.createAccount(NewAccount(name: "From the other Mac", kind: .checking, startingBalance: 0), loan: nil)
		await other.close()
		let before = try Data(contentsOf: original)

		let opened = try await library.open(document: copy)
		let overview = try await opened.overview()
		#expect(overview.document == original, "the bookmarked file's budget, not a second one")
		#expect(overview.documentNotice == .diverged(copy: "Household 2", name: "Household"))
		#expect(overview.documentNotice?.message == "Household 2.veritas has changes saved on another Mac, so we stopped saving to Household.veritas.")
		#expect(!overview.accounts.map(\.name).contains("From the other Mac"))
		_ = try await opened.createAccount(NewAccount(name: "From this Mac", kind: .checking, startingBalance: 0), loan: nil)
		await opened.close()
		#expect(bindings.count == 1)
		#expect(try Data(contentsOf: original) == before)

		let again = try await library.open(document: original)
		#expect(try await again.overview().documentNotice == .diverged(copy: "Household 2", name: "Household"))
		await again.close()
	}

	@Test func anOpenThatReadTheFileJustBeforeTheWritersSaveNeverStopsTheWriter() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let files = FaultyFiles()
		let library = CoreBudgetLibrary(workingCopies: root, files: files, device: "Test Mac", clock: clock.save)
		let writer = try #require(try await library.createBudget(Self.household, saveAs: file) as? CoreBudgetSession)
		let beforeTheSave = try Data(contentsOf: file)
		_ = try await writer.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 0), loan: nil)
		guard case .saved? = await writer.saveDocument() else {
			Issue.record("the writer's save didn't land")
			return
		}

		files.servedCopy = beforeTheSave
		let stale = try await library.open(document: file)
		files.servedCopy = nil
		#expect(try await stale.overview().readOnly == .openElsewhere)
		await stale.close()
		#expect(bindings.map(\.stopped) == [nil], "only the writer's own check may stop it")

		_ = try await writer.createAccount(NewAccount(name: "Holiday", kind: .checking, startingBalance: 0), loan: nil)
		guard case .saved? = await writer.saveDocument() else {
			Issue.record("the writer stopped saving")
			return
		}
		await writer.close()
		let elsewhere = try await otherMac.open(document: file)
		#expect(Set(try await accounts(elsewhere)).isSuperset(of: ["Rainy day", "Holiday"]))
		await elsewhere.close()
	}

	@Test func aStopKeptWhileThisWindowWritesMeansNoSwapNowOrLater() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let files = FaultyFiles()
		let library = CoreBudgetLibrary(workingCopies: root, files: files, device: "Test Mac", clock: clock.save)
		let window = try #require(try await library.createBudget(Self.household, saveAs: file) as? CoreBudgetSession)
		let before = try Data(contentsOf: file)
		let swaps = files.swaps
		let store = library.workingCopies
		let elsewhere = documents.appending(path: "Household 2.veritas").path(percentEncoded: false)
		files.beforeWrite = {
			guard var binding = store.all().first, binding.stopped == nil else { return }
			binding.stopped = .diverged(copy: elsewhere)
			try? store.save(binding)
		}
		let stop = SaveOutcome.stopped(.diverged(copy: "Household 2", name: "Household"))
		_ = try await window.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 0), loan: nil)
		#expect(await window.saveDocument() == stop, "kept while the working copy was being written")
		#expect(files.swaps == swaps)
		#expect(bindings.first?.pendingGeneration == nil)
		_ = try await window.createAccount(NewAccount(name: "Holiday", kind: .checking, startingBalance: 0), loan: nil)
		#expect(await window.saveDocument() == stop)
		#expect(try await window.overview().documentNotice == .diverged(copy: "Household 2", name: "Household"))
		await window.close()
		#expect(files.swaps == swaps)
		#expect(try Data(contentsOf: file) == before)
	}

	@Test func aStopKeptDuringTheSwapIsShownOnceTheSwapLands() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let file = document("Household")
		let files = FaultyFiles()
		let library = CoreBudgetLibrary(workingCopies: root, files: files, device: "Test Mac", clock: clock.save)
		let window = try #require(try await library.createBudget(Self.household, saveAs: file) as? CoreBudgetSession)
		let store = library.workingCopies
		let elsewhere = documents.appending(path: "Household 2.veritas").path(percentEncoded: false)
		files.beforeSwap = {
			guard var binding = store.all().first, binding.stopped == nil else { return }
			binding.stopped = .diverged(copy: elsewhere)
			try? store.save(binding)
		}
		_ = try await window.createAccount(NewAccount(name: "Rainy day", kind: .checking, startingBalance: 0), loan: nil)
		guard case .saved = await window.saveDocument() else {
			Issue.record("the swap had already begun, so the save lands")
			return
		}
		let notice = DocumentNotice.diverged(copy: "Household 2", name: "Household")
		#expect(try await window.overview().documentNotice == notice)
		let swaps = files.swaps
		_ = try await window.createAccount(NewAccount(name: "Holiday", kind: .checking, startingBalance: 0), loan: nil)
		#expect(await window.saveDocument() == .stopped(notice))
		await window.close()
		#expect(files.swaps == swaps)
		#expect(bindings.map(\.stopped) == [.diverged(copy: elsewhere)])
	}

	@Test func aWindowClosingWithNothingToSaveKeepsAStopAnotherWindowKept() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let original = document("Household")
		let open = try await library.createBudget(Self.household, saveAs: original)
		let copy = document("Household 2")
		try FileManager.default.copyItem(at: original, to: copy)
		let other = try await otherMac.open(document: copy)
		_ = try await other.createAccount(NewAccount(name: "From the other Mac", kind: .checking, startingBalance: 0), loan: nil)
		await other.close()

		await (try await library.open(document: copy)).close()
		await open.close()
		#expect(bindings.map(\.stopped?.copyPath) == [copy.path(percentEncoded: false)])
	}

	@Test func currenciesComeFromActualsTable() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		let currencies = try await library.currencies()
		#expect(currencies.first?.code == "")
		#expect(currencies.contains { $0.code == "USD" && $0.numberStyle == .commaDot })
		#expect(currencies.contains { $0.code == "EUR" })
	}

	@Test func amountsAreReadTheWayActualReadsThem() async throws {
		defer { try? FileManager.default.removeItem(at: scratch) }
		#expect(try await library.evaluateAmount("12.50+3", style: .commaDot) == 1_550)
		#expect(try await library.evaluateAmount("1.234,56", style: .dotComma) == 123_456)
		await #expect {
			_ = try await library.evaluateAmount("12+", style: .commaDot)
		} throws: { error in
			guard case FfiError.Invalid = error else { return false }
			return true
		}
	}
}

private struct Killed: Error {}

/// A clock for autosave that only moves when a test moves it.
final class ManualSaveClock: Sendable {
	private let start = ContinuousClock.now
	private let elapsed = Locked(Duration.zero)

	func advance(by duration: Duration) {
		elapsed.update { $0 += duration }
	}

	var save: SaveClock {
		let start = start
		let elapsed = elapsed
		return SaveClock(now: {
			// Moves on with every reading, as a real clock does, so a commit never shares an instant with a save.
			elapsed.update { $0 += .nanoseconds(1) }
			return start + elapsed.value
		}) { due in
			while start + elapsed.value < due {
				try await Task.sleep(for: .milliseconds(5))
			}
		}
	}
}

private final class Leftovers: @unchecked Sendable {
	@Guarded var workingCopies: [Int] = []
}

@MainActor
private final class Cancelling: DocumentPanels {
	func saveLocation(suggesting fileName: String) async -> URL? { nil }
	func documentToOpen() async -> URL? { nil }
	func setAsideLocation(suggesting fileName: String, in folder: URL) async -> URL? { nil }
	func folderToWatch(startingAt folder: URL) async -> URL? { nil }
	func saveElsewhere(suggesting fileName: String) async -> URL? { nil }
}

/// The system's files, with faults on cue around the swap.
extension CoreBudgetLibrary {
	/// For tests about the working copy and not this Mac's settings for it.
	func removeFromThisMac(id: String) async throws {
		try await removeFromThisMac(id: id, settings: InMemoryBudgetSettings())
	}

	func trashBudget(document: URL) async throws {
		try await trashBudget(document: document, settings: InMemoryBudgetSettings())
	}
}

final class FaultyFiles: DocumentFiles, @unchecked Sendable {
	private let system: SystemDocumentFiles
	private let landing: Locked<(@Sendable () throws -> Void)?>
	private let lock = NSLock()
	private let trashFolder: URL?
	private var _checking: ((URL) throws -> DocumentCheck?)?
	private var _beforeSwap: (() throws -> Void)?
	private var _afterSwap: (() throws -> Void)?
	private var _afterCheck: (() throws -> Void)?
	private var _beforeWrite: (() -> Void)?
	private var _servedCopy: Data?
	private var _writes = 0
	private var _faultsLeft = Int.max
	private var _swaps = 0
	private var _trashed: [URL] = []
	private var _inTrash = false
	private var _downloading = false

	init(trash: URL? = nil) {
		trashFolder = trash
		let landing = Locked<(@Sendable () throws -> Void)?>(nil)
		self.landing = landing
		system = SystemDocumentFiles { original, temp in
			_ = try FileManager.default.replaceItemAt(original, withItemAt: temp)
			try landing.value?()
		}
	}

	/// Runs as the swap lands, before the system says how it went.
	var asItLands: (@Sendable () throws -> Void)? {
		get { landing.value }
		set { landing.set(newValue) }
	}
	/// Runs as the save checks the file it's about to replace, and may answer for it.
	var checking: ((URL) throws -> DocumentCheck?)? {
		get { lock.withLock { _checking } }
		set { lock.withLock { _checking = newValue } }
	}

	var beforeSwap: (() throws -> Void)? {
		get { lock.withLock { _beforeSwap } }
		set { lock.withLock { _beforeSwap = newValue } }
	}
	var afterSwap: (() throws -> Void)? {
		get { lock.withLock { _afterSwap } }
		set { lock.withLock { _afterSwap = newValue } }
	}
	/// Runs inside the coordinated write, after the save's own check and before the swap.
	var afterCheck: (() throws -> Void)? {
		get { lock.withLock { _afterCheck } }
		set { lock.withLock { _afterCheck = newValue } }
	}
	/// Runs as a save starts, before the working copy is written.
	var beforeWrite: (() -> Void)? {
		get { lock.withLock { _beforeWrite } }
		set { lock.withLock { _beforeWrite = newValue } }
	}
	var writes: Int { lock.withLock { _writes } }
	var faultsLeft: Int {
		get { lock.withLock { _faultsLeft } }
		set { lock.withLock { _faultsLeft = newValue } }
	}
	var swaps: Int { lock.withLock { _swaps } }
	var trashed: [URL] { lock.withLock { _trashed } }
	var inTrash: Bool {
		get { lock.withLock { _inTrash } }
		set { lock.withLock { _inTrash = newValue } }
	}
	var downloading: Bool {
		get { lock.withLock { _downloading } }
		set { lock.withLock { _downloading = newValue } }
	}

	private func fault(_ which: (() throws -> Void)?) throws {
		guard let which, faultsLeft > 0 else { return }
		faultsLeft -= 1
		try which()
	}

	func resolve(_ bookmark: Data) throws -> ResolvedBookmark { try system.resolve(bookmark) }
	private var _beforeBookmark: ((URL) -> Void)?
	/// Runs as a bookmark is asked for, before it is made.
	var beforeBookmark: ((URL) -> Void)? {
		get { lock.withLock { _beforeBookmark } }
		set { lock.withLock { _beforeBookmark = newValue } }
	}
	func bookmark(for url: URL) throws -> Data {
		beforeBookmark?(url)
		return try system.bookmark(for: url)
	}
	func startAccessing(_ url: URL) -> Bool { system.startAccessing(url) }
	func stopAccessing(_ url: URL) { system.stopAccessing(url) }
	func exists(_ url: URL) -> Bool { system.exists(url) }
	private var _beforeTrashCheck: (() -> Void)?
	var beforeTrashCheck: (() -> Void)? {
		get { lock.withLock { _beforeTrashCheck } }
		set { lock.withLock { _beforeTrashCheck = newValue } }
	}
	func isInTrash(_ url: URL) -> Bool {
		beforeTrashCheck?()
		return inTrash || system.isInTrash(url)
	}
	func requestDownload(_ url: URL) -> Bool { downloading }
	/// Bytes to hand an open instead of the file's: the file as it was a moment ago.
	var servedCopy: Data? {
		get { lock.withLock { _servedCopy } }
		set { lock.withLock { _servedCopy = newValue } }
	}

	func copyForReading(_ url: URL, to copy: URL) throws {
		guard let servedCopy else { return try system.copyForReading(url, to: copy) }
		try servedCopy.write(to: copy)
	}
	private var _beforeHeader: ((URL) -> Void)?
	private var _afterHeader: ((URL) -> Void)?
	private var _headerAsOf: (file: URL, bytes: Data)?
	private var _refusesTrash = false
	/// Runs before a coordinated header read.
	var beforeHeader: ((URL) -> Void)? {
		get { lock.withLock { _beforeHeader } }
		set { lock.withLock { _beforeHeader = newValue } }
	}
	/// Runs once a coordinated header read has read the file, before it returns.
	var afterHeader: ((URL) -> Void)? {
		get { lock.withLock { _afterHeader } }
		set { lock.withLock { _afterHeader = newValue } }
	}
	/// The next header read of `file` reads `bytes` instead: the file as it
	/// was before a save that has since landed.
	var headerAsOf: (file: URL, bytes: Data)? {
		get { lock.withLock { _headerAsOf } }
		set { lock.withLock { _headerAsOf = newValue } }
	}
	/// Moving a file to the Trash fails, as it does without permission.
	var refusesTrash: Bool {
		get { lock.withLock { _refusesTrash } }
		set { lock.withLock { _refusesTrash = newValue } }
	}

	func readHeader(at url: URL) throws -> DocumentCheck {
		beforeHeader?(url)
		let stale = lock.withLock {
			defer { if let file = _headerAsOf?.file, DocumentOpening.sameFile(url, file) { _headerAsOf = nil } }
			return _headerAsOf
		}
		if let stale, DocumentOpening.sameFile(url, stale.file) {
			let earlier = URL.temporaryDirectory.appending(path: "header-\(UUID().uuidString).veritas")
			defer { try? FileManager.default.removeItem(at: earlier) }
			try stale.bytes.write(to: earlier)
			return try system.readHeader(at: earlier)
		}
		let check = try system.readHeader(at: url)
		afterHeader?(url)
		return check
	}
	func replacementDirectory(for url: URL) throws -> URL {
		lock.withLock { _writes += 1 }
		beforeWrite?()
		return try system.replacementDirectory(for: url)
	}
	func uncoordinatedHeader(at url: URL) throws -> DocumentCheck {
		try checking?(url) ?? system.uncoordinatedHeader(at: url)
	}
	func remove(_ url: URL) { system.remove(url) }
	private var _beforeMove: ((URL, URL) -> Void)?
	/// Runs before each move, with where the file is and where it's going.
	var beforeMove: ((URL, URL) -> Void)? {
		get { lock.withLock { _beforeMove } }
		set { lock.withLock { _beforeMove = newValue } }
	}
	func move(_ url: URL, to destination: URL) throws {
		beforeMove?(url, destination)
		try system.move(url, to: destination)
	}

	func replace(_ url: URL, with temp: URL, check: (_ writable: URL, _ exists: Bool) throws -> Void) throws -> Data? {
		try fault(beforeSwap)
		let afterCheck = afterCheck
		let bookmark = try system.replace(url, with: temp) { writable, exists in
			try check(writable, exists)
			try afterCheck?()
		}
		lock.withLock { _swaps += 1 }
		try fault(afterSwap)
		return bookmark
	}

	func trash(_ url: URL, check: (URL) throws -> Void) throws {
		try check(url)
		try trash(url)
	}

	func trash(_ url: URL) throws {
		if refusesTrash { throw CocoaError(.fileWriteNoPermission) }
		guard let trashFolder else { return try system.trash(url) }
		try FileManager.default.createDirectory(at: trashFolder, withIntermediateDirectories: true)
		try FileManager.default.moveItem(at: url, to: trashFolder.appending(path: url.lastPathComponent))
		lock.withLock { _trashed.append(url) }
	}

	private var _cloudVersions: [URL] = []
	private var _resolvedCloudVersions = 0
	/// iCloud's unresolved conflict versions of the open document, as the system would list them.
	var cloudVersions: [URL] {
		get { lock.withLock { _cloudVersions } }
		set { lock.withLock { _cloudVersions = newValue } }
	}
	var resolvedCloudVersions: Int { lock.withLock { _resolvedCloudVersions } }

	func documents(in folder: URL) -> [URL] { system.documents(in: folder) }
	func isDownloaded(_ url: URL) -> Bool { !downloading && system.isDownloaded(url) }
	func isUbiquitous(_ url: URL) -> Bool { !cloudVersions.isEmpty || system.isUbiquitous(url) }
	func unresolvedConflictVersions(of url: URL) -> [URL] { cloudVersions }
	func markConflictVersionResolved(_ version: URL, of url: URL) {
		lock.withLock {
			_cloudVersions.removeAll { DocumentOpening.sameFile($0, version) }
			_resolvedCloudVersions += 1
		}
	}
	private var _beforeReading: ((URL) -> Void)?
	/// Runs before a small file, such as a lease, is read.
	var beforeReading: ((URL) -> Void)? {
		get { lock.withLock { _beforeReading } }
		set { lock.withLock { _beforeReading = newValue } }
	}
	func contents(of url: URL) -> Data? {
		beforeReading?(url)
		return system.contents(of: url)
	}
	func write(_ data: Data, to url: URL) throws { try system.write(data, to: url) }
}
