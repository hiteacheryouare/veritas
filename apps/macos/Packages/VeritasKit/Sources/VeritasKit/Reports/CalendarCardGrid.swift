import Foundation
import VeritasCore

public struct CalendarCell: Equatable, Identifiable, Sendable {
	public let id: String
	public let day: Int
	public let isInMonth: Bool
	/// A day's money in and out sit side by side: in on the left half of the
	/// cell, out on the right. A half is tinted when it has money, and filled
	/// from the bottom by the day's share of the month's total.
	public let hasIncome: Bool
	public let hasExpense: Bool
	public let incomeFill: Double
	public let expenseFill: Double
	public let accessibilityLabel: String
	public let accessibilityValue: String
	public let help: String?
}

/// The calendar card's month as Actual draws it (`CalendarGraph.tsx`): whole
/// weeks as the core pads them, the weekday initials over them, each day's
/// bars sized from the core's percentages.
public struct CalendarCardGrid: Equatable, Sendable {
	public let weekdays: [String]
	public let cells: [CalendarCell]
	public var rows: Int { cells.count / 7 }

	public init(month: CalendarCardMonth, format: MoneyFormat, calendar: Calendar = .current) {
		let civil = calendar.civil
		let initials = calendar.veryShortStandaloneWeekdaySymbols
		let firstWeekday = month.days.first.flatMap { CivilDate.date($0.date, calendar: calendar) }
			.map { civil.component(.weekday, from: $0) - 1 } ?? 0
		weekdays = (0..<7).map { initials[(firstWeekday + $0) % 7] }
		cells = month.days.map { day in
			let inMonth = day.date >= month.start && day.date <= month.end
			let date = CivilDate.date(day.date, calendar: calendar)
			let hasIncome = inMonth && day.incomeSize > 0
			let hasExpense = inMonth && day.expenseSize > 0
			let style = Date.FormatStyle(locale: calendar.locale ?? .current, calendar: calendar, timeZone: calendar.timeZone)
			let spoken = date?.formatted(style.month(.wide).day().year()) ?? day.date
			let short = date?.formatted(style.month(.abbreviated).day()) ?? day.date
			return CalendarCell(
				id: day.date,
				day: Int(day.date.suffix(2)) ?? 1,
				isInMonth: inMonth,
				hasIncome: hasIncome,
				hasExpense: hasExpense,
				incomeFill: hasIncome ? Self.fill(day.incomeSize) : 0,
				expenseFill: hasExpense ? Self.fill(day.expenseSize) : 0,
				accessibilityLabel: spoken,
				accessibilityValue: hasIncome || hasExpense
					? "Money in \(format.amount(day.income)), money out \(format.amount(day.expense))"
					: "No money in or out",
				help: hasIncome || hasExpense
					? "\(short)\nMoney in \(hasIncome ? format.amount(day.income) + " " : "")(\(Self.percent(day.incomeSize)))\nMoney out \(hasExpense ? format.amount(day.expense) + " " : "")(\(Self.percent(day.expenseSize)))"
					: nil
			)
		}
	}

	/// Actual rounds the bar up to a whole percent, so any money shows.
	static func fill(_ size: Double) -> Double {
		size.rounded(.up) / 100
	}

	static func percent(_ size: Double) -> String {
		let rounded = (size * 100).rounded() / 100
		return rounded.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "en_US_POSIX")).grouping(.never)) + "%"
	}
}
