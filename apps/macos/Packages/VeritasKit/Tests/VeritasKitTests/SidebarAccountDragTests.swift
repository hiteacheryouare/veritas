import Foundation
import Testing
@testable import VeritasKit

/// An account dragged in the sidebar lands between the open accounts either side
/// of the drop, and the budget file keeps that order.
@MainActor
struct SidebarAccountDragTests {
	let cash = SidebarGroup(name: "Cash", accounts: [
		SidebarAccount(id: "checking", name: "Checking", balance: 100),
		SidebarAccount(id: "old", name: "Old Savings", balance: 0, isInactive: true),
		SidebarAccount(id: "savings", name: "Savings", balance: 200),
		SidebarAccount(id: "wallet", name: "Wallet", balance: 20)
	])

	@Test func aDropNamesTheOpenAccountsAroundIt() {
		#expect(cash.drop("wallet", at: 0) == SidebarDrop(after: nil, before: "checking"))
		#expect(cash.drop("checking", at: 4) == SidebarDrop(after: "wallet", before: nil))
		#expect(cash.drop("wallet", at: 2) == SidebarDrop(after: "checking", before: "savings"), "a closed account between them is passed over")
		#expect(cash.drop("checking", at: 3) == SidebarDrop(after: "savings", before: "wallet"))
	}

	@Test func aDropThatChangesNothingMovesNothing() {
		#expect(cash.drop("savings", at: 2) == nil)
		#expect(cash.drop("savings", at: 3) == nil)
		#expect(cash.drop("savings", at: 1) == nil, "dropped just after the closed account, it is still between Checking and Wallet")
		#expect(cash.drop("old", at: 0) == nil, "a closed account doesn't move")
		#expect(cash.drop("wallet", at: -1) == nil, "above the group's first row is outside it")
		#expect(cash.drop("wallet", at: 5) == nil)
	}

	@Test func theOrderADragLeavesIsSavedInTheBudget() async throws {
		try await RealBudget.with { budget in
			let group = try #require(budget.workspace.overview?.accountGroups.first { group in
				group.accounts.filter { !$0.isInactive }.count >= 2 && !group.isLiability
			})
			let open = group.accounts.filter { !$0.isInactive }.map(\.id)
			let last = try #require(open.last)
			let drop = try #require(group.drop(last, at: 0))
			await AccountsModel(workspace: budget.workspace).place(last, after: drop.after, before: drop.before)
			let moved = [last] + open.dropLast()
			#expect(Self.openOrder(budget.workspace, group: group.name) == moved)

			let document = try budget.document
			await budget.workspace.closeBudget()
			await budget.workspace.reopen(document: document)
			#expect(Self.openOrder(budget.workspace, group: group.name) == moved, "the order is in the file, not only on screen")
			let accounts = AccountsModel(workspace: budget.workspace)
			await accounts.load()
			#expect(accounts.onBudget.map(\.id).filter(moved.contains) == moved, "the Accounts screen lists them the same way")

			let reopened = try #require(budget.workspace.overview?.accountGroups.first { $0.name == group.name })
			let end = try #require(reopened.drop(last, at: reopened.accounts.count))
			#expect(end.before == nil)
			await accounts.place(last, after: end.after, before: end.before)
			#expect(Self.openOrder(budget.workspace, group: group.name) == open, "dropped below the group's last row, it goes back to the end")
		}
	}

	private static func openOrder(_ workspace: WorkspaceModel, group: String) -> [String]? {
		workspace.overview?.accountGroups.first { $0.name == group }?.accounts.filter { !$0.isInactive }.map(\.id)
	}
}
