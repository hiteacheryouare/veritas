import AppKit
import Testing
import VeritasCore
@testable import VeritasKit

/// The Wallet over the real core on fixtures/synthetic/all-features.
@MainActor
struct RealCoreWalletTests {
	private static let today = "2026-11-15"

	private func with(_ body: (RealBudget, WalletModel) async throws -> Void) async throws {
		try await AppClock.$override.withValue(AppClock(day: Self.today)) {
			try await RealBudget.with { budget in try await body(budget, WalletModel(workspace: budget.workspace)) }
		}
	}

	private func addCreditCard(to budget: RealBudget) async throws -> WalletCard {
		let account = NewAccount(name: "Harbor Visa", kind: .creditCard, startingBalance: 69_653, loan: nil)
		try #require(await budget.workspace.perform(.createAccount(account: account)), "\(String(describing: budget.workspace.alert))")
		return try #require(budget.workspace.cards.cards.first { $0.kind == .credit })
	}

	private func jpeg(width: Int, height: Int) throws -> Data {
		let bitmap = try #require(NSBitmapImageRep(data: try png(width: width, height: height)))
		return try #require(bitmap.representation(using: .jpeg, properties: [:]))
	}

	private func addGiftCard(_ name: String, holding amount: Int64?, to budget: RealBudget, picture: Data? = nil) async throws -> String {
		let id = UUID().uuidString.lowercased()
		let load = amount.map { CardLoad(amount: $0, date: "2026-11-02", source: .alreadyHad, payee: nil, notes: nil) }
		let added = await budget.workspace.perform(.wallet(command: .addCard(
			cardId: id, look: CardLook(design: "coffee", colorway: 1, picture: picture), expiry: nil,
			card: .storedValue(kind: .gift, name: name, load: load, envelope: .giftCards, followsPurchases: true)
		), today: Self.today))
		try #require(added, "\(String(describing: budget.workspace.alert))")
		return id
	}

	private func buy(_ amount: Int64, on card: String, in budget: RealBudget) async throws -> String {
		let id = UUID().uuidString.lowercased()
		let bought = await budget.workspace.perform(.wallet(command: .recordPurchase(cardId: card, purchase: CardPurchase(
			id: id, amount: amount, date: "2026-11-10", payee: .named(name: "Corner Coffee"), categoryId: AllFeatures.diningOut, notes: nil, rest: nil
		)), today: Self.today))
		try #require(bought, "\(String(describing: budget.workspace.alert))")
		return id
	}

	@Test func aPurchaseShowsOnTheFaceThePageAndUnderItsRow() async throws {
		try await with { budget, wallet in
			let id = try await addGiftCard("Corner Coffee", holding: 2_450, to: budget)
			let bought = try await buy(610, on: id, in: budget)

			let card = try #require(budget.workspace.cards.card(id))
			#expect(wallet.words(card).figure == "18.40")
			#expect(wallet.figures.first { $0.id == "wallet.left" }?.amount == 1_840)

			let account = try #require(card.account?.id)
			#expect(wallet.destination(of: card) == .account(id: account))
			let page = CardModel(workspace: budget.workspace, accountID: account)
			await page.load()
			#expect(page.figure?.text == "18.40" && page.subtitle == "18.40 \(WalletWords.left)" && page.notice == nil)
			#expect(page.envelopeLine?.envelope?.id == card.envelopeId)
			let row = try await #require(budget.workspace.report { try await $0.registerRow(bought) })
			let line = try #require(page.setAside(row))
			#expect(line.contains("6.10") && line.contains("Dining Out"), "\(line)")
		}
	}

	@Test func eachLineOfASplitPurchaseSaysWhatItMoved() async throws {
		try await with { budget, _ in
			let id = try await addGiftCard("Harbor Market", holding: 5_000, to: budget)
			let account = try #require(budget.workspace.cards.card(id)?.account?.id)
			let split = UUID().uuidString.lowercased()
			let lines = [(AllFeatures.diningOut, Int64(-3_000)), (AllFeatures.groceries, -2_000)].map {
				SplitLineDraft(id: UUID().uuidString.lowercased(), amount: $0.1, payeeId: nil, payeeName: nil, categoryId: $0.0, notes: nil)
			}
			let draft = TransactionDraft(
				id: split, accountId: account, date: "2026-11-10", amount: -5_000, payeeId: nil, payeeName: "Harbor Market",
				categoryId: nil, notes: nil, cleared: false, splits: lines
			)
			try #require(await budget.workspace.perform(.addTransaction(transaction: draft)), "\(String(describing: budget.workspace.alert))")
			let page = CardModel(workspace: budget.workspace, accountID: account)
			let row = try await #require(budget.workspace.report { try await $0.registerRow(split) })
			#expect(page.setAside(row) == nil, "no line before the envelopes' names are known")
			await page.load()
			let line = try #require(page.setAside(row))
			#expect(line.contains("30.00") && line.contains("Dining Out") && line.contains("20.00") && line.contains("Groceries"), "\(line)")
		}
	}

	@Test func aCardOverspentIsShortEverywhereItsFigureShows() async throws {
		try await with { budget, _ in
			let id = try await addGiftCard("Corner Coffee", holding: 500, to: budget)
			_ = try await buy(700, on: id, in: budget)
			let page = CardModel(workspace: budget.workspace, accountID: try #require(budget.workspace.cards.card(id)?.account?.id))
			#expect(page.figure?.label == WalletWords.shortOnThisCard)
			#expect(page.subtitle == "2.00 \(WalletWords.short)")
		}
	}

	@Test func detailsSayWhatIsKnownAboutACardWithNoPageOfItsOwn() async throws {
		try await with { budget, wallet in
			let look = CardLook(design: "harbor", colorway: 0, picture: nil)
			let add = { (id: String, expiry: String?, card: NewCard) in
				try #require(await budget.workspace.perform(.wallet(command: .addCard(cardId: id, look: look, expiry: expiry, card: card), today: Self.today)), "\(String(describing: budget.workspace.alert))")
				return try #require(budget.workspace.cards.card(id))
			}
			let ferry = try await add("ferry", "2026-12", .counted(name: "Ferry Pass", envelope: .existing(categoryId: AllFeatures.diningOut)))
			let details = CardDetailsModel(workspace: budget.workspace, card: ferry)
			#expect(wallet.destination(of: ferry) == nil)
			await details.load()
			#expect(details.rows == [
				.init(id: "envelope", label: WalletFormWords.reloadEnvelope, value: "Dining Out", opens: .envelope(AllFeatures.diningOut)),
				.init(id: "expires", label: WalletWords.expires, value: "Dec 2026", warns: true)
			])

			let debit = try await add("debit", nil, .face(kind: .debit, name: "Everyday Debit", accountId: AllFeatures.checking, print: CardPrint(lastFour: "0077", nameOnCard: "A. Reader")))
			let account = try #require(debit.account)
			#expect(CardDetailsModel(workspace: budget.workspace, card: debit).rows == [
				.init(id: "lastFour", label: WalletFormWords.lastFourDigits, value: "•••• 0077", spoken: "ending in 0 0 7 7"),
				.init(id: "nameOnCard", label: WalletFormWords.nameOnCard, value: "A. Reader"),
				.init(id: "account", label: WalletFormWords.account, value: account.name, opens: .account(account.id))
			])
			#expect(budget.workspace.cards.paymentCards(forAccount: AllFeatures.checking).map(\.id) == ["debit"])
			let gift = try await addGiftCard("Corner Coffee", holding: 500, to: budget)
			let held = try #require(budget.workspace.cards.card(gift)?.account?.id)
			#expect(budget.workspace.cards.paymentCards(forAccount: held).isEmpty, "a gift card has a page of its own")
		}
	}

	/// A credit card's balance has to rise toward 0. Every other card's money leaves it.
	@Test func movingMoneyPaysACreditCardAndLeavesEveryOtherKind() async throws {
		try await with { budget, wallet in
			let workspace = budget.workspace
			_ = try await addGiftCard("Corner Coffee", holding: 5_000, to: budget)
			let load = CardLoad(amount: 5_000, date: "2026-11-02", source: .alreadyHad, payee: nil, notes: nil)
			let others: [NewCard] = [
				.storedValue(kind: .transit, name: "Metro Card", load: load, envelope: .none, followsPurchases: false),
				.counted(name: "Ferry Pass", envelope: .existing(categoryId: AllFeatures.diningOut)),
				.face(kind: .debit, name: "Everyday Debit", accountId: AllFeatures.checking, print: CardPrint(lastFour: nil, nameOnCard: nil))
			]
			for card in others {
				let look = CardLook(design: "harbor", colorway: 0, picture: nil)
				try #require(await workspace.perform(.wallet(command: .addCard(cardId: UUID().uuidString.lowercased(), look: look, expiry: nil, card: card), today: Self.today)))
			}
			_ = try await addCreditCard(to: budget)
			for kind in WalletModel.sectionOrder {
				let card = try #require(workspace.cards.cards.first { $0.kind == kind && $0.account != nil }, "\(kind)")
				let before = try #require(card.account?.balance)
				let move = try #require(wallet.moveMoney(card))
				if kind == .credit {
					#expect(move.toID == card.account?.id && workspace.cards.card(forAccount: move.fromID) == nil, "a gift card doesn't pay it")
				} else {
					#expect(move.fromID == card.account?.id)
					move.toID = RealCoreAccountsTests.savings
				}
				await move.load()
				move.typeAmount("12.34")
				await move.refreshPreview()
				#expect(await move.save(), "\(kind): \(String(describing: move.problem)) \(String(describing: workspace.alert))")
				let after = try #require(workspace.cards.card(card.id)?.account?.balance)
				#expect(after - before == (kind == .credit ? 1_234 : -1_234), "\(kind)")
			}
			let counted = try #require(workspace.cards.cards.first { $0.name == "Ferry Pass" })
			#expect(wallet.moveMoney(counted) == nil, "it has no account to move money from")
		}
	}

	@Test func aCardPaymentNeverStartsFromAClosedAccount() async throws {
		try await with { budget, wallet in
			let credit = try await addCreditCard(to: budget)
			let first = try #require(wallet.moveMoney(credit)?.fromID)
			let other = try #require([RealCoreAccountsTests.checking, RealCoreAccountsTests.savings].first { $0 != first })
			try #require(await budget.workspace.perform(.closeAccount(accountId: first, transferToAccountId: other, categoryId: nil)), "\(String(describing: budget.workspace.alert))")
			let next = try #require(wallet.moveMoney(credit)?.fromID)
			#expect(next != first && next != credit.account?.id)
		}
	}

	@Test func aCardsEnvelopeOpensSelectedInTheBudgetEvenInAFoldedGroup() async throws {
		try await with { budget, _ in
			let workspace = budget.workspace
			let id = try await addGiftCard("Corner Coffee", holding: 500, to: budget)
			let envelope = try #require(workspace.cards.card(id)?.envelopeId)
			let folded = await budget.screen(Month(year: 2026, month: 11))
			await folded.setAllGroupsCollapsed(true)

			workspace.openEnvelope(envelope)
			#expect(workspace.destination == .screen(.budget))
			let screen = await budget.screen(Month(year: 2026, month: 11))
			#expect(screen.selection == envelope && screen.revealedEnvelope == envelope && screen.envelopeIDs.contains(envelope))
			#expect(await budget.screen(Month(year: 2026, month: 11)).selection == nil, "once")
		}
	}

	@Test func draggingACardIsOneUndoStepAndTheOrderIsKept() async throws {
		try await with { budget, wallet in
			var ids: [String] = []
			for name in ["Corner Coffee", "Harbor Books", "Night Market"] { ids.append(try await addGiftCard(name, holding: 1_000, to: budget)) }
			@MainActor func order() -> [String] { wallet.sections.first { $0.kind == .gift }?.cards.map(\.id).filter(ids.contains) ?? [] }
			#expect(order() == ids)
			let steps = budget.workspace.stepCount

			let last = try #require(budget.workspace.cards.card(ids[2]))
			#expect(await wallet.drop(ids[0], on: last))
			#expect(order() == [ids[1], ids[2], ids[0]] && budget.workspace.stepCount == steps + 1)
			#expect(await wallet.drop(ids[0], on: try #require(budget.workspace.cards.card(ids[1]))))
			#expect(order() == ids, "dropped on the first card, it takes its place")

			await wallet.move(try #require(budget.workspace.cards.card(ids[0])), by: 1)
			#expect(order() == [ids[1], ids[0], ids[2]])
			await budget.workspace.undo()
			#expect(order() == ids)
		}
	}

	@Test func aCardSpentToZeroGoesToUsedUpAndComesBack() async throws {
		try await with { budget, wallet in
			let id = try await addGiftCard("Corner Coffee", holding: 500, to: budget)
			#expect(await !wallet.putAway(try #require(budget.workspace.cards.card(id))), "it still holds money")
			_ = try await buy(500, on: id, in: budget)
			#expect(await wallet.putAway(try #require(budget.workspace.cards.card(id))))
			#expect(wallet.usedUp.map(\.id).contains(id))
			let away = try #require(budget.workspace.cards.card(id))
			#expect(budget.workspace.cards.card(forAccount: try #require(away.account?.id))?.id == id, "its page still opens")
			let page = Destination.account(id: try #require(away.account?.id))
			budget.workspace.go(to: page)
			await budget.workspace.refresh()
			#expect(budget.workspace.destination == page, "a put-away card isn't in the sidebar, and its page stays open")
			#expect(await wallet.bringBack(away))
			#expect(!wallet.usedUp.map(\.id).contains(id))
		}
	}

	@Test func aPictureIsReadOnceAndAgainOnlyWhenItChanges() async throws {
		try await with { budget, _ in
			let id = try await addGiftCard("Corner Coffee", holding: 500, to: budget, picture: try jpeg(width: 64, height: 40))
			let first = try #require(budget.workspace.cards.pictures[id])
			_ = try await buy(100, on: id, in: budget)
			#expect(budget.workspace.cards.pictures[id] == first)
			let look = CardLook(design: "coffee", colorway: 1, picture: try jpeg(width: 80, height: 50))
			#expect(await budget.workspace.perform(.wallet(command: .changeDesign(cardId: id, look: look), today: Self.today)))
			let next = try #require(budget.workspace.cards.pictures[id])
			#expect(next != first && next.version > first.version)
		}
	}

	@Test func closingTheBudgetForgetsItsCards() async throws {
		try await with { budget, _ in
			_ = try await addGiftCard("Corner Coffee", holding: 500, to: budget)
			#expect(!budget.workspace.cards.cards.isEmpty)
			await budget.workspace.closeBudget()
			#expect(budget.workspace.cards.page == nil && budget.workspace.cards.pictures.isEmpty)
		}
	}

	@Test func theCommandPaletteFindsACardByNameAndByItsKind() async throws {
		try await with { budget, _ in
			let id = try await addGiftCard("Corner Coffee", holding: 500, to: budget)
			let index = PaletteIndex(accounts: budget.workspace.overview?.accounts ?? [], cards: budget.workspace.cards.cards, format: MoneyFormat())
			let account = try #require(budget.workspace.cards.card(id)?.account?.id)
			#expect(index.results(for: "corner").map(\.target) == [.go(.account(id: account)), .cardAction(id: id, .spend)], "a card named as its account is listed once, with what it does most under it")
			#expect(index.results(for: "corner").first?.isCard == true && index.items.filter(\.isCard).count == 1)
			#expect(index.results(for: "record a").map(\.detail) == ["Corner Coffee"])
			let readOnly = PaletteIndex(accounts: budget.workspace.overview?.accounts ?? [], cards: budget.workspace.cards.cards, format: MoneyFormat(), canEdit: false)
			#expect(readOnly.results(for: "corner").map(\.target) == [.go(.account(id: account))])
			#expect(index.results(for: "gift").contains { $0.target == .go(.account(id: account)) })

			let action = try #require(index.results(for: "record a").first)
			budget.workspace.activate(action)
			#expect(budget.workspace.destination == .account(id: account))
			#expect(budget.workspace.cardRequest == .money(cardID: id, .spend))
		}
	}

	/// Dragging a card's row in the sidebar moves the card, so the sidebar and the Wallet agree.
	@Test func theSidebarListsCardsInTheWalletsOrder() async throws {
		try await with { budget, wallet in
			let coffee = try await addGiftCard("Corner Coffee", holding: 500, to: budget)
			let books = try await addGiftCard("Harbor Books", holding: 700, to: budget)
			let ride = NewCard.storedValue(kind: .transit, name: "Metro Card", load: nil, envelope: .none, followsPurchases: true)
			try #require(await budget.workspace.perform(.wallet(command: .addCard(cardId: "metro", look: CardLook(design: "crossing", colorway: 0, picture: nil), expiry: nil, card: ride), today: Self.today)))
			let account = { (id: String) in try #require(budget.workspace.cards.card(id)?.account?.id) }
			let listed = { budget.workspace.overview?.accountGroups.first { $0.name == "Gift & transit cards" }?.accounts.map(\.name) }
			#expect(listed() == ["Corner Coffee", "Harbor Books", "Metro Card"])

			await wallet.place(account: try account(books), before: try account(coffee))
			#expect(listed() == ["Harbor Books", "Corner Coffee", "Metro Card"])
			#expect(wallet.sections.first?.cards.map(\.name) == ["Harbor Books", "Corner Coffee"])
			await wallet.place(account: try account(books), before: nil)
			#expect(listed() == ["Corner Coffee", "Harbor Books", "Metro Card"], "past the transit card is the end of the gift cards")
			await wallet.place(account: try account("metro"), before: try account(coffee))
			#expect(listed() == ["Corner Coffee", "Harbor Books", "Metro Card"], "gift cards stay first")
		}
	}

	@Test func aRefundOnAPutAwayCardSaysItBroughtTheCardBack() async throws {
		try await with { budget, wallet in
			let id = try await addGiftCard("Corner Coffee", holding: 610, to: budget)
			_ = try await buy(610, on: id, in: budget)
			#expect(budget.workspace.cardNews == nil)
			try #require(await wallet.putAway(try #require(budget.workspace.cards.card(id))))
			#expect(budget.workspace.cardNews == nil)
			let account = try #require(budget.workspace.cards.card(id)?.account?.id)
			#expect(budget.workspace.paletteIndex.results(for: "record a").isEmpty, "a put-away card has nothing to record")

			let refund = TransactionDraft(
				id: UUID().uuidString.lowercased(), accountId: account, date: "2026-11-12", amount: 610, payeeId: nil, payeeName: "Corner Coffee",
				categoryId: AllFeatures.diningOut, notes: nil, cleared: false, splits: []
			)
			try #require(await budget.workspace.perform(.addTransaction(transaction: refund)), "\(String(describing: budget.workspace.alert))")
			#expect(budget.workspace.cards.card(id)?.putAway == nil)
			#expect(budget.workspace.cardNews == CardNews(step: budget.workspace.stepCount, kind: .broughtBack, message: "Brought back Corner Coffee"))
			let deleted = AccountWords.deleted(1, with: .split(accountName: "Checking"))
			#expect(budget.workspace.message(for: deleted) == "\(deleted.message). Brought back Corner Coffee", "a delete that says more keeps its own words first")
		}
	}

	@Test func anAccountMovedOffBudgetSaysItsCardLeftAndUndoBringsItBack() async throws {
		try await with { budget, _ in
			let visa = try await addCreditCard(to: budget)
			let account = try #require(visa.account?.id)
			let look = CardLook(design: "harbor", colorway: 0, picture: nil)
			let face = NewCard.face(kind: .credit, name: "Night Visa", accountId: account, print: CardPrint(lastFour: nil, nameOnCard: nil))
			try #require(await budget.workspace.perform(.wallet(command: .addCard(cardId: "night", look: look, expiry: nil, card: face), today: Self.today)), "\(String(describing: budget.workspace.alert))")

			try #require(await budget.workspace.perform(.setAccountOffBudget(accountId: account, offBudget: true)))
			#expect(budget.workspace.cards.card("night") == nil)
			let news = try #require(budget.workspace.cardNews)
			#expect(news.step == budget.workspace.stepCount && news.message.hasPrefix("Removed ") && news.message.hasSuffix(" from the Wallet"), "\(news.message)")

			await budget.workspace.undo()
			#expect(budget.workspace.cards.card("night") != nil)
			#expect(budget.workspace.cardNews?.step != budget.workspace.stepCount)

			let step = budget.workspace.stepCount
			await budget.workspace.dismissOldScaleNotice()
			try #require(budget.workspace.stepCount > step, "\(String(describing: budget.workspace.alert))")
			#expect(budget.workspace.cardNews == news, "a write outside undo never repeats what an older change did")
		}
	}
}
