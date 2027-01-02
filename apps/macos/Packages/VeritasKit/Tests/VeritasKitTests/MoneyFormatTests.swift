import Foundation
import Testing
import VeritasCore
import VeritasKit

struct MoneyFormatTests {
	let format = MoneyFormat()

	@Test(arguments: [
		(Int64(214_018), "2,140.18"),
		(-61_233, "\u{2212}612.33"),
		(0, "0.00"),
		(5, "0.05"),
		(-5, "\u{2212}0.05"),
		(99_999, "999.99"),
		(100_000, "1,000.00"),
		(-980_000, "\u{2212}9,800.00"),
		(123_456_789_012, "1,234,567,890.12")
	])
	func amountsUseGroupingAndARealMinusSign(minorUnits: Int64, expected: String) {
		#expect(format.amount(minorUnits) == expected)
		#expect(format.amount(minorUnits) == expected, "a 2-place currency has one scale")
	}

	@Test func statementsPutANegativeInParentheses() {
		#expect(format.statement(-61_233) == "(612.33)")
		#expect(format.statement(214_018) == "2,140.18")
		#expect(format.statement(0) == "0.00")
		#expect(format.statement(Int64.min) == "(92,233,720,368,547,758.08)")
	}

	@Test func chartsDivideEveryAmountByAHundred() {
		let yen = MoneyFormat(NumberFormat(currency: "JPY", style: .commaDot, hideDecimals: false), currency: Currency(code: "JPY", name: "Yen", symbol: "¥", decimalPlaces: 0, numberFormat: .commaDot, symbolFirst: true))
		#expect(yen.chartValue(Int64(12_000)) == 120, "every amount carries 2 implied decimals, yen too")
		#expect(yen.axisLabel(12_000) == "¥12k")
		#expect(yen.axisLabel(-800) == "\u{2212}¥800")
		#expect(yen.axisLabel(2_500) == "¥2.5k", "a half-thousand tick keeps its decimal")
		#expect(yen.axisLabel(7_500) == "¥7.5k")
		#expect(yen.axisLabel(-12_340) == "\u{2212}¥12.3k")
		#expect(format.chartValue(Int64(123_456)) == 1_234.56)
	}

	@Test func currencyPutsTheMinusBeforeTheSymbol() {
		#expect(format.currency(31_240) == "$312.40")
		#expect(format.currency(-3_475) == "\u{2212}$34.75")
	}

	@Test func aMagnitudeDropsTheSign() {
		#expect(format.currencyMagnitude(-3_475) == "$34.75")
		#expect(format.currencyMagnitude(3_475) == "$34.75")
		#expect(MoneyFormat.yen.currencyMagnitude(-50_050) == "¥501")
		#expect(format.currencyMagnitude(.min) == "$92,233,720,368,547,758.08")
	}

	@Test func theExtremesOfTheRangeDontTrap() {
		#expect(format.amount(.min) == "\u{2212}92,233,720,368,547,758.08")
		#expect(format.amount(.max) == "92,233,720,368,547,758.07")
		#expect(MoneyFormat.yen.amount(.min) == "\u{2212}92,233,720,368,547,758")
	}

	@Test func aHyphenNeverStandsInForMinus() {
		#expect(!format.amount(-1).contains("-"))
	}

	@Test func separatorsFollowTheLocale() {
		let german = MoneyFormat(locale: Locale(identifier: "de_DE"), currencySymbol: "€")
		#expect(german.amount(214_018) == "2.140,18")
	}
}

/// CLS-12.3 and CLS-12.15, on made-up JPY amounts.
struct ZeroPlaceMoneyFormatTests {
	let yen = MoneyFormat.yen

	@Test func aBudgetCellShowsWholeYen() {
		#expect(yen.currency(500_000) == "¥5,000")
		#expect(yen.amount(3_000_000) == "30,000")
	}

	@Test func theEnvelopeSheetShowsNegativesAtTheirTrueAmount() {
		#expect(yen.amount(-5_000_000) == "\u{2212}50,000")
		#expect(yen.currency(-2_000_000) == "\u{2212}¥20,000")
	}

	@Test func anAmountIsDividedByAHundredAndRoundedHalfAwayFromZero() {
		#expect(yen.currency(50_000) == "¥500")
		#expect(yen.currency(50_049) == "¥500")
		#expect(yen.currency(50_050) == "¥501")
		#expect(yen.currency(-50_050) == "\u{2212}¥501")
	}

	@Test func whatIsLeftToReconcileShowsPartOfAYen() {
		#expect(yen.reconciling(36) == "0.36")
		#expect(yen.reconciling(-36) == "\u{2212}0.36")
		#expect(yen.reconciling(1_003_664) == "10,036.64")
		#expect(yen.reconciling(1_003_700) == "10,037")
		#expect(yen.reconciling(0) == "0")
		var wholeDollars = MoneyFormat(NumberFormat(currency: "USD", style: .commaDot, hideDecimals: true), currency: nil)
		#expect(wholeDollars.reconciling(36) == "0", "hiding decimals in dollars still hides them")
		wholeDollars.hidesDecimals = false
		#expect(wholeDollars.reconciling(36) == "0.36")
	}

	@Test func anAmountThatRoundsToZeroHasNoMinus() {
		#expect(yen.amount(-49) == "0")
	}

	@Test func wholeUnitsRoundHalfAwayFromZero() {
		#expect(yen.wholeCurrency(708_900) == "¥7,089")
		#expect(yen.wholeCurrency(708_950) == "¥7,090")
		#expect(yen.wholeCurrency(-708_950) == "\u{2212}¥7,090")
	}
}

struct BudgetMoneyFormatTests {
	static let none = NumberFormat(currency: nil, style: .commaDot, hideDecimals: false)

	@Test(arguments: [
		(NumberStyle.commaDot, "2,140.18"),
		(.dotComma, "2.140,18"),
		(.spaceComma, "2\u{202F}140,18"),
		(.apostropheDot, "2\u{2019}140.18")
	])
	func theBudgetsStyleSetsTheSeparators(style: NumberStyle, expected: String) {
		#expect(MoneyFormat(NumberFormat(currency: nil, style: style, hideDecimals: false), currency: nil).amount(214_018) == expected)
	}

	@Test func noCurrencyMeansNoSymbolAndTwoPlaces() {
		let format = MoneyFormat(Self.none, currency: nil)
		#expect(format.currency(31_240) == "312.40")
		#expect(format.decimalPlaces == 2)
	}

	@Test func theSymbolGoesWhereTheBudgetsPreferencesSay() {
		let euro = MoneyFormat(
			NumberFormat(currency: "EUR", style: .dotComma, hideDecimals: false, symbolFirst: false, symbolSpace: true),
			currency: Currency(code: "EUR", name: "Euro", symbol: "€", decimalPlaces: 2, numberFormat: .dotComma, symbolFirst: false)
		)
		#expect(euro.currency(-123_456) == "\u{2212}1.234,56\u{202F}€")
		let tight = MoneyFormat(
			NumberFormat(currency: "EUR", style: .dotComma, hideDecimals: false, symbolFirst: true, symbolSpace: false),
			currency: Currency(code: "EUR", name: "Euro", symbol: "€", decimalPlaces: 2, numberFormat: .dotComma, symbolFirst: false)
		)
		#expect(tight.currency(-123_456) == "\u{2212}€1.234,56", "the preference wins over the table")
	}

	@Test func aSymbolBeforeTheAmountCanBeSpaced() {
		let franc = MoneyFormat(
			NumberFormat(currency: "CHF", style: .apostropheDot, hideDecimals: false, symbolFirst: true, symbolSpace: true),
			currency: Currency(code: "CHF", name: "Swiss Franc", symbol: "CHF", decimalPlaces: 2, numberFormat: .apostropheDot, symbolFirst: true)
		)
		#expect(franc.currency(123_456) == "CHF\u{202F}1\u{2019}234.56")
	}

	@Test func unsetPreferencesReadAsActualsDefault() {
		let euro = MoneyFormat(
			NumberFormat(currency: "EUR", style: .dotComma, hideDecimals: false),
			currency: Currency(code: "EUR", name: "Euro", symbol: "€", decimalPlaces: 2, numberFormat: .dotComma, symbolFirst: false)
		)
		#expect(euro.currency(123_456) == "€1.234,56")
	}

	@Test func noSymbolMeansNoSpace() {
		let none = MoneyFormat(NumberFormat(currency: nil, style: .commaDot, hideDecimals: false, symbolFirst: false, symbolSpace: true), currency: nil)
		#expect(none.currency(31_240) == "312.40")
	}

	@Test func hiddenDecimalsShowNone() {
		let hidden = MoneyFormat(NumberFormat(currency: "USD", style: .commaDot, hideDecimals: true, symbolFirst: true, symbolSpace: false), currency: .dollar)
		#expect(hidden.currency(41_250) == "$413")
		#expect(hidden.amount(-41_249) == "\u{2212}412")
		#expect(hidden.decimalPlaces == 2, "amount fields still read the currency's places")
	}

	@Test func theCurrencyRowSetsThePlaces() {
		let yen = MoneyFormat(NumberFormat(currency: "JPY", style: .commaDot, hideDecimals: false, symbolFirst: true, symbolSpace: false), currency: .yen)
		#expect(yen == MoneyFormat.yen)
	}
}

struct IndianGroupingTests {
	@Test(arguments: [(Int64(10_000_033), "1,00,000.33"), (99_999_999, "9,99,999.99"), (123_456_789_00, "12,34,56,789.00"), (100_000, "1,000.00"), (5, "0.05")])
	func lakhAndCroreGrouping(minorUnits: Int64, expected: String) {
		#expect(MoneyFormat(NumberFormat(currency: nil, style: .commaDotIn, hideDecimals: false), currency: nil).amount(minorUnits) == expected)
	}
}

extension Currency {
	static let dollar = Currency(code: "USD", name: "US Dollar", symbol: "$", decimalPlaces: 2, numberFormat: .commaDot, symbolFirst: true)
	static let yen = Currency(code: "JPY", name: "Japanese Yen", symbol: "¥", decimalPlaces: 0, numberFormat: .commaDot, symbolFirst: true)
}

extension MoneyFormat {
	static let yen = MoneyFormat(currencySymbol: "¥", decimalPlaces: 0)
}
