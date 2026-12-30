import Charts
import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The x axis of the single-run charts: one category per year, labelled by age.
/// Charts marks every category whatever values it's given, so an age without a label draws nothing.
@MainActor private func ageAxis(_ ages: [Double]) -> some AxisContent {
	let shown = Set(labelledAges(ages).map { CardWords.number($0) })
	return AxisMarks(values: ages.map { CardWords.number($0) }) { value in
		if let label = value.as(String.self), shown.contains(label) {
			AxisValueLabel {
				Text(label).font(.figures(.caption)).foregroundStyle(.textTertiary)
					.fixedSize()
					.reportsFrame("age.\(label)")
			}
		}
	}
}

/// Every age, fifth or tenth age by the plan's length, on ages that divide by it, or counted from
/// the first when none does, as with an imported age of 45.5.
func labelledAges(_ ages: [Double]) -> [Double] {
	let every = ages.count <= 12 ? 1 : ages.count <= 60 ? 5 : 10
	let round = ages.filter { $0.truncatingRemainder(dividingBy: Double(every)) == 0 }
	return round.isEmpty ? ages.enumerated().filter { $0.offset % every == 0 }.map(\.element) : round
}

private func seriesColor(_ color: MonteCarloSeriesColor) -> Color {
	switch color {
	case .palette(let index): .chartSeriesMark(Int(index))
	case .negative: .moneyOverspent
	}
}

private func potColor(_ index: Int) -> Color { .chartSeriesMark(index) }

/// An amount for a tooltip; blank where a run's balance is NaN or infinite.
private func money(_ format: MoneyFormat, _ minorUnits: Double) -> String {
	minorUnits.isFinite ? format.amount(Int64(minorUnits.rounded())) : ""
}

/// The tooltip box the report page's charts share.
private struct ChartTooltip<Content: View>: View {
	@ViewBuilder let content: Content

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s0) { content }
			.font(.text(.caption))
			.padding(Spacing.s2)
			.frame(maxWidth: 260, alignment: .leading)
			.background(.surfaceRaised, in: .rect(cornerRadius: Radius.control))
			.overlay { RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Color.edgeControl) }
	}
}

private struct TooltipRow: View {
	let label: String
	let amount: String
	var color: Color?
	var bold = false
	var indented = false

	var body: some View {
		HStack(spacing: Spacing.s1) {
			if let color {
				RoundedRectangle(cornerRadius: Radius.bar).fill(color).frame(width: 10, height: 10)
			}
			Text(label).fontWeight(bold ? .semibold : .regular)
			Spacer(minLength: Spacing.s3)
			Text(amount).monospacedDigit().fontWeight(bold ? .semibold : .regular)
		}
		.padding(.leading, indented ? Spacing.s4 : 0)
	}
}

/// A legend swatch, drawn the way its bars are.
struct LegendKey {
	let label: String
	let color: Color
	var bar: BarFill = .solid
	var opacity: Double = 1
}

/// A legend section: a heading over its swatches.
private struct LegendGroup: View {
	let heading: String
	let entries: [LegendKey]

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			Text(heading).font(.text(.caption, weight: .semibold)).foregroundStyle(.textSecondary)
			FlowRow(entries: entries)
		}
	}

	private struct FlowRow: View {
		let entries: [LegendKey]

		var body: some View {
			ViewThatFits(in: .horizontal) {
				HStack(spacing: Spacing.s3) { items }
				VStack(alignment: .leading, spacing: Spacing.s1) { items }
			}
		}

		@ViewBuilder private var items: some View {
			ForEach(entries.indices, id: \.self) { index in
				HStack(spacing: Spacing.s1) {
					BarSwatch(color: entries[index].color, bar: entries[index].bar).opacity(entries[index].opacity).frame(width: 12, height: 12)
					Text(entries[index].label).font(.text(.caption))
				}
				.reportsFrame("monteCarlo.key.\(entries[index].label)")
			}
		}
	}
}

/// `MonteCarloCashflowGraph`: one run's yearly cashflow as stacked bars,
/// money in above zero and money out below. Spending in the years after the
/// money ran out is dimmed, or hatched with Differentiate Without Color on.
struct CashflowChart: View {
	let run: MonteCarloRun
	let format: MoneyFormat
	@State private var hovered: String?
	@WithoutColor private var withoutColor

	private var cashflow: MonteCarloCashflow { run.cashflow }
	private var series: [MonteCarloSeries] { cashflow.inflow + cashflow.outflow }
	private var labels: [String] { cashflow.points.map { CardWords.number($0.age) } }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			Chart {
				ForEach(cashflow.points.indices, id: \.self) { pointIndex in
					let point = cashflow.points[pointIndex]
					ForEach(series.indices, id: \.self) { seriesIndex in
						let entry = series[seriesIndex]
						let unfunded = point.afterDepletion && entry.isSpending
						let mark = BarMark(
							x: .value("Age", labels[pointIndex]),
							y: .value("Amount", format.chartValue(point.amounts[seriesIndex]))
						)
						if unfunded, withoutColor {
							mark.foregroundStyle(ChartHatch.paint(seriesColor(entry.color))).clipShape(StackGap())
						} else if withoutColor {
							mark.foregroundStyle(seriesColor(entry.color)).clipShape(StackGap())
						} else {
							mark.foregroundStyle(seriesColor(entry.color)).opacity(unfunded ? 0.45 : 1)
						}
					}
				}
				RuleMark(y: .value("Zero", 0)).foregroundStyle(Color.textSecondary)
				if let hovered, let index = labels.firstIndex(of: hovered) {
					RuleMark(x: .value("Age", hovered))
						.foregroundStyle(Color.textTertiary.opacity(0.4))
						.annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
							tooltip(cashflow.points[index])
						}
				}
			}
			.chartXAxis { ageAxis(cashflow.points.map(\.age)) }
			.chartPlotStyle { $0.reportsFrame("monteCarlo.cashflow.plot") }
			.chartYAxis { moneyAxis(format) }
			.chartOverlay { proxy in
				Rectangle().fill(.clear).contentShape(.rect)
					.onContinuousHover { phase in
						switch phase {
						case .active(let location): hovered = proxy.value(atX: location.x, as: String.self)
						case .ended: hovered = nil
						}
					}
			}
			.frame(height: 300)
			.accessibilityIdentifier("cardDetail.monteCarlo.cashflow")
			ViewThatFits(in: .horizontal) {
				HStack(alignment: .top, spacing: Spacing.s6) { legend }
				VStack(alignment: .leading, spacing: Spacing.s3) { legend }
			}
		}
	}

	@ViewBuilder private var legend: some View {
		let moneyIn = cashflow.inflow.map { LegendKey(label: MonteCarloReportWords.label($0, pots: run.pots), color: seriesColor($0.color)) }
		LegendGroup(heading: MonteCarloReportWords.moneyIn, entries: withoutColor ? moneyIn.reversed() : moneyIn)
		LegendGroup(heading: MonteCarloReportWords.moneyOut, entries: moneyOut)
	}

	private var moneyOut: [LegendKey] {
		let keys = cashflow.outflow.map { LegendKey(label: MonteCarloReportWords.label($0, pots: run.pots), color: seriesColor($0.color)) }
		guard let first = cashflow.firstUnfunded else { return keys }
		let color = seriesColor(series[first].color)
		let unfunded = withoutColor
			? LegendKey(label: MonteCarloReportWords.afterRanOut, color: color, bar: .hatched(edge: color))
			: LegendKey(label: MonteCarloReportWords.afterRanOut, color: color, opacity: 0.45)
		return keys + [unfunded]
	}

	private func tooltip(_ point: MonteCarloCashflowPoint) -> some View {
		ChartTooltip {
			Text(MonteCarloReportWords.age(point.age)).fontWeight(.semibold)
			if let note = MonteCarloReportWords.unfundedNote(point, series: series) {
				Text(note).foregroundStyle(Color.moneyOverspent).fixedSize(horizontal: false, vertical: true)
			}
			if point.unspentIncome > 0 {
				Text(MonteCarloReportWords.unspentIncome(money(format, point.unspentIncome)))
			}
			ForEach(cashflow.groups.indices, id: \.self) { groupIndex in
				let group = cashflow.groups[groupIndex]
				let members = group.series.map(Int.init).filter { point.amounts[$0] != 0 }
				if !members.isEmpty {
					TooltipRow(
						label: MonteCarloReportWords.heading(group.kind),
						amount: money(format, point.groupTotals[groupIndex]),
						color: group.listMembers ? nil : seriesColor(series[members[0]].color),
						bold: true
					)
					if group.listMembers {
						ForEach(members, id: \.self) { member in
							TooltipRow(
								label: MonteCarloReportWords.label(series[member], pots: run.pots),
								amount: money(format, point.amounts[member]),
								color: seriesColor(series[member].color),
								indented: true
							)
						}
					}
				}
			}
		}
	}
}

/// `MonteCarloPotBalancesGraph`: what each pot was worth at the end of every
/// year of the run, stacked to the plan's total.
struct PotBalancesChart: View {
	let run: MonteCarloRun
	let format: MoneyFormat
	@State private var hovered: String?
	@WithoutColor private var withoutColor

	private var points: [MonteCarloPotBalancesPoint] { run.potBalances }
	private var labels: [String] { points.map { CardWords.number($0.age) } }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			Chart {
				ForEach(points.indices, id: \.self) { pointIndex in
					ForEach(run.pots.indices, id: \.self) { pot in
						AreaMark(
							x: .value("Age", labels[pointIndex]),
							y: .value("Balance", format.chartValue(points[pointIndex].balances[pot])),
							stacking: .standard
						)
						.foregroundStyle(by: .value("Pot", pot))
						.interpolationMethod(.monotone)
						.opacity(0.6)
					}
				}
				if withoutColor {
					ForEach(Array(run.pots.indices.dropLast()), id: \.self) { pot in
						ForEach(points.indices, id: \.self) { pointIndex in
							LineMark(
								x: .value("Age", labels[pointIndex]),
								y: .value("Balance", points[pointIndex].balances[...pot].reduce(0) { $0 + format.chartValue($1) }),
								series: .value("Gap", pot)
							)
							.foregroundStyle(Color.surfaceGrouped)
							.lineStyle(StrokeStyle(lineWidth: 1))
							.interpolationMethod(.monotone)
						}
					}
				}
				if let hovered, let index = labels.firstIndex(of: hovered) {
					RuleMark(x: .value("Age", hovered))
						.foregroundStyle(Color.textTertiary.opacity(0.4))
						.annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
							tooltip(points[index])
						}
				}
			}
			.chartForegroundStyleScale(domain: Array(run.pots.indices), range: run.pots.indices.map(potColor))
			.chartLegend(.hidden)
			.chartXAxis { ageAxis(points.map(\.age)) }
			.chartYAxis { moneyAxis(format) }
			.chartOverlay { proxy in
				Rectangle().fill(.clear).contentShape(.rect)
					.onContinuousHover { phase in
						switch phase {
						case .active(let location): hovered = proxy.value(atX: location.x, as: String.self)
						case .ended: hovered = nil
						}
					}
			}
			.frame(height: 300)
			.accessibilityIdentifier("cardDetail.monteCarlo.pots")
			let pots = run.pots.indices.map { LegendKey(label: CardWords.potLabel(run.pots, index: $0), color: potColor($0)) }
			LegendGroup(heading: MonteCarloReportWords.potsLegend, entries: withoutColor ? pots.reversed() : pots)
		}
	}

	private func tooltip(_ point: MonteCarloPotBalancesPoint) -> some View {
		ChartTooltip {
			Text(MonteCarloReportWords.age(point.age)).fontWeight(.semibold)
			if let note = MonteCarloReportWords.potsRanOutNote(point) {
				Text(note).foregroundStyle(Color.moneyOverspent).fixedSize(horizontal: false, vertical: true)
			}
			TooltipRow(label: MonteCarloReportWords.total, amount: money(format, point.total), bold: true)
			ForEach(run.pots.indices, id: \.self) { pot in
				TooltipRow(
					label: CardWords.potLabel(run.pots, index: pot),
					amount: money(format, point.balances[pot]),
					color: potColor(pot),
					indented: true
				)
			}
		}
	}
}

/// `MonteCarloRunsTable`: every run, worst outcome first or best first,
/// twenty to a page; a row opens its run.
struct RunsList: View {
	@Bindable var model: MonteCarloReportModel
	let report: MonteCarloReport
	@WithoutColor private var withoutColor

	var body: some View {
		let rows = model.pageRows
		VStack(alignment: .leading, spacing: Spacing.s2) {
			HStack {
				if let first = rows.first, let last = rows.last {
					Text(MonteCarloReportWords.showing(from: first.rank + 1, to: last.rank + 1, total: report.runs.count))
				}
				Spacer()
				Picker("Order", selection: $model.sortOrder) {
					ForEach(MonteCarloReportModel.SortOrder.allCases, id: \.self) { Text($0.title).tag($0) }
				}
				.labelsHidden()
				.fixedSize()
			}
			.font(.text(.body))
			Grid(alignment: .leading, horizontalSpacing: Spacing.s4, verticalSpacing: 0) {
				GridRow {
					Text("Rank")
					Text("Outcome")
					Text("Ending balance").gridColumnAlignment(.trailing)
					Text("Total withdrawn").gridColumnAlignment(.trailing)
				}
				.font(.text(.caption, weight: .semibold))
				.foregroundStyle(.textSecondary)
				.padding(.vertical, Spacing.s1)
				Divider()
				ForEach(rows, id: \.rank) { row in
					GridRow {
						Text("\(row.rank + 1)").font(.figures(.body))
						Text(MonteCarloReportWords.outcome(row.run))
							.foregroundStyle(row.run.depletionAge == nil ? Color.moneyAvailable : Color.moneyOverspent)
						Text(row.run.depletionAge == nil ? money(model.format, row.run.endingBalance) : "-")
							.font(.figures(.body))
						Text(money(model.format, row.run.totalWithdrawn))
							.font(.figures(.body))
					}
					.padding(.vertical, Spacing.s1)
					.background(model.highlightedRank == row.rank ? Color.accent.opacity(0.12) : Color.clear)
					.anchorPreference(key: HighlightedRow.self, value: .bounds) { model.highlightedRank == row.rank ? [$0] : [] }
					.contentShape(.rect)
					.onTapGesture { Task { await model.open(row.run.simulationIndex) } }
					.accessibilityAddTraits(.isButton)
					Divider()
				}
			}
			.overlayPreferenceValue(HighlightedRow.self) { cells in
				if withoutColor, !cells.isEmpty {
					GeometryReader { proxy in
						let row = cells.map { proxy[$0] }.reduce(CGRect.null) { $0.union($1) }
						Rectangle().strokeBorder(Color.focusRing, lineWidth: 2)
							.frame(width: row.width, height: row.height)
							.offset(x: row.minX, y: row.minY)
					}
				}
			}
			.font(.text(.body))
			HStack(spacing: Spacing.s2) {
				Spacer()
				Menu(MonteCarloReportWords.jumpTo) {
					ForEach(MonteCarloRunWords.percentiles, id: \.value) { option in
						Button(option.title) { model.jump(to: option.value) }
					}
				}
				.fixedSize()
				Button("Previous") { model.turnPage(by: -1) }
					.buttonStyle(.secondary)
					.disabled(model.currentPage == 0)
				Button("Next") { model.turnPage(by: 1) }
					.buttonStyle(.secondary)
					.disabled(model.currentPage >= model.pageCount - 1)
			}
		}
		.accessibilityIdentifier("cardDetail.monteCarlo.runs")
	}
}

/// "When did the money run out?" (`MonteCarloHistogram`): the runs that ran
/// out, by the age of the year they couldn't fund, with the typical age
/// dashed.
struct DepletionHistogram: View {
	let report: MonteCarloReport
	@State private var hovered: String?

	private var labels: [String] { report.histogram.map { CardWords.number($0.age) } }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Text(MonteCarloReportWords.histogramTitle)
				.font(.text(.heading, weight: .semibold))
			if report.failedCount > 0 {
				Text(MonteCarloReportWords.histogramCaption(report))
					.font(.text(.body))
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
				Chart {
					ForEach(report.histogram.indices, id: \.self) { index in
						BarMark(x: .value("Age", labels[index]), y: .value("Runs", Int(report.histogram[index].count)))
							.foregroundStyle(Color.moneyOverspent)
					}
					if let median = report.medianDepletionAge {
						RuleMark(x: .value("Age", CardWords.number(median)))
							.foregroundStyle(Color.textSecondary)
							.lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
					}
					if let hovered, let index = labels.firstIndex(of: hovered) {
						RuleMark(x: .value("Age", hovered))
							.foregroundStyle(.clear)
							.annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
								ChartTooltip { Text(MonteCarloReportWords.bar(report.histogram[index], total: report.simulationCount)) }
							}
					}
				}
				.chartXAxis { ageAxis(report.histogram.map(\.age)) }
				.chartYAxis {
					AxisMarks(position: .leading) { value in
						AxisGridLine().foregroundStyle(Color.chartGrid)
						AxisValueLabel {
							if let count = value.as(Int.self) {
								Text("\(count)").font(.figures(.caption)).foregroundStyle(.textTertiary)
							}
						}
					}
				}
				.chartOverlay { proxy in
					Rectangle().fill(.clear).contentShape(.rect)
						.onContinuousHover { phase in
							switch phase {
							case .active(let location): hovered = proxy.value(atX: location.x, as: String.self)
							case .ended: hovered = nil
							}
						}
				}
				.frame(height: 200)
				.accessibilityIdentifier("cardDetail.monteCarlo.histogram")
				Text(MonteCarloReportWords.histogramSummary(report))
					.font(.text(.body))
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
			} else {
				Text(MonteCarloReportWords.everyRunLasted)
					.font(.text(.body))
					.foregroundStyle(.textSecondary)
			}
		}
	}
}

/// The page's main chart (`MonteCarloGraph`): "All scenarios" shades the
/// 10th to 90th and 25th to 75th percentiles and draws the median; every
/// other view draws the one line the core sends for it.
struct FanChart: View {
	let report: MonteCarloReport
	let view: MonteCarloReportModel.FanView
	let format: MoneyFormat
	@State private var hovered: Int?

	private var line: MonteCarloFanLine? {
		guard case .line(let kind) = view else { return nil }
		return report.fanLines.first { $0.view == kind }
	}

	var body: some View {
		let points = report.fan
		Chart {
			if let line {
				ForEach(points.indices.filter { line.values[$0].isFinite }, id: \.self) { index in
					AreaMark(x: .value("Age", points[index].age), y: .value("Balance", format.chartValue(line.values[index])))
						.interpolationMethod(.monotone)
						.foregroundStyle(Color.chartMark(.moneyIncomeFill).opacity(0.08))
					LineMark(x: .value("Age", points[index].age), y: .value("Balance", format.chartValue(line.values[index])))
						.interpolationMethod(.monotone)
						.lineStyle(StrokeStyle(lineWidth: 2))
						.foregroundStyle(Color.chartMark(.moneyIncomeFill))
				}
			} else {
				ForEach(points.indices.filter { [points[$0].p10, points[$0].p25, points[$0].p50, points[$0].p75, points[$0].p90].allSatisfy(\.isFinite) }, id: \.self) { index in
					let point = points[index]
					AreaMark(x: .value("Age", point.age), yStart: .value("10th", format.chartValue(point.p10)), yEnd: .value("90th", format.chartValue(point.p90)), series: .value("Band", "outer"))
						.interpolationMethod(.monotone)
						.foregroundStyle(Color.chartBand)
					AreaMark(x: .value("Age", point.age), yStart: .value("25th", format.chartValue(point.p25)), yEnd: .value("75th", format.chartValue(point.p75)), series: .value("Band", "inner"))
						.interpolationMethod(.monotone)
						.foregroundStyle(Color.chartBand)
					LineMark(x: .value("Age", point.age), y: .value("Median", format.chartValue(point.p50)), series: .value("Band", "median"))
						.interpolationMethod(.monotone)
						.lineStyle(StrokeStyle(lineWidth: 2))
						.foregroundStyle(Color.chartMark(.moneyIncomeFill))
				}
			}
			if let hovered, points.indices.contains(hovered) {
				RuleMark(x: .value("Age", points[hovered].age))
					.foregroundStyle(Color.textTertiary.opacity(0.4))
					.annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
						tooltip(hovered)
					}
			}
		}
		.chartXScale(domain: .automatic(includesZero: false))
		.chartYAxis { moneyAxis(format) }
		.chartOverlay { proxy in
			Rectangle().fill(.clear).contentShape(.rect)
				.onContinuousHover { phase in
					switch phase {
					case .active(let location):
						guard let age = proxy.value(atX: location.x, as: Double.self) else { return }
						hovered = points.indices.min { abs(points[$0].age - age) < abs(points[$1].age - age) }
					case .ended: hovered = nil
					}
				}
		}
		.frame(height: 360)
		.accessibilityIdentifier("cardDetail.monteCarlo.fan")
	}

	private func tooltip(_ index: Int) -> some View {
		let point = report.fan[index]
		return ChartTooltip {
			Text(MonteCarloReportWords.fanTooltipTitle(point)).fontWeight(.semibold)
			if let line {
				TooltipRow(label: MonteCarloReportWords.lineLabel(line.view), amount: money(format, line.values[index]))
			} else {
				ForEach(Array(zip(MonteCarloReportWords.bandLabels, [point.p90, point.p75, point.p50, point.p25, point.p10]).enumerated()), id: \.offset) { _, row in
					TooltipRow(label: row.0, amount: money(format, row.1))
				}
			}
		}
	}
}

/// The cells of the run the list has jumped to, so one ring can go round the whole row.
private struct HighlightedRow: PreferenceKey {
	static let defaultValue: [Anchor<CGRect>] = []
	static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) {
		value += nextValue()
	}
}
