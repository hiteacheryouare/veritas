import Foundation
import Testing
import VeritasKit
@testable import VeritasMacUI

/// D1: a DatePicker writes the day in the Dates format through the locale it borrows.
struct DatePickerFormatTests {
	@Test func eachFormatBorrowsALocaleThatWritesDatesThatWay() throws {
		let day = try #require(Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 12)))
		func written(_ format: DatePreferences.Format) throws -> String {
			let formatter = DateFormatter()
			formatter.locale = try #require(VeritasDatePicker.locale(for: format))
			formatter.setLocalizedDateFormatFromTemplate("yyyyMMdd")
			return formatter.string(from: day)
		}
		#expect(try written(.monthDayYear) == "12/16/2026")
		#expect(try written(.dayMonthYear) == "16/12/2026")
		#expect(try written(.yearMonthDay) == "2026-12-16")
		#expect(VeritasDatePicker.locale(for: .system) == nil)
	}

	@Test(arguments: [
		("0026-11-15", nil, nil, "2026-11-15"), ("0098-11-15", nil, nil, "2098-11-15"), ("0126-11-15", nil, "2026-12-30", "0126-11-15"),
		("2027-11-15", nil, "2026-12-30", "2027-11-15"), ("0024-02-29", nil, nil, "2024-02-29"),
		("0098-11-15", nil, "2026-12-30", "1998-11-15"), ("0098-11-15", "2020-01-01", "2026-12-30", "2098-11-15"),
		// This year stays this year, even a day after the latest one.
		("0026-12-31", nil, "2026-12-30", "2026-12-31"), ("0027-01-01", nil, "2026-12-30", "1927-01-01")
	] as [(String, String?, String?, String)]) func aYearOfTwoDigits(_ typed: String, _ first: String?, _ last: String?, _ says: String) throws {
		let day = { (text: String) in try #require(CivilDate.date(text)) }
		#expect(CivilDate.text(DateTyping.withWholeYear(try day(typed), from: try first.map(day), to: try last.map(day))) == says)
	}
}
