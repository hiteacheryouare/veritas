import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Make transfer against the real core on fixtures/synthetic/all-features (IMP-3.4).
@MainActor
struct RealCoreMakeTransferTests {
	private func add(_ budget: RealBudget, account: String, amount: Int64, payee: String) async throws -> String {
		let id = UUID().uuidString.lowercased()
		let draft = TransactionDraft(
			id: id, accountId: account, date: "2026-02-10", amount: amount, payeeId: nil, payeeName: payee,
			categoryId: nil, notes: nil, cleared: false, splits: []
		)
		#expect(await budget.workspace.perform(.addTransaction(transaction: draft)))
		return id
	}

	private func row(_ budget: RealBudget, _ id: String) async throws -> RegisterRow {
		try #require(await budget.workspace.report { try await $0.registerRow(id) })
	}

	@Test func twoRowsInDifferentAccountsThatCancelBecomeOneTransferInOneUndoStep() async throws {
		try await RealBudget.with { budget in
			let out = try await add(budget, account: RealCoreAccountsTests.checking, amount: -12_345, payee: "Out of checking")
			let into = try await add(budget, account: RealCoreAccountsTests.savings, amount: 12_345, payee: "Into savings")
			let register = RegisterModel(workspace: budget.workspace, scope: .all)
			await register.load()

			register.selection = [out]
			await register.refreshMakeTransfer()
			#expect(!register.canMakeTransfer, "one row is not a pair")

			register.selection = [out, into]
			await register.refreshMakeTransfer()
			#expect(register.canMakeTransfer)

			let before = budget.workspace.stepCount
			#expect(await register.makeTransfer())
			#expect(budget.workspace.stepCount == before + 1, "one step")

			let first = try await row(budget, out)
			let second = try await row(budget, into)
			#expect(first.counterpartId == into && second.counterpartId == out)
			#expect(first.transferAccountId == RealCoreAccountsTests.savings)
			#expect(second.transferAccountId == RealCoreAccountsTests.checking)
			#expect(first.amount == -12_345 && second.amount == 12_345)
			#expect(!register.canMakeTransfer, "a linked pair is not offered again")

			await budget.workspace.undo()
			let undoneFirst = try await row(budget, out)
			let undoneSecond = try await row(budget, into)
			#expect(undoneFirst.transferAccountId == nil && undoneSecond.transferAccountId == nil)
			#expect(undoneFirst.payeeName == "Out of checking" && undoneSecond.payeeName == "Into savings", "one undo restores both rows")
		}
	}

	@Test func rowsThatDoNotCancelOrShareAnAccountAreNotOffered() async throws {
		try await RealBudget.with { budget in
			let out = try await add(budget, account: RealCoreAccountsTests.checking, amount: -12_345, payee: "Out")
			let other = try await add(budget, account: RealCoreAccountsTests.savings, amount: 9_999, payee: "Not the same")
			let sameAccount = try await add(budget, account: RealCoreAccountsTests.checking, amount: 12_345, payee: "Same account")
			let register = RegisterModel(workspace: budget.workspace, scope: .all)
			await register.load()

			register.selection = [out, other]
			await register.refreshMakeTransfer()
			#expect(!register.canMakeTransfer, "the amounts differ")

			register.selection = [out, sameAccount]
			await register.refreshMakeTransfer()
			#expect(!register.canMakeTransfer, "both rows are in one account")
			#expect(!(await register.makeTransfer()))
		}
	}
}
