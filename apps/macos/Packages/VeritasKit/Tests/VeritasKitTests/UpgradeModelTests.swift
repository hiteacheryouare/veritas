import Foundation
import Testing
import VeritasCore
import VeritasKit

/// docs/finance/migration.md MIG-1: the page after an import, its boxes, and its one button.
@MainActor
struct UpgradeModelTests {
	@Test func anImportEndsOnTheUpgradePageOnceAndRecordsItOutsideUndo() async throws {
		let library = UpgradeLibrary()
		let folder = TestFolder("window")
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: folder.panels)
		await model.importActualZip(URL(filePath: "/tmp/actual.zip"), skippingUpgrade: false)
		let flow = try #require(model.onboarding)
		#expect(flow.step == .upgrade && flow.path.last == .upgrade)
		#expect(flow.upgrade?.suggestions?.isEmpty == false, "the list is ready before the page shows")
		#expect(library.session.offerMarks == 1)
		#expect(model.upgrade == nil && !model.upgradeOfferPending, "and no dialog follows it")
		flow.skipUpgrade()
		#expect(model.onboarding == nil && library.session.applied.isEmpty, "Skip writes nothing else")

		await model.reopen(document: URL(filePath: "/tmp/budget"))
		#expect(!model.upgradeOfferPending, "it never opens by itself again")
		await model.importActualZip(URL(filePath: "/tmp/actual.zip"), skippingUpgrade: false)
		#expect(model.onboarding == nil && !model.upgradeOfferPending, "not even after another import of the same file")

		model.showUpgrade()
		#expect(model.upgrade != nil, "the Budget menu opens it at any time")
	}

	@Test func leavingBeforeThePageShowsOpensTheListOnceOnTheNextOpen() async throws {
		let library = UpgradeLibrary()
		let folder = TestFolder("window")
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: folder.panels)
		await model.startImport(ofActualZip: URL(filePath: "/tmp/actual.zip"))
		let flow = try #require(model.onboarding)
		await flow.advance()
		#expect(flow.step == .backups)
		flow.close()
		#expect(model.onboarding == nil && model.phase == .open)
		await model.presentPendingUpgrade()
		#expect(model.upgrade == nil && library.session.offerMarks == 0, "the person was on their way out")

		await model.reopen(document: URL(filePath: "/tmp/budget"))
		#expect(model.upgradeOfferPending && !model.isCheckingUpgradeOffer)
		await model.presentPendingUpgrade()
		#expect(model.upgrade != nil && library.session.offerMarks == 1)
		model.upgrade = nil
		await model.reopen(document: URL(filePath: "/tmp/budget"))
		#expect(!model.upgradeOfferPending)
	}

	@Test func backFromThePageReachesBackupsAndNeverPastSave() async throws {
		let folder = TestFolder("window")
		let model = WorkspaceModel(library: UpgradeLibrary(), format: MoneyFormat(), panels: folder.panels)
		await model.importActualZip(URL(filePath: "/tmp/actual.zip"), skippingUpgrade: false)
		let flow = try #require(model.onboarding)
		let list = try #require(flow.upgrade)
		list.check(try #require(list.visible.first { $0.key == "goal:vacation" }), false)
		#expect(flow.canGoBack)
		await flow.goBack()
		#expect(flow.step == .backups && !flow.canGoBack)
		await flow.skipBackupFolder()
		#expect(flow.step == .upgrade && flow.upgrade === list && !list.ticked.contains("goal:vacation"), "the boxes stay as they were")

		let settings = InMemoryBudgetSettings()
		try settings.rememberBackupFolder(URL(filePath: "/backups"))
		let second = WorkspaceModel(library: UpgradeLibrary(), localSettings: settings, format: MoneyFormat(), panels: folder.panels)
		await second.importActualZip(URL(filePath: "/tmp/actual.zip"), skippingUpgrade: false)
		#expect(second.onboarding?.step == .upgrade && second.onboarding?.canGoBack == false)
	}

	@Test func thePagesButtonSetsTheListUpAndOpensTheBudget() async throws {
		let library = UpgradeLibrary()
		let folder = TestFolder("window")
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: folder.panels)
		await model.importActualZip(URL(filePath: "/tmp/actual.zip"), skippingUpgrade: false)
		let flow = try #require(model.onboarding)
		library.session.applyFails = true
		await flow.advance()
		#expect(flow.step == .upgrade && flow.upgrade?.problem == "We couldn't set these up, so nothing changed. Disk I/O error.")
		#expect(model.alert == nil, "the page says it")
		library.session.applyFails = false
		await flow.advance()
		#expect(model.onboarding == nil && library.session.applied.count == 1)
	}

	@Test func anImportThatOnlySucceedsOnTryAgainStillEndsOnThePage() async {
		let library = UpgradeLibrary()
		library.importErrors = [.Storage(message: "disk I/O error")]
		let model = WorkspaceModel(library: library, format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/actual.zip"), skippingUpgrade: false)
		#expect(model.alert?.offersRetry == true)
		#expect(model.onboarding == nil)
		await model.retryFailedAction()
		await model.saveImport(skippingUpgrade: false)
		#expect(model.phase == .open)
		#expect(model.onboarding?.step == .upgrade, "as the first attempt would have")
	}

	@Test func aListQueuedBeforeTheBudgetTurnsReadOnlyNeverShows() async {
		// The reviewer: a failed background check can make the budget read-only.
		let session = UpgradeSession()
		session.imported = true
		let workspace = WorkspaceModel(library: UpgradeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		#expect(workspace.upgradeOfferPending)
		session.readOnly = .trackingBudget
		await workspace.refresh()
		#expect(workspace.readOnly == .trackingBudget)
		await workspace.presentPendingUpgrade()
		#expect(workspace.upgrade == nil, "no offer on a read-only budget")
		#expect(session.offerMarks == 0, "and nothing is written")
		#expect(!workspace.upgradeOfferPending, "it doesn't come back later in the session")
	}

	@Test func anAccountTypeIsPendingUntilTheButtonAndComesBackOffWhenRestored() async throws {
		let (model, session) = await openUpgrade()
		let row = try #require(model.accountRows.first)
		#expect(model.groups.contains(.debt))
		#expect(model.pending.isEmpty)
		let mortgage = UpgradeSession.offBudgetChoices[1]
		await model.choose(mortgage, for: row)
		#expect(model.pending == [PendingAccountType(accountId: "mortgage", label: "mortgage")])
		#expect(session.accountTypeCalls.last == model.pending, "the rows and the suggestions are recomputed with the pending type")
		#expect(session.applied.isEmpty, "nothing is written until the button")
		await model.choose(mortgage, for: model.accountRows[0])
		#expect(model.pending.count == 1, "choosing the selected label again changes nothing")
		await model.choose(UpgradeSession.offBudgetChoices[2], for: model.accountRows[0])
		#expect(model.pending == [PendingAccountType(accountId: "mortgage", label: "student_loan")], "another label replaces the pending one")
		#expect(model.accountRows[0].detected.label == nil)
		await model.choose(mortgage, for: model.accountRows[0])
		uncheckAll(model)
		#expect(await model.setUp())
		#expect(session.applied.last?.accountTypes == [PendingAccountType(accountId: "mortgage", label: "mortgage")])
		#expect(session.applied.last?.items.isEmpty == true, "a changed type alone is enough")
	}

	/// MIG-11.1: the boxes the person set stay, and a row that's read again starts as MIG-1.4 says.
	@Test func anAccountTypeLeavesTheBoxesThePersonSetAlone() async throws {
		let (model, session) = await openUpgrade()
		model.check(try #require(model.visible.first { $0.key == "goal:vacation" }), false)
		#expect(!model.ticked.contains("kind:carloan"))
		session.carLoanConfidence = .preTicked
		await model.choose(UpgradeSession.offBudgetChoices[1], for: try #require(model.accountRows.first))
		#expect(!model.ticked.contains("goal:vacation"))
		#expect(model.ticked.contains("kind:carloan"))
	}

	/// The rows on screen are from before the change.
	@Test func aTypeChangeThatCantBeReadBackIsntAppliedUntilItCanBeListed() async throws {
		let session = UpgradeSession()
		let workspace = WorkspaceModel(library: UpgradeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let model = UpgradeModel(workspace: workspace)
		await model.load()
		workspace.sampleReadFailure = .Storage(message: "disk")
		await model.choose(UpgradeSession.offBudgetChoices[1], for: try #require(model.accountRows.first))
		#expect(model.failure != nil && workspace.alert == nil)
		workspace.sampleReadFailure = nil
		#expect(await model.setUp() == false, "the button reads it again first")
		#expect(model.failure == nil && session.applied.isEmpty)
		#expect(await model.setUp())
		#expect(session.applied.count == 1)
	}

	@Test func choosingTheLabelAlreadyShownWritesNothingAndAnotherPinsTheSide() async throws {
		let session = UpgradeSession()
		session.storedLabel = "mortgage"
		let workspace = WorkspaceModel(library: UpgradeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let model = AccountTypeModel(workspace: workspace, accountID: "mortgage")
		await model.load()
		let info = try #require(model.info)
		#expect(info.choiceGroups.map(\.title) == ["Investment or other asset", "Loan"], "ST-11.4: grouped under the type titles")
		await model.choose(UpgradeSession.offBudgetChoices[1])
		#expect(session.typeWrites.isEmpty, "ST-11.10.4: the selected label again writes nothing")
		await model.choose(UpgradeSession.offBudgetChoices[2])
		#expect(session.typeWrites.count == 1)
	}

	@Test func s2bsSignalStatesTheEndOfLastMonthAndNeverSaysNow() {
		let signal = MigrationSignal(code: "s2b_builds", text: "You budgeted for it in 8 of the last 12 months and spent from it in 1.", figures: [
			MigrationFigure(name: "available_end", value: 38_000),
			MigrationFigure(name: "available_end_month", value: 202_610)
		], date: nil)
		let text = UpgradeWords.signalText(signal, format: MoneyFormat())
		#expect(text == "You budgeted for it in 8 of the last 12 months and spent from it in 1. It held $380.00 at the end of October 2026.")
		#expect(!text.contains("now"))
		#expect(UpgradeWords.holdsNow(43_000, format: MoneyFormat()) == "Holds $430.00 now.")
	}

	@Test func withNothingToSuggestTheListStillHasTheAccounts() async {
		let session = UpgradeSession()
		session.noSuggestions = true
		let (model, _) = await openUpgrade(session)
		#expect(model.visible.isEmpty && model.groups == [.debt] && model.accountRows.count == 1)
		#expect(await model.setUp())
		#expect(session.applied.isEmpty, "the button writes nothing")
	}

	@Test func turnIntoGoalIsPrefilledAndWritesOnlyWhenTheCoreDoesNotRefuse() async throws {
		let session = UpgradeSession()
		let workspace = WorkspaceModel(library: UpgradeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let model = TurnIntoGoalModel(workspace: workspace, categoryID: "vacation")
		await model.load()
		#expect(model.hasDate)
		#expect(model.canCreate)
		#expect(await model.create())
		let request = try #require(session.turned.first)
		#expect(request.categoryId == "vacation" && request.target == 300_000 && request.targetDate == "2027-06-30")

		session.offerRefusal = "Income envelopes can't be goals."
		let refused = TurnIntoGoalModel(workspace: workspace, categoryID: "salary")
		await refused.load()
		#expect(refused.refusal != nil)
		#expect(!refused.canCreate)
		#expect(await refused.create() == false)
		#expect(session.turned.count == 1)
	}

	@Test func turnIntoGoalNeedsATargetAboveZero() async {
		let session = UpgradeSession()
		session.offerTarget = nil
		let workspace = WorkspaceModel(library: UpgradeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let model = TurnIntoGoalModel(workspace: workspace, categoryID: "vacation")
		await model.load()
		#expect(!model.canCreate, "GOAL-11.2: no target yet")
		model.target.type("500")
		#expect(model.canCreate)
		model.target.type("")
		#expect(!model.canCreate)
		session.offerTarget = 0
		let zero = TurnIntoGoalModel(workspace: workspace, categoryID: "vacation")
		await zero.load()
		#expect(!zero.canCreate, "a target of zero is not a target")
	}

	@Test func turnIntoEnvelopeConfirmsThroughTheCore() async {
		let session = UpgradeSession()
		let workspace = WorkspaceModel(library: UpgradeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let model = TurnIntoEnvelopeModel(workspace: workspace, goalID: "goal-1")
		await model.load()
		#expect(model.offer?.groupName == "Fun")
		#expect(model.canConfirm)
		#expect(await model.confirm())
		#expect(session.turnedBack == ["goal-1"])
	}

	@Test func aReadOnlyBudgetWritesNothing() async {
		let session = UpgradeSession()
		session.readOnly = .trackingBudget
		let (model, _) = await openUpgrade(session)
		#expect(!model.ticked.isEmpty && model.isReadOnly)
		#expect(await model.setUp() == false)
		#expect(session.applied.isEmpty, "nothing reaches the core")
	}

	@Test func aClosedOrReplacedBudgetsListNeverShowsOverTheNext() async {
		let session = UpgradeSession()
		session.imported = true
		let model = WorkspaceModel(library: UpgradeLibrary(session: session), format: MoneyFormat())
		await model.reopen(document: URL(filePath: "/tmp/a"))
		#expect(model.upgradeOfferPending)
		await model.closeBudget()
		#expect(!model.upgradeOfferPending, "closing it drops the list")
		await model.presentPendingUpgrade()
		#expect(model.upgrade == nil)
		#expect(session.offerMarks == 0)

		await model.reopen(document: URL(filePath: "/tmp/a"))
		#expect(model.upgradeOfferPending)
		session.offered = true
		await model.reopen(document: URL(filePath: "/tmp/b"))
		#expect(!model.upgradeOfferPending, "opening another budget drops it too")
	}

	@Test func onlyTheCoreDecidesWhetherThereIsAPage() async {
		let empty = UpgradeSession()
		empty.noSuggestions = true
		let quiet = WorkspaceModel(library: UpgradeLibrary(session: empty), format: MoneyFormat(), panels: TestFolder("window").panels)
		await quiet.importActualZip(URL(filePath: "/tmp/actual.zip"), skippingUpgrade: false)
		#expect(quiet.onboarding == nil && quiet.phase == .open, "an import with nothing to suggest skips the page")
		#expect(empty.offerMarks == 0, "and can still be offered it later")

		let created = UpgradeSession()
		let fresh = WorkspaceModel(library: UpgradeLibrary(session: created), format: MoneyFormat())
		await fresh.createBudget(NewBudget(name: "Fresh", currencyCode: "USD", numberStyle: .commaDot, accounts: [], hasRetirementPlan: false, hasHealthSavingsAccount: false))
		#expect(!fresh.upgradeOfferPending, "a budget made in Veritas is never offered")
		await fresh.reopen(document: URL(filePath: "/tmp/budget"))
		#expect(!fresh.upgradeOfferPending)
		#expect(created.offerMarks == 0)
	}

	@Test func uiTestLaunchesCanTurnThePageOff() async {
		let library = UpgradeLibrary()
		let model = WorkspaceModel(library: library, format: MoneyFormat(), offersUpgradeAfterImport: false, panels: TestFolder("window").panels)
		await model.importActualZip(URL(filePath: "/tmp/actual.zip"), skippingUpgrade: false)
		#expect(model.onboarding == nil && model.phase == .open)
		await model.reopen(document: URL(filePath: "/tmp/budget"))
		#expect(!model.upgradeOfferPending)
		#expect(library.session.offerMarks == 0)
	}

	@Test func onlyTheOnesWeAreSureOfStartCheckedAndABlockedPairChecksOne() async {
		let (model, _) = await openUpgrade()
		#expect(model.ticked == ["goal:vacation", "bill:netflix"])
		let second = model.visible.first { $0.key == "goal:vacation2" }!
		#expect(!model.isTickable(second))
		#expect(model.blockedReason(second) == "Another envelope you picked as a goal has this name too. Rename one of them first.")
		model.check(second, true)
		#expect(!model.ticked.contains("goal:vacation2"))
		model.check(model.visible.first { $0.key == "goal:vacation" }!, false)
		#expect(model.isTickable(second))
		model.check(model.visible.first { $0.key == "kind:carloan" }!, true)
		#expect(model.ticked.contains("kind:carloan"))
	}

	@Test func theOnesToCheckWaitBehindALineUnlessTheyAreAllThereIs() async {
		let session = UpgradeSession()
		session.hasUnsureGoal = true
		let (model, _) = await openUpgrade(session)
		#expect(model.groups == [.goals, .debt, .bills])
		#expect(model.rows(in: .goals).map(\.key) == ["goal:vacation", "goal:vacation2"])
		#expect(model.unsure(in: .goals).map(\.key) == ["goal:repairs"])
		#expect(model.rows(in: .debt).map(\.key) == ["kind:carloan"] && model.unsure(in: .debt).isEmpty, "only unsure ones, so they're listed open")
	}

	/// MIG-4.4: nothing at all is written, and the page goes to the first goal that needs one.
	@Test func aCheckedGoalWithNoTargetStopsTheButtonAndSaysWhere() async throws {
		let session = UpgradeSession()
		session.hasUnsureGoal = true
		let (model, _) = await openUpgrade(session)
		let repairs = try #require(model.visible.first { $0.key == "goal:repairs" })
		#expect(model.targets["goal:repairs"]?.text.isEmpty == true, "no target is invented")
		model.check(repairs, true)
		#expect(await model.setUp() == false)
		#expect(session.applied.isEmpty)
		#expect(model.missing?.key == "goal:repairs" && model.needsTarget("goal:repairs"))
		#expect(model.opened.contains("goal:repairs") && model.showsUnsure == [.goals])
		let first = model.missing
		_ = await model.setUp()
		#expect(model.missing != first, "pressing again goes back there")

		model.targets["goal:repairs"]?.type("0")
		#expect(!model.needsTarget("goal:repairs"), "it goes as they type")
		#expect(await model.setUp() == false && model.needsTarget("goal:repairs"), "nothing isn't a target")
		model.check(repairs, false)
		#expect(!model.needsTarget("goal:repairs"))
		model.check(repairs, true)
		model.targets["goal:repairs"]?.type("1500")
		#expect(await model.setUp())
		#expect(session.applied.last?.items.first { $0.key == "goal:repairs" }?.edits.target == 150_000)
	}

	@Test func aRowFollowsATypedTargetAndItsDate() async throws {
		let (model, session) = await openUpgrade()
		model.targets["goal:vacation"]?.type("4000")
		model.targetTyped("goal:vacation")
		await eventually { model.amounts["goal:vacation"] == 400_000 }
		#expect(session.previews.last?.items.first?.edits.target == 400_000)
		await model.setDate(CivilDate.date("2028-01-31"), for: "goal:vacation")
		#expect(session.previews.last?.items.first?.edits.targetDate == "2028-01-31")
		await model.setDate(nil, for: "goal:vacation")
		#expect(session.previews.last?.items.first?.edits.targetDate == "", "taken off, rather than left as proposed")
		#expect(UpgradeWords.goal(target: model.amounts["goal:vacation"], by: nil, format: MoneyFormat()) == "Goal of $4,000.00")
	}

	@Test func nothingCheckedWritesNothing() async {
		let (model, session) = await openUpgrade()
		uncheckAll(model)
		#expect(await model.setUp())
		#expect(session.applied.isEmpty)
	}

	@Test func theButtonSendsEveryCheckedItemWithItsTargetAndNoteChoice() async {
		let (model, session) = await openUpgrade()
		model.writesNoteInActual.insert("goal:vacation")
		#expect(await model.setUp())
		let sent = session.applied.first
		#expect(sent?.items.map(\.key).sorted() == ["bill:netflix", "goal:vacation"])
		let goal = sent?.items.first { $0.key == "goal:vacation" }
		#expect(goal?.edits.target == 300_000)
		#expect(goal?.edits.writeNoteInActual == true)
		#expect(sent?.consentShowGoalsGroup == false)
	}

	/// MIG-2.4: the row says it, so checking it and pressing the button is the yes.
	@Test func checkingAGoalShowsAHiddenGoalsGroupAgain() async throws {
		let session = UpgradeSession()
		session.goalsGroupHidden = true
		let (model, _) = await openUpgrade(session)
		let goal = try #require(model.visible.first { $0.key == "goal:vacation" })
		#expect(goal.hiddenGoalsGroup.map(UpgradeWords.goalsHidden) == "Goals is hidden. This shows it again.")
		#expect(await model.setUp())
		#expect(session.applied.last?.consentShowGoalsGroup == true)
		model.check(goal, false)
		#expect(await model.setUp())
		#expect(session.applied.last?.consentShowGoalsGroup == false)
	}

	@Test func aKindRevertAsksFirstAndThenWrites() async {
		let (model, session) = await openUpgrade()
		await model.revert("kind:carloan")
		guard case .kind(let key, let change, _, _) = model.question else {
			Issue.record("expected the reversed confirm")
			return
		}
		#expect(key == "kind:carloan")
		#expect(UpgradeWords.kindRevert(change, format: MoneyFormat()) == "3 moves between accounts, 1,156.50 in all, will count as spending again instead of debt paydown.")
		#expect(session.reverts.isEmpty, "nothing is written until confirmed")
		await model.revert(key, confirmed: true)
		#expect(session.reverts == ["kind:carloan"])
		#expect(model.question?.id == nil)
	}

	@Test func editsToAKindAndABillReachTheCommand() async throws {
		let (model, session) = await openUpgrade()
		let loan = try #require(model.visible.first { $0.key == "kind:carloan" }), bill = try #require(model.visible.first { $0.key == "bill:netflix" })
		model.check(loan, true)
		await model.choose(.savings, for: loan)
		#expect(session.previews.last?.items.first?.edits.kind == .savings, "MIG-5.4: the row's figures follow the choice")
		#expect(model.visible.first { $0.key == "kind:carloan" }?.kindChange?.kind == .savings)
		#expect(model.displayName(for: bill) == "Netflix", "the name it has, until one is typed")
		model.displayNames["bill:netflix"] = "Streaming"
		model.pick(.icon("tv"), for: bill)
		#expect(model.billCounts == ([.bill: 1], 1, 1))
		#expect(await model.setUp())
		let items = session.applied.first?.items ?? []
		#expect(items.first { $0.key == "kind:carloan" }?.edits.kind == .savings)
		let sent = items.first { $0.key == "bill:netflix" }
		#expect(sent?.edits.displayName == "Streaming")
		#expect(sent?.edits.icon == "tv")
	}

	@Test func theWordsForABillFollowWhatTheBillsGet() {
		#expect(UpgradeWords.bills([.bill: 3], icons: 3, names: 0) == "3 bills get an icon")
		#expect(UpgradeWords.bills([.paycheck: 1], icons: 1, names: 0) == "1 paycheck gets an icon")
		#expect(UpgradeWords.bills([.bill: 2, .paycheck: 1], icons: 3, names: 0) == "2 bills and 1 paycheck get an icon")
		#expect(UpgradeWords.bills([.bill: 1], icons: 0, names: 1) == "1 bill gets a name that tells it apart")
		#expect(UpgradeWords.bills([.paycheck: 3], icons: 0, names: 3) == "3 paychecks get names that tell them apart")
		#expect(UpgradeWords.bills([.bill: 1], icons: 1, names: 1) == "1 bill gets an icon and a clearer name")
		#expect(UpgradeWords.bills([.bill: 2, .paycheck: 1, .scheduled: 1], icons: 3, names: 2) == "2 bills, 1 paycheck and 1 scheduled transaction get an icon or a clearer name")
		#expect(UpgradeWords.bills([:], icons: 0, names: 0) == "No icon or name changes chosen")
	}

	@Test(arguments: [
		([BillFiling.bill], "Bills"), ([.paycheck], "Paychecks"), ([.scheduled], "Scheduled transactions"),
		([.bill, .paycheck], "Bills and paychecks"), ([.bill, .scheduled], "Bills and scheduled transactions"),
		([.paycheck, .scheduled], "Paychecks and scheduled transactions"), ([.bill, .paycheck, .scheduled], "Bills, paychecks and scheduled transactions")
	]) func theHeadingNamesTheKindsInTheGroup(filings: [BillFiling], heading: String) {
		#expect(UpgradeWords.group(.bills, filings: Set(filings)) == heading)
	}

	/// BL-7: one of each kind, and a row whose counts follow what's still chosen.
	@Test func oneOfEachKindIsNamedAndCountedAsItself() async throws {
		let session = UpgradeSession()
		var paycheck = suggestion("bill:pay", .bill, name: "", confidence: .preTicked, filing: .paycheck)
		paycheck.proposal.icon = "arrow.down.circle"
		var bill = suggestion("bill:gym", .bill, name: "Gym", confidence: .preTicked, filing: .bill)
		bill.proposal.displayName = "Gym (Health)"
		var transfer = suggestion("bill:loan", .bill, name: "Car loan", confidence: .preTicked, filing: .scheduled)
		transfer.proposal.icon = "banknote"
		session.schedules = [bill, paycheck, transfer]
		let (model, _) = await openUpgrade(session)
		let line = { UpgradeWords.bills(model.billCounts.kinds, icons: model.billCounts.icons, names: model.billCounts.names) }
		#expect(UpgradeWords.group(.bills, filings: model.billFilings) == "Bills, paychecks and scheduled transactions")
		#expect(line() == "1 bill, 1 paycheck and 1 scheduled transaction get an icon or a clearer name")
		#expect(paycheck.shownName == "Unnamed paycheck" && model.displayName(for: paycheck).isEmpty)

		model.pick(.letter, for: transfer)
		#expect(line() == "1 bill and 1 paycheck get an icon or a clearer name", "the transfer's icon was taken off")
		model.check(bill, false)
		#expect(line() == "1 paycheck gets an icon")
		model.pick(.letter, for: paycheck)
		#expect(line() == "No icon or name changes chosen")

		#expect([BillFiling.bill, .paycheck, .scheduled].map { filing in
			UpgradeWords.label(AppliedMigration(key: "bill:x", conversion: .bill, subjectId: "x", subjectName: nil, kind: nil, filing: filing, closed: false))
		} == ["Bill name and icon", "Paycheck name and icon", "Name and icon"])
	}

	@Test func thePageKnowsWhetherItCameWithAnythingSelected() async throws {
		let (model, _) = await openUpgrade()
		#expect(model.startsWithSome)
		uncheckAll(model)
		#expect(model.startsWithSome, "it's how the page came")
		let session = UpgradeSession()
		session.schedules = []
		session.goalConfidence = .shown
		#expect(await openUpgrade(session).0.startsWithSome == false)
	}

	/// Two targets each say where they came from, whether they agree or not. One doesn't need to.
	@Test func twoTargetsEachNameTheirSource() {
		let signal = { (code: String, target: Int64, date: String?) in
			MigrationSignal(code: code, text: "It names a target.", figures: [MigrationFigure(name: "target", value: target)], date: date)
		}
		var goal = suggestion("goal:vacation", .goal, name: "Vacation", confidence: .shown, target: 300_000)
		goal.signals = [signal("s1_goal_def", 300_000, nil), signal("s1_template", 250_000, "2027-06-30"), signal("s1_long_goal", 300_000, nil)]
		goal.conflicts = ["They give different targets, so check this one."]
		#expect(UpgradeWords.why(goal, format: MoneyFormat()) == [
			"Actual's goal settings give a target of $3,000.00.",
			"The envelope's note gives a target of $2,500.00, due \(UpgradeWords.day("2027-06-30")).",
			"Actual's long-term goal is $3,000.00.",
			"They give different targets, so check this one."
		])
		goal.signals = [signal("s1_note", 300_000, nil)]
		goal.conflicts = []
		#expect(UpgradeWords.why(goal, format: MoneyFormat()) == ["It names a target of $3,000.00."])
	}

	/// Pressing the button while a changed account type is still being read waits for the rows it brings. When they
	/// come checked differently or do something else, nothing goes in until the person has seen them and presses again.
	@Test(arguments: [(before: CategoryKind?.some(.savings), after: CategoryKind?.some(.savings)), (.savings, nil), (nil, .savings), (.savings, .debtPrincipal)])
	func theButtonWaitsForAChangedAccountTypeToBeRead(carLoan: (before: CategoryKind?, after: CategoryKind?)) async throws {
		let session = UpgradeSession()
		session.carLoanConfidence = .preTicked
		session.carLoanKind = { typeChanged in typeChanged ? carLoan.after : carLoan.before }
		let (model, _) = await openUpgrade(session)
		#expect(model.ticked.contains("kind:carloan") == (carLoan.before != nil))
		let gate = ImportGate()
		session.suggestionsGate = gate
		let row = try #require(model.accountRows.first)
		let choosing = Task { await model.choose(UpgradeSession.offBudgetChoices[1], for: row) }
		await eventually { gate.isWaiting }
		let pressing = Task { await model.setUp() }
		for _ in 0..<20 { await Task.yield() }
		gate.open()
		let unchanged = carLoan.before == carLoan.after
		#expect(await pressing.value == unchanged)
		await choosing.value
		#expect(model.ticked.contains("kind:carloan") == (carLoan.after != nil))
		if !unchanged {
			#expect(session.applied.isEmpty && model.problem == nil && !model.isApplying, "the new rows are on the page first")
			#expect(await model.setUp())
		}
		let sent = try #require(session.applied.first)
		#expect(session.applied.count == 1 && sent.accountTypes == model.pending)
		#expect(sent.items.contains { $0.key == "kind:carloan" } == (carLoan.after != nil), "what's sent is what the page shows")
	}

	/// MIG-2.4 and DEBT-8.1.
	@Test func aGoalsWordsSayWhatItSuggestsThisMonth() {
		let format = MoneyFormat()
		let one = MigrationGoalPreview(reachedMonth: nil, monthly: 176_000, monthsLeft: 1), six = MigrationGoalPreview(reachedMonth: nil, monthly: 29_334, monthsLeft: 6)
		#expect(UpgradeWords.goalChange(six, format: format) == "Goals lists it and suggests $293.34 this month, the first of 6.")
		#expect(UpgradeWords.goalChange(one, format: format) == "Goals lists it and suggests $1,760.00 this month, the last one.")
		#expect(UpgradeWords.goalChange(nil, format: format) == "Goals lists it.")
		let signal = MigrationSignal(code: "s1_note", text: "It names a target.", figures: [MigrationFigure(name: "target", value: 300_000)], date: nil)
		#expect(UpgradeWords.signalText(signal, format: format) == "It names a target of $3,000.00.")
	}

	/// The Bills row shows the tile a bill has already, when only its name changes.
	@Test func aBillKeepsItsOwnTileInTheList() async throws {
		let session = UpgradeSession()
		session.netflixIcon = "tv"
		let (model, _) = await openUpgrade(session)
		let bill = try #require(model.visible.first { $0.key == "bill:netflix" })
		#expect(model.icon(for: bill) == .icon("tv"))
		#expect(model.billCounts.icons == 0)
		model.pick(.letter, for: bill)
		#expect(model.icon(for: bill) == .letter)
	}

	@Test func aScreenRevertAsksThroughTheWorkspaceAndKnowsWhatIsUpgraded() async {
		let session = UpgradeSession()
		session.upgraded = ["kind:carloan", "bill:netflix"]
		let library = UpgradeLibrary(session: session)
		let workspace = WorkspaceModel(library: library, format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		#expect(workspace.isUpgraded("kind:carloan"))
		#expect(!workspace.isUpgraded("goal:vacation"))
		await workspace.revertUpgrade("kind:carloan")
		#expect(workspace.reverting?.question?.id == "kind:carloan", "a kind change asks first")
		#expect(session.reverts.isEmpty)
		await workspace.revertUpgrade("bill:netflix")
		#expect(session.reverts == ["bill:netflix"])
		#expect(workspace.reverting == nil)
	}

	@Test func aSlowRevertClosesOnlyTheEditorItCameFrom() async throws {
		let session = UpgradeSession()
		session.upgraded = ["bill:netflix"]
		let workspace = WorkspaceModel(library: UpgradeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let bills = BillsModel(workspace: workspace)
		let bill = { (id: String) in
			let draft = BillDraft(name: nil, payeeId: nil, accountId: nil, amount: .exact(amount: 1_599), date: .once(date: "2027-02-01"), categoryId: nil, autoPost: false)
			return BillSummary(
				id: id, name: id, payeeId: nil, payeeName: nil, accountId: nil, accountName: nil, categoryId: nil,
				scheduledAmount: -1_599, isIncome: false, flow: .out, autoPost: false, nextDate: "2027-02-01", state: .active, status: .upcoming, isEnded: false,
				draft: draft, customRule: false, filing: .bill, allowedFilings: [.bill, .scheduled]
			)
		}
		await bills.edit(bill("netflix"))
		await bills.revertUpgrade(try #require(bills.editing))
		#expect(session.reverts == ["bill:netflix"] && bills.editing == nil)

		await bills.edit(bill("netflix"))
		session.whileReverting = { await bills.edit(bill("gym")) }
		await bills.revertUpgrade(try #require(bills.editing))
		#expect(session.reverts.count == 2 && bills.editing?.id == "gym")
	}

	@Test func aClosedGoalOffersNoRevert() async {
		let session = UpgradeSession()
		session.upgraded = ["goal:vacation"]
		session.closedGoals = ["goal:vacation"]
		let workspace = WorkspaceModel(library: UpgradeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		#expect(!workspace.isUpgraded("goal:vacation"), "MIG-4.7: a closed goal offers no Revert")
	}

	@Test func figuresThatIgnoreAnEditNeverStayOnScreen() async throws {
		let session = UpgradeSession()
		let (model, _) = await openUpgrade(session)
		session.previewFails = true
		await model.choose(.savings, for: try #require(model.visible.first { $0.key == "kind:carloan" }))
		#expect(model.failure != nil)
		session.previewFails = false
		await model.load()
		#expect(model.failure == nil && model.visible.first { $0.key == "kind:carloan" }?.kindChange?.kind == .savings)
	}

	private func uncheckAll(_ model: UpgradeModel) {
		for suggestion in model.visible { model.check(suggestion, false) }
	}

	private func openUpgrade(_ session: UpgradeSession = UpgradeSession()) async -> (UpgradeModel, UpgradeSession) {
		let library = UpgradeLibrary(session: session)
		let workspace = WorkspaceModel(library: library, format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let model = UpgradeModel(workspace: workspace, today: "2026-11-22")
		await model.load()
		return (model, session)
	}
}

func suggestion(
	_ key: String, _ conversion: MigrationConversion, name: String, confidence: MigrationConfidence,
	target: Int64? = nil, blockedBy: String? = nil, hiddenGoalsGroup: String? = nil, filing: BillFiling? = nil
) -> MigrationSuggestion {
	MigrationSuggestion(
		key: key,
		conversion: conversion,
		subjectId: String(key.split(separator: ":").last ?? ""),
		subjectName: name,
		filing: filing,
		confidence: confidence,
		foundIn: "",
		signals: [],
		proposal: MigrationProposal(target: target, targetDate: nil, kind: nil, displayName: nil, icon: nil, nativeType: nil, nativeMeta: nil),
		conflicts: [],
		blocked: nil,
		blockedBy: blockedBy,
		effects: [],
		kindChange: nil,
		goalPreview: nil,
		availableNow: nil,
		targetInActual: false,
		makesGoalsGroup: false,
		hiddenGoalsGroup: hiddenGoalsGroup,
		fixedDates: false,
		dismissed: false
	)
}

private final class UpgradeSession: BudgetSession, @unchecked Sendable {
	let canExport = true
	func billForm(_ billID: String?, _ bill: BillDraft, today: String) async throws -> BillForm { BillForm.quiet(for: bill) }
	@Guarded var offered = false
	@Guarded var imported = false
	@Guarded var offerMarks = 0
	@Guarded var goalsGroupHidden = false
	@Guarded var applied: [MigrationSelection] = []
	@Guarded var reverts: [String] = []
	@Guarded var whileReverting: (@MainActor @Sendable () async -> Void)?
	@Guarded var upgraded: [String] = []
	@Guarded var closedGoals: Set<String> = []
	@Guarded var previews: [MigrationSelection] = []
	@Guarded var previewFails = false
	@Guarded var applyFails = false
	@Guarded var hasUnsureGoal = false
	@Guarded var carLoanConfidence = MigrationConfidence.shown
	@Guarded var netflixIcon: String?
	@Guarded var noSuggestions = false
	@Guarded var goalConfidence = MigrationConfidence.preTicked
	@Guarded var schedules = [suggestion("bill:netflix", .bill, name: "Netflix", confidence: .preTicked, filing: .bill)]
	/// What the car loan's row proposes before and after an account type changes. Nil leaves the row out.
	@Guarded var carLoanKind: @Sendable (_ typeChanged: Bool) -> CategoryKind? = { _ in .debtPrincipal }
	/// Holds the next list until it's let go.
	@Guarded var suggestionsGate: ImportGate?
	@Guarded var readOnly: ReadOnlyKind?
	@Guarded var accountTypeCalls: [[PendingAccountType]] = []
	@Guarded var turned: [GoalRequest] = []
	@Guarded var turnedBack: [String] = []
	@Guarded var offerTarget: Int64? = 300_000
	@Guarded var offerRefusal: String?
	@Guarded var typeReason = "Nothing marks it as a debt."

	@Guarded var storedLabel: String?
	@Guarded var typeWrites: [Command] = []

	static let offBudgetChoices = [
		AccountLabelChoice(code: "other_asset", title: "Other asset", sentence: "", accountType: .investmentOrOtherAsset, typeTitle: "Investment or other asset"),
		AccountLabelChoice(code: "mortgage", title: "Mortgage", sentence: "", accountType: .loan, typeTitle: "Loan"),
		AccountLabelChoice(code: "student_loan", title: "Student loan", sentence: "", accountType: .loan, typeTitle: "Loan")
	]

	func perform(_ command: Command) async throws { typeWrites.append(command) }

	func accountType(_ accountID: String, today: String) async throws -> AccountTypeInfo {
		AccountTypeInfo(accountId: accountID, name: "Mortgage", balance: 0, offBudget: true, accountType: .loan, headline: storedLabel ?? "Loan", label: storedLabel, title: "Loan", groupTitle: "Loans", sentence: "", reason: typeReason, onBudgetLoanLine: nil, actualType: nil, choices: Self.offBudgetChoices, movedInto: [])
	}

	func migrationAccounts(today: String, pending: [PendingAccountType]) async throws -> [MigrationAccount] {
		accountTypeCalls.append(pending)
		let picked = Self.offBudgetChoices.first { $0.code == pending.first?.label }
		func info(_ choice: AccountLabelChoice?) -> AccountTypeInfo {
			let type = choice?.accountType ?? .investmentOrOtherAsset
			return AccountTypeInfo(accountId: "mortgage", name: "Mortgage", balance: 0, offBudget: true, accountType: type, headline: choice?.title ?? type.title, label: choice?.code, title: type.title, groupTitle: type.groupTitle, sentence: "", reason: "", onBudgetLoanLine: nil, actualType: nil, choices: Self.offBudgetChoices, movedInto: [])
		}
		return [MigrationAccount(detected: info(nil), chosen: info(picked))]
	}

	func goalOffer(categoryID: String, today: String) async throws -> GoalOffer {
		GoalOffer(name: "Vacation", refusal: offerRefusal, target: offerTarget, targetDate: "2027-06-30", otherSources: [], available: 120_000, movedOffBudget: 0, targetInActual: false, makesGoalsGroup: false, hiddenGoalsGroup: nil, preview: nil)
	}

	func turnIntoGoal(_ request: GoalRequest) async throws { turned.append(request) }

	func envelopeOffer(goalID: String, today: String) async throws -> EnvelopeOffer {
		EnvelopeOffer(name: "Vacation", refusal: nil, target: 300_000, groupName: "Fun", reachedYear: nil, noteRemoved: false, noteStays: false)
	}

	func turnIntoEnvelope(goalID: String, groupID: String?, today: String) async throws -> MigrationRevert {
		turnedBack.append(goalID)
		return .reverted(change: Change(entities: [], everything: true), notes: [])
	}

	func overview() async throws -> BudgetOverview {
		BudgetOverview(name: "Household", document: URL(filePath: "/tmp/budget"), readOnly: readOnly, accountGroups: [])
	}

	func undo() async throws {}
	func redo() async throws {}
	func maintain() async throws {}
	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}

	func migrationSuggestions(today: String, accountTypes: [PendingAccountType]) async throws -> [MigrationSuggestion] {
		if let gate = suggestionsGate {
			suggestionsGate = nil
			await gate.wait()
		}
		if noSuggestions { return [] }
		var carLoan = suggestion("kind:carloan", .kind, name: "Car Loan", confidence: carLoanConfidence)
		carLoan.proposal.kind = carLoanKind(!accountTypes.isEmpty)
		let unsure = hasUnsureGoal ? [suggestion("goal:repairs", .goal, name: "Repairs", confidence: .shown)] : []
		return unsure + [
			suggestion("goal:vacation", .goal, name: "Vacation", confidence: goalConfidence, target: 300_000, hiddenGoalsGroup: goalsGroupHidden ? "Goals" : nil),
			suggestion("goal:vacation2", .goal, name: "Vacation", confidence: goalConfidence, target: 100_000, blockedBy: "goal:vacation")
		] + (carLoan.proposal.kind == nil ? [] : [carLoan]) + schedules
	}

	func bills(today: String) async throws -> [BillSummary] {
		let draft = BillDraft(name: nil, payeeId: nil, accountId: nil, amount: .exact(amount: 1_599), date: .once(date: "2027-02-01"), categoryId: nil, autoPost: false)
		return [BillSummary(
			id: "netflix", name: "Netflix", payeeId: nil, payeeName: nil, accountId: nil, accountName: nil, categoryId: nil, scheduledAmount: -1_599, isIncome: false, flow: .out,
			autoPost: false, nextDate: "2027-02-01", state: .active, status: .upcoming, isEnded: false, draft: draft, customRule: false, icon: netflixIcon, filing: .bill, allowedFilings: [.bill, .scheduled]
		)]
	}

	func applyMigration(_ selection: MigrationSelection, today: String) async throws {
		if applyFails { throw FfiError.Storage(message: "disk I/O error") }
		applied.append(selection)
	}

	func migrationPreview(_ selection: MigrationSelection, today: String) async throws -> [MigrationSuggestion] {
		previews.append(selection)
		if previewFails { throw FfiError.Storage(message: "disk I/O error") }
		let all = try await migrationSuggestions(today: today, accountTypes: [])
		return selection.items.compactMap { item in
			guard var suggestion = all.first(where: { $0.key == item.key }) else { return nil }
			if let kind = item.edits.kind {
				suggestion.kindChange = MigrationKindChange(rows: 3, transfers: 3, amount: 115_650, purchases: 0, kind: kind)
			}
			return suggestion
		}
	}

	func revertMigration(key: String, groupID: String?, confirmed: Bool, today: String) async throws -> MigrationRevert {
		if key.hasPrefix("kind:"), !confirmed {
			return .confirmKind(change: MigrationKindChange(rows: 3, transfers: 3, amount: 115_650, purchases: 0, kind: .debtPrincipal), effects: [], replaces: nil)
		}
		reverts.append(key)
		await whileReverting?()
		return .reverted(change: Change(entities: [], everything: false), notes: [])
	}

	func appliedMigrations() async throws -> [AppliedMigration] {
		upgraded.map { key in
			let conversion: MigrationConversion = key.hasPrefix("kind:") ? .kind : key.hasPrefix("goal:") ? .goal : .bill
			return AppliedMigration(key: key, conversion: conversion, subjectId: String(key.split(separator: ":").last ?? ""), subjectName: nil, kind: nil, filing: nil, closed: closedGoals.contains(key))
		}
	}

	/// The core's MIG-1.1 rule: pending only after an import (`imported`),
	/// until shown, and only with something to suggest.
	func migrationOfferDue(today: String) async throws -> Bool {
		imported && !offered && !noSuggestions
	}

	func markMigrationOffered() async throws {
		offered = true
		offerMarks += 1
	}
}

private final class UpgradeLibrary: BudgetLibrary, @unchecked Sendable {
	let session: UpgradeSession
	@Guarded var importErrors: [FfiError] = []

	init(session: UpgradeSession = UpgradeSession()) {
		self.session = session
	}

	func newBudgetDirectory() -> URL { URL(filePath: "/tmp/budgets/\(UUID().uuidString)", directoryHint: .isDirectory) }
	func open(document: URL) async throws -> any BudgetSession { session }
	func readActualZip(_ zip: URL) async throws -> any BudgetDraft {
		if !importErrors.isEmpty { throw importErrors.removeFirst() }
		session.imported = true
		return ReadyDraft(session)
	}
	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession { session }
	func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
}
