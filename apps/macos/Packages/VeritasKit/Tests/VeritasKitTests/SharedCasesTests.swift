import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// The core's own tests read the same files.
struct SharedCasesTests {
	private static func cases<Case: Decodable>(_ name: String) throws -> [Case] {
		let repository = (0..<7).reduce(URL(filePath: #filePath)) { url, _ in url.deletingLastPathComponent() }
		let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: repository.appending(path: "contracts/cases/\(name).json")))
		try #require(!cases.isEmpty)
		return cases
	}

	private struct MoneyCase: Decodable {
		let minorUnits: Int64
		let numberStyle, currency: String
		let hidesDecimals, symbolAfter, symbolSpace: Bool
		let amount, currencyText, wholeCurrencyText: String
	}

	private static let styles: [String: NumberStyle] = [
		"comma-dot": .commaDot, "dot-comma": .dotComma, "space-comma": .spaceComma, "apostrophe-dot": .apostropheDot, "comma-dot-in": .commaDotIn
	]

	@Test func moneyTextIsWhatTheCoreWrites() throws {
		let currencies = try currencies()
		for money in try Self.cases("money-text") as [MoneyCase] {
			let style = try #require(Self.styles[money.numberStyle])
			let format = MoneyFormat(
				NumberFormat(currency: money.currency, style: style, hideDecimals: money.hidesDecimals, symbolFirst: !money.symbolAfter, symbolSpace: money.symbolSpace),
				currency: currencies.first { $0.code == money.currency }
			)
			#expect(format.amount(money.minorUnits) == money.amount, "\(money)")
			#expect(format.currency(money.minorUnits) == money.currencyText, "\(money)")
			#expect(format.wholeCurrency(money.minorUnits) == money.wholeCurrencyText, "\(money)")
		}
	}

	private struct FiscalYearCase: Decodable {
		let startMonth: Int
		let day, firstMonth, lastMonth: String
		let endsIn: Int
	}

	@Test func fiscalYearsAreTheCoresOwn() throws {
		func text(_ month: Month) -> String { String(format: "%04d-%02d", month.year, month.month) }
		for year in try Self.cases("fiscal-years") as [FiscalYearCase] {
			let parts = year.day.split(separator: "-")
			let month = Month(year: try #require(Int32(parts[0])), month: try #require(UInt32(parts[1])))
			let period = DatePreferences.fiscalYear(containing: month, startMonth: year.startMonth)
			#expect(text(period.first) == year.firstMonth && text(period.last) == year.lastMonth, "\(year)")
			#expect(DatePreferences.statementYear(of: year.day, startMonth: year.startMonth) == year.endsIn, "\(year)")
		}
	}
}
