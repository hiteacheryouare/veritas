import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// A rate or a stretch whose answer comes back after something else changed.
@MainActor
struct InterestReadsTests {
	private let session = InterestReadsSession()
	private let workspace: WorkspaceModel

	init() async {
		workspace = WorkspaceModel(library: InterestReadsLibrary(session: session), format: MoneyFormat())
		await workspace.openDocument(session.file)
	}

	/// The warning is about the dates it was asked for, and neither shows nor saves for others.
	@Test func otherDatesDropWhatWasReadForTheLastOnes() async throws {
		try #require(workspace.phase == .open)
		let rates = InterestRatesModel(workspace: workspace, accountID: "carloan", accountName: "Car loan", isLoan: true, canForgive: true)
		for overlap in [LoanStretchOverlap(transactionId: "p", date: "2026-05-16", interest: 5_000, built: 2_000, countedTwice: 3_000), nil] {
			session.overlap = overlap
			let editor = rates.edit(LoanStretch(from: "2026-02-01", until: "2026-04-30", chargedFrom: nil, reason: .notPaying))
			let saving = Task { await rates.save(editor) }
			await eventually { session.isReadingOverlap }
			editor.until = try #require(CivilDate.date("2026-03-31"))
			editor.datesChanged()
			session.isReadingOverlap = false
			#expect(!(await saving.value))
			#expect(editor.overlap == nil && session.performed == 0)
		}
		await workspace.closeBudget()
	}

	@Test func aFoundRateSavesOnlyWhatItSaidItAdds() async throws {
		let october = LoanInterestToAdd(first: "2026-10-31", last: "2026-10-31", total: 4_000)
		session.adds = october
		let find = FindRateModel(workspace: workspace, accountID: "carloan", accountName: "Car loan", isLoan: true, balance: 900_000, finding: nil)
		await find.workOut()
		#expect(find.adds == october, "\(find.step) \(find.problem ?? "")")

		session.adds?.total = 4_100
		#expect(!(await find.use()) && session.performed == 0, "nobody was told of the new total")
		#expect(find.adds?.total == 4_100 && find.review == nil)
		#expect(await find.use() && session.performed == 1)
		await workspace.closeBudget()
	}

	/// A payment can come in, or midnight pass, after the figure was checked and before it is saved.
	@Test func aFigureThatMovesAsItIsSavedStopsTheSaveToo() async throws {
		let october = LoanInterestToAdd(first: "2026-10-31", last: "2026-10-31", total: 4_000)
		session.adds = october
		let find = FindRateModel(workspace: workspace, accountID: "carloan", accountName: "Car loan", isLoan: true, balance: 900_000, finding: nil)
		await find.workOut()
		session.movesAsItSaves = true
		#expect(!(await find.use()) && session.performed == 0)
		#expect(find.adds?.total == 4_100 && find.problem == nil, "the new line says it")
		#expect(await find.use() && session.performed == 1)

		let rates = InterestRatesModel(workspace: workspace, accountID: "carloan", accountName: "Car loan", isLoan: true, canForgive: true)
		let editor = rates.edit(LoanStretch(from: "2026-02-01", until: "2026-04-30", chargedFrom: nil, reason: .notPaying))
		await rates.refreshAdds(editor)
		session.movesAsItSaves = true
		#expect(!(await rates.save(editor, usingBuilt: false)) && session.performed == 1)
		#expect(editor.adds?.total == 4_200 && editor.problem == nil)
		#expect(await rates.save(editor, usingBuilt: false) && session.performed == 2)
		await workspace.closeBudget()
	}

	/// The list of changes names every entry, so the line under the rate would say it twice.
	@Test func aFoundRateThatChangesEntriesOpensTheListInstead() async throws {
		session.adds = LoanInterestToAdd(first: "2026-10-31", last: "2026-10-31", total: 4_000)
		session.changes = InterestChanges(changed: [], added: [], removed: [InterestFigure(date: "2026-09-30", amount: 1_000)], kept: [], net: -1_000, payments: [])
		let find = FindRateModel(workspace: workspace, accountID: "carloan", accountName: "Car loan", isLoan: true, balance: 900_000, finding: nil)
		await find.workOut()
		#expect(find.found != nil && find.adds == nil)
		#expect(!(await find.use()))
		#expect(find.review?.changes == session.changes && session.performed == 0)
		await workspace.closeBudget()
	}
}

private final class InterestReadsSession: BudgetSession, @unchecked Sendable {
	let canExport = true
	let file = URL(filePath: "/tmp/Household.veritas")
	@Guarded var adds: LoanInterestToAdd?
	@Guarded var changes: InterestChanges?
	@Guarded var overlap: LoanStretchOverlap?
	@Guarded var isReadingOverlap = false
	@Guarded var performed = 0
	@Guarded var movesAsItSaves = false

	func overview() async throws -> BudgetOverview { BudgetOverview(name: "Household", document: file, readOnly: nil, accountGroups: []) }
	func undo() async throws {}
	func redo() async throws {}
	func maintain() async throws {}
	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}
	func perform(_ command: Command) async throws {
		if movesAsItSaves {
			movesAsItSaves = false
			adds?.total += 100
		}
		if case .interest(_, _, _, .adds(let said)?) = command, said != adds { throw FfiError.Invalid(message: "This loan changed.") }
		performed += 1
	}

	func findInterestRate(_ accountID: String, reading: InterestReading, today: String) async throws -> InterestAnswer {
		.rate(interest: 4_000, rate: FoundInterestRate(rateE8: 6_800_000, basis: .interestRate, method: .daily, isHigh: false))
	}
	func interestChanges(_ command: InterestCommand, today: String) async throws -> InterestChanges? { changes }
	func interestToAdd(_ command: InterestCommand, today: String) async throws -> LoanInterestToAdd? { adds }
	func loanStretchOverlap(_ accountID: String, old: String?, stretch: LoanStretch?, today: String) async throws -> LoanStretchOverlap? {
		isReadingOverlap = true
		await eventually { !isReadingOverlap }
		return overlap
	}
}

private struct InterestReadsLibrary: BudgetLibrary {
	let session: InterestReadsSession
	func newBudgetDirectory() -> URL { session.file }
	func open(document: URL) async throws -> any BudgetSession { session }
	func importActualZip(_ zip: URL, saveAs document: URL) async throws -> any BudgetSession { session }
	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession { session }
	func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
}
