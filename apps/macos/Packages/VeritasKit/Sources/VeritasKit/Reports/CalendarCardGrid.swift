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
/// weeks starting on the chosen first weekday, the weekday initials over them,
/// each day's bars sized from the core's percentages.
public struct CalendarCardGrid: Equatable, Sendable {
	public let weekdays: [String]
	public let cells: [CalendarCell]
	public var rows: Int { cells.count / 7 }

	public init(month: CalendarCardMonth, format: MoneyFormat, calendar: Calendar = .current, firstWeekday: Int? = nil) {
		let civil = calendar.civil
		let initials = calendar.veryShortStandaloneWeekdaySymbols
		let start = (firstWeekday ?? DatePreferences.weekStart.firstWeekday(system: calendar.firstWeekday)) - 1
		weekdays = (0..<7).map { initials[(start + $0) % 7] }
		let days = month.days.filter { $0.date >= month.start && $0.date <= month.end }
		let lead = days.first.flatMap { CivilDate.date($0.date, calendar: calendar) }
			.map { (civil.component(.weekday, from: $0) - 1 - start + 7) % 7 } ?? 0
		let trail = (7 - (lead + days.count) % 7) % 7
		let inMonth = days.map { day in
			let date = CivilDate.date(day.date, calendar: calendar)
			let hasIncome = day.incomeSize > 0
			let hasExpense = day.expenseSize > 0
			let style = Date.FormatStyle(locale: calendar.locale ?? .current, calendar: calendar, timeZone: calendar.timeZone)
			let system = DatePreferences.format == .system
			let spoken = system ? date?.formatted(style.month(.wide).day().year()) ?? day.date : DatePreferences.text(civil: day.date)
			let short = system ? date?.formatted(style.month(.abbreviated).day()) ?? day.date : DatePreferences.text(civil: day.date, withYear: false)
			return CalendarCell(
				id: day.date,
				day: Int(day.date.suffix(2)) ?? 1,
				isInMonth: true,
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
		cells = (0..<lead).map { Self.blank("lead.\($0)") } + inMonth + (0..<trail).map { Self.blank("trail.\($0)") }
	}

	private static func blank(_ id: String) -> CalendarCell {
		CalendarCell(id: id, day: 0, isInMonth: false, hasIncome: false, hasExpense: false, incomeFill: 0, expenseFill: 0, accessibilityLabel: "", accessibilityValue: "", help: nil)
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
