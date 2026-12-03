import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// One simulated run of a Monte Carlo card, year by year, as Actual's report
/// page shows it (`MonteCarloRunDetailTable.tsx`).
struct MonteCarloRunSection: View {
	@Bindable var workspace: WorkspaceModel
	@State private var model: MonteCarloRunModel
	@State private var expanded: Set<UInt32> = []
	@State private var working: Set<UInt32> = []

	init(workspace: WorkspaceModel, widgetID: String) {
		self.workspace = workspace
		_model = State(initialValue: MonteCarloRunModel(workspace: workspace, widgetID: widgetID))
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			HStack(spacing: Spacing.s3) {
				Text("Year by year")
					.font(.text(.heading, weight: .semibold))
				Picker("Run", selection: $model.percentile) {
					ForEach(MonteCarloRunWords.percentiles, id: \.value) { Text($0.title).tag($0.value) }
				}
				.fixedSize()
				.accessibilityIdentifier("cardDetail.run.percentile")
				Spacer()
				if let words = model.words {
					let all = Set(words.years.map(\.year))
					Button(expanded == all && !all.isEmpty ? "Collapse all years" : "Expand all years") {
						if expanded == all {
							expanded = []
							working = []
						} else {
							expanded = all
						}
					}
					.buttonStyle(.borderless)
				}
			}
			if let words = model.words {
				Text(words.header)
					.font(.text(.body, weight: .semibold))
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
			} else {
				ProgressView()
					.controlSize(.small)
			}
		}
		.task(id: TaskKey(changes: workspace.changeCount, percentile: model.percentile)) {
			await model.load()
			expanded = []
			working = []
		}
		.containerIdentifier("cardDetail.run")
	}

	private struct TaskKey: Hashable {
		let changes: Int
		let percentile: Double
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
			.buttonStyle(.borderless)
			.frame(width: Column.chevron)
			.accessibilityLabel(isExpanded ? "Hide this year's breakdown" : "Show this year's breakdown")
			Text(CardWords.number(words.age(year)))
				.font(.figures(.body))
				.frame(width: Column.age, alignment: .leading)
			amount(year.startBalance)
			if words.run.hasContributions { amount(year.contributions + year.surplusSaved) }
			if words.hasIncome { amount(year.income - year.incomeTax) }
			amount(year.withdrawal)
			if words.hasLumpSums { amount(year.lumpSumWithdrawal) }
			amount(year.spent, color: year.spent < year.plannedSpending ? .moneyOverspent : nil)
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

	private func amount(_ value: Double, color: Color? = nil) -> some View {
		Text(words.money(value))
			.font(.figures(.body))
			.foregroundStyle(color ?? .textPrimary)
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
			Button(showsWorking ? "Hide the working" : "Show the working", action: toggleWorking)
				.buttonStyle(.link)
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
				Text("Start balance")
				if words.run.hasContributions { Text("Contributed") }
				Text("Withdrawn")
				if words.hasLumpSums { Text("One-off") }
				Text("Taxable")
				Text("Tax paid")
				Text("Fees")
				Text("Return (%)")
				Text("End balance")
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
						Text(words.money(value(year.potContributions, index) + (words.run.pots[index].isSurplus ? year.surplusSaved : 0)))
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
