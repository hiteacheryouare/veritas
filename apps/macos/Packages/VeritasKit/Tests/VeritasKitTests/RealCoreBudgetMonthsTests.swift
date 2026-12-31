import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// The multi-month Budget screen against the real core on
/// fixtures/synthetic/all-features: every column is the month a second window
/// reads from disk, before and after an edit in any column, and after undo.
@MainActor
struct RealCoreBudgetMonthsTests {
	typealias F = AllFeatures

	private func months(_ screen: BudgetScreenModel) -> [Month] {
		screen.sheets.map(\.month)
	}

	private func expectColumnsMatchDisk(_ screen: BudgetScreenModel, _ budget: RealBudget) async throws {
		for sheet in screen.sheets {
			#expect(try await budget.monthFromDisk(sheet.month) == sheet)
		}
	}

	@Test func anEditInTheFirstColumnCarriesIntoTheLaterOnesAndUndoPutsThemBack() async throws {
		try await RealBudget.with { budget in
			let screen = await budget.screen(F.october)
			await screen.fit(3)
			await screen.chooseMonthCount(3)
			#expect(months(screen) == [F.september, F.october, F.november])
			let before = screen.sheets
			try await expectColumnsMatchDisk(screen, budget)

			screen.beginEditing(F.groceries, in: F.september)
			let field = try #require(screen.editing)
			field.type("\(field.text)+10")
			await screen.commitEditing()

			#expect(screen.month == F.september)
			#expect(months(screen) == [F.september, F.october, F.november], "editing never moves the months")
			for (old, new) in zip(before, screen.sheets) {
				#expect(try new.row(F.groceries).available == old.row(F.groceries).available + 1_000, "\(new.month)")
				#expect(new.toBudget == old.toBudget - 1_000, "\(new.month)")
			}
			#expect(try screen.sheets[0].row(F.groceries).budgeted == before[0].row(F.groceries).budgeted + 1_000)
			#expect(try screen.sheets[1].row(F.groceries).budgeted == before[1].row(F.groceries).budgeted, "only September's cell was written")
			try await expectColumnsMatchDisk(screen, budget)

			let count = budget.workspace.changeCount
			await budget.workspace.undo()
			#expect(await budget.changeAnnounced(after: count))
			await screen.load()
			#expect(screen.sheets == before)
		}
	}

	@Test func anEditInTheLastColumnLeavesTheEarlierOnesAlone() async throws {
		try await RealBudget.with { budget in
			let screen = await budget.screen(F.october)
			await screen.fit(3)
			await screen.chooseMonthCount(3)
			let before = screen.sheets
			screen.beginEditing(F.diningOut, in: F.november)
			screen.editing?.type("123.45")
			await screen.commitEditing()
			#expect(try screen.sheets[2].row(F.diningOut).budgeted == 12_345)
			#expect(Array(screen.sheets.prefix(2)) == Array(before.prefix(2)))
			try await expectColumnsMatchDisk(screen, budget)
		}
	}

	@Test func theMonthsRollOverIntoTheNewYear() async throws {
		try await RealBudget.with { budget in
			let january = Month(year: 2027, month: 1)
			let screen = await budget.screen(F.december)
			await screen.fit(2)
			await screen.chooseMonthCount(2)
			if months(screen).last != january { await screen.nextMonth() }
			#expect(months(screen) == [F.december, january])
			try await expectColumnsMatchDisk(screen, budget)

			screen.beginEditing(F.groceries, in: january)
			screen.editing?.type("77")
			await screen.commitEditing()
			#expect(try screen.sheets[1].row(F.groceries).budgeted == 7_700)
			#expect(try await budget.monthFromDisk(january).row(F.groceries).budgeted == 7_700)

			await screen.previousMonth()
			#expect(months(screen) == [F.november, F.december])
			#expect(screen.month == F.december, "the focus moves a month with the window")
		}
	}
}
