import Testing
import VeritasCore
@testable import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Closing an account, ending a bill and closing a goal offer the undo toast
/// (design/system.md, toasts), on the real core (fixtures/synthetic/all-features).
/// Each is one step, so the toast's Undo puts back everything it did.
///
/// SwiftUI builds no accessibility tree in a test process, so the sheets' buttons
/// can't be pressed here; each test runs what the button runs, then offers the
/// toast with the button's words.
@MainActor
@Suite(.serialized)
struct CloseUndoToastTests {
	typealias J = TakeoverJourneyTests

	@Test func closingAnAccountOffersUndoAndUndoReopensIt() async throws {
		try await withAllFeaturesBudget { workspace in
			let accounts = AccountsModel(workspace: workspace)
			await accounts.load()
			let savings = try #require(accounts.open.first { $0.id == J.savings })
			let checkingBefore = accounts.open.first { $0.id == J.checking }?.total
			let steps = workspace.stepCount
			let toasts = ToastCenter()

			try #require(await accounts.close(savings.id, transferTo: J.checking, category: nil))
			toasts.offerUndo("Closed \(savings.name)", in: workspace)
			await accounts.load()
			#expect(workspace.stepCount == steps + 1, "closing is one step")
			#expect(accounts.closed.contains { $0.id == savings.id })
			#expect(toasts.current?.message == "Closed \(savings.name)")

			await toasts.undoCurrent()
			await accounts.load()
			#expect(accounts.open.contains { $0.id == savings.id }, "Undo reopens the account")
			#expect(accounts.open.first { $0.id == J.savings }?.total == savings.total)
			#expect(accounts.open.first { $0.id == J.checking }?.total == checkingBefore, "and takes back the transfer")
			#expect(toasts.current == nil)
		}
	}

	@Test func endingABillOffersUndoAndUndoStartsItAgain() async throws {
		try await withAllFeaturesBudget { workspace in
			let bills = BillsModel(workspace: workspace)
			await bills.load()
			let bill = try #require(bills.bills.first { $0.state == .active })
			let name = try #require(bill.name ?? bill.payeeName)
			let toasts = ToastCenter()

			try #require(await bills.end(bill.id))
			toasts.offerUndo("Ended \(name)", in: workspace)
			await bills.load()
			#expect(bills.bills.first { $0.id == bill.id }?.state != .active)
			#expect(toasts.current?.message == "Ended \(name)")

			await toasts.undoCurrent()
			await bills.load()
			#expect(bills.bills.first { $0.id == bill.id }?.state == .active, "Undo starts the bill again")
		}
	}

	@Test func closingAGoalOffersUndoAndUndoReopensIt() async throws {
		try await withAllFeaturesBudget { workspace in
			let goals = GoalsScreenModel(workspace: workspace)
			await goals.load()
			try #require(await goals.create(name: "Bike", target: 60_000, date: nil, icon: nil, color: nil))
			await goals.load()
			let goal = try #require(goals.goals.first { $0.name == "Bike" && $0.state != .closed })
			let toasts = ToastCenter()

			try #require(await goals.close(goal, releaseTo: nil, alsoMoveLater: false))
			toasts.offerUndo("Closed \(goal.name)", in: workspace)
			#expect(goals.goals.first { $0.id == goal.id }?.state == .closed)

			await toasts.undoCurrent()
			await goals.load()
			#expect(goals.goals.first { $0.id == goal.id }?.state == goal.state, "Undo reopens the goal")
		}
	}

	@Test func aStepAfterTheCloseLeavesTheToastsUndoAlone() async throws {
		try await withAllFeaturesBudget { workspace in
			let goals = GoalsScreenModel(workspace: workspace)
			await goals.load()
			try #require(await goals.create(name: "Bike", target: 60_000, date: nil, icon: nil, color: nil))
			await goals.load()
			let goal = try #require(goals.goals.first { $0.name == "Bike" && $0.state != .closed })
			let toasts = ToastCenter()

			try #require(await goals.close(goal, releaseTo: nil, alsoMoveLater: false))
			toasts.offerUndo("Closed \(goal.name)", in: workspace)
			try #require(await workspace.perform(.setBudget(month: J.october, categoryId: J.groceries, amount: 22_200)))
			let steps = workspace.stepCount

			await toasts.undoCurrent()
			#expect(workspace.stepCount == steps, "the toast's Undo would take back the later change, so it does nothing")
			await goals.load()
			#expect(goals.goals.first { $0.id == goal.id }?.state == .closed)
		}
	}
}
