import Charts
import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The x axis of the single-run charts: one category per year, labelled by
/// age, thinned so the labels don't collide.
private func ageAxis(_ labels: [String]) -> some AxisContent {
	let step = max(1, labels.count / 12)
	let shown = labels.enumerated().filter { $0.offset % step == 0 }.map(\.element)
	return AxisMarks(values: shown) { value in
		AxisValueLabel {
			if let label = value.as(String.self) {
				Text(label).font(.figures(.caption)).foregroundStyle(.textTertiary)
			}
		}
	}
}

private func seriesColor(_ color: MonteCarloSeriesColor) -> Color {
	switch color {
	case .palette(let index): CardPalette.mark(UInt8(index % 9))
	case .negative: .moneyOverspent
	}
}

private func potColor(_ index: Int) -> Color { CardPalette.mark(UInt8(index % 9)) }

/// The tooltip box the report page's charts share.
private struct ChartTooltip<Content: View>: View {
	@ViewBuilder let content: Content

	var body: some View {
		VStack(alignment: .leading, spacing: 2) { content }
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
				RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
			}
			Text(label).fontWeight(bold ? .semibold : .regular)
			Spacer(minLength: Spacing.s3)
			Text(amount).monospacedDigit().fontWeight(bold ? .semibold : .regular)
		}
		.padding(.leading, indented ? Spacing.s4 : 0)
	}
}

/// A legend section: a heading over its swatches.
private struct LegendGroup: View {
	let heading: String
	let entries: [(label: String, color: Color)]

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			Text(heading).font(.text(.caption, weight: .semibold)).foregroundStyle(.textSecondary)
			FlowRow(entries: entries)
		}
	}

	private struct FlowRow: View {
		let entries: [(label: String, color: Color)]

		var body: some View {
			ViewThatFits(in: .horizontal) {
				HStack(spacing: Spacing.s3) { items }
				VStack(alignment: .leading, spacing: Spacing.s1) { items }
			}
		}

		@ViewBuilder private var items: some View {
			ForEach(entries.indices, id: \.self) { index in
				HStack(spacing: Spacing.s1) {
					RoundedRectangle(cornerRadius: 2).fill(entries[index].color).frame(width: 12, height: 12)
					Text(entries[index].label).font(.text(.caption))
				}
			}
		}
	}
}

/// `MonteCarloCashflowGraph`: one run's yearly cashflow as stacked bars,
/// money in above zero and money out below, with the years after the plan
/// ran out dimmed.
struct CashflowChart: View {
	let run: MonteCarloRun
	let format: MoneyFormat
	@State private var hovered: String?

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
						let dims = point.afterDepletion && (entry.kind == .phase || entry.kind == .lumpSum)
						BarMark(
							x: .value("Age", labels[pointIndex]),
							y: .value("Amount", format.chartValue(point.amounts[seriesIndex]))
						)
						.foregroundStyle(seriesColor(entry.color))
						.opacity(dims ? 0.45 : 1)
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
			.chartXAxis { ageAxis(labels) }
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
		LegendGroup(heading: MonteCarloReportWords.moneyIn, entries: cashflow.inflow.map { (MonteCarloReportWords.label($0, pots: run.pots), seriesColor($0.color)) })
		LegendGroup(heading: MonteCarloReportWords.moneyOut, entries: cashflow.outflow.map { (MonteCarloReportWords.label($0, pots: run.pots), seriesColor($0.color)) })
	}

	private func tooltip(_ point: MonteCarloCashflowPoint) -> some View {
		ChartTooltip {
			Text(MonteCarloReportWords.age(point.age)).fontWeight(.semibold)
			if point.afterDepletion {
				Text(MonteCarloReportWords.unfundedNote).foregroundStyle(Color.moneyOverspent)
			}
			if point.unspentIncome > 0 {
				Text(MonteCarloReportWords.unspentIncome(format.amount(Int64(point.unspentIncome.rounded()))))
			}
			ForEach(cashflow.groups.indices, id: \.self) { groupIndex in
				let group = cashflow.groups[groupIndex]
				let members = group.series.map(Int.init).filter { point.amounts[$0] != 0 }
				if !members.isEmpty {
					TooltipRow(
						label: MonteCarloReportWords.heading(group.kind),
						amount: format.amount(Int64(point.groupTotals[groupIndex].rounded())),
						color: group.listMembers ? nil : seriesColor(series[members[0]].color),
						bold: true
					)
					if group.listMembers {
						ForEach(members, id: \.self) { member in
							TooltipRow(
								label: MonteCarloReportWords.label(series[member], pots: run.pots),
								amount: format.amount(Int64(point.amounts[member].rounded())),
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
			.chartXAxis { ageAxis(labels) }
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
			LegendGroup(heading: MonteCarloReportWords.potsLegend, entries: run.pots.indices.map { (CardWords.potLabel(run.pots, index: $0), potColor($0)) })
		}
	}

	private func tooltip(_ point: MonteCarloPotBalancesPoint) -> some View {
		ChartTooltip {
			Text(MonteCarloReportWords.age(point.age)).fontWeight(.semibold)
			if point.afterDepletion {
				Text(MonteCarloReportWords.potsRanOutNote).foregroundStyle(Color.moneyOverspent)
			}
			TooltipRow(label: MonteCarloReportWords.total, amount: format.amount(Int64(point.total.rounded())), bold: true)
			ForEach(run.pots.indices, id: \.self) { pot in
				TooltipRow(
					label: CardWords.potLabel(run.pots, index: pot),
					amount: format.amount(Int64(point.balances[pot].rounded())),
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
						Text(row.run.depletionAge == nil ? model.format.amount(Int64(row.run.endingBalance)) : "-")
							.font(.figures(.body))
						Text(model.format.amount(Int64(row.run.totalWithdrawn)))
							.font(.figures(.body))
					}
					.padding(.vertical, Spacing.s1)
					.background(model.highlightedRank == row.rank ? Color.accent.opacity(0.12) : Color.clear)
					.contentShape(.rect)
					.onTapGesture { Task { await model.open(row.run.simulationIndex) } }
					.accessibilityAddTraits(.isButton)
					Divider()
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
					.disabled(model.currentPage == 0)
				Button("Next") { model.turnPage(by: 1) }
					.disabled(model.currentPage >= model.pageCount - 1)
			}
		}
		.accessibilityIdentifier("cardDetail.monteCarlo.runs")
	}
}

/// "When did the pot run out?" (`MonteCarloHistogram`): the runs that ran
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
				.chartXAxis { ageAxis(labels) }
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
