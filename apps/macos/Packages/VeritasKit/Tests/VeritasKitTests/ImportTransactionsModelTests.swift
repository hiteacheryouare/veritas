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
	@Guarded var holdNextPreview: ImportGate?
	@Guarded var importPrompts: [ValueBelowZero] = []
	@Guarded var promptChecks: [Command] = []
	@Guarded var promptFailure: FfiError?

	init(preview: ImportPreview) { self.preview = preview }

	func overview() async throws -> BudgetOverview {
		BudgetOverview(name: "Household", document: URL(filePath: "/tmp/budget"), readOnly: nil, accountGroups: [])
	}
	func undo() async throws {}
	func redo() async throws {}
	func maintain() async throws {}
	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}
	func perform(_ command: Command) async throws {
		if let failure { throw failure }
		commands.append(command)
	}
	func importPreview(_ request: ImportRequest) async throws -> ImportPreview {
		requests.append(request)
		if let failure { throw failure }
		let preview = preview
		if let gate = holdNextPreview {
			holdNextPreview = nil
			await gate.wait()
		}
		return preview
	}
	func valueBelowZeroForImport(_ command: Command) async throws -> [ValueBelowZero] {
		promptChecks.append(command)
		if let promptFailure { throw promptFailure }
		return importPrompts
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
	case .heldBack, .interestInPayments: [.skip, .add]
	case .interest: [.skip, .add, .asInterest]
	case .duplicate, .notApplied: [.skip]
	}
	return ImportPreviewRow(
		index: index, date: "2026-01-05", amount: -4_599, payee: payee, notes: nil, splitLines: 0,
		status: status, defaultAction: defaultAction, allowedActions: allowed ?? fallback
	)
}

private let existing = ImportExistingRow(transactionId: "typed", date: "2026-01-06", amount: -4_599, payee: nil, notes: "my note", reconciled: false)

private func preview(
	_ rows: [ImportPreviewRow], currencyMismatch: ImportCurrencyMismatch? = nil, dateOrder: ImportDateOrder? = nil, value: ImportStatementValue? = nil,
	alreadyImported: String? = nil
) -> ImportPreview {
	ImportPreview(
		provider: "ofx", statements: [ImportStatement(index: 0, label: "Checking", rows: UInt32(rows.count))], statement: 0, rows: rows,
		losses: [], warnings: [], dateOrderAssumed: dateOrder, ledgerBalance: nil, currencyMismatch: currencyMismatch, startingBalanceDate: nil,
		statementValue: value, alreadyImported: alreadyImported
	)
}

private func stated(date: String? = "2027-03-31", value: Int64? = 1_100_000, unchanged: Bool = false, belowZeroLine: String? = nil) -> ImportStatementValue {
	ImportStatementValue(
		date: date, value: value, replacesLine: nil, unchanged: unchanged,
		movedLine: "Money in minus money out is 150.00 on the statement, and 50.00 for the transfers already recorded in this account on those dates.", summedRows: nil, belowZeroLine: belowZeroLine
	)
}

private let rowsImported = "This file is already imported. Every row in it is in the budget."
private let rowsAndValueImported = "This file is already imported. Its rows and its value are in the budget."
private let belowZero = "This statement's value is -200.00, which is below 0, so we won't record it. You can still import its deposits and withdrawals."
private let leavesBelowZero = "This leaves Brokerage below 0. What is it worth after this move? Enter 0 if it's gone."

@MainActor
struct ImportTransactionsModelTests {
	/// The core decides again about every row nobody chose for, so a review that has changed is read before it imports.
	@Test func aReviewThatChangedMeanwhileIsShownBeforeItImports() async throws {
		let new = [row(0, .new), row(1, .new, payee: "Harbor Cafe"), row(2, .new, payee: "Corner Cafe")]
		let (model, session, workspace) = await model(preview(new))
		model.choose(.skip, for: new[1])
		let change = Command.renameCategory(categoryId: "dining", name: "Eating out")
		await workspace.perform(change)
		session.preview = preview([row(0, .matched(existing: existing, others: 0)), new[1], new[2]])
		#expect(await !model.apply() && session.commands == [change])
		#expect(model.problem == ImportWords.changedSinceReview)
		#expect(model.addCount == 1 && model.choices == [ImportChoice(row: 1, action: .skip)], "what they chose stays")
		#expect(await model.apply() && session.commands.count == 2, "\(model.problem ?? "")")
	}

	/// Only the file's own value is read again. What the person corrected it to is theirs, whatever else the section says by then.
	@Test func aCorrectedValueStaysWhenTheReviewIsReadAgain() async throws {
		let (model, session, workspace) = await model(preview([row(0, .new)], value: stated()))
		let field = try #require(model.value)
		field.amount.type("9000")
		field.date = CivilDate.date("2027-03-30")
		var moved = stated()
		moved.movedLine = "Money in minus money out is 150.00 on the statement, and 70.00 for the transfers already recorded in this account on those dates."
		session.preview = preview([row(0, .new)], value: moved)
		let change = Command.renameCategory(categoryId: "dining", name: "Eating out")
		await workspace.perform(change)
		#expect(await !model.apply() && session.commands == [change] && model.problem == ImportWords.changedSinceReview)
		#expect(model.value?.movedLine == moved.movedLine && model.value?.amount.text == "9000" && model.value?.isAsFiled == false)
		#expect(await model.apply(), "\(model.problem ?? "")")
		guard case .importTransactions(_, _, _, _, let value) = session.commands.last else { Issue.record("nothing imported"); return }
		#expect(value == ImportValue(date: "2027-03-30", value: 900_000))
	}

	@Test func aReviewThatCannotBeReadAgainImportsNothing() async throws {
		let (model, session, workspace) = await model(preview([row(0, .new)]))
		await workspace.perform(.renameCategory(categoryId: "dining", name: "Eating out"))
		session.failure = .Io(message: "The disk is full.")
		#expect(await !model.apply() && model.problem != nil && session.commands.count == 1)
		session.failure = nil
		#expect(await model.apply() && session.commands.count == 2)
	}

	@Test func anImportIsWrittenWithWhatWasChosenLast() async throws {
		let rows = [row(0, .new), row(1, .new)]
		let changes: [@MainActor @Sendable (ImportTransactionsModel) -> Void] = [{ $0.choose(.skip, for: rows[1]) }, { $0.markCleared.toggle() }]
		for change in changes {
			let (model, session, workspace) = await model(preview(rows))
			await workspace.perform(.renameCategory(categoryId: "dining", name: "Eating out"))
			change(model)
			#expect(await model.apply())
			guard case .importTransactions(_, let choices, let markCleared, _, _) = session.commands.last else { Issue.record("nothing imported"); return }
			#expect(choices == model.choices && markCleared == model.markCleared)
		}
	}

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

	private func offered(_ index: UInt32, bill: String, date: String = "2026-01-05") -> ImportPreviewRow {
		var made = row(index, .new)
		made.billOffer = ImportBillOffer(billId: bill, name: bill, date: date, left: 4_599, short: nil, rest: .stillDue, asks: [])
		return made
	}

	@Test func anAnswerBelongsToTheBillItWasGivenTo() {
		let rent = offered(0, bill: "rent")
		var bills = ImportBillAnswers()
		bills.take(rent, true)
		bills.setRest(.thatsAll, for: rent)
		#expect(bills.takes(rent) && bills.toward(rent)?.billId == "rent")

		for other in [offered(0, bill: "power"), offered(0, bill: "rent", date: "2026-02-05"), row(0, .new)] {
			#expect(!bills.takes(other) && bills.toward(other) == nil)
			#expect(bills.rest(other) == .stillDue)
		}
		bills.keep([offered(0, bill: "power")])
		#expect(!bills.takes(rent), "the file read again no longer offers it")
	}

	@Test func anotherStatementCantBeImportedUntilItsRowsAreHere() async {
		let (model, session, _) = await model(preview([offered(0, bill: "rent")]))
		model.bills.take(offered(0, bill: "rent"), true)
		#expect(model.canApply)

		let gate = ImportGate()
		session.holdNextPreview = gate
		let slow = Task { await model.chooseStatement(1) }
		await eventually { gate.isWaiting }
		#expect(!model.canApply, "the rows on screen are the last statement's")
		#expect(await !model.apply())
		#expect(session.commands.isEmpty)

		session.preview = preview([row(0, .new), row(1, .new)])
		await model.chooseStatement(2)
		#expect(model.preview?.rows.count == 2 && model.canApply)
		gate.open()
		await slow.value
		#expect(model.preview?.rows.count == 2, "the slower read of the statement before changes nothing")
		#expect(await model.apply())
		guard case .importTransactions(let request, let choices, _, _, _)? = session.commands.last else { Issue.record("no import"); return }
		#expect(request.statement == 2 && choices.isEmpty)
	}

	@Test func aSheetLeftOpenPastMidnightReadsTheNewDay() async {
		let session = ImportFakeSession(preview: preview([row(0, .new)]))
		let workspace = WorkspaceModel(library: ImportFakeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let model = AppClock.$override.withValue(AppClock(day: "2027-03-10")) {
			ImportTransactionsModel(workspace: workspace, file: Data("file".utf8), fileName: "january.ofx", accountID: "checking", accountName: "Checking")
		}
		await AppClock.$override.withValue(AppClock(day: "2027-03-11")) { await model.load() }
		#expect(session.requests.map(\.today) == ["2027-03-11"])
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
				== "Adds 2 transactions, leaving out 1 that matches an entry you made."
		)
	}

	@Test func aMatchToAnEarlierImportIsCountedOnItsOwnAndOnlyWhileLeftOut() async throws {
		let earlier = ImportExistingRow(
			transactionId: "earlier", date: "2026-01-06", amount: -4_599, payee: "Fernwood Market", notes: nil, reconciled: false, imported: true
		)
		let (model, _, _) = await model(preview([
			row(0, .new), row(1, .matched(existing: existing, others: 0)), row(2, .matched(existing: earlier, others: 0))
		]))
		let matched = try #require(model.preview?.rows[2])
		#expect(model.matchedLeftOutCount == 1 && model.importedLeftOutCount == 1)
		model.choose(.attach, for: matched)
		#expect(model.linkCount == 0 && model.importedLinkCount == 1 && model.importedLeftOutCount == 0)
		#expect(model.choices == [ImportChoice(row: 2, action: .attach, existing: "earlier")])
		model.choose(.add, for: matched)
		#expect(model.addCount == 2 && model.importedLinkCount == 0 && model.importedLeftOutCount == 0)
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
		#expect(field.movedLine == "Money in minus money out is 150.00 on the statement, and 50.00 for the transfers already recorded in this account on those dates.")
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

	@Test func aFileImportedBeforeSaysSoAndCannotBeImportedAgain() async {
		let (model, session, _) = await model(preview([row(0, .duplicate(kind: .alreadyImported))], alreadyImported: rowsImported))
		#expect(model.alreadyImportedLine == rowsImported)
		#expect(!model.canApply)
		#expect(!(await model.apply()))
		#expect(session.commands.isEmpty)
	}

	@Test func anUnchangedValueKeepsTheLineUntilTheUserTypesAnother() async throws {
		let (model, session, _) = await model(preview(
			[row(0, .duplicate(kind: .alreadyImported))], value: stated(unchanged: true), alreadyImported: rowsAndValueImported
		))
		#expect(model.alreadyImportedLine == rowsAndValueImported)
		#expect(!model.canApply)
		let field = try #require(model.value)
		field.amount.type("12000")
		#expect(model.alreadyImportedLine == nil)
		#expect(model.canApply)
		#expect(await model.apply())
		guard case .importTransactions(_, _, _, _, let value) = try #require(session.commands.first) else { return }
		#expect(value == ImportValue(date: "2027-03-31", value: 1_200_000))
	}

	@Test func aStatementBelowZeroStartsEmptyAndImportsItsLegsAlone() async throws {
		let (model, session, _) = await model(preview([row(0, .new)], value: stated(value: nil, belowZeroLine: belowZero)))
		let field = try #require(model.value)
		#expect(field.isBlank)
		#expect(field.belowZeroLine == belowZero)
		#expect(field.label == "Value on Mar 31, 2027")
		#expect(await model.apply())
		guard case .importTransactions(_, _, _, _, let value) = try #require(session.commands.first) else { return }
		#expect(value == nil)
	}

	@Test func anImportThatLeavesAValuedAccountBelowZeroAsksOnceItIsWritten() async {
		let (model, session, workspace) = await model(preview([row(0, .new)]))
		let prompt = ValueBelowZero(accountId: "brokerage", date: "2027-03-10", message: leavesBelowZero)
		session.importPrompts = [prompt]
		session.failure = .Invalid(message: "Nothing is selected to import.")
		#expect(!(await model.apply()))
		#expect(workspace.valuesBelowZero.isEmpty, "a refused import asks nothing")
		session.failure = nil
		#expect(await model.apply())
		#expect(workspace.valuesBelowZero == [prompt])
		#expect(session.promptChecks.count == 2)
		workspace.dismissValueBelowZero()
		#expect(workspace.valuesBelowZero.isEmpty)
	}

	@Test func aFailedValueCheckIsShownAndNothingIsImported() async {
		let (model, session, workspace) = await model(preview([row(0, .new)]))
		session.promptFailure = .Invalid(message: "That amount is too large.")
		#expect(!(await model.apply()))
		#expect(model.problem == "That amount is too large.")
		#expect(session.commands.isEmpty)
		#expect(workspace.valuesBelowZero.isEmpty)

		session.promptFailure = .Storage(message: "disk")
		#expect(!(await model.apply()))
		#expect(session.commands.isEmpty)
		#expect(workspace.alert != nil, "a failure that isn't the sheet's own is an alert")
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
		session.failure = .Invalid(message: "The file uses the 932 text encoding, which we can't read, so save it as UTF-8 or Windows-1252 and try again.")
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
		#expect(ImportWords.importButton(adding: 1, linking: 0) == "Import 1 Transaction")
		#expect(ImportWords.importButton(adding: 12, linking: 2) == "Import 12 Transactions")
	}
}
