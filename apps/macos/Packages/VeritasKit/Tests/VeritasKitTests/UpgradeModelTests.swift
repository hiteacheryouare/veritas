import Foundation
import Testing
import VeritasCore
import VeritasKit

/// docs/finance/migration.md MIG-1: the offer after an import, the boxes,
/// and the one Apply.
@MainActor
struct UpgradeModelTests {
	@Test func anImportOffersTheSheetOnceAndRecordsItOutsideUndo() async {
		let library = UpgradeLibrary()
		let folder = TestFolder("window")
		let model = WorkspaceModel(library: library, format: MoneyFormat(), panels: folder.panels)
		await model.importActualZip(URL(filePath: "/tmp/actual.zip"))
		#expect(model.upgradeOfferPending, "the offer waits for the window to show it, after the tour")
		#expect(model.upgrade == nil)
		#expect(library.session.offerMarks == 0, "it's recorded only when it shows")
		await model.presentPendingUpgrade()
		#expect(model.upgrade?.step == .offer)
		#expect(library.session.offerMarks == 1)
		#expect(!model.upgradeOfferPending)

		model.upgrade = nil
		await model.reopen(document: URL(filePath: "/tmp/budget"))
		#expect(model.upgrade == nil, "it never opens by itself again")
		await model.importActualZip(URL(filePath: "/tmp/actual.zip"))
		#expect(!model.upgradeOfferPending, "not even after another import of the same file")

		model.showUpgrade()
		#expect(model.upgrade?.step == .overview, "the File menu opens it at any time")
	}

	@Test func anImportThatOnlySucceedsOnTryAgainStillArmsTheOffer() async {
		let library = UpgradeLibrary()
		library.importErrors = [.Storage(message: "disk I/O error")]
		let model = WorkspaceModel(library: library, format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/actual.zip"))
		#expect(model.alert?.offersRetry == true)
		#expect(!model.upgradeOfferPending)
		await model.retryFailedAction()
		#expect(model.phase == .open)
		#expect(model.upgradeOfferPending, "the retry arms it as the first attempt would have")
	}

	@Test func anOfferQueuedBeforeTheBudgetTurnsReadOnlyNeverShows() async {
		// The reviewer: a failed background check during the tour makes the budget read-only.
		let session = UpgradeSession()
		let workspace = WorkspaceModel(library: UpgradeLibrary(session: session), format: MoneyFormat())
		await workspace.importActualZip(URL(filePath: "/tmp/actual.zip"))
		#expect(workspace.upgradeOfferPending)
		session.readOnly = .trackingBudget
		await workspace.refresh()
		#expect(workspace.readOnly == .trackingBudget)
		await workspace.presentPendingUpgrade()
		#expect(workspace.upgrade == nil, "no offer on a read-only budget")
		#expect(session.offerMarks == 0, "and nothing is written")
		#expect(!workspace.upgradeOfferPending, "it doesn't come back later in the session")
	}

	@Test func anAccountTypeChosenInTheWizardIsPendingUntilApplyAndComesBackOffWhenRestored() async throws {
		let session = UpgradeSession()
		let workspace = WorkspaceModel(library: UpgradeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let model = UpgradeModel(workspace: workspace, offering: false)
		await model.load()
		let row = try #require(model.accountRows.first)
		#expect(model.hasAccountsStep)
		#expect(model.pending.isEmpty)
		let mortgage = UpgradeSession.offBudgetChoices[1]
		await model.choose(mortgage, for: row)
		#expect(model.pending == [PendingAccountType(accountId: "mortgage", label: "mortgage")])
		#expect(session.accountTypeCalls.last == model.pending, "the rows and the suggestions are recomputed with the pending type")
		#expect(model.accountChangeLines == ["Mortgage changes from Investment or other asset to Loan and is listed under Loans."])
		#expect(session.applied.isEmpty, "nothing is written until Apply")
		#expect(model.canApply, "a changed type alone is enough to apply")
		await model.choose(mortgage, for: model.accountRows[0])
		#expect(model.pending.count == 1, "choosing the selected label again changes nothing")
		await model.choose(UpgradeSession.offBudgetChoices[2], for: model.accountRows[0])
		#expect(model.pending == [PendingAccountType(accountId: "mortgage", label: "student_loan")], "another label replaces the pending one")
		#expect(model.accountRows[0].detected.label == nil)
		await model.choose(mortgage, for: model.accountRows[0])
		model.ticked = []
		#expect(await model.apply())
		#expect(session.applied.last?.accountTypes == [PendingAccountType(accountId: "mortgage", label: "mortgage")])
		#expect(model.pending.isEmpty)
	}

	/// The rows on screen are from before the change, so Confirm would leave it off its list.
	@Test func aTypeChangeThatCantBeReadBackIsntAppliedUntilItCanBeListed() async throws {
		let session = UpgradeSession()
		let workspace = WorkspaceModel(library: UpgradeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let model = UpgradeModel(workspace: workspace, offering: false)
		await model.load()
		workspace.sampleReadFailure = .Storage(message: "disk")
		await model.choose(UpgradeSession.offBudgetChoices[1], for: try #require(model.accountRows.first))
		#expect(model.failure != nil && workspace.alert == nil)
		#expect(model.accountChangeLines.isEmpty && !model.canApply)
		workspace.sampleReadFailure = nil
		await model.load()
		#expect(model.failure == nil && model.canApply)
		#expect(model.accountChangeLines.count == 1)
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
		])
		let text = UpgradeWords.signalText(signal, format: MoneyFormat())
		#expect(text == "You budgeted for it in 8 of the last 12 months and spent from it in 1. It held $380.00 at the end of October 2026.")
		#expect(!text.contains("now"))
		#expect(UpgradeWords.holdsNow(43_000, format: MoneyFormat()) == "Holds $430.00 now.")
	}

	@Test func aBudgetWithNoOpenAccountHasNoAccountsStep() async {
		let session = UpgradeSession()
		let workspace = WorkspaceModel(library: UpgradeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let model = UpgradeModel(workspace: workspace, offering: false)
		session.noSuggestions = true
		await model.load()
		#expect(model.accountRows.count == 1)
		#expect(!model.hasNothing, "an open account to list keeps the sheet from saying there is nothing")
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

	@Test func aReadOnlyBudgetCanReviewButNotApply() async {
		// Fred: the offer can show on a read-only budget, and Apply only then met the core's refusal.
		let session = UpgradeSession()
		session.readOnly = .trackingBudget
		let workspace = WorkspaceModel(library: UpgradeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let model = UpgradeModel(workspace: workspace, offering: false)
		await model.load()
		model.selectSuggested()
		#expect(!model.ticked.isEmpty, "the suggestions can still be reviewed")
		#expect(model.isReadOnly)
		#expect(!model.canApply)
		#expect(await model.apply() == false)
		#expect(session.applied.isEmpty, "nothing reaches the core")

		session.readOnly = nil
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let writable = UpgradeModel(workspace: workspace, offering: false)
		await writable.load()
		writable.selectSuggested()
		#expect(writable.canApply, "the same selection applies on a budget that can be changed")
	}

	@Test func aClosedOrReplacedBudgetsOfferNeverShowsOverTheNext() async {
		let session = UpgradeSession()
		let model = WorkspaceModel(library: UpgradeLibrary(session: session), format: MoneyFormat())
		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		#expect(model.upgradeOfferPending)
		await model.closeBudget()
		#expect(!model.upgradeOfferPending, "closing it mid-tour drops the offer")
		await model.presentPendingUpgrade()
		#expect(model.upgrade == nil)
		#expect(session.offerMarks == 0)

		await model.importActualZip(URL(filePath: "/tmp/a.zip"))
		#expect(model.upgradeOfferPending)
		session.offered = true
		await model.reopen(document: URL(filePath: "/tmp/b"))
		#expect(!model.upgradeOfferPending, "opening another budget drops it too")
	}

	@Test func aReopenReArmsAnOfferThatNeverShowedAndOnlyTheCoreDecides() async {
		let session = UpgradeSession()
		session.imported = true
		let model = WorkspaceModel(library: UpgradeLibrary(session: session), format: MoneyFormat())
		await model.reopen(document: URL(filePath: "/tmp/budget"))
		#expect(model.upgradeOfferPending, "quit mid-tour: imported, never shown, something to suggest")

		let empty = UpgradeSession()
		empty.noSuggestions = true
		let quiet = WorkspaceModel(library: UpgradeLibrary(session: empty), format: MoneyFormat())
		await quiet.importActualZip(URL(filePath: "/tmp/actual.zip"))
		#expect(!quiet.upgradeOfferPending, "an import with nothing to suggest isn't offered")

		let created = UpgradeSession()
		let fresh = WorkspaceModel(library: UpgradeLibrary(session: created), format: MoneyFormat())
		await fresh.createBudget(NewBudget(name: "Fresh", currencyCode: "USD", numberStyle: .commaDot, accounts: [], hasRetirementPlan: false, hasHealthSavingsAccount: false))
		#expect(!fresh.upgradeOfferPending, "a budget made in Veritas is never offered")
		await fresh.reopen(document: URL(filePath: "/tmp/budget"))
		#expect(!fresh.upgradeOfferPending)
		#expect(created.offerMarks == 0)
	}

	@Test func uiTestLaunchesCanTurnTheOfferOff() async {
		let library = UpgradeLibrary()
		let model = WorkspaceModel(library: library, format: MoneyFormat(), offersUpgradeAfterImport: false)
		await model.importActualZip(URL(filePath: "/tmp/actual.zip"))
		#expect(!model.upgradeOfferPending)
		await model.presentPendingUpgrade()
		#expect(model.upgrade == nil)
		#expect(library.session.offerMarks == 0)
	}

	@Test func onlyPreTickedItemsStartTickedAndABlockedPairTicksOne() async {
		let (model, _) = await openUpgrade()
		#expect(model.ticked == ["goal:vacation", "bill:netflix"])
		let second = model.visible.first { $0.key == "goal:vacation2" }!
		#expect(!model.isTickable(second))
		#expect(model.blockedReason(second) == "Another envelope you picked as a goal has this name too. Rename one of them first.")
		model.toggle(model.visible.first { $0.key == "goal:vacation" }!)
		#expect(model.isTickable(second))
		model.toggle(model.visible.first { $0.key == "kind:carloan" }!)
		#expect(model.ticked.contains("kind:carloan"))
		model.selectSuggested()
		#expect(!model.ticked.contains("kind:carloan"), "Select suggested never ticks a shown item")
	}

	@Test func applySendsEveryTickedItemWithItsTargetAndNoteChoice() async {
		let (model, session) = await openUpgrade()
		model.writesNoteInActual.insert("goal:vacation")
		#expect(await model.apply())
		let sent = session.applied.first
		#expect(sent?.items.map(\.key).sorted() == ["bill:netflix", "goal:vacation"])
		let goal = sent?.items.first { $0.key == "goal:vacation" }
		#expect(goal?.edits.target == 300_000)
		#expect(goal?.edits.writeNoteInActual == true)
		#expect(sent?.consentShowGoalsGroup == false)
	}

	@Test func aHiddenGoalsGroupNeedsTheUsersYes() async {
		let session = UpgradeSession()
		session.goalsGroupHidden = true
		let (model, _) = await openUpgrade(session)
		#expect(model.needsGoalsGroupConsent)
		#expect(!model.canApply)
		model.consentShowGoalsGroup = true
		#expect(model.canApply)
	}

	@Test func aKindRevertAsksFirstAndThenWrites() async {
		let (model, session) = await openUpgrade()
		await model.revert("kind:carloan")
		guard case .kind(let key, let change, _, _) = model.question else {
			Issue.record("expected the reversed confirm")
			return
		}
		#expect(key == "kind:carloan")
		#expect(UpgradeWords.kindChange(change, format: MoneyFormat(), reverting: true) == "3 moves between accounts, 1,156.50 in all, will count as spending again instead of debt paydown.")
		#expect(session.reverts.isEmpty, "nothing is written until confirmed")
		await model.revert(key, confirmed: true)
		#expect(session.reverts == ["kind:carloan"])
		#expect(model.question?.id == nil)
	}

	@Test func reviewEditsForAKindAndABillReachTheCommand() async {
		let (model, session) = await openUpgrade()
		model.toggle(model.visible.first { $0.key == "kind:carloan" }!)
		model.kinds["kind:carloan"] = .savings
		model.displayNames["bill:netflix"] = "Streaming"
		model.icons["bill:netflix"] = "tv"
		#expect(await model.apply())
		let items = session.applied.first?.items ?? []
		#expect(items.first { $0.key == "kind:carloan" }?.edits.kind == .savings)
		let bill = items.first { $0.key == "bill:netflix" }
		#expect(bill?.edits.displayName == "Streaming")
		#expect(bill?.edits.icon == "tv")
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

	@Test func confirmShowsFiguresForTheChosenKindAndClosedGoalsOfferNoRevert() async {
		let (model, session) = await openUpgrade()
		model.toggle(model.visible.first { $0.key == "kind:carloan" }!)
		model.kinds["kind:carloan"] = .savings
		await model.continueToConfirm()
		#expect(model.step == .confirm)
		#expect(session.previews.first?.items.first { $0.key == "kind:carloan" }?.edits.kind == .savings, "MIG-2.4: the preview gets the chosen kind")
		#expect(model.confirming.first { $0.key == "kind:carloan" }?.kindChange?.kind == .savings)

		session.upgraded = ["goal:vacation"]
		session.closedGoals = ["goal:vacation"]
		let workspace = WorkspaceModel(library: UpgradeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		#expect(!workspace.isUpgraded("goal:vacation"), "MIG-4.7: a closed goal offers no Revert")
	}

	@Test func aFailedPreviewStaysOnReviewWithTheError() async {
		let session = UpgradeSession()
		session.previewFails = true
		let (model, _) = await openUpgrade(session)
		model.step = .review
		await model.continueToConfirm()
		#expect(model.step == .review, "Confirm never shows figures that ignore an edit")
		#expect(model.problem != nil)
		#expect(model.confirming.isEmpty)
	}

	@Test func theOverviewCountsEachConversion() async {
		let (model, _) = await openUpgrade()
		#expect(model.counts.map(\.count) == [2, 1, 1])
		#expect(model.counts.map(\.conversion) == [.goal, .kind, .bill])
	}

	private func openUpgrade(_ session: UpgradeSession = UpgradeSession()) async -> (UpgradeModel, UpgradeSession) {
		let library = UpgradeLibrary(session: session)
		let workspace = WorkspaceModel(library: library, format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let model = UpgradeModel(workspace: workspace, offering: false, today: "2026-11-22")
		await model.load()
		return (model, session)
	}
}

private func suggestion(
	_ key: String, _ conversion: MigrationConversion, name: String, confidence: MigrationConfidence,
	target: Int64? = nil, blockedBy: String? = nil, asksToShowGoalsGroup: Bool = false
) -> MigrationSuggestion {
	MigrationSuggestion(
		key: key,
		conversion: conversion,
		subjectId: String(key.split(separator: ":").last ?? ""),
		subjectName: name,
		confidence: confidence,
		signals: [],
		proposal: MigrationProposal(target: target, targetDate: nil, kind: nil, displayName: nil, icon: nil, nativeType: nil, nativeMeta: nil),
		conflicts: [],
		blocked: nil,
		blockedBy: blockedBy,
		confirmLines: [],
		effects: [],
		kindChange: nil,
		goalPreview: nil,
		availableNow: nil,
		targetInActual: false,
		asksToShowGoalsGroup: asksToShowGoalsGroup,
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
	@Guarded var noSuggestions = false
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
		let changed = picked != nil
		return [MigrationAccount(detected: info(nil), chosen: info(picked), changeLine: changed ? "Mortgage changes from Investment or other asset to Loan and is listed under Loans." : nil)]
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
		if noSuggestions { return [] }
		return [
			suggestion("goal:vacation", .goal, name: "Vacation", confidence: .preTicked, target: 300_000, asksToShowGoalsGroup: goalsGroupHidden),
			suggestion("goal:vacation2", .goal, name: "Vacation", confidence: .preTicked, target: 100_000, blockedBy: "goal:vacation"),
			suggestion("kind:carloan", .kind, name: "Car Loan", confidence: .shown),
			suggestion("bill:netflix", .bill, name: "Netflix", confidence: .preTicked)
		]
	}

	func applyMigration(_ selection: MigrationSelection, today: String) async throws {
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
			return AppliedMigration(key: key, conversion: conversion, subjectId: String(key.split(separator: ":").last ?? ""), closed: closedGoals.contains(key))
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
	func importActualZip(_ zip: URL, saveAs document: URL) async throws -> any BudgetSession {
		if !importErrors.isEmpty { throw importErrors.removeFirst() }
		session.imported = true
		return session
	}
	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession { session }
	func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
}
