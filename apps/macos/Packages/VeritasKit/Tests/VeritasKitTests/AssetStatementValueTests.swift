import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

final class StatementFakeSession: BudgetSession, @unchecked Sendable {
	let canExport = true
	@Guarded var found: AssetStatementValue

	init(found: AssetStatementValue) { self.found = found }

	func overview() async throws -> BudgetOverview {
		BudgetOverview(name: "Household", document: URL(filePath: "/tmp/budget"), readOnly: nil, accountGroups: [])
	}
	func undo() async throws {}
	func redo() async throws {}
	func maintain() async throws {}
	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}
	func assetStatementValue(_ accountID: String, file: Data, today: String) async throws -> AssetStatementValue { found }
}

final class StatementFakeLibrary: BudgetLibrary, @unchecked Sendable {
	let session: StatementFakeSession
	init(session: StatementFakeSession) { self.session = session }
	func newBudgetDirectory() -> URL { URL(filePath: "/tmp/budgets/new") }
	func open(document: URL) async throws -> any BudgetSession { session }
	func importActualZip(_ zip: URL, saveAs document: URL) async throws -> any BudgetSession { session }
	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession { session }
	func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
}

/// VAL-10.1 in the update sheet: a statement fills the value and date, and one
/// whose value is below 0 leaves the value empty and says why.
@MainActor
struct AssetStatementValueTests {
	func editor(_ found: AssetStatementValue) async -> AssetValueEditorModel {
		let workspace = WorkspaceModel(library: StatementFakeLibrary(session: StatementFakeSession(found: found)), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		return AssetValueEditorModel(workspace: workspace, accountID: "brokerage", accountName: "Brokerage", editing: nil, today: "2028-04-02")
	}

	@Test func aStatementFillsTheValueAndDate() async {
		let editor = await editor(AssetStatementValue(date: "2028-03-31", value: 1_075_001, replacesLine: nil, unchanged: false, shortLine: nil, belowZeroLine: nil))
		await editor.useStatement(Data())
		#expect(editor.amount.text == "10,750.01")
		#expect(editor.dateText == "2028-03-31")
		#expect(editor.statementLine == nil)
	}

	@Test func aStatementBelowZeroLeavesTheValueEmptyAndSaysWhy() async {
		let line = "This statement's value is -200.00, which is below 0, so it isn't recorded. Its deposits and withdrawals can still be imported."
		let editor = await editor(AssetStatementValue(date: "2028-03-31", value: nil, replacesLine: nil, unchanged: false, shortLine: nil, belowZeroLine: line))
		await editor.useStatement(Data())
		#expect(editor.amount.text.isEmpty)
		#expect(editor.statementLine == line)
		#expect(editor.problem == nil)
	}
}
