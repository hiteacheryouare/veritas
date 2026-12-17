import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

final class ImportFakeSession: BudgetSession, @unchecked Sendable {
	let canExport = true
	@Guarded var commands: [Command] = []
	@Guarded var requests: [ImportRequest] = []
	@Guarded var preview: ImportPreview
	@Guarded var failure: FfiError?

	init(preview: ImportPreview) { self.preview = preview }

	func overview() async throws -> BudgetOverview {
		BudgetOverview(name: "Household", document: URL(filePath: "/tmp/budget"), readOnly: nil, accountGroups: [])
	}
	func undo() async throws {}
	func redo() async throws {}
	func maintain() async throws {}
	func exportActualZip(to destination: URL) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}
	func perform(_ command: Command) async throws {
		if let failure { throw failure }
		commands.append(command)
	}
	func importPreview(_ request: ImportRequest) async throws -> ImportPreview {
		requests.append(request)
		if let failure { throw failure }
		return preview
	}
}

final class ImportFakeLibrary: BudgetLibrary, @unchecked Sendable {
	let session: ImportFakeSession
	init(session: ImportFakeSession) { self.session = session }
	func newBudgetDirectory() -> URL { URL(filePath: "/tmp/budgets/new") }
	func open(document: URL) async throws -> any BudgetSession { session }
	func importActualZip(_ zip: URL, saveAs document: URL) async throws -> any BudgetSession { session }
	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession { session }
	func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
}

private func row(_ index: UInt32, _ status: ImportRowStatus, allowed: [ImportRowAction]? = nil, payee: String = "Fernwood Market") -> ImportPreviewRow {
	let defaultAction: ImportRowAction = if case .new = status { .add } else { .skip }
	let fallback: [ImportRowAction] = switch status {
	case .new: [.skip, .add]
	case .matched: [.skip, .add, .attach]
	case .heldBack: [.skip, .add]
	case .duplicate, .notApplied: [.skip]
	}
	return ImportPreviewRow(
		index: index, date: "2026-01-05", amount: -4_599, payee: payee, notes: nil, splitLines: 0,
		status: status, defaultAction: defaultAction, allowedActions: allowed ?? fallback
	)
}

private let existing = ImportExistingRow(transactionId: "typed", date: "2026-01-06", amount: -4_599, payee: nil, notes: "my note", reconciled: false)

private func preview(_ rows: [ImportPreviewRow], currencyMismatch: ImportCurrencyMismatch? = nil, dateOrder: ImportDateOrder? = nil, value: ImportStatementValue? = nil) -> ImportPreview {
	ImportPreview(
		provider: "ofx", statements: [ImportStatement(index: 0, label: "Checking", rows: UInt32(rows.count))], statement: 0, rows: rows,
		losses: [], warnings: [], dateOrderAssumed: dateOrder, ledgerBalance: nil, currencyMismatch: currencyMismatch, startingBalanceDate: nil,
		statementValue: value
	)
}

private func stated(date: String? = "2027-03-31", value: Int64? = 1_100_000) -> ImportStatementValue {
	ImportStatementValue(
		date: date, value: value, replacesLine: nil, unchanged: false,
		movedLine: "Money moved in the file 150.00, recorded 50.00.", summedRows: nil
	)
}

@MainActor
struct ImportTransactionsModelTests {
	func model(_ shown: ImportPreview) async -> (ImportTransactionsModel, ImportFakeSession, WorkspaceModel) {
		let session = ImportFakeSession(preview: shown)
		let workspace = WorkspaceModel(library: ImportFakeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let model = ImportTransactionsModel(
			workspace: workspace, file: Data("file".utf8), fileName: "january.ofx", accountID: "checking", accountName: "Checking", today: "2026-02-01"
		)
		await model.load()
		return (model, session, workspace)
	}

	@Test func newRowsAreAddedAndEverythingElseWaitsForAChoice() async {
		let (model, _, _) = await model(preview([
			row(0, .new), row(1, .new),
			row(2, .matched(existing: existing, others: 0)),
			row(3, .heldBack(reason: .openingBalance)),
			row(4, .duplicate(kind: .alreadyImported)),
			row(5, .notApplied)
		]))
		#expect(model.groups.map(\.id) == ["new", "matched", "heldBack"])
		#expect(model.groups.map(\.rows.count) == [2, 1, 1])
		#expect(model.alreadyImportedCount == 1)
		#expect(model.addCount == 2)
		#expect(model.linkCount == 0)
		#expect(model.choices.isEmpty)
		#expect(model.canApply)
		#expect(model.matchedLeftOutCount == 1)
		#expect(ImportWords.summary(adding: model.addCount, linking: model.linkCount) == "Adds 2 transactions.")
		#expect(
			ImportWords.summary(adding: model.addCount, linking: model.linkCount, matchedLeftOut: model.matchedLeftOutCount)
				== "Adds 2 transactions. 1 row matches an entry you made and is left out."
		)
	}

	@Test func theCountsReadAsRows() {
		#expect(ImportWords.rows(1) == "1 row")
		#expect(ImportWords.rows(12) == "12 rows")
		#expect(ImportWords.matchedLeftOut(3) == "3 rows match entries you made and are left out.")
	}

	@Test func aChoiceIsSentOnlyWhenItDiffersFromTheDefault() async throws {
		let (model, _, _) = await model(preview([row(0, .new), row(1, .matched(existing: existing, others: 0))]))
		let new = try #require(model.preview?.rows[0])
		let matched = try #require(model.preview?.rows[1])
		model.choose(.attach, for: matched)
		model.toggle(new)
		#expect(model.choices == [ImportChoice(row: 0, action: .skip, existing: nil), ImportChoice(row: 1, action: .attach, existing: "typed")])
		#expect(model.addCount == 0 && model.linkCount == 1)
		#expect(ImportWords.summary(adding: 0, linking: 1) == "Links 1 to a transaction you entered.")
		model.toggle(new)
		model.choose(.skip, for: matched)
		#expect(model.choices.isEmpty)
	}

	@Test func anActionTheCoreDidNotAllowIsIgnored() async throws {
		let (model, _, _) = await model(preview([row(0, .new), row(1, .duplicate(kind: .sameAsImported))]))
		let new = try #require(model.preview?.rows[0])
		let duplicate = try #require(model.preview?.rows[1])
		model.choose(.attach, for: new)
		model.choose(.add, for: duplicate)
		#expect(model.choices.isEmpty)
		#expect(model.action(for: duplicate) == .skip)
	}

	@Test func applyingSendsTheRequestTheChoicesAndTheClearedFlag() async throws {
		let (model, session, _) = await model(preview([row(0, .new), row(1, .matched(existing: existing, others: 0))]))
		model.choose(.attach, for: try #require(model.preview?.rows[1]))
		model.markCleared = false
		#expect(await model.apply())
		let sent = try #require(session.commands.first)
		guard case .importTransactions(let request, let choices, let markCleared, let confirmCurrency, let value) = sent else {
			Issue.record("expected importTransactions, got \(sent)")
			return
		}
		#expect(request.fileName == "january.ofx" && request.accountId == "checking" && request.today == "2026-02-01")
		#expect(choices == [ImportChoice(row: 1, action: .attach, existing: "typed")])
		#expect(!markCleared && !confirmCurrency)
		#expect(value == nil)
	}

	@Test func aStatementsValueIsReviewedAndSentWithItsCashLegs() async throws {
		let (model, session, _) = await model(preview([row(0, .new)], value: stated()))
		let field = try #require(model.value)
		#expect(field.label == "Value on Mar 31, 2027")
		#expect(field.movedLine == "Money moved in the file 150.00, recorded 50.00.")
		field.amount.type("12000")
		#expect(await model.apply())
		guard case .importTransactions(_, _, _, _, let value) = try #require(session.commands.first) else {
			Issue.record("expected importTransactions")
			return
		}
		#expect(value == ImportValue(date: "2027-03-31", value: 1_200_000))
	}

	@Test func aValueAloneCanBeImportedAndABlankOneSendsOnlyRows() async throws {
		let (model, session, _) = await model(preview([], value: stated()))
		#expect(model.canApply)
		let field = try #require(model.value)
		field.amount.type("")
		#expect(!(await model.apply()))
		#expect(model.problem == "Enter the account's value, or choose rows to import.")
		#expect(session.commands.isEmpty)
		field.amount.type("11000")
		#expect(await model.apply())
		guard case .importTransactions(_, _, _, _, let value) = try #require(session.commands.first) else { return }
		#expect(value == ImportValue(date: "2027-03-31", value: 1_100_000))
	}

	@Test func aValueWithNoDateWaitsForTheUsersDate() async throws {
		let (model, session, _) = await model(preview([], value: stated(date: nil)))
		let field = try #require(model.value)
		#expect(field.label == "Value")
		#expect(!(await model.apply()))
		#expect(model.problem == "Choose the date this value is for.")
		#expect(session.commands.isEmpty)
		field.chooseDate()
		#expect(field.date != nil)
		#expect(await model.apply())
	}

	@Test func aFileInAnotherCurrencyWaitsForTheUsersYes() async {
		let mismatch = ImportCurrencyMismatch(file: "EUR", budget: "USD")
		let (model, session, _) = await model(preview([row(0, .new)], currencyMismatch: mismatch))
		#expect(model.needsCurrencyConfirmation)
		#expect(!model.canApply)
		#expect(!(await model.apply()))
		#expect(session.commands.isEmpty)
		model.confirmedCurrency = true
		#expect(model.canApply)
		#expect(await model.apply())
	}

	@Test func nothingSelectedCannotBeApplied() async throws {
		let (model, _, _) = await model(preview([row(0, .new)]))
		model.toggle(try #require(model.preview?.rows.first))
		#expect(!model.canApply)
		#expect(ImportWords.summary(adding: 0, linking: 0) == "Nothing is selected.")
	}

	@Test func aRefusedFileShowsTheCoresMessageAndNoRows() async {
		let session = ImportFakeSession(preview: preview([]))
		session.failure = .Invalid(message: "The file uses the 932 text encoding, which Veritas can't read. Save it as UTF-8 or Windows-1252 and try again.")
		let workspace = WorkspaceModel(library: ImportFakeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let model = ImportTransactionsModel(workspace: workspace, file: Data(), fileName: "x.ofx", accountID: "checking", accountName: "Checking")
		await model.load()
		#expect(model.preview == nil)
		#expect(model.problem?.contains("932") == true)
		#expect(!model.canApply)
	}

	@Test func anAmbiguousDateOrderIsReadAgainWhenTheUserPicksOne() async {
		let (model, session, _) = await model(preview([row(0, .new)], dateOrder: .monthFirst))
		#expect(model.dateOrder == .monthFirst)
		await model.chooseDateOrder(.dayFirst)
		#expect(session.requests.map(\.dateOrder) == [nil, .dayFirst])
		#expect(model.choices.isEmpty, "a new reading starts from the defaults")
	}

	@Test func theWordsAgreeWithTheirCounts() {
		#expect(ImportWords.alreadyImported(1) == "1 row was imported before and is left out.")
		#expect(ImportWords.alreadyImported(3) == "3 rows were imported before and are left out.")
		#expect(ImportWords.importButton(adding: 1, linking: 0) == "Import 1 transaction")
		#expect(ImportWords.importButton(adding: 12, linking: 2) == "Import 12 transactions")
	}
}
