import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

final class HeldPreviewSession: BudgetSession, @unchecked Sendable {
	let canExport = true
	let readOnly: ReadOnlyKind? = nil
	@Guarded var holdNextPreview: ImportGate?

	func overview() async throws -> BudgetOverview {
		BudgetOverview(name: "Household", directory: URL(filePath: "/tmp/budget"), readOnly: nil, accountGroups: [])
	}
	func undo() async throws {}
	func redo() async throws {}
	func maintain() async throws {}
	func exportActualZip(to destination: URL) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}
	func importPreview(_ request: ImportRequest) async throws -> ImportPreview { throw FfiError.Cancelled }

	func csvMapper(_ request: CsvMapperRequest) async throws -> CsvMapperView {
		let mapping = CsvMapping(
			delimiter: .comma, hasHeader: true, skipFirst: 0, skipLast: 0, roles: [.date, .payee, .amount], dateFormat: .yearMonthDay,
			decimalMark: .automatic, reverseSigns: false, tagSeparator: .comma, preset: nil
		)
		return CsvMapperView(
			needsDelimiter: false, rawLines: [], mapping: mapping, columns: ["Date", "Description", "Amount"], sampleCells: [],
			records: 1, proposal: .generic, preset: nil, expectedMismatch: nil, savedMatches: [], problems: [],
			date: CsvDatePreview(candidates: [.yearMonthDay], proof: .proven(format: .yearMonthDay), samples: []),
			sample: [], unreadable: 0, refusalSamples: [], moneyIn: 0, moneyOut: 450, notices: [], balance: nil, tagSamples: [],
			chooseDecimalMark: false, ready: true
		)
	}

	func csvImportPreview(_ request: CsvImportRequest, choices: [ImportChoice]) async throws -> CsvImportPreview {
		if let gate = holdNextPreview {
			holdNextPreview = nil
			await gate.wait()
		}
		let row = ImportPreviewRow(
			index: 0, date: "2026-11-26", amount: -450, payee: "Corner Cafe", notes: nil, splitLines: 0, status: .new,
			defaultAction: .add, allowedActions: [.skip, .add]
		)
		return CsvImportPreview(
			provider: "csv",
			summary: CsvSummary(
				rowsInFile: 1, added: 1, importedBefore: 0, repeatedIds: 0, matchedLeftOut: 0, linked: 0, notSelected: 0, notImported: 0,
				moneyIn: 0, moneyOut: 450
			),
			losses: [], warnings: [], accounts: [], categories: [], rows: [CsvPreviewRow(account: 0, row: row)], ledgerBalance: nil,
			categoriesNote: nil
		)
	}
}

final class HeldPreviewLibrary: BudgetLibrary, @unchecked Sendable {
	let session = HeldPreviewSession()
	func newBudgetDirectory() -> URL { URL(filePath: "/tmp/budgets/new") }
	func open(directory: URL) async throws -> any BudgetSession { session }
	func importActualZip(_ zip: URL, into directory: URL) async throws -> any BudgetSession { session }
	func createBudget(_ budget: NewBudget, into directory: URL) async throws -> any BudgetSession { session }
	func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
}

@MainActor
struct CsvImportModelTests {
	@Test func aPreviewThatLandsAfterANewerChangeStaysStale() async throws {
		let library = HeldPreviewLibrary()
		let workspace = WorkspaceModel(library: library, format: MoneyFormat())
		await workspace.reopen(directory: URL(filePath: "/tmp/budget"))
		let model = CsvImportModel(
			workspace: workspace, file: Data("Date,Description,Amount\n".utf8), fileName: "bank.csv",
			source: .bank(accountID: "checking", accountName: "Checking"), today: "2026-12-01", debounce: .seconds(60)
		)
		await model.load()
		await model.continueFromMapper()
		let row = try #require(model.needsChoice.first?.row)

		let gate = ImportGate()
		library.session.holdNextPreview = gate
		let recount = Task { await model.continueFromMapper() }
		for _ in 0..<500 where !gate.isWaiting { try? await Task.sleep(for: .milliseconds(10)) }
		try #require(gate.isWaiting)
		model.choose(.skip, for: row)
		#expect(model.isStale)

		gate.open()
		await recount.value
		#expect(model.isStale)
	}
}
