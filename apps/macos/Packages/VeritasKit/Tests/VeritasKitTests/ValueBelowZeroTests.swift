import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

final class BelowZeroSession: BudgetSession, @unchecked Sendable {
	let canExport = true
	@Guarded var asked: [String] = []
	@Guarded var failure: FfiError?
	let prompts: [ValueBelowZero]

	init(prompts: [ValueBelowZero]) { self.prompts = prompts }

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
	func valueBelowZero(_ transactionID: String) async throws -> [ValueBelowZero] {
		asked.append(transactionID)
		if let failure { throw failure }
		return prompts
	}
	func assetValueStatus(_ accountID: String, today: String) async throws -> AssetValueStatus {
		AssetValueStatus(accountId: accountID, accountName: "Car", eligible: true, cadence: .off, latestValue: 4_200_000, latestDate: "2028-01-31", dueDate: nil, overdue: false, badge: nil)
	}
}

final class BelowZeroLibrary: BudgetLibrary, @unchecked Sendable {
	let session: BelowZeroSession
	init(session: BelowZeroSession) { self.session = session }
	func newBudgetDirectory() -> URL { URL(filePath: "/tmp/budgets/new") }
	func open(document: URL) async throws -> any BudgetSession { session }
	func importActualZip(_ zip: URL, saveAs document: URL) async throws -> any BudgetSession { session }
	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession { session }
	func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
}

private let car = ValueBelowZero(accountId: "car", date: "2028-02-10", message: "This leaves Car below 0. What is it worth after this move? Enter 0 if it's gone.")
private let house = ValueBelowZero(accountId: "house", date: "2028-02-10", message: "This leaves House below 0. What is it worth after this move? Enter 0 if it's gone.")

private func draft(id: String?) -> TransactionDraft {
	TransactionDraft(id: id, accountId: "car", date: "2028-02-10", amount: -4_500_000, payeeId: nil, payeeName: nil, categoryId: nil, notes: nil, cleared: false, splits: [])
}

/// VAL-8.4: after a saved row leaves a valued account below 0, the workspace
/// asks about each account in turn, and "Update value…" opens the sheet dated the row's date.
@MainActor
struct ValueBelowZeroTests {
	func workspace(_ prompts: [ValueBelowZero]) async -> (WorkspaceModel, BelowZeroSession) {
		let session = BelowZeroSession(prompts: prompts)
		let workspace = WorkspaceModel(library: BelowZeroLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		return (workspace, session)
	}

	@Test func anAddedOrEditedRowAsksAboutEachAccountInTurn() async {
		let (workspace, session) = await workspace([car, house])
		#expect(await workspace.perform(.addTransaction(transaction: draft(id: "sale"))))
		#expect(session.asked == ["sale"])
		#expect(workspace.valuesBelowZero == [car, house])
		workspace.dismissValueBelowZero()
		#expect(workspace.valuesBelowZero == [house])
		workspace.dismissValueBelowZero()
		#expect(workspace.valuesBelowZero.isEmpty)

		#expect(await workspace.perform(.editTransaction(transactionId: "sale", transaction: draft(id: nil)), inline: { _ in }))
		#expect(session.asked == ["sale", "sale"])
		#expect(workspace.valuesBelowZero.count == 2)
	}

	@Test func aFailedCheckAfterASavedRowIsShown() async {
		let (workspace, session) = await workspace([car])
		session.failure = .Invalid(message: "That amount is too large.")
		#expect(await workspace.perform(.addTransaction(transaction: draft(id: "sale"))), "the row is saved")
		#expect(workspace.valuesBelowZero.isEmpty)
		#expect(workspace.alert == ErrorAlert(title: "We couldn't check the account's value", message: "That amount is too large."))
	}

	@Test func aDuplicateAsksAboutTheCopy() async {
		let (workspace, session) = await workspace([car])
		#expect(await workspace.perform(.duplicateTransaction(transactionId: "sale", newId: "sale-copy")))
		#expect(session.asked == ["sale-copy"])
		#expect(workspace.valuesBelowZero == [car])
	}

	@Test func otherCommandsAskNothing() async {
		let (workspace, session) = await workspace([car])
		#expect(await workspace.perform(.deleteTransaction(transactionId: "sale")))
		#expect(session.asked.isEmpty)
		#expect(workspace.valuesBelowZero.isEmpty)
	}

	@Test func updateValueOpensTheSheetDatedTheRowsDate() async throws {
		let (workspace, _) = await workspace([car])
		await workspace.updateValue(after: car)
		let editor = try #require(workspace.belowZeroEditor)
		#expect(editor.accountID == "car")
		#expect(editor.title == "Update value: Car")
		#expect(editor.dateText == "2028-02-10")
	}
}
