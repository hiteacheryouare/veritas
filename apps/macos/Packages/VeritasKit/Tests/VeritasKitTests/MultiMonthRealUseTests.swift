import Foundation
import Testing
import VeritasCore
import VeritasTestSupport
@testable import VeritasKit

/// The multi-month Budget screen used the way a person uses it, on the real
/// core and fixtures/synthetic/all-features with today pinned to
/// 15 December 2026, so a window of months crosses the new year. Every column
/// is checked against what a second window reads from disk.
@MainActor
struct MultiMonthRealUseTests {
	typealias F = AllFeatures
	static let today = "2026-12-15"
	static let january = Month(year: 2027, month: 1)
	static let february = Month(year: 2027, month: 2)
	static let march = Month(year: 2027, month: 3)

	private func onDecember15(_ body: (RealBudget) async throws -> Void) async throws {
		try await AppClock.$override.withValue(AppClock(day: Self.today)) {
			try await RealBudget.with { try await body($0) }
		}
	}

	/// Auto unless the test chose a count, so the fitting decides.
	private func screen(_ budget: RealBudget, on month: Month, fitting: Int, count: Int? = nil) async -> BudgetScreenModel {
		budget.workspace.chooseMonthCount(count)
		let screen = BudgetScreenModel(workspace: budget.workspace, month: month)
		await screen.fit(fitting)
		await screen.open()
		return screen
	}

	private func expectColumnsMatchDisk(_ screen: BudgetScreenModel, _ budget: RealBudget, _ comment: Comment? = nil) async throws {
		for sheet in screen.sheets {
			#expect(try await budget.monthFromDisk(sheet.month) == sheet, comment ?? "\(sheet.month)")
		}
	}

	/// What the screen does when the workspace announces a change (BudgetScreen's `onChange(of: changeCount)`).
	private func reloadAfterChange(_ budget: RealBudget, after count: Int, _ screen: BudgetScreenModel) async throws {
		try #require(await budget.changeAnnounced(after: count))
		await screen.load()
	}

	@Test func anEditInTheThirdOfSixColumnsReachesEveryLaterColumnAndUndoPutsThemBack() async throws {
		try await onDecember15 { budget in
			let screen = await screen(budget, on: F.november, fitting: 6)
			#expect(screen.months == [F.september, F.october, F.november, F.december, Self.january, Self.february])
			#expect(screen.month == F.november)
			let before = screen.sheets
			try await expectColumnsMatchDisk(screen, budget)

			screen.beginEditing(F.groceries, in: F.november)
			let field = try #require(screen.editing)
			field.type("999.99")
			await screen.commitEditing(thenMove: 1)

			let after = screen.sheets
			#expect(screen.months == before.map(\.month), "an edit never moves the months")
			#expect(Array(after.prefix(2)) == Array(before.prefix(2)), "September and October don't change")
			let novemberBefore = try before[2].row(F.groceries)
			let novemberAfter = try after[2].row(F.groceries)
			let added = 99_999 - novemberBefore.budgeted
			#expect(novemberAfter.budgeted == 99_999)
			#expect(novemberAfter.available == novemberBefore.available + added)
			let overspentBefore = min(novemberBefore.available, 0)
			let overspentAfter = min(novemberAfter.available, 0)
			for (old, new) in zip(before.dropFirst(3), after.dropFirst(3)) {
				#expect(new.toBudget == old.toBudget - added + (overspentAfter - overspentBefore), "\(new.month)'s To Budget follows November")
				#expect(new != old, "\(new.month) isn't stale")
			}
			try await expectColumnsMatchDisk(screen, budget)
			#expect(screen.editingID == F.emergencyFund && screen.editingMonth == F.november, "Return moves down November to the next envelope")
			screen.cancelEditing()

			var count = budget.workspace.changeCount
			await budget.workspace.undo()
			try await reloadAfterChange(budget, after: count, screen)
			#expect(screen.sheets == before, "undo puts every column back")
			try await expectColumnsMatchDisk(screen, budget)

			count = budget.workspace.changeCount
			await budget.workspace.redo()
			try await reloadAfterChange(budget, after: count, screen)
			#expect(screen.sheets == after, "redo brings the edit back to every column")
		}
	}

	@Test func hiddenArchivedAndIncomeEnvelopesAcrossTheColumns() async throws {
		try await onDecember15 { budget in
			let screen = await screen(budget, on: F.december, fitting: 3)
			#expect(screen.months == [F.november, F.december, Self.january])
			budget.workspace.showsHiddenEnvelopes = false
			let shown = Set(screen.groups.flatMap(\.envelopes).map(\.id))
			#expect(!shown.contains(F.gifts), "a hidden envelope has no row")
			#expect(!shown.contains(F.oldHobby), "nor does one in a hidden group")
			#expect(!screen.envelopeIDs.contains(F.gifts), "and the arrows skip it")
			for month in screen.months {
				let gifts = try await budget.monthFromDisk(month).row(F.gifts)
				#expect(screen.envelope(F.gifts, in: month) == gifts, "its figures still count in \(month)")
			}

			let toBudgetBefore = screen.sheets.map(\.toBudget)
			await screen.archive(F.funMoney)
			#expect(!screen.groups.flatMap(\.envelopes).contains { $0.id == F.funMoney }, "an archived envelope leaves every column")
			#expect(screen.sheets.map(\.toBudget) == toBudgetBefore, "archiving moves no money")
			try await expectColumnsMatchDisk(screen, budget)

			budget.workspace.showsHiddenEnvelopes = true
			let all = Set(screen.groups.flatMap(\.envelopes).map(\.id))
			#expect(all.isSuperset(of: [F.gifts, F.oldHobby, F.funMoney]), "Show Hidden Envelopes brings them back")
			for month in screen.months {
				let archived = try await budget.monthFromDisk(month).row(F.funMoney)
				#expect(screen.envelope(F.funMoney, in: month) == archived, "the archived envelope keeps its history in \(month)")
			}

			screen.beginEditing(F.interest, in: Self.january)
			#expect(screen.editing == nil, "income has no Budgeted field in any column")
			#expect(screen.month == F.december, "and a refused edit doesn't move the focus")
			for month in screen.months {
				let disk = try await budget.monthFromDisk(month)
				let received = try disk.row(F.interest).spent
				#expect(screen.envelope(F.interest, in: month)?.spent == received, "\(month)'s interest received")
				let incomeGroup = try #require(disk.groups.first { $0.isIncome })
				#expect(screen.group(incomeGroup.id, in: month) == incomeGroup)
			}
		}
	}

	@Test func arrowsAndCommandArrowsCrossTheNewYear() async throws {
		try await onDecember15 { budget in
			let screen = await screen(budget, on: F.december, fitting: 3)
			#expect(screen.months == [F.november, F.december, Self.january])
			await screen.moveFocus(by: 1)
			#expect(screen.month == Self.january)
			#expect(screen.months == [F.november, F.december, Self.january], "→ inside the window moves only the focus")
			await screen.moveFocus(by: 1)
			#expect(screen.months == [F.december, Self.january, Self.february], "→ past the last column steps every month")
			#expect(screen.month == Self.february)
			await screen.nextMonth()
			#expect(screen.months == [Self.january, Self.february, Self.march])
			#expect(screen.month == Self.march, "the focus keeps its column")
			try await expectColumnsMatchDisk(screen, budget)
			for _ in 0..<3 { await screen.previousMonth() }
			#expect(screen.months == [F.october, F.november, F.december])
			#expect(screen.month == F.december)
			await screen.moveFocus(by: -1)
			await screen.moveFocus(by: -1)
			await screen.moveFocus(by: -1)
			#expect(screen.months == [F.september, F.october, F.november], "← past the first column steps back")
			#expect(screen.month == F.september)
			try await expectColumnsMatchDisk(screen, budget)
		}
	}

	@Test func theWindowStopsAtEitherEndOfTheBudgetAndTodayCentresThisMonth() async throws {
		try await onDecember15 { budget in
			let probe = await budget.screen(F.december)
			let sheet = try #require(probe.sheet)
			let (first, last) = (sheet.firstMonth, sheet.lastMonth)

			let atEnd = await screen(budget, on: last, fitting: 6)
			#expect(atEnd.months == (0..<6).map { last.adding(months: $0 - 5) }, "six months ending at the last one")
			#expect(atEnd.month == last)
			#expect(!atEnd.canGoForward)
			await atEnd.moveFocus(by: 1)
			await atEnd.nextMonth()
			#expect(atEnd.months.last == last && atEnd.month == last, "nothing moves past the end")

			let atStart = await screen(budget, on: first, fitting: 6)
			#expect(atStart.months == (0..<6).map { first.adding(months: $0) })
			#expect(atStart.month == first)
			#expect(!atStart.canGoBack)
			await atStart.moveFocus(by: -1)
			#expect(atStart.months.first == first && atStart.month == first)

			await atStart.goToThisMonth()
			#expect(atStart.months == [F.october, F.november, F.december, Self.january, Self.february, Self.march])
			#expect(atStart.month == F.december)
			#expect(!atStart.isAwayFromThisMonth())
			try await expectColumnsMatchDisk(atStart, budget)
		}
	}

	@Test func commandArrowsPressedFasterThanTheReadsLandWhereThePersonPressed() async throws {
		try await onDecember15 { budget in
			let screen = await screen(budget, on: F.november, fitting: 3)
			#expect(screen.months == [F.october, F.november, F.december])
			await withTaskGroup(of: Void.self) { group in
				for _ in 0..<4 {
					group.addTask { await screen.nextMonth() }
				}
			}
			#expect(screen.months == [Self.february, Self.march, Month(year: 2027, month: 4)], "four presses, four months")
			#expect(screen.month == Self.march)
			try await expectColumnsMatchDisk(screen, budget)
			await screen.previousMonth()
			#expect(screen.months == [Self.january, Self.february, Self.march])
			#expect(screen.month == Self.february)

			let last = try #require(screen.sheets.last?.lastMonth)
			let nearEnd = await self.screen(budget, on: last.adding(months: -2), fitting: 3)
			#expect(nearEnd.months == [last.adding(months: -3), last.adding(months: -2), last.adding(months: -1)])
			await withTaskGroup(of: Void.self) { group in
				for _ in 0..<5 {
					group.addTask { await nearEnd.nextMonth() }
				}
			}
			#expect(nearEnd.months == [last.adding(months: -2), last.adding(months: -1), last], "a burst past the end stops at the last month")
			#expect(nearEnd.month == last)
			#expect(!nearEnd.canGoForward)
			await nearEnd.previousMonth()
			#expect(nearEnd.months == [last.adding(months: -3), last.adding(months: -2), last.adding(months: -1)], "and one ⌘← steps back one")
			try await expectColumnsMatchDisk(nearEnd, budget)
		}
	}

	@Test func eachColumnsActionsWriteToThatColumnsMonth() async throws {
		try await onDecember15 { budget in
			let screen = await screen(budget, on: F.november, fitting: 3)
			#expect(screen.months == [F.october, F.november, F.december])

			screen.beginEditing(F.groceries, in: F.october)
			screen.editing?.type("0")
			await screen.commitEditing()
			let overspent = try screen.sheets[0].row(F.groceries)
			try #require(overspent.available < 0, "October's groceries are overspent: \(overspent.available)")
			let novemberBefore = try screen.sheets[1].row(F.groceries)

			screen.focus(F.december)
			screen.focus(F.october)
			#expect(await screen.coverOverspending(F.groceries, from: nil))
			#expect(try await budget.monthFromDisk(F.october).row(F.groceries).available == 0, "October was covered")
			#expect(try await budget.monthFromDisk(F.november).row(F.groceries).budgeted == novemberBefore.budgeted)

			let householdNovember = try await budget.monthFromDisk(F.november).row(F.household).carryover
			screen.focus(F.december)
			await screen.setCarryover(F.household, !householdNovember)
			#expect(try await budget.monthFromDisk(F.december).row(F.household).carryover == !householdNovember)
			#expect(try await budget.monthFromDisk(F.november).row(F.household).carryover == householdNovember, "November keeps its rollover")

			let heldNovember = try await budget.monthFromDisk(F.november).forNextMonth
			await screen.readFocusedActions()
			#expect(screen.toBudgetActions?.month == F.december)
			#expect(await screen.holdForNextMonth(1_000))
			#expect(try await budget.monthFromDisk(F.december).forNextMonth == 1_000)
			#expect(try await budget.monthFromDisk(F.november).forNextMonth == heldNovember)
			try await expectColumnsMatchDisk(screen, budget)
		}
	}

	/// A cell's menu rolls over in its own month without moving the focus; the
	/// row's More menu and Move budget act on the focused month, which stays
	/// put when the count changes.
	@Test func rollingOverAndMovingBudgetAcrossColumnsMatchSingleMonthsFromDisk() async throws {
		try await onDecember15 { budget in
			let screen = await screen(budget, on: F.december, fitting: 6)
			#expect(screen.months == [F.october, F.november, F.december, Self.january, Self.february, Self.march])
			screen.beginEditing(F.groceries, in: F.october)
			screen.editing?.type("0")
			await screen.commitEditing()
			screen.focus(F.december)
			let october = try screen.sheets[0].row(F.groceries)
			try #require(october.available < 0, "October's groceries are overspent: \(october.available)")
			try #require(!october.carryover)
			let septemberFlag = try await budget.monthFromDisk(F.september).row(F.groceries).carryover

			await screen.setCarryover(F.groceries, true, in: F.october)
			#expect(screen.month == F.december, "the October cell's menu leaves December focused")
			for sheet in screen.sheets {
				#expect(try sheet.row(F.groceries).carryover, "\(sheet.month) rolls over from October on")
			}
			#expect(try await budget.monthFromDisk(F.september).row(F.groceries).carryover == septemberFlag, "September keeps its own flag")
			let november = try screen.sheets[1].row(F.groceries)
			let rolled = try screen.sheets[0].row(F.groceries).available
			#expect(november.available == rolled + november.budgeted + november.spent, "November starts from October's overspending")
			try await expectColumnsMatchDisk(screen, budget, "after rolling over in October")

			screen.focus(F.october)
			let toBudget = screen.sheets.map(\.toBudget)
			#expect(await screen.moveBudget(amount: 1_000, from: F.household, to: F.groceries))
			#expect(try screen.sheets[0].row(F.groceries).available == rolled + 1_000, "Move budget wrote to October, the focused month")
			#expect(screen.sheets[0].toBudget == toBudget[0], "moving budget isn't income")
			try await expectColumnsMatchDisk(screen, budget, "after moving budget in October")

			await screen.chooseMonthCount(2)
			#expect(screen.months.contains(F.october) && screen.month == F.october, "a new count keeps October in view and focused: \(screen.months)")
			await screen.setCarryover(F.groceries, false)
			#expect(try await budget.monthFromDisk(F.october).row(F.groceries).carryover == false, "the More menu's rollover acts on October")
			#expect(try await budget.monthFromDisk(Self.march).row(F.groceries).carryover == false, "and on every month after it")
			try await expectColumnsMatchDisk(screen, budget, "after turning rollover off from the More menu")
		}
	}

	@Test func theChosenCountIsReadBackTheWayLaunchArgumentsAndRelaunchesWriteIt() async throws {
		let suite = TestDefaults.suite("veritas-cowboy-month-count")
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		for (stored, read) in [("4", 4 as Int?), ("0", nil), ("6", 6), ("7", 1), ("-1", 1), ("three", 1)] {
			defaults.set(stored, forKey: BudgetMonthCount.key)
			#expect(BudgetMonthCount.chosen(defaults: defaults) == read, "-budget.monthCount \(stored)")
		}

		try await onDecember15 { budget in
			let screen = await screen(budget, on: F.december, fitting: 6, count: 2)
			#expect(screen.monthCount == 2)
			#expect(screen.months == [F.december, Self.january], "two months, this one first")
			await screen.chooseMonthCount(nil)
			#expect(screen.monthCount == 6, "Auto fills the window")
			#expect(screen.months.count == 6)
			#expect(screen.month == F.december)
			await screen.fit(1)
			#expect(screen.months == [F.december], "a window narrowed to one month keeps the focused one")
		}
	}
}
