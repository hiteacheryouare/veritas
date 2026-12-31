import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// The one notice for auto-posted transactions and interest that couldn't be added.
@MainActor
struct UnaddedEntriesTests {
	nonisolated private static let failed = InterestProblem.failed(message: "disk I/O error")
	nonisolated private static let loan = InterestProblem.skipped(accountId: "carloan", accountName: "Car loan")

	private struct Case: Sendable, CustomTestStringConvertible {
		let bills: String?
		let interest: InterestProblem?
		let words: String
		let page: Destination
		let showPage: String
		var testDescription: String { words }
	}

	nonisolated private static let bills = "We couldn't add the transactions that are due. Your balances may be missing some of them. We'll try again every few minutes while this budget is open."
	nonisolated private static let cases = [
		Case(bills: "locked", interest: nil, words: bills, page: .screen(.bills), showPage: "Show Bills"),
		Case(bills: "locked", interest: loan, words: bills, page: .screen(.bills), showPage: "Show Bills"),
		Case(
			bills: "locked", interest: failed,
			words: "We couldn't add the transactions and interest that are due. Your balances may be missing some of them. We'll try again every few minutes while this budget is open.",
			page: .screen(.bills), showPage: "Show Bills"
		),
		Case(
			bills: nil, interest: failed,
			words: "We couldn't add the interest that's due. Your balances may be missing some of it. We'll try again every few minutes while this budget is open.",
			page: .screen(.accounts), showPage: "Show Accounts"
		),
		Case(
			bills: nil, interest: loan,
			words: "We aren't adding interest to Car loan because one of its amounts is too large for us to work with. Look through its transactions for one that was typed or imported wrong.",
			page: .account(id: "carloan"), showPage: "Show Account"
		)
	]

	@Test(arguments: cases)
	private func whatFailedMostIsWhatItSays(_ wanted: Case) throws {
		let unadded = try #require(UnaddedEntries(scheduleProblem: wanted.bills, interestProblem: wanted.interest))
		#expect(unadded.words == wanted.words)
		#expect(unadded.page == wanted.page)
		#expect(unadded.showPage == wanted.showPage)
	}

	@Test func nothingIsSaidWhenEverythingWasAdded() {
		#expect(UnaddedEntries(scheduleProblem: nil, interestProblem: nil) == nil)
	}

	@Test func closedForTheDayItComesBackWhenSomethingElseFailsOrOnceItWorked() async throws {
		let session = UnaddedSession()
		session.interest = Self.loan
		let workspace = WorkspaceModel(library: UnaddedLibrary(session: session), format: MoneyFormat(), maintenanceInterval: .seconds(3600), checkingInterval: .seconds(3600))
		await workspace.openDocument(session.file)
		try #require(workspace.phase == .open)
		func isHidden() throws -> Bool {
			let words = try #require(workspace.overview?.unaddedEntries).words
			return workspace.dismissals.hides(NoticeDismissals.schedules, saying: words)
		}
		let words = try #require(workspace.overview?.unaddedEntries).words
		workspace.dismissals.dismiss(NoticeDismissals.schedules, saying: words, lasts: .untilItChanges)
		await workspace.refresh()
		#expect(try isHidden(), "the same account still can't be worked out")

		session.interest = .skipped(accountId: "boat", accountName: "Boat loan")
		await workspace.refresh()
		#expect(try !isHidden(), "another account is news")
		session.interest = Self.loan
		session.schedule = "locked"
		await workspace.refresh()
		#expect(try !isHidden(), "so is a bill")

		session.schedule = nil
		await workspace.refresh()
		#expect(try isHidden())
		session.interest = nil
		await workspace.refresh()
		#expect(workspace.overview?.unaddedEntries == nil)
		session.interest = Self.loan
		await workspace.refresh()
		#expect(try !isHidden(), "it worked in between")
		await workspace.closeBudget()
	}
}

private final class UnaddedSession: BudgetSession, @unchecked Sendable {
	let canExport = true
	let file = URL(filePath: "/tmp/Household.veritas")
	@Guarded var schedule: String?
	@Guarded var interest: InterestProblem?

	func overview() async throws -> BudgetOverview {
		BudgetOverview(name: "Household", document: file, readOnly: nil, accountGroups: [], scheduleProblem: schedule, interestProblem: interest)
	}
	func undo() async throws {}
	func redo() async throws {}
	func maintain() async throws {}
	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}
	func perform(_ command: Command) async throws {}
}

private struct UnaddedLibrary: BudgetLibrary {
	let session: UnaddedSession
	func newBudgetDirectory() -> URL { session.file }
	func open(document: URL) async throws -> any BudgetSession { session }
	func importActualZip(_ zip: URL, saveAs document: URL) async throws -> any BudgetSession { session }
	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession { session }
	func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
}
