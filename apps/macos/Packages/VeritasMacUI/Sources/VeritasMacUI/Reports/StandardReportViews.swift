import Charts
import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Net worth, Cash flow, Spending by category and Income vs expense (R-REP-5).
struct StandardReportView: View {
	@WithoutColor private var withoutColor
	@State private var netWorthPlot: CGFloat?
	@State private var incomePlot: CGFloat?
	let model: StandardReportModel
	let open: (DrilldownModel) -> Void

	var body: some View {
		PageScaffold(explainer: ReportCardWords.about(model.kind)) {
			summary
		} sections: {
			sections
		}
		.dimsWhileReloading(model.isLoading && model.hasLoaded)
		.onFiscalYearChange { await model.fiscalYearChanged() }
		.containerIdentifier("report.\(model.kind.rawValue)")
	}

	private func figure(_ id: String, _ label: String, _ amount: Int64, isLoss: Bool = false) -> SummaryFigure {
		SummaryFigure(id: "standard.\(id)", label: label, value: .figure(model.format.amount(amount)), color: isLoss && amount < 0 ? .moneyOverspent : .textPrimary)
	}

	@ViewBuilder private var summary: some View {
		switch model.kind {
		case .netWorth:
			if let last = model.netWorth.last {
				PageSummary(model.kind.title, .lead(
					figure("worth", "Net worth", last.netWorth, isLoss: true),
					supporting: [figure("assets", "Assets", last.assets), figure("liabilities", "Liabilities", last.liabilities)],
					context: ReportCardWords.endOf(last.month)
				)) {
					if let footnote = model.pastUpdateFootnote {
						Text(footnote)
							.font(.text(.caption))
							.foregroundStyle(.textSecondary)
							.accessibilityIdentifier("standard.netWorth.pastUpdate")
					}
				}
			}
		case .cashFlow:
			if let total = model.cashFlowTotal {
				PageSummary(model.kind.title, .lead(
					figure("flow", ReportWords.line(.netCashFlow), total.netCashFlow.total, isLoss: true),
					supporting: [figure("opening", ReportCardWords.budgetBalanceStart, total.opening), figure("closing", ReportCardWords.budgetBalanceEnd, total.closing)],
					context: model.period.title
				)) {
					if total.movedOtherwise {
						Text(ReportCardWords.movedOtherwise)
							.font(.text(.caption))
							.foregroundStyle(.textSecondary)
							.fixedSize(horizontal: false, vertical: true)
							.accessibilityIdentifier("standard.cashFlow.movedOtherwise")
					}
				}
			}
		case .spendingByCategory:
			PageSummary(model.kind.title, .lead(figure("spending", ReportCardWords.spending, model.spendingTotal), context: model.period.title))
		case .incomeVsExpense:
			if let total = model.netProfit?.total {
				PageSummary(model.kind.title, .lead(
					figure("net", ReportWords.line(.netProfit), total.netProfit.total, isLoss: true),
					supporting: [figure("income", ReportWords.line(.income), total.income.total), figure("expenses", ReportWords.line(.expenses), total.expenses.total)],
					context: model.period.title
				))
			}
		}
	}

	@ViewBuilder private var sections: some View {
		switch model.kind {
		case .netWorth:
			Card {
				let stop = ZeroSplit.lineStop(model.netWorth.map { model.format.chartValue($0.netWorth) })
				Chart(model.netWorth, id: \.month) { point in
					LineMark(x: .value("Month", model.period.heading(point.month)), y: .value("Net worth", model.format.chartValue(point.netWorth)))
						.foregroundStyle(LinearGradient(stops: [.init(color: .chartSeriesMark(0), location: 0), .init(color: .chartSeriesMark(0), location: stop), .init(color: .moneyOverspent, location: stop), .init(color: .moneyOverspent, location: 1)], startPoint: .top, endPoint: .bottom))
						.lineStyle(StrokeStyle(lineWidth: 2.5))
					PointMark(x: .value("Month", model.period.heading(point.month)), y: .value("Net worth", model.format.chartValue(point.netWorth)))
						.foregroundStyle(point.netWorth < 0 ? Color.moneyOverspent : Color.chartSeriesMark(0))
					if withoutColor, point.month == model.netWorth.first?.month, model.netWorth.contains(where: { $0.netWorth < 0 }) {
						RuleMark(y: .value("Zero", 0))
							.foregroundStyle(Color.textTertiary)
					}
				}
				.chartXAxis {
					monthAxis(
						model.headings, yearless: model.period.months.map(ReportPeriod.shortMonth), starts: model.period.months.map { $0.date() },
						rhythm: .months(model.period.months), plot: netWorthPlot
					)
				}
				.chartYAxis { thousandsAxis }
				.plotWidth($netWorthPlot, reportedAs: "standard.netWorth.plot")
				.frame(height: 220)
			}
			RowsTable(headings: model.headings, rows: model.netWorthRows, format: model.format, id: "standard.netWorth")
		case .cashFlow:
			RowsTable(headings: model.cashFlowHeadings, rows: model.cashFlowRows, format: model.format, id: "standard.cashFlow")
		case .spendingByCategory:
			SpendingList(model: model, open: open)
		case .incomeVsExpense:
			Card {
				ChartLegendRow(entries: [
					.init(title: ReportWords.line(.income), color: .chartMark(.moneyIncomeFill), isBar: true),
					.init(title: ReportWords.line(.expenses), color: BarFill.expenses(withoutColor: withoutColor).color, isBar: true, bar: BarFill.expenses(withoutColor: withoutColor).fill)
				])
				Chart(model.netProfit?.months ?? [], id: \.first) { column in
					let month = column.month.map(model.period.heading) ?? ""
					BarMark(x: .value("Month", month), y: .value("Amount", model.format.chartValue(column.income.total)), width: .fixed(22))
						.position(by: .value("Series", "Income"))
						.foregroundStyle(Color.chartMark(.moneyIncomeFill))
					if withoutColor {
						let expenses = BarFill.expenses(withoutColor: true)
						StyledBar(month: month, amount: model.format.chartValue(column.expenses.total), series: "Expenses", color: expenses.color, fill: expenses.fill, width: .fixed(22))
					} else {
						BarMark(x: .value("Month", month), y: .value("Amount", model.format.chartValue(column.expenses.total)), width: .fixed(22))
							.position(by: .value("Series", "Expenses"))
							.foregroundStyle(Color.chartExpense)
					}
				}
				.chartXAxis {
					monthAxis(
						model.headings, yearless: model.period.months.map(ReportPeriod.shortMonth), starts: model.period.months.map { $0.date() },
						rhythm: .months(model.period.months), plot: incomePlot
					)
				}
				.chartYAxis { thousandsAxis }
				.plotWidth($incomePlot, reportedAs: "standard.incomeVsExpense.plot")
				.frame(height: 220)
			}
			RowsTable(headings: model.headings + [model.rangeHeading], rows: model.incomeVsExpenseRows, format: model.format, id: "standard.incomeVsExpense")
		}
	}

	private var thousandsAxis: some AxisContent {
		AxisMarks(position: .leading) { value in
			AxisGridLine().foregroundStyle(Color.chartGrid)
			AxisValueLabel {
				if let amount = value.as(Double.self) {
					Text(model.format.axisLabel(amount)).font(.figures(.caption)).foregroundStyle(.textTertiary)
				}
			}
		}
	}
}

/// Labeled rows of figures under month headings, totals ruled off.
struct RowsTable: View {
	let headings: [String]
	let rows: [ReportRow]
	let format: MoneyFormat
	let id: String

	var body: some View {
		PinnedTable(headings: headings, lines: rows.map(line))
			.containerIdentifier(id)
	}

	private func line(_ row: ReportRow) -> TableLine {
		let weight: Font.Weight = row.isTotal ? .bold : .medium
		return TableLine(
			id: row.id,
			height: 38,
			rule: row.isTotal ? .strong : .light,
			leading: AnyView(
				Text(row.title)
					.font(.text(.body, weight: weight))
					.padding(.leading, Spacing.s4)
					.padding(.trailing, Spacing.s3)
					.accessibilityIdentifier("\(id).\(row.id)")
			),
			cells: row.values.indices.map { index in
				AnyView(
					ReportAmount(amount: row.values[index], tone: row.tones[index], format: format, weight: weight)
						.frame(minWidth: 96, alignment: .trailing)
						.padding(.horizontal, Spacing.s4)
						.accessibilityElement(children: .ignore)
						.accessibilityLabel("\(row.title), \(headings.indices.contains(index) ? headings[index] : ""): \(format.amount(row.values[index]))")
				)
			}
		)
	}
}

private struct SpendingList: View {
	let model: StandardReportModel
	let open: (DrilldownModel) -> Void

	var body: some View {
		let largest = max(model.spending.map(\.amount).max() ?? 1, 1)
		GroupedRows {
			ForEach(model.spending) { line in
				Button {
					if line.count > 0 { open(model.drilldown(line)) }
				} label: {
					HStack(spacing: Spacing.s3) {
						Text(line.title)
							.lineLimit(1)
							.frame(minWidth: 120, idealWidth: 220, maxWidth: 220, alignment: .leading)
						GeometryReader { proxy in
							Capsule()
								.fill(Color.chartExpense)
								.frame(width: max(proxy.size.width * CGFloat(max(line.amount, 0)) / CGFloat(largest), 2), height: Size.bar)
								.frame(maxHeight: .infinity, alignment: .center)
						}
						ReportAmount(amount: line.amount, format: model.format)
							.frame(width: 110, alignment: .trailing)
					}
					.padding(.horizontal, Spacing.s4)
					.frame(height: Size.row)
					.contentShape(.rect)
				}
				.buttonStyle(.plain)
				.help(ReportWords.showTransactions(line.count) ?? "")
				.accessibilityLabel("\(line.title), \(model.format.amount(line.amount))")
				.accessibilityIdentifier("spending.\(line.id)")
				Divider().padding(.leading, Spacing.s4)
			}
			HStack {
				Text("Total").font(.text(.body, weight: .bold))
				Spacer()
				ReportAmount(amount: model.spendingTotal, format: model.format, weight: .bold)
			}
			.padding(.horizontal, Spacing.s4)
			.frame(height: Size.row)
			.accessibilityElement(children: .combine)
			.accessibilityIdentifier("spending.total")
		}
	}
}
