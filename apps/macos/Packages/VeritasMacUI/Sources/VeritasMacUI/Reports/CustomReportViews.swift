import Charts
import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The report page itself: a standard report, or a custom one drawn the way its settings say.
struct CustomReportPane: View {
	let model: CustomReportsModel
	let open: (DrilldownModel) -> Void

	private var isLoading: Bool {
		switch model.choice {
		case .standard: !model.standard.hasLoaded
		case .custom: model.view == nil
		}
	}

	var body: some View {
		Group {
			switch model.choice {
			case .standard:
				StandardReportView(model: model.standard, open: open)
			case .custom:
				if let view = model.view {
					CustomReportPage(view: view, format: model.format)
				} else {
					Color.surfaceWindow
				}
			}
		}
		.loads(isLoading, failure: model.shownFailure, in: model.workspace) { await model.load() }
	}
}

struct CustomReportEditButton: View {
	let model: CustomReportsModel

	var body: some View {
		Button {
			Task { await model.edit() }
		} label: {
			Text(ReportCardWords.edit)
		}
		.disabled(model.isEditing || model.isReadOnly || model.view?.settings == nil)
		.accessibilityIdentifier("customReport.edit")
	}
}

/// A custom report as a page: its total, its graph, then the table.
struct CustomReportPage: View {
	@WithoutColor private var withoutColor
	let view: CustomReportView
	let format: MoneyFormat
	/// Narrower than this, the legend moves under the graph.
	static let chartMinimum: CGFloat = 320

	var body: some View {
		PageScaffold {
			if let data = view.data {
				PageSummary(view.settings.name, .lead(
					SummaryFigure(id: "customReport.total", label: ReportCardWords.reportTotal(view.settings.balanceType), value: .figure(format.amount(data.total))),
					context: Self.range(view.settings)
				))
			}
		} sections: {
			if let data = view.data {
				if ReportGraph(view.settings.graphType) != .table {
					Card { graph(data) }
				}
				CustomReportTable(data: data, settings: view.settings, format: format)
			} else if let problem = view.problem {
				Text(problem)
					.foregroundStyle(.textSecondary)
					.frame(maxWidth: .infinity, minHeight: 160)
					.accessibilityIdentifier("customReport.problem")
			}
		}
		.containerIdentifier("customReport.detail")
	}

	@ViewBuilder private func graph(_ data: CustomReportData) -> some View {
		let chart = CustomReportChart(data: data, settings: view.settings, format: format, expanded: true)
		if CustomReportChart.colorsGroups(view.settings) {
			let legend = ReportLegend(series: CustomReportChart.legend(data, settings: view.settings, withoutColor: withoutColor))
			ViewThatFits(in: .horizontal) {
				HStack(alignment: .top, spacing: Spacing.s4) {
					chart.frame(minWidth: Self.chartMinimum)
					legend.frame(minWidth: 0, maxWidth: 200).fixedSize(horizontal: true, vertical: false)
				}
				.frame(height: 300)
				VStack(alignment: .leading, spacing: Spacing.s3) {
					chart.frame(height: 220)
					legend.frame(height: 96)
				}
			}
		} else {
			chart.frame(height: 300)
		}
	}

	static func range(_ settings: CustomReportSettings) -> String {
		if !settings.dateStatic, let name = settings.dateRange { return name }
		guard let first = Month(date: settings.startDate), let last = Month(date: settings.endDate) else { return "\(settings.startDate) to \(settings.endDate)" }
		let days = settings.startDate.count > 7
		return ReportCardWords.dates(days ? settings.startDate : first.firstDay, days ? settings.endDate : last.lastDay)
	}
}

/// A custom report on a card and in the editor: the graph alone, or for a
/// report set to a table, its groups and their amounts.
struct CustomReportCard: View {
	let view: CustomReportView
	let format: MoneyFormat
	@WithoutColor private var withoutColor

	var body: some View {
		Group {
			if let data = view.data {
				if ReportGraph(view.settings.graphType) == .table {
					ScrollView {
						VStack(spacing: Spacing.s1) {
							ForEach(ReportSeries.all(data, balance: view.settings.balanceType)) { group in
								HStack(spacing: Spacing.s3) {
									Text(group.name).lineLimit(1).truncationMode(.tail)
									Spacer(minLength: Spacing.s2)
									Text(format.amount(group.total)).font(.figures(.body)).fixedSize()
								}
								.accessibilityElement(children: .combine)
							}
						}
					}
				} else if withoutColor, CustomReportChart.colorsGroups(view.settings) {
					VStack(alignment: .leading, spacing: Spacing.s2) {
						CustomReportChart(data: data, settings: view.settings, format: format)
						ReportLegend(series: CustomReportChart.legend(data, settings: view.settings, withoutColor: true), isGrid: ReportGraph(view.settings.graphType) == .donut)
							.frame(height: 72)
					}
				} else {
					CustomReportChart(data: data, settings: view.settings, format: format)
				}
			} else if let problem = view.problem {
				Text(problem)
					.foregroundStyle(.textSecondary)
					.accessibilityIdentifier("customReport.problem")
			}
		}
		.containerIdentifier("customReport.card")
	}
}

/// The graph draws the report's groups only, under the core's names, each
/// colored by its place in the legend as Actual colors it. A card shows no
/// legend, as Actual's card shows none, unless Differentiate Without Color is
/// on. Then lines take dashes, slices their names, and stacks 1 pt gaps.
struct CustomReportChart: View {
	let data: CustomReportData
	let settings: CustomReportSettings
	let format: MoneyFormat
	var expanded = false
	@WithoutColor private var withoutColor

	/// The legend's groups, top to bottom as a stack draws them when Differentiate Without Color is on.
	static func legend(_ data: CustomReportData, settings: CustomReportSettings, withoutColor: Bool) -> [ReportSeries] {
		let series = ReportSeries.all(data, balance: settings.balanceType)
		let stacks = !(settings.totalMode || ReportGraph(settings.graphType).drawsTotals) && ReportGraph(settings.graphType) != .line
		return withoutColor && stacks ? series.reversed() : series
	}

	private var graph: ReportGraph { ReportGraph(settings.graphType) }
	private var series: [ReportSeries] { ReportSeries.all(data, balance: settings.balanceType) }

	/// Whether color tells the groups apart, so the page needs a legend.
	static func colorsGroups(_ settings: CustomReportSettings) -> Bool {
		let graph = ReportGraph(settings.graphType)
		return graph == .donut || !(settings.totalMode || graph.drawsTotals)
	}

	private struct Point: Identifiable {
		let id: String
		let interval: String
		let series: String
		let index: Int
		let amount: Double
	}

	private var points: [Point] {
		let keys = data.intervals.map(\.interval.interval)
		let headings = Dictionary(zip(keys, ReportPeriod.intervals(keys, unit: settings.interval)), uniquingKeysWith: { first, _ in first })
		return series.enumerated().flatMap { index, group in
			group.points.map { point in
				Point(id: "\(point.interval).\(group.id)", interval: headings[point.interval] ?? ReportPeriod.interval(point.interval, unit: settings.interval), series: group.id, index: index, amount: format.chartValue(point.amount))
			}
		}
	}

	var body: some View {
		chart
			.chartForegroundStyleScale(domain: series.map(\.id), range: series.map { CardPalette.mark($0.color) })
			.chartLegend(.hidden)
			.chartXAxis {
				if graph == .donut {
					AxisMarks(values: [String]()) { _ in }
				} else if settings.totalMode || graph.drawsTotals {
					AxisMarks { _ in AxisValueLabel().foregroundStyle(Color.textTertiary) }
				} else {
					monthAxis(ReportPeriod.intervals(data.intervals.map(\.interval.interval), unit: settings.interval))
				}
			}
			.chartYAxis {
				if expanded {
					AxisMarks(position: .leading) { value in
						AxisGridLine().foregroundStyle(Color.chartGrid)
						AxisValueLabel {
							if let amount = value.as(Double.self) {
								Text(format.axisLabel(amount)).font(.figures(.caption)).foregroundStyle(.textTertiary)
							}
						}
					}
				}
			}
			.accessibilityIdentifier("customReport.chart")
	}

	@ViewBuilder private var chart: some View {
		if settings.totalMode || graph.drawsTotals {
			switch graph {
			case .donut:
				let whole = series.reduce(0) { $0 + abs(Double($1.total)) }
				Chart(series.filter { $0.total != 0 }) { group in
					SectorMark(angle: .value("Amount", abs(Double(group.total))), innerRadius: .ratio(0.6), angularInset: DonutLabels.inset(abs(Double(group.total)), of: whole))
						.foregroundStyle(by: .value("Group", group.id))
				}
				.chartPlotStyle { plot in
					plot.padding(.horizontal, withoutColor ? DonutLabels.width : 0).padding(.vertical, withoutColor ? Spacing.s2 : 0)
				}
				.chartOverlay { proxy in
					if withoutColor {
						GeometryReader { geometry in
							if let plot = proxy.plotFrame {
								let rect = geometry[plot]
								let placed = DonutLabels.place(
									series.map { abs(Double($0.total)) }, center: CGPoint(x: rect.midX, y: rect.midY),
									radius: min(rect.width, rect.height) / 2, within: 0...geometry.size.height
								)
								ForEach(placed, id: \.index) { label in
									Text(series[label.index].name)
										.font(.text(.caption, weight: .medium))
										.foregroundStyle(.textPrimary)
										.lineLimit(1)
										.frame(width: DonutLabels.width - Spacing.s2, alignment: label.isRight ? .leading : .trailing)
										.position(x: label.point.x + (label.isRight ? 1 : -1) * (DonutLabels.width - Spacing.s2) / 2, y: label.point.y)
								}
							}
						}
						.accessibilityHidden(true)
					}
				}
			case .table:
				EmptyView()
			default:
				Chart(series) { group in
					BarMark(x: .value("Group", group.name), y: .value("Amount", format.chartValue(group.total)))
						.foregroundStyle(by: .value("Group", group.id))
						.clipShape(.rect(cornerRadius: Radius.bar))
				}
			}
		} else {
			Chart(points) { point in
				switch graph {
				case .line:
					if withoutColor {
						LineMark(x: .value("Interval", point.interval), y: .value("Amount", point.amount))
							.foregroundStyle(by: .value("Group", point.series))
							.lineStyle(StrokeStyle(lineWidth: 2, dash: ForecastLineStyle.dash(point.index)))
					} else {
						LineMark(x: .value("Interval", point.interval), y: .value("Amount", point.amount))
							.foregroundStyle(by: .value("Group", point.series))
					}
				case .area:
					AreaMark(x: .value("Interval", point.interval), y: .value("Amount", point.amount))
						.foregroundStyle(by: .value("Group", point.series))
				default:
					if withoutColor {
						BarMark(x: .value("Interval", point.interval), y: .value("Amount", point.amount))
							.foregroundStyle(by: .value("Group", point.series))
							.clipShape(StackGap())
					} else {
						BarMark(x: .value("Interval", point.interval), y: .value("Amount", point.amount))
							.foregroundStyle(by: .value("Group", point.series))
					}
				}
			}
		}
	}
}

/// Names beside a donut's slices, with Differentiate Without Color on. A slice whose outer arc is
/// shorter than a line gets none and keeps its name in the legend. Each name sits level with its
/// slice's middle, 4 pt off the ring, placed largest first; one that would overlap or leave the
/// chart moves by the least that works, 8 pt at most, and is left out if it would stop facing its slice.
enum DonutLabels {
	static let width: CGFloat = 112
	static let lineHeight: CGFloat = 16
	static let leastArc: CGFloat = 16
	static let mostShift: CGFloat = Spacing.s2

	struct Placed {
		let index: Int
		let point: CGPoint
		let isRight: Bool
	}

	/// Slices under 2% of the whole lose the gap between slices, so they stay visible.
	static func inset(_ size: Double, of whole: Double) -> CGFloat {
		whole > 0 && size / whole < 0.02 ? 0 : 1
	}

	/// Where a slice starts and ends, as fractions of the ring from the top, clockwise, as SectorMark draws them.
	static func spans(_ sizes: [Double]) -> [ClosedRange<Double>?] {
		let whole = sizes.reduce(0, +)
		guard whole > 0 else { return sizes.map { _ in nil } }
		var before = 0.0
		return sizes.map { size in
			defer { before += max(size, 0) }
			return size > 0 ? (before / whole)...((before + size) / whole) : nil
		}
	}

	/// The fraction of the ring a point lies at, seen from the center.
	static func fraction(of point: CGPoint, around center: CGPoint) -> Double? {
		let (dx, dy) = (Double(point.x - center.x), Double(point.y - center.y))
		guard dx != 0 || dy != 0 else { return nil }
		let turn = (atan2(dy, dx) + Double.pi / 2) / (2 * Double.pi)
		return turn - turn.rounded(.down)
	}

	/// The name's line box as drawn: starting at `point` and running away from the ring.
	static func box(_ label: Placed) -> CGRect {
		let length = width - Spacing.s2
		return CGRect(x: label.isRight ? label.point.x : label.point.x - length, y: label.point.y - lineHeight / 2, width: length, height: lineHeight)
	}

	/// `within` is the height names may use.
	static func place(_ sizes: [Double], center: CGPoint, radius: CGFloat, within height: ClosedRange<CGFloat>) -> [Placed] {
		let reach = radius + Spacing.s1
		let top = height.lowerBound + lineHeight / 2
		let bottom = height.upperBound - lineHeight / 2
		var named: [(index: Int, span: ClosedRange<Double>)] = []
		for (index, span) in spans(sizes).enumerated() {
			guard let span else { continue }
			let arc = CGFloat(span.upperBound - span.lowerBound) * 2 * CGFloat.pi * radius
			if arc >= leastArc { named.append((index, span)) }
		}
		named.sort { first, second in
			sizes[first.index] == sizes[second.index] ? first.index < second.index : sizes[first.index] > sizes[second.index]
		}
		var placed: [Placed] = []
		for (index, span) in named {
			let middle = 2 * Double.pi * (span.lowerBound + span.upperBound) / 2 - Double.pi / 2
			let right = cos(middle) >= 0
			let wanted = center.y + CGFloat(sin(middle)) * reach
			let taken: [CGFloat] = placed.filter { $0.isRight == right }.map(\.point.y)
			func fits(_ y: CGFloat) -> Bool {
				guard y >= top - 0.001, y <= bottom + 0.001 else { return false }
				return taken.allSatisfy { other in abs(other - y) >= lineHeight - 0.001 }
			}
			var candidates: [CGFloat] = [wanted, top, bottom]
			for other in taken { candidates += [other - lineHeight, other + lineHeight] }
			let nearest = candidates.filter(fits).min { abs($0 - wanted) < abs($1 - wanted) }
			guard let y = nearest, abs(y - wanted) <= mostShift + 0.001 else { continue }
			let nearestRise = max(0, abs(y - center.y) - lineHeight / 2)
			let out = nearestRise < reach ? (reach * reach - nearestRise * nearestRise).squareRoot() : 0
			let label = Placed(index: index, point: CGPoint(x: center.x + (right ? out : -out), y: y), isRight: right)
			guard faces(label, span: span, center: center) else { continue }
			placed.append(label)
		}
		return placed
	}

	/// The point of the name's box nearest the ring's center lies within its slice's angle.
	static func faces(_ label: Placed, span: ClosedRange<Double>, center: CGPoint) -> Bool {
		let line = box(label)
		let nearest = CGPoint(x: min(max(center.x, line.minX), line.maxX), y: min(max(center.y, line.minY), line.maxY))
		guard let at = fraction(of: nearest, around: center) else { return false }
		return span.contains(at) || span.contains(at + 1)
	}
}

/// A stacked segment less half a point top and bottom, so neighbours show a 1 pt gap.
struct StackGap: Shape {
	func path(in rect: CGRect) -> Path {
		Path(rect.insetBy(dx: 0, dy: min(0.5, rect.height / 4)))
	}
}

/// Actual's legend beside the graph: every group with its color, scrolling
/// when there are more than fit.
struct ReportLegend: View {
	struct Entry: Identifiable {
		let id: String
		let name: String
		let color: UInt8
	}

	let series: [Entry]
	/// A donut card's names read across in ring order, in as many columns as fit.
	var isGrid = false

	init(series: [ReportSeries], isGrid: Bool = false) {
		self.series = series.map { Entry(id: $0.id, name: $0.name, color: $0.color) }
		self.isGrid = isGrid
	}

	init(accounts: [NetWorthCardSeries]) {
		series = accounts.map { Entry(id: $0.accountId, name: $0.name, color: $0.color) }
	}

	var body: some View {
		ScrollView {
			Group {
				if isGrid {
					LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: Spacing.s4, alignment: .leading)], alignment: .leading, spacing: Spacing.s2) {
						entries
					}
				} else {
					VStack(alignment: .leading, spacing: Spacing.s2) { entries }
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
		}
		.scrollIndicators(.automatic)
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("customReport.legend")
	}

	private var entries: some View {
		ForEach(series) { group in
			HStack(spacing: Spacing.s2) {
				Circle().fill(CardPalette.color(group.color))
					.overlay { Circle().strokeBorder(CardPalette.edge(group.color), lineWidth: 1) }
					.frame(width: 10, height: 10)
				Text(group.name).lineLimit(1).truncationMode(.tail)
			}
			.font(.text(.caption))
			.help(group.name)
		}
	}
}

private struct CustomReportTable: View {
	let data: CustomReportData
	let settings: CustomReportSettings
	let format: MoneyFormat

	var body: some View {
		let intervals = settings.totalMode ? [] : ReportPeriod.intervals(data.intervals.map(\.interval.interval), unit: settings.interval)
		let headings = intervals + ["Total"]
		let groups = data.groups.map { group in
			line(id: group.id, title: group.name, height: 34, rule: .light, weight: .regular, headings: headings,
				amounts: (settings.totalMode ? [] : group.intervals.map(\.amount)) + [group.amount])
		}
		let total = line(id: "total", title: "Total", height: 36, rule: .strong, weight: .bold, headings: headings,
			amounts: (settings.totalMode ? [] : data.intervals.map(\.interval.amount)) + [data.total])
		PinnedTable(leadingHeading: settings.groupBy.title, headings: headings, lines: groups + [total])
			.accessibilityElement(children: .contain)
			.accessibilityIdentifier("customReport.table")
	}

	/// The last amount is the line's total, set heavier than the intervals.
	private func line(id: String, title: String, height: CGFloat, rule: TableLine.Rule, weight: Font.Weight, headings: [String], amounts: [Int64]) -> TableLine {
		TableLine(
			id: id,
			height: height,
			rule: rule,
			leading: AnyView(
				Text(title)
					.font(.text(.body, weight: weight))
					.padding(.leading, Spacing.s4)
					.padding(.trailing, Spacing.s3)
			),
			cells: amounts.indices.map { index in
				let isTotal = index == amounts.count - 1
				return AnyView(
					ReportAmount(amount: amounts[index], format: format, weight: weight == .bold ? .bold : (isTotal ? .semibold : .medium))
						.padding(.horizontal, Spacing.s4)
						.accessibilityElement(children: .ignore)
						.accessibilityLabel("\(title), \(headings[index]): \(format.amount(amounts[index]))")
				)
			}
		)
	}
}
