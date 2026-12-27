import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The card that moves between the Wallet's grid and its own page (design/motion.md, Wallet).
@MainActor
@Suite(.serialized)
struct CardFlightTests {
	private static let slot = CGRect(x: 24, y: 200, width: 273, height: 172)
	private static let header = CGRect(x: 24, y: 80, width: 360, height: 227)
	private static let card = CardFlight.Card(id: "coffee", account: "a", art: .design(id: "coffee", colorway: 0), strip: CardStrip(name: "Corner Coffee", caption: nil, figure: "18.40", figureWord: "left"))
	private static let page = Destination.account(id: "a")

	private func opened() -> CardFlight {
		let flight = CardFlight()
		flight.slot("coffee", at: Self.slot)
		flight.open(Self.card)
		return flight
	}

	@Test func aCardFliesFromItsSlotToItsPageAndBack() throws {
		try #require(!Motion.systemReducesMotion, "nothing flies with Reduce Motion on")
		let flight = opened()
		#expect(flight.isAway("coffee") && flight.from == Self.slot)
		#expect(flight.left(for: Self.page, arrival: .drill) == nil && flight.isAway("coffee"), "opening its own page doesn't end it")
		flight.header(Self.card, at: Self.header)
		#expect(flight.to == Self.header)
		flight.end()
		#expect(!flight.isAway("coffee"))
		#expect(flight.holdsStill(to: Self.page, arrival: .drill), "its page leaves in place too")

		#expect(flight.left(for: .screen(.wallet), arrival: .back) == "coffee")
		#expect(flight.isAway("coffee") && flight.isGoingBack && flight.from == Self.header)
		flight.slot("coffee", at: Self.slot)
		#expect(flight.to == Self.slot)
	}

	@Test func leavingForAnotherPageFliesNothing() {
		let flight = opened()
		flight.header(Self.card, at: Self.header)
		#expect(flight.left(for: .screen(.budget), arrival: .peer) == nil)
		#expect(flight.card == nil && !flight.holdsStill(to: .screen(.budget), arrival: .peer))
		#expect(flight.left(for: .screen(.wallet), arrival: .back) == nil && flight.card == nil, "the page is gone")
	}

	@Test func aCardWithNowhereToLandIsPutDown() async throws {
		try #require(!Motion.systemReducesMotion)
		let flight = opened()
		for _ in 0..<500 where flight.card != nil { try await Task.sleep(for: .milliseconds(10)) }
		#expect(flight.card == nil)
	}

	@Test func aCardThatWasNeverInTheGridDoesNotFly() {
		let flight = CardFlight()
		flight.open(Self.card)
		#expect(flight.card == nil && !flight.holdsStill(to: Self.page, arrival: .drill))
	}
}
