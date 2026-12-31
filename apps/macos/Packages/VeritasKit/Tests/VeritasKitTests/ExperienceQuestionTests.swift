import Foundation
import Testing
import VeritasCore
import VeritasTestSupport
@testable import VeritasKit

/// Opening a Veritas budget asks once whether envelopes are new, and never waits for the answer. An import from another app answers it by itself.
@MainActor
struct ExperienceQuestionTests {
	let library = OnboardingLibrary()
	let folder = TestFolder("onboarding")
	let defaults = UserDefaults(suiteName: TestDefaults.suite("veritas-experience"))!
	let hints: FirstTimeHints
	let workspace: WorkspaceModel

	init() {
		hints = FirstTimeHints(defaults: defaults, preferences: defaults)
		let settings = InMemoryBudgetSettings()
		try? settings.rememberBackupFolder(URL(filePath: "/backups"))
		workspace = WorkspaceModel(library: library, localSettings: settings, format: MoneyFormat(), hints: hints, offersBankFile: true, panels: folder.panels)
	}

	private let zip = URL(filePath: "/tmp/Household.zip")
	private let household = URL(filePath: "/tmp/budgets/Household.veritas")

	private func waitUntil(_ condition: () -> Bool) async {
		for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
	}

	@Test func theQuestionIsUpWhileTheFileIsStillOpening() async throws {
		let gate = ImportGate()
		library.openGate = gate
		let opening = Task { await workspace.openDocument(household) }
		await waitUntil { gate.isWaiting }
		let flow = try #require(workspace.onboarding)
		#expect(flow.step == .experience && flow.bringing == "Household")
		#expect(workspace.phase == .working)

		flow.choose(experience: .experienced)
		await flow.advance()
		#expect(flow.isWaitingForBudget, "answered first, so it waits for the budget")
		#expect(hints.experienceLevel == .experienced)
		flow.close()
		#expect(hints.experienceLevel == .experienced, "closing while it waits keeps the answer")
		#expect(workspace.onboarding != nil, "and leaves the budget something to arrive behind")
		gate.open()
		await opening.value
		#expect(workspace.onboarding == nil && workspace.phase == .open)
	}

	@Test func aBudgetThatArrivesFirstWaitsBehindTheQuestion() async throws {
		await workspace.openDocument(household)
		let flow = try #require(workspace.onboarding)
		#expect(workspace.phase == .open && flow.ownsOpenBudget)
		#expect(flow.previewSheet != nil, "the preview shows the budget that came in")
		await flow.advance()
		#expect(workspace.onboarding == nil)
		#expect(hints.experienceLevel == .new)
	}

	@Test func closingTheQuestionKeepsTheDefaultAndIsNotAskedAgain() async throws {
		await workspace.openDocument(household)
		try #require(workspace.onboarding).close()
		#expect(workspace.onboarding == nil && workspace.phase == .open)
		#expect(hints.hasExperienceLevel && hints.experienceLevel == .default)
		await workspace.closeBudget()
		await workspace.openDocument(household)
		#expect(workspace.phase == .open && workspace.onboarding == nil)
	}

	@Test func anImportThatFailsLeavesTheQuestionForLaterAndOneThatWorksAnswersIt() async throws {
		library.importError = .Storage(message: "disk full")
		await workspace.importActualZip(zip)
		#expect(workspace.onboarding == nil && workspace.phase == .empty)
		#expect(workspace.showsAlertOnFirstScreen && workspace.alert != nil)
		#expect(!hints.hasExperienceLevel)
		library.importError = nil
		await workspace.retryFailedAction()
		#expect(workspace.onboarding?.step == .save && !hints.hasExperienceLevel)
		await workspace.saveImport()
		#expect(workspace.phase == .open && workspace.onboarding == nil)
		#expect(hints.hasExperienceLevel && hints.experienceLevel == ExperienceLevel(OnboardingFlow.Experience.some))
	}

	@Test func openingAVeritasBudgetAsksToo() async throws {
		await workspace.openDocument(URL(filePath: "/tmp/budgets/Household.veritas"))
		#expect(workspace.phase == .open)
		#expect(workspace.onboarding?.step == .experience)
	}

	@Test func everyBudgetThePersonChoosesAsksAndOnlyARelaunchDoesNot() async throws {
		let document = URL(filePath: "/tmp/budgets/Household.veritas")
		await workspace.restore(document: document)
		#expect(workspace.phase == .open && workspace.onboarding == nil, "a new window going back to its budget")
		await workspace.closeBudget()
		await workspace.restore(document: document, asking: true)
		#expect(workspace.onboarding?.step == .experience, "a file from Finder that launched Veritas")
	}

	@Test func openRecentAsks() async throws {
		workspace.recents.opened(name: "Household", document: URL(filePath: "/tmp/budgets/Household.veritas"))
		await workspace.switchTo(try #require(workspace.recents.entries.first))
		#expect(workspace.phase == .open)
		#expect(workspace.onboarding?.step == .experience)
	}

	@Test func retryingAFailedOpenAsks() async throws {
		library.openError = .Storage(message: "disk full")
		await workspace.openDocument(URL(filePath: "/tmp/budgets/Household.veritas"))
		#expect(workspace.alert?.offersRetry == true && workspace.onboarding == nil)
		library.openError = nil
		await workspace.retryFailedAction()
		#expect(workspace.phase == .open)
		#expect(workspace.onboarding?.step == .experience)
	}

	@Test func retryingAFailedCopyOrAnOpenAnywayAsks() async throws {
		let document = URL(filePath: "/tmp/budgets/Household.veritas")
		let ways: [(String, (WorkspaceModel) async -> Void)] = [
			("as a copy", { await $0.openAsCopy(PendingCopy(document: document, original: "Household", settings: document)) }),
			("anyway", { await $0.openLeased(PendingLease(document: document, device: "Other Mac", since: .now), mode: .anyway) })
		]
		for (name, open) in ways {
			let workspace = WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), hints: hints, panels: folder.panels)
			library.openError = .Storage(message: "disk full")
			await open(workspace)
			#expect(workspace.alert?.offersRetry == true && workspace.onboarding == nil, Comment(rawValue: name))
			library.openError = nil
			await workspace.retryFailedAction()
			#expect(workspace.phase == .open, Comment(rawValue: name))
			#expect(workspace.onboarding?.step == .experience && workspace.onboarding?.ownsOpenBudget == true, Comment(rawValue: name))
		}
	}

	@Test func aFileOpenedDuringTheQuestionOpensOnceItIsAnsweredOrClosed() async throws {
		let other = URL(filePath: "/tmp/budgets/Other.veritas")
		for isAnswered in [true, false] {
			let fresh = UserDefaults(suiteName: TestDefaults.suite("veritas-experience"))!
			let hints = FirstTimeHints(defaults: fresh, preferences: fresh)
			let workspace = WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), hints: hints, panels: folder.panels)
			library.session = OnboardingSession(name: "Household")
			await workspace.openDocument(household)
			let flow = try #require(workspace.onboarding)
			library.session = OnboardingSession(name: "Other")
			await workspace.openDocument(other)
			#expect(workspace.overview?.name == "Household" && workspace.onboarding === flow, "the question stays")
			if isAnswered { await flow.advance() } else { flow.close() }
			await waitUntil { workspace.overview?.name == "Other" && workspace.phase == .open }
			#expect(workspace.overview?.name == "Other" && workspace.phase == .open)
			#expect(workspace.onboarding == nil, "it was only just answered")
		}
	}

	@Test func aFileOpenedDuringTheLessonOpensWhenItEnds() async throws {
		workspace.replayLesson()
		await workspace.openDocument(URL(filePath: "/tmp/budgets/Other.veritas"))
		#expect(workspace.phase == .empty && workspace.lessonReplay != nil)
		workspace.endLessonReplay()
		await waitUntil { workspace.phase == .open }
		#expect(workspace.phase == .open)
	}

	/// The import behind the question fails while a file from Finder waits: the file opens and the failure
	/// is still read, but its Try Again would import over the budget now open.
	@Test func aFileThatWaitedOutAFailedImportKeepsTheErrorWithoutItsTryAgain() async throws {
		let gate = ImportGate()
		library.importGate = gate
		library.importErrorAfterGate = .Storage(message: "disk full")
		let importing = Task { await workspace.importActualZip(zip) }
		await waitUntil { gate.isWaiting }
		await workspace.openDocument(URL(filePath: "/tmp/budgets/Other.veritas"))
		gate.open()
		await importing.value
		await waitUntil { workspace.phase == .open && workspace.alert != nil }
		#expect(workspace.phase == .open)
		#expect(workspace.alert?.offersRetry == false)
		await workspace.retryFailedAction()
		#expect(library.imported.isEmpty)
	}

	/// The pairs are only offered once, so a file from Finder opens after their sheet closes.
	@Test func aFileThatWaitedBehindAYnabImportLetsItsTransferPairsComeFirst() async throws {
		library.ynabPairs = [Self.pair]
		await workspace.startImport(ofYnab: Self.ynab, named: "From YNAB")
		let flow = try #require(workspace.onboarding)
		library.session = OnboardingSession(name: "Other")
		await workspace.openDocument(Self.other)
		await flow.advance()
		try await Task.sleep(for: .milliseconds(100))
		#expect(workspace.ynabPairs != nil && workspace.overview?.name == "From YNAB")
		workspace.ynabPairs = nil
		await waitUntil { workspace.overview?.name == "Other" && workspace.phase == .open }
		#expect(workspace.overview?.name == "Other" && !workspace.isYnabFollowUpPending)
	}

	@Test func closingTheWindowForgetsTheWaitingFile() async throws {
		library.ynabPairs = [Self.pair]
		await workspace.startImport(ofYnab: Self.ynab, named: "From YNAB")
		let flow = try #require(workspace.onboarding)
		await workspace.openDocument(Self.other)
		await flow.advance()
		#expect(workspace.ynabPairs != nil)
		await workspace.closeWindow()
		try await Task.sleep(for: .milliseconds(100))
		#expect(workspace.phase == .empty && workspace.overview == nil, "nothing opens in a window that's gone")
	}

	@Test func openingTheBudgetJustBroughtInFromFinderChangesNothing() async throws {
		library.ynabPairs = [Self.pair]
		let workspace = WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), hints: hints, panels: folder.panels)
		await workspace.startImport(ofYnab: Self.ynab, named: "From YNAB")
		let flow = try #require(workspace.onboarding)
		await flow.advance()
		#expect(flow.step == .backups)
		await workspace.openDocument(try #require(workspace.overview?.document))
		await flow.skipBackupFolder()
		#expect(workspace.ynabPairs != nil)
		workspace.ynabPairs = nil
		try await Task.sleep(for: .milliseconds(100))
		#expect(workspace.overview?.name == "From YNAB" && workspace.phase == .open && !workspace.isYnabFollowUpPending)
	}

	/// The person chose something else to open, so an earlier file from Finder doesn't open under it.
	@Test func choosingASourceInSetupForgetsTheWaitingFile() async throws {
		workspace.startNewBudgetAtHello()
		let flow = try #require(workspace.onboarding)
		await workspace.openDocument(Self.other)
		await flow.advance()
		flow.choose(source: .veritas)
		await flow.advance()
		try await Task.sleep(for: .milliseconds(100))
		#expect(workspace.isOpenPickerShown && workspace.phase == .empty)
	}

	private static let pair = CsvTransferPair(
		first: CsvPairRow(transactionId: "out", accountId: "checking", accountName: "Checking", date: "2026-11-28"),
		second: CsvPairRow(transactionId: "in", accountId: "savings-account", accountName: "Savings", date: "2026-11-29"),
		amount: 10_000, message: nil, marked: false
	)

	private struct Way {
		/// The `WorkspaceModel` function it goes through.
		let entry: String
		let go: @MainActor (WorkspaceModel) async throws -> Void
	}

	private static let other = URL(filePath: "/tmp/budgets/Other.veritas")
	static let ynab = YnabRequest(
		files: [], format: NumberFormat(currency: "USD", style: .commaDot, hideDecimals: false), dateOrder: nil, confirmCurrency: false,
		accountTypes: [], income: .unanswered, payment: [], hidden: [], incomeGroupName: nil, incomeCategoryName: nil, today: "2026-12-01"
	)
	private static let newBudget = NewBudget(name: "Fresh", currencyCode: "USD", numberStyle: .commaDot, accounts: [], hasRetirementPlan: false, hasHealthSavingsAccount: false)
	private static let csv = Data("Date,Account,Amount\n2026-01-05,Checking,-12.00".utf8)

	private static func recent(in workspace: WorkspaceModel) throws -> RecentBudgets.Entry {
		workspace.recents.opened(name: "Other", document: other)
		return try #require(workspace.recents.entries.first { $0.document.lastPathComponent == other.lastPathComponent })
	}

	/// Every way a person can start an open, an import, a new budget or a switch.
	private static let ways: [Way] = [
		Way(entry: "openDocument") { await $0.openDocument(other) },
		Way(entry: "openOther") { await $0.openOther() },
		Way(entry: "openListedBudget") { await $0.openListedBudget(try recent(in: $0)) },
		Way(entry: "switchTo") { await $0.switchTo(try recent(in: $0)) },
		Way(entry: "openAsCopy") { await $0.openAsCopy(PendingCopy(document: other, original: "Household", settings: other)) },
		Way(entry: "openLeased") { await $0.openLeased(PendingLease(document: other, device: "Other Mac", since: .now), mode: .anyway) },
		Way(entry: "startImport") { await $0.startImport(ofActualZip: URL(filePath: "/tmp/Second.zip")) },
		Way(entry: "reviewYnabFiles") { $0.reviewYnabFiles([YnabFile(name: "Register.csv", bytes: Data())]) },
		Way(entry: "startImport") { await $0.startImport(ofYnab: ynab, named: "From YNAB") },
		Way(entry: "startBudget") { await $0.startBudget(fromAppCsv: csv, named: "Mint.csv", expecting: nil) },
		Way(entry: "reviewAppCsv") { workspace in
			workspace.reviewAppCsv(csv, named: "Mint.csv")
			for _ in 0..<500 where workspace.phase != .open { try await Task.sleep(for: .milliseconds(5)) }
		},
		Way(entry: "createBudget") { await $0.createBudget(newBudget) },
		Way(entry: "startNewBudget") { $0.startNewBudget() },
		Way(entry: "startNewBudgetAtHello") { $0.startNewBudgetAtHello() },
		Way(entry: "start") { $0.start(from: .actual) },
		Way(entry: "start") { workspace in
			#expect(workspace.start(withDropped: [other]))
			for _ in 0..<500 where workspace.phase != .open { try await Task.sleep(for: .milliseconds(5)) }
		},
		Way(entry: "showOpenPicker") { $0.showOpenPicker() },
		Way(entry: "perform") { $0.perform(.openBudget) },
		Way(entry: "replayLesson") { $0.replayLesson() }
	]

	/// What else opens a budget or starts onboarding, and why a failure isn't dropped there.
	private static let notThePersonsChoice: Set<String> = [
		// Veritas going back to a budget by itself keeps an error nobody has read.
		"restore", "reopenMostRecent", "reloadNow", "reopen", "startOnboardingIfFirstLaunch",
		// The same budget stays open.
		"keep", "startFinishingSetup",
		// Steps inside the entries above.
		"open", "startOnboarding", "openWaitingDocument", "firstSave"
	]

	/// Try Again on a failure the person has moved on from would open the old file over the new budget.
	@Test func aFailureDoesNotFollowThePersonIntoWhateverTheyDoNext() async throws {
		for way in Self.ways {
			let name = Comment(rawValue: way.entry)
			let library = OnboardingLibrary()
			let workspace = WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), panels: ScratchPanels(folder: folder.url, toOpen: Self.other))
			library.importError = .Storage(message: "disk full")
			await workspace.importActualZip(zip)
			#expect(workspace.alert?.offersRetry == true, name)
			library.importError = nil
			try await way.go(workspace)
			#expect(workspace.alert == nil, name)
			await workspace.retryFailedAction()
			#expect(!library.imported.contains(zip), name)
		}
	}

	/// A new way to open, import or switch has to join one of the two lists above.
	@Test func everyWayToStartIsListed() throws {
		let source = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/VeritasKit/WorkspaceModel.swift").standardizedFileURL
		let opens = /(?:open\(during:|openDocument\(|startImport\(|createBudget\(|startBudget\(from|startNewBudget\(|startOnboarding\(|showOpenPicker\(|reviewAppCsv\(|reopenMostRecent\(|makeOnboarding\(|[^n]reopen\(document|isOpenPickerShown = true|ynabImport = Ynab|lessonReplay = Budget)/
		var function = ""
		var found: Set<String> = []
		for line in try String(contentsOf: source, encoding: .utf8).split(whereSeparator: \.isNewline) {
			var code = line
			if let declared = line.firstMatch(of: /func (\w+)/) {
				function = String(declared.1)
				// The name in a declaration isn't a call, but a one-line body can hold one.
				code = line.firstIndex(of: "{").map { line[$0...] } ?? ""
			}
			if code.contains(opens) { found.insert(function) }
		}
		let listed = Set(Self.ways.map(\.entry)).union(Self.notThePersonsChoice)
		#expect(found.subtracting(listed).isEmpty, "add these to a list above")
		#expect(listed.subtracting(found).isEmpty, "these no longer open anything")
	}

	@Test func theFirstScreenForgetsItsChoiceOnceABudgetOpens() async throws {
		workspace.start(from: .actual)
		#expect(workspace.chosenSource == .actual, "kept while the panel is up, and if it's cancelled")
		await workspace.importActualZip(zip)
		#expect(workspace.phase == .open)
		#expect(workspace.chosenSource == nil, "so after Close Budget, Return opens the newest recent again")
	}

	@Test func theSourcesThatOpenAPanelLeaveOnboardingForTheFirstScreen() async throws {
		for (source, shown) in [(OnboardingFlow.Source.appCsv, \WorkspaceModel.isAppCsvPickerShown), (.veritas, \.isOpenPickerShown)] {
			workspace.startNewBudgetAtHello()
			let flow = try #require(workspace.onboarding)
			await flow.advance()
			flow.choose(source: source)
			await flow.advance()
			#expect(workspace.onboarding == nil)
			#expect(workspace[keyPath: shown])
			#expect(workspace.chosenSource == source, "the first screen still has it chosen if the panel is cancelled")
		}
	}

	@Test func droppedFilesChooseTheirSource() throws {
		let folder = URL.temporaryDirectory.appending(path: "veritas-drops-\(UUID().uuidString)", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: folder) }
		func file(_ name: String, _ text: String = "") throws -> URL {
			let url = folder.appending(path: name)
			try Data(text.utf8).write(to: url)
			return url
		}
		#expect(BudgetSourceFiles.source(of: [try file("a.zip", "PK db.sqlite metadata.json")]) == .actual)
		#expect(BudgetSourceFiles.source(of: [try file("b.zip", "PK My Plan - Register.csv")]) == .ynab)
		#expect(BudgetSourceFiles.source(of: [try file("My Plan - Register.csv")]) == .ynab)
		#expect(BudgetSourceFiles.source(of: [try file("transactions.csv")]) == .appCsv)
		#expect(BudgetSourceFiles.source(of: [try file("bank.QFX")]) == .bankFile)
		#expect(BudgetSourceFiles.source(of: [try file("Household.veritas")]) == .veritas)
		#expect(BudgetSourceFiles.source(of: [try file("photo.png")]) == nil)
	}
}
