import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// TB-12 through the generated bindings, on fixtures/synthetic/all-features:
/// a gross paycheck added in the register, the offer, Assign and one Undo.
@MainActor
struct RealCoreWithholdingTests {
	typealias F = AllFeatures

	@Test func aGrossPaycheckOffersItsWithholdingAndAssignIsOneUndoStep() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let screen = await budget.screen(F.december)
			let groups = screen.sheet?.groups ?? []
			let incomeEnvelope = groups.first { $0.isIncome }?.envelopes.first
			let income = try #require(incomeEnvelope?.id)

			let editor = TransactionEditorModel(workspace: workspace, accountID: F.checking)
			await editor.load()
			let fifth = WorkspaceModel.date(fromCivil: "2026-12-05")
			editor.date = try #require(fifth)
			editor.isDeposit = true
			editor.typeAmount("10000.00")
			editor.addSplitLine()
			editor.splits[0].categoryID = income
			editor.splits[0].amount.type("60000.00")
			editor.splits[1].categoryID = F.groceries
			editor.splits[1].amount.type("-50000.00")
			#expect(await editor.save())
			#expect(workspace.withholding == nil, "the editor is still open")
			workspace.presentWithholdingOffer()
			let sheet = try #require(workspace.withholding, "the core offers the withholding")

			await screen.load()
			let afterSave = try #require(screen.sheet)
			let groceries = try afterSave.row(F.groceries)
			#expect(groceries.available < 0)
			let row = try #require(sheet.offer.rows.first { $0.categoryId == F.groceries })
			#expect(row.amount == -groceries.available, "the envelope is covered up to what the paycheck took")
			#expect(sheet.offer.toBudgetAfter == afterSave.toBudget - sheet.offer.total)
			#expect(sheet.title.hasPrefix("Assign "))
			#expect(afterSave.toBudget == screen.sheet?.toBudget, "the read wrote nothing")

			await sheet.assign()
			await screen.load()
			let assigned = try #require(screen.sheet)
			#expect(try assigned.row(F.groceries).available == 0)
			#expect(assigned.toBudget == sheet.offer.toBudgetAfter)
			#expect(workspace.withholdingResult?.hasPrefix("Assigned ") == true)

			await workspace.undoWithholding()
			await screen.load()
			let undone = try #require(screen.sheet)
			#expect(undone.toBudget == afterSave.toBudget)
			#expect(try undone.row(F.groceries).available == groceries.available, "the paycheck stays; only the assignment is undone")
		}
	}
}
