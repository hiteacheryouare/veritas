import Foundation
import VeritasCore

extension Month: Comparable {
	public static func < (lhs: Month, rhs: Month) -> Bool {
		(lhs.year, lhs.month) < (rhs.year, rhs.month)
	}

	public func adding(months: Int) -> Month {
		let index = Int(year) * 12 + Int(month) - 1 + months
		return Month(year: Int32(index.floorDiv(12)), month: UInt32(index.floorMod(12) + 1))
	}

	public func months(through last: Month) -> Int {
		(Int(last.year) - Int(year)) * 12 + Int(last.month) - Int(month)
	}

	/// `YYYY-MM-01`.
	public var firstDay: String {
		String(format: "%04d-%02d-01", year, month)
	}

	/// The month's last civil date, `YYYY-MM-DD`.
	public var lastDay: String {
		String(format: "%04d-%02d-%02d", year, month, dayCount)
	}

	public var dayCount: Int {
		switch month {
		case 2: (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
		case 4, 6, 9, 11: 30
		default: 31
		}
	}

	/// The month `YYYY-MM-DD` falls in.
	public init?(date: String) {
		let parts = date.split(separator: "-")
		guard parts.count >= 2, let year = Int32(parts[0]), let month = UInt32(parts[1]), (1...12).contains(month) else { return nil }
		self.init(year: year, month: month)
	}

	/// The month's first day at local midnight, read as the Gregorian month it is.
	public func date(calendar: Calendar = .current) -> Date? {
		calendar.civil.date(from: DateComponents(year: Int(year), month: Int(month), day: 1))
	}
}

private extension Int {
	func floorDiv(_ divisor: Int) -> Int { (self - floorMod(divisor)) / divisor }
	func floorMod(_ divisor: Int) -> Int { ((self % divisor) + divisor) % divisor }
}

/// An inclusive run of whole months, the unit every report screen steps by.
public struct ReportPeriod: Hashable, Sendable {
	public var first: Month
	public var last: Month

	public init(first: Month, last: Month) {
		self.first = min(first, last)
		self.last = max(first, last)
	}

	public var length: Int { first.months(through: last) + 1 }

	public var months: [Month] {
		(0..<length).map { first.adding(months: $0) }
	}

	public func shifted(by months: Int) -> ReportPeriod {
		ReportPeriod(first: first.adding(months: months), last: last.adding(months: months))
	}

	/// "October 2026", "June to November 2026", "November 2025 to April 2026".
	public var title: String {
		if first == last { return Self.monthYear(first) }
		if first.year == last.year { return "\(Self.monthName(first)) to \(Self.monthYear(last))" }
		return "\(Self.monthYear(first)) to \(Self.monthYear(last))"
	}

	public static func monthName(_ month: Month) -> String {
		month.date()?.formatted(.dateTime.month(.wide)) ?? ""
	}

	public static func monthYear(_ month: Month) -> String {
		month.date()?.formatted(.dateTime.month(.wide).year()) ?? ""
	}

	/// A custom report's interval as a heading: "Jun" for `2026-06`, "Q2" for
	/// a quarterly report's `2026-04`, "Jun 3" for a day or week, the year as
	/// it is.
	public static func interval(_ text: String, unit: ReportIntervalUnit? = nil) -> String {
		let parts = text.split(separator: "-").compactMap { Int($0) }
		switch parts.count {
		case 2 where unit == .quarterly: return "Q\((parts[1] - 1) / 3 + 1)"
		case 2: return Month(year: Int32(parts[0]), month: UInt32(parts[1])).date().map { $0.formatted(.dateTime.month(.abbreviated)) } ?? text
		case 3:
			return CivilDate.date(text) == nil ? text : DatePreferences.text(civil: text, withYear: false)
		default: return text
		}
	}

	/// One report's interval headings, with the year on each when they span more than one.
	public static func intervals(_ texts: [String], unit: ReportIntervalUnit? = nil) -> [String] {
		let headings = texts.map { interval($0, unit: unit) }
		guard Set(texts.map { $0.prefix(4) }).count > 1, texts.contains(where: { $0.contains("-") }) else { return headings }
		return zip(texts, headings).map { text, heading in
			text.split(separator: "-").count == 3 ? DatePreferences.text(civil: text) : "\(heading) \(text.prefix(4))"
		}
	}

	/// "Jun", or "Jun 2026" in a range that spans years, for table headings and chart axes.
	public func heading(_ month: Month) -> String {
		first.year == last.year ? Self.shortMonth(month) : "\(Self.shortMonth(month)) \(month.year)"
	}

	public static func headings(_ months: [Month]) -> [String] {
		guard let first = months.min(), let last = months.max() else { return [] }
		return months.map(ReportPeriod(first: first, last: last).heading)
	}

	/// "Jun".
	public static func shortMonth(_ month: Month) -> String {
		month.date()?.formatted(.dateTime.month(.abbreviated)) ?? ""
	}
}

/// The Net Profit and standard reports' range control (design/mockups/net-profit.html).
public enum MonthSpan: String, CaseIterable, Hashable, Sendable {
	case sixMonths
	case year
	case custom

	public var title: String {
		switch self {
		case .sixMonths: "6 months"
		case .year: DatePreferences.fiscalYearStart == 1 ? "Year" : "Fiscal year"
		case .custom: "Custom"
		}
	}

	/// Six months, or the year (calendar or fiscal, from Settings) holding `anchor`. Custom keeps `current`.
	public func period(endingIn anchor: Month, current: ReportPeriod, fiscalStart: Int = DatePreferences.fiscalYearStart) -> ReportPeriod {
		switch self {
		case .sixMonths: ReportPeriod(first: anchor.adding(months: -5), last: anchor)
		case .year: DatePreferences.fiscalYear(containing: anchor, startMonth: fiscalStart)
		case .custom: current
		}
	}
}

/// The Sankey's and the statements' range control (design/mockups/sankey.html).
public enum SankeySpan: String, CaseIterable, Hashable, Sendable {
	case month
	case quarter
	case year
	case custom

	public var title: String {
		switch self {
		case .month: "Month"
		case .quarter: "Quarter"
		case .year: DatePreferences.fiscalYearStart == 1 ? "Year" : "Fiscal year"
		case .custom: "Custom"
		}
	}

	/// Quarters and years follow the fiscal year's first month from Settings (January by default).
	public func period(containing month: Month, current: ReportPeriod, fiscalStart: Int = DatePreferences.fiscalYearStart) -> ReportPeriod {
		let year = DatePreferences.fiscalYear(containing: month, startMonth: fiscalStart)
		let quarter = year.first.adding(months: year.first.months(through: month) / 3 * 3)
		return switch self {
		case .month: ReportPeriod(first: month, last: month)
		case .quarter: ReportPeriod(first: quarter, last: quarter.adding(months: 2))
		case .year: year
		case .custom: current
		}
	}

	/// "Q2 2026" and "2026" on a calendar year; "Q1 FY 2027" and "FY 2027" on a
	/// fiscal year, named for the year it ends in.
	public func title(of period: ReportPeriod, fiscalStart: Int = DatePreferences.fiscalYearStart) -> String {
		let year = DatePreferences.fiscalYear(containing: period.first, startMonth: fiscalStart)
		let name = DatePreferences.yearName(year.last.year, startMonth: fiscalStart)
		return switch self {
		case .quarter: "Q\(year.first.months(through: period.first) / 3 + 1) \(name)"
		case .year: name
		case .month, .custom: period.title
		}
	}
}
