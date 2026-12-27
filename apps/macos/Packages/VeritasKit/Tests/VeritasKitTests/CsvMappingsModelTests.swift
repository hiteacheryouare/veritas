import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

final class MappingsFakeSession: BudgetSession, @unchecked Sendable {
	let canExport = true
	let readOnly: ReadOnlyKind?
	@Guarded var unreadable = false
	@Guarded var discarded = 0

	init(readOnly: ReadOnlyKind? = nil) { self.readOnly = readOnly }

	func overview() async throws -> BudgetOverview {
		BudgetOverview(name: "Household", document: URL(filePath: "/tmp/budget"), readOnly: readOnly, accountGroups: [])
	}
	func undo() async throws {}
	func redo() async throws {}
	func maintain() async throws {}
	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}
	func perform(_ command: Command) async throws {}
	func importPreview(_ request: ImportRequest) async throws -> ImportPreview { throw FfiError.Cancelled }
	func csvMappingsUnreadable() async throws -> Bool { unreadable }
	func discardUnreadableCsvMappings() async throws {
		discarded += 1
		unreadable = false
	}
}

final class MappingsFakeLibrary: BudgetLibrary, @unchecked Sendable {
	let session: MappingsFakeSession
	init(session: MappingsFakeSession) { self.session = session }
	func newBudgetDirectory() -> URL { URL(filePath: "/tmp/budgets/new") }
	func open(document: URL) async throws -> any BudgetSession { session }
	func importActualZip(_ zip: URL, saveAs document: URL) async throws -> any BudgetSession { session }
	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession { session }
	func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
}

@MainActor
struct CsvMappingsModelTests {
	private func model(_ session: MappingsFakeSession) async -> CsvMappingsModel {
		let workspace = WorkspaceModel(library: MappingsFakeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		return CsvMappingsModel(workspace: workspace)
	}

	private func mapping(_ roles: [CsvRole?]) -> CsvMapping {
		CsvMapping(
			delimiter: .comma, hasHeader: true, skipFirst: 0, skipLast: 0, roles: roles, dateFormat: .yearMonthDay, decimalMark: .automatic,
			reverseSigns: false, tagSeparator: .comma, preset: nil
		)
	}

	@Test func anUnreadableValueIsShownAsNoMappingsAndCanBeDiscarded() async {
		let session = MappingsFakeSession()
		session.unreadable = true
		let model = await model(session)
		await model.load()
		#expect(model.mappings.isEmpty)
		#expect(model.isUnreadable)
		#expect(model.problem == nil)
		await model.discardUnreadable()
		#expect(session.discarded == 1)
		#expect(!model.isUnreadable)
	}

	@Test func aReadOnlyBudgetCannotDiscardOrEdit() async {
		let session = MappingsFakeSession(readOnly: .trackingBudget)
		session.unreadable = true
		let model = await model(session)
		await model.load()
		#expect(model.isReadOnly)
		await model.discardUnreadable()
		#expect(session.discarded == 0)
	}

	@Test func reverseTheSignsBelongsToTheSingleAmountLayoutOnly() {
		#expect(mapping([.date, .payee, .amount]).hasSingleAmount)
		#expect(!mapping([.date, .payee, .debit, .credit]).hasSingleAmount)
		#expect(!mapping([.date, .payee, .amount, .direction]).hasSingleAmount)
		#expect(!mapping([.date, .payee]).hasSingleAmount)
	}

	@Test func aTextFileIsACsvUnlessItOpensLikeAnOfxOrQifFile() {
		let ofx = Data("OFXHEADER:100\nDATA:OFXSGML\n<OFX>".utf8)
		let qif = Data("!Type:Bank\nD1/5/26\nT-4.00\n^".utf8)
		let table = Data("Date,Payee,Amount\n2026-01-05,Cafe,-4.00".utf8)
		#expect(!CsvWords.isCsvFile(ofx, named: "download.txt"))
		#expect(!CsvWords.isCsvFile(qif, named: "download.TXT"))
		#expect(CsvWords.isCsvFile(table, named: "download.txt"))
		#expect(CsvWords.isCsvFile(table, named: "download.csv"))
		#expect(CsvWords.isCsvFile(ofx, named: "download.csv"), "a .csv is the mapper's, whatever it opens with")
		#expect(!CsvWords.isCsvFile(ofx, named: "download.ofx"))
	}
}
