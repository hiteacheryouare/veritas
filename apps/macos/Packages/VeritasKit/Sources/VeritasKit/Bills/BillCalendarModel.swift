import Foundation
import Observation
import VeritasCore

/// The Bills page's month calendar (BL-8): the month shown, the day selected and what each day holds.
@MainActor
@Observable
public final class BillCalendarModel {
	public struct Cell: Hashable, Identifiable, Sendable {
		/// `YYYY-MM-DD`.
		public let id: String
		public let day: Int
		public let isInMonth: Bool
	}

	public private(set) var month: Month
	public private(set) var selected: String
	public private(set) var hasLoaded = false
	/// Why the month couldn't be read, until a read works.
	public private(set) var failure: LoadFailure?
	private var days: [String: CalendarDay] = [:]
	@ObservationIgnored private let workspace: WorkspaceModel
	@ObservationIgnored private var asked = 0

	public init(workspace: WorkspaceModel) {
		self.workspace = workspace
		let today = WorkspaceModel.today()
		selected = today
		month = Month(date: today) ?? Month(year: 2000, month: 1)
	}

	public var today: String { WorkspaceModel.today() }

	/// Reads the month shown again. Where stepping to another month fails with an alert and stays put, this leaves nothing true to show.
	public func load() async {
		asked += 1
		let ask = asked
		let month = month
		let today = today
		let loaded = await workspace.attempt { try await $0.billsCalendar(month, today: today) }
		guard ask == asked, let loaded else { return }
		switch loaded {
		case .success(let loaded): take(loaded)
		case .failure(let error): failure = LoadFailure(error, loading: .bills, after: failure)
		}
	}

	public func step(by months: Int) async {
		let next = month.adding(months: months)
		await show(next, selecting: Month(date: today) == next ? today : Self.cells(of: next).first { $0.isInMonth }?.id ?? selected)
	}

	public func goToToday() async { await select(today) }

	/// Selecting a day in another month shows that month.
	public func select(_ date: String) async {
		guard let month = Month(date: date) else { return }
		if month == self.month {
			selected = date
		} else {
			await show(month, selecting: date)
		}
	}

	public func move(byDays days: Int) async {
		guard let from = CivilDate.date(selected), let to = Calendar.current.civil.date(byAdding: .day, value: days, to: from) else { return }
		await select(CivilDate.text(to))
	}

	/// The month changes once its days are in, as one change. A slow answer to an earlier ask is dropped.
	private func show(_ month: Month, selecting date: String) async {
		asked += 1
		let ask = asked
		let today = today
		let loaded = await workspace.report { try await $0.billsCalendar(month, today: today) }
		guard ask == asked, let loaded else { return }
		take(loaded)
		selected = date
	}

	private func take(_ loaded: BillsCalendar) {
		month = loaded.month
		days = Dictionary(loaded.days.map { ($0.date, $0) }, uniquingKeysWith: { first, _ in first })
		hasLoaded = true
		failure = nil
	}

	public func day(_ date: String) -> CalendarDay? { days[date] }
	public var isMonthEmpty: Bool { days.isEmpty }
	public var weeks: [[Cell]] {
		let cells = Self.cells(of: month)
		return stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<$0 + 7]) }
	}

	public static func weekdays(calendar: Calendar = .current) -> [(short: String, full: String)] {
		let start = DatePreferences.weekStart.firstWeekday(system: calendar.firstWeekday) - 1
		return (0..<7).map { (calendar.shortStandaloneWeekdaySymbols[(start + $0) % 7], calendar.standaloneWeekdaySymbols[(start + $0) % 7]) }
	}

	/// The month's own weeks, whole, on the first weekday the person chose.
	static func cells(of month: Month, calendar: Calendar = .current, firstWeekday: Int? = nil) -> [Cell] {
		let civil = calendar.civil
		guard let first = civil.date(from: DateComponents(year: Int(month.year), month: Int(month.month), day: 1, hour: 12)),
			let length = civil.range(of: .day, in: .month, for: first)?.count
		else { return [] }
		let start = firstWeekday ?? DatePreferences.weekStart.firstWeekday(system: calendar.firstWeekday)
		let lead = (civil.component(.weekday, from: first) - start + 7) % 7
		let count = (lead + length + 6) / 7 * 7
		return (0..<count).compactMap { offset in
			civil.date(byAdding: .day, value: offset - lead, to: first).map { date in
				Cell(id: CivilDate.text(date), day: civil.component(.day, from: date), isInMonth: (lead..<lead + length).contains(offset))
			}
		}
	}
}
