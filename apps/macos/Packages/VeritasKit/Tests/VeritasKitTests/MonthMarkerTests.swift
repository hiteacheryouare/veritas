import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

@MainActor
struct MonthMarkerTests {
	private let calendar = Calendar(identifier: .gregorian)
	private let now = DateComponents(calendar: Calendar(identifier: .gregorian), year: 2026, month: 12, day: 6, hour: 12).date!

	@Test func onlyTheCalendarMonthIsCurrent() {
		#expect(MonthMarker.isCurrent(Month(year: 2026, month: 12), now: now, calendar: calendar))
		#expect(!MonthMarker.isCurrent(Month(year: 2026, month: 11), now: now, calendar: calendar))
		#expect(!MonthMarker.isCurrent(Month(year: 2025, month: 12), now: now, calendar: calendar), "same month, another year")
	}

	@Test func theCurrentMonthIsNamedForVoiceOverAndMenus() {
		#expect(MonthMarker.spoken("December 2026", isCurrent: true) == "December 2026, this month")
		#expect(MonthMarker.choice("December 2026", isCurrent: true) == "December 2026 (this month)")
	}

	@Test func otherMonthsKeepTheirName() {
		#expect(MonthMarker.spoken("November 2026", isCurrent: false) == "November 2026")
		#expect(MonthMarker.choice("November 2026", isCurrent: false) == "November 2026")
	}

	@Test func theBudgetKnowsWhenItIsAwayFromThisMonth() async {
		let workspace = WorkspaceModel(library: BudgetFakeLibrary(session: BudgetFakeSession()), format: MoneyFormat())
		let screen = BudgetScreenModel(workspace: workspace, month: Month(year: 2026, month: 11))
		#expect(screen.isAwayFromThisMonth(now: now, calendar: calendar))
		let december = BudgetScreenModel(workspace: workspace, month: Month(year: 2026, month: 12))
		#expect(!december.isAwayFromThisMonth(now: now, calendar: calendar))
	}

	@Test func goingToThisMonthLoadsIt() async {
		let session = BudgetFakeSession()
		session.echoesMonth = true
		session.echoesThrough = BudgetScreenModel.currentMonth().adding(months: 12)
		let workspace = WorkspaceModel(library: BudgetFakeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let screen = BudgetScreenModel(workspace: workspace, month: Month(year: 2026, month: 1))
		await screen.goToThisMonth()
		#expect(screen.month == BudgetScreenModel.currentMonth())
	}
}
