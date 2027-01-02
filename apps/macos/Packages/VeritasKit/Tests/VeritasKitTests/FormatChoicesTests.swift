import Testing
import VeritasCore
@testable import VeritasKit

/// The labels are Actual's (loot-core util.ts `numberFormats`, Currency.tsx `symbolPositionOptions`), with the
/// apostrophe drawn as amounts draw it.
struct FormatChoicesTests {
	@Test func numberFormatsShowTheirFractionUntilItIsHidden() {
		#expect(FormatChoices.numberStyles.map { FormatChoices.numberFormatLabel($0, hidesDecimals: false) } == [
			"1,000.33", "1.000,33", "1\u{202F}000,33", "1\u{2019}000.33", "1,00,000.33"
		])
		#expect(FormatChoices.numberStyles.map { FormatChoices.numberFormatLabel($0, hidesDecimals: true) } == [
			"1,000", "1.000", "1\u{202F}000", "1\u{2019}000", "1,00,000"
		])
	}

	@Test func everySampleReadsAsAnAmountDoes() {
		for style in FormatChoices.numberStyles {
			let format = MoneyFormat(NumberFormat(currency: "", style: style, hideDecimals: false, symbolFirst: nil, symbolSpace: nil), currency: nil)
			#expect(style.sample == format.amount(style == .commaDotIn ? 10_000_033 : 100_033))
			#expect(FormatChoices.numberFormatLabel(style, hidesDecimals: false) == style.sample)
		}
	}

	@Test func theSymbolPositionsShowTheBudgetsSymbolAndSpace() {
		#expect(FormatChoices.symbolPositionLabel(symbolFirst: true, symbol: "$", space: false) == "Before amount (e.g. $100)")
		#expect(FormatChoices.symbolPositionLabel(symbolFirst: false, symbol: "€", space: true) == "After amount (e.g. 100 €)")
	}

	@Test func aBudgetWithoutASymbolShowsADollarSign() {
		#expect(FormatChoices.symbolPositionLabel(symbolFirst: true, symbol: "", space: true) == "Before amount (e.g. $ 100)")
	}
}
