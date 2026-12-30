import AppKit
import Charts
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// An axis labels what fits its plot: months and quarters on round months counted from January,
/// weeks, days and years stepping from the first, every label inside the plot and at least 8 pt
/// from the next.
@MainActor
@Suite(.serialized, .processGlobals)
struct MonthAxisTests {
	nonisolated static func months(from first: Month, count: Int, every step: Int = 1) -> [Month] {
		(0..<count).map { first.adding(months: $0 * step) }
	}

	static func plan(_ months: [Month], plot: CGFloat?) -> [String] {
		let headings = ReportPeriod.headings(months)
		return AxisLabelPlan.shown(headings, widths: headings.map(AxisLabelWidth.caption), rhythm: .months(months), plot: plot).map { headings[$0] }
	}

	static func plan(_ keys: [String], unit: ReportIntervalUnit, plot: CGFloat?) -> [String] {
		let headings = ReportPeriod.intervals(keys, unit: unit)
		return AxisLabelPlan.shown(headings, widths: headings.map(AxisLabelWidth.caption), rhythm: AxisRhythm(unit: unit, intervals: keys), plot: plot).map { headings[$0] }
	}

	nonisolated static func monthKeys(_ months: [Month]) -> [String] {
		months.map { String(format: "%04d-%02d", $0.year, $0.month) }
	}

	nonisolated static func dayKeys(from first: String, count: Int, every step: Int) -> [String] {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = TimeZone(identifier: "UTC")!
		let formatter = DateFormatter()
		formatter.calendar = calendar
		formatter.timeZone = calendar.timeZone
		formatter.dateFormat = "yyyy-MM-dd"
		let start = formatter.date(from: first)!
		return (0..<count).map { formatter.string(from: calendar.date(byAdding: .day, value: $0 * step, to: start)!) }
	}

	nonisolated static func yearKeys(from first: Int, count: Int) -> [String] {
		(0..<count).map { String(first + $0) }
	}

	// MARK: Where labels land with room to spare

	@Test func twelveMonthsInOneYearShowEveryMonth() {
		let months = Self.months(from: Month(year: 2026, month: 1), count: 12)
		#expect(Self.plan(months, plot: 2000) == ReportPeriod.headings(months))
	}

	@Test func twelveMonthsAcrossAYearEndShowEverySecondMonthFromJanuary() {
		let fromJuly = Self.months(from: Month(year: 2025, month: 7), count: 12)
		#expect(Self.plan(fromJuly, plot: 2000) == ["Jul 2025", "Sep 2025", "Nov 2025", "Jan 2026", "Mar 2026", "May 2026"])
		let fromAugust = Self.months(from: Month(year: 2025, month: 8), count: 12)
		#expect(Self.plan(fromAugust, plot: 2000) == ["Sep 2025", "Nov 2025", "Jan 2026", "Mar 2026", "May 2026", "Jul 2026"], "the first month goes without a label")
	}

	@Test func twentyFourMonthsShowJanuaryAndJuly() {
		let months = Self.months(from: Month(year: 2025, month: 7), count: 24)
		#expect(Self.plan(months, plot: 2000) == ["Jul 2025", "Jan 2026", "Jul 2026", "Jan 2027"])
		#expect(Self.plan(months, plot: nil) == ["Jul 2025", "Jan 2026", "Jul 2026", "Jan 2027"], "before the plot is measured, the count alone decides")
	}

	@Test func sixtyMonthsShowEachJanuary() {
		let months = Self.months(from: Month(year: 2022, month: 3), count: 60)
		#expect(Self.plan(months, plot: 2000) == ["Jan 2023", "Jan 2024", "Jan 2025", "Jan 2026", "Jan 2027"])
	}

	@Test func longStepsLandOnYearsThatDivideByTwoOrFive() {
		let months = Self.months(from: Month(year: 2017, month: 1), count: 120)
		#expect(Self.plan(months, plot: 340) == ["Jan 2018", "Jan 2020", "Jan 2022", "Jan 2024", "Jan 2026"])
		#expect(Self.plan(months, plot: 200) == ["Jan 2020", "Jan 2025"])
	}

	@Test func quartersLandOnRoundMonths() {
		let keys = Self.monthKeys(Self.months(from: Month(year: 2025, month: 7), count: 8, every: 3))
		#expect(Self.plan(keys, unit: .quarterly, plot: 2000) == ["Q3 2025", "Q1 2026", "Q3 2026", "Q1 2027"])
	}

	@Test func weeksStepFromTheFirst() {
		let keys = Self.dayKeys(from: "2026-01-06", count: 12, every: 7)
		#expect(AxisRhythm(unit: .weekly, intervals: keys) == .plain)
		let headings = ReportPeriod.intervals(keys, unit: .weekly)
		#expect(Self.plan(keys, unit: .weekly, plot: 2000) == stride(from: 0, to: 12, by: 2).map { headings[$0] })
	}

	@Test func twelveYearsOnANarrowCardLeaveRoomBetween() {
		let keys = Self.yearKeys(from: 2015, count: 12)
		#expect(Self.plan(keys, unit: .yearly, plot: 2000) == keys, "with room, every year")
		let shown = Self.plan(keys, unit: .yearly, plot: 260)
		#expect(shown.count < 12, "four digits a year don't fit twelve times in 260 pt")
		Self.expectApart(keys, unit: .yearly, plot: 260)
	}

	@Test func thirtyOneDaysWithAYearKeepTheLastLabelInside() {
		let keys = Self.dayKeys(from: "2025-12-10", count: 31, every: 1)
		#expect(ReportPeriod.intervals(keys, unit: .daily).first == DatePreferences.text(civil: "2025-12-10"), "the headings carry the year")
		for plot: CGFloat in [180, 260, 378, 600] {
			Self.expectApart(keys, unit: .daily, plot: plot)
		}
	}

	/// The plan's own picks at a plot width: inside it, and 8 pt apart by the widths it measured.
	static func expectApart(_ keys: [String], unit: ReportIntervalUnit, plot: CGFloat, sourceLocation: SourceLocation = #_sourceLocation) {
		let headings = ReportPeriod.intervals(keys, unit: unit)
		let widths = headings.map(AxisLabelWidth.caption)
		let picks = AxisLabelPlan.shown(headings, widths: widths, rhythm: AxisRhythm(unit: unit, intervals: keys), plot: plot)
		#expect(!picks.isEmpty, "\(keys.count) at \(Int(plot)) pt labels something", sourceLocation: sourceLocation)
		let band = plot / CGFloat(keys.count)
		let edges = picks.map { ((CGFloat($0) + 0.5) * band - widths[$0] / 2, (CGFloat($0) + 0.5) * band + widths[$0] / 2) }
		for (left, right) in edges {
			#expect(left >= 0 && right <= plot, "\(keys.count) at \(Int(plot)) pt: \(left)...\(right)", sourceLocation: sourceLocation)
		}
		for (left, right) in zip(edges, edges.dropFirst()) {
			#expect(right.0 - left.1 >= AxisLabelPlan.gap, "\(keys.count) at \(Int(plot)) pt", sourceLocation: sourceLocation)
		}
	}

	// MARK: Never a blank axis

	nonisolated static let blankDays: [(CGFloat, [Int])] = [
		(203, [6] + Array(52...61)),
		(175, [6] + Array(51...63)),
		(121, [2, 7] + Array(58...69)),
	]

	@Test(arguments: blankDays)
	func daysWithAYearThatOnceLeftTheAxisBlank(plot: CGFloat, counts: [Int]) {
		for count in counts {
			Self.expectApart(Self.dayKeys(from: "2025-12-10", count: count, every: 1), unit: .daily, plot: plot)
		}
	}

	@Test func shortDaysAndWeeksThatOnceLeftTheAxisBlank() {
		let weeks = Self.dayKeys(from: "2026-06-10", count: 6, every: 7)
		#expect(ReportPeriod.intervals(weeks, unit: .weekly).allSatisfy { !$0.contains("2026") }, "short labels without the year")
		Self.expectApart(weeks, unit: .weekly, plot: 102)
		for count in 50...61 {
			Self.expectApart(Self.dayKeys(from: "2026-06-10", count: count, every: 1), unit: .daily, plot: 102)
		}
	}

	@Test func sixtyMonthsFromJanuaryThatOnceLeftTheAxisBlank() {
		let keys = Self.monthKeys(Self.months(from: Month(year: 2026, month: 1), count: 60))
		for plot in 123...147 {
			Self.expectApart(keys, unit: .monthly, plot: CGFloat(plot))
		}
	}

	@Test func agesThatNeverDivideCountFromTheFirst() {
		let whole = (45...74).map(Double.init)
		#expect(labelledAges(whole) == [45, 50, 55, 60, 65, 70])
		let halves = whole.map { $0 + 0.5 }
		#expect(labelledAges(halves) == [45.5, 50.5, 55.5, 60.5, 65.5, 70.5])
	}

	// MARK: Drawn in a window

	@MainActor final class Frames {
		var all: [String: CGRect] = [:]
		var picture: AxisInk?
	}

	typealias Page = CustomReportCardRoomTests.Page

	/// A month axis label as `monthAxis` draws it.
	static func caption(_ heading: String) -> AnyView {
		AnyView(Text(heading).font(.text(.caption)).foregroundStyle(.textTertiary).fixedSize())
	}

	/// The labels the plan picks at the plot width the chart reported, drawn as planned: each one's
	/// ink where the same text drawn alone puts it, centred under its category, and no other ink
	/// under the plot. The plan's own tests cover that those places are inside the plot and apart.
	static func expectDrawnAsPlanned(
		_ frames: Frames, plot key: String, headings: [String], widths: [CGFloat], rhythm: AxisRhythm, lines: (Int) -> [AnyView], _ label: String,
		sourceLocation: SourceLocation = #_sourceLocation
	) throws {
		let plot = try #require(frames.all[key], "\(label): the plot reported its frame", sourceLocation: sourceLocation)
		let picks = AxisLabelPlan.shown(headings, widths: widths, rhythm: rhythm, plot: plot.width)
		try #require(!picks.isEmpty, "\(label): a \(Int(plot.width)) pt plot labels something", sourceLocation: sourceLocation)
		let picture = try #require(frames.picture, sourceLocation: sourceLocation)
		let faults = try picture.faults(plot: plot, count: headings.count, labels: picks.map { AxisInk.Label(index: $0, width: widths[$0], lines: lines($0)) })
		#expect(faults.isEmpty, "\(label): \(faults)", sourceLocation: sourceLocation)
	}

	static func draw(_ view: some View, size: CGSize, until key: String) async throws -> Frames {
		let frames = Frames()
		let host = NSHostingView(rootView: view
			.frame(width: size.width, height: size.height)
			.environment(\.frameReported) { id, rect in frames.all[id] = rect }
			.background(.surfaceWindow))
		host.frame.size = size
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.appearance = NSAppearance(named: .aqua)
		window.contentView = host
		defer { window.close() }
		for _ in 0..<100 where frames.all[key] == nil {
			host.layoutSubtreeIfNeeded()
			try await Task.sleep(for: .milliseconds(20))
		}
		for _ in 0..<5 {
			host.layoutSubtreeIfNeeded()
			try await Task.sleep(for: .milliseconds(40))
		}
		try #require(frames.all[key] != nil, "the chart draws at \(size)")
		frames.picture = AxisInk(try AxisInk.picture(host), width: size.width)
		return frames
	}

	static func report(_ keys: [String], unit: ReportIntervalUnit) -> CustomReportView {
		let balances = { (amount: Int64) in
			CustomReportBalances(totalAssets: 0, totalDebts: amount, netAssets: 0, netDebts: amount, totalTotals: amount)
		}
		let start = { (key: String) in key.count == 4 ? "\(key)-01-01" : key.count == 7 ? "\(key)-01" : key }
		let cell = { (key: String, amount: Int64) in
			CustomReportCell(interval: key, start: start(key), end: start(key), amount: amount, balances: balances(amount), change: 0)
		}
		let groups = ["Groceries", "Dining out"].enumerated().map { place, name in
			let amounts = keys.indices.map { -Int64(20_000 * (place + 1) + 700 * ($0 % 5)) }
			return CustomReportGroup(
				id: name.lowercased(), name: name, uncategorized: nil, amount: amounts.reduce(0, +), balances: balances(amounts.reduce(0, +)),
				intervals: zip(keys, amounts).map { cell($0, $1) }
			)
		}
		let intervals = keys.indices.map { index in
			CustomReportInterval(
				interval: cell(keys[index], groups.reduce(0) { $0 + $1.intervals[index].amount }),
				stacked: groups.map { StackedAmount(key: $0.id, amount: $0.intervals[index].amount) }
			)
		}
		let total = groups.reduce(0) { $0 + $1.amount }
		var settings = StubReports.settings(id: "axis", name: "Spending by envelope", groupBy: .category, totalMode: false, graph: "LineGraph")
		settings.interval = unit
		return CustomReportView(
			settings: settings,
			data: CustomReportData(start: start(keys[0]), end: start(keys[keys.count - 1]), groups: groups, intervals: intervals, total: total, totals: balances(total)),
			problem: nil
		)
	}

	static func card(_ keys: [String], unit: ReportIntervalUnit, columns: Int64, page: Page) async throws -> Frames {
		let card = DashboardCard(
			id: "axis", kind: .customReport, rawKind: "custom-report", x: 0, y: 0, width: columns, height: 2, config: .empty,
			content: .customReport(report: report(keys, unit: unit))
		)
		let size = CGSize(width: CGFloat(columns) * page.column + CGFloat(columns - 1) * DashboardGrid.gap, height: DashboardGrid.height(2))
		return try await draw(DashboardCardFace(card: card, format: MoneyFormat(currencySymbol: "$")), size: size, until: "customReport.plot")
	}

	static func expectCard(_ keys: [String], unit: ReportIntervalUnit, columns: Int64, page: Page, sourceLocation: SourceLocation = #_sourceLocation) async throws {
		let frames = try await card(keys, unit: unit, columns: columns, page: page)
		let headings = ReportPeriod.intervals(keys, unit: unit)
		try expectDrawnAsPlanned(
			frames, plot: "customReport.plot", headings: headings, widths: headings.map(AxisLabelWidth.caption),
			rhythm: AxisRhythm(unit: unit, intervals: keys), lines: { [caption(headings[$0])] },
			"\(keys.count) \(unit) on \(columns) columns, \(page) page", sourceLocation: sourceLocation
		)
	}

	@Test(arguments: [6, 12, 24], [Int64(2), 3, 4, 6])
	func monthsOnACard(count: Int, columns: Int64) async throws {
		let keys = Self.monthKeys(Self.months(from: Month(year: 2026, month: 12).adding(months: -count), count: count))
		for page in Page.allCases {
			try await Self.expectCard(keys, unit: .monthly, columns: columns, page: page)
		}
	}

	@Test(arguments: [Int64(2), 3, 4])
	func twelveYearsOnANarrowCard(columns: Int64) async throws {
		for page in Page.allCases {
			try await Self.expectCard(Self.yearKeys(from: 2015, count: 12), unit: .yearly, columns: columns, page: page)
		}
	}

	@Test(arguments: [Int64(2), 3, 4, 6])
	func thirtyOneDaysWithAYearOnACard(columns: Int64) async throws {
		for page in Page.allCases {
			try await Self.expectCard(Self.dayKeys(from: "2025-12-10", count: 31, every: 1), unit: .daily, columns: columns, page: page)
		}
	}

	/// A custom report's own page beside its legend in the narrowest window leaves the chart about 378 pt.
	@Test(arguments: [
		("6 weeks", ReportIntervalUnit.weekly, "2025-12-01", 6, 7), ("12 weeks", .weekly, "2025-11-10", 12, 7),
		("60 days", .daily, "2025-11-10", 60, 1), ("31 days", .daily, "2025-12-10", 31, 1)
	])
	func aReportPageBesideItsLegend(name: String, unit: ReportIntervalUnit, first: String, count: Int, step: Int) async throws {
		let keys = Self.dayKeys(from: first, count: count, every: step)
		let view = Self.report(keys, unit: unit)
		let data = try #require(view.data)
		let frames = try await Self.draw(
			CustomReportChart(data: data, settings: view.settings, format: MoneyFormat(currencySymbol: "$"), expanded: true),
			size: CGSize(width: 378, height: 300), until: "customReport.plot"
		)
		let headings = ReportPeriod.intervals(keys, unit: unit)
		#expect(headings.first == DatePreferences.text(civil: first), "\(name): the headings carry the year")
		try Self.expectDrawnAsPlanned(
			frames, plot: "customReport.plot", headings: headings, widths: headings.map(AxisLabelWidth.caption),
			rhythm: AxisRhythm(unit: unit, intervals: keys), lines: { [Self.caption(headings[$0])] }, "\(name) at 378 pt"
		)
	}

	/// The standard reports' net worth chart, with amounts down the side, on the narrowest page and a wide one.
	@Test(arguments: [12, 24, 60], [true, false])
	func aStandardReportsMonths(count: Int, narrow: Bool) async throws {
		let width = narrow ? PageMinimumWidthTests.available - 2 * Spacing.s5 : 900
		let months = Self.months(from: Month(year: 2025, month: 7), count: count)
		let headings = ReportPeriod.headings(months)
		let frames = try await Self.draw(AxisProbe(headings: headings, months: months), size: CGSize(width: width, height: 260), until: "probe.plot")
		try Self.expectDrawnAsPlanned(
			frames, plot: "probe.plot", headings: headings, widths: headings.map(AxisLabelWidth.caption),
			rhythm: .months(months), lines: { [Self.caption(headings[$0])] }, "\(count) months at \(Int(width)) pt"
		)
	}

	private struct AxisProbe: View {
		let headings: [String]
		let months: [Month]
		@State private var plot: CGFloat?

		var body: some View {
			Card {
				Chart(headings.indices, id: \.self) { index in
					LineMark(x: .value("Month", headings[index]), y: .value("Net worth", Double(index) * 1_000_000))
				}
				.chartXAxis { monthAxis(headings, rhythm: .months(months), plot: plot) }
				.chartYAxis { moneyAxis(MoneyFormat()) }
				.plotWidth($plot, reportedAs: "probe.plot")
				.frame(height: 220)
			}
		}
	}

	/// Net profit prints each labelled month's figure under it, so the wider of the two is what must fit.
	@Test(arguments: [6, 12, 24], [true, false])
	func netProfitsMonthsAndFigures(count: Int, narrow: Bool) async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let model = NetProfitModel(workspace: workspace, thisMonth: ReportLayoutTests.november)
		await model.setCustom(first: ReportLayoutTests.november.adding(months: 1 - count), last: ReportLayoutTests.november)
		let columns = try #require(model.report?.months)
		#expect(columns.count == count)
		let width = narrow ? ReportLayoutTests.narrowest : ReportLayoutTests.fullScreen
		let frames = try await Self.draw(NetProfitChart(model: model), size: CGSize(width: width - 2 * Spacing.s5, height: 280), until: "netProfit.plot")
		let headings = columns.map(model.heading)
		try Self.expectDrawnAsPlanned(
			frames, plot: "netProfit.plot", headings: headings,
			widths: columns.map { NetProfitChart.labelWidth(model.heading($0), net: $0.netProfit.total, format: model.format) },
			rhythm: AxisRhythm(columns.map(\.month)),
			lines: { index in
				let net = columns[index].netProfit.total
				return [
					AnyView(Text(headings[index]).font(.text(.caption)).foregroundStyle(.textSecondary).fixedSize()),
					AnyView(Text(NetProfitChart.net(net, format: model.format)).font(.figures(.caption, weight: .semibold))
						.foregroundStyle(net < 0 ? Color.moneyOverspent : Color.textSecondary).fixedSize()),
				]
			},
			"net profit, \(count) months at \(Int(width)) pt"
		)
	}
}

/// Every count up to 400 at plot widths from 80 to 900 pt: when any one label fits, at least one
/// shows, each inside the plot and 8 pt from the next.
struct AxisLabelSweepTests {
	static let sweeps: [(String, String, ReportIntervalUnit)] = [
		("days with a year", "2025-12-10", .daily),
		("days in one year first", "2026-01-01", .daily),
		("weeks", "2026-01-06", .weekly),
		("months from January", "2026-01", .monthly),
		("months from July", "2025-07", .monthly),
		("quarters", "2026-01", .quarterly),
		("years", "1700", .yearly),
	]

	static let plots = Set(stride(from: CGFloat(80), through: 900, by: 11)).union([102, 121, 123, 135, 147, 175, 203]).sorted()

	@Test(arguments: sweeps)
	func everyCountAndWidthLabelsWhatFits(name: String, first: String, unit: ReportIntervalUnit) {
		var measured: [String: CGFloat] = [:]
		var failures: [String] = []
		for count in 1...400 {
			let keys = Self.keys(from: first, count: count, unit: unit)
			let headings = ReportPeriod.intervals(keys, unit: unit)
			let widths = headings.map { heading in
				if let width = measured[heading] { return width }
				let width = AxisLabelWidth.caption(heading)
				measured[heading] = width
				return width
			}
			let rhythm = AxisRhythm(unit: unit, intervals: keys)
			for plot in Self.plots {
				let band = plot / CGFloat(count)
				let edges = (0..<count).map { ((CGFloat($0) + 0.5) * band - widths[$0] / 2, (CGFloat($0) + 0.5) * band + widths[$0] / 2) }
				let picks = AxisLabelPlan.shown(headings, widths: widths, rhythm: rhythm, plot: plot)
				if picks.isEmpty, edges.contains(where: { $0.0 >= 0 && $0.1 <= plot }) { failures.append("\(count) at \(plot) pt: blank") }
				if picks.contains(where: { edges[$0].0 < 0 || edges[$0].1 > plot }) { failures.append("\(count) at \(plot) pt: outside") }
				for (left, right) in zip(picks, picks.dropFirst()) where edges[right].0 - edges[left].1 < AxisLabelPlan.gap - 0.001 {
					failures.append("\(count) at \(plot) pt: \(edges[right].0 - edges[left].1) pt apart")
				}
			}
		}
		#expect(failures.isEmpty, "\(name): \(failures.count) faults, first \(failures.prefix(8))")
	}

	static func keys(from first: String, count: Int, unit: ReportIntervalUnit) -> [String] {
		switch unit {
		case .daily: MonthAxisTests.dayKeys(from: first, count: count, every: 1)
		case .weekly: MonthAxisTests.dayKeys(from: first, count: count, every: 7)
		case .monthly, .quarterly:
			MonthAxisTests.monthKeys(MonthAxisTests.months(from: Month(date: first)!, count: count, every: unit == .quarterly ? 3 : 1))
		default: MonthAxisTests.yearKeys(from: Int(first)!, count: count)
		}
	}
}
