import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Record a Purchase, Add Money, Reload and Update Balance over the real core.
@MainActor
struct RealCoreCardMoneyTests {
	private static let today = "2026-11-15"

	private func with(_ body: (RealBudget) async throws -> Void) async throws {
		try await AppClock.$override.withValue(AppClock(day: Self.today)) { try await RealBudget.with { try await body($0) } }
	}

	private func run(_ command: WalletCommand, in budget: RealBudget) async throws {
		try #require(await budget.workspace.perform(.wallet(command: command, today: Self.today)), "\(String(describing: budget.workspace.alert))")
	}

	private func add(_ card: NewCard, to budget: RealBudget) async throws -> WalletCard {
		let id = UUID().uuidString.lowercased()
		try await run(.addCard(cardId: id, look: CardLook(design: "coffee", colorway: 0, picture: nil), expiry: nil, card: card), in: budget)
		return try #require(budget.workspace.cards.card(id))
	}

	private func gift(_ amount: Int64, named name: String = "Corner Coffee", on date: String = "2026-11-02", envelope: WalletEnvelope = .giftCards, in budget: RealBudget) async throws -> WalletCard {
		let load = amount == 0 ? nil : CardLoad(amount: amount, date: date, source: .alreadyHad, payee: nil, notes: nil)
		return try await add(.storedValue(kind: .gift, name: name, load: load, envelope: envelope, followsPurchases: true), to: budget)
	}

	private func dialog(_ action: CardMoneyModel.Action, _ card: WalletCard, in budget: RealBudget) async -> CardMoneyModel {
		let model = CardMoneyModel(workspace: budget.workspace, card: card, action: action)
		await model.load()
		return model
	}

	private func balance(_ card: WalletCard, in budget: RealBudget) -> Int64? { budget.workspace.cards.card(card.id)?.account?.balance }
	private func steps(_ budget: RealBudget) -> Int { budget.workspace.stepCount }

	private func budget(of envelope: String, in budget: RealBudget) async throws -> Int64 {
		try #require(await budget.workspace.budgetMonth(AllFeatures.november)).row(envelope).budgeted
	}

	@Test func aLoadToBudgetCannotCoverSaysSoBeforeItsPressed() async throws {
		try await with { budget in
			let card = try await gift(2_450, in: budget)
			let model = await dialog(.load, card, in: budget)
			model.amount.type("90000000")
			model.source.kind = .bought
			model.source.paidFromID = AllFeatures.checking
			await model.refreshPreview()
			let says = "To Budget doesn't have this much, so choose where the budget for it comes from."
			#expect(!model.canSave && model.refusal == says && model.linesToRead.missing == .init(says, isShown: true))
			model.source.chosenBudget = BudgetPlace(categoryId: nil)
			await model.refreshPreview()
			#expect(model.canSave && model.linesToRead.missing == nil, "\(model.refusal ?? "")")
		}
	}

	@Test func aPurchaseSaysWhatItWritesAndThenWritesThat() async throws {
		try await with { budget in
			let card = try await gift(2_450, in: budget)
			let model = await dialog(.spend, card, in: budget)
			#expect(model.canSave && model.sentence == nil, "nothing is typed yet")
			model.amount.type("6.10")
			model.categoryID = AllFeatures.diningOut
			await model.refreshPreview()
			let own = try #require(card.envelopeId)
			#expect(model.sentence == CardSentence(text: WalletFormWords.purchaseSummary(
				[.init("6.10", in: ["Dining Out"])], moved: [("6.10", model.envelopeName(own), "Dining Out")], month: nil
			)))
			let (dining, steps) = (try await self.budget(of: AllFeatures.diningOut, in: budget), steps(budget))
			async let first = model.save()
			async let second = model.save()
			#expect(await [first, second].filter(\.self).count == 1)
			#expect(await !model.save(), "a third press writes nothing")
			#expect(balance(card, in: budget) == 1_840 && self.steps(budget) == steps + 1)
			#expect(try await self.budget(of: AllFeatures.diningOut, in: budget) == dining + 610)
			await budget.workspace.undo()
			#expect(balance(card, in: budget) == 2_450)
			#expect(try await self.budget(of: AllFeatures.diningOut, in: budget) == dining, "the row and its budget are one undo")
		}
	}

	@Test func anEarlierMonthIsNamedAndNoMoveIsLeftOut() async throws {
		try await with { budget in
			let card = try await gift(2_450, envelope: .none, in: budget)
			let model = await dialog(.spend, card, in: budget)
			model.amount.type("6.10")
			await model.refreshPreview()
			#expect(model.sentence?.text == WalletFormWords.purchaseSummary([.init("6.10", in: [nil])], moved: [], month: nil))

			let set = try await gift(2_450, named: "Harbor Books", on: "2026-10-05", in: budget)
			let earlier = await dialog(.spend, set, in: budget)
			earlier.amount.type("6.10")
			earlier.categoryID = AllFeatures.diningOut
			earlier.date = try #require(CivilDate.date("2026-10-20"))
			await earlier.refreshPreview()
			let own = earlier.envelopeName(try #require(set.envelopeId))
			#expect(earlier.sentence?.text == WalletFormWords.purchaseSummary([.init("6.10", in: ["Dining Out"])], moved: [("6.10", own, "Dining Out")], month: "October"))
		}
	}

	@Test func aCardThatIsShortOffersAnotherAccountOnlyWhenItPaysSome() async throws {
		try await with { budget in
			let card = try await gift(500, in: budget)
			let model = await dialog(.spend, card, in: budget)
			model.categoryID = AllFeatures.diningOut
			model.amount.type("5")
			await model.refreshPreview()
			#expect(model.shortText == nil && !model.offersRest)
			model.amount.type("10.60")
			await model.refreshPreview()
			#expect(model.shortText == WalletFormWords.short("5.60") && model.shortBy == 560 && model.offersRest && model.restAccountID == nil, "None is picked, so nothing pays the rest yet")
			#expect(!model.payingAccounts.contains { $0.id == card.account?.id }, "the card can't pay its own rest")
			model.restAccountID = AllFeatures.checking
			#expect(model.shortText == nil && model.offersRest, "the row says what the other account pays")
			await model.refreshPreview()
			let checking = try #require(model.payingAccounts.first { $0.id == AllFeatures.checking })
			let own = model.envelopeName(try #require(card.envelopeId))
			#expect(model.sentence?.text == WalletFormWords.purchaseSummary(
				[.init("5.00", on: "Corner Coffee", in: ["Dining Out"]), .init("5.60", on: checking.name, in: ["Dining Out"])],
				moved: [("5.00", own, "Dining Out")], month: nil
			))
			let steps = steps(budget)
			try #require(await model.save(), "\(model.problem ?? "")")
			let paid = try await #require(budget.workspace.report { try await $0.accounts() }).accounts.first { $0.id == AllFeatures.checking }?.total
			#expect(balance(card, in: budget) == 0 && paid == checking.total - 560 && self.steps(budget) == steps + 1)
			await budget.workspace.undo()
			#expect(balance(card, in: budget) == 500)
		}
		try await with { budget in
			let empty = await dialog(.spend, try await gift(0, in: budget), in: budget)
			empty.amount.type("10.60")
			await empty.refreshPreview()
			#expect(empty.shortText == WalletFormWords.short("10.60") && !empty.offersRest, "the card pays none of it")
			empty.restAccountID = AllFeatures.checking
			await empty.refreshPreview()
			#expect(empty.sentence?.text == WalletFormWords.purchaseSummary([.init("10.60", in: [nil])], moved: [], month: nil))
		}
	}

	@Test func addMoneyAsksWhereItCameFromAndRemembersTheAccount() async throws {
		try await with { budget in
			let card = try await gift(500, in: budget)
			let model = await dialog(.load, card, in: budget)
			model.amount.type("20")
			await model.refreshPreview()
			#expect(!model.canSave && model.sentence == nil, "nothing says where it came from")
			#expect(!CardMoneySource.Kind.forAnExistingCard.contains(.alreadyHad))
			model.source.kind = .bought
			model.source.paidFromID = AllFeatures.checking
			model.source.chosenBudget = BudgetPlace(categoryId: AllFeatures.groceries)
			model.source.fee.type("1.50")
			#expect(!model.canSave, "the fee has no envelope")
			model.source.feeEnvelopeID = AllFeatures.diningOut
			await model.refreshPreview()
			let checking = try #require(model.payingAccounts.first { $0.id == AllFeatures.checking }).name
			let own = model.envelopeName(try #require(card.envelopeId))
			#expect(model.canSave && model.sentence?.text == WalletFormWords.boughtSummary(
				"20.00", from: checking, card: "Corner Coffee", fee: ("1.50", "Dining Out"), moved: [("20.00", "Groceries", own)], month: nil
			))
			try #require(await model.save(), "\(model.problem ?? "")")
			#expect(balance(card, in: budget) == 2_500)

			let again = await dialog(.load, card, in: budget)
			#expect(again.source.paidFromID == AllFeatures.checking && again.source.kind == nil)
			again.source.kind = .rewards
			again.amount.type("3")
			await again.refreshPreview()
			#expect(again.sentence?.text?.hasPrefix("Saving adds 3.00 to Corner Coffee") == true, "\(again.sentence?.text ?? "")")
			try #require(await again.save(), "\(again.problem ?? "")")
			#expect(balance(card, in: budget) == 2_800)
		}
	}

	/// A load bought from Checking, with `rule` on everything Checking pays.
	private func bought(onto card: WalletCard, rule actions: [RuleAction], in budget: RealBudget) async throws -> CardMoneyModel {
		let onChecking = RuleCondition(field: .account, op: .is, value: .id(id: AllFeatures.checking))
		try #require(await budget.workspace.perform(.createRule(draft: RuleDraft(stage: .post, conditionsOp: .and, conditions: [onChecking], actions: actions))))
		let model = await dialog(.load, card, in: budget)
		model.amount.type("20")
		model.source.kind = .bought
		model.source.paidFromID = AllFeatures.checking
		model.source.chosenBudget = BudgetPlace(categoryId: AllFeatures.groceries)
		await model.refreshPreview()
		return model
	}

	@Test func aLoadARuleWouldDeleteSaysWhyAndIsntSaved() async throws {
		try await with { budget in
			let card = try await gift(500, in: budget)
			let model = try await bought(onto: card, rule: [RuleAction(op: .deleteTransaction, field: nil, value: .nothing, splitIndex: 0)], in: budget)
			let refusal = try #require(model.sentence?.refusal)
			#expect(refusal.contains("rules deletes") && model.sentence?.text == nil)
			let steps = steps(budget)
			#expect(await !model.save())
			#expect(model.problem == refusal && balance(card, in: budget) == 500 && self.steps(budget) == steps)

			model.source.kind = .rewards
			await model.refreshPreview()
			#expect(model.sentence?.text?.contains("adds 20.00 to Corner Coffee") == true, "no rule runs on it")
		}
	}

	/// The sentence is read from the plan, so it never says money goes on the card that a rule files elsewhere.
	@Test(arguments: [true, false]) func aLoadARuleSplitsSaysWhatReachesTheCard(_ someReachesIt: Bool) async throws {
		try await with { budget in
			let card = try await gift(500, in: budget)
			let payees = try await #require(budget.workspace.report { try await $0.payees() })
			let shop = try #require(payees.first { $0.transferAccountId == nil }).id
			let toCard = try #require(payees.first { $0.transferAccountId == card.account?.id }).id
			let set = { (field: RuleField, id: String, line: UInt32) in RuleAction(op: .set, field: field, value: .id(id: id), splitIndex: line) }
			let model = try await bought(onto: card, rule: [
				RuleAction(op: .setSplitAmount, field: nil, value: .amount(amount: -500), splitIndex: 1), set(.payee, shop, 1), set(.category, AllFeatures.diningOut, 1),
				RuleAction(op: .setSplitAmount, field: nil, value: .nothing, splitIndex: 2), set(.payee, someReachesIt ? toCard : shop, 2)
			], in: budget)
			let checking = try #require(model.payingAccounts.first { $0.id == AllFeatures.checking }).name
			let own = model.envelopeName(try #require(card.envelopeId))
			let said = someReachesIt
				? "Saving moves 20.00 from \(checking), puts 15.00 of it on Corner Coffee and records the other 5.00 in Dining Out. 15.00 of budget moves from Groceries to \(own)."
				: "Saving records 20.00 from \(checking) split between Dining Out and Uncategorized, and none of it goes on Corner Coffee."
			#expect(model.sentence?.text == said)
			try #require(await model.save(), "\(model.problem ?? "")")
			#expect(balance(card, in: budget) == (someReachesIt ? 2_000 : 500))
		}
	}

	/// Two plain transfers have no envelope, which used to read as Uncategorized and leave the card out.
	@Test(arguments: [true, false]) func aLoadARuleSharesWithAThirdAccountNamesEachPart(_ withEnvelope: Bool) async throws {
		try await with { budget in
			let card = try await gift(500, in: budget)
			let payees = try await #require(budget.workspace.report { try await $0.payees() })
			let to = { (account: String?) in try #require(payees.first { $0.transferAccountId == account }).id }
			let set = { (field: RuleField, id: String, line: UInt32) in RuleAction(op: .set, field: field, value: .id(id: id), splitIndex: line) }
			let toSavings = RuleAction(op: .setSplitAmount, field: nil, value: .amount(amount: -500), splitIndex: 1)
			var actions = [toSavings, set(.payee, try to(RealCoreAccountsTests.savings), 1)]
			if withEnvelope {
				let toShop = RuleAction(op: .setSplitAmount, field: nil, value: .amount(amount: -300), splitIndex: 2)
				actions += [toShop, set(.payee, try to(nil), 2), set(.category, AllFeatures.diningOut, 2)]
			}
			let last: UInt32 = withEnvelope ? 3 : 2
			actions += [RuleAction(op: .setSplitAmount, field: nil, value: .nothing, splitIndex: last), set(.payee, try to(card.account?.id), last)]
			let model = try await bought(onto: card, rule: actions, in: budget)
			let name = { (id: String) in try #require(model.payingAccounts.first { $0.id == id }).name }
			let said = try #require(model.sentence?.text)
			#expect(!said.contains("Uncategorized"))
			for part in ["20.00", try name(AllFeatures.checking), "5.00", try name(RealCoreAccountsTests.savings), withEnvelope ? "12.00" : "15.00", "Corner Coffee"] {
				#expect(said.contains(part), "\(part) in \(said)")
			}
			#expect(said.contains("3.00 in Dining Out") == withEnvelope, "\(said)")
			try #require(await model.save(), "\(model.problem ?? "")")
			#expect(balance(card, in: budget) == (withEnvelope ? 1_700 : 2_000))
		}
	}

	/// GC-2.4a: the budget comes from the card that pays, so nothing asks where from.
	@Test func aLoadFromAnotherCardNeverAsksForItsBudget() async throws {
		try await with { budget in
			let left = max(try #require(await budget.workspace.budgetMonth(AllFeatures.november)).toBudget, 0)
			let payer = try await gift(left + 900_000, named: "Harbor Books", in: budget)
			let card = try await gift(500, in: budget)
			let model = await dialog(.load, card, in: budget)
			model.source.kind = .bought
			model.source.paidFromID = AllFeatures.checking
			#expect(model.asksBudgetSource)
			model.source.paidFromID = try #require(payer.account?.id)
			#expect(!model.asksBudgetSource)
			model.amount.type(CoreAmountReader().editText(left + 800_000, style: budget.workspace.numberStyle))
			await model.refreshPreview()
			#expect(model.canSave && model.sentence?.text != nil, "\(String(describing: model.sentence))")
			try #require(await model.save(), "\(model.problem ?? "")")
			#expect(balance(card, in: budget) == left + 800_500 && balance(payer, in: budget) == 100_000)
		}
	}

	/// GC-2.2: a load paid from To Budget can leave it below 0, and the dialog says so first.
	@Test func aLoadThatLeavesToBudgetBelowZeroSaysSo() async throws {
		try await with { budget in
			let card = try await gift(500, in: budget)
			let left = try #require(await budget.workspace.budgetMonth(AllFeatures.november)).toBudget
			let model = await dialog(.load, card, in: budget)
			model.source.kind = .bought
			model.source.paidFromID = AllFeatures.checking
			model.source.chosenBudget = BudgetPlace(categoryId: nil)
			model.amount.type(CoreAmountReader().editText(max(left, 0) + 100, style: budget.workspace.numberStyle))
			await model.refreshPreview()
			let expected = budget.workspace.format.amount(left >= 0 ? -100 : left - 100)
			#expect(model.sentence?.warning == WalletFormWords.toBudgetBelowZero(expected, month: nil))
			#expect(model.sentence?.warning == "That leaves To Budget at \(expected)." && expected.hasPrefix("−"))
			#expect(model.sentence?.refusal == nil && model.canSave, "it can still be saved")
			let steps = steps(budget)
			#expect(await !model.save(having: LinesToRead()) && self.steps(budget) == steps, "the warning isn't on screen yet")
			model.amount.type("0")
			await model.refreshPreview()
			#expect(model.sentence == nil)
		}
	}

	@Test func aCountedCardIsReloadedFromItsUsualEnvelope() async throws {
		try await with { budget in
			let card = try await add(.counted(name: "Ferry Pass", envelope: .existing(categoryId: AllFeatures.diningOut)), to: budget)
			let model = await dialog(.load, card, in: budget)
			#expect(model.title == WalletFormWords.reloadTitle && model.categoryID == AllFeatures.diningOut)
			model.amount.type("20")
			#expect(!model.canSave, "nothing says which account paid")
			model.source.paidFromID = AllFeatures.checking
			await model.refreshPreview()
			let checking = try #require(model.payingAccounts.first { $0.id == AllFeatures.checking })
			#expect(model.sentence == CardSentence(text: WalletFormWords.countedReloadSummary("20.00", from: checking.name, envelopes: ["Dining Out"], moved: [], month: nil)))
			try #require(await model.save(), "\(model.problem ?? "")")
			let paid = try await #require(budget.workspace.report { try await $0.accounts() }).accounts.first { $0.id == AllFeatures.checking }?.total
			#expect(paid == checking.total - 2_000)
		}
	}

	/// It's spending from its envelope, so there's no row to say where the budget comes from and nothing asks.
	@Test func aCountedReloadLargerThanToBudgetIsNeverAskedWhereItsBudgetComesFrom() async throws {
		try await with { budget in
			let card = try await add(.counted(name: "Ferry Pass", envelope: .existing(categoryId: AllFeatures.diningOut)), to: budget)
			let left = max(try #require(await budget.workspace.budgetMonth(AllFeatures.november)).toBudget, 0)
			for amount in [2_000, left + 9_000_000, left + 90_000_000] {
				let model = await dialog(.load, card, in: budget), steps = steps(budget)
				model.source.paidFromID = AllFeatures.checking
				model.amount.type(CoreAmountReader().editText(amount, style: budget.workspace.numberStyle))
				await model.refreshPreview()
				#expect(!model.asksBudgetSource && model.canSave && model.linesToRead.missing == nil)
				#expect(await model.save() && self.steps(budget) == steps + 1, "\(amount): \(model.problem ?? "")")
			}
		}
	}

	/// GC-2.4: the reload is a purchase on the gift card that pays, so its budget moves too.
	@Test func aCountedReloadPaidByAGiftCardSaysWhereItsBudgetGoes() async throws {
		try await with { budget in
			let payer = try await gift(5_000, named: "Harbor Books", in: budget)
			let card = try await add(.counted(name: "Ferry Pass", envelope: .existing(categoryId: AllFeatures.diningOut)), to: budget)
			let own = try #require(payer.envelopeId)
			let held = try await self.budget(of: own, in: budget)
			let dining = try await self.budget(of: AllFeatures.diningOut, in: budget)
			let model = await dialog(.load, card, in: budget)
			model.amount.type("20")
			model.source.paidFromID = try #require(payer.account?.id)
			await model.refreshPreview()
			#expect(model.sentence?.text == "Saving counts 20.00 from Harbor Books as spent in Dining Out. 20.00 of budget moves from \(model.envelopeName(own)) to Dining Out.")
			try #require(await model.save(), "\(model.problem ?? "")")
			#expect(try await self.budget(of: own, in: budget) == held - 2_000)
			#expect(try await self.budget(of: AllFeatures.diningOut, in: budget) == dining + 2_000)
		}
	}

	@Test func aRideStartsInTheCardsEnvelopeAndAReloadAsBought() async throws {
		try await with { budget in
			let load = CardLoad(amount: 2_000, date: "2026-11-02", source: .alreadyHad, payee: nil, notes: nil)
			let card = try await add(.storedValue(kind: .transit, name: "Metro Card", load: load, envelope: .existing(categoryId: AllFeatures.diningOut), followsPurchases: true), to: budget)
			let ride = await dialog(.spend, card, in: budget)
			#expect(ride.title == WalletFormWords.recordRideTitle && ride.categoryID == AllFeatures.diningOut)
			ride.amount.type("2.75")
			await ride.refreshPreview()
			#expect(ride.sentence?.text == WalletFormWords.purchaseSummary([.init("2.75", in: ["Dining Out"])], moved: [], month: nil))
			try #require(await ride.save(), "\(ride.problem ?? "")")
			#expect(balance(card, in: budget) == 1_725)
			#expect(await dialog(.load, card, in: budget).source.kind == .bought)
		}
	}

	@Test func nothingFalseIsLeftWhileSomeoneTypes() async throws {
		try await with { budget in
			let card = try await gift(500, in: budget)
			let update = CardMoneyModel(workspace: budget.workspace, card: card, action: .updateBalance)
			await update.load()
			#expect(update.isAnswered && update.sentence == nil && !update.canSave, "they match, so there's nothing to say or save")
			update.amount.type("4.39")
			#expect(!update.isAnswered && update.sentence == nil)

			let short = await dialog(.spend, card, in: budget)
			short.categoryID = AllFeatures.diningOut
			for refused in ["-4", "", "4+"] {
				short.amount.type("10.60")
				await short.refreshPreview()
				#expect(short.isAnswered && short.sentence?.text != nil && short.offersRest)
				short.amount.type(refused)
				#expect(!short.isAnswered)
				await short.refreshPreview()
				#expect(short.isAnswered && short.sentence?.text == nil && !short.offersRest && short.shortText == nil, "\(refused)")
			}
		}
	}

	/// The money dialogs' pictures, as a model: an open dialog asks too, and goes away part way through.
	@Test func anotherAskThatWasCalledOffNeverAnswersForThisOne() async throws {
		try await with { budget in
			let card = try await gift(500, in: budget)
			let model = await dialog(.spend, card, in: budget)
			model.categoryID = AllFeatures.diningOut
			for round in 0..<12 {
				model.restAccountID = AllFeatures.checking
				model.amount.type("10.60")
				for text in ["10.60", "-4"] {
					model.amount.type(text)
					let other = Task { await model.refreshPreview() }
					for _ in 0..<round { await Task.yield() }
					other.cancel()
					await other.value
					let answeredByOther = model.isAnswered
					if !answeredByOther { await model.refreshPreview() }
					let said = model.sentence
					#expect(model.isAnswered)
					if text == "-4" {
						#expect(said?.refusal != nil && said?.text == nil && !model.offersRest, "round \(round), by the other: \(answeredByOther)")
					} else {
						#expect(said?.text?.contains("5.60") == true && model.offersRest, "round \(round), by the other: \(answeredByOther)")
					}
				}
			}
		}
	}

	@Test func updateBalanceOpensOnWhatVeritasHasAndRecordsTheDifference() async throws {
		try await with { budget in
			let card = try await gift(2_450, in: budget)
			let own = try #require(card.envelopeId)
			let model = await dialog(.updateBalance, card, in: budget)
			#expect(model.amount.text == "24.50" && !model.canSave && !model.asksEnvelope)
			#expect(model.isAnswered && model.sentence == nil)
			model.amount.type("18.40")
			await model.refreshPreview()
			#expect(model.sentence == CardSentence(text: WalletFormWords.balanceDown("6.10", envelope: model.envelopeName(own), moved: [])))
			#expect(model.canSave && !model.mayBeALoad)
			model.amount.type("30")
			await model.refreshPreview()
			#expect(model.sentence?.text == WalletFormWords.balanceUp("5.50", envelope: model.envelopeName(own), moved: []) && model.mayBeALoad)
			model.amount.type("-1")
			await model.refreshPreview()
			#expect(model.sentence?.refusal != nil && model.sentence?.text == nil, "the refusal is there before Save is pressed")
			model.amount.type("24.50")
			await model.refreshPreview()
			#expect(model.isAnswered && model.sentence == nil && !model.canSave, "and matching again leaves nothing")
			model.amount.type("18.40")
			await model.refreshPreview()
			try #require(await model.save(), "\(model.problem ?? "")")
			#expect(balance(card, in: budget) == 1_840)
		}
	}

	/// GC-4.6: with no envelope of its own to file the difference in, the card asks.
	@Test func updateBalanceAsksForAnEnvelopeWhenTheCardHasNone() async throws {
		try await with { budget in
			let model = await dialog(.updateBalance, try await gift(2_450, envelope: .none, in: budget), in: budget)
			model.amount.type("18.40")
			await model.refreshPreview()
			#expect(model.asksEnvelope && !model.canSave && model.sentence == nil)
			model.categoryID = AllFeatures.diningOut
			await model.refreshPreview()
			#expect(model.canSave && model.sentence?.text == WalletFormWords.balanceDown("6.10", envelope: "Dining Out", moved: []))
		}
	}

	/// The figure on screen is the one the save is checked against, so a change made meanwhile is never saved over unseen.
	@Test func aBalanceChangedWhileTheDialogIsOpenShowsInIt() async throws {
		try await with { budget in
			let card = try await gift(2_450, in: budget)
			let model = await dialog(.updateBalance, card, in: budget)
			model.amount.type("18.40")
			await model.refreshPreview()
			let key = model.previewKey
			try await run(.updateBalance(cardId: card.id, rowId: UUID().uuidString.lowercased(), says: 2_000, seen: 2_450, categoryId: nil), in: budget)
			#expect(model.previewKey != key, "the view asks again")
			await model.refreshPreview()
			#expect(model.balance == 2_000 && model.sentence?.text?.contains("1.60") == true)
			try #require(await model.save(), "\(model.problem ?? "")")
			#expect(balance(card, in: budget) == 1_840)
		}
	}

	@Test func savingWithNoAmountSaysOneIsNeeded() async throws {
		try await with { budget in
			let card = try await gift(500, in: budget)
			let model = await dialog(.spend, card, in: budget)
			let steps = steps(budget)
			#expect(await !model.save())
			#expect(model.problem == WalletFormWords.amountNeeded && self.steps(budget) == steps)
			model.amount.type("oops")
			#expect(await !model.save())
			#expect(model.amount.problem != nil)
			model.amount.type("-4")
			await model.refreshPreview()
			#expect(model.sentence?.refusal == WalletFormWords.amountNeeded && model.amountRefusal != nil, "it's said under the amount")

			let load = await dialog(.load, card, in: budget)
			load.amount.type("25")
			load.source.kind = .bought
			load.source.paidFromID = AllFeatures.checking
			load.source.fee.type("-4")
			load.source.feeEnvelopeID = AllFeatures.diningOut
			load.source.chosenBudget = BudgetPlace(categoryId: nil)
			await load.refreshPreview()
			#expect(load.feeRefusal == WalletFormWords.amountNeeded && load.amountRefusal == nil, "a refused fee isn't blamed on the amount")
			#expect(await !load.save())
			#expect(load.feeRefusal != nil && load.amountRefusal == nil)
		}
	}

	@Test func aKnownPayeeBringsItsEnvelopeButNeverReplacesOneThatWasPicked() async throws {
		try await with { budget in
			let card = try await gift(5_000, in: budget)
			let first = await dialog(.spend, card, in: budget)
			first.payee.type("Night Market")
			first.amount.type("4")
			first.categoryID = AllFeatures.diningOut
			await first.refreshPreview()
			try #require(await first.save(), "\(first.problem ?? "")")

			let second = await dialog(.spend, card, in: budget)
			second.payee.type("Night")
			let known = try #require(second.payee.suggestions.first { $0.name == "Night Market" })
			await second.choose(known)
			#expect(second.categoryID == AllFeatures.diningOut && second.amount.text == "4.00" && second.payee.suggestions.isEmpty)

			let third = await dialog(.spend, card, in: budget)
			third.categoryID = AllFeatures.groceries
			third.amount.type("7")
			await third.choose(known)
			#expect(third.categoryID == AllFeatures.groceries && third.amount.text == "7")
			third.payee.type("Night M")
			#expect(third.payee.chosen == nil, "changing the name lets go of the payee")
		}
	}

	// MARK: At zero

	@Test func spendingTheLastOfAGiftCardSaysSoOnceAndOnlyForYourOwnAction() async throws {
		try await with { budget in
			let shelf = budget.workspace.cards
			let card = try await gift(500, in: budget)
			let model = await dialog(.spend, card, in: budget)
			model.amount.type("5")
			try #require(await model.save(), "\(model.problem ?? "")")
			#expect(shelf.justUsedUp == [card.id])
			await budget.workspace.undo()
			#expect(shelf.justUsedUp.isEmpty)
			await budget.workspace.redo()
			#expect(shelf.justUsedUp.isEmpty, "redo isn't spending it again")

			await budget.workspace.undo()
			let update = await dialog(.updateBalance, card, in: budget)
			update.amount.type("0")
			await update.refreshPreview()
			try #require(await update.save(), "\(update.problem ?? "")")
			#expect(shelf.justUsedUp == [card.id])
			shelf.closeUsedUpNotice(card.id)
			await budget.workspace.refresh()
			#expect(shelf.justUsedUp.isEmpty)
		}
		try await with { budget in
			_ = try await gift(0, in: budget)
			#expect(budget.workspace.cards.justUsedUp.isEmpty, "a card added at 0 wasn't used up")
		}
	}

	@Test func aCardWithMoneyOnItSaysWhatToDoBeforeItsPutAway() async throws {
		try await with { budget in
			let wallet = WalletModel(workspace: budget.workspace)
			let card = try await gift(500, in: budget)
			#expect(wallet.puttingAway(card) == .holdsMoney(WalletFormWords.putAwayLeft("Corner Coffee", amount: "5.00")))
			let model = await dialog(.spend, card, in: budget)
			model.amount.type("7.50")
			#expect(await !model.save() && model.shortText == WalletFormWords.short("2.50"), "the card can't pay for all of it, which hadn't been said yet")
			try #require(await model.save(), "\(model.problem ?? "")")
			let short = try #require(budget.workspace.cards.card(card.id))
			#expect(wallet.puttingAway(short) == .holdsMoney(WalletFormWords.putAwayShort("Corner Coffee", amount: "2.50")))
			let update = await dialog(.updateBalance, short, in: budget)
			#expect(update.amount.text == "0.00" && update.canSave, "a card can't say less than 0, so it opens on 0")
			try #require(await update.save(), "\(update.problem ?? "")")
			#expect(wallet.puttingAway(try #require(budget.workspace.cards.card(card.id))) == .ready)
		}
	}
}

/// How the dialogs ask the core, over a session that answers when it's told to.
@MainActor
struct CardMoneyPreviewTests {
	private final class SlowCards: BudgetSession, @unchecked Sendable {
		let canExport = false
		static let card = WalletCard(
			id: "card", kind: .gift, name: "Corner Coffee", design: "coffee", colorway: 0, hasPicture: false,
			account: WalletCardAccount(id: "card-account", name: "Corner Coffee", balance: 100_000, shared: false, firstRow: "2026-11-02", latestRow: "2026-11-02", lastSpent: nil),
			expiry: nil, expiryState: .none, print: CardPrint(lastFour: nil, nameOnCard: nil), envelopeId: nil, envelopeWorks: false, followsPurchases: true,
			putAway: nil, offerPutAway: false, canRemove: false
		)
		@Guarded var asked: [Int64] = []
		@Guarded var held: [Int64: CheckedContinuation<Void, Never>] = [:]
		@Guarded var holds: Set<Int64> = []
		@Guarded var monthFails = false
		enum Trouble { case calledOff, broken }
		@Guarded var previewTrouble: Trouble?
		/// What happens to the budget while each preview is read.
		@Guarded var meanwhile: (@Sendable () async -> Void)?
		/// What happens to each read of the shortfall, first to last.
		@Guarded var shortfallTroubles: [Trouble?] = []
		@Guarded var saved: [Command] = []

		private static func check(_ trouble: Trouble?) throws {
			switch trouble {
			case .calledOff: throw FfiError.Cancelled
			case .broken: throw FfiError.Io(message: "The disk is full.")
			case nil: break
			}
		}

		func cardShortfall(cardID: String, amount: Int64, today: String) async throws -> Int64 {
			try Self.check(shortfallTroubles.isEmpty ? nil : shortfallTroubles.removeFirst())
			return max(amount - (card.account?.balance ?? 0), 0)
		}
		/// What the rules make of a purchase. As it was typed unless a test says otherwise.
		@Guarded var written: @Sendable (CardPurchase) -> [WrittenRow] = { purchase in
			[WrittenRow(transactionId: purchase.id, accountId: "card-account", amount: -purchase.amount, categoryIds: [purchase.categoryId], filedCategoryIds: [purchase.categoryId], filedAmount: -purchase.amount, movedTo: [])]
		}

		func cardChoices() async throws -> CardChoices { CardChoices(giftCards: .missing, envelopeIds: ["savings-a", "savings-b"], canBecomeCard: [], canHaveCredit: [], canHaveDebit: canHaveDebit) }
		@Guarded var canHaveDebit: [String] = []
		@Guarded var memory: PayeeMemory?
		func payeeMemory(_ payeeID: String) async throws -> PayeeMemory? { memory }
		@Guarded var budgetFrom: BudgetPlace?
		func cardLoadSource(cardID: String?, kind: CardKind, envelopeID: String?, amount: Int64, date: String, today: String) async throws -> BudgetPlace? { budgetFrom }

		func cardPreview(_ command: WalletCommand, today: String) async throws -> CardPreview {
			guard case .recordPurchase(_, let purchase) = command else {
				return CardPreview(effects: CardEffects(setAsides: [], broughtBack: [], removedFaces: []), written: [], month: Month(date: today)!, toBudget: 0, toBudgetShort: nil)
			}
			try Self.check(previewTrouble)
			asked.append(purchase.amount)
			await meanwhile?()
			if holds.contains(purchase.amount) { await withCheckedContinuation { held[purchase.amount] = $0 } }
			return CardPreview(effects: CardEffects(setAsides: [], broughtBack: [], removedFaces: []), written: written(purchase), month: Month(date: today)!, toBudget: 0, toBudgetShort: nil)
		}
		func wallet(today: String) async throws -> WalletPage { WalletPage(leftOnGiftCards: nil, onTransitCards: nil, owedOnCreditCards: nil, cards: [card]) }
		@Guarded var card = SlowCards.card
		func accounts() async throws -> AccountList { AccountList(accounts: [
			AccountDetail(id: "checking", name: "Checking", offBudget: false, closed: false, groupId: nil, cleared: 100, uncleared: 0, total: 100, note: nil, lastReconciled: nil)
		], groups: []) }
		func payees() async throws -> [PayeeDetail] { [] }
		func budgetMonth(_ month: Month, today: String) async throws -> BudgetMonth {
			if monthFails { throw FfiError.Io(message: "The disk is full.") }
			return TransferFakeSession().month
		}
		func overview() async throws -> BudgetOverview {
			BudgetOverview(name: "Household", document: URL(filePath: "/tmp/budget"), readOnly: readOnly, accountGroups: [])
		}
		@Guarded var readOnly: ReadOnlyKind?
		func undo() async throws {}
		func redo() async throws {}
		func maintain() async throws {}
		func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
		func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
		func close() async {}
		func perform(_ command: Command) async throws { saved.append(command) }
	}

	private final class Library: BudgetLibrary, @unchecked Sendable {
		let session: SlowCards
		init(session: SlowCards) { self.session = session }
		func newBudgetDirectory() -> URL { URL(filePath: "/tmp/budgets/new") }
		func open(document: URL) async throws -> any BudgetSession { session }
		func importActualZip(_ zip: URL, saveAs document: URL) async throws -> any BudgetSession { session }
		func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession { session }
		func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
		func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
	}

	private func workspace(_ session: SlowCards) async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: Library(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		return workspace
	}

	private func dialog(_ session: SlowCards, _ action: CardMoneyModel.Action = .spend) async -> CardMoneyModel {
		let model = CardMoneyModel(workspace: await workspace(session), card: SlowCards.card, action: action, reader: FakeAmounts.reader)
		await model.load()
		return model
	}

	private func saves(_ changes: KeyValuePairs<String, @MainActor @Sendable (CardMoneyModel) async throws -> Void>, in session: SlowCards, open: @MainActor () async throws -> CardMoneyModel) async throws {
		try await savesEachChange(changes, open: open, lines: { $0.linesToRead }, save: { await $0.save(having: $1) }) { session.saved.map { "\($0)" } }
	}

	@Test func everyFieldOfAPurchaseIsSavedAfterTheCheck() async throws {
		let session = SlowCards()
		let cafe = PayeeDetail(id: "cafe", name: "Harbor Cafe", transferAccountId: nil, favorite: false, learnCategories: false, transactions: 1)
		try await saves([
			"amount": { $0.amount.type("6.00") }, "short": { $0.amount.type("1060.00") }, "date": { $0.date = try day("2026-10-02") }, "envelope": { $0.categoryID = "savings-a" },
			"notes": { $0.notes = "Lunch" }, "payee": { $0.payee.type("Harbor Market") }, "a payee typed in full, then picked": { await $0.choose(cafe) },
			"what another account pays": { $0.amount.type("1060.00"); $0.restAccountID = "checking" }
		], in: session) {
			let model = await dialog(session)
			model.amount.type("5.00")
			model.payee.type("Harbor Cafe")
			await model.refreshPreview()
			return model
		}
	}

	@Test func everyFieldOfALoadIsSavedAfterTheCheck() async throws {
		let session = SlowCards()
		try await saves([
			"amount": { $0.amount.type("21.00") }, "date": { $0.date = try day("2026-10-02") }, "paid from": { $0.source.paidFromID = "savings" },
			"fee": { $0.source.fee.type("2.00") }, "its envelope": { $0.source.feeEnvelopeID = "savings-b" }, "the budget": { $0.source.chosenBudget = BudgetPlace(categoryId: "savings-a") },
			"a gift": { $0.source.kind = .gift; $0.source.incomeEnvelopeID = "salary" }, "a refund": { $0.source.kind = .refund; $0.source.refundEnvelopeID = "savings-a" },
			"rewards": { $0.source.kind = .rewards; $0.source.rewardsEnvelopeID = "savings-a" }
		], in: session) {
			let model = await dialog(session, .load)
			model.amount.type("20.00")
			model.source.kind = .bought
			model.source.paidFromID = "checking"
			model.source.fee.type("1.00")
			model.source.feeEnvelopeID = "savings-a"
			await model.refreshPreview()
			return model
		}
	}

	private func updating(_ session: SlowCards) async -> CardMoneyModel {
		let model = await dialog(session, .updateBalance)
		model.amount.type("900.00")
		model.categoryID = "savings-a"
		await model.refreshPreview()
		return model
	}

	@Test func everyFieldOfABalanceIsSavedAfterTheCheck() async throws {
		let session = SlowCards()
		try await saves(["amount": { $0.amount.type("800.00") }, "envelope": { $0.categoryID = "savings-b" }], in: session) { await updating(session) }
	}

	/// The card's balance is part of what's saved, and a sync can change it while the dialog is open.
	@Test func aBalanceIsComparedWithWhatIsOnTheCardNow() async throws {
		let session = SlowCards()
		let model = await updating(session)
		session.card.account?.balance = 95_000
		await model.workspace.perform(.renameCategory(categoryId: "savings-a", name: "Trips"))
		#expect(await model.save(having: model.linesToRead), "\(model.problem ?? "nothing said")")
		guard case .wallet(.updateBalance(_, _, let says, let seen, _), _) = session.saved.last else { Issue.record("nothing saved"); return }
		#expect(says == 90_000 && seen == 95_000)

		session.card.account?.balance = 100_000
		let unread = await updating(session), read = unread.linesToRead, written = session.saved.count
		session.card.account?.balance = 95_000
		await unread.workspace.perform(.renameCategory(categoryId: "savings-a", name: "Tours"))
		#expect(await !unread.save(having: read) && session.saved.count == written + 1 && unread.problem == WalletFormWords.balanceChanged)
		#expect(await unread.save(having: unread.linesToRead) && session.saved.count == written + 2)

		session.card.account?.balance = 100_000
		let same = await updating(session), count = session.saved.count
		session.card.account?.balance = 90_000
		await same.workspace.perform(.renameCategory(categoryId: "savings-a", name: "Travel"))
		#expect(await !same.save(having: same.linesToRead) && session.saved.count == count + 1)
		#expect(same.difference == 0 && !same.canSave, "it says there's nothing left to change")
	}

	private func form(_ session: SlowCards, _ purpose: CardFormModel.Purpose, kind: CardKind = .gift) async -> CardFormModel {
		let form = CardFormModel(workspace: await workspace(session), purpose: purpose, kind: kind, reader: FakeAmounts.reader) { kind, _ in "\(kind)-a" }
		await form.load()
		await form.refreshBudget()
		return form
	}

	private func saves(_ changes: KeyValuePairs<String, @MainActor @Sendable (CardFormModel) async throws -> Void>, in session: SlowCards, open: @MainActor () async throws -> CardFormModel) async throws {
		try await savesEachChange(changes, open: open, lines: { $0.linesToRead }, save: { await $0.save(having: $1) != nil }) { session.saved.map { "\($0)" } }
	}

	@Test func everyFieldOfACardIsSavedAfterTheCheck() async throws {
		let session = SlowCards()
		let shared: KeyValuePairs<String, @MainActor @Sendable (CardFormModel) async throws -> Void> = [
			"name": { $0.name = "Harbor Cafe" }, "look": { $0.pick(CardLook(design: "waves", colorway: 1, picture: nil)) }, "picture": { $0.pick(CardLook(design: "waves", colorway: 0, picture: Data([1]))) },
			"expiry": { $0.expiryKind = .month; $0.expires.month = 4; $0.expires.year = 2028 }, "envelope": { $0.envelope = .existing(categoryId: "savings-a") }, "following purchases": { $0.followsPurchases = false }
		]
		try await saves(shared, in: session) { await form(session, .edit(SlowCards.card)) }
		func adding() async -> CardFormModel {
			let form = await form(session, .add)
			form.name = "Corner Coffee"
			form.balance.type("20.00")
			form.source.kind = .bought
			form.source.paidFromID = "checking"
			form.source.chosenBudget = BudgetPlace(categoryId: "savings-a")
			await form.refreshBudget()
			return form
		}
		try await saves(shared, in: session) { await adding() }
		try await saves([
			"balance": { $0.balance.type("21.00") }, "source": { $0.source.kind = .alreadyHad }, "paid from": { $0.source.paidFromID = "savings" },
			"the budget": { $0.source.chosenBudget = BudgetPlace(categoryId: "savings-b") }, "fee": { $0.source.fee.type("2.00"); $0.source.feeEnvelopeID = "savings-b" }
		], in: session) { await adding() }
		let accounts = ["checking", "savings"].map { CardFormModel.Account(id: $0, name: $0, refusal: nil, balance: 0) }
		try await saves([
			"last four": { $0.typeLastFour("4242") }, "name on the card": { $0.nameOnCard = "A. Household" }, "account": { $0.choose(account: accounts[1]) }
		], in: session) {
			let form = await form(session, .add, kind: .debit)
			form.name = "Everyday"
			form.choose(account: accounts[0])
			await form.refreshBudget()
			return form
		}
	}

	@Test func aMonthThatCannotBeReadIsSaidInTheDialog() async throws {
		let session = SlowCards()
		session.monthFails = true
		let model = await dialog(session)
		#expect(model.failure != nil && !model.canSave)
		session.monthFails = false
		await model.load()
		#expect(model.failure == nil && model.canSave)
	}

	/// The card has 1,000.00, so 60.00 of this is left for Checking.
	private func split(_ session: SlowCards) async -> CardMoneyModel {
		let model = await dialog(session)
		model.amount.type("1060.00")
		model.restAccountID = "checking"
		return model
	}

	private func rest(_ command: Command?) -> Int64? {
		guard case .wallet(.recordPurchase(_, let purchase), _) = command else { return nil }
		return purchase.rest?.amount
	}

	@Test func aPreviewCalledOffIsNotAnAnswer() async throws {
		let session = SlowCards()
		let model = await dialog(session)
		model.amount.type("5.00")
		session.previewTrouble = .calledOff
		await model.refreshPreview()
		#expect(!model.isAnswered && model.sentence == nil)
		session.previewTrouble = nil
		await model.refreshPreview()
		#expect(model.isAnswered && model.sentence?.text?.contains("5.00") == true)
	}

	@Test func aShortfallCalledOffNeverHidesTheSecondPayment() async throws {
		let session = SlowCards()
		let model = await split(session)
		await model.refreshPreview()
		#expect(model.isAnswered && model.offersRest && model.shortBy == 6_000)
		// The first read is for the row, and the second for the sentence.
		for troubles: [SlowCards.Trouble?] in [[.calledOff], [nil, .calledOff]] {
			model.notes += "."
			session.shortfallTroubles = troubles
			let asked = session.asked.count
			await model.refreshPreview()
			#expect(!model.isAnswered && model.offersRest && model.shortBy == 6_000 && session.asked.count == asked, "\(troubles)")
			await model.refreshPreview()
			#expect(model.isAnswered && model.offersRest)
		}
	}

	@Test func aQuestionTheScreenStopsWaitingForStillGetsItsAnswer() async throws {
		let session = SlowCards()
		let model = await dialog(session)
		session.holds = [500]
		model.amount.type("5.00")
		let asking = Task { await model.refreshPreview() }
		for _ in 0..<500 where session.held[500] == nil { try await Task.sleep(for: .milliseconds(2)) }
		asking.cancel()
		try #require(session.held[500]).resume()
		await asking.value
		#expect(model.isAnswered && model.sentence?.text?.contains("5.00") == true)
	}

	/// The card has 1,000.00. The dialog's own check takes an older one's place while Save waits for it.
	@Test func aCardThatIsShortIsNeverSavedBeforeItsSaid() async throws {
		let session = SlowCards()
		let model = await dialog(session)
		let read = model.linesToRead
		model.amount.type("1060.00")
		#expect(await !model.save(having: read) && model.shortText != nil, "it was typed since the last check")
		#expect(await !model.save(having: read) && session.saved.isEmpty, "it's known, and still not on screen")
		#expect(await model.save(having: model.linesToRead) && session.saved.count == 1)
	}

	/// What Checking pays is a figure on screen, so another one is shown before it's saved.
	@Test(arguments: [
		("what's typed", "1080.00", 100_000, 8_000, "The part Checking pays is now 80.00, so we saved nothing. Press Save again to go ahead."),
		("the balance", "1060.00", 95_000, 11_000, "The part Checking pays is now 110.00, so we saved nothing. Press Save again to go ahead."),
		("the card covers it", "1060.00", 200_000, nil, "Checking no longer pays any of this, so we saved nothing. Press Save again to go ahead.")
	] as [(String, String, Int64, Int64?, String)])
	func whatAnotherAccountPaysIsSavedOnlyOnceItWasRead(_ moved: String, amount: String, balance: Int64, pays: Int64?, says: String) async throws {
		let session = SlowCards()
		let model = await split(session)
		await model.refreshPreview()
		let read = model.linesToRead
		#expect(model.shortBy == 6_000 && model.restChanged == nil)
		model.amount.type(amount)
		session.card.account?.balance = balance
		await model.workspace.perform(.renameCategory(categoryId: "savings-a", name: "Trips"))
		#expect(await !model.save(having: read) && session.saved.count == 1, "\(moved): only the rename is saved")
		#expect(model.restChanged == says && model.linesToRead.newLines(since: read) == [says])
		#expect(model.refusal == nil && model.sentence?.text != nil, "what saving does stays on screen")
		#expect(model.shortBy == pays ?? 0)
		#expect(await !model.save(having: read) && session.saved.count == 1, "it's known, and still not on screen")
		#expect(await model.save(having: model.linesToRead) && session.saved.count == 2)
		#expect(rest(session.saved.last) == pays && model.restChanged == nil)
	}

	/// A rule can file it somewhere else while the dialog is open, and only the sentence says so.
	@Test func whatARuleMakesOfAPurchaseIsReadFirst() async throws {
		let session = SlowCards()
		let model = await dialog(session)
		model.amount.type("5.00")
		model.categoryID = "savings-a"
		await model.refreshPreview()
		let read = model.linesToRead
		func files(_ envelope: String, moving amounts: [Int64], turned isTurned: Bool = false) {
			session.written = { purchase in
				let moved = zip(["checking", "savings"], amounts).map { MovedTo(accountId: $0, amount: $1) }
				return [WrittenRow(
					transactionId: purchase.id, accountId: "card-account", amount: -purchase.amount, categoryIds: isTurned ? [envelope, nil] : [nil, envelope], filedCategoryIds: [envelope],
					filedAmount: amounts.reduce(-purchase.amount, +), movedTo: isTurned ? moved : moved.reversed()
				)]
			}
		}
		files("savings-b", moving: [100, 200])
		#expect(await !model.save(having: read) && session.saved.isEmpty)
		#expect(model.linesToRead.newLines(since: read) == [try #require(model.sentence?.text)])
		let filed = model.linesToRead
		files("savings-b", moving: [100, 200], turned: true)
		await model.refreshPreview()
		#expect(!model.linesToRead.hasNew(since: filed), "the core lists the parts in any order")
		files("savings-b", moving: [100, 250])
		#expect(await !model.save(having: filed) && session.saved.isEmpty, "another account gets more")
		#expect(await model.save(having: model.linesToRead) && session.saved.count == 1)
	}

	@Test func whatAPayeeBringsToAPurchaseIsReadFirst() async throws {
		let session = SlowCards()
		session.memory = PayeeMemory(categoryId: "savings-a", amount: -400, date: "2026-11-02")
		let model = await dialog(session), read = model.linesToRead
		await model.choose(PayeeDetail(id: "cafe", name: "Harbor Cafe", transferAccountId: nil, favorite: false, learnCategories: false, transactions: 1))
		#expect(await !model.save(having: read) && session.saved.isEmpty)
		#expect(model.linesToRead.newLines(since: read) == ["Amount, 4.00", "Envelope, Savings"] && model.linesToRead.stop(since: read) == .edited, "they picked the payee")
		var picked = read
		picked.form = model.linesToRead.form
		#expect(model.linesToRead.stop(since: picked) == .unread)
		#expect(await model.save(having: model.linesToRead) && session.saved.count == 1)
	}

	/// A payee picked just before Save can bring them while it's still checking.
	@Test func whatAPayeeBringsDuringTheCheckIsNewAndNotAnEdit() async throws {
		let cafe = PayeeDetail(id: "cafe", name: "Harbor Cafe", transferAccountId: nil, favorite: false, learnCategories: false, transactions: 1)
		func stopped(by change: @escaping @MainActor @Sendable (CardMoneyModel) async -> Void) async throws -> SaveBeingChecked.State {
			let session = SlowCards(), model = await dialog(session)
			model.payee.choose(cafe)
			model.amount.type("5.00")
			await model.refreshPreview()
			let read = model.linesToRead.pressed(model.linesToRead), press = try #require(read.press)
			session.memory = PayeeMemory(categoryId: "savings-a", amount: -400, date: "2026-11-02")
			session.meanwhile = { [session] in
				session.meanwhile = nil
				await change(model)
			}
			#expect(await !model.save(having: read) && session.saved.isEmpty)
			return press.state
		}
		#expect(try await stopped { await $0.choose(cafe) } == .stopped(.unread))
		#expect(try await stopped { $0.categoryID = "savings-b" } == .stopped(.edited))
		#expect(try await stopped { $0.amount.type("6.00") } == .stopped(.edited))
	}

	/// Where the budget comes from is ours until the person picks it, on a card there is and on a new one.
	@Test func whereTheBudgetComesFromIsReadFirst() async throws {
		let session = SlowCards()
		(session.card.envelopeId, session.card.envelopeWorks) = ("savings-a", true)
		session.budgetFrom = BudgetPlace(categoryId: "interest")
		let load = CardMoneyModel(workspace: await workspace(session), card: session.card, action: .load, reader: FakeAmounts.reader)
		await load.load()
		load.amount.type("20.00")
		(load.source.kind, load.source.paidFromID) = (.bought, "checking")
		await load.refreshPreview()
		let read = load.linesToRead
		session.budgetFrom = BudgetPlace(categoryId: "savings-b")
		#expect(await !load.save(having: read) && session.saved.isEmpty)
		#expect(load.linesToRead.newLines(since: read) == ["Budget from, Investments"])
		#expect(await load.save(having: load.linesToRead) && session.saved.count == 1)

		let form = await form(session, .add)
		form.name = "Harbor Books"
		form.balance.type("20.00")
		(form.source.kind, form.source.paidFromID) = (.bought, "checking")
		await form.refreshBudget()
		let shown = form.linesToRead
		session.budgetFrom = BudgetPlace(categoryId: nil)
		#expect(await form.save(having: shown) == nil && session.saved.count == 1)
		#expect(form.linesToRead.newLines(since: shown) == ["Budget from, To Budget"])
		#expect(await form.save(having: form.linesToRead) != nil && session.saved.count == 2)
	}

	@Test func aCardSaysWhatItNeedsBeforeItCanBeSaved() async throws {
		let session = SlowCards()
		let update = await updating(session), drawn = update.linesToRead
		update.amount.type("1000.00")
		let same = drawn.pressed(update.linesToRead)
		#expect(await !update.save(having: same) && !update.canSave && update.problem == nil)
		#expect(same.press?.state == .stopped(.missing(.init("That's already the card's balance, so there's nothing to update."))))
		expectNothingMissing(update, canSave: false)

		let form = await form(session, .add)
		form.name = "Harbor Books"
		(form.source.kind, form.source.paidFromID) = (.bought, "checking")
		await form.refreshBudget()
		let read = form.linesToRead.pressed(form.linesToRead)
		form.balance.type("20.00")
		#expect(await form.save(having: read) == nil && !form.canSave && form.problem == nil)
		#expect(form.linesToRead.stop(since: read) == .missing(.init("Choose where the budget comes from: an envelope or To Budget.")))
		form.source.chosenBudget = BudgetPlace(categoryId: nil)
		#expect(form.linesToRead.missing == nil)

		(session.card.envelopeId, session.card.envelopeWorks) = ("savings-a", true)
		let load = CardMoneyModel(workspace: await workspace(session), card: session.card, action: .load, reader: FakeAmounts.reader)
		await load.load()
		load.amount.type("20.00")
		(load.source.kind, load.source.paidFromID) = (.bought, "checking")
		await load.refreshPreview()
		#expect(!load.canSave && load.linesToRead.missing == .init("Choose where the budget comes from: an envelope or To Budget."))
		#expect(await !load.save(having: load.linesToRead) && load.refusal == nil && session.saved.isEmpty)
		session.budgetFrom = BudgetPlace(categoryId: nil)
		await load.refreshPreview()
		#expect(load.canSave && load.linesToRead.missing == nil)
		load.amount.type("0")
		#expect(await !load.save(having: load.linesToRead) && load.amountRefusal == "Enter an amount above 0." && load.linesToRead.missing == nil)
	}

	private static let envelope = "Choose an envelope.", paidFrom = "Choose the account it was paid from.", above0 = "Enter an amount above 0."

	@Test func addMoneyAsksForEachThingInTheOrderOfItsRows() async throws {
		let session = SlowCards()
		(session.card.envelopeId, session.card.envelopeWorks) = ("savings-a", true)
		let load = CardMoneyModel(workspace: await workspace(session), card: session.card, action: .load, reader: FakeAmounts.reader)
		expectNothingMissing(load, canSave: false)
		await load.load()
		await expectAsks(load, Self.above0)
		load.amount.type("11+")
		await expectAsks(load, "We can't read 11+ as an amount.")
		load.amount.type("20.00")
		await load.refreshPreview()
		await expectAsks(load, "Choose an answer for Where it came from.")
		for kind in [CardMoneySource.Kind.gift, .employer, .promotion, .refund] {
			load.source.kind = kind
			await expectAsks(load, Self.envelope)
		}
		(load.source.incomeEnvelopeID, load.source.refundEnvelopeID) = ("salary", "savings-a")
		for kind in [CardMoneySource.Kind.gift, .employer, .promotion, .refund, .rewards] {
			load.source.kind = kind
			expectNothingMissing(load, canSave: true)
		}
		load.source.kind = .bought
		await expectAsks(load, Self.paidFrom)
		load.source.paidFromID = "checking"
		load.source.fee.type("1.00")
		await expectAsks(load, Self.envelope)
		load.source.feeEnvelopeID = "savings-b"
		await load.refreshPreview()
		await expectAsks(load, "Choose where the budget comes from: an envelope or To Budget.")
		load.source.chosenBudget = BudgetPlace(categoryId: nil)
		expectNothingMissing(load, canSave: true)
		#expect(session.saved.isEmpty)
		#expect(await load.save(having: load.linesToRead) && session.saved.count == 1)
	}

	/// The fee's row goes when the money wasn't bought, and what was wrong with it goes too.
	@Test func aFeeNobodyCanReadIsOnlyWrongWhileItsOnScreen() async throws {
		let session = SlowCards(), wrong = "We can't read 4+ as an amount."
		(session.card.envelopeId, session.card.envelopeWorks) = ("savings-a", true)
		let load = CardMoneyModel(workspace: await workspace(session), card: session.card, action: .load, reader: FakeAmounts.reader)
		await load.load()
		load.amount.type("20.00")
		let gift = await form(session, .add)
		gift.name = "Harbor Books"
		gift.balance.type("20.00")
		for (dialog, source) in [(load as any AsksForMissing, load.source), (gift, gift.source)] {
			(source.kind, source.paidFromID, source.feeEnvelopeID, source.chosenBudget) = (.bought, "checking", "savings-b", BudgetPlace(categoryId: nil))
			source.fee.type("4+")
			#expect(await !dialog.press(having: dialog.linesToRead))
			#expect(source.feeProblem == wrong && dialog.said == wrong)
			(source.kind, source.refundEnvelopeID) = (.refund, nil)
			#expect(source.feeProblem == nil)
			await expectAsks(dialog, Self.envelope)
			source.kind = .bought
			#expect(source.feeProblem == wrong, "it's on screen again")
		}
		#expect(session.saved.isEmpty)
	}

	@Test func aCountedReloadAsksForItsAccountAndEnvelope() async throws {
		let session = SlowCards()
		(session.card.kind, session.card.account) = (.transit, nil)
		let reload = CardMoneyModel(workspace: await workspace(session), card: session.card, action: .load, reader: FakeAmounts.reader)
		await reload.load()
		await expectAsks(reload, Self.above0)
		reload.amount.type("20.00")
		await expectAsks(reload, Self.paidFrom)
		reload.source.paidFromID = "checking"
		await expectAsks(reload, Self.envelope)
		reload.categoryID = "savings-a"
		expectNothingMissing(reload, canSave: true)
	}

	/// The balance on the card is in the row above what's typed, so Save is off without a word while they're the same.
	@Test func updateBalanceIsOffWhileThereIsNothingToUpdate() async throws {
		let update = await dialog(SlowCards(), .updateBalance)
		expectNothingMissing(update, canSave: false)
		update.amount.type("900.00")
		await update.refreshPreview()
		await expectAsks(update, Self.envelope)
		update.categoryID = "savings-a"
		expectNothingMissing(update, canSave: true)
	}

	@Test func aNewCardAsksForEachThingInTheOrderOfItsRows() async throws {
		let session = SlowCards()
		let loading = CardFormModel(workspace: await workspace(session), purpose: .add, kind: .gift, reader: FakeAmounts.reader) { kind, _ in "\(kind)-a" }
		expectNothingMissing(loading, canSave: false)
		let editing = CardFormModel(workspace: await workspace(session), purpose: .edit(SlowCards.card), kind: .gift, reader: FakeAmounts.reader) { kind, _ in "\(kind)-a" }
		editing.name = ""
		expectNothingMissing(editing, canSave: false)
		let gift = await form(session, .add), name = "Enter a name for the card. The one shown is only an example."
		await expectAsks(gift, name)
		gift.balance.type("11+")
		await expectAsks(gift, name)
		gift.name = "Harbor Books"
		expectNothingMissing(gift, canSave: true)
		#expect(await gift.save(having: gift.linesToRead) == nil && gift.problem == "We can't read 11+ as an amount." && session.saved.isEmpty)
	}

	@Test func aCardAsksForTheRestOfItsDate() async throws {
		let session = SlowCards()
		for purpose in [CardFormModel.Purpose.add, .edit(SlowCards.card), .makeCard(accountID: "checking", name: "Everyday")] {
			let form = await form(session, purpose)
			if purpose == .add { form.name = "Harbor Books" }
			form.expiryKind = .month
			expectNothingMissing(form, canSave: true)
			form.expires.month = 4
			await expectAsks(form, "Choose the year the card expires, or choose No date.")
			(form.expires.month, form.expires.year) = (nil, 2028)
			await expectAsks(form, "Choose the month the card expires, or choose No date.")
			form.expiryKind = .day
			await expectAsks(form, "Choose the month and day the card expires, or choose No date.")
			(form.expires.month, form.expires.year) = (4, nil)
			await expectAsks(form, "Choose the day and year the card expires, or choose No date.")
			form.expires.year = 2028
			await expectAsks(form, "Choose the day the card expires, or choose No date.")
			form.expiryKind = .none
			expectNothingMissing(form, canSave: true)
		}
		#expect(session.saved.isEmpty)
	}

	@Test func aCardAsksForItsAccountEnvelopeAndWhoPaid() async throws {
		let session = SlowCards()
		session.canHaveDebit = ["checking"]
		let debit = await form(session, .add, kind: .debit)
		await expectAsks(debit, "Choose an account for the card.")
		debit.choose(account: CardFormModel.Account(id: "checking", name: "Checking", refusal: nil, balance: 0))
		expectNothingMissing(debit, canSave: true)
		debit.name = " "
		await expectAsks(debit, "Enter a name for the card. The one shown is only an example.")

		let gift = await form(session, .add)
		gift.name = "Harbor Books"
		gift.source.kind = .bought
		await expectAsks(gift, Self.above0)
		gift.balance.type("20.00")
		await gift.refreshBudget()
		await expectAsks(gift, Self.paidFrom)
		gift.source.kind = .alreadyHad
		expectNothingMissing(gift, canSave: true)
		gift.envelope = nil
		await expectAsks(gift, Self.envelope)

		session.card.kind = .transit
		let ride = await form(session, .edit(session.card))
		ride.count(.whenLoaded)
		await expectAsks(ride, Self.envelope)
		ride.switchEnvelopeID = "savings-a"
		expectNothingMissing(ride, canSave: true)
		#expect(session.saved.isEmpty)
	}

	@Test func aReadOnlyBudgetAsksForNothing() async throws {
		let session = SlowCards()
		session.readOnly = .openElsewhere
		session.canHaveDebit = ["checking"]
		for action in [CardMoneyModel.Action.spend, .load, .updateBalance] { expectNothingMissing(await dialog(session, action), canSave: false) }
		for kind in [CardKind.gift, .transit, .debit] { expectNothingMissing(await form(session, .add, kind: kind), canSave: false) }
	}

	/// Changes that never stop end the check, and it isn't mistaken for an amount that's missing.
	@Test func aPurchaseStopsBeingCheckedWhenTheBudgetKeepsChanging() async throws {
		let session = SlowCards()
		let model = await split(session), workspace = model.workspace
		await model.refreshPreview()
		let asked = session.asked.count
		session.meanwhile = { await workspace.perform(.renameCategory(categoryId: "savings-a", name: "Trips")) }
		#expect(await !model.save(having: model.linesToRead))
		#expect(session.saved.allSatisfy { rest($0) == nil } && session.asked.count == asked + ChecksBeforeSaving.limit)
		#expect(workspace.alert == ErrorPresentation.keepsChanging && model.problem == nil && model.canSave)
		session.meanwhile = nil
		workspace.alert = nil
		#expect(await model.save(having: model.linesToRead) && rest(session.saved.last) == 6_000 && workspace.alert == nil)
	}

	/// A purchase saved without the part Checking pays would be wrong in both accounts.
	@Test func aPurchaseIsNeverSavedWithoutItsSecondPayment() async throws {
		let session = SlowCards()
		let model = await split(session)
		await model.refreshPreview()
		for trouble in [SlowCards.Trouble.calledOff, .broken] {
			session.shortfallTroubles = [trouble]
			#expect(await !model.save() && session.saved.isEmpty)
			#expect((model.workspace.alert != nil) == (trouble == .broken))
		}
		#expect(await model.save())
		#expect(session.saved.count == 1 && rest(session.saved.first) == 6_000)
	}

	@Test func anOlderAnswerNeverReplacesANewerOne() async throws {
		let session = SlowCards()
		let model = await dialog(session)
		session.holds = [500]
		model.amount.type("5.00")
		let older = Task { await model.refreshPreview() }
		for _ in 0..<500 where session.held[500] == nil { try await Task.sleep(for: .milliseconds(2)) }
		let waiting = try #require(session.held[500])
		model.amount.type("7.00")
		await model.refreshPreview()
		let newer = try #require(model.sentence?.text)
		#expect(newer.contains("7.00"))
		waiting.resume()
		await older.value
		#expect(session.asked == [500, 700] && model.sentence?.text == newer)
	}

	/// GC-2.5: a rule can split a row, or send what each account paid somewhere else.
	@Test func theSentenceSaysWhereTheRulesPutARow() async throws {
		let session = SlowCards()
		let model = await dialog(session)
		let ids = TransferFakeSession().month.groups.flatMap(\.envelopes).map(\.id)
		let names = ids.map(model.envelopeName)
		model.amount.type("7.00")
		let sentence = { (written: @escaping @Sendable (CardPurchase) -> [WrittenRow]) in
			session.written = written
			await model.refreshPreview()
			return model.sentence?.text
		}
		let split = await sentence { [WrittenRow(transactionId: $0.id, accountId: "card-account", amount: -700, categoryIds: [ids[0], nil], filedCategoryIds: [ids[0], nil], filedAmount: -700, movedTo: [])] }
		#expect(split == "Saving records 7.00 split between \(names[0]) and Uncategorized.")
		let elsewhere = await sentence { [WrittenRow(transactionId: $0.id, accountId: "checking", amount: -650, categoryIds: [ids[1]], filedCategoryIds: [ids[1]], filedAmount: -650, movedTo: [])] }
		#expect(elsewhere == "Saving records 6.50 on Checking in \(names[1]).")
	}

	@Test func whatEachAccountPaidIsNamedApartWhenItLandsApart() {
		let said = { (card: [String?], rest: [String?]) in
			WalletFormWords.purchaseSummary([.init("5.00", on: "Corner Coffee", in: card), .init("5.60", on: "Checking", in: rest)], moved: [], month: nil)
		}
		#expect(said(["Dining Out"], ["Dining Out"]) == "Saving records 5.00 on Corner Coffee and 5.60 on Checking, both in Dining Out.")
		#expect(said([nil], [nil]) == "Saving records 5.00 on Corner Coffee and 5.60 on Checking, both Uncategorized.")
		#expect(said(["Dining Out"], ["Fun"]) == "Saving records 5.00 on Corner Coffee in Dining Out and 5.60 on Checking in Fun.")
		#expect(said([nil], ["Fun"]) == "Saving records 5.00 on Corner Coffee as Uncategorized and 5.60 on Checking in Fun.")
		#expect(said(["Dining Out", "Fun"], ["Fun"]) == "Saving records 5.00 on Corner Coffee split between Dining Out and Fun, and 5.60 on Checking in Fun.")
		#expect(WalletFormWords.countedReloadSummary("20.00", from: "Checking", envelopes: ["Transit", "Fun"], moved: [], month: nil) == "Saving counts 20.00 from Checking as spent, split between Transit and Fun.")
		#expect(WalletFormWords.countedReloadSummary("20.00", from: "Checking", envelopes: [nil], moved: [], month: nil) == "Saving records 20.00 from Checking as Uncategorized.")
	}

	/// The money is one sentence, and the budget is the next.
	@Test func whatMovesInTheBudgetIsASentenceOfItsOwn() {
		let paid = [WalletFormWords.Paid("10.60", in: ["Dining Out", "Books"])]
		let moves: [WalletFormWords.Move] = [("6.00", "Gift cards", "Dining Out"), ("4.60", "Gift cards", "Books"), ("1.00", "Fun", "Books")]
		let said = { (count: Int, month: String?) in WalletFormWords.purchaseSummary(paid, moved: Array(moves.prefix(count)), month: month) }
		let money = "Saving records 10.60 split between Dining Out and Books."
		#expect(said(0, nil) == money)
		#expect(said(1, "November") == "\(money) 6.00 of the budget for November moves from Gift cards to Dining Out.")
		#expect(said(2, nil) == "\(money) 6.00 of budget moves from Gift cards to Dining Out, and 4.60 from Gift cards to Books.")
		#expect(said(3, nil) == "\(money) 6.00 of budget moves from Gift cards to Dining Out, 4.60 from Gift cards to Books, and 1.00 from Fun to Books.")
		#expect(WalletFormWords.boughtSummary("250,000.00", from: "Checking", card: "Corner Coffee", fee: ("3.95", "Dining Out"), moved: [("250,000.00", "To Budget", "Gift cards")], month: nil)
			== "Saving moves 250,000.00 from Checking to Corner Coffee and records the 3.95 fee in Dining Out. 250,000.00 of budget moves from To Budget to Gift cards.")
		#expect(WalletFormWords.toBudgetBelowZero("−5.00", month: "November") == "That leaves To Budget at −5.00 in November.")
	}

	@Test func aRefusedAmountDropsWhatWasSaidBeforeTheCoreAnswers() async throws {
		let session = SlowCards()
		let model = await dialog(session)
		model.amount.type("1060.00")
		await model.refreshPreview()
		#expect(model.sentence?.text != nil && model.offersRest)
		session.holds = [-400]
		model.amount.type("-4.00")
		let asking = Task { await model.refreshPreview() }
		while session.held[-400] == nil { await Task.yield() }
		#expect(model.sentence == nil && !model.offersRest && !model.isAnswered, "both are gone while the core is still being asked")
		session.held[-400]?.resume()
		await asking.value
		#expect(model.isAnswered)
	}

	@Test func theLastKeyIsTheOneAnswered() async throws {
		let session = SlowCards()
		let model = await dialog(session)
		var asking: [Task<Void, Never>] = []
		for text in ["1", "12", "12.5", "12.50"] {
			model.amount.type(text)
			asking.last?.cancel()
			asking.append(Task { await model.refreshPreview() })
		}
		for task in asking { await task.value }
		#expect(session.asked.last == 1_250 && model.isAnswered && model.sentence?.text?.contains("12.50") == true)
	}
}
