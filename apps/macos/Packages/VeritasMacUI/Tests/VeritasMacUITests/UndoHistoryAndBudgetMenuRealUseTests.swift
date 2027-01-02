import Testing
import VeritasCore
@testable import VeritasDesign
@testable import VeritasKit
@testable import VeritasMacUI

/// The undo toasts after a close or an end that moves money, on the real core
/// (fixtures/synthetic/all-features): Undo leaves every envelope, account and
/// bill exactly as it was, not only the one the toast names.
@MainActor
@Suite(.serialized)
struct CloseUndoToastMoneyTests {
	typealias J = TakeoverJourneyTests
	static let wallet = "278e3e4d-b445-4df6-ace8-baa01bfd1e0e"
	static let brokerage = "3128ef6e-0073-4914-b33a-9808cc093fa4"

	@Test func undoingAGoalCloseThatReleasedItsMoneyAndLaterBudgetsPutsBothMonthsBack() async throws {
		try await withAllFeaturesBudget { workspace in
			let goals = GoalsScreenModel(workspace: workspace)
			await goals.load()
			try #require(await goals.create(name: "New Laptop", target: 120_000, date: nil, icon: nil, color: nil))
			let goal = try #require(goals.goals.first { $0.name == "New Laptop" })
			let now = BudgetScreenModel.currentMonth()
			let later = now.adding(months: 1)
			try #require(await workspace.perform(.setBudget(month: now, categoryId: goal.categoryId, amount: 30_000)))
			try #require(await workspace.perform(.setBudget(month: later, categoryId: goal.categoryId, amount: 20_000)))
			await goals.load()
			let funded = try #require(goals.goals.first { $0.id == goal.id })
			try #require(funded.available == 30_000)
			let nowBefore = try #require(await workspace.budgetMonth(now))
			let laterBefore = try #require(await workspace.budgetMonth(later))
			let toasts = ToastCenter.held()

			let closer = goals.closer(for: funded)
			await closer.open()
			closer.setPlace(BudgetPlace(categoryId: J.groceries), for: try #require(closer.rows.first).id)
			closer.movesLater = true
			await closer.refresh()
			#expect(closer.laterPlace == BudgetPlace(categoryId: J.groceries), "later months follow the one row")
			try #require(await closer.save())
			toasts.offerUndo("Closed \(funded.name)", icon: .archived, in: workspace)
			let laterClosed = try #require(await workspace.budgetMonth(later))
			#expect(laterClosed != laterBefore, "the close moved next month's budget too")

			await toasts.undoCurrent()
			await goals.load()
			#expect(toasts.current == nil)
			#expect(goals.goals.first { $0.id == goal.id } == funded, "the goal is back as it was")
			#expect(await workspace.budgetMonth(now) == nowBefore, "this month's envelopes are back")
			#expect(await workspace.budgetMonth(later) == laterBefore, "and next month's")
		}
	}

	@Test func undoingAnAccountClosedIntoAnOffBudgetAccountTakesBackTheCategorizedTransfer() async throws {
		try await withAllFeaturesBudget { workspace in
			let accounts = AccountsModel(workspace: workspace)
			await accounts.load()
			let wallet = try #require(accounts.open.first { $0.id == Self.wallet })
			try #require(wallet.total != 0, "the close has money to move")
			try #require(accounts.closingNeedsCategory(wallet.id, into: Self.brokerage))
			let accountsBefore = accounts.open + accounts.closed
			let month = BudgetScreenModel.currentMonth()
			let budgetBefore = try #require(await workspace.budgetMonth(month))
			let toasts = ToastCenter.held()

			try #require(await accounts.close(wallet.id, transferTo: Self.brokerage, category: J.groceries))
			toasts.offerUndo("Closed \(wallet.name)", icon: .archived, in: workspace)
			try #require(await workspace.budgetMonth(month) != budgetBefore, "the money left the budget through Groceries")

			await toasts.undoCurrent()
			await accounts.load()
			#expect(accounts.open + accounts.closed == accountsBefore, "every account's balance and state is back")
			#expect(await workspace.budgetMonth(month) == budgetBefore, "Groceries no longer shows the transfer")
		}
	}

	@Test func undoingAnEndedBillPutsTheSameBillAndItsUpcomingDatesBack() async throws {
		try await withAllFeaturesBudget { workspace in
			let bills = BillsModel(workspace: workspace)
			await bills.load()
			let bill = try #require(bills.bills.first { $0.state == .active && $0.nextDate != nil })
			let upcoming = try await workspace.session?.upcoming(days: 60, today: bills.today)
			let overview = bills.overview
			let toasts = ToastCenter.held()

			try #require(await bills.end(bill.id))
			toasts.offerUndo("Ended \(bill.name ?? "")", icon: .archived, in: workspace)
			#expect(bills.card(bill.id) == nil, "an ended bill has nothing coming")

			await toasts.undoCurrent()
			await bills.load()
			#expect(bills.bills.first { $0.id == bill.id } == bill, "the bill, its next date and amount are as they were")
			#expect(try await workspace.session?.upcoming(days: 60, today: bills.today) == upcoming)
			#expect(bills.overview == overview, "its card and the figures come back too")
		}
	}
}

/// Go › Back and Forward through real pages of the all-features budget,
/// including pages that change or go away while they're in the history.
@MainActor
@Suite(.serialized)
struct PageHistoryRealUseTests {
	typealias J = TakeoverJourneyTests

	@Test func backAndForwardWalkADrillAndSeveralPeersAndKeepTheDrillsBackSlide() async throws {
		try await withAllFeaturesBudget { workspace in
			let start = workspace.destination
			workspace.go(to: .screen(.accounts))
			workspace.go(to: .account(id: J.checking), arrival: .drill)
			workspace.go(to: .screen(.bills))
			workspace.go(to: .report(.standard(.netWorth)), arrival: .drill)

			workspace.goBack()
			#expect(workspace.destination == .screen(.bills))
			#expect(workspace.arrival == .back, "⌘[ slides back as the report's own Back button did")
			workspace.goBack()
			#expect(workspace.destination == .account(id: J.checking))
			workspace.goBack()
			#expect(workspace.destination == .screen(.accounts))
			workspace.goBack()
			#expect(workspace.destination == start)
			#expect(!workspace.canGoBack)

			workspace.goForward()
			workspace.goForward()
			#expect(workspace.destination == .account(id: J.checking))
			#expect(workspace.arrival == .peer)
			#expect(workspace.backHistory == [start, .screen(.accounts)])
			#expect(workspace.forwardHistory == [.report(.standard(.netWorth)), .screen(.bills)])
		}
	}

	@Test func aClosedAccountStaysInTheHistoryAndAnUndoneOneIsSkippedBothWays() async throws {
		try await withAllFeaturesBudget { workspace in
			let accounts = AccountsModel(workspace: workspace)
			await accounts.load()
			try #require(await workspace.perform(.createAccount(account: NewAccount(name: "Short-lived", kind: .checking, startingBalance: 0, loan: nil))))
			let added = try #require(workspace.overview?.accounts.first { $0.name == "Short-lived" })

			workspace.go(to: .screen(.goals))
			workspace.go(to: .account(id: CloseUndoToastMoneyTests.wallet))
			try #require(await accounts.close(CloseUndoToastMoneyTests.wallet, transferTo: J.checking, category: nil))
			workspace.go(to: .account(id: added.id))
			workspace.go(to: .screen(.bills))
			workspace.goBack()
			workspace.goBack()
			#expect(workspace.destination == .account(id: CloseUndoToastMoneyTests.wallet), "a closed account's register is still there to go back to")

			workspace.goForward()
			#expect(workspace.destination == .account(id: added.id))
			workspace.go(to: .screen(.reports))
			workspace.goBack()
			try #require(workspace.destination == .account(id: added.id))
			workspace.goBack()
			workspace.goBack()
			#expect(workspace.destination == .screen(.goals))

			await workspace.undo()
			await workspace.undo()
			try #require(workspace.overview?.accounts.contains { $0.id == added.id } == false, "undoing the close and then the create removes the account")
			workspace.goForward()
			#expect(workspace.destination == .account(id: CloseUndoToastMoneyTests.wallet))
			workspace.goForward()
			#expect(workspace.destination == .screen(.reports), "Forward steps over the account that's gone")
			workspace.goBack()
			#expect(workspace.destination == .account(id: CloseUndoToastMoneyTests.wallet), "and so does Back")
		}
	}

	@Test func aGoalThatsGoneStillTakesBackToTheGoalsPage() async throws {
		try await withAllFeaturesBudget { workspace in
			let goals = GoalsScreenModel(workspace: workspace)
			try #require(await goals.create(name: "Bike", target: 60_000, date: nil, icon: nil, color: nil))
			let bike = try #require(goals.goals.first { $0.name == "Bike" })
			workspace.go(to: .goal(id: bike.id))
			workspace.go(to: .screen(.bills))
			await workspace.undo()
			await goals.load()
			try #require(!goals.goals.contains { $0.id == bike.id })

			workspace.goBack()
			#expect(workspace.destination.section == .goals)
			#expect(workspace.title(of: workspace.destination) == Screen.goals.title, "the page is the goals list, with nothing missing in its title")
		}
	}
}

/// Budget › Add Envelope… on the real budget: the envelope lands in the group
/// the menu chose, and nowhere else.
@MainActor
@Suite(.serialized)
struct AddEnvelopeFromMenuTests {
	@Test func withNothingSelectedTheNewEnvelopeGoesInTheFirstShownSpendingGroup() async throws {
		try await withAllFeaturesBudget { workspace in
			let screen = BudgetScreenModel(workspace: workspace)
			await screen.open()
			let group = try #require(screen.groupForNewEnvelope)
			#expect(screen.groups.first { $0.id == group }?.name == "Bills")

			try #require(await screen.createEnvelope(in: group, named: "Streaming"))
			let holders = screen.groups.filter { $0.envelopes.contains { $0.name == "Streaming" } }
			#expect(holders.map(\.name) == ["Bills"])
		}
	}

	@Test func withAnEnvelopeSelectedItGoesInThatEnvelopesGroupEvenWhenTheGroupWasFolded() async throws {
		try await withAllFeaturesBudget { workspace in
			let screen = BudgetScreenModel(workspace: workspace)
			await screen.open()
			let groceries = TakeoverJourneyTests.groceries
			screen.selection = groceries
			let everyday = try #require(screen.groupForNewEnvelope)
			#expect(screen.groups.first { $0.id == everyday }?.name == "Everyday")
			await screen.toggleGroup(everyday)
			try #require(screen.isCollapsed(everyday))

			try #require(await screen.createEnvelope(in: everyday, named: "Pet Food"))
			#expect(!screen.isCollapsed(everyday), "the group opens so the new envelope shows")
			#expect(screen.groups.filter { $0.envelopes.contains { $0.name == "Pet Food" } }.map(\.name) == ["Everyday"])
		}
	}

	@Test func withIncomeSelectedItFallsBackToTheFirstSpendingGroup() async throws {
		try await withAllFeaturesBudget { workspace in
			let screen = BudgetScreenModel(workspace: workspace)
			await screen.open()
			let income = try #require(screen.groups.first(where: \.isIncome)?.envelopes.first)
			screen.selection = income.id
			let group = try #require(screen.groupForNewEnvelope)
			#expect(screen.groups.first { $0.id == group }?.name == "Bills", "income takes no new envelopes")
		}
	}
}
