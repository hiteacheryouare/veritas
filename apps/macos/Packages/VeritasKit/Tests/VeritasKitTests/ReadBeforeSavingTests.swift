import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Save goes ahead only for the lines that were on screen when it was pressed, and only once the newest check has its answer.
@MainActor
struct ReadBeforeSavingTests {
	private typealias Save = @MainActor (LinesToRead) async -> Bool
	private let session = TransferFakeSession()

	private func workspace() async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: TransferFakeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		return workspace
	}

	private var written: Int { session.commands.count + session.payments.count }

	/// Save is waiting for its own check when the screen begins another, and the warning is in the newest one.
	private func overtaken(_ save: @escaping Save, having read: LinesToRead, by check: @escaping @MainActor () async -> Void) async throws -> Bool {
		session.held.isHolding = true
		let saving = Task { await save(read) }
		try await session.held.wait(for: 1)
		let checking = Task { await check() }
		try await session.held.wait(for: 2)
		while await session.held.releaseFirst() {}
		session.held.isHolding = false
		while await session.held.releaseFirst() {}
		await checking.value
		return await saving.value
	}

	@Test func aLineIsNewWhenItWasntThereOrSaysSomethingElse() {
		let read = LinesToRead(warnings: ["rate": "425.00% is a lot", "unpaid": nil], notes: ["adds": .init(4_000, says: "Adds 40.00")])
		#expect(!read.hasNew(since: read))
		#expect(!LinesToRead().hasNew(since: read), "one that went away has nothing to read")
		#expect(LinesToRead(warnings: ["rate": "430.00% is a lot"]).newWarnings(since: read) == ["430.00% is a lot"])
		#expect(LinesToRead(warnings: ["unpaid": "It's lower"]).hasNew(since: read))
		let more = LinesToRead(notes: ["adds": .init(4_100, says: "Adds 41.00")])
		#expect(more.newLines(since: read) == ["Adds 41.00"])
		#expect(more.hasNew(since: read) && more.newWarnings(since: read).isEmpty)
	}

	@Test func anOvertakenReadReturnsOnlyOnceTheNewestHasItsAnswer() async throws {
		let reading = NewestRead(await workspace()), held = HeldReads()
		held.isHolding = true
		var answers: [Int] = []
		func read(_ number: Int) -> Task<[Int], Never> {
			Task {
				await reading { isOvertaken in
					await held.arrive()
					if !isOvertaken() { answers.append(number) }
				}
				return answers
			}
		}
		let first = read(1)
		try await held.wait(for: 1)
		let second = read(2)
		try await held.wait(for: 2)
		await held.releaseFirst()
		#expect(answers.isEmpty)
		await held.releaseFirst()
		#expect(await first.value == [2])
		#expect(await second.value == [2])
	}

	// MARK: A budget that keeps changing

	private static let rename = Command.renameCategory(categoryId: "savings-a", name: "Trips")

	/// The last try still counts, and one more than that is never made.
	@Test func aCheckEndsWhenTheBudgetKeepsChanging() async {
		let workspace = await workspace(), limit = ChecksBeforeSaving.limit
		for changes in [limit - 1, limit, .max] {
			var checks = 0
			let draft = await workspace.checked({ "as typed" }) {
				checks += 1
				if checks <= changes { await workspace.perform(Self.rename) }
			}
			#expect(checks == limit)
			#expect(draft == (changes < limit ? "as typed" : nil))
			#expect(workspace.alert == (changes < limit ? nil : ErrorPresentation.keepsChanging))
			workspace.alert = nil
		}
	}

	@Test func aCheckEndsWhenWhatIsTypedKeepsChanging() async {
		let workspace = await workspace()
		var typed = 0
		#expect(await workspace.checked({ typed }) { typed += 1 } == nil)
		#expect(typed == ChecksBeforeSaving.limit && workspace.alert == ErrorPresentation.keepsChanging)
	}

	/// The screen begins a read for every change, and each one takes the last one's place.
	@Test(.timeLimit(.minutes(1))) func waitingForTheNewestReadEndsWhenTheBudgetKeepsChanging() async {
		let workspace = await workspace(), reading = NewestRead(workspace)
		var isChanging = true, reads = 0
		@MainActor func read() async {
			await reading { _ in
				reads += 1
				await workspace.perform(Self.rename)
				guard isChanging else { return }
				Task { await read() }
				await Task.yield()
			}
		}
		let draft = await workspace.checked({ "as typed" }, by: read)
		isChanging = false
		#expect(draft == nil && workspace.alert == ErrorPresentation.keepsChanging && reads >= ChecksBeforeSaving.limit)
	}

	@Test func closingAnEnvelopeSavesNothingWhenItCannotFinishChecking() async {
		let workspace = await workspace()
		let split = BudgetSplitModel(workspace: workspace, job: .close, categoryID: "savings-a", name: "Savings")
		session.meanwhile = { await workspace.perform(Self.rename) }
		#expect(await !split.save(having: split.linesToRead))
		#expect(workspace.alert == ErrorPresentation.keepsChanging && split.problem == nil && !split.isSaved)
		#expect(session.commands.allSatisfy { $0 == Self.rename })
	}

	// MARK: Moving money

	private func payment(interest: String = "20.00") async -> MoveMoneyModel {
		session.toLoan = true
		session.newInterest = 3_000
		session.defaults = .filled(total: 41_200, interest: 2_000, principalCategoryId: "carloan-cat", interestCategoryId: "interest")
		let pay = MoveMoneyModel(workspace: await workspace(), fromID: "checking", reader: FakeAmounts.reader)
		await pay.load()
		pay.toID = "carloan"
		await pay.refreshPreview()
		pay.interest.type(interest)
		await pay.refreshPreview()
		return pay
	}

	@Test func moveMoneyNeverSavesPastAWarningNobodyHasSeen() async throws {
		let pay = await payment()
		#expect(pay.canSave && pay.countedTwice == nil, "\(pay.problem ?? "")")
		let read = pay.linesToRead
		pay.interest.type("80.20")
		#expect(await !pay.save(having: read), "it was typed since the last check")
		#expect(pay.countedTwice?.amount == 5_020)
		#expect(await !pay.save(having: read) && written == 0, "it's known, and still not on screen")
		#expect(await !pay.saveUsingOurInterest(having: read) && pay.interest.text == "80.20" && written == 0)
		#expect(await pay.save(having: pay.linesToRead), "\(pay.problem ?? "")")
		#expect(session.payments.map(\.interest) == [8_020])
	}

	@Test func moveMoneyWaitsForTheNewestCheck() async throws {
		let pay = await payment(), read = pay.linesToRead
		pay.interest.type("80.20")
		#expect(try await !overtaken(pay.save(having:), having: read, by: pay.refreshPreview))
		#expect(pay.countedTwice?.amount == 5_020 && written == 0)
		#expect(await pay.save(having: pay.linesToRead))
	}

	/// It isn't a warning, and it still stops the first press, so it's read out too.
	@Test func moveMoneyReadsOutThatItPaysOffTheLoan() async throws {
		let pay = await payment(), read = pay.linesToRead
		session.paysOff = 500
		#expect(await !pay.save(having: read) && written == 0)
		#expect(pay.linesToRead.newWarnings(since: read).isEmpty)
		#expect(pay.linesToRead.newLines(since: read) == ["This pays off the loan and leaves a credit of $5.00."])
		#expect(await pay.save(having: pay.linesToRead) && written == 1)
	}

	/// What's written is what was checked, whatever is typed while the check runs.
	@Test func moveMoneyNeverSavesAFigureTypedDuringItsCheck() async throws {
		let pay = await payment(), read = pay.linesToRead
		session.held.isHolding = true
		let saving = Task { await pay.save(having: read) }
		try await session.held.wait(for: 1)
		pay.interest.type("80.20")
		session.held.isHolding = false
		while await session.held.releaseFirst() {}
		#expect(await !saving.value && written == 0)
	}

	// MARK: A transaction

	private func charge(_ amount: String) async -> TransactionEditorModel {
		session.newInterest = 3_000
		let editor = TransactionEditorModel(workspace: await workspace(), accountID: "carloan", reader: FakeAmounts.reader)
		await editor.load()
		editor.typePayee("Interest charge")
		editor.typeAmount(amount)
		return editor
	}

	@Test func aTransactionNeverSavesPastAWarningNobodyHasSeen() async throws {
		let editor = await charge("80.20"), read = editor.linesToRead
		#expect(await !editor.save(having: read), "nothing had checked it yet")
		#expect(editor.countedElsewhere != nil)
		#expect(await !editor.save(having: read) && written == 0, "it's known, and still not on screen")
		#expect(await editor.save(having: editor.linesToRead), "\(editor.problem ?? "")")
		#expect(written == 1)
	}

	@Test func aTransactionWaitsForTheNewestCheckAndIsWrittenOnce() async throws {
		let editor = await charge("20.00"), read = editor.linesToRead
		editor.typeAmount("80.20")
		#expect(try await !overtaken(editor.save(having:), having: read, by: editor.refreshCounted))
		#expect(editor.countedElsewhere != nil && written == 0)
		async let first = editor.save()
		async let second = editor.save()
		#expect(await [first, second].filter(\.self).count == 1)
		#expect(await !editor.save(having: editor.linesToRead) && written == 1, "a press while it closes writes nothing")
	}

	// MARK: Marking a bill paid

	private func bill(interest: String, escrow: Int64? = nil, in workspace: WorkspaceModel? = nil) async throws -> BillPayModel {
		let line = { (amount: Int64, part: LoanPaymentPart) in
			BillPaymentLine(amount: amount, payeeId: "to-carloan", categoryId: "interest", notes: nil, loanAccountId: "carloan", part: part)
		}
		session.newInterest = 3_000
		session.billPreview = BillPaymentPreview(
			pays: [BillPaidDate(date: "2026-12-24", amount: -90_000)], short: nil, lines: [BillPaymentLine(amount: -88_000, payeeId: "to-carloan", categoryId: "interest", notes: nil, loanAccountId: "carloan", part: nil), line(-2_000, .interest)], restLine: 0, funding: [], asks: [], problem: nil
		)
		if let escrow {
			session.billPreview?.lines[0].amount += escrow
			session.billPreview?.lines.append(line(-escrow, .escrow))
		}
		let opened = if let workspace { workspace } else { await self.workspace() }
		let bills = BillsModel(workspace: opened)
		await bills.load()
		let pay = BillPayModel(card: BillCard(
			billId: "rent", name: "Car", payeeName: nil, icon: nil, accountName: nil, categoryName: nil, flow: .out, filing: .bill, allowedFilings: [.bill], inLeftToPay: true,
			amount: BillFigure(low: 90_000, high: 90_000, about: false, noAmountCount: 0), date: "2026-12-24", status: .upcoming,
			missedCount: 0, dueToday: true, laterDates: [], autoPost: false, postsAmount: -90_000, canSkip: true
		), model: bills)
		await pay.refresh()
		try #require(pay.canSave && pay.countedTwice.isEmpty, "\(pay.linesProblem ?? "")")
		return pay
	}

	private func typeInterest(_ text: String, in pay: BillPayModel) throws {
		try #require(pay.lines.first { $0.value.part == .interest }?.field).type(text)
	}

	@Test func markPaidNeverSavesPastAWarningNobodyHasSeen() async throws {
		let pay = try await bill(interest: "20.00"), read = pay.linesToRead
		try typeInterest("80.20", in: pay)
		#expect(await !pay.save(having: read), "it was typed since the last check")
		#expect(pay.countedTwice.map(\.twice.amount) == [5_020])
		#expect(await !pay.save(having: read) && written == 0, "it's known, and still not on screen")
		#expect(await !pay.saveUsingNewInterest(having: read) && written == 0)
		#expect(await pay.save(having: pay.linesToRead) && written == 1)
	}

	/// Opening a budget adds interest by itself, so nothing in the dialog has to change for a figure to be counted twice.
	@Test func interestAddedWhileADialogIsOpenIsWarnedAboutFirst() async throws {
		let pay = try await bill(interest: "20.00"), read = pay.linesToRead
		session.newInterest = 500
		#expect(await !pay.save(having: read) && written == 0)
		#expect(pay.countedTwice.map(\.twice.amount) == [1_500])
		#expect(await pay.save(having: pay.linesToRead) && written == 1)

		let move = await payment(), before = move.linesToRead
		session.newInterest = 500
		#expect(await !move.save(having: before) && move.countedTwice?.amount == 1_500 && session.payments.isEmpty)

		let editor = await charge("20.00")
		await editor.refreshCounted()
		let shown = editor.linesToRead
		#expect(editor.countedElsewhere == nil)
		session.newInterest = 500
		#expect(await !editor.save(having: shown) && editor.countedElsewhere != nil && written == 1)
	}

	/// Our own figure isn't a warning, and another one has to be seen too.
	@Test func markPaidNeverSavesAnotherFigureOfOurs() async throws {
		let pay = try await bill(interest: "20.00"), read = pay.linesToRead
		session.billPreview?.lines[1].amount = -2_100
		session.billPreview?.lines[0].amount = -87_900
		#expect(await !pay.save(having: read) && written == 0)
		#expect(pay.linesToRead.newLines(since: read) == ["Principal, 879.00", "Interest about 21.00"])
		#expect(await pay.save(having: pay.linesToRead) && written == 1)
	}

	private enum Filled: CaseIterable { case amount, envelope, principalToBudget }

	/// A payment from another Mac can bring another escrow or envelope while Mark Paid is open.
	@Test(arguments: Filled.allCases) private func markPaidNeverSavesWhatItFilledInBeforeItWasRead(_ changed: Filled) async throws {
		let pay = try await bill(interest: "20.00", escrow: 2_000)
		func funding(_ asked: Int64) -> [PrincipalFunding] { [PrincipalFunding(categoryId: "carloan-cat", categoryName: "Car Loan", asked: asked, budgeted: asked)] }
		session.billPreview?.funding = funding(86_000)
		pay.budgetsPrincipal = true
		await pay.refresh()
		let read = pay.linesToRead
		let says: [String]
		switch changed {
		case .amount:
			session.billPreview?.lines[2].amount = -9_000
			session.billPreview?.lines[0].amount = -79_000
			says = ["Principal, 790.00", "Escrow, 90.00"]
		case .envelope:
			session.billPreview?.lines[2].categoryId = "savings-a"
			says = ["Escrow"]
		case .principalToBudget:
			session.billPreview?.funding = funding(79_000)
			says = [BillWords.budget([PrincipalToBudget(envelope: "Car Loan", amount: 79_000)], format: MoneyFormat())]
		}
		#expect(await !pay.save(having: read) && written == 0)
		let news = pay.linesToRead.newLines(since: read)
		#expect(news.count == says.count && zip(news, says).allSatisfy { $0.hasPrefix($1) }, "\(news)")
		#expect(await !pay.save(having: read) && written == 0, "it's known, and still not on screen")
		#expect(await pay.save(having: pay.linesToRead) && written == 1)
	}

	/// The dialog reads the payment again as soon as the budget changes, so one press is enough, and a figure that was typed stays.
	@Test func markPaidFollowsTheBudgetWhileItsOpen() async throws {
		let workspace = await workspace()
		let pay = try await bill(interest: "20.00", escrow: 2_000, in: workspace)
		await pay.follow()
		let reads = session.billPreviews
		session.billPreview?.lines[2].amount = -9_000
		session.billPreview?.lines[0].amount = -79_000
		await pay.follow()
		#expect(session.billPreviews == reads, "nothing says it changed")
		await workspace.perform(Self.rename)
		await pay.follow()
		#expect(pay.lines.map(\.value.amount) == [-79_000, -2_000, -9_000] && pay.lines[2].field?.text == "90.00")

		try #require(pay.lines[2].field).type("30.00")
		await pay.follow()
		session.billPreview?.lines[2].amount = -4_000
		await workspace.perform(Self.rename)
		await pay.follow()
		#expect(pay.lines.map(\.value.amount) == [-85_000, -2_000, -3_000] && pay.lines[2].field?.text == "30.00")
		#expect(await pay.save(having: pay.linesToRead))
		let after = session.billPreviews
		await workspace.perform(Self.rename)
		await pay.follow()
		#expect(session.billPreviews == after, "what it paid isn't read as another payment while it closes")
	}

	@Test func markPaidWaitsForTheNewestCheck() async throws {
		let pay = try await bill(interest: "20.00"), read = pay.linesToRead
		try typeInterest("80.20", in: pay)
		#expect(try await !overtaken({ await pay.save(having: $0) }, having: read, by: pay.refresh))
		#expect(pay.countedTwice.map(\.twice.amount) == [5_020] && written == 0)
		#expect(await pay.save(having: pay.linesToRead) && written == 1)
	}

	// MARK: Where the money is from

	private static func deposit(outOf envelope: String?) -> TransferQuestion {
		TransferQuestion(outsideAccountId: "brokerage", outsideName: "Brokerage", incoming: true, answer: nil, categoryId: nil, incomeOffered: true, leaves: envelope, borrowed: false)
	}

	@Test func markAsMoveMoneyNeverSavesPastWhatTheDepositLeaves() async throws {
		session.question = Self.deposit(outOf: "Paycheck")
		let from = TransferFakeSession.transfer("a", account: "brokerage", other: "checking", amount: -5_000, counterpart: nil)
		let to = TransferFakeSession.transfer("b", account: "checking", other: "brokerage", amount: 5_000, counterpart: nil)
		let linking = LinkMoneyModel(workspace: await workspace(), from: from, to: to, question: Self.deposit(outOf: nil))
		await linking.load()
		linking.purpose.answer = .other
		await linking.purpose.choose("savings-a")
		let read = linking.purpose.linesToRead
		linking.purpose.ask(Self.deposit(outOf: "Paycheck"))
		#expect(linking.canSave && linking.purpose.leavesWarning != nil)
		#expect(await !linking.save(having: read) && written == 0)
		#expect(await linking.save(having: linking.purpose.linesToRead), "\(linking.problem ?? "")")
		#expect(written == 1)
	}

	/// The core's answer comes with an envelope, and another one can take its place while the dialog is open.
	private func filedUnder(_ envelope: String) -> TransferQuestion {
		var question = Self.deposit(outOf: nil)
		(question.answer, question.categoryId) = (.savings, envelope)
		return question
	}

	private func savesOnlyTheEnvelopeRead(_ lines: () -> LinesToRead, save: Save) async {
		let read = lines()
		#expect(read.newLines(since: LinesToRead()).contains("Envelope, Savings"))
		session.question = filedUnder("savings-b")
		#expect(await !save(read) && written == 0)
		#expect(lines().newLines(since: read) == ["Envelope, Investments"])
		#expect(await !save(read) && written == 0, "it's known, and still not on screen")
		#expect(await save(lines()) && written == 1)
		#expect("\(String(describing: session.commands.last))".contains("savings-b"))
	}

	@Test func anEnvelopeFilledInForMoneyMovingInIsReadFirst() async throws {
		session.savings = .several(categoryIds: ["savings-a", "savings-b"])
		session.question = filedUnder("savings-a")
		let move = MoveMoneyModel(workspace: await workspace(), fromID: "brokerage", reader: FakeAmounts.reader)
		await move.load()
		move.toID = "checking"
		move.typeAmount("50.00")
		await move.refreshPreview()
		await savesOnlyTheEnvelopeRead({ move.linesToRead }, save: move.save(having:))
	}

	@Test func anEnvelopeFilledInForATransactionThatMovesMoneyIsReadFirst() async throws {
		session.savings = .several(categoryIds: ["savings-a", "savings-b"])
		session.question = filedUnder("savings-a")
		let editor = TransactionEditorModel(workspace: await workspace(), accountID: "checking", reader: FakeAmounts.reader)
		await editor.load()
		await editor.choose(try #require(session.payeeList.first { $0.id == "to-brokerage" }))
		editor.isDeposit = true
		editor.typeAmount("50.00")
		await editor.refreshTransfer()
		await savesOnlyTheEnvelopeRead({ editor.linesToRead }, save: editor.save(having:))
	}

	@Test func anEnvelopeFilledInForMarkAsMoveMoneyIsReadFirst() async throws {
		session.savings = .several(categoryIds: ["savings-a", "savings-b"])
		session.question = filedUnder("savings-a")
		let from = TransferFakeSession.transfer("a", account: "brokerage", other: "checking", amount: -5_000, counterpart: nil)
		let to = TransferFakeSession.transfer("b", account: "checking", other: "brokerage", amount: 5_000, counterpart: nil)
		let linking = LinkMoneyModel(workspace: await workspace(), from: from, to: to, question: filedUnder("savings-a"))
		await linking.load()
		await savesOnlyTheEnvelopeRead({ linking.purpose.linesToRead }, save: linking.save(having:))
	}

	/// With one envelope of the kind, the dialog names it, so that's the one it saves.
	@Test func theOnlyEnvelopeOfAKindIsTheOneThatsSaved() async throws {
		session.savings = .several(categoryIds: ["savings-a", "savings-b"])
		session.question = filedUnder("savings-a")
		let move = MoveMoneyModel(workspace: await workspace(), fromID: "brokerage", reader: FakeAmounts.reader)
		await move.load()
		move.toID = "checking"
		move.typeAmount("50.00")
		await move.refreshPreview()
		let read = move.linesToRead
		session.savings = .one(categoryId: "savings-b")
		await move.workspace.perform(Self.rename)
		#expect(await !move.save(having: read) && written == 1 && move.purpose.fixedEnvelope?.id == "savings-b")
		#expect(await move.save(having: move.linesToRead))
		#expect("\(String(describing: session.commands.last))".contains("savings-b"))
	}

	// MARK: What we fill in

	@Test func aLoanPaymentIsReadBeforeItIsSaved() async throws {
		session.toLoan = true
		session.defaults = .filled(total: 41_200, interest: 2_000, escrow: 1_500, principalCategoryId: "carloan-cat", interestCategoryId: "interest", escrowCategoryId: "savings-a")
		let pay = MoveMoneyModel(workspace: await workspace(), fromID: "checking", reader: FakeAmounts.reader)
		await pay.load()
		pay.toID = "carloan"
		let read = pay.linesToRead
		#expect(await !pay.save(having: read) && written == 0)
		#expect(Set(pay.linesToRead.newLines(since: read)) == [
			"Amount, 412.00", "Interest, 20.00", "Escrow, 15.00", "Principal, 377.00", "Principal, Car Loan", "Interest, Loan interest", "Escrow, Savings"
		])
		#expect(await pay.save(having: pay.linesToRead) && session.payments.map(\.escrow) == [1_500])
	}

	@Test func whatAPayeeBringsToATransactionIsReadBeforeItIsSaved() async throws {
		session.memory = PayeeMemory(categoryId: "savings-a", amount: -4_000, date: "2026-11-02")
		let editor = TransactionEditorModel(workspace: await workspace(), accountID: nil, reader: FakeAmounts.reader)
		let before = editor.linesToRead
		await editor.load()
		#expect(editor.linesToRead.newLines(since: before) == ["Account, Checking"])
		let read = editor.linesToRead
		await editor.choose(PayeeDetail(id: "cafe", name: "Harbor Cafe", transferAccountId: nil, favorite: false, learnCategories: false, transactions: 1))
		#expect(await !editor.save(having: read) && written == 0)
		#expect(editor.linesToRead.newLines(since: read) == ["Amount, 40.00", "Envelope, Savings"])
		#expect(await editor.save(having: editor.linesToRead) && written == 1)
	}

	// MARK: Applying a rule

	/// Cancel closes it for good, even while the list is being read again.
	@Test func aRuleClosedWhileItsListIsReadStaysClosedAndChangesNothing() async throws {
		let match = { (amount: Int64) in
			RuleMatch(
				transactionId: "row", parentId: nil, date: "2026-11-10", accountId: "checking", amount: amount, payeeId: nil, categoryId: nil, notes: nil,
				changes: [], splitLines: [], reconciled: false, mayNeedActual: false
			)
		}
		let workspace = await workspace(), rules = RulesModel(workspace: workspace)
		session.ruleMatches = [match(-1_000)]
		await rules.preview(.saved(ruleId: "rule"))
		try #require(rules.applying?.selected == ["row"])
		await workspace.perform(Self.rename)
		session.ruleMatches = [match(-2_000)]
		session.meanwhile = { @MainActor in rules.applying = nil }
		#expect(await !rules.apply() && rules.applying == nil && written == 1, "only the rename is written")
	}

	@Test func movingMoneyInNeverSavesPastWhatTheDepositLeaves() async throws {
		session.question = Self.deposit(outOf: nil)
		let move = MoveMoneyModel(workspace: await workspace(), fromID: "brokerage", reader: FakeAmounts.reader)
		await move.load()
		move.toID = "checking"
		move.typeAmount("50.00")
		await move.refreshPreview()
		move.purpose.answer = .other
		await move.purpose.choose("savings-a")
		let read = move.linesToRead
		session.question = Self.deposit(outOf: "Paycheck")
		#expect(move.canSave)
		#expect(await !move.save(having: read) && move.purpose.leavesWarning != nil && written == 0)
		#expect(await move.save(having: move.linesToRead) && written == 1)
	}
}
