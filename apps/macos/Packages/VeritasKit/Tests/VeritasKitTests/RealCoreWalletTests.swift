import Foundation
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
			#expect(page.figure?.text == "18.40" && page.notice == nil)
			#expect(page.envelopeLine?.envelope?.id == card.envelopeId)
			let row = try await #require(budget.workspace.report { try await $0.registerRow(bought) })
			let line = try #require(page.setAside(row))
			#expect(line.contains("6.10") && line.contains("Dining Out"), "\(line)")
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
			#expect(await wallet.bringBack(away))
			#expect(!wallet.usedUp.map(\.id).contains(id))
		}
	}

	@Test func aPictureIsReadOnceAndAgainOnlyWhenItChanges() async throws {
		try await with { budget, _ in
			let id = try await addGiftCard("Corner Coffee", holding: 500, to: budget, picture: try png(width: 64, height: 40))
			let first = try #require(budget.workspace.cards.pictures[id])
			_ = try await buy(100, on: id, in: budget)
			#expect(budget.workspace.cards.pictures[id] == first)
			let look = CardLook(design: "coffee", colorway: 1, picture: try png(width: 80, height: 50))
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
			#expect(index.results(for: "corner").map(\.target) == [.go(.account(id: account))], "a card named as its account is listed once")
			#expect(index.results(for: "gift").contains { $0.target == .go(.account(id: account)) })
		}
	}
}
