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
}
