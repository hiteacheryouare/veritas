import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

final class AccountsFakeSession: BudgetSession, @unchecked Sendable {
	let canExport = true
	@Guarded var commands: [Command] = []
	@Guarded var pages: [UInt64] = []
	@Guarded var rows: [RegisterRow] = []
	@Guarded var memory: PayeeMemory?
	@Guarded var monthFailure: FfiError?
	@Guarded var payeeList: [PayeeDetail] = []
	@Guarded var flip = AccountsFakeSession.flipPreview()
	@Guarded var flipsAsked: [String] = []
	/// Closed, it holds the preview's answer, so a test can act while Confirm waits for it.
	let flipGate = HoldGate()
	@Guarded var list = AccountList(accounts: [
		AccountDetail(id: "checking", name: "Checking", offBudget: false, closed: false, groupId: nil, cleared: 100, uncleared: 0, total: 100, note: nil, lastReconciled: nil),
		AccountDetail(id: "savings", name: "Savings", offBudget: false, closed: false, groupId: nil, cleared: 0, uncleared: 0, total: 0, note: nil, lastReconciled: nil),
		AccountDetail(id: "visa", name: "Visa", offBudget: false, closed: false, groupId: nil, cleared: 0, uncleared: 0, total: 0, note: nil, lastReconciled: nil),
		AccountDetail(id: "brokerage", name: "Brokerage", offBudget: true, closed: false, groupId: nil, cleared: 0, uncleared: 0, total: 0, note: nil, lastReconciled: nil)
	], groups: [])

	func overview() async throws -> BudgetOverview {
		BudgetOverview(name: "Household", document: URL(filePath: "/tmp/budget"), readOnly: nil, accountGroups: [])
	}
	func undo() async throws {}
	func redo() async throws {}
	func maintain() async throws {}
	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}
	@Guarded var withholdingAssigned = false
	func perform(_ command: Command) async throws {
		commands.append(command)
		if case .assignWithholding = command { withholdingAssigned = true }
	}
	func accounts() async throws -> AccountList { list }
	/// The sheet around `assignWithholding`: it writes less than the offer promised, so the result line must come from here.
	func budgetMonth(_ month: Month, today: String) async throws -> BudgetMonth {
		if let monthFailure { throw monthFailure }
		let assigned = withholdingAssigned
		let row = { (id: String, budgeted: Int64) in
			EnvelopeRow(id: id, name: id, hidden: false, budgeted: budgeted, spent: 0, available: budgeted, carryover: false, tone: .neutral, fill: 0, note: nil)
		}
		return BudgetMonth(
			month: month, firstMonth: month, lastMonth: month,
			toBudget: assigned ? 330_000 : 400_000, toBudgetTone: .income, income: 400_000, fromLastMonth: 0, overspentLastMonth: 0, budgeted: 0, forNextMonth: 0, spent: 0, available: 0,
			groups: [EnvelopeGroup(id: "g", name: "G", isIncome: false, hidden: false, budgeted: 0, spent: 0, available: 0, envelopes: [
				row("fed", assigned ? 50_000 : 0), row("state", assigned ? 20_000 : 0), row("fica", 0)
			])],
			oldScaleNotice: nil
		)
	}
	@Guarded var withholdingAnswer: WithholdingOffer?
	@Guarded var withholdingAsked: [String] = []
	@Guarded var withholdingGate: (@Sendable () async -> Void)?
	func withholdingOffer(transactionID: String, today: String) async throws -> WithholdingOffer? {
		withholdingAsked.append(transactionID)
		await withholdingGate?()
		return withholdingAnswer
	}
	func offBudgetFlipPreview(_ accountID: String, today: String) async throws -> OffBudgetFlipPreview {
		flipsAsked.append(accountID)
		await flipGate.pass()
		return flip
	}

	/// ST-11.6's worked example A-6: three payment pairs become Unreviewed
	/// transfers and the loan's interest becomes an adjustment.
	static func flipPreview(rows: UInt32 = 7, entries: UInt32 = 1) -> OffBudgetFlipPreview {
		OffBudgetFlipPreview(
			accountId: "visa", accountName: "SL", toOffBudget: true, needsConfirm: rows > 0 || entries > 0, rowsChanged: rows,
			changes: rows == 0 ? [] : [
				OffBudgetFlipChange(transfer: true, outcome: .unreviewedTransfers, rows: 3, amount: 115_650),
				OffBudgetFlipChange(transfer: false, outcome: .adjustments, rows: 1, amount: 9_000)
			],
			envelopeEntries: entries, envelopeAmount: 9_000, interest: nil, month: Month(year: 2026, month: 10),
			effects: [
				OffBudgetFlipEffect(report: .expenses, before: 0, after: 0),
				OffBudgetFlipEffect(report: .unreviewedTransfers, before: 0, after: 38_550)
			]
		)
	}
	@Guarded var totals = RegisterTotals(balance: 0, cleared: 0, uncleared: 0, filtered: nil)
	@Guarded var totalsAsked: [(scope: RegisterScope, filter: RegisterFilter)] = []
	@Guarded var transferAnswer: @Sendable ([String]) async -> Bool = { _ in false }
	@Guarded var totalsFailure: FfiError?
	let totalsGate = HoldGate()
	func registerTotals(_ scope: RegisterScope, filter: RegisterFilter) async throws -> RegisterTotals {
		totalsAsked.append((scope, filter))
		let read = totals
		await totalsGate.pass()
		if let totalsFailure { throw totalsFailure }
		return read
	}
	func canMakeTransfer(_ ids: [String]) async throws -> Bool { await transferAnswer(ids) }
	@Guarded var failingPages: Set<UInt64> = []
	func register(_ scope: RegisterScope, filter: RegisterFilter, sort: RegisterSort, offset: UInt64, limit: UInt64) async throws -> RegisterPage {
		pages.append(offset)
		if failingPages.contains(offset) { throw FfiError.Storage(message: "disk I/O error") }
		return RegisterPage(total: UInt64(rows.count), rows: Array(rows.dropFirst(Int(offset)).prefix(Int(limit))))
	}
	func payees() async throws -> [PayeeDetail] { payeeList }
	func payeeMemory(_ payeeID: String) async throws -> PayeeMemory? { memory }
	func reconciliation(_ accountID: String, statementBalance: Int64) async throws -> Reconciliation {
		Reconciliation(cleared: 100, difference: statementBalance - 100, offersAdjustment: true)
	}

	static func row(_ id: String, amount: Int64, payee: String? = nil, transfer: String? = nil, lines: [RegisterLine] = [], balance: Int64? = nil) -> RegisterRow {
		RegisterRow(
			id: id, accountId: "checking", accountName: "Checking", date: "2026-11-09", amount: amount, payeeId: nil, payeeName: payee,
			categoryId: nil, categoryName: lines.isEmpty ? "Groceries" : nil, notes: nil, tags: [], cleared: false, reconciled: false,
			transferAccountId: transfer, counterpartId: nil, counterpartParentId: nil, lines: lines, splitDifference: nil, startingBalance: false,
			scheduleId: nil, needsActual: nil, runningBalance: balance
		)
	}
}

final class AccountsFakeLibrary: BudgetLibrary, @unchecked Sendable {
	let session: AccountsFakeSession
	init(session: AccountsFakeSession) { self.session = session }
	func newBudgetDirectory() -> URL { URL(filePath: "/tmp/budgets/new") }
	func open(document: URL) async throws -> any BudgetSession { session }
	func importActualZip(_ zip: URL, saveAs document: URL) async throws -> any BudgetSession { session }
	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession { session }
	func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
}

@MainActor
struct AccountsTests {
	let session = AccountsFakeSession()

	func workspace() async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: AccountsFakeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		return workspace
	}

	@Test func aCombinedRegisterOpensWithItsTotalsInsteadOfBlinkingThemIn() async {
		session.totals = RegisterTotals(balance: 812_500, cleared: 800_000, uncleared: 12_500, filtered: nil)
		let workspace = await workspace()
		#expect(RegisterModel(workspace: workspace, scope: .onBudget).totals == nil, "nothing read yet")

		await workspace.preloadRegisterTotals(.onBudget)
		#expect(RegisterModel(workspace: workspace, scope: .onBudget).totals?.balance == 812_500, "the sidebar read them ahead")
		#expect(RegisterModel(workspace: workspace, scope: .offBudget).totals == nil, "each register keeps its own")
		await workspace.preloadRegisterTotals(.onBudget)
		#expect(session.totalsAsked.count == 1, "read once, then kept fresh by the register itself")

		session.totals = RegisterTotals(balance: 790_000, cleared: 790_000, uncleared: 0, filtered: nil)
		let register = RegisterModel(workspace: workspace, scope: .onBudget)
		await register.load()
		#expect(RegisterModel(workspace: workspace, scope: .onBudget).totals?.balance == 790_000, "a load updates what the next opening shows")

		register.filter.search = "rent"
		session.totals = RegisterTotals(balance: 790_000, cleared: 790_000, uncleared: 0, filtered: 120_000)
		await register.load()
		#expect(RegisterModel(workspace: workspace, scope: .onBudget).totals?.filtered == nil, "a filtered read isn't what the register opens with")
		#expect(RegisterModel(workspace: workspace, scope: .account(accountId: "checking")).totals == nil, "an account's register opens with the sidebar's balance instead")
	}

	@Test func aTransactionAddedInCheckingIsInAllAccountsTheNextTimeItOpens() async {
		session.totals = RegisterTotals(balance: 812_500, cleared: 800_000, uncleared: 12_500, filtered: nil)
		let workspace = await workspace()
		await workspace.preloadRegisterTotals(.all)
		#expect(RegisterModel(workspace: workspace, scope: .all).totals?.balance == 812_500)

		let editor = TransactionEditorModel(workspace: workspace, accountID: "checking", reader: FakeAmounts.reader)
		await editor.load()
		editor.typePayee("Lakeside Pharmacy")
		editor.typeAmount("36.40")
		editor.categoryID = "household"
		#expect(await editor.save())
		session.totals = RegisterTotals(balance: 808_860, cleared: 800_000, uncleared: 8_860, filtered: nil)

		let opened = RegisterModel(workspace: workspace, scope: .all)
		#expect(opened.totals == nil, "the edit makes the kept balance old, so it shows loading instead")
		await opened.load()
		#expect(opened.totals?.balance == 808_860)
		#expect(RegisterModel(workspace: workspace, scope: .all).totals?.balance == 808_860, "and the new one is kept")
	}

	@Test func aFailedReadAfterAnEditNeverBringsBackTheOldTotals() async {
		session.totals = RegisterTotals(balance: 812_500, cleared: 800_000, uncleared: 12_500, filtered: nil)
		let workspace = await workspace()
		await workspace.preloadRegisterTotals(.onBudget)
		let editor = TransactionEditorModel(workspace: workspace, accountID: "checking", reader: FakeAmounts.reader)
		await editor.load()
		editor.typePayee("Lakeside Pharmacy")
		editor.typeAmount("36.40")
		editor.categoryID = "household"
		#expect(await editor.save())

		session.totalsFailure = .Storage(message: "disk I/O error")
		await workspace.preloadRegisterTotals(.onBudget)
		let opened = RegisterModel(workspace: workspace, scope: .onBudget)
		await opened.load()
		#expect(opened.totals == nil, "loading, never the balance from before the edit")
		#expect(RegisterModel(workspace: workspace, scope: .onBudget).totals == nil)
	}

	@Test func aBudgetOpenedAgainDropsTheTotalsKeptFromBefore() async {
		session.totals = RegisterTotals(balance: 812_500, cleared: 800_000, uncleared: 12_500, filtered: nil)
		let workspace = await workspace()
		await workspace.preloadRegisterTotals(.all)
		#expect(RegisterModel(workspace: workspace, scope: .all).totals?.balance == 812_500)

		session.totals = RegisterTotals(balance: 640_000, cleared: 640_000, uncleared: 0, filtered: nil)
		let changes = workspace.changeCount
		await workspace.reloadChangedDocument()
		#expect(workspace.changeCount == changes, "another Mac's edit arrives with no commit here")
		#expect(RegisterModel(workspace: workspace, scope: .all).totals == nil, "loading, never the balance from before the reload")
		await workspace.preloadRegisterTotals(.all)
		#expect(RegisterModel(workspace: workspace, scope: .all).totals?.balance == 640_000)

		await workspace.closeBudget()
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		#expect(RegisterModel(workspace: workspace, scope: .all).totals == nil, "closing the budget clears them")
	}

	@Test func aReadThatAReopenOvertookIsNeverKept() async {
		session.totals = RegisterTotals(balance: 812_500, cleared: 800_000, uncleared: 12_500, filtered: nil)
		let workspace = await workspace()
		session.totalsGate.close()
		let late = Task { await workspace.preloadRegisterTotals(.all) }
		await eventually { session.totalsAsked.count == 1 }

		session.totals = RegisterTotals(balance: 640_000, cleared: 640_000, uncleared: 0, filtered: nil)
		await workspace.reloadChangedDocument()
		session.totalsGate.open()
		await late.value
		#expect(RegisterModel(workspace: workspace, scope: .all).totals == nil, "the old session's read isn't the new one's")

		session.totalsGate.close()
		let register = RegisterModel(workspace: workspace, scope: .all)
		let loading = Task { await register.load() }
		await eventually { session.totalsAsked.count == 2 }
		await workspace.reloadChangedDocument()
		session.totalsGate.open()
		await loading.value
		#expect(RegisterModel(workspace: workspace, scope: .all).totals == nil, "nor is a register's own read")
	}

	@Test func aLaterPageThatFailsKeepsTheRowsAndIsReadAgainOnlyWhenAsked() async {
		session.rows = (0..<600).map { AccountsFakeSession.row("t\($0)", amount: -100) }
		let register = RegisterModel(workspace: await workspace(), scope: .account(accountId: "checking"))
		await register.load()
		var arrived: [Range<Int>] = []
		register.rowsArrived = { arrived.append($0) }
		session.failingPages = [250]
		#expect(register.row(at: 260) == nil)
		await eventually { register.pageFailures[1] != nil }
		#expect(register.failure == nil, "the register isn't replaced")
		#expect(register.row(at: 0)?.id == "t0" && register.total == 600)
		#expect(arrived == [250..<500], "the table draws the gap")

		let asked = session.pages.count
		for index in 250..<300 { #expect(register.row(at: index) == nil) }
		await Task.yield()
		#expect(session.pages.count == asked, "scrolling over it doesn't ask again")
		_ = register.row(at: 510)
		await eventually { register.loadedRow(at: 510) != nil }
		#expect(register.pageFailures[1] != nil, "another page that loads leaves it")

		session.failingPages = []
		await register.retryPages()
		#expect(register.pageFailures.isEmpty)
		#expect(register.loadedRow(at: 260)?.id == "t260")
	}

	@Test func aReloadAsksAgainForAPageThatFailedAndNeverShowsItsOldRows() async {
		session.rows = (0..<300).map { AccountsFakeSession.row("t\($0)", amount: -100) }
		let register = RegisterModel(workspace: await workspace(), scope: .account(accountId: "checking"))
		await register.load()
		_ = register.row(at: 260)
		await eventually { register.loadedRow(at: 260) != nil }
		session.failingPages = [250]
		await register.load()
		#expect(register.row(at: 260)?.id == "t260", "the rows before the reload, until the page answers")
		await eventually { register.pageFailures[1] != nil }
		#expect(register.row(at: 260) == nil)
		session.failingPages = []
		await register.load()
		#expect(register.pageFailures.isEmpty)
		_ = register.row(at: 260)
		await eventually { register.loadedRow(at: 260) != nil }
		#expect(register.loadedRow(at: 260)?.id == "t260")
	}

	@Test func aDrilledTransferReadsAsItsRegisterRowDoes() {
		// §10 C1, R-REP-6: the drill-down uses the register's words.
		func drilled(_ amount: Int64, payee: String?, transfer: String?) -> ReportTransaction {
			ReportTransaction(
				id: "t", parentId: nil, date: "2026-10-01", accountId: "checking", accountName: "Checking",
				payee: payee, category: nil, notes: nil, amount: amount, transferAccountId: transfer
			)
		}
		let out = PayeeText(drilled(-20_000, payee: "Savings", transfer: "savings"))
		#expect(out == PayeeText(AccountsFakeSession.row("a", amount: -20_000, payee: "Savings", transfer: "savings")))
		#expect(out.direction == "→")
		#expect(out.text == "To Savings")
		let back = PayeeText(drilled(15_000, payee: "Car loan", transfer: "carloan"))
		#expect(back.direction == "←")
		#expect(back.text == "From Car loan")
		let plain = PayeeText(drilled(-100, payee: "Fernwood Market", transfer: nil))
		#expect(plain.direction == nil)
		#expect(plain.text == "Fernwood Market")
		#expect(PayeeText(drilled(-100, payee: nil, transfer: nil)).text == "")
	}

	@Test func billAndRulePickersListATransferPayeeAsRegistersDo() {
		// §10 C1: a bill may pay a loan, so its payee is "→ To Car loan", never a bare account name.
		let names = BudgetNames(payees: [
			PayeeDetail(id: "fernwood", name: "Fernwood Market", transferAccountId: nil, favorite: false, learnCategories: true, transactions: 3),
			PayeeDetail(id: "to-loan", name: "Car loan", transferAccountId: "carloan", favorite: false, learnCategories: false, transactions: 1)
		], accounts: [], categoryGroups: [])
		#expect(names.payees.map { names.payeeLabel($0, receives: false) } == ["Fernwood Market", "→ To Car loan"])
		#expect(names.payees.map { names.payeeLabel($0, receives: true) } == ["Fernwood Market", "← From Car loan"])
		#expect(names.payees.map { names.payeeLabel($0, receives: nil) } == ["Fernwood Market", "To or from Car loan"], "a rule runs on money both ways")
		let register = PayeeText(AccountsFakeSession.row("a", amount: -20_000, payee: "Car loan", transfer: "carloan"))
		#expect(register.label == "→ To Car loan", "the register's own words")
	}

	@Test func transfersReadAsToAndFromNeverAsAPayee() {
		// R-XFER-2
		let out = PayeeText(AccountsFakeSession.row("a", amount: -20_000, payee: "Savings", transfer: "savings"))
		#expect(out.direction == "→")
		#expect(out.text == "To Savings")
		let back = PayeeText(AccountsFakeSession.row("b", amount: 15_000, payee: "Savings", transfer: "savings"))
		#expect(back.text == "From Savings")
		#expect(PayeeText(AccountsFakeSession.row("c", amount: -100, payee: "Fernwood Market")).direction == nil)
		let split = AccountsFakeSession.row("d", amount: -41_200, lines: [
			RegisterLine(id: "1", amount: -33_180, payeeId: nil, payeeName: nil, categoryId: "p", categoryName: "Principal", notes: nil, transferAccountId: nil, counterpartId: nil),
			RegisterLine(id: "2", amount: -8_020, payeeId: nil, payeeName: nil, categoryId: "i", categoryName: "Interest", notes: nil, transferAccountId: nil, counterpartId: nil)
		])
		#expect(split.envelopeText == "Split, 2 lines")
	}

	@Test func aRowDrawnFromBeforeAReloadIsNotOneActionsUseUntilItsPageArrives() async {
		session.rows = (0..<600).map { AccountsFakeSession.row("t\($0)", amount: -100, balance: Int64($0)) }
		let register = RegisterModel(workspace: await workspace(), scope: .account(accountId: "checking"))
		await register.load()
		_ = register.row(at: 300)
		await waitUntil { register.loadedRow(at: 300) != nil }

		session.rows.remove(at: 300)
		await register.load()
		#expect(register.loadedRow(at: 300) == nil, "open, select, the menu and the cleared toggle read only fresh pages")
		#expect(register.row(at: 300)?.id == "t300", "the table still draws the old row meanwhile")
		await waitUntil { register.loadedRow(at: 300) != nil }
		#expect(register.loadedRow(at: 300)?.id == "t301")
		#expect(register.row(at: 300)?.id == "t301")
	}

	@Test func theRegisterFetchesOnlyThePagesAskedFor() async {
		session.rows = (0..<600).map { AccountsFakeSession.row("t\($0)", amount: -100, balance: Int64($0)) }
		let register = RegisterModel(workspace: await workspace(), scope: .account(accountId: "checking"))
		await register.load()
		#expect(register.total == 600)
		#expect(session.pages == [0])
		#expect(register.row(at: 10)?.id == "t10")
		#expect(register.row(at: 300) == nil, "a later page loads on demand")
		await waitUntil { register.row(at: 300) != nil }
		#expect(session.pages == [0, 250])
		#expect(register.showsBalance)
		await register.setSort(.date, ascending: true)
		#expect(register.showsBalance, "oldest first keeps the running balance, as in Actual 26.12")
		await register.setSort(.payee, ascending: true)
		#expect(!register.showsBalance)
		await register.setSort(.date, ascending: false)
		await register.setFilter { $0.search = "fern" }
		#expect(!register.showsBalance, "a filtered register has no running balance")
	}

	@Test func duplicatingPicksTheCopysIdSoItCanBeSelected() async {
		let register = RegisterModel(workspace: await workspace(), scope: .account(accountId: "checking"))
		await register.duplicate("t1")
		guard case .duplicateTransaction(let original, let copy) = session.commands.first else { Issue.record("no duplicate"); return }
		#expect(original == "t1")
		#expect(register.selection == [copy ?? ""])
	}

	@Test func aKnownPayeeFillsOnlyWhatsStillEmpty() async {
		// R-ACC-4, D38
		session.payeeList = [PayeeDetail(id: "fern", name: "Fernwood Market", transferAccountId: nil, favorite: true, learnCategories: true, transactions: 40)]
		session.memory = PayeeMemory(categoryId: "groceries", amount: -8_214, date: "2026-11-09")
		let editor = TransactionEditorModel(workspace: await workspace(), accountID: "checking", reader: FakeAmounts.reader)
		await editor.load()
		editor.typePayee("fern")
		#expect(editor.suggestions.map(\.id) == ["fern"])
		await editor.choose(editor.suggestions[0])
		#expect(editor.categoryID == "groceries")
		#expect(editor.amount.text == "82.14")
		#expect(!editor.isDeposit)

		let typed = TransactionEditorModel(workspace: await workspace(), accountID: "checking", reader: FakeAmounts.reader)
		await typed.load()
		typed.categoryID = "household"
		typed.typeAmount("36.40")
		await typed.choose(session.payeeList[0])
		#expect(typed.categoryID == "household", "what was chosen stays")
		#expect(typed.amount.text == "36.40")
	}

	@Test func savingANewPayeeSendsItsNameAndAPickedID() async {
		let editor = TransactionEditorModel(workspace: await workspace(), accountID: "checking", reader: FakeAmounts.reader)
		await editor.load()
		editor.typePayee("Lakeside Pharmacy")
		editor.typeAmount("36.40")
		editor.categoryID = "household"
		#expect(await editor.save())
		guard case .addTransaction(let draft) = session.commands.last else { Issue.record("no add"); return }
		#expect(draft.payeeId == nil)
		#expect(draft.payeeName == "Lakeside Pharmacy")
		#expect(draft.amount == -3_640)
		#expect(draft.categoryId == "household")
		#expect(draft.id != nil, "the app picks the new row's id")
	}

	@Test func multiLineNotesSurviveOpeningAndSavingUnchanged() async {
		// notes-keep-line-breaks-on-focus (Actual 26.12): opening a row and
		// saving it without touching the notes keeps every line break.
		var row = AccountsFakeSession.row("rent", amount: -150_000, payee: "Landlord")
		row.notes = "March rent\nPaid early #home"
		let editor = TransactionEditorModel(workspace: await workspace(), accountID: "checking", editing: row, reader: FakeAmounts.reader)
		await editor.load()
		#expect(editor.notes == "March rent\nPaid early #home")
		#expect(await editor.save())
		guard case .editTransaction(_, let draft) = session.commands.last else { Issue.record("no edit"); return }
		#expect(draft.notes == "March rent\nPaid early #home")
	}

	@Test func aSplitSendsItsLinesWithTheSameSign() async {
		let editor = TransactionEditorModel(workspace: await workspace(), accountID: "checking", reader: FakeAmounts.reader)
		await editor.load()
		editor.typeAmount("100")
		editor.addSplitLine()
		editor.splits[0].amount.type("60")
		editor.splits[1].amount.type("40")
		#expect(await editor.save())
		guard case .addTransaction(let draft) = session.commands.last else { Issue.record("no add"); return }
		#expect(draft.splits.map(\.amount) == [-6_000, -4_000])
		#expect(draft.categoryId == nil, "a split's envelopes are on its lines")
	}

	@Test func accountsMoveWithinTheirListAndCloseIntoADestination() async {
		let accounts = AccountsModel(workspace: await workspace())
		await accounts.load()
		#expect(accounts.onBudget.map(\.id) == ["checking", "savings", "visa"])
		#expect(!accounts.canMove("checking", by: -1))
		await accounts.move("checking", by: 1)
		#expect(session.commands.last == .moveAccount(accountId: "checking", beforeAccountId: "visa"))
		await accounts.move("visa", by: -1)
		#expect(session.commands.last == .moveAccount(accountId: "visa", beforeAccountId: "savings"))
		#expect(accounts.closingNeedsCategory("checking", into: "brokerage"))
		#expect(!accounts.closingNeedsCategory("checking", into: "savings"))
	}

	@Test func mergingLeavesTransferPayeesAndTheKeptOneOut() async {
		session.payeeList = [
			PayeeDetail(id: "a", name: "Fernwood", transferAccountId: nil, favorite: false, learnCategories: true, transactions: 3),
			PayeeDetail(id: "b", name: "Fernwood Market", transferAccountId: nil, favorite: false, learnCategories: true, transactions: 9),
			PayeeDetail(id: "s", name: "Savings", transferAccountId: "savings", favorite: false, learnCategories: false, transactions: 4)
		]
		let payees = PayeesModel(workspace: await workspace())
		await payees.load()
		payees.selection = ["a", "b", "s"]
		#expect(payees.mergeable.map(\.id) == ["a", "b"])
		await payees.merge(into: "b")
		#expect(session.commands == [.mergePayees(targetPayeeId: "b", payeeIds: ["a"])])
	}

	@Test func reconcilingFinishesOnlyWhenTheDifferenceIsZero() async {
		let reconcile = ReconcileModel(workspace: await workspace(), accountID: "checking")
		await reconcile.check(150)
		#expect(reconcile.result?.difference == 50)
		#expect(!reconcile.isBalanced)
		await reconcile.check(100)
		#expect(reconcile.isBalanced)
		#expect(await reconcile.finish())
		#expect(session.commands == [.finishReconcile(accountId: "checking", statementBalance: 100)])
	}

	private func waitUntil(_ condition: @MainActor () -> Bool) async {
		await eventually { condition() }
	}
}

@MainActor
struct SplitStartTests {
	@Test func splittingStartsWithTheWholeAmountOnTheFirstLine() async {
		let session = AccountsFakeSession()
		let workspace = WorkspaceModel(library: AccountsFakeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let editor = TransactionEditorModel(workspace: workspace, accountID: "checking", reader: FakeAmounts.reader)
		editor.typeAmount("412.00")
		editor.categoryID = "principal"
		editor.addSplitLine()
		#expect(editor.splits.count == 2)
		#expect(editor.splits[0].amount.text == "412.00")
		#expect(editor.splits[0].categoryID == "principal")
	}
}

@MainActor
struct OffBudgetFlipTests {
	let session = AccountsFakeSession()

	func model() async -> AccountsModel {
		let workspace = WorkspaceModel(library: AccountsFakeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let model = AccountsModel(workspace: workspace)
		await model.load()
		return model
	}

	@Test func theConfirmIsShownAndNothingIsWrittenUntilItIsConfirmed() async throws {
		let accounts = await model()
		await accounts.requestFlip("visa")
		let confirm = try #require(accounts.flipConfirm)
		#expect(session.flipsAsked == ["visa"])
		#expect(session.commands.isEmpty)
		#expect(confirm.action == "Move Off Budget")
		#expect(confirm.title == "Move SL off budget?")
		await accounts.confirmFlip()
		#expect(session.commands == [.setAccountOffBudget(accountId: "visa", offBudget: true)])
		#expect(accounts.flipConfirm == nil)
	}

	@Test func aMoveThatChangesNoFigureCanStillBeConfirmed() async throws {
		var still = AccountsFakeSession.flipPreview()
		still.effects = [OffBudgetFlipEffect(report: .expenses, before: 5, after: 5)]
		session.flip = still
		let accounts = await model()
		await accounts.requestFlip("visa")
		let confirm = try #require(accounts.flipConfirm)
		#expect(confirm.effectsHeading == nil && accounts.canFlip)
		await accounts.confirmFlip()
		#expect(session.commands == [.setAccountOffBudget(accountId: "visa", offBudget: true)])
	}

	@Test func aSheetMadeStaleByUndoIsRefreshedAndNothingIsWritten() async throws {
		let accounts = await model()
		await accounts.requestFlip("visa")
		let stale = try #require(accounts.flipConfirm)
		session.flip = AccountsFakeSession.flipPreview(rows: 3, entries: 1)
		await accounts.confirmFlip()
		let refreshed = try #require(accounts.flipConfirm, "the sheet stays up with the new counts")
		#expect(refreshed != stale)
		#expect(refreshed.summary == "This changes how 3 entries count:")
		#expect(session.commands.isEmpty)
		await accounts.confirmFlip()
		#expect(session.commands == [.setAccountOffBudget(accountId: "visa", offBudget: true)])
	}

	@Test func newCountsAreNeverConfirmedBeforeTheyreOnScreen() async throws {
		let accounts = await model()
		await accounts.requestFlip("visa")
		let drawn = try #require(accounts.flipConfirm).linesToRead
		session.flip = AccountsFakeSession.flipPreview(rows: 3, entries: 1)
		await accounts.confirmFlip(having: drawn)
		await accounts.confirmFlip(having: drawn)
		#expect(session.commands.isEmpty, "the second Return lands before the 3 entries are drawn")
		await accounts.confirmFlip()
		#expect(session.commands == [.setAccountOffBudget(accountId: "visa", offBudget: true)])
	}

	@Test func aFlipTheAccountHasAlreadyHadIsDropped() async throws {
		let accounts = await model()
		await accounts.requestFlip("visa")
		var other = AccountsFakeSession.flipPreview()
		other.toOffBudget = false
		session.flip = other
		await accounts.confirmFlip()
		#expect(accounts.flipConfirm == nil, "undo put the account where the sheet was taking it, and the reverse move is not offered")
		#expect(session.commands.isEmpty)
	}

	@Test func aConfirmThatIsNoLongerNeededWritesTheFlip() async throws {
		let accounts = await model()
		await accounts.requestFlip("visa")
		#expect(accounts.flipConfirm != nil)
		session.flip = AccountsFakeSession.flipPreview(rows: 0, entries: 0)
		await accounts.confirmFlip()
		#expect(accounts.flipConfirm == nil)
		#expect(session.commands == [.setAccountOffBudget(accountId: "visa", offBudget: true)])
	}

	@Test func twoConfirmsInARowWriteOnce() async {
		let accounts = await model()
		await accounts.requestFlip("visa")
		session.flipGate.close()
		let first = Task { await accounts.confirmFlip() }
		await eventually { session.flipsAsked.count == 2 }
		#expect(session.flipsAsked.count == 2, "the first confirm is waiting for the core")
		await accounts.confirmFlip()
		#expect(session.flipsAsked.count == 2 && session.commands.isEmpty, "the second is refused while it waits")
		session.flipGate.open()
		await first.value
		#expect(session.commands == [.setAccountOffBudget(accountId: "visa", offBudget: true)])
	}

	@Test func aCancelWhileConfirmWaitsWritesNothing() async {
		let accounts = await model()
		await accounts.requestFlip("visa")
		session.flipGate.close()
		let confirm = Task { await accounts.confirmFlip() }
		await eventually { session.flipsAsked.count == 2 }
		#expect(session.flipsAsked.count == 2, "Confirm is waiting for the core")
		accounts.cancelFlip()
		session.flipGate.open()
		await confirm.value
		#expect(session.commands.isEmpty)
		#expect(accounts.flipConfirm == nil)
	}

	@Test func cancelWritesNothing() async {
		let accounts = await model()
		await accounts.requestFlip("visa")
		accounts.cancelFlip()
		#expect(accounts.flipConfirm == nil)
		await accounts.confirmFlip()
		#expect(session.commands.isEmpty)
	}

	@Test func nothingToReclassifyIsWrittenAtOnceWithNoConfirm() async {
		session.flip = AccountsFakeSession.flipPreview(rows: 0, entries: 0)
		let accounts = await model()
		await accounts.requestFlip("visa")
		#expect(accounts.flipConfirm == nil)
		#expect(session.commands == [.setAccountOffBudget(accountId: "visa", offBudget: true)])
	}

	@Test func aCategorizedEntryAloneStillAsks() async throws {
		session.flip = AccountsFakeSession.flipPreview(rows: 0, entries: 2)
		let accounts = await model()
		await accounts.requestFlip("visa")
		let confirm = try #require(accounts.flipConfirm)
		#expect(confirm.summary == nil)
		#expect(confirm.envelopeLine == "2 entries in SL, 90.00 in all, stop counting in their envelopes.")
		#expect(session.commands.isEmpty)
	}

	@Test func theLinesReadAsTheWorkedExampleDoes() throws {
		let confirm = OffBudgetFlipConfirm(AccountsFakeSession.flipPreview(), format: MoneyFormat())
		#expect(confirm.summary == "This changes how 7 entries count:")
		#expect(confirm.changes == [
			"3 moves between accounts, 1,156.50 in all, become Unreviewed transfers.",
			"1 entry, 90.00, becomes an adjustment."
		])
		#expect(confirm.envelopeLine == "1 entry in SL, 90.00, stops counting in its envelope.")
		#expect(confirm.effectsHeading == "On Net profit for October 2026:")
		#expect(confirm.effects == ["Unreviewed transfers: 0.00 → 385.50"], "only the figures that move")
	}

	@Test func theSpecsWorkedExamplesReadAsTheyDo() {
		func preview(rows: UInt32, changes: [OffBudgetFlipChange], entries: UInt32, amount: Int64, toOff: Bool, effects: [(FlipReport, Int64, Int64)]) -> OffBudgetFlipConfirm {
			OffBudgetFlipConfirm(OffBudgetFlipPreview(
				accountId: "chk", accountName: "Checking", toOffBudget: toOff, needsConfirm: true, rowsChanged: rows, changes: changes,
				envelopeEntries: entries, envelopeAmount: amount, interest: nil, month: Month(year: 2026, month: 10),
				effects: effects.map { OffBudgetFlipEffect(report: $0.0, before: $0.1, after: $0.2) }
			), format: MoneyFormat())
		}
		let off = preview(
			rows: 7,
			changes: [
				OffBudgetFlipChange(transfer: true, outcome: .offBudgetTransfers, rows: 2, amount: 80_000),
				OffBudgetFlipChange(transfer: false, outcome: .adjustments, rows: 3, amount: 124_000)
			],
			entries: 4, amount: 174_000, toOff: true,
			effects: [(.income, 100_000, 0), (.expenses, 20_000, 0), (.netProfit, 80_000, 0), (.debtPaydown, 0, 0), (.savings, 50_000, 0), (.netCashFlow, 30_000, 0), (.unreviewedTransfers, 30_000, 0)]
		)
		#expect(off.summary == "This changes how 7 entries count:")
		#expect(off.changes == ["2 moves between accounts, 800.00 in all, become transfers outside the budget.", "3 entries, 1,240.00 in all, become adjustments."])
		#expect(off.envelopeLine == "4 entries in Checking, 1,740.00 in all, stop counting in their envelopes.")
		#expect(off.effects == [
			"Income: 1,000.00 → 0.00", "Expenses: 200.00 → 0.00", "Net profit: 800.00 → 0.00", "Savings: 500.00 → 0.00",
			"Net cash flow: 300.00 → 0.00", "Unreviewed transfers: 300.00 → 0.00"
		])
		let back = preview(
			rows: 7,
			changes: [
				OffBudgetFlipChange(transfer: false, outcome: .income, rows: 1, amount: 100_000),
				OffBudgetFlipChange(transfer: false, outcome: .expenses, rows: 2, amount: 24_000),
				OffBudgetFlipChange(transfer: true, outcome: .savings, rows: 1, amount: 50_000),
				OffBudgetFlipChange(transfer: true, outcome: .unreviewedTransfers, rows: 1, amount: 30_000)
			],
			entries: 4, amount: 174_000, toOff: false, effects: []
		)
		#expect(back.changes == [
			"1 entry, 1,000.00, becomes Income.", "2 entries, 240.00 in all, become Expenses.",
			"1 move between accounts, 500.00, becomes Savings.", "1 move between accounts, 300.00, becomes Unreviewed transfers."
		])
		#expect(back.envelopeLine == "4 entries in Checking, 1,740.00 in all, start counting in their envelopes.")
		let alone = preview(rows: 0, changes: [], entries: 1, amount: 123_400, toOff: true, effects: [(.expenses, 0, 0), (.netProfit, 0, 0)])
		#expect(alone.summary == nil)
		#expect(alone.envelopeLine == "1 entry in Checking, 1,234.00, stops counting in its envelope.")
		#expect(alone.effectsHeading == nil)
		#expect(alone.effects.isEmpty)
		let single = preview(
			rows: 1, changes: [OffBudgetFlipChange(transfer: false, outcome: .adjustments, rows: 1, amount: 1_234)],
			entries: 1, amount: 1_234, toOff: true, effects: [(.expenses, 1_234, 0), (.netProfit, -1_234, 0), (.netCashFlow, -1_234, 0)]
		)
		#expect(single.summary == "This changes how 1 entry counts:")
		#expect(single.changes == ["1 entry, 12.34, becomes an adjustment."])
		#expect(single.envelopeLine == "1 entry in Checking, 12.34, stops counting in its envelope.")
		#expect(single.effects == ["Expenses: 12.34 → 0.00", "Net profit: −12.34 → 0.00", "Net cash flow: −12.34 → 0.00"])
	}

	@Test func comingBackOnBudgetSaysStartCountingAndNamesTheOtherAction() throws {
		var preview = AccountsFakeSession.flipPreview()
		preview.toOffBudget = false
		let confirm = OffBudgetFlipConfirm(preview, format: MoneyFormat())
		#expect(confirm.action == "Move On Budget")
		#expect(confirm.title == "Move SL on budget?")
		#expect(confirm.envelopeLine == "1 entry in SL, 90.00, starts counting in its envelope.")
	}

	@Test func whenNoFigureMovesNothingIsSaidAboutTheMonth() {
		var preview = AccountsFakeSession.flipPreview()
		preview.effects = [OffBudgetFlipEffect(report: .expenses, before: 5, after: 5)]
		let confirm = OffBudgetFlipConfirm(preview, format: MoneyFormat())
		#expect(confirm.effectsHeading == nil && confirm.isWorkedOut)
		#expect(confirm.effects.isEmpty)
	}
}
