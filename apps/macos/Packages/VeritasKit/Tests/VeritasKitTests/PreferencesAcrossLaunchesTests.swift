import Foundation
import VeritasCore
import XCTest
@testable import VeritasKit

/// Settings that change what a real budget shows, through the real core and
/// the app's own preference store.
///
/// XCTest, not Swift Testing, on purpose: `AppPreferences.store` is one
/// process-wide store that every model reads, and these journeys hold a
/// setting across awaits. `swift test` runs XCTest cases in their own process,
/// one after another, so no parallel Swift Testing suite reads a setting
/// changed here or writes into the store meanwhile.
final class PreferencesAcrossLaunchesTests: XCTestCase {
	private typealias F = AllFeatures

	// MARK: Sidebar, Start on

	/// Settings › Sidebar offers Insights as a start screen, but Insights is a
	/// section with no page of its own: the window draws a blank placeholder
	/// for `.screen(.insights)`. Switching budgets lands on the start screen.
	///
	/// Product bug, left failing: closing a budget sets `destination = .start`
	/// directly, and `Destination.start` returns `.screen(.insights)`, which
	/// skips the redirect to Forecast that `go(to:)` does.
	@MainActor
	func testSwitchingBudgetsWithInsightsAsTheStartScreenOpensForecast() async throws {
		try await withPreferences([SidebarLayout.startScreenKey: "insights"]) { budget in
			budget.workspace.go(to: .screen(.bills))
			await budget.workspace.closeBudget()
			await budget.workspace.reopen(document: budget.document)
			XCTAssertEqual(budget.workspace.phase, .open)
			XCTAssertEqual(
				budget.workspace.destination, .screen(.forecast),
				"Insights opens its first page, as clicking it in the sidebar does; .screen(.insights) only draws a placeholder"
			)
		}
	}

	@MainActor
	func testTheNextBudgetOpensOnTheChosenStartScreenEvenWhenItsSectionIsHidden() async throws {
		try await withPreferences([SidebarLayout.startScreenKey: "accounts", SidebarLayout.hiddenKey: "accounts"]) { budget in
			budget.workspace.go(to: .screen(.reports))
			await budget.workspace.closeBudget()
			XCTAssertEqual(budget.workspace.destination, .screen(.accounts), "a hidden section stays reachable, so it can still be where a budget opens")
			await budget.workspace.reopen(document: budget.document)
			XCTAssertEqual(budget.workspace.destination, .screen(.accounts))
			XCTAssertTrue(
				budget.workspace.paletteIndex.results(for: "Accounts").contains { $0.target == .go(.screen(.accounts)) },
				"Go to Anything still offers the hidden section"
			)
		}
	}

	// MARK: Budget screen

	@MainActor
	func testTheBudgetScreenReopensOnTheMonthLastViewedAfterARelaunch() async throws {
		try await withPreferences([BudgetPreferences.defaultMonthKey: "lastViewed"]) { budget in
			let viewed = BudgetScreenModel(workspace: budget.workspace, month: F.september)
			await viewed.open()
			XCTAssertEqual(viewed.month, F.september)
			await viewed.nextMonth()
			XCTAssertEqual(viewed.month, F.october, "stepping a month is viewing it")
			let document = try XCTUnwrap(budget.workspace.overview?.document)
			await budget.workspace.closeBudget()

			let relaunched = WorkspaceModel(library: budget.library, format: MoneyFormat(), panels: budget.panels)
			await relaunched.reopen(document: document)
			XCTAssertEqual(relaunched.phase, .open)
			let screen = BudgetScreenModel(workspace: relaunched)
			XCTAssertEqual(screen.month, F.october, "the screen starts on the month viewed last")
			await screen.open()
			XCTAssertEqual(screen.month, F.october)
			XCTAssertEqual(screen.sheet?.month, F.october, "and the core's sheet is that month's")
			XCTAssertNil(relaunched.alert)
			await relaunched.closeBudget()
		}
	}

	/// The last viewed month is app-wide, so a budget can be asked to open on
	/// a month outside its own range. The core clamps it, and no alert shows.
	@MainActor
	func testAMonthLastViewedInAnotherBudgetOutsideThisOnesRangeIsClamped() async throws {
		try await withPreferences([BudgetPreferences.defaultMonthKey: "lastViewed", BudgetPreferences.lastViewedMonthKey: "2045-03"]) { budget in
			let later = BudgetScreenModel(workspace: budget.workspace)
			XCTAssertEqual(later.month, Month(year: 2045, month: 3))
			await later.open()
			let last = try XCTUnwrap(later.sheet?.lastMonth)
			XCTAssertEqual(later.month, last, "a month after the range opens on its last month")
			XCTAssertNil(budget.workspace.alert, "\(String(describing: budget.workspace.alert))")

			AppPreferences.store.set("1999-01", forKey: BudgetPreferences.lastViewedMonthKey)
			let earlier = BudgetScreenModel(workspace: budget.workspace)
			await earlier.open()
			let first = try XCTUnwrap(earlier.sheet?.firstMonth)
			XCTAssertEqual(earlier.month, first, "a month before the range opens on its first month")
			XCTAssertNil(budget.workspace.alert, "\(String(describing: budget.workspace.alert))")
		}
	}

	@MainActor
	func testGroupsStartCollapsedFoldsEveryGroupWhenTheBudgetOpens() async throws {
		try await withPreferences([BudgetPreferences.groupsStartCollapsedKey: true]) { budget in
			let screen = BudgetScreenModel(workspace: budget.workspace, month: F.november)
			await screen.open()
			let all = Set(screen.groups.map(\.id))
			XCTAssertFalse(all.isEmpty)
			XCTAssertTrue(budget.workspace.collapsedGroups.isSuperset(of: all), "every group the screen lists is folded")
			XCTAssertTrue(screen.envelopeIDs.isEmpty, "no envelope rows while every group is folded")
		}
	}

	/// "Groups start collapsed folds every group once, when a budget opens.
	/// Groups you then open stay open." A budget file that moves on from
	/// elsewhere (another Mac saving through a shared folder) reloads in place.
	///
	/// Product bug, left failing: the reload goes through `open`, which sets
	/// `foldsGroupsOnNextLoad` again, so the next load folds the group the
	/// person had just opened.
	@MainActor
	func testAReloadFromElsewhereKeepsTheGroupsThePersonOpened() async throws {
		try await withPreferences([BudgetPreferences.groupsStartCollapsedKey: true]) { budget in
			let screen = BudgetScreenModel(workspace: budget.workspace, month: F.november)
			await screen.open()
			XCTAssertTrue(screen.isCollapsed(F.everydayGroup))
			await screen.toggleGroup(F.everydayGroup)
			XCTAssertFalse(screen.isCollapsed(F.everydayGroup))

			await budget.workspace.reloadChangedDocument()
			XCTAssertEqual(budget.workspace.phase, .open)
			let rebuilt = BudgetScreenModel(workspace: budget.workspace, month: F.november)
			await rebuilt.open()
			XCTAssertFalse(rebuilt.isCollapsed(F.everydayGroup), "the group the person opened is still open after the reload")
			XCTAssertTrue(rebuilt.envelopeIDs.contains(F.groceries))
		}
	}

	@MainActor
	func testDenseRowsLastAcrossLaunches() async throws {
		try await withPreferences([:]) { budget in
			XCTAssertFalse(budget.workspace.isDense)
			budget.workspace.toggleDense()
			XCTAssertTrue(budget.workspace.isDense)
			let relaunched = WorkspaceModel(library: budget.library, format: MoneyFormat(), panels: budget.panels)
			XCTAssertTrue(relaunched.isDense, "⌘D on the Budget screen is the same switch as Settings, kept across launches")
			relaunched.setDense(false)
			XCTAssertFalse(WorkspaceModel(library: budget.library, format: MoneyFormat(), panels: budget.panels).isDense)
		}
	}

	// MARK: Celebrations & nudges, bill reminders

	/// The banner names unpaid, non-income bills due within the chosen days,
	/// including missed ones, read when a budget opens. all-features' own
	/// bills ended in November, so by now they are missed.
	@MainActor
	func testTheBillReminderOnOpenNamesOnlyUnpaidBillsDueWithinTheChosenDays() async throws {
		try await withPreferences([NudgePreferences.billReminderDaysKey: 3]) { budget in
			let today = WorkspaceModel.today()
			let bills = BillsModel(workspace: budget.workspace)
			await bills.load()
			let payee = try XCTUnwrap(bills.names.payees.first { $0.transferAccountId == nil }).id
			let soon = try await createBill(bills, "Phone soon", payee: payee, start: Self.day(today, plus: 2))
			let paidEarly = try await createBill(bills, "Paid early", payee: payee, start: Self.day(today, plus: 1))
			let far = try await createBill(bills, "Far away", payee: payee, start: Self.day(today, plus: 6))
			let bonus = try await createBill(bills, "Bonus pay", payee: payee, start: Self.day(today, plus: 1), isIncome: true)
			let early = try XCTUnwrap(bills.tray.first { $0.billId == paidEarly.id }, "the early bill is in the tray before it's paid")
			let paid = await bills.pay(early, magnitude: 1_000, date: today)
			XCTAssertTrue(paid, "\(String(describing: bills.actionProblem?.message))")

			let document = try XCTUnwrap(budget.workspace.overview?.document)
			await budget.workspace.closeBudget()
			await budget.workspace.reopen(document: document)
			let reminder = try XCTUnwrap(budget.workspace.billReminder, "a budget with bills due opens with the banner")
			let session = try XCTUnwrap(budget.workspace.session)
			let due = try await session.upcoming(days: 3, today: today).filter { !$0.isIncome }
			XCTAssertEqual(reminder, BillWords.reminder(due, today: today, days: 3))
			XCTAssertTrue(due.contains { $0.billId == soon.id }, "a bill two days out is within three days")
			XCTAssertTrue(due.contains { $0.status == .missed }, "missed bills still count")
			XCTAssertTrue(reminder.contains("was due"), "the oldest, a missed bill, leads: \(reminder)")
			XCTAssertFalse(due.contains { $0.billId == paidEarly.id }, "a bill paid early isn't due")
			XCTAssertFalse(due.contains { $0.billId == far.id }, "six days out is past the three chosen")
			XCTAssertFalse(due.contains { $0.billId == bonus.id }, "income isn't a bill to pay")
			XCTAssertFalse(due.contains { $0.status == .paid })

			AppPreferences.store.set(7, forKey: NudgePreferences.billReminderDaysKey)
			await budget.workspace.closeBudget()
			await budget.workspace.reopen(document: document)
			let week = try await XCTUnwrap(budget.workspace.session).upcoming(days: 7, today: today).filter { !$0.isIncome }
			XCTAssertTrue(week.contains { $0.billId == far.id })
			XCTAssertEqual(budget.workspace.billReminder, BillWords.reminder(week, today: today, days: 7), "seven days takes in the bill six days out")
		}
	}

	@MainActor
	func testTurningBillRemindersOffOpensTheBudgetWithoutTheBanner() async throws {
		try await withPreferences([NudgePreferences.billRemindersKey: false]) { budget in
			let bills = BillsModel(workspace: budget.workspace)
			await bills.load()
			let payee = try XCTUnwrap(bills.names.payees.first { $0.transferAccountId == nil }).id
			_ = try await createBill(bills, "Due tomorrow", payee: payee, start: Self.day(WorkspaceModel.today(), plus: 1))
			let document = try XCTUnwrap(budget.workspace.overview?.document)
			await budget.workspace.closeBudget()
			await budget.workspace.reopen(document: document)
			XCTAssertNil(budget.workspace.billReminder)
			AppPreferences.store.set(true, forKey: NudgePreferences.billRemindersKey)
			AppPreferences.store.set(1, forKey: NudgePreferences.billReminderDaysKey)
			await budget.workspace.closeBudget()
			await budget.workspace.reopen(document: document)
			let reopened = try XCTUnwrap(budget.workspace.session)
			let due = try await reopened.upcoming(days: 1, today: WorkspaceModel.today()).filter { !$0.isIncome }
			XCTAssertTrue(due.contains { $0.name == "Due tomorrow" })
			XCTAssertEqual(budget.workspace.billReminder, BillWords.reminder(due, today: WorkspaceModel.today(), days: 1), "on again, for one day ahead")
		}
	}

	// MARK: Dates & numbers

	/// Fiscal year from July (ST-13) on the real core: the Year and Quarter
	/// ranges, their titles, and stepping back a year.
	@MainActor
	func testAJulyFiscalYearDrivesTheStatementsAndSankeyRanges() async throws {
		try await withPreferences([DatePreferences.fiscalYearStartKey: 7]) { budget in
			let statements = StatementsModel(workspace: budget.workspace, today: "2026-11-16")
			await statements.show(.incomeStatement)
			await statements.choose(.year)
			XCTAssertEqual(statements.period, ReportPeriod(first: Month(year: 2026, month: 7), last: Month(year: 2027, month: 6)))
			XCTAssertEqual(statements.periodLabel, "FY 2027")
			XCTAssertEqual(SankeySpan.year.title, "Fiscal year")
			XCTAssertNotNil(statements.incomeStatement)
			XCTAssertFalse(statements.canGoForward, "the fiscal year holding today is the latest")
			await statements.previous()
			XCTAssertEqual(statements.period, ReportPeriod(first: Month(year: 2025, month: 7), last: Month(year: 2026, month: 6)))
			XCTAssertEqual(statements.periodLabel, "FY 2026")
			XCTAssertEqual(statements.incomeStatement?.first, "2025-07-01")
			XCTAssertEqual(statements.incomeStatement?.last, "2026-06-30")

			let sankey = SankeyModel(workspace: budget.workspace, thisMonth: F.november)
			await sankey.choose(.quarter)
			XCTAssertEqual(sankey.period, ReportPeriod(first: Month(year: 2026, month: 10), last: Month(year: 2026, month: 12)))
			XCTAssertEqual(sankey.title, "Q2 FY 2027")
			await sankey.previous()
			XCTAssertEqual(sankey.title, "Q1 FY 2027")
			await sankey.previous()
			XCTAssertEqual(sankey.title, "Q4 FY 2026")
			XCTAssertEqual(sankey.period, ReportPeriod(first: Month(year: 2026, month: 4), last: Month(year: 2026, month: 6)))
			XCTAssertNotNil(sankey.report)
		}
	}

	/// ST-13.1: changing the fiscal year while a Year or Quarter is open moves
	/// it to the one holding its first month, so the title never mislabels it.
	@MainActor
	func testChangingTheFiscalYearReSnapsTheOpenYearAndQuarter() async throws {
		try await withPreferences([:]) { budget in
			let statements = StatementsModel(workspace: budget.workspace, today: "2026-11-16")
			await statements.show(.incomeStatement)
			await statements.choose(.year)
			XCTAssertEqual(statements.periodLabel, "2026")
			let sankey = SankeyModel(workspace: budget.workspace, thisMonth: F.november)
			await sankey.choose(.quarter)
			XCTAssertEqual(sankey.title, "Q4 2026")
			let netProfit = NetProfitModel(workspace: budget.workspace, thisMonth: F.november)
			await netProfit.choose(.year)

			AppPreferences.store.set(7, forKey: DatePreferences.fiscalYearStartKey)
			await statements.fiscalYearChanged()
			await sankey.fiscalYearChanged()
			await netProfit.fiscalYearChanged()
			XCTAssertEqual(statements.period, ReportPeriod(first: Month(year: 2025, month: 7), last: Month(year: 2026, month: 6)), "January 2026 is in FY 2026")
			XCTAssertEqual(statements.periodLabel, "FY 2026")
			XCTAssertEqual(statements.incomeStatement?.first, "2025-07-01")
			XCTAssertEqual(sankey.period, ReportPeriod(first: Month(year: 2026, month: 10), last: Month(year: 2026, month: 12)))
			XCTAssertEqual(sankey.title, "Q2 FY 2027", "October to December is the second quarter of a July year")
			XCTAssertEqual(netProfit.period, ReportPeriod(first: Month(year: 2025, month: 7), last: Month(year: 2026, month: 6)))

			AppPreferences.store.set(2, forKey: DatePreferences.fiscalYearStartKey)
			await sankey.fiscalYearChanged()
			XCTAssertEqual(sankey.period, ReportPeriod(first: Month(year: 2026, month: 8), last: Month(year: 2026, month: 10)), "a February year's quarter holding October")
			XCTAssertEqual(sankey.title, "Q3 FY 2027")
		}
	}

	@MainActor
	func testTheDateFormatWritesTheRegisterAndBillDatesItsWay() async throws {
		try await withPreferences([DatePreferences.formatKey: DatePreferences.Format.dayMonthYear.rawValue]) { budget in
			let read = try await budget.workspace.quietly {
				try await $0.register(
					.account(accountId: F.checking),
					filter: RegisterFilter(search: nil, status: nil, from: "2025-11-01", to: "2026-11-30", categoryId: nil, payeeId: nil, uncategorized: false),
					sort: RegisterSort(key: .date, ascending: true), offset: 0, limit: 10_000
				)
			}
			let page = try XCTUnwrap(read)
			let lastYear = try XCTUnwrap(page.rows.first { $0.date.hasPrefix("2025-") })
			let thisYear = try XCTUnwrap(page.rows.first { $0.date.hasPrefix("2026-") })
			XCTAssertEqual(lastYear.shortDate(thisYear: 2026), Self.dayMonthYear(lastYear.date, withYear: true))
			XCTAssertEqual(thisYear.shortDate(thisYear: 2026), Self.dayMonthYear(thisYear.date, withYear: false))
			XCTAssertEqual(BillWords.day("2026-11-20", today: "2026-11-16"), "20/11")
			XCTAssertEqual(BillWords.day("2028-02-29", today: "2026-11-16"), "29/02/2028", "a far date keeps its year")
			XCTAssertEqual(ForecastWords.shortDay("2027-03-10"), "10/03/2027")
		}
	}

	func testTheDateFormatWritesReportAxesStatementsAndPdfsItsWay() throws {
		let suite = "preferences-dates-\(UUID().uuidString)"
		let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
		let saved = AppPreferences.store
		AppPreferences.store = defaults
		defer {
			AppPreferences.store = saved
			defaults.removePersistentDomain(forName: suite)
		}
		var gregorian = Calendar(identifier: .gregorian)
		gregorian.locale = Locale(identifier: "en_US")
		XCTAssertEqual(ReportPeriod.interval("2026-06-03"), DatePreferences.Format.system.text(year: 2026, month: 6, day: 3, withYear: false))

		defaults.set(DatePreferences.Format.dayMonthYear.rawValue, forKey: DatePreferences.formatKey)
		XCTAssertEqual(ReportPeriod.interval("2026-06-03"), "03/06")
		XCTAssertEqual(ReportPeriod.interval("2026-06"), "Jun", "a month has no day to order")
		XCTAssertEqual(ReportPeriod.intervals(["2025-06-03", "2026-06-03"]), ["03/06/2025", "03/06/2026"], "a repeated day names its year")
		XCTAssertEqual(CardWords.axisDay("2026-11-30"), "30/11")
		XCTAssertEqual(CardWords.agePeriod("2026-11-01", granularity: .monthly), "Nov")
		XCTAssertEqual(CardWords.agePeriod("2026-11-09", granularity: .weekly), "09/11")
		XCTAssertEqual(CardWords.day("2026-11-30"), "30/11/2026")
		XCTAssertEqual(StatementsModel.date("2026-11-30", style: .wide), "30/11/2026")
		let pharmacy = TaxDetailRow(
			transactionId: "pharmacy", parentId: nil, date: "2027-03-14", bucket: .medical, fromTag: true, amount: -3_000, counted: 3_000,
			category: nil, accountName: "Visa", payee: "Pharmacy", categoryLabels: nil, notes: "", conflicting: []
		)
		XCTAssertEqual(TaxDocument.row(pharmacy, amount: 3_000, format: MoneyFormat()).date, "14/03/2027", "the tax PDF's rows")
		XCTAssertEqual(DatePreferences.long(try XCTUnwrap(CivilDate.date("2026-11-30", calendar: gregorian)), calendar: gregorian), "30/11/2026")
		XCTAssertEqual(RegisterDates.full("2026-11-30"), "30/11/2026", "a register line")
		let days = (1...31).map { day in
			CalendarDayCell(date: String(format: "2026-03-%02d", day), income: day == 14 ? 5_000 : 0, expense: 0, incomeSize: day == 14 ? 100 : 0, expenseSize: 0)
		}
		let grid = CalendarCardGrid(
			month: CalendarCardMonth(start: "2026-03-01", end: "2026-03-31", days: days, totalIncome: 5_000, totalExpense: 0), format: MoneyFormat(), calendar: gregorian
		)
		let payday = try XCTUnwrap(grid.cells.first { $0.id == "2026-03-14" })
		XCTAssertEqual(payday.accessibilityLabel, "14/03/2026", "the calendar card's days")
		XCTAssertEqual(payday.help?.split(separator: "\n").first, "14/03")

		defaults.set(DatePreferences.Format.yearMonthDay.rawValue, forKey: DatePreferences.formatKey)
		XCTAssertEqual(ReportPeriod.interval("2026-06-03"), "2026-06-03")
		XCTAssertEqual(StatementsModel.date("2026-11-30", style: .abbreviated), "2026-11-30")
	}

	@MainActor
	func testTheWeekStartSettingLaysOutTheCalendarCard() async throws {
		try await withPreferences([DatePreferences.weekStartKey: DatePreferences.WeekStart.monday.rawValue]) { _ in
			var calendar = Calendar(identifier: .gregorian)
			calendar.locale = Locale(identifier: "en_US")
			calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
			let days = (1...31).map { CalendarDayCell(date: String(format: "2026-03-%02d", $0), income: 0, expense: 0, incomeSize: 0, expenseSize: 0) }
			let grid = CalendarCardGrid(month: CalendarCardMonth(start: "2026-03-01", end: "2026-03-31", days: days, totalIncome: 0, totalExpense: 0), format: MoneyFormat(), calendar: calendar)
			XCTAssertEqual(grid.weekdays, ["M", "T", "W", "T", "F", "S", "S"])
			XCTAssertEqual(grid.cells.firstIndex { $0.day == 1 }, 6, "Sunday, March 1 sits at the end of a Monday week")
			XCTAssertEqual(grid.rows, 6)
		}
	}

	// MARK: Helpers

	/// Imports all-features with the app's preferences in a fresh store holding
	/// `values`, runs `body`, then closes the budget and puts the store back.
	@MainActor
	private func withPreferences(_ values: [String: Any], _ body: (OpenBudget) async throws -> Void) async throws {
		let suite = "preferences-across-launches-\(UUID().uuidString)"
		let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
		for (key, value) in values { defaults.set(value, forKey: key) }
		let saved = AppPreferences.store
		AppPreferences.store = defaults
		let scratch = URL.temporaryDirectory.appending(path: "veritas-prefs-\(UUID().uuidString)", directoryHint: .isDirectory)
		let (library, panels) = RealBudget.library(in: scratch)
		let workspace = WorkspaceModel(library: library, format: MoneyFormat(), panels: panels)
		defer {
			AppPreferences.store = saved
			defaults.removePersistentDomain(forName: suite)
			try? FileManager.default.removeItem(at: scratch)
		}
		await workspace.importActualZip(RealBudget.fixture("all-features"))
		XCTAssertEqual(workspace.phase, .open, "the import opened: \(String(describing: workspace.alert))")
		let document = try XCTUnwrap(workspace.overview?.document)
		do {
			try await body(OpenBudget(workspace: workspace, library: library, panels: panels, document: document))
		} catch {
			await workspace.closeBudget()
			throw error
		}
		await workspace.closeBudget()
	}

	private struct OpenBudget {
		let workspace: WorkspaceModel
		let library: CoreBudgetLibrary
		let panels: ScratchPanels
		let document: URL
	}

	@MainActor
	private func createBill(
		_ model: BillsModel, _ name: String, payee: String, start: String, isIncome: Bool = false
	) async throws -> BillSummary {
		model.startNew(isIncome: isIncome)
		model.editing?.draft.name = name
		model.editing?.draft.payeeId = payee
		model.editing?.draft.accountId = F.checking
		model.editing?.draft.amount = .exact(amount: 1_000)
		model.editing?.firstDate = start
		let saved = await model.save()
		XCTAssertTrue(saved, "\(name): \(String(describing: model.editing?.problem))")
		return try XCTUnwrap(model.bills.first { $0.name == name }, "\(name) is listed")
	}

	private static func day(_ date: String, plus days: Int) throws -> String {
		let start = try XCTUnwrap(CivilDate.date(date))
		return CivilDate.text(try XCTUnwrap(Calendar.current.date(byAdding: .day, value: days, to: start)))
	}

	private static func dayMonthYear(_ civil: String, withYear: Bool) -> String {
		let parts = civil.split(separator: "-")
		return withYear ? "\(parts[2])/\(parts[1])/\(parts[0])" : "\(parts[2])/\(parts[1])"
	}
}
