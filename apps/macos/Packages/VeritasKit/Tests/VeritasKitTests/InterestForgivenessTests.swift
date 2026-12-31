import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// A loan whose unpaid interest is forgiven, when whether it can be is what couldn't be read (INT-4.11).
@MainActor
struct InterestForgivenessTests {
	private func workspace(_ session: ForgivingSession) async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: OneLoanLibrary(session: session), localSettings: InMemoryBudgetSettings())
		await workspace.reopen(document: ForgivingSession.file)
		return workspace
	}

	private func saveANewRate(_ page: AccountInterestModel, _ session: ForgivingSession) async throws -> InterestRateDraft {
		let editor = page.rateEditor()
		editor.rateText = "5.25"
		try #require(await editor.save(), "\(editor.problem ?? "")")
		guard case .interest(.setRate(_, let draft), _, _, _)? = session.commands.last else {
			throw FfiError.Invalid(message: "no rate was saved")
		}
		return draft
	}

	@Test func aNewRateKeepsForgivingWhatWasntRead() async throws {
		let session = ForgivingSession()
		let workspace = await workspace(session)
		let page = AccountInterestModel(workspace: workspace, accountID: "loan")
		await page.load()
		#expect(page.isLoan && page.canForgive == nil)
		#expect(page.rateEditor().canForgive == nil, "the popover doesn't offer what it can't tell")
		#expect(try await saveANewRate(page, session).forgivesUnpaid)
	}

	@Test func aFailedReadKeepsTheLastAnswer() async throws {
		let session = ForgivingSession()
		session.method = .daily
		let workspace = await workspace(session)
		let page = AccountInterestModel(workspace: workspace, accountID: "loan")
		await page.load()
		#expect(page.canForgive == true)
		session.method = nil
		await page.load()
		#expect(page.canForgive == true)
	}

	@Test func aLoanCountedByTheMonthForgivesNothing() async throws {
		let session = ForgivingSession()
		session.method = .monthly
		let workspace = await workspace(session)
		let page = AccountInterestModel(workspace: workspace, accountID: "loan")
		await page.load()
		#expect(page.canForgive == false)
		#expect(try await !saveANewRate(page, session).forgivesUnpaid)
	}
}

private final class ForgivingSession: BudgetSession, @unchecked Sendable {
	static let file = URL(filePath: "/tmp/forgiving.veritas")
	let canExport = true
	@Guarded var commands: [Command] = []
	/// `nil` when the loan's details can't be read.
	@Guarded var method: LoanInterestMethod?

	func overview() async throws -> BudgetOverview { BudgetOverview(name: "Forgiving", document: Self.file, readOnly: nil, accountGroups: []) }
	func undo() async throws {}
	func redo() async throws {}
	func maintain() async throws {}
	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}
	func perform(_ command: Command) async throws { commands.append(command) }

	func accountInterest(_ accountID: String, today: String) async throws -> AccountInterest {
		AccountInterest(
			home: .loan, isOn: true, rate: InterestRate(from: nil, until: nil, rateE8: 6_000_000, basis: .interestRate, forgivesUnpaid: true), nextRate: nil, finding: nil,
			waiting: [], canAdd: InterestAdded(entries: 0, months: 0, month: nil), revised: [], comparison: nil, savings: nil,
			loan: LoanInterest(owed: 900_000, overpaid: nil, withInterest: nil, notPaying: nil, question: nil, wholePayment: nil)
		)
	}

	func loanDetails(_ accountID: String, today: String) async throws -> LoanDetailsForm {
		guard let method else { throw FfiError.Storage(message: "disk I/O error") }
		return LoanDetailsForm(
			details: LoanDetails(
				rateE8: 6_000_000, paying: .yes(firstPayment: nil), payment: nil, paymentDay: nil, lender: nil, method: method, checkMonths: 12,
				lastPayment: nil, firstDue: nil, unpaid: nil, bill: .leave
			),
			isOn: true, hasPayment: true, bill: nil, since: "2026-10-12", inBalance: LoanUnpaidInBalance(interest: 0, more: nil, neverPaid: nil)
		)
	}
}

private struct OneLoanLibrary: BudgetLibrary {
	let session: ForgivingSession
	func newBudgetDirectory() -> URL { URL(filePath: "/tmp/budgets/new") }
	func open(document: URL) async throws -> any BudgetSession { session }
	func importActualZip(_ zip: URL, saveAs document: URL) async throws -> any BudgetSession { session }
	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession { session }
	func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
}
