import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// BL-7 and BL-8 as the pages do them, against the real core: filing a bill
/// elsewhere, making one on either page, turning the money around in the
/// editor, its icon, its calendar and deleting it.
@MainActor
struct RealCoreBillFilingTests {
	typealias F = AllFeatures

	private func pages(_ budget: RealBudget) async -> (bills: BillsModel, automations: BillsModel) {
		let bills = BillsModel(workspace: budget.workspace), automations = BillsModel(workspace: budget.workspace, page: .automations)
		await bills.load()
		await automations.load()
		return (bills, automations)
	}

	private func create(_ model: BillsModel, _ name: String, _ filing: BillFiling, amount: Int64 = 4_200, start: String? = nil) async throws -> BillSummary {
		await model.startNew(filing, on: start)
		model.editing?.draft.name = name
		model.editing?.other = model.names.party(try #require(model.names.payees.first { $0.transferAccountId == nil }).id)
		model.editing?.own = .account(accountId: F.checking)
		model.editing?.draft.amount = .exact(amount: amount)
		#expect(await model.save(), "\(name): \(String(describing: model.editing?.problem))")
		return try #require(model.bills.first { $0.name == name })
	}

	@Test func filingABillElsewhereMovesItsCardToTheOtherPageAndBack() async throws {
		try await RealBudget.with { budget in
			let (bills, automations) = await pages(budget)
			let water = try await create(bills, "Water", .bill)
			#expect(water.filing == .bill)
			#expect(bills.card(water.id) != nil)
			let left = bills.overview?.leftToPay

			#expect(await bills.file(water.id, as: .scheduled))
			await automations.load()
			#expect(bills.card(water.id) == nil)
			#expect(automations.card(water.id) != nil)
			#expect(bills.overview?.leftToPay == left, "BL-7: the money still counts in what's left to pay")

			#expect(await automations.file(water.id, as: .bill))
			await bills.load()
			#expect(automations.card(water.id) == nil)
			#expect(bills.card(water.id) != nil)
			#expect(budget.workspace.alert == nil, "\(String(describing: budget.workspace.alert))")
		}
	}

	@Test func eachPageMakesItsOwnKindAndItStaysWhereItWasMade() async throws {
		try await RealBudget.with { budget in
			let (bills, automations) = await pages(budget)
			let once = try await create(automations, "New roof", .scheduled)
			#expect(once.filing == .scheduled)
			#expect(once.draft?.date == .once(date: automations.today), "a scheduled transaction starts as one date")
			let oneBill = try await create(bills, "Pay", .paycheck)
			#expect(oneBill.filing == .paycheck && oneBill.isIncome)
			#expect(bills.overview?.paychecks.contains { $0.billId == oneBill.id } == true || bills.overview?.needsYou.contains { $0.billId == oneBill.id } == true)

			await bills.startNew(.bill)
			bills.editing?.repeats = false
			bills.editing?.draft.name = "One-time bill"
			bills.editing?.own = .account(accountId: F.checking)
			bills.editing?.draft.amount = .exact(amount: 900)
			#expect(await bills.save())
			let kept = try #require(bills.bills.first { $0.name == "One-time bill" })
			#expect(kept.filing == .bill, "BL-7 rule 7: made on Bills, so it stays a bill though it happens once")
		}
	}

	@Test func whatHappensTurnsAScheduledTransactionAroundAndSavesItThatWay() async throws {
		try await RealBudget.with { budget in
			let (_, automations) = await pages(budget)
			let roof = try await create(automations, "Roof", .scheduled)
			await automations.edit(roof)
			var editing = try #require(automations.editing)
			editing.draft.categoryId = F.household
			#expect(await automations.read(&editing))
			#expect(editing.parties.happens == .paySomeone && !editing.receives)
			let payee = editing.other
			editing.turn(to: .getPaid)
			#expect(await automations.read(&editing))
			#expect(editing.receives && editing.own == .account(accountId: F.checking) && editing.other == payee)
			#expect(editing.draft.categoryId == nil, "the envelope was for money going out")
			#expect(editing.form?.filings.contains(.bill) == false)
			automations.editing = editing
			#expect(await automations.save(), "\(String(describing: automations.editing?.problem))")
			let turned = try #require(automations.bill(roof.id))
			#expect(turned.flow == .in && turned.filing == .scheduled && turned.scheduledAmount == 4_200)
		}
	}

	@Test func anEnvelopeASwitchClearedComesBackWithTheMoney() async throws {
		try await RealBudget.with { budget in
			let (_, automations) = await pages(budget)
			let roof = try await create(automations, "Roof", .scheduled)
			await automations.edit(roof)
			automations.editing?.draft.categoryId = F.household
			#expect(await automations.save())
			await automations.edit(try #require(automations.bill(roof.id)))
			var editing = try #require(automations.editing)
			#expect(editing.draft.categoryId == F.household)
			for (happens, envelope) in [(BillHappens.getPaid, String?.none), (.paySomeone, F.household)] {
				editing.turn(to: happens)
				#expect(await automations.read(&editing))
				#expect(editing.draft.categoryId == envelope)
			}
		}
	}

	@Test func aStoredChoiceOpensInTheEditorAndAPlainSaveKeepsIt() async throws {
		try await RealBudget.with { budget in
			let (bills, automations) = await pages(budget)
			let water = try await create(bills, "Water", .bill)
			#expect(await bills.file(water.id, as: .scheduled))
			await automations.load()
			await automations.edit(try #require(automations.bill(water.id)))
			#expect(automations.editing?.filing == .scheduled)
			automations.editing?.draft.name = "Water and sewer"
			#expect(await automations.save(), "\(String(describing: automations.editing?.problem))")
			#expect(automations.bill(water.id)?.filing == .scheduled)
			#expect(automations.card(water.id)?.name == "Water and sewer")
		}
	}



	@Test func anIconIsASymbolAnEmojiOrAPictureAndTheLetterTakesItOff() async throws {
		try await RealBudget.with { budget in
			let (bills, _) = await pages(budget)
			let water = try await create(bills, "Water", .bill)
			@MainActor func icon() throws -> IconChoice {
				let bill = try #require(bills.bill(water.id))
				return bills.icon(bill.id, stored: bill.icon)
			}
			for choice in [IconChoice.icon("drop"), .icon("🚿"), .letter] {
				#expect(await bills.setIcon(water.id, choice) { Issue.record("\($0)") })
				#expect(try icon() == choice)
			}
			let picker = IconPickerModel(.letter, defaults: InMemoryDefaults())
			await picker.takeImage(try png(width: 1_200, height: 900)).value
			#expect(picker.problem == nil)
			#expect(await bills.setIcon(water.id, picker.choice) { Issue.record("\($0)") })
			#expect(try icon() == picker.choice)
			#expect(try bills.icon(water.id, stored: "drop") == icon(), "a picture wins over a symbol")

			let document = try budget.document
			await budget.workspace.closeBudget()
			await budget.workspace.reopen(document: document)
			await bills.load()
			#expect(try icon() == picker.choice, "the picture is in the budget's own file")

			var refusal: String?
			#expect(await bills.setIcon(water.id, .image(Data("nope".utf8))) { refusal = $0 } == false)
			#expect(refusal?.isEmpty == false)
			#expect(try icon() == picker.choice, "a refused picture changes nothing")
		}
	}

	@Test func theCalendarShowsABillOnItsDayAndMovesByDayAndMonth() async throws {
		try await RealBudget.with { budget in
			let (bills, _) = await pages(budget)
			let calendar = BillCalendarModel(workspace: budget.workspace)
			await calendar.load()
			#expect(calendar.selected == calendar.today)
			let last = try #require(calendar.weeks.flatMap(\.self).last { $0.isInMonth }).id
			let water = try await create(bills, "Water", .bill, start: last)
			await calendar.load()
			#expect(calendar.day(last)?.entries.contains { $0.billId == water.id } == true)

			let month = calendar.month
			await calendar.select(last)
			await calendar.move(byDays: 1)
			#expect(calendar.month == month.adding(months: 1), "the arrow keys carry on into the next month")
			#expect(calendar.selected.hasSuffix("-01"))
			await calendar.step(by: 1)
			#expect(calendar.month == month.adding(months: 2))
			await calendar.goToToday()
			#expect(calendar.month == month && calendar.selected == calendar.today)
		}
	}

	@Test func quickMonthStepsAddUpAndADayPickedMeanwhileWins() async throws {
		try await RealBudget.with { budget in
			let calendar = BillCalendarModel(workspace: budget.workspace)
			await calendar.load()
			let month = calendar.month
			let steps = (0..<2).map { _ in Task { await calendar.step(by: 1) } }
			for step in steps { await step.value }
			#expect(calendar.month == month.adding(months: 2))

			await calendar.goToToday()
			let other = try #require(calendar.weeks.flatMap(\.self).last { $0.isInMonth && $0.id != calendar.today }).id
			let step = Task { await calendar.step(by: 1) }
			await Task.yield()
			await calendar.select(other)
			await step.value
			#expect(calendar.month == month && calendar.selected == other, "the later click is the one that counts")

			let away = Task { await calendar.step(by: 1) }
			await Task.yield()
			await calendar.load()
			await away.value
			#expect(calendar.month == month.adding(months: 1), "a change read behind the step doesn't undo it")
		}
	}

	@Test func aMonthStepThatFailsStaysPutAndTryAgainTakesIt() async throws {
		try await RealBudget.with { budget in
			let calendar = BillCalendarModel(workspace: budget.workspace)
			await calendar.load()
			let month = calendar.month
			budget.workspace.sampleReadFailure = .Storage(message: "disk")
			await calendar.step(by: 1)
			#expect(calendar.month == month)
			#expect(budget.workspace.alert != nil)
			budget.workspace.sampleReadFailure = nil
			await budget.workspace.retryFailedAction()
			#expect(calendar.month == month.adding(months: 1))
		}
	}

	@Test func openingABillThatCantBeReadTriesAgainForTheSameBill() async throws {
		try await RealBudget.with { budget in
			let (bills, _) = await pages(budget)
			let water = try await create(bills, "Water", .scheduled)
			budget.workspace.go(to: .screen(.rules))
			budget.workspace.sampleReadFailure = .Storage(message: "disk")
			await budget.workspace.openBill(water.id)
			#expect(budget.workspace.destination == .screen(.rules) && budget.workspace.alert != nil)
			budget.workspace.sampleReadFailure = nil
			await budget.workspace.retryFailedAction()
			#expect(budget.workspace.destination == .screen(.automations))
			#expect(budget.workspace.pendingBillID == water.id)
		}
	}

	@Test func anAskForAnEditorDoesntOutliveItsPageOrItsBudget() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			workspace.perform(.newPaycheck)
			#expect(workspace.pendingNewBill == .paycheck)
			workspace.go(to: .screen(.goals))
			#expect(workspace.pendingNewBill == nil)
			workspace.perform(.newPaycheck)
			await workspace.closeBudget()
			#expect(workspace.pendingNewBill == nil && workspace.pendingBillID == nil)
		}
	}

	@Test func aNewOneFiledSomewhereElseKeepsItsAccountAndIsSavedThere() async throws {
		try await RealBudget.with { budget in
			let (bills, _) = await pages(budget)
			await bills.startNew(.bill)
			var editing = try #require(bills.editing)
			editing.draft.name = "Side job"
			editing.own = .account(accountId: F.checking)
			editing.draft.amount = .exact(amount: 30_000)
			editing.pickedFiling = .scheduled
			#expect(await bills.read(&editing))
			editing.turn(to: .getPaid)
			#expect(await bills.read(&editing))
			#expect(editing.own == .account(accountId: F.checking))
			editing.pickedFiling = .paycheck
			bills.editing = editing
			#expect(await bills.save(), "\(String(describing: bills.editing?.problem))")
			#expect(bills.bills.first { $0.name == "Side job" }?.filing == .paycheck)
		}
	}


	@Test func aMonthThatCantBeReadSaysSoAndTryingAgainReadsIt() async throws {
		try await RealBudget.with { budget in
			let calendar = BillCalendarModel(workspace: budget.workspace)
			budget.workspace.sampleReadFailure = .Storage(message: "disk")
			await calendar.load()
			#expect(calendar.failure != nil && !calendar.hasLoaded)
			budget.workspace.sampleReadFailure = nil
			await calendar.load()
			#expect(calendar.failure == nil && calendar.hasLoaded)
			#expect(budget.workspace.alert == nil, "the page says it, so no alert repeats it")
		}
	}

	@Test func aRefusedPaymentStaysThroughABackgroundReadAndIsForgottenWithItsPopoverOrItsCard() async throws {
		try await RealBudget.with { budget in
			let (bills, _) = await pages(budget)
			let water = try await create(bills, "Water", .bill)
			#expect(await bills.file(water.id, as: .paycheck) == false, "money going out isn't a paycheck")
			#expect(bills.problem(for: water.id) != nil)
			bills.forgetProblem(for: "another")
			#expect(bills.problem(for: water.id) != nil)
			bills.forgetProblem(for: water.id)
			#expect(bills.problem(for: water.id) == nil)
			#expect(await bills.file(water.id, as: .paycheck) == false)
			await bills.load()
			#expect(bills.problem(for: water.id) != nil, "a read behind it doesn't take it away unread")
			#expect(await budget.workspace.perform(.deleteBill(billId: water.id)))
			await bills.load()
			#expect(bills.problem(for: water.id) == nil)
		}
	}

	@Test func deletingOneTakesItOffItsPageAndUndoBringsItBack() async throws {
		try await RealBudget.with { budget in
			let (_, automations) = await pages(budget)
			let roof = try await create(automations, "New roof", .scheduled)
			#expect(await automations.delete(roof.id))
			#expect(automations.bill(roof.id) == nil)
			#expect(automations.card(roof.id) == nil)
			await budget.workspace.undo()
			await automations.load()
			#expect(automations.bill(roof.id)?.filing == .scheduled)
		}
	}
}
