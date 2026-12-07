import Foundation
import Testing
import VeritasCore
import VeritasKit

@MainActor
struct OnboardingFlowTests {
	let library = OnboardingLibrary()
	let settings = InMemoryBudgetSettings()
	let defaults: UserDefaults
	let suite = "veritas-onboarding-tests-\(UUID().uuidString)"
	let workspace: WorkspaceModel

	init() {
		defaults = UserDefaults(suiteName: suite)!
		workspace = WorkspaceModel(library: library, localSettings: settings, format: MoneyFormat(), hints: FirstTimeHints(defaults: defaults))
	}

	private func startFlow(offersBankFile: Bool = false) async throws -> OnboardingFlow {
		let workspace = offersBankFile ? WorkspaceModel(library: library, localSettings: settings, format: MoneyFormat(), hints: FirstTimeHints(defaults: defaults), offersBankFile: true) : workspace
		workspace.startNewBudget()
		let flow = try #require(workspace.onboarding)
		await flow.loadCurrencies()
		return flow
	}

	private func walk(_ flow: OnboardingFlow, to step: OnboardingFlow.Step) async {
		var guardrail = 0
		while flow.step != step, guardrail < 20 {
			await flow.advance()
			guardrail += 1
		}
	}

	// MARK: Forks

	@Test func aNewcomerWalksHelloThroughTheLessonToSetup() async throws {
		let flow = try await startFlow()
		#expect(flow.path == [.hello, .source, .experience, .lesson, .basics, .income, .paycheckSavings, .accounts, .envelopes, .assign])
		#expect(flow.step == .hello)
		#expect(flow.progress == 0)
	}

	@Test func anExperiencedPersonSkipsTheLesson() async throws {
		let flow = try await startFlow()
		flow.choose(experience: .experienced)
		#expect(!flow.path.contains(.lesson))
		flow.choose(experience: .some)
		#expect(flow.path.contains(.lesson))
	}

	@Test func importingFromActualSkipsTheLessonAndSetup() async throws {
		let flow = try await startFlow()
		flow.choose(source: .actual)
		#expect(flow.path == [.hello, .source, .importFile, .ready])
	}

	@Test func theBankFileTileAndStepAppearOnlyWhenTheAppCanImportOne() async throws {
		let plain = try await startFlow()
		#expect(plain.sources == [.actual, .fresh])
		plain.choose(source: .bankFile)
		#expect(plain.path.contains(.bankFile), "the step is in the path once chosen, but no tile offers it")

		let capable = try await startFlow(offersBankFile: true)
		#expect(capable.sources == [.actual, .bankFile, .fresh])
		capable.choose(source: .bankFile)
		#expect(capable.path.suffix(2) == [.bankFile, .assign])
	}

	@Test func progressGrowsAcrossThePath() async throws {
		let flow = try await startFlow()
		await flow.advance()
		let afterHello = flow.progress
		await flow.advance()
		#expect(afterHello > 0)
		#expect(flow.progress > afterHello)
	}

	// MARK: Defaults

	@Test func returnCanContinueOnEveryStepWithTheDefaults() async throws {
		let flow = try await startFlow()
		var visited: [OnboardingFlow.Step] = []
		while flow.step != .assign {
			#expect(flow.canContinue, "\(flow.step) must always continue")
			visited.append(flow.step)
			await flow.advance()
			#expect(flow.step != visited.last, "\(visited.last!) did not move on")
		}
		#expect(visited == [.hello, .source, .experience, .lesson, .basics, .income, .paycheckSavings, .accounts, .envelopes])
	}

	@Test func theDefaultsMakeAMyBudgetWithCheckingAndSavings() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .envelopes)
		let budget = try #require(library.created.first)
		#expect(budget.name == "My Budget")
		#expect(budget.accounts.map(\.name) == ["Checking", "Savings"])
		#expect(workspace.phase == .open)
	}

	@Test func theUsualEnvelopesAreAlreadyPickedAndTheRestAreHiddenOnContinue() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .envelopes)
		let picked = Set(flow.picks.groups.flatMap(\.envelopes).filter(\.isPicked).map(\.name))
		#expect(picked == ["Rent", "Groceries", "Dining Out", "Miscellaneous", "Savings"])
		#expect(!flow.picks.groups.contains { $0.name == "Paycheck Deductions" })

		await flow.advance()
		#expect(flow.step == .assign)
		#expect(library.session.hidden("hobbies"))
		#expect(library.session.hidden("vacation"))
		#expect(!library.session.hidden("rent"))
		#expect(flow.assign?.rows.map(\.name) == ["Rent", "Groceries", "Dining Out", "Miscellaneous", "Savings"])
	}

	@Test func aLoanAccountPicksTheEnvelopesItsPaymentsWriteInto() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .accounts)
		flow.setup.addAccount()
		flow.setup.accounts[4].name = "Car loan"
		flow.setup.accounts[4].type = .autoLoan
		flow.setup.accounts[4].balance = "9800"
		await flow.advance()
		let picked = Set(flow.picks.groups.flatMap(\.envelopes).filter(\.isPicked).map(\.name))
		#expect(picked.isSuperset(of: ["Loan Principal", "Interest and Fees"]))
		await flow.advance()
		#expect(!library.session.hidden("principal"))
		#expect(!library.session.hidden("interest"))
	}

	@Test func withoutALoanThoseEnvelopesStayHidden() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .assign)
		#expect(library.session.hidden("principal"))
	}

	@Test func aCustomEnvelopeJoinsThePicksAndTheBudget() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .envelopes)
		flow.customEnvelopeName = "Pet Care"
		await flow.addCustomEnvelope()
		#expect(flow.customEnvelopeName.isEmpty)
		let added = try #require(flow.picks.groups.flatMap(\.envelopes).first { $0.name == "Pet Care" })
		#expect(added.isPicked)
		await flow.advance()
		#expect(flow.assign?.rows.map(\.name).contains("Pet Care") == true)
	}

	// MARK: Income

	@Test func anUnreadablePaycheckStaysOnTheStepAndAReadableOneMovesOn() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .income)
		flow.paycheckText = "abc"
		await flow.advance()
		#expect(flow.step == .income)
		#expect(flow.paycheckProblem == "Can't read abc as an amount.")
		flow.paycheckText = "2,000"
		await flow.advance()
		#expect(flow.step == .paycheckSavings)
		#expect(flow.paycheckProblem == nil)
	}

	@Test func thePaycheckIsKeptBesideTheBudgetOnceItExists() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .income)
		flow.paycheckText = "2,000"
		flow.cadence = .weekly
		await walk(flow, to: .envelopes)
		let directory = try #require(workspace.overview?.directory)
		#expect(settings.paycheckPlan(for: directory) == PaycheckPlan(amount: 200_000, cadence: .weekly))
	}

	@Test func aBlankPaycheckKeepsNothing() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .envelopes)
		let directory = try #require(workspace.overview?.directory)
		#expect(settings.paycheckPlan(for: directory) == nil)
	}

	// MARK: Back

	@Test func backStopsBeingOfferedOnceTheBudgetExists() async throws {
		let flow = try await startFlow()
		#expect(!flow.canGoBack)
		await walk(flow, to: .accounts)
		#expect(flow.canGoBack)
		await flow.goBack()
		#expect(flow.step == .paycheckSavings)
		await walk(flow, to: .envelopes)
		#expect(!flow.canGoBack, "going back would make a second budget")
	}

	// MARK: Finishing

	@Test func assigningEverythingLandsOnTheBudgetWithNothingPending() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .assign)
		let assign = try #require(flow.assign)
		#expect(assign.toBudget == OnboardingSession.income)
		let target = try #require(assign.restTarget)
		#expect(target.name == "Savings")
		await assign.putRest(into: target.id)
		#expect(assign.isAllAssigned)
		await flow.advance()
		#expect(workspace.onboarding == nil)
		#expect(!workspace.isSetupPending)
		#expect(workspace.destination == .screen(.budget))
		#expect(FirstTimeHints(defaults: defaults).hasSeenOnboarding)
	}

	@Test func typingAnAmountSetsThatEnvelopeThroughTheCore() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .assign)
		let assign = try #require(flow.assign)
		assign.edit("rent", text: "1,500")
		await assign.commit("rent")
		#expect(assign.toBudget == OnboardingSession.income - 150_000)
		#expect(library.session.commands.contains(.setBudget(month: BudgetScreenModel.currentMonth(), categoryId: "rent", amount: 150_000)))
		assign.edit("groceries", text: "lots")
		await assign.commit("groceries")
		#expect(assign.rows.first { $0.id == "groceries" }?.problem == "Can't read lots as an amount.")
	}

	@Test func skippingTheAssignmentLeavesTheOfferOnTheBudgetScreen() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .assign)
		flow.skipAssignment()
		#expect(workspace.onboarding == nil)
		#expect(workspace.isSetupPending)
		#expect(workspace.destination == .screen(.budget))
		let directory = try #require(workspace.overview?.directory)
		#expect(settings.isSetupPending(for: directory))
	}

	@Test func continuingWithMoneyLeftCountsAsSkipping() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .assign)
		await flow.advance()
		#expect(workspace.isSetupPending)
	}

	@Test func theBudgetScreenOfferResumesAtTheAssignmentAndClearsWhenDone() async throws {
		let first = try await startFlow()
		await walk(first, to: .assign)
		first.skipAssignment()

		await workspace.startFinishingSetup()
		let resumed = try #require(workspace.onboarding)
		#expect(resumed.step == .assign)
		#expect(resumed.path == [.assign])
		#expect(!resumed.canGoBack)
		let assign = try #require(resumed.assign)
		await assign.putRest(into: try #require(assign.restTarget).id)
		await resumed.advance()
		#expect(workspace.onboarding == nil)
		#expect(!workspace.isSetupPending)
	}

	@Test func closingBeforeABudgetExistsLeavesNothingBehind() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .basics)
		flow.close()
		#expect(workspace.onboarding == nil)
		#expect(workspace.phase == .empty)
		#expect(library.created.isEmpty)
		#expect(FirstTimeHints(defaults: defaults).hasSeenOnboarding)
	}

	@Test func closingAfterTheBudgetExistsLeavesTheAssignmentForLater() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .envelopes)
		flow.close()
		#expect(workspace.phase == .open)
		#expect(workspace.isSetupPending)
	}

	// MARK: Import

	@Test func importingShowsWhatWasFoundAndConfirmingLands() async throws {
		let flow = try await startFlow()
		flow.choose(source: .actual)
		await flow.advance()
		await flow.advance()
		#expect(flow.step == .importFile)
		#expect(!flow.canContinue)
		await flow.importActualZip(URL(filePath: "/tmp/export.zip"))
		#expect(library.imported == [URL(filePath: "/tmp/export.zip")])
		let found = try #require(flow.found)
		#expect(found.accounts == 2)
		#expect(found.envelopes == 10)
		#expect(found.bills == 0)
		#expect(flow.canContinue)
		await flow.advance()
		#expect(flow.step == .ready)
		#expect(flow.readyLine?.contains("left to assign") == true)
		await flow.advance()
		#expect(workspace.onboarding == nil)
		#expect(!workspace.isSetupPending)
		#expect(workspace.destination == .screen(.budget))
	}

	@Test func choosingADifferentFileSendsTheImportToTheTrash() async throws {
		let flow = try await startFlow()
		flow.choose(source: .actual)
		await flow.advance()
		await flow.advance()
		await flow.importActualZip(URL(filePath: "/tmp/export.zip"))
		await flow.discardImport()
		#expect(flow.found == nil)
		#expect(library.trashed.count == 1)
		#expect(workspace.phase == .empty)
	}

	@Test func aFileThatIsNotABudgetStaysOnTheImportStep() async throws {
		library.importError = .NotAnActualBudget(message: "Not an Actual budget.")
		let flow = try await startFlow()
		flow.choose(source: .actual)
		await flow.advance()
		await flow.advance()
		await flow.importActualZip(URL(filePath: "/tmp/other.zip"))
		#expect(flow.found == nil)
		#expect(flow.step == .importFile)
		#expect(workspace.alert != nil)
	}

	// MARK: Entry

	@Test func firstLaunchStartsOnceAndOnlyWhenNothingElseHasHappened() async throws {
		workspace.startOnboardingIfFirstLaunch()
		#expect(workspace.onboarding?.entry == .firstLaunch)
		workspace.onboarding?.close()
		#expect(workspace.onboarding == nil)
		workspace.startOnboardingIfFirstLaunch()
		#expect(workspace.onboarding == nil, "it never comes back by itself once seen")
	}

	@Test func aWorkspaceWithoutHintsNeverStartsItself() {
		let plain = WorkspaceModel(library: library, format: MoneyFormat())
		plain.startOnboardingIfFirstLaunch()
		#expect(plain.onboarding == nil)
	}

	@Test func resettingHintsDoesNotRerunOnboarding() async throws {
		workspace.startOnboardingIfFirstLaunch()
		workspace.onboarding?.close()
		workspace.resetAllHints()
		workspace.startOnboardingIfFirstLaunch()
		#expect(workspace.onboarding == nil)
	}

	@Test func theLessonReplayTouchesNoBudget() async throws {
		workspace.replayLesson()
		let lesson = try #require(workspace.lessonReplay)
		for envelope in lesson.envelopes { lesson.place(into: envelope.id) }
		workspace.endLessonReplay()
		#expect(workspace.lessonReplay == nil)
		#expect(workspace.phase == .empty)
		#expect(library.created.isEmpty)
	}
}
