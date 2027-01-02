import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// CEL-1 against the real core: the payment that brings a loan to exactly 0 is
/// news once, and undo, redo and taking the payment back are not.
@MainActor
struct LoanPayoffJourneyTests {
	@Test func theLastPaymentIsNewsOnceAndUndoAndRedoAreNot() async throws {
		try await RealBudget.with { budget in
			try await RealCoreInterestTests.on("2026-12-18") {
				let workspace = budget.workspace
				await workspace.createBudget(NewBudget(name: "Household", currencyCode: "USD", numberStyle: .commaDot, accounts: [], hasRetirementPlan: false, hasHealthSavingsAccount: false))
				let accounts = AccountsModel(workspace: workspace)
				await accounts.load()
				try #require(await accounts.create(name: "Everyday", kind: .checking, startingBalance: 500_000))
				try #require(await accounts.create(name: "Car loan", kind: .autoLoan, startingBalance: 90_000))
				let all = try await RealCoreAccountsTests.accounts(workspace).values
				let everyday = try #require(all.first { $0.name == "Everyday" }).id
				let loan = try #require(all.first { $0.name == "Car loan" }).id
				guard case .one(let principal) = try #require(await workspace.report { try await $0.kindTarget(.debtPrincipal) }) else { throw CancellationError() }
				func pay(_ amount: Int64, _ id: String) async throws {
					try #require(await workspace.perform(.recordLoanPayment(payment: LoanPaymentDraft(
						id: id, fromAccountId: everyday, loanAccountId: loan, date: "2026-12-18", total: amount, interest: 0, escrow: 0, fees: 0,
						principalCategoryId: principal, interestCategoryId: nil, escrowCategoryId: nil, feesCategoryId: nil, notes: nil, cleared: false, sides: []
					))))
				}

				try await pay(40_000, "first")
				#expect(!workspace.hasUnseenPayoff(of: loan) && workspace.paidOffOn(loan) == nil)
				try await pay(50_000, "last")
				await workspace.refresh()
				#expect(workspace.paidOffOn(loan) == "2026-12-18")
				#expect(workspace.hasUnseenPayoff(of: loan))

				workspace.payoffSeen(of: loan)
				#expect(!workspace.hasUnseenPayoff(of: loan), "it shows on one visit")
				#expect(workspace.paidOffOn(loan) == "2026-12-18", "and the page still says when")

				await workspace.undo()
				#expect(workspace.paidOffOn(loan) == nil && !workspace.hasUnseenPayoff(of: loan))
				await workspace.redo()
				#expect(workspace.paidOffOn(loan) == "2026-12-18" && !workspace.hasUnseenPayoff(of: loan), "redo is quiet")
			}
		}
	}
}
