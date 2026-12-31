import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// A read that failed or was cancelled isn't an answer: the question stays open, nothing is saved without it, and it can be asked again.
@MainActor
struct FailedReadTests {
	nonisolated static let faults: [FfiError] = [.Cancelled, .Storage(message: "disk")]

	let session = TransferFakeSession()

	private func workspace() async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: TransferFakeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		return workspace
	}

	private func move(to: String, amount: String = "50.00") async -> MoveMoneyModel {
		let model = MoveMoneyModel(workspace: await workspace(), fromID: "checking", reader: FakeAmounts.reader)
		await model.load()
		model.toID = to
		model.typeAmount(amount)
		return model
	}

	private func billCard(posts: Int64 = -90_000) -> BillCard {
		BillCard(
			billId: "rent", name: "Rent", payeeName: nil, icon: nil, accountName: nil, categoryName: nil, flow: .out, filing: .bill, allowedFilings: [.bill], inLeftToPay: true,
			amount: BillFigure(low: 90_000, high: 90_000, about: false, noAmountCount: 0), date: "2026-12-24", status: .upcoming,
			missedCount: 0, dueToday: true, laterDates: [], autoPost: false, postsAmount: posts, canSkip: true
		)
	}

	// MARK: Waiting interest

	@Test func aListOfWaitingInterestThatWontReadIsSaidUntilItReads() async {
		let workspace = await workspace()
		await workspace.refresh()
		#expect(workspace.interest?.waiting == 2 && !workspace.interestFailed)

		session.faults["interest"] = .Cancelled
		await workspace.refresh()
		#expect(workspace.interest?.waiting == 2 && !workspace.interestFailed, "cut short isn't failed")

		session.faults["interest"] = .Storage(message: "disk")
		await workspace.refresh()
		#expect(workspace.interest == nil && workspace.interestFailed)

		session.faults = [:]
		await workspace.refresh()
		#expect(workspace.interest?.waiting == 2 && !workspace.interestFailed)
	}

	// MARK: Moving money

	@Test(arguments: faults, ["preview", "target"]) func aMoveIsntSavedUntilTheCoreSaysWhetherItAsks(_ fault: FfiError, _ read: String) async {
		session.question = TransferFakeSession.leaving
		session.savings = .one(categoryId: "savings-a")
		session.faults[read] = fault
		let model = await move(to: "brokerage")
		await model.refreshPreview()
		model.purpose.answer = .saving
		#expect(!model.canSave)
		#expect(await !model.save())
		#expect(session.commands.isEmpty)

		session.faults = [:]
		await model.refreshPreview()
		#expect(model.asksPurpose && model.canSave, "asked again, the answer already given counts")
		#expect(await model.save())
		guard case .addTransaction(let draft) = session.commands.last else { Issue.record("no add"); return }
		#expect(draft.categoryId == "savings-a")
	}

	@Test(arguments: faults, ["loanPreview", "defaults"]) func aLoanPaymentIsntSavedWithoutItsSplit(_ fault: FfiError, _ read: String) async {
		session.toLoan = true
		session.defaults = .filled(total: 41_200, interest: 8_020, principalCategoryId: "carloan-cat", interestCategoryId: "interest")
		session.faults[read] = fault
		let model = await move(to: "carloan", amount: "412.00")
		await model.refreshPreview()
		model.principalCategoryID = "carloan-cat"
		#expect(!model.canSave)
		#expect(await !model.save())
		#expect(session.payments.isEmpty && session.commands.isEmpty)

		session.faults = [:]
		await model.refreshPreview()
		#expect(model.interest.text == "80.20", "the last payment's figures still fill in")
		await model.refreshPreview()
		#expect(await model.save())
		#expect(session.payments.last?.interest == 8_020)
	}

	@Test(arguments: faults) func anotherAccountsAnswerDoesntCount(_ fault: FfiError) async {
		let model = await move(to: "savings")
		await model.refreshPreview()
		#expect(model.canSave)
		session.question = TransferFakeSession.leaving
		session.faults["preview"] = fault
		model.toID = "brokerage"
		#expect(!model.canSave, "Savings asked nothing, and that says nothing about Brokerage")
		#expect(await !model.save())
		#expect(session.commands.isEmpty)
	}

	@Test(arguments: faults) func aTransferWhoseOtherSideCouldntBeReadIsntTakenForAOneSidedOne(_ fault: FfiError) async {
		session.faults["row"] = fault
		let incoming = TransferFakeSession.transfer("in", account: "checking", other: "savings", amount: 15_000, counterpart: "out")
		let model = MoveMoneyModel(workspace: await workspace(), fromID: "checking", editing: incoming, reader: FakeAmounts.reader)
		await model.load()
		await model.refreshPreview()
		#expect(!model.canSave)
		#expect(await !model.save())
		#expect(session.commands.isEmpty)
	}

	@Test func aTransferWhoseOtherSideIsGoneIsEditedFromItsOwn() async {
		let incoming = TransferFakeSession.transfer("in", account: "checking", other: "savings", amount: 15_000, counterpart: "gone")
		let model = MoveMoneyModel(workspace: await workspace(), fromID: "checking", editing: incoming, reader: FakeAmounts.reader)
		await model.load()
		await model.refreshPreview()
		#expect(await model.save())
		guard case .editTransaction("in", _) = session.commands.last else { Issue.record("no edit"); return }
	}

	@Test(arguments: faults) func quickEntryAsksAgainBeforeItSavesATransfer(_ fault: FfiError) async {
		session.question = TransferFakeSession.leaving
		session.savings = .one(categoryId: "savings-a")
		session.faults["question"] = fault
		let editor = TransactionEditorModel(workspace: await workspace(), accountID: "checking", reader: FakeAmounts.reader)
		await editor.load()
		await editor.choose(session.payeeList[2])
		editor.typeAmount("300.00")
		await editor.refreshTransfer()
		#expect(await !editor.save())
		#expect(session.commands.isEmpty)

		session.faults = [:]
		#expect(await !editor.save(), "now it knows there's a question")
		#expect(editor.transferAsks && session.commands.isEmpty)
		editor.transferPurpose.answer = .saving
		#expect(await editor.save())
		guard case .addTransaction(let draft) = session.commands.last else { Issue.record("no add"); return }
		#expect(draft.categoryId == "savings-a")
	}

	@Test(arguments: faults) func markAsMoveMoneyDoesNothingWhenItCantAsk(_ fault: FfiError) async {
		session.question = TransferQuestion(outsideAccountId: "brokerage", outsideName: "Brokerage", incoming: true, answer: nil, categoryId: nil, incomeOffered: true, leaves: nil, borrowed: false)
		session.rows["a"] = TransferFakeSession.transfer("a", account: "brokerage", other: "checking", amount: -5_000, counterpart: nil)
		session.rows["b"] = TransferFakeSession.transfer("b", account: "checking", other: "brokerage", amount: 5_000, counterpart: nil)
		session.faults["linking"] = fault
		let register = RegisterModel(workspace: await workspace(), scope: .all)
		register.selection = ["a", "b"]
		await register.refreshMakeTransfer()
		#expect(register.canMakeTransfer)
		#expect(await !register.makeTransfer())
		#expect(session.commands.isEmpty && register.linking == nil)

		session.faults = [:]
		#expect(await !register.makeTransfer())
		#expect(session.commands.isEmpty && register.linking != nil, "it asks where the money is from")
	}

	@Test func markAsMoveMoneySaysItCantShowTheEnvelopesUntilItCan() async throws {
		session.question = TransferQuestion(outsideAccountId: "brokerage", outsideName: "Brokerage", incoming: true, answer: nil, categoryId: nil, incomeOffered: true, leaves: nil, borrowed: false)
		session.rows["a"] = TransferFakeSession.transfer("a", account: "brokerage", other: "checking", amount: -5_000, counterpart: nil)
		session.rows["b"] = TransferFakeSession.transfer("b", account: "checking", other: "brokerage", amount: 5_000, counterpart: nil)
		let workspace = await workspace()
		let register = RegisterModel(workspace: workspace, scope: .all)
		register.selection = ["a", "b"]
		await register.refreshMakeTransfer()
		_ = await register.makeTransfer()
		let linking = try #require(register.linking)

		session.faults["target"] = .Storage(message: "disk")
		await linking.load()
		#expect(linking.failure?.attempts == 1 && !linking.canSave)
		#expect(workspace.alert == nil, "the sheet says so itself")
		await linking.load()
		#expect(linking.failure?.attempts == 2)

		session.faults = [:]
		await linking.load()
		#expect(linking.failure == nil)
		linking.purpose.answer = .other
		await linking.purpose.choose("savings-a")
		#expect(linking.canSave)
	}

	// MARK: The envelope a kind of money goes in

	@Test(arguments: faults) func anEnvelopeIsntPickedUntilWhatItChangesIsKnown(_ fault: FfiError) async {
		let purpose = TransferPurposeModel(workspace: await workspace())
		purpose.answer = .debt
		await purpose.load(envelopes: session.month.groups)
		session.faults = ["kindChange": fault, "plan": fault]
		await purpose.choose("carloan-cat")
		#expect(purpose.categoryID == nil && !purpose.isAnswered)
		await purpose.chooseNewEnvelope()
		#expect(!purpose.createsEnvelope && !purpose.isAnswered, "a hidden group would have been shown without asking")

		session.faults = [:]
		session.reclassified = 3
		await purpose.choose("carloan-cat")
		#expect(purpose.reclassifies == 3 && purpose.isAnswered)
	}

	// MARK: Split lines

	@Test(arguments: faults, ["question", "preview", "target"]) func aSplitLineWaitsForItsSuggestedEnvelope(_ fault: FfiError, _ read: String) async {
		session.question = TransferFakeSession.leaving
		session.toLoan = true
		session.debt = .one(categoryId: "carloan-cat")
		let editor = TransactionEditorModel(workspace: await workspace(), accountID: "checking", reader: FakeAmounts.reader)
		await editor.load()
		editor.typeAmount("300.00")
		editor.addSplitLine()
		session.faults[read] = fault
		await editor.choose(.account(payeeID: "to-carloan"), for: editor.splits[0])
		#expect(await !editor.save())
		#expect(session.commands.isEmpty)

		session.faults = [:]
		#expect(await !editor.save() && editor.splits[0].categoryID == "carloan-cat", "it's filled in now, and hasn't been on screen")
		#expect(await editor.save())
		guard case .addTransaction(let draft) = session.commands.last else { Issue.record("no add"); return }
		#expect(draft.splits.first?.categoryId == "carloan-cat")
	}

	@Test(arguments: faults) func aBillsLineWaitsForItsEnvelopeUnlessOneIsPicked(_ fault: FfiError) async {
		session.question = TransferFakeSession.leaving
		let bills = BillsModel(workspace: await workspace())
		await bills.load()
		let split = BillSplitModel(lines: nil, model: bills)
		split.start(envelope: "interest")
		session.faults["question"] = fault
		await split.choose(.account(payeeID: "to-brokerage"), for: split.lines[1], account: "checking", isIncome: false)
		var draft = BillDraft(name: nil, payeeId: nil, accountId: "checking", amount: .exact(amount: 90_000), date: .once(date: "2026-12-24"), categoryId: nil, autoPost: false)
		#expect(await !split.write(to: &draft))
		#expect(draft.lines == nil)
		split.lines[1].categoryID = "savings-b"
		#expect(await split.write(to: &draft))
		#expect(draft.lines?.last?.categoryId == "savings-b")
	}

	@Test func theLineThatTookTheRestWaitsForAFigureWhenTheRestIsntKnown() async {
		let bills = BillsModel(workspace: await workspace())
		await bills.load()
		let split = BillSplitModel(lines: nil, model: bills)
		split.start(envelope: nil)
		split.takeRest(split.lines[1])
		var draft = BillDraft(name: nil, payeeId: nil, accountId: "checking", amount: .exact(amount: 90_000), date: .once(date: "2026-12-24"), categoryId: nil, autoPost: false)
		#expect(await !split.write(to: &draft), "it isn't saved as 0")
		#expect(split.problem != nil)
	}

	// MARK: Bills

	@Test(arguments: faults, ["billForm", "target"]) func aLoansBillAsksForItsPrincipalOnceTheCoreAnswers(_ fault: FfiError, _ read: String) async throws {
		session.debt = .one(categoryId: "carloan-cat")
		let bills = BillsModel(workspace: await workspace())
		await bills.load()
		await bills.startNew(.bill)
		session.billLoan = BillLoan(accountId: "carloan", name: "Car loan", hasPaymentsOutside: false)
		var editing = try #require(bills.editing)
		editing.other = .account(accountId: "carloan")
		let loans = BillLoanModel(model: bills, bill: editing)
		session.faults[read] = fault
		#expect(await bills.read(&editing) == (read != "billForm"), "a save waits for the answer")
		await loans.take(editing)
		#expect(read == "billForm" ? loans.loan == nil : !loans.principal.isAnswered)

		session.faults = [:]
		#expect(await bills.read(&editing))
		await loans.take(editing)
		#expect(loans.loan?.accountId == "carloan")
		#expect(loans.principal.isAnswered && loans.principal.categoryID == "carloan-cat")
	}

	@Test func markPaidAsksAgainOnlyWhenSomethingChangedOrTheReadFailed() async {
		let bills = BillsModel(workspace: await workspace())
		await bills.load()
		let pay = BillPayModel(card: billCard(), model: bills)
		session.faults["billPayment"] = .Storage(message: "disk I/O error")
		await pay.follow()
		#expect(session.billPreviews == 1 && !pay.canSave)

		session.faults = [:]
		await pay.follow()
		#expect(session.billPreviews == 2 && pay.canSave)
		await pay.follow()
		#expect(session.billPreviews == 2 && pay.canSave, "the sheet opens on what was already read")

		pay.amount.type("60.00")
		await pay.follow()
		#expect(session.billPreviews == 3 && pay.preview?.pays.first?.amount == -6_000)
		pay.date = pay.date.addingTimeInterval(86_400)
		await pay.follow()
		#expect(session.billPreviews == 4)
	}

	@Test func onlyTheLoanWithAddedInterestIsWarnedAboutWhenTwoShareAName() async {
		let bills = BillsModel(workspace: await workspace())
		await bills.load()
		let line = { (loan: String) in
			BillPaymentLine(amount: -4_500, payeeId: "to-\(loan)", categoryId: "interest", notes: nil, loanAccountId: loan, part: .interest)
		}
		let twice = BillInterestTwice(
			loanAccountId: "other", loanName: "Car", interest: 4_500,
			twice: LoanInterestTwice(amount: 1_000, through: "2027-02-28", newInterest: 3_500, laterPayments: [])
		)
		session.billPreview = BillPaymentPreview(
			pays: [], short: nil, lines: [line("carloan"), line("other")], restLine: nil, funding: [], asks: [], problem: nil, countedTwice: [twice]
		)
		let pay = BillPayModel(card: billCard(), model: bills)
		await pay.refresh()
		let warned = pay.sections.filter { pay.warning(for: $0) != nil }
		#expect(pay.sections.count == 2 && warned.map(\.loanAccountID) == ["other"])
	}

	@Test(arguments: faults + [.Invalid(message: "That date has moved on.")]) func markPaidWritesNothingWithoutAPreview(_ fault: FfiError) async {
		let bills = BillsModel(workspace: await workspace())
		await bills.load()
		let pay = BillPayModel(card: billCard(), model: bills)
		session.faults["billPayment"] = fault
		await pay.refresh()
		#expect(!pay.canSave)
		if case .Cancelled = fault {} else { #expect(pay.isRefused, "Mark Paid stays on, since pressing it says why") }
		#expect(await !pay.save())
		#expect(session.commands.isEmpty)
		if case .Invalid(let message) = fault { #expect(bills.problem(for: "rent") == message) }

		session.faults = [:]
		#expect(await pay.save())
		#expect(session.commands.count == 1)
		#expect(!pay.isRefused)
	}
}
