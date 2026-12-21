import Foundation
import VeritasCore

/// The multi-month Budget screen's words (design/layouts.md, multi-month budget).
public enum BudgetMonthsWords {
	public static let auto = "Auto"
	public static let menuHelp = "Months side by side"

	/// "1 Month", "3 Months": the menu's label and its choices.
	public static func count(_ months: Int) -> String {
		months == 1 ? "1 Month" : "\(months) Months"
	}

	/// The help on a count the window is too narrow for.
	public static func widen(_ months: Int) -> String {
		"Make the window wider to show \(months) months"
	}

	/// The stepper's title: "Oct to Dec 2026", or "Nov 2026 to Jan 2027" across a new year.
	public static func range(_ first: Month, _ last: Month, calendar: Calendar = .current) -> String {
		guard let start = first.date(calendar: calendar), let end = last.date(calendar: calendar) else { return "Budget" }
		let short = Date.FormatStyle(calendar: calendar).month(.abbreviated)
		let shortYear = short.year()
		if first.year == last.year {
			return "\(start.formatted(short)) to \(end.formatted(shortYear))"
		}
		return "\(start.formatted(shortYear)) to \(end.formatted(shortYear))"
	}

	/// The month's column head: "October".
	public static func monthName(_ month: Month, calendar: Calendar = .current) -> String {
		month.date(calendar: calendar)?.formatted(Date.FormatStyle(calendar: calendar).month(.wide)) ?? ""
	}
}

public extension BudgetMonth {
	/// The core's reading of To Budget as shown, from the tone it gave the figure.
	var toBudgetState: ToBudgetState {
		switch toBudgetTone {
		case .overspent: .overbudgeted
		case .neutral: .zero
		default: .positive
		}
	}
}
