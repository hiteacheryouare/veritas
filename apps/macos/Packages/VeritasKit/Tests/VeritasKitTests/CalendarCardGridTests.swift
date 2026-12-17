import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

struct CalendarCardGridTests {
	private var calendar: Calendar {
		var calendar = Calendar(identifier: .gregorian)
		calendar.locale = Locale(identifier: "en_US")
		calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
		return calendar
	}

	private func day(_ date: String, income: Int64 = 0, expense: Int64 = 0, incomeSize: Double = 0, expenseSize: Double = 0) -> CalendarDayCell {
		CalendarDayCell(date: date, income: income, expense: expense, incomeSize: incomeSize, expenseSize: expenseSize)
	}

	/// February 2026 starts on a Sunday, so it is exactly four weeks; the core pads nothing.
	private var february: CalendarCardMonth {
		let days = (1...28).map { number -> CalendarDayCell in
			let date = String(format: "2026-02-%02d", number)
			switch number {
			case 3: return day(date, income: 200_000, incomeSize: 50)
			case 9: return day(date, income: 200_000, expense: 3_000, incomeSize: 50, expenseSize: 0.4)
			case 14: return day(date, expense: 7_500, expenseSize: 1.0001)
			default: return day(date)
			}
		}
		return CalendarCardMonth(start: "2026-02-01", end: "2026-02-28", days: days, totalIncome: 400_000, totalExpense: 750_000)
	}

	@Test func theWeekStartsOnTheChosenDay() {
		let sunday = CalendarCardGrid(month: february, format: MoneyFormat(), calendar: calendar, firstWeekday: 1)
		#expect(sunday.weekdays == ["S", "M", "T", "W", "T", "F", "S"])
		#expect(sunday.rows == 4)
		#expect(sunday.cells.first?.day == 1)
		let monday = CalendarCardGrid(month: february, format: MoneyFormat(), calendar: calendar, firstWeekday: 2)
		#expect(monday.weekdays == ["M", "T", "W", "T", "F", "S", "S"])
		#expect(monday.rows == 5)
		#expect(monday.cells.prefix(6).allSatisfy { !$0.isInMonth }, "Sunday the 1st sits last in the first week")
		#expect(monday.cells[6].day == 1)
		#expect(monday.cells.last { $0.isInMonth }?.day == 28)
	}

	@Test func aDayWithBothSidesSplitsTheCellAndFillsEachByItsShare() throws {
		let cells = CalendarCardGrid(month: february, format: MoneyFormat(), calendar: calendar).cells
		let both = try #require(cells.first { $0.day == 9 })
		#expect(both.hasIncome && both.hasExpense)
		#expect(both.incomeFill == 0.5)
		#expect(both.expenseFill == 0.01, "a share under a percent still shows one")
		let expenseOnly = try #require(cells.first { $0.day == 14 })
		#expect(!expenseOnly.hasIncome && expenseOnly.hasExpense)
		#expect(expenseOnly.expenseFill == 0.02, "ceil, as Actual rounds the bar up")
		let whole = CalendarCardMonth(start: "2026-02-01", end: "2026-02-28", days: [day("2026-02-05", income: 9, incomeSize: 100)], totalIncome: 9, totalExpense: 0)
		#expect(CalendarCardGrid(month: whole, format: MoneyFormat(), calendar: calendar).cells.first { $0.isInMonth }?.incomeFill == 1, "the only income day fills to the top")
		let quiet = try #require(cells.first { $0.day == 10 })
		#expect(!quiet.hasIncome && !quiet.hasExpense && quiet.incomeFill == 0 && quiet.help == nil)
	}

	@Test func paddingDaysOfNeighbouringMonthsAreNeverShaded() throws {
		let days = [day("2026-01-31", income: 100, incomeSize: 100)] + (1...28).map { day(String(format: "2026-02-%02d", $0)) }
			+ [day("2026-03-01", expense: 100, expenseSize: 100)]
		let month = CalendarCardMonth(start: "2026-02-01", end: "2026-02-28", days: days, totalIncome: 0, totalExpense: 0)
		let cells = CalendarCardGrid(month: month, format: MoneyFormat(), calendar: calendar, firstWeekday: 7).cells
		#expect(cells.filter { !$0.isInMonth }.allSatisfy { !$0.hasIncome && !$0.hasExpense && $0.incomeFill == 0 && $0.expenseFill == 0 })
		#expect(cells.first?.isInMonth == false)
		#expect(cells.count % 7 == 0)
	}

	@Test func eachDayExposesItsDateAndTotalsToVoiceOver() throws {
		let cells = CalendarCardGrid(month: february, format: MoneyFormat(), calendar: calendar).cells
		let both = try #require(cells.first { $0.day == 9 })
		#expect(both.accessibilityLabel == "February 9, 2026")
		#expect(both.accessibilityValue == "Money in \(MoneyFormat().amount(200_000)), money out \(MoneyFormat().amount(3_000))")
		#expect(both.help == "Feb 9\nMoney in \(MoneyFormat().amount(200_000)) (50%)\nMoney out \(MoneyFormat().amount(3_000)) (0.4%)")
		let incomeOnly = try #require(cells.first { $0.day == 3 })
		#expect(incomeOnly.help == "Feb 3\nMoney in \(MoneyFormat().amount(200_000)) (50%)\nMoney out (0%)", "a side with no money shows no amount, as Actual's tooltip leaves it blank")
		let quiet = try #require(cells.first { $0.day == 10 })
		#expect(quiet.accessibilityValue == "No money in or out")
	}
}
