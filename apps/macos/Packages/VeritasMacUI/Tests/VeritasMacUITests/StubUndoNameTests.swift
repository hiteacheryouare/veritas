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
}
