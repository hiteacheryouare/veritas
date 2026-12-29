import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

private func card(
	_ id: String, _ kind: CardKind, name: String? = nil, balance: Int64? = 0, account: String? = nil, shared: Bool = false,
	expiry: String? = nil, state: CardExpiryState = .none, lastFour: String? = nil, putAway: CardPutAway? = nil,
	firstRow: String? = nil, latestRow: String? = nil, lastSpent: String? = nil, canRemove: Bool = false
) -> WalletCard {
	WalletCard(
		id: id, kind: kind, name: name ?? id, design: "tortoise", colorway: 0, hasPicture: false,
		account: balance.map { WalletCardAccount(id: "account-\(id)", name: account ?? id, balance: $0, shared: shared, firstRow: firstRow, latestRow: latestRow, lastSpent: lastSpent) },
		expiry: expiry, expiryState: state, print: CardPrint(lastFour: lastFour, nameOnCard: nil), envelopeId: nil, envelopeWorks: false,
		followsPurchases: false, putAway: putAway, offerPutAway: false, canRemove: canRemove
	)
}

struct WalletCardWordsTests {
	private func words(_ card: WalletCard, sharingWith others: [String] = []) -> WalletCardWords {
		WalletCardWords(card, sharingWith: others, format: MoneyFormat(), today: "2026-06-15")
	}

	@Test func eachKindShowsItsFigureTheWayAPersonReadsIt() {
		#expect(words(card("a", .gift, balance: 1_840)).figure == "18.40")
		let short = words(card("a", .gift, balance: -560))
		#expect(short.figure == "5.60" && short.figureWord == WalletWords.short, "a card is short, never minus")
		let owed = words(card("a", .credit, balance: -50_000))
		#expect(owed.figure == "500.00" && owed.figureWord == WalletWords.owed)
		#expect(words(card("a", .credit, balance: 0)).figureWord == WalletWords.nothingOwed)
		#expect(words(card("a", .credit, balance: 700)).figureWord == WalletWords.credit)
		let debit = words(card("a", .debit, balance: -700, account: "Everyday Checking"))
		#expect(debit.figure == MoneyFormat().amount(-700), "a debit card's figure is signed as the sidebar shows it")
		#expect(debit.figureWord?.contains("Everyday Checking") == true)
	}

	@Test func aCountedTransitCardHasNoFigureAtAll() {
		let counted = words(card("a", .transit, balance: nil))
		#expect(counted.figure == nil && counted.figureWord == nil)
		#expect(counted.caption == WalletWords.countedWhenLoaded)
	}

	@Test func aDateAboutToPassComesBeforeWhenTheCardWasLastUsed() {
		let soon = words(card("a", .gift, expiry: "2026-07", state: .soon, lastSpent: "2026-06-01"))
		#expect(soon.captionWarns && soon.caption == WalletWords.runsOut("Jul 2026"))
		let later = words(card("a", .gift, expiry: "2028-07", lastSpent: "2026-06-01"))
		#expect(!later.captionWarns && later.caption == WalletWords.lastUsed(WalletCardWords.day("2026-06-01", today: "2026-06-15")))
	}

	@Test func aPutAwayCardSaysSoBeforeAnythingAboutItsDate() {
		let away = words(card("a", .gift, expiry: "2026-05", state: .passed, putAway: CardPutAway(on: "2026-05-02", withMoney: false)))
		#expect(!away.captionWarns && away.caption == WalletWords.usedUpOn(WalletCardWords.day("2026-05-02", today: "2026-06-15")))
		let closed = CardPutAway(on: nil, withMoney: true)
		#expect(words(card("a", .gift, balance: 900, putAway: closed)).caption == WalletWords.closedWithMoney)
		#expect(words(card("a", .gift, balance: -900, putAway: closed)).caption == WalletWords.closedShort)
	}

	@Test func whatExplainsTheFigureComesBeforeADateAboutToPass() {
		let shared = words(card("a", .credit, balance: -900, account: "Household Card", shared: true, expiry: "2026-07", state: .soon), sharingWith: ["Second Card"])
		#expect(shared.caption == WalletWords.oneBalance(with: "Second Card") && !shared.captionWarns)
		#expect(words(card("a", .transit, balance: nil, expiry: "2026-07", state: .soon)).caption == WalletWords.countedWhenLoaded)
	}

	@Test func aSharedCreditCardNeverSeemsToShareWithItself() {
		let harbor = card("a", .credit, name: "Harbor Card", balance: -900, account: "Harbor Card", shared: true)
		#expect(words(harbor, sharingWith: ["Second Card"]).caption == "Shares a balance with Second Card")
		#expect(words(harbor, sharingWith: ["Harbor Card"]).caption == "Shares a balance with 1 other card")
		#expect(words(harbor, sharingWith: ["Second Card", "Harbor Card"]).caption == "Shares a balance with 2 other cards")
		let debit = words(card("b", .debit, balance: 900, account: "Checking", shared: true, lastFour: "0077"), sharingWith: ["Second Card"])
		#expect(debit.caption == WalletWords.lastFour("0077") && debit.figureWord == WalletWords.sharedInAccount("Checking"))
	}

	@Test func aDateTheFaceHasNoRoomForIsStillSpokenAndSpokenOnce() {
		let date = WalletWords.runsOut("Jul 2026")
		let shared = words(card("a", .credit, balance: -900, account: "Household Card", shared: true, expiry: "2026-07", state: .soon), sharingWith: ["Second Card"])
		#expect(shared.spoken.contains(WalletWords.oneBalance(with: "Second Card")) && shared.spoken.hasSuffix(date))
		#expect(words(card("a", .transit, balance: nil, expiry: "2026-07", state: .soon)).spoken.hasSuffix(date))
		#expect(words(card("a", .gift, expiry: "2026-07", state: .soon)).spoken.components(separatedBy: date).count == 2)
		let away = words(card("a", .gift, expiry: "2026-07", state: .soon, putAway: CardPutAway(on: "2026-05-02", withMoney: false)))
		#expect(!away.spoken.contains(date))
	}

	@Test func onlyAGiftOrTransitCardWithNoRowsAtAllIsDeletedInsteadOfPutAway() {
		#expect(card("a", .gift, canRemove: true).isDeletedWhenPutAway)
		#expect(!card("a", .gift, firstRow: nil, canRemove: false).isDeletedWhenPutAway, "its only rows can be dated later")
		#expect(!card("a", .debit, canRemove: true).isDeletedWhenPutAway)
		#expect(!card("a", .transit, balance: nil, canRemove: true).isDeletedWhenPutAway)
	}

	@Test func lastFourDigitsAreSpokenOneByOne() {
		let spoken = words(card("a", .credit, name: "Harbor Card", lastFour: "0142")).spoken
		#expect(spoken.contains("0 1 4 2") && !spoken.contains("0142"))
	}
}

/// A card's picture can be hundreds of kilobytes, so it's read again only when it may have changed.
@MainActor
struct CardPictureReadTests {
	private final class Pictures: BudgetSession, @unchecked Sendable {
		let canExport = false
		let reads = Locked(0)
		let fails = Locked(false)
		let bytes = Locked(Data([1]))
		private let card: WalletCard

		init() {
			var card = VeritasKitTests.card("g", .gift)
			card.hasPicture = true
			self.card = card
		}

		func wallet(today: String) async throws -> WalletPage { WalletPage(leftOnGiftCards: nil, onTransitCards: nil, owedOnCreditCards: nil, cards: [card]) }
		func walletPicture(_ cardID: String) async throws -> Data? {
			reads.set(reads.value + 1)
			if fails.value { throw FfiError.NotFound(entity: "card", id: "g") }
			return bytes.value
		}
		func overview() async throws -> BudgetOverview {
			BudgetOverview(name: "Household", document: URL(filePath: "/tmp/budget"), readOnly: nil, accountGroups: [])
		}
		func undo() async throws {}
		func redo() async throws {}
		func maintain() async throws {}
		func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
		func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
		func close() async {}
		func perform(_ command: Command) async throws {}
	}

	@Test func aChangeThatCantTouchAPictureReadsNone() async {
		let (shelf, session) = (CardShelf(), Pictures())
		await shelf.refresh(from: session, rereadsPictures: false)
		#expect(session.reads.value == 1, "the first reading has none to keep")
		session.bytes.set(Data([2]))
		await shelf.refresh(from: session, rereadsPictures: false)
		#expect(session.reads.value == 1 && shelf.pictures["g"]?.data == Data([1]))
		await shelf.refresh(from: session)
		#expect(session.reads.value == 2 && shelf.pictures["g"]?.data == Data([2]) && shelf.pictures["g"]?.version == 2)
	}

	@Test func aReadThatFailedIsTriedAgainByTheNextChangeWhateverItIs() async {
		let (shelf, session) = (CardShelf(), Pictures())
		await shelf.refresh(from: session)
		session.bytes.set(Data([2]))
		session.fails.set(true)
		await shelf.refresh(from: session)
		#expect(shelf.failure != nil && shelf.pictures["g"]?.data == Data([1]))
		session.fails.set(false)
		await shelf.refresh(from: session, rereadsPictures: false)
		#expect(shelf.failure == nil && shelf.pictures["g"]?.data == Data([2]))
	}

	@Test func onlyACommandThatSetsACardsLookMayChangeItsPicture() {
		let look = CardLook(design: "tortoise", colorway: 0, picture: nil)
		#expect(CardShelf.mayChangePicture(.wallet(command: .changeDesign(cardId: "g", look: look), today: "2026-06-15")))
		#expect(!CardShelf.mayChangePicture(.wallet(command: .putAway(cardId: "g"), today: "2026-06-15")))
		#expect(!CardShelf.mayChangePicture(.renameAccount(accountId: "a", name: "Everyday")))
	}
}

/// A gift card spent to 0 is offered for putting away by whichever read of the cards shows it first.
@MainActor
struct UsedUpCardTests {
	private final class Spending: BudgetSession, @unchecked Sendable {
		let canExport = false
		@Guarded var isEmpty = false
		@Guarded var fails = false
		/// One per read still to come, in order. A read past the last isn't held.
		@Guarded var holds: [HoldGate] = []
		@Guarded var reads = 0

		func wallet(today: String) async throws -> WalletPage {
			var card = VeritasKitTests.card("g", .gift, balance: isEmpty ? 0 : 500)
			card.offerPutAway = isEmpty
			let fails = fails
			reads += 1
			if !holds.isEmpty { await holds.removeFirst().pass() }
			if fails { throw FfiError.Io(message: "The disk is full.") }
			return WalletPage(leftOnGiftCards: nil, onTransitCards: nil, owedOnCreditCards: nil, cards: [card])
		}
		func perform(_ command: Command) async throws { isEmpty = true }
		func overview() async throws -> BudgetOverview {
			BudgetOverview(name: "Household", document: URL(filePath: "/tmp/budget"), readOnly: nil, accountGroups: [])
		}
		func undo() async throws { isEmpty = false }
		func redo() async throws { isEmpty = true }
		func maintain() async throws {}
		func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
		func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
		func close() async {}
	}

	private final class Library: BudgetLibrary, @unchecked Sendable {
		let session: Spending
		init(session: Spending) { self.session = session }
		func newBudgetDirectory() -> URL { URL(filePath: "/tmp/budgets/new") }
		func open(document: URL) async throws -> any BudgetSession { session }
		func importActualZip(_ zip: URL, saveAs document: URL) async throws -> any BudgetSession { session }
		func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession { session }
		func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
		func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
	}

	private static let spend = Command.wallet(command: .updateBalance(cardId: "g", rowId: "row", says: 0, seen: 500, categoryId: nil), today: "2026-06-15")

	private func opened(_ session: Spending) async throws -> WorkspaceModel {
		let workspace = WorkspaceModel(library: Library(session: session), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		try #require(workspace.cards.cards.map(\.id) == ["g"] && workspace.cards.justUsedUp.isEmpty)
		return workspace
	}

	@Test func aReadThatOvertakesTheCommandsOwnStillSaysSo() async throws {
		let session = Spending()
		let workspace = try await opened(session)
		let (own, tryAgain) = (HoldGate(), HoldGate())
		own.close()
		tryAgain.close()
		session.holds = [own, tryAgain]
		let before = session.reads
		let spent = Task { await workspace.perform(Self.spend) }
		await eventually { session.reads == before + 1 }
		let reread = Task { await workspace.refreshCards() }
		await eventually { session.reads == before + 2 }
		own.open()
		#expect(await spent.value)
		#expect(workspace.cards.justUsedUp.isEmpty, "nothing has read the empty card yet")
		tryAgain.open()
		await reread.value
		#expect(workspace.cards.justUsedUp == ["g"])
	}

	@Test func aReadThatFailedLeavesItForTheNext() async throws {
		let session = Spending()
		let workspace = try await opened(session)
		session.fails = true
		#expect(await workspace.perform(Self.spend))
		#expect(workspace.cards.failure != nil && workspace.cards.justUsedUp.isEmpty)
		session.fails = false
		await workspace.refreshCards()
		#expect(workspace.cards.justUsedUp == ["g"])
	}

	@Test func aReadFromBeforeTheSpendSettlesNothing() async {
		let (shelf, session) = (CardShelf(), Spending())
		for spendsAlready in [false, true] {
			session.isEmpty = false
			await shelf.refresh(from: session)
			if spendsAlready { shelf.spent(from: ["g"]) }
			let gate = HoldGate()
			gate.close()
			session.holds = [gate]
			let before = session.reads
			let early = Task { await shelf.refresh(from: session) }
			await eventually { session.reads == before + 1 }
			session.isEmpty = true
			shelf.spent(from: ["g"])
			gate.open()
			await early.value
			#expect(shelf.justUsedUp.isEmpty, "that read still had money on the card")
			await shelf.refresh(from: session)
			#expect(shelf.justUsedUp == ["g"])
		}
	}

	@Test func aSpendThatLeftMoneyIsForgottenOnceItsRead() async {
		let (shelf, session) = (CardShelf(), Spending())
		shelf.spent(from: ["g"])
		await shelf.refresh(from: session)
		session.isEmpty = true
		await shelf.refresh(from: session)
		#expect(shelf.justUsedUp.isEmpty, "an import emptied it later")
		shelf.spent(from: ["g"])
		shelf.clear()
		await shelf.refresh(from: session)
		#expect(shelf.justUsedUp.isEmpty, "another budget's cards aren't these")
	}
}

/// The Wallet's page over cards it was handed, with no budget behind them.
@MainActor
struct WalletModelTests {
	private final class Cards: BudgetSession, @unchecked Sendable {
		let canExport = false
		let page: WalletPage
		init(_ cards: [WalletCard]) {
			page = WalletPage(leftOnGiftCards: 1_840, onTransitCards: nil, owedOnCreditCards: nil, cards: cards)
		}

		func wallet(today: String) async throws -> WalletPage { page }
		func overview() async throws -> BudgetOverview {
			BudgetOverview(name: "Household", document: URL(filePath: "/tmp/budget"), readOnly: nil, accountGroups: [])
		}
		func undo() async throws {}
		func redo() async throws {}
		func maintain() async throws {}
		func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
		func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
		func close() async {}
		func perform(_ command: Command) async throws {}
	}

	private func model(_ cards: [WalletCard]) async -> WalletModel {
		let library = CoreBudgetLibrary(workingCopies: URL.temporaryDirectory.appending(path: "veritas-wallet-unused"), device: "Test Mac")
		let workspace = WorkspaceModel(library: library, format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.cards.refresh(from: Cards(cards))
		return WalletModel(workspace: workspace)
	}

	private let away = CardPutAway(on: "2026-05-02", withMoney: false)

	@Test func theGridFitsTheColumnsTheDesignMeasured() {
		for (width, columns) in [(1140.0, 4), (980, 3), (700, 2), (626, 2), (200, 1), (0, 1)] {
			#expect(WalletModel.columns(in: width, minimum: 240, spacing: 16) == columns, "\(width)")
		}
	}

	@Test func kindsComeInThePagesOrderAndUsedUpCardsStandApart() async {
		let wallet = await model([card("t", .transit), card("d", .debit), card("g", .gift), card("old", .gift, putAway: away), card("c", .credit)])
		#expect(wallet.sections.map(\.kind) == [.gift, .credit, .debit, .transit])
		#expect(wallet.usedUp.map(\.id) == ["old"])
		#expect(wallet.explainsSetAsides)
		#expect(await !model([card("c", .credit), card("old", .gift, putAway: away)]).explainsSetAsides)
		#expect(wallet.figures.map(\.amount) == [1_840], "only a figure with a card behind it")
	}

	@Test func arrowsGoByPositionAcrossSectionsAndIntoAnOpenLane() async {
		let wallet = await model((1...5).map { card("g\($0)", .gift) } + [card("c1", .credit), card("old", .gift, putAway: away)])
		func after(_ moves: WalletModel.Move..., from start: String? = nil) -> String? {
			if let start { wallet.selection = start }
			for move in moves { wallet.moveSelection(move, columns: 3) }
			return wallet.selection
		}
		#expect(after(.right) == "g1", "the first press lands on the first card")
		#expect(after(.down, from: "g2") == "g5")
		#expect(after(.down, from: "g3") == "g5", "a shorter row takes its last card")
		#expect(after(.down, from: "g5") == "c1")
		#expect(after(.right, from: "g5") == "c1")
		#expect(after(.down, from: "c1") == "c1", "a closed lane isn't reached")
		wallet.showsUsedUp = true
		#expect(after(.down, from: "c1") == "old")
		#expect(after(.up, .up, .up, from: "old") == "g1")
	}

	@Test func aCardMovesOnlyWithinItsKind() async {
		let gifts = [card("g1", .gift), card("g2", .gift)]
		let wallet = await model(gifts + [card("c1", .credit), card("old", .gift, putAway: away)])
		#expect(!wallet.canMove(gifts[0], by: -1) && wallet.canMove(gifts[0], by: 1))
		#expect(wallet.canMove(gifts[1], by: -1) && !wallet.canMove(gifts[1], by: 1))
		#expect(await !wallet.drop("g1", on: card("c1", .credit)))
		#expect(await !wallet.drop("g1", on: gifts[0]))
	}
}
