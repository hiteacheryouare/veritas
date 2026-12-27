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
		let model = CardMoneyModel(workspace: budget.workspace, card: card, action: action, pause: .zero)
		await model.load()
		return model
	}

	private func balance(_ card: WalletCard, in budget: RealBudget) -> Int64? { budget.workspace.cards.card(card.id)?.account?.balance }
	private func steps(_ budget: RealBudget) -> Int { budget.workspace.stepCount }

	private func budget(of envelope: String, in budget: RealBudget) async throws -> Int64 {
		try #require(await budget.workspace.budgetMonth(AllFeatures.november)).row(envelope).budgeted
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
				"6.10", envelope: "Dining Out", moved: [("6.10", model.envelopeName(own), "Dining Out")], month: nil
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
			#expect(model.sentence?.text == WalletFormWords.purchaseSummary("6.10", envelope: nil, moved: [], month: nil))

			let set = try await gift(2_450, named: "Harbor Books", on: "2026-10-05", in: budget)
			let earlier = await dialog(.spend, set, in: budget)
			earlier.amount.type("6.10")
			earlier.categoryID = AllFeatures.diningOut
			earlier.date = try #require(CivilDate.date("2026-10-20"))
			await earlier.refreshPreview()
			let own = earlier.envelopeName(try #require(set.envelopeId))
			#expect(earlier.sentence?.text == WalletFormWords.purchaseSummary("6.10", envelope: "Dining Out", moved: [("6.10", own, "Dining Out")], month: "October"))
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
			#expect(model.shortText == WalletFormWords.short("5.60") && model.offersRest && model.restAccountID == nil)
			#expect(!model.payingAccounts.contains { $0.id == card.account?.id }, "the card can't pay its own rest")
			model.restAccountID = AllFeatures.checking
			await model.refreshPreview()
			let checking = try #require(model.payingAccounts.first { $0.id == AllFeatures.checking })
			let own = model.envelopeName(try #require(card.envelopeId))
			#expect(model.sentence?.text == WalletFormWords.splitPurchaseSummary(
				onCard: "5.00", card: "Corner Coffee", rest: "5.60", account: checking.name, envelope: "Dining Out", moved: [("5.00", own, "Dining Out")], month: nil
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
			#expect(empty.sentence?.text == WalletFormWords.purchaseSummary("10.60", envelope: nil, moved: [], month: nil))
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
			let expected = budget.workspace.format.amount(left >= 0 ? 100 : 100 - left)
			#expect(model.sentence?.warning == WalletFormWords.toBudgetBelowZero(expected, month: nil))
			#expect(model.sentence?.refusal == nil && model.canSave, "it can still be saved")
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
			#expect(model.sentence == CardSentence(text: WalletFormWords.countedReloadSummary("20.00", from: checking.name, envelope: "Dining Out")))
			try #require(await model.save(), "\(model.problem ?? "")")
			let paid = try await #require(budget.workspace.report { try await $0.accounts() }).accounts.first { $0.id == AllFeatures.checking }?.total
			#expect(paid == checking.total - 2_000)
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
			#expect(ride.sentence?.text == WalletFormWords.purchaseSummary("2.75", envelope: "Dining Out", moved: [], month: nil))
			try #require(await ride.save(), "\(ride.problem ?? "")")
			#expect(balance(card, in: budget) == 1_725)
			#expect(await dialog(.load, card, in: budget).source.kind == .bought)
		}
	}

	@Test func updateBalanceOpensOnWhatVeritasHasAndRecordsTheDifference() async throws {
		try await with { budget in
			let card = try await gift(2_450, in: budget)
			let own = try #require(card.envelopeId)
			let model = await dialog(.updateBalance, card, in: budget)
			#expect(model.amount.text == "24.50" && !model.canSave && !model.asksEnvelope)
			#expect(model.sentence == CardSentence(text: WalletFormWords.balanceMatches))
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
			let model = await dialog(.spend, try await gift(500, in: budget), in: budget)
			let steps = steps(budget)
			#expect(await !model.save())
			#expect(model.problem == WalletFormWords.amountNeeded && self.steps(budget) == steps)
			model.amount.type("oops")
			#expect(await !model.save())
			#expect(model.amount.problem != nil)
			model.amount.type("-4")
			await model.refreshPreview()
			#expect(model.sentence?.refusal == WalletFormWords.amountNeeded)
		}
	}

	@Test func aKnownPayeeBringsItsEnvelopeButNeverReplacesOneThatWasPicked() async throws {
		try await with { budget in
			let card = try await gift(5_000, in: budget)
			let first = await dialog(.spend, card, in: budget)
			first.payee.type("Night Market")
			first.amount.type("4")
			first.categoryID = AllFeatures.diningOut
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

		func cardPreview(_ command: WalletCommand, today: String) async throws -> CardPreview {
			guard case .recordPurchase(_, let purchase) = command else { throw CancellationError() }
			asked.append(purchase.amount)
			if holds.contains(purchase.amount) { await withCheckedContinuation { held[purchase.amount] = $0 } }
			return CardPreview(effects: CardEffects(setAsides: [], broughtBack: [], removedFaces: []), filed: [], month: Month(date: today)!, toBudget: 0, toBudgetShort: nil)
		}
		func wallet(today: String) async throws -> WalletPage { WalletPage(leftOnGiftCards: nil, onTransitCards: nil, owedOnCreditCards: nil, cards: [Self.card]) }
		func accounts() async throws -> AccountList { AccountList(accounts: [], groups: []) }
		func payees() async throws -> [PayeeDetail] { [] }
		func budgetMonth(_ month: Month, today: String) async throws -> BudgetMonth { TransferFakeSession().month }
		func overview() async throws -> BudgetOverview {
			BudgetOverview(name: "Household", document: URL(filePath: "/tmp/budget"), readOnly: nil, accountGroups: [])
		}
		func undo() async throws {}
		func redo() async throws {}
		func maintain() async throws {}
		func exportActualZip(to destination: URL) async throws -> [AuditFinding] { [] }
		func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
		func close() async {}
		func perform(_ command: Command) async throws {}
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

	private func dialog(_ session: SlowCards, pause: Duration = .zero) async -> CardMoneyModel {
		let workspace = WorkspaceModel(library: Library(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		let model = CardMoneyModel(workspace: workspace, card: SlowCards.card, action: .spend, reader: FakeAmounts.reader, pause: pause)
		await model.load()
		return model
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

	@Test func theCoreIsAskedOnceTheTypingStops() async throws {
		let session = SlowCards()
		let model = await dialog(session, pause: .milliseconds(200))
		var asking: [Task<Void, Never>] = []
		for text in ["1", "12", "12.5", "12.50"] {
			model.amount.type(text)
			asking.last?.cancel()
			asking.append(Task { await model.refreshPreview() })
			try await Task.sleep(for: .milliseconds(5))
		}
		for task in asking { await task.value }
		#expect(session.asked == [1_250])
	}
}
