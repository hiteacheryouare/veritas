import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

final class TransferFakeSession: BudgetSession, @unchecked Sendable {
	let canExport = true
	let canPlanTransfers = true
	/// Reads that fail, by name.
	@Guarded var faults: [String: FfiError] = [:]
	@Guarded var calls: [String] = []
	@Guarded var commands: [Command] = []
	@Guarded var question: TransferQuestion?
	static let leaving = TransferQuestion(outsideAccountId: "brokerage", outsideName: "Brokerage", incoming: false, answer: nil, categoryId: nil, incomeOffered: false, leaves: nil, borrowed: false)
	@Guarded var toLoan = false
	@Guarded var debt = KindTarget.none
	@Guarded var savings = KindTarget.none
	@Guarded var reclassified: UInt64 = 0
	@Guarded var defaults = LoanPaymentDefaults.filled()
	@Guarded var payments: [LoanPaymentDraft] = []
	@Guarded var rows: [String: RegisterRow] = [:]
	@Guarded var list = AccountList(accounts: [
		AccountDetail(id: "checking", name: "Checking", offBudget: false, closed: false, groupId: nil, cleared: 214_018, uncleared: 0, total: 214_018, note: nil, lastReconciled: nil),
		AccountDetail(id: "savings", name: "Savings", offBudget: false, closed: false, groupId: nil, cleared: 0, uncleared: 0, total: 1_240_000, note: nil, lastReconciled: nil),
		AccountDetail(id: "brokerage", name: "Brokerage", offBudget: true, closed: false, groupId: nil, cleared: 0, uncleared: 0, total: 3_180_000, note: nil, lastReconciled: nil),
		AccountDetail(id: "carloan", name: "Car loan", offBudget: true, closed: false, groupId: nil, cleared: 0, uncleared: 0, total: -980_000, note: nil, lastReconciled: nil)
	], groups: [])
	let payeeList = ["checking", "savings", "brokerage", "carloan"].map {
		PayeeDetail(id: "to-\($0)", name: $0, transferAccountId: $0, favorite: false, learnCategories: false, transactions: 0)
	}
	let month = BudgetMonth(
		month: Month(year: 2026, month: 11), firstMonth: Month(year: 2026, month: 1), lastMonth: Month(year: 2026, month: 12), toBudget: 0, toBudgetTone: .neutral, income: 0,
		fromLastMonth: 0, overspentLastMonth: 0, budgeted: 0, forNextMonth: 0, spent: 0, available: 0,
		groups: [
			EnvelopeGroup(id: "g", name: "Savings and Debt", isIncome: false, hidden: false, budgeted: 0, spent: 0, available: 0, envelopes: [
				TransferFakeSession.envelope("savings-a", "Savings"), TransferFakeSession.envelope("savings-b", "Investments"),
				TransferFakeSession.envelope("carloan-cat", "Car Loan"), TransferFakeSession.envelope("interest", "Loan interest")
			])
		],
		oldScaleNotice: nil
	)

	static func envelope(_ id: String, _ name: String) -> EnvelopeRow {
		EnvelopeRow(id: id, name: name, hidden: false, budgeted: 0, spent: 0, available: 0, carryover: false, tone: .neutral, fill: 0, note: nil)
	}

	/// Holds the reads that say what's counted twice.
	let held = HeldReads()
	/// Interest up to here is new, and the rest was added already.
	@Guarded var newInterest: Int64?
	/// What happens while a closing preview or what a rule changes is read.
	@Guarded var meanwhile: (@Sendable () async -> Void)?
	/// Which transaction in the loan a payment's other side is.
	@Guarded var asks: LoanSideQuestion?
	/// The credit a loan is left with.
	@Guarded var paysOff: Int64?
	func twice(_ interest: Int64) -> LoanInterestTwice? {
		newInterest.flatMap { interest > $0 ? LoanInterestTwice(amount: interest - $0, through: "2027-02-28", newInterest: $0, laterPayments: []) : nil }
	}
	func interestCountedElsewhere(_ draft: TransactionDraft, editing id: String?) async throws -> InterestCountedElsewhere? {
		await held.arrive()
		return twice(abs(draft.amount)).map { .added(interest: abs(draft.amount), twice: $0) }
	}

	private func read(_ name: String) throws {
		if let fault = faults[name] { throw fault }
	}

	func interestOverview(today: String) async throws -> InterestOverview {
		try read("interest")
		return InterestOverview(accounts: [], waiting: 2, canAdd: InterestAdded(entries: 0, months: 0, month: nil))
	}

	func overview() async throws -> BudgetOverview {
		BudgetOverview(name: "Household", document: URL(filePath: "/tmp/budget"), readOnly: nil, accountGroups: [])
	}
	func undo() async throws {}
	func redo() async throws {}
	func maintain() async throws {}
	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}
	func budgetMonth(_ month: Month, today: String) async throws -> BudgetMonth { self.month }
	func perform(_ command: Command) async throws { commands.append(command) }
	func accounts() async throws -> AccountList { list }
	func payees() async throws -> [PayeeDetail] { payeeList }
	@Guarded var memory: PayeeMemory?
	func payeeMemory(_ payeeID: String) async throws -> PayeeMemory? { memory }
	@Guarded var ruleMatches: [RuleMatch] = []
	func rulePreview(_ source: RuleSource) async throws -> [RuleMatch] {
		await meanwhile?()
		return ruleMatches
	}
	func closePreview(_ categoryID: String, rows: [SplitDraft], moveLaterTo: BudgetPlace?, today: String) async throws -> ClosePreview {
		await meanwhile?()
		return ClosePreview(
			split: SplitPreview(balance: 0, unassigned: 0, rows: [], ready: true), laterBudget: [], laterTotal: 0,
			laterDefault: BudgetPlace(categoryId: nil), belowZero: nil, schedules: [], rules: [], holdsNothing: true
		)
	}
	func registerRow(_ id: String) async throws -> RegisterRow {
		try read("row")
		guard let row = rows[id] else { throw FfiError.NotFound(entity: "transaction", id: id) }
		return row
	}

	func transferPreview(from: String, to: String, amount: Int64) async throws -> TransferPreview {
		calls.append("preview \(from)→\(to) \(amount)")
		try read("preview")
		let total = { (id: String) in self.list.accounts.first { $0.id == id }?.total ?? 0 }
		return TransferPreview(
			from: BalanceAfter(accountId: from, now: total(from), after: total(from) - amount),
			to: BalanceAfter(accountId: to, now: total(to), after: total(to) + amount),
			question: question, toLoan: toLoan
		)
	}
	func kindTarget(_ kind: CategoryKind) async throws -> KindTarget {
		try read("target")
		return kind == .savings ? savings : debt
	}
	func kindChangePreview(_ categoryID: String, kind: CategoryKind) async throws -> UInt64 {
		try read("kindChange")
		return reclassified
	}
	func setCategoryKind(_ categoryID: String, kind: CategoryKind) async throws { calls.append("kind \(categoryID) \(kind)") }
	@Guarded var historyAsked: [String] = []
	func balanceHistory(_ accountID: String, from: String, to: String) async throws -> BalanceHistory {
		historyAsked.append("\(accountID) \(from)...\(to)")
		return BalanceHistory(points: [BalancePoint(date: from, balance: 100_000), BalancePoint(date: to, balance: 201_400)], change: 1.014)
	}
	@Guarded var firstDate: String? = "2026-03-04"
	func registerFirstDate(_ scope: RegisterScope, today: String) async throws -> String? { firstDate }
	func tags() async throws -> [TagSummary] { [TagSummary(name: "medical", color: "#0f8a9a", hidden: false, count: 14)] }
	@Guarded var groupHidden = false
	func kindCategoryPlan(_ kind: CategoryKind) async throws -> KindCategoryPlan {
		try read("plan")
		return KindCategoryPlan(groupName: "Savings and Debt", groupIsHidden: groupHidden)
	}
	func createKindCategory(kind: CategoryKind, name: String, unhideGroup: Bool) async throws -> String {
		calls.append("create \(name) \(kind)\(unhideGroup ? " unhiding" : "")")
		return "made"
	}
	func loanPaymentDefaults(_ loanAccountID: String, today: String) async throws -> LoanPaymentDefaults {
		try read("defaults")
		return defaults
	}
	func transferQuestion(from: String, to: String, categoryID: String?, isTransfer: Bool) async throws -> TransferQuestion? {
		try read("question")
		return question
	}
	func linkingQuestion(_ transactionIDs: [String]) async throws -> TransferQuestion? {
		try read("linking")
		return question
	}
	func loanPaymentPreview(_ payment: LoanPaymentDraft) async throws -> LoanPaymentPreview {
		try read("loanPreview")
		await held.arrive()
		let principal = payment.total - payment.interest - payment.escrow - payment.fees
		return LoanPaymentPreview(principal: principal, outstanding: 980_000, estimate: 8_003, due: newInterest == nil ? nil : LoanPaymentDue(interest: nil, blank: nil, countedTwice: twice(payment.interest)), rateE8: 9_800_000, problem: principal < 0 ? .paymentTooSmall(shortBy: -principal) : paysOff.map { .paysOff(credit: $0) }, principalFunding: 0, principalFundingAsked: 0, asks: asks)
	}
	@Guarded var billLoan: BillLoan?
	func billForm(_ billID: String?, _ bill: BillDraft, today: String) async throws -> BillForm {
		try read("billForm")
		return BillForm.quiet(for: bill, loan: billLoan)
	}
	func canMakeTransfer(_ ids: [String]) async throws -> Bool { true }
	func bills(today: String) async throws -> [BillSummary] {
		[BillSummary(
			id: "rent", name: "Rent", payeeId: nil, payeeName: nil, accountId: nil, accountName: nil, categoryId: nil,
			scheduledAmount: -90_000, isIncome: false, flow: .out, autoPost: false, nextDate: "2026-12-24", state: .active, status: .upcoming, isEnded: false,
			draft: nil, customRule: false, filing: .bill, allowedFilings: [.bill, .scheduled]
		)]
	}
	@Guarded var billPreviews = 0
	@Guarded var billPreview: BillPaymentPreview?
	func billPaymentPreview(_ payment: BillPayment, today: String) async throws -> BillPaymentPreview {
		billPreviews += 1
		try read("billPayment")
		await held.arrive()
		if var billPreview {
			if let lines = payment.lines { billPreview.lines = lines }
			let interest = abs(billPreview.lines.first { $0.part == .interest }?.amount ?? 0)
			if let twice = twice(interest) { billPreview.countedTwice = [BillInterestTwice(loanAccountId: "carloan", loanName: "Car loan", interest: interest, twice: twice)] }
			return billPreview
		}
		return BillPaymentPreview(pays: [BillPaidDate(date: "2026-12-24", amount: payment.amount)], short: nil, lines: [], restLine: nil, funding: [], asks: [], problem: nil)
	}
	func recordLoanPayment(_ payment: LoanPaymentDraft) async throws -> InterestEffect? {
		payments.append(payment)
		return nil
	}
	@Guarded var loans: [String: LoanTerms] = ["carloan": LoanTerms(rateE8: 9_800_000, payment: 41_200, paymentDay: 12, lender: "Lakeshore Credit Union")]
	@Guarded var created: [(NewAccount, LoanTerms?)] = []
	func loanTerms(_ accountID: String) async throws -> LoanTerms? { loans[accountID] }
	func setLoanTerms(_ accountID: String, _ terms: LoanTerms) async throws { loans[accountID] = terms }
	func createAccount(_ account: NewAccount, loan: LoanTerms?) async throws -> String {
		created.append((account, loan))
		return "new"
	}
	func evaluateRate(_ text: String, style: NumberStyle) async throws -> Int64 {
		guard let value = Decimal(string: text.replacing("%", with: "")) else { throw FfiError.Invalid(message: "rate") }
		return NSDecimalNumber(decimal: value * 100).int64Value
	}

	static func transfer(_ id: String, account: String, other: String, amount: Int64, counterpart: String?, category: String? = nil) -> RegisterRow {
		RegisterRow(
			id: id, accountId: account, accountName: account, date: "2026-11-04", amount: amount, payeeId: "to-\(other)", payeeName: other,
			categoryId: category, categoryName: nil, notes: nil, tags: [], cleared: true, reconciled: false,
			transferAccountId: other, counterpartId: counterpart, counterpartParentId: nil, lines: [], splitDifference: nil, startingBalance: false,
			scheduleId: nil, needsActual: nil, runningBalance: nil
		)
	}
}

final class TransferFakeLibrary: BudgetLibrary, @unchecked Sendable {
	let session: TransferFakeSession
	init(session: TransferFakeSession) { self.session = session }
	func newBudgetDirectory() -> URL { URL(filePath: "/tmp/budgets/new") }
	func open(document: URL) async throws -> any BudgetSession { session }
	func importActualZip(_ zip: URL, saveAs document: URL) async throws -> any BudgetSession { session }
	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession { session }
	func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
}

@MainActor
struct TransferTests {
	let session = TransferFakeSession()

	func workspace() async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: TransferFakeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		return workspace
	}

	func move(from: String = "checking", to: String, amount: String) async -> MoveMoneyModel {
		let model = MoveMoneyModel(workspace: await workspace(), fromID: from, reader: FakeAmounts.reader)
		await model.load()
		model.toID = to
		model.typeAmount(amount)
		await model.refreshPreview()
		return model
	}

	@Test func movingMoneyShowsBothBalancesAndWritesOnePairFromTheFromSide() async {
		// R-XFER-1
		let model = await move(to: "savings", amount: "200.00")
		#expect(model.preview?.from.after == 194_018)
		#expect(model.preview?.to.after == 1_260_000)
		#expect(!model.asksPurpose)
		#expect(await model.save())
		guard case .addTransaction(let draft) = session.commands.last else { Issue.record("no add"); return }
		#expect(draft.accountId == "checking")
		#expect(draft.amount == -20_000)
		#expect(draft.payeeId == "to-savings")
		#expect(draft.categoryId == nil)
	}

	@Test func savingAMoveTwiceWritesItOnce() async {
		let model = await move(to: "savings", amount: "200.00")
		async let first = model.save()
		async let second = model.save()
		let saved = await [first, second]
		#expect(saved.filter { $0 }.count == 1 && session.commands.count == 1)
		#expect(await !model.save(), "nor while the dialog is still closing")
		#expect(session.commands.count == 1)
	}

	@Test func theSameAccountOnBothEndsCantBeSaved() async {
		let model = await move(to: "checking", amount: "10.00")
		#expect(!model.canSave)
		#expect(model.preview == nil)
	}

	@Test func moneyLeavingTheBudgetWaitsForAnAnswerThenFilesUnderIt() async {
		// R-XFER-4, CLS-4.1: several savings envelopes, so one is picked.
		session.question = TransferFakeSession.leaving
		session.savings = .several(categoryIds: ["savings-a", "savings-b"])
		let model = await move(to: "brokerage", amount: "500.00")
		#expect(model.asksPurpose)
		#expect(!model.canSave)
		model.purpose.answer = .saving
		#expect(model.purpose.choices.map(\.id) == ["savings-a", "savings-b"])
		#expect(!model.canSave)
		await model.purpose.choose("savings-b")
		#expect(model.canSave)
		#expect(await model.save())
		guard case .addTransaction(let draft) = session.commands.last else { Issue.record("no add"); return }
		#expect(draft.categoryId == "savings-b")
		#expect(!session.calls.contains { $0.hasPrefix("kind") }, "an envelope that has the kind keeps it")
	}

	@Test func oneDebtEnvelopeIsUsedWithoutAsking() async {
		session.question = TransferFakeSession.leaving
		session.debt = .one(categoryId: "carloan-cat")
		let model = await move(to: "brokerage", amount: "50.00")
		model.purpose.answer = .debt
		#expect(model.purpose.fixedEnvelope?.name == "Car Loan")
		#expect(model.canSave)
	}

	@Test func withNoDebtEnvelopeTheChosenOneTakesTheKindAndSaysWhatChanges() async {
		// CLS-4.1 "if none exists", CLS-3.3's count.
		session.question = TransferFakeSession.leaving
		session.reclassified = 12
		let model = await move(to: "brokerage", amount: "50.00")
		model.purpose.answer = .debt
		#expect(model.purpose.needsKind)
		await model.purpose.choose("carloan-cat")
		#expect(model.purpose.reclassifies == 12)
		#expect(await model.save())
		guard case .saveTransactionWithEnvelope(let envelope, nil, let draft) = session.commands.last else { Issue.record("not one step"); return }
		#expect(envelope == .setKind(categoryId: "carloan-cat", kind: .debtPrincipal), "the kind and the transaction are one command")
		#expect(draft.payeeId == "to-brokerage" && draft.amount == -5_000)
		#expect(session.commands.count == 1)
	}

	@Test func aNewEnvelopeIsMadeWithTheKind() async {
		session.question = TransferFakeSession.leaving
		let model = await move(to: "brokerage", amount: "50.00")
		model.purpose.answer = .saving
		session.groupHidden = true
		await model.purpose.chooseNewEnvelope()
		#expect(model.purpose.newEnvelopeName == "Savings")
		#expect(model.purpose.unhidePrompt == "Your group \"Savings and Debt\" is hidden. Show it again and add \"Savings\" to it?")
		#expect(model.canSave)
		#expect(await model.save())
		guard case .saveTransactionWithEnvelope(let envelope, nil, _) = session.commands.last else { Issue.record("not one step"); return }
		#expect(envelope == .createKind(kind: .savings, name: "Savings", unhideGroup: true))
		#expect(session.commands.count == 1, "no separate create")
	}

	static func hidden(_ id: String, _ name: String, group: String = "Debt", groupHidden: Bool = false, archived: Bool = false) -> HiddenCategoryMatch {
		HiddenCategoryMatch(categoryId: id, name: name, groupId: group.lowercased(), groupName: group, groupIsHidden: groupHidden, archived: archived)
	}

	@Test func aLoneHiddenDebtEnvelopeIsShownAgainNeverMadeTwice() async {
		// CLS-4.1: 'Show "Old Loan" again and use it?', and no second envelope is offered.
		session.question = TransferFakeSession.leaving
		session.debt = .oneHidden(category: Self.hidden("old-loan", "Old Loan", groupHidden: true))
		let model = await move(to: "brokerage", amount: "50.00")
		model.purpose.answer = .debt
		#expect(model.purpose.revival?.categoryId == "old-loan", "the hidden envelope is the one offered")
		#expect(model.purpose.categoryID == "old-loan")
		#expect(!model.purpose.canCreateEnvelope, "no New envelope beside it")
		#expect(TransferPurposeModel.label(model.purpose.revivals[0]) == "Old Loan in Debt (hidden)")
		#expect(model.purpose.confirmation == .init(
			title: "Show \"Old Loan\" again and use it?",
			message: "Its group \"Debt\" is hidden and will be shown again too.",
			action: "Show and Use"
		))
		#expect(model.canSave)
		#expect(await model.save())
		#expect(session.commands.count == 1)
		guard case .saveTransactionWithEnvelope(let envelope, nil, _) = session.commands.last else { Issue.record("not one step"); return }
		#expect(envelope == .revive(kind: .debtPrincipal, categoryId: "old-loan"), "nothing is made and no kind changes")
	}

	@Test func anArchivedSavingsEnvelopeIsRestoredOrReplacedUnderAFreeName() async {
		// CLS-4.1: 'Restore "Savings" and use it?', or "Create a new category".
		session.question = TransferFakeSession.leaving
		session.savings = .oneArchived(category: Self.hidden("old-savings", "Savings", group: "Savings and Debt", archived: true))
		let model = await move(to: "brokerage", amount: "50.00")
		model.purpose.answer = .saving
		#expect(model.purpose.confirmation == .init(title: "Restore \"Savings\" and use it?", message: nil, action: "Restore and Use"))
		#expect(model.purpose.canCreateEnvelope)
		#expect(!model.purpose.choices.contains { $0.id == "old-savings" })

		await model.purpose.chooseNewEnvelope()
		#expect(model.purpose.revival == nil)
		model.purpose.newEnvelopeName = "Rainy Day"
		#expect(model.purpose.confirmation == nil, "the group isn't hidden, so a new envelope asks nothing")
		#expect(await model.save())
		#expect(session.commands.last.map { if case .saveTransactionWithEnvelope(.createKind(.savings, "Rainy Day", false), nil, _) = $0 { true } else { false } } == true)
	}

	@Test func severalHiddenMatchesAreListedAndThePickIsShownAgain() async {
		// CLS-4.1: each with its group and "(hidden)" or "(archived)", plus New envelope.
		session.question = TransferFakeSession.leaving
		session.debt = .severalHidden(categories: [
			Self.hidden("old-car", "Old Car Loan"),
			Self.hidden("student", "Student Loan Principal", group: "Old Debts", groupHidden: true, archived: true)
		])
		let model = await move(to: "brokerage", amount: "50.00")
		model.purpose.answer = .debt
		#expect(model.purpose.categoryID == nil, "nothing is picked for the person")
		#expect(!model.canSave)
		#expect(model.purpose.revivals.map(TransferPurposeModel.label) == ["Old Car Loan in Debt (hidden)", "Student Loan Principal in Old Debts (archived)"], "each names the group the core sends")
		#expect(model.purpose.canCreateEnvelope)
		await model.purpose.choose("old-car")
		#expect(model.purpose.reclassifies == nil, "showing it again changes no kinds")
		#expect(model.purpose.confirmation?.title == "Show \"Old Car Loan\" again and use it?")
		#expect(await model.save())
		#expect(session.commands.last.map { if case .saveTransactionWithEnvelope(.revive(.debtPrincipal, "old-car"), nil, _) = $0 { true } else { false } } == true)

		await model.purpose.choose("carloan-cat")
		#expect(model.purpose.revival == nil, "a visible envelope takes the kind instead")
		#expect(model.purpose.confirmation == nil)
	}

	@Test func aLoanPaymentFillsFromTheLastOneAndTheCoreBuildsTheSplit() async {
		// R-DEBT-2, DEBT-3, DEBT-6
		session.question = TransferFakeSession.leaving
		session.toLoan = true
		session.defaults = LoanPaymentDefaults.filled(total: 41_200, interest: 8_020, principalCategoryId: "carloan-cat", interestCategoryId: "interest")
		let model = MoveMoneyModel(workspace: await workspace(), fromID: "checking", reader: FakeAmounts.reader)
		await model.load()
		model.toID = "carloan"
		await model.refreshPreview()
		await model.refreshPreview()
		#expect(model.isLoanPayment)
		#expect(!model.asksPurpose, "a loan gets the split, not the question")
		#expect(model.amount.text == "412.00")
		#expect(model.interest.text == "80.20")
		#expect(model.loan?.principal == 33_180)
		#expect(model.loan?.estimate == 8_003)
		#expect(await model.save())
		#expect(session.commands.isEmpty)
		let payment = session.payments.last
		#expect(payment?.total == 41_200)
		#expect(payment?.interest == 8_020)
		#expect(payment?.principalCategoryId == "carloan-cat")
		#expect(payment?.interestCategoryId == "interest")
	}

	@Test func movingMoneyFromALoansRegisterPaysTheLoan() async {
		session.defaults = LoanPaymentDefaults.filled(fromAccountId: "savings")
		let model = MoveMoneyModel(workspace: await workspace(), fromID: "carloan", reader: FakeAmounts.reader)
		await model.load()
		#expect(model.toID == "carloan")
		#expect(model.fromID == "savings")
	}

	@Test func aNewLoanKeepsItsTermsAndTheyCanBeChangedLater() async {
		// R-DEBT-1
		let accounts = AccountsModel(workspace: await workspace())
		await accounts.load()
		#expect(accounts.loans.keys.sorted() == ["carloan"])
		let terms = accounts.loanTermsEditor()
		terms.rateText = "6.25"
		terms.paymentDay = 3
		terms.lender = "  Harbor Bank "
		let typed = await terms.terms()
		#expect(typed == LoanTerms(rateE8: 6_250_000, payment: nil, paymentDay: 3, lender: "Harbor Bank"))
		#expect(await accounts.create(name: "Mortgage", kind: .mortgage, startingBalance: 31_000_000, loan: typed))
		#expect(session.created.first?.1?.rateE8 == 6_250_000)

		let existing = accounts.loanTermsEditor(accounts.loans["carloan"])
		#expect(existing.rateText == "9.80")
		#expect(existing.lender == "Lakeshore Credit Union")
		existing.rateText = "abc"
		#expect(await existing.save(to: "carloan") == false)
		#expect(existing.problem == "We can't read abc as a rate. Enter a percent, such as 6.25.")
		#expect(workspaceAlert(of: accounts) == nil, "the rate's problem shows once, beside the field")
	}

	private func workspaceAlert(of accounts: AccountsModel) -> ErrorAlert? {
		accounts.workspace.alert
	}

	@Test func escrowAndFeesGoToTheCoreAndNothingIsBudgeted() async {
		// DEBT-2's parts. Funding the principal (DEBT-6 A.6) waits for the core's fundPrincipal (#72).
		session.toLoan = true
		session.defaults = .filled(total: 200_000, interest: 100_000, escrow: 40_000, principalCategoryId: "carloan-cat", interestCategoryId: "interest", escrowCategoryId: "savings-a")
		let model = MoveMoneyModel(workspace: await workspace(), fromID: "checking", reader: FakeAmounts.reader)
		await model.load()
		model.toID = "carloan"
		await model.refreshPreview()
		await model.refreshPreview()
		#expect(model.showsEscrowAndFees, "a last payment with escrow opens the escrow row")
		model.fees.type("25.00")
		model.feesCategoryID = "interest"
		await model.refreshPreview()
		#expect(model.loan?.principal == 57_500)
		#expect(await model.save())
		let payment = session.payments.last
		#expect(payment?.escrow == 40_000)
		#expect(payment?.fees == 2_500)
		#expect(payment?.escrowCategoryId == "savings-a")
		#expect(!session.commands.contains { if case .moveBudget = $0 { true } else { false } }, "a loan payment moves no budget")
	}

	@Test func interestAboveThePaymentCantBeSaved() async {
		// DEBT-2.2
		session.toLoan = true
		let model = await move(to: "carloan", amount: "50.00")
		model.interest.type("80.00")
		await model.refreshPreview()
		#expect(model.loan?.problem == .paymentTooSmall(shortBy: 3_000))
		#expect(!model.canSave)
	}

	@Test func editingTheIncomingSideEditsTheOutgoingLeg() async {
		// R-XFER-3: either side edits the pair; the core syncs the other.
		let incoming = TransferFakeSession.transfer("in", account: "checking", other: "savings", amount: 15_000, counterpart: "out")
		session.rows["out"] = TransferFakeSession.transfer("out", account: "savings", other: "checking", amount: -15_000, counterpart: "in")
		let model = MoveMoneyModel(workspace: await workspace(), fromID: "checking", editing: incoming, reader: FakeAmounts.reader)
		#expect(model.fromID == "savings")
		#expect(model.toID == "checking")
		await model.load()
		model.typeAmount("175.00")
		#expect(await model.save())
		guard case .editTransaction(let id, let draft) = session.commands.last else { Issue.record("no edit"); return }
		#expect(id == "out")
		#expect(draft.accountId == "savings")
		#expect(draft.amount == -17_500)
		#expect(draft.payeeId == "to-checking")
	}

	@Test func aOneSidedTransferIsEditedFromItsOwnSide() async {
		// Edge case 4: no counterpart to edit.
		let orphan = TransferFakeSession.transfer("in", account: "checking", other: "savings", amount: 15_000, counterpart: nil)
		let model = MoveMoneyModel(workspace: await workspace(), fromID: "checking", editing: orphan, reader: FakeAmounts.reader)
		await model.load()
		#expect(await model.save())
		guard case .editTransaction(let id, let draft) = session.commands.last else { Issue.record("no edit"); return }
		#expect(id == "in")
		#expect(draft.accountId == "checking")
		#expect(draft.amount == 15_000)
		#expect(draft.payeeId == "to-savings")
	}

	@Test func theRegisterChartFollowsTheDateFilterAndKeepsTheRunningBalance() async {
		// Contract v9: balanceHistory, tags and a running balance under a date range.
		let register = RegisterModel(workspace: await workspace(), scope: .account(accountId: "checking"))
		await register.setFilter { $0.from = "2026-10-10"; $0.to = "2026-11-09" }
		#expect(session.historyAsked.last == "checking 2026-10-10...2026-11-09")
		#expect(register.history?.change == 1.014)
		#expect(register.tags.map(\.name) == ["medical"])
		#expect(register.showsBalance, "a date range keeps the running balance")
		await register.setFilter { $0.tag = "medical" }
		#expect(!register.showsBalance)
	}

	/// ST-9.8: with All dates the graph runs from the first row to today, and there's none with less than a day to draw.
	@Test func theGraphRunsFromTheFirstRowToTodayAndIsGoneWithoutOne() async {
		await AppClock.$override.withValue(AppClock(day: "2026-12-26")) {
			let register = RegisterModel(workspace: await workspace(), scope: .account(accountId: "checking"))
			await register.load()
			#expect(session.historyAsked == ["checking 2026-03-04...2026-12-26"])
			#expect(register.hasGraph && register.history != nil)

			for first in ["2026-12-26", nil] {
				session.firstDate = first
				session.historyAsked = []
				await register.load()
				#expect(session.historyAsked.isEmpty, "\(first ?? "only later rows"): nothing is asked for")
				#expect(!register.hasGraph && register.history == nil)
			}

			await register.setFilter { $0.from = "2026-12-26"; $0.to = "2026-12-26" }
			#expect(!register.hasGraph, "one day is no line")
			await register.setFilter { $0.from = "2026-12-01"; $0.to = "2026-12-26" }
			#expect(register.hasGraph && session.historyAsked == ["checking 2026-12-01...2026-12-26"])

			session.historyAsked = []
			await register.setFilter { $0.from = "2026-12-01"; $0.to = "2026-12-31" }
			#expect(register.hasGraph && session.historyAsked == ["checking 2026-12-01...2026-12-26"], "this month stops today")
			#expect(register.filter.to == "2026-12-31", "and the list keeps the whole month")
			await register.setFilter { $0.from = "2027-01-01"; $0.to = "2027-01-31" }
			#expect(!register.hasGraph && register.history == nil, "a month still to come has no graph")
		}
	}

	@Test func deletingTheLoansSideNamesTheWholePayment() async {
		// DEBT-6 A.5: the core deletes the split the counterpart came from.
		var loanSide = TransferFakeSession.transfer("m", account: "carloan", other: "checking", amount: 33_180, counterpart: "l1")
		loanSide.counterpartParentId = "p"
		var payment = TransferFakeSession.transfer("p", account: "checking", other: "carloan", amount: -41_200, counterpart: nil)
		payment.transferAccountId = nil
		payment.lines = [
			RegisterLine(id: "l1", amount: -33_180, payeeId: "to-carloan", payeeName: "Car loan", categoryId: "carloan-cat", categoryName: "Car Loan", notes: nil, transferAccountId: "carloan", counterpartId: "m"),
			RegisterLine(id: "l2", amount: -8_020, payeeId: "lender", payeeName: "Lender", categoryId: "interest", categoryName: "Loan interest", notes: nil, transferAccountId: nil, counterpartId: nil)
		]
		session.rows["p"] = payment
		let register = RegisterModel(workspace: await workspace(), scope: .account(accountId: "carloan"))
		let payments = await register.paymentsDeleted(with: [loanSide])
		#expect(payments.map(\.id) == ["p"])
		#expect(register.describe(payments[0]) == "checking: To Car loan 331.80, Loan interest 80.20")
	}

	@Test func editingASplitKeepsItsTransferLine() async {
		// DEBT-6: re-saving a loan payment must not turn its principal line into an expense.
		let payment = RegisterRow(
			id: "p", accountId: "checking", accountName: "Checking", date: "2026-10-12", amount: -41_200, payeeId: "lender", payeeName: "Lender",
			categoryId: nil, categoryName: nil, notes: nil, tags: [], cleared: false, reconciled: false, transferAccountId: nil, counterpartId: nil, counterpartParentId: nil,
			lines: [
				RegisterLine(id: "l1", amount: -33_180, payeeId: "to-carloan", payeeName: "Car loan", categoryId: "carloan-cat", categoryName: "Car Loan", notes: nil, transferAccountId: "carloan", counterpartId: "m"),
				RegisterLine(id: "l2", amount: -8_020, payeeId: "lender", payeeName: "Lender", categoryId: "interest", categoryName: "Loan interest", notes: nil, transferAccountId: nil, counterpartId: nil)
			],
			splitDifference: nil, startingBalance: false, scheduleId: nil, needsActual: nil, runningBalance: nil
		)
		let editor = TransactionEditorModel(workspace: await workspace(), accountID: "checking", editing: payment, reader: FakeAmounts.reader)
		#expect(editor.splits.first?.target == .account(payeeID: "to-carloan"))
		#expect(await editor.save())
		guard case .editTransaction(_, let draft) = session.commands.last else { Issue.record("no edit"); return }
		#expect(draft.splits.map(\.payeeId) == ["to-carloan", nil])
	}

	@Test func quickEntryAsksForATransferLeavingTheBudgetAndWritesTheOnBudgetSide() async {
		// R-XFER-4 from quick entry in the off-budget account: money comes in from Checking.
		session.question = TransferFakeSession.leaving
		session.savings = .one(categoryId: "savings-a")
		let editor = TransactionEditorModel(workspace: await workspace(), accountID: "brokerage", reader: FakeAmounts.reader)
		await editor.load()
		await editor.choose(session.payeeList[0])
		editor.isDeposit = true
		editor.typeAmount("300.00")
		await editor.refreshTransfer()
		#expect(editor.transferAsks)
		#expect(session.calls.last == "preview checking→brokerage 1", "the core refuses a zero move, so the purpose is asked about one cent")
		editor.transferPurpose.answer = .saving
		#expect(await editor.save())
		guard case .addTransaction(let draft) = session.commands.last else { Issue.record("no add"); return }
		#expect(draft.accountId == "checking")
		#expect(draft.payeeId == "to-brokerage")
		#expect(draft.amount == -30_000)
		#expect(draft.categoryId == "savings-a")
	}
}
