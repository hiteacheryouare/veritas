import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Answers each read of the bills with the next name in line, and can hold the first one back.
private final class BillsFakeSession: BudgetSession, @unchecked Sendable {
	let canExport = true
	let first = HoldGate()
	@Guarded var names = ["Before", "After"]
	@Guarded var reads = 0

	func overview() async throws -> BudgetOverview {
		BudgetOverview(name: "Household", document: URL(filePath: "/tmp/budget"), readOnly: nil, accountGroups: [])
	}
	func undo() async throws {}
	func redo() async throws {}
	func maintain() async throws {}
	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}
	func perform(_ command: Command) async throws {}

	func bills(today: String) async throws -> [BillSummary] {
		reads += 1
		let read = reads
		if read == 1 { await first.pass() }
		return [BillSummary(
			id: "rent", name: names[min(read, names.count) - 1], payeeId: nil, payeeName: nil, accountId: nil, accountName: nil, categoryId: nil,
			scheduledAmount: -90_000, isIncome: false, flow: .out, autoPost: false, nextDate: "2026-12-01", state: .active, status: .upcoming, isEnded: false,
			draft: nil, customRule: false, filing: .bill, allowedFilings: [.bill, .scheduled]
		)]
	}
}

private final class BillsFakeLibrary: BudgetLibrary, @unchecked Sendable {
	let session: BillsFakeSession
	init(_ session: BillsFakeSession) { self.session = session }

	func newBudgetDirectory() -> URL { URL(filePath: "/tmp/budgets/new") }
	func open(document: URL) async throws -> any BudgetSession { session }
	func importActualZip(_ zip: URL, saveAs document: URL) async throws -> any BudgetSession { session }
	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession { session }
	func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
}

@MainActor
struct BillsLoadOrderTests {
	@Test func aSlowReadFromBeforeAChangeNeverReplacesTheOneAfterIt() async {
		let session = BillsFakeSession()
		let workspace = WorkspaceModel(library: BillsFakeLibrary(session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let model = BillsModel(workspace: workspace)
		session.first.close()
		let slow = Task { await model.load() }
		while session.reads == 0 { await Task.yield() }
		await model.load()
		#expect(model.bills.map(\.name) == ["After"])
		session.first.open()
		await slow.value
		#expect(model.bills.map(\.name) == ["After"])
	}
}
