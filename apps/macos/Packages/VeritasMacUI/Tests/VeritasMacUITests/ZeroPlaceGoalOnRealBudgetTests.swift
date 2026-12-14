import Foundation
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// CLS-12.15 through the real core: a yen goal reads like any other goal,
/// "left" or "over" at its true amount.
@MainActor
struct ZeroPlaceGoalOnRealBudgetTests {
	@Test func aSpentYenGoalReadsLeftAndThenOverAtItsTrueAmount() async throws {
		let budgets = URL.temporaryDirectory.appending(path: "veritas-real-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: budgets) }
		let (library, panels) = RealBudgets.library(in: budgets)
		let workspace = WorkspaceModel(library: library, format: MoneyFormat(), panels: panels)
		await workspace.createBudget(NewBudget(
			name: "Yen", currencyCode: "JPY", numberStyle: .commaDot,
			accounts: [StartingAccount(name: "Wallet", type: .cash, balance: 10_000_000)],
			hasRetirementPlan: false, hasHealthSavingsAccount: false
		))
		try #require(workspace.phase == .open)
		let wallet = try #require(workspace.overview?.accounts.first { $0.name == "Wallet" }).id
		let goals = GoalsScreenModel(workspace: workspace)
		await goals.load()
		#expect(await goals.create(name: "Bike", target: 1_000_000, date: nil, icon: nil, color: nil))
		let bike = try #require(goals.open.first { $0.name == "Bike" })
		let screen = BudgetScreenModel(workspace: workspace)
		await screen.load()
		#expect(await screen.moveBudget(amount: 1_000_000, from: nil, to: bike.categoryId), "¥10,000 budgeted reaches the goal")
		#expect(await workspace.perform(.addTransaction(transaction: TransactionDraft(
			id: nil, accountId: wallet, date: WorkspaceModel.today(), amount: -50_000, payeeId: nil, payeeName: "Bike shop",
			categoryId: bike.categoryId, notes: nil, cleared: true, splits: []
		))), "a ¥500 purchase")
		await goals.load()
		let spent = try #require(goals.goals.first { $0.id == bike.id })
		#expect(spent.state == .reachedSpent)
		#expect(spent.available == 950_000)
		let words = GoalWords(spent, format: workspace.format)
		#expect(words.detail == "¥500 spent, ¥9,500 left")
		#expect(words.tone == .available)

		#expect(await workspace.perform(.addTransaction(transaction: TransactionDraft(
			id: nil, accountId: wallet, date: WorkspaceModel.today(), amount: -1_000_000, payeeId: nil, payeeName: "Bike shop",
			categoryId: bike.categoryId, notes: nil, cleared: true, splits: []
		))), "a ¥10,000 purchase")
		await goals.load()
		let over = try #require(goals.goals.first { $0.id == bike.id })
		#expect(over.available == -50_000)
		let overWords = GoalWords(over, format: workspace.format)
		#expect(overWords.detail == "¥10,500 spent, \u{2212}¥500 over")
		#expect(overWords.tone == .overspent)
		await workspace.closeBudget()
	}
}
