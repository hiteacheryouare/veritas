import SwiftUI
import Testing
import VeritasCore
@testable import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The card that moves between the Wallet's grid and its own page (design/motion.md, Wallet).
@MainActor
@Suite(.serialized)
struct CardFlightTests {
	private static let slot = CGRect(x: 24, y: 200, width: 273, height: 172)
	private static let header = CGRect(x: 24, y: 80, width: 360, height: 227)
	private static let diningOut = "fffcd498-80e7-4984-b378-87cee6b5625c"

	private func with(_ body: (WorkspaceModel, WalletCard, String) async throws -> Void) async throws {
		let scratch = URL.temporaryDirectory.appending(path: "veritas-card-flight-\(UUID().uuidString)", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: scratch) }
		let (library, panels) = RealBudgets.library(in: scratch)
		let workspace = WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), panels: panels, preferences: InMemoryDefaults())
		do {
			await workspace.importActualZip(RealBudgets.fixture("all-features"))
			try #require(workspace.phase == .open)
			let load = CardLoad(amount: 1_840, date: WorkspaceModel.today(), source: .alreadyHad, payee: nil, notes: nil)
			let gift = NewCard.storedValue(kind: .gift, name: "Corner Coffee", load: load, envelope: .giftCards, followsPurchases: true)
			try await run(.addCard(cardId: "coffee", look: CardLook(design: "coffee", colorway: 0, picture: nil), expiry: nil, card: gift), in: workspace)
			let card = try #require(workspace.cards.card("coffee"))
			try await body(workspace, card, try #require(card.account?.id))
		} catch {
			await workspace.closeBudget()
			throw error
		}
		await workspace.closeBudget()
	}

	private func run(_ command: WalletCommand, in workspace: WorkspaceModel) async throws {
		try #require(await workspace.perform(.wallet(command: command, today: WorkspaceModel.today())), "\(String(describing: workspace.alert))")
	}

	private func buy(_ amount: Int64, in workspace: WorkspaceModel) async throws {
		let purchase = CardPurchase(id: UUID().uuidString.lowercased(), amount: amount, date: WorkspaceModel.today(), payee: nil, categoryId: Self.diningOut, notes: nil, rest: nil)
		try await run(.recordPurchase(cardId: "coffee", purchase: purchase), in: workspace)
	}

	/// Moving whatever the Mac is set to, since CI's has Reduce Motion on.
	private func moving() -> CardFlight { CardFlight(reducesMotion: { false }) }

	/// Gives up on a page only long after the test would. A page can take seconds when other suites have
	/// the Mac busy, and a flight that gave up never landed. An animation that never ends is still put down.
	private func waitingForPages() -> CardFlight {
		CardFlight(reducesMotion: { false }, patience: 600) { change, landed in
			Motion.perform(.morph, reduceMotion: false, change, completion: landed)
			Task {
				try? await Task.sleep(for: .seconds((Motion.morph.duration + 3) * Motion.timeScale))
				landed()
			}
		}
	}

	private func opened(_ card: WalletCard, in workspace: WorkspaceModel) -> CardFlight {
		let flight = moving()
		flight.slot("coffee", at: Self.slot)
		flight.open(CardFlight.Card(card, in: workspace))
		return flight
	}

	private func until(_ seconds: Int = 5, _ isTrue: () -> Bool) async throws {
		for _ in 0..<seconds * 100 where !isTrue() { try await Task.sleep(for: .milliseconds(10)) }
		try #require(isTrue())
	}

	@Test func aCardFliesToItsPageAndComesBackAsItIsNow() async throws {
		try await with { workspace, card, account in
			let page = Destination.account(id: account)
			let flight = opened(card, in: workspace)
			#expect(flight.isAway("coffee") && flight.from == Self.slot && flight.card?.strip.figure == "18.40")
			#expect(flight.left(for: page, arrival: .drill, in: workspace) == nil && flight.isAway("coffee"), "opening its own page doesn't end it")
			flight.header("coffee", account: account, at: Self.header)
			#expect(flight.to == Self.header)
			flight.end()
			#expect(!flight.isAway("coffee") && flight.holdsStill(to: page, arrival: .drill), "its page leaves in place too")

			try await buy(610, in: workspace)
			#expect(flight.left(for: .screen(.wallet), arrival: .back, in: workspace) == "coffee")
			#expect(flight.isGoingBack && flight.from == Self.header && flight.card?.strip.figure == "12.30")
			flight.slot("coffee", at: Self.slot)
			#expect(flight.to == Self.slot)
		}
	}

	@Test func theWalletCanBeThereBeforeTheCardLeaves() async throws {
		try await with { workspace, card, account in
			let flight = moving()
			_ = flight.left(for: .account(id: account), arrival: .drill, in: workspace)
			flight.header("coffee", account: account, at: Self.header)
			flight.slot("coffee", at: Self.slot)
			#expect(flight.left(for: .screen(.wallet), arrival: .back, in: workspace) == "coffee")
			#expect(flight.to == Self.slot)
		}
	}

	@Test func aCardThatWasPutAwayStaysDown() async throws {
		try await with { workspace, card, account in
			try await buy(1_840, in: workspace)
			try await run(.putAway(cardId: "coffee"), in: workspace)
			let flight = moving()
			flight.header("coffee", account: account, at: Self.header)
			#expect(flight.left(for: .screen(.wallet), arrival: .back, in: workspace) == nil && flight.card == nil)
			let put = try #require(workspace.cards.card("coffee"))
			#expect(CardFlight.Card(put, in: workspace).isPutAway)
		}
	}

	@Test func leavingForAnotherPageFliesNothing() async throws {
		try await with { workspace, card, account in
			let flight = opened(card, in: workspace)
			flight.header("coffee", account: account, at: Self.header)
			#expect(flight.left(for: .screen(.budget), arrival: .peer, in: workspace) == nil)
			#expect(flight.card == nil && !flight.holdsStill(to: .screen(.budget), arrival: .peer))
			#expect(flight.left(for: .screen(.wallet), arrival: .back, in: workspace) == nil && flight.card == nil, "the page is gone")
		}
	}

	@Test func aCardWithNowhereToLandIsPutDown() async throws {
		try await with { workspace, card, _ in
			let flight = opened(card, in: workspace)
			try await until { flight.card == nil }
		}
	}

	/// Neither page draws a card while it's away, so it can't wait on an animation that never says it finished.
	@Test func aCardIsPutDownWhenNothingSaysItLanded() async throws {
		try await with { workspace, card, account in
			let flight = CardFlight(reducesMotion: { false }, animate: { change, _ in change() })
			flight.slot("coffee", at: Self.slot)
			flight.open(CardFlight.Card(card, in: workspace))
			flight.header("coffee", account: account, at: Self.header)
			flight.drawn(flight.generation)
			#expect(flight.isAway("coffee") && flight.progress == 1)
			try await until { flight.card == nil }
		}
	}

	@Test func nothingFliesWithReduceMotion() async throws {
		try await with { workspace, card, account in
			let flight = CardFlight(reducesMotion: { true })
			flight.slot("coffee", at: Self.slot)
			flight.open(CardFlight.Card(card, in: workspace))
			#expect(flight.card == nil && !flight.isAway("coffee"))
			flight.header("coffee", account: account, at: Self.header)
			_ = flight.left(for: .screen(.wallet), arrival: .back, in: workspace)
			#expect(flight.card == nil && !flight.isAway("coffee"), "nor on the way back")
		}
	}

	@Test func aCardThatWasNeverInTheGridDoesNotFly() async throws {
		try await with { workspace, card, account in
			let flight = moving()
			flight.open(CardFlight.Card(card, in: workspace))
			#expect(flight.card == nil && !flight.holdsStill(to: .account(id: account), arrival: .drill))
		}
	}

	/// The whole way, between the pages the window really draws.
	@Test func itLandsWhereEachPageDrawsTheCard() async throws {
		try await with { workspace, card, account in
			workspace.go(to: .screen(.wallet))
			let flight = waitingForPages()
			let view = WorkspaceView(model: workspace, tour: GuidedTour(defaults: InMemoryDefaults()), cardFlight: flight)
			let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1_200, height: 800), styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
			window.animationBehavior = .none
			window.isReleasedWhenClosed = false
			window.alphaValue = 0
			window.ignoresMouseEvents = true
			defer { window.close() }
			window.contentViewController = NSHostingController(rootView: view.tint(Color.accentFill))
			window.setContentSize(NSSize(width: 1_200, height: 800))
			window.orderFront(nil)

			try await until(60) {
				flight.open(CardFlight.Card(card, in: workspace))
				return flight.card != nil
			}
			let slot = flight.from
			let whole = Duration.seconds(Motion.morph.duration * Motion.timeScale)
			let out = ContinuousClock.now
			workspace.go(to: .account(id: account), arrival: .drill)
			try await until(60) { flight.card == nil }
			#expect(out.duration(to: .now) >= whole, "it was moving the whole way there")
			// This window is right where the page turns narrow, and scroll bars that always show tip it over.
			#expect([Size.cardHeader, Size.cardHeaderNarrow].contains { abs(flight.to.width - $0) < 1 } && flight.to != slot, "it landed at \(flight.to)")
			let header = flight.to

			let back = ContinuousClock.now
			workspace.goBack()
			try await until(60) { flight.isGoingBack && flight.card == nil }
			#expect(back.duration(to: .now) >= whole, "and the whole way back")
			#expect(abs(flight.from.minX - header.minX) < 1 && abs(flight.from.minY - header.minY) < 1)
			#expect(abs(flight.to.width - slot.width) < 1 && abs(flight.to.minX - slot.minX) < 1, "it landed at \(flight.to), not \(slot)")
			#expect(workspace.destination == .screen(.wallet) && !flight.isAway("coffee"))
		}
	}
}

struct SpentWordTests {
	/// A letter without strokes would leave a gap in the word.
	@Test func everyLetterCanBePunched() {
		#expect(WalletWords.spent.allSatisfy { PunchedWord.strokes[$0]?.isEmpty == false })
	}
}
