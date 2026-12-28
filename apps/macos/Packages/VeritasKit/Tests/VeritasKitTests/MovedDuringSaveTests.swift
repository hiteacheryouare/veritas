import Foundation
import Testing
import VeritasCore
import VeritasTestSupport
@testable import VeritasKit

/// The budget's file is moved in Finder while a save is on its way to it.
/// Each move lands at a set point inside the save, never after a wait.
@MainActor
struct MovedDuringSaveTests {
	enum Moment: String, CaseIterable, Sendable {
		case asTheSaveStarts, beforeTheSwap, afterTheCheck, afterTheSwap
	}

	enum Save: String, CaseIterable, Sendable {
		case whileOpen, onClose
	}

	let scratch: URL
	let documents: URL
	let elsewhere: URL
	let files = FaultyFiles()
	let library: CoreBudgetLibrary
	/// No timed save happens beside the ones these tests ask for.
	let clock = ManualSaveClock()
	let old: URL
	let defaults: UserDefaults
	let suite = TestDefaults.suite("veritas-moved-tests")

	init() throws {
		defaults = try #require(UserDefaults(suiteName: suite))
		let made = URL.temporaryDirectory.appending(path: "veritas-moved-\(UUID().uuidString)", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
		let real = try #require(realpath(made.path(percentEncoded: false), nil))
		defer { free(real) }
		scratch = URL(filePath: String(cString: real), directoryHint: .isDirectory)
		documents = scratch.appending(path: "Documents", directoryHint: .isDirectory)
		elsewhere = scratch.appending(path: "Elsewhere", directoryHint: .isDirectory)
		for folder in [documents, elsewhere] {
			try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		}
		library = CoreBudgetLibrary(workingCopies: scratch.appending(path: "WorkingCopies", directoryHint: .isDirectory), files: files, device: "Test Mac", clock: clock.save)
		old = documents.appending(path: "Household.veritas")
	}

	private func cleanUp() {
		defaults.removePersistentDomain(forName: suite)
		try? FileManager.default.removeItem(at: scratch)
	}

	private static let household = NewBudget(
		name: "Household", currencyCode: "USD", numberStyle: .commaDot,
		accounts: [StartingAccount(name: "Checking", type: .checking, balance: 1_000)],
		hasRetirementPlan: false, hasHealthSavingsAccount: false
	)

	private func openWindow(on file: URL) async -> WorkspaceModel {
		let model = WorkspaceModel(
			library: library, localSettings: InMemoryBudgetSettings(), recents: RecentBudgets(defaults: defaults),
			format: MoneyFormat(), panels: ScratchPanels(folder: documents), bridgeRoot: nil
		)
		await model.openDocument(file)
		return model
	}

	private func add(_ name: String, to session: any BudgetSession) async throws {
		_ = try await session.createAccount(NewAccount(name: name, kind: .checking, startingBalance: 0), loan: nil)
	}

	private func save(_ session: any BudgetSession) async throws -> SaveOutcome? {
		try await #require(session as? CoreBudgetSession).saveDocument()
	}

	private func onceDuringTheSave(_ moment: Moment, _ action: @escaping @Sendable () throws -> Void) {
		let done = Locked(false)
		let once: @Sendable () throws -> Void = {
			var isFirst = false
			done.update { ran in
				isFirst = !ran
				ran = true
			}
			if isFirst { try action() }
		}
		switch moment {
		case .asTheSaveStarts: files.beforeWrite = { try? once() }
		case .beforeTheSwap: files.beforeSwap = once
		case .afterTheCheck: files.afterCheck = once
		case .afterTheSwap: files.afterSwap = once
		}
	}

	private func budgetFiles() throws -> [String] {
		try [documents, elsewhere].flatMap { try FileManager.default.contentsOfDirectory(atPath: $0.path(percentEncoded: false)) }
			.filter { $0.hasSuffix(".veritas") }
	}

	/// What the file itself holds, read as another Mac would.
	private func accounts(in file: URL) async throws -> [String] {
		let copy = scratch.appending(path: "\(UUID().uuidString).veritas")
		try FileManager.default.copyItem(at: file, to: copy)
		let reader = CoreBudgetLibrary(workingCopies: scratch.appending(path: UUID().uuidString, directoryHint: .isDirectory), device: "Another Mac")
		let session = try await reader.open(document: copy, mode: .readOnly)
		let names = try await session.accounts().accounts.map(\.name)
		await session.close()
		return names
	}

	@Test(arguments: Moment.allCases, Save.allCases)
	func theSaveFollowsTheFile(moment: Moment, when: Save) async throws {
		defer { cleanUp() }
		let moved = elsewhere.appending(path: "Our money.veritas")
		let session = try await library.createBudget(Self.household, saveAs: old)
		try await add("Rainy day", to: session)
		onceDuringTheSave(moment) { [old] in try FileManager.default.moveItem(at: old, to: moved) }

		if when == .whileOpen {
			guard case .saved = try await save(session) else {
				Issue.record("the save didn't land")
				return
			}
			#expect(try budgetFiles() == ["Our money.veritas"])
			#expect(try await accounts(in: moved).contains("Rainy day"))
			try await add("Holiday", to: session)
		}
		await session.close()

		#expect(try budgetFiles() == ["Our money.veritas"], "one file, where the person put it")
		let kept = try await accounts(in: moved)
		#expect(kept.contains("Rainy day") && kept.contains("Holiday") == (when == .whileOpen))

		let again = await openWindow(on: moved)
		#expect(again.phase == .open)
		#expect(again.pendingCopy == nil && again.conflict == nil && again.alert == nil)
		try await add("Garden", to: #require(again.session))
		await again.closeBudget()
		#expect(try budgetFiles() == ["Our money.veritas"])
		#expect(try await accounts(in: moved).contains("Garden"))
	}

	@Test func theSaveFollowsAFileWhoseFolderWasRenamed() async throws {
		defer { cleanUp() }
		let folder = documents.appending(path: "Money", directoryHint: .isDirectory)
		let renamed = documents.appending(path: "Household money", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		let session = try await library.createBudget(Self.household, saveAs: folder.appending(path: "Household.veritas"))
		try await add("Rainy day", to: session)
		onceDuringTheSave(.beforeTheSwap) { try FileManager.default.moveItem(at: folder, to: renamed) }

		await session.close()

		#expect(!FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)))
		#expect(try await accounts(in: renamed.appending(path: "Household.veritas")).contains("Rainy day"))
	}

	@Test func aFileMovedTwiceDuringOneSaveIsStillFollowed() async throws {
		defer { cleanUp() }
		let first = elsewhere.appending(path: "First.veritas")
		let second = elsewhere.appending(path: "Second.veritas")
		let session = try await library.createBudget(Self.household, saveAs: old)
		try await add("Rainy day", to: session)
		onceDuringTheSave(.beforeTheSwap) { [old] in try FileManager.default.moveItem(at: old, to: first) }
		onceDuringTheSave(.afterTheCheck) { try FileManager.default.moveItem(at: first, to: second) }

		await session.close()

		#expect(try budgetFiles() == ["Second.veritas"])
		#expect(try await accounts(in: second).contains("Rainy day"))
	}

	@Test(arguments: [Moment.asTheSaveStarts, .beforeTheSwap, .afterTheCheck])
	func aFileMovedToTheTrashIsntBroughtBack(moment: Moment) async throws {
		defer { cleanUp() }
		let trash = scratch.appending(path: ".Trash", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
		let trashed = trash.appending(path: "Household.veritas")
		let session = try await library.createBudget(Self.household, saveAs: old)
		let bytes = try Data(contentsOf: old)
		try await add("Rainy day", to: session)
		onceDuringTheSave(moment) { [old] in try FileManager.default.moveItem(at: old, to: trashed) }

		#expect(try await save(session) == .stopped(.inTrash(name: "Household")))

		#expect(try budgetFiles().isEmpty)
		#expect(try Data(contentsOf: trashed) == bytes)
		await session.close()
		#expect(library.workingCopies.all().map(\.closedCleanly) == [false], "this Mac still has the edit")
	}

	@Test(arguments: [Moment.asTheSaveStarts, .beforeTheSwap, .afterTheCheck])
	func aFileDeletedOutrightIsWrittenAgain(moment: Moment) async throws {
		defer { cleanUp() }
		let session = try await library.createBudget(Self.household, saveAs: old)
		try await add("Rainy day", to: session)
		onceDuringTheSave(moment) { [old] in try FileManager.default.removeItem(at: old) }

		guard case .saved = try await save(session) else {
			Issue.record("the save it was deleted under lands")
			return
		}

		#expect(try await accounts(in: old).contains("Rainy day"))
		await session.close()
	}

	@Test(arguments: [Moment.asTheSaveStarts, .beforeTheSwap, .afterTheCheck])
	func aFileThatTookItsPlaceIsNeverReplacedOrRemoved(moment: Moment) async throws {
		defer { cleanUp() }
		let moved = elsewhere.appending(path: "Our money.veritas")
		let other = scratch.appending(path: "Cabin.veritas")
		await (try await library.createBudget(Self.household, saveAs: other)).close()
		let theirs = try Data(contentsOf: other)
		let session = try await library.createBudget(Self.household, saveAs: old)
		let ours = try Data(contentsOf: old)
		try await add("Rainy day", to: session)
		onceDuringTheSave(moment) { [old] in
			try FileManager.default.moveItem(at: old, to: moved)
			try theirs.write(to: old)
		}

		#expect(try await save(session) == .failed(DocumentWords.replacedWhileOpen("Household")), "another budget, not a version of this one")

		#expect(try Data(contentsOf: old) == theirs)
		#expect(try Data(contentsOf: moved) == ours)
		await session.close()
	}

	/// Another drive is a copy and a delete, so the bookmark leads nowhere, as for a file that was deleted.
	@Test(arguments: [Moment.asTheSaveStarts, .beforeTheSwap, .afterTheCheck], Save.allCases)
	func aFileMovedToAnotherDriveKeepsTheEditWhereItWasAndSaysSo(moment: Moment, when: Save) async throws {
		defer { cleanUp() }
		let otherDrive = elsewhere.appending(path: "Household.veritas")
		await (try await library.createBudget(Self.household, saveAs: old)).close()
		let model = await openWindow(on: old)
		let session = try #require(model.session)
		try await add("Rainy day", to: session)
		onceDuringTheSave(moment) { [old] in
			try FileManager.default.copyItem(at: old, to: otherDrive)
			try FileManager.default.removeItem(at: old)
		}
		let notice = DocumentNotice.writtenAgain(name: "Household", folder: "Documents", generation: try generation(of: old))

		if when == .whileOpen {
			guard case .saved = try await save(session) else {
				Issue.record("the save lands")
				return
			}
			await model.refresh()
			#expect(model.overview?.documentNotice == notice, "said in the window it happened in")
			#expect(model.trouble == nil, "and nothing to answer")
		}
		await model.closeBudget()
		#expect(try await accounts(in: old).contains("Rainy day"))
		#expect(try await !accounts(in: otherDrive).contains("Rainy day"))

		let next = await openWindow(on: old)
		#expect(next.overview?.documentNotice == (when == .onClose ? notice : nil), "said once, at the next open if the budget was closing")
		await next.closeBudget()
		let later = await openWindow(on: old)
		#expect(later.phase == .open && later.overview?.documentNotice == nil)
		await later.closeBudget()

		let moved = await openWindow(on: otherDrive)
		#expect(moved.phase == .empty)
		#expect(moved.pendingCopy?.message == DocumentWords.earlierFilePrompt("Household", folder: "Documents"), "it says where the latest changes are")
	}

	@Test func anotherMacsSaveBeforeTheNextOpenDoesntHideIt() async throws {
		defer { cleanUp() }
		let otherDrive = elsewhere.appending(path: "Household.veritas")
		let lost = try await closeAsTheFileGoes(to: otherDrive)
		let elsewhereOnTheNetwork = scratch.appending(path: "Household.veritas")
		try FileManager.default.moveItem(at: old, to: elsewhereOnTheNetwork)
		let otherMac = CoreBudgetLibrary(workingCopies: scratch.appending(path: "OtherMac", directoryHint: .isDirectory), device: "Another Mac", clock: clock.save)
		let theirs = try await otherMac.open(document: elsewhereOnTheNetwork)
		try await add("From the other Mac", to: theirs)
		await theirs.close()
		try FileManager.default.moveItem(at: elsewhereOnTheNetwork, to: old)

		let model = await openWindow(on: old)
		#expect(model.overview?.documentNotice == .writtenAgain(name: "Household", folder: "Documents", generation: lost))
		await model.closeBudget()
		let moved = await openWindow(on: otherDrive)
		#expect(moved.pendingCopy?.message == DocumentWords.earlierFilePrompt("Household", folder: "Documents"))
	}

	@Test func aReloadInTheSameWindowKeepsSayingIt() async throws {
		defer { cleanUp() }
		await (try await library.createBudget(Self.household, saveAs: old)).close()
		let model = await openWindow(on: old)
		try await add("Rainy day", to: try #require(model.session))
		try FileManager.default.removeItem(at: old)
		guard case .saved = try await save(try #require(model.session)) else {
			Issue.record("the save lands")
			return
		}
		await model.refresh()
		let notice = try #require(model.overview?.documentNotice)

		let theirs = scratch.appending(path: "Household.veritas")
		try FileManager.default.copyItem(at: old, to: theirs)
		let otherMac = CoreBudgetLibrary(workingCopies: scratch.appending(path: "OtherMac", directoryHint: .isDirectory), device: "Another Mac", clock: clock.save)
		let there = try await otherMac.open(document: theirs)
		try await add("From the other Mac", to: there)
		await there.close()
		try FileManager.default.removeItem(at: old)
		try FileManager.default.moveItem(at: theirs, to: old)

		await model.reloadChangedDocument()
		#expect(try await model.session?.accounts().accounts.map(\.name).contains("From the other Mac") == true)
		#expect(model.overview?.documentNotice == notice)
		await model.closeBudget()
		let next = await openWindow(on: old)
		#expect(next.phase == .open && next.overview?.documentNotice == nil, "the close ended it")
		await next.closeBudget()
	}

	@Test func aSecondTimeIsNewsAgain() async throws {
		defer { cleanUp() }
		await (try await library.createBudget(Self.household, saveAs: old)).close()
		let model = await openWindow(on: old)
		let session = try #require(model.session)
		var said: [DocumentNotice] = []
		for name in ["Rainy day", "Holiday"] {
			try await add(name, to: session)
			try FileManager.default.removeItem(at: old)
			_ = try await save(session)
			await model.refresh()
			said.append(try #require(model.overview?.documentNotice))
		}
		#expect(said[0] != said[1] && said[0].message == said[1].message)
		await model.closeBudget()
	}

	@Test func theLostFileIsKnownHoweverManySavesCameAfterIt() async throws {
		defer { cleanUp() }
		let otherDrive = elsewhere.appending(path: "Household.veritas")
		_ = try await closeAsTheFileGoes(to: otherDrive)
		let session = try await library.open(document: old)
		for count in 1...65 {
			try await add("Account \(count)", to: session)
			guard case .saved = try await save(session) else {
				Issue.record("save \(count) lands")
				return
			}
		}
		await session.close()

		let moved = await openWindow(on: otherDrive)
		#expect(moved.pendingCopy?.message == DocumentWords.earlierFilePrompt("Household", folder: "Documents"))
		#expect(library.workingCopies.all().allSatisfy { $0.stopped == nil }, "and it isn't a conflict")
	}

	@Test func keepingThisMacsOverAnotherCopyStillSaysTheFileWasGone() async throws {
		defer { cleanUp() }
		let session = try #require(try await library.createBudget(Self.household, saveAs: old) as? CoreBudgetSession)
		let lost = try generation(of: old)
		let saver = try #require(session.document?.saver)
		await saver.keep(.diverged(copy: elsewhere.appending(path: "Household 2.veritas").path(percentEncoded: false)))
		try FileManager.default.removeItem(at: old)

		_ = try await library.resolveConflict(in: session, keeping: .thisMac, setAsideAt: nil)

		#expect(await saver.notice == .writtenAgain(name: "Household", folder: "Documents", generation: lost))
		await session.close()
	}

	@Test func onlyAWindowThatShowsItCountsAsTold() async throws {
		defer { cleanUp() }
		let session = try await library.createBudget(Self.household, saveAs: old)
		try await add("Rainy day", to: session)
		try FileManager.default.removeItem(at: old)
		_ = try await save(session)
		#expect(try await session.overview().documentNotice != nil)
		await session.close()

		let next = await openWindow(on: old)
		#expect(next.overview?.documentNotice != nil)
		await next.closeBudget()
	}

	@Test func aCrashRightAfterTheFileIsWrittenStillLeavesItToSay() async throws {
		defer { cleanUp() }
		let session = try await library.createBudget(Self.household, saveAs: old)
		let lost = try generation(of: old)
		try await add("Rainy day", to: session)
		try FileManager.default.removeItem(at: old)
		onceDuringTheSave(.afterTheSwap) { throw DocumentError.io("cut short") }
		_ = try await save(session)
		#expect(library.workingCopies.all().map(\.writtenAgain) == [.init(generation: lost)], "on the disk before the core records the save")
		await session.close()
	}

	@Test func aFileThatCouldntBeWrittenAgainIsntSaidToBe() async throws {
		defer { cleanUp() }
		let session = try await library.createBudget(Self.household, saveAs: old)
		try await add("Rainy day", to: session)
		try FileManager.default.removeItem(at: old)
		onceDuringTheSave(.afterTheCheck) { throw CocoaError(.fileWriteOutOfSpace) }
		_ = try await save(session)
		#expect(library.workingCopies.all().map(\.writtenAgain) == [nil])
		await session.close()
	}

	@Test func savingItSomewhereElseEndsTheNotice() async throws {
		defer { cleanUp() }
		let session = try await library.createBudget(Self.household, saveAs: old)
		try await add("Rainy day", to: session)
		try FileManager.default.removeItem(at: old)
		_ = try await save(session)
		#expect(try await session.overview().documentNotice != nil)

		try await library.saveElsewhere(session, at: elsewhere.appending(path: "Household, kept.veritas"))

		#expect(try await session.overview().documentNotice == nil)
		await session.close()
	}

	/// The file goes to another drive during the save the closing budget makes. Its last generation there.
	private func closeAsTheFileGoes(to otherDrive: URL) async throws -> String {
		let session = try await library.createBudget(Self.household, saveAs: old)
		let lost = try generation(of: old)
		try await add("Rainy day", to: session)
		onceDuringTheSave(.beforeTheSwap) { [old] in
			try FileManager.default.copyItem(at: old, to: otherDrive)
			try FileManager.default.removeItem(at: old)
		}
		await session.close()
		return lost
	}

	private func generation(of file: URL) throws -> String {
		guard case .valid(let header) = try readDocumentHeader(path: file.path(percentEncoded: false)) else { throw DocumentError.io("not a budget") }
		return header.generation
	}

	@Test func anOrdinaryCopyIsStillJustACopy() async throws {
		defer { cleanUp() }
		let copy = elsewhere.appending(path: "Household copy.veritas")
		let session = try await library.createBudget(Self.household, saveAs: old)
		try FileManager.default.copyItem(at: old, to: copy)
		try await add("Rainy day", to: session)
		await session.close()

		let model = await openWindow(on: copy)
		#expect(model.pendingCopy?.message == DocumentWords.copyPrompt("Household"))
	}

	@Test func aFileThatIsFollowedSaysNothing() async throws {
		defer { cleanUp() }
		let moved = elsewhere.appending(path: "Our money.veritas")
		let session = try await library.createBudget(Self.household, saveAs: old)
		try await add("Rainy day", to: session)
		onceDuringTheSave(.beforeTheSwap) { [old] in try FileManager.default.moveItem(at: old, to: moved) }
		_ = try await save(session)
		#expect(try await session.overview().documentNotice == nil)
		await session.close()
	}

	@Test func aFileMovedWhileTheSaveReadsItIsFollowedAndNotCalledAConflict() async throws {
		defer { cleanUp() }
		let moved = elsewhere.appending(path: "Our money.veritas")
		let session = try await library.createBudget(Self.household, saveAs: old)
		try await add("Rainy day", to: session)
		files.checking = { [files, old] _ in
			files.checking = nil
			try FileManager.default.moveItem(at: old, to: moved)
			return .refused(reason: "it's damaged", mayBeDownloading: false)
		}

		await session.close()

		#expect(try budgetFiles() == ["Our money.veritas"])
		#expect(try await accounts(in: moved).contains("Rainy day"))
	}

	@Test func aFileDeletedWhileTheSaveReadsItIsWrittenAgainAndNotCalledAConflict() async throws {
		defer { cleanUp() }
		let session = try await library.createBudget(Self.household, saveAs: old)
		try await add("Rainy day", to: session)
		files.checking = { [files, old] _ in
			files.checking = nil
			try FileManager.default.removeItem(at: old)
			return .refused(reason: "it's damaged", mayBeDownloading: false)
		}

		guard case .saved = try await save(session) else {
			Issue.record("the save lands")
			return
		}

		#expect(try await accounts(in: old).contains("Rainy day"))
		await session.close()
	}

	@Test func aFileDeletedBeforeTheSaveCanReadItIsWrittenAgain() async throws {
		defer { cleanUp() }
		let session = try await library.createBudget(Self.household, saveAs: old)
		try await add("Rainy day", to: session)
		files.checking = { [files, old] _ in
			files.checking = nil
			try FileManager.default.removeItem(at: old)
			return nil
		}

		let outcome = try await save(session)
		guard case .saved = outcome else {
			Issue.record("the save lands: \(String(describing: outcome))")
			return
		}

		#expect(try await accounts(in: old).contains("Rainy day"))
		await session.close()
	}

	@Test func aSwapThatLandsButReportsAnErrorIsStillFollowed() async throws {
		defer { cleanUp() }
		let moved = elsewhere.appending(path: "Our money.veritas")
		let session = try await library.createBudget(Self.household, saveAs: old)
		try await add("Rainy day", to: session)
		files.asItLands = { throw CocoaError(.fileWriteNoPermission) }
		onceDuringTheSave(.afterTheSwap) { [old] in try FileManager.default.moveItem(at: old, to: moved) }
		files.beforeHeader = { [files, old] _ in
			files.beforeHeader = nil
			try? FileManager.default.moveItem(at: old, to: moved)
		}
		guard case .saved = try await save(session) else {
			Issue.record("the save landed")
			return
		}
		files.asItLands = nil
		files.beforeHeader = nil
		try await add("Holiday", to: session)

		await session.close()

		#expect(try budgetFiles() == ["Our money.veritas"])
		#expect(Set(try await accounts(in: moved)).isSuperset(of: ["Rainy day", "Holiday"]))
	}

	@Test func aFileIsFollowedAfterASaveThatWasCutShort() async throws {
		defer { cleanUp() }
		let moved = elsewhere.appending(path: "Our money.veritas")
		let session = try await library.createBudget(Self.household, saveAs: old)
		try await add("Rainy day", to: session)
		onceDuringTheSave(.afterTheSwap) { throw DocumentError.io("cut short") }
		guard case .failed = try await save(session) else {
			Issue.record("the save was cut short")
			return
		}
		try await add("Holiday", to: session)
		onceDuringTheSave(.beforeTheSwap) { [old] in try FileManager.default.moveItem(at: old, to: moved) }

		await session.close()

		#expect(try budgetFiles() == ["Our money.veritas"])
		#expect(Set(try await accounts(in: moved)).isSuperset(of: ["Rainy day", "Holiday"]))
	}

	@Test func aSaveTheCoreCouldntRecordIsStillFollowed() async throws {
		defer { cleanUp() }
		let moved = elsewhere.appending(path: "Our money.veritas")
		let (session, copy, saver) = try await saverOverABudget()
		try await add("Rainy day", to: session)
		copy.recording.set { throw DocumentError.io("not recorded") }
		guard case .failed = await saver.save() else {
			Issue.record("the save couldn't be recorded")
			return
		}
		copy.recording.set(nil)
		try FileManager.default.moveItem(at: old, to: moved)
		try await add("Holiday", to: session)

		guard case .saved = await saver.save() else {
			Issue.record("the next save lands")
			return
		}

		#expect(try budgetFiles() == ["Our money.veritas"])
		#expect(Set(try await accounts(in: moved)).isSuperset(of: ["Rainy day", "Holiday"]))
		await session.close()
	}

	@Test func ourOwnSaveMovedAsItFailsToBeRecordedIsntCalledAConflict() async throws {
		defer { cleanUp() }
		let moved = elsewhere.appending(path: "Our money.veritas")
		let (session, copy, saver) = try await saverOverABudget()
		try await add("Rainy day", to: session)
		copy.recording.set { [old] in
			copy.recording.set(nil)
			try FileManager.default.moveItem(at: old, to: moved)
			throw DocumentError.io("not recorded")
		}

		let outcome = await saver.save()
		guard case .saved = outcome else {
			Issue.record("the save lands: \(outcome)")
			return
		}

		#expect(await saver.notice == nil)
		#expect(try budgetFiles() == ["Our money.veritas"])
		#expect(try await accounts(in: moved).contains("Rainy day"))
		await session.close()
	}

	@Test func aFileTheWatchFollowedToTheTrashAndWasDeletedThereIsntBroughtBack() async throws {
		defer { cleanUp() }
		let trash = scratch.appending(path: ".Trash", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
		let trashed = trash.appending(path: "Household.veritas")
		let (session, copy, saver) = try await saverOverABudget()
		try await add("Rainy day", to: session)
		copy.writing.set { [old] in
			copy.writing.set(nil)
			try FileManager.default.moveItem(at: old, to: trashed)
			_ = await saver.locate()
			try FileManager.default.removeItem(at: trashed)
		}

		guard case .failed = await saver.save() else {
			Issue.record("there is no file to save to")
			return
		}

		#expect(await saver.notice == .deleted(name: "Household"))
		#expect(try budgetFiles().isEmpty)
		await session.close()
	}

	@Test func aFileTheWatchFollowedAndWasDeletedThereIsWrittenAgainThere() async throws {
		defer { cleanUp() }
		let moved = elsewhere.appending(path: "Our money.veritas")
		let (session, copy, saver) = try await saverOverABudget()
		try await add("Rainy day", to: session)
		copy.writing.set { [old] in
			copy.writing.set(nil)
			try FileManager.default.moveItem(at: old, to: moved)
			_ = await saver.locate()
			try FileManager.default.removeItem(at: moved)
		}

		guard case .saved = await saver.save() else {
			Issue.record("the save lands")
			return
		}

		#expect(try budgetFiles() == ["Our money.veritas"])
		#expect(try await accounts(in: moved).contains("Rainy day"))
		await session.close()
	}

	/// A saver of the test's own over an open budget, so the test can act while the core works.
	private func saverOverABudget() async throws -> (any BudgetSession, CuedCopy, DocumentSaver) {
		let session = try #require(try await library.createBudget(Self.household, saveAs: old) as? CoreBudgetSession)
		let binding = try #require(await session.document?.saver.binding)
		let bindings = scratch.appending(path: "Bindings", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: bindings.appending(path: binding.id), withIntermediateDirectories: true)
		let copy = CuedCopy(session)
		return (session, copy, DocumentSaver(binding: binding, store: BindingStore(root: bindings), files: files, copy: copy))
	}
}

/// The core's working copy, with the test's own work done as it writes or records a save.
private final class CuedCopy: DocumentWorkingCopy, Sendable {
	private let core: CoreBudgetSession
	let writing = Locked<(@Sendable () async throws -> Void)?>(nil)
	let recording = Locked<(@Sendable () throws -> Void)?>(nil)

	init(_ core: CoreBudgetSession) { self.core = core }

	func writeDocument(to url: URL, device: String) async throws -> DocumentHeader {
		try await writing.value?()
		return try await core.writeDocument(to: url, device: device)
	}

	func recordSaved(_ header: DocumentHeader) async throws {
		try recording.value?()
		try await core.recordSaved(header)
	}

	func renamed(to name: String) async throws { try await core.renamed(to: name) }
}
