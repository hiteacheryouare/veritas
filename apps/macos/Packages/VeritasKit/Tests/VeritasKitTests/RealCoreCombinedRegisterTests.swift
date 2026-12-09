import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// The combined registers against the real core on fixtures/synthetic/all-features (ST-12).
@MainActor
struct RealCoreCombinedRegisterTests {
	private func sum(_ accounts: [String: AccountDetail], _ keep: (AccountDetail) -> Bool) -> Int64 {
		accounts.values.filter(keep).reduce(0) { $0 + $1.total }
	}

	@Test func theHeaderFiguresAreTheSumsOfTheAccountsInEachScope() async throws {
		try await RealBudget.with { budget in
			let accounts = try await RealCoreAccountsTests.accounts(budget.workspace)
			for (kind, keep) in [
				(CombinedRegister.all, { (_: AccountDetail) in true }),
				(.onBudget, { !$0.offBudget && !$0.closed }),
				(.offBudget, { $0.offBudget && !$0.closed })
			] {
				let register = RegisterModel(workspace: budget.workspace, scope: kind.scope)
				await register.load()
				let totals = try #require(register.totals)
				#expect(totals.balance == sum(accounts, keep), "\(kind.title)")
				#expect(totals.cleared + totals.uncleared == totals.balance)
				#expect(totals.filtered == nil)
			}
		}
	}

	@Test func aSearchAddsTheFilteredBalanceAndLeavesTheScopeFigures() async throws {
		try await RealBudget.with { budget in
			let register = RegisterModel(workspace: budget.workspace, scope: .all)
			await register.load()
			let whole = try #require(register.totals)
			await register.setFilter { $0.search = "no row says this xyzzy" }
			let none = try #require(register.totals)
			#expect(register.total == 0)
			#expect(none.balance == whole.balance && none.cleared == whole.cleared && none.uncleared == whole.uncleared)
			#expect(none.filtered == 0)
		}
	}

	@Test func aRowAddedInTheCombinedRegisterLandsInTheAccountPicked() async throws {
		try await RealBudget.with { budget in
			let editor = TransactionEditorModel(workspace: budget.workspace, accountID: nil)
			await editor.load()
			editor.accountID = RealCoreAccountsTests.savings
			editor.typePayee("Picked account")
			editor.typeAmount("12.34")
			#expect(await editor.save())
			let rows = try await RealCoreAccountsTests.allRows(budget.workspace, CombinedRegister.all.scope)
			let added = try #require(rows.first { $0.payeeName == "Picked account" })
			#expect(added.accountId == RealCoreAccountsTests.savings)
			#expect(added.amount == -1_234)
			#expect(budget.workspace.lastUsedAccountID == RealCoreAccountsTests.savings)
		}
	}
}
