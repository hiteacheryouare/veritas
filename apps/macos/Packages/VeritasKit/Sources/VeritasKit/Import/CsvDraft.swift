import Foundation

/// Another app's CSV on its way to a budget of its own. The import works on the budget before it's saved, as it does on
/// an open one, so cancelling leaves nothing behind.
@MainActor
public struct CsvDraft {
	let name: String
	let file: Data
	let budget: any BudgetDraft
	/// The unsaved budget as the import sees it. Its alerts are the window's to show.
	public let desk: WorkspaceModel
	let review: CsvImportModel
}
