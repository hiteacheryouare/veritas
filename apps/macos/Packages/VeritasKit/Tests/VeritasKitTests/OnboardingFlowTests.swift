import Foundation
import Testing
import VeritasCore
import VeritasTestSupport
@testable import VeritasKit

@MainActor
struct OnboardingFlowTests {
	let library = OnboardingLibrary()
	let folder = TestFolder("onboarding")
	let settings = InMemoryBudgetSettings()
	let defaults: UserDefaults
	let suite = TestDefaults.suite("veritas-onboarding-tests")
	let workspace: WorkspaceModel

	init() {
		defaults = UserDefaults(suiteName: suite)!
		try? settings.rememberBackupFolder(URL(filePath: "/backups"))
		workspace = WorkspaceModel(library: library, localSettings: settings, format: MoneyFormat(), hints: FirstTimeHints(defaults: defaults, preferences: defaults), panels: folder.panels)
	}

	private func startFlow(offersBankFile: Bool = false) async throws -> OnboardingFlow {
		let workspace = offersBankFile ? WorkspaceModel(library: library, localSettings: settings, format: MoneyFormat(), hints: FirstTimeHints(defaults: defaults), offersBankFile: true, panels: folder.panels) : workspace
		workspace.startNewBudgetAtHello()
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

	@Test func newBudgetOpensOnTheExperienceQuestion() async throws {
		workspace.startNewBudget()
		let flow = try #require(workspace.onboarding)
		#expect(flow.step == .experience)
		#expect(Array(flow.path.drop { $0 != flow.step }) == [.experience, .lesson, .basics, .income, .paycheckSavings, .accounts, .save, .envelopes, .assign])
		#expect(flow.canGoBack)
		await flow.goBack()
		#expect(flow.step == .source, "Back still reaches the question New budget skipped")
	}

	@Test func backFromNewBudgetsFirstQuestionReachesHelloAndComesForwardToABudget() async throws {
		workspace.startNewBudget()
		let flow = try #require(workspace.onboarding)
		await flow.loadCurrencies()
		await flow.goBack()
		await flow.goBack()
		#expect(flow.step == .hello)
		#expect(!flow.canGoBack)
		await flow.advance()
		#expect(flow.step == .source)
		await flow.advance()
		#expect(flow.step == .experience)
		await walk(flow, to: .envelopes)
		#expect(flow.step == .envelopes)
		#expect(workspace.phase == .open)
		#expect(library.created.count == 1)
	}

	@Test func backToTheSourceQuestionFromNewBudgetCanStillChooseAnImport() async throws {
		workspace.startNewBudget()
		let flow = try #require(workspace.onboarding)
		await flow.goBack()
		flow.choose(source: .ynab)
		await flow.advance()
		#expect(flow.step == .importFile)
		await flow.goBack()
		#expect(flow.step == .source)
	}

	@Test func leavingNewBudgetAtItsFirstQuestionLeavesNothingBehind() async throws {
		workspace.startNewBudget()
		let flow = try #require(workspace.onboarding)
		flow.close()
		#expect(workspace.onboarding == nil)
		#expect(workspace.phase == .empty)
		#expect(library.created.isEmpty)
	}

	@Test func newBudgetSkipsAheadWhenTheAppAlsoOffersABankFile() async throws {
		let bank = WorkspaceModel(library: library, localSettings: settings, format: MoneyFormat(), hints: FirstTimeHints(defaults: defaults), offersBankFile: true, panels: folder.panels)
		bank.startNewBudget()
		let flow = try #require(bank.onboarding)
		#expect(flow.step == .experience)
		await flow.goBack()
		#expect(flow.step == .source)
	}

	@Test func theFirstLaunchStillOpensOnHello() async throws {
		workspace.startOnboardingIfFirstLaunch()
		#expect(workspace.onboarding?.entry == .firstLaunch)
		#expect(workspace.onboarding?.step == .hello)
	}

	@Test func aNewcomerWalksHelloThroughTheLessonToSetup() async throws {
		let flow = try await startFlow()
		#expect(flow.path == [.hello, .source, .experience, .lesson, .basics, .income, .paycheckSavings, .accounts, .save, .envelopes, .assign])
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

	@Test func theExperienceChosenIsKeptOnlyOnceOnboardingFinishes() async throws {
		let hints = FirstTimeHints(defaults: defaults, preferences: defaults)
		let before = hints.experienceLevel
		let flow = try await startFlow()
		flow.choose(experience: .experienced)
		#expect(hints.experienceLevel == before, "nothing is kept while the flow is still open")
		flow.close()
		#expect(hints.experienceLevel == before, "closed before a budget existed, so it's dismissed")

		let again = try await startFlow()
		again.choose(experience: .experienced)
		await walk(again, to: .assign)
		#expect(hints.experienceLevel == before)
		await again.skipAssignment()
		#expect(hints.experienceLevel == ExperienceLevel(OnboardingFlow.Experience.experienced))
	}

	@Test func anImportSkipsTheQuestionTheLessonAndSetup() async throws {
		for source in [OnboardingFlow.Source.actual, .ynab] {
			let flow = try await startFlow()
			flow.choose(source: source)
			#expect(flow.path == [.hello, .source, .importFile, .save])
			flow.close()
		}
	}

	@Test func theBankFileTileAndStepAppearOnlyWhenTheAppCanImportOne() async throws {
		let plain = try await startFlow()
		#expect(plain.sources == [.fresh, .actual, .ynab, .appCsv, .veritas])
		plain.choose(source: .bankFile)
		#expect(plain.path.contains(.bankFile), "the step is in the path once chosen, but no tile offers it")

		let capable = try await startFlow(offersBankFile: true)
		#expect(capable.sources == [.fresh, .actual, .ynab, .bankFile, .appCsv, .veritas])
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
		#expect(visited == [.hello, .source, .experience, .lesson, .basics, .income, .paycheckSavings, .accounts, .save, .envelopes])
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
		#expect(flow.paycheckProblem == "We can't read abc as an amount.")
		flow.paycheckText = "2,000"
		await flow.advance()
		#expect(flow.step == .paycheckSavings)
		#expect(flow.paycheckProblem == nil)
	}

	@Test func aPaycheckOfZeroAsksForOneAmountMoreThanZero() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .income)
		flow.paycheckText = "0"
		await flow.advance()
		#expect(flow.step == .income)
		#expect(flow.paycheckProblem == "Enter an amount more than zero, or leave this blank.")
	}

	@Test func thePaycheckBecomesAnIncomeBillThroughTheCoreOnceTheBudgetExists() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .income)
		flow.paycheckText = "2,000"
		flow.cadence = .weekly
		await walk(flow, to: .envelopes)
		#expect(library.session.commands.contains(.createPaycheckBill(amount: 200_000, cadence: .weekly, accountId: "checking", nextPayday: nil)))
	}

	// MARK: The next payday (docs/finance/bills.md BL-5 rules 16 and 17)

	@Test func aPickedPaydayReadsBackFromTheCoreAndRidesInTheBill() async throws {
		try await AppClock.$override.withValue(AppClock(day: "2026-12-21")) {
			let flow = try await startFlow()
			await walk(flow, to: .income)
			flow.paycheckText = "600"
			flow.cadence = .weekly
			#expect(flow.payday == nil, "nothing is picked until the person says they know it")
			flow.picksNextPayday = true
			flow.nextPayday = try #require(CivilDate.date("2026-12-26"))
			let payday = try #require(flow.payday)
			#expect(payday.start == "2026-12-26")
			#expect(payday.shown == "2026-12-25")
			let line = OnboardingWords.Income.payday(payday, cadence: flow.cadence)
			#expect(line == "December 26 is a Saturday, so the paycheck is expected the Friday before, December 25. Your next paycheck is expected Friday, December 25, then every week on the Friday before.")
			await walk(flow, to: .envelopes)
			#expect(library.session.commands.contains(.createPaycheckBill(amount: 60_000, cadence: .weekly, accountId: "checking", nextPayday: "2026-12-26")))
		}
	}

	@Test func aPaydayThatGoesStalePastMidnightMakesTheBillFromTheGuess() async throws {
		let flow = try await AppClock.$override.withValue(AppClock(day: "2026-12-21")) {
			let flow = try await startFlow()
			await walk(flow, to: .income)
			flow.paycheckText = "600"
			flow.cadence = .weekly
			flow.picksNextPayday = true
			flow.nextPayday = try #require(CivilDate.date("2026-12-21"))
			#expect(flow.paydayProblem == nil, "today is a fine payday")
			await walk(flow, to: .accounts)
			return flow
		}
		await AppClock.$override.withValue(AppClock(day: "2026-12-22")) {
			await walk(flow, to: .envelopes)
		}
		#expect(library.session.commands.contains(.createPaycheckBill(amount: 60_000, cadence: .weekly, accountId: "checking", nextPayday: nil)))
	}

	@Test func aPaydayBeforeTodayStopsAtTheQuestionWithTheCoresReason() async throws {
		try await AppClock.$override.withValue(AppClock(day: "2026-12-21")) {
			let flow = try await startFlow()
			await walk(flow, to: .income)
			flow.paycheckText = "600"
			flow.picksNextPayday = true
			flow.nextPayday = try #require(CivilDate.date("2026-12-20"))
			#expect(flow.paydayProblem == "December 20, 2026 is before today. Pick the next payday, today or later.")
			await flow.advance()
			#expect(flow.step == .income)
			flow.nextPayday = try #require(CivilDate.date("2026-12-22"))
			#expect(flow.paydayProblem == nil)
			await flow.advance()
			#expect(flow.step == .paycheckSavings)
		}
	}

	@Test func twiceMonthlyReadsBackBothDaysAndVariesTakesNoDate() async throws {
		try await AppClock.$override.withValue(AppClock(day: "2026-12-21")) {
			let flow = try await startFlow()
			await walk(flow, to: .income)
			flow.cadence = .twiceMonthly
			flow.picksNextPayday = true
			flow.nextPayday = try #require(CivilDate.date("2027-01-05"))
			let payday = try #require(flow.payday)
			#expect(OnboardingWords.Income.payday(payday, cadence: .twiceMonthly) == "Your next paycheck is expected Tuesday, January 5, then on the 5th and the 20th of each month.")
			flow.cadence = .varies
			#expect(flow.payday == nil)
			#expect(flow.paydayProblem == nil)
		}
	}

	@Test func aThirtiethOrTwentyNinthReadsBackAsTheLastDayOfEachMonth() async throws {
		let lastDay = "Not every month has a 30th, so we use the last day of each month, which is sometimes the 31st."
		try await AppClock.$override.withValue(AppClock(day: "2026-12-21")) {
			let flow = try await startFlow()
			await walk(flow, to: .income)
			flow.paycheckText = "2,400"
			flow.cadence = .monthly
			flow.picksNextPayday = true
			flow.nextPayday = try #require(CivilDate.date("2026-12-30"))
			let monthly = try #require(flow.payday)
			#expect(monthly.start == "2026-12-30")
			#expect(monthly.first == "2026-12-31")
			#expect(monthly.days == [-1])
			#expect(OnboardingWords.Income.payday(monthly, cadence: .monthly) == "\(lastDay) Your next paycheck is expected Thursday, December 31, then on the last day of each month.")

			flow.cadence = .twiceMonthly
			let twice = try #require(flow.payday)
			#expect(OnboardingWords.Income.payday(twice, cadence: .twiceMonthly) == "\(lastDay) Your next paycheck is expected Thursday, December 31, then on the 15th and the last day of each month.")

			flow.nextPayday = try #require(CivilDate.date("2026-12-29"))
			let twentyNinth = try #require(flow.payday)
			#expect(OnboardingWords.Income.payday(twentyNinth, cadence: .twiceMonthly) == "Not every month has a 29th, so we use the last day of each month, which is sometimes the 30th or 31st. Your next paycheck is expected Thursday, December 31, then on the 14th and the last day of each month.")
		}
		try await AppClock.$override.withValue(AppClock(day: "2027-01-21")) {
			let flow = try await startFlow()
			await walk(flow, to: .income)
			flow.cadence = .monthly
			flow.picksNextPayday = true
			flow.nextPayday = try #require(CivilDate.date("2027-01-30"))
			let weekend = try #require(flow.payday)
			#expect(OnboardingWords.Income.payday(weekend, cadence: .monthly) == "\(lastDay) January 31 is a Sunday, so the paycheck is expected the Friday before, January 29. Your next paycheck is expected Friday, January 29, then on the last day of each month, or the Friday before when that is a weekend.")
		}
	}

	@Test func theDayWordsNameTheLastDay() {
		#expect(OnboardingWords.Income.days([15, -1]) == "the 15th and the last day")
		#expect(OnboardingWords.Income.days([1, 21]) == "the 1st and the 21st")
		#expect(OnboardingWords.Income.days([2, 23]) == "the 2nd and the 23rd")
		#expect(OnboardingWords.Income.days([12]) == "the 12th")
	}

	@Test func aBlankPaycheckWritesNothing() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .envelopes)
		let wrote = library.session.commands.contains { if case .createPaycheckBill = $0 { true } else { false } }
		#expect(!wrote)
	}

	// MARK: Back

	@Test func nothingIsMadeBeforeSaveAndBackReachesEveryStepUntilThen() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .save)
		#expect(library.created.isEmpty && workspace.phase == .empty)
		#expect(flow.budgetName == NewBudgetSetup.defaultName && flow.accountCount == 2)
		await flow.goBack()
		#expect(flow.step == .accounts)
		flow.setup.accounts[1].isOn = false
		await flow.advance()
		#expect(flow.accountCount == 1, "the answers are read again")
		flow.close()
		#expect(library.created.isEmpty && workspace.phase == .empty)
	}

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
		#expect(assign.rows.first { $0.id == "groceries" }?.problem == "We can't read lots as an amount.")
	}

	/// The button that opens the budget, pressed with an amount still in its field.
	@Test func anAmountStillInItsFieldIsAssignedBeforeTheBudgetOpens() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .assign)
		let assign = try #require(flow.assign)
		assign.edit("rent", text: "1,500")
		assign.edit("groceries", text: "lots")
		await flow.advance()
		#expect(flow.step == .assign && workspace.onboarding != nil, "it waits for the one nobody can read")
		#expect(assign.rows.first { $0.id == "groceries" }?.problem == "We can't read lots as an amount.")

		assign.edit("groceries", text: "200")
		async let left: Void = { await assign.commit("groceries") }()
		await flow.advance()
		await left
		#expect(workspace.onboarding == nil)
		let written = library.session.commands.filter { if case .setBudget = $0 { true } else { false } }
		let month = BudgetScreenModel.currentMonth()
		#expect(written == [.setBudget(month: month, categoryId: "rent", amount: 150_000), .setBudget(month: month, categoryId: "groceries", amount: 20_000)], "once each")
	}

	@Test func theRestIsWhatIsLeftAfterWhatWasTyped() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .assign)
		let assign = try #require(flow.assign)
		assign.edit("rent", text: "1,500")
		await assign.putRest(into: try #require(assign.restTarget).id)
		#expect(assign.isAllAssigned && !assign.isOver)
	}

	@Test func skippingTheAssignmentLeavesTheOfferOnTheBudgetScreen() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .assign)
		await flow.skipAssignment()
		#expect(workspace.onboarding == nil)
		#expect(workspace.isSetupPending)
		#expect(workspace.destination == .screen(.budget))
		let directory = try #require(workspace.overview?.document)
		#expect(settings.isSetupPending(for: directory))
	}

	@Test func anAmountStillInItsFieldIsAssignedWhenTheRestIsLeftForLater() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .assign)
		let assign = try #require(flow.assign)
		assign.edit("groceries", text: "lots")
		assign.edit("rent", text: "1,500")
		async let left: Void = { await assign.commit("rent") }()
		async let again: Void = flow.skipAssignment()
		await flow.skipAssignment()
		_ = await (left, again)
		#expect(workspace.onboarding == nil, "the one nobody can read doesn't keep them here")
		#expect(workspace.isSetupPending && workspace.alert == nil)
		let written = library.session.commands.filter { if case .setBudget = $0 { true } else { false } }
		#expect(written == [.setBudget(month: BudgetScreenModel.currentMonth(), categoryId: "rent", amount: 150_000)], "once")
	}

	@Test func leavingForLaterWithEveryDollarTypedLeavesNothingToFinish() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .assign)
		try #require(flow.assign).edit("rent", text: "\(OnboardingSession.income / 100)")
		await flow.skipAssignment()
		#expect(workspace.onboarding == nil && !workspace.isSetupPending)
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
		await first.skipAssignment()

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

	private func openImportStep(in workspace: WorkspaceModel? = nil) async throws -> OnboardingFlow {
		let workspace = workspace ?? self.workspace
		workspace.startNewBudgetAtHello()
		let flow = try #require(workspace.onboarding)
		flow.choose(source: .actual)
		await flow.advance()
		await flow.advance()
		#expect(flow.step == .importFile)
		return flow
	}

	private static let export = URL(filePath: "/tmp/export.zip")

	@Test func anImportIsReadThenSavedAndLandsOnTheBudgetScreen() async throws {
		let flow = try await openImportStep()
		#expect(!flow.canContinue)
		await flow.importActualZip(Self.export)
		#expect(flow.step == .save, "it goes on by itself")
		#expect(library.imported == [Self.export])
		let found = try #require(flow.found)
		#expect((found.name, found.accounts, found.envelopes, found.bills) == ("Imported", 2, 10, 0))
		#expect(flow.previewSheet == found.sheet && flow.createdAccountGroups?.count == 1, "the preview shows what was read")
		#expect(workspace.phase == .empty && !flow.hasBudget, "nothing is made yet")
		await flow.advance()
		#expect(workspace.onboarding == nil)
		#expect(workspace.phase == .open && !workspace.isSetupPending)
		#expect(workspace.destination == .screen(.budget))
	}

	/// BL-7: a bill and a paycheck are what the core files as one, and only while they're still going.
	@Test func theSaveStepCountsBillsAndPaychecksStillGoingAndOpenAccounts() async throws {
		library.prepare = { session in
			session.accountRows += [("old", "Old Savings")]
			session.closedAccounts = ["old"]
			session.billRows = (1...6).map { filedBill("bill-\($0)", .bill) }
				+ [filedBill("pay", .paycheck), filedBill("transfer", .scheduled), filedBill("done", .bill, isEnded: true)]
		}
		let flow = try await openImportStep()
		await flow.importActualZip(Self.export)
		let found = try #require(flow.found)
		#expect((found.accounts, found.bills, found.paychecks) == (2, 6, 1))
	}

	/// The window can close while the first save is still writing. The copy it writes from stays until it's done.
	@Test(arguments: [true, false]) func closingTheWindowWaitsForTheSaveUnderWay(works: Bool) async throws {
		let gate = ImportGate()
		library.saveGate = gate
		if !works { library.saveErrors = [DocumentError.io("No room")] }
		let flow = try await openImportStep()
		await flow.importActualZip(Self.export)
		let draft = try #require(library.drafts.first)
		let saving = Task { await flow.advance() }
		await eventually { gate.isWaiting }
		var hasClosed = false
		let closing = Task {
			await workspace.closeWindow()
			hasClosed = true
		}
		for _ in 0..<20 { await Task.yield() }
		#expect(!draft.isDiscarded && !hasClosed)
		gate.open()
		await saving.value
		await closing.value
		#expect(draft.isDiscarded == !works, "only a budget that wasn't saved goes")
		#expect(workspace.phase == .empty && workspace.session == nil && workspace.onboarding == nil)
		#expect(library.session.isClosed == works)
	}

	/// A new budget's paycheck is written once it's open, so a window that closes then waits for that too.
	@Test func closingTheWindowKeepsTheNewBudgetsPaycheck() async throws {
		let gate = ImportGate()
		library.prepare = { $0.accountsGate = gate }
		let flow = try await startFlow()
		await walk(flow, to: .income)
		flow.paycheckText = "2,000"
		flow.cadence = .weekly
		await walk(flow, to: .save)
		let saving = Task { await flow.advance() }
		await eventually { gate.isWaiting }
		#expect(workspace.phase == .open, "open, with the paycheck still to come")
		var hasClosed = false
		let closing = Task {
			await workspace.closeWindow()
			hasClosed = true
		}
		for _ in 0..<20 { await Task.yield() }
		#expect(!hasClosed && !library.session.isClosed)
		gate.open()
		await saving.value
		await closing.value
		#expect(library.session.commands.contains(.createPaycheckBill(amount: 200_000, cadence: .weekly, accountId: "checking", nextPayday: nil)))
		#expect(library.session.isClosed && workspace.phase == .empty && workspace.onboarding == nil)
	}

	/// The save first looks for the open budget's file. When the window closes during that, nobody can answer about a deleted one.
	@Test func closingTheWindowAsksNothingAboutAFileFoundDeletedMeanwhile() async throws {
		let real = await openBudget(named: "Real"), gate = ImportGate()
		real.notice = .inTrash(name: "Real")
		real.noticeAfterRetry = .deleted(name: "Real")
		real.retryGate = gate
		await workspace.refresh()
		try #require(workspace.trouble?.isDeleted == false)
		let flow = try await openImportStep()
		await flow.importActualZip(Self.export)
		let draft = try #require(library.drafts.first)
		let saving = Task { await flow.advance() }
		await eventually { gate.isWaiting }
		var hasClosed = false
		let closing = Task {
			await workspace.closeWindow()
			hasClosed = true
		}
		for _ in 0..<20 { await Task.yield() }
		gate.open()
		await eventually { hasClosed || workspace.isAskingToReplaceDeleted }
		#expect(!workspace.isAskingToReplaceDeleted)
		workspace.answerReplacingDeleted(false)
		await saving.value
		await closing.value
		#expect(real.isClosed && !draft.isDiscarded && library.session.isClosed && workspace.phase == .empty)
	}

	@Test func anImportCountsAsHavingBudgetedALittleUnlessThePersonHasSaid() async throws {
		let hints = FirstTimeHints(defaults: defaults, preferences: defaults)
		let turnedDown = try await openImportStep()
		await turnedDown.importActualZip(Self.export)
		turnedDown.close()
		#expect(!hints.hasExperienceLevel, "nothing was imported")
		let flow = try await openImportStep()
		await flow.importActualZip(Self.export)
		await flow.advance()
		#expect(hints.hasExperienceLevel && hints.experienceLevel == ExperienceLevel(OnboardingFlow.Experience.some))
		hints.experienceLevel = .experienced
		let again = try await openImportStep()
		await again.importActualZip(Self.export)
		await again.advance()
		#expect(hints.experienceLevel == .experienced)
	}

	@Test func cancelInThePanelStaysOnSaveWithTheImportKept() async throws {
		let panels = PickingPanels([nil, folder.url.appending(path: "Kept.veritas")])
		let workspace = WorkspaceModel(library: library, localSettings: settings, format: MoneyFormat(), panels: panels)
		let flow = try await openImportStep(in: workspace)
		await flow.importActualZip(Self.export)
		await flow.advance()
		#expect(flow.step == .save && flow.found != nil && flow.saveFailure == nil && !flow.isBusy)
		await flow.advance()
		#expect(panels.asked == ["Imported.veritas", "Imported.veritas"], "named after the budget")
		#expect(workspace.phase == .open)
		#expect(library.drafts.first?.triedToSaveTo.map(\.lastPathComponent) == ["Kept.veritas"])
	}

	@Test func aPlaceItCantSaveToSaysSoAndSaveCanGoSomewhereElse() async throws {
		let words = DocumentWords.notSavedThere("Imported")
		library.saveErrors = [DocumentError.io(words)]
		let flow = try await openImportStep()
		await flow.importActualZip(Self.export)
		await flow.advance()
		#expect(flow.step == .save && flow.saveFailure?.title == words && flow.saveFailure?.offersRetry == false)
		#expect(workspace.phase == .empty && workspace.alert == nil && flow.canContinue)
		await flow.advance()
		#expect(workspace.phase == .open && library.imported.count == 1, "saved without reading the file again")
	}

	@Test func tryAgainAfterAStorageErrorSavesToTheSamePlaceWithoutThePanel() async throws {
		library.saveErrors = [FfiError.Storage(message: "disk I/O error"), FfiError.Storage(message: "disk I/O error")]
		let panels = PickingPanels([folder.url.appending(path: "Here.veritas")])
		let workspace = WorkspaceModel(library: library, localSettings: settings, format: MoneyFormat(), panels: panels)
		let flow = try await openImportStep(in: workspace)
		await flow.importActualZip(Self.export)
		await flow.advance()
		#expect(flow.saveFailure?.title == "We couldn't save the budget" && flow.saveFailure?.offersRetry == true)
		await flow.retrySave()
		#expect(flow.saveFailure?.offersRetry == true)
		await flow.retrySave()
		#expect(workspace.phase == .open && panels.asked.count == 1)
		#expect(library.drafts.first?.triedToSaveTo.map(\.lastPathComponent) == ["Here.veritas", "Here.veritas", "Here.veritas"])
	}

	@Test func backFromSaveTakesTheImportAwayAndAnotherFileStartsOver() async throws {
		let flow = try await openImportStep()
		await flow.importActualZip(Self.export)
		await flow.goBack()
		#expect(flow.step == .importFile && flow.found == nil && flow.previewSheet == nil)
		#expect(library.drafts.map(\.isDiscarded) == [true])
		await flow.importActualZip(URL(filePath: "/tmp/other.zip"))
		#expect(flow.step == .save && library.drafts.map(\.isDiscarded) == [true, false])
		#expect(library.trashed.isEmpty)
	}

	@Test func thePreviewFillsOnceForEachFileAndGoingOnCutsItShort() async throws {
		let panels = PickingPanels([nil])
		let workspace = WorkspaceModel(library: library, localSettings: settings, format: MoneyFormat(), panels: panels)
		let flow = try await openImportStep(in: workspace)
		#expect(!flow.isArriving)
		await flow.importActualZip(Self.export)
		#expect(flow.isArriving)
		flow.arrived()
		await flow.goBack()
		await flow.importActualZip(Self.export)
		#expect(!flow.isArriving, "the same file again")
		await flow.goBack()
		await flow.importActualZip(URL(filePath: "/tmp/other.zip"))
		#expect(flow.isArriving, "a new file")
		await flow.advance()
		#expect(!flow.isArriving && flow.step == .save, "Save cut it short")
	}

	@Test func closingBeforeSaveTakesTheImportAwayAndTheBudgetThatWasOpenNeverLeft() async throws {
		let real = await openBudget(named: "Real")
		let flow = try await startFlow()
		flow.choose(source: .actual)
		await flow.advance()
		await flow.advance()
		await flow.importActualZip(Self.export)
		#expect(workspace.overview?.name == "Real" && flow.previewSheet == flow.found?.sheet, "still open underneath, and never in the preview")
		flow.close()
		await waitUntil { library.drafts.first?.isDiscarded == true }
		#expect(library.drafts.first?.isDiscarded == true)
		#expect(workspace.onboarding == nil && workspace.overview?.name == "Real" && real.commands.isEmpty)
	}

	@Test func closingTheWindowTakesAwayWhatWasNeverSaved() async throws {
		let flow = try await openImportStep()
		await flow.importActualZip(Self.export)
		await workspace.closeWindow()
		#expect(library.drafts.map(\.isDiscarded) == [true])
	}

	@Test func backAndCloseStopAReadUnderWay() async throws {
		for closes in [true, false] {
			let library = OnboardingLibrary()
			let workspace = WorkspaceModel(library: library, localSettings: settings, format: MoneyFormat(), panels: folder.panels)
			let gate = ImportGate()
			library.importGate = gate
			let flow = try await openImportStep(in: workspace)
			let reading = Task { await flow.importActualZip(Self.export) }
			await waitUntil { gate.isWaiting }
			#expect(flow.isReading && !flow.isBusy && flow.canGoBack)
			if closes { flow.close() } else { await flow.goBack() }
			await waitUntil { !flow.isReading }
			gate.open()
			await reading.value
			#expect(library.drafts.map(\.isDiscarded) == [true], "it finished anyway, and nothing is left of it")
			#expect(flow.found == nil && flow.readFailure == nil && workspace.alert == nil)
			#expect(closes ? workspace.onboarding == nil : flow.step == .source)
		}
	}

	@Test func anImportFromTheFileMenuStartsOnSaveAndStaysOnThePageItWasOn() async throws {
		_ = await openBudget(named: "Real")
		workspace.go(to: .screen(.goals))
		await workspace.startImport(ofActualZip: Self.export)
		let flow = try #require(workspace.onboarding)
		#expect(flow.path == [.save] && flow.step == .save && !flow.canGoBack)
		#expect(workspace.overview?.name == "Real")
		await flow.advance()
		#expect(workspace.onboarding == nil && workspace.overview?.name == "Imported")
		#expect(workspace.destination == .screen(.goals))
	}

	@Test func aFileMenuImportThatCantBeReadGoesBackWithAnAlert() async throws {
		_ = await openBudget(named: "Real")
		library.importError = .NotAnActualBudget(message: "the zip has no db.sqlite")
		await workspace.startImport(ofActualZip: Self.export)
		#expect(workspace.onboarding == nil && workspace.overview?.name == "Real")
		#expect(workspace.alert?.title == "That file isn't an Actual budget")
	}

	private func waitUntil(_ condition: () -> Bool) async {
		for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
	}

	private static let ynabFiles = [YnabFile(name: "Budget - Register.csv", bytes: Data("stub".utf8))]

	private func openYnabStep() async throws -> OnboardingFlow {
		let flow = try await startFlow()
		flow.choose(source: .ynab)
		await flow.advance()
		await flow.advance()
		#expect(flow.step == .importFile)
		return flow
	}

	/// The sheet's own steps, as the person walks them: currency, then Continue to the review.
	private func createFromYnab() async throws {
		let model = try #require(workspace.ynabImport)
		await model.load()
		model.choose(currency: "USD")
		await model.settle()
		model.next()
		model.next()
		model.next()
		await model.create()
	}

	@Test func choosingYnabFilesRunsTheFilePickerAndOpensTheYnabSheet() async throws {
		let flow = try await openYnabStep()
		flow.chooseYnabFiles()
		#expect(workspace.isYnabPickerShown)
		flow.reviewYnabFiles(Self.ynabFiles)
		#expect(workspace.ynabImport != nil)
		#expect(library.createdFromYnab.isEmpty, "nothing is made until the sheet creates it")
	}

	@Test func closingTheYnabSheetReturnsToTheSourceQuestionWithNothingMade() async throws {
		let flow = try await openYnabStep()
		flow.reviewYnabFiles(Self.ynabFiles)
		try #require(workspace.ynabImport).cancel()
		#expect(workspace.ynabImport == nil)
		#expect(flow.step == .source)
		#expect(!flow.hasBudget)
		#expect(workspace.phase == .empty)
		#expect(library.createdFromYnab.isEmpty)
		#expect(workspace.onboarding === flow)
	}

	@Test func aYnabExportGoesFromTheSheetToSaveAndLandsOnTheBudgetScreen() async throws {
		let flow = try await openYnabStep()
		flow.reviewYnabFiles(Self.ynabFiles)
		try await createFromYnab()
		#expect(library.createdFromYnab == [YnabWords.defaultName])
		#expect(workspace.ynabImport == nil, "the sheet closed")
		#expect(flow.step == .save && flow.found?.accounts == 2 && !flow.hasBudget)
		await flow.advance()
		#expect(workspace.onboarding == nil && workspace.phase == .open)
		#expect(workspace.destination == .screen(.budget))
		#expect(!workspace.isSetupPending)
	}

	@Test func aFileThatCantBeReadIsSaidWhereItWasDropped() async throws {
		library.importError = .NotAnActualBudget(message: "the zip has no db.sqlite")
		library.ynabError = .NotAnActualBudget(message: "The register file is missing.")
		let actual = try await openImportStep()
		await actual.importActualZip(URL(filePath: "/tmp/other.zip"))
		#expect(actual.found == nil && actual.step == .importFile && !actual.isReading)
		#expect(actual.readFailure?.title == "That file isn't an Actual budget")
		#expect(actual.readFailure?.message == "The zip has no db.sqlite.")
		#expect(workspace.alert == nil)
		library.importError = nil
		await actual.importActualZip(Self.export)
		#expect(actual.readFailure == nil && actual.step == .save)
		actual.close()

		let ynab = try await openYnabStep()
		ynab.reviewYnabFiles(Self.ynabFiles)
		try await createFromYnab()
		#expect(ynab.readFailure?.title == "We can't read those files")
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
		await lesson.begin()
		await lesson.pick(.untilPayday)
		workspace.endLessonReplay()
		await lesson.close()
		#expect(workspace.lessonReplay == nil)
		#expect(workspace.phase == .empty)
		#expect(library.created.isEmpty)
	}

	// MARK: A budget the flow didn't make

	private func openBudget(named name: String) async -> OnboardingSession {
		let real = OnboardingSession(name: name)
		library.session = real
		await workspace.reopen(document: URL(filePath: "/tmp/budgets/\(name)"))
		return real
	}

	@Test func aFailedCreateWithABudgetOpenStaysOnSaveAndLeavesTheOldBudgetAlone() async throws {
		let real = await openBudget(named: "Real")
		library.createError = .Storage(message: "disk I/O error")
		let flow = try await startFlow()
		await walk(flow, to: .save)
		await flow.advance()
		#expect(flow.step == .save && flow.saveFailure?.offersRetry == true)
		#expect(!flow.hasBudget && workspace.overview?.name == "Real")
		library.createError = nil
		await flow.retrySave()
		#expect(flow.step == .envelopes, "the retry makes the budget")
		#expect(library.created.count == 1)
		#expect(real.commands.isEmpty, "nothing was written into the old budget")
	}

	@Test func aBudgetOpenedMidFlowIsNeverHiddenInOrAssignedInto() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .envelopes)
		let other = await openBudget(named: "Other")
		await flow.advance()
		#expect(flow.step == .envelopes)
		#expect(flow.problem == OnboardingWords.Chrome.budgetChanged)
		#expect(other.commands.isEmpty)
	}

	@Test func assigningIntoABudgetOpenedMidFlowWritesNothing() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .assign)
		let assign = try #require(flow.assign)
		let other = await openBudget(named: "Other")
		assign.edit("rent", text: "100")
		await assign.commit("rent")
		await assign.putRest(into: "savings")
		#expect(other.commands.isEmpty)
	}

	@Test func onboardingAndTheLessonReplayCoverThePage() async throws {
		#expect(!workspace.isPageCovered)
		workspace.startNewBudget()
		#expect(workspace.isPageCovered, "File-menu actions are disabled while the conversation is up")
		workspace.onboarding?.close()
		#expect(!workspace.isPageCovered)
		workspace.replayLesson()
		#expect(workspace.isPageCovered)
		workspace.endLessonReplay()
		#expect(!workspace.isPageCovered)
	}

	// MARK: Picks after Back

	@Test func repickingAnEnvelopeAfterBackUnhidesIt() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .envelopes)
		await flow.advance()
		#expect(library.session.hidden("hobbies"))
		await flow.goBack()
		#expect(flow.step == .envelopes)
		flow.picks.toggle("hobbies")
		await flow.advance()
		#expect(!library.session.hidden("hobbies"))
	}

	@Test func theRestGoesToMiscellaneousWhenNoSavingsEnvelopeIsPicked() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .envelopes)
		flow.picks.toggle("savings")
		await flow.advance()
		let assign = try #require(flow.assign)
		#expect(assign.restTarget?.name == "Miscellaneous")
		await flow.goBack()
		flow.picks.toggle("misc")
		await flow.advance()
		#expect(flow.assign?.restTarget == nil, "no button rather than Interest and Fees")
	}

	// MARK: Return

	@Test func pressingReturnTwiceAtOnceMovesOneStep() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .income)
		let shown = flow.step
		await flow.advance(from: shown)
		await flow.advance(from: shown)
		#expect(flow.step == .paycheckSavings, "a second Return from the same screen is dropped")
	}

	// MARK: Bank file

	private func startBankFlow() async throws -> (WorkspaceModel, OnboardingFlow) {
		let bank = WorkspaceModel(library: library, localSettings: settings, format: MoneyFormat(), hints: FirstTimeHints(defaults: defaults), offersBankFile: true, panels: folder.panels)
		bank.startNewBudgetAtHello()
		let flow = try #require(bank.onboarding)
		await flow.loadCurrencies()
		flow.choose(source: .bankFile)
		return (bank, flow)
	}

	@Test func theBankFileStepImportsIntoTheAccountThePaycheckLandsIn() async throws {
		let (bank, flow) = try await startBankFlow()
		await walk(flow, to: .bankFile)
		#expect(flow.step == .bankFile)
		#expect(flow.bankFileTarget?.id == "checking")
		flow.chooseBankFile()
		#expect(bank.isTransactionFilePickerShown)
		flow.bankFileAccountID = "savings-account"
		bank.reviewTransactionFile(Data("file".utf8), named: "statement.ofx")
		let review = try #require(bank.transactionImport)
		#expect(review.accountName == "Savings")
		await review.load()
		#expect(await review.apply())
		#expect(flow.bankFileResult == "Added 1 transaction to Savings.")
		await flow.advance()
		#expect(flow.step == .assign)
	}

	@Test func theBankFileStepCanBeSkippedWithoutAFile() async throws {
		let (_, flow) = try await startBankFlow()
		await walk(flow, to: .bankFile)
		#expect(flow.canContinue)
		#expect(flow.bankFileResult == nil)
		await flow.advance()
		#expect(flow.step == .assign)
	}

	@Test func aFileChosenOutsideTheBankFileStepIsIgnored() async throws {
		let (bank, flow) = try await startBankFlow()
		bank.reviewTransactionFile(Data(), named: "x.ofx")
		#expect(bank.transactionImport == nil)
		#expect(flow.bankFileResult == nil)
	}

	@Test func theBankFileStepFollowsTheEnvelopesAndComesBeforeTheAssignment() async throws {
		let (_, flow) = try await startBankFlow()
		#expect(flow.path.suffix(3) == [.envelopes, .bankFile, .assign])
	}

	// MARK: Behind the conversation

	@Test func undoAndRedoDoNothingWhileTheConversationOrTheLessonReplayIsUp() async throws {
		let real = OnboardingSession(name: "Real")
		real.canUndo = true
		library.session = real
		await workspace.reopen(document: URL(filePath: "/tmp/budgets/Real.veritas"))
		workspace.startNewBudget()
		await workspace.undo()
		await workspace.redo()
		#expect(real.undone == 0 && real.redone == 0)
		workspace.onboarding?.close()
		workspace.replayLesson()
		await workspace.undo()
		await workspace.redo()
		#expect(real.undone == 0 && real.redone == 0)
		workspace.endLessonReplay()
		await workspace.undo()
		await workspace.redo()
		#expect(real.undone == 1 && real.redone == 1)
	}

	@Test func deletingABudgetCantBeStartedWhileTheConversationOrTheLessonReplayIsUp() async throws {
		_ = await openBudget(named: "Real")
		let document = URL(filePath: "/tmp/budgets/Real.veritas")
		workspace.startNewBudget()
		workspace.askToDelete(name: "Real", document: document)
		#expect(workspace.pendingDeletion == nil)
		workspace.onboarding?.close()
		workspace.replayLesson()
		workspace.askToDelete(name: "Real", document: document)
		#expect(workspace.pendingDeletion == nil)
		workspace.endLessonReplay()
		workspace.askToDelete(name: "Real", document: document)
		#expect(workspace.pendingDeletion != nil)
	}

	// MARK: One at a time

	@Test func aSecondFileWhileTheFirstIsReadOrSavedIsRefused() async throws {
		let reading = ImportGate()
		library.importGate = reading
		let flow = try await openImportStep()
		let first = Task { await flow.importActualZip(Self.export) }
		await waitUntil { reading.isWaiting }
		await flow.importActualZip(URL(filePath: "/tmp/second.zip"))
		let opening = ImportGate()
		library.openedGate = opening
		reading.open()
		await first.value
		#expect(library.imported == [Self.export])

		let saving = Task { await flow.advance() }
		await waitUntil { opening.isWaiting }
		#expect(flow.isBusy && !flow.canGoBack && !workspace.canImportYnab)
		await flow.importActualZip(URL(filePath: "/tmp/second.zip"))
		await flow.advance()
		flow.close()
		#expect(workspace.onboarding === flow, "closing mid-save does nothing")
		opening.open()
		await saving.value
		#expect(library.imported == [Self.export] && library.drafts.first?.triedToSaveTo.count == 1)
		#expect(workspace.onboarding == nil && workspace.phase == .open)
	}

	@Test func aYnabDropWhileOneIsReadOpensNoSheetAndShowsNoError() async throws {
		let gate = ImportGate()
		library.ynabGate = gate
		let flow = try await openYnabStep()
		flow.reviewYnabFiles(Self.ynabFiles)
		let create = Task { try await createFromYnab() }
		await waitUntil { gate.isWaiting }
		flow.reviewYnabFiles(Self.ynabFiles)
		flow.chooseYnabFiles()
		flow.dropYnabFiles([URL(filePath: "/tmp/veritas-missing-\(UUID().uuidString)/Register.csv")])
		#expect(workspace.ynabImport == nil && !workspace.isYnabPickerShown)
		#expect(workspace.alert == nil, "the file is not read, so its failure is not shown")
		gate.open()
		try await create.value
		#expect(library.createdFromYnab.count == 1 && flow.step == .save)
	}

	@Test func aYnabDropReadsTheFilesAndOpensTheSheetWhenNothingIsBusy() async throws {
		let flow = try await openYnabStep()
		let folder = URL.temporaryDirectory.appending(path: "veritas-drop-\(UUID().uuidString)", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: folder) }
		let register = folder.appending(path: "Register.csv")
		try Data("stub".utf8).write(to: register)
		flow.dropYnabFiles([register])
		#expect(workspace.alert == nil)
		#expect(workspace.ynabImport != nil)
	}

	// MARK: The deposit's account

	@Test func theDepositLandsInTheCheckingAccountTheCoreMadeEvenWhenNamesRepeat() async throws {
		library.accountRows = [("joint-a", "Joint"), ("joint-b", "Joint")]
		let flow = try await startFlow()
		flow.setup.accounts[0].name = "Joint"
		flow.setup.accounts[0].type = .savings
		flow.setup.accounts[1].name = "Joint"
		flow.setup.accounts[1].type = .checking
		await walk(flow, to: .income)
		flow.paycheckText = "2,000"
		await walk(flow, to: .envelopes)
		#expect(library.session.commands.contains(.createPaycheckBill(amount: 200_000, cadence: flow.cadence, accountId: "joint-b", nextPayday: nil)))
	}

	// MARK: Bank file guards

	private func reopenOther(in bank: WorkspaceModel) async -> OnboardingSession {
		let other = OnboardingSession(name: "Other")
		library.session = other
		await bank.reopen(document: URL(filePath: "/tmp/budgets/Other"))
		return other
	}

	@Test func theBankFileStepOffersNoCsvExtension() {
		#expect(OnboardingFlow.statementFileExtensions.allSatisfy { !CsvWords.fileExtensions.contains($0) })
	}

	@Test func aCsvHandedToTheBankFileStepNeverReachesTheReview() async throws {
		let (bank, flow) = try await startBankFlow()
		await walk(flow, to: .bankFile)
		bank.reviewTransactionFile(Data("Date,Amount\n2026-01-05,-4.50\n".utf8), named: "bank.csv")
		#expect(bank.transactionImport == nil)
		#expect(bank.csvImport == nil)
		#expect(flow.problem == OnboardingWords.BankFile.csvElsewhere)
	}

	@Test func chooseBankFileDoesNothingOnceADifferentBudgetIsOpen() async throws {
		let (bank, flow) = try await startBankFlow()
		await walk(flow, to: .bankFile)
		_ = await reopenOther(in: bank)
		flow.chooseBankFile()
		#expect(!bank.isTransactionFilePickerShown)
		#expect(flow.problem == OnboardingWords.Chrome.budgetChanged)
	}

	@Test func reviewBankFileDoesNothingOnceADifferentBudgetIsOpen() async throws {
		let (bank, flow) = try await startBankFlow()
		await walk(flow, to: .bankFile)
		_ = await reopenOther(in: bank)
		flow.reviewBankFile(Data("file".utf8), named: "statement.ofx")
		#expect(bank.transactionImport == nil)
		#expect(flow.bankFileResult == nil)
	}

	@Test func theBankFileStepWontMoveOnOnceADifferentBudgetIsOpen() async throws {
		let (bank, flow) = try await startBankFlow()
		await walk(flow, to: .bankFile)
		_ = await reopenOther(in: bank)
		await flow.advance()
		#expect(flow.step == .bankFile)
		#expect(flow.problem == OnboardingWords.Chrome.budgetChanged)
	}

	@Test func aCustomEnvelopeIsNeverAddedToADifferentBudget() async throws {
		let flow = try await startFlow()
		await walk(flow, to: .envelopes)
		let other = await openBudget(named: "Other")
		flow.customEnvelopeName = "Pets"
		await flow.addCustomEnvelope()
		#expect(other.commands.isEmpty)
		#expect(flow.customEnvelopeName == "Pets")
	}
}
