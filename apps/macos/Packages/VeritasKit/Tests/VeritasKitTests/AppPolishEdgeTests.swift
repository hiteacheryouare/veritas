import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Week start, fiscal year and the sidebar's stored layout at their edges,
/// with every setting passed in rather than read from the shared store.
struct AppPolishEdgeTests {
	private static var utc: Calendar {
		var calendar = Calendar(identifier: .gregorian)
		calendar.locale = Locale(identifier: "en_US")
		calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
		return calendar
	}

	/// What the core hands over: the month's days padded out to whole Sunday weeks.
	private static func coreMonth(year: Int, month: Int) -> CalendarCardMonth {
		let calendar = utc
		let first = calendar.date(from: DateComponents(year: year, month: month, day: 1))!
		let count = calendar.range(of: .day, in: .month, for: first)!.count
		let lead = calendar.component(.weekday, from: first) - 1
		let start = calendar.date(byAdding: .day, value: -lead, to: first)!
		let cells = Int((Double(lead + count) / 7).rounded(.up)) * 7
		let days = (0..<cells).map { offset -> CalendarDayCell in
			let date = calendar.date(byAdding: .day, value: offset, to: start)!
			let parts = calendar.dateComponents([.year, .month, .day], from: date)
			let text = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
			return CalendarDayCell(date: text, income: 100, expense: 100, incomeSize: 10, expenseSize: 10)
		}
		return CalendarCardMonth(
			start: String(format: "%04d-%02d-01", year, month), end: String(format: "%04d-%02d-%02d", year, month, count),
			days: days, totalIncome: 0, totalExpense: 0
		)
	}

	@Test(arguments: [1, 2, 7])
	func everyDayOfEveryMonthSitsUnderItsOwnWeekdayWhateverDayTheWeekStarts(firstWeekday: Int) {
		let calendar = Self.utc
		let initials = calendar.veryShortStandaloneWeekdaySymbols
		for year in 2024...2028 {
			for month in 1...12 {
				let grid = CalendarCardGrid(month: Self.coreMonth(year: year, month: month), format: MoneyFormat(), calendar: calendar, firstWeekday: firstWeekday)
				let label = "\(year)-\(month) starting on weekday \(firstWeekday)"
				#expect(grid.weekdays.first == initials[firstWeekday - 1], "\(label)")
				#expect(grid.cells.count % 7 == 0, "\(label)")
				let inMonth = grid.cells.filter(\.isInMonth)
				let length = calendar.range(of: .day, in: .month, for: calendar.date(from: DateComponents(year: year, month: month, day: 1))!)!.count
				#expect(inMonth.map(\.day) == Array(1...length), "every day once, in order: \(label)")
				#expect(grid.cells.prefix(7).contains(where: \.isInMonth) && grid.cells.suffix(7).contains(where: \.isInMonth), "no blank week at either end: \(label)")
				#expect(grid.cells.filter { !$0.isInMonth }.allSatisfy { !$0.hasIncome && !$0.hasExpense }, "\(label)")
				for (index, cell) in grid.cells.enumerated() where cell.isInMonth {
					let date = calendar.date(from: DateComponents(year: year, month: month, day: cell.day))!
					let weekday = calendar.component(.weekday, from: date)
					#expect((weekday - firstWeekday + 7) % 7 == index % 7, "\(year)-\(month)-\(cell.day) under the right column: \(label)")
				}
			}
		}
	}

	@Test func aMonthThatFillsWholeWeeksHasNoBlankRow() {
		let february = Self.coreMonth(year: 2026, month: 2)
		#expect(CalendarCardGrid(month: february, format: MoneyFormat(), calendar: Self.utc, firstWeekday: 1).rows == 4, "Sunday the 1st, 28 days")
		let monday = Self.coreMonth(year: 2027, month: 2)
		#expect(CalendarCardGrid(month: monday, format: MoneyFormat(), calendar: Self.utc, firstWeekday: 2).rows == 4, "February 2027 starts on a Monday")
		let saturday = Self.coreMonth(year: 2025, month: 2)
		#expect(CalendarCardGrid(month: saturday, format: MoneyFormat(), calendar: Self.utc, firstWeekday: 7).rows == 4, "February 2025 starts on a Saturday")
	}

	@Test(arguments: 1...12)
	func everyFiscalStartGivesWholeYearsAndQuartersThatHoldTheMonth(start: Int) {
		var previousYear: ReportPeriod?
		for offset in 0..<36 {
			let month = Month(year: 2025, month: 1).adding(months: offset)
			let year = SankeySpan.year.period(containing: month, current: ReportPeriod(first: month, last: month), fiscalStart: start)
			#expect(year.first.month == UInt32(start), "\(month) start \(start)")
			#expect(year.length == 12)
			#expect(year.first <= month && month <= year.last)
			#expect(MonthSpan.year.period(endingIn: month, current: year, fiscalStart: start) == year, "Net Profit's Year is the same fiscal year")

			let quarter = SankeySpan.quarter.period(containing: month, current: year, fiscalStart: start)
			#expect(quarter.length == 3)
			#expect(quarter.first <= month && month <= quarter.last, "\(month) start \(start)")
			#expect(year.first.months(through: quarter.first) % 3 == 0, "quarters count from the start month")
			#expect(year.first <= quarter.first && quarter.last <= year.last, "a quarter never straddles two fiscal years")

			let number = year.first.months(through: quarter.first) / 3 + 1
			let name = start == 1 ? "\(year.last.year)" : "FY \(year.last.year)"
			#expect(SankeySpan.quarter.title(of: quarter, fiscalStart: start) == "Q\(number) \(name)")
			#expect(SankeySpan.year.title(of: year, fiscalStart: start) == name, "named for the year it ends in")
			#expect(year.shifted(by: 12) == SankeySpan.year.period(containing: month.adding(months: 12), current: year, fiscalStart: start), "a step forward is the next fiscal year")

			if let previousYear, previousYear != year {
				#expect(previousYear.last.adding(months: 1) == year.first, "fiscal years follow on with no gap")
			}
			previousYear = year
		}
	}

	@Test func storedTextMissingTheStartScreenFallsBackToBudget() {
		#expect(SidebarLayout(order: "", hidden: "", startScreen: "").startScreen == .budget)
		#expect(SidebarLayout(order: "", hidden: "", startScreen: "netProfit").startScreen == .budget, "a page that isn't a section isn't offered")
	}

	/// The sidebar promises it never goes empty, and `setHidden` keeps that.
	/// The stored text is read without the same check.
	@Test func storedTextHidingEverySectionStillLeavesOneInTheSidebar() {
		let all = Screen.sections.map(\.rawValue).joined(separator: ",")
		let layout = SidebarLayout(order: "", hidden: all, startScreen: "")
		#expect(layout.visible == [Screen.sections[0]], "the first section in order stays")
	}
}

/// The "Import from…" screen's routes with no budget open, against the real core.
@MainActor
struct ImportFromScreenTests {
	private static func csv(_ name: String) throws -> Data {
		let url = URL(filePath: #filePath)
			.deletingLastPathComponent()
			.appending(path: "../../../../../../fixtures/synthetic/providers/csv/\(name)")
			.standardizedFileURL
		return try Data(contentsOf: url)
	}

	private func withEmptyWindow(offersBankFile: Bool = true, _ body: (WorkspaceModel) async throws -> Void) async throws {
		let scratch = URL.temporaryDirectory.appending(path: "veritas-import-from-\(UUID().uuidString)", directoryHint: .isDirectory)
		let (library, panels) = RealBudget.library(in: scratch)
		let workspace = WorkspaceModel(library: library, format: MoneyFormat(), offersBankFile: offersBankFile, panels: panels)
		defer { try? FileManager.default.removeItem(at: scratch) }
		#expect(workspace.phase == .empty)
		do {
			try await body(workspace)
		} catch {
			await workspace.closeBudget()
			throw error
		}
		await workspace.closeBudget()
	}

	private func waitFor(_ condition: () -> Bool) async -> Bool {
		for _ in 0..<3_000 {
			if condition() { return true }
			try? await Task.sleep(for: .milliseconds(10))
		}
		return condition()
	}

	/// Cancelling the review before anything is written leaves no empty budget behind.
	@Test func cancellingTheCsvReviewThrowsAwayTheBudgetItMade() async throws {
		try await withEmptyWindow { workspace in
			workspace.reviewAppCsv(try Self.csv("monarch.csv"), named: "Monarch export.csv")
			#expect(await waitFor { workspace.csvImport != nil }, "the CSV review opens: \(String(describing: workspace.alert))")
			let document = try #require(workspace.overview?.document)
			workspace.csvImport = nil
			workspace.csvSheetDismissed()
			#expect(await waitFor { workspace.phase == .empty }, "back on Import from…")
			#expect(await waitFor { !FileManager.default.fileExists(atPath: document.path) }, "the empty budget went to the Trash: \(String(describing: workspace.alert))")
		}
	}

	/// Another app's CSV with nothing open: a new budget named after the file,
	/// then the CSV import, which makes the file's accounts in it.
	@Test func anotherAppsCsvStartsABudgetNamedAfterTheFileAndImportsItsAccounts() async throws {
		try await withEmptyWindow { workspace in
			#expect(workspace.canStartBudgetFromAppCsv)
			workspace.reviewAppCsv(try Self.csv("monarch.csv"), named: "Monarch export.csv")
			#expect(await waitFor { workspace.csvImport != nil }, "the CSV review opens: \(String(describing: workspace.alert))")
			#expect(workspace.phase == .open)
			#expect(workspace.overview?.name == "Monarch export")
			#expect(workspace.overview?.accountGroups.flatMap(\.accounts).isEmpty == true, "the budget starts with no accounts of its own")

			let model = try #require(workspace.csvImport)
			await model.load()
			#expect(model.mapper?.ready == true, "Monarch's columns are recognised: \(String(describing: model.mapper?.problems))")
			await model.continueFromMapper()
			#expect(model.step == .accounts)
			let preview = try #require(model.preview)
			#expect(!preview.accounts.isEmpty)
			for index in preview.accounts.indices {
				model.setAccount(index, pick: .create)
				model.setAccountKind(index, .checking)
			}
			await model.settle()
			#expect(model.accountsReady)
			model.next()
			if model.step == .categories {
				model.createRemainingInImportedGroup()
				await model.settle()
				#expect(model.categoriesReady)
				model.next()
			}
			#expect(model.step == .review, "\(String(describing: model.problem))")
			#expect(await model.apply(), "\(String(describing: model.problem))")
			await workspace.refresh()
			let accounts = workspace.overview?.accountGroups.flatMap(\.accounts).map(\.name) ?? []
			#expect(accounts.count == preview.accounts.count, "the file's accounts, made in the new budget: \(accounts)")
			#expect(workspace.alert == nil, "\(String(describing: workspace.alert))")
		}
	}

	@Test func aBankFileStartsTheConversationAfterTheSourceQuestionWithTheFileStepAhead() async throws {
		try await withEmptyWindow { workspace in
			#expect(workspace.offersBankFileImport)
			workspace.startNewBudget(from: .bankFile)
			let flow = try #require(workspace.onboarding)
			#expect(flow.source == .bankFile)
			#expect(flow.step == .experience, "the screen already asked where the budget comes from")
			#expect(flow.path.contains(.bankFile), "the conversation ends by reading the file")
			#expect(flow.canGoBack)
			await flow.goBack()
			#expect(flow.step == .source, "Back still reaches the source question")
		}
	}

	@Test func aBankFileIsntOfferedWhereTheAppCantImportOne() async throws {
		try await withEmptyWindow(offersBankFile: false) { workspace in
			#expect(!workspace.offersBankFileImport)
			workspace.startNewBudget(from: .bankFile)
			#expect(workspace.onboarding?.step == .hello, "a source the flow doesn't offer leaves the first question to ask")
		}
	}

	@Test func ynabAndAVeritasBudgetOpenTheirOwnPickers() async throws {
		try await withEmptyWindow { workspace in
			#expect(workspace.canImportYnab, "YNAB's files can come in with nothing open")
			workspace.showOpenPicker()
			#expect(workspace.isOpenPickerShown)
		}
	}
}
