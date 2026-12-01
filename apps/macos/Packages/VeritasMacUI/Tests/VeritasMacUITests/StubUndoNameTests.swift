import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// The stub names its steps as the core does, so UI tests can read the Edit menu.
@MainActor
struct StubUndoNameTests {
	private func workspace() async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(directory: StubLaunch.budgetDirectory)
		return workspace
	}

	@Test func theEditMenuFollowsTheStubsSteps() async {
		let workspace = await workspace()
		#expect(workspace.undoMenuTitle == "Undo")
		#expect(!workspace.canUndo)
		let month = Month(year: 2026, month: 11)
		#expect(await workspace.perform(.setBudget(month: month, categoryId: "groceries", amount: 50_000)))
		#expect(await workspace.perform(.holdForNextMonth(month: month, amount: 1_000)))
		#expect(workspace.undoMenuTitle == "Undo Hold for Next Month")
		await workspace.undo()
		#expect(workspace.undoMenuTitle == "Undo Set Budget")
		#expect(workspace.redoMenuTitle == "Redo Hold for Next Month")
		await workspace.undo()
		#expect(workspace.undoMenuTitle == "Undo")
		#expect(workspace.redoMenuTitle == "Redo Set Budget")
		#expect(!workspace.canUndo && workspace.canRedo)
	}

	@Test func aTransferIsMoveMoneyAndAPurchaseIsAddTransaction() async {
		let workspace = await workspace()
		func draft(payee: String?, name: String?) -> TransactionDraft {
			TransactionDraft(id: nil, accountId: "checking", date: "2026-11-14", amount: -2_500, payeeId: payee, payeeName: name, categoryId: nil, notes: nil, cleared: false, splits: [])
		}
		#expect(await workspace.perform(.addTransaction(transaction: draft(payee: "to-visa", name: nil))))
		#expect(workspace.undoMenuTitle == "Undo Move Money")
		#expect(await workspace.perform(.addTransaction(transaction: draft(payee: nil, name: "Corner Shop"))))
		#expect(workspace.undoMenuTitle == "Undo Add Transaction")
		await workspace.undo()
		await workspace.undo()
		#expect(workspace.redoMenuTitle == "Redo Move Money")
	}
}
