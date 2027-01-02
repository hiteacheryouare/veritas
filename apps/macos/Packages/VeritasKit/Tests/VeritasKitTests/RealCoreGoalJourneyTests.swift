import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// The Goals screen's model and the Budget screen's goal cards against the
/// real core on fixtures/synthetic/all-features (R-GOAL-1, R-GOAL-3,
/// R-GOAL-4). Goals plan against today, so these run in the current month.
@MainActor
struct RealCoreGoalJourneyTests {
	typealias F = AllFeatures

	var today: String { WorkspaceModel.today() }
	var current: Month { BudgetScreenModel.currentMonth() }

	/// The 15th of the month `months` after this one.
	func date(monthsAhead months: Int) throws -> (date: Date, text: String) {
		let month = current.adding(months: months)
		let date = try #require(Calendar.current.date(from: DateComponents(year: Int(month.year), month: Int(month.month), day: 15)))
		return (date, String(format: "%04d-%02d-15", month.year, month.month))
	}

	func purchase(_ amount: Int64, in categoryID: String, payee: String) -> Command {
		.addTransaction(transaction: TransactionDraft(
			id: nil, accountId: F.checking, date: today, amount: -amount, payeeId: nil, payeeName: payee,
			categoryId: categoryID, notes: nil, cleared: true, splits: []
		))
	}

	@Test func aGoalsIconIsASymbolOrOneEmojiAndOneUndoStep() async throws {
		// R-GOAL-1, v18: setGoalIcon keeps the icon in veritas_goal only, and
		// the core's refusal reaches the sheet's inline note.
		try await RealBudget.with { budget in
			let goals = await budget.goalsScreen()
			#expect(await goals.create(name: "Bike", target: 90_000, date: nil, icon: "bicycle", color: nil), "the new-goal sheet's symbols still work")
			var bike = try #require(goals.open.first { $0.name == "Bike" })
			#expect(GoalIcon(bike.icon) == .symbol("bicycle"))

			var refusal: String?
			#expect(!(await goals.setIcon(bike, to: "Car", inline: { refusal = $0 })))
			#expect(refusal == "Choose a symbol or one emoji.")
			#expect(!(await goals.setIcon(bike, to: "🚲🚲", inline: { refusal = $0 })), "two emoji are refused too")
			#expect(budget.workspace.alert == nil, "a refusal is shown beside the field, not as an alert")

			for icon in ["🚲", "👨‍👩‍👧", "🏴󠁧󠁢󠁥󠁮󠁧󠁿", "car.fill"] {
				#expect(await goals.setIcon(bike, to: icon, inline: { Issue.record("\(icon): \($0)") }))
				bike = try #require(goals.goals.first { $0.id == bike.id })
				#expect(bike.icon == icon)
			}
			#expect(GoalIcon(bike.icon) == .symbol("car.fill"))

			await budget.workspace.undo()
			await goals.load()
			bike = try #require(goals.goals.first { $0.id == bike.id })
			#expect(bike.icon == "🏴󠁧󠁢󠁥󠁮󠁧󠁿", "one undo step puts back the icon before")
			#expect(GoalIcon(bike.icon) == .emoji("🏴󠁧󠁢󠁥󠁮󠁧󠁿"))
			#expect(bike.state == .active && bike.available == 0, "an icon moves no money")

			#expect(await goals.setIcon(bike, to: "  ", inline: { Issue.record("\($0)") }))
			bike = try #require(goals.goals.first { $0.id == bike.id })
			#expect(bike.icon == nil, "blank clears it")
		}
	}

	@Test func aGoalGoesFromCreatedToReachedToSpentToRetargetedToClosedAndBack() async throws {
		// §10: a $1,500 goal due in 6 months suggests $250/mo; buying moves it to reached/spent;
		// closing releases the leftover as a budget move and touches no transaction.
		try await RealBudget.with { budget in
			let goals = await budget.goalsScreen()
			#expect(goals.goals.isEmpty)
			let due = try date(monthsAhead: 5)

			#expect(await goals.create(name: "New laptop", target: 150_000, date: due.date, icon: "laptopcomputer", color: "#34c759"))
			var laptop = try #require(goals.open.first { $0.name == "New laptop" })
			#expect(laptop.state == .active)
			#expect(laptop.targetDate == due.text)
			#expect(laptop.icon == "laptopcomputer")
			#expect(laptop.color == "#34c759")
			#expect(laptop.monthsLeft == 6)
			#expect(laptop.suggestedMonthly == 25_000)
			#expect(laptop.progressPercent == 0)

			let screen = await budget.screen(current)
			#expect(screen.group(of: laptop.categoryId)?.name == "Goals", "a goal is an envelope in the Goals group")
			#expect(screen.goals.map(\.id) == [laptop.id], "and gets a card on the Budget screen")

			screen.beginEditing(laptop.categoryId)
			screen.editing?.type("1,500")
			await screen.commitEditing()
			await goals.load()
			laptop = try #require(goals.goals.first { $0.id == laptop.id })
			#expect(laptop.state == .reached)
			#expect(laptop.reachedMonth == current)
			#expect(laptop.progressPercent == 100)
			#expect(laptop.suggestedMonthly == nil, "a reached goal gets no suggestion")

			#expect(await budget.workspace.perform(purchase(148_000, in: laptop.categoryId, payee: "Apple Store")))
			await goals.load()
			laptop = try #require(goals.goals.first { $0.id == laptop.id })
			#expect(laptop.state == .reachedSpent)
			#expect(laptop.available == 2_000)
			#expect(laptop.spent == 148_000)
			#expect(laptop.progressPercent == 100 && laptop.progressAmount == 150_000)
			#expect(!laptop.canRetarget, "a spent goal is closed or reopened, not re-targeted")

			#expect(await goals.create(name: "Bigger laptop", target: 1, date: nil, icon: nil, color: nil))
			let bigger = try #require(goals.open.first { $0.name == "Bigger laptop" })
			#expect(bigger.suggestedMonthly == nil, "no target date, no suggestion")

			let transactions = try await budget.transactionRows()
			await screen.load()
			let groceries = try #require(screen.sheet).row(F.groceries)
			let closer = try await opened(goals.closer(for: laptop), place: F.groceries)
			#expect(closer.balance == 2_000)
			let afterClosing = try #require(closer.split?.rows.first?.change?.after)
			#expect(afterClosing == groceries.available + 2_000)
			#expect(closer.closing?.laterBudget.isEmpty == true)

			#expect(await closer.save())
			await goals.load()
			laptop = try #require(goals.archive.first { $0.id == laptop.id })
			#expect(laptop.state == .closed)
			#expect(laptop.closedMonth == current)
			#expect(!goals.open.contains { $0.id == laptop.id })
			await screen.load()
			#expect(screen.envelope(laptop.categoryId) == nil, "closing hides the goal's envelope")
			#expect(!screen.goals.contains { $0.id == laptop.id }, "and drops its card")
			let after = try #require(screen.sheet)
			#expect(try after.row(laptop.categoryId).available == 0)
			#expect(try after.row(laptop.categoryId).budgeted == 150_000 - 2_000)
			#expect(try after.row(F.groceries).budgeted == groceries.budgeted + 2_000)
			#expect(try after.row(F.groceries).available == afterClosing)
			#expect(try await budget.transactionRows() == transactions, "GOAL-1: closing never touches a transaction")

			await goals.reopen(laptop)
			laptop = try #require(goals.open.first { $0.id == laptop.id })
			#expect(laptop.state == .active, "the money went at close, so it comes back active")
			#expect(laptop.reachedMonth == current, "the first reached month stays as history")
			await screen.load()
			#expect(screen.envelope(laptop.categoryId) != nil)
			#expect(try await budget.goalsFromDisk() == goals.goals)
		}
	}

	@Test func retargetingAReachedGoalMakesItActiveAndKeepsItsReachedMonth() async throws {
		// R-GOAL-3, D71
		try await RealBudget.with { budget in
			let goals = await budget.goalsScreen()
			let due = try date(monthsAhead: 2)
			#expect(await goals.create(name: "Bike", target: 60_000, date: due.date, icon: "bicycle", color: nil))
			var bike = try #require(goals.open.first)
			_ = await budget.screen(current).moveBudget(amount: 60_000, from: nil, to: bike.categoryId)
			await goals.load()
			bike = try #require(goals.open.first)
			#expect(bike.state == .reached)

			let later = try date(monthsAhead: 4)
			let field = AmountFieldModel(amount: bike.target, style: goals.numberStyle, reader: goals.reader)
			#expect(field.text == "600.00")
			field.type("+")
			field.type("600.00+300")
			let target = try #require(await field.commit())
			#expect(await goals.retarget(bike, target: target, date: later.date))
			bike = try #require(goals.open.first)
			#expect(bike.state == .active)
			#expect(bike.target == 90_000)
			#expect(bike.targetDate == later.text)
			#expect(bike.reachedMonth == current)
			#expect(bike.monthsLeft == 5)
			#expect(bike.suggestedMonthly == 18_000, "DEBT-8.1: this month's own budget isn't carry, so 900.00 over five months")
		}
	}

	@Test func closingAnOverspentGoalCoversItFromTheChosenEnvelope() async throws {
		// R-GOAL-4, DEBT-8.3 R-2 and GOAL-3: the destination may go over, and the sheet says so first.
		try await RealBudget.with { budget in
			let goals = await budget.goalsScreen()
			#expect(await goals.create(name: "Concert", target: 20_000, date: nil, icon: nil, color: nil))
			let concert = try #require(goals.open.first)
			let screen = await budget.screen(current)
			_ = await screen.moveBudget(amount: 20_000, from: nil, to: concert.categoryId)
			#expect(await budget.workspace.perform(purchase(25_000, in: concert.categoryId, payee: "Ticket Desk")))
			await goals.load()
			let overspent = try #require(goals.open.first)
			#expect(overspent.available == -5_000)

			await screen.load()
			let fun = try #require(screen.sheet).row(F.funMoney)
			let closer = try await opened(goals.closer(for: overspent), place: F.funMoney)
			#expect(closer.balance == -5_000)
			let change = try #require(closer.split?.rows.first?.change)
			#expect(change.after == fun.available - 5_000)
			#expect(change.warns, "Fun Money will be over, which the sheet warns about")

			#expect(await closer.save())
			await screen.load()
			let after = try #require(screen.sheet)
			#expect(try after.row(concert.categoryId).available == 0)
			#expect(try after.row(F.funMoney).budgeted == fun.budgeted - 5_000)
			#expect(try after.row(F.funMoney).available == change.after)
		}
	}

	@Test func closingToToBudgetAndMovingLaterMonthsToo() async throws {
		// R-GOAL-4, GOAL-10: later months' budget moves only when asked.
		try await RealBudget.with { budget in
			let goals = await budget.goalsScreen()
			#expect(await goals.create(name: "Holiday", target: 100_000, date: try date(monthsAhead: 3).date, icon: nil, color: nil))
			let holiday = try #require(goals.open.first)
			let screen = await budget.screen(current)
			_ = await screen.moveBudget(amount: 30_000, from: nil, to: holiday.categoryId)
			let next = current.adding(months: 1)
			let nextScreen = await budget.screen(next)
			_ = await nextScreen.moveBudget(amount: 20_000, from: nil, to: holiday.categoryId)
			await goals.load()
			await screen.load()
			let toBudget = try #require(screen.sheet).toBudget

			let funded = try #require(goals.open.first)
			let closer = try await opened(goals.closer(for: funded), place: nil)
			#expect(closer.canSave, "it opens ready, with To Budget chosen")
			#expect(closer.balance == 30_000)
			#expect(closer.split?.rows.first?.change?.after == toBudget + 30_000)
			#expect(closer.closing?.laterBudget == [MonthAmount(month: next, amount: 20_000)])

			closer.movesLater = true
			#expect(await closer.save())
			await screen.load()
			#expect(screen.sheet?.toBudget == toBudget + 30_000)
			#expect(try screen.sheet?.row(holiday.categoryId).available == 0)
			await nextScreen.load()
			#expect(try nextScreen.sheet?.row(holiday.categoryId).budgeted == 0, "next month's 200.00 went back too")
			await goals.load()
			#expect(goals.archive.first?.laterBudget.isEmpty == true, "so no closed-goal-has-budget flag")
		}
	}

	@Test func undoingACloseBringsTheGoalAndItsMoneyBackOnScreen() async throws {
		// R-REL-5 through the Goals screen: it reloads when the change listener fires.
		try await RealBudget.with { budget in
			let goals = await budget.goalsScreen()
			#expect(await goals.create(name: "Camera", target: 80_000, date: nil, icon: nil, color: nil))
			let camera = try #require(goals.open.first)
			let screen = await budget.screen(current)
			_ = await screen.moveBudget(amount: 10_000, from: nil, to: camera.categoryId)
			await goals.load()
			let open = goals.goals
			await screen.load()
			let sheet = screen.sheet

			let start = budget.workspace.changeCount
			let funded = try #require(goals.open.first)
			#expect(await (try opened(goals.closer(for: funded), place: F.groceries)).save())
			#expect(await budget.changeAnnounced(after: start))
			let count = budget.workspace.changeCount
			await budget.workspace.undo()
			#expect(await budget.changeAnnounced(after: count))
			await goals.load()
			await screen.load()
			#expect(goals.goals == open)
			#expect(screen.sheet == sheet)
		}
	}

	/// The dialog open on `place`, holding the whole balance.
	private func opened(_ closer: BudgetSplitModel, place: String?) async throws -> BudgetSplitModel {
		await closer.open()
		let row = try #require(closer.rows.first)
		closer.setPlace(BudgetPlace(categoryId: place), for: row.id)
		await closer.refresh()
		return closer
	}
}
