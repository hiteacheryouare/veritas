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

	/// Dates changed while they're being checked are checked again, so what's shown and saved is about the ones on screen.
	@Test func datesChangedDuringTheCheckAreCheckedAgain() async throws {
		try #require(workspace.phase == .open)
		let rates = InterestRatesModel(workspace: workspace, accountID: "carloan", accountName: "Car loan", isLoan: true, canForgive: true)
		let later = LoanStretchOverlap(transactionId: "p", date: "2026-05-16", interest: 5_000, built: 2_000, countedTwice: 3_000)
		for overlap in [later, nil] {
			session.overlap = overlap
			session.holdsNextOverlap = true
			let editor = rates.edit(LoanStretch(from: "2026-02-01", until: "2026-04-30", chargedFrom: nil, reason: .notPaying))
			let saving = Task { await rates.save(editor) }
			await eventually { session.isReadingOverlap }
			editor.until = try #require(CivilDate.date("2026-03-31"))
			editor.datesChanged()
			session.isReadingOverlap = false
			let saved = await saving.value
			#expect(session.overlapsAsked.suffix(2) == ["2026-04-30", "2026-03-31"])
			#expect(saved == (overlap == nil) && editor.overlap == overlap)
			#expect(session.performed == (overlap == nil ? 1 : 0))
		}
		#expect(session.commands.last?.contains("2026-03-31") == true)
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

	@Test func findTheRateAsksAboutEachRateOnceWhileItIsOpen() async throws {
		func rate(_ rateE8: Int64) -> FoundInterestRate { FoundInterestRate(rateE8: rateE8, basis: .interestRate, method: .daily, isHigh: true) }
		func find(known: Int64? = nil) async -> FindRateModel {
			let find = FindRateModel(workspace: workspace, accountID: "carloan", accountName: "Car loan", isLoan: true, balance: 900_000, finding: nil, known: known)
			await find.workOut()
			return find
		}
		session.answer = .either(interest: 4_000, first: rate(142_500_000), second: rate(151_000_000))
		let both = await find()
		#expect(both.rateWarning == nil)
		#expect(!(await both.use()) && both.rateWarning != nil)
		both.picksSecond = true
		#expect(both.rateWarning == nil)
		#expect(!(await both.use()) && both.rateWarning != nil, "the other rate is a new question")
		both.picksSecond = false
		#expect(both.rateWarning != nil, "the line is back with the rate it was about")
		await both.workOut()
		#expect(await both.use() && session.performed == 1, "\(both.problem ?? "")")

		session.answer = .rate(interest: 4_000, rate: rate(142_500_000))
		#expect(await find(known: 142_500_000).use() && session.performed == 2, "the loan has it already")
		#expect(!(await find(known: 7_250_000).use()) && session.performed == 2)
		await workspace.closeBudget()
	}

	/// A second Return can come while the first is still reading the values, before the question shows.
	@Test func aSecondSaveNeverAnswersTheRateQuestion() async throws {
		session.rateCheck = LoanRateCheck(lastChecked: "2026-01-12", rateE8: 7_250_000)
		session.overdue = [
			AssetValueStatus(accountId: "car", accountName: "Car", eligible: true, cadence: .monthly, latestValue: 4_200_000, latestDate: "2026-01-31", dueDate: "2026-02-28", overdue: true, badge: nil)
		]
		await workspace.refresh()
		let reader = HeldReader()
		let model = UpdateAllValuesModel(workspace: workspace, reader: reader)
		await model.load()
		try #require(model.rows.first).field.type("41000.00")
		try #require(model.rates.first).text = "425"

		let first = Task { await model.save() }
		await eventually { reader.reads == 1 }
		#expect(!(await model.save()))
		reader.isHeld = false
		#expect(!(await first.value) && session.performed == 0, "nobody has seen the question yet")
		#expect(model.rateWarnings.count == 1 && !model.isSaving)
		#expect(await model.save() && session.performed == 1, "\(model.problem ?? "")")
		await workspace.closeBudget()
	}

	/// The first Save asks. Another that lands before the question is drawn doesn't answer it.
	@Test func aRateQuestionThatIsntOnScreenYetIsNeverAnswered() async throws {
		let unread = LinesToRead()
		let terms = LoanTermsModel(workspace: workspace)
		terms.rateText = "425"
		#expect(await terms.terms(having: unread) == nil && terms.rateWarning != nil)
		#expect(await terms.terms(having: unread) == nil)
		#expect(await terms.terms(having: terms.linesToRead)?.rateE8 == 425_000_000)

		let drawn = terms.linesToRead.typed("Boat loan"), read = drawn.pressed(drawn)
		#expect(await terms.typedTerms()?.rateE8 == 425_000_000)
		#expect(!terms.linesToRead.typed("Boat loan").stops(read) && terms.linesToRead.typed("Boat").stop(since: read) == .edited, "a dialog's own fields count too")
		terms.rateText = "430"
		#expect(await terms.typedTerms() != nil && terms.linesToRead.typed("Boat loan").stop(since: read) == .unread)

		let rates = InterestRatesModel(workspace: workspace, accountID: "carloan", accountName: "Car loan", isLoan: true, canForgive: true)
		let editor = rates.editor()
		editor.rateText = "425"
		#expect(await !editor.save(having: unread) && editor.rateWarning != nil)
		#expect(await !editor.save(having: unread) && session.performed == 0)
		#expect(await editor.save(having: editor.linesToRead) && session.performed == 1, "\(editor.problem ?? "")")

		session.answer = .rate(interest: 4_000, rate: FoundInterestRate(rateE8: 142_500_000, basis: .interestRate, method: .daily, isHigh: true))
		let find = FindRateModel(workspace: workspace, accountID: "carloan", accountName: "Car loan", isLoan: true, balance: 900_000, finding: nil)
		await find.workOut()
		let found = find.linesToRead
		#expect(await !find.use(having: found) && find.rateWarning != nil)
		#expect(await !find.use(having: found) && session.performed == 1)
		#expect(await find.use(having: find.linesToRead) && session.performed == 2)

		session.rateCheck = LoanRateCheck(lastChecked: "2026-01-12", rateE8: 7_250_000)
		await workspace.refresh()
		let values = UpdateAllValuesModel(workspace: workspace, reader: FakeAmounts.reader)
		await values.load()
		try #require(values.rates.first).text = "425"
		#expect(await !values.save(having: unread) && values.rateWarnings.count == 1)
		#expect(await !values.save(having: unread) && session.performed == 2)
		#expect(await values.save(having: values.linesToRead) && session.performed == 3)
		await workspace.closeBudget()
	}

	/// The last check's question is about a budget that has changed since, so it isn't asked either.
	@Test func aStretchSavesNothingWhenItCannotFinishChecking() async throws {
		session.overlap = LoanStretchOverlap(transactionId: "p", date: "2026-05-16", interest: 5_000, built: 2_000, countedTwice: 3_000)
		let rates = InterestRatesModel(workspace: workspace, accountID: "carloan", accountName: "Car loan", isLoan: true, canForgive: true)
		let editor = rates.edit(LoanStretch(from: "2026-02-01", until: "2026-04-30", chargedFrom: nil, reason: .notPaying))
		session.meanwhile = { [workspace] in await workspace.perform(.renameCategory(categoryId: "savings-a", name: "Trips")) }
		#expect(await !rates.save(editor, having: editor.linesToRead))
		#expect(session.overlapsAsked.count == ChecksBeforeSaving.limit && !session.commands.contains { $0.contains("carloan") })
		#expect(workspace.alert == ErrorPresentation.keepsChanging && editor.problem == nil && editor.overlap == nil)
		await workspace.closeBudget()
	}

	@Test func aStretchAndItsListAreSavedOnlyAsTheyWereRead() async throws {
		session.overlap = LoanStretchOverlap(transactionId: "p", date: "2026-05-16", interest: 5_000, built: 2_000, countedTwice: 3_000)
		let rates = InterestRatesModel(workspace: workspace, accountID: "carloan", accountName: "Car loan", isLoan: true, canForgive: true)
		let editor = rates.edit(LoanStretch(from: "2026-02-01", until: "2026-04-30", chargedFrom: nil, reason: .notPaying))
		let read = editor.linesToRead
		#expect(await !rates.save(editor, having: read) && editor.overlap != nil)
		#expect(await !rates.save(editor, usingBuilt: true, having: read) && session.performed == 0, "the question isn't on screen yet")
		let asked = editor.linesToRead
		editor.until = try #require(CivilDate.date("2026-03-31"))
		#expect(await !rates.save(editor, usingBuilt: true, having: asked) && session.performed == 0, "the question was about other dates")
		#expect(await rates.save(editor, usingBuilt: true, having: editor.linesToRead) && session.performed == 1, "\(editor.problem ?? "")")

		let changes = InterestChanges(changed: [], added: [], removed: [InterestFigure(date: "2026-09-30", amount: 1_000)], kept: [], net: -1_000, payments: [])
		let review = InterestReview(workspace: workspace, command: .stillPaying(accountId: "carloan"), way: .save, accountName: "Car loan", changes: changes)
		#expect(await !review.save(having: LinesToRead()) && session.performed == 1)
		await workspace.closeBudget()
	}

	private func saves<Dialog>(
		_ changes: KeyValuePairs<String, @MainActor @Sendable (Dialog) async throws -> Void>, open: @MainActor () async throws -> Dialog,
		lines: @MainActor (Dialog) -> LinesToRead, save: @MainActor (Dialog, LinesToRead) async -> Bool
	) async throws {
		try await savesEachChange(changes, open: open, lines: lines, save: save) { session.commands }
	}

	@Test func aRateIsSavedWithEveryChangeMadeAfterItWasAskedAbout() async throws {
		try await saves([
			"rate": { $0.rateText = "430" }, "from": { $0.from = try day("2026-02-01") }, "forgiven interest": { $0.forgives = true }
		], open: { () async throws -> RateEditorModel in
			let editor = RateEditorModel(workspace: workspace, accountID: "carloan", current: nil, isLoan: true, canForgive: true)
			editor.rateText = "425"
			_ = await editor.save(having: editor.linesToRead)
			try #require(editor.rateWarning != nil)
			return editor
		}, lines: { $0.linesToRead }, save: { await $0.save(having: $1) })

		func rate(_ rateE8: Int64) -> FoundInterestRate { FoundInterestRate(rateE8: rateE8, basis: .interestRate, method: .daily, isHigh: true) }
		session.answer = .either(interest: 4_000, first: rate(6_500_000), second: rate(151_000_000))
		try await saves(["the other rate": { $0.picksSecond = true }], open: { () async throws -> FindRateModel in
			let find = FindRateModel(workspace: workspace, accountID: "carloan", accountName: "Car loan", isLoan: true, balance: 900_000, finding: nil)
			await find.workOut()
			return find
		}, lines: { $0.linesToRead }, save: { await $0.use(having: $1) })
		await workspace.closeBudget()
	}

	@Test func aStretchIsSavedWithEveryChange() async throws {
		let rates = InterestRatesModel(workspace: workspace, accountID: "carloan", accountName: "Car loan", isLoan: true, canForgive: true)
		session.adds = LoanInterestToAdd(first: "2026-10-31", last: "2026-10-31", total: 4_000)
		try await saves([
			"from": { $0.from = try day("2026-01-01"); $0.datesChanged() }, "until": { $0.until = try day("2026-03-31"); $0.datesChanged() },
			"still going": { $0.isStillGoing = true; $0.datesChanged() }
		], open: {
			let editor = rates.edit(LoanStretch(from: "2026-02-01", until: "2026-04-30", chargedFrom: nil, reason: .notPaying))
			await rates.refreshAdds(editor)
			return editor
		}, lines: { $0.linesToRead }, save: { await rates.save($0, having: $1) })
		await workspace.closeBudget()
	}

	@Test func updateValuesSavesEveryChangeAndSaysWhichLoanIsAskedAbout() async throws {
		session.rateCheck = LoanRateCheck(lastChecked: "2026-01-12", rateE8: 7_250_000)
		session.overdue = [
			AssetValueStatus(accountId: "car", accountName: "Car", eligible: true, cadence: .monthly, latestValue: 4_200_000, latestDate: "2026-01-31", dueDate: "2026-02-28", overdue: true, badge: nil)
		]
		await workspace.refresh()
		func opened() async throws -> UpdateAllValuesModel {
			let values = UpdateAllValuesModel(workspace: workspace, reader: FakeAmounts.reader)
			await values.load()
			try #require(values.rows.first).field.type("41000.00")
			try #require(values.rates.first).text = "425"
			return values
		}
		let values = try await opened(), unread = values.linesToRead
		#expect(await !values.save(having: unread))
		let said = values.linesToRead.newWarnings(since: unread)
		#expect(said == values.rateWarnings && said.count == 1 && said[0].hasPrefix("Car loan: "))
		try await saves([
			"value": { $0.rows[0].field.type("40000.00") }, "rate": { $0.rates[0].text = "430" }, "the same rate": { $0.rates[0].isSame = true },
			"never ask": { $0.rates[0].stopsAsking = true }
		], open: { () async throws -> UpdateAllValuesModel in
			let values = try await opened()
			_ = await values.save(having: values.linesToRead)
			return values
		}, lines: { $0.linesToRead }, save: { await $0.save(having: $1) })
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
	@Guarded var holdsNextOverlap = false
	@Guarded var overlapsAsked: [String?] = []
	/// What happens to the budget while an overlap is read.
	@Guarded var meanwhile: (@Sendable () async -> Void)?
	@Guarded var commands: [String] = []
	@Guarded var performed = 0
	@Guarded var movesAsItSaves = false
	@Guarded var answer = InterestAnswer.rate(interest: 4_000, rate: FoundInterestRate(rateE8: 6_800_000, basis: .interestRate, method: .daily, isHigh: false))
	@Guarded var rateCheck: LoanRateCheck?
	@Guarded var overdue: [AssetValueStatus] = []

	func overview() async throws -> BudgetOverview {
		let loans = SidebarGroup(name: "Loans", accounts: [SidebarAccount(id: "carloan", name: "Car loan", balance: -900_000)], isLiability: true, isLoans: true)
		return BudgetOverview(name: "Household", document: file, readOnly: nil, accountGroups: [loans])
	}
	func overdueAssetValues(today: String) async throws -> [AssetValueStatus] { overdue }
	func interestOverview(today: String) async throws -> InterestOverview {
		InterestOverview(
			accounts: rateCheck.map { [AccountInterestWaiting(accountId: "carloan", waiting: [], question: nil, balanceDue: nil, rateCheck: $0)] } ?? [], waiting: 0,
			canAdd: InterestAdded(entries: 0, months: 0, month: nil), savings: []
		)
	}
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
		commands.append("\(command)")
	}

	func findInterestRate(_ accountID: String, reading: InterestReading, today: String) async throws -> InterestAnswer { answer }
	func interestChanges(_ command: InterestCommand, today: String) async throws -> InterestChanges? { changes }
	func interestToAdd(_ command: InterestCommand, today: String) async throws -> LoanInterestToAdd? { adds }
	func loanStretchOverlap(_ accountID: String, old: String?, stretch: LoanStretch?, today: String) async throws -> LoanStretchOverlap? {
		overlapsAsked.append(stretch?.until)
		await meanwhile?()
		guard holdsNextOverlap else { return overlap }
		(holdsNextOverlap, isReadingOverlap) = (false, true)
		await eventually { !isReadingOverlap }
		return overlap
	}
}

/// The first amount it reads takes until `isHeld` is off.
private final class HeldReader: AmountReader, @unchecked Sendable {
	@Guarded var reads = 0
	@Guarded var isHeld = true

	func editText(_ amount: Int64, style: NumberStyle) -> String { FakeAmounts.reader.editText(amount, style: style) }
	func fieldText(original: String, typed: String) -> String { typed }
	func evaluate(_ text: String, style: NumberStyle) async throws -> Int64 {
		reads += 1
		if reads == 1 { await eventually { !isHeld } }
		return try FakeAmounts.evaluate(text)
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
