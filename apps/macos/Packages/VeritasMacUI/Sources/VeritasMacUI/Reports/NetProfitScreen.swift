import Charts
import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Net Profit (R-REP-2, design/mockups/net-profit.html): the range's Net
/// Profit, income against expenses by month, and the ST-1 table. Every number
/// opens its transactions.
struct NetProfitScreen: View {
	@Bindable var workspace: WorkspaceModel
	@State private var model: NetProfitModel
	@State private var drilldown: DrilldownModel?
	@State private var isChoosingRange = false
	@FocusState private var hasKeyFocus: Bool

	init(workspace: WorkspaceModel, model: NetProfitModel? = nil) {
		self.workspace = workspace
		_model = State(initialValue: model ?? NetProfitModel(workspace: workspace))
	}

	var body: some View {
		PageScaffold {
			if let report = model.report {
				PageSummary(Screen.netProfit.title, .lead(
					figure(.netProfit, report.total.netProfit, isLoss: report.total.netProfit.total < 0),
					supporting: [
						figure(.income, ReportLine(total: report.total.income.total, count: report.total.income.count)),
						figure(.expenses, ReportLine(total: report.total.expenses.total, count: report.total.expenses.count))
					],
					context: model.period.title
				))
			}
		} sections: {
			if model.report != nil {
				NetProfitChart(model: model)
					.padding(Spacing.s4)
					.cardSurface()
				NetProfitTable(model: model) { cell in
					drilldown = DrilldownModel(workspace: workspace, title: cell.title, drill: cell.drill)
				}
			}
		}
		.dimsWhileReloading(model.isLoading && model.report != nil)
		.loads(model.report == nil, failure: model.failure, in: workspace) { await model.load() }
		.focusable()
		.focusEffectDisabled()
		.focused($hasKeyFocus)
		.restoresKeyFocus($hasKeyFocus)
		.defaultFocus($hasKeyFocus, true)
		.pageSwallowsArrows()
		.focusedSceneValue(\.budgetMonths, BudgetMonthActions(
			canGoBack: true,
			canGoForward: model.canGoForward,
			previous: { Task { await model.previous() } },
			next: { Task { await model.next() } }
		))
		.toolbar {
			ToolbarItem(placement: .navigation) { ReportBackButton(workspace: workspace) }
			ToolbarItem(placement: .navigation) {
				PeriodStepper(model.period.title, canGoForward: model.canGoForward, previous: { Task { await model.previous() } }, next: { Task { await model.next() } }, id: "netProfit")
			}
			ToolbarItem(placement: .primaryAction) {
				SpanPicker(selection: model.span, choices: MonthSpan.allCases, title: \.title, id: "netProfit.range") { span in
					if span == .custom {
						isChoosingRange = true
					} else {
						Task { await model.choose(span) }
					}
				}
				.veritasPopover(isPresented: $isChoosingRange, arrowEdge: .bottom) {
					MonthRangePicker(period: model.period, thisMonth: model.thisMonth) { first, last in
						isChoosingRange = false
						Task { await model.setCustom(first: first, last: last) }
					}
				}
			}
			ToolbarItem(placement: .primaryAction) {
				MoreMenu(identifier: "report.more") { PinMenuButton(model: workspace, pin: .report(.netProfit)) }
			}
		}
		.takeover(item: $drilldown, size: .large) { DrilldownSheet(model: $0) }
		.task(id: workspace.changeCount) { await model.load() }
		.onFiscalYearChange { await model.fiscalYearChanged() }
		.containerIdentifier("screen.netProfit")
	}

	private func figure(_ line: NetProfitLine, _ value: ReportLine, isLoss: Bool = false) -> SummaryFigure {
		let title = ReportWords.line(line)
		return SummaryFigure(
			id: line == .netProfit ? "netProfit.hero" : "netProfit.\(line)", label: title, value: .figure(model.format.amount(value.total)),
			color: isLoss ? .moneyOverspent : .textPrimary,
			action: value.count == 0 ? nil : {
				guard let report = model.report else { return }
				drilldown = DrilldownModel(workspace: workspace, title: "\(title), \(model.period.title)", drill: .netProfit(first: report.total.first, last: report.total.last, line: line, category: nil))
			}
		)
	}
}

/// A range control whose Custom choice opens a picker each time.
struct SpanPicker<Span: Hashable>: View {
	let selection: Span
	let choices: [Span]
	let title: KeyPath<Span, String>
	let id: String
	var label = "Range"
	/// A report's toolbar shows the range as a menu, so the report's own
	/// actions still fit at 1280 points wide next to the sidebar.
	var showsAllChoices = false
	let choose: (Span) -> Void

	var body: some View {
		if showsAllChoices {
			Picker(label, selection: Binding(get: { selection }, set: choose)) {
				ForEach(choices, id: \.self) { Text($0[keyPath: title]).tag($0) }
			}
			.segmentedChoice()
			.accessibilityIdentifier(id)
		} else {
			// Toggles rather than a menu picker, which may drop a choice that is
			// already selected: choosing Custom again must open the range again.
			Menu {
				ForEach(choices, id: \.self) { span in
					Toggle(span[keyPath: title], isOn: Binding(get: { span == selection }, set: { _ in choose(span) }))
				}
			} label: {
				Label(selection[keyPath: title], systemImage: "calendar").labelStyle(.titleOnly)
			}
			.fixedSize()
			.help(label)
			.accessibilityLabel(label)
			.accessibilityValue(selection[keyPath: title])
			.accessibilityIdentifier(id)
		}
	}
}

struct NetProfitChart: View {
	@WithoutColor private var withoutColor
	@State private var plot: CGFloat?
	let model: NetProfitModel

	private struct Bar: Identifiable {
		let id: String
		let month: String
		let series: String
		let amount: Int64
	}

	private var months: [NetProfitColumn] { model.report?.months ?? [] }

	private var bars: [Bar] {
		months.flatMap { column -> [Bar] in
			let month = model.heading(column)
			return [
				Bar(id: "\(month).income", month: month, series: "Income", amount: column.income.total),
				Bar(id: "\(month).expenses", month: month, series: "Expenses", amount: column.expenses.total)
			]
		}
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			HStack(spacing: Spacing.s4) {
				legend("Income", .chartMark(.moneyIncomeFill))
				legend("Expenses", expenses.color, bar: expenses.fill)
			}
			.font(.text(.caption))
			.foregroundStyle(.textSecondary)
			Chart(bars) { bar in
				if withoutColor, bar.series == "Expenses" {
					StyledBar(month: bar.month, amount: model.format.chartValue(bar.amount), series: bar.series, color: expenses.color, fill: expenses.fill, width: .fixed(26))
				} else {
					BarMark(
						x: .value("Month", bar.month),
						y: .value("Amount", model.format.chartValue(bar.amount)),
						width: .fixed(26)
					)
					.position(by: .value("Series", bar.series))
					.foregroundStyle(bar.series == "Income" ? Color.chartMark(.moneyIncomeFill) : Color.chartExpense)
					.clipShape(.rect(cornerRadius: Radius.bar))
				}
			}
			.chartLegend(.hidden)
			.chartYAxis {
				AxisMarks(position: .leading) { value in
					AxisGridLine().foregroundStyle(Color.chartGrid)
					AxisValueLabel {
						if let amount = value.as(Double.self) {
							Text(model.format.axisLabel(amount)).font(.figures(.caption)).foregroundStyle(.textTertiary)
						}
					}
				}
			}
			.chartXAxis {
				let headings = months.map(model.heading)
				let widths = months.map { Self.labelWidth(model.heading($0), net: $0.netProfit.total, format: model.format) }
				let shown = Set(AxisLabelPlan.shown(headings, widths: widths, rhythm: AxisRhythm(months.map(\.month)), plot: plot).map { headings[$0] })
				AxisMarks(values: headings) { value in
					if let month = value.as(String.self), shown.contains(month), let column = months.first(where: { model.heading($0) == month }) {
						AxisValueLabel {
							VStack(spacing: Spacing.s0) {
								Text(month).font(.text(.caption)).foregroundStyle(.textSecondary)
								Text(Self.net(column.netProfit.total, format: model.format))
									.font(.figures(.caption, weight: .semibold))
									.foregroundStyle(column.netProfit.total < 0 ? Color.moneyOverspent : Color.textSecondary)
							}
							.fixedSize()
						}
					}
				}
			}
			.plotWidth($plot, reportedAs: "netProfit.plot")
			.frame(height: 230)
			.accessibilityLabel("Income and expenses by month, \(model.period.title)")
		}
	}

	private var expenses: (color: Color, fill: BarFill) { BarFill.expenses(withoutColor: withoutColor) }

	private func legend(_ title: String, _ color: Color, bar: BarFill = .solid) -> some View {
		HStack(spacing: Spacing.s2) {
			BarSwatch(color: color, bar: bar).frame(width: 12, height: 10)
			Text(title)
		}
	}

	/// A month's label is its name over its net figure, which can be the wider of the two.
	static func labelWidth(_ heading: String, net amount: Int64, format: MoneyFormat) -> CGFloat {
		max(AxisLabelWidth.caption(heading), AxisLabelWidth.figures(net(amount, format: format), weight: .semibold))
	}

	/// The mockup's chart shorthand: whole units with a sign, "+1,024", "−414".
	static func net(_ amount: Int64, format: MoneyFormat) -> String {
		let whole = format.wholeCurrency(amount).replacingOccurrences(of: format.currencySymbol, with: "")
		return amount < 0 ? whole : "+\(whole)"
	}
}

private struct NetProfitTable: View {
	let model: NetProfitModel
	let open: (NetProfitCell) -> Void

	var body: some View {
		PinnedTable(headings: model.columns.map(model.heading), lines: model.rows.flatMap(lines))
			.containerIdentifier("netProfit.table")
	}

	private func lines(_ row: NetProfitRow) -> [TableLine] {
		let figures = TableLine(
			id: row.id,
			height: 38,
			rule: row.style == .total ? .strong : .light,
			leading: AnyView(title(row)),
			cells: row.cells.indices.map { index in
				AnyView(
					CellButton(cell: row.cells[index], format: model.format, isTotal: row.style == .total, isRange: index == row.cells.count - 1) {
						open(row.cells[index])
					}
					.accessibilityIdentifier("netProfit.cell.\(row.id).\(index)")
				)
			}
		)
		guard row.style == .note else { return [figures] }
		let note = TableLine(
			id: "\(row.id).note",
			height: 40,
			rule: nil,
			span: AnyView(
				Text(ReportWords.unreviewedNote)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.lineLimit(2)
					.padding(.leading, 28)
					.padding(.trailing, Spacing.s4)
					.padding(.bottom, Spacing.s2)
			)
		)
		return [figures, note]
	}

	@ViewBuilder private func title(_ row: NetProfitRow) -> some View {
		let label = HStack(spacing: Spacing.s1) {
			if row.canExpand {
				Image(systemName: model.expanded.contains(row.line) ? "chevron.down" : "chevron.right")
					.font(.text(.caption, weight: .semibold))
					.foregroundStyle(.textTertiary)
					.frame(width: 12)
			}
			if row.line == .income, row.style == .line {
				Image(systemName: "tray.and.arrow.down").imageScale(.small).foregroundStyle(Color.moneyIncome)
			}
			Text(row.title)
				.font(.text(.body, weight: weight(row)))
				.lineLimit(1)
				.foregroundStyle(row.style == .below || row.style == .category || row.style == .note ? Color.textSecondary : (row.line == .income && row.style == .line ? Color.moneyIncome : Color.textPrimary))
		}
		.padding(.leading, row.style == .below || row.style == .note ? 28 : (row.style == .category ? 44 : Spacing.s4))
		if row.canExpand {
			Button { model.toggle(row.line) } label: { label.contentShape(.rect) }
				.buttonStyle(.plain)
				.accessibilityLabel("\(row.title), \(model.expanded.contains(row.line) ? "hide" : "show") envelopes")
				.accessibilityIdentifier("netProfit.expand.\(row.id)")
		} else {
			label
		}
	}

	private func weight(_ row: NetProfitRow) -> Font.Weight {
		switch row.style {
		case .total: .bold
		case .line: .medium
		default: .regular
		}
	}
}

private struct CellButton: View {
	let cell: NetProfitCell
	let format: MoneyFormat
	let isTotal: Bool
	let isRange: Bool
	let action: () -> Void
	@State private var isHovered = false

	var body: some View {
		Button {
			if cell.count > 0 { action() }
		} label: {
			HStack(spacing: Spacing.s1) {
				ReportAmount(amount: cell.amount, tone: cell.tone, format: format, weight: isTotal ? .bold : (isRange ? .semibold : .medium))
					.underline(isHovered && cell.count > 0, color: .accent)
				if isHovered, cell.count > 0 {
					Image(systemName: "arrow.up.right.square").imageScale(.small).foregroundStyle(Color.accent)
				}
			}
			.frame(minWidth: 96, maxHeight: .infinity, alignment: .trailing)
			.padding(.horizontal, Spacing.s4)
			.background(isHovered && cell.count > 0 ? Color.accentSoft : .clear)
			.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.onHover { isHovered = $0 }
		.help(ReportWords.showTransactions(cell.count) ?? "")
		.accessibilityLabel("\(cell.title), \(format.amount(cell.amount))")
		.accessibilityHint(ReportWords.showTransactions(cell.count) ?? "")
	}
}
