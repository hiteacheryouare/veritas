import Testing
import VeritasCore
@testable import VeritasKit

/// The labels are Actual's (loot-core util.ts `numberFormats`, Currency.tsx `symbolPositionOptions`).
struct FormatChoicesTests {
	@Test func numberFormatsShowTheirFractionUntilItIsHidden() {
		#expect(FormatChoices.numberStyles.map { FormatChoices.numberFormatLabel($0, hidesDecimals: false) } == [
			"1,000.33", "1.000,33", "1\u{202F}000,33", "1'000.33", "1,00,000.33"
		])
		#expect(FormatChoices.numberStyles.map { FormatChoices.numberFormatLabel($0, hidesDecimals: true) } == [
			"1,000", "1.000", "1\u{202F}000", "1'000", "1,00,000"
		])
	}

	@Test func theSymbolPositionsShowTheBudgetsSymbolAndSpace() {
		#expect(FormatChoices.symbolPositionLabel(symbolFirst: true, symbol: "$", space: false) == "Before amount (e.g. $100)")
		#expect(FormatChoices.symbolPositionLabel(symbolFirst: false, symbol: "€", space: true) == "After amount (e.g. 100 €)")
	}

	@Test func aBudgetWithoutASymbolShowsADollarSign() {
		#expect(FormatChoices.symbolPositionLabel(symbolFirst: true, symbol: "", space: true) == "Before amount (e.g. $ 100)")
	}
}
