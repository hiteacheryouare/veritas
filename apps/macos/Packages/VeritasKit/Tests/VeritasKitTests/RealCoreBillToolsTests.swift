import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// The bill tools' models doing what their screens do, against the real core
/// on fixtures/synthetic/all-features (docs/finance/loans.md LN-2 to LN-5, LN-16, LN-17).
@MainActor
struct RealCoreBillToolsTests {
	typealias F = AllFeatures

	private func bills(_ budget: RealBudget) async -> BillsModel {
		let model = BillsModel(workspace: budget.workspace)
		await model.load()
		return model
	}

	/// A monthly bill due today, saved from the editor.
	private func bill(_ model: BillsModel, _ name: String, _ amount: Int64, payee: String? = nil, change: (inout BillEditing) async -> Void = { _ in }) async throws -> BillSummary {
		await model.startNew(.bill)
		var editing = try #require(model.editing)
		editing.draft.name = name
		editing.other = model.names.party(try payee ?? #require(model.names.payees.first { $0.transferAccountId == nil }).id)
		editing.own = .account(accountId: F.checking)
		editing.draft.amount = .exact(amount: amount)
		await change(&editing)
		model.editing = editing
		#expect(await model.save(), "\(name): \(String(describing: model.editing?.problem))")
		return try #require(model.bills.first { $0.name == name })
	}

	private func rows(_ budget: RealBudget, _ bill: BillSummary) async throws -> [RegisterRow] {
		try await RealCoreAccountsTests.allRows(budget.workspace, .all).filter { $0.scheduleId == bill.id }
	}

	private func paying(_ card: BillCard, _ model: BillsModel) async -> BillPayModel {
		let pay = BillPayModel(card: card, model: model)
		await pay.refresh()
		return pay
	}

	/// Cancel while one bill saves, then open another. The first save, or its refusal, leaves the second editor alone.
	@Test(arguments: [true, false]) func aSaveThatEndsLateLeavesTheNextEditorOpen(_ isSaved: Bool) async throws {
		try await RealBudget.with { budget in
			let model = await bills(budget)
			let (cabin, boat) = (try await bill(model, "Cabin", 150_000), try await bill(model, "Boat", 20_000))
			await model.edit(boat)
			var next = try #require(model.editing)
			next.draft.name = "Boat slip"
			await model.edit(cabin)
			model.editing?.draft.amount = .exact(amount: 160_000)
			if !isSaved { model.editing?.own = .account(accountId: "gone") }
			let saving = Task { await model.save() }
			await Task.yield()
			model.cancelEditing()
			#expect(model.bill(cabin.id)?.scheduledAmount == -150_000, "the first is still saving")
			model.editing = next
			#expect(await saving.value == isSaved)
			#expect(model.editing?.id == boat.id && model.editing?.draft.name == "Boat slip" && model.editing?.problem == nil)
			#expect(model.bill(cabin.id)?.scheduledAmount == (isSaved ? -160_000 : -150_000))
			try #require(await model.save())
			#expect(model.editing == nil && model.bill(boat.id)?.name == "Boat slip")
		}
	}

	/// The editor hands over what it holds, so a save pressed before Cancel doesn't open it again.
	@Test func savingAnEditorThatHasClosedDoesntOpenItAgain() async throws {
		try await RealBudget.with { budget in
			let model = await bills(budget)
			let cabin = try await bill(model, "Cabin", 150_000)
			await model.edit(cabin)
			var held = try #require(model.editing)
			held.own = .account(accountId: "gone")
			model.cancelEditing()
			#expect(await !model.save(held))
			#expect(model.editing == nil)
			held.own = .account(accountId: F.checking)
			held.draft.amount = .exact(amount: 160_000)
			#expect(await model.save(held))
			#expect(model.editing == nil && model.bill(cabin.id)?.scheduledAmount == -160_000)
		}
	}

	@Test func aShortPaymentLeavesTheRestDueAndTheNextOneOpensOnIt() async throws {
		try await RealBudget.with { budget in
			let model = await bills(budget)
			let rent = try await bill(model, "Cabin", 150_000)
			let pay = await paying(try #require(model.card(rent.id)), model)
			#expect(pay.preview?.short == nil && pay.canSave, "it opens on the whole amount")
			pay.amount.type("900")
			await pay.refresh()
			#expect(pay.preview?.short == 60_000)
			#expect(pay.rest == .stillDue)
			#expect(await pay.save(), "\(model.problem(for: rent.id) ?? "")")

			let part = try #require(model.card(rent.id))
			#expect(part.date == model.today, "the date stays on the card")
			#expect(part.partPaid?.paid == 90_000)
			#expect(BillWords.skip(part) == "Skip the Rest")
			let next = await paying(part, model)
			#expect(next.amount.text == "600.00")
			#expect(await next.save())
			#expect(model.card(rent.id)?.date != model.today)
			#expect(try await rows(budget, rent).map(\.amount).sorted() == [-90_000, -60_000])
		}
	}

	/// The money goes to the oldest date, and a card with more than one says so.
	@Test func aPartPaymentIsNamedByItsDateOnlyBesideOthers() async throws {
		try await RealBudget.with { budget in
			let model = await bills(budget)
			let card = try #require(model.cards.first { $0.missedCount > 1 && $0.flow == .out && !$0.divides && abs($0.postsAmount ?? 0) > 200 })
			#expect(await model.pay(card, magnitude: 100, date: model.today, rest: .stillDue))
			let part = try #require(model.card(card.billId))
			#expect(part.date == card.date && part.missedCount == card.missedCount)
			#expect(BillWords.note(part, today: model.today, format: model.format) == "Paid 1.00 toward \(BillWords.day(card.date, today: model.today))")

			let name = "Cabin school"
			#expect(await budget.workspace.perform(.createBill(billId: nil, bill: BillDraft(
				name: name, payeeId: try #require(model.names.payees.first { $0.transferAccountId == nil }).id, accountId: F.checking, amount: .between(low: -120_000, high: -150_000),
				date: .once(date: model.today), categoryId: nil, autoPost: false, filedAs: .bill
			))))
			await model.load()
			let school = try #require(model.cards.first { $0.name == name })
			let pay = await paying(school, model)
			pay.amount.type("1,000.00")
			pay.rest = .stillDue
			#expect(await pay.save(), "\(model.problem(for: school.billId) ?? "")")
			let paid = try #require(model.card(school.billId))
			#expect(BillWords.note(paid, today: model.today, format: model.format) == "1,000.00 of about 1,350.00 paid", "a range counts at its middle once some of it is paid (LN-5.1)")
		}
	}

	@Test func thatsAllClosesAShortDateAndSkipLetsARestGo() async throws {
		try await RealBudget.with { budget in
			let model = await bills(budget)
			let power = try await bill(model, "Cabin power", 9_000)
			#expect(await model.pay(try #require(model.card(power.id)), magnitude: 8_000, date: model.today, rest: .thatsAll))
			#expect(model.card(power.id)?.date != model.today)

			let water = try await bill(model, "Cabin water", 5_000)
			#expect(await model.pay(try #require(model.card(water.id)), magnitude: 2_000, date: model.today, rest: .stillDue))
			let part = try #require(model.card(water.id))
			#expect(part.partPaid != nil)
			#expect(await model.skip(part), "\(model.problem(for: water.id) ?? "")")
			#expect(model.card(water.id)?.date != model.today)
			#expect(try await rows(budget, water).map(\.amount) == [-2_000], "nothing else is written")
		}
	}

	@Test func aSecondClickOnTheSameCardPaysNothing() async throws {
		try await RealBudget.with { budget in
			let model = await bills(budget)
			let phone = try await bill(model, "Cabin phone", 4_500)
			let card = try #require(model.card(phone.id))
			let (first, second) = (await paying(card, model), await paying(card, model))
			#expect(await first.save())
			#expect(await second.save() == false)
			#expect(try await rows(budget, phone).count == 1)
		}
	}

	@Test func oneComingDateTakesItsOwnAmount() async throws {
		try await RealBudget.with { budget in
			let model = await bills(budget)
			let gas = try await bill(model, "Cabin gas", 7_000)
			#expect(await model.setAmount(8_250, of: gas.id, on: model.today), "\(model.problem(for: gas.id) ?? "")")
			let card = try #require(model.card(gas.id))
			#expect(card.postsAmount == -8_250)
			#expect(BillWords.note(card, today: model.today, format: model.format)?.hasPrefix("Usually") == true)
			#expect(model.bill(gas.id)?.scheduledAmount == -7_000, "the bill keeps its own")

			func amending(_ date: String) -> BillsModel.Amending { .init(source: "card", billId: gas.id, name: "Cabin gas", date: date, amount: 8_250) }
			model.amending = amending("2099-02-01")
			model.amendingEnded(amending("2099-01-01"))
			#expect(model.amending == amending("2099-02-01"), "an earlier one that ends late leaves this one open")
			model.amendingEnded(amending("2099-02-01"))
			#expect(model.amending == nil)
		}
	}

	@Test func aBillsLinesAreSavedReopenedAndPaidWithTheRestMoving() async throws {
		try await RealBudget.with { budget in
			let model = await bills(budget)
			var shown: Int64?
			let cabin = try await bill(model, "Cabin share", 20_000) { editing in
				let split = BillSplitModel(lines: nil, model: model)
				split.start(envelope: F.household)
				split.lines[1].field.type("80")
				await split.choose(.envelope(F.groceries), for: split.lines[1], account: F.checking, isIncome: false)
				await split.refresh(total: 20_000)
				shown = split.rest
				#expect(await split.write(to: &editing.draft))
			}
			#expect(shown == 12_000)
			let stored = try #require(model.bill(cabin.id)?.draft?.lines)
			#expect(stored.map(\.amount) == [nil, 8_000] && stored.map(\.categoryId) == [F.household, F.groceries])
			let reopened = BillSplitModel(lines: stored, model: model)
			#expect(reopened.isSplit && reopened.isRest(reopened.lines[0]))

			let card = try #require(model.card(cabin.id))
			#expect(card.divides)
			let pay = await paying(card, model)
			#expect(pay.lines.map(\.value.amount) == [-12_000, -8_000])
			pay.lines[1].field?.type("50")
			await pay.refresh()
			#expect(pay.lines.map(\.value.amount) == [-15_000, -5_000], "the line that takes the rest moves")
			#expect(await pay.save(), "\(model.problem(for: cabin.id) ?? "")")
			let posted = try #require(try await rows(budget, cabin).first)
			#expect(posted.amount == -20_000)
			#expect(posted.lines.map(\.amount).sorted() == [-15_000, -5_000])
			#expect(posted.lines.first { $0.amount == -5_000 }?.categoryId == F.groceries)
		}
	}

	@Test func takingAwayASplitGivesTheBillBackItsEnvelope() async throws {
		try await RealBudget.with { budget in
			let model = await bills(budget)
			let cabin = try await bill(model, "Cabin fees", 20_000) { editing in
				let split = BillSplitModel(lines: nil, model: model)
				split.start(envelope: F.household)
				split.lines[1].field.type("80")
				#expect(await split.write(to: &editing.draft))
			}
			await model.edit(cabin)
			let split = BillSplitModel(lines: model.editing?.draft.lines, model: model)
			let last = try #require(split.remove(split.lines[1]))
			#expect(last.categoryId == F.household && !split.isSplit)
			var draft = try #require(model.editing?.draft)
			draft.categoryId = last.categoryId
			#expect(await split.write(to: &draft))
			model.editing?.draft = draft
			#expect(await model.save(), "\(String(describing: model.editing?.problem))")
			let saved = try #require(model.bill(cabin.id)?.draft)
			#expect(saved.lines?.isEmpty ?? true)
			#expect(saved.categoryId == F.household)
		}
	}

	/// A bill to a loan, with its Principal answered as the editor does.
	private func loanBill(_ model: BillsModel, _ budget: RealBudget, _ name: String, payee: String) async throws -> BillSummary {
		let principal = TransferPurposeModel(workspace: budget.workspace)
		await principal.load(envelopes: model.names.categoryGroups)
		principal.answer = .debt
		if !principal.isAnswered {
			if let match = principal.choices.first { await principal.choose(match.id) } else { await principal.chooseNewEnvelope() }
		}
		#expect(principal.isAnswered)
		await model.startNew(.bill)
		model.editing?.draft.name = name
		model.editing?.other = model.names.party(payee)
		model.editing?.own = .account(accountId: F.checking)
		model.editing?.draft.amount = .exact(amount: 30_000)
		model.editing?.draft.categoryId = principal.categoryID
		#expect(await model.save(principal: principal), "\(String(describing: model.editing?.problem))")
		return try #require(model.bills.first { $0.name == name })
	}

	@Test func aLoansBillPaysPrincipalAndInterestAndReachesTheLoan() async throws {
		try await RealBudget.with { budget in
			let model = await bills(budget)
			let session = try #require(budget.workspace.session)
			let loan = try await session.createAccount(NewAccount(name: "Boat loan", kind: .loan, startingBalance: 500_000), loan: LoanTerms(rateE8: 12_000_000, payment: 30_000, paymentDay: nil, lender: nil))
			await model.load()
			let payee = try #require(model.names.payees.first { $0.transferAccountId == loan })
			await model.startNew(.bill)
			var editing = try #require(model.editing)
			editing.other = model.names.party(payee.id)
			let loans = BillLoanModel(model: model, bill: editing)
			#expect(await model.read(&editing))
			await loans.take(editing)
			#expect(loans.loan?.accountId == loan)

			let boat = try await loanBill(model, budget, "Boat", payee: payee.id)

			let card = try #require(model.card(boat.id))
			#expect(card.divides)
			let pay = await paying(card, model)
			#expect(pay.lines.map(\.value.part) == [.interest, nil])
			#expect(pay.lines.allSatisfy { $0.value.loanAccountId == loan })
			let interest = try #require(pay.lines.first)
			interest.field?.type("40")
			pay.choose(envelope: F.household, for: interest)
			await pay.refresh()
			#expect(!pay.isEstimate(interest), "a figure they typed is theirs")
			#expect(pay.lines.map(\.value.amount) == [-4_000, -26_000])

			interest.field?.type("400")
			await pay.refresh()
			#expect(!pay.canSave && pay.linesProblem?.isEmpty == false, "interest can't be more than the payment")
			interest.field?.type("40")
			await pay.refresh()
			#expect(pay.linesProblem == nil)
			#expect(await pay.save(), "\(pay.linesProblem ?? model.problem(for: boat.id) ?? "")")
			let owed = try await session.accounts().accounts.first { $0.id == loan }?.total
			#expect(owed == -474_000, "only the principal lowers the loan")
		}
	}

	/// Mark Paid asks what Move money asks, in its own footer (INT-4.1e).
	@Test func markPaidOffersOnlyTheInterestThatIsNew() async throws {
		typealias Interest = RealCoreInterestTests
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			_ = try await RealCoreInterestOnceTests.paidAgain(workspace)
			for (day, hasNew) in [("2027-03-01", false), ("2027-03-15", true)] {
				try await Interest.on(day) {
					let model = await bills(budget)
					let payee = try #require(model.names.payees.first { $0.transferAccountId == Interest.loan })
					let bill = try await loanBill(model, budget, "Car \(day)", payee: payee.id)
					let owed = try await Interest.balance(workspace, Interest.loan)
					let pay = await paying(try #require(model.card(bill.id)), model)
					let interest = try #require(pay.lines.first { $0.value.part == .interest })
					#expect(pay.countedTwice.isEmpty && pay.sections.allSatisfy { pay.warning(for: $0) == nil })
					pay.lines.first { $0.value.part == .escrow }?.field?.type("0")
					interest.field?.type("100")
					#expect(!(await pay.save()), "typed and saved at once, it's asked about first")
					let twice = try #require(pay.countedTwice.first)
					#expect(pay.countedTwice.count == 1 && twice.loanAccountId == Interest.loan && twice.interest == 10_000)
					#expect((twice.twice.newInterest > 0) == hasNew)
					#expect(try pay.warning(for: #require(pay.sections.first)) == pay.interestWords.countedTwice(twice.twice, of: 10_000))
					#expect(pay.principalToBudget.count == 1 && pay.principalToBudget.first?.amount == nil, "\(pay.principalToBudget)")
					#expect(!pay.canSave, "keeping it needs an envelope for the interest")
					interest.field?.type("300")
					await pay.refresh()
					#expect(pay.preview?.funding.contains { $0.asked > 0 } == false && pay.principalToBudget.count == 1, "typed as all interest: \(pay.principalToBudget)")
					interest.field?.type("100")
					await pay.refresh()
					if hasNew {
						#expect(!pay.canUseNewInterest, "and so does the part that is new")
						pay.choose(envelope: F.household, for: interest)
						await pay.refresh()
						#expect(pay.canSave)
					}
					#expect(pay.canUseNewInterest, "\(pay.linesProblem ?? "")")
					try #require(await pay.saveUsingNewInterest(), "\(pay.linesProblem ?? model.problem(for: bill.id) ?? "")")
					#expect(try await Interest.balance(workspace, Interest.loan) == owed + 30_000 - twice.twice.newInterest)
				}
			}
		}
	}

	/// Keep pays what they typed, once they've seen what it counts twice.
	@Test func markPaidKeepsWhatWasTypedOnceItsBeenSeen() async throws {
		typealias Interest = RealCoreInterestTests
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			_ = try await RealCoreInterestOnceTests.paidAgain(workspace)
			try await Interest.on("2027-03-15") {
				let model = await bills(budget)
				let payee = try #require(model.names.payees.first { $0.transferAccountId == Interest.loan })
				let bill = try await loanBill(model, budget, "Car", payee: payee.id)
				let owed = try await Interest.balance(workspace, Interest.loan)
				let pay = await paying(try #require(model.card(bill.id)), model)
				let interest = try #require(pay.lines.first { $0.value.part == .interest })
				pay.lines.first { $0.value.part == .escrow }?.field?.type("0")
				interest.field?.type("100")
				pay.choose(envelope: F.household, for: interest)
				await pay.refresh()
				#expect(!pay.countedTwice.isEmpty && pay.canSave)
				interest.field?.type("120")
				#expect(!(await pay.save()), "a new figure is asked about again")
				try #require(await pay.save(), "\(pay.linesProblem ?? "")")
				#expect(try await Interest.balance(workspace, Interest.loan) == owed + 18_000)
			}
		}
	}

	/// The checkbox under a loan payment names the envelope its Principal line is in, and follows it.
	@Test func budgetingPrincipalNamesTheEnvelopeThePrincipalGoesTo() async throws {
		try await RealBudget.with { budget in
			let model = await bills(budget)
			let session = try #require(budget.workspace.session)
			let loan = try await session.createAccount(NewAccount(name: "Boat loan", kind: .loan, startingBalance: 500_000), loan: LoanTerms(rateE8: 12_000_000, payment: 30_000, paymentDay: nil, lender: nil))
			await model.load()
			let payee = try #require(model.names.payees.first { $0.transferAccountId == loan })
			let boat = try await loanBill(model, budget, "Boat", payee: payee.id)
			let pay = await paying(try #require(model.card(boat.id)), model)
			let principal = try #require(pay.lines.first { $0.isPrincipal })
			for envelope in [try #require(principal.value.categoryId), F.household] {
				pay.choose(envelope: envelope, for: principal)
				await pay.refresh()
				let named = try #require(model.names.category(principal.value.categoryId))
				let funding = try #require(pay.preview?.funding)
				#expect(funding.map(\.categoryId) == [envelope])
				#expect(funding.map(\.categoryName) == [named])
			}
		}
	}

	/// Which of the lender's transactions it is stays answered while the date changes, and can still be changed (LN-5.8).
	@Test func markPaidKeepsTheTransactionItWasSaidToBe() async throws {
		try await RealBudget.with { budget in
			let model = await bills(budget)
			let session = try #require(budget.workspace.session)
			let loan = try await session.createAccount(NewAccount(name: "Boat loan", kind: .loan, startingBalance: 500_000), loan: LoanTerms(rateE8: 12_000_000, payment: 30_000, paymentDay: nil, lender: nil))
			for id in ["lender-a", "lender-b"] {
				let draft = TransactionDraft(id: id, accountId: loan, date: model.today, amount: 26_000, payeeId: nil, payeeName: "Payment received", categoryId: nil, notes: nil, cleared: false, splits: [])
				#expect(await budget.workspace.perform(.addTransaction(transaction: draft)))
			}
			await model.load()
			let payee = try #require(model.names.payees.first { $0.transferAccountId == loan })
			let boat = try await loanBill(model, budget, "Boat", payee: payee.id)
			let pay = await paying(try #require(model.card(boat.id)), model)
			let interest = try #require(pay.lines.first)
			interest.field?.type("40")
			pay.choose(envelope: F.household, for: interest)
			await pay.refresh()
			let question = try #require(pay.preview?.asks.first)
			#expect(Set(question.choices.map(\.id)) == ["lender-a", "lender-b"] && !pay.canSave)

			pay.sides[question] = .existing("lender-b")
			await pay.refresh()
			#expect(pay.canSave && pay.preview?.asks == [question], "the answer can still be changed")
			pay.date = try #require(Calendar.current.date(byAdding: .day, value: -1, to: pay.date))
			await pay.refresh()
			#expect(pay.canSave && pay.preview?.asks.count == 1)
			#expect(await pay.save(), "\(pay.linesProblem ?? model.problem(for: boat.id) ?? "")")

			let rows = try await RealCoreAccountsTests.allRows(budget.workspace, .account(accountId: loan))
			#expect(rows.first { $0.id == "lender-b" }?.transferAccountId == F.checking)
			#expect(rows.first { $0.id == "lender-a" }?.transferAccountId == nil)
			#expect(rows.filter { $0.amount == 26_000 }.count == 2, "it joins one, and adds none")
		}
	}

	@Test func aMortgagesFirstPaymentWaitsForTheEscrowOnTheStatement() async throws {
		try await RealBudget.with { budget in
			let model = await bills(budget)
			let session = try #require(budget.workspace.session)
			let loan = try await session.createAccount(NewAccount(name: "Cabin mortgage", kind: .mortgage, startingBalance: 500_000), loan: LoanTerms(rateE8: 6_000_000, payment: 30_000, paymentDay: nil, lender: nil))
			await model.load()
			let payee = try #require(model.names.payees.first { $0.transferAccountId == loan })
			let mortgage = try await loanBill(model, budget, "Mortgage", payee: payee.id)
			let card = try #require(model.card(mortgage.id))
			#expect(card.wait == .firstPayment)
			let pay = await paying(card, model)
			let escrow = try #require(pay.lines.first { $0.value.part == .escrow })
			#expect(escrow.field?.text == "" && pay.needsStatement(escrow))
			for line in pay.lines where line.value.part == .interest { pay.choose(envelope: F.household, for: line) }
			await pay.refresh()
			#expect(!pay.canSave, "blank isn't 0")
			#expect(pay.sections.allSatisfy(pay.isWaiting))
			escrow.field?.type("0")
			await pay.refresh()
			#expect(pay.canSave, "\(pay.linesProblem ?? "")")
		}
	}

	@Test func aBankRowIsPutTowardABillOnlyWhenTheySaySo() async throws {
		try await RealBudget.with { budget in
			let model = await bills(budget)
			let payee = try #require(model.names.payees.first { $0.transferAccountId == nil })
			let rent = try await bill(model, "Cabin rent", 50_000, payee: payee.id)
			let file = Data("Date,Description,Amount\n\(model.today),\(payee.name),-200.00".utf8)
			let csv = CsvImportModel(workspace: budget.workspace, file: file, fileName: "bank.csv", source: .bank(accountID: F.checking, accountName: "Checking"), today: model.today)
			await csv.load()
			for (column, role) in [CsvRole.date, .payee, .amount].enumerated() { await csv.setRole(role, forColumn: column) }
			await csv.edit { $0.dateFormat = .yearMonthDay }
			await csv.continueFromMapper()

			let row = try #require(csv.needsChoice.first?.row)
			let offer = try #require(row.billOffer)
			#expect(offer.billId == rent.id && offer.short == 30_000)
			#expect(!csv.bills.takes(row), "nothing is paid to start with")
			#expect(csv.importChoices.isEmpty)
			var answers = csv.bills
			answers.take(row, true)
			#expect(answers.rest(row) == .stillDue)
			csv.answer(answers)
			#expect(csv.importChoices.first?.toward?.billId == rent.id)
			while csv.isLoading || !csv.canApply { try await Task.sleep(for: .milliseconds(10)) }
			#expect(await csv.apply(), "\(String(describing: csv.problem))")
			await model.load()
			#expect(model.card(rent.id)?.partPaid?.paid == 20_000)
			#expect(try await rows(budget, rent).map(\.amount) == [-20_000])
		}
	}

	@Test func moneyFromALoanIsNeverIncomeWhenTwoRowsAreJoined() async throws {
		try await RealBudget.with { budget in
			func add(_ account: String, _ amount: Int64) async -> String {
				let id = UUID().uuidString.lowercased()
				let draft = TransactionDraft(id: id, accountId: account, date: "2026-02-10", amount: amount, payeeId: nil, payeeName: "Lender", categoryId: nil, notes: nil, cleared: false, splits: [])
				#expect(await budget.workspace.perform(.addTransaction(transaction: draft)))
				return id
			}
			let out = await add(RealCoreAccountsTests.carLoan, -70_000)
			let into = await add(F.checking, 70_000)
			let register = RegisterModel(workspace: budget.workspace, scope: .all)
			await register.load()
			register.selection = [out, into]
			await register.refreshMakeTransfer()
			#expect(await register.makeTransfer() == false, "it asks first")
			let linking = try #require(register.linking)
			#expect(linking.from.id == out && linking.to.id == into)
			await linking.load()
			#expect(linking.purpose.title == "Where is this money from?")
			#expect(linking.purpose.answer == .debt)
			linking.purpose.answer = .other
			#expect(linking.purpose.borrowedCaption != nil)
			let incomes = Set(linking.purpose.envelopes.filter(\.isIncome).map(\.name))
			#expect(linking.purpose.choices.allSatisfy { !incomes.contains($0.group) })
			await linking.purpose.choose(F.household)
			#expect(await linking.save(), "\(String(describing: linking.problem))")
			let joined = try #require(try await budget.workspace.quietly { try await $0.registerRow(into) })
			#expect(joined.counterpartId == out && joined.categoryId == F.household)
		}
	}
}
