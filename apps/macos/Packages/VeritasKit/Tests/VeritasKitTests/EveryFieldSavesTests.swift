import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Every field a dialog saves, changed after its first check and then saved.
@MainActor
struct EveryFieldSavesTests {
	private let session = TransferFakeSession()

	private func workspace() async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: TransferFakeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		return workspace
	}

	private func written() -> [String] { session.commands.map { "\($0)" } + session.payments.map { "\($0)" } }

	// MARK: Moving money

	private func saves(_ changes: KeyValuePairs<String, @MainActor @Sendable (MoveMoneyModel) async throws -> Void>, open: @MainActor () async throws -> MoveMoneyModel) async throws {
		try await savesEachChange(changes, open: open, lines: { $0.linesToRead }, save: { await $0.save(having: $1) }, written: written)
	}

	private func moving(to account: String) async -> MoveMoneyModel {
		let move = MoveMoneyModel(workspace: await workspace(), fromID: "checking", reader: FakeAmounts.reader)
		await move.load()
		move.toID = account
		move.typeAmount("50.00")
		await move.refreshPreview()
		return move
	}

	@Test func movingMoneyBetweenAccounts() async throws {
		try await saves([
			"amount": { $0.typeAmount("60.00") }, "date": { $0.date = try day("2026-10-02") }, "notes": { $0.notes = "For the trip" },
			"from": { $0.fromID = "brokerage" }, "to": { $0.toID = "brokerage" }
		]) { await moving(to: "savings") }
	}

	@Test func payingALoan() async throws {
		session.toLoan = true
		session.newInterest = 3_000
		session.defaults = .filled(total: 41_200, interest: 2_000, principalCategoryId: "carloan-cat", interestCategoryId: "interest")
		try await saves([
			"amount": { $0.typeAmount("500.00") }, "date": { $0.date = try day("2026-10-02") }, "notes": { $0.notes = "Extra" }, "from": { $0.fromID = "savings" },
			"interest": { $0.interest.type("25.00") }, "interest counted twice": { $0.interest.type("80.20") },
			"escrow": { $0.escrowCategoryID = "savings-a"; $0.escrow.type("5.00") }, "fees": { $0.feesCategoryID = "savings-b"; $0.fees.type("6.00") },
			"interest envelope": { $0.interestCategoryID = "savings-a" }, "principal envelope": { $0.principalCategoryID = "savings-b" },
			"the loan's side": { $0.loanSides[LoanSideQuestion(loanAccountId: "carloan", loanName: "Car loan", choices: [])] = .addNew }
		]) {
			let pay = await moving(to: "carloan")
			pay.typeAmount("412.00")
			pay.interest.type("20.00")
			await pay.refreshPreview()
			return pay
		}
	}

	@Test func movingMoneyOutOfTheBudget() async throws {
		session.question = TransferFakeSession.leaving
		session.savings = .several(categoryIds: ["savings-a", "savings-b"])
		try await saves([
			"envelope": { await $0.purpose.choose("savings-b") }, "answer": { $0.purpose.answer = .other; await $0.purpose.choose("interest") },
			"a new kind": { $0.purpose.answer = .debt; await $0.purpose.choose("carloan-cat") },
			"a new envelope": { $0.purpose.answer = .debt; await $0.purpose.chooseNewEnvelope() }, "amount": { $0.typeAmount("60.00") }
		]) {
			let move = await moving(to: "brokerage")
			move.purpose.answer = .saving
			await move.purpose.choose("savings-a")
			return move
		}
		try await saves(["its name": { $0.purpose.newEnvelopeName = "Boat fund" }]) {
			let move = await moving(to: "brokerage")
			move.purpose.answer = .debt
			await move.purpose.chooseNewEnvelope()
			return move
		}
	}

	/// The core's answer is filled in, and the person picks another envelope under it.
	@Test func anotherEnvelopeUnderTheAnswerThatWasFilledIn() async throws {
		session.question = TransferQuestion(outsideAccountId: "brokerage", outsideName: "Brokerage", incoming: false, answer: .savings, categoryId: "savings-a", incomeOffered: false, leaves: nil, borrowed: false)
		session.savings = .several(categoryIds: ["savings-a", "savings-b"])
		try await saves(["envelope": { await $0.purpose.choose("savings-b") }]) { await moving(to: "brokerage") }
	}

	@Test func markingTwoRowsAsMoveMoney() async throws {
		let deposit = TransferQuestion(outsideAccountId: "brokerage", outsideName: "Brokerage", incoming: true, answer: nil, categoryId: nil, incomeOffered: true, leaves: nil, borrowed: false)
		session.question = deposit
		let from = TransferFakeSession.transfer("a", account: "brokerage", other: "checking", amount: -5_000, counterpart: nil)
		let to = TransferFakeSession.transfer("b", account: "checking", other: "brokerage", amount: 5_000, counterpart: nil)
		try await savesEachChange([
			"envelope": { await $0.purpose.choose("savings-b") }, "answer": { $0.purpose.answer = .saving; await $0.purpose.choose("savings-a") }
		], open: { () async throws -> LinkMoneyModel in
			let linking = LinkMoneyModel(workspace: await self.workspace(), from: from, to: to, question: deposit)
			await linking.load()
			linking.purpose.answer = .other
			await linking.purpose.choose("savings-a")
			return linking
		}, lines: { $0.purpose.linesToRead }, save: { await $0.save(having: $1) }, written: written)
	}

	// MARK: A transaction

	private func saves(_ changes: KeyValuePairs<String, @MainActor @Sendable (TransactionEditorModel) async throws -> Void>, open: @MainActor () async throws -> TransactionEditorModel) async throws {
		try await savesEachChange(changes, open: open, lines: { $0.linesToRead }, save: { await $0.save(having: $1) }, written: written)
	}

	private func editor() async -> TransactionEditorModel {
		let editor = TransactionEditorModel(workspace: await workspace(), accountID: "checking", reader: FakeAmounts.reader)
		await editor.load()
		editor.typePayee("Corner Cafe")
		editor.typeAmount("12.00")
		editor.categoryID = "savings-a"
		await editor.refreshCounted()
		return editor
	}

	@Test func aTransaction() async throws {
		try await saves([
			"payee": { $0.typePayee("Harbor Market") }, "a payee typed in full, then picked": { $0.payeeID = "corner-cafe" }, "amount": { $0.typeAmount("13.00") },
			"money in": { $0.isDeposit = true }, "envelope": { $0.categoryID = "savings-b" }, "account": { $0.accountID = "savings" },
			"date": { $0.date = try day("2026-10-02") }, "notes": { $0.notes = "Lunch" }, "cleared": { $0.cleared = true }
		]) { await editor() }
	}

	@Test func aSplit() async throws {
		try await saves([
			"amount": { $0.splits[0].amount.type("9.00"); $0.splits[1].amount.type("3.00") }, "envelope": { $0.splits[1].categoryID = "savings-b" },
			"notes": { $0.splits[1].notes = "Tip" }, "an account": { await $0.choose(.account(payeeID: "to-savings"), for: $0.splits[1]) },
			"another line": { $0.addSplitLine(); $0.splits[1].amount.type("1.00"); $0.splits[2].amount.type("1.00") }
		]) {
			let split = await editor()
			split.addSplitLine()
			split.splits[0].amount.type("10.00")
			split.splits[1].amount.type("2.00")
			await split.refreshCounted()
			return split
		}
	}

	@Test func aTransferTypedAsATransaction() async throws {
		session.question = TransferFakeSession.leaving
		session.savings = .several(categoryIds: ["savings-a", "savings-b"])
		try await saves([
			"envelope": { await $0.transferPurpose.choose("savings-b") }, "answer": { $0.transferPurpose.answer = .other; await $0.transferPurpose.choose("interest") },
			"amount": { $0.typeAmount("13.00") }, "date": { $0.date = try day("2026-10-02") }, "notes": { $0.notes = "For the trip" }, "cleared": { $0.cleared = true },
			"account": { $0.accountID = "savings" }
		]) {
			let move = await editor()
			await move.choose(try #require(session.payeeList.first { $0.transferAccountId == "brokerage" }))
			await move.refreshTransfer()
			move.transferPurpose.answer = .saving
			await move.transferPurpose.choose("savings-a")
			await move.refreshCounted()
			return move
		}
	}

	// MARK: Marking a bill paid

	@Test func markingABillPaid() async throws {
		let line = { (amount: Int64, part: LoanPaymentPart?) in
			BillPaymentLine(amount: amount, payeeId: "to-carloan", categoryId: "interest", notes: nil, loanAccountId: "carloan", part: part)
		}
		session.newInterest = 3_000
		session.billPreview = BillPaymentPreview(
			pays: [BillPaidDate(date: "2026-12-24", amount: -90_000)], short: nil, lines: [line(-88_000, nil), line(-2_000, .interest)], restLine: 0, funding: [], asks: [], problem: nil
		)
		try await savesEachChange([
			"amount": { $0.amount.type("950.00") }, "date": { $0.date = try day("2026-12-20") }, "what's left": { $0.rest = .thatsAll },
			"principal's budget": { $0.budgetsPrincipal = true }, "interest": { try #require($0.lines[1].field).type("25.00") },
			"interest counted twice": { try #require($0.lines[1].field).type("80.20") }, "envelope": { $0.choose(envelope: "savings-a", for: $0.lines[1]) },
			"the loan's side": { $0.sides[LoanSideQuestion(loanAccountId: "carloan", loanName: "Car loan", choices: [])] = .addNew }
		], open: { () async throws -> BillPayModel in
			let bills = BillsModel(workspace: await workspace())
			await bills.load()
			let pay = BillPayModel(card: .init(
				billId: "rent", name: "Car", payeeName: nil, icon: nil, accountName: nil, categoryName: nil, flow: .out, filing: .bill, allowedFilings: [.bill], inLeftToPay: true,
				amount: BillFigure(low: 90_000, high: 90_000, about: false, noAmountCount: 0), date: "2026-12-24", status: .upcoming,
				missedCount: 0, dueToday: true, laterDates: [], autoPost: false, postsAmount: -90_000, canSkip: true
			), model: bills)
			await pay.refresh()
			return pay
		}, lines: { $0.linesToRead }, save: { await $0.save(having: $1) }, written: written)
	}

	// MARK: A loan's terms

	@Test func aLoansTerms() async throws {
		let terms = LoanTermsModel(workspace: await workspace(), terms: LoanTerms(rateE8: 6_500_000, payment: 41_200, paymentDay: 12, lender: nil), reader: FakeAmounts.reader)
		#expect(await terms.terms()?.payment == 41_200)
		terms.rateText = "7"
		terms.payment.type("420.00")
		terms.paymentDay = 15
		terms.lender = "Harbor Credit Union"
		#expect(await terms.save(to: "carloan"), "\(terms.problem ?? "")")
		#expect(session.loans["carloan"] == LoanTerms(rateE8: 7_000_000, payment: 42_000, paymentDay: 15, lender: "Harbor Credit Union"))
	}
}

/// Closing an envelope, covering one, and moving one's history.
@MainActor
struct EveryBudgetFieldSavesTests {
	private let session = BudgetFakeSession()

	private func screen() async -> BudgetScreenModel {
		let workspace = WorkspaceModel(library: BudgetFakeLibrary(session: session), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let screen = BudgetScreenModel(workspace: workspace, month: BudgetFakeSession.month)
		await screen.load()
		return screen
	}

	private func splitting(_ make: (BudgetScreenModel) -> BudgetSplitModel) async throws -> BudgetSplitModel {
		let split = make(await screen())
		await split.open()
		let row = try #require(split.addRow())
		split.setPlace(BudgetPlace(categoryId: "rent"), for: row)
		split.rows[1].field?.type("20.00")
		await split.refresh()
		try #require(split.canSave)
		return split
	}

	private func written() -> [String] { session.commands.map { "\($0)" } }

	@Test func closingAnEnvelope() async throws {
		try await savesEachChange([
			"place": { $0.setPlace(BudgetPlace(categoryId: "rent"), for: $0.rows[0].id); $0.setPlace(BudgetPlace(categoryId: nil), for: $0.rows[1].id) },
			"amount": { $0.rows[1].field?.type("30.00") }, "one row fewer": { $0.removeRow($0.rows[1].id) }, "later months": { $0.movesLater = true },
			"where they go": { $0.movesLater = true; $0.chosenLaterPlace = BudgetPlace(categoryId: "rent") }
		], open: { try await splitting { $0.closer(for: "groceries", name: "Groceries") } }, lines: { $0.linesToRead }, save: { await $0.save(having: $1) }, written: written)
	}

	@Test func coveringAnEnvelope() async throws {
		try await savesEachChange([
			"place": { $0.setPlace(BudgetPlace(categoryId: "rent"), for: $0.rows[0].id); $0.setPlace(BudgetPlace(categoryId: nil), for: $0.rows[1].id) },
			"amount": { $0.rows[1].field?.type("30.00") }, "one row fewer": { $0.removeRow($0.rows[1].id) }
		], open: { () async throws -> BudgetSplitModel in
			try await splitting { screen in screen.coverSplitter(for: screen.spendingEnvelopes[1], from: nil) }
		}, lines: { $0.linesToRead }, save: { await $0.save(having: $1) }, written: written)
	}

	@Test func aWarningAboutLaterMonthsThatComesUpMeanwhileIsReadFirst() async throws {
		let split = try await splitting { $0.closer(for: "groceries", name: "Groceries") }
		let read = split.linesToRead
		session.belowZero = MonthAmount(month: BudgetFakeSession.month, amount: -1_500)
		#expect(await !split.save(having: read) && split.laterWarning != nil && session.commands.isEmpty)
		#expect(await split.save(having: split.linesToRead) && session.commands.count == 1)
	}

	/// The first row takes what the others leave, which is ours to say and not typed.
	@Test func whatTheFirstRowTakesIsReadFirst() async throws {
		let split = try await splitting { $0.closer(for: "groceries", name: "Groceries") }, read = split.linesToRead
		split.rows[1].field?.type("30.00")
		#expect(await !split.save(having: read) && session.commands.isEmpty)
		#expect(split.linesToRead.newLines(since: read) == [SplitWords.spokenRest(split.format.currency(6_338))])
		#expect(await !split.save(having: read) && session.commands.isEmpty, "it's known, and still not on screen")
		#expect(await split.save(having: split.linesToRead) && session.commands.count == 1)
	}

	/// Another Mac can budget more in a later month while that budget is about to move too.
	@Test func whatMovesOutOfLaterMonthsIsReadFirst() async throws {
		session.laterBudget = [MonthAmount(month: BudgetFakeSession.month, amount: 5_000)]
		let split = try await splitting { $0.closer(for: "groceries", name: "Groceries") }
		split.movesLater = true
		await split.refresh()
		let read = split.linesToRead
		session.laterBudget[0].amount = 6_000
		#expect(await !split.save(having: read) && session.commands.isEmpty)
		#expect(split.linesToRead.newLines(since: read).count == 1)
		#expect(await split.save(having: split.linesToRead) && session.commands.count == 1)
	}

	@Test func movingAnEnvelopesHistory() async throws {
		try await savesEachChange(["where it goes": { $0.destination = "rent" }], open: { () async throws -> DeleteMovingModel in
			let screen = await self.screen()
			let moving = DeleteMovingModel(screen: screen, envelope: screen.spendingEnvelopes[0], taxBucket: nil)
			moving.destination = "dining"
			await moving.refresh()
			return moving
		}, lines: { $0.linesToRead }, save: { await $0.delete(having: $1) }, written: written)
	}

	/// Either envelope's tax category can change while the dialog is open.
	@Test(arguments: ["groceries", "dining"]) func aTaxCategoryThatChangesMeanwhileIsReadFirst(_ changed: String) async throws {
		session.histories = ["dining": CategoryHistory(transactions: 1, budgetedMonths: 1, taxBucket: changed == "dining" ? "medical" : nil)]
		session.histories["groceries"] = CategoryHistory(transactions: 1, budgetedMonths: 1, taxBucket: changed == "dining" ? "medical" : nil)
		let screen = await screen()
		let moving = DeleteMovingModel(screen: screen, envelope: screen.spendingEnvelopes[0], taxBucket: session.histories["groceries"]?.taxBucket)
		moving.destination = "dining"
		await moving.refresh()
		#expect(moving.taxWarning == nil)
		let read = moving.linesToRead
		session.histories[changed]?.taxBucket = changed == "dining" ? "hsa" : "medical"
		#expect(await !moving.delete(having: read) && moving.taxWarning != nil && session.commands.isEmpty)
		#expect(await moving.delete(having: moving.linesToRead) && session.commands.count == 1)
	}
}
