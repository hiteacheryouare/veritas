import Foundation
import Testing
import VeritasCore
import VeritasTestSupport
@testable import VeritasKit

/// R-BUD-1, R-BUD-3, R-BUD-4 on the window side: what the Budget screen asks
/// the core for and what it sends back.
@MainActor
struct BudgetScreenTests {
	let session = BudgetFakeSession()

	@Test func theCoresAmountFieldTextOpensAndAppends() async throws {
		// R-BUD-3: open on 412.00, type +40, Comes to 452.00.
		let field = AmountFieldModel(amount: 41_200, style: .commaDot, reader: CoreAmountReader())
		#expect(field.text == "412.00")
		field.type("+")
		#expect(field.text == "412.00+")
		field.type("412.00+40")
		#expect(await field.commit() == 45_200)
		#expect(field.problem == nil)
	}

	@Test func anUnreadableAmountKeepsTheOldValueAndSaysWhy() async {
		// D37 and design/interaction.md, arithmetic fields 9.
		let field = AmountFieldModel(amount: 41_200, style: .commaDot, reader: CoreAmountReader())
		field.type("+")
		#expect(await field.commit() == nil)
		#expect(field.problem == "We can't read 412.00+ as an amount.")
		#expect(field.original == 41_200)
	}

	@Test func anEmptyAmountAsksForOne() async {
		let field = AmountFieldModel(amount: 41_200, style: .commaDot, reader: CoreAmountReader(isBudgetField: true, currency: "USD"))
		field.type("")
		#expect(await field.commit() == nil)
		#expect(field.problem == "Enter an amount.")
	}

	@Test func anExpressionPreviewsWhatReturnWouldSet() async throws {
		let field = AmountFieldModel(amount: 41_200, style: .commaDot, reader: CoreAmountReader())
		field.type("+")
		field.type("412.00+40")
		var turns = 0
		while field.preview == nil, turns < 200 {
			try await Task.sleep(for: .milliseconds(5))
			turns += 1
		}
		#expect(field.preview == 45_200)
		#expect(!AmountFieldModel.isExpression("-50"))
		#expect(AmountFieldModel.isExpression("12*3"))
	}

	@Test func committingSendsSetBudgetAndMovesToTheNextEnvelope() async {
		let screen = await openScreen()
		screen.beginEditing("groceries")
		screen.editing?.type("+")
		screen.editing?.type("412.00+40")
		await screen.commitEditing(thenMove: 1)
		#expect(session.commands == [.setBudget(month: BudgetFakeSession.month, categoryId: "groceries", amount: 45_200)])
		#expect(screen.editingID == "dining")
	}

	@Test func anUnchangedAmountSendsNothing() async {
		let screen = await openScreen()
		screen.beginEditing("groceries")
		await screen.commitEditing()
		#expect(session.commands.isEmpty)
		#expect(screen.editing == nil)
	}

	@Test func incomeEnvelopesAreNotBudgetedHere() async {
		let screen = await openScreen()
		screen.beginEditing("salary")
		#expect(screen.editing == nil)
	}

	@Test func arrowsWalkEnvelopesAndOptionArrowsJumpGroups() async {
		let screen = await openScreen()
		screen.moveSelection(by: 1)
		#expect(screen.selection == "groceries")
		screen.moveSelection(by: 1)
		#expect(screen.selection == "dining")
		screen.moveSelectionToGroup(by: 1)
		#expect(screen.selection == "rent")
		screen.moveSelectionToGroup(by: -1)
		#expect(screen.selection == "groceries")
	}

	@Test func aFoldedGroupHidesItsEnvelopesFromTheKeyboardAndKeepsTheRest() async {
		let screen = await openScreen()
		await screen.toggleGroup("everyday")
		#expect(screen.isCollapsed("everyday"))
		#expect(screen.envelopeIDs == ["rent", "salary"])
		screen.moveSelection(by: 1)
		#expect(screen.selection == "rent")
		screen.moveSelectionToGroup(by: -1)
		#expect(screen.selection == "rent")
		await screen.toggleGroup("everyday")
		#expect(screen.envelopeIDs == ["groceries", "dining", "rent", "salary"])
	}

	@Test func foldingTheGroupOfTheSelectionClearsIt() async {
		let screen = await openScreen()
		screen.selection = "dining"
		await screen.toggleGroup("everyday")
		#expect(screen.selection == nil)
	}

	@Test func foldingAGroupSavesAnOpenBudgetedEditInIt() async {
		let screen = await openScreen()
		screen.beginEditing("groceries")
		screen.editing?.type("452.00")
		await screen.toggleGroup("everyday")
		#expect(session.commands == [.setBudget(month: BudgetFakeSession.month, categoryId: "groceries", amount: 45_200)])
		#expect(screen.editingID == nil)
		#expect(screen.isCollapsed("everyday"))
	}

	@Test func foldingAnotherGroupLeavesTheOpenEditAlone() async {
		let screen = await openScreen()
		screen.beginEditing("groceries")
		await screen.toggleGroup("housing")
		#expect(screen.editingID == "groceries")
	}

	@Test func aGroupFoldedWhileAnotherFoldSavesItsEditStaysFolded() async {
		let screen = await openScreen()
		let (entered, enteredSignal) = AsyncStream<Void>.makeStream()
		let (release, releaseSignal) = AsyncStream<Void>.makeStream()
		session.performGate = {
			enteredSignal.yield()
			for await _ in release { break }
		}
		screen.beginEditing("groceries")
		screen.editing?.type("452.00")
		let foldingEveryday = Task { await screen.toggleGroup("everyday") }
		for await _ in entered { break }
		session.performGate = nil
		await screen.toggleGroup("housing")
		releaseSignal.yield()
		await foldingEveryday.value
		#expect(screen.isCollapsed("everyday"))
		#expect(screen.isCollapsed("housing"))
	}

	@Test func optionClickFoldsEveryGroupThenOpensEveryGroup() async {
		let screen = await openScreen()
		await screen.toggleGroup("housing", all: true)
		#expect(screen.envelopeIDs.isEmpty)
		await screen.toggleGroup("everyday", all: true)
		#expect(screen.envelopeIDs == ["groceries", "dining", "rent", "salary"])
	}

	@Test func collapseAllGroupsSavesTheOpenEditAndClearsTheSelection() async {
		let screen = await openScreen()
		screen.selection = "rent"
		screen.beginEditing("groceries")
		screen.editing?.type("452.00")
		await screen.setAllGroupsCollapsed(true)
		#expect(session.commands == [.setBudget(month: BudgetFakeSession.month, categoryId: "groceries", amount: 45_200)])
		#expect(screen.envelopeIDs.isEmpty)
		#expect(screen.selection == nil)
		await screen.setAllGroupsCollapsed(false)
		#expect(screen.envelopeIDs == ["groceries", "dining", "rent", "salary"])
	}

	@Test func expandAllGroupsKeepsTheSelection() async {
		let screen = await openScreen()
		await screen.toggleGroup("housing")
		screen.selection = "dining"
		await screen.setAllGroupsCollapsed(false)
		#expect(screen.selection == "dining")
		#expect(!screen.isCollapsed("housing"))
	}

	@Test func aNewEnvelopeGoesInTheSelectionsGroupOrTheFirstSpendingGroup() async {
		let screen = await openScreen()
		#expect(screen.groupsForNewEnvelopes.map(\.id) == ["everyday", "housing"])
		#expect(screen.groupForNewEnvelope == "everyday")
		screen.selection = "rent"
		#expect(screen.groupForNewEnvelope == "housing")
		screen.selection = "salary"
		#expect(screen.groupForNewEnvelope == "everyday", "income takes no new envelopes")
	}

	@Test func foldedGroupsAreRememberedAcrossLaunchesAndStartOpen() async {
		let local = InMemoryBudgetSettings()
		let first = WorkspaceModel(library: BudgetFakeLibrary(session: session), localSettings: local, format: MoneyFormat())
		await first.reopen(document: URL(filePath: "/tmp/budget"))
		#expect(first.collapsedGroups.isEmpty)
		first.setCollapsedGroups(["housing"])

		let relaunched = WorkspaceModel(library: BudgetFakeLibrary(session: session), localSettings: local, format: MoneyFormat())
		await relaunched.reopen(document: URL(filePath: "/tmp/budget"))
		#expect(relaunched.collapsedGroups == ["housing"])
	}

	@Test func addingAnEnvelopeOpensItsFoldedGroup() async {
		let screen = await openScreen()
		await screen.toggleGroup("everyday")
		_ = await screen.createEnvelope(in: "everyday", named: "Coffee")
		#expect(!screen.isCollapsed("everyday"))
	}

	@Test func monthsStayInsideTheBudget() async {
		let screen = await openScreen()
		#expect(screen.canGoBack)
		#expect(!screen.canGoForward)
		#expect(Month(year: 2026, month: 1).adding(months: -1) == Month(year: 2025, month: 12))
		#expect(Month(year: 2026, month: 12).adding(months: 1) == Month(year: 2027, month: 1))
	}

	@Test func par_1_openingTheScreenRefreshesTheMonthsBeforeReadingTheSheet() async {
		let workspace = WorkspaceModel(library: BudgetFakeLibrary(session: session), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let screen = BudgetScreenModel(workspace: workspace, month: BudgetFakeSession.month)
		await screen.open()
		#expect(session.reads == ["range", "month"])
		await screen.load()
		#expect(session.reads == ["range", "month", "month"], "a reload after an edit leaves the months alone")
	}

	@Test func groupsStartCollapsedFoldsEveryGroupOnTheFirstLoadOnly() async {
		let workspace = WorkspaceModel(library: BudgetFakeLibrary(session: session), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		workspace.foldsGroupsOnNextLoad = true
		let screen = BudgetScreenModel(workspace: workspace, month: BudgetFakeSession.month)
		await screen.open()
		let all = Set(screen.groups.map(\.id))
		#expect(!all.isEmpty)
		#expect(workspace.collapsedGroups == all)
		#expect(screen.envelopeIDs.isEmpty)
		await screen.toggleGroup(screen.groups[0].id)
		await screen.load()
		#expect(!screen.isCollapsed(screen.groups[0].id), "a reload keeps what the person opened")
	}

	@Test func aBudgetOpensWithTheBillsDueSoonUnlessRemindersAreOff() async throws {
		let suite = TestDefaults.suite("BudgetScreenTests.billReminders")
		let defaults = try #require(UserDefaults(suiteName: suite))
		defaults.removePersistentDomain(forName: suite)
		defer { defaults.removePersistentDomain(forName: suite) }
		let today = WorkspaceModel.today()
		session.upcomingBills = [Self.reminderRow("Internet", today, .due)]
		let workspace = WorkspaceModel(library: BudgetFakeLibrary(session: session), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.remindAboutBills(in: session, defaults: defaults)
		#expect(workspace.billReminder == "Internet is due \(BillWords.day(today, today: today)).")
		defaults.set(false, forKey: NudgePreferences.billRemindersKey)
		await workspace.remindAboutBills(in: session, defaults: defaults)
		#expect(workspace.billReminder == nil)
	}

	static func reminderRow(_ name: String, _ date: String, _ status: BillStatus, isIncome: Bool = false) -> UpcomingBill {
		UpcomingBill(billId: name, name: name, payeeName: nil, accountId: nil, date: date, scheduledAmount: -1_000, isIncome: isIncome, flow: isIncome ? .in : .out, filing: isIncome ? .paycheck : .bill, autoPost: false, status: status)
	}

	@Test func theReminderCountsDistinctUnpaidBillsNotOccurrences() {
		// BL-1, made-up case: a weekly gym bill shows twice in the window, the
		// phone's first occurrence is already paid, and a paycheck is income.
		let today = "2026-11-15"
		let rows = [
			Self.reminderRow("Rent", "2026-11-14", .missed),
			Self.reminderRow("Gym", "2026-11-15", .due),
			Self.reminderRow("Phone", "2026-11-15", .paid),
			Self.reminderRow("Paycheck", "2026-11-15", .due, isIncome: true),
			Self.reminderRow("Phone", "2026-11-18", .upcoming),
			Self.reminderRow("Gym", "2026-11-22", .upcoming)
		]
		let day = { BillWords.day($0, today: today) }
		#expect(BillWords.reminder(rows, today: today, days: 7) == "Rent was due \(day("2026-11-14")), and 2 other bills are due by \(day("2026-11-22")).")
		#expect(BillWords.reminder(Array(rows.prefix(3)), today: today, days: 3) == "Rent was due \(day("2026-11-14")), and 1 other bill is due by \(day("2026-11-18")).")
		#expect(BillWords.reminder([rows[2], rows[3]], today: today, days: 3) == nil, "only paid and income rows: no banner")
		let unnamed = UpcomingBill(billId: "x", name: nil, payeeName: "Comcast", accountId: nil, date: "2026-11-16", scheduledAmount: -1_000, isIncome: false, flow: .out, filing: .bill, autoPost: false, status: .upcoming)
		#expect(BillWords.reminder([unnamed], today: today, days: 3) == "Comcast is due \(day("2026-11-16")).")
	}

	@Test func coveringOverspendingAndMovingBudgetSendTheirCommands() async {
		// R-BUD-4
		let screen = await openScreen()
		#expect(await screen.coverOverspending("dining", from: "groceries"))
		#expect(await screen.moveBudget(amount: 500, from: nil, to: "rent"))
		#expect(session.commands == [
			.coverOverspending(month: BudgetFakeSession.month, categoryId: "dining", fromCategoryId: "groceries", amount: nil),
			.moveBudget(month: BudgetFakeSession.month, amount: 500, fromCategoryId: nil, toCategoryId: "rent")
		])
		#expect(screen.sources.map(\.id) == ["groceries"])
	}

	@Test func hiddenEnvelopesShowOnlyWhenAsked() async {
		session.hideRent = true
		let screen = await openScreen()
		#expect(!screen.envelopeIDs.contains("rent"))
		#expect(screen.hasHiddenEnvelopes)
		screen.workspace.showsHiddenEnvelopes = true
		#expect(screen.envelopeIDs.contains("rent"))
	}

	@Test func goalsLoadWithTheMonth() async {
		session.goals = [
			Self.goal("laptop", state: .active, available: 112_000, target: 150_000),
			Self.goal("tires", state: .closed, available: 0, target: 85_000)
		]
		let screen = await openScreen()
		#expect(screen.goals.map(\.id) == ["laptop"], "closed goals stay off the overview")
		#expect(screen.goals[0].progressPercent == 74)
		#expect(screen.goals[0].targetMonth == Month(year: 2027, month: 3))
	}

	@Test func goalCardsRoundToWholeUnits() {
		let format = MoneyFormat()
		#expect(format.wholeCurrency(112_000) == "$1,120")
		#expect(format.wholeCurrency(41_050) == "$411")
		#expect(format.wholeCurrency(-41_049) == "\u{2212}$410")
	}

	@Test func deletingAnEnvelopeWithHistoryArchivesItInstead() async {
		// R-BUD-5
		let screen = await openScreen()
		#expect(await screen.removal(for: "rent") == .delete)
		session.history = CategoryHistory(transactions: 12, budgetedMonths: 3, taxBucket: "medical")
		#expect(await screen.removal(for: "rent") == .archive(transactions: 12, budgetedMonths: 3, taxBucket: "medical"))
	}

	@Test func movingAnEnvelopesHistoryWaitsForWhatItDoesToATaxCategory() async throws {
		let screen = await openScreen()
		let rows = screen.spendingEnvelopes
		let moving = DeleteMovingModel(screen: screen, envelope: try #require(rows.first), taxBucket: "medical")
		moving.destination = try #require(moving.destinations.first).id
		let read = moving.linesToRead, commands = session.commands.count
		#expect(await !moving.delete(having: read) && moving.taxWarning != nil, "nothing had read it yet")
		#expect(await !moving.delete(having: read) && session.commands.count == commands, "it's known, and still not on screen")
		#expect(await moving.delete(having: moving.linesToRead) && session.commands.count == commands + 1)
	}

	@Test func movingHistoryAcrossTaxBucketsWarnsAsTax8Says() {
		#expect(TaxBuckets.mergeWarning(source: "Gifts", sourceBucket: "charitable", target: "Dining out", targetBucket: nil)
			== "Gifts is in the Charitable giving tax bucket and Dining out isn't in one, so its history will stop counting in Charitable giving, past years included. Transactions tagged for a tax bucket don't change.")
		#expect(TaxBuckets.mergeWarning(source: "Doctor", sourceBucket: "medical", target: "Pharmacy", targetBucket: "hsa")
			== "Doctor is in the Medical tax bucket and Pharmacy is in HSA contributions, so its history will count in HSA contributions, past years included. Transactions tagged for a tax bucket don't change.")
		#expect(TaxBuckets.mergeWarning(source: "Doctor", sourceBucket: "medical", target: "Pharmacy", targetBucket: "medical") == nil)
		#expect(TaxBuckets.mergeWarning(source: "Dining", sourceBucket: nil, target: "Gifts", targetBucket: "charitable") == nil)
	}

	@Test func moveUpAndDownReorderWithinTheGroup() async {
		let screen = await openScreen()
		let order = screen.groups[0].envelopes.map(\.id)
		#expect(!screen.canMoveEnvelope(order[0], by: -1))
		#expect(!screen.canMoveEnvelope(order[order.count - 1], by: 1))
		await screen.moveEnvelope(order[1], by: -1)
		await screen.moveEnvelope(order[0], by: 1)
		await screen.moveEnvelope(order[order.count - 2], by: 1)
		#expect(session.commands == [
			.moveCategory(categoryId: order[1], groupId: "everyday", beforeCategoryId: order[0]),
			.moveCategory(categoryId: order[0], groupId: "everyday", beforeCategoryId: order.count > 2 ? order[2] : nil),
			.moveCategory(categoryId: order[order.count - 2], groupId: "everyday", beforeCategoryId: nil)
		])
	}

	@Test func categoryAndGroupEditsSendTheirCommands() async {
		let screen = await openScreen()
		#expect(await screen.createEnvelope(in: "housing", named: "Water"))
		#expect(await screen.renameEnvelope("rent", to: "Mortgage"))
		await screen.moveEnvelope("rent", to: "everyday", before: "dining")
		await screen.moveEnvelope("rent", to: "everyday", before: "rent")
		await screen.archive("dining")
		#expect(await screen.delete("dining", movingHistoryTo: "groceries"))
		await screen.moveGroup("housing", before: nil)
		await screen.setGroupHidden("housing", true)
		#expect(session.commands == [
			.createCategory(groupId: "housing", name: "Water"),
			.renameCategory(categoryId: "rent", name: "Mortgage"),
			.moveCategory(categoryId: "rent", groupId: "everyday", beforeCategoryId: "dining"),
			.archiveCategory(categoryId: "dining"),
			.deleteCategoryMovingHistory(categoryId: "dining", toCategoryId: "groceries"),
			.moveCategoryGroup(groupId: "housing", beforeGroupId: nil),
			.setCategoryGroupHidden(groupId: "housing", hidden: true)
		])
	}

	@Test func goalsSplitIntoOpenAndArchiveAndOnlyOpenOnesRetarget() async {
		session.goals = [
			Self.goal("laptop", state: .active, available: 112_000, target: 150_000),
			Self.goal("tires", state: .reachedSpent, available: 2_000, target: 85_000),
			Self.goal("vet", state: .closed, available: 0, target: 120_000)
		]
		let workspace = WorkspaceModel(library: BudgetFakeLibrary(session: session), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let goals = GoalsScreenModel(workspace: workspace)
		await goals.load()
		#expect(goals.open.map(\.id) == ["laptop", "tires"])
		#expect(goals.archive.map(\.id) == ["vet"])
		#expect(!(await goals.retarget(goals.archive[0], target: 1, date: nil)), "a closed goal is reopened first")
		#expect(!session.goals[1].canRetarget, "a spent goal is reopened or closed, not re-targeted")
		let closer = goals.closer(for: goals.open[1])
		await closer.open()
		#expect(await closer.save(), "nothing is left in it, so it closes with no rows")
		#expect(session.commands == [.closeGoal(goalId: "tires", balance: 0, rows: [], moveLaterTo: nil)])
	}

	@Test func anOvertakenGoalsLoadNeverShowsTheEmptyState() async {
		session.goals = [Self.goal("laptop", state: .active, available: 400, target: 1_000)]
		session.holdsGoals = true
		let workspace = WorkspaceModel(library: BudgetFakeLibrary(session: session), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let goals = GoalsScreenModel(workspace: workspace)
		let older = Task { await goals.load() }
		while session.heldGoalReads < 1 { await Task.yield() }
		let newer = Task { await goals.load() }
		while session.heldGoalReads < 2 { await Task.yield() }
		session.releaseOldestGoals()
		await older.value
		#expect(!goals.hasLoaded, "an overtaken load leaves the screen loading, not empty")
		#expect(goals.goals.isEmpty)
		session.releaseOldestGoals()
		await newer.value
		#expect(goals.hasLoaded)
		#expect(goals.open.map(\.id) == ["laptop"])
	}

	@Test func aSlowReloadNeverTakesTheScreenBackAMonth() async {
		session.echoesMonth = true
		let workspace = WorkspaceModel(library: BudgetFakeLibrary(session: session), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let october = Month(year: 2026, month: 10)
		let screen = BudgetScreenModel(workspace: workspace, month: october)
		await screen.load()
		session.slowMonth = october
		let reload = Task { await screen.load() }
		await Task.yield()
		await screen.nextMonth()
		await reload.value
		#expect(screen.month == BudgetFakeSession.month)
		#expect(screen.sheet?.month == BudgetFakeSession.month, "the October reload that finished last is dropped")
	}

	/// The glow is for covering an envelope in the month on screen. `month` moves
	/// before the next sheet arrives, so the reading has to come from the sheet.
	@Test func movingToAMonthWhereTheEnvelopeIsFineNeverGlowsIt() async throws {
		session.echoesMonth = true
		let workspace = WorkspaceModel(library: BudgetFakeLibrary(session: session), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let october = Month(year: 2026, month: 10)
		let screen = BudgetScreenModel(workspace: workspace, month: october)
		await screen.load()
		let before = try #require(screen.barReading("dining"))
		#expect(before == BarSnap.Reading(month: october, overspent: true))
		session.diningCovered = true
		session.slowMonth = BudgetFakeSession.month
		let move = Task { await screen.nextMonth() }
		try await Task.sleep(for: .milliseconds(100))
		let during = try #require(screen.barReading("dining"))
		#expect(screen.month == BudgetFakeSession.month)
		#expect(during.month == october, "the old sheet is still the one on screen")
		await move.value
		let after = try #require(screen.barReading("dining"))
		#expect(after == BarSnap.Reading(month: BudgetFakeSession.month, overspent: false))
		#expect(!BarSnap.plays(from: before, to: during))
		#expect(!BarSnap.plays(from: during, to: after))
	}

	@Test func coveringTheEnvelopeInTheMonthOnScreenGlowsIt() async throws {
		let screen = await openScreen()
		let before = try #require(screen.barReading("dining"))
		await screen.assignToUnderfunded()
		let after = try #require(screen.barReading("dining"))
		#expect(BarSnap.plays(from: before, to: after))
	}

	@Test func arrowKeysWalkTheGoalGridThenTheArchive() async {
		session.goals = (1...6).map { Self.goal("open\($0)", state: .active, available: 0, target: 100) }
			+ (1...2).map { Self.goal("closed\($0)", state: .closed, available: 0, target: 100) }
		let workspace = WorkspaceModel(library: BudgetFakeLibrary(session: session), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let goals = GoalsScreenModel(workspace: workspace)
		await goals.load()
		goals.showArchive(true)
		var visited: [String?] = []
		for move: GoalsScreenModel.Move in [.down, .right, .down, .down, .up, .left, .up, .right, .down, .down, .down, .down] {
			goals.moveSelection(move, columns: 4)
			visited.append(goals.selection)
		}
		#expect(visited == [
			"open1", "open2", "open6", "closed1", "open6", "open5", "open1", "open2",
			"open6", "closed1", "closed2", "closed2"
		])
		goals.selection = "open3"
		goals.moveSelection(.down, columns: 4)
		#expect(goals.selection == "open6", "down from a row above a short last row lands on its last card")
		#expect(goals.selectedGoal?.id == "open6")
	}

	@Test func theArchiveStartsFoldedAndTheArrowKeysStayOutOfIt() async {
		session.goals = [
			Self.goal("laptop", state: .active, available: 0, target: 100),
			Self.goal("vet", state: .closed, available: 0, target: 100)
		]
		let workspace = WorkspaceModel(library: BudgetFakeLibrary(session: session), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let goals = GoalsScreenModel(workspace: workspace)
		await goals.load()
		#expect(!goals.isArchiveShown)
		goals.moveSelection(.down, columns: 4)
		goals.moveSelection(.down, columns: 4)
		#expect(goals.selection == "laptop", "the folded archive's goals can't be reached")

		goals.showArchive(true)
		goals.moveSelection(.down, columns: 4)
		#expect(goals.selection == "vet")
		goals.showArchive(false)
		#expect(goals.selection == nil, "folding it takes the selection off a goal that's no longer shown")
	}

	@Test func aGoalJustClosedOrChosenFromElsewhereOpensTheArchive() async {
		session.goals = [
			Self.goal("laptop", state: .active, available: 0, target: 100),
			Self.goal("tires", state: .reachedSpent, available: 0, target: 100),
			Self.goal("vet", state: .closed, available: 0, target: 100)
		]
		let workspace = WorkspaceModel(library: BudgetFakeLibrary(session: session), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let goals = GoalsScreenModel(workspace: workspace)
		await goals.load()
		await goals.load()
		#expect(!goals.isArchiveShown, "goals closed before the screen opened stay folded away")

		session.goals[1] = Self.goal("tires", state: .closed, available: 0, target: 100)
		await goals.load()
		#expect(goals.isArchiveShown, "so the goal just closed is seen landing there")

		goals.showArchive(false)
		goals.focus("vet")
		#expect(goals.isArchiveShown)
		#expect(goals.selection == "vet")
	}

	@Test func aYenBudgetCellShowsWholeYenAndStoresHundredths() async throws {
		let field = AmountFieldModel(amount: 500_000, style: .commaDot, reader: CoreAmountReader(isBudgetField: true, currency: "JPY"))
		#expect(field.text == "5,000")
		#expect(await field.commit() == 500_000)
		field.type("5001")
		#expect(await field.commit() == 500_100)
	}

	@Test func anUntouchedFieldWithHiddenFractionsCommitsTheStoredAmount() async throws {
		let yen = CoreAmountReader(isBudgetField: true, currency: "JPY", hideDecimals: true)
		let field = AmountFieldModel(amount: 150_050, style: .commaDot, reader: yen)
		#expect(field.text == "1,501")
		#expect(field.isUntouched)
		#expect(await field.commit() == 150_050, "the stored integer, not the one read back from rounded text")
		field.type("1501")
		#expect(await field.commit() == 150_100)

		let hidden = AmountFieldModel(amount: 123_450, style: .commaDot, reader: CoreAmountReader(hideDecimals: true))
		#expect(await hidden.commit() == 123_450)
	}

	@Test(arguments: ["1/0", "(5", "5+", "12abc"])
	func textTheCoreCantReadKeepsTheOldValue(_ typed: String) async {
		let field = AmountFieldModel(amount: 41_200, style: .commaDot, reader: CoreAmountReader(isBudgetField: true, currency: "USD"))
		field.type(typed)
		#expect(await field.commit() == nil)
		#expect(field.problem == "We can't read \(field.text) as an amount.")
		#expect(field.original == 41_200)
	}

	/// The tone and progress are what the core answers for a goal with no pace
	/// and a balance that isn't below zero.
	static func goal(_ id: String, state: GoalState, available: Int64, target: Int64) -> GoalSummary {
		let reached = state == .reached || state == .reachedSpent
		return GoalSummary(
			id: id, categoryId: id, name: id.capitalized, target: target, targetDate: "2027-03-01", icon: nil, color: nil,
			state: state, available: available, spent: 0, tone: state == .closed ? .neutral : .available,
			progressPercent: reached ? 100 : UInt8(min(available * 100 / target, 99)),
			progressAmount: state == .reachedSpent ? target : available,
			suggestedMonthly: state == .active ? 7_600 : nil, monthsLeft: 5,
			pace: nil, reachedMonth: nil, closedMonth: state == .closed ? Month(year: 2026, month: 8) : nil, laterBudget: [], newActivity: false
		)
	}

	@Test func todayIsTheLocalCivilDate() {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = TimeZone(identifier: "Pacific/Auckland")!
		// 2026-11-15 11:00 UTC is already the 16th in Auckland.
		#expect(WorkspaceModel.today(Date(timeIntervalSince1970: 1_794_740_400), calendar: calendar) == "2026-11-16")
	}

	@Test func tb_2_4_theResultLineSaysWhatTheCommandWrote() async {
		let screen = await openScreen()
		await screen.assignToUnderfunded()
		#expect(session.commands == [.assignToUnderfunded(month: BudgetFakeSession.month)])
		#expect(screen.quickResult == "Assigned $34.75 to 1 envelope", "the count and the amount come from the same writes")
	}

	@Test func tb_2_4_undoIsOfferedOnlyWhileTheQuickActionIsTheLastStep() async {
		let screen = await openScreen()
		await screen.assignToUnderfunded()
		#expect(screen.quickResult != nil)
		_ = await screen.coverOverspending("groceries", from: nil)
		#expect(screen.quickResult == nil, "Undo would undo the cover, not the assign")
		await screen.undoQuickAction()
		#expect(session.undos == 0, "nothing is undone once the line is gone")
	}

	@Test(arguments: [BudgetScreenModel.QuickAction.assign, .fundGoals])
	func tb_2_7_aQuickActionThatRequiresConfirmShowsItsPlanFirstAndWritesOnConfirm(_ action: BudgetScreenModel.QuickAction) async {
		session.requiresConfirm = true
		let screen = await openScreen()
		await screen.startQuickAction(action)
		#expect(screen.confirming == action)
		#expect(session.commands.isEmpty, "the first click writes nothing")
		await screen.confirmQuickAction()
		#expect(screen.confirming == nil)
		let command: Command = action == .assign ? .assignToUnderfunded(month: BudgetFakeSession.month) : .fundGoalsMonthly(month: BudgetFakeSession.month)
		#expect(session.commands == [command])
	}

	@Test func tb_2_7_backWritesNothing() async {
		session.requiresConfirm = true
		let screen = await openScreen()
		await screen.startQuickAction(.assign)
		screen.cancelConfirmation()
		await screen.confirmQuickAction()
		#expect(screen.confirming == nil)
		#expect(session.commands.isEmpty)
	}

	@Test func fin_7_textInTheOtherNumberFormatSaysWhyItIsRefused() async {
		let field = AmountFieldModel(amount: 4_200, style: .dotComma, reader: CoreAmountReader(isBudgetField: true, currency: "EUR"))
		field.type("1,500.50")
		#expect(await field.commit() == nil)
		#expect(field.problem == "We can't read 1,500.50 as an amount. This budget writes amounts like 1.234,56.")
		field.type("1.500,50")
		#expect(await field.commit() == 150_050)
	}

	@Test func tb_2_7_withoutRequiresConfirmAQuickActionRunsOnTheFirstClick() async {
		let screen = await openScreen()
		await screen.startQuickAction(.assign)
		#expect(screen.confirming == nil)
		#expect(session.commands == [.assignToUnderfunded(month: BudgetFakeSession.month)])
	}

	@Test func tb_2_7_holdThatRequiresConfirmKeepsItsAmountUntilConfirmed() async {
		session.requiresConfirm = true
		let screen = await openScreen()
		#expect(await screen.startHold(10_000) == false)
		#expect(screen.holdConfirming?.amount == 10_000)
		#expect(screen.holdConfirming?.preview == HoldPreview(change: 10_000, heldAfter: 10_000, toBudgetAfter: 21_240), "the core's preview, not a Swift copy")
		#expect(session.holdPreviews == [10_000])
		#expect(session.commands.isEmpty)
		#expect(await screen.confirmHold())
		#expect(session.commands == [.holdForNextMonth(month: BudgetFakeSession.month, amount: 10_000)])
	}

	/// The budget can change while the question is up, and then it's another plan.
	@Test(arguments: [BudgetScreenModel.QuickAction.assign, .fundGoals])
	func tb_2_7_aPlanThatChangedIsShownAgainBeforeItWrites(_ action: BudgetScreenModel.QuickAction) async {
		session.requiresConfirm = true
		let screen = await openScreen()
		await screen.startQuickAction(action)
		session.planned = 5_000
		#expect(await !screen.confirmQuickAction() && session.commands.isEmpty && screen.confirming == action)
		#expect((action == .assign ? screen.toBudgetActions?.assign : screen.toBudgetActions?.fundGoals)?.total == 5_000)
		#expect(await screen.confirmQuickAction() && session.commands.count == 1)
	}

	@Test func tb_2_7_aHoldThatWouldDoSomethingElseIsShownAgainBeforeItWrites() async {
		session.requiresConfirm = true
		let screen = await openScreen()
		_ = await screen.startHold(10_000)
		let less = HoldPreview(change: 6_000, heldAfter: 6_000, toBudgetAfter: 0)
		session.holdPreviewAnswer = less
		#expect(await !screen.confirmHold() && session.commands.isEmpty)
		#expect(screen.holdConfirming?.amount == 10_000 && screen.holdConfirming?.preview == less)
		#expect(await screen.confirmHold() && session.commands.count == 1)
	}

	/// The popover shows what it asks about until that's written, so its buttons never come back first.
	@Test(arguments: [BudgetScreenModel.QuickAction.assign, .fundGoals])
	func tb_2_7_aPlanStaysOnScreenWhileItIsWritten(_ action: BudgetScreenModel.QuickAction) async {
		session.requiresConfirm = true
		let screen = await openScreen()
		await screen.startQuickAction(action)
		session.performGate = { @MainActor in #expect(screen.confirming == action && screen.planToConfirm?.total == 3_475) }
		#expect(await screen.confirmQuickAction() && session.commands.count == 1)
		#expect(screen.confirming == nil && screen.planToConfirm == nil)
	}

	@Test func tb_2_7_aHoldStaysOnScreenWhileItIsWritten() async {
		session.requiresConfirm = true
		let screen = await openScreen()
		_ = await screen.startHold(10_000)
		session.performGate = { @MainActor in #expect(screen.holdConfirming?.amount == 10_000) }
		#expect(await screen.confirmHold() && session.commands.count == 1 && screen.holdConfirming == nil)
	}

	@Test func tb_2_7_holdWithoutRequiresConfirmWritesAtOnce() async {
		let screen = await openScreen()
		#expect(await screen.startHold(10_000))
		#expect(screen.holdConfirming == nil)
		#expect(session.holdPreviews.isEmpty)
		#expect(session.commands == [.holdForNextMonth(month: BudgetFakeSession.month, amount: 10_000)])
	}

	@Test func tb_2_7_aHoldTheCoreWouldNotWriteSkipsTheConfirmStep() async {
		session.requiresConfirm = true
		session.holdPreviewAnswer = nil
		let screen = await openScreen()
		_ = await screen.startHold(10_000)
		#expect(screen.holdConfirming == nil, "nothing to confirm when To Budget is 0 or below")
		#expect(session.commands == [.holdForNextMonth(month: BudgetFakeSession.month, amount: 10_000)], "the command gives its own refusal")
	}

	private func openScreen() async -> BudgetScreenModel {
		let workspace = WorkspaceModel(library: BudgetFakeLibrary(session: session), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let screen = BudgetScreenModel(workspace: workspace, month: BudgetFakeSession.month)
		await screen.load()
		return screen
	}
}

final class BudgetFakeSession: BudgetSession, @unchecked Sendable {
	static let month = Month(year: 2026, month: 11)
	let canExport = true
	@Guarded var commands: [Command] = []
	@Guarded var tagCompletion: TagCompletion?
	func suggestTags(text: String, cursor: UInt32) async throws -> TagCompletion? { tagCompletion }
	@Guarded var hideRent = false
	@Guarded var goals: [GoalSummary] = []
	@Guarded var history = CategoryHistory(transactions: 0, budgetedMonths: 0, taxBucket: nil)
	/// Answers with the month asked for instead of always November.
	@Guarded var echoesMonth = false
	@Guarded var echoesThrough = BudgetFakeSession.month
	@Guarded var slowMonth: Month?
	/// What the To Budget read answers for `requiresConfirm` (TB-2.7).
	@Guarded var requiresConfirm = false
	@Guarded var planned: Int64 = 3_475
	@Guarded var holdPreviewAnswer: HoldPreview? = HoldPreview(change: 10_000, heldAfter: 10_000, toBudgetAfter: 21_240)
	@Guarded var holdPreviews: [Int64] = []
	@Guarded var upcomingBills: [UpcomingBill] = []

	func upcoming(days: UInt32, today: String) async throws -> [UpcomingBill] { upcomingBills }

	func holdPreview(_ month: Month, amount: Int64, today: String) async throws -> HoldPreview? {
		holdPreviews.append(amount)
		return holdPreviewAnswer
	}

	func toBudgetActions(_ month: Month, today: String) async throws -> ToBudgetActions {
		let plan = ToBudgetPlanView(
			block: nil,
			fills: [ToBudgetFill(categoryId: "dining", name: "Dining", reason: .overspent, goalId: nil, need: planned, amount: planned)],
			envelopes: 1, total: planned, hiddenLeftOut: 0, skipped: [], requiresConfirm: requiresConfirm
		)
		return ToBudgetActions(
			month: month, toBudget: 31_240, state: .positive, assign: plan, fundGoals: plan,
			hold: ToBudgetHold(offered: true, block: nil, defaultAmount: 31_240, held: 0, autoHeld: 0, canReset: false, requiresConfirm: requiresConfirm)
		)
	}

	/// Set by Assign to underfunded: Dining's overspending covered.
	@Guarded var diningCovered = false
	/// The Budget screen's reads in order: "range" or "month".
	@Guarded var reads: [String] = []

	/// Holds each goals read with what it read, until `releaseOldestGoals`, as a slow load would.
	@Guarded var holdsGoals = false
	@Guarded private var heldGoals: [CheckedContinuation<Void, Never>] = []
	var heldGoalReads: Int { heldGoals.count }

	func goals(today: String) async throws -> GoalList {
		let read = GoalList(goals: goals, oldScaleNotice: nil)
		if holdsGoals {
			await withCheckedContinuation { heldGoals.append($0) }
		}
		return read
	}

	func releaseOldestGoals() {
		heldGoals.removeFirst().resume()
	}

	@Guarded var listedTags: [ListedTag] = []
	/// Holds each tag list with what it read, until `releaseTags(at:)`.
	@Guarded var holdsTags = false
	@Guarded private var heldTags: [CheckedContinuation<Void, Never>] = []
	var heldTagReads: Int { heldTags.count }

	func tagList(search: String, withHidden: Bool) async throws -> TagList {
		let read = TagList(tags: listedTags, unfiltered: UInt64(listedTags.count))
		if holdsTags {
			await withCheckedContinuation { heldTags.append($0) }
		}
		return read
	}

	func releaseTags(at index: Int) {
		heldTags.remove(at: index).resume()
	}

	/// Each envelope's own, where a test gives it one.
	@Guarded var histories: [String: CategoryHistory] = [:]
	func categoryHistory(_ categoryID: String) async throws -> CategoryHistory {
		histories[categoryID] ?? history
	}

	@Guarded var belowZero: MonthAmount?
	@Guarded var laterBudget: [MonthAmount] = []
	private func split(_ balance: Int64, _ rows: [SplitDraft]) -> SplitPreview {
		let typed = rows.dropFirst().map { $0.amount ?? 0 }
		let rest = abs(balance) - typed.reduce(0, +)
		let amounts = rows.isEmpty ? [] : [max(rest, 0)] + typed
		return SplitPreview(balance: balance, unassigned: rows.isEmpty ? 0 : min(rest, 0), rows: amounts.map { SplitRowPreview(amount: $0, change: nil) }, ready: rows.allSatisfy { $0.place != nil } && amounts.allSatisfy { $0 > 0 })
	}
	func closePreview(_ categoryID: String, rows: [SplitDraft], moveLaterTo: BudgetPlace?, today: String) async throws -> ClosePreview {
		ClosePreview(split: split(categoryID == "groceries" ? 9_338 : 0, rows), laterBudget: laterBudget, laterTotal: 5_000, laterDefault: BudgetPlace(categoryId: nil), belowZero: belowZero, schedules: [], rules: [], holdsNothing: false)
	}
	func coverPreview(_ categoryID: String, month: Month, rows: [SplitDraft], today: String) async throws -> CoverPreview {
		CoverPreview(split: split(-3_475, rows), laterShortfall: nil)
	}

	func overview() async throws -> BudgetOverview {
		BudgetOverview(name: "Household", document: URL(filePath: "/tmp/budget"), readOnly: nil, accountGroups: [])
	}

	@Guarded var undos = 0
	func undo() async throws { undos += 1 }
	func redo() async throws {}
	func maintain() async throws {}
	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}

	@Guarded var performGate: (@Sendable () async -> Void)?

	func perform(_ command: Command) async throws {
		await performGate?()
		commands.append(command)
		if case .assignToUnderfunded = command { diningCovered = true }
	}

	func refreshBudgetRange(today: String) async throws {
		reads.append("range")
	}

	func budgetMonth(_ month: Month, today: String) async throws -> BudgetMonth {
		reads.append("month")
		if month == slowMonth {
			try await Task.sleep(for: .milliseconds(300))
		}
		return sheet(month)
	}

	static let firstMonth = Month(year: 2026, month: 1)

	/// The core's window, inside January to `echoesThrough`, when echoing; November alone otherwise.
	func budgetMonths(from first: Month, count: Int, today: String) async throws -> [BudgetMonth] {
		reads.append("month")
		guard echoesMonth else {
			if Self.month == slowMonth { try await Task.sleep(for: .milliseconds(300)) }
			return [sheet(Self.month)]
		}
		let last = echoesThrough
		let count = min(max(count, 1), Self.firstMonth.months(through: last) + 1)
		let start = min(max(first, Self.firstMonth), last.adding(months: -(count - 1)))
		let months = (0..<count).map { start.adding(months: $0) }
		if let slowMonth, months.contains(slowMonth) {
			try await Task.sleep(for: .milliseconds(300))
		}
		return months.map(sheet)
	}

	private func sheet(_ month: Month) -> BudgetMonth {
		let row = { (id: String, budgeted: Int64, spent: Int64, available: Int64, tone: VeritasCore.MoneyTone) in
			EnvelopeRow(id: id, name: id.capitalized, hidden: false, budgeted: budgeted, spent: spent, available: available, carryover: false, tone: tone, fill: 0.5, note: nil)
		}
		let cover: Int64 = diningCovered ? 3_475 : 0
		return BudgetMonth(
			month: echoesMonth ? month : Self.month, firstMonth: Self.firstMonth, lastMonth: Self.month,
			toBudget: 31_240 - cover, toBudgetTone: .income, income: 400_000, fromLastMonth: 0, overspentLastMonth: 0, budgeted: 0, forNextMonth: 0, spent: 0, available: 0,
			groups: [
				EnvelopeGroup(id: "everyday", name: "Everyday", isIncome: false, hidden: false, budgeted: 0, spent: 0, available: 0, envelopes: [
					row("groceries", 41_200, -31_862, 9_338, .available),
					row("dining", 18_000 + cover, -21_475, -3_475 + cover, diningCovered ? .neutral : .overspent)
				]),
				EnvelopeGroup(id: "housing", name: "Housing", isIncome: false, hidden: false, budgeted: 0, spent: 0, available: 0, envelopes: [
					EnvelopeRow(id: "rent", name: "Rent", hidden: hideRent, budgeted: 165_000, spent: -165_000, available: 0, carryover: false, tone: .neutral, fill: 0, note: nil)
				]),
				EnvelopeGroup(id: "income", name: "Income", isIncome: true, hidden: false, budgeted: 0, spent: 0, available: 0, envelopes: [
					row("salary", 0, 400_000, 0, .income)
				])
			],
			oldScaleNotice: nil
		)
	}
}

final class BudgetFakeLibrary: BudgetLibrary, @unchecked Sendable {
	let session: BudgetFakeSession

	init(session: BudgetFakeSession) {
		self.session = session
	}

	func newBudgetDirectory() -> URL { URL(filePath: "/tmp/budgets/new") }
	func open(document: URL) async throws -> any BudgetSession { session }
	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession { session }
	func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
}
