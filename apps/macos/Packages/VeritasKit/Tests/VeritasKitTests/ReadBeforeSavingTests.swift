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
		let reading = NewestRead(), held = HeldReads()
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

	private func bill(interest: String) async throws -> BillPayModel {
		let line = { (amount: Int64, part: LoanPaymentPart) in
			BillPaymentLine(amount: amount, payeeId: "to-carloan", categoryId: "interest", notes: nil, loanAccountId: "carloan", part: part)
		}
		session.newInterest = 3_000
		session.billPreview = BillPaymentPreview(
			pays: [BillPaidDate(date: "2026-12-24", amount: -90_000)], short: nil, lines: [BillPaymentLine(amount: -88_000, payeeId: "to-carloan", categoryId: "interest", notes: nil, loanAccountId: "carloan", part: nil), line(-2_000, .interest)], restLine: 0, funding: [], asks: [], problem: nil
		)
		let bills = BillsModel(workspace: await workspace())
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
		#expect(pay.linesToRead.newLines(since: read) == ["Interest about 21.00"])
		#expect(await pay.save(having: pay.linesToRead) && written == 1)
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
