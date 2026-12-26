import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Every way into Veritas asks once whether envelopes are new, and an import never waits for the answer.
@MainActor
struct ExperienceQuestionTests {
	let library = OnboardingLibrary()
	let defaults = UserDefaults(suiteName: "veritas-experience-\(UUID().uuidString)")!
	let hints: FirstTimeHints
	let workspace: WorkspaceModel

	init() {
		hints = FirstTimeHints(defaults: defaults, preferences: defaults)
		let settings = InMemoryBudgetSettings()
		try? settings.rememberBackupFolder(URL(filePath: "/backups"))
		workspace = WorkspaceModel(library: library, localSettings: settings, format: MoneyFormat(), hints: hints, offersBankFile: true)
	}

	private let zip = URL(filePath: "/tmp/Household.zip")

	private func waitUntil(_ condition: () -> Bool) async {
		for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
	}

	@Test func theQuestionIsUpWhileTheFileIsStillBeingRead() async throws {
		let gate = ImportGate()
		library.importGate = gate
		let importing = Task { await workspace.importActualZip(zip) }
		await waitUntil { gate.isWaiting }
		let flow = try #require(workspace.onboarding)
		#expect(flow.step == .experience && flow.bringing == "Household")
		#expect(library.imported.isEmpty, "the import hasn't finished")

		flow.choose(experience: .experienced)
		await flow.advance()
		#expect(flow.isWaitingForBudget, "answered first, so it waits for the budget")
		#expect(hints.experienceLevel == .experienced)
		flow.close()
		#expect(hints.experienceLevel == .experienced, "closing while it waits keeps the answer")
		#expect(workspace.onboarding != nil, "and leaves the budget something to arrive behind")
		gate.open()
		await importing.value
		#expect(workspace.onboarding == nil && workspace.phase == .open)
	}

	@Test func aBudgetThatArrivesFirstWaitsBehindTheQuestion() async throws {
		await workspace.importActualZip(zip)
		let flow = try #require(workspace.onboarding)
		#expect(workspace.phase == .open && flow.ownsOpenBudget)
		#expect(flow.previewSheet != nil, "the preview shows the budget that came in")
		await flow.advance()
		#expect(workspace.onboarding == nil)
		#expect(hints.experienceLevel == .new)
	}

	@Test func closingTheQuestionKeepsTheDefaultAndIsNotAskedAgain() async throws {
		await workspace.importActualZip(zip)
		try #require(workspace.onboarding).close()
		#expect(workspace.onboarding == nil && workspace.phase == .open)
		#expect(hints.hasExperienceLevel && hints.experienceLevel == .default)
		await workspace.closeBudget()
		await workspace.importActualZip(zip)
		#expect(workspace.onboarding == nil)
	}

	@Test func aFailedImportTakesTheQuestionAwayAndAsksOnTheNextTry() async throws {
		library.importError = .Storage(message: "disk full")
		await workspace.importActualZip(zip)
		#expect(workspace.onboarding == nil && workspace.phase == .empty)
		#expect(workspace.showsAlertOnFirstScreen && workspace.alert != nil)
		#expect(!hints.hasExperienceLevel)
		library.importError = nil
		await workspace.retryFailedAction()
		#expect(workspace.phase == .open)
		#expect(workspace.onboarding?.step == .experience)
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

	/// Try Again on a failure the person has moved on from would import the old file over the new budget.
	@Test func aFailureDoesNotFollowThePersonIntoWhateverTheyDoNext() async throws {
		let ways: [(String, (WorkspaceModel) async -> Void)] = [
			("another budget", { await $0.openDocument(URL(filePath: "/tmp/budgets/Other.veritas")) }),
			("a new budget", { $0.startNewBudget() }),
			("Open Budget", { $0.showOpenPicker() }),
			("the lesson", { $0.replayLesson() })
		]
		for (name, goOn) in ways {
			let workspace = WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
			library.importError = .Storage(message: "disk full")
			await workspace.importActualZip(zip)
			#expect(workspace.alert != nil)
			library.importError = nil
			let imported = library.imported.count
			await goOn(workspace)
			#expect(workspace.alert == nil, Comment(rawValue: name))
			await workspace.retryFailedAction()
			#expect(library.imported.count == imported, "\(name): nothing left to retry")
		}
	}

	@Test func theFirstScreenForgetsItsChoiceOnceABudgetOpens() async throws {
		workspace.start(from: .actual)
		#expect(workspace.chosenSource == .actual, "kept while the panel is up, and if it's cancelled")
		await workspace.importActualZip(zip)
		#expect(workspace.chosenSource == nil, "so after Close Budget, Return opens the newest recent again")
	}

	@Test func aYnabImportAsksWhileTheBudgetIsMade() async throws {
		let request = YnabRequest(
			files: [], format: NumberFormat(currency: "USD", style: .commaDot, hideDecimals: false), dateOrder: nil, confirmCurrency: false,
			accountTypes: [], income: .unanswered, payment: [], hidden: [], incomeGroupName: nil, incomeCategoryName: nil, today: "2026-12-01"
		)
		await workspace.createYnabBudget(name: "From YNAB", request: request)
		let flow = try #require(workspace.onboarding)
		#expect(flow.step == .experience && flow.ownsOpenBudget)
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
