import Foundation
import VeritasCore

/// A card's kind: Veritas's own five, then Actual's widget types by the `type`
/// it stores (`dashboard/app.ts`).
public enum WidgetKind: String, CaseIterable, Hashable, Sendable {
	case moneyWent = "veritas/money-went"
	case netProfit = "veritas/net-profit"
	case debtPaydown = "veritas/debt-paydown"
	case bills = "veritas/bills"
	case goals = "veritas/goals"
	case netWorth = "net-worth-card"
	case cashFlow = "cash-flow-card"
	case spending = "spending-card"
	case budgetAnalysis = "budget-analysis-card"
	case customReport = "custom-report"
	case crossover = "crossover-card"
	case markdown = "markdown-card"
	case summary = "summary-card"
	case calendar = "calendar-card"
	case formula = "formula-card"
	case sankey = "sankey-card"
	case balanceForecast = "balance-forecast-card"
	case ageOfMoney = "age-of-money-card"
	case monteCarlo = "monte-carlo-card"

	/// Veritas's own cards, which Actual never sees.
	public var isOwn: Bool { rawValue.hasPrefix("veritas/") }

	/// Bills and goals are about now, so the period is only on the other three (RC-8.2, RC-9.4).
	public var hasPeriod: Bool {
		switch self {
		case .moneyWent, .netProfit, .debtPaydown: true
		default: false
		}
	}

	public var title: String {
		switch self {
		case .moneyWent: "Where your money went"
		case .netProfit: "Net profit"
		case .debtPaydown: "Debt paydown"
		case .bills: "Bills this month"
		case .goals: "Goals progress"
		case .netWorth: "Net worth"
		case .cashFlow: "Cash flow"
		case .spending: "Monthly spending"
		case .budgetAnalysis: "Budget analysis"
		case .customReport: "Custom report"
		case .crossover: "Crossover point"
		case .markdown: "Text"
		case .summary: "Summary"
		case .calendar: "Calendar"
		case .formula: "Formula"
		case .sankey: "Money flow by envelope"
		case .balanceForecast: "Balance with bills"
		case .ageOfMoney: "Age of money"
		case .monteCarlo: "Monte Carlo analysis"
		}
	}

	/// What Actual gives a new widget (`Overview.tsx` `onAddWidget`).
	public var defaultSize: (width: Int64, height: Int64) {
		switch self {
		case .moneyWent, .netProfit, .debtPaydown, .spending, .sankey: (4, 3)
		case .bills, .goals: (6, 2)
		default: (4, 2)
		}
	}

	/// The smallest frame Actual's grid allows (`Overview.tsx`), which the core enforces too.
	public var minimumSize: (width: Int64, height: Int64) {
		let width: Int64 = switch self {
		case .moneyWent: 4
		case .formula: 1
		case .customReport, .markdown, .cashFlow, .summary: 2
		default: 3
		}
		let height: Int64 = switch self {
		case .customReport, .markdown, .formula: 1
		case .sankey, .moneyWent, .netProfit, .debtPaydown: 3
		default: 2
		}
		return (width, height)
	}

	/// Kinds with a mode picker, and the modes Actual stores for each.
	public var modes: [(id: String, title: String)] {
		switch self {
		case .netWorth: [("trend", "Trend"), ("stacked", "By account")]
		case .spending: [("single-month", "Compare two months"), ("average", "Against the average"), ("budget", "Against the budget")]
		case .sankey: [("spent", "Categorized"), ("budgeted", "Budgeted")]
		default: []
		}
	}
}

/// Actual's `timeFrame` modes.
public enum TimeFrameMode: String, CaseIterable, Hashable, Sendable {
	case slidingWindow = "sliding-window"
	case fixed = "static"
	case full
	case yearToDate
	case lastYear
	case lastMonth
	case priorYearToDate
	case currentQuarter
	case previousQuarter

	public var title: String {
		switch self {
		case .slidingWindow: "Last months"
		case .fixed: "Fixed months"
		case .full: "All time"
		case .yearToDate: "Year to date"
		case .lastYear: "Last year"
		case .lastMonth: "Last month"
		case .priorYearToDate: "Last year to date"
		case .currentQuarter: "This quarter"
		case .previousQuarter: "Last quarter"
		}
	}
}

extension WidgetTimeFrame {
	public init(mode: TimeFrameMode, start: Month, end: Month) {
		self.init(mode: mode.rawValue, start: String(start.firstDay.prefix(7)), end: String(end.firstDay.prefix(7)))
	}

	public var frameMode: TimeFrameMode { TimeFrameMode(rawValue: mode) ?? .slidingWindow }
	public var startMonth: Month? { Month(date: start) }
	public var endMonth: Month? { Month(date: end) }
}

public enum SummaryKind: String, CaseIterable, Hashable, Sendable {
	case sum
	case avgPerMonth
	case avgPerYear
	case avgPerTransact
	case percentage

	public var title: String {
		switch self {
		case .sum: "Total"
		case .avgPerMonth: "Average per month"
		case .avgPerYear: "Average per year"
		case .avgPerTransact: "Average per transaction"
		case .percentage: "Percentage"
		}
	}
}

extension WidgetConfig {
	public static let empty = WidgetConfig(name: nil, timeFrame: nil, conditions: [], conditionsOr: false, mode: nil, summary: nil, content: nil, textAlign: nil, formula: nil, reportId: nil)

	public static func showing(report id: String) -> WidgetConfig {
		var config = empty
		config.reportId = id
		return config
	}

	public var summaryKind: SummaryKind {
		get { summary.flatMap(SummaryKind.init(rawValue:)) ?? .sum }
		set { summary = newValue.rawValue }
	}
}


/// A summary card's figure, as large as the card allows.
public enum SummaryCardFigure: Hashable, Sendable {
	case money(Int64)
	case percent(Double)
	/// A NaN or infinite result, such as a percentage of nothing. Drawn blank.
	case undefined

	public var isNegative: Bool {
		switch self {
		case .money(let value): value < 0
		case .percent(let value): value < 0
		case .undefined: false
		}
	}

	/// The summary card's value is unrounded and can be NaN or infinite, as in
	/// Actual; it's rounded here only to be shown.
	public init(summary value: Double, percentage: Bool) {
		if !value.isFinite {
			self = .undefined
		} else if percentage {
			self = .percent(value)
		} else {
			self = .money(Int64(value.rounded()))
		}
	}
}

public struct DashboardCard: Identifiable, Hashable, Sendable {
	public let id: String
	/// `nil` for a type Veritas doesn't know, which `rawKind` names.
	public let kind: WidgetKind?
	public let rawKind: String
	public var x: Int64
	public var y: Int64
	public var width: Int64
	public var height: Int64
	public var config: WidgetConfig
	/// The core's view of the card, drawn as it comes (D73).
	public var content: WidgetView
	/// The core's minimum for the type; `nil` falls back to Actual's table.
	public var minimum: (width: Int64, height: Int64)?
	/// Actual stores a custom report here and Veritas shows its native card
	/// (MIG-3.4), so the card offers Revert.
	public var upgraded: Bool
	/// "This report changed in Actual, so we're showing Actual's version again." (MIG-3.6)
	public var notice: String?
	/// What the editor offers for one of Actual's cards. `nil` for Veritas's own.
	public var controls: WidgetControls?

	public init(
		id: String, kind: WidgetKind?, rawKind: String, x: Int64, y: Int64, width: Int64, height: Int64,
		config: WidgetConfig, content: WidgetView, minimum: (width: Int64, height: Int64)? = nil,
		upgraded: Bool = false, notice: String? = nil, controls: WidgetControls? = nil
	) {
		self.id = id
		self.kind = kind
		self.rawKind = rawKind
		self.x = x
		self.y = y
		self.width = width
		self.height = height
		self.config = config
		self.content = content
		self.minimum = minimum
		self.upgraded = upgraded
		self.notice = notice
		self.controls = controls
	}

	public var minimumSize: (width: Int64, height: Int64) { minimum ?? kind?.minimumSize ?? (1, 1) }

	public static func == (lhs: DashboardCard, rhs: DashboardCard) -> Bool {
		lhs.id == rhs.id && lhs.rawKind == rhs.rawKind && (lhs.x, lhs.y, lhs.width, lhs.height) == (rhs.x, rhs.y, rhs.width, rhs.height)
			&& lhs.config == rhs.config && lhs.content == rhs.content && lhs.upgraded == rhs.upgraded && lhs.notice == rhs.notice && lhs.controls == rhs.controls
	}

	public func hash(into hasher: inout Hasher) {
		hasher.combine(id)
		hasher.combine(x)
		hasher.combine(y)
		hasher.combine(width)
		hasher.combine(height)
	}

	public var isFiltered: Bool { !config.conditions.isEmpty }

	/// ST-10.10: the user's name, else Actual's title in sentence case. A
	/// formula card set to hide its title shows none, as in Actual.
	public var title: String? {
		if case .formula(_, _, false, _, _) = content { return nil }
		if let name = config.name, !name.isEmpty { return name }
		if case .customReport(let report) = content, !report.settings.name.isEmpty { return report.settings.name }
		if kind == .markdown { return nil }
		if kind == .netWorth, isFiltered { return "Balance of matching rows" }
		return kind?.title ?? rawKind
	}

	/// The months the card covers, when it has a range.
	public var range: ReportPeriod? {
		func period(_ first: String, _ last: String) -> ReportPeriod? {
			guard let first = Month(date: first), let last = Month(date: last) else { return nil }
			return ReportPeriod(first: first, last: last)
		}
		switch content {
		case .netWorth(let range, _, _, _, _, _, _, _, _, _), .cashFlow(let range, _, _, _), .balanceForecast(let range, _, _, _, _, _, _, _, _, _, _, _, _):
			return period(range.start, range.end)
		case .sankey(_, let first, let last, _, _, _, _):
			return ReportPeriod(first: first, last: last)
		case .summary(let start, let end, _, _, _), .ageOfMoney(let start, let end, _, _, _, _, _), .budgetAnalysis(let start, let end, _, _, _, _, _):
			return period(start, end)
		case .crossover(let start, let end, _, _, _, _, _, _, _, _, _, _, _):
			return ReportPeriod(first: start, last: end)
		case .calendar(let months):
			guard let first = months.first, let last = months.last else { return nil }
			return period(first.start, last.end)
		default:
			return nil
		}
	}

	/// The line under the title: the range, or what the spending card compares.
	public var subtitle: String? {
		if case .balanceForecast(let range, _, _, _, _, _, _, _, _, _, true, _, _) = content {
			return CardWords.fromToday(range)
		}
		guard case .spending(let mode, let compare, let compareTo, let averageFirst, let averageLast, _, _, _) = content else { return range?.title }
		let shown = ReportPeriod.monthYear(compare)
		switch mode {
		case .singleMonth:
			return "Compare \(shown) to \(ReportPeriod.monthYear(compareTo))"
		case .budget:
			return "Compare \(shown) to budgeted"
		case .average:
			guard let averageFirst, let averageLast else { return "Compare \(shown) to average" }
			return "Compare \(shown) to the average of \(ReportPeriod(first: averageFirst, last: averageLast).title)"
		}
	}

	/// The summary card's figure, `nil` for every other card.
	public var summaryFigure: SummaryCardFigure? {
		guard case .summary(_, _, let value, _, _) = content else { return nil }
		return SummaryCardFigure(summary: value, percentage: config.summaryKind == .percentage)
	}
}

public struct DashboardSheet: Identifiable, Hashable, Sendable {
	public static let columns: Int64 = 12

	public let id: String
	public var name: String
	public var cards: [DashboardCard]

	public init(id: String, name: String, cards: [DashboardCard]) {
		self.id = id
		self.name = name
		self.cards = cards
	}

	/// Each card's row as Actual's grid draws it. react-grid-layout compacts
	/// vertically (Actual's Overview sets no compact type, so the default
	/// applies): in row-then-column order, each card rises in its own columns
	/// until it meets a card already placed above it.
	public var rows: [String: Int64] {
		var placed: [(x: Int64, width: Int64, bottom: Int64)] = []
		var rows: [String: Int64] = [:]
		for card in compactionOrder {
			let row = placed
				.filter { $0.x < card.x + card.width && card.x < $0.x + $0.width }
				.map(\.bottom)
				.max() ?? 0
			rows[card.id] = row
			placed.append((card.x, card.width, row + card.height))
		}
		return rows
	}

	/// Move ▸ Down as it survives compaction: the card goes just under the next
	/// card that shares its columns, which then rises into its place. `nil`
	/// when nothing below shares its columns.
	public func placementDown(_ card: DashboardCard) -> (id: String, y: Int64)? {
		let order = compactionOrder
		guard let index = order.firstIndex(where: { $0.id == card.id }),
			let next = order[(index + 1)...].first(where: { Self.sharesColumns($0, card) })
		else { return nil }
		return (card.id, next.y + next.height)
	}

	/// Move ▸ Up: the card above that shares its columns goes just under this
	/// one, so this card rises into its place. `nil` when nothing is above.
	public func placementUp(_ card: DashboardCard) -> (id: String, y: Int64)? {
		let order = compactionOrder
		guard let index = order.firstIndex(where: { $0.id == card.id }),
			let previous = order[..<index].last(where: { Self.sharesColumns($0, card) })
		else { return nil }
		return (previous.id, card.y + card.height)
	}

	/// Where a new card of this size lands: the first gap that holds it without
	/// moving a card, reading across then down (design/layouts.md §17). Actual
	/// keeps no row above its first, so its cards never go above zero.
	public func firstGap(width: Int64, height: Int64, own: Bool) -> (x: Int64, y: Int64) {
		let settled = rows
		let top = own ? min(cards.map(\.y).min() ?? 0, 0) : 0
		let bottom = max(cards.map { $0.y + $0.height }.max() ?? 0, 0)
		var best: (x: Int64, y: Int64, row: Int64)?
		for y in top...max(bottom, top) {
			for x in 0...max(0, Self.columns - width) {
				let probe = DashboardCard(id: "", kind: nil, rawKind: "", x: x, y: y, width: width, height: height, config: .empty, content: .missingReport)
				guard !cards.contains(where: { Self.sharesColumns($0, probe) && $0.y < y + height && y < $0.y + $0.height }) else { continue }
				let after = DashboardSheet(id: id, name: name, cards: cards + [probe]).rows
				guard let row = after[""], settled.allSatisfy({ after[$0.key] == $0.value }) else { continue }
				if best.map({ row < $0.row }) ?? true { best = (x, y, row) }
			}
		}
		return best.map { ($0.x, $0.y) } ?? (0, bottom)
	}

	/// The page as a narrow window draws it: a card up to half the grid takes half
	/// the row and a wider one all of it, in reading order. The saved places are untouched.
	public var narrowed: DashboardSheet {
		let half = Self.columns / 2
		var next: Int64 = 0
		var cards: [DashboardCard] = []
		var isRightFree = false
		for card in readingOrder {
			var placed = card
			if card.width > half {
				(placed.x, placed.width) = (0, Self.columns)
				isRightFree = false
			} else {
				(placed.x, placed.width) = (isRightFree ? half : 0, half)
				isRightFree.toggle()
			}
			placed.y = next
			next += 1000
			cards.append(placed)
		}
		return DashboardSheet(id: id, name: name, cards: cards)
	}

	/// The cards in reading order.
	public var readingOrder: [DashboardCard] {
		let settled = rows
		return compactionOrder.sorted { (settled[$0.id] ?? 0, $0.x) < (settled[$1.id] ?? 0, $1.x) }
	}

	/// Row, then column, then the page's own order, as react-grid-layout's stable sort leaves ties.
	private var compactionOrder: [DashboardCard] {
		cards.enumerated()
			.sorted { ($0.element.y, $0.element.x, $0.offset) < ($1.element.y, $1.element.x, $1.offset) }
			.map(\.element)
	}

	private static func sharesColumns(_ a: DashboardCard, _ b: DashboardCard) -> Bool {
		a.x < b.x + b.width && b.x < a.x + a.width
	}
}

/// A custom report's settings with its filters, for the viewer and editor.
public struct ReportDraft: Hashable, Sendable {
	public var settings: CustomReportSettings

	public init(settings: CustomReportSettings) {
		self.settings = settings
	}

	public var conditions: [RuleCondition] {
		get { settings.conditions }
		set { settings.conditions = newValue }
	}

	public var conditionsOr: Bool {
		get { settings.conditionsOr }
		set { settings.conditionsOr = newValue }
	}

	/// A fixed range, written in the shape the report already stores:
	/// `YYYY-MM`, or whole dates when Actual saved those.
	public mutating func setFixedRange(first: Month, last: Month) {
		let period = ReportPeriod(first: first, last: last)
		let usesDays = settings.startDate.count > 7
		settings.dateStatic = true
		settings.startDate = usesDays ? period.first.firstDay : String(period.first.firstDay.prefix(7))
		settings.endDate = usesDays ? period.last.lastDay : String(period.last.firstDay.prefix(7))
	}

	public mutating func setLiveRange(_ name: String) {
		settings.dateStatic = false
		settings.dateRange = name
	}
}

extension DashboardSheet {
	public init(_ page: DashboardPage) {
		self.init(id: page.id, name: page.name, cards: page.widgets.map(DashboardCard.init))
	}
}

extension DashboardCard {
	public init(_ widget: DashboardWidget) {
		self.init(
			id: widget.id, kind: WidgetKind(rawValue: widget.kind), rawKind: widget.kind, x: widget.x, y: widget.y, width: widget.width, height: widget.height,
			config: widget.config, content: widget.view, minimum: (widget.minWidth, widget.minHeight),
			upgraded: widget.upgraded, notice: widget.notice, controls: widget.controls
		)
	}
}

extension DashboardCard {
	/// Whether clicking the card opens it full size, as Actual's cards open
	/// their report page. A text card, a deleted report, a card with a
	/// problem and a type Veritas doesn't know have nothing more to show.
	public var opensFullSize: Bool {
		switch content {
		case .markdown, .missingReport, .unknown, .problem: false
		default: true
		}
	}
}
