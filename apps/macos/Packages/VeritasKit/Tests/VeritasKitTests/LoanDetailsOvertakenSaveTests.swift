import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Save in Loan details while what it's about is still being read. The sheet reads it again with every
/// change and once typing stops, so Save's own read can be overtaken before it has an answer.
@MainActor
struct LoanDetailsOvertakenSaveTests {
	private func workspace(_ session: HeldSession) async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: HeldLibrary(session: session), localSettings: InMemoryBudgetSettings())
		await workspace.reopen(document: HeldSession.file)
		return workspace
	}

	/// The dialog reads what saving would do as it opens, before anything is typed.
	private func saves(
		_ changes: KeyValuePairs<String, @MainActor @Sendable (LoanDetailsModel) async throws -> Void>, in session: HeldSession, _ opening: LoanDetailsModel.Opening = .asIs,
		having: (LoanDetailsModel) -> Void = { _ in }
	) async throws {
		try await savesEachChange(changes, open: {
			let model = LoanDetailsModel(workspace: await workspace(session), accountID: "loan", accountName: "Car loan", opening: opening, reader: FakeAmounts.reader)
			await model.load()
			having(model)
			await model.settleUnpaid()
			try #require(model.preview != nil)
			return model
		}, lines: { $0.linesToRead }, save: { await $0.save(having: $1) }) { session.commands.map { "\($0)" } }
	}

	@Test func everyFieldOfALoanBeingPaidIsSavedAfterTheCheck() async throws {
		let session = HeldSession()
		try await saves([
			"lender": { $0.lender = "Harbor Credit Union" }, "payment": { $0.payment.type("420.00") }, "payment day": { $0.paymentDay = 15 },
			"unpaid": { $0.unpaid.type("60.00") }, "less unpaid": { $0.unpaid.type("50.00") }, "how it's worked out": { $0.method = .monthly }, "how often to check": { $0.checkMonths = 3 },
			"last payment": { $0.lastPayment = try day("2026-09-12") }, "what the balance includes": { $0.includesInterest = true }, "not being paid": { $0.isPaying = false }
		], in: session)

		session.form.details.rateE8 = nil
		(session.form.details.lastPayment, session.form.hasPayment, session.form.details.method) = (nil, false, .monthly)
		try await saves(["rate": { $0.rateText = "7" }, "a rate above 100%": { $0.rateText = "425" }, "first due": { $0.firstDue = try day("2026-10-20") }], in: session)
	}

	@Test func everyFieldOfALoanNobodyIsPayingIsSavedAfterTheCheck() async throws {
		let session = HeldSession()
		session.form.bill = LoanDetailsBill(billId: "bill", isPaused: false, amount: 41_200, date: "2026-12-12")
		try await saves([
			"the bill": { $0.switchesBill = false }, "since": { $0.notPayingSince = try day("2026-11-02") }, "interest": { $0.isBuilding = false },
			"charged as it's added": { $0.charging = .asAdded }, "charged from": { $0.charging = .from; $0.chargedFrom = try day("2026-11-20") }, "lender": { $0.lender = "Harbor Credit Union" }
		], in: session, .notPaying)
		try await saves(["starts again": { $0.startsAgain = try day("2027-06-01") }, "the rate after": { $0.rateText = "8" }], in: session, .notPaying) { $0.isBuilding = false }
		try await saves(["the day it was charged from": { $0.chargedFrom = try day("2026-11-20") }], in: session, .notPaying) { $0.charging = .from }

		session.form.details.paying = .no(since: "2026-10-13", isBuilding: true, startsAgain: nil, chargedOnAdded: .notYet)
		session.form.bill?.isPaused = true
		try await saves(["first payment": { $0.firstPayment = try day("2027-02-01") }, "the bill": { $0.switchesBill = false }], in: session, .payingAgain(date: "2027-01-12"))
	}

	/// Interest can be added while the dialog is open, and then what it said it adds isn't what it would.
	@Test func whatItAddsIsReadAgainWhenTheLoanMovedOn() async throws {
		let session = HeldSession(), model = try await opened(session)
		let read = model.linesToRead
		session.adds = LoanInterestToAdd(first: "2026-10-31", last: "2026-10-31", total: 4_000)
		await model.workspace.perform(.renameCategory(categoryId: "interest", name: "Loan interest"))
		let written = session.commands.count
		#expect(await !model.save(having: read) && session.commands.count == written)
		#expect(model.problem == InterestWords.movedOn && model.linesToRead.newLines(since: read).count == 1)
		#expect(await model.save(having: model.linesToRead) && session.commands.count == written + 1 && model.problem == nil)
	}

	private func opened(_ session: HeldSession) async throws -> LoanDetailsModel {
		let model = LoanDetailsModel(workspace: await workspace(session), accountID: "loan", accountName: "Car loan")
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

	@Guarded var form = LoanDetailsForm(
		details: LoanDetails(
			rateE8: 7_250_000, paying: .yes(firstPayment: nil), payment: nil, paymentDay: nil, lender: nil, method: .daily, checkMonths: 12,
			lastPayment: "2026-10-12", firstDue: nil, unpaid: 5_649, bill: .leave
		),
		isOn: true, hasPayment: true, bill: nil, since: "2026-10-12", inBalance: LoanUnpaidInBalance(interest: 5_649, more: nil, neverPaid: nil)
	)
	@Guarded var adds: LoanInterestToAdd?
	func loanDetails(_ accountID: String, today: String) async throws -> LoanDetailsForm { form }

	func loanDetailsPreview(_ accountID: String, details: LoanDetails, today: String) async throws -> LoanDetailsPreview {
		await held.arrive()
		let more = 5_649 - (details.unpaid ?? 0)
		return LoanDetailsPreview(
			addsThrough: nil, adds: adds, payments: [], changes: nil, inBalance: LoanUnpaidInBalance(interest: 5_649, more: more > 0 ? more : nil, neverPaid: nil)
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
