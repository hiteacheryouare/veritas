import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// design/layouts.md, multi-month budget: how many months fit, which ones
/// are on screen, and where the focus and the edits go.
struct BudgetMonthCountTests {
	/// The layout's envelope column and narrowest month column.
	let name = 220.0
	let month = 252.0

	@Test func monthsFitBesideTheEnvelopeNames() {
		#expect(BudgetMonthCount.fitting(width: 0, nameColumn: name, monthColumn: month) == 1)
		#expect(BudgetMonthCount.fitting(width: 723, nameColumn: name, monthColumn: month) == 1)
		#expect(BudgetMonthCount.fitting(width: 724, nameColumn: name, monthColumn: month) == 2)
		#expect(BudgetMonthCount.fitting(width: 980, nameColumn: name, monthColumn: month) == 3, "a 1280 window's page, inside its gutters")
		#expect(BudgetMonthCount.fitting(width: 1380, nameColumn: name, monthColumn: month) == 4, "a 1680 window's page")
		#expect(BudgetMonthCount.fitting(width: 1732, nameColumn: name, monthColumn: month) == 6, "a 2032 window's page")
		#expect(BudgetMonthCount.fitting(width: 5000, nameColumn: name, monthColumn: month) == 6)
	}

	@Test func autoFillsWhatFitsAndAChosenCountStaysFixedWhereItFits() {
		#expect(BudgetMonthCount.shown(fitting: 1, chosen: nil) == 1)
		#expect(BudgetMonthCount.shown(fitting: 2, chosen: nil) == 2)
		#expect(BudgetMonthCount.shown(fitting: 6, chosen: nil) == 6)
		#expect(BudgetMonthCount.shown(fitting: 6, chosen: 3) == 3, "a chosen count doesn't grow with the window")
		#expect(BudgetMonthCount.shown(fitting: 6, chosen: 5) == 5)
		#expect(BudgetMonthCount.shown(fitting: 6, chosen: 1) == 1, "one month stays one on a wide window")
		#expect(BudgetMonthCount.shown(fitting: 2, chosen: 4) == 2, "never more than fit")
	}

	@Test func theFocusedMonthSitsInTheMiddleOrJustLeftOfIt() {
		#expect((1...6).map(BudgetMonthCount.focusIndex) == [0, 0, 1, 1, 2, 2])
	}

	@Test func oneMonthUntilSomeonePicksAndAutoIsRemembered() {
		let defaults = InMemoryDefaults()
		#expect(BudgetMonthCount.chosen(defaults: defaults) == 1)
		BudgetMonthCount.choose(4, defaults: defaults)
		#expect(BudgetMonthCount.chosen(defaults: defaults) == 4)
		BudgetMonthCount.choose(9, defaults: defaults)
		#expect(BudgetMonthCount.chosen(defaults: defaults) == 6)
		BudgetMonthCount.choose(nil, defaults: defaults)
		#expect(BudgetMonthCount.chosen(defaults: defaults) == nil)
	}
}

@MainActor
struct BudgetMonthsTests {
	let session = BudgetFakeSession()
	let preferences = InMemoryDefaults()
	static let august = Month(year: 2026, month: 8)
	static let september = Month(year: 2026, month: 9)
	static let october = Month(year: 2026, month: 10)
	static let november = BudgetFakeSession.month

	init() {
		session.echoesMonth = true
		BudgetMonthCount.choose(nil, defaults: preferences)
	}

	private func workspace() async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: BudgetFakeLibrary(session: session), format: MoneyFormat(), preferences: preferences)
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		return workspace
	}

	private func screen(on month: Month, fitting: Int) async -> BudgetScreenModel {
		let screen = BudgetScreenModel(workspace: await workspace(), month: month)
		await screen.fit(fitting)
		await screen.open()
		return screen
	}

	@Test func autoShowsWhatFitsInOneReadWithTheFocusInTheMiddle() async {
		let screen = await screen(on: Self.october, fitting: 3)
		#expect(screen.monthCount == 3)
		#expect(screen.months == [Self.september, Self.october, Self.november])
		#expect(screen.month == Self.october)
		#expect(screen.sheet?.month == Self.october)
		#expect(session.reads == ["range", "month"], "one read for every month on screen")
	}

	@Test func theWindowStopsAtTheLastMonthTheBudgetHas() async {
		let screen = await screen(on: Self.november, fitting: 3)
		#expect(screen.months == [Self.september, Self.october, Self.november])
		#expect(screen.month == Self.november)
		#expect(!screen.canGoForward)
		#expect(screen.canGoBack)
	}

	@Test func steppingMovesEveryMonthAndTheFocusWithThem() async {
		let screen = await screen(on: Self.october, fitting: 3)
		await screen.previousMonth()
		#expect(screen.months == [Self.august, Self.september, Self.october])
		#expect(screen.month == Self.september)
		#expect(screen.canGoForward)
		await screen.nextMonth()
		#expect(screen.months == [Self.september, Self.october, Self.november])
		#expect(screen.month == Self.october)
	}

	@Test func arrowsMoveTheFocusAcrossMonthsAndStepPastTheEdge() async {
		let screen = await screen(on: Self.october, fitting: 3)
		await screen.moveFocus(by: 1)
		#expect(screen.month == Self.november)
		#expect(screen.months == [Self.september, Self.october, Self.november], "inside the window the months stay put")
		await screen.moveFocus(by: 1)
		#expect(screen.month == Self.november, "November is the budget's last month")
		await screen.moveFocus(by: -1)
		await screen.moveFocus(by: -1)
		#expect(screen.month == Self.september)
		await screen.moveFocus(by: -1)
		#expect(screen.month == Self.august)
		#expect(screen.months == [Self.august, Self.september, Self.october])
	}

	@Test func editingAnotherMonthFocusesItAndWritesThere() async {
		let screen = await screen(on: Self.october, fitting: 3)
		screen.beginEditing("groceries", in: Self.september)
		#expect(screen.month == Self.september)
		#expect(screen.editingMonth == Self.september)
		screen.editing?.type("500")
		await screen.commitEditing(thenMove: 1)
		#expect(session.commands == [.setBudget(month: Self.september, categoryId: "groceries", amount: 50_000)])
		#expect(screen.editingID == "dining")
		#expect(screen.editingMonth == Self.september, "Return moves down the same month")
	}

	@Test func rollingOverInAColumnThatIsntFocusedWritesThatColumnsMonth() async {
		let screen = await screen(on: Self.october, fitting: 3)
		await screen.setCarryover("groceries", true, in: Self.september)
		#expect(session.commands == [.setCarryover(month: Self.september, categoryId: "groceries", carryover: true)])
		#expect(screen.month == Self.october, "the menu leaves the focus where it was")
	}

	@Test func aWidthThatArrivesDuringTheFirstReadIsReadAgain() async {
		let workspace = await workspace()
		let screen = BudgetScreenModel(workspace: workspace, month: Self.november)
		session.slowMonth = Self.november
		let opening = Task { await screen.open() }
		await eventually(every: .milliseconds(1)) { session.reads.contains("month") }
		#expect(screen.setFittingMonthCount(3), "the first read asked for one month")
		await screen.load()
		await opening.value
		#expect(screen.months == [Self.september, Self.october, Self.november])
		#expect(workspace.fittingMonthCount == 3, "View › Months offers what the page fits")
	}

	@Test func aClickInAnotherColumnDuringAReadKeepsItsFocus() async {
		let screen = await screen(on: Self.october, fitting: 3)
		#expect(screen.months == [Self.september, Self.october, Self.november])
		session.holdsGoals = true
		let reload = Task { await screen.load() }
		while session.heldGoalReads < 1 { await Task.yield() }
		screen.focus(Self.september)
		session.releaseOldestGoals()
		await reload.value
		#expect(screen.month == Self.september, "the read that lands doesn't put the focus back")
	}

	@Test func steppingPastTheEdgeColumnKeepsTheFocusOnScreenUntilTheMonthsLand() async {
		let screen = await screen(on: Self.october, fitting: 3)
		screen.focus(Self.september)
		session.slowMonth = Self.august
		let reads = session.reads.count
		let move = Task { await screen.previousMonth() }
		await eventually(every: .milliseconds(1)) { session.reads.count > reads }
		#expect(screen.months == [Self.september, Self.october, Self.november], "the read hasn't landed yet")
		#expect(screen.months.contains(screen.month), "the focus stays on a month that's on screen")
		await move.value
		#expect(screen.months == [Self.august, Self.september, Self.october])
		#expect(screen.month == Self.august)
	}

	@Test func eachMonthsFiguresAreItsOwn() async throws {
		let screen = await screen(on: Self.october, fitting: 3)
		for month in screen.months {
			let row = try #require(screen.envelope("groceries", in: month))
			#expect(row == screen.sheets.first { $0.month == month }?.groups[0].envelopes[0])
			#expect(screen.group("everyday", in: month)?.name == "Everyday")
		}
		#expect(screen.envelope("groceries", in: Self.august) == nil, "August isn't on screen")
	}

	@Test func theToBudgetActionsFollowTheFocus() async {
		let screen = await screen(on: Self.october, fitting: 3)
		#expect(screen.toBudgetActions?.month == Self.october)
		screen.focus(Self.september)
		#expect(screen.toBudgetActions == nil, "October's actions never stand in for September's")
		#expect(!screen.toBudgetActionsFailed)
		await screen.readFocusedActions()
		#expect(screen.toBudgetActions?.month == Self.september)
	}

	@Test func aChosenCountIsRememberedAndKeepsTheFocusInView() async {
		let screen = await screen(on: Self.october, fitting: 6)
		await screen.chooseMonthCount(5)
		#expect(screen.monthCount == 5)
		#expect(screen.months.count == 5)
		#expect(screen.months.contains(Self.october))
		#expect(screen.month == Self.october)
		let again = BudgetScreenModel(workspace: await workspace(), month: Self.october)
		await again.fit(6)
		#expect(again.monthCount == 5, "the choice outlives the window")
		await screen.fit(2)
		#expect(screen.monthCount == 2, "a narrower window shows what fits")
		#expect(screen.months.contains(Self.october))
		await screen.chooseMonthCount(nil)
		await screen.fit(4)
		#expect(screen.monthCount == 4, "Auto fills what fits")
	}

	@Test func todayHidesWhileThisMonthIsAnyColumn() async throws {
		let screen = await screen(on: Self.october, fitting: 3)
		let calendar = Calendar(identifier: .gregorian)
		let inSeptember = try #require(calendar.date(from: DateComponents(year: 2026, month: 9, day: 15)))
		let inJune = try #require(calendar.date(from: DateComponents(year: 2026, month: 6, day: 15)))
		#expect(!screen.isAwayFromThisMonth(now: inSeptember, calendar: calendar))
		#expect(screen.isAwayFromThisMonth(now: inJune, calendar: calendar))
	}

	@Test func oneMonthBehavesAsItAlwaysHas() async {
		let screen = await screen(on: Self.october, fitting: 1)
		#expect(screen.months == [Self.october])
		await screen.nextMonth()
		#expect(screen.months == [Self.november])
		#expect(screen.month == Self.november)
	}
}
