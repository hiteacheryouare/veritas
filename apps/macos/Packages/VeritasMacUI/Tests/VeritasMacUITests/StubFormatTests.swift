import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// The stub answers the format commands as the core does (CLS-12.23, CLS-12.24).
struct StubFormatTests {
	let session = StubSession(readOnly: nil)

	@Test func eachControlChangesWhatTheOverviewShows() async throws {
		try await session.perform(.setNumberFormat(style: .dotComma))
		try await session.perform(.setHideFraction(hidden: true))
		try await session.perform(.setSymbolPosition(symbolFirst: false))
		try await session.perform(.setSymbolSpace(space: true))
		let overview = try await session.overview()
		#expect(overview.numberStyle == .dotComma)
		#expect(overview.format?.currency(123_456) == "1.235\u{202F}$")
		#expect(overview.currencyCode == "USD")
	}

	@Test func aCurrencyWithACodeClearsThemButNoneKeepsThem() async throws {
		try await session.perform(.setNumberFormat(style: .dotComma))
		try await session.perform(.setSymbolPosition(symbolFirst: false))

		try await session.perform(.setCurrency(code: ""))
		let none = try await session.overview()
		#expect(none.currencyCode == nil)
		#expect(none.numberStyle == .dotComma, "None writes the code alone")
		#expect(none.format?.symbolFirst == false)

		try await session.perform(.setCurrency(code: "USD"))
		let usd = try await session.overview()
		#expect(usd.numberStyle == .commaDot, "a code writes all of them again")
		#expect(usd.format?.symbolFirst == true)
	}
}
