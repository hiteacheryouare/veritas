import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// "é" typed as one character and as an "e" with an accent after it.
private let composed = "caf\u{E9} lantern"
private let decomposed = "cafe\u{301} lantern"

@MainActor
struct CardPasswordTests {
	private func withSession(_ body: (CoreBudgetSession) async throws -> Void) async throws {
		try await RealBudget.with("small") { budget in
			try await body(#require(budget.workspace.session as? CoreBudgetSession))
		}
	}

	@Test func anAccentTypedTheOtherWayOpensTheSameNumbers() async throws {
		#expect(Array(composed.utf8) != Array(decomposed.utf8), "the core is given different bytes")
		try await withSession { session in
			_ = try await session.setCardPassword(CardPassword(typed: decomposed))
			try await session.unlockCards(CardPassword(typed: composed))
			_ = try await session.changeCardPassword(from: CardPassword(typed: composed), to: CardPassword(typed: "\u{212B}ngstr\u{F6}m lamp"))
			try await session.unlockCards(CardPassword(typed: "A\u{30A}ngstro\u{308}m lamp"))
		}
	}

	@Test func aWrongPasswordSaysSoInsteadOfReadingAsABug() async throws {
		try await withSession { session in
			await #expect(throws: CardDetailsError.NoPassword) { try await session.unlockCards(CardPassword(typed: composed)) }
			_ = try await session.setCardPassword(CardPassword(typed: composed))
			await #expect(throws: CardDetailsError.WrongPassword) { try await session.unlockCards(CardPassword(typed: "cafe lantern")) }
			await #expect(throws: CardDetailsError.PasswordTooShort(least: 8)) {
				_ = try await session.changeCardPassword(from: CardPassword(typed: composed), to: CardPassword(typed: "e\u{301}e\u{301} owls"))
			}
		}
	}

	@Test func aCancelledCheckIsCancelledLikeAnyOtherWork() async throws {
		try await withSession { session in
			_ = try await session.setCardPassword(CardPassword(typed: composed))
			let checking = Task { try await session.unlockCards(CardPassword(typed: composed)) }
			checking.cancel()
			await #expect(throws: FfiError.Cancelled) { try await checking.value }
		}
	}

	@Test func printingAPasswordDoesNotShowIt() {
		let password = CardPassword(typed: composed)
		var dumped = ""
		dump(password, to: &dumped)
		for text in ["\(password)", String(reflecting: password), dumped] {
			#expect(!text.contains("lantern"))
		}
	}
}
