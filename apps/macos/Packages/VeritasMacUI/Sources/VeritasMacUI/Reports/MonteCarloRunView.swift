import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The rest of the Monte Carlo report page under the fan chart: one run's cashflow or pot balances, the runs list and
/// the year-by-year drill-in it opens, and the depletion histogram.
struct MonteCarloReportSection: View {
	@Bindable var workspace: WorkspaceModel
	@State private var model: MonteCarloReportModel

	init(workspace: WorkspaceModel, widgetID: String) {
		self.workspace = workspace
		_model = State(initialValue: MonteCarloReportModel(workspace: workspace, widgetID: widgetID))
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s5) {
			VStack(alignment: .leading, spacing: Spacing.s3) {
				ViewThatFits(in: .horizontal) {
					HStack(spacing: Spacing.s3) {
						heading
						viewPicker
						Spacer()
						runPicker
					}
					VStack(alignment: .leading, spacing: Spacing.s2) {
						heading
						HStack(spacing: Spacing.s3) {
							viewPicker
							Spacer()
							runPicker
						}
					}
					VStack(alignment: .leading, spacing: Spacing.s2) {
						heading
						viewPicker
						runPicker
					}
				}
				switch model.view {
				case .chart:
					if model.fanView == .all {
						Explainer("Each run is one possible future for the plan you set, with its own market returns. The shading shows where most runs end up, and the line is the middle one.")
					}
					if let report = model.report {
						if case .line(let view) = model.fanView {
							caption(MonteCarloReportWords.lineCaption(view, simulationCount: report.simulationCount))
						}
						FanChart(report: report, view: model.fanView, format: model.format)
					}
				case .cashflow:
					caption(MonteCarloReportWords.cashflowCaption)
					if let run = model.scenario { CashflowChart(run: run, format: model.format) }
				case .pots:
					caption(MonteCarloReportWords.potsCaption)
					if let run = model.scenario { PotBalancesChart(run: run, format: model.format) }
				case .runs:
					if let run = model.selected {
						RunDrillIn(model: model, run: run)
					} else if let report = model.report {
						RunsList(model: model, report: report)
					}
				}
			}
			if let report = model.report {
				Divider()
				DepletionHistogram(report: report)
				Divider()
				VStack(alignment: .leading, spacing: Spacing.s2) {
					Text(MonteCarloReportWords.howItWorksTitle)
						.font(.text(.heading, weight: .semibold))
					caption(MonteCarloReportWords.howItWorks)
					caption(MonteCarloReportWords.returnModelNote(report))
				}
			}
		}
		.task(id: workspace.changeCount) { await model.load() }
		.onChange(of: model.scenarioPercentile) { Task { await model.loadScenario() } }
		.containerIdentifier("cardDetail.monteCarloReport")
	}

	private var heading: some View {
		Text(model.view.heading)
			.font(.text(.heading, weight: .semibold))
	}

	private var viewPicker: some View {
		Picker("View", selection: $model.view) {
			ForEach(MonteCarloReportModel.View.allCases, id: \.self) { Text($0.title).tag($0) }
		}
		.segmentedChoice()
		.accessibilityIdentifier("cardDetail.monteCarlo.view")
	}

	/// The chart's scenario picker, or the run picker for Cashflow and Pots.
	@ViewBuilder private var runPicker: some View {
		switch model.view {
		case .chart:
			Picker("Scenarios", selection: $model.fanView) {
				ForEach(MonteCarloReportModel.FanView.allCases, id: \.self) { Text($0.title).tag($0) }
			}
			.labelsHidden()
			.fixedSize()
			.accessibilityIdentifier("cardDetail.monteCarlo.fanView")
		case .cashflow, .pots:
			Picker("Run", selection: $model.scenarioPercentile) {
				ForEach(MonteCarloRunWords.percentiles, id: \.value) { Text($0.title).tag($0.value) }
			}
			.labelsHidden()
			.fixedSize()
			.accessibilityIdentifier("cardDetail.monteCarlo.scenario")
		case .runs:
			EmptyView()
		}
	}

	private func caption(_ text: String) -> some View {
		Text(text)
			.font(.text(.body))
			.foregroundStyle(.textSecondary)
			.fixedSize(horizontal: false, vertical: true)
	}
}

/// One run opened from the list: its cashflow or pots above the
/// year-by-year table (`MonteCarloRunDetailTable.tsx`).
private struct RunDrillIn: View {
	@Bindable var model: MonteCarloReportModel
	let run: MonteCarloRun
	@State private var expanded: Set<UInt32> = []
	@State private var working: Set<UInt32> = []

	var body: some View {
		let words = MonteCarloRunWords(run: run, format: model.format)
		VStack(alignment: .leading, spacing: Spacing.s3) {
			HStack(spacing: Spacing.s3) {
				Button(MonteCarloReportWords.backToRuns) { model.closeRun() }
					.buttonStyle(.secondary)
					.accessibilityIdentifier("cardDetail.monteCarlo.back")
				Text(words.header)
					.font(.text(.body, weight: .semibold))
				Spacer()
				let all = Set(words.years.map(\.year))
				Button(expanded == all && !all.isEmpty ? "Collapse All Years" : "Expand All Years") {
					if expanded == all {
						expanded = []
						working = []
					} else {
						expanded = all
					}
				}
				.buttonStyle(.ghost)
			}
			Picker("Chart", selection: $model.detailChart) {
				ForEach(MonteCarloReportModel.Chart.allCases, id: \.self) { Text($0.title).tag($0) }
			}
			.segmentedChoice()
			switch model.detailChart {
			case .cashflow: CashflowChart(run: run, format: model.format)
			case .pots: PotBalancesChart(run: run, format: model.format)
			}
			Text(words.totals)
				.font(.text(.body))
				.foregroundStyle(.textSecondary)
			ScrollView(.horizontal) {
				RunTable(words: words, expanded: $expanded, working: $working)
			}
			if let locked = words.lockedAtFailure {
				Text(locked)
					.font(.text(.body))
					.foregroundStyle(.textSecondary)
			}
		}
		.id(run.simulationIndex)
	}
}

private enum Column {
	static let chevron: CGFloat = 20
	static let age: CGFloat = 44
	static let amount: CGFloat = 116
	static let percent: CGFloat = 80
}

private struct RunTable: View {
	let words: MonteCarloRunWords
	@Binding var expanded: Set<UInt32>
	@Binding var working: Set<UInt32>

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			HStack(spacing: Spacing.s2) {
				Color.clear.frame(width: Column.chevron, height: 1)
				heading("Age", width: Column.age, alignment: .leading)
				heading("Starting balance")
				if words.run.hasContributions { heading("Contributions") }
				if words.hasIncome { heading("Income (net)") }
				heading("Withdrawal")
				if words.hasLumpSums { heading("One-off") }
				heading("Spent")
				heading("Investment growth")
				heading("Return (%)", width: Column.percent)
				if words.showsInflation { heading("Inflation (%)", width: Column.percent) }
				heading("Ending balance")
			}
			.padding(.bottom, Spacing.s2)
			Divider()
			ForEach(words.years, id: \.year) { year in
				YearRow(words: words, year: year, isExpanded: expanded.contains(year.year)) {
					if expanded.contains(year.year) {
						expanded.remove(year.year)
						working.remove(year.year)
					} else {
						expanded.insert(year.year)
					}
				}
				if expanded.contains(year.year) {
					YearBreakdown(words: words, year: year, showsWorking: working.contains(year.year)) {
						if working.contains(year.year) { working.remove(year.year) } else { working.insert(year.year) }
					}
				}
				Divider()
			}
		}
		.font(.text(.body))
	}

	private func heading(_ title: String, width: CGFloat = Column.amount, alignment: Alignment = .trailing) -> some View {
		Text(title)
			.font(.text(.caption, weight: .semibold))
			.foregroundStyle(.textSecondary)
			.frame(width: width, alignment: alignment)
	}
}

private struct YearRow: View {
	let words: MonteCarloRunWords
	let year: MonteCarloYear
	let isExpanded: Bool
	let toggle: () -> Void

	var body: some View {
		HStack(spacing: Spacing.s2) {
			Button(action: toggle) {
				Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
					.imageScale(.small)
			}
			.buttonStyle(.icon)
			.frame(width: Column.chevron)
			.accessibilityLabel(isExpanded ? "Hide This Year's Breakdown" : "Show This Year's Breakdown")
			Text(CardWords.number(words.age(year)))
				.font(.figures(.body))
				.frame(width: Column.age, alignment: .leading)
			amount(year.startBalance)
			if words.run.hasContributions { amount(year.contributed) }
			if words.hasIncome { amount(year.netIncome) }
			amount(year.withdrawal)
			if words.hasLumpSums { amount(year.lumpSumWithdrawal) }
			if year.isShortOfPlan {
				Label {
					Text(words.money(year.spent))
				} icon: {
					Image(systemName: MoneyTone.overspent.symbol ?? "exclamationmark.triangle").imageScale(.small)
				}
				.labelStyle(.titleAndIcon)
				.font(.figures(.body))
				.foregroundStyle(Color.moneyOverspent)
				.frame(width: Column.amount, alignment: .trailing)
				.accessibilityElement(children: .ignore)
				.accessibilityLabel(words.spentWorking(year))
			} else {
				amount(year.spent)
			}
			Text(words.isFailure(year) ? "" : words.money(year.growth))
				.font(.figures(.body))
				.foregroundStyle(year.growth >= 0 ? Color.moneyAvailable : Color.moneyOverspent)
				.frame(width: Column.amount, alignment: .trailing)
			Text(words.growthPercent(year) ?? "")
				.font(.figures(.body))
				.foregroundStyle(year.growth >= 0 ? Color.moneyAvailable : Color.moneyOverspent)
				.frame(width: Column.percent, alignment: .trailing)
			if words.showsInflation {
				Text(year.inflation.map(MonteCarloRunWords.percent) ?? "")
					.font(.figures(.body))
					.frame(width: Column.percent, alignment: .trailing)
			}
			amount(words.endingBalance(year))
		}
		.padding(.vertical, Spacing.s1)
		.contentShape(.rect)
		.onTapGesture(perform: toggle)
	}

	private func amount(_ value: Double) -> some View {
		Text(words.money(value))
			.font(.figures(.body))
			.foregroundStyle(.textPrimary)
			.frame(width: Column.amount, alignment: .trailing)
	}
}

private struct YearBreakdown: View {
	let words: MonteCarloRunWords
	let year: MonteCarloYear
	let showsWorking: Bool
	let toggleWorking: () -> Void

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Text(words.story(year).joined(separator: " "))
				.fixedSize(horizontal: false, vertical: true)
			Button(showsWorking ? "Hide Calculation" : "Show Calculation", action: toggleWorking)
				.buttonStyle(.accentLink)
			if showsWorking {
				VStack(alignment: .leading, spacing: Spacing.s1) {
					ForEach(Array(words.working(year).enumerated()), id: \.offset) { _, line in
						Text(line).fixedSize(horizontal: false, vertical: true)
					}
				}
			}
			PotTable(words: words, year: year)
				.padding(.top, Spacing.s2)
		}
		.foregroundStyle(.textSecondary)
		.frame(maxWidth: 900, alignment: .leading)
		.padding(.leading, Column.chevron + Spacing.s2)
		.padding(.vertical, Spacing.s3)
	}
}

private struct PotTable: View {
	let words: MonteCarloRunWords
	let year: MonteCarloYear

	var body: some View {
		Grid(alignment: .trailing, horizontalSpacing: Spacing.s3, verticalSpacing: Spacing.s1) {
			GridRow {
				Text("Pot").gridColumnAlignment(.leading)
				if words.showsAllocation { Text("Allocation").gridColumnAlignment(.leading) }
				Text("Starting balance")
				if words.run.hasContributions { Text("Contributed") }
				Text("Withdrawn")
				if words.hasLumpSums { Text("One-off") }
				Text("Taxable")
				Text("Tax paid")
				Text("Fees")
				Text("Return (%)")
				Text("Ending balance")
			}
			.font(.text(.caption, weight: .semibold))
			ForEach(words.run.pots.indices, id: \.self) { index in
				GridRow {
					Text(words.potLabel(index))
					if words.showsAllocation {
						Text(index < year.allocations.count ? MonteCarloRunWords.allocation(year.allocations[index]) : "")
					}
					amount(year.potStartBalances, index)
					if words.run.hasContributions {
						amount(year.potContributed, index)
					}
					amount(year.potWithdrawals, index)
					if words.hasLumpSums { amount(year.potLumpSums, index) }
					amount(year.potTaxables, index)
					amount(year.potTaxes, index)
					amount(year.potFees, index)
					potReturn(index)
					amount(year.potBalances, index)
				}
				.font(.figures(.body))
			}
		}
	}

	private func value(_ list: [Double], _ index: Int) -> Double { index < list.count ? list[index] : 0 }

	private func amount(_ list: [Double], _ index: Int) -> some View {
		Text(words.money(value(list, index)))
	}

	@ViewBuilder private func potReturn(_ index: Int) -> some View {
		if index < year.potReturns.count, let rate = year.potReturns[index] {
			Text(MonteCarloRunWords.percent(rate))
				.foregroundStyle(rate >= 0 ? Color.moneyAvailable : Color.moneyOverspent)
		} else {
			Text("")
		}
	}
}
