import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Save in Loan details while what it's about is still being read. The sheet reads it again with every
/// change and once typing stops, so Save's own read can be overtaken before it has an answer.
@MainActor
struct LoanDetailsOvertakenSaveTests {
	private func opened(_ session: HeldSession) async throws -> LoanDetailsModel {
		let workspace = WorkspaceModel(library: HeldLibrary(session: session), localSettings: InMemoryBudgetSettings())
		await workspace.reopen(document: HeldSession.file)
		let model = LoanDetailsModel(workspace: workspace, accountID: "loan", accountName: "Car loan")
		await model.load()
		try #require(model.unpaid.text == "56.49")
		return model
	}

	@Test func saveNeverGoesAheadBeforeTheUnpaidCheckHasAnAnswer() async throws {
		let session = HeldSession(), model = try await opened(session)
		session.held.isHolding = true
		model.unpaid.type("50.00")
		let save = Task { await model.save() }
		try await session.held.wait(for: 1)
		let typed = Task { await model.refreshPreview() }
		try await session.held.wait(for: 2)
		await session.held.releaseFirst()
		let stopped = Task { await model.settleUnpaid() }
		await session.held.settle()
		while await session.held.releaseFirst() {}
		#expect(await !save.value, "the warning has only just come up")
		await typed.value
		await stopped.value
		#expect(model.unpaidLower == 649 && session.commands.isEmpty)

		session.held.isHolding = false
		#expect(await model.save(), "it has been read: \(model.problem ?? "")")
		#expect(session.commands.count == 1)
	}

	@Test func anOvertakenReadWaitsForTheOneThatTookItsPlace() async throws {
		let session = HeldSession(), model = try await opened(session)
		session.held.isHolding = true
		model.unpaid.type("50.00")
		let settled = Task {
			await model.settleUnpaid()
			return model.unpaidLower
		}
		try await session.held.wait(for: 1)
		let typed = Task { await model.refreshPreview() }
		try await session.held.wait(for: 2)
		while await session.held.releaseFirst() {}
		#expect(await settled.value == 649)
		await typed.value
	}
}

private final class HeldSession: BudgetSession, @unchecked Sendable {
	static let file = URL(filePath: "/tmp/held.veritas")
	let canExport = true
	let held: HeldReads
	@Guarded var commands: [Command] = []

	@MainActor init() { held = HeldReads() }

	func overview() async throws -> BudgetOverview { BudgetOverview(name: "Held", document: Self.file, readOnly: nil, accountGroups: []) }
	func undo() async throws {}
	func redo() async throws {}
	func maintain() async throws {}
	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}
	func perform(_ command: Command) async throws { commands.append(command) }

	func loanDetails(_ accountID: String, today: String) async throws -> LoanDetailsForm {
		LoanDetailsForm(
			details: LoanDetails(
				rateE8: 7_250_000, paying: .yes(firstPayment: nil), payment: nil, paymentDay: nil, lender: nil, method: .daily, checkMonths: 12,
				lastPayment: "2026-10-12", firstDue: nil, unpaid: 5_649, bill: .leave
			),
			isOn: true, hasPayment: true, bill: nil, since: "2026-10-12", inBalance: LoanUnpaidInBalance(interest: 5_649, more: nil, neverPaid: nil)
		)
	}

	func loanDetailsPreview(_ accountID: String, details: LoanDetails, today: String) async throws -> LoanDetailsPreview {
		await held.arrive()
		let more = 5_649 - (details.unpaid ?? 0)
		return LoanDetailsPreview(
			addsThrough: nil, adds: nil, payments: [], changes: nil, inBalance: LoanUnpaidInBalance(interest: 5_649, more: more > 0 ? more : nil, neverPaid: nil)
		)
	}
}

private struct HeldLibrary: BudgetLibrary {
	let session: HeldSession
	func newBudgetDirectory() -> URL { URL(filePath: "/tmp/budgets/new") }
	func open(document: URL) async throws -> any BudgetSession { session }
	func importActualZip(_ zip: URL, saveAs document: URL) async throws -> any BudgetSession { session }
	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession { session }
	func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
}
