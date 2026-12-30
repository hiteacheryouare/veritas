import Charts
import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

struct WidgetBody: View {
	let card: DashboardCard
	let format: MoneyFormat
	/// Full size: axes and legends, as Actual's report page draws the card.
	var expanded = false

	var body: some View {
		switch card.content {
		case .summary:
			BigFigure(figure: card.summaryFigure ?? .undefined, format: format)
		case .formula(_, let value, _, let fontSize, let staticFontSize):
			FormulaFigure(value: value, fontSize: fontSize, staticFontSize: staticFontSize, format: format)
		case .netWorth(_, let interval, let points, _, _, _, _, _, _, let series):
			NetWorthChart(points: points, series: series, interval: interval, stacked: card.config.mode == "stacked", filtered: card.isFiltered, format: format, expanded: expanded)
		case .cashFlow(_, let income, let expense, _):
			PairBars(first: ("Money in", income, ColorToken.moneyIncomeFill), second: ("Money out", expense, ColorToken.chartExpense), format: format)
		case .spending(let mode, let compare, let compareTo, let averageFirst, let averageLast, let days, _, _):
			SpendingChart(points: SpendingPoint.all(days, mode: mode), names: CardWords.spendingLines(mode: mode, compare: compare, compareTo: compareTo, averageFirst: averageFirst, averageLast: averageLast), format: format, expanded: expanded)
		case .sankey(_, _, _, _, let showPercentages, let nodes, let links):
			SankeyCardCanvas(nodes: nodes, links: links, showPercentages: showPercentages, format: format)
		case .balanceForecast(_, let source, _, let zeroBased, let hasForecast, let points, let low, let scheduled, let filtered, let today, _, let lines, _):
			if hasForecast {
				VStack(alignment: .leading, spacing: Spacing.s1) {
					if !lines.isEmpty {
						ForecastLineSummary(lines: lines, format: format, expanded: expanded)
					}
					ForecastChart(points: points, low: low, lines: lines, today: today, zeroBased: zeroBased, format: format, expanded: expanded)
						.frame(maxHeight: .infinity)
					if lines.isEmpty {
						Text(CardWords.forecastFooter(source: source, scheduled: scheduled, filtered: filtered))
							.font(.text(.caption))
							.foregroundStyle(.textSecondary)
							.lineLimit(2)
					}
				}
			} else {
				Text(CardWords.noForecast)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.multilineTextAlignment(.center)
					.frame(maxWidth: .infinity, maxHeight: .infinity)
			}
		case .monteCarlo(_, _, _, _, let chart):
			MonteCarloChart(points: chart, format: format, expanded: expanded)
		case .customReport(let report):
			CustomReportCard(view: report, format: format)
		case .markdown(let text, _):
			ScrollView { MarkdownText(text: text) }
		case .calendar(let months):
			if expanded {
				VStack(alignment: .leading, spacing: Spacing.s2) {
					CalendarCardLegend.row
					ScrollView {
						VStack(alignment: .leading, spacing: Spacing.s4) {
							ForEach(months.reversed(), id: \.start) { month in
								Text(Month(date: month.start).map(ReportPeriod.monthYear) ?? month.start).font(.text(.body, weight: .semibold))
								CalendarGrid(month: month, format: format, cellHeight: 44)
							}
						}
					}
				}
			} else if let month = months.last {
				VStack(alignment: .leading, spacing: Spacing.s1) {
					CalendarGrid(month: month, format: format)
					CalendarCardLegend.row
				}
			}
		case .crossover(_, _, let points, let crossover, _, _, _, _, _, _, _, _, _):
			CrossoverChart(points: points, crossover: crossover, filtered: card.isFiltered, format: format, expanded: expanded)
		case .budgetAnalysis(_, _, let months, _, _, _, _):
			BudgetAnalysisChart(months: months, format: format, showsBalance: card.config.showBalance != false, expanded: expanded)
		case .ageOfMoney(_, _, let granularity, let points, _, _, _):
			Chart(Array(points.enumerated()), id: \.offset) { index, point in
				AreaMark(x: .value("Period", index), y: .value("Days", point.days))
					.interpolationMethod(.monotone)
					.foregroundStyle(Color.moneyAvailableFill.opacity(0.18))
					.accessibilityHidden(true)
				LineMark(x: .value("Period", index), y: .value("Days", point.days))
					.interpolationMethod(.monotone)
					.foregroundStyle(Color.moneyAvailable)
					.accessibilityLabel(CardWords.day(granularity == .monthly ? String(point.period.prefix(7)) : point.period))
					.accessibilityValue(CardWords.days(point.days))
			}
			.chartXAxis {
				if expanded { indexAxis(CardWords.agePeriods(points.map(\.period), granularity: granularity)) }
			}
			.chartYAxis {
				if expanded {
					AxisMarks(position: .leading) { value in
						AxisGridLine().foregroundStyle(Color.chartGrid)
						AxisValueLabel { if let days = value.as(Int.self) { Text("\(days)d").font(.figures(.caption)).foregroundStyle(.textTertiary) } }
					}
				}
			}
			.chartYScale(domain: .automatic(includesZero: true))
		case .missingReport:
			Text("This report was deleted.")
				.foregroundStyle(.textSecondary)
				.accessibilityIdentifier("card.missingReport")
		case .problem(let message):
			Text(message)
				.foregroundStyle(.textSecondary)
				.accessibilityIdentifier("card.problem")
		case .unknown, .moneyWent, .netProfit, .debtPaydown, .billsMonth, .goalsProgress:
			EmptyView()
		}
	}
}

/// A summary card's figure, up to the display size.
private struct BigFigure: View {
	let figure: SummaryCardFigure
	let format: MoneyFormat

	private var text: String {
		switch figure {
		case .money(let amount): format.amount(amount)
		case .percent(let value): (value / 100).formatted(.percent.precision(.fractionLength(0...1)))
		case .undefined: ""
		}
	}

	/// Zero is neutral; otherwise the sign picks the tone, as Actual's summary card does.
	private var tone: Color {
		switch figure {
		case .money(0), .undefined: Color.moneyNeutral
		case .percent(let value) where value == 0: Color.moneyNeutral
		default: figure.isNegative ? Color.moneyOverspent : Color.moneyAvailable
		}
	}

	/// Sized from the card, not the text, so cards of one size share one figure size.
	/// A figure longer than "−00,000.00" shrinks to fit.
	var body: some View {
		GeometryReader { proxy in
			let size = min(proxy.size.height * 0.6, proxy.size.width / (10 * 0.62), TextSize.display.rawValue)
			Text(text)
				.font(.system(size: max(size, 14), weight: .semibold, design: .rounded))
				.monospacedDigit()
				.lineLimit(1)
				.minimumScaleFactor(0.4)
				.foregroundStyle(tone)
				.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
		}
		.accessibilityElement(children: .combine)
		.accessibilityIdentifier("widget.figure")
	}
}

/// What the formula returns, with nothing added (ST-10.10). An error shows
/// Actual's own message in the error colour.
private struct FormulaFigure: View {
	let value: FormulaValue
	let fontSize: FormulaFontSize
	let staticFontSize: Double
	let format: MoneyFormat

	var body: some View {
		let shown = CardWords.formula(value, format: format)
		GeometryReader { proxy in
			let lines = shown.text.split(separator: "\n", omittingEmptySubsequences: false)
			let longest = CGFloat(max(lines.map(\.count).max() ?? 1, 1))
			let fitted = min(proxy.size.height * 0.85 / CGFloat(max(lines.count, 1)), proxy.size.width / (longest * 0.6), TextSize.display.rawValue)
			Text(shown.text)
				.font(.system(size: fontSize == .static ? staticFontSize : max(fitted, 12), weight: .semibold, design: .rounded))
				.monospacedDigit()
				.minimumScaleFactor(0.5)
				.foregroundStyle(shown.isError ? Color.moneyOverspent : Color.textPrimary)
				.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
		}
		.accessibilityElement(children: .combine)
		.accessibilityIdentifier("widget.figure")
	}
}

private struct PairBars: View {
	let first: (String, Int64, ColorToken)
	let second: (String, Int64, ColorToken)
	let format: MoneyFormat

	var body: some View {
		GeometryReader { proxy in
			let largest = CGFloat(max(abs(first.1), abs(second.1), 1))
			let room = max(proxy.size.height - 34, 10)
			HStack(alignment: .bottom, spacing: Spacing.s4) {
				bar(first, height: room * CGFloat(abs(first.1)) / largest)
				bar(second, height: room * CGFloat(abs(second.1)) / largest)
			}
			.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
		}
	}

	private func bar(_ item: (String, Int64, ColorToken), height: CGFloat) -> some View {
		VStack(spacing: Spacing.s1) {
			VStack(spacing: 0) {
				Text(item.0).font(.text(.caption)).foregroundStyle(.textSecondary)
				Text(format.amount(item.1)).font(.figures(.caption, weight: .semibold))
			}
			RoundedRectangle(cornerRadius: Radius.bar).fill(Color(item.2))
				.overlay { RoundedRectangle(cornerRadius: Radius.bar).strokeBorder(Color.chartEdge(item.2), lineWidth: 1) }
				.frame(width: 18, height: max(height, 2))
		}
		.accessibilityElement(children: .combine)
	}
}

/// X labels for a chart drawn by index: a handful of the periods' own labels.
func indexAxis(_ labels: [String]) -> some AxisContent {
	AxisMarks(values: .automatic(desiredCount: 6)) { value in
		AxisValueLabel {
			if let index = value.as(Int.self), labels.indices.contains(index) {
				Text(labels[index]).font(.figures(.caption)).foregroundStyle(.textTertiary)
			}
		}
	}
}

/// Every heading, or every second, fifth, tenth and so on from the first: at most 12 short headings
/// such as "Jun", or six with a year. Charts marks every category whatever values it's given, so a
/// heading without a label draws nothing.
@MainActor func monthAxis(_ headings: [String]) -> some AxisContent {
	let most = headings.allSatisfy { $0.count <= 4 } ? 12 : 6
	let every = [1, 2, 5, 10, 20, 50, 100].first { headings.count <= $0 * most } ?? headings.count / most + 1
	let shown = Set(headings.enumerated().filter { $0.offset % every == 0 }.map(\.element))
	return AxisMarks(values: headings) { value in
		if let heading = value.as(String.self), shown.contains(heading) {
			AxisValueLabel {
				Text(heading).font(.text(.caption)).foregroundStyle(.textTertiary).fixedSize()
					.reportsFrame("month.\(heading)")
			}
		}
	}
}

func moneyAxis(_ format: MoneyFormat) -> some AxisContent {
	AxisMarks(position: .leading) { value in
		AxisGridLine().foregroundStyle(Color.chartGrid)
		AxisValueLabel {
			if let amount = value.as(Double.self) {
				Text(format.axisLabel(amount)).font(.figures(.caption)).foregroundStyle(.textTertiary)
			}
		}
	}
}

/// A top-to-bottom gradient that turns from the positive tone to the
/// negative one where the value crosses zero.
private func zeroSplit(_ stop: Double, positive: Color, negative: Color) -> LinearGradient {
	LinearGradient(
		stops: [.init(color: positive, location: 0), .init(color: positive, location: stop), .init(color: negative, location: stop), .init(color: negative, location: 1)],
		startPoint: .top, endPoint: .bottom
	)
}

/// The net worth card: the trend line, or each account stacked, with the
/// hovered period's figures. Below zero the trend turns to the overspent
/// tone, as Actual's graph turns red under zero. Lines are smoothed as
/// Actual smooths them (monotone; Actual's basis for daily and weekly has
/// no Swift Charts counterpart, so those stay monotone too).
private struct NetWorthChart: View {
	let points: [NetWorthCardPoint]
	let series: [NetWorthCardSeries]
	let interval: NetWorthCardInterval
	let stacked: Bool
	let filtered: Bool
	let format: MoneyFormat
	var expanded = false
	@State private var selected: Int?
	@WithoutColor private var withoutColor

	private var values: [Double] { points.map { format.chartValue($0.netWorth) } }

	var body: some View {
		if !stacked {
			chart
		} else if expanded {
			let legend = ReportLegend(accounts: series)
			ViewThatFits(in: .horizontal) {
				HStack(alignment: .top, spacing: Spacing.s4) {
					chart.frame(minWidth: 360)
					legend.frame(minWidth: 0, maxWidth: 200).fixedSize(horizontal: true, vertical: false)
				}
				VStack(alignment: .leading, spacing: Spacing.s3) {
					chart
					legend.frame(height: 96)
				}
			}
		} else {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				chart
					.frame(minHeight: Self.leastChartHeight)
					.reportsFrame("widget.netWorth.chart")
				ChartLegendRow(entries: series.map { .init(title: $0.name, color: CardPalette.mark($0.color), isBar: true) }, scrollsPast: Self.legendHeight)
			}
		}
	}

	/// On a small stacked card the chart keeps this much, and a legend of many accounts scrolls in the rest.
	static let leastChartHeight: CGFloat = 64
	static let legendHeight: CGFloat = 44

	private var chart: some View {
		let domain = ZeroSplit.domain(values, includesZero: false)
		let baseline = ZeroSplit.baseline(in: domain)
		return Chart {
			if stacked {
				ForEach(series, id: \.accountId) { account in
					ForEach(Array(account.points.enumerated()), id: \.offset) { index, balance in
						AreaMark(x: .value("Period", index), y: .value("Balance", format.chartValue(balance)), stacking: .standard)
							.interpolationMethod(.monotone)
							.foregroundStyle(by: .value("Account", account.accountId))
							.accessibilityLabel([account.name, points.indices.contains(index) ? CardWords.day(points[index].start) : nil].compactMap(\.self).joined(separator: ", "))
							.accessibilityValue(format.amount(balance))
					}
				}
			} else {
				ForEach(Array(values.enumerated()), id: \.offset) { index, value in
					AreaMark(x: .value("Period", index), yStart: .value("Baseline", baseline), yEnd: .value(CardWords.netWorth(filtered: filtered), value))
						.interpolationMethod(.monotone)
						.foregroundStyle(zeroSplit(ZeroSplit.areaStop(values, baseline: baseline), positive: Color.chartSeries(0).opacity(0.16), negative: Color.moneyOverspentFill.opacity(0.16)))
						.accessibilityHidden(true)
					LineMark(x: .value("Period", index), y: .value(CardWords.netWorth(filtered: filtered), value))
						.interpolationMethod(.monotone)
						.lineStyle(StrokeStyle(lineWidth: 2))
						.foregroundStyle(values.allSatisfy { $0 == 0 } ? LinearGradient(colors: [Color.moneyNeutral], startPoint: .top, endPoint: .bottom) : zeroSplit(ZeroSplit.lineStop(values), positive: Color.chartSeriesMark(0), negative: Color.moneyOverspent))
						.accessibilityLabel(CardWords.day(points[index].start))
						.accessibilityValue(format.amount(points[index].netWorth))
				}
				if withoutColor, domain.contains(0), values.contains(where: { $0 < 0 }) {
					RuleMark(y: .value("Zero", 0))
						.foregroundStyle(Color.textTertiary)
				}
			}
			if let selected, points.indices.contains(selected) {
				RuleMark(x: .value("Period", selected))
					.foregroundStyle(Color.textTertiary)
					.annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
						tooltip(points[selected])
					}
			}
		}
		.chartForegroundStyleScale(domain: series.map(\.accountId), range: series.map { CardPalette.mark($0.color) })
		.chartLegend(.hidden)
		.chartXAxis {
			if expanded { indexAxis(points.map { CardWords.day($0.start) }) }
		}
		.chartYAxis {
			if expanded { moneyAxis(format) }
		}
		.chartYScale(domain: stacked ? ZeroSplit.domain(stackedTotals, includesZero: true) : domain)
		.chartOverlay { proxy in
			Rectangle().fill(.clear).contentShape(.rect)
				.onContinuousHover { phase in
					switch phase {
					case .active(let location): selected = proxy.value(atX: location.x, as: Int.self)
					case .ended: selected = nil
					}
				}
				.allowsHitTesting(true)
		}
	}

	/// Each period's stacked top and bottom, so the stacked areas fit.
	private var stackedTotals: [Double] {
		let count = series.map(\.points.count).max() ?? 0
		return (0..<count).flatMap { index -> [Double] in
			let balances = series.compactMap { $0.points.indices.contains(index) ? format.chartValue($0.points[index]) : nil }
			return [balances.filter { $0 > 0 }.reduce(0, +), balances.filter { $0 < 0 }.reduce(0, +)]
		}
	}

	private func tooltip(_ point: NetWorthCardPoint) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s0) {
			Text(CardWords.day(point.start)).font(.text(.caption, weight: .semibold))
			line(CardWords.assets(filtered: filtered), point.assets)
			line(CardWords.liabilities(filtered: filtered), point.debt)
			line("Change", point.change)
			line(CardWords.netWorth(filtered: filtered), point.netWorth)
		}
		.padding(Spacing.s2)
		.background(.surfaceRaised, in: .rect(cornerRadius: Radius.control))
		.overlay { RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Color.edgeControl) }
	}

	private func line(_ title: String, _ amount: Int64) -> some View {
		HStack {
			Text(title).foregroundStyle(.textSecondary)
			Spacer(minLength: Spacing.s3)
			Text(format.amount(amount))
				.monospacedDigit()
				.foregroundStyle(amount < 0 && title == CardWords.netWorth(filtered: filtered) ? Color.moneyOverspent : Color.textPrimary)
		}
		.font(.text(.caption))
	}
}

/// Actual's Monthly spending (design/layouts.md §17): the month so far and what
/// it's compared with, as two lines from zero. Nothing is filled or stacked.
private struct SpendingChart: View {
	let points: [SpendingPoint]
	let names: (month: String, comparison: String)
	let format: MoneyFormat
	var expanded = false

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Chart {
				ForEach(points, id: \.day) { point in
					if let other = point.comparison {
						LineMark(x: .value("Day", point.day), y: .value("Amount", format.chartValue(other)), series: .value("Line", "comparison"))
							.lineStyle(StrokeStyle(lineWidth: 1.5, dash: ChartDash.comparison))
							.foregroundStyle(Color.textTertiary)
							.accessibilityLabel("\(names.comparison), \(point.label)")
					}
				}
				ForEach(points, id: \.day) { point in
					if let value = point.compare {
						LineMark(x: .value("Day", point.day), y: .value("Amount", format.chartValue(value)), series: .value("Line", "month"))
							.lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
							.foregroundStyle(Color.chartMark(.chartExpense))
							.accessibilityLabel("\(names.month), \(point.label)")
					}
				}
				if let last = points.last(where: { $0.compare != nil }), let value = last.compare {
					PointMark(x: .value("Day", last.day), y: .value("Amount", format.chartValue(value)))
						.symbolSize(25)
						.foregroundStyle(Color.chartMark(.chartExpense))
						.accessibilityHidden(true)
				}
			}
			.chartXScale(domain: 1...28)
			.chartYScale(domain: .automatic(includesZero: true))
			.chartXAxis {
				if expanded {
					AxisMarks(values: [1, 7, 14, 21, 28]) { value in
						AxisValueLabel {
							if let day = value.as(Int.self) { Text(day >= 28 ? "28+" : "\(day)").font(.figures(.caption)).foregroundStyle(.textTertiary) }
						}
					}
				}
			}
			.chartYAxis {
				if expanded { moneyAxis(format) }
			}
			.chartLegend(.hidden)
			ChartLegendRow(entries: [
				.init(title: names.month, color: .chartMark(.chartExpense)),
				.init(title: names.comparison, color: .textTertiary, dash: ChartDash.comparison)
			])
		}
	}
}

/// The dashed lines on report cards, shared by each line and its legend swatch.
enum ChartDash {
	static let comparison: [CGFloat] = [4, 4]
	static let crossoverReturn: [CGFloat] = [3, 3]
	static let crossoverProjected: [CGFloat] = [5, 5]
	static let analysisBalance: [CGFloat] = [5, 4]
}

/// A chart's lines by name, on one row when they fit.
struct ChartLegendRow: View {
	struct Entry: Hashable {
		let title: String
		let color: Color
		/// The line's own dash, so the swatch matches it.
		var dash: [CGFloat] = []
		var isBar = false
		var bar: BarFill = .solid
	}

	let entries: [Entry]
	/// When the names don't fit on one row, the column scrolls past this height, as ReportLegend does.
	var scrollsPast: CGFloat?

	var body: some View {
		ViewThatFits(in: .horizontal) {
			HStack(spacing: Spacing.s4) { swatches }
			HStack(spacing: Spacing.s2) { swatches }
			column
		}
		.font(.text(.caption))
		.lineLimit(1)
		.accessibilityElement(children: .combine)
		.accessibilityIdentifier("widget.legend")
	}

	@ViewBuilder private var column: some View {
		if let scrollsPast {
			ScrollView {
				VStack(alignment: .leading, spacing: Spacing.s0) { swatches }
					.frame(maxWidth: .infinity, alignment: .leading)
			}
			.frame(maxHeight: scrollsPast)
		} else {
			VStack(alignment: .leading, spacing: Spacing.s0) { swatches }
		}
	}

	private var swatches: some View {
		ForEach(entries, id: \.self) { LegendSwatch(title: $0.title, color: $0.color, dash: $0.dash, isBar: $0.isBar, bar: $0.bar) }
	}
}

struct LegendSwatch: View {
	let title: String
	let color: Color
	var dash: [CGFloat] = []
	var isBar = false
	var bar: BarFill = .solid

	var body: some View {
		HStack(spacing: Spacing.s1) {
			if isBar {
				BarSwatch(color: color, bar: bar).frame(width: 10, height: 10)
			} else {
				Path { path in
					path.move(to: CGPoint(x: 0, y: 4))
					path.addLine(to: CGPoint(x: 16, y: 4))
				}
				.stroke(color, style: StrokeStyle(lineWidth: 2, dash: dash))
				.frame(width: 16, height: 8)
			}
			Text(title).foregroundStyle(.textSecondary)
		}
	}
}

/// A bar's key, filled the way its bars are.
struct BarSwatch: View {
	let color: Color
	var bar: BarFill = .solid

	var body: some View {
		let shape = RoundedRectangle(cornerRadius: Radius.bar)
		switch bar {
		case .solid:
			shape.fill(color)
		case .outlined(let edge):
			shape.fill(color).overlay { shape.strokeBorder(edge, lineWidth: 1) }
		case .hatched(let edge):
			shape.fill(ChartHatch.paint(color)).overlay { shape.strokeBorder(edge, lineWidth: 1) }
		}
	}
}

/// How each compared line draws: a chart series and a dash of its own, so a
/// line never depends on color alone.
enum ForecastLineStyle {
	static func color(_ index: Int) -> Color { .chartSeriesMark(index % 4) }

	static func dash(_ index: Int) -> [CGFloat] {
		[[], [8, 4], [3, 3], [10, 3, 2, 3]][index % 4]
	}
}

/// A line's key: a short stroke in the line's color and dash.
struct ForecastLineKey: View {
	let index: Int

	var body: some View {
		Path { path in
			path.move(to: CGPoint(x: 0, y: 4))
			path.addLine(to: CGPoint(x: 22, y: 4))
		}
		.stroke(ForecastLineStyle.color(index), style: StrokeStyle(lineWidth: 2, dash: ForecastLineStyle.dash(index)))
		.frame(width: 22, height: 8)
		.accessibilityHidden(true)
	}
}

/// Each compared line's ending, and on the full-size card its lowest point,
/// as Actual's `ForecastSeriesSummary` lists them.
private struct ForecastLineSummary: View {
	let lines: [ForecastCardLine]
	let format: MoneyFormat
	var expanded = false

	var body: some View {
		ScrollView {
			Grid(alignment: .leading, horizontalSpacing: Spacing.s3, verticalSpacing: expanded ? Spacing.s1 : 2) {
				GridRow {
					Text(CardWords.lineHeading)
					Text(CardWords.lineEndingHeading).gridColumnAlignment(.trailing)
					if expanded {
						Text(CardWords.lineLowestHeading).gridColumnAlignment(.trailing)
					}
				}
				.font(.text(.caption))
				.foregroundStyle(.textTertiary)
				ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
					GridRow {
						HStack(spacing: Spacing.s2) {
							ForecastLineKey(index: index)
							Text(line.name).lineLimit(1)
						}
						figure(line.points.last)
						if expanded {
							HStack(spacing: Spacing.s1) {
								figure(line.lowest)
								if let lowest = line.lowest {
									Text("(\(CardWords.shortDay(lowest.date)))").foregroundStyle(.textSecondary)
								}
							}
						}
					}
					.font(.text(.caption))
					.accessibilityElement(children: .combine)
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
		}
		.scrollBounceBehavior(.basedOnSize)
		.frame(maxHeight: expanded ? 140 : 64)
		.fixedSize(horizontal: false, vertical: true)
		.accessibilityIdentifier("forecast.lines")
	}

	@ViewBuilder private func figure(_ point: ForecastCardPoint?) -> some View {
		if let point {
			Text(format.amount(point.balance))
				.font(.figures(.caption))
				.foregroundStyle(point.balance < 0 ? Color.moneyOverspent : Color.textPrimary)
		} else {
			Text(CardWords.noLineData).foregroundStyle(.textSecondary)
		}
	}
}

/// The balance forecast card as Actual draws it: a smoothed line that turns
/// to the overspent tone below zero, a zero line when the balance goes
/// negative, today dashed, and the lowest point marked. A card that
/// compares lines draws each in its own style instead.
private struct ForecastChart: View {
	let points: [ForecastCardPoint]
	let low: ForecastCardPoint?
	var lines: [ForecastCardLine] = []
	let today: UInt32?
	let zeroBased: Bool
	let format: MoneyFormat
	var expanded = false

	private var dates: [String] {
		lines.first { !$0.points.isEmpty }?.points.map(\.date) ?? points.map(\.date)
	}

	var body: some View {
		let values = points.map { format.chartValue($0.balance) }
		let negative = lines.isEmpty ? values.contains { $0 < 0 } : lines.contains { $0.points.contains { $0.balance < 0 } }
		Chart {
			if lines.isEmpty {
				ForEach(Array(values.enumerated()), id: \.offset) { index, value in
					LineMark(x: .value("Day", index), y: .value("Balance", value))
						.interpolationMethod(.monotone)
						.lineStyle(StrokeStyle(lineWidth: 2))
						.foregroundStyle(zeroSplit(ZeroSplit.lineStop(values), positive: Color.chartSeriesMark(0), negative: Color.moneyOverspent))
						.accessibilityLabel(CardWords.day(points[index].date))
						.accessibilityValue(format.amount(points[index].balance))
				}
			} else {
				ForEach(Array(lines.enumerated()), id: \.offset) { line, entry in
					ForEach(Array(entry.points.enumerated()), id: \.offset) { index, point in
						LineMark(x: .value("Day", index), y: .value("Balance", format.chartValue(point.balance)), series: .value("Line", line))
							.interpolationMethod(.monotone)
							.lineStyle(StrokeStyle(lineWidth: 2, dash: ForecastLineStyle.dash(line)))
							.foregroundStyle(ForecastLineStyle.color(line))
							.accessibilityLabel("\(entry.name), \(CardWords.day(point.date))")
							.accessibilityValue(format.amount(point.balance))
					}
				}
			}
			if negative {
				RuleMark(y: .value("Zero", 0))
					.foregroundStyle(Color.textTertiary)
			}
			if lines.isEmpty, let low, let index = points.firstIndex(of: low) {
				PointMark(x: .value("Day", index), y: .value(CardWords.lowestBalance, format.chartValue(low.balance)))
					.foregroundStyle(low.balance < 0 ? Color.moneyOverspent : Color.textSecondary)
					.accessibilityLabel("\(CardWords.lowestBalance), \(CardWords.day(low.date))")
					.accessibilityValue(format.amount(low.balance))
			}
			if let today {
				RuleMark(x: .value("Day", Int(today)))
					.lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
					.foregroundStyle(Color.moneyIncome)
			}
		}
		.chartXAxis {
			if expanded { indexAxis(ReportPeriod.intervals(dates)) }
		}
		.chartYAxis {
			if expanded { moneyAxis(format) }
		}
		.chartLegend(.hidden)
		.chartYScale(domain: .automatic(includesZero: zeroBased))
	}
}

/// The crossover card: investment income against the expense line, with
/// the projected expenses dashed, as Actual's `CrossoverGraph` draws them.
private struct CrossoverChart: View {
	let points: [CrossoverCardPoint]
	let crossover: Month?
	let filtered: Bool
	let format: MoneyFormat
	var expanded = false

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			chart
			ChartLegendRow(entries: [
				.init(title: CardWords.projectedReturn, color: .chartMark(.chartSavings), dash: ChartDash.crossoverReturn),
				.init(title: CardWords.crossoverCategories(filtered: filtered), color: .chartExpense)
			] + (points.contains { $0.adjustedExpenses != nil } ? [.init(title: CardWords.crossoverProjectedCategories(filtered: filtered), color: .chartExpense, dash: ChartDash.crossoverProjected)] : []))
		}
	}

	private var chart: some View {
		let expenseLine = CardWords.crossoverCategories(filtered: filtered)
		return Chart {
			ForEach(Array(points.enumerated()), id: \.offset) { index, point in
				LineMark(x: .value("Month", index), y: .value("Amount", format.chartValue(point.expenses)), series: .value("Line", expenseLine))
					.interpolationMethod(.monotone)
					.foregroundStyle(Color.chartExpense)
					.accessibilityLabel("\(expenseLine), \(ReportPeriod.monthYear(point.month))")
					.accessibilityValue(format.axisLabel(format.chartValue(point.expenses)))
				if let adjusted = point.adjustedExpenses {
					LineMark(x: .value("Month", index), y: .value("Amount", format.chartValue(adjusted)), series: .value("Line", CardWords.crossoverProjectedCategories(filtered: filtered)))
						.interpolationMethod(.monotone)
						.lineStyle(StrokeStyle(lineWidth: 2, dash: ChartDash.crossoverProjected))
						.foregroundStyle(Color.chartExpense)
						.accessibilityLabel("\(CardWords.crossoverProjectedCategories(filtered: filtered)), \(ReportPeriod.monthYear(point.month))")
						.accessibilityValue(format.axisLabel(format.chartValue(adjusted)))
				}
				LineMark(x: .value("Month", index), y: .value("Amount", format.chartValue(point.investmentIncome)), series: .value("Line", CardWords.projectedReturn))
					.interpolationMethod(.monotone)
					.lineStyle(StrokeStyle(lineWidth: 2, dash: ChartDash.crossoverReturn))
					.foregroundStyle(Color.chartMark(.chartSavings))
					.accessibilityLabel("\(CardWords.projectedReturn), \(ReportPeriod.monthYear(point.month))")
					.accessibilityValue(format.axisLabel(format.chartValue(point.investmentIncome)))
			}
			if let crossover, let index = points.firstIndex(where: { $0.month == crossover }) {
				RuleMark(x: .value("Month", index))
					.lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
					.foregroundStyle(Color.textTertiary)
			}
		}
		.chartXAxis {
			if expanded { indexAxis(ReportPeriod.headings(points.map(\.month))) }
		}
		.chartYAxis {
			if expanded { moneyAxis(format) }
		}
		.accessibilityLabel(CardWords.crossoverChart(crossover: crossover, filtered: filtered))
	}
}

/// The budget analysis card's bars as Actual draws them: budgeted, spent
/// (below zero, as Actual's figure is negative) and the overspending
/// adjustment, with the balance line unless the card turns it off.
private struct BudgetAnalysisChart: View {
	let months: [BudgetAnalysisPoint]
	let format: MoneyFormat
	let showsBalance: Bool
	var expanded = false
	@WithoutColor private var withoutColor

	private var spent: (color: Color, fill: BarFill) { BarFill.expenses(withoutColor: withoutColor) }
	private var overspending: BarFill { withoutColor ? .hatched(edge: .chartMark(.moneyOverspentFill)) : .solid }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			chart
			ChartLegendRow(entries: [
				.init(title: "Budgeted", color: .chartSeriesMark(0), isBar: true),
				.init(title: "Spent", color: spent.color, isBar: true, bar: spent.fill)
			] + (months.contains { $0.overspendingAdjustment != 0 } ? [.init(title: "Overspending", color: .chartMark(.moneyOverspentFill), isBar: true, bar: overspending)] : [])
				+ (showsBalance ? [.init(title: "Balance", color: .textSecondary, dash: ChartDash.analysisBalance)] : []))
		}
	}

	private var chart: some View {
		let headings = ReportPeriod.headings(months.map(\.month))
		return Chart {
			ForEach(Array(zip(headings, months)), id: \.0) { month, point in
				BarMark(x: .value("Month", month), y: .value("Amount", format.chartValue(point.budgeted)))
					.position(by: .value("Series", "Budgeted"))
					.foregroundStyle(Color.chartSeriesMark(0))
				if withoutColor {
					StyledBar(month: month, amount: format.chartValue(point.spent), series: "Spent", color: spent.color, fill: spent.fill)
					StyledBar(month: month, amount: format.chartValue(point.overspendingAdjustment), series: "Overspending", color: .chartMark(.moneyOverspentFill), fill: overspending)
				} else {
					BarMark(x: .value("Month", month), y: .value("Amount", format.chartValue(point.spent)))
						.position(by: .value("Series", "Spent"))
						.foregroundStyle(Color.chartExpense)
					BarMark(x: .value("Month", month), y: .value("Amount", format.chartValue(point.overspendingAdjustment)))
						.position(by: .value("Series", "Overspending"))
						.foregroundStyle(Color.chartMark(.moneyOverspentFill))
				}
				if showsBalance {
					LineMark(x: .value("Month", month), y: .value("Amount", format.chartValue(point.balance)), series: .value("Line", "Balance"))
						.interpolationMethod(.monotone)
						.lineStyle(StrokeStyle(lineWidth: 2, dash: ChartDash.analysisBalance))
						.foregroundStyle(Color.textSecondary)
				}
			}
			RuleMark(y: .value("Zero", 0))
				.foregroundStyle(Color.chartGrid)
		}
		.chartXAxis(expanded ? .automatic : .hidden)
		.chartYAxis {
			if expanded { moneyAxis(format) }
		}
	}
}

/// The Monte Carlo fan: p10 to p90 and p25 to p75 shaded, p50 drawn. A
/// point whose balance is NaN or infinite is a gap.
private struct MonteCarloChart: View {
	let points: [MonteCarloCardPoint]
	let format: MoneyFormat
	var expanded = false

	private struct Run: Identifiable {
		let id: Int
		let points: [MonteCarloCardPoint]
	}

	private var runs: [Run] {
		var runs: [[MonteCarloCardPoint]] = [[]]
		for point in points {
			if [point.p10, point.p25, point.p50, point.p75, point.p90, point.age].allSatisfy(\.isFinite) {
				runs[runs.count - 1].append(point)
			} else if !(runs.last?.isEmpty ?? true) {
				runs.append([])
			}
		}
		return runs.filter { !$0.isEmpty }.enumerated().map { Run(id: $0.offset, points: $0.element) }
	}

	var body: some View {
		Chart {
			ForEach(runs) { run in
				ForEach(run.points, id: \.year) { point in
					AreaMark(x: .value("Age", point.age), yStart: .value("10th percentile", value(point.p10)), yEnd: .value("90th percentile", value(point.p90)), series: .value("Band", "outer.\(run.id)"))
						.interpolationMethod(.monotone)
						.foregroundStyle(Color.chartBand)
					AreaMark(x: .value("Age", point.age), yStart: .value("25th percentile", value(point.p25)), yEnd: .value("75th percentile", value(point.p75)), series: .value("Band", "inner.\(run.id)"))
						.interpolationMethod(.monotone)
						.foregroundStyle(Color.chartBand)
					LineMark(x: .value("Age", point.age), y: .value("Median", value(point.p50)), series: .value("Band", "median.\(run.id)"))
						.interpolationMethod(.monotone)
						.foregroundStyle(Color.chartSeriesMark(0))
				}
			}
		}
		.chartXAxis(expanded ? .automatic : .hidden)
		.chartYAxis {
			if expanded { moneyAxis(format) }
		}
		.chartXScale(domain: .automatic(includesZero: false))
	}

	private func value(_ minorUnits: Double) -> Double {
		format.chartValue(minorUnits)
	}
}

/// The Sankey card's graph as the core lays it out: nodes worded by
/// ST-10.10, ribbons as wide as their links. Hovering anywhere on a node or
/// ribbon lights its path and shows its amount; nothing is lit otherwise.
private struct SankeyCardCanvas: View {
	let nodes: [SankeyCardNode]
	let links: [SankeyCardLink]
	let showPercentages: Bool
	let format: MoneyFormat
	@State private var hovered: SankeyTarget?
	@State private var pointer: CGPoint = .zero

	var body: some View {
		GeometryReader { proxy in
			let inset = SankeyCardLayout.insets(width: proxy.size.width)
			let layout = SankeyCardLayout(nodes: nodes, links: links, size: proxy.size, leadingInset: inset, trailingInset: inset)
			let labels = layout.labels(nodes: nodes, showPercentages: showPercentages, size: proxy.size, measure: SankeyLabelFonts.measure)
			let lit = hovered.map { SankeyHighlight($0, links: SankeyCardLayout.links(links)) }
			ZStack(alignment: .topLeading) {
				Canvas { context, _ in
					for ribbon in layout.ribbons {
						let tint = links[ribbon.link].color.map(CardPalette.color) ?? CardPalette.color(nodes[ribbon.source].color)
						let opacity = lit.map { $0.flows.contains(ribbon.link) ? 0.6 : 0.12 } ?? 0.3
						context.fill(Path(ribbon.outline), with: .color(tint.opacity(opacity)))
					}
					for node in layout.nodes {
						let dimmed = lit.map { !$0.nodes.contains(node.index) } ?? false
						let shape = Path(roundedRect: node.rect, cornerRadius: Radius.bar)
						context.fill(shape, with: .color(CardPalette.color(nodes[node.index].color).opacity(dimmed ? 0.4 : 1)))
						context.stroke(shape, with: .color(CardPalette.edge(nodes[node.index].color).opacity(dimmed ? 0.4 : 1)), lineWidth: 1)
					}
				}
				ForEach(labels, id: \.node) { placed in
					let node = nodes[placed.node]
					HStack(spacing: Spacing.s1) {
						Text(CardWords.sankey(node.label) ?? "").font(.text(.caption, weight: .medium))
						if showPercentages, !node.percentage.isEmpty {
							Text(node.percentage).font(.figures(.caption)).foregroundStyle(.textSecondary).fixedSize()
						}
					}
					.lineLimit(1)
					.truncationMode(.tail)
					.frame(width: placed.frame.width, height: placed.frame.height, alignment: placed.side == .leading ? .trailing : .leading)
					.position(x: placed.frame.midX, y: placed.frame.midY)
					.allowsHitTesting(false)
					.accessibilityHidden(true)
				}
				ForEach(layout.nodes, id: \.index) { placed in
					let node = nodes[placed.index]
					let words = CardWords.sankey(node.label) ?? ""
					Color.clear
						.frame(width: placed.rect.width, height: max(placed.rect.height, 1))
						.position(x: placed.rect.midX, y: placed.rect.midY)
						.allowsHitTesting(false)
						.accessibilityElement()
						.accessibilityLabel(showPercentages && !node.percentage.isEmpty ? "\(words), \(node.percentage)" : words)
				}
				if let hovered, let readout = SankeyCardNode.readout(hovered, nodes: nodes, links: links) {
					SankeyReadoutView(readout: readout, detail: folded(hovered), format: format)
						.position(readoutPosition(in: proxy.size))
						.allowsHitTesting(false)
				}
			}
			.contentShape(.rect)
			.onContinuousHover { phase in
				switch phase {
				case .active(let location):
					pointer = location
					hovered = layout.target(at: location)
				case .ended:
					hovered = nil
				}
			}
		}
		.containerIdentifier("sankey.card")
	}

	/// What an Other node, or a flow into one, holds.
	private func folded(_ target: SankeyTarget) -> [String] {
		let held: [SankeyFolded] = switch target {
		case .node(let index) where nodes[index].label == .other:
			links.filter { $0.target.map(Int.init) == index || Int($0.source) == index }.flatMap(\.folded)
		case .flow(let index): links[index].folded
		default: []
		}
		return held.map { "\($0.name) \(format.amount($0.value))" }
	}

	private func readoutPosition(in size: CGSize) -> CGPoint {
		CGPoint(x: min(max(pointer.x, 110), size.width - 110), y: max(pointer.y - 34, 20))
	}
}

/// The words and amount of the hovered node or flow.
struct SankeyReadoutView: View {
	let readout: SankeyReadout
	var detail: [String] = []
	let format: MoneyFormat

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s0) {
			Text(readout.title).font(.text(.caption, weight: .semibold))
			if let amount = readout.amount {
				Text(format.amount(amount)).font(.figures(.caption))
			}
			ForEach(detail.prefix(8), id: \.self) { line in
				Text(line).font(.text(.caption)).foregroundStyle(.textSecondary)
			}
		}
		.fixedSize()
		.padding(Spacing.s2)
		.background(.surfaceRaised, in: .rect(cornerRadius: Radius.control))
		.overlay { RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Color.edgeControl) }
		.accessibilityElement(children: .combine)
		.accessibilityIdentifier("sankey.readout")
	}
}

/// The core's chart colours (Actual's `chartQual1` to `chartQual9`), drawn
/// in Veritas's chart series. Money-state colours never stand in for a category.
enum CardPalette {
	static func token(_ index: UInt8) -> ColorToken {
		ChartPalette.series(Int(index))
	}

	static func color(_ index: UInt8) -> Color { Color(token(index)) }
	static func color(_ color: SankeyCardColor) -> Color { Color(token(color)) }
	static func edge(_ color: SankeyCardColor) -> Color { .chartEdge(token(color)) }
	static func edge(_ index: UInt8) -> Color { .chartEdge(token(index)) }
	/// For Swift Charts series, which can't take a stroke.
	static func mark(_ index: UInt8) -> Color { .chartMark(token(index)) }

	static func token(_ color: SankeyCardColor) -> ColorToken {
		switch color {
		case .palette(let index): Self.token(index)
		case .toBudgetPositive: .moneyAvailableFill
		case .toBudgetNegative: .moneyOverspentFill
		case .gray: .chartExpense
		case .blue: .moneyIncomeFill
		}
	}
}

private struct CalendarGrid: View {
	let month: CalendarCardMonth
	let format: MoneyFormat
	var cellHeight: CGFloat?
	@AppStorage(DatePreferences.weekStartKey, store: AppPreferences.store) private var weekStart = DatePreferences.WeekStart.system

	private static let spacing: CGFloat = 2
	private static let headerHeight: CGFloat = 18

	var body: some View {
		let grid = CalendarCardGrid(month: month, format: format, firstWeekday: weekStart.firstWeekday())
		if let cellHeight {
			weeks(grid, cellHeight: cellHeight)
		} else {
			GeometryReader { proxy in
				let rows = CGFloat(max(grid.rows, 1))
				let room = proxy.size.height - Self.headerHeight - Self.spacing * rows
				weeks(grid, cellHeight: min(max(room / rows, 18), 64))
			}
		}
	}

	private func weeks(_ grid: CalendarCardGrid, cellHeight: CGFloat) -> some View {
		Grid(horizontalSpacing: Self.spacing, verticalSpacing: Self.spacing) {
			GridRow {
				ForEach(Array(grid.weekdays.enumerated()), id: \.offset) { _, symbol in
					Text(symbol)
						.font(.text(.caption, weight: .medium))
						.foregroundStyle(.textTertiary)
						.frame(maxWidth: .infinity, minHeight: Self.headerHeight)
						.accessibilityHidden(true)
				}
			}
			ForEach(0..<grid.rows, id: \.self) { row in
				GridRow {
					ForEach(grid.cells[(row * 7)..<(row * 7 + 7)]) { cell in
						CalendarDay(cell: cell, height: cellHeight)
					}
				}
			}
		}
	}
}

/// Which half of a Calendar card day is which: money in on the left, money out on the right.
/// Green and red stay here, against tokens.md's blue and grey (Ryan, Dec 29).
enum CalendarCardLegend {
	static let incoming = Color.moneyAvailableFill
	static let outgoing = Color.moneyOverspentFill

	static var row: ChartLegendRow {
		ChartLegendRow(entries: [
			.init(title: CardWords.moneyIn, color: incoming, isBar: true),
			.init(title: CardWords.moneyOut, color: outgoing, isBar: true)
		])
	}
}

/// One day as Actual draws it: a tinted half for each of money in (left) and
/// money out (right), and a darker bar rising from the bottom by the day's share of the month.
private struct CalendarDay: View {
	let cell: CalendarCell
	let height: CGFloat


	var body: some View {
		if cell.isInMonth {
			ZStack {
				Rectangle().fill(Color.track.opacity(0.5))
				HStack(spacing: 0) {
					half(CalendarCardLegend.incoming, tinted: cell.hasIncome, fill: cell.incomeFill)
					half(CalendarCardLegend.outgoing, tinted: cell.hasExpense, fill: cell.expenseFill)
				}
				Text("\(cell.day)").font(.figures(.caption, weight: .medium))
			}
			.frame(maxWidth: .infinity)
			.frame(height: height)
			.clipShape(.rect(cornerRadius: Radius.bar))
			.help(cell.help ?? "")
			.accessibilityElement(children: .ignore)
			.accessibilityLabel(cell.accessibilityLabel)
			.accessibilityValue(cell.accessibilityValue)
			.accessibilityAddTraits(.isStaticText)
		} else {
			Color.clear.frame(height: height).accessibilityHidden(true)
		}
	}

	private func half(_ color: Color, tinted: Bool, fill: Double) -> some View {
		ZStack(alignment: .bottom) {
			Rectangle().fill(tinted ? color.opacity(0.2) : .clear)
			Rectangle().fill(color).opacity(0.9).frame(height: height * fill)
		}
		.frame(maxWidth: .infinity)
	}
}

extension Month {
	var dateValue: Date? {
		date()
	}
}

/// A markdown card: headings and paragraphs, with inline emphasis and links.
struct MarkdownText: View {
	let text: String

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			ForEach(Array(Self.blocks(text).enumerated()), id: \.offset) { _, block in
				if block.hasPrefix("#") {
					Text(Self.inline(block.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)))
						.font(.text(.heading, weight: .semibold))
				} else {
					Text(Self.inline(block))
				}
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
	}

	static func blocks(_ text: String) -> [String] {
		text.components(separatedBy: "\n\n").flatMap { paragraph in
			paragraph.hasPrefix("#") ? paragraph.components(separatedBy: "\n") : [paragraph]
		}
		.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
		.filter { !$0.isEmpty }
	}

	static func inline(_ text: String) -> AttributedString {
		(try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
	}
}

struct InfoButton: View {
	let caption: String
	@State private var isShown = false

	var body: some View {
		Button {
			isShown.toggle()
		} label: {
			Image(systemName: "info.circle")
				.foregroundStyle(.textTertiary)
		}
		.buttonStyle(.icon)
		.accessibilityLabel("About This Card")
		.veritasPopover(isPresented: $isShown, arrowEdge: .bottom) {
			Text(caption)
				.fixedSize(horizontal: false, vertical: true)
				.frame(width: 280)
				.padding(Spacing.s3)
		}
	}
}

extension AgeTrend {
	var words: String {
		switch self {
		case .up: "Rising"
		case .down: "Falling"
		case .stable: "Steady"
		}
	}
}
